-- The workspaces on the stroke (DESIGN.md: option C; rigs/drops): one bead per real workspace
-- tucked into the stroke at rest, each folding a drop that drips out when the pointer reaches the
-- stroke or for a moment after a workspace switch.
--
-- A bead is a swell of the stroke, a paper mark knocked out of it as the lettering is: a dot where
-- windows are, a ring where none are, larger on the active bead, which a bigger swell gliding along
-- the stroke also marks. An urgent workspace's bead and drop turn vermilion, so an alert shows
-- while everything is folded.
--
-- Every edge gets its own layer (`beads-<edge>`, `marks-<edge>`), keyed lists over `ws.shown` in
-- the rigs/list pattern: an item root at the bead's centre with an eased translate, so beads slide
-- when a workspace comes or goes; children that bloom, leave and drip by eased scale and translate,
-- in item space, so a reorder or a count change never replays them. `live` (a signal) says the
-- beads are out of the stroke on that edge. An edge move (shell.lua) keeps the beads out of its
-- keyframes: the old edge's layer, matched by id to the one at rest, folds into the stroke as the
-- move starts, and the new edge's blooms once the stroke has arrived.
local G = require("lib.geom")
local Pal = require("lib.palette")
local WS = require("ws")
local M = {}

local MOVE = { duration = 420, easing = "in_out_cubic" } -- a bead sliding to a new slot
-- A bead turning urgent or a mark filling takes 360 ms; a palette turn takes the stroke's fade, so
-- the beads turn with the stroke.
local COLOUR = Pal.entry({ duration = 360, easing = "in_out_sine" })
local HIDE = 0.01 -- a bead's scale while folded: under the blur it leaves nothing

-- A bead's bloom out of the stroke (staggered along it), its leave, and its fold for a move.
local function bloom(slot) return { duration = 520, easing = "out_back", delay = slot * 28, from = HIDE } end
local LEAVE = { duration = WS.LEAVE_MS, easing = "in_cubic", from = HIDE }
local DEPART = { duration = 220, easing = "in_cubic", from = HIDE }

-- A drop drips out (staggered) and folds back into its bead at FOLD of its size.
local FOLD = 0.15
local function drip(slot, from) return { duration = 340, easing = "out_back", delay = slot * 28, from = from } end
local function dry(from) return { duration = 260, easing = "in_cubic", from = from } end

local function key(e) return e.k end
local function pill(r, fill, extra)
    local n = { width = r.w, height = r.h, translate = { x = r.x, y = r.y }, radius = 8192, background = fill,
        animate = { width = MOVE, height = MOVE, translate = MOVE, background = COLOUR } }
    for k, v in pairs(extra or {}) do n[k] = v end
    return rect(n)
end

-- Where entry e's bead and drop sit on `edge`, in frame pixels and relative to the bead.
local function place(edge, e, W, H)
    local x, y = G.bead(edge, e.slot, e.n, W, H)
    local _, _, th = G.inward(edge)
    local bw, bh = G.box(edge, G.BEAD.along, th + G.BEAD.proud)
    local dx, dy, r, nw = G.drop(edge, e.slot, e.n, e.act, W, H)
    return { x = x, y = y, bw = bw, bh = bh, ox = dx - x, oy = dy - y, r = r, nw = nw }
end

-- The neck from the drop (its origin) to its foot on the stroke's centre line at (fx, fy).
local function neck(edge, fx, fy, nw)
    if edge == "left" then return { x = math.min(0, fx), y = -nw / 2, w = math.abs(fx), h = nw } end
    return { x = -nw / 2, y = math.min(0, fy), w = nw, h = math.abs(fy) }
end

-- The drop of entry e, hanging at (ox, oy) from the bead and folded into it unless `out`.
-- `inflate` draws it fatter (the paper collar under the ink).
local function drop_node(edge, e, p, fill, out, inflate)
    inflate = inflate or 0
    local folded = { x = -p.ox, y = -p.oy }
    local shown = out:map(function(o) return o and e.phase == "in" end)
    local r, nw = p.r + inflate, p.nw + 2 * inflate
    return rect {
        width = 0, height = 0, translate = { x = p.ox, y = p.oy }, animate = { translate = MOVE },
        children = { rect {
            width = 0, height = 0,
            translate = shown:map(function(o) return o and { x = 0, y = 0 } or folded end),
            scale = shown:map(function(o) return o and 1 or FOLD end),
            animate = shown:map(function(o)
                if o then return { translate = drip(e.slot, folded), scale = drip(e.slot, FOLD) } end
                return { translate = dry(folded), scale = dry(FOLD) }
            end),
            children = {
                pill(neck(edge, -p.ox, -p.oy, nw), fill),
                pill({ x = -r, y = -r, w = 2 * r, h = 2 * r }, fill),
            },
        } },
    }
