struct TriVOut {
    @builtin(position) pos: vec4f,
    @location(0) pt: vec2f,
    @location(1) color: vec4f,
    @location(2) @interpolate(flat) clip_ix: u32,
}
@vertex
fn tri_vs(@builtin(vertex_index) v: u32, @builtin(instance_index) i: u32) -> TriVOut {
    let t = triangles[i];
    let pt = array<vec2f,3>(t.a,t.b,t.c)[v];
    let color = array<vec2u,3>(t.ink_a,t.ink_b,t.ink_c)[v];
    return TriVOut(to_ndc(pt),pt,f16x4(color),t.info.x);
}
@fragment
fn tri_fs(in: TriVOut) -> @location(0) vec4f {
    let slot = in.clip_ix & 0xffffu;
    var clip_cov = 1.0;
    if (in.clip_ix != 0xffffffffu && slot < arrayLength(&clips)) {
        clip_cov = clip_coverage(clips[slot], frag_pt(in.pos.xy), 0.5 / max(u.scale, 1.0));
        if (clip_cov <= 0.0005) { discard; }
    }
    return in.color * clip_cov;
}
