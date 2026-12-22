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

  it("ignores child records, such as an agent's background tasks", function()
    local rex = helper.fake_rex({
      {
        id = "s1",
        label = "work",
        blocks = {
          { id = "b1", records = { { id = "bg1", state = "working" }, { state = "done" } } },
          { id = "b2", records = { { id = "bg2", state = "blocked" } } },
        },
      },
    })
    local rows = status.snapshot(rex)
    assert.equal(1, #rows)
    assert.equal("done", rows[1].state)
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
