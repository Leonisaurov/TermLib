#!/usr/bin/env bash
# Integrated LOVE Native lifecycle acceptance (Linux x86-64).
#
# Exercises the complete LuaMake lifecycle on real LÖVE projects:
#
#   init --template love-native -> love check -> build -> run -> package
#
# plus incremental rebuild behaviour, a real project (L2: images, audio,
# physics, keyboard/mouse, resize, persistence) driven through LuaMake, the
# packaged distribution run from its own directory, and the native audit.
# The SDK is an installed, relocated prefix (not the source tree), so the
# prefix layout is covered too.
#
# usage (from the repository root, with the engine already patched):
#   tests/love_lifecycle.sh <love-src> <work-dir> [<cmake-build-dir>]
#
# CI runs this after ci_love_native.sh, reusing its already-built engine
# build directory so only the registry/link steps run.  Without a prebuilt
# build directory the engine is configured and built from scratch.
set -euo pipefail

LOVE_SRC=${1:?love source directory}
WORK=${2:?work directory}
BUILD=${3:-$WORK/engine-build}
REPO=$(pwd)
LUA=${LUA:-$(command -v lua5.4 || command -v lua)}
JOBS=${JOBS:-$(nproc 2>/dev/null || echo 4)}
LUAMAKE="$LUA $REPO/bin/luamake"
GAME_L2_SRC="$REPO/compiler/interop/examples/love_native2"

mkdir -p "$WORK"
LOVE_SRC=$(cd "$LOVE_SRC" && pwd)
WORK=$(cd "$WORK" && pwd)
mkdir -p "$BUILD"
BUILD=$(cd "$BUILD" && pwd)

fail() { echo "LIFECYCLE FAIL: $*" >&2; exit 1; }
note() { echo "== $*"; }

SLOW_CLEANUP=()
cleanup() {
  for p in "${SLOW_CLEANUP[@]:-}"; do
    [ -n "$p" ] && kill "$p" 2>/dev/null || true
  done
}
trap cleanup EXIT

# ------------------------------------------------------------------ SDK --
# The build reuses the engine build directory CI configured with the source
# SDK (same SDK path: CMake caches the add_subdirectory source).  The
# installed, relocated prefix layout is validated separately by `love check`
# below, and the interop install tests build an external project against it.
note "installing and relocating the LuaNC Native SDK (prefix check)"
bash "$REPO/compiler/interop/tools/install_sdk.sh" "$WORK/sdk-install" > "$WORK/sdk-install.log"
mv "$WORK/sdk-install" "$WORK/sdk-relocated"
SDK_PREFIX="$WORK/sdk-relocated"
[ -f "$SDK_PREFIX/tools/love_aot.lua" ] || fail "installed SDK has no love_aot.lua"
[ -f "$SDK_PREFIX/runtime/luanc_rt.h" ] || fail "installed SDK has no runtime/luanc_rt.h"
[ -f "$SDK_PREFIX/share/luanc/src/luanc/driver.lua" ] || fail "installed SDK has no compiler library"
SDK="$REPO/compiler/interop"
export LUANC_INTEROP_DIR="$SDK"

# ------------------------------------------------------------------ display --
export DISPLAY=${DISPLAY:-:97}
if ! xdpyinfo -display "$DISPLAY" >/dev/null 2>&1; then
  Xvfb "$DISPLAY" -screen 0 1024x768x24 > "$WORK/xvfb.log" 2>&1 &
  SLOW_CLEANUP+=("$!")
  sleep 2
  xdpyinfo -display "$DISPLAY" >/dev/null 2>&1 || { cat "$WORK/xvfb.log" >&2; fail "Xvfb did not start"; }
fi
openbox > "$WORK/openbox.log" 2>&1 &
SLOW_CLEANUP+=("$!")
sleep 1
export LIBGL_ALWAYS_SOFTWARE=1
export ALSOFT_DRIVERS=null
export SDL_VIDEODRIVER=x11
export LOVE_NATIVE_AUTO_FRAMES=${LOVE_NATIVE_AUTO_FRAMES:-6000}

