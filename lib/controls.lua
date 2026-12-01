-- Ink's controls, drawn with the pen in paper on an ink card: the owner's picks (DESIGN.md), built
-- from rigs/controls.
--
--   C.toggle    the ink well: a pen ring that floods with paper when on
--   C.slider    a pen track, the value a solid tapered stroke with a blot at its end; continuous
--   C.button    italic text for most actions, a paper blot for the key one, vermilion if destructive
--   C.rows      hairline pen rules, a drop in the margin marking the selection (rules optional)
--   C.password  plain quiet bullets; on a wrong password the dots run and fade
--   C.busy      the nib circling
--
-- Every control takes one table. Common keys:
--   id       unique string ([%w-]): names its hover, focus, press state and geometry
--   pal      the palette signal, lib/palette.lua's `Pal.of(...)`; strokes and lettering take its
--            `pen` role (paper on the ink), a paper blot's lettering `body`, warnings `verm`
--   box      { x, y, w, h }: where the face sits in its parent (each control has a default size)
--   at       { x, y }: the face parent's origin in the hit areas' parent (default 0, 0), so faces
--            can live on a card while the hit areas live in a surface-wide layer, as in popups.lua
--   visible  a boolean or signal: the hit areas exist only while true (default always)
--   force    "" or nil to follow the pointer; "rest", "hover" or "press" (a value or a signal) pins
--            the look, for previews and contact sheets (C.rows takes { row = i, look = ... })
--   name     the accessible name (defaults to the label or text)
-- and returns `face, hits`: one node to put among the card's faces, and a list of hit areas (each
-- named, so Tab reaches it and Enter or Space works it, with the focus shown in ink instead of the
-- engine's outline). C.password and C.busy return no hit areas.
--
-- Determinism: every jitter is a hash of a seed derived from the id, so a control draws the same
-- on every pass and every reload. Reduced motion (Pal.reduced_motion) drops the slosh, the squash
-- and the run, keeping plain fades and glides.
local Pen = require("lib.pen")
local Pal = require("lib.palette")
local C = {}

local TOUCH = 120 -- ms: hover and press feedback

local function safe(id)
    assert(type(id) == "string" and id:match("^[%w%-]+$"), "controls: id must be a string of letters, digits and '-'")
    return id:gsub("%-", "_")
end

local function box_of(o, w, h)
    local b = o.box or {}
    return { x = b.x or 0, y = b.y or 0, w = b.w or w, h = b.h or h }
end

-- The pointer's look on one hit area: { hover, press }. Hover covers keyboard focus too.
local function pointer(id, force)
    local hv, fv = hover("ctl-" .. id), focus_visible("ctl-" .. id)
    local pr = state("ctl_" .. safe(id) .. "_press", false)
    local look = computed({ hv, fv, pr, force or "" }, function(h, f, p, fo)
        if fo == "rest" then return { hover = false, press = false } end
        if fo == "hover" then return { hover = true, press = false } end
        if fo == "press" then return { hover = true, press = true } end
        return { hover = h or f or p, press = p }
    end)
    return look, { hover = hv, focus = fv, press = pr }
end

-- A hit area over `box` (face coordinates, shifted by `at`): hover, focus, press and its name.
-- `extra` adds handlers (on_click, on_drag, on_wheel, on_key, ...).
local function hit(o, box, sig, name, extra)
    local at = o.at or { x = 0, y = 0 }
    local n = {
        width = box.w, height = box.h, translate = { x = at.x + box.x, y = at.y + box.y },
        hover = sig.hover, focus_visible = sig.focus, focus_ring = false, accessible_name = name,
        on_press = function(_, button) if button == "left" then sig.press:set(true) end end,
        on_hover = function(inside) if not inside and sig.press:get() then sig.press:set(false) end end,
    }
    if o.visible ~= nil then n.visible = o.visible end
    for k, v in pairs(extra or {}) do n[k] = v end
    return rect(n)
end

local function face(b, kids, extra)
    local n = { width = b.w, height = b.h, translate = { x = b.x, y = b.y }, hittable = false, children = kids }
    for k, v in pairs(extra or {}) do n[k] = v end
    return rect(n)
end

