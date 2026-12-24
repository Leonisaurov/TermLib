#!/usr/bin/env bash
# Build the authentic LOVE engine against the LuaNC SDK and an AOT registry.
#
# This is the one engine build both the CI test (ci_love_native.sh) and
# LuaMake's `love build` call, so a developer build and the tested build are
# the same code path.  It is heavy by nature: GitHub Actions runs it, a
# developer machine only when it has the LÖVE build dependencies.
#
# usage:
#   love_native_build.sh <love-src> <build-dir> <registry.c> <sdk-dir> [jobs]
#
# Prints the executable path as the last line (`executable: <path>`).
# The LÖVE source must already carry the LuaNC patch set
# (love/patches/0001-luanc-native.patch): a missing patch is a diagnostic,
# never a silent conventional build.
set -euo pipefail

LOVE_SRC=${1:?love source directory}
BUILD=${2:?build directory}
REGISTRY=${3:?AOT registry C file}
SDK=${4:?LuaNC SDK directory}
JOBS=${5:-$(nproc 2>/dev/null || echo 4)}

[ -f "$LOVE_SRC/src/love.cpp" ] || { echo "love: not a LOVE source tree: $LOVE_SRC" >&2; exit 1; }
[ -f "$LOVE_SRC/CMakeLists.txt" ] || { echo "love: no CMakeLists.txt in $LOVE_SRC" >&2; exit 1; }
[ -f "$REGISTRY" ] || { echo "love: AOT registry not found: $REGISTRY" >&2; exit 1; }
[ -d "$SDK" ] || { echo "love: LuaNC SDK not found: $SDK" >&2; exit 1; }

# The patch adds the LUANC_SDK_DIR option (and links the SDK instead of the
# bundled Lua).  Its absence is the common mistake: name the exact remedy.
if ! grep -q "LUANC_SDK_DIR" "$LOVE_SRC/CMakeLists.txt"; then
  PATCH="$SDK/love/patches/0001-luanc-native.patch"
  [ -f "$PATCH" ] || PATCH="compiler/interop/love/patches/0001-luanc-native.patch"
  echo "love: the engine source at $LOVE_SRC does not carry the LuaNC patch set." >&2
  echo "      Apply it first: git -C $LOVE_SRC apply $PATCH" >&2
  exit 1
fi

# No build RPATH: a distribution must not point back at the build tree
# (package_love_native.sh relies on this); tests set LD_LIBRARY_PATH.
cmake -S "$LOVE_SRC" -B "$BUILD" \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_SKIP_RPATH=ON \
  -DLOVE_JIT=OFF \
  -DLUANC_SDK_DIR="$SDK" \
  -DLUANC_AOT_SOURCE="$REGISTRY"
cmake --build "$BUILD" -j"$JOBS"

# A previous package (package_love_native.sh writes into the build tree by
# default) also contains an executable named love: it is a copy, not the
# build's output.
BIN=$(find "$BUILD" -type f -name love -perm -u+x -not -path "*/package/*" | head -1)
[ -n "$BIN" ] || { echo "love: the build produced no 'love' executable in $BUILD" >&2; exit 1; }
echo "executable: $BIN"
