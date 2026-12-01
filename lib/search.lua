-- The launcher's search, ported from the owner's launcher (~/.config/mantle/modules/global/
-- launcher/: apps.lua, calc.lua, currency.lua, web.lua), behaviour only. Pure Lua: no signal, no
-- capability, no clock but the `now` passed in. `fuzzy` is the engine's global, taken from `_G` when
-- called, so a plain `lua` test can stand one in (rigs/launcher/search_test.lua).
--
--   S.index(applications)        the shown entries with their fields lowercased once
--   S.rank(index, needle, usage, now)   every match, best first: { apps, best }
--   S.calc(text)                 an arithmetic answer, or nil
--   S.currency(text, rates, at, weak, now)   a conversion, or nil
--   S.web(text)                  a link to open or a web search, always
--   S.trim(text)
--
-- A special answer (calc, currency, web) is { kind, title, detail, verb, payload }: what Enter does
-- (`verb`) to `payload`.
local S = {}

function S.trim(s) return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")) end

-- 1234567 -> "1,234,567"; keeps a sign and anything after a point.
function S.thousands(s)
    local sign, int, rest = tostring(s):match("^([%-]?)(%d+)(.*)$")
    if not int then return tostring(s) end
    int = int:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
    return sign .. int .. rest
end

-- ---------------------------------------------------------------------------------------------
-- Apps (apps.lua). Ranked field by field: joining fields would let a query borrow letters from a
-- long comment and return unrelated apps.

