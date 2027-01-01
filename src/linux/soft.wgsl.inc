// One weighted sum over a list of texel offsets. Two of them are a Gaussian, one is
// an exposure along a line. Outside the frame there is nothing, or its rim if asked.
struct Tap { x:i32, y:i32, w:f32, pad:f32 }
struct Job { w:u32, h:u32, n:u32, rim:u32 }
@group(0) @binding(0) var ink:texture_2d<f32>;
@group(0) @binding(1) var<storage,read> taps:array<Tap>;
@group(0) @binding(2) var<storage,read> light:array<vec4f>;
@group(0) @binding(3) var<storage,read_write> soft:array<vec4f>;
@group(0) @binding(4) var<uniform> job:Job;

fn place(q:vec2i)->vec2i {
    if(job.rim==0u) { return q; }
    return clamp(q,vec2i(0),vec2i(i32(job.w)-1,i32(job.h)-1));
}
fn outside(q:vec2i)->bool { return any(q<vec2i(0)) || q.x>=i32(job.w) || q.y>=i32(job.h); }

// The UI target decodes to linear light on load.
@compute @workgroup_size(8,8)
fn from_ink(@builtin(global_invocation_id) id:vec3u) {
    if(id.x>=job.w || id.y>=job.h) { return; }
    var c=vec4f(0);
    for(var i=0u;i<job.n;i++) {
        let q=place(vec2i(id.xy)+vec2i(taps[i].x,taps[i].y));
        if(outside(q)) { continue; }
        c+=textureLoad(ink,q,0)*taps[i].w;
    }
    soft[id.y*job.w+id.x]=c;
}
@compute @workgroup_size(8,8)
fn from_light(@builtin(global_invocation_id) id:vec3u) {
    if(id.x>=job.w || id.y>=job.h) { return; }
    var c=vec4f(0);
    for(var i=0u;i<job.n;i++) {
        let q=place(vec2i(id.xy)+vec2i(taps[i].x,taps[i].y));
        if(outside(q)) { continue; }
        c+=light[u32(q.y)*job.w+u32(q.x)]*taps[i].w;
    }
    soft[id.y*job.w+id.x]=c;
}