-- ---------------------------------------------------------------------------------------------
-- Toggle: the ink well. A hand-drawn pen ring; on, paper floods it from the bottom and its surface
-- sloshes and settles; off, it drains. Under the pointer a shallow pool shows and the well grows a
-- little; pressed, it gives. The whole row is the hit area.
--
-- C.toggle { id, pal, value = <boolean signal>, on_change = fn(new), label = "Quiet hours", ... }
-- Default box 360 x 52: the label from the left edge (`size`, default 21), the well's centre 20 px
-- in from the right.
function C.toggle(o)
    local pal, b = o.pal, box_of(o, 360, 52)
    local look, sig = pointer(o.id, o.force)
    local value = computed({ o.value }, function(v) return v == true end)
    local lk = computed({ value, look }, function(v, l) return { on = v, hover = l.hover, press = l.press } end)
    local r, rf = 12.8, 13.0
    local level = lk:map(function(l) return l.on and 1 or (l.hover and 0.26 or 0) end)
    local runs = Pen.runs(level)
    local last, up = level:get(), true
    local dir = level:map(function(v) up = v >= last; last = v; return up end)
    local liquid = rect {
        width = rf * 4, height = rf * 3, background = Pen.role(pal, "pen"), origin = { x = 0.5, y = 0 },
        translate = level:map(function(v) return { x = -rf, y = 2 * rf * (1 - v) } end),
        rotate = 0,
        animate = computed({ runs, dir, Pal.reduced_motion }, function(n, u, calm)
            local e = { translate = u and Pen.ease(420, calm and "out_cubic" or "out_back") or Pen.ease(360, "in_out_cubic") }
            if n > 0 and not calm then
                local f = u and { 0, -17, 11, -6, 2.5, 0 } or { 0, 12, -8, 3.5, -1, 0 }
                e.rotate = Pen.keys(f, 110, "in_out_sine", { run = n })
            end
            return e
        end),
    }
    -- The fill reaches in under the ring's stroke, so full reads as one solid blot of paper, not a
    -- dot in a ring; the ring's outer edge never comes inside rf, so the fill never shows past it.
    local fill = rect { width = 2 * rf, height = 2 * rf, translate = { x = 20 - rf, y = 20 - rf }, radius = rf, clip = "rounded",
        children = { liquid } }
    -- Tapered but never trimmed (Pen's note): the rig's ring, checked clean at 1x to 4x.
    local ring = Pen.stroke(pal, 40, 40, Pen.ring(20, 20, r, 11, { start = -120, sweep = 400, drift = 0.8, amp = 0.9 }),
        { stroke_width = 2.4, taper_start = 8, taper_end = 15 })
    local well = rect {
        width = 40, height = 40, translate = { x = b.w - 40, y = b.h / 2 - 20 }, origin = { x = 0.5, y = 0.5 },
        scale = lk:map(function(l) return l.press and 0.88 or (l.hover and 1.08 or 1) end),
        animate = { scale = Pen.ease(TOUCH) }, children = { fill, ring },
    }
    local kids = { well }
    if o.label then
        kids[#kids + 1] = Pen.label(pal, o.label, 0, b.h / 2, o.size or 21, { width = b.w - 56,
            opacity = lk:map(function(l) return l.hover and 1 or 0.9 end), animate = { opacity = Pen.ease(TOUCH) } })
    end
    local hits = { hit(o, b, sig, o.name or o.label or o.id, {
        on_click = function(_, button)
            sig.press:set(false)
            if button == "left" and o.on_change then o.on_change(not value:get()) end
        end,
    }) }
    return face(b, kids), hits
end

-- ---------------------------------------------------------------------------------------------
-- Slider: a faint pen track; the value a solid stroke along it, landing thin and thickening, with
-- a paper blot at its end that swells under the pointer and more while held. Continuous: a press
-- on the track sets the value there and dragging follows; the wheel and the arrow keys step it.
--
-- C.slider { id, pal, value = <0..1 signal>, on_change = fn(v), label = "Brightness", ... }
-- Optional: step (wheel notch and arrow key, default 0.05), format (fn(v) -> string, default
-- "62 %"; false hides the figure), label_w (124), size (19). Default box 360 x 48.
function C.slider(o)
    local pal, b = o.pal, box_of(o, 360, 48)
    local look, sig = pointer(o.id, o.force)
    local step = o.step or 0.05
    local label_w = o.label and (o.label_w or 124) or 0
    local fmt = o.format
    if fmt == nil then fmt = function(v) return string.format("%d %%", math.floor(v * 100 + 0.5)) end end
    local X0, X1 = label_w + 10, b.w - (fmt and 62 or 10)
    local cy = b.h / 2
    local seed = Pen.seed(o.id)
    local v = computed({ o.value }, function(x) return Pen.clamp(tonumber(x) or 0, 0, 1) end)
    local cmds = Pen.track(X0, X1, cy, seed, 1.6, 24)
    -- While held the value follows the pointer closely; otherwise it eases in.
    local level = look:map(function(l) return l.press and Pen.ease(60, "out_quad") or Pen.ease(260, "out_cubic") end)
    local kids = {
        Pen.stroke(pal, b.w, b.h, cmds, { stroke_width = 1.5, opacity = 0.3 }),
        -- The taper (14 px) ends on the track's level lead-in (24 px): Pen's note.
        Pen.stroke(pal, b.w, b.h, cmds, { stroke_width = 3.2, taper_start = 14, trim_end = v,
            animate = level:map(function(e) return { trim_end = e } end) }),
        -- The blot: the same path trimmed to a sliver at the value, so with a round cap it is a disc
        -- riding the track exactly, both trims tweening together.
        Pen.stroke(pal, b.w, b.h, cmds, {
            stroke_width = look:map(function(l) return l.press and 15 or (l.hover and 13 or 9.5) end),
            trim_start = v:map(function(x) return math.max(0, x - 0.002) end),
            trim_end = v:map(function(x) return math.max(0.002, x) end),
            animate = level:map(function(e) return { trim_start = e, trim_end = e, stroke_width = Pen.ease(160, "out_back") } end) }),
    }
    if o.label then
        kids[#kids + 1] = Pen.label(pal, o.label, 0, cy, o.size or 19, { width = label_w,
            opacity = look:map(function(l) return l.hover and 1 or 0.88 end), animate = { opacity = Pen.ease(TOUCH) } })
    end
    if fmt then
        kids[#kids + 1] = Pen.label(pal, v:map(fmt), b.w, cy, 17, { align = "end", width = 60, spacing = 0.4,
            opacity = look:map(function(l) return l.hover and 0.95 or 0.55 end), animate = { opacity = Pen.ease(TOUCH) } })
    end
    local function set(x) if o.on_change then o.on_change(Pen.clamp(math.floor(x * 1000 + 0.5) / 1000, 0, 1)) end end
    local function nudge(d) set(v:get() + d) end
    -- The hit area spans the track and 12 px past each end, the row's full height.
    local hb = { x = b.x + X0 - 12, y = b.y, w = X1 - X0 + 24, h = b.h }
    local hits = { hit(o, hb, sig, o.name or o.label or o.id, {
        on_drag = function(_, ptr, phase)
            if phase == "start" then sig.press:set(true) end
            if ptr and phase ~= "end" then set((ptr.x - 12) / (X1 - X0)) end
            if phase == "end" then sig.press:set(false) end
        end,
        on_click = function() sig.press:set(false) end,
        on_wheel = function(_, steps) nudge(step * steps) end,
        on_key = function(k)
            local n = k.name
            if n == "Right" or n == "Up" then nudge(step)
            elseif n == "Left" or n == "Down" then nudge(-step)
            elseif n == "Page_Up" then nudge(2 * step)
            elseif n == "Page_Down" then nudge(-2 * step)
            elseif n == "Home" then set(0)
            elseif n == "End" then set(1)
            else return false end
            return true
        end,
    }) }
    return face(b, kids), hits
