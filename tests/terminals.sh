#!/bin/sh
# Real-terminal checks: the actual emulators, isolated.
#
#   sh tests/terminals.sh
#
# tmux runs headless. kitty and foot run inside their own Xvfb server
# (DISPLAY :99) - kitty directly, foot through a Weston X11 compositor - and
# are never opened on the user's desktop. Each section skips, with a reason,
# when its tool is missing. A terminal passes when the Studio UI really
# renders (its text is captured) and the process exits after Ctrl-Q; foot
# exposes no text capture, so its check is a real app loop that starts and
# restores the terminal.
set -u

here=$(cd "$(dirname "$0")" && pwd)
ROOT=$(dirname "$here")
LUA=${LUA:-}
if [ -z "$LUA" ]; then
  for candidate in lua lua5.5 lua5.4 lua5.3 lua5.2 lua5.1 luajit; do
    if command -v "$candidate" >/dev/null 2>&1; then LUA=$candidate; break; fi
  done
fi
if [ -z "$LUA" ]; then echo "no Lua interpreter found"; exit 1; fi

WORK=$(mktemp -d -p "${TMPDIR:-/tmp}" termlib-terminals.XXXXXX)
failures=0
pass() { echo "PASS $1"; }
fail() { echo "FAIL $1: $2"; failures=$((failures + 1)); }
skip() { echo "SKIP $1: $2"; }

XVFB_PID=""
KITTY_PID=""
WESTON_PID=""
SESSION=""
cleanup() {
  [ -n "$KITTY_PID" ] && kill "$KITTY_PID" 2>/dev/null
  [ -n "$WESTON_PID" ] && kill "$WESTON_PID" 2>/dev/null
  [ -n "$XVFB_PID" ] && kill "$XVFB_PID" 2>/dev/null
  [ -n "$SESSION" ] && tmux kill-session -t "$SESSION" 2>/dev/null
  rm -rf "$WORK"
}
trap cleanup EXIT INT TERM

# One isolated X server for kitty and foot (never the user's desktop).
# -displayfd picks a free display number, so a busy :99 can never make a
# client open on the user's own server; only the recorded pid is killed.
start_xvfb() {
  [ -n "$XVFB_PID" ] && return 0
  command -v Xvfb >/dev/null 2>&1 || return 1
  display_file=$WORK/display
  rm -f "$display_file"
  Xvfb -displayfd 3 -screen 0 1024x768x24 3>"$display_file" >"$WORK/xvfb.log" 2>&1 &
  XVFB_PID=$!
  for _ in $(seq 1 50); do
    [ -s "$display_file" ] && break
    sleep 0.1
  done
  number=$(cat "$display_file" 2>/dev/null)
  if [ -z "$number" ]; then
    kill "$XVFB_PID" 2>/dev/null
    XVFB_PID=""
    return 1
  fi
  DISPLAY=":$number"
  export DISPLAY
  return 0
}

# ---------------------------------------------------------------------------
# tmux: headless, text captured with capture-pane
# ---------------------------------------------------------------------------
if ! command -v tmux >/dev/null 2>&1; then
  skip tmux "tmux is not installed"
else
  SESSION=termlib-check-$$
  if ! tmux new-session -d -s "$SESSION" -x 100 -y 30 \
    "cd '$ROOT' && exec '$LUA' studio/main.lua"; then
    fail tmux "the session did not start"
  else
    # Wait for the UI instead of a fixed delay: a loaded CI runner starts
    # slower and a fixed sleep would fail for no product reason.
    ready=no
    for _ in $(seq 1 50); do
      if tmux capture-pane -p -t "$SESSION" 2>/dev/null | grep -q "TermLib Studio"; then
        ready=yes
        break
      fi
      sleep 0.3
    done
    if [ "$ready" = yes ]; then
      pass "tmux renders Studio"
    else
      fail tmux "the status line was not rendered"
    fi
    tmux send-keys -t "$SESSION" C-f
    sleep 1
    if tmux capture-pane -p -t "$SESSION" 2>/dev/null | grep -q "Global search"; then
      pass "tmux delivers keys (Ctrl-F opened the search)"
    else
      fail tmux "Ctrl-F did not open the search"
    fi
    tmux send-keys -t "$SESSION" Escape
    sleep 0.5
    tmux send-keys -t "$SESSION" C-q
    exited=no
    for _ in $(seq 1 50); do
      if ! tmux has-session -t "$SESSION" 2>/dev/null; then exited=yes; break; fi
      sleep 0.1
    done
    if [ "$exited" = yes ]; then
      pass "tmux exits cleanly on Ctrl-Q"
    else
      fail tmux "the session survived Ctrl-Q"
    fi
    tmux kill-session -t "$SESSION" 2>/dev/null
    SESSION=""
  fi