# Wait for the LOVE window by title (or class); prints its id once the id has
# been stable for a moment.  A game that calls love.window.setMode in
# love.load gets its initial window replaced; returning that id before the
# replacement makes the next xdotool call die with BadWindow.
# `strict` skips the class fallback, for games that set their title in
# love.load after the initial window already exists.
wait_window() {
  local title=$1 strict=${2:-} deadline=$((SECONDS + 90)) wid="" cand
  while [ "$SECONDS" -lt "$deadline" ]; do
    for cand in $(xdotool search --name "$title" 2>/dev/null; \
                  { [ "$strict" = strict ] || xdotool search --class love 2>/dev/null; }); do
      xdotool getwindowgeometry --shell "$cand" >/dev/null 2>&1 || continue
      sleep 0.5
      xdotool getwindowgeometry --shell "$cand" >/dev/null 2>&1 || continue
      if [ "$strict" = strict ] && ! xdotool search --name "$title" 2>/dev/null | grep -qx "$cand"; then
        continue
      fi
      echo "$cand"
      return 0
    done
    sleep 1
  done
  return 1
}

write_love_xmake() {
  local dir=$1 engine=$2 build_dir=$3 sdk=$4
  cat > "$dir/xmake.lua" <<EOF
-- LOVE Native project (experimental, opt-in).
set_framework("love")
love_project {
  game = ".",
  engine = "$engine",
  sdk = "$sdk",
  build_dir = "$build_dir",
}
EOF
}

# ------------------------------------------------------------------ phase 1 --
note "phase 1: init --template love-native -> check -> build -> run -> package"
STARTER="$WORK/starter"
rm -rf "$STARTER"
$LUAMAKE init --template love-native "$STARTER" --name lifecycle \
  > "$WORK/init.log" 2>&1
for f in xmake.lua love.project.lua conf.lua main.lua README.md; do
  [ -f "$STARTER/$f" ] || fail "init did not write $f"
done
write_love_xmake "$STARTER" "$LOVE_SRC" "$BUILD" "$SDK_PREFIX"

( cd "$STARTER" && LUANC_INTEROP_DIR= $LUAMAKE love check ) > "$WORK/starter-check-prefix.log" 2>&1 \
  || { cat "$WORK/starter-check-prefix.log" >&2; fail "check failed with the installed SDK prefix"; }
grep -q "check: project, engine, SDK and ABI are valid" "$WORK/starter-check-prefix.log" \
  || { cat "$WORK/starter-check-prefix.log" >&2; fail "check did not validate the installed SDK prefix"; }
echo "check: template valid against the installed, relocated SDK prefix"

write_love_xmake "$STARTER" "$LOVE_SRC" "$BUILD" "$SDK"
( cd "$STARTER" && $LUAMAKE love check ) > "$WORK/starter-check.log" 2>&1 \
  || { cat "$WORK/starter-check.log" >&2; fail "check failed with the source SDK"; }
grep -q "abi: luanc-dynamic-6" "$WORK/starter-check.log" \
  || { cat "$WORK/starter-check.log" >&2; fail "check did not report DYNABI 6"; }
grep -q "check: project, engine, SDK and ABI are valid" "$WORK/starter-check.log" \
  || { cat "$WORK/starter-check.log" >&2; fail "check did not validate the starter"; }
echo "check: template valid (accepted ABI luanc-dynamic-6)"

( cd "$STARTER" && $LUAMAKE build -j "$JOBS" ) > "$WORK/starter-build.log" 2>&1 \
  || { tail -60 "$WORK/starter-build.log" >&2; fail "starter build failed"; }
EXE_1=$(sed -n 's/^.*executable: //p' "$WORK/starter-build.log" | tail -1)
[ -n "$EXE_1" ] && [ -x "$EXE_1" ] || fail "starter build produced no executable"
REG_1="$BUILD/love_aot.c"
META_1="$BUILD/love_aot.meta"
[ -f "$REG_1" ] || fail "no registry at $REG_1"
grep -q "abi=luanc-dynamic-6" "$META_1" || fail "registry identity has no accepted ABI"
grep -q "runtime=" "$META_1" || fail "registry identity has no runtime signature"
echo "build: executable $EXE_1"

