-- The tray (SCOPE.md, 2026-12-01: "one mark on the stroke opening a card of the items, their menus as
-- ink popups"): status-notifier items from `mantle.tray`, what a click or the wheel does to them, the
-- card listing them (pop "trays", from the drawer mark marks.lua draws) and the menu card (pop
-- "tray").
--
-- Entry: { k ("tray:" .. the item's id), id, name, tip, icon (theme name or path; the attention
-- artwork while the item needs attention), attention, menu (has a DBusMenu), is_menu }.
-- Passive items ask to be hidden and are left out. Ids are opaque and hold `.`, `/` and `:`, so they
-- name list keys only, never a hover, a control or a state.
--
-- Clicks: left activates (or opens the menu of an item that is only a menu), right opens its menu
-- as an ink card (or asks the app for its own when it exports none), middle is the secondary
-- action, the wheel scrolls it. Each goes through Act.run, with the item's centre on the stroke as
-- the screen point. `menu_will_show` only tells the app its menu is opening, so it can fill it, and
-- goes direct.
--
-- The list card (pop "trays") blooms from the drawer mark: a row per item, its one-ink icon, its name
-- and a › when it has a menu. A left click on a row does what a left click on its icon did; a right
-- click or the › opens its menu; the wheel on a row scrolls that item.
--
-- The menu card blooms from the drawer mark like the other cards (popups.lua's bloom, pop "tray"): a title
-- (the item's name, or the submenu's), the entries as the controls' list rows with a check, a dot or
-- a › at the right, greyed out when disabled. A submenu opens in the same card, which blooms again
-- at its new size; ‹, BackSpace or Left go back up. Separators are left out. At most ROWS entries.
local G = require("lib.geom")
local C = require("lib.controls")
local Act = require("lib.act")
local K = require("cards.kit")
local P = require("popups")
local M = {}

M.W, M.ROWS, M.RH, M.TOP = 340, 10, 40, 74 -- ROWS shown; a longer menu scrolls
local RANGE_H = 26 -- under the rows, "11–20 of 24", while the menu is longer than ROWS

-- The tooltip's title and text on one line.
local function one_line(s)
    if type(s) ~= "string" then return nil end
    local parts = {}
    for l in s:gmatch("[^\n]+") do
        l = l:gsub("^%s+", ""):gsub("%s+$", "")
        if l ~= "" and l ~= parts[#parts] then parts[#parts + 1] = l end
    end
    return #parts > 0 and table.concat(parts, "  ·  ") or nil
end

local function entry_of(it)
    local attention = it.status == "needs_attention"
    local icon = it.icon_name or it.icon_path
    if attention and (it.attention_icon_name or it.attention_icon_path) then
        icon = it.attention_icon_name or it.attention_icon_path
    end
    return { k = "tray:" .. it.id, id = it.id, name = it.name or "", tip = one_line(it.tooltip) or it.name or "",
        icon = icon, attention = attention, menu = it.menu ~= nil and #it.menu > 0, is_menu = it.item_is_menu == true }
end

M.items = mantle.tray:map(function(t)
    local out, keys = {}, {}
    for _, it in ipairs((t and t.items) or {}) do
        if it.status ~= "passive" and type(it.id) == "string" and not keys[it.id] then
            keys[it.id] = true
            out[#out + 1] = entry_of(it)
        end
    end
    return out
end, {})

local function raw(id)
    for _, it in ipairs((mantle.tray:get() or {}).items or {}) do if it.id == id then return it end end
end

local pop = state("pop", "")
-- The open menu: the item's id and the path of submenu ids into it.
local menu = state("tray_menu", { id = "", path = {} })

local function open_menu(e)
    menu:set({ id = e.id, path = {} })
    mantle.tray:menu_will_show(e.id, 0)
    pop:set("tray")
end
M.open_menu = open_menu

-- A click with `button` on entry e, its centre at (x, y) on the screen.
function M.click(e, button, x, y)
    if not e then return end
    x, y = math.floor(x + 0.5), math.floor(y + 0.5)
    local name = e.name ~= "" and e.name or "item"
    if button == "left" then
        if e.is_menu then
            if e.menu then return open_menu(e) end
            return Act.run("tray.menu " .. name, function() mantle.tray:context_menu(e.id, x, y) end)
        end
        return Act.run("tray.activate " .. name, function() mantle.tray:activate(e.id, x, y) end)
    elseif button == "right" then
        if e.menu then
            if pop:get() == "tray" and menu:get().id == e.id then return pop:set("") end
            return open_menu(e)
        end
        return Act.run("tray.menu " .. name, function() mantle.tray:context_menu(e.id, x, y) end)
    elseif button == "middle" then
        return Act.run("tray.secondary " .. name, function() mantle.tray:secondary_activate(e.id, x, y) end)
    end
end

-- The wheel on entry e: whole notches only, the fraction carried (a touchpad sends parts).
local carry = {}
function M.wheel(e, steps)
    if not e then return end
    local c = (carry[e.id] or 0) + steps
    local whole = c >= 0 and math.floor(c) or math.ceil(c)
    carry[e.id] = c - whole
    if whole == 0 then return end
    Act.run("tray.scroll " .. (e.name ~= "" and e.name or "item") .. " " .. whole,
        function() mantle.tray:scroll(e.id, math.tointeger(whole) --[[@as integer]], "vertical") end)
end

function M.tip(e) return e and e.tip or "" end

-- ---------------------------------------------------------------------------------------------
-- The menu card

-- "_Quit" -> "Quit"; "__" is a literal underscore.
local function label(s) return ((s or ""):gsub("__", "\0"):gsub("_", ""):gsub("%z", "_")) end

local function mark(m)
    if #(m.children or {}) > 0 then return "›" end
    if m.toggle_state == 1 then return m.toggle_type == "radio" and "•" or "✓" end
    return ""
end

-- The entries at the menu's current level, and its title.
local level = computed({ mantle.tray, menu }, function(t, mo)
    local it = nil
    for _, x in ipairs((t and t.items) or {}) do if x.id == mo.id then it = x end end
    if not it then return { gone = true, rows = {}, title = "", depth = 0 } end
    local entries, title, depth = it.menu or {}, it.name or "", 0
    for _, sub in ipairs(mo.path or {}) do
        local found = nil
        for _, m in ipairs(entries) do if m.id == sub then found = m end end
        if not found then break end
        entries, title, depth = found.children or {}, label(found.label), depth + 1
    end
    local rows = {}
    for _, m in ipairs(entries) do
        if m.menu_type ~= "separator" then
            rows[#rows + 1] = { text = K.short(label(m.label), 30), detail = mark(m), dim = not m.enabled,
                id = m.id, enabled = m.enabled, sub = #(m.children or {}) > 0 }
        end
    end
    return { rows = rows, title = K.short(title, 26), depth = depth }
end, { rows = {}, title = "", depth = 0 })

-- The open menu's item gone: close.
level:on_change(function(l) if l.gone and pop:get() == "tray" then pop:set("") end end)

local function up()
    local mo = menu:get()
    local path = {}
    for i = 1, #(mo.path or {}) - 1 do path[i] = mo.path[i] end
    menu:set({ id = mo.id, path = path })
end

local function select(_, row)
    if not row then return end
    local mo = menu:get()
    if row.sub then
        local path = {}
        for i, v in ipairs(mo.path or {}) do path[i] = v end
        path[#path + 1] = row.id
        menu:set({ id = mo.id, path = path })
        mantle.tray:menu_will_show(mo.id, row.id)
        return
    end
    if not row.enabled then return end
    local it = raw(mo.id)
    Act.run("tray.menu-item " .. ((it and it.name) or "item") .. ": " .. row.text,
        function() mantle.tray:activate_menu_item(mo.id, row.id) end)
    pop:set("")
end

-- The card, its blobs, faces and hits. ctx: { edge, W, H, fill, seen, at = fn(id) -> x, y or nil:
-- where the item sits on the stroke }.
function M.menu(ctx)
    local open = pop:map(function(p) return p == "tray" end)
    local card = computed({ menu, level, open }, function(mo, l)
        local x, y = ctx.at(mo.id)
        if not x then x, y = ctx.W / 2, ctx.H / 2 end
        local n = math.max(1, math.min(M.ROWS, #l.rows))
        local extra = #l.rows > M.ROWS and RANGE_H or 0
        return G.card(ctx.edge, math.floor(x + 0.5), math.floor(y + 0.5), M.W, M.TOP + n * M.RH + 16 + extra, ctx.W, ctx.H, 0.6)
    end)
    M.menu_card = card
    local blobs = P.bloom("tray", card, open, ctx.fill, ctx.seen)
    local w = M.W
    local faces, hits, add = K.collector()
    hits[1] = rect { width = card:map(function(c) return c.w end), height = card:map(function(c) return c.h end),
        visible = open, on_click = function() end, on_wheel = function() end }
    local deeper = computed({ open, level }, function(o, l) return o and l.depth > 0 end)
    -- The ‹ shows in a submenu only (a button's `visible` gates its hit area, not its face).
    local back, back_hits = C.button { id = "tray-back", pal = K.pal, text = "‹", size = 32, name = "Back",
        box = { x = 6, y = 16, w = 40, h = 44 }, visible = deeper, on_click = up }
    add(K.when(deeper, back), back_hits)
    faces[#faces + 1] = K.title(level:map(function(l) return l.title end), 30, 40, 24, { width = w - 60 })
    -- Moved right of the ‹ in a submenu.
    faces[#faces] = rect { width = 0, height = 0, translate = deeper:map(function(d) return { x = d and 22 or 0, y = 0 } end),
        children = { faces[#faces] } }
    -- The entries through a window of ROWS rows: the wheel, and Up or Down past either end, scroll
    -- it; a new level starts at its top.
    local win = C.window { id = "tray-menu", items = level:map(function(l) return l.rows end), rows = M.ROWS }
    menu:on_change(function() win.top:set(1) end)
    M.win = win
    add(C.rows { id = "tray-menu", pal = K.pal, items = win.items, window = win, selected = 0, move_selects = false,
        max = M.ROWS, row_h = M.RH, size = 19, box = { x = 4, y = M.TOP - 6, w = w - 30, h = M.ROWS * M.RH },
        visible = open, on_select = select })
    faces[#faces + 1] = K.text(win.range, w - 30, M.TOP - 6 + M.ROWS * M.RH + 14, 15,
        { italic = true, align = "end", width = 140, opacity = 0.55 })
    local pos = card:map(function(c) return { x = c.x, y = c.y } end)
    local letters = P.letters("tray", open, { rect { width = 0, height = 0, translate = pos, hittable = false, children = faces } })
    local hit = rect { width = 0, height = 0, translate = pos, visible = open, children = hits }
    return { blobs = blobs, letters = letters, hits = { hit }, card = card, open = open }
end

-- ---------------------------------------------------------------------------------------------
-- The list card

M.LIST_W, M.LIST_RH = 360, 44
-- ctx: { edge, W, H, fill, seen, anchor ({ x, y } while the stroke has no mark), mark (signal of the
-- drawer mark's { x, y } or false) }
function M.card(ctx)
    local Ic = require("lib.icons")
    local Pal = require("lib.palette")
    local open = pop:map(function(p) return p == "trays" end)
    local mark = ctx.mark
    local win = C.window { id = "tray-list", items = M.items:map(function(t)
        local r = {}
        for _, e in ipairs(t) do
            r[#r + 1] = { text = K.short(e.name ~= "" and e.name or e.tip, 26), detail = e.attention and "asks" or "", item = e,
                more = e.menu }
        end
        return r
    end), rows = M.ROWS }
    -- No items left: close.
    M.items:on_change(function(t) if #t == 0 and pop:get() == "trays" then pop:set("") end end)
    local n_rows = win.items:map(function(r) return math.max(1, #r) end)
    local hgt = computed({ n_rows, win.range }, function(n, rg) return M.TOP + n * M.LIST_RH + 16 + (rg ~= "" and RANGE_H or 0) end)
    local c = computed({ mark, hgt }, function(m, h)
        local ax, ay = ctx.anchor.x, ctx.anchor.y
        if m then ax, ay = m.x, m.y end
        return G.card(ctx.edge, math.floor(ax + 0.5), math.floor(ay + 0.5), M.LIST_W, h, ctx.W, ctx.H, 0.6)
    end)
    M.list_card = c
    local blobs = P.bloom("trays", c, open, ctx.fill, ctx.seen)
    local faces, hits, add = K.collector()
    local w = M.LIST_W
    faces[#faces + 1] = K.title("Tray", 30, 40, 24, { width = w - 60 })
    local function point() local m = mark:get(); if m then return m.x, m.y end; return ctx.anchor.x, ctx.anchor.y end
    local function menu_of(e)
        if e.menu then return open_menu(e) end
        local x, y = point()
        pop:set("")
        M.click(e, "right", x, y)
    end
    add(C.rows { id = "tray-list", pal = K.pal, items = win.items, window = win, selected = 0, move_selects = false,
        max = M.ROWS, row_h = M.LIST_RH, size = 19, box = { x = 4, y = M.TOP - 6, w = w - 30, h = M.ROWS * M.LIST_RH },
        visible = open, leading = function(_, item)
            -- The icon, as a keyed item, so a row showing another item builds its icon anew.
            local one = item:map(function(it)
                if not (it and it.item.icon) then return {} end
                return { { k = (it.item.attention and "!" or "") .. it.item.k .. "|" .. tostring(it.item.icon), e = it.item } }
            end)
            return { list { items = one, key = function(x) return x.k end, each = function(x)
                return rect { width = 22, height = 22, translate = { x = 4, y = M.LIST_RH / 2 - 11 }, hittable = false,
                    children = { Ic.ink(x.e.icon, 22, x.e.attention and "verm" or "pen") } }
            end } }
        end,
        trailing = function(_, item, _, rw, rh)
            local Lt = require("letters")
            local col = Pal.role(K.pal, "pen")
            return { rect { width = 30, height = rh, translate = { x = rw - 38, y = 0 }, hittable = false,
                opacity = item:map(function(it) return (it and it.more) and 0.8 or 0 end),
                children = { text { content = "›", font = Lt.SERIF, font_size = 26, foreground = col, width = 30,
                    text_align = "center", align_v = "center", translate = { x = 0, y = 26 * Lt.OPTICAL } } } } }
        end,
        on_select = function(_, r)
            local x, y = point()
            if r.item.is_menu then return menu_of(r.item) end
            pop:set("")
            M.click(r.item, "left", x, y)
        end,
        on_alt = function(_, r, button)
            local x, y = point()
            if button == "right" then return menu_of(r.item) end
            if button == "middle" then M.click(r.item, "middle", x, y) end
        end,
        on_wheel = function(_, steps, i)
            local r = (win.items:get() or {})[i]
            if r then M.wheel(r.item, steps) end
        end })
    -- The ›: its own hit area on each row that has a menu, over the row's.
    for i = 1, M.ROWS do
        local it = win.items:map(function(t) return t[i] or false end)
        hits[#hits + 1] = rect { width = 40, height = M.LIST_RH, translate = { x = 4 + w - 30 - 44, y = M.TOP - 6 + (i - 1) * M.LIST_RH },
            visible = computed({ open, it }, function(o, x) return o and x ~= false and x.more == true end),
            on_click = function() local x = it:get(); if x then menu_of(x.item) end end }
    end
    faces[#faces + 1] = K.text(win.range, w - 30, M.TOP - 6 + M.ROWS * M.LIST_RH + 14, 15,
        { italic = true, align = "end", width = 140, opacity = 0.55 })
    M.list_win = win
    return { blobs = blobs, card = c, open = open, letters = K.letters_at("trays", c, open, faces),
        hits = { K.hits_at(c, open, w, 1, hits) } }
end

-- Keys while the menu is open: BackSpace or Left go up a level; with no row focused (Tab focuses
-- one, whose own Up and Down then move the focus and scroll), Up and Down scroll a row, Page Up and
-- Page Down a page.
function M.key(k)
    if (k.name == "BackSpace" or k.name == "Left") and #(menu:get().path or {}) > 0 then
        up()
        return true
    end
    local by = ({ Down = 1, Up = -1, Page_Down = M.ROWS, Page_Up = -M.ROWS })[k.name]
    if by and M.win then M.win.scroll(by); return true end
    return false
end

-- For `mantle call stroke`.
function M.report()
    local l = level:get()
    local c = M.menu_card and M.menu_card:get()
    local lc = M.list_card and M.list_card:get()
    local names = {}
    for _, e in ipairs(M.items:get() or {}) do names[#names + 1] = (e.attention and "!" or "") .. (e.name ~= "" and e.name or e.id) end
    return { items = names, list = pop:get() == "trays", list_card = lc and { x = lc.x, y = lc.y, w = lc.w, h = lc.h } or false,
        menu = { open = pop:get() == "tray", item = menu:get().id, depth = l.depth, rows = #l.rows, title = l.title,
            card = c and { x = c.x, y = c.y, w = c.w, h = c.h } or false } }
end

return M
