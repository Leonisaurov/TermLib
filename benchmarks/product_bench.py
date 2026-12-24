#!/usr/bin/env python3
"""Reproducible product-engineering benchmarks for one TermLib tree.

    python3 benchmarks/product_bench.py [--tree DIR] [--repeat N] [--json]

Measures LuaMake startup/clean/no-op/incremental build + toolchain
invocations (compiled logging cc wrapper), the TermLib micro-benchmarks
(medians), controlled idle-loop CPU for a scripted terminal, and Studio
startup/idle RSS in a PTY. Run against the baseline tree and the branch to
compare equivalent workloads. Requires Lua 5.4, cc and Linux /proc.
"""
import argparse, hashlib, json, os, pty, select, shutil, statistics, struct, subprocess, sys, tempfile, termios, fcntl, time
from pathlib import Path

HERE = Path(__file__).resolve().parent
LUA = os.environ.get("LUA") or ("lua5.4" if shutil.which("lua5.4") else "lua")

CC_WRAPPER = r'''
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
int main(int argc, char **argv) {
  const char *log = getenv("CC_LOG");
  if (log) { FILE *f = fopen(log, "a"); if (f) { for (int i=0;i<argc;i++) fprintf(f, "%s%s", i?" ":"", argv[i]); fprintf(f, "\n"); fclose(f); } }
  char **a = calloc(argc + 1, sizeof(char*)); a[0] = "gcc";
  for (int i=1;i<argc;i++) a[i] = argv[i];
  execvp("gcc", a); return 127;
}
'''

