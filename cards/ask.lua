-- The prompt: what the machine asks while joining or pairing. A Wi-Fi password, a VPN secret, a
-- Bluetooth PIN or passkey, a Bluetooth code to confirm or a device to allow, or a code to type on
-- the device. Its card blooms from the status glyphs like the settings pages (pop "ask"), and
-- opens by itself when a request arrives; when the request goes, the page it came from opens again.
--
-- Its lettering, field and buttons live on a surface of their own, the `ask` panel on the overlay
-- layer: while a secure field is armed no `on_key` on its surface is called, so the field can't sit
-- on the stage. The panel's whole area is solid (a full-size node in the paper's colour at zero
-- alpha), so a stray click lands on it and never takes the keyboard away, which would wipe what was
-- typed; a click outside the card does nothing. Escape on an empty field, or Cancel, declines.
--
-- Return or Join sends the field straight to the capability (`secure_submit`); the typed text never
-- reaches Lua, so that send can't go through Act.run. Under INK_DRY every join and pair only logs,
-- so no real request ever arrives: `mantle set ask_test '"wifi"'` (or "pin", "passkey", "confirm",
-- "authorize", "service", "display", "vpn") shows a stand-in request, in a dry shell only. Its
-- field targets a request the engine doesn't hold, which it drops; don't send one in a bed anyway.
local C = require("lib.controls")
local Pal = require("lib.palette")
local Act = require("lib.act")
local K = require("cards.kit")
local P = require("popups")
local Sc = require("screen")
local M = {}

M.W, M.H = 460, 262

local TITLES = {
    wifi = "Join %s", vpn = "Connect %s", pin_entry = "Pair with %s", passkey_entry = "Pair with %s",
    confirm = "Pair with %s", authorize = "Pair with %s", service = "Let %s connect", display = "Pair with %s",
}

-- The request to show, or false: Bluetooth first (it times out), then a VPN secret, then a Wi-Fi
-- password. `key` tells one request from the next.
local function current(n, b, test)
    local pr = b and b.pairing_request
    if pr then
        return { kind = pr.kind, who = pr.name ~= "" and pr.name or pr.mac, mac = pr.mac, id = pr.id, code = pr.code,
            key = "bt/" .. pr.id }
    end
    local vs = n and n.vpn_secret
    if vs and vs.fields and vs.fields[1] then
        return { kind = "vpn", who = vs.vpn_id, id = vs.id, field = vs.fields[1], retry = vs.retry,
            key = "vpn/" .. vs.id .. "/" .. vs.fields[1] }
    end
    if n and n.password_ssid then
        return { kind = "wifi", who = n.password_ssid, ssid = n.password_ssid, key = "wifi/" .. n.password_ssid }
    end
    if Act.dry and test ~= "" then
        local t = { kind = test, who = "Test device", mac = "00:00:00:00:00:00", id = "test", key = "test/" .. test }
        if test == "confirm" or test == "display" then t.code = "042917" end
        if test == "wifi" then t.who, t.ssid = "Test network", "Test network" end
        if test == "pin" then t.kind = "pin_entry" end
        if test == "passkey" then t.kind = "passkey_entry" end
        if test == "vpn" then t.who, t.field = "Test VPN", "password" end
        if TITLES[t.kind] then return t end
    end
    return false
end

local function typed(r) return r and (r.kind == "wifi" or r.kind == "vpn" or r.kind == "pin_entry" or r.kind == "passkey_entry") end
local function yes_no(r) return r and (r.kind == "confirm" or r.kind == "authorize" or r.kind == "service") end

