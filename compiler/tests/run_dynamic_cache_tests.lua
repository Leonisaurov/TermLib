-- Dynamic module cache and ABI (G5.5).
--
-- The cache identity must include the content of the compiler command (not
-- its name), the runtime signature, the ABI and the codegen flags; a cached
-- module is only trusted after its full content hash matches; the cache
-- directory must be private; concurrent builds and interrupted ones must
-- never leave a module that is loaded without having been verified.
--
-- Linux only (the dynamic loader is Linux-validated).
--
-- usage: lua5.4 compiler/tests/run_dynamic_cache_tests.lua [--keep]

local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
if here:sub(1, 1) ~= "/" then
  local pwd = io.popen("pwd"):read("*l")
  here = (pwd or ".") .. "/" .. here
end
package.path = here .. "/?.lua;" .. here .. "/../src/?.lua;" .. here .. "/../src/?/init.lua;" .. package.path

local driver = require("luanc.driver")
local backend = require("luanc.backend.c")
local T = require("support")

local uname = io.popen("uname -s 2>/dev/null")
local system = uname and uname:read("*l") or nil
if uname then uname:close() end
if system ~= "Linux" then
  print("Dynamic cache test skipped on this platform (" .. tostring(system) .. "); Linux is the validated one")
  os.exit(0)
end

local srcdir = here .. "/../src"
local runtime = srcdir .. "/luanc/backend/c/runtime"
local cli = here .. "/../tools/luanc.lua"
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
local workdir = string.format("%s/luanc-dyncache-%d-%d", base:gsub("/$", ""), os.time(), math.random(1, 1000000))
assert(T.run("mkdir -p " .. T.shquote(workdir)), "cannot create " .. workdir)

local passed, failed = 0, 0
local function fail(name, msg)
  failed = failed + 1
  io.write(string.format("FAIL %-34s %s\n", name, msg))
end
local function ok(name)
  passed = passed + 1
  io.write(string.format("ok   %s\n", name))
end

