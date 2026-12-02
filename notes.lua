-- Notifications: Mantle is the notification server (mantle.notifications); this draws them.
--
-- The stack: each new notification drips out of the stroke at the note anchor (lib/geom.lua's
-- note_anchor, clear of the workspace beads) and spreads into a card, as popups.lua's drip does.
-- Older cards slide away from the stroke by one card and a gap, so the stack hangs as a chain: a
-- card's own neck and tether land inside the card before it, which the goo merges into one ink.
-- At most N.MAX hang at once, fewer where the screen has no room. A card that goes (it expired, its
-- app closed it, the pointer dismissed it, or a newer one pushed it off the end) dries back into
-- the card before it, or into the stroke.
--
-- On a card: the app's picture or icon (lib/icons.lua), the title and one line, a close mark, and
-- the sender's actions as the controls' text buttons. "Reply" turns the button row into a field;
-- Return sends, Escape gives up. A click on the card runs its default action, or dries it; the
-- wheel dries it. Drying keeps a notification in the history; only the history dismisses.
--
-- The history: a card from a mark on the stroke beside the status glyphs (a ring when empty, a dot
-- when not, a crescent in quiet hours), listing the feed grouped by app, newest app first, with a
-- dismiss mark per row, "Clear all", a quiet-hours switch and a mute per app.
--
-- Quiet hours (do-not-disturb) are the named state `quiet`, which quick settings also flips: new
-- notifications go straight to the history unless critical, the stack dries, and sounds are gated
-- (`set_dnd`). A muted app's notifications never pop up and make no sound (`set_app_muted`); the
-- list of muted apps is kept with `persistent_table`.
--
-- State. The stack is the named state `notes_stack`: { k = "n" .. id, id, m (a mount number,
-- 1..N.POOL, naming the card's controls and hover), h, off (px from the stroke's card), crit,
-- phase = "in" | "out", gen }. Keys are unique: one entry per id, a leaving one turned round rather
-- than doubled (one bad key freezes the stage). `notes_seen` holds the notifications already
-- handled, by id and timestamp (a replacement restamps, so it can pop again), pruned to the feed.
-- It is `false` until first seeded: the feed it first sees (a promotion, a Renderer respawn) is old
-- news and pops nothing.
local G = require("lib.geom")
local Pal = require("lib.palette")
local Pen = require("lib.pen")
local C = require("lib.controls")
local Ic = require("lib.icons")
local Act = require("lib.act")
local Gate = require("lib.gate")
local WS = require("ws")
local Lt = require("letters")
local P = require("popups")
local N = {}

N.W, N.H, N.H_ACT = 480, 130, 182 -- a card; with a row of actions
N.MAX, N.GAP, N.POOL = 3, 20, 10
N.HIST_W, N.HIST_H = 460, 560
local MOVE = { duration = 420, easing = "in_out_cubic" }
local PEN = Lt.PEN
local FADE = Pal.fade

local quiet = state("quiet", false)
local stack = state("notes_stack", {})
---@type StateSignal<table<string, true>|false>
local seen = state("notes_seen", false)
local replying = state("notes_reply", "") -- the key of the card being replied to
local pop = state("modal", "")

-- The muted apps, by app name. In a bed (INK_DRY) the file lives in the checkout's build/, so a
-- test never mutes an app on the live desktop.
local function store_path()
    if Act.dry then return (mantle.config_dir:gsub("/[^/]+$", "")) .. "/build/notes/state.json" end
    return "~/.local/state/ink/notes.json"
end
local store = persistent_table { path = store_path(), defaults = { muted = {} } }
local function muted_now()
    local m = store.muted:get()
    return type(m) == "table" and m or {}
end

local function server() return mantle.notifications:get() end
local function feed_now() local s = server(); return s and s.feed or {} end
local function ev(n) return tostring(n.id) .. ":" .. tostring(n.timestamp) end
local function crit(n) return n.urgency == "critical" end

