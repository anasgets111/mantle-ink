-- The Bluetooth card, a page of quick settings: the adapter's switch, the devices as list rows
-- (connected, then paired, then new ones a scan found, each group by name), and for the row picked:
-- Connect, Disconnect or Pair, and Forget. Scan starts discovery and makes the adapter visible, so a
-- device that pairs from its own side is asked about too; both stop when the card closes. Pairing
-- questions and PIN entry show on the prompt (cards/ask.lua).
--
-- The pick is kept by MAC: BlueZ's lists reshuffle on any push. Every call that changes the machine
-- goes through Act.run.
local C = require("lib.controls")
local Act = require("lib.act")
local K = require("cards.kit")
local M = {}

M.W, M.H = 440, 480
local ROWS, RH = 6, 44 -- rows shown; the list scrolls through every device

local BUSY = { pairing = "pairing…", connecting = "connecting…", disconnecting = "leaving…" }

local function by_name(a, b)
    local x, y = (a.name ~= "" and a.name or a.mac):lower(), (b.name ~= "" and b.name or b.mac):lower()
    if x ~= y then return x < y end
    return a.mac < b.mac
end

-- Stand-ins (cards/kit.lua's K.feed): one device of each kind, one new without a name, and six more
-- new ones, so the list scrolls.
function M.FAKE(b)
    local o = {}
    for k, v in pairs(b) do o[k] = v end
    o.available, o.enabled = true, true
    o.connected_devices = { { mac = "00:00:00:00:00:01", name = "Test headphones", category = "headphones", battery = 72 } }
    o.paired_devices = { { mac = "00:00:00:00:00:02", name = "Test keyboard", category = "keyboard", blocked = false } }
    o.discovered_devices = { { mac = "00:00:00:00:00:03", name = "Test phone", blocked = false },
        { mac = "00:00:00:00:00:04", name = "", blocked = false } }
    for i, name in ipairs({ "Test speaker", "Test watch", "Test mouse", "Test tablet", "Test TV", "Test car" }) do
        o.discovered_devices[#o.discovered_devices + 1] = { mac = string.format("00:00:00:00:00:%02d", 10 + i), name = name,
            blocked = false }
    end
    return o
end

function M.build(ctx)
    local bt = mantle.bluetooth
    local seen = K.feed(bt, M.FAKE)
    local c, open, blobs = K.card(ctx, "bt", M.W, M.H)
    local at = { x = c.x, y = c.y }
    local faces, hits, add = K.collector()
    hits[1] = K.swallow(c, open)
    local w = M.W

    local devices = K.over(seen, function(b)
        local out = {}
        if not b.available then return out end
        local function put(list, kind)
            local l = {}
            for _, d in ipairs(list or {}) do l[#l + 1] = d end
            table.sort(l, by_name)
            for _, d in ipairs(l) do
                local detail = BUSY[d.busy or ""]
                if not detail then
                    if kind == "connected" then detail = d.battery and string.format("%d %%", d.battery) or "connected"
                    elseif kind == "paired" then detail = d.blocked and "blocked" or "paired"
                    else detail = d.blocked and "blocked" or "new" end
                end
                out[#out + 1] = { text = K.short(d.name ~= "" and d.name or d.mac, 22), detail = detail, mac = d.mac,
                    kind = kind, name = d.name, busy = d.busy }
            end
        end
        put(b.connected_devices, "connected")
        put(b.paired_devices, "paired")
        put(b.discovered_devices, "new")
        return out
    end, {})
    local pick = state("bt_pick", "")
    -- The pick's index in the whole list; the rows show a window of it (C.window).
    local sel_all = computed({ devices, pick }, function(list, p)
        local _, i = K.find(list, function(d) return d.mac == p end)
        return i or 0
    end)
    local win = C.window { id = "bt-list", items = devices, rows = ROWS }
    local sel = win.slot(sel_all)
    local picked = computed({ devices, pick }, function(list, p) return K.find(list, function(d) return d.mac == p end) or false end)

    -- Discovery this card started (named state, so a reload still knows to stop it).
    local ours = state("bt_scan_ours", false)
    local function scan(on)
        if on then
            Act.run("bt.discover start", function() bt:start_discovery() end)
            Act.run("bt.discoverable true", function() bt:set_discoverable(true) end)
        else
            Act.run("bt.discover stop", function() bt:stop_discovery() end)
            Act.run("bt.discoverable false", function() bt:set_discoverable(false) end)
        end
        ours:set(on)
    end
    open:on_change(function(o)
        if o then
            local list = devices:get() or {}
            local cur = list[1]
            pick:set(cur and cur.mac or "")
            win.top:set(1)
        elseif ours:get() and ctx.pop:get() ~= "ask" then
            scan(false)
        end
    end)

    add(K.back(ctx, "bt-back", open, at))
    faces[#faces + 1] = K.title("Bluetooth", 52, 56)
    local power, set_power = K.echo("bt_on", K.over(seen, function(b) return b.available and b.enabled == true end, false),
        function(v) Act.run("bt.enabled " .. tostring(v), function() bt:set_enabled(v) end) end)
    add(C.toggle { id = "bt-power", pal = K.pal, value = power, name = "Bluetooth", at = at, visible = open,
        box = { x = w - 92, y = 30, w = 52, h = 52 }, on_change = set_power })

    local status = K.over(seen, function(b)
        if not b.available then return "No Bluetooth here" end
        if not b.enabled then return "Off" end
        local n = #(b.connected_devices or {})
        local s = n == 0 and "Nothing connected" or (n == 1 and "One device connected" or (n .. " devices connected"))
        if b.discovering then s = s .. "  ·  scanning" end
        if b.discoverable then s = s .. "  ·  visible" end
        return s
    end, "")
    faces[#faces + 1] = K.text(status, 52, 98, 17, { italic = true, width = w - 182, opacity = 0.7, elide = true })
    -- Where the window is in a list longer than the rows.
    faces[#faces + 1] = K.text(win.range, w - 40, 98, 15, { italic = true, align = "end", width = 90, opacity = 0.55 })
    faces[#faces + 1] = K.rule(40, w - 40, 122)

    add(C.rows { id = "bt-list", pal = K.pal, items = win.items, window = win, selected = sel, max = ROWS, row_h = RH, size = 20,
        box = { x = 4, y = 130, w = w - 36, h = ROWS * RH }, at = at, visible = open,
        on_select = function(_, d) pick:set(d.mac) end })
    faces[#faces + 1] = K.text(computed({ devices, power }, function(list, on)
        if #list > 0 then return "" end
        return on and "No devices yet: scan to find one" or "Bluetooth is off"
    end), w / 2, 130 + 1.5 * RH, 20, { italic = true, align = "center", width = w - 80, opacity = 0.6 })

    local verb = picked:map(function(d)
        if not d then return "Connect" end
        if d.kind == "connected" then return "Disconnect" end
        if d.kind == "paired" then return "Connect" end
        return "Pair"
    end)
    local function go()
        local d = picked:get()
        if not d or d.busy then return end
        local v, mac = verb:get(), d.mac
        if v == "Disconnect" then Act.run("bt.disconnect " .. mac, function() bt:disconnect(mac) end)
        elseif v == "Connect" then Act.run("bt.connect " .. mac, function() bt:connect(mac) end)
        else Act.run("bt.pair " .. mac, function() bt:pair(mac) end) end
    end
    local has_pick = picked:map(function(d) return d ~= false end)
    local BY = 130 + ROWS * RH + 12
    local gface, ghits = C.button { id = "bt-go", pal = K.pal, kind = "key", text = verb, name = "Connect or pair",
        box = { x = 40, y = BY + 5, w = 132, h = 34 }, at = at, visible = K.both(open, has_pick), on_click = go }
    add(K.when(has_pick, gface), ghits)
    local known = picked:map(function(d) return d ~= false and d.kind ~= "new" end)
    local fface, fhits = C.button { id = "bt-forget", pal = K.pal, text = "Forget", danger = true,
        box = { x = 186, y = BY, w = 100, h = 44 }, at = at, visible = K.both(open, known),
        on_click = function()
            local d = picked:get()
            if d and d.kind ~= "new" then Act.run("bt.forget " .. d.mac, function() bt:forget(d.mac) end) end
        end }
    add(K.when(known, fface), fhits)
    local discovering = K.over(seen, function(b) return b.discovering == true end, false)
    add(C.button { id = "bt-scan", pal = K.pal, text = discovering:map(function(d) return d and "Stop" or "Scan" end),
        name = "Scan", box = { x = w - 152, y = BY, w = 76, h = 44 }, at = at, visible = open,
        on_click = function() scan(not (ours:get() or discovering:get())) end })
    add(C.busy { id = "bt-busy", pal = K.pal, on = discovering, box = { x = w - 74, y = BY + 5, w = 34, h = 34 } })

    local function key(k)
        local n = k.name
        local list = devices:get() or {}
        if n == "Down" or n == "Up" then
            local i = sel_all:get() + (n == "Down" and 1 or -1)
            if list[i] then pick:set(list[i].mac); win.reveal(i) end
        elseif n == "Page_Down" or n == "Page_Up" then
            win.scroll(n == "Page_Down" and ROWS or -ROWS)
        elseif n == "Return" or n == "KP_Enter" then go()
        elseif n == "BackSpace" then ctx.pop:set("qs")
        else return false end
        return true
    end
    return { open = open, blobs = blobs, letters = K.letters("bt", c, open, faces), hits = hits, key = key, card = c }
end

return M
