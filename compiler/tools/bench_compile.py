#!/usr/bin/env python3
"""Reproducible compile-time A/B for LuaNC projects (G12.3).

Measures one project under the four configurations that matter:

  cold         empty cache, first compile
  warm         same cache, nothing changed (whole-artifact hit)
  incremental  same cache, one module changed (partial rebuild)
  no-cache     --no-cache

Each run reports wall time, the child's peak RSS (wait4 rusage) and the
size of the produced artifact.  It is meant for CI, not the laptop: the
campaign runs in the benchmarks job.

  python3 compiler/tools/bench_compile.py \
    --label G12 --cli "lua compiler/tools/luanc.lua" --root compiler/src \
    --manifest compiler/tests/manifests/app/luanc.project.lua \
    --cache /tmp/luanc-bench-cache --out build/bench-g12.json

--cli is a command prefix ("lua compiler/tools/luanc.lua", or a native
luanc binary).  --manifest and --target are exclusive; a --target file is
compiled directly.  Two revisions are compared by running the script twice
with different --label/--cli/--root (each on its own checkout).
"""
import argparse
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time


def run(cmd, env=None):
    """Run cmd, return (exit, wall_ms, maxrss_kb, out, err)."""
    t0 = time.monotonic()
    p = subprocess.Popen(cmd, env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    _, status, ru = os.wait4(p.pid, 0)
    code = os.waitstatus_to_exitcode(status)
    out = p.stdout.read()
    err = p.stderr.read()
    dt = (time.monotonic() - t0) * 1000.0
    if code != 0:
        sys.stderr.write(err.decode("utf-8", "replace"))
    return code, dt, ru.ru_maxrss, out, err


def size_of(path):
    try:
        return os.path.getsize(path)
    except OSError:
        return 0


def dir_size(path):
    total = 0
    for root, _, files in os.walk(path):
        for f in files:
            total += size_of(os.path.join(root, f))
    return total


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--label", default="bench")
    ap.add_argument("--cli", default="lua compiler/tools/luanc.lua")
    ap.add_argument("--root", default="compiler/src")
    ap.add_argument("--manifest")
    ap.add_argument("--target")
    ap.add_argument("--corpus", help="compile every .lua file of this directory (single-file mode)")
    ap.add_argument("--cache", required=True)
    ap.add_argument("--out")
    ap.add_argument("--reps", type=int, default=1)
    args = ap.parse_args()

    given = [bool(args.manifest), bool(args.target), bool(args.corpus)]
    if given.count(True) != 1:
        ap.error("exactly one of --manifest / --target / --corpus")
    cli = args.cli.split()
    source = args.manifest or args.target
    # Work on a copy so the incremental pass can change one module without
    # touching the repository.
    work = tempfile.mkdtemp(prefix="luanc-bench-")
    try:
        if args.corpus:
            shutil.rmtree(args.cache, ignore_errors=True)
            env = dict(os.environ)
            env["LUANC_CACHE"] = args.cache
            env.setdefault("TMPDIR", "/tmp")
            files = sorted(f for f in os.listdir(args.corpus) if f.endswith(".lua"))
            rows = []
            total = 0.0
            peak = 0
            for f in files:
                code, ms, rss, _, _ = run(
                    cli + ["compile", os.path.join(args.corpus, f), "--root", args.root,
                           "-o", os.path.join(work, "out")], env=env)
                if code != 0:
                    rows.append({"file": f, "exit": code})
                    continue
                rows.append({"file": f, "ms": round(ms, 1), "maxrss_kb": rss})
                total += ms
                peak = max(peak, rss)
            result = {"label": args.label, "cli": args.cli, "root": args.root,
                      "corpus": args.corpus, "files": len(files),
                      "total_ms": round(total, 1), "maxrss_kb": peak,
                      "cache_bytes": dir_size(args.cache), "rows": rows}
            text = json.dumps(result, indent=2)
            print(text)
            if args.out:
                with open(args.out, "w") as fh:
                    fh.write(text + "\n")
            return
        proj = os.path.join(work, "project")
        if args.manifest:
            shutil.copytree(os.path.dirname(os.path.abspath(args.manifest)), proj)
            entry = ["build", os.path.join(proj, os.path.basename(args.manifest))]
        else:
            os.makedirs(proj)
            shutil.copy(os.path.abspath(args.target), os.path.join(proj, os.path.basename(args.target)))
            entry = ["compile", os.path.join(proj, os.path.basename(args.target))]
        out_bin = os.path.join(work, "app")
        env = dict(os.environ)
        env.setdefault("TMPDIR", "/tmp")

        def measure(name, extra=(), child_env=None):
            best = None
            for _ in range(args.reps):
                code, ms, rss, _, _ = run(
                    cli + entry[:1] + entry[1:2] + ["--root", args.root] + list(extra) + ["-o", out_bin],
                    env=child_env or env)
                if code != 0:
                    rows.append({"mode": name, "exit": code})
                    return
                if best is None or ms < best[0]:
                    best = (ms, rss)
            rows.append({"mode": name, "exit": 0, "ms": round(best[0], 1),
                         "maxrss_kb": best[1], "artifact": size_of(out_bin)})

        rows = []
        shutil.rmtree(args.cache, ignore_errors=True)
        env["LUANC_CACHE"] = args.cache
        measure("cold")
        measure("warm")
        # Incremental: change a module's content, keep the cache.
        changed = None
        for root, _, files in os.walk(proj):
            for f in sorted(files):
                if f.endswith(".lua") and "main" not in f and "project" not in f:
                    changed = os.path.join(root, f)
                    break
            if changed:
                break
        if changed:
            with open(changed, "a") as fh:
                fh.write("\n-- incremental change\n")
            measure("incremental")
        # A fresh cache for the no-cache row: older CLIs only disabled the
        # object cache with --no-cache, the whole-artifact cache stayed on.
        nocache = args.cache + "-nocache"
        shutil.rmtree(nocache, ignore_errors=True)
        env["LUANC_CACHE"] = nocache
        measure("no-cache", extra=("--no-cache",))
        env["LUANC_CACHE"] = args.cache
        result = {
            "label": args.label, "cli": args.cli, "root": args.root,
            "source": source, "reps": args.reps,
            "cache_bytes": dir_size(args.cache) if os.path.isdir(args.cache) else 0,
            "rows": rows,
        }
        text = json.dumps(result, indent=2)
        print(text)
        if args.out:
            with open(args.out, "w") as fh:
                fh.write(text + "\n")
    finally:
        shutil.rmtree(work, ignore_errors=True)


if __name__ == "__main__":
    main()
