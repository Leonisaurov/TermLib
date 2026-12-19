#!/bin/sh
# One shard of the pinned external corpus, for GitHub Actions.
#
#   SHARD=1 SHARDS=4 sh corpus/ci_run.sh
#
# Every project in corpus/g9_manifest.lua is assigned to a shard by its
# position, cloned at its pinned commit, and handed to
# corpus/external_runner.lua, which builds an independent copy with the
# reference Xmake and another with luamake. Nothing is dropped: a project
# whose clone fails is still reported by the runner as missing.
set -u

SHARD=${SHARD:-1}
SHARDS=${SHARDS:-1}
MAX_PROJECTS=${MAX_PROJECTS:-0}
ONLY=${ONLY:-}

ROOT=$(pwd)
CLONES=$ROOT/build/corpus/external-g5
LOGS=$ROOT/build/corpus/logs
ENTRIES=build/corpus/g9_entries_shard$SHARD.lua
mkdir -p "$CLONES" "$LOGS" build/corpus

# The manifest as TSV, read by plain shell.
lua -e '
local entries = dofile("corpus/g9_manifest.lua")
for _, e in ipairs(entries) do
  print(e.name .. "\t" .. e.repo .. "\t" .. (e.commit or ""))
end' > build/corpus/g9-manifest.tsv

{
  echo "return {"
  index=0
  selected=0
  while IFS="$(printf '\t')" read -r name repo commit; do
    [ -n "$name" ] || continue
    index=$((index + 1))
    [ $(( (index - 1) % SHARDS )) -eq $((SHARD - 1)) ] || continue
    if [ -n "$ONLY" ]; then
      case $name in *"$ONLY"*) ;; *) continue ;; esac
    fi
    if [ "$MAX_PROJECTS" -gt 0 ] && [ "$selected" -ge "$MAX_PROJECTS" ]; then
      continue
    fi
    selected=$((selected + 1))
    dir=$CLONES/$name
    if [ "${DRY_RUN:-0}" = 1 ]; then
      printf '  { project = "%s", name = "%s", repo = "%s", commit = "%s", dir = "%s" },\n' \
        "$name" "$name" "$repo" "$commit" "$dir"
      continue
    fi
    if [ ! -d "$dir/.git" ]; then
      rm -rf "$dir"
      mkdir -p "$dir"
      git -C "$dir" init -q
      git -C "$dir" remote add origin "$repo"
      if [ -n "$commit" ] && git -C "$dir" fetch -q --depth 1 origin "$commit" 2>/dev/null; then
        git -C "$dir" checkout -q FETCH_HEAD
      elif ! git -C "$dir" fetch -q --depth 1 origin 2>/dev/null; then
        echo "clone failed: $name ($repo)" >> "$LOGS/clone-errors.log"
      else
        git -C "$dir" checkout -q FETCH_HEAD
        [ -z "$commit" ] || echo "pinned commit unavailable, HEAD used: $name" >> "$LOGS/clone-errors.log"
      fi
    fi
    resolved=$(git -C "$dir" rev-parse HEAD 2>/dev/null || true)
    printf '  { project = "%s", name = "%s", repo = "%s", commit = "%s", dir = "%s" },\n' \
      "$name" "$name" "$repo" "${resolved:-$commit}" "$dir"
  done < build/corpus/g9-manifest.tsv
  echo "}"
} > "$ENTRIES"

echo "shard $SHARD/$SHARDS entries:"
grep -c 'name =' "$ENTRIES" || true

if [ "${DRY_RUN:-0}" = 1 ]; then
  echo "(dry run: nothing cloned or built)"
  exit 0
fi

CORPUS_LOG_DIR=$LOGS \
XMAKE_BIN=${XMAKE_BIN:-} XMAKE_HOME=${XMAKE_HOME:-} XMAKE_LIBS=${XMAKE_LIBS:-} \
XMAKE_CONFIGURE_TIMEOUT=${XMAKE_CONFIGURE_TIMEOUT:-180} \
XMAKE_BUILD_TIMEOUT=${XMAKE_BUILD_TIMEOUT:-300} \
LUAMAKE_TIMEOUT=${LUAMAKE_TIMEOUT:-900} \
LUAMAKE_XMAKE_REPO=${LUAMAKE_XMAKE_REPO:-} \
LUAMAKE_PREFER_SYSTEM=${LUAMAKE_PREFER_SYSTEM:-} \
LUAMAKE_PACKAGE_CACHE=${LUAMAKE_PACKAGE_CACHE:-} \
lua corpus/external_runner.lua --entries "build.corpus.g9_entries_shard$SHARD" \
  2>&1 | tee "$ROOT/build/corpus/ci-shard-$SHARD.log"

cp "$ROOT/build/corpus/g5/results.lua" "$ROOT/build/corpus/ci-results-shard-$SHARD.lua" 2>/dev/null || true
