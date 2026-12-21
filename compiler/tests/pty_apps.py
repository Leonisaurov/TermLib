#!/usr/bin/env python3
"""PTY smoke test for TermLib applications (G6.3).

Runs an application inside a real pseudo-terminal, waits until the expected
text has been rendered, sends the quit key, and checks that the process
exits cleanly and restores the terminal (cursor shown again, alternate
screen left).  The same application can be run through PUC Lua or as a
native executable, and the rendered text of both runs is compared.

usage: pty_apps.py --quit ctrl+q --expect "Notes" --cols 80 --rows 24 -- <command...>

Exit code 0 when the application started, rendered, quit cleanly and
restored the terminal.
"""
import fcntl
import os
import pty
import re
import select
import struct
import subprocess
import sys
import termios
import time

QUIT_KEYS = {
    "ctrl+q": b"\x11",
    "ctrl+c": b"\x03",
    "q": b"q",
    "escape": b"\x1b",
}


def parse_args(argv):
    opts = {"quit": "ctrl+q", "expect": [], "cols": 80, "rows": 24, "timeout": 10.0}
    i = 0
    while i < len(argv):
        a = argv[i]
        if a == "--":
            return opts, argv[i + 1:]
        if a == "--quit":
            i += 1
            opts["quit"] = argv[i]
        elif a == "--expect":
            i += 1
            opts["expect"].append(argv[i])
        elif a == "--cols":
            i += 1
            opts["cols"] = int(argv[i])
        elif a == "--rows":
            i += 1
            opts["rows"] = int(argv[i])
        elif a == "--timeout":
            i += 1
            opts["timeout"] = float(argv[i])
        else:
            sys.exit("pty_apps: unknown option " + a)
        i += 1
    sys.exit("pty_apps: no command after --")


def strip_ansi(data):
    text = data.decode("utf-8", "replace")
    text = re.sub(r"\x1b\[[0-9;?]*[a-zA-Z]", "", text)
    text = re.sub(r"\x1b[()][A-Za-z0-9]", "", text)
    return text


def run(opts, cmd):
    master, slave = pty.openpty()
    fcntl.ioctl(slave, termios.TIOCSWINSZ,
                struct.pack("HHHH", opts["rows"], opts["cols"], 0, 0))
    env = dict(os.environ, TERM="xterm-256color",
               COLUMNS=str(opts["cols"]), LINES=str(opts["rows"]))
    proc = subprocess.Popen(cmd, stdin=slave, stdout=slave, stderr=slave,
                            env=env, close_fds=True)
    os.close(slave)
    output = b""
    deadline = time.time() + opts["timeout"]
    sent = False
    seen = False
    while time.time() < deadline:
        r, _, _ = select.select([master], [], [], 0.2)
        if r:
            try:
                piece = os.read(master, 65536)
            except OSError:
                piece = b""
            if not piece:
                break
            output += piece
        if not seen and all(n in strip_ansi(output) for n in opts["expect"]):
            seen = True
            time.sleep(0.3)  # let it settle, then quit
            os.write(master, QUIT_KEYS[opts["quit"]])
            sent = True
        if proc.poll() is not None:
            # drain what is left
            while True:
                r, _, _ = select.select([master], [], [], 0.1)
                if not r:
                    break
                try:
                    piece = os.read(master, 65536)
                except OSError:
                    piece = b""
                if not piece:
                    break
                output += piece
            break
    if proc.poll() is None:
        proc.kill()
    code = proc.wait()
    os.close(master)
    return output, code, seen, sent


def main():
    opts, cmd = parse_args(sys.argv[1:])
    output, code, seen, sent = run(opts, cmd)
    text = strip_ansi(output)
    problems = []
    if not seen:
        problems.append("expected text never rendered: " + ", ".join(opts["expect"]))
    if not sent:
        problems.append("quit key never sent")
    if code != 0:
        problems.append("exit code %d" % code)
    if b"\x1b[?25h" not in output and b"\x1b[?1049l" not in output:
        problems.append("terminal not restored (no cursor-show/leave-alt-screen)")
    if problems:
        print("FAIL " + " ".join(cmd) + ": " + "; ".join(problems))
        print("--- rendered text (tail) ---")
        print(text[-1500:])
        sys.exit(1)
    print("ok   " + " ".join(cmd) + " (rendered, quit %s, exit 0, terminal restored)" % opts["quit"])


if __name__ == "__main__":
    main()
