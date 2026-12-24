#!/usr/bin/env bash
# LOVE Native corpus: build one unmodified external LOVE game and run it.
#
# Nothing in the game is changed: the AOT registry is generated from every
# *.lua under the game root (ad-hoc --game mode), the engine is relinked with
# it, and the game runs from its own directory so its assets are where they
# have always been.  The run proves three things separately:
#   window   - the game opened a window and drew something (non-blank capture)
#   quit     - the scripted key(s) made it exit, and the exit status
#   strict   - no run-time compilation was attempted (no strict-AOT error)
#
# usage (from the repository root, with the engine already built):
#   compiler/interop/love/love_native_corpus.sh \
#     <love-native executable> <love source> <cmake build dir> <workdir> <game dir> [name]
#
# Environment: CORPUS_KEYS (default "Escape"), space separated key names sent
# in order; CORPUS_WAIT (seconds to wait for the window, default 60);
# CORPUS_LINGER (seconds after the keys before forcing the game to die, 20).
set -euo pipefail

BIN=${1:?love native executable}
LOVE_SRC=${2:?love source directory}
BUILD=${3:?cmake build directory}
WORK=${4:?work directory}
GAMEDIR=${5:?game directory}
NAME=${6:-$(basename "$GAMEDIR")}
REPO=$(pwd)
LUA=${LUA:-$(command -v lua5.4 || command -v lua)}
KEYS=${CORPUS_KEYS:-Escape}
WAIT=${CORPUS_WAIT:-60}
LINGER=${CORPUS_LINGER:-20}
mkdir -p "$WORK"

export DISPLAY=${DISPLAY:-:99}
export LIBGL_ALWAYS_SOFTWARE=1
export ALSOFT_DRIVERS=null
export SDL_VIDEODRIVER=x11

fail() { echo "corpus FAIL ($NAME): $*" >&2; exit 1; }

# 1. Registry from the game directory alone, then relink the executable.
"$LUA" compiler/interop/tools/love_aot.lua \
  --love "$LOVE_SRC" --game "$GAMEDIR" --out "$WORK/aot.c"
cmake -S "$LOVE_SRC" -B "$BUILD" -DLUANC_AOT_SOURCE="$WORK/aot.c" > /dev/null
cmake --build "$BUILD" --target love -j"$(nproc)" > "$WORK/build.log" 2>&1 \
  || { tail -20 "$WORK/build.log" >&2; fail "the engine did not build"; }

# 2. The game runs from its own directory, with a fresh HOME (its save
# directory starts empty).
HOMEC="$WORK/home"
rm -rf "$HOMEC"; mkdir -p "$HOMEC"
HOME="$HOMEC" "$BIN" "$GAMEDIR" > "$WORK/game.out" 2> "$WORK/game.err" &
PID=$!

# 3. Wait for the window with a deadline.
WID=""
DEADLINE=$((SECONDS + WAIT))
while [ "$SECONDS" -lt "$DEADLINE" ]; do
  WID=$(xdotool search --pid "$PID" 2>/dev/null | head -1) || WID=""
  [ -n "$WID" ] && break
  kill -0 "$PID" 2>/dev/null || break
  sleep 1
done
if [ -z "$WID" ]; then
  kill "$PID" 2>/dev/null || true
  wait "$PID" 2>/dev/null || true
  echo "--- stdout" >&2; cat "$WORK/game.out" >&2 || true
  echo "--- stderr" >&2; cat "$WORK/game.err" >&2 || true
  fail "no window appeared in ${WAIT}s"
fi

# 4. Let it draw, capture the window itself, then send the keys.
sleep 3
# A GL window can make ImageMagick's X11 capture wait forever: bound it and
# fall back to the root window, which the L1 test already captures.
timeout 10 import -window "$WID" "$WORK/shot.png" 2>/dev/null \
  || timeout 10 import -window root "$WORK/shot.png"
COLORS=$(identify -format "%k" "$WORK/shot.png" 2>/dev/null || echo 0)
for k in $KEYS; do
  xdotool windowactivate --sync "$WID" 2>/dev/null || xdotool windowfocus --sync "$WID" 2>/dev/null || true
  xdotool key --window "$WID" "$k" 2>/dev/null || xdotool key "$k" || true
  sleep 1
done

# 5. Wait for the exit; a game that does not quit is killed and reported.
QUIT=no
DEADLINE=$((SECONDS + LINGER))
while [ "$SECONDS" -lt "$DEADLINE" ]; do
  kill -0 "$PID" 2>/dev/null || { QUIT=yes; break; }
  sleep 1
done
if [ "$QUIT" = no ]; then
  kill "$PID" 2>/dev/null || true
  sleep 5
  kill -9 "$PID" 2>/dev/null || true
fi
set +e
wait "$PID"
STATUS=$?
set -e

# 6. Verdict: a boot is a window with a non-blank capture and no attempt to
# compile Lua at run time.
AOT_ERROR=no
if grep -qE "not compiled ahead of time|strict AOT|run-time compilation is disabled" "$WORK/game.err" "$WORK/game.out"; then
  AOT_ERROR=yes
fi
echo "corpus: name=$NAME window=yes colors=$COLORS quit=$QUIT exit=$STATUS aot_error=$AOT_ERROR"
if [ "$AOT_ERROR" = yes ]; then
  echo "--- stdout" >&2; tail -20 "$WORK/game.out" >&2
  echo "--- stderr" >&2; tail -20 "$WORK/game.err" >&2
  fail "the game tried to compile Lua at run time"
fi
[ "$COLORS" -gt 3 ] || fail "the capture is blank ($COLORS colors)"
echo "corpus: $NAME boots and draws ($COLORS colors)"
