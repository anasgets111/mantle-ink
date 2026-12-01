-- The apps on the stroke (SCOPE.md: "pinned and running apps, on the stroke at any edge"): the
-- model and what a click does. strip.lua draws them with the tray.
--
-- Pins come from the settings' `pinned = { "firefox", "org.gnome.Nautilus", ... }`, matched by
-- desktop id (the file's name without `.desktop`), else by a window's app id through
-- `mantle.applications.by_app_id`. Running apps are `mantle.windows`' windows, grouped by the desktop
-- entry their app id resolves to (a window with none is grouped by its app id). Order: the pins as
-- the setting lists them, then the other running apps in the order they first opened (named state
-- `dock_seen`, so a reload keeps it).
--
-- Entry: { k (unique key: "app:" .. desktop id, or "win:" .. app id), id (desktop id or nil),
-- app_id, name, icon (theme name or path, or nil: strip.lua draws the initial), pinned, wins
-- (window ids, in mantle.windows' order), focused, urgent }.
--
-- A click on an app with no window launches it; on a running one it focuses its window, or its next
-- one when one of its windows has the focus already, cycling through them. A middle click opens a
-- new window: the entry's own "new window" action when it declares one, else a second launch
-- (which a single-instance app hands to its running process). Launches go through Act.run; focusing
-- a window acts on the compositor only and goes direct, as the workspace beads do.
local Act = require("lib.act")
local M = {}

local seen = state("dock_seen", {}) -- keys of running apps that are not pins, oldest first
local last = state("dock_last", {}) -- key -> the window of that app that last had the focus

local function lower(s) return type(s) == "string" and s:lower() or "" end

-- The desktop entry a pin names: its id exactly, else the id case-blind, else a window app id that
-- resolves to one.
local function find_pin(apps, pin)
    if type(pin) ~= "string" or pin == "" then return nil end
    pin = pin:gsub("%.desktop$", "")
    local entries = apps.entries or {}
    for _, e in ipairs(entries) do if e.id == pin then return e end end
    local lp = lower(pin)
    for _, e in ipairs(entries) do if lower(e.id) == lp then return e end end
    local i = (apps.by_app_id or {})[pin]
    return i and entries[i] or nil
end

-- The key and entry a window belongs to.
local function owner(apps, w)
    local i = (apps.by_app_id or {})[w.app_id or ""]
    local e = i and (apps.entries or {})[i] or nil
    if e then return "app:" .. e.id, e end
    return "win:" .. ((w.app_id ~= nil and w.app_id ~= "") and w.app_id or "?"), nil
end

-- The shell's own windows (the settings window, setwin.lua) are no apps on the stroke.
local OWN = { ["ink-settings"] = true }
local function windows_of(ws)
    local out = {}
    for _, w in ipairs((type(ws) == "table" and ws.windows) or {}) do
        if not OWN[w.app_id or ""] then out[#out + 1] = w end
    end
    return out
end

-- `pinned`: the settings' list (anything else is no pins).
function M.model(pinned)
    pinned = type(pinned) == "table" and pinned or {}

    -- Remember the order running apps first came in and which window of each last had the focus.
    local function note(ws)
        local apps = mantle.applications:get() or {}
        local s, known, changed = {}, {}, false
        for _, k in ipairs(seen:get() or {}) do known[k] = true end
        local live = {}
        for _, w in ipairs(windows_of(ws)) do live[(owner(apps, w))] = true end
        for _, k in ipairs(seen:get() or {}) do
            if live[k] then s[#s + 1] = k else changed = true end
        end
        for _, w in ipairs(windows_of(ws)) do
            local k = owner(apps, w)
            if not known[k] then known[k] = true; s[#s + 1] = k; changed = true end
        end
        if changed then seen:set(s) end
        for _, w in ipairs(windows_of(ws)) do
            if w.focused then
                local k = owner(apps, w)
                local l = last:get() or {}
                if l[k] ~= w.id then
                    local n = {}
                    for a, b in pairs(l) do if live[a] then n[a] = b end end
                    n[k] = w.id
                    last:set(n)
                end
            end
        end
    end
    mantle.windows:on_change(note)
    timer(1, function() note(mantle.windows:get()) end)

    M.items = computed({ mantle.applications, mantle.windows, seen }, function(apps, ws, order)
        apps = apps or {}
        local by, out = {}, {}
        local function add(k, e, pin)
            if by[k] then
                by[k].pinned = by[k].pinned or pin
                return by[k]
            end
            local item = { k = k, id = e and e.id or nil, name = e and e.name or nil, icon = e and e.icon or nil,
                pinned = pin, wins = {}, focused = false, urgent = false }
            by[k] = item
            out[#out + 1] = item
            return item
        end
        for _, p in ipairs(pinned) do
            local e = find_pin(apps, p)
            if e then add("app:" .. e.id, e, true) end
        end
        -- Running apps that are no pins, in the order they first came (unknown ones last).
        local groups, gorder = {}, {}
        for _, w in ipairs(windows_of(ws)) do
            local k, e = owner(apps, w)
            if not groups[k] then groups[k] = { e = e, w = {} }; gorder[#gorder + 1] = k end
            table.insert(groups[k].w, w)
        end
        local rank = {}
        for i, k in ipairs(order or {}) do rank[k] = i end
        table.sort(gorder, function(a, b) return (rank[a] or math.huge) < (rank[b] or math.huge) end)
        for _, k in ipairs(gorder) do
            local g = groups[k]
            local item = by[k] or add(k, g.e, false)
            for _, w in ipairs(g.w) do
                item.wins[#item.wins + 1] = w.id
                item.app_id = item.app_id or w.app_id
                if w.focused then item.focused = true end
                if w.urgent then item.urgent = true end
                if not item.name then item.name = (w.app_id ~= nil and w.app_id ~= "") and w.app_id or (w.title or "?") end
            end
        end
        return out
    end, {})

    -- Pins that name no installed entry, for `mantle call stroke`.
    M.missing = mantle.applications:map(function(apps)
        local o = {}
        for _, p in ipairs(pinned) do if not find_pin(apps or {}, p) then o[#o + 1] = tostring(p) end end
        return o
    end, {})
    return M
end

local function entry(id)
    for _, e in ipairs((mantle.applications:get() or {}).entries or {}) do if e.id == id then return e end end
end

-- A left click.
function M.click(item)
    if not item then return end
    if #item.wins == 0 then
        if item.id then Act.run("launch " .. item.id, function() mantle.applications:launch(item.id) end) end
        return
    end
    local at = 0
    local ws = windows_of(mantle.windows:get())
    for i, id in ipairs(item.wins) do
        for _, w in ipairs(ws) do if w.id == id and w.focused then at = i end end
    end
    local id
    if at > 0 then
        id = item.wins[at % #item.wins + 1]
    else
        local l = (last:get() or {})[item.k]
        for _, w in ipairs(item.wins) do if w == l then id = l end end
        id = id or item.wins[1]
    end
    mantle.windows:focus(id)
end

-- A middle click: a new window.
function M.middle(item)
    if not (item and item.id) then return end
    local e = entry(item.id)
    for _, a in ipairs(e and e.actions or {}) do
        local k = lower(a.key):gsub("[_%s]", "-")
        if k == "new-window" or lower(a.name) == "new window" then
            return Act.run("launch " .. item.id .. " " .. a.key, function() mantle.applications:launch_action(item.id, a.key) end)
        end
    end
    Act.run("launch " .. item.id .. " (new window)", function() mantle.applications:launch(item.id) end)
end

-- What the tooltip says.
function M.tip(item)
    if not item then return "" end
    local n = #item.wins
    local s = item.name or "?"
    if n > 1 then s = s .. "  ·  " .. n .. " windows" end
    return s
end

return M