end

-- ---------------------------------------------------------------------------------------------
-- Buttons. kind "text" (the default): italic lettering; under the pointer a pen underline writes
-- in under it, and pressed the word gives. kind "key": a slightly irregular paper blot with ink
-- lettering that soaks a little further under the pointer and gives when pressed. `danger` turns
-- either vermilion (a key blot then takes paper lettering).
--
-- C.button { id, pal, text = "Lock", kind = "key", danger = false, on_click = fn(), ... }
-- Optional: size (21 italic, 19 on a blot), submits_secure (true: a click also sends the armed
-- secure field on its surface). Default box: the text's estimated width plus room, 44 tall for
-- text, 34 for a blot; give box.w to fit a row.
local function blot_shape(w, h, seed, s)
    local r = h / 2
    local straight = w - h
    local per = 2 * straight + 2 * math.pi * r
    local N = 28
    local ph1, ph2, ph3 = Pen.hash(seed, 1) * 6.283, Pen.hash(seed, 2) * 6.283, Pen.hash(seed, 3) * 6.283
    local pts = {}
    for i = 0, N - 1 do
        local u = i / N
        local d = u * per
        local x, y, nx, ny
        if d < straight then
            x, y, nx, ny = r + d, 0, 0, -1
        elseif d < straight + math.pi * r then
            local a = -math.pi / 2 + (d - straight) / r
            x, y, nx, ny = w - r + r * math.cos(a), r + r * math.sin(a), math.cos(a), math.sin(a)
        elseif d < 2 * straight + math.pi * r then
            x, y, nx, ny = w - r - (d - straight - math.pi * r), h, 0, 1
        else
            local a = math.pi / 2 + (d - 2 * straight - math.pi * r) / r
            x, y, nx, ny = r + r * math.cos(a), r + r * math.sin(a), math.cos(a), math.sin(a)
        end
        local j = 0.75 * math.sin(6.283 * u * 2 + ph1) + 0.45 * math.sin(6.283 * u * 5 + ph2) + 0.25 * math.sin(6.283 * u * 9 + ph3)
        pts[#pts + 1] = { x + nx * (j + s), y + ny * (j + s) }
    end
    local c = { { op = "M", points = { pts[1][1], pts[1][2] } } }
    for i = 1, N do
        local p0, p1, p2, p3 = pts[(i - 2) % N + 1], pts[i], pts[i % N + 1], pts[(i + 1) % N + 1]
        c[#c + 1] = { op = "C", points = { p1[1] + (p2[1] - p0[1]) / 6, p1[2] + (p2[2] - p0[2]) / 6,
            p2[1] - (p3[1] - p1[1]) / 6, p2[2] - (p3[2] - p1[2]) / 6, p2[1], p2[2] } }
    end
    c[#c + 1] = { op = "Z", points = {} }
    return { commands = c }
end

function C.button(o)
    local pal = o.pal
    local key = o.kind == "key"
    local size = o.size or (key and 19 or 21)
    local est = (type(o.text) == "string" and #o.text or 8) * size * 0.5 + (key and 34 or 24)
    local b = box_of(o, math.floor(est + 0.5), key and 34 or 44)
    local look, sig = pointer(o.id, o.force)
    local seed = Pen.seed(o.id)
    local kids
    if key then
        local tilt = (Pen.hash(seed, 8) - 0.5) * 2.6
        local bh = math.min(b.h, 34)
        kids = { rect {
            width = b.w, height = b.h, origin = { x = 0.5, y = 0.5 },
            scale = look:map(function(l) return l.press and 0.94 or 1 end), animate = { scale = Pen.ease(110) },
            children = {
                rect { width = b.w, height = bh, translate = { x = 0, y = (b.h - bh) / 2 }, rotate = tilt, origin = { x = 0.5, y = 0.5 },
                    background = Pen.role(pal, o.danger and "verm" or "pen"),
                    shape = look:map(function(l) return blot_shape(b.w, bh, seed, l.hover and 2.2 or 0) end),
                    animate = { shape = Pen.ease(170) } },
                Pen.label(pal, o.text, b.w / 2, b.h / 2, size, { align = "center", width = b.w, role = o.danger and "pen" or "body" }),
            },
        } }
    else
        local role = o.danger and "verm" or "pen"
        local g = geometry("ctl-" .. o.id .. "-text")
        -- The underline: one level `L` (tapered and trimmed at once: Pen's note), sized
        -- from the word's laid-out width once known.
        local under = g:map(function(r)
            local tw = (r.width and r.width > 8) and r.width or (b.w - 24)
            local x0 = b.w / 2 - tw / 2 - 3
            return Pen.rule(x0, x0 + tw + 7, b.h / 2 + 13)
        end)
        kids = { rect {
            width = b.w, height = b.h, origin = { x = 0.5, y = 0.5 },
            scale = look:map(function(l) return l.press and 0.94 or 1 end), animate = { scale = Pen.ease(110) },
            children = {
                Pen.label(pal, o.text, b.w / 2, b.h / 2, size, { italic = true, align = "center", width = b.w, geometry = g, role = role,
                    opacity = look:map(function(l) return l.hover and 1 or 0.86 end), animate = { opacity = Pen.ease(110) } }),
                Pen.stroke(pal, b.w, b.h, under, { role = role, stroke_width = 2, taper_start = 3, taper_end = 18,
                    trim_end = look:map(function(l) return l.hover and 1 or 0 end),
                    animate = look:map(function(l)
                        return { trim_end = l.hover and Pen.ease(190, "in_out_sine") or Pen.ease(130, "in_quad") }
                    end) }),
            },
        } }
    end
    local hits = { hit(o, b, sig, o.name or o.text, {
        on_click = function(_, button)
            sig.press:set(false)
            if button == "left" and o.on_click then o.on_click() end
        end,
        -- A click sends the surface's armed secure field (guide/input.md), as a prompt's Join does.
        submits_secure = o.submits_secure or nil,
    }) }
    return face(b, kids), hits
end

-- ---------------------------------------------------------------------------------------------
-- List rows: each row a name (and an optional detail at the right), hairline pen rules between
-- them, and the selection a paper drop in the left margin. Moving, the drop sinks, runs down the
-- margin as a thin streak and drips out at the new row, settling a little past round. Under the
-- pointer an empty ring marks the row; pressed, it half fills. Rows are fixed slots, so no `list`
-- keys are involved: slot i shows item i when there is one.
--
-- C.rows { id, pal, items = <signal or table of { text, detail?, dim? }>, selected = <index signal>,
--          on_select = fn(i, item), rules = true, ... }
-- Optional: max (slots; default #items of a table, else 6), row_h (46), size (20), trailing
-- (fn(i, item_signal, pal, w, row_h) -> nodes drawn in the row's space, at its right, such as a
-- strength glyph; leaves 46 px for them), leading (fn(i, item_signal, pal, row_h) -> nodes drawn
-- before the name, such as an icon; `lead_w` px, default 34, are kept for them), detail_max (the
-- detail's widest, default 140), keys (false: the rows take the pointer only, with no name, focus
-- or keys, so a field elsewhere on the surface keeps Tab and the arrows), on_wheel (each row's
-- wheel handler, fn(rect, steps, row)), on_alt (fn(i, item, button): a right or middle click on a
-- row), window (a C.window over a longer list: `items` is then its
-- `items`, the wheel scrolls it, and Up or Down past the first or last row scrolls it a row),
-- move_selects (false: Up and Down move only the focus, and Return, Space or a click picks; for a
-- menu, where picking a row acts). Default box 360 wide, max * row_h tall. Up and Down on a focused row move the selection and the
-- focus.
--
-- The name and the detail share one row: the detail takes its own width up to detail_max, the name
-- the rest, and each elides at its end rather than running into the other or out of its box.
function C.rows(o)
    local pal = o.pal
    local items = computed({ o.items }, function(t) return t or {} end)
    local max = o.max or (type(o.items) == "table" and #o.items) or 6
    local RH = o.row_h or 46
    local b = box_of(o, 360, max * RH)
    local id = o.id
    local MX, NAME_X = 12, 36
    local LEAD = o.leading and (o.lead_w or 34) or 0
    local right = b.w - (o.trailing and 46 or 0)
    local keys = o.keys ~= false
    local function row_y(i) return (i - 0.5) * RH end
    local count = items:map(function(t) return #t end)
    local sel = computed({ o.selected, count }, function(s, n) s = tonumber(s) or 0; return (s >= 1 and s <= n) and s or 0 end)
    local press = state("ctl_" .. safe(id) .. "_press", 0)
    local hovers, focus, targets = {}, {}, {}
    for i = 1, max do
        hovers[i] = hover("ctl-" .. id .. "-" .. i)
        focus[i] = focus_visible("ctl-" .. id .. "-" .. i)
        targets[i] = focus_target("ctl-" .. id .. "-" .. i)
    end
    local deps = { press, o.force or "" }
    for i = 1, max do deps[#deps + 1] = hovers[i]; deps[#deps + 1] = focus[i] end
    -- The row under the pointer (or focused): { row, look = "hover"|"press" }, row 0 for none.
    local hot = computed(deps, function(p, fo, ...)
        if type(fo) == "table" and fo.row then return { row = fo.row, look = fo.look or "hover" } end
        if p > 0 then return { row = p, look = "press" } end
        local hs = { ... }
        for i = 1, max do
            if hs[2 * i - 1] or hs[2 * i] then return { row = i, look = "hover" } end
        end
        return { row = 0, look = "" }
    end)

    local kids = {}
    -- Rules between the rows that exist: one level tapered `L` each.
    local rules_on = computed({ o.rules == nil and true or o.rules }, function(r) return r ~= false end)
    for i = 1, max - 1 do
        kids[#kids + 1] = Pen.stroke(pal, b.w, b.h, Pen.rule(MX + 12, b.w, i * RH), {
            stroke_width = 1.15, taper_start = 24, taper_end = 40,
            opacity = computed({ rules_on, count }, function(on, n) return (on and i < n) and 0.2 or 0 end) })
    end
    -- The hover ring in the margin, its disc half full while pressed.
    local hint = computed({ hot, sel }, function(h, s) return { y = row_y(math.max(1, h.row)), on = h.row > 0 and h.row ~= s, press = h.look == "press" } end)
    kids[#kids + 1] = rect {
        width = 20, height = 20, translate = hint:map(function(t) return { x = MX - 10, y = t.y - 10 } end),
        opacity = hint:map(function(t) return t.on and 1 or 0 end), animate = { opacity = Pen.ease(TOUCH) },
        children = {
            Pen.stroke(pal, 20, 20, { { op = "A", points = { 10, 10, 4.6, -100, 360 } } }, { stroke_width = 1.3, opacity = 0.75 }),
            rect { width = 9, height = 9, radius = 4.5, background = Pen.role(pal, "pen"), translate = { x = 5.5, y = 5.5 },
                origin = { x = 0.5, y = 0.5 }, scale = hint:map(function(t) return t.press and 0.62 or 0 end),
                animate = { scale = Pen.ease(140, "out_back") } },
        },
    }
    -- The selection drop.
    local D = 10
    local moves = Pen.runs(sel)
    kids[#kids + 1] = rect {
        width = D, height = D, origin = { x = 0.5, y = 0.5 },
        translate = sel:map(function(i) return { x = MX - D / 2, y = row_y(math.max(1, i)) - D / 2 } end),
        opacity = sel:map(function(i) return i > 0 and 1 or 0 end),
        animate = { translate = Pen.ease(300, "in_out_cubic", 90), opacity = Pen.ease(TOUCH) },
        children = { rect {
            width = D, height = D, radius = D / 2, background = Pen.role(pal, "pen"), origin = { x = 0.5, y = 0.5 }, scale = { x = 1, y = 1 },
            animate = computed({ moves, Pal.reduced_motion }, function(n, calm)
                if n == 0 or calm then return {} end
                return { scale = Pen.keys({ { x = 1, y = 1 }, { value = { x = 0.55, y = 0.6 }, duration = 90, easing = "in_quad" },
                    { value = { x = 0.42, y = 2.4 }, duration = 150, easing = "out_quad" },
                    { value = { x = 0.6, y = 1.6 }, duration = 120 },
                    { value = { x = 1.18, y = 0.86 }, duration = 110, easing = "out_quad" },
                    { value = { x = 1, y = 1 }, duration = 110, easing = "in_out_sine" } }, 100, "in_out_sine", { run = n }) }
            end),
        } },
    }
    -- The rows' lettering.
    local hits = {}
    local at = o.at or { x = 0, y = 0 }
    for i = 1, max do
        local item = items:map(function(t) return t[i] end)
        local look = computed({ item, sel, hot }, function(it, s, h)
            if not it then return { op = 0, press = false } end
            local over = h.row == i
            if it.dim then return { op = 0.4, press = false } end -- greyed out (a disabled menu entry)
            return { op = (s == i or over) and 1 or 0.8, press = over and h.look == "press" }
        end)
        local size = o.size or 20
        local function cell(content, sz, extra)
            local t = { content = content, font = Pen.SERIF, font_size = sz, foreground = Pen.role(pal, "pen"),
                elide = "end", align_v = "center", translate = { x = 0, y = sz * Pen.OPTICAL } }
            for k, v in pairs(extra) do t[k] = v end
            return t
        end
        local row = {
            row { width = right - 4 - NAME_X - LEAD, height = RH, translate = { x = NAME_X + LEAD, y = 0 }, spacing = 12,
                hittable = false, children = {
                    rect { width = "fill", height = RH, children = { text(cell(item:map(function(it) return it and it.text or "" end),
                        size, { width = "fill" })) } },
                    rect { height = RH, max_width = o.detail_max or 140, opacity = 0.62, children = {
                        text(cell(item:map(function(it) return it and it.detail or "" end), 16,
                            { italic = true, max_width = o.detail_max or 140 })) } },
                } },
        }
        if o.leading then
            row[#row + 1] = rect { width = LEAD, height = RH, translate = { x = NAME_X - 6, y = 0 }, hittable = false,
                children = o.leading(i, item, pal, RH) }
        end
        if o.trailing then
            for _, n in ipairs(o.trailing(i, item, pal, b.w, RH)) do row[#row + 1] = n end
        end
        kids[#kids + 1] = rect {
            width = b.w, height = RH, translate = { x = 0, y = (i - 1) * RH }, origin = { x = 0.5, y = 0.5 },
            scale = look:map(function(l) return l.press and 0.97 or 1 end), opacity = look:map(function(l) return l.op end),
            animate = { scale = Pen.ease(TOUCH), opacity = Pen.ease(TOUCH) }, children = row,
        }
        local function go(j)
            local t = items:get() or {}
            local win = o.window
            if win and (j > #t or j < 1) then
                local d = j > #t and 1 or -1
                if win.can(d) then
                    win.scroll(d)
                    t = items:get() or {}
                    j = d > 0 and #t or 1
                end
            end
            if j >= 1 and j <= #t then
                if o.move_selects ~= false then o.on_select(j, t[j]) end
                targets[j]:request()
            end
            return true
        end
        local n = {
            width = b.w, height = RH, translate = { x = at.x + b.x, y = at.y + b.y + (i - 1) * RH },
            hover = hovers[i],
            visible = computed({ count, o.visible == nil and true or o.visible }, function(c, v) return v and i <= c end),
            on_press = function(_, button) if button == "left" then press:set(i) end end,
            on_hover = function(inside) if not inside and press:get() == i then press:set(0) end end,
            on_click = function(_, button)
                press:set(0)
                local t = items:get() or {}
                if button ~= "left" then
                    if o.on_alt and t[i] then o.on_alt(i, t[i], button) end
                    return
                end
                if t[i] then o.on_select(i, t[i]) end
            end,
        }
        -- `on_wheel(rect, steps, row)`: the row under the wheel comes third.
        n.on_wheel = o.on_wheel and function(r, steps) return o.on_wheel(r, steps, i) end or (o.window and o.window.wheel) or nil
        if keys then
            n.focus_visible, n.focus_ring, n.focus_target = focus[i], false, targets[i]
            n.accessible_name = item:map(function(it) return it and it.text or "" end)
            n.on_key = function(k)
                if k.name == "Down" then return go(i + 1) end
                if k.name == "Up" then return go(i - 1) end
                return false
            end
        end
        hits[#hits + 1] = rect(n)
    end
    return face(b, kids), hits
end

-- A window of `rows` rows over a longer list, for C.rows (`items = w.items, window = w`): the
-- rows show the list from `first`, the wheel and the keys move it, and the caller keeps its
-- selection as an index into the whole list (`w.slot(sel)` is its row, 0 when scrolled away).
--
-- C.window { id, items = <signal of the whole list>, rows } returns { items, first (signal, 1-based),
-- top (the named state behind it), slot(sel) (signal), scroll(d), reveal(i), can(d), wheel (an
-- on_wheel handler: up is back), range (a signal: "7–12 of 20", "" when it all fits) }. `first` is
-- clamped to the list, so a list that shrinks (a scan re-sorting) never shows a short window.
function C.window(o)
    local rows = o.rows
    local top = state("ctl_" .. safe(o.id) .. "_top", 1)
    local function clamp(t, n) return math.max(1, math.min(tonumber(t) or 1, math.max(1, n - rows + 1))) end
    local w = { top = top, rows = rows }
    w.first = computed({ o.items, top }, function(l, t) return clamp(t, #(l or {})) end)
    w.items = computed({ o.items, w.first }, function(l, t)
        l = l or {}
        local out = {}
        for i = t, math.min(#l, t + rows - 1) do out[#out + 1] = l[i] end
        return out
    end)
    local function n() return #(o.items:get() or {}) end
    function w.scroll(d) top:set(clamp(w.first:get() + d, n())) end
    function w.can(d)
        local t = w.first:get()
        if d > 0 then return t + rows - 1 < n() end
        return t > 1
    end
    function w.reveal(i)
        if not i or i < 1 then return end
        local t = w.first:get()
        if i < t then top:set(i) elseif i > t + rows - 1 then top:set(clamp(i - rows + 1, n())) end
    end
    function w.slot(sel)
        return computed({ sel, w.first }, function(s, t)
            s = tonumber(s) or 0
            local k = s - t + 1
            return (s >= 1 and k >= 1 and k <= rows) and k or 0
        end)
    end
    w.wheel = function(_, steps) w.scroll(steps > 0 and -1 or 1) end
    w.range = computed({ o.items, w.first }, function(l, t)
        local k = #(l or {})
        if k <= rows then return "" end
        return string.format("%d–%d of %d", t, t + rows - 1, k)
    end)
    return w
end

-- ---------------------------------------------------------------------------------------------
-- Password: a secure field drawing plain, quiet bullets over a faint pen rule, with no caret (a
-- secure field has none). The typed text and its length never reach Lua (Mantle's secure fields),
-- and sending wipes it, so on a wrong password the field is already empty: the dots that run are a
-- fixed row of stand-ins (`run_dots`, default 8) drawn in the mask's own glyph and pitch where the
-- mask was. Each sags, runs down the paper stretching from its top, and fades, one after another.
--
-- C.password { id, pal, secure_submit = { capability = ..., action = ... }, wrong = <signal>,
--              message = <string signal>, ... }
--   secure_submit  required, passed through (lock/authenticate for the lock screen,
--                  polkit/authenticate for the polkit prompt). Declaring a field starts that
--                  capability: a polkit field registers Mantle as the session's polkit agent
--   wrong          plays the run each time it changes to a new truthy value: a counter (the lock's
--                  `attempts`) or an edge (true after false); 0, "" and false are quiet
--   message        shown faintly under the rule (fades in after the run) while not empty, such as
--                  "Wrong password" while the capability's `error` holds; the field cannot clear
--                  it on the next keystroke, since no keystroke reaches Lua
-- Optional: placeholder (""), masked (signal, for a PAM prompt meant to be seen), on_cancel,
-- max_length, size (font size, 22), run_dots (8), name (accessible name, "Password").
-- Default box 360 x 66. The field takes the keyboard when its surface gains it, as the sole secure
-- field there; it needs no hit area. A click outside the surface's input region (paper drawn by a
-- shader claims none) lets the compositor take the keyboard away, which wipes the field: a prompt
-- that must keep a password across stray clicks puts a node with a `background` under the whole
-- panel (rigs/controls-kit/arm). A click on another named control stops typing and keeps the
-- buffer; a click on the field goes on.
function C.password(o)
    local pal, b = o.pal, box_of(o, 360, 66)
    assert(type(o.secure_submit) == "table" or type(o.secure_submit) == "userdata", "controls.password: secure_submit is required")
    local size = o.size or 22
    local fh = math.floor(size * 1.3 + 0.5)
    -- The field lays its line out centred. The placeholder's descenders reach 0.48 em below the
    -- middle (measured on "password" at 22 px), so the rule goes 0.62 em below it, about 2 px clear.
    local line_y = math.floor(fh / 2 + 0.62 * size + 0.5)
    local dot_top = (fh / 2 - 0.48 * size) / fh
    local id = o.id
    -- The mask's pitch, from a row of ten bullets laid out once in the same font.
    local g = geometry("ctl-" .. id .. "-pitch")
    local pitch = g:map(function(r) return (r.width and r.width > 10) and r.width / 10 or size * 0.36 end)
    local wrong = o.wrong or false
    local n, last = 0, nil
    local function norm(v) if v == nil or v == false or v == 0 or v == "" then return false end; return v end
    last = norm(computed({ wrong }, function(v) return v end):get())
    local runs = computed({ wrong }, function(v)
        v = norm(v)
        if v ~= last then last = v; if v then n = n + 1 end end
        return n
    end)
    local field = {
        width = b.w, height = fh, font = Pen.SERIF, font_size = size, foreground = Pen.role(pal, "pen"),
        -- The placeholder steps aside while the dots run over the emptied field.
        placeholder = computed({ pulse(runs, Pen.ms(900)), o.placeholder or "" }, function(running, ph) return running and "" or ph end),
        placeholder_color = Pen.role(pal, "pen", 0.42),
        mask_character = "•", secure_submit = o.secure_submit, accessible_name = o.name or "Password",
        max_length = o.max_length, on_cancel = o.on_cancel,
    }
    if o.masked ~= nil then field.masked = o.masked end
    local kids = {
        Pen.stroke(pal, b.w, b.h, Pen.rule(0, b.w, line_y),
            { stroke_width = 1.2, opacity = 0.3, taper_start = 30, taper_end = 50 }),
        textfield(field),
        rect { width = b.w, height = fh, opacity = 0, hittable = false, children = { text {
            content = string.rep("•", 10), font = Pen.SERIF, font_size = size, geometry = g, foreground = Pen.role(pal, "pen") } } },
    }
    local DOTS = o.run_dots or 8
    for i = 1, DOTS do
        local lag = (i - 1) * 28
        -- The slot sits at the mask's pitch; the dot inside it sags, then runs down stretching from
        -- its top.
        local dot = rect {
            width = pitch, height = fh, origin = { x = 0.5, y = dot_top }, translate = { x = 0, y = 0 }, scale = { x = 1, y = 1 }, opacity = 0,
            animate = computed({ runs, Pal.reduced_motion }, function(k, calm)
                if k == 0 then return {} end
                local e = { opacity = Pen.keys({ 1, { value = 1, duration = 140 }, { value = 0, duration = calm and 300 or 340, easing = "in_quad" } },
                    100, "linear", { run = k, delay = lag }) }
                if not calm then
                    e.translate = Pen.keys({ { x = 0, y = 0 }, { value = { x = 0, y = 2 }, duration = 60 },
                        { value = { x = 0, y = 17 }, duration = 420, easing = "in_quad" } }, 100, "linear", { run = k, delay = lag })
                    e.scale = Pen.keys({ { x = 1, y = 1 }, { value = { x = 0.8, y = 1.35 }, duration = 60 },
                        { value = { x = 0.5, y = 2.8 }, duration = 420, easing = "in_quad" } }, 100, "linear", { run = k, delay = lag })
                end
                return e
            end),
            children = { text { content = "•", font = Pen.SERIF, font_size = size, width = pitch, height = fh, align_v = "center",
                foreground = Pen.role(pal, "pen") } },
        }
        kids[#kids + 1] = rect { width = pitch, height = fh, hittable = false,
            translate = pitch:map(function(p) return { x = (i - 1) * p, y = 0 } end), children = { dot } }
    end
    local msg = computed({ o.message or "" }, function(m) return m or "" end)
    kids[#kids + 1] = Pen.label(pal, msg, 0, line_y + 18, 16, { italic = true, width = b.w,
        opacity = msg:map(function(m) return m ~= "" and 0.7 or 0 end),
        animate = msg:map(function(m) return { opacity = m ~= "" and Pen.ease(200, "out_quad", 460) or Pen.ease(90, "in_quad") } end) })
    return face(b, kids, { hittable = true }), {}
end

-- ---------------------------------------------------------------------------------------------
-- Busy: the nib circling. Its head writes round a ring and its tail sets off after it and catches
-- it, while the ring turns half a lap per cycle so each stroke starts somewhere new; the ring is
-- squashed a little so the turning loop wobbles like a hand's.
--
-- The nib's pointed ends are a stepped taper: three untapered strokes on one `A` arc, each trimmed a
-- little shorter and drawn a little wider, so the engine's taper never runs. A `taper_start`/
-- `taper_end` on a trimmed curve, a single `A` arc included, draws hairs across the stroke in about
-- one frame in five while the trims move (ENGINE.md, rigs/controls-kit/probe). Every motion is a
-- keyframe loop, sampled once here: no Lua runs while it turns.
--
-- C.busy { id, pal, on = <boolean signal>, label = "Scanning for networks" }
-- Default box 34 x 34 without a label, 360 x 44 with one (the nib at the right end).
local NIB = { R = 10.5, B = 34, CYCLE = 1300, HEAD = 760, TAIL = 330, STEP = 50 }
-- The layers: width, and how far in from the tail and the head (px along the ring) each starts.
local NIB_LAYERS = { { 1.1, 0, 0 }, { 1.9, 1.6, 2.8 }, { 2.6, 3.4, 6.2 } }

local function sine(x) return -(math.cos(math.pi * x) - 1) / 2 end
-- The head and tail of the stroke at t ms into a cycle, as fractions of the ring.
local function nib_at(t)
    local head = t < NIB.HEAD and sine(t / NIB.HEAD) or 1
    local tail = t < NIB.TAIL and 0 or sine((t - NIB.TAIL) / (NIB.CYCLE - NIB.TAIL))
    return tail, head
end
-- One layer's looping trims, sampled every STEP ms and joined linearly.
local function nib_keys(inset_tail, inset_head)
    local len = 2 * math.pi * NIB.R
    local a, b = inset_tail / len, inset_head / len
    local ts, te = {}, {}
    local t = 0
    while true do
        local tail, head = nib_at(t)
        local s, e = math.min(1, tail + a), math.max(0, head - b)
        -- Too short for this layer: nothing, collapsed where it is, so the linear step to or from
        -- the next sample stays on this part of the ring.
        if e <= s then s = math.max(0, math.min(1, (s + e) / 2)); e = s end
        local d = #ts == 0 and nil or NIB.STEP
        ts[#ts + 1] = d and { value = s, duration = d } or s
        te[#te + 1] = d and { value = e, duration = d } or e
        if t >= NIB.CYCLE then break end
        t = math.min(NIB.CYCLE, t + NIB.STEP)
    end
    return Pen.keys(ts, NIB.STEP, "linear", { loops = "infinite" }), Pen.keys(te, NIB.STEP, "linear", { loops = "infinite" })
end

function C.busy(o)
    local pal = o.pal
    local b = box_of(o, o.label and 360 or 34, o.label and 44 or 34)
    local B = NIB.B
    local on = computed({ o.on }, function(v) return v == true end)
    local arc = { { op = "A", points = { B / 2, B / 2, NIB.R, -90, 360 } } }
    local layers = {}
    for i, l in ipairs(NIB_LAYERS) do
        local ks, ke = nib_keys(l[2], l[3])
        layers[i] = Pen.stroke(pal, B, B, arc, { stroke_width = l[1], trim_start = 0, trim_end = 0,
            animate = on:map(function(v) if not v then return {} end; return { trim_start = ks, trim_end = ke } end) })
    end
    local kids = {
        rect {
            width = B, height = B, translate = { x = b.w - B, y = b.h / 2 - B / 2 }, origin = { x = 0.5, y = 0.5 }, rotate = 0,
            opacity = on:map(function(v) return v and 1 or 0 end),
            animate = on:map(function(v)
                local e = { opacity = Pen.ease(160) }
                if v then e.rotate = Pen.keys({ 0, 360 }, NIB.CYCLE * 2, "linear", { loops = "infinite" }) end
                return e
            end),
            children = { rect { width = B, height = B, scale = { x = 1.06, y = 0.95 }, origin = { x = 0.5, y = 0.5 }, children = layers } },
        },
    }
    if o.label then
        kids[#kids + 1] = Pen.label(pal, o.label, 0, b.h / 2, o.size or 20, { width = b.w - B - 12, opacity = 0.9 })
    end
    return face(b, kids, { accessible_name = o.name or o.label or "Busy" }), {}
end

-- ---------------------------------------------------------------------------------------------
-- Glyph buttons: a drawing instead of a word (the media card's previous, play and next). kind
-- "text" (the default): the drawing in the pen, a little larger under the pointer, giving when
-- pressed. kind "key": the drawing in the ink's body on a round paper blot, the key action's blot.
--
-- C.glyph { id, pal, draw = fn(colour_signal, w, h) -> nodes, name = "Play", on_click = fn(), ... }
-- `draw` gets the colour to paint in (a signal of the pen, the body on a blot, or the vermilion
-- with `danger`) and the box's size, and returns nodes in the box's space: fills or untapered
-- strokes only (Pen's note). Default box 44 x 44.
function C.glyph(o)
    local pal = o.pal
    local key = o.kind == "key"
    local b = box_of(o, 44, 44)
    local look, sig = pointer(o.id, o.force)
    local seed = Pen.seed(o.id)
    local role = key and "body" or (o.danger and "verm" or "pen")
    local inner = rect { width = b.w, height = b.h, hittable = false, children = o.draw(Pen.role(pal, role), b.w, b.h),
        opacity = key and 1 or look:map(function(l) return l.hover and 1 or 0.86 end), animate = { opacity = Pen.ease(TOUCH) } }
    local kids
    if key then
        local s = math.min(b.w, b.h)
        kids = { rect {
            width = b.w, height = b.h, origin = { x = 0.5, y = 0.5 },
            scale = look:map(function(l) return l.press and 0.92 or 1 end), animate = { scale = Pen.ease(110) },
            children = {
                rect { width = s, height = s, translate = { x = (b.w - s) / 2, y = (b.h - s) / 2 },
                    background = Pen.role(pal, o.danger and "verm" or "pen"),
                    shape = look:map(function(l) return blot_shape(s, s, seed, l.hover and 2.2 or 0) end),
                    animate = { shape = Pen.ease(170) } },
                inner,
            },
        } }
    else
        kids = { rect {
            width = b.w, height = b.h, origin = { x = 0.5, y = 0.5 },
            scale = look:map(function(l) return l.press and 0.9 or (l.hover and 1.08 or 1) end),
            animate = { scale = Pen.ease(140, "out_back") },
            children = { inner },
        } }
    end
    local hits = { hit(o, b, sig, o.name or o.id, {
        on_click = function(_, button)
            sig.press:set(false)
            if button == "left" and o.on_click then o.on_click() end
        end,
    }) }
    return face(b, kids), hits
end

return C
