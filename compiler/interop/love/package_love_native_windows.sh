#!/usr/bin/env bash
# Package a LOVE Native game as a Windows x86-64 distribution directory.
#
# usage:
#   package_love_native_windows.sh <love.exe> <build-dir> <game-dir> <out-dir> \
#     <aot-meta.txt> <love-src> [<driver-extra-dir>]
#
# The package is self-contained except for the Windows system libraries and
# the graphics/audio drivers, which belong to the machine (the same rule as
# the Linux package, PACKAGING.md): love.exe, the engine DLL, every MinGW
# DLL the executable needs, the game's data files (never Lua source), the
# license texts and a manifest with sizes and SHA-256 of every file.
#
# <aot-meta.txt> is the output of `love_aot.lua --print-meta` (the identity
# and the compiled modules).  <love-src> provides the engine's license.
# <driver-extra-dir>, when given, receives the Mesa software OpenGL driver
# for the CI run - it is never part of the distribution.
set -euo pipefail
# A silent exit is useless in CI: say where it stopped.
trap 'echo "package: failed at line $LINENO: $BASH_COMMAND" >&2' ERR

EXE=${1:?love executable}
BUILD=${2:?build directory}
GAME=${3:?game data directory}
OUT=${4:?output directory}
META=${5:?aot meta file}
LOVE_SRC=${6:?love source directory}
DRIVER_EXTRA=${7:-}

MINGW=${MINGW_PREFIX:-/mingw64}
HERE=$(cd "$(dirname "$0")" && pwd)

[ -f "$EXE" ] || { echo "package: no executable at $EXE" >&2; exit 1; }
[ -f "$META" ] || { echo "package: no AOT meta at $META" >&2; exit 1; }

rm -rf "$OUT"
mkdir -p "$OUT/game" "$OUT/licenses"

cp "$EXE" "$OUT/love.exe"

# Every DLL the executable (transitively) imports, from the build tree or the
# MinGW prefix.  System DLLs are not in the prefix, so they are not copied;
# opengl32 is excluded even when Mesa provides it: a shipped package must use
# the machine's driver, not force a software renderer.
declare -A seen=()
declare -A packages=()
copy_deps() {
  local file=$1 name path pkg
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    case "${name,,}" in
      opengl32.dll) continue ;;
    esac
    [ -n "${seen[$name]:-}" ] && continue
    seen[$name]=1
    path=""
    if [ -f "$BUILD/$name" ]; then
      path="$BUILD/$name"
    else
      path=$(find "$BUILD" -type f -name "$name" -not -path "*/CMakeFiles/*" -not -path "*/dist/*" | head -1)
    fi
    if [ -z "$path" ] && [ -f "$MINGW/bin/$name" ]; then path="$MINGW/bin/$name"; fi
    [ -n "$path" ] || continue
    cp "$path" "$OUT/"
    pkg=""
    if command -v pacman > /dev/null 2>&1; then
      # Not every file is owned by a package (liblove is ours): a failed
      # query is "no package", not a script error.
      pkg=$(pacman -Qo "$path" 2>/dev/null | sed -n 's/.* is owned by \([^ ]*\) .*/\1/p') || pkg=""
    fi
    if [ -n "$pkg" ]; then packages[$pkg]=1; fi
    copy_deps "$path"
  done < <(objdump -p "$file" | sed -n 's/^[[:space:]]*DLL Name: //p')
}
copy_deps "$EXE"

# SDL2 on MSYS2 is sdl2-compat: it implements the SDL2 API on top of SDL3 and
# loads SDL3.dll at run time, which no import table shows.
if [ -n "${seen[SDL2.dll]:-}" ] && [ -f "$MINGW/bin/SDL3.dll" ]; then
  seen[SDL3.dll]=1
  cp "$MINGW/bin/SDL3.dll" "$OUT/"
  copy_deps "$MINGW/bin/SDL3.dll"
fi

# Game data: assets only.  A Lua file here would mean the game was not
# compiled ahead of time.
(
  cd "$GAME"
  find . -type f ! -name '*.lua' -print0 | while IFS= read -r -d '' f; do
    mkdir -p "$OUT/game/$(dirname "$f")"
    cp "$f" "$OUT/game/$f"
  done
)

