#!/usr/bin/env bash
# Portable LOVE Native lifecycle (macOS / Windows MSYS2 / Linux).
#
# init --template love-native -> check -> build -> run (auto-frames state
# log + framebuffer capture) -> package -> run from the package directory.
# Uses the starter template produced by LuaMake, an installed and relocated
# SDK prefix, and the authentic engine built against it.
#
# usage:
#   tests/love_lifecycle_auto.sh <love-src> <work-dir> <build-dir>
#
# Env: LUA (host interpreter), CC (C compiler), LOVE_DRIVER_DIR (Windows CI:
#       Mesa software OpenGL DLLs copied to a copy of the package for the run).
set -euo pipefail

LOVE_SRC=${1:?love source directory}
WORK=${2:?work directory}
BUILD=${3:?cmake build directory}
REPO=$(pwd)
LUA=${LUA:-$(command -v lua5.4 || command -v lua)}
JOBS=${JOBS:-$(nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 4)}
LUAMAKE="$LUA $REPO/bin/luamake"
UNAME=$(uname -s 2>/dev/null || echo unknown)
case "$UNAME" in
  Darwin) HOST_OS=macos ;;
  MINGW*|MSYS*|CYGWIN*) HOST_OS=windows ;;
  *) HOST_OS=linux ;;
esac
CC_EFFECTIVE=${CC:-cc}
if ! command -v "$CC_EFFECTIVE" >/dev/null 2>&1 && command -v gcc >/dev/null 2>&1; then
  CC_EFFECTIVE=gcc
fi

mkdir -p "$WORK"
LOVE_SRC=$(cd "$LOVE_SRC" && pwd)
WORK=$(cd "$WORK" && pwd)
if [ -n "${LOVE_DRIVER_DIR:-}" ] && [ -d "$LOVE_DRIVER_DIR" ]; then
  LOVE_DRIVER_DIR=$(cd "$LOVE_DRIVER_DIR" && pwd)
fi
mkdir -p "$BUILD"
BUILD=$(cd "$BUILD" && pwd)

fail() { echo "LIFECYCLE AUTO FAIL: $*" >&2; exit 1; }
note() { echo "== $*"; }

note "installing and relocating the LuaNC Native SDK ($HOST_OS prefix check)"
bash "$REPO/compiler/interop/tools/install_sdk.sh" "$WORK/sdk-install" "$CC_EFFECTIVE" \
  > "$WORK/sdk-install.log"
mv "$WORK/sdk-install" "$WORK/sdk-relocated"
SDK_PREFIX="$WORK/sdk-relocated"
SDK="$REPO/compiler/interop"
export LUANC_INTEROP_DIR="$SDK"

STARTER="$WORK/starter"
rm -rf "$STARTER"
$LUAMAKE init --template love-native "$STARTER" --name lifecycle > "$WORK/init.log" 2>&1
for f in xmake.lua love.project.lua conf.lua main.lua README.md; do
  [ -f "$STARTER/$f" ] || fail "init did not write $f"
done
write_xmake() {
  local sdk=$1
  cat > "$STARTER/xmake.lua" <<EOF
-- LOVE Native project (experimental, opt-in).
set_framework("love")
love_project {
  game = ".",
  engine = "$LOVE_SRC",
  sdk = "$sdk",
  build_dir = "$BUILD",
}
EOF
}

# Portable timeout (macOS has no GNU timeout): run in background, wait with
# a deadline, kill and report 124 on expiry.
run_limited() {
  local limit=$1; shift
  "$@" &
  local pid=$!
  local waited=0
  while kill -0 "$pid" 2>/dev/null && [ "$waited" -lt "$limit" ]; do
    sleep 1
    waited=$((waited + 1))
  done
  if kill -0 "$pid" 2>/dev/null; then
    ps -p "$pid" -o pid,stat,etime,command >&2 2>/dev/null || true
    if command -v sample >/dev/null 2>&1; then
      sample "$pid" 1 2>/dev/null | head -80 >&2 || true
    fi
    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
    return 124
  fi
  wait "$pid"
}

note "check"
write_xmake "$SDK_PREFIX"
( cd "$STARTER" && LUANC_INTEROP_DIR= $LUAMAKE love check ) > "$WORK/check-prefix.log" 2>&1 \
  || { cat "$WORK/check-prefix.log" >&2; fail "love check failed against the installed SDK prefix"; }
