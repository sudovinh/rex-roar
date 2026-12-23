-- Run by the menu bar app as `rex do feed.lua --all`. Prints the whole status list as one
-- JSON line at start and after every change, so the app keeps no state of its own.
local dir = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)[/\\][^/\\]*$") or "."
local status = dofile(dir .. "/status.lua")

-- Focus moves often and mostly change nothing the app shows, so an unchanged list isn't
-- printed again.
local last
local function emit()
  local rows, sessions = status.snapshot(rex, rex.args and rex.args.helpers)
  local line = rex.json.encode({ rows = rows, sessions = sessions })
  if line == last then
    return
  end
  last = line
  io.stdout:write(line, "\n")
  io.stdout:flush()
end

-- Status changes arrive in bursts; one snapshot after the burst is enough. A burst that
-- never pauses still gets one within a second.
local pending
local bumps = 0
local function changed()
  if pending then
    if bumps >= 4 then
      return
    end
    pending:cancel()
    bumps = bumps + 1
  end
  pending = rex.after(0.2, function()
    pending = nil
    bumps = 0
    emit()
  end)
end

for _, event in ipairs({
  "terminal.program_status_changed",
  "terminal.program_status_removed",
  "block_closed",
  "session_destroyed",
  "session_label_changed",
  -- Focus moved to another pane or tab: the app clears what you are now looking at.
  "session_view_changed",
  "active_window_changed",
}) do
  rex.on(event, changed)
end

-- Not called directly: other sessions can't be read until the script is listening.
rex.after(0, emit)
