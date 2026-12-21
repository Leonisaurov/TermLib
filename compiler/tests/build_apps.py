#!/usr/bin/env python3
"""Builds the TermLib applications natively with LuaNC.

Used by the PTY tests (and by CI, which is where the compiling happens).
Each application is a manifest with the library root `src` plus its own
directory; the `termlib.*` modules are listed explicitly because TermLib
builds widget module names at run time (`require("termlib.widgets." .. m)`),
so they must be registered in package.preload.  The application's own
modules are listed the same way when they are loaded dynamically.

usage: build_apps.py --out DIR [--only notes,files] [--lua LUA] [--luanc CLI]
                     [--optimize N] [--keep]

Prints one `ok <name> <path>` line per application.
"""
import os
import shutil
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))

# name -> main, module roots (beyond src) and [(module source dir, prefix)].
# The root of an application is the directory its modules are named from:
# apps/notes/notes/keybindings.lua is required as notes.keybindings, so the
# root is apps/notes.  Studio's modules resolve from the repository root.
APPS = {
    "notes": {"main": "apps/notes/main.lua", "roots": ["apps/notes"],
              "mods": [("apps/notes/notes", "notes")]},
    "files": {"main": "examples/filemanager.lua"},
    "monitor": {"main": "examples/dashboard.lua"},
    "dbexplorer": {"main": "apps/dbexplorer/main.lua", "roots": ["apps/dbexplorer"],
                   "mods": [("apps/dbexplorer/dbexplorer", "dbexplorer")]},
    "logviewer": {"main": "apps/logviewer/main.lua", "roots": ["apps/logviewer"],
                  "mods": [("apps/logviewer/logviewer", "logviewer")]},
    "studio": {"main": "studio/main.lua", "mods": [("studio", "studio")]},
}


def module_files(directory, prefix, skip=()):
    """Logical module names for every .lua file under directory."""
    names = []
    base = os.path.join(ROOT, directory)
    for dirpath, dirnames, filenames in os.walk(base):
        dirnames[:] = sorted(d for d in dirnames if d != ".luamake")
        for filename in sorted(filenames):
            if not filename.endswith(".lua"):
                continue
            if os.path.join(dirpath, filename) in skip:
                continue
            rel = os.path.relpath(os.path.join(dirpath, filename), base)
            rel = rel[:-4].replace(os.sep, ".")
            if rel.endswith(".init"):
                rel = rel[:-5]
            names.append(prefix + "." + rel if prefix else rel)
    return names


def termlib_modules():
    return module_files("src/termlib", "termlib")


def manifest(name):
    app = APPS[name]
    main = app["main"]
    main_path = os.path.join(ROOT, main)
    modules = sorted(set(termlib_modules()))
    roots = ["src"] + app.get("roots", [])
    for directory, prefix in app.get("mods", []):
        modules = sorted(set(modules)
                         | set(module_files(directory, prefix, skip=(main_path,))))
    lines = ["return {", '  name = "%s",' % name, '  main = "%s",' % main,
             "  roots = { %s }," % ", ".join('"%s"' % r for r in roots),
             '  output = "%s",' % os.path.join(OUT_DIR, name), "  modules = {"]
    lines += ['    "%s",' % m for m in modules]
    lines += ["  },", "}", ""]
    return "\n".join(lines)


def main():
    global OUT_DIR
    argv = sys.argv[1:]
    OUT_DIR = ""
    only = None
    lua = os.environ.get("LUA") or "lua5.4"
    luanc = os.path.join(ROOT, "compiler", "tools", "luanc.lua")
    optimize = None
    i = 0
    while i < len(argv):
        a = argv[i]
        if a == "--out":
            i += 1
            OUT_DIR = argv[i]
        elif a == "--only":
            i += 1
            only = set(argv[i].split(","))
        elif a == "--lua":
            i += 1
            lua = argv[i]
        elif a == "--luanc":
            i += 1
            luanc = argv[i]
        elif a == "--optimize":
            i += 1
            optimize = argv[i]
        else:
            sys.exit("build_apps: unknown option " + a)
        i += 1
    if not OUT_DIR:
        sys.exit("build_apps: --out DIR is required")
    OUT_DIR = os.path.abspath(OUT_DIR)
    os.makedirs(OUT_DIR, exist_ok=True)
    names = [n for n in APPS if only is None or n in only]
    failed = 0
    for name in names:
        path = os.path.join(ROOT, ".tmp-app-%s.luanc.lua" % name)
        with open(path, "w") as handle:
            handle.write(manifest(name))
        try:
            cmd = [lua, luanc, "build", path]
            if optimize is not None:
                cmd += ["-O" + optimize]
            proc = subprocess.run(cmd, cwd=ROOT)
        finally:
            os.remove(path)
        out = os.path.join(OUT_DIR, name)
        if proc.returncode == 0 and os.path.exists(out):
            print("ok   %s %s" % (name, out))
        else:
            failed += 1
            print("FAIL %s (build exit %d)" % (name, proc.returncode))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
