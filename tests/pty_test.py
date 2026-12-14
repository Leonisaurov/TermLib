"""Real-PTY integration tests for TermLib.

Runs the hello example inside an actual pseudo-terminal, drives it with
keyboard, mouse and resize events, and checks the rendered output.
Requires Python 3 (test tooling only; the library itself is pure Lua).

    python3 tests/pty_test.py
"""

import fcntl
import os
import pty
import select
import shutil
import struct
import subprocess
import sys
import termios
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def lua_interpreter():
    """An explicit LUA wins, then the usual names (Termux has lua5.4 only)."""
    explicit = os.environ.get("LUA")
    if explicit:
        return explicit
    for candidate in ("lua", "lua5.5", "lua5.4", "lua5.3", "lua5.2", "lua5.1", "luajit"):
        path = shutil.which(candidate)
        if path:
            return path
    sys.exit("no Lua interpreter found (install Lua or set LUA)")


LUA = lua_interpreter()
HELLO = [LUA, os.path.join(ROOT, "build", "bin", "hello")]
STUDIO = [LUA, os.path.join(ROOT, "studio", "main.lua")]


def run_pty(cmd, actions, timeout=8.0, cols=60, rows=12):
    """actions: list of (delay_seconds, callable(master) | bytes)."""
    master, slave = pty.openpty()
    fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))
    env = dict(os.environ, TERM="xterm-256color", COLUMNS=str(cols), LINES=str(rows))
    proc = subprocess.Popen(cmd, stdin=slave, stdout=slave, stderr=slave,
                            env=env, close_fds=True, cwd=ROOT)
    os.close(slave)
    output = b""
    pending = list(actions)
    start = time.time()
    while time.time() - start < timeout:
        ready, _, _ = select.select([master], [], [], 0.05)
        if ready:
            try:
                data = os.read(master, 65536)
            except OSError:
                break
            if not data:
                break
            output += data
        if pending and time.time() - start >= pending[0][0]:
            _, action = pending.pop(0)
            if callable(action):
                action(master)
            else:
                os.write(master, action)
        if proc.poll() is not None:
            time.sleep(0.1)
            while True:
                ready, _, _ = select.select([master], [], [], 0.1)
                if not ready:
                    break
                try:
                    data = os.read(master, 65536)
                except OSError:
                    data = b""
                if not data:
                    break
                output += data
            break
    code = proc.poll()
    if code is None:
        proc.kill()
        proc.wait()
    os.close(master)
    return output, code


def check(name, output, code, expected):
    text = output.decode("utf-8", "replace")
    problems = []
    for needle in expected:
        if needle not in text:
            problems.append("missing %r" % needle)
    if code not in (0, None):
        problems.append("exit code %r" % (code,))
    if "\x1b[?1049h" not in text:
        problems.append("alternate screen was not entered")
    if "\x1b[?1049l" not in text:
        problems.append("alternate screen was not left")
    if problems:
        print("FAIL %s: %s" % (name, ", ".join(problems)))
        return False
    print("PASS %s" % name)
    return True


def main():
    if not os.path.exists(HELLO[1]):
        print("missing %s: run `lua bin/luamake build hello` first" % HELLO[1])
        return 1

    ok = True

    # 1. keyboard: Enter activates the focused button, Ctrl-C quits
    out, code = run_pty(HELLO, [(0.4, b"\r"), (1.2, b"\x03")])
    ok &= check("keyboard activation and Ctrl-C quit", out, code, ["Hello, Lua!"])

    # 2. mouse: click the Quit button (row 9 spans the width in a 60x12 pty)
    out, code = run_pty(HELLO, [(0.6, b"\x1b[<0;30;9M")])
    ok &= check("mouse click on Quit", out, code, [])

    # 3. resize: shrink the window while running, then quit
    def resize(master):
        fcntl.ioctl(master, termios.TIOCSWINSZ, struct.pack("HHHH", 8, 40, 0, 0))

    out, code = run_pty(HELLO, [(0.5, resize), (1.6, b"\x03")])
    ok &= check("resize while running", out, code, ["TermLib"])

    # 4. Studio: open global search (Ctrl-F), search, quit (Ctrl-Q)
    out, code = run_pty(STUDIO, [(1.0, b"\x06"), (1.8, b"termlib"), (2.6, b"\r"),
                                (3.4, b"\x11")], timeout=12)
    ok &= check("studio global search and quit", out, code, ["Global search", "termlib"])

    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
