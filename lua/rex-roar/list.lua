-- Run by bin/roar-list as `rex do list.lua --all`. Prints every agent's status once and
-- exits: one line per agent, or with json=true one JSON line in the feed's format.
local dir = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)[/\\][^/\\]*$") or "."
local status = dofile(dir .. "/status.lua")

-- Other sessions can't be read until the script is listening, so listen to nothing.
rex.on("session_label_changed", function() end)

rex.after(0, function()
  local rows, sessions = status.snapshot(rex)
  if rex.args and rex.args.json then
    io.stdout:write(rex.json.encode({ rows = rows, sessions = sessions }), "\n")
  else
    io.stdout:write(status.lines(rows))
  end
  io.stdout:flush()
  os.exit(0)
end)
