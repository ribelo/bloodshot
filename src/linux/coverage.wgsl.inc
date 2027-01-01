// A single conservative triangle enclosing the padded bounding rectangle.
// Keep the pinned three-vertex draw and its instance indices unchanged.
fn ink_vertex(t: TriInst, v: u32, viewport: vec2f) -> vec2f {
    let lo = clamp(min(t.a,min(t.b,t.c))-1.5, vec2f(0), viewport);
    let hi = clamp(max(t.a,max(t.b,t.c))+1.5, vec2f(0), viewport);
    return lo + (hi-lo)*array<vec2f,3>(vec2f(0),vec2f(2,0),vec2f(0,2))[v];
}
fn ink_cross(a: vec2f, b: vec2f) -> f32 { return a.x*b.y-a.y*b.x; }
fn ink_edge(a: vec2f, b: vec2f, p: vec2f, side: f32, scale: f32, sharp: bool) -> f32 {
    let e = (b-a)*side;
    if sharp {
        // Evaluate both orientations from the same endpoint, including
        // for samples within an ulp of a long translucent shared edge.
        let forward = a.y < b.y || (a.y == b.y && a.x < b.x);
        let origin = select(b,a,forward);
        let d = ink_cross(e,p-origin);
        let top_left = e.y < 0 || (e.y == 0 && e.x > 0);
        return select(0.0,1.0,d > 0 || (d == 0 && top_left));
    }
    return clamp(0.5 + scale*ink_cross(e,p-a)/max(length(e),1e-5),0.0,1.0);
}
fn ink_fragment(t: TriInst, p: vec2f, scale: f32, clip_cov: f32) -> vec4f {
    let area = ink_cross(t.b-t.a,t.c-t.a);
    if abs(area) < 1e-5 || any(p > max(t.a,max(t.b,t.c))+1.5) { discard; }
    let side = sign(area);
    let flags = t.info.y;
    let ab = ink_edge(t.a,t.b,p,side,scale,(flags & 8u)!=0u);
    let bc = ink_edge(t.b,t.c,p,side,scale,(flags & 16u)!=0u);
    let ca = ink_edge(t.c,t.a,p,side,scale,(flags & 32u)!=0u);
    let cov = min(ab,min(bc,ca))*clip_cov;
    if cov <= 0.0005 { discard; }
    if all(t.ink_a == t.ink_b) && all(t.ink_a == t.ink_c) { return f16x4(t.ink_a)*cov; }
    let a = ink_cross(t.c-t.b,p-t.b)/area;
    let c = ink_cross(t.b-t.a,p-t.a)/area;
    let w = max(vec3f(a,1-a-c,c),vec3f(0));
    let color = f16x4(t.ink_a)*w.x + f16x4(t.ink_b)*w.y + f16x4(t.ink_c)*w.z;
    return color*(cov/max(w.x+w.y+w.z,1e-6));
}
