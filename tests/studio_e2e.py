"""Studio end-to-end scenario in a real PTY against a real project.

Creates a throwaway git project, drives the actual Studio UI with real
keystrokes and mouse events, and verifies both what the terminal rendered and
what the editor really wrote to disk. Tooling only (Python); Studio and
TermLib are pure Lua.

    python3 tests/studio_e2e.py
    STUDIO_CMD=build/apps/studio python3 tests/studio_e2e.py   # native

The raw PTY transcript is kept in build/studio-e2e.log for inspection.
"""

import os
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, HERE)

from pty_test import LUA  # noqa: E402

# STUDIO_CMD runs the tour against another Studio executable (the LuaNC
# build); by default the source is interpreted by LUA.
STUDIO = (shlex.split(os.environ["STUDIO_CMD"]) if os.environ.get("STUDIO_CMD")
          else [LUA, os.path.join(ROOT, "studio", "main.lua")])

# Key bytes as a terminal sends them.
CTRL_F = b"\x06"
CTRL_G = b"\x07"
CTRL_Q = b"\x11"
CTRL_S = b"\x13"
CTRL_T = b"\x14"
CTRL_U = b"\x15"
CTRL_Z = b"\x1a"
CTRL_SPACE = b"\x00"
ESC = b"\x1b"
ENTER = b"\r"
TAB = b"\t"
F3 = b"\x1bOR"
F4 = b"\x1bOS"
F8 = b"\x1b[19~"
F9 = b"\x1b[20~"
F12 = b"\x1b[24~"


def mouse(x, y, ctrl=False):
    """A full left click (press + release, SGR). The release matters: the
    editor captures the mouse on press and the app releases it on release."""
    button = 16 if ctrl else 0
    return (("\x1b[<%d;%d;%dM" % (button, x, y)).encode()
            + ("\x1b[<%d;%d;%dm" % (button, x, y)).encode())


XMAKE = """\
set_project("e2e")
add_includedirs("src")

target("hello")
    set_kind("binary")
    add_files("src/hello.c", "src/util.c")
    set_outputdir("build/bin")
"""

HELLO_C = """\
#include <stdio.h>
#include <unistd.h>
#include "util.h"

int main(void) {
    int value = add(20, 22);
    printf("hello from e2e %d\\n", value);
    fflush(stdout);
    usleep(1500000);
    return 0;
}
"""

UTIL_H = """\
#ifndef UTIL_H
#define UTIL_H
int add(int a, int b);
#endif
"""

UTIL_C = """\
#include "util.h"
int add(int a, int b) { return a + b; }
"""

MODULE_LUA = """\
local M = {}

function M.greet(name)
  return "hello " .. tostring(name)
end

function M.answer()
  return 42
end

return M
"""


def make_project():
    # The system temporary directory (honours TMPDIR); no developer-specific
    # checkout layout is assumed.
    project = tempfile.mkdtemp(prefix="termlib-studio-e2e-")
    files = {
        "xmake.lua": XMAKE,
        "src/hello.c": HELLO_C,
        "src/util.h": UTIL_H,
        "src/util.c": UTIL_C,
        "src/module.lua": MODULE_LUA,
        "README.md": "# E2E project\n\nA real project driven through the Studio PTY flow.\n",
    }
    for name, data in files.items():
        path = os.path.join(project, name)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w") as handle:
            handle.write(data)
    env = dict(os.environ,
               GIT_AUTHOR_NAME="e2e", GIT_AUTHOR_EMAIL="e2e@example.invalid",
               GIT_COMMITTER_NAME="e2e", GIT_COMMITTER_EMAIL="e2e@example.invalid")
    subprocess.run(["git", "init", "-q", "-b", "main"], cwd=project, check=True)
    subprocess.run(["git", "add", "-A"], cwd=project, check=True, env=env)
    subprocess.run(["git", "commit", "-q", "-m", "initial project"], cwd=project,
                   check=True, env=env)
    with open(os.path.join(project, "README.md"), "a") as handle:
        handle.write("\nchanged after the commit\n")
    with open(os.path.join(project, "scratch.txt"), "w") as handle:
        handle.write("untracked\n")
    return project