echo "check: installed, relocated SDK prefix valid ($HOST_OS)"
write_xmake "$SDK"
( cd "$STARTER" && $LUAMAKE love check ) > "$WORK/check.log" 2>&1 \
  || { cat "$WORK/check.log" >&2; fail "love check failed"; }
grep -q "abi: luanc-dynamic-6" "$WORK/check.log" || fail "check did not report DYNABI 6"
echo "check: valid ($HOST_OS)"

note "build"
( cd "$STARTER" && $LUAMAKE build -j "$JOBS" ) > "$WORK/build.log" 2>&1 \
  || { tail -80 "$WORK/build.log" >&2; fail "build failed"; }
EXE=$(sed -n 's/^.*executable: //p' "$WORK/build.log" | tail -1)
[ -n "$EXE" ] && [ -x "$EXE" ] || fail "build produced no executable"
[ -f "$BUILD/love_aot.c" ] || fail "no AOT registry"
grep -q "abi=luanc-dynamic-6" "$BUILD/love_aot.meta" || fail "registry identity lacks the ABI"
echo "build: executable $EXE"

note "run"
HOME_RUN="$WORK/home-run"; mkdir -p "$HOME_RUN"
if [ "$HOST_OS" = "windows" ] && command -v cygpath >/dev/null 2>&1; then
  HOME_RUN_WIN=$(cygpath -w "$HOME_RUN")
else
  HOME_RUN_WIN="$HOME_RUN"
