-- Interop test runner.
--
-- Builds the three interop examples with the real compiler pipeline and
-- runs them:
--   hello_native : the SDK example (userdata, buffers, closures, refs, pcall)
--   apitest      : one check per implemented C API area
--   lfs          : the authentic LuaFileSystem 1.9.0 test suite
-- Optional GC stress is applied to the hello example.  Sanitizer builds are
-- a CI job (LUANC_INTEROP_SANITIZE), because they are much slower.
--
-- usage: lua5.4 compiler/interop/tests/run_interop_tests.lua [--keep]

local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
package.path = here .. "/?.lua;" ..
  here .. "/../../src/?.lua;" .. here .. "/../../src/?/init.lua;" ..
  here .. "/../../tests/?.lua;" .. package.path

local driver = require("luanc.driver")
local T = require("support")

-- This runner lives two levels below compiler/src (interop/tests), while the
-- runtime directory heuristic expects one.  Point it explicitly.
require("luanc.backend.c.emit").runtime_dir =
  here .. "/../../src/luanc/backend/c/runtime"

local keep = false
for _, a in ipairs(arg or {}) do if a == "--keep" then keep = true end end

local base = os.getenv("LUANC_INTEROP_TMP")
if not base then
  local f = io.open("/data/home/Develop/.tmp", "r")
  if f then f:close(); base = "/data/home/Develop/.tmp" end
end
base = base or os.getenv("TMPDIR") or "/tmp"
local work = string.format("%s/luanc-interop-%d", base:gsub("/+$", ""), os.time())
assert(T.run("mkdir -p " .. T.shquote(work)))

local passed, failed = 0, 0
local function report(name, ok, why)
  if ok then
    passed = passed + 1
    io.write("ok   ", name, "\n")
  else
    failed = failed + 1
    io.write("FAIL ", name, ": ", tostring(why), "\n")
  end
end

-- A sanitizer failure must carry the report itself, not just its name: the
-- CI log is the only place where it can be read.
local function sanit_detail(err)
  local kind = T.sanitizer_report(err)
  if not kind then return nil end
  local text = tostring(err)
  local at = text:find(kind, 1, true)
  return kind .. ": " .. (at and text:sub(at) or text):sub(1, 1200)
end

local root = here .. "/.."
-- Prefix used to run the produced executable (cross-compilation in CI:
-- LUANC_RUNNER="qemu-aarch64 -L /usr/aarch64-linux-gnu").
local runner = os.getenv("LUANC_RUNNER") or ""
if runner ~= "" then runner = runner .. " " end
local function build(rel, out)
  local manifest = root .. "/examples/" .. rel .. "/luanc.project.lua"
  local ok, res = pcall(driver.compile_manifest, manifest, {
    loader = load,
    output = work .. "/" .. out,
    cache = false,
  })
  if not ok then return nil, tostring(res) end
  return res.path
end

local function run(exe, args, env, cwd, seconds)
  local cmd = ""
  if env then
    for k, v in pairs(env) do cmd = cmd .. k .. "=" .. T.shquote(v) .. " " end
  end
  cmd = cmd .. T.timeout_prefix(seconds or T.timeout_seconds()) .. runner .. T.shquote(exe)
  for _, a in ipairs(args or {}) do cmd = cmd .. " " .. T.shquote(a) end
  if cwd then cmd = "cd " .. T.shquote(cwd) .. " && " .. cmd end
  local outpath = work .. "/out.txt"
  local errpath = work .. "/err.txt"
  local codepath = work .. "/code.txt"
  local code, out, err = T.capture(cmd, outpath, errpath, codepath)
  os.remove(outpath); os.remove(errpath); os.remove(codepath)
  return code, out, err
end

-- 1. SDK example -------------------------------------------------------
do
  local exe, err = build("hello_native", "hello_native")
  if not exe then
    report("hello_native builds", false, err)
  else
    report("hello_native builds", true)
    local code, out, err = run(exe)
    local sanit = sanit_detail(err)
    local expected = {
      "counter%(10%)",
      "add 5:%s+15",
      "add %-2:%s+13",
      "join:%s+a%-b%-c",
      "protect ok:%s+true%s+fine",
      "protect err:%s+false.*boom",
      "closure:%s+42%s+43%s+44",
      "ref:%s+7",
      "ref is gone:%s+true",
      "ident:%s+true",
      "typeof counter:%s+userdata",
      "counter%(13%) finalized",
      "after gc",
    }
    local missing
    for _, pat in ipairs(expected) do
      if not out:find(pat) then missing = pat; break end
    end
    report("hello_native runs", code == "0" and not sanit and not missing,
      sanit or missing or ("exit " .. T.exit_label(code)))
  end
