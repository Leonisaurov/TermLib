#!/usr/bin/env bash
# LOVE Native video: an Ogg/Theora stream decoded by the engine's video
# worker thread, drawn into a canvas and read back - then the same source
# under conventional LOVE.
#
# usage (from the repository root, with the engine already built):
#   compiler/interop/love/love_native_video.sh \
#     <love-native executable> <love source> <cmake build dir> <workdir>
set -euo pipefail

BIN=${1:?love native executable}
LOVE_SRC=${2:?love source directory}
BUILD=${3:?cmake build directory}
WORK=${4:?work directory}
REPO=$(pwd)
LUA=${LUA:-$(command -v lua5.4 || command -v lua)}
GAME=compiler/interop/examples/love_video
mkdir -p "$WORK"
export DISPLAY=${DISPLAY:-:99}
export LIBGL_ALWAYS_SOFTWARE=1
export ALSOFT_DRIVERS=null
export SDL_VIDEODRIVER=x11

fail() { echo "video FAIL: $*" >&2; exit 1; }

# 1. Registry from the game directory (no manifest needed), then relink.
"$LUA" compiler/interop/tools/love_aot.lua \
  --love "$LOVE_SRC" --game "$GAME" --out "$WORK/aot.c"
cmake -S "$LOVE_SRC" -B "$BUILD" -DLUANC_AOT_SOURCE="$WORK/aot.c" > /dev/null
cmake --build "$BUILD" --target love -j"$(nproc)" > "$WORK/build.log" 2>&1 \
  || { tail -20 "$WORK/build.log" >&2; fail "the engine did not build"; }
# The build has no RPATH on purpose: the engine library comes from the tree.
LIBDIRS=$(find "$BUILD" -name '*.so*' -printf '%h\n' 2>/dev/null | sort -u | paste -sd: -)
export LD_LIBRARY_PATH="$LIBDIRS:${LD_LIBRARY_PATH:-}"

# check_log <log> <label>: the video evidence.
check_log() {
  local log=$1 label=$2 tell
  cat "$log"
  grep -q "video=yes" "$log" || fail "$label: no video object"
  grep -q "stream=true" "$log" || fail "$label: no video stream"
  grep -q "playing=true" "$log" || fail "$label: the video is not playing"
  grep -q "nonblank=true" "$log" || fail "$label: no decoded pixel reached the canvas"
  tell=$(sed -n 's/.*tell=\([0-9.]*\).*/\1/p' "$log")
  awk -v t="${tell:-0}" 'BEGIN { exit !(t > 0) }' || fail "$label: the stream did not advance (tell=${tell:-?})"
  # Repeated playback: after the clip ends, rewind and play again.
  grep -q "replay=true" "$log" || fail "$label: the video did not replay"
  before=$(sed -n 's/.*tell_before=\([0-9.]*\).*/\1/p' "$log")
  after=$(sed -n 's/.*tell_after=\([0-9.]*\).*/\1/p' "$log")
  awk -v b="${before:-0}" -v a="${after:-0}" 'BEGIN { exit !(a < b) }' \
    || fail "$label: tell did not restart on replay (before=${before:-?} after=${after:-?})"
}

# 2. Native run.
HOMEN="$WORK/home-video"
rm -rf "$HOMEN"; mkdir -p "$HOMEN"
HOME="$HOMEN" timeout -k 15 120 "$BIN" "$GAME" > "$WORK/out" 2> "$WORK/err" \
  || { cat "$WORK/out" "$WORK/err" >&2; fail "the native video game did not exit cleanly"; }
LOG=$(find "$HOMEN" -name run.log | head -1)
[ -n "$LOG" ] || { cat "$WORK/out" "$WORK/err" >&2; fail "no run.log from the native run"; }
check_log "$LOG" "native"

# 3. Reference: the same source under conventional LOVE.
if command -v love > /dev/null 2>&1; then
  HOMER="$WORK/home-video-ref"
  rm -rf "$HOMER"; mkdir -p "$HOMER"
  HOME="$HOMER" timeout -k 15 120 love "$GAME" > "$WORK/refout" 2> "$WORK/referr" \
    || { cat "$WORK/refout" "$WORK/referr" >&2; fail "the reference video game did not exit cleanly"; }
  REFLOG=$(find "$HOMER" -name run.log | head -1)
  [ -n "$REFLOG" ] || fail "no run.log from the reference run"
  check_log "$REFLOG" "reference"
  echo "reference comparison: theora decoding under LOVE $(love --version 2>/dev/null | head -1)"
else
  echo "reference: conventional LOVE is not installed here; the comparison needs it (the workflow installs it)"
fi

echo "LOVE Native video: theora stream decoded, drawn and advancing"
