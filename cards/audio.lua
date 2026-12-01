-- The sound card, a page of quick settings, in two columns: the output on the left and the
-- microphone on the right, each a volume, a mute switch and its devices as list rows (the row with
-- the drop is the default; picking another makes it so). Below, one volume per app playing.
--
-- Rows are slots of the device lists in PipeWire's order; a pick acts on the row's node id, read
-- when clicked. Every call that changes the machine goes through Act.run; volumes are paced to one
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
        local items = list:map(function(l)
            local out = {}
            for i = 1, math.min(#l, DEV_ROWS) do out[i] = { text = K.short(l[i].name, 26), id = l[i].id } end
            return out
        end)
        local sel, set_sel = K.echo(tag .. "_sel", list:map(function(l)
            local _, i = active(l)
            return (i and i <= DEV_ROWS) and i or 0
        end), function() end)
        add(C.rows { id = "au-" .. tag .. "-list", pal = K.pal, items = items, selected = sel, max = DEV_ROWS, row_h = RH,
            size = 18, rules = false, box = { x = x0 - 36, y = 204, w = COL + 36, h = DEV_ROWS * RH }, at = at, visible = open,
            on_select = function(i, e)
                set_sel(i)
                local name = field == "sinks" and "set_default_sink" or "set_default_source"
                Act.run(tag .. ".default " .. e.id, function() au[name](au, e.id) end)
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