end

-- 2. SDK API self-test -------------------------------------------------
do
  local exe, err = build("apitest", "apitest")
  if not exe then
    report("apitest builds", false, err)
  else
    report("apitest builds", true)
    local code, out, err = run(exe)
    local sanit = sanit_detail(err)
    report("apitest checks", code == "0" and out:match("ok%s*$") ~= nil and not sanit,
      sanit or (out .. (err or "")))
  end
end

-- 2b. C++ module: exception conversion and C++ object lifetime ----------
do
  local exe, err = build("cpptest", "cpptest")
  if not exe then
    report("cpptest builds", false, err)
  else
    report("cpptest builds", true)
    local code, out, err = run(exe)
    local sanit = sanit_detail(err)
    report("cpptest checks", code == "0" and out:match("cpp ok%s*$") ~= nil and not sanit,
      sanit or (out .. (err or "")))
  end
end

-- 3. Authentic LuaFileSystem suite -------------------------------------
do
  local exe, err = build("lfs", "lfs_test")
  if not exe then
    report("lfs builds", false, err)
  else
    report("lfs builds", true)
    local dir = work .. "/lfs"
    assert(T.run("mkdir -p " .. T.shquote(dir)))
    -- Under sanitizers this run is slow; the default 20 s is for plain builds.
    local code, out, err = run(exe, nil, nil, dir, math.max(180, T.timeout_seconds()))
    local sanit = sanit_detail(err)
    report("lfs suite", code == "0" and out:find("Ok!", 1, true) ~= nil and not sanit,
      sanit or (out .. (err or "")))
  end
end

-- 3. Host embedding (engine owns the state) ---------------------------
do
  local cc = os.getenv("CC") or "cc"
  local rt = here .. "/../../src/luanc/backend/c/runtime"
  local sdk = here .. "/../include"
  local exe = work .. "/host_test"
  local sources = table.concat({
    T.shquote(here .. "/host_test.c"),
    T.shquote(root .. "/examples/hello_native/hello.c"),
    T.shquote(here .. "/../src/lnc_api.c"),
    T.shquote(here .. "/../src/lnc_aux.c"),
    T.shquote(rt .. "/luanc_rt.c"),
    T.shquote(rt .. "/luanc_lib.c"),
    T.shquote(rt .. "/luanc_co.c"),
    T.shquote(rt .. "/luanc_pattern.c"),
  }, " ")
  local ok = T.run(string.format("%s -O1 -DLNC_INTEROP=1 -I%s -I%s %s -lm -o %s",
    cc, T.shquote(sdk), T.shquote(rt), sources, T.shquote(exe)))
  if not ok then
    report("host embedding compiles", false, "cc failed")
  else
    report("host embedding compiles", true)
    local code, out, err = run(exe)
    local sanit = sanit_detail(err)
    report("host embedding runs", code == "0" and out:find("host ok", 1, true) ~= nil and not sanit,
      sanit or (out .. (err or "")))
  end
end

-- 4. Declarative C bindings --------------------------------------------
do
  local exe, err = build("bindings", "bindings")
  if not exe then
    report("bindings builds", false, err)
  else
    report("bindings builds", true)
    local code, out, err2 = run(exe)
    local sanit = sanit_detail(err2)
    report("bindings match math", code == "0" and out:find("bindings ok", 1, true) ~= nil and not sanit,
      sanit or (out .. (err2 or "")))
  end
end

-- The native CLI: needed by the suites that compile chunks at run time
-- (Native Dynamic).  Built once and shared by those tests.
local cli_path, cli_err
local function native_cli()
  if cli_path or cli_err then return cli_path, cli_err end
  local backend = require("luanc.backend.c")
  local srcroot = here .. "/../../src"
  local function read_luanc_module(name)
    local rel = name:gsub("%.", "/")
    for _, cand in ipairs({ srcroot .. "/" .. rel .. ".lua",
                            srcroot .. "/" .. rel .. "/init.lua" }) do
      local f = io.open(cand, "rb")
      if f then local d = f:read("*a"); f:close(); return d, "@" .. cand end
    end
    return nil
  end
  local cli_src = T.readfile(root .. "/../tools/luanc.lua")
  local ecli = work .. "/luanc-native"
  local okcli, clierr = pcall(driver.compile_project, cli_src, "@cli", {
    emit = "exe", output = ecli, optimize = 1, read_module = read_luanc_module,
    backend = function(lowered, o) return backend.compile(lowered, o) end,
  })
  if okcli then cli_path = ecli else cli_err = tostring(clierr) end
  return cli_path, cli_err
