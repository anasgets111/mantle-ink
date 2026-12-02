-- What the lettering shows: the window title, the clock and the date, read from the live
-- capabilities. The workspaces are ws.lua's; the status glyphs read theirs (lib/glyphs.lua).
local M = {}

-- Until the clock's first push, the time as Lua reads it at evaluation (never a fixed date).
M.clock = mantle.clock:map(function(c) return os.date("%H:%M", c.time) end, os.date("%H:%M"))
M.date = mantle.clock:map(function(c) return os.date("%Y-%m-%d", c.time) end, os.date("%Y-%m-%d"))
M.title = mantle.workspaces:map(function(w) return w.active_client and w.active_client.title or "" end, "")

return M
