-- Desktop entries behind windows (drops.lua) and tray items (tray.lua): `M.entry` resolves an app
-- id through `mantle.applications.by_app_id`, `M.app_of` wraps it for a window, `M.tip` names a
-- window for its tooltip, and `M.focus` focuses it. Since 2026-12-01 (DESIGN.md, model B) no app
-- sits on the stroke: running apps show in their workspace's drop, and the launcher launches; there
-- are no pinned apps.
--
-- Focusing a window acts on the compositor only and goes direct, as the workspace beads do.
local M = {}

-- The desktop entry for `app_id` in `apps` (defaulting to `mantle.applications:get()`), exact match
-- first then case-folded (`by_app_id` folds guesses). Returns the `AppSummary` or nil.
function M.entry(apps, app_id)
    if apps == nil then apps = mantle.applications:get() end
    local by = type(apps) == "table" and apps.by_app_id or nil
    if by == nil or type(app_id) ~= "string" or app_id == "" then return nil end
    local i = by[app_id] or by[app_id:lower()]
    return i and apps.entries and apps.entries[i] or nil
end

-- The desktop entry window `w` belongs to: { id, name, icon } (icon: theme name or path, or nil:
-- drops.lua draws the initial).
function M.app_of(w, apps)
    local e = M.entry(apps, w.app_id)
    if e then return { id = e.id, name = e.name, icon = e.icon } end
    local name = (w.app_id ~= nil and w.app_id ~= "") and w.app_id or (w.title ~= "" and w.title or "?")
    return { name = name }
end

function M.focus(id)
    if id then mantle.windows:focus(id) end
end

-- What the tooltip says of window `w` with app `a`: its title, and the app's name when the title
-- doesn't hold it.
function M.tip(w, a)
    local t, n = w.title or "", (a and a.name) or ""
    if t == "" then return n ~= "" and n or "Window" end
    if n ~= "" and not t:lower():find(n:lower(), 1, true) then return t .. "  ·  " .. n end
    return t
end

return M
