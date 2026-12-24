#!/usr/bin/env bash
# Build a LuaNC Native LOVE Android APK with the authentic upstream LOVE
# Android project (love-android 11.5: Gradle, SDLActivity + GameActivity,
# SDL2, OpenAL/oboe, mpg123, ogg/vorbis/theora, freetype, physfs, GLES).
#
# The engine source is the pinned LOVE 11.5 tree, patched with the LuaNC
# native patch and the Android LuaNC patch (in that order).  The bundled
# LuaJIT is not linked: the LuaNC runtime + SDK + this build's generated AOT
# registry are linked into liblove.so instead.  The APK contains assets only
# (no Lua source, no game.love archive, no Lua interpreter/VM).
#
# usage:
#   love_android_build.sh <love-src> <build-dir> <registry.c> <sdk-dir> <abi> [options]
#
# <abi> is arm64-v8a or x86_64 (one APK per invocation).  The generated AOT
# registry must already have been emitted for target android-<arch>; LuaMake
# does that per ABI.  Options:
#   --game DIR              game source directory (for asset staging/audit)
#   --assets-dir DIR        already staged asset-only game directory
#   --project-name NAME     manifest/project name (artifact filename)
#   --app-name NAME         Android application label (default: project name)
#   --application-id ID     Android application id (required)
#   --version-code N        default 1
#   --version-name V        default 1.0
#   --min-sdk N             default 21
#   --target-sdk N          default 34
#   --compile-sdk N         default 34
#   --orientation VALUE     default landscape (fullSensor, portrait, ...)
#   --icon FILE             PNG icon copied into every drawable density
#   --permission PERM       additional uses-permission (repeatable)
#   --mode debug|release    default debug (release is debug-signed here)
#   --android-sdk DIR       default $ANDROID_SDK_ROOT/$ANDROID_HOME or standard paths
#   --ndk DIR               default $ANDROID_NDK_HOME/$ANDROID_NDK_ROOT or SDK ndk/*
#   --build-tools VERSION   default newest installed under $SDK/build-tools
#   --jobs N                ndk-build parallelism (default: host CPUs)
#   --love-android-tar FILE local upstream love-android 11.5 tarball
#   --no-audit              skip the native APK audit (development only)
#   --conventional          build the unmodified upstream LuaJIT LOVE Android
#                           APK of the same game for performance comparison
#                           (requires unpatched LOVE 11.5 source; the game is
#                           staged as the embedded assets tree with main.lua)
#
# Environment: JAVA_HOME (JDK 17), GRADLE_USER_HOME, ANDROID_SDK_ROOT,
#              ANDROID_HOME, ANDROID_NDK_HOME, ANDROID_NDK_ROOT.
# Nothing is published and no production signing key is used.
set -euo pipefail

die() { echo "love-android: $*" >&2; exit 1; }
note() { echo "== $*"; }

[ $# -ge 5 ] || die "usage: love_android_build.sh <love-src> <build-dir> <registry.c> <sdk-dir> <abi> [options]"
LOVE_SRC=$1; BUILD_DIR=$2; REGISTRY=$3; SDK_DIR=$4; ABI=$5; shift 5

case "$ABI" in
  arm64-v8a) ARCH=arm64 ;;
  x86_64) ARCH=x86_64 ;;
  *) die "unsupported ABI '$ABI' (supported: arm64-v8a, x86_64)" ;;
esac

GAME_DIR=""; ASSETS_DIR_ARG=""; PROJECT_NAME=""; APP_NAME=""
APPLICATION_ID=""; VERSION_CODE=1; VERSION_NAME="1.0"
MIN_SDK=21; TARGET_SDK=34; COMPILE_SDK=34; ORIENTATION="landscape"
ICON=""; MODE="debug"; ANDROID_SDK_ARG=""; NDK_ARG=""; BUILD_TOOLS_ARG=""
JOBS=""; LOVE_ANDROID_TAR_ARG=""; DO_AUDIT=1; CONVENTIONAL=0
PERMISSIONS=()

while [ $# -gt 0 ]; do
  case "$1" in
    --game) GAME_DIR=$2; shift 2 ;;
    --assets-dir) ASSETS_DIR_ARG=$2; shift 2 ;;
    --project-name) PROJECT_NAME=$2; shift 2 ;;
    --app-name) APP_NAME=$2; shift 2 ;;
    --application-id) APPLICATION_ID=$2; shift 2 ;;
    --version-code) VERSION_CODE=$2; shift 2 ;;
    --version-name) VERSION_NAME=$2; shift 2 ;;
    --min-sdk) MIN_SDK=$2; shift 2 ;;
    --target-sdk) TARGET_SDK=$2; shift 2 ;;
    --compile-sdk) COMPILE_SDK=$2; shift 2 ;;
    --orientation) ORIENTATION=$2; shift 2 ;;
    --icon) ICON=$2; shift 2 ;;
    --permission) PERMISSIONS+=("$2"); shift 2 ;;
    --mode) MODE=$2; shift 2 ;;
    --android-sdk) ANDROID_SDK_ARG=$2; shift 2 ;;
    --ndk) NDK_ARG=$2; shift 2 ;;
    --build-tools) BUILD_TOOLS_ARG=$2; shift 2 ;;
    --jobs) JOBS=$2; shift 2 ;;
    --love-android-tar) LOVE_ANDROID_TAR_ARG=$2; shift 2 ;;
    --no-audit) DO_AUDIT=0; shift ;;
    --conventional) CONVENTIONAL=1; DO_AUDIT=0; shift ;;
    *) die "unknown option: $1" ;;
  esac
done

