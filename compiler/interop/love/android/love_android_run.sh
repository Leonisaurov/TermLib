#!/usr/bin/env bash
# Install and launch a LOVE Android APK through adb (device or emulator).
#
# usage:
#   love_android_run.sh <apk> [--application-id ID] [--serial SERIAL]
#                       [--timeout SECONDS] [--no-install] [--detach]
#
# Defaults: install with adb install -r, clear logcat, start
# ID/org.love2d.android.GameActivity with am start -W, wait until the process
# ends (or --timeout, default 0 = wait), then print the app's logcat lines.
# --detach starts the app and returns after the activity is launched.
set -euo pipefail

[ $# -ge 1 ] || { echo "usage: love_android_run.sh <apk> [options]" >&2; exit 2; }
APK=$1; shift
[ -f "$APK" ] || { echo "love-android-run: APK not found: $APK" >&2; exit 2; }

APPLICATION_ID=""; SERIAL=""; TIMEOUT=0; INSTALL=1; DETACH=0
while [ $# -gt 0 ]; do
  case "$1" in
    --application-id) APPLICATION_ID=$2; shift 2 ;;
    --serial) SERIAL=$2; shift 2 ;;
    --timeout) TIMEOUT=$2; shift 2 ;;
    --no-install) INSTALL=0; shift ;;
    --detach) DETACH=1; shift ;;
    *) echo "love-android-run: unknown option $1" >&2; exit 2 ;;
  esac
done
if [ -z "$APPLICATION_ID" ]; then
  META="$(dirname "$APK")/love-android.json"
  if [ -f "$META" ]; then
    APPLICATION_ID=$(sed -n 's/.*"application_id": "\([^"]*\)".*/\1/p' "$META" | head -1)
  fi
fi
[ -n "$APPLICATION_ID" ] || { echo "love-android-run: --application-id is required (no love-android.json next to the APK)" >&2; exit 2; }
command -v adb >/dev/null 2>&1 || { echo "love-android-run: adb not found on PATH" >&2; exit 1; }

ADB=(adb)
[ -n "$SERIAL" ] && ADB=(adb -s "$SERIAL")
"${ADB[@]}" get-state >/dev/null 2>&1 || { echo "love-android-run: no Android device/emulator ($("${ADB[@]}" devices 2>&1 | tail -n +2 | tr '\n' ' '))" >&2; exit 1; }

COMPONENT="$APPLICATION_ID/org.love2d.android.GameActivity"
if [ "$INSTALL" = 1 ]; then
  echo "== installing $(basename "$APK") ($APPLICATION_ID)"
  "${ADB[@]}" install -r "$APK" >/dev/null
fi
"${ADB[@]}" logcat -c
echo "== starting $COMPONENT"
START=$("${ADB[@]}" shell am start -W -n "$COMPONENT" 2>&1 | tr -d '\r')
echo "$START"
echo "$START" | grep -q 'Status: ok' || { echo "love-android-run: am start did not succeed" >&2; exit 1; }
if [ "$DETACH" = 1 ]; then
  echo "love-android-run: started (detached)"
  exit 0
fi

PID=$("${ADB[@]}" shell pidof "$APPLICATION_ID" 2>/dev/null | tr -d '\r' | awk '{print $1}')
echo "== process: ${PID:-unknown}"
START_SECS=$SECONDS
while :; do
  CUR=$("${ADB[@]}" shell pidof "$APPLICATION_ID" 2>/dev/null | tr -d '\r' | awk '{print $1}')
  [ -z "$CUR" ] && break
  if [ "$TIMEOUT" -gt 0 ] && [ $((SECONDS - START_SECS)) -ge "$TIMEOUT" ]; then
    echo "love-android-run: still running after ${TIMEOUT}s (process $CUR)" >&2
    "${ADB[@]}" logcat -d -v time "*:S" -s SDL/APP:* 2>/dev/null | tail -40 || true
    exit 124
  fi
  sleep 1
done
echo "== process ended after $((SECONDS - START_SECS))s; logcat:"
if [ -n "$PID" ]; then
  "${ADB[@]}" logcat -d -v time --pid="$PID" 2>/dev/null | tail -120 || "${ADB[@]}" logcat -d -v time | tail -120
else
  "${ADB[@]}" logcat -d -v time | tail -120
fi
