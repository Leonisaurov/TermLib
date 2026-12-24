#!/usr/bin/env bash
# Functional Android emulator/device validation for a LOVE Android APK.
#
# Drives the real installed application through adb: cold start, assets,
# graphics/shader/canvas, single touch, swipe, simultaneous two-finger touch
# (evdev protocol-B injection), keyboard, audio/music, HOME pause + resume,
# orientation/resize, QUIT button clean exit, persistent save across a cold
# restart, Android BACK termination, screenshots and resource metrics.
#
# usage:
#   tests/love_android_emulator.sh <apk> <workdir> [--label NAME]
#                                  [--application-id ID] [--serial SERIAL]
#                                  [--physical | --allow-no-root]
#
# Requires an already booted emulator/device (or ANDROID_SERIAL).  With root
# adb (google_apis AOSP emulator image) it also injects two-finger evdev
# events and verifies simultaneous touches.  On a physical device pass
# --physical (implies --allow-no-root): the same functional/lifecycle checks
# run, root-only two-finger evdev injection is skipped and recorded as such.
set -euo pipefail

[ $# -ge 2 ] || { echo "usage: tests/love_android_emulator.sh <apk> <workdir> [options]" >&2; exit 2; }
APK=$1; WORK=$2; shift 2
LABEL=native; APP_ID=""; SERIAL=${ANDROID_SERIAL:-}
PHYSICAL=0; ALLOW_NO_ROOT=0; HAS_ROOT=1; MULTITOUCH_INJECTED=1
while [ $# -gt 0 ]; do
  case "$1" in
    --label) LABEL=$2; shift 2 ;;
    --application-id) APP_ID=$2; shift 2 ;;
    --serial) SERIAL=$2; shift 2 ;;
    --physical) PHYSICAL=1; ALLOW_NO_ROOT=1; shift ;;
    --allow-no-root) ALLOW_NO_ROOT=1; shift ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
done
[ -f "$APK" ] || { echo "APK not found: $APK" >&2; exit 2; }
APK=$(cd "$(dirname "$APK")" && pwd)/$(basename "$APK")
mkdir -p "$WORK"
WORK=$(cd "$WORK" && pwd)
REPO=$(cd "$(dirname "$0")/.." && pwd)
if command -v adb >/dev/null 2>&1; then ADB_BIN=adb;
elif [ -x "${ANDROID_SDK_ROOT:-}/platform-tools/adb" ]; then ADB_BIN="${ANDROID_SDK_ROOT}/platform-tools/adb";
elif [ -x "${ANDROID_HOME:-}/platform-tools/adb" ]; then ADB_BIN="${ANDROID_HOME}/platform-tools/adb";
else echo "adb not found on PATH or ANDROID_HOME" >&2; exit 2; fi
ADB=("$ADB_BIN")
[ -n "$SERIAL" ] && ADB+=(-s "$SERIAL")
if [ -z "$APP_ID" ]; then
  META="$(dirname "$APK")/love-android.json"
  if [ -f "$META" ]; then
    APP_ID=$(sed -n 's/.*"application_id": "\([^"]*\)".*/\1/p' "$META" | head -1)
  fi
fi
[ -n "$APP_ID" ] || { echo "application id not given and no love-android.json next to APK" >&2; exit 2; }
ACTIVITY="$APP_ID/org.love2d.android.GameActivity"
IDENTITY=termlib_love_android_test
LOGCAT="$WORK/logcat.txt"
LOG="$WORK/termlib.log"
METRICS="$WORK/metrics.json"

fail() {
  echo "ANDROID-TEST($LABEL) FAIL: $*" >&2
  local tb
  tb=$("${ADB[@]}" shell "ls -t /data/tombstones/tombstone_* 2>/dev/null | head -1" 2>/dev/null | tr -d '\r' || true)
  if [ -n "$tb" ]; then
    "${ADB[@]}" exec-out cat "$tb" > "$WORK/tombstone.txt" 2>/dev/null || true
    echo "tombstone: $tb" >&2
  fi
  "${ADB[@]}" logcat -d -v time 2>/dev/null | grep -E 'TERMLIB_ANDROID|FATAL EXCEPTION|AndroidRuntime|SDL/APP|libc|DEBUG' | tail -160 >&2 || true
  exit 1
}
note() { echo "== [$LABEL] $*"; }

