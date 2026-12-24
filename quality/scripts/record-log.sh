#!/bin/sh
# Record a focused campaign step's full log and exit code without aborting
# the job, so evidence is kept for every executed check.
# usage: record-log.sh NAME COMMAND [ARGS...]
set -u
name=$1
shift
reports=${CI_REPORTS:?CI_REPORTS is required}
log="$reports/$name.log"
"$@" > "$log" 2>&1
rc=$?
printf '%d\n' "$rc" > "$reports/$name.status"
printf '== %s (exit %s) ==\n' "$name" "$rc"
tail -n 80 "$log" || true
exit 0
