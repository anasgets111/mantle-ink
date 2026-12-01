-- The pen's hand, shared by the controls (lib/controls.lua) and anything else drawn in paper on the
-- ink: seeded jitter, smooth curves through jittered points, lettering, timing.
--
-- Every jitter is a fixed hash of a seed, so a stroke draws the same on every pass and every reload.
-- Colours are never written here: callers pass a palette signal (lib/palette.lua's `of`) and a
-- role name, and get a signal of that role's colour back.
--
-- Tapered strokes (ENGINE.md, rigs/controls-kit/probe): where a taper reaches full width, a stroke
-- can draw a 1 px hair across itself or a speck beside it, seen on curves, on one `A` arc, and on a
-- straight `L` that slopes. Seen nowhere on an exactly level line. So here a tapered stroke whose
-- trims move is level wherever a taper ends: `P.rule` is one level `L`, and `P.track` starts with a
-- level lead-in longer than any start taper put on it. The busy nib takes no taper at all.
local P = {}

P.SERIF = "P052"
-- letters.lua's measure: P052's capitals and figures sit 0.145 em above the line box's middle.
P.OPTICAL = 0.145

-- Durations are multiplied by P.SLOW (1 in the shell). A test config sets it, before building any
-- control, to stretch every motion for grabbing frames.
P.SLOW = 1
function P.ms(x) return math.max(1, math.floor(x * P.SLOW + 0.5)) end
function P.ease(d, easing, delay)
    return { duration = P.ms(d), easing = easing or "out_quad", delay = delay and P.ms(delay) or nil }
end
-- Keyframes with every duration stretched: frames are bare values or { value, duration, easing }.
-- `extra` adds `run`, `loops` or `delay` (stretched).
function P.keys(frames, d, easing, extra)
    local f = {}
    for i, v in ipairs(frames) do
        if type(v) == "table" and v.value ~= nil then
            f[i] = { value = v.value, duration = v.duration and (v.duration == 0 and 0 or P.ms(v.duration)) or nil, easing = v.easing }
        else
            f[i] = v
        end
    end
    local e = { keyframes = f, duration = P.ms(d), easing = easing or "linear" }
    for k, v in pairs(extra or {}) do e[k] = (k == "delay") and P.ms(v) or v end
    return e
end

function P.clamp(v, a, b) return math.max(a, math.min(b, v)) end

-- A fixed hash in [0, 1): the hand. The same (i, seed) always gives the same number.
function P.hash(i, s)
    local x = math.sin(i * 12.9898 + (s or 0) * 78.233) * 43758.5453
    return x - math.floor(x)
end

-- A seed from a string, so each control's strokes differ from its neighbours' but stay its own.
function P.seed(name)
    local h = 7
    for i = 1, #name do h = (h * 31 + name:byte(i)) % 9973 end
    return h
end

-- One role of the palette as a signal of its colour, optionally with an alpha suffix (0..1), for
-- the few properties that take a colour but no opacity (a placeholder). `name` may be a signal of a
-- role.
function P.role(pal, name, alpha)
    if name ~= nil and type(name) ~= "string" then
        -- The role itself a signal ("pen" or "verm"): a reading that turns to a warning.
        local suffix = alpha and string.format("%02x", math.floor(alpha * 255 + 0.5)) or ""
        return computed({ pal, name }, function(p, n) return (p[n] or p.pen) .. suffix end)
    end
    if not alpha then return pal:map(function(p) return p[name] end) end
    local suffix = string.format("%02x", math.floor(alpha * 255 + 0.5))
    return pal:map(function(p) return p[name] .. suffix end)
end

-- A counter that goes up each time `sig` changes value: a keyframe entry's `run`.
function P.runs(sig)
    local n, last = 0, sig:get()
    return sig:map(function(v)
        if v ~= last then n, last = n + 1, v end
        return n
    end)
end

-- Text whose capitals sit centred on y, starting at x (or centred on it, or ending at it):
-- popups.lua's P.label, coloured by a role. `o`: width, align, italic, spacing, opacity, animate,
-- role (default "pen"), geometry (then the text is content-sized, so the geometry is the ink's),
-- elide (true: one line, cut at the end with an ellipsis).
function P.label(pal, content, x, y, size, o)
    o = o or {}
    local w, h = o.width or 300, size * 1.5
    local align = o.align or "start"
    local left = align == "center" and x - w / 2 or (align == "end" and x - w or x)
    local t = { content = content, font = P.SERIF, italic = o.italic or false, font_size = size,
        letter_spacing = o.spacing or 0, foreground = P.role(pal, o.role or "pen"), text_align = align, align_v = "center",
        translate = { x = 0, y = size * P.OPTICAL } }
    if o.elide then t.elide = "end" end
    if o.geometry then
        t.geometry = o.geometry
        t.align_h = align == "center" and "center" or (align == "end" and "end" or "start")
    else
        t.width = w
    end
    return rect {
        width = w, height = h, translate = { x = left, y = y - h / 2 }, opacity = o.opacity or 1,
        animate = o.animate, hittable = false, children = { text(t) },
    }
end

-- A smooth open curve through points { {x, y}, ... } (Catmull-Rom as cubics).
function P.smooth(pts)
    local c = { { op = "M", points = { pts[1][1], pts[1][2] } } }
    local n = #pts
    for i = 1, n - 1 do
        local p0, p1, p2, p3 = pts[math.max(1, i - 1)], pts[i], pts[i + 1], pts[math.min(n, i + 2)]
        c[#c + 1] = { op = "C", points = {
            p1[1] + (p2[1] - p0[1]) / 6, p1[2] + (p2[2] - p0[2]) / 6,
            p2[1] - (p3[1] - p1[1]) / 6, p2[2] - (p3[2] - p1[2]) / 6,
            p2[1], p2[2] } }
    end
    return c
end

-- A ring drawn by hand: an open curve from `start` degrees round `sweep` degrees (past 360 it
-- overlaps its start), its radius wandering by `amp` px and drifting out by `drift` px over the lap,
-- so the overlap lies just outside the start as a pen's does. Never trim it while tapered.
function P.ring(cx, cy, r, seed, o)
    o = o or {}
    local a0, sweep = o.start or -110, o.sweep or 384
    local amp, drift = o.amp or (0.07 * r), o.drift or 0
    local n = math.max(10, math.floor(sweep / 22))
    local ph1, ph2 = P.hash(seed, 1) * 6.283, P.hash(seed, 2) * 6.283
    local pts = {}
    for i = 0, n do
        local t = i / n
        local a = math.rad(a0 + sweep * t)
        local rr = r + amp * (0.7 * math.sin(2 * a + ph1) + 0.3 * math.sin(3 * a + ph2)) + drift * t
        pts[#pts + 1] = { cx + rr * math.cos(a), cy + rr * math.sin(a) * (o.squash or 1) }
    end
    return P.smooth(pts)
end

-- A ruled line from (x0, y) to (x1, y): one level `L`, so it may be tapered and trimmed at once.
function P.rule(x0, x1, y)
    return { { op = "M", points = { x0, y } }, { op = "L", points = { x1, y } } }
end

-- A pen track from (x0, y) to (x1, y): a level lead-in `lead` px long (longer than any start taper
-- drawn on it), then one cubic that leaves it level and bows by up to `amp` px on its way to x1. Its
-- length is within a pixel of x1 - x0, so a trim fraction is an x fraction to well under a pixel.
function P.track(x0, x1, y, seed, amp, lead)
    amp, lead = amp or 1.6, lead or 24
    local lx = x0 + lead
    local span = x1 - lx
    local b = (P.hash(seed, 7) - 0.5) * 2 * amp * 1.6
    return {
        { op = "M", points = { x0, y } },
        { op = "L", points = { lx, y } },
        { op = "C", points = { lx + span / 3, y, lx + 2 * span / 3, y + b, x1, y } },
    }
end

-- A path in a role's colour: `o` is the path's properties beyond the box and the commands.
function P.stroke(pal, w, h, commands, o)
    local p = { width = w, height = h, commands = commands, stroke = P.role(pal, (o and o.role) or "pen"), stroke_width = 2,
        stroke_cap = "round", stroke_join = "round", hittable = false }
    for k, v in pairs(o or {}) do if k ~= "role" then p[k] = v end end
    return path(p)
end

return P
