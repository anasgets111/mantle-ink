-- The background: Ink's paper, and over it the wallpaper redrawn as ink (rigs/paper's pen v3, the
-- owner's pick), when `settings.lua` names one with `wallpaper = "/abs/path"`.
--
-- The picture never reaches the renderer: prep.py, a child process (`process.capture`, off the
-- renderer, niced, numpy capped at 4 threads), redraws it once per picture and screen size into
-- two screen-sized PNGs under ${XDG_CACHE_HOME:-~/.cache}/ink/paper/, and the shader samples those
-- (ENGINE.md: a shader's image decodes on the renderer's main thread, 840 ms for a 7680x4320 JPEG).
-- Until the result lands the plain paper shows; then the drawing fades in over it (`from` 0).
-- A new picture or screen size fades its drawing in over the old one, which then goes. A missing
-- or unreadable file, a missing Python or module (numpy, PIL, scipy: DESIGN.md, 2026-12-01) logs
-- one warning per picture and size and leaves the plain paper.
--
-- Day and night: both nodes take `Pal.progress` on `Pal.fade`, the shell's turn, and the drawing's
-- paper is paper.frag's own (the same hash and params), so the whole desktop turns together.
local Pal = require("lib.palette")

local M = {}

local PREP = mantle.config_dir .. "/prep.py"
local FRAG = mantle.config_dir .. "/shaders/wall-paper.frag"
local function cache_dir()
    local base = os.getenv("XDG_CACHE_HOME")
    if not base or base == "" or base:sub(1, 1) ~= "/" then base = (os.getenv("HOME") or "/tmp") .. "/.cache" end
    return base .. "/ink/paper"
end
M.DIR = cache_dir()
M.FADE_IN = { duration = 1200, easing = "in_out_sine", from = 0 }
M.TIMEOUT_S = 120 -- a pre-pass still running after this is killed (and warned about)

-- rigs/paper's `pen` preset, less what the pre-pass decides (`gamma`, the line maps).
local PEN = {
    tones = 3, wash = 0.32, wash_n = 0.35, wet = 0.2, wobble = 0.05, soft = 0.025, gran = 0.35,
    line = 1, hatch = 0.85, hatch_n = 0.5, hatch_px = 5.5, hatch_at = 0.5,
    cap = 0.62, cap_n = 0.45, hush = 150, hush_floor = 0.35,
}

-- The drawings on screen, oldest first: { k, job, file, file_n, gamma, gamma_n, ms }. Two only
-- while a new one fades in over the old. Named state, so a reload keeps the drawing up.
local walls = state("paper_walls", {})
-- The last job that failed and why ({} for none): a reload doesn't retry it or warn again.
local failed = state("paper_failed", {})
-- What this evaluation is doing, for `call world`.
local status = { state = "off" }

local function trim_later()
    timer(M.FADE_IN.duration + 300, function()
        local w = walls:get() or {}
        if #w > 1 then walls:set({ w[#w] }) end
    end)
end

-- Why a pre-pass failed, from its exit code and stdout.
local function reason(code, out)
    if code == 127 then return "python3 not found" end
    if code == 124 then return "the pre-pass took over " .. M.TIMEOUT_S .. " s" end
    local ok, t = pcall(json.decode, out or "")
    t = ok and type(t) == "table" and t or {}
    if code == 3 or t.error == "module" then return "python module missing: " .. tostring(t.module or "?") end
    if code == 2 or t.error == "source" then return "the picture can't be read: " .. tostring(t.detail or "?") end
    return "prep.py exited with " .. tostring(code)
end

local function run(job, path, W, H)
    if status.state ~= "drawn" then status = { state = "running", job = job } end
    local t0 = mantle.clock:now()
    -- `timeout` exits 127 when python3 is missing, which a direct spawn would only report as nil,
    -- the same as a reload killing it.
    process.capture("timeout", { tostring(M.TIMEOUT_S), "python3", "-I", PREP, path, tostring(W), tostring(H), M.DIR },
        function(out, code)
            if code == nil then return end -- a reload (the next evaluation runs it again) or a signal
            local ok, t = pcall(json.decode, out or "")
            if code == 0 and ok and type(t) == "table" and type(t.file) == "string" then
                local ms = math.floor((mantle.clock:now() - t0) * 1000 + 0.5)
                local k = "w" .. (t.file:match("([%x]+)%.png$") or tostring(t0))
                local keep = {}
                for _, e in ipairs(walls:get() or {}) do
                    if e.k ~= k then keep = { e } end -- the newest other one fades out under it
                end
                keep[#keep + 1] = { k = k, job = job, file = t.file, file_n = t.file_n, gamma = t.gamma,
                    gamma_n = t.gamma_n, ms = ms }
                walls:set(keep)
                failed:set({})
                if #keep > 1 then trim_later() end
                status = { state = "drawn", job = job, ms = ms }
            else
                local why = reason(code, out)
                log.warn("paper: " .. why .. "; the plain paper stays")
                status = { state = "failed", why = why, job = job }
                failed:set({ job = job, why = why })
                walls:set({})
            end
        end)
