#!/bin/sh
# Record the exit code of a campaign step without aborting the job, so the
# acceptance gate can decide from evidence instead of from step order.
#
# usage: quality/scripts/record.sh NAME COMMAND [ARGS...]
# writes $CI_REPORTS/NAME.status (the exit code) and always exits 0.
set -u
name=$1
shift
reports=${CI_REPORTS:?CI_REPORTS is required}
"$@"
rc=$?
printf '%d\n' "$rc" > "$reports/$name.status"
exit 0
