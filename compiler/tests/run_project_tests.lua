-- Project differential runner (NC4).
--
-- For every compiler/tests/projects/*/main.lua:
--   1. run `main.lua` from the project directory with the reference interpreter,
--   2. compile it with LuaNC using the project directory as module root,
--   3. run the executable from the same directory,
--   4. compare stdout and exit code.
-- Each process runs under `timeout` (LUANC_TIMEOUT, default 20); killed or
-- sanitizer-terminated runs are reported distinctly, and an empty corpus
-- fails instead of passing silently.
--
-- usage: lua5.4 compiler/tests/run_project_tests.lua [pattern] [--keep]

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
local optimize = tonumber(os.getenv("LUANC_OPTIMIZE") or "") or 1
local tmo = T.timeout_prefix(T.timeout_seconds())

local base = os.getenv("TMPDIR") or "/tmp"
local workdir = string.format("%s/luanc-proj-%d-%d", base:gsub("/$", ""), os.time(), math.random(1, 1000000))
assert(T.run("mkdir -p " .. T.shquote(workdir)), "cannot create " .. workdir)

local p = io.popen('ls -d "' .. here .. '"/projects/*/ 2>/dev/null')
local dirs = {}
if p then
  for line in p:lines() do dirs[#dirs + 1] = line:gsub("/$", "") end
  p:close()
end
table.sort(dirs)

local passed, failed = 0, 0
local function fail(name, msg)
  failed = failed + 1
  io.write(string.format("FAIL %-16s %s\n", name, msg))
end
for _, dir in ipairs(dirs) do
  local name = dir:match("([^/\\]+)$")
  local main = dir .. "/main.lua"
  if (not pattern or name:find(pattern, 1, true)) and T.readfile(main) then
    local outdir = workdir .. "/" .. name
    T.run("mkdir -p " .. T.shquote(outdir))
    local refout, refcode = outdir .. "/ref.out", outdir .. "/ref.code"
    local actout, actcode = outdir .. "/act.out", outdir .. "/act.code"
    local exe = outdir .. "/" .. name
    local rc, ro, rerr = T.capture(
      string.format("cd %s && %s%s main.lua", T.shquote(dir), tmo, ref),
      refout, outdir .. "/ref.err", refcode)
    if T.killed(rc) then
      fail(name, "reference interpreter terminated: exit " .. T.exit_label(rc))
    elseif not ro then
      fail(name, "reference produced no output file (exit " .. T.exit_label(rc) .. ")")
    else
      local ok, err = pcall(function()
        local source = assert(T.readfile(main))
        local result = driver.compile_project(source, "@" .. main, {
          emit = "exe", output = exe, optimize = optimize, read_module = function(modname)
            local rel = modname:gsub("%.", "/")
            for _, cand in ipairs({ dir .. "/" .. rel .. ".lua", dir .. "/" .. rel .. "/init.lua" }) do
              local src = T.readfile(cand)
              if src then return src, "@" .. cand end
            end
            return nil
          end,
          backend = function(lowered, o) return backend.compile(lowered, o) end,
        })
        assert(result.stage == "exe", "backend did not produce an executable")
      end)
      if not ok then
        fail(name, "compile: " .. tostring(err):gsub("\n.*$", ""))
      else
        local ac, ao, aerr = T.capture(
          string.format("cd %s && %s", T.shquote(dir), T.shquote(exe)),
          actout, outdir .. "/act.err", actcode)
        local san = T.sanitizer_report(aerr)
        if T.killed(ac) then
          fail(name, "native executable terminated: exit " .. T.exit_label(ac))
        elseif san then
          fail(name, "sanitizer report: " .. san)
        elseif ro ~= (ao or "") or rc ~= ac then
          fail(name, string.format("exit %s/%s\n  ref: %q\n  got: %q",
            T.exit_label(rc), T.exit_label(ac), ro, ao or ""))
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
  io.write("no project ran: empty corpus or pattern matched nothing\n")
  os.exit(1)
end
os.exit(failed == 0 and 0 or 1)