[ -d "$LOVE_SRC" ] || die "love source directory not found: $LOVE_SRC"
[ -f "$LOVE_SRC/src/love.cpp" ] || die "not a LOVE source tree: $LOVE_SRC"
if [ "$CONVENTIONAL" = 0 ]; then
  [ -f "$REGISTRY" ] || die "AOT registry not found: $REGISTRY"
fi
[ -d "$SDK_DIR" ] || die "LuaNC SDK directory not found: $SDK_DIR"
[ -n "$APPLICATION_ID" ] || die "--application-id is required"
if [ "$CONVENTIONAL" = 1 ]; then
  [ -n "$GAME_DIR" ] || die "--conventional requires --game (the game is staged as the embedded assets tree)"
  [ -f "$GAME_DIR/main.lua" ] || die "--conventional needs $GAME_DIR/main.lua"
fi
case "$MODE" in debug|release) ;; *) die "invalid mode '$MODE' (debug or release)" ;; esac
if [ -n "$GAME_DIR" ]; then
  [ -d "$GAME_DIR" ] || die "game directory not found: $GAME_DIR"
  GAME_DIR=$(cd "$GAME_DIR" && pwd)
fi
if [ "$CONVENTIONAL" = 0 ]; then
  [ -n "$GAME_DIR" ] || [ -n "$ASSETS_DIR_ARG" ] || die "either --game or --assets-dir is required"
fi
if [ -n "$APPLICATION_ID" ] && [[ ! "$APPLICATION_ID" =~ ^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*)+$ ]]; then
  die "invalid Android application id: $APPLICATION_ID"
fi
[ -n "$PROJECT_NAME" ] || PROJECT_NAME=$(basename "$(cd "${GAME_DIR:-$PWD}" && pwd)")
[[ "$PROJECT_NAME" =~ ^[A-Za-z0-9_.-]+$ ]] || die "invalid project name: $PROJECT_NAME"
[ -n "$APP_NAME" ] || APP_NAME=$PROJECT_NAME
[[ "$VERSION_CODE" =~ ^[0-9]+$ ]] || die "version code must be an integer"
[[ "$MIN_SDK" =~ ^[0-9]+$ ]] || die "min sdk must be an integer"
[[ "$TARGET_SDK" =~ ^[0-9]+$ ]] || die "target sdk must be an integer"
[[ "$COMPILE_SDK" =~ ^[0-9]+$ ]] || die "compile sdk must be an integer"
[ "$MIN_SDK" -ge 21 ] || die "min sdk must be >= 21 (64-bit Android support)"
[ "$TARGET_SDK" -ge "$MIN_SDK" ] || die "target sdk must be >= min sdk"
[ "$COMPILE_SDK" -ge "$TARGET_SDK" ] || die "compile sdk must be >= target sdk"
if [ -n "$ASSETS_DIR_ARG" ]; then
  [ -d "$ASSETS_DIR_ARG" ] || die "assets directory not found: $ASSETS_DIR_ARG"
  ASSETS_DIR_ARG=$(cd "$ASSETS_DIR_ARG" && pwd)
fi
if [ -n "$ICON" ]; then
  [ -f "$ICON" ] || die "icon not found: $ICON"
  ICON=$(cd "$(dirname "$ICON")" && pwd)/$(basename "$ICON")
fi

LOVE_SRC=$(cd "$LOVE_SRC" && pwd)
mkdir -p "$BUILD_DIR"
BUILD_DIR=$(cd "$BUILD_DIR" && pwd)
if [ "$CONVENTIONAL" = 1 ] && [ "$REGISTRY" = "-" ]; then
  REGISTRY=/dev/null
fi
REGISTRY=$(cd "$(dirname "$REGISTRY")" && pwd)/$(basename "$REGISTRY")
SDK_DIR=$(cd "$SDK_DIR" && pwd)
command -v patch >/dev/null 2>&1 || die "patch is required"

SHA_CMD=""
if command -v sha256sum >/dev/null 2>&1; then
  SHA_CMD="sha256sum"
elif command -v shasum >/dev/null 2>&1; then
  SHA_CMD="shasum -a 256"
else
  die "sha256sum or shasum is required"
fi
sha_file() { $SHA_CMD "$1" | awk '{print $1}'; }
file_bytes() { wc -c < "$1" | tr -d ' '; }
json_escape() {
  printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' | tr '\n\r\t' '   '
}

# ---------------------------------------------------------------- registry --
IDENTITY=""; RUNTIME_ABI=""; RUNTIME_SIGNATURE=""
if [ "$CONVENTIONAL" = 0 ]; then
  IDENTITY=$(sed -n 's@^ \* build identity: @@p' "$REGISTRY" | head -1)
  [ -n "$IDENTITY" ] || die "cannot read the build identity from $REGISTRY"
  case "$IDENTITY" in
    *"target=android-$ARCH "*|*"target=android-$ARCH") ;;
    *) die "registry target does not match android-$ARCH: $IDENTITY" ;;
  esac
  case "$IDENTITY" in
    *"abi=luanc-dynamic-6"*) ;;
    *) die "registry is not for the accepted DYNABI 6 baseline: $IDENTITY" ;;
  esac
  RUNTIME_ABI=$(printf '%s\n' "$IDENTITY" | sed -n 's/.* abi=\([^ ]*\).*/\1/p')
  RUNTIME_SIGNATURE=$(printf '%s\n' "$IDENTITY" | sed -n 's/.* runtime=\([0-9a-f]*\).*/\1/p')
  [ -n "$RUNTIME_ABI" ] && [ -n "$RUNTIME_SIGNATURE" ] \
    || die "registry identity lacks abi/runtime: $IDENTITY"
fi

