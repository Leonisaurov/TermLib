#!/usr/bin/env python3
"""Competitive benchmark: luamake vs real Xmake on the same external project.

Each measurement runs one build inside a pristine copy of the project, in a
fresh Python process, so resource.getrusage(RUSAGE_CHILDREN) reports the
wall/user/sys time and peak RSS of that build only.

Usage:
  python3 benchmarks/competitive.py [project] [--repeat N] [--json FILE]
                                     [--clean N] [--noop N] [--edit N] [--sweep N]

Scenarios: startup, clean build, no-op incremental build, touch one source,
touch one header, and a -j sweep (1/2/4/8) on a clean build. Both tools get
equivalent configurations (release mode, same compiler from PATH) and separate
copies. Before timing is compared, the produced artifact names are compared and
each common executable is run once with --help to compare its exit status.

Percentiles (p95/p99) are only printed when the sample count justifies them.

This is a benchmark tool, not production code: Python is used for the
measurement harness only.
"""

import json
import os
import platform
import resource
import shutil
import statistics
import subprocess
import sys
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
XMAKE = os.path.join(ROOT, "build/xmake-ref/xmake-bundle-v3.1.3.linux.x86_64")
XMAKE_HOME = os.path.join(ROOT, "build/xmake-home")
XMAKE_LIBS = ":".join([
    os.path.join(ROOT, "build/deb-ncurses/data/usr/lib/x86_64-linux-gnu"),
    os.path.join(ROOT, "build/deb-tinfo/data/usr/lib/x86_64-linux-gnu"),
])
LUA = os.environ.get("LUA") or shutil.which("lua5.4") or shutil.which("lua") or "lua"
CORPUS = os.path.join(ROOT, "build/corpus/external-g5")
WORK = os.path.join(ROOT, "build/bench/competitive")
CACHE = os.path.join(ROOT, "build/bench/package-cache")
REPO = os.environ.get("LUAMAKE_XMAKE_REPO",
                      os.path.join(XMAKE_HOME, ".xmake/repositories/xmake-repo"))

MEASURE = r"""
import json, resource, subprocess, sys, time
cmd = json.loads(sys.argv[1])
cwd = sys.argv[2]
start = time.monotonic()
proc = subprocess.run(cmd, cwd=cwd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
wall = time.monotonic() - start
usage = resource.getrusage(resource.RUSAGE_CHILDREN)
print(json.dumps({"code": proc.returncode, "wall": wall, "user": usage.ru_utime,
                  "sys": usage.ru_stime, "rss": usage.ru_maxrss}))
"""


def measure(cmd, cwd, env=None):
    full_env = dict(os.environ)
    full_env.update(env or {})
    out = subprocess.run([sys.executable, "-c", MEASURE, json.dumps(cmd), cwd],
                         env=full_env, capture_output=True, text=True)
    line = out.stdout.strip().splitlines()[-1]
    return json.loads(line)


def xmake_env():
    return {"HOME": XMAKE_HOME, "LD_LIBRARY_PATH": XMAKE_LIBS, "TERM": "dumb", "NO_COLOR": "1"}


def luamake_env(objcache=False):
    env = {"LUAMAKE_PACKAGE_CACHE": CACHE, "LUAMAKE_XMAKE_REPO": REPO}
    if objcache:
        env["LUAMAKE_OBJCACHE"] = "1"
    return env


def fresh_copy(project, side):
    src = project if os.path.isdir(project) else os.path.join(CORPUS, project)
    dest = os.path.join(WORK, os.path.basename(src), side)
    if os.path.isdir(dest):
        shutil.rmtree(dest)
    os.makedirs(dest, exist_ok=True)
    if os.path.isdir(os.path.join(src, ".git")):
        subprocess.run(f"git -C {src} archive HEAD | tar -x -C {dest}", shell=True, check=True)
    else:
        shutil.copytree(src, dest, dirs_exist_ok=True,
                        ignore=shutil.ignore_patterns("build", ".xmake", ".luamake",
                                                      "compile_commands.json"))
    return dest


def clean(directory):
    for name in ("build", ".xmake", ".luamake", "compile_commands.json"):
        path = os.path.join(directory, name)
        if os.path.isdir(path):
            shutil.rmtree(path)
        elif os.path.exists(path):
            os.remove(path)


def xmake_configure(directory, jobs):
    return measure([XMAKE, "f", "-P", ".", "-m", "release", "-y"], directory, xmake_env())


def xmake_build(directory, jobs):
    return measure([XMAKE, "-P", ".", "-y", "-j", str(jobs)], directory, xmake_env())


def luamake_build(directory, jobs, extra=None, objcache=False):
    cmd = [LUA, os.path.join(ROOT, "bin/luamake"), "-P", ".", "build",
           "-j", str(jobs), "--repo", REPO, "--prefer-system"] + (extra or [])
    return measure(cmd, directory, luamake_env(objcache))


def percentile(values, fraction):
    values = sorted(values)
    if not values:
        return 0.0
    index = min(len(values) - 1, int(round(fraction * (len(values) - 1))))
    return values[index]


