-- Ink: a desktop shell drawn as one ink on paper.
--
-- Surfaces: a paper panel on the background layer; one stage overlay (all anchors, zone "ignore",
-- click-through except its hit areas) holding the ink pass and the lettering; four empty edge
-- panels whose exclusive zones step in time with the ink's moves.
--
-- The ink is ordinary rects placed by hand (lib/geom.lua) inside a group blurred by `effect.blur`,
-- inside a parent whose `effect.shader` thresholds it, darkens the rim, lifts the body and adds a
-- halo and screen-fixed grain (shaders/ink.frag). Colour rides in the fills. Saving `settings.lua`
-- with a new `edge` compiles a move (lib/moves.lua) into keyframes.
local G, Mv = require("lib.geom"), require("lib.moves")
local F = require("feeds")
local Lt = require("letters")
local P = require("popups")
local PAPER, RIM = "#f3eee3", "#121118"
local BLUR = 8
local INK_PARAMS = {
    thr = 0.5,
    lift = { 20 / 255, 20 / 255, 24 / 255 },
    body = { 0.62, 0.96 },
    halo = { 0.25, 0.22, 0.2, 0.07 },
    grain = 0.05,
}

-- ponytail: one global for what must outlive an in-place reload: the edge on screen and the move
-- that put it there. A respawn starts fresh.
INK = INK or {}
local I = INK

-- Settings: `return function(_ENV) edge = "left" ... end`, run against the defaults.
local S = { edge = "top", ink = RIM }
-- A file that fails to load or run leaves the defaults; `mantle call world` reports why.
local ok, apply = pcall(require, "settings")
local load_err = (not ok) and tostring(apply) or nil
if ok and type(apply) == "function" then
    local ran, err = pcall(apply, S)
    if not ran then load_err = tostring(err) end
end
if S.edge ~= "top" and S.edge ~= "left" and S.edge ~= "bottom" then S.edge = "top" end
if type(S.ink) ~= "string" or not S.ink:match("^#%x%x%x%x%x%x$") then S.ink = RIM end

-- The frame the ink lives in: the first screen, or 1920x1200 while none is known.
local screen = mantle.screens:get()[1]
local W, H = screen and screen.width or 1920, screen and screen.height or 1200

-- The popup open now ("" for none): `cal`. One at a time; `mantle toggle pop cal` works.
local pop = state("pop", "")
local press = state("press", "") -- the control the pointer is pressed on
local note = state("note", "") -- the notification showing, by key in feeds.NOTES ("" for none)

-- The move, if the settings' edge differs from what is on screen. The first evaluation finds
-- nothing there ("none"), so the ink drops in.
local now = mantle.clock:now()
if I.edge == nil then I.edge, I.gen, I.seen = "none", 0, {} end
if S.edge ~= I.edge then
    I.gen = I.gen + 1
    local def = Mv.move(I.edge, S.edge)
    local ctx = { W = W, H = H, n = F.ws_n:get(), a = F.ws_active:get() }
    I.move = { from = I.edge, to = S.edge, gen = I.gen, t0 = now, def = def, keys = Mv.compile(def, ctx, I.gen) }
    I.edge = S.edge
    I.seen = {}
    timer(1, function() pop:set(""); note:set("") end)
end
local MV = I.move
local function playing() return MV ~= nil and (mantle.clock:now() - MV.t0) < MV.def.T end
local elapsed = MV and (now - MV.t0) or math.huge

-- When the move ends, every blob drops its keyframes for plain eased entries.
local tick = state("ink_tick", 0)
if playing() then timer((MV.def.T - elapsed) * 1000 + 40, function() tick:set(tick:get() + 1) end) end

