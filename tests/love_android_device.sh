#!/usr/bin/env bash
# Validate an ARM64/other debug LÖVE Android APK on a real device over ADB.
#
# This is the physical-device companion to tests/love_android_emulator.sh:
#   1. records APK sha256/size/love-android.json and device provenance;
#   2. runs the functional/lifecycle harness in --physical mode (fresh install,
#      cold start, coroutine/JNI probe, assets/audio/rendering, touch/swipe,
#      keyboard, HOME pause/resume, rotation/resize, QUIT/save persistence,
#      cold restart, BACK termination, screenshots/public metrics; root-only
#      evdev two-finger injection is explicitly skipped and recorded);
#   3. runs the repeated benchmark workload (unless --no-benchmark) and writes
#      benchmark.json/benchmark.md + per-run logcat/JSON.
#
# usage:
#   tests/love_android_device.sh <apk> <workdir> [--label NAME]
#       [--application-id ID] [--serial SERIAL] [--runs N] [--seconds S]
#       [--no-benchmark]
#
# Requirements: adb, Python 3, a device with USB debugging authorized.  The
# APK must be debug-signed/debuggable for `run-as` (both native and
# conventional CI artifacts are debug builds).  Physical-device execution is
# never claimed from an emulator run; device.json records the detected kind.
set -euo pipefail

[ $# -ge 2 ] || { echo "usage: tests/love_android_device.sh <apk> <workdir> [options]" >&2; exit 2; }
APK=$1; WORK=$2; shift 2
LABEL=native; APP_ID=org.termlib.love_android_test; SERIAL=${ANDROID_SERIAL:-}
RUNS=3; SECONDS_BENCH=12; NO_BENCH=0
while [ $# -gt 0 ]; do
  case "$1" in
    --label) LABEL=$2; shift 2 ;;
    --application-id) APP_ID=$2; shift 2 ;;
    --serial) SERIAL=$2; shift 2 ;;
    --runs) RUNS=$2; shift 2 ;;
    --seconds) SECONDS_BENCH=$2; shift 2 ;;
    --no-benchmark) NO_BENCH=1; shift ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
done
[ -f "$APK" ] || { echo "APK not found: $APK" >&2; exit 2; }
APK=$(cd "$(dirname "$APK")" && pwd)/$(basename "$APK")
REPO=$(cd "$(dirname "$0")/.." && pwd)
mkdir -p "$WORK"
WORK=$(cd "$WORK" && pwd)

if command -v adb >/dev/null 2>&1; then ADB_BIN=adb;
elif [ -x "${ANDROID_SDK_ROOT:-}/platform-tools/adb" ]; then ADB_BIN="${ANDROID_SDK_ROOT}/platform-tools/adb";
elif [ -x "${ANDROID_HOME:-}/platform-tools/adb" ]; then ADB_BIN="${ANDROID_HOME}/platform-tools/adb";
else echo "adb not found on PATH or ANDROID_HOME" >&2; exit 2; fi
ADB=("$ADB_BIN")
[ -n "$SERIAL" ] && ADB+=(-s "$SERIAL")
"${ADB[@]}" wait-for-device
command -v sha256sum >/dev/null 2>&1 || command -v shasum >/dev/null 2>&1 || { echo "sha256 tool required" >&2; exit 2; }

# Device provenance (key=value text + copied build metadata).
PROVENANCE="$WORK/provenance.txt"
{
  echo "timestamp_utc=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "apk=$APK"
  echo "apk_bytes=$(wc -c < "$APK" | tr -d ' ')"
  if command -v sha256sum >/dev/null 2>&1; then
    echo "apk_sha256=$(sha256sum "$APK" | awk '{print $1}')"
  else
    echo "apk_sha256=$(shasum -a 256 "$APK" | awk '{print $1}')"
  fi
  for prop in ro.product.manufacturer ro.product.model ro.product.device \
              ro.product.brand ro.product.name ro.product.cpu.abi \
              ro.build.version.release ro.build.version.sdk ro.build.fingerprint \
              ro.hardware ro.kernel.qemu ro.boot.qemu ro.build.characteristics; do
    echo "$prop=$("${ADB[@]}" shell getprop "$prop" 2>/dev/null | tr -d '\r' | head -1 || true)"
  done
  echo "wm_size=$("${ADB[@]}" shell wm size 2>/dev/null | tr -d '\r' | tail -1 || true)"
  echo "wm_density=$("${ADB[@]}" shell wm density 2>/dev/null | tr -d '\r' | tail -1 || true)"
  echo "adb_version=$("$ADB_BIN" version 2>/dev/null | tr '\n' ' ' || true)"
} > "$PROVENANCE"
if [ -f "$(dirname "$APK")/love-android.json" ]; then
  cp "$(dirname "$APK")/love-android.json" "$WORK/love-android.json"
fi
echo "== provenance: $PROVENANCE"
grep -E '^(timestamp_utc|apk_|ro\.product\.(model|cpu\.abi)|ro\.build\.version|ro\.product\.model|ro\.hardware|ro\.kernel\.qemu|wm_)' "$PROVENANCE" || true
echo "== note: physical-device run only if device_kind in functional/metrics is physical"

FUNCTIONAL_DIR="$WORK/functional"
FUNC_ARGS=("$APK" "$FUNCTIONAL_DIR" --physical --label "$LABEL" --application-id "$APP_ID")
[ -n "$SERIAL" ] && FUNC_ARGS+=(--serial "$SERIAL")
echo "== running functional/lifecycle harness (--physical)"
bash "$REPO/tests/love_android_emulator.sh" "${FUNC_ARGS[@]}"

if [ "$NO_BENCH" != 1 ]; then
  BENCH_DIR="$WORK/benchmark"
  BENCH_ARGS=(--apk "$LABEL=$APK" --workdir "$BENCH_DIR" --application-id "$APP_ID"
    --runs "$RUNS" --warmups 1 --seconds "$SECONDS_BENCH")
  [ -n "$SERIAL" ] && BENCH_ARGS+=(--serial "$SERIAL")
  case "$(sed -n 's/^ro\.kernel\.qemu=//p' "$PROVENANCE")" in
    1) BENCH_ARGS+=(--adb-root) ;;
  esac
  echo "== running repeated benchmark workload ($RUNS measured runs)"
  python3 "$REPO/tests/android_bench.py" "${BENCH_ARGS[@]}"
fi

echo "== results"
echo "  provenance: $PROVENANCE"
echo "  functional metrics: $FUNCTIONAL_DIR/metrics.json"
echo "  functional logcat:  $FUNCTIONAL_DIR/logcat-run1.txt, $FUNCTIONAL_DIR/logcat-run2.txt"
echo "  screenshots:        $FUNCTIONAL_DIR/screen-ready.png, screen-rotated.png, screen-restarted.png, app-frame.png"
if [ "$NO_BENCH" != 1 ]; then
  echo "  benchmark markdown: $WORK/benchmark/benchmark.md"
  echo "  benchmark JSON:     $WORK/benchmark/benchmark.json"
  echo "  benchmark runs/logs:$WORK/benchmark/run-*.json, logcat-*.txt"
fi
