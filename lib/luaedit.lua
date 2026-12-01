-- Edits a settings file (`return function(_ENV) edge = "top" ... end`) in place: the values the
-- settings window changes are rewritten where they stand, anything missing is added before the
-- closing `end`, and every other byte (the owner's comments, blank lines, keys the window doesn't
-- know, trailing comments on a changed line) stays as it was.
--
--   E.apply(text, changes)   -> new text, or nil and why. `text` nil means no file yet (a new one
--                               is made). `changes`: { key = value }; E.NIL unsets a key (its
--                               value becomes `nil`, the line and its comment stay)
--   E.verify(old, new, changes) -> true, or nil and why: both texts load and run, every changed
--                               key reads back as asked and every other key is unchanged
--   E.serialize(value)       -> Lua source for a string, number, boolean, nil, or a table of those
--
-- What it reads: the top-level statements of the returned function's body. `key = value` (with the
-- parameter `_ENV`) and `P.key = value` (with any parameter P) are settings. A key also assigned
-- inside a block (`if night then ink = ... end`), or in a multiple assignment, is refused: the
-- window can't know which one wins, so the owner changes it by hand. A key assigned twice at the top
-- has its last assignment rewritten (the one that wins). Pure Lua, no IO: tested with plain lua5.4
-- (rigs/settingswin/luaedit_test.lua).
local E = {}

E.NIL = setmetatable({}, { __tostring = function() return "nil" end })

-- ---------------------------------------------------------------------------------------------
-- Lexer: tokens { t = kind, v = text, s = first byte, e = last byte }. Kinds: "name", "kw",
-- "num", "str", "op". Comments and whitespace are skipped.
local KW = {}
for w in ("and break do else elseif end false for function goto if in local nil not or repeat return then true until while"):gmatch("%a+") do
    KW[w] = true
end
local OPS = { "...", "..", "==", "~=", "<=", ">=", "<<", ">>", "//", "::" }

