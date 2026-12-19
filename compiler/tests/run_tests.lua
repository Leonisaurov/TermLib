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
for _, f in ipairs(files) do dofile(f) end

local ok = H.run_all(arg and arg[1] or nil)
os.exit(ok and 0 or 1)
