-- The lock screen: the paper (and the wallpaper drawn on it), a large clock and the date in ink, and
-- under them an ink card holding the password field (lib/controls.lua's C.password: plain quiet
-- bullets; on a wrong password the dots run and fade), an Unlock blot, the nib while PAM checks, and
-- what PAM or the engine says under the field.
--
-- One builder, M.face, draws both the real lock and its preview, so a grab of the preview is what
-- the lock shows:
--
--   M.surface   the real `lock` surface, one instance per output. session.lua declares it only when
--               the settings say `lock_screen = true` and the shell is not dry: a declared lock takes
--               part in lock-before-sleep, and `mantle.lock:lock()` needs it.
--   M.preview   the same face on an ordinary overlay panel, from a stand-in lock state
--               (`mantle set preview '"lock"'`, `mantle call preview_wrong`). Its field sends to
--               lock/authenticate, which outside a `lock` surface can't lock (the engine's CanLock
--               counts lock surfaces only) and which the Supervisor drops while the session is
--               unlocked (0.16.3 source, `may_authenticate`; never sent from a bed).
--
-- The lock's rules (docs: surfaces/lock.md), kept here by construction:
--   - exactly one shown secure field per instance: the field is never hidden; the card fades with
--     opacity, which doesn't count as hidden;
--   - an opaque root (the paper's colour under the shader), so niri's red never shows through, even
--     if a shader fails to compile;
--   - no `list` in the tree: one bad key freezes the whole surface, the field with it;
--   - sizes from "fill" and centring, since the lock covers every output.
local C = require("lib.controls")
local Pal = require("lib.palette")
local Pen = require("lib.pen")
local Sh = require("sheet")
local M = {}

M.CARD_W, M.CARD_H = 560, 174
M.UNLOCK_MS = 320 -- the card dries back this long before the session unlocks (engine cap 600)
M.TARGET = { capability = "lock", action = "authenticate" }

local DEFAULT = { active = false, unlocking = false, authenticating = false, attempts = 0, error = "", messages = {} }

-- `mantle.lock`'s payload, or a stand-in's, with every field present.
function M.norm(l)
    if type(l) ~= "table" then return DEFAULT end
    return {
        active = l.active == true, unlocking = l.unlocking == true, authenticating = l.authenticating == true,
        attempts = tonumber(l.attempts) or 0, error = type(l.error) == "string" and l.error or "",
        messages = type(l.messages) == "table" and l.messages or {}, prompt = l.prompt, fingerprint = l.fingerprint,
    }
end

local function today(t)
    local d = os.date("*t", t)
    return string.format("%s %d %s", os.date("%A", t), d.day, os.date("%B", t))
end

-- o = { id (unique among surfaces' controls, [%w-]), lock (signal of an M.norm table), target,
--       pal (Pal.mid), fill (the ink's fill signal), wash (signal), dim (boolean signal),
--       backdrop (node: the paper), user, on_cancel (optional) }
function M.face(o)
    local pal, L, id = o.pal, o.lock, o.id
    local w, h, m = M.CARD_W, M.CARD_H, Sh.MARGIN
    local up = L:map(function(l) return l.active and not l.unlocking end)
    local busy = L:map(function(l) return l.authenticating end)

    -- The card: who is asked (or what PAM asks, when it isn't the plain password), the field, the
    -- Unlock blot and the nib in its place while PAM checks.
    local faces = {}
    faces[#faces + 1] = Pen.label(pal, L:map(function(l)
        local p = Sh.prompt_text(l.prompt)
        return p ~= "" and p or o.user
    end), 44, 44, 19, { italic = true, opacity = 0.72, width = w - 88 })
    local msg = L:map(function(l)
        if not l.active then return "Locking…" end
        if l.unlocking then return "" end
        if l.error ~= "" then return Sh.verdict(l.error) end
        local n = Sh.notice(l.messages)
        if n ~= "" then return n end
        if l.fingerprint then return Sh.notice(l.fingerprint.messages) end
        return ""
    end)
    faces[#faces + 1] = (C.password { id = id .. "-field", pal = pal, secure_submit = o.target, name = "Password",
        placeholder = "password", wrong = L:map(function(l) return l.attempts end), message = msg,
        masked = L:map(function(l) return not (l.prompt and l.prompt.echo) end),
        box = { x = 44, y = 70, w = w - 88 - 150, h = 66 }, on_cancel = o.on_cancel })
    local BX = w - 44 - 124
    local bface, bhits = C.button { id = id .. "-unlock", pal = pal, kind = "key", text = "Unlock", name = "Unlock",
        submits_secure = true, box = { x = BX, y = 85, w = 124, h = 34 }, at = { x = m, y = m } }
    faces[#faces + 1] = Sh.fade(busy:map(function(b) return not b end), bface)
    faces[#faces + 1] = (C.busy { id = id .. "-busy", pal = pal, on = busy, box = { x = BX + 45, y = 85, w = 34, h = 34 } })

    local card = rect {
        width = w + 2 * m, height = h + 2 * m,
        children = (function()
            local k = { Sh.ink { id = id .. "-ink", w = w, h = h, fill = o.fill, shown = up },
                Sh.letters(up, w, h, faces) }
            for _, x in ipairs(bhits) do k[#k + 1] = x end
            return k
        end)(),
    }

    -- The clock and the date in ink on the paper, above the card.
    local GW = 900
    local CLOCK_Y, DATE_Y, CARD_Y = 96, 212, 268
    local group = rect {
        width = GW, height = CARD_Y + h + 2 * m, align_h = "center",
        opacity = up:map(function(u) return u and 1 or 0 end),
        animate = up:map(function(u)
            return { opacity = u and { duration = 360, easing = "out_quad", from = 0 } or { duration = 200, easing = "in_quad", delay = 100 } }
        end),
        children = {
            Pen.label(pal, mantle.clock:map(function(c) return os.date("%H:%M", c.time) end, ""), GW / 2, CLOCK_Y, 148,
                { align = "center", width = GW, role = "body", spacing = 2 }),
            Pen.label(pal, mantle.clock:map(function(c) return today(c.time) end, ""), GW / 2, DATE_Y, 30,
                { align = "center", width = GW, role = "body", italic = true, opacity = 0.8 }),
            rect { width = w + 2 * m, height = h + 2 * m, translate = { x = (GW - w) / 2 - m, y = CARD_Y }, children = { card } },
        },
    }

    -- The idle dim, over everything.
    local wash = rect {
        width = "fill", height = "fill", hittable = false, background = o.wash,
        opacity = o.dim:map(function(d) return d and 0.58 or 0 end),
        animate = o.dim:map(function(d) return { opacity = d and { duration = 2400, easing = "in_out_sine" } or { duration = 160 } } end),
    }
    return rect {
        width = "fill", height = "fill", background = Pal.role(pal, "paper"),
        -- A click anywhere lands here, never outside the input region (which would take the keyboard
        -- and wipe the field, rigs/controls-kit).
        on_click = function() end,
        children = {
            o.backdrop,
            column { width = "fill", height = "fill", align_v = "center", children = { group } },
            wash,
        },
    }
end

-- The real lock. o = { pal, fill, wash, dim, backdrop = fn(output) -> node, user }.
function M.surface(o)
    -- The engine keeps this across reloads; it gives the card time to dry back.
    mantle.lock:set_unlock_animation(M.UNLOCK_MS)
    local L = mantle.lock:map(M.norm, DEFAULT)
    return lock {
        id = "lock",
        child = function(output)
            return M.face { id = "lock-" .. Sh.safe(output), lock = L, target = M.TARGET, pal = o.pal, fill = o.fill,
                wash = o.wash, dim = o.dim, backdrop = o.backdrop(output), user = o.user }
        end,
    }
end

-- The preview panel. o = as M.surface, plus shown (boolean signal), lock (the stand-in's signal),
-- output, close (fn).
function M.preview(o)
    return panel {
        id = "lock-preview",
        layer = "overlay",
        output = o.output,
        anchor = { top = true, bottom = true, left = true, right = true },
        exclusive_zone = "ignore",
        keyboard_interactivity = o.shown:map(function(s) return s and "exclusive" or "none" end),
        visible = o.shown,
        child = M.face { id = "lockpv", lock = o.lock, target = M.TARGET, pal = o.pal, fill = o.fill, wash = o.wash,
            dim = o.dim, backdrop = o.backdrop(o.output), user = o.user,
            on_cancel = function(cleared) if not cleared then o.close() end end },
    }
end

return M
