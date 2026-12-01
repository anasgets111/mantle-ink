#!/usr/bin/env python3
"""The wallpaper's pre-pass (rigs/paper's pen v3), run once per wallpaper and screen size by
paper.lua, as a child process: the renderer only ever decodes its screen-sized output.

    python3 -I prep.py SRC W H OUTDIR [--radius R] [--lines F] [--lines-night F] [--min-len N]
                                      [--lift L] [--lift-lines 0|1]

Writes OUTDIR/<key>.png and OUTDIR/<key>-n.png at exactly W x H (the picture cropped to cover) and
prints one JSON line of shader params. The first PNG's red is the lightness, levels stretched and
smoothed; green the pen lines by day; blue the pen lines at night. The second (grey) is the night
tone, curved and lifted (below):

    {"file": ..., "file_n": ..., "gamma": g, "gamma_n": gn, "line_eps": e, "line_eps_n": en,
     "stats": {...}}

- Levels: the 1st and 99th percentiles of lightness become black and white (stretched at most
  2.9x, so a flat ground's banding stays below the line threshold), so a pale or a dark picture
  still spans the tones; `gamma` (day) and `gamma_n` (night) then move its mean to the
  shader's targets (0.62 lightness by day, 0.3 brightness at night).
- Smoothing: two passes of a Kuwahara filter (radius R px) for the washes and hatching, so
  texture smaller than a few px (grass, gravel, grain) flattens into areas.
- Lines: a difference of Gaussians on the levelled lightness (not the smoothed one: Kuwahara
  erases outlines thinner than R), thresholded where about F of the screen would be ink, so a
  busy picture gets about as many lines as a calm one (clamped, so a flat picture does not draw
  its noise). Then every line shorter than --min-len px is dropped: dots and dashes go, shapes
  stay (scipy.ndimage).
- Night: v2's tone is the smoothed lightness curved so its mean is 0.3, and pale ink follows it,
  so a dark picture's large dark regions (a forest under a sunset sky) stay bare paper. The lift
  acts only on dark pictures: those with more than 20 % of the screen in neighbourhoods (about
  1/12 of the screen's height across) whose mean tone is under 0.15, fully from 32 %. In them,
  where a neighbourhood's mean tone is between about 0.04 and 0.3 (black space stays black), and
  the picture has texture at the 3 px scale (a flat ground stays bare, even beside a bright logo),
  the tone moves towards a local stretch (the mean to 0.5, one deviation to 0.75, at most 3.6x),
  never above 0.75, by up to --lift: fully a quarter of a deviation over the neighbourhood's mean,
  not at all from half a deviation under it. Fog between trunks gets wash and hatching, the
  trunks keep their tone, and the real highlights stay the brightest. The
  lifted tone is softened (sigma 2.5 px), so the stretch does not sharpen the Kuwahara steps or a
  JPEG's blocks into marks. With --lift-lines 1, lines from the lifted tone are added to v2's
  night lines where they pass a floor 2.5x v2's (so a compressed JPEG's blocks stay below it).
  Other pictures, and the brighter regions of dark ones, keep v2's night. --lift 0 is v2's night.

numpy, PIL and scipy, all three required (DESIGN.md, 2026-12-01): one missing prints
{"error": "module", "module": NAME} and exits 3, and the shell keeps plain paper. A source that
can't be read or decoded (or is too large for PIL's decompression-bomb guard) prints
{"error": "source", "detail": ...} and exits 2. stderr goes nowhere (process.capture drops it), so
every failure is on stdout.

The key covers the file's path, size and mtime, the size asked for, the options and VERSION, so a
repeat is a cache hit that reads one small JSON file before importing anything heavy. Files are
written under a temporary name and renamed, the JSON last, so a reader never sees half a file. Each
run keeps the KEEP most recently used results in OUTDIR and removes the rest. It runs niced, with
numpy's thread pools capped at THREADS.
"""
import hashlib
import json
import math
import os
import sys

THREADS = "4"  # numpy's pools (the machine has 20 cores; heavy jobs get at most 10)
for _v in ("OMP_NUM_THREADS", "OPENBLAS_NUM_THREADS", "MKL_NUM_THREADS"):
    os.environ.setdefault(_v, THREADS)

np = Image = ndimage = None  # imported after the cache check (heavy())

