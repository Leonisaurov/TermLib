#!/usr/bin/env python3
"""Distribution onboarding smoke test (no third-party dependencies).

Builds both source candidates from the current checkout, verifies reproducible
archives (byte-identical across repeated runs and caller umasks, normalized tar
metadata, deterministic SHA256SUMS), verifies their manifests, installs
luamake from the unpacked archive into a prefix with spaces, creates/builds/
runs/tests/packages/relocates a project, exercises install upgrade/repair,
manifest path-confinement checks, uninstall/reinstall and archive size budgets.

    python3 tests/dist_product.py [--keep]

Suitable for the mandatory integration distribution job: it needs only Lua,
POSIX tar and Python 3, works in an isolated temporary directory, and leaves
no installed files behind.
"""
import hashlib
import os
import shutil
import subprocess
import sys
import tarfile
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LUA = os.environ.get("LUA") or ("lua5.4" if shutil.which("lua5.4") else "lua")
KEEP = "--keep" in sys.argv

# Product distribution-size budgets (also documented in docs/PRODUCT_BUDGETS.md).
TERMLIB_ARCHIVE_MAX_BYTES = 4 * 1024 * 1024
LUAMAKE_ARCHIVE_MAX_BYTES = 300 * 1024
TERMLIB_ARCHIVE_MAX_MEMBERS = 600
LUAMAKE_ARCHIVE_MAX_MEMBERS = 160


def run(cmd, cwd=None, env=None, check=True, umask=None):
    def applied():
        if umask is not None:
            os.umask(umask)
    p = subprocess.run(cmd, cwd=cwd, env=env, stdout=subprocess.PIPE,
                       stderr=subprocess.STDOUT, text=True, preexec_fn=applied if umask is not None else None)
    if check and p.returncode != 0:
        print(p.stdout)
        raise SystemExit("FAILED: " + " ".join(str(c) for c in cmd))
    return p


def sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def archive_members(path):
    with tarfile.open(path, "r:gz") as tf:
        return tf.getmembers()


def check_archive(archive, label, check):
    members = archive_members(archive)
    names = [m.name for m in members]
    check(label + " members are sorted", names == sorted(names))
    check(label + " metadata is normalized",
          all(m.mtime == 0 and m.uid == 0 and m.gid == 0 for m in members),
          "non-zero mtime/owner")
    check(label + " modes are umask-independent",
          all(not (m.mode & 0o022) for m in members), "group/other writable member")
    check(label + " paths stay inside the archive",
          all(not n.startswith("/") and ".." not in n.split("/") for n in names))
    forbidden = ("build/", ".luamake/", ".xmake/", "__pycache__/")
    check(label + " excludes build/cache artifacts",
          not any(any(part in n for part in forbidden)
                  or "compile_commands.json" in n.split("/")
                  or n.endswith((".pyc", ".pyo")) for n in names))
    return members, names


