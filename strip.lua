-- The run of marks on the stroke, laid out per edge by lib/geom.lua's strip (shell/NOTES.md, "Beads,
-- the ⊕ and the tray mark"): the system marks (marks.lua), the tray's drawer first, held against
--   bar   the search glyph, growing left into the title's room
--   rail  the search glyph, growing up towards the notification's neck
--   dock  the history mark, growing right; the dock's own length follows (`xr`)
-- Since 2026-12-01 (DESIGN.md, model B) no apps sit on the stroke (they show in their workspace's
-- drop, drops.lua) and the tray is one mark (tray.lua's card lists the items), so the run is marks
-- only and the "+N" card is gone.
local G = require("lib.geom")
local WS = require("ws")
local Tray = require("tray")
local M = {}

-- Built once per evaluation, before the ink's rest shape (the dock's length depends on it).
-- o: { W, H, marks (per edge, a signal of the system marks' spec, marks.lua's `spec`) }.
function M.model(o)
    local W, H = o.W, o.H
    local function layout(edge)
        return computed({ WS.n, o.marks[edge] }, function(n, marks)
            return { L = G.strip(edge, n or 1, W, H, marks), n = n or 1 }
        end)
    end
    M.layout = { top = layout("top"), left = layout("left"), bottom = layout("bottom") }
    -- The dock's growth to the right, for the ink's rest shape and a move's start.
    M.xr = M.layout.bottom:map(function(l) return l.L.xr end)
    -- Where the bar's title must end.
    M.title_end = M.layout.top:map(function(l) return G.title_end(l.L, W, H) end)
    return M
end

-- `mantle call stroke`, for tests and scripts: the beads (folded or not), the open drop and its
-- icons, a drag, the ⊕'s target, the tray, and each edge's marks.
-- o: { edge (at rest), W, H }
function M.build(o)
    local W, H, edge = o.W, o.H, o.edge
    action("stroke", function()
        local items, beads = WS.items:get() or {}, {}
        for _, e in ipairs(items) do
            if e.phase == "in" then
                local x, y = G.bead(edge, e.slot, e.n, W, H)
                beads[#beads + 1] = string.format("%s:%s:%s%d,%d:w%d", e.k, e.label, e.vis and "" or "hidden@",
                    math.floor(x + 0.5), math.floor(y + 0.5), #e.wins)
            end
        end
        local n = WS.cur_n:get() or 1
        local px, py = G.bead(edge, n - 1, n, W, H)
        local em = WS.empty:get()
        local d = WS.drag:get()
        local r = { edge = edge, unfolded = WS.unfold:get(), n = WS.n:get(), n_all = WS.n_all:get(), beads = beads,
            open = require("drops").open:get(), icons = (function()
                local l = {}
                for _, c in ipairs(require("drops").cells(edge, W, H):get().list or {}) do
                    l[#l + 1] = string.format("%s:%s:%d,%d", c.win.id, c.app.name or "?", math.floor(c.x + 0.5), math.floor(c.y + 0.5))
                end
                return l
            end)(),
            drag = d and { win = d.win, from = d.from, moved = d.moved, target = d.target, x = math.floor(d.x), y = math.floor(d.y) } or false,
            plus = { x = math.floor(px + 0.5), y = math.floor(py + 0.5), to = em and em.label or false },
            tray = Tray.report() }
        for _, e in ipairs({ "top", "left", "bottom" }) do
            local l = M.layout[e]:get()
            local marks = {}
            for k, c in pairs(l.L.mark or {}) do marks[#marks + 1] = string.format("%s:%d", k, math.floor(c + 0.5)) end
            table.sort(marks)
            r[e] = { room = math.floor(l.L.room), xr = l.L.xr, marks = marks, mlen = l.L.mlen, out = l.L.mark_out }
        end
        return r
    end)
end

return M
