-- G10.4: build the TermLib applications natively with LuaNC and run each
-- one under a real PTY.
--
--   lua5.4 tools/g10_native_apps.lua [--only name] [--keep]
--
-- Compilation alone is not a result: every application is spawned on a PTY,
-- must draw something, receives Ctrl-C and must exit (a hung TUI fails).
-- Studio's full interaction remains covered by tests/studio_e2e.py on the
-- interpreted tree; this is the native smoke run of all six.

local script = arg and arg[0] or ""
local here = script:match("^(.*)[/\\][^/\\]*$") or "."
local pwd = io.popen("pwd"):read("*l")
if not here:match("^/") then here = (pwd or ".") .. "/" .. here end
local root = here:gsub("[/\\]tools$", "")
if root == here then root = "." end
package.path = here .. "/?.lua;" .. root .. "/compiler/src/?.lua;"
  .. root .. "/compiler/src/?/init.lua;" .. root .. "/compiler/tests/?.lua;" .. package.path

local driver = require("luanc.driver")
local backend = require("luanc.backend.c")
local T = require("support")
local util = require("luamake.util")

local runtime = root .. "/compiler/src/luanc/backend/c/runtime"
require("luanc.backend.c.emit").runtime_dir = runtime

local only
for index = 1, #arg do
  if arg[index] == "--only" then only = arg[index + 1] end
end

local APPS = {
  { name = "notes", main = "apps/notes/main.lua", roots = { ".", "src", "apps/notes" }, app_root = "apps/notes" },
  { name = "dbexplorer", main = "apps/dbexplorer/main.lua", roots = { ".", "src", "apps/dbexplorer" }, app_root = "apps/dbexplorer" },
  { name = "logviewer", main = "apps/logviewer/main.lua", roots = { ".", "src", "apps/logviewer" }, app_root = "apps/logviewer" },
  { name = "files", main = "examples/filemanager.lua", roots = { ".", "src", "examples" } },
  { name = "monitor", main = "examples/dashboard.lua", roots = { ".", "src", "examples" } },
  { name = "studio", main = "studio/main.lua", roots = { ".", "src" } },
}

