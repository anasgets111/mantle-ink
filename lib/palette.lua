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
-- night paper's colour.
--
-- The switch: every colour fades over FADE, together. A shader's `params` snap (rigs/night), so the
-- two shaders take both days' values at once and blend them by `progress` (M.progress), which
-- tweens in step with the fills on the same entry.
local M = {}

-- `tint`: what paper.frag mixes its grain, fibres and vignette towards (rgb in 0..1). Day is
-- shaders/paper.frag's own; night is rigs/paper's night form (night paper x 1.9 + 0.08, x 1.6 + 0.06 and
-- x 0.55), so at night the vignette darkens.
M.DAY = {
    paper = "#f3eee3", fill = "#121118", body = "#262530", pen = "#f3eee3", verm = "#b5452f",
    ink = { thr = 0.5, lift = { 20 / 255, 20 / 255, 24 / 255 }, body = { 0.62, 0.96 }, halo = { 0.25, 0.22, 0.2, 0.07 }, grain = 0.05 },
    grain = 0.075, fibre = 0.05, vignette = 0.09,
    tint = { grain = { 0.42, 0.37, 0.29 }, fibre = { 0.50, 0.44, 0.34 }, vignette = { 0.478, 0.416, 0.314 } },
}
M.NIGHT = {
    paper = "#1b1a1f", fill = "#f2ede2", body = "#e8e2d4", pen = "#1b1a1f", verm = "#b5452f",
    ink = { thr = 0.5, lift = { -10 / 255, -11 / 255, -14 / 255 }, body = { 0.62, 0.96 }, halo = { 0.9, 0.88, 0.83, 0.07 }, grain = 0.05 },
    grain = 0.075, fibre = 0.03, vignette = 0.09,
    tint = { grain = { 0.281, 0.274, 0.311 }, fibre = { 0.229, 0.223, 0.255 }, vignette = { 0.058, 0.056, 0.067 } },
}

-- The inks the settings window offers for `ink` (the day fill), darkest first. All dark: the ink
-- pass thresholds the fill and the wallpaper's drawing was levelled against #121118, so a light
-- ink would read as a wash. Any "#rrggbb" can still be typed in the window or saved by hand.
M.INKS = {
    { name = "Lamp black", hex = M.DAY.fill },
    { name = "Indigo", hex = "#1c2440" },
    { name = "Iron gall", hex = "#2a2118" },
    { name = "Oxblood", hex = "#3a1a1c" },
    { name = "Bottle green", hex = "#16281f" },
    { name = "Aubergine", hex = "#291c30" },
}

-- `mantle set palette_force '"night"'` (or "day") overrides the system for tests; "" follows it.
-- A bed's private bus has no portal, so the system says "default" there, which is day.
local force = state("palette_force", "")
M.night = computed({ mantle.appearance, force }, function(a, f)
    if f == "night" then return true end
    if f == "day" then return false end
    return (a and a.color_scheme) == "dark"
end)
-- `mantle set motion_force '"reduced"'` (or "full") overrides the system's reduced motion the
-- same way.
local motion = state("motion_force", "")
M.reduced_motion = computed({ mantle.appearance:map(function(a) return a.reduced_motion == true end, false), motion },
    function(r, f)
        if f == "reduced" then return true end
        if f == "full" then return false end
        return r == true
    end)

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

-- One role as a signal of its colour: `background = Pal.role(pal, "pen")`. `alpha` ("99") is
-- appended to the hex.
function M.role(pal, name, alpha)
    return pal:map(function(p) return p[name] .. (alpha or "") end)
end

-- "#rrggbb" to { r, g, b } in 0..1, for shader params.
function M.rgb(hex)
    return { tonumber(hex:sub(2, 3), 16) / 255, tonumber(hex:sub(4, 5), 16) / 255, tonumber(hex:sub(6, 7), 16) / 255 }
end

-- ---------------------------------------------------------------------------------------------
-- The switch

M.FADE = { duration = 1400, easing = "in_out_sine" }
M.SNAP = { duration = 1 }

