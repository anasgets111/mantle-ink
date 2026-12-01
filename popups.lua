-- Popups that bloom out of the ink. A card opens in three overlapping parts: a neck swells under
-- the stroke, a drop is squeezed out of it on a tether, and the drop spreads into the card while
-- four shallow swells on its sides ring once and settle. A notification drips instead: its drop
-- falls on a thread before it spreads. Closing runs the same path back with no ring: the lettering
-- goes first, then the card draws in, the drop is pulled home and the neck folds. Open and close
-- are each compiled once into keyframes (lib/moves.lua's sampler). The engine starts a keyframe
-- run when a property's list changes from the last pass, so flipping between the open and the
-- close list replays each, while a reload that rebuilds the same list continues the run on screen.
local Mv = require("lib.moves")
local Pal = require("lib.palette")
local Gl = require("lib.glyphs")
local Lt = require("letters")
local P = {}
-- Colours by role (lib/palette.lua): the lettering is the pen, knocked out of the ink, as on the
-- stroke. A closed popup is invisible, so its colours fade on the plain entry (COLOUR) even at
-- start.
local PEN = Lt.PEN
local function pen(alpha) return Pal.role(Lt.pal, "pen", alpha) end

local function clamp(v, a, b) return math.max(a or 0, math.min(b or 1, v)) end
local function lerp(a, b, p) return a + (b - a) * p end
local function seg(t, a, b) return clamp((t - a) / (b - a)) end
local function out(p) return 1 - (1 - p) ^ 3 end
local function copy(t) local o = {}; for k, v in pairs(t) do o[k] = v end; return o end

-- Seconds. A bloom has spread by SPREAD and its ring has settled by OPEN_T; a drip has spread by
-- DRIP_SPREAD. Closing waits INK_WAIT for the lettering to go.
P.OPEN_T, P.CLOSE_T, P.SPREAD = 0.7, 0.48, 0.62
P.DRIP_T, P.DRY_T, P.DRIP_SPREAD = 1.0, 0.68, 0.86
local INK_WAIT = 0.04
-- Milliseconds: when the lettering lands after the ink starts, and how long it fades in and out.
P.LETTERS_IN, P.NOTE_IN = 440, 700
P.FADE_IN, P.FADE_OUT = 200, 90
local COLOUR = Pal.FADE
local IDS = { "web", "neck", "body", "sw1", "sw2", "sw3", "sw4" }
P.RADIUS = 36
local R0 = 32 -- the drop a card spreads from
local TETHER = 14 -- half the tether between the stroke and a card at rest
local POUR = 20 -- half the tether while the drop is squeezed out
local THREAD = 6.5 -- half a falling drip's thread: just over the ~10.8 px a lone strip needs to
-- survive the goo's blur

-- Where the drop stops and the card spreads from: inside the card's side that faces the stroke, in
-- line with the neck.
local function seed(c)
    if c.edge == "left" then return c.x + R0 + 2, c.neck.y end
    if c.edge == "bottom" then return c.neck.x, c.y + c.h - R0 - 2 end
    return c.neck.x, c.y + R0 + 2
end

-- The tether: from the stroke's centre line into the body, on the neck's line, `half` either side.
local function tether(c, body, half)
    local n = c.neck
    if c.edge == "left" then
        half = math.min(half, body.h / 2)
        local x1 = body.x + math.min(24, body.w / 2)
        return { x = c.ax, y = n.y - half, w = math.max(0, x1 - c.ax), h = 2 * half }
    end
    half = math.min(half, body.w / 2)
    if c.edge == "bottom" then
        local y0 = body.y + body.h - math.min(24, body.h / 2)
        return { x = n.x - half, y = y0, w = 2 * half, h = math.max(0, c.ay - y0) }
    end
    local y1 = body.y + math.min(24, body.h / 2)
    return { x = n.x - half, y = c.ay, w = 2 * half, h = math.max(0, y1 - c.ay) }
end

-- Swell `w` (lib/geom.lua's card) on body `b` at size `s`: a flat ellipse along one side, `wob` px
-- further out.
local function swell(w, b, s, wob)
    local across, along, inset = w.across * s, w.along * s, (w.across - w.out) * s
    if w.side == "left" or w.side == "right" then
        return { cx = w.side == "left" and b.x + inset or b.x + b.w - inset, cy = b.y + w.at * b.h,
            rx = math.max(0, across + wob), ry = along }
    end
    return { cx = b.x + w.at * b.w, cy = w.side == "top" and b.y + inset or b.y + b.h - inset,
        rx = along, ry = math.max(0, across + wob) }
end

-- One popup's blobs for plan `k`: neck (0 to 1), grow and d (the drop's size and travel, 0 to 1),
-- sn and st (the spread across and along the stroke), half (the tether), and per-swell wobble.
local function shape(c, k, wob)
    local sx, sy = seed(c)
    local r = lerp(16, R0, k.d) * k.grow
    local cx, cy = lerp(c.ax, sx, k.d), lerp(c.ay, sy, k.d)
    local fx, fy = k.st, k.sn
    if c.edge == "left" then fx, fy = k.sn, k.st end
    local body = { x = lerp(cx - r, c.x, fx), w = lerp(2 * r, c.w, fx), y = lerp(cy - r, c.y, fy), h = lerp(2 * r, c.h, fy) }
    -- Round as a drop while it spreads; its corners tighten to the card's as it lands.
    body.radius = lerp(math.min(body.w, body.h) / 2, P.RADIUS, math.min(k.sn, k.st) ^ 1.6)
    local o = { body = body }
    o.neck = { cx = c.neck.x, cy = c.neck.y, r = c.neck.r * k.neck }
    o.web = tether(c, body, k.half)
    -- The swells come only once the corners have mostly tightened: on a drop still round, one near
    -- a corner stood out past the curve as a tooth.
    local s = clamp((math.min(k.sn, k.st) - 0.5) / 0.5) ^ 2
    for i, w in ipairs(c.sw) do o["sw" .. i] = swell(w, body, s, wob and wob[i] or 0) end
    return o
end

-- The plans against time from the start of the open. A bloom's drop is squeezed out fast and
-- spreads with the side away from the stroke a little ahead; a drip's drop falls like a weight.
local function bloom_plan(t)
    local st = out(seg(t, 0.2, P.SPREAD))
    return { neck = out(seg(t, 0, 0.14)), grow = seg(t, 0, 0.08), d = out(seg(t, 0.03, 0.24)),
        sn = out(seg(t, 0.16, 0.56)), st = st, half = lerp(POUR, TETHER, st) }
end
local function drip_plan(t)
    local st = out(seg(t, 0.38, P.DRIP_SPREAD))
    return { neck = out(seg(t, 0, 0.12)), grow = seg(t, 0, 0.1), d = seg(t, 0.02, 0.4) ^ 2,
        sn = out(seg(t, 0.34, 0.8)), st = st, half = lerp(THREAD, TETHER, st) }
end

-- The ring: from t0 each swell swings out, back and out again, decaying, one after another, and is
-- still by `stop`.
local function ring(t, t0, stop)
    local o = {}
    for i = 1, 4 do
        local u = t - t0 - 0.035 * (i - 1)
        o[i] = u > 0 and 7 * math.exp(-5 * u) * math.sin(2 * math.pi * 2.6 * u) * (1 - seg(t, stop - 0.08, stop)) or 0
    end
    return o
end

local function frames(c)
    local plan, spread, T, T_dry, t_ring = bloom_plan, P.SPREAD, P.OPEN_T, P.CLOSE_T, 0.36
    if c.drip then plan, spread, T, T_dry, t_ring = drip_plan, P.DRIP_SPREAD, P.DRIP_T, P.DRY_T, 0.6 end
    return { T = T, frame = function(t) return shape(c, plan(t), ring(t, t_ring, T)) end },
        { T = T_dry, frame = function(t) return shape(c, plan(spread * (1 - seg(t, INK_WAIT, T_dry - 0.02)))) end }
end

-- Open and close keyframes for card `c`, compiled once per card.
local cache = {}
local function keys(c)
    local key = string.format("%g,%g,%g,%g,%g,%g,%s", c.x, c.y, c.w, c.h, c.ax, c.ay, tostring(c.drip))
    if not cache[key] then
        local open, close = frames(c)
        cache[key] = { open = Mv.compile(open, {}, 1), close = Mv.compile(close, {}, 1) }
    end
    return cache[key]
end

local function is_sig(x) return type(x) == "userdata" end

-- One card's open and closed blob props, compiled once per card.
local props_cache = {}
local function card_props(c)
    local key = string.format("%g,%g,%g,%g,%g,%g,%s", c.x, c.y, c.w, c.h, c.ax, c.ay, tostring(c.drip))
    if not props_cache[key] then
        local plan = c.drip and drip_plan or bloom_plan
        local on, off = shape(c, plan(c.drip and P.DRIP_SPREAD or P.SPREAD)), shape(c, plan(0))
        local o = { key = key }
        for _, id in ipairs(IDS) do o[id] = { on = Mv.props(on[id]), off = Mv.props(off[id]) } end
        props_cache[key] = o
    end
    return props_cache[key]
end

-- The popup's ink, for the goo group. `c` is the card, or a signal of one (the notification's
-- anchor moves with the workspace count). `is_open` is a boolean signal, `colour` the fill (a
-- signal). `seen` is a table that lives as long as the edge does: a popup carries no keyframes
-- until it has opened at this edge and anchor, or an edge change, which recompiles every card,
-- would replay each closed popup's dry-back at its new anchor. A card that moves while open opens
-- again where it now hangs; one that moves while closed just moves.
function P.bloom(name, c, is_open, colour, seen)
    local card = is_sig(c) and c or is_open:map(function() return c end)
    -- Compiled now, while the shell evaluates, so the first open doesn't pay for it (3 ms).
    keys(card:get())
    local both = computed({ is_open, card }, function(o, cd) return { o = o, c = cd, p = card_props(cd) } end)
    local nodes = {}
    for _, id in ipairs(IDS) do
        local function pick(prop)
            return both:map(function(b) local q = b.p[id]; return (b.o and q.on or q.off)[prop] end)
        end
        nodes[#nodes + 1] = rect {
            id = "ink-" .. name .. "-" .. id,
            width = pick("width"), height = pick("height"), translate = pick("translate"),
            scale = card_props(card:get())[id].on.scale and pick("scale") or nil, origin = { x = 0.5, y = 0.5 },
            radius = (id == "body" and pick("radius")) or (id == "web" and 0) or 8192,
            background = colour,
            animate = both:map(function(b)
                local at = name .. "@" .. b.p.key
                if b.o then seen[at] = true end
                if not seen[at] then return { background = COLOUR } end
                local k = keys(b.c)
                local e = copy((b.o and k.open or k.close)[id])
                e.background = COLOUR
                return e
            end),
        }
    end
    return nodes
