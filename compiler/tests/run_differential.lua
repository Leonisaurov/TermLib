-- Differential test runner.
--
-- For every compiler/tests/differential/*.lua program:
--   1. run it with the reference interpreter (LUA env var or lua5.4),
--   2. compile it with LuaNC and run the native executable,
--   3. compare stdout byte by byte and the exit code.
-- stderr is shown on failure but not compared (diagnostic wording is not a
-- compatibility contract). A sanitizer report in stderr fails the program
-- even when stdout matches: an abort can coincidentally share an exit code.
--
-- Each process runs under `timeout` (LUANC_TIMEOUT seconds, default 20) so
-- a hanging program can never hang CI. A reference interpreter that is
-- killed, times out or produces no output file is a harness error, not a
-- program result.
--
-- usage: lua5.4 compiler/tests/run_differential.lua [pattern] [--keep]

local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
package.path = here .. "/?.lua;" .. here .. "/../src/?.lua;" .. here .. "/../src/?/init.lua;" .. package.path

local driver = require("luanc.driver")
local backend = require("luanc.backend.c")
local T = require("support")

local pattern = arg and arg[1]
if pattern == "--keep" then pattern = nil end
local keep = false
for _, a in ipairs(arg or {}) do if a == "--keep" then keep = true end end

local ref = os.getenv("LUA") or "lua5.4"
-- Optimization level for the compiled programs (CI runs the same corpus
-- at several levels).
local optimize = tonumber(os.getenv("LUANC_OPTIMIZE") or "") or 1
-- Prefix used to run the produced executable (cross-compilation in CI:
-- LUANC_RUNNER="qemu-aarch64 -L /usr/aarch64-linux-gnu").
local runner = os.getenv("LUANC_RUNNER") or ""
if runner ~= "" then runner = runner .. " " end
local tmo = T.timeout_prefix(T.timeout_seconds())

local base = os.getenv("TMPDIR") or "/tmp"
local workdir = string.format("%s/luanc-diff-%d-%d", base:gsub("/$", ""), os.time(), math.random(1, 1000000))
assert(T.run("mkdir -p " .. T.shquote(workdir)), "cannot create " .. workdir)

local p = io.popen('ls "' .. here .. '"/differential/*.lua 2>/dev/null')
local files = {}
if p then
  for line in p:lines() do files[#files + 1] = line end
  p:close()
end
table.sort(files)

local passed, failed = 0, 0
local function fail(name, msg)
  failed = failed + 1
  io.write(string.format("FAIL %-24s %s\n", name, msg))
end

for _, file in ipairs(files) do
  local name = file:match("([^/\\]+)%.lua$")
  if not pattern or name:find(pattern, 1, true) then
    local dir = workdir .. "/" .. name
    T.run("mkdir -p " .. T.shquote(dir))
    local exe = dir .. "/" .. name
    local refout, refcode, actout, actcode = dir .. "/ref.out", dir .. "/ref.code", dir .. "/act.out", dir .. "/act.code"
    local referr, acterr = dir .. "/ref.err", dir .. "/act.err"
    local rc, ro, rerr = T.capture(tmo .. ref .. " " .. T.shquote(file), refout, referr, refcode)
    if T.killed(rc) then
      fail(name, "reference interpreter terminated: exit " .. T.exit_label(rc))
    elseif not ro then
      fail(name, "reference produced no output file (exit " .. T.exit_label(rc) .. ")")
    else
      local ok, err = pcall(function()
        local source = assert(T.readfile(file))
        local result = driver.compile_string(source, "@" .. file, {
          emit = "exe", output = exe, optimize = optimize, backend = function(lowered, o)
            return backend.compile(lowered, o)
          end,
        })
        assert(result.stage == "exe", "backend did not produce an executable")
        assert(T.readfile(exe), "compiled executable is missing")
      end)
      if not ok then
        fail(name, "compile: " .. tostring(err):gsub("\n.*$", ""))
      else
        local ac, ao, aerr = T.capture(tmo .. runner .. T.shquote(exe), actout, acterr, actcode)
        local san = T.sanitizer_report(aerr)
        if T.killed(ac) then
          fail(name, "native executable terminated: exit " .. T.exit_label(ac)
            .. " (reference exit " .. T.exit_label(rc) .. ")")
          -- A signal gives no exit code, and buffered stdout is lost on the
          -- way out.  Retry unbuffered (when stdbuf exists) to show how far
          -- it got, and take a backtrace with gdb when it is installed.
          local retryout = dir .. "/act-retry.out"
          local retryerr = dir .. "/act-retry.err"
          if T.run("command -v stdbuf >/dev/null 2>&1") then
            T.capture("stdbuf -o0 -e0 " .. tmo .. runner .. T.shquote(exe),
              retryout, retryerr, dir .. "/act-retry.code")
            local r = T.readfile(retryout)
            if r and r ~= "" then
              local lines = {}
              for line in r:gmatch("[^\n]*\n?") do lines[#lines + 1] = line end
              local from = #lines > 6 and #lines - 5 or 1
              io.write("  last output before termination:\n")
              for i = from, #lines do io.write("    " .. lines[i]:gsub("\n$", "") .. "\n") end
            end
          end
          if T.run("command -v gdb >/dev/null 2>&1") then
            local gdbout = dir .. "/gdb.out"
            T.capture(string.format("gdb -q -batch -ex run -ex 'bt 12' %s", T.shquote(exe)),
              gdbout, dir .. "/gdb.err", dir .. "/gdb.code")
            local g = T.readfile(gdbout)
            if g then
              io.write("  gdb:\n")
              for line in g:gmatch("[^\n]+") do
                if line:find("^#") or line:find("SIGSEGV") or line:find("signal") then
                  io.write("    " .. line .. "\n")
                end
              end
            end
          end
          if aerr and aerr ~= "" then io.write("  stderr: " .. aerr:gsub("\n$", "") .. "\n") end
        elseif san then
          fail(name, "sanitizer report: " .. san)
          io.write("  stderr: " .. (aerr or ""):gsub("\n$", "") .. "\n")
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

if not keep then T.run("rm -rf " .. T.shquote(workdir)) end
io.write(string.format("\n%d passed, %d failed\n", passed, failed))
if passed + failed == 0 then
  io.write("no program ran: empty corpus or pattern matched nothing\n")
  os.exit(1)
end
os.exit(failed == 0 and 0 or 1)
