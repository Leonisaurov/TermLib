#!/usr/bin/env python3
"""Interactive PTY tests for the TermLib applications (G7.1).

Each application is driven in a real pseudo-terminal twice: through the
reference Lua interpreter and as the LuaNC-compiled executable.  Both runs
follow the same scripted scenario and must satisfy the same facts:

- the expected screen text appears at start: the app really rendered;
- input sent after several expired reads is still processed (the apps poll
  stdin with `stty raw min 0 time 1`, so a timeout is a normal event): the
  text expected after a key appears;
- a terminal resize does not wedge the app: keys sent afterwards are
  still processed (TermLib caches the terminal size, so the interpreted
  apps do not relayout either - the resize must at least stay harmless);
- the quit key ends the process with exit code 0;
- the terminal attributes after the run equal the ones before it: raw
  mode, echo and every other termios flag restored;
- no process of the application's process group survives it.

On top of that, per application: Notes creates and saves a note that is
still there when the app is reopened; Log Viewer and DB Explorer report a
missing file as a controlled error and keep running.

usage: pty_apps.py --app notes [--app files ...] [--native DIR]
                   [--reference] [--lua LUA] [--keep]

--native DIR names the directory where build_apps.py put the executables;
--reference runs the interpreted version (the oracle).  With neither,
nothing runs.  Exit code 0 only when every selected run passes.
"""
import fcntl
import os
import pty
import re
import select
import shutil
import struct
import subprocess
import sys
import tempfile
import termios
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))

CTRL_K = b"\x0b"
CTRL_N = b"\x0e"
CTRL_Q = b"\x11"
CTRL_S = b"\x13"
CTRL_F = b"\x06"
TAB = b"\t"
DOWN = b"\x1b[B"
F2 = b"\x1bOQ"

COLS, ROWS = 100, 30
RESIZE = (120, 32)


def find_lua():
    explicit = os.environ.get("LUA")
    if explicit:
        return explicit
    for candidate in ("lua", "lua5.5", "lua5.4", "lua5.3", "lua5.2", "lua5.1", "luajit"):
        path = shutil.which(candidate)
        if path:
            return path
    sys.exit("pty_apps: no Lua interpreter found (install Lua or set LUA)")


def strip_ansi(data):
    text = data.decode("utf-8", "replace") if isinstance(data, bytes) else data
    text = re.sub(r"\x1b\[[0-9;?<>=]*[A-Za-z~]", "", text)
    text = re.sub(r"\x1b[()][A-Za-z0-9]", "", text)
    return text


def longest_run(text, char="\u2500"):
    best = 0
    for line in text.splitlines():
        run = 0
        for c in line:
            run = run + 1 if c == char else 0
            if run > best:
                best = run
    return best


# Rendered text of every app/mode, for the normalized visual comparison.
RENDERED = {}


def normalized_lines(text, workdir):
    """Stable line multiset: no ANSI, no path or per-run timestamp noise."""
    text = text.replace(workdir, "<WORK>")
    # The PTY stream is a superposition of frames: a redraw can leave a path
    # with a few bytes missing or repeated, so the exact workdir string is not
    # always present. The temp-directory pattern is normalized as well, so a
    # torn write of the same path compares equal to a complete one.
    text = re.sub(re.escape(os.path.dirname(workdir)) + r"/pty-app-[A-Za-z0-9_-]*",
                  "<WORK>", text)
    text = re.sub(r"note-[\d-]+", "note-<TS>", text)
    text = re.sub(r"(<WORK>)/\d+", r"\1", text)  # per-run timing in the status line
    lines = []
    for line in text.splitlines():
        line = " ".join(line.split())
        if line:
            lines.append(line)
    return sorted(lines)