fi
# Windows has no GPU on the runner: the game needs Mesa's software OpenGL
# next to the executable (the driver is CI-only, never part of a package)
# and one rasterizer thread; other hosts use their own GL.
RUN_DRIVER_COPIED=""
if [ "$HOST_OS" = "windows" ] && [ -n "${LOVE_DRIVER_DIR:-}" ] && [ -d "$LOVE_DRIVER_DIR" ]; then
  EXE_DIR=$(dirname "$EXE")
  for f in "$LOVE_DRIVER_DIR"/*.dll; do
    [ -f "$f" ] || continue
    b=$(basename "$f")
    if [ ! -f "$EXE_DIR/$b" ]; then
      cp "$f" "$EXE_DIR/$b"
      RUN_DRIVER_COPIED="$RUN_DRIVER_COPIED $EXE_DIR/$b"
    fi
  done
fi
if [ "$HOST_OS" = "windows" ]; then
  (
    cd "$STARTER" || exit 1
    export HOME="$HOME_RUN_WIN" APPDATA="$HOME_RUN_WIN"
    export GALLIUM_DRIVER=llvmpipe LP_NUM_THREADS=0 LIBGL_ALWAYS_SOFTWARE=1 ALSOFT_DRIVERS=null
    export LOVE_NATIVE_AUTO_FRAMES=90
    run_limited 180 $LUAMAKE run
  ) > "$WORK/run.out" 2> "$WORK/run.err"
  RUN_STATUS=$?
else
  ( cd "$STARTER" && HOME="$HOME_RUN" APPDATA="$HOME_RUN" LOVE_NATIVE_AUTO_FRAMES=90 \
    run_limited 180 $LUAMAKE run ) > "$WORK/run.out" 2> "$WORK/run.err"
  RUN_STATUS=$?
fi
for f in $RUN_DRIVER_COPIED; do rm -f "$f"; done
[ "$RUN_STATUS" -eq 0 ] || { cat "$WORK/run.out" "$WORK/run.err" >&2; fail "luamake run failed"; }
RUNLOG=$(find "$HOME_RUN" -name run.log | head -1)
[ -n "$RUNLOG" ] || { cat "$WORK/run.out" "$WORK/run.err" >&2; fail "the game wrote no run.log"; }
grep -q "reason=frames" "$RUNLOG" || fail "the game did not reach its frame limit: $(cat "$RUNLOG")"
SHOT=$(find "$HOME_RUN" -name frame.png | head -1)
[ -n "$SHOT" ] || fail "the game wrote no framebuffer capture"
[ "$(wc -c < "$SHOT")" -gt 1000 ] || fail "framebuffer capture is empty"
cat "$RUNLOG"
echo "run: window, rendering, frame loop, state log and clean exit verified"

note "package"
( cd "$STARTER" && $LUAMAKE package ) > "$WORK/package.log" 2>&1 \
  || { cat "$WORK/package.log" >&2; fail "package failed"; }
PKG="$BUILD/package"
[ -f "$PKG/love-native.json" ] || fail "package has no dependency manifest"
grep -q '"runtime_abi": "luanc-dynamic-6"' "$PKG/love-native.json" \
  || fail "package manifest has no accepted ABI"
if find "$PKG/game" -name '*.lua' | grep -q .; then fail "package ships Lua source"; fi
$LUA - "$PKG" <<'LUA'
local root = arg[1]
local mf = assert(io.open(root .. "/love-native.json", "rb"))
local text = mf:read("*a"); mf:close()
local n = 0
for path, bytes, sha in text:gmatch('"path": "([^"]+)", "bytes": (%d+), "sha256": "([0-9a-f]+)"') do
  n = n + 1
  local f = io.open(root .. "/" .. path, "rb")
  assert(f, "missing packaged file: " .. path)
  local data = f:read("*a"); f:close()
  assert(#data == tonumber(bytes), "size mismatch: " .. path)
end
assert(n > 0, "package manifest lists no files")
print("package manifest verified:", n, "files")
LUA

note "run packaged"
HOME_PKG="$WORK/home-package"; mkdir -p "$HOME_PKG"
if [ "$HOST_OS" = "windows" ]; then
  RUNPKG="$WORK/pkg-run"
  rm -rf "$RUNPKG"; cp -r "$PKG" "$RUNPKG"
  if [ -n "${LOVE_DRIVER_DIR:-}" ] && [ -d "$LOVE_DRIVER_DIR" ]; then
    cp "$LOVE_DRIVER_DIR"/*.dll "$RUNPKG"/ 2>/dev/null || true
  fi
  if command -v cygpath >/dev/null 2>&1; then
    HOME_PKG_WIN=$(cygpath -w "$HOME_PKG")
  else
    HOME_PKG_WIN="$HOME_PKG"
  fi
  ( cd "$RUNPKG" && HOME="$HOME_PKG_WIN" APPDATA="$HOME_PKG_WIN" GALLIUM_DRIVER=llvmpipe \
    LP_NUM_THREADS=0 ALSOFT_DRIVERS=null LOVE_NATIVE_AUTO_FRAMES=90 \
    run_limited 180 ./love.exe game ) > "$WORK/pkg-run.out" 2> "$WORK/pkg-run.err" \
    || { cat "$WORK/pkg-run.out" "$WORK/pkg-run.err" >&2; fail "packaged game failed"; }
else
  if [ "$HOST_OS" = "macos" ]; then
    ( cd "$PKG" && HOME="$HOME_PKG" APPDATA="$HOME_PKG" LOVE_NATIVE_AUTO_FRAMES=90 \
      DYLD_PRINT_LIBRARIES=1 run_limited 60 ./run.sh ) \
      > "$WORK/pkg-run.out" 2> "$WORK/pkg-run.err" \
      || { cat "$WORK/pkg-run.out" "$WORK/pkg-run.err" >&2
           find "$HOME_PKG" -name run.log -exec cat {} \; >&2 2>/dev/null || true
           fail "packaged game failed"; }
  else
    ( cd "$PKG" && HOME="$HOME_PKG" APPDATA="$HOME_PKG" LOVE_NATIVE_AUTO_FRAMES=90 \
      run_limited 180 ./run.sh ) > "$WORK/pkg-run.out" 2> "$WORK/pkg-run.err" \
      || { cat "$WORK/pkg-run.out" "$WORK/pkg-run.err" >&2
           find "$HOME_PKG" -name run.log -exec cat {} \; >&2 2>/dev/null || true
           fail "packaged game failed"; }
  fi
fi
PKLOG=$(find "$HOME_PKG" -name run.log | head -1)
[ -n "$PKLOG" ] || fail "packaged game wrote no run.log"
grep -q "reason=frames" "$PKLOG" || fail "packaged game did not reach its frame limit"
echo "package: distribution ran from its own directory ($HOST_OS)"

cat > "$WORK/lifecycle-summary.txt" <<EOF
LOVE Native lifecycle (LuaMake, $HOST_OS) - PASS
sdk: installed and relocated ($SDK)
engine: $LOVE_SRC
executable: $EXE
ABI: luanc-dynamic-6
EOF
echo "LOVE Native lifecycle ($HOST_OS): init, check, build, run, package passed"