-- What a card shows of notification `n`.
local function line_of(n)
    local body = {}
    for _, span in ipairs(n.body or {}) do
        if span.kind == "text" and span.text then body[#body + 1] = span.text end
    end
    local line = table.concat(body, ""):gsub("%s+", " ")
    return line ~= "" and line or (n.app_name or "")
end
local function height(n) return (#(n.actions or {}) > 0 or n.has_reply) and N.H_ACT or N.H end

-- ---------------------------------------------------------------------------------------------
-- Geometry: the card in slot 0 at height h, and whether a card at `off` px from it still fits.

local ctx = { edge = "top", W = 1920, H = 1200 }
function N.card(edge, n, h, W, H)
    local ax, ay = G.note_anchor(edge, n, W, H)
    local c = G.card(edge, ax, ay, N.W, h, W, H, 0.55, true)
    c.drip = true
    return c
end
-- The stack grows away from the stroke on the bar and the dock, down the rail.
local function dir(edge) return edge == "bottom" and -1 or 1 end
-- Where the stack may hang: slot 0 and as far as N.MAX tall cards reach, within the screen.
function N.extent(edge, n, W, H)
    local c = N.card(edge, n, N.H, W, H)
    local span = N.MAX * N.H_ACT + (N.MAX - 1) * N.GAP
    if edge == "bottom" then
        local top = math.max(0, c.y + N.H - span)
        return { x = c.x, y = top, w = N.W, h = c.y + N.H - top }
    end
    return { x = c.x, y = c.y, w = N.W, h = math.min(span, H - c.y) }
end
local function overlaps(a, b)
    return a.x < b.x + b.w and b.x < a.x + a.w and a.y < b.y + b.h and b.y < a.y + a.h
end
-- True while an open card (a popup, the OSD) covers the stack's place: then its cards dry back and
-- new ones wait, unseen, to drip once it closes. Built by N.build.
---@type Signal<boolean>
local yielding
-- The stack's buttons are keyboard controls only while it shows: a yielded card is merely
-- unhittable, which leaves its buttons in the Tab order, and a named control anywhere on the stage
-- takes Tab from the launcher's field (launcher.lua; the stack yields to the launcher wherever it is).
---@type Signal<boolean>
local buttons_on
local function yields() return yielding ~= nil and yielding:get() == true end
-- When a stack card's lettering starts to land, in ms after its drip starts: popups.lua's P.lead
-- for the card in slot 0 (a card with actions is taller, but the drip's slower spread is along the
-- stroke, so it lands at the same moment). Set by N.build.
local face_lead = 580
-- Per mount number, true once that card has been open face_lead ms: its face's gate (lib/gate.lua)
-- waits as its fade-in does, so a sender's emoji never shows over the drip. Built by N.build.
local leads = {}
-- A button's face, dimmed while its hit area is gone (the launcher holds the keyboard), so a drawn
-- button never looks live when it isn't.
local function gated(f)
    return rect { width = 0, height = 0, opacity = buttons_on:map(function(v) return v and 1 or 0.35 end),
        animate = { opacity = { duration = 160, easing = "out_quad" } }, children = { f } }
end

local function fits(h, off)
    local c = N.card(ctx.edge, WS.n:get() or 1, h, ctx.W, ctx.H)
    if ctx.edge == "bottom" then return c.y - off >= G.END end
    return c.y + off + h <= ctx.H - G.END
end

-- ---------------------------------------------------------------------------------------------
-- The stack's reconcile, run on every push and on every change that decides what may hang.

local gen = 0
local function forget(k, g)
    local out = {}
    for _, e in ipairs(stack:get() or {}) do
        if not (e.k == k and e.phase == "out" and e.gen == g) then out[#out + 1] = e end
    end
    stack:set(out)
end

-- `drop`: keys to dry now. `keep_leaving` false (an evaluation) forgets leaving entries, whose
-- timers a reload dropped.
local function reconcile(feed, keep_leaving, drop)
    local sn = seen:get()
    if sn == false then
        local s = {}
        for _, n in ipairs(feed) do s[ev(n)] = true end
        seen:set(s)
        return
    end
    drop = drop or {}
    local ids, next_seen, fresh = {}, {}, {}
    local muted, q = muted_now(), quiet:get()
    local wait = yields()
    for _, n in ipairs(feed) do -- newest first
        ids[n.id] = n
        local k = ev(n)
        local due = not n.expired and not muted[n.app_name] and not (q and not crit(n))
        if sn[k] or not (due and wait) then next_seen[k] = true end
        if not sn[k] and due and not wait then fresh[#fresh + 1] = n end
    end
    seen:set(next_seen)

    local old = stack:get() or {}
    local by = {}
    for _, e in ipairs(old) do by[e.k] = e end
    local ins, taken = {}, {}
    local function add(n)
        local k = "n" .. tostring(n.id)
        if taken[k] or drop[k] then return end
        taken[k] = true
        local was = by[k]
        ins[#ins + 1] = { k = k, id = n.id, m = was and was.m, h = height(n), crit = crit(n), off = was and was.off or 0 }
    end
    for _, n in ipairs(fresh) do add(n) end
    for _, e in ipairs(old) do
        local n = ids[e.id]
        if e.phase == "in" and n and not n.expired and not (q and not crit(n)) and not muted[n.app_name] then add(n) end
    end

    local out, used = {}, {}
    local function leave(e)
        local l = { k = e.k, id = e.id, m = e.m, h = e.h, crit = e.crit, up = e.up, off = e.off, phase = "out", gen = e.gen }
        if e.phase ~= "out" then
            gen = gen + 1
            l.gen = gen
            local g, k = gen, e.k
            timer(math.floor(P.DRY_T * 1000) + 120, function() forget(k, g) end)
        end
        return l
    end
    local off = 0
    local leaving = {}
    for i, e in ipairs(ins) do
        if #out < N.MAX and (i == 1 or fits(e.h, off)) then
            e.off, e.phase = off, "in"
            e.up = #out > 0 and out[#out].crit or false
            out[#out + 1] = e
            off = off + e.h + N.GAP
        elseif by[e.k] and by[e.k].phase == "in" then
            leaving[#leaving + 1] = leave(by[e.k])
        end
    end
    for _, e in ipairs(old) do
        if not taken[e.k] or drop[e.k] then
            if e.phase == "in" then leaving[#leaving + 1] = leave(e)
            elseif keep_leaving then leaving[#leaving + 1] = e end
        end
    end
    -- Mount numbers: kept while an entry lives; a new one takes the lowest free, else the oldest
    -- leaving entry's.
    for _, e in ipairs(out) do if e.m then used[e.m] = true end end
    for _, e in ipairs(leaving) do if e.m then used[e.m] = true end end
    for _, e in ipairs(out) do
        if not e.m then
            for m = 1, N.POOL do if not used[m] then e.m = m; break end end
            if not e.m then
                local l = table.remove(leaving, 1)
                e.m = l.m
            end
            used[e.m] = true
        end
    end
    for _, e in ipairs(leaving) do out[#out + 1] = e end
    stack:set(out)
end

local function refresh(drop) reconcile(feed_now(), true, drop) end
-- Dry the card `k` back into the stroke; the notification stays in the history.
function N.dry(k) refresh({ [k] = true }) end
-- Dry every card (an edge move): at once, with no keyframes at the new edge.
function N.clear()
    local out = {}
    stack:set(out)
    replying:set("")
end

-- ---------------------------------------------------------------------------------------------
-- Lettering

local function label(content, x, y, size, o)
    o = o or {}
    local w, h = o.width or 300, size * 1.5
    local align = o.align or "start"
    local left = align == "center" and x - w / 2 or (align == "end" and x - w or x)
    return rect {
        width = w, height = h, translate = { x = left, y = y - h / 2 }, opacity = o.opacity or 1, hittable = false,
        children = { text { content = content, font = Lt.SERIF, italic = o.italic or false, font_size = size,
            letter_spacing = o.spacing or 0, foreground = o.colour or PEN, animate = { foreground = FADE }, width = w,
            text_align = align, align_v = "center", elide = "end", translate = { x = 0, y = size * Lt.OPTICAL } } },
    }
end

local function cross(x, y, s, opacity)
    return path { width = x + s + 4, height = y + s + 4, stroke = PEN, stroke_width = 2, stroke_cap = "round",
        opacity = opacity, hittable = false,
        animate = { opacity = { duration = 140, easing = "out_quad" }, stroke = FADE },
        commands = { { op = "M", points = { x, y } }, { op = "L", points = { x + s, y + s } },
            { op = "M", points = { x + s, y } }, { op = "L", points = { x, y + s } } } }
end

-- The picture at a card's left, centred on (cx, cy): the sender's image, else its icon in one ink,
-- else the check the single card had.
local function picture(n, cx, cy, open)
    if n.image_path then
        return rect { width = 56, height = 56, translate = { x = cx - 28, y = cy - 28 }, radius = 28, clip = "rounded",
            hittable = false, border_width = 1.4, border_color = Pen.role(Lt.pal, "pen", 0.6),
            children = { image { source = n.image_path, fit = "cover", width = 56, height = 56, async = true } } }
    end
    if n.app_icon and n.app_icon ~= "" then
        -- No opacity above an effect.shader layer reaches it (not the card's, not this wrapper's), so
        -- every dried card left its icon over the windows: the owner saw a column of phone icons.
        -- `visible` does reach it; the icon goes at once as the card starts to dry.
        return rect { width = 34, height = 34, translate = { x = cx - 17, y = cy - 17 }, hittable = false,
            visible = open == true,
            children = { Ic.ink(n.app_icon, 34) } }
    end
    return rect { width = 2 * cx, height = 2 * cy, hittable = false, children = {
        path { width = 2 * cx, height = 2 * cy, stroke = PEN, stroke_width = 2.4, animate = { stroke = FADE },
            commands = { { op = "A", points = { cx, cy, 20.4, 0, 360 } } } },
        path { width = 2 * cx, height = 2 * cy, stroke = PEN, stroke_width = 2.8, stroke_cap = "round", stroke_join = "round",
            animate = { stroke = FADE },
            commands = { { op = "M", points = { cx - 9, cy + 1 } }, { op = "L", points = { cx - 3, cy + 7.5 } },
                { op = "L", points = { cx + 10, cy - 7 } } } },
    } }
end

-- ---------------------------------------------------------------------------------------------
-- The stack's ink, for the goo: one card per entry, its blobs P.bloom's, compiled for the card in
-- slot 0 and moved by the item's root. A new entry mounts with the drip's keyframes and plays them;
-- a slide only changes the root's eased translate, so nothing replays; a leaving entry switches to
-- the dry-back's, which carry it into whatever lies at its anchor (the card before it, or the
-- stroke).

local function copy(t) local o = {}; for k, v in pairs(t) do o[k] = v end; return o end
local function key(e) return e.k end

local function stack_ink(fill, verm)
    return list {
        items = stack, key = key,
        each = function(e)
            local c = N.card(ctx.edge, WS.n:get() or 1, e.h, ctx.W, ctx.H)
            local ks, pr = P.compiled(c)
            local open = e.phase == "in" and not yielding:get()
            local kids = {}
            for _, id in ipairs(P.IDS) do
                local q = pr[id]
                local p = open and q.on or q.off
                local link = id == "neck" or id == "web"
                local a = copy((open and ks.open or ks.close)[id])
                a.background = FADE
                kids[#kids + 1] = rect {
                    width = p.width, height = p.height, translate = p.translate,
                    scale = q.on.scale and p.scale or nil, origin = { x = 0.5, y = 0.5 },
                    radius = (id == "body" and p.radius) or (id == "web" and 0) or 8192,
                    -- The neck and the tether lie in what the card hangs from (the stroke, or the card
                    -- before it), so they take its colour: a critical card's vermilion stays its own.
                    background = ((link and e.up) or (not link and e.crit)) and verm or fill,
                    animate = a,
                }
            end
            local d = dir(ctx.edge)
            return rect { width = 0, height = 0, translate = { x = 0, y = d * e.off }, animate = { translate = MOVE },
                children = kids }
        end,
    }
end

-- ---------------------------------------------------------------------------------------------
-- The stack's faces and hit areas, keyed as the ink is.

local function by_id(id)
    for _, n in ipairs(feed_now()) do if n.id == id then return n end end
end

local draft = state("notes_draft", "") -- the reply as typed, for the Send blot
local function send_reply(id, t)
    replying:set("")
    draft:set("")
    if t and t:match("%S") then mantle.notifications:reply(id, t) end
end

local function card_face(e)
    local c = N.card(ctx.edge, WS.n:get() or 1, e.h, ctx.W, ctx.H)
    -- Read with :get(), so a replacement's new text rebuilds this card alone.
    local n = by_id(e.id) or { summary = "", body = {}, actions = {} }
    local w, h, m = N.W, e.h, e.m
    local hv = hover("note-hit-" .. m)
    local hx = hover("note-x-" .. m)
    local press = state("note_press_" .. m, false)
    local open = e.phase == "in" and not yielding:get()
    local typing = replying:get() == e.k and n.has_reply
    local faces = {
        picture(n, 58, 65, open),
        label(n.summary or "", 100, 46, 28, { italic = true, width = w - 160 }),
        label(line_of(n), 100, 86, 19, { opacity = 0.7, width = w - 140 }),
        cross(w - 42, 26, 12, hx:map(function(o) return o and 0.95 or 0.45 end)),
    }
    local hits = {
        rect { width = w, height = h, hover = hv,
            on_press = function() press:set(true) end,
            on_hover = function(inside) if not inside then press:set(false) end end,
            on_click = function()
                press:set(false)
                if n.has_default_action then mantle.notifications:invoke_action(e.id, "default") else N.dry(e.k) end
            end,
            on_wheel = function() N.dry(e.k) end },
        rect { width = 48, height = 48, translate = { x = w - 60, y = 8 }, hover = hx,
            on_click = function() N.dry(e.k) end },
    }
    if typing then
        local field = focus_target("note-reply")
        faces[#faces + 1] = Pen.stroke(Lt.pal, w, h, Pen.rule(100, w - 110, 172), { stroke_width = 1.2, opacity = 0.35,
            taper_start = 20, taper_end = 30 })
        hits[#hits + 1] = textfield {
            id = "note-reply-" .. m, focus_target = field, width = w - 216, height = 34, translate = { x = 100, y = 136 },
            font = Lt.SERIF, font_size = 20, foreground = PEN, animate = { foreground = FADE },
            placeholder = n.reply_placeholder or "Reply…", placeholder_color = Pen.role(Lt.pal, "pen", 0.45),
            caret = Pal.mid:map(function(p) return { color = p.pen, width = 2 } end),
            selection = Pal.mid:map(function(p) return { background = p.pen .. "40" } end),
            autofocus = true, accessible_name = "Reply",
            on_change = function(t) draft:set(t) end,
            on_submit = function(t) send_reply(e.id, t) end,
            on_cancel = function() replying:set("") end,
        }
        local f, hs = C.button { id = "note-" .. m .. "-send", pal = Lt.pal, text = "Send", kind = "key",
            box = { x = w - 104, y = 137, w = 78, h = 34 }, visible = buttons_on,
            on_click = function() send_reply(e.id, draft:get()) end }
        faces[#faces + 1] = gated(f)
        for _, x in ipairs(hs) do hits[#hits + 1] = x end
    elseif h == N.H_ACT then
        local x = 92
        local items = {}
        for i, a in ipairs(n.actions or {}) do
            if i > 3 then break end
            items[#items + 1] = { text = a.label ~= "" and a.label or a.key, run = function()
                mantle.notifications:invoke_action(e.id, a.key)
            end }
        end
        if n.has_reply then
            items[#items + 1] = { text = "Reply", run = function() draft:set(""); replying:set(e.k) end }
        end
        for i, it in ipairs(items) do
            local bw = math.floor(#it.text * 21 * 0.5 + 28)
            if x + bw > w - 24 then break end
            local f, hs = C.button { id = "note-" .. m .. "-a" .. i, pal = Lt.pal, text = it.text,
                box = { x = x, y = 132, w = bw, h = 44 }, on_click = it.run, visible = buttons_on }
            faces[#faces + 1] = gated(f)
            for _, hit in ipairs(hs) do hits[#hits + 1] = hit end
            x = x + bw + 8
        end
    end
    local face = rect { width = w, height = h, origin = { x = 0.5, y = 0.5 }, hittable = false,
        scale = press:map(function(p) return p and 0.97 or 1 end), animate = { scale = { duration = 90, easing = "out_quad" } },
        children = faces }
    -- The faces fade gated (lib/gate.lua: a card yielding to a popup stays mounted at 0, emoji and
    -- all), on a node of their own, so the slide's tween never holds the gate open. The hit areas sit
    -- outside the gate, so the card takes clicks while its lettering waits; the send blot's own hit
    -- area sits last, over the card's.
    -- Cut to the card's ink while it drips and dries (popups.lua's P.clip), from the same keyframes
    -- as its blobs in stack_ink.
    local ks, pr = P.compiled(c)
    return rect {
        width = 0, height = 0, translate = { x = 0, y = dir(ctx.edge) * e.off }, hittable = open,
        animate = { translate = MOVE },
        children = {
            P.clip("note-" .. m, { p = open and pr.body.on or pr.body.off, a = (open and ks.open or ks.close).body }, {
                rect(Gate.fade("note-face-" .. m, open, {
                    width = 0, height = 0,
                    opacity = open and 1 or 0,
                    animate = { opacity = open and { duration = P.FADE_IN, easing = "out_quad", delay = face_lead, from = 0 }
                        or { duration = P.FADE_OUT, easing = "in_quad" } },
                    children = { rect { width = w, height = h, translate = { x = c.x, y = c.y }, hittable = false, children = { face } } },
                }, leads[m])) }),
            rect { width = w, height = h, translate = { x = c.x, y = c.y }, children = hits },
        },
    }
end

-- ---------------------------------------------------------------------------------------------
-- The history mark on the stroke, beside the status glyphs: a ring when the history is empty, a
-- dot when not, a crescent in quiet hours.

function N.mark_at(edge, W, H)
    local b = G.stroke(edge, W, H)
    if edge == "top" then return b.x + b.w - 127, b.y + b.h / 2 end
    if edge == "left" then return b.x + b.w / 2, b.y + b.h - 164 end
    return b.x + 553, b.y + b.h / 2
end
function N.mark_hit(edge, W, H)
    local x, y = N.mark_at(edge, W, H)
    local b = G.stroke(edge, W, H)
    if edge == "left" then return { x = b.x, y = y - 15, w = b.w, h = 30 } end
    return { x = x - 13, y = b.y, w = 26, h = b.h }
end

local count = mantle.notifications:map(function(s) return #(s.feed or {}) end, 0)
local look = computed({ count, quiet }, function(n, q) return q and "quiet" or (n > 0 and "dot" or "ring") end)

local function mark_glyph(hv, pressed)
    local S = 24
    local body = Pal.role(Lt.pal, "body")
    return rect {
        width = S, height = S, origin = { x = 0.5, y = 0.5 },
        scale = computed({ hv, pressed }, function(h, p) return p and 0.9 or (h and 1.12 or 1) end),
        animate = { scale = { duration = 120, easing = "out_quad" } },
        children = {
            rect { width = 11, height = 11, radius = 5.5, translate = { x = 6.5, y = 6.5 }, border_width = 1.8, border_color = PEN,
                background = computed({ look, Lt.pal }, function(l, p) return l == "ring" and p.pen .. "00" or p.pen end),
                animate = { background = Pal.entry({ duration = 200, easing = "out_quad" }), border_color = FADE } },
            -- The crescent: the body's colour bites the dot.
            rect { width = 10, height = 10, radius = 5, translate = { x = 10.5, y = 4 }, background = body,
                opacity = look:map(function(l) return l == "quiet" and 1 or 0 end),
                animate = { opacity = { duration = 200, easing = "out_quad" }, background = FADE } },
        },
    }
end

-- ---------------------------------------------------------------------------------------------
-- The history card.

local function age(now, ts)
    local d = math.max(0, (now or ts) - ts)
    if d < 60 then return "now" end
    if d < 3600 then return math.floor(d / 60) .. " min" end
    if d < 86400 then return math.floor(d / 3600) .. " h" end
    return os.date("%a", ts)
end

-- Rows: one header per app (newest app first) and its notifications under it, newest first. Keys
-- "app:" .. name and "row:" .. id never meet.
local rows = computed({ mantle.notifications, store.muted }, function(s, muted)
    muted = type(muted) == "table" and muted or {}
    local order, groups = {}, {}
    for _, n in ipairs((s and s.feed) or {}) do
        if not n.transient then
            local a = n.app_name ~= "" and n.app_name or "?"
            if not groups[a] then groups[a] = {}; order[#order + 1] = a end
            local g = groups[a]
            g[#g + 1] = { k = "row:" .. tostring(n.id), kind = "row", id = n.id, title = n.summary or "", line = line_of(n),
                ts = n.timestamp, default = n.has_default_action, crit = crit(n) }
        end
    end
    local out = {}
    for i, a in ipairs(order) do
        out[#out + 1] = { k = "app:" .. a, kind = "app", app = a, muted = muted[a] == true, first = i == 1, n = #groups[a] }
        for _, r in ipairs(groups[a]) do out[#out + 1] = r end
    end
    return out
end, {})

local function set_muted(app, on)
    local m = {}
    for k, v in pairs(muted_now()) do m[k] = v end
    m[app] = on or nil
    store:set("muted", m)
    mantle.notifications:set_app_muted(app, on == true)
end

local function history(c, is_open)
    local w, h = c.w, c.h
    local LX, LY, LW = 26, 148, w - 52
    local LH = h - LY - 22
    local function row_node(r)
        if r.kind == "app" then
            local bid = "nh-mute-" .. Pen.seed(r.app) .. "-" .. #r.app
            local f, hs = C.button { id = bid, pal = Lt.pal, text = r.muted and "unmute" or "mute", size = 16,
                box = { x = LW - 92, y = 6, w = 86, h = 32 }, visible = is_open,
                on_click = function() set_muted(r.app, not r.muted) end }
            local kids = {
                label(r.app .. (r.muted and "  · muted" or ""), 14, 24, 16, { italic = true, opacity = 0.6, width = LW - 120, spacing = 0.6 }),
                f,
            }
            if not r.first then
                kids[#kids + 1] = Pen.stroke(Lt.pal, LW, 44, Pen.rule(10, LW - 6, 2), { stroke_width = 1.1, opacity = 0.2,
                    taper_start = 24, taper_end = 40 })
            end
            for _, x in ipairs(hs) do kids[#kids + 1] = x end
            return rect { width = LW, height = 44, children = kids }
        end
        local id = r.id
        return rect { width = LW, height = 60, children = {
            rect { width = LW - 40, height = 60,
                on_click = function()
                    if r.default then mantle.notifications:invoke_action(id, "default"); pop:set("") end
                end },
            label(r.title, 14, 20, 20, { italic = true, width = LW - 110, colour = r.crit and Pal.role(Lt.pal, "verm") or nil }),
            label(r.line, 14, 44, 15.5, { opacity = 0.62, width = LW - 70 }),
            label(mantle.clock:map(function(k) return age(k.time, r.ts) end, ""), LW - 40, 20, 14,
                { italic = true, align = "end", width = 70, opacity = 0.55 }),
            cross(LW - 26, 38, 10, 0.5),
            rect { width = 36, height = 36, translate = { x = LW - 38, y = 25 },
                on_click = function() mantle.notifications:dismiss(id) end },
        } }
    end
    local empty = rows:map(function(t) return #t == 0 end)
    local tog, tog_hits = C.toggle { id = "nh-quiet", pal = Lt.pal, value = quiet, label = "Quiet hours",
        box = { x = 40, y = 86, w = w - 80, h = 48 }, visible = is_open, on_change = function(v) quiet:set(v) end }
    local clr, clr_hits = C.button { id = "nh-clear", pal = Lt.pal, text = "Clear all", danger = true, size = 19,
        box = { x = w - 150, y = 34, w = 112, h = 44 }, visible = is_open,
        on_click = function()
            for _, n in ipairs(feed_now()) do mantle.notifications:dismiss(n.id) end
        end }
    local faces = {
        label("Notifications", 40, 58, 30, { italic = true, width = 260 }),
        rect { width = w - 72, height = 1.4, background = PEN, opacity = 0.22, translate = { x = 36, y = 140 },
            animate = { background = FADE }, hittable = false },
        tog, clr,
        label("Nothing here", w / 2, LY + LH / 2, 22, { italic = true, align = "center", width = 300,
            opacity = empty:map(function(e) return e and 0.5 or 0 end) }),
        rect { width = LW, height = LH, translate = { x = LX, y = LY }, clip = "box", hittable = is_open, children = {
            list { width = LW, height = LH, items = rows, key = key, each = row_node, scroll = scroll("notes-history") },
        } },
    }
    -- Its rows hold the senders' text, emoji and all: the faces are gated (lib/gate.lua), so nothing
    -- stays once they have faded. The card's own hit areas sit outside the gate, so it swallows and
    -- takes clicks while its lettering waits; the rows' clicks come with their faces.
    -- The faces land and are cut to the ink as P.letters' are (popups.lua), by the bloom's lead and
    -- clip; the clip works in stage coordinates, so it sits outside the card's own translate.
    local b = P.bloomed("notes")
    local at = { x = c.x, y = c.y }
    local hits = {
        -- The card swallows clicks; the rows take theirs.
        rect { width = w, height = h, visible = is_open, on_click = function() end },
    }
    for _, x in ipairs(tog_hits) do hits[#hits + 1] = x end
    for _, x in ipairs(clr_hits) do hits[#hits + 1] = x end
    return rect { width = 0, height = 0, children = {
        rect { width = w, height = h, translate = at, children = { hits[1] } },
        P.clip("notes-history", b.clip, { rect { width = w, height = h, translate = at, children = {
            rect(Gate.fade("notes-history", is_open, {
                width = w, height = h,
                opacity = is_open:map(function(o) return o and 1 or 0 end),
                animate = is_open:map(function(o)
                    return { opacity = { duration = o and P.FADE_IN or P.FADE_OUT, easing = o and "out_quad" or "in_quad",
                        delay = o and b.lead or 0 } }
                end),
                children = faces,
            }, b.lead)),
        } } }),
        rect { width = w, height = h, translate = at, children = { table.unpack(hits, 2) } },
    } }
end

-- ---------------------------------------------------------------------------------------------
-- Building it, once per evaluation.
--
-- o: { edge (the edge at rest; "none" while nothing is on screen), on_screen (I.edge), W, H, pal,
--      fill (the stroke's fill signal), seen (shell.lua's I.seen), letters (fn(edge) -> shown,
--      delay_ms: as letters.lua's groups fade), popups ({ [pop value] = card }), osd_open (signal)
--      and osd_card }
-- Returns { ink (nodes for the goo), face (the stack's faces and hits, and the history card: put
-- after the hit areas), marks (for the lettering), hits (the mark's), typing (signal), key (the
-- history's key handler), cancel (fn) }.
function N.build(o)
    ctx = { edge = o.edge, W = o.W, H = o.H }
    local verm = Pal.role(o.pal, "verm")

    -- The stack yields to an open card over its place (N.extent): o.popups names each popup's card
    -- by its `pop` value; the OSD's while it shows. A card that yields keeps its place in the stack.
    local blocks = {}
    local function blocking(r)
        if type(r) == "userdata" then r = r:get() end -- a card that moves (the tray's menu)
        return r ~= nil and overlaps(r, N.extent(o.edge ~= "none" and o.edge or "top", WS.n:get() or 1, o.W, o.H))
    end
    local hist_card = nil
    if o.edge ~= "none" then
        local mx, my = N.mark_at(o.edge, o.W, o.H)
        hist_card = G.card(o.edge, mx, my, N.HIST_W, N.HIST_H, o.W, o.H, 0.9)
    end
    for name, r in pairs(o.popups or {}) do blocks[name] = r end
    blocks.notes = hist_card
    -- A card that moves (a signal: the tray's menu, a submenu that grows, the updates card on its
    -- mark) is read again when it changes.
    ---@type any[]
    local deps = { pop, o.osd_open or false, WS.n }
    for _, r in pairs(blocks) do if type(r) == "userdata" then deps[#deps + 1] = r end end
    yielding = computed(deps, function(p, osd)
        if p ~= "" and blocking(blocks[p]) then return true end
        return osd == true and blocking(o.osd_card)
    end, false)
    yielding:on_change(function(y) if not y then refresh() end end)
    -- The stack's controls leave the Tab order while it yields, and while the launcher is open
    -- wherever it hangs: its field holds the keyboard, and any named control on the stage would take
    -- Tab from it. The stack itself stays (it dries only where the launcher's card meets it).
    buttons_on = computed({ yielding, pop }, function(y, p) return not y and p ~= "launcher" end)
    pop:on_change(function(p) if p == "launcher" then replying:set("") end end)

    -- The server's DND follows quiet hours; muted apps are told again on every evaluation.
    local function apply_quiet(q)
        mantle.notifications:set_dnd(q == true)
        if q then
            local drop = {}
            for _, e in ipairs(stack:get() or {}) do if e.phase == "in" and not e.crit then drop[e.k] = true end end
            refresh(drop)
        end
    end
    quiet:on_change(apply_quiet)
    timer(1, function()
        mantle.notifications:set_dnd(quiet:get() == true)
        for app, on in pairs(muted_now()) do if on then mantle.notifications:set_app_muted(app, true) end end
    end)
    -- The file may change from outside (another shell, an edit): tell the server what changed.
    store.muted:on_change(function(now, before)
        now, before = type(now) == "table" and now or {}, type(before) == "table" and before or {}
        for app, on in pairs(before) do if on and not now[app] then mantle.notifications:set_app_muted(app, false) end end
        for app, on in pairs(now) do if on and not before[app] then mantle.notifications:set_app_muted(app, true) end end
        refresh()
    end)

    mantle.notifications:on_change(function(s, prev)
        if prev == nil and seen:get() == false then
            local f = {}
            for _, n in ipairs((s and s.feed) or {}) do f[ev(n)] = true end
            seen:set(f)
            return
        end
        reconcile((s and s.feed) or {}, true)
    end)
    WS.n:on_change(function() refresh() end)
    -- A reload lost the leaving entries' timers: start from the feed with nothing leaving.
    if server() ~= nil or seen:get() ~= false then reconcile(feed_now(), false) end

    -- The reply holds the keyboard only while its card hangs; anything else ends it.
    local typing = computed({ replying, stack, yielding }, function(r, s, y)
        if r == "" or y then return false end
        for _, e in ipairs(s) do if e.k == r and e.phase == "in" then return true end end
        return false
    end)
    stack:on_change(function()
        if replying:get() ~= "" and not typing:get() then replying:set("") end
    end)
    if replying:get() ~= "" and not typing:get() then timer(1, function() replying:set("") end) end

    -- Every countdown waits while the pointer is on a card or a reply is being written.
    local hv = {}
    for m = 1, N.POOL do hv[#hv + 1] = hover("note-hit-" .. m) end
    hv[#hv + 1] = typing
    local hold = computed(hv, function(...)
        for _, v in ipairs({ ... }) do if v then return true end end
        return false
    end)
    hold:on_change(function(v) mantle.notifications:hold_expiry(v and 300 or 0) end)
    timer(1, function() mantle.notifications:hold_expiry(hold:get() and 300 or 0) end)

    -- The faces' leads: built here, once per evaluation, so a face rebuilt by its list keeps them.
    face_lead = P.lead(N.card(o.edge == "none" and "top" or o.edge, WS.n:get() or 1, N.H, o.W, o.H))
    for m = 1, N.POOL do
        local opened = computed({ stack, yielding }, function(s, y)
            if y then return false end
            for _, e in ipairs(s or {}) do if e.m == m then return e.phase == "in" end end
            return false
        end)
        leads[m] = delay(opened, face_lead)
    end

    local out = { typing = typing }
    out.cancel = function() replying:set("") end
    out.ink = { stack_ink(o.fill, verm) }
    local face = { list { items = stack, key = key, each = card_face } }

    -- The history card, from the mark.
    local hist_open = pop:map(function(p) return p == "notes" end)
    if hist_card then
        local HC = hist_card
        for _, node in ipairs(P.bloom("notes", HC, hist_open, o.fill, o.seen)) do out.ink[#out.ink + 1] = node end
        face[#face + 1] = history(HC, hist_open)
    end
    out.face = rect { width = o.W, height = o.H, children = face }
    -- Keys while the history is open: Up and Down a row, Page Up and Down a page, Home and End.
    local hs = scroll("notes-history")
    out.key = function(k)
        local page = N.HIST_H - 170
        local by = ({ Down = 60, Up = -60, Page_Down = page, Page_Up = -page })[k.name]
        if by then hs:scroll_by(by); return true end
        if k.name == "Home" then hs:scroll_to(0); return true end
        if k.name == "End" then hs:scroll_to(100000); return true end
        return false
    end

    -- The marks, one per edge, fading with letters.lua's groups.
    local hm = hover("notes-mark")
    local pressed = state("notes_mark_press", false)
    out.marks = {}
    for _, e in ipairs({ "top", "left", "bottom" }) do
        local shown, delay = o.letters(e)
        local x, y = N.mark_at(e, o.W, o.H)
        out.marks[#out.marks + 1] = rect {
            id = "notes-mark-" .. e, width = 24, height = 24, translate = { x = x - 12, y = y - 12 }, hittable = false,
            opacity = shown and 1 or 0,
            animate = { opacity = { duration = shown and 260 or 180, easing = shown and "out_quad" or "in_quad", delay = shown and delay or 0 } },
            children = { mark_glyph(e == o.on_screen and hm or false, e == o.on_screen and pressed or false) },
        }
    end
    out.hits = {}
    if o.on_screen ~= "none" then
        local r = N.mark_hit(o.on_screen, o.W, o.H)
        out.hits[1] = rect { width = r.w, height = r.h, translate = { x = r.x, y = r.y }, hover = hm,
            on_press = function() pressed:set(true) end,
            on_hover = function(inside) if not inside then pressed:set(false) end end,
            on_click = function() pressed:set(false); pop:set(pop:get() == "notes" and "" or "notes") end }
    end

    -- For tests: `mantle call notes`.
    action("notes", function()
        local st = {}
        for _, e in ipairs(stack:get() or {}) do
            st[#st + 1] = string.format("%s:m%s:%d:%d:%s", e.k, tostring(e.m), e.h, e.off, e.phase)
        end
        local sn, nseen = seen:get(), 0
        if type(sn) == "table" then for _ in pairs(sn) do nseen = nseen + 1 end end
        local muted = {}
        for a, on in pairs(muted_now()) do if on then muted[#muted + 1] = a end end
        local s, max_id = server(), 0
        for _, n in ipairs(feed_now()) do max_id = math.max(max_id, n.id) end
        return { stack = st, max_id = max_id, seen = sn == false and "unseeded" or nseen, feed = #feed_now(), quiet = quiet:get(),
            dnd = s and s.dnd or nil, muted = muted, reply = replying:get(), typing = typing:get(), hold = hold:get(),
            rows = #rows:get(), store = store_path(), icons = Ic.count() }
    end)
    return out
end

return N
