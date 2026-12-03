-- The OSD: volume, brightness and the keyboard layout, as a small card that blooms from the status
-- glyphs (quick settings' anchor) for a moment after each real change, then dries back. Volume and
-- brightness show their glyph and the controls' slider (lib/controls.lua, its look pinned at rest:
-- the card takes no input); the layout shows its name beside a key with its first letters.
--
-- Only a change shows it. Each source is watched with `on_change(current, previous)` and ignores
-- learned state: a first push (no previous), a new default output, a sink's first volume report,
-- and the layout's first name (it starts as "") or a configuration with one layout. A reload closes
-- the card (its `pulse` is rebuilt closed), and a change made from quick settings, which shows the
-- volume already, doesn't open it.
--
-- `mantle call osd KIND VALUE` (volume 0..100, brightness 0..100, layout NAME) enters through the
-- same function the watchers call, for tests: a bed must never change the machine's volume or
-- backlight.
local G = require("lib.geom")
local Pal = require("lib.palette")
local Pen = require("lib.pen")
local Gl = require("lib.glyphs")
local C = require("lib.controls")
local Lt = require("letters")
local P = require("popups")
local M = {}

M.W, M.H = 320, 80
M.SHOW_MS = 1600
local PEN, FADE = Lt.PEN, Pal.fade

-- The last change worth showing; `n` makes each write differ.
local osd = state("osd", { kind = "", value = 0, n = 0 })

-- Show `kind` ("volume", "brightness" or "layout") with `value` (0..1, or the layout's name) and,
-- for volume, its glyph state (Gl.volume_state).
function M.show(kind, value, glyph)
    local last = osd:get() or {}
    osd:set({ kind = kind, value = value, glyph = glyph, n = (last.n or 0) + 1 })
end

local function sink(a)
    for _, d in ipairs((a and a.sinks) or {}) do if d.active then return d end end
end

mantle.audio:on_change(function(a, prev)
    local s, b = sink(a), sink(prev)
    if not (s and b) or s.id ~= b.id or s.volume == nil or b.volume == nil then return end
    if s.volume ~= b.volume or s.muted ~= b.muted then
        M.show("volume", s.muted and 0 or math.min(1, s.volume / 100), Gl.volume_state(a))
    end
end)
mantle.brightness:on_change(function(br, prev)
    if not (br and prev) or br.percent == nil or prev.percent == nil then return end
    if br.percent ~= prev.percent then M.show("brightness", br.percent / 100) end
end)
mantle.keyboard:on_change(function(k, prev)
    if not (k and prev) or (k.layout_count or 0) < 2 then return end
    if prev.active_layout ~= "" and k.active_layout ~= "" and k.active_layout ~= prev.active_layout then
        M.show("layout", k.active_layout)
    end
end)

action("osd", function(kind, v)
    if kind == "volume" then
        local x = math.max(0, math.min(1, (tonumber(v) or 50) / 100))
        M.show("volume", x, { kind = "speaker", tier = x < 0.01 and "zero" or x < 0.33 and "low" or x < 0.66 and "mid" or "high", level = x })
    elseif kind == "brightness" then
        M.show("brightness", math.max(0, math.min(1, (tonumber(v) or 50) / 100)))
    elseif kind == "layout" then
        M.show("layout", tostring(v or "English (US)"))
    end
    return osd:get()
end)

-- A sun in the pen: a ring and eight short rays, in a 30 px box.
local function sun()
    local cmds = { { op = "A", points = { 15, 15, 5.4, 0, 360 } } }
    for i = 0, 7 do
        local a = math.rad(i * 45 - 90)
        cmds[#cmds + 1] = { op = "M", points = { 15 + 9 * math.cos(a), 15 + 9 * math.sin(a) } }
        cmds[#cmds + 1] = { op = "L", points = { 15 + 12.2 * math.cos(a), 15 + 12.2 * math.sin(a) } }
    end
    return path { width = 30, height = 30, commands = cmds, stroke = PEN, stroke_width = 2, stroke_cap = "round",
        animate = { stroke = FADE } }
end

-- A key with the layout's first two letters ("En", "Ar").
local function key(name)
    return rect { width = 34, height = 30, children = {
        rect { width = 32, height = 26, translate = { x = 1, y = 2 }, radius = 6, border_width = 1.8, border_color = PEN,
            animate = { border_color = FADE } },
        Pen.label(Lt.pal, name:map(function(s) return (s:match("%a+") or "?"):sub(1, 2):upper() end), 17, 15, 14,
            { align = "center", width = 30, spacing = 0.4 }),
    } }
end

-- o: { edge (at rest), W, H, pal, fill, seen (shell.lua's I.seen), quiet_for (a signal: true while
-- the OSD must stay shut, e.g. quick settings open or a move under way) }. Returns the ink for the
-- goo, the lettering, whether it is open (a signal) and its card.
function M.build(o)
    local AN = G.anchors(o.edge, o.W, o.H)
    local c = G.card(o.edge, AN.qs[1], AN.qs[2], M.W, M.H, o.W, o.H, 0.5)
    local shown = pulse(osd, M.SHOW_MS)
    local open = computed({ shown, o.quiet_for, osd }, function(s, q, cur) return s and not q and (cur.kind or "") ~= "" end)
    local ink = P.bloom("osd", c, open, o.fill, o.seen)

    local kind = osd:map(function(s) return s.kind or "" end)
    local level = osd:map(function(s) return type(s.value) == "number" and s.value or 0 end)
    local name = osd:map(function(s) return type(s.value) == "string" and s.value or "" end)
    local vol_glyph = osd:map(function(s) return s.glyph or { kind = "speaker", tier = "mid", level = 0.5 } end)
    local function only(k) return kind:map(function(x) return x == k and 1 or 0 end) end
    local slider = C.slider { id = "osd-level", pal = Lt.pal, value = level, force = "rest", box = { x = 66, y = 16, w = 232, h = 48 } }
    local kids = {
        rect { width = 34, height = 30, translate = { x = 22, y = 25 }, opacity = only("volume"),
            children = { Gl.volume(vol_glyph, Lt.pal, { fade = Lt.GLYPH_FADE }) } },
        rect { width = 30, height = 30, translate = { x = 24, y = 25 }, opacity = only("brightness"), children = { sun() } },
        rect { width = 34, height = 30, translate = { x = 22, y = 25 }, opacity = only("layout"), children = { key(name) } },
        rect { width = M.W, height = M.H, opacity = kind:map(function(x) return x == "layout" and 0 or 1 end), children = { slider } },
        Pen.label(Lt.pal, name, 76, 40, 24, { italic = true, width = M.W - 96, opacity = only("layout") }),
    }
    local letters = P.letters("osd", open, { rect { width = M.W, height = M.H, translate = { x = c.x, y = c.y }, children = kids } })
    return ink, letters, open, c
end

return M