end

-- Lettering that lands once the ink has spread (after `delay` ms) and leaves as it dries.
function P.letters(is_open, kids, delay, extra)
    local node = {
        hittable = false,
        opacity = is_open:map(function(o) return o and 1 or 0 end),
        animate = is_open:map(function(o)
            return { opacity = { duration = o and P.FADE_IN or P.FADE_OUT, easing = o and "out_quad" or "in_quad",
                delay = o and (delay or P.LETTERS_IN) or 0 } }
        end),
        children = kids,
    }
    for k, v in pairs(extra or {}) do node[k] = v end
    return rect(node)
end

-- Text whose capitals and figures are centred on y, starting at x (or centred on it, or ending
-- at it): its line box is centred in a fixed box and dropped by letters.lua's OPTICAL. In the pen.
function P.label(content, x, y, size, opts)
    opts = opts or {}
    local w, h = opts.width or 300, size * 1.5
    local align = opts.align or "start"
    local left = align == "center" and x - w / 2 or (align == "end" and x - w or x)
    return rect {
        width = w, height = h, translate = { x = left, y = y - h / 2 }, opacity = opts.opacity or 1,
        children = { text { content = content, font = Lt.SERIF, italic = opts.italic or false, font_size = size,
            letter_spacing = opts.spacing or 0, foreground = PEN, animate = { foreground = COLOUR }, width = w,
            text_align = align, align_v = "center",
            translate = { x = 0, y = size * Lt.OPTICAL } } },
    }
