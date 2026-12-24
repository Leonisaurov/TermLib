#!/usr/bin/env bash
# LOVE Native through the integrated LuaMake lifecycle: init, check, build,
# run and package of a real LÖVE project (the L2 game: images, quads, fonts,
# canvas, shader, camera, audio, physics, keyboard/mouse, resize, persistence),
# driven through the real engine under Xvfb and packaged.
#
# usage (from the repository root, LOVE_SRC already patched, Xvfb running on
# $DISPLAY):
#   compiler/interop/love/ci_luamake_love.sh <love-src> <workdir>
set -euo pipefail

LOVE_SRC=${1:?love source directory}
WORK=${2:?work directory}
REPO=$(pwd)
LUA=${LUA:-$(command -v lua5.4 || command -v lua)}
GAME=compiler/interop/examples/love_native2
PROJ="$WORK/proj"
mkdir -p "$WORK"
export DISPLAY=${DISPLAY:-:99}
export LIBGL_ALWAYS_SOFTWARE=1
export ALSOFT_DRIVERS=null
export SDL_VIDEODRIVER=x11
export LUANC_INTEROP_DIR="$REPO/compiler/interop"
export LUA="$LUA"

fail() { echo "LUA-MAKE-LOVE FAIL: $*" >&2; exit 1; }

field() {
  local tok
  for tok in $(cat "$1"); do
    case "$tok" in
      "$2="*) echo "${tok#*=}"; return 0 ;;
    esac
  done
}

# 1. init: the starter is a valid project.
rm -rf "$PROJ"
"$LUA" bin/luamake init --template love-native "$PROJ" --name l2demo \
  || fail "luamake init --template love-native failed"
for f in xmake.lua love.project.lua conf.lua main.lua README.md; do
  [ -f "$PROJ/$f" ] || fail "init did not write $f"
done
echo "init: $(cd "$PROJ" && ls | tr '\n' ' ')"

# Put the L2 game into the initialised project and link the pinned engine.
cp "$GAME/main.lua" "$PROJ/main.lua"
cp "$GAME/love.project.lua" "$PROJ/love.project.lua"
rm -rf "$PROJ/assets"; cp -r "$GAME/assets" "$PROJ/assets"
# The engine stays outside the game tree: point the project at the pinned
# checkout by absolute path (no copy, no symlink inside the game).
ENGINE_ABS=$(cd "$LOVE_SRC" && pwd)
sed -i "s|engine = \"deps/love\"|engine = \"$ENGINE_ABS\"|" "$PROJ/xmake.lua"
grep -q "$ENGINE_ABS" "$PROJ/xmake.lua" || fail "could not point xmake.lua at the engine"

# 2. check.
( cd "$PROJ" && "$LUA" "$REPO/bin/luamake" love check ) > "$WORK/check.log" 2>&1 \
  || { cat "$WORK/check.log"; fail "luamake love check failed"; }
grep -q "love:" "$WORK/check.log" || fail "love check did not report the plan"
grep -q "interop tools: 5/5 found" "$WORK/check.log" \
  || fail "love check did not find the five Interop tools: $(cat "$WORK/check.log")"
echo "check: plan and 5/5 interop tools"

# 2b. diagnostics: a manifest whose module does not exist must be refused
# with the reason (exit non-zero), not built.
cp "$PROJ/love.project.lua" "$WORK/manifest.ok"
printf '%s\n' 'return { format = "luanc-love-project", version = 1, name = "bad",' \
  '  entry = "main.lua", modules = { "main.lua", "gone.lua" },' \
  '  engine = { love = "11.5" }, runtime = { mode = "strict" } }' > "$PROJ/love.project.lua"
if ( cd "$PROJ" && "$LUA" "$REPO/bin/luamake" love check ) > "$WORK/bad.log" 2>&1; then
  fail "love check accepted a manifest with a missing module"
fi
grep -q "gone.lua" "$WORK/bad.log" || fail "the diagnostic does not name the missing module"
cp "$WORK/manifest.ok" "$PROJ/love.project.lua"
echo "diagnostic: missing module refused with '$(grep -m1 'gone.lua' "$WORK/bad.log" | sed 's/^.*love: //')'"

# 3. build through the LuaMake native AOT pipeline.
( cd "$PROJ" && "$LUA" "$REPO/bin/luamake" love build ) > "$WORK/build.log" 2>&1 \
  || { cat "$WORK/build.log"; fail "luamake love build failed"; }
tail -3 "$WORK/build.log"
grep -q "compiling the AOT registry" "$WORK/build.log" || fail "the build did not compile the registry"
BIN=$(find "$PROJ/build/love" -type f -name love -perm -u+x -not -path "*/package/*" | head -1)
[ -n "$BIN" ] || fail "luamake build produced no executable"
REG="$PROJ/build/love/love_aot.c"
[ -f "$REG" ] || fail "no generated AOT registry at $REG"
echo "build: executable $BIN, registry $REG"

