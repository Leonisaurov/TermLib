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
LUA=${LUA:-$(command -v lua5.4 || command -v lua)}
mkdir -p "$WORK"

# 1. AOT registry: the engine's embedded snippets and the game modules,
# generated from the project manifest (deterministic: built twice and compared).
"$LUA" compiler/interop/tools/love_aot.lua \
  --love "$LOVE_SRC" --manifest compiler/interop/examples/love_native/love.project.lua \
  --out "$WORK/love_aot.c" --print-meta > "$WORK/love_aot.meta"
cat "$WORK/love_aot.meta"
"$LUA" compiler/interop/tools/love_aot.lua \
  --love "$LOVE_SRC" --manifest compiler/interop/examples/love_native/love.project.lua \
  --out "$WORK/love_aot.again.c"
cmp "$WORK/love_aot.c" "$WORK/love_aot.again.c" \
  || { echo "the AOT registry is not deterministic" >&2; exit 1; }
echo "AOT registry: deterministic for the same manifest and engine"

# 1c. The starter template is a valid project: init writes it and check
# proves its registry deterministic against the pinned engine.
"$LUA" compiler/interop/tools/love_native_cli.lua init "$WORK/starter" --name starter
"$LUA" compiler/interop/tools/love_native_cli.lua check "$WORK/starter/love.project.lua" --love "$LOVE_SRC"

# 1a. Manifest diagnostics: a bad manifest must be rejected with the reason.
compiler/interop/love/manifest_checks.sh "$LOVE_SRC" "$WORK/manifest-checks"

# 1b. Fast registry check (no engine needed): every snippet resolves and an
# unknown chunk is rejected, under ASan/UBSan with GC stress.
compiler/interop/love/aot_smoke.sh "$LOVE_SRC" "$WORK/aot-smoke"
# The thread fixture's registry: worker bodies are pinned modules that no
# static require reaches, so its registry is worth checking too.
compiler/interop/love/aot_smoke.sh "$LOVE_SRC" "$WORK/aot-smoke-l3" \
  compiler/interop/examples/love_native3/love.project.lua

# 2. Configure and build.  Megasource provides every third-party library;
# LÖVE links the LuaNC SDK instead of LuaJIT/Lua 5.1.  The same script backs
# LuaMake's `love build`, so the tested build is the developer build.
BUILD_OUT="$(bash "$REPO"/compiler/interop/love/love_native_build.sh \
  "$LOVE_SRC" "$WORK/build" "$WORK/love_aot.c" "$REPO/compiler/interop")"
echo "$BUILD_OUT" | sed -n '/^executable: /p'
BIN=$(echo "$BUILD_OUT" | sed -n 's/^executable: //p' | tail -1)
[ -n "$BIN" ] || { echo "love executable not found" >&2; exit 1; }
LIBDIRS=$(find "$WORK/build" -name '*.so*' -printf '%h\n' | sort -u | paste -sd: -)
export LD_LIBRARY_PATH="$LIBDIRS:${LD_LIBRARY_PATH:-}"

# 4. A game directory with assets but no Lua source: the game code is native.
GAMEDIR="$WORK/gamedata"
mkdir -p "$GAMEDIR"
echo "asset-only game directory" > "$GAMEDIR/readme.txt"
# A module that was never compiled ahead of time: the strict loader must
# reject it (the game tries to load it when it receives the 'p' key).
echo 'return "poison"' > "$GAMEDIR/poison.lua"

# 5. Virtual X server, a window manager (SDL waits for map events) and
# software OpenGL.
export DISPLAY=:99
Xvfb :99 -screen 0 800x600x24 > "$WORK/xvfb.log" 2>&1 &
XVFB=$!
sleep 2
openbox > "$WORK/openbox.log" 2>&1 &
OPENBOX=$!
trap 'kill $XVFB $OPENBOX 2>/dev/null || true' EXIT

export HOME="$WORK/home"
mkdir -p "$HOME"
export LIBGL_ALWAYS_SOFTWARE=1
export ALSOFT_DRIVERS=null
# The X11 path is what this test proves: do not let SDL choose another driver.
export SDL_VIDEODRIVER=x11
# Safety net only: the test drives the game with xdotool and Escape.
export LOVE_NATIVE_AUTO_FRAMES=6000

