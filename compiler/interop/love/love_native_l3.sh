#!/usr/bin/env bash
# LOVE Native L3: threads.  Four engine thread states run compiled game modules,
# exchange data through channels, report an error to the main state, and the
# game restarts itself once - then the same source runs under conventional LOVE.
#
# usage (from the repository root, with the engine already built):
#   compiler/interop/love/love_native_l3.sh \
#     <love-native executable> <love source> <cmake build dir> <workdir>
set -euo pipefail

BIN=${1:?love native executable}
LOVE_SRC=${2:?love source directory}
BUILD=${3:?cmake build directory}
WORK=${4:?work directory}
REPO=$(pwd)
LUA=${LUA:-$(command -v lua5.4 || command -v lua)}
GAME=compiler/interop/examples/love_native3
mkdir -p "$WORK"
export DISPLAY=${DISPLAY:-:99}
export LIBGL_ALWAYS_SOFTWARE=1
export ALSOFT_DRIVERS=null
export SDL_VIDEODRIVER=x11
export LOVE_NATIVE_AUTO_FRAMES=${LOVE_NATIVE_AUTO_FRAMES:-90}

fail() { echo "L3 FAIL: $*" >&2; exit 1; }

# field <log> <name>: the value of the exact name=... token of a state log.
field() {
  local tok
  for tok in $(cat "$1"); do
    case "$tok" in
      "$2="*) echo "${tok#*=}"; return 0 ;;
    esac
  done
}

# 1. AOT registry from the L3 manifest, then rebuild only the executable.
"$LUA" compiler/interop/tools/love_aot.lua \
  --love "$LOVE_SRC" --manifest "$GAME/love.project.lua" \
  --out "$WORK/love_aot_l3.c" --print-meta
cmake -S "$LOVE_SRC" -B "$BUILD" -DLUANC_AOT_SOURCE="$WORK/love_aot_l3.c" > /dev/null
cmake --build "$BUILD" --target love -j"$(nproc)"

# 2. The game directory holds nothing: no Lua source, no assets.  The worker
# bodies are modules compiled into the executable.
GAMEDIR="$WORK/gamedata-l3"
rm -rf "$GAMEDIR"
mkdir -p "$GAMEDIR"

# check_log <log> <label>: the thread evidence, boot by boot.
check_log() {
  local log=$1 label=$2
  grep -q "workers=4" "$log" || fail "$label: no 4 workers in $(cat "$log")"
  grep -q "results=48" "$log" || fail "$label: not every job returned"
  grep -q "equal=true" "$log" || fail "$label: threaded result differs from the sequential one"
  grep -q "named_ok=true" "$log" || fail "$label: the named channel lost data"
  grep -q "stopped=4" "$log" || fail "$label: a worker was still running after stop"
  grep -q "error_seen=true" "$log" || fail "$label: the failing thread's error was lost"
  grep -q "restart=first_boot" "$log" || fail "$label: the first boot did not run"
  grep -q "restart=second_boot" "$log" || fail "$label: the restart did not boot the game again"
  local cb; cb=$(field "$log" callback_error)
  echo "$label: checksum=$(field "$log" checksum) named=$(field "$log" named) error=$(field "$log" error_message) threaderror_callback=$cb"
}

# 3. Native runs: three consecutive processes, each one with two boots
# (restart), no source on disk.  Every run starts from an empty HOME, so each
# one is a first boot followed by its restart: repeated workloads over
# repeatedly created and closed thread states.
for i in 1 2 3; do
  HOMEN="$WORK/home-l3-$i"
  rm -rf "$HOMEN"; mkdir -p "$HOMEN"
  HOME="$HOMEN" timeout -k 15 180 "$BIN" "$GAMEDIR" > "$WORK/l3-$i.out" 2> "$WORK/l3-$i.err" \
    || { cat "$WORK/l3-$i.out" "$WORK/l3-$i.err" >&2; fail "native run $i did not exit cleanly"; }
  LOGPATH=$(find "$HOMEN" -name run.log | head -1)
  [ -n "$LOGPATH" ] || { cat "$WORK/l3-$i.out" "$WORK/l3-$i.err" >&2; fail "no run.log from native run $i"; }
  cp "$LOGPATH" "$WORK/l3-$i.log"
  cat "$WORK/l3-$i.log"
  check_log "$WORK/l3-$i.log" "native run $i"
done

# 4. Reference: the same sources under conventional LOVE (where the worker
# body is read from worker.lua).
if command -v love > /dev/null 2>&1; then
  REFDIR="$WORK/refgame-l3"
  rm -rf "$REFDIR"; mkdir -p "$REFDIR"
  cp "$GAME"/main.lua "$GAME"/worker.lua "$GAME"/failing.lua "$REFDIR/"
  HOMER="$WORK/home-l3-ref"
  rm -rf "$HOMER"; mkdir -p "$HOMER"
  HOME="$HOMER" timeout -k 15 180 love "$REFDIR" > "$WORK/l3ref.out" 2> "$WORK/l3ref.err" \
    || { cat "$WORK/l3ref.out" "$WORK/l3ref.err" >&2; fail "the reference L3 game did not exit cleanly"; }
  REFLOG=$(find "$HOMER" -name run.log | head -1)
  [ -n "$REFLOG" ] || fail "no run.log from the reference run"
  cp "$REFLOG" "$WORK/l3ref.log"
  cat "$WORK/l3ref.log"
  check_log "$WORK/l3ref.log" "reference"
  echo "reference comparison: threads, channels, errors and restart under LOVE $(love --version 2>/dev/null | head -1)"
else
  echo "reference: conventional LOVE is not installed here; the comparison needs it (the workflow installs it)"
  exit 1
fi

# 5. The strict AOT contract still holds for the L3 executable.
compiler/interop/love/audit_love_native.sh "$BIN" "$GAME"
echo "LOVE Native L3: threads, channels, thread errors and restart verified"
