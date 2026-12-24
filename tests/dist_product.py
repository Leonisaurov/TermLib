#!/usr/bin/env python3
"""Distribution onboarding smoke test (no external dependencies).

Builds both source candidates from the current checkout, verifies repeated
packaging is byte-identical, installs luamake from the unpacked archive into
a prefix with spaces, creates/builds/runs/tests/packages/relocates a project,
checks reinstall/upgrade and removes every installed file.

    python3 tests/dist_product.py [--keep]
"""
import hashlib
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LUA = os.environ.get("LUA", "lua5.4")
KEEP = "--keep" in sys.argv


def run(cmd, cwd=None, env=None, check=True):
    p = subprocess.run(cmd, cwd=cwd, env=env, stdout=subprocess.PIPE,
                       stderr=subprocess.STDOUT, text=True)
    if check and p.returncode != 0:
        print(p.stdout)
        raise SystemExit("FAILED: " + " ".join(str(c) for c in cmd))
    return p


def sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def main():
    work = Path(tempfile.mkdtemp(prefix="termlib-dist-product-"))
    ok = True
    def check(name, cond, detail=""):
        nonlocal ok
        print(("PASS " if cond else "FAIL ") + name + ((" — " + detail) if detail and not cond else ""))
        ok = ok and cond

    try:
        # Package twice and compare both archives.
        run([LUA, "tools/dist.lua", "package"], cwd=ROOT)
        dist = ROOT / "build/dist"
        sums1 = (dist / "SHA256SUMS").read_text()
        terms = sorted(dist.glob("termlib-*.tar.gz"))
        luamas = sorted(dist.glob("luamake-*.tar.gz"))
        check("package creates termlib and luamake archives", len(terms) == 1 and len(luamas) == 1)
        h1 = (sha(terms[0]), sha(luamas[0]))
        run([LUA, "tools/dist.lua", "package"], cwd=ROOT)
        sums2 = (dist / "SHA256SUMS").read_text()
        h2 = (sha(terms[0]), sha(luamas[0]))
        check("repeat package is byte-identical", sums1 == sums2 and h1 == h2)

        # Unpack the standalone luamake archive and install from it.
        unpack = work / "unpacked luamake"
        unpack.mkdir()
        run(["tar", "-xzf", str(luamas[0]), "-C", str(unpack)])
        root2 = unpack / "luamake-0.5.0-dev"
        check("unpacked luamake layout", (root2 / "bin/luamake").exists()
              and (root2 / "tools/dist.lua").exists())
        prefix = work / "prefix with spaces"
        env = dict(os.environ, LUA=LUA, NO_COLOR="1")
        run([LUA, str(root2 / "tools/dist.lua"), "install", str(prefix)], cwd=root2, env=env)
        luamake = prefix / "bin/luamake"
        ver = run([LUA, str(luamake), "--version"], env=env).stdout.strip()
        check("installed luamake reports version", ver.startswith("luamake "), ver)
        installed_count = sum(1 for _ in prefix.rglob("*") if _.is_file())
        check("install populated prefix", installed_count > 20, str(installed_count))

        # Create and exercise a project using ONLY the installed luamake.
        proj = work / "new project"
        run([LUA, str(luamake), "init", str(proj), "--name", "demo"], env=env)
        check("init created project", (proj / "xmake.lua").exists() and (proj / "src/demo.lua").exists())
        run([LUA, str(luamake), "build"], cwd=proj, env=env)
        out = run([LUA, str(luamake), "run"], cwd=proj, env=env).stdout
        check("run prints greeting", "Hello, TermLib!" in out, out)
        out = run([LUA, str(luamake), "test"], cwd=proj, env=env).stdout
        check("test target passes", "tests ok" in out, out)
        run([LUA, str(luamake), "package"], cwd=proj, env=env)
        archive = proj / "build/demo-0.1.0.tar.gz"
        check("package archive created", archive.exists())
        moved = work / "relocated project"
        moved.mkdir()
        run(["tar", "-xzf", str(archive), "-C", str(moved)])
        run([LUA, str(luamake), "build"], cwd=moved, env=env)
        out = run([LUA, str(luamake), "run"], cwd=moved, env=env).stdout
        check("relocated package builds and runs", "Hello, TermLib!" in out, out)
        listing = run(["tar", "-tzf", str(archive)]).stdout.splitlines()
        check("package has no build/cache outputs", not any("build/" in x or ".luamake" in x for x in listing))
        json_out = run([LUA, str(luamake), "inspect", "--json"], cwd=moved, env=env).stdout
        check("inspect --json works", '"run_target"' in json_out and '"targets"' in json_out)

        # Reinstall is idempotent/upgrade-safe and uninstall removes all files.
        run([LUA, str(root2 / "tools/dist.lua"), "install", str(prefix)], cwd=root2, env=env)
        run([LUA, str(root2 / "tools/dist.lua"), "uninstall", str(prefix)], cwd=root2, env=env)
        leftovers = [p for p in prefix.rglob("*") if p.is_file()]
        check("uninstall leaves no installed files", not leftovers, str(leftovers[:3]))
        run([LUA, str(root2 / "tools/dist.lua"), "install", str(prefix)], cwd=root2, env=env)
        check("reinstall after uninstall works",
              run([LUA, str(luamake), "--version"], env=env).returncode == 0)

        # Verify the unpacked archive manifest.
        verified = run([LUA, str(root2 / "tools/dist.lua"), "verify", str(root2)], cwd=root2, env=env).stdout
        check("archive MANIFEST.sha256 verifies", "verified" in verified.lower(), verified[-200:])
    finally:
        if KEEP:
            print("kept:", work)
        else:
            shutil.rmtree(work, ignore_errors=True)
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
