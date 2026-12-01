// The wallpaper redrawn as ink on paper: rigs/paper's pen v3, the pre-pass route only (prep.py did
// the levels, the smoothing, the pen lines and the night tone at one texel per screen px), drawn on
// exactly paper.frag's paper (the same hash, the same params from lib/palette.lua), so where it lays
// no ink it matches the plain paper under it and fading it in shows only the drawing arriving.
//
// `wall` (red: lightness, green: day pen lines, blue: night pen lines) and `wall_n` (the night
// tone) are declared by the engine from the node's `images`; the shell binds them only once the
// pre-pass has landed, never the source picture. `u_progress` is the night blend (0 day, 1 night),
// tweened with the rest of the shell. Every density is scaled by `cap` (the stroke is the only full
// ink) and thinned out towards the screen's edges (`hush`), where the stroke lies. Loops have
// constant bounds; a handful of texture reads a pixel, paid only when the node redraws.
uniform vec3 paper;            // paper.frag's params (Pal.paper_params), day and night
uniform vec3 paper_n;
uniform float grain;
uniform float grain_n;
uniform float fibre;
uniform float fibre_n;
uniform float vignette;
uniform float vignette_n;
uniform vec3 grain_tint;
uniform vec3 grain_tint_n;
uniform vec3 fibre_tint;
uniform vec3 fibre_tint_n;
uniform vec3 vignette_tint;
uniform vec3 vignette_tint_n;
uniform vec3 ink;      // the day ink (the palette's fill)
uniform vec3 ink_n;    // the night ink (the palette's body)
uniform float tones;   // wash levels, paper included
uniform float wash;    // the darkest wash, before `cap`, day
uniform float wash_n;  // the same at night
uniform float wet;     // extra density at a wash's edge, as a share of one level
uniform float wobble;  // threshold jitter, in lightness
uniform float soft;    // half-width of a wash edge, in lightness
uniform float gran;    // how much the paper grain breaks up the wash
uniform float line;    // pen line density, before `cap`
uniform float gamma;   // the day tone curve, from the pre-pass
uniform float has_n;   // 1: `wall_n` holds the night tone; 0: night curves `wall`'s red by gamma_n
uniform float gamma_n; // the night tone curve, used only without `wall_n`
uniform float hatch;   // hatch density, before `cap`
uniform float hatch_n; // the same at night
uniform float hatch_px; // hatch spacing, px
uniform float hatch_at; // darkness where hatching starts; the cross starts 0.18 later
uniform float cap;     // the darkest the drawing gets by day
uniform float cap_n;   // the same at night
uniform float hush;    // px from the screen edge over which the drawing thins out, 0 = off
uniform float hush_floor; // the density left at the very edge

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

// paper.frag's paper for one palette, verbatim.
vec3 sheet(float g, float f, float v, vec3 base, float gs, float fs, float vs, vec3 gt, vec3 ft, vec3 vt) {
    vec3 col = base;
    col = mix(col, gt, (g - 0.5) * gs);
    col = mix(col, ft, f * fs);
    return mix(col, vt, v * vs);
}

// Screen px to image uv, scaled to cover the node with the aspect kept and centred. The pre-pass
// wrote the screen's size, so this is the identity unless the screen changed since.
vec2 cover(vec2 p, vec2 size) {
    vec2 a = max(size, vec2(1.0));
    float s = max(u_size.x / a.x, u_size.y / a.y);
    return (p - (u_size - a * s) * 0.5) / (a * s);
}

// One anti-aliased hatch family: lines along `dir`'s normal, `sp` apart, wobbling by hand.
float hatches(vec2 p, vec2 dir, float sp) {
    float u = dot(p, dir) + (vnoise(p * 0.035) - 0.5) * 2.4;
    float d = abs(fract(u / sp) - 0.5) * sp;
    return 1.0 - smoothstep(0.35, 1.15, d);
}

// Wash density for a darkness `t`: `tones - 1` steps, each a soft threshold with a wet rim.
float wash_of(float t, float aa) {
    float n = max(tones - 1.0, 1.0);
    float d = 0.0;
    for (int k = 1; k <= 4; k++) {
        if (float(k) > n) break;
        float th = (float(k) + 0.2) / (n + 1.0);
        float on = smoothstep(th - aa, th + aa, t);
        float rim = on * (1.0 - smoothstep(th + aa, th + aa + 0.05, t));
        d += (on + rim * wet) / n;
    }
    return d;
}