-- The shaders' night blend: 0 by day, 1 by night. Animate it with M.fade (`effect` on an
-- effect.shader, `progress` on a shader node).
M.progress = M.night:map(function(n) return n and 1 or 0 end)

-- Until the system's scheme is first known, a change snaps: a shell that starts on a dark desktop
-- must not fade in from day. Named state, so a reload keeps it; a fresh start begins unready.
local ready = state("palette_ready", false)
if not ready:get() then
    local armed = false
    local function arm()
        if armed then return end
        armed = true
        timer(300, function() ready:set(true) end)
    end
    if mantle.appearance:get() ~= nil then arm() end
    mantle.appearance:on_change(arm)
    timer(3000, arm) -- a session without a portal never pushes
end

-- A palette turn under way: true from the evaluation that sees the scheme change until its fade has
-- run out. `turned` only wakes this up again when it has.
local turned = state("palette_turned", 0)
local last, since = nil, -math.huge
M.turning = computed({ M.night, turned }, function(n)
    n = n == true
    local now = mantle.clock:now()
    if last ~= nil and n ~= last then
        since = now
        timer(M.FADE.duration + 80, function() turned:set(turned:get() + 1) end)
    end
    last = n
    return now - since < (M.FADE.duration + 40) / 1000
end, false)

-- The palette for colours the engine can't tween (a textfield's `placeholder_color`, `caret` and
-- `selection`): it turns half way through FADE, where the ink and the paper meet in one grey and a
-- snap shows least. Snapped at once, the launcher's placeholder took the night pen at 40 ms and
-- vanished on the still dark card for 300 ms (build/night/v2/strip-day-night-launch.png). Named
-- state; every evaluation that finds it behind schedules the catch-up again (a reload drops timers).
local mid = state("palette_mid", false)
local function catch_up()
    local n = M.night:get() == true
    if mid:get() == n then return end
    timer(ready:get() and math.floor(M.FADE.duration / 2) or 1, function() mid:set(M.night:get() == true) end)
end
M.night:on_change(catch_up)
catch_up()
M.mid = mid:map(function(n) return n and M.NIGHT or M.DAY end)

-- The entry for a colour that changes only when the palette turns: FADE once ready, else SNAP.
M.fade = ready:map(function(r) return r and M.FADE or M.SNAP end)

-- The entry for a colour that also changes for its own reasons (an urgent bead, a switch): FADE
-- while the palette turns, `fast` otherwise (SNAP when nil), SNAP until ready.
function M.entry(fast)
    return computed({ ready, M.turning }, function(r, t)
        if not r then return M.SNAP end
        if t then return M.FADE end
        return fast or M.SNAP
    end, M.SNAP)
end

-- The ink pass's params (shaders/ink.frag): both days' values, blended there by `progress`.
-- `over` replaces values for both (the collar's pass has no lift and no halo).
function M.ink_params(over)
    local d, n = M.DAY.ink, M.NIGHT.ink
    local p = { thr = d.thr, lift = d.lift, body = d.body, halo = d.halo, grain = d.grain,
        thr_n = n.thr, lift_n = n.lift, body_n = n.body, halo_n = n.halo, grain_n = n.grain }
    for k, v in pairs(over or {}) do p[k], p[k .. "_n"] = v, v end
    return p
end

-- The paper's params (shaders/paper.frag): both days' values, blended there by `progress`.
function M.paper_params()
    local d, n = M.DAY, M.NIGHT
    return {
        paper = M.rgb(d.paper), grain = d.grain, fibre = d.fibre, vignette = d.vignette,
        grain_tint = d.tint.grain, fibre_tint = d.tint.fibre, vignette_tint = d.tint.vignette,
        paper_n = M.rgb(n.paper), grain_n = n.grain, fibre_n = n.fibre, vignette_n = n.vignette,
        grain_tint_n = n.tint.grain, fibre_tint_n = n.tint.fibre, vignette_tint_n = n.tint.vignette,
    }
end

return M
