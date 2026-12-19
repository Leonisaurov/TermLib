-- Differential test runner.
--
-- For every compiler/tests/differential/*.lua program:
--   1. run it with the reference interpreter (LUA env var or lua5.4),
--   2. compile it with LuaNC and run the native executable,
--   3. compare stdout byte by byte and the exit code.
-- stderr is shown on failure but not compared (diagnostic wording is not a
-- compatibility contract).
--
-- usage: lua5.4 compiler/tests/run_differential.lua [pattern] [--keep]

local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
package.path = here .. "/?.lua;" .. here .. "/../src/?.lua;" .. here .. "/../src/?/init.lua;" .. package.path

local driver = require("luanc.driver")
local backend = require("luanc.backend.c")

local pattern = arg and arg[1]
if pattern == "--keep" then pattern = nil end
local keep = false
for _, a in ipairs(arg or {}) do if a == "--keep" then keep = true end end

local ref = os.getenv("LUA") or "lua5.4"
-- Prefix used to run the produced executable (cross-compilation in CI:
-- LUANC_RUNNER="qemu-aarch64 -L /usr/aarch64-linux-gnu").
local runner = os.getenv("LUANC_RUNNER") or ""
if runner ~= "" then runner = runner .. " " end

local function shquote(s)
  return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

local function run(cmd)
  local ok, why, code = os.execute(cmd)
  if ok == true or ok == 0 then return true, 0 end
  return false, code or why
end

local function readfile(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local d = f:read("*a")
  f:close()
  return d
end

local function writefile(path, data)
  local f = assert(io.open(path, "wb"))
  f:write(data)
  f:close()
end

local base = os.getenv("TMPDIR") or "/tmp"
local workdir = string.format("%s/luanc-diff-%d-%d", base:gsub("/$", ""), os.time(), math.random(1, 1000000))
assert(run("mkdir -p " .. shquote(workdir)))

local p = io.popen('ls "' .. here .. '"/differential/*.lua 2>/dev/null')
local files = {}
if p then
  for line in p:lines() do files[#files + 1] = line end
  p:close()
end
table.sort(files)

local passed, failed, skipped = 0, 0, 0
for _, file in ipairs(files) do
  local name = file:match("([^/\\]+)%.lua$")
  if not pattern or name:find(pattern, 1, true) then
    local dir = workdir .. "/" .. name
    run("mkdir -p " .. shquote(dir))
    local exe = dir .. "/" .. name
    local refout, refcode, actout, actcode = dir .. "/ref.out", dir .. "/ref.code", dir .. "/act.out", dir .. "/act.code"
    local referr, acterr = dir .. "/ref.err", dir .. "/act.err"
    run(string.format("%s %s > %s 2> %s; echo $? > %s",
      ref, shquote(file), shquote(refout), shquote(referr), shquote(refcode)))
    local ok, err = pcall(function()
      local source = assert(readfile(file))
      local result = driver.compile_string(source, "@" .. file, {
        emit = "exe", output = exe, optimize = 1, backend = function(lowered, o)
          return backend.compile(lowered, o)
        end,
      })
      assert(result.stage == "exe", "backend did not produce an executable")
    end)
    if not ok then
      failed = failed + 1
      io.write(string.format("FAIL %-24s compile: %s\n", name, tostring(err):gsub("\n.*$", "")))
    else
      run(string.format("%s%s > %s 2> %s; echo $? > %s",
        runner, shquote(exe), shquote(actout), shquote(acterr), shquote(actcode)))
      local ro, ao = readfile(refout) or "", readfile(actout) or ""
      local rc = (readfile(refcode) or ""):gsub("%s+$", "")
      local ac = (readfile(actcode) or ""):gsub("%s+$", "")
      if ro ~= ao or rc ~= ac then
        failed = failed + 1
        io.write(string.format("FAIL %-24s exit %s/%s\n", name, rc, ac))
        local rl, al = {}, {}
        for line in ro:gmatch("[^\n]*\n?") do rl[#rl + 1] = line end
        for line in ao:gmatch("[^\n]*\n?") do al[#al + 1] = line end
        for i = 1, math.max(#rl, #al) do
          if rl[i] ~= al[i] then
            io.write(string.format("  line %d:\n    ref: %q\n    got: %q\n", i,
              tostring(rl[i]), tostring(al[i])))
            break
          end
        end
        io.write("  stderr: " .. (readfile(acterr) or ""):gsub("\n$", "") .. "\n")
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
