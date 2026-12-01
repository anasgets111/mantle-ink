-- The system card (SCOPE.md: "System stats: a card"), from `mantle.sysinfo`: the processor with a
-- line of its last two minutes, memory and swap, the hottest core, the graphics card, the disks
-- (up to two, by their mount points) and the network's rates, each a reading with the slider's look.
--
-- Reading costs: the processor and memory are read all the time (every 2 and 4 s, /proc only) so
-- the line has a past when the card opens; temperatures, the graphics card, disks and network only
-- while it is open (the graphics card and disks spawn nvtop or lsblk). The line's samples live in
-- this evaluation's Lua, so a reload starts it again. Nothing here changes the machine.
local Pen = require("lib.pen")
local K = require("cards.kit")
local M = {}

M.W, M.H = 540, 540
local N = 60 -- samples on the line: two minutes at one every 2 s
local HOT = 90 -- °C: a temperature at or past this is drawn in vermilion

local ALWAYS = { cpu_interval = 2, ram_interval = 4 }
local OPEN = { temp_interval = 2, gpu_interval = 2, disk_interval = 30, net_interval = 1 }
local CLOSED = { temp_interval = 0, gpu_interval = 0, disk_interval = 0, net_interval = 0 }

-- Opens the card: the one call a mark on the stroke makes.
function M.open(pop) pop:set("stats") end

local function pct(x) return x and string.format("%d %%", x) or "–" end

