-- What the settings cards share (cards/qs.lua, wifi.lua, bluetooth.lua, audio.lua, ask.lua): the
-- card itself blooming from the status glyphs, its lettering layer, a title with a way back to
-- quick settings, a faint line, an echo that shows a change before the machine reports it, and
-- short names.
--
-- Colours: the controls (lib/controls.lua) and the card's lettering take `K.pal`, which is
-- `Pal.mid`: their colours carry no animate entry, so they turn half way through a palette fade,
-- where the card and the pen meet in one grey and a snap shows least.
local G = require("lib.geom")
local Pal = require("lib.palette")
local Pen = require("lib.pen")
local C = require("lib.controls")
local P = require("popups")
local Act = require("lib.act")
local K = {}

K.pal = Pal.mid

-- One card: its rect (lib/geom.lua's card on the stroke at `ctx.anchor`), whether it is open, and
-- its blobs for the goo group (popups.lua's bloom). Every card of the family hangs from the same
-- neck, so going from one to another dries one back while the next squeezes out.
function K.card(ctx, name, w, h)
    local c = G.card(ctx.edge, ctx.anchor[1], ctx.anchor[2], w, h, ctx.W, ctx.H, 0.8)
    local open = ctx.pop:map(function(p) return p == name end)
    return c, open, P.bloom(name, c, open, ctx.fill, ctx.seen)
end

-- A card hanging from a mark of its own on the stroke (marks.lua's `anchor`: a signal of { x, y },
-- or false while the mark isn't shown); from the glyphs' neck (`ctx.anchor`) while it isn't. The
-- rect is a signal: the faces and hits go in `K.letters_at` and `K.hits_at`, which follow it.
function K.card_at(ctx, name, w, h, mark)
    local c = mark:map(function(m)
        local ax, ay = ctx.anchor[1], ctx.anchor[2]
        if m then ax, ay = math.floor(m.x + 0.5), math.floor(m.y + 0.5) end
        return G.card(ctx.edge, ax, ay, w, h, ctx.W, ctx.H, 0.8)
    end)
    local open = ctx.pop:map(function(p) return p == name end)
    return c, open, P.bloom(name, c, open, ctx.fill, ctx.seen)
end

-- The faces of a `K.card_at` card, as K.letters'.
function K.letters_at(name, c, open, faces)
    return P.letters(name, open, { rect { width = 0, height = 0, translate = c:map(function(v) return { x = v.x, y = v.y } end),
        hittable = false, children = faces } })
end

-- The hit areas of a `K.card_at` card (built with `at = { x = 0, y = 0 }`), as one node following
-- it; the first swallows a click on the card between its controls.
function K.hits_at(c, open, w, h, hits)
    local kids = { rect { width = w, height = h, visible = open, on_click = function() end, on_wheel = function() end } }
    for _, x in ipairs(hits) do kids[#kids + 1] = x end
    return rect { width = 0, height = 0, translate = c:map(function(v) return { x = v.x, y = v.y } end), visible = open,
        children = kids }
end

-- The card's faces as one lettering node: lands once the ink has spread, leaves as it dries.
-- `name`: the card's (its gate's, popups.lua's P.letters).
function K.letters(name, c, open, faces)
    return P.letters(name, open, { rect { width = c.w, height = c.h, translate = { x = c.x, y = c.y }, hittable = false,
        children = faces } })
end

-- A title in the pen, italic, its capitals centred on y.
function K.title(content, x, y, size, o)
    o = o or {}
    o.italic = true
    o.width = o.width or 300
    return Pen.label(K.pal, content, x, y, size or 30, o)
end

-- Small lettering: a status line or a section's name.
function K.text(content, x, y, size, o)
    o = o or {}
    return Pen.label(K.pal, content, x, y, size or 17, o)
end

-- A faint ruled line across the card, from x0 to x1 at y.
function K.rule(x0, x1, y)
    return Pen.stroke(K.pal, x1 + 4, y + 4, Pen.rule(x0, x1, y), { stroke_width = 1.2, opacity = 0.22,
        taper_start = 24, taper_end = 40 })
end

-- The way back to quick settings: an italic ‹ before the title. Returns face, hits.
function K.back(ctx, id, open, at)
    return C.button { id = id, pal = K.pal, text = "‹", size = 32, name = "Back to settings",
        box = { x = 6, y = 34, w = 40, h = 44 }, at = at, visible = open,
        on_click = function() ctx.pop:set("qs") end }
end

-- The card's own hit area, first among its hits: it swallows a click on the card between the
-- controls, so only a click outside reaches the shell's catcher and closes it.
function K.swallow(c, open)
    return rect { width = c.w, height = c.h, translate = { x = c.x, y = c.y }, visible = open,
        on_click = function() end, on_wheel = function() end }
end

-- Collects faces and hits from controls: `add(face, hits)`.
function K.collector()
    local faces, hits = {}, {}
    return faces, hits, function(f, h)
        if f then faces[#faces + 1] = f end
        for _, n in ipairs(h or {}) do hits[#hits + 1] = n end
    end
end

-- A face shown only while `cond` holds (its hit areas take `visible` themselves).
function K.when(cond, node)
    return rect { width = 1, height = 1, hittable = false, opacity = cond:map(function(v) return v and 1 or 0 end),
        visible = cond, children = { node } }
end

-- Both signals true.
function K.both(a, b) return computed({ a, b }, function(x, y) return x == true and y == true end) end

-- An echo: what the control shows is the value it last set, for `hold` ms, then the machine's own
-- reading again. Writes are paced to one per `every` ms (the last value wins), so a drag doesn't
-- flood PipeWire or the dry log. Under INK_DRY nothing changes, so the value springs back after the
-- hold. `name` names the state (a reload keeps the echo and clears it again).
-- Returns the shown value and a setter.
function K.echo(name, sig, write, o)
    o = o or {}
    local hold, every = o.hold or 1400, o.every or 0
    ---@type StateSignal<{ v: any }|false>
    local loc = state("echo_" .. name, false)
    local shown = computed({ sig, loc }, function(s, l)
        if type(l) == "table" then return l.v end
        return s
    end)
    local pending, waiting, gen = nil, false, 0
    local function flush()
        waiting = false
        if pending ~= nil then
            local v = pending
            pending = nil
            write(v)
        end
    end
    local function release(g) timer(hold, function() if g == gen then loc:set(false) end end) end
    if type(loc:get()) == "table" then release(gen) end
    local function set(v)
        loc:set({ v = v })
        gen = gen + 1
        release(gen)
        if every <= 0 then write(v); return end
        pending = v
        if not waiting then waiting = true; timer(every, flush) end
    end
    return shown, set
end

-- Stand-in items for a dry shell (`mantle set cards_fake true`): a bed's machine may have one
-- network, no Bluetooth device and no VPN, and under INK_DRY nothing can change that. `K.feed(cap,
-- fake)` is the capability's payload (false before its first push), or `fake(payload)` while the
-- stand-ins are on in a dry shell. Ignored outside INK_DRY.
K.fake = state("cards_fake", false)
function K.feed(cap, fake)
    local raw = cap:map(function(x) return x end, false)
    return computed({ raw, K.fake }, function(x, f)
        if Act.dry and f == true then return fake(x or {}) end
        return x
    end)
end

-- `sig:map(f)` over a payload that may be false: `d` until there is one, and where `f` gives nil.
function K.over(sig, f, d)
    return sig:map(function(x)
        if not x then return d end
        local v = f(x)
        if v == nil then return d end
        return v
    end)
end

-- A name cut to about `n` characters (UTF-8 safe), with an ellipsis.
function K.short(s, n)
    s = tostring(s or "")
    local len = utf8.len(s)
    if not len then return s:sub(1, n) end
    if len <= n then return s end
    return s:sub(1, (utf8.offset(s, n) or (#s + 1)) - 1):gsub("%s+$", "") .. "…"
end

-- A reading with the slider's look and no handle: a faint pen track and the value as a solid stroke
-- along it, with an optional label at the left and a figure at the right. It takes no pointer.
-- `o`: id (seeds the hand), value (0..1 signal), label, figure (string signal), box { x, y, w, h },
-- label_w (124), size (19), role (a signal of the stroke's role, default "pen": "verm" warns).
-- The solid stroke's taper ends on the track's level lead-in (lib/pen.lua's note).
function K.gauge(o)
    local b = o.box
    local label_w = o.label and (o.label_w or 124) or 0
    local X0, X1 = label_w + 10, b.w - (o.figure and 70 or 10)
    local cy = b.h / 2
    local cmds = Pen.track(X0, X1, cy, Pen.seed(o.id), 1.6, 24)
    local v = computed({ o.value }, function(x) return Pen.clamp(tonumber(x) or 0, 0, 1) end)
    local role = o.role or "pen"
    local colour = computed({ K.pal, role }, function(p, r) return p[r] or p.pen end)
    local kids = {
        Pen.stroke(K.pal, b.w, b.h, cmds, { stroke_width = 1.5, opacity = 0.3 }),
        Pen.stroke(K.pal, b.w, b.h, cmds, { stroke_width = 3.2, taper_start = 14, trim_end = v, stroke = colour,
            animate = { trim_end = Pen.ease(420, "out_cubic") } }),
    }
    if o.label then
        kids[#kids + 1] = Pen.label(K.pal, o.label, 0, cy, o.size or 19, { width = label_w, opacity = 0.88 })
    end
    if o.figure then
        kids[#kids + 1] = Pen.label(K.pal, o.figure, b.w, cy, 17, { align = "end", width = 68, spacing = 0.4, opacity = 0.7 })
    end
    return rect { width = b.w, height = b.h, translate = { x = b.x, y = b.y }, hittable = false, children = kids }
end

-- "12:04", or "yesterday 12:04", or "3 Mar" for unix seconds `t`, against unix seconds `now`.
function K.when_at(t, now)
    if not t then return "" end
    local d, today = os.date("*t", t), os.date("*t", now or os.time())
    if d.year == today.year and d.yday == today.yday then return os.date("%H:%M", t) end
    if d.year == today.year and d.yday == today.yday - 1 then return "yesterday " .. os.date("%H:%M", t) end
    return d.day .. os.date(" %b", t)
end

-- Bytes as "340 MB", "1.2 GB", "12 kB" (powers of 1000).
function K.bytes(n)
    n = tonumber(n) or 0
    local units = { "B", "kB", "MB", "GB", "TB" }
    local i = 1
    while n >= 1000 and i < #units do n, i = n / 1000, i + 1 end
    if i == 1 or n >= 100 then return string.format("%d %s", math.floor(n + 0.5), units[i]) end
    return string.format("%.1f %s", n, units[i])
end

-- The first entry of `list` matching `pred`, and its index.
function K.find(list, pred)
    for i, v in ipairs(list or {}) do if pred(v) then return v, i end end
end

return K
