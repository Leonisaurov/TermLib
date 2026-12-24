"""Studio PTY end-to-end for the integrated LOVE Native workflow.

Creates a throwaway LOVE Native project with a stub SDK (same contract as
tests/test_love.lua; the real engine is exercised by tests/love_lifecycle.sh
in CI), runs the real Studio UI in a PTY and drives the palette commands:

    love-check -> love-build -> love-package

and verifies the rendered output contains the validation result, the built
executable line and the package path, plus the startup LOVE detection.

    python3 tests/studio_love_e2e.py
"""
import os
import re
import shutil
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, HERE)

from pty_test import LUA  # noqa: E402
from studio_e2e import run_stages  # noqa: E402

CTRL_P = b"\x10"
CTRL_Q = b"\x11"
ENTER = b"\r"

XMAKE = """\
set_framework("love")
love_project {
  game = ".",
  engine = "deps/love",
  sdk = "sdk",
  build_dir = "build/love",
}
"""

MANIFEST = """\
return {
  format = "luanc-love-project",
  version = 1,
  name = "studio-love",
  entry = "main.lua",
  modules = { "main.lua" },
  assets = {},
  engine = { love = "11.5", snippets = "auto" },
  runtime = { mode = "strict" },
  optimize = 1,
}
"""

MAIN = """\
function love.draw()
  love.graphics.print("studio love", 10, 10)
end
"""

AOT_STUB = """\
local out
for i = 1, #arg do
  if arg[i] == "--out" then out = arg[i + 1] end
end
assert(out, "stub: --out")
local f = assert(io.open(out, "wb"))
f:write("/* stub registry */\\n")
f:close()
io.write("love-native studio-love love=11.5 commit=none optimize=1 abi=luanc-dynamic-6 runtime=stub compiler=test\\n")
"""

BUILD_STUB = """\
#!/usr/bin/env bash
set -euo pipefail
build=$2
mkdir -p "$build/bin"
ln -sf "$(type -P true)" "$build/bin/love"
echo "executable: $build/bin/love"
"""

PACKAGE_STUB = """\
#!/usr/bin/env bash
set -euo pipefail
out=$4
mkdir -p "$out/game"
echo packaged > "$out/README"
echo asset > "$out/game/data.txt"
"""


def write(path, text, mode=0o644):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as handle:
        handle.write(text)
    os.chmod(path, mode)


def make_project():
    project = tempfile.mkdtemp(prefix="termlib-studio-love-")
    write(os.path.join(project, "xmake.lua"), XMAKE)
    write(os.path.join(project, "love.project.lua"), MANIFEST)
    write(os.path.join(project, "main.lua"), MAIN)
    write(os.path.join(project, "deps/love/CMakeLists.txt"),
          "project(love)\n# LUANC_SDK_DIR option\n")
    write(os.path.join(project, "deps/love/src/love.cpp"), "-- engine\n")
    write(os.path.join(project, "deps/love/src/common/version.h"),
          '#define LOVE_VERSION_STRING "11.5"\n')
    sdk = os.path.join(project, "sdk")
    write(os.path.join(sdk, "tools/love_aot.lua"), AOT_STUB)
    write(os.path.join(sdk, "tools/love_native_cli.lua"), "-- cli\n")
    write(os.path.join(sdk, "tools/install_sdk.sh"), "#!/bin/sh\n", 0o755)
    write(os.path.join(sdk, "love/love_native_build.sh"), BUILD_STUB, 0o755)
    write(os.path.join(sdk, "love/package_love_native.sh"), PACKAGE_STUB, 0o755)
    write(os.path.join(sdk, "runtime/luanc_rt.h"), "/* runtime */\n")
    write(os.path.join(sdk, "runtime/luanc_rt.c"),
          '#define LNC_DYNABI "luanc-dynamic-6"\n')
    write(os.path.join(sdk, "share/luanc/src/luanc/backend/c/emit.lua"),
          'local M = {}\nM.DYNABI = "luanc-dynamic-6"\nreturn M\n')
    write(os.path.join(sdk, "include/luanc/lnc.h"),
          '#define LNC_SDK_VERSION "0.1.0"\n#define LNC_ABI_VERSION 1\n')
    write(os.path.join(sdk, "src/lnc_api.c"), "/* sdk */\n")
    write(os.path.join(sdk, "src/lnc_aux.c"), "/* aux */\n")
    write(os.path.join(sdk, "VERSION"), "sdk 0.1.0\nabi 1\n")
    return project


def palette_command(name):
    return b"\x10" + name.encode() + ENTER


def main():
    project = make_project()
    try:
        stages = [
            (1.5, "open_check", palette_command("love-check")),
            (3.5, "open_build", palette_command("love-build")),
            (5.8, "open_package", palette_command("love-package")),
            (8.5, "redraw_palette", CTRL_P),
            (8.9, "close_palette", b"\x1b"),
            (9.6, "quit", CTRL_Q),
        ]
        out, code, marks, times = run_stages(
            [LUA, os.path.join(ROOT, "studio", "main.lua"), project],
            stages, timeout=45)
        with open(os.path.join(ROOT, "build", "studio-love-e2e.log"), "wb") as handle:
            handle.write(out)
        plain = re.sub(r"\x1b\[[0-9;?<>=]*[A-Za-z~]", "", out.decode("utf-8", "replace"))
        flat = re.sub(r"\s+", "", plain)
        checks = [
            ("LOVE Native project detected at startup",
             "LOVENative(love.project.lua,experimental)" in flat),
            ("love-check completed with exit code 0",
             "luamakelovecheck(exit0)" in flat),
            ("love-build completed with exit code 0",
             "luamakelovebuild(exit0)" in flat),
            ("love-package completed with exit code 0",
             "luamakelovepackage(exit0)" in flat),
        ]
        package_dir = os.path.join(project, "build", "love", "package")
        checks.extend([
            ("love package wrote love-native.json and the package files",
             os.path.exists(os.path.join(package_dir, "love-native.json"))
             and os.path.exists(os.path.join(package_dir, "README"))),
            ("love build wrote the AOT registry",
             os.path.exists(os.path.join(project, "build", "love", "love_aot.c"))),
        ])
        ok = True
        for label, passed in checks:
            print(("PASS " if passed else "FAIL ") + label)
            ok = ok and passed
        if code != 0:
            print("FAIL clean exit (Ctrl-Q): code %r" % (code,))
            ok = False
        else:
            print("PASS clean exit (Ctrl-Q)")
        return 0 if ok else 1
    finally:
        shutil.rmtree(project, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main())
