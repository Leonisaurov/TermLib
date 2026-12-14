#!/bin/sh
# Create a restorable checkpoint: a source-only archive, its per-file SHA-256
# manifest and the archive checksum.
#
#   tools/checkpoint.sh [name]        (default: termlib-checkpoint)
#
# Excludes VCS data, build outputs, caches, nested checkpoints and Python
# bytecode. The archive itself is local-only; the manifest and the .sha256
# file are tracked. Restore with:
#
#   mkdir -p /path/to/restore
#   tar -xzf checkpoints/<name>.tar.gz -C /path/to/restore
#   cd /path/to/restore && lua5.5 tests/run.lua
#
# The script is ordinary tooling (POSIX shell + tar + sha256sum); the products
# themselves stay pure Lua.
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
name=${1:-termlib-checkpoint}
out="$root/checkpoints/$name.tar.gz"
mkdir -p "$root/checkpoints"
cd "$root"

tar --exclude=.git --exclude=build --exclude=checkpoints --exclude=.luamake \
    --exclude=.xmake --exclude='*.tar.gz' --exclude='*.pyc' --exclude=__pycache__ \
    -czf "$out" .

listing=$(mktemp)
manifest="$root/checkpoints/$name.manifest"
tar -tzf "$out" | grep -v '/$' | sed 's|^\./||' | sort > "$listing"
: > "$manifest"
while IFS= read -r file; do
  hash=$(tar -xzOf "$out" "./$file" | sha256sum | cut -d' ' -f1)
  printf '%s  ./%s\n' "$hash" "$file" >> "$manifest"
done < "$listing"
rm -f "$listing"

sha256sum "$out" > "$out.sha256"
echo "checkpoint: $out"
echo "  files:  $(wc -l < "$manifest")"
echo "  sha256: $(cut -d' ' -f1 "$out.sha256")"
