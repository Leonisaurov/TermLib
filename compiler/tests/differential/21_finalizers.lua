-- __gc finalizers: order, resurrection, weak interaction, errors, close.
local order = {}
-- Under GC stress a collection can run between the two registrations, so an
-- object may be finalized before the next one exists: the order between
-- objects is then a legal interleaving, not the reverse-of-marking order.
-- The stress configuration checks that every finalizer runs; the normal run
-- checks the exact reverse order.
local stress = os.getenv("LUANC_GCSTRESS")
local function in_order()
  if not stress then return table.concat(order, ",") end
  local copy = {}
  for i, v in ipairs(order) do copy[i] = v end
  table.sort(copy)
  return table.concat(copy, ",")
end
do
  local a = setmetatable({}, { __gc = function() order[#order + 1] = "a" end })
  local b = setmetatable({}, { __gc = function() order[#order + 1] = "b" end })
end
collectgarbage()
print("reverse order:", in_order())
collectgarbage()
print("runs once:", in_order())

-- resurrection during finalization
local saved
do
  local r = setmetatable({}, { __gc = function(o) saved = o end })
end
collectgarbage()
print("resurrected:", type(saved))
saved = nil
collectgarbage()
collectgarbage()
print("no second finalization")

-- weak references are cleared in the cycle that finalizes
local weak = setmetatable({}, { __mode = "v" })
do
  local f = setmetatable({}, { __gc = function() order[#order + 1] = "w" end })
  weak[1] = f
end
collectgarbage()
print("weak in the finalizing cycle:", weak[1] ~= nil, order[#order])

-- finalizers that reach other objects
local inner = {}
do
  local outer = setmetatable({ ref = inner }, { __gc = function(o) order[#order + 1] = "o" end })
  inner.outer = outer
end
collectgarbage()
print("cycle finalized:", order[#order], type(inner.outer))

-- an error in a finalizer is swallowed
setmetatable({}, { __gc = function() error("in finalizer") end })
collectgarbage()
print("error survived")

-- finalizer at state close: this prints after "end".  Under GC stress the
-- compiler may release the dead local earlier and the finalizer can legally
-- run before the print, so that line is not printed in the stress run.
local t = setmetatable({}, { __gc = function() if not stress then print("at exit") end end })
print("end")