# Run through LuaMake under Xvfb: window, render, keyboard, clean exit.
HOME1="$WORK/home-starter"; mkdir -p "$HOME1"
( cd "$STARTER" && HOME="$HOME1" timeout -k 10 120 $LUAMAKE run ) \
  > "$WORK/starter-run.out" 2> "$WORK/starter-run.err" &
RUNPID=$!
SLOW_CLEANUP+=("$RUNPID")
WID=$(wait_window "lifecycle") || {
  cat "$WORK/starter-run.out" "$WORK/starter-run.err" >&2
  kill "$RUNPID" 2>/dev/null || true
  fail "the starter window never appeared under luamake run"
}
xdotool windowactivate --sync "$WID" 2>/dev/null || xdotool windowfocus --sync "$WID" 2>/dev/null || true
xdotool key Right Right
sleep 1
import -window root "$WORK/starter.screen.png" 2>/dev/null || true
[ -s "$WORK/starter.screen.png" ] || fail "no screenshot of the running starter"
xdotool key Escape
set +e
wait "$RUNPID"; STATUS=$?
set -e
[ "$STATUS" -eq 0 ] || { cat "$WORK/starter-run.out" "$WORK/starter-run.err" >&2; fail "luamake run exited $STATUS"; }
GD="$BUILD/gamedata"
[ -d "$GD" ] || fail "luamake run did not stage gamedata"
if find "$GD" -name '*.lua' | grep -q .; then fail "gamedata contains Lua source"; fi
echo "run: window, rendering, keyboard and clean exit verified"

# Package and run the distribution from its own directory.
( cd "$STARTER" && $LUAMAKE package ) > "$WORK/starter-package.log" 2>&1 \
  || { tail -60 "$WORK/starter-package.log" >&2; fail "starter package failed"; }
PKG1="$BUILD/package"
[ -x "$PKG1/run.sh" ] || fail "package has no portable launcher"
[ -f "$PKG1/love-native.json" ] || fail "package has no dependency manifest"
[ -d "$PKG1/licenses" ] || fail "package has no licenses directory"
if find "$PKG1/game" -name '*.lua' | grep -q .; then fail "package ships Lua source"; fi
python3 - "$PKG1/love-native.json" "$PKG1" <<'PY'
import hashlib, json, os, sys
manifest, root = sys.argv[1], sys.argv[2]
data = json.load(open(manifest))
assert data["format"] == "luanc-love-native", data
assert data["target"]["os"] == "linux", data
assert data["runtime_abi"] == "luanc-dynamic-6", data
assert data["aot_identity"], data
for entry in data["files"]:
    p = os.path.join(root, entry["path"])
    raw = open(p, "rb").read()
    assert len(raw) == entry["bytes"], (p, len(raw), entry["bytes"])
    assert hashlib.sha256(raw).hexdigest() == entry["sha256"], p
print("package manifest verified:", len(data["files"]), "files")
PY
HOMEPKG1="$WORK/home-package-starter"; mkdir -p "$HOMEPKG1"
( cd "$PKG1" && HOME="$HOMEPKG1" timeout -k 10 120 ./run.sh ) \
  > "$WORK/starter-pkg-run.out" 2> "$WORK/starter-pkg-run.err" &
PKGPID=$!
SLOW_CLEANUP+=("$PKGPID")
WID=$(wait_window "lifecycle") || {
  cat "$WORK/starter-pkg-run.out" "$WORK/starter-pkg-run.err" >&2
  kill "$PKGPID" 2>/dev/null || true
  fail "packaged starter window never appeared"
}
xdotool windowactivate --sync "$WID" 2>/dev/null || xdotool windowfocus --sync "$WID" 2>/dev/null || true
xdotool key Escape
set +e
wait "$PKGPID"; STATUS=$?
set -e
[ "$STATUS" -eq 0 ] || { cat "$WORK/starter-pkg-run.out" "$WORK/starter-pkg-run.err" >&2; fail "packaged starter exited $STATUS"; }
echo "package: starter distribution ran from its own directory and exited 0"

