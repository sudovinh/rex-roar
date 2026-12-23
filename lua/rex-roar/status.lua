-- Reads every terminal's root Program Status record. `rex` is passed in so specs can fake it.
local M = {}

local TERMINAL = "com.superlogical.terminal"

-- Lower sorts first: what needs you, then what is ready, then what is busy.
M.rank = { blocked = 1, error = 1, done = 2, working = 3 }

-- A program can report extra facts in child records. `context` holds how full the
-- agent's context window is, as text. bin/roar-status sends it. Every other child
-- record with a state is a task, such as a subagent running inside the agent.
local function child(records, id)
  for _, r in ipairs(records or {}) do
    if r.id == id then
      return r
    end
  end
end

-- A pane can close while we read, and details are extras. One failed call must not
-- lose the other terminals' rows.
local function ask(rex, method, args)
  local ok, out = pcall(rex.block.call, TERMINAL, method, args)
  return ok and out or {}
end

local function blocks_of(rex, session_id)
  local ok, out = pcall(rex.call, "session.list_blocks", { session_id = session_id })
  return ok and out and out.blocks or {}
end

local function panes_of(node, out)
  if node and node.block_id then
    out[#out + 1] = node.block_id
  elseif node and node.split then
    panes_of(node.split.before, out)
    panes_of(node.split.after, out)
  end
  return out
end

-- The pane that gets typing in the session's active tab, each tab's label by window id,
-- every pane's block id and window id in tab and layout order, and each tab's focused
-- pane by window id. Rex doesn't say which
-- session its app shows, so each session has a focused pane.
local function view_of(rex, session_id)
  local tabs, order, focus = {}, {}, {}
  local ok, view = pcall(rex.call, "session.view", { session_id = session_id })
  if not (ok and view) then
    return nil, tabs, order, focus
  end
  local focused
  for _, w in ipairs(view.windows or {}) do
    if w.window_id ~= nil then
      tabs[w.window_id] = w.label
      focus[w.window_id] = w.focused_block_id
      for _, layer in ipairs(w.layers or {}) do
        for _, id in ipairs(panes_of(layer.layout, {})) do
          order[#order + 1] = { block_id = id, window_id = w.window_id }
        end
      end
    end
    if w.window_id ~= nil and w.window_id == view.active_window_id then
      focused = w.focused_block_id
    end
  end
  return focused, tabs, order, focus
end

-- How far `label` is indented when it starts with one of `patterns`, as a subagent's
-- `↳ name` tab does, or nil. Invisible characters don't count: Rex trims leading spaces,
-- so tools keep an indent behind a zero-width space. Keep in step with Quiet.swift.
local INVISIBLE = { "\226\128\139", "\226\128\140", "\226\128\141", "\226\129\160", "\239\187\191" }
-- `text` without invisible characters, split into its leading space and the rest.
local function plain(text)
  text = text or ""
  for _, mark in ipairs(INVISIBLE) do
    text = text:gsub(mark, "")
  end
  return text:match("^(%s*)(.*)$")
end

local function indent(label, patterns)
  local space, rest = plain(label)
  for _, p in ipairs(patterns) do
    if rest:sub(1, #p) == p then
      return #space
    end
  end
end

-- Each helper pane's lead: the pane that most likely started it. Rex doesn't record who
-- opened a pane, so this follows the labels and order that helper tools leave. A helper
-- tab's lead is the nearest pane before it that is less indented; a helper pane's is the
-- nearest such pane in its own tab, before it or else after. A helper is a pane whose
-- label, or its tab's label, starts with one of `patterns`; any other pane counts as -1.
local function leads_of(order, labels, tabs, focus, focused, patterns)
  -- Matched as Quiet.swift matches them: invisible characters and leading space dropped.
  local wanted = {}
  for _, p in ipairs(patterns) do
    local _, rest = plain(p)
    if rest ~= "" then
      wanted[#wanted + 1] = rest
    end
  end
  local depth, helper_tab, at = {}, {}, {}
  for i, p in ipairs(order) do
    at[p.block_id] = i
    if helper_tab[p.window_id] == nil then
      helper_tab[p.window_id] = indent(tabs[p.window_id], wanted) or false
    end
    depth[i] = indent(labels[p.block_id], wanted) or helper_tab[p.window_id] or -1
  end
  local leads = {}
  for i, p in ipairs(order) do
    -- A helper pane in an ordinary tab looks in its own tab; a helper tab, in others.
    local pane = helper_tab[p.window_id] == false
    local function nearest(from, to, step)
      for j = from, to, step do
        if depth[j] < depth[i] and (order[j].window_id == p.window_id) == pane then
          return order[j]
        end
      end
    end
    local lead = depth[i] >= 0 and (nearest(i - 1, 1, -1) or (pane and nearest(i + 1, #order, 1)))
    -- In a split lead tab, the pane you last typed in is likelier the agent than a shell.
    local k = lead and not pane and at[focus[lead.window_id]]
    if k and depth[k] < depth[i] then
      lead = order[k]
    end
    if lead then
      leads[p.block_id] = {
        block_id = lead.block_id,
        window_id = lead.window_id,
        label = labels[lead.block_id],
        tab = tabs[lead.window_id],
        focused = lead.block_id == focused or nil,
      }
    end
  end
  return leads
end

-- A child record with a state, but not the context size.
local function is_task(r)
  return r.id ~= nil and r.id ~= "" and r.id ~= "context" and M.rank[r.state] ~= nil
end

-- The tasks, in id order.
local function tasks_of(records)
  local tasks = {}
  for _, r in ipairs(records or {}) do
    if is_task(r) then
      tasks[#tasks + 1] = { id = r.id, state = r.state, title = r.title, msg = r.msg }
    end
  end
  table.sort(tasks, function(a, b)
    return a.id < b.id
  end)
  return tasks
end

-- The record a row shows. A task that needs you beats a root that doesn't, since a
-- program can work, or sit at its prompt, while a worker waits on you, unless the root
-- reported since. Otherwise the root, and with no root, a working task before a finished
-- one, so a terminal is done only when all of its tasks are. Ties go to the newest.
local function shown(records, top)
  local order = { blocked = 1, error = 1, working = 2, done = 3 }
  local function newer(a, b)
    return (a.updated_at or "") > (b.updated_at or "")
  end
  local task
  for _, r in ipairs(records or {}) do
    if
      is_task(r)
      and (
        not task
        or order[r.state] < order[task.state]
        or (order[r.state] == order[task.state] and newer(r, task))
      )
    then
      task = r
    end
  end
  local urgent = task and order[task.state] == 1 and not (top and newer(top, task))
  if top and M.rank[top.state] and (M.rank[top.state] == 1 or not urgent) then
    return top
  end
  return task
end

local function root(records)
  for _, r in ipairs(records or {}) do
    if r.id == nil or r.id == "" then
      return r
    end
  end
end

-- One row per terminal whose root record, or else one of its tasks, is blocked, error,
-- done or working, then every session's name. The app matches Rex's window title against
-- all of them. `helpers` are the label patterns of helper panes, `↳` when nil.
function M.snapshot(rex, helpers)
  helpers = helpers or { "↳" }
  local rows, names = {}, {}
  local ok, list = pcall(rex.call, "session.list")
  list = ok and list or {}
  for _, s in ipairs(list.sessions or {}) do
    names[#names + 1] = s.label
    local focused, tabs, order, focus = view_of(rex, s.session_id)
    local blocks, labels = blocks_of(rex, s.session_id), {}
    for _, b in ipairs(blocks) do
      labels[b.block_id] = b.label
    end
    -- Grouping is extra: an odd view must not lose the session's rows.
    local found, leads = pcall(leads_of, order, labels, tabs, focus, focused, helpers)
    leads = found and leads or {}
    for _, b in ipairs(blocks) do
      if b.creator_name == TERMINAL then
        local at = { session_id = s.session_id, block_id = b.block_id }
        local status = ask(rex, "program_status", at)
        local top = root(status.records)
        local r = shown(status.records, top)
        if r then
          local context = child(status.records, "context")
          local tasks = tasks_of(status.records)
          rows[#rows + 1] = {
            session_id = s.session_id,
            session = s.label,
            block_id = b.block_id,
            window_id = b.window_id,
            label = b.label,
            tab = tabs[b.window_id],
            state = r.state,
            kind = r.kind,
            app = r.effective_app or r.app or (top and (top.effective_app or top.app)),
            msg = r.msg,
            updated_at = r.updated_at,
            progress = r.progress,
            pid = (r.owner or (top and top.owner) or {}).pid,
            context = context and context.msg,
            cwd = (ask(rex, "process", at).foreground or {}).cwd,
            title = ask(rex, "title", at).title,
            focused = b.block_id == focused or nil,
            tasks = #tasks > 0 and tasks or nil,
            lead = leads[b.block_id],
          }
        end
      end
    end
  end
  table.sort(rows, function(a, b)
    if M.rank[a.state] ~= M.rank[b.state] then
      return M.rank[a.state] < M.rank[b.state]
    end
    return a.block_id < b.block_id
  end)
  return rows, names
end

-- One line per row for people: state, session, pane, app, message. A missing field is "-".
-- One field: control characters (tabs, newlines, escapes) become spaces, so a message
-- can't break the columns or send the terminal escape sequences.
local function field(text)
  return (tostring(text):gsub("%c", " "):gsub("  +", " "):match("^ ?(.-) ?$"))
end

function M.lines(rows)
  local out = {}
  for _, r in ipairs(rows) do
    out[#out + 1] = table.concat({
      field(r.state),
      field(r.session or "-"),
      field(r.label or "-"),
      field(r.app or "-"),
      field(r.msg or ""),
    }, "\t") .. "\n"
  end
  return table.concat(out)
end

return M
