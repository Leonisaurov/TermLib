-- Tests for the extension registry (termlib.plugin).
local t = require("harness")
local tui = require("termlib")

local function registry(opts)
  opts = opts or {}
  return tui.plugin.new{
    product = opts.product or "termlib",
    version = opts.version or "1.2.3",
    ctx = opts.ctx,
  }
end

local function descriptor(name, version, extra)
  local d = { name = name, version = version or "1.0.0" }
  for k, v in pairs(extra or {}) do d[k] = v end
  return d
end

t.describe("plugin / versions", function()
  t.it("parses and compares versions", function()
    local p = tui.plugin.parse_version
    t.eq(#p("1.2.3"), 3)
    t.eq(p("1.2.3")[2], 2)
    t.eq(p("1.2"), nil)
    t.eq(tui.plugin.compare_versions(p("1.2.3"), p("1.2.4")), -1)
    t.eq(tui.plugin.compare_versions(p("2.0.0"), p("1.9.9")), 1)
    t.eq(tui.plugin.compare_versions(p("1.0.0"), p("1.0.0")), 0)
  end)

  t.it("matches the documented constraint operators", function()
    local ok = tui.plugin.satisfies
    t.ok(ok("1.2.3", ">=", "1.0.0"))
    t.ok(ok("1.2.3", nil, "1.0.0"))
    t.not_ok(ok("1.2.3", ">", "1.2.3"))
    t.ok(ok("1.2.9", "~", "1.2.0"))
    t.not_ok(ok("1.3.0", "~", "1.2.0"))
    t.ok(ok("1.9.0", "^", "1.2.0"))
    t.not_ok(ok("2.0.0", "^", "1.2.0"))
    t.ok(ok("1.2.3", "=", "1.2.3"))
    t.not_ok(ok("1.2.3", "<", "1.2.3"))
  end)
end)

t.describe("plugin / registry", function()
  t.it("registers descriptors and rejects duplicates", function()
    local r = registry()
    r:register(descriptor("a", "1.0.0"))
    t.eq(r:get("a").version, "1.0.0")
    t.eq(#r:list(), 1)
    t.error_matches(function() r:register(descriptor("a", "1.1.0")) end, "duplicate extension 'a'")
  end)

  t.it("rejects malformed descriptors", function()
    local r = registry()
    t.error_matches(function() r:register({}) end, "non%-empty name")
    t.error_matches(function() r:register({ name = "x", version = "1" }) end, "MAJOR.MINOR.PATCH")
    t.error_matches(function() r:register({ name = "x", version = "1.0.0", setup = 1 }) end, "setup must be a function")
  end)

  t.it("loads dependencies first and only once", function()
    local r = registry()
    local events = {}
    r:register(descriptor("base", "1.0.0", { setup = function() events[#events + 1] = "base" end }))
    r:register(descriptor("mid", "1.0.0", {
      requires = { "base>=1.0" },
      setup = function() events[#events + 1] = "mid" end,
    }))
    r:register(descriptor("top", "1.0.0", {
      requires = { "mid", "base" },
      setup = function() events[#events + 1] = "top" end,
    }))
    r:load("top")
    t.eq(table.concat(events, ","), "base,mid,top")
    r:load("top")
    t.eq(table.concat(events, ","), "base,mid,top", "setup runs once")
    t.eq(#r:loaded_names(), 3)
  end)

  t.it("checks the product version and dependency versions", function()
    local r = registry({ version = "1.2.3" })
    r:register(descriptor("dep", "1.5.0"))
    r:register(descriptor("needs-product", "1.0.0", { requires = { "termlib>=2.0" } }))
    r:register(descriptor("needs-dep", "1.0.0", { requires = { "dep~1.4" } }))
    r:register(descriptor("needs-missing", "1.0.0", { requires = { "ghost" } }))
    t.error_matches(function() r:load("needs-product") end, "not satisfied by termlib 1.2.3")
    t.error_matches(function() r:load("needs-dep") end, "does not satisfy 'dep~1.4'")
    t.error_matches(function() r:load("needs-missing") end, "missing extension 'ghost'")
    r:register(descriptor("fine", "1.0.0", { requires = { "termlib^1.0", "dep>=1.0" } }))
    t.ok(r:load("fine"))
  end)

  t.it("detects dependency cycles", function()
    local r = registry()
    r:register(descriptor("a", "1.0.0", { requires = { "b" } }))
    r:register(descriptor("b", "1.0.0", { requires = { "c" } }))
    r:register(descriptor("c", "1.0.0", { requires = { "a" } }))
    t.error_matches(function() r:load("a") end, "dependency cycle")
  end)

  t.it("passes a context and the setup handle to teardown", function()
    local r = registry({ ctx = { app = "the-app" } })
    local seen, handle
    r:register(descriptor("life", "1.0.0", {
      setup = function(ctx)
        seen = ctx.app .. "/" .. ctx.name
        return { open = true }
      end,
      teardown = function(ctx, state)
        handle = (state and state.open) and ("closed:" .. ctx.name) or "no-handle"
      end,
    }))
    r:load("life")
    t.eq(seen, "the-app/life")
    t.ok(r:unload("life"))
    t.eq(handle, "closed:life")
    t.not_ok(r:is_loaded("life"))
  end)

  t.it("refuses to unload an extension that others depend on", function()
    local r = registry()
    r:register(descriptor("base", "1.0.0"))
    r:register(descriptor("top", "1.0.0", { requires = { "base" } }))
    r:load("top")
    t.error_matches(function() r:unload("base") end, "required by top")
    t.ok(r:unload("top"))
    t.ok(r:unload("base"))
  end)

  t.it("disposes in reverse load order and reports teardown errors", function()
    local r = registry()
    local order = {}
    r:register(descriptor("base", "1.0.0", { teardown = function() order[#order + 1] = "base" end }))
    r:register(descriptor("top", "1.0.0", {
      requires = { "base" },
      teardown = function() order[#order + 1] = "top" end,
    }))
    r:load("top")
    r:dispose()
    t.eq(table.concat(order, ","), "top,base")
    t.eq(#r:loaded_names(), 0)

    local bad = registry()
    bad:register(descriptor("boom", "1.0.0", { teardown = function() error("kaboom") end }))
    bad:load("boom")
    t.error_matches(function() bad:dispose() end, "teardown failed.*kaboom")
    t.eq(#bad:loaded_names(), 0)
  end)

  t.it("a failing setup is diagnosed and not retried blindly", function()
    local r = registry()
    r:register(descriptor("broken", "1.0.0", { setup = function() error("no disk") end }))
    t.error_matches(function() r:load("broken") end, "setup failed: .*no disk")
    t.error_matches(function() r:load("broken") end, "failed before")
  end)

  t.it("loads all extensions in registration order", function()
    local r = registry()
    local order = {}
    r:register(descriptor("one", "1.0.0", { setup = function() order[#order + 1] = 1 end }))
    r:register(descriptor("two", "1.0.0", { requires = { "one" }, setup = function() order[#order + 1] = 2 end }))
    r:register(descriptor("three", "1.0.0", { setup = function() order[#order + 1] = 3 end }))
    t.eq(r:load_all(), 3)
    t.eq(table.concat(order, ","), "1,2,3")
    t.eq(r:load_all(), 0)
  end)

  t.it("filters by kind", function()
    local r = registry()
    r:register(descriptor("w", "1.0.0", { kind = "widget" }))
    r:register(descriptor("th", "1.0.0", { kind = "theme" }))
    t.eq(#r:list("widget"), 1)
    t.eq(r:list("widget")[1].name, "w")
    t.eq(#r:list(), 2)
  end)

  t.it("keeps registries independent", function()
    local a, b = registry(), registry()
    a:register(descriptor("only-a", "1.0.0"))
    t.ok(a:get("only-a"))
    t.eq(b:get("only-a"), nil)
  end)
end)

t.describe("plugin / external modules", function()
  t.it("loads a descriptor from an installed module", function()
    -- The example extension lives outside src/ and is found on package.path,
    -- exactly like an installed rock.
    package.path = (t.root or ".") .. "/examples/extensions/termlib-plugin/?.lua;" .. package.path
    local r = registry({ ctx = { theme = {} } })
    r:register_module("acme_gauge")
    t.eq(r:get("acme.gauge").kind, "widget")
    r:register_module("acme_theme", { requires = { "acme.gauge>=1.0" } })
    r:load("acme.theme")
    t.ok(r:is_loaded("acme.gauge"), "dependency loaded")
    t.ok(r:is_loaded("acme.theme"))
    local gauge = r:get("acme.gauge")
    t.ok(type(gauge.value) == "function", "the widget constructor is provided")
    r:dispose()
  end)

  t.it("diagnoses a module that cannot be loaded", function()
    local r = registry()
    t.error_matches(function() r:register_module("does_not_exist_anywhere") end,
      "extension module 'does_not_exist_anywhere' failed to load")
  end)
end)
