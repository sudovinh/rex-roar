local helper = require("spec.helper")
local status = require("rex-roar.status")

describe("status.snapshot", function()
  it("lists root records, what needs you first", function()
    local rex = helper.fake_rex({
      {
        id = "s1",
        label = "work",
        blocks = {
          { id = "b1", records = { { state = "working", app = "pi" } } },
          { id = "b2", records = { { id = "", state = "done", effective_app = "claude-code" } } },
          { id = "b3", records = { { state = "idle" } } },
        },
      },
      {
        id = "s2",
        label = "home",
        blocks = {
          {
            id = "b4",
            records = {
              { state = "blocked", kind = "permission", msg = "rm?", updated_at = "t1" },
            },
          },
          { id = "b5", records = { { state = "error" } }, creator = "com.example.other" },
        },
      },
    })
    local rows = status.snapshot(rex)
    assert.same({ "b4", "b2", "b1" }, { rows[1].block_id, rows[2].block_id, rows[3].block_id })
    assert.same({
      session_id = "s2",
      session = "home",
      block_id = "b4",
      window_id = "window:b4",
      label = "shell",
      state = "blocked",
      kind = "permission",
      msg = "rm?",
      updated_at = "t1",
    }, rows[1])
    assert.equal("claude-code", rows[2].app)
  end)

  it("keeps going when a terminal can't be read", function()
    local rex = helper.fake_rex({
      {
        id = "s1",
        label = "work",
        blocks = {
          { id = "b1", broken = true, records = { { state = "blocked" } } },
          { id = "b2", records = { { state = "done" } } },
        },
      },
    })
    local rows = status.snapshot(rex)
    assert.equal(1, #rows)
    assert.equal("b2", rows[1].block_id)
  end)

  it("adds the folder, task title, process and context size", function()
    local rex = helper.fake_rex({
      {
        id = "s1",
        label = "work",
        blocks = {
          {
            id = "b1",
            cwd = "/code/app",
            title = "Fix login",
            records = {
              { state = "working", progress = 40, owner = { pid = 7 } },
              { id = "context", state = "idle", msg = "62%" },
            },
          },
        },
      },
    })
    local row = status.snapshot(rex)[1]
    assert.same(
      { "/code/app", "Fix login", 7, 40, "62%" },
      { row.cwd, row.title, row.pid, row.progress, row.context }
    )
  end)

  it("lists child records as tasks, without the context size", function()
    local rex = helper.fake_rex({
      {
        id = "s1",
        label = "work",
        blocks = {
          {
            id = "b1",
            records = {
              { state = "working" },
              { id = "task/b", state = "done", title = "tests" },
              { id = "task/a", state = "blocked", title = "lint", msg = "ok?" },
              { id = "context", state = "idle", msg = "62%" },
            },
          },
        },
      },
    })
    local rows = status.snapshot(rex)
    assert.same({
      { id = "task/a", state = "blocked", title = "lint", msg = "ok?" },
      { id = "task/b", state = "done", title = "tests" },
    }, rows[1].tasks)
    assert.equal("blocked", rows[1].state, "the blocked task needs you")
  end)

  it("lists an idle terminal by its most urgent task", function()
    local rex = helper.fake_rex({
      {
        id = "s1",
        label = "work",
        blocks = {
          {
            id = "b1",
            records = {
              { state = "idle" },
              { id = "bg1", state = "working" },
              { id = "bg2", state = "blocked", kind = "question", updated_at = "t2" },
            },
          },
          { id = "b2", records = { { state = "idle" }, { id = "context", state = "idle" } } },
        },
      },
    })
    local rows = status.snapshot(rex)
    assert.equal(1, #rows)
    assert.same(
      { "blocked", "question", "t2" },
      { rows[1].state, rows[1].kind, rows[1].updated_at }
    )
  end)

  it("marks the focused pane of each session's active tab", function()
    local rex = helper.fake_rex({
      {
        id = "s1",
        label = "work",
        focused = "b2",
        blocks = {
          { id = "b1", records = { { state = "done" } } },
          { id = "b2", records = { { state = "done" } } },
        },
      },
      { id = "s2", label = "home", blocks = { { id = "b3", records = { { state = "done" } } } } },
    })
    local focused = {}
    for _, row in ipairs(status.snapshot(rex)) do
      focused[row.block_id] = row.focused
    end
    assert.same({ b2 = true }, focused)
  end)

  it("adds the label of each terminal's tab", function()
    local rex = helper.fake_rex({
      {
        id = "s1",
        label = "work",
        blocks = {
          { id = "b1", tab = "\226\128\139↳ ideas", records = { { state = "done" } } },
          { id = "b2", records = { { state = "done" } } },
        },
      },
    })
    local rows = status.snapshot(rex)
    assert.same({ "\226\128\139↳ ideas" }, { rows[1].tab, rows[2].tab })
  end)

  it("names every session, with agents or not", function()
    local rex = helper.fake_rex({
      { id = "s1", label = "work", blocks = { { id = "b1", records = { { state = "done" } } } } },
      { id = "s2", label = "x - work", blocks = {} },
    })
    local _, sessions = status.snapshot(rex)
    assert.same({ "work", "x - work" }, sessions)
  end)

  it("returns nothing when the server has no sessions", function()
    assert.same({}, status.snapshot(helper.fake_rex({})))
  end)
end)

describe("status.snapshot tasks", function()
  local function state(records)
    local rows = status.snapshot(helper.fake_rex({
      { id = "s1", label = "work", blocks = { { id = "b1", records = records } } },
    }))
    return rows[1] and rows[1].state or false
  end

  it("lets a task that needs you beat a working agent", function()
    assert.equal("blocked", state({ { state = "working" }, { id = "t", state = "blocked" } }))
    assert.equal("blocked", state({ { state = "blocked" }, { id = "t", state = "error" } }))
    assert.equal("working", state({ { state = "working" }, { id = "t", state = "done" } }))
  end)

  it("lets a newer report from the agent beat an older task", function()
    local r = { state = "done", updated_at = "2026-12-22T10:05:00Z" }
    local function task(at)
      return { id = "t", state = "error", updated_at = "2026-12-22T10:" .. at .. ":00Z" }
    end
    assert.equal("done", state({ r, task("00") }))
    assert.equal("error", state({ r, task("06") }))
  end)

  it("shows the newest of tasks in the same state", function()
    local rows = status.snapshot(helper.fake_rex({
      {
        id = "s1",
        label = "work",
        blocks = {
          {
            id = "b1",
            records = {
              { state = "idle" },
              { id = "a", state = "done", updated_at = "2026-12-22T10:01:00Z", msg = "old" },
              { id = "b", state = "done", updated_at = "2026-12-22T10:05:00Z", msg = "new" },
            },
          },
        },
      },
    }))
    assert.equal("new", rows[1].msg)
  end)

  it("keeps an idle agent working while any task works", function()
    assert.equal(
      "working",
      state({ { state = "idle" }, { id = "a", state = "done" }, { id = "b", state = "working" } })
    )
    assert.equal("done", state({ { state = "idle" }, { id = "a", state = "done" } }))
  end)

  it("keeps the agent's app and process for a task's state", function()
    local rows = status.snapshot(helper.fake_rex({
      {
        id = "s1",
        label = "work",
        blocks = {
          {
            id = "b1",
            records = {
              { state = "idle", app = "pi", owner = { pid = 7 } },
              { id = "t", state = "working" },
            },
          },
        },
      },
    }))
    assert.same({ "pi", 7 }, { rows[1].app, rows[1].pid })
  end)
end)

describe("status.snapshot leads", function()
  local ZWSP = "\226\128\139"
  local function leads(sessions, helpers)
    local out = {}
    for _, row in ipairs(status.snapshot(helper.fake_rex(sessions), helpers)) do
      out[row.block_id] = row.lead and row.lead.block_id or false
    end
    return out
  end
  local function working()
    return { { state = "working" } }
  end

  it("gives a helper tab the tab before it, even with no status", function()
    local rows = status.snapshot(helper.fake_rex({
      {
        id = "s1",
        label = "work",
        blocks = {
          { id = "lead", tab = "api", label = "claude" },
          {
            id = "h1",
            tab = ZWSP .. "↳ tests",
            label = ZWSP .. "↳ tests",
            records = working(),
          },
          { id = "h2", tab = ZWSP .. "↳ docs (w)", records = working() },
        },
      },
    }))
    assert.same(
      { block_id = "lead", window_id = "window:lead", label = "claude", tab = "api" },
      rows[1].lead
    )
    assert.equal("lead", rows[2].lead.block_id)
  end)

  it("nests by indent: a deeper helper's lead is the shallower one before it", function()
    assert.same(
      { lead = false, h1 = "lead", h2 = "h1", h3 = "lead" },
      leads({
        {
          id = "s1",
          label = "work",
          blocks = {
            { id = "lead", tab = "api", records = working() },
            { id = "h1", tab = ZWSP .. "↳ a", records = working() },
            { id = "h2", tab = ZWSP .. "    ↳ b", records = working() },
            { id = "h3", tab = ZWSP .. "↳ c", records = working() },
          },
        },
      })
    )
  end)

  it("gives a helper pane the pane it split from, on either side", function()
    assert.same(
      { right = "lead", left = "lead2" },
      leads({
        {
          id = "s1",
          label = "work",
          blocks = {
            { id = "lead", window = "t1", tab = "api" },
            { id = "right", window = "t1", label = "↳ tests", records = working() },
            { id = "left", window = "t2", tab = "web", label = "↳ lint", records = working() },
            { id = "lead2", window = "t2" },
          },
        },
      })
    )
  end)

  it("picks the focused pane of a split lead tab", function()
    assert.same(
      { h1 = "agent" },
      leads({
        {
          id = "s1",
          label = "work",
          focused = "agent",
          blocks = {
            { id = "agent", window = "t1", tab = "api" },
            { id = "shell", window = "t1" },
            { id = "h1", tab = "↳ tests", records = working() },
          },
        },
      })
    )
  end)

  it("says when the lead is the pane you would see", function()
    local rows = status.snapshot(helper.fake_rex({
      {
        id = "s1",
        label = "work",
        focused = "lead",
        blocks = {
          { id = "lead", tab = "api" },
          { id = "h1", tab = "↳ tests", records = working() },
        },
      },
    }))
    assert.is_true(rows[1].lead.focused)
  end)

  it("matches the given patterns only, and none turns it off", function()
    local sessions = {
      {
        id = "s1",
        label = "work",
        blocks = {
          { id = "lead", tab = "api" },
          { id = "h1", tab = "sub: tests", records = working() },
          { id = "h2", tab = "↳ docs", records = working() },
        },
      },
    }
    assert.same({ h1 = "lead", h2 = false }, leads(sessions, { "sub:" }))
    assert.same({ h1 = false, h2 = false }, leads(sessions, {}))
    assert.same({ h1 = false, h2 = "h1" }, leads(sessions))
  end)

  it("leaves a helper with nothing before it without a lead", function()
    assert.same(
      { h1 = false },
      leads({
        {
          id = "s1",
          label = "work",
          blocks = { { id = "h1", tab = "↳ x", records = working() } },
        },
      })
    )
  end)
end)

describe("status.lines", function()
  it("prints one tab-separated line per agent: state, session, pane, app, message", function()
    local rows = {
      { state = "blocked", session = "my work", label = "shell", app = "claude-code", msg = "rm?" },
      { state = "done", session = "home", label = "logs", app = "pi" },
      { state = "working", session = "home" },
    }
    assert.same(
      "blocked\tmy work\tshell\tclaude-code\trm?\ndone\thome\tlogs\tpi\t\nworking\thome\t-\t-\t\n",
      status.lines(rows)
    )
  end)

  it("keeps each field on one line, without tabs or control characters", function()
    local rows = {
      { state = "done", session = "s\tt", label = "p", app = "a", msg = "a\nb\27]52;c;x\7" },
    }
    assert.same("done\ts t\tp\ta\ta b ]52;c;x\n", status.lines(rows))
  end)

  it("prints nothing when there are no agents", function()
    assert.same("", status.lines({}))
  end)
end)

describe("status.snapshot with a window that has no id", function()
  it("still reads the rows", function()
    local rex = helper.fake_rex({
      {
        id = "s1",
        label = "work",
        blocks = { { id = "b1", tab = "main", records = { { state = "done" } } } },
      },
    })
    local call = rex.call
    rex.call = function(method, args)
      local out = call(method, args)
      if method == "session.view" then
        table.insert(out.windows, 1, { label = "odd" })
      end
      return out
    end
    local rows = status.snapshot(rex)
    assert.same(1, #rows)
    assert.same("main", rows[1].tab)
  end)
end)
