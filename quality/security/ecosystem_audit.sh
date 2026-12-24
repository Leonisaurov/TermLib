#!/bin/sh
# Static defensive review evidence for the ecosystem/Interop boundaries.
# This is source/CI inspection, not an exploit test. It records concrete
# trust-boundary facts and hardening opportunities; it does not claim that
# native extensions or arbitrary Lua programs are sandboxed.
set -u
INTEGRATION=${1:?integration tree path required}
repo=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
fails=0
pass=0
info=0
check() {
  id=$1; shift
  if "$@"; then
    echo "PASS $id"
    pass=$((pass + 1))
  else
    echo "FAIL $id"
    fails=$((fails + 1))
  fi
}
note() { echo "INFO $1"; info=$((info + 1)); }

echo "# Ecosystem / Interop static security evidence"
echo "integration tree: $INTEGRATION"
echo "integration ref: $(cat "$INTEGRATION/.quality-ref" 2>/dev/null || echo unknown)"
echo "quality lab ref: $(git -C "$repo" rev-parse HEAD 2>/dev/null || echo unknown)"

# --- Interop boundary markers ------------------------------------------------
check interop.sdk-source-present test -d "$INTEGRATION/compiler/interop"
check interop.runtime-abi-check-present grep -q 'incompatible native module ABI' \
  "$INTEGRATION/compiler/src/luanc/backend/c/runtime/luanc_rt.c" 2>/dev/null
check interop.runtime-signature-check-present grep -q 'different LuaNC runtime' \
  "$INTEGRATION/compiler/src/luanc/backend/c/runtime/luanc_rt.c" 2>/dev/null
check interop.dynamic-cache-private-check-present grep -q 'not private (owned by the user' \
  "$INTEGRATION/compiler/src/luanc/backend/c/runtime/luanc_rt.c" 2>/dev/null
check interop.sdk-api-locks-present sh -c "grep -q 'pthread_mutex\\|pthread_rwlock' '$INTEGRATION/compiler/interop/src/lnc_api.c' 2>/dev/null"
note "interop.native-trust: ABI/runtime signature checks prevent accidental mixing, not malicious native modules; a loaded .so runs with process privileges (not a sandbox)."

# --- Ecosystem static facts --------------------------------------------------
echo "# Ecosystem process/trust observations"
note "luamake.subprocess: build/package commands use the project's configured compilers and scripts; treat project files as trusted input."
note "studio.project: opening/building a project can spawn configured tools and compilers; treat project files as trusted input."
note "termlib.terminal: terminal rendering/input is an application surface, not an OS sandbox; applications choose what files/processes to expose."
note "love.assets: LÖVE Native loads game assets through the authentic engine; asset parsing is native-engine attack surface (experimental/opt-in)."
echo "INFO distribution: archive creation is content-selected and reproducible; extraction of untrusted archives remains the caller's filesystem boundary."

# --- CI supply chain / permissions ------------------------------------------
echo "# CI workflow permission/Pinning observations"
for wf in "$repo"/.github/workflows/*.yml "$INTEGRATION"/.github/workflows/*.yml; do
  [ -f "$wf" ] || continue
  base=${wf#"$repo"/}
  if grep -q '^permissions:' "$wf"; then
    echo "PASS ci.permissions-top-level $base"
  else
    echo "INFO ci.permissions-top-level $base (not set; repository default applies)"
    info=$((info + 1))
  fi
  if grep -q 'contents: write' "$wf"; then
    echo "INFO ci.write-permission $base (review necessity)"
    info=$((info + 1))
  fi
done
# Count third-party actions pinned to mutable tags rather than commit SHAs.
tagged=$(grep -rhoE 'uses: [^ ]+@[^ ]+' "$repo"/.github/workflows/*.yml "$INTEGRATION"/.github/workflows/*.yml 2>/dev/null \
  | awk '{print $2}' | grep -vE '@[0-9a-f]{40}$' | sort -u | wc -l | tr -d ' ')
note "ci.actions-not-sha-pinned: $tagged distinct action@tag references (supply-chain hardening: pin to commit SHAs where practical)."
note "ci.no-release-publish: no workflow in the audited trees pushes images/releases or merges to main; production publication requires owner action."

# --- Dependency provenance ---------------------------------------------------
echo "# Third-party dependency provenance notes"
for f in "$INTEGRATION/compiler/interop/README.md" "$INTEGRATION/docs/love-native.md" "$repo/quality/oracle/OFFICIAL.lock"; do
  [ -f "$f" ] && echo "INFO provenance.file ${f#"$repo"/}"
done
note "deps.vendored-tests: compiler/tests/vendor carries provenance; large test suite (official Lua 5.4.9) is hash-pinned and fetched, not vendored."
note "deps.system-native: libSDL2/OpenAL/freetype/Homebrew dylibs come from CI image/package manager; packaging copies and audits runtime deps."

echo
echo "summary: pass=$pass fail=$fails info=$info"
[ "$fails" -eq 0 ]
