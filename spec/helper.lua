-- Shared test setup: loads "rex-roar.*" from lua/ and builds a fake `rex`.
local helper = {}
package.loaded["spec.helper"] = helper

table.insert(package.loaders, 2, function(name)
  local rest = name:match("^rex%-roar%.(.+)$")
  local path
  if name == "rex-roar" then
    path = "./lua/rex-roar/init.lua"
  elseif rest then
    path = "./lua/rex-roar/" .. rest:gsub("%.", "/") .. ".lua"
  else
    return nil
  end
  local chunk, err = loadfile(path)
  return chunk or ("\n\tcannot load " .. path .. ": " .. tostring(err))
end)

local TERMINAL = "com.superlogical.terminal"

-- sessions: { { id, label, focused = block id, optional,
--   blocks = { { id, records = {...}, creator, cwd, title, tab, label, window = optional } } } }
-- Blocks with the same `window` share a tab, as panes in layout order; the first one's
-- `tab` labels it. Without `window`, each block has a tab of its own.
local function window_of(b)
  return "window:" .. (b.window or b.id)
end

-- The panes of one tab as Rex's layout tree: each split holds a pane and the rest.
local function layout(blocks, i)
  i = i or 1
  if i == #blocks then
    return { block_id = blocks[i].id }
  end
  return { split = { before = { block_id = blocks[i].id }, after = layout(blocks, i + 1) } }
end

-- The fake records every call in `rex.calls` and every action in `rex.actions`.
function helper.fake_rex(sessions)
  local rex = { calls = {}, actions = {}, block = {} }
  local function note(name, args)
    rex.calls[#rex.calls + 1] = { name = name, args = args }
  end
  function rex.call(method, args)
    if method == "session.list" then
      local out = {}
      for _, s in ipairs(sessions) do
        out[#out + 1] = { session_id = s.id, label = s.label }
      end
      return { sessions = out }
    end
    for _, s in ipairs(sessions) do
      if s.id == args.session_id and method == "session.view" then
        -- `focused` names the active tab's focused pane.
        local windows, panes = {}, {}
        for _, b in ipairs(s.blocks) do
          local id = window_of(b)
          if not panes[id] then
            panes[id] = {}
            windows[#windows + 1] = { window_id = id, label = b.tab, focused_block_id = b.id }
          end
          table.insert(panes[id], b)
        end
        for _, w in ipairs(windows) do
          for _, b in ipairs(panes[w.window_id]) do
            if b.id == s.focused then
              w.focused_block_id = b.id
            end
          end
        end
        for _, w in ipairs(windows) do
          w.layers = { { layout = layout(panes[w.window_id]) } }
        end
        local active
        for _, b in ipairs(s.blocks) do
          if b.id == s.focused then
            active = window_of(b)
          end
        end
        return { active_window_id = active, windows = windows }
      end
      if s.id == args.session_id then
        local out = {}
        for _, b in ipairs(s.blocks) do
          out[#out + 1] = {
            block_id = b.id,
            label = b.label or "shell",
            window_id = window_of(b),
            creator_name = b.creator or TERMINAL,
          }
        end
        return { blocks = out }
      end
    end
    return nil, "no such session"
  end
  function rex.block.call(_, method, args)
    for _, s in ipairs(sessions) do
      for _, b in ipairs(s.blocks) do
        if b.id == args.block_id then
          if b.broken then
            error("block closed")
          end
          if method == "process" then
            return b.cwd and { foreground = { cwd = b.cwd } } or error("no process")
          elseif method == "title" then
            return { title = b.title }
          end
          return { records = b.records }
        end
      end
    end
    return nil, "no such block"
  end
  function rex.exec(argv)
    note("exec", argv)
    return { ok = true, code = 0 }
  end
  function rex.action(def)
    rex.actions[def.name] = def
  end
  return rex
end

return helper
