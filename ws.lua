-- The workspaces as the beads show them (DESIGN.md, 2026-12-01: model B), read from
-- `mantle.workspaces` and `mantle.windows` (never the compositor directly) and kept in one `shown`
-- state by the reconcile pattern of rigs/list. A removed workspace stays as a leaving entry until its
-- bead has gone back into the stroke, so the lists can play its leave.
--
-- The shell's own windows (lib/own.lua: the settings window) are no apps: a workspace holding only
-- them is empty to the beads and the ⊕, and only another window's call makes it urgent.
--
-- Every workspace on the shell's screen is an entry, except niri's trailing workspace: the last one
-- when it is unnamed, empty, not urgent and not shown (niri keeps one empty workspace at the end; it
-- gets a bead only while it is the active one, which the ⊕ can make it). At rest (folded) only the
-- entries with windows, the active one and urgent ones show (`rest`); pointing at the beads unfolds
-- every entry. After the beads comes the ⊕, one more slot: `n` counts it.
--
-- Entry: { k, id, name, label (the name, else the number), pop, urg, act, rest, wins (the ids of the
-- windows on it, in mantle.windows' order: drops.lua reads the rest from mantle.windows), idx (0-based among all
-- entries), ridx (0-based among the rest entries; a hidden entry takes the next rest entry's, so it
-- unfolds out of it), phase = "in" | "out" }. Keys are "ws" .. id, deduplicated here: one bad key
-- in a list freezes the whole stage.
--
-- `items` adds the place for the fold state now: `slot` (0-based along the stroke), `n` (slots in
-- the run, the ⊕ included), `vis` (shown now). The beads, their hits and the tips read `items`; the
-- layout that must not jump when the beads unfold (the title's room, the notification's anchor, the
-- marks' room, a move's dock) reads `n`, the folded count.
local Own = require("lib.own")
local M = {}

M.LEAVE_MS = 420

