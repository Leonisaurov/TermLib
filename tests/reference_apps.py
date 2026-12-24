#!/usr/bin/env python3
"""End-to-end checks for the reference applications.

Exercises the real LuaMake flow on examples/reference/greeter and
examples/reference/tasks: build, run, test, package, relocate and a headless
TermLib TUI smoke. When a LuaNC compiler is supplied (--luanc PATH or $LUANC)
it also verifies the opt-in LuaNC backend on the same projects; without one
that part is reported as SKIP (never silently enabled).

    python3 tests/reference_apps.py [--luanc PATH] [--keep]
"""
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LUA = os.environ.get("LUA") or ("lua5.4" if shutil.which("lua5.4") else "lua")
KEEP = "--keep" in sys.argv
LUANC = os.environ.get("LUANC")
for index, value in enumerate(sys.argv[1:]):
    if value == "--luanc" and index + 2 <= len(sys.argv) - 1:
        LUANC = sys.argv[index + 2]


def run(cmd, cwd=None, env=None, check=True, input_text=None):
    p = subprocess.run(cmd, cwd=cwd, env=env, input=input_text,
                       stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    if check and p.returncode != 0:
        print(p.stdout)
        raise SystemExit("FAILED: " + " ".join(str(c) for c in cmd))
    return p


def luamake(env, *args, cwd=ROOT):
    return run([LUA, str(ROOT / "bin/luamake"), *args], cwd=cwd, env=env)


def main():
    work = Path(tempfile.mkdtemp(prefix="termlib-reference-"))
    env = dict(os.environ, LUA=LUA, NO_COLOR="1")
    ok = True

    def check(name, cond, detail=""):
        nonlocal ok
        print(("PASS " if cond else "FAIL ") + name + ((" — " + detail) if detail and not cond else ""))
        ok = ok and cond

    try:
        # --- Greeter: library + binary + tests + package/relocation ---------
        greeter = ROOT / "examples/reference/greeter"
        luamake(env, "-P", str(greeter), "build")
        out = luamake(env, "-P", str(greeter), "run").stdout
        check("greeter builds and runs", "Hello, TermLib!" in out, out)
        out = luamake(env, "-P", str(greeter), "test").stdout
        check("greeter tests pass", "greeter tests ok" in out, out)
        luamake(env, "-P", str(greeter), "package")
        archive = greeter / "build/greeter-0.1.0.tar.gz"
        check("greeter package created", archive.exists())
        rel = work / "greeter relocated"
        rel.mkdir()
        run(["tar", "-xzf", str(archive), "-C", str(rel)])
        luamake(env, "build", cwd=rel)
        out = luamake(env, "run", cwd=rel).stdout
        check("relocated greeter runs", "Hello, TermLib!" in out, out)
        out = luamake(env, "test", cwd=rel).stdout
        check("relocated greeter tests pass", "greeter tests ok" in out, out)

        # --- Tasks: TermLib TUI + CLI + package/relocation ------------------
        tasks = ROOT / "examples/reference/tasks"
        luamake(env, "-P", str(tasks), "build")
        out = luamake(env, "-P", str(tasks), "test").stdout
        check("tasks tests pass", "tasks tests ok" in out, out)
        binary = tasks / "build/bin/tasks"
        data = work / "tasks.txt"
        run([LUA, str(binary), "--file", str(data), "--add", "write docs"], env=env)
        run([LUA, str(binary), "--file", str(data), "--add", "ship release"], env=env)
        out = run([LUA, str(binary), "--file", str(data), "--list"], env=env).stdout
        check("tasks CLI adds and lists", "write docs" in out and "2 tasks" in out, out)
        run([LUA, str(binary), "--file", str(data), "--done", "1"], env=env)
        run([LUA, str(binary), "--file", str(data), "--remove", "2"], env=env)
        out = run([LUA, str(binary), "--file", str(data), "--list"], env=env).stdout
        check("tasks CLI toggles and removes", "[x]" in out and "ship release" not in out, out)
        # Headless TUI smoke through the plain-text backend.
        tui_data = work / "tui-tasks.txt"
        tui_data.write_text("[ ] first task\n[x] done task\n")
        tui_env = dict(env, TASKS_FILE=str(tui_data), TERM="dumb")
        out = run([LUA, str(tasks / "main.lua")], cwd=tasks, env=tui_env,
                  input_text="ctrl+q\n").stdout
        check("tasks TUI renders and quits headless", "first task" in out and "done task" in out, out[-300:])
        luamake(env, "-P", str(tasks), "package")
        archive = tasks / "build/tasks-0.1.0.tar.gz"
        check("tasks package created", archive.exists())
        tasks_rel = work / "tasks relocated"
        tasks_rel.mkdir()
        run(["tar", "-xzf", str(archive), "-C", str(tasks_rel)])
        rel_env = dict(env, TERMLIB_SRC=str(ROOT / "src"))
        luamake(rel_env, "build", cwd=tasks_rel)
        out = luamake(rel_env, "test", cwd=tasks_rel).stdout
        check("relocated tasks builds and tests", "tasks tests ok" in out, out)
        out = run([LUA, str(tasks_rel / "build/bin/tasks"), "--file", str(work / "rel.txt"),
                   "--add", "relocated"], env=rel_env).stdout
        check("relocated tasks binary runs", "1 tasks" in out, out)
        # A relocated copy uses TERMLIB_SRC for the TUI module path as well.
        out = run([LUA, str(tasks_rel / "main.lua")],
                  cwd=tasks_rel, env=dict(rel_env, TASKS_FILE=str(tui_data), TERM="dumb"),
                  input_text="ctrl+q\n").stdout
        check("relocated tasks TUI runs with TERMLIB_SRC", "first task" in out, out[-300:])

        # --- Optional LuaNC backend on the same reference projects ----------
        if LUANC and Path(LUANC).exists():
            out = luamake(env, "-P", str(greeter), "--lua-backend=luanc",
                          "--luanc=" + str(LUANC), "run").stdout
            check("greeter runs through the opt-in LuaNC backend", "Hello, TermLib!" in out, out)
            out = luamake(env, "-P", str(tasks), "--lua-backend=luanc",
                          "--luanc=" + str(LUANC), "test").stdout
            check("tasks tests run through the opt-in LuaNC backend", "tasks tests ok" in out, out)
        else:
            print("SKIP LuaNC reference checks (no compiler: pass --luanc PATH or set LUANC)")
    finally:
        if KEEP:
            print("kept:", work)
        else:
            shutil.rmtree(work, ignore_errors=True)
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