class Run:
    """One application run in a PTY."""

    def __init__(self, cmd, env, cwd):
        self.master, slave = pty.openpty()
        fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", ROWS, COLS, 0, 0))
        self.before = termios.tcgetattr(slave)
        self.hold = os.dup(slave)  # to inspect the attributes after the child exits
        self.proc = subprocess.Popen(cmd, stdin=slave, stdout=slave, stderr=slave,
                                    env=env, cwd=cwd, close_fds=True,
                                    start_new_session=True)
        os.close(slave)
        self.output = b""
        self.problems = []
        self.sent = []

    # -- terminal ---------------------------------------------------------
    def pump(self, seconds):
        end = time.time() + seconds
        while time.time() < end:
            ready, _, _ = select.select([self.master], [], [], 0.05)
            if ready:
                try:
                    piece = os.read(self.master, 65536)
                except OSError:
                    return
                if not piece:
                    return
                self.output += piece

    def wait_text(self, text, timeout=8.0, start=0):
        """True once text appears in the output from byte `start` on."""
        end = time.time() + timeout
        while time.time() < end:
            if text in strip_ansi(self.output[start:]):
                return True
            self.pump(0.1)
        return False

    def send(self, data):
        os.write(self.master, data)
        self.sent.append(data)

    def resize(self, cols, rows):
        fcntl.ioctl(self.master, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))

    # -- scenario ---------------------------------------------------------
    def play(self, scenario, timeout=25.0):
        if not self.wait_text(scenario["start"][0], timeout):
            self.problems.append("start text %r never rendered" % scenario["start"][0])
            return
        for wanted in scenario["start"][1:]:
            if not self.wait_text(wanted):
                self.problems.append("start text %r never rendered" % wanted)

        for step in scenario["steps"]:
            self.pump(step.get("settle", 0.6))  # several read timeouts first
            mark = len(self.output)
            label = step.get("name", "step")
            if "send" in step:
                self.send(step["send"])
            if "resize" in step:
                self.resize(*step["resize"])
            for wanted in step.get("expect", []):
                if not self.wait_text(wanted, start=mark):
                    self.problems.append("%s: %r never appeared" % (label, wanted))
            if step.get("expect_output", True):
                self.pump(0.4)
                if len(self.output) == mark:
                    self.problems.append("%s: no redraw after the event" % label)

        self.send(scenario["quit"])
        end = time.time() + timeout
        while time.time() < end and self.proc.poll() is None:
            self.pump(0.1)
        self.code = self.proc.poll()
        if self.code is None:
            self.problems.append("still running %ds after the quit key" % timeout)
            self.proc.kill()
        self.code = self.proc.wait()
        self.pump(0.3)
        self.after = termios.tcgetattr(self.hold)
        if self.after != self.before:
            self.problems.append("terminal attributes not restored: %r -> %r"
                                 % (self.before[:6], self.after[:6]))
        try:
            os.killpg(self.proc.pid, 0)
            self.problems.append("processes left in the application's group")
        except ProcessLookupError:
            pass
        os.close(self.hold)
        os.close(self.master)

    def text(self):
        return strip_ansi(self.output)


# -- application scenarios ----------------------------------------------------

def notes_scenario(ctx):
    notes_dir = ctx["dir"]
    with open(os.path.join(notes_dir, "a.md"), "w") as handle:
        handle.write("# existing\n")
    unicode_text = "áé漢"
    env = {"NOTES_DIR": notes_dir}
    sc = {
        "main": "apps/notes/main.lua",
        "env": env,
        "start": ["Notes", "a.md"],
        "steps": [
            {"name": "new note", "settle": 0.8, "send": CTRL_N, "expect": ["note-"]},
            # A click inside the editor pane gives it the keyboard focus.
            {"name": "focus editor", "settle": 0.4,
             "send": b"\x1b[<0;60;10M\x1b[<0;60;10m"},
            {"name": "type unicode", "settle": 0.5, "send": unicode_text.encode()},
            # F2 is the theme command: a configuration change that repaints.
            {"name": "theme", "settle": 0.5, "send": F2},
            {"name": "save note", "settle": 0.5, "send": CTRL_S},
            {"name": "resize", "settle": 0.5, "resize": RESIZE, "expect_output": False},
            {"name": "new note after resize", "settle": 0.6, "send": CTRL_N,
             "expect": ["note-"]},
        ],
        "quit": CTRL_Q,
    }

    def after():
        made = sorted(f for f in os.listdir(notes_dir) if f.startswith("note-"))
        problems = []
        # Two notes were created, but their names carry a one-second
        # timestamp: a collision would leave one file, which is not a
        # persistence failure.
        if not made:
            problems.append("no saved note found")
        saved_unicode = False
        for name in made:
            content = open(os.path.join(notes_dir, name)).read()
            if "# New note" not in content:
                problems.append("saved note %s does not contain its template" % name)
            if unicode_text in content:
                saved_unicode = True
        if not saved_unicode:
            problems.append("the unicode input was not saved")
        return problems, made

    sc["after"] = after
    return sc


