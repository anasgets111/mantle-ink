-- An ink card on a surface of its own, for the prompts that can't live on the stage: the lock screen
-- (lock.lua) and the polkit prompt (polkit.lua). Each has a secure field, and a secure field
-- silences every `on_key` on its surface (rigs/controls-kit), so neither can share the stage; the
-- lock covers every output and hides every other surface anyway.
--
-- The card is the stage's ink in miniature: rects filled with the ink's fill, blurred, and
-- thresholded by shaders/ink.frag, in a box `MARGIN` px larger than the card on every side so the
-- blur and the halo have room. It blooms from a drop when `shown` turns true (plain fades under
-- reduced motion) and its lettering lands once the ink has spread.
local Pal = require("lib.palette")
local Pen = require("lib.pen")
local M = {}

M.MARGIN = 40
local BLUR = 8
M.LETTERS_IN = 380

-- The card's swells: a shallow ellipse on a side, so the edge reads as ink and not as a pill.
-- { side, at (0..1 along it), along, across } in px.
local SWELLS = {
    { "top", 0.24, 150, 26 }, { "bottom", 0.7, 130, 24 }, { "right", 0.42, 70, 20 },
}

-- o = { id, w, h, fill (signal), shown (boolean signal), radius (56) }. Returns the ink node, its
-- size being (w + 2 MARGIN) x (h + 2 MARGIN); the card's own box starts at MARGIN, MARGIN.
function M.ink(o)
    local m, w, h = M.MARGIN, o.w, o.h
    local BW, BH = w + 2 * m, h + 2 * m
    local shown, calm = o.shown, Pal.reduced_motion
    local look = computed({ shown, calm, Pal.fade }, function(s, c, f) return { s = s == true, c = c == true, f = f } end)
    local function blob(id, x, y, bw, bh, radius, delay)
        return rect {
            id = o.id .. "-" .. id,
            width = bw, height = bh, translate = { x = x, y = y }, radius = radius, origin = { x = 0.5, y = 0.5 },
            background = o.fill,
            scale = look:map(function(l) return (l.s or l.c) and 1 or 0.14 end),
            opacity = look:map(function(l) return l.s and 1 or 0 end),
            animate = look:map(function(l)
                if l.c then
                    return { background = l.f, opacity = { duration = 220, easing = "out_quad", from = 0 } }
                end
                if l.s then
                    return { background = l.f,
                        scale = { duration = 640, easing = "out_back", delay = delay, from = 0.14 },
                        opacity = { duration = 120, easing = "out_quad", delay = delay, from = 0 } }
                end
                return { background = l.f, scale = { duration = 260, easing = "in_cubic" },
                    opacity = { duration = 160, easing = "in_quad", delay = 120 } }
            end),
        }
    end
    local blobs = { blob("body", m, m, w, h, o.radius or 56, 0) }
    for i, s in ipairs(SWELLS) do
        local side, at, along, across = s[1], s[2], s[3], s[4]
        local x, y, bw, bh
        if side == "top" or side == "bottom" then
            bw, bh = along, across
            x = m + w * at - along / 2
            y = side == "top" and (m - across * 0.42) or (m + h - across * 0.58)
        else
            bw, bh = across, along
            y = m + h * at - along / 2
            x = side == "left" and (m - across * 0.42) or (m + w - across * 0.58)
        end
        blobs[#blobs + 1] = blob("sw" .. i, x, y, bw, bh, 8192, 60 + 40 * i)
    end
    return rect {
        width = BW, height = BH, hittable = false,
        effect = { shader = { source = mantle.config_dir .. "/shaders/ink.frag", params = Pal.ink_params(), progress = Pal.progress } },
        animate = { effect = Pal.fade },
        children = { rect { width = BW, height = BH, effect = { blur = BLUR }, children = blobs } },
    }
end

-- The card's lettering layer: lands once the ink has spread, leaves first.
function M.letters(shown, w, h, kids)
    return rect {
        width = w, height = h, translate = { x = M.MARGIN, y = M.MARGIN },
        opacity = shown:map(function(s) return s and 1 or 0 end),
        animate = shown:map(function(s)
            return { opacity = s and { duration = 220, easing = "out_quad", delay = M.LETTERS_IN, from = 0 }
                or { duration = 90, easing = "in_quad" } }
        end),
        children = kids,
    }
end

-- A face shown only while `cond` holds (opacity only: a secure field must stay laid out, or a lock
-- that counts its fields would refuse).
function M.fade(cond, node, ms)
    return rect { width = 1, height = 1, hittable = false,
        opacity = cond:map(function(v) return v and 1 or 0 end),
        animate = { opacity = Pen.ease(ms or 160) }, children = { node } }
end

-- What a PAM verdict says, in the shell's words. The engine's strings are fixed ("authentication
-- failed", "too many attempts"); anything else is a module's own and is shown as it came.
function M.verdict(err)
    if not err or err == "" then return "" end
    if err == "authentication failed" then return "Not the password. Try again" end
    if err == "too many attempts" then return "Too many tries. Wait a moment" end
    return err
end

-- The last line PAM showed without asking, or "".
function M.notice(messages)
    local last = messages and messages[#messages]
    return last and last.text or ""
end

-- A PAM prompt worth showing: anything but the plain "Password:".
function M.prompt_text(prompt)
    if not prompt or not prompt.text then return "" end
    local t = prompt.text:gsub("^%s+", ""):gsub("[%s:]+$", "")
    if t:lower() == "password" then return "" end
    return t
end

-- An id safe for lib/controls.lua (letters, digits, '-') from any string.
function M.safe(s) return (tostring(s):gsub("[^%w]", "-")) end

return M
