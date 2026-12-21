#!/bin/sh
# Materialize a read-only source snapshot of this repository at REF into DIR.
#
# The lab never audits another agent's working tree: only published commits
# from the object database are materialized (git archive), so uncommitted
# edits in ../TermLib-luanc or the integration worktree cannot leak in.
#
# usage: quality/scripts/setup.sh [REF] [DIR]
#   REF  any git revision of this repository (default: HEAD of this worktree)
#   DIR  destination (default: quality/.work/luanc, gitignored)
#
# Environment for the harness:
#   LUANC_ROOT=<DIR>  point the lab at this snapshot
set -eu

here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repo=$(CDPATH= cd -- "$here/../.." && pwd)
ref=${1:-HEAD}
dir=${2:-"$here/../.work/luanc"}

commit=$(git -C "$repo" rev-parse --verify "$ref^{commit}")
mkdir -p "$dir"
git -C "$repo" archive --format=tar "$commit" | tar -xf - -C "$dir"
printf '%s\n' "$commit" > "$dir/.quality-ref"
printf 'materialized %s into %s\n' "$commit" "$dir"
