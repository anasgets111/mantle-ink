-- The apps (dock.lua) and the tray (tray.lua) on the stroke: one run of icons in one ink, the apps
-- first and the tray after them, laid out per edge by lib/geom.lua's strip (shell/NOTES.md, "Apps,
-- tray and tooltips"):
--   bar   right-aligned against the search glyph, growing left into the title's room
--   rail  above the search glyph, growing up towards the notification's neck
--   dock  past the history mark, growing right; the dock's own length follows (`xr`)
--
-- An icon is lib/icons.lua's one ink (the theme's -symbolic in the pen role when it has one, else
-- the colour icon "cut" by shaders/oneink.frag); an app with no icon is its initial in a pen ring.
-- Under a running app a pen dot (two for two or more windows), a dash under the focused one, in
-- vermilion when one of its windows is urgent. A tray item that needs attention draws its
-- attention artwork in vermilion.
--
-- The icons are a keyed list (keys "app:<desktop id>", "win:<app id>", "tray:<id>", unique by
-- construction in the models) whose items slide to new places on an eased translate and fade in
-- and out. The hit areas are a fixed pool by slot (hover names "strip-hit-J"), as the beads' are,
-- so a name never carries a tray id.
local G = require("lib.geom")
local Pal = require("lib.palette")
local Ic = require("lib.icons")
local Lt = require("letters")
local WS = require("ws")
local Dock = require("dock")
local Tray = require("tray")
local M = {}

local MOVE = { duration = 420, easing = "in_out_cubic" }
local TOUCH = { duration = 120, easing = "out_quad" }
M.POOL = 48 -- hit areas: more than any edge shows (the bar at its closest pitch, 1920 wide: 30)