def spread_after_esc(stages, gap=0.45):
    """Push stages that come too soon after a payload ending in ESC.

    A lone ESC is only dispatched when the input parser flushes it, one tick
    after it is read; a key sent within that window is parsed as part of an
    escape sequence (ESC + key), so the intended dialog never opens.  The
    delays are absolute, so a delayed stage shifts the ones after it.
    """
    out = []
    last_esc = None
    shift = 0.0
    for delay, name, payload in stages:
        d = delay + shift
        if last_esc is not None and d < last_esc + gap:
            shift += last_esc + gap - d
            d = last_esc + gap
        out.append((d, name, payload))
        sent = payload.get("send") if isinstance(payload, dict) else payload
        if isinstance(sent, bytes) and sent.endswith(b"\x1b"):
            last_esc = d
    return out


def run_stages(cmd, stages, timeout, cols=120, rows=35):
    """Like pty_test.run_pty but records where each named stage starts.

    stages: list of (absolute_delay, name, payload). Each payload is bytes, a
    callable(master), None (a marker), or a table {await = text, send = bytes,
    max = seconds}: it waits until `text` has been rendered (at most `max`
    seconds after its delay) and then sends the bytes.  A stage that fires
    late shifts the ones after it, so absolute delays stay relative to what
    actually happened.  Returns (output bytes, exit code, {name: output
    length at that moment}, {name: wall time}).
    """
    import fcntl
    import pty
    import re
    import select
    import struct
    import termios

    def plain(data):
        return re.sub(r"\x1b\[[0-9;?<>=]*[A-Za-z~]", "", data.decode("utf-8", "replace"))

    master, slave = pty.openpty()
    fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))
    env = dict(os.environ, TERM="xterm-256color", COLUMNS=str(cols), LINES=str(rows))
    proc = subprocess.Popen(cmd, stdin=slave, stdout=slave, stderr=slave,
                            env=env, close_fds=True, cwd=ROOT)
    os.close(slave)
    output = b""
    marks = {}
    times = {}
    pending = list(stages)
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
            _, name, payload = pending[0]
            now = time.time() - start
            entry = payload if isinstance(payload, dict) else None
            if isinstance(payload, tuple) and payload[0] == "wait":
                # Synchronize on the application's own output instead of a
                # fixed delay: proceed as soon as the pattern appears, or give
                # up at the absolute deadline (the checks then report it).
                pattern, limit = payload[1], payload[2]
                text = output.decode("utf-8", "replace")
                if not re.search(pattern, text) and now < limit:
                    pass  # keep reading until the pattern appears
                else:
                    # Keep the original pacing: shift every later stage by the
                    # time spent waiting.
                    waited = now - pending[0][0]
                    pending.pop(0)
                    if waited > 0:
                        for index in range(len(pending)):
                            stage = pending[index]
                            pending[index] = (stage[0] + waited, stage[1], stage[2])
                    marks[name] = len(output)
                    times[name] = now
            else:
                # A stage may wait for text before sending: {"await", "send"}.
                await_text = entry.get("await") if entry else None
                max_wait = entry.get("max", 6.0) if entry else 0.0
                if await_text and await_text not in plain(output) and now < pending[0][0] + max_wait:
                    pass  # keep reading until the dialog is really there
                else:
                    if await_text and await_text not in plain(output):
                        # Never silent: the key is still sent, and the failure
                        # it causes is attributed to this stage.
                        sys.stderr.write("stage %s: %r never appeared in %.1fs\n"
                                         % (name, await_text, max_wait))
                    waited = now - pending[0][0]
                    pending.pop(0)
                    if waited > 0:
                        for index in range(len(pending)):
                            stage = pending[index]
                            pending[index] = (stage[0] + waited, stage[1], stage[2])
                    marks[name] = len(output)
                    times[name] = now
                    action = entry.get("send") if entry else payload
                    if callable(action):
                        action(master)
                    elif action:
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
    return output, code, marks, times


