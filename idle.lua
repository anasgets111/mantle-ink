-- Idle: dim, then lock, then suspend, each after its own number of seconds without input (the
-- settings' `idle_dim`, `idle_lock`, `idle_suspend`, all counted from the last input; 0 turns a
-- stage off), and a keep-awake switch (quick settings) that holds a logind idle inhibitor.
--
-- The chain is Mantle's idle thresholds (capabilities/idle.md), registered at the top of each
-- evaluation and only behind the gate: `idle = true` in the settings and a shell that is not dry.
-- With the gate off nothing here touches `mantle.idle` at all, since any method, `:get` included,
-- starts the capability. Mantle honours idle inhibitors itself: while anything holds one (keep
-- awake, a video), no threshold fires.
--
--   dim      an ink wash over the screen (the `dim` panel, and over the lock screen too); the first
--            input lifts it. Nothing on the machine changes (no backlight write)
--   lock     session.lua's lock_now, which locks only when the lock gate is on too
--   suspend  `systemctl suspend` through Act.run, skipped while something blocks sleep (a
--            `systemd-inhibit --what=sleep`); with the lock declared, the engine locks first
--
-- In a dry shell the stages can be walked by hand: `mantle call idle_sim dim` (or lock, suspend,
-- resume) runs the same callbacks the thresholds would, so the dry log shows what would happen.
local Act = require("lib.act")
local M = {}

M.DEFAULTS = { idle_dim = 300, idle_lock = 360, idle_suspend = 1800 }

-- Keep awake: named state, so a reload keeps it. `held` says whether our inhibitor is out (holds
-- are counted, and survive reloads), so one switch never takes two or releases one it never took.
M.awake = state("keep_awake", false)
local held = state("keep_awake_held", false)
local function sync()
    local want = M.awake:get() == true
    if want == (held:get() == true) then return end
    held:set(want)
    if want then
        Act.run("idle.inhibit keep-awake", function() mantle.idle:inhibit("Keep awake (Ink)") end)
    else
        Act.run("idle.release keep-awake", function() mantle.idle:release_inhibit() end)
    end
end
function M.set_awake(on)
    M.awake:set(on == true)
    sync()
end
M.held = held

-- Whether the wash is down now, and whether the dim panel is mapped (it lingers while the wash
-- lifts, then unmaps, so no empty overlay sits over a fullscreen video).
M.dimmed = state("idle_dimmed", false)
M.mapped = state("idle_dim_mapped", false)
local function dim(on)
    M.dimmed:set(on)
    if on then M.mapped:set(true)
    else timer(400, function() if not M.dimmed:get() then M.mapped:set(false) end end) end
end
if not M.dimmed:get() and M.mapped:get() then timer(400, function() if not M.dimmed:get() then M.mapped:set(false) end end) end

-- The settings' timeouts, checked: whole seconds from 1 to 4294967, 0 or false for off.
function M.timeouts(S)
    local t = {}
    for k, d in pairs(M.DEFAULTS) do
        local v = S[k]
        if v == false then v = 0 end
        if type(v) ~= "number" or v ~= v or v < 0 then v = d end
        v = math.floor(v)
        if v > 4294967 then v = 4294967 end
        t[k] = v
    end
    return t
end

-- o = { S, gate (boolean), lock_now (fn(why)) }. Registers the chain when the gate is on; returns
-- what `mantle call session` reports.
local fired = state("idle_fired", "")
function M.build(o)
    local t = M.timeouts(o.S)
    local stages = {
        dim = { on = function() dim(true) end, off = function() dim(false) end },
        lock = { on = function() o.lock_now("idle") end },
        suspend = { on = function()
            local s = o.gate and mantle.idle:get() or nil
            if s and s.sleep_inhibited then
                log.info("idle: suspend skipped, something blocks sleep")
                return
            end
            Act.run("suspend (idle)", function() process.detach("systemctl", { "suspend" }) end)
        end },
    }
    local function stage(name, on)
        local s = stages[name]
        if on then fired:set(name) end
        if on and s.on then s.on() elseif not on and s.off then s.off() end
    end
    local ORDER = { { "dim", t.idle_dim }, { "lock", t.idle_lock }, { "suspend", t.idle_suspend } }
    if o.gate then
        for _, e in ipairs(ORDER) do
            local name, secs = e[1], e[2]
            if secs > 0 then
                mantle.idle:register_threshold(secs, function() stage(name, true) end, function() stage(name, false) end)
            end
        end
        -- A reload while the wash is down keeps it until input; a respawn starts undimmed.
    end
    -- By hand, in a dry shell only.
    action("idle_sim", function(which)
        if not Act.dry then return { error = "idle_sim runs only in a dry shell (INK_DRY=1)" } end
        if which == "resume" then
            for _, e in ipairs(ORDER) do stage(e[1], false) end
            fired:set("")
        elseif stages[which] then
            stage(which, true)
        else
            return { error = "idle_sim dim|lock|suspend|resume" }
        end
        return { fired = fired:get(), dimmed = M.dimmed:get() }
    end)
    return function()
        return { gate = o.gate, timeouts = t, dimmed = M.dimmed:get(), last = fired:get(),
            keep_awake = M.awake:get(), held = held:get() }
    end
end

-- The dim panel: a wash of `wash` over the screen, click-through (no hit area, so no input region:
-- the first motion reaches niri, which ends the idle period). o = { output, wash, shown }.
function M.panel(o)
    return panel {
        id = "dim",
        layer = "overlay",
        output = o.output,
        anchor = { top = true, bottom = true, left = true, right = true },
        exclusive_zone = "ignore",
        keyboard_interactivity = "none",
        visible = o.mapped,
        child = rect {
            width = "fill", height = "fill", hittable = false, background = o.wash,
            opacity = o.shown:map(function(d) return d and 0.58 or 0 end),
            animate = o.shown:map(function(d)
                return { opacity = d and { duration = 2400, easing = "in_out_sine", from = 0 } or { duration = 160 } }
            end),
        },
    }
end

return M
