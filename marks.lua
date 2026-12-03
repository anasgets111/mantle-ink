-- The system marks on the stroke (SCOPE.md's tray, keyboard, privacy, updates, weather and recording),
-- pen drawings in the status glyphs' family (lib/glyphs.lua, its `kit`), from rigs/glyphs' unpicked
-- marks:
--   tray     a drawer, while the tray has items (tray.lua); vermilion while one needs attention. A
--            click opens the card listing them (pop "trays")
--   weather  the sky and the temperature (weather.lua), while the settings name a place
--   layout   the layout's short name in a key outline, while more than one layout is configured; a
--            click switches to the next
--   capture  a viewfinder, always: its card takes screenshots and toggles the recording
--            (capture.lua). While recording it is the recording mark, a paper disc in a pen ring
--            that breathes (still under reduced motion)
--   updates  an arrow into a tray and the count, while there are updates; a click opens the
--            updates card (pop "updates", the cards slice's cards/updates.lua)
--   caps     an outlined arrow over a bar, while Caps Lock is on
--   camera, mic, screen   while an app uses the camera, the microphone or shares the screen. A
--            click on the mic mark mutes the default microphone (or unmutes it); muted, the mic
--            is struck through
--
-- All in the pen, none in vermilion but the drawer's call. Vermilion is for warnings (an urgent workspace, a critical
-- battery): something to act on now. A camera or microphone in use is nearly always a call the
-- owner started and watches; vermilion beside it for an hour would teach the eye to skip vermilion.
-- A privacy mark is absent unless something is in use, so its arrival is the signal, and its
-- tooltip names the apps.
--
-- Where: one run held against the search glyph (lib/geom.lua's strip): growing left of it on the
-- bar, up from it on the rail, right of the history mark on the dock. Outwards: the tray's drawer,
-- capture, layout, weather (there most of the time), then updates, Caps Lock, camera, microphone,
-- screen (coming and going). Where room is short (a rail crowded by beads) the drawer, the privacy
-- marks, Caps Lock and the recording go first; updates, the layout, the weather and an idle capture
-- mark (kept in that order) take what is left; what doesn't fit is left out. While the beads unfold
-- over the run (the rail), the marks they would cover fade.
--
-- Keys of the faces' list and hover names are the kinds above, fixed strings. A dry shell takes
-- stand-ins from `mantle set marks_fake '{...}'` (caps, layout = "Arabic (Egypt)", camera, mic,
-- screen = lists of app names, mic_muted, updates = n, recording, weather = { code, is_day, temp });
-- there a click on the mic mark flips the stand-in `mic_muted`.
local G = require("lib.geom")
local Pal = require("lib.palette")
local Gl = require("lib.glyphs")
local Act = require("lib.act")
local Lt = require("letters")
local Wx = require("weather")
local Cap = require("capture")
local Tray = require("tray")
local WS = require("ws")
local M = {}

local K = Gl.kit
local P, Mv, Ln, Ar = K.P, K.Mv, K.Ln, K.Ar
local FADE = Lt.GLYPH_FADE
local MOVE = { duration = 420, easing = "in_out_cubic" }
local TOUCH = { duration = 120, easing = "out_quad" }

-- Outwards from the run.
M.KINDS = { "tray", "capture", "layout", "weather", "updates", "caps", "camera", "mic", "screen" }
local PRIO = { updates = 5, layout = 4, weather = 2, capture = 1 }
local MUST = { tray = true, caps = true, camera = true, mic = true, screen = true }
local CLICKS = { tray = true, layout = true, updates = true, capture = true, mic = true }

---@type StateSignal<table|false>
local fake = state("marks_fake", false)

-- The default microphone (mantle.audio's active source), or false, and whether it is muted (a dry
-- shell's stand-in `mic_muted` wins).
local function mic_dev(a)
    for _, d in ipairs(a and a.sources or {}) do if d.active then return d end end
    return false
end
local mic_muted = computed({ mantle.audio:map(function(a) return a end, false), fake }, function(a, f)
    if Act.dry and type(f) == "table" and f.mic_muted ~= nil then return f.mic_muted == true end
    local d = mic_dev(a)
    return d ~= false and d.muted == true
end)
local pop = state("modal", "")

-- ---------------------------------------------------------------------------------------------
-- The layout's short name, in capitals: xkb's keyboard indicator (`shortDescription`, "EN" for
-- English (US), "AR" for Arabic (Egypt)), found in xkeyboard-config's rules by the display name, which is all
-- `mantle.keyboard` gives. Looked up once per name (named state, so a reload keeps them; a name
-- with no indicator is kept as false); while unknown, or without one (a variant's entry often has
-- none), the name's first two letters.
local XKB = "/usr/share/X11/xkb/rules/evdev.xml"
local shorts = state("kbd_short", {})
local function short_from(text, desc)
    local i = text:find("<description>" .. desc .. "</description>", 1, true)
    if not i then return nil end
    local item = 1
    for p in text:sub(1, i):gmatch("()<configItem") do item = p end
    local block = text:sub(item, i)
    return block:match("<shortDescription>([^<]+)</shortDescription>")
end
local function learn(desc)
    if type(desc) ~= "string" or desc == "" or (shorts:get() or {})[desc] ~= nil then return end
    file.read(XKB, function(text)
        local s = text and short_from(text, desc) or nil
        local t = {}
        for k, v in pairs(shorts:get() or {}) do t[k] = v end
        t[desc] = s or false
        shorts:set(t)
    end)
end
local function short_of(desc, map)
    local s = map and map[desc]
    if type(s) == "string" and s ~= "" then return s:upper() end
    return (desc:match("%a+") or "?"):sub(1, 2):upper()
end

-- ---------------------------------------------------------------------------------------------
-- The model

-- The tooltip's words for mark `k` showing `v` (`muted`: the default microphone is muted).
local function words(k, v, wtip, muted)
    local function list(l) return table.concat(l, ", ") end
    if k == "caps" then return "Caps Lock on" end
    if k == "tray" then
        local t = v.n == 1 and "Tray  ·  1 item" or ("Tray  ·  " .. v.n .. " items")
        if #v.calls > 0 then t = t .. "  ·  " .. table.concat(v.calls, ", ") .. " asks" end
        return t
    end
    if k == "camera" then return "Camera in use  ·  " .. list(v) end
    if k == "mic" then
        return (muted and "Microphone muted  ·  " or "Microphone in use  ·  ") .. list(v)
            .. (muted and "  ·  click to unmute" or "  ·  click to mute")
    end
    if k == "screen" then return "Screen shared  ·  " .. list(v) end
    if k == "layout" then return v.desc .. "  ·  click to switch" end
    if k == "updates" then
        local t = v.n == 1 and "1 update" or (v.n .. " updates")
        if v.installing then t = t .. "  ·  installing" elseif v.checking then t = t .. "  ·  checking" end
        return t
    end
    if k == "capture" then return v.rec and "Recording  ·  click to stop or shoot" or "Screenshot or record" end
    if k == "weather" then return wtip end
    return k
end


local function names(list)
    local o = {}
    for _, u in ipairs(list or {}) do o[#o + 1] = u.app_name or "?" end
    return o
end

-- What shows now: { kind = value or false }.
M.status = nil
-- Per edge, the spec lib/geom.lua's strip takes: { k, len, prio, must } outwards from the run.
M.spec = {}

local function temp_text(st)
    if not st or not st.temp then return "" end
    return (string.format("%d°", math.floor(st.temp + 0.5)):gsub("^%-", "−"))
end

-- How long each mark is along the stroke, across ("h": the bar, the dock) or down ("v": the rail).
local function len_of(k, v, dir)
    if dir == "v" then
        if k == "weather" then return 52 end
        if k == "updates" then return 48 end
        if k == "layout" then return 28 end
        return 30
    end
    if k == "weather" then return 34 + 10 * (utf8.len(temp_text(v)) or 3) end
    if k == "updates" then return 30 + 10 * #tostring(v.n or 0) end
    return 30
end

-- o: { weather (the settings' table or nil) }. Call before Strip.model.
function M.model(o)
    Wx.setup(o.weather)
    local wx = Wx.state(fake)
    M.weather_tip = Wx.tip(wx)
    local kb = mantle.keyboard:map(function(k) return k end, false)
    local pv = mantle.privacy:map(function(p) return p end, false)
    local up = mantle.updates:map(function(u) return u end, false)
    kb:on_change(function(k) if k then learn(k.active_layout) end end)
    do local k = kb:get(); if k then learn(k.active_layout) end end
    M.status = computed({ kb, pv, up, Cap.recording, wx, shorts, fake, Pal.reduced_motion, Tray.items },
        function(k, p, u, rec, w, sh, f, calm, tray)
            f = (Act.dry and type(f) == "table") and f or {}
            local s = { calm = calm == true }
            -- Keyboard.
            local desc, count = k and k.active_layout or "", k and k.layout_count or 0
            if type(f.layout) == "string" then desc, count = f.layout, math.max(2, count) end
            s.layout = (count >= 2 and desc ~= "") and { desc = desc, short = short_of(desc, sh), count = count } or false
            s.caps = (f.caps ~= nil) and (f.caps == true) or (k and k.caps_lock == true) or false
            -- Privacy.
            local function users(field, key)
                if type(f[key]) == "table" then return #f[key] > 0 and f[key] or false end
                if f[key] == true then return { "stand-in" } end
                local l = p and names(p[field]) or {}
                return #l > 0 and l or false
            end
            s.camera, s.mic, s.screen = users("camera_users", "camera"), users("microphone_users", "mic"),
                users("screencast_users", "screen")
            -- Updates.
            local n = tonumber(f.updates) or (u and #(u.packages or {})) or 0
            s.updates = n > 0 and { n = n, checking = u and u.checking or false, installing = u and u.installing or false } or false
            -- Recording, the weather, the capture mark.
            s.recording = (f.recording == true) or rec == true
            s.weather = (w and w.kind ~= "none") and w or false
            s.capture = { rec = s.recording }
            -- The tray's drawer.
            local calls = {}
            for _, t in ipairs(tray or {}) do if t.attention then calls[#calls + 1] = t.name ~= "" and t.name or "an item" end end
            s.tray = (#(tray or {}) > 0) and { n = #tray, calls = calls } or false
            return s
        end, { calm = false, capture = { rec = false } })
    local function spec(dir)
        return M.status:map(function(s)
            local l = {}
            for _, k in ipairs(M.KINDS) do
                local v = s[k]
                if v then
                    local must = MUST[k] or (k == "capture" and s.recording) or false
                    l[#l + 1] = { k = k, len = len_of(k, v, dir), prio = PRIO[k] or 0, must = must }
                end
            end
            return l
        end)
    end
    M.spec = { top = spec("h"), left = spec("v"), bottom = spec("h") }
    return M
end

-- ---------------------------------------------------------------------------------------------
-- Drawings: 30 px boxes in the pen (K.glyph puts the palette's fade on every colour).

local function R() return K.roles(Lt.pal) end
local function box(w, kids) return K.glyph(w or 30, { kind = "on" }, { fade = FADE }, function() return kids end) end

-- The tray: a drawer pulled a little open, its handle; vermilion while an item asks for attention.
local function drawer(call)
    local r = R()
    local c = call and r.verm or r.pen
    return box(30, {
        P { commands = { Mv(7.4, 12.6), Ln(7.4, 7.4), Ln(22.6, 7.4), Ln(22.6, 12.6) }, stroke = c, stroke_width = 1.5 },
        P { commands = K.rrect(4.6, 12.6, 25.4, 23.6, 2.4), stroke = c, stroke_width = 1.9 },
        P { commands = { Mv(12.2, 17.6), Ln(17.8, 17.6) }, stroke = c, stroke_width = 2.2 },
    })
end

local function caps()
    local r = R()
    return box(30, {
        P { commands = K.poly({ { 15, 4.6 }, { 23.4, 13.4 }, { 18.6, 13.4 }, { 18.6, 19 }, { 11.4, 19 }, { 11.4, 13.4 }, { 6.6, 13.4 } }, true),
            stroke = r.pen, stroke_width = 1.9 },
        P { commands = { Mv(11.4, 24.2), Ln(18.6, 24.2) }, stroke = r.pen },
    })
end

local function camera()
    local r = R()
    return box(30, {
        P { commands = K.rrect(4.4, 9.4, 19, 20.6, 2.6), fill = r.pen },
        P { commands = K.poly({ { 19.8, 13.6 }, { 25.6, 10.2 }, { 25.6, 19.8 }, { 19.8, 16.4 } }, true), fill = r.pen, stroke = r.pen,
            stroke_width = 1.2 },
    })
end

local function mic()
    local r = R()
    return box(30, {
        P { commands = K.rrect(11.8, 4.2, 18.2, 16.8, 3.2), fill = r.pen },
        P { commands = { Ar(15, 12.6, 6.4, 8, 164) }, stroke = r.pen, stroke_width = 1.8 },
        P { commands = { Mv(15, 19), Ln(15, 23.6), Mv(11.2, 24.2), Ln(18.8, 24.2) }, stroke = r.pen, stroke_width = 1.8 },
        -- Muted: struck through, keyed in the ink's body so the stroke cuts the mic.
        rect { width = 30, height = 30, hittable = false, opacity = mic_muted:map(function(m) return m and 1 or 0 end),
            animate = { opacity = TOUCH }, children = {
                P { commands = { Mv(6, 25), Ln(24, 5) }, stroke = r.body, stroke_width = 4.6 },
                P { commands = { Mv(6, 25), Ln(24, 5) }, stroke = r.pen, stroke_width = 1.9 },
            } },
    })
end

local function screen()
    local r = R()
    return box(30, {
        P { commands = K.rrect(4.8, 6.4, 25.2, 19.8, 2.4), stroke = r.pen },
        P { commands = { Mv(15, 20), Ln(15, 23.4), Mv(10.6, 24), Ln(19.4, 24) }, stroke = r.pen, stroke_width = 1.8 },
        P { commands = { Mv(11, 16.6), Ln(18.4, 10.2), Mv(13.8, 10), Ln(18.6, 10), Ln(18.6, 14.8) }, stroke = r.pen, stroke_width = 1.7 },
    })
end

-- The capture mark at rest: a viewfinder's four corners and a small lens.
local function viewfinder()
    local r = R()
    local x0, y0, x1, y1, a = 5, 7.5, 25, 22.5, 4.6
    return box(30, {
        P { commands = { Mv(x0, y0 + a), Ln(x0, y0), Ln(x0 + a, y0), Mv(x1 - a, y0), Ln(x1, y0), Ln(x1, y0 + a),
            Mv(x1, y1 - a), Ln(x1, y1), Ln(x1 - a, y1), Mv(x0 + a, y1), Ln(x0, y1), Ln(x0, y1 - a) }, stroke = r.pen, stroke_width = 1.8 },
        P { commands = K.disc(15, 15, 3), fill = r.pen },
    })
end

-- Recording: a paper disc in a pen ring, breathing slowly while it runs (still when `calm`).
local function recording(calm)
    local r = R()
    local dot = rect { width = 10, height = 10, radius = 5, background = r.pen, translate = { x = 10, y = 10 }, origin = { x = 0.5, y = 0.5 },
        scale = 1 }
    if not calm then
        dot.animate = { scale = K.seq(1, { { 0.66, 900, "in_out_sine" }, { 1, 900, "in_out_sine" } }, { loops = "infinite" }) }
    end
    return box(30, { P { commands = { Ar(15, 15, 8.4, 0, 360) }, stroke = r.pen, stroke_width = 1.6 }, dot })
end

-- Text in the pen, its figures centred on (x, y) in a w px box.
local function label(content, x, y, w, size, o)
    o = o or {}
    local h = size * 1.6
    return rect { width = w, height = h, translate = { x = x - w / 2, y = y - h / 2 }, hittable = false, children = {
        text { content = content, font = Lt.SERIF, italic = o.italic or false, font_size = size, letter_spacing = o.spacing or 0.4,
            foreground = Lt.PEN, animate = { foreground = FADE }, width = w, text_align = "center", align_v = "center",
            translate = { x = 0, y = size * Lt.OPTICAL } } } }
end

-- The layout: its short name in a key outline (osd.lua's key, smaller).
local function layout(v)
    local r = R()
    local s = v.short or "?"
    return rect { width = 30, height = 30, hittable = false, children = {
        rect { width = 27, height = 22, translate = { x = 1.5, y = 4 }, radius = 5, border_width = 1.6, border_color = r.pen,
            animate = { border_color = FADE } },
        label(s, 15, 15, 30, #s > 2 and 11 or 13, { spacing = 0.2 }),
    } }
end

-- Updates: an arrow into a tray, and beside it (or under it on the rail) the count.
local function arrow_tray()
    local r = R()
    return box(24, {
        P { commands = { Mv(11.6, 5), Ln(11.6, 16.4), Mv(7.4, 12.4), Ln(11.6, 16.8), Ln(15.8, 12.4) }, stroke = r.pen, stroke_width = 1.9 },
        P { commands = { Mv(4.6, 17.4), Ln(4.6, 23.4), Ln(18.6, 23.4), Ln(18.6, 17.4) }, stroke = r.pen, stroke_width = 1.9 },
    })
end

-- One mark's drawing, centred on (0, 0). `len` is its length along the stroke.
local function draw(k, v, dir, len, calm)
    local function at(node, w, h, dx, dy)
        return rect { width = w, height = h, translate = { x = -w / 2 + (dx or 0), y = -h / 2 + (dy or 0) }, hittable = false,
            children = { node } }
    end
    if k == "tray" then return { at(drawer(#v.calls > 0), 30, 30) } end
    if k == "caps" then return { at(caps(), 30, 30) } end
    if k == "camera" then return { at(camera(), 30, 30) } end
    if k == "mic" then return { at(mic(), 30, 30) } end
    if k == "screen" then return { at(screen(), 30, 30) } end
    if k == "layout" then return { at(layout(v), 30, 30) } end
    if k == "capture" then return { at(v.rec and recording(calm) or viewfinder(), 30, 30) } end
    if k == "updates" then
        local n = tostring(v.n)
        if dir == "v" then
            return { at(arrow_tray(), 24, 30, 0, -9), label(n, 0, 14, 40, 15) }
        end
        local tw = len - 26
        return { at(arrow_tray(), 24, 30, -len / 2 + 13, 0), label(n, len / 2 - tw / 2 - 1, 0, tw, 17) }
    end
    if k == "weather" then
        local g = Gl.weather(v, Lt.pal, { fade = FADE })
        if dir == "v" then
            return { at(g, 30, 30, 0, -10), label(temp_text(v), 0, 16, 42, 15) }
        end
        local tw = len - 32
        return { at(g, 30, 30, -len / 2 + 15, 0), label(temp_text(v), len / 2 - tw / 2, 0, tw, 18) }
    end
    return {}
end

-- ---------------------------------------------------------------------------------------------
-- Building

-- One edge's laid-out marks: { k, v, c (along), len, x, y }. One signal per edge and evaluation.
local placed_by = {}
local function placed(edge, W, H)
    if placed_by[edge] then return placed_by[edge] end
    local Strip = require("strip")
    local dir = edge == "left" and "v" or "h"
    placed_by[edge] = computed({ Strip.layout[edge], M.status }, function(l, s)
        local out = {}
        for _, k in ipairs(M.KINDS) do
            local c = l.L.mark and l.L.mark[k]
            if c and s[k] then
                local x, y = G.along(edge, c, l.n, W, H)
                out[#out + 1] = { k = k, v = s[k], c = c, len = len_of(k, s[k], dir), x = x, y = y, calm = s.calm }
            end
        end
        return out
    end)
    return placed_by[edge]
end

-- Where a mark sits on `edge` at rest, as a signal of { x, y } or false while it isn't shown (for
-- the cards that hang from it: capture.lua's, the updates card).
function M.anchor(edge, k, W, H)
    return placed(edge, W, H):map(function(l)
        for _, e in ipairs(l) do if e.k == k then return { x = e.x, y = e.y } end end
        return false
    end)
end

local function group(edge, W, H, shown, delay, visible, press)
    local dir = edge == "left" and "v" or "h"
    -- How far the beads reach along the stroke now (unfolded, they can run over the rail's marks).
    local reach = WS.cur_n:map(function(n) return edge ~= "bottom" and G.after_beads(edge, n, W, H) or -math.huge end)
    return rect {
        id = "sysmarks-" .. edge, width = W, height = H, hittable = false, visible = visible,
        opacity = shown and 1 or 0,
        animate = { opacity = { duration = shown and 260 or 180, easing = shown and "out_quad" or "in_quad", delay = shown and delay or 0,
            from = shown and 0 or nil } },
        children = { list {
            items = placed(edge, W, H), key = function(e) return e.k end,
            each = function(e)
                local hov = (shown and CLICKS[e.k]) and hover("mark-hit-" .. e.k) or false
                local pr = (shown and CLICKS[e.k]) and press:map(function(p) return p == e.k end) or false
                local sc = hov and computed({ hov, pr }, function(h, p) return p and 0.94 or (h and 1.08 or 1) end) or 1
                return rect {
                    width = 0, height = 0, translate = { x = e.x, y = e.y }, opacity = 1, hittable = false,
                    animate = { translate = MOVE, opacity = { duration = 260, easing = "out_quad", from = 0 },
                        exit = { duration = 160, easing = "in_quad", opacity = 0 } },
                    children = { rect { width = 0, height = 0, scale = sc, animate = { scale = TOUCH, opacity = TOUCH },
                        opacity = reach:map(function(r) return (e.c - e.len / 2 < r + 4) and 0 or 1 end),
                        children = draw(e.k, e.v, dir, e.len, e.calm) } },
                }
            end,
        } },
    }
end

local function click(k)
    if k == "layout" then
        -- niri's own layout list: the shell's session, not the machine, so no Act.run (as the beads'
        -- workspace focus). A dry shell's stand-in layout has nothing to switch.
        local kb = mantle.keyboard:get()
        if kb and (kb.layout_count or 0) >= 2 then
            mantle.keyboard:switch_layout(((kb.active_layout_index or 0) + 1) % kb.layout_count)
        end
    elseif k == "updates" then
        pop:set(pop:get() == "updates" and "" or "updates")
    elseif k == "capture" then
        pop:set(pop:get() == "capture" and "" or "capture")
    elseif k == "tray" then
        pop:set(pop:get() == "trays" and "" or "trays")
    elseif k == "mic" then
        local f = fake:get()
        if Act.dry and type(f) == "table" and f.mic then
            local n = {}
            for a, b in pairs(f) do n[a] = b end
            n.mic_muted = not mic_muted:get()
            fake:set(n)
            return
        end
        local d, v = mic_dev(mantle.audio:get()), not mic_muted:get()
        if d then Act.run("mic.mute " .. tostring(v), function() mantle.audio:set_muted(d.id, v) end) end
    end
end

-- o: { edge (at rest), on_screen, W, H, letters (fn(edge) -> shown, delay_ms), from, from_visible }.
-- Returns { letters, hits, sources (for tips.lua) }.
function M.build(o)
    local W, H, edge = o.W, o.H, o.edge
    local out = { letters = {}, hits = {}, sources = {} }
    local press = state("marks_press", "")
    if o.on_screen ~= "none" then
        local shown, delay = o.letters(o.on_screen)
        out.letters[#out.letters + 1] = group(o.on_screen, W, H, shown, delay, nil, press)
    end
    if o.from and o.from ~= o.on_screen then
        out.letters[#out.letters + 1] = group(o.from, W, H, false, 0, o.from_visible, press)
    end
    if o.on_screen == "none" then return out end

    local lay = placed(edge, W, H)
    for _, e in ipairs({ "top", "left", "bottom" }) do placed(e, W, H) end
    for _, k in ipairs(M.KINDS) do
        local h = hover("mark-hit-" .. k)
        local e = lay:map(function(l)
            for _, x in ipairs(l) do if x.k == k then return x end end
            return false
        end)
        -- Covered by the unfolded beads (the rail): no hit area, so a bead under it takes the click.
        local r = computed({ e, WS.cur_n }, function(x, n)
            if not x then return false end
            if edge ~= "bottom" and x.c - x.len / 2 < G.after_beads(edge, n, W, H) + 4 then return false end
            return G.strip_hit(edge, x.c, x.len + G.STRIP.mgap, W, H)
        end)
        out.hits[#out.hits + 1] = rect {
            width = r:map(function(v) return v and v.w or 1 end), height = r:map(function(v) return v and v.h or 1 end),
            translate = r:map(function(v) return v and { x = v.x, y = v.y } or { x = -10, y = -10 } end),
            visible = r:map(function(v) return v ~= false end), hover = h,
            on_press = function(_, button) if button == "left" and CLICKS[k] then press:set(k) end end,
            on_hover = function(inside) if not inside and press:get() == k then press:set("") end end,
            on_click = function(_, button)
                press:set("")
                if button == "left" then click(k) end
            end,
        }
        out.sources[#out.sources + 1] = { name = "mark-" .. k, hover = h,
            info = computed({ e, M.weather_tip, mic_muted }, function(x, wt, mm)
                if not x then return false end
                return { text = words(k, x.v, wt, mm), x = x.x, y = x.y }
            end, false) }
    end

    -- For tests and scripts: `mantle call marks`.
    action("marks", function()
        local s = M.status:get() or {}
        local r = { edge = edge, weather = Wx.report(), fake = Act.dry and fake:get() or false, shorts = shorts:get() }
        for _, e in ipairs({ "top", "left", "bottom" }) do
            local l = {}
            for _, x in ipairs(placed(e, W, H):get() or {}) do
                l[#l + 1] = string.format("%s:%d,%d:%d", x.k, math.floor(x.x + 0.5), math.floor(x.y + 0.5), math.floor(x.len + 0.5))
            end
            r[e] = l
        end
        local st = {}
        for _, k in ipairs(M.KINDS) do
            local v = s[k]
            st[k] = v and (type(v) == "table" and v or true) or false
        end
        r.status = st
        return r
    end)
    return out
end

return M
