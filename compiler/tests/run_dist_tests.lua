-- Installable distribution (G5.9).
--
-- Builds the distribution tarball, installs it into a clean prefix outside
-- the checkout, and verifies from there - with no Lua interpreter in PATH
-- and no LUANC_RUNTIME_DIR - that it compiles programs and projects,
-- loads code dynamically, reuses the dynamic cache, rebuilds its own CLI,
-- drives a native LuaMake, and uninstalls through its manifest.
--
-- Linux only for now.
--
-- usage: lua5.4 compiler/tests/run_dist_tests.lua [--keep]
--        LUANC_DIST=<tarball> reuses an already built distribution.

local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
if here:sub(1, 1) ~= "/" then
  local pwd = io.popen("pwd"):read("*l")
  here = (pwd or ".") .. "/" .. here
end
package.path = here .. "/?.lua;" .. here .. "/../src/?.lua;" .. here .. "/../src/?/init.lua;" .. package.path

local driver = require("luanc.driver")
local T = require("support")

local uname = io.popen("uname -s 2>/dev/null")
local system = uname and uname:read("*l") or nil
if uname then uname:close() end
if system ~= "Linux" then
  print("Distribution test skipped on this platform (" .. tostring(system) .. "); Linux is the validated one")
  os.exit(0)
end

local compiler = here .. "/.."
local vendor = here .. "/vendor"
local fixture = here .. "/luamake/projects/cproject"
local ref = os.getenv("LUA") or "lua5.4"
local refexe = ref
do
  local p = io.popen("command -v " .. T.shquote(ref) .. " 2>/dev/null")
  if p then
    local line = p:read("*l")
    p:close()
    if line and #line > 0 then refexe = line end
  end
end

local base = os.getenv("TMPDIR") or "/tmp"
local workdir = string.format("%s/luanc-dist-test-%d-%d", base:gsub("/$", ""), os.time(), math.random(1, 1000000))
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

local tmo = T.timeout_prefix(300)
local prefix = workdir .. "/prefix"

-- Failing interpreter shims: everything after the installation must run
-- without a Lua interpreter.  The installed bin directory is in PATH, as it
-- is for an installed toolchain (dynamic loads need to find the compiler).
local shimdir = workdir .. "/no-lua"
T.run("mkdir -p " .. T.shquote(shimdir))
for _, n in ipairs({ "lua", "lua5.1", "lua5.2", "lua5.3", "lua5.4", "lua5.5", "luajit" }) do
  T.writefile(shimdir .. "/" .. n,
    "#!/bin/sh\necho \"a Lua interpreter was invoked: $0\" >&2\nexit 99\n")
  T.run("chmod +x " .. T.shquote(shimdir .. "/" .. n))
end
local nolua = "PATH=" .. T.shquote(shimdir) .. ":" .. T.shquote(prefix .. "/bin") .. ":\"$PATH\" "
local noenv = "env -u LUANC_RUNTIME_DIR -u LUANC_DYNCACHE -u LUANC_BIN "

-- Environment for a command that must run natively, without any LuaNC
-- variable from this session.  Must start a command, not follow `cd`.
local function innative(cmd)
  return nolua .. noenv .. tmo .. cmd
end

local function capture(tag, cmd)
  return T.capture(cmd, workdir .. "/" .. tag .. ".out",
    workdir .. "/" .. tag .. ".err", workdir .. "/" .. tag .. ".code")
end

local function readout(tag)
  return T.readfile(workdir .. "/" .. tag .. ".out")
end

-- 1. Build the distribution (or reuse one).
local tarball = os.getenv("LUANC_DIST")
if not tarball then
  local out = workdir .. "/dist"
  local code, _, err = capture("dist", string.format("%s%s %s --out %s --stage %s",
    tmo, T.shquote(refexe), T.shquote(compiler .. "/tools/dist.lua"),
    T.shquote(out), T.shquote(workdir .. "/stage")))
  if code ~= "0" then
    fail("build-distribution", (err or ""):gsub("\n", " | "))
  else
    local p = io.popen("ls " .. T.shquote(out) .. "/*.tar.gz 2>/dev/null | head -1")
    if p then tarball = p:read("*l"); p:close() end
  end
end

local installed = tarball and tarball ~= ""
if installed then
  ok("distribution tarball built")
  T.run("mkdir -p " .. T.shquote(prefix))
  if not T.run(string.format("tar -xzf %s -C %s", T.shquote(tarball), T.shquote(prefix))) then
    fail("extract", "tar failed")
    installed = false
  else
    ok("installs by extracting into a clean prefix")
  end
end

