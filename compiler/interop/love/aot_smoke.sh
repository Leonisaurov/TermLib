#!/usr/bin/env bash
# LOVE Native AOT registry smoke test: generates the registry from a pinned
# LÖVE tree, links it with the SDK and checks every snippet resolves, under
# ASan/UBSan with LUANC_GCSTRESS=1.  It does not build the engine.
#
# usage (from the repository root):
#   compiler/interop/love/aot_smoke.sh <love-src> <workdir> [manifest]
# The manifest defaults to the L1 fixture.
set -euo pipefail

LOVE_SRC=${1:?love source directory}
WORK=${2:?work directory}
MANIFEST=${3:-compiler/interop/examples/love_native/love.project.lua}
LUA=${LUA:-$(command -v lua5.4 || command -v lua)}
RT=compiler/src/luanc/backend/c/runtime
mkdir -p "$WORK"

"$LUA" compiler/interop/tools/love_aot.lua \
  --love "$LOVE_SRC" --manifest "$MANIFEST" \
  --out "$WORK/aot_smoke_registry.c"

cc -O1 -g -fsanitize=address,undefined -DLNC_INTEROP=1 \
  -I compiler/interop/include -I "$RT" \
  -o "$WORK/aot_smoke" \
  compiler/interop/love/aot_smoke.c "$WORK/aot_smoke_registry.c" \
  "$RT/luanc_rt.c" "$RT/luanc_lib.c" "$RT/luanc_co.c" "$RT/luanc_pattern.c" \
  compiler/interop/src/lnc_api.c compiler/interop/src/lnc_aux.c -lm -ldl

ASAN_OPTIONS=detect_leaks=1 UBSAN_OPTIONS=halt_on_error=1 LUANC_GCSTRESS=1 \
  "$WORK/aot_smoke"
