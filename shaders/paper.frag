// Paper with fine grain, faint long fibres and a soft vignette, all a pure function of the screen
// pixel (the same hash as ink.frag), so nothing swims. The draft's feTurbulence pair (0.8 grain at
// 7.5 %, a 0.004 x 0.06 fibre field at 5 %) is approximated with value noise. Every param comes by
// day and by night (`_n`, lib/palette.lua), blended by u_progress (0 day, 1 night), which the shell
// tweens in step with the ink: params themselves snap (rigs/night).
uniform vec3 paper;
uniform vec3 paper_n;
uniform float grain;
uniform float grain_n;
uniform float fibre;
uniform float fibre_n;
uniform float vignette;
uniform float vignette_n;
uniform vec3 grain_tint;       // what the grain mixes towards
uniform vec3 grain_tint_n;
uniform vec3 fibre_tint;       // what the fibres mix towards
uniform vec3 fibre_tint_n;
uniform vec3 vignette_tint; // what the corners mix towards
uniform vec3 vignette_tint_n;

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
float vnoise(vec2 p) {
    vec2 i = floor(p), f = fract(p);
    vec2 u = f * f * (3.0 - 2.0 * f);
    return mix(mix(hash2(i), hash2(i + vec2(1, 0)), u.x), mix(hash2(i + vec2(0, 1)), hash2(i + vec2(1, 1)), u.x), u.y);
}

// The paper for one palette.
vec3 sheet(vec2 px, float g, float f, float v, vec3 base, float gs, float fs, float vs, vec3 gt, vec3 ft, vec3 vt) {
    vec3 col = base;
    // Zero-mean, so the paper averages to its base colour.
    col = mix(col, gt, (g - 0.5) * gs);
    col = mix(col, ft, f * fs);
    return mix(col, vt, v * vs);
}

void main() {
    vec2 px = floor(v_uv * u_size);
    // Grain: two octaves of per-pixel noise.
    float g = hash2(px) * 0.6 + hash2(floor(px / 2.0) + 311.0) * 0.4;
    // Fibres: value noise stretched along x, sharpened into thin streaks.
    vec2 fp = px * vec2(0.004, 0.06) * 1.2;
    float f = vnoise(fp) * 0.65 + vnoise(fp * 2.3 + 17.0) * 0.35;
    f = smoothstep(0.55, 0.85, f);
    // Vignette past 62 % of the way to the corners.
    vec2 d = (v_uv - vec2(0.5, 0.48)) * vec2(u_size.x / u_size.y, 1.0);
    float v = smoothstep(0.62, 1.0, length(d) / 0.8 * 0.9);
    vec3 day = sheet(px, g, f, v, paper, grain, fibre, vignette, grain_tint, fibre_tint, vignette_tint);
    vec3 night = sheet(px, g, f, v, paper_n, grain_n, fibre_n, vignette_n, grain_tint_n, fibre_tint_n, vignette_tint_n);
    fragColor = vec4(mix(day, night, clamp(u_progress, 0.0, 1.0)), 1.0);
}
