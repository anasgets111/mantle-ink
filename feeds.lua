-- What the ink shows: the window title, the clock, volume, network and battery, read from the live
-- capabilities. The workspaces are ws.lua's.
local M = {}
local Act = require("lib.act")

M.clock = mantle.clock:map(function(c) return os.date("%H:%M", c.time) end, "")
M.date = mantle.clock:map(function(c) return os.date("%Y-%m-%d", c.time) end, "")
M.title = mantle.workspaces:map(function(w) return w.active_client and w.active_client.title or "" end, "")
local function sink(a)
    for _, d in ipairs(a.sinks or {}) do if d.active then return d end end
end
M.volume = mantle.audio:map(function(a)
    local d = sink(a)
    return (d and d.volume and not d.muted) and math.min(1, d.volume / 100) or 0
end, 0)
M.battery = mantle.battery:map(function(b) return b.present and b.percent / 100 or 1 end, 1)
-- The network's name as quick settings shows it: the SSID, "Ethernet" when wired, else "Offline".
M.net_name = mantle.network:map(function(n)
    return n.connected and (n.ssid or "Connected") or "Offline"
end, "")
-- 0 offline, 3 wired or a strong signal, else 1 or 2 by strength.
M.net = mantle.network:map(function(n)
    if not n.connected then return 0 end
    if n.ssid == "Ethernet" then return 3 end
    local d = (n.wifi_devices or {})[1]
    local st = d and d.strength or 100
    return st >= 66 and 3 or (st >= 33 and 2 or 1)
end, 3)

-- Notifications by key, as { title, line }: the shell files each live one here as it arrives, so
-- its card keeps the text while it dries back. `mantle set note ""` dries the one showing.
M.NOTES = {}

-- The newest notification still due on screen, as { key, title, line }, or nil.
M.live_note = mantle.notifications:map(function(n)
    for _, e in ipairs(n.feed or {}) do
        if not e.expired then
            local body = {}
            for _, span in ipairs(e.body or {}) do
                if span.kind == "text" and span.text then body[#body + 1] = span.text end
            end
            local line = table.concat(body, ""):gsub("%s+", " ")
            if line == "" then line = e.app_name end
            return { key = "live" .. e.id .. ":" .. e.timestamp, id = e.id, title = e.summary, line = line }
        end
    end
end, nil)

-- What the launcher lists, and how it opens one.
M.apps = mantle.applications:map(function(a)
    local out = {}
    for _, e in ipairs(a.entries) do
        if not e.no_display then out[#out + 1] = { name = e.name, kind = e.generic_name or "", id = e.id } end
    end
    table.sort(out, function(x, y) return x.name < y.name end)
    return out
end, {})
function M.launch(e)
    Act.run("launch " .. tostring(e.id), function() mantle.applications:launch(e.id) end)
end

-- Set the output volume, 0 to 1.
function M.set_volume(v)
    local a = mantle.audio:get()
    for _, d in ipairs(a and a.sinks or {}) do
        if d.active then
            local pct = math.floor(v * 100 + 0.5)
            return Act.run("volume " .. pct, function() mantle.audio:set_volume(d.id, pct) end)
        end
    end
end

return M
