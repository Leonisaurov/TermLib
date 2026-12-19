-- Project differential runner (NC4).
--
-- For every compiler/tests/projects/*/main.lua:
--   1. run `main.lua` from the project directory with the reference interpreter,
--   2. compile it with LuaNC using the project directory as module root,
--   3. run the executable from the same directory,
--   4. compare stdout and exit code.
--
-- usage: lua5.4 compiler/tests/run_project_tests.lua [pattern] [--keep]

local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
package.path = here .. "/?.lua;" .. here .. "/../src/?.lua;" .. here .. "/../src/?/init.lua;" .. package.path

local driver = require("luanc.driver")
local backend = require("luanc.backend.c")

local pattern = arg and arg[1]
if pattern == "--keep" then pattern = nil end
local keep = false
for _, a in ipairs(arg or {}) do if a == "--keep" then keep = true end end
local ref = os.getenv("LUA") or "lua5.4"

local function shquote(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end
local function run(cmd)
  local ok, why, code = os.execute(cmd)
  return (ok == true or ok == 0), code or why
end
local function readfile(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local d = f:read("*a"); f:close(); return d
end

local base = os.getenv("TMPDIR") or "/tmp"
local workdir = string.format("%s/luanc-proj-%d-%d", base:gsub("/$", ""), os.time(), math.random(1, 1000000))
assert(run("mkdir -p " .. shquote(workdir)))

local p = io.popen('ls -d "' .. here .. '"/projects/*/ 2>/dev/null')
local dirs = {}
if p then
  for line in p:lines() do dirs[#dirs + 1] = line:gsub("/$", "") end
  p:close()
end
table.sort(dirs)

local passed, failed = 0, 0
for _, dir in ipairs(dirs) do
  local name = dir:match("([^/\\]+)$")
  local main = dir .. "/main.lua"
  if (not pattern or name:find(pattern, 1, true)) and readfile(main) then
    local outdir = workdir .. "/" .. name
    run("mkdir -p " .. shquote(outdir))
    local refout, refcode = outdir .. "/ref.out", outdir .. "/ref.code"
    local actout, actcode = outdir .. "/act.out", outdir .. "/act.code"
    local exe = outdir .. "/" .. name
    run(string.format("cd %s && %s main.lua > %s 2> %s; echo $? > %s",
      shquote(dir), ref, shquote(refout), shquote(outdir .. "/ref.err"), shquote(refcode)))
    local ok, err = pcall(function()
      local source = assert(readfile(main))
      local result = driver.compile_project(source, "@" .. main, {
        emit = "exe", output = exe, optimize = 1, read_module = function(modname)
          local rel = modname:gsub("%.", "/")
          for _, cand in ipairs({ dir .. "/" .. rel .. ".lua", dir .. "/" .. rel .. "/init.lua" }) do
            local src = readfile(cand)
            if src then return src, "@" .. cand end
          end
          return nil
        end,
        backend = function(lowered, o) return backend.compile(lowered, o) end,
      })
      assert(result.stage == "exe", "backend did not produce an executable")
    end)
    if not ok then
      failed = failed + 1
      io.write(string.format("FAIL %-16s compile: %s\n", name, tostring(err):gsub("\n.*$", "")))
    else
      run(string.format("cd %s && %s > %s 2> %s; echo $? > %s",
        shquote(dir), shquote(exe), shquote(actout), shquote(outdir .. "/act.err"), shquote(actcode)))
      local ro, ao = readfile(refout) or "", readfile(actout) or ""
      local rc = (readfile(refcode) or ""):gsub("%s+$", "")
      local ac = (readfile(actcode) or ""):gsub("%s+$", "")
      if ro ~= ao or rc ~= ac then
        failed = failed + 1
        io.write(string.format("FAIL %-16s exit %s/%s\n  ref: %q\n  got: %q\n", name, rc, ac, ro, ao))
      else
        passed = passed + 1
        io.write(string.format("ok   %s\n", name))
      end
    end
  end
end

if not keep then run("rm -rf " .. shquote(workdir)) end
io.write(string.format("\n%d passed, %d failed\n", passed, failed))
os.exit(failed == 0 and 0 or 1)
