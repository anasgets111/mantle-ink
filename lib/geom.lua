-- Where the ink rests for each edge, in frame pixels: the strokes, the pressure swells, the
-- workspace beads and the drops they drip, the lettering anchors and the exclusive zones. Numbers
-- come from the HTML draft Ink was designed in (the demo's reference/ink-draft.html, a 1600x900
-- frame) scaled by 1.2, and the beads from rigs/drops (option C); edges that depend on the frame
-- size are measured from its right or bottom. The shell, the drops and the moves all read this
-- module, so a blob and its hit area agree.
local M = {}

M.TH = 43 -- stroke thickness
M.DOCK_TH = 58 -- the dock pools thicker
M.DOCK_W = 600
-- Where the strokes sit on the screen (2026-12-02, "Screen use" in DESIGN.md): the bar's and the
-- rail's outer side, and the dock's bottom, EDGE px off the screen's edge; the bar's and the rail's
-- ends END px off the screen's sides, on the windows' outer edges. The windows keep CLEAR px off
-- the stroke's inner side and MARGIN px off the other three screen edges (the zones below).
M.EDGE, M.END, M.CLEAR, M.MARGIN = 12, 11, 6, 11
M.MID = M.EDGE + M.TH / 2 -- the bar's and the rail's centre line, from the screen edge

-- The pressure swells: where along the stroke, and how much wider than it. The beads took the
-- first one's place (at 0.12), so swells 2 to 4 remain, under their old numbers.
M.PRESS = { [2] = { 0.38, 1.04 }, [3] = { 0.62, 1.16 }, [4] = { 0.86, 1.08 } }
M.SWELLS = { 2, 3, 4 }

