-- The ink's moves as functions of time, and their compilation into keyframes.
--
-- A move takes the ink from one edge to another (or from nothing to the first edge). `frame(t)`
-- returns every blob's shape at t seconds into the move; at t >= T it is the destination's rest.
-- `compile` samples it at 30 Hz into linear keyframe lists, one per node property, with `run` set
-- to the move's generation: the engine plays them on its own frames, no Lua runs per frame, and
-- the same move rebuilds a byte-identical list on any later reload, so nothing replays.
--
-- Blobs: H and V are the two stroke arms (V is the rail; H is the bar, the dock and the gathered
-- drop), sw1..4 the pressure swells on whichever arm leads, hd1..2 heavier heads at moving ends,
-- tail the climbing drop's tapered tail (a stroked path), b<i> and n<i> the workspace drops and necks, act and actn the
-- active drop and its neck.
local G = require("lib.geom")
local M = {}

local function clamp(v, a, b) return math.max(a or 0, math.min(b or 1, v)) end
local function lerp(a, b, p) return a + (b - a) * p end
local function seg(t, a, b) return clamp((t - a) / (b - a)) end
local function io(p) return p < 0.5 and 4 * p ^ 3 or 1 - (-2 * p + 2) ^ 3 / 2 end
local function out(p) return 1 - (1 - p) ^ 3 end
local function back(p) local c = 1.5; return 1 + (c + 1) * (p - 1) ^ 3 + c * (p - 1) ^ 2 end
M.io, M.out, M.seg = io, out, seg

local function mix(p, q, s) return { x = lerp(p.x, q.x, s), y = lerp(p.y, q.y, s), w = lerp(p.w, q.w, s), h = lerp(p.h, q.h, s) } end
local function drop(cx, cy, d) return { x = cx - d / 2, y = cy - d / 2, w = d, h = d } end
local function dot(cx, cy) return { x = cx, y = cy, w = 0, h = 0 } end
local function centre(r) return r.x + r.w / 2, r.y + r.h / 2 end
local function still(x, y) return { x1 = x, y1 = y, x2 = x, y2 = y, w = 0 } end

-- The corners the rail turns at, as the stroke-thick circle the arms pass through.
local function corner(which, H)
    if which == "tl" then return drop(31 + G.TH / 2, 31 + G.TH / 2, G.TH) end
    return drop(31 + G.TH / 2, H - 113 + G.DOCK_TH / 2, 50)
end

-- Every drop's resting circle and neck on `edge` (active drop included), as blob shapes.
local function drops(o, edge, ctx, scale_of)
    local n, a, W, H = ctx.n, ctx.a, ctx.W, ctx.H
    for i = 0, n - 1 do
        local x, y, r = scale_of(i)
        o["b" .. i] = { cx = x, cy = y, r = r }
        local k = clamp((r / G.BR - 0.75) / 0.25)
        o["n" .. i] = (edge and k > 0) and G.neck(edge, x, y, G.NECK * k, W, H) or dot(x, y)
    end
    local ab = o["b" .. a]
    if ab then
        local sx, sy = 0, 0
        if edge then sx, sy = G.sag(edge) end
        local r = ab.r * G.ACT
        o.act = { cx = ab.cx + sx, cy = ab.cy + sy, r = r }
        local k = clamp((ab.r / G.BR - 0.75) / 0.25)
        o.actn = (edge and k > 0) and G.neck(edge, ab.cx + sx, ab.cy + sy, G.ACT_NECK * k, W, H) or dot(ab.cx, ab.cy)
    end
end

local function swells(o, arm)
    for k = 1, 4 do
        if arm and arm.w > 0 then
            o["sw" .. k] = G.press(arm, k)
        else
            local cx, cy = arm and centre(arm) or 0, 0
            o["sw" .. k] = { cx = cx, cy = cy, rx = 0, ry = 0 }
        end
    end
end

