#!/usr/bin/env python3
"""Independent PTY audit of the TermLib applications.

Complements tests/pty_test.py (which is reused as the reference behaviour):
this driver keeps the PTY slave open so it can check termios restoration and
reads /proc for CPU use during inactivity, then verifies that input still
works after several read timeouts and that the process exits cleanly.

Runs in CI (quality.yml); it needs build/bin/hello from `luamake build hello`.

    python3 quality/apps/pty_audit.py [--json=PATH] [--md=PATH]
"""

import fcntl
import json
import os
import pty
import select
import struct
import subprocess
import sys
import termios
import time

ROOT = os.path.abspath(os.environ.get("PRODUCT_ROOT")
                       or os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
LUANC_ROOT = os.path.abspath(os.environ.get("LUANC_ROOT")
                             or os.path.join(ROOT, "quality", ".work", "luanc"))


def ref_of(root):
    """Exact commit of a tree, like quality/harness/lab.lua: the pin written
    by setup.sh, else git HEAD, else empty. Never the CI runner's GITHUB_SHA:
    that is the lab commit, not the audited product or compiler."""
    try:
        with open(os.path.join(root, ".quality-ref")) as fh:
            ref = fh.read().strip()
        if ref:
            return ref
    except OSError:
        pass
    try:
        out = subprocess.run(["git", "-C", root, "rev-parse", "HEAD"],
                             capture_output=True, text=True)
        return out.stdout.strip()
    except OSError:
        return ""


def lua_interpreter():
    explicit = os.environ.get("LUA")
    if explicit:
        return explicit
    for candidate in ("lua", "lua5.4", "lua5.3", "luajit"):
        path = subprocess.run(["which", candidate], capture_output=True, text=True).stdout.strip()
        if path:
            return path
    sys.exit("no Lua interpreter found (set LUA)")


LUA = lua_interpreter()
HELLO = [LUA, os.path.join(ROOT, "build", "bin", "hello")]
STUDIO = [LUA, os.path.join(ROOT, "studio", "main.lua")]

checks = []


def check(cid, ok, detail=""):
    checks.append({"id": cid, "ok": bool(ok), "detail": detail})
    print(("PASS " if ok else "FAIL ") + cid.ljust(34) + detail)


class Session:
    def __init__(self, cmd, cols=60, rows=12):
        self.master, self.slave = pty.openpty()
        fcntl.ioctl(self.slave, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))
        self.initial_termios = termios.tcgetattr(self.slave)
        env = dict(os.environ, TERM="xterm-256color", COLUMNS=str(cols), LINES=str(rows))
        self.proc = subprocess.Popen(cmd, stdin=self.slave, stdout=self.slave,
                                    stderr=self.slave, env=env, close_fds=True, cwd=ROOT)
        self.output = b""

    def drain(self, seconds):
        end = time.time() + seconds
        chunk = b""
        while True:
            left = end - time.time()
            if left <= 0:
                break
            r, _, _ = select.select([self.master], [], [], left)
            if not r:
                break
            try:
                data = os.read(self.master, 65536)
            except OSError:
                break
            if not data:
                break
            chunk += data
        self.output += chunk
        return chunk

    def send(self, data):
        os.write(self.master, data)

    def cpu_seconds(self):
        try:
            with open("/proc/%d/stat" % self.proc.pid) as fh:
                parts = fh.read().split()
            return (int(parts[13]) + int(parts[14])) / os.sysconf("SC_CLK_TCK")
        except (FileNotFoundError, ProcessLookupError):
            return None

    def idle_cpu(self, seconds):
        before = self.cpu_seconds()
        self.drain(seconds)
        after = self.cpu_seconds()
        if before is None or after is None:
            return None
        return after - before

    def resize(self, cols, rows):
        fcntl.ioctl(self.master, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))

    def wait_exit(self, timeout):
        try:
            return self.proc.wait(timeout=timeout)
        except subprocess.TimeoutExpired:
            self.proc.kill()
            self.proc.wait()
            return None

    def termios_restored(self):
        try:
            now = termios.tcgetattr(self.slave)
        except termios.error:
            return None
        return now == self.initial_termios

    def close(self):
        try:
            os.close(self.master)
        except OSError:
            pass
        try:
            os.close(self.slave)
        except OSError:
            pass


def audit(app_name, cmd, idle_limit=0.5):
    s = Session(cmd)
    first = s.drain(1.0)
    check(app_name + ".renders", len(first) > 0, "%d bytes" % len(first))

    cpu = s.idle_cpu(2.0)
    if cpu is None:
        check(app_name + ".idle.cpu", False, "process gone while idle")
        s.close()
        return
    check(app_name + ".idle.cpu", cpu < idle_limit,
          "%.2fs CPU in 2s idle (limit %.1f)" % (cpu, idle_limit))

    # Input after several read timeouts: the app must still react.
    s.send(b"\x1b[C")  # right arrow
    reacted = s.drain(1.5)
    check(app_name + ".input.after.timeouts", len(reacted) > 0,
          "%d bytes after idle" % len(reacted))

    # Resize must not kill the app.
    s.resize(40, 8)
    s.drain(1.0)
    alive = s.proc.poll() is None
    check(app_name + ".resize.alive", alive, "poll=%s" % s.proc.poll())

    # Quit and check exit + terminal restoration.
    s.send(b"\x11" if app_name == "studio" else b"\x03")
    code = s.wait_exit(6)
    # Popen.wait() is negative when a signal killed the child: that is not a
    # clean exit even though the process is gone.
    check(app_name + ".clean.exit", code is not None and code >= 0, "exit=%s" % code)
    restored = s.termios_restored()
    check(app_name + ".termios.restored", restored is True, "restored=%s" % restored)
    s.close()


def main():
    opts = {"json": os.path.join(ROOT, "quality", "reports", "pty-audit.json"),
            "md": os.path.join(ROOT, "quality", "reports", "pty-audit.md")}
    for a in sys.argv[1:]:
        if a.startswith("--json="):
            opts["json"] = a[len("--json="):]
        elif a.startswith("--md="):
            opts["md"] = a[len("--md="):]

    if not os.path.exists(HELLO[1]):
        check("hello.built", False, "missing %s (run: luamake build hello)" % HELLO[1])
    else:
        audit("hello", HELLO)
    audit("studio", STUDIO, idle_limit=1.0)

    passed = sum(1 for c in checks if c["ok"])
    summary = {"total": len(checks), "pass": passed, "fail": len(checks) - passed}
    pin = {"product": ref_of(ROOT), "luanc": ref_of(LUANC_ROOT)}
    os.makedirs(os.path.dirname(opts["json"]) or ".", exist_ok=True)
    with open(opts["json"], "w") as fh:
        json.dump({"pin": pin, "summary": summary, "checks": checks}, fh, indent=1)
        fh.write("\n")
    with open(opts["md"], "w") as fh:
        fh.write("# PTY application audit\n\n")
        fh.write("- Pins: product `%s`, LuaNC `%s`\n" % (pin["product"][:7] or "local",
                                                         pin["luanc"][:7] or "local"))
        fh.write("- Result: **%d checks, %d pass, %d fail**\n\n" % (summary["total"], passed, summary["fail"]))
        fh.write("| Status | Check | Detail |\n| --- | --- | --- |\n")
        for c in checks:
            fh.write("| %s | `%s` | %s |\n" % ("PASS" if c["ok"] else "FAIL", c["id"],
                                               c["detail"].replace("|", "\\|")))
    print("\n%d checks, %d pass, %d fail" % (summary["total"], passed, summary["fail"]))
    return 0 if summary["fail"] == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
