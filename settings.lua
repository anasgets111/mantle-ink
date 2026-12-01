-- Ink's settings. Save to apply: a new `edge` sends the ink round to it, a new `ink` colour
-- spreads through every stroke. `gaps` is niri's `layout { gaps }`, which the shell can't read: the
-- band that brings the workspace drops out reaches over the reserve and the gap, never a window.
--
-- Optional:
--   screen = "eDP-1"                   the output Ink draws on (`niri msg outputs`); unset, or not
--                                      connected, the first screen
--   wallpaper = "/abs/path/to/picture.jpg"  redrawn as ink on the paper (or "~/..."); unset or
--                                      unreadable, plain paper
--
-- Personal values go in ~/.config/ink/settings.lua, the same shape, applied after this file. It
-- reaches the shell through `shell/user`, a symlink to ~/.config/ink that each checkout makes:
-- `ln -s ~/.config/ink shell/user`.
return function(_ENV)
    edge = "top" -- "top", "left" or "bottom"
    ink = "#121118"
    gaps = 11
end
