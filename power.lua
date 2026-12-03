-- The power menu: Lock, Suspend, Log out, Reboot and Power off, on a card that blooms from the power
-- mark at the end of the stroke (pop "power"). A click on the mark opens and closes it; a right
-- click on the clock still opens it (a left click opens the calendar), and so does `mantle -c shell
-- toggle modal power` from a keybind.
--
-- The mark (2026-12-03): a ring open at the top with a stem through the gap, in the pen, drawn in
-- the status glyphs' family (lib/glyphs.lua's kit). It ends the stroke past the clock (lib/geom.lua's
-- POWER): in the bar's and the rail's round end, and right of the clock on the dock. While a restart
-- is due to finish an update (cards/updates.lua's `reboot_due`) it carries a small vermilion dot.
-- Its tooltip says "Power".
--
-- The owner's hybrid buttons: Lock, the key action, is the paper blot; Suspend and Log out are
-- italic text; Reboot and Power off are vermilion. Lock and Suspend act at once. Log out, Reboot and
-- Power off start a countdown on the same card (one size, so it doesn't bloom again): "Rebooting in
-- 7", the drain (a vermilion stroke drawn back along a pen track), the warning, Cancel and the
-- vermilion key blot that runs it now. At 0 it runs by itself. Every action goes through Act.run.
--
-- The countdown is named state: `power_confirm` holds the action ("logout", "reboot", "poweroff",
-- "" for none) and `power_deadline` its `mantle.clock:now()` deadline, monotonic seconds, so a clock
-- step can't fire it early. It fires from the clock's tick and a timer that checks the deadline
-- again, never from an evaluation. Closing the card in any way cancels it: a hidden countdown is
-- never armed. `mantle -c shell set power_confirm '"reboot"'` opens the card on a fresh countdown.
--
-- Keys: Tab and Enter or Space work the buttons. In the menu R, P and L open the reboot, power off
-- and log out countdowns (nothing acts on a bare letter). In a countdown Enter confirms (or works the
-- button Tab put the focus on), BackSpace cancels back to the menu, Escape closes the card, which
-- cancels.
local Pal = require("lib.palette")
local Pen = require("lib.pen")
local C = require("lib.controls")
local Act = require("lib.act")
local G = require("lib.geom")
local Gl = require("lib.glyphs")
local Lt = require("letters")
local K = require("cards.kit")
local Updates = require("cards.updates")
local M = {}

M.W, M.H = 360, 340
M.COUNT = 10 -- s
-- Confirm (Enter or the blot) acts only this long after the countdown started, and Enter never on a
-- key repeat, so the click or Enter that started it (a double click on Power off, whose row lies
-- under the blot; a held Enter on a focused row) can't also confirm it.
local GRACE = 0.6

-- Log out is the compositor's own exit, the one niri-only command here.
local LOGOUT = {
    niri = { "niri", { "msg", "action", "quit", "--skip-confirmation" } },
}

local ASK = {
    logout = { going = "Logging out in %d", verb = "Log out now" },
    reboot = { going = "Rebooting in %d", verb = "Reboot now" },
    poweroff = { going = "Powering off in %d", verb = "Power off now" },
}

local pop = state("modal", "")
---@type StateSignal<string>
local confirm = state("power_confirm", "")
---@type StateSignal<number>
local deadline = state("power_deadline", 0)
-- Bumped on each whole second before the deadline (timers set from it), so the seconds shown turn
-- with the deadline, not on the clock's wall-second ticks, which would lag them by up to a second.
local beat = state("power_beat", 0)

-- A restart is due to finish an update (the updates card's line; in a dry shell `mantle set
-- updates_test '"reboot"'`).
M.due = Updates.reboot_due

-- Starts the countdown for `what` on the open card (the updates card's line calls it too).
function M.arm(what)
    if not ASK[what] then return end
    if pop:get() ~= "power" then pop:set("power") end
    deadline:set(mantle.clock:now() + M.COUNT)
    confirm:set(what)
end

local function disarm()
    if confirm:get() ~= "" then confirm:set("") end
    if deadline:get() ~= 0 then deadline:set(0) end
end

-- ctx = { pop, edge, W, H, anchor (the power mark's), fill, seen, lock_now (fn(why)), can_lock (boolean), user }
function M.build(ctx)
    local pal = Pal.mid
    local c, open, blobs = K.card(ctx, "power", M.W, M.H)
    local menu = computed({ open, confirm }, function(o, a) return o and a == "" end)
    local counting = computed({ open, confirm }, function(o, a) return o and a ~= "" end)
    local at = { x = c.x, y = c.y }
    local w = M.W

    local function close() ctx.pop:set("") end
    local function run(what, fn) close(); Act.run(what, fn) end
    local DO = {
        lock = function() close(); ctx.lock_now("power menu") end,
        suspend = function() run("suspend", function() process.detach("systemctl", { "suspend" }) end) end,
        logout = function()
            run("logout", function()
                local ws = mantle.workspaces:get()
                local cmd = LOGOUT[ws and ws.compositor or ""]
                if not cmd then log.warn("power: no log-out command for this compositor; nothing ran"); return end
                process.detach(cmd[1], cmd[2])
            end)
        end,
        reboot = function() run("reboot", function() process.detach("systemctl", { "reboot" }) end) end,
        poweroff = function() run("poweroff", function() process.detach("systemctl", { "poweroff" }) end) end,
    }

    -- Runs the counted action once: the countdown is cleared before anything else, so a Confirm
    -- racing the deadline, or the tick and the timer together, run it once. `fired` holds the
    -- deadline last run, for a `get` that lags its `set`.
    local fired = nil
    local function commit()
        local a, d = confirm:get(), deadline:get()
        if ASK[a] and mantle.clock:now() < d - M.COUNT + GRACE then return end
        if not ASK[a] or d == fired then return end
        fired = d
        disarm()
        DO[a]()
    end
    -- Whether the countdown is due now; a closed card, or a deadline no arm could have set, cancels.
    local function check()
        local a = confirm:get()
        if a == "" then return end
        local now, d = mantle.clock:now(), deadline:get()
        if ctx.pop:get() ~= "power" or not ASK[a] or d > now + M.COUNT + 1 then disarm(); return end
        if now >= d then commit() end
    end
    -- A timer for the exact moment; it checks the deadline again, so it can't fire early. The tick
    -- below catches it if a reload dropped the timer.
    local function schedule()
        local d = deadline:get()
        local now = mantle.clock:now()
        local ms = math.floor((d - now) * 1000) + 30
        if ms > 0 and ms < (M.COUNT + 1) * 1000 then timer(ms, check) end
        for k = 1, M.COUNT - 1 do
            local at = math.floor((d - k - now) * 1000) + 15
            if at > 0 and at < ms then timer(at, function() if deadline:get() == d then beat:set(beat:get() + 1) end end) end
        end
    end
    mantle.clock:on_change(check)
    -- Closing the card cancels; so does a value no countdown has, and a set from outside (the rig, a
    -- keybind) gets a fresh deadline and the card.
    ctx.pop:on_change(function(p) if p ~= "power" then disarm() end end)
    confirm:on_change(function(a)
        if a == "" then return end
        if not ASK[a] then confirm:set(""); return end
        local now, d = mantle.clock:now(), deadline:get()
        if d <= now or d > now + M.COUNT + 0.5 then deadline:set(now + M.COUNT) end
        if ctx.pop:get() ~= "power" then ctx.pop:set("power") end
        schedule()
    end)
    -- An evaluation (a reload, a start) never fires: a countdown it finds on a closed card, or past
    -- or beyond its deadline, goes; a live one gets its timer back.
    do
        local a, d, now = confirm:get(), deadline:get(), mantle.clock:now()
        if a ~= "" then
            if ctx.pop:get() ~= "power" or not ASK[a] or d <= now or d > now + M.COUNT + 1 then timer(1, disarm)
            else schedule() end
        elseif deadline:get() ~= 0 then timer(1, disarm) end
    end

    -- Whole seconds left (shown), and the drain's target: where it should be a second from now, which
    -- a linear second's tween reaches as the next tick lands (stepped under reduced motion).
    local left = computed({ mantle.clock, beat, confirm, deadline }, function(_, _, a, d)
        if a == "" then return M.COUNT end
        return math.max(1, math.min(M.COUNT, math.ceil(d - mantle.clock:now() - 0.05)))
    end, M.COUNT)
    local drain = computed({ mantle.clock, beat, confirm, deadline }, function(_, _, a, d)
        if a == "" then return 1 end
        return Pen.clamp((d - mantle.clock:now() - 1) / M.COUNT, 0, 1)
    end, 1)

    local mfaces, cfaces, hits = {}, {}, {}
    local function add(list, f, hs)
        list[#list + 1] = f
        for _, x in ipairs(hs or {}) do hits[#hits + 1] = x end
    end
    -- Hits first: the card swallows clicks between the buttons, so only a click outside closes it.
    hits[1] = K.swallow(c, open)

    mfaces[#mfaces + 1] = Pen.label(pal, "Session", 40, 54, 28, { italic = true, width = w - 80 })
    mfaces[#mfaces + 1] = Pen.label(pal, ctx.user or "", w - 40, 56, 17, { italic = true, align = "end", width = 140, opacity = 0.6 })
    local BW = w - 80
    add(mfaces, C.button { id = "pw-lock", pal = pal, kind = "key", text = ctx.can_lock and "Lock" or "Lock (off)",
        name = "Lock", box = { x = 40 + (BW - 150) / 2, y = 92, w = 150, h = 34 }, at = at, visible = menu, on_click = DO.lock })
    add(mfaces, C.button { id = "pw-suspend", pal = pal, text = "Suspend", box = { x = 40, y = 136, w = BW, h = 44 },
        at = at, visible = menu, on_click = DO.suspend })
    add(mfaces, C.button { id = "pw-logout", pal = pal, text = "Log out", box = { x = 40, y = 180, w = BW, h = 44 },
        at = at, visible = menu, on_click = function() M.arm("logout") end })
    mfaces[#mfaces + 1] = Pen.stroke(pal, w, 240, Pen.rule(60, w - 60, 234), { stroke_width = 1.2, opacity = 0.22,
        taper_start = 24, taper_end = 40 })
    -- Reboot, or, while an update waits for one, the restart that finishes it.
    add(mfaces, C.button { id = "pw-reboot", pal = pal, danger = true, name = "Reboot",
        text = M.due:map(function(d) return d and "Restart to finish updating" or "Reboot" end),
        box = { x = 40, y = 240, w = BW, h = 44 }, at = at, visible = menu, on_click = function() M.arm("reboot") end })
    add(mfaces, C.button { id = "pw-off", pal = pal, text = "Power off", danger = true, box = { x = 40, y = 284, w = BW, h = 44 },
        at = at, visible = menu, on_click = function() M.arm("poweroff") end })

    -- The countdown.
    cfaces[#cfaces + 1] = Pen.label(pal, computed({ confirm, left }, function(a, n)
        return ASK[a] and string.format(ASK[a].going, n) or ""
    end), 40, 54, 28, { italic = true, width = w - 80 })
    cfaces[#cfaces + 1] = rect { width = w - 80, height = 100, translate = { x = 40, y = 92 }, hittable = false, children = {
        text { content = "Every window closes without asking, and unsaved work in them is lost.", font = Pen.SERIF,
            font_size = 19, line_height = 1.35, foreground = Pen.role(pal, "pen"), width = w - 80, wrap = "word", opacity = 0.82 } } }
    -- The drain: the vermilion stroke drawn back along a faint pen track as the seconds go.
    local track = Pen.track(44, w - 44, 18, Pen.seed("pw-drain"), 1.6, 24)
    cfaces[#cfaces + 1] = rect { width = w, height = 36, translate = { x = 0, y = 206 }, hittable = false, children = {
        Pen.stroke(pal, w, 36, track, { stroke_width = 1.5, opacity = 0.3 }),
        Pen.stroke(pal, w, 36, track, { role = "verm", stroke_width = 3.4, taper_start = 14, trim_end = drain,
            animate = confirm:map(function(a)
                return { trim_end = a ~= "" and { duration = 1000, easing = "linear" } or { duration = 1, easing = "linear" } }
            end) }),
    } }
    add(cfaces, C.button { id = "pw-cancel", pal = pal, text = "Cancel", box = { x = 32, y = 272, w = 110, h = 44 },
        at = at, visible = counting, on_click = disarm })
    add(cfaces, C.button { id = "pw-yes", pal = pal, kind = "key", danger = true, name = "Confirm",
        text = confirm:map(function(a) return ASK[a] and ASK[a].verb or "" end),
        box = { x = w - 40 - 160, y = 277, w = 160, h = 34 }, at = at, visible = counting, on_click = commit })

    local function layer(cond, kids)
        return rect { width = w, height = M.H, hittable = false,
            opacity = cond:map(function(v) return v and 1 or 0 end), animate = { opacity = Pen.ease(140) }, children = kids }
    end
    local letters = K.letters("power", c, open, { layer(menu, mfaces), layer(counting, cfaces) })

    local LETTER = { r = "reboot", p = "poweroff", l = "logout" }
    -- The stage hears a key before a focused button's Enter activation, so while Tab has put the
    -- focus on Cancel or Confirm, Enter is left to that button (the controls' focus_visible).
    local tabbed = { focus_visible("ctl-pw-cancel"), focus_visible("ctl-pw-yes") }
    local function key(k)
        local n = k.name
        if confirm:get() ~= "" then
            if n == "Return" or n == "KP_Enter" then
                if tabbed[1]:get() or tabbed[2]:get() then return false end
                if not k["repeat"] then commit() end
                return true
            end
            if n == "BackSpace" then disarm(); return true end
            return false
        end
        -- Caps Lock or Shift give "R": the same key.
        local l = LETTER[type(n) == "string" and n:lower() or ""]
        if l then M.arm(l); return true end
        return false
    end
    local function toggle() ctx.pop:set(ctx.pop:get() == "power" and "" or "power") end

    -- The mark, one per edge, fading with the lettering's groups (as notes.lua's history mark).
    -- o: { on_screen, letters (fn(edge) -> shown, delay_ms) }. Returns { letters, hits, source }.
    local function mark(o)
        local hv = hover("power-mark")
        local pressed = state("power_mark_press", false)
        local out = { letters = {}, hits = {} }
        for _, e in ipairs({ "top", "left", "bottom" }) do
            local shown, delay = o.letters(e)
            local p = G.letters(e, ctx.W, ctx.H).power
            local here = e == o.on_screen
            out.letters[#out.letters + 1] = rect {
                id = "power-mark-" .. e, width = 30, height = 30, translate = { x = p.x - 15, y = p.y - 15 }, hittable = false,
                opacity = shown and 1 or 0,
                animate = { opacity = { duration = shown and 260 or 180, easing = shown and "out_quad" or "in_quad",
                    delay = shown and delay or 0 } },
                children = { M.glyph(here and hv or false, here and pressed or false) },
            }
        end
        if o.on_screen ~= "none" then
            local r = G.hits(o.on_screen, ctx.W, ctx.H).power
            out.hits[1] = rect { width = r.w, height = r.h, translate = { x = r.x, y = r.y }, hover = hv,
                on_press = function(_, button) if button == "left" then pressed:set(true) end end,
                on_hover = function(inside) if not inside then pressed:set(false) end end,
                on_click = function(_, button) pressed:set(false); if button == "left" then toggle() end end }
            local p = G.letters(o.on_screen, ctx.W, ctx.H).power
            out.source = { name = "power", hover = hv, info = M.due:map(function(d)
                return { text = d and "Power  ·  restart to finish updating" or "Power", x = p.x, y = p.y }
            end) }
        end
        return out
    end

    return { blobs = blobs, letters = letters, hits = hits, key = key, card = c, toggle = toggle, mark = mark,
        report = function()
            local now = mantle.clock:now()
            local p = G.letters(ctx.edge, ctx.W, ctx.H).power
            return { open = open:get(), confirm = confirm:get(), due = M.due:get(),
                left = confirm:get() ~= "" and math.floor((deadline:get() - now) * 1000 + 0.5) / 1000 or false,
                shown = left:get(), card = { x = c.x, y = c.y, w = c.w, h = c.h }, anchor = { ctx.anchor[1], ctx.anchor[2] },
                mark = { x = p.x, y = p.y, hit = G.hits(ctx.edge, ctx.W, ctx.H).power } }
        end }
end

-- The mark's drawing, a 30 px box in the pen: a ring open at the top and a stem through the gap,
-- and the vermilion dot (keyed in the body) while a restart is due. `hv`, `pressed`: signals, or false.
local KIT = Gl.kit
function M.glyph(hv, pressed)
    local R = KIT.roles(Lt.pal)
    local P, Mv, Ln, Ar = KIT.P, KIT.Mv, KIT.Ln, KIT.Ar
    local g = KIT.glyph(30, { kind = "on" }, { fade = Lt.GLYPH_FADE }, function()
        return {
            P { commands = { Ar(15, 16.2, 8.4, 302, 296) }, stroke = R.pen, stroke_width = 1.9 },
            P { commands = { Mv(15, 5.2), Ln(15, 15.2) }, stroke = R.pen, stroke_width = 2.1 },
            rect { width = 30, height = 30, hittable = false, opacity = M.due:map(function(d) return d and 1 or 0 end),
                animate = { opacity = { duration = 200, easing = "out_quad" } }, children = {
                    P { commands = KIT.disc(25.2, 6.4, 4.9), fill = R.body },
                    P { commands = KIT.disc(25.2, 6.4, 3.3), fill = R.verm },
                } },
        }
    end)
    local sc = 1
    if hv then sc = computed({ hv, pressed }, function(h, p) return p and 0.92 or (h and 1.1 or 1) end) end
    return rect { width = 30, height = 30, origin = { x = 0.5, y = 0.5 }, scale = sc,
        animate = { scale = { duration = 120, easing = "out_quad" } }, children = { g } }
end

return M
