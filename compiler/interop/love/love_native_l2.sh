#!/usr/bin/env bash
# LOVE Native L2: images, quads, fonts, canvas, shader, camera, audio, physics,
# keyboard/mouse, resize and persistence - driven through the real engine - and
# the same game under conventional LÖVE for reference.
#
# usage (from the repository root, with the engine already built):
#   compiler/interop/love/love_native_l2.sh \
#     <love-native executable> <love source> <cmake build dir> <workdir>
#
# The native executable is rebuilt from the L2 manifest registry (only the
# `love` target: the engine library is reused), then the game is driven with
# xdotool and its state log is checked capability by capability.
set -euo pipefail

BIN=${1:?love native executable}
LOVE_SRC=${2:?love source directory}
BUILD=${3:?cmake build directory}
WORK=${4:?work directory}
REPO=$(pwd)
LUA=${LUA:-$(command -v lua5.4 || command -v lua)}
GAME=compiler/interop/examples/love_native2
mkdir -p "$WORK"
export DISPLAY=${DISPLAY:-:99}
export LIBGL_ALWAYS_SOFTWARE=1
export ALSOFT_DRIVERS=null
export SDL_VIDEODRIVER=x11

fail() { echo "L2 FAIL: $*" >&2; exit 1; }

# field <log> <name>: the value of the exact name=... token of a state log.
field() {
  local tok
  for tok in $(cat "$1"); do
    case "$tok" in
      "$2="*) echo "${tok#*=}"; return 0 ;;
    esac
  done
}

# 1. AOT registry from the L2 manifest, then rebuild only the executable.
"$LUA" compiler/interop/tools/love_aot.lua \
  --love "$LOVE_SRC" --manifest "$GAME/love.project.lua" \
  --out "$WORK/love_aot_l2.c" --print-meta
cmake -S "$LOVE_SRC" -B "$BUILD" -DLUANC_AOT_SOURCE="$WORK/love_aot_l2.c" > /dev/null
cmake --build "$BUILD" --target love -j"$(nproc)"

