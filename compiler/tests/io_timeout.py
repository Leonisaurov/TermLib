#!/usr/bin/env python3
"""PTY regression for timed-out terminal reads (G7.0).

Runs compiler/tests/io_timeout.lua in a real pseudo-terminal, twice: with
the reference Lua interpreter and with the LuaNC-compiled executable.  The
script sets the terminal to `min 0 time 1`, performs three reads that
expire, and then expects typed characters.  The driver waits for READY,
types "abcq", and requires GOT abcq and exit code 0 from both runs -- the
reference is the oracle and the native output must match it.

usage: io_timeout.py [--lua LUA] [--luanc LUANC_CLI] [--keep]
"""
import os
import pty
import re
import select
import shutil
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))  # repository worktree


def find_lua():
    explicit = os.environ.get("LUA")
    if explicit:
        return explicit
    for candidate in ("lua", "lua5.5", "lua5.4", "lua5.3", "lua5.2", "lua5.1", "luajit"):
        path = shutil.which(candidate)
        if path:
            return path
    sys.exit("io_timeout: no Lua interpreter found (install Lua or set LUA)")


def run_pty(cmd, typed=b"abcq", timeout=15.0):
    """Runs cmd in a PTY; types after READY.  Returns (text, exit code)."""
    master, slave = pty.openpty()
    proc = subprocess.Popen(cmd, stdin=slave, stdout=slave, stderr=slave,
                            close_fds=True, env=dict(os.environ, TERM="xterm-256color"))
    os.close(slave)
    output = b""
    sent = False
    deadline = time.time() + timeout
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
            if not sent and b"READY" in output:
                time.sleep(0.5)  # let the three reads expire
                os.write(master, typed)
                sent = True
        if proc.poll() is not None and not r:
            break
    if proc.poll() is None:
        proc.kill()
    code = proc.wait()
    os.close(master)
    text = output.decode("utf-8", "replace")
    text = re.sub(r"\x1b\[[0-9;?]*[a-zA-Z]", "", text)
    return text, code


def main():
    argv = sys.argv[1:]
    lua = find_lua()
    luanc = os.path.join(ROOT, "compiler", "tools", "luanc.lua")
    keep = False
    i = 0
    while i < len(argv):
        if argv[i] == "--lua":
            i += 1
            lua = argv[i]
        elif argv[i] == "--luanc":
            i += 1
            luanc = argv[i]
        elif argv[i] == "--keep":
            keep = True
        else:
            sys.exit("io_timeout: unknown option " + argv[i])
        i += 1

    workdir = tempfile.mkdtemp(prefix="luanc-io-timeout-", dir=os.environ.get("TMPDIR") or None)
    probe = os.path.join(HERE, "io_timeout.lua")
    native = os.path.join(workdir, "io_timeout")

    print("-- reference:", lua, probe)
    ref_text, ref_code = run_pty([lua, probe])
    print(ref_text)
    print("-- native:", native)
    build = subprocess.run([lua, luanc, "compile", probe, "-o", native],
                           capture_output=True, text=True,
                           env=dict(os.environ, TMPDIR=os.environ.get("TMPDIR") or workdir))
    if build.returncode != 0:
        print(build.stdout + build.stderr)
        sys.exit("io_timeout: native build failed")
    nat_text, nat_code = run_pty([native])
    print(nat_text)

    problems = []
    if "GOT abcq" not in ref_text or ref_code != 0:
        problems.append("reference did not read after timeouts (oracle broken)")
    if "GOT abcq" not in nat_text:
        problems.append("native did not read after timeouts")
    if nat_code != ref_code:
        problems.append("exit code native %d, reference %d" % (nat_code, ref_code))
    if problems:
        print("FAIL io_timeout: " + "; ".join(problems))
        sys.exit(1)
    if not keep:
        shutil.rmtree(workdir, ignore_errors=True)
    print("ok   io_timeout: native and reference both read input after three expired reads, exit 0")


if __name__ == "__main__":
    main()
