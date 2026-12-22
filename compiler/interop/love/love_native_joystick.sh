#!/usr/bin/env bash
# LOVE Native joystick: the engine attaches SDL's virtual joystick (a test
# hook, LOVE_NATIVE_VIRTUAL_JOYSTICK) because a CI machine has no gamepad,
# and the game must see the device through Lua.  The same source under
# conventional LOVE sees no joystick: that proves the device is virtual.
#
# usage (from the repository root, with the engine already built):
#   compiler/interop/love/love_native_joystick.sh \
#     <love-native executable> <love source> <cmake build dir> <workdir>
set -euo pipefail

BIN=${1:?love native executable}
LOVE_SRC=${2:?love source directory}
BUILD=${3:?cmake build directory}
WORK=${4:?work directory}
REPO=$(pwd)
LUA=${LUA:-$(command -v lua5.4 || command -v lua)}
GAME=compiler/interop/examples/love_joystick
mkdir -p "$WORK"
export DISPLAY=${DISPLAY:-:99}
export LIBGL_ALWAYS_SOFTWARE=1
export ALSOFT_DRIVERS=null
export SDL_VIDEODRIVER=x11

fail() { echo "joystick FAIL: $*" >&2; exit 1; }

"$LUA" compiler/interop/tools/love_aot.lua \
  --love "$LOVE_SRC" --manifest "$GAME/love.project.lua" --out "$WORK/aot.c"
cmake -S "$LOVE_SRC" -B "$BUILD" -DLUANC_AOT_SOURCE="$WORK/aot.c" > /dev/null
cmake --build "$BUILD" --target love -j"$(nproc)" > "$WORK/build.log" 2>&1 \
  || { tail -20 "$WORK/build.log" >&2; fail "the engine did not build"; }
LIBDIRS=$(find "$BUILD" -name '*.so*' -printf '%h\n' 2>/dev/null | sort -u | paste -sd: -)
export LD_LIBRARY_PATH="$LIBDIRS:${LD_LIBRARY_PATH:-}"

# 1. Native: the virtual device exists and reaches Lua.
HOMEN="$WORK/home-joy"
rm -rf "$HOMEN"; mkdir -p "$HOMEN"
HOME="$HOMEN" LOVE_NATIVE_VIRTUAL_JOYSTICK=4,12,1 timeout -k 15 120 "$BIN" "$GAME" \
  > "$WORK/out" 2> "$WORK/err" \
  || { cat "$WORK/out" "$WORK/err" >&2; fail "the native joystick game did not exit cleanly"; }
LOG=$(find "$HOMEN" -name run.log | head -1)
[ -n "$LOG" ] || { cat "$WORK/out" "$WORK/err" >&2; fail "no run.log from the native run"; }
cat "$LOG"
grep -qE "joysticks=[1-9]" "$LOG" || fail "the virtual joystick is not visible (virtual device only)"
grep -qE "added=[1-9]" "$LOG" || fail "love.joystickadded did not fire"
echo "the virtual joystick is visible: this is SDL's virtual device, not hardware"

# 2. Reference: conventional LOVE has no such hook, so no device appears.
#    That is the evidence that the device comes from the hook, not the host.
if command -v love > /dev/null 2>&1; then
  HOMER="$WORK/home-joy-ref"
  rm -rf "$HOMER"; mkdir -p "$HOMER"
  HOME="$HOMER" LOVE_NATIVE_VIRTUAL_JOYSTICK=4,12,1 timeout -k 15 120 love "$GAME" \
    > "$WORK/refout" 2> "$WORK/referr" \
    || { cat "$WORK/refout" "$WORK/referr" >&2; fail "the reference joystick game did not exit cleanly"; }
  REFLOG=$(find "$HOMER" -name run.log | head -1)
  [ -n "$REFLOG" ] || fail "no run.log from the reference run"
  cat "$REFLOG"
  grep -q "joysticks=0" "$REFLOG" \
    || fail "conventional LOVE saw a joystick: the device is not the hook's"
  echo "reference comparison: conventional LOVE (no hook) sees no joystick"
else
  echo "reference: conventional LOVE is not installed here; the comparison needs it"
fi

echo "LOVE Native joystick: virtual device events reach the game"
