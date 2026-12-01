-- The launcher: a card blooming from the search glyph on the stroke (or `mantle toggle pop launch`
-- from a keybind), with a field, a strip of modes, the results as the controls' rows (lib/controls.lua's
-- C.rows: hairline rules, the selection a drop in the margin) with each app's icon in one ink
-- (lib/icons.lua), and a line saying what Return will do.
--
-- Its behaviour is the owner's launcher (~/.config/mantle/modules/global/launcher*.lua), ported in
-- lib/search.lua: apps ranked field by field (name, generic name, keywords, id), launch counts and
-- recency breaking ties and ordering an empty query; in "all" one special answer claims a query, the
-- first of currency, the calculator and the web, the first two leading the apps and the web trailing
-- them; Tab changes mode (all, apps, sums, web); Escape clears the text, then leaves the mode, then
-- closes. Added here: desktop actions (Right shows an app's, Return opens one), paging, and the
-- first and last rows.
--
-- Keys, all heard by the field (rigs/launcher/NOTES.md): Up and Down, Page Up and Page Down, Ctrl+Home
-- and Ctrl+End (a single-line field keeps plain Home and End for its caret), Right (an app's
-- actions; Right again or Left hides them), Tab and Shift+Tab, Return, Escape. The rows take the
-- pointer only (`keys = false`): a named control on the stage would take Tab from the field.
--
-- Launch counts and the currency rates live in a persistent_table (~/.local/state/ink/launcher.json;
-- build/launcher/state.json under INK_DRY). Every launch, copy and link goes through Act.run.
local G = require("lib.geom")
local Pal = require("lib.palette")
local Pen = require("lib.pen")
local C = require("lib.controls")
local Ic = require("lib.icons")
local Se = require("lib.search")
local Act = require("lib.act")
local Lt = require("letters")
local P = require("popups")
local M = {}

M.W, M.H = 560, 540
local ROWS, RH, ROWS_Y = 7, 48, 136
local ICON = 26
local MODES = {
    { id = "search", word = "all", hint = "open…" },
    { id = "apps", word = "apps", hint = "an app…" },
    { id = "calc", word = "sums", hint = "a sum…" },
    { id = "web", word = "web", hint = "search the web…" },
}
local MODE_AT = {}
for i, m in ipairs(MODES) do MODE_AT[m.id] = i end
local ICONS = { calc = "accessories-calculator", currency = "accessories-calculator", web = "web-browser" }
local RATES_TTL, RETRY, RETRY_KILLED = 86400, 3600, 5

-- In a bed (INK_DRY) the store lives in the checkout's build/, so a test never touches the live one.
local function store_path()
    if Act.dry then return (mantle.config_dir:gsub("/[^/]+$", "")) .. "/build/launcher/state.json" end
    return "~/.local/state/ink/launcher.json"
end
local store = persistent_table { path = store_path(), defaults = { usage = {}, rates = {}, rates_at = 0 } }

-- Stand-ins for a dry shell (`mantle set launch_fake true`): a long kind, a long name, an app with
-- actions and keywords. Launching one only logs, as everything does under INK_DRY.
local fake = state("launch_fake", false)
local FAKE = {
    { id = "ink-test.inkwell", name = "Inkwell", generic_name = "Hand-lettered vector illustration and calligraphy studio",
        keywords = { "draw", "pen", "nib" }, icon = "accessories-text-editor",
        actions = { { key = "new-sheet", name = "New Sheet" }, { key = "open-recent", name = "Open Recent Sheets" } } },
    { id = "ink-test.quill", name = "Quill and Parchment Correspondence Manager for Long Letters", generic_name = "Mail",
        keywords = { "letters" }, icon = "mail-send", actions = {} },
    { id = "ink-test.blotter", name = "Blotter", comment = "Dries what you wrote", keywords = {}, actions = {
        { key = "dry", name = "Dry Now" } } },
}

local function trim(s) return Se.trim(s) end
local function copy(t) local o = {}; for k, v in pairs(t or {}) do o[k] = v end; return o end

-- ctx: pop (state), edge, W, H, anchor ({ x, y }: the search glyph), fill (signal), seen (table).
-- Returns { card, blobs, letters, hits, key, open }.
function M.build(ctx)
    local pop = ctx.pop
    local c = G.card(ctx.edge, ctx.anchor[1], ctx.anchor[2], M.W, M.H, ctx.W, ctx.H)
    local open = pop:map(function(p) return p == "launch" end)
    local blobs = P.bloom("launch", c, open, ctx.fill, ctx.seen)
    local pal = Pal.mid
    local at = { x = c.x, y = c.y }

    local mode = state("launch_mode", "search")
    local query = state("launch_query", "")
    local sel = state("launch_sel", 1)    -- the selected result
    local top = state("launch_top", 1)    -- the first result shown
    local shown_for = state("launch_actions", "") -- the app whose actions show
    local field = focus_target("launch-field")

    -- The entries, the stand-ins with them while asked for in a dry shell.
    local index = computed({ mantle.applications:map(function(a) return a end, false), fake }, function(a, f)
        local apps = { entries = {} }
        for _, e in ipairs(a and a.entries or {}) do apps.entries[#apps.entries + 1] = e end
        if Act.dry and f == true then for _, e in ipairs(FAKE) do apps.entries[#apps.entries + 1] = e end end
        return Se.index(apps)
    end)

    -- What the rows list: { text, detail, icon, kind, ... }, in order.
    local results = computed({ index, query, mode, store.usage, store.rates, store.rates_at, shown_for },
        function(ix, q, m, usage, rates, rates_at, open_app)
            local text, now = trim(q), os.time()
            local out = {}
            local function special(s)
                if s then
                    out[#out + 1] = { kind = s.kind, text = s.title, detail = s.detail, verb = s.verb, payload = s.payload,
                        icon = ICONS[s.kind] }
                end
            end
            if m == "calc" then special(text ~= "" and Se.calc(text) or nil); return out end
            if m == "web" then special(text ~= "" and Se.web(text) or nil); return out end
            local found = Se.rank(ix, text:lower(), type(usage) == "table" and usage or {}, now)
            local claim
            if m == "search" and text ~= "" then
                local weak = #found.apps == 0 or found.best < 2000
                claim = Se.currency(text, rates, rates_at, weak, now) or Se.calc(text) or Se.web(text)
                if claim.kind ~= "web" then special(claim) end
            end
            for _, app in ipairs(found.apps) do
                local acts = app.actions or {}
                out[#out + 1] = { kind = "app", id = app.id, text = app.name, detail = app.generic_name or app.comment or "",
                    icon = app.icon or "application-x-executable", name = app.name, actions = #acts }
                if open_app == app.id then
                    for _, a in ipairs(acts) do
                        out[#out + 1] = { kind = "action", id = app.id, key = a.key, text = a.name, detail = app.name,
                            icon = a.icon or app.icon or "application-x-executable", name = app.name }
                    end
                end
            end
            if claim and claim.kind == "web" then special(claim) end
            return out
        end)

    -- The window of ROWS results the rows show, and the selection's slot in it (0: off it).
    local window = computed({ results, top }, function(r, t)
        local o = {}
        for i = t, math.min(#r, t + ROWS - 1) do o[#o + 1] = r[i] end
        return o
    end)
    local slot = computed({ sel, top, results }, function(s, t, r)
        if s < 1 or s > #r then return 0 end
        local k = s - t + 1
        return (k >= 1 and k <= ROWS) and k or 0
    end)
    local picked = computed({ results, sel }, function(r, s) return r[s] or false end)

    local function reveal(i)
        local t = top:get()
        if i < t then top:set(i) elseif i > t + ROWS - 1 then top:set(i - ROWS + 1) end
    end
    local function go(i)
        local n = #results:get()
        if n == 0 then return end
        i = math.max(1, math.min(n, i))
        sel:set(i)
        reveal(i)
    end
    local function move(d) go(sel:get() + d) end
    local function set_mode(m)
        mode:set(m)
        shown_for:set("")
        sel:set(1)
        top:set(1)
    end
    local function step_mode(d)
        set_mode(MODES[(MODE_AT[mode:get()] - 1 + d) % #MODES + 1].id)
    end
    -- An app's actions: shown under it, or hidden again (the selection goes back to the app).
    local function toggle_actions()
        local e = picked:get()
        if not e then return false end
        if e.kind == "action" or (e.kind == "app" and shown_for:get() == e.id) then
            local id = e.id
            shown_for:set("")
            for i, r in ipairs(results:get()) do if r.kind == "app" and r.id == id then go(i) end end
            return true
        end
        if e.kind == "app" and e.actions > 0 then shown_for:set(e.id); return true end
        return false
    end

    -- The store reads its defaults until storage's first push; a write before it would put a
    -- one-entry `usage` over the stored one.
    local function stored() return mantle.storage:get() ~= nil end
    local function remember(id)
        if not stored() then return end
        local usage = copy(store.usage:get())
        local u = type(usage[id]) == "table" and usage[id] or {}
        usage[id] = { count = (tonumber(u.count) or 0) + 1, last = os.time() }
        store:set("usage", usage)
    end
    local function close() pop:set("") end
    -- Opens a result: launches, copies or follows it, then closes. Counts are kept in a dry shell too.
    local function activate(e)
        if not e then return false end
        if e.kind == "app" then
            remember(e.id)
            Act.run("launch " .. e.id, function() mantle.applications:launch(e.id) end)
        elseif e.kind == "action" then
            remember(e.id)
            Act.run("launch " .. e.id .. " " .. e.key, function() mantle.applications:launch_action(e.id, e.key) end)
        elseif e.kind == "web" then
            Act.run("open " .. e.payload, function() mantle.applications:open_url(e.payload) end)
        else
            -- A Wayland selection lives as long as its owner: a detached wl-copy outlives the shell.
            Act.run("copy " .. e.payload, function() process.detach("wl-copy", { e.payload }) end)
        end
        close()
        return true
    end

    -- Currency rates, fetched on opening when a day old (the owner's source and cadence). One request
    -- at a time; a failure waits an hour, a reload's kill 5 s. Named state, so a reload keeps both.
    local fetching = state("launch_rates_busy", false)
    local retry_at = state("launch_rates_retry", 0)
    local function fetch_rates()
        if not stored() or fetching:get() or mantle.clock:now() < retry_at:get() then return end
        if os.time() - (tonumber(store.rates_at:get()) or 0) < RATES_TTL then return end
        fetching:set(true)
        process.capture("timeout", { "20", "curl", "-fsSL", Se.CURRENCY_URL }, function(out, code)
            fetching:set(false)
            local ok, data = pcall(json.decode, out or "")
            local rates = ok and type(data) == "table" and data.usd
            if type(rates) ~= "table" then
                local wait = code and RETRY or RETRY_KILLED
                if code then log.warn(("launcher: currency rates failed (exit %s); next try in %d s"):format(tostring(code), wait)) end
                retry_at:set(mantle.clock:now() + wait)
                return
            end
            rates.usd = 1.0
            store:set("rates", rates)
            store:set("rates_at", os.time())
        end)
    end

    -- Each opening starts empty, in "all".
    local function reset()
        field:set_text("")
        query:set("")
        set_mode("search")
    end
    pop:on_change(function(cur)
        if cur == "launch" then
            reset()
            fetch_rates()
        end
    end)

    -- Every key the field doesn't edit with, and the stage's keys while the field has lost focus.
    local function key(k)
        local n, mods = k.name, k.modifiers or {}
        if n == "Down" then move(1)
        elseif n == "Up" then move(-1)
        elseif n == "Page_Down" or n == "Next" then move(ROWS)
        elseif n == "Page_Up" or n == "Prior" then move(-ROWS)
        elseif (n == "Home" or n == "KP_Home") and (mods.ctrl or query:get() == "") then go(1)
        elseif (n == "End" or n == "KP_End") and (mods.ctrl or query:get() == "") then go(#results:get())
        elseif n == "ISO_Left_Tab" or (n == "Tab" and mods.shift) then step_mode(-1)
        elseif n == "Tab" then step_mode(1)
        elseif n == "Right" then return toggle_actions()
        elseif n == "Left" then
            if shown_for:get() == "" then return false end
            return toggle_actions()
        elseif n == "Return" or n == "KP_Enter" then activate(picked:get())
        elseif n == "Escape" then
            -- The text, then the actions, then the mode; then it passes to the stage, which closes.
            if query:get() ~= "" then
                field:set_text("")
                query:set("")
                sel:set(1)
                top:set(1)
                shown_for:set("")
            elseif shown_for:get() ~= "" then shown_for:set("")
            elseif mode:get() ~= "search" then set_mode("search")
            else return false end
        else
            -- A key typed while the field had lost focus (after a click): hand the field back.
            field:request()
            return false
        end
        return true
    end

    -- ----------------------------------------------------------------------------------------
    -- Faces, card-local.
    local w = M.W
    local PLACEHOLDER = Pal.entry()
    local faces = {
        textfield {
            id = "launch-field", focus_target = field, width = w - 92, height = 46, translate = { x = 46, y = 25 },
            font = Lt.SERIF, italic = true, font_size = 31, foreground = Lt.PEN,
            -- The placeholder fades with the palette but snaps between its open and closed alpha
            -- (rigs/night/field: `placeholder_color` tweens, though the docs' table leaves it out).
            animate = computed({ PLACEHOLDER }, function(e) return { foreground = Pal.FADE, placeholder_color = e } end),
            -- Closed, the placeholder shows the last query in full pen, so the cleared field never
            -- flashes empty while the card dries.
            placeholder = computed({ open, query, mode }, function(o, q, m)
                return o and MODES[MODE_AT[m] or 1].hint or q
            end),
            placeholder_color = computed({ open, Lt.pal }, function(o, p) return o and p.pen .. "66" or p.pen end),
            -- The engine tweens neither of these, so they turn half way through the fade (Pal.mid).
            caret = Pal.mid:map(function(p) return { color = p.pen, width = 2 } end),
            selection = Pal.mid:map(function(p) return { background = p.pen .. "40" } end),
            autofocus = true, disabled = open:map(function(o) return not o end), escape = "pass",
            -- Tab on the field (the only control while the card is open) would draw the engine's outline.
            accessible_name = "Search", focus_ring = false,
            on_change = function(t)
                if open:get() then
                    query:set(t)
                    shown_for:set("")
                    sel:set(1)
                    top:set(1)
                end
            end,
            -- The engine clears the field on Return; when nothing opened, the text goes back.
            on_submit = function(t) if not activate(picked:get()) then field:set_text(t) end end,
            on_key = key,
        },
        Pen.stroke(pal, w, 100, Pen.rule(40, w - 40, 92), { stroke_width = 1.2, opacity = 0.22, taper_start = 24, taper_end = 40 }),
    }

    -- The modes: italic words, the current one in full pen with a dot under it.
    local MODE_X, MODE_PITCH, MODE_Y = 58, 74, 116
    for i, m in ipairs(MODES) do
        local on = mode:map(function(v) return v == m.id end)
        faces[#faces + 1] = rect { width = 70, height = 30, translate = { x = MODE_X + (i - 1) * MODE_PITCH - 12, y = MODE_Y - 15 },
            hittable = false, opacity = on:map(function(v) return v and 1 or 0.45 end), animate = { opacity = Pen.ease(140) },
            children = { Pen.label(pal, m.word, 12, 15, 18, { italic = true, width = 58 }) } }
    end
    faces[#faces + 1] = rect { width = 5, height = 5, radius = 2.5, background = Pen.role(pal, "pen"),
        translate = mode:map(function(v) return { x = MODE_X + ((MODE_AT[v] or 1) - 1) * MODE_PITCH + 6, y = MODE_Y + 13 } end),
        animate = { translate = Pen.ease(220, "in_out_cubic") } }
    -- Where the window is in the results, at the right of the strip.
    faces[#faces + 1] = Pen.label(pal, computed({ results, top }, function(r, t)
        if #r <= ROWS then return "" end
        return string.format("%d–%d of %d", t, math.min(#r, t + ROWS - 1), #r)
    end), w - 44, MODE_Y, 15, { italic = true, align = "end", width = 160, opacity = 0.55 })

    local hits = {
        -- The card swallows clicks between the controls and gives the field the keyboard back.
        rect { width = c.w, height = c.h, translate = { x = c.x, y = c.y }, visible = open,
            on_click = function() field:request() end,
            on_wheel = function(_, steps) move(steps > 0 and -1 or 1) end },
    }
    for i, m in ipairs(MODES) do
        hits[#hits + 1] = rect { width = 70, height = 30, translate = { x = c.x + MODE_X + (i - 1) * MODE_PITCH - 12, y = c.y + MODE_Y - 15 },
            visible = open, on_click = function() set_mode(m.id); field:request() end }
    end

    -- The rows, each with its icon in one ink before the name; an action's smaller and further in,
    -- under its app's.
    local function leading(_, item)
        local sub = item:map(function(e) return e ~= nil and e.kind == "action" end)
        return { rect { width = ICON, height = ICON, translate = { x = 0, y = (RH - ICON) / 2 }, hittable = false,
            origin = { x = 1, y = 0.5 }, scale = sub:map(function(a) return a and 0.66 or 1 end),
            visible = item:map(function(e) return e ~= nil end),
            children = { Ic.ink(item:map(function(e) return e and e.icon or "application-x-executable" end), ICON) } } }
    end
    local rows_face, rows_hits = C.rows { id = "launch-rows", pal = pal, items = window, selected = slot, max = ROWS, row_h = RH,
        size = 20, box = { x = 8, y = ROWS_Y, w = w - 40, h = ROWS * RH }, at = at, visible = open, keys = false,
        leading = leading, lead_w = ICON + 12, detail_max = 210,
        on_wheel = function(_, steps) move(steps > 0 and -1 or 1) end,
        on_select = function(i, e) go(top:get() + i - 1); activate(e) end }
    faces[#faces + 1] = rows_face
    for _, h in ipairs(rows_hits) do hits[#hits + 1] = h end
    -- Nothing to list.
    faces[#faces + 1] = Pen.label(pal, computed({ results, query, mode }, function(r, q, m)
        if #r > 0 then return "" end
        if m == "calc" then return trim(q) == "" and "Type a sum, such as 12 * 4.5" or "Not a sum yet" end
        if m == "web" then return "Type words to search, or an address" end
        return "Nothing matches"
    end), w / 2, ROWS_Y + 1.5 * RH, 20, { italic = true, align = "center", width = w - 80, opacity = 0.6 })

    -- What Return does to the selection, and the actions an app has.
    faces[#faces + 1] = Pen.stroke(pal, w, M.H, Pen.rule(40, w - 40, ROWS_Y + ROWS * RH + 12),
        { stroke_width = 1.2, opacity = 0.22, taper_start = 24, taper_end = 40 })
    faces[#faces + 1] = Pen.label(pal, computed({ picked, shown_for }, function(e, open_app)
        if not e then return "Tab changes what to search" end
        if e.kind == "app" then
            local more = ""
            if e.actions > 0 then
                more = open_app == e.id and "  ·  Right hides its actions"
                    or string.format("  ·  Right: %d more way%s to open it", e.actions, e.actions == 1 and "" or "s")
            end
            return "Return opens " .. e.name .. more
        end
        if e.kind == "action" then return "Return: " .. e.text .. " in " .. e.name end
        if e.kind == "web" then return e.verb == "open" and "Return opens the link" or ("Return searches " .. Se.ENGINE) end
        return "Return copies " .. e.payload
    end), 46, M.H - 30, 16, { italic = true, width = w - 92, opacity = 0.6 })

    local letters = P.letters("launch", open, { rect { width = c.w, height = c.h, translate = { x = c.x, y = c.y }, hittable = false,
        children = faces } })

    -- For tests: `mantle call launcher` gives the mode, the query, the window and the store.
    action("launcher", function()
        local r, list = results:get(), {}
        for i, e in ipairs(r) do
            list[i] = string.format("%s:%s|%s", e.kind, e.text, e.detail or "")
        end
        local u = store.usage:get()
        local n = 0
        for _ in pairs(type(u) == "table" and u or {}) do n = n + 1 end
        local rates = store.rates:get()
        return { mode = mode:get(), query = query:get(), sel = sel:get(), top = top:get(), actions_of = shown_for:get(),
            n = #r, results = list, card = { x = c.x, y = c.y, w = c.w, h = c.h }, store = store_path(), used = n,
            usage = u, rates = type(rates) == "table" and next(rates) ~= nil, rates_at = store.rates_at:get(),
            fetching = fetching:get() }
    end)

    return { card = c, blobs = blobs, letters = letters, hits = hits, key = key, open = open }
end

return M