# ------------------------------------------------------------- toolchains --
find_android_sdk() {
  local cand
  for cand in "$ANDROID_SDK_ARG" "${ANDROID_SDK_ROOT:-}" "${ANDROID_HOME:-}" \
              /usr/local/lib/android/sdk "$HOME/Android/Sdk" "$HOME/opt/android-sdk" \
              /data/workspace/android-sdk; do
    [ -n "$cand" ] || continue
    [ -d "$cand/platforms" ] && [ -d "$cand/build-tools" ] && { echo "$cand"; return 0; }
  done
  return 1
}
ANDROID_SDK=$(find_android_sdk) || die "Android SDK not found (set ANDROID_SDK_ROOT or --android-sdk; need platforms/ and build-tools/)"
ANDROID_SDK=$(cd "$ANDROID_SDK" && pwd)

[ -f "$ANDROID_SDK/platforms/android-$COMPILE_SDK/android.jar" ] \
  || die "Android platform $COMPILE_SDK not installed at $ANDROID_SDK/platforms/android-$COMPILE_SDK (sdkmanager \"platforms;android-$COMPILE_SDK\")"

if [ -n "$BUILD_TOOLS_ARG" ]; then
  BUILD_TOOLS=$BUILD_TOOLS_ARG
elif [ -n "${LUANC_ANDROID_BUILD_TOOLS:-}" ]; then
  BUILD_TOOLS=$LUANC_ANDROID_BUILD_TOOLS
elif [ -d "$ANDROID_SDK/build-tools/34.0.0" ]; then
  BUILD_TOOLS=34.0.0
else
  BUILD_TOOLS=$(ls -1 "$ANDROID_SDK/build-tools" 2>/dev/null | sort -V | tail -1)
fi
[ -n "$BUILD_TOOLS" ] && [ -d "$ANDROID_SDK/build-tools/$BUILD_TOOLS" ] \
  || die "Android build-tools not found under $ANDROID_SDK/build-tools"
[ -x "$ANDROID_SDK/build-tools/$BUILD_TOOLS/apksigner" ] \
  || die "apksigner not found in build-tools $BUILD_TOOLS"

find_ndk() {
  local cand
  for cand in "$NDK_ARG" "${ANDROID_NDK_HOME:-}" "${ANDROID_NDK_ROOT:-}" \
              "$ANDROID_SDK/ndk/25.2.9519653"; do
    [ -n "$cand" ] || continue
    [ -d "$cand/toolchains" ] && { echo "$cand"; return 0; }
  done
  for cand in "$ANDROID_SDK"/ndk/*; do
    [ -d "$cand/toolchains" ] && { echo "$cand"; return 0; }
  done
  return 1
}
NDK_DIR=$(find_ndk) || die "Android NDK not found (install NDK 25.2.9519653 or set ANDROID_NDK_HOME)"
NDK_DIR=$(cd "$NDK_DIR" && pwd)
NDK_VERSION=$(sed -n 's/^Pkg\.Revision[[:space:]]*=[[:space:]]*//p' "$NDK_DIR/source.properties" 2>/dev/null | tr -d '\r')
[ -n "$NDK_VERSION" ] || NDK_VERSION=$(basename "$NDK_DIR")
case "$NDK_VERSION" in
  [0-9]*) ;;
  *) die "cannot determine Android NDK version under $NDK_DIR" ;;