-- The ink at rest on `edge` ("none": gathered above the frame, invisible).
function M.rest(edge, ctx)
    local W, H = ctx.W, ctx.H
    local o = {}
    local tl = corner("tl", H)
    local tlx, tly = centre(tl)
    if edge == "none" then
        o.H, o.V = dot(W / 2, -60), dot(tlx, tly)
        drops(o, nil, ctx, function(i) local x = G.bead("top", i, ctx.n, W, H); return x, 52, 0 end)
    else
        local s = G.stroke(edge, W, H)
        if edge == "left" then
            o.V = s
            o.H = dot(tlx, tly)
        else
            o.H = s
            o.V = dot(tlx, tly)
        end
        drops(o, edge, ctx, function(i) local x, y = G.bead(edge, i, ctx.n, W, H); return x, y, G.BR end)
    end
    swells(o, edge == "none" and nil or (edge == "left" and o.V or o.H))
    for k = 1, 2 do o["hd" .. k] = { cx = tlx, cy = tly, r = 0 } end
    o.tail = still(W / 2, 52)
    return o
end

-- Drops sinking into `edge`'s stroke from t0, staggered.
local function sink(edge, ctx, t, t0)
    return function(i)
        local x, y = G.bead(edge, i, ctx.n, ctx.W, ctx.H)
        local fx, fy = G.foot(edge, x, y, ctx.W, ctx.H)
        local s = io(seg(t, t0 + i * 0.05, t0 + 0.32 + i * 0.05))
        return lerp(x, fx, s), lerp(y, fy, s), G.BR * (1 - s)
    end
end

-- Drops dripping out of `edge`'s stroke from t0, `step` s apart, each over `dur` s, with a little
-- overshoot.
local function drip(edge, ctx, t, t0, step, dur)
    step, dur = step or 0.14, dur or 0.55
    return function(i)
        local x, y = G.bead(edge, i, ctx.n, ctx.W, ctx.H)
        local fx, fy = G.foot(edge, x, y, ctx.W, ctx.H)
        local s = seg(t, t0 + i * step, t0 + dur + i * step)
        if s <= 0 then return fx, fy, 0 end
        return lerp(fx, x, out(s)), lerp(fy, y, out(s)), G.BR * back(s)
    end
end

local function pulse(t, a, b) return math.sin(math.pi * seg(t, a, b)) end