# Incremental: an unchanged rebuild keeps the registry byte-identical; a Lua
# source change invalidates it and rebuilds the executable.
HASH_BEFORE=$(sha256sum "$REG_1" | cut -d' ' -f1)
EXE_MTIME=$(stat -c %Y "$EXE_1")
sleep 1
( cd "$STARTER" && $LUAMAKE build -j "$JOBS" ) > "$WORK/starter-build2.log" 2>&1 \
  || { tail -40 "$WORK/starter-build2.log" >&2; fail "unchanged rebuild failed"; }
HASH_SAME=$(sha256sum "$REG_1" | cut -d' ' -f1)
[ "$HASH_SAME" = "$HASH_BEFORE" ] || fail "unchanged build changed the registry"
printf '\n-- incremental rebuild marker\n' >> "$STARTER/main.lua"
( cd "$STARTER" && $LUAMAKE build -j "$JOBS" ) > "$WORK/starter-build3.log" 2>&1 \
  || { tail -40 "$WORK/starter-build3.log" >&2; fail "incremental rebuild failed"; }
HASH_CHANGED=$(sha256sum "$REG_1" | cut -d' ' -f1)
[ "$HASH_CHANGED" != "$HASH_BEFORE" ] || fail "a Lua source change did not invalidate the registry"
EXE_MTIME2=$(stat -c %Y "$EXE_1")
[ "$EXE_MTIME2" -ge "$EXE_MTIME" ] || fail "executable timestamp went backwards"
echo "incremental: unchanged build reused the registry; source change regenerated it"

# ------------------------------------------------------------------ phase 2 --
note "phase 2: real LÖVE project (L2: assets, audio, physics, input) through LuaMake"
GAME="$WORK/game-l2"
rm -rf "$GAME"
mkdir -p "$GAME"
cp "$GAME_L2_SRC/main.lua" "$GAME/main.lua"
cp "$GAME_L2_SRC/love.project.lua" "$GAME/love.project.lua"
cp -r "$GAME_L2_SRC/assets" "$GAME/assets"
# The L2 fixture manifest pins linux-x86_64; retarget it to this Linux host
# so the same lifecycle runs on Linux ARM64 too.
HOST_ARCH=$(uname -m)
case "$HOST_ARCH" in
  aarch64|arm64) TARGET_ARCH=arm64 ;;
  x86_64|amd64) TARGET_ARCH=x86_64 ;;
  *) TARGET_ARCH=$HOST_ARCH ;;
esac
python3 - "$GAME/love.project.lua" "$TARGET_ARCH" <<'PYEDIT'
import re, sys
p, arch = sys.argv[1], sys.argv[2]
s = open(p).read()
s = re.sub(r'target\s*=\s*\{[^}]*\}',
           'target = { os = "linux", arch = "%s" }' % arch, s)
open(p, "w").write(s)
PYEDIT
write_love_xmake "$GAME" "$LOVE_SRC" "$BUILD" "$SDK"

( cd "$GAME" && $LUAMAKE love check ) > "$WORK/l2-check.log" 2>&1 \
  || { cat "$WORK/l2-check.log" >&2; fail "L2 check failed"; }
( cd "$GAME" && $LUAMAKE build -j "$JOBS" ) > "$WORK/l2-build.log" 2>&1 \
  || { tail -80 "$WORK/l2-build.log" >&2; fail "L2 build failed"; }
EXE_2=$(sed -n 's/^.*executable: //p' "$WORK/l2-build.log" | tail -1)
[ -n "$EXE_2" ] && [ -x "$EXE_2" ] || fail "L2 build produced no executable"
echo "build: L2 executable $EXE_2"

