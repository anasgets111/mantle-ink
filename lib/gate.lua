-- Gates for faded subtrees. A colour emoji in a `text` ignores opacity: its own, every ancestor's
-- and a transparent foreground (ENGINE.md, rigs/emoji). A subtree that fades to 0 but stays mounted
-- (a closed card, the history, an edge's lettering at a hidden edge) still draws every emoji in the
-- outside text it holds, over the windows. Only `visible = false` hides one.
--
-- `Gate.fade` wraps a fading node's children in one rect that is visible while the node is meant
-- to show, or while its `animate` tween still runs (Mantle's `settled`), and hidden once it rests
-- at 0. The `settled` signal goes on the fading node and `visible` on the wrapper inside it: a node
-- hidden itself is frozen, so it would never start the fade that clears the gate. In the pass that
-- closes, `settled` still reads true (the tween hasn't started) and the wrapper hides; the pass
-- that starts the tween writes false, and its follow-up pass shows the wrapper again before the
-- frame is drawn, so the fade-out plays whole.
--
-- A fade-in that waits (a `delay` on its tween) counts as moving from the pass that opens it, so
-- the wrapper would show its emoji for the whole wait. `lead` keeps it hidden until the wait is
-- over: the wait in ms when `open` is a signal (a `delay` of it), or a boolean signal that turns
-- true once it is over.
--
-- Only for rects whose children overlap (placed by `translate`): the wrapper takes the node's own
-- size, so a row or a column would lose its layout.
local M = {}

-- name: a settled name, one per node (never shared by two nodes or list items alive together).
-- open: true, false or a boolean signal: whether the node is meant to show.
-- props: the fading node's props (a rect's). lead: nil, ms or a signal (above). Returns props with
-- `settled` bound and the children wrapped.
function M.fade(name, open, props, lead)
    assert(type(name) == "string" and name ~= "", "Gate.fade needs a settled name")
    local still = settled("gate-" .. name)
    if type(lead) == "number" then
        assert(type(open) == "userdata", "Gate.fade: a lead in ms needs `open` as a signal")
        lead = lead >= 1 and delay(open, math.floor(lead)) or nil
    end
    local show
    if open == true then
        show = lead or true
    elseif open == false or open == nil then
        -- A lead is read here too, though it decides nothing: a `delay` nobody reads while its
        -- source goes false and comes back never saw the change, and answers true at once (a
        -- stack card yielding to a popup showed its emoji through the whole re-drip).
        show = lead and computed({ still, lead }, function(s) return not s end) or still:map(function(s) return not s end)
    elseif lead then
        show = computed({ open, lead, still }, function(o, l, s)
            if o == true then return l == true end
            return not s
        end)
    else
        show = computed({ open, still }, function(o, s) return o == true or not s end)
    end
    props.settled = still
    props.children = { rect { width = props.width or 0, height = props.height or 0, visible = show,
        children = props.children or {} } }
    return props
end

return M
