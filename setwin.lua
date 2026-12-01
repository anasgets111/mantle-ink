-- The settings window: a Mantle `window` that edits the owner's settings and saves them to their
-- settings.lua (userdir.lua: ~/.config/ink, or a bed's test directory), beside saving the file by
-- hand. Sections: Look (the edge, dark mode, the ink, the screen, the wallpaper), Workspaces (the
-- gap), Apps (pinned), Weather, Session (the three gates and the idle timeouts). Dark mode is the
-- system's colour scheme (scheme.lua), not a key in settings.lua.
--
-- Saving (shell/NOTES.md, "Settings window"): every change goes into `setwin_pending` (named state,
-- so a reload keeps it) and shows at once; a moment later the file is read fresh, only the changed
-- keys are rewritten in place (lib/luaedit.lua, which keeps every other line and comment), the
-- result is loaded and run against the old one to prove nothing else moved, and it is written
-- atomically. The shell reloads on that save as on a hand save. A file the window can't edit
-- safely (a syntax error, a key set inside an `if`) is left alone and the footer says why.
--
-- Opening: `mantle -c shell call settings` (toggles; `call settings '"apps"'` opens a section), the
-- gear by quick settings' title, or `mantle set settings_open true`.
local C = require("lib.controls")
local Pen = require("lib.pen")
local Pal = require("lib.palette")
local E = require("lib.luaedit")
local Act = require("lib.act")
local UD = require("userdir")
local Scheme = require("scheme")
local M = {}

M.W, M.H = 880, 876
local pal = Pal.mid
local NAV_W, X0 = 196, 236
local PW = M.W - X0 - 36 -- the pane's width

M.SECTIONS = {
    { key = "look", text = "Look" },
    { key = "workspaces", text = "Workspaces" },
    { key = "apps", text = "Apps" },
    { key = "weather", text = "Weather" },
    { key = "session", text = "Session" },
}

-- Named state, module level, so quick settings can open the window before shell.lua builds it.
local open = state("settings_open", false)
local page = state("setwin_page", 1)
M.open_state = open
function M.open(section)
    if section then
        for i, s in ipairs(M.SECTIONS) do if s.key == section then page:set(i) end end
    end
    open:set(true)
end

local pending = state("setwin_pending", {}) -- key -> { v = value } or { unset = true }, saved = bool, at
local status = state("setwin_status", { text = "", warn = false })
local guard = state("setwin_guard", { ok = nil, why = "checking where settings go…" })

local function copy(t)
    local n = {}
    for k, v in pairs(t or {}) do n[k] = v end
    return n
end

local function home(p)
    local h = os.getenv("HOME") or ""
    if h ~= "" and type(p) == "string" and p:sub(1, #h + 1) == h .. "/" then return "~" .. p:sub(#h + 1) end
    return p
end

-- ---------------------------------------------------------------------------------------------
-- Checks: what each known key may hold. Returns the value to save (E.NIL to unset), or nil, why.
local CHECK = {
    edge = function(v) if v == "top" or v == "left" or v == "bottom" then return v end; return nil, "edge: top, left or bottom" end,
    ink = function(v)
        if type(v) == "string" and v:match("^#%x%x%x%x%x%x$") then return v:lower() end
        return nil, "ink: a colour as #rrggbb"
    end,
    gaps = function(v)
        v = math.tointeger(v)
        if v and v >= 0 and v <= 64 then return v end
        return nil, "gaps: whole pixels from 0 to 64"
    end,
    screen = function(v) if v == E.NIL or (type(v) == "string" and v ~= "") then return v end; return nil, "screen: an output's name" end,
    wallpaper = function(v)
        if v == E.NIL then return v end
        if type(v) == "string" and (v:sub(1, 1) == "/" or v:sub(1, 2) == "~/") then return v end
        return nil, "wallpaper: a path from / or ~/"
    end,
    pinned = function(v)
        if type(v) ~= "table" then return nil, "pinned: a list of app ids" end
        local out, seen = {}, {}
        for _, id in ipairs(v) do
            if type(id) == "string" and id ~= "" and not seen[id] then seen[id] = true; out[#out + 1] = id end
        end
        return out
    end,
    weather = function(v)
        if v == E.NIL then return v end
        if type(v) ~= "table" then return nil, "weather: a city, a latitude and a longitude" end
        local lat, lon = tonumber(v.lat), tonumber(v.lon)
        if not lat or lat < -90 or lat > 90 then return nil, "weather: the latitude runs from -90 to 90" end
        if not lon or lon < -180 or lon > 180 then return nil, "weather: the longitude runs from -180 to 180" end
        local city = type(v.city) == "string" and v.city:gsub("^%s+", ""):gsub("%s+$", "") or ""
        return { city = city, lat = lat, lon = lon }
    end,
}
for _, g in ipairs({ "lock_screen", "polkit", "idle" }) do
    CHECK[g] = function(v) if type(v) == "boolean" then return v end; return nil, g .. ": on or off" end
end
for _, g in ipairs({ "idle_dim", "idle_lock", "idle_suspend" }) do
    CHECK[g] = function(v)
        v = math.tointeger(v)
        if v and v >= 0 and v <= 4294967 then return v end
        return nil, g .. ": whole seconds, 0 for off"
    end
end
M.CHECK = CHECK

-- ---------------------------------------------------------------------------------------------
-- Saving.
local flush -- forward
local flush_at = 0

-- Queue a change; `delay` ms of quiet before the file is written (a slider's drag writes once).
function M.set(key, value, delay)
    local ok, why = CHECK[key](value)
    if ok == nil then status:set({ text = "Not saved: " .. why, warn = true }); return end
    local p = copy(pending:get())
    p[key] = (ok == E.NIL) and { unset = true, at = os.time() } or { v = ok, at = os.time() }
    pending:set(p)
    flush_at = flush_at + 1
    local mine = flush_at
    timer(delay or 250, function() if mine == flush_at then flush() end end)
end

local function drop(keys)
    local p = copy(pending:get())
    for k in pairs(keys) do p[k] = nil end
    pending:set(p)
end

local function missing(err) return tostring(err):find("No such file", 1, true) or tostring(err):find("os error 2", 1, true) end

flush = function()
    local p = pending:get() or {}
    local changes, any = {}, false
    for k, e in pairs(p) do
        if not e.saved then
            changes[k] = e.unset and E.NIL or e.v
            any = true
        end
    end
    if not any then return end
    local g = guard:get() or {}
    if g.ok == nil then timer(300, flush); return end
    if not g.ok then
        status:set({ text = "Not saved: " .. tostring(g.why), warn = true })
        drop(changes)
        return
    end
    status:set({ text = "Saving…", warn = false })
    file.read(UD.file, function(text, rerr)
        if text == nil and not missing(rerr) then
            status:set({ text = "Not saved: can't read " .. home(UD.file) .. ": " .. tostring(rerr), warn = true })
            drop(changes)
            return
        end
        local new, eerr = E.edit(text, changes)
        if not new then
            status:set({ text = "Not saved: " .. tostring(eerr), warn = true })
            drop(changes)
            return
        end
        local names = {}
        for k in pairs(changes) do names[#names + 1] = k end
        table.sort(names)
        log.info("settings: saving " .. table.concat(names, ", ") .. " to " .. UD.file)
        file.write(UD.file, new, nil, function(changed, werr)
            if changed == nil then
                status:set({ text = "Not saved: " .. tostring(werr), warn = true })
                drop(changes)
                return
            end
            -- Written (or already so): the reload that follows shows the file's values; the entries
            -- stay marked until that evaluation drops them, so nothing flickers back meanwhile.
            local q = copy(pending:get())
            for k in pairs(changes) do
                if q[k] then q[k] = { v = q[k].v, unset = q[k].unset, at = q[k].at, saved = true } end
            end
            if changed == false then for k in pairs(changes) do q[k] = nil end end
            pending:set(q)
            status:set({ text = "Saved " .. os.date("%H:%M:%S") .. " to " .. home(UD.file), warn = false })
        end)
    end)
end

-- Bytes as "820 kB" or "3.4 MB".
local function size_of(n)
    n = tonumber(n) or 0
    if n < 1e6 then return string.format("%d kB", math.max(1, math.floor(n / 1e3 + 0.5))) end
    return string.format("%.1f MB", n / 1e6)
end

-- ---------------------------------------------------------------------------------------------
-- Drawing helpers.
local function label(content, x, y, size, o) return Pen.label(pal, content, x, y, size, o) end
local function head(content, x, y) return label(content, x, y, 16, { italic = true, opacity = 0.62, width = 300, spacing = 0.3 }) end
-- A paragraph from its top-left, wrapping at w.
local function para(content, x, y, w, size, o)
    o = o or {}
    return rect { width = w, height = o.h or 60, translate = { x = x, y = y }, hittable = false, opacity = o.opacity or 1,
        children = { text { content = content, width = w, wrap = "word", font = Pen.SERIF, italic = o.italic or false, font_size = size,
            line_height = 1.3, foreground = Pen.role(pal, o.role or "pen") } } }
end
local function rule(x0, x1, y)
    return Pen.stroke(pal, x1 + 4, y + 4, Pen.rule(x0, x1, y), { stroke_width = 1.2, opacity = 0.22, taper_start = 24, taper_end = 40 })
end

-- Every field built this evaluation: { target, value signal }. A window that closes drops its
-- fields' drafts (seen in bed set2: reopened, they were empty), so opening pushes the values back.
local FIELDS = {}

-- A plain field on a faint pen rule: { id, value (string signal to seed it), placeholder, w, on_submit(text), on_change }.
local function field(o)
    local h = 34
    local ft = focus_target(o.id)
    FIELDS[#FIELDS + 1] = { ft = ft, value = o.value }
    local tf = textfield {
        id = o.id, focus_target = ft, width = o.w, height = h, font = Pen.SERIF, font_size = o.size or 19,
        foreground = Pen.role(pal, "pen"), placeholder = o.placeholder or "", placeholder_color = Pen.role(pal, "pen", 0.4),
        caret = pal:map(function(p) return { color = p.pen, width = 2 } end),
        selection = pal:map(function(p) return { background = p.pen .. "40" } end),
        initial_text = o.value, accessible_name = o.name or o.placeholder, escape = "blur",
        visible = o.visible,
        on_change = function(t) if o.on_change then o.on_change(t) end end,
        on_submit = function(t)
            if o.on_submit then o.on_submit(t) end
            -- A submit clears the field; put the text back.
            ft:set_text(t)
        end,
    }
    local face = rect { width = o.w, height = h + 10, translate = { x = o.x, y = o.y }, hittable = false, children = {
        Pen.stroke(pal, o.w, h + 10, Pen.rule(0, o.w, h + 4), { stroke_width = 1.2, opacity = 0.3, taper_start = 30, taper_end = 50 }),
    } }
    local holder = rect { width = o.w, height = h, translate = { x = o.x, y = o.y }, children = { tf } }
    return face, holder, ft
end

-- The value now: the pending change if any, else the settings as loaded. Unset reads as `d` (the
-- shell's own default), else false.
local function shown(S, key, d)
    return pending:map(function(p)
        local e = p[key]
        local v
        if e then v = (not e.unset) and e.v or nil else v = S[key] end
        if v == nil then return d == nil and false or d end
        return v
    end)
end

-- ---------------------------------------------------------------------------------------------
-- The edge's pictures: a small screen with the ink where that edge puts it.
local function edge_picture(edge)
    return function(colour, w, h)
        local x0, y0, x1, y1 = 6, 6, w - 6, h - 6
        local frame = path { width = w, height = h, stroke = colour, stroke_width = 1.4, opacity = 0.45, stroke_join = "round",
            commands = { { op = "M", points = { x0 + 6, y0 } }, { op = "L", points = { x1 - 6, y0 } },
                { op = "Q", points = { x1, y0, x1, y0 + 6 } }, { op = "L", points = { x1, y1 - 6 } },
                { op = "Q", points = { x1, y1, x1 - 6, y1 } }, { op = "L", points = { x0 + 6, y1 } },
                { op = "Q", points = { x0, y1, x0, y1 - 6 } }, { op = "L", points = { x0, y0 + 6 } },
                { op = "Q", points = { x0, y0, x0 + 6, y0 } } } }
        local kids = { frame }
        local function bar(cmds, sw) kids[#kids + 1] = path { width = w, height = h, commands = cmds, stroke = colour, stroke_width = sw, stroke_cap = "round" } end
        local function dot(cx, cy, r) kids[#kids + 1] = rect { width = 2 * r, height = 2 * r, radius = r, translate = { x = cx - r, y = cy - r }, background = colour } end
        local function win(x, y, ww, hh) kids[#kids + 1] = rect { width = ww, height = hh, radius = 3, translate = { x = x, y = y }, background = colour, opacity = 0.18 } end
        if edge == "top" then
            bar({ { op = "M", points = { x0 + 8, y0 + 8 } }, { op = "L", points = { x1 - 8, y0 + 8 } } }, 5)
            dot(x0 + 30, y0 + 9, 5); dot(x1 - 34, y0 + 9, 4)
            win(x0 + 8, y0 + 20, (x1 - x0) / 2 - 12, y1 - y0 - 28); win((x0 + x1) / 2 + 4, y0 + 20, (x1 - x0) / 2 - 12, y1 - y0 - 28)
        elseif edge == "left" then
            bar({ { op = "M", points = { x0 + 8, y0 + 8 } }, { op = "L", points = { x0 + 8, y1 - 8 } } }, 5)
            dot(x0 + 9, y0 + 24, 5); dot(x0 + 9, y1 - 22, 4)
            win(x0 + 20, y0 + 8, (x1 - x0 - 20) / 2 - 10, y1 - y0 - 16); win(x0 + 20 + (x1 - x0 - 20) / 2 - 2, y0 + 8, (x1 - x0 - 20) / 2 - 10, y1 - y0 - 16)
        else
            bar({ { op = "M", points = { x0 + 34, y1 - 8 } }, { op = "L", points = { x1 - 34, y1 - 8 } } }, 6)
            dot((x0 + x1) / 2 - 18, y1 - 9, 5); dot((x0 + x1) / 2 + 2, y1 - 9, 5); dot((x0 + x1) / 2 + 22, y1 - 9, 5)
            win(x0 + 8, y0 + 8, (x1 - x0) / 2 - 12, y1 - y0 - 30); win((x0 + x1) / 2 + 4, y0 + 8, (x1 - x0) / 2 - 12, y1 - y0 - 30)
        end
        return kids
    end
end

-- The gear, drawn with the pen: a ring and eight short teeth (fills and untapered strokes only).
function M.gear(colour, w, h)
    local cx, cy = w / 2, h / 2
    local kids = { path { width = w, height = h, stroke = colour, stroke_width = 2.2,
        commands = { { op = "A", points = { cx, cy, 6.2, -80, 360 } } } } }
    local cmds = {}
    for i = 0, 7 do
        local a = math.rad(i * 45 + 8)
        cmds[#cmds + 1] = { op = "M", points = { cx + 8.6 * math.cos(a), cy + 8.6 * math.sin(a) } }
        cmds[#cmds + 1] = { op = "L", points = { cx + 12.2 * math.cos(a), cy + 12.2 * math.sin(a) } }
    end
    kids[#kids + 1] = path { width = w, height = h, commands = cmds, stroke = colour, stroke_width = 3.2, stroke_cap = "round" }
    kids[#kids + 1] = rect { width = 4, height = 4, radius = 2, translate = { x = cx - 2, y = cy - 2 }, background = colour }
    return kids
end

-- A choice marker: a small paper drop under the selected one of a set.
local function drop_at(xsig, y)
    return rect { width = 9, height = 9, radius = 4.5, background = Pen.role(pal, "pen"), hittable = false,
        translate = xsig:map(function(x) return { x = (x or -100) - 4.5, y = y } end),
        opacity = xsig:map(function(x) return x and 1 or 0 end),
        animate = { translate = Pen.ease(300, "in_out_cubic"), opacity = Pen.ease(120) } }
end

-- ---------------------------------------------------------------------------------------------
-- ctx = { S (the settings as the shell applied them), pop (the stage's popup state) }
function M.build(ctx)
    local S = ctx.S
    FIELDS = {}
    local faces, hits = {}, {}
    local function add(f, hs)
        if f then faces[#faces + 1] = f end
        for _, h in ipairs(hs or {}) do hits[#hits + 1] = h end
    end
    local function on(i) return computed({ open, page }, function(o, p) return o and p == i end) end
    -- A page's faces in one node, shown only on that page.
    local pages = {}
    local function pf(i) pages[i] = pages[i] or {}; return pages[i] end
    local function padd(i, f, hs)
        local list = pf(i)
        if f then list[#list + 1] = f end
        for _, h in ipairs(hs or {}) do hits[#hits + 1] = h end
    end

    -- A face shown only while `cond` holds (its hits take `visible = cond` themselves).
    local function cpadd(i, cond, f, hs)
        padd(i, rect { width = 1, height = 1, hittable = false, opacity = cond:map(function(c) return c and 1 or 0 end),
            animate = { opacity = Pen.ease(120) }, children = { f } }, hs)
    end

    -- The guard: where saves go, checked on every evaluation (userdir.lua).
    UD.check(Act.dry, function(ok, why) guard:set({ ok = ok, why = why }) end)
    -- Entries the file now holds (or that a save marked written) are dropped: the settings show them.
    do
        local p, q, changed = pending:get() or {}, {}, false
        for k, e in pairs(p) do
            local v = (not e.unset) and e.v or nil
            if e.saved or E.same(v, S[k]) or (os.time() - (e.at or 0)) > 20 then changed = true else q[k] = e end
        end
        if changed then timer(1, function() pending:set(q) end) end
        -- Changes queued before a reload that dropped their timer go out now.
        for _, e in pairs(q) do if not e.saved then timer(300, function() flush() end); break end end
    end

    -- The frame: title, where the file is, the sections, the footer.
    add(label("Settings", 36, 50, 32, { italic = true, width = 300 }))
    add(label(home(UD.file), M.W - 36, 52, 15, { italic = true, align = "end", width = 520, opacity = 0.55 }))
    add(rule(36, M.W - 36, 86))
    local nav_items = {}
    for _, s in ipairs(M.SECTIONS) do nav_items[#nav_items + 1] = { text = s.text } end
    add(C.rows { id = "sw-nav", pal = pal, items = nav_items, selected = page, max = #M.SECTIONS, row_h = 50, size = 22,
        box = { x = 14, y = 104, w = NAV_W, h = #M.SECTIONS * 50 }, visible = open, rules = false,
        on_select = function(i) page:set(i) end })
    add(rule(36, M.W - 36, M.H - 62))
    add(label(status:map(function(s) return s.text or "" end), 36, M.H - 34, 16, { italic = true, width = M.W - 72,
        role = status:map(function(s) return s.warn and "verm" or "pen" end),
        opacity = status:map(function(s) return s.warn and 1 or 0.7 end) }))
    -- The guard's verdict when saving is off: say so where the status goes, before any change.
    add(label(guard:map(function(g)
        if g.ok == false then return "Read-only: " .. tostring(g.why) end
        return ""
    end), 36, M.H - 34, 16, { italic = true, width = M.W - 72, role = "verm",
        opacity = computed({ guard, status }, function(g, s) return (g.ok == false and (s.text or "") == "") and 1 or 0 end) }))

    -- =========================================================================================
    -- 1. Look
    local P1 = on(1)
    local edge = shown(S, "edge")
    padd(1, head("Edge", X0, 112))
    local EW, EH, EGAP = 150, 92, 30
    local EDGES = { "top", "left", "bottom" }
    local edge_x = {}
    for i, e in ipairs(EDGES) do
        local x = X0 + (i - 1) * (EW + EGAP)
        edge_x[e] = x + EW / 2
        local sel = edge:map(function(v) return v == e end)
        local f, h = C.glyph { id = "sw-edge-" .. e, pal = pal, name = "Edge: " .. e, draw = edge_picture(e),
            box = { x = x, y = 126, w = EW, h = EH }, visible = P1, on_click = function() M.set("edge", e) end }
        padd(1, rect { width = 1, height = 1, hittable = false, opacity = sel:map(function(s) return s and 1 or 0.5 end),
            animate = { opacity = Pen.ease(160) }, children = { f } }, h)
        padd(1, label(e:sub(1, 1):upper() .. e:sub(2), x + EW / 2, 236, 18, { align = "center", width = EW,
            opacity = sel:map(function(s) return s and 1 or 0.6 end) }))
    end
    padd(1, drop_at(edge:map(function(v) return edge_x[v] end), 252))

    -- Dark mode: the system's colour scheme (scheme.lua), not a setting in the file. The paper
    -- follows the system, and so do the apps that follow the portal.
    padd(1, head("Dark mode", X0, 290))
    local MBW = 140
    local MODES = { { dark = true, text = "Dark" }, { dark = false, text = "Light" } }
    for i, m in ipairs(MODES) do
        padd(1, C.button { id = "sw-mode-" .. m.text:lower(), pal = pal, text = m.text, name = "Dark mode: " .. m.text, size = 19,
            box = { x = X0 + (i - 1) * (MBW + 8), y = 302, w = MBW, h = 44 }, visible = P1,
            on_click = function() Scheme.set_dark(m.dark) end })
    end
    padd(1, drop_at(Scheme.dark:map(function(d) return X0 + (d and 0 or (MBW + 8)) + MBW / 2 end), 350))
    padd(1, label("The system's, so apps follow it too", X0 + 2 * (MBW + 8) + 14, 324, 15, { italic = true, opacity = 0.5,
        width = PW - 2 * (MBW + 8) - 14 }))

    -- The ink: the presets and a field for any #rrggbb. By day only: night's ink is the night palette's.
    local ink = shown(S, "ink")
    padd(1, head("Ink, by day", X0, 386))
    local ink_x = {}
    for i, k in ipairs(Pal.INKS) do
        local x = X0 + (i - 1) * 50
        ink_x[k.hex] = x + 20
        local f, h = C.glyph { id = "sw-ink-" .. i, pal = pal, name = "Ink: " .. k.name, box = { x = x, y = 400, w = 40, h = 40 },
            visible = P1, on_click = function() M.set("ink", k.hex) end,
            draw = function(colour, w, hh)
                return {
                    rect { width = 26, height = 26, radius = 13, translate = { x = w / 2 - 13, y = hh / 2 - 13 }, background = k.hex },
                    path { width = w, height = hh, stroke = colour, stroke_width = 1.6, opacity = 0.8,
                        commands = { { op = "A", points = { w / 2, hh / 2, 14.2, -95, 360 } } } },
                }
            end }
        padd(1, f, h)
    end
    padd(1, drop_at(ink:map(function(v) return ink_x[v] end), 448))
    local inkf, inkh = field { id = "sw-ink-hex", x = X0 + 330, y = 402, w = 120, value = ink:map(function(v) return v or "" end),
        placeholder = "#rrggbb", name = "Ink colour", visible = P1,
        on_submit = function(t) M.set("ink", (t:match("^%s*(.-)%s*$"))) end }
    padd(1, inkf, { inkh })
    -- A swatch click (or a reload) changes the ink: the field follows.
    ink:on_change(function(v) focus_target("sw-ink-hex"):set_text(type(v) == "string" and v or "") end)
    padd(1, rect { width = 40, height = 40, translate = { x = X0 + 467, y = 399 }, hittable = false, children = {
        rect { width = 26, height = 26, radius = 13, translate = { x = 7, y = 7 }, background = ink:map(function(v) return v or Pal.DAY.fill end) },
        Pen.stroke(pal, 40, 40, { { op = "A", points = { 20, 20, 14.2, -95, 360 } } }, { stroke_width = 1.6, opacity = 0.8 }) } })
    padd(1, label("Enter to use it", X0 + 520, 419, 15, { italic = true, opacity = 0.5, width = 120 }))

    -- The screen: the first one (no setting) or a connected output by name.
    local screen = shown(S, "screen")
    padd(1, head("Screen", X0, 482))
    local NS = 4
    local screens = mantle.screens:map(function(l)
        local out = { { name = false, text = "First" } }
        for _, s in ipairs(l or {}) do
            if #out < NS then out[#out + 1] = { name = s.name, text = s.name, detail = string.format("%dx%d", s.width or 0, s.height or 0) } end
        end
        return out
    end, { { name = false, text = "First" } })
    local SBW = 140
    for i = 1, NS do
        local item = screens:map(function(l) return l[i] or false end)
        local here = computed({ P1, item }, function(p, it) return p and it ~= false end)
        local f, h = C.button { id = "sw-screen-" .. i, pal = pal, text = item:map(function(it) return it and it.text or "" end),
            name = "Screen", size = 19, box = { x = X0 + (i - 1) * (SBW + 8), y = 494, w = SBW, h = 44 }, visible = here,
            on_click = function()
                local it = item:get()
                if it then M.set("screen", it.name or E.NIL) end
            end }
        padd(1, rect { width = 1, height = 1, hittable = false, visible = item:map(function(it) return it ~= false end), children = { f } }, h)
    end
    padd(1, drop_at(computed({ screen, screens }, function(cur, l)
        for i, it in ipairs(l) do
            if (it.name or false) == (cur or false) then return X0 + (i - 1) * (SBW + 8) + SBW / 2 end
        end
        return nil
    end), 542))

    -- The wallpaper: a path, or one picked from the folder it is in (else ~/Pictures/Wallpapers).
    local wall = shown(S, "wallpaper")
    padd(1, head("Wallpaper", X0, 580))
    local wall_draft = state("setwin_wall_draft", type(S.wallpaper) == "string" and S.wallpaper or "")
    local wf, wh = field { id = "sw-wall", x = X0, y = 594, w = PW - 190, value = wall_draft, placeholder = "/path/to/picture.jpg or ~/…",
        name = "Wallpaper path", visible = P1, size = 17,
        on_change = function(t) wall_draft:set(t) end,
        on_submit = function(t) M.set("wallpaper", t ~= "" and t or E.NIL) end }
    padd(1, wf, { wh })
    -- None, or a pick from the list: the field follows the setting.
    wall:on_change(function(v)
        local t = type(v) == "string" and v or ""
        wall_draft:set(t)
        focus_target("sw-wall"):set_text(t)
    end)
    padd(1, C.button { id = "sw-wall-set", pal = pal, text = "Use", kind = "key", box = { x = X0 + PW - 176, y = 596, w = 76, h = 34 },
        visible = P1, on_click = function()
            local t = wall_draft:get() or ""
            M.set("wallpaper", t ~= "" and t or E.NIL)
        end })
    padd(1, C.button { id = "sw-wall-none", pal = pal, text = "None", box = { x = X0 + PW - 90, y = 591, w = 90, h = 44 },
        visible = P1, on_click = function() M.set("wallpaper", E.NIL) end })
    local cur = type(S.wallpaper) == "string" and S.wallpaper or nil
    local hm = os.getenv("HOME") or ""
    if cur and cur:sub(1, 2) == "~/" then cur = hm .. cur:sub(2) end
    local folder = (cur and cur:match("^(.*)/[^/]+$")) or (hm .. "/Pictures/Wallpapers")
    if folder == "" then folder = "/" end
    mantle.folders:watch(folder, { "jpg", "jpeg", "png", "webp" })
    local listing = mantle.folders:map(function(f)
        local l = f and f.watched and f.watched[folder]
        return l or { ready = false, entries = {} }
    end, { ready = false, entries = {} })
    local NW = 4
    local wpage = state("setwin_wall_page", 1)
    local npages = listing:map(function(l) return math.max(1, math.ceil(#(l.entries or {}) / NW)) end)
    local wpage_ok = computed({ wpage, npages }, function(p, n) return math.max(1, math.min(p, n)) end)
    padd(1, label(computed({ listing, wpage_ok, npages }, function(l, p, n)
        local where = home(folder)
        if not l.ready then return where .. ": reading…" end
        if l.error then return where .. ": not there" end
        if #(l.entries or {}) == 0 then return where .. ": no pictures" end
        return string.format("%s: %d pictures, page %d of %d", where, #l.entries, p, n)
    end), X0, 660, 15, { italic = true, opacity = 0.6, width = PW - 110, elide = true }))
    padd(1, C.button { id = "sw-wall-prev", pal = pal, text = "‹", size = 26, name = "Previous pictures",
        box = { x = X0 + PW - 92, y = 638, w = 44, h = 44 }, visible = P1,
        on_click = function() wpage:set(math.max(1, wpage_ok:get() - 1)) end })
    padd(1, C.button { id = "sw-wall-next", pal = pal, text = "›", size = 26, name = "Next pictures",
        box = { x = X0 + PW - 44, y = 638, w = 44, h = 44 }, visible = P1,
        on_click = function() wpage:set(math.min(npages:get(), wpage_ok:get() + 1)) end })
    local witems = computed({ listing, wpage_ok }, function(l, p)
        local out = {}
        for i = (p - 1) * NW + 1, math.min(#(l.entries or {}), p * NW) do
            local e = l.entries[i]
            out[#out + 1] = { text = e.name, detail = size_of(e.size), path = e.path }
        end
        return out
    end)
    local wsel = computed({ witems, wall }, function(items, w)
        local full = type(w) == "string" and (w:sub(1, 2) == "~/" and hm .. w:sub(2) or w) or ""
        for i, it in ipairs(items) do if it.path == full then return i end end
        return 0
    end)
    padd(1, C.rows { id = "sw-walls", pal = pal, items = witems, selected = wsel, max = NW, row_h = 32, size = 17, detail_max = 90,
        box = { x = X0 - 12, y = 684, w = PW + 12, h = NW * 32 }, visible = P1,
        on_select = function(_, it)
            M.set("wallpaper", home(it.path))
            focus_target("sw-wall"):set_text(home(it.path))
            wall_draft:set(home(it.path))
        end })

    -- =========================================================================================
    -- 2. Workspaces
    local P2 = on(2)
    local gaps = shown(S, "gaps")
    padd(2, head("Gaps", X0, 112))
    padd(2, para("niri's own `layout { gaps }`, which the shell can't read. Set the same number here, so the band that brings the workspace drops out reaches over the reserve and the gap and never over a window.",
        X0, 130, PW, 17, { opacity = 0.8, h = 80 }))
    padd(2, C.slider { id = "sw-gaps", pal = pal, label = "Gap", label_w = 70, value = gaps:map(function(g) return (tonumber(g) or 0) / 64 end),
        format = function(v) return string.format("%d px", math.floor(v * 64 + 0.5)) end, step = 1 / 64,
        box = { x = X0, y = 222, w = PW, h = 48 }, visible = P2,
        on_change = function(v) M.set("gaps", math.floor(v * 64 + 0.5), 700) end })
    -- The gap drawn: two windows that far apart beside the stroke.
    padd(2, rect { width = PW, height = 120, translate = { x = X0, y = 300 }, hittable = false, children = {
        rect { width = PW, height = 8, radius = 4, background = Pen.role(pal, "pen"), opacity = 0.9 },
        rect { width = gaps:map(function(g) return (PW - (tonumber(g) or 0) * 3) / 2 end), height = 92, radius = 4,
            translate = gaps:map(function(g) return { x = (tonumber(g) or 0), y = 8 + (tonumber(g) or 0) } end),
            background = Pen.role(pal, "pen"), opacity = 0.22, animate = { translate = Pen.ease(200), width = Pen.ease(200) } },
        rect { width = gaps:map(function(g) return (PW - (tonumber(g) or 0) * 3) / 2 end), height = 92, radius = 4,
            translate = gaps:map(function(g) local x = tonumber(g) or 0; return { x = x + (PW - x * 3) / 2 + x, y = 8 + x } end),
            background = Pen.role(pal, "pen"), opacity = 0.22, animate = { translate = Pen.ease(200), width = Pen.ease(200) } },
    } })

    -- =========================================================================================
    -- 3. Apps: pinned, removed and reordered on the left; added from the installed apps on the right.
    local P3 = on(3)
    local pinned = shown(S, "pinned")
    local apps = mantle.applications:map(function(a) return a and a.entries or {} end, {})
    local by_id = apps:map(function(l)
        local t = {}
        for _, e in ipairs(l) do t[e.id] = e end
        return t
    end)
    local NP, CW = 9, (PW - 30) / 2
    padd(3, head("Pinned, in order", X0, 112))
    local pin_items = computed({ pinned, by_id }, function(p, ids)
        local out = {}
        for _, id in ipairs(p or {}) do
            local e = ids[id]
            out[#out + 1] = { text = e and e.name or id, detail = e and "" or "not installed", id = id, dim = e == nil }
        end
        return out
    end)
    local pin_sel = state("setwin_pin_sel", 0)
    padd(3, C.rows { id = "sw-pins", pal = pal, items = pin_items, selected = pin_sel, max = NP, row_h = 40, size = 18, detail_max = 110,
        box = { x = X0 - 12, y = 128, w = CW + 12, h = NP * 40 }, visible = P3,
        on_select = function(i) pin_sel:set(i) end })
    padd(3, label(pin_items:map(function(l) return #l == 0 and "Nothing pinned yet" or "" end), X0 + 24, 150, 17,
        { italic = true, opacity = 0.55, width = CW }))
    local function move(d)
        local i, l = pin_sel:get(), copy(pinned:get() or {})
        local j = i + d
        if i < 1 or i > #l or j < 1 or j > #l then return end
        l[i], l[j] = l[j], l[i]
        pin_sel:set(j)
        M.set("pinned", l)
    end
    local has_sel = computed({ P3, pin_sel, pinned }, function(p, i, l) return p and i >= 1 and i <= #(l or {}) end)
    cpadd(3, has_sel, C.button { id = "sw-pin-remove", pal = pal, text = "Remove", danger = true, box = { x = X0, y = 128 + NP * 40 + 12, w = 100, h = 44 },
        visible = has_sel, on_click = function()
            local i, l = pin_sel:get(), copy(pinned:get() or {})
            if i < 1 or i > #l then return end
            table.remove(l, i)
            pin_sel:set(math.min(i, #l))
            M.set("pinned", l)
        end })
    cpadd(3, has_sel, C.button { id = "sw-pin-up", pal = pal, text = "Earlier", box = { x = X0 + 104, y = 128 + NP * 40 + 12, w = 90, h = 44 },
        visible = has_sel, on_click = function() move(-1) end })
    cpadd(3, has_sel, C.button { id = "sw-pin-down", pal = pal, text = "Later", box = { x = X0 + 196, y = 128 + NP * 40 + 12, w = 80, h = 44 },
        visible = has_sel, on_click = function() move(1) end })

    local AX = X0 + CW + 30
    padd(3, head("Add an app", AX, 112))
    local q = state("setwin_app_q", "")
    local qf, qh = field { id = "sw-app-q", x = AX, y = 128, w = CW, value = q, placeholder = "Search the installed apps", name = "Search apps",
        visible = P3, size = 18, on_change = function(t) q:set(t) end, on_submit = function() end }
    padd(3, qf, { qh })
    local NA = 8
    local found = computed({ apps, q, pinned }, function(l, needle, p)
        local have = {}
        for _, id in ipairs(p or {}) do have[id] = true end
        needle = (needle or ""):lower()
        local out = {}
        for _, e in ipairs(l) do
            if not e.no_display and not have[e.id] then
                if needle == "" or e.name:lower():find(needle, 1, true) or e.id:lower():find(needle, 1, true) then
                    out[#out + 1] = { text = e.name, id = e.id }
                    if #out >= NA then break end
                end
            end
        end
        return out
    end)
    padd(3, C.rows { id = "sw-apps", pal = pal, items = found, selected = 0, max = NA, row_h = 40, size = 18,
        box = { x = AX - 12, y = 178, w = CW + 12, h = NA * 40 }, visible = P3,
        trailing = function(_, _, _, bw, rh) return { label("+", bw - 23, rh / 2, 24, { align = "center", width = 30, opacity = 0.7 }) } end,
        on_select = function(_, it)
            local l = copy(pinned:get() or {})
            l[#l + 1] = it.id
            M.set("pinned", l)
        end })

    -- =========================================================================================
    -- 4. Weather: the city names it; the latitude and longitude place it (no IP lookup).
    local P4 = on(4)
    local weather = shown(S, "weather")
    local w0 = type(S.weather) == "table" and S.weather or {}
    local wd = {
        city = state("setwin_w_city", type(w0.city) == "string" and w0.city or ""),
        lat = state("setwin_w_lat", w0.lat and tostring(w0.lat) or ""),
        lon = state("setwin_w_lon", w0.lon and tostring(w0.lon) or ""),
    }
    padd(4, head("Weather on the stroke", X0, 112))
    padd(4, para("From Open-Meteo, at most every 30 minutes, for the place you set. Nothing looks up where you are.", X0, 130, PW, 17,
        { opacity = 0.8, h = 50 }))
    local function weather_save()
        M.set("weather", { city = wd.city:get(), lat = tonumber(wd.lat:get()), lon = tonumber(wd.lon:get()) })
    end
    local rows = { { "city", "City", "Cairo" }, { "lat", "Latitude", "30.04" }, { "lon", "Longitude", "31.24" } }
    for i, r in ipairs(rows) do
        local y = 196 + (i - 1) * 56
        padd(4, label(r[2], X0, y + 17, 19, { width = 140 }))
        local f, h = field { id = "sw-w-" .. r[1], x = X0 + 150, y = y, w = 260, value = wd[r[1]], placeholder = r[3], name = r[2],
            visible = P4, on_change = function(t) wd[r[1]]:set(t) end, on_submit = function() weather_save() end }
        padd(4, f, { h })
    end
    padd(4, C.button { id = "sw-w-save", pal = pal, text = "Save", kind = "key", box = { x = X0 + 150, y = 372, w = 90, h = 34 },
        visible = P4, on_click = weather_save })
    padd(4, C.button { id = "sw-w-off", pal = pal, text = "No weather", box = { x = X0 + 256, y = 367, w = 140, h = 44 },
        visible = P4, on_click = function() M.set("weather", E.NIL) end })
    padd(4, label(weather:map(function(w)
        if type(w) ~= "table" then return "Now: no weather" end
        return string.format("Now: %s (%s, %s)", w.city ~= "" and w.city or "unnamed", tostring(w.lat), tostring(w.lon))
    end), X0, 446, 17, { italic = true, opacity = 0.7, width = PW }))

    -- =========================================================================================
    -- 5. Session: the gates and the idle timeouts.
    local P5 = on(5)
    padd(5, para("These act on this machine: they lock it, take its password prompts and put it to sleep. Turn one on only with the lead, one at a time (shell/NOTES.md, \"Session: turning it on\"). A dry shell ignores them.",
        X0, 104, PW, 17, { role = "verm", h = 72 }))
    local ask = state("setwin_gate_ask", "")
    local GATES = {
        { key = "lock_screen", text = "Lock screen", what = "declares the lock: every suspend locks first" },
        { key = "polkit", text = "Password prompts (polkit)", what = "Ink becomes this session's polkit agent" },
        { key = "idle", text = "Idle: dim, lock, suspend", what = "the timeouts below dim, lock and suspend this machine" },
    }
    for i, g in ipairs(GATES) do
        local v = shown(S, g.key)
        padd(5, C.toggle { id = "sw-gate-" .. (g.key:gsub("_", "-")), pal = pal, value = v:map(function(x) return x == true end), label = g.text,
            box = { x = X0, y = 180 + (i - 1) * 50, w = PW - 160, h = 48 }, visible = P5,
            on_change = function(new)
                if new then ask:set(g.key) else ask:set(""); M.set(g.key, false) end
            end })
    end
    -- Turning a gate on asks first.
    local asking = computed({ P5, ask }, function(p, a) return p and a ~= "" end)
    local ask_text = ask:map(function(a)
        for _, g in ipairs(GATES) do if g.key == a then return g.text .. ": " .. g.what .. ". Turn it on?" end end
        return ""
    end)
    padd(5, rect { width = 1, height = 1, hittable = false, opacity = asking:map(function(a) return a and 1 or 0 end), children = {
        para(ask_text, X0, 336, PW - 220, 17, { role = "verm", h = 50 }) } })
    local cf, ch = C.button { id = "sw-gate-cancel", pal = pal, text = "Cancel", box = { x = X0 + PW - 210, y = 334, w = 90, h = 44 },
        visible = asking, on_click = function() ask:set("") end }
    padd(5, rect { width = 1, height = 1, hittable = false, opacity = asking:map(function(a) return a and 1 or 0 end), children = { cf } }, ch)
    local onf, onh = C.button { id = "sw-gate-on", pal = pal, text = "Turn on", kind = "key", danger = true,
        box = { x = X0 + PW - 110, y = 339, w = 110, h = 34 }, visible = asking,
        on_click = function()
            local a = ask:get()
            ask:set("")
            if a ~= "" then M.set(a, true) end
        end }
    padd(5, rect { width = 1, height = 1, hittable = false, opacity = asking:map(function(a) return a and 1 or 0 end), children = { onf } }, onh)
    padd(5, rule(X0, X0 + PW, 404))
    padd(5, head("Idle, after this long without input (0: never)", X0, 430))
    local IDLE_D = require("idle").DEFAULTS
    local IDLE = {
        { key = "idle_dim", text = "Dim", max = 1800, step = 30, d = IDLE_D.idle_dim },
        { key = "idle_lock", text = "Lock", max = 3600, step = 30, d = IDLE_D.idle_lock },
        { key = "idle_suspend", text = "Suspend", max = 7200, step = 60, d = IDLE_D.idle_suspend },
    }
    local function fmt_s(s)
        if s <= 0 then return "never" end
        if s < 60 then return string.format("%d s", s) end
        if s % 60 == 0 then return string.format("%d min", s // 60) end
        return string.format("%d min %d s", s // 60, s % 60)
    end
    for i, it in ipairs(IDLE) do
        local v = shown(S, it.key, it.d)
        local function secs(x) return math.floor(x * it.max / it.step + 0.5) * it.step end
        padd(5, C.slider { id = "sw-" .. it.key:gsub("_", "-"), pal = pal, label = it.text, label_w = 100,
            value = v:map(function(x)
                local n = (x == false) and 0 or (tonumber(x) or it.d)
                return math.min(1, n / it.max)
            end),
            format = function(x) return fmt_s(secs(x)) end, step = it.step / it.max,
            box = { x = X0, y = 450 + (i - 1) * 52, w = PW, h = 48 }, visible = P5,
            on_change = function(x) M.set(it.key, secs(x), 700) end })
    end

    -- The pages' faces, each shown only on its own page.
    for i = 1, #M.SECTIONS do
        local cond = page:map(function(p) return p == i end)
        faces[#faces + 1] = rect { width = M.W, height = M.H, hittable = false, visible = cond, children = pages[i] or {} }
    end

    open:on_change(function(o)
        if not o then return end
        for _, f in ipairs(FIELDS) do
            local v = f.value
            if type(v) ~= "string" then v = v and v:get() end
            f.ft:set_text(type(v) == "string" and v or "")
        end
    end)

    -- For tests and scripts (`mantle call setwin`).
    action("setwin", function()
        local g = guard:get() or {}
        return { open = open:get(), page = M.SECTIONS[page:get()] and M.SECTIONS[page:get()].key, file = UD.file, link = UD.link_path,
            guard = { ok = g.ok, why = g.why }, pending = pending:get(), status = status:get(), dry = Act.dry }
    end)
    -- `mantle call settings` toggles the window; `call settings '"apps"'` opens it on a section.
    action("settings", function(arg)
        if type(arg) == "string" and arg ~= "" and arg ~= "toggle" then
            if arg == "close" then open:set(false) else ctx.pop:set(""); M.open(arg ~= "open" and arg or nil) end
        else
            if not open:get() then ctx.pop:set("") end
            open:set(not open:get())
        end
        return { open = open:get(), page = M.SECTIONS[page:get()].key }
    end)

    local content = rect { width = M.W, height = M.H, align_h = "center", align_v = "start", children = (function()
        local k = { rect { width = M.W, height = M.H, hittable = false, children = faces } }
        for _, h in ipairs(hits) do k[#k + 1] = h end
        return k
    end)() }
    return window {
        id = "ink-settings",
        title = "Ink settings",
        app_id = "ink-settings",
        min_size = { width = M.W, height = M.H },
        visible = open,
        on_close_request = function() open:set(false) end,
        on_escape = function() if ask:get() ~= "" then ask:set("") else open:set(false) end end,
        reset_on_close = { ask },
        child = rect { width = "fill", height = "fill", background = Pen.role(pal, "body"), children = { content } },
    }
end

return M
