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

-- Stage 2/3: a natively compiled compiler rebuilds itself.
--
-- stage 0  PUC Lua compiles rebuild.lua            -> stage1 executable
-- stage 1  stage1 compiles rebuild.lua              -> stage2 executable
-- stage 2  stage2 compiles rebuild.lua              -> stage3 executable
-- Then stage2 and stage3 are compared: byte-identical executables, the
-- same C for a fixed program, and the same behavior of the programs they
-- compile.  Every compiler invoked here is a LuaNC artifact; only the
-- host that starts stage 0 is the reference interpreter.
if not pattern or pattern == "stage2" then
  local rebuild = here .. "/selfhost/stage2/rebuild.lua"
  local s2dir = workdir .. "/stage2"
  T.run("mkdir -p " .. T.shquote(s2dir))
  local function fail2(name, msg) fail("stage2/" .. name, msg) end
  local function ok2(name) passed = passed + 1; io.write("ok   stage2/" .. name .. "\n") end
  local envprefix = string.format("LUANC_SRC=%s LUANC_RUNTIME_DIR=%s ",
    T.shquote(srcdir), T.shquote(srcdir .. "/luanc/backend/c/runtime"))
  local function invoke(exe, args, input, tag)
    -- stage-2 rebuilds compile a whole project (several C units), so they
    -- get a longer budget than a single differential program.
    local tmo2 = T.timeout_prefix(tonumber(os.getenv("LUANC_STAGE2_TIMEOUT") or "") or 180)
    return T.capture(envprefix .. string.format("%s%s %s < %s",
      tmo2, T.shquote(exe), args, T.shquote(input)),
      s2dir .. "/" .. tag .. ".out", s2dir .. "/" .. tag .. ".err", s2dir .. "/" .. tag .. ".code")
  end
  local stage1 = s2dir .. "/stage1"
  local okc, cerr = pcall(function()
    local source = assert(T.readfile(rebuild))
    local result = driver.compile_project(source, "@" .. rebuild, {
      emit = "exe", output = stage1, optimize = 1, read_module = read_module,
      backend = function(lowered, o) return backend.compile(lowered, o) end,
    })
    assert(result.stage == "exe", "stage 1 did not produce an executable")
  end)
  if not okc then
    fail2("build-stage1", tostring(cerr):gsub("\n.*$", ""))
  else
    local stage2, stage3 = s2dir .. "/stage2", s2dir .. "/stage3"
    local c1, _, e1 = invoke(stage1, T.shquote(stage2) .. " exe", rebuild, "s1-to-s2")
    local f2 = io.open(stage2, "rb")
    if not f2 then
      fail2("stage1-rebuilds", "no stage2 executable (exit " .. T.exit_label(c1) .. "): " .. (e1 or ""))
    else
      f2:close()
      local c2, _, e2 = invoke(stage2, T.shquote(stage3) .. " exe", rebuild, "s2-to-s3")
      local f3 = io.open(stage3, "rb")
      if not f3 then
        fail2("stage2-rebuilds", "no stage3 executable (exit " .. T.exit_label(c2) .. "): " .. (e2 or ""))
      else
        f3:close()
        -- (a) the two stages produce the same compiler binary
        local same = T.run(string.format("cmp -s %s %s", T.shquote(stage2), T.shquote(stage3)))
        if same then ok2("stage2 == stage3 (byte identical)")
        else fail2("stage2 == stage3", "executables differ (see cmp)") end
        -- (b) the same generated C for a fixed program
        local prog = here .. "/differential/03_control.lua"
        local _, c2out = invoke(stage2, "- c", prog, "c-stage2")
        local _, c3out = invoke(stage3, "- c", prog, "c-stage3")
        if c2out ~= nil and c2out == c3out then ok2("same C from stage2 and stage3")
        else fail2("same C", "generated C differs") end
        -- (c) both compile a working program
        local exe2, exe3 = s2dir .. "/prog2", s2dir .. "/prog3"
        local c3, _, e3 = invoke(stage2, T.shquote(exe2) .. " exe", prog, "prog-stage2")
        local c4, _, e4 = invoke(stage3, T.shquote(exe3) .. " exe", prog, "prog-stage3")
        local refc, refo = T.capture(string.format("%s %s",
          ref, T.shquote(prog)), s2dir .. "/prog-ref.out", s2dir .. "/prog-ref.err", s2dir .. "/prog-ref.code")
        local function run_exe(path)
          return T.capture(T.shquote(path), s2dir .. "/run.out", s2dir .. "/run.err", s2dir .. "/run.code")
        end
        local r2c, r2o = run_exe(exe2)
        local r3c, r3o = run_exe(exe3)
        if T.killed(c3) or T.killed(c4) then
          fail2("compiles", "compiler run failed: " .. (e3 or "") .. (e4 or ""))
        elseif r2o == refo and r2c == refc and r3o == refo and r3c == refc then
          ok2("stage2/stage3 compile a working program")
        else
          fail2("compiles", string.format("exit %s/%s/%s",
            T.exit_label(refc), T.exit_label(r2c), T.exit_label(r3c)))
        end
        -- (d) the real CLI compiled natively, used as the compiler
        local cli_src = assert(T.readfile(here .. "/selfhost/stage2/cli.lua"))
        local cli_exe = s2dir .. "/luanc_cli"
        local okcli, errcli = pcall(function()
          local r = driver.compile_project(cli_src, "@cli.lua", {
            emit = "exe", output = cli_exe, optimize = 1, read_module = read_module,
            backend = function(lowered, o) return backend.compile(lowered, o) end,
          })
          assert(r.stage == "exe", "no CLI executable")
        end)
        if not okcli then
          fail2("native-cli", tostring(errcli):gsub("\n.*$", ""))
        else
          local cli_prog = s2dir .. "/cli_prog"
          local cc1, _, ce1 = T.capture(envprefix .. string.format("%s%s compile %s -o %s",
            tmo, T.shquote(cli_exe), T.shquote(prog), T.shquote(cli_prog)),
            s2dir .. "/cli.out", s2dir .. "/cli.err", s2dir .. "/cli.code")
          if T.killed(cc1) or not T.readfile(cli_prog) then
            fail2("native-cli-compiles", "no executable: " .. (ce1 or ""))
          else
            local pc, po = run_exe(cli_prog)
            if po == refo and pc == refc then ok2("native CLI compiles a working program")
            else fail2("native-cli-compiles", string.format("exit %s/%s",
              T.exit_label(refc), T.exit_label(pc))) end
          end
        end
      end
    end
  end
end

local keep = false
for _, a in ipairs(arg or {}) do if a == "--keep" then keep = true end end
if not keep then T.run("rm -rf " .. T.shquote(workdir)) end
io.write(string.format("\n%d passed, %d failed\n", passed, failed))
if passed + failed == 0 then
  io.write("no self-host test ran: empty corpus or pattern matched nothing\n")
  os.exit(1)
end
os.exit(failed == 0 and 0 or 1)
