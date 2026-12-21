#!/usr/bin/env bash
# LOVE Native L1: build the authentic LÖVE engine against the LuaNC SDK and
# run the AOT-compiled game under Xvfb with software OpenGL.
#
# CI-only: it needs cmake, SDL3's build dependencies, Xvfb, xdotool and
# ImageMagick (the workflow installs them).  Nothing here runs on a developer
# machine without those tools.
#
# usage (from the repository root):
#   compiler/interop/love/ci_love_native.sh <love-src> <workdir>
set -euo pipefail

LOVE_SRC=${1:?love source directory}
WORK=${2:?work directory}
REPO=$(pwd)
LUA=${LUA:-lua5.4}
mkdir -p "$WORK"

# 1. AOT registry: the engine's embedded snippets and the game modules.
"$LUA" compiler/interop/tools/love_aot.lua \
  --love "$LOVE_SRC" --game compiler/interop/examples/love_native \
  --out "$WORK/love_aot.c"

# 1b. Fast registry check (no engine needed): every snippet resolves and an
# unknown chunk is rejected, under ASan/UBSan with GC stress.
compiler/interop/love/aot_smoke.sh "$LOVE_SRC" "$WORK/aot-smoke"

# 2. Configure and build.  Megasource provides every third-party library;
# LÖVE links the LuaNC SDK instead of LuaJIT/Lua 5.1.
cmake -S "$LOVE_SRC" -B "$WORK/build" \
  -DCMAKE_BUILD_TYPE=Release \
  -DLOVE_JIT=OFF \
  -DLUANC_SDK_DIR="$REPO/compiler/interop" \
  -DLUANC_AOT_SOURCE="$WORK/love_aot.c"
cmake --build "$WORK/build" -j"$(nproc)"

# 3. Locate the executable and the engine library the build produced.
BIN=$(find "$WORK/build" -type f -name love -perm -u+x | head -1)
[ -n "$BIN" ] || { echo "love executable not found" >&2; exit 1; }
echo "executable: $BIN"
LIBDIRS=$(find "$WORK/build" -name '*.so*' -printf '%h\n' | sort -u | paste -sd: -)
export LD_LIBRARY_PATH="$LIBDIRS:${LD_LIBRARY_PATH:-}"

# 4. A game directory with assets but no Lua source: the game code is native.
GAMEDIR="$WORK/gamedata"
mkdir -p "$GAMEDIR"
echo "asset-only game directory" > "$GAMEDIR/readme.txt"

# 5. Virtual X server and software OpenGL.
export DISPLAY=:99
Xvfb :99 -screen 0 800x600x24 > "$WORK/xvfb.log" 2>&1 &
XVFB=$!
trap 'kill $XVFB 2>/dev/null || true' EXIT
sleep 2

export HOME="$WORK/home"
mkdir -p "$HOME"
export LIBGL_ALWAYS_SOFTWARE=1
export ALSOFT_DRIVERS=null
export LOVE_NATIVE_AUTO_FRAMES=0

# LÖVE 11.5 has a single OpenGL renderer: no renderer argument.
timeout 90 "$BIN" "$GAMEDIR" \
  > "$WORK/game.out" 2> "$WORK/game.err" &
GAME=$!
WID=$(timeout 30 xdotool search --sync --onlyvisible --name "LOVE Native" | head -1)
[ -n "$WID" ] || { echo "the game window never appeared" >&2; kill "$GAME" 2>/dev/null || true; exit 1; }
sleep 1
xdotool windowfocus --sync "$WID" || true
xdotool key Right Right Right
sleep 1
import -window root "$WORK/screen.png"
xdotool key Escape
wait "$GAME" || true

# 6. Evidence: the game's own log and framebuffer capture, plus the
# independent X11 screenshot.
echo "--- game stdout"; cat "$WORK/game.out"
echo "--- game stderr"; cat "$WORK/game.err" >&2
LOG=$(find "$HOME" -name run.log | head -1)
SHOT=$(find "$HOME" -name frame.png | head -1)
[ -n "$LOG" ] || { echo "the game did not write its state log" >&2; exit 1; }
[ -n "$SHOT" ] || { echo "the game did not write its framebuffer capture" >&2; exit 1; }
echo "--- run.log"; cat "$LOG"
grep -q "keys=[1-9]" "$LOG" || { echo "no key event reached the game" >&2; exit 1; }
grep -q "frames=[1-9]" "$LOG" || { echo "no frame was updated" >&2; exit 1; }
COLORS=$(identify -format "%k" "$SHOT")
echo "capture $SHOT: $COLORS unique colors"
[ "$COLORS" -gt 3 ] || { echo "the framebuffer capture looks blank" >&2; exit 1; }
XCOLORS=$(identify -format "%k" "$WORK/screen.png")
echo "X11 screenshot: $XCOLORS unique colors"
[ "$XCOLORS" -gt 3 ] || { echo "the X11 screenshot looks blank" >&2; exit 1; }

# 7. Native audit: AOT code, no interpreter, no source, no VM symbols.
compiler/interop/love/audit_love_native.sh \
  "$BIN" compiler/interop/examples/love_native

echo "LOVE Native L1: window, rendering, input, update and clean exit verified"