grab() {
  "${ADB[@]}" logcat -d -v time > "$LOGCAT" 2>/dev/null || true
  grep 'TERMLIB_ANDROID' "$LOGCAT" > "$LOG" 2>/dev/null || true
}
count_re() { grep -c -E "$1" "$LOG" 2>/dev/null || true; }
latest() { grep -E "$1" "$LOG" 2>/dev/null | tail -1 || true; }
wait_re() {
  local pattern=$1 min=$2 timeout=$3 what=$4 deadline=$((SECONDS + $3)) n
  while [ "$SECONDS" -lt "$deadline" ]; do
    grab
    n=$(count_re "$pattern")
    [ "${n:-0}" -ge "$min" ] && return 0
    sleep 0.5
  done
  fail "timeout after ${timeout}s waiting for $what (pattern '$pattern', wanted >= $min, got ${n:-0})"
}
field() {
  local line=$1 key=$2 tok
  for tok in $line; do
    case "$tok" in "$key="*) echo "${tok#*=}"; return 0 ;; esac
  done
  return 1
}
assert_field() {
  local line=$1 key=$2 expected=$3 got
  got=$(field "$line" "$key" || true)
  [ "$got" = "$expected" ] || fail "expected $key=$expected, got '${got:-<missing>}' in: $line"
}
assert_num_gt() {
  local line=$1 key=$2 min=$3 got
  got=$(field "$line" "$key" || true)
  [ -n "$got" ] || fail "missing $key in: $line"
  awk -v v="$got" -v m="$min" 'BEGIN { exit !(v > m) }' \
    || fail "expected $key > $min, got $got in: $line"
}
wait_state_gt() {
  local key=$1 min=$2 timeout=$3 what=$4 deadline=$((SECONDS + $3)) val
  while [ "$SECONDS" -lt "$deadline" ]; do
    grab
    val=$(field "$(latest 'TERMLIB_ANDROID STATE')" "$key" || echo 0)
    if awk -v v="${val:-0}" -v m="$min" 'BEGIN { exit !(v > m) }'; then return 0; fi
    sleep 0.5
  done
  fail "timeout after ${timeout}s waiting for STATE $key > $min ($what); last=${val:-?}"
}
wait_state_ne() {
  local key=$1 old=$2 timeout=$3 what=$4 deadline=$((SECONDS + $3)) val
  while [ "$SECONDS" -lt "$deadline" ]; do
    grab
    val=$(field "$(latest 'TERMLIB_ANDROID STATE')" "$key" || echo "")
    if [ -n "$val" ] && [ "$val" != "$old" ]; then return 0; fi
    sleep 0.5
  done
  fail "timeout after ${timeout}s waiting for STATE $key != '$old' ($what); last='${val:-?}'"
}
png_size() {
  python3 -c 'import struct,sys; d=open(sys.argv[1],"rb").read(24); print("%dx%d" % struct.unpack(">II", d[16:24]))' "$1"
}
assert_app_focused() {
  local focus
  focus=$("${ADB[@]}" shell dumpsys window 2>/dev/null | tr -d '\r' \
    | grep -E 'mCurrentFocus=' || true)
  echo "$focus" | grep -q "$APP_ID" \
    || fail "app is not the focused window (system dialog or ANR overlay?): ${focus:-unknown}"
}
start_app() {
  local out=$1
  "${ADB[@]}" shell am start -W -n "$ACTIVITY" > "$out" 2>&1 || true
  tr -d '\r' < "$out"
  grep -q 'Status: ok' "$out" || { cat "$out" >&2; fail "am start did not succeed"; }
}
pid_of() { "${ADB[@]}" shell pidof "$APP_ID" 2>/dev/null | tr -d '\r' | awk '{print $1}' || true; }
screenshot() {
  local name=$1
  "${ADB[@]}" exec-out screencap -p > "$WORK/$name" 2>/dev/null || true
  [ -s "$WORK/$name" ] || fail "screencap $name is empty"
  python3 "$REPO/tests/png_stats.py" "$WORK/$name" || fail "screenshot $name is blank/unreadable"
}
pull_app_file() {
  local name=$1 dest=$2 spec kind path
  spec=$(app_find_file "$name")
  [ -n "$spec" ] || fail "app file $name not found under /data/data/$APP_ID"
  kind=${spec%%:*}; path=${spec#*:}
  app_cat_file "$spec" "$dest" || true
  [ -s "$dest" ] || fail "app file $name could not be read ($spec)"
  echo "$spec"
}
app_find_file() {
  local name=$1 rel rootpath
  rel=$("${ADB[@]}" shell "run-as $APP_ID sh -c 'find . -name $name 2>/dev/null | head -1'" 2>/dev/null | tr -d '\r' || true)
  if [ -n "$rel" ]; then echo "run-as:$rel"; return; fi
  rootpath=$("${ADB[@]}" shell "find /data/data/$APP_ID /data/user/0/$APP_ID -name '$name' 2>/dev/null | head -1" 2>/dev/null | tr -d '\r' || true)
  if [ -n "$rootpath" ]; then echo "root:$rootpath"; fi
}
app_cat_file() {
  local spec=$1 dest=$2 kind path
  kind=${spec%%:*}; path=${spec#*:}
  case "$kind" in
    run-as) "${ADB[@]}" exec-out run-as "$APP_ID" cat "$path" > "$dest" 2>/dev/null || true ;;
    root) "${ADB[@]}" exec-out cat "$path" > "$dest" 2>/dev/null || true ;;
  esac
}

note "setup: wait for device, screen on, animations off"
"${ADB[@]}" wait-for-device
"${ADB[@]}" root >/dev/null 2>&1 || true
"${ADB[@]}" wait-for-device
ROOT_UID=$("${ADB[@]}" shell id -u 2>/dev/null | tr -d '\r' | head -1)
HAS_ROOT=0
[ "${ROOT_UID:-1}" = 0 ] && HAS_ROOT=1
if [ "$HAS_ROOT" != 1 ]; then
  if [ "$ALLOW_NO_ROOT" != 1 ]; then
    fail "root adb is required for the full emulator harness (pass --physical/--allow-no-root on a physical device)"
  fi
  MULTITOUCH_INJECTED=0
  note "non-root adb: skipping root-only setup and evdev multi-touch injection"
