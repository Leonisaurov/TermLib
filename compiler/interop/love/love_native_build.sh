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
JOBS=${5:-$(nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 4)}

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

HOST_OS=$(uname -s 2>/dev/null || echo unknown)
CMAKE_ARGS=(
  -S "$LOVE_SRC" -B "$BUILD"
  -DCMAKE_BUILD_TYPE=Release
  -DCMAKE_SKIP_RPATH=ON
  -DLOVE_JIT=OFF
  -DLUANC_SDK_DIR="$SDK"
  -DLUANC_AOT_SOURCE="$REGISTRY"
)

case "$HOST_OS" in
  MINGW*|MSYS*|CYGWIN*)
    # Native Windows CMake/compiler need Windows-style paths; the MSYS2
    # shell works with POSIX ones.  cygpath -m keeps a relative path
    # relative; make the inputs absolute first.
    if command -v cygpath >/dev/null 2>&1; then
      abs_src=$(cd "$LOVE_SRC" && pwd)
      abs_build=$(mkdir -p "$BUILD" && cd "$BUILD" && pwd)
      abs_registry=$(cd "$(dirname "$REGISTRY")" && pwd)/$(basename "$REGISTRY")
      abs_sdk=$(cd "$SDK" && pwd)
      LOVE_SRC_WIN=$(cygpath -m "$abs_src")
      BUILD_WIN=$(cygpath -m "$abs_build")
      REGISTRY_WIN=$(cygpath -m "$abs_registry")
      SDK_WIN=$(cygpath -m "$abs_sdk")
      MINGW=${MINGW_PREFIX:-/mingw64}
      MINGW_WIN=$(cygpath -m "$MINGW")
      CMAKE_ARGS=(
        -S "$LOVE_SRC_WIN" -B "$BUILD_WIN" -G Ninja
        -DCMAKE_BUILD_TYPE=Release
        -DCMAKE_C_FLAGS="-g"
        -DCMAKE_CXX_FLAGS="-g"
        -DCMAKE_POLICY_VERSION_MINIMUM=3.5
        -DCMAKE_SKIP_RPATH=ON
        -DLOVE_JIT=OFF
        -DCMAKE_PREFIX_PATH="$MINGW_WIN"
        -DLUANC_SDK_DIR="$SDK_WIN"
        -DLUANC_AOT_SOURCE="$REGISTRY_WIN"
      )
    fi
    ;;
  Darwin)
    # LOVE 11.5 declares cmake_minimum_required(3.1) and CMake 4 removed
    # compatibility below 3.5: the documented policy floor restores it.
    PREFIX_PATH=${LUANC_CMAKE_PREFIX_PATH:-}
    if command -v brew >/dev/null 2>&1; then
      BREW=$(brew --prefix)
      [ -n "$PREFIX_PATH" ] || PREFIX_PATH="$BREW"
      for keg in openal-soft sdl2; do
        p=$(brew --prefix "$keg" 2>/dev/null || true)
        [ -n "$p" ] && PREFIX_PATH="$PREFIX_PATH;$p"
      done
    fi
    CMAKE_ARGS+=(
      -DCMAKE_POLICY_VERSION_MINIMUM=3.5
      -DCMAKE_PREFIX_PATH="$PREFIX_PATH"
    )
    ;;
esac

# No build RPATH: a distribution must not point back at the build tree
# (package_love_native.sh relies on this); tests set the library path.
cmake "${CMAKE_ARGS[@]}"
cmake --build "$BUILD" --target love -j"$JOBS"

# A previous package (package_love_native.sh writes into the build tree by
# default) also contains an executable named love: it is a copy, not the
# build's output.
# A previous package (package_love_native.sh) or a packaged dist directory
# also holds an executable named love: they are copies, not the build output.
# The shallowest candidate is the one CMake wrote into the build directory.
BIN=$(find "$BUILD" -type f \( -name love -o -name love.exe \) -perm -u+x \
  -not -path "*/package/*" -not -path "*/dist/*" -not -path "*/driver/*" \
  -not -path "*/CMakeFiles/*" \
  -print | awk 'length($0) && (best == "" || length($0) < length(best)) { best = $0 } END { print best }')
[ -n "$BIN" ] || { echo "love: the build produced no 'love' executable in $BUILD" >&2; exit 1; }
echo "executable: $BIN"
