#!/usr/bin/env python3
"""Focused checks for the standalone native installer (tools/native_install.c).

Compiles the small C installer into a temporary directory and exercises
transactional install/upgrade/rollback/uninstall, unsafe manifest rejection
and crash-journal recovery (moving_old, placing_new, committed,
uninstall_moving, uninstall_committed, missing phase) without needing the
full native distribution build. Suitable for the g10 distribution job.

    python3 tests/native_install_check.py [--keep]
"""
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CC = os.environ.get("CC", "cc")
KEEP = "--keep" in sys.argv
MANIFEST = "share/luamake-native/installed.manifest"
STAGE = ".luamake-native.stage"
ROLLBACK = ".luamake-native.rollback"


def run(cmd, cwd=None, check=True):
    p = subprocess.run(cmd, cwd=cwd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    if check and p.returncode != 0:
        print(p.stdout)
        raise SystemExit("FAILED: " + " ".join(str(c) for c in cmd))
    return p


def tree_files(tree):
    return sorted(str(p.relative_to(tree)) for p in tree.rglob("*") if p.is_file())


def make_tree(root, files):
    for rel, content in files.items():
        path = root / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content)


def installed(prefix):
    return {str(p.relative_to(prefix)): p.read_text() for p in prefix.rglob("*") if p.is_file()}


def no_txn(prefix):
    return not (prefix / STAGE).exists() and not (prefix / ROLLBACK).exists()


