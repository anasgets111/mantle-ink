-- The Wi-Fi card, a page of quick settings: the radio's switch, the networks in range as list rows
-- with their strength, and for the row picked: Join (or Disconnect, or Stop while joining) and
-- Forget for a saved one. A secured network without a saved key asks for its password on the
-- prompt (cards/ask.lua), never here: an armed secure field silences every key on its surface.
-- Below, the saved VPN and WireGuard profiles, each a switch.
--
-- The pick is kept by SSID, not by row: the list re-sorts on every scan. Every call that changes
-- the machine goes through Act.run.
local C = require("lib.controls")
local Gl = require("lib.glyphs")
local Act = require("lib.act")
local Lt = require("letters")
local K = require("cards.kit")
local M = {}

M.W, M.H = 440, 624
local ROWS, RH = 6, 44 -- rows shown; the list scrolls through every network in range
local VPNS = 2

local function dev(n) return n and (n.wifi_devices or {})[1] end

-- Stand-ins (cards/kit.lua's K.feed): fourteen networks (more than the rows, so the list scrolls) and
-- two VPN profiles.
local MORE_FAKE = { "Aspen", "Birch", "Cedar", "Elder", "Fir guest", "Hazel", "Juniper", "Larch", "Maple-5G", "Willow" }
function M.FAKE(n)
    local o = {}
    for k, v in pairs(n) do o[k] = v end
    o.wifi_present, o.wifi_enabled, o.connect_error, o.connecting_ssid = true, true, nil, nil
    o.wifi_devices = { { id = "test0", ssid = "Linden", connected = true, strength = 82, wifi_ip = "10.0.0.7", scanning = false,
        available_networks = {
            { ssid = "Linden", active = true, saved = true, secure = true, strength = 82, band = "5 GHz" },
            { ssid = "Hawthorn", active = false, saved = true, secure = true, strength = 61, band = "2.4 GHz" },
            { ssid = "Café guest", active = false, saved = false, secure = false, strength = 47, band = "2.4 GHz" },
            { ssid = "Rowan", active = false, saved = false, secure = true, strength = 24, band = "5 GHz" },
        } } }
    for i, name in ipairs(MORE_FAKE) do
        local l = o.wifi_devices[1].available_networks
        l[#l + 1] = { ssid = name, active = false, saved = false, secure = i % 3 ~= 0, strength = 22 - i, band = "2.4 GHz" }
    end
    o.vpns = { { id = "Office", uuid = "test-vpn-1", kind = "vpn", active = true, activating = false },
        { id = "Home WireGuard", uuid = "test-vpn-2", kind = "wireguard", active = false, activating = false } }
    return o
end

function M.build(ctx)
    local net = mantle.network
    local seen = K.feed(net, M.FAKE)
    local c, open, blobs = K.card(ctx, "wifi", M.W, M.H)
    local at = { x = c.x, y = c.y }
    local faces, hits, add = K.collector()
    hits[1] = K.swallow(c, open)
    local w = M.W

    -- The networks in range on the first Wi-Fi device: one row per named SSID, in the engine's
    -- order (joined, saved, strongest).
    local nets = K.over(seen, function(n)
        local d, out = dev(n), {}
        if not d or not n.wifi_enabled then return out end
        for _, ap in ipairs(d.available_networks or {}) do
            if ap.ssid ~= "" then
                local detail = ap.active and "joined" or (n.connecting_ssid == ap.ssid and "joining…")
                    or (ap.saved and "saved") or (not ap.secure and "open") or ""
                out[#out + 1] = { text = K.short(ap.ssid, 22), detail = detail, ssid = ap.ssid, saved = ap.saved,
                    active = ap.active, secure = ap.secure, strength = ap.strength }
            end
        end
        return out
    end, {})
    local pick = state("wifi_pick", "")
    -- The pick's index in the whole list; the rows show a window of it (C.window).
    local sel_all = computed({ nets, pick }, function(list, p)
        local _, i = K.find(list, function(e) return e.ssid == p end)
        return i or 0
    end)
    local win = C.window { id = "wifi-list", items = nets, rows = ROWS }
    local sel = win.slot(sel_all)
    local picked = computed({ nets, pick }, function(list, p) return K.find(list, function(e) return e.ssid == p end) or false end)
    -- Opening picks the joined network, or the strongest; scanning starts at once.
    open:on_change(function(o)
        if not o then return end
        local list = nets:get() or {}
        local cur, i = K.find(list, function(e) return e.active end)
        if not cur then cur, i = list[1], 1 end
        pick:set(cur and cur.ssid or "")
        win.top:set(1)
        win.reveal(i)
        Act.run("wifi.scan", function() net:scan() end)
    end)

    -- The header: back, title, the radio's switch.
    add(K.back(ctx, "wifi-back", open, at))
    faces[#faces + 1] = K.title("Wi-Fi", 52, 56)
    local radio_on, set_radio = K.echo("wifi_on", K.over(seen, function(n) return n.wifi_enabled == true end, false),
        function(v) Act.run("wifi.enabled " .. tostring(v), function() net:set_wifi_enabled(v) end) end)
    add(C.toggle { id = "wifi-power", pal = K.pal, value = radio_on, name = "Wi-Fi", at = at, visible = open,
        box = { x = w - 92, y = 30, w = 52, h = 52 }, on_change = set_radio })

    -- What it is doing: joined, joining, a failed join, off.
    local status = K.over(seen, function(n)
        local d = dev(n)
        if not n.wifi_present then return "No Wi-Fi here" end
        if not n.wifi_enabled then return "Off" end
        if n.connecting_ssid then return "Joining " .. n.connecting_ssid .. "…" end
        local e = n.connect_error
        if e and not (d and d.ssid == e.ssid) then return e.ssid .. ": " .. e.message end
        if d and d.ssid then return "Joined to " .. d.ssid .. (d.wifi_ip and ("  ·  " .. d.wifi_ip) or "") end
        if n.ssid == "Ethernet" then return "Wired" end
        return "Not joined"
    end, "")
    faces[#faces + 1] = K.text(status, 52, 98, 17, { italic = true, width = w - 182, opacity = 0.7, elide = true })
    -- Where the window is in a list longer than the rows.
    faces[#faces + 1] = K.text(win.range, w - 40, 98, 15, { italic = true, align = "end", width = 90, opacity = 0.55 })
    faces[#faces + 1] = K.rule(40, w - 40, 122)

    -- The list, its strength glyphs at the right.
    local function strength(_, item)
        return { rect { width = 34, height = 30, translate = { x = w - 36 - 40, y = (RH - 30) / 2 }, hittable = false,
            children = { Gl.network(item:map(function(e)
                if not e then return { kind = "none" } end
                return { kind = "wifi", tier = Gl.signal_tier(e.strength), vpn = false }
            end), Lt.pal, { fade = Lt.GLYPH_FADE }) } } }
    end
    add(C.rows { id = "wifi-list", pal = K.pal, items = win.items, window = win, selected = sel, max = ROWS, row_h = RH, size = 20,
        box = { x = 4, y = 130, w = w - 36, h = ROWS * RH }, at = at, visible = open, trailing = strength,
        on_select = function(_, e) pick:set(e.ssid) end })
    faces[#faces + 1] = K.text(computed({ nets, radio_on }, function(list, on)
        if #list > 0 then return "" end
        return on and "Looking for networks…" or "Wi-Fi is off"
    end), w / 2, 130 + 1.5 * RH, 20, { italic = true, align = "center", width = w - 80, opacity = 0.6 })

    -- The pick's actions.
    local scanning = K.over(seen, function(n) local d = dev(n); return d ~= nil and d.scanning == true end, false)
    local verb = computed({ picked, K.over(seen, function(n) return n.connecting_ssid or "" end, "") }, function(e, joining)
        if not e then return "Join" end
        if e.active then return "Disconnect" end
        if joining == e.ssid then return "Stop" end
        return "Join"
    end)
    local function go()
        local e = picked:get()
        if not e then return end
        local v = verb:get()
        if v == "Disconnect" then
            Act.run("wifi.disconnect", function() net:disconnect_wifi() end)
        elseif v == "Stop" then
            Act.run("wifi.abort " .. e.ssid, function() net:abort_connect() end)
        else
            Act.run("wifi.connect " .. e.ssid, function() net:connect(e.ssid, false) end)
        end
    end
    local has_pick = picked:map(function(e) return e ~= false end)
    local BY = 130 + ROWS * RH + 12
    local gface, ghits = C.button { id = "wifi-go", pal = K.pal, kind = "key", text = verb, name = "Join or leave",
        box = { x = 40, y = BY + 5, w = 132, h = 34 }, at = at, visible = K.both(open, has_pick), on_click = go }
    add(K.when(has_pick, gface), ghits)
    local saved = picked:map(function(e) return e ~= false and e.saved == true end)
    local fface, fhits = C.button { id = "wifi-forget", pal = K.pal, text = "Forget", danger = true,
        box = { x = 186, y = BY, w = 100, h = 44 }, at = at, visible = K.both(open, saved),
        on_click = function()
            local e = picked:get()
            if e and e.saved then Act.run("wifi.forget " .. e.ssid, function() net:forget(e.ssid) end) end
        end }
    add(K.when(saved, fface), fhits)
    add(C.button { id = "wifi-scan", pal = K.pal, text = "Scan", box = { x = w - 152, y = BY, w = 76, h = 44 }, at = at,
        visible = open, on_click = function() Act.run("wifi.scan", function() net:scan() end) end })
    add(C.busy { id = "wifi-busy", pal = K.pal, on = scanning, box = { x = w - 74, y = BY + 5, w = 34, h = 34 } })

    -- VPN and WireGuard profiles, each a switch: on while active or coming up.
    local VY = BY + 58
    faces[#faces + 1] = K.rule(40, w - 40, VY)
    faces[#faces + 1] = K.text("VPN", 40, VY + 26, 17, { opacity = 0.6, spacing = 1.2 })
    local vpns = K.over(seen, function(n) return n.vpns or {} end, {})
    faces[#faces + 1] = K.text(vpns:map(function(l) return #l == 0 and "No saved VPN" or "" end), 96, VY + 26, 17,
        { italic = true, opacity = 0.5, width = 240 })
    for i = 1, VPNS do
        local v = vpns:map(function(l) return l[i] or false end)
        local here = v:map(function(x) return x ~= false end)
        local on, set_on = K.echo("vpn" .. i, v:map(function(x) return x ~= false and (x.active or x.activating) == true end),
            function(want)
                local x = v:get()
                if not x then return end
                if want then Act.run("vpn.connect " .. x.id, function() net:connect_vpn(x.uuid) end)
                else Act.run("vpn.disconnect " .. x.id, function() net:disconnect_vpn(x.uuid) end) end
            end)
        local label = v:map(function(x)
            if not x then return "" end
            return K.short(x.id, 24) .. (x.activating and not x.active and "  …" or "")
        end)
        local tface, thits = C.toggle { id = "wifi-vpn" .. i, pal = K.pal, value = on, label = label, name = label,
            box = { x = 40, y = VY + 40 + (i - 1) * 48, w = w - 80, h = 48 }, at = at, visible = K.both(open, here),
            on_change = set_on }
        add(K.when(here, tface), thits)
    end

    local function key(k)
        local n = k.name
        local list = nets:get() or {}
        if n == "Down" or n == "Up" then
            local i = sel_all:get() + (n == "Down" and 1 or -1)
            if list[i] then pick:set(list[i].ssid); win.reveal(i) end
        elseif n == "Page_Down" or n == "Page_Up" then
            win.scroll(n == "Page_Down" and ROWS or -ROWS)
        elseif n == "Return" or n == "KP_Enter" then go()
        elseif n == "BackSpace" then ctx.pop:set("qs")
        else return false end
        return true
    end
    return { open = open, blobs = blobs, letters = K.letters("wifi", c, open, faces), hits = hits, key = key, card = c }
end

return M
