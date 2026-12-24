#!/usr/bin/env bash
# Native audit of the LOVE Native executable.
#
# What is proven here: the game logic is AOT-compiled native code and no Lua
# interpreter/VM is present in the executable or the engine library.  It does
# not claim that every third-party library is statically linked (SDL2 and
# OpenAL are shared on Linux by design), and it does not replace the
# graphical test.
#
# usage: audit_love_native.sh <love-native executable> <game source dir>
set -euo pipefail

BIN=${1:?executable}
GAME=${2:?game source directory}
fail=0
TMP=$(mktemp -d -p "${TMPDIR:-/tmp}" love-audit.XXXXXX)
trap 'rm -rf "$TMP"' EXIT

ok()   { echo "[ok]   $1"; }
bad()  { echo "[FAIL] $1"; fail=1; }

# strings() of the executable, captured once: grepping a live pipeline with
# `grep -q` closes the pipe early and, under pipefail, strings' SIGPIPE would
# look like a failure.
strings "$1" > "$TMP/strings.txt" 2>/dev/null || true

[ -x "$BIN" ] && ok "the executable exists" || { bad "the executable exists"; exit 1; }

# 1. No Lua library is linked.  (Pipelines are captured first: under
# pipefail, `grep -q` closing the pipe early would make the producer's
# SIGPIPE look like a failure.)
ldd "$BIN" > "$TMP/ldd.txt" 2>/dev/null || true
if grep -iq lua "$TMP/ldd.txt"; then bad "no Lua library in ldd"; else ok "no Lua library in ldd"; fi

# 2. The engine is this build's own library, and the C API comes from it.
# One awk pass: grep|head closes the pipe early and pipefail would make an
# empty match (or a SIGPIPE) abort the audit instead of reporting it.
ENGINE=$(awk '/=>/ && tolower($0) ~ /love/ && !found { print $3; found = 1 }' "$TMP/ldd.txt" || true)
if [ -n "$ENGINE" ] && [ -f "$ENGINE" ]; then ok "the build's own engine library is linked ($(basename "$ENGINE"))"; else bad "the build's own engine library is linked"; fi
if [ -n "$ENGINE" ]; then nm -D "$ENGINE" > "$TMP/engine-nm.txt" 2>/dev/null || true; fi
if grep -q ' T lua_pushinteger' "$TMP/engine-nm.txt" 2>/dev/null; then
  ok "the C API is provided by this build"
else
  bad "the C API is provided by this build"
fi

# 3. No PUC Lua VM / LuaJIT symbols, defined or undefined, in either file.
for f in "$BIN" ${ENGINE:+"$ENGINE"}; do
  if ! nm -A "$f" > "$TMP/nm.txt" 2>/dev/null; then
    bad "nm succeeds on $f"
    continue
  fi
  # Every PUC-Lua VM/parser internal prefix (luaV_, luaD_, luaH_, ...) and
  # LuaJIT.  The SDK's own lua_*/luaL_* functions are the C API, not a VM.
  if grep -Eq ' (lua[VDUFHCGOSTXMYEPK]_|luaJIT_|lj_|luaopen_(base|coroutine|table|string|math|io|os|utf8|debug|package))' "$TMP/nm.txt"; then
    bad "no PUC Lua VM or LuaJIT symbols in $f"
  else
    ok "no PUC Lua VM or LuaJIT symbols in $(basename "$f")"
  fi
done

# 4. No Lua bytecode signature (searched in the raw bytes: ESC is not
#    printable, so `strings` could never show it).
if LC_ALL=C grep -a -q $'\x1bLua' "$BIN" || { [ -n "$ENGINE" ] && LC_ALL=C grep -a -q $'\x1bLua' "$ENGINE"; }; then
  bad "no Lua bytecode signature"
else
  ok "no Lua bytecode signature"
fi

# 5. The game source text itself is not embedded (the marker is a comment
#    from the actual game file, so the check follows the game).
MARKER=$(grep -m1 '^-- .\{20,\}' "$GAME/main.lua" | sed 's/^-- //' || true)
if [ -z "$MARKER" ]; then
  bad "a source marker can be extracted from $GAME/main.lua"
elif grep -F -q "$MARKER" "$TMP/strings.txt"; then
  bad "no game source text"
else
  ok "no game source text (marker: ${MARKER:0:40}...)"
fi

# 6. AOT-compiled functions are real code in the executable.
objdump -d "$BIN" > "$TMP/dis.txt" 2>/dev/null || true
AOT=$(grep -c '<lnc_fn' "$TMP/dis.txt" || true)
if [ "${AOT:-0}" -gt 0 ]; then
  ok "AOT-compiled functions are present as code ($AOT references)"
else
  bad "AOT-compiled functions are present as code"
fi

# 7. The build identity of the AOT registry is embedded (manifest name, engine,
#    runtime signature): an audit can tell exactly what this binary contains.
if grep -q "love-native .* love=.* runtime=" "$TMP/strings.txt"; then
  ok "the AOT build identity is embedded ($(grep -m1 -o 'love-native [^ ]* love=[0-9.]*' "$TMP/strings.txt"))"
else
  bad "the AOT build identity is embedded"
fi

echo "--- dynamic dependencies"
ldd "$BIN" || true

if [ "$fail" -ne 0 ]; then
  echo "love-native audit: FAILED" >&2
  exit 1
fi
echo "love-native audit: passed"
