struct TriVOut {
    @builtin(position) pos: vec4f,
    @location(0) @interpolate(flat) index: u32,
    @location(1) pt: vec2f,
}
@vertex fn tri_vs(@builtin(vertex_index) v: u32, @builtin(instance_index) i: u32) -> TriVOut {
    let pt = ink_vertex(triangles[i],v,u.viewport_pt);
    return TriVOut(to_ndc(pt),i,pt);
}
@fragment fn tri_fs(in: TriVOut) -> @location(0) vec4f {
    let t = triangles[in.index];
    let scale = max(u.scale,1.0);
    let pt = in.pt;
    let slot = t.info.x & 0xffffu;
    var clip_cov = 1.0;
    if t.info.x != 0xffffffffu && slot < arrayLength(&clips) {
        clip_cov = clip_coverage(clips[slot],pt,0.5/scale);
        if clip_cov <= 0.0005 { discard; }
    }
    let col = ink_fragment(t,pt,scale,clip_cov);
    if col.a <= 0.0005 { discard; }
    if all(t.ink_a == t.ink_b) && all(t.ink_a == t.ink_c) { return col; }
    return vec4f(ign_dither_srgb(in.pos.xy, col),col.a);
}
