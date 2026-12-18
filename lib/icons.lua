-- Icons in one ink, by the owner's pick from rigs/icons (DESIGN.md): the theme's `-symbolic` icon
-- when it has one, else the colour icon, both through shaders/oneink.frag ("cut", auto polarity),
-- which draws a symbolic icon as one flat mark and a colour one as a ring with its glyph.
--
-- Lua can't ask whether an icon name exists (an engine gap), so the `*-symbolic.svg` names in the
-- active theme, what it inherits and hicolor are listed with `find` on each evaluation that starts
-- the config (about 4 400 names here, under 0.1 s; a reload resets Lua globals, so it lists again).
-- Until the list lands, a name draws as itself.
local Pal = require("lib.palette")
local M = {}

local IX = {}
local ready = state("icons_ready", 0)
local HOME = os.getenv("HOME") or "/"

local function theme_name(done)
    local function from(ini) return ini and ini:match("gtk%-icon%-theme%-name%s*=%s*([^\r\n]+)") end
    file.read(HOME .. "/.config/gtk-4.0/settings.ini", function(a)
        if from(a) then return done((from(a):gsub("%s+$", ""))) end
        file.read(HOME .. "/.config/gtk-3.0/settings.ini", function(b)
            done(((from(b) or "hicolor"):gsub("%s+$", "")))
        end)
    end)
end

local function build()
    theme_name(function(theme)
        file.read("/usr/share/icons/" .. theme .. "/index.theme", function(it)
            local chain = { theme }
            for t in ((it and it:match("\nInherits%s*=%s*([^\r\n]+)")) or ""):gmatch("[^,%s]+") do chain[#chain + 1] = t end
            chain[#chain + 1] = "hicolor"
            local args = {}
            for _, t in ipairs(chain) do
                for _, b in ipairs({ HOME .. "/.local/share/icons/", HOME .. "/.icons/", "/usr/local/share/icons/", "/usr/share/icons/" }) do
                    args[#args + 1] = b .. t
                end
            end
            for _, a in ipairs({ "-name", "*-symbolic.svg", "-printf", "%f\n" }) do args[#args + 1] = a end
            process.capture("find", args, function(out)
                -- nil: a reload or a failed spawn. The next evaluation lists again. (Missing
                -- directories make find exit 1; its stdout still holds the names.)
                if out == nil then return end
                local has = {}
                for line in (out or ""):gmatch("[^\n]+") do has[(line:gsub("%.svg$", ""))] = true end
                IX.has = has
                ready:set(ready:get() + 1)
            end)
        end)
    end)
end
-- A reload during the listing ends it (on_done(nil)), so every evaluation without the list asks again.
if not IX.has then build() end

-- The name to draw for `n`: a path or a symbolic name as it is, else `n-symbolic` when the theme has
-- it, else `n`. "" for none.
function M.pick(n)
    if type(n) ~= "string" or n == "" then return "" end
    if n:sub(1, 1) == "/" or n:match("%-symbolic$") then return n end
    if IX.has and IX.has[n .. "-symbolic"] then return n .. "-symbolic" end
    return n
end

-- How many symbolic names the index holds (nil while it is being listed), for tests.
function M.count()
    if not IX.has then return nil end
    local n = 0
    for _ in pairs(IX.has) do n = n + 1 end
    return n
end

-- Icon `n` (a theme name or a path, or a signal of one) in one ink of role `role` (default "pen"),
-- `size` px square.
function M.ink(n, size, role)
    role = role or "pen"
    local name
    if type(n) == "userdata" then
        name = computed({ ready, n }, function(_, v) return M.pick(v) end)
    else
        name = ready:map(function() return M.pick(n) end)
    end
    return rect {
        width = size, height = size, hittable = false,
        children = { icon { name = name, size = size } },
        effect = { shader = { source = mantle.config_dir .. "/shaders/oneink.frag",
            params = { mark = Pal.rgb(Pal.DAY[role]), mark_n = Pal.rgb(Pal.NIGHT[role]), rimw = 1.2 }, progress = Pal.progress } },
        animate = { effect = Pal.fade },
    }
end

-- An app or tray item with no icon: its initial, in a ring of role `role` (default "pen") from
-- palette signal `pal`, optionally animated with `fade`.
function M.initial(name, size, role, pal, fade)
    local Pen = require("lib.pen")
    local s = tostring(name or "?")
    local ch = s:match("[%z\1-\127\194-\244][\128-\191]*") or "?"
    local col = Pal.role(pal, role or "pen")
    return rect { width = size, height = size, hittable = false, children = {
        rect { width = size - 2, height = size - 2, translate = { x = 1, y = 1 }, radius = 8192,
            border_width = 1.6, border_color = col, animate = fade and { border_color = fade } or nil },
        rect { width = size, height = size * 1.5, translate = { x = 0, y = -size * 0.25 }, children = {
            text { content = ch:upper(), font = Pen.SERIF, font_size = size * 0.58, foreground = col, width = size,
                text_align = "center", align_v = "center", animate = fade and { foreground = fade } or nil,
                translate = { x = 0, y = size * 0.58 * Pen.OPTICAL } } } },
    } }
end

return M
