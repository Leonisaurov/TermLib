-- Native Dynamic (G4.3/G13): a natively compiled program loads new Lua
-- code at run time through an in-process fast compiler and maps the
-- emitted x86-64 machine-code blob into the same state (one heap, GC,
-- globals and closure space).
--
-- The host program is compiled in "dynamic" mode and executed; its loads
-- cannot be resolved statically (the chunk is a variable).  The compiler
-- command is the distribution CLI compiled natively (G5.1, no Lua
-- interpreter) behind a wrapper that counts invocations: with isolated
-- fastlib and chunk caches the first run builds the fast compiler once,
-- a warm run invokes no compiler and reuses the chunk cache, and a
-- corrupted cached blob is rejected and rebuilt in process.  Every Lua
-- interpreter is shadowed by a failing shim while the dynamic runs
-- execute.
--
-- Linux only: the C-toolchain module fallback uses dlopen; the x86-64
-- JIT maps anonymous executable memory.  A C toolchain is needed to
-- build the fast compiler module; a Lua interpreter is not.
--
-- usage: lua5.4 compiler/tests/run_dynamic_tests.lua [--keep]

local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
package.path = here .. "/?.lua;" .. here .. "/../src/?.lua;" .. here .. "/../src/?/init.lua;" .. package.path

local driver = require("luanc.driver")
local backend = require("luanc.backend.c")
local T = require("support")

local uname = io.popen("uname -s 2>/dev/null")
local system = uname and uname:read("*l") or nil
if uname then uname:close() end
if system ~= "Linux" then
  print("Native Dynamic test skipped on this platform (" .. tostring(system) .. "); Linux is the validated one")
  os.exit(0)
end

local srcdir = here .. "/../src"
local runtime = srcdir .. "/luanc/backend/c/runtime"
local cli = here .. "/../tools/luanc.lua"
local fastlib_gc_only = false
for _, a in ipairs(arg or {}) do if a == "--fastlib-gc-only" then fastlib_gc_only = true end end
local host = here .. (fastlib_gc_only and "/dynamic/fastlib_gc.lua" or "/dynamic/host.lua")
local ref = os.getenv("LUA") or "lua5.4"

local function read_module(name)
  local rel = name:gsub("%.", "/")
  for _, cand in ipairs({ srcdir .. "/" .. rel .. ".lua", srcdir .. "/" .. rel .. "/init.lua" }) do
    local src = T.readfile(cand)
    if src then return src, "@" .. cand end
  end
  return nil
end

local base = os.getenv("TMPDIR") or "/tmp"
local workdir = string.format("%s/luanc-dynamic-%d-%d", base:gsub("/$", ""), os.time(), math.random(1, 1000000))
assert(T.run("mkdir -p " .. T.shquote(workdir)), "cannot create " .. workdir)

local passed, failed = 0, 0
local function fail(name, msg)
  failed = failed + 1
  io.write(string.format("FAIL %-30s %s\n", name, msg))
end
local function ok(name)
  passed = passed + 1
  io.write(string.format("ok   %s\n", name))
end

-- Compiler wrapper: counts successful invocations, then runs the real
-- CLI given in LUANC_REAL (the native CLI, set with the rest of the
-- environment).  A chunk that fails to compile has nothing cached (it is
-- retried every time), so only successful builds count.
local counter = workdir .. "/counter"
local wrapper = workdir .. "/luanc-wrapper"
T.writefile(wrapper,
  "#!/bin/sh\nLUANC_GCSTRESS= \"$LUANC_REAL\" \"$@\"\nst=$?\n[ $st -eq 0 ] && echo x >> \"$COUNTER\"\nexit $st\n")
T.run("chmod +x " .. T.shquote(wrapper))
local function invocations()
  local data = T.readfile(counter) or ""
  local n = 0
  for _ in data:gmatch("x") do n = n + 1 end
  return n
end

