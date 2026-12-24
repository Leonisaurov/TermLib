#!/usr/bin/env bash
# LOVE Native on macOS (Apple Silicon): build the authentic engine against the
# LuaNC SDK with the Homebrew dependencies, run the AOT game and check what
# its own log says.  Input automation (X11/xdotool on Linux, Win32 messages on
# Windows) has no direct macOS counterpart without Accessibility permissions,
# so this job proves build, window, rendering, frame loop and clean exit; the
# input path is covered on Linux and Windows.
#
# usage (from the repository root, after the patch set is applied):
#   compiler/interop/love/ci_love_native_macos.sh <love-src> <build-dir>
set -euo pipefail

LOVE_SRC=${1:?love source directory}
BUILD=${2:?build directory}
GAME=compiler/interop/examples/love_native
BREW=$(brew --prefix)
# Keg-only formulae (openal-soft among them) live outside the linked prefix.
PREFIX_PATH="$BREW"
for keg in openal-soft sdl2; do
  p=$(brew --prefix "$keg" 2>/dev/null || true)
  [ -n "$p" ] && PREFIX_PATH="$PREFIX_PATH;$p"
done
LUA=${LUA:-$(command -v lua5.4 || command -v lua)}
mkdir -p "$BUILD"

# 1. AOT registry for the L1 fixture.
"$LUA" compiler/interop/tools/love_aot.lua \
  --love "$LOVE_SRC" --manifest "$GAME/love.project.lua" \
  --out "$BUILD/love_aot.c" --print-meta > "$BUILD/aot-meta.txt"

# 2. Configure and build against the SDK instead of LuaJIT/Lua 5.1.
# LOVE 11.5 declares cmake_minimum_required(3.1); CMake 4 removed
# compatibility below 3.5 and its documented policy floor restores it.
cmake -S "$LOVE_SRC" -B "$BUILD" \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
  -DCMAKE_SKIP_RPATH=ON \
  -DLOVE_JIT=OFF \
  -DCMAKE_PREFIX_PATH="$PREFIX_PATH" \
  -DLUANC_SDK_DIR="$PWD/compiler/interop" \
  -DLUANC_AOT_SOURCE="$BUILD/love_aot.c"
cmake --build "$BUILD" --target love -j"$(sysctl -n hw.ncpu)"

BIN=$(find "$BUILD" -type f -name love -perm -111 -not -path "*/package/*" -not -path "*/CMakeFiles/*" | head -1)
[ -n "$BIN" ] || { echo "love: the build produced no love executable in $BUILD" >&2; exit 1; }
echo "executable: $BIN"

# 3. Asset-only game directory.
GAMEDIR="$BUILD/gamedata"
rm -rf "$GAMEDIR"; mkdir -p "$GAMEDIR"
echo "asset-only game directory" > "$GAMEDIR/readme.txt"
echo 'return "poison"' > "$GAMEDIR/poison.lua"

# 4. Run it: frames drive the game to its own finish(), then a clean exit.
HOMEDIR="$BUILD/home"
rm -rf "$HOMEDIR"; mkdir -p "$HOMEDIR"
# macOS has no GNU timeout: run in the background and wait with a deadline.
# No build RPATH by design: the engine library is found where it was built.
ENGINE_DIR=$(dirname "$(find "$BUILD" -name 'libliblove.dylib' | head -1)")
DYLD_LIBRARY_PATH="$ENGINE_DIR${DYLD_LIBRARY_PATH:+:$DYLD_LIBRARY_PATH}" \
HOME="$HOMEDIR" LOVE_NATIVE_AUTO_FRAMES=120 "$BIN" "$GAMEDIR" \
  > "$BUILD/game.out" 2> "$BUILD/game.err" &
GPID=$!
WAITED=0
while kill -0 "$GPID" 2>/dev/null && [ "$WAITED" -lt 120 ]; do
  sleep 1
  WAITED=$((WAITED + 1))
done
if kill -0 "$GPID" 2>/dev/null; then
  kill "$GPID" 2>/dev/null || true
  echo "the game did not exit within 120 s" >&2
  cat "$BUILD/game.out" "$BUILD/game.err" >&2
  exit 1
fi
set +e
wait "$GPID"
STATUS=$?
set -e
echo "--- game stdout"; cat "$BUILD/game.out"
echo "--- game stderr"; cat "$BUILD/game.err"
[ "$STATUS" -eq 0 ] || { echo "the game did not exit cleanly (status $STATUS)" >&2; exit 1; }

LOG=$(find "$HOMEDIR" -name run.log | head -1)
SHOT=$(find "$HOMEDIR" -name frame.png | head -1)
[ -n "$LOG" ] || { echo "the game did not write its state log" >&2; exit 1; }
echo "--- run.log"; cat "$LOG"
grep -q "reason=frames" "$LOG" || { echo "the game did not reach its frame limit" >&2; exit 1; }
grep -q "frames=120" "$LOG" || { echo "no frame loop ran" >&2; exit 1; }
[ -n "$SHOT" ] || { echo "the game did not write its framebuffer capture" >&2; exit 1; }
SIZE=$(stat -f %z "$SHOT")
[ "$SIZE" -gt 1000 ] || { echo "the framebuffer capture is empty ($SIZE bytes)" >&2; exit 1; }
echo "capture $SHOT: $SIZE bytes"

# 5. Strict AOT on Mach-O: no Lua interpreter linked, no VM symbols, no
# bytecode signature, no game source text.
if otool -L "$BIN" | grep -iE '(liblua|luajit)'; then
  echo "the executable links a Lua library" >&2; exit 1
fi
echo "ok   no Lua interpreter is linked"
if nm "$BIN" 2>/dev/null | grep -E ' (luaV_|luaD_|luaU_|luaJIT_|lj_)'; then
  echo "the executable contains Lua VM/LuaJIT symbols" >&2; exit 1
fi
echo "ok   no Lua VM or LuaJIT symbols"
if grep -a -q $'\x1bLua' "$BIN"; then
  echo "the executable contains a Lua bytecode signature" >&2; exit 1
fi
echo "ok   no Lua bytecode signature"
MARKER=$(grep -m1 -oE '[A-Za-z][A-Za-z0-9 ,._-]{20,}' "$GAME/main.lua" | head -1)
if [ -n "$MARKER" ] && grep -a -q -F "$MARKER" "$BIN"; then
  echo "the executable contains game source text (marker: $MARKER)" >&2; exit 1
fi
echo "ok   no game source text"
echo "LOVE Native macOS: engine, AOT registry, window, rendering and clean exit verified (input covered on Linux/Windows)"
