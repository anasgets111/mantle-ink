-- Lettering on the ink, knocked out in paper colour: the window title (P052 italic), the
-- launcher's search glyph and the status glyphs drawn as paths, and the clock. One group per edge; a move fades the old group out at its
-- start and the new one in once the ink has arrived.
local G = require("lib.geom")
local M = {}
M.PAPER = "#f3eee3"
M.SERIF = "P052"
local PAPER = M.PAPER

-- Status glyphs, from the draft's paths scaled 1.2, each in its own small box.
local S = 1.2
local function pts(list)
    local o = {}
    for i, v in ipairs(list) do o[i] = v * S end
    return o
end

-- Each glyph's drawing sits high in its 30 px box; `translate` sets its visual centre on the box's
-- (measured on screen: the Wi-Fi arcs read 5 px above the speaker and battery).
local function speaker(level)
    return rect {
        width = 36, height = 30, translate = { x = 2, y = 1 }, -- the cone is the weight: centred by eye
        children = {
            path { width = 36, height = 30, fill = PAPER, stroke = PAPER, stroke_width = 1.4, stroke_join = "round",
                commands = {
                    { op = "M", points = pts { 0, 6 } }, { op = "L", points = pts { 6, 6 } }, { op = "L", points = pts { 13, 0 } },
                    { op = "L", points = pts { 13, 22 } }, { op = "L", points = pts { 6, 16 } }, { op = "L", points = pts { 0, 16 } },
                    { op = "Z", points = {} },
                } },
            path { width = 36, height = 30, stroke = PAPER, stroke_width = 2, stroke_cap = "round",
                opacity = level:map(function(v) return v > 0.05 and 1 or 0.25 end),
                commands = { { op = "M", points = pts { 19, 5 } }, { op = "Q", points = pts { 24, 12, 19, 19 } } } },
            path { width = 36, height = 30, stroke = PAPER, stroke_width = 2, stroke_cap = "round",
                opacity = level:map(function(v) return v > 0.5 and 0.7 or 0.15 end),
                commands = { { op = "M", points = pts { 24, 1 } }, { op = "Q", points = pts { 32, 12, 24, 23 } } } },
        },
    }
end

local function wifi(strength)
    return rect {
        width = 34, height = 30, translate = { x = 1.4, y = 3 },
        children = {
            path { width = 34, height = 30, fill = PAPER, commands = { { op = "A", points = { 13 * S, 19.6 * S, 1.9, 0, 360 } } } },
            path { width = 34, height = 30, stroke = PAPER, stroke_width = 2, stroke_cap = "round",
                opacity = strength:map(function(s) return s >= 2 and 1 or 0.25 end),
                commands = { { op = "M", points = pts { 6, 12 } }, { op = "Q", points = pts { 13, 5, 20, 12 } } } },
            path { width = 34, height = 30, stroke = PAPER, stroke_width = 2, stroke_cap = "round",
                opacity = strength:map(function(s) return s >= 3 and 0.75 or 0.2 end),
                commands = { { op = "M", points = pts { 0, 6 } }, { op = "Q", points = pts { 13, -6, 26, 6 } } } },
        },
    }
end

local function battery(level)
    return rect {
        width = 38, height = 30, translate = { x = 0, y = 2.5 },
        children = {
            rect { width = 26 * S, height = 15 * S, radius = 4 * S, border_width = 2, border_color = PAPER, translate = { x = 0, y = 3 } },
            rect { width = 2.5 * S, height = 5 * S, radius = 1, background = PAPER, translate = { x = 27 * S, y = 3 + 5 * S } },
            rect { height = 8 * S, radius = 2 * S, background = PAPER, translate = { x = 3.5 * S, y = 3 + 3.5 * S },
                width = level:map(function(v) return math.max(1, 19 * S * v) end) },
        },
    }
end

-- The launcher's glyph: a lens and its handle, centred on its 30 px box.
local function search()
    return rect {
        width = 30, height = 30,
        children = {
            path { width = 30, height = 30, stroke = PAPER, stroke_width = 2, commands = { { op = "A", points = { 13, 13, 7.2, 0, 360 } } } },
            path { width = 30, height = 30, stroke = PAPER, stroke_width = 2.6, stroke_cap = "round",
                commands = { { op = "M", points = { 18.4, 18.4 } }, { op = "L", points = { 23.5, 23.5 } } } },
        },
    }
end

M.speaker, M.wifi, M.battery, M.search = speaker, wifi, battery, search

