-- Minimal LuaNC AOT program run inside the Android NativeActivity prototype.
local helper = require("helper")
local total = helper.sum(10)
print("luanc-android-aot-ok")
print("sum=" .. tostring(total))
return total
