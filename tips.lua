-- Tooltips (SCOPE.md: "a small ink drip naming what is under the pointer"): a small drop hangs off
-- the stroke under the item the pointer rests on, on a neck, and spreads into a pill holding its
-- name in the pen. It names every stroke item: an empty bead (its workspace), each
-- status glyph (its state and value), the clock (the date), the search glyph, the history mark,
-- the ⊕, the open drop's icons and the system marks (marks.lua's sources).
--
-- Timing: it drips DELAY ms after the pointer comes to rest on an item; moving to another item
-- while one shows (or within REPEAT ms of one folding) moves it there at once, the drop running
-- along the stroke; leaving every item folds it back after LINGER ms. Nothing shows while a popup is
-- open, the ink moves or a reply is typed. The item shown is the named state `tip_on`, and an
-- evaluation that finds it out of step with the pointer schedules the change again (a reload drops
-- timers).
--
-- It never takes a click: its ink is in the goo and its lettering in the lettering layer, both
-- `hittable = false`; it reads the hit areas' hovers (and the status glyphs' `pointer`), adding none.
-- A bead's drip hangs past the bead's dripped drop (geom.lua's TIP.deep), so the two never meet.
local G = require("lib.geom")
local Pal = require("lib.palette")
local Lt = require("letters")
local Gate = require("lib.gate")
local WS = require("ws")
local M = {}

M.DELAY, M.LINGER, M.REPEAT = 450, 140, 400
local SIZE = 17 -- the name's size, P052
local FOLD = 0.15
local NECK = 12 -- the neck's width: wider than the ~10.8 px a lone strip needs to survive the blur
local SLIDE = { duration = 220, easing = "in_out_cubic" }
local DRIP = { duration = 340, easing = "out_back" }
local DRY = { duration = 200, easing = "in_cubic" }
M.COLLAR = 2.5 -- the paper collar under the drop, as drops.lua's
-- When the name lands, in ms after the drip starts: the first moment the pill, scaling up from FOLD
-- on DRIP's out_back while it travels out to its place, holds the widest name (420 px, less
-- width_of's 30 px margin). Worked out where the pill travels furthest, across the rail from a bead
-- (G.TIP.deep); everywhere else it holds the name sooner. About 115 ms of DRIP's 340.
local function out_back(p) local c1 = 1.70158; return 1 + (c1 + 1) * (p - 1) ^ 3 + c1 * (p - 1) ^ 2 end
M.LEAD = (function()
    local w = 420
    local travel = G.TIP.deep + w / 2
    for ms = 0, DRIP.duration do
        local e = out_back(ms / DRIP.duration)
        if (1 - e) * travel + (w - 30) / 2 <= (FOLD + (1 - FOLD) * e) * w / 2 then return ms end
    end
    return DRIP.duration
end)()

-- The pill's width for `s`: P052 at SIZE runs about half an em a character.
local function width_of(s)
    local n = utf8.len(s or "") or #(s or "")
    return math.max(56, math.min(420, math.floor(n * SIZE * 0.5 + 30)))
end

-- ---------------------------------------------------------------------------------------------
-- The sources: { name, hover = <boolean signal>, info = <signal of { text, x, y, deep } or false> }

local function date_text(c)
    local d = os.date("*t", c.time)
    return os.date("%A ", c.time) .. d.day .. os.date(" %B %Y", c.time)
end

local function volume_text(s)
    if not s or s.kind == "none" then return "No sound output" end
    if s.tier == "muted" then return "Sound muted" end
    local pct = math.floor((s.level or 0) * 100 + 0.5)
    return (s.kind == "headphones" and "Headphones " or "Volume ") .. pct .. " %"
end

local function network_text(s, n)
    local k = s and s.kind or "none"
    local vpn = (s and s.vpn) and "  ·  VPN" or ""
    if k == "wifi" then
        local d = nil
        for _, x in ipairs((n and n.wifi_devices) or {}) do if x.connected then d = x end end
        local st = d and d.strength and ("  ·  " .. d.strength .. " %") or ""
        return "Wi-Fi " .. ((n and n.ssid) or "") .. st .. vpn
    end
    local words = { ethernet = "Wired", link = "Connected", hard = "Wi-Fi switched off", airplane = "Airplane mode",
        offline = "Offline", connecting = "Joining " .. ((n and (n.connecting_ssid or n.ssid)) or "") .. "…",
        wifi_off = "Wi-Fi off", searching = "Wi-Fi: not joined", none = "Network" }
    return (words[k] or "Network") .. vpn
end

local function battery_text(s, b)
    if not s or s.kind == "none" then return "On mains" end
    local pct = (b and tonumber(b.percent)) and (math.floor(b.percent + 0.5) .. " %") or ""
    local words = { charging = "charging", full = "full", held = "on mains, not charging", empty = "empty",
        critical = "critical", low = "low" }
    local w = words[s.kind]
    return "Battery " .. pct .. (w and ("  ·  " .. w) or "")
end

-- The stroke's own items on `edge` at rest: the clock, the search glyph, the status glyphs, the
-- history mark and the beads. o: { edge, W, H, status (Gl.live()), hv = { clock, search, glyphs },
-- glyphs_ptr (pointer signal on the glyphs' hit area), mark_hover, mark_at = fn() -> x, y, quiet }.
function M.stroke_sources(o)
    local edge, W, H = o.edge, o.W, o.H
    local L = G.letters(edge, W, H)
    local out = {}
    local function add(name, h, info) out[#out + 1] = { name = name, hover = h, info = info } end
    add("clock", o.hv.clock, mantle.clock:map(function(c)
        return { text = date_text(c), x = L.clock.x, y = L.clock.y }
    end, false))
    add("search", o.hv.search, o.hv.search:map(function()
        return { text = "Search apps", x = L.search.x, y = L.search.y }
    end))
    -- The status glyphs share one hit area; the pointer's place in it says which one.
    local col = L.glyphs.dir == "column"
    local function which(p)
        if not p then return nil end
        local v = col and p.y or p.x
        if v < (col and 45 or 51) then return 1 end
        if v < (col and 89 or 103) then return 2 end
        return 3
    end
    local function centre(i)
        if col then return L.glyphs.x, L.glyphs.y + ({ 15, 59, 103 })[i] end
        return L.glyphs.x + ({ 17, 69, 123 })[i], L.glyphs.y
    end
    local st = o.status
    add("glyphs", o.hv.glyphs, computed({ o.glyphs_ptr, st.volume, st.network, st.battery, mantle.network, mantle.battery },
        function(p, v, n, b, net, bat)
            local i = which(p)
            if not i then return false end
            local x, y = centre(i)
            local t = i == 1 and volume_text(v) or (i == 2 and network_text(n, net) or battery_text(b, bat))
            return { text = t, x = x, y = y, key = i }
        end, false))
    if o.mark_hover then
        local mx, my = o.mark_at()
        add("mark", o.mark_hover, computed({ mantle.notifications, o.quiet }, function(s, q)
            local n = #((s and s.feed) or {})
            local t = n == 0 and "No notifications" or (n == 1 and "1 notification" or (n .. " notifications"))
            if q then t = t .. "  ·  quiet hours" end
            return { text = t, x = mx, y = my }
        end, false))
    end
    -- The beads, by drops.lua's pool: slot j, or on the dock the j-th bead from its right end (the ⊕
    -- is the last slot). One source for them all: which slot the pointer is on, then that one
    -- workspace's words. (One `computed` per slot cost 4.2 ms of CPU on a workspace push.) Unfolded,
    -- each bead's name is in the stroke and a bead with windows opens its drop, so the tip speaks
    -- only for an empty bead, and hangs past where a drop would.
    local hv = {}
    for j = 0, G.slots(edge, W, H) - 1 do hv[#hv + 1] = hover("ws-bead-" .. j) end
    local at = computed(hv, function(...)
        local hs = { ... }
        for k = 1, #hs do if hs[k] then return k - 1 end end
        return -1
    end, -1)
    local bead = computed({ at, WS.items, WS.cur_n }, function(j, s, n)
        if j < 0 then return false end
        local i = edge == "bottom" and ((n or 1) - 2 - j) or j
        local e = (s and i >= 0) and WS.at_slot(s, i) or nil
        if not e or #e.wins > 0 then return false end
        local x, y = G.bead(edge, e.slot, e.n, W, H)
        local t = e.label
        if e.name and e.number and e.name ~= tostring(e.number) then t = e.number .. "  ·  " .. e.name end
        t = t .. (e.urg and "  ·  urgent" or "  ·  empty")
        return { text = t, x = x, y = y, deep = true }
    end, false)
    add("bead", bead:map(function(b) return b ~= false end), bead)
    -- The ⊕: where it goes.
    local ph = hover("ws-plus")
    add("plus", ph, computed({ ph, WS.cur_n, WS.empty, WS.unfold }, function(_, n, em, u)
        local x, y = G.bead(edge, n - 1, n, W, H)
        -- Unfolded, past where a neighbour's drop could hang.
        return { text = em and ("Go to an empty workspace  ·  " .. em.label) or "No empty workspace", x = x, y = y, deep = u }
    end, false))
    -- The open drop's icons: the window's title and app, hanging past the drop.
    local Dr = require("drops")
    local ih = {}
    for i = 1, G.PILL.cols * G.PILL.rows do ih[#ih + 1] = hover("ws-icon-" .. i) end
    local cell = computed(ih, function(...)
        local hs = { ... }
        for k = 1, #hs do if hs[k] then return k end end
        return 0
    end, 0)
    local Dock = require("dock")
    add("icon", cell:map(function(k) return k > 0 end), computed({ cell, Dr.cells(edge, W, H) }, function(k, c)
        local x = k > 0 and c.list[k] or nil
        if not x then return false end
        local q = c.q
        local _, _, th = G.inward(edge)
        local t = x.more and (x.more .. " more windows") or Dock.tip(x.win, x.app)
        -- Past the pill: its far side from the stroke's centre line, plus a margin.
        local reach = q.near + ((edge == "left") and q.w or q.h) + 20 - th / 2
        local bx, by = q.bx, q.by
        if edge == "left" then by = x.y else bx = x.x end
        return { text = t, x = bx, y = by, reach = reach + th / 2 }
    end, false))
    return out
end

-- ---------------------------------------------------------------------------------------------
-- The tip

-- o: { edge (at rest), on_screen, W, H, fill and paper (signals), sources (list), block (signal:
-- true hides) }. Returns { ink (for the goo), collar (for the paper collar's goo), letters }.
function M.build(o)
    local edge, W, H = o.edge, o.W, o.H
    local srcs = o.sources
    local tip_on = state("tip_on", "")
    if o.on_screen == "none" then return { ink = {}, collar = {}, letters = {} } end

    -- The item under the pointer now ("" for none, or while blocked).
    local deps = { o.block }
    for _, s in ipairs(srcs) do deps[#deps + 1] = s.hover end
    local want = computed(deps, function(blocked, ...)
        if blocked then return "" end
        local hs = { ... }
        for i, s in ipairs(srcs) do if hs[i] then return s.name end end
        return ""
    end, "")
    local hidden_at = -math.huge
    local token = 0
    local function sync(v)
        token = token + 1
        local t = token
        local cur = tip_on:get()
        if v == cur then return end
        if v == "" then
            timer(M.LINGER, function()
                if t == token and want:get() == "" then tip_on:set(""); hidden_at = mantle.clock:now() end
            end)
        elseif cur ~= "" or (mantle.clock:now() - hidden_at) * 1000 < M.REPEAT then
            tip_on:set(v)
        else
            timer(M.DELAY, function() if t == token and want:get() == v then tip_on:set(v) end end)
        end
    end
    want:on_change(sync)
    sync(want:get())

    -- What shows: the shown source's info, placed; the last one again while it folds.
    local idx = {}
    for i, s in ipairs(srcs) do idx[s.name] = i end
    local ideps = { tip_on }
    for _, s in ipairs(srcs) do ideps[#ideps + 1] = s.info end
    local last = { on = false, text = "", x = -100, y = -100, w = 56, h = G.TIP.h, ox = 0, oy = 0, neck = 0 }
    local content = computed(ideps, function(name, ...)
        local infos = { ... }
        local i = idx[name]
        local inf = i and infos[i] or nil
        if not inf or inf.text == nil or inf.text == "" then
            local c = {}
            for k, v in pairs(last) do c[k] = v end
            c.on = false
            return c
        end
        local w, h = width_of(inf.text), G.TIP.h
        local p = G.tip(edge, inf.x, inf.y, w, h, inf.deep, W, H, inf.reach)
        last = { on = true, text = inf.text, x = inf.x, y = inf.y, w = w, h = h, ox = p.ox, oy = p.oy, neck = p.neck, deep = inf.deep }
        return last
    end)

    -- The neck, in the pill's space: from the pill's near side back to the stroke's centre line.
    local function neck_rect(c)
        if edge == "left" then return { x = -c.ox, y = -c.oy - NECK / 2, w = c.neck + 2, h = NECK } end
        if edge == "bottom" then return { x = -c.ox - NECK / 2, y = c.h / 2 - 2, w = NECK, h = c.neck + 2 } end
        return { x = -c.ox - NECK / 2, y = -c.oy, w = NECK, h = c.neck + 2 }
    end
    local pill = content:map(function(c) return { x = -c.w / 2, y = -c.h / 2, w = c.w, h = c.h } end)
    local neck = content:map(neck_rect)
    local on = content:map(function(c) return c.on end)
    -- The drop's ink in `fill`, `inflate` px fatter all round (the paper collar under the ink).
    local function drop(id, fill, inflate)
        local function grow(r)
            return r:map(function(v) return { x = v.x - inflate, y = v.y - inflate, w = v.w + 2 * inflate, h = v.h + 2 * inflate } end)
        end
        local function node(r, radius)
            r = grow(r)
            return rect { width = r:map(function(v) return v.w end), height = r:map(function(v) return v.h end),
                translate = r:map(function(v) return { x = v.x, y = v.y } end), radius = radius, background = fill,
                animate = { width = SLIDE, height = SLIDE, translate = SLIDE, background = Pal.fade } }
        end
        return rect {
            id = id, width = 0, height = 0,
            translate = content:map(function(c) return { x = c.x, y = c.y } end), animate = { translate = SLIDE },
            children = { rect {
                width = 0, height = 0, origin = { x = 0.5, y = 0.5 },
                translate = content:map(function(c) return c.on and { x = c.ox, y = c.oy } or { x = 0, y = 0 } end),
                scale = on:map(function(v) return v and 1 or FOLD end),
                animate = on:map(function(v) return v and { translate = DRIP, scale = DRIP } or { translate = DRY, scale = DRY } end),
                children = { node(neck, 0), node(pill, 8192) },
            } },
        }
    end
    local ink = drop("tip-ink", o.fill, 0)
    local collar = drop("tip-collar", o.paper, M.COLLAR)
    -- The name, landing once the drop has spread. It keeps the last text while off (a window's
    -- title, a mark's words), so its fade is gated (lib/gate.lua), on a node of its own: the slide
    -- would hold the gate open.
    local letters = rect {
        id = "tip-letters", width = 0, height = 0, hittable = false,
        translate = content:map(function(c) return { x = c.x + c.ox, y = c.y + c.oy } end),
        animate = { translate = SLIDE },
        children = { rect(Gate.fade("tip-letters", on, {
            width = 0, height = 0,
            animate = on:map(function(v)
                return { opacity = v and { duration = 160, easing = "out_quad", delay = M.LEAD } or { duration = 70 } }
            end),
            opacity = on:map(function(v) return v and 1 or 0 end),
            children = { rect {
                width = content:map(function(c) return c.w - 20 end), height = SIZE * 1.6,
                translate = content:map(function(c) return { x = -(c.w - 20) / 2, y = -SIZE * 0.8 } end),
                animate = { width = SLIDE, translate = SLIDE },
                children = { text { content = content:map(function(c) return c.text end), font = Lt.SERIF, italic = true,
                    font_size = SIZE, letter_spacing = 0.3, foreground = Lt.PEN, animate = { foreground = Pal.fade },
                    width = content:map(function(c) return c.w - 20 end), text_align = "center", align_v = "center", elide = "end",
                    translate = { x = 0, y = SIZE * Lt.OPTICAL } } },
            } },
        }, M.LEAD)) },
    }

    action("tips", function()
        local c = content:get()
        return { want = want:get(), on = tip_on:get(), text = c.on and c.text or "", x = c.x, y = c.y, w = c.w,
            pill = c.on and { x = c.x + c.ox, y = c.y + c.oy } or false }
    end)
    return { ink = { ink }, collar = { collar }, letters = { letters } }
end

return M
