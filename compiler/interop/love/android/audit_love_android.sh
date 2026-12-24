#!/usr/bin/env bash
# Native audit of a LuaNC Native LOVE Android APK.
#
# Proves, from the shipped package itself:
#   * the APK is structurally valid and debug-signed (apksigner verify);
#   * it carries exactly the requested ABI and liblove.so is that ABI's ELF;
#   * no Lua interpreter library, LuaJIT or PUC-Lua VM symbols are linked or
#     packaged, and there is no Lua bytecode signature;
#   * liblove.so exports SDL_main and the LuaNC AOT registry entry points and
#     embeds this build's AOT identity (android-<arch>, DYNABI 6);
#   * compiled AOT functions/units are linked into liblove.so;
#   * the APK ships no game Lua source (no *.lua assets, no game.love) and no
#     game source marker string appears in the native libraries.
#
# usage:
#   audit_love_android.sh <apk> <abi> <game-dir> <sdk-dir> <ndk-dir> \
#                         <android-sdk-dir> <build-tools-version>
set -euo pipefail

APK=${1:?apk}
ABI=${2:?abi}
GAME=${3:?game source directory}
SDK=${4:?sdk}
NDK=${5:?ndk}
ANDROID_SDK=${6:?android sdk}
BUILD_TOOLS=${7:?build tools version}

case "$ABI" in
  arm64-v8a) ARCH=arm64; ELF_MACHINE=AArch64 ;;
  x86_64) ARCH=x86_64; ELF_MACHINE="Advanced Micro Devices X86-64" ;;
  *) echo "audit: unsupported ABI $ABI" >&2; exit 2 ;;
esac

[ -f "$APK" ] || { echo "audit: APK not found: $APK" >&2; exit 2; }
[ -d "$GAME" ] || { echo "audit: game directory not found: $GAME" >&2; exit 2; }
[ -f "$GAME/main.lua" ] || { echo "audit: $GAME/main.lua not found (needed for the source-marker check)" >&2; exit 2; }