def notes_reopen(ctx, note):
    return {
        "main": "apps/notes/main.lua",
        "env": {"NOTES_DIR": ctx["dir"]},
        "start": ["Notes", note],
        "steps": [{"name": "resize", "settle": 0.5, "resize": RESIZE,
                   "expect_output": False}],
        "quit": CTRL_Q,
    }


def files_scenario(ctx):
    directory = ctx["dir"]
    os.makedirs(os.path.join(directory, "subdir"))
    for name in ("first.txt", "second.txt"):
        with open(os.path.join(directory, name), "w") as handle:
            handle.write(name + "\n")
    return {
        "main": "examples/filemanager.lua",
        "cwd": directory,
        "start": ["first.txt", "second.txt", "subdir"],
        "steps": [
            {"name": "pane switch", "settle": 0.8, "send": TAB},
            {"name": "move cursor", "settle": 0.4, "send": DOWN},
            {"name": "resize", "settle": 0.4, "resize": RESIZE, "expect_output": False},
            {"name": "key after resize", "settle": 0.6, "send": DOWN},
        ],
        "quit": CTRL_Q,
    }


def monitor_scenario(ctx):
    return {
        "main": "examples/dashboard.lua",
        "start": ["Ctrl-Q quits"],
        "steps": [
            # The dashboard samples /proc periodically: waiting here means
            # several expired reads and at least one refresh.
            {"name": "second sample", "settle": 1.5},
            {"name": "resize", "settle": 0.4, "resize": RESIZE, "expect_output": False},
            {"name": "sample after resize", "settle": 0.8},
        ],
        "quit": b"\x03",
    }


def dbexplorer_scenario(ctx):
    return {
        "main": "apps/dbexplorer/main.lua",
        "args": ["missing.db"],
        "cwd": ctx["dir"],
        "start": ["DB Explorer", "cannot read"],
        "steps": [
            {"name": "filter", "settle": 0.8, "send": CTRL_F},
            {"name": "escape", "settle": 0.4, "send": b"\x1b"},
            {"name": "resize", "settle": 0.4, "resize": RESIZE, "expect_output": False},
            {"name": "filter after resize", "settle": 0.6, "send": CTRL_F},
            {"name": "escape again", "settle": 0.3, "send": b"\x1b"},
        ],
        "quit": CTRL_Q,
    }


def logviewer_scenario(ctx):
    log = os.path.join(ctx["dir"], "sample.log")
    with open(log, "w") as handle:
        handle.write("ERROR one\nWARN two\nINFO three\nERROR four\n")
    return {
        "main": "apps/logviewer/main.lua",
        "args": [log],
        "start": ["Log Viewer", "ERROR one", "E:2"],
        "steps": [
            {"name": "level filter", "settle": 0.8, "send": CTRL_K,
             "expect": ["level: info"]},
            {"name": "resize", "settle": 0.4, "resize": RESIZE, "expect_output": False},
            {"name": "level filter after resize", "settle": 0.6, "send": CTRL_K},
        ],
        "quit": CTRL_Q,
    }


def studio_scenario(ctx):
    return {
        "main": "studio/main.lua",
        "args": [ROOT],
        # The editor draws no product title; the Files panel is its stable
        # first screen marker.
        "start": ["Files"],
        "steps": [
            {"name": "resize", "settle": 0.8, "resize": RESIZE, "expect_output": False},
            {"name": "key after resize", "settle": 0.6, "send": TAB},
        ],
        "quit": CTRL_Q,
    }