end

-- The runtime spawns LUANC_BIN itself (system()) when a chunk needs dynamic
-- compilation.  Under an emulator the host cannot execute the guest binary
-- directly, so the CLI becomes a wrapper that goes through the same runner
-- as the tests.
local cli_wrapper
local function native_cli_bin()
  local ecli, err = native_cli()
  if not ecli or runner == "" then return ecli, err end
  if not cli_wrapper then
    cli_wrapper = work .. "/luanc-native-run"
    T.writefile(cli_wrapper, "#!/bin/sh\nexec " .. runner .. T.shquote(ecli) .. ' "$@"\n')
    assert(T.run("chmod +x " .. T.shquote(cli_wrapper)))
  end
  return cli_wrapper
end

-- 5. Authentic LPeg suite (dynamic mode: one assertion compiles a chunk) --
do
  local ecli, clierr = native_cli()
  local exe, err = nil, clierr
  if ecli then exe, err = build("lpeg", "lpeg_test") end
  if not exe then
    report("lpeg builds", false, err)
  else
    report("lpeg builds", true)
    local runtime = here .. "/../../src/luanc/backend/c/runtime"
    local compiler_bin = native_cli_bin()
    local lpeg_env = {
      LUANC_BIN = compiler_bin,
      LUANC_RUNTIME_DIR = runtime,
      LUANC_DYNCACHE = work .. "/dyncache",
      -- The LPeg suite is long; keep it out of an outer GC-stress run
      -- (the SDK and LuaFileSystem tests already cover stress).
      LUANC_GCSTRESS = "",
    }
    -- The suite spawns the native CLI; LeakSanitizer would report the
    -- short-lived tool, not a leak of this test.  Memory errors stay on.
    if os.getenv("ASAN_OPTIONS") then lpeg_env.ASAN_OPTIONS = "detect_leaks=0" end
    local code, out, err2 = run(exe, nil, lpeg_env, nil, 600)
    local sanit = sanit_detail(err2)
    report("lpeg authentic suite", code == "0" and not sanit,
      sanit or (("exit " .. T.exit_label(code)) .. " " .. tostring(err2):sub(-300)))
  end
end

-- 5b. Authentic LuaSocket: TCP loopback, binary payloads, timeouts,
-- UDP and name resolution ------------------------------------------------
do
  local exe, err = build("luasocket", "luasocket_test")
  if not exe then
    report("luasocket builds", false, err)
  else
    report("luasocket builds", true)
    -- LuaSocket casts its send/recv functions to the generic pointer types
    -- (a benign ABI cast in unmodified vendor code): clang's
    -- -fsanitize=function flags it, so that one file is suppressed.  The
    -- reason lives next to the vendor source (ubsan.supp).
    local ubsan = os.getenv("UBSAN_OPTIONS") or ""
    if not ubsan:find("suppressions=", 1, true) then
      if ubsan ~= "" and ubsan:sub(-1) ~= ":" then ubsan = ubsan .. ":" end
      ubsan = ubsan .. "suppressions=" .. root .. "/vendor/luasocket/ubsan.supp"
    end
    local code, out, err2 = run(exe, nil, { UBSAN_OPTIONS = ubsan }, nil, 120)
    local sanit = sanit_detail(err2)
    report("luasocket tcp/udp/timeout", code == "0" and out:find("luasocket ok", 1, true) ~= nil and not sanit,
      sanit or (("exit " .. T.exit_label(code)) .. " " .. tostring(err2):sub(-300)))
  end
end

-- 5c. Authentic pure-Lua libraries: serpent (serialization) and lume,
-- whose own 262-case suite runs unmodified.  lume's suite calls load (its
-- dostring test), so it runs in dynamic mode with the native CLI.
do
  local exe, err = build("serpent", "serpent_test")
  if not exe then
    report("serpent builds", false, err)
  else
    report("serpent builds", true)
    local code, out, err2 = run(exe, nil, nil, nil, 120)
    local sanit = sanit_detail(err2)
    report("serpent suite", code == "0" and out:find("serpent ok", 1, true) ~= nil and not sanit,
      sanit or (("exit " .. T.exit_label(code)) .. " " .. tostring(out):sub(-300) .. tostring(err2):sub(-300)))
  end
