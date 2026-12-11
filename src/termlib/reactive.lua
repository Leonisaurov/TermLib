-- TermLib: small reactive core (signals, computed values, effects, batching).
-- This coexists with the imperative widget API: widgets stay plain tables and
-- opt into reactivity through Widget:effect / Widget:bind.

local M = {}

local current_observer = nil
local batch_depth = 0
local pending = {}

local Observer = {}
Observer.__index = Observer
M.Observer = Observer

function Observer.new(fn)
  return setmetatable({ fn = fn, sources = {}, active = true }, Observer)
end

function Observer:add_source(source)
  self.sources[source] = true
end

function Observer:run()
  if not self.active then return end
  for source in pairs(self.sources) do source._unsub(self) end
  self.sources = {}
  local prev = current_observer
  current_observer = self
  local ok, err = pcall(self.fn)
  current_observer = prev
  if not ok then error(err, 0) end
  for source in pairs(self.sources) do source._sub(self) end
end

function Observer:invalidate()
  if not self.active then return end
  if batch_depth > 0 then
    pending[self] = true
  else
    self:run()
  end
end

function Observer:dispose()
  for source in pairs(self.sources) do source._unsub(self) end
  self.sources = {}
  self.active = false
end

--- Create a reactive value: sig.get() tracks dependencies inside effects and
-- computed values; sig.set(v) notifies them.
function M.signal(initial)
  local value = initial
  local observers = {}
  local subscribers = {}
  local sig = {}

  function sig.get()
    if current_observer then current_observer:add_source(sig) end
    return value
  end

  function sig.peek()
    return value
  end

  function sig.set(new_value)
    if new_value == value then return end
    value = new_value
    for fn in pairs(subscribers) do fn(value) end
    local notify = {}
    for obs in pairs(observers) do notify[#notify + 1] = obs end
    for _, obs in ipairs(notify) do obs:invalidate() end
  end

  function sig.update(fn)
    sig.set(fn(value))
  end

  function sig.subscribe(fn)
    subscribers[fn] = true
    return function() subscribers[fn] = nil end
  end

  function sig._sub(obs) observers[obs] = true end
  function sig._unsub(obs) observers[obs] = nil end

  return sig
end

--- Lazily evaluated derived value with dependency tracking and caching.
function M.computed(fn)
  local comp = {}
  local observers = {}
  local deps = {}
  local value, dirty, running = nil, true, false

  local tracker = {
    add_source = function(_, source) deps[source] = true end,
  }

  local function recompute()
    if not dirty then return value end
    if running then error("termlib.reactive: computed cycle detected", 0) end
    running = true
    for source in pairs(deps) do source._unsub(comp) end
    deps = {}
    local prev = current_observer
    current_observer = tracker
    local ok, result = pcall(fn)
    current_observer = prev
    running = false
    if not ok then error(result, 0) end
    value = result
    dirty = false
    for source in pairs(deps) do source._sub(comp) end
    return value
  end

  function comp.get()
    if current_observer then current_observer:add_source(comp) end
    return recompute()
  end

  function comp.peek()
    return recompute()
  end

  function comp._sub(obs) observers[obs] = true end
  function comp._unsub(obs) observers[obs] = nil end

  function comp:invalidate()
    dirty = true
    local notify = {}
    for obs in pairs(observers) do notify[#notify + 1] = obs end
    for _, obs in ipairs(notify) do obs:invalidate() end
  end

  return comp
end

M.derived = M.computed

--- Run fn now and again whenever any signal it read changes.
-- Returns a dispose function.
function M.effect(fn)
  local observer = Observer.new(fn)
  observer:run()
  return function() observer:dispose() end
end

--- Group updates: effects run once when the outermost batch ends.
function M.batch(fn)
  batch_depth = batch_depth + 1
  local ok, err = pcall(fn)
  batch_depth = batch_depth - 1
  if batch_depth == 0 then
    local queue = pending
    pending = {}
    local list = {}
    for obs in pairs(queue) do list[#list + 1] = obs end
    for _, obs in ipairs(list) do obs:run() end
  end
  if not ok then error(err, 0) end
end

--- Convenience: call fn with the current value whenever source changes.
function M.watch(source, fn)
  return M.effect(function() fn(source.get()) end)
end

--- Observable key/value store (explicit get/set API, portable to Lua 5.1).
function M.store(initial)
  local signals = {}
  for k, v in pairs(initial or {}) do signals[k] = M.signal(v) end
  local store = {}

  function store.get(key)
    local sig = signals[key]
    return sig and sig.get() or nil
  end

  function store.peek(key)
    local sig = signals[key]
    return sig and sig.peek() or nil
  end

  function store.set(key, value)
    if signals[key] then
      signals[key].set(value)
    else
      signals[key] = M.signal(value)
    end
  end

  function store.signal(key)
    if not signals[key] then signals[key] = M.signal(nil) end
    return signals[key]
  end

  function store.keys()
    local keys = {}
    for k in pairs(signals) do keys[#keys + 1] = k end
    table.sort(keys)
    return keys
  end

  return store
end

return M