local function field_score(text, needle, weight)
    if text == "" then return -1 end
    if text == needle then return 5000 + weight end
    if text:sub(1, #needle) == needle then return 4000 + weight - math.min(99, #text - #needle) end
    local start = text:find(needle, 1, true)
    if start then
        if text:sub(start - 1, start - 1):match("[%s%-%_%.%/]") then return 3000 + weight end
        return 2000 + weight - math.min(99, start - 1)
    end
    local fz = rawget(_G, "fuzzy")
    return (fz and fz(text, needle)) and 1000 + weight - math.min(99, #text - #needle) or -1
end

-- Launch count plus a stepped recency bonus: a log keeps a hundred launches from burying last
-- hour's, and the steps need no decay job.
function S.usage_of(usage, now, id)
    local entry = usage[id]
    if type(entry) ~= "table" then return 0 end
    local age = now - (tonumber(entry.last) or 0)
    local recency = age < 3600 and 8 or age < 86400 and 6 or age < 604800 and 4 or age < 2592000 and 2 or 0
    return math.log((tonumber(entry.count) or 0) + 1, 2) + recency
end

-- The shown entries with their fields lowercased once per change of the desktop entries, not per
-- keystroke (the owner measured lowering on every query overrunning the budget).
function S.index(applications)
    local index = {}
    for _, app in ipairs((applications or {}).entries or {}) do
        if not app.no_display then
            index[#index + 1] = {
                app = app,
                name = (app.name or ""):lower(),
                generic_name = (app.generic_name or ""):lower(),
                keywords = table.concat(app.keywords or {}, " "):lower(),
                id = (app.id or ""):lower(),
            }
        end
    end
    return index
end

-- Every match, best first; an empty query matches everything, most used first. Usage breaks score
-- ties, but never outranks a better field match. `best` lets a bare currency code yield to a strong
-- app match.
function S.rank(index, needle, usage, now)
    usage = usage or {}
    local scored, best = {}, 0
    for _, entry in ipairs(index) do
        local app = entry.app
        local value = needle == "" and 0 or math.max(
            field_score(entry.name, needle, 80),
            field_score(entry.generic_name, needle, 60),
            field_score(entry.keywords, needle, 40),
            field_score(entry.id, needle, 20))
        if value >= 0 then
            scored[#scored + 1] = { app = app, score = value, usage = S.usage_of(usage, now, app.id) }
            best = math.max(best, value)
        end
    end
    table.sort(scored, function(a, b)
        if a.score ~= b.score then return a.score > b.score end
        if a.usage ~= b.usage then return a.usage > b.usage end
        if a.app.name ~= b.app.name then return a.app.name < b.app.name end
        return a.app.id < b.app.id
    end)
    local apps = {}
    for i, e in ipairs(scored) do apps[i] = e.app end
    return { apps = apps, best = best }
end

-- ---------------------------------------------------------------------------------------------
-- The calculator (calc.lua): an arithmetic query becomes one answer whose Enter copies it, in
-- floating point. `load` is guarded twice: the allowlist admits no identifier, and the empty `_ENV`
-- leaves nothing to reach. `--` and `//` pass the allowlist but Lua reads them as a comment and floor
-- division, so they are refused. Rewrites: `**` to `^`, a leading unary `+` dropped, `N%` to
-- `(N/100)`, and integers gain `.0` because Lua integers wrap.

local ALLOWED = "^[%d%s%+%-%*/%(%)%.,%%%^]+$"

function S.calc(input)
    if not input:match(ALLOWED) or not input:match("%d") or not input:match("[%+%-%*/%^%%]") then return nil end
    if input:find("--", 1, true) or input:find("//", 1, true) then return nil end
    local expression = input
        :gsub(",", "")
        :gsub("%*%*", "^")
        :gsub("^%s*%+", "")
        :gsub("(%d+%.?%d*)%%", "(%1/100)")
        :gsub("%d+%.?%d*", function(number)
            return number:find(".", 1, true) and number or (number .. ".0")
        end)
    local chunk = load("return " .. expression, "=calc", "t", {})
    if not chunk then return nil end
    local ok, value = pcall(chunk)
    if not ok or type(value) ~= "number" or value ~= value or math.abs(value) == math.huge then return nil end
    -- Twelve significant digits; `%g` drops trailing zeros.
    local result = value == math.floor(value) and S.thousands(string.format("%.0f", value))
        or string.format("%.12g", value)
    return { kind = "calc", title = result, detail = input, verb = "copy", payload = result }
end

-- ---------------------------------------------------------------------------------------------
-- Currency (currency.lua): "50 usd to egp" becomes one answer whose Enter copies the converted
-- amount. Rates are USD-based (the owner's source), fetched by the launcher.

S.CURRENCY_URL = "https://cdn.jsdelivr.net/npm/@fawazahmed0/currency-api@latest/v1/currencies/usd.json"
local SYMBOLS = { ["$"] = "usd", ["€"] = "eur", ["£"] = "gbp", ["¥"] = "jpy", ["₹"] = "inr", ["₿"] = "btc" }
-- Matched against a lowercased query; the earliest match wins.
local SEPARATORS = { "%s+to%s*", "%s+in%s*", "%s*%->%s*", "%s*=>%s*", "%s*=%s*" }

-- A currency code is three to five letters, or one of the symbols.
local function code_of(token)
    return SYMBOLS[token] or (token:match("^%a%a%a%a?%a?$") and token:lower())
end

-- Every separator position, earliest first, until the tail reads as a currency (`in` also matches
-- inside `inr`). An empty tail passes: a trailing separator names no target.
local function split(text)
    for at = 1, #text do
        for _, sep in ipairs(SEPARATORS) do
            local from, to = text:find("^" .. sep, at)
            local target = from and text:sub(to + 1)
            if target and (target == "" or code_of(target)) then return text:sub(1, from - 1), target end
        end
    end
end

-- "50 usd", "$50", "50$"... a bare "usd" only when `implicit` says so.
local function parse_source(text, implicit)
    text = S.trim(text)
    local amount, token = text:match("^(%d+%.?%d*)%s*(.+)$")
    if amount then
        local code = code_of(token)
        return code and tonumber(amount) or nil, code
    end
    for symbol, code in pairs(SYMBOLS) do
        if text:sub(1, #symbol) == symbol then
            local rest = S.trim(text:sub(#symbol + 1))
            if rest == "" then return 1, code end
            return rest:match("^%d+%.?%d*$") and tonumber(rest) or nil, code
        end
    end
    if implicit then
        local code = code_of(text)
        if code then return 1, code end
    end
    return nil, nil
end

-- "updated 3 h ago", from a unix time.
local function age(at, now)
    if not at or at == 0 then return "" end
    local d = math.max(0, now - at)
    if d < 3600 then return ", updated " .. math.floor(d / 60) .. " min ago" end
    if d < 86400 then return ", updated " .. math.floor(d / 3600) .. " h ago" end
    return ", updated " .. math.floor(d / 86400) .. " d ago"
end

-- `weak`: no app matches well, so a bare code with no amount and no separator may claim the row.
function S.currency(query, rates, updated_at, weak, now)
    local text = S.trim(query):lower()
    local source, target = split(text)
    local amount, from = parse_source(source or text, source ~= nil or weak)
    if not (amount and from) then return nil end
    -- No target: EGP, or USD from EGP (the owner's default pair).
    local to = (target or "") == "" and (from == "egp" and "usd" or "egp") or code_of(target or "")
    if not to or from == to then return nil end
    rates = rates or {}
    local fr, tr = tonumber(rates[from]), tonumber(rates[to])
    if not fr or not tr or fr <= 0 or tr <= 0 then return nil end
    local converted = (amount / fr) * tr
    if converted ~= converted or converted == math.huge then return nil end
    local result
    if math.abs(converted) < 0.01 and converted ~= 0 then
        result = string.format("%.6g", converted)
    else
        local decimals = converted >= 100 and 2 or (converted >= 1 and 4 or 6)
        result = S.thousands(string.format("%." .. decimals .. "f", converted))
    end
    return { kind = "currency", title = result .. " " .. to:upper(),
        detail = string.format("%.14g %s%s", amount, from:upper(), age(updated_at, now)), verb = "copy", payload = result }
end

-- ---------------------------------------------------------------------------------------------
-- The web (web.lua): hostname-shaped input opens as a link; any other query searches the web.

S.ENGINE = "DuckDuckGo"
local SEARCH_URL = "https://duckduckgo.com/?q="

function S.web(text)
    local is_url = text:match("^https?://[^%s]+$") ~= nil or text:match("^[%w%-]+%.[%w%-%.]+[%w]/?[^%s]*$") ~= nil
    local target = is_url and (text:match("^https?://") and text or "https://" .. text)
        or SEARCH_URL .. text:gsub("[^%w%-_%.~]", function(c) return string.format("%%%02X", c:byte()) end)
    return { kind = "web", title = is_url and (target:gsub("^https?://", "")) or text,
        detail = is_url and "link" or S.ENGINE, verb = is_url and "open" or "search", payload = target }
end

return S
