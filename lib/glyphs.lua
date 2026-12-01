-- Ink's status glyphs: pen drawings knocked out of the stroke, one family with letters.lua (a 2 px
-- pen, round caps, a 30 px box per glyph sitting on the 43 px stroke's centre line). Ported from
-- rigs/glyphs, with only the owner's picks (DESIGN.md): the pen-drawn battery cell and its level,
-- the bolt written in once as charging starts, plug prongs on mains with nothing flowing, low as
-- the level only, critical in vermilion (and, at 5 % and under, the pen running dry), Wi-Fi off
-- struck through, on-but-not-connected as the empty fan, the signal tiers, wired, the VPN padlock,
-- volume and mute, Bluetooth and weather.
--
-- Two layers:
--   State functions are pure: a capability payload in, a small state table out, the precedence
--   written down. They read no `mantle` global, so plain Lua can test them on fixture tables.
--     M.battery_state(battery, power)    M.network_state(network, radio)    M.volume_state(audio)
--     M.bluetooth_state(bluetooth, radio)    M.weather_state(code, is_day, temp)
--   M.live() maps the live capabilities through them, as signals.
--   Drawings take a state (a signal, or a plain table) and the palette (a `Pal.of()` signal, or a
--   plain `Pal.DAY`/`Pal.NIGHT` table) and return one node, M.H px tall and M.W[name] wide:
--     M.battery(st, pal, o)   M.network(st, pal, o)   M.volume(st, pal, o)
--     M.bluetooth(st, pal, o)   M.weather(st, pal, o)
--   `o` (optional): `size` (the box's height, default 30; the drawing scales with it), `beat` (a
--   signal: each new value replays the run-dry shiver), `dry` (false: no running dry), `temp`
--   (weather: the temperature beside the glyph), `fade` (an animate entry, or a signal of one, put on
--   every colour the glyph paints, so a palette flip fades it instead of snapping it).
--
-- Colours are palette roles only: `pen` for the line knocked out of the ink, `body` for keylines
-- (a mark crossing paper is edged in the ink's body so it cuts what it crosses), `verm` at
-- critical. Each binds as a signal on its node, so a palette flip recolours without rebuilding a
-- node: the bolt never writes in again for it. A glyph's children are a map of its state alone.
--
-- Motion is rare: the bolt once as charging starts (a new kind's nodes start their keyframes on
-- arrival; a push that keeps the kind starts nothing), the run-dry shiver once a `beat` at 5 % and
-- under, the connecting arcs looping while a join lasts. Everything else is still.
--
-- Engine: a tapered stroke over trimmed curves leaves stray marks (ENGINE.md), so every trimmed
-- stroke here is a single `A` arc or a polyline, and no stroke over curves is both tapered and
-- dashed (a dash cuts the stroke the way a trim does).
local M = {}

M.H = 30
M.W = { battery = 38, network = 34, volume = 34, bluetooth = 30, weather = 30, weather_temp = 70 }
M.SERIF = "P052"
M.OPTICAL = 0.145 -- letters.lua's measure: P052's figures sit 0.145 em above the line box's middle
M.LOW, M.CRITICAL = 20, 10 -- the owner's battery thresholds (percent, while draining)
M.DRY = 5 -- the pen runs dry at this and under
M.FAINT = 0.24 -- a part that is absent but expected: the arcs above the signal, the headband
M.SLOW = 1 -- stretches every duration this many times; a test config sets it for frame strips

local function ms(x) return math.max(1, math.floor(x * M.SLOW + 0.5)) end

-- ---------------------------------------------------------------------------------------------
-- State functions

local function find(list, pred)
    for _, v in ipairs(list or {}) do if pred(v) then return v end end
end

-- Battery. Kinds:
--   "none"      no system battery: the glyph hides
--   "charging"  state "charging"
--   "full"      state "fully_charged": on mains, full
--   "held"      on mains with nothing flowing: state "pending_charge" (a charge limit, a weak
--               charger or a thermal pause; also briefly at every plug-in), or a state that says
--               neither way ("unknown", "pending_discharge") while `power.on_battery` is false
--   "empty"     state "empty"
--   "critical"  draining at M.CRITICAL % and under (`dry` at M.DRY and under)
--   "low"       draining at M.LOW % and under
--   "level"     anything else
-- `alarm` is "critical" for critical, and for empty unless on mains; "low" for low. Draining is
-- the owner's rule: state "discharging" or "empty" (lib/util battery_is_draining), or any other
-- state while `power.on_battery` is true (UPower's OnBattery is the mains authority). So 14 % on
-- the charger never alarms. A missing percent claims no level and raises no alarm.
function M.battery_state(b, p)
    if type(b) ~= "table" or not b.present then return { kind = "none", level = 1 } end
    local pct = tonumber(b.percent)
    if pct then pct = math.max(0, math.min(100, pct)) end
    local level = (pct or 0) / 100
    local s = b.state
    local on_battery -- true, false, or nil when unknown
    if type(p) == "table" then on_battery = p.on_battery end
    if s == "charging" then return { kind = "charging", level = level } end
    if s == "fully_charged" then return { kind = "full", level = 1 } end
    if s == "pending_charge" then return { kind = "held", level = level } end
    if s == "empty" then return { kind = "empty", level = 0, alarm = on_battery ~= false and "critical" or nil } end
    local draining = s == "discharging" or on_battery == true
    if not draining and on_battery == false then return { kind = "held", level = level } end
    if draining and pct and pct <= M.CRITICAL then
        return { kind = "critical", level = level, alarm = "critical", dry = pct <= M.DRY }
    end
    if draining and pct and pct <= M.LOW then return { kind = "low", level = level, alarm = "low" } end
    return { kind = "level", level = level }
end

-- The owner's signal_tier: 95, 80 and 50 % split the four tiers.
function M.signal_tier(strength)
    local s = tonumber(strength) or 0
    return s >= 95 and 4 or s >= 80 and 3 or s >= 50 and 2 or 1
end

-- Network, first match wins:
--   "none"        no payload yet: the glyph hides
--   "ethernet"    the default route is wired (ssid == "Ethernet"), whatever the radios say: the
--                 owner's network_glyph checks it first, and a wired machine in airplane mode is
--                 still online
--   "hard"        the wlan radio is hard-blocked (a switch software cannot clear)
--   "airplane"    two or more radios, every one blocked (one blocked radio alone is that radio off)
--   "offline"     NetworkManager networking is off
--   "connecting"  a join this shell started (connecting_ssid), or an association still getting
--                 its address (an ssid, no default route, and no Wi-Fi device activated yet)
--   "wifi_off"    Wi-Fi hardware with its radio off (WirelessEnabled false or wlan soft-blocked)
--   "wifi"        joined to an ssid, with `tier` 1..4 from that device's strength. An activated
--                 device without the default route (a profile with never-default) counts as
--                 joined, so it never loops "connecting"
--   "link"        the default route some other way (no ssid): drawn as ethernet
--   "searching"   Wi-Fi on, joined to nothing: the empty fan
--   "offline"     anything else: no Wi-Fi hardware and no route
-- `vpn` rides on top of every kind: a saved VPN or WireGuard profile is active. NetworkManager
-- profiles only; a tunnel brought up outside it is invisible (ENGINE.md).
function M.network_state(n, r)
    if type(n) ~= "table" then return { kind = "none", vpn = false } end
    local radios = type(r) == "table" and r.radios or {}
    local wlan = find(radios, function(x) return x.kind == "wlan" end)
    local vpn = find(n.vpns, function(v) return v.active end) ~= nil
    local function out(kind, tier) return { kind = kind, vpn = vpn, tier = tier } end
    if n.ssid == "Ethernet" then return out("ethernet") end
    if wlan and wlan.hard_blocked then return out("hard") end
    if #radios >= 2 and not find(radios, function(x) return not (x.soft_blocked or x.hard_blocked) end) then
        return out("airplane")
    end
    if n.networking_enabled == false then return out("offline") end
    local devs = n.wifi_devices or {}
    local joined = find(devs, function(d) return d.connected end)
    if n.connecting_ssid or (n.ssid and not n.connected and not joined) then return out("connecting") end
    if n.wifi_present and (n.wifi_enabled == false or (wlan and wlan.soft_blocked)) then return out("wifi_off") end
    if n.ssid then
        local dev = find(devs, function(d) return d.ssid == n.ssid end) or joined or devs[1]
        return out("wifi", M.signal_tier(dev and dev.strength))
    end
    if n.connected then return out("link") end
    if n.wifi_present and n.wifi_enabled then return out("searching") end
    return out("offline")
end

-- Volume: the default sink (`active`). `kind` "headphones" when its port or form factor names a
-- headset, headphones or hands-free (the owner's audio hints, cut to the two pictures Ink draws),
-- else "speaker"; "none" (hidden) without a sink or before its volume is known.
-- `tier`: "muted", "zero" (< 1 %), "low" (< 33), "mid" (< 66), "high" (the owner's thresholds).
function M.volume_state(a)
    local sink = type(a) == "table" and find(a.sinks, function(d) return d.active end)
    if not sink or sink.volume == nil then return { kind = "none" } end
    local port, ff = sink.port or "", sink.form_factor or ""
    local head = port:find("head") or ff:find("head") or ff:find("hands%-free")
    local v = sink.volume
    local tier = sink.muted and "muted" or v < 1 and "zero" or v < 33 and "low" or v < 66 and "mid" or "high"
    return { kind = head and "headphones" or "speaker", tier = tier, level = math.max(0, math.min(1, v / 100)) }
end

-- Bluetooth: "none" (no adapter or no bluetoothd: hidden), "off" (adapter unpowered or its radio
-- blocked), "connected" (a paired device connected), "on".
function M.bluetooth_state(bt, r)
    if type(bt) ~= "table" or not bt.available then return { kind = "none" } end
    local radio = type(r) == "table" and find(r.radios, function(x) return x.kind == "bluetooth" end)
    if not bt.enabled or (radio and (radio.soft_blocked or radio.hard_blocked)) then return { kind = "off" } end
    if #(bt.connected_devices or {}) > 0 then return { kind = "connected" } end
    return { kind = "on" }
end

-- Weather from Open-Meteo's current_weather (weathercode, is_day, temperature), mapped as the
-- owner's lib/weather.lua maps WMO codes: 0 and 1 clear (night when is_day is 0), 2 and 3 clouds,
-- 45 and 48 fog, 51 to 65 and 80 to 82 rain, freezing kinds and 71 to 86 snow, 95 to 99 storm,
-- anything else clouds. No code yet: "none", hidden.
function M.weather_state(code, is_day, temp)
    local n = tonumber(code)
    if n == nil then return { kind = "none" } end
    local c = math.floor(n)
    local kind
    if c == 0 or c == 1 then kind = (is_day == 0 or is_day == false) and "clear_night" or "clear_day"
    elseif c == 2 or c == 3 then kind = "clouds"
    elseif c == 45 or c == 48 then kind = "fog"
    elseif c == 56 or c == 57 or c == 66 or c == 67 or (c >= 71 and c <= 77) or c == 85 or c == 86 then kind = "snow"
    elseif (c >= 51 and c <= 65) or (c >= 80 and c <= 82) then kind = "rain"
    elseif c >= 95 and c <= 99 then kind = "storm"
    else kind = "clouds" end
    return { kind = kind, temp = tonumber(temp) }
end

-- The live states as signals, from the capabilities; "none" (hidden) until each has pushed. A
-- `computed` waits for every capability it reads, and `mantle.radio` stays nil for good on a
-- machine without rfkill, so the radio and power ride in as maps holding `{}` until they push.
function M.live()
    local none = { kind = "none" }
    local radio = mantle.radio:map(function(r) return r end, {})
    local power = mantle.power:map(function(p) return p end, {})
    return {
        battery = computed({ mantle.battery, power }, M.battery_state, none),
        network = computed({ mantle.network, radio }, M.network_state, none),
        volume = mantle.audio:map(M.volume_state, none),
        bluetooth = computed({ mantle.bluetooth, radio }, M.bluetooth_state, none),
    }
end

-- ---------------------------------------------------------------------------------------------
-- Drawing helpers

local function is_sig(x)
    local t = type(x)
    if t == "userdata" then return true end
    return t == "table" and getmetatable(x) ~= nil and type(x.map) == "function"
end
local function lift(x, f)
    if is_sig(x) then return x:map(f) end
    return f(x)
end
M.lift = lift

-- The roles each drawing binds: one signal per role per palette, shared by every glyph on it. A
-- plain palette table gives its values as they are.
local ROLES = { "pen", "body", "verm" }
local role_cache = setmetatable({}, { __mode = "k" })
local function roles(pal)
    if not is_sig(pal) then return pal end
    local R = role_cache[pal]
    if not R then
        R = {}
        for _, name in ipairs(ROLES) do R[name] = pal:map(function(p) return p[name] end) end
        role_cache[pal] = R
    end
    return R
end

local function Mv(x, y) return { op = "M", points = { x, y } } end
local function Ln(x, y) return { op = "L", points = { x, y } } end
local function Qd(a, b, x, y) return { op = "Q", points = { a, b, x, y } } end
local function Cb(a, b, c, d, x, y) return { op = "C", points = { a, b, c, d, x, y } } end
local function Ar(cx, cy, r, s, sw) return { op = "A", points = { cx, cy, r, s, sw } } end
local function Zz() return { op = "Z", points = {} } end
local function poly(pts, closed)
    local c = { Mv(pts[1][1], pts[1][2]) }
    for i = 2, #pts do c[#c + 1] = Ln(pts[i][1], pts[i][2]) end
    if closed then c[#c + 1] = Zz() end
    return c
end
local function disc(cx, cy, r) return { Ar(cx, cy, r, 0, 360), Zz() } end

-- A path in a 30 px box: a pen stroke unless `fill` alone is given. 40 px wide, because a path is
-- cut at its own box and the cell's nub reaches x 37.
local function P(t)
    t.width, t.height = t.width or 40, t.height or 30
    if t.stroke then
        t.stroke_cap = t.stroke_cap or "round"
        t.stroke_join = t.stroke_join or "round"
        t.stroke_width = t.stroke_width or 2
    end
    return path(t)
end

-- A pen stroke over other paper: the same stroke in the ink's body underneath, `k` px wider on
-- each side, so it cuts what it crosses. Extra properties (trims, animate) go to both; the
-- keyline takes no taper.
local function keyed(cmds, R, sw, k, extra)
    local under = { commands = cmds, stroke = R.body, stroke_width = sw + 2 * k }
    local over = { commands = cmds, stroke = R.pen, stroke_width = sw }
    for key, v in pairs(extra or {}) do under[key], over[key] = v, v end
    under.taper_start, under.taper_end = nil, nil
    return { P(under), P(over) }
end

-- A smooth curve through points (Catmull-Rom as cubics).
local function smooth(pts, closed)
    local c = { Mv(pts[1][1], pts[1][2]) }
    local n = #pts
    local function at(i)
        if closed then return pts[(i - 1) % n + 1] end
        return pts[math.max(1, math.min(n, i))]
    end
    local last = closed and n or n - 1
    for i = 1, last do
        local p0, p1, p2, p3 = at(i - 1), at(i), at(i + 1), at(i + 2)
        c[#c + 1] = Cb(p1[1] + (p2[1] - p0[1]) / 6, p1[2] + (p2[2] - p0[2]) / 6,
            p2[1] - (p3[1] - p1[1]) / 6, p2[2] - (p3[2] - p1[2]) / 6, p2[1], p2[2])
    end
    if closed then c[#c + 1] = Zz() end
    return c
end

local function hash(i, s)
    local x = math.sin(i * 12.9898 + (s or 0) * 78.233) * 43758.5453
    return x - math.floor(x)
end

-- A rounded rectangle drawn by hand: clockwise from just right of its top-left corner, once
-- round and `over` px past the start, wandering `amp` px and drifting out `drift` px, so the pen's
-- end lies just outside where it landed.
local function hand_rrect(x0, y0, x1, y1, r, seed, o)
    o = o or {}
    local amp, drift, over, step = o.amp or 0.22, o.drift or 0.55, o.over or 4.5, o.step or 2.4
    local pieces = {}
    local function line(ax, ay, bx, by, nx, ny)
        local len = math.sqrt((bx - ax) ^ 2 + (by - ay) ^ 2)
        pieces[#pieces + 1] = { len = len, at = function(t) return ax + (bx - ax) * t, ay + (by - ay) * t, nx, ny end }
    end
    local function corner(cx, cy, a0)
        pieces[#pieces + 1] = { len = math.pi * r / 2, at = function(t)
            local a = math.rad(a0 + 90 * t)
            return cx + r * math.cos(a), cy + r * math.sin(a), math.cos(a), math.sin(a)
        end }
    end
    line(x0 + r, y0, x1 - r, y0, 0, -1)
    corner(x1 - r, y0 + r, -90)
    line(x1, y0 + r, x1, y1 - r, 1, 0)
    corner(x1 - r, y1 - r, 0)
    line(x1 - r, y1, x0 + r, y1, 0, 1)
    corner(x0 + r, y1 - r, 90)
    line(x0, y1 - r, x0, y0 + r, -1, 0)
    corner(x0 + r, y0 + r, 180)
    local total = 0
    for _, p in ipairs(pieces) do total = total + p.len end
    local function pos(s)
        s = s % total
        for _, p in ipairs(pieces) do
            if s <= p.len then return p.at(p.len > 0 and s / p.len or 0) end
            s = s - p.len
        end
        return pieces[#pieces].at(1)
    end
    local s0, L = o.start or 2.5, total + over
    local n = math.max(8, math.floor(L / step))
    local ph1, ph2 = hash(seed, 1) * 6.283, hash(seed, 2) * 6.283
    local pts = {}
    for i = 0, n do
        local u = i / n
        local x, y, nx, ny = pos(s0 + L * u)
        local w = 6.283 * (s0 + L * u) / total
        local j = amp * (0.7 * math.sin(2 * w + ph1) + 0.3 * math.sin(3 * w + ph2)) + drift * u
        pts[#pts + 1] = { x + nx * j, y + ny * j }
    end
    return smooth(pts)
end

-- A rounded rectangle as exact path commands (closed).
local function rrect(x0, y0, x1, y1, r)
    return { Mv(x0 + r, y0), Ln(x1 - r, y0), Ar(x1 - r, y0 + r, r, -90, 90), Ln(x1, y1 - r), Ar(x1 - r, y1 - r, r, 0, 90),
        Ln(x0 + r, y1), Ar(x0 + r, y1 - r, r, 90, 90), Ln(x0, y0 + r), Ar(x0 + r, y0 + r, r, 180, 90), Zz() }
end

-- Keyframes: `v0` then { value, ms, easing } segments, every duration stretched by M.SLOW.
local function seq(v0, segs, extra)
    local f = { v0 }
    for i, s in ipairs(segs) do f[i + 1] = { value = s[1], duration = ms(s[2]), easing = s[3] or "linear" } end
    local e = { keyframes = f, duration = ms(100) }
    for k, v in pairs(extra or {}) do e[k] = v end
    return e
end

-- `fade` on every colour `node` and its children paint (nodes are plain tables until the engine
-- reads them). An animate table is copied, since keyed() shares one between two paths.
local COLOURS = { "background", "border_color", "fill", "stroke", "foreground" }
local function tint(node, fade)
    if type(node) ~= "table" or is_sig(node) then return end
    local a
    for _, k in ipairs(COLOURS) do
        if node[k] ~= nil then
            if not a then
                a = {}
                if type(node.animate) == "table" and not is_sig(node.animate) then
                    for key, v in pairs(node.animate) do a[key] = v end
                end
            end
            a[k] = fade
        end
    end
    if a then node.animate = a end
    if type(node.children) == "table" and not is_sig(node.children) then
        for _, c in ipairs(node.children) do tint(c, fade) end
    end
end

-- The glyph's box: `w` x 30 with the state's children, hidden while the state is nil or its kind
-- is "none". Any `size` but 30 scales the whole drawing from the box's top-left.
local function glyph(w, st, o, build)
    local node = rect { width = w, height = M.H, children = lift(st, function(s)
        if not s or s.kind == "none" then return {} end
        local kids = build(s)
        if o.fade then for _, k in ipairs(kids) do tint(k, o.fade) end end
        return kids
    end) }
    local size = o.size or M.H
    if size ~= M.H then
        local k = size / M.H
        node = rect { width = w * k, height = size, children = {
            rect { width = w, height = M.H, scale = k, origin = { x = 0, y = 0 }, children = { node } } } }
    end
    node.visible = lift(st, function(s) return s ~= nil and s.kind ~= "none" end)
    return node
end

local function adder(kids)
    return function(list) for _, n in ipairs(list) do kids[#kids + 1] = n end end
end

-- ---------------------------------------------------------------------------------------------
-- Battery

-- The cell: one pen stroke round a 30 x 17 rounded box, overlapping at the top left, a short heavy
-- nub, the charge a paper level from the left.
local CELL = { x0 = 2, y0 = 6.4, x1 = 32, y1 = 23.6, r = 4.5 }
CELL.fx, CELL.fy, CELL.fw, CELL.fh = 5.6, 10, 22.8, 10 -- the level's box at full
local CELL_PATH = hand_rrect(CELL.x0, CELL.y0, CELL.x1, CELL.y1, CELL.r, 3)

-- The pen running dry: an uneven dash, as a nib skipping.
local DRY = { 6.5, 1.7, 2.4, 2.3, 8.5, 1.5, 3.2, 2.8, 5, 1.9 }

-- The bolt, keylined so it reads over the level and over the empty body. It writes itself in from
-- its top (420 ms) once, as charging starts. A polyline, so its trim leaves no stray marks.
local function bolt(R, cx, cy)
    local cmds = poly({ { cx + 2.6, cy - 6.8 }, { cx - 2.8, cy + 0.6 }, { cx + 2.8, cy - 0.6 }, { cx - 2.6, cy + 6.8 } })
    return keyed(cmds, R, 2, 1.5, { trim_end = 1, animate = { trim_end = seq(0, { { 0, 60 }, { 1, 420, "in_out_sine" } }) } })
end

-- On mains with nothing flowing (full, held): two prongs where the nub is, a plug.
local function prongs(R, cy)
    return { P { commands = { Mv(33.3, cy - 2.6), Ln(36.9, cy - 2.6), Mv(33.3, cy + 2.6), Ln(36.9, cy + 2.6) }, stroke = R.pen, stroke_width = 1.9 } }
end

local function cell(s, R, o)
    local kind, level = s.kind, s.level or 0
    local kids = {}
    local add = adder(kids)
    -- At M.DRY and under the pen runs dry, unless `o.dry` is false: the outline skips and the
    -- level shivers once a beat.
    local dry = kind == "critical" and s.dry and o.dry ~= false
    local skip = dry or kind == "empty"
    local pen = s.alarm == "critical" and R.verm or R.pen
    -- A dashed outline takes no taper: each dash would be a tapered run over curves (ENGINE.md).
    add({ P { commands = CELL_PATH, stroke = pen, taper_start = skip and 0 or 1.5, taper_end = skip and 0 or 5,
        stroke_dash = skip and DRY or nil, opacity = kind == "empty" and 0.7 or (dry and 0.9 or 1) } })
    if kind == "full" or kind == "held" then
        add(prongs(R, 15))
    else
        add({ P { commands = { Mv(34.9, 12.4), Ln(34.9, 17.6) }, stroke = pen, stroke_width = 2.6,
            opacity = kind == "empty" and 0.7 or 1 } })
    end
    if kind ~= "empty" then
        local w = math.max(level > 0 and 3 or 0, CELL.fw * level)
        local fill = rect { width = w, height = CELL.fh, radius = 2, background = pen,
            translate = { x = CELL.fx, y = CELL.fy }, origin = { x = 0, y = 0.5 }, scale = { x = 1, y = 1 } }
        if dry then
            fill.animate = { scale = seq({ x = 1, y = 1 }, { { { x = 1.9, y = 1 }, 70, "out_quad" }, { { x = 0.55, y = 1 }, 80, "in_out_sine" },
                { { x = 1.6, y = 1 }, 80, "in_out_sine" }, { { x = 0.75, y = 1 }, 80, "in_out_sine" }, { { x = 1.25, y = 1 }, 90, "in_out_sine" },
                { { x = 1, y = 1 }, 110, "out_quad" } }, { run = o.beat }) }
        end
        add({ fill })
    end
    if kind == "charging" then add(bolt(R, 17, 15)) end
    return kids
end

-- The battery glyph, M.W.battery (38) px wide.
function M.battery(st, pal, o)
    o = o or {}
    local R = roles(pal)
    return glyph(M.W.battery, st, o, function(s) return cell(s, R, o) end)
end

-- ---------------------------------------------------------------------------------------------
-- Network

local WF = { cx = 17, cy = 24.4, r = { 6.6, 12.2, 17.8 }, a0 = -140, sweep = 100 }

local function arc(i) return { Ar(WF.cx, WF.cy, WF.r[i], WF.a0, WF.sweep) } end

local function strike(R, x0, y0, x1, y1)
    return keyed({ Mv(x0, y0), Ln(x1, y1) }, R, 2, 1.6, { taper_end = 3 })
end

-- A small padlock on a body-coloured plate, bottom right: the VPN.
local function padlock(R, x, y)
    return {
        rect { width = 11, height = 12.5, radius = 3.5, background = R.body, translate = { x = x - 5.5, y = y - 7.5 } },
        P { commands = { Ar(x, y - 1.6, 2.4, 180, 180) }, stroke = R.pen, stroke_width = 1.5, stroke_cap = "butt" },
        P { commands = rrect(x - 3.6, y - 1.6, x + 3.6, y + 3.6, 1.2), fill = R.pen },
    }
end

-- A hardware switch, off, on a body-coloured plate: the radio is blocked by a switch.
local function switch_off(R, x, y)
    return {
        rect { width = 17, height = 11, radius = 5.5, background = R.body, translate = { x = x - 8.5, y = y - 5.5 } },
        P { commands = rrect(x - 6.2, y - 3.3, x + 6.2, y + 3.3, 3.3), stroke = R.pen, stroke_width = 1.4 },
        P { commands = disc(x - 3, y, 1.9), fill = R.pen },
    }
end

local function wifi_arcs(R, lit)
    local kids = {}
    for i = 1, 3 do
        kids[#kids + 1] = P { commands = arc(i), stroke = R.pen, opacity = (i <= lit) and 1 or M.FAINT }
    end
    return kids
end

local function plane(R)
    local c = poly({ { 16.6, 11 }, { 26.6, 17.2 }, { 26.6, 19.6 }, { 16.6, 16.6 }, { 16.6, 21.8 }, { 19.8, 24.4 }, { 19.8, 26.4 },
        { 15, 25 }, { 10.2, 26.4 }, { 10.2, 24.4 }, { 13.4, 21.8 }, { 13.4, 16.6 }, { 3.4, 19.6 }, { 3.4, 17.2 }, { 13.4, 11 }, { 13.4, 6.2 } })
    c[#c + 1] = Cb(13.4, 4.2, 14, 2.8, 15, 2.8)
    c[#c + 1] = Cb(16, 2.8, 16.6, 4.2, 16.6, 6.2)
    c[#c + 1] = Zz()
    return { P { commands = c, fill = R.pen, stroke = R.pen, stroke_width = 0.8 } }
end

local function ethernet(R)
    return {
        P { commands = poly({ { 7.4, 7.2 }, { 22.6, 7.2 }, { 22.6, 19.8 }, { 18.8, 19.8 }, { 18.8, 23.6 }, { 11.2, 23.6 }, { 11.2, 19.8 }, { 7.4, 19.8 } }, true),
            stroke = R.pen },
        P { commands = { Mv(11.6, 10.6), Ln(11.6, 13.4), Mv(15, 10.6), Ln(15, 13.4), Mv(18.4, 10.6), Ln(18.4, 13.4) }, stroke = R.pen, stroke_width = 1.6 },
    }
end

local function globe(R)
    return {
        P { commands = { Ar(15, 15, 8.6, 0, 360) }, stroke = R.pen, opacity = 0.5 },
        P { commands = { Mv(15, 6.4), Cb(10.5, 9.5, 10.5, 20.5, 15, 23.6), Mv(15, 6.4), Cb(19.5, 9.5, 19.5, 20.5, 15, 23.6),
            Mv(6.6, 15), Ln(23.4, 15) }, stroke = R.pen, stroke_width = 1.4, opacity = 0.5 },
    }
end

-- On, joined to nothing: the whole fan as an empty outline (the wedge the arcs would fill), no dot
-- and no arcs, so it cannot pass for tier 1 (the dot under three faint arcs). Against tier 1 in
-- the same pixels it differs 4 to 5 times as much as tier 2 does (rigs/glyphs/NOTES.md).
local function unjoined(R)
    local a0 = math.rad(WF.a0)
    local r3 = WF.r[3]
    return { P { commands = { Mv(WF.cx, WF.cy + 0.6), Ln(WF.cx + r3 * math.cos(a0), WF.cy + r3 * math.sin(a0)),
        Ar(WF.cx, WF.cy, r3, WF.a0, WF.sweep), Zz() }, stroke = R.pen, stroke_width = 1.6 } }
end

local function network(s, R)
    local k, kids = s.kind, {}
    local add = adder(kids)
    if k == "wifi" then
        add({ P { commands = disc(WF.cx, WF.cy, 2.1), fill = R.pen } })
        add(wifi_arcs(R, (s.tier or 1) - 1))
    elseif k == "searching" then
        add(unjoined(R))
    elseif k == "connecting" then
        add({ P { commands = disc(WF.cx, WF.cy, 2.1), fill = R.pen } })
        add(wifi_arcs(R, 0))
        -- Each arc writes itself in turn, left to right, then the three lift together; a 1.5 s
        -- loop from the state's arrival. Single `A` arcs, so the tapered trim draws clean.
        for i = 1, 3 do
            local t0 = 120 + (i - 1) * 230
            add({ P { commands = arc(i), stroke = R.pen, taper_end = 2.5, trim_end = 0,
                animate = {
                    trim_end = seq(0, { { 0, t0 }, { 1, 300, "out_quad" }, { 1, 1500 - t0 - 300 } }, { loops = "infinite" }),
                    opacity = seq(1, { { 1, 1160 }, { 0, 200, "in_quad" }, { 0, 140 } }, { loops = "infinite" }),
                } } })
        end
    elseif k == "wifi_off" or k == "hard" then
        add(wifi_arcs(R, 0))
        add(strike(R, 7.4, 26.2, 27.2, 5.6))
        if k == "hard" then add(switch_off(R, 26.6, 24.6)) end
    elseif k == "airplane" then
        add(plane(R))
    elseif k == "ethernet" or k == "link" then
        add(ethernet(R))
    elseif k == "offline" then
        add(globe(R))
        add(strike(R, 7.6, 25, 24.6, 5.6))
    end
    if s.vpn and k ~= "airplane" and k ~= "hard" then add(padlock(R, 28.4, 23.2)) end
    return kids
end

-- The network glyph, M.W.network (34) px wide.
function M.network(st, pal, o)
    o = o or {}
    local R = roles(pal)
    return glyph(M.W.network, st, o, function(s) return network(s, R) end)
end

-- ---------------------------------------------------------------------------------------------
-- Volume

local SPK = { cx = 15.6, cy = 15, r = { 6, 11, 16 }, a0 = -50, sweep = 100 }
local CONE = poly({ { 2.4, 10.8 }, { 8, 10.8 }, { 14.6, 4.4 }, { 14.6, 25.6 }, { 8, 19.2 }, { 2.4, 19.2 } }, true)
local HP = { cx = 17, cy = 16.4, r = 9.6 }

local function cross(R, cx, cy, h)
    return { P { commands = { Mv(cx - h, cy - h), Ln(cx + h, cy + h), Mv(cx + h, cy - h), Ln(cx - h, cy + h) }, stroke = R.pen } }
end

-- A speaker, or headphones when the sink is a headset or the headphone jack. The level is the
-- arcs (speaker) or how much of the headband is inked; muted is a cross.
local function volume(s, R)
    local kids = {}
    local add = adder(kids)
    local muted = s.tier == "muted"
    if s.kind == "headphones" then
        local band = { Ar(HP.cx, HP.cy, HP.r, 180, 180) }
        local xl, xr = HP.cx - HP.r, HP.cx + HP.r
        add({ P { commands = band, stroke = R.pen, opacity = M.FAINT } })
        if not muted and s.level > 0.005 then
            -- One `A` arc, trimmed, untapered.
            add({ P { commands = band, stroke = R.pen, trim_end = math.max(0.06, s.level),
                animate = { trim_end = { duration = ms(260), easing = "out_cubic" } } } })
        end
        for _, x in ipairs({ xl, xr }) do
            add({ P { commands = rrect(x - 2.7, HP.cy - 0.6, x + 2.7, HP.cy + 8.6, 2.2), fill = R.pen,
                opacity = muted and 0.45 or 1 } })
        end
        if muted then add(cross(R, HP.cx, HP.cy + 4.6, 2.6)) end
    else
        add({ P { commands = CONE, fill = R.pen, stroke = R.pen, stroke_width = 1.4 } })
        if muted then
            add(cross(R, 24.2, 15, 3.6))
        else
            local lit = ({ zero = 0, low = 1, mid = 2, high = 3 })[s.tier] or 0
            for i = 1, 3 do
                add({ P { commands = { Ar(SPK.cx, SPK.cy, SPK.r[i], SPK.a0, SPK.sweep) }, stroke = R.pen,
                    opacity = i <= lit and 1 or M.FAINT } })
            end
        end
    end
    return kids
end

-- The volume glyph, M.W.volume (34) px wide.
function M.volume(st, pal, o)
    o = o or {}
    local R = roles(pal)
    return glyph(M.W.volume, st, o, function(s) return volume(s, R) end)
end

-- ---------------------------------------------------------------------------------------------
-- Bluetooth

local RUNE = poly({ { 9.6, 10.2 }, { 20.4, 19.8 }, { 15, 24.8 }, { 15, 5.2 }, { 20.4, 10.2 }, { 9.6, 19.8 } })

-- The rune; off is faint and struck, as Wi-Fi off is; connected has a dot each side.
local function bluetooth(s, R)
    local kids = {}
    if s.kind == "off" then
        kids[1] = P { commands = RUNE, stroke = R.pen, opacity = 0.42 }
        for _, n in ipairs(strike(R, 7.6, 25.4, 23.6, 4.8)) do kids[#kids + 1] = n end
    else
        kids[1] = P { commands = RUNE, stroke = R.pen, taper_start = 1.5, taper_end = 2 }
        if s.kind == "connected" then
            kids[2] = P { commands = disc(4.6, 15, 1.7), fill = R.pen }
            kids[3] = P { commands = disc(25.4, 15, 1.7), fill = R.pen }
        end
    end
    return kids
end

-- The Bluetooth glyph, M.W.bluetooth (30) px wide.
function M.bluetooth(st, pal, o)
    o = o or {}
    local R = roles(pal)
    return glyph(M.W.bluetooth, st, o, function(s) return bluetooth(s, R) end)
end

-- ---------------------------------------------------------------------------------------------
-- Weather

---@diagnostic disable-next-line: deprecated
local atan2 = math.atan2 or function(y, x) return math.atan(y, x) end
local function deg(a) return a * 180 / math.pi end
-- The upper meeting point of two circles.
local function meet(c1, c2)
    local dx, dy = c2[1] - c1[1], c2[2] - c1[2]
    local d = math.sqrt(dx * dx + dy * dy)
    local a = (c1[3] ^ 2 - c2[3] ^ 2 + d * d) / (2 * d)
    local h = math.sqrt(math.max(0, c1[3] ^ 2 - a * a))
    local mx, my = c1[1] + a * dx / d, c1[2] + a * dy / d
    local p1 = { mx + h * dy / d, my - h * dx / d }
    local p2 = { mx - h * dy / d, my + h * dx / d }
    return p1[2] < p2[2] and p1 or p2
end
local function ang(c, p) return deg(atan2(p[2] - c[2], p[1] - c[1])) end
local function pos_sweep(a0, a1) return (a1 - a0) % 360 end

-- A cloud's outline: three bumps over a flat base, centred on (cx, cy), scaled by k.
local function cloud(cx, cy, k)
    local Lc = { cx - 6.2 * k, cy + 2.6 * k, 4.3 * k }
    local Tc = { cx + 0.4 * k, cy - 1.6 * k, 6 * k }
    local Rc = { cx + 6.6 * k, cy + 1.9 * k, 4.8 * k }
    local plt, ptr = meet(Lc, Tc), meet(Tc, Rc)
    return {
        Ar(Lc[1], Lc[2], Lc[3], 90, pos_sweep(90, ang(Lc, plt))),
        Ar(Tc[1], Tc[2], Tc[3], ang(Tc, plt), pos_sweep(ang(Tc, plt), ang(Tc, ptr))),
        Ar(Rc[1], Rc[2], Rc[3], ang(Rc, ptr), pos_sweep(ang(Rc, ptr), 90)),
        Zz(),
    }
end

-- A crescent: the disc (c1) less the disc (c2) that bites it.
local function crescent(c1, c2)
    local dx, dy = c2[1] - c1[1], c2[2] - c1[2]
    local d = math.sqrt(dx * dx + dy * dy)
    local th = deg(atan2(dy, dx))
    local a = (c1[3] ^ 2 - c2[3] ^ 2 + d * d) / (2 * d)
    local phi = deg(math.acos(math.max(-1, math.min(1, a / c1[3]))))
    local s0 = th + phi
    local sweep = 360 - 2 * phi
    local pend = { c1[1] + c1[3] * math.cos(math.rad(s0 + sweep)), c1[2] + c1[3] * math.sin(math.rad(s0 + sweep)) }
    local pstart = { c1[1] + c1[3] * math.cos(math.rad(s0)), c1[2] + c1[3] * math.sin(math.rad(s0)) }
    local b0, b1 = ang(c2, pend), ang(c2, pstart)
    -- Back along c2 through the side that faces c1.
    local face = th + 180
    local neg = -((b0 - b1) % 360)
    local mid = b0 + neg / 2
    local diff = math.abs(((mid - face + 180) % 360) - 180)
    local back = diff < 90 and neg or (neg + 360)
    return { Ar(c1[1], c1[2], c1[3], s0, sweep), Ar(c2[1], c2[2], c2[3], b0, back), Zz() }
end

local function sun(R)
    local rays = {}
    for i = 0, 7 do
        local a = math.rad(i * 45 - 90 + 8)
        local r0, r1 = 7.1, 9.9 - (i % 2) * 0.9
        rays[#rays + 1] = Mv(15 + r0 * math.cos(a), 15 + r0 * math.sin(a))
        rays[#rays + 1] = Ln(15 + r1 * math.cos(a), 15 + r1 * math.sin(a))
    end
    return { P { commands = disc(15, 15, 4.4), fill = R.pen }, P { commands = rays, stroke = R.pen, stroke_width = 1.8 } }
end

local MOON = crescent({ 14, 16, 8.4 }, { 19.2, 11.6, 7.2 })

local function moon(R)
    return {
        P { commands = MOON, fill = R.pen },
        P { commands = { Mv(23.6, 3.8), Ln(23.6, 8.6), Mv(21.2, 6.2), Ln(26, 6.2) }, stroke = R.pen, stroke_width = 1.3 },
    }
end

local STORM = poly({ { 16.6, 18.4 }, { 12.2, 24 }, { 15.2, 24 }, { 13.6, 28.6 }, { 19, 22.2 }, { 15.9, 22.2 }, { 17.8, 18.4 } }, true)

-- The temperature in P052, its figures on the box's centre line (letters.lua's optical drop).
local function temperature(content, x, size, colour)
    local w, h = 40, size * 1.6
    return rect { width = w, height = h, translate = { x = x, y = M.H / 2 - h / 2 },
        children = { text { content = content, font = M.SERIF, font_size = size, letter_spacing = 0.4, foreground = colour,
            width = w, text_align = "start", align_v = "center", translate = { x = 0, y = size * M.OPTICAL } } } }
end

local function weather(s, R, o)
    local k, kids = s.kind, {}
    local add = adder(kids)
    if k == "clear_day" then add(sun(R))
    elseif k == "clear_night" then add(moon(R))
    elseif k == "clouds" then add({ P { commands = cloud(15, 15.4, 1.06), stroke = R.pen } })
    elseif k == "fog" then
        add({ P { commands = { Mv(5.6, 9.6), Qd(10, 8.2, 14.4, 9.6), Qd(18.8, 11, 23.2, 9.6) }, stroke = R.pen, taper_end = 3 },
            P { commands = { Mv(7.6, 15), Qd(12, 13.6, 16.4, 15), Qd(20.8, 16.4, 25.2, 15) }, stroke = R.pen, taper_end = 3 },
            P { commands = { Mv(5, 20.4), Qd(9.2, 19, 13.4, 20.4), Qd(17.6, 21.8, 21.8, 20.4) }, stroke = R.pen, taper_end = 3 } })
    else
        add({ P { commands = cloud(15, 10.6, 0.86), stroke = R.pen } })
        if k == "rain" then
            add({ P { commands = { Mv(10.6, 20), Ln(9, 25), Mv(15.6, 20), Ln(14, 25), Mv(20.6, 20), Ln(19, 25) }, stroke = R.pen, stroke_width = 1.8, taper_end = 2.5 } })
        elseif k == "snow" then
            add({ P { commands = disc(10.4, 21.6, 1.4), fill = R.pen }, P { commands = disc(15.4, 25.4, 1.4), fill = R.pen },
                P { commands = disc(20.4, 21.6, 1.4), fill = R.pen } })
        elseif k == "storm" then
            add({ P { commands = STORM, fill = R.pen, stroke = R.pen, stroke_width = 0.8 } })
        end
    end
    if o.temp and s.temp then
        local t = string.format("%d°", math.floor(s.temp + 0.5)):gsub("^%-", "−")
        add({ temperature(t, 31, 19, R.pen) })
    end
    return kids
end

-- The weather glyph, M.W.weather (30) px wide, or M.W.weather_temp (70) with `o.temp`.
function M.weather(st, pal, o)
    o = o or {}
    local R = roles(pal)
    return glyph(o.temp and M.W.weather_temp or M.W.weather, st, o, function(s) return weather(s, R, o) end)
end

-- The drawing kit, for marks drawn elsewhere in the same family (shell/marks.lua): the path
-- helpers, the role cache, the glyph box (with `fade` on every colour), keyframes and the
-- temperature's lettering.
M.kit = { P = P, Mv = Mv, Ln = Ln, Qd = Qd, Cb = Cb, Ar = Ar, Zz = Zz, poly = poly, disc = disc, rrect = rrect,
    keyed = keyed, roles = roles, glyph = glyph, seq = seq, temperature = temperature, lift = lift }

return M
