#!/bin/sh
# Automated validation package for a real Termux device.
#
# On the device (Termux, Android):
#   pkg install lua clang make git tar python
#   cp -R <this repository> ~/TermLib && cd ~/TermLib
#   sh tools/termux-validate.sh
#
# It runs the environment probe, the full test suite, the PTY scenarios and
# the document/editor fuzz campaigns, and stores every log plus a manifest
# with SHA-256 hashes under build/termux-evidence/<timestamp>/.
# Nothing is installed or modified by this script itself.
#
# On a non-Termux host it refuses unless --force is given (the logs are then
# labelled as a host diagnostic, never as Termux evidence).

set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT" || exit 1

FORCE=0
[ "${1:-}" = "--force" ] && FORCE=1

TERMUX=0
case "${PREFIX:-}" in
  *com.termux*) TERMUX=1 ;;
esac
if [ "$TERMUX" -ne 1 ] && [ "$FORCE" -ne 1 ]; then
  echo "This is not Termux (PREFIX=${PREFIX:-unset})."
  echo "Run it on a Termux device, or pass --force to collect a host diagnostic."
  exit 2
fi

STAMP=$(date +%Y%m%d-%H%M%S)
if [ "$TERMUX" -eq 1 ]; then
  EVIDENCE="$ROOT/build/termux-evidence/$STAMP"
else
  EVIDENCE="$ROOT/build/termux-evidence/$STAMP-host-diagnostic"
fi
mkdir -p "$EVIDENCE"

# Interpreter: an explicit LUA wins, then the usual names. Termux installs
# "lua5.4" without a "lua" alias, so the name is never assumed.
if [ -z "${LUA:-}" ]; then
  for candidate in lua lua5.5 lua5.4 lua5.3 lua5.2 lua5.1 luajit; do
    if command -v "$candidate" >/dev/null 2>&1; then LUA=$candidate; break; fi
  done
fi
if [ -z "${LUA:-}" ]; then
  echo "No Lua interpreter found (install Lua or set LUA)." >&2
  exit 127
fi

run() {
  name=$1
  shift
  echo "== $name: $*"
  # shellcheck disable=SC2068
  "$@" >"$EVIDENCE/$name.log" 2>&1
  code=$?
  echo "   exit $code (log: $EVIDENCE/$name.log)"
  echo "$name exit=$code" >>"$EVIDENCE/summary.txt"
}

{
  echo "date: $(date)"
  echo "pwd: $ROOT"
  echo "termux: $TERMUX"
  echo "prefix: ${PREFIX:-unset}"
  echo "home: ${HOME:-unset}"
  echo "tmpdir: ${TMPDIR:-unset}"
  echo "interpreter: $("$LUA" -v 2>&1)"
  echo "uname: $(uname -a)"
} >"$EVIDENCE/environment.txt"

run termux-check "$LUA" tools/termux-check.lua
run test-suite "$LUA" tests/run.lua
if command -v python3 >/dev/null 2>&1; then
  run pty-scenarios python3 tests/pty_test.py
else
  echo "pty-scenarios skipped (python3 not installed)" >>"$EVIDENCE/summary.txt"
fi
run document-fuzz "$LUA" tests/fuzz_document.lua 25 500
run editor-fuzz "$LUA" tests/fuzz_editor.lua 25 300
run stress-paths "$LUA" tests/stress_paths.lua 6

# Manifest with hashes, when the platform provides sha256sum.
if command -v sha256sum >/dev/null 2>&1; then
  (cd "$EVIDENCE" && sha256sum ./*.log ./*.txt >SHA256SUMS 2>/dev/null)
fi

echo
echo "Evidence collected in $EVIDENCE"
cat "$EVIDENCE/summary.txt"