-- Built once per evaluation, before the ink's rest shape (the dock's length depends on it).
-- o: { pinned (the settings' list), W, H, marks (optional: per edge, a signal of the system marks'
-- spec, shell/marks.lua's `spec`, which take room at the run's free end) }.
function M.model(o)
    local W, H = o.W, o.H
    Dock.model(o.pinned)
    local none = WS.n:map(function() return {} end)
    local function layout(edge)
        local mk = (o.marks and o.marks[edge]) or none
        return computed({ Dock.items, Tray.items, WS.n, mk }, function(apps, tray, n, marks)
            apps, tray = apps or {}, tray or {}
            local L = G.strip(edge, n or 1, W, H, #apps, #tray, marks)
            local list = {}
            local function add(kind, item, c, p)
                local x, y = G.along(edge, c, n, W, H)
                list[#list + 1] = { k = item.k, kind = kind, item = item, c = c, p = p, x = x, y = y, slot = #list }
            end
            local rest = {}
            for i, a in ipairs(apps) do
                if L.app[i] then add("app", a, L.app[i], L.pa) else rest[#rest + 1] = { kind = "app", item = a } end
            end
            for i, t in ipairs(tray) do
                if L.tray[i] then add("tray", t, L.tray[i], L.pt) else rest[#rest + 1] = { kind = "tray", item = t } end
            end
            -- Marks a full rail left out (geom.lua's `mark_out`) are rows in the "more" card too.
            local names = {}
            for _, m in ipairs(marks or {}) do names[m.k] = m.name end
            for _, k in ipairs(L.mark_out or {}) do
                rest[#rest + 1] = { kind = "mark", item = { k = "mark:" .. k, mark = k, name = names[k] or k } }
            end
            if L.more then
                local warn = false
                for _, r in ipairs(rest) do if r.item.urgent or r.item.attention then warn = true end end
                add("more", { k = "more", name = "+" .. #rest, rest = rest, warn = warn }, L.more, L.pm)
            end
            return { L = L, list = list, n = n or 1, rest = rest }
        end)
    end
    M.layout = { top = layout("top"), left = layout("left"), bottom = layout("bottom") }
    -- The dock's growth to the right, for the ink's rest shape and a move's start.
    M.xr = M.layout.bottom:map(function(l) return l.L.xr end)
    -- Where the bar's title must end.
    M.title_end = M.layout.top:map(function(l) return G.title_end(l.L, W, H) end)
    return M
end

-- ---------------------------------------------------------------------------------------------
-- Drawing

-- An app with no icon: its initial, in a pen ring.
local function initial(name, size, role)
    local s = tostring(name or "?")
    local ch = s:match("[%z\1-\127\194-\244][\128-\191]*") or "?"
    local col = Pal.role(Lt.pal, role)
    return rect { width = size, height = size, hittable = false, children = {
        rect { width = size - 2, height = size - 2, translate = { x = 1, y = 1 }, radius = 8192,
            border_width = 1.6, border_color = col, animate = { border_color = Lt.GLYPH_FADE } },
        rect { width = size, height = size * 1.5, translate = { x = 0, y = -size * 0.25 }, children = {
            text { content = ch:upper(), font = Lt.SERIF, font_size = size * 0.58, foreground = col, width = size,
                text_align = "center", align_v = "center", animate = { foreground = Lt.GLYPH_FADE },
                translate = { x = 0, y = size * 0.58 * Lt.OPTICAL } } } },
    } }
end

-- The running and focused marks of an app, beside its icon towards the windows.
local function marks(edge, item)
    local n = #item.wins
    if n == 0 then return {} end
    local ix, iy, th = G.inward(edge)
    local off = math.min(th / 2 - 6, 18)
    local cx, cy = ix * off, iy * off
    local col = Pal.role(Lt.pal, item.urgent and "verm" or "pen")
    local function bar(along, across, d)
        local w, h = G.box(edge, along, across)
        local dx, dy = G.box(edge, d, 0)
        return rect { width = w, height = h, radius = 8192, background = col, translate = { x = cx + dx - w / 2, y = cy + dy - h / 2 },
            animate = { background = Lt.GLYPH_FADE }, hittable = false }
    end
    if item.focused then return { bar(14, 3, 0) } end
    if n >= 2 then return { bar(4, 4, -3.5), bar(4, 4, 3.5) } end
    return { bar(4, 4, 0) }
end

-- The "more" mark: how many were left out, in a pen ring (vermilion if one of them is urgent or
-- needs attention).
local function more_glyph(item, size)
    local col = Pal.role(Lt.pal, item.warn and "verm" or "pen")
    return rect { width = size, height = size, hittable = false, children = {
        rect { width = size - 2, height = size - 2, translate = { x = 1, y = 1 }, radius = 8192,
            border_width = 1.4, border_color = col, animate = { border_color = Lt.GLYPH_FADE } },
        rect { width = size, height = size * 1.5, translate = { x = 0, y = -size * 0.25 }, children = {
            text { content = item.name, font = Lt.SERIF, italic = true, font_size = size * 0.5, foreground = col, width = size,
                text_align = "center", align_v = "center", animate = { foreground = Lt.GLYPH_FADE },
                translate = { x = -1, y = size * 0.5 * Lt.OPTICAL } } } },
    } }
end

local function face(edge, e, hov, pressed)
    local S = G.STRIP.icon
    local item = e.item
    local role = (e.kind == "tray" and item.attention) and "verm" or "pen"
    local glyph
    if e.kind == "more" then glyph = more_glyph(item, S)
    else glyph = item.icon and Ic.ink(item.icon, S, role) or initial(item.name, S, role) end
    local kids = {
        rect { width = S, height = S, translate = { x = -S / 2, y = -S / 2 }, origin = { x = 0.5, y = 0.5 },
            scale = computed({ hov, pressed }, function(h, p) return p and 0.94 or (h and 1.06 or 1) end),
            animate = { scale = TOUCH }, children = { glyph } },
    }
    if e.kind == "app" then for _, m in ipairs(marks(edge, item)) do kids[#kids + 1] = m end end
    return rect {
        width = 0, height = 0, translate = { x = e.x, y = e.y }, opacity = 1, hittable = false,
        animate = { translate = MOVE, opacity = { duration = 260, easing = "out_quad", from = 0 },
            exit = { duration = 160, easing = "in_quad", opacity = 0 } },
        children = kids,
    }
end

-- One edge's icons, fading with that edge's lettering. `shown`, `delay`: as letters.lua's groups;
-- `visible` (a signal or nil) hides a group that only fades out.
local press = state("strip_press", -1)
local pop = state("pop", "")
local function group(edge, W, H, shown, delay, visible)
    local here = shown
    return rect {
        id = "strip-" .. edge, width = W, height = H, hittable = false, visible = visible,
        opacity = shown and 1 or 0,
        -- A new edge's group is a new node: `from` keeps it unseen until the ink has arrived.
        animate = { opacity = { duration = shown and 260 or 180, easing = shown and "out_quad" or "in_quad", delay = shown and delay or 0,
            from = shown and 0 or nil } },
        children = { list {
            items = M.layout[edge]:map(function(l) return l.list end), key = function(e) return e.k end,
            each = function(e)
                local hov = here and hover("strip-hit-" .. e.slot) or false
                local pr = here and press:map(function(p) return p == e.slot end) or false
                return face(edge, e, hov, pr)
            end,
        } },
    }
end

-- The "more" card (pop "more"): what the run left out, as the controls' list rows, apps first. A row
-- does what a left click on its icon would; a tray item with a menu opens it from the mark.
local MORE_W, MORE_ROWS, MORE_RH = 340, 10, 40
function M.more_card(o)
    local C = require("lib.controls")
    local K = require("cards.kit")
    local P = require("popups")
    local open = pop:map(function(p) return p == "more" end)
    local mark = o.lay:map(function(l)
        for _, e in ipairs(l.list) do if e.kind == "more" then return e end end
        return false
    end)
    local rows = o.lay:map(function(l)
        local r = {}
        for _, x in ipairs(l.rest or {}) do
            if #r < MORE_ROWS then
                local it = x.item
                local detail = x.kind == "mark" and "" or x.kind == "tray" and "tray"
                    or (#it.wins > 1 and (#it.wins .. " windows") or (#it.wins == 1 and "open" or ""))
                r[#r + 1] = { text = K.short(it.name or "?", 26), detail = detail, kind = x.kind, item = it }
            end
        end
        return r
    end)
    mark:on_change(function(m) if not m and pop:get() == "more" then pop:set("") end end)
    local card = computed({ mark, rows }, function(m, r)
        local x, y = o.W / 2, o.H / 2
        if m then x, y = m.x, m.y end
        return G.card(o.edge, math.floor(x + 0.5), math.floor(y + 0.5), MORE_W, 74 + math.max(1, #r) * MORE_RH + 16, o.W, o.H, 0.6)
    end)
    local blobs = P.bloom("more", card, open, o.fill, o.seen)
    local faces, hits, add = K.collector()
    hits[1] = rect { width = card:map(function(c) return c.w end), height = card:map(function(c) return c.h end),
        visible = open, on_click = function() end, on_wheel = function() end }
    faces[#faces + 1] = K.title(rows:map(function(r) return #r .. " more" end), 30, 40, 24, { width = MORE_W - 60 })
    add(C.rows { id = "strip-more", pal = K.pal, items = rows, selected = 0, max = MORE_ROWS, row_h = MORE_RH, size = 19,
        box = { x = 4, y = 68, w = MORE_W - 30, h = MORE_ROWS * MORE_RH }, visible = open,
        on_select = function(_, r)
            if r.kind == "app" then pop:set(""); return Dock.click(r.item) end
            -- A mark's row: the recording's opens the capture card, as its mark does; the others
            -- only say what is on.
            if r.kind == "mark" then return pop:set(r.item.mark == "capture" and "capture" or "") end
            local m = mark:get()
            if r.item.menu or r.item.is_menu then
                if r.item.menu then return Tray.open_menu(r.item) end
            end
            pop:set("")
            Tray.click(r.item, "left", m and m.x or 0, m and m.y or 0)
        end })
    local pos = card:map(function(c) return { x = c.x, y = c.y } end)
    return { blobs = blobs, card = card,
        letters = P.letters("more", open, { rect { width = 0, height = 0, translate = pos, hittable = false, children = faces } }),
        hits = { rect { width = 0, height = 0, translate = pos, visible = open, children = hits } } }
end

-- o: { edge (at rest), on_screen (the edge on screen, or "none"), W, H, letters (fn(edge) -> shown,
-- delay_ms), from (the edge a move left, or nil), from_visible (signal), fill, seen }.
-- Returns { letters (lettering nodes), hits, sources (for tips.lua), menu (tray.lua's card) }.
function M.build(o)
    local W, H, edge = o.W, o.H, o.edge
    local out = { letters = {}, hits = {}, sources = {} }
    if o.on_screen ~= "none" then
        local shown, delay = o.letters(o.on_screen)
        out.letters[#out.letters + 1] = group(o.on_screen, W, H, shown, delay)
    end
    if o.from and o.from ~= o.on_screen then
        out.letters[#out.letters + 1] = group(o.from, W, H, false, 0, o.from_visible)
    end

    -- The hit pool, at rest.
    local lay = M.layout[edge]
    local function at(j) local l = lay:get(); return l and l.list[j + 1] end
    local hovers = {}
    if o.on_screen ~= "none" then
        for j = 0, M.POOL - 1 do
            local h = hover("strip-hit-" .. j)
            local r = lay:map(function(l)
                local e = l.list[j + 1]
                return e and G.strip_hit(edge, e.c, e.p, W, H) or false
            end)
            out.hits[#out.hits + 1] = rect {
                width = r:map(function(v) return v and v.w or 1 end), height = r:map(function(v) return v and v.h or 1 end),
                translate = r:map(function(v) return v and { x = v.x, y = v.y } or { x = -10, y = -10 } end),
                visible = r:map(function(v) return v ~= false end), hover = h,
                on_press = function(_, button) if button == "left" or button == "middle" then press:set(j) end end,
                on_hover = function(inside) if not inside and press:get() == j then press:set(-1) end end,
                on_click = function(_, button)
                    press:set(-1)
                    local e = at(j)
                    if not e then return end
                    if e.kind == "more" then
                        if button == "left" or button == "right" then pop:set(pop:get() == "more" and "" or "more") end
                    elseif e.kind == "app" then
                        if button == "left" then Dock.click(e.item) elseif button == "middle" then Dock.middle(e.item) end
                    else
                        Tray.click(e.item, button, e.x, e.y)
                    end
                end,
                on_wheel = function(_, steps)
                    local e = at(j)
                    if e and e.kind == "tray" then Tray.wheel(e.item, steps) end
                end,
            }
            hovers[#hovers + 1] = h
        end
        -- One tooltip source for the whole run: the slot under the pointer, then that item's words
        -- (a source per slot made the tip read every slot's info on each change of the run).
        local slot = computed(hovers, function(...)
            local hs = { ... }
            for k = 1, #hs do if hs[k] then return k end end
            return 0
        end, 0)
        out.sources[#out.sources + 1] = { name = "strip", hover = slot:map(function(k) return k > 0 end),
            info = computed({ slot, lay }, function(k, l)
                local e = k > 0 and l.list[k] or nil
                if not e then return false end
                local t = e.kind == "app" and Dock.tip(e.item) or (e.kind == "tray" and Tray.tip(e.item))
                    or (#e.item.rest .. " more")
                return { text = t, x = e.x, y = e.y }
            end, false) }
    end

    -- The tray's menu card, from its item.
    -- A tray item left out hangs its menu from the "more" mark.
    out.menu = Tray.menu { edge = edge, W = W, H = H, fill = o.fill, seen = o.seen, at = function(id)
        local more
        for _, e in ipairs((lay:get() or {}).list or {}) do
            if e.kind == "tray" and e.item.id == id then return e.x, e.y end
            if e.kind == "more" then more = e end
        end
        if more then return more.x, more.y end
    end }
    out.more = M.more_card { edge = edge, W = W, H = H, fill = o.fill, seen = o.seen, lay = lay }

    -- For tests and scripts: `mantle call stroke`.
    action("stroke", function()
        local r = { edge = edge, menu = Tray.report(), missing = Dock.missing:get() }
        for _, e in ipairs({ "top", "left", "bottom" }) do
            local l = M.layout[e]:get()
            local items = {}
            for _, x in ipairs(l.list) do
                items[#items + 1] = string.format("%s:%s:%d,%d%s%s", x.kind, x.item.name or x.item.k, math.floor(x.x + 0.5),
                    math.floor(x.y + 0.5), x.kind == "app" and (":w" .. #x.item.wins) or "", (x.item.focused and ":f") or "")
            end
            local marks = {}
            for k, c in pairs(l.L.mark or {}) do marks[#marks + 1] = string.format("%s:%d", k, math.floor(c + 0.5)) end
            table.sort(marks)
            r[e] = { items = items, pitch = { l.L.pa, l.L.pt }, room = math.floor(l.L.room), len = math.floor(l.L.len),
                hidden = l.L.hidden, xr = l.L.xr, marks = marks, mlen = l.L.mlen }
        end
        return r
    end)
    return out
end

return M
