-- Ink: a desktop shell drawn as one ink on paper.
--
-- Surfaces: a paper panel on the background layer; one stage overlay (all anchors, zone "ignore",
-- click-through except its hit areas) holding the ink pass and the lettering; four empty edge
-- panels whose exclusive zones step in time with the ink's moves.
--
-- The ink is ordinary rects placed by hand (lib/geom.lua) inside a group blurred by `effect.blur`,
-- inside a parent whose `effect.shader` thresholds it, darkens the rim, lifts the body and adds a
-- halo and screen-fixed grain (shaders/ink.frag). Colour rides in the fills. Saving `settings.lua`
-- with a new `edge` compiles a move (lib/moves.lua) into keyframes. The workspaces are beads in the
-- stroke (drops.lua, ws.lua): those with windows, the active and urgent ones at rest, and a ⊕; the
-- pointer unfolds them all, and a bead's drop holds its windows' apps.
-- Reduced motion: only fades play (calm.lua wraps the node constructors, so it comes first).
require("calm")
local G, Mv = require("lib.geom"), require("lib.moves")
local Pal = require("lib.palette")
local Gl = require("lib.glyphs")
local F = require("feeds")
local WS = require("ws")
local D = require("drops")
local Lt = require("letters")
local P = require("popups")
local Sc = require("screen")
local Paper = require("paper")
local Cards = require("cards.settings")
local NT = require("notes")
local OSD = require("osd")
local Launcher = require("launcher")
local Strip = require("strip")
local Tray = require("tray")
local Tips = require("tips")
local Session = require("session")
local Marks = require("marks")
local Capture = require("capture")
local Refit = require("refit")
local BLUR = 8

-- ponytail: one global for what must outlive an in-place reload: the edge on screen and the move
-- that put it there. A respawn starts fresh.
INK = INK or {}
local I = INK

-- Settings: `return function(_ENV) edge = "left" ... end`, run against the defaults.
local S = { edge = "top", ink = Pal.DAY.fill, gaps = 11 }
-- A file that fails to load or run leaves the defaults; `mantle call world` reports why.
local ok, apply = pcall(require, "settings")
local load_err = (not ok) and tostring(apply) or nil
if ok and type(apply) == "function" then
    local ran, err = pcall(apply, S)
    if not ran then load_err = tostring(err) end
