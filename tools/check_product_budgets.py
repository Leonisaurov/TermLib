#!/usr/bin/env python3
"""Enforce the product-level performance and size budgets.

    python3 tools/check_product_budgets.py [--repeat N] [--bench-json FILE] [--json]

Budgets are defined in docs/PRODUCT_BUDGETS.md. The performance budgets are
structural/product invariants with generous headroom for shared CI hosts
(no-op compiler calls = 0, no no-op rewrites, rendering/idle/startup/memory
ceilings) while distribution size/member ceilings are deterministic. The
script exits non-zero when any budget is exceeded and prints the measured
value next to each budget.
"""
import argparse
import json
import os
import shutil
import subprocess
import sys
import tarfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LUA = os.environ.get("LUA") or ("lua5.4" if shutil.which("lua5.4") else "lua")

# (section, key, comparison, threshold, note)
BUDGETS = [
    ("luamake", "startup_ms", "<=", 50, "LuaMake process startup"),
    ("luamake", "noop_median_s", "<=", 0.10, "10-TU native no-op build"),
    ("luamake", "noop_cc_calls", "==", 0, "compiler/linker invocations on a no-op build"),
    ("luamake", "noop_rewrites_cache", "==", False, "cache.lua rewritten on a no-op"),
    ("luamake", "noop_rewrites_toolchain", "==", False, "toolchain.lua rewritten on a no-op"),
    ("luamake", "noop_rewrites_compile_commands", "==", False, "compile_commands.json rewritten on a no-op"),
    ("luamake", "single_edit_cc_calls", "<=", 3, "compiler invocations for a one-file edit + link"),
    ("luamake", "single_edit_s", "<=", 0.50, "one-file incremental rebuild"),
    ("luamake", "header_edit_s", "<=", 0.80, "shared-header rebuild"),
    ("luamake", "clean_j4_s", "<=", 1.0, "clean -j4 build of the 10-TU fixture"),
    ("termlib_micro_us", "render full paint 200x60", "<=", 2000, "full-screen render"),
    ("termlib_micro_us", "render diff 5 cells", "<=", 1600, "diff render"),
    ("termlib_micro_us", "render regional diff", "<=", 100, "regional diff render"),
    ("termlib_micro_us", "app headless frame", "<=", 6000, "headless app frame"),
    ("termlib_micro_us", "list draw 10k items", "<=", 3500, "virtualized list draw"),
    ("termlib_micro_us", "scroll view draw", "<=", 500, "scroll view draw"),
    ("termlib_micro_us", "box layout 50 children", "<=", 700, "layout pass"),
    ("termlib_micro_us", "peak_mb", "<=", 20, "micro-benchmark peak RSS"),
    ("idle_loop", "us_per_tick", "<=", 1.2, "idle app loop CPU/tick"),
    ("idle_loop", "size_calls", "<=", 350, "terminal size polls per 3000 idle ticks"),
    ("workloads", "input plain 3KB chunk", "<=", 5000, "unbracketed plain input burst"),
    ("workloads", "input mixed 5KB", "<=", 3000, "mixed key/mouse input burst"),
    ("workloads", "input bracketed paste 5KB", "<=", 50, "bracketed paste burst"),
    ("workloads", "screen fill+box 120x40", "<=", 1000, "background fill + border"),
    ("workloads", "screen render ASCII 120x40", "<=", 1000, "ASCII full frame render"),
    ("workloads", "screen render WIDE/UNICODE 80x24", "<=", 500, "Unicode full frame render"),
    ("workloads", "list draw 200k unicode rows", "<=", 3000, "Unicode virtualized list draw"),
    ("workloads", "virtuallist 1M styled rows", "<=", 2000, "1M-row styled virtual list"),
    ("workloads", "table draw 100k rows", "<=", 1200, "100k-row table draw"),
    ("workloads", "editor draw 5k lines", "<=", 1500, "editor drawport on a 5k-line document"),
    ("workloads", "editor scroll page 5k lines", "<=", 2000, "editor page scroll"),
    ("workloads", "editor insert 100 chars", "<=", 50000, "100 inserts + undo"),
    ("workloads", "unicode sanitize ASCII 1.3KB", "<=", 100, "ASCII sanitize fast path"),
    ("workloads", "unicode fit 1.3KB", "<=", 100, "ASCII fit fast path"),
    ("workloads", "app realistic 120 frames", "<=", 600000, "realistic headless app workload"),
    ("workloads", "peak_mb", "<=", 90, "workload peak RSS"),
    ("studio", "startup_s", "<=", 0.20, "Studio startup to first output"),
    ("studio", "idle_cpu_s_per_2s", "<=", 0.15, "Studio idle CPU per 2 s"),
    ("studio", "rss_kb", "<=", 12288, "Studio RSS on a minimal project"),
]

