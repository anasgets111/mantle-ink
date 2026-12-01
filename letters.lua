-- Lettering on the ink, knocked out in the pen role (lib/palette.lua: day paper by day, night paper
-- by night): the window title (P052 italic), the launcher's search glyph, the status glyphs
-- (lib/glyphs.lua, the owner's picks) and the clock. One group per edge; a move fades the old group
-- out at its start and the new one in once the ink has arrived. Every colour fades with the
-- palette (Pal.fade), so the lettering turns with the ink.
local G = require("lib.geom")
local Gl = require("lib.glyphs")
local Pal = require("lib.palette")
local Gate = require("lib.gate")
local M = {}
M.SERIF = "P052"
-- The lettering's palette and its pen, shared with popups.lua. The pen and the glyphs' roles don't
-- depend on the settings' ink, so this is the plain palette.
M.pal = Pal.of()
M.PEN = Pal.role(M.pal, "pen")
local PEN, FADE = M.PEN, Pal.fade
-- The glyphs' colour entry: they fade with a palette turn and snap for their own reasons (critical
-- turning vermilion), as before.
M.GLYPH_FADE = Pal.entry()

-- The launcher's glyph: a lens and its handle, centred on its 30 px box.
local function search()
    return rect {
        width = 30, height = 30,
        children = {
            path { width = 30, height = 30, stroke = PEN, stroke_width = 2, animate = { stroke = FADE },
                commands = { { op = "A", points = { 13, 13, 7.2, 0, 360 } } } },
            path { width = 30, height = 30, stroke = PEN, stroke_width = 2.6, stroke_cap = "round", animate = { stroke = FADE },
                commands = { { op = "M", points = { 18.4, 18.4 } }, { op = "L", points = { 23.5, 23.5 } } } },
        },
    }
end
M.search = search

-- The status glyphs as the stroke shows them: volume, network, battery. `st` holds the states
-- (Gl.live()) and `beat` (a signal: each new value replays the battery's run-dry shiver).
function M.glyphs(st, dir)
    local o = { fade = M.GLYPH_FADE }
    local items = {
        Gl.volume(st.volume, M.pal, o), Gl.network(st.network, M.pal, o),
        Gl.battery(st.battery, M.pal, { fade = M.GLYPH_FADE, beat = st.beat }),
    }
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

-- A text centred on (x, y) in a fixed box, optionally turned, `align` within it. `opts.width` may
-- be a signal when `align` is "start".
local function centred(content, x, y, size, italic, rotate, scale, opts)
    opts = opts or {}
    local w, h = opts.width or 220, size * 1.6
    local left = opts.align == "start" and x or x - w / 2
    return rect {
        width = w, height = h, translate = { x = left, y = y - h / 2 },
        rotate = rotate or 0, origin = { x = 0.5, y = 0.5 }, scale = scale or 1, animate = { scale = TOUCH },
        children = { text { content = content, font = M.SERIF, italic = italic or false, font_size = size,
            letter_spacing = opts.spacing or 0.6, foreground = PEN, animate = { foreground = FADE }, width = w,
            text_align = opts.align or "center",
            elide = opts.elide or "none",
            align_v = "center", translate = { x = 0, y = size * M.OPTICAL } } },
    }
end

-- One edge's lettering group. `shown` is the edge's opacity target, `delay_ms` when it fades in;
-- `lead` (a signal, or nil) turns true once that wait is over (lib/gate.lua).
-- `fx` holds the hover signals of the clock, the search glyph and the status glyphs and whether
-- each is pressed, `title_x` and `title_w` (signals: where the title may start, after the workspace
-- beads, and its width), and `status` (the glyphs' states, as M.glyphs takes them).
local SHIFT = { duration = 420, easing = "in_out_cubic" }
function M.group(edge, F, W, H, shown, delay_ms, fx, lead)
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
        local g = M.glyphs(fx.status, L.glyphs.dir)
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
    -- Gated (lib/gate.lua): a hidden edge's group holds the window title, emoji and all.
    return rect(Gate.fade("letters-" .. edge, shown, {
        id = "letters-" .. edge, width = W, height = H, hittable = false,
        opacity = shown and 1 or 0,
        animate = { opacity = { duration = shown and 260 or 180, easing = shown and "out_quad" or "in_quad", delay = shown and delay_ms or 0 } },
        children = kids,
    }, lead))
end

return M