# Everything the failure path needs to explain itself.
dump_failure() {
  echo "--- game stdout" >&2; cat "$WORK/game.out" 2>/dev/null || true
  echo "--- game stderr" >&2; cat "$WORK/game.err" 2>/dev/null || true
  echo "--- X11 windows" >&2; xwininfo -root -tree 2>&1 | head -40 || true
  echo "--- xvfb log" >&2; tail -20 "$WORK/xvfb.log" 2>/dev/null || true
  echo "--- openbox log" >&2; tail -20 "$WORK/openbox.log" 2>/dev/null || true
}

# LÖVE 11.5 has a single OpenGL renderer: no renderer argument.
set +e
timeout -k 15 300 "$BIN" "$GAMEDIR" \
  > "$WORK/game.out" 2> "$WORK/game.err" &
GAME=$!
set -e
# Wait for the window with a deadline of our own: `xdotool --sync` timed out
# silently on the runner (exit 124 aborted the script through set -e).
WID=""
DEADLINE=$((SECONDS + 240))
while [ "$SECONDS" -lt "$DEADLINE" ]; do
  WID=$(xdotool search --name "LOVE Native" 2>/dev/null | head -1) || WID=""
  if [ -n "$WID" ]; then break; fi
  # The title is set by love.load, so a slow boot has not set it yet: the
  # application's window class is enough to drive the game.  The game's own
  # run line is still the pass criterion - a hung game fails at the exit
  # status below.
  WID=$(xdotool search --class love 2>/dev/null | head -1) || WID=""
  if [ -n "$WID" ]; then echo "window by class (title not set yet): $WID" >&2; break; fi
  if ! kill -0 "$GAME" 2>/dev/null; then break; fi
  sleep 1
done
if [ -z "$WID" ]; then
  echo "the game window never appeared (after ${SECONDS}s)" >&2
  dump_failure
  kill "$GAME" 2>/dev/null || true
  exit 1
fi
echo "window: $WID"
# A window that exists is not necessarily mapped: focusing it too early is an
# X BadMatch (X_SetInputFocus).  Retry until the server or the WM accepts it.
focus_window() {
  local wid=$1 deadline=$((SECONDS + 30))
  while [ "$SECONDS" -lt "$deadline" ]; do
    if xdotool windowactivate --sync "$wid" 2>/dev/null; then return 0; fi
    if xdotool windowfocus --sync "$wid" 2>/dev/null; then return 0; fi
    sleep 0.5
  done
  echo "the game window could not be focused" >&2
  return 1
}
focus_window "$WID"
# Let the game finish loading and settle: a key sent while love.load is still
# creating the window can go to a window that is about to be replaced, and is
# lost (the test then reads moves=0..2 and blames the game).  Re-find and
# re-focus after the settle because the handle may have changed.
sleep 3
WID=$(xdotool search --class love 2>/dev/null | head -1) || WID=""
[ -n "$WID" ] && focus_window "$WID"
# Keys are delivered one at a time with a delay: the test is "the keys reach
# the game", not "a burst is delivered".
for k in Right Right Right p; do
  xdotool key --clearmodifiers --delay 200 "$k"
  sleep 0.5
done
sleep 1
import -window root "$WORK/screen.png"
xdotool key Escape
set +e
wait "$GAME"
GAMESTATUS=$?
set -e
if [ "$GAMESTATUS" -ne 0 ]; then
  echo "the game did not exit cleanly (status $GAMESTATUS; 124 is the timeout)" >&2
  dump_failure
  exit 1
fi

