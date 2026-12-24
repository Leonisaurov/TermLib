#!/usr/bin/env python3
"""Independent PTY audit of Studio clipboard policy and quit cancellation.

Runs the materialized product's Studio in a real PTY:
  1. default policy: Alt-C must not emit OSC 52;
  2. opt-in TERMLIB_OSC52=allow: Alt-C emits OSC 52 with the copied line;
  3. quit during a running project: Ctrl-Q must terminate the child and leave
     no live project process.

    python3 quality/product/pty_audit.py --product-root DIR --json=PATH --md=PATH
"""
import argparse
import base64
import fcntl
import json
import os
import pty
import select
import shutil
import signal
import struct
import subprocess
import sys
import tempfile
import termios
import time
from pathlib import Path

LUA = os.environ.get("LUA") or "lua5.4"
CHECKS = []


def check(cid, ok, detail=""):
    CHECKS.append({"id": cid, "ok": bool(ok), "detail": str(detail)})
    print(("PASS " if ok else "FAIL ") + cid + ((" — " + str(detail)) if detail else ""))
    return bool(ok)


def spawn_studio(root, project, home, extra_env):
    master, slave = pty.openpty()
    fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 80, 0, 0))
    env = dict(os.environ)
    env.pop("TERMLIB_OSC52", None)
    env.update({
        "TERM": "xterm-256color", "COLUMNS": "80", "LINES": "24",
        "HOME": str(home), "XDG_CONFIG_HOME": str(home / "config"),
        "XDG_CACHE_HOME": str(home / "cache"), "LUA": LUA,
    })
    env.update({k: str(v) for k, v in extra_env.items()})
    proc = subprocess.Popen([LUA, str(root / "studio/main.lua"), str(project)],
                            cwd=str(root), env=env, stdin=slave, stdout=slave,
                            stderr=slave, close_fds=True, start_new_session=True)
    os.close(slave)
    return proc, master


def read_for(master, seconds):
    data = b""
    end = time.time() + seconds
    while time.time() < end:
        r, _, _ = select.select([master], [], [], 0.05)
        if not r:
            continue
        try:
            chunk = os.read(master, 65536)
        except OSError:
            break
        if not chunk:
            break
        data += chunk
    return data


def drain(master, timeout=1.0):
    data = b""
    end = time.time() + timeout
    while time.time() < end:
        r, _, _ = select.select([master], [], [], 0.05)
        if r:
            try:
                chunk = os.read(master, 65536)
            except OSError:
                break
            if not chunk:
                break
            data += chunk
    return data


def close_proc(proc, master, timeout=5.0):
    if proc.poll() is None:
        try:
            os.write(master, b"\x11")
        except OSError:
            pass
        try:
            proc.wait(timeout=timeout)
        except subprocess.TimeoutExpired:
            try:
                os.killpg(proc.pid, signal.SIGKILL)
            except OSError:
                pass
            proc.wait(timeout=3)
    try:
        os.close(master)
    except OSError:
        pass
    return proc.poll()


def clipboard_checks(root, work):
    marker = "CLIPBOARD_MARKER_Q13_12345"
    for mode in ("deny", "allow"):
        project = work / ("clip-" + mode)
        project.mkdir()
        (project / "xmake.lua").write_text(
            'set_project("ptyaudit")\ntarget("hello")\n  set_kind("binary")\n  add_files("main.lua")\n')
        (project / "main.lua").write_text('print("hello")\n')
        (project / "README.md").write_text(marker + "\n")
        home = work / ("home-clip-" + mode)
        home.mkdir()
        extra = {"TERMLIB_OSC52": "allow"} if mode == "allow" else {}
        proc, master = spawn_studio(root, project, home, extra)
        out = read_for(master, 2.5)
        try:
            os.write(master, b"\x1bc")  # ESC c = Alt-C
        except OSError:
            pass
        out += read_for(master, 1.2)
        code = close_proc(proc, master)
        osc52 = b"\x1b]52;c;" in out
        encoded = base64.b64encode(marker.encode()).decode()
        has_encoded = encoded.encode() in out
        if mode == "deny":
            check("clipboard.default-deny-no-osc52", not osc52,
                  f"exit={code} bytes={len(out)} osc52={osc52}")
        else:
            check("clipboard.opt-in-emits-osc52",
                  osc52 and has_encoded,
                  f"exit={code} bytes={len(out)} osc52={osc52} encoded={has_encoded}")


