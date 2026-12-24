"""Studio PTY lifecycle checks: clipboard policy, test action, quit cleanup.

Drives the real Studio UI on a throwaway project:
  * Alt-C copies the current line via opt-in OSC 52 and reports the byte count;
  * palette `test` runs the project test target asynchronously;
  * F4 starts a long-running target, Ctrl-Q quits during the run, and no
    process referencing the project survives (job killed and cleaned).

    python3 tests/studio_process_e2e.py
"""
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, HERE)

from studio_e2e import (  # noqa: E402
    CTRL_Q, ENTER, F4, STUDIO, run_stages, spread_after_esc,
)

CTRL_P = b"\x10"

XMAKE = """\
set_project("process-e2e")
target("app")
    set_kind("binary")
    add_files("main.lua")
target("tests")
    set_kind("test")
    add_files("tests/run.lua")
"""
MAIN = """\
print("process-e2e-started")
os.execute("sleep 30")
"""
TEST = """\
print("process-e2e-tests-ok")
"""


def palette_command(name):
    return CTRL_P + name.encode() + ENTER


def main():
    project = tempfile.mkdtemp(prefix="termlib-studio-process-")
    try:
        for rel, text in {
            "xmake.lua": XMAKE,
            "main.lua": MAIN,
            "tests/run.lua": TEST,
            "README.md": "# Studio process lifecycle\n",
        }.items():
            path = os.path.join(project, rel)
            os.makedirs(os.path.dirname(path), exist_ok=True)
            with open(path, "w") as handle:
                handle.write(text)
        saved = os.environ.get("TERMLIB_OSC52")
        os.environ["TERMLIB_OSC52"] = "allow"
        try:
            stages = spread_after_esc([
                (1.5, "copy", b"\x1bc"),
                (2.2, "test", palette_command("test")),
                (2.3, "wait_test", ("wait", r"process-e2e-tests-ok", 25)),
                (5.0, "run_long", F4),
                (5.1, "wait_started", ("wait", r"process-e2e-started", 25)),
                (7.5, "quit_during_run", CTRL_Q),
            ])
            out, code, marks, times = run_stages(STUDIO + [project], stages, timeout=45)
        finally:
            if saved is None:
                os.environ.pop("TERMLIB_OSC52", None)
            else:
                os.environ["TERMLIB_OSC52"] = saved
        text = out.decode("utf-8", "replace")
        plain = re.sub(r"\x1b\[[0-9;?;<>]*[A-Za-z~]", "", text)
        flat = re.sub(r"\s+", "", plain)
        checks = [
            ("Alt-C emitted an OSC 52 clipboard sequence", "]52;c;" in text),
            ("Studio reported the copied byte count", "copied" in plain and "clipboard" in plain),
            ("palette test ran the project tests", "process-e2e-tests-ok" in plain),
            ("palette test reported success", "luamaketest(exit0)" in flat or "exitcode0" in flat),
            ("F4 run started the long-running target", "process-e2e-started" in plain),
        ]
        ok = True
        for label, passed in checks:
            print(("PASS " if passed else "FAIL ") + label)
            ok = ok and passed
        if code != 0:
            print("FAIL clean exit during active run: code %r" % (code,))
            ok = False
        else:
            print("PASS clean exit during active run")
        time.sleep(0.3)
        ps = subprocess.run(["pgrep", "-af", project], capture_output=True, text=True).stdout.strip()
        if ps:
            print("FAIL leftover processes after quit: %s" % ps)
            ok = False
        else:
            print("PASS no leftover processes after quit")
        return 0 if ok else 1
    finally:
        shutil.rmtree(project, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main())