end

-- Starts the pre-pass when the wanted drawing isn't up yet. `path` is the setting (nil: none).
local function plan(path, W, H)
    local w = walls:get() or {}
    if not path then
        status = { state = "off" }
        if #w > 0 or next(failed:get() or {}) then timer(1, function() walls:set({}); failed:set({}) end) end
        return
    end
    local job = string.format("%s\t%dx%d", path, W, H)
    local f = failed:get() or {}
    if f.job == job then
        status = { state = "failed", why = f.why, job = job }
        if #w > 0 then timer(1, function() walls:set({}) end) end
        return
    end
    if #w > 1 then trim_later() end
    -- Up already: run it anyway. A cache hit takes about 20 ms off the renderer, lands under the same
    -- key (no remount, no fade) and remakes files a cleared cache lost, which the shader would
    -- otherwise read as black (all ink) at its next decode.
    if w[#w] and w[#w].job == job then status = { state = "drawn", job = job, ms = w[#w].ms } end
    run(job, path, W, H)
end

-- The setting: an absolute path (`~/` expanded), else nil, with why for `call world`.
local function setting(v)
    if v == nil or v == "" then return nil end
    if type(v) ~= "string" then return nil, "not a string" end
    if v:sub(1, 2) == "~/" then v = (os.getenv("HOME") or "") .. v:sub(2) end
    if v:sub(1, 1) ~= "/" then return nil, "not an absolute path" end
    return v
end

-- The paper panel's child: o = { W, H, wallpaper (the setting), ink (the day fill, "#rrggbb") }.
function M.node(o)
    local W, H = o.W, o.H
    local path, bad = setting(o.wallpaper)
    if bad then log.warn("paper: settings' wallpaper is " .. bad .. "; the plain paper stays") end
    plan(path, W, H)
    if bad then status = { state = "failed", why = "settings: " .. bad } end

    local base = Pal.paper_params()
    for k, v in pairs(PEN) do base[k] = v end
    base.ink, base.ink_n = Pal.rgb(o.ink or Pal.DAY.fill), Pal.rgb(Pal.NIGHT.body)

    local drawings = list {
        items = walls, key = function(e) return e.k end, spacing = -H,
        each = function(e)
            local p = {}
            for k, v in pairs(base) do p[k] = v end
            p.gamma, p.gamma_n, p.has_n = e.gamma or 1, e.gamma_n or 1, e.file_n and 1 or 0
            return shader {
                width = W, height = H, source = FRAG,
                images = { wall = e.file, wall_n = e.file_n or e.file },
                params = p, progress = Pal.progress, opacity = 1,
                animate = { progress = Pal.fade, opacity = M.FADE_IN },
            }
        end,
    }
    return rect {
        width = W, height = H,
        children = {
            shader {
                width = W, height = H,
                source = mantle.config_dir .. "/shaders/paper.frag",
                params = Pal.paper_params(), progress = Pal.progress, animate = { progress = Pal.fade },
            },
            drawings,
        },
    }
end

-- The paper and the drawing now up, for the lock screen and its preview (lock.lua): no pre-pass of
-- its own (the paper panel's runs each evaluation), no fade, and no `list`, since one bad key would
-- freeze the surface holding the password field. o = { W, H, ink, drawing (false: plain paper, for
-- another screen than Ink's, which the drawing wasn't made for) }; `W` and `H` may be "fill".
function M.still(o)
    local base = Pal.paper_params()
    for k, v in pairs(PEN) do base[k] = v end
    base.ink, base.ink_n = Pal.rgb(o.ink or Pal.DAY.fill), Pal.rgb(Pal.NIGHT.body)
    local W, H = o.W or "fill", o.H or "fill"
    return rect {
        width = W, height = H,
        children = {
            shader {
                width = W, height = H,
                source = mantle.config_dir .. "/shaders/paper.frag",
                params = Pal.paper_params(), progress = Pal.progress, animate = { progress = Pal.fade },
            },
            rect { width = W, height = H, children = walls:map(function(w)
                local e = o.drawing ~= false and (w or {})[#(w or {})] or nil
                if not e then return {} end
                local p = {}
                for k, v in pairs(base) do p[k] = v end
                p.gamma, p.gamma_n, p.has_n = e.gamma or 1, e.gamma_n or 1, e.file_n and 1 or 0
                return { shader { width = W, height = H, source = FRAG, images = { wall = e.file, wall_n = e.file_n or e.file },
                    params = p, progress = Pal.progress, animate = { progress = Pal.fade } } }
            end, {}) },
        },
    }
end

-- For `mantle call world`.
function M.report()
    local w = walls:get() or {}
    return { state = status.state, why = status.why, ms = status.ms, shown = #w, dir = M.DIR }
end

return M