local function long_bracket(src, i)
    -- At `[`: returns the end of a long bracket opened here, or nil when this is no long bracket.
    local eq = src:match("^%[(=*)%[", i)
    if not eq then return nil end
    local close = "]" .. eq .. "]"
    local _, e = src:find(close, i + #eq + 2, true)
    if not e then return false end
    return e
end

function E.lex(src)
    local toks, i, n = {}, 1, #src
    while i <= n do
        local c = src:sub(i, i)
        if c:match("%s") then
            i = i + 1
        elseif src:sub(i, i + 1) == "--" then
            local e = src:sub(i + 2, i + 2) == "[" and long_bracket(src, i + 2) or nil
            if e == false then return nil, "an unclosed long comment" end
            if e then
                i = e + 1
            else
                local nl = src:find("\n", i, true)
                i = nl and nl + 1 or n + 1
            end
        elseif c == "\"" or c == "'" then
            local j = i + 1
            while true do
                local d = src:sub(j, j)
                if d == "" or d == "\n" then return nil, "an unclosed string" end
                if d == "\\" then
                    -- \z skips following whitespace, a backslash-newline continues; both fine to skip
                    j = j + 2
                elseif d == c then
                    break
                else
                    j = j + 1
                end
            end
            toks[#toks + 1] = { t = "str", s = i, e = j }
            i = j + 1
        elseif c == "[" and long_bracket(src, i) ~= nil then
            local e = long_bracket(src, i)
            if e == false then return nil, "an unclosed long string" end
            toks[#toks + 1] = { t = "str", s = i, e = e }
            i = e + 1
        elseif c:match("[%a_]") then
            local w = src:match("^[%w_]+", i)
            toks[#toks + 1] = { t = KW[w] and "kw" or "name", v = w, s = i, e = i + #w - 1 }
            i = i + #w
        elseif c:match("%d") or (c == "." and src:sub(i + 1, i + 1):match("%d")) then
            local w = src:match("^0[xX][%x%.]*[pP][%+%-]?%d+", i) or src:match("^0[xX][%x%.]*", i)
                or src:match("^[%d%.]*[eE][%+%-]?%d+", i) or src:match("^[%d%.]+", i)
            toks[#toks + 1] = { t = "num", v = w, s = i, e = i + #w - 1 }
            i = i + #w
        else
            local op
            for _, o in ipairs(OPS) do
                if src:sub(i, i + #o - 1) == o then op = o; break end
            end
            op = op or c
            toks[#toks + 1] = { t = "op", v = op, s = i, e = i + #op - 1 }
            i = i + #op
        end
    end
    return toks
end

-- ---------------------------------------------------------------------------------------------
-- Expressions: from token k, the index of the expression's last token (nil when none starts here).
local OPEN, CLOSE = { ["("] = ")", ["["] = "]", ["{"] = "}" }, {}
for o, c in pairs(OPEN) do CLOSE[c] = o end
local BINOP = {}
for _, o in ipairs({ "+", "-", "*", "/", "//", "%", "^", "..", "==", "~=", "<", "<=", ">", ">=", "&", "|", "~", "<<", ">>" }) do
    BINOP[o] = true
end
local UNOP = { ["-"] = true, ["#"] = true, ["~"] = true }
local BLOCK_OPEN = { ["function"] = true, ["if"] = true, ["do"] = true, ["repeat"] = true }
local BLOCK_CLOSE = { ["end"] = true, ["until"] = true }

local function is(tok, kind, v) return tok and tok.t == kind and (v == nil or tok.v == v) end

-- The index of the token closing the bracket opened at k.
local function balance(toks, k)
    local depth = 0
    for j = k, #toks do
        local t = toks[j]
        if t.t == "op" and OPEN[t.v] then depth = depth + 1
        elseif t.t == "op" and CLOSE[t.v] then
            depth = depth - 1
            if depth == 0 then return j end
        end
    end
end

-- The `end` closing the block opened by the keyword at k (a `function`, `if`, `do`, `repeat`).
local function block_end(toks, k)
    local depth = 0
    for j = k, #toks do
        local t = toks[j]
        if t.t == "kw" and BLOCK_OPEN[t.v] then depth = depth + 1
        elseif t.t == "kw" and BLOCK_CLOSE[t.v] then
            depth = depth - 1
            if depth == 0 then return j end
        end
    end
end

local function expr_end(toks, k)
    local need, last, j = true, nil, k
    while j <= #toks do
        local t = toks[j]
        if need then
            if t.t == "op" and UNOP[t.v] or is(t, "kw", "not") then
                j = j + 1
            elseif t.t == "op" and (t.v == "(" or t.v == "{") then
                local c = balance(toks, j)
                if not c then return nil end
                last, j, need = c, c + 1, false
            elseif is(t, "kw", "function") then
                local c = block_end(toks, j)
                if not c then return nil end
                last, j, need = c, c + 1, false
            elseif t.t == "name" or t.t == "num" or t.t == "str" or is(t, "op", "...")
                or is(t, "kw", "nil") or is(t, "kw", "true") or is(t, "kw", "false") then
                last, j, need = j, j + 1, false
            else
                return nil
            end
        else
            if t.t == "op" and (t.v == "." or t.v == ":") then
                if not is(toks[j + 1], "name") then return nil end
                last, j = j + 1, j + 2
            elseif t.t == "op" and (t.v == "[" or t.v == "(" or t.v == "{") then
                local c = balance(toks, j)
                if not c then return nil end
                last, j = c, c + 1
            elseif t.t == "str" then
                last, j = j, j + 1
            elseif (t.t == "op" and BINOP[t.v]) or is(t, "kw", "and") or is(t, "kw", "or") then
                need, j = true, j + 1
            else
                break
            end
        end
    end
    if need then return nil end
    return last
end

-- ---------------------------------------------------------------------------------------------
-- The file's shape: `return function(P) <body> end`, with nothing but comments after it (code
-- before the `return` is allowed). Returns { param, body_from (token index), close (the `end`),
-- keys = { key = { top = {assignments}, nested = true?, multi = true? } }, indent }.
function E.scan(src)
    local toks, err = E.lex(src)
    if not toks then return nil, err end
    -- The last `return function (`.
    local r
    for k = #toks - 3, 1, -1 do
        if is(toks[k], "kw", "return") and is(toks[k + 1], "kw", "function") and is(toks[k + 2], "op", "(") then r = k; break end
    end
    if not r then return nil, "no `return function(_ENV) ... end` in the file" end
    local param = toks[r + 3]
    if not is(param, "name") or not is(toks[r + 4], "op", ")") then
        return nil, "the returned function must take one parameter, as `function(_ENV)`"
    end
    local close = block_end(toks, r + 1)
    if not close then return nil, "the returned function has no closing `end`" end
    if close ~= #toks then return nil, "code after the returned function's `end`" end
    local info = { param = param.v, body_from = r + 5, close = close, keys = {}, toks = toks }
    local function key(name)
        local k = info.keys[name]
        if not k then k = { top = {} }; info.keys[name] = k end
        return k
    end
    local depth, j = 0, r + 5
    while j < close do
        local t = toks[j]
        if t.t == "kw" and BLOCK_OPEN[t.v] then
            depth = depth + 1
            j = j + 1
        elseif t.t == "kw" and BLOCK_CLOSE[t.v] then
            depth = depth - 1
            j = j + 1
        elseif t.t == "op" and OPEN[t.v] then
            -- A bracket at statement level (a call's arguments, an index): skip it whole, so a table
            -- constructor's `k = v` is never read as a statement.
            j = (balance(toks, j) or close) + 1
        elseif t.t == "name" and is(toks[j + 1], "op", "=") then
            local prev, name, style = toks[j - 1], t.v, "global"
            if is(prev, "op", ".") then
                local base = toks[j - 2]
                if is(base, "name", info.param) and not is(toks[j - 3], "op", ".") and not is(toks[j - 3], "op", ":") then
                    style = "field"
                else
                    name = nil -- some other table's field
                end
            elseif info.param ~= "_ENV" then
                name = nil -- a global, not a setting, when the parameter isn't _ENV
            end
            if is(prev, "kw", "for") then
                name = nil -- a numeric for's control variable
            end
            if is(prev, "kw", "local") then name = nil end
            if is(prev, "op", ",") then
                -- `a, b = ...`: every name in the list is refused, the earlier ones included.
                if name then key(name).multi = true end
                local q = j - 1
                while is(toks[q], "op", ",") and is(toks[q - 1], "name") do
                    local nm = toks[q - 1].v
                    if info.param == "_ENV" or (is(toks[q - 2], "op", ".") and is(toks[q - 3], "name", info.param)) then
                        key(nm).multi = true
                    end
                    q = q - 2
                    if is(toks[q], "op", ".") then q = q - 2 end
                end
                name = nil
            end
            local last = expr_end(toks, j + 2)
            if not last then return nil, string.format("can't read the value given to `%s`", t.v) end
            if is(toks[last + 1], "op", ",") and name then key(name).multi = true end
            if name then
                if depth > 0 then
                    key(name).nested = true
                else
                    local a = key(name).top
                    a[#a + 1] = { first = j + 2, last = last, style = style, line_start = (style == "field") and j - 2 or j }
                end
            end
            j = last + 1
        else
            j = j + 1
        end
    end
    -- The indent new lines take: the last top-level statement's, else four spaces.
    info.indent = "    "
    for _, k in pairs(info.keys) do
        for _, a in ipairs(k.top) do
            local s = toks[a.line_start].s
            local ls = s
            while ls > 1 and src:sub(ls - 1, ls - 1) ~= "\n" do ls = ls - 1 end
            local ind = src:sub(ls, s - 1)
            if ind:match("^[ \t]*$") then info.indent = ind end
        end
    end
    return info
end

-- ---------------------------------------------------------------------------------------------
-- Values to source.
local function ident(s) return type(s) == "string" and s:match("^[%a_][%w_]*$") and not KW[s] end
local ORDER = { city = 1, lat = 2, lon = 3 }

function E.serialize(v)
    if v == nil or v == E.NIL then return "nil" end
    local t = type(v)
    if t == "string" then return (string.format("%q", v):gsub("\\\n", "\\n")) end
    if t == "boolean" then return tostring(v) end
    if t == "number" then
        if v ~= v or v == math.huge or v == -math.huge then error("luaedit: can't write " .. tostring(v)) end
        if math.type(v) == "integer" then return tostring(v) end
        if v == math.floor(v) and math.abs(v) < 2 ^ 53 then return string.format("%d", v) end
        return string.format("%.10g", v)
    end
    if t == "table" then
        local parts, n = {}, #v
        for i = 1, n do parts[#parts + 1] = E.serialize(v[i]) end
        local keys = {}
        for k in pairs(v) do
            if not (math.type(k) == "integer" and k >= 1 and k <= n) then keys[#keys + 1] = k end
        end
        table.sort(keys, function(a, b)
            local oa, ob = ORDER[a] or 99, ORDER[b] or 99
            if oa ~= ob then return oa < ob end
            return tostring(a) < tostring(b)
        end)
        for _, k in ipairs(keys) do
            local ks = ident(k) and k or ("[" .. E.serialize(k) .. "]")
            parts[#parts + 1] = ks .. " = " .. E.serialize(v[k])
        end
        if #parts == 0 then return "{}" end
        return "{ " .. table.concat(parts, ", ") .. " }"
    end
    error("luaedit: can't write a " .. t)
end

-- ---------------------------------------------------------------------------------------------
E.TEMPLATE = [[
-- Ink: the owner's settings, the same shape as the repo's shell/settings.lua and applied after it.
-- Save by hand to apply. The settings window rewrites only the values it changes and keeps every
-- other line, these comments included.
return function(_ENV)
end
]]

function E.apply(src, changes)
    if src == nil or src:match("^%s*$") then src = E.TEMPLATE end
    local info, err = E.scan(src)
    if not info then return nil, err end
    local toks = info.toks
    local edits, adds = {}, {}
    local names = {}
    for k in pairs(changes) do names[#names + 1] = k end
    table.sort(names)
    for _, k in ipairs(names) do
        if not ident(k) then return nil, "not a setting name: " .. tostring(k) end
        local v = changes[k]
        local ok, code = pcall(E.serialize, v)
        if not ok then return nil, tostring(code) end
        local kinfo = info.keys[k]
        if kinfo and kinfo.nested then return nil, string.format("`%s` is set inside a block in the file; change it there by hand", k) end
        if kinfo and kinfo.multi then return nil, string.format("`%s` is set in a multiple assignment; change it by hand", k) end
        local top = kinfo and kinfo.top or {}
        if #top > 0 then
            local a = top[#top]
            edits[#edits + 1] = { s = toks[a.first].s, e = toks[a.last].e, code = code }
        elseif v ~= E.NIL and v ~= nil then
            local lhs = info.param == "_ENV" and k or (info.param .. "." .. k)
            adds[#adds + 1] = info.indent .. lhs .. " = " .. code
        end
    end
    -- Additions go before the closing `end`: on its own line when it starts one, else on new lines.
    local close = toks[info.close]
    if #adds > 0 then
        local ls = close.s
        while ls > 1 and src:sub(ls - 1, ls - 1):match("[ \t]") do ls = ls - 1 end
        local block = table.concat(adds, "\n") .. "\n"
        if ls == 1 or src:sub(ls - 1, ls - 1) == "\n" then
            edits[#edits + 1] = { s = ls, e = ls - 1, code = block }
        else
            edits[#edits + 1] = { s = close.s, e = close.s - 1, code = "\n" .. block }
        end
    end
    table.sort(edits, function(a, b) return a.s > b.s end)
    local out = src
    for _, ed in ipairs(edits) do out = out:sub(1, ed.s - 1) .. ed.code .. out:sub(ed.e + 1) end
    return out
end

-- ---------------------------------------------------------------------------------------------
-- Runs a settings text as the shell does (the chunk returns a function, run against a table) and
-- returns that table, or nil and why. The chunk sees the ordinary globals; the function only the
-- table, as in the shell.
function E.run(src, env)
    if src == nil or src:match("^%s*$") then return {} end
    local chunk, err = load(src, "=settings.lua", "t", setmetatable({}, { __index = env or _G }))
    if not chunk then return nil, err end
    local ok, f = pcall(chunk)
    if not ok then return nil, tostring(f) end
    if type(f) ~= "function" then return nil, "the file doesn't return a function" end
    local S = {}
    local ran, rerr = pcall(f, S)
    if not ran then return nil, tostring(rerr) end
    return S
end

local function same(a, b)
    if type(a) ~= type(b) then return false end
    if type(a) == "function" then return true end -- the two runs' closures: equal by construction
    if type(a) ~= "table" then return a == b end
    for k, v in pairs(a) do if not same(v, b[k]) then return false end end
    for k in pairs(b) do if a[k] == nil then return false end end
    return true
end
E.same = same

function E.verify(old, new, changes, env)
    local was, err = E.run(old, env)
    if not was then return nil, "the file as it is doesn't run: " .. err end
    local now, err2 = E.run(new, env)
    if not now then return nil, "the edited file wouldn't run: " .. err2 end
    for k, v in pairs(changes) do
        local want = v
        if v == E.NIL then want = nil end
        if not same(now[k], want) then return nil, string.format("`%s` wouldn't read back as set", k) end
    end
    for k, v in pairs(was) do
        if changes[k] == nil and not same(v, now[k]) then return nil, string.format("`%s` would change too", k) end
    end
    for k, v in pairs(now) do
        if changes[k] == nil and was[k] == nil and v ~= nil then return nil, string.format("`%s` would appear", k) end
    end
    return true
end

-- Both steps: the new text, or nil and why.
function E.edit(old, changes, env)
    local new, err = E.apply(old, changes)
    if not new then return nil, err end
    local ok, verr = E.verify(old, new, changes, env)
    if not ok then return nil, verr end
    return new
end

return E
