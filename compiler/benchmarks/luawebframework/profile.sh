#!/bin/sh
# Build and sample the exact owner-project request workload with gprof.
# The upstream request.lua is intentionally supplied by the caller; this repo
# does not redistribute that project source.
set -eu

if [ "$#" -ne 3 ]; then
  echo "usage: $0 /path/to/lua-5.4.9 /path/to/request.lua /new/work-dir" >&2
  exit 2
fi

LUA=$1
REQUEST=$2
WORK=$3
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
EXPECTED_REQUEST_SHA=d225059c0fdac77c7f7f33c089ebc79d44564a125dae85640151b06ae296eec9

if [ -e "$WORK" ]; then
  echo "profile: work directory already exists: $WORK" >&2
  exit 2
fi
if [ -n "$(git -C "$ROOT" status --porcelain --untracked-files=all -- compiler)" ]; then
  echo "profile: compiler tree is dirty; commit or stash it before profiling" >&2
  exit 2
fi
if ! "$LUA" -v 2>&1 | grep -Fq 'Lua 5.4.9'; then
  echo "profile: expected PUC Lua 5.4.9 at $LUA" >&2
  exit 2
fi
CC_PATH=$(command -v cc)
ACTUAL_REQUEST_SHA=$(sha256sum "$REQUEST" | awk '{print $1}')
if [ "$ACTUAL_REQUEST_SHA" != "$EXPECTED_REQUEST_SHA" ]; then
  echo "profile: request.lua digest mismatch: $ACTUAL_REQUEST_SHA" >&2
  exit 2
fi

mkdir -m 700 -p "$WORK/run"
printf 'source_head='; git -C "$ROOT" rev-parse HEAD
printf 'lua='; "$LUA" -v 2>&1
printf 'lua_sha256='; sha256sum "$LUA" | awk '{print $1}'
printf 'request_sha256=%s\n' "$ACTUAL_REQUEST_SHA"
printf 'cc_path=%s\n' "$CC_PATH"
printf 'cc_sha256='; sha256sum "$CC_PATH" | awk '{print $1}'
printf 'cc='; "$CC_PATH" --version | sed -n '1p'
printf 'compile_flags=--aot=strict -O1; CC=cc; LUANC_CFLAGS=-pg\n'
printf 'profile_environment=isolated (PATH, HOME, TMPDIR, LANG, LC_ALL, compiler/runtime settings)\n'

env -i PATH="$PATH" HOME="${HOME:-/nonexistent}" LANG=C LC_ALL=C \
  "$LUA" "$ROOT/compiler/benchmarks/luawebframework/make.lua" \
  "$REQUEST" "$WORK/workload.lua"
printf 'workload_sha256='; sha256sum "$WORK/workload.lua" | awk '{print $1}'

mkdir -m 700 -p "$WORK/tmp"
env -i PATH="$PATH" HOME="${HOME:-/nonexistent}" TMPDIR="$WORK/tmp" \
  LANG=C LC_ALL=C LUANC_RUNTIME_DIR="$ROOT/compiler/src/luanc/backend/c/runtime" \
  XDG_CACHE_HOME="$WORK/cache" CC=cc LUANC_CFLAGS=-pg \
  "$LUA" "$ROOT/compiler/tools/luanc.lua" compile \
    "$WORK/workload.lua" --aot=strict -O1 -o "$WORK/lwf-profile"
printf 'profile_binary_sha256='; sha256sum "$WORK/lwf-profile" | awk '{print $1}'

(cd "$WORK/run" && "$WORK/lwf-profile" >stdout.txt)
cat "$WORK/run/stdout.txt"
gprof "$WORK/lwf-profile" "$WORK/run/gmon.out" > "$WORK/gprof.txt"
sed -n '1,35p' "$WORK/gprof.txt"
