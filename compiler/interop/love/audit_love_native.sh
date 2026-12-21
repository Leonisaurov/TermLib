#!/usr/bin/env bash
# Native audit of the LOVE Native executable.
#
# Distinguishes what is proven here: the game logic is AOT-compiled native
# code and no Lua interpreter/VM is present in the executable.  It does not
# claim that every third-party library is statically linked (SDL3 and OpenAL
# are shared on Linux by design).
#
# usage: audit_love_native.sh <love-native executable> <game source dir>
set -euo pipefail

BIN=${1:?executable}
GAME=${2:?game source directory}
fail=0

check() { # name, command
  if eval "$2" >/dev/null 2>&1; then
    echo "[ok]   $1"
  else
    echo "[FAIL] $1"
    fail=1
  fi
}

check "the executable exists" "test -x '$BIN'"
check "no Lua library in ldd" "! ldd '$BIN' | grep -iq lua"
check "no PUC Lua VM or LuaJIT symbols (defined or undefined)" \
  "! nm -A '$BIN' 2>/dev/null | grep -Eq ' (lua[VDUFHCGOSTXMY]_|luaJIT_|lj_)'"
check "no Lua bytecode signature" \
  "! strings '$BIN' | grep -q '$(printf '\033')Lua'"
# A comment from the game source: the source text itself must not be embedded.
check "no game source text" \
  "! strings '$BIN' | grep -q 'LOVE Native L1 fixture'"
check "AOT-compiled functions are present as code" \
  "objdump -d '$BIN' 2>/dev/null | grep -q '<lnc_fn'"
# The engine is a shared library (liblove), so the SDK symbols may live
# there rather than in the executable; what matters is that this build
# provides them and no system Lua does.
ENGINE=$(ldd "$BIN" 2>/dev/null | awk '/=>/ {print $3}' | grep -i love | head -1)
check "the build's own engine library is linked" "test -n '$ENGINE'"
check "the C API comes from the build, not a Lua library" \
  "test -n '$ENGINE' && nm -D '$ENGINE' 2>/dev/null | grep -q ' lua_pushinteger'"

echo "--- dynamic dependencies"
ldd "$BIN" || true

if [ "$fail" -ne 0 ]; then
  echo "love-native audit: FAILED" >&2
  exit 1
fi
echo "love-native audit: passed"
