#!/usr/bin/env bash
# Assemble a LOVE Android distribution directory from a built APK.
#
# usage:
#   love_android_package.sh <apk> <love-android.json> <out-dir> <love-src> <sdk-dir>
#
# The directory carries the APK, its metadata (love-android.json), license
# texts (LOVE zlib + LuaNC SDK notices + upstream third-party notice) and
# installation notes.  No production signing key is involved; this is the
# experimental/opt-in LOVE Native Android track.
set -euo pipefail

APK=${1:?apk}
META=${2:?metadata json}
OUT=${3:?output directory}
LOVE_SRC=${4:?love source tree}
SDK=${5:?sdk directory}

[ -f "$APK" ] || { echo "love-android-package: APK not found: $APK" >&2; exit 1; }
[ -f "$META" ] || { echo "love-android-package: metadata not found: $META" >&2; exit 1; }
[ -d "$LOVE_SRC" ] || { echo "love-android-package: love source not found: $LOVE_SRC" >&2; exit 1; }
[ -d "$SDK" ] || { echo "love-android-package: SDK not found: $SDK" >&2; exit 1; }

case "$OUT" in
  ""|"/"|"/data"|"/data/home") echo "love-android-package: refusing output $OUT" >&2; exit 1 ;;
esac
rm -rf "$OUT"
mkdir -p "$OUT/licenses"

APK_DIR=$(cd "$(dirname "$APK")" && pwd)
APK_BASE=$(basename "$APK")
cp "$APK" "$OUT/$APK_BASE"
cp "$META" "$OUT/love-android.json"
if [ -d "$APK_DIR/licenses" ]; then
  cp -a "$APK_DIR/licenses/." "$OUT/licenses/"
fi

[ -f "$LOVE_SRC/license.txt" ] && cp "$LOVE_SRC/license.txt" "$OUT/licenses/LOVE.txt"
for f in LICENSES.md VERSION; do
  [ -f "$SDK/$f" ] && cp "$SDK/$f" "$OUT/licenses/SDK-$f"
done
for f in "$SDK"/love/android/THIRD-PARTY-LICENSES.md; do
  [ -f "$f" ] && cp "$f" "$OUT/licenses/"
done

APP_ID=$(sed -n 's/.*"application_id": "\([^"]*\)".*/\1/p' "$META" | head -1)
ABI=$(sed -n 's/.*"abi": "\([^"]*\)".*/\1/p' "$META" | head -1)
SHA=$(sha256sum "$OUT/$APK_BASE" | awk '{print $1}')
cat > "$OUT/README.txt" <<EOF
LOVE Native Android (experimental, opt-in) - $ABI
=================================================
APK:            $APK_BASE
SHA-256:        $SHA
Application ID: $APP_ID

This game is compiled ahead of time by LuaNC into native code inside
liblove.so.  It ships assets only (no Lua source, no LuaJIT, no bytecode VM);
love.filesystem.read/load are strict AOT.

Install and run on an Android device with USB debugging enabled:

    adb install -r $APK_BASE
    adb shell am start -n $APP_ID/org.love2d.android.GameActivity
    adb logcat -s SDL/APP:* | grep TERMLIB

Uninstall:

    adb uninstall $APP_ID

The package uses a debug signature (not for store publication).  See the
repository docs/love-native.md and docs/ANDROID_NATIVE.md for the emulator
validation, physical-device checklist and known limitations.
EOF

echo "package: $OUT"