VERSION = 24  # rigs/paper's pen v3; the drawing is unchanged
KEEP = 8  # results kept in OUTDIR, by last use
KEY, KEY_N = 0.62, 0.3  # the shader's mean-lightness targets, day and night
LINE_PX = 1.3  # the pen preset's small Gaussian sigma (the large one is 1.6x)
# The night lift (see the top). Pairs are ramps: none at the first value, full at the second.
GATE = 0.15, 0.2, 0.32  # a neighbourhood is dark under the first; a picture's share of those
DARK = 0.3, 0.08  # a neighbourhood's mean tone: lifted under 0.3, fully under 0.08
VOID = 0.02, 0.06  # ... but not near black: black space stays black
DETAIL = 0.004, 0.012  # the unsmoothed tone's deviation over 3 px: a flat ground stays bare
MID, TOP = 0.5, 0.75  # where a neighbourhood's mean lands; the most a lifted tone gets
DEV_MIN, DEV_MIN_L = 0.07, 0.1  # deviation floors, tone and lines: stretch at most 3.6x, 2.5x
LIFT_LINE_LO = 0.015  # the lifted lines' threshold floor: v2's 0.006 times 2.5


def fail(code, **what):
    print(json.dumps(dict(what)))
    sys.exit(code)


def heavy():
    """numpy, PIL and scipy, or exit 3 naming the first one missing."""
    global np, Image, ndimage
    try:
        import numpy as np
        from PIL import Image
        from scipy import ndimage
    except ImportError as e:
        fail(3, error="module", module=(e.name or str(e)).split(".")[0])


def write_atomic(path, save):
    tmp = f"{path}.{os.getpid()}.tmp"
    try:
        save(tmp)
        os.replace(tmp, path)
    finally:
        if os.path.exists(tmp):
            os.remove(tmp)


def prune(outdir, keep):
    """Keep the `keep` results last used (their JSON's mtime); remove the rest and stray temps."""
    try:
        names = os.listdir(outdir)
    except OSError:
        return
    metas = []
    for n in names:
        if n.endswith(".json"):
            try:
                metas.append((os.stat(os.path.join(outdir, n)).st_mtime, n[:-5]))
            except OSError:
                pass
    metas.sort(reverse=True)
    old = {k for _, k in metas[keep:]}
    for n in names:
        k = n.split(".")[0].split("-")[0]
        if k in old or n.endswith(".tmp"):
            try:
                os.remove(os.path.join(outdir, n))
            except OSError:
                pass


def opts(argv):
    o = {"radius": 3, "lines": 0.07, "lines_night": 0.08, "min_len": 40, "lift": 1.0, "lift_lines": 1}
    pos, i = [], 0
    while i < len(argv):
        a = argv[i]
        if a.startswith("--"):
            o[a[2:].replace("-", "_")] = float(argv[i + 1])
            i += 2
        else:
            pos.append(a)
            i += 1
    return pos, o


def load_cover(path, w, h):
    """The picture over white, resized to cover w x h (centred) and cropped to it, as float RGB."""
    im = Image.open(path)
    s = max(w / im.width, h / im.height)
    rw, rh = max(w, math.ceil(im.width * s)), max(h, math.ceil(im.height * s))
    im.draft("RGB", (rw, rh))  # a JPEG decodes at 1/2, 1/4 or 1/8 when that still covers
    im = im.convert("RGBA")
    bg = Image.new("RGBA", im.size, (255, 255, 255, 255))
    im = Image.alpha_composite(bg, im).convert("RGB")
    im = im.resize((rw, rh), Image.LANCZOS, reducing_gap=3.0)
    x0, y0 = (rw - w) // 2, (rh - h) // 2
    im = im.crop((x0, y0, x0 + w, y0 + h))
    return np.asarray(im, dtype=np.float32) / 255.0


def box(a, n):
    """Mean over the n x n box whose bottom-right corner is each pixel (edges repeated)."""
    p = np.pad(a, ((n, 0), (n, 0)), mode="edge")
    c = np.cumsum(np.cumsum(p, axis=0, dtype=np.float64), axis=1)
    c = np.pad(c, ((1, 0), (1, 0)))
    s = c[n + 1:, n + 1:] - c[1:-n, n + 1:] - c[n + 1:, 1:-n] + c[1:-n, 1:-n]
    return (s / (n * n)).astype(np.float32)