-- Exclusive zones, stepped at the move's marks; at rest, the edge's own. A move's first mark is
-- "mid" (the old edge's reserve goes first) or "hold" (the new edge's reserve comes first, then
-- the old one goes).
local EDGES4 = { "top", "left", "bottom", "right" }
local Z = {}
for _, e in ipairs(EDGES4) do Z[e] = state("zone_" .. e, 24) end
local function zones_of(edge) return G.zones(edge ~= "none" and edge or nil) end
local function set_zones(z) for e, v in pairs(z) do Z[e]:set(v) end end
do
    local current = zones_of(I.edge)
    if playing() then
        local from, to = zones_of(MV.from), zones_of(MV.to)
        local mid, hold = {}, {}
        for e, v in pairs(from) do mid[e], hold[e] = v, v end
        if MV.from ~= "none" then mid[MV.from] = to[MV.from] end
        if MV.to ~= "none" then hold[MV.to] = to[MV.to] end
        current = from
        for _, step in ipairs(MV.def.zones) do
            local z = step[2] == "mid" and mid or step[2] == "hold" and hold or to
            if step[1] <= elapsed then current = z else timer((step[1] - elapsed) * 1000, function() set_zones(z) end) end
        end
    end
    timer(1, function() set_zones(current) end)
end

-- The blobs.
local ctx_now = { W = W, H = H, n = F.ws_n:get(), a = F.ws_active:get() }
local REST = Mv.rest(I.edge, ctx_now)
local COLOUR = { duration = 1400, easing = "in_out_sine" }
local EASED = { duration = 500, easing = "in_out_cubic" }

local function entries(id, extra)
    return tick:map(function()
        local e = {}
        if playing() and MV.keys[id] then
            for k, v in pairs(MV.keys[id]) do e[k] = v end
        elseif id ~= "tail" then
            e.translate, e.width, e.height = EASED, EASED, EASED
        end
        if id == "tail" then e.stroke = COLOUR else e.background = COLOUR end
        if extra then extra(e) end
        return e
    end)
end

-- A workspace drop swells a little under the pointer and shrinks while pressed.
local TOUCH = { duration = 140, easing = "out_quad" }
local function touch(id)
    local i = id:match("^b(%d+)$")
    if not i then return nil end
    return computed({ hover("hit-ws" .. i), press }, function(h, pr)
        return pr == "ws" .. i and 0.88 or (h and 1.14 or 1)
    end)
end

-- The breath: when a save changes the ink, the swells fill out and settle while the colour turns.
if I.ink and I.ink ~= S.ink then I.breath, I.breath_t = (I.breath or 0) + 1, now end
I.ink = S.ink
local breathing = I.breath_t ~= nil and (now - I.breath_t) < 2.5
-- They swell across the stroke; along it only the inner two grow, a little, so the stroke's ends
-- never bulge past where they were.
local function breathe(e, p, id)
    if not (breathing and p.scale) or (playing() and MV.keys) then return end
    local s0 = p.scale
    local along = (id == "sw2" or id == "sw3") and 1.06 or 1
    local across = 1.32
    local fx, fy = along, across
    if I.edge == "left" then fx, fy = across, along end
    e.scale = { keyframes = { "current", { value = { x = s0.x * fx, y = s0.y * fy }, duration = 700, easing = "in_out_sine" },
        { value = s0, duration = 760, easing = "in_out_sine" } }, duration = 700, run = I.breath }
end

local function blob(id)
    local shape = REST[id]
    local p = Mv.props(shape)
    local sc = touch(id)
    return rect {
        id = "ink-" .. id,
        width = p.width, height = p.height, translate = p.translate,
        scale = sc or p.scale, origin = { x = 0.5, y = 0.5 },
        radius = 8192, background = S.ink,
        animate = entries(id, function(e)
            if sc then e.scale = TOUCH end
            if id:match("^sw") and not e.scale then breathe(e, p, id) end
        end),
    }
end

-- The active drop and its neck slide when the workspace changes. The drop sinks into the stroke,
-- runs along it as a swell and drips out at the new workspace while its neck folds into the stroke
-- and grows back: dragged past the other necks, it trapped paper between them.
local SLIDE = { duration = 900, easing = "in_out_cubic" }
local SINK, HOLD, DRIP = 220, 460, 300
local function active(id)
    local p = Mv.props(REST[id])
    local tr = F.ws_active:map(function(a)
        local o = Mv.props(Mv.rest(I.edge, { W = W, H = H, n = F.ws_n:get(), a = a })[id])
        return o.translate
    end)
    return rect {
        id = "ink-" .. id,
        width = p.width, height = p.height, translate = tr,
        radius = 8192, background = S.ink,
        animate = tick:map(function()
            local e = {}
            if playing() and MV.keys[id] then
                for k, v in pairs(MV.keys[id]) do e[k] = v end
            else
                e.translate, e.width, e.height = SLIDE, EASED, EASED
            end
            e.background = COLOUR
            return e
        end),
    }