// Ink density 0..1 before the cap, from a tone `lw` (already curved) and a line strength `lmap`.
// By day ink follows darkness; at night (`bright`) the ink is the light.
float density(vec2 px, float lw, bool bright, float washv, float jit, float grn, float lmap, float hatchv) {
    float t = (bright ? lw : 1.0 - lw) + jit;
    float aa = max(fwidth(t) * 0.6, soft);
    float dw = wash_of(t, aa) * washv * mix(1.0, 0.75 + 0.5 * grn, gran);
    float dl = lmap * line;
    float th = (bright ? lw : 1.0 - lw) + jit * 0.5;
    float dh = hatches(px, vec2(0.7071, 0.7071), hatch_px) * smoothstep(hatch_at, hatch_at + 0.06, th);
    dh = max(dh, hatches(px + 3.0, vec2(0.7071, -0.7071), hatch_px) * smoothstep(hatch_at + 0.18, hatch_at + 0.24, th));
    dh *= hatchv;
    float dens = 1.0 - (1.0 - clamp(dw, 0.0, 1.0)) * (1.0 - clamp(dl, 0.0, 1.0)) * (1.0 - clamp(dh, 0.0, 1.0));
    return clamp(dens * (0.95 + 0.1 * grn), 0.0, 1.0);
}

void main() {
    vec2 px = floor(v_uv * u_size) + 0.5;
    float night = clamp(u_progress, 0.0, 1.0);

    // paper.frag's paper, from the same integer pixel.
    vec2 ip = floor(v_uv * u_size);
    float g = hash2(ip) * 0.6 + hash2(floor(ip / 2.0) + 311.0) * 0.4;
    vec2 fp = ip * vec2(0.004, 0.06) * 1.2;
    float f = smoothstep(0.55, 0.85, vnoise(fp) * 0.65 + vnoise(fp * 2.3 + 17.0) * 0.35);
    vec2 d = (v_uv - vec2(0.5, 0.48)) * vec2(u_size.x / u_size.y, 1.0);
    float v = smoothstep(0.62, 1.0, length(d) / 0.8 * 0.9);

    // prep.py's PNGs are opaque; a file that went missing (a cleared cache) samples vec4(0), which
    // would read as black, all ink by day: draw no ink there until the shell remakes it.
    vec4 t4 = texture(wall, cover(px, wall_size));
    vec3 t = t4.rgb;
    float here = step(0.5, t4.a);
    float jit = (vnoise(px / 46.0) - 0.5) * wobble + (vnoise(px / 17.0) - 0.5) * wobble * 0.3;
    float grn = hash2(floor(px / 2.0) + 97.0) * 0.5 + vnoise(px / 6.0) * 0.5;

    // The hush: the drawing thins out towards the screen's edges, along a brushy boundary, down to
    // `hush_floor` of its density at the edge.
    vec2 e2 = min(px, u_size - px);
    float e = min(e2.x, e2.y) + (vnoise(px / 70.0) - 0.5) * hush * 0.5;
    float quiet = (hush > 0.0 ? mix(hush_floor, 1.0, smoothstep(hush * 0.3, hush, e)) : 1.0) * here;

    vec3 col_d = vec3(0.0), col_n = vec3(0.0);
    if (night < 1.0) {
        vec3 pd = sheet(g, f, v, paper, grain, fibre, vignette, grain_tint, fibre_tint, vignette_tint);
        float lw = pow(clamp(t.r, 0.0, 1.0), gamma);
        float dens = density(px, lw, false, wash, jit, grn, t.g, hatch) * cap * quiet;
        col_d = mix(pd, ink, dens);
    }
    if (night > 0.0) {
        vec3 pn = sheet(g, f, v, paper_n, grain_n, fibre_n, vignette_n, grain_tint_n, fibre_tint_n, vignette_tint_n);
        vec4 tn = texture(wall_n, cover(px, wall_n_size));
        float lw = has_n > 0.5 ? tn.r : pow(clamp(t.r, 0.0, 1.0), gamma_n);
        float dens = density(px, lw, true, wash_n, jit, grn, t.b, hatch_n) * cap_n * quiet * (has_n > 0.5 ? step(0.5, tn.a) : 1.0);
        col_n = mix(pn, ink_n, dens);
    }
    fragColor = vec4(mix(col_d, col_n, night), 1.0);
}
