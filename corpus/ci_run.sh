#!/bin/sh
# One shard of the pinned external corpus, for GitHub Actions.
#
#   SHARD=1 SHARDS=4 sh corpus/ci_run.sh
#
# Environment:
#   MANIFEST        manifest module to read (default corpus/g9_manifest.lua)
#   REQUIRE_BUILDS  calibration gate: fail when fewer projects really built
#                   with the reference Xmake (default 0)
#
# Every project of the manifest is assigned to a shard by its position, cloned
# at its pinned commit, and handed to corpus/external_runner.lua, which builds
# an independent copy with the reference Xmake and another with luamake.
# Nothing is dropped: a project whose clone fails is still reported by the
# runner as missing. A clone whose HEAD is not the pinned commit is never
# silently accepted as if it were.
set -u

SHARD=${SHARD:-1}
SHARDS=${SHARDS:-1}
MAX_PROJECTS=${MAX_PROJECTS:-0}
ONLY=${ONLY:-}
MANIFEST=${MANIFEST:-corpus/g9_manifest.lua}
REQUIRE_BUILDS=${REQUIRE_BUILDS:-0}
export MANIFEST

ROOT=$(pwd)
# The script must run from a real checkout of this repository: without these
# every path below is meaningless.
if [ ! -f "$ROOT/xmake.lua" ] || ! git -C "$ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  echo "ci_run: $ROOT is not a TermLib git checkout" >&2
  exit 2
fi

if [ "$SHARD" -gt "$SHARDS" ]; then
  echo "shard $SHARD/$SHARDS: not used"
  exit 0
fi

CLONES=$ROOT/build/corpus/external-g5
LOGS=$ROOT/build/corpus/logs
ENTRIES=build/corpus/g9_entries_shard$SHARD.lua
mkdir -p "$CLONES" "$LOGS" build/corpus
: > "$LOGS/clone-errors.log"

# The reference Xmake must exist before any project is attempted: a campaign
# without it would only produce meaningless failures.
XMAKE_BIN=${XMAKE_BIN:-$ROOT/build/xmake-ref/xmake-bundle-v3.1.3.linux.x86_64}
export XMAKE_BIN
if [ ! -x "$XMAKE_BIN" ]; then
  echo "ci_run: reference Xmake not executable: $XMAKE_BIN" >&2
  exit 2
fi

# The manifest as TSV, read by plain shell.
lua -e '
local manifest = os.getenv("MANIFEST")
local entries = dofile(manifest)
for _, e in ipairs(entries) do
  print(e.name .. "\t" .. (e.repo or "") .. "\t" .. (e.commit or ""))
end' > build/corpus/g9-manifest.tsv
if [ $? -ne 0 ]; then
  echo "ci_run: cannot read manifest $MANIFEST" >&2
  exit 2
fi

