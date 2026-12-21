#!/usr/bin/env bash
# Assemble a LOVE Native distribution.
#
# Three modalities, in growing order of self-containment:
#   system    the executable and the game data; every library comes from the
#             operating system (the normal Linux package shape)
#   portable  the same plus every non-glibc shared library the executable
#             needs, with a launcher that sets LD_LIBRARY_PATH: the directory
#             runs on another machine with the same architecture and glibc
#
# (A third modality, the maximum reasonable static link, is a build option,
# not a packaging one: it is documented in compiler/interop/PACKAGING.md with
# what the platform allows and what it does not.)
#
# usage:
#   package_love_native.sh <system|portable> <love executable> <game dir> <out dir> [licenses dir]
#
# The optional licenses directory (the license texts of the engine and of the
# bundled libraries, plus LGPL notices) is copied into the package root.
#
# The game directory is the asset-only tree the game reads through
# love.filesystem (no Lua source: the game code is inside the executable).
set -euo pipefail

MODE=${1:?system or portable}
BIN=${2:?love executable}
GAME=${3:?game directory}
OUT=${4:?output directory}
LICENSES=${5:-}

case "$MODE" in system|portable) ;; *) echo "unknown mode $MODE" >&2; exit 1 ;; esac
[ -x "$BIN" ] || { echo "not executable: $BIN" >&2; exit 1; }
[ -d "$GAME" ] || { echo "not a directory: $GAME" >&2; exit 1; }

rm -rf "$OUT"
mkdir -p "$OUT/game"
cp "$BIN" "$OUT/love"
# A distribution must not point back at the build tree.  CMake writes a
# RUNPATH with the build directory; the package carries its own libraries.
if command -v patchelf > /dev/null 2>&1; then
  patchelf --remove-rpath "$OUT/love"
else
  echo "warning: patchelf is not installed: the build-tree RUNPATH stays in the package" >&2
fi
cp -r "$GAME"/. "$OUT/game/"
if [ -n "$LICENSES" ] && [ -d "$LICENSES" ]; then cp -r "$LICENSES" "$OUT/licenses"; fi
# The engine library lives next to the executable in the build tree; a
# distribution always carries it (it is the game's own engine, not a system
# library).
LIBDIRS=$(ldd "$BIN" | awk '/=>/ && $1 ~ /love/ {print $3}' | xargs -r -n1 dirname | sort -u)
ENGINE=""
for d in $LIBDIRS; do
  for f in "$d"/libliblove.so*; do [ -e "$f" ] && ENGINE=$f; done
done
if [ -z "$ENGINE" ]; then
  echo "the engine library (libliblove) is not among the executable's dependencies" >&2
  exit 1
fi
cp -L "$ENGINE" "$OUT/"
[ "$MODE" = system ] && exit 0

# Portable: every dependency except the C runtime/loader and the graphics
# stack (Mesa/GL/EGL, the DRM and GBM glue), which must match the target
# machine's driver and is loaded at run time anyway.
mkdir -p "$OUT/lib"
ldd "$BIN" | awk '/=>/ {print $1, $3}' | while read -r name path; do
  case "$name" in
    libc.so*|libm.so*|libpthread.so*|libdl.so*|librt.so*|ld-linux*) continue ;;
    libliblove.so*) continue ;; # the engine is shipped at the package root
    # The graphics stack belongs to the machine (driver matching).
    libGL.so*|libGLX*|libGLdispatch*|libOpenGL.so*|libEGL.so*|libglapi*|libdrm*|libgbm*) continue ;;
  esac
  [ -f "$path" ] || continue
  cp -L "$path" "$OUT/lib/"
done
cat > "$OUT/run.sh" <<'EOF'
#!/bin/sh
# Portable launcher: the bundled libraries come first, the system keeps the C
# runtime and the drivers.
HERE=$(cd "$(dirname "$0")" && pwd)
LD_LIBRARY_PATH="$HERE/lib:$HERE:${LD_LIBRARY_PATH:-}"
export LD_LIBRARY_PATH
exec "$HERE/love" "$HERE/game" "$@"
EOF
chmod +x "$OUT/run.sh"