def main():
    work = Path(tempfile.mkdtemp(prefix="termlib-dist-product-"))
    ok = True

    # Simulate a build-generated compile_commands.json (ignored by git) left
    # behind by a reference-app build: archives must still be clean.
    generated_probe = ROOT / "examples/reference/greeter/compile_commands.json"
    created_probe = not generated_probe.exists()
    if created_probe:
        generated_probe.write_text("[]\n")

    def check(name, cond, detail=""):
        nonlocal ok
        print(("PASS " if cond else "FAIL ") + name + ((" — " + detail) if detail and not cond else ""))
        ok = ok and cond

    try:
        env = dict(os.environ, LUA=LUA, NO_COLOR="1")

        # Package repeatedly, including under different caller umasks.
        run([LUA, "tools/dist.lua", "package"], cwd=ROOT, umask=0o022)
        dist = ROOT / "build/dist"
        sums1 = (dist / "SHA256SUMS").read_text()
        terms = sorted(p for p in dist.glob("termlib-*.tar.gz")
                       if not p.name.startswith("termlib-native-"))
        luamas = sorted(dist.glob("luamake-*.tar.gz"))
        check("package creates termlib and luamake archives", len(terms) == 1 and len(luamas) == 1)
        term_archive, lua_archive = terms[0], luamas[0]
        h1 = (sha(term_archive), sha(lua_archive))
        run([LUA, "tools/dist.lua", "package"], cwd=ROOT, umask=0o002)
        sums2 = (dist / "SHA256SUMS").read_text()
        h2 = (sha(term_archive), sha(lua_archive))
        check("repeat package is byte-identical across umasks",
              sums1 == sums2 and h1 == h2)
        sums_lines = dict(line.split("  ", 1)[::-1] for line in sums1.strip().splitlines())
        check("SHA256SUMS matches the archive digests",
              sums_lines.get(term_archive.name) == sha(term_archive)
              and sums_lines.get(lua_archive.name) == sha(lua_archive))
        # Concurrent packaging runs must serialize and produce the same bytes.
        p1 = subprocess.Popen([LUA, "tools/dist.lua", "package"], cwd=ROOT,
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        p2 = subprocess.Popen([LUA, "tools/dist.lua", "package"], cwd=ROOT,
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        o1, _ = p1.communicate(timeout=120)
        o2, _ = p2.communicate(timeout=120)
        check("concurrent package runs succeed",
              p1.returncode == 0 and p2.returncode == 0, (o1 or "") + (o2 or ""))
        check("concurrent package keeps archives byte-identical",
              (dist / "SHA256SUMS").read_text() == sums1)

        t_members, t_names = check_archive(term_archive, "termlib archive", check)
        l_members, l_names = check_archive(lua_archive, "luamake archive", check)
        check("termlib archive stays within the distribution budget",
              term_archive.stat().st_size <= TERMLIB_ARCHIVE_MAX_BYTES
              and len(t_members) <= TERMLIB_ARCHIVE_MAX_MEMBERS,
              "%d bytes, %d members" % (term_archive.stat().st_size, len(t_members)))
        check("luamake archive stays within the distribution budget",
              lua_archive.stat().st_size <= LUAMAKE_ARCHIVE_MAX_BYTES
              and len(l_members) <= LUAMAKE_ARCHIVE_MAX_MEMBERS,
              "%d bytes, %d members" % (lua_archive.stat().st_size, len(l_members)))

        # Unpack both archives; verify their manifests and the TermLib load.
        unpack = work / "unpacked luamake"
        unpack.mkdir()
        run(["tar", "-xzf", str(lua_archive), "-C", str(unpack)])
        root2 = unpack / "luamake-0.5.0-dev"
        check("unpacked luamake layout", (root2 / "bin/luamake").exists()
              and (root2 / "tools/dist.lua").exists())
        verified = run([LUA, str(root2 / "tools/dist.lua"), "verify", str(root2)],
                       cwd=root2, env=env).stdout
        check("luamake archive MANIFEST.sha256 verifies", "verified" in verified.lower(), verified[-200:])
        term_unpack = work / "unpacked termlib"
        term_unpack.mkdir()
        run(["tar", "-xzf", str(term_archive), "-C", str(term_unpack)])
        term_root = term_unpack / "termlib-0.5.0-dev"
        verified = run([LUA, str(term_root / "tools/dist.lua"), "verify", str(term_root)],
                       cwd=term_root, env=env).stdout
        check("termlib archive MANIFEST.sha256 verifies", "verified" in verified.lower(), verified[-200:])
        out = run([LUA, "-e", "package.path='src/?.lua;src/?/init.lua;'..package.path;"
                   "local t=require('termlib'); assert(type(t.version)=='string'); print(t.version)"],
                  cwd=term_root, env=env).stdout
        check("termlib archive loads the framework", out.strip() != "")
        # Verify rejects a tampered archive tree without touching anything.
        bad_tree = work / "bad verify tree"
        shutil.copytree(root2, bad_tree)
        with open(bad_tree / "MANIFEST.sha256", "a") as handle:
            handle.write("0" * 64 + "  ../outside\n")
        bad = run([LUA, "tools/dist.lua", "verify", str(bad_tree)], cwd=ROOT,
                  env=env, check=False)
        check("verify rejects unsafe manifest paths", bad.returncode != 0)
        shutil.rmtree(bad_tree)

        # Install from the standalone archive into a prefix with spaces.
        prefix = work / "prefix with spaces"
        run([LUA, str(root2 / "tools/dist.lua"), "install", str(prefix)], cwd=root2, env=env)
        luamake = prefix / "bin/luamake"
        ver = run([LUA, str(luamake), "--version"], env=env).stdout.strip()
        check("installed luamake reports version", ver.startswith("luamake "), ver)
        installed_count = sum(1 for _ in prefix.rglob("*") if _.is_file())
        check("install populated prefix", installed_count > 20, str(installed_count))
        manifest = prefix / "share/luamake/installed.manifest"
        lines = manifest.read_text().splitlines()
        check("install manifest has no duplicates or unsafe paths",
              len(lines) == len(set(lines))
              and all(not line.startswith("/") and ".." not in line.split("/") for line in lines))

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

        # Upgrade/repair: a v2 tree changes a file, adds one and removes one.
        user_file = prefix / "user-keep.txt"
        user_file.write_text("user data\n")
        root_v2 = work / "luamake v2"
        shutil.copytree(root2, root_v2)
        with open(root_v2 / "luamake/json.lua", "a") as handle:
            handle.write("\n-- upgrade marker v2\n")
        (root_v2 / "luamake/upgrade_marker.lua").write_text("return { version = 2 }\n")
        (root_v2 / "luamake/semver.lua").unlink()
        run([LUA, str(root_v2 / "tools/dist.lua"), "install", str(prefix)], cwd=root_v2, env=env)
        check("upgrade replaces changed files",
              "upgrade marker v2" in (prefix / "luamake/json.lua").read_text())
        check("upgrade adds new files", (prefix / "luamake/upgrade_marker.lua").exists())
        check("upgrade removes orphaned files", not (prefix / "luamake/semver.lua").exists())
        check("upgrade preserves user files", user_file.read_text() == "user data\n")
        check("upgraded luamake still runs",
              run([LUA, str(luamake), "--version"], env=env).returncode == 0)
        # Repair/rollback to the original tree restores the removed file.
        run([LUA, str(root2 / "tools/dist.lua"), "install", str(prefix)], cwd=root2, env=env)
        check("reinstall repairs the previous version",
              (prefix / "luamake/semver.lua").exists()
              and not (prefix / "luamake/upgrade_marker.lua").exists()
              and "upgrade marker v2" not in (prefix / "luamake/json.lua").read_text())

        # A tampered manifest must be rejected before deleting anything.
        outside = work / "outside-escape"
        outside.write_text("keep\n")
        good_manifest = manifest.read_text()
        manifest.write_text(good_manifest + "../outside-escape\n")
        tampered = run([LUA, str(root2 / "tools/dist.lua"), "uninstall", str(prefix)],
                       cwd=root2, env=env, check=False)
        check("uninstall rejects unsafe manifest paths", tampered.returncode != 0)
        check("unsafe manifest leaves outside files untouched", outside.exists())
        check("unsafe manifest leaves installed files in place", luamake.exists())
        manifest.write_text(good_manifest)

        # Concurrent installs serialize on the prefix lock and leave one
        # coherent installation (no mixed files, no transaction directories).
        root_v3 = work / "luamake v3"
        shutil.copytree(root2, root_v3)
        with open(root_v3 / "luamake/json.lua", "a") as handle:
            handle.write("\n-- upgrade marker v3\n")
        (root_v3 / "luamake/upgrade_marker.lua").write_text("return { version = 3 }\n")
        q1 = subprocess.Popen([LUA, str(root_v2 / "tools/dist.lua"), "install", str(prefix)],
                              cwd=root_v2, env=env, stdout=subprocess.PIPE,
                              stderr=subprocess.STDOUT, text=True)
        q2 = subprocess.Popen([LUA, str(root_v3 / "tools/dist.lua"), "install", str(prefix)],
                              cwd=root_v3, env=env, stdout=subprocess.PIPE,
                              stderr=subprocess.STDOUT, text=True)
        qo1, _ = q1.communicate(timeout=120)
        qo2, _ = q2.communicate(timeout=120)
        check("concurrent installs succeed", q1.returncode == 0 and q2.returncode == 0,
              (qo1 or "") + (qo2 or ""))
        marker_version = (prefix / "luamake/upgrade_marker.lua").read_text()
        json_text = (prefix / "luamake/json.lua").read_text()
        check("concurrent install leaves one coherent version",
              (("version = 2" in marker_version) and ("upgrade marker v3" not in json_text))
              or (("version = 3" in marker_version) and ("upgrade marker v3" in json_text)),
              marker_version + " / " + json_text[-80:])
        transients = [p.name for p in prefix.glob(".luamake-install.*")]
        check("no transaction or lock directories remain", not transients, str(transients))
        check("concurrent install result runs",
              run([LUA, str(luamake), "--version"], env=env).returncode == 0)

        # Uninstall removes every installed file but never user files.
        run([LUA, str(root2 / "tools/dist.lua"), "uninstall", str(prefix)], cwd=root2, env=env)
        leftovers = sorted(str(p.relative_to(prefix)) for p in prefix.rglob("*") if p.is_file())
        check("uninstall leaves only user files", leftovers == ["user-keep.txt"], str(leftovers[:3]))
        user_file.unlink()
        remaining = [p for p in prefix.rglob("*")]
        check("uninstalled prefix is empty", not remaining, str(remaining[:3]))
        run([LUA, str(root2 / "tools/dist.lua"), "install", str(prefix)], cwd=root2, env=env)
        check("reinstall after uninstall works",
              run([LUA, str(luamake), "--version"], env=env).returncode == 0)
        recovered = run([LUA, str(root2 / "tools/dist.lua"), "recover", str(prefix)],
                        cwd=root2, env=env)
        check("recover reports a clean prefix", "none" in recovered.stdout, recovered.stdout)
    finally:
        if created_probe and generated_probe.exists():
            generated_probe.unlink()
        if KEEP:
            print("kept:", work)
        else:
            shutil.rmtree(work, ignore_errors=True)
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
