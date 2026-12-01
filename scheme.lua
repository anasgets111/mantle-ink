-- Dark mode: the system's colour scheme, as the default config set it, with
-- `gsettings set org.gnome.desktop.interface color-scheme prefer-dark|prefer-light`. Ink doesn't
-- switch itself: its night paper follows the system through `mantle.appearance` (lib/palette.lua),
-- as do the apps that follow the portal, so this only writes the system preference.
--
-- One echo for quick settings' switch and the settings window's Dark/Light pair, so the two never
-- disagree: what they show is the value last set, for K.echo's hold, then the portal's own reading
-- again. A bed has no portal (always "default", which is light), so there the value springs back.
-- `palette_force` moves the paper, not this: it reads the system, not Pal.night.
local K = require("cards.kit")
local Act = require("lib.act")
local M = {}

-- The system prefers dark: the portal's color_scheme is "dark" ("default" means no preference,
-- which the portal treats as light).
M.system = mantle.appearance:map(function(a) return (a and a.color_scheme) == "dark" end, false)

-- Writes the system preference (through Act.run: a dry shell only logs "color-scheme prefer-dark").
function M.write(dark)
    local v = dark and "prefer-dark" or "prefer-light"
    Act.run("color-scheme " .. v, function()
        process.capture("gsettings", { "set", "org.gnome.desktop.interface", "color-scheme", v }, function(out, code)
            if code ~= nil and code ~= 0 then log.warn("color-scheme " .. v .. ": gsettings exited " .. tostring(code) .. " " .. tostring(out)) end
        end)
    end)
end

-- What the controls show, and their setter.
M.dark, M.set_dark = K.echo("scheme_dark", M.system, M.write)

return M
