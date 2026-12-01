-- The polkit prompt: an ink card in the middle of the screen, over a faint paper wash, on an overlay
-- panel of its own (its secure field silences every `on_key` on its surface, and it must take the
-- keyboard over anything). It shows what is asked (the action's message and id), who answers (the
-- identity, switchable when polkit offers more than one), the password field (C.password: plain
-- bullets; the dots run on a wrong password), the nib while PAM checks, Cancel and Authenticate.
--
-- One builder for the real prompt and its preview. What it shows comes from `req`, a signal of a
-- normalised request, and its field's target is chosen once per evaluation:
--   - session.lua passes `mantle.polkit` only when the settings say `polkit = true` and the shell
--     is not dry. Reading it registers Mantle as the session's authentication agent, and so does
--     declaring a field that sends to polkit: with the gate off neither exists, hidden or not.
--   - the preview (`mantle set preview '"polkit"'`) is a stand-in request, its field sending to
--     lock/authenticate, which outside a `lock` surface and while unlocked goes nowhere (lock.lua).
local C = require("lib.controls")
local Pal = require("lib.palette")
local Pen = require("lib.pen")
local Act = require("lib.act")
local Sh = require("sheet")
local M = {}

M.CARD_W, M.CARD_H = 540, 344
M.TARGET = { capability = "polkit", action = "authenticate" }

local NONE = { active = false, message = "", action_id = "", identities = {}, identity = -1, authenticating = false,
    error = "", messages = {} }

-- `mantle.polkit`'s payload, or a stand-in's, with every field present.
function M.norm(p, fake)
    if type(p) ~= "table" or not p.active then return NONE end
    return {
        active = true, message = p.message or "", action_id = p.action_id or "",
        identities = type(p.identities) == "table" and p.identities or {}, identity = tonumber(p.identity) or -1,
        authenticating = p.authenticating == true, error = type(p.error) == "string" and p.error or "",
        messages = type(p.messages) == "table" and p.messages or {}, prompt = p.prompt, request_id = p.request_id,
        fake = fake == true,
    }
end

local function name_of(r)
    for _, i in ipairs(r.identities) do
        if i.uid == r.identity then return (i.name ~= "" and i.name) or ("uid " .. i.uid) end
    end
    return ""
end

