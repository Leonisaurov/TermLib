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
"$CC" -std=c11 -Wall -Wextra -Werror -I"$repo/compiler/src/luanc/backend/c/runtime" \
  -c "$repo/compiler/tests/native/zchecksum_wrongname.c" -o "$work/zchecksum_wrongname.o"
"$AR" rcs "$work/liblnc_zchecksum_wrongname.a" "$work/zchecksum_wrongname.o"
printf 'int lnc_test_unrelated_symbol(void) { return 1; }\n' >"$work/unrelated.c"
"$CC" -std=c11 -Wall -Wextra -Werror -c "$work/unrelated.c" -o "$work/unrelated.o"
"$AR" rcs "$work/liblnc_missing_descriptor.a" "$work/unrelated.o"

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

for bad in badabi staleabi wrongname; do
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
    "$repo/compiler/tests/native/zchecksum_app.lua" --aot=strict --no-cache \
    --native-module="zchecksum=$work/liblnc_missing_descriptor.a" -o "$work/missing-descriptor" \
    >"$work/missing-descriptor.out" 2>&1; then
  echo "native module without its descriptor unexpectedly linked" >&2
  exit 1
fi
grep -F 'undefined reference to `lnc_native_module_zchecksum_v1' "$work/missing-descriptor.out"

if "$LUA" "$repo/compiler/tools/luanc.lua" compile \
    "$repo/compiler/tests/native/zchecksum_app.lua" --aot=strict --no-cache \
    --native-module="bad-name=$work/liblnc_zchecksum.a" -o "$work/invalid-name" \
    >"$work/invalid-name.out" 2>&1; then
  echo "invalid native module name unexpectedly accepted" >&2
  exit 1
fi
grep -F 'module name must be a C identifier followed by =LIBRARY' "$work/invalid-name.out"

if "$LUA" "$repo/compiler/tools/luanc.lua" compile \
    "$repo/compiler/tests/native/zchecksum_app.lua" --aot=strict --no-cache \
    --native-module="zchecksum=$work/liblnc_zchecksum.a" \
    --native-module="zchecksum=$work/liblnc_zchecksum.a" -o "$work/duplicate-name" \
    >"$work/duplicate-name.out" 2>&1; then
  echo "duplicate native module name unexpectedly accepted" >&2
  exit 1
fi
grep -F "duplicate native module 'zchecksum'" "$work/duplicate-name.out"

cat >"$work/conflict.lua" <<'LUA'
local driver = require("luanc.driver")
local ok, err = pcall(driver.compile_project, 'return require("zchecksum")',
  "@native-module-collision", {
    mode = "strict", emit = "exe",
    extra_modules = {{ name = "zchecksum", source = "return {}" }},
    native_modules = {{ name = "zchecksum", path = arg[1] }},
  })
assert(not ok and tostring(err):find("conflicts with a Lua module", 1, true))
print("NATIVE_C_MODULE_COLLISION=rejected")
LUA
LUA_PATH="$repo/compiler/src/?.lua;$repo/compiler/src/?/init.lua;;" \
  "$LUA" "$work/conflict.lua" "$work/liblnc_zchecksum.a"

if "$LUA" "$repo/compiler/tools/luanc.lua" compile \
    "$repo/compiler/tests/native/zchecksum_app.lua" --aot=strict --no-cache \
    --native-module="zchecksum=$work/no-such-library.a" -o "$work/missing-library" \
    >"$work/missing-library.out" 2>&1; then
  echo "missing native module library unexpectedly accepted" >&2
  exit 1
fi
grep -F "cannot read native module library '$work/no-such-library.a'" "$work/missing-library.out"

if LUANC_NATIVE_LDFLAGS=-lz "$LUA" "$repo/compiler/tools/luanc.lua" compile \
    "$repo/compiler/tests/native/zchecksum_app.lua" --aot=dynamic --no-cache \
    --native-module="zchecksum=$work/liblnc_zchecksum.a" -o "$work/invalid" \
    >"$work/dynamic.out" 2>&1; then
  echo "dynamic mode unexpectedly accepted --native-module" >&2
  exit 1
fi
grep -F -- "--native-module is supported only for strict AOT executables" "$work/dynamic.out"

cat >"$work/cache-app.lua" <<'LUA'
local z = require("zchecksum")
print(z.origin .. ":" .. z.crc32("123456789"))
LUA
cp "$work/liblnc_zchecksum.a" "$work/cachelib.a"
LUA_PATH="$repo/compiler/src/?.lua;$repo/compiler/src/?/init.lua;;" \
  LUANC_RUNTIME_DIR="$repo/compiler/src/luanc/backend/c/runtime" \
  LUANC_CACHE="$work/whole-cache" LUANC_NATIVE_LDFLAGS=-lz \
  "$LUA" "$repo/compiler/tests/native/cache_build.lua" "$work/cachelib.a" "$work/cache-app" >"$work/cache-first.out"
grep -F 'NATIVE_C_MODULE_CACHE=miss' "$work/cache-first.out"
test "$("$work/cache-app")" = 'base:3421780262'

"$CC" -std=c11 -Wall -Wextra -Werror -DZCHECKSUM_CACHE_VARIANT=1 \
  -I"$repo/compiler/src/luanc/backend/c/runtime" \
  -c "$repo/compiler/tests/native/zchecksum.c" -o "$work/zchecksum_alt.o"
rm -f "$work/cachelib.a"
"$AR" rcs "$work/cachelib.a" "$work/zchecksum_alt.o"
LUA_PATH="$repo/compiler/src/?.lua;$repo/compiler/src/?/init.lua;;" \
  LUANC_RUNTIME_DIR="$repo/compiler/src/luanc/backend/c/runtime" \
  LUANC_CACHE="$work/whole-cache" LUANC_NATIVE_LDFLAGS=-lz \
  "$LUA" "$repo/compiler/tests/native/cache_build.lua" "$work/cachelib.a" "$work/cache-app" >"$work/cache-second.out"
grep -F 'NATIVE_C_MODULE_CACHE=miss' "$work/cache-second.out"
test "$("$work/cache-app")" = 'alternate:3421780263'
LUA_PATH="$repo/compiler/src/?.lua;$repo/compiler/src/?/init.lua;;" \
  LUANC_RUNTIME_DIR="$repo/compiler/src/luanc/backend/c/runtime" \
  LUANC_CACHE="$work/whole-cache" LUANC_NATIVE_LDFLAGS=-lz \
  "$LUA" "$repo/compiler/tests/native/cache_build.lua" "$work/cachelib.a" "$work/cache-app" >"$work/cache-third.out"
grep -F 'NATIVE_C_MODULE_CACHE=hit' "$work/cache-third.out"
echo 'NATIVE_C_MODULE_CACHE=archive-change-invalidates; unchanged-archive-reuses'
