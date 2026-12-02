-- The window refit after an edge move (niri only; every niri call of it is here).
--
-- niri scrolls the view only as far as it must: when a left exclusive zone grows, the focused
-- column moves right to stay in view, and when the zone shrinks again the view stays put. After the
-- stroke went left (the rail's left zone), then back to the bar (its narrower one), a lone window
-- stayed at the rail's zone + gap instead of the bar's, a strip of empty paper beside it (seen with
-- the zones before 2026-12-02, 80 and 60: x 91 instead of 71 in a 1836 px bed, 137 instead of 72
-- on the owner's panel; now 61 and 11).
--
-- The refit: once the move has ended and niri's view has settled, read the focused window's place
-- (`niri msg -j focused-window`); if its tile sits exactly where an earlier, wider left zone pinned
-- it (that zone + the gap) and that zone is wider than today's, toggle `maximize-column` twice.
-- Maximizing re-fits the view to the working area (a full-width column fits only one way), and the
-- second toggle gives the column back its own width (niri keeps it, proportion or fixed). The focus
-- never moves: no other window is touched (seen: no WindowFocusChanged in niri's event stream). The
-- client is configured to full width and back, so it redraws twice.
--
-- It changes only the owner's own session view, like the beads' workspace focus, so it goes direct,
-- not through Act.run (and runs in a dry bed too). Only the active workspace is refitted: another
-- workspace keeps its own view until it is next shown.
local G = require("lib.geom")
local M = {}

M.gap = 11
M.SETTLE = 700 -- ms after the move's end: the zone's last step and niri's view animation are over

local last = { state = "idle" }

local function niri()
    local w = mantle.workspaces:get()
    return w ~= nil and w.compositor == "niri"
end

-- The left zones some edge has: a tile pinned by one of these (plus the gap) that is wider than
-- `left` is a leftover shift.
local function wider_lefts(left)
    local o = {}
    for _, e in ipairs({ "top", "left", "bottom" }) do
        local l = G.zones(e).left
        if l > left then o[#o + 1] = l end
    end
    return o
end

-- Refit now, if the focused tile shows the shift. `left`: the edge's left zone now; `gap`: niri's.
function M.run(left, gap)
    if not niri() then last = { state = "not niri" }; return end
    process.capture("niri", { "msg", "-j", "focused-window" }, function(out, code)
        if code ~= 0 or not out then last = { state = "no window" }; return end
        local ok, w = pcall(json.decode, out)
        if not ok or type(w) ~= "table" or w.is_floating or type(w.layout) ~= "table" then
            last = { state = "no tiled window" }
            return
        end
        local pos = w.layout.tile_pos_in_workspace_view
        local x = type(pos) == "table" and tonumber(pos[1]) or nil
        if not x then last = { state = "no tile" }; return end
        for _, l in ipairs(wider_lefts(left)) do
            if math.abs(x - (l + gap)) < 0.5 then
                last = { state = "refit", id = w.id, from = x, to = left + gap }
                process.capture("sh", { "-c", "niri msg action maximize-column && niri msg action maximize-column" },
                    function() end)
                return
            end
        end
        last = { state = "in place", id = w.id, x = x }
    end)
end

-- Called on every evaluation with the move on screen (shell.lua): schedules the refit for when the
-- move's zones have settled, again after a reload, never after it is due.
function M.after_move(MV, elapsed, gap)
    M.gap = gap
    if not MV or MV.to == "none" or MV.from == "none" then return end
    local due = (MV.def.T - elapsed) * 1000 + M.SETTLE
    if due < 1 then return end
    local left = G.zones(MV.to).left
    timer(math.floor(due), function() M.run(left, gap) end)
end

-- For tests: `mantle call refit` gives what the last one found; `mantle call refit '"now"'` runs
-- one for the edge on screen.
action("refit", function(arg)
    if arg == "now" then
        local I = INK or {}
        M.run(G.zones(I.edge ~= "none" and I.edge or "top").left, M.gap or 11)
    end
    return last
end)

return M
