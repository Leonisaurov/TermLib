#!/usr/bin/env python3
"""Competitive benchmark: luamake vs real Xmake on the same external project.

Each measurement runs one build inside a pristine copy of the project, in a
fresh Python process, so resource.getrusage(RUSAGE_CHILDREN) reports the
wall/user/sys time and peak RSS of that build only.

Usage:
  python3 benchmarks/competitive.py [project] [--repeat N]

Scenarios: clean build, no-op incremental build, touch one source, touch one
header, and a -j sweep (1/2/4/8) on a clean build. Both tools get equivalent
configurations (release mode, same compiler from PATH) and separate copies.

This is a benchmark tool, not production code: Python is used for the
measurement harness only.
"""

import json
import os
import shutil
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
XMAKE = os.path.join(ROOT, "build/xmake-ref/xmake-bundle-v3.1.3.linux.x86_64")
XMAKE_HOME = os.path.join(ROOT, "build/xmake-home")
XMAKE_LIBS = ":".join([
    os.path.join(ROOT, "build/deb-ncurses/data/usr/lib/x86_64-linux-gnu"),
    os.path.join(ROOT, "build/deb-tinfo/data/usr/lib/x86_64-linux-gnu"),
])
LUA = shutil.which("lua5.4") or "lua"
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


def luamake_env():
    return {"LUAMAKE_PACKAGE_CACHE": CACHE, "LUAMAKE_XMAKE_REPO": REPO}


def fresh_copy(project, side):
    src = os.path.join(CORPUS, project)
    dest = os.path.join(WORK, project, side)
    if os.path.isdir(dest):
        shutil.rmtree(dest)
    os.makedirs(dest, exist_ok=True)
    subprocess.run(f"git -C {src} archive HEAD | tar -x -C {dest}", shell=True, check=True)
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


def luamake_build(directory, jobs):
    return measure([LUA, os.path.join(ROOT, "bin/luamake"), "-P", ".", "build",
                    "-j", str(jobs), "--repo", REPO, "--prefer-system"],
                   directory, luamake_env())


def median(values):
    values = sorted(values)
    return values[len(values) // 2]


def summarize(label, tool, samples):
    return {
        "label": label,
        "tool": tool,
        "wall": median([s["wall"] for s in samples]),
        "user": median([s["user"] for s in samples]),
        "sys": median([s["sys"] for s in samples]),
        "rss": median([s["rss"] for s in samples]),
        "code": samples[-1]["code"],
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


def main():
    project = "sv"
    repeat = 3
    args = sys.argv[1:]
    index = 0
    while index < len(args):
        if args[index] == "--repeat":
            index += 1
            repeat = int(args[index])
        else:
            project = args[index]
        index += 1
    if not os.path.isdir(os.path.join(CORPUS, project)):
        sys.exit("missing corpus clone: " + project)

    os.makedirs(WORK, exist_ok=True)
    os.makedirs(CACHE, exist_ok=True)
    results = []

    for tool in ("xmake", "luamake"):
        directory = fresh_copy(project, tool)
        env = xmake_env() if tool == "xmake" else luamake_env()

        def build(jobs=4):
            if tool == "xmake":
                return xmake_build(directory, jobs)
            return luamake_build(directory, jobs)

        # configure (xmake only; luamake reads the project on each build)
        if tool == "xmake":
            clean(directory)
            xmake_configure(directory, 4)

        # clean build
        samples = []
        for _ in range(repeat):
            clean(directory)
            if tool == "xmake":
                xmake_configure(directory, 4)
            samples.append(build())
        results.append(summarize("clean -j4", tool, samples))

        # no-op incremental
        samples = [build() for _ in range(repeat)]
        results.append(summarize("no-op -j4", tool, samples))

        # modify one source (content change: luamake hashes content, Xmake uses mtime)
        sources = project_files(directory, (".c", ".cpp", ".cc", ".cxx"))
        if sources:
            samples = []
            for _ in range(repeat):
                with open(sources[0], "a") as f:
                    f.write("\n/* competitive benchmark */\n")
                samples.append(build())
            results.append(summarize("edit source -j4", tool, samples))

        # modify one header
        headers = project_files(directory, (".h", ".hpp"))
        if headers:
            samples = []
            for _ in range(repeat):
                with open(headers[0], "a") as f:
                    f.write("\n/* competitive benchmark */\n")
                samples.append(build())
            results.append(summarize("edit header -j4", tool, samples))

        # jobs sweep on a clean build (one run per point)
        for jobs in (1, 2, 4, 8):
            clean(directory)
            if tool == "xmake":
                xmake_configure(directory, jobs)
            results.append(summarize("clean -j%d" % jobs, tool, [build(jobs)]))

    print()
    print("| scenario | tool | wall s | user s | sys s | peak RSS MB | exit |")
    print("| --- | --- | ---: | ---: | ---: | ---: | ---: |")
    for row in results:
        print("| %s | %s | %.3f | %.3f | %.3f | %.1f | %d |" % (
            row["label"], row["tool"], row["wall"], row["user"], row["sys"],
            row["rss"] / 1024.0, row["code"]))
    print()
    print("Single machine, %s, release mode, compiler %s; medians of %d runs "
          "(jobs sweep: one run per point)." % (
              project, shutil.which("gcc") or "cc", repeat))


if __name__ == "__main__":
    main()
