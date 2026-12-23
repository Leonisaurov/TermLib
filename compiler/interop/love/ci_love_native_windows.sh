#!/usr/bin/env bash
# LOVE Native on Windows x86-64: build the authentic engine with the LuaNC SDK
# and an AOT registry under MSYS2 (MINGW64), package the distribution and audit
# it.  The packaged game is then run from a clean environment by
# run_love_native_windows.ps1.
#
# usage (from the repository root, inside an MSYS2 MINGW64 shell):
#   compiler/interop/love/ci_love_native_windows.sh <.work/love> <.work/build>
set -euo pipefail

LOVE_SRC=${1:?love source directory}
BUILD=${2:?build directory}
GAME=compiler/interop/examples/love_native
LUA=${LUA:-lua}
MINGW=${MINGW_PREFIX:-/mingw64}

mkdir -p "$BUILD"

# 1. AOT registry for the L1 fixture.  The identity names the real target, not
# the one the manifest was written for.
"$LUA" compiler/interop/tools/love_aot.lua \
  --love "$LOVE_SRC" --manifest "$GAME/love.project.lua" \
  --out "$BUILD/love_aot.c" --target-os windows --target-arch x86_64 \
  --print-meta > "$BUILD/aot-meta.txt"

# 2. Configure and build.  Native CMake and the MinGW compiler need
# Windows-style paths; the MSYS2 shell works with POSIX ones.
# cygpath -m keeps a relative path relative, and CMake resolves a relative
# source path against its own source tree: make them absolute first.
REPO_WIN=$(cygpath -m "$PWD")
BUILD_WIN=$(cygpath -m "$(cd "$BUILD" && pwd)")
LOVE_SRC_WIN=$(cygpath -m "$(cd "$LOVE_SRC" && pwd)")
MINGW_WIN=$(cygpath -m "$MINGW")

# LOVE 11.5 declares cmake_minimum_required(3.1) and CMake 4 refuses
# compatibility below 3.5; the documented policy floor restores it.
# -g keeps line information in the optimized build: the Windows crash trace
# needs a line, not just a function name.
cmake -S "$LOVE_SRC_WIN" -B "$BUILD_WIN" -G Ninja \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_C_FLAGS="-g" \
  -DCMAKE_CXX_FLAGS="-g" \
  -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
  -DCMAKE_SKIP_RPATH=ON \
  -DLOVE_JIT=OFF \
  -DCMAKE_PREFIX_PATH="$MINGW_WIN" \
  -DLUANC_SDK_DIR="$REPO_WIN/compiler/interop" \
  -DLUANC_AOT_SOURCE="$BUILD_WIN/love_aot.c"
cmake --build "$BUILD_WIN" -j"$(nproc)"

EXE=$(find "$BUILD" -maxdepth 3 -type f -name love.exe -not -path '*/CMakeFiles/*' | head -1)
[ -n "$EXE" ] || { echo "love: the build produced no love.exe in $BUILD" >&2; exit 1; }
echo "executable: $EXE"

# 3. Package and audit.  The Mesa driver goes to $BUILD/driver for the CI run
# only, never into the distribution.
compiler/interop/love/package_love_native_windows.sh \
  "$EXE" "$BUILD" "$GAME" "$BUILD/dist" "$BUILD/aot-meta.txt" "$LOVE_SRC" "$BUILD/driver"
compiler/interop/love/audit_love_native_windows.sh "$BUILD/dist" "$GAME"

# 4. Diagnostic: the console build prints what a GUI build only shows in a
# message box (a headless runner has no GPU, so an engine error is likely).
# It runs against the packaged DLLs and is removed again.
LOVEC=$(find "$BUILD" -maxdepth 3 -type f -name lovec.exe -not -path '*/CMakeFiles/*' | head -1)
if [ -n "$LOVEC" ]; then
  LOVEC_OUT="$(cd "$BUILD" && pwd)/lovec.out"
  # The same DLLs the PowerShell run gets, including the Mesa driver: without
  # it the engine only sees GDI's OpenGL 1.1 and the message is about the
  # machine, not about the game.
  DIAG="$(cd "$BUILD" && pwd)/run-diag"
  rm -rf "$DIAG"; cp -a "$BUILD/dist" "$DIAG"
  if [ -d "$BUILD/driver" ]; then cp "$BUILD"/driver/*.dll "$DIAG"/ 2>/dev/null || true; fi
  cp "$LOVEC" "$DIAG/lovec.exe"
  (
    cd "$DIAG"
    echo "--- lovec --version"
    timeout -k 5 20 ./lovec.exe --version 2>&1 || echo "(exit $?)"
    # The software rasterizer, the same choice the PowerShell run makes.
    export GALLIUM_DRIVER=llvmpipe
    export LIBGL_ALWAYS_SOFTWARE=1
    # A runner has no audio device either: do not let a device open block the
    # trace before the graphics.
    export ALSOFT_DRIVERS=null
    export SDL_AUDIODRIVER=dummy
    export LOVE_NATIVE_AUTO_FRAMES=120
    echo "--- lovec game (llvmpipe, 120 frames, HOME=$DIAG/home)"
    mkdir -p home
    HOME="$DIAG/home" timeout -k 5 120 ./lovec.exe game 2>&1 || echo "(exit $?)"
    echo "--- run.log"
    find home -name run.log -exec cat {} \; 2>/dev/null || true
    echo "--- lovec progress trace (where the boot stops)"
    cat > "$DIAG/trace.gdb" <<'GDBEOF'
set pagination off
set breakpoint pending on
break main
commands
silent
printf "TRACE main\n"
continue
end
break luaL_newstate
commands
silent
printf "TRACE luaL_newstate\n"
continue
end
break SDL_CreateWindow
commands
silent
printf "TRACE SDL_CreateWindow\n"
continue
end
break SDL_GL_CreateContext
commands
silent
printf "TRACE SDL_GL_CreateContext\n"
continue
end
break wglCreateContext
commands
silent
printf "TRACE wglCreateContext\n"
continue
end
break wglMakeCurrent
commands
silent
printf "TRACE wglMakeCurrent\n"
continue
end
run
GDBEOF
    HOME="$DIAG/home" timeout -k 5 90 gdb -batch -x "$DIAG/trace.gdb" --args ./lovec.exe game 2>&1 \
      | grep -E "TRACE|SIG|exited" | head -60 || echo "(trace exit $?)"
    echo "--- lovec attach backtrace (a hang cannot be traced from a killed run)"
    if command -v gdb > /dev/null 2>&1; then
      HOME="$DIAG/home" ./lovec.exe game > "$DIAG/attach.out" 2>&1 &
      LPID=$!
      sleep 40
      WINPID=$(ps -W | awk -v p="$LPID" '$1 == p { print $4; exit }')
      if [ -n "$WINPID" ]; then
        # The main thread first: with 20+ threads and 'bt full' the dump can
        # outlast the timeout before reaching it.
        timeout -k 5 180 gdb -batch -p "$WINPID" -ex "set pagination off" \
          -ex "bt 40" -ex "info sharedlibrary" -ex "thread apply all bt" 2>&1 || echo "(gdb exit $?)"
      else
        echo "(no Windows pid for $LPID)"
        ps -W | grep -i lovec | head -3 || true
      fi
      kill "$LPID" 2>/dev/null || true
      echo "--- attach stdout"
      head -10 "$DIAG/attach.out" 2>/dev/null || true
    fi
  ) > "$LOVEC_OUT" 2>&1 || true
  echo "--- lovec diagnostic (console build, not shipped):"
  head -120 "$LOVEC_OUT"
fi