esac
ls "$NDK_DIR"/toolchains/llvm/prebuilt/*/bin/clang >/dev/null 2>&1 \
  || die "Android NDK toolchain not found under $NDK_DIR/toolchains/llvm/prebuilt"

if [ -z "${JAVA_HOME:-}" ] || [ ! -x "$JAVA_HOME/bin/java" ]; then
  JAVA_BIN=$(command -v java 2>/dev/null || true)
  [ -n "$JAVA_BIN" ] || die "Java not found (install JDK 17 and set JAVA_HOME)"
  JAVA_VER=$("$JAVA_BIN" -version 2>&1 | head -1 || true)
else
  JAVA_BIN="$JAVA_HOME/bin/java"
  JAVA_VER=$("$JAVA_BIN" -version 2>&1 | head -1 || true)
fi
case "$JAVA_VER" in
  *'"17.'*) ;;
  *) die "JDK 17 is required by Gradle 8.1/AGP 8.1 (found: $JAVA_VER)" ;;
esac
KEYTOOL=$(command -v keytool 2>/dev/null || true)
[ -n "$KEYTOOL" ] || KEYTOOL="${JAVA_HOME:-}/bin/keytool"
[ -x "$KEYTOOL" ] || die "keytool not found (install a JDK)"

if [ -z "$JOBS" ]; then JOBS=$(nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 4); fi

# ---------------------------------------------------------- cache / vendor --
CACHE="$BUILD_DIR/android/cache"
mkdir -p "$CACHE"
LOVE_ANDROID_COMMIT=7a32a370f9446581678dc2e7fbc4af3aac4643e6
LOVE_ANDROID_SHA=d75018e3dda128db41cfa89f9f71786d87f3a8a17c02f0fd6952d0c550a2e687
TARBALL=""
if [ -n "$LOVE_ANDROID_TAR_ARG" ]; then
  [ -f "$LOVE_ANDROID_TAR_ARG" ] || die "love-android tarball not found: $LOVE_ANDROID_TAR_ARG"
  TARBALL=$LOVE_ANDROID_TAR_ARG
elif [ -n "${LUANC_LOVE_ANDROID_TARBALL:-}" ]; then
  [ -f "$LUANC_LOVE_ANDROID_TARBALL" ] || die "LUANC_LOVE_ANDROID_TARBALL not found: $LUANC_LOVE_ANDROID_TARBALL"
  TARBALL=$LUANC_LOVE_ANDROID_TARBALL
else
  TARBALL="$CACHE/love-android-$LOVE_ANDROID_COMMIT.tar.gz"
  if [ ! -f "$TARBALL" ]; then
    note "downloading love-android 11.5 ($LOVE_ANDROID_COMMIT)"
    TMP_TAR="$TARBALL.tmp.$$"
    if command -v curl >/dev/null 2>&1; then
      curl -fsSL --retry 3 "https://codeload.github.com/love2d/love-android/tar.gz/$LOVE_ANDROID_COMMIT" -o "$TMP_TAR"
    elif command -v wget >/dev/null 2>&1; then
      wget -q -O "$TMP_TAR" "https://codeload.github.com/love2d/love-android/tar.gz/$LOVE_ANDROID_COMMIT"
    else
      die "curl or wget is required to fetch the pinned love-android tarball"
    fi
    mv "$TMP_TAR" "$TARBALL"
  fi
fi
GOT_SHA=$(sha_file "$TARBALL")
[ "$GOT_SHA" = "$LOVE_ANDROID_SHA" ] || die "love-android tarball checksum mismatch: got $GOT_SHA, expected $LOVE_ANDROID_SHA"

VENDOR="$CACHE/love-android-11.5"
if [ ! -d "$VENDOR/love/src/jni" ]; then
  note "extracting love-android 11.5"
  EXTRACT="$CACHE/extract.tmp.$$"
  rm -rf "$EXTRACT"; mkdir -p "$EXTRACT"
  tar -xzf "$TARBALL" -C "$EXTRACT"
  TOP=$(ls -1 "$EXTRACT" | head -1)
  [ -d "$EXTRACT/$TOP/love/src/jni" ] || die "unexpected love-android tarball layout"
  rm -rf "$VENDOR"
  mv "$EXTRACT/$TOP" "$VENDOR"
  rm -rf "$EXTRACT"
fi

if [ "$CONVENTIONAL" = 1 ]; then STAGE="$BUILD_DIR/android/stage-conventional";
else STAGE="$BUILD_DIR/android/stage"; fi
PATCH_PROJECT="$SDK_DIR/love/android/patches/0002-love-android-project.patch"
[ -f "$PATCH_PROJECT" ] || die "Android project patch not found: $PATCH_PROJECT (incomplete SDK install?)"
PROJECT_PATCH_SHA=$(sha_file "$PATCH_PROJECT")
if [ ! -d "$STAGE/love/src/jni" ] || [ ! -f "$STAGE/.luanc-project-patch" ] \
   || [ "$(cat "$STAGE/.luanc-project-patch" 2>/dev/null || true)" != "$PROJECT_PATCH_SHA" ]; then
  note "staging love-android project"
  rm -rf "$STAGE"
  mkdir -p "$STAGE"
  cp -a "$VENDOR/." "$STAGE/"
  patch -p1 --batch --forward --no-backup-if-mismatch -d "$STAGE" < "$PATCH_PROJECT" >/dev/null
  printf '%s\n' "$PROJECT_PATCH_SHA" > "$STAGE/.luanc-project-patch"
fi
chmod +x "$STAGE/gradlew"

# ------------------------------------------------------------- engine tree --
PATCH_LOVE="$SDK_DIR/love/patches/0001-luanc-native.patch"
PATCH_ANDROID="$SDK_DIR/love/android/patches/0001-love-android-luanc.patch"
PATCH_SDL="$SDK_DIR/love/android/patches/0003-sdl-android-luanc-jni-proxy.patch"
if [ "$CONVENTIONAL" = 0 ]; then
  [ -f "$PATCH_LOVE" ] || die "LuaNC LOVE patch not found: $PATCH_LOVE"
  [ -f "$PATCH_ANDROID" ] || die "Android LuaNC patch not found: $PATCH_ANDROID"
  [ -f "$PATCH_SDL" ] || die "Android SDL JNI-proxy patch not found: $PATCH_SDL"
  ENGINE_HASH=$( { tar -C "$LOVE_SRC" --exclude=.git -cf - . | $SHA_CMD | awk '{print $1}'; \
                   sha_file "$PATCH_LOVE"; sha_file "$PATCH_ANDROID"; sha_file "$PATCH_SDL"; } | $SHA_CMD | awk '{print $1}' )
else
  if grep -q 'LUANC_SDK_DIR' "$LOVE_SRC/CMakeLists.txt" || grep -q 'luanc/include' "$LOVE_SRC/Android.mk"; then
    die "--conventional needs an unpatched LOVE 11.5 source tree (the LuaNC patches are already applied to $LOVE_SRC)"
  fi
  ENGINE_HASH=$( { printf 'conventional\n'; tar -C "$LOVE_SRC" --exclude=.git -cf - . | $SHA_CMD | awk '{print $1}'; } | $SHA_CMD | awk '{print $1}' )
fi
ENGINE_DEST="$STAGE/love/src/jni/love"
ENGINE_MARKER="$STAGE/.luanc-engine"
if [ ! -d "$ENGINE_DEST" ] || [ ! -f "$ENGINE_MARKER" ] \
   || [ "$(cat "$ENGINE_MARKER" 2>/dev/null || true)" != "$ENGINE_HASH" ]; then
  rm -rf "$ENGINE_DEST"
  mkdir -p "$ENGINE_DEST"
  tar -C "$LOVE_SRC" --exclude=.git -cf - . | tar -C "$ENGINE_DEST" -xf -
  if [ "$CONVENTIONAL" = 0 ]; then
    note "staging LOVE 11.5 engine source with LuaNC patches"
    if ! grep -q 'LUANC_SDK_DIR' "$ENGINE_DEST/CMakeLists.txt"; then
      patch -p1 --batch --forward --no-backup-if-mismatch -d "$ENGINE_DEST" < "$PATCH_LOVE" >/dev/null
    fi
    patch -p1 --batch --forward --no-backup-if-mismatch -d "$ENGINE_DEST" < "$PATCH_ANDROID" >/dev/null
    grep -q 'luanc/include' "$ENGINE_DEST/Android.mk" \
      || die "the Android LuaNC patch did not modify Android.mk"
  else
    note "staging unmodified LOVE 11.5 engine source (conventional LuaJIT reference)"
    grep -q 'libluajit' "$ENGINE_DEST/Android.mk" \
      || die "the conventional LOVE Android.mk does not link libluajit"
  fi
  printf '%s\n' "$ENGINE_HASH" > "$ENGINE_MARKER"
fi

# ------------------------------------------- SDL2 JNIEnv proxy (LuaNC) ------
if [ "$CONVENTIONAL" = 0 ]; then
  SDL_DEST="$STAGE/love/src/jni/SDL2"
  SDL_MARKER="$STAGE/.luanc-sdl-patch"
  SDL_PATCH_SHA=$(sha_file "$PATCH_SDL")
  if [ ! -f "$SDL_MARKER" ] || [ "$(cat "$SDL_MARKER" 2>/dev/null || true)" != "$SDL_PATCH_SHA" ]; then
    [ -f "$SDL_DEST/src/core/android/SDL_android.c" ] \
      || die "staged SDL2 source not found for JNI-proxy patch: $SDL_DEST"
    cp "$VENDOR/love/src/jni/SDL2/src/core/android/SDL_android.c" \
       "$SDL_DEST/src/core/android/SDL_android.c"
    patch -p1 --batch --forward --no-backup-if-mismatch -d "$SDL_DEST" < "$PATCH_SDL" >/dev/null
    printf '%s\n' "$SDL_PATCH_SHA" > "$SDL_MARKER"
  fi
fi

# --------------------------------------------------------------- LuaNC SDK --
if [ "$CONVENTIONAL" = 0 ]; then
note "staging LuaNC runtime, SDK and AOT registry ($ABI)"
if [ -f "$SDK_DIR/runtime/luanc_rt.h" ]; then RUNTIME_DIR="$SDK_DIR/runtime";
elif [ -f "$SDK_DIR/../src/luanc/backend/c/runtime/luanc_rt.h" ]; then
  RUNTIME_DIR=$(cd "$SDK_DIR/../src/luanc/backend/c/runtime" && pwd);
else die "LuaNC runtime sources not found under $SDK_DIR"; fi
SDK_SRC_DIR="$SDK_DIR/src"
[ -f "$SDK_SRC_DIR/lnc_api.c" ] || die "LuaNC SDK sources not found under $SDK_SRC_DIR"
[ -f "$SDK_DIR/include/luanc/lnc.h" ] || die "LuaNC SDK headers not found under $SDK_DIR/include"
LUANC="$STAGE/love/src/jni/luanc"
rm -rf "$LUANC"
mkdir -p "$LUANC/include" "$LUANC/runtime" "$LUANC/src" "$LUANC/generated"
cp -a "$SDK_DIR/include/." "$LUANC/include/"
cp -a "$RUNTIME_DIR/." "$LUANC/runtime/"
cp -a "$SDK_SRC_DIR/." "$LUANC/src/"
cp "$REGISTRY" "$LUANC/generated/love_aot.c"
cat > "$LUANC/Android.mk" <<'MAKEFILE'
LOCAL_PATH := $(call my-dir)
include $(CLEAR_VARS)

# LuaNC Native runtime + SDK + AOT registry for the LOVE engine.
LOCAL_MODULE := luanc
LOCAL_SRC_FILES := \
	runtime/luanc_rt.c \
	runtime/luanc_lib.c \
	runtime/luanc_co.c \
	runtime/luanc_pattern.c \
	src/lnc_api.c \
	src/lnc_aux.c \
	generated/love_aot.c
LOCAL_C_INCLUDES := \
	$(LOCAL_PATH)/include \
	$(LOCAL_PATH)/runtime \
	$(LOCAL_PATH)/src
LOCAL_EXPORT_C_INCLUDES := $(LOCAL_PATH)/include
LOCAL_CFLAGS := -std=c11 -O2 -fPIC -DLNC_INTEROP=1 -DANDROID -Wall -Wno-unused-function -Wno-unused-variable
LOCAL_EXPORT_LDLIBS := -lm

include $(BUILD_STATIC_LIBRARY)
MAKEFILE
fi

# ------------------------------------------------------------------ assets --
EMBED_ASSETS="$STAGE/app/src/embed/assets"
rm -rf "$EMBED_ASSETS"
mkdir -p "$EMBED_ASSETS"
if [ "$CONVENTIONAL" = 1 ]; then
  note "staging the game as the embedded LÖVE assets tree (conventional reference)"
  if [ -n "$ASSETS_DIR_ARG" ]; then
    cp -a "$ASSETS_DIR_ARG/." "$EMBED_ASSETS/"
  else
    tar -C "$GAME_DIR" --exclude='love.project.lua' --exclude='xmake.lua' \
        --exclude='.git' --exclude='.luamake' --exclude='build' --exclude='*.pyc' \
        -cf - . | tar -C "$EMBED_ASSETS" -xf -
  fi
  [ -f "$EMBED_ASSETS/main.lua" ] \
    || die "conventional embed assets have no main.lua at the assets root"
  if find "$EMBED_ASSETS" -maxdepth 1 -type f -name 'game.love' | grep -q .; then
    die "unexpected game.love in the conventional embed assets tree"
  fi
else
  note "staging game assets (asset-only, no Lua source)"
  if [ -n "$ASSETS_DIR_ARG" ]; then
    cp -a "$ASSETS_DIR_ARG/." "$EMBED_ASSETS/"
  else
    tar -C "$GAME_DIR" --exclude='*.lua' --exclude=love.project.lua --exclude='.git' \
        --exclude='.luamake' --exclude='build' -cf - . | tar -C "$EMBED_ASSETS" -xf -
  fi
  if find "$EMBED_ASSETS" -name '*.lua' | grep -q .; then
    die "asset staging produced a .lua file; the APK must never contain Lua source"
  fi
fi

# ---------------------------------------------------------- application cfg --
if [ -n "$ICON" ]; then
  for d in "$STAGE"/app/src/main/res/drawable-*; do
    if [ -d "$d" ]; then cp "$ICON" "$d/love.png"; fi
  done
fi
PERM_MANIFEST="$STAGE/app/src/embed/AndroidManifest.xml"
if [ "${#PERMISSIONS[@]}" -gt 0 ]; then
  {
    printf '%s\n' '<?xml version="1.0" encoding="utf-8"?>'
    printf '%s\n' '<manifest xmlns:android="http://schemas.android.com/apk/res/android">'
    for p in "${PERMISSIONS[@]}"; do
      printf '  <uses-permission android:name="%s" />\n' "$p"
    done
    printf '%s\n' '</manifest>'
  } > "$PERM_MANIFEST"
else
  rm -f "$PERM_MANIFEST"
fi

NAME_BYTES=$(printf '%s' "$APP_NAME" | od -An -tu1 -v | tr -s ' \n' ' ' | sed 's/^ //; s/ $//; s/ /,/g')
[ -n "$NAME_BYTES" ] || die "application name must not be empty"
GRADLE_PROPS="$STAGE/gradle.properties"
{
  printf 'app.name_byte_array=%s\n' "$NAME_BYTES"
  printf 'app.application_id=%s\n' "$APPLICATION_ID"
  printf 'app.orientation=%s\n' "$ORIENTATION"
  printf 'app.version_code=%s\n' "$VERSION_CODE"
  printf 'app.version_name=%s\n' "$VERSION_NAME"
  printf 'luanc.abi=%s\n' "$ABI"
  printf 'luanc.minSdk=%s\n' "$MIN_SDK"
  printf 'luanc.targetSdk=%s\n' "$TARGET_SDK"
  printf 'luanc.compileSdk=%s\n' "$COMPILE_SDK"
  printf 'luanc.buildToolsVersion=%s\n' "$BUILD_TOOLS"
  printf 'luanc.ndkVersion=%s\n' "$NDK_VERSION"
  printf 'luanc.ndkPath=%s\n' "$NDK_DIR"
  printf 'luanc.jobs=%s\n' "$JOBS"
  printf '%s\n' 'android.enableJetifier=false'
  printf '%s\n' 'android.useAndroidX=true'
  printf '%s\n' 'android.defaults.buildfeatures.buildconfig=true'
  printf '%s\n' 'android.nonTransitiveRClass=true'
  printf '%s\n' 'android.nonFinalResIds=true'
} > "$GRADLE_PROPS"
printf 'sdk.dir=%s\n' "$ANDROID_SDK" > "$STAGE/local.properties"

# ------------------------------------------------------------------- build --
if [ "$CONVENTIONAL" = 1 ]; then OUT_DIR="$BUILD_DIR/android-conventional/$ABI";
else OUT_DIR="$BUILD_DIR/android/$ABI"; fi
mkdir -p "$OUT_DIR"
GULOG="$OUT_DIR/gradle.log"
note "building $MODE APK for $ABI ($APPLICATION_ID)"
rm -rf "$STAGE/app/build/outputs/apk"
case "$MODE" in debug) MODE_CAP=Debug ;; release) MODE_CAP=Release ;; esac
GRADLE_TASK=":app:assembleEmbedNoRecord${MODE_CAP}"
GRADLE_ENV=(
  "ANDROID_HOME=$ANDROID_SDK"
  "ANDROID_SDK_ROOT=$ANDROID_SDK"
  "ANDROID_NDK_HOME=$NDK_DIR"
)
if [ -n "${JAVA_HOME:-}" ]; then GRADLE_ENV+=("JAVA_HOME=$JAVA_HOME"); fi
if [ -n "${GRADLE_USER_HOME:-}" ]; then GRADLE_ENV+=("GRADLE_USER_HOME=$GRADLE_USER_HOME"); fi
if ! ( cd "$STAGE" && env "${GRADLE_ENV[@]}" ./gradlew --no-daemon --console=plain "$GRADLE_TASK" ) \
     > "$GULOG" 2>&1; then
  echo "--- gradle log tail ($GULOG)" >&2
  tail -120 "$GULOG" >&2 || true
  die "Gradle build failed"
fi
tail -8 "$GULOG" | sed 's/^/  gradle: /' >&2 || true
FOUND=$(find "$STAGE/app/build/outputs/apk" -type f -name '*.apk' 2>/dev/null | sort | tail -1)
[ -n "$FOUND" ] && [ -f "$FOUND" ] || die "Gradle produced no APK under $STAGE/app/build/outputs/apk"

if [ "$CONVENTIONAL" = 1 ]; then
  APK_OUT="$OUT_DIR/${PROJECT_NAME}-${ABI}-conventional-${MODE}.apk"
else
  APK_OUT="$OUT_DIR/${PROJECT_NAME}-${ABI}-${MODE}.apk"
fi
rm -f "$APK_OUT"
if [ "$MODE" = release ]; then
  KEYSTORE="$BUILD_DIR/android/luanc-debug.keystore"
  if [ ! -f "$KEYSTORE" ]; then
    "$KEYTOOL" -genkeypair -keystore "$KEYSTORE" -alias androiddebugkey \
      -storepass android -keypass android -dname "CN=Android Debug,O=Android,C=US" \
      -keyalg RSA -keysize 2048 -validity 10000 >/dev/null 2>&1
  fi
  ALIGNED="$OUT_DIR/.aligned.apk"
  "$ANDROID_SDK/build-tools/$BUILD_TOOLS/zipalign" -f 4 "$FOUND" "$ALIGNED"
  "$ANDROID_SDK/build-tools/$BUILD_TOOLS/apksigner" sign \
    --ks "$KEYSTORE" --ks-pass pass:android --key-pass pass:android \
    --out "$APK_OUT" "$ALIGNED"
  rm -f "$ALIGNED"
else
  cp "$FOUND" "$APK_OUT"
fi
"$ANDROID_SDK/build-tools/$BUILD_TOOLS/apksigner" verify "$APK_OUT" \
  || die "apksigner verify failed for $APK_OUT"
# Keep the unstripped NDK output of debug builds next to the APK for
# crash symbolization (the APK itself is stripped by AGP).
if [ "$MODE" = debug ]; then
  UNSTRIPPED=$(find "$STAGE" -type f -name 'liblove.so' -printf '%s %p\n' 2>/dev/null \
    | sort -rn | head -1 | cut -d' ' -f2- || true)
  if [ -n "$UNSTRIPPED" ] && [ -f "$UNSTRIPPED" ]; then
    cp "$UNSTRIPPED" "$OUT_DIR/liblove-unstripped.so"
  fi
fi

# ------------------------------------------------------------------ audit --
AUDIT_LOG="$OUT_DIR/audit.log"
if [ "$DO_AUDIT" = 1 ]; then
  note "native APK audit"
  AUDIT_SCRIPT="$SDK_DIR/love/android/audit_love_android.sh"
  [ -x "$AUDIT_SCRIPT" ] || [ -f "$AUDIT_SCRIPT" ] || die "audit script not found: $AUDIT_SCRIPT"
  if ! bash "$AUDIT_SCRIPT" "$APK_OUT" "$ABI" "${GAME_DIR:-$ASSETS_DIR_ARG}" \
       "$SDK_DIR" "$NDK_DIR" "$ANDROID_SDK" "$BUILD_TOOLS" > "$AUDIT_LOG" 2>&1; then
    cat "$AUDIT_LOG" >&2 || true
    die "native APK audit failed (log: $AUDIT_LOG)"
  fi
  tail -4 "$AUDIT_LOG" | sed 's/^/  audit: /' >&2 || true
fi

# ----------------------------------------------------------------- licenses --
LICDIR="$OUT_DIR/licenses"
rm -rf "$LICDIR"; mkdir -p "$LICDIR"
[ -f "$LOVE_SRC/license.txt" ] && cp "$LOVE_SRC/license.txt" "$LICDIR/LOVE.txt"
[ -f "$SDK_DIR/LICENSES.md" ] && cp "$SDK_DIR/LICENSES.md" "$LICDIR/LuaNC-LICENSES.md"
[ -f "$SDK_DIR/love/android/THIRD-PARTY-LICENSES.md" ] \
  && cp "$SDK_DIR/love/android/THIRD-PARTY-LICENSES.md" "$LICDIR/THIRD-PARTY-LICENSES.md"
if [ -d "$STAGE/love/src/jni" ]; then
  for lic in $(find "$STAGE/love/src/jni" -maxdepth 3 \( -name 'COPYING' -o -name 'LICENSE' \
      -o -name 'LICENSE.txt' -o -name 'LICENSE.TXT' \) -type f | sort); do
    parent=$(basename "$(dirname "$lic")")
    cp "$lic" "$LICDIR/$parent-$(basename "$lic")" 2>/dev/null || true
  done
fi
[ -f "$STAGE/license.txt" ] && cp "$STAGE/license.txt" "$LICDIR/love-android.txt"

# --------------------------------------------------------------- metadata --
APK_SHA=$(sha_file "$APK_OUT")
APK_BYTES=$(file_bytes "$APK_OUT")
REG_SHA=""
if [ "$CONVENTIONAL" = 0 ]; then
  REG_SHA=$(sha_file "$REGISTRY")
fi
LOVE_VERSION=$(sed -n 's/.*LOVE_VERSION_STRING[[:space:]]*"\([^"]*\)".*/\1/p' "$LOVE_SRC/src/common/version.h" | head -1)
[ -n "$LOVE_VERSION" ] || LOVE_VERSION="unknown"
LOVE_COMMIT="unknown"
if command -v git >/dev/null 2>&1 && git -C "$LOVE_SRC" rev-parse HEAD >/dev/null 2>&1; then
  LOVE_COMMIT=$(git -C "$LOVE_SRC" rev-parse HEAD 2>/dev/null || echo unknown)