def main():
    project = make_project()
    print("project:", project)
    saved = {}

    def snapshot(name, relative):
        def action(_master):
            with open(os.path.join(project, relative)) as handle:
                saved[name] = handle.read()
        return action

    try:
        # Absolute delays in seconds. The editor page starts at screen row 3
        # and its text at column 34 + gutter, so x=36 is grapheme column 1.
        stages = [
            (1.5, "explorer_src", mouse(6, 4)),
            (2.1, "open_module", mouse(6, 5)),
            # Multi-cursor edit: click line 3, Ctrl+click line 7, type ZZ.
            (4.8, "click_line3", mouse(36, 5)),
            (5.1, "ctrl_click_line7", mouse(36, 9, ctrl=True)),
            (5.4, "multi_type", b"ZZ"),
            (5.5, "save_multi", CTRL_S),
            (5.7, "snap_multi", snapshot("multi_after", "src/module.lua")),
            (5.9, "multi_undo", CTRL_Z),
            (6.05, "multi_undo2", CTRL_Z),
            (6.2, "save_undo", CTRL_S),
            (6.4, "snap_undo", snapshot("multi_undone", "src/module.lua")),
            # Global search and open a result.
            (6.8, "global_search", CTRL_F),
            (7.1, "query", b"answer"),
            (7.5, "run_search", ENTER),
            (8.5, "focus_results", TAB),
            (8.7, "open_result", ENTER),
            # Completion at the end of module.lua.
            (9.5, "ctrl_end", b"\x1b[1;5F"),
            (9.7, "newline", ENTER),
            (9.9, "type_m", b"M."),
            (10.2, "completion", CTRL_SPACE),
            (10.3, "wait_completion", ("wait", r"Completion \(", 25)),
            # The popup may take seconds on a loaded machine: a bounded wait,
            # attributed to this stage if it times out, instead of a fixed one.
            (12.2, "accept_completion", {"await": "Completion (", "send": ENTER, "max": 15.0}),
            (12.4, "save_completion", CTRL_S),
            (12.6, "snap_completion", snapshot("completion", "src/module.lua")),
            (12.8, "close_completion", ESC),
            # Targets and dependency graph.
            (13.0, "targets", CTRL_T),
            (13.8, "close_targets", {"await": "Targets (", "send": ESC}),
            (14.1, "close_targets2", ESC),
            (14.4, "graph", CTRL_G),
            (15.2, "close_graph", {"await": "Dependency graph", "send": ESC}),
            (15.5, "close_graph2", ESC),
            # Open hello.c, break it, build, then fix it and build again.
            (15.9, "open_hello", mouse(8, 4)),
            (16.5, "end_of_file", b"\x1b[1;5F"),
            (16.8, "new_line", ENTER),
            (17.0, "type_error", b"not valid c;"),
            (17.3, "save_broken", CTRL_S),
            (17.5, "snap_broken", snapshot("broken", "src/hello.c")),
            (17.7, "build_broken", F3),
            (17.8, "wait_broken_build", ("wait", r"luamake build finished", 40)),
            (20.1, "diagnostics", {"await": "error:", "send": F9, "max": 15.0}),
            (20.9, "close_diag", {"await": "Diagnostics", "send": ESC}),
            (21.4, "undo_error", CTRL_Z * 20),
            (21.6, "save_fixed", CTRL_S),
            (21.8, "snap_fixed", snapshot("fixed", "src/hello.c")),
            (22.0, "build_fixed", F3),
            (22.1, "wait_fixed_build", ("wait", r"exit code 0", 40)),
            # Symbols outline (Alt-O) while the language server is up and no
            # dialog is open.
            (23.0, "symbols", b"\x1bo"),
            (23.3, "close_symbols", {"await": "Symbols (", "send": ESC}),
            (23.9, "close_symbols2", ESC),
            # First run: completes (the program sleeps 1.5 s).
            (24.5, "run", F4),
            # Second run: edit and save while the external process runs, then
            # cancel it.
            (27.5, "run_again", F4),
            (27.8, "edit_during_run", b"DURING"),
            (28.0, "save_during_run", CTRL_S),
            (28.2, "snap_during_run", snapshot("during_run", "src/hello.c")),
            (28.4, "cancel_run", F8),
            # Git status and the diff of the first entry.
            (29.9, "git_status", CTRL_U),
            (30.7, "git_enter", ENTER),
            (31.7, "close_diff", {"await": "Diff ", "send": ESC}),
            (32.0, "close_diff2", ESC),
            (32.3, "quit", CTRL_Q),
        ]
        stages = spread_after_esc(stages)
        # Generous wall-clock cap for slow CI runners: the stages synchronize
        # on real output, so this only bounds a genuine hang.
        out, code, marks, times = run_stages(STUDIO + [project], stages, timeout=90)
        for _, name, _ in stages:
            if name in marks:
                print("stage %-22s offset %7d time %5.2fs" % (name, marks[name], times[name]))
        transcript = out.decode("utf-8", "replace")
        logdir = os.path.join(ROOT, "build")
        os.makedirs(logdir, exist_ok=True)
        with open(os.path.join(logdir, "studio-e2e.log"), "w") as handle:
            handle.write(transcript)
        # The PTY stream interleaves text with cursor moves, so assertions on
        # rendered sentences use a whitespace/ANSI-free projection.
        import re
        plain = re.sub(r"\x1b\[[0-9;?<>=]*[A-Za-z~]", "", transcript)
        flat = re.sub(r"\s+", "", plain)

        # The completion popup needs the Lua language server on PATH. Without
        # it Ctrl-Space cannot open the dialog at all and the assertion fails
        # for an environment reason, so name it instead of leaving "FAIL
        # completion dialog opened" to be read as a Studio defect (QA-021:
        # the long g11 job appends the luals directory to GITHUB_PATH inside
        # the same step that runs this script, and GITHUB_PATH only affects
        # subsequent steps; the minimal job exports it in an earlier step).
        lua_ls = shutil.which("lua-language-server")
        if not lua_ls:
            sys.stderr.write("PRECONDITION: lua-language-server is not on PATH; the "
                             "completion dialog and the symbols outline cannot open "
                             "(QA-021 environment condition)\n")
        checks = [
            ("git panel shows branch and files",
             "Gitstatus(main)" in flat and "scratch.txt" in plain),
            ("diff dialog shows a hunk",
             "@@" in plain and "a/README.md" in flat),
            ("multi-cursor typed on both lines",
             "ZZfunction M.greet" in saved.get("multi_after", "")
             and "ZZfunction M.answer" in saved.get("multi_after", "")),
            ("undoing both typed characters restored the file",
             saved.get("multi_undone") == MODULE_LUA),
            ("completion dialog opened" + ("" if lua_ls else
                                           " [lua-language-server not on PATH]"),
             "Completion (" in plain),
            ("completion inserted text into the buffer",
             len(saved.get("completion", "")) > len(MODULE_LUA) + 3),
            ("global search ran", "matchesfor" in flat),
            ("targets dialog opened", "Targets (" in plain),
            ("dependency graph opened", "Dependency graph" in plain),
            ("broken source really contained the error",
             "not valid c;" in saved.get("broken", "")),
            ("broken build produced a hello.c diagnostic",
             re.search(r"hello\.c:\d+(:\d+)?:?\s*(fatal )?error", plain) is not None),
            ("fixed source is exactly the original",
             saved.get("fixed") == HELLO_C),
            ("rebuild after the fix succeeded",
             "luamakebuildfinishedwithexitcode0" in flat),
            ("diagnostics dialog opened", "Diagnostics" in plain),
            ("symbols outline opened" + ("" if lua_ls else
                                         " [lua-language-server not on PATH]"),
             "Symbols (" in plain),
            ("editor accepted input while the run was active",
             "DURING" in saved.get("during_run", "")),
            ("run printed its result and finished",
             "hellofrome2e42" in flat and "luamakerunhellofinishedwithexitcode0" in flat),
            ("second run was cancelled", "cancelling" in flat
             and flat.count("luamakerunhellofinishedwithexitcode0") == 1),
        ]
        ok = True
        for label, passed in checks:
            print(("PASS " if passed else "FAIL ") + label)
            ok = ok and passed
        if not ok:
            for name, data in saved.items():
                print("snapshot %s tail: %r" % (name, data[-100:]))
        if code != 0:
            print("FAIL clean exit (Ctrl-Q): code %r" % (code,))
            ok = False
        else:
            print("PASS clean exit (Ctrl-Q)")
        return 0 if ok else 1
    finally:
        shutil.rmtree(project, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main())
