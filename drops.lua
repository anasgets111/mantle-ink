-- The workspaces on the stroke (DESIGN.md: option C, then model B on 2026-12-01; rigs/drops).
--
-- At rest a bead for each workspace with windows, the active one and urgent ones, tucked into the
-- stroke, and after them a faint ⊕ that goes to the first empty workspace. Pointing at the beads
-- unfolds every workspace (ws.lua's `items`): the hidden beads slide out as rings, each bead's name
-- comes into the stroke under its mark, and the bead under the pointer drips its drop, which spreads
-- into a pill holding its windows as one-ink app icons. Click an icon to focus that window; drag it
-- onto another bead or the ⊕ to move the window there. Moving away folds everything back. After a
-- workspace switch the rest beads drip their small drops for a moment, as before.
--
-- A bead is a swell of the stroke, a paper mark knocked out of it as the lettering is: a dot where
-- windows are, a ring where none are, larger on the active bead, which a bigger swell gliding along
-- the stroke also marks. An urgent workspace's bead, drop and swell turn vermilion, so an alert shows
-- while everything is folded.
--
-- Every edge gets its own layer (`beads-<edge>`, `marks-<edge>`), keyed lists over `ws.items` in the
-- rigs/list pattern: an item root at the bead's centre with an eased translate, so beads slide when a
-- workspace comes or goes or the run unfolds; children that bloom, leave and drip by eased scale, in
-- item space, so a reorder or a count change never replays them. `live` (a signal) says the beads
-- are out of the stroke on that edge. An edge move (shell.lua) keeps the beads out of its keyframes:
-- the old edge's layer folds into the stroke as the move starts, the new edge's blooms once the
-- stroke has arrived; nothing unfolds while it moves (the hit areas wait for `live`).
local G = require("lib.geom")
local Pal = require("lib.palette")
local Ic = require("lib.icons")
local Gate = require("lib.gate")
local Lt = require("letters")
local WS = require("ws")
local Dock = require("dock")
local M = {}

local MOVE = { duration = 420, easing = "in_out_cubic" } -- a bead sliding to a new slot
-- A bead turning urgent or a mark filling takes 360 ms; a palette turn takes the stroke's fade, so
-- the beads turn with the stroke.
local COLOUR = Pal.entry({ duration = 360, easing = "in_out_sine" })
local HIDE = 0.01 -- a bead's scale while folded: under the blur it leaves nothing
local TOUCH = { duration = 140, easing = "out_quad" }

-- A bead's bloom out of the stroke (staggered along it), its leave, and its fold for a move.
local function bloom(slot) return { duration = 520, easing = "out_back", delay = slot * 28, from = HIDE } end
local LEAVE = { duration = WS.LEAVE_MS, easing = "in_cubic", from = HIDE }
local DEPART = { duration = 220, easing = "in_cubic", from = HIDE }
local UNFOLD = { duration = 380, easing = "out_back" }

-- A drop drips out (staggered) and folds back into its bead at FOLD of its size.
local FOLD = 0.15
local function drip(slot) return { duration = 340, easing = "out_back", delay = slot * 28 } end
local DRY = { duration = 260, easing = "in_cubic" }

-- The open drop (the bead the pointer last rested on while unfolded, if it has windows) and a press
-- on one of its icons. Named states, so a reload keeps them.
M.open = state("ws_open", "")
local icon_press = state("ws_icon_press", 0)
local by_ptr = state("drops_by_ptr", false)

local function key(e) return e.k end
local function pill(r, fill, extra)
    local n = { width = r.w, height = r.h, translate = { x = r.x, y = r.y }, radius = 8192, background = fill,
        animate = { width = MOVE, height = MOVE, translate = MOVE, background = COLOUR } }
    for k, v in pairs(extra or {}) do n[k] = v end
    return rect(n)
end

-- Where entry e's bead sits on `edge`, in frame pixels, and its small drop relative to it.
local function place(edge, e, W, H)
    local x, y = G.bead(edge, e.slot, e.n, W, H)
    local _, _, th = G.inward(edge)
    local bw, bh = G.box(edge, G.BEAD.along, th + G.BEAD.proud)
    local dx, dy, r, nw = G.drop(edge, e.slot, e.n, e.act, W, H)
    return { x = x, y = y, bw = bw, bh = bh, ox = dx - x, oy = dy - y, r = r, nw = nw }
end

-- The neck from the bead (the origin) to a body whose near side is `near` px off the centre line.
local function neck_rect(edge, near, nw)
    if edge == "left" then return { x = 0, y = -nw / 2, w = near + 2, h = nw } end
    if edge == "bottom" then return { x = -nw / 2, y = -near - 2, w = nw, h = near + 2 } end
    return { x = -nw / 2, y = 0, w = nw, h = near + 2 }
end

-- Entry e's drop: "small" (the drip after a switch: a drop holding its paper mark), "pill" (opened by
-- the pointer: its windows' icons) or "none" (folded into the bead).
local function mode_of(e, out, open, ptr)
    if e.phase ~= "in" or not e.vis then return "none" end
    if e.unf then return (open == e.k and #e.wins > 0) and "pill" or "none" end
    return (out and not ptr) and "small" or "none"
end

-- The drop's neck and body relative to the bead, for each mode; `inflate` draws them fatter (the
-- paper collar under the ink).
local function drop_shape(edge, e, p, W, H, mode, inflate)
    if mode == "pill" then
        local q = G.pill(edge, e.slot, e.n, #e.wins, W, H)
        local nk = neck_rect(edge, q.near + 4, G.PILL.neck + 2 * inflate)
        return nk, { x = q.x - p.x - q.w / 2 - inflate, y = q.y - p.y - q.h / 2 - inflate, w = q.w + 2 * inflate, h = q.h + 2 * inflate }
    end
    local r, nw = p.r + inflate, p.nw + 2 * inflate
    local near = math.abs(p.ox ~= 0 and p.ox or p.oy)
    return neck_rect(edge, near, nw), { x = p.ox - r, y = p.oy - r, w = 2 * r, h = 2 * r }
end

local function drop_node(edge, e, p, W, H, fill, mode, inflate)
    inflate = inflate or 0
    local shape = mode:map(function(m) return { m, drop_shape(edge, e, p, W, H, m == "none" and "small" or m, inflate) } end)
    local nk = shape:map(function(s) return s[2] end)
    local body = shape:map(function(s) return s[3] end)
    local function node(r)
        return rect { width = r:map(function(v) return v.w end), height = r:map(function(v) return v.h end),
            translate = r:map(function(v) return { x = v.x, y = v.y } end), radius = 8192, background = fill,
            animate = { width = MOVE, height = MOVE, translate = MOVE, background = COLOUR } }
    end
    return rect {
        width = 0, height = 0, origin = { x = 0.5, y = 0.5 },
        scale = mode:map(function(m) return m ~= "none" and 1 or FOLD end),
        opacity = mode:map(function(m) return m ~= "none" and 1 or 0 end),
        animate = mode:map(function(m)
            if m ~= "none" then return { scale = drip(m == "small" and e.slot or 0), opacity = { duration = 1 } } end
            return { scale = DRY, opacity = { duration = 1, delay = 260 } }
        end),
        children = { node(nk), node(body) },
    }
end

-- The ink of `edge`'s workspaces, for the goo: beads, their drops and the active swell.
-- o: { W, H, pal (palette signal), live (signal: beads out of the stroke), out (signal: drops out),
-- visible }
function M.ink(edge, o)
    local W, H, pal, live, out = o.W, o.H, o.pal, o.live, o.out
    local target = WS.drag:map(function(d) return (d and d.moved and d.target) or "" end)
    local beads = list {
        items = WS.items, key = key,
        each = function(e)
            local p = place(edge, e, W, H)
            local fill = pal:map(function(c) return e.urg and c.verm or c.fill end)
            local up = computed({ live, target }, function(l, t)
                if not (l and e.vis) then return HIDE end
                return t == e.k and 1.22 or 1
            end)
            local mode = computed({ out, M.open, by_ptr }, function(v, op, bp) return mode_of(e, v, op, bp) end)
            return rect {
                width = 0, height = 0, translate = { x = p.x, y = p.y }, animate = { translate = MOVE },
                children = {
                    rect {
                        width = 0, height = 0, origin = { x = 0.5, y = 0.5 },
                        scale = up,
                        animate = live:map(function(l)
                            if not l then return { scale = DEPART } end
                            if e.phase ~= "in" then return { scale = LEAVE } end
                            return { scale = e.rest and bloom(e.slot) or UNFOLD }
                        end),
                        children = { pill({ x = -p.bw / 2, y = -p.bh / 2, w = p.bw, h = p.bh }, fill) },
                    },
                    drop_node(edge, e, p, W, H, fill, mode),
                },
            }
        end,
    }
    -- The active swell, gliding to the active slot.
    local _, _, th = G.inward(edge)
    local aw, ah = G.box(edge, G.BEAD.act_along, th + G.BEAD.act_proud)
    local act = WS.items:map(function(s)
        for _, e in ipairs(s) do if e.phase == "in" and e.act then return e end end
        return false
    end)
    -- With no active workspace it folds where it last was.
    local last = { x = -aw, y = -ah }
    local swell = rect {
        width = aw, height = ah, radius = 8192, origin = { x = 0.5, y = 0.5 },
        background = computed({ act, pal }, function(a, c) return (a and a.urg) and c.verm or c.fill end),
        translate = act:map(function(a)
            if a then
                local x, y = G.bead(edge, a.slot, a.n, W, H)
                last = { x = x - aw / 2, y = y - ah / 2 }
            end
            return last
        end),
        scale = computed({ act, live }, function(a, l) return (a and l) and 1 or HIDE end),
        animate = computed({ live, COLOUR }, function(l, colour)
            return { translate = MOVE, background = colour, scale = l and bloom(0) or DEPART }
        end),
    }
    return rect { id = "beads-" .. edge, width = W, height = H, visible = o.visible, children = { beads, swell } }
end

-- The paper collar under the drops: the same drops 2.5 px fatter in paper, in a goo pass of its
-- own under the ink, so a drop over a dark window keeps its edge (rigs/drops, B and C).
M.COLLAR = 2.5
function M.collar(edge, o)
    local W, H, pal, out = o.W, o.H, o.pal, o.out
    local paper = pal:map(function(c) return c.paper end)
    return list {
        items = WS.items, key = key,
        each = function(e)
            local p = place(edge, e, W, H)
            local mode = computed({ out, M.open, by_ptr }, function(v, op, bp) return mode_of(e, v, op, bp) end)
            return rect {
                width = 0, height = 0, translate = { x = p.x, y = p.y }, animate = { translate = MOVE },
                children = { drop_node(edge, e, p, W, H, paper, mode, M.COLLAR) },
            }
        end,
    }
end

-- ---------------------------------------------------------------------------------------------
-- The paper marks, outside the goo: one in each bead (raised while its name shows under it), one in
-- each small drop, the names, the ⊕ and the open drop's icons.

M.DOT, M.RING, M.ACT_DOT, M.ACT_RING = 10, 9, 14, 14 -- on a bead, px
M.DROP_DOT, M.DROP_RING = 0.68, 0.62 -- in a drop, of its radius, as a diameter
M.LIFT, M.NAME_AT, M.NAME_SIZE, M.NAME_W = 7, 9, 13, 42 -- unfolded: the mark rises, the name sits under it
local function mark(d, filled, big, pen, clear)
    return rect {
        width = d, height = d, translate = { x = -d / 2, y = -d / 2 }, radius = 8192,
        background = filled and pen or clear,
        border_width = filled and 0 or (big and 2 or 1.6), border_color = pen,
        animate = { width = MOVE, height = MOVE, translate = MOVE, background = COLOUR, border_color = COLOUR },
    }
end

-- An app with no icon: its initial, in a pen ring (as the old strip drew it).
local function initial(name, size, role)
    local s = tostring(name or "?")
    local ch = s:match("[%z\1-\127\194-\244][\128-\191]*") or "?"
    local col = Pal.role(Lt.pal, role)
    return rect { width = size, height = size, hittable = false, children = {
        rect { width = size - 2, height = size - 2, translate = { x = 1, y = 1 }, radius = 8192,
            border_width = 1.6, border_color = col, animate = { border_color = Lt.GLYPH_FADE } },
        rect { width = size, height = size * 1.5, translate = { x = 0, y = -size * 0.25 }, children = {
            text { content = ch:upper(), font = Lt.SERIF, font_size = size * 0.58, foreground = col, width = size,
                text_align = "center", align_v = "center", animate = { foreground = Lt.GLYPH_FADE },
                translate = { x = 0, y = size * 0.58 * Lt.OPTICAL } } } },
    } }
end

-- The open drop: its entry and the cells it shows, { k (list key), win, app, x, y, i, more } in frame
-- px, as one signal per edge.
local cells_by = {}
local function cells(edge, W, H)
    if cells_by[edge] then return cells_by[edge] end
    cells_by[edge] = computed({ WS.items, M.open, mantle.windows, mantle.applications }, function(s, op, ws)
        local e = nil
        for _, x in ipairs(s or {}) do if x.k == op and x.unf and x.vis and #x.wins > 0 then e = x end end
        if not e then return { e = false, list = {} } end
        local q = G.pill(edge, e.slot, e.n, #e.wins, W, H)
        local out = {}
        local cap = G.PILL.cols * G.PILL.rows
        local byid = {}
        for _, w in ipairs((type(ws) == "table" and ws.windows) or {}) do byid[w.id] = w end
        local wins = {}
        for _, id in ipairs(e.wins) do
            local w = byid[id] or { id = id }
            wins[#wins + 1] = { id = id, app_id = w.app_id or "", title = w.title or "", focused = w.focused == true, urgent = w.urgent == true }
        end
        for i, w in ipairs(wins) do
            if i > q.cells then break end
            local cx, cy = q.cell(i)
            local more = (#e.wins > cap and i == q.cells) and (#e.wins - q.cells + 1) or nil
            out[#out + 1] = { k = "w" .. tostring(w.id), win = w, app = Dock.app_of(w), x = cx, y = cy, i = i, more = more,
                ws = e.k, ws_id = e.id }
        end
        return { e = e, q = q, list = out }
    end, { e = false, list = {} })
    return cells_by[edge]
end
M.cells = cells

-- The ⊕: a pen ring with a plus, faint until the pointer or a dragged window is on it.
local function plus_mark(pen, lit)
    local D = 17
    return rect { width = 0, height = 0, origin = { x = 0.5, y = 0.5 },
        scale = lit:map(function(l) return l == 2 and 1.25 or 1 end), opacity = lit:map(function(l) return l > 0 and 1 or 0.45 end),
        animate = { scale = TOUCH, opacity = TOUCH },
        children = {
            rect { width = D, height = D, translate = { x = -D / 2, y = -D / 2 }, radius = 8192, border_width = 1.8,
                border_color = pen, animate = { border_color = COLOUR } },
            rect { width = 9, height = 1.8, translate = { x = -4.5, y = -0.9 }, background = pen, animate = { background = COLOUR } },
            rect { width = 1.8, height = 9, translate = { x = -0.9, y = -4.5 }, background = pen, animate = { background = COLOUR } },
        } }
end

function M.marks(edge, o)
    local W, H, pal, live, out = o.W, o.H, o.pal, o.live, o.out
    local pen = pal:map(function(c) return c.pen end)
    local clear = pal:map(function(c) return c.pen .. "00" end)
    local unf = computed({ WS.unfold, live }, function(u, l) return u and l end)
    local beads = list {
        items = WS.items, key = key,
        each = function(e)
            local p = place(edge, e, W, H)
            local filled = e.pop or e.urg
            local bd = e.act and (filled and M.ACT_DOT or M.ACT_RING) or (filled and M.DOT or M.RING)
            local dd = math.floor(p.r * (filled and M.DROP_DOT or M.DROP_RING) * 2 + 0.5) / 2
            local here = e.phase == "in" and e.vis
            local small = computed({ out, by_ptr }, function(v, bp) return v and here and not e.unf and not bp end)
            return rect {
                width = 0, height = 0, translate = { x = p.x, y = p.y }, animate = { translate = MOVE },
                children = {
                    rect {
                        width = 0, height = 0, opacity = live:map(function(l) return (l and here) and 1 or 0 end),
                        translate = { x = 0, y = e.unf and -M.LIFT or 0 },
                        animate = live:map(function(l)
                            return { translate = MOVE, opacity = (l and here) and { duration = 220, delay = e.rest and (260 + e.slot * 28) or 160, from = 0 }
                                or { duration = 80, from = 0 } }
                        end),
                        children = { mark(bd, filled, e.act, pen, clear) },
                    },
                    rect {
                        width = 0, height = 0, translate = { x = p.ox, y = p.oy },
                        opacity = small:map(function(v) return v and 1 or 0 end),
                        animate = small:map(function(v)
                            return { translate = MOVE,
                                opacity = v and { duration = 140, delay = e.slot * 28 + 230, from = 0 } or { duration = 80, from = 0 } }
                        end),
                        children = { mark(dd, filled, e.act, pen, clear) },
                    },
                },
            }
        end,
    }
    -- The names, under the raised marks while unfolded. Gated (lib/gate.lua): a workspace's name is
    -- outside text, and a faded emoji would stay over the stroke.
    local names = rect(Gate.fade("ws-names-" .. edge, unf, {
        width = W, height = H, hittable = false,
        opacity = unf:map(function(u) return u and 1 or 0 end),
        animate = unf:map(function(u) return { opacity = u and { duration = 200, delay = 120 } or { duration = 90 } } end),
        children = { list {
            items = WS.items, key = key,
            each = function(e)
                local p = place(edge, e, W, H)
                local nw, sz = M.NAME_W, M.NAME_SIZE
                -- A 0 x 0 item (a list stacks its items), the name's box placed inside it.
                return rect {
                    width = 0, height = 0, translate = { x = p.x, y = p.y }, animate = { translate = MOVE, opacity = TOUCH },
                    opacity = (e.vis and e.unf) and 1 or 0, hittable = false,
                    children = { rect { width = nw, height = sz * 1.6, translate = { x = -nw / 2, y = M.NAME_AT - sz * 0.8 }, hittable = false,
                        children = { text { content = e.label, font = Lt.SERIF, italic = true, font_size = sz, letter_spacing = 0.2,
                            foreground = Lt.PEN, animate = { foreground = Pal.fade }, width = nw,
                            text_align = "center", align_v = "center", elide = "end", translate = { x = 0, y = sz * Lt.OPTICAL } } } } },
                }
            end,
        } },
    }))
    -- The ⊕ after the last bead: lit (1) under the pointer, more (2) under a dragged window.
    -- Unfolded it rises with the marks, one more bead in their row.
    local plus_at = computed({ WS.cur_n, unf }, function(n, u)
        local x, y = G.bead(edge, n - 1, n, W, H)
        return { x = x, y = y - (u and M.LIFT or 0) }
    end)
    local lit = computed({ hover("ws-plus"), WS.drag }, function(h, d)
        if d and d.moved then return d.target == "plus" and 2 or 0 end
        return h and 1 or 0
    end)
    local plus = rect { width = 0, height = 0, translate = plus_at, animate = { translate = MOVE },
        opacity = live:map(function(l) return l and 1 or 0 end),
        children = { plus_mark(pen, lit) } }
    -- The open drop's icons: one per window, a dash under the focused one; vermilion while urgent.
    local dragging = WS.drag:map(function(d) return (d and d.moved) and d.win or false end)
    local icons = rect {
        width = W, height = H, hittable = false,
        opacity = unf:map(function(u) return u and 1 or 0 end), animate = { opacity = TOUCH },
        children = { list {
            items = cells(edge, W, H):map(function(c) return c.list end), key = function(c) return c.k end,
            each = function(c)
                local S = G.PILL.icon
                local role = c.win.urgent and "verm" or "pen"
                local glyph
                if c.more then
                    glyph = rect { width = S, height = S, hittable = false, children = { rect { width = S, height = S * 1.5,
                        translate = { x = 0, y = -S * 0.25 }, children = { text { content = "+" .. c.more, font = Lt.SERIF, italic = true,
                            font_size = 15, foreground = Lt.PEN, animate = { foreground = Pal.fade }, width = S, text_align = "center",
                            align_v = "center", translate = { x = 0, y = 15 * Lt.OPTICAL } } } } } }
                else
                    glyph = c.app.icon and Ic.ink(c.app.icon, S, role) or initial(c.app.name, S, role)
                end
                local hov = hover("ws-icon-" .. c.i)
                local kids = {
                    rect { width = S, height = S, translate = { x = -S / 2, y = -S / 2 - 2 }, origin = { x = 0.5, y = 0.5 },
                        scale = computed({ hov, icon_press }, function(h, pr) return pr == c.i and 0.92 or (h and 1.08 or 1) end),
                        animate = { scale = TOUCH }, children = { glyph } },
                }
                if c.win.focused then
                    kids[#kids + 1] = rect { width = 10, height = 2.5, radius = 8192, translate = { x = -5, y = 13 },
                        background = Pal.role(Lt.pal, role), animate = { background = Lt.GLYPH_FADE } }
                end
                return rect {
                    width = 0, height = 0, translate = { x = c.x, y = c.y }, hittable = false,
                    opacity = dragging:map(function(d) return d == c.win.id and 0.3 or 1 end),
                    animate = { translate = MOVE, opacity = { duration = 200, easing = "out_quad", delay = 120, from = 0 },
                        exit = { duration = 120, easing = "in_quad", opacity = 0 } },
                    children = kids,
                }
            end,
        } },
    }
    return rect { id = "marks-" .. edge, width = W, height = H, hittable = false, visible = o.visible,
        children = { beads, names, plus, icons } }
end

-- ---------------------------------------------------------------------------------------------
-- Dragging a window from the open drop: a drop of ink carries its icon under the pointer; the bead
-- or the ⊕ under it swells; on release over one, the window moves there (niri keeps the focus).
-- The drag state lives in ws.lua (`WS.drag`), since it holds the run unfolded.

-- What lies at frame point (x, y) on `edge`: a visible bead's key, "plus" or "". The beads' hit
-- areas, deepened across to the band, so a release just past the stroke still lands.
local function target_at(edge, x, y, gap, W, H)
    local items, n = WS.items:get() or {}, WS.cur_n:get() or 1
    local deep = G.RESERVE[edge] + gap
    local function inside(r)
        local _, _, th = G.inward(edge)
        if edge == "left" then return x >= 0 and x <= deep and y >= r.y and y <= r.y + r.h end
        if edge == "top" then return y >= 0 and y <= deep and x >= r.x and x <= r.x + r.w end
        local b = G.stroke("bottom", W, H, n)
        return y >= H - deep and y <= b.y + b.h + th and x >= r.x and x <= r.x + r.w
    end
    if inside(G.bead_hit(edge, n - 1, n, W, H)) then return "plus" end
    for _, e in ipairs(items) do
        if e.vis and e.phase == "in" and inside(G.bead_hit(edge, e.slot, e.n, W, H)) then return e.k end
    end
    return ""
end

-- The carried drop's ink, collar and icon, for the goo, the collar's goo and the lettering.
function M.drag_layers(o)
    local d = WS.drag
    local at = d:map(function(v) return v and { x = v.x, y = v.y } or { x = -100, y = -100 } end)
    local on = d:map(function(v) return (v and v.moved) and true or false end)
    local function blob(fill, r)
        return rect { width = 0, height = 0, translate = at,
            children = { rect { width = 2 * r, height = 2 * r, translate = { x = -r, y = -r }, radius = 8192, background = fill,
                origin = { x = 0.5, y = 0.5 }, scale = on:map(function(v) return v and 1 or 0.01 end),
                animate = on:map(function(v) return { scale = v and { duration = 220, easing = "out_back" } or { duration = 140 } } end) } } }
    end
    local S = G.PILL.icon
    -- The icon, one keyed item per dragged window.
    local face = d:map(function(v) return v and { { k = "g" .. tostring(v.win), app = v.app } } or {} end)
    local letters = rect { width = 0, height = 0, translate = at, hittable = false,
        opacity = on:map(function(v) return v and 1 or 0 end), animate = { opacity = TOUCH },
        children = { list { items = face, key = function(g) return g.k end, each = function(g)
            local a = g.app
            return rect { width = S, height = S, translate = { x = -S / 2, y = -S / 2 },
                children = { a.icon and Ic.ink(a.icon, S, "pen") or initial(a.name, S, "pen") } }
        end } } }
    return { ink = blob(o.fill, 21), collar = blob(o.paper, 21 + M.COLLAR), letters = letters }
end

-- ---------------------------------------------------------------------------------------------
-- Hit areas for `edge` at rest, as direct siblings of the stage's catcher (shell.lua): the band that
-- brings the beads out, one per bead (a fixed pool by slot, so hover names stay put, with a slot for
-- every bead the edge can show: G.slots), the ⊕, the open drop and its icons. Transparent. Returns
-- the nodes and every hover signal among them.
-- o: { W, H, gap (niri's), live, out (signals), by_ptr (signal: the pointer brought them out) }
local function rect_props(r)
    return {
        width = r:map(function(v) return v and v.w or 1 end), height = r:map(function(v) return v and v.h or 1 end),
        translate = r:map(function(v) return v and { x = v.x, y = v.y } or { x = -10, y = -10 } end),
    }
end
local function step(_, steps) WS.step(steps) end
local OPEN_MS = 160 -- the pointer rests this long on a bead before its drop takes over from another's
function M.hits(edge, o)
    local W, H = o.W, o.H
    local hits, near = {}, {}
    -- The band over the beads, the stroke's margin, the zone and niri's gap: never a window. A rect
    -- with only `hover` claims no input, so it carries the wheel.
    local bh = hover("ws-band")
    near[#near + 1] = bh
    local band = rect_props(WS.cur_n:map(function(n) return G.band(edge, n, o.gap, W, H) end))
    band.hover, band.visible, band.on_wheel = bh, o.live, step
    hits[#hits + 1] = rect(band)
    -- Entry j of the pool serves slot j, except on the dock: it grows to the left, so past G.slots
    -- its first beads leave the screen and entry j serves the j-th bead from its right end (the ⊕
    -- is the last slot, so the last bead is n - 2).
    local function slot_of(j, n) return edge == "bottom" and (n - 2 - j) or j end
    local token = 0
    local function rest_on(e)
        token = token + 1
        if WS.drag:get() then return end
        local want = (e and #e.wins > 0) and e.k or ""
        if M.open:get() == "" or want == "" then M.open:set(want); return end
        local t = token
        timer(OPEN_MS, function() if t == token and not WS.drag:get() then M.open:set(want) end end)
    end
    local bead_hovers = {}
    for j = 0, G.slots(edge, W, H) - 1 do
        local h = hover("ws-bead-" .. j)
        near[#near + 1] = h
        local function entry()
            return WS.at_slot(WS.items:get() or {}, slot_of(j, WS.cur_n:get() or 1))
        end
        local r = computed({ WS.items, WS.cur_n }, function(s, n)
            local e = WS.at_slot(s or {}, slot_of(j, n or 1))
            return e and G.bead_hit(edge, e.slot, e.n, W, H) or false
        end)
        local n = rect_props(r)
        n.hover = h
        n.visible = computed({ r, o.live }, function(v, l) return v ~= false and l end)
        n.on_click = function() WS.focus(entry()) end
        n.on_wheel = step
        hits[#hits + 1] = rect(n)
        bead_hovers[#bead_hovers + 1] = h
    end
    -- The bead under the pointer, by its hover signal (a bead that slides under a still pointer, as
    -- the dock's do when they unfold, moves the hover but calls no on_hover): touching one unfolds
    -- the run, and resting on one opens its drop.
    local under = computed({ WS.items, WS.cur_n, table.unpack(bead_hovers) }, function(s, n, ...)
        local hs = { ... }
        for j = 1, #hs do
            if hs[j] then
                local e = WS.at_slot(s or {}, slot_of(j - 1, n or 1))
                return e and e.k or ""
            end
        end
        return false
    end, false)
    under:on_change(function(k)
        if k == false then token = token + 1; return end
        WS.touched:set(true)
        rest_on(k ~= "" and WS.by_key(WS.items:get(), k) or nil)
    end)
    -- The ⊕.
    local ph = hover("ws-plus")
    near[#near + 1] = ph
    local pr = WS.cur_n:map(function(n) return G.bead_hit(edge, n - 1, n, W, H) end)
    local plus = rect_props(pr)
    plus.hover, plus.visible, plus.on_wheel = ph, o.live, step
    plus.on_click = function() WS.focus_empty() end
    hits[#hits + 1] = rect(plus)
    -- The open drop: its pill and the neck up to the stroke, so the pointer can travel down to it.
    local C = cells(edge, W, H)
    local on = computed({ C, o.by_ptr, o.live }, function(c, p, l) return c.e ~= false and p and l end)
    local dh = hover("ws-pill")
    near[#near + 1] = dh
    local dr = C:map(function(c)
        if not c.e then return false end
        local q = c.q
        local _, _, th = G.inward(edge)
        if edge == "left" then
            local x0 = q.bx + th / 2
            return { x = x0, y = q.y - q.h / 2, w = q.x + q.w / 2 - x0, h = q.h }
        elseif edge == "top" then
            local y0 = q.by + th / 2
            return { x = q.x - q.w / 2, y = y0, w = q.w, h = q.y + q.h / 2 - y0 }
        end
        local y1 = q.by - th / 2
        return { x = q.x - q.w / 2, y = q.y - q.h / 2, w = q.w, h = y1 - (q.y - q.h / 2) }
    end)
    local dp = rect_props(dr)
    dp.hover, dp.visible = dh, on
    dp.on_click = function() end
    hits[#hits + 1] = rect(dp)
    -- Its icons: click focuses the window, a drag moves it.
    local CAP = G.PILL.cols * G.PILL.rows
    local dragged = false -- the click after a drag's release is no click
    for i = 1, CAP do
        local h = hover("ws-icon-" .. i)
        near[#near + 1] = h
        local cell = C:map(function(c) return c.list[i] or false end)
        local r = cell:map(function(c)
            if not c then return false end
            local P = G.PILL.pitch
            return { x = c.x - P / 2, y = c.y - P / 2, w = P, h = P }
        end)
        local n = rect_props(r)
        n.hover = h
        n.visible = computed({ r, on }, function(v, x) return v ~= false and x end)
        n.on_press = function(_, b) if b == "left" then icon_press:set(i) end end
        n.on_hover = function(inside) if not inside and icon_press:get() == i then icon_press:set(0) end end
        n.on_click = function(_, b)
            icon_press:set(0)
            if dragged then dragged = false; return end
            local c = cell:get()
            if b == "left" and c and not c.more then Dock.focus(c.win.id) end
        end
        n.on_drag = function(_, p, phase)
            local c, rr = cell:get(), r:get()
            if phase == "start" then
                dragged = false
                if not (c and rr) or c.more then return end
                WS.drag:set({ win = c.win.id, app = c.app, from = c.ws, from_id = c.ws_id, ox = rr.x, oy = rr.y,
                    sx = rr.x + p.x, sy = rr.y + p.y, x = rr.x + p.x, y = rr.y + p.y, moved = false, target = "" })
                return
            end
            local d = WS.drag:get()
            if not d then return end
            local x, y = d.ox + p.x, d.oy + p.y
            if phase == "move" then
                local moved = d.moved or (math.abs(x - d.sx) + math.abs(y - d.sy) > 6)
                local t = moved and target_at(edge, x, y, o.gap, W, H) or ""
                if t == d.from then t = "" end
                local nd = {}
                for k, v in pairs(d) do nd[k] = v end
                nd.x, nd.y, nd.moved, nd.target = x, y, moved, t
                WS.drag:set(nd)
                return
            end
            -- "end": drop it where it is.
            local t = d.moved and target_at(edge, x, y, o.gap, W, H) or ""
            dragged = d.moved
            icon_press:set(0)
            WS.drag:set(false)
            if t == "plus" then
                local em = WS.empty:get()
                if em and em.id ~= d.from_id then WS.move_window(d.win, em.id) end
            elseif t ~= "" and t ~= d.from then
                local e = WS.by_key(WS.shown:get(), t)
                if e then WS.move_window(d.win, e.id) end
            end
        end
        hits[#hits + 1] = rect(n)
    end
    return hits, near
end

-- When the beads come out: while the pointer is on the band, a bead, the ⊕ or the open drop (or a
-- window is dragged), folding 450 ms after it leaves them all; and for 1300 ms after a workspace
-- switch (the rest beads' small drops only) unless the system asks for reduced motion.
-- `drops_out` and `by_ptr` are named states. A reload keeps them but drops pending timers, so drops
-- left out fold again from here.
M.LINGER_MS, M.SWITCH_MS = 450, 1300
function M.triggers(near_sigs, drops_out, by_ptr)
    local deps = { WS.drag }
    for _, s in ipairs(near_sigs) do deps[#deps + 1] = s end
    local near = computed(deps, function(d, ...)
        if d then return true end
        for _, v in ipairs({ ... }) do if v then return true end end
        return false
    end)
    local token = 0
    local function fold_later(ms)
        token = token + 1
        local t = token
        timer(ms, function()
            if t == token and not near:get() then drops_out:set(false); by_ptr:set(false); WS.touched:set(false); M.open:set("") end
        end)
    end
    near:on_change(function(v)
        if v then
            token = token + 1
            by_ptr:set(true)
            drops_out:set(true)
        else
            fold_later(M.LINGER_MS)
        end
    end)
    local prev = WS.active_key:get()
    WS.active_key:on_change(function(k)
        if k ~= "" and prev ~= "" and k ~= prev and not Pal.reduced_motion:get() and not by_ptr:get() then
            drops_out:set(true)
            fold_later(M.SWITCH_MS)
        end
        if k ~= "" then prev = k end
    end)
    if drops_out:get() then fold_later(M.SWITCH_MS) end
    if not drops_out:get() then
        if M.open:get() ~= "" then M.open:set("") end
        if WS.touched:get() then WS.touched:set(false) end
    end
    return near
end

return M
