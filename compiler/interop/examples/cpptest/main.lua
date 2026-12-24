local cpp = require("cpptest")

-- A C++ exception is converted into a Lua error inside the native function.
local ok, err = pcall(cpp.throw)
assert(not ok, "the exception must reach Lua as an error")
assert(tostring(err):match("converted: cpp failure"), tostring(err))

-- The state stays usable after that error.
assert(cpp.ping() == 7, "the state is usable after the converted exception")

-- A C++ object in userdata is destroyed exactly once by __gc.
local t = cpp.tracker()
assert(cpp.alive() == 1, "tracker alive")
t = nil
collectgarbage()
collectgarbage()
assert(cpp.alive() == 0, "tracker destroyed by __gc")

-- A Lua callback called from C++: the result crosses the boundary and an
-- error inside the callback is reported as a status, keeping the state usable.
local called, value = cpp.safe_apply(function(n) return n * 2 end)
assert(called == true and value == 42, "callback result")
local ok2, err2 = cpp.safe_apply(function() error("callback boom") end)
assert(ok2 == false and tostring(err2):match("callback boom"), tostring(err2))
assert(cpp.ping() == 7, "the state is usable after a callback error")

print("cpp ok")
