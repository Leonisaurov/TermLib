-- G10.4/G11.3: build the TermLib applications natively with LuaNC and run
-- each one under a real PTY.
--
--   lua5.4 tools/g10_native_apps.lua [--only name] [--keep]
--
-- Compilation alone is not a result: every application is spawned on a PTY,
-- must draw something, receives Ctrl-Q and must exit (a hung TUI fails).
-- Studio's full interaction remains covered by tests/studio_e2e.py on the
-- interpreted tree; this is the native smoke run of all six.

local script = arg and arg[0] or ""
local here = script:match("^(.*)[/\\][^/\\]*$") or "."
local pwd = io.popen("pwd"):read("*l")
if not here:match("^/") then here = (pwd or ".") .. "/" .. here end
local root = here:gsub("[/\\]tools$", "")
if root == here then root = "." end
package.path = here .. "/?.lua;" .. root .. "/compiler/tests/?.lua;" .. package.path

local native_apps = require("native_apps")
local T = require("support")

local only
for index = 1, #arg do
  if arg[index] == "--only" then only = arg[index + 1] end
end

local outdir = root .. "/build/native/apps"
assert(T.run("mkdir -p " .. T.shquote(outdir)), "cannot create " .. outdir)

-- PTY smoke: spawn the binary on a pseudo terminal, require output, send
-- Ctrl-Q and require it to exit.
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
for _, app in ipairs(native_apps.APPS) do
  if not only or app.name == only then
    print("== " .. app.name)
    local path, err = native_apps.compile(root, outdir, app)
    if not path then
      failures = failures + 1
      print("FAIL compile " .. app.name .. ": " .. tostring(err))
    else
      local cwd = outdir .. "/" .. app.name .. "-run"
      T.run("mkdir -p " .. T.shquote(cwd))
      if app.name == "studio" then
        T.writefile(cwd .. "/xmake.lua", 'target("demo")\n set_kind("phony")\n')
      end
      local okrun = T.run("python3 " .. T.shquote(helper) .. " " .. T.shquote(path)
        .. " 2 " .. T.shquote(cwd) .. " > " .. T.shquote(outdir .. "/" .. app.name .. ".pty.log"))
      if okrun then
        print(string.format("PASS %-10s compiled and ran on a PTY (%s)", app.name, path))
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