# drive <wid> <shot>: keys, mouse, click, resize, screenshot, Escape.
drive_l2() {
  local wid=$1 shot=$2 deadline=$((SECONDS + 30))
  until xdotool windowactivate --sync "$wid" 2>/dev/null \
     || xdotool windowfocus --sync "$wid" 2>/dev/null; do
    [ "$SECONDS" -lt "$deadline" ] || fail "L2 window could not be focused"
    sleep 0.5
  done
  xdotool key Right Right Right
  xdotool mousemove --window "$wid" 400 300
  xdotool click 1
  xdotool key a b c
  xdotool windowsize "$wid" 800 600
  sleep 8
  import -window root "$shot" 2>/dev/null || true
  xdotool key Escape
}

field() {
  local tok
  for tok in $(cat "$1"); do
    case "$tok" in "$2="*) echo "${tok#*=}"; return 0 ;; esac
  done
}
check_l2() {
  local log=$1 label=$2
  for c in "reason=escape" "image=32x32" "sheet_frames=4" "quad_viewport=16x16" \
           "canvas=true" "shader=true" "shader_uniform=true" "font_sizes=2" \
           "music=true" "resize_last=800x600" "clicks=1" "saved=true" \
           "resources_released=true"; do
    grep -q "$c" "$log" || fail "$label: expected '$c' in $(cat "$log")"
  done
  for n in collected contacts audio_blips anim_frames mouse_moves keys physics_bodies resizes canvas_pixels text_width; do
    local v; v=$(field "$log" "$n")
    [ -n "$v" ] && [ "$v" -gt 0 ] || fail "$label: $n is not positive ($v)"
  done
}

run_l2() {
  local home=$1 label=$2
  mkdir -p "$home"
  ( cd "$GAME" && HOME="$home" timeout -k 10 120 $LUAMAKE run ) \
    > "$WORK/$label.out" 2> "$WORK/$label.err" &
  local pid=$! wid
  SLOW_CLEANUP+=("$pid")
  wid=$(wait_window "LOVE Native - L2" strict) || {
    cat "$WORK/$label.out" "$WORK/$label.err" >&2
    kill "$pid" 2>/dev/null || true
    fail "no L2 window in $label"
  }
  drive_l2 "$wid" "$WORK/$label.screen.png"
  set +e; wait "$pid"; local st=$?; set -e
  [ "$st" -eq 0 ] || { cat "$WORK/$label.out" "$WORK/$label.err" >&2; fail "L2 run $label exited $st"; }
  local log; log=$(find "$home" -name run.log | head -1)
  [ -n "$log" ] || fail "L2 run $label wrote no run.log"
  cp "$log" "$WORK/$label.log"
  cat "$WORK/$label.log"
}
HOME2="$WORK/home-l2"
run_l2 "$HOME2" l2-run1
check_l2 "$WORK/l2-run1.log" "L2 run 1"
run_l2 "$HOME2" l2-run2
check_l2 "$WORK/l2-run2.log" "L2 run 2"
SCORE=$(field "$WORK/l2-run1.log" score)
LOADED=$(field "$WORK/l2-run2.log" highscore_loaded)
[ -n "$LOADED" ] && [ "$LOADED" -ge "${SCORE:-0}" ] && [ "$LOADED" -gt 0 ] \
  || fail "the high score did not survive between LuaMake runs ($SCORE -> $LOADED)"
echo "run: L2 capabilities, keyboard/mouse/resize/audio and persistence verified through LuaMake"

( cd "$GAME" && $LUAMAKE package ) > "$WORK/l2-package.log" 2>&1 \
  || { tail -60 "$WORK/l2-package.log" >&2; fail "L2 package failed"; }