M.shown = state("ws_shown", {})
-- Unfolded: the pointer brought the drops out (drops.lua's triggers, by these named states) and has
-- touched a bead since (`touched`: the band or the ⊕ alone don't unfold, so the ⊕ stays put under a
-- pointer going for it), or a window is being dragged from a drop.
local drops_out, by_ptr = state("drops_out", false), state("drops_by_ptr", false)
M.touched = state("ws_touched", false)
---@type StateSignal<table|false>
M.drag = state("ws_drag", false)
M.unfold = computed({ drops_out, by_ptr, M.touched, M.drag }, function(o, p, t, d) return (o and p and t) or d ~= false end)
-- A drag never outlives an evaluation: a reload mid-press, or a drag the engine ended without its
-- "end", would hold the run unfolded and the tooltips blocked.
timer(1, function() if M.drag:get() then M.drag:set(false) end end)

-- The screen the shell draws on (screen.lua: the settings' `screen`, else the first); its
-- workspaces.
local function output(w)
    local name = require("screen").name
    for _, o in ipairs(w.outputs or {}) do if name and o.name == name then return o end end
    return (w.outputs or {})[1]
end

-- Per workspace id, the windows on it that are apps (`by`: their ids, in mantle.windows' order;
-- `calls`: one of them is urgent) and whether the shell's own are there (`own`: true, or "urgent").
local function sort_windows(ws)
    local by, calls, own = {}, {}, {}
    for _, x in ipairs((type(ws) == "table" and ws.windows) or {}) do
        local id = x.workspace_id and tostring(x.workspace_id) or nil
        if id and Own.is(x) then
            own[id] = (x.urgent == true or own[id] == "urgent") and "urgent" or true
        elseif id then
            by[id] = by[id] or {}
            table.insert(by[id], x.id)
            if x.urgent == true then calls[id] = true end
        end
    end
    return by, calls, own
end

-- A workspace's `populated` and `urgent` with the shell's own windows left out: one holding only
-- them is empty, and one only they call to is not urgent. (The compositor's flags stand when
-- mantle.windows hasn't caught up with it.)
local function apps_on(e, by, calls, own)
    local id = tostring(e.id)
    local apps = by[id] ~= nil
    local pop = e.populated == true and (apps or not own[id])
    local urg = calls[id] == true or (e.urgent == true and own[id] ~= "urgent")
    return pop, urg
end

local function live(w, ws)
    if not w then return {} end
    local o, out = output(w), {}
    local list = o and o.workspaces or {}
    local by, calls, own = sort_windows(ws)
    for i, e in ipairs(list) do
        local act = e.id == o.active_workspace
        local pop, urg = apps_on(e, by, calls, own)
        local trailing = i == #list and e.name == nil and not pop and not urg and not act
        if not trailing then
            local name = e.name
            out[#out + 1] = { k = "ws" .. tostring(e.id), id = e.id, name = name, number = e.number,
                label = name or tostring(e.number or i), pop = pop, urg = urg, act = act, rest = pop or urg or act,
                wins = by[tostring(e.id)] or {} }
        end
    end
    return out
end

M.source = computed({ mantle.workspaces, mantle.windows }, live, {})

-- The workspace the ⊕ goes to: the first empty one in mantle.workspaces' order (the owner's named
-- "1".."10" and "stash"), else niri's trailing one; nil when there is none. Read from the source,
-- never from the compositor's config. Empty as the beads see it: the shell's own windows don't count.
M.empty = computed({ mantle.workspaces, mantle.windows }, function(w, ws)
    local o = w and output(w)
    local by, calls, own = sort_windows(ws)
    for _, e in ipairs(o and o.workspaces or {}) do
        if not apps_on(e, by, calls, own) then return { id = e.id, label = e.name or tostring(e.number or "?") } end
    end
    return false
end, false)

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
    local old = M.shown:get() or {}
    local out, live_k = {}, {}
    for _, w in ipairs(cur) do
        if not live_k[w.k] then
            live_k[w.k] = true
            local e = { phase = "in", idx = #out }
            for k, v in pairs(w) do e[k] = v end
            out[#out + 1] = e
        end
    end
    -- The rest index: rest entries count up; a hidden one takes the next rest entry's (the ⊕'s past
    -- the last), so it unfolds out of it.
    local r = 0
    for _, e in ipairs(out) do if e.rest then e.ridx = r; r = r + 1 end end
    for i = #out, 1, -1 do
        local e = out[i]
        if not e.rest then e.ridx = (out[i + 1] and out[i + 1].ridx) or r end
    end
    local all = #out
    if keep_leaving then
        for _, e in ipairs(old) do
            if not live_k[e.k] then
                local l = {}
                for k, v in pairs(e) do l[k] = v end
                l.act, l.phase = false, "out"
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
    for _, e in ipairs(out) do e.all, e.nrest = all, r end
    M.shown:set(out)
end

-- A window's title or focus changing pushes `mantle.windows`; the beads care only about which windows
-- sit where, so an unchanged picture sets nothing (every bead would be built again).
local function sig(cur)
    local t = {}
    for _, w in ipairs(cur or {}) do
        t[#t + 1] = table.concat({ w.k, w.label, tostring(w.pop), tostring(w.urg), tostring(w.act), table.concat(w.wins, ",") }, ";")
    end
    return table.concat(t, "|")
end
local last_sig = sig(M.source:get())
M.source:on_change(function(cur)
    local now = sig(cur)
    if now == last_sig then return end
    last_sig = now
    reconcile(cur or {}, true)
end)
-- A reload loses pending timers: start from the source with nothing leaving.
reconcile(M.source:get() or {}, false)

-- Slots in the folded run (the rest beads and the ⊕), and in the unfolded one (every entry and the ⊕).
M.n = M.shown:map(function(s)
    local n = 0
    for _, e in ipairs(s) do if e.phase == "in" and e.rest then n = n + 1 end end
    return n + 1
end)
M.n_all = M.shown:map(function(s)
    local n = 0
    for _, e in ipairs(s) do if e.phase == "in" then n = n + 1 end end
    return n + 1
end)
-- The run as it is now.
M.cur_n = computed({ M.n, M.n_all, M.unfold }, function(n, a, u) return u and a or n end)

-- The entries placed for the fold state now.
M.items = computed({ M.shown, M.unfold }, function(s, u)
    local out = {}
    for _, e in ipairs(s or {}) do
        local c = {}
        for k, v in pairs(e) do c[k] = v end
        c.slot = u and e.idx or e.ridx
        c.n = (u and e.all or e.nrest) + 1
        c.vis = e.phase == "in" and (u or e.rest)
        c.unf = u
        out[#out + 1] = c
    end
    return out
end, {})

-- The active entry's index among all (-1: none).
M.active = M.shown:map(function(s)
    for _, e in ipairs(s) do if e.phase == "in" and e.act then return e.idx end end
    return -1
end)
-- The active workspace's key ("" for none): a change is a workspace switch.
M.active_key = M.shown:map(function(s)
    for _, e in ipairs(s) do if e.phase == "in" and e.act then return e.k end end
    return ""
end)

-- The entry at index i among all (0-based), or nil.
function M.at(s, i)
    for _, e in ipairs(s) do if e.phase == "in" and e.idx == i then return e end end
end
-- The visible entry in slot i of `items`, or nil.
function M.at_slot(items, i)
    for _, e in ipairs(items) do if e.vis and e.slot == i then return e end end
end
function M.by_key(s, k)
    for _, e in ipairs(s or {}) do if e.phase == "in" and e.k == k then return e end end
end

-- Focusing a workspace or a window acts on the compositor's view only, so it goes direct (no
-- Act.run), as it always has.
function M.focus(e)
    if e and e.id then mantle.workspaces:focus(e.id) end
end
-- The ⊕: the first empty workspace.
function M.focus_empty()
    local e = M.empty:get()
    if e then mantle.workspaces:focus(e.id) end
end
-- One step along every workspace with the wheel, folded or not: up (positive steps) to the previous.
function M.step(steps)
    local s, a = M.shown:get() or {}, M.active:get()
    if a < 0 then return end
    M.focus(M.at(s, a + (steps > 0 and -1 or 1)))
end
-- Moves window `win` to workspace `id`. niri's move keeps the focus where it is (mantle sends
-- `focus: false`).
function M.move_window(win, id)
    if win and id then mantle.windows:move_to_workspace(win, id) end
end

return M
