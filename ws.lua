-- The workspaces as the beads show them: one entry per real workspace on the shell's screen, read
-- from `mantle.workspaces` (never the compositor directly) and kept in one `shown` state by the
-- reconcile pattern of rigs/list. A removed workspace stays as a leaving entry until its bead has
-- gone back into the stroke, so the lists can play its leave.
--
-- Entry: { k, id, slot (0-based), n (workspaces in), pop, urg, act, phase = "in" | "out" }.
-- Keys are "ws" .. id, deduplicated here: one bad key in a list freezes the whole stage.
local M = {}

M.LEAVE_MS = 420

M.shown = state("ws_shown", {})

-- The screen the shell draws on (the first, as everything else in the shell); its workspaces.
local function output(w)
    local screen = mantle.screens:get()[1]
    for _, o in ipairs(w.outputs or {}) do if screen and o.name == screen.name then return o end end
    return (w.outputs or {})[1]
end

local function live(w)
    if not w then return {} end
    local o, out = output(w), {}
    for i, e in ipairs(o and o.workspaces or {}) do
        out[i] = { k = "ws" .. tostring(e.id), id = e.id, pop = e.populated == true, urg = e.urgent == true,
            act = e.id == o.active_workspace }
    end
    return out
end

M.source = mantle.workspaces:map(live, {})

-- Leaving entries drop out once the leave that sent them is still theirs.
local function forget(k, gen)
    local out = {}
    for _, e in ipairs(M.shown:get() or {}) do
        if not (e.k == k and e.phase == "out" and e.gen == gen) then out[#out + 1] = e end
    end
    M.shown:set(out)
end

local gen = 0
local function reconcile(cur, keep_leaving)
    local by = {}
    local old = M.shown:get() or {}
    for _, e in ipairs(old) do by[e.k] = e end
    local out, live_k = {}, {}
    for _, w in ipairs(cur) do
        if not live_k[w.k] then
            live_k[w.k] = true
            out[#out + 1] = { k = w.k, id = w.id, slot = #out, pop = w.pop, urg = w.urg, act = w.act, phase = "in" }
        end
    end
    local n = #out
    if keep_leaving then
        for _, e in ipairs(old) do
            if not live_k[e.k] then
                local l = { k = e.k, id = e.id, slot = e.slot, pop = e.pop, urg = e.urg, act = false, phase = "out", gen = e.gen }
                if e.phase ~= "out" then
                    gen = gen + 1
                    l.gen = gen
                    local g = gen
                    timer(M.LEAVE_MS + 80, function() forget(l.k, g) end)
                end
                out[#out + 1] = l
            end
        end
    end
    for _, e in ipairs(out) do e.n = n end
    M.shown:set(out)
end

M.source:on_change(function(cur) reconcile(cur or {}, true) end)
-- A reload loses pending timers: start from the source with nothing leaving.
reconcile(M.source:get() or {}, false)

-- How many workspaces are in, and the active one's slot (-1: none).
M.n = M.shown:map(function(s)
    local n = 0
    for _, e in ipairs(s) do if e.phase == "in" then n = n + 1 end end
    return n
end)
M.active = M.shown:map(function(s)
    for _, e in ipairs(s) do if e.phase == "in" and e.act then return e.slot end end
    return -1
end)
-- The active workspace's key ("" for none): a change is a workspace switch.
M.active_key = M.shown:map(function(s)
    for _, e in ipairs(s) do if e.phase == "in" and e.act then return e.k end end
    return ""
end)

-- The entry in slot i (0-based), or nil.
function M.at_slot(s, i)
    for _, e in ipairs(s) do if e.phase == "in" and e.slot == i then return e end end
end

function M.focus(e)
    if e and e.id then mantle.workspaces:focus(e.id) end
end
-- One step along the workspaces with the wheel: up (positive steps) to the previous one.
function M.step(steps)
    local s, a = M.shown:get() or {}, M.active:get()
    if a < 0 then return end
    M.focus(M.at_slot(s, a + (steps > 0 and -1 or 1)))
end

return M
