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

print("cpp ok")
