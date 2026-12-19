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
import unicodedata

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
    """actions: list of (delay_seconds, callable(master) | bytes).

    Returns (output, exit_code, latency): latency is the seconds between the
    last scripted action and process exit (None when it never exited), so a
    UI that blocks on a synchronous task is visible instead of hidden by a
    generous timeout.
    """
    master, slave = pty.openpty()
    fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))
    env = dict(os.environ, TERM="xterm-256color", COLUMNS=str(cols), LINES=str(rows))
    proc = subprocess.Popen(cmd, stdin=slave, stdout=slave, stderr=slave,
                            env=env, close_fds=True, cwd=ROOT)
    os.close(slave)
    output = b""
    pending = list(actions)
    last_action_at = None
    exited_at = None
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
            last_action_at = time.time()
        if proc.poll() is not None:
            exited_at = time.time()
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
    if code is not None and exited_at is None:
        exited_at = time.time()
    if code is None:
        proc.kill()
        proc.wait()
    # Drain what arrived before the kill: a late "leave alternate screen"
    # is still evidence of what the app did and must not be lost.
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
    os.close(master)
    latency = (exited_at - last_action_at) if (exited_at and last_action_at) else None
    return output, code, latency


CSI_PARAMS = "0123456789;:?<=>!\"#$%&'()*+,-./ "


def cell_width(ch):
    """Columns a codepoint occupies (same policy as termlib's default)."""
    if unicodedata.combining(ch) or unicodedata.category(ch) in ("Mn", "Me", "Cf"):
        return 0
    if unicodedata.east_asian_width(ch) in ("W", "F"):
        return 2
    return 1


