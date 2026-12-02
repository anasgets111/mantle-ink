-- The media card (SCOPE.md: "a card with cover art, fetched with curl"), from `mantle.mpris`: the
-- cover, the title, the artist and the album, previous, play or pause and next as pen drawings, and
-- the position as a slider when the player can seek (a plain reading when it can't). With more than
-- one player, the player's name at the top right goes round them.
--
-- The player shown: the one picked by name (`media_pick`, named state) while it runs, else the
-- first playing, else the longest running (mpris lists those first).
--
-- Cover art: a local file (`album_art_path`) as it is; an http(s) `art_url` fetched with curl into
-- $XDG_CACHE_HOME/ink/art/ (~/.cache/ink/art/), named by a hash of the URL, once per URL. A fetch
-- writes `NAME.part` and renames it, so a half file is never shown; a reload kills a fetch, and the
-- next evaluation starts it again. The art is a plain photo in a rounded frame, ringed by the pen
-- (shell/NOTES.md, "Media": why not the one-ink look); `mantle set media_look '"ink"'` shows the
-- one-ink drawing instead, for comparison.
--
-- Every control goes through Act.run (`media.*`): live, they act on the owner's players.
local C = require("lib.controls")
local Act = require("lib.act")
local Pal = require("lib.palette")
local Pen = require("lib.pen")
local Icons = require("lib.icons")
local K = require("cards.kit")
local M = {}

M.W, M.H = 580, 392
local ART = 176
local AX, AY = 40, 112
local X0 = AX + ART + 32 -- the text column
local SEEK_STEP = 5000000 -- µs, Left and Right

local HOME = os.getenv("HOME") or "/tmp"
M.ART_DIR = (os.getenv("XDG_CACHE_HOME") or (HOME .. "/.cache")) .. "/ink/art"

-- FNV-1a, 32 bits, as hex: the cache name of a URL.
local function fnv(s)
    local h = 2166136261
    for i = 1, #s do
        h = h ~ s:byte(i)
        h = (h * 16777619) & 0xffffffff
    end
    return string.format("%08x", h)
end

function M.cache_path(url) return M.ART_DIR .. "/" .. fnv(url) .. ".art" end

-- The player to show, from an mpris payload and the picked id.
function M.choose(mp, picked)
    local ps = (mp and mp.players) or {}
    if picked ~= "" then
        for _, p in ipairs(ps) do if p.id == picked then return p end end
    end
    for _, p in ipairs(ps) do if p.play_state == "playing" then return p end end
    return ps[1] or false
end

local function clock_text(us)
    local s = math.max(0, math.floor((us or 0) / 1000000))
    if s >= 3600 then return string.format("%d:%02d:%02d", s // 3600, (s // 60) % 60, s % 60) end
    return string.format("%d:%02d", s // 60, s % 60)
end

-- The pen drawings for the controls, in a w x h box: fills only (no taper).
local function tri(cx, cy, s, dir)
    -- A triangle pointing right (dir 1) or left (-1), s px tall, its tip slightly rounded by the join.
    local w = s * 0.86
    local x0, x1 = cx - dir * w / 2, cx + dir * w / 2
    return { { op = "M", points = { x0, cy - s / 2 } }, { op = "L", points = { x1, cy } }, { op = "L", points = { x0, cy + s / 2 } },
        { op = "Z", points = {} } }
end
local function fill(colour, w, h, cmds)
    return path { width = w, height = h, commands = cmds, fill = colour, stroke = colour, stroke_width = 2.2,
        stroke_join = "round", hittable = false }
end
local DRAW = {
    play = function(colour, w, h) return { fill(colour, w, h, tri(w / 2 + 2, h / 2, 18, 1)) } end,
    pause = function(colour, w, h)
        return {
            rect { width = 5.5, height = 18, radius = 2.2, background = colour, translate = { x = w / 2 - 7.5, y = h / 2 - 9 } },
            rect { width = 5.5, height = 18, radius = 2.2, background = colour, translate = { x = w / 2 + 2, y = h / 2 - 9 } },
        }
    end,
    next = function(colour, w, h)
        return { fill(colour, w, h, tri(w / 2 - 3, h / 2, 15, 1)),
            rect { width = 3, height = 16, radius = 1.5, background = colour, translate = { x = w / 2 + 5, y = h / 2 - 8 } } }
    end,
    prev = function(colour, w, h)
        return { fill(colour, w, h, tri(w / 2 + 3, h / 2, 15, -1)),
            rect { width = 3, height = 16, radius = 1.5, background = colour, translate = { x = w / 2 - 8, y = h / 2 - 8 } } }
    end,
}

-- A rounded rectangle drawn by the pen, a little off true: a frame round the art.
local function frame(x, y, w, h, r, seed)
    local function j(i) return (Pen.hash(i, seed) - 0.5) * 1.6 end
    return {
        { op = "M", points = { x + r, y + j(1) } },
        { op = "L", points = { x + w - r, y + j(2) } },
        { op = "Q", points = { x + w, y, x + w + j(3), y + r } },
        { op = "L", points = { x + w + j(4), y + h - r } },
        { op = "Q", points = { x + w, y + h, x + w - r, y + h + j(5) } },
        { op = "L", points = { x + r, y + h + j(6) } },
        { op = "Q", points = { x, y + h, x + j(7), y + h - r } },
        { op = "L", points = { x + j(8), y + r } },
        { op = "Q", points = { x, y, x + r, y + j(1) } },
    }
end

-- Opens the card: the one call a mark on the stroke makes.
function M.open(pop) pop:set("media") end

function M.build(ctx)
    local mp = mantle.mpris
    local c, open, blobs = K.card(ctx, "media", M.W, M.H)
    local at = { x = c.x, y = c.y }
    local faces, hits, add = K.collector()
    hits[1] = K.swallow(c, open)
    local w = M.W

    local picked = state("media_pick", "")
    local player = computed({ mp, picked }, function(m, p) return M.choose(m, p) end, false)
    local has = player:map(function(p) return p ~= false end)
    local count = mp:map(function(m) return #(m.players or {}) end, 0)

    -- The position: the last report plus the time since, while playing (mpris doesn't poll).
    -- `position_updated_at` is CLOCK_MONOTONIC µs, the clock of `mantle.clock.monotonic` (s).
    local pos = computed({ player, mantle.clock, open }, function(p, ck, o)
        if not p or p.position == nil then return nil end
        local el = 0
        if o and p.play_state == "playing" and ck and ck.monotonic then
            local rate = (p.rate or 1) > 0 and (p.rate or 1) or 1
            el = math.max(0, ck.monotonic - (p.position_updated_at or 0) / 1e6) * 1e6 * rate
        end
        local now = p.position + el
        return p.length and math.min(now, p.length) or now
    end)
    local frac = computed({ player, pos }, function(p, now)
        if not p or not p.length or p.length <= 0 or not now then return 0 end
        return now / p.length
    end, 0)
    local seekable = player:map(function(p) return p ~= false and p.can_seek == true and (p.length or 0) > 0 end)

    local function act(what, fn)
        local p = player:get()
        if p then Act.run("media." .. what .. " " .. p.id, fn, p) end
    end
    local function control(cmd) act(cmd, function(p) mp:control(p.id, cmd) end) end
    -- The media keys: `mantle call media.control play_pause` (or play, pause, stop, next, previous),
    -- the previous config's name, so its keybinds reach Ink.
    local COMMANDS = { play_pause = true, play = true, pause = true, stop = true, next = true, previous = true }
    action("media.control", function(cmd)
        if not COMMANDS[cmd] then return "unknown command: " .. tostring(cmd) end
        if not player:get() then return "no player" end
        control(cmd)
        return cmd
    end)

    -- Cover art ---------------------------------------------------------------------------------
    local fetched = state("media_art", { url = "", path = "" })
    -- Fetches under way, and URLs that failed this evaluation (not tried again on every push).
    local running, failed = {}, {}
    local function fetch(url)
        if url == "" or not url:match("^https?://") or running[url] or failed[url] then return end
        if fetched:get().url == url then return end
        local dest = M.cache_path(url)
        running[url] = true
        local function done(ok)
            running[url] = nil
            -- A fetch that lands after the track moved on is kept in the cache but not shown.
            local p = player:get()
            if ok and p and p.art_url == url then fetched:set({ url = url, path = dest }) end
        end
        process.capture("test", { "-s", dest }, function(_, code)
            if code == nil then running[url] = nil; return end
            if code == 0 then return done(true) end
            local part = dest .. ".part"
            process.capture("curl", { "-fsSL", "--proto", "=http,https", "--proto-redir", "=http,https", "--max-time", "20",
                "--max-filesize", "16000000", "--create-dirs", "-o", part, url }, function(_, cc)
                if cc ~= 0 then
                    running[url] = nil
                    -- Silent: a missing cover is ordinary, and the player's icon stands in.
                    if cc ~= nil then failed[url] = true end
                    return
                end
                process.capture("mv", { "-f", part, dest }, function(_, mc) done(mc == 0) end)
            end)
        end)
    end
    local function want(p)
        if p and (p.album_art_path or "") == "" then fetch(p.art_url or "") end
    end
    player:on_change(want)
    want(player:get())
    local art = computed({ player, fetched }, function(p, f)
        if not p then return "" end
        if (p.album_art_path or "") ~= "" then return p.album_art_path end
        if f.url ~= "" and f.url == p.art_url then return f.path end
        return ""
    end, "")
    local has_art = art:map(function(s) return s ~= "" end)
    local look = state("media_look", "photo")

    local R = 12
    local function pic(id)
        return image { id = id, source = art, fit = "cover", async = true, width = ART, height = ART, radius = R,
            hittable = false }
    end
    local photo_on = computed({ open, has_art, look }, function(o, h, l) return o and h and l ~= "ink" end)
    local ink_on = computed({ open, has_art, look }, function(o, h, l) return o and h and l == "ink" end)
    local seed = Pen.seed("media-frame")
    faces[#faces + 1] = rect { width = ART + 16, height = ART + 16, translate = { x = AX - 8, y = AY - 8 }, hittable = false,
        children = {
            -- The photo, and the pen's frame round it.
            rect { width = ART, height = ART, translate = { x = 8, y = 8 }, hittable = false, visible = photo_on,
                children = { pic("media-art-photo") } },
            -- The one-ink drawing of it (shaders/oneink.frag, no rim): a shader layer, so `visible`
            -- rather than the lettering's fade hides it (shell/NOTES.md, "Watch").
            rect { width = ART, height = ART, translate = { x = 8, y = 8 }, hittable = false, visible = ink_on,
                children = { pic("media-art-ink") },
                effect = { shader = { source = mantle.config_dir .. "/shaders/oneink.frag",
                    params = { mark = Pal.rgb(Pal.DAY.pen), mark_n = Pal.rgb(Pal.NIGHT.pen), rimw = 0 }, progress = Pal.progress } },
                animate = { effect = Pal.fade } },
            Pen.stroke(K.pal, ART + 16, ART + 16, frame(2.5, 2.5, ART + 11, ART + 11, R + 4, seed),
                { stroke_width = 1.4, opacity = computed({ has, has_art }, function(a, b) return a and (b and 0.55 or 0.4) or 0 end) }),
            -- No art: the player's own icon, in one ink, in the empty frame.
            rect { width = 72, height = 72, translate = { x = 8 + ART / 2 - 36, y = 8 + ART / 2 - 36 }, hittable = false,
                visible = computed({ open, has, has_art }, function(o, a, b) return o and a and not b end),
                children = { Icons.ink(player:map(function(p)
                    return p and p.desktop_entry ~= "" and p.desktop_entry or "audio-x-generic"
                end), 72) } },
        } }

    -- Lettering ---------------------------------------------------------------------------------
    add(K.back(ctx, "media-back", open, at))
    faces[#faces + 1] = K.title("Media", 52, 56)
    faces[#faces + 1] = K.rule(40, w - 40, 90)
    local who = player:map(function(p) return p and K.short(p.identity ~= "" and p.identity or p.id, 18) or "" end)
    -- One player: its name, faint. More: the name as a button that goes round them.
    faces[#faces + 1] = K.when(count:map(function(n) return n == 1 end),
        K.text(who, w - 40, 56, 17, { align = "end", width = 220, italic = true, opacity = 0.6 }))
    local nface, nhits = C.button { id = "media-next-player", pal = K.pal, size = 18,
        text = computed({ who, count }, function(n, k) return n .. "  ·  " .. k end), name = "Next player",
        box = { x = w - 260, y = 34, w = 220, h = 44 }, at = at, visible = K.both(open, count:map(function(n) return n > 1 end)),
        on_click = function()
            local ps = (mp:get() or {}).players or {}
            local cur = player:get()
            for i, p in ipairs(ps) do
                if cur and p.id == cur.id then picked:set((ps[i % #ps + 1] or p).id); return end
            end
        end }
    add(K.when(count:map(function(n) return n > 1 end), nface), nhits)

    local tw = w - 40 - X0
    faces[#faces + 1] = K.when(has, rect { width = 1, height = 1, hittable = false, children = {
        K.text(player:map(function(p) return p and (p.title ~= "" and p.title or "Untitled") or "" end), X0, 132, 25,
            { width = tw, elide = true }),
        K.text(player:map(function(p) return p and p.artist or "" end), X0, 166, 19, { width = tw, italic = true, opacity = 0.85, elide = true }),
        K.text(player:map(function(p) return p and p.album or "" end), X0, 194, 16, { width = tw, opacity = 0.55, elide = true }),
        K.text(player:map(function(p)
            if not p then return "" end
            return ({ playing = "", paused = "paused", stopped = "stopped" })[p.play_state] or ""
        end), X0, 222, 15, { width = tw, italic = true, opacity = 0.5, spacing = 0.6 }),
    } })
    faces[#faces + 1] = K.when(has:map(function(x) return not x end),
        K.text("Nothing is playing", X0, AY + ART / 2, 21, { italic = true, width = tw, opacity = 0.6 }))

    -- Controls ----------------------------------------------------------------------------------
    local CY = AY + ART - 26
    local function glyph(id, kind, draw, name, can, cmd, x, size)
        local here = K.both(open, computed({ player }, function(p) return p ~= false and can(p) end))
        local f, h = C.glyph { id = id, pal = K.pal, kind = kind, draw = draw, name = name, at = at, visible = here,
            box = { x = x, y = CY - size / 2, w = size, h = size }, on_click = function() control(cmd) end }
        faces[#faces + 1] = rect { width = 1, height = 1, hittable = false,
            opacity = here:map(function(v) return v and 1 or 0.25 end), visible = has, children = { f } }
        for _, n in ipairs(h) do hits[#hits + 1] = n end
    end
    local playing = player:map(function(p) return p ~= false and p.play_state == "playing" end)
    glyph("media-prev", "text", DRAW.prev, "Previous", function(p) return p.can_go_previous end, "previous", X0 - 4, 44)
    glyph("media-play", "key", function(colour, bw, bh)
        return {
            K.when(playing, rect { width = bw, height = bh, hittable = false, children = DRAW.pause(colour, bw, bh) }),
            K.when(playing:map(function(v) return not v end), rect { width = bw, height = bh, hittable = false,
                children = DRAW.play(colour, bw, bh) }),
        }
    end, "Play or pause", function(p) return p.can_pause or p.can_play end, "play_pause", X0 + 50, 52)
    glyph("media-next", "text", DRAW.next, "Next", function(p) return p.can_go_next end, "next", X0 + 112, 44)

    -- The position ------------------------------------------------------------------------------
    local BY = AY + ART + 22
    local shown, seek_to = K.echo("media_pos", frac, function(v)
        local p = player:get()
        if not p or not p.length then return end
        local us = math.floor(v * p.length)
        act("seek " .. us, function(q) mp:seek(q.id, us) end)
    end, { every = 160, hold = 1500 })
    local sf, sh = C.slider { id = "media-seek", pal = K.pal, value = shown, on_change = seek_to, format = false,
        name = "Position", box = { x = AX - 10, y = BY, w = w - 2 * AX + 20, h = 48 }, at = at, visible = K.both(open, seekable) }
    add(K.when(seekable, sf), sh)
    faces[#faces + 1] = K.when(computed({ has, seekable }, function(a, s) return a and not s end),
        K.gauge { id = "media-pos", value = frac, box = { x = AX - 10, y = BY, w = w - 2 * AX + 20, h = 48 } })
    local times = computed({ player, pos, shown, seekable }, function(p, now, sv, s)
        if not p then return { "", "" } end
        if not p.length then return { now and clock_text(now) or "", p.play_state == "playing" and "live" or "" } end
        return { clock_text(s and sv * p.length or now), clock_text(p.length) }
    end, { "", "" })
    faces[#faces + 1] = K.text(times:map(function(t) return t[1] end), AX, BY + 52, 15, { opacity = 0.6, spacing = 0.4, width = 120 })
    faces[#faces + 1] = K.text(times:map(function(t) return t[2] end), w - AX, BY + 52, 15,
        { opacity = 0.6, spacing = 0.4, width = 120, align = "end" })

    local function key(k)
        local n = k.name
        local p = player:get()
        if n == "space" then control("play_pause")
        elseif (n == "Left" or n == "Right") and p and p.can_seek then
            local d = n == "Right" and SEEK_STEP or -SEEK_STEP
            act("seek_relative " .. d, function(q) mp:seek_relative(q.id, d) end)
        elseif n == "Page_Down" then control("next")
        elseif n == "Page_Up" then control("previous")
        elseif n == "BackSpace" then ctx.pop:set("qs")
        else return false end
        return true
    end
    -- For the quick-settings row: what plays now.
    local summary = player:map(function(p)
        if not p then return "nothing" end
        local t = p.title ~= "" and p.title or (p.identity ~= "" and p.identity or p.id)
        return K.short(t, 18)
    end)
    return { open = open, blobs = blobs, letters = K.letters("media", c, open, faces), hits = hits, key = key, card = c, summary = summary,
        art = art, player = player }
end

return M
