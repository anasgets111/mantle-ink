-- The apps behind the windows, for the workspace drops (drops.lua): which desktop entry a window
-- belongs to (its name and icon), what the tooltip says, and focusing a window. Since 2026-12-01
-- (DESIGN.md, model B) no app sits on the stroke: running apps show in their workspace's drop, and
-- the launcher launches. The settings' `pinned` list has no home now: settings.lua and the settings
-- window still read and write it, and nothing uses it.
--
-- A window's app: `mantle.applications.by_app_id` resolves its app id to a desktop entry; a window
-- with none is its app id (or title). Focusing a window acts on the compositor only and goes direct,
-- as the workspace beads do.
local M = {}

-- The desktop entry window `w` belongs to: { id, name, icon } (icon: theme name or path, or nil:
-- drops.lua draws the initial).
function M.app_of(w)
    local apps = mantle.applications:get() or {}
    local i = (apps.by_app_id or {})[w.app_id or ""]
    local e = i and (apps.entries or {})[i] or nil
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
