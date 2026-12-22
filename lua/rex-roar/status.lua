-- Reads every terminal's root Program Status record. `rex` is passed in so specs can fake it.
local M = {}

local TERMINAL = "com.superlogical.terminal"

-- Lower sorts first: what needs you, then what is ready, then what is busy.
M.rank = { blocked = 1, error = 1, done = 2, working = 3 }

-- A program can report extra facts in child records. `context` holds how full the
-- agent's context window is, as text. bin/roar-status sends it.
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

-- The pane that gets typing in the session's active tab, and each tab's label by window
-- id. Rex doesn't say which session its app shows, so each session has a focused pane.
local function view_of(rex, session_id)
  local tabs = {}
  local ok, view = pcall(rex.call, "session.view", { session_id = session_id })
  if not (ok and view) then
    return nil, tabs
  end
  local focused
  for _, w in ipairs(view.windows or {}) do
    if w.window_id ~= nil then
      tabs[w.window_id] = w.label
    end
    if w.window_id ~= nil and w.window_id == view.active_window_id then
      focused = w.focused_block_id
    end
  end
  return focused, tabs
end

local function root(records)
  for _, r in ipairs(records or {}) do
    if r.id == nil or r.id == "" then
      return r
    end
  end
end

-- One row per terminal whose root record is blocked, error, done or working, then every
-- session's name. The app matches Rex's window title against all of them.
function M.snapshot(rex)
  local rows, names = {}, {}
  local ok, list = pcall(rex.call, "session.list")
  list = ok and list or {}
  for _, s in ipairs(list.sessions or {}) do
    names[#names + 1] = s.label
    local focused, tabs = view_of(rex, s.session_id)
    for _, b in ipairs(blocks_of(rex, s.session_id)) do
      if b.creator_name == TERMINAL then
        local at = { session_id = s.session_id, block_id = b.block_id }
        local status = ask(rex, "program_status", at)
        local r = root(status.records)
        if r and M.rank[r.state] then
          local context = child(status.records, "context")
          rows[#rows + 1] = {
            session_id = s.session_id,
            session = s.label,
            block_id = b.block_id,
            window_id = b.window_id,
            label = b.label,
            tab = tabs[b.window_id],
            state = r.state,
            kind = r.kind,
            app = r.effective_app or r.app,
            msg = r.msg,
            updated_at = r.updated_at,
            progress = r.progress,
            pid = r.owner and r.owner.pid,
            context = context and context.msg,
            cwd = (ask(rex, "process", at).foreground or {}).cwd,
            title = ask(rex, "title", at).title,
            focused = b.block_id == focused or nil,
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
