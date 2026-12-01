-- The power menu: Lock, Suspend, Log out, Reboot and Power off, on a card that blooms from the clock
-- (pop "power"). A right click on the clock opens it (a left click still opens the calendar), and
-- so does `mantle -c shell set pop '"power"'` from a keybind.
--
-- Why the clock: the clock is the session's own mark on the stroke, and a right click on it is the
-- one gesture no other item there takes, so the menu needs no new mark (the stroke's marks belong to
-- strip.lua) and no long press, which a touchpad drag would trip. The calendar and the menu hang
-- from the same neck, so one dries back as the other squeezes out.
--
-- The owner's hybrid buttons: Lock, the key action, is the paper blot; Suspend and Log out are
-- italic text; Reboot and Power off are vermilion and ask first. The ask is the same card (one
-- size, so it doesn't bloom again) showing a question, Cancel and a vermilion blot. Every action
-- goes through Act.run. Keys: Tab and Enter or Space work the buttons; R and P open the question
-- (nothing acts on a bare letter); BackSpace goes back from it.
local G = require("lib.geom")
local Pal = require("lib.palette")
local Pen = require("lib.pen")
local C = require("lib.controls")
local Act = require("lib.act")
local P = require("popups")
local M = {}

M.W, M.H = 360, 340

-- Log out is the compositor's own exit, the one niri-only command here.
local LOGOUT = {
    niri = { "niri", { "msg", "action", "quit", "--skip-confirmation" } },
}

local ASK = {
    reboot = { title = "Reboot now?", verb = "Reboot" },
    poweroff = { title = "Power off now?", verb = "Power off" },
}

-- ctx = { pop, edge, W, H, anchor (the clock's), fill, seen, lock_now (fn(why)), can_lock (boolean) }
function M.build(ctx)
    local pal = Pal.mid
    local c = G.card(ctx.edge, ctx.anchor[1], ctx.anchor[2], M.W, M.H, ctx.W, ctx.H, 0.8)
    local open = ctx.pop:map(function(p) return p == "power" end)
    local blobs = P.bloom("power", c, open, ctx.fill, ctx.seen)
    -- The question on screen: "" for the menu, else "reboot" or "poweroff". Named state (`mantle set
    -- power_confirm '"reboot"'` shows it); it goes back to the menu whenever the card closes.
    local ask = state("power_confirm", "")
    ctx.pop:on_change(function(p) if p ~= "power" and ask:get() ~= "" then ask:set("") end end)
    if ctx.pop:get() ~= "power" and ask:get() ~= "" then timer(1, function() ask:set("") end) end
    local menu = computed({ open, ask }, function(o, a) return o and a == "" end)
    local asking = computed({ open, ask }, function(o, a) return o and a ~= "" end)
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

    local mfaces, afaces, hits = {}, {}, {}
    local function add(list, f, hs)
        list[#list + 1] = f
        for _, x in ipairs(hs or {}) do hits[#hits + 1] = x end
    end
    -- Hits first: the card swallows clicks between the buttons, so only a click outside closes it.
    hits[1] = rect { width = c.w, height = c.h, translate = at, visible = open, on_click = function() end, on_wheel = function() end }

    mfaces[#mfaces + 1] = Pen.label(pal, "Session", 40, 54, 28, { italic = true, width = w - 80 })
    mfaces[#mfaces + 1] = Pen.label(pal, ctx.user or "", w - 40, 56, 17, { italic = true, align = "end", width = 140, opacity = 0.6 })
    local BW = w - 80
    add(mfaces, C.button { id = "pw-lock", pal = pal, kind = "key", text = ctx.can_lock and "Lock" or "Lock (off)",
        name = "Lock", box = { x = 40 + (BW - 150) / 2, y = 92, w = 150, h = 34 }, at = at, visible = menu, on_click = DO.lock })
    add(mfaces, C.button { id = "pw-suspend", pal = pal, text = "Suspend", box = { x = 40, y = 136, w = BW, h = 44 },
        at = at, visible = menu, on_click = DO.suspend })
    add(mfaces, C.button { id = "pw-logout", pal = pal, text = "Log out", box = { x = 40, y = 180, w = BW, h = 44 },
        at = at, visible = menu, on_click = DO.logout })
    mfaces[#mfaces + 1] = Pen.stroke(pal, w, 240, Pen.rule(60, w - 60, 234), { stroke_width = 1.2, opacity = 0.22,
        taper_start = 24, taper_end = 40 })
    add(mfaces, C.button { id = "pw-reboot", pal = pal, text = "Reboot", danger = true, box = { x = 40, y = 240, w = BW, h = 44 },
        at = at, visible = menu, on_click = function() ask:set("reboot") end })
    add(mfaces, C.button { id = "pw-off", pal = pal, text = "Power off", danger = true, box = { x = 40, y = 284, w = BW, h = 44 },
        at = at, visible = menu, on_click = function() ask:set("poweroff") end })

    afaces[#afaces + 1] = Pen.label(pal, ask:map(function(a) return ASK[a] and ASK[a].title or "" end), 40, 54, 28,
        { italic = true, width = w - 80 })
    afaces[#afaces + 1] = rect { width = w - 80, height = 120, translate = { x = 40, y = 92 }, hittable = false, children = {
        text { content = "Every window closes without asking, and unsaved work in them is lost.", font = Pen.SERIF,
            font_size = 19, line_height = 1.35, foreground = Pen.role(pal, "pen"), width = w - 80, wrap = "word", opacity = 0.82 } } }
    add(afaces, C.button { id = "pw-back", pal = pal, text = "Cancel", box = { x = 32, y = 272, w = 110, h = 44 },
        at = at, visible = asking, on_click = function() ask:set("") end })
    add(afaces, C.button { id = "pw-yes", pal = pal, kind = "key", danger = true, name = "Confirm",
        text = ask:map(function(a) return ASK[a] and ASK[a].verb or "" end),
        box = { x = w - 40 - 140, y = 277, w = 140, h = 34 }, at = at, visible = asking,
        on_click = function() local a = ask:get(); if DO[a] then DO[a]() end end })

    local function layer(cond, kids)
        return rect { width = w, height = M.H, hittable = false,
            opacity = cond:map(function(v) return v and 1 or 0 end), animate = { opacity = Pen.ease(140) }, children = kids }
    end
    local letters = P.letters("power", open, { rect { width = c.w, height = c.h, translate = at, hittable = false,
        children = { layer(menu, mfaces), layer(asking, afaces) } } })

    local function key(k)
        local n = k.name
        if ask:get() ~= "" then
            if n == "BackSpace" then ask:set(""); return true end
            return false
        end
        if n == "r" then ask:set("reboot"); return true end
        if n == "p" then ask:set("poweroff"); return true end
        return false
    end
    local function toggle() ctx.pop:set(ctx.pop:get() == "power" and "" or "power") end
    return { blobs = blobs, letters = letters, hits = hits, key = key, card = c, toggle = toggle,
        report = function() return { open = open:get(), ask = ask:get(), card = { x = c.x, y = c.y, w = c.w, h = c.h },
            anchor = { ctx.anchor[1], ctx.anchor[2] } } end }
end

return M
