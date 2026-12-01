// One ink: an `effect.shader` over one icon that redraws it as one colour, the owner's pick from
// rigs/icons (DESIGN.md): "cut" with auto polarity. The icon is levelled on its own (a 16x16 grid
// of taps gives the luminance range of its opaque pixels), cut at the middle, and its silhouette
// keeps a `rimw` px rim, so a disc icon becomes a ring with its glyph inside. The end fewer pixels
// sit at takes the mark, so the drawing is the same by day and by night. An icon whose taps span
// little luminance (a symbolic icon, a monochrome tray glyph) is one flat full mark. Loops are
// bounded constants. `mark` by day and `mark_n` by night, blended by u_progress, which the shell
// tweens with the palette (params snap: rigs/night).
uniform vec3 mark;
uniform vec3 mark_n;
uniform float rimw;

float luma(vec3 c) { return dot(c, vec3(0.2126, 0.7152, 0.0722)); }

vec3 straight(vec4 c) { return c.a > 0.0 ? c.rgb / c.a : vec3(0.0); }

void main() {
    const int N = 16;
    float lo = 1.0, hi = 0.0, wsum = 0.0, lsum = 0.0;
    for (int j = 0; j < N; j++) {
        for (int i = 0; i < N; i++) {
            vec4 s = mantle_input((vec2(float(i), float(j)) + 0.5) / float(N));
            if (s.a > 0.5) {
                float l = luma(straight(s));
                lo = min(lo, l);
                hi = max(hi, l);
                lsum += l * s.a;
                wsum += s.a;
            }
        }
    }

    vec4 c = mantle_input(v_uv);
    float a = c.a;
    float range = hi - lo;
    bool flat_icon = range < 0.12;
    float n = flat_icon ? 1.0 : clamp((luma(straight(c)) - lo) / range, 0.0, 1.0);
    float light_share = flat_icon ? 0.0 : (lsum / max(wsum, 1e-4) - lo) / range;
    if (!flat_icon && light_share > 0.5) n = 1.0 - n;
    // Derivatives before any branch on the pixel (uniform control flow).
    float wn = clamp(fwidth(n) * 0.7, 0.03, 0.2);

    // The silhouette's inner rim: a pixel whose neighbours `rimw` px away leave the shape.
    vec2 px = max(rimw, 0.5) / u_size;
    float amin = 1.0;
    for (int k = 0; k < 8; k++) {
        float ang = float(k) * 0.785398;
        amin = min(amin, mantle_input(v_uv + vec2(cos(ang), sin(ang)) * px).a);
    }
    float rim = rimw > 0.0 ? 1.0 - smoothstep(0.35, 0.85, amin) : 0.0;

    float tone = flat_icon ? 1.0 : max(smoothstep(0.5 - wn, 0.5 + wn, n), rim);
    vec3 m = mix(mark, mark_n, clamp(u_progress, 0.0, 1.0));
    fragColor = vec4(m * tone * a, tone * a);
}