# Licenses: the engine's, the project's, and each bundled MinGW package's.
cp "$LOVE_SRC/license.txt" "$OUT/licenses/love.txt" 2>/dev/null || true
for f in "$HERE"/../../../LICENSE*; do
  [ -f "$f" ] && cp "$f" "$OUT/licenses/luanc-$(basename "$f")"
done
: > "$OUT/licenses/SOURCES.txt"
if command -v pacman > /dev/null 2>&1; then
  for pkg in $(printf '%s\n' "${!packages[@]}" | sort); do
    version=$(pacman -Q "$pkg" 2>/dev/null | awk '{print $2}')
    echo "$pkg $version" >> "$OUT/licenses/SOURCES.txt"
    if [ -d "$MINGW/share/licenses/$pkg" ]; then
      cp -r "$MINGW/share/licenses/$pkg" "$OUT/licenses/$pkg"
    fi
  done
fi
echo "love 11.5 (zlib), LuaNC/TermLib (see licenses/)" >> "$OUT/licenses/SOURCES.txt"

# Manifest: what was shipped, with sizes and hashes.
IDENTITY=$(head -1 "$META")
{
  printf '{\n'
  printf '  "format": "luanc-love-native-windows",\n'
  printf '  "version": 1,\n'
  printf '  "target": { "os": "windows", "arch": "x86_64" },\n'
  printf '  "run": "love.exe game",\n'
  printf '  "aot_identity": "%s",\n' "$IDENTITY"
  if [ -n "${LUANC_PACKAGE_RUNTIME_ABI:-}" ]; then
    printf '  "runtime_abi": "%s",\n' "$LUANC_PACKAGE_RUNTIME_ABI"
  fi
  if [ -n "${LUANC_PACKAGE_RUNTIME_SIGNATURE:-}" ]; then
    printf '  "runtime_signature": "%s",\n' "$LUANC_PACKAGE_RUNTIME_SIGNATURE"
  fi
  printf '  "files": [\n'
  first=1
  while IFS= read -r rel; do
    [ "$rel" = "love-native.json" ] && continue
    size=$(stat -c %s "$OUT/$rel")
    hash=$(sha256sum "$OUT/$rel" | cut -d' ' -f1)
    [ $first -eq 1 ] || printf ',\n'
    first=0
    printf '    { "path": "%s", "bytes": %s, "sha256": "%s" }' "$rel" "$size" "$hash"
  done < <(cd "$OUT" && find . -type f -printf '%P\n' | sort)
  printf '\n  ]\n}\n'
} > "$OUT/love-native.json"

# The Mesa driver for the CI machine (never shipped): opengl32 plus its own
# MinGW dependencies.
if [ -n "$DRIVER_EXTRA" ]; then
  rm -rf "$DRIVER_EXTRA"; mkdir -p "$DRIVER_EXTRA"
  if [ -f "$MINGW/bin/opengl32.dll" ]; then
    # opengl32 and its whole MinGW dependency closure (libgallium_wgl and
    # whatever the software rasterizer needs).
    declare -A dseen=()
    copy_driver_deps() {
      local file=$1 dll
      for dll in $(objdump -p "$file" | sed -n 's/^[[:space:]]*DLL Name: //p'); do
        [ -n "${dseen[$dll]:-}" ] && continue
        dseen[$dll]=1
        [ -f "$MINGW/bin/$dll" ] || continue
        cp "$MINGW/bin/$dll" "$DRIVER_EXTRA/"
        copy_driver_deps "$MINGW/bin/$dll"
      done
    }
    cp "$MINGW/bin/opengl32.dll" "$DRIVER_EXTRA/"
    copy_driver_deps "$MINGW/bin/opengl32.dll"
    echo "driver: Mesa software OpenGL for the CI run at $DRIVER_EXTRA"
  else
    echo "driver: no Mesa opengl32.dll in $MINGW; the runner's OpenGL is used"
  fi
fi

echo "package: $(find "$OUT" -type f | wc -l) files, $(du -sh "$OUT" | cut -f1) at $OUT"