end

-- The ink of `edge`'s workspaces, for the goo: beads, their drops and the active swell.
-- o: { W, H, pal (palette signal), live (signal: beads out of the stroke), out (signal: drops out) }
function M.ink(edge, o)
    local W, H, pal, live, out = o.W, o.H, o.pal, o.live, o.out
    local beads = list {
        items = WS.shown, key = key,
        each = function(e)
            local p = place(edge, e, W, H)
            local fill = pal:map(function(c) return e.urg and c.verm or c.fill end)
            local up = live:map(function(l) return l and e.phase == "in" end)
            return rect {
                width = 0, height = 0, translate = { x = p.x, y = p.y }, animate = { translate = MOVE },
                children = {
                    rect {
                        width = 0, height = 0,
                        scale = up:map(function(u) return u and 1 or HIDE end),
                        animate = live:map(function(l)
                            if not l then return { scale = DEPART } end
                            return { scale = e.phase == "in" and bloom(e.slot) or LEAVE }
                        end),
                        children = { pill({ x = -p.bw / 2, y = -p.bh / 2, w = p.bw, h = p.bh }, fill) },
                    },
                    drop_node(edge, e, p, fill, out),
                },
            }
        end,
    }
    -- The active swell, gliding to the active slot.
    local _, _, th = G.inward(edge)
    local aw, ah = G.box(edge, G.BEAD.act_along, th + G.BEAD.act_proud)
    local act = WS.shown:map(function(s)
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
        items = WS.shown, key = key,
        each = function(e)
            local p = place(edge, e, W, H)
            return rect {
                width = 0, height = 0, translate = { x = p.x, y = p.y }, animate = { translate = MOVE },
                children = { drop_node(edge, e, p, paper, out, M.COLLAR) },
            }
        end,
    }
end

-- The paper marks, outside the goo: one in each bead and one in each dripped drop.
M.DOT, M.RING, M.ACT_DOT, M.ACT_RING = 10, 9, 14, 14 -- on a bead, px
M.DROP_DOT, M.DROP_RING = 0.68, 0.62 -- in a drop, of its radius, as a diameter
local function mark(d, filled, big, pen, clear)
    return rect {
        width = d, height = d, translate = { x = -d / 2, y = -d / 2 }, radius = 8192,
        background = filled and pen or clear,
        border_width = filled and 0 or (big and 2 or 1.6), border_color = pen,
        animate = { width = MOVE, height = MOVE, translate = MOVE, background = COLOUR, border_color = COLOUR },
    }
end
function M.marks(edge, o)
    local W, H, pal, live, out = o.W, o.H, o.pal, o.live, o.out
    local pen = pal:map(function(c) return c.pen end)
    local clear = pal:map(function(c) return c.pen .. "00" end)
    return rect { id = "marks-" .. edge, width = W, height = H, hittable = false, visible = o.visible, children = { list {
        items = WS.shown, key = key,
        each = function(e)
            local p = place(edge, e, W, H)
            local filled = e.pop or e.urg
            local bd = e.act and (filled and M.ACT_DOT or M.ACT_RING) or (filled and M.DOT or M.RING)
            local dd = math.floor(p.r * (filled and M.DROP_DOT or M.DROP_RING) * 2 + 0.5) / 2
            local here = e.phase == "in"
            return rect {
                width = 0, height = 0, translate = { x = p.x, y = p.y }, animate = { translate = MOVE },
                children = {
                    rect {
                        width = 0, height = 0, opacity = live:map(function(l) return (l and here) and 1 or 0 end),
                        animate = live:map(function(l)
                            return { opacity = (l and here) and { duration = 220, delay = 260 + e.slot * 28, from = 0 } or { duration = 80, from = 0 } }
                        end),
                        children = { mark(bd, filled, e.act, pen, clear) },
                    },
                    rect {
                        width = 0, height = 0, translate = { x = p.ox, y = p.oy },
                        opacity = out:map(function(v) return (v and here) and 1 or 0 end),
                        animate = out:map(function(v)
                            return { translate = MOVE,
                                opacity = (v and here) and { duration = 140, delay = e.slot * 28 + 230, from = 0 } or { duration = 80, from = 0 } }
                        end),
                        children = { mark(dd, filled, e.act, pen, clear) },
                    },
                },
            }
        end,
    } } }