end
do
  local exe, err = build("lume", "lume_test")
  local ecli, clierr = native_cli_bin()
  if not exe then
    report("lume builds", false, err)
  elseif not ecli then
    report("lume suite", false, "the native CLI did not build: " .. tostring(clierr))
  else
    report("lume builds", true)
    local runtime = here .. "/../../src/luanc/backend/c/runtime"
    local code, out, err2 = run(exe, nil, {
      LUANC_BIN = ecli, LUANC_RUNTIME_DIR = runtime,
      LUANC_DYNCACHE = work .. "/dyncache-lume",
    }, nil, 180)
    local sanit = sanit_detail(err2)
    report("lume suite", code == "0" and out:find("0 Failed", 1, true) ~= nil and not sanit,
      sanit or (("exit " .. T.exit_label(code)) .. " " .. tostring(out):sub(-200) .. tostring(err2):sub(-200)))
  end
end

-- 5d. GC-stress regression: debug.getinfo builds a table of fresh strings --
do
  local exe, err = build("gcstress", "gcstress")
  if not exe then
    report("gcstress builds", false, err)
  else
    report("gcstress builds", true)
    local code, out, err2 = run(exe, nil, nil, nil, 120)
    local sanit = sanit_detail(err2)
    report("getinfo under GC stress", code == "0" and out:find("gcstress ok", 1, true) ~= nil and not sanit,
      sanit or (("exit " .. T.exit_label(code)) .. " " .. tostring(out):sub(-200) .. tostring(err2):sub(-200)))
  end
end

-- 6. GC stress on the SDK example --------------------------------------
do
  local exe = work .. "/hello_native"
  local f = io.open(exe, "r")
  if f then
    f:close()
    local code, out, err = run(exe, nil, { LUANC_GCSTRESS = "100" })
    local sanit = sanit_detail(err)
    report("hello_native GC stress", code == "0" and not sanit,
      sanit or ("exit " .. T.exit_label(code)))
  end
end

-- 7. Native package format (manifest, integrity, deterministic archive) --
do
  local nativepack = dofile(root .. "/tools/nativepack.lua")
  local pkgwork = work .. "/pkg"
  assert(T.run("mkdir -p " .. T.shquote(pkgwork)))
  local cc = os.getenv("CC") or "cc"
  local src = root .. "/examples/hello_native/hello.c"
  local obj = pkgwork .. "/hello.o"
  local lib = pkgwork .. "/libhello.a"
  local ok1 = T.run(string.format("%s -c -O1 -DLNC_INTEROP=1 -I%s %s -o %s",
    cc, T.shquote(root .. "/include"), T.shquote(src), T.shquote(obj)))
  local ok2 = ok1 and T.run(string.format("ar rcs %s %s", T.shquote(lib), T.shquote(obj)))
  if not ok2 then
    report("native package artifacts", false, "cc/ar failed")
  else
    local decl = string.format([[
return {
  name = "hello", version = "1.0.0", abi = 1, platform = "test",
  toolchain = { cc = %q, sdk = "0.1.0" },
  dependencies = { "luanc-sdk >= 0.1" },
  headers = { "include/hello.h" },
  static = "lib/libhello.a",
  files = {
    { src = %q, dst = "include/hello.h" },
    { src = %q, dst = "lib/libhello.a" },
  },
}
]], cc, root .. "/include/luanc/lnc.h", lib)
    local declpath = pkgwork .. "/hello.pkg.lua"
    local f = assert(io.open(declpath, "wb")); f:write(decl); f:close()
    local pkg = nativepack.build(declpath, pkgwork .. "/dist")
    local vok, manifest = nativepack.verify(pkg)
    local packed = pkgwork .. "/hello.tar"
    local pok = nativepack.pack(pkg, packed)
    local pf = io.open(packed, "rb"); local psize = pf and pf:seek("end"); if pf then pf:close() end
    report("native package builds and verifies",
      vok and manifest.name == "hello" and #manifest.files == 2 and pok and (psize or 0) > 0,
      tostring(manifest))
    -- Integrity: one changed byte must be detected.
    local artifact = pkg .. "/lib/libhello.a"
    local data = assert(io.open(artifact, "rb")):read("*a")
    local f2 = assert(io.open(artifact, "wb")); f2:write(data .. "x"); f2:close()
    local vok2 = nativepack.verify(pkg)
    report("native package detects corruption", vok2 == false, "verify accepted a modified artifact")
  end
end

if not keep then T.run("rm -rf " .. T.shquote(work)) end
io.write(string.format("\n%d passed, %d failed\n", passed, failed))
os.exit(failed == 0 and 0 or 1)