# 1b. The assets are generated: the committed files must be exactly what their
# generator produces (a changed generator is a changed asset).
"$LUA" compiler/interop/love/make_l2_assets.lua "$WORK/assets-regen" > /dev/null
for f in "$GAME"/assets/*; do
  cmp "$f" "$WORK/assets-regen/$(basename "$f")" \
    || fail "asset $(basename "$f") does not match make_l2_assets.lua"
done
echo "assets: $(ls "$GAME/assets" | tr '\n' ' ')match their generator"

# 2. The game directory: assets only, no Lua source (the game is native).
GAMEDIR="$WORK/gamedata"
rm -rf "$GAMEDIR"
mkdir -p "$GAMEDIR"
cp -r "$GAME/assets" "$GAMEDIR/"

# 3. Drive the game: keys, mouse, click, a window resize and a screenshot of
# the running window (before Escape).
drive() {
  local wid=$1 shot=$2
  # The window may exist before it is mapped: retry the focus instead of
  # dying on an X BadMatch.
  local deadline=$((SECONDS + 30))
  until xdotool windowactivate --sync "$wid" 2>/dev/null \
     || xdotool windowfocus --sync "$wid" 2>/dev/null; do
    if [ "$SECONDS" -ge "$deadline" ]; then fail "the game window could not be focused"; fi
    sleep 0.5
  done
  xdotool key Right Right Right
  xdotool mousemove --window "$wid" 400 300
  xdotool click 1
  xdotool key a b c
  xdotool windowsize "$wid" 800 600
  sleep 8
  import -window root "$shot"
  xdotool key Escape
}

wait_window() {
  local deadline=$((SECONDS + 60)) wid=""
  while [ "$SECONDS" -lt "$deadline" ]; do
    wid=$(xdotool search --name "LOVE Native - L2" 2>/dev/null | head -1) || wid=""
    if [ -n "$wid" ]; then echo "$wid"; return 0; fi
    sleep 1
  done
  return 1
}

# run_native <homedir> <logname>: one native run; prints the state log line.
run_native() {
  local home=$1 log=$2
  mkdir -p "$home"
  HOME="$home" timeout 90 "$BIN" "$GAMEDIR" > "$WORK/$log.out" 2> "$WORK/$log.err" &
  local game=$!
  local wid start=$EPOCHREALTIME
  wid=$(wait_window) || { cat "$WORK/$log.out" "$WORK/$log.err" >&2; fail "no window in $log"; }
  awk -v a="$start" -v b="$EPOCHREALTIME" 'BEGIN { printf "startup native:    %.2f s to window\n", b - a }' >&2
  drive "$wid" "$WORK/$log.screen.png"
  wait "$game" || { cat "$WORK/$log.out" "$WORK/$log.err" >&2; fail "the game did not exit cleanly in $log"; }
  local logpath
  logpath=$(find "$home" -name run.log | head -1)
  [ -n "$logpath" ] || fail "no run.log in $log"
  cp "$logpath" "$WORK/$log.log"
  local shot
  shot=$(find "$home" -name frame.png | head -1)
  [ -n "$shot" ] && cp "$shot" "$WORK/$log.frame.png"
  cat "$WORK/$log.log"
}

# check_native <log> <label>: every L2 capability must be visible in the state.
check_native() {
  local log=$1 label=$2
  local checks=(
    "reason=escape" "image=32x32" "sheet_frames=4" "quad_viewport=16x16"
    "canvas=true" "shader=true" "shader_uniform=true" "font_sizes=2"
    "music=true" "resize_last=800x600" "clicks=1" "saved=true"
    "resources_released=true"
  )
  for c in "${checks[@]}"; do
    grep -q "$c" "$log" || fail "$label: expected '$c' in $(cat "$log")"
  done
  local n
  for n in collected contacts audio_blips anim_frames mouse_moves keys physics_bodies resizes canvas_pixels text_width; do
    local v; v=$(field "$log" "$n")
    [ -n "$v" ] && [ "$v" -gt 0 ] || fail "$label: $n is not positive ($v)"
  done
  # A streamed source advances while it plays (a fraction, so awk).
  local tell; tell=$(field "$log" music_tell)
  awk -v t="${tell:-0}" 'BEGIN { exit !(t > 0) }' \
    || fail "$label: the streamed music did not advance (music_tell=${tell:-?})"
}

# 4. First native run (saves the high score), second run (loads it).
HOME1="$WORK/home1"
rm -rf "$HOME1" "$WORK/homeref" "$WORK/homepkg"
NATIVE1=$(run_native "$HOME1" native1)
check_native "$WORK/native1.log" "native run 1"
NATIVE2=$(run_native "$HOME1" native2)
check_native "$WORK/native2.log" "native run 2"
SCORE=$(field "$WORK/native1.log" score)
LOADED=$(field "$WORK/native2.log" highscore_loaded)
[ "$LOADED" -ge "$SCORE" ] && [ "$LOADED" -gt 0 ] \
  || fail "the high score did not survive between runs (saved $SCORE, loaded $LOADED)"
echo "persistence: score $SCORE saved by run 1, loaded by run 2 ($LOADED)"

# 4b. Packaging: the portable distribution runs on its own, outside the build
# tree, with no game source.
PKG="$WORK/pkg"
mkdir -p "$WORK/licenses"
cp "$LOVE_SRC/license.txt" "$WORK/licenses/LOVE.txt" 2>/dev/null || true
compiler/interop/love/package_love_native.sh portable "$BIN" "$GAMEDIR" "$PKG" "$WORK/licenses"
if readelf -d "$PKG/love" | grep -E "RUNPATH|RPATH" | grep -qF "$BUILD"; then
  fail "the packaged executable still has a build-tree RUNPATH"
fi
[ -d "$PKG/licenses" ] || fail "the package did not carry the license texts"
PKGHOME="$WORK/homepkg"; mkdir -p "$PKGHOME"
HOME="$PKGHOME" LOVE_NATIVE_AUTO_FRAMES=300 timeout 60 "$PKG/run.sh" \
  > "$WORK/pkg.out" 2> "$WORK/pkg.err" \
  || { cat "$WORK/pkg.out" "$WORK/pkg.err" >&2; fail "the packaged game did not exit cleanly"; }
pklog=$(find "$PKGHOME" -name run.log | head -1)
[ -n "$pklog" ] || fail "the packaged game wrote no run.log"
cp "$pklog" "$WORK/pkg.log"
grep -q "canvas=true" "$WORK/pkg.log" || fail "the packaged game did not start: $(cat "$WORK/pkg.log")"
echo "package: $(du -sh "$PKG" | cut -f1) portable tree, runs from its own directory"

# 5. Reference: the same game source under conventional LÖVE, when installed.
if command -v love > /dev/null 2>&1; then
  REFDIR="$WORK/refgame"
  rm -rf "$REFDIR"; mkdir -p "$REFDIR"
  cp "$GAME/main.lua" "$REFDIR/"
  cp -r "$GAME/assets" "$REFDIR/"
  REFHOME="$WORK/homeref"; mkdir -p "$REFHOME"
  HOME="$REFHOME" timeout 90 love "$REFDIR" > "$WORK/ref.out" 2> "$WORK/ref.err" &
  refgame=$!
  start=$EPOCHREALTIME
  wid=$(wait_window) || { cat "$WORK/ref.out" "$WORK/ref.err" >&2; fail "no window in the reference run"; }
  awk -v a="$start" -v b="$EPOCHREALTIME" 'BEGIN { printf "startup reference: %.2f s to window\n", b - a }' >&2
  drive "$wid" "$WORK/reference.screen.png"
  wait "$refgame" || { cat "$WORK/ref.out" "$WORK/ref.err" >&2; fail "the reference game did not exit cleanly"; }
  reflog=$(find "$REFHOME" -name run.log | head -1)
  [ -n "$reflog" ] || fail "the reference wrote no run.log"
  cp "$reflog" "$WORK/reference.log"
  cat "$WORK/reference.log"
  # The exact counts depend on timing; the capabilities must match.
  for c in "image=32x32" "sheet_frames=4" "quad_viewport=16x16" "canvas=true" \
           "shader=true" "shader_uniform=true" "font_sizes=2" "music=true" \
           "resize_last=800x600" "clicks=1" "saved=true" \
           "resources_released=true"; do
    grep -q "$c" "$WORK/reference.log" || fail "reference: expected '$c'"
  done
  for n in collected contacts audio_blips anim_frames mouse_moves keys canvas_pixels text_width; do
    rv=$(field "$WORK/reference.log" "$n"); nv=$(field "$WORK/native1.log" "$n")
    [ -n "$rv" ] && [ "$rv" -gt 0 ] || fail "reference: $n is not positive ($rv)"
    [ -n "$nv" ] && [ "$nv" -gt 0 ] || fail "native: $n is not positive ($nv)"
  done
  echo "reference comparison: the same capabilities are exercised under LÖVE $(love --version 2>/dev/null | head -1)"
  # Informative only (shared CI machine, software GL): average frame cost.
  for pair in "native:$WORK/native1.log" "reference:$WORK/reference.log"; do
    label=${pair%%:*}; log=${pair#*:}
    nf=$(field "$log" frames); ne=$(field "$log" elapsed)
    awk -v l="$label" -v f="$nf" -v e="$ne" 'BEGIN { if (f > 0) printf "frame cost %-9s %6d frames in %6.3f s = %6.2f ms/frame\n", l, f, e, e*1000/f }'
  done
else
  echo "reference: conventional LÖVE is not installed here; the comparison needs it (the workflow installs it)"
  exit 1
fi

# 6. Evidence and the native audit for the L2 executable.
for shot in "$WORK"/native1.screen.png "$WORK"/native1.frame.png "$WORK"/reference.screen.png; do
  [ -f "$shot" ] || continue
  colors=$(identify -format "%k" "$shot")
  [ "$colors" -gt 3 ] || fail "$shot looks blank ($colors colours)"
  echo "capture $shot: $colors unique colors"
done
compiler/interop/love/audit_love_native.sh "$BIN" "$GAME"
echo "LOVE Native L2: graphics, audio, physics, input, resize and persistence verified"
