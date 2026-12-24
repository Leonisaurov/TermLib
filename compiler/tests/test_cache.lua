-- The object cache across CLI-equivalent compiles: os.execute is stubbed,
-- so nothing is compiled; the test only checks which cc commands the build
-- would run.  A second compile of the same program must only relink.
local H = require("harness")
local driver = require("luanc.driver")
local backend = require("luanc.backend.c")

H.test("cache: a second compile reuses the runtime objects", function()
  local real_execute, real_getenv = os.execute, os.getenv
  local base = (real_getenv("TMPDIR") or "/tmp"):gsub("/$", "")
  local dir = string.format("%s/luanc-cache-unit-%d", base, os.time())
  real_execute("rm -rf '" .. dir .. "'")
  local calls = 0
  os.getenv = function (k)
    if k == "LUANC_CACHE" then return dir .. "/cache" end
    return real_getenv(k)
  end
  os.execute = function (cmd)
    if cmd:match("^mkdir") then return real_execute(cmd) end
    if cmd:match("^rm ") then return true end
    local out = cmd:match("%-o%s+'([^']+)'")
    if out then
      calls = calls + 1
      local f = assert(io.open(out, "wb"))
      f:write("\127ELF fake object")
      f:close()
      return true
    end
    return true
  end
  local source = "local t = {}\nfor i = 1, 3 do t[i] = i * i end\nreturn #t\n"
  local function compile(out)
    return driver.compile_project(source, "@prog.lua", {
      emit = "exe", output = out, optimize = 1, cache_objects = true,
      backend = function (lowered, o) return backend.compile(lowered, o) end,
    })
  end
  local ok, err = pcall(function ()
    compile(dir .. "/a")
    local first = calls
    calls = 0
    compile(dir .. "/b")
    H.ok(first > 1, "the cold compile builds the runtime (" .. first .. " cc calls)")
    H.eq(calls, 1)  -- only the link
  end)
  os.execute, os.getenv = real_execute, real_getenv
  real_execute("rm -rf '" .. dir .. "'")
  if not ok then error(err, 0) end
end)