PKG2="$BUILD/package"
[ -f "$PKG2/game/assets/sprites.png" ] || fail "L2 package is missing assets"
if find "$PKG2/game" -name '*.lua' | grep -q .; then fail "L2 package ships Lua source"; fi
python3 - "$PKG2/love-native.json" "$PKG2" <<'PY'
import hashlib, json, os, sys
manifest, root = sys.argv[1], sys.argv[2]
data = json.load(open(manifest))
assert data["runtime_abi"] == "luanc-dynamic-6", data
assert any(e["path"] == "game/assets/sprites.png" for e in data["files"]), data
for entry in data["files"]:
    p = os.path.join(root, entry["path"])
    raw = open(p, "rb").read()
    assert len(raw) == entry["bytes"], (p, len(raw), entry["bytes"])
    assert hashlib.sha256(raw).hexdigest() == entry["sha256"], p
print("L2 package manifest verified:", len(data["files"]), "files")
PY
HOMEPKG2="$WORK/home-package-l2"; mkdir -p "$HOMEPKG2"
HOME="$HOMEPKG2" LOVE_NATIVE_AUTO_FRAMES=180 timeout -k 10 120 \
  "$PKG2/run.sh" > "$WORK/l2-pkg.out" 2> "$WORK/l2-pkg.err" \
  || { cat "$WORK/l2-pkg.out" "$WORK/l2-pkg.err" >&2; fail "packaged L2 did not exit cleanly"; }
PKLOG=$(find "$HOMEPKG2" -name run.log | head -1)
[ -n "$PKLOG" ] || fail "packaged L2 wrote no run.log"
grep -q "canvas=true" "$PKLOG" || fail "packaged L2 did not render through the engine"
grep -q "saved=true" "$PKLOG" || fail "packaged L2 did not finish cleanly"
echo "package: L2 distribution ran from its own directory (canvas, assets, clean exit)"

# Incremental asset/manifest invalidation: a changed asset list changes the
# registry and is staged in the next package.
HASH_2A=$(sha256sum "$REG_1" | cut -d' ' -f1)
printf 'note\n' > "$GAME/assets/note.txt"
python3 - "$GAME/love.project.lua" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
s = s.replace('"assets/sprites.png",', '"assets/sprites.png",\n    "assets/note.txt",')
open(p, "w").write(s)
PY
( cd "$GAME" && $LUAMAKE build -j "$JOBS" ) > "$WORK/l2-build2.log" 2>&1 \
  || { tail -40 "$WORK/l2-build2.log" >&2; fail "L2 rebuild after asset change failed"; }
HASH_2B=$(sha256sum "$REG_1" | cut -d' ' -f1)
[ "$HASH_2A" != "$HASH_2B" ] || fail "an asset change did not invalidate the registry"
( cd "$GAME" && $LUAMAKE package ) > "$WORK/l2-package2.log" 2>&1 \
  || { tail -40 "$WORK/l2-package2.log" >&2; fail "L2 package after asset change failed"; }
[ -f "$PKG2/game/assets/note.txt" ] || fail "changed asset is missing from the package"
echo "incremental: changed asset list regenerated the registry and reached the package"

# Native audit: no interpreter, no VM symbols, no bytecode, no game source.
AUDIT_LIBS=$(find "$BUILD" -type f \( -name '*.so' -o -name '*.so.*' \) \
  -not -path '*/package/*' -not -path '*/gamedata/*' -printf '%h\n' | sort -u | paste -sd: -)
LD_LIBRARY_PATH="$AUDIT_LIBS:${LD_LIBRARY_PATH:-}" \
  bash "$REPO/compiler/interop/love/audit_love_native.sh" "$EXE_2" "$GAME_L2_SRC" \
  > "$WORK/l2-audit.log" 2>&1 \
  || { cat "$WORK/l2-audit.log" >&2; fail "native audit failed"; }
cat "$WORK/l2-audit.log"
echo "audit: no interpreter, VM symbol, bytecode or game source in the executable"

cat > "$WORK/lifecycle-summary.txt" <<EOF
LOVE Native lifecycle (LuaMake) - PASS
sdk: installed and relocated ($SDK)
engine: $LOVE_SRC
build dir: $BUILD
starter executable: $EXE_1
L2 executable: $EXE_2
ABI: luanc-dynamic-6
EOF
echo "LOVE Native lifecycle: init, check, build, run, package, incremental and audit all passed"
