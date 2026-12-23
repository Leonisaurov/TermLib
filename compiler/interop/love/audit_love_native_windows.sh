#!/usr/bin/env bash
# Audit a LOVE Native Windows distribution: the artifact contains the
# authentic engine compiled against LuaNC and the AOT-compiled game, and no
# Lua interpreter, LuaJIT or bytecode.
#
# usage:
#   audit_love_native_windows.sh <dist-dir> <game-dir>
set -euo pipefail

DIST=${1:?distribution directory}
GAME=${2:?game directory (for the source-text marker)}

EXE="$DIST/love.exe"
# MinGW names the engine DLL after its target: libliblove.dll.
ENGINE=$(find "$DIST" -maxdepth 1 -name '*liblove*.dll' | head -1)
[ -f "$EXE" ] || { echo "audit: no love.exe in $DIST" >&2; exit 1; }
[ -f "$ENGINE" ] || { echo "audit: no liblove DLL in $DIST" >&2; exit 1; }

fails=0
fail() { echo "FAIL $*" >&2; fails=$((fails + 1)); }

# 1. A real PE executable.
EXE_TYPE=$(file "$EXE")
case "$EXE_TYPE" in
  *"PE32+"*) echo "ok   love.exe is a PE32+ executable" ;;
  *) fail "love.exe is not a PE32+ executable: $EXE_TYPE" ;;
esac

# 2. No Lua interpreter or LuaJIT is linked (the SDK provides the C API).
for f in "$EXE" "$ENGINE" "$DIST"/*.dll; do
  bad=$(objdump -p "$f" | sed -n 's/^[[:space:]]*DLL Name: //p' | grep -iE '^(lua|luajit)' || true)
  if [ -n "$bad" ]; then fail "$(basename "$f") imports a Lua interpreter: $bad"; fi
done
echo "ok   no Lua interpreter DLL is imported"

# ... and none is shipped next to it (an unused interpreter is still one).
for f in "$DIST"/*.dll; do
  case "$(basename "$f")" in
    lua*|*luajit*) fail "the package ships a Lua interpreter: $(basename "$f")" ;;
  esac
done
echo "ok   no Lua interpreter DLL is shipped"

# 3. No PUC Lua VM or LuaJIT symbols in the engine.
if nm "$ENGINE" 2>/dev/null | grep -E ' (luaV_|luaD_|luaU_|luaJIT_|lj_)'; then
  fail "the engine contains Lua VM/LuaJIT symbols"
else
  echo "ok   no Lua VM or LuaJIT symbols in the engine"
fi

# 4. No bytecode anywhere in the shipped binaries.
for f in "$EXE" "$ENGINE" "$DIST"/*.dll; do
  if grep -a -q $'\x1bLua' "$f"; then fail "$(basename "$f") contains a Lua bytecode signature"; fi
done
echo "ok   no Lua bytecode signature"

# 5. No game source text: the compiled code must not embed the sources.
marker=$(grep -m1 -oE '[A-Za-z][A-Za-z0-9 ,._-]{20,}' "$GAME/main.lua" | head -1)
if [ -n "$marker" ] && (grep -a -q -F "$marker" "$EXE" || grep -a -q -F "$marker" "$ENGINE"); then
  fail "the binaries contain game source text (marker: $marker)"
else
  echo "ok   no game source text (marker: ${marker:0:40}...)"
fi

# 6. The AOT functions are machine code in the engine, not a data blob.
# grep -c reads all input: grep -q in a pipe would close it early and
# pipefail would turn the SIGPIPE into a false failure.
n=$(objdump -t "$ENGINE" 2>/dev/null | grep -c 'lnc_unit_' || true)
named=$(objdump -t "$ENGINE" 2>/dev/null | grep -c 'lnc_aot_open' || true)
if [ "$n" -gt 0 ] && [ "$named" -gt 0 ]; then
  echo "ok   $n AOT unit symbols and the registry entry are in the engine"
else
  fail "the AOT registry is not in the engine ($n unit symbols)"
fi

# 7. The shipped game data holds assets only.
if [ -n "$(find "$DIST/game" -name '*.lua' -print -quit)" ]; then
  fail "the game directory ships Lua source"
else
  echo "ok   the game directory ships no Lua source"
fi

# 8. The manifest covers every file with its hash.
MAN="$DIST/love-native.json"
if [ ! -f "$MAN" ]; then
  fail "no love-native.json manifest"
else
  bad=0
  while IFS= read -r rel; do
    [ "$rel" = "love-native.json" ] && continue
    want=$(grep -o "\"path\": \"$rel\", \"bytes\": [0-9]*, \"sha256\": \"[0-9a-f]*\"" "$MAN" | sed 's/.*sha256": "//; s/"$//')
    got=$(sha256sum "$DIST/$rel" | cut -d' ' -f1)
    if [ "$want" != "$got" ]; then
      echo "FAIL manifest entry for $rel is missing or wrong (want '$want' got '$got')" >&2
      bad=1
    fi
  done < <(cd "$DIST" && find . -type f -printf '%P\n' | sort)
  if [ $bad -eq 0 ]; then
    echo "ok   the manifest matches every shipped file"
  else
    fails=$((fails + 1))
  fi
fi

if [ "$fails" -ne 0 ]; then
  echo "audit: $fails failed" >&2
  exit 1
fi
echo "audit: LOVE Native Windows distribution passed"
