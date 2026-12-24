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

# Directories that supplied a library already copied (Homebrew puts
# transitive dependencies in the same lib dir as the direct one).
EXTRA_DIRS=""
add_extra_dir() {
  local dir=$1
  [ -n "$dir" ] && [ -d "$dir" ] || return 0
  case ":$EXTRA_DIRS:" in
    *":$dir:"*) ;;
    *) EXTRA_DIRS="$EXTRA_DIRS${EXTRA_DIRS:+:}$dir" ;;
  esac
}

# Search for a dylib by basename in the build library directories, the
# directories of libraries already found, and the host package prefixes
# (Homebrew's brotlidec references libbrotlicommon through @rpath, and the
# common library is not linked directly by the engine).
find_lib() {
  local base=$1 dir cand
  local _dirs=()
  local _old_ifs=$IFS
  IFS=':'
  for dir in $LIBDIRS:$EXTRA_DIRS:/opt/homebrew/lib:/usr/local/lib; do
    [ -n "$dir" ] && _dirs+=("$dir")
  done
  IFS=$_old_ifs
  for dir in /opt/homebrew/opt/*/lib /usr/local/opt/*/lib; do
    [ -d "$dir" ] && _dirs+=("$dir")
  done
  for dir in "${_dirs[@]}"; do
    cand="$dir/$base"
    if [ -f "$cand" ]; then echo "$cand"; return 0; fi
  done
  # Also look deeper in the build tree (and keg dirs) as a fallback.
  for dir in "${_dirs[@]}"; do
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
    add_extra_dir "$(dirname "$src")"
    case "$dep" in /*) add_extra_dir "$(dirname "$dep")" ;; esac
    copied="$copied$base
"
    cp -L "$src" "$OUT/lib/$base"
    chmod u+w "$OUT/lib/$base"
    queue+=("$OUT/lib/$base")
    # Homebrew's sdl2 is now sdl2-compat, which dlopens libSDL3.dylib
    # relative to itself (@loader_path/libSDL3.dylib) instead of linking
    # it, so otool -L never reveals it. Bundle SDL3 next to libSDL2 and
    # queue it so its own dependencies are copied and rewritten too.
    case "$base" in
      libSDL2-2.0.0.dylib|libSDL2.dylib)
        if ! already_copied libSDL3.dylib; then
          sdl3=""
          sdl3=$(find_lib libSDL3.dylib || find_lib libSDL3.0.dylib || true)
          if [ -n "$sdl3" ] && [ -f "$sdl3" ]; then
            add_extra_dir "$(dirname "$sdl3")"
            copied="$copied
libSDL3.dylib
"
            cp -L "$sdl3" "$OUT/lib/libSDL3.dylib"
            chmod u+w "$OUT/lib/libSDL3.dylib"
            queue+=("$OUT/lib/libSDL3.dylib")
          fi
        fi
        ;;
    esac
  done < <(otool -L "$file" 2>/dev/null | tail -n +2 | awk '{print $1}')
done

# sdl2-compat cannot start without SDL3; refuse a package that would show
# an error dialog at run time instead of failing here.
if [ -f "$OUT/lib/libSDL2-2.0.0.dylib" ] \
   && grep -a -q 'libSDL3.dylib' "$OUT/lib/libSDL2-2.0.0.dylib" \
   && [ ! -f "$OUT/lib/libSDL3.dylib" ]; then
  echo "package: sdl2-compat requires libSDL3.dylib but it was not found" >&2
  exit 1
fi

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

# install_name_tool invalidates the linker's ad-hoc signature; Apple Silicon
# requires every loaded Mach-O to carry a valid signature, so re-sign the
# rewritten executable and dylibs ad hoc.
if command -v codesign >/dev/null 2>&1; then
  for f in "$OUT/love" "$OUT"/lib/*; do
    [ -f "$f" ] || continue
    if ! codesign --force --sign - "$f" >/dev/null 2>&1; then
      echo "package: ad-hoc codesign failed for $f" >&2
      exit 1
    fi
  done
fi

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
