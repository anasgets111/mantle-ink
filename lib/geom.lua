-- Where the ink rests for each edge, in frame pixels: the strokes, the pressure swells, the
-- workspace drops and their necks, the active drop, the lettering anchors and the exclusive
-- zones. Numbers come from the HTML draft Ink was designed in (the demo's
-- reference/ink-draft.html, a 1600x900 frame) scaled by 1.2; edges that depend on the frame size
-- are measured from its right or bottom. The shell and the moves both read this module, so a blob
-- and its hit area agree.
local M = {}

M.TH = 43 -- stroke thickness
M.DOCK_TH = 58 -- the dock pools thicker
M.DOCK_W = 600
M.BR = 15 -- workspace drop radius
M.ACT = 1.42 -- the active drop is this much heavier
M.STEP = 67 -- drop spacing
M.NECK = 11 -- neck width: just over the ~10.8 px a lone strip needs to survive blur 8 at
-- threshold 0.5, so the waist is narrow but never breaks
M.ACT_NECK = 14

-- The four pressure swells: where along the stroke, and how much wider than it.
M.PRESS = { { 0.12, 1.12 }, { 0.38, 1.04 }, { 0.62, 1.16 }, { 0.86, 1.08 } }

function M.stroke(edge, W, H)
    if edge == "top" then return { x = 48, y = 31, w = W - 96, h = M.TH } end
    if edge == "left" then return { x = 31, y = 48, w = M.TH, h = H - 96 } end
    if edge == "bottom" then return { x = W / 2 - M.DOCK_W / 2, y = H - 113, w = M.DOCK_W, h = M.DOCK_TH } end
end

-- A swell on stroke `b`: an ellipse centred on it, never reaching past its ends.
function M.press(b, k)
    local f, m = M.PRESS[k][1], M.PRESS[k][2]
    local horiz = b.w >= b.h
    local th, L = math.min(b.w, b.h), math.max(b.w, b.h)
    local room = math.min(f, 1 - f) * (L - th) + th / 2 - 2
    local along = math.max(th / 2, math.min(th * 5, L / 5, room))
    local across = th / 2 * m
    if horiz then
        return { cx = b.x + th / 2 + f * (b.w - th), cy = b.y + b.h / 2, rx = along, ry = across }
    end
    return { cx = b.x + b.w / 2, cy = b.y + th / 2 + f * (b.h - th), rx = across, ry = along }
end

-- Drop i's centre (0-based) of n on `edge`.
function M.bead(edge, i, n, W, H)
    if edge == "top" then return 125 + i * M.STEP, 113 end
    if edge == "left" then return 115, 130 + i * M.STEP end
    if edge == "bottom" then return W / 2 + (i - (n - 1) / 2) * M.STEP, H - 151 end
end

-- Where a drop sinks to and drips from: its foot on the stroke's centre line.
function M.foot(edge, x, y, W, H)
    local b = M.stroke(edge, W, H)
    if edge == "left" then return b.x + b.w / 2, y end
    return x, b.y + b.h / 2
end

-- The active drop hangs a little lower than the others, away from the stroke.
M.SAG = 5
function M.sag(edge)
    if edge == "top" then return 0, M.SAG end
    if edge == "left" then return M.SAG, 0 end
    return 0, -M.SAG
end

-- How far the active drop moves to travel inside the stroke while it slides to another workspace:
-- its centre to 14 px off the stroke's centre line on the drops' side, so it runs along the bar as
-- a swell instead of dragging past the other drops' necks.
function M.lift(edge, W, H)
    local b = M.stroke(edge, W, H)
    local sx, sy = M.sag(edge)
    if edge == "top" then return 0, (b.y + b.h / 2 + 14) - (113 + sy) end
    if edge == "left" then return (b.x + b.w / 2 + 14) - (115 + sx), 0 end
    return 0, (b.y + b.h / 2 - 14) - (H - 151 + sy)
end

-- A neck from a drop at (x, y) to its foot on the stroke: a pill `width` thick, overlapping both.
function M.neck(edge, x, y, width, W, H)
    local fx, fy = M.foot(edge, x, y, W, H)
    if edge == "left" then
        local x0, x1 = math.min(fx, x), math.max(fx, x)
        return { x = x0, y = y - width / 2, w = x1 - x0, h = width }
    end
    local y0, y1 = math.min(fy, y), math.max(fy, y)
    return { x = x - width / 2, y = y0, w = width, h = y1 - y0 }
end

-- Exclusive zones per edge, as the draft's window rectangles imply with niri's 24 px gaps.
function M.zones(edge)
    if edge == "top" then return { top = 122, left = 60, right = 24, bottom = 24 } end
    if edge == "left" then return { top = 24, left = 125, right = 24, bottom = 24 } end
    if edge == "bottom" then return { top = 24, left = 48, right = 24, bottom = 130 } end
    return { top = 24, left = 24, right = 24, bottom = 24 }
end