local function files_under(dir)
  local p = io.popen("cd " .. T.shquote(dir) .. " 2>/dev/null && find . -type f | sort")
  local list = {}
  if p then
    for line in p:lines() do list[#list + 1] = line end
    p:close()
  end
  return list
end

local function count_marks(data)
  local n = 0
  for _ in (data or ""):gmatch("x") do n = n + 1 end
  return n
end

local function so_count(dir)
  local n = 0
  for _, f in ipairs(files_under(dir)) do if f:match("%.so$") then n = n + 1 end end
  return n
end

-- The real interpreter path (the shims shadow `lua*` in native runs but the
-- one deliberately interpreted CLI needs the genuine interpreter).
local refexe = ref
do
  local p = io.popen("command -v " .. T.shquote(ref) .. " 2>/dev/null")
  if p then
    local line = p:read("*l")
    p:close()
    if line and #line > 0 then refexe = line end
  end
end

-- The host program: two chunks that cannot be resolved statically, and a
-- readable report instead of an error so failures can be classified.
local hostsrc = [==[
local function try(src, name)
  local f, e = load(src, name)
  if not f then return nil, e end
  local ok, v = pcall(f)
  if not ok then return nil, v end
  return v
end
local v1, e1 = try("return 40 + 2", "=c1")
local v2, e2 = try("local t = {} for i = 1, 3 do t[i] = i * 2 end return table.concat(t, ',')", "=c2")
print("c1:", v1, e1)
print("c2:", v2, e2)
]==]
local host = workdir .. "/host.lua"
T.writefile(host, hostsrc)

-- Failing interpreter shims: nothing in a native run may fall back to Lua.
local shimdir = workdir .. "/no-lua"
T.run("mkdir -p " .. T.shquote(shimdir))
for _, n in ipairs({ "lua", "lua5.1", "lua5.2", "lua5.3", "lua5.4", "lua5.5", "luajit" }) do
  T.writefile(shimdir .. "/" .. n,
    "#!/bin/sh\necho \"a Lua interpreter was invoked: $0\" >&2\nexit 99\n")
  T.run("chmod +x " .. T.shquote(shimdir .. "/" .. n))
end
local nolua = "PATH=" .. T.shquote(shimdir) .. ":\"$PATH\" "

-- 1. The native CLI and a dynamic host.
local ecli = workdir .. "/luanc-native"
local ehost = workdir .. "/host"
local buildok, builderr = pcall(function()
  local function build(source, chunkname, output, mode)
    local r = driver.compile_project(source, chunkname, {
      emit = "exe", output = output, optimize = 1, mode = mode,
      read_module = read_module,
      backend = function(lowered, o) return backend.compile(lowered, o) end,
    })
    assert(r.stage == "exe", "no executable from " .. chunkname)
  end
  build(assert(T.readfile(cli)), "@" .. cli, ecli)
  build(hostsrc, "@" .. host, ehost, "dynamic")
end)
if not buildok then
  fail("build", tostring(builderr):gsub("\n.*$", ""))
end

local tmo = T.timeout_prefix(120)

local function write_wrapper(variant, inner)
  local wrapper = workdir .. "/luanc-wrapper"
  T.writefile(wrapper, string.format(
    "#!/bin/sh\n# variant: %s\n%s\nst=$?\n[ $st -eq 0 ] && echo x >> \"$COUNTER\"\nexit $st\n",
    variant, inner or (T.shquote(ecli) .. " \"$@\"")))
  T.run("chmod +x " .. T.shquote(wrapper))
  return wrapper
end

-- One run of the host.  `variant` changes the wrapper (same path, new
-- content: a compiler change without a name change); `bin` bypasses the
-- wrapper (no invocation count); `runtime`/`cache`/`inner`/`timeout`
-- select the rest of the environment.  Returns exit code, output,
-- stderr and the number of successful compilations (when counted).
local function run_host(tag, opts)
  opts = opts or {}
  local counter = workdir .. "/counter-" .. tag
  T.run("rm -f " .. T.shquote(counter))
  local bin = opts.bin or write_wrapper(opts.variant or "base", opts.inner)
  local env = string.format("LUANC_BIN=%s LUANC_RUNTIME_DIR=%s LUANC_DYNCACHE=%s COUNTER=%s ",
    T.shquote(bin), T.shquote(opts.runtime or runtime), T.shquote(opts.cache or (workdir .. "/cache")),
    T.shquote(counter))
  local code, out, err = T.capture(nolua .. env .. (opts.timeout and T.timeout_prefix(opts.timeout) or tmo)
    .. T.shquote(opts.exe or ehost),
    workdir .. "/" .. tag .. ".out", workdir .. "/" .. tag .. ".err", workdir .. "/" .. tag .. ".code")
  return code, out, err, count_marks(T.readfile(counter))
end

local function refout()
  local _, out = T.capture(string.format("%s %s", ref, T.shquote(host)),
    workdir .. "/ref.out", workdir .. "/ref.err", workdir .. "/ref.code")
  return out
end

-- Every published module has a checksum next to it.
local function pairs_valid(cache)
  for _, so in ipairs(files_under(cache)) do
    if so:match("%.so$") then
      local h = T.readfile(cache .. "/" .. so:gsub("^%./", ""):gsub("%.so$", ".hash"))
      if not h then return false, so .. " has no checksum" end
    end
  end
  return true
end

if buildok then
  local expected = refout()
  local cache = workdir .. "/cache"

  -- Baseline and warm reuse.
  local c1, o1, _, n1 = run_host("cold")
  local c2, o2, _, n2 = run_host("warm")
  if c1 == "0" and o1 == expected and n1 == 2 then
    ok("cold run compiles both chunks")
  else
    fail("cold run", string.format("exit %s output %q invocations %d", T.exit_label(c1), o1, n1))
  end
  if c2 == "0" and o2 == expected and n2 == 0 then
    ok("warm run reuses the cache")
  else
    fail("warm run", string.format("exit %s invocations %d", T.exit_label(c2), n2))
  end

  -- A compiler whose content changed at the same path invalidates the
  -- cache.  Direct LUANC_BIN: the binary is extended (same name, new
  -- bytes); new cache entries prove the identity changed.
  local before = so_count(cache)
  T.run("cp " .. T.shquote(ecli) .. " " .. T.shquote(ecli .. ".orig"))
  T.run("printf '\\n# changed\\n' >> " .. T.shquote(ecli))
  local c3, o3 = run_host("compiler-changed", { bin = ecli })
  local after = so_count(cache)
  if c3 == "0" and o3 == expected and after == before + 2 then
    ok("changed compiler content invalidates the cache")
  else
    fail("compiler content", string.format("exit %s new entries %d", T.exit_label(c3), after - before))
  end
  local _, _, _, n4 = run_host("compiler-changed-warm")
  if n4 == 0 then ok("... and the new identity is cached")
  else fail("compiler content warm", "expected 0 compilations, got " .. n4) end
  T.run("mv " .. T.shquote(ecli .. ".orig") .. " " .. T.shquote(ecli))

  -- Corrupted module and missing checksum.  Its own cache, populated by a
  -- cold run, so the corrupted entry is one the next run really loads.
  local ccache = workdir .. "/cache-corrupt"
  local first
  do
    local _, _, _, ncold = run_host("corrupt-cold", { cache = ccache })
    if ncold ~= 2 then fail("corrupt", "cold run expected 2 compilations, got " .. tostring(ncold)) end
    for _, f in ipairs(files_under(ccache)) do
      if not first and f:match("%.so$") then first = ccache .. "/" .. f:gsub("^%./", "") end
    end
  end
  if first then
    local f = assert(io.open(first, "r+b"))
    f:seek("set", 64)
    f:write("X")
    f:close()
    local _, _, _, n5 = run_host("corrupt", { cache = ccache })
    if n5 == 1 then ok("corrupted module rejected and rebuilt once")
    else fail("corrupt", "expected 1 compilation, got " .. n5) end
    T.run("rm -f " .. T.shquote(first:gsub("%.so$", ".hash")))
    local _, _, _, n6 = run_host("no-hash", { cache = ccache })
    if n6 == 1 then ok("module without checksum rejected and rebuilt")
    else fail("no hash", "expected 1 compilation, got " .. n6) end
  else
    fail("corrupt", "no cached module found")
  end

  -- Interrupted compilation: the host is killed while the compiler is
  -- starting.  The orphaned compiler may still finish publishing (publish
  -- is atomic); what must hold is that the cache never ends with a module
  -- without its checksum, and that the next runs work.
  -- Its own cache: the orphaned compiler may publish late, and it must not
  -- disturb the counts of the other cases.
  local icache = workdir .. "/cache-interrupted"
  local c7 = run_host("interrupted", {
    cache = icache,
    inner = "sleep 2; " .. T.shquote(ecli) .. " \"$@\"",
    timeout = 1,
  })
  if c7 == "124" or T.killed(c7) then ok("interrupted compilation is killed")
  else fail("interrupted", "expected the run to be killed, exit " .. T.exit_label(c7)) end
  local prev = -1
  for _ = 1, 20 do
    local now = #files_under(icache)
    if now == prev then break end
    prev = now
    os.execute("sleep 1")
  end
  local c8, o8 = run_host("after-interrupt", { cache = icache })
  if c8 == "0" and o8 == expected then ok("... and the next run works")
  else fail("after interrupt", string.format("exit %s", T.exit_label(c8))) end
  local _, _, _, n8b = run_host("after-interrupt-warm", { cache = icache })
  if n8b == 0 then ok("... and the cache is consistent afterwards")
  else fail("after interrupt warm", "expected 0 compilations, got " .. n8b) end

  -- Concurrent compilations of the same chunks into one cold cache.
  local concache = workdir .. "/cache-concurrent"
  local wrapper = write_wrapper("base")
  local launches = {}
  for i = 1, 4 do
    launches[#launches + 1] = string.format(
      "%s LUANC_BIN=%s LUANC_RUNTIME_DIR=%s LUANC_DYNCACHE=%s %s > %s 2> %s; echo $? > %s",
      nolua, T.shquote(wrapper), T.shquote(runtime), T.shquote(concache), T.shquote(ehost),
      T.shquote(workdir .. "/conc-" .. i .. ".out"), T.shquote(workdir .. "/conc-" .. i .. ".err"),
      T.shquote(workdir .. "/conc-" .. i .. ".code"))
  end
  T.run(table.concat(launches, " & ") .. " & wait")
  local concok = true
  for i = 1, 4 do
    local code = (T.readfile(workdir .. "/conc-" .. i .. ".code") or ""):gsub("%s+$", "")
    local out = T.readfile(workdir .. "/conc-" .. i .. ".out")
    if code ~= "0" or out ~= expected then
      concok = false
      fail("concurrent", string.format("process %d: exit %s output %q", i, T.exit_label(code), out))
    end
  end
  if concok then ok("concurrent builds all succeed") end
  local validc, whyc = pairs_valid(concache)
  if validc then ok("... and every published module has its checksum")
  else fail("concurrent", whyc) end
  local _, _, _, n9 = run_host("concurrent-warm", { cache = concache })
  if n9 == 0 then ok("... and the cache is reusable afterwards")
  else fail("concurrent warm", "expected 0 compilations, got " .. n9) end

  -- An insecure cache directory (group/world writable) must be refused.
  local shared = workdir .. "/shared-cache"
  T.run("mkdir -p " .. T.shquote(shared) .. " && chmod 777 " .. T.shquote(shared))
  local c10, o10 = run_host("insecure", { cache = shared })
  if c10 == "0" and (o10 or ""):find("not private", 1, true) then
    ok("insecure cache directory refused")
  else
    fail("insecure cache", string.format("exit %s output %q", T.exit_label(c10), o10 or ""))
  end
  T.run("chmod 700 " .. T.shquote(shared))

  -- A path with spaces and quotes in the cache location.
  local spaced = workdir .. "/cache with space's"
  local c11, o11, _, n11 = run_host("spaced", { cache = spaced })
  if c11 == "0" and o11 == expected and n11 == 2 then ok("cache path with spaces and quotes")
  else fail("spaced cache", string.format("exit %s invocations %d", T.exit_label(c11), n11)) end

  -- Runtime mismatch: the host carries runtime A, the compiler builds
  -- with a modified runtime B (a cold cache forces the compilation).  The
  -- module is rejected with a clear error, never loaded into an
  -- incompatible host.
  local runtimeB = workdir .. "/runtime-b"
  T.run("cp -a " .. T.shquote(runtime) .. " " .. T.shquote(runtimeB))
  T.run("printf '\\n/* cache test marker */\\n' >> " .. T.shquote(runtimeB .. "/luanc_rt.h"))
  local c12, o12, _, n12 = run_host("runtime-mismatch", {
    cache = workdir .. "/cache-runtime-mismatch",
    inner = string.format("LUANC_RUNTIME_DIR=%s %s \"$@\"", T.shquote(runtimeB), T.shquote(ecli)),
  })
  if c12 == "0" and (o12 or ""):find("different LuaNC runtime", 1, true) and n12 == 2 then
    ok("runtime mismatch rejected with a clear error")
  else
    fail("runtime mismatch", string.format("exit %s invocations %d output %q", T.exit_label(c12), n12, o12 or ""))
  end

  -- The reverse direction: a host compiled with runtime B must reject a
  -- module built by a compiler using runtime A (the runtime signature is
  -- checked against the host's own, not against the compiler's argv).
  local ehostB = workdir .. "/host-runtime-b"
  T.run(string.format("LUANC_RUNTIME_DIR=%s %s %s compile %s --aot=dynamic -O1 -o %s",
    T.shquote(runtimeB), T.shquote(refexe), T.shquote(cli), T.shquote(host), T.shquote(ehostB)))
  local c12b, o12b, _, n12b = run_host("runtime-mismatch-reverse", {
    cache = workdir .. "/cache-runtime-mismatch-rev",
    exe = ehostB,
  })
  if c12b == "0" and (o12b or ""):find("different LuaNC runtime", 1, true) and n12b == 2 then
    ok("reverse runtime mismatch rejected with a clear error")
  else
    fail("reverse runtime mismatch", string.format("exit %s invocations %d output %q",
      T.exit_label(c12b), n12b, o12b or ""))
  end

  -- ABI mismatch: an interpreted CLI from a copied tree with a different
  -- ABI constant (no rebuild needed).  The ABI is checked before loading.
  local abiroot = workdir .. "/abi-tree"
  T.run("mkdir -p " .. T.shquote(abiroot))
  T.run("cp -a " .. T.shquote(here .. "/..") .. "/src " .. T.shquote(abiroot .. "/src"))
  T.run("mkdir -p " .. T.shquote(abiroot .. "/tools") .. " && cp " .. T.shquote(cli) .. " " .. T.shquote(abiroot .. "/tools/luanc.lua"))
  T.run("sed -i 's/luanc-dynamic-6/luanc-dynamic-x/' " .. T.shquote(abiroot .. "/src/luanc/backend/c/emit.lua"))
  local c13, o13, _, n13 = run_host("abi-mismatch", {
    cache = workdir .. "/cache-abi-mismatch",
    inner = string.format("%s %s \"$@\"", T.shquote(refexe), T.shquote(abiroot .. "/tools/luanc.lua")),
  })
  if c13 == "0" and (o13 or ""):find("incompatible native module ABI", 1, true) and n13 == 2 then
    ok("ABI mismatch rejected with a clear error")
  else
    fail("ABI mismatch", string.format("exit %s invocations %d output %q", T.exit_label(c13), n13, o13 or ""))
  end
end

local keep = false
for _, a in ipairs(arg or {}) do if a == "--keep" then keep = true end end
if not keep then T.run("rm -rf " .. T.shquote(workdir)) end
io.write(string.format("\n%d passed, %d failed\n", passed, failed))
os.exit(failed == 0 and 0 or 1)
