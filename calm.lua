-- Reduced motion, at the source: under `Pal.reduced_motion` (the system's setting, or
-- `mantle set motion_force '"reduced"'`), nothing moves; only fades play.
--
-- Required first by shell.lua, before any node is built, it wraps the node constructors so that
-- every `animate` entry, a table or a signal of one, passes through `M.entry` while reduced motion
-- is on. Fades stay (opacity and colours, the palette's `progress`). Every other entry goes (size,
-- place, scale, the goo blobs' keyframes, trims, `move`, `scroll`), so the property snaps to its
-- value instead of travelling there; an `exit` block keeps its timing and its fades only. A fade's
-- delay is held to M.MAX_DELAY: it waited for ink that now cuts in at once.
--
-- What it means for the ink: a card's ink, the edge moves and the drops appear and go at once
-- (the goo pass thresholds the blurred blobs, so fading a blob's opacity would erode it, which
-- reads as a shrink, not a fade). The lettering still fades in after it, as at full motion. A
-- change of `motion_force` rebuilds no node: the entries are signals of it.
local Pal = require("lib.palette")
local M = {}

-- The properties that fade rather than move.
M.FADES = {
    opacity = true, background = true, foreground = true, stroke = true, fill = true, color = true,
    border_color = true, placeholder_color = true, selection_color = true, caret_color = true,
    progress = true, effect = true,
}
local TIMING = { duration = true, easing = true, delay = true, spring = true }
-- A fade's delay waited for a bloom or a drip to spread; with the ink cut in at once, the lettering
-- waits no longer than this (ms).
M.MAX_DELAY = 120

local function capped(v)
    if type(v) ~= "table" or type(v.delay) ~= "number" or v.delay <= M.MAX_DELAY then return v end
    local o = {}
    for k, x in pairs(v) do o[k] = x end
    o.delay = M.MAX_DELAY
    return o
end

local function is_sig(x) return type(x) == "userdata" end

-- One animate table, calm. Returns the same table when nothing in it moves.
function M.entry(a)
    if type(a) ~= "table" then return a end
    local o, cut = {}, false
    for k, v in pairs(a) do
        if M.FADES[k] then
            o[k] = capped(v)
            if o[k] ~= v then cut = true end
        elseif k == "exit" and type(v) == "table" then
            local x = {}
            for ek, ev in pairs(v) do if TIMING[ek] or M.FADES[ek] then x[ek] = ev else cut = true end end
            if type(x.delay) == "number" and x.delay > M.MAX_DELAY then x.delay = M.MAX_DELAY end
            o.exit = x
        else
            cut = true
        end
    end
    return cut and o or a
end

-- One node's filter, (entry, reduced) -> entry. A keyframe entry it dropped under reduced motion
-- stays dropped after a flip back to full until the node's entry changes: the engine would take
-- it back as a new run and replay it (a closed card's dry-back, a finished move).
-- Two entries alike, value by value (an entry rebuilt by a recompute is a new table).
local function same(a, b)
    if a == b then return true end
    if type(a) ~= "table" or type(b) ~= "table" then return false end
    for k, v in pairs(a) do if not same(v, b[k]) then return false end end
    for k in pairs(b) do if a[k] == nil then return false end end
    return true
end

local function filter()
    local held = {}
    return function(x, r)
        if type(x) ~= "table" then return x end
        if r then
            held = {}
            for k, v in pairs(x) do
                if type(v) == "table" and v.keyframes ~= nil and not M.FADES[k] then held[k] = v end
            end
            return M.entry(x)
        end
        local o = nil
        for k, v in pairs(held) do
            if same(x[k], v) then
                if o == nil then o = {}; for kk, vv in pairs(x) do o[kk] = vv end end
                o[k] = nil
            else
                held[k] = nil
            end
        end
        return o or x
    end
end

local function calm(a)
    if is_sig(a) then
        local f = filter()
        return computed({ a, Pal.reduced_motion }, function(x, r) return f(x, r) end)
    end
    -- A plain table with nothing that moves stays as it is: no signal for it.
    if type(a) ~= "table" or M.entry(a) == a then return a end
    -- A plain table may hold signals as values (`background = Pal.fade`), which a computed can't
    -- return: they become its dependencies and are read in.
    local deps, keys = { Pal.reduced_motion }, {}
    for k, v in pairs(a) do
        if is_sig(v) then deps[#deps + 1] = v; keys[#keys + 1] = k end
    end
    local f = filter()
    return computed(deps, function(r, ...)
        local vals, e = { ... }, a
        if #keys > 0 then
            e = {}
            for k, v in pairs(a) do e[k] = v end
            for i, k in ipairs(keys) do e[k] = vals[i] end
        end
        return f(e, r)
    end)
end

-- The node constructors that take `animate`. A reload runs this again in the same VM: each wrapper
-- is remembered (wrapper -> the constructor it wraps, a global), so a wrapper is never wrapped, and
-- a constructor the engine has bound anew is wrapped afresh rather than a stale one kept.
local KINDS = { "rect", "row", "column", "text", "path", "image", "icon", "list", "shader", "textfield", "capture" }
local wraps = rawget(_G, "INK_CALM_WRAPS")
if wraps == nil then
    wraps = setmetatable({}, { __mode = "k" })
    rawset(_G, "INK_CALM_WRAPS", wraps)
end
for _, k in ipairs(KINDS) do
    local cur = rawget(_G, k)
    local f = wraps[cur] or cur
    if type(f) == "function" then
        local w = function(t, ...)
            if type(t) == "table" and t.animate ~= nil then t.animate = calm(t.animate) end
            return f(t, ...)
        end
        wraps[w] = f
        rawset(_G, k, w)
    end
end

return M