def run(cmd, cwd=None, env=None, check=True):
    p = subprocess.run(cmd, cwd=cwd, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    if check and p.returncode != 0:
        raise RuntimeError("failed: %s\n%s" % (" ".join(map(str, cmd)), p.stdout[-1000:]))
    return p.stdout

def bench_luamake(tree, work, repeat):
    fixture = work / "native"
    (fixture / "src").mkdir(parents=True)
    (fixture / "xmake.lua").write_text('set_project("bench")\nset_version("0.1.0")\ntarget("bench")\n  set_kind("binary")\n  add_files("src/**.c")\n  add_includedirs("src")\n')
    (fixture / "src/common.h").write_text("#ifndef C_H\n#define C_H\nint util_add(int a, int b);\n#endif\n")
    (fixture / "src/util.c").write_text('#include "common.h"\nint util_add(int a,int b){return a+b;}\n')
    for i in range(1, 9):
        (fixture / f"src/f{i}.c").write_text(f'#include "common.h"\nint f{i}(int x){{return util_add(x,{i});}}\n')
    (fixture / "src/main.c").write_text('#include <stdio.h>\n#include "common.h"\n' + ' '.join(f'int f{i}(int);' for i in range(1,9)) + '\nint main(void){printf("%d\\n", ' + '+'.join(f'f{i}({i})' for i in range(1,9)) + ');return 0;}\n')
    cc = work / "ccwrap"
    (work / "ccwrap.c").write_text(CC_WRAPPER)
    run(["cc", "-O2", "-o", str(cc), str(work / "ccwrap.c")])
    log = work / "cc.log"
    env = dict(os.environ, CC=str(cc), CC_LOG=str(log), LUA=LUA, NO_COLOR="1")
    lua = [LUA, str(tree / "bin/luamake")]
    def timed(cmd, cwd, reps=1):
        vals = []
        for _ in range(reps):
            log.write_text("")
            t = time.perf_counter(); out = run(cmd, cwd, env); vals.append(time.perf_counter() - t)
        return statistics.median(vals), out, len(log.read_text().splitlines())
    r = {}
    starts = []
    for _ in range(7):
        t0 = time.perf_counter(); run(lua + ["--version"], fixture, env); starts.append(time.perf_counter() - t0)
    r["startup_ms"] = statistics.median(starts) * 1000
    clean_times, clean_calls = [], []
    for _ in range(repeat):
        run(lua + ["clean"], fixture, env)
        log.write_text("")
        t0 = time.perf_counter(); run(lua + ["-j", "4", "build"], fixture, env); clean_times.append(time.perf_counter() - t0)
        clean_calls.append(len(log.read_text().splitlines()))
    r["clean_j4_s"] = statistics.median(clean_times)
    r["clean_cc_calls"] = int(statistics.median(clean_calls))
    def snapshot():
        result = {}
        for rel in (".luamake/cache.lua", ".luamake/toolchain.lua", "compile_commands.json"):
            path = fixture / rel
            if path.exists():
                st = path.stat()
                result[rel] = (st.st_mtime_ns, path.read_bytes())
            else:
                result[rel] = None
        return result
    before_noop = snapshot()
    r["noop_median_s"], _, r["noop_cc_calls"] = timed(lua + ["-j", "4", "build"], fixture, reps=repeat)
    after_noop = snapshot()
    r["noop_rewrites_cache"] = before_noop[".luamake/cache.lua"] != after_noop[".luamake/cache.lua"]
    r["noop_rewrites_toolchain"] = before_noop[".luamake/toolchain.lua"] != after_noop[".luamake/toolchain.lua"]
    r["noop_rewrites_compile_commands"] = before_noop["compile_commands.json"] != after_noop["compile_commands.json"]
    src = fixture / "src/f3.c"; src.write_text(src.read_text() + "\n/* edit */\n")
    r["single_edit_s"], _, r["single_edit_cc_calls"] = timed(lua + ["-j", "4", "build"], fixture, reps=1)
    hdr = fixture / "src/common.h"; hdr.write_text(hdr.read_text() + "\n/* edit */\n")
    r["header_edit_s"], _, r["header_edit_cc_calls"] = timed(lua + ["-j", "4", "build"], fixture, reps=1)
    return r

def bench_termlib(tree, repeat):
    vals = []
    for _ in range(repeat):
        out = run([LUA, "benchmarks/bench.lua"], tree)
        d = {}
        for line in out.splitlines():
            m = line.split()
            if len(m) >= 3 and m[-2].isdigit():
                try: d[" ".join(m[:-2])] = float(m[-1])
                except ValueError: pass
            if line.startswith("peak memory:"): d["peak_mb"] = float(line.split()[2])
        vals.append(d)
    return {k: statistics.median(r[k] for r in vals if k in r) for k in vals[0]}

def bench_workloads(tree, repeat):
    vals = []
    for _ in range(repeat):
        out = run([LUA, "benchmarks/app_workloads.lua"], tree)
        d = {}
        for line in out.splitlines():
            if line.startswith("peak memory:"):
                d["peak_mb"] = float(line.split()[2])
                continue
            m = line.split()
            if len(m) >= 3 and m[-2].isdigit():
                try: d[" ".join(m[:-2])] = float(m[-1])
                except ValueError: pass
        vals.append(d)
    keys = sorted(set().union(*(v.keys() for v in vals)))
    return {k: statistics.median(r[k] for r in vals if k in r) for k in keys}

def bench_idle(tree, repeat):
    vals = []
    for _ in range(repeat):
        out = run([LUA, "benchmarks/idle_loop.lua", "3000"], tree, dict(os.environ, TREE=str(tree)))
        d = dict(x.split("=") for x in out.strip().split())
        vals.append({k: float(v) for k, v in d.items()})
    return {k: statistics.median(r[k] for r in vals) for k in vals[0]}

def bench_studio(tree, work, repeat):
    proj = work / "studio-proj"
    (proj / "src").mkdir(parents=True)
    (proj / "xmake.lua").write_text('set_project("m")\ntarget("m")\n set_kind("binary")\n add_files("main.lua")\n')
    (proj / "main.lua").write_text('print("hi")\n')
    rows = []
    for _ in range(repeat):
        master, slave = pty.openpty()
        fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 30, 100, 0, 0))
        env = dict(os.environ, TERM="xterm-256color", COLUMNS="100", LINES="30", NO_COLOR="1")
        t0 = time.perf_counter()
        p = subprocess.Popen([LUA, str(tree / "studio/main.lua"), str(proj)], stdin=slave, stdout=slave, stderr=slave, cwd=tree, env=env, close_fds=True)
        os.close(slave)
        first = None
        while time.perf_counter() - t0 < 0.8:
            ready, _, _ = select.select([master], [], [], 0.02)
            if ready:
                try: data = os.read(master, 65536)
                except OSError: break
                if data and first is None: first = time.perf_counter() - t0
        def stats(pid):
            parts = Path(f"/proc/{pid}/stat").read_text().split()
            status = Path(f"/proc/{pid}/status").read_text()
            rss = int([l for l in status.splitlines() if l.startswith("VmRSS:")][0].split()[1])
            return int(parts[13]) + int(parts[14]), rss
        t0cpu, _ = stats(p.pid); time.sleep(2.2); t1cpu, rss = stats(p.pid)
        os.write(master, b"\x11")
        try: p.wait(timeout=3)
        except Exception: p.kill(); p.wait()
        os.close(master)
        rows.append((first, (t1cpu - t0cpu) / os.sysconf("SC_CLK_TCK"), rss))
    return {"startup_s": statistics.median(x[0] for x in rows),
            "idle_cpu_s_per_2s": statistics.median(x[1] for x in rows),
            "rss_kb": statistics.median(x[2] for x in rows)}

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--tree", default=str(HERE.parent))
    ap.add_argument("--repeat", type=int, default=3)
    ap.add_argument("--json", action="store_true")
    args = ap.parse_args()
    tree = Path(args.tree).resolve()
    work = Path(tempfile.mkdtemp(prefix="termlib-product-bench-"))
    try:
        res = {"tree": str(tree), "commit": run(["git", "-C", str(tree), "rev-parse", "--short", "HEAD"]).strip() if (tree / ".git").exists() else "unknown"}
        res["luamake"] = bench_luamake(tree, work, args.repeat)
        res["termlib_micro_us"] = bench_termlib(tree, args.repeat)
        res["workloads"] = bench_workloads(tree, args.repeat)
        res["idle_loop"] = bench_idle(tree, args.repeat)
        res["studio"] = bench_studio(tree, work, args.repeat)
        print(json.dumps(res, indent=2, sort_keys=True))
    finally:
        shutil.rmtree(work, ignore_errors=True)

if __name__ == "__main__":
    main()
