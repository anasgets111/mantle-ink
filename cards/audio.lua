-- The sound card, a page of quick settings, in two columns: the output on the left and the
-- microphone on the right, each a volume, a mute switch and list rows of where the sound goes or
-- comes from (the row with the drop is in use; picking another makes it so). Below, one volume per
-- app playing.
--
-- Rows: a device on a card with ports of its direction (a laptop's one input device that is both
-- the internal and the headset microphone, or speakers and headphones) shows a row per port the
-- active profile offers and PipeWire doesn't report unplugged, named by the port; a pick makes the
-- device the default and routes the card to that port. A device without ports (a virtual one) is
-- one row, named by the device. With more than one device, a port row carries its device's name as
-- the detail. Rows are slots in PipeWire's order; a pick acts on the ids the row carries. Every call that changes the machine goes through Act.run; volumes are paced to one
-- write per 90 ms while dragged.
local C = require("lib.controls")
local Act = require("lib.act")
local K = require("cards.kit")
local M = {}

M.W, M.H = 760, 510
local DEV_ROWS, RH = 3, 42
local APPS = 4
local COL = 320

local function active(list) return K.find(list, function(d) return d.active end) end

-- The rows for `field` ("sinks" or "sources") of audio state `a`: { text, detail?, id, card?,
-- port?, on } with `on` true for the default device's active port (or the default device).
local function rows_of(a, field)
    local dir = field == "sinks" and "output" or "input"
    local cards = {}
    for _, cd in ipairs(a.cards or {}) do cards[cd.device] = cd end
    local devs, out = a[field] or {}, {}
    for _, d in ipairs(devs) do
        local cd, ports = d.card and cards[d.card], {}
        for _, pt in ipairs(cd and cd.ports or {}) do
            local offered = false
            for _, pi in ipairs(pt.profiles or {}) do if pi == cd.active then offered = true end end
            if pt.direction == dir and pt.available and offered then ports[#ports + 1] = pt end
        end
        if #ports == 0 then
            out[#out + 1] = { text = K.short(d.name, 26), id = d.id, on = d.active }
        else
            for _, pt in ipairs(ports) do
                out[#out + 1] = { text = K.short(pt.description, 26), detail = #devs > 1 and K.short(d.name, 14) or nil,
                    id = d.id, card = cd.device, port = pt.index, on = d.active and pt.active }
            end
        end
    end
    return out
end

function M.build(ctx)
    local au = mantle.audio
    local c, open, blobs = K.card(ctx, "audio", M.W, M.H)
    local at = { x = c.x, y = c.y }
    local faces, hits, add = K.collector()
    hits[1] = K.swallow(c, open)

    add(K.back(ctx, "au-back", open, at))
    faces[#faces + 1] = K.title("Sound", 52, 56)
    faces[#faces + 1] = K.rule(40, M.W - 40, 90)

    -- One column: "sinks" (the output) or "sources" (the microphone).
    local function column(field, x0, title, tag)
        local list = au:map(function(a) return a[field] or {} end, {})
        local dev = list:map(function(l) return active(l) or false end)
        faces[#faces + 1] = K.title(title, x0, 118, 23, { width = 200 })
        local muted, set_muted = K.echo(tag .. "_mute", dev:map(function(d) return d ~= false and d.muted == true end),
            function(v)
                local d = dev:get()
                if d then Act.run(tag .. ".mute " .. tostring(v), function() au:set_muted(d.id, v) end) end
            end)
        add(C.toggle { id = "au-" .. tag .. "-mute", pal = K.pal, value = muted, label = "Mute", size = 18,
            name = title .. " mute", box = { x = x0 + COL - 120, y = 94, w = 120, h = 48 }, at = at, visible = open,
            on_change = set_muted })
        local level, set_level = K.echo(tag .. "_vol", dev:map(function(d)
            return d ~= false and math.min(1, (d.volume or 0) / 100) or 0
        end), function(v)
            local d = dev:get()
            if not d then return end
            local pct = math.floor(v * 100 + 0.5)
            Act.run(tag .. ".volume " .. pct, function() au:set_volume(d.id, pct) end)
        end, { every = 90 })
        add(C.slider { id = "au-" .. tag .. "-vol", pal = K.pal, value = level, on_change = set_level, name = title .. " volume",
            box = { x = x0, y = 146, w = COL, h = 48 }, at = at, visible = open })
        local all = au:map(function(a) return rows_of(a, field) end, {})
        local items = all:map(function(l)
            local out = {}
            for i = 1, math.min(#l, DEV_ROWS) do out[i] = l[i] end
            return out
        end)
        local sel, set_sel = K.echo(tag .. "_sel", items:map(function(l)
            for i, r in ipairs(l) do if r.on then return i end end
            return 0
        end), function() end)
        add(C.rows { id = "au-" .. tag .. "-list", pal = K.pal, items = items, selected = sel, max = DEV_ROWS, row_h = RH,
            size = 18, rules = false, box = { x = x0 - 36, y = 204, w = COL + 36, h = DEV_ROWS * RH }, at = at, visible = open,
            detail_max = 120,
            on_select = function(i, e)
                set_sel(i)
                local d = K.find(list:get() or {}, function(x) return x.id == e.id end)
                if d and not d.active then
                    local name = field == "sinks" and "set_default_sink" or "set_default_source"
                    Act.run(tag .. ".default " .. e.id, function() au[name](au, e.id) end)
                end
                if e.port and not e.on then
                    Act.run(tag .. ".port " .. e.card .. " " .. e.port, function() au:set_port(e.card, e.port) end)
                end
            end })
        faces[#faces + 1] = K.text(items:map(function(l) return #l == 0 and "None found" or "" end), x0, 204 + RH / 2, 18,
            { italic = true, opacity = 0.55 })
        return dev, muted
    end
    local out_dev, out_muted = column("sinks", 40, "Output", "out")
    column("sources", 400, "Microphone", "mic")

    -- Per app: playback streams, by name.
    local AY = 204 + DEV_ROWS * RH + 20
    faces[#faces + 1] = K.rule(40, M.W - 40, AY)
    faces[#faces + 1] = K.text("Apps", 40, AY + 26, 17, { opacity = 0.6, spacing = 1.2 })
    local apps = au:map(function(a)
        local out = {}
        for _, s in ipairs(a.apps or {}) do
            if not s.recording then out[#out + 1] = s end
        end
        table.sort(out, function(x, y) return x.id < y.id end)
        return out
    end, {})
    faces[#faces + 1] = K.text(apps:map(function(l) return #l == 0 and "Nothing is playing" or "" end), 100, AY + 26, 17,
        { italic = true, opacity = 0.5, width = 300 })
    for i = 1, APPS do
        local s = apps:map(function(l) return l[i] or false end)
        local here = s:map(function(x) return x ~= false end)
        local label = s:map(function(x)
            if not x then return "" end
            return K.short(x.name or x.binary or x.process_name or x.media_name or "App", 12)
        end)
        local level, set_level = K.echo("app" .. i .. "_vol", s:map(function(x) return x and math.min(1, (x.volume or 0) / 100) or 0 end),
            function(v)
                local x = s:get()
                if not x then return end
                local pct = math.floor(v * 100 + 0.5)
                Act.run("app.volume " .. (x.name or x.binary or x.id) .. " " .. pct, function() au:set_app_volume(x.id, pct) end)
            end, { every = 90 })
        local col, row = (i - 1) % 2, (i - 1) // 2
        local face, h = C.slider { id = "au-app" .. i, pal = K.pal, value = level, on_change = set_level, label = label,
            label_w = 112, size = 18, name = label, box = { x = 40 + col * 360, y = AY + 44 + row * 50, w = COL, h = 48 },
            at = at, visible = K.both(open, here) }
        add(K.when(here, face), h)
    end

    local function key(k)
        local n = k.name
        local d = out_dev:get()
        if (n == "Up" or n == "Down") and d then
            local pct = math.max(0, math.min(100, math.floor((d.volume or 0) + (n == "Up" and 5 or -5) + 0.5)))
            Act.run("out.volume " .. pct, function() au:set_volume(d.id, pct) end)
        elseif n == "m" and d then
            local v = not out_muted:get()
            Act.run("out.mute " .. tostring(v), function() au:set_muted(d.id, v) end)
        elseif n == "BackSpace" then ctx.pop:set("qs")
        else return false end
        return true
    end
    return { open = open, blobs = blobs, letters = K.letters("audio", c, open, faces), hits = hits, key = key, card = c }
end

return M