-- o = { req (signal of an M.norm table), target, wrong (signal: a counter), pal (Pal.mid), fill,
--       scrim (signal), output, cancel (fn), pick (fn(uid)) }. Returns the panel.
function M.panel(o)
    local pal, req = o.pal, o.req
    local w, h, m = M.CARD_W, M.CARD_H, Sh.MARGIN
    local at = { x = m, y = m }
    local shown = req:map(function(r) return r.active end)
    local busy = req:map(function(r) return r.authenticating end)

    local faces, hits = {}, {}
    local function add(f, hs)
        faces[#faces + 1] = f
        for _, x in ipairs(hs or {}) do hits[#hits + 1] = x end
    end
    faces[#faces + 1] = Pen.label(pal, "Authenticate", 44, 50, 28, { italic = true, width = w - 88 })
    faces[#faces + 1] = Pen.label(pal, req:map(function(r) return r.action_id end), 44, 82, 13,
        { width = w - 88, opacity = 0.5, spacing = 0.3 })
    -- The message, up to three lines.
    faces[#faces + 1] = rect { width = w - 88, height = 72, translate = { x = 44, y = 100 }, hittable = false, children = {
        text { content = req:map(function(r) return r.message end), font = Pen.SERIF, font_size = 18, line_height = 1.3,
            foreground = Pen.role(pal, "pen"), width = w - 88, wrap = "word", max_lines = 3, elide = "end", opacity = 0.9 } } }

    -- Who answers: "as USER", and with more than one identity a ring through them ("other account").
    local many = req:map(function(r) return #r.identities > 1 end)
    faces[#faces + 1] = Pen.label(pal, req:map(function(r)
        local n = name_of(r)
        return n ~= "" and ("as " .. n) or ""
    end), 44, 186, 18, { italic = true, opacity = 0.72, width = w - 88 - 190 })
    local iface, ihits = C.button { id = "pk-who", pal = pal, size = 17, name = "Answer as another account",
        text = "other account ›", box = { x = w - 44 - 160, y = 166, w = 166, h = 40 }, at = at,
        visible = computed({ shown, many }, function(s, x) return s and x end),
        on_click = function()
            local r = req:get()
            if #r.identities < 2 then return end
            local k = 1
            for i, x in ipairs(r.identities) do if x.uid == r.identity then k = i end end
            o.pick(r.identities[k % #r.identities + 1].uid)
        end }
    add(Sh.fade(many, iface), ihits)

    local msg = req:map(function(r)
        if r.error ~= "" then return Sh.verdict(r.error) end
        local n = Sh.notice(r.messages)
        if n ~= "" then return n end
        return Sh.prompt_text(r.prompt)
    end)
    add((C.password { id = "pk-field", pal = pal, secure_submit = o.target, name = "Password", placeholder = "password",
        wrong = o.wrong, message = msg, masked = req:map(function(r) return not (r.prompt and r.prompt.echo) end),
        box = { x = 44, y = 208, w = w - 88, h = 66 },
        on_cancel = function(cleared) if not cleared then o.cancel() end end }))

    local BY = 286
    local cface, chits = C.button { id = "pk-cancel", pal = pal, text = "Cancel", box = { x = 32, y = BY, w = 110, h = 44 },
        at = at, visible = shown, on_click = o.cancel }
    add(cface, chits)
    local BX = w - 44 - 170
    local aface, ahits = C.button { id = "pk-ok", pal = pal, kind = "key", text = "Authenticate", submits_secure = true,
        box = { x = BX, y = BY + 5, w = 170, h = 34 }, at = at, visible = shown }
    add(Sh.fade(busy:map(function(b) return not b end), aface), ahits)
    faces[#faces + 1] = (C.busy { id = "pk-busy", pal = pal, on = busy, box = { x = BX + 68, y = BY + 5, w = 34, h = 34 } })

    local card = rect {
        width = w + 2 * m, height = h + 2 * m, align_h = "center",
        children = (function()
            local k = { Sh.ink { id = "pk-ink", w = w, h = h, fill = o.fill, shown = shown }, Sh.letters(shown, w, h, faces) }
            for _, x in ipairs(hits) do k[#k + 1] = x end
            return k
        end)(),
    }
    return panel {
        id = "polkit",
        layer = "overlay",
        output = o.output,
        anchor = { top = true, bottom = true, left = true, right = true },
        exclusive_zone = "ignore",
        keyboard_interactivity = shown:map(function(s) return s and "exclusive" or "none" end),
        visible = shown,
        -- The wash takes every click, so a stray one never leaves the surface (which would wipe the
        -- field); a click outside the card does nothing.
        child = rect {
            width = "fill", height = "fill", background = o.scrim, on_click = function() end,
            children = { column { width = "fill", height = "fill", align_v = "center", children = { card } } },
        },
    }
end

-- The real request and the wrong-password counter: the counter goes up each time PAM's answer
-- comes back with an error (authenticating true, then false with `error` set). Call only behind
-- the polkit gate.
function M.live()
    local req = mantle.polkit:map(M.norm, NONE)
    local wrong = state("polkit_wrong", 0)
    local was = req:get().authenticating
    req:on_change(function(r)
        if was and not r.authenticating and r.error ~= "" then wrong:set(wrong:get() + 1) end
        if not r.active and wrong:get() ~= 0 then wrong:set(0) end
        was = r.authenticating
    end)
    return req, wrong,
        function() Act.run("polkit.cancel", function() mantle.polkit:cancel() end) end,
        function(uid) Act.run("polkit.identity " .. uid, function() mantle.polkit:select_identity(uid) end) end
end

M.NONE = NONE
return M