function M.glyphs(F, dir)
    local items = { speaker(F.volume), wifi(F.net), battery(F.battery) }
    if dir == "column" then return column { spacing = 14, align_h = "center", children = items } end
    return row { spacing = 18, children = items }
end

-- How a control answers the pointer: a little larger under it, smaller while pressed.
local function touch(hov, pressed)
    if not hov then return 1 end
    return computed({ hov, pressed }, function(h, p) return p and 0.94 or (h and 1.06 or 1) end)
end
local TOUCH = { duration = 120, easing = "out_quad" }

-- A text node paints its lines from the top of its own box, so a lettering's text takes no
-- height: its line box (1.2 em) is centred in a fixed box instead. P052 sets its capitals and
-- figures from 0.11 to 0.8 em down that line box, centred 0.145 em above the box's middle, so the
-- text drops by OPTICAL em to put them on the anchor (inside the box, so a turned clock drops along
-- its own axis). Measured on screen.
M.OPTICAL = 0.145

-- A text centred on (x, y) in a fixed box, optionally turned, `align` within it.
local function centred(content, x, y, size, italic, rotate, scale, opts)
    opts = opts or {}
    local w, h = opts.width or 220, size * 1.6
    local left = opts.align == "start" and x or x - w / 2
    return rect {
        width = w, height = h, translate = { x = left, y = y - h / 2 },
        rotate = rotate or 0, origin = { x = 0.5, y = 0.5 }, scale = scale or 1, animate = { scale = TOUCH },
        children = { text { content = content, font = M.SERIF, italic = italic or false, font_size = size,
            letter_spacing = opts.spacing or 0.6, foreground = PAPER, width = w, text_align = opts.align or "center",
            elide = opts.elide or "none",
            align_v = "center", translate = { x = 0, y = size * M.OPTICAL } } },
    }
end

-- One edge's lettering group. `shown` is the edge's opacity target, `delay_ms` when it fades in.
-- `fx` holds the hover signals of the clock, the search glyph and the status glyphs and whether
-- each is pressed, and `title_x` (a signal: where the title may start, after the workspace beads)
-- with `title_w`, its width.
local SHIFT = { duration = 420, easing = "in_out_cubic" }
function M.group(edge, F, W, H, shown, delay_ms, fx)
    fx = fx or {}
    local L = G.letters(edge, W, H)
    local kids = {}
    if L.title then
        local t = centred(F.title, L.title.x, L.title.y, L.title.size, true, 0, 1,
            { width = fx.title_w or 900, align = "start", spacing = 0.4, elide = "end" })
        if fx.title_x then
            t = rect { width = 0, height = 0, animate = { translate = SHIFT }, children = { t },
                translate = fx.title_x:map(function(x) return { x = x - L.title.x, y = 0 } end) }
        end
        kids[#kids + 1] = t
    end
    if L.search then
        kids[#kids + 1] = rect { translate = { x = L.search.x - 15, y = L.search.y - 15 }, width = 30, height = 30,
            children = { search() }, scale = touch(fx.search_hover, fx.search_pressed), origin = { x = 0.5, y = 0.5 },
            animate = { scale = TOUCH } }
    end
    if L.glyphs then
        local g = M.glyphs(F, L.glyphs.dir)
        local sc = touch(fx.glyphs_hover, fx.glyphs_pressed)
        if L.glyphs.dir == "column" then
            kids[#kids + 1] = rect { translate = { x = L.glyphs.x - 19, y = L.glyphs.y }, width = 38, height = 118, children = { g },
                scale = sc, origin = { x = 0.5, y = 0.5 }, animate = { scale = TOUCH } }
        else
            kids[#kids + 1] = rect { translate = { x = L.glyphs.x, y = L.glyphs.y - 15 }, width = 144, height = 30, children = { g },
                scale = sc, origin = { x = 0.5, y = 0.5 }, animate = { scale = TOUCH } }
        end
    end
    kids[#kids + 1] = centred(F.clock, L.clock.x, L.clock.y, L.clock.size, false, L.clock.rotate,
        touch(fx.clock_hover, fx.clock_pressed))
    return rect {
        id = "letters-" .. edge, width = W, height = H, hittable = false,
        opacity = shown and 1 or 0,
        animate = { opacity = { duration = shown and 260 or 180, easing = shown and "out_quad" or "in_quad", delay = shown and delay_ms or 0 } },
        children = kids,
    }
end

return M
