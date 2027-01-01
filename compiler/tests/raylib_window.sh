#!/bin/sh
set -eu

exe=${1:?usage: raylib_window.sh /path/to/compiled-executable}
log=${2:-/tmp/luanc-raylib-window.log}
command -v xvfb-run >/dev/null
command -v xdotool >/dev/null
trap 'rc=$?; if [ "$rc" -ne 0 ] && [ -f "$log" ]; then cat "$log"; fi; exit "$rc"' EXIT

xvfb-run -a sh -c '
  set -eu
  log=$1
  exe=$2
  export LIBGL_ALWAYS_SOFTWARE=1
  "$exe" >"$log" 2>&1 &
  app_pid=$!
  win=$(timeout 15s xdotool search --sync --onlyvisible --name "^LuaNC Raylib Bridge$")
  xdotool windowfocus --sync "$win"
  focus=$(xdotool getwindowfocus)
  test "$focus" = "$win"
  ready=0
  elapsed=0
  while [ "$elapsed" -lt 500 ]; do
    if grep -Fxq RAYLIB_WINDOW_READY=1 "$log"; then ready=1; break; fi
    sleep 0.02
    elapsed=$((elapsed + 1))
  done
  test "$ready" -eq 1
  xdotool keydown --clearmodifiers space
  sleep 0.12
  xdotool keyup space
  xdotool key --clearmodifiers --repeat 60 --delay 40 space
  wait "$app_pid"
' sh "$log" "$exe"
cat "$log"
grep -Eq '^RAYLIB_FRAME_INPUT=ok frames=[1-9][0-9]* key_down=true$' "$log"
