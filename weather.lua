-- The weather on the stroke (SCOPE.md: "a city the owner sets; no IP lookup"): Open-Meteo's
-- current weather for the settings' `weather = { city = "Cairo", lat = 30.04, lon = 31.24 }`,
-- drawn by lib/glyphs.lua's weather drawings with the temperature (shell/marks.lua places it). No
-- setting, or one without numeric lat and lon, means no weather: nothing is fetched or drawn.
--
-- Fetching: `curl` through `process.capture`, at most once every 30 minutes, whatever reloads or
-- respawns happen. The cache file holds the last reading (`at`) and the last attempt (`attempt`),
-- keyed by the place, and a fetch is decided only once that file has been read: a reload rereads
-- nothing (the named state `weather_cache` keeps it), a respawn reads the file first. An attempt is
-- stamped before curl runs, so one killed by a reload still counts. A failed fetch keeps the last
-- reading.
--
-- The cache: `${XDG_CACHE_HOME:-~/.cache}/ink/weather.json`; under INK_DRY the checkout's
-- `build/marks/weather.json`, so a bed never writes the live shell's file (a fixture goes there).
local Gl = require("lib.glyphs")
local Act = require("lib.act")
local M = {}

M.EVERY = 30 * 60 -- seconds between attempts
local URL = "https://api.open-meteo.com/v1/forecast?latitude=%s&longitude=%s&current_weather=true"

---@type StateSignal<table|false>
local cache = state("weather_cache", false) -- { key, at, attempt, city, cw = { code, is_day, temp, time } }

local function path()
    if Act.dry then return (mantle.config_dir:gsub("/[^/]+$", "")) .. "/build/marks/weather.json" end
    local xdg = os.getenv("XDG_CACHE_HOME")
    if xdg and xdg:sub(1, 1) == "/" then return xdg .. "/ink/weather.json" end
    return "~/.cache/ink/weather.json"
end
M.path = path

---@type { city: string, lat: string, lon: string, key: string }?
local place = nil -- { city, lat, lon, key } from the settings, or nil
local warned = false

local function now() return os.time() end

local function write(c)
    cache:set(c)
    file.write(path(), json.encode(c), nil, function(ok, err)
        if ok == nil then log.warn("weather: cache not written: " .. tostring(err)) end
    end)
end

local tick
-- `p` is the place at the call: a reply that lands after the settings moved the city is filed
-- under the city it was asked for.
local function fetch(p)
    local c = cache:get()
    local t = now()
    local stamped = {}
    for k, v in pairs(type(c) == "table" and c or {}) do stamped[k] = v end
    stamped.key, stamped.attempt, stamped.city = p.key, t, p.city
    stamped.at = stamped.at or 0
    write(stamped)
    local url = string.format(URL, p.lat, p.lon)
    process.capture("curl", { "-fsS", "--max-time", "15", url }, function(out, code)
        if code == nil then return end -- a reload or a failed spawn: the attempt is stamped anyway
        local ok, d = false, nil
        if code == 0 and out then ok, d = pcall(json.decode, out) end
        local cw = ok and type(d) == "table" and type(d.current_weather) == "table" and d.current_weather or nil
        if cw and tonumber(cw.weathercode) and tonumber(cw.temperature) then
            local t2 = now()
            write({ key = p.key, at = t2, attempt = t2, city = p.city,
                cw = { code = tonumber(cw.weathercode), is_day = tonumber(cw.is_day), temp = tonumber(cw.temperature), time = cw.time } })
        else
            log.warn(string.format("weather: no reading for %s (curl exit %s)", p.city, tostring(code)))
        end
        tick()
    end)
end

-- Fetch now if the last attempt is old enough, else come back when it is.
tick = function()
    if not place then return end
    local c = cache:get()
    if type(c) ~= "table" or c.key ~= place.key then return end
    local last = math.max(tonumber(c.at) or 0, tonumber(c.attempt) or 0)
    local wait = last + M.EVERY - now()
    if wait <= 0 then fetch(place) else timer(math.floor(wait * 1000) + 500, tick) end
end

-- Reads the settings' `weather` table. Call once per evaluation.
function M.setup(w)
    place = nil
    if type(w) == "table" and tonumber(w.lat) and tonumber(w.lon) then
        local lat, lon = tonumber(w.lat), tonumber(w.lon)
        if lat >= -90 and lat <= 90 and lon >= -180 and lon <= 180 then
            place = { city = type(w.city) == "string" and w.city or "", lat = string.format("%.4f", lat), lon = string.format("%.4f", lon) }
            place.key = place.lat .. "," .. place.lon
        end
    end
    if w ~= nil and not place and not warned then
        warned = true
        log.warn("weather: the setting needs numeric lat and lon: weather = { city = \"Cairo\", lat = 30.04, lon = 31.24 }")
    end
    if not place then return end
    local c = cache:get()
    if type(c) == "table" and c.key == place.key then return tick() end
    file.read(path(), function(text)
        local ok, d = false, nil
        if text then ok, d = pcall(json.decode, text) end
        if ok and type(d) == "table" and d.key == place.key then cache:set(d)
        else cache:set({ key = place.key, at = 0, attempt = 0, city = place.city }) end
        tick()
    end)
end

-- The glyph's state (lib/glyphs.lua's weather_state): "none" without a setting or a reading.
-- `fake`: a dry shell's stand-in reading ({ code, is_day, temp }), or nil.
function M.state(fake)
    return computed({ cache, fake }, function(c, f)
        if Act.dry and type(f) == "table" and type(f.weather) == "table" then
            local x = f.weather
            return Gl.weather_state(x.code, x.is_day, x.temp)
        end
        if not place or type(c) ~= "table" or c.key ~= place.key or type(c.cw) ~= "table" then return { kind = "none" } end
        return Gl.weather_state(c.cw.code, c.cw.is_day, c.cw.temp)
    end, { kind = "none" })
end

local WORDS = { clear_day = "clear", clear_night = "clear", clouds = "cloudy", fog = "fog", rain = "rain", snow = "snow",
    storm = "storm" }

-- The tooltip: the city, the temperature, the sky and when it was read.
function M.tip(st)
    return computed({ st, cache }, function(s, c)
        if not s or s.kind == "none" then return "" end
        local parts = {}
        local city = place and place.city or ""
        if city ~= "" then parts[#parts + 1] = city end
        if s.temp then parts[#parts + 1] = (string.format("%d °C", math.floor(s.temp + 0.5)):gsub("^%-", "−")) end
        parts[#parts + 1] = WORDS[s.kind] or s.kind
        if type(c) == "table" and tonumber(c.at) and c.at > 0 then parts[#parts + 1] = os.date("at %H:%M", c.at) end
        return table.concat(parts, "  ·  ")
    end, "")
end

function M.report()
    local c = cache:get()
    return { on = place ~= nil, place = place or false, path = path(), cache = c or false,
        next = (place and type(c) == "table") and (math.max(tonumber(c.at) or 0, tonumber(c.attempt) or 0) + M.EVERY - now()) or false }
end

return M
