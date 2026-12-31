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
  xdotool keydown --clearmodifiers space
  sleep 0.2
  xdotool keyup space
  wait "$app_pid"
' sh "$log" "$exe"
cat "$log"
grep -Eq '^RAYLIB_FRAME_INPUT=ok frames=[1-9][0-9]*$' "$log"
