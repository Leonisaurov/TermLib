-- LuaMake natively (G5.2): the build tool itself compiled by LuaNC in
-- dynamic mode, loading xmake.lua, includes and project modules it does not
-- know at its own compile time.  Every build scenario runs twice - once with
-- the native LuaMake (and the native LuaNC CLI, no Lua interpreter in PATH)
-- and once with the reference LuaMake on PUC Lua - and compares exit codes,
-- normalized output, produced files and the behavior of the produced
-- programs.
--
-- The LuaMake revision is a vendored snapshot pinned by commit
-- (tests/vendor/LUAMAKE_PROVENANCE.md): the main checkout belongs to the
-- TermLib agent and its uncommitted work must never leak into this test.
--
-- Linux only for now (the dynamic loader is Linux-validated).
--
-- usage: lua5.4 compiler/tests/run_luamake_tests.lua [--keep]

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
  print("LuaMake native test skipped on this platform (" .. tostring(system) .. "); Linux is the validated one")
  os.exit(0)
end

local srcdir = here .. "/../src"
local runtime = srcdir .. "/luanc/backend/c/runtime"
local cli = here .. "/../tools/luanc.lua"
local vendor = here .. "/vendor"
local fixtures = here .. "/luamake/projects"
local ref = os.getenv("LUA") or "lua5.4"

local function read_module(name)
  local rel = name:gsub("%.", "/")
  for _, root in ipairs({ srcdir, vendor }) do
    for _, cand in ipairs({ root .. "/" .. rel .. ".lua", root .. "/" .. rel .. "/init.lua" }) do
      local src = T.readfile(cand)
      if src then return src, "@" .. cand end
    end
  end
  return nil
end

local base = os.getenv("TMPDIR") or "/tmp"
local workdir = string.format("%s/luanc-luamake-%d-%d", base:gsub("/$", ""), os.time(), math.random(1, 1000000))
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

-- The LuaMake host driver, shared verbatim by the reference run and the
-- native build (the native one resolves the requires statically).
local hostsrc = string.format([[
local root = %q
if package.path then
  package.path = root .. "/?.lua;" .. root .. "/?/init.lua;" .. package.path
end
local ok, err = pcall(function() return require("luamake.init").run(arg) end)
if not ok then io.stderr:write("luamake: ", tostring(err), "\n"); os.exit(1) end
]], vendor)
local host = workdir .. "/luamake_host.lua"
T.writefile(host, hostsrc)

-- Build helper: compiles a source file with the compiler under test.
local function build(source, chunkname, output, mode)
  local result = driver.compile_project(source, chunkname, {
    emit = "exe", output = output, optimize = 1, mode = mode,
    read_module = read_module,
    backend = function(lowered, o) return backend.compile(lowered, o) end,
  })
  assert(result.stage == "exe", "no executable from " .. chunkname)
end

-- 1. The native LuaNC CLI (G5.1): the toolchain the loader invokes at run
--    time must not be an interpreter.
local ecli = workdir .. "/luanc-native"
local okcli, clierr = pcall(build, assert(T.readfile(cli)), "@" .. cli, ecli)
if not okcli then
  fail("build-native-cli", tostring(clierr):gsub("\n.*$", ""))
end

-- 2. LuaMake itself, compiled by LuaNC in dynamic mode.
local eluamake = workdir .. "/luamake-native"
local oklm, lmerr = pcall(function()
  build(hostsrc, "@" .. host, eluamake, "dynamic")
end)
if not oklm then
  fail("build-native-luamake", tostring(lmerr):gsub("\n.*$", ""))
end

-- 3. Failing interpreter shims: during the native runs no Lua interpreter
--    may be invoked, not even indirectly.
local shimdir = workdir .. "/no-lua"
T.run("mkdir -p " .. T.shquote(shimdir))
for _, n in ipairs({ "lua", "lua5.1", "lua5.2", "lua5.3", "lua5.4", "lua5.5", "luajit" }) do
  T.writefile(shimdir .. "/" .. n,
    "#!/bin/sh\necho \"a Lua interpreter was invoked: $0\" >&2\nexit 99\n")
  T.run("chmod +x " .. T.shquote(shimdir .. "/" .. n))
end

local cache = workdir .. "/cache"
local envprefix = string.format(
  "PATH=%s:\"$PATH\" LUANC_BIN=%s LUANC_RUNTIME_DIR=%s LUANC_DYNCACHE=%s ",
  T.shquote(shimdir), T.shquote(ecli), T.shquote(runtime), T.shquote(cache))