{
  echo "return {"
  index=0
  selected=0
  while IFS="$(printf '\t')" read -r name repo commit; do
    [ -n "$name" ] || continue
    index=$((index + 1))
    [ $(( (index - 1) % SHARDS )) -eq $((SHARD - 1)) ] || continue
    if [ -n "$ONLY" ]; then
      # ONLY accepts comma-separated substrings so one dispatch can re-run a
      # handful of projects (e.g. ONLY=lightusd,llaisys).
      matched=0
      old_ifs=$IFS
      IFS=,
      for want in $ONLY; do
        case $name in *"$want"*) matched=1 ;; esac
      done
      IFS=$old_ifs
      [ "$matched" -eq 1 ] || continue
    fi
    if [ "$MAX_PROJECTS" -gt 0 ] && [ "$selected" -ge "$MAX_PROJECTS" ]; then
      continue
    fi
    selected=$((selected + 1))
    dir=$CLONES/$name
    clone_error=
    if [ "${DRY_RUN:-0}" = 1 ]; then
      printf '  { project = "%s", name = "%s", repo = "%s", commit = "%s", dir = "%s" },\n' \
        "$name" "$name" "$repo" "$commit" "$dir"
      continue
    fi
    if [ ! -d "$dir/.git" ]; then
      rm -rf "$dir"
      mkdir -p "$dir"
      git -C "$dir" init -q || true
      git -C "$dir" remote add origin "$repo"
      checked_out=0
      if [ -n "$commit" ]; then
        if git -C "$dir" fetch -q --depth 1 origin "$commit"; then
          git -C "$dir" checkout -q "$commit" && checked_out=1
        elif git -C "$dir" fetch -q origin && git -C "$dir" cat-file -e "$commit^{commit}"; then
          # Shallow fetches of an arbitrary commit are not always allowed.
          git -C "$dir" checkout -q "$commit" && checked_out=1
        fi
      elif git -C "$dir" fetch -q --depth 1 origin; then
        git -C "$dir" checkout -q FETCH_HEAD && checked_out=1
      fi
      if [ "$checked_out" -ne 1 ]; then
        # Never fall back to HEAD: an unpinned build would be attributed to
        # the pinned commit. The runner reports the project as missing.
        clone_error="clone failed: $name ($repo) commit ${commit:-<none>}"
        echo "$clone_error" >> "$LOGS/clone-errors.log"
        rm -rf "$dir"
      fi
    fi
    head=
    if [ -d "$dir/.git" ]; then
      head=$(git -C "$dir" rev-parse HEAD 2>/dev/null || true)
      if [ -n "$commit" ] && [ "$head" != "$commit" ]; then
        echo "checkout mismatch: $name expected $commit got ${head:-none}" >> "$LOGS/clone-errors.log"
        clone_error="checkout mismatch: expected $commit got ${head:-none}"
      fi
    fi
    extra=
    if [ -n "$clone_error" ]; then extra=", clone_error = \"$clone_error\""; fi
    printf '  { project = "%s", name = "%s", repo = "%s", commit = "%s", dir = "%s"%s },\n' \
      "$name" "$name" "$repo" "${commit:-$head}" "$dir" "$extra"
  done < build/corpus/g9-manifest.tsv
  echo "}"
} > "$ENTRIES"

echo "shard $SHARD/$SHARDS entries:"
grep -c 'name =' "$ENTRIES" || true

if [ "${DRY_RUN:-0}" = 1 ]; then
  echo "(dry run: nothing cloned or built)"
  exit 0
fi

LOG=$ROOT/build/corpus/ci-shard-$SHARD.log
CORPUS_LOG_DIR=$LOGS \
XMAKE_BIN=$XMAKE_BIN XMAKE_HOME=${XMAKE_HOME:-} XMAKE_LIBS=${XMAKE_LIBS:-} \
XMAKE_CONFIGURE_TIMEOUT=${XMAKE_CONFIGURE_TIMEOUT:-180} \
XMAKE_BUILD_TIMEOUT=${XMAKE_BUILD_TIMEOUT:-300} \
LUAMAKE_TIMEOUT=${LUAMAKE_TIMEOUT:-900} \
LUAMAKE_XMAKE_REPO=${LUAMAKE_XMAKE_REPO:-} \
LUAMAKE_PREFER_SYSTEM=${LUAMAKE_PREFER_SYSTEM:-} \
LUAMAKE_PACKAGE_CACHE=${LUAMAKE_PACKAGE_CACHE:-} \
lua corpus/external_runner.lua --entries "build.corpus.g9_entries_shard$SHARD" \
  --require-builds "$REQUIRE_BUILDS" > "$LOG" 2>&1
status=$?

# tee would hide the runner's exit code: print the log, then propagate.
cat "$LOG"

if [ $status -ne 0 ]; then
  echo "ci_run: the runner failed with exit $status" >&2
  exit $status
fi

if [ ! -f "$ROOT/build/corpus/g5/results.lua" ]; then
  echo "ci_run: the runner produced no results" >&2
  exit 1
fi
cp "$ROOT/build/corpus/g5/results.lua" "$ROOT/build/corpus/ci-results-shard-$SHARD.lua"

# Calibration gate, belt and braces: the runner enforces --require-builds,
# and here the published results are re-read independently.
if [ "$REQUIRE_BUILDS" -gt 0 ]; then
  built=$(lua -e '
package.path = "'$ROOT'/?.lua;" .. package.path
local harness = require("corpus.harness")
local summary = harness.summarize(dofile("build/corpus/g5/results.lua"))
print(summary.xmake_buildable)' 2>/dev/null || echo 0)
  if [ "${built:-0}" -lt "$REQUIRE_BUILDS" ]; then
    echo "ci_run: calibration failed: $built Xmake-buildable project(s), required $REQUIRE_BUILDS" >&2
    exit 3
  fi
  echo "ci_run: calibration ok: $built Xmake-buildable project(s)"
fi
