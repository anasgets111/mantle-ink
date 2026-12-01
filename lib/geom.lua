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
M.MID = 31 + M.TH / 2 -- the bar's and the rail's centre line, from the screen edge

-- The pressure swells: where along the stroke, and how much wider than it. The beads took the
-- first one's place (at 0.12), so swells 2 to 4 remain, under their old numbers.
M.PRESS = { [2] = { 0.38, 1.04 }, [3] = { 0.62, 1.16 }, [4] = { 0.86, 1.08 } }
M.SWELLS = { 2, 3, 4 }

-- The workspaces as beads in the stroke (rigs/drops, option C). Bead i sits `x0 + i * step` along
-- the stroke from its start (the bar's and the rail's screen edge; the dock's own left end): a
-- swell `along` x `across` (the stroke's thickness plus 7, so 3.5 px proud on each side), the
-- active one a bigger swell. Its drop hangs `hang` px off the stroke's centre line towards the
-- windows, on a neck, and folds into the bead at rest.
M.BEAD = { x0 = 92, dock_x0 = 50, step = 44, along = 30, act_along = 42, proud = 7, act_proud = 11 }
M.DRIP = { hang = 55.5, dock_hang = 63, r = 12, act = 1.34, neck = 10, act_neck = 12, sag = 4 }

-- The dock grows to the left by one pitch for every workspace past the first, so its beads sit
-- before the search glyph and everything it held before stays where it was.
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

-- The stroke on `edge`. `n` (the workspace count) and `xr` (the apps and tray, px: M.strip's `xr`)
-- only matter for the dock, which grows left with the beads and right with the apps and tray;
-- without them the dock is its 600 px base, which the lettering, the popups and the hit areas are
-- placed on.
function M.stroke(edge, W, H, n, xr)
    if edge == "top" then return { x = 48, y = 31, w = W - 96, h = M.TH } end
    if edge == "left" then return { x = 31, y = 48, w = M.TH, h = H - 96 } end
    if edge == "bottom" then
        local e = n and M.dock_ext(n) or 0
        return { x = W / 2 - M.DOCK_W / 2 - e, y = H - 113, w = M.DOCK_W + e + (xr or 0), h = M.DOCK_TH }
    end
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

-- Bead `slot` (0-based) of `n` on `edge`: its centre on the stroke's centre line.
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

-- Where the lettering after the beads may start: the bar's title, the end of the hover band.
function M.after_beads(edge, n, W, H)
    local x, y = M.bead(edge, math.max(n, 1) - 1, math.max(n, 1), W, H)
    return (edge == "left") and (y + 36) or (x + 36)
end

-- Exclusive zones per edge. The edge's own reserve is the stroke's far side plus 6 (the beads keep
-- the drops in the stroke at rest); the others are the draft's, read with 24 px gaps.
M.RESERVE = { top = 80, left = 80, bottom = 119 }
function M.zones(edge)
    if edge == "top" then return { top = M.RESERVE.top, left = 60, right = 24, bottom = 24 } end
    if edge == "left" then return { top = 24, left = M.RESERVE.left, right = 24, bottom = 24 } end
    if edge == "bottom" then return { top = 24, left = 48, right = 24, bottom = M.RESERVE.bottom } end
    return { top = 24, left = 24, right = 24, bottom = 24 }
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
-- glyphs and the clock. The search glyph sits with the status glyphs on every edge; on the rail
-- just above them, clear of the beads whatever their count (the bar's title moves aside for the
-- beads instead: the shell passes letters.lua where they end).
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
            search = { x = b.x + b.w / 2, y = bottom - 370 },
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
-- launcher at its search glyph, notifications clear of the workspace drops (M.note_anchor).
function M.anchors(edge, W, H, n)
    local L, b = M.letters(edge, W, H), M.stroke(edge, W, H)
    local cx, cy = b.x + b.w / 2, b.y + b.h / 2
    local note = { M.note_anchor(edge, n or 1, W, H) }
    if edge == "left" then
        return { cal = { cx, L.clock.y }, qs = { cx, L.glyphs.y + 59 }, launch = { cx, L.search.y }, note = note }
    end
    if edge == "bottom" then
        return { cal = { L.clock.x, cy }, qs = { L.glyphs.x + 72, cy }, launch = { L.search.x, cy }, note = note }
    end
    return { cal = { L.clock.x, cy }, qs = { L.glyphs.x + 72, cy }, launch = { L.search.x, cy }, note = note }
end

-- The notification's anchor with `n` workspaces. On the dock it sits between the last bead and the
-- search glyph, which stay put whatever the count. On the bar it waits at its place (x 560) until
-- the beads come near; on the rail it always follows them (the apps and tray need the rail's middle,
-- M.strip). Either way it keeps NOTE_CLEAR px past the last bead: its card opens after it (M.card's
-- `after`), so the card's near side stays 8 px clear of the last drop (radius 12, 16 when active,
-- with the 2.5 px paper collar) and the neck (radius 25) clear of the last bead's swell.
M.NOTE_CLEAR = 76
function M.note_anchor(edge, n, W, H)
    local b = M.stroke(edge, W, H)
    if edge == "bottom" then return b.x + 100, b.y + b.h / 2 end
    local x, y = M.bead(edge, math.max(1, n) - 1, math.max(1, n), W, H)
    if edge == "left" then return b.x + b.w / 2, y + M.NOTE_CLEAR end
    return math.max(560, x + M.NOTE_CLEAR), b.y + b.h / 2
end

-- ---------------------------------------------------------------------------------------------
-- The apps and the tray on the stroke (shell/strip.lua): one run of icons, the apps first and the
-- tray after them along the stroke, a GAP between the two groups.
--   bar   right-aligned against the search glyph, growing left into the title's room; never past
--         the notification's neck (NECK px clear of its anchor) or 40 px after the beads
--   rail  bottom-aligned above the search glyph, growing up; never past the notification's neck,
--         which follows the beads (M.note_anchor)
--   dock  from just past the history mark, growing right: the dock's own length grows with it
--         (`xr`), up to 24 px short of the screen's edge
-- Where the run has less room than it needs, both pitches close up to MIN; past that the run's last
-- items (the tray's, then the apps') are left out (`hidden`) and a "more" mark takes the last slot.
M.STRIP = { app = 40, tray = 34, gap = 14, min = 30, icon = 24, dock_app = 44, dock_tray = 36, neck = 34 }

-- The run's room on `edge` with `n` workspaces, along the stroke: from `a` to `b` (frame px), and
-- which end it is held to ("b": it grows towards `a`; "a": towards `b`).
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
    return { a = a, b = W - 24 - M.DOCK_TH / 2, hold = "a" }
end

-- Lays out `na` apps and `nt` tray items on `edge`: their centres along the stroke (`app[i]`,
-- `tray[i]`, frame px, nil when left out), the pitches, the run's extent (`a0` to `a1`), how many
-- were left out and the "more" mark's centre (`more`, pitch `pm`), and on the dock how far it grows
-- to the right (`xr`).
--
-- `mk` (optional) lists the system marks (shell/marks.lua) in the order they lie outwards from the
-- run: { k, len (px along the stroke), prio, must }. They sit at the run's free end (left of it on
-- the bar, above it on the rail, right of it on the dock), so a mark coming or going moves only the
-- title, the empty rail or the dock's end, never an icon under the pointer (on a rail short of room
-- the run's pitch closes up instead). `must` marks (privacy,
-- recording, Caps Lock) always show, before the run, even past the room. The others, by `prio`,
-- highest first, take only what the run leaves at its closest pitch (every app and tray item at
-- S.min): apps have their "more" card, a mark left out has none and is simply not shown.
-- `mark[k]` is each kept mark's centre; `lo`, `hi` are the extent of everything placed.
M.STRIP.mgap = 4 -- between two marks
-- When the marks that always show (privacy, Caps Lock, the recording) can't all fit beside the
-- run's "more" mark (a rail with many workspaces), one of these, AN OWNER PICK STILL OPEN
-- (shell/NOTES.md, "Rail crowding"; grabs in build/edges/5-rail/):
--   "squeeze"  they close up, each drawn smaller, down to `mmin` of their size; past that the
--              outermost go into the "more" card
--   "more"     the outermost go into the "more" card at once, at their own size
-- Either way nothing passes the notification's neck or the beads, and a mark left out is a row in
-- the "more" card (`mark_out`), never lost. Set to "squeeze" until the owner picks: it keeps the
-- rule these marks were given (they always show) for as long as the room allows.
M.STRIP.must_over = "squeeze"
M.STRIP.mmin = 0.6
function M.strip(edge, n, W, H, na, nt, mk)
    local S = M.STRIP
    local r = M.strip_room(edge, n, W, H)
    local PA, PT = S.app, S.tray
    if edge == "bottom" then PA, PT = S.dock_app, S.dock_tray end
    local full = math.max(0, r.b - r.a)
    local function total(a, t, ka, kt) return a * ka + t * kt + ((a > 0 and t > 0) and S.gap or 0) end

    -- The run in `room`, with `extra` marks also needing the "more" mark.
    local function lay_run(room, extra)
        local pa, pt, sa, st, pm = PA, PT, na, nt, 0
        if total(sa, st, pa, pt) + (extra > 0 and S.min or 0) > room then
            -- Both pitches close up by one factor, neither closer than S.min.
            local k = room / math.max(1, total(sa, st, pa, pt))
            pa, pt = math.max(S.min, pa * k), math.max(S.min, pt * k)
            -- One floor reached: both close up to it before anything is left out.
            if total(sa, st, pa, pt) > room then pa, pt = S.min, S.min end
            -- What still doesn't fit leaves from the run's end (the last tray items, then the last
            -- apps) for the "more" mark, which takes the last slot and opens a card listing them.
            pm = S.min
            local function need(a, t) return total(a, t, pa, pt) + ((a < na or t < nt or extra > 0) and pm or 0) end
            while st > 0 and need(sa, st) > room do st = st - 1 end
            while sa > 0 and need(sa, st) > room do sa = sa - 1 end
            if sa == na and st == nt and extra == 0 then pm = 0 end
        end
        return { pa = pa, pt = pt, sa = sa, st = st, pm = pm, len = total(sa, st, pa, pt) + pm }
    end

    -- The marks: the ones that always show, and the others by `prio`, highest first.
    mk = mk or {}
    local musts, order = {}, {}
    for i, m in ipairs(mk) do
        if m.must then musts[#musts + 1] = m else order[#order + 1] = { m = m, i = i } end
    end
    table.sort(order, function(x, y)
        if (x.m.prio or 0) ~= (y.m.prio or 0) then return (x.m.prio or 0) > (y.m.prio or 0) end
        return x.i < y.i
    end)
    local ms, out, gone = 1, {}, {}
    local keep, mtot, R
    local function plan()
        keep, mtot = {}, 0
        local function add_len(len) return mtot + len + (mtot > 0 and S.mgap or 0) end
        for _, m in ipairs(musts) do if not gone[m.k] then keep[m.k] = true; mtot = add_len(m.len * ms) end end
        -- The others take only what the run leaves at its closest pitch, and none while the ones that
        -- always show are squeezed or left out.
        if ms == 1 and #out == 0 then
            local reserve = (na + nt > 0) and ((na + nt) * S.min + ((na > 0 and nt > 0) and S.gap or 0) + S.gap) or 0
            for _, x in ipairs(order) do
                if add_len(x.m.len) <= full - reserve then keep[x.m.k] = true; mtot = add_len(x.m.len) end
            end
        end
        local wants_run = na + nt + #out > 0
        R = lay_run(math.max(0, full - mtot - ((mtot > 0 and wants_run) and S.gap or 0)), #out)
        return mtot + ((mtot > 0 and R.len > 0) and S.gap or 0) + R.len <= full + 0.01
    end
    local fits = plan()
    local squeeze = S.must_over == "squeeze"
    -- Squeezed: the largest scale (down to mmin) at which the ones still shown fit beside "more".
    local function squeeze_to()
        local sum, cnt = 0, 0
        for _, m in ipairs(musts) do if not gone[m.k] then sum, cnt = sum + m.len, cnt + 1 end end
        if cnt == 0 then ms = 1; return end
        local run = (na + nt + #out > 0) and (S.gap + S.min) or 0
        ms = math.max(S.mmin, math.min(1, (full - run - S.mgap * (cnt - 1)) / sum))
    end
    if not fits and #musts > 0 and squeeze then squeeze_to(); fits = plan() end
    -- Then the outermost go into the "more" card, one by one.
    while not fits and #out < #musts do
        local m = musts[#musts - #out]
        out[#out + 1] = m.k
        gone[m.k] = true
        if squeeze then squeeze_to() end
        fits = plan()
    end
    local nothing = not fits -- not even the "more" mark fits: nothing shows at all
    if nothing then keep, mtot, R = {}, 0, { pa = PA, pt = PT, sa = 0, st = 0, pm = 0, len = 0 } end
    local room = math.max(0, full - mtot - ((mtot > 0 and R.len > 0) and S.gap or 0))

    local sa, st, pa, pt, pm, len = R.sa, R.st, R.pa, R.pt, R.pm, R.len
    local a0 = r.hold == "b" and (r.b - len) or r.a
    local o = { app = {}, tray = {}, pa = pa, pt = pt, pm = pm, a0 = a0, a1 = a0 + len, len = len,
        hidden = (na - sa) + (nt - st), hidden_apps = na - sa, hidden_tray = nt - st, shown_apps = sa, shown_tray = st, room = room,
        mark = {}, mlen = mtot, mscale = ms, mark_out = out }
    if nothing then
        o.mark_out = {}
        for _, m in ipairs(musts) do o.mark_out[#o.mark_out + 1] = m.k end
    end
    local c = a0
    for i = 1, sa do o.app[i] = c + pa / 2; c = c + pa end
    if sa > 0 and st > 0 then c = c + S.gap end
    for i = 1, st do o.tray[i] = c + pt / 2; c = c + pt end
    if pm > 0 then o.more = c + pm / 2 end

    -- The marks, outwards from the run's free end.
    o.lo, o.hi = o.a0, o.a1
    if mtot > 0 then
        local sign = r.hold == "b" and -1 or 1
        local cur = (r.hold == "b" and o.a0 or o.a1) + sign * ((len > 0) and S.gap or 0)
        for _, m in ipairs(mk) do
            if keep[m.k] then
                o.mark[m.k] = cur + sign * m.len * ms / 2
                cur = cur + sign * (m.len * ms + S.mgap)
            end
        end
        cur = cur - sign * S.mgap
        if r.hold == "b" then o.lo = cur else o.hi = cur end
    end
    o.any = (len > 0 or mtot > 0)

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

-- A strip item's hit area: its pitch along the stroke, the stroke's thickness across.
function M.strip_hit(edge, c, pitch, W, H)
    local x, y = M.along(edge, c, nil, W, H)
    local _, _, th = M.inward(edge)
    local w, h = M.box(edge, pitch, th)
    return { x = x - w / 2, y = y - h / 2, w = w, h = h }
end

-- Where the bar's title must end with the run and the marks laid out as `s` (M.strip): 40 px before
-- them.
function M.title_end(s, W, H)
    local L = M.letters("top", W, H)
    if s and s.any then return s.lo - 40 end
    return L.search.x - 40
end

-- ---------------------------------------------------------------------------------------------
-- Tooltips (shell/tips.lua): a small drop hanging off the stroke on a neck, a pill `w` x `h` with
-- the name in it. It hangs towards the windows from the item at (x, y) on the stroke's centre line:
-- SHALLOW px past the stroke's side, or, for a bead (`deep`), past where its dripped drop hangs.
-- Returns the pill's centre relative to (x, y) (kept on screen along the stroke) and the neck's
-- length from the centre line.
M.TIP = { h = 34, shallow = 14, deep = 92, margin = 10 }
function M.tip(edge, x, y, w, h, deep, W, H)
    local ix, iy, th = M.inward(edge)
    local reach = deep and M.TIP.deep or (th / 2 + M.TIP.shallow)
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

-- Hit areas on the stroke, in frame pixels: the clock, the search glyph and the status glyphs (the
-- beads' and drops' are below). The shell puts its handlers here.
function M.hits(edge, W, H)
    local L, b = M.letters(edge, W, H), M.stroke(edge, W, H)
    if not L.clock then return {} end
    local o = {}
    if edge == "left" then
        o.clock = { x = b.x, y = L.clock.y - 50, w = b.w, h = 100 }
        o.search = { x = b.x, y = L.search.y - 22, w = b.w, h = 44 }
        o.glyphs = { x = b.x, y = L.glyphs.y - 8, w = b.w, h = 134 }
    else
        o.clock = { x = L.clock.x - 50, y = b.y, w = 100, h = b.h }
        o.search = { x = L.search.x - 22, y = b.y, w = 44, h = b.h }
        o.glyphs = { x = L.glyphs.x - 8, y = b.y, w = 160, h = b.h }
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

-- The dripped drop's hit square: its circle's box, 6 % smaller so the corners reach less far.
function M.drop_hit(edge, slot, n, act, W, H)
    local x, y, r = M.drop(edge, slot, n, act, W, H)
    local a = 2 * r * 0.94
    return { x = x - a / 2, y = y - a / 2, w = a, h = a }
end

-- The hover band that brings the drops out: the beads, the stroke's margin to the screen edge,
-- the zone and niri's gap (`gap`, the settings' `gaps`), so it never reaches over a window.
function M.band(edge, n, gap, W, H)
    local deep = M.RESERVE[edge] + gap
    if edge == "top" then
        local b = M.stroke("top", W, H)
        return { x = b.x - 20, y = 0, w = M.after_beads(edge, n, W, H) + 10 - (b.x - 20), h = deep }
    end
    if edge == "left" then
        local b = M.stroke("left", W, H)
        return { x = 0, y = b.y - 20, w = deep, h = M.after_beads(edge, n, W, H) + 10 - (b.y - 20) }
    end
    local b = M.stroke("bottom", W, H, n)
    local x0 = b.x - 20
    return { x = x0, y = H - deep, w = M.after_beads(edge, n, W, H) + 10 - x0, h = deep }
end

return M
