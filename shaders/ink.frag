// The ink: turns the blurred blobs (the child layer's effect.blur) into one wet stroke. The input's
// alpha is the blurred coverage, its RGB / alpha the ink colour the blobs carry in their fills,
// so a colour tween on the fills glides through here. No clock. Each param comes by day and by
// night (`_n`), blended by u_progress (0 day, 1 night), which the shell tweens in step with the
// fills: params themselves snap (rigs/night).
uniform float thr;     // coverage where the edge sits
uniform float thr_n;
uniform vec3 lift;    // body minus rim colour: the body reads lighter than the rim
uniform vec3 lift_n;
uniform vec2 body;    // coverage range over which the rim turns into the body
uniform vec2 body_n;
uniform vec4 halo;    // rgb, peak alpha: the faint wet ring just outside the edge
uniform vec4 halo_n;
uniform float grain; // grain strength on the ink
uniform float grain_n;

// lowbias32: a 2D integer hash, so the grain is a fixed function of the screen pixel.
uint hash_u(uint x) {
    x ^= x >> 16u;
    x *= 0x7feb352du;
    x ^= x >> 15u;
    x *= 0x846ca68bu;
    x ^= x >> 16u;
    return x;
}
float hash2(vec2 p) {
    uvec2 q = uvec2(ivec2(p) + 8192);
    return float(hash_u(q.x * 1973u + hash_u(q.y))) / 4294967295.0;
}

void main() {
    float k = clamp(u_progress, 0.0, 1.0);
    float th = mix(thr, thr_n, k);
    vec3 li = mix(lift, lift_n, k);
    vec2 bo = mix(body, body_n, k);
    vec4 ha = mix(halo, halo_n, k);
    float gr = mix(grain, grain_n, k);
    vec4 c = mantle_input(v_uv);
    float a = c.a;
    // A one-pixel antialiased edge whatever the local slope of the blurred coverage. Taken before
    // any branch: a derivative in non-uniform control flow is undefined and speckles the paper.
    float w = max(fwidth(a) * 0.7, 0.004);
    if (a < 0.004) {
        fragColor = vec4(0.0);
        return;
    }
    vec3 ink = c.rgb / a;
    float m = smoothstep(th - w, th + w, a);
    vec2 px = floor(v_uv * u_size);
    // Two scales of grain: single pixels and 3 px clumps, both tied to the screen.
    float g = hash2(px) * 0.6 + hash2(floor(px / 3.0) + 517.0) * 0.4;
    vec3 col = ink + li * smoothstep(bo.x, bo.y, a) + (g - 0.5) * gr;
    float h = (1.0 - m) * ha.a * smoothstep(0.0, th, a) * smoothstep(0.0, th, a);
    fragColor = vec4(col * m + ha.rgb * h, m + h);
}