def main():
    work = Path(tempfile.mkdtemp(prefix="termlib-native-install-"))
    ok = True

    def check(name, cond, detail=""):
        nonlocal ok
        print(("PASS " if cond else "FAIL ") + name + ((" — " + detail) if detail and not cond else ""))
        ok = ok and cond

    try:
        binary = work / "native-install"
        run([CC, "-std=c99", "-O2", "-o", str(binary), str(ROOT / "tools/native_install.c")])

        v1 = {
            "bin/tool": "tool-v1\n",
            "bin/luanc": "luanc-v1\n",
            "apps/app": "app-v1\n",
            "share/data.txt": "data-v1\n",
            "lib/old-only.lua": "old-only\n",
        }
        v2 = {
            "bin/tool": "tool-v2\n",
            "bin/luanc": "luanc-v1\n",
            "apps/app": "app-v2\n",
            "share/data.txt": "data-v2\n",
            "share/new-only.txt": "new-only\n",
        }
        t1, t2 = work / "tree-v1", work / "tree-v2"
        make_tree(t1, v1)
        make_tree(t2, v2)
        prefix = work / "prefix with spaces"

        run([str(binary), "install", str(t1), str(prefix)])
        check("install populates prefix", all((prefix / rel).read_text() == data for rel, data in v1.items()))
        check("installed manifest matches tree minus MANIFEST", tree_files(prefix) == sorted(
            [MANIFEST] + list(v1.keys())), str(tree_files(prefix)))
        check("no transaction directories after install", no_txn(prefix))
        (prefix / "user.txt").write_text("user\n")

        run([str(binary), "install", str(t2), str(prefix)])
        check("upgrade replaces changed files and adds new files",
              (prefix / "bin/tool").read_text() == "tool-v2\n"
              and (prefix / "share/new-only.txt").read_text() == "new-only\n")
        check("upgrade removes orphaned files", not (prefix / "lib/old-only.lua").exists())
        check("upgrade preserves user files", (prefix / "user.txt").read_text() == "user\n")
        check("no transaction directories after upgrade", no_txn(prefix))

        # Failed upgrade (a directory blocks a new file) restores v2 exactly.
        v3 = dict(v2)
        v3["share/blocked"] = "cannot install over directory\n"
        t3 = work / "tree-v3"
        make_tree(t3, v3)
        (prefix / "share/blocked").mkdir()
        (prefix / "share/blocked/keep.txt").write_text("keep\n")
        failed = run([str(binary), "install", str(t3), str(prefix)], check=False)
        check("failed upgrade returns non-zero", failed.returncode != 0)
        check("failed upgrade rolls back changed/added files",
              (prefix / "bin/tool").read_text() == "tool-v2\n"
              and (prefix / "apps/app").read_text() == "app-v2\n"
              and (prefix / "share/data.txt").read_text() == "data-v2\n"
              and (prefix / "share/new-only.txt").read_text() == "new-only\n"
              and not (prefix / "share/blocked").exists() or (prefix / "share/blocked").is_dir())
        check("failed upgrade preserves user directory and files",
              (prefix / "share/blocked/keep.txt").read_text() == "keep\n"
              and (prefix / "user.txt").read_text() == "user\n")
        check("failed upgrade leaves no transaction directories", no_txn(prefix))
        shutil.rmtree(prefix / "share/blocked")

        # Unsafe manifest is rejected before any removal.
        outside = work / "outside"
        outside.write_text("keep\n")
        manifest = prefix / MANIFEST
        good = manifest.read_text()
        manifest.write_text(good + "../outside\n")
        bad_uninstall = run([str(binary), "uninstall", str(prefix)], check=False)
        check("unsafe manifest uninstall fails", bad_uninstall.returncode != 0)
        check("unsafe manifest leaves installed and outside files",
              (prefix / "bin/tool").exists() and outside.read_text() == "keep\n")
        manifest.write_text(good)

        # Crafted crash journal: moving_old restores the old tree.
        old_text = manifest.read_text()
        rb = prefix / ROLLBACK
        (rb / "tree").mkdir(parents=True)
        (rb / "old.manifest").write_text(old_text)
        (rb / "new.manifest").write_text("bin/tool\n")
        (rb / "phase").write_text("moving_old\n")
        # Move one old file aside and leave the manifest in place (as if the
        # crash happened before the manifest rename).
        (rb / "tree/bin").mkdir(parents=True, exist_ok=True)
        (prefix / "bin/tool").rename(rb / "tree/bin/tool")
        (prefix / "bin/tool").write_text("partial-new\n")
        run([str(binary), "recover", str(prefix)])
        check("moving_old recovery restores old file", (prefix / "bin/tool").read_text() == "tool-v2\n")
        check("moving_old recovery cleans journal", no_txn(prefix))

        # Crafted crash journal: placing_new without a committed manifest rolls back.
        (rb / "tree/bin").mkdir(parents=True)
        (rb / "old.manifest").write_text(old_text)
        (rb / "new.manifest").write_text("bin/tool\nshare/new-only.txt\n")
        (rb / "phase").write_text("placing_new\n")
        (rb / "installed.manifest").write_text(old_text)
        (prefix / "bin/tool").rename(rb / "tree/bin/tool")
        (rb / "tree/share").mkdir(parents=True, exist_ok=True)
        (prefix / "share/new-only.txt").rename(rb / "tree/share/new-only.txt")
        manifest.unlink()
        (prefix / "bin/tool").write_text("new-broken\n")
        (prefix / "share/new-only.txt").write_text("new-broken\n")
        run([str(binary), "recover", str(prefix)])
        check("placing_new recovery removes new files and restores old files/manifest",
              (prefix / "bin/tool").read_text() == "tool-v2\n"
              and (prefix / "share/new-only.txt").read_text() == "new-only\n"
              and manifest.exists() and manifest.read_text() == old_text
              and no_txn(prefix))

        # Crafted crash journal: placing_new with new manifest committed cleans up.
        new_text = "bin/tool\napps/app\nshare/data.txt\nshare/new-only.txt\n"
        (rb / "tree/bin").mkdir(parents=True)
        (rb / "old.manifest").write_text(old_text)
        (rb / "new.manifest").write_text(new_text)
        (rb / "phase").write_text("placing_new\n")
        (rb / "installed.manifest").write_text(old_text)
        manifest.write_text(new_text)
        run([str(binary), "recover", str(prefix)])
        check("committed placing_new cleanup keeps new install and manifest",
              (prefix / "bin/tool").read_text() == "tool-v2\n"
              and manifest.read_text() == new_text and no_txn(prefix))

        # Crafted crash journal: uninstall_moving restores the installation.
        (rb / "tree/bin").mkdir(parents=True)
        (rb / "old.manifest").write_text(new_text)
        (rb / "new.manifest").write_text("")
        (rb / "phase").write_text("uninstall_moving\n")
        (rb / "installed.manifest").write_text(new_text)
        manifest.unlink()
        (prefix / "bin/tool").rename(rb / "tree/bin/tool")
        run([str(binary), "recover", str(prefix)])
        check("uninstall_moving recovery restores files and manifest",
              (prefix / "bin/tool").read_text() == "tool-v2\n"
              and manifest.exists() and manifest.read_text() == new_text and no_txn(prefix))

        # Crafted crash journal: uninstall_committed finishes deletion/pruning.
        (rb / "tree").mkdir(parents=True)
        (rb / "old.manifest").write_text(new_text)
        (rb / "new.manifest").write_text("")
        (rb / "phase").write_text("uninstall_committed\n")
        now_manifest = manifest.read_text()
        (rb / "installed.manifest").write_text(now_manifest)
        manifest.unlink()
        for rel in ["bin/tool", "apps/app", "share/data.txt", "share/new-only.txt"]:
            p = prefix / rel
            dest = rb / "tree" / rel
            dest.parent.mkdir(parents=True, exist_ok=True)
            if p.exists():
                p.rename(dest)
        run([str(binary), "recover", str(prefix)])
        check("uninstall_committed recovery completes uninstall",
              not (prefix / "bin/tool").exists() and not manifest.exists()
              and (prefix / "user.txt").read_text() == "user\n"
              and no_txn(prefix))

        # Concurrent installs serialize on the prefix lock and leave one
        # coherent version with no lock/transaction directories.
        t4, t5 = work / "tree-v4", work / "tree-v5"
        make_tree(t4, {"bin/tool": "tool-v4\n", "share/data.txt": "data-v4\n",
                       "share/tag.txt": "version=4\n"})
        make_tree(t5, {"bin/tool": "tool-v5\n", "share/data.txt": "data-v5\n",
                       "share/tag.txt": "version=5\n"})
        concurrent = work / "concurrent prefix"
        p1 = subprocess.Popen([str(binary), "install", str(t4), str(concurrent)],
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        p2 = subprocess.Popen([str(binary), "install", str(t5), str(concurrent)],
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        o1, _ = p1.communicate(timeout=60)
        o2, _ = p2.communicate(timeout=60)
        check("concurrent native installs succeed", p1.returncode == 0 and p2.returncode == 0,
              (o1 or "") + (o2 or ""))
        tag = (concurrent / "share/tag.txt").read_text()
        tool = (concurrent / "bin/tool").read_text()
        data = (concurrent / "share/data.txt").read_text()
        check("concurrent native installs leave one coherent version",
              (tag == "version=4\n" and tool == "tool-v4\n" and data == "data-v4\n")
              or (tag == "version=5\n" and tool == "tool-v5\n" and data == "data-v5\n"),
              tag + tool + data)
        check("concurrent native install leaves no lock/transaction dirs",
              not (concurrent / ".luamake-native.lock").exists() and no_txn(concurrent))

        # Normal uninstall of a fresh install removes all managed files.
        prefix2 = work / "prefix2"
        run([str(binary), "install", str(t1), str(prefix2)])
        out = run([str(binary), "uninstall", str(prefix2)]).stdout
        check("normal uninstall succeeds", "removed" in out and no_txn(prefix2))
        check("normal uninstall leaves prefix empty",
              not [p for p in prefix2.rglob("*")], str(list(prefix2.rglob("*")))[:200])
    finally:
        if KEEP:
            print("kept:", work)
        else:
            shutil.rmtree(work, ignore_errors=True)
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