# 3b. incremental: a second build does not rewrite the registry (no-op).
BEFORE=$(stat -c %Y "$REG")
sleep 1
( cd "$PROJ" && "$LUA" "$REPO/bin/luamake" love build ) > "$WORK/build2.log" 2>&1 \
  || fail "the second build failed"
AFTER=$(stat -c %Y "$REG")
[ "$BEFORE" = "$AFTER" ] || fail "an unchanged build rewrote the AOT registry"
echo "incremental: registry untouched by a second build"

# 4. package: portable distribution assembled by the LuaMake lifecycle.
( cd "$PROJ" && "$LUA" "$REPO/bin/luamake" love package ) > "$WORK/package.log" 2>&1 \
  || { cat "$WORK/package.log"; fail "luamake love package failed"; }
tail -2 "$WORK/package.log"
PKG="$PROJ/build/love/package"
[ -f "$PKG/run.sh" ] || fail "package has no run.sh"
[ -x "$PKG/run.sh" ] || fail "package run.sh is not executable"
[ -f "$PKG/love" ] || fail "package has no executable"
if find "$PKG/game" -name '*.lua' | grep -q .; then fail "package ships Lua source"; fi
[ -d "$PKG/licenses" ] || fail "package has no licenses directory"
echo "package: $(find "$PKG" -type f | wc -l) files, $(du -sh "$PKG" | cut -f1)"

# 5. run it: the packaged game, from its package directory, driven with
# xdotool: keys, mouse, click, window resize, screenshot and clean exit.
wait_window() {
  local deadline=$((SECONDS + 90)) wid=""
  while [ "$SECONDS" -lt "$deadline" ]; do
    wid=$(xdotool search --name "LOVE Native - L2" 2>/dev/null | head -1) || wid=""
    if [ -n "$wid" ]; then echo "$wid"; return 0; fi
    sleep 1
  done
  return 1
}
drive() {
  local wid=$1 shot=$2
  local deadline=$((SECONDS + 30))
  until xdotool windowactivate --sync "$wid" 2>/dev/null \
     || xdotool windowfocus --sync "$wid" 2>/dev/null; do
    [ "$SECONDS" -lt "$deadline" ] || fail "the game window could not be focused"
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

run_packaged() {
  local home=$1 name=$2
  mkdir -p "$home"
  HOME="$home" timeout 90 "$PKG/run.sh" > "$WORK/$name.out" 2> "$WORK/$name.err" &
  local game=$!
  local wid
  wid=$(wait_window) || { cat "$WORK/$name.out" "$WORK/$name.err" >&2; fail "no window in $name"; }
  drive "$wid" "$WORK/$name.screen.png"
  wait "$game" || { cat "$WORK/$name.out" "$WORK/$name.err" >&2; fail "the game did not exit cleanly in $name"; }
  local log
  log=$(find "$home" -name run.log | head -1)
  [ -n "$log" ] || fail "no run.log in $name"
  cp "$log" "$WORK/$name.log"
  cat "$WORK/$name.log"
}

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
  local tell; tell=$(field "$log" music_tell)
  awk -v t="${tell:-0}" 'BEGIN { exit !(t > 0) }' \
    || fail "$label: streamed music did not advance (music_tell=${tell:-?})"
}

H1="$WORK/home1"
run_packaged "$H1" run1
check_native "$WORK/run1.log" "packaged run 1"
run_packaged "$H1" run2
check_native "$WORK/run2.log" "packaged run 2"
SCORE=$(field "$WORK/run1.log" score)
LOADED=$(field "$WORK/run2.log" highscore_loaded)
[ "$LOADED" -ge "$SCORE" ] && [ "$LOADED" -gt 0 ] \
  || fail "the high score did not survive between runs (saved $SCORE, loaded $LOADED)"
echo "packaged runs: window, rendering, input, audio/physics, resize, resize callbacks and persistence verified (score $SCORE -> $LOADED)"

# 6. run subcommand: `luamake love run` starts the game; with the frame
# limit it exits cleanly (no input needed).
H2="$WORK/home-run"
mkdir -p "$H2"
( cd "$PROJ" && HOME="$H2" LOVE_NATIVE_AUTO_FRAMES=180 "$LUA" "$REPO/bin/luamake" love run ) \
  > "$WORK/love-run.log" 2>&1 || { cat "$WORK/love-run.log" >&2; fail "luamake love run failed"; }
RUNLOG=$(find "$H2" -name run.log | head -1)
[ -n "$RUNLOG" ] || fail "luamake love run wrote no state log"
grep -q "reason=frames" "$RUNLOG" || fail "luamake love run did not reach its frame limit"
echo "run: luamake love run exited cleanly after $(grep -o 'frames=[0-9]*' "$RUNLOG" | head -1)"

echo "LUA-MAKE-LOVE: init, check, build, diagnostic, incremental, package, run and packaged execution verified"
