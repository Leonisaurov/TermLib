#!/usr/bin/env bash
# Install and run the LuaNC Android APK in a headless emulator and verify the
# LuaNC AOT marker in logcat.
#
# usage: compiler/interop/android/run_emulator.sh <apk> [<avd>]
set -euo pipefail
APK=${1:?apk path}
AVD=${2:-Android14}
SDK=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/opt/android-sdk}}
EMULATOR="$SDK/emulator/emulator"
ADB="$SDK/platform-tools/adb"
[ -x "$EMULATOR" ] || { echo "emulator not found at $EMULATOR" >&2; exit 1; }
[ -f "$APK" ] || { echo "APK not found: $APK" >&2; exit 1; }
LOG=$(mktemp)
"$EMULATOR" -avd "$AVD" -no-window -no-audio -no-boot-anim -no-snapshot \
  -gpu swiftshader_indirect -memory 1024 -cores 1 > "$LOG" 2>&1 &
EMU=$!
cleanup() { "$ADB" emu kill >/dev/null 2>&1 || true; kill "$EMU" 2>/dev/null || true; wait "$EMU" 2>/dev/null || true; }
trap cleanup EXIT
"$ADB" wait-for-device
DEADLINE=$((SECONDS + 240))
while [ "$SECONDS" -lt "$DEADLINE" ]; do
  [ "$("$ADB" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = "1" ] && break
  sleep 2
done
[ "$("$ADB" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = "1" ] \
  || { tail -40 "$LOG" >&2; echo "emulator did not boot" >&2; exit 1; }
"$ADB" uninstall org.luanc.androidprototype >/dev/null 2>&1 || true
"$ADB" install "$APK" >/dev/null
"$ADB" logcat -c
"$ADB" shell am start -n org.luanc.androidprototype/android.app.NativeActivity >/dev/null
DEADLINE=$((SECONDS + 60))
OUT=""
while [ "$SECONDS" -lt "$DEADLINE" ]; do
  OUT=$("$ADB" logcat -d -s LuaNCAndroid:I 2>/dev/null | tr -d '\r' || true)
  if echo "$OUT" | grep -q "LuaNC Android AOT exit="; then break; fi
  sleep 1
done
echo "$OUT"
echo "$OUT" | grep -q "luanc-android-aot-ok" || { echo "missing AOT print marker" >&2; exit 1; }
echo "$OUT" | grep -q "sum=55" || { echo "missing computed AOT value" >&2; exit 1; }
echo "$OUT" | grep -q "LuaNC Android AOT exit=0" || { echo "AOT program failed" >&2; exit 1; }
echo "Android NativeActivity prototype: LuaNC AOT program executed and exited 0"
