-- Stage-1 self-compilation check: the real frontend + IR verifier as a
-- native program.  Reads Lua source from stdin, lowers it and verifies
-- every function, printing a summary.
local parser = require("luanc.frontend.parser")
local resolver = require("luanc.semantic.resolve")
local lower = require("luanc.ir.lower")
local verify = require("luanc.ir.verify")
local src = io.read("*a")
local chunk = parser.parse(src, "input.lua")
local resolved = resolver.resolve(chunk, "input.lua")
local lowered = lower.lower(resolved, { source = "input.lua" })
local errors, warnings = verify.verify_all(lowered)
print("functions", #lowered.functions)
print("errors", #errors)
print("warnings", #warnings)
for _, e in ipairs(errors) do print("E", e) end
for _, w in ipairs(warnings) do print("W", w) end
