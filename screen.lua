-- The one screen Ink draws on (SCOPE.md: one screen, a setting chooses which). `settings.lua`'s
-- `screen = "eDP-1"` names an output; unset, not connected or gone, it is the first screen. Every
-- surface takes `output = Sc.output`, and the geometry takes `Sc.W` and `Sc.H`.
--
-- A panel's `output` is structural, read once per evaluation, and an output change re-evaluates
-- the config (docs: surfaces, hotplug), so the pick is made here, at the top of each evaluation,
-- and is only ever a connected name: an unknown one would create nothing. While no screen is known
-- the surfaces keep the default output ("all": none, or the one there is) and a 1920x1200 frame.
local M = {}

-- The setting, read on its own: ws.lua needs the pick in maps that may run before shell.lua has
-- applied the settings. A file that fails to load leaves it unset (shell.lua reports why).
local want
do
    local ok, apply = pcall(require, "settings")
    local t = {}
    if ok and type(apply) == "function" then pcall(apply, t) end
    -- The owner's settings too (userdir.lua), as shell.lua applies them: a `screen` saved there wins.
    require("userdir").apply(t)
    if type(t.screen) == "string" and t.screen ~= "" then want = t.screen end
end
M.want = want

local screens = mantle.screens:get() or {}
local pick
if want then
    for _, s in ipairs(screens) do
        if s.name == want then pick = s; break end
    end
    if not pick then
        local names = {}
        for _, s in ipairs(screens) do names[#names + 1] = s.name end
        log.warn(string.format("screen: settings name %q, which is not connected (connected: %s); using the first",
            want, #names > 0 and table.concat(names, ", ") or "none"))
    end
end
pick = pick or screens[1]

M.screen = pick
M.name = pick and pick.name or nil -- nil while no screen is known
M.output = M.name or "all"
M.W = pick and pick.width or 1920
M.H = pick and pick.height or 1200
-- Why this screen: "setting", "first" (no setting) or "fallback" (the named one is not connected).
M.why = (want and pick and pick.name == want) and "setting" or (want and "fallback" or "first")

-- For `mantle call world`.
function M.report()
    local names = {}
    for _, s in ipairs(mantle.screens:get() or {}) do names[#names + 1] = s.name end
    return { want = M.want, name = M.name, output = M.output, size = { M.W, M.H }, why = M.why, connected = names }
end

return M
