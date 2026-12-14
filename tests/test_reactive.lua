-- Tests for the reactive API.
local t = require("harness")
local reactive = require("termlib.reactive")
local tui = require("termlib")

t.describe("reactive signals", function()
  t.it("reads and writes values", function()
    local sig = reactive.signal(1)
    t.eq(sig.get(), 1)
    sig.set(2)
    t.eq(sig.get(), 2)
    sig.update(function(v) return v + 1 end)
    t.eq(sig.get(), 3)
  end)

  t.it("notifies subscribers", function()
    local sig = reactive.signal("a")
    local seen = {}
    sig.subscribe(function(v) seen[#seen + 1] = v end)
    sig.set("b")
    sig.set("c")
    t.eq(table.concat(seen, ","), "b,c")
  end)

  t.it("does not notify when the value is unchanged", function()
    local sig = reactive.signal(1)
    local count = 0
    sig.subscribe(function() count = count + 1 end)
    sig.set(1)
    t.eq(count, 0)
  end)
end)

t.describe("reactive computed", function()
  t.it("derives and caches values", function()
    local a = reactive.signal(2)
    local calls = 0
    local double = reactive.computed(function()
      calls = calls + 1
      return a.get() * 2
    end)
    t.eq(double.get(), 4)
    t.eq(double.get(), 4)
    t.eq(calls, 1)
    a.set(3)
    t.eq(double.get(), 6)
    t.eq(calls, 2)
  end)

  t.it("chains computed values", function()
    local n = reactive.signal(1)
    local double = reactive.computed(function() return n.get() * 2 end)
    local quadruple = reactive.computed(function() return double.get() * 2 end)
    t.eq(quadruple.get(), 4)
    n.set(5)
    t.eq(quadruple.get(), 20)
  end)

  t.it("detects computed cycles", function()
    local comp
    comp = reactive.computed(function() return comp.get() end)
    t.error_matches(function() comp.get() end, "cycle")
  end)
end)

t.describe("reactive effects", function()
  t.it("runs immediately and on changes", function()
    local sig = reactive.signal(0)
    local seen = {}
    reactive.effect(function() seen[#seen + 1] = sig.get() end)
    sig.set(1)
    sig.set(2)
    t.eq(table.concat(seen, ","), "0,1,2")
  end)

  t.it("stops after dispose", function()
    local sig = reactive.signal(0)
    local count = 0
    local dispose = reactive.effect(function() sig.get(); count = count + 1 end)
    sig.set(1)
    dispose()
    sig.set(2)
    t.eq(count, 2)
  end)

  t.it("batches notifications", function()
    local a = reactive.signal(0)
    local b = reactive.signal(0)
    local runs = 0
    reactive.effect(function()
      a.get()
      b.get()
      runs = runs + 1
    end)
    reactive.batch(function()
      a.set(1)
      b.set(1)
    end)
    t.eq(runs, 2) -- initial + one batched run
  end)

  t.it("watches a signal", function()
    local sig = reactive.signal("x")
    local got
    reactive.watch(sig, function(v) got = v end)
    sig.set("y")
    t.eq(got, "y")
  end)
end)

t.describe("reactive store", function()
  t.it("gets, sets and exposes signals", function()
    local store = reactive.store{ count = 1, name = "a" }
    t.eq(store.get("count"), 1)
    store.set("count", 5)
    t.eq(store.peek("count"), 5)
    t.eq(table.concat(store.keys(), ","), "count,name")
    local seen
    reactive.effect(function() seen = store.signal("count").get() end)
    store.set("count", 9)
    t.eq(seen, 9)
  end)
end)

t.describe("widget reactivity", function()
  t.it("binds a signal to a widget and invalidates it", function()
    local app = tui.app{ terminal = tui.terminal.new{
      backend = "headless", script = {}, width = 30, height = 5,
    } }
    local label = tui.label("initial")
    app:set_root(label)
    local sig = reactive.signal("hello")
    label:bind(sig, function(value, widget) widget.text = value end)
    t.eq(label.text, "hello")
    sig.set("world")
    t.eq(label.text, "world")
  end)

  t.it("disposes effects when detached", function()
    local app = tui.app{ terminal = tui.terminal.new{
      backend = "headless", script = {}, width = 30, height = 5,
    } }
    local label = tui.label("x")
    app:set_root(label)
    local sig = reactive.signal(0)
    local runs = 0
    label:bind(sig, function() runs = runs + 1 end)
    t.eq(runs, 1)
    app.root:detach()
    sig.set(1)
    t.eq(runs, 1)
  end)
end)

t.describe("widget lifecycle ownership", function()
  local function headless_app()
    return tui.app{ terminal = tui.terminal.new{
      backend = "headless", script = {}, width = 30, height = 5,
    } }
  end

  t.it("releases owned resources in reverse order on detach", function()
    local app = headless_app()
    local box = tui.box{}
    app:set_root(box)
    local released = {}
    box:own(function() released[#released + 1] = "first" end)
    box:own({ dispose = function() released[#released + 1] = "second" end })
    box:own(function() released[#released + 1] = "third" end)
    box:detach()
    t.eq(table.concat(released, ","), "third,second,first")
  end)

  t.it("is idempotent: a second detach releases nothing again", function()
    local app = headless_app()
    local box = tui.box{}
    app:set_root(box)
    local count = 0
    box:own(function() count = count + 1 end)
    box:detach()
    box:detach()
    t.eq(count, 1)
  end)

  t.it("releases the remaining resources when one fails", function()
    local app = headless_app()
    local box = tui.box{}
    app:set_root(box)
    local released = {}
    box:own(function() released[#released + 1] = "kept" end)
    box:own(function() error("cannot close") end)
    box:own(function() released[#released + 1] = "last" end)
    t.error_matches(function() box:detach() end, "cannot close")
    t.eq(table.concat(released, ","), "last,kept")
  end)

  t.it("destroy removes the widget from its parent and releases it", function()
    local app = headless_app()
    local box = tui.box{}
    app:set_root(box)
    local child = box:add(tui.label("child"))
    local released = false
    child:own(function() released = true end)
    child:destroy()
    t.eq(#box.children, 0)
    t.ok(released)
    t.eq(child.parent, nil)
    t.eq(child.app, nil)
  end)

  t.it("clear(true) releases children, clear() keeps them alive", function()
    local app = headless_app()
    local box = tui.box{}
    app:set_root(box)
    local kept = box:add(tui.label("kept"))
    local kept_released = false
    kept:own(function() kept_released = true end)
    box:clear()
    t.not_ok(kept_released, "clear() keeps the child alive")
    t.eq(#box.children, 0)
    box:add(kept)
    local dropped = box:add(tui.label("dropped"))
    local dropped_released = false
    dropped:own(function() dropped_released = true end)
    box:clear(true)
    t.ok(dropped_released)
    t.ok(kept_released, "clear(true) releases every child")
  end)

  t.it("a timer owned by a widget is cancelled on detach", function()
    local app = headless_app()
    local box = tui.box{}
    app:set_root(box)
    local ticks = 0
    local id = app:every(10, function() ticks = ticks + 1 end)
    box:own(function() app:cancel(id) end)
    box:detach()
    t.not_ok(app.timers:is_active(id) or false, "timer cancelled")
  end)
end)