def kuwahara(a, r):
    """Each pixel takes the mean of whichever of its four (r+1)-square quadrants varies least."""
    n = r + 1
    p = np.pad(a, r, mode="edge")
    m, m2 = box(p, n), box(p * p, n)
    v = m2 - m * m
    h, w = a.shape
    best_v = np.full(a.shape, np.inf, dtype=np.float32)
    out = np.zeros_like(a)
    for dy in (0, r):
        for dx in (0, r):
            # The quadrant ending at (y + dy, x + dx) in the padded frame.
            mv = m[r + dy:r + dy + h, r + dx:r + dx + w]
            vv = v[r + dy:r + dy + h, r + dx:r + dx + w]
            pick = vv < best_v
            best_v = np.where(pick, vv, best_v)
            out = np.where(pick, mv, out)
    return out


def blur(a, r):
    """Two passes of a centred (2r+1)-square box mean, edges repeated: a broad, cheap blur."""
    n = 2 * r + 1
    for _ in range(2):
        a = box(np.pad(a, r, mode="edge"), n)[2 * r:, 2 * r:]
    return a


def gauss(a, sigma):
    """Separable Gaussian, edges repeated."""
    r = max(1, int(math.ceil(sigma * 3)))
    k = np.exp(-0.5 * (np.arange(-r, r + 1) / sigma) ** 2).astype(np.float32)
    k /= k.sum()
    p = np.pad(a, ((0, 0), (r, r)), mode="edge")
    t = sum(k[i] * p[:, i:i + a.shape[1]] for i in range(2 * r + 1))
    p = np.pad(t, ((r, r), (0, 0)), mode="edge")
    return sum(k[i] * p[i:i + a.shape[0], :] for i in range(2 * r + 1))


def eps_for(d, share, lo=0.006, hi=0.05):
    """The DoG threshold that inks about `share` of the pixels (lines start at eps, full by 2.2
    eps, so a pixel counts from 1.6 eps), clamped."""
    q = float(np.percentile(d, 100.0 * (1.0 - share)))
    return min(hi, max(lo, q / 1.6))


