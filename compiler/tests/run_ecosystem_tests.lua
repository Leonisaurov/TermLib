-- Ecosystem compilation tests (G3.7).
--
-- Every driver in compiler/tests/ecosystem/drivers/ requires genuine,
-- unmodified TermLib modules (see PROVENANCE.md).  Each driver is:
--   1. run by the reference interpreter with LUA_PATH pointing at the
--      ecosystem snapshot,
--   2. compiled together with the real modules it requires,
--   3. run natively,
-- and stdout plus exit code must match byte for byte.
--
-- usage: lua5.4 compiler/tests/run_ecosystem_tests.lua [pattern]
local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
package.path = here .. "/?.lua;" .. here .. "/../src/?.lua;" .. here .. "/../src/?/init.lua;" .. package.path

local driver = require("luanc.driver")
local backend = require("luanc.backend.c")
local T = require("support")

local pattern = arg and arg[1]
local root = here .. "/ecosystem"
local ref = os.getenv("LUA") or "lua5.4"
local tmo = T.timeout_prefix(T.timeout_seconds())
local base = os.getenv("TMPDIR") or "/tmp"
local workdir = string.format("%s/luanc-eco-%d-%d", base:gsub("/$", ""), os.time(), math.random(1, 1000000))
assert(T.run("mkdir -p " .. T.shquote(workdir)), "cannot create " .. workdir)

local function read_module(name)
  local rel = name:gsub("%.", "/")
  local src = T.readfile(root .. "/" .. rel .. ".lua")
  if src then return src, "@" .. root .. "/" .. rel .. ".lua" end
  return nil
end

local p = io.popen('ls "' .. root .. '"/drivers/*.lua 2>/dev/null')
local files = {}
if p then
  for line in p:lines() do files[#files + 1] = line end
  p:close()
end
table.sort(files)

local passed, failed = 0, 0
local function fail(name, msg) failed = failed + 1; io.write(string.format("FAIL %-24s %s\n", name, msg)) end

for _, file in ipairs(files) do
  local name = file:match("([^/\\]+)%.lua$")
  if not pattern or name:find(pattern, 1, true) then
    local dir = workdir .. "/" .. name
    T.run("mkdir -p " .. T.shquote(dir))
    local exe = dir .. "/" .. name
    local rc, ro, rerr = T.capture(
      string.format("LUA_PATH=%s %s%s %s", T.shquote(root .. "/?.lua;;"), tmo, ref, T.shquote(file)),
      dir .. "/ref.out", dir .. "/ref.err", dir .. "/ref.code")
    if T.killed(rc) then
      fail(name, "reference terminated: exit " .. T.exit_label(rc))
    elseif ro == nil then
      fail(name, "reference produced no output")
    else
      local ok, err = pcall(function()
        local source = assert(T.readfile(file))
        local result = driver.compile_project(source, "@" .. file, {
          emit = "exe", output = exe, optimize = 1, read_module = read_module,
          backend = function(lowered, o) return backend.compile(lowered, o) end,
        })
        assert(result.stage == "exe", "backend did not produce an executable")
      end)
      if not ok then
        fail(name, "compile: " .. tostring(err):gsub("\n.*$", ""))
      else
        local ac, ao, aerr = T.capture(tmo .. T.shquote(exe),
          dir .. "/act.out", dir .. "/act.err", dir .. "/act.code")
        local san = T.sanitizer_report(aerr)
        if T.killed(ac) then
          fail(name, "native terminated: exit " .. T.exit_label(ac) .. " (reference exit " .. T.exit_label(rc) .. ")")
          if aerr and aerr ~= "" then io.write("  stderr: " .. aerr:gsub("\n$", "") .. "\n") end
        elseif san then
          fail(name, "sanitizer report: " .. san)
        elseif ro ~= (ao or "") or rc ~= ac then
          fail(name, string.format("exit %s/%s", T.exit_label(rc), T.exit_label(ac)))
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
          io.write("  stderr: " .. (aerr or ""):gsub("\n$", "") .. "\n")
        else
          passed = passed + 1
          io.write(string.format("ok   %s\n", name))
        end
      end
    end
  end
end

T.run("rm -rf " .. T.shquote(workdir))
io.write(string.format("\n%d passed, %d failed\n", passed, failed))
if passed + failed == 0 then
  io.write("no ecosystem test ran: empty corpus or pattern matched nothing\n")
  os.exit(1)
end
os.exit(failed == 0 and 0 or 1)
