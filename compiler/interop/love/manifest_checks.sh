#!/usr/bin/env bash
# LOVE Native manifest diagnostics: a project manifest is accepted only when it
# is complete and reproducible, and every rejected case must say why.
#
# usage (from the repository root):
#   compiler/interop/love/manifest_checks.sh <love-src> <workdir>
set -euo pipefail

LOVE_SRC=${1:?love source directory}
WORK=${2:?work directory}
LUA=${LUA:-$(command -v lua5.4 || command -v lua)}
TOOL=compiler/interop/tools/love_aot.lua
GOOD=compiler/interop/examples/love_native/love.project.lua
mkdir -p "$WORK"
OUT="$WORK/registry.c"

fails=0
# expect_failure <label> <expected message fragment> <manifest file>
expect_failure() {
  local label=$1 want=$2 manifest=$3
  local log="$WORK/$label.log"
  if "$LUA" "$TOOL" --love "$LOVE_SRC" --manifest "$manifest" --out "$OUT" > "$log" 2>&1; then
    echo "FAIL $label: the manifest was accepted" >&2
    fails=$((fails + 1))
  elif ! grep -qF "$want" "$log"; then
    echo "FAIL $label: message does not contain '$want':" >&2
    sed 's/^/    /' "$log" >&2
    fails=$((fails + 1))
  else
    echo "ok   $label"
  fi
}

write() { # write <file> <content>
  printf '%s\n' "$2" > "$1"
}

BASE='return {
  format = "luanc-love-project", version = 1, name = "diag", entry = "main.lua",
  engine = { love = "11.5" },
  runtime = { mode = "strict" },
}'

mkdir -p "$WORK/proj"
cp compiler/interop/examples/love_native/main.lua "$WORK/proj/main.lua"

write "$WORK/proj/good.lua" "$BASE"
if "$LUA" "$TOOL" --love "$LOVE_SRC" --manifest "$WORK/proj/good.lua" --out "$OUT" 2> "$WORK/good.log"; then
  echo "ok   a minimal manifest is accepted"
else
  echo "FAIL a minimal manifest is rejected:" >&2; sed 's/^/    /' "$WORK/good.log" >&2
  fails=$((fails + 1))
fi

printf '%s\n' 'return {
  format = "luanc-love-project", version = 1, name = "diag", entry = "main.lua",
  engine = { love = "11.5" }, optimizee = 1,
}' > "$WORK/proj/typo.lua"
expect_failure typo 'unknown field "optimizee"' "$WORK/proj/typo.lua"

write "$WORK/proj/format.lua" 'return { format = "something-else", version = 1 }'
expect_failure format 'format must be "luanc-love-project"' "$WORK/proj/format.lua"

write "$WORK/proj/version.lua" "$(printf '%s' "$BASE" | sed 's/version = 1/version = 99/')"
expect_failure version 'unsupported manifest version 99' "$WORK/proj/version.lua"

write "$WORK/proj/absolute.lua" "$(printf '%s' "$BASE" | sed 's|entry = "main.lua"|entry = "main.lua", modules = { "/etc/passwd" }|')"
expect_failure absolute 'must be relative to the project root' "$WORK/proj/absolute.lua"

write "$WORK/proj/missing.lua" "$(printf '%s' "$BASE" | sed 's|entry = "main.lua"|entry = "main.lua", modules = { "nothere.lua" }|')"
expect_failure missing 'module "nothere.lua" does not exist' "$WORK/proj/missing.lua"

write "$WORK/proj/noentry.lua" "$(printf '%s' "$BASE" | sed 's|entry = "main.lua"|entry = "main.lua", modules = { "good.lua" }|')"
expect_failure noentry 'the entry point "main.lua" is not among the modules' "$WORK/proj/noentry.lua"

write "$WORK/proj/dynamic.lua" "$(printf '%s' "$BASE" | sed 's|runtime = { mode = "strict" }|runtime = { mode = "dynamic" }|')"
expect_failure dynamic 'runtime.mode must be "strict"' "$WORK/proj/dynamic.lua"

write "$WORK/proj/enginemismatch.lua" "$(printf '%s' "$BASE" | sed 's/love = "11.5"/love = "12.0"/')"
expect_failure enginemismatch 'manifest declares LÖVE 12.0' "$WORK/proj/enginemismatch.lua"

write "$WORK/proj/badsnippet.lua" "$(printf '%s' "$BASE" | sed 's|engine = { love = "11.5" }|engine = { love = "11.5", snippets = { "nosuch.lua" } }|')"
expect_failure badsnippet 'engine snippet "nosuch.lua" is not part of LÖVE 11.5' "$WORK/proj/badsnippet.lua"

# The target override changes only the identity: the same project built for
# another platform must say so in its registry.
if "$LUA" "$TOOL" --love "$LOVE_SRC" --manifest "$GOOD" --out "$OUT" \
     --target-os windows --target-arch x86_64 --print-meta > "$WORK/target.log" 2>&1 \
   && grep -q "target=windows-x86_64" "$WORK/target.log"; then
  echo "ok   the target override reaches the build identity"
else
  echo "FAIL the target override is missing from the identity:" >&2
  sed 's/^/    /' "$WORK/target.log" >&2
  fails=$((fails + 1))
fi

if [ "$fails" -ne 0 ]; then
  echo "manifest checks: $fails failed" >&2
  exit 1
fi
echo "manifest checks: all diagnostics as expected"