DIST_BUDGETS = [
    ("termlib", 4 * 1024 * 1024, 600),
    ("luamake", 300 * 1024, 160),
]


def compare(value, op, threshold):
    if op == "==":
        return value == threshold
    if op == "<=":
        return value <= threshold
    raise ValueError(op)


def run_benchmark(repeat):
    out = subprocess.run([sys.executable, str(ROOT / "benchmarks/product_bench.py"),
                          "--repeat", str(repeat), "--json"],
                         cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    if out.returncode != 0:
        print(out.stdout)
        raise SystemExit("product_bench failed")
    return json.loads(out.stdout)


def check_distribution(results):
    subprocess.run([LUA, str(ROOT / "tools/dist.lua"), "package"], cwd=ROOT,
                   check=True, stdout=subprocess.DEVNULL)
    dist = ROOT / "build/dist"
    for prefix, max_bytes, max_members in DIST_BUDGETS:
        archives = sorted(p for p in dist.glob(prefix + "-*.tar.gz")
                          if not (prefix == "termlib" and p.name.startswith("termlib-native-")))
        if len(archives) != 1:
            results.append({"section": "distribution", "key": prefix + " archive",
                            "value": len(archives), "op": "==", "budget": 1, "ok": False})
            continue
        archive = archives[0]
        with tarfile.open(archive, "r:gz") as tf:
            members = tf.getmembers()
        names = [m.name for m in members]
        clean = not any(("build/" in n or ".luamake/" in n or ".xmake/" in n
                         or "__pycache__/" in n or "compile_commands.json" in n.split("/")
                         or n.endswith((".pyc", ".pyo")))
                        for n in names)
        results.append({"section": "distribution", "key": prefix + " archive size",
                        "value": archive.stat().st_size, "op": "<=", "budget": max_bytes,
                        "ok": archive.stat().st_size <= max_bytes})
        results.append({"section": "distribution", "key": prefix + " archive members",
                        "value": len(members), "op": "<=", "budget": max_members,
                        "ok": len(members) <= max_members})
        results.append({"section": "distribution", "key": prefix + " archive excludes build/cache",
                        "value": clean, "op": "==", "budget": True, "ok": clean})


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--repeat", type=int, default=2)
    ap.add_argument("--bench-json", default=None,
                    help="check an existing product_bench JSON instead of re-running")
    ap.add_argument("--skip-distribution", action="store_true")
    ap.add_argument("--json", action="store_true")
    args = ap.parse_args()
    data = json.loads(Path(args.bench_json).read_text()) if args.bench_json else run_benchmark(args.repeat)
    results = []
    for section, key, op, budget, note in BUDGETS:
        value = data.get(section, {}).get(key)
        ok = value is not None and compare(value, op, budget)
        results.append({"section": section, "key": key, "value": value, "op": op,
                        "budget": budget, "ok": ok, "note": note})
    if not args.skip_distribution:
        check_distribution(results)
    failed = [r for r in results if not r["ok"]]
    if args.json:
        print(json.dumps({"results": results, "failed": len(failed)}, indent=2, sort_keys=True))
    else:
        for r in results:
            status = "PASS" if r["ok"] else "FAIL"
            suffix = (" — " + r["note"]) if r.get("note") else ""
            print("%s %-12s %-35s %-22s %s %s%s" % (
                status, r["section"], r["key"], r["op"] + " " + str(r["budget"]),
                "measured", r["value"], suffix))
        print("product budgets: %d passed, %d failed" % (len(results) - len(failed), len(failed)))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
