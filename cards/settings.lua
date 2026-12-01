-- Quick settings and its pages, as the shell takes them: one call builds every card and hands back
-- what goes where (shell.lua holds only these hooks).
--
-- Layout: quick settings (cards/qs.lua) is the hub the status glyphs open; Wi-Fi, Bluetooth and
-- sound are cards of their own (cards/wifi.lua, bluetooth.lua, audio.lua) reached from its rows,
-- each with a ‹ back to it. Every card hangs from the same neck at the glyphs, so a page change
-- dries one card back into the stroke while the next squeezes out: one popup at a time, as ever.
-- Pages inside one card would need one size for all of them (an open card whose rect changes blooms
-- again), and the Wi-Fi list and the two sound columns want far more room than the switches.
-- The prompt (cards/ask.lua) blooms the same way, with its lettering on its own surface.
local QS = require("cards.qs")
local Wifi = require("cards.wifi")
local Bt = require("cards.bluetooth")
local Audio = require("cards.audio")
local Ask = require("cards.ask")
local Media = require("cards.media")
local Stats = require("cards.stats")
local Phone = require("cards.phone")
local Updates = require("cards.updates")
local Marks = require("marks")
local M = {}

-- The pops this family owns: a click on the status glyphs closes any of them.
M.FAMILY = { qs = true, wifi = true, bt = true, audio = true, ask = true, media = true, stats = true, phone = true,
    updates = true }

-- The cards past the hub's own pages (media, system, phone, updates), each with the one function a
-- mark on the stroke calls to open it: `M.OPEN.media(pop)`. The updates card hangs from the updates
-- mark (marks.lua's `anchor`, passed as `ctx.marks.updates`) while it shows, else from the glyphs'
-- neck; media, system and phone have no mark (SCOPE.md gives them none) and hang from the glyphs.
M.OPEN = { media = Media.open, stats = Stats.open, phone = Phone.open, updates = Updates.open }

-- `ctx`: pop (the shell's popup state), edge (the edge at rest), W, H, anchor (the glyphs' anchor,
-- geom.lua's anchors().qs), fill (the ink's fill signal), seen (the edge's bloom table), status
-- (Gl.live()), quiet (the `quiet` state).
function M.build(ctx)
    ctx.marks = { updates = Marks.anchor(ctx.edge, "updates", ctx.W, ctx.H) }
    -- The hub's rows show what the further cards hold, so those are built first.
    local media, stats, phone, updates = Media.build(ctx), Stats.build(ctx), Phone.build(ctx), Updates.build(ctx)
    ctx.more = { media = media.summary, stats = stats.summary, phone = phone.summary, updates = updates.count }
    local cards = { QS.build(ctx), Wifi.build(ctx), Bt.build(ctx), Audio.build(ctx), media, stats, phone, updates }
    local ask = Ask.build(ctx)
    local o = { blobs = {}, letters = {}, hits = {}, keys = {}, surfaces = { ask.panel }, ask = ask }
    local names = { "qs", "wifi", "bt", "audio", "media", "stats", "phone", "updates" }
    for i, c in ipairs(cards) do
        for _, b in ipairs(c.blobs) do o.blobs[#o.blobs + 1] = b end
        o.letters[#o.letters + 1] = c.letters
        for _, h in ipairs(c.hits) do o.hits[#o.hits + 1] = h end
        o.keys[names[i]] = c.key
    end
    for _, b in ipairs(ask.blobs) do o.blobs[#o.blobs + 1] = b end
    -- Each card's rect by its pop value, for whatever must keep clear of it (the notification stack).
    o.rects = { ask = ask.card }
    for i, c in ipairs(cards) do o.rects[names[i]] = c.card end
    -- For tests and scripts (`mantle call cards`): each card's rect on screen, and the prompt's request.
    action("cards", function()
        local r = { request = ask.request:get() or false }
        for i, c in ipairs(cards) do
            local cd = type(c.card) == "userdata" and c.card:get() or c.card -- a card on a mark moves
            r[names[i]] = { x = cd.x, y = cd.y, w = cd.w, h = cd.h }
        end
        r.ask = { x = ask.card.x, y = ask.card.y, w = ask.card.w, h = ask.card.h }
        return r
    end)
    function o.key(pop, k)
        local f = o.keys[pop]
        if f then return f(k) end
        return false
    end
    return o
end

return M
