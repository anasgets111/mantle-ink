-- The shell's own windows (the settings window, setwin.lua), which are no apps: they fill no bead,
-- show in no drop, make no workspace urgent and never take the ⊕'s empty workspace from it. The one
-- definition: setwin.lua opens its window with `M.SETTINGS` as its app id, and ws.lua leaves every
-- window `M.is` names out of the workspaces it builds from `mantle.windows` (drops.lua, the tips and
-- the marks read the beads from there). Before model B the dock had this filter (f87a31f).
local M = {}

M.SETTINGS = "ink-settings"
local OWN = { [M.SETTINGS] = true }

-- True for one of the shell's own windows (a `mantle.windows` entry).
function M.is(w) return type(w) == "table" and OWN[w.app_id or ""] == true end

return M
