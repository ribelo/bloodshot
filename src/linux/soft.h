// Included by canvas.c. Defocus and directional exposure of a painter layer on
// the GPU: the same weights as blur() and directional() in layer.c, without the
// round trip through host memory. Anything else still takes prefilter.h.
#include "line_taps.h"
static const char soft_shader[] = {
#embed "soft.wgsl.inc"
    , 0};
enum { SoftTaps = 1024 };
typedef struct {
  int32_t x, y;
  float w, pad;
} SoftTap;
typedef struct {
  const SoftTap *taps;
  uint32_t count, rim;
} SoftPass;

static void release_soft(Soft *s) {
  for (unsigned i = 0; i < 2; ++i)
    if (s->pipes[i]) wgpuComputePipelineRelease(s->pipes[i]);
  for (unsigned i = 0; i < 3; ++i) {
    if (s->taps[i]) wgpuBufferRelease(s->taps[i]);
    if (s->jobs[i]) wgpuBufferRelease(s->jobs[i]);
  }
  if (s->mid) wgpuBufferRelease(s->mid);
  *s = (Soft){0};
}
static bool ready_soft(Soft *s) {
  uint64_t bytes = 16ull * frame.w * frame.h;
  if (s->broken) return false;
  if (!s->pipes[0]) {
    // A device that refuses the shader keeps the CPU reference: no lost layer.
    WGPUQueue q = wgpuDeviceGetQueue(gpu.device);
    Compute loan = {.device = gpu.device, .queue = q};
    s->pipes[0] = bs_wgsl(&loan, soft_shader, "from_ink");
    s->pipes[1] = bs_wgsl(&loan, soft_shader, "from_light");
    wgpuQueueRelease(q);
    s->broken = !s->pipes[0] || !s->pipes[1];
    if (s->broken) return false;
    for (unsigned i = 0; i < 3; ++i) {
      s->taps[i] = buffer(gpu.device, SoftTaps * sizeof(SoftTap), WGPUBufferUsage_Storage | WGPUBufferUsage_CopyDst);
      s->jobs[i] = buffer(gpu.device, 16, WGPUBufferUsage_Uniform | WGPUBufferUsage_CopyDst);
    }
  }
  if (!s->mid || wgpuBufferGetSize(s->mid) < bytes) {
    if (s->mid) wgpuBufferRelease(s->mid);
    s->mid = buffer(gpu.device, bytes, WGPUBufferUsage_Storage);
  }
  if (wgpuBufferGetSize(gpu.filtered) < bytes) {
    WGPUBuffer next = buffer(gpu.device, bytes, WGPUBufferUsage_Storage | WGPUBufferUsage_CopyDst);
    if (!next) return false;
    wgpuBufferRelease(gpu.filtered);
    gpu.filtered = next;
  }
  bool ok = s->pipes[0] && s->pipes[1] && s->mid;
  for (unsigned i = 0; i < 3; ++i) ok = ok && s->taps[i] && s->jobs[i];
  return ok;
}
static bool soft_pass(WGPUCommandEncoder encoder, WGPUTexture ink, unsigned slot,
                      const SoftPass *p, WGPUBuffer from, WGPUBuffer to) {
  Soft *s = &gpu.soft;
  const uint32_t job[4] = {frame.w, frame.h, p->count, p->rim};
  WGPUQueue q = wgpuDeviceGetQueue(gpu.device);
  wgpuQueueWriteBuffer(q, s->taps[slot], 0, p->taps, p->count * sizeof(SoftTap));
  wgpuQueueWriteBuffer(q, s->jobs[slot], 0, job, sizeof job);
  wgpuQueueRelease(q);
  WGPUComputePipeline pipe = s->pipes[from != NULL];
  WGPUBindGroupEntry e[4];
  for (unsigned i = 0; i < 4; ++i) e[i] = (WGPUBindGroupEntry)WGPU_BIND_GROUP_ENTRY_INIT;
  WGPUTextureView view = from ? NULL : wgpuTextureCreateView(ink, NULL);
  e[0].binding = from ? 2 : 0;
  if (from) e[0].buffer = from;
  else e[0].textureView = view;
  e[1].binding = 1;
  e[1].buffer = s->taps[slot];
  e[2].binding = 3;
  e[2].buffer = to;
  e[3].binding = 4;
  e[3].buffer = s->jobs[slot];
  WGPUBindGroupDescriptor bg = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
  bg.layout = wgpuComputePipelineGetBindGroupLayout(pipe, 0);
  bg.entries = e;
  bg.entryCount = 4;
  WGPUBindGroup group = wgpuDeviceCreateBindGroup(gpu.device, &bg);
  wgpuBindGroupLayoutRelease(bg.layout);
  if (view) wgpuTextureViewRelease(view);
  if (!group) return false;
  WGPUComputePassEncoder pass = wgpuCommandEncoderBeginComputePass(encoder, NULL);
  wgpuComputePassEncoderSetPipeline(pass, pipe);
  wgpuComputePassEncoderSetBindGroup(pass, 0, group, 0, NULL);
  wgpuComputePassEncoderDispatchWorkgroups(pass, (frame.w + 7) / 8, (frame.h + 7) / 8, 1);
  wgpuComputePassEncoderEnd(pass);
  wgpuComputePassEncoderRelease(pass);
  wgpuBindGroupRelease(group);
  return true;
}
// True when the layer's ink lies filtered in gpu.filtered and its blur and effects
// are spent. False leaves the layer as it was, for prefilter().
static bool soften(WGPUCommandEncoder encoder, WGPUTexture ink) {
  const float sigma = frame.params.layer[BS_LAYER_BLUR];
  const bool line = frame.count != 0;
  if (frame.stamps || geometry.indices || (frame.params.flags & Adjustment) || frame.plan.backdrop) return false;
  if (line && (frame.count != 16 || frame.plan.weighted || frame.fx[0] != 12)) return false;
  if (!(sigma >= 0 && sigma <= 125)) return false;
  static _Thread_local SoftTap lines[SoftTaps], bell[2][SoftTaps];
  SoftPass passes[3];
  unsigned n = 0;
  if (line) {
    LineTap taps[LineTaps];
    int count = line_taps(frame.fx, taps);
    if (count > SoftTaps) return false;
    if (!count) { taps[0] = (LineTap){0, 0, 1}; count = 1; }
    for (int i = 0; i < count; ++i) lines[i] = (SoftTap){taps[i].x, taps[i].y, taps[i].weight, 0};
    passes[n++] = (SoftPass){lines, (uint32_t)count, !frame.fx[4]};
  }
  if (sigma > .0001f) {
    // blur() in layer_blur.h, weight for weight.
    int radius = (int)ceilf(3.f * sigma);
    if (2 * radius + 1 > SoftTaps) return false;
    float mass = 0;
    for (int i = -radius; i <= radius; ++i) mass += expf(-.5f * i * i / (sigma * sigma));
    for (int i = -radius; i <= radius; ++i) {
      float w = expf(-.5f * i * i / (sigma * sigma)) / mass;
      bell[0][i + radius] = (SoftTap){i, 0, w, 0};
      bell[1][i + radius] = (SoftTap){0, i, w, 0};
    }
    passes[n++] = (SoftPass){bell[0], (uint32_t)(2 * radius + 1), 0};
    passes[n++] = (SoftPass){bell[1], (uint32_t)(2 * radius + 1), 0};
  }
  if (!n || !ready_soft(&gpu.soft)) return false;
  // The last pass always lands in gpu.filtered.
  WGPUBuffer from = NULL;
  for (unsigned i = 0; i < n; ++i) {
    WGPUBuffer to = (n - i) & 1 ? gpu.filtered : gpu.soft.mid;
    if (!soft_pass(encoder, ink, i, &passes[i], from, to)) return false;
    from = to;
  }
  frame.count = 0;
  frame.params.layer[BS_LAYER_BLUR] = 0;
  frame.params.flags |= Filtered;
  if (sigma >= .3f) frame.params.flags |= 8192u; // blurred: use linear reconstruction
  return true;
}