else
  "${ADB[@]}" shell setenforce 0 >/dev/null 2>&1 || true
fi
PROP_QEMU=$("${ADB[@]}" shell getprop ro.kernel.qemu 2>/dev/null | tr -d '\r' || true)
PROP_HW=$("${ADB[@]}" shell getprop ro.hardware 2>/dev/null | tr -d '\r' || true)
DEVICE_KIND=physical
case "$PROP_QEMU:$PROP_HW" in *1*|*ranchu*|*goldfish*) DEVICE_KIND=emulator ;; esac
note "device kind=$DEVICE_KIND root=$HAS_ROOT"
"${ADB[@]}" shell input keyevent 224 >/dev/null 2>&1 || true
"${ADB[@]}" shell wm dismiss-keyguard >/dev/null 2>&1 || true
"${ADB[@]}" shell settings put global window_animation_scale 0 >/dev/null 2>&1 || true
"${ADB[@]}" shell settings put global transition_animation_scale 0 >/dev/null 2>&1 || true
"${ADB[@]}" shell settings put global animator_duration_scale 0 >/dev/null 2>&1 || true
"${ADB[@]}" shell settings put global hide_error_dialogs 1 >/dev/null 2>&1 || true
"${ADB[@]}" shell settings put secure anr_show_background 0 >/dev/null 2>&1 || true
"${ADB[@]}" shell settings put global show_first_crash_dialog 0 >/dev/null 2>&1 || true
"${ADB[@]}" shell settings put system accelerometer_rotation 1 >/dev/null 2>&1 || true
note "waiting 15s for post-boot system services to settle"
sleep 15
SCREEN=$("${ADB[@]}" shell wm size | tr -d '\r' | sed -n 's/^Physical size: *//p' | head -1)
[ -n "$SCREEN" ] || SCREEN=$("${ADB[@]}" shell wm size | tr -d '\r' | grep -o '[0-9]*x[0-9]*' | head -1)
W=${SCREEN%x*}; H=${SCREEN#*x}
[ -n "$W" ] && [ -n "$H" ] || fail "cannot read screen size ($SCREEN)"
DENSITY=$("${ADB[@]}" shell wm density 2>/dev/null | tr -d '\r' \
  | awk '/Override density:/ {o=$3} /Physical density:/ {p=$3} END {print o ? o : p}')
[ -n "$DENSITY" ] || fail "cannot read display density from wm density"
SCALE=$(awk -v d="$DENSITY" 'BEGIN { printf "%.6f", d / 160.0 }')
note "screen ${W}x${H} density=${DENSITY}dpi scale=$SCALE"

note "install fresh APK"
"${ADB[@]}" uninstall "$APP_ID" >/dev/null 2>&1 || true
"${ADB[@]}" shell rm -rf "/data/data/$APP_ID" >/dev/null 2>&1 || true
INSTALL_OUT=$("${ADB[@]}" install "$APK" 2>&1 | tr -d '\r' || true)
echo "$INSTALL_OUT"
echo "$INSTALL_OUT" | grep -q 'Success' || fail "adb install failed"
CODE_PATH=$("${ADB[@]}" shell pm path "$APP_ID" 2>/dev/null | tr -d '\r' | sed -n 's/^package://p' | head -1)
INSTALLED_APP_KB=0
if [ -n "$CODE_PATH" ]; then
  INSTALLED_APP_KB=$("${ADB[@]}" shell "du -sk '$(dirname "$CODE_PATH")' 2>/dev/null | awk '{print \$1}'" | tr -d '\r' || echo 0)
  [ -n "$INSTALLED_APP_KB" ] || INSTALLED_APP_KB=0
fi
note "apk=$(wc -c < "$APK" | tr -d ' ')B installed-app=${INSTALLED_APP_KB}KiB"

# ----------------------------------------------------------- cold start #1 --
note "cold start: launch and wait for native READY"
"${ADB[@]}" logcat -c
START1=$WORK/start1.txt
start_app "$START1" >/dev/null
wait_re 'TERMLIB_ANDROID READY' 1 180 "READY from love.load"
grab
READY=$(latest 'TERMLIB_ANDROID READY')
echo "$READY"
assert_field "$READY" os Android
assert_field "$READY" identity "$IDENTITY"
assert_field "$READY" image 32x32
assert_field "$READY" sheet_frames 4
assert_field "$READY" canvas true
assert_field "$READY" shader true
assert_field "$READY" shader_uniform true
assert_field "$READY" fonts 2
assert_num_gt "$READY" audio_blip 0
assert_num_gt "$READY" music 0
FIRST_START_MS=$(sed -n 's/^TotalTime: *\([0-9]*\).*/\1/p' "$START1" | head -1)
FIRST_THIS_MS=$(sed -n 's/^ThisTime: *\([0-9]*\).*/\1/p' "$START1" | head -1)
note "startup TotalTime=${FIRST_START_MS:-?}ms ThisTime=${FIRST_THIS_MS:-?}ms"

note "rendering + audio/music evidence"
wait_re 'TERMLIB_ANDROID STATE' 1 30 "first STATE line"
wait_re 'TERMLIB_ANDROID READY' 2 30 "READY after 30 frames"
grab
STATE=$(latest 'TERMLIB_ANDROID STATE')
assert_num_gt "$STATE" frames 5
assert_app_focused
# Focused coroutine + JNI compatibility probe run in love.load, plus a
# coroutine resumed once per frame for three frames (lifecycle).
wait_re 'TERMLIB_ANDROID COROUTINE summary' 1 30 "coroutine probe summary"
wait_re 'TERMLIB_ANDROID COROUTINE lifecycle=ok' 1 60 "coroutine lifecycle across frames"
grab
for probe in basic nested error wrap; do
  grep -q "TERMLIB_ANDROID COROUTINE $probe=ok" "$LOG" \
    || fail "coroutine probe $probe did not pass (see logcat/log)"
done
grep -q 'TERMLIB_ANDROID COROUTINE print=ok' "$LOG" \
  || fail "print/Lua-call path inside coroutine did not pass"
grep -q 'TERMLIB_ANDROID COROUTINE summary .*fail=0' "$LOG" \
  || fail "coroutine probe reported failures: $(latest 'TERMLIB_ANDROID COROUTINE summary')"
if grep -q 'TERMLIB_ANDROID COROUTINE .*=fail' "$LOG"; then
  fail "coroutine probe failure marker: $(grep 'TERMLIB_ANDROID COROUTINE .*=fail' "$LOG" | head -1)"
fi
if [ "$LABEL" = native ]; then
  grep -q 'TERMLIB_ANDROID COROUTINE close=ok' "$LOG" \
    || fail "native coroutine.close probe did not pass"
  grep -q 'TERMLIB_ANDROID COROUTINE summary .*close_api=true' "$LOG" \
    || fail "native runtime lacks coroutine.close"
else
  if grep -q 'TERMLIB_ANDROID COROUTINE summary .*close_api=true' "$LOG"; then
    grep -q 'TERMLIB_ANDROID COROUTINE close=ok' "$LOG" \
      || fail "conventional coroutine.close probe did not pass"
  else
    grep -q 'TERMLIB_ANDROID COROUTINE close=skipped' "$LOG" \
      || fail "conventional runtime lacks coroutine.close without skip marker"
  fi
fi
grep -q 'TERMLIB_ANDROID COROUTINE lifecycle=start' "$LOG" \
  || fail "coroutine lifecycle did not start"
grep -q 'TERMLIB_ANDROID COROUTINE lifecycle=ok steps=3' "$LOG" \
  || fail "coroutine lifecycle did not complete across frames"
note "coroutine/JNI probe passed: $(latest 'TERMLIB_ANDROID COROUTINE summary')"
screenshot screen-ready.png
# Wait for the streaming music clock to advance.
AUDIO_OK=0
for _ in $(seq 1 30); do
  grab
  T1=$(field "$(latest 'TERMLIB_ANDROID STATE')" music_tell || echo 0)
  sleep 0.5
  grab
  T2=$(field "$(latest 'TERMLIB_ANDROID STATE')" music_tell || echo 0)
  if awk -v a="$T1" -v b="$T2" 'BEGIN { exit !(a > 0.05 && b > a) }'; then AUDIO_OK=1; break; fi
done
[ "$AUDIO_OK" = 1 ] || fail "streaming music did not advance (music_tell=$T1..$T2)"
note "music stream advanced ${T1}s -> ${T2}s"
assert_app_focused

note "single touch tap + swipe (and window/density coordinate calibration)"
grab
BEFORE_TOUCH=$(count_re 'EVENT touchpressed')
BEFORE_REL=$(count_re 'EVENT touchreleased')
BEFORE_TM=$(field "$(latest 'TERMLIB_ANDROID STATE')" touch_moves || echo 0)
BEFORE_TR=$(field "$(latest 'TERMLIB_ANDROID STATE')" touch_releases || echo 0)
BEFORE_SCORE=$(field "$(latest 'TERMLIB_ANDROID STATE')" score || echo 0)
"${ADB[@]}" shell input tap $((W / 2)) $((H / 2))
wait_re 'EVENT touchpressed' $((BEFORE_TOUCH + 1)) 15 "tap touchpressed"
grab
TAP_LINE=$(grep 'EVENT touchpressed' "$LOG" | tail -1 || true)
TAP_X=$(field "$TAP_LINE" x || true); TAP_Y=$(field "$TAP_LINE" y || true)
[ -n "$TAP_X" ] && [ -n "$TAP_Y" ] || fail "no logical touch coordinates in tap event: $TAP_LINE"
# LÖVE reports touch/graphics coordinates in density-scaled units, while adb
# input taps use physical display pixels.  The centre tap calibrates the
# window's screen offset in the current orientation.
SCREEN_OFF_X=$(awk -v p="$((W / 2))" -v l="$TAP_X" -v s="$SCALE" 'BEGIN { printf "%.2f", p - l * s }')
SCREEN_OFF_Y=$(awk -v p="$((H / 2))" -v l="$TAP_Y" -v s="$SCALE" 'BEGIN { printf "%.2f", p - l * s }')
note "coordinate calibration: scale=$SCALE offset=$SCREEN_OFF_X,$SCREEN_OFF_Y (tap $((W / 2)),$((H / 2)) -> logical $TAP_X,$TAP_Y)"
"${ADB[@]}" shell input swipe $((W / 2)) $((H / 2)) $((W / 2 + 90)) $((H / 2 + 60)) 300
wait_re 'EVENT touchreleased' $((BEFORE_REL + 1)) 15 "swipe touchreleased"
wait_re 'EVENT touchmoved' $((BEFORE_TM + 1)) 15 "swipe touchmoved"
wait_state_gt touch_moves "$BEFORE_TM" 15 "swipe touchmoves"
wait_state_gt touch_releases "$BEFORE_TR" 15 "swipe touchreleases"
wait_state_gt score "$BEFORE_SCORE" 15 "swipe score"
wait_state_gt saves 0 15 "saves after touch"
wait_state_gt blips 0 15 "blips after touch"
grab
STATE=$(latest 'TERMLIB_ANDROID STATE')
assert_num_gt "$STATE" touch_moves 0
assert_num_gt "$STATE" touch_releases 0
assert_num_gt "$STATE" score "$BEFORE_SCORE"
assert_num_gt "$STATE" saves 0
assert_num_gt "$STATE" blips 0

if [ "$MULTITOUCH_INJECTED" = 1 ]; then
note "simultaneous two-finger touch (protocol-B evdev injection)"
grab
BEFORE_TP=$(count_re 'EVENT touchpressed')
BEFORE_TM=$(field "$(latest 'TERMLIB_ANDROID STATE')" touch_moves || echo 0)
python3 "$REPO/tests/android_multitouch.py" ${SERIAL:+--serial "$SERIAL"} --width "$W" --height "$H" \
  > "$WORK/multitouch.log" 2>&1 || { cat "$WORK/multitouch.log" >&2; fail "multi-touch injection failed"; }
cat "$WORK/multitouch.log"
wait_re 'EVENT touchpressed' $((BEFORE_TP + 2)) 15 "two touchpressed events"
wait_re 'EVENT touchmoved' 1 15 "two-finger touchmoved"
grab
# Wait for a STATE tick after the multi-touch so max_touches is observed.
MAX_T=0
for _ in $(seq 1 20); do
  grab
  STATE=$(latest 'TERMLIB_ANDROID STATE')
  MAX_T=$(field "$STATE" max_touches || echo 0)
  [ "${MAX_T:-0}" -ge 2 ] && break
  sleep 0.5
done
[ "${MAX_T:-0}" -ge 2 ] || fail "SD card/Lua did not observe two simultaneous touches (max_touches=${MAX_T:-?})"
assert_num_gt "$STATE" touches 2
note "multi-touch observed: max_touches=$MAX_T"
MULTI_ACTIVE=1
for _ in $(seq 1 20); do
  grab
  MULTI_ACTIVE=$(field "$(latest 'TERMLIB_ANDROID STATE')" active_touches || echo 1)
  [ "${MULTI_ACTIVE:-1}" = 0 ] && break
  sleep 0.5
done
[ "${MULTI_ACTIVE:-1}" = 0 ] || fail "two-finger touches did not release cleanly (active_touches=${MULTI_ACTIVE:-?})"
else
  grab
  MAX_T=$(field "$(latest 'TERMLIB_ANDROID STATE')" max_touches || echo 1)
  note "multi-touch evdev injection skipped (non-root adb); manual two-finger check required; max_touches=$MAX_T"
fi

note "keyboard input"
grab; BEFORE_KEY=$(count_re 'EVENT keypressed')
"${ADB[@]}" shell input keyevent KEYCODE_DPAD_RIGHT
wait_re 'EVENT keypressed' $((BEFORE_KEY + 1)) 15 "D-pad right keypressed"
"${ADB[@]}" shell input keyevent KEYCODE_DPAD_LEFT
wait_re 'EVENT keypressed' $((BEFORE_KEY + 2)) 15 "D-pad left keypressed"
grab
grep -q 'EVENT keypressed .*key=right' "$LOG" || fail "LÖVE did not receive the right key"
grep -q 'EVENT keypressed .*key=left' "$LOG" || fail "LÖVE did not receive the left key"

note "pause/resume: HOME then foreground"
grab
FRAMES_BEFORE=$(field "$(latest 'TERMLIB_ANDROID STATE')" frames || echo 0)
FOCUS_BEFORE=$(count_re 'EVENT focus')
"${ADB[@]}" shell input keyevent KEYCODE_HOME
wait_re 'EVENT focus' $((FOCUS_BEFORE + 1)) 15 "focus change on HOME"
grab
grep 'EVENT focus' "$LOG" | tail -1 | grep -q 'value=false' || fail "HOME did not deliver focus=false"
[ -n "$(pid_of)" ] || fail "process died on HOME pause"
sleep 1
"${ADB[@]}" shell am start -W -n "$ACTIVITY" > "$WORK/resume.txt" 2>&1 || true
grep -q 'Status: ok' "$WORK/resume.txt" || { cat "$WORK/resume.txt" >&2; fail "resume am start failed"; }
# The app must render again (frames advance) and report focus/visible changes.
RESUMED=0
for _ in $(seq 1 30); do
  grab
  FRAMES_AFTER=$(field "$(latest 'TERMLIB_ANDROID STATE')" frames || echo 0)
  if [ "${FRAMES_AFTER:-0}" -gt $((FRAMES_BEFORE + 5)) ]; then RESUMED=1; break; fi
  sleep 0.5
done
[ "$RESUMED" = 1 ] || fail "frames did not resume after pause/resume ($FRAMES_BEFORE -> ${FRAMES_AFTER:-?})"
grab
FOCUS_AFTER=$(count_re 'EVENT focus')
[ "$FOCUS_AFTER" -ge $((FOCUS_BEFORE + 2)) ] || fail "focus loss/gain events missing ($FOCUS_BEFORE -> $FOCUS_AFTER)"
grep 'EVENT focus' "$LOG" | tail -1 | grep -q 'value=true' || fail "resume did not deliver focus=true"
note "pause/resume verified: frames $FRAMES_BEFORE -> $FRAMES_AFTER, focus events $FOCUS_BEFORE -> $FOCUS_AFTER"

note "orientation/resize"
grab
RESIZE_BEFORE=$(count_re 'EVENT resize')
WIN_BEFORE=$(field "$(latest 'TERMLIB_ANDROID STATE')" window || echo "")
"${ADB[@]}" emu rotate >/dev/null 2>&1 || true
ROTATED=0
for _ in $(seq 1 30); do
  grab
  RESIZE_AFTER=$(count_re 'EVENT resize')
  if [ "${RESIZE_AFTER:-0}" -gt "${RESIZE_BEFORE:-0}" ]; then ROTATED=1; break; fi
  sleep 0.5
done
if [ "$ROTATED" = 0 ]; then
  # Fallback: a locked user rotation / forced display rotation.
  "${ADB[@]}" shell settings put system accelerometer_rotation 0 >/dev/null 2>&1 || true
  "${ADB[@]}" shell settings put system user_rotation 1 >/dev/null 2>&1 || true
  "${ADB[@]}" shell cmd window user-rotation lock 1 >/dev/null 2>&1 || true
  for _ in $(seq 1 20); do
    grab
    RESIZE_AFTER=$(count_re 'EVENT resize')
    if [ "${RESIZE_AFTER:-0}" -gt "${RESIZE_BEFORE:-0}" ]; then ROTATED=1; break; fi
    sleep 0.5
  done
fi
[ "$ROTATED" = 1 ] || fail "orientation change did not produce a LÖVE resize event (resize count ${RESIZE_BEFORE:-0})"
wait_state_ne window "$WIN_BEFORE" 15 "window dimensions after rotation"
sleep 1
grab
WIN_AFTER=$(field "$(latest 'TERMLIB_ANDROID STATE')" window || echo "")
[ "$WIN_BEFORE" != "$WIN_AFTER" ] || fail "window dimensions did not change after rotation ($WIN_BEFORE -> $WIN_AFTER)"
note "orientation/resize verified: $WIN_BEFORE -> $WIN_AFTER"
sleep 1
screenshot screen-rotated.png
ROT_DIM=$(png_size "$WORK/screen-rotated.png")
CW=${ROT_DIM%x*}; CH=${ROT_DIM#*x}
[ -n "$CW" ] && [ -n "$CH" ] || fail "cannot read rotated screen dimensions ($ROT_DIM)"
note "rotated display ${CW}x${CH}; calibrating current-orientation screen offset"
grab
ROT_TP_BEFORE=$(count_re 'EVENT touchpressed')
"${ADB[@]}" shell input tap $((CW / 2)) $((CH / 2))
wait_re 'EVENT touchpressed' $((ROT_TP_BEFORE + 1)) 15 "rotated calibration tap"
grab
ROT_TAP_LINE=$(grep 'EVENT touchpressed' "$LOG" | tail -1 || true)
ROT_TAP_X=$(field "$ROT_TAP_LINE" x || true); ROT_TAP_Y=$(field "$ROT_TAP_LINE" y || true)
[ -n "$ROT_TAP_X" ] && [ -n "$ROT_TAP_Y" ] || fail "no logical coordinates in rotated tap event: $ROT_TAP_LINE"
ROT_OFF_X=$(awk -v p="$((CW / 2))" -v l="$ROT_TAP_X" -v s="$SCALE" 'BEGIN { printf "%.2f", p - l * s }')
ROT_OFF_Y=$(awk -v p="$((CH / 2))" -v l="$ROT_TAP_Y" -v s="$SCALE" 'BEGIN { printf "%.2f", p - l * s }')
note "rotated calibration: offset=$ROT_OFF_X,$ROT_OFF_Y (tap $((CW / 2)),$((CH / 2)) -> logical $ROT_TAP_X,$ROT_TAP_Y)"

note "collect resource metrics"
PID=$(pid_of)
"${ADB[@]}" shell dumpsys meminfo "$APP_ID" > "$WORK/meminfo.txt" 2>/dev/null || true
"${ADB[@]}" shell top -b -n 1 -p "$PID" > "$WORK/top.txt" 2>/dev/null || true
grab
STATE=$(latest 'TERMLIB_ANDROID STATE')
FRAMES=$(field "$STATE" frames || echo 0)
ELAPSED=$(field "$STATE" elapsed || echo 0)
GC_KB=$(field "$STATE" gc_kb || echo 0)
MUSIC_TELL=$(field "$STATE" music_tell || echo 0)

note "clean exit through the in-game QUIT button"
sleep 1
grab
FINAL_BEFORE=$(count_re 'TERMLIB_ANDROID FINAL')
QUITBTN=$(field "$(latest 'TERMLIB_ANDROID STATE')" quitbtn || true)
[ -n "$QUITBTN" ] || fail "no quitbtn coordinates in STATE"
QX=${QUITBTN%,*}; QY=${QUITBTN#*,}
QPX=$(awk -v o="$ROT_OFF_X" -v q="$QX" -v s="$SCALE" 'BEGIN { printf "%d", o + q * s + 0.5 }')
QPY=$(awk -v o="$ROT_OFF_Y" -v q="$QY" -v s="$SCALE" 'BEGIN { printf "%d", o + q * s + 0.5 }')
[ "${QPX:-0}" -ge 0 ] && [ "${QPX:-0}" -lt "$CW" ] \
  && [ "${QPY:-0}" -ge 0 ] && [ "${QPY:-0}" -lt "$CH" ] \
  || fail "QUIT tap $QPX,$QPY outside rotated display ${CW}x${CH}"
note "QUIT logical $QX,$QY -> physical $QPX,$QPY (scale=$SCALE offset=$ROT_OFF_X,$ROT_OFF_Y)"
"${ADB[@]}" shell input tap "$QPX" "$QPY"
wait_re 'TERMLIB_ANDROID FINAL' $((FINAL_BEFORE + 1)) 15 "FINAL line after QUIT"
grab
FINAL1=$(latest 'TERMLIB_ANDROID FINAL')
echo "$FINAL1"
assert_field "$FINAL1" reason quit-button
SAVED_SCORE=$(field "$FINAL1" score || echo 0)
[ "${SAVED_SCORE:-0}" -gt 0 ] || fail "no score accumulated before exit"
# The Activity must stop after QUIT.  Android may keep the process cached; the
# FINAL log proves the native loop returned cleanly and the force-stop below
# gives the restart a genuinely cold process.
QUIT_GONE=0
for _ in $(seq 1 30); do
  [ -z "$(pid_of)" ] && { QUIT_GONE=1; break; }
  if ! "${ADB[@]}" shell dumpsys activity activities 2>/dev/null | tr -d '\r' \
       | grep -E 'ResumedActivity' | grep -q "$APP_ID"; then
    QUIT_GONE=1; break
  fi
  sleep 0.5
done
if [ "$QUIT_GONE" = 1 ]; then
  note "QUIT: activity stopped (process gone=$([ -z "$(pid_of)" ] && echo yes || echo no))"
else
  fail "activity still resumed after QUIT button"
fi
# The engine screenshot and the save file exist in the app's persistent storage.
FRAME_DEST="$WORK/app-frame.png"
FRAME_PATH=$(pull_app_file termlib_frame.png "$FRAME_DEST")
note "engine capture: $FRAME_PATH"
python3 "$REPO/tests/png_stats.py" "$FRAME_DEST" || fail "engine framebuffer capture is blank/unreadable"
APP_DATA_KB=$("${ADB[@]}" shell "run-as $APP_ID du -sk . 2>/dev/null" | tr -d '\r' | awk '{print $1}' | head -1 || true)
if [ -z "$APP_DATA_KB" ]; then
  APP_DATA_KB=$("${ADB[@]}" shell "du -sk /data/data/$APP_ID 2>/dev/null | awk '{print \$1}'" | tr -d '\r' | head -1 || true)
fi
[ -n "$APP_DATA_KB" ] || APP_DATA_KB=0
SAVE_SPEC=$(app_find_file termlib_save.txt)
[ -n "$SAVE_SPEC" ] || fail "persistent save file not found"
SAVE_PATH=${SAVE_SPEC#*:}
app_cat_file "$SAVE_SPEC" "$WORK/save-value.txt"
SAVE_VALUE=$(tr -d '\r\n' < "$WORK/save-value.txt")
[ "$SAVE_VALUE" = "$SAVED_SCORE" ] || fail "save file '$SAVE_VALUE' != FINAL score $SAVED_SCORE"
note "persistent save file: $SAVE_SPEC = $SAVE_VALUE"
"${ADB[@]}" logcat -d -v time > "$WORK/logcat-run1.txt" 2>/dev/null || true
"${ADB[@]}" shell am force-stop "$APP_ID" >/dev/null 2>&1 || true
sleep 1

note "cold restart #2: persistent save must be loaded"
"${ADB[@]}" logcat -c
START2=$WORK/start2.txt
start_app "$START2" >/dev/null
wait_re 'TERMLIB_ANDROID READY' 1 180 "READY after restart"
wait_re 'TERMLIB_ANDROID READY' 2 30 "READY (frame 30) after restart"
grab
READY2=$(latest 'TERMLIB_ANDROID READY')
assert_num_gt "$READY2" loaded_score $((SAVED_SCORE - 1))
note "restart loaded persistent score $(field "$READY2" loaded_score || echo '?') (saved $SAVED_SCORE)"
SECOND_START_MS=$(sed -n 's/^TotalTime: *\([0-9]*\).*/\1/p' "$START2" | head -1)
note "warm/cold restart TotalTime=${SECOND_START_MS:-?}ms"
screenshot screen-restarted.png

note "Android BACK button terminates the activity cleanly"
"${ADB[@]}" shell input keyevent KEYCODE_BACK
BACK_GONE=0
for _ in $(seq 1 30); do
  [ -z "$(pid_of)" ] && { BACK_GONE=1; break; }
  if ! "${ADB[@]}" shell dumpsys activity activities 2>/dev/null | tr -d '\r' \
       | grep -E 'ResumedActivity' | grep -q "$APP_ID"; then
    BACK_GONE=1; break
  fi
  sleep 0.5
done
[ "$BACK_GONE" = 1 ] || fail "activity is still resumed after Android BACK"
grab
if grep -Eq 'FATAL EXCEPTION|AndroidRuntime: *FATAL|Fatal signal|SIGSEGV' "$LOGCAT"; then
  fail "crash signature in logcat after BACK"
fi
"${ADB[@]}" shell am force-stop "$APP_ID" >/dev/null 2>&1 || true
"${ADB[@]}" logcat -d -v time > "$WORK/logcat-run2.txt" 2>/dev/null || true
note "BACK termination verified: no crash signature, process ended"

# ---------------------------------------------------------------- metrics --
PSS_KB=$(awk '
  /TOTAL PSS:/ { for (i=1;i<=NF;i++) if ($i=="PSS:") { print $(i+1); exit } }
  /^ *TOTAL +[0-9]+/ { print $2; exit }
' "$WORK/meminfo.txt" 2>/dev/null || echo "")
CPU_PCT=$(awk -v pid="$PID" '
  $1 == pid {
    for (i = 2; i < NF; i++) {
      if ($i ~ /^[A-Z]$/ && $(i + 1) ~ /^[0-9]+(\.[0-9]+)?%?$/) {
        v = $(i + 1); gsub(/%/, "", v); print v; exit
      }
    }
  }
' "$WORK/top.txt" 2>/dev/null || echo "")
APK_BYTES=$(wc -c < "$APK" | tr -d ' ')
python3 - "$METRICS" "$LABEL" "$APK" "$APK_BYTES" "${FIRST_START_MS:-0}" "${FIRST_THIS_MS:-0}" \
  "${SECOND_START_MS:-0}" "$FRAMES" "$ELAPSED" "$GC_KB" "${PSS_KB:-0}" "${CPU_PCT:-0}" \
  "$MAX_T" "$SAVED_SCORE" "$MUSIC_TELL" "$INSTALLED_APP_KB" "$APP_DATA_KB" \
  "$MULTITOUCH_INJECTED" "$DEVICE_KIND" <<'PY'
import json, sys
out, label, apk, apk_bytes, start_ms, this_ms, start2_ms, frames, elapsed, gc_kb, pss_kb, cpu, max_t, score, music, installed_kb, data_kb, multitouch_injected, device_kind = sys.argv[1:21]
frames_f = float(frames or 0); elapsed_f = float(elapsed or 0)
avg_ms = (elapsed_f * 1000.0 / frames_f) if frames_f > 0 else 0.0
def numeric_or_text(value):
    try:
        return float(value)
    except (TypeError, ValueError):
        return value
data = {
    "label": label,
    "apk": apk,
    "apk_bytes": int(apk_bytes),
    "installed_app_kb": int(installed_kb or 0),
    "app_data_kb": int(data_kb or 0),
    "cold_start_am_total_ms": int(start_ms),
    "cold_start_am_this_ms": int(this_ms),
    "restart_am_total_ms": int(start2_ms),
    "game_frames": int(frames_f),
    "game_elapsed_s": elapsed_f,
    "avg_frame_ms": round(avg_ms, 3),
    "game_gc_kb": int(float(gc_kb or 0)),
    "mem_total_pss_kb": int(pss_kb) if pss_kb.isdigit() else 0,
    "cpu_percent": numeric_or_text(cpu),
    "max_simultaneous_touches": int(max_t),
    "multitouch_injected": bool(int(multitouch_injected)),
    "device_kind": device_kind,
    "final_score": int(score),
    "music_tell_s": float(music or 0),
    "screenshots": ["screen-ready.png", "screen-rotated.png", "screen-restarted.png", "app-frame.png"],
}
with open(out, "w") as fh:
    json.dump(data, fh, indent=2)
    fh.write("\n")
print("METRICS " + json.dumps(data, separators=(",", ":")))
PY
echo "ANDROID-TEST($LABEL): PASS (apk=$(basename "$APK"), cold=${FIRST_START_MS:-?}ms, max_touches=$MAX_T, score=$SAVED_SCORE)"
