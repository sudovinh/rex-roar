-- rex-roar: palette actions for the Rex Roar menu bar app. Call setup() from your Rex init.lua.
local M = {}

M.version = "0.3.0"

local APP = "Rex Roar"

function M.setup()
  rex.action({
    name = "roar_start",
    title = "Roar: Start",
    category = "Roar",
    run = function()
      return rex.exec({ "open", "-a", APP })
    end,
  })
  rex.action({
    name = "roar_stop",
    title = "Roar: Stop",
    category = "Roar",
    run = function()
      return rex.exec({ "osascript", "-e", 'quit app "' .. APP .. '"' })
    end,
  })
  rex.action({
    name = "roar_next",
    title = "Roar: Jump to Next Waiting",
    category = "Roar",
    description = "Go to the next agent that is blocked, failed or finished.",
    run = function()
      -- The app keeps track of what you have already looked at, so it picks.
      return rex.exec({ "open", "-g", "rexroar://next" })
    end,
  })
end

return M