-- The workspaces as beads in the stroke (rigs/drops, option C). Bead i sits `x0 + i * step` from
-- the screen's edge on the bar and the rail (44 px along from the stroke's start), `dock_x0 + i *
-- step` from the dock's own left end: a
-- swell `along` x `across` (the stroke's thickness plus 7, so 3.5 px proud on each side), the
-- active one a bigger swell. Its drop hangs `hang` px off the stroke's centre line towards the
-- windows, on a neck, and folds into the bead at rest.
M.BEAD = { x0 = M.END + 44, dock_x0 = 50, step = 44, along = 30, act_along = 42, proud = 7, act_proud = 11 }
M.DRIP = { hang = 55.5, dock_hang = 63, r = 12, act = 1.34, neck = 10, act_neck = 12, sag = 4 }

-- The dock grows to the left by one pitch for every slot of the run past the first (the run: the
-- beads shown and the ⊕), so its beads sit before the search glyph and everything it held before
-- stays where it was.
function M.dock_ext(n) return M.BEAD.step * math.max(0, (n or 1) - 1) end

-- How many beads `edge` can show on a W x H screen: along the bar and the rail to the screen's far
-- edge, on the dock until it has grown past the screen's left edge. Each gets a hit area, so every
-- bead on screen takes clicks whatever the count. Past them the stroke runs into the search glyph,
-- the status glyphs and the clock (shell/NOTES.md gives the count per edge where each is met).
function M.slots(edge, W, H)
    local b = M.BEAD
    if edge == "top" then return math.floor((W - b.x0) / b.step) + 1 end
    if edge == "left" then return math.floor((H - b.x0) / b.step) + 1 end
    return math.floor((W / 2 - M.DOCK_W / 2 + b.dock_x0 + b.step / 2) / b.step) + 1
end

-- The stroke on `edge`. `n` (the beads' run in slots, the ⊕ included: folded at rest, every
-- workspace while they unfold) and `xr` (the marks, px: M.strip's `xr`) only matter for the dock,
-- which grows left with the beads and right with the marks;
-- without them the dock is its 600 px base, which the lettering, the popups and the hit areas are
-- placed on.
function M.stroke(edge, W, H, n, xr)
    if edge == "top" then return { x = M.END, y = M.EDGE, w = W - 2 * M.END, h = M.TH } end
    if edge == "left" then return { x = M.EDGE, y = M.END, w = M.TH, h = H - 2 * M.END } end
    if edge == "bottom" then
        local e = n and M.dock_ext(n) or 0
        return { x = W / 2 - M.DOCK_W / 2 - e, y = M.dock_y(H), w = M.DOCK_W + e + (xr or 0), h = M.DOCK_TH }
    end
end
-- The dock's top on an H px tall screen.
function M.dock_y(H) return H - M.EDGE - M.DOCK_TH end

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

-- Bead `slot` (0-based) of a run of `n` slots on `edge` (the ⊕ is slot n - 1): its centre on the
-- stroke's centre line.
function M.bead(edge, slot, n, W, H)
    if edge == "top" then return M.BEAD.x0 + slot * M.BEAD.step, M.MID end
    if edge == "left" then return M.MID, M.BEAD.x0 + slot * M.BEAD.step end
    local b = M.stroke("bottom", W, H, n)
    return b.x + M.BEAD.dock_x0 + slot * M.BEAD.step, b.y + b.h / 2
end

-- The unit vector from the stroke towards the windows, and the stroke's thickness, on `edge`.
function M.inward(edge)
    if edge == "top" then return 0, 1, M.TH end
    if edge == "left" then return 1, 0, M.TH end
    return 0, -1, M.DOCK_TH
end

-- A size `along` the stroke by `across` it, as a frame w, h on `edge`.
function M.box(edge, along, across)
    if edge == "left" then return across, along end
    return along, across
end

-- Where the lettering after the run of `n` slots (the beads and the ⊕) may start: the bar's title,
-- the end of the hover band.
function M.after_beads(edge, n, W, H)
    local x, y = M.bead(edge, math.max(n, 1) - 1, math.max(n, 1), W, H)
    return (edge == "left") and (y + 36) or (x + 36)
end

-- Exclusive zones per edge. The edge's own reserve is the stroke's far side plus CLEAR (the beads
-- keep the drops in the stroke at rest); the others are MARGIN. niri adds no gap to a window
-- maximized to the edges (the owner's windows open so), so the zones are its offsets: 6 px under
-- the stroke and 11 px off the other edges, the bar's ends on its sides. A plain tile sits niri's
-- `gaps` further in (shell/NOTES.md, "Screen use").
M.RESERVE = { top = M.EDGE + M.TH + M.CLEAR, left = M.EDGE + M.TH + M.CLEAR, bottom = M.EDGE + M.DOCK_TH + M.CLEAR }
function M.zones(edge)
    local m = M.MARGIN
    if edge == "top" then return { top = M.RESERVE.top, left = m, right = m, bottom = m } end
    if edge == "left" then return { top = m, left = M.RESERVE.left, right = m, bottom = m } end
    if edge == "bottom" then return { top = m, left = m, right = m, bottom = M.RESERVE.bottom } end
    return { top = m, left = m, right = m, bottom = m }
end

-- A popup card blooming from (ax, ay) on the stroke: where it lands, its neck where it leaves the
-- stroke, and four swells on its sides. The draft's calendar card (anchor 1494,46; card 1140,100
-- 400x372; neck 1494,72 r21) is the pattern for every edge. A swell is a flat ellipse along a
-- side, `at` of the way along it, standing `out` px proud of it at rest: a pressure mark, not a
-- wart. `swell` scales them for smaller cards. On the bar and the rail a card opens away from the
-- screen's middle, unless `after` is set: then it always lies after its anchor along the stroke
-- (right of it on the bar, below it on the rail), as the notification does, clear of the beads.
local SWELLS = {
    { side = "left", at = 0.26, along = 70, across = 22, out = 4 },
    { side = "right", at = 0.56, along = 76, across = 22, out = 5 },
    { side = "bottom", at = 0.42, along = 84, across = 24, out = 5 },
    { side = "left", at = 0.74, along = 48, across = 18, out = 3 }, -- ends clear of the corner's round
}
function M.card(edge, ax, ay, w, h, W, H, swell, after)
    local b = M.stroke(edge, W, H)
    local x, y, nx, ny
    if edge == "top" then
        x = (ax > W / 2 and not after) and (ax + 46 - w) or (ax - 46)
        y, nx, ny = b.y + b.h + 46, ax, b.y + b.h + 12
    elseif edge == "left" then
        x = b.x + b.w + 46
        y = (ay > H / 2 and not after) and (ay + 46 - h) or (ay - 46)
        nx, ny = b.x + b.w + 12, ay
    else
        -- Above the dock the workspace drops drip between it and the card, so the card sits clear
        -- of them, and off-centre anchors open outward so two cards never meet.
        x, y, nx, ny = ax - w / 2, b.y - 84 - h, ax, b.y - 12
        if ax > W / 2 + 40 then x = ax - 46 elseif ax < W / 2 - 40 then x = ax + 46 - w end
    end
    -- Kept on screen, no nearer its edges than the bar's and the rail's ends.
    x = math.max(M.END, math.min(W - M.END - w, x))
    y = math.max(M.END, math.min(H - M.END - h, y))
    local k, sw = swell or 1, {}
    for i, r in ipairs(SWELLS) do
        local side_len = (r.side == "left" or r.side == "right") and h or w
        sw[i] = { side = r.side, at = r.at, along = math.min(r.along * k, side_len * 0.3), across = r.across * k, out = r.out * k }
    end
    return { edge = edge, stroke = b, ax = ax, ay = ay, x = x, y = y, w = w, h = h, neck = { x = nx, y = ny, r = 25 }, sw = sw }
end

-- Lettering anchors on the stroke: the window title, the launcher's search glyph, the status
-- glyphs, the history mark (`hist`, notes.lua), the clock and the power mark (`power`, power.lua).
-- The search glyph sits with the status glyphs on every edge; on the rail just above them, clear of
-- the beads whatever their count (the bar's title moves aside for the beads instead: the shell
-- passes letters.lua where they end).
-- The power mark ends the stroke past the clock (2026-12-03): on the bar and the rail it sits in the
-- stroke's round end, POWER.at px from it, and everything placed from that end (the clock, the
-- history mark, the status glyphs, the search glyph and the marks' run held against it) sits
-- POWER.shift px further in than before; on the dock, whose clock is its middle, it sits POWER.dock
-- px right of the clock, before the status glyphs, and nothing moved.
M.POWER = { at = 26, shift = { top = 22, left = 8 }, dock = 56 }
function M.letters(edge, W, H)
    local b = M.stroke(edge, W, H)
    if edge == "top" then
        local r = b.x + b.w
        local s = M.POWER.shift.top
        return {
            title = { x = b.x + 55, y = b.y + b.h / 2, size = 22 }, -- centred on the stroke
            search = { x = r - 344 - s, y = b.y + b.h / 2 },
            glyphs = { x = r - 300 - s, y = b.y + b.h / 2, dir = "row" },
            hist = { x = r - 127 - s, y = b.y + b.h / 2 },
            clock = { x = r - 62 - s, y = b.y + b.h / 2, size = 27, rotate = 0 },
            power = { x = r - M.POWER.at, y = b.y + b.h / 2 },
        }
    end
    if edge == "left" then
        local bottom = b.y + b.h
        local s = M.POWER.shift.left
        return {
            search = { x = b.x + b.w / 2, y = bottom - 370 - s },
            glyphs = { x = b.x + b.w / 2, y = bottom - 330 - s, dir = "column" },
            hist = { x = b.x + b.w / 2, y = bottom - 164 - s },
            clock = { x = b.x + b.w / 2, y = bottom - 74 - s, size = 21, rotate = -90 },
            power = { x = b.x + b.w / 2, y = bottom - M.POWER.at },
        }
    end
    if edge == "bottom" then
        return {
            search = { x = b.x + 130, y = b.y + b.h / 2 },
            glyphs = { x = b.x + b.w - 214, y = b.y + b.h / 2, dir = "row" },
            hist = { x = b.x + 553, y = b.y + b.h / 2 },
            clock = { x = W / 2, y = b.y + b.h / 2, size = 26, rotate = 0 },
            power = { x = W / 2 + M.POWER.dock, y = b.y + b.h / 2 },
        }
    end
    return {}
end

-- Where each popup leaves the stroke: the calendar at the clock, quick settings at the glyphs, the
-- launcher at its search glyph, the power card at the power mark. (Notifications leave from
-- M.note_anchor, clear of the beads.)
function M.anchors(edge, W, H)
    local L, b = M.letters(edge, W, H), M.stroke(edge, W, H)
    local cx, cy = b.x + b.w / 2, b.y + b.h / 2
    if edge == "left" then
        return { cal = { cx, L.clock.y }, qs = { cx, L.glyphs.y + 59 }, launch = { cx, L.search.y }, power = { cx, L.power.y } }
    end
    return { cal = { L.clock.x, cy }, qs = { L.glyphs.x + 72, cy }, launch = { L.search.x, cy }, power = { L.power.x, cy } }
end

-- The notification's anchor with `n` workspaces. On the dock it sits between the last bead and the
-- search glyph, which stay put whatever the count. On the bar it waits at its place (NOTE_AT px
-- along from the stroke's start) until
-- the beads come near; on the rail it always follows them (the marks' run below it stops at its neck,
-- M.strip). Either way it keeps NOTE_CLEAR px past the last bead: its card opens after it (M.card's
-- `after`), so the card's near side stays 8 px clear of the last drop (radius 12, 16 when active,
-- with the 2.5 px paper collar) and the neck (radius 25) clear of the last bead's swell.
M.NOTE_CLEAR, M.NOTE_AT = 76, 512
function M.note_anchor(edge, n, W, H)
    local b = M.stroke(edge, W, H)
    if edge == "bottom" then return b.x + 100, b.y + b.h / 2 end
    local x, y = M.bead(edge, math.max(1, n) - 1, math.max(1, n), W, H)
    if edge == "left" then return b.x + b.w / 2, y + M.NOTE_CLEAR end
    return math.max(b.x + M.NOTE_AT, x + M.NOTE_CLEAR), b.y + b.h / 2
end

-- ---------------------------------------------------------------------------------------------
-- The system marks on the stroke (shell/marks.lua: the tray's drawer, the capture mark, the layout,
-- the weather, updates, Caps Lock and the privacy marks), one run along the stroke from a held end
-- (2026-12-01: the apps left the stroke and the tray is one mark, so the run holds marks only):
--   bar   right-aligned against the search glyph, growing left into the title's room; never past
--         the notification's neck (NECK px clear of its anchor) or 40 px after the beads and the ⊕
--   rail  bottom-aligned above the search glyph, growing up; never past the notification's neck,
--         which follows the beads (M.note_anchor)
--   dock  from just past the history mark, growing right: the dock's own length grows with it
--         (`xr`), up to END px short of the screen's edge, where the bar's end would be
M.STRIP = { neck = 34, mgap = 4 }

-- The run's room on `edge` with `n` slots of beads (the folded run, the ⊕ included), along the
-- stroke: from `a` to `b` (frame px), and which end it is held to ("b": it grows towards `a`; "a":
-- towards `b`).
function M.strip_room(edge, n, W, H)
    local L = M.letters(edge, W, H)
    local nx, ny = M.note_anchor(edge, n, W, H)
    if edge == "top" then
        return { a = math.max(nx + M.STRIP.neck, M.after_beads(edge, n, W, H) + 40), b = L.search.x - 22 - 12, hold = "b" }
    end
    if edge == "left" then
        return { a = ny + M.STRIP.neck, b = L.search.y - 22 - 12, hold = "b" }
    end
    local b = M.stroke("bottom", W, H)
    local a = b.x + 580
    return { a = a, b = W - M.END - M.DOCK_TH / 2, hold = "a" }
end

-- Lays out the marks `mk` on `edge`, in the order they lie outwards from the held end: { k, len (px
-- along the stroke), prio, must }. The `must` marks (the tray's drawer, privacy, Caps Lock, a
-- recording) come first, at their own size, as far as the room goes; then the others by `prio`,
-- highest first, in what is left. A mark that doesn't fit is left out (`mark_out`, for `mantle call
-- stroke`): on a rail crowded by beads, Caps Lock or a privacy mark can be lost (the old "+N" card
-- and its squeeze went with the apps). `mark[k]` is each kept mark's centre; `lo`, `hi` the extent
-- of everything placed; `xr` how far the dock grows to the right.
function M.strip(edge, n, W, H, mk)
    local S = M.STRIP
    local r = M.strip_room(edge, n, W, H)
    local full = math.max(0, r.b - r.a)
    mk = mk or {}
    local musts, order = {}, {}
    for i, m in ipairs(mk) do
        if m.must then musts[#musts + 1] = m else order[#order + 1] = { m = m, i = i } end
    end
    table.sort(order, function(x, y)
        if (x.m.prio or 0) ~= (y.m.prio or 0) then return (x.m.prio or 0) > (y.m.prio or 0) end
        return x.i < y.i
    end)
    -- Strictly in that order: once one is left out, so is everything after it (a short mark never
    -- takes the place a must mark couldn't).
    local keep, out, tot, full_up = {}, {}, 0, false
    local function try(m)
        local t = tot + m.len + (tot > 0 and S.mgap or 0)
        if not full_up and t <= full + 0.01 then keep[m.k] = true; tot = t else full_up = true; out[#out + 1] = m.k end
    end
    for _, m in ipairs(musts) do try(m) end
    for _, x in ipairs(order) do try(x.m) end
    local o = { mark = {}, mlen = tot, room = full, mark_out = out, a0 = r.b, a1 = r.b }
    if r.hold == "a" then o.a0, o.a1 = r.a, r.a end
    o.lo, o.hi = o.a0, o.a1
    if tot > 0 then
        local sign = r.hold == "b" and -1 or 1
        local cur = r.hold == "b" and r.b or r.a
        for _, m in ipairs(mk) do
            if keep[m.k] then
                o.mark[m.k] = cur + sign * m.len / 2
                cur = cur + sign * (m.len + S.mgap)
            end
        end
        cur = cur - sign * S.mgap
        if r.hold == "b" then o.lo = cur else o.hi = cur end
    end
    o.any = tot > 0

    -- The dock's right end: its cap (half its thickness) past what it holds, when that is past the base.
    o.xr = 0
    if edge == "bottom" and o.any then
        local base = M.stroke("bottom", W, H)
        o.xr = math.max(0, o.hi + 12 + M.DOCK_TH / 2 - (base.x + base.w))
    end
    return o
end

-- The point on the stroke's centre line `c` px along it, on `edge` (n: the dock's beads).
function M.along(edge, c, n, W, H)
    if edge == "left" then return M.MID, c end
    if edge == "top" then return c, M.MID end
    local b = M.stroke("bottom", W, H, n)
    return c, b.y + b.h / 2
end

-- A mark's hit area: its length along the stroke, the stroke's thickness across.
function M.strip_hit(edge, c, pitch, W, H)
    local x, y = M.along(edge, c, nil, W, H)
    local _, _, th = M.inward(edge)
    local w, h = M.box(edge, pitch, th)
    return { x = x - w / 2, y = y - h / 2, w = w, h = h }
end

-- Where the bar's title must end with the marks laid out as `s` (M.strip): 40 px before them.
function M.title_end(s, W, H)
    local L = M.letters("top", W, H)
    if s and s.any then return s.lo - 40 end
    return L.search.x - 40
end

-- ---------------------------------------------------------------------------------------------
-- A workspace's drop opened by the pointer (shell/drops.lua): a pill holding its windows' app icons,
-- PILL.cols to a row and at most PILL.rows rows (past that the last cell is "+N"), hanging where
-- the small drop hangs (its near side at the drop's), on a neck from the bead.
M.PILL = { pitch = 36, icon = 24, pad = 4, cols = 6, rows = 3, neck = 12 }

-- Bead `slot` of `n`'s pill for `count` windows: its centre (x, y) and size (w, h) in frame px,
-- `cols`, `rows`, `cells` (how many cells show), and `cell(i)` -> the i-th cell's centre (1-based).
function M.pill(edge, slot, n, count, W, H)
    local P = M.PILL
    local cells = math.min(count, P.cols * P.rows)
    local cols = math.max(1, math.min(cells, P.cols))
    local rows = math.max(1, math.ceil(cells / P.cols))
    local along, across = cols * P.pitch + 2 * P.pad, rows * P.pitch + 2 * P.pad
    local bx, by = M.bead(edge, slot, n, W, H)
    local ix, iy = M.inward(edge)
    local d = M.DRIP
    local near = ((edge == "bottom") and d.dock_hang or d.hang) - d.r
    local off = near + across / 2
    local w, h = M.box(edge, along, across)
    local x, y = bx + ix * off, by + iy * off
    -- Kept on screen along the stroke.
    if edge == "left" then y = math.max(10 + h / 2, math.min(H - 10 - h / 2, y))
    else x = math.max(10 + w / 2, math.min(W - 10 - w / 2, x)) end
    local o = { x = x, y = y, w = w, h = h, cols = cols, rows = rows, cells = cells, bx = bx, by = by, near = near }
    function o.cell(i)
        local col, row = (i - 1) % cols, (i - 1) // cols
        local a = (col - (cols - 1) / 2) * P.pitch
        local c = (row - (rows - 1) / 2) * P.pitch
        if edge == "left" then return x + c, y + a end
        return x + a, y + iy * c
    end
    return o
end

-- ---------------------------------------------------------------------------------------------
-- Tooltips (shell/tips.lua): a small drop hanging off the stroke on a neck, a pill `w` x `h` with
-- the name in it. It hangs towards the windows from the item at (x, y) on the stroke's centre line:
-- SHALLOW px past the stroke's side, or, for a bead (`deep`), past where its dripped drop hangs, or
-- `reach` px from the centre line when given (a drop's icon: past its pill).
-- Returns the pill's centre relative to (x, y) (kept on screen along the stroke) and the neck's
-- length from the centre line.
M.TIP = { h = 34, shallow = 14, deep = 92, margin = 10 }
function M.tip(edge, x, y, w, h, deep, W, H, reach)
    local _, iy, th = M.inward(edge)
    reach = reach or (deep and M.TIP.deep or (th / 2 + M.TIP.shallow))
    local m = M.TIP.margin
    if edge == "left" then
        local ox = reach + w / 2
        local cy = math.max(m + h / 2, math.min(H - m - h / 2, y))
        return { ox = ox, oy = cy - y, neck = reach }
    end
    local cx = math.max(m + w / 2, math.min(W - m - w / 2, x))
    local oy = iy * (reach + h / 2)
    return { ox = cx - x, oy = oy, neck = reach }
end

-- Hit areas on the stroke, in frame pixels: the clock, the search glyph, the status glyphs and the
-- power mark (the beads' and drops' are below). The shell puts its handlers here. The clock's
-- reaches 50 px either side of it, except where it meets the power mark's: on the bar and the rail
-- the power mark takes the rest of the stroke to its end; on the dock the gap from 14 px before the
-- mark to the status glyphs' hit area.
function M.hits(edge, W, H)
    local L, b = M.letters(edge, W, H), M.stroke(edge, W, H)
    if not L.clock then return {} end
    local o = {}
    if edge == "left" then
        local p0 = L.power.y - 8
        o.clock = { x = b.x, y = L.clock.y - 50, w = b.w, h = math.min(100, p0 - (L.clock.y - 50)) }
        o.search = { x = b.x, y = L.search.y - 22, w = b.w, h = 44 }
        o.glyphs = { x = b.x, y = L.glyphs.y - 8, w = b.w, h = 134 }
        o.power = { x = b.x, y = p0, w = b.w, h = b.y + b.h - p0 }
    else
        local p0 = edge == "top" and L.power.x - 8 or L.power.x - 14
        o.clock = { x = L.clock.x - 50, y = b.y, w = math.min(100, p0 - (L.clock.x - 50)), h = b.h }
        o.search = { x = L.search.x - 22, y = b.y, w = 44, h = b.h }
        o.glyphs = { x = L.glyphs.x - 8, y = b.y, w = 160, h = b.h }
        local p1 = edge == "top" and b.x + b.w or o.glyphs.x
        o.power = { x = p0, y = b.y, w = p1 - p0, h = b.h }
    end
    return o
end

-- Bead `slot`'s hit area: the stroke's thickness across, a pitch less 4 along.
function M.bead_hit(edge, slot, n, W, H)
    local x, y = M.bead(edge, slot, n, W, H)
    local _, _, th = M.inward(edge)
    local w, h = M.box(edge, M.BEAD.step - 4, th)
    return { x = x - w / 2, y = y - h / 2, w = w, h = h }
end

-- Where bead `slot`'s drop hangs when it drips out: its centre, radius and neck width.
function M.drop(edge, slot, n, act, W, H)
    local x, y = M.bead(edge, slot, n, W, H)
    local ix, iy = M.inward(edge)
    local d = M.DRIP
    local off = ((edge == "bottom") and d.dock_hang or d.hang) + (act and d.sag or 0)
    return x + ix * off, y + iy * off, act and d.r * d.act or d.r, act and d.act_neck or d.neck
end

-- The hover band that brings the drops out: the beads, the stroke's margin to the screen edge,
-- the zone and niri's gap (`gap`, the settings' `gaps`), so it never reaches over a plain tile (a
-- window maximized to the edges starts at the zone, `gap` px inside the band). It starts 20 px
-- before the stroke, at most at the screen's edge.
function M.band(edge, n, gap, W, H)
    local deep = M.RESERVE[edge] + gap
    if edge == "top" then
        local b = M.stroke("top", W, H)
        local x0 = math.max(0, b.x - 20)
        return { x = x0, y = 0, w = M.after_beads(edge, n, W, H) + 10 - x0, h = deep }
    end
    if edge == "left" then
        local b = M.stroke("left", W, H)
        local y0 = math.max(0, b.y - 20)
        return { x = 0, y = y0, w = deep, h = M.after_beads(edge, n, W, H) + 10 - y0 }
    end
    local b = M.stroke("bottom", W, H, n)
    local x0 = b.x - 20
    return { x = x0, y = H - deep, w = M.after_beads(edge, n, W, H) + 10 - x0, h = deep }
end

return M