# 6. Evidence: the game's own log and framebuffer capture, plus the
# independent X11 screenshot.
echo "--- game stdout"; cat "$WORK/game.out"
echo "--- game stderr"; cat "$WORK/game.err" >&2
LOG=$(find "$HOME" -name run.log | head -1)
SHOT=$(find "$HOME" -name frame.png | head -1)
[ -n "$LOG" ] || { echo "the game did not write its state log" >&2; exit 1; }
[ -n "$SHOT" ] || { echo "the game did not write its framebuffer capture" >&2; exit 1; }
echo "--- run.log"; cat "$LOG"
grep -q "frames=[1-9]" "$LOG" || { echo "no frame was updated" >&2; exit 1; }
# The three Right presses must be visible in the state: the paddle moves.
MOVES=$(sed -n 's/.*moves=\([0-9]*\).*/\1/p' "$LOG")
PADDLE=$(sed -n 's/.*[^_]paddle=\([-0-9.]*\).*/\1/p' "$LOG")
PSTART=$(sed -n 's/.*paddle_start=\([-0-9.]*\).*/\1/p' "$LOG")
[ -n "$MOVES" ] && [ "$MOVES" -ge 3 ] || { echo "the Right keys did not reach the game (moves=$MOVES)" >&2; exit 1; }
[ -n "$PADDLE" ] && [ "$PADDLE" != "$PSTART" ] || { echo "the paddle did not move (start=$PSTART end=$PADDLE)" >&2; exit 1; }
echo "input: $MOVES key moves, paddle $PSTART -> $PADDLE"
grep -q "poison=rejected" "$LOG" || { echo "an uncompiled module was not rejected (poison=$(sed -n 's/.*poison=//p' "$LOG"))" >&2; exit 1; }
echo "strict AOT: love.filesystem.load of an uncompiled module rejected"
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

# 8. L2: the capabilities L1 does not exercise (images, quads, fonts, canvas,
# shader, camera, audio, physics, mouse, resize, persistence), and the same
# game under conventional LÖVE as the reference.
compiler/interop/love/love_native_l2.sh "$BIN" "$LOVE_SRC" "$WORK/build" "$WORK/l2"

# 9. L3: engine threads running compiled modules, channels between states,
# thread errors and the game restart, native and under conventional LOVE.
compiler/interop/love/love_native_l3.sh "$BIN" "$LOVE_SRC" "$WORK/build" "$WORK/l3"

# 9b. Repeated L3 runs under GC stress: the multithreaded runtime must not
# fail intermittently (the history is in HANDOFF.md).  LOVE_NATIVE_STRESS is
# the number of runs; 0 skips it for a short developer run.  Each process
# boots twice (the game restarts itself), so this is 2x runs of thread
# creation, channels, errors and teardown.
STRESS=${LOVE_NATIVE_STRESS:-0}
if [ "$STRESS" -gt 0 ]; then
  L3GAME="$WORK/l3/gamedata-l3"
  [ -d "$L3GAME" ] || { echo "no L3 game directory for the stress runs" >&2; exit 1; }
  for i in $(seq 1 "$STRESS"); do
    HS="$WORK/l3/stress-home-$i"
    rm -rf "$HS"; mkdir -p "$HS"
    HOME="$HS" LUANC_GCSTRESS=50 LOVE_NATIVE_AUTO_FRAMES=120 \
      timeout -k 15 300 "$BIN" "$L3GAME" \
      > "$WORK/l3/stress-$i.out" 2> "$WORK/l3/stress-$i.err" \
      || { cat "$WORK/l3/stress-$i.err" >&2; echo "L3 stress run $i failed" >&2; exit 1; }
    SLOG=$(find "$HS" -name run.log | head -1)
    [ -n "$SLOG" ] || { echo "L3 stress run $i wrote no log" >&2; exit 1; }
    grep -q "equal=true" "$SLOG" \
      || { cat "$SLOG" >&2; echo "L3 stress run $i: the threaded result differs" >&2; exit 1; }
  done
  echo "LOVE Native L3 stress: $STRESS runs under GC stress passed"
fi

# 10. External corpus: an unmodified real game from the pinned list
# (corpus/README.md), built and run with the same engine.  Opt-in through
# CORPUS_DIR so a developer run stays short.
if [ -n "${CORPUS_DIR:-}" ]; then
  compiler/interop/love/love_native_corpus.sh \
    "$BIN" "$LOVE_SRC" "$WORK/build" "$WORK/corpus" "$CORPUS_DIR" "${CORPUS_NAME:-corpus}"
fi

# 11. Video: an Ogg/Theora stream decoded by the engine's video worker,
# drawn into a canvas and read back, then the same source under
# conventional LOVE (LOVE_NATIVE.md, L4).
compiler/interop/love/love_native_video.sh "$BIN" "$LOVE_SRC" "$WORK/build" "$WORK/video"

# 12. Joystick: SDL's virtual device (CI has no gamepad) reaches the game.
compiler/interop/love/love_native_joystick.sh "$BIN" "$LOVE_SRC" "$WORK/build" "$WORK/joystick"
