-- Every call that changes this machine goes through `Act.run`: Wi-Fi, Bluetooth, volume,
-- brightness, radios, power, updates, inhibitors, launching apps. A bed's system bus is the real
-- one, so a shell under test runs with `NEST_SETENV=INK_DRY=1`: then each call becomes a log line
-- and an entry in `mantle -c <cfg> call dry` (the last 50, oldest first), and nothing happens.
local M = {}

M.dry = os.getenv("INK_DRY") == "1"

local done = state("dry_log", {})

-- `what` names the call for the log ("wifi.join Linden"); `fn(...)` does it for real.
function M.run(what, fn, ...)
    if not M.dry then return fn(...) end
    log.info("dry: " .. what)
    local l, n = done:get() or {}, {}
    for i, v in ipairs(l) do n[i] = v end
    n[#n + 1] = what
    while #n > 50 do table.remove(n, 1) end
    done:set(n)
    return nil
end

action("dry", function() return { dry = M.dry, calls = done:get() or {} } end)

return M
