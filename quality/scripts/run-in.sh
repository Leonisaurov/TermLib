#!/bin/sh
# Run a command inside an arbitrary materialized tree.
#
# usage: quality/scripts/run-in.sh DIR COMMAND [ARGS...]
set -eu
dir=$1
shift
cd "$dir"
exec "$@"
