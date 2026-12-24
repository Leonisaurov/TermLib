#!/usr/bin/env bash
# Build a minimal LuaNC AOT Android APK (NativeActivity) with the NDK.
#
# usage: compiler/interop/android/build_apk.sh <out-dir> [<abi>...]
#   default ABIs: arm64-v8a x86_64
# Environment: ANDROID_NDK_HOME/ANDROID_HOME (or standard SDK locations),
#              ANDROID_BUILD_TOOLS, ANDROID_PLATFORM, LUA (host interpreter).
set -euo pipefail
OUT=${1:?output directory}
shift || true
ABIS=("$@")
[ "${#ABIS[@]}" -gt 0 ] || ABIS=(arm64-v8a x86_64)
HERE=$(cd "$(dirname "$0")" && pwd)
HOST_SRC="$HERE/host.c"
REPO=$(cd "$HERE/../../.." && pwd)
LUA=${LUA:-$(command -v lua5.4 || command -v lua)}

find_ndk() {
  local base
  for base in "${ANDROID_NDK_HOME:-}" "${ANDROID_NDK_ROOT:-}" \
              "${ANDROID_HOME:-}/ndk" "${ANDROID_SDK_ROOT:-}/ndk" \
              /usr/local/lib/android/sdk/ndk ~/opt/android-sdk/ndk; do
    [ -n "$base" ] || continue
    [ -d "$base" ] || continue
    if [ -f "$base/source.properties" ]; then echo "$base"; return 0; fi
    local newest
    newest=$(ls -d "$base"/* 2>/dev/null | sort -V | tail -1 || true)
    if [ -n "$newest" ] && [ -d "$newest/toolchains" ]; then echo "$newest"; return 0; fi
  done
  return 1
}
find_sdk() {
  local base
  for base in "${ANDROID_HOME:-}" "${ANDROID_SDK_ROOT:-}" \
              /usr/local/lib/android/sdk ~/opt/android-sdk; do
    [ -n "$base" ] && [ -d "$base/platforms" ] && { echo "$base"; return 0; }
  done
  return 1
}
NDK=$(find_ndk) || { echo "Android NDK not found" >&2; exit 1; }
SDK=$(find_sdk) || { echo "Android SDK not found" >&2; exit 1; }
BUILD_TOOLS=${ANDROID_BUILD_TOOLS:-$(ls -d "$SDK"/build-tools/* 2>/dev/null | sort -V | tail -1)}
PLATFORM=${ANDROID_PLATFORM:-$(ls -d "$SDK"/platforms/android-* 2>/dev/null | sort -V | tail -1)}
TC="$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin"
[ -d "$TC" ] || TC="$NDK/toolchains/llvm/prebuilt/darwin-x86_64/bin"
[ -d "$TC" ] || { echo "NDK toolchain not found under $NDK" >&2; exit 1; }
[ -f "$PLATFORM/android.jar" ] || { echo "android.jar not found under $PLATFORM" >&2; exit 1; }
[ -x "$BUILD_TOOLS/aapt2" ] || { echo "aapt2 not found under $BUILD_TOOLS" >&2; exit 1; }

mkdir -p "$OUT/build" "$OUT/lib"
WORK=$(cd "$OUT/build" && pwd)
cp "$HERE/main.lua" "$HERE/helper.lua" "$WORK/"
"$LUA" "$HERE/gen_aot.lua" "$WORK" "$WORK"
GLUE="$NDK/sources/android/native_app_glue"

for ABI in "${ABIS[@]}"; do
  case "$ABI" in
    arm64-v8a) TRIPLE=aarch64-linux-android21 ;;
    x86_64) TRIPLE=x86_64-linux-android21 ;;
    armeabi-v7a) TRIPLE=armv7a-linux-androideabi21 ;;
    *) echo "unsupported ABI: $ABI" >&2; exit 1 ;;
  esac
  CC="$TC/${TRIPLE}-clang"
  [ -x "$CC" ] || { echo "compiler not found: $CC" >&2; exit 1; }
  OBJ="$WORK/obj-$ABI"; mkdir -p "$OBJ"
  INCS=(-I "$REPO/compiler/src/luanc/backend/c/runtime"
        -I "$REPO/compiler/interop/include"
        -I "$GLUE")
  FLAGS=(-O2 -fPIC -DANDROID -DLNC_INTEROP=1)
  SRCS=("$REPO/compiler/src/luanc/backend/c/runtime/luanc_rt.c"
        "$REPO/compiler/src/luanc/backend/c/runtime/luanc_lib.c"
        "$REPO/compiler/src/luanc/backend/c/runtime/luanc_co.c"
        "$REPO/compiler/src/luanc/backend/c/runtime/luanc_pattern.c"
        "$REPO/compiler/interop/src/lnc_api.c"
        "$REPO/compiler/interop/src/lnc_aux.c"
        "$HOST_SRC"
        "$GLUE/android_native_app_glue.c")
  for f in "$WORK"/unit*.c; do SRCS+=("$f"); done
  OBJS=()
  for src in "${SRCS[@]}"; do
    obj="$OBJ/$(basename "$src" .c).o"
    "$CC" "${FLAGS[@]}" "${INCS[@]}" -c "$src" -o "$obj"
    OBJS+=("$obj")
  done
  mkdir -p "$OUT/lib/$ABI"
  "$CC" -shared -o "$OUT/lib/$ABI/libluanc_android.so" "${OBJS[@]}" -landroid -llog -lm
  echo "built libluanc_android.so for $ABI"
done

# APK: manifest only (NativeActivity, hasCode=false), native libs, sign.
APK_UNSIGNED="$OUT/termlib-love-android-unsigned.apk"
APK_ALIGNED="$OUT/termlib-love-android-aligned.apk"
APK="$OUT/termlib-love-android.apk"
"$BUILD_TOOLS/aapt2" link -o "$APK_UNSIGNED" -I "$PLATFORM/android.jar" \
  --manifest "$HERE/AndroidManifest.xml" --min-sdk-version 21 --target-sdk-version 34
( cd "$OUT" && zip -q -r "$APK_UNSIGNED" lib )
"$BUILD_TOOLS/zipalign" -f 4 "$APK_UNSIGNED" "$APK_ALIGNED"
KEYSTORE="$OUT/debug.keystore"
if [ ! -f "$KEYSTORE" ]; then
  keytool -genkeypair -keystore "$KEYSTORE" -alias androiddebugkey \
    -storepass android -keypass android -dname "CN=Android Debug,O=Android,C=US" \
    -keyalg RSA -keysize 2048 -validity 10000 >/dev/null 2>&1
fi
"$BUILD_TOOLS/apksigner" sign --ks "$KEYSTORE" --ks-pass pass:android \
  --key-pass pass:android --out "$APK" "$APK_ALIGNED"
"$BUILD_TOOLS/apksigner" verify "$APK"
echo "APK: $APK"
