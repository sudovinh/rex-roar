-- Run by the menu bar app as `rex do feed.lua --all`. Prints the whole status list as one
-- JSON line at start and after every change, so the app keeps no state of its own.
local dir = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)[/\\][^/\\]*$") or "."
local status = dofile(dir .. "/status.lua")

local function emit()
  io.stdout:write(rex.json.encode({ rows = status.snapshot(rex) }), "\n")
  io.stdout:flush()
end

-- Status changes arrive in bursts; one snapshot after the burst is enough.
local pending
local function changed()
  if pending then
    pending:cancel()
  end
  pending = rex.after(0.2, emit)
end

for _, event in ipairs({
  "terminal.program_status_changed",
  "terminal.program_status_removed",
  "block_closed",
  "session_destroyed",
  "session_label_changed",
}) do
  rex.on(event, changed)
end

-- Not called directly: other sessions can't be read until the script is listening.
rex.after(0, emit)
