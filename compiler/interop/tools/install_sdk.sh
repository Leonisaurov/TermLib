#!/usr/bin/env bash
# Install the LuaNC Native SDK into a prefix.
#
#   compiler/interop/tools/install_sdk.sh <prefix> [<cc>]
#
# The prefix is relocatable and self-describing:
#
#   <prefix>/include/luanc/   public headers (lnc.h, lnc_aux.h, lnc_host.h)
#   <prefix>/src/            the SDK C sources (compiled into every project)
#   <prefix>/runtime/        the LuaNC C runtime sources (the compiler needs them)
#   <prefix>/lib/            libluanc-sdk.a (the SDK objects, for embedders)
#   <prefix>/tools/          bindgen, nativepack, love_aot, install_sdk
#   <prefix>/examples/       the SDK examples (hello_native, ...)
#   <prefix>/love/           LOVE Native: patch set, scripts and fixtures
#   <prefix>/doc/            the SDK documentation
#   <prefix>/VERSION         SDK and ABI version
#
# A project builds against it with:
#   LUANC_RUNTIME_DIR=<prefix>/runtime LUANC_INTEROP_DIR=<prefix> \
#     luanc build love.project.lua
set -euo pipefail

PREFIX=${1:?install prefix}
CC=${2:-${CC:-cc}}
HERE=$(cd "$(dirname "$0")/.." && pwd)        # compiler/interop
REPO=$(cd "$HERE/../.." && pwd)
RUNTIME="$REPO/compiler/src/luanc/backend/c/runtime"

mkdir -p "$PREFIX"
# A stale file from an older install must not survive next to the new ones.
rm -rf "$PREFIX/include" "$PREFIX/src" "$PREFIX/runtime" "$PREFIX/lib" \
       "$PREFIX/tools" "$PREFIX/examples" "$PREFIX/love" "$PREFIX/doc"

cp -r "$HERE/include" "$PREFIX/include"
cp -r "$HERE/src" "$PREFIX/src"
cp -r "$RUNTIME" "$PREFIX/runtime"
# The CMake project of the SDK: the LOVE engine build adds this prefix as a
# subdirectory (add_subdirectory(${LUANC_SDK_DIR})), so it must be present.
cp "$HERE/CMakeLists.txt" "$PREFIX/CMakeLists.txt"
mkdir -p "$PREFIX/tools" "$PREFIX/examples" "$PREFIX/doc"
cp "$HERE"/tools/*.lua "$HERE/tools/install_sdk.sh" "$PREFIX/tools/"
# The SDK tools drive the LuaNC compiler library, so an installed prefix
# carries it too (the LuaNC distribution keeps it at share/luanc/lib/src;
# here it is share/luanc/src, next to the tools).
mkdir -p "$PREFIX/share/luanc/src"
cp -r "$REPO/compiler/src/." "$PREFIX/share/luanc/src/"
cp -r "$HERE/examples/." "$PREFIX/examples/"
cp -r "$HERE/love" "$PREFIX/love"
for f in README.md DESIGN.md CAPI_MATRIX.md DISTRIBUTION.md PACKAGING.md \
         LOVE_NATIVE.md LUAMAKE_LOVE.md PORTABILITY.md LICENSES.md \
         COMPAT_51.md BENCHMARKS.md FFI_STRATEGY.md; do
  [ -f "$HERE/$f" ] && cp "$HERE/$f" "$PREFIX/doc/"
done

# The SDK objects as a static library, for hosts that embed the SDK directly
# (the runtime is compiled by the project with its own flags).
mkdir -p "$PREFIX/lib" "$PREFIX/.obj"
for f in lnc_api.c lnc_aux.c; do
  "$CC" -O2 -c -DLNC_INTEROP=1 -I "$PREFIX/include" -I "$PREFIX/runtime" \
    "$PREFIX/src/$f" -o "$PREFIX/.obj/${f%.c}.o"
done
ar rcs "$PREFIX/lib/libluanc-sdk.a" "$PREFIX/.obj"/*.o
rm -rf "$PREFIX/.obj"

SDK_VERSION=$(sed -n 's/.*define LNC_SDK_VERSION "\(.*\)"/\1/p' "$PREFIX/include/luanc/lnc.h")
ABI_VERSION=$(sed -n 's/.*define LNC_ABI_VERSION \(.*\)/\1/p' "$PREFIX/include/luanc/lnc.h")
cat > "$PREFIX/VERSION" <<EOF
sdk $SDK_VERSION
abi $ABI_VERSION
runtime $RUNTIME
EOF

echo "installed LuaNC Native SDK $SDK_VERSION (ABI $ABI_VERSION) in $PREFIX"