end

local ids = { "H", "V" }
for k = 1, 4 do ids[#ids + 1] = "sw" .. k end
for k = 1, 2 do ids[#ids + 1] = "hd" .. k end
local blobs = {}
for i = 0, ctx_now.n - 1 do blobs[#blobs + 1] = blob("n" .. i) end
for i = 0, ctx_now.n - 1 do blobs[#blobs + 1] = blob("b" .. i) end
do
    local e = I.edge ~= "none" and I.edge or "top"
    local lx, ly = G.lift(e, W, H)
    local fx, fy = G.foot(e, 0, 0, W, H)
    local fold = (e == "left") and { x = 0.02, y = 1 } or { x = 1, y = 0.02 }
    local ONE, ZERO = { x = 1, y = 1 }, { x = 0, y = 0 }
    -- The workspace a slide is heading to, or false: no slide while a move owns the drop.
    local prev = F.ws_active:get()
    local go = F.ws_active:map(function(a)
        local s = (a ~= prev) and not playing()
        prev = a
        return s and a or false
    end)
    blobs[#blobs + 1] = rect {
        id = "ink-fold", width = W, height = H, origin = { x = fx / W, y = fy / H }, scale = ONE,
        animate = go:map(function(a)
            if not a then return {} end
            return { scale = { keyframes = { ONE, { value = fold, duration = SINK, easing = "in_quad" }, { value = fold, duration = HOLD },
                { value = ONE, duration = DRIP, easing = "out_quad" } }, duration = SINK, run = a } }
        end),
        children = { active("actn") },
    }
    blobs[#blobs + 1] = rect {
        id = "ink-lift", translate = ZERO,
        animate = go:map(function(a)
            if not a then return {} end
            local up = { x = lx, y = ly }
            return { translate = { keyframes = { ZERO, { value = up, duration = SINK, easing = "in_quad" }, { value = up, duration = HOLD },
                { value = ZERO, duration = DRIP, easing = "out_back" } }, duration = SINK, run = a } }
        end),
        children = { active("act") },
    }
end
for _, id in ipairs(ids) do blobs[#blobs + 1] = blob(id) end
do
    local p = Mv.props(REST.tail)
    blobs[#blobs + 1] = path {
        id = "ink-tail", width = W, height = H, commands = p.commands, stroke = S.ink,
        stroke_width = p.stroke_width, taper_end = p.taper_end, stroke_cap = "round",
        animate = entries("tail"),
    }
end

-- Popups bloom from the stroke at rest; a move closes them first.
local REST_EDGE = I.edge ~= "none" and I.edge or "top"
local LA = G.letters(REST_EDGE, W, H)
local cal = {
    open = pop:map(function(p) return p == "cal" end), today = F.date, press = press,
    offset = state("cal_offset", 0), from_off = state("cal_from_off", 0), sel = state("cal_sel", 1),
    sel_off = state("cal_sel_off", 0), sel_from = state("cal_sel_from", 1), sel_from_off = state("cal_sel_from_off", 0),
    nav = state("cal_nav", 0), dir = state("cal_dir", 1),
}
pop:on_change(function(cur)
    if cur == "cal" then
        local today = tonumber(F.date:get():match("(%d+)$")) or 1
        cal.offset:set(0)
        cal.from_off:set(0)
        cal.nav:set(0)
        cal.sel:set(today)
        cal.sel_off:set(0)
        cal.sel_from:set(today)
        cal.sel_from_off:set(0)
    end
end)
local AN = G.anchors(REST_EDGE, W, H)
local CAL = G.card(REST_EDGE, AN.cal[1], AN.cal[2], P.CAL_W, P.CAL_H, W, H)
for _, node in ipairs(P.bloom("cal", CAL, cal.open, S.ink, I.seen)) do blobs[#blobs + 1] = node end
local cal_letters, cal_hits, cal_key = P.calendar(CAL, cal)

-- The launcher: from its search glyph on the stroke, or `mantle toggle pop launch` from a keybind.
local lc = {
    open = pop:map(function(p) return p == "launch" end), entries = F.apps, press = press,
    query = state("launch_query", ""), sel = state("launch_sel", 1),
    launch = function(e) F.launch(e); pop:set("") end,
}
local LAUNCH = G.card(REST_EDGE, AN.launch[1], AN.launch[2], P.LAUNCH_W, P.LAUNCH_H, W, H)
for _, node in ipairs(P.bloom("launch", LAUNCH, lc.open, S.ink, I.seen)) do blobs[#blobs + 1] = node end
local launch_letters, launch_hits, launch_key, launch_reset = P.launcher(LAUNCH, lc)
pop:on_change(function(cur) if cur == "launch" then launch_reset() end end)

-- Quick settings, from the status glyphs.
local qs = {
    open = pop:map(function(p) return p == "qs" end), volume = F.volume, net = F.net, net_name = F.net_name, battery = F.battery,
    set_volume = F.set_volume, quiet = state("quiet", false), press = press, ink = S.ink,
}
local QS = G.card(REST_EDGE, AN.qs[1], AN.qs[2], P.QS_W, P.QS_H, W, H, 0.8)
for _, node in ipairs(P.bloom("qs", QS, qs.open, S.ink, I.seen)) do blobs[#blobs + 1] = node end
local qs_letters, qs_hits, qs_key = P.qs(QS, qs)

-- The notification keeps its last text while it dries back.
local shown_note = { title = "", line = "" }
local note_text = note:map(function(k)
    if F.NOTES[k] then shown_note = F.NOTES[k] end
    return shown_note
end)
local nt = {
    open = note:map(function(k) return k ~= "" end), press = press, hover = hover("hit-note"),
    title = note_text:map(function(n) return n.title end), line = note_text:map(function(n) return n.line end),
    dismiss = function() note:set("") end,
}
note:on_change(function(cur)
    if cur ~= "" then timer(6000, function() if note:get() == cur then note:set("") end end) end
end)
-- A new notification drips out; its text is kept under its key so it stays while it dries.
F.live_note:on_change(function(n)
    if n and not F.NOTES[n.key] and not qs.quiet:get() then
        F.NOTES[n.key] = { title = n.title, line = n.line }
        note:set(n.key)
    end
end)
-- Quiet hours dry the notification on screen and hold back new ones.
qs.quiet:on_change(function(q) if q then note:set("") end end)
local NOTE = G.card(REST_EDGE, AN.note[1], AN.note[2], P.NOTE_W, P.NOTE_H, W, H, 0.55)
NOTE.drip = true
for _, node in ipairs(P.bloom("note", NOTE, nt.open, S.ink, I.seen)) do blobs[#blobs + 1] = node end
local note_letters, note_hit = P.note(NOTE, nt)

local ink = rect {
    id = "ink",
    width = W, height = H, hittable = false,
    effect = { shader = { source = mantle.config_dir .. "/shaders/ink.frag", params = INK_PARAMS } },
    children = { rect { id = "goo", width = W, height = H, effect = { blur = BLUR }, children = blobs } },
}

-- Lettering, after the ink.
local hv = { clock = hover("hit-clock"), glyphs = hover("hit-glyphs"), search = hover("hit-search") }
local fx = {
    clock_hover = hv.clock, clock_pressed = press:map(function(p) return p == "clock" end),
    search_hover = hv.search, search_pressed = press:map(function(p) return p == "search" end),
    glyphs_hover = hv.glyphs, glyphs_pressed = press:map(function(p) return p == "glyphs" end),
}
local letters = {}
for _, e in ipairs({ "top", "left", "bottom" }) do
    local shown = (I.edge == e)
    local delay = (shown and playing()) and math.max(0, (MV.def.letters_in - elapsed) * 1000) or 0
    letters[#letters + 1] = Lt.group(e, F, W, H, shown, math.floor(delay), fx)
end
letters[#letters + 1] = P.letters(cal.open, cal_letters)
letters[#letters + 1] = P.letters(lc.open, launch_letters)
letters[#letters + 1] = P.letters(qs.open, qs_letters)
letters[#letters + 1] = P.letters(nt.open, note_letters, P.NOTE_IN)

-- Hit areas, at the numbers the ink is drawn at (lib/geom.lua). Transparent; the ink and the
-- lettering claim nothing.
local function toggle(name) pop:set(pop:get() == name and "" or name) end
local function hit(r, name, h, click, wheel)
    return rect {
        width = r.w, height = r.h, translate = { x = r.x, y = r.y }, hover = h,
        on_press = function() press:set(name) end,
        on_hover = function(inside) if not inside and press:get() == name then press:set("") end end,
        on_click = function() press:set(""); click() end,
        on_wheel = wheel,
    }
end
local function ws_wheel(_, steps)
    local a = F.ws_active:get() + (steps > 0 and -1 or 1)
    if a >= 0 and a < F.ws_n:get() then F.focus_ws(a) end
end
local HT = G.hits(REST_EDGE, ctx_now.n, W, H)
-- Outside a popup, a click closes it and the wheel does nothing. Every hit area is a direct
-- sibling of this catcher (a wrapper swallowed its clicks before mantle f023de53, #189).
local catcher = rect { width = "fill", height = "fill", visible = pop:map(function(p) return p ~= "" end),
    on_click = function() pop:set(""); note:set("") end, on_wheel = function() end }
local hits = {}
if I.edge ~= "none" then
    hits[#hits + 1] = hit(HT.clock, "clock", hv.clock, function() toggle("cal") end)
    hits[#hits + 1] = hit(HT.glyphs, "glyphs", hv.glyphs, function() toggle("qs") end)
    hits[#hits + 1] = hit(HT.search, "search", hv.search, function() toggle("launch") end)
    for i = 0, ctx_now.n - 1 do
        hits[#hits + 1] = hit(HT.drops[i], "ws" .. i, hover("hit-ws" .. i), function() F.focus_ws(i) end, ws_wheel)
    end
end
for _, h in ipairs(cal_hits) do hits[#hits + 1] = h end
hits[#hits + 1] = note_hit
for _, h in ipairs(launch_hits) do hits[#hits + 1] = h end
for _, h in ipairs(qs_hits) do hits[#hits + 1] = h end

-- For tests and scripts (`mantle call world`): the settings this evaluation applied, the edge on
-- screen, and why the settings or the config failed to load, if they did.
action("world", function()
    local r = mantle.rescue:get()
    return { edge = S.edge, ink = S.ink, on_screen = I.edge, error = load_err,
        rescue = (r and r.is_rescue) and (r.error_log or "rescue") or nil }
end)

-- The stage sits on the top layer: niri draws a fullscreen window over it (rigs/layer), so the ink
-- steps aside for a fullscreen video by itself; niri reports no fullscreen state to ask about.
local stage = panel {
    id = "stage",
    layer = "top",
    anchor = { top = true, bottom = true, left = true, right = true },
    exclusive_zone = "ignore",
    keyboard_interactivity = pop:map(function(p) return p ~= "" and "exclusive" or "none" end),
    on_escape = function() pop:set(""); note:set("") end,
    on_key = function(k)
        if pop:get() == "cal" then return cal_key(k) end
        if pop:get() == "launch" then return launch_key(k) end
        if pop:get() == "qs" then return qs_key(k) end
        return false
    end,
    child = rect {
        width = "fill", height = "fill",
        children = (function()
            local kids = { catcher, ink, rect { width = W, height = H, hittable = false, children = letters } }
            for _, h in ipairs(hits) do kids[#kids + 1] = h end
            return kids
        end)(),
    },
}

local paper = panel {
    id = "paper",
    layer = "background",
    anchor = { top = true, bottom = true, left = true, right = true },
    exclusive_zone = "ignore",
    child = shader {
        width = W, height = H,
        source = mantle.config_dir .. "/shaders/paper.frag",
        params = { paper = { 0xf3 / 255, 0xee / 255, 0xe3 / 255 }, grain = 0.075, fibre = 0.05, vignette = 0.09 },
    },
}

local function edge_panel(name, anchor)
    local across = (name == "top" or name == "bottom")
    return panel {
        id = "edge-" .. name,
        layer = "top",
        anchor = anchor,
        width = (not across) and 1 or nil,
        height = across and 1 or nil,
        exclusive_zone = Z[name]:map(function(px) return px > 0 and px or false end),
        child = rect { width = "fill", height = "fill" },
    }
end

return {
    paper,
    stage,
    edge_panel("top", { top = true, left = true, right = true }),
    edge_panel("left", { left = true, top = true, bottom = true }),
    edge_panel("bottom", { bottom = true, left = true, right = true }),
    edge_panel("right", { right = true, top = true, bottom = true }),
}