if installed then
  local luanc = prefix .. "/bin/luanc"

  -- 2. Integrity of the installed tree.
  local c0 = capture("checksums", "cd " .. T.shquote(prefix) .. " && sha256sum -c share/luanc/SHA256SUMS > /dev/null")
  if c0 == "0" then ok("checksums verify") else fail("checksums", "sha256sum -c failed") end

  -- 3. The CLI runs without an interpreter and without LUANC_RUNTIME_DIR.
  local c1, o1, e1 = capture("version", innative(T.shquote(luanc) .. " version"))
  if c1 == "0" and (o1 or ""):find("luanc " .. driver.VERSION, 1, true) then
    ok("installed CLI reports its version")
  else
    fail("version", string.format("exit %s output %q stderr %q", T.exit_label(c1), o1 or "", e1 or ""))
  end

  -- 4. Compile a standalone program and compare its output with the
  --    reference interpreter.
  local hello = prefix .. "/share/luanc/examples/hello.lua"
  local chello, _, ehello = capture("hello-build",
    innative(T.shquote(luanc) .. " compile " .. T.shquote(hello) .. " -o " .. T.shquote(workdir .. "/hello")))
  capture("hello-run", T.shquote(workdir .. "/hello"))
  capture("hello-ref", T.shquote(refexe) .. " " .. T.shquote(hello))
  if chello == "0" and readout("hello-run") == readout("hello-ref") then
    ok("compiles and runs a standalone program")
  else
    fail("standalone", string.format("build exit %s output %q/%q %s",
      T.exit_label(chello), readout("hello-run") or "", readout("hello-ref") or "",
      (ehello or ""):gsub("\n", " | ")))
  end

  -- 5. Compile a project through its manifest.
  local proj = workdir .. "/project"
  T.run("mkdir -p " .. T.shquote(proj))
  T.writefile(proj .. "/main.lua", 'local util = require("util")\nprint(util.greet("dist"))\n')
  T.writefile(proj .. "/util.lua", 'return { greet = function(n) return "hello " .. n end }\n')
  T.writefile(proj .. "/luanc.project.lua", 'return { name = "dist_app", main = "main.lua" }\n')
  local cproj = capture("project-build", "cd " .. T.shquote(proj) .. " && " ..
    innative(T.shquote(luanc) .. " build luanc.project.lua"))
  capture("project-run", T.shquote(proj .. "/dist_app"))
  capture("project-ref", "cd " .. T.shquote(proj) .. " && " .. T.shquote(refexe) .. " main.lua")
  if cproj == "0" and readout("project-run") == readout("project-ref") then
    ok("compiles a project from its manifest")
  else
    fail("project", string.format("build exit %s output %q/%q", T.exit_label(cproj),
      readout("project-run") or "", readout("project-ref") or ""))
  end

  -- 6. Native Dynamic from the installed tree, with a stable cache.
  local host = workdir .. "/dynhost.lua"
  -- Non-literal chunk: static resolution must not apply, the loader compiles it.
  T.writefile(host, 'local s = "return 6 * 7"\nlocal f = assert(load(s))\nprint(f())\n')
  local chost = capture("dynhost-build", innative(T.shquote(luanc) ..
    " compile " .. T.shquote(host) .. " --aot=dynamic -o " .. T.shquote(workdir .. "/dynhost")))
  local cache = workdir .. "/dyncache"
  local function cachecount()
    local p = io.popen("ls " .. T.shquote(cache) .. " 2>/dev/null | wc -l")
    local n = p and tonumber(p:read("*l")) or 0
    if p then p:close() end
    return n
  end
  local function dynrun(tag)
    return capture(tag, nolua .. noenv .. string.format("LUANC_BIN=%s LUANC_DYNCACHE=%s ",
      T.shquote(luanc), T.shquote(cache)) .. tmo .. T.shquote(workdir .. "/dynhost"))
  end
  local d1, do1 = dynrun("dyn-cold")
  local cached1 = cachecount()
  local d2, do2 = dynrun("dyn-warm")
  local cached2 = cachecount()
  if chost == "0" and d1 == "0" and do1 == "42\n" and d2 == "0" and do2 == "42\n"
    and cached1 > 0 and cached1 == cached2 then
    ok("dynamic loading works and the cache is reused")
  else
    fail("dynamic", string.format("build %s cold %s/%q warm %s/%q cache %d->%d",
      T.exit_label(chost), T.exit_label(d1), do1 or "", T.exit_label(d2), do2 or "", cached1, cached2))
  end

  -- 6b. luanc run: the Lua toolchain entry (LuaMake's Lua targets get
  --     LUA=<luanc> and the same arguments they would pass an interpreter).
  local runscript = workdir .. "/runargs.lua"
  T.writefile(runscript, 'print("arg0", arg[0])\nprint("args", arg[1], arg[2])\nos.exit(3)\n')
  local crun = capture("run-args", innative(T.shquote(luanc) .. " run " .. T.shquote(runscript) .. " one two"))
  local crunref = capture("run-ref", T.shquote(refexe) .. " " .. T.shquote(runscript) .. " one two")
  if crun == "3" and crunref == "3" and readout("run-args") == readout("run-ref") then
    ok("luanc run matches the interpreter (args and exit code)")
  else
    fail("luanc run", string.format("exit %s/%s output %q/%q", T.exit_label(crun), T.exit_label(crunref),
      readout("run-args") or "", readout("run-ref") or ""))
  end
  local cdyn = capture("run-dynamic", innative(T.shquote(luanc) .. " run --aot=dynamic " .. T.shquote(host)))
  if cdyn == "0" and readout("run-dynamic") == "42\n" then
    ok("luanc run --aot=dynamic compiles at run time")
  else
    fail("luanc run dynamic", string.format("exit %s output %q", T.exit_label(cdyn), readout("run-dynamic") or ""))
  end

  -- 7. The installed CLI rebuilds itself from the installed sources.
  local cself = capture("self-build", innative(T.shquote(luanc) ..
    " compile " .. T.shquote(prefix .. "/share/luanc/lib/tools/luanc.lua") ..
    " --root " .. T.shquote(prefix .. "/share/luanc/lib/src") ..
    " -o " .. T.shquote(workdir .. "/cli2")))
  local cself2, oself2 = capture("self-version", innative(T.shquote(workdir .. "/cli2") .. " version"))
  if cself == "0" and cself2 == "0" and (oself2 or ""):find("^luanc ") then
    ok("the installed CLI rebuilds itself")
  else
    fail("self-build", string.format("build %s run %s", T.exit_label(cself), T.exit_label(cself2)))
  end

  -- 8. Native LuaMake driven by the installed CLI.
  do
    local hostsrc = string.format([[
local root = %q
if package.path then
  package.path = root .. "/?.lua;" .. root .. "/?/init.lua;" .. package.path
end
local ok, err = pcall(function() return require("luamake.init").run(arg) end)
if not ok then io.stderr:write("luamake: ", tostring(err), "\n"); os.exit(1) end
]], vendor)
    local lmhost = workdir .. "/luamake_host.lua"
    T.writefile(lmhost, hostsrc)
    local clm = capture("luamake-build", innative(T.shquote(luanc) ..
      " compile " .. T.shquote(lmhost) .. " --root " .. T.shquote(vendor) ..
      " --aot=dynamic -o " .. T.shquote(workdir .. "/luamake")))
    local lmproj = workdir .. "/lmproj"
    T.run("mkdir -p " .. T.shquote(lmproj))
    T.run(string.format("cp -a %s/. %s/", T.shquote(fixture), T.shquote(lmproj)))
    local clmrun = capture("luamake-run", nolua .. noenv .. string.format(
      "LUANC_BIN=%s LUANC_DYNCACHE=%s ", T.shquote(luanc), T.shquote(workdir .. "/lmcache")) ..
      tmo .. T.shquote(workdir .. "/luamake") .. " -P " .. T.shquote(lmproj) .. " build")
    capture("app-run", T.shquote(lmproj .. "/build/bin/app"))
    if clm == "0" and clmrun == "0" and readout("app-run") == "hello from lib\n" then
      ok("native LuaMake builds with the installed CLI")
    else
      fail("luamake", string.format("build %s run %s output %q",
        T.exit_label(clm), T.exit_label(clmrun), readout("app-run") or ""))
    end
  end

  -- 9. Uninstall through the manifest leaves nothing behind.
  T.run(string.format(
    "cd %s && while read -r f; do rm -f \"$f\"; done < share/luanc/MANIFEST && rm -f share/luanc/MANIFEST share/luanc/SHA256SUMS",
    T.shquote(prefix)))
  T.run("find " .. T.shquote(prefix) .. " -type d -empty -delete 2>/dev/null || true")
  local p3 = io.popen("find " .. T.shquote(prefix) .. " -type f 2>/dev/null | wc -l")
  local left = p3 and tonumber(p3:read("*l")) or -1
  if p3 then p3:close() end
  if left == 0 then ok("uninstall removes every installed file")
  else fail("uninstall", left .. " files left") end
end

local keep = false
for _, a in ipairs(arg or {}) do if a == "--keep" then keep = true end end
if not keep then T.run("rm -rf " .. T.shquote(workdir)) end
io.write(string.format("\n%d passed, %d failed\n", passed, failed))
os.exit(failed == 0 and 0 or 1)