-- top <-> left: the old arm runs into the top-left corner while the new one runs out of it.
local function turn_tl(from, to)
    local D1, D2, DRIP = { 0.05, 0.9 }, { 0.45, 1.4 }, 1.45
    return {
        T = DRIP + 0.55 + 0.14 * 5 + 0.05,
        letters_out = 0, letters_in = 1.45,
        -- The new arm's reserve first; the old one goes once its arm has drained into the corner
        -- (released first, the windows rose under the elbow and it cut across a window's title).
        zones = { { 0.62, "hold" }, { 0.9, to } },
        frame = function(t, ctx)
            local W, H = ctx.W, ctx.H
            local C = corner("tl", H)
            local A, B = G.stroke(from, W, H), G.stroke(to, W, H)
            local old = mix(A, C, io(seg(t, D1[1], D1[2])))
            local new = mix(C, B, io(seg(t, D2[1], D2[2])))
            local o = {}
            if from == "top" then o.H, o.V = old, new else o.V, o.H = old, new end
            if t < D2[1] then
                if from == "top" then o.V = dot(centre(C)) else o.H = dot(centre(C)) end
            end
            if t >= D1[2] then
                if from == "top" then o.H = dot(centre(C)) else o.V = dot(centre(C)) end
            end
            drops(o, t < DRIP and from or to, ctx, t < DRIP and sink(from, ctx, t, 0) or drip(to, ctx, t, DRIP))
            swells(o, t < D1[2] and old or new)
            -- Heads where each arm's end is moving.
            local p1, p2 = pulse(t, D1[1], D1[2]), pulse(t, D2[1], D2[2])
            if from == "top" then
                o.hd1 = { cx = old.x + old.w - 22, cy = old.y + G.TH / 2, r = 28 * p1 }
                o.hd2 = { cx = new.x + G.TH / 2, cy = new.y + new.h - 22, r = 29 * p2 }
            else
                o.hd1 = { cx = old.x + G.TH / 2, cy = old.y + old.h - 22, r = 28 * p1 }
                o.hd2 = { cx = new.x + new.w - 22, cy = new.y + G.TH / 2, r = 29 * p2 }
            end
            o.tail = still(W / 2, 52)
            return o
        end,
    }
end

-- left <-> bottom: the rail drains into the bottom-left corner and runs along the bottom, then
-- slides into the centred dock, pooling thicker. Reversed for bottom -> left.
local function turn_bl(from, to)
    local DRIP = 1.75
    return {
        T = DRIP + 0.55 + 0.14 * 5 + 0.05,
        letters_out = 0, letters_in = 1.75,
        zones = { { 0.75, "mid" }, { 1.25, to } },
        frame = function(t, ctx)
            local W, H = ctx.W, ctx.H
            local C = corner("bl", H)
            local R, D = G.stroke("left", W, H), G.stroke("bottom", W, H)
            local o = {}
            local rail, run
            if from == "left" then
                rail = mix(R, C, io(seg(t, 0.05, 0.85)))
                local s2, s3 = io(seg(t, 0.45, 1.2)), io(seg(t, 1.05, 1.65))
                local x = lerp(C.x, D.x, s3)
                local right = lerp(C.x + C.w, D.x + D.w, s2)
                run = { x = x, y = lerp(C.y, D.y, s2), w = right - x, h = lerp(C.h, D.h, s2) }
                if t < 0.45 then run = dot(centre(C)) end
                if t >= 0.85 then rail = dot(centre(C)) end
                o.V, o.H = rail, run
                swells(o, t < 0.85 and rail or run)
                o.hd1 = { cx = rail.x + G.TH / 2, cy = rail.y + 22, r = 25 * pulse(t, 0.05, 0.85) }
                o.hd2 = { cx = run.x + run.w - 29, cy = run.y + run.h / 2, r = 30 * pulse(t, 0.45, 1.2) }
            else
                local s1, s2 = io(seg(t, 0.05, 0.6)), io(seg(t, 0.4, 1.1))
                local right = lerp(D.x + D.w, C.x + C.w, s2)
                local x = lerp(D.x, C.x, s1)
                run = { x = x, y = lerp(D.y, C.y, s2), w = right - x, h = lerp(D.h, C.h, s2) }
                rail = mix(C, R, io(seg(t, 0.85, 1.65)))
                if t >= 1.1 then run = dot(centre(C)) end
                if t < 0.85 then rail = dot(centre(C)) end
                o.V, o.H = rail, run
                swells(o, t < 1.1 and run or rail)
                o.hd1 = { cx = run.x + run.w - 29, cy = run.y + run.h / 2, r = 30 * pulse(t, 0.4, 1.1) }
                o.hd2 = { cx = rail.x + G.TH / 2, cy = rail.y + 22, r = 25 * pulse(t, 0.85, 1.65) }
            end
            drops(o, t < DRIP and from or to, ctx, t < DRIP and sink(from, ctx, t, 0) or drip(to, ctx, t, DRIP))
            o.tail = still(W / 2, 52)
            return o
        end,
    }
end

-- top <-> bottom: the stroke gathers into one drop, which travels to the other edge trailing a
-- tapered tail (thick near the drop) and spreads into the new stroke. The tail is one stroke from
-- the drop back to where the drop was LAG seconds ago, narrowing along its whole length.
local LAG, TAIL_W = 0.14, 50
local function gather(from, to)
    local G1, TR, SP, DRIP = { 0.1, 0.6 }, { 0.6, 1.15 }, { 1.15, 1.8 }, 1.85
    local function stroke_at(t, ctx)
        local W, H = ctx.W, ctx.H
        local A, B = G.stroke(from, W, H), G.stroke(to, W, H)
        local ax, ay = centre(A)
        local bx, by = centre(B)
        local da, db = (from == "bottom") and 60 or 53, (to == "bottom") and 60 or 53
        if t < G1[2] then return mix(A, drop(W / 2, ay, da), io(seg(t, G1[1], G1[2]))) end
        if t < TR[2] then
            local s = io(seg(t, TR[1], TR[2]))
            return drop(W / 2, lerp(ay, by, s), lerp(da, db, s))
        end
        return mix(drop(W / 2, by, db), B, io(seg(t, SP[1], SP[2])))
    end
    return {
        T = DRIP + 0.55 + 0.14 * 5 + 0.05,
        letters_out = 0, letters_in = 1.6,
        zones = { { 0.5, "mid" }, { 1.3, to } },
        frame = function(t, ctx)
            local W, H = ctx.W, ctx.H
            local o = {}
            o.H = stroke_at(t, ctx)
            local tlc = corner("tl", H)
            o.V = dot(centre(tlc))
            drops(o, t < DRIP and from or to, ctx, t < DRIP and sink(from, ctx, t, 0) or drip(to, ctx, t, DRIP))
            swells(o, (t < G1[1] or t >= SP[2]) and o.H or nil)
            local climb = math.sin(math.pi * seg(t, TR[1], TR[2] + 0.05))
            local cx, cy = centre(o.H)
            local _, qy = centre(stroke_at(math.max(0, t - LAG), ctx))
            o.tail = { x1 = cx, y1 = cy, x2 = cx, y2 = qy, w = TAIL_W * climb }
            o.hd1 = { cx = cx, cy = cy, r = 0 }
            o.hd2 = { cx = cx, cy = cy, r = 0 }
            return o
        end,
    }
end

-- The drop-in when the shell starts: one drop falls from just above the frame, its tip in from the
-- first frame, spreads into the stroke, and the workspace drops drip out of it quickly.
local function intro(to)
    local FALL, SP, DRIP, STEP, DUR, TOP = { 0.0, 0.36 }, { 0.36, 0.92 }, 0.95, 0.1, 0.45, -22
    local function fall(t) return seg(t, FALL[1], FALL[2]) ^ 2 end
    return {
        T = DRIP + DUR + STEP * 5 + 0.05,
        letters_out = 0, letters_in = 0.9,
        zones = { { 0.6, to } },
        frame = function(t, ctx)
            local W, H = ctx.W, ctx.H
            local B = G.stroke(to, W, H)
            local bx, by = centre(B)
            local o = {}
            if t < FALL[2] then
                local s = fall(t)
                o.H = drop(bx, lerp(TOP, by, s), lerp(50, 56, s))
            else
                o.H = mix(drop(bx, by, 56), B, io(seg(t, SP[1], SP[2])))
            end
            local tlc = corner("tl", H)
            o.V = dot(centre(tlc))
            drops(o, to, ctx, drip(to, ctx, t, DRIP, STEP, DUR))
            swells(o, t >= SP[1] and o.H or nil)
            -- A short tail while it falls.
            local w = math.sin(math.pi * seg(t, 0.06, 0.46))
            local cx, cy = centre(o.H)
            local qy = lerp(TOP, by, fall(math.max(0, t - LAG)))
            o.tail = { x1 = cx, y1 = cy, x2 = cx, y2 = qy, w = TAIL_W * 0.8 * w }
            o.hd1 = { cx = cx, cy = cy, r = 0 }
            o.hd2 = { cx = cx, cy = cy, r = 0 }
            return o
        end,
    }
end

function M.move(from, to)
    if from == "none" then return intro(to) end
    local pair = from .. ">" .. to
    if pair == "top>left" or pair == "left>top" then return turn_tl(from, to) end
    if pair == "left>bottom" or pair == "bottom>left" then return turn_bl(from, to) end
    return gather(from, to)
end

-- Node properties for one blob shape: pills are rects with radius 8192 (held to half the short
-- side); circles are pills of equal sides; ellipses are circles scaled about their centre.
function M.props(shape)
    if shape.x1 then
        local len = math.sqrt((shape.x2 - shape.x1) ^ 2 + (shape.y2 - shape.y1) ^ 2)
        return { commands = { { op = "M", points = { shape.x1, shape.y1 } }, { op = "L", points = { shape.x2, shape.y2 } } },
            stroke_width = math.max(0, shape.w), taper_end = math.max(0, len) }
    end
    if shape.rx then
        local d = 2 * math.max(0.01, math.min(shape.rx, shape.ry))
        return { translate = { x = shape.cx - d / 2, y = shape.cy - d / 2 }, width = d, height = d,
            scale = { x = shape.rx * 2 / d, y = shape.ry * 2 / d } }
    end
    if shape.r then
        local d = 2 * math.max(0, shape.r)
        return { translate = { x = shape.cx - d / 2, y = shape.cy - d / 2 }, width = d, height = d }
    end
    return { translate = { x = shape.x, y = shape.y }, width = math.max(0, shape.w), height = math.max(0, shape.h),
        radius = shape.radius }
end

local HZ = 30
local function round(v) return math.floor(v * 4 + 0.5) / 4 end
local function snap(p)
    if type(p) ~= "table" then return round(p) end
    if p.x then return { x = round(p.x), y = round(p.y) } end
    local o = {}
    for i, c in ipairs(p) do o[i] = { op = c.op, points = { round(c.points[1]), round(c.points[2]) } } end
    return o
end

local function size_of(s)
    if s.x1 then return s.w end
    if s.rx then return math.min(s.rx, s.ry) end
    if s.r then return s.r end
    return math.min(s.w, s.h)
end
local function centre_of(s)
    if s.x1 then return s.x1, s.y1 end
    if s.rx or s.r then return s.cx, s.cy end
    return s.x + s.w / 2, s.y + s.h / 2
end
local function recentred(s, cx, cy)
    local c = {}
    for k, v in pairs(s) do c[k] = v end
    if s.x1 then
        c.x1, c.y1, c.x2, c.y2 = cx, cy, cx, cy
    elseif s.rx or s.r then
        c.cx, c.cy = cx, cy
    else
        c.x, c.y = cx - s.w / 2, cy - s.h / 2
    end
    return c
end

-- A blob with no size sits where it next shows, so a 33 ms segment never slides a growing blob
-- across the frame; the first frame after it vanishes stays where it last showed, so it shrinks
-- in place and only jumps while it has no size. (Recentring that frame on the next appearance
-- drew a half-size blob midway for one frame: the dock's swells over the windows at the climb.)
local function settle(frames, id)
    local n = #frames
    local shown = {}
    for k = 1, n do shown[k] = size_of(frames[k][id]) >= 0.3 end
    for k = 1, n do
        if not shown[k] then
            local j
            if k > 1 and shown[k - 1] then
                j = k - 1
            else
                j = k + 1
                while j <= n and not shown[j] do j = j + 1 end
                if j > n then
                    j = k - 1
                    while j >= 1 and not shown[j] do j = j - 1 end
                end
            end
            if j >= 1 and j <= n then frames[k][id] = recentred(frames[k][id], centre_of(frames[j][id])) end
        end
    end
end

-- Keyframe entries for every blob over `move`: { [id] = { translate = entry, width = ..., ... } }.
function M.compile(move, ctx, run)
    local steps = math.ceil(move.T * HZ)
    local frames = {}
    for k = 1, steps do
        frames[k] = move.frame(k / HZ, ctx)
    end
    for id in pairs(frames[1]) do settle(frames, id) end
    local out_ = {}
    for id in pairs(frames[1]) do
        local lists = {}
        for k = 1, steps do
            local ms = math.floor(k * 1000 / HZ + 0.5) - math.floor((k - 1) * 1000 / HZ + 0.5)
            for prop, v in pairs(M.props(frames[k][id])) do
                lists[prop] = lists[prop] or { "current" }
                lists[prop][#lists[prop] + 1] = { value = snap(v), duration = ms }
            end
        end
        local entries = {}
        for prop, list in pairs(lists) do
            entries[prop] = { keyframes = list, duration = 33, easing = "linear", run = run }
        end
        out_[id] = entries
    end
    return out_
end

return M
