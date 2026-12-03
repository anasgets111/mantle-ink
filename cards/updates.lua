-- The updates card (SCOPE.md: "a count, a card listing them, install from the card"), from
-- `mantle.updates`: what the last check found, the packages as rows (name, new version), Check now,
-- and Install, the key blot. While installing: the nib, "3 of 12: name" with a reading of the
-- steps, and pacman's last line; after, how it ended. A due restart shows in vermilion, as a button
-- that opens the power card on the reboot countdown (power.lua).
--
-- Install is `mantle.updates:install()`, through Act.run (`updates.install`): the engine runs
-- `pkexec pacman -Syu --noconfirm` (AUR off: `aur` would send every foreign package's name to
-- aur.archlinux.org and build without review), which asks the session's polkit agent for the
-- password. Ink's polkit prompt is not built yet; until it is, exit 127 means no agent answered and
-- 126 that the prompt was dismissed, and the card says so. A clean install checks again (the engine
-- doesn't). A check reads only: the repo databases go to $XDG_RUNTIME_DIR, the system is untouched.
--
-- Rows are fixed slots over the list from an offset: the wheel over them, Up and Down, Page Up and
-- Page Down scroll it. Stand-ins for a dry shell: `mantle set cards_fake true` (packages), and
-- `mantle set updates_test '"installing"'` (or checking, done, denied, noagent, failed, reboot,
-- error) for the states a dry shell never reaches.
local C = require("lib.controls")
local Act = require("lib.act")
local K = require("cards.kit")
local M = {}

M.W, M.H = 580, 600
local ROWS, RH = 8, 38
local EVERY = 6 * 3600 -- s between checks

local FAKE_PKGS = {
    { "firefox", "146.0-1", "146.0.1-1", "extra", 82e6 }, { "linux", "6.18.1.arch1-1", "6.18.2.arch1-1", "core", 152e6 },
    { "mesa", "1:25.3.0-1", "1:25.3.1-1", "extra", 31e6 }, { "niri", "26.04-1", "26.04-2", "extra", 9e6 },
    { "pipewire", "1:1.4.9-1", "1:1.4.10-1", "extra", 1.2e6 }, { "python", "3.14.1-1", "3.14.2-1", "core", 21e6 },
    { "systemd", "258.2-1", "258.3-1", "core", 9.8e6 }, { "vulkan-radeon", "1:25.3.0-1", "1:25.3.1-1", "extra", 4.1e6 },
    { "wireplumber", "0.5.12-1", "0.5.13-1", "extra", 0.4e6 }, { "xdg-desktop-portal", "1.20.3-1", "1.20.4-1", "extra", 0.5e6 },
    { "zstd", "1.5.7-2", "1.5.7-3", "core", 0.5e6 },
}

-- Stand-ins (K.feed): eleven packages from a check an hour ago.
function M.FAKE(u)
    local o = {}
    for k, v in pairs(u) do o[k] = v end
    o.package_manager = "pacman"
    o.checking = false
    o.check_error = nil
    o.last_successful_check = os.time() - 3600
    o.packages = {}
    for i, p in ipairs(FAKE_PKGS) do
        o.packages[i] = { name = p[1], old_version = p[2], new_version = p[3], repository = p[4], download_size = p[5],
            installed_size = p[5] * 3 }
    end
    o.install_log = o.install_log or {}
    return o
end

-- The test states, over a payload (dry shells only).
local TEST = {
    checking = function(o) o.checking = true end,
    error = function(o) o.check_error = "failed to synchronize all databases (unable to lock database)" end,
    installing = function(o)
        o.installing, o.install_current_step, o.install_total_steps, o.install_current_package = true, 4, 11, "niri"
        o.install_log = { "(3/11) upgrading mesa", "(4/11) upgrading niri" }
    end,
    done = function(o)
        o.install_exit_code, o.install_finished_at, o.packages = 0, os.time() - 60, {}
        o.install_log = { ":: Running post-transaction hooks...", "(5/5) Arming ConditionNeedsUpdate..." }
    end,
    denied = function(o) o.install_exit_code, o.install_finished_at, o.install_log = 126, os.time() - 30, {} end,
    noagent = function(o) o.install_exit_code, o.install_finished_at, o.install_log = 127, os.time() - 30, {} end,
    failed = function(o)
        o.install_exit_code, o.install_finished_at = 1, os.time() - 30
        o.install_log = { "error: failed to commit transaction (conflicting files)", "Errors occurred, no packages were upgraded." }
    end,
    reboot = function(o) o.reboot_required, o.packages = true, {} end,
}

-- The test state (dry shells only), and whether a restart is due to finish an update: the card's
-- line, the power card's Reboot row and the power mark's dot (power.lua) read it.
M.test = state("updates_test", "")
M.reboot_due = computed({ mantle.updates:map(function(u) return u ~= nil and u.reboot_required == true end, false), M.test },
    function(r, t) return r == true or (Act.dry and t == "reboot") end, false)

-- Opens the card: the one call a mark on the stroke makes.
function M.open(pop) pop:set("updates") end

function M.build(ctx)
    local up = mantle.updates
    up:configure({ interval = EVERY })
    -- The engine doesn't check again after an install: a clean one does here.
    up:on_change(function(u, prev)
        if prev and prev.installing and u and not u.installing and u.install_exit_code == 0 then up:check() end
    end)
    local test = M.test
    local fed = K.feed(up, M.FAKE)
    local seen = computed({ fed, test }, function(x, t)
        if not (Act.dry and TEST[t]) then return x end
        local o = {}
        for k, v in pairs(x or {}) do o[k] = v end
        o.packages = o.packages or {}
        o.install_log = o.install_log or {}
        TEST[t](o)
        return o
    end)
    -- From the updates mark on the stroke while it shows (cards/settings.lua), else the glyphs.
    local c, open, blobs = K.card_at(ctx, "updates", M.W, M.H, ctx.marks.updates)
    local at = { x = 0, y = 0 }
    local faces, hits, add = K.collector()
    local w = M.W

    local pkgs = K.over(seen, function(u)
        local l = {}
        for _, p in ipairs(u.packages or {}) do l[#l + 1] = p end
        table.sort(l, function(a, b) return a.name < b.name end)
        return l
    end, {})
    local n = pkgs:map(function(l) return #l end)
    local busy = K.over(seen, function(u) return u.checking == true or u.installing == true end, false)
    local installing = K.over(seen, function(u) return u.installing == true end, false)

    add(K.back(ctx, "updates-back", open, at))
    faces[#faces + 1] = K.title("Updates", 52, 56)
    add(C.busy { id = "updates-busy", pal = K.pal, on = busy, box = { x = w - 74, y = 39, w = 34, h = 34 } })
    faces[#faces + 1] = K.text(n:map(function(k) return k > 0 and tostring(k) or "" end), w - 90, 56, 26,
        { align = "end", width = 80, spacing = 0.4 })
    faces[#faces + 1] = K.rule(40, w - 40, 90)

    local status = K.over(seen, function(u)
        if not u.package_manager then return "No package manager this card knows" end
        if u.checking then return "Checking…" end
        local when = u.last_successful_check and ("checked " .. K.when_at(u.last_successful_check)) or "not checked yet"
        if u.check_error then return "Couldn't check: " .. K.short(u.check_error, 48) end
        local k = #(u.packages or {})
        if k == 0 then return "Up to date  ·  " .. when end
        local bytes = 0
        for _, p in ipairs(u.packages) do bytes = bytes + (p.download_size or 0) end
        return string.format("%d to install%s  ·  %s", k, bytes > 0 and ("  ·  " .. K.bytes(bytes) .. " to fetch") or "", when)
    end, "")
    faces[#faces + 1] = K.text(status, 52, 112, 17, { italic = true, width = w - 92, opacity = 0.7, elide = true })
    -- A due restart: a vermilion button that opens the power card straight into the reboot countdown.
    local due = K.over(seen, function(u) return u.reboot_required == true end, false)
    local rf, rh = C.button { id = "updates-restart", pal = K.pal, danger = true, size = 17, name = "Restart to finish the update",
        text = "Restart to finish the last update", box = { x = 40, y = 121, w = 235, h = 30 }, at = at,
        visible = K.both(open, due), on_click = function() require("power").arm("reboot") end }
    add(K.when(due, rf), rh)

    -- The list, from an offset.
    local LY = 150
    local off = state("updates_off", 0)
    local function scroll(d)
        local maxo = math.max(0, n:get() - ROWS)
        off:set(math.max(0, math.min(maxo, off:get() + d)))
    end
    local items = computed({ pkgs, off }, function(l, o)
        o = math.max(0, math.min(o, math.max(0, #l - ROWS)))
        local out = {}
        for i = 1, math.min(ROWS, #l - o) do
            local p = l[o + i]
            out[i] = { text = p.name, detail = K.short(p.new_version, 22) .. ((p.repository == "aur") and "  aur" or "") }
        end
        return out
    end)
    add(C.rows { id = "updates-list", pal = K.pal, items = items, selected = 0, max = ROWS, row_h = RH, size = 18,
        detail_max = 220, keys = false, box = { x = 4, y = LY, w = w - 36, h = ROWS * RH }, at = at, visible = open,
        on_select = function() end,
        on_wheel = function(_, steps) scroll(steps > 0 and -1 or 1) end })
    faces[#faces + 1] = K.text(computed({ pkgs, off }, function(l, o)
        if #l <= ROWS then return "" end
        local first = math.min(o, #l - ROWS) + 1
        return string.format("%d–%d of %d", first, first + ROWS - 1, #l)
    end), w - 40, LY + ROWS * RH + 18, 15, { italic = true, align = "end", width = 200, opacity = 0.55 })
    faces[#faces + 1] = K.text(computed({ n, seen }, function(k, u)
        if k > 0 or not u then return "" end
        return u.checking and "" or "Nothing to install"
    end), w / 2, LY + 2 * RH, 21, { italic = true, align = "center", width = w - 80, opacity = 0.55 })

    -- Installing: the steps as a reading, the package, pacman's last line; or how the last install ended.
    local BY = LY + ROWS * RH + 48
    local steps = K.over(seen, function(u)
        local t = u.install_total_steps or 0
        return t > 0 and (u.install_current_step or 0) / t or 0
    end, 0)
    faces[#faces + 1] = K.when(installing, K.gauge { id = "updates-steps", value = steps, box = { x = 40, y = BY - 22, w = w - 80, h = 44 },
        label = K.over(seen, function(u)
            if (u.install_total_steps or 0) == 0 then return "Starting…" end
            return string.format("%d of %d", u.install_current_step, u.install_total_steps)
        end, ""), label_w = 90,
        figure = K.over(seen, function(u) return K.short(u.install_current_package or "", 10) end, "") })
    local ended = K.over(seen, function(u)
        if u.installing or not u.install_finished_at then
            if u.install_error then return "Couldn't run the install: " .. K.short(u.install_error, 40) end
            return ""
        end
        local t = K.when_at(u.install_finished_at)
        local code = u.install_exit_code
        if code == 0 then return "Installed at " .. t end
        if code == 126 then return "Not installed: the password prompt was dismissed" end
        if code == 127 then return "Not installed: no password prompt answered" end
        if code == nil then return "The install was stopped at " .. t end
        return string.format("The install failed at %s (exit %d)", t, code)
    end, "")
    local failed = K.over(seen, function(u) return not u.installing and u.install_exit_code ~= nil and u.install_exit_code ~= 0 end, false)
    faces[#faces + 1] = K.when(installing:map(function(v) return not v end),
        K.text(ended, 40, BY + 34, 17, { width = w - 80, elide = true, italic = true, opacity = 0.8,
            role = failed:map(function(f) return f and "verm" or "pen" end) }))
    faces[#faces + 1] = K.text(K.over(seen, function(u)
        if not (u.installing or (u.install_exit_code or 0) ~= 0) then return "" end
        local l = u.install_log or {}
        return l[#l] or ""
    end, ""), 40, BY + 60, 14, { width = w - 80, elide = true, opacity = 0.5 })

    -- Buttons: Check now, and Install (the key blot) while there is something to install.
    local can_check = K.over(seen, function(u) return u.package_manager ~= nil and not u.checking and not u.installing end, false)
    local cf, ch = C.button { id = "updates-check", pal = K.pal, text = "Check now", size = 19, at = at,
        box = { x = w - 330, y = BY - 22, w = 130, h = 44 }, visible = K.both(open, can_check),
        on_click = function() up:check() end }
    add(K.when(can_check, cf), ch)
    local can_install = computed({ n, seen }, function(k, u) return k > 0 and u ~= false and u ~= nil and not u.installing end)
    local function install()
        if not can_install:get() then return end
        Act.run("updates.install " .. n:get(), function() up:install() end)
    end
    local inf, inh = C.button { id = "updates-install", pal = K.pal, kind = "key", text = "Install", name = "Install the updates",
        at = at, box = { x = w - 180, y = BY - 17, w = 140, h = 34 }, visible = K.both(open, can_install), on_click = install }
    add(K.when(can_install, inf), inh)

    local function key(k)
        local name = k.name
        if name == "Down" then scroll(1)
        elseif name == "Up" then scroll(-1)
        elseif name == "Page_Down" then scroll(ROWS)
        elseif name == "Page_Up" then scroll(-ROWS)
        elseif name == "BackSpace" then ctx.pop:set("qs")
        else return false end
        return true
    end
    open:on_change(function(o) if o then off:set(0) end end)
    return { open = open, blobs = blobs, letters = K.letters_at("updates", c, open, faces), hits = { K.hits_at(c, open, M.W, M.H, hits) },
        key = key, card = c, count = n, busy = busy }
end

return M