local function sh_escape(s)
  return (s:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0"))
end

-- Files under dir (relative, sorted); empty list when the dir is absent.
local function files_under(dir)
  local p = io.popen("cd " .. T.shquote(dir) .. " 2>/dev/null && find . -type f | sort")
  local list = {}
  if p then
    for line in p:lines() do list[#list + 1] = line end
    p:close()
  end
  return list
end

local function cachecount()
  return #files_under(cache)
end

local function run_case(case)
  local nat, rf = workdir .. "/" .. case.name .. "/native", workdir .. "/" .. case.name .. "/ref"
  T.run("mkdir -p " .. T.shquote(nat) .. " " .. T.shquote(rf))
  T.run(string.format("cp -a %s/. %s/", T.shquote(fixtures .. "/" .. case.project), T.shquote(nat)))
  T.run(string.format("cp -a %s/. %s/", T.shquote(fixtures .. "/" .. case.project), T.shquote(rf)))
  local tmo = T.timeout_prefix(120)
  local results = { native = {}, ref = {} }
  local function norm(text, projdir)
    text = text or ""
    text = text:gsub(sh_escape(projdir), "<proj>")
    text = text:gsub(sh_escape(workdir), "<work>")
    return text
  end
  local function execute(side, cmd, index, projdir)
    local args = {}
    for i, a in ipairs(cmd) do
      args[i] = a == "%PREFIX%" and (workdir .. "/" .. case.name .. "/" .. side .. "-prefix") or a
    end
    local joined = {}
    for _, a in ipairs(args) do joined[#joined + 1] = T.shquote(a) end
    local prefix = side == "native" and envprefix or ""
    local exe = side == "native" and T.shquote(eluamake) or (ref .. " " .. T.shquote(host))
    local tag = string.format("%s-%02d", side, index)
    local code, out, err = T.capture("cd " .. T.shquote(projdir) .. " && " .. prefix .. tmo .. exe .. " " .. table.concat(joined, " "),
      workdir .. "/" .. case.name .. "/" .. tag .. ".out",
      workdir .. "/" .. case.name .. "/" .. tag .. ".err",
      workdir .. "/" .. case.name .. "/" .. tag .. ".code")
    results[side][index] = { cmd = args, code = code, out = norm(out, projdir), err = norm(err, projdir) }
  end
  for i, cmd in ipairs(case.cmds) do
    execute("ref", cmd, i, rf)
    execute("native", cmd, i, nat)
  end
  -- Compare every step: exit code, stdout and stderr (paths normalized).
  local bad = nil
  for i, cmd in ipairs(case.cmds) do
    local a, b = results.ref[i], results.native[i]
    local label = table.concat(cmd, " ")
    if a.code ~= b.code then
      bad = string.format("'%s': exit %s (reference) vs %s (native)", label, T.exit_label(a.code), T.exit_label(b.code))
    elseif a.out ~= b.out then
      bad = string.format("'%s': stdout differs: %q vs %q", label, a.out:sub(1, 200), b.out:sub(1, 200))
    elseif a.err ~= b.err then
      bad = string.format("'%s': stderr differs: %q vs %q", label, a.err:sub(1, 200), b.err:sub(1, 200))
    end
    if bad then break end
  end
  if bad then
    fail(case.name, bad)
    return
  end
  -- Produced files (build tree and install prefix), by relative path.
  local function tree(dir)
    local t = {}
    for _, f in ipairs(files_under(dir .. "/build")) do t[#t + 1] = "build" .. f end
    for _, f in ipairs(files_under(dir .. "-prefix")) do t[#t + 1] = "prefix" .. f end
    return table.concat(t, "\n")
  end
  local tn, tr = tree(nat), tree(rf)
  if tn ~= tr then
    fail(case.name, "produced files differ:\n  reference:\n" .. tr .. "\n  native:\n" .. tn)
    return
  end
  -- The produced programs must behave the same.
  for _, prog in ipairs(case.programs or {}) do
    local c1, o1 = T.capture(T.shquote(nat .. "/" .. prog), workdir .. "/p1.out", workdir .. "/p1.err", workdir .. "/p1.code")
    local c2, o2 = T.capture(T.shquote(rf .. "/" .. prog), workdir .. "/p2.out", workdir .. "/p2.err", workdir .. "/p2.code")
    if c1 ~= c2 or o1 ~= o2 then
      fail(case.name, string.format("%s: exit %s/%s output %q/%q",
        prog, T.exit_label(c1), T.exit_label(c2), o1 or "", o2 or ""))
      return
    end
  end
  ok(case.name)
end

if okcli and oklm then
  local before = cachecount()
  run_case({
    name = "cproject-build",
    project = "cproject",
    cmds = { { "build" }, { "build" }, { "list" }, { "graph" }, { "run", "app" },
             { "install", "%PREFIX%" }, { "uninstall", "%PREFIX%" }, { "clean" }, { "build" } },
    programs = { "build/bin/app" },
  })
  local after = cachecount()
  if after >= before and after > 0 then
    ok("dynamic cache populated (" .. after .. " files)")
  else
    fail("dynamic cache", "no cached module after the build")
  end
  -- A second full pass must not compile anything new: the cache is warm.
  run_case({
    name = "cproject-warm",
    project = "cproject",
    cmds = { { "build" } },
    programs = { "build/bin/app" },
  })
  if cachecount() == after then
    ok("warm run reuses the cache (no new modules)")
  else
    fail("warm run", string.format("cache grew %d -> %d", after, cachecount()))
  end
end

local keep = false
for _, a in ipairs(arg or {}) do if a == "--keep" then keep = true end end
if not keep then T.run("rm -rf " .. T.shquote(workdir)) end
io.write(string.format("\n%d passed, %d failed\n", passed, failed))
os.exit(failed == 0 and 0 or 1)