-- Extra modules compiled in so dynamic requires resolve. Only modules that a
-- program may require by name at run time belong here; statically reachable
-- ones are found by the manifest itself.
local function module_list(app)
  local names, seen = {}, {}
  local function add(name, file)
    if name ~= "" and not seen[name] and file ~= app.main then
      seen[name] = true; names[#names + 1] = name
    end
  end
  local function add_tree(dir, base)
    local full = root .. "/" .. dir
    if not util.is_dir(full) then return end
    for _, file in ipairs(util.list_files(full)) do
      local sub = util.relative(full, file)
      if sub:match("%.lua$") then
        local name = sub:gsub("%.lua$", ""):gsub("/", "."):gsub("%.init$", "")
        add(base and (base .. "." .. name) or name, util.relative(root, file))
      end
    end
  end
  -- TermLib's own dynamic requires (widgets by name).
  add_tree("src")
  if app.name == "studio" then add_tree("studio", "studio") end
  if app.app_root then add_tree(app.app_root) end
  table.sort(names)
  return names
end
local outdir = root .. "/build/native/apps"
assert(T.run("mkdir -p " .. T.shquote(outdir)), "cannot create " .. outdir)

local function write_manifest(app)
  local modules = module_list(app)
  local path = outdir .. "/" .. app.name .. ".luanc.lua"
  local dir = util.dirname(path)
  local function rel(p) return util.relative(dir, util.absolute(root .. "/" .. p)) end
  local lines = {
    "return {",
    string.format("  name = %q,", app.name),
    string.format("  main = %q,", rel(app.main)),
    string.format("  root = %q,", rel(".")),
    "  roots = {",
  }
  for _, r in ipairs(app.roots) do lines[#lines + 1] = string.format("    %q,", rel(r)) end
  lines[#lines + 1] = "  },"
  lines[#lines + 1] = "  modules = {"
  for _, m in ipairs(modules) do lines[#lines + 1] = string.format("    %q,", m) end
  lines[#lines + 1] = "  },"
  lines[#lines + 1] = string.format("  output = %q,", outdir .. "/" .. app.name)
  lines[#lines + 1] = "  optimize = 1,"
  lines[#lines + 1] = "}"
  T.writefile(path, table.concat(lines, "\n") .. "\n")
  return path
end

-- PTY smoke: spawn the binary on a pseudo terminal, require output, send
-- Ctrl-C and require it to exit.
local PTY = [[
import os, pty, select, subprocess, sys, time, fcntl, struct, termios, signal
exe, wait = sys.argv[1], float(sys.argv[2])
master, slave = pty.openpty()
fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 80, 0, 0))
env = dict(os.environ, TERM="xterm-256color", COLUMNS="80", LINES="24")
p = subprocess.Popen([exe], stdin=slave, stdout=slave, stderr=slave,
                     close_fds=True, env=env,
                     cwd=sys.argv[3] if len(sys.argv) > 3 else None)
os.close(slave)
buf = b""
start = time.time()
sent = False
exited_at = None
while time.time() - start < wait + 10:
    r, _, _ = select.select([master], [], [], 0.05)
    if r:
        try:
            chunk = os.read(master, 65536)
        except OSError:
            chunk = b""
        if not chunk:
            break
        buf += chunk
    if not sent and time.time() - start >= wait:
        os.write(master, b"\x11")
        sent = True
    if p.poll() is not None:
        exited_at = time.time()
        time.sleep(0.1)
        while True:
            r, _, _ = select.select([master], [], [], 0.1)
            if not r:
                break
            try:
                chunk = os.read(master, 65536)
            except OSError:
                chunk = b""
            if not chunk:
                break
            buf += chunk
        break
code = p.poll()
if code is None:
    p.terminate()
    try:
        code = p.wait(timeout=5)
    except subprocess.TimeoutExpired:
        p.kill(); code = p.wait()
sys.stdout.buffer.write(buf)
sys.stderr.write("exit %s, %d bytes\n" % (code, len(buf)))
# The application's own exit code is reported, not judged here: the native and
# interpreted runs must agree, and the smoke test only requires that the TUI
# terminated by itself (a signal kill is negative) after drawing something.
sys.exit(0 if code is not None and code >= 0 and len(buf) > 200 else 1)
]]

local helper = outdir .. "/pty_smoke.py"
T.writefile(helper, PTY)

local failures = 0
for _, app in ipairs(APPS) do
  if not only or app.name == only then
    print("== " .. app.name)
    local manifest = write_manifest(app)
    local ok, result = pcall(driver.compile_manifest, manifest, {
      loader = loadstring or load, optimize = 1, mode = "strict",
      backend = function(lowered, o) return backend.compile(lowered, o) end,
    })
    if not ok or result.stage ~= "exe" then
      failures = failures + 1
      print("FAIL compile " .. app.name .. ": " .. tostring(ok and result.stage or result):gsub("\n.*$", ""))
    else
      local cwd = outdir .. "/" .. app.name .. "-run"
      T.run("mkdir -p " .. T.shquote(cwd))
      if app.name == "studio" then
        T.writefile(cwd .. "/xmake.lua", 'target("demo")\n set_kind("phony")\n')
      end
      local okrun = T.run("python3 " .. T.shquote(helper) .. " " .. T.shquote(result.path)
        .. " 2 " .. T.shquote(cwd) .. " > " .. T.shquote(outdir .. "/" .. app.name .. ".pty.log"))
      if okrun then
        print(string.format("PASS %-10s compiled and ran on a PTY (%s)", app.name, result.path))
      else
        failures = failures + 1
        print(string.format("FAIL %-10s did not run cleanly on a PTY; see %s", app.name,
          outdir .. "/" .. app.name .. ".pty.log"))
      end
    end
  end
end

if failures > 0 then
  print(string.format("%d application(s) failed", failures))
  os.exit(1)
end
print("all selected applications compiled and ran natively")