end

-- Hit areas for `edge` at rest, as direct siblings of the stage's catcher (shell.lua): the band that
-- brings the drops out, one per bead, one per dripped drop. A fixed pool by slot, so hover names
-- stay put, with a slot for every bead the edge can show (G.slots); transparent. Returns the nodes
-- and every hover signal among them.
-- o: { W, H, gap (niri's), live, out (signals), by_ptr (signal: the pointer brought them out) }
local function rect_props(r)
    return {
        width = r:map(function(v) return v and v.w or 1 end), height = r:map(function(v) return v and v.h or 1 end),
        translate = r:map(function(v) return v and { x = v.x, y = v.y } or { x = -10, y = -10 } end),
    }
end
local function step(_, steps) WS.step(steps) end
function M.hits(edge, o)
    local W, H = o.W, o.H
    local hits, near = {}, {}
    -- The band over the beads, the stroke's margin, the zone and niri's gap: never a window. A rect
    -- with only `hover` claims no input, so it carries the wheel.
    local bh = hover("ws-band")
    near[#near + 1] = bh
    local band = rect_props(WS.n:map(function(n) return G.band(edge, n, o.gap, W, H) end))
    band.hover, band.visible, band.on_wheel = bh, o.live, step
    hits[#hits + 1] = rect(band)
    -- Entry j of the pool serves slot j, except on the dock: it grows to the left, so past
    -- G.slots its first beads leave the screen and entry j serves the j-th bead from its right end.
    local function slot_of(j, n) return edge == "bottom" and (n - 1 - j) or j end
    local function pool(name, rect_of, gate)
        for j = 0, G.slots(edge, W, H) - 1 do
            local h = hover(name .. j)
            near[#near + 1] = h
            local r = computed({ WS.shown, WS.n }, function(s, n)
                local i = slot_of(j, n or 0)
                local e = (s and i >= 0) and WS.at_slot(s, i) or nil
                return e and rect_of(i, e) or false
            end)
            local n = rect_props(r)
            n.hover = h
            n.visible = computed({ r, gate }, function(v, g) return v ~= false and g end)
            n.on_click = function() WS.focus(WS.at_slot(WS.shown:get() or {}, slot_of(j, WS.n:get() or 0))) end
            n.on_wheel = step
            hits[#hits + 1] = rect(n)
        end
    end
    pool("ws-bead-", function(i, e) return G.bead_hit(edge, i, e.n, W, H) end, o.live)
    -- A dripped drop takes clicks only if the pointer brought it out: a switch's drip never steals
    -- a click meant for the window under it.
    pool("ws-drop-", function(i, e) return G.drop_hit(edge, i, e.n, e.act, W, H) end,
        computed({ o.out, o.by_ptr }, function(v, p) return v and p end))
    return hits, near
end

-- When the drops come out: while the pointer is on the band, a bead or a dripped drop (folding
-- 450 ms after it leaves them all), and for 1300 ms after a workspace switch unless the system asks
-- for reduced motion. `drops_out` and `by_ptr` are named states. A reload keeps them but drops
-- pending timers, so drops left out fold again from here.
M.LINGER_MS, M.SWITCH_MS = 450, 1300
function M.triggers(near_sigs, drops_out, by_ptr)
    local near = computed(near_sigs, function(...)
        for _, v in ipairs({ ... }) do if v then return true end end
        return false
    end)
    local token = 0
    local function fold_later(ms)
        token = token + 1
        local t = token
        timer(ms, function()
            if t == token and not near:get() then drops_out:set(false); by_ptr:set(false) end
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
        if k ~= "" and prev ~= "" and k ~= prev and not Pal.reduced_motion:get() then
            drops_out:set(true)
            fold_later(M.SWITCH_MS)
        end
        if k ~= "" then prev = k end
    end)
    if drops_out:get() then fold_later(M.SWITCH_MS) end
    return near
end

return M