function M.build(ctx)
    local net, bt = mantle.network, mantle.bluetooth
    local test = state("ask_test", "")
    -- A request declined here stays hidden even if the machine is slow to drop it.
    local gone = state("ask_gone", "")
    local back = state("ask_back", "")
    local raw = computed({ net:map(function(n) return n end, false), bt:map(function(b) return b end, false), test },
        current)
    local req = computed({ raw, gone }, function(r, g) return (r and r.key ~= g) and r or false end)
    -- Once the declined request has gone (or another took its place), the next one shows again.
    raw:on_change(function(r) if gone:get() ~= "" and not (r and r.key == gone:get()) then gone:set("") end end)
    if gone:get() ~= "" and not (raw:get() and raw:get().key == gone:get()) then timer(1, function() gone:set("") end) end
    local c, open, blobs = K.card(ctx, "ask", M.W, M.H)

    -- A request opens the prompt; its end goes back to the page it came from.
    local function follow(r)
        local p = ctx.pop:get()
        if r and p ~= "ask" then
            back:set(p)
            ctx.pop:set("ask")
        elseif not r and p == "ask" then
            ctx.pop:set(back:get() or "")
        end
    end
    local last = req:get() and req:get().key or ""
    req:on_change(function(r)
        local k = r and r.key or ""
        if k == last then return end
        last = k
        follow(r)
    end)
    timer(1, function() if not req:get() and ctx.pop:get() == "ask" then follow(false) end end)

    local function decline()
        local r = req:get()
        if not r then ctx.pop:set(back:get() or ""); return end
        gone:set(r.key)
        if r.key:sub(1, 5) == "test/" then test:set("") end
        if r.kind == "wifi" then Act.run("wifi.cancel " .. r.ssid, function() net:cancel_connect() end)
        elseif r.kind == "vpn" then Act.run("vpn.cancel " .. r.who, function() net:cancel_vpn_secret() end)
        elseif r.kind ~= "display" then Act.run("bt.answer " .. r.mac .. " no", function() bt:answer_pairing(r.mac, false) end)
        end
    end
    local function accept()
        local r = req:get()
        if not yes_no(r) then return end
        Act.run("bt.answer " .. r.mac .. " yes", function() bt:answer_pairing(r.mac, true) end)
    end
    -- After a Join or Pair, the field's send is the capability's; the request then goes by itself.
    local function sent()
        local r = req:get()
        if r then Act.run("secret.send " .. r.kind .. " " .. r.who, function() end) end
    end

    local faces, hits, add = K.collector()
    local w = M.W
    local at = { x = c.x, y = c.y }
    faces[#faces + 1] = K.title(req:map(function(r) return r and string.format(TITLES[r.kind], K.short(r.who, 20)) or "" end),
        40, 56, 28, { width = w - 80 })
    faces[#faces + 1] = K.text(req:map(function(r)
        if not r then return "" end
        if r.kind == "wifi" then return "Its password" end
        if r.kind == "vpn" then return (r.retry and "Not accepted: " or "") .. "its " .. r.field end
        if r.kind == "pin_entry" then return "The PIN the device shows or expects" end
        if r.kind == "passkey_entry" then return "The passkey the device shows" end
        if r.kind == "confirm" then return "Does the device show this code?" end
        if r.kind == "authorize" then return "It asks to pair with this computer" end
        if r.kind == "service" then return "A paired device asks to connect" end
        return "Type this code on the device"
    end), 40, 96, 18, { italic = true, opacity = 0.72, width = w - 80 })

    -- The field: one, its target following the request (a hidden field is never armed).
    local is_typed = req:map(typed)
    local target = req:map(function(r)
        if r and r.kind == "vpn" then return { capability = "network", action = "vpn_secret", name = r.id .. "/" .. r.field } end
        if r and (r.kind == "pin_entry" or r.kind == "passkey_entry") then
            return { capability = "bluetooth", action = "pair", name = r.id .. "/" .. r.mac }
        end
        return { capability = "network", action = "connect" }
    end)
    local err = computed({ net:map(function(n) return n.connect_error or false end, false), req }, function(e, r)
        return (e and r and r.kind == "wifi" and e.ssid == r.ssid) and e.message or ""
    end)
    faces[#faces + 1] = K.when(is_typed, (C.password { id = "ask-field", pal = K.pal, secure_submit = target,
        placeholder = req:map(function(r) return (r and (r.kind == "pin_entry" or r.kind == "passkey_entry")) and "PIN" or "password" end),
        wrong = err, message = err, name = "Password", box = { x = 40, y = 122, w = w - 80, h = 66 },
        on_cancel = function(cleared) if not cleared then decline() end end }))

    -- A code to compare or to type.
    local shows_code = req:map(function(r) return r ~= false and r.code ~= nil and not typed(r) end)
    faces[#faces + 1] = K.when(shows_code, K.text(req:map(function(r)
        local s = r and r.code or ""
        return #s == 6 and (s:sub(1, 3) .. " " .. s:sub(4)) or s
    end), w / 2, 150, 40, { align = "center", width = w - 80, spacing = 4 }))

    local BY = 202
    local is_yes_no = req:map(function(r) return yes_no(r) == true end)
    local main = req:map(function(r)
        if not r then return "" end
        if r.kind == "wifi" then return "Join" end
        if r.kind == "vpn" then return "Send" end
        if typed(r) then return "Pair" end
        if r.kind == "display" then return "Done" end
        return r.kind == "confirm" and "Same code" or "Allow"
    end)
    -- Join / Pair: sends the armed field. Same code / Allow: answers yes. Done: closes.
    local tface, thits = C.button { id = "ask-send", pal = K.pal, kind = "key", text = main, name = "Send", submits_secure = true,
        box = { x = w - 40 - 140, y = BY + 5, w = 140, h = 34 }, at = at, visible = K.both(open, is_typed),
        on_click = sent }
    add(K.when(is_typed, tface), thits)
    local yface, yhits = C.button { id = "ask-yes", pal = K.pal, kind = "key", text = main, name = "Yes",
        box = { x = w - 40 - 140, y = BY + 5, w = 140, h = 34 }, at = at, visible = K.both(open, is_yes_no),
        on_click = accept }
    add(K.when(is_yes_no, yface), yhits)
    local is_display = req:map(function(r) return r ~= false and r.kind == "display" end)
    local dface, dhits = C.button { id = "ask-done", pal = K.pal, kind = "key", text = "Done",
        box = { x = w - 40 - 140, y = BY + 5, w = 140, h = 34 }, at = at, visible = K.both(open, is_display),
        on_click = function()
            local r = req:get()
            if r then gone:set(r.key); if r.key:sub(1, 5) == "test/" then test:set("") end end
        end }
    add(K.when(is_display, dface), dhits)
    local not_display = req:map(function(r) return r ~= false and r.kind ~= "display" end)
    local nface, nhits = C.button { id = "ask-no", pal = K.pal, text = req:map(function(r) return yes_no(r) and "Refuse" or "Cancel" end),
        name = "Cancel", box = { x = 32, y = BY, w = 110, h = 44 }, at = at, visible = K.both(open, not_display),
        on_click = decline }
    add(K.when(not_display, nface), nhits)

    -- The overlay: a solid sheet in the paper's colour at zero alpha, the card's faces landing as
    -- the ink spreads under them, cut to it (popups.lua's lead and clip for the card's bloom), the hit
    -- areas on top.
    local sheet = Pal.role(K.pal, "paper", "00")
    local ink = P.bloomed("ask")
    -- The panel hides while closed and a hidden node is frozen (lib/gate.lua): a change made in
    -- the pass that hides or shows it lands without its tween. So the faces fade out while the
    -- panel stays mapped for HELD ms after the close, and fade in from a target that turns true
    -- MAPPED ms (two frames) after the panel shows. Before this the faces showed in full from the
    -- first frame, before any ink.
    local MAPPED, HELD = 34, P.FADE_OUT + 40
    local mapped = delay(open, MAPPED)
    local shown = computed({ open, mapped }, function(o, m) return o and m end)
    local held = delay(open:map(function(o) return not o end), HELD)
    local kids = {
        P.clip("ask", ink.clip, { rect { width = c.w, height = c.h, translate = at, children = faces, hittable = true,
            opacity = shown:map(function(o) return o and 1 or 0 end),
            animate = shown:map(function(o)
                return { opacity = { duration = o and P.FADE_IN or P.FADE_OUT, easing = o and "out_quad" or "in_quad",
                    delay = o and math.max(1, ink.lead - MAPPED) or 0 } }
            end) } }),
    }
    for _, h in ipairs(hits) do kids[#kids + 1] = h end
    local panel_node = panel {
        id = "ask",
        layer = "overlay",
        output = Sc.output,
        anchor = { top = true, bottom = true, left = true, right = true },
        exclusive_zone = "ignore",
        keyboard_interactivity = "exclusive",
        visible = computed({ open, held }, function(o, h) return o or not h end),
        on_escape = decline,
        child = rect { width = "fill", height = "fill", background = sheet, on_click = function() end, children = kids },
    }
    return { open = open, blobs = blobs, panel = panel_node, card = c, request = req, decline = decline }
end

return M
