// pkg/ui owns the draw bands, clips, leases and render pass. Its pinned Linux
// backend has no triangle shader callback. Adapt just its WGSL triangle tail
// at module creation on wgpu-native, leaving every other
// module and all of the UI's bind groups and draw commands untouched.
#include <dlfcn.h>
#include <stdio.h>
static const char triangle_source[] = {
#embed "coverage.wgsl.inc"
    ,
#embed "ui_triangle.wgsl.inc"
    , 0};

#ifdef BS_WGPU_WRAP
extern WGPUShaderModule __real_wgpuDeviceCreateShaderModule(
    WGPUDevice, const WGPUShaderModuleDescriptor *);
WGPUShaderModule __wrap_wgpuDeviceCreateShaderModule(
    WGPUDevice device, const WGPUShaderModuleDescriptor *desc) {
  WGPUProcDeviceCreateShaderModule create = __real_wgpuDeviceCreateShaderModule;
#else
// Weak so downstream consumers linking static libwgpu_native.a without --wrap
// never hit duplicate-symbol errors, while dynamic libwgpu_native.so still
// resolves to this interposer and forwards via RTLD_NEXT.
__attribute__((weak))
WGPUShaderModule wgpuDeviceCreateShaderModule(
    WGPUDevice device, const WGPUShaderModuleDescriptor *desc) {
  WGPUProcDeviceCreateShaderModule create =
      (WGPUProcDeviceCreateShaderModule)dlsym(RTLD_NEXT, "wgpuDeviceCreateShaderModule");
  if (!create) return NULL;
#endif
  const WGPUChainedStruct *node = desc ? desc->nextInChain : NULL;
  while (node && node->sType != WGPUSType_ShaderSourceWGSL) node = node->next;
  if (!node) return create(device, desc);
  WGPUShaderSourceWGSL src = *(const WGPUShaderSourceWGSL *)node;
  if (!src.code.data) return create(device, desc);
  static const char marker[] = "@group(0) @binding(8) var<storage, read> triangles: array<TriInst>;";
  static const char pinned[] = {
#embed "ui_triangle_pinned.wgsl.inc"
  };
  size_t len = src.code.length == WGPU_STRLEN ? strlen(src.code.data) : src.code.length;
  const char *start = memmem(src.code.data, len, marker, sizeof marker - 1);
  if (!start) return create(device, desc);
  size_t prefix = (size_t)(start - src.code.data) + sizeof marker - 1;
  if (len - prefix != 1 + sizeof pinned || src.code.data[prefix] != '\n' ||
      memcmp(src.code.data + prefix + 1, pinned, sizeof pinned)) {
    fputs("bloodshot: pkg/ui WGSL triangle block changed; review Linux coverage adapter\n", stderr);
    return NULL;
  }
  ++prefix;
  char *source = malloc(prefix + sizeof triangle_source);
  if (!source) return NULL;
  memcpy(source, src.code.data, prefix);
  memcpy(source + prefix, triangle_source, sizeof triangle_source);
  src.code = (WGPUStringView){source, prefix + sizeof triangle_source - 1};
  WGPUShaderModuleDescriptor module = *desc;
  module.nextInChain = &src.chain;
  WGPUShaderModule result = create(device, &module);
  free(source);
  return result;
}
