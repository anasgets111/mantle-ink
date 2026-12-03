-- The session: the lock screen (lock.lua), the polkit prompt (polkit.lua), idle (idle.lua) and the
-- power menu (power.lua), as the shell takes them: one call builds them and hands back what goes
-- where (shell.lua holds only the hooks).
--
-- These reach the real machine even from a bed, so the real wiring sits behind three settings, all
-- off by default, and a dry shell (INK_DRY=1) never has any of them, whatever the settings say:
--
--   lock_screen = true   declares the `lock` surface: `mantle.lock:lock()` can lock, and any
--                        suspend locks first (the engine's lock-before-sleep)
--   polkit = true        reads `mantle.polkit`, which registers Mantle as the session's polkit
--                        agent, and declares the prompt's polkit field
--   idle = true          registers the idle chain's thresholds
--
-- Previews draw the same builders from stand-ins, with nothing real behind them:
--   mantle set preview '"lock"'     the lock screen, on an overlay panel
--   mantle set preview '"polkit"'   the polkit prompt, a stand-in request
--   mantle set preview '"dim"'      the idle wash
--   mantle set preview '""'         off (Escape on an empty field, or Cancel, also closes)
--   mantle call preview_wrong       a wrong password: the nib for 0.7 s, then the run and the words
--   mantle call idle_sim dim        (lock, suspend, resume) walks the idle chain, in a dry shell only
-- `mantle call session` reports the gates, the previews, idle and the power menu.
local Pal = require("lib.palette")
local Act = require("lib.act")
local Lock = require("lock")
local Polkit = require("polkit")
local Idle = require("idle")
local Power = require("power")
local Paper = require("paper")
local M = {}

M.USER = os.getenv("USER") or ""

-- ctx = { S (the settings), pop, edge, W, H, anchor (the power mark's), fill, pal, seen, output }
function M.build(ctx)
    local S = ctx.S
    -- The gates: true only when the settings say exactly true and the shell is not dry.
    local gate = {
        lock_screen = S.lock_screen == true and not Act.dry,
        polkit = S.polkit == true and not Act.dry,
        idle = S.idle == true and not Act.dry,
    }
    local pal = Pal.mid
    local preview = state("preview", "")
    -- The idle wash: the day's ink by day, the night paper by night; either darkens.
    local wash = Pal.night:map(function(n) return n and Pal.NIGHT.paper or Pal.DAY.fill end)

    -- Lock, or say why not. A refused `lock()` sets mantle.rescue, so with the gate off it is never
    -- called.
    local function lock_now(why)
        if gate.lock_screen then
            Act.run("lock (" .. why .. ")", function() mantle.lock:lock() end)
        else
            Act.run("lock (" .. why .. "): lock_screen is off, nothing to lock with", function()
                log.warn("lock: asked (" .. why .. ") but the settings leave lock_screen off")
            end)
        end
    end
    action("lock", function() lock_now("keybind") end)

    -- The backdrop, per output: the drawn paper on Ink's screen, plain paper elsewhere.
    local function backdrop(output)
        return Paper.still { W = "fill", H = "fill", ink = S.ink, drawing = output == ctx.output or ctx.output == "all" }
    end

    -- Stand-ins for the previews: a wrong password bumps `attempts` after the nib has turned a while.
    local pv = state("preview_state", { attempts = 0, error = "", busy = false, uid = 1000 })
    local function pv_set(k, v)
        local t = {}
        for a, b in pairs(pv:get() or {}) do t[a] = b end
        t[k] = v
        pv:set(t)
    end
    preview:on_change(function() pv:set({ attempts = 0, error = "", busy = false, uid = 1000 }) end)
    action("preview_wrong", function()
        if preview:get() ~= "lock" and preview:get() ~= "polkit" then return { error = "no lock or polkit preview showing" } end
        pv_set("busy", true)
        pv_set("error", "")
        timer(700, function()
            local t = pv:get() or {}
            pv_set("attempts", (t.attempts or 0) + 1)
            pv_set("error", "authentication failed")
            pv_set("busy", false)
        end)
        return { attempts = (pv:get().attempts or 0) + 1 }
    end)
    local function close_preview() preview:set("") end

    local dim = computed({ Idle.dimmed, preview }, function(d, p) return d == true or p == "dim" end)
    local surfaces = {}

    -- The lock.
    if gate.lock_screen then
        -- Locking closes any popup, so a power countdown (power.lua) is cancelled, never left to run
        -- out behind the lock where its Cancel can't be reached.
        mantle.lock:on_change(function(l)
            if type(l) == "table" and l.active == true and ctx.pop:get() ~= "" then ctx.pop:set("") end
        end)
        surfaces[#surfaces + 1] = Lock.surface { pal = pal, fill = ctx.fill, wash = wash, dim = dim, backdrop = backdrop, user = M.USER }
    end
    local lock_pv = computed({ preview, pv }, function(p, t)
        return Lock.norm({ active = p == "lock", attempts = t.attempts, error = t.error, authenticating = t.busy })
    end)
    surfaces[#surfaces + 1] = Lock.preview { pal = pal, fill = ctx.fill, wash = wash, dim = dim, backdrop = backdrop, user = M.USER,
        output = ctx.output, lock = lock_pv, shown = preview:map(function(p) return p == "lock" end), close = close_preview }

    -- Polkit: the real request behind the gate, else only the stand-in. The field's target is fixed
    -- per evaluation, so with the gate off no field ever names polkit.
    local fake = computed({ preview, pv }, function(p, t)
        if p ~= "polkit" then return Polkit.NONE end
        return Polkit.norm({ active = true,
            message = "Authentication is required to change the system time zone.",
            action_id = "org.freedesktop.timedate1.set-timezone",
            identities = { { name = M.USER, uid = 1000 }, { name = "root", uid = 0 } }, identity = t.uid or 1000,
            authenticating = t.busy, error = t.error, messages = {} }, true)
    end)
    local fake_wrong = pv:map(function(t) return t.attempts or 0 end)
    local req, wrong, cancel, pick
    if gate.polkit then
        local live, live_wrong, live_cancel, live_pick = Polkit.live()
        req = computed({ live, fake }, function(l, f) return l.active and l or f end)
        -- A sum, so the value moves only on a bump (C.password plays the run on any new truthy value);
        -- the live counter goes back to 0 when a request ends.
        wrong = computed({ live_wrong, fake_wrong }, function(a, b) return a + b end)
        cancel = function() if live:get().active then live_cancel() else close_preview() end end
        pick = function(uid) if live:get().active then live_pick(uid) else pv_set("uid", uid) end end
    else
        req, wrong, cancel, pick = fake, fake_wrong, close_preview, function(uid) pv_set("uid", uid) end
    end
    surfaces[#surfaces + 1] = Polkit.panel { req = req, target = gate.polkit and Polkit.TARGET or Lock.TARGET, wrong = wrong,
        pal = pal, fill = ctx.fill, scrim = Pal.role(ctx.pal, "paper", "8c"), output = ctx.output, cancel = cancel, pick = pick }

    -- A prompt or a preview takes the keyboard: close the stage's popup, which holds it exclusively.
    local takes = computed({ req, preview }, function(r, p) return r.active or p == "lock" end)
    takes:on_change(function(t) if t and ctx.pop:get() ~= "" then ctx.pop:set("") end end)

    -- Idle.
    local idle_report = Idle.build { S = S, gate = gate.idle, lock_now = lock_now }
    -- With the gate off no threshold can lift the wash; one left down by a gate or timeout change goes.
    if not gate.idle and Idle.dimmed:get() and not Act.dry then timer(1, function() Idle.dimmed:set(false) end) end
    surfaces[#surfaces + 1] = Idle.panel { output = ctx.output, wash = wash, shown = dim,
        mapped = computed({ Idle.mapped, preview }, function(m, p) return m == true or p == "dim" end) }

    -- The power menu, from its mark at the end of the stroke.
    local power = Power.build { pop = ctx.pop, edge = ctx.edge, W = ctx.W, H = ctx.H, anchor = ctx.anchor, fill = ctx.fill,
        seen = ctx.seen, lock_now = lock_now, can_lock = gate.lock_screen, user = M.USER }

    action("session", function()
        local r = { dry = Act.dry, gates = gate,
            asked = { lock_screen = S.lock_screen == true, polkit = S.polkit == true, idle = S.idle == true },
            preview = preview:get(), pop = ctx.pop:get(), idle = idle_report(), power = power.report() }
        if gate.lock_screen then
            local l = mantle.lock:get()
            r.lock = l and { active = l.active, error = l.error, attempts = l.attempts } or false
        end
        if gate.polkit then r.polkit = { active = req:get().active, action = req:get().action_id } end
        return r
    end)

    return {
        surfaces = surfaces, blobs = power.blobs, letters = { power.letters }, hits = power.hits,
        key = power.key, card = power.card,
        -- The power mark (power.lua): build it once the lettering's fades are known.
        power_mark = power.mark,
        -- The clock's click: right opens the power menu; anything else is the shell's.
        clock_click = function(button)
            if button == "right" then power.toggle(); return true end
            return false
        end,
    }
end

return M
