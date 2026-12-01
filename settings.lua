-- Ink's settings. Save to apply: a new `edge` sends the ink round to it, a new `ink` colour
-- spreads through every stroke. `gaps` is niri's `layout { gaps }`, which the shell can't read: the
-- band that brings the workspace drops out reaches over the reserve and the gap, never a window.
--
-- Optional:
--   screen = "eDP-1"                   the output Ink draws on (`niri msg outputs`); unset, or not
--                                      connected, the first screen
--   wallpaper = "/abs/path/to/picture.jpg"  redrawn as ink on the paper (or "~/..."); unset or
--                                      unreadable, plain paper
--   weather = { city = "Cairo", lat = 30.04, lon = 31.24 }  the weather on the stroke, from
--                                      Open-Meteo at most every 30 minutes; the city only names it.
--                                      Unset (or without numeric lat and lon), no weather
--   pinned = { "firefox", "kitty" }    apps kept on the stroke, by desktop id (the .desktop file's
--                                      name without the suffix); running apps join them. A name
--                                      that matches no installed app is left out (`mantle call
--                                      stroke` lists it under `missing`)
--
-- The session (session.lua). These act on the real machine, so they stay off until the owner turns
-- them on live (shell/NOTES.md, "Session: turning it on"); a dry shell ignores them:
--   lock_screen = true                 the lock screen; any suspend then locks first
--   polkit = true                      Ink answers polkit's password prompts
--   idle = true                        dim, lock, suspend after these many seconds without input
--   idle_dim = 300, idle_lock = 360, idle_suspend = 1800   (0 turns that stage off)
--
-- Personal values go in ~/.config/ink/settings.lua, the same shape, applied after this file. It
-- reaches the shell through `shell/user`, a symlink to ~/.config/ink that each checkout makes:
-- `ln -s ~/.config/ink shell/user`.
---@diagnostic disable: lowercase-global
return function(_ENV)
    edge = "top" -- "top", "left" or "bottom"
    ink = "#121118"
    gaps = 11
end
