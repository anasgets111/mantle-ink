-- Quick settings, from the status glyphs: the volume, the screen and the keyboard light as
-- sliders, airplane mode, quiet hours, keep awake and dark mode (scheme.lua) as switches, and three
-- rows that open the Wi-Fi, Bluetooth and sound pages, each with its glyph and what it is doing
-- now; then four rows, each with a ›, to the media, system, phone and updates cards
-- (cards/media.lua, stats.lua, phone.lua, updates.lua) with what each holds now. The battery sits by the title, and a gear
-- after it opens the settings window. Up and Down (with nothing focused) move the volume; Space
-- flips quiet hours, as before.
--
-- `quiet` is the shell's named state of that name: notifications read it (the notifications slice
-- turns it into do-not-disturb). Every call that changes the machine goes through Act.run.
local C = require("lib.controls")
local Gl = require("lib.glyphs")
local Act = require("lib.act")
local Lt = require("letters")
local K = require("cards.kit")
local M = {}

M.W, M.H = 420, 796
local PAGE_H = 44

local function sink(a) return K.find(a and a.sinks, function(d) return d.active end) end

function M.build(ctx)
    local c, open, blobs = K.card(ctx, "qs", M.W, M.H)
    local at = { x = c.x, y = c.y }
    local faces, hits, add = K.collector()
    hits[1] = K.swallow(c, open)
    local w = M.W
    local st = ctx.status

    faces[#faces + 1] = K.title("Settings", 40, 56)
    -- The gear after the title opens the settings window (setwin.lua), closing this card so the
    -- window gets the keyboard.
    add(C.glyph { id = "qs-gear", pal = K.pal, name = "Open the settings window", draw = require("setwin").gear,
        box = { x = 158, y = 36, w = 40, h = 40 }, at = at, visible = open,
        on_click = function() ctx.pop:set(""); require("setwin").open() end })
    faces[#faces + 1] = rect { width = 40, height = 30, translate = { x = w - 136, y = 41 }, hittable = false,
        children = { Gl.battery(st.battery, Lt.pal, { fade = Lt.GLYPH_FADE }) } }
    faces[#faces + 1] = K.text(mantle.battery:map(function(b)
        return b.present and string.format("%d %%", math.floor(b.percent + 0.5)) or ""
    end, ""), w - 40, 56, 20, { align = "end", width = 80, spacing = 0.4 })
    faces[#faces + 1] = K.rule(40, w - 40, 90)

    -- The volume: the default output's, 0 to 100 % (PipeWire allows 150; the slider stops at 100).
    local dev = mantle.audio:map(function(a) return sink(a) or false end, false)
    local vol, set_vol = K.echo("qs_vol", dev:map(function(d) return d and math.min(1, (d.volume or 0) / 100) or 0 end),
        function(v)
            local d = dev:get()
            if not d then return end
            local pct = math.floor(v * 100 + 0.5)
            Act.run("out.volume " .. pct, function() mantle.audio:set_volume(d.id, pct) end)
        end, { every = 90 })
    local function slider(id, label, value, set, y, here)
        local f, h = C.slider { id = id, pal = K.pal, value = value, on_change = set, label = label, label_w = 118, name = label,
            box = { x = 40, y = y, w = w - 80, h = 48 }, at = at, visible = here and K.both(open, here) or open }
        if here then
            add(K.when(here, f), h)
            faces[#faces + 1] = K.when(here:map(function(x) return not x end), K.text(label, 40, y + 24, 19, { opacity = 0.35,
                width = w - 80 }))
            faces[#faces + 1] = K.when(here:map(function(x) return not x end), K.text("none here", w - 40, y + 24, 16,
                { italic = true, align = "end", opacity = 0.35, width = 160 }))
        else
            add(f, h)
        end
    end
    slider("qs-vol", dev:map(function(d) return d and d.muted and "Muted" or "Volume" end), vol, set_vol, 104)

    -- The screen: never under 1 %, which turns many panels off.
    local bright_here = mantle.brightness:map(function(b) return b ~= nil end, false)
    local bright, set_bright = K.echo("qs_bright", mantle.brightness:map(function(b) return (b.percent or 0) / 100 end, 0),
        function(v)
            local pct = math.max(1, math.floor(v * 100 + 0.5))
            Act.run("brightness " .. pct, function() mantle.brightness:set(pct) end)
        end, { every = 90 })
    slider("qs-bright", "Screen", bright, set_bright, 152, bright_here)

    local kbd_here = mantle.keyboard:map(function(k) return k.backlight_percent ~= nil end, false)
    local kbd, set_kbd = K.echo("qs_kbd", mantle.keyboard:map(function(k) return (k.backlight_percent or 0) / 100 end, 0),
        function(v)
            local pct = math.floor(v * 100 + 0.5)
            Act.run("kbd.backlight " .. pct, function() mantle.keyboard:set_backlight(pct) end)
        end, { every = 90 })
    slider("qs-kbd", "Keyboard", kbd, set_kbd, 200, kbd_here)

    -- Airplane mode: every radio soft-blocked (rfkill). Without rfkill it stays off and does nothing.
    local radio = mantle.radio:map(function(r) return r end, false)
    local air, set_air = K.echo("qs_air", radio:map(function(r)
        if not r or #(r.radios or {}) == 0 then return false end
        for _, x in ipairs(r.radios) do if not x.soft_blocked then return false end end
        return true
    end), function(v) Act.run("airplane " .. tostring(v), function() mantle.radio:set_all_blocked(v) end) end)
    add(C.toggle { id = "qs-air", pal = K.pal, value = air, label = "Airplane mode", at = at, visible = open,
        box = { x = 40, y = 258, w = w - 80, h = 48 }, on_change = set_air })
    add(C.toggle { id = "qs-quiet", pal = K.pal, value = ctx.quiet, label = "Quiet hours", at = at, visible = open,
        box = { x = 40, y = 306, w = w - 80, h = 48 }, on_change = function(v) ctx.quiet:set(v) end })
    -- Keep awake (idle.lua): holds an idle inhibitor through Act.run.
    local Idle = require("idle")
    add(C.toggle { id = "qs-awake", pal = K.pal, value = Idle.awake, label = "Keep awake", at = at, visible = open,
        box = { x = 40, y = 354, w = w - 80, h = 48 }, on_change = Idle.set_awake })
    -- Dark mode (scheme.lua): the system's colour scheme; Ink's paper and portal apps follow it.
    local Scheme = require("scheme")
    add(C.toggle { id = "qs-dark", pal = K.pal, value = Scheme.dark, label = "Dark mode", at = at, visible = open,
        box = { x = 40, y = 402, w = w - 80, h = 48 }, on_change = Scheme.set_dark })
    faces[#faces + 1] = K.rule(40, w - 40, 464)

    -- The pages, each with the stroke's own glyph for it.
    local net_detail = mantle.network:map(function(n)
        if n.ssid == "Ethernet" then return "wired" end
        if not n.wifi_enabled then return "off" end
        if n.connecting_ssid then return "joining…" end
        return n.ssid and K.short(n.ssid, 16) or "not joined"
    end, "")
    local bt_detail = mantle.bluetooth:map(function(b)
        if not b.available then return "none" end
        if not b.enabled then return "off" end
        local d = (b.connected_devices or {})[1]
        if d then return K.short(d.name ~= "" and d.name or d.mac, 16) .. (#b.connected_devices > 1 and " +" or "") end
        return "on"
    end, "")
    local au_detail = dev:map(function(d) return d and K.short(d.name, 18) or "" end)
    local more = ctx.more or {}
    local function sig(x, d) if x == nil then return d end; return x end
    local pages = computed({ net_detail, bt_detail, au_detail, sig(more.media, ""), sig(more.stats, ""), sig(more.phone, ""),
        sig(more.updates, 0) }, function(a, b, s, md, sy, ph, upn)
        return { { text = "Wi-Fi", detail = a, page = "wifi" }, { text = "Bluetooth", detail = b, page = "bt" },
            { text = "Sound", detail = s, page = "audio" },
            { text = "Media", detail = md, page = "media" }, { text = "System", detail = sy, page = "stats" },
            { text = "Phone", detail = ph, page = "phone" },
            { text = (upn or 0) > 0 and string.format("Updates (%d)", upn) or "Updates", detail = (upn or 0) > 0 and "" or "none",
                page = "updates" } }
    end)
    local glyph = {
        function() return Gl.network(st.network, Lt.pal, { fade = Lt.GLYPH_FADE }) end,
        function() return Gl.bluetooth(st.bluetooth, Lt.pal, { fade = Lt.GLYPH_FADE }) end,
        function() return Gl.volume(st.volume, Lt.pal, { fade = Lt.GLYPH_FADE }) end,
    }
    local NP = 7
    add(C.rows { id = "qs-pages", pal = K.pal, items = pages, selected = 0, max = NP, row_h = PAGE_H, size = 21,
        box = { x = 4, y = 472, w = w - 36, h = NP * PAGE_H }, at = at, visible = open,
        trailing = function(i, _, _, bw, rh)
            if glyph[i] then
                return { rect { width = 34, height = 30, translate = { x = bw - 40, y = (rh - 30) / 2 }, hittable = false,
                    children = { glyph[i]() } } }
            end
            -- A card of its own: the pen's ›.
            return { K.text("›", bw - 23, rh / 2, 26, { align = "center", width = 30, opacity = 0.8 }) }
        end,
        on_select = function(_, e) ctx.pop:set(e.page) end })

    local function key(k)
        local n = k.name
        if n == "Up" or n == "Right" or n == "Down" or n == "Left" then
            set_vol(math.max(0, math.min(1, vol:get() + ((n == "Up" or n == "Right") and 0.05 or -0.05))))
        elseif n == "space" then ctx.quiet:set(not ctx.quiet:get())
        else return false end
        return true
    end
    return { open = open, blobs = blobs, letters = K.letters("qs", c, open, faces), hits = hits, key = key, card = c }
end

return M