fi

# ---------------------------------------------------------------------------
# kitty: remote control, text captured with get-text
# ---------------------------------------------------------------------------
if ! command -v kitty >/dev/null 2>&1; then
  skip kitty "kitty is not installed"
elif ! start_xvfb; then
  skip kitty "Xvfb is not installed"
else
  SOCKET=$WORK/kitty.sock
  kitty --listen-on "unix:$SOCKET" -o allow_remote_control=yes \
    sh -c "cd '$ROOT' && exec '$LUA' studio/main.lua" >"$WORK/kitty.log" 2>&1 &
  KITTY_PID=$!
  for _ in $(seq 1 50); do [ -S "$SOCKET" ] && break; sleep 0.2; done
  sleep 2
  control() { kitty @ --to "unix:$SOCKET" "$@" 2>/dev/null; }
  ready=no
  for _ in $(seq 1 50); do
    if control get-text | grep -q "TermLib Studio"; then ready=yes; break; fi
    sleep 0.3
  done
  if [ "$ready" = yes ]; then
    pass "kitty renders Studio"
  else
    fail kitty "the status line was not rendered"
  fi
  control send-text "$(printf '\006')"
  sleep 1
  if control get-text | grep -q "Global search"; then
    pass "kitty delivers keys (Ctrl-F opened the search)"
  else
    fail kitty "Ctrl-F did not open the search"
  fi
  control send-text "$(printf '\021')"
  exited=no
  for _ in $(seq 1 50); do
    if ! kill -0 "$KITTY_PID" 2>/dev/null; then exited=yes; break; fi
    sleep 0.2
  done
  if [ "$exited" = yes ]; then
    pass "kitty exits cleanly on Ctrl-Q"
    KITTY_PID=""
  else
    fail kitty "kitty survived Ctrl-Q"
  fi
fi

# ---------------------------------------------------------------------------
# foot / Weston: start-and-exit smoke (foot exposes no text capture)
# ---------------------------------------------------------------------------
if ! command -v foot >/dev/null 2>&1 || ! command -v weston >/dev/null 2>&1; then
  skip foot "foot or weston is not installed"
elif ! start_xvfb; then
  skip foot "Xvfb is not installed"
else
  RUNTIME=$WORK/runtime
  mkdir -p "$RUNTIME"
  chmod 700 "$RUNTIME"
  XDG_RUNTIME_DIR=$RUNTIME weston --backend=x11-backend.so --width=800 --height=600 \
    --idle-time=0 >"$WORK/weston.log" 2>&1 &
  WESTON_PID=$!
  WAYLAND=""
  for _ in $(seq 1 50); do
    WAYLAND=$(ls "$RUNTIME" 2>/dev/null | grep -m1 '^wayland-[0-9]*$' || true)
    [ -n "$WAYLAND" ] && break
    sleep 0.2
  done
  if [ -z "$WAYLAND" ]; then
    fail foot "weston did not start ($(tail -1 "$WORK/weston.log"))"
  else
    # A real app loop that quits itself: alt-screen enter/leave, raw mode and
    # input polling all run inside foot, then the process exits with 0.
    if XDG_RUNTIME_DIR=$RUNTIME WAYLAND_DISPLAY=$WAYLAND timeout 30 foot -e \
      sh -c "cd '$ROOT' && LUA_PATH='src/?.lua;src/?/init.lua;;' '$LUA' -e 'local t=require(\"termlib\"); \
        local a=t.app{}; a:set_root(t.label(\"foot smoke\")); \
        a:after(300, function() a:quit() end); a:run()' 2>'$WORK/app.log'" \
      >"$WORK/foot.log" 2>&1; then
      pass "foot runs a TermLib app under Weston"
    else
      fail foot "foot exited with an error: $(tail -1 "$WORK/app.log" 2>/dev/null || tail -1 "$WORK/foot.log")"
    fi
  fi
  kill "$WESTON_PID" 2>/dev/null
  WESTON_PID=""
fi

echo
if [ "$failures" -eq 0 ]; then
  echo "terminals: all checks passed"
  exit 0
fi
echo "terminals: $failures check(s) failed"
exit 1
