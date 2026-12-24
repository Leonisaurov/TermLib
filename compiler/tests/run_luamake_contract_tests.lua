-- LuaMake functional contract, native (G6.2).
--
-- Runs the 22-check contract from the main repository (vendored, adapted
-- only in how the CLI is launched) twice: with the reference LuaMake on PUC
-- Lua, and with a LuaMake compiled by LuaNC.  The native run invokes no Lua
-- interpreter: the CLI is a native executable and LUA (used by LuaMake to
-- run Lua targets) is the `luanc-run` launcher of the native CLI.
--
-- Linux only for now.
--
-- usage: lua5.4 compiler/tests/run_luamake_contract_tests.lua [--keep]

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
  print("LuaMake contract test skipped on this platform (" .. tostring(system) .. "); Linux is the validated one")
  os.exit(0)
end

local vendor = here .. "/vendor"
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
local workdir = string.format("%s/luanc-contract-%d-%d", base:gsub("/$", ""), os.time(), math.random(1, 1000000))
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

local function read_module_from(root)
  return function(name)
    local rel = name:gsub("%.", "/")
    for _, cand in ipairs({ root .. "/" .. rel .. ".lua", root .. "/" .. rel .. "/init.lua" }) do
      local src = T.readfile(cand)
      if src then return src, "@" .. cand end
    end
    return nil
  end
end

-- Failing interpreter shims (see G5.1).
local shimdir = workdir .. "/no-lua"
T.run("mkdir -p " .. T.shquote(shimdir))
for _, n in ipairs({ "lua", "lua5.1", "lua5.2", "lua5.3", "lua5.4", "lua5.5", "luajit" }) do
  T.writefile(shimdir .. "/" .. n,
    "#!/bin/sh\necho \"a Lua interpreter was invoked: $0\" >&2\nexit 99\n")
  T.run("chmod +x " .. T.shquote(shimdir .. "/" .. n))
end

-- One private copy of the vendored tree per run (the contract writes under
-- <root>/build and <root>/bin may be shadowed by a launcher).
local function make_tree(tag)
  local tree = workdir .. "/" .. tag
  T.run("mkdir -p " .. T.shquote(tree))
  T.run(string.format("cp -a %s/. %s/", T.shquote(vendor), T.shquote(tree)))
  T.run(string.format("cp %s %s/tests/luamake_contract.lua",
    T.shquote(here .. "/luamake_contract.lua"), T.shquote(tree)))
  return tree
end

local function contract_summary(out)
  return (out or ""):match("(%d+ passed, %d+ failed)")
end