class Screen:
    """Minimal terminal model: applies the escape sequences the renderer emits.

    The renderer is differential: it writes each changed cell after a cursor
    move, interleaved with updates from other rows. A needle must therefore be
    checked against the reconstructed grid, never against the byte stream with
    the escape sequences removed (stripping accepts fragments that were never
    on screen together, old text that was overwritten, or cells from different
    rows glued together).
    """

    def __init__(self, cols, rows):
        self.cols = cols
        self.rows = rows
        self.grid = [[" "] * cols for _ in range(rows)]
        self.x = 0
        self.y = 0
        self.seen = set()

    def row_text(self, y):
        return "".join(self.grid[y])

    def _scroll(self):
        self.grid.pop(0)
        self.grid.append([" "] * self.cols)

    def _newline(self):
        self.y += 1
        if self.y >= self.rows:
            self.y = self.rows - 1
            self._scroll()

    def _erase(self, y, x1, x2):
        for x in range(max(0, x1), min(self.cols, x2)):
            self.grid[y][x] = " "

    def _put(self, ch, width, watch):
        if width == 0:
            # combining mark: attach it to the preceding cell
            px, py = self.x - 1, self.y
            if px < 0 and py > 0:
                px, py = self.cols - 1, py - 1
            if px >= 0:
                self.grid[py][px] += ch
            return
        if width == 2 and self.x >= self.cols - 1:
            self.x = 0
            self._newline()
        self.grid[self.y][self.x] = ch
        if width == 2 and self.x + 1 < self.cols:
            self.grid[self.y][self.x + 1] = ""
        self.x += width
        if self.x >= self.cols:
            self.x = 0
            self._newline()
        pending = [n for n in watch if n not in self.seen]
        if any(ch in n for n in pending):
            row = self.row_text(self.y)
            for needle in pending:
                if needle in row:
                    self.seen.add(needle)

    def _csi(self, params, final, watch):
        private = params[:1] in "?<=>"
        nums = []
        for part in params.lstrip("?<=>").split(";"):
            try:
                nums.append(int(part) if part else None)
            except ValueError:
                nums.append(None)
        first = nums[0] if nums else None
        n = first or 1
        if private:
            return  # modes (alternate screen, cursor visibility, ...): no grid effect
        if final in "Hf":
            row = nums[0] if len(nums) > 0 and nums[0] else 1
            col = nums[1] if len(nums) > 1 and nums[1] else 1
            self.y = min(self.rows - 1, max(0, row - 1))
            self.x = min(self.cols - 1, max(0, col - 1))
        elif final == "A":
            self.y = max(0, self.y - n)
        elif final == "B":
            self.y = min(self.rows - 1, self.y + n)
        elif final == "C":
            self.x = min(self.cols - 1, self.x + n)
        elif final == "D":
            self.x = max(0, self.x - n)
        elif final == "E":
            self.y = min(self.rows - 1, self.y + n)
            self.x = 0
        elif final == "F":
            self.y = max(0, self.y - n)
            self.x = 0
        elif final == "G":
            self.x = min(self.cols - 1, max(0, n - 1))
        elif final == "d":
            self.y = min(self.rows - 1, max(0, n - 1))
        elif final == "J":
            if first == 2:
                self.grid = [[" "] * self.cols for _ in range(self.rows)]
            elif first == 1:
                for yy in range(self.y):
                    self._erase(yy, 0, self.cols)
                self._erase(self.y, 0, self.x + 1)
            else:
                self._erase(self.y, self.x, self.cols)
                for yy in range(self.y + 1, self.rows):
                    self._erase(yy, 0, self.cols)
        elif final == "K":
            if first == 2:
                self._erase(self.y, 0, self.cols)
            elif first == 1:
                self._erase(self.y, 0, self.x + 1)
            else:
                self._erase(self.y, self.x, self.cols)

    def feed(self, data, watch=()):
        watch = tuple(watch)
        i = 0
        while i < len(data):
            ch = data[i]
            if ch == "\x1b":
                nxt = data[i + 1:i + 2]
                if nxt == "[":
                    j = i + 2
                    while j < len(data) and data[j] in CSI_PARAMS:
                        j += 1
                    if j >= len(data):
                        return
                    self._csi(data[i + 2:j], data[j], watch)
                    i = j + 1
                elif nxt == "]":
                    j = i + 2
                    while j < len(data):
                        if data[j] == "\x07":
                            j += 1
                            break
                        if data[j] == "\x1b" and data[j + 1:j + 2] == "\\":
                            j += 2
                            break
                        j += 1
                    i = j
                else:
                    i += 2
            elif ch == "\r":
                self.x = 0
                i += 1
            elif ch == "\n":
                self._newline()
                i += 1
            elif ch == "\b":
                self.x = max(0, self.x - 1)
                i += 1
            elif ch == "\t":
                self.x = min(self.cols - 1, (self.x // 8 + 1) * 8)
                i += 1
            elif ch < " " or ch == "\x7f":
                i += 1
            else:
                self._put(ch, cell_width(ch), watch)
                i += 1


def screen_missing(output, needles, cols=60, rows=12):
    """Needles never visible as contiguous text on one screen row."""
    screen = Screen(cols, rows)
    screen.feed(output.decode("utf-8", "replace"), needles)
    return [n for n in needles if n not in screen.seen]


def check(name, output, code, expected, cols=60, rows=12):
    text = output.decode("utf-8", "replace")
    problems = []
    for needle in screen_missing(output, expected, cols, rows):
        problems.append("missing %r on screen" % needle)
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
    out, code, _ = run_pty(HELLO, [(0.4, b"\r"), (1.2, b"\x03")])
    ok &= check("keyboard activation and Ctrl-C quit", out, code, ["Hello, Lua!"])

    # 2. mouse: click the Quit button (row 9 spans the width in a 60x12 pty)
    out, code, _ = run_pty(HELLO, [(0.6, b"\x1b[<0;30;9M")])
    ok &= check("mouse click on Quit", out, code, [])

    # 3. resize: shrink the window while running, then quit
    def resize(master):
        fcntl.ioctl(master, termios.TIOCSWINSZ, struct.pack("HHHH", 8, 40, 0, 0))

    out, code, _ = run_pty(HELLO, [(0.5, resize), (1.6, b"\x03")])
    ok &= check("resize while running", out, code, ["TermLib"])

    # 4. Studio: open global search (Ctrl-F), search, quit (Ctrl-Q)
    out, code, latency = run_pty(STUDIO, [(1.0, b"\x06"), (1.8, b"termlib"), (2.6, b"\r"),
                                          (3.4, b"\x11")], timeout=12)
    ok &= check("studio global search and quit", out, code, ["Global search", "termlib"])
    # The global search must not block the UI: quitting during it has to be
    # immediate, not after the project walk (it used to take seconds).
    if latency is not None and latency > 5:
        print("FAIL studio quit latency: %.1fs after Ctrl-Q (blocking UI task?)" % latency)
        ok = False

    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
