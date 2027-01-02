#!/usr/bin/env python3
"""Compare PUC Lua and a packaged LuaNC app on the real LuaMake Studio target."""

import argparse
import hashlib
import io
import os
import random
import shutil
import statistics
import subprocess
import tarfile
import tempfile
import time


def main():
    default_repo = os.path.abspath(os.path.join(os.path.dirname(__file__), "../.."))
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo", default=default_repo)
    parser.add_argument("--puc", required=True, help="path to the PUC Lua executable")
    parser.add_argument("--package-run", required=True, help="path to the package's run executable")
    parser.add_argument("--samples", type=int, default=5)
    parser.add_argument("--seed", type=int, default=4293151)
    args = parser.parse_args()
    if args.samples < 1:
        parser.error("--samples must be positive")

    archive = subprocess.run(
        ["git", "-C", args.repo, "archive", "HEAD"], check=True, stdout=subprocess.PIPE
    ).stdout
    rng = random.Random(args.seed)
    base = tempfile.mkdtemp(prefix="luanc-studio-bench-")
    home = os.path.join(base, "home")
    os.makedirs(home)
    env = {"PATH": "/usr/bin:/bin", "HOME": home}

    def extract(dest):
        os.makedirs(dest)
        with tarfile.open(fileobj=io.BytesIO(archive), mode="r:") as tf:
            tf.extractall(dest, filter="data")

    def run(mode, dest):
        if mode == "puc":
            cmd = [args.puc, "bin/luamake", "-F", "build", "studio"]
        else:
            cmd = [args.package_run, "-F", "build", "studio"]
        started = time.perf_counter()
        proc = subprocess.run(cmd, cwd=dest, env=env, stdout=subprocess.PIPE,
                              stderr=subprocess.PIPE)
        elapsed = time.perf_counter() - started
        if proc.returncode:
            raise RuntimeError(
                f"{mode} failed ({proc.returncode}): "
                + proc.stderr.decode(errors="replace")[-2000:]
            )
        output = proc.stdout
        artifact = os.path.join(dest, "build/bin/studio")
        with open(artifact, "rb") as stream:
            digest = hashlib.sha256(stream.read()).hexdigest()
        return elapsed, output, digest

    cold = []
    cold_pairs = []
    order_log = []
    cold_root = os.path.join(base, "cold")
    extract(cold_root)
    for _ in range(args.samples):
        order = ["puc", "package"]
        rng.shuffle(order)
        order_log.append(",".join(order))
        pair = []
        for mode in order:
            shutil.rmtree(os.path.join(cold_root, "build"), ignore_errors=True)
            item = (mode, *run(mode, cold_root))
            cold.append(item)
            pair.append(item)
        if pair[0][2:] != pair[1][2:]:
            raise RuntimeError(
                f"cold output mismatch: {[(item[0], item[3]) for item in pair]}"
            )
        cold_pairs.append(pair)

    warm_root = os.path.join(base, "warm")
    extract(warm_root)
    prime = run("puc", warm_root)
    warm_order = ["puc", "package"] * args.samples
    rng.shuffle(warm_order)
    warm = [(mode, *run(mode, warm_root)) for mode in warm_order]
    for mode, _, output, digest in warm:
        if output != prime[1] or digest != prime[2]:
            raise RuntimeError(f"warm/{mode} output or artifact mismatch: {digest}")

    for label, rows in (("cold", cold), ("warm-fresh-process", warm)):
        for mode in ("puc", "package"):
            values = [row[1] for row in rows if row[0] == mode]
            print(label, mode,
                  "samples_seconds=" + ",".join(f"{value:.6f}" for value in values),
                  "median_seconds=" + f"{statistics.median(values):.6f}")
    print("cold_order=" + ";".join(order_log))
    print("warm_order=" + ",".join(warm_order))
    print("output=" + prime[1].decode(errors="replace").strip())
    print("studio_sha256=" + prime[2])
    print("scratch=" + base)


if __name__ == "__main__":
    main()
