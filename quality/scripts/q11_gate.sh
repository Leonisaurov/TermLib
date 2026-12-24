#!/bin/sh
# Q11 gate: every recorded focused step must exist and exit 0.
# usage: q11_gate.sh REPORTS_DIR STEP_NAME...
set -u
reports=${1:?reports dir required}
shift
fail=0
[ -d "$reports" ] || { echo "BLOCK missing reports directory: $reports"; exit 1; }
for name in "$@"; do
  file="$reports/$name.status"
  if [ ! -f "$file" ]; then
    echo "BLOCK missing status: $name"
    fail=$((fail + 1))
    continue
  fi
  code=$(tr -dc '0-9' < "$file")
  if [ -z "$code" ] || [ "$code" != "0" ]; then
    echo "BLOCK $name exit ${code:-unknown}"
    fail=$((fail + 1))
  else
    echo "PASS  $name"
  fi
done
if [ "$fail" -ne 0 ]; then
  echo "Q11 BLOCKED: $fail failure(s)"
  exit 1
fi
echo "Q11 CHECKS PASSED"
