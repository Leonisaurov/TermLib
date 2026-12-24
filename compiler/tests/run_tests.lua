-- Test runner: lua5.4 compiler/tests/run_tests.lua [pattern]
-- Discovers every tests/test_*.lua next to this file and runs them.
local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
package.path = here .. "/?.lua;" .. here .. "/../src/?.lua;" .. here .. "/../src/?/init.lua;" .. package.path

local H = require("harness")

local p = io.popen('ls "' .. here .. '"/test_*.lua 2>/dev/null')
local files = {}
if p then
  for line in p:lines() do files[#files + 1] = line end
  p:close()
end
table.sort(files)
local total = 0
for _, f in ipairs(files) do
  local before = H.count()
  dofile(f)
  if H.count() == before then error("test file registered no tests: " .. f, 0) end
  total = total + H.count() - before
end
if total == 0 then
  io.stderr:write("no test files found next to " .. here .. "\n")
  os.exit(1)
end

local ok = H.run_all(arg and arg[1] or nil)
os.exit(ok and 0 or 1)