local function contract_passes(out)
  local list = {}
  for line in (out or ""):gmatch("[^\n]+") do
    if line:match("^PASS ") then list[#list + 1] = line end
  end
  return list
end

-- Reference: the contract on PUC Lua with the reference launcher.
local tree_ref = make_tree("tree-ref")
local cref, oref = T.capture(
  string.format("cd %s && %s tests/luamake_contract.lua", T.shquote(tree_ref), T.shquote(refexe)),
  workdir .. "/ref.out", workdir .. "/ref.err", workdir .. "/ref.code")
if cref == "0" and contract_summary(oref) == "22 passed, 0 failed" then
  ok("reference LuaMake passes the contract (22)")
else
  fail("reference contract", string.format("exit %s: %s", T.exit_label(cref),
    (contract_summary(oref) or (oref or ""):sub(-400))))
end

-- Native: build the CLI, the LuaMake executable and the luanc-run launcher.
local ecli = workdir .. "/luanc-native"
local edyn = workdir .. "/luanc-dynamic"
local eluamake = workdir .. "/luamake-native"
local buildok, builderr = pcall(function()
  local function build(source, chunkname, output, mode, root)
    local r = driver.compile_project(source, chunkname, {
      emit = "exe", output = output, optimize = 1, mode = mode,
      read_module = read_module_from(root),
      backend = function(lowered, o) return backend.compile(lowered, o) end,
    })
    assert(r.stage == "exe", "no executable from " .. chunkname)
  end
  build(assert(T.readfile(here .. "/../tools/luanc.lua")), "@" .. here .. "/../tools/luanc.lua", ecli, nil, here .. "/../src")
  -- The manifest of the AOT scenario is evaluated at run time, which needs
  -- load(): the CLI in dynamic mode (the distribution is built like this).
  build(assert(T.readfile(here .. "/../tools/luanc.lua")), "@" .. here .. "/../tools/luanc.lua", edyn, "dynamic", here .. "/../src")
  local tree = make_tree("tree-native-src")
  local hostsrc = string.format([[
local root = %q
if package.path then
  package.path = root .. "/?.lua;" .. root .. "/?/init.lua;" .. package.path
end
local ok, err = pcall(function() return require("luamake.init").run(arg) end)
if not ok then io.stderr:write("luamake: ", tostring(err), "\n"); os.exit(1) end
]], tree)
  build(hostsrc, "@" .. workdir .. "/luamake_host.lua", eluamake, "dynamic", tree)
end)
if not buildok then
  fail("build-native", tostring(builderr):gsub("\n.*$", ""))
end

-- The launcher: the single-executable form of `luanc run` that LuaMake can
-- quote as one command name (G6.1).
local launcher = workdir .. "/bin/luanc-run"
T.run("mkdir -p " .. T.shquote(workdir .. "/bin"))
T.writefile(launcher, string.format(
  "#!/bin/sh\nexec %s run \"$@\"\n", T.shquote(ecli)))
T.run("chmod +x " .. T.shquote(launcher))

if buildok then
  local tree_nat = make_tree("tree-native")
  local env = string.format(
    "PATH=%s:\"$PATH\" LUANC_CONTRACT_CLI=%s LUA=%s LUANC_BIN=%s LUANC_RUNTIME_DIR=%s LUANC_DYNCACHE=%s ",
    T.shquote(shimdir), T.shquote(eluamake), T.shquote(launcher), T.shquote(ecli),
    T.shquote(here .. "/../src/luanc/backend/c/runtime"), T.shquote(workdir .. "/dyncache"))
  local cnat, onat = T.capture(
    string.format("cd %s && %s%s tests/luamake_contract.lua", T.shquote(tree_nat), env, T.shquote(refexe)),
    workdir .. "/nat.out", workdir .. "/nat.err", workdir .. "/nat.code")
  if cnat == "0" and contract_summary(onat) == "22 passed, 0 failed" then
    ok("native LuaMake passes the contract (22)")
  else
    fail("native contract", string.format("exit %s: %s", T.exit_label(cnat),
      (contract_summary(onat) or (onat or ""):sub(-600))))
  end
  -- The same checks, one by one.
  local pr, pn = contract_passes(oref), contract_passes(onat)
  local same = #pr == #pn
  if same then
    for i = 1, #pr do if pr[i] ~= pn[i] then same = false break end end
  end
  if same and #pr > 0 then ok("the same checks pass in both modes")
  else fail("check parity", string.format("reference %d, native %d", #pr, #pn)) end
end

-- ---------------------------------------------------------------------------
-- Extended scenarios (G7.2)
--
-- Beyond the 22-check contract: the demo package repository of this
-- checkout (a Lua target with transitive packages and a lockfile), an
-- authenticated remote object cache with real object reuse, incremental
-- builds counted by compiler invocations, cancellation of a running target,
-- and ahead-of-time compilation of the application LuaMake produced.
-- Each scenario reports its own failure and never stops the others.
-- ---------------------------------------------------------------------------

if buildok then
  local function ext(tag, fn)
    local ok, err = xpcall(fn, debug.traceback)
    if not ok then fail("scenario " .. tag, tostring(err)) end
  end

  local function ext_capture(cmd, tag)
    -- Braces so the redirects cover a whole `a && b` chain, not just b.
    return T.capture("{ " .. cmd .. "; }", workdir .. "/" .. tag .. ".out",
      workdir .. "/" .. tag .. ".err", workdir .. "/" .. tag .. ".code")
  end

  local function count_compiles(path)
    -- The wrapper logs every invocation and the contents of @response
    -- files.  A compilation of our source mentions a.c and writes an
    -- object with -o; the dependency scan (cc -M) has no -o, the link
    -- step names a.o and the compiler probes their own files.
    local n = 0
    for line in (T.readfile(path) or ""):gmatch("[^\n]+") do
      if line:find("a.c", 1, true) and line:find("%-o%f[%s]") then n = n + 1 end
    end
    return n
  end

  local native_env = string.format(
    "LUANC_BIN=%s LUANC_RUNTIME_DIR=%s LUANC_DYNCACHE=%s ",
    T.shquote(ecli), T.shquote(here .. "/../src/luanc/backend/c/runtime"),
    T.shquote(workdir .. "/dyncache"))

  -- A. The demo repository: a Lua target with transitive packages.
  ext("demo repository", function()
    local repo = here .. "/../../examples/repository"
    local function build(tag, lua, luamake_cmd, extra_env)
      local tree = workdir .. "/demo-" .. tag
      T.run(string.format("cp -a %s %s", T.shquote(repo), T.shquote(tree)))
      local consumer = tree .. "/consumer"
      local code, out, err = ext_capture(string.format(
        "cd %s && %sLUA=%s %s -P %s build",
        T.shquote(consumer), extra_env or "", T.shquote(lua), luamake_cmd,
        T.shquote(consumer)), "demo-" .. tag)
      if code ~= "0" then
        fail("demo repository (" .. tag .. ")", string.format("exit %s: %s",
          T.exit_label(code), ((out or "") .. (err or "")):sub(-700)))
        return nil
      end
      local lock = T.readfile(consumer .. "/luamake.lock") or ""
      local missing = {}
      for _, name in ipairs({ "acme.color", "acme.solar", "acme.gauge" }) do
        if not lock:find(name, 1, true) then missing[#missing + 1] = name end
      end
      if #missing > 0 then
        fail("demo lockfile (" .. tag .. ")", "not resolved: " .. table.concat(missing, ", "))
      else
        ok("demo repository resolves transitive packages and writes the lockfile (" .. tag .. ")")
      end
      local rcode, rout = ext_capture(string.format(
        "cd %s && %sLUA_PATH=%s LUA=%s ./build/bin/demo", T.shquote(consumer),
        extra_env or "", T.shquote(here .. "/../../src/?.lua;" .. here .. "/../../src/?/init.lua;;"),
        T.shquote(lua)), "demo-run-" .. tag)
      if rcode == "0" and rout:find("mixed channel", 1, true) then
        ok("the Lua target built by LuaMake runs (" .. tag .. ")")
      else
        fail("demo run (" .. tag .. ")", string.format("exit %s: %s",
          T.exit_label(rcode), (rout or ""):sub(-500)))
      end
      return consumer, rout
    end
    local _, refout = build("ref", refexe,
      T.shquote(refexe) .. " " .. T.shquote(tree_ref .. "/bin/luamake"), "")
    local nconsumer, natout = build("native", launcher, T.shquote(eluamake), native_env)
    if refout and natout and refout ~= natout then
      fail("demo output parity", "reference and native Lua targets printed differently")
    elseif refout and natout then
      ok("the same Lua target output in both modes")
    end

    -- B. AOT compilation of the application LuaMake managed.  Strict AOT
    --    needs a manifest for TermLib's dynamic widget requires; the
    --    manifest is evaluated by the dynamic CLI, then the app is compiled
    --    strictly and must print exactly what the LuaMake launcher printed.
    if nconsumer and natout then
      local srcs = {}
      local pkgs = io.popen("ls -d " .. T.shquote(nconsumer .. "/.luamake/packages")
        .. "/* " .. T.shquote(nconsumer .. "/.luamake/packages") .. "/*/src 2>/dev/null")
      if pkgs then
        for line in pkgs:lines() do srcs[#srcs + 1] = line end
        pkgs:close()
      end
      local mods = {}
      local list = io.popen("find " .. T.shquote(here .. "/../../src/termlib")
        .. " -name '*.lua' 2>/dev/null")
      if list then
        for line in list:lines() do
          local rel = line:match("src/termlib/(.*)%.lua$")
          if rel then
            local name = "termlib." .. rel:gsub("/", ".")
            mods[#mods + 1] = (name:gsub("%.init$", ""))
          end
        end
        list:close()
      end
      table.sort(mods)
      local manifest = nconsumer .. "/aot.luanc.lua"
      local aot = workdir .. "/demo-aot"
      local lines = { "return {", '  name = "demo-aot",', '  main = "main.lua",', "  roots = {" }
      for _, d in ipairs(srcs) do lines[#lines + 1] = "    " .. string.format("%q", d) .. "," end
      lines[#lines + 1] = "    " .. string.format("%q", here .. "/../../src") .. ","
      lines[#lines + 1] = "  },"
      lines[#lines + 1] = "  modules = {"
      for _, name in ipairs(mods) do lines[#lines + 1] = "    " .. string.format("%q", name) .. "," end
      lines[#lines + 1] = "  },"
      lines[#lines + 1] = "  output = " .. string.format("%q", aot) .. ","
      lines[#lines + 1] = "}"
      T.writefile(manifest, table.concat(lines, "\n") .. "\n")
      local dyn_env = string.format("LUANC_BIN=%s LUANC_RUNTIME_DIR=%s LUANC_DYNCACHE=%s ",
        T.shquote(edyn), T.shquote(here .. "/../src/luanc/backend/c/runtime"),
        T.shquote(workdir .. "/dyncache"))
      local code, out, err = ext_capture(string.format(
        "cd %s && %s%s build %s", T.shquote(nconsumer), dyn_env, T.shquote(edyn),
        T.shquote(manifest)), "demo-aot")
      if code ~= "0" then
        fail("AOT app build", string.format("exit %s: %s", T.exit_label(code),
          ((out or "") .. (err or "")):sub(-700)))
      else
        local rcode, rout = ext_capture(string.format("cd %s && LUA_PATH=%s %s",
          T.shquote(nconsumer),
          T.shquote(here .. "/../../src/?.lua;" .. here .. "/../../src/?/init.lua;;"),
          T.shquote(aot)), "demo-aot-run")
        if rcode == "0" and rout == natout then
          ok("the LuaMake-managed app compiles ahead of time (strict) and prints exactly what the launcher printed")
        else
          fail("AOT app run", string.format("exit %s, output %s the launcher's: %s",
            T.exit_label(rcode), rout == natout and "matches" or "differs from",
            (rout or ""):sub(-500)))
        end
      end
    end
  end)

  -- C. Incremental builds counted by compiler invocations, and the
  -- authenticated remote object cache.
  ext("remote cache", function()
    local proj = workdir .. "/remote-proj"
    T.run("mkdir -p " .. T.shquote(proj .. "/src"))
    T.writefile(proj .. "/xmake.lua", [[
target("app")
  set_kind("binary")
  add_files("src/a.c")
]])
    T.writefile(proj .. "/src/a.c",
      "#include <stdio.h>\nint main(void) { printf(\"remote %d\\n\", 42); return 0; }\n")
    local counter = workdir .. "/cc-count"
    -- Log every invocation with its arguments; only real compilations of
    -- the source are counted later (the linker and compiler probes are not).
    T.writefile(counter, [[#!/bin/sh
printf '%s
' "$*" >> "$CC_COUNT_FILE"
for a in "$@"; do case "$a" in @*) cat "${a#@}" >> "$CC_COUNT_FILE" 2>/dev/null;; esac; done
exec gcc "$@"
]])
    T.run("chmod +x " .. T.shquote(counter))
    local remote = workdir .. "/remote-cache"
    T.run("mkdir -p " .. T.shquote(remote))
    local function build(tag, extra)
      local countfile = workdir .. "/count-" .. tag
      T.run("rm -f " .. T.shquote(countfile))
      local code, out, err = ext_capture(string.format(
        "cd %s && CC=%s CC_COUNT_FILE=%s %s%s -P %s build --objcache %s",
        T.shquote(proj), T.shquote(counter), T.shquote(countfile), native_env,
        T.shquote(eluamake), T.shquote(proj), extra or ""), "remote-" .. tag)
      return code, count_compiles(countfile), (out or "") .. (err or "")
    end
    local code, n1, msg = build("first", "--remote-cache=" .. T.shquote(remote)
      .. " --remote-cache-secret=s3cret")
    if code ~= "0" or n1 == 0 then
      fail("remote cache first build", string.format("exit %s, %d compiler calls: %s",
        T.exit_label(code), n1, msg:sub(-600)))
      return
    end
    local published = io.popen("find " .. T.shquote(remote) .. " -type f 2>/dev/null | wc -l")
    local nfiles = tonumber((published and published:read("*l") or "0")) or 0
    if published then published:close() end
    if nfiles == 0 then
      fail("remote publish", "the remote cache stayed empty after the first build")
    else
      ok(string.format("first build compiles (%d compiler invocations) and publishes %d remote file(s)",
        n1, nfiles))
    end
    -- Drop every local artifact: only the remote can satisfy the rebuild,
    -- so zero compiler calls prove real reuse (a content-based build may
    -- ignore a touched source, so the outputs go too).
    local function reset()
      T.run("cd " .. T.shquote(proj) .. " && rm -rf build .luamake/objcache")
    end
    reset()
    local code2, n2, msg2 = build("second", "--remote-cache=" .. T.shquote(remote)
      .. " --remote-cache-secret=s3cret")
    if code2 == "0" and n2 == 0 then
      ok("a rebuild with an empty local cache reuses objects from the authenticated remote")
    else
      fail("remote reuse", string.format("exit %s, %d compiler calls: %s",
        T.exit_label(code2), n2, msg2:sub(-600)))
    end
    -- Same reset: a local hit would hide whether the remote was rejected.
    reset()
    local code3, n3 = build("forged", "--remote-cache=" .. T.shquote(remote)
      .. " --remote-cache-secret=wrong-secret")
    if code3 == "0" and n3 > 0 then
      ok("a wrong shared secret rejects the remote objects and recompiles")
    else
      fail("remote authenticity", string.format("exit %s, %d compiler calls",
        T.exit_label(code3), n3))
    end
    -- No-op rebuild: not one compiler invocation.
    local code4, n4 = build("noop", "")
    if code4 == "0" and n4 == 0 then
      ok("a no-op rebuild invokes the compiler zero times")
    else
      fail("incremental counts", string.format("exit %s, %d compiler calls",
        T.exit_label(code4), n4))
    end
  end)

  -- D. Cancellation: interrupting a running Lua target leaves nothing behind.
  ext("cancellation", function()
    local proj = workdir .. "/cancel-proj"
    T.run("mkdir -p " .. T.shquote(proj))
    T.writefile(proj .. "/xmake.lua", [[
target("sleeper")
  set_kind("binary")
  add_files("sleeper.lua")
]])
    -- The target waits in Lua rather than through os.execute("sleep 30"):
    -- system() ignores SIGINT in the caller while the child runs, so the
    -- intended interrupt would kill only the sleep and the target would
    -- print "finished" and exit 0.  A busy wait keeps the target's default
    -- signal disposition, so a terminal-like SIGINT to the group ends it.
    T.writefile(proj .. "/sleeper.lua",
      "io.write(\"sleeping\\n\")\nio.flush()\n"
      .. "local t = os.time()\nwhile os.time() - t < 30 do end\n"
      .. "print(\"finished\")\n")
    -- A terminal Ctrl-C signals the whole foreground group, so the test
    -- starts LuaMake in its own session and signals that group: signalling
    -- only the parent would leave the target running by construction.
    local outpath, codepath = workdir .. "/cancel.out", workdir .. "/cancel.code"
    local leftpath = workdir .. "/cancel.left"
    local inner = string.format("cd %s && %sLUA=%s %s -P %s run sleeper",
      T.shquote(proj), native_env, T.shquote(launcher), T.shquote(eluamake),
      T.shquote(proj))
    -- Job control gives the background command its own process group; the
    -- SIGINT then reaches LuaMake and its children, like a terminal Ctrl-C.
    -- bash is explicit: dash has no job control in scripts.
    local script = workdir .. "/cancel.sh"
    T.writefile(script, string.format([[
#!/bin/bash
set -m
( %s ) > %s 2>&1 &
pid=$!
sleep 2
kill -INT -- -$pid
echo $? > %s
wait $pid
echo $? > %s
ps -eo pgid= | grep -cw $pid > %s
]], inner, outpath, workdir .. "/cancel.kill", codepath, leftpath))
    T.run("bash " .. T.shquote(script))
    local code = (T.readfile(codepath) or ""):gsub("%s+$", "")
    local count = tonumber(((T.readfile(leftpath) or "0"):gsub("%s+$", ""))) or 0
    if code ~= "0" and count == 0 then
      ok("interrupting a running target ends it and leaves no process")
    else
      fail("cancellation", string.format("exit %s, %d leftover process(es)",
        T.exit_label(code), count))
    end
  end)
end

local keep = false
for _, a in ipairs(arg or {}) do if a == "--keep" then keep = true end end
if not keep then T.run("rm -rf " .. T.shquote(workdir)) end
io.write(string.format("\n%d passed, %d failed\n", passed, failed))
os.exit(failed == 0 and 0 or 1)
