#!/usr/bin/env bash
# Package a LOVE Native game as a self-contained macOS directory.
#
# usage:
#   package_love_native_macos.sh <love executable> <game dir> <out dir> \
#     [<licenses dir>] [<build library path (colon-separated)>]
#
# The package is a portable tree: love executable, lib/ with the engine
# dylib and every non-system dylib it needs (install names rewritten to
# @rpath so the directory runs from any path), game/ with the asset-only
# data, licenses/ and run.sh.  The architecture is the host's (the engine
# is built natively, never cross-compiled by LuaMake).
set -euo pipefail

BIN=${1:?love executable}
GAME=${2:?game directory}
OUT=${3:?output directory}
LICENSES=${4:-}
LIBDIRS=${5:-}

[ -x "$BIN" ] || { echo "package: not executable: $BIN" >&2; exit 1; }
[ -d "$GAME" ] || { echo "package: not a directory: $GAME" >&2; exit 1; }
command -v otool >/dev/null 2>&1 || { echo "package: otool not found (Xcode command line tools required)" >&2; exit 1; }
command -v install_name_tool >/dev/null 2>&1 || { echo "package: install_name_tool not found (Xcode command line tools required)" >&2; exit 1; }

rm -rf "$OUT"
mkdir -p "$OUT/game" "$OUT/lib"
cp "$BIN" "$OUT/love"
chmod u+w "$OUT/love"
cp -r "$GAME"/. "$OUT/game/"
if [ -n "$LICENSES" ] && [ -d "$LICENSES" ]; then cp -r "$LICENSES" "$OUT/licenses"; fi

is_system() {
  case "$1" in
    /usr/lib/*|/System/*|/Library/Frameworks/*) return 0 ;;
  esac
  return 1
}

# Search for a dylib by basename in the build library directories.
find_lib() {
  local base=$1 dir cand
  IFS=':' read -r -a _dirs <<< "$LIBDIRS"
  for dir in "${_dirs[@]}"; do
    [ -n "$dir" ] || continue
    cand="$dir/$base"
    if [ -f "$cand" ]; then echo "$cand"; return 0; fi
  done
  # Also look in the build tree next to the executable, if LIBDIRS omitted it.
  for dir in "${_dirs[@]}"; do
    [ -n "$dir" ] || continue
    cand=$(find "$dir" -maxdepth 3 -name "$base" -type f 2>/dev/null | head -1 || true)
    if [ -n "$cand" ] && [ -f "$cand" ]; then echo "$cand"; return 0; fi
  done
  return 1
}

copied="
"
already_copied() {
  case "$copied" in
    *"
$1
"*) return 0 ;;
  esac
  return 1
}
queue=("$OUT/love")
while [ "${#queue[@]}" -gt 0 ]; do
  file=${queue[0]}
  if [ "${#queue[@]}" -gt 1 ]; then
    queue=("${queue[@]:1}")
  else
    queue=()
  fi
  while IFS= read -r dep; do
    [ -n "$dep" ] || continue
    if is_system "$dep"; then continue; fi
    base=$(basename "$dep")
    if already_copied "$base"; then continue; fi
    case "$base" in
      libSystem*|libc.dylib|libobjc*|libresolv*|libdyld*|libm.dylib) continue ;;
    esac
    src=""
    if [ -f "$dep" ] && ! is_system "$dep"; then
      src="$dep"
    else
      if src=$(find_lib "$base"); then :; else src=""; fi
    fi
    if [ -z "$src" ]; then
      echo "warning: dependency $dep ($base) not found in build tree; it stays a system path" >&2
      continue
    fi
    copied="$copied$base
"
    cp -L "$src" "$OUT/lib/$base"
    chmod u+w "$OUT/lib/$base"
    queue+=("$OUT/lib/$base")
  done < <(otool -L "$file" 2>/dev/null | tail -n +2 | awk '{print $1}')
done

# Rewrite install names and add an rpath so the package resolves its own
# libraries from any directory (no build-tree reference remains).
for lib in "$OUT"/lib/*; do
  [ -f "$lib" ] || continue
  install_name_tool -id "@rpath/$(basename "$lib")" "$lib" 2>/dev/null || true
  install_name_tool -add_rpath "@loader_path" "$lib" 2>/dev/null || true
done
rewrite_deps() {
  local target=$1 dep base
  while IFS= read -r dep; do
    [ -n "$dep" ] || continue
    is_system "$dep" && continue
    base=$(basename "$dep")
    if [ -f "$OUT/lib/$base" ]; then
      install_name_tool -change "$dep" "@rpath/$base" "$target" 2>/dev/null || true
    fi
  done < <(otool -L "$target" 2>/dev/null | tail -n +2 | awk '{print $1}')
}
rewrite_deps "$OUT/love"
install_name_tool -add_rpath "@executable_path/lib" "$OUT/love" 2>/dev/null || true
for lib in "$OUT"/lib/*; do
  [ -f "$lib" ] || continue
  rewrite_deps "$lib"
done

cat > "$OUT/run.sh" <<'EOF'
#!/bin/sh
# Portable launcher: the bundled libraries come first; macOS system
# frameworks stay on the machine.
HERE=$(cd "$(dirname "$0")" && pwd)
DYLD_LIBRARY_PATH="$HERE/lib:$HERE:${DYLD_LIBRARY_PATH:-}"
export DYLD_LIBRARY_PATH
exec "$HERE/love" "$HERE/game" "$@"
EOF
chmod +x "$OUT/run.sh"

echo "package: $(find "$OUT" -type f | wc -l) files, $(du -sh "$OUT" | cut -f1) at $OUT"