def main():
    pos, o = opts(sys.argv[1:])
    src, w, h, outdir = pos[0], int(pos[1]), int(pos[2]), pos[3]
    try:
        st = os.stat(src)
        if not os.access(src, os.R_OK):
            raise PermissionError("not readable")
    except OSError as e:
        fail(2, error="source", detail=f"{type(e).__name__}: {e.strerror or e}")
    tag = f"{os.path.abspath(src)}|{st.st_size}|{st.st_mtime_ns}|{w}x{h}|{sorted(o.items())}|{VERSION}"
    key = hashlib.sha1(tag.encode()).hexdigest()[:16]
    os.makedirs(outdir, exist_ok=True)
    png, png_n, meta = (os.path.join(outdir, key + x) for x in (".png", "-n.png", ".json"))
    if os.path.exists(png) and os.path.exists(png_n) and os.path.exists(meta):
        with open(meta) as f:
            text = f.read().strip()
        os.utime(meta)  # last used, for prune()
        print(text)
        return

    try:
        os.nice(10)
    except OSError:
        pass
    heavy()
    try:
        rgb = load_cover(src, w, h)
    except Exception as e:  # not an image, truncated, or past PIL's decompression-bomb limit
        fail(2, error="source", detail=f"{type(e).__name__}: {e}")
    luma = rgb @ np.array([0.299, 0.587, 0.114], dtype=np.float32)
    lum = 0.6 * luma + 0.4 * rgb.max(axis=2)  # the shader's `chroma` 0.4
    sample = lum[::4, ::4]
    lo, hi = np.percentile(sample, 1), np.percentile(sample, 99)
    span = max(hi - lo, 0.35)  # at most 2.9x: more turns a flat ground's 8-bit steps into bands and lines
    mid = (lo + hi) / 2
    lo, hi = mid - span / 2, mid + span / 2
    lev = np.clip((lum - lo) / (hi - lo), 0.0, 1.0)

    r = int(o["radius"])
    s = kuwahara(kuwahara(lev, r), r) if r > 0 else lev
    mean = float(np.clip(s.mean(), 0.03, 0.97))
    g = min(2.5, max(0.35, math.log(KEY) / math.log(mean)))
    gn = min(4.0, max(0.35, math.log(KEY_N) / math.log(mean)))

    def dog(x):
        return gauss(x, LINE_PX) - gauss(x, LINE_PX * 1.6)

    def lines(resp, share, lo=0.006):
        """Line strength 0..1 for a DoG response that is positive on the inked side."""
        e = eps_for(resp[::2, ::2], share, lo)
        a = np.clip((resp - e) / (1.2 * e), 0.0, 1.0)
        before = float((a > 0.5).mean())
        if ndimage is not None and o["min_len"] > 0:
            lab, n = ndimage.label(a > 0.25, structure=np.ones((3, 3)))
            sizes = np.bincount(lab.ravel(), minlength=n + 1)
            keep = sizes >= o["min_len"]
            keep[0] = False
            a = a * keep[lab]
        return a, e, before, float((a > 0.5).mean())

    day, e, d0, d1 = lines(-dog(np.power(lev, g)), o["lines"])

    # Night: v2's tone, then the lift where the neighbourhood is dark (see the top).
    tn, tl = np.power(np.clip(s, 0, 1), gn), np.power(lev, gn)
    lifted, dark = 0.0, 0.0
    if o["lift"] > 0:
        r_l = max(8, round(h / 12))
        m = blur(tn, r_l)
        dark = float((m < GATE[0]).mean())
        gate = min(1.0, max(0.0, (dark - GATE[1]) / (GATE[2] - GATE[1])))
    if o["lift"] > 0 and gate > 0:
        sd = np.sqrt(np.maximum(blur(tn * tn, r_l) - m * m, 0.0))
        k, k_l = (1.0 / (4.0 * np.maximum(sd, d)) for d in (DEV_MIN, DEV_MIN_L))
        wpx = o["lift"] * gate * np.clip((DARK[0] - m) / (DARK[0] - DARK[1]), 0.0, 1.0)
        wpx *= np.clip((m - VOID[0]) / (VOID[1] - VOID[0]), 0.0, 1.0)
        mf = blur(tl, 3)
        sd_f = np.sqrt(np.maximum(blur(tl * tl, 3) - mf * mf, 0.0))
        wpx *= np.clip((sd_f - DETAIL[0]) / (DETAIL[1] - DETAIL[0]), 0.0, 1.0)

        def up(x, k):
            # What is lighter than its neighbourhood rises most (fog between trunks, a lit edge):
            # from half a deviation under its mean, fully from a quarter over it. What is darker
            # (the trunks) keeps its tone.
            above = np.clip(((x - m) * k * 4.0 + 0.5) / 0.75, 0.0, 1.0)
            return np.maximum(x, x + wpx * above * (np.clip(MID + (x - m) * k, 0.0, TOP) - x))
        t0 = tn
        # The stretch would sharpen the Kuwahara filter's small steps, and a JPEG's 8 px blocks,
        # into marks: soften the lifted tone after the stretch, and the lines' source before it
        # (so lifted regions get coarser lines), which is also stretched less.
        tn = up(tn, k)
        tn = tn + wpx * (gauss(tn, 2.5) - tn)
        if o["lift_lines"] > 0:
            tl_up = up(tl + wpx * (gauss(tl, 1.6) - tl), k_l)
        lifted = float((tn - t0 > 0.05).mean())
    night, en, n0, n1 = lines(dog(tl), o["lines_night"])
    if lifted > 0 and o["lift_lines"] > 0:
        # More lines where the lift raised the tone, but none weaker than v2's floor would
        # allow before the stretch: a compressed JPEG's blocks stay below it.
        more = lines(dog(tl_up), o["lines_night"], LIFT_LINE_LO)[0]
        night = np.maximum(night, more)
        n1 = float((night > 0.5).mean())

    rgbout = np.stack([s, day, night], axis=2)
    day_im = Image.fromarray((np.clip(rgbout, 0, 1) * 255 + 0.5).astype(np.uint8), "RGB")
    night_im = Image.fromarray((np.clip(tn, 0, 1) * 255 + 0.5).astype(np.uint8), "L")
    write_atomic(png, lambda t: day_im.save(t, format="PNG", compress_level=1))
    write_atomic(png_n, lambda t: night_im.save(t, format="PNG", compress_level=1))
    out = {
        "file": png, "file_n": png_n, "gamma": round(g, 4), "gamma_n": round(gn, 4),
        "line_eps": round(e, 5), "line_eps_n": round(en, 5),
        "stats": {"lo": round(float(lo), 3), "hi": round(float(hi), 3), "mean": round(mean, 3),
                  "ink_day": [round(d0, 4), round(d1, 4)], "ink_night": [round(n0, 4), round(n1, 4)],
                  "dark": round(dark, 4), "lifted": round(lifted, 4), "despeckle": ndimage is not None},
    }
    text = json.dumps(out)

    def save_meta(t):
        with open(t, "w") as f:
            f.write(text + "\n")
    write_atomic(meta, save_meta)
    prune(outdir, KEEP)
    print(text)


if __name__ == "__main__":
    main()
