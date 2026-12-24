-- Dynamic corpus: require of a file module at run time, and package.loaded.
local dir = "."
local path = dir .. "/qa_dmod.lua"
local f = assert(io.open(path, "w"))
f:write("return { value = 42 }\n")
f:close()
package.path = dir .. "/?.lua;" .. package.path
local m = require("qa_dmod")
print("module", m.value, package.loaded["qa_dmod"] == m)
local m2 = require("qa_dmod")
print("cached", m2 == m)
os.remove(path)