SCENARIOS = {
    "notes": notes_scenario,
    "files": files_scenario,
    "monitor": monitor_scenario,
    "dbexplorer": dbexplorer_scenario,
    "logviewer": logviewer_scenario,
    "studio": studio_scenario,
}


# -- driver ------------------------------------------------------------------

def app_command(name, entry, mode, lua, native_dir):
    if mode == "native":
        return [os.path.join(native_dir, name)]
    return [lua, os.path.join(ROOT, entry)]


def run_app(name, mode, lua, native_dir, keep):
    workdir = tempfile.mkdtemp(prefix="pty-app-%s-" % name,
                              dir=os.environ.get("TMPDIR") or None)
    ctx = {"dir": workdir}
    scenario = SCENARIOS[name](ctx)
    env = dict(os.environ, TERM="xterm-256color", COLUMNS=str(COLS), LINES=str(ROWS))
    if mode == "reference":
        env["LUA_PATH"] = "%s/src/?.lua;%s/src/?/init.lua;;" % (ROOT, ROOT)
    env.update(scenario.get("env", {}))
    cwd = scenario.get("cwd", ROOT)
    cmd = app_command(name, scenario["main"], mode, lua, native_dir) + scenario.get("args", [])
    run = Run(cmd, env, cwd)
    try:
        run.play(scenario)
        problems = run.problems
        if "after" in scenario:
            extra, made = scenario["after"]()
            problems += extra
            if made:
                reopen = notes_reopen(ctx, made[0])
                second = Run(cmd, env, cwd)
                second.play(reopen)
                problems += ["reopen: " + p for p in second.problems]
    finally:
        shutil.rmtree(workdir, ignore_errors=True)
    label = "%s (%s)" % (name, mode)
    if name != "monitor":  # the dashboard clock and spinner change every run
        RENDERED.setdefault(name, {})[mode] = normalized_lines(run.text(), workdir)
    if problems:
        print("FAIL " + label + ": " + "; ".join(problems))
        if keep:
            print(run.text()[-2000:])
        return False
    print("ok   " + label + " (rendered, input after timeouts, resize, quit, "
          "terminal restored, no leftover processes)")
    return True


def main():
    argv = sys.argv[1:]
    apps = []
    native_dir = None
    reference = False
    lua = find_lua()
    keep = False
    i = 0
    while i < len(argv):
        a = argv[i]
        if a == "--app":
            i += 1
            apps.append(argv[i])
        elif a == "--native":
            i += 1
            # absolute: some scenarios run the app from another directory
            native_dir = os.path.abspath(argv[i])
        elif a == "--reference":
            reference = True
        elif a == "--lua":
            i += 1
            lua = argv[i]
        elif a == "--keep":
            keep = True
        else:
            sys.exit("pty_apps: unknown option " + a)
        i += 1
    if not apps:
        sys.exit("pty_apps: select at least one --app")
    for name in apps:
        if name not in SCENARIOS:
            sys.exit("pty_apps: unknown app " + name)
    ok = True
    for name in apps:
        if reference:
            ok = run_app(name, "reference", lua, native_dir, keep) and ok
        if native_dir:
            ok = run_app(name, "native", lua, native_dir, keep) and ok
    # Normalized visual equivalence: the same scenario must render the same
    # lines through the reference interpreter and the native executable.
    for name in sorted(RENDERED):
        modes = RENDERED[name]
        if "reference" in modes and "native" in modes:
            if modes["reference"] == modes["native"]:
                print("ok   %s visual equivalence (normalized lines match)" % name)
            else:
                ref_only = [l for l in modes["reference"] if l not in modes["native"]][:5]
                nat_only = [l for l in modes["native"] if l not in modes["reference"]][:5]
                print("FAIL %s visual equivalence: reference-only %r native-only %r"
                      % (name, ref_only, nat_only))
                ok = False
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
