#!/bin/sh
set -eu

repo=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
LUA=${LUA:-lua}
CC=${CC:-cc}
AR=${AR:-ar}
work=${TMPDIR:-/tmp}/luanc-native-module-$$
trap 'rm -rf "$work"' EXIT HUP INT TERM
mkdir -p "$work"

"$CC" -std=c11 -Wall -Wextra -Werror -I"$repo/compiler/src/luanc/backend/c/runtime" \
  -c "$repo/compiler/tests/native/zchecksum.c" -o "$work/zchecksum.o"
"$AR" rcs "$work/liblnc_zchecksum.a" "$work/zchecksum.o"
"$CC" -std=c11 -Wall -Wextra -Werror -I"$repo/compiler/src/luanc/backend/c/runtime" \
  -c "$repo/compiler/tests/native/zchecksum_badabi.c" -o "$work/zchecksum_badabi.o"
"$AR" rcs "$work/liblnc_zchecksum_badabi.a" "$work/zchecksum_badabi.o"
"$CC" -std=c11 -Wall -Wextra -Werror -I"$repo/compiler/src/luanc/backend/c/runtime" \
  -c "$repo/compiler/tests/native/zchecksum_staleabi.c" -o "$work/zchecksum_staleabi.o"
"$AR" rcs "$work/liblnc_zchecksum_staleabi.a" "$work/zchecksum_staleabi.o"

"$CC" -std=gnu11 -O0 -I"$repo/compiler/src/luanc/backend/c/runtime" \
  "$repo/compiler/tests/native/zchecksum_state_harness.c" \
  "$repo/compiler/src/luanc/backend/c/runtime/luanc_rt.c" \
  "$repo/compiler/src/luanc/backend/c/runtime/luanc_lib.c" \
  "$repo/compiler/src/luanc/backend/c/runtime/luanc_co.c" \
  "$repo/compiler/src/luanc/backend/c/runtime/luanc_pattern.c" \
  "$work/liblnc_zchecksum.a" -lm -lz -ldl -o "$work/zchecksum-states"
"$work/zchecksum-states"
LUANC_GCSTRESS=1 "$work/zchecksum-states"

LUANC_NATIVE_LDFLAGS=-lz "$LUA" "$repo/compiler/tools/luanc.lua" compile \
  "$repo/compiler/tests/native/zchecksum_app.lua" --aot=strict --no-cache \
  --native-module="zchecksum=$work/liblnc_zchecksum.a" -o "$work/zchecksum-app"
nm "$work/zchecksum-app" | grep -F 'lnc_native_module_zchecksum_v1'
if nm "$work/zchecksum-app" | grep -Eq 'lnc_ir_eval_subset|lnc_ir_new_closure'; then
  echo "strict AOT executable unexpectedly contains interpreter entry points" >&2
  exit 1
fi
"$work/zchecksum-app"
LUANC_GCSTRESS=1 "$work/zchecksum-app"

printf 'print("NATIVE_C_MODULE_DEFAULT=unchanged")\n' >"$work/default.lua"
"$LUA" "$repo/compiler/tools/luanc.lua" compile "$work/default.lua" \
  --aot=strict --no-cache -o "$work/default"
if nm "$work/default" | grep -Fq 'lnc_native_module_zchecksum_v1'; then
  echo "default strict executable unexpectedly links a native module" >&2
  exit 1
fi
"$work/default"

for bad in badabi staleabi; do
  LUANC_NATIVE_LDFLAGS=-lz "$LUA" "$repo/compiler/tools/luanc.lua" compile \
    "$repo/compiler/tests/native/zchecksum_app.lua" --aot=strict --no-cache \
    --native-module="zchecksum=$work/liblnc_zchecksum_$bad.a" -o "$work/zchecksum-$bad"
  if "$work/zchecksum-$bad" >"$work/$bad.out" 2>&1; then
    echo "native module with mismatched ABI unexpectedly ran ($bad)" >&2
    exit 1
  fi
  grep -F "native module 'zchecksum' has an incompatible descriptor" "$work/$bad.out"
done

if LUANC_NATIVE_LDFLAGS=-lz "$LUA" "$repo/compiler/tools/luanc.lua" compile \
    "$repo/compiler/tests/native/zchecksum_app.lua" --aot=dynamic --no-cache \
    --native-module="zchecksum=$work/liblnc_zchecksum.a" -o "$work/invalid" \
    >"$work/dynamic.out" 2>&1; then
  echo "dynamic mode unexpectedly accepted --native-module" >&2
  exit 1
fi
grep -F -- "--native-module is supported only for strict AOT executables" "$work/dynamic.out"
