-- Ink's colours by role, for day and night. Night paper follows the system's dark mode
-- (`mantle.appearance`), so every module takes its colours from here as signals and writes no
-- colour literal of its own.
--
-- Roles, not hues:
--   paper  the ground (shaders/paper.frag)
--   fill   what the goo's rects are filled with, before shaders/ink.frag turns it into ink
--   body   the ink's body as it looks on screen: draw a thing that must match the ink in this
--   pen    lettering and lines drawn on the ink, knocked out of it
--   verm   warnings only (urgent, critical)
-- Night as rigs/icons measured it: the stroke turns pale on dark paper and the lettering takes the
-- night paper's colour. Not yet shown to the owner.
local M = {}

M.DAY = {
    paper = "#f3eee3", fill = "#121118", body = "#262530", pen = "#f3eee3", verm = "#b5452f",
    ink = { thr = 0.5, lift = { 20 / 255, 20 / 255, 24 / 255 }, body = { 0.62, 0.96 }, halo = { 0.25, 0.22, 0.2, 0.07 }, grain = 0.05 },
    grain = 0.075, fibre = 0.05,
}
M.NIGHT = {
    paper = "#1b1a1f", fill = "#f2ede2", body = "#e8e2d4", pen = "#1b1a1f", verm = "#b5452f",
    ink = { thr = 0.5, lift = { -10 / 255, -11 / 255, -14 / 255 }, body = { 0.62, 0.96 }, halo = { 0.9, 0.88, 0.83, 0.07 }, grain = 0.05 },
    grain = 0.075, fibre = 0.03,
}

-- `mantle set palette_force '"night"'` (or "day") overrides the system for tests; "" follows it.
-- A bed's private bus has no portal, so the system says "default" there, which is day.
local force = state("palette_force", "")
M.night = computed({ mantle.appearance, force }, function(a, f)
    if f == "night" then return true end
    if f == "day" then return false end
    return (a and a.color_scheme) == "dark"
end)
M.reduced_motion = mantle.appearance:map(function(a) return a.reduced_motion == true end, false)

-- The palette now, as one signal of a table (M.DAY or M.NIGHT, `fill` replaced by the settings'
-- ink by day when given).
function M.of(day_fill)
    return M.night:map(function(n)
        if n then return M.NIGHT end
        if not day_fill or day_fill == M.DAY.fill then return M.DAY end
        local p = {}
        for k, v in pairs(M.DAY) do p[k] = v end
        p.fill = day_fill
        return p
    end)
end

-- One role as a signal of its colour: `background = Pal.role(pal, "pen")`.
function M.role(pal, name)
    return pal:map(function(p) return p[name] end)
end

-- "#rrggbb" to { r, g, b } in 0..1, for shader params.
function M.rgb(hex)
    return { tonumber(hex:sub(2, 3), 16) / 255, tonumber(hex:sub(4, 5), 16) / 255, tonumber(hex:sub(6, 7), 16) / 255 }
end

return M
