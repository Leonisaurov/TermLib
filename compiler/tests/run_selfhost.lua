-- Stage-1 self-compilation tests (NC8, G2.5).
--
-- For every compiler/tests/selfhost/<name>.lua driver and every input in
-- compiler/tests/selfhost/inputs/:
--   1. run the driver on the input with the reference interpreter,
--   2. compile the driver - and the real compiler modules it requires -
--      into a native executable,
--   3. run the native driver on the same input,
--   4. compare stdout, stderr emptiness and exit code.
--
-- The driver is ours, but the compiled code is the authentic LuaNC lexer,
-- parser, resolver, lowering and verifier: no module is reimplemented in C
-- to fake self-compilation.
--
-- usage: lua5.4 compiler/tests/run_selfhost.lua [pattern]

local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
package.path = here .. "/?.lua;" .. here .. "/../src/?.lua;" .. here .. "/../src/?/init.lua;" .. package.path

local driver = require("luanc.driver")
local backend = require("luanc.backend.c")
local T = require("support")

local pattern = arg and arg[1]
local srcdir = here .. "/../src"

local function read_module(name)
  local rel = name:gsub("%.", "/")
  for _, cand in ipairs({ srcdir .. "/" .. rel .. ".lua", srcdir .. "/" .. rel .. "/init.lua" }) do
    local src = T.readfile(cand)
    if src then return src, "@" .. cand end
  end
  return nil
end

local function list(dir, glob)
  local out = {}
  local p = io.popen('ls "' .. dir .. '"/' .. glob .. ' 2>/dev/null')
  if p then
    for line in p:lines() do out[#out + 1] = line end
    p:close()
  end
  table.sort(out)
  return out
end

local ref = os.getenv("LUA") or "lua5.4"
local tmo = T.timeout_prefix(T.timeout_seconds())
local base = os.getenv("TMPDIR") or "/tmp"
local workdir = string.format("%s/luanc-selfhost-%d-%d", base:gsub("/$", ""), os.time(), math.random(1, 1000000))
assert(T.run("mkdir -p " .. T.shquote(workdir)), "cannot create " .. workdir)

-- The interpreted driver finds luanc.* through LUA_PATH, exactly like a
-- normal user of the library.
local lua_path = srcdir .. "/?.lua;" .. srcdir .. "/?/init.lua;;"

local drivers = list(here .. "/selfhost", "*.lua")
local inputs = list(here .. "/selfhost/inputs", "*.lua")
if #inputs == 0 then inputs = { here .. "/differential/03_control.lua" } end

local passed, failed = 0, 0
local function fail(name, msg)
  failed = failed + 1
  io.write(string.format("FAIL %-32s %s\n", name, msg))
end

for _, driverfile in ipairs(drivers) do
  local dname = driverfile:match("([^/\\]+)%.lua$")
  if not pattern or dname:find(pattern, 1, true) then
    local exe = workdir .. "/" .. dname
    local ok, err = pcall(function()
      local source = assert(T.readfile(driverfile))
      local result = driver.compile_project(source, "@" .. driverfile, {
        emit = "exe", output = exe, optimize = 1, read_module = read_module,
        backend = function(lowered, o) return backend.compile(lowered, o) end,
      })
      assert(result.stage == "exe", "backend did not produce an executable")
    end)
    if not ok then
      fail(dname, "compile: " .. tostring(err):gsub("\n.*$", ""))
    else
      for _, input in ipairs(inputs) do
        local iname = input:match("([^/\\]+)%.lua$")
        local label = dname .. "/" .. iname
        local dir = workdir .. "/" .. dname .. "_" .. iname
        T.run("mkdir -p " .. T.shquote(dir))
        local rc, ro, rerr = T.capture(
          string.format("LUANC_RUNTIME_DIR=%s LUA_PATH=%s %s%s %s < %s",
            T.shquote(srcdir .. "/luanc/backend/c/runtime"), T.shquote(lua_path), tmo, ref, T.shquote(driverfile), T.shquote(input)),
          dir .. "/ref.out", dir .. "/ref.err", dir .. "/ref.code")
        if T.killed(rc) then
          fail(label, "reference terminated: exit " .. T.exit_label(rc))
        elseif ro == nil then
          fail(label, "reference produced no output")
        else
          local ac, ao, aerr = T.capture(
            string.format("LUANC_RUNTIME_DIR=%s %s%s < %s",
              T.shquote(srcdir .. "/luanc/backend/c/runtime"), tmo, T.shquote(exe), T.shquote(input)),
            dir .. "/act.out", dir .. "/act.err", dir .. "/act.code")
          local san = T.sanitizer_report(aerr)
          if T.killed(ac) then
            fail(label, "native terminated: exit " .. T.exit_label(ac))
          elseif san then
            fail(label, "sanitizer report: " .. san)
          elseif ro ~= (ao or "") or rc ~= ac then
            fail(label, string.format("exit %s/%s", T.exit_label(rc), T.exit_label(ac)))
            local rl, al = {}, {}
            for line in ro:gmatch("[^\n]*\n?") do rl[#rl + 1] = line end
            for line in (ao or ""):gmatch("[^\n]*\n?") do al[#al + 1] = line end
            for i = 1, math.max(#rl, #al) do
              if rl[i] ~= al[i] then
                io.write(string.format("  line %d:\n    ref: %q\n    got: %q\n", i,
                  tostring(rl[i]), tostring(al[i])))
                break
              end
            end
            io.write("  stderr: " .. (aerr or ""):gsub("\n", " | ") .. "\n")
          elseif (rerr or "") == "" and (aerr or "") ~= "" then
            fail(label, "unexpected stderr: " .. (aerr or ""):gsub("\n", " | "))
          else
            passed = passed + 1
            io.write(string.format("ok   %s\n", label))
          end
        end
      end
    end
  end
end

T.run("rm -rf " .. T.shquote(workdir))
io.write(string.format("\n%d passed, %d failed\n", passed, failed))
if passed + failed == 0 then
  io.write("no self-host test ran: empty corpus or pattern matched nothing\n")
  os.exit(1)
end
os.exit(failed == 0 and 0 or 1)