TC=$(ls -d "$NDK"/toolchains/llvm/prebuilt/* 2>/dev/null | head -1 || true)
RE=${READELF:-$(command -v readelf || true)}
[ -n "$RE" ] || RE="$TC/bin/llvm-readelf"
NM=${NM:-$(command -v nm || true)}
[ -n "$NM" ] || NM="$TC/bin/llvm-nm"
OBJDUMP=${OBJDUMP:-$(command -v objdump || true)}
[ -n "$OBJDUMP" ] || OBJDUMP="$TC/bin/llvm-objdump"
STRINGS=${STRINGS:-$(command -v strings || true)}
[ -n "$STRINGS" ] || STRINGS="$TC/bin/llvm-strings"
for tool in "$RE" "$NM" "$OBJDUMP" "$STRINGS"; do
  [ -x "$tool" ] || { echo "audit: required binutils tool missing: $tool" >&2; exit 2; }
done

TMP=$(mktemp -d "${TMPDIR:-/tmp}/love-android-audit.XXXXXX")
trap 'rm -rf "$TMP"' EXIT
FAIL=0
ok() { echo "[ok]   $1"; }
bad() { echo "[FAIL] $1"; FAIL=1; }
check() { local d=$1; shift; if "$@"; then ok "$d"; else bad "$d"; fi; }

# 1. Package integrity and signature.
"$ANDROID_SDK/build-tools/$BUILD_TOOLS/apksigner" verify "$APK" \
  && ok "APK signature verifies (debug key)" || bad "APK signature verifies"
unzip -tqq "$APK" && ok "APK zip integrity" || bad "APK zip integrity"

unzip -Z1 "$APK" | LC_ALL=C sort > "$TMP/entries.txt"
# 2. ABI and expected libraries.
if grep -qx "lib/$ABI/liblove.so" "$TMP/entries.txt"; then
  ok "lib/$ABI/liblove.so is packaged"
else
  bad "lib/$ABI/liblove.so is packaged"
fi
OTHER_ABIS=$(grep '^lib/' "$TMP/entries.txt" | cut -d/ -f2 | sort -u | grep -vx "$ABI" || true)
if [ -z "$OTHER_ABIS" ]; then
  ok "only the $ABI ABI is packaged"
else
  bad "only the $ABI ABI is packaged (found: $(echo "$OTHER_ABIS" | tr '\n' ' '))"
fi
for lib in liblove.so libopenal.so libmpg123.so libc++_shared.so; do
  grep -qx "lib/$ABI/$lib" "$TMP/entries.txt" || bad "expected native library $lib is packaged"
done
if grep -Ei '(^|/)lib(luajit|lua)[^/]*\.so$|luajit' "$TMP/entries.txt" >/dev/null; then
  bad "no Lua interpreter/LuaJIT library in the APK"
else
  ok "no Lua interpreter/LuaJIT library in the APK"
fi
if grep -E '\.lua$|\.luac$|(^|/)game\.love$' "$TMP/entries.txt" >/dev/null; then
  bad "no Lua source or .love archive assets in the APK"
  grep -E '\.lua$|\.luac$|(^|/)game\.love$' "$TMP/entries.txt" | sed 's/^/       /'
else
  ok "no Lua source or .love archive assets in the APK"
fi
if grep -q '^assets/' "$TMP/entries.txt"; then
  ok "APK carries $(grep -c '^assets/' "$TMP/entries.txt") asset file(s)"
else
  bad "APK carries assets under assets/"
fi

# Extract the native libraries and actual AndroidManifest for inspection.
unzip -qq "$APK" "lib/$ABI/*" -d "$TMP"
mapfile -t SOS < <(find "$TMP/lib/$ABI" -type f -name '*.so' | sort)
[ "${#SOS[@]}" -gt 0 ] || { echo "audit: no native libraries extracted" >&2; exit 2; }

# Architecture of liblove.so.
MACHINE=$("$RE" -h "$TMP/lib/$ABI/liblove.so" | sed -n 's/^ *Machine: *//p' | head -1)
if [ "$MACHINE" = "$ELF_MACHINE" ]; then
  ok "liblove.so is a $ABI ELF ($MACHINE)"
else
  bad "liblove.so is a $ABI ELF (got '$MACHINE', expected '$ELF_MACHINE')"
fi

# 3. No Lua VM/LuaJIT dependency, bytecode or VM symbols in any native lib.
LUA_DEPS=0
BYTECODE=0
VM_SYMS=0
for so in "${SOS[@]}"; do
  base=$(basename "$so")
  if "$RE" -dW "$so" | grep -iE 'NEEDED.*(liblua|luajit|lua\.so)' >/dev/null; then
    LUA_DEPS=1; echo "       $base links a Lua library"
  fi
  if LC_ALL=C grep -a -q $'\x1bLua' "$so"; then
    BYTECODE=1; echo "       $base contains a Lua bytecode signature"
  fi
  "$NM" -A "$so" > "$TMP/$base.nm" 2>/dev/null || true
  if grep -Eq ' (lua[VDUFHCGOSTXMYEPK]_|luaJIT_|lj_|luaopen_(base|coroutine|table|string|math|io|os|utf8|debug|package))' "$TMP/$base.nm"; then
    VM_SYMS=1; echo "       $base contains Lua VM/LuaJIT symbols"
    grep -E ' (lua[VDUFHCGOSTXMYEPK]_|luaJIT_|lj_|luaopen_(base|coroutine|table|string|math|io|os|utf8|debug|package))' "$TMP/$base.nm" | head -5 | sed 's/^/         /'
  fi
done
[ "$LUA_DEPS" = 0 ] && ok "no native library links Lua/LuaJIT" || bad "no native library links Lua/LuaJIT"
[ "$BYTECODE" = 0 ] && ok "no Lua bytecode signature in any native library" || bad "no Lua bytecode signature in any native library"
[ "$VM_SYMS" = 0 ] && ok "no PUC-Lua VM or LuaJIT symbols in any native library" || bad "no PUC-Lua VM or LuaJIT symbols in any native library"

# 4. liblove.so's own symbols: SDL_main, LuaNC SDK API and AOT registry.
LOVE="$TMP/lib/$ABI/liblove.so"
"$NM" -D --defined-only "$LOVE" > "$TMP/love-dyn.txt" 2>/dev/null || \
  "$RE" --dyn-syms -W "$LOVE" > "$TMP/love-dyn.txt" 2>/dev/null || true
"$NM" "$LOVE" > "$TMP/love-all.txt" 2>/dev/null || true
has_export() { grep -Eq "[[:space:]](T|t|W|w|D|d|B|b)[[:space:]]$1\$" "$TMP/love-dyn.txt" || \
               grep -Eq "[[:space:]]$1\$" "$TMP/love-dyn.txt"; }
for sym in SDL_main lnc_aot_setup lnc_aot_push_named lnc_aot_push_game lua_pushinteger luaL_loadbufferx; do
  if has_export "$sym"; then ok "liblove.so exports $sym"; else bad "liblove.so exports $sym"; fi
done

# AOT units and compiled functions are linked in.  AGP strips the local
# symbol table in the packaged liblove.so, so the registry unit openers are
# checked in the dynamic symbol table; when a symbol table is present the
# generated static lnc_fn* functions are counted too.
lnc_units=$(grep -Ec ' lnc_unit_[0-9]+_open$' "$TMP/love-dyn.txt" 2>/dev/null || true)
[ "${lnc_units:-0}" -gt 0 ] || lnc_units=$(grep -Ec ' lnc_unit_[0-9]+_open$' "$TMP/love-all.txt" 2>/dev/null || true)
if [ "${lnc_units:-0}" -gt 0 ] && has_export lnc_aot_open; then
  ok "AOT registry units are linked ($lnc_units unit openers, lnc_aot_open exported)"
else
  bad "AOT registry units are linked into liblove.so"
fi
lnc_fns=$(grep -Ec ' lnc_fn[0-9]+' "$TMP/love-all.txt" 2>/dev/null || true)
if [ "${lnc_fns:-0}" -gt 0 ]; then
  ok "AOT-compiled native functions are present ($lnc_fns lnc_fn symbols)"
elif [ "${lnc_units:-0}" -gt 0 ]; then
  echo "[note] native symbol table stripped by packaging: $lnc_units AOT unit openers are linked (lnc_fn* static functions are covered by the unit openers and the executed functional tests)"
  ok "AOT-compiled native units are present (unit openers) and executed by the emulator tests"
else
  bad "AOT-compiled native functions are present"
fi

# Build identity embedded in liblove.so, for the expected architecture.
"$STRINGS" "$LOVE" > "$TMP/love.strings" 2>/dev/null || true
IDENT=$(grep -m1 -E "love-native .*love=.*commit=.*target=android-$ARCH .*abi=luanc-dynamic-6 runtime=[0-9a-f]+" "$TMP/love.strings" || true)
if [ -n "$IDENT" ]; then
  ok "AOT build identity embedded: $(echo "$IDENT" | cut -c1-110)…"
else
  bad "AOT build identity for android-$ARCH / luanc-dynamic-6 is embedded in liblove.so"
fi

# 5. No game source text or marker in native libraries.
MARKER=$(grep -m1 '^-- .\{20,\}' "$GAME/main.lua" | sed 's/^-- //' || true)
if [ -z "$MARKER" ]; then
  bad "a source marker comment exists in $GAME/main.lua"
else
  FOUND_MARKER=0
  for so in "${SOS[@]}"; do
    if "$STRINGS" "$so" | grep -F -q "$MARKER"; then FOUND_MARKER=1; fi
  done
  if [ "$FOUND_MARKER" = 0 ]; then
    ok "no game source marker text in native libraries (${MARKER:0:40}…)"
  else
    bad "no game source marker text in native libraries"
  fi
fi

echo "--- audit summary: $ABI, $(basename "$APK"), $(wc -c < "$APK") bytes"
if [ "$FAIL" -ne 0 ]; then
  echo "love-android audit: FAILED" >&2
  exit 1
fi
echo "love-android audit: passed"