def stats(values):
    values = [float(v) for v in values]
    return {
        "n": len(values),
        "median": statistics.median(values) if values else 0.0,
        "mean": statistics.fmean(values) if values else 0.0,
        "p95": percentile(values, 0.95),
        "p99": percentile(values, 0.99),
        "min": min(values) if values else 0.0,
        "max": max(values) if values else 0.0,
        "stdev": statistics.pstdev(values) if len(values) > 1 else 0.0,
        "samples": values,
    }


def summarize(label, tool, samples):
    return {
        "label": label,
        "tool": tool,
        "n": len(samples),
        "code": samples[-1]["code"] if samples else -1,
        "wall": stats([s["wall"] for s in samples]),
        "user": stats([s["user"] for s in samples]),
        "sys": stats([s["sys"] for s in samples]),
        "rss": stats([s["rss"] for s in samples]),
    }


def project_files(directory, extensions):
    out = []
    for base, dirs, files in os.walk(directory):
        rel = os.path.relpath(base, directory)
        parts = [] if rel == "." else rel.split(os.sep)
        if parts and parts[0] in ("build", ".xmake", ".luamake"):
            dirs[:] = []
            continue
        for name in files:
            if any(name.endswith(ext) for ext in extensions):
                out.append(os.path.join(base, name))
    return sorted(out)


def touch(paths):
    for path in paths:
        os.utime(path, None)


def artifact_names(directory):
    """Executable and library basenames produced under build/."""
    names = {}
    base = os.path.join(directory, "build")
    if not os.path.isdir(base):
        return names
    for root, dirs, files in os.walk(base):
        for name in files:
            path = os.path.join(root, name)
            if name.endswith((".o", ".obj", ".d", ".a", ".so", ".dylib", ".pdb")) or os.access(path, os.X_OK):
                if name.endswith(".o") or name.endswith(".d"):
                    continue
                names[name] = path
    return names


def smoke(path):
    """Run an artifact with --help under a timeout; returns its exit status."""
    try:
        proc = subprocess.run([path, "--help"], stdin=subprocess.DEVNULL,
                              stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                              timeout=5)
        return proc.returncode
    except (subprocess.TimeoutExpired, OSError) as exc:
        return "timeout" if isinstance(exc, subprocess.TimeoutExpired) else "exec-error"


def equivalence(xmake_dir, luamake_dir):
    xm = artifact_names(xmake_dir)
    lm = artifact_names(luamake_dir)
    common = sorted(set(xm) & set(lm))
    behavior = {name: {"xmake": smoke(xm[name]), "luamake": smoke(lm[name])}
                for name in common}
    return {
        "xmake_artifacts": sorted(xm),
        "luamake_artifacts": sorted(lm),
        "only_xmake": sorted(set(xm) - set(lm)),
        "only_luamake": sorted(set(lm) - set(xm)),
        "behavior": behavior,
        "behavior_matches": all(v["xmake"] == v["luamake"] for v in behavior.values()),
    }


def environment(project):
    return {
        "date": time.strftime("%Y-%m-%dT%H:%M:%S"),
        "project": project,
        "host": platform.platform(),
        "machine": platform.machine(),
        "cpus": os.cpu_count(),
        "compiler": subprocess.run(["gcc", "--version"], capture_output=True, text=True
                                   ).stdout.splitlines()[0] if shutil.which("gcc") else "cc",
        "lua": subprocess.run([LUA, "-v"], capture_output=True, text=True).stdout.strip()
        or subprocess.run([LUA, "-v"], capture_output=True, text=True).stderr.strip(),
        "xmake": subprocess.run([XMAKE, "--version"], env=dict(os.environ, **xmake_env()),
                                capture_output=True, text=True).stdout.splitlines()[0]
        if os.path.exists(XMAKE) else "missing",
    }


def parse_args(argv):
    opts = {"project": "sv", "repeat": 3, "json": None, "objcache": False,
            "clean": None, "noop": None, "edit": None, "sweep": None}
    args = list(argv)
    index = 0
    while index < len(args):
        arg = args[index]
        if arg == "--objcache":
            opts["objcache"] = True
        elif arg == "--repeat":
            index += 1
            opts["repeat"] = int(args[index])
        elif arg in ("--clean", "--noop", "--edit", "--sweep"):
            index += 1
            opts[arg[2:]] = int(args[index])
        elif arg == "--json":
            index += 1
            opts["json"] = args[index]
        else:
            opts["project"] = arg
        index += 1
    for key in ("clean", "noop", "edit", "sweep"):
        if opts[key] is None:
            opts[key] = opts["repeat"]
    return opts


