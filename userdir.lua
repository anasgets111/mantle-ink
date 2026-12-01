-- Where the owner's settings live, and how the shell reads them (shell/NOTES.md, "Settings window").
--
-- `require` searches only the config directory, and the reload watcher follows linked directories,
-- so the owner's settings come in through a link inside `shell/`:
--
--   live   `shell/user` -> ~/.config/ink, as each checkout has always made it; the module is
--          `user.settings`. INK_USER_DIR unset.
--   a bed  INK_USER_DIR=/abs/test/dir (passed with NEST_SETENV), and `shell/bed` -> that directory
--          (gitignored, made by `tools/userbed.sh`); the module is `bed.settings`. `shell/user` is
--          never read, so a checkout that has the owner's link can't hand the owner's gates to a
--          bed, and nothing in a bed ever names ~/.config/ink.
--
-- The settings window writes `U.file` and nothing else, and only once `U.check` has proven that
-- the link the shell reads resolves to that same directory, and, in a dry shell, that it is not
-- the owner's.
local U = {}

local HOME = os.getenv("HOME") or ""
U.REAL = HOME .. "/.config/ink"

local env = os.getenv("INK_USER_DIR")
if env == "" then env = nil end
if env and env:sub(1, 2) == "~/" then env = HOME .. env:sub(2) end
U.bed = env ~= nil
U.link = U.bed and "bed" or "user"
U.module = U.link .. ".settings"
U.dir = (env or U.REAL):gsub("/+$", "")
U.file = U.dir .. "/settings.lua"
U.link_path = mantle.config_dir .. "/" .. U.link
-- A relative INK_USER_DIR is refused (file.write takes absolute paths only).
U.bad_env = (env ~= nil and env:sub(1, 1) ~= "/") and ("INK_USER_DIR must be an absolute path, not " .. env) or nil

-- Runs the owner's settings against S (after the repo's). Returns why they failed, or nil (absent
-- counts as fine).
function U.apply(S)
    local ok, f = pcall(require, U.module)
    if ok and type(f) == "function" then
        local ran, err = pcall(f, S)
        if not ran then return tostring(err) end
    elseif not ok and not tostring(f):find("module '" .. U.module .. "' not found", 1, true) then
        return tostring(f)
    end
    return nil
end

-- The write guard, failing closed. `done(ok, why)`: ok when the link the shell reads resolves to
-- U.dir (and, in a dry shell, U.dir is not the owner's ~/.config/ink); else why not. Resolved with
-- `realpath -m`, so a directory that doesn't exist yet still compares.
function U.check(dry, done)
    if U.bad_env then return done(false, U.bad_env) end
    if dry and not U.bed then
        return done(false, "a dry shell saves only to a test directory: run it with INK_USER_DIR set")
    end
    process.capture("realpath", { "-m", "--", U.link_path, U.dir, U.REAL }, function(out, code)
        -- nil: a reload killed it; the next evaluation checks again, so leave the verdict as it is.
        if code == nil then return end
        if code ~= 0 or not out then return done(false, "realpath failed (" .. tostring(code) .. ")") end
        local l, d, r = out:match("^([^\n]*)\n([^\n]*)\n([^\n]*)")
        if not l then return done(false, "realpath gave no answer") end
        if dry and d == r then return done(false, "a dry shell never saves to ~/.config/ink") end
        if l ~= d then
            local how = U.bed and ("ln -sfn " .. U.dir .. " shell/bed") or "ln -s ~/.config/ink shell/user"
            return done(false, string.format("shell/%s doesn't lead to %s (%s)", U.link, U.dir, how))
        end
        done(true)
    end)
end

return U
