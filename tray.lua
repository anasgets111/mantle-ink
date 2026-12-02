-- The tray (SCOPE.md, 2026-12-01: "one mark on the stroke opening a card of the items, their menus as
-- ink popups"): status-notifier items from `mantle.tray`, what a click or the wheel does to them, the
-- card listing them (pop "trays", from the drawer mark marks.lua draws) and the menu card (pop
-- "tray").
--
-- Entry: { k ("tray:" .. the item's id), id, name (resolved through dock.lua's desktop-entry lookup
-- after stripping a status-icon suffix, falling back to the cleaned title then id), tip (tooltip
-- text that adds to the label), icon (attention artwork when needed and sent, else base artwork,
-- else desktop entry's icon; nil draws a pen-ring initial), attention, menu (has a DBusMenu),
-- is_menu }.
-- Passive items ask to be hidden and are left out. Ids are opaque and hold `.`, `/` and `:`, so they
-- name list keys only, never a hover, a control or a state.
--
-- Clicks: left activates (or opens the menu of an item that is only a menu), right opens its menu
-- as an ink card (or asks the app for its own when it exports none), middle is the secondary
-- action, the wheel scrolls it. Each goes through Act.run, with the drawer mark's centre (the card's
-- anchor without one) as the screen point. `menu_will_show` only tells the app its menu is opening, so it can fill it, and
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
local Dock = require("dock")
local M = {}

M.W, M.ROWS, M.RH, M.TOP = 340, 10, 40, 74 -- ROWS shown; a longer menu scrolls
local RANGE_H = 26 -- under the rows, "11–20 of 24", while the menu is longer than ROWS

local apps_sig = mantle.applications:map(function(a) return a end, false)

local function non_empty(s) return (type(s) == "string" and s ~= "") and s or nil end

-- SNI `Title` is often a widget id (`vesktop_status_icon_1`) or WM class (`TelegramDesktop`).
-- Strip the status-icon suffix and ask `dock.lua`'s shared lookup for the installed desktop entry;
-- unresolvable items fall back to the cleaned title, then `it.id`.
local function resolve(it, apps)
    local raw_name = type(it.name) == "string" and it.name or ""
    local base = (raw_name:gsub("[_%-]?status[_%-]?icon[_%-]?%d*$", ""))
    local entry = Dock.entry(apps, base) or Dock.entry(apps, raw_name)
    local name = (entry and entry.name) or (base ~= "" and base) or it.id or ""
    return name, entry
end

-- The tooltip's title and text on one line, dropping parts that repeat the item's label.
local function tip_of(s, name, raw_name)
    if type(s) ~= "string" or s == "" then return "" end
    local nl = name ~= "" and name:lower() or nil
    local rl = (type(raw_name) == "string" and raw_name ~= "") and raw_name:lower() or nil
    local parts = {}
    for l in s:gmatch("[^\n]+") do
        l = l:gsub("^%s+", ""):gsub("%s+$", "")
        local ll = l:lower()
        local repeats = (nl and ll:find(nl, 1, true) ~= nil) or (rl and ll:find(rl, 1, true) ~= nil)
        if l ~= "" and not repeats and l ~= parts[#parts] then parts[#parts + 1] = l end
    end
    return table.concat(parts, "  ·  ")
end

-- Attention artwork when `needs_attention` and sent; else the base pair (Telegram rewrites
-- `icon_name` instead of setting attention artwork); else the desktop entry's icon.
local function entry_of(it, apps)
    local name, entry = resolve(it, apps)
    local attention = it.status == "needs_attention"
    local direct = (attention and (non_empty(it.attention_icon_name) or non_empty(it.attention_icon_path)))
        or non_empty(it.icon_name) or non_empty(it.icon_path)
    local icon = direct or (entry and non_empty(entry.icon))
    return { k = "tray:" .. it.id, id = it.id, name = name, tip = tip_of(it.tooltip, name, it.name),
        icon = icon, attention = attention, menu = it.menu ~= nil and #it.menu > 0, is_menu = it.item_is_menu == true }
end

M.items = computed({ mantle.tray, apps_sig }, function(t, apps)
    local out, keys = {}, {}
    for _, it in ipairs((t and t.items) or {}) do
        if it.status ~= "passive" and type(it.id) == "string" and not keys[it.id] then
            keys[it.id] = true
            out[#out + 1] = entry_of(it, apps)
        end
    end
    return out
end, {})

local function raw(id)
    for _, it in ipairs((mantle.tray:get() or {}).items or {}) do if it.id == id then return it end end
end

local pop = state("modal", "")
-- The open menu: the item's id and the path of submenu ids into it.
local menu = state("tray_menu", { id = "", path = {} })

local function open_menu(e)
    menu:set({ id = e.id, path = {} })
    mantle.tray:menu_will_show(e.id, 0)
    pop:set("tray")
end

-- What a click with `button` asks of entry e's app, the point (x, y) on the screen: left activates,
-- right asks for the app's own menu, middle is the secondary action. The list card opens an ink menu
-- itself (`menu_of`) before it gets here.
local function click(e, button, x, y)
    if not e then return end
    x, y = math.floor(x + 0.5), math.floor(y + 0.5)
    local name = e.name ~= "" and e.name or "item"
    if button == "left" then
        return Act.run("tray.activate " .. name, function() mantle.tray:activate(e.id, x, y) end)
    elseif button == "right" then
        return Act.run("tray.menu " .. name, function() mantle.tray:context_menu(e.id, x, y) end)
    elseif button == "middle" then
        return Act.run("tray.secondary " .. name, function() mantle.tray:secondary_activate(e.id, x, y) end)
    end
end

-- The wheel on entry e: whole notches only, the fraction carried (a touchpad sends parts).
local carry = {}
local function wheel(e, steps)
    if not e then return end
    local c = (carry[e.id] or 0) + steps
    local whole = c >= 0 and math.floor(c) or math.ceil(c)
    carry[e.id] = c - whole
    if whole == 0 then return end
    Act.run("tray.scroll " .. (e.name ~= "" and e.name or "item") .. " " .. whole,
        function() mantle.tray:scroll(e.id, math.tointeger(whole) --[[@as integer]], "vertical") end)
end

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
local level = computed({ mantle.tray, apps_sig, menu }, function(t, apps, mo)
    local it = nil
    for _, x in ipairs((t and t.items) or {}) do if x.id == mo.id then it = x end end
    if not it then return { gone = true, rows = {}, title = "", depth = 0 } end
    local entries, title, depth = it.menu or {}, (resolve(it, apps)), 0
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
    local name = it and (resolve(it)) or ""
    Act.run("tray.menu-item " .. (name ~= "" and name or "item") .. ": " .. row.text,
        function() mantle.tray:activate_menu_item(mo.id, row.id) end)
    pop:set("")
end

-- The card, its blobs, faces and hits. ctx: { edge, W, H, fill, seen, at = fn() -> x, y or nil:
-- the drawer mark's centre }.
function M.menu(ctx)
    local open = pop:map(function(p) return p == "tray" end)
    local card = computed({ menu, level, open }, function(_, l)
        local x, y = ctx.at()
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
            r[#r + 1] = { text = K.short(e.name ~= "" and e.name or e.tip, 26),
                detail = e.attention and "asks" or e.tip, item = e, more = e.menu }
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
        click(e, "right", x, y)
    end
    add(C.rows { id = "tray-list", pal = K.pal, items = win.items, window = win, selected = 0, move_selects = false,
        max = M.ROWS, row_h = M.LIST_RH, size = 19, detail_max = 110,
        box = { x = 4, y = M.TOP - 6, w = w - 30, h = M.ROWS * M.LIST_RH },
        visible = open, leading = function(_, item)
            -- The icon (or pen-ring initial when none), as a keyed item, so a row showing another
            -- item or another icon builds its node anew.
            local one = item:map(function(it)
                if not it then return {} end
                local e = it.item
                return { { k = (e.attention and "!" or "") .. e.k .. "|" .. tostring(e.icon or ("#" .. e.name)), e = e } }
            end)
            return { list { items = one, key = function(x) return x.k end, each = function(x)
                local role = x.e.attention and "verm" or "pen"
                local glyph = x.e.icon and Ic.ink(x.e.icon, 22, role) or Ic.initial(x.e.name, 22, role, K.pal)
                return rect { width = 22, height = 22, translate = { x = 4, y = M.LIST_RH / 2 - 11 }, hittable = false,
                    children = { glyph } }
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
            click(r.item, "left", x, y)
        end,
        on_alt = function(_, r, button)
            local x, y = point()
            if button == "right" then return menu_of(r.item) end
            if button == "middle" then click(r.item, "middle", x, y) end
        end,
        on_wheel = function(_, steps, i)
            local r = (win.items:get() or {})[i]
            if r then wheel(r.item, steps) end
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
