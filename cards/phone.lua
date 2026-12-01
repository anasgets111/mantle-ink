-- The phone card (SCOPE.md: "KDE Connect card"), from `mantle.android_connect`: the devices as list
-- rows, and for the one picked its battery, signal and whether it is in reach, with what the
-- capability offers it: Ring (find my phone), Ping, Clipboard (send this desktop's clipboard),
-- Browse or Unmount (its storage over SFTP), Pair, Unpair, and Accept or Reject for a request from
-- the phone. A file being sent shows as a reading.
--
-- Sending a file: `send_files` needs absolute paths, and this machine has no file picker (no portal
-- chooser reachable from Lua, no zenity or kdialog), so there is no button for it yet: `M.send` takes
-- the paths, and `mantle call phone_send /abs/a.jpg ...` sends to the picked device. The runcommand
-- list and clipboard auto-share rewrite files under ~/.config, so they stay off the card.
--
-- Every action goes through Act.run (`phone.*`). The pick is kept by device id.
local C = require("lib.controls")
local Gl = require("lib.glyphs")
local Act = require("lib.act")
local K = require("cards.kit")
local M = {}

M.W, M.H = 500, 470
local ROWS, RH = 3, 44

-- Stand-ins (K.feed, `mantle set cards_fake true` in a dry shell): a phone in reach, charging, a
-- tablet out of reach, and a laptop asking to pair.
function M.FAKE(a)
    local o = {}
    for k, v in pairs(a) do o[k] = v end
    o.available = true
    o.transfer_progress = 42
    o.devices = {
        { id = "fake_phone", name = "Test phone", device_type = "phone", paired = true, reachable = true, battery = 64,
            charging = true, signal_strength = 3, mounted = false, pairing_requested = false, pairing_sent = false,
            reconnecting = false, disabled_plugins = {}, clipboard_auto_share = true },
        { id = "fake_tablet", name = "Test tablet", device_type = "tablet", paired = true, reachable = false, battery = 18,
            charging = false, mounted = false, pairing_requested = false, pairing_sent = false, reconnecting = false,
            disabled_plugins = {}, clipboard_auto_share = true },
        { id = "fake_laptop", name = "Test laptop", device_type = "laptop", paired = false, reachable = true, mounted = false,
            pairing_requested = true, pairing_sent = false, reconnecting = false, disabled_plugins = {}, clipboard_auto_share = false },
    }
    return o
end

local function rank(d)
    if d.pairing_requested then return 0 end
    if d.paired and d.reachable then return 1 end
    if d.paired then return 2 end
    return 3
end

local function detail(d)
    if d.pairing_requested then return "asks to pair" end
    if d.pairing_sent then return "pairing…" end
    if d.reconnecting then return "reconnecting…" end
    if not d.paired then return "not paired" end
    if not d.reachable then return "out of reach" end
    if d.battery then return string.format("%d %%", d.battery) end
    return "in reach"
end

-- Opens the card: the one call a mark on the stroke makes.
function M.open(pop) pop:set("phone") end

function M.build(ctx)
    local ac = mantle.android_connect
    local seen = K.feed(ac, M.FAKE)
    local c, open, blobs = K.card(ctx, "phone", M.W, M.H)
    local at = { x = c.x, y = c.y }
    local faces, hits, add = K.collector()
    hits[1] = K.swallow(c, open)
    local w = M.W

    local devices = K.over(seen, function(a)
        local l = {}
        for _, d in ipairs(a.devices or {}) do l[#l + 1] = d end
        table.sort(l, function(x, y)
            if rank(x) ~= rank(y) then return rank(x) < rank(y) end
            if x.name:lower() ~= y.name:lower() then return x.name:lower() < y.name:lower() end
            return x.id < y.id
        end)
        local out = {}
        for i = 1, math.min(#l, ROWS) do
            out[i] = { text = K.short(l[i].name ~= "" and l[i].name or l[i].id, 22), detail = detail(l[i]), d = l[i] }
        end
        return out
    end, {})
    local pick = state("phone_pick", "")
    local sel = computed({ devices, pick }, function(list, p)
        local _, i = K.find(list, function(e) return e.d.id == p end)
        return i or (#list > 0 and 1 or 0)
    end)
    local dev = computed({ devices, sel }, function(list, i) return (list[i] and list[i].d) or false end)
    local function act(what, fn)
        local d = dev:get()
        if d then Act.run("phone." .. what .. " " .. d.id, fn, d.id) end
    end
    function M.send(paths)
        local d = dev:get()
        if not d then return "no device" end
        Act.run("phone.send_files " .. d.id .. " " .. table.concat(paths, " "), function() ac:send_files(d.id, paths) end)
        return "sent to " .. d.name
    end
    action("phone_send", function(...) return M.send({ ... }) end)

    add(K.back(ctx, "phone-back", open, at))
    faces[#faces + 1] = K.title("Phone", 52, 56)
    faces[#faces + 1] = K.rule(40, w - 40, 90)
    local status = K.over(seen, function(a)
        if not a.available then return "KDE Connect isn't running" end
        if #(a.devices or {}) == 0 then return "No devices yet" end
        local n = 0
        for _, d in ipairs(a.devices) do if d.paired and d.reachable then n = n + 1 end end
        return n == 0 and "Nothing in reach" or (n == 1 and "One device in reach" or (n .. " devices in reach"))
    end, "")
    faces[#faces + 1] = K.text(status, 52, 112, 17, { italic = true, width = w - 92, opacity = 0.7 })

    local LY = 128
    add(C.rows { id = "phone-list", pal = K.pal, items = devices, selected = sel, max = ROWS, row_h = RH, size = 20,
        box = { x = 4, y = LY, w = w - 36, h = ROWS * RH }, at = at, visible = open,
        on_select = function(_, e) pick:set(e.d.id) end })
    faces[#faces + 1] = K.rule(40, w - 40, LY + ROWS * RH + 8)

    -- The picked device: battery, signal, reach.
    local IY = LY + ROWS * RH + 40
    local bat = dev:map(function(d)
        if not d or not d.battery then return { kind = "none", level = 1 } end
        return Gl.battery_state({ present = true, percent = d.battery, state = d.charging and "charging" or "discharging" },
            { on_battery = not d.charging })
    end)
    local has_bat = dev:map(function(d) return d ~= false and d.battery ~= nil end)
    faces[#faces + 1] = K.when(has_bat, rect { width = 40, height = 30, translate = { x = 40, y = IY - 15 }, hittable = false,
        children = { Gl.battery(bat, K.pal, { dry = false }) } })
    local info = dev:map(function(d)
        if not d then return "" end
        local parts = {}
        if d.battery then parts[#parts + 1] = string.format("%d %%%s", d.battery, d.charging and ", charging" or "") end
        if d.signal_strength then parts[#parts + 1] = string.format("signal %d of 4", d.signal_strength) end
        if d.paired then parts[#parts + 1] = d.reachable and "in reach" or "out of reach" end
        if d.mounted then parts[#parts + 1] = "storage open" end
        return table.concat(parts, "  ·  ")
    end)
    -- The text starts after the glyph when there is one.
    faces[#faces + 1] = K.when(has_bat, K.text(info, 92, IY, 18, { width = w - 132, opacity = 0.85, elide = true }))
    faces[#faces + 1] = K.when(has_bat:map(function(v) return not v end), K.text(info, 40, IY, 18,
        { width = w - 80, opacity = 0.85, elide = true }))
    local usable = dev:map(function(d) return d ~= false and d.paired and d.reachable end)

    -- Actions.
    local AY = IY + 26
    local function button(id, text, o2, show, fn, x, bw)
        local here = K.both(open, show)
        local f, h = C.button { id = id, pal = K.pal, text = text, kind = o2.kind, danger = o2.danger, name = o2.name,
            box = { x = x, y = AY + (o2.row or 0) * 48, w = bw, h = o2.kind == "key" and 34 or 44 }, at = at, visible = here,
            on_click = fn }
        add(K.when(show, f), h)
    end
    local function is(pred) return dev:map(function(d) return d ~= false and pred(d) end) end
    button("phone-ring", "Ring", { kind = "key", name = "Ring the phone" }, usable,
        function() act("ring", function(id) ac:ring(id) end) end, 40, 96)
    button("phone-ping", "Ping", {}, usable, function() act("ping", function(id) ac:ping(id) end) end, 150, 70)
    button("phone-clip", "Clipboard", { name = "Send the clipboard" }, usable,
        function() act("share_clipboard", function(id) ac:share_clipboard(id) end) end, 226, 118)
    button("phone-browse", "Browse", { name = "Browse its storage" }, is(function(d) return d.paired and d.reachable and not d.mounted end),
        function() act("browse", function(id) ac:browse(id) end) end, 350, 104)
    button("phone-unmount", "Unmount", { name = "Unmount its storage" }, is(function(d) return d.paired and d.mounted end),
        function() act("unmount", function(id) ac:unmount(id) end) end, 350, 104)
    button("phone-pair", "Pair", { kind = "key", row = 0 }, is(function(d) return not d.paired and not d.pairing_requested and not d.pairing_sent end),
        function() act("pair", function(id) ac:pair(id) end) end, 40, 96)
    button("phone-accept", "Accept", { kind = "key", name = "Accept pairing" }, is(function(d) return d.pairing_requested end),
        function() act("accept_pairing", function(id) ac:accept_pairing(id) end) end, 40, 110)
    button("phone-reject", "Reject", { danger = true, name = "Reject pairing" }, is(function(d) return d.pairing_requested end),
        function() act("reject_pairing", function(id) ac:reject_pairing(id) end) end, 162, 96)
    button("phone-unpair", "Unpair", { danger = true, row = 1 }, is(function(d) return d.paired end),
        function() act("unpair", function(id) ac:unpair(id) end) end, w - 140, 100)
    faces[#faces + 1] = K.text(dev:map(function(d)
        if not d then return "" end
        if d.browse_error then return K.short(d.browse_error, 44) end
        if d.pairing_sent then return "Waiting for the device to accept" end
        if d.paired and not d.reachable then return "Out of reach: actions wait until it is back" end
        return ""
    end), 40, AY + 48 + 22, 16, { italic = true, width = w - 200, opacity = 0.6 })

    -- A file on its way.
    local sending = K.over(seen, function(a) return a.transfer_progress or false end, false)
    local SY = AY + 96
    faces[#faces + 1] = K.when(sending:map(function(p) return p ~= false end),
        K.gauge { id = "phone-send", label = "Sending", value = sending:map(function(p) return p and p / 100 or 0 end),
            figure = sending:map(function(p) return p and string.format("%d %%", p) or "" end),
            box = { x = 40, y = SY, w = w - 80, h = 44 }, label_w = 100 })

    local function key(k)
        local n = k.name
        if n == "r" and usable:get() then act("ring", function(id) ac:ring(id) end)
        elseif n == "BackSpace" then ctx.pop:set("qs")
        else return false end
        return true
    end
    local summary = K.over(seen, function(a)
        if not a.available then return "off" end
        for _, d in ipairs(a.devices or {}) do
            if d.paired and d.reachable then
                return K.short(d.name, 14) .. (d.battery and string.format("  %d %%", d.battery) or "")
            end
        end
        return #(a.devices or {}) > 0 and "out of reach" or "none"
    end, "")
    return { open = open, blobs = blobs, letters = K.letters("phone", c, open, faces), hits = hits, key = key, card = c, summary = summary }
end

return M
