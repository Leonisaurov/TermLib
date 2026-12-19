-- __gc finalizers: order, resurrection, weak interaction, errors, close.
local order = {}
do
  local a = setmetatable({}, { __gc = function() order[#order + 1] = "a" end })
  local b = setmetatable({}, { __gc = function() order[#order + 1] = "b" end })
end
collectgarbage()
print("reverse order:", table.concat(order, ","))
collectgarbage()
print("runs once:", table.concat(order, ","))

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

-- finalizer at state close: this prints after "end"
local t = setmetatable({}, { __gc = function() print("at exit") end })
print("end")