local ehost = workdir .. "/host"
local okc, cerr = pcall(function()
  local source = assert(T.readfile(host))
  local result = driver.compile_project(source, "@" .. host, {
    emit = "exe", output = ehost, optimize = 1, mode = "dynamic",
    read_module = read_module,
    backend = function(lowered, o) return backend.compile(lowered, o) end,
  })
  assert(result.stage == "exe", "no host executable")
end)
if not okc then
  fail("build-host", tostring(cerr):gsub("\n.*$", ""))
else
  -- G5.1: the compiler the loader invokes must itself be native.  The
  -- distribution CLI is compiled once with the compiler under test and
  -- used as LUANC_BIN; every Lua interpreter is shadowed by a failing
  -- shim while the dynamic runs execute, so a hidden interpreter use
  -- fails loudly instead of passing silently.
  local ecli = workdir .. "/luanc-native"
  local okcli, clierr = pcall(function()
    local source = assert(T.readfile(cli))
    local result = driver.compile_project(source, "@" .. cli, {
      emit = "exe", output = ecli, optimize = 1, read_module = read_module,
      backend = function(lowered, o) return backend.compile(lowered, o) end,
    })
    assert(result.stage == "exe", "no native CLI executable")
  end)
  if not okcli then
    fail("build-native-cli", tostring(clierr):gsub("\n.*$", ""))
  else
    local shimdir = workdir .. "/no-lua"
    T.run("mkdir -p " .. T.shquote(shimdir))
    for _, n in ipairs({ "lua", "lua5.1", "lua5.2", "lua5.3", "lua5.4", "lua5.5", "luajit" }) do
      T.writefile(shimdir .. "/" .. n,
        "#!/bin/sh\necho \"a Lua interpreter was invoked: $0\" >&2\nexit 99\n")
      T.run("chmod +x " .. T.shquote(shimdir .. "/" .. n))
    end
    local nolua = "PATH=" .. T.shquote(shimdir) .. ":\"$PATH\" "
    local envprefix = string.format("LUANC_BIN=%s LUANC_REAL=%s LUANC_RUNTIME_DIR=%s LUANC_DYNCACHE=%s XDG_CACHE_HOME=%s COUNTER=%s ",
      T.shquote(wrapper), T.shquote(ecli), T.shquote(runtime), T.shquote(workdir .. "/cache"),
      T.shquote(workdir .. "/cachehome"), T.shquote(counter))
    local tmo = T.timeout_prefix(300)
    local function run(tag)
      return T.capture(nolua .. envprefix .. tmo .. T.shquote(ehost),
        workdir .. "/" .. tag .. ".out", workdir .. "/" .. tag .. ".err", workdir .. "/" .. tag .. ".code")
    end

    local refc, refo = T.capture(string.format("%s %s", ref, T.shquote(host)),
      workdir .. "/ref.out", workdir .. "/ref.err", workdir .. "/ref.code")

    -- The first line where the reference and the native output differ.
    local function first_diff(ref, got)
      ref, got = ref or "", got or ""
      local a, b = {}, {}
      for l in (ref .. "\n"):gmatch("([^\n]*)\n") do a[#a + 1] = l end
      for l in (got .. "\n"):gmatch("([^\n]*)\n") do b[#b + 1] = l end
      for i = 1, math.max(#a, #b) do
        if a[i] ~= b[i] then
          return string.format("line %d:\n    ref: %s\n    got: %s", i,
            string.format("%q", a[i] or "<missing>"), string.format("%q", b[i] or "<missing>"))
        end
      end
      return "no differing line (length only)"
    end
    if fastlib_gc_only then
      local c, o = run("fastlib-gc")
      if c == refc and o == refo and invocations() == 1 then
        ok("fastlib diagnostics closure survives first-use GC")
      else
        fail("fastlib diagnostics closure", string.format("exit %s/%s output=%q stderr=%s",
          T.exit_label(refc), T.exit_label(c), o or "",
          (T.readfile(workdir .. "/fastlib-gc.err") or ""):gsub("\n", " | ")))
      end
    else
    local c1, o1 = run("cold")
    if c1 ~= refc or o1 ~= refo then
      fail("dynamic output", string.format("exit %s/%s, %s (stderr: %s)",
        T.exit_label(refc), T.exit_label(c1), first_diff(refo, o1),
        (T.readfile(workdir .. "/cold.err") or ""):gsub("\n", " | ")))
    else
      ok("dynamic loads match the interpreter")
    end
    local n1 = invocations()
    -- With the in-process fast compiler, the external CLI is invoked once to
    -- build the fast compiler module itself (when absent), never per chunk.
    if n1 > 0 then ok("cold run built the fast compiler (" .. n1 .. " compiler invocation)")
    else fail("cold run", "the fast compiler was not built - loads were not dynamic") end

    local c2, o2 = run("warm")
    if c2 == refc and o2 == refo and invocations() == n1 then
      ok("warm run reuses the cache (no compilation)")
    else
      fail("warm run", string.format("exit %s, invocations %d -> %d",
        T.exit_label(c2), n1, invocations()))
    end

    -- Corrupt one cached module: the full content hash must reject it and
    -- rebuild only that module.
    local sos = io.popen("ls " .. T.shquote(workdir .. "/cache") .. "/*.so 2>/dev/null")
    local first = sos and sos:read("*l") or nil
    if sos then sos:close() end
    if not first then
      fail("corrupt cache", "no cached module found")
    else
      local orig = assert(T.readfile(first))
      local f = assert(io.open(first, "r+b"))
      f:seek("set", 100)
      f:write("X")
      f:close()
      local c3, o3 = run("corrupt")
      local repaired = T.readfile(first)
      -- The in-process compiler rebuilds the rejected blob without starting
      -- the external CLI again; the published bytes are restored exactly.
      if c3 == refc and o3 == refo and repaired == orig and invocations() == n1 then
        ok("corrupted module rejected and rebuilt in process")
      else
        fail("corrupt cache", string.format("exit %s, invocations %d -> %d, repaired %s",
          T.exit_label(c3), n1, invocations(), tostring(repaired == orig)))
      end
    end

    -- Binary chunk compatibility: PUC Lua 5.4 bytecode generated by the
    -- reference interpreter (nested functions, upvalues, varargs, env
    -- replacement, stripped metadata, errors, readers, modes and malformed
    -- inputs) is translated to IR/native code and compared line by line
    -- against the reference running the same fixture.
    local bhostsrc = assert(T.readfile(here .. "/dynamic/binary.lua"))
    local bgen = here .. "/dynamic/binary_gen.lua"
    local fixture = workdir .. "/binary.fixture"
    local bhost = workdir .. "/binary-host"
    local genok = T.run(T.shquote(ref) .. " " .. T.shquote(bgen) .. " " .. T.shquote(fixture))
    local bok, berr = false, "fixture generation failed"
    if genok then
      bok, berr = pcall(function()
        local result = driver.compile_project(bhostsrc, "@" .. here .. "/dynamic/binary.lua", {
          emit = "exe", output = bhost, optimize = 1, mode = "dynamic",
          read_module = read_module,
          backend = function(lowered, o) return backend.compile(lowered, o) end,
        })
        assert(result.stage == "exe", "no binary host executable")
      end)
    end
    if not bok then
      fail("binary chunks", tostring(berr):gsub("\n.*$", ""))
    else
      local rc, ro = T.capture(string.format("LUANC_BINARY_FIXTURE=%s %s %s",
          T.shquote(fixture), T.shquote(ref), T.shquote(here .. "/dynamic/binary.lua")),
        workdir .. "/bin-ref.out", workdir .. "/bin-ref.err", workdir .. "/bin-ref.code")
      local nc, no = T.capture(envprefix .. "LUANC_BINARY_FIXTURE=" .. T.shquote(fixture) .. " "
          .. tmo .. T.shquote(bhost),
        workdir .. "/bin-nat.out", workdir .. "/bin-nat.err", workdir .. "/bin-nat.code")
      if rc == "0" and nc == "0" and ro == no then
        ok("binary chunks match PUC Lua 5.4 (dump/load, metadata, modes, malformed)")
      else
        fail("binary chunks", string.format("exit %s/%s, %s (stderr: %s)",
          T.exit_label(rc), T.exit_label(nc), first_diff(ro, no),
          (T.readfile(workdir .. "/bin-nat.err") or ""):gsub("\n", " | ")))
      end
    end

    -- Executable-memory lifecycle in memory-only mode (no persistent chunk
    -- cache): repeated program reuse under GC, closure survival, coroutine
    -- suspension/resumption across GC, and many closures of one program.
    local lsrc = assert(T.readfile(here .. "/dynamic/lifecycle.lua"))
    local lexe = workdir .. "/lifecycle"
    local lok, lerr = pcall(function()
      local result = driver.compile_project(lsrc, "@" .. here .. "/dynamic/lifecycle.lua", {
        emit = "exe", output = lexe, optimize = 1, mode = "dynamic",
        read_module = read_module,
        backend = function(lowered, o) return backend.compile(lowered, o) end,
      })
      assert(result.stage == "exe", "no lifecycle host executable")
    end)
    if not lok then
      fail("executable lifetime", tostring(lerr):gsub("\n.*$", ""))
    else
      local rc, ro = T.capture(string.format("%s %s", T.shquote(ref), T.shquote(here .. "/dynamic/lifecycle.lua")),
        workdir .. "/life-ref.out", workdir .. "/life-ref.err", workdir .. "/life-ref.code")
      local nc, no = T.capture(nolua .. envprefix .. "LUANC_DYNCACHE_BUDGET=0 " .. tmo .. T.shquote(lexe),
        workdir .. "/life-nat.out", workdir .. "/life-nat.err", workdir .. "/life-nat.code")
      if rc == "0" and nc == "0" and ro == no then
        ok("executable mappings and closures survive GC/coroutine suspension (memory-only)")
      else
        fail("executable lifetime", string.format("exit %s/%s, %s (stderr: %s)",
          T.exit_label(rc), T.exit_label(nc), first_diff(ro, no),
          (T.readfile(workdir .. "/life-nat.err") or ""):gsub("\n", " | ")))
      end
    end

    -- Memory cost of loaded modules: loaded code is never unloaded, so the
    -- per-module growth is a documented limit (L-035).
    local memsrc = assert(T.readfile(here .. "/dynamic/memory.lua"))
    local memexe = workdir .. "/memory"
    local okm, merr = pcall(function()
      local result = driver.compile_project(memsrc, "@" .. here .. "/dynamic/memory.lua", {
        emit = "exe", output = memexe, optimize = 1, mode = "dynamic",
        read_module = read_module,
        backend = function(lowered, o) return backend.compile(lowered, o) end,
      })
      assert(result.stage == "exe", "no memory executable")
    end)
    if not okm then
      fail("module memory", tostring(merr):gsub("\n.*$", ""))
    else
      local mc, _, me = T.capture(envprefix .. tmo .. T.shquote(memexe),
        workdir .. "/mem.out", workdir .. "/mem.err", workdir .. "/mem.code")
      local kb, rss = (me or ""):match("per%-module kb (%d+%.?%d*) rss (%d+%.?%d*)")
      kb, rss = tonumber(kb), tonumber(rss)
      if mc == "0" and kb and rss and kb < 64 and rss < 512 then
        ok(string.format("a loaded JIT chunk adds %.1f KB heap, %.1f KB RSS (compiler warmed)", kb, rss))
      else
        fail("module memory", string.format("exit %s measure %s/%s", T.exit_label(mc), tostring(kb), tostring(rss)))
      end
    end
    end
  end
end

local keep = false
for _, a in ipairs(arg or {}) do if a == "--keep" then keep = true end end
if not keep then T.run("rm -rf " .. T.shquote(workdir)) end
io.write(string.format("\n%d passed, %d failed\n", passed, failed))
os.exit(failed == 0 and 0 or 1)
