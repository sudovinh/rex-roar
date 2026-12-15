local helper = require("spec.helper")

local function setup(sessions)
  _G.rex = helper.fake_rex(sessions)
  package.loaded["rex-roar"] = nil
  require("rex-roar").setup()
  return _G.rex
end

describe("rex-roar actions", function()
  after_each(function()
    _G.rex = nil
  end)

  it("registers start, stop and next", function()
    local rex = setup({})
    assert.is_table(rex.actions.roar_start)
    assert.is_table(rex.actions.roar_stop)
    assert.is_table(rex.actions.roar_next)
  end)

  it("roar_next asks the app to jump", function()
    local rex = setup({})
    rex.actions.roar_next.run({}, {})
    assert.same({ { name = "exec", args = { "open", "-g", "rexroar://next" } } }, rex.calls)
  end)
end)