end

-- ---------------------------------------------------------------------------------------------
-- The calendar: a month of days, Sunday first. Today is ringed by hand (trim_end) after the
-- bloom; the selected day is underlined. The header's ‹ › (drawn in the ink's hand), the wheel and
-- Page Up/Down change the month, the arrow keys move the day across month ends, Home goes back to
-- today.

P.CAL_W, P.CAL_H = 480, 446
local MONTHS = { "January", "February", "March", "April", "May", "June", "July", "August", "September", "October",
    "November", "December" }
local RING = { { "M", -21, 3 }, { "C", -22, -14, 17, -18, 21, -3 }, { "C", 24, 12, -4, 18, -16, 9 },
    { "C", -21, 5, -17, -7, -6, -11 } }

local function ring_commands(cx, cy)
    local cmds = {}
    local a = math.rad(-8)
    local ca, sa = math.cos(a), math.sin(a)
    for i, c in ipairs(RING) do
        local pts = {}
        for k = 2, #c, 2 do
            local x, y = c[k] * 1.2, c[k + 1] * 1.2
            pts[#pts + 1] = cx + x * ca - y * sa
            pts[#pts + 1] = cy + x * sa + y * ca
        end
        cmds[i] = { op = c[1], points = pts }
    end
    return cmds
end

-- Days in month m of year y, and the weekday (0 = Sunday) of its first day.
local function month_shape(y, m)
    local days = tonumber(os.date("%d", os.time({ year = y, month = m + 1, day = 0, hour = 12 })))
    local col = tonumber(os.date("%w", os.time({ year = y, month = m, day = 1, hour = 12 })))
    return days, col
end
local function shifted(y, m, k)
    local z = m - 1 + k
    return y + math.floor(z / 12), z % 12 + 1
end

-- The grid: a column's centre and a row's. The first week sits under the divider whatever the
-- month; a month of five weeks leaves its spare row at the foot of the card, where it reads as the
-- month's end (centred, it left a band under the weekdays that read as missing controls).
local function cal_x(c, col) return c.x + 60 + col * 60 end
local function cal_y(c, row) return c.y + 190 + row * 42 end

-- The month arrows in the header, right of the year: centre x in the card, the month step, and a
-- chevron in a 36x40 box, its strokes bowed a little like the pen's.
local ARROW_Y = 70 -- on the year's figures
local ARROWS = {
    { name = "prev", cx = 398, k = -1, cmds = { { op = "M", points = { 22.5, 12 } }, { op = "C", points = { 19, 15.6, 16, 18.4, 14, 20 } },
        { op = "C", points = { 16, 21.6, 19, 24.4, 22.5, 28 } } } },
    { name = "next", cx = 434, k = 1, cmds = { { op = "M", points = { 13.5, 12 } }, { op = "C", points = { 17, 15.6, 20, 18.4, 22, 20 } },
        { op = "C", points = { 20, 21.6, 17, 24.4, 13.5, 28 } } } },
}

-- `c` is the card; `S` holds the signals: today ("YYYY-MM-DD"), open, offset (months from
-- today's), from_off (the month shown before the last change), sel and sel_off (the selected day
-- and its month's offset), sel_from and sel_from_off (the selection before the last pick), nav
-- (month changes since opening), dir (the last change's way, 1 forward), press (pressed control
-- name). Returns the lettering, the hit areas, and the popup's key handler.
function P.calendar(c, S)
    local x0, y0 = c.x, c.y
    local function col_x(col) return cal_x(c, col) end
    local function row_y(row) return cal_y(c, row) end
    local function view_at(today, off)
        local ty, tm, td = today:match("^(%d+)-(%d+)-(%d+)$")
        ty, tm, td = tonumber(ty) or 2026, tonumber(tm) or 11, tonumber(td) or 19
        local y, m = shifted(ty, tm, off)
        local days, col = month_shape(y, m)
        return { y = y, m = m, off = off, days = days, col = col,
            today = (y == ty and m == tm) and td or nil, td = td }
    end
    local view = computed({ S.today, S.offset }, view_at)
    local was = computed({ S.today, S.from_off }, view_at)
    local function day_of(v, k) local n = k - v.col + 1; return (n >= 1 and n <= v.days) and n or nil end
    local function weekend(k) return (k % 7 == 0 or k % 7 == 6) and 0.62 or 1 end

    local month_kids = {
        P.label(view:map(function(v) return MONTHS[v.m] end), x0 + 40, y0 + 66, 37, { italic = true, width = 300 }),
    }
    -- The year stays put while the page turns; it sits on the month's baseline.
    local kids = {
        rect { width = 408, height = 1.4, background = PEN, opacity = 0.22, translate = { x = x0 + 36, y = y0 + 146 },
            animate = { background = COLOUR } },
        P.label(view:map(function(v) return tostring(v.y) end), x0 + 368, y0 + 70, 20,
            { align = "end", width = 120, opacity = 0.6, spacing = 1.2 }),
    }
    -- The arrows stay put while the page turns: faint at rest, full under the pointer, pressed in.
    for _, a in ipairs(ARROWS) do
        local hov = hover("cal-" .. a.name)
        kids[#kids + 1] = rect {
            width = 36, height = 40, translate = { x = x0 + a.cx - 18, y = y0 + ARROW_Y - 20 },
            origin = { x = 0.5, y = 0.5 },
            scale = S.press:map(function(pr) return pr == a.name and 0.84 or 1 end),
            opacity = computed({ hov, S.press }, function(h, pr) return pr == a.name and 1 or (h and 0.95 or 0.6) end),
            animate = { scale = { duration = 90, easing = "out_quad" }, opacity = { duration = 120, easing = "out_quad" } },
            children = { path { width = 36, height = 40, commands = a.cmds, stroke = PEN, stroke_width = 2.3,
                stroke_cap = "round", stroke_join = "round", animate = { stroke = COLOUR } } },
        }
    end
    for i, d in ipairs({ "S", "M", "T", "W", "T", "F", "S" }) do
        kids[#kids + 1] = P.label(d, col_x(i - 1), y0 + 124, 17, { align = "center", width = 40, opacity = 0.5, spacing = 1.2 })
    end
    local function cell_at(k, w, h)
        return { x = col_x(k % 7) - w / 2, y = row_y(k // 7) - h / 2 }
    end
    for k = 0, 41 do
        local hov = hover("cal-day-" .. k)
        -- The pointer's mark: a faint wash behind the day it is over, deeper while pressed. The
        -- underline is the selection's alone.
        local wash = computed({ view, hov, S.press }, function(v, h, pr)
            if not day_of(v, k) then return 0 end
            if pr == "day" .. k then return 0.2 end
            return h and 0.1 or 0
        end)
        month_kids[#month_kids + 1] = rect {
            width = 44, height = 36, translate = cell_at(k, 44, 36),
            scale = S.press:map(function(pr) return pr == "day" .. k and 0.9 or 1 end), origin = { x = 0.5, y = 0.5 },
            animate = { scale = { duration = 90, easing = "out_quad" } },
            children = {
                rect { width = 36, height = 36, radius = 18, background = PEN, translate = { x = 4, y = -1 },
                    opacity = wash, animate = { opacity = { duration = 120, easing = "out_quad" }, background = COLOUR } },
                P.label(view:map(function(v) local n = day_of(v, k); return n and tostring(n) or "" end), 22, 17, 21.6,
                    { align = "center", width = 44, opacity = weekend(k) }),
            },
        }
    end
    -- The selected day's bar: one bar that glides along a row, shown only in the selection's month
    -- and never under today's ring, where it waits hidden. Across rows it lifts: it fades where it
    -- is and comes down under the new day, instead of dragging through the digits between.
    local function bar_at(v, n) local k = math.min(n, v.days) + v.col - 1; return { x = col_x(k % 7) - 11, y = row_y(k // 7) + 14.5 }, k // 7 end
    local bar = computed({ view, S.sel, S.sel_off, S.sel_from, S.sel_from_off }, function(v, sel, so, sf, sfo)
        if so ~= v.off or sel == v.today then return { at = bar_at(v, v.today or 1), shown = false } end
        local at, row = bar_at(v, sel)
        local from, from_row = bar_at(v, sf)
        local lift = sfo == v.off and sf ~= v.today and from_row ~= row
        return { at = at, shown = true, from = lift and from or nil }
    end)
    local GLIDE = { translate = { duration = 150, easing = "out_cubic" }, opacity = { duration = 120, easing = "out_quad" },
        background = COLOUR }
    month_kids[#month_kids + 1] = rect {
        width = 22, height = 2.6, radius = 1.3, background = PEN,
        translate = bar:map(function(b) return b.at end), opacity = bar:map(function(b) return b.shown and 0.9 or 0 end),
        animate = bar:map(function(b)
            if not b.from then return GLIDE end
            return {
                translate = { keyframes = { b.from, { value = b.from, duration = 70 }, { value = b.at, duration = 1 } }, duration = 70 },
                opacity = { keyframes = { 0.9, { value = 0, duration = 70, easing = "out_quad" }, { value = 0.9, duration = 150, easing = "out_quad" } },
                    duration = 150 },
                background = COLOUR,
            }
        end),
    }
    -- Today's ring, drawn by hand as the ink settles, and again on coming back to this month.
    month_kids[#month_kids + 1] = path {
        width = x0 + c.w, height = y0 + c.h, stroke = PEN, stroke_width = 2.6, stroke_cap = "round", stroke_join = "round",
        commands = view:map(function(v)
            if not v.today then return ring_commands(-200, -200) end
            local k = v.today + v.col - 1
            return ring_commands(col_x(k % 7), row_y(k // 7) - 1)
        end),
        trim_end = 1,
        animate = computed({ S.open, view, S.nav }, function(o, v, nav)
            if not o or not v.today then return { stroke = COLOUR } end
            return { stroke = COLOUR, trim_end = { keyframes = { 0, { value = 0, duration = nav == 0 and 600 or 200 },
                { value = 1, duration = 380, easing = "out_quad" } }, duration = 380, run = nav } }
        end),
    }
    -- A month change turns the page. The month left behind (its name, days and today's ring) lifts
    -- away against the change and fades in 120 ms; 100 ms in, the new month's name and days come in from
    -- the side the change went toward (forward from below) and fade up. The year, the weekdays and
    -- the arrows stay.
    local ghost = {
        P.label(was:map(function(v) return MONTHS[v.m] end), x0 + 40, y0 + 66, 37, { italic = true, width = 300 }),
    }
    for k = 0, 41 do
        ghost[#ghost + 1] = P.label(was:map(function(v) local n = day_of(v, k); return n and tostring(n) or "" end),
            col_x(k % 7), row_y(k // 7) - 1, 21.6, { align = "center", width = 44, opacity = weekend(k) })
    end
    ghost[#ghost + 1] = path {
        width = x0 + c.w, height = y0 + c.h, stroke = PEN, stroke_width = 2.6, stroke_cap = "round", stroke_join = "round",
        animate = { stroke = COLOUR },
        commands = was:map(function(v)
            if not v.today then return ring_commands(-200, -200) end
            local k = v.today + v.col - 1
            return ring_commands(col_x(k % 7), row_y(k // 7) - 1)
        end),
    }
    kids[#kids + 1] = rect {
        width = x0 + c.w, height = y0 + c.h, children = ghost, opacity = 0,
        animate = computed({ S.nav, S.dir }, function(nav, dir)
            if nav == 0 then return {} end
            return {
                translate = { keyframes = { { x = 0, y = 0 }, { value = { x = 0, y = -14 * dir }, duration = 120, easing = "out_quad" } },
                    duration = 120, run = nav },
                opacity = { keyframes = { 1, { value = 0, duration = 120, easing = "out_quad" } }, duration = 120, run = nav },
            }
        end),
    }
    kids[#kids + 1] = rect {
        width = x0 + c.w, height = y0 + c.h, children = month_kids,
        animate = computed({ S.nav, S.dir }, function(nav, dir)
            if nav == 0 then return {} end
            local from = { x = 0, y = 22 * dir }
            return {
                translate = { keyframes = { from, { value = from, duration = 100 }, { value = { x = 0, y = 0 }, duration = 260, easing = "out_cubic" } },
                    duration = 260, run = nav },
                opacity = { keyframes = { 0, { value = 0, duration = 100 }, { value = 1, duration = 200, easing = "out_quad" } },
                    duration = 200, run = nav },
            }
        end),
    }

    local function month(k)
        S.from_off:set(S.offset:get())
        S.dir:set(k > 0 and 1 or -1)
        S.offset:set(S.offset:get() + k)
        S.nav:set(S.nav:get() + 1)
    end
    local function wheel(_, steps) if steps ~= 0 then month(steps > 0 and -1 or 1) end end
    local function pick(n, off)
        S.sel_from:set(S.sel:get()); S.sel_from_off:set(S.sel_off:get())
        S.sel:set(n); S.sel_off:set(off)
    end
    -- The arrows move the selection, across month ends; in a month without it, they first pick
    -- today or the 1st.
    local function move(d)
        local v = view:get()
        if S.sel_off:get() ~= v.off then return pick(v.today or 1, v.off) end
        local n = math.min(S.sel:get(), v.days) + d
        if n < 1 then
            local y, m = shifted(v.y, v.m, -1)
            pick(month_shape(y, m) + n, v.off - 1); month(-1)
        elseif n > v.days then
            pick(n - v.days, v.off + 1); month(1)
        else
            pick(n, v.off)
        end
    end

    -- Hit areas, shown while open: the card swallows clicks and takes the wheel, each arrow turns
    -- the month, each cell selects its day.
    local hits = {
        rect { width = c.w, height = c.h, translate = { x = x0, y = y0 }, visible = S.open, on_click = function() end, on_wheel = wheel },
    }
    for _, a in ipairs(ARROWS) do
        hits[#hits + 1] = rect {
            width = 36, height = 44, translate = { x = x0 + a.cx - 18, y = y0 + ARROW_Y - 22 },
            visible = S.open, hover = hover("cal-" .. a.name),
            on_press = function() S.press:set(a.name) end,
            on_hover = function(inside) if not inside and S.press:get() == a.name then S.press:set("") end end,
            on_click = function() S.press:set(""); month(a.k) end,
            on_wheel = wheel,
        }
    end
    for k = 0, 41 do
        local name = "day" .. k
        hits[#hits + 1] = rect {
            width = 58, height = 42, translate = cell_at(k, 58, 42),
            visible = S.open, hover = hover("cal-day-" .. k),
            on_press = function() S.press:set(name) end,
            on_hover = function(inside) if not inside and S.press:get() == name then S.press:set("") end end,
            on_click = function()
                S.press:set("")
                local v = view:get()
                local n = day_of(v, k)
                if n then pick(n, v.off) end
            end,
            on_wheel = wheel,
        }
    end

    local function key(kp)
        local n = kp.name
        if n == "Left" then move(-1) elseif n == "Right" then move(1)
        elseif n == "Up" then move(-7) elseif n == "Down" then move(7)
        elseif n == "Page_Up" then month(-1) elseif n == "Page_Down" then month(1)
        elseif n == "Home" then
            if S.offset:get() ~= 0 then month(-S.offset:get()) end
            pick(view:get().td, 0)
        else return false end
        return true
    end
    return kids, hits, key
end


-- ---------------------------------------------------------------------------------------------
-- A notification drips out of the stroke and spreads into a card: a check, an italic title and a
-- smaller line. It never takes the keyboard or covers the screen. A click or the wheel on it
-- dismisses it, the pointer over it shows a close mark, and it dries back by itself.

P.NOTE_W, P.NOTE_H = 480, 130

-- `c` is the card, or a signal of one (its anchor moves with the workspace count). `S`: open
-- (boolean signal), title and line (signals), hover (its hover signal), press (state), dismiss
-- (function). Returns the lettering and the hit area.
function P.note(c, S)
    local w, h = P.NOTE_W, P.NOTE_H
    local at = is_sig(c) and c:map(function(cd) return { x = cd.x, y = cd.y } end) or { x = c.x, y = c.y }
    local cx, cy = 58, h / 2
    local kids = {
        path { width = w, height = h, stroke = PEN, stroke_width = 2.4, animate = { stroke = COLOUR },
            commands = { { op = "A", points = { cx, cy, 20.4, 0, 360 } } } },
        path { width = w, height = h, stroke = PEN, stroke_width = 2.8, stroke_cap = "round", stroke_join = "round",
            animate = { stroke = COLOUR },
            commands = { { op = "M", points = { cx - 9, cy + 1 } }, { op = "L", points = { cx - 3, cy + 7.5 } },
                { op = "L", points = { cx + 10, cy - 7 } } } },
        -- The two lines' capitals span 36 to 93 px: centred on the check.
        P.label(S.title, 100, 46, 30, { italic = true, width = w - 150 }),
        P.label(S.line, 100, 86, 19, { opacity = 0.7, width = w - 150 }),
        -- The close mark shows with the text, and brightens under the pointer.
        path { width = w, height = h, stroke = PEN, stroke_width = 2, stroke_cap = "round",
            opacity = S.hover:map(function(o) return o and 0.95 or 0.45 end),
            animate = { opacity = { duration = 140, easing = "out_quad" }, stroke = COLOUR },
            commands = { { op = "M", points = { w - 42, 26 } }, { op = "L", points = { w - 30, 38 } },
                { op = "M", points = { w - 30, 26 } }, { op = "L", points = { w - 42, 38 } } } },
    }
    local card = rect {
        width = w, height = h, translate = at, origin = { x = 0.5, y = 0.5 },
        scale = S.press:map(function(p) return p == "note" and 0.97 or 1 end), animate = { scale = { duration = 90, easing = "out_quad" } },
        children = kids,
    }
    local hit = rect {
        width = w, height = h, translate = at, visible = S.open, hover = S.hover,
        on_press = function() S.press:set("note") end,
        on_hover = function(inside) if not inside and S.press:get() == "note" then S.press:set("") end end,
        on_click = function() S.press:set(""); S.dismiss() end,
        on_wheel = function() S.dismiss() end,
    }
    return { card }, hit
end


-- ---------------------------------------------------------------------------------------------
-- The launcher: a field and the entries that match it. Typing ranks the matches first (fzf's
-- scorer) and dims the rest below them, so the card stays full. Up and Down or the wheel move the
-- selection among the matches, Return or a click opens one, Escape or a click outside closes.

P.LAUNCH_W, P.LAUNCH_H = 520, 424
local ROWS = 6

-- `S`: open (boolean signal), entries (signal of { name, kind } lists), query and sel (states),
-- press (state), launch (function taking an entry). Returns the lettering, the hit areas and the
-- key handler.
function P.launcher(c, S)
    local x0, y0 = c.x, c.y
    local ranked = computed({ S.entries, S.query }, function(list, needle)
        if needle == "" then return { rows = list, n = #list } end
        local scored, rest = {}, {}
        for i, e in ipairs(list) do
            local score, start = fuzzy(e.name, needle)
            if score then scored[#scored + 1] = { e = e, score = score, start = start, i = i } else rest[#rest + 1] = e end
        end
        table.sort(scored, function(a, b)
            if a.score ~= b.score then return a.score > b.score end
            if a.start ~= b.start then return a.start < b.start end
            return a.i < b.i
        end)
        local rows = {}
        for i, m in ipairs(scored) do rows[i] = m.e end
        for _, e in ipairs(rest) do rows[#rows + 1] = e end
        return { rows = rows, n = #scored }
    end)
    local function move(d)
        local n = math.min(ranked:get().n, ROWS)
        if n == 0 then return end
        S.sel:set((S.sel:get() - 1 + d) % n + 1)
    end
    local function open_sel()
        local r = ranked:get()
        if S.sel:get() <= r.n then S.launch(r.rows[S.sel:get()]) end
    end
    local function row_y(i) return y0 + 128 + (i - 1) * 50 end
    local field = focus_target("launch-field")
    -- Each opening starts empty. (Return clears the field after it opens an entry; the launcher is
    -- closed by then, so the cleared query never lights the list while it dries, and the field's
    -- placeholder shows the query in full paper until the card is gone.)
    local function reset() field:set_text(""); S.query:set(""); S.sel:set(1) end
    local PLACEHOLDER = Pal.entry()

    local kids = {
        textfield {
            id = "launch-field", focus_target = field, width = c.w - 92, height = 46, translate = { x = x0 + 46, y = y0 + 25 },
            font = Lt.SERIF, italic = true, font_size = 31, foreground = PEN,
            -- The placeholder fades with the palette but snaps between its open and closed alpha
            -- (rigs/night/field: `placeholder_color` tweens, though the docs' table leaves it out).
            animate = computed({ PLACEHOLDER }, function(e) return { foreground = COLOUR, placeholder_color = e } end),
            placeholder = computed({ S.open, S.query }, function(o, q) return o and "open…" or q end),
            placeholder_color = computed({ S.open, Lt.pal }, function(o, p) return o and p.pen .. "66" or p.pen end),
            -- The engine tweens neither of these, so they turn half way through the fade (Pal.mid),
            -- where the card and the pen meet.
            caret = Pal.mid:map(function(p) return { color = p.pen, width = 2 } end),
            selection = Pal.mid:map(function(p) return { background = p.pen .. "40" } end),
            autofocus = true, disabled = S.open:map(function(o) return not o end), escape = "pass",
            accessible_name = "Search",
            on_change = function(t) if S.open:get() then S.query:set(t); S.sel:set(1) end end,
            on_submit = function() open_sel() end,
            on_key = function(k)
                if k.name == "Down" then move(1); return true end
                if k.name == "Up" then move(-1); return true end
                return false
            end,
        },
        rect { width = c.w - 80, height = 1.4, background = PEN, opacity = 0.22, translate = { x = x0 + 40, y = y0 + 92 },
            animate = { background = COLOUR } },
    }
    local hits = {
        rect { width = c.w, height = c.h, translate = { x = x0, y = y0 }, visible = S.open, on_click = function() end,
            on_wheel = function(_, steps) move(steps > 0 and -1 or 1) end },
    }
    for i = 1, ROWS do
        local name = "row" .. i
        local hov = hover("launch-row-" .. i)
        local entry = ranked:map(function(r) return r.rows[i] end)
        local hit = ranked:map(function(r) return i <= r.n end)
        local look = computed({ entry, hit, S.sel, hov, S.press }, function(e, is_hit, sel, h, pr)
            if not e then return { text = 0, dot = 0 } end
            if not is_hit then return { text = 0.36, dot = 0 } end
            if sel == i or pr == name then return { text = 1, dot = 1 } end
            return { text = h and 0.92 or 0.7, dot = h and 0.35 or 0 }
        end)
        kids[#kids + 1] = rect {
            width = c.w, height = 50, translate = { x = x0, y = row_y(i) - 25 }, origin = { x = 0.5, y = 0.5 },
            scale = S.press:map(function(p) return p == name and 0.97 or 1 end), animate = { scale = { duration = 90, easing = "out_quad" } },
            children = {
                rect { width = 8, height = 8, radius = 4, background = PEN, translate = { x = 32, y = 21 },
                    opacity = look:map(function(l) return l.dot end),
                    animate = { opacity = { duration = 120, easing = "out_quad" }, background = COLOUR } },
                rect { width = c.w, height = 50, opacity = look:map(function(l) return l.text end),
                    animate = { opacity = { duration = 120, easing = "out_quad" } },
                    children = {
                        P.label(entry:map(function(e) return e and e.name or "" end), 56, 25, 26, { width = 320 }),
                        P.label(entry:map(function(e) return e and e.kind or "" end), c.w - 44, 26, 17,
                            { align = "end", width = 160, opacity = 0.72, spacing = 0.6, italic = true }),
                    } },
            },
        }
        hits[#hits + 1] = rect {
            width = c.w - 24, height = 48, translate = { x = x0 + 12, y = row_y(i) - 24 }, visible = S.open, hover = hov,
            on_press = function() S.press:set(name) end,
            on_hover = function(inside)
                if inside and hit:get() then S.sel:set(i) end
                if not inside and S.press:get() == name then S.press:set("") end
            end,
            on_click = function() S.press:set(""); if hit:get() then S.launch(entry:get()) end end,
            on_wheel = function(_, steps) move(steps > 0 and -1 or 1) end,
        }
    end
    local function key(k)
        if k.name == "Down" then move(1) elseif k.name == "Up" then move(-1)
        elseif k.name == "Return" then open_sel() else return false end
        return true
    end
    return kids, hits, key, reset
end


-- ---------------------------------------------------------------------------------------------
-- Quick settings, from the status glyphs: the volume as ink standing in a paper drop, the network,
-- the battery and a quiet-hours switch. The wheel anywhere on the card or Up/Down move the volume,
-- a press in the drop sets it, a click or Space flips the switch.

P.QS_W, P.QS_H = 400, 300
-- The volume drop, card-local: a tip and a round bowl in one outline, `d` wide and `h` tall, its
-- bowl centred on (cx, cy).
local DROP = { cx = 88, cy = 166, d = 116, h = 196 }
local TEARDROP = { { op = "M", points = { 58, 0 } }, { op = "C", points = { 66, 30, 116, 86, 116, 138 } },
    { op = "C", points = { 116, 170, 90, 196, 58, 196 } }, { op = "C", points = { 26, 196, 0, 170, 0, 138 } },
    { op = "C", points = { 0, 86, 50, 30, 58, 0 } }, { op = "Z", points = {} } }

-- `S`: open, volume, net_name, battery (signals), status (the glyphs' states, Gl.live()),
-- set_volume (function), quiet and press (states), fill (the ink's fill, a signal). Returns the
-- lettering, the hit areas and the key handler.
function P.qs(c, S)
    local w, h = c.w, c.h
    local r = DROP.d / 2
    local top = DROP.cy + r - DROP.h
    local function nudge(d) S.set_volume(math.max(0, math.min(1, S.volume:get() + d))) end
    local hov_drop, hov_quiet = hover("qs-drop"), hover("qs-quiet")
    -- The ink stands in the drop to the volume's height, tip and all; above it the drop is paper.
    -- Both halves are cut by the one outline, so no paper rims the ink.
    local level = { duration = 280, easing = "out_cubic" }
    local drop = rect {
        width = DROP.d, height = DROP.h, translate = { x = DROP.cx - r, y = top }, origin = { x = 0.5, y = 0.6 },
        scale = computed({ hov_drop, S.press }, function(hv, p) return p == "drop" and 0.97 or (hv and 1.03 or 1) end),
        shape = { commands = TEARDROP }, clip = "rounded", border_width = 1.4, border_color = pen("99"),
        animate = { scale = { duration = 120, easing = "out_quad" }, border_color = COLOUR },
        children = {
            rect { width = DROP.d, background = PEN, animate = { height = level, background = COLOUR },
                height = S.volume:map(function(v) return DROP.h * (1 - v) + 0.5 end) },
            rect { width = DROP.d, background = S.fill, animate = { height = level, translate = level, background = COLOUR },
                height = S.volume:map(function(v) return DROP.h * v end),
                translate = S.volume:map(function(v) return { x = 0, y = DROP.h * (1 - v) } end) },
        },
    }
    local pct = S.volume:map(function(v) return string.format("%d %%", math.floor(v * 100 + 0.5)) end)
    local quiet_on = S.quiet:map(function(q) return q end)
    -- The switch's colours change when it flips (160 ms; the knob snaps) and when the palette turns.
    local SWITCH, KNOB = Pal.entry({ duration = 160, easing = "out_quad" }), Pal.entry()
    local kids = {
        drop,
        P.label(pct, DROP.cx, DROP.cy + r + 32, 22, { align = "center", width = 120, spacing = 0.6 }),
        P.label("Settings", 180, 62, 30, { italic = true, width = 200 }), -- the drop is the volume
        rect { width = w - 216, height = 1.4, background = PEN, opacity = 0.22, translate = { x = 180, y = 96 },
            animate = { background = COLOUR } },
        -- The stroke's own glyphs (lib/glyphs.lua), on the card.
        rect { width = 40, height = 30, translate = { x = 180, y = 121 },
            children = { Gl.network(S.status.network, Lt.pal, { fade = Lt.GLYPH_FADE }) } },
        P.label(S.net_name, 230, 136, 22, { width = 150 }),
        rect { width = 40, height = 30, translate = { x = 180, y = 169 },
            children = { Gl.battery(S.status.battery, Lt.pal, { fade = Lt.GLYPH_FADE }) } },
        P.label(S.battery:map(function(b) return string.format("%d %%", math.floor(b * 100 + 0.5)) end), 230, 184, 22, { width = 150 }),
        P.label("Quiet hours", 180, 240, 22, { width = 140, opacity = 0.9 }),
        -- The switch: a paper outline, its knob slides and fills when on.
        rect { width = 46, height = 26, radius = 13, border_width = 2, border_color = PEN, translate = { x = 320, y = 227 },
            scale = computed({ hov_quiet, S.press }, function(hv, p) return p == "quiet" and 0.94 or (hv and 1.06 or 1) end),
            origin = { x = 0.5, y = 0.5 },
            animate = { scale = { duration = 120, easing = "out_quad" }, background = SWITCH, border_color = COLOUR },
            background = computed({ quiet_on, Lt.pal }, function(q, p) return q and p.pen or p.pen .. "00" end),
            children = { rect { width = 16, height = 16, radius = 8, translate = quiet_on:map(function(q) return { x = q and 25 or 5, y = 5 } end),
                background = computed({ quiet_on, S.fill, PEN }, function(q, f, pn) return q and f or pn end),
                animate = { translate = { duration = 180, easing = "out_back" }, background = KNOB } } } },
    }
    local function wheel(_, steps) nudge(steps > 0 and 0.05 or -0.05) end
    local hits = {
        rect { width = w, height = h, translate = { x = c.x, y = c.y }, visible = S.open, on_click = function() end, on_wheel = wheel },
        rect { width = DROP.d, height = DROP.h, translate = { x = c.x + DROP.cx - r, y = c.y + top }, visible = S.open,
            hover = hov_drop, on_wheel = wheel,
            on_press = function(_, _, ptr)
                S.press:set("drop")
                -- The pointer is node-local: the level goes where it presses.
                if ptr then S.set_volume(math.max(0, math.min(1, 1 - ptr.y / DROP.h))) end
            end,
            on_hover = function(inside) if not inside and S.press:get() == "drop" then S.press:set("") end end,
            on_click = function() S.press:set("") end },
        rect { width = w - 196, height = 40, translate = { x = c.x + 176, y = c.y + 220 }, visible = S.open, hover = hov_quiet,
            on_press = function() S.press:set("quiet") end,
            on_hover = function(inside) if not inside and S.press:get() == "quiet" then S.press:set("") end end,
            on_click = function() S.press:set(""); S.quiet:set(not S.quiet:get()) end, on_wheel = wheel },
    }
    local function key(k)
        if k.name == "Up" or k.name == "Right" then nudge(0.05)
        elseif k.name == "Down" or k.name == "Left" then nudge(-0.05)
        elseif k.name == "space" or k.name == "Return" then S.quiet:set(not S.quiet:get())
        else return false end
        return true
    end
    local card = rect { width = w, height = h, translate = { x = c.x, y = c.y }, children = kids }
    return { card }, hits, key
end

return P
