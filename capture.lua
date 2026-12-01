-- Screenshots and recording (SCOPE.md: "Screen or region; a recording toggle").
--
-- Mantle has no screenshot call (its `capture` node only previews an output), so this drives the
-- installed tools through `process`, every one of them inside `Act.run` (a dry shell logs the
-- command line instead):
--   screen   `grim -o OUTPUT FILE`, the shell's own screen (screen.lua)
--   region   `slurp`, then `grim -g GEOMETRY FILE`
--   both     then `wl-copy --type image/png < FILE`, detached, since a Wayland selection lives as long
--            as its owner; and a notification through the shell's own server (`notify-send`)
--   record   `gpu-screen-recorder -w OUTPUT -f 60 -o FILE` as a `session_process`, so a recording
--            outlives reloads and a renderer crash; stopped with SIGINT, which finishes the file. No
--            audio. gpu-screen-recorder captures through KMS here (its gsr-kms-server holds
--            cap_sys_admin), which `mantle.privacy` never sees, so the recording mark follows the
--            process, not the privacy capability
-- Files: `~/Pictures/Screenshots/Screenshot from YYYY-MM-DD HH-MM-SS.png` (the owner's folder and
-- naming) and `~/Videos/Recording from YYYY-MM-DD HH-MM-SS.mp4`.
--
-- A shot taken from the card waits for the card to dry back first, so it isn't in the picture.
--
-- For keybinds: `mantle -c <cfg> call shot '"screen"'` (or `'"region"'`), `mantle -c <cfg> call
-- record` (toggles). `mantle -c <cfg> call capture` reports.
--
-- The card (pop "capture") hangs from the capture mark on the stroke (shell/marks.lua): "Whole
-- screen" and "A region" as list rows, and the recording as the ink-well switch.
local G = require("lib.geom")
local Act = require("lib.act")
local Sc = require("screen")
local M = {}

M.W, M.ROW_H = 320, 46
M.H = 74 + 2 * M.ROW_H + 18 + 52 + 22

local HOME = os.getenv("HOME") or ""
M.SHOTS = HOME .. "/Pictures/Screenshots"
M.VIDEOS = HOME .. "/Videos"

local pop = state("pop", "")
-- SIGINT lets the recorder finish the file.
local recorder = session_process { name = "ink-record", stop_signal = "INT" }
-- A dry shell never starts the recorder: its switch flips this stand-in instead, and `marks_fake`'s
-- `recording` (shell/marks.lua) forces the mark on.
local rec_dry = state("rec_dry", false)
local last = state("capture_last", { what = "", file = "" })
local card_now = nil -- the card's rect signal, once built

M.recording = computed({ recorder.running:map(function(r) return r == true end, false), rec_dry }, function(r, d)
    if Act.dry then return d == true end
    return r == true
end, false)
M.started_at = recorder.started_at

-- A string as one shell word, for the dry log (so its line can be run as it is).
local function q(s)
    s = tostring(s)
    if s:match("^[%w%-%._/=:,+@]+$") then return s end
    return "'" .. s:gsub("'", "'\\''") .. "'"
end

-- The name for a shot or a recording, to the second. A second one in the same second (two quick
-- presses of Print) takes " (2)", then " (3)": grim would otherwise write over the first. The last
-- name is a named state, so a reload between the two keeps the count.
local stamped = state("capture_stamp", { base = "", n = 0 })
local function stamp(prefix, ext, dir)
    local base = dir .. "/" .. prefix .. " from " .. os.date("%Y-%m-%d %H-%M-%S")
    local s = stamped:get() or {}
    local n = s.base == base and (s.n or 1) + 1 or 1
    stamped:set({ base = base, n = n })
    return base .. (n > 1 and " (" .. n .. ")" or "") .. ext
end

-- The screen's connector for grim and the recorder: the shell's own screen, else the first.
local function output() return Sc.name end

local function notify(title, body)
    process.detach("notify-send", { "-a", "Ink", "-i", "camera-photo-symbolic", title, body })
end