fi
GRADLE_VERSION=$(sed -n 's/.*gradle-\([0-9][0-9.]*\)-.*/\1/p' "$STAGE/gradle/wrapper/gradle-wrapper.properties" | head -1)
[ -n "$GRADLE_VERSION" ] || GRADLE_VERSION="unknown"

NATIVE_TMP="$OUT_DIR/.native-libs"
rm -rf "$NATIVE_TMP"; mkdir -p "$NATIVE_TMP"
unzip -q "$APK_OUT" "lib/$ABI/*" -d "$NATIVE_TMP" 2>/dev/null || true
NATIVE_JSON=""
for lib in $(find "$NATIVE_TMP" -type f -name '*.so' | sort); do
  rel=${lib#"$NATIVE_TMP"/}
  b=$(file_bytes "$lib"); s=$(sha_file "$lib")
  [ -n "$NATIVE_JSON" ] && NATIVE_JSON="$NATIVE_JSON,"
  NATIVE_JSON="$NATIVE_JSON"$'\n'"    { \"path\": \"$(json_escape "$rel")\", \"bytes\": $b, \"sha256\": \"$s\" }"
done
rm -rf "$NATIVE_TMP"
PERM_JSON=""
for p in "${PERMISSIONS[@]}"; do
  [ -n "$PERM_JSON" ] && PERM_JSON="$PERM_JSON, "
  PERM_JSON="$PERM_JSON\"$(json_escape "$p")\""
done

META="$OUT_DIR/love-android.json"
if [ "$CONVENTIONAL" = 1 ]; then
  {
    printf '{\n'
    printf '  "format": "luanc-love-android-conventional",\n'
    printf '  "version": 1,\n'
    printf '  "project": "%s",\n' "$(json_escape "$PROJECT_NAME")"
    printf '  "application_id": "%s",\n' "$(json_escape "$APPLICATION_ID")"
    printf '  "app_name": "%s",\n' "$(json_escape "$APP_NAME")"
    printf '  "mode": "%s",\n' "$MODE"
    printf '  "abi": "%s",\n' "$ABI"
    printf '  "target": { "os": "android", "arch": "%s" },\n' "$ARCH"
    printf '  "engine_mode": "conventional-luajit",\n'
    printf '  "min_sdk": %s,\n' "$MIN_SDK"
    printf '  "target_sdk": %s,\n' "$TARGET_SDK"
    printf '  "compile_sdk": %s,\n' "$COMPILE_SDK"
    printf '  "build_tools": "%s",\n' "$BUILD_TOOLS"
    printf '  "ndk_version": "%s",\n' "$(json_escape "$NDK_VERSION")"
    printf '  "gradle_version": "%s",\n' "$(json_escape "$GRADLE_VERSION")"
    printf '  "love_version": "%s",\n' "$(json_escape "$LOVE_VERSION")"
    printf '  "love_commit": "%s",\n' "$(json_escape "$LOVE_COMMIT")"
    printf '  "love_android_commit": "%s",\n' "$LOVE_ANDROID_COMMIT"
    printf '  "signing": "debug",\n'
    printf '  "files": [\n'
    printf '    { "path": "%s", "bytes": %s, "sha256": "%s" }\n' "$(json_escape "$(basename "$APK_OUT")")" "$APK_BYTES" "$APK_SHA"
    printf '  ]\n'
    printf '}\n'
  } > "$META"
  echo "apk: $APK_OUT"
  echo "metadata: $META"
  echo "sha256: $APK_SHA"
  exit 0
fi
{
  printf '{\n'
  printf '  "format": "luanc-love-android",\n'
  printf '  "version": 1,\n'
  printf '  "project": "%s",\n' "$(json_escape "$PROJECT_NAME")"
  printf '  "application_id": "%s",\n' "$(json_escape "$APPLICATION_ID")"
  printf '  "app_name": "%s",\n' "$(json_escape "$APP_NAME")"
  printf '  "version_code": %s,\n' "$VERSION_CODE"
  printf '  "version_name": "%s",\n' "$(json_escape "$VERSION_NAME")"
  printf '  "mode": "%s",\n' "$MODE"
  printf '  "abi": "%s",\n' "$ABI"
  printf '  "target": { "os": "android", "arch": "%s" },\n' "$ARCH"
  printf '  "min_sdk": %s,\n' "$MIN_SDK"
  printf '  "target_sdk": %s,\n' "$TARGET_SDK"
  printf '  "compile_sdk": %s,\n' "$COMPILE_SDK"
  printf '  "build_tools": "%s",\n' "$BUILD_TOOLS"
  printf '  "ndk_version": "%s",\n' "$(json_escape "$NDK_VERSION")"
  printf '  "gradle_version": "%s",\n' "$(json_escape "$GRADLE_VERSION")"
  printf '  "love_version": "%s",\n' "$(json_escape "$LOVE_VERSION")"
  printf '  "love_commit": "%s",\n' "$(json_escape "$LOVE_COMMIT")"
  printf '  "love_android_commit": "%s",\n' "$LOVE_ANDROID_COMMIT"
  printf '  "orientation": "%s",\n' "$(json_escape "$ORIENTATION")"
  printf '  "permissions": [%s],\n' "$PERM_JSON"
  printf '  "aot_identity": "%s",\n' "$(json_escape "$IDENTITY")"
  printf '  "registry_sha256": "%s",\n' "$REG_SHA"
  printf '  "runtime_abi": "%s",\n' "$(json_escape "$RUNTIME_ABI")"
  printf '  "runtime_signature": "%s",\n' "$(json_escape "$RUNTIME_SIGNATURE")"
  printf '  "signing": "debug",\n'
  printf '  "audit": { "ok": %s, "log": "audit.log" },\n' "$([ "$DO_AUDIT" = 1 ] && echo true || echo false)"
  printf '  "files": [\n'
  printf '    { "path": "%s", "bytes": %s, "sha256": "%s" }\n' "$(json_escape "$(basename "$APK_OUT")")" "$APK_BYTES" "$APK_SHA"
  printf '  ],\n'
  printf '  "native_libs": [%s\n  ]\n' "$NATIVE_JSON"
  printf '}\n'
} > "$META"

echo "apk: $APK_OUT"
echo "metadata: $META"
echo "sha256: $APK_SHA"
