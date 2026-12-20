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
-- compile.  After stage 1 no Lua interpreter runs: a shim directory with
-- failing `lua*` entries is first in PATH for every native invocation, so
-- a hidden interpreter use would fail loudly instead of passing silently.
-- The same chain is repeated for the real distribution CLI
-- (tools/luanc.lua): the native CLI rebuilds itself byte-identically and
-- the result compiles working programs.  Every stage checks its exit
-- code, its stderr confirmation and that the artifact is a real
-- executable image.
if not pattern or pattern == "stage2" then
  local rebuild = here .. "/selfhost/stage2/rebuild.lua"
  local dist_src = here .. "/../tools/luanc.lua"
  local s2dir = workdir .. "/stage2"
  T.run("mkdir -p " .. T.shquote(s2dir))
  local function fail2(name, msg) fail("stage2/" .. name, msg) end
  local function ok2(name) passed = passed + 1; io.write("ok   stage2/" .. name .. "\n") end
  local envprefix = string.format("LUANC_SRC=%s LUANC_RUNTIME_DIR=%s ",
    T.shquote(srcdir), T.shquote(srcdir .. "/luanc/backend/c/runtime"))
  -- After stage 1 every compiler is a native executable: shadow every Lua
  -- interpreter with a failing shim.
  local shimdir = s2dir .. "/no-lua"
  T.run("mkdir -p " .. T.shquote(shimdir))
  for _, n in ipairs({ "lua", "lua5.1", "lua5.2", "lua5.3", "lua5.4", "lua5.5", "luajit" }) do
    T.writefile(shimdir .. "/" .. n,
      "#!/bin/sh\necho \"a Lua interpreter was invoked: $0\" >&2\nexit 99\n")
    T.run("chmod +x " .. T.shquote(shimdir .. "/" .. n))
  end
  local nolua = "PATH=" .. T.shquote(shimdir) .. ":\"$PATH\" "
  local function invoke(exe, args, input, tag)
    -- stage-2 rebuilds compile a whole project (several C units), so they
    -- get a longer budget than a single differential program.
    local tmo2 = T.timeout_prefix(tonumber(os.getenv("LUANC_STAGE2_TIMEOUT") or "") or 180)
    local stdin = input and (" < " .. T.shquote(input)) or ""
    return T.capture(nolua .. envprefix .. string.format("%s%s %s%s",
      tmo2, T.shquote(exe), args, stdin),
      s2dir .. "/" .. tag .. ".out", s2dir .. "/" .. tag .. ".err", s2dir .. "/" .. tag .. ".code")
  end
  -- A real executable image: ELF or Mach-O magic.
  local function is_exe_image(path)
    local data = T.readfile(path)
    if not data or #data < 4 then return false end
    local b1, b2, b3, b4 = data:byte(1, 4)
    if b1 == 0x7f and b2 == 0x45 and b3 == 0x4c and b4 == 0x46 then return true end
    local be = b1 * 0x1000000 + b2 * 0x10000 + b3 * 0x100 + b4
    local le = b4 * 0x1000000 + b3 * 0x10000 + b2 * 0x100 + b1
    return be == 0xfeedface or be == 0xfeedfacf or le == 0xfeedface or le == 0xfeedfacf
  end
  -- Exit code 0, an artifact confirmation on stderr, and a valid image.
  local function check_stage(tag, code, err, path)
    if code ~= "0" then
      fail2(tag, "compiler exited " .. T.exit_label(code) .. ": " .. (err or ""):gsub("\n", " | "))
      return false
    end
    if not (err or ""):find("wrote", 1, true) then
      fail2(tag, "no artifact confirmation on stderr: " .. (err or ""):gsub("\n", " | "))
      return false
    end
    if not is_exe_image(path) then
      fail2(tag, "artifact missing or not an executable image")
      return false
    end
    return true
  end
  local function run_exe(path, tag)
    return T.capture(T.shquote(path),
      s2dir .. "/" .. tag .. ".out", s2dir .. "/" .. tag .. ".err", s2dir .. "/" .. tag .. ".code")
  end
  local prog = here .. "/differential/03_control.lua"
  local refc, refo = T.capture(string.format("%s %s", ref, T.shquote(prog)),
    s2dir .. "/prog-ref.out", s2dir .. "/prog-ref.err", s2dir .. "/prog-ref.code")

  local function bootstrap()
    -- (1) the compiler rebuilds itself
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
      return
    end
    local stage2, stage3 = s2dir .. "/stage2", s2dir .. "/stage3"
    local c1, _, e1 = invoke(stage1, T.shquote(stage2) .. " exe", rebuild, "s1-to-s2")
    if not check_stage("stage1-rebuilds", c1, e1, stage2) then return end
    local c2, _, e2 = invoke(stage2, T.shquote(stage3) .. " exe", rebuild, "s2-to-s3")
    if not check_stage("stage2-rebuilds", c2, e2, stage3) then return end
    -- (a) the two stages produce the same compiler binary
    if T.run(string.format("cmp -s %s %s", T.shquote(stage2), T.shquote(stage3))) then
      ok2("stage2 == stage3 (byte identical)")
    else
      fail2("stage2 == stage3", "executables differ (see cmp)")
    end
    -- (b) the same generated C for a fixed program
    local _, c2out = invoke(stage2, "- c", prog, "c-stage2")
    local _, c3out = invoke(stage3, "- c", prog, "c-stage3")
    if c2out ~= nil and c2out == c3out then ok2("same C from stage2 and stage3")
    else fail2("same C", "generated C differs") end
    -- (c) both compile a working program
    local exe2, exe3 = s2dir .. "/prog2", s2dir .. "/prog3"
    local c3, _, e3 = invoke(stage2, T.shquote(exe2) .. " exe", prog, "prog-stage2")
    local c4, _, e4 = invoke(stage3, T.shquote(exe3) .. " exe", prog, "prog-stage3")
    local r2c, r2o = run_exe(exe2, "run2")
    local r3c, r3o = run_exe(exe3, "run3")
    if T.killed(c3) or T.killed(c4) then
      fail2("compiles", "compiler run failed: " .. (e3 or "") .. (e4 or ""))
    elseif r2o == refo and r2c == refc and r3o == refo and r3c == refc then
      ok2("stage2/stage3 compile a working program")
    else
      fail2("compiles", string.format("exit %s/%s/%s",
        T.exit_label(refc), T.exit_label(r2c), T.exit_label(r3c)))
    end

    -- (2) the distribution CLI rebuilds itself
    local dist0 = s2dir .. "/luanc_dist0"
    local okd, errd = pcall(function()
      local source = assert(T.readfile(dist_src))
      local r = driver.compile_project(source, "@" .. dist_src, {
        emit = "exe", output = dist0, optimize = 1, read_module = read_module,
        backend = function(lowered, o) return backend.compile(lowered, o) end,
      })
      assert(r.stage == "exe", "no CLI executable")
    end)
    if not okd then
      fail2("cli-build", tostring(errd):gsub("\n.*$", ""))
      return
    end
    local vc, vo = run_exe(dist0, "cli-version")
    if vc == "0" and vo and vo:find("^luanc ") then ok2("native CLI reports its version")
    else fail2("cli-version", "exit " .. T.exit_label(vc) .. " output: " .. (vo or "")) end
    local dist1, dist2 = s2dir .. "/luanc_dist1", s2dir .. "/luanc_dist2"
    local dargs = string.format("compile %s --root %s", T.shquote(dist_src), T.shquote(srcdir))
    local dc1, _, de1 = invoke(dist0, dargs .. " -o " .. T.shquote(dist1), nil, "dist0-to-dist1")
    if not check_stage("cli-rebuilds", dc1, de1, dist1) then return end
    local dc2, _, de2 = invoke(dist1, dargs .. " -o " .. T.shquote(dist2), nil, "dist1-to-dist2")
    if not check_stage("cli-rebuilds-again", dc2, de2, dist2) then return end
    if T.run(string.format("cmp -s %s %s", T.shquote(dist1), T.shquote(dist2))) then
      ok2("CLI rebuilt by itself == rebuilt again (byte identical)")
    else
      fail2("cli stable", "the two CLI rebuilds differ")
    end
    -- and the rebuilt CLI compiles a working program
    local cprog = s2dir .. "/cli_prog"
    local cc1, _, ce1 = invoke(dist1, string.format("compile %s -o %s",
      T.shquote(prog), T.shquote(cprog)), nil, "cli-compile")
    if not check_stage("cli-compiles", cc1, ce1, cprog) then return end
    local pc, po = run_exe(cprog, "cli-run")
    if po == refo and pc == refc then ok2("rebuilt CLI compiles a working program")
    else fail2("cli-compiles", string.format("exit %s/%s", T.exit_label(refc), T.exit_label(pc))) end
  end
  bootstrap()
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