function M.build(ctx)
    local si = mantle.sysinfo
    local c, open, blobs = K.card(ctx, "stats", M.W, M.H)
    local at = { x = c.x, y = c.y }
    local faces, hits, add = K.collector()
    hits[1] = K.swallow(c, open)
    local w = M.W

    si:configure(ALWAYS)
    si:configure(open:get() and OPEN or CLOSED)
    open:on_change(function(o) si:configure(o and OPEN or CLOSED) end)
    local s = si:map(function(x) return x end, false)
    local function f(fn, d) return K.over(s, fn, d) end

    add(K.back(ctx, "stats-back", open, at))
    faces[#faces + 1] = K.title("System", 52, 56)
    faces[#faces + 1] = K.rule(40, w - 40, 90)
    local GW = w - 80

    -- The processor, and its line.
    local cpu = f(function(x) return x.cpu_percent end, 0)
    faces[#faces + 1] = K.gauge { id = "stats-cpu", label = "Processor", value = cpu:map(function(v) return v / 100 end),
        figure = cpu:map(function(v) return pct(v) end), box = { x = 40, y = 104, w = GW, h = 44 }, label_w = 134 }

    local ring = {}
    local tick = state("stats_tick", 0)
    interval(2000, function()
        local x = si:get()
        if not x then return end
        ring[#ring + 1] = { cpu = x.cpu_percent or 0, ram = x.ram_percent or 0 }
        while #ring > N do table.remove(ring, 1) end
        if open:get() then tick:set(tick:get() + 1) end
    end)
    local LX, LY, LW, LH = 40 + 144, 150, GW - 144 - 70, 56
    local function line(field)
        return computed({ tick, open }, function()
            local n = #ring
            if n < 2 then return { { op = "M", points = { LW, LH } }, { op = "L", points = { LW, LH } } } end
            local cmds = {}
            for i = 1, n do
                local x = LW - (n - i) * LW / (N - 1)
                local y = LH - (ring[i][field] / 100) * (LH - 4) - 2
                cmds[i] = { op = i == 1 and "M" or "L", points = { x, y } }
            end
            return cmds
        end)
    end
    faces[#faces + 1] = rect { width = LW, height = LH, translate = { x = LX, y = LY }, hittable = false, children = {
        Pen.stroke(K.pal, LW, LH, Pen.rule(0, LW, LH), { stroke_width = 1, opacity = 0.22 }),
        Pen.stroke(K.pal, LW, LH, line("ram"), { stroke_width = 1.2, opacity = 0.35 }),
        Pen.stroke(K.pal, LW, LH, line("cpu"), { stroke_width = 1.8, opacity = 0.9 }),
    } }
    -- The caption: the solid line is the processor, the faint one memory.
    faces[#faces + 1] = K.text("last 2 min", 40, LY + LH / 2 - 9, 15, { italic = true, opacity = 0.55, width = 134 })
    faces[#faces + 1] = K.text("faint: memory", 40, LY + LH / 2 + 11, 14, { italic = true, opacity = 0.4, width = 134 })

    local y = LY + LH + 14
    local function row(id, label, value, figure, role, here)
        local g = K.gauge { id = id, label = label, value = value, figure = figure, role = role,
            box = { x = 40, y = y, w = GW, h = 44 }, label_w = 134 }
        faces[#faces + 1] = here and K.when(here, g) or g
        y = y + 44
    end
    local ram = f(function(x) return x.ram_percent end, 0)
    row("stats-ram", "Memory", ram:map(function(v) return v / 100 end), ram:map(pct))
    local swap = f(function(x) return x.swap_percent end, 0)
    row("stats-swap", "Swap", swap:map(function(v) return v / 100 end), swap:map(pct))

    local temp = f(function(x)
        local t
        for _, v in ipairs(x.temp_cores or {}) do t = math.max(t or v, v) end
        return t or false
    end, false)
    row("stats-temp", "Heat", temp:map(function(t) return t and t / 100 or 0 end),
        temp:map(function(t) return t and (t .. " °C") or "–" end), temp:map(function(t) return (t and t >= HOT) and "verm" or "pen" end))

    local gpu = f(function(x) return x.gpu or false end, false)
    local gtemp = f(function(x) return x.temp_gpu or (x.gpu and x.gpu.temp) or false end, false)
    row("stats-gpu", computed({ gtemp }, function(t) return t and ("Graphics  " .. t .. "°") or "Graphics" end),
        gpu:map(function(g) return g and (g.util_percent or 0) / 100 or 0 end),
        gpu:map(function(g) return g and g.util_percent and pct(g.util_percent) or "–" end),
        gtemp:map(function(t) return (t and t >= HOT) and "verm" or "pen" end))

    -- Disks: the one holding / first, then the fullest other; each labelled by its shortest mount.
    local disks = f(function(x)
        local out = {}
        for _, d in ipairs(x.disks or {}) do
            local m
            for _, p in ipairs(d.partitions or {}) do
                if not m or #p.mount_point < #m then m = p.mount_point end
            end
            if m then out[#out + 1] = { mount = m, percent = d.percent, used = d.used_bytes, total = d.total_bytes } end
        end
        table.sort(out, function(a, b)
            if (a.mount == "/") ~= (b.mount == "/") then return a.mount == "/" end
            return a.percent > b.percent
        end)
        return out
    end, {})
    for i = 1, 2 do
        local d = disks:map(function(l) return l[i] or false end)
        row("stats-disk" .. i, d:map(function(x)
            if not x then return i == 1 and "Disk" or "" end
            return "Disk  " .. K.short(x.mount, 10)
        end), d:map(function(x) return x and x.percent / 100 or 0 end),
            d:map(function(x) return x and pct(x.percent) or (i == 1 and "–" or "") end),
            d:map(function(x) return (x and x.percent >= 95) and "verm" or "pen" end),
            i > 1 and d:map(function(x) return x ~= false end) or nil)
    end

    local net = f(function(x)
        return string.format("↓ %s/s     ↑ %s/s", K.bytes(x.net_rx_bytes_sec), K.bytes(x.net_tx_bytes_sec))
    end, "")
    faces[#faces + 1] = K.text("Network", 40, y + 22, 19, { opacity = 0.88, width = 134 })
    faces[#faces + 1] = K.text(net, 40 + 144, y + 22, 18, { width = GW - 144, spacing = 0.3, opacity = 0.85 })
    faces[#faces + 1] = K.text(f(function() return "" end, "Reading…"), w / 2, 300, 20,
        { italic = true, align = "center", opacity = 0.6, width = 300 })

    local function key(k)
        if k.name == "BackSpace" then ctx.pop:set("qs"); return true end
        return false
    end
    local summary = cpu:map(function(v) return "processor " .. pct(v) end)
    return { open = open, blobs = blobs, letters = K.letters("stats", c, open, faces), hits = hits, key = key, card = c, summary = summary }
end

return M