-- grim into `file`, then the clipboard and a notification. `geom` nil: the whole screen.
local function grab(file, geom)
    local args = { "-c", 'mkdir -p "$(dirname "$1")" && shift && exec grim "$@"', "sh", file }
    if geom then
        args[#args + 1] = "-g"; args[#args + 1] = geom
    elseif output() then
        args[#args + 1] = "-o"; args[#args + 1] = output()
    end
    args[#args + 1] = file
    process.capture("sh", args, function(_, code)
        if code == nil then return end
        if code ~= 0 then
            log.warn("capture: grim failed (exit " .. tostring(code) .. ") for " .. file)
            return
        end
        process.detach("sh", { "-c", 'exec wl-copy --type image/png < "$1"', "sh", file })
        notify("Screenshot saved", (file:match("[^/]+$") or file) .. "  ·  copied")
    end)
end

-- Takes a shot: "screen" or "region". From the card it waits for the card to dry back.
function M.shot(kind)
    kind = (kind == "region") and "region" or "screen"
    local file = stamp("Screenshot", ".png", M.SHOTS)
    local wait = pop:get() ~= "" and 620 or 1
    pop:set("")
    local line
    if kind == "region" then
        line = string.format("mkdir -p %s && grim -g \"$(slurp)\" %s && wl-copy --type image/png < %s", q(M.SHOTS), q(file), q(file))
    else
        line = string.format("mkdir -p %s && grim%s %s && wl-copy --type image/png < %s", q(M.SHOTS),
            output() and (" -o " .. q(output())) or "", q(file), q(file))
    end
    last:set({ what = kind, file = file, line = line })
    timer(wait, function()
        Act.run("shot." .. kind .. " " .. line, function()
            if kind == "screen" then return grab(file) end
            process.capture("slurp", {}, function(out, code)
                if code ~= 0 or not out then return end -- Escape in slurp, or a reload
                local geom = out:gsub("%s+$", "")
                if geom ~= "" then grab(file, geom) end
            end)
        end)
    end)
    return { kind = kind, file = file, dry = Act.dry }
end

-- Starts or stops the recording. From the card, the card dries back first.
function M.record(on)
    if on == nil then on = not M.recording:get() end
    local wait = pop:get() == "capture" and 620 or 1
    if pop:get() == "capture" then pop:set("") end
    if on then
        local file = stamp("Recording", ".mp4", M.VIDEOS)
        local args = { "-w", output() or "screen", "-f", "60", "-o", file }
        local line = "gpu-screen-recorder"
        for _, a in ipairs(args) do line = line .. " " .. q(a) end
        last:set({ what = "record", file = file, line = line })
        if Act.dry then rec_dry:set(true) end
        timer(wait, function() Act.run("record.start " .. line, function() recorder:start("gpu-screen-recorder", args) end) end)
    else
        if Act.dry then rec_dry:set(false) end
        Act.run("record.stop SIGINT ink-record", function() recorder:stop() end)
    end
    return { recording = on, dry = Act.dry }
end

action("shot", function(kind) return M.shot(kind) end)
action("record", function(v)
    if v == true or v == "on" then return M.record(true) end
    if v == false or v == "off" then return M.record(false) end
    return M.record()
end)
action("capture", function()
    return { recording = M.recording:get(), running = recorder.running:get(), pid = recorder.pid:get(),
        exit_code = recorder.exit_code:get(), start_error = recorder.start_error:get(), last = last:get(), dry = Act.dry,
        output = output() or false, card = card_now and card_now:get() or false }
end)

-- ---------------------------------------------------------------------------------------------
-- The card

-- o: { edge (at rest), W, H, fill, seen, at (a signal of the capture mark's centre { x, y }, or
-- false while it isn't on the stroke), fallback ({ x, y }: where it hangs then) }.
-- Returns { blobs, letters, hits, card (a signal of its rect), key }.
function M.card(o)
    local C = require("lib.controls")
    local K = require("cards.kit")
    local P = require("popups")
    local open = pop:map(function(p) return p == "capture" end)
    local card = o.at:map(function(m)
        local x, y = o.fallback.x, o.fallback.y
        if m then x, y = m.x, m.y end
        return G.card(o.edge, math.floor(x + 0.5), math.floor(y + 0.5), M.W, M.H, o.W, o.H, 0.6)
    end)
    card_now = card
    local blobs = P.bloom("capture", card, open, o.fill, o.seen)
    local faces, hits, add = K.collector()
    hits[1] = rect { width = M.W, height = M.H, visible = open, on_click = function() end, on_wheel = function() end }
    faces[#faces + 1] = K.title("Capture", 30, 40, 24, { width = M.W - 60 })
    local rows = {
        { text = "Whole screen", detail = "copied too", kind = "screen" },
        { text = "A region", detail = "drag to choose", kind = "region" },
    }
    add(C.rows { id = "capture-shots", pal = K.pal, items = rows, selected = 0, max = 2, row_h = M.ROW_H, size = 20,
        box = { x = 4, y = 68, w = M.W - 30, h = 2 * M.ROW_H }, visible = open,
        on_select = function(_, r) M.shot(r.kind) end })
    local y = 68 + 2 * M.ROW_H + 10
    faces[#faces + 1] = K.rule(30, M.W - 30, y)
    add(C.toggle { id = "capture-rec", pal = K.pal, value = M.recording, label = "Recording", visible = open,
        box = { x = 40, y = y + 8, w = M.W - 70, h = 52 }, on_change = function(v) M.record(v) end })
    local pos = card:map(function(c) return { x = c.x, y = c.y } end)
    return { blobs = blobs, card = card, open = open,
        letters = P.letters("capture", open, { rect { width = 0, height = 0, translate = pos, hittable = false, children = faces } }),
        hits = { rect { width = 0, height = 0, translate = pos, visible = open, children = hits } },
        key = function(_) return false end }
end

return M