end
-- Then the owner's own settings, kept out of the repo: `shell/user` is a symlink (gitignored) to
-- `~/.config/ink`, so `user/settings.lua` there is required, watched and reloaded like any module,
-- and personal values (the wallpaper's path) never reach a commit. Absent, nothing happens. A bed
-- with INK_USER_DIR reads `shell/bed` instead (userdir.lua).
local UD = require("userdir")
load_err = UD.apply(S) or load_err
if S.edge ~= "top" and S.edge ~= "left" and S.edge ~= "bottom" then S.edge = "top" end
if type(S.ink) ~= "string" or not S.ink:match("^#%x%x%x%x%x%x$") then S.ink = Pal.DAY.fill end
if type(S.gaps) ~= "number" or S.gaps ~= S.gaps or S.gaps < 0 or S.gaps > 64 then S.gaps = 11 end
-- The pinned apps (desktop ids): anything but a list of strings is no pins. Unused since the apps left
-- the stroke (2026-12-01, model B); the settings window still edits the list.
do
    local pins = {}
    if type(S.pinned) == "table" then
        for _, v in ipairs(S.pinned) do if type(v) == "string" and v ~= "" then pins[#pins + 1] = v end end
    end
    S.pinned = pins
end

-- Colours by role (lib/palette.lua), following the system's dark mode (`mantle set palette_force
-- '"night"'` or '"day"' overrides it, '""' follows again). The settings' ink is the fill by day
-- only. A turn fades every colour together over Pal.FADE: the fills and the lettering by their
-- animate entries, the ink pass and the paper by their shaders' `progress`.
local pal = Pal.of(S.ink)
local FILL = Pal.role(pal, "fill")

-- The frame the ink lives in: the one screen (screen.lua: the settings' `screen`, else the first),
-- or 1920x1200 while none is known. Every surface goes on it (`output = Sc.output`).
local W, H = Sc.W, Sc.H

-- The marks on the stroke (marks.lua: the tray's drawer, keyboard, privacy, updates, weather,
-- capture), laid out now (strip.lua), since the dock grows with them.
Marks.model { weather = S.weather }
Strip.model { W = W, H = H, marks = Marks.spec }

-- The popup open now ("" for none): `cal`. One at a time; `mantle toggle pop cal` works.
local pop = state("pop", "")
local press = state("press", "") -- the control the pointer is pressed on

-- The move, if the settings' edge differs from what is on screen. The first evaluation finds
-- nothing there ("none"), so the ink drops in.
local now = mantle.clock:now()
if I.edge == nil then I.edge, I.gen, I.seen = "none", 0, {} end
if S.edge ~= I.edge then
    I.gen = I.gen + 1
    local def = Mv.move(I.edge, S.edge, Pal.reduced_motion:get()) -- a cut under reduced motion
    local ctx = { W = W, H = H, n = WS.n:get(), xr = Strip.xr:get() }
    I.move = { from = I.edge, to = S.edge, gen = I.gen, t0 = now, def = def, keys = Mv.compile(def, ctx, I.gen) }
    I.edge = S.edge
    I.seen = {}
    NT.clear() -- the notification stack goes at once; its notifications stay in the history
    timer(1, function() pop:set("") end)
end
local MV = I.move
local function playing() return MV ~= nil and (mantle.clock:now() - MV.t0) < MV.def.T end
local elapsed = MV and (now - MV.t0) or math.huge
-- After a move, niri's view may keep a window where an old left zone pinned it (refit.lua).
Refit.after_move(MV, elapsed, S.gaps)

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

-- The blobs, at rest where the edge puts them. The dock grows with the beads (left, also while they
-- unfold) and with the marks (right), so the rest is a signal of both.
local REST_SIG = computed({ WS.cur_n, Strip.xr }, function(n, xr) return Mv.rest(I.edge, { W = W, H = H, n = n, xr = xr }) end)
local EASED = { duration = 500, easing = "in_out_cubic" }

-- The fill fades over Pal.FADE (1400 ms), for a palette turn and for a saved ink alike.
local function entries(id, extra)
    return computed({ tick, Pal.fade }, function(_, colour)
        local e = {}
        if playing() and MV.keys[id] then
            for k, v in pairs(MV.keys[id]) do e[k] = v end
        elseif id ~= "tail" then
            e.translate, e.width, e.height = EASED, EASED, EASED
            if id:match("^sw") then e.scale = EASED end
        end
        if id == "tail" then e.stroke = colour else e.background = colour end
        if extra then extra(e) end
        return e
    end)
end

-- The breath: when a save changes the ink, the swells fill out and settle while the colour turns;
-- under reduced motion the colour only fades.
if I.ink and I.ink ~= S.ink and not Pal.reduced_motion:get() then I.breath, I.breath_t = (I.breath or 0) + 1, now end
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
    local p = REST_SIG:map(function(r) return Mv.props(r[id]) end)
    local function prop(k) return p:map(function(q) return q[k] end) end
    local swell = id:match("^sw") ~= nil
    return rect {
        id = "ink-" .. id,
        width = prop("width"), height = prop("height"), translate = prop("translate"),
        scale = swell and prop("scale") or nil, origin = { x = 0.5, y = 0.5 },
        radius = 8192, background = FILL,
        animate = entries(id, function(e)
            if swell then breathe(e, p:get(), id) end
        end),
    }
end

local ids = { "H", "V" }
for _, k in ipairs(G.SWELLS) do ids[#ids + 1] = "sw" .. k end
for k = 1, 2 do ids[#ids + 1] = "hd" .. k end
local blobs = {}
for _, id in ipairs(ids) do blobs[#blobs + 1] = blob(id) end
do
    local p = Mv.props(REST_SIG:get().tail)
    blobs[#blobs + 1] = path {
        id = "ink-tail", width = W, height = H, commands = p.commands, stroke = FILL,
        stroke_width = p.stroke_width, taper_end = p.taper_end, stroke_cap = "round",
        animate = entries("tail"),
    }
end

-- The workspace beads. They are no blobs of the move: the old edge's beads fold into the stroke as
-- it starts (DEPART in drops.lua), and the new edge's bloom once the stroke has arrived, at the
-- move's `drip`. `beads_at` names the move generation whose beads are out: named state, so a reload
-- mid-move keeps it, and the timer that sets it is scheduled again on every evaluation.
local beads_at = state("beads_at", -1)
local live
if playing() then
    local gen = MV.gen
    local wait = ((MV.def.drip or 0) - elapsed) * 1000
    timer(math.max(1, math.floor(wait)), function() beads_at:set(gen) end)
    live = beads_at:map(function(g) return g == gen end)
else
    live = beads_at:map(function() return true end)
end
local OFF = beads_at:map(function() return false end)
-- The drops are out (drops.lua's triggers), only where the beads are; `by_ptr`: the pointer
-- brought them out, so they take clicks.
local drops_out, by_ptr = state("drops_out", false), state("drops_by_ptr", false)
local out = computed({ live, drops_out }, function(l, o) return l and o end)
local bead_layers, mark_layers, collar, ws_hits, carry = {}, {}, nil, {}, nil
do
    local here = I.edge ~= "none" and I.edge or "top"
    local o = { W = W, H = H, pal = pal, live = live, out = out, by_ptr = by_ptr, gap = S.gaps }
    bead_layers[#bead_layers + 1] = D.ink(here, o)
    mark_layers[#mark_layers + 1] = D.marks(here, o)
    collar = D.collar(here, o)
    local near
    ws_hits, near = D.hits(here, o)
    D.triggers(near, drops_out, by_ptr)
    -- A window dragged from a drop: a drop of ink carrying its icon.
    carry = D.drag_layers { fill = FILL, paper = Pal.role(pal, "paper") }
    -- The old edge's, folding, until the move ends.
    if playing() and MV.from ~= "none" and MV.from ~= here then
        local gone = { W = W, H = H, pal = pal, live = OFF, out = OFF, visible = tick:map(function() return playing() end) }
        bead_layers[#bead_layers + 1] = D.ink(MV.from, gone)
        mark_layers[#mark_layers + 1] = D.marks(MV.from, gone)
    end
end
for _, l in ipairs(bead_layers) do blobs[#blobs + 1] = l end
blobs[#blobs + 1] = carry.ink

-- Popups bloom from the stroke at rest; a move closes them first.
local REST_EDGE = I.edge ~= "none" and I.edge or "top"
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
for _, node in ipairs(P.bloom("cal", CAL, cal.open, FILL, I.seen)) do blobs[#blobs + 1] = node end
local cal_letters, cal_hits, cal_key = P.calendar(CAL, cal)

-- The launcher (launcher.lua): from its search glyph on the stroke, or `mantle toggle pop launch`
-- from a keybind.
local LN = Launcher.build { pop = pop, edge = REST_EDGE, W = W, H = H, anchor = AN.launch, fill = FILL, seen = I.seen }
for _, node in ipairs(LN.blobs) do blobs[#blobs + 1] = node end

-- The status glyphs' states (lib/glyphs.lua), for the stroke and quick settings. `beat` replays
-- the battery's run-dry shiver at 5 % and under, every 4 s, unless the system asks for reduced
-- motion; nothing reads it otherwise.
local STATUS = Gl.live()
STATUS.beat = computed({ mantle.clock, Pal.reduced_motion }, function(c, r) return r and 0 or math.floor(c.time / 4) end, 0)

-- Quick settings and its Wi-Fi, Bluetooth and sound pages, and the prompt for passwords and pairing
-- (cards/): all from the status glyphs.
local qs = { quiet = state("quiet", false) }
local cards = Cards.build { pop = pop, edge = REST_EDGE, W = W, H = H, anchor = AN.qs, fill = FILL, seen = I.seen,
    status = STATUS, quiet = qs.quiet }
for _, node in ipairs(cards.blobs) do blobs[#blobs + 1] = node end

-- The settings window (setwin.lua): its own `window` surface, saving to the owner's settings.lua.
local SETWIN = require("setwin").build { S = S, pop = pop }

-- The session (session.lua): the power menu from the clock, the lock screen, the polkit prompt and
-- idle, the real ones behind settings that default to off.
local SES = Session.build { S = S, pop = pop, edge = REST_EDGE, W = W, H = H, anchor = AN.cal, fill = FILL, pal = pal,
    seen = I.seen, output = Sc.output }
for _, node in ipairs(SES.blobs) do blobs[#blobs + 1] = node end

-- The OSD (osd.lua) blooms from the status glyphs on a real volume, brightness or layout change;
-- shut while quick settings (which shows the volume) is open or the ink is moving.
local osd_ink, osd_letters, osd_open, osd_card = OSD.build { edge = REST_EDGE, W = W, H = H, pal = pal, fill = FILL, seen = I.seen,
    quiet_for = computed({ pop, tick }, function(p) return p == "qs" or playing() end) }
for _, node in ipairs(osd_ink) do blobs[#blobs + 1] = node end

-- Notifications (notes.lua): the stack drips from the note anchor, clear of the beads; the history
-- card blooms from its mark beside the status glyphs. Its marks fade with the lettering's groups.
-- The stack yields (dries back, new ones wait) while an open card covers its place.
local function letters_fade(e)
    local shown = (I.edge == e)
    return shown, (shown and playing()) and math.floor(math.max(0, (MV.def.letters_in - elapsed) * 1000)) or 0
end
-- The system marks (marks.lua), the tray's drawer among them; `mantle call stroke` (strip.lua).
local MARKS = Marks.build { edge = REST_EDGE, on_screen = I.edge, W = W, H = H, letters = letters_fade,
    from = (playing() and MV.from ~= "none") and MV.from or nil, from_visible = tick:map(function() return playing() end) }
Strip.build { edge = REST_EDGE, W = W, H = H }
-- The tray (tray.lua): the card listing its items blooms from the drawer (pop "trays"), an item's menu
-- from the same mark (pop "tray"); the notification stack yields to both as to the other cards.
local TRAY_AT = Marks.anchor(REST_EDGE, "tray", W, H)
local TRAY = Tray.card { edge = REST_EDGE, W = W, H = H, fill = FILL, seen = I.seen, mark = TRAY_AT,
    anchor = { x = AN.qs[1], y = AN.qs[2] } }
local TRAY_MENU = Tray.menu { edge = REST_EDGE, W = W, H = H, fill = FILL, seen = I.seen, at = function()
    local m = TRAY_AT:get()
    if m then return m.x, m.y end
end }
for _, node in ipairs(TRAY.blobs) do blobs[#blobs + 1] = node end
for _, node in ipairs(TRAY_MENU.blobs) do blobs[#blobs + 1] = node end
local CAP = Capture.card { edge = REST_EDGE, W = W, H = H, fill = FILL, seen = I.seen,
    at = Marks.anchor(REST_EDGE, "capture", W, H), fallback = { x = AN.qs[1], y = AN.qs[2] } }
for _, node in ipairs(CAP.blobs) do blobs[#blobs + 1] = node end

-- The stack yields to every card over its place, the launcher's included; while the launcher is
-- open its buttons also leave the Tab order (notes.lua), since the launcher's field holds the keyboard.
local NOTES = NT.build { edge = REST_EDGE, on_screen = I.edge, W = W, H = H, pal = pal, fill = FILL, seen = I.seen,
    letters = letters_fade, popups = (function()
        local r = { cal = CAL, launch = LN.card, tray = TRAY_MENU.card, trays = TRAY.card,
            power = SES.card, capture = CAP.card }
        for k, v in pairs(cards.rects) do r[k] = v end
        return r
    end)(), osd_open = osd_open,
    osd_card = osd_card }
for _, node in ipairs(NOTES.ink) do blobs[#blobs + 1] = node end

-- Tooltips (tips.lua): a small drip naming the stroke item under the pointer, from the hit areas'
-- hovers (and the status glyphs' pointer); never while a popup is open, the ink moves or a reply is
-- typed.
local TIP = Tips.build { edge = REST_EDGE, on_screen = I.edge, W = W, H = H, fill = FILL, paper = Pal.role(pal, "paper"),
    block = computed({ pop, tick, NOTES.typing, WS.drag }, function(p, _, t, d) return p ~= "" or playing() or t == true or d ~= false end),
    sources = (function()
        local s = Tips.stroke_sources { edge = REST_EDGE, W = W, H = H, status = STATUS, quiet = qs.quiet,
            hv = { clock = hover("hit-clock"), search = hover("hit-search"), glyphs = hover("hit-glyphs") },
            glyphs_ptr = pointer("hit-glyphs"), mark_hover = hover("notes-mark"),
            mark_at = function() return NT.mark_at(REST_EDGE, W, H) end }
        for _, x in ipairs(MARKS.sources) do s[#s + 1] = x end
        return s
    end)() }
for _, node in ipairs(TIP.ink) do blobs[#blobs + 1] = node end

-- The ink pass: both days' params, blended by `progress`, which fades with the fills (rigs/night:
-- params snap, `progress` tweens in step).
local ink = rect {
    id = "ink",
    width = W, height = H, hittable = false,
    effect = { shader = { source = mantle.config_dir .. "/shaders/ink.frag", params = Pal.ink_params(), progress = Pal.progress } },
    animate = { effect = Pal.fade },
    children = { rect { id = "goo", width = W, height = H, effect = { blur = BLUR }, children = blobs } },
}
-- The collar under it: the dripped drops 2.5 px fatter in paper, the same pass with no lift and no
-- halo, so a drop over a dark window keeps its edge (rigs/drops). Its layer is reused while the
-- drops stay put. Its params are the same by day and night; its colour is the paper's fill.
local COLLAR_PARAMS = Pal.ink_params({ lift = { 0, 0, 0 }, halo = { 0, 0, 0, 0 }, grain = 0.04 })
local paper_collar = rect {
    id = "collar",
    width = W, height = H, hittable = false,
    effect = { shader = { source = mantle.config_dir .. "/shaders/ink.frag", params = COLLAR_PARAMS } },
    children = { rect { id = "collar-goo", width = W, height = H, effect = { blur = BLUR }, children = { collar, TIP.collar[1], carry.collar } } },
}

-- Lettering, after the ink.
local hv = { clock = hover("hit-clock"), glyphs = hover("hit-glyphs"), search = hover("hit-search") }
local fx = {
    clock_hover = hv.clock, clock_pressed = press:map(function(p) return p == "clock" end),
    search_hover = hv.search, search_pressed = press:map(function(p) return p == "search" end),
    glyphs_hover = hv.glyphs, glyphs_pressed = press:map(function(p) return p == "glyphs" end),
}
local letters = {}
-- On the bar the title starts after the beads and the ⊕, and slides aside while they unfold.
do
    fx.title_x = WS.cur_n:map(function(n) return G.after_beads("top", n, W, H) end)
    -- It ends 40 px before the marks (strip.lua), or the search glyph without them.
    fx.title_w = computed({ WS.cur_n, Strip.title_end }, function(n, te)
        return math.max(0, math.min(900, te - G.after_beads("top", n, W, H)))
    end)
end
fx.status = STATUS
-- `letters_at` names the move generation whose lettering has landed, as `beads_at` the beads': the
-- groups' gates (lib/gate.lua) keep a title's emoji hidden until then, as its fade-in waits.
local letters_at = state("letters_at", -1)
local lead = nil
if playing() then
    local gen = MV.gen
    timer(math.max(1, math.floor((MV.def.letters_in - elapsed) * 1000)), function() letters_at:set(gen) end)
    lead = letters_at:map(function(g) return g == gen end)
end
for _, e in ipairs({ "top", "left", "bottom" }) do
    local shown = (I.edge == e)
    local delay = (shown and playing()) and math.max(0, (MV.def.letters_in - elapsed) * 1000) or 0
    letters[#letters + 1] = Lt.group(e, F, W, H, shown, math.floor(delay), fx, (shown and delay > 0) and lead or nil)
end
for _, m in ipairs(mark_layers) do letters[#letters + 1] = m end
letters[#letters + 1] = P.letters("cal", cal.open, cal_letters)
letters[#letters + 1] = LN.letters
for _, l in ipairs(cards.letters) do letters[#letters + 1] = l end
for _, m in ipairs(NOTES.marks) do letters[#letters + 1] = m end
letters[#letters + 1] = osd_letters
letters[#letters + 1] = TRAY.letters
letters[#letters + 1] = TRAY_MENU.letters
letters[#letters + 1] = carry.letters
for _, l in ipairs(MARKS.letters) do letters[#letters + 1] = l end
letters[#letters + 1] = CAP.letters
for _, l in ipairs(TIP.letters) do letters[#letters + 1] = l end
for _, l in ipairs(SES.letters) do letters[#letters + 1] = l end

-- Hit areas, at the numbers the ink is drawn at (lib/geom.lua). Transparent; the ink and the
-- lettering claim nothing.
local function toggle(name) pop:set(pop:get() == name and "" or name) end
local function hit(r, name, h, click, wheel, extra)
    local n = {
        width = r.w, height = r.h, translate = { x = r.x, y = r.y }, hover = h,
        on_press = function() press:set(name) end,
        on_hover = function(inside) if not inside and press:get() == name then press:set("") end end,
        on_click = function(_, button) press:set(""); click(button) end,
        on_wheel = wheel,
    }
    for k, v in pairs(extra or {}) do n[k] = v end
    return rect(n)
end
local HT = G.hits(REST_EDGE, W, H)
-- Outside a popup, a click closes it and the wheel does nothing. Every hit area is a direct
-- sibling of this catcher (a wrapper swallowed its clicks before mantle f023de53, #189).
local catcher = rect { width = "fill", height = "fill",
    visible = computed({ pop, NOTES.typing }, function(p, t) return p ~= "" or t end),
    on_click = function() pop:set(""); NOTES.cancel() end, on_wheel = function() end }
local hits = {}
if I.edge ~= "none" then
    hits[#hits + 1] = hit(HT.clock, "clock", hv.clock, function(button) if not SES.clock_click(button) then toggle("cal") end end)
    -- Its `pointer` tells the tooltips which glyph is under it.
    hits[#hits + 1] = hit(HT.glyphs, "glyphs", hv.glyphs, function() pop:set(Cards.FAMILY[pop:get()] and "" or "qs") end, nil,
        { pointer = pointer("hit-glyphs") })
    hits[#hits + 1] = hit(HT.search, "search", hv.search, function() toggle("launch") end)
end
for _, h in ipairs(ws_hits) do hits[#hits + 1] = h end
for _, h in ipairs(cal_hits) do hits[#hits + 1] = h end
for _, h in ipairs(NOTES.hits) do hits[#hits + 1] = h end
hits[#hits + 1] = NOTES.face
for _, h in ipairs(LN.hits) do hits[#hits + 1] = h end
for _, h in ipairs(cards.hits) do hits[#hits + 1] = h end
for _, h in ipairs(TRAY.hits) do hits[#hits + 1] = h end
for _, h in ipairs(TRAY_MENU.hits) do hits[#hits + 1] = h end
for _, h in ipairs(SES.hits) do hits[#hits + 1] = h end
for _, h in ipairs(MARKS.hits) do hits[#hits + 1] = h end
for _, h in ipairs(CAP.hits) do hits[#hits + 1] = h end

-- For tests and scripts (`mantle call world`): the settings this evaluation applied, the edge on
-- screen, the workspaces as the beads show them (key:label:slot:flags, p populated, u urgent, a
-- active, r shown at rest, x leaving, then the window count), whether the beads and drops are out and
-- unfolded, the open drop, and why the settings or the config failed to load, if they did.
action("world", function()
    local r = mantle.rescue:get()
    local ws = {}
    for _, e in ipairs(WS.items:get() or {}) do
        ws[#ws + 1] = string.format("%s:%s:%d:%s%s%s%s%s:w%d", e.k, e.label, e.slot, e.pop and "p" or "-", e.urg and "u" or "-",
            e.act and "a" or "-", e.rest and "r" or "-", e.phase == "out" and "x" or "", #e.wins)
    end
    local a = mantle.appearance:get()
    return { edge = S.edge, ink = S.ink, gaps = S.gaps, on_screen = I.edge, moving = playing(), gen = I.gen,
        n = WS.n:get(), n_all = WS.n_all:get(), active = WS.active:get(), ws = ws, beads = live:get(), drops = out:get(),
        by_ptr = by_ptr:get(), unfolded = WS.unfold:get(), open = D.open:get(), dragging = WS.drag:get() ~= false,
        night = Pal.night:get(), reduced = Pal.reduced_motion:get(), turning = Pal.turning:get(),
        scheme = a and a.color_scheme or nil,
        zones = { top = Z.top:get(), left = Z.left:get(), bottom = Z.bottom:get(), right = Z.right:get() },
        screen = Sc.report(), wallpaper = Paper.report(),
        error = load_err, rescue = (r and r.is_rescue) and (r.error_log or "rescue") or nil }
end)

-- The stage sits on the top layer: niri draws a fullscreen window over it (rigs/layer), so the ink
-- steps aside for a fullscreen video by itself; niri reports no fullscreen state to ask about.
local stage = panel {
    id = "stage",
    layer = "top",
    output = Sc.output,
    anchor = { top = true, bottom = true, left = true, right = true },
    exclusive_zone = "ignore",
    -- The prompt's own panel takes the keyboard while it shows (cards/ask.lua); a reply being typed
    -- takes it too (notes.lua).
    keyboard_interactivity = computed({ pop, NOTES.typing }, function(p, t)
        return ((p ~= "" and p ~= "ask") or t) and "exclusive" or "none"
    end),
    on_escape = function() pop:set(""); NOTES.cancel() end,
    on_key = function(k)
        if pop:get() == "cal" then return cal_key(k) end
        if pop:get() == "launch" then return LN.key(k) end
        if pop:get() == "notes" then return NOTES.key(k) end
        if pop:get() == "tray" then return Tray.key(k) end
        if pop:get() == "trays" then return false end
        if pop:get() == "power" then return SES.key(k) end
        if pop:get() == "capture" then return CAP.key(k) end
        return cards.key(pop:get(), k)
    end,
    child = rect {
        width = "fill", height = "fill",
        children = (function()
            local kids = { catcher, paper_collar, ink, rect { width = W, height = H, hittable = false, children = letters } }
            for _, h in ipairs(hits) do kids[#kids + 1] = h end
            return kids
        end)(),
    },
}

-- The paper, and the wallpaper drawn on it when the settings name one (paper.lua).
local paper = panel {
    id = "paper",
    layer = "background",
    output = Sc.output,
    anchor = { top = true, bottom = true, left = true, right = true },
    exclusive_zone = "ignore",
    child = Paper.node({ W = W, H = H, wallpaper = S.wallpaper, ink = S.ink }),
}

local function edge_panel(name, anchor)
    local across = (name == "top" or name == "bottom")
    return panel {
        id = "edge-" .. name,
        layer = "top",
        output = Sc.output,
        anchor = anchor,
        width = (not across) and 1 or nil,
        height = across and 1 or nil,
        exclusive_zone = Z[name]:map(function(px) return px > 0 and px or false end),
        child = rect { width = "fill", height = "fill" },
    }
end

local surfaces = {
    paper,
    stage,
    edge_panel("top", { top = true, left = true, right = true }),
    edge_panel("left", { left = true, top = true, bottom = true }),
    edge_panel("bottom", { bottom = true, left = true, right = true }),
    edge_panel("right", { right = true, top = true, bottom = true }),
    cards.surfaces[1],
}
for _, s in ipairs(SES.surfaces) do surfaces[#surfaces + 1] = s end
surfaces[#surfaces + 1] = SETWIN
return surfaces