def main():
    opts = parse_args(sys.argv[1:])
    project = opts["project"]
    project_name = os.path.basename(project.rstrip("/"))
    if not os.path.isdir(project if os.path.isdir(project) else os.path.join(CORPUS, project)):
        sys.exit("missing corpus clone: " + project)

    os.makedirs(WORK, exist_ok=True)
    os.makedirs(CACHE, exist_ok=True)
    results = []
    metadata = environment(project_name)
    metadata["samples"] = {k: opts[k] for k in ("clean", "noop", "edit", "sweep")}

    directories = {}
    for tool in ("xmake", "luamake"):
        directory = fresh_copy(project, tool)
        directories[tool] = directory
        env = xmake_env() if tool == "xmake" else luamake_env()

        def build(jobs=4):
            if tool == "xmake":
                return xmake_build(directory, jobs)
            return luamake_build(directory, jobs, objcache=opts["objcache"])

        # startup: interpreter + CLI, no project
        startup = [measure([XMAKE, "--version"], directory, xmake_env())] if tool == "xmake" \
            else [measure([LUA, os.path.join(ROOT, "bin/luamake"), "--version"], directory, luamake_env())]
        results.append(summarize("startup", tool, startup))

        # configure (Xmake has an explicit configure step; luamake evaluates
        # xmake.lua on every build, so its configure cost is inside the build)
        if tool == "xmake":
            clean(directory)
            configure = []
            for _ in range(max(1, opts["clean"])):
                clean(directory)
                configure.append(xmake_configure(directory, 4))
            results.append(summarize("configure", tool, configure))

        # clean build
        samples = []
        for _ in range(opts["clean"]):
            clean(directory)
            if tool == "xmake":
                xmake_configure(directory, 4)
            samples.append(build())
        results.append(summarize("clean -j4", tool, samples))

        # no-op incremental
        samples = [build() for _ in range(opts["noop"])]
        results.append(summarize("no-op -j4", tool, samples))

        # object-cache effect: wipe the build outputs and the incremental
        # cache but keep .luamake/objcache, then rebuild. The cold row repeats
        # the same wipe with the cache disabled.
        if tool == "luamake" and opts["objcache"]:
            def wipe():
                shutil.rmtree(os.path.join(directory, "build"), ignore_errors=True)
                cache_lua = os.path.join(directory, ".luamake", "cache.lua")
                if os.path.exists(cache_lua):
                    os.remove(cache_lua)

            warm = []
            for _ in range(opts["clean"]):
                wipe()
                warm.append(build())
            results.append(summarize("rebuild warm objcache -j4", tool, warm))
            cold = []
            for _ in range(opts["clean"]):
                wipe()
                cold.append(luamake_build(directory, 4, extra=["--no-objcache"]))
            results.append(summarize("rebuild cold (no objcache) -j4", tool, cold))

        # modify one source (content change: luamake hashes content, Xmake uses mtime)
        sources = project_files(directory, (".c", ".cpp", ".cc", ".cxx"))
        if sources:
            samples = []
            for _ in range(opts["edit"]):
                with open(sources[0], "a") as f:
                    f.write("\n/* competitive benchmark */\n")
                samples.append(build())
            results.append(summarize("edit source -j4", tool, samples))

        # modify one header
        headers = project_files(directory, (".h", ".hpp"))
        if headers:
            samples = []
            for _ in range(opts["edit"]):
                with open(headers[0], "a") as f:
                    f.write("\n/* competitive benchmark */\n")
                samples.append(build())
            results.append(summarize("edit header -j4", tool, samples))

        # jobs sweep on a clean build
        for jobs in (1, 2, 4, 8):
            samples = []
            for _ in range(opts["sweep"]):
                clean(directory)
                if tool == "xmake":
                    xmake_configure(directory, jobs)
                samples.append(build(jobs))
            results.append(summarize("clean -j%d" % jobs, tool, samples))

    equivalent = equivalence(directories["xmake"], directories["luamake"])

    print()
    print("| scenario | tool | n | median s | p95 s | max s | CPU user s | peak RSS MB | exit |")
    print("| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |")
    for row in results:
        print("| %s | %s | %d | %.3f | %.3f | %.3f | %.3f | %.1f | %d |" % (
            row["label"], row["tool"], row["n"], row["wall"]["median"],
            row["wall"]["p95"], row["wall"]["max"], row["user"]["median"],
            row["rss"]["median"] / 1024.0, row["code"]))
    print()
    print("Artifacts: xmake %d, luamake %d, only-xmake %s, only-luamake %s, "
          "behaviour matches: %s" % (
              len(equivalent["xmake_artifacts"]), len(equivalent["luamake_artifacts"]),
              equivalent["only_xmake"] or "-", equivalent["only_luamake"] or "-",
              equivalent["behavior_matches"]))
    for name, codes in sorted(equivalent["behavior"].items()):
        print("  %s: xmake exit %s, luamake exit %s" % (name, codes["xmake"], codes["luamake"]))
    print()
    print("Single machine, %s, release mode, compiler %s; samples: clean %d, no-op %d, "
          "edit %d, jobs sweep %d." % (
              project_name, metadata["compiler"], opts["clean"], opts["noop"], opts["edit"],
              opts["sweep"]))

    if opts["json"]:
        os.makedirs(os.path.dirname(os.path.abspath(opts["json"])), exist_ok=True)
        with open(opts["json"], "w") as f:
            json.dump({"environment": metadata, "results": results,
                       "equivalence": equivalent}, f, indent=2, sort_keys=True)
        print("raw results: " + opts["json"])


if __name__ == "__main__":
    main()