-- A popup card blooming from (ax, ay) on the stroke: where it lands, its neck where it leaves the
-- stroke, and four swells on its sides. The draft's calendar card (anchor 1494,46; card 1140,100
-- 400x372; neck 1494,72 r21) is the pattern for every edge. A swell is a flat ellipse along a
-- side, `at` of the way along it, standing `out` px proud of it at rest: a pressure mark, not a
-- wart. `swell` scales them for smaller cards.
local SWELLS = {
    { side = "left", at = 0.26, along = 70, across = 22, out = 4 },
    { side = "right", at = 0.56, along = 76, across = 22, out = 5 },
    { side = "bottom", at = 0.42, along = 84, across = 24, out = 5 },
    { side = "left", at = 0.74, along = 48, across = 18, out = 3 }, -- ends clear of the corner's round
}
function M.card(edge, ax, ay, w, h, W, H, swell)
    local b = M.stroke(edge, W, H)
    local x, y, nx, ny
    if edge == "top" then
        x = (ax > W / 2) and (ax + 46 - w) or (ax - 46)
        y, nx, ny = b.y + b.h + 46, ax, b.y + b.h + 12
    elseif edge == "left" then
        x = b.x + b.w + 46
        y = (ay > H / 2) and (ay + 46 - h) or (ay - 46)
        nx, ny = b.x + b.w + 12, ay
    else
        -- Above the dock the drops hang between it and the card, so the card sits clear of them,
        -- and off-centre anchors open outward so two cards never meet.
        x, y, nx, ny = ax - w / 2, b.y - 84 - h, ax, b.y - 12
        if ax > W / 2 + 40 then x = ax - 46 elseif ax < W / 2 - 40 then x = ax + 46 - w end
    end
    x = math.max(48, math.min(W - 48 - w, x))
    y = math.max(48, math.min(H - 48 - h, y))
    local k, sw = swell or 1, {}
    for i, r in ipairs(SWELLS) do
        local side_len = (r.side == "left" or r.side == "right") and h or w
        sw[i] = { side = r.side, at = r.at, along = math.min(r.along * k, side_len * 0.3), across = r.across * k, out = r.out * k }
    end
    return { edge = edge, stroke = b, ax = ax, ay = ay, x = x, y = y, w = w, h = h, neck = { x = nx, y = ny, r = 25 }, sw = sw }
end

-- Lettering anchors on the stroke: the window title, the launcher's search glyph, the status
-- glyphs and the clock. The search glyph sits with the status glyphs on the bar and the dock, and
-- on the rail below the workspace drops.
function M.letters(edge, W, H)
    local b = M.stroke(edge, W, H)
    if edge == "top" then
        local r = b.x + b.w
        return {
            title = { x = b.x + 55, y = b.y + b.h / 2, size = 22 }, -- centred on the stroke
            search = { x = r - 344, y = b.y + b.h / 2 },
            glyphs = { x = r - 300, y = b.y + b.h / 2, dir = "row" },
            clock = { x = r - 62, y = b.y + b.h / 2, size = 27, rotate = 0 },
        }
    end
    if edge == "left" then
        local bottom = b.y + b.h
        return {
            search = { x = b.x + b.w / 2, y = 420 },
            glyphs = { x = b.x + b.w / 2, y = bottom - 330, dir = "column" },
            clock = { x = b.x + b.w / 2, y = bottom - 74, size = 21, rotate = -90 },
        }
    end
    if edge == "bottom" then
        return {
            search = { x = b.x + 130, y = b.y + b.h / 2 },
            glyphs = { x = b.x + b.w - 214, y = b.y + b.h / 2, dir = "row" },
            clock = { x = W / 2, y = b.y + b.h / 2, size = 26, rotate = 0 },
        }
    end
    return {}
end

-- Where each popup leaves the stroke: the calendar at the clock, quick settings at the glyphs, the
-- launcher at its search glyph, notifications clear of the workspace drops.
function M.anchors(edge, W, H)
    local L, b = M.letters(edge, W, H), M.stroke(edge, W, H)
    local cx, cy = b.x + b.w / 2, b.y + b.h / 2
    if edge == "left" then
        return { cal = { cx, L.clock.y }, qs = { cx, L.glyphs.y + 59 }, launch = { cx, L.search.y }, note = { cx, 600 } }
    end
    if edge == "bottom" then
        return { cal = { L.clock.x, cy }, qs = { L.glyphs.x + 72, cy }, launch = { L.search.x, cy }, note = { b.x + 56, cy } }
    end
    return { cal = { L.clock.x, cy }, qs = { L.glyphs.x + 72, cy }, launch = { L.search.x, cy }, note = { 560, cy } }
end

-- Hit areas on the stroke, in frame pixels: the clock, the search glyph, the status glyphs and each
-- workspace drop.
-- The shell puts its handlers here.
function M.hits(edge, n, W, H)
    local L, b = M.letters(edge, W, H), M.stroke(edge, W, H)
    if not L.clock then return { drops = {} } end
    local o = { drops = {} }
    if edge == "left" then
        o.clock = { x = b.x, y = L.clock.y - 50, w = b.w, h = 100 }
        o.search = { x = b.x, y = L.search.y - 22, w = b.w, h = 44 }
        o.glyphs = { x = b.x, y = L.glyphs.y - 8, w = b.w, h = 134 }
    else
        o.clock = { x = L.clock.x - 50, y = b.y, w = 100, h = b.h }
        o.search = { x = L.search.x - 22, y = b.y, w = 44, h = b.h }
        o.glyphs = { x = L.glyphs.x - 8, y = b.y, w = 160, h = b.h }
    end
    for i = 0, n - 1 do
        local x, y = M.bead(edge, i, n, W, H)
        o.drops[i] = { x = x - 24, y = y - 24, w = 48, h = 48 }
    end
    return o
end

return M