def quit_cancel_check(root, work):
    project = work / "quit-project"
    project.mkdir()
    pidfile = work / "child.pid"
    (project / "xmake.lua").write_text(
        'set_project("slowrun")\ntarget("slow")\n  set_kind("binary")\n'
        '  add_files("main.c")\n  set_outputdir("build/bin")\n')
    (project / "main.c").write_text(r'''
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
int main(void) {
  const char *p = getenv("PTY_CHILD_PIDFILE");
  if (p) { FILE *f = fopen(p, "w"); if (f) { fprintf(f, "%ld\n", (long)getpid()); fclose(f); } }
  printf("slow child running\n"); fflush(stdout);
  sleep(30);
  return 0;
}
''')
    home = work / "home-quit"
    home.mkdir()
    proc, master = spawn_studio(root, project, home,
                                {"PTY_CHILD_PIDFILE": str(pidfile)})
    out = read_for(master, 2.5)
    try:
        os.write(master, b"\x1bOS")  # F4 = run
    except OSError:
        pass
    child_pid = None
    deadline = time.time() + 30
    while time.time() < deadline:
        out += read_for(master, 0.25)
        if pidfile.exists():
            try:
                child_pid = int(pidfile.read_text().strip())
                if child_pid > 0:
                    break
            except ValueError:
                pass
        if proc.poll() is not None:
            break
    if child_pid:
        alive_before = True
        try:
            os.kill(child_pid, 0)
        except OSError:
            alive_before = False
        try:
            os.write(master, b"\x11")  # Ctrl-Q while child runs
        except OSError:
            pass
        exit_code = close_proc(proc, master, timeout=10.0)
        time.sleep(0.5)
        alive_after = True
        try:
            os.kill(child_pid, 0)
        except OSError:
            alive_after = False
        # Retry briefly in case the signal is still being delivered.
        for _ in range(10):
            if not alive_after:
                break
            time.sleep(0.2)
            try:
                os.kill(child_pid, 0)
            except OSError:
                alive_after = False
        if alive_after:
            try:
                os.kill(child_pid, signal.SIGKILL)
            except OSError:
                pass
        check("quit.cancels-running-child", alive_before and not alive_after and exit_code == 0,
              f"pid={child_pid} alive_before={alive_before} alive_after={alive_after} studio_exit={exit_code}")
    else:
        close_proc(proc, master, timeout=5.0)
        check("quit.cancels-running-child", False,
              f"child never started; studio_exit={proc.poll()} out_tail={out[-200:]!r}")
    (project / "src").mkdir(exist_ok=True)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--product-root", required=True)
    ap.add_argument("--json", required=True)
    ap.add_argument("--md", required=True)
    args = ap.parse_args()
    root = Path(args.product_root).resolve()
    base_tmp = os.environ.get("QUALITY_TMP") or tempfile.gettempdir()
    os.makedirs(base_tmp, exist_ok=True)
    work = Path(tempfile.mkdtemp(prefix="termlib-pty-audit-", dir=base_tmp))
    try:
        clipboard_checks(root, work)
        quit_cancel_check(root, work)
    finally:
        shutil.rmtree(work, ignore_errors=True)
    passed = sum(1 for c in CHECKS if c["ok"])
    failed = len(CHECKS) - passed
    Path(args.json).write_text(json.dumps({
        "product_root": str(root), "summary": {"total": len(CHECKS), "pass": passed, "fail": failed},
        "checks": CHECKS}, indent=2) + "\n")
    md = ["# Independent Studio PTY boundary audit", "",
          f"- Product root: `{root}`",
          f"- Result: **{len(CHECKS)} checks, {passed} pass, {failed} fail**", "",
          "| Status | Check | Detail |", "| --- | --- | --- |"]
    for c in CHECKS:
        md.append(f"| {'PASS' if c['ok'] else 'FAIL'} | `{c['id']}` | {c['detail'].replace('|', chr(92) + '|')[:300]} |")
    Path(args.md).write_text("\n".join(md) + "\n")
    print(f"pty audit: {passed} pass, {failed} fail")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
