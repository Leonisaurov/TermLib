# Distributing a LOVE Native game

A LOVE Native game is one executable that contains the authentic LÖVE engine
(compiled against the LuaNC SDK), the AOT-compiled engine snippets and the
AOT-compiled game code, plus the game's data directory.  There is no Lua
interpreter, no LuaJIT and no bytecode in it, and the player never needs a Lua
compiler: the game was compiled ahead of time.

`love/package_love_native.sh` assembles the first two shapes below; the third
is a build option, not a packaging step.

## A. System dependencies (the Linux package shape)

```sh
love/package_love_native.sh system build/love game-data out/
```

`out/` gets `love` (the executable), `libliblove.so` (its own engine) and
`game/` (the data directory).  Everything else comes from the distribution:

| Dependency | Why | Debian/Ubuntu package |
| --- | --- | --- |
| SDL2 | window, input, events | `libsdl2-2.0-0` |
| OpenGL driver | rendering (any GL 2.1 driver) | `libgl1`, `libgl1-mesa-dri` |
| OpenAL | audio | `libopenal1` |
| freetype | fonts | `libfreetype6` |
| modplug, mpg123, ogg, vorbis, theora | sound/video decoders | `libmodplug1`, `libmpg123-0`, `libogg0`, `libvorbis0a`, `libtheora0` |
| zlib, libstdc++ | engine internals | `zlib1g`, `libstdc++6` |

This is the smallest package and the normal way to ship a Linux game.

## B. Portable directory

```sh
love/package_love_native.sh portable build/love game-data out/
```

The same tree plus every shared library the executable needs except the C
runtime/loader (`libc`, `libm`, `libpthread`, `libdl`, `ld-linux`) and the
drivers, with `run.sh` as the launcher (`LD_LIBRARY_PATH` points at the
bundled `lib/`).  It runs on another machine with the same CPU architecture
and an equal or newer glibc; the graphics and audio drivers still belong to
the target machine and are found through the normal dynamic loading.

Packaging removes the build-tree RUNPATH (`patchelf --remove-rpath`), so
`ldd` on the packaged executable resolves to the package, not to where it was
built.  The CI check runs the packaged game from its directory with a fresh
`HOME` and validates the state log: a package that only works next to its
build tree is not a package.

## C. Maximum reasonable static link

What the stack allows today, honestly:

- `liblove` can be linked statically into the executable
  (`-DBUILD_SHARED_LIBS=OFF` in LÖVE's CMake): that removes the only library
  that is *ours*.
- `libstdc++` and `libgcc` can be static (`-static-libstdc++ -static-libgcc`).
- SDL2 ships `libSDL2.a` on many distributions, so it can be static too, with
  its own `-pthread`/`-ldl` needs.
- glibc and the graphics/audio drivers cannot be fully static here: the
  engine loads drivers with `dlopen` (X11/GLX, OpenAL backends) and glibc's NSS
  needs dynamic modules.  A fully static binary is therefore **not**
  promised, and the CI does not claim one.

The reasonable maximum is one executable with liblove, libstdc++ and (where
available) SDL2 inside, and glibc plus the drivers dynamic.  It is a build
variant to be measured, not a claim made here.

## What is verified

Every modality is checked by `love/audit_love_native.sh`: no Lua library in
`ldd`, no PUC Lua VM or LuaJIT symbols, no Lua bytecode signature, no game
source text, and AOT functions present as machine code.  Running the game
outside the source tree (assets only, no `.lua`) is part of the L1 and L2 CI
runs.

## Licensing

The engine and the libraries keep their own licenses: LÖVE and SDL2 are zlib,
OpenAL is LGPL, freetype is FTL/GPL, the decoders are their own (modplug,
mpg123, ogg, vorbis, theora), and TermLib/LuaNC is under the repository's
license.  A portable package redistributes binaries, so it must ship their
license texts and, for LGPL libraries such as OpenAL, the corresponding
notice and an offer of source.  The packaging script copies an optional
licenses directory (fifth argument) into the package root for exactly that:
the license texts of the engine and the bundled libraries.  The game's own
assets are the author's.

## D. Windows x86-64

```sh
# inside MSYS2 (MINGW64), from the repository root
love/ci_love_native_windows.sh .work/love .work/build
pwsh -File love/run_love_native_windows.ps1 -DistDir .work/build/dist
```

The engine is the same authentic LÖVE source (pinned 11.5 commit, the same
patch set), built with MinGW-w64 against the SDK.  On Windows `liblove` is a
DLL, so the AOT registry is compiled into the DLL (an executable cannot
export symbols back to a DLL without an extra import library); on the other
platforms it stays in the executable.  The DLL exports its whole symbol set
there: PE has no interposition like ELF, and a static copy of the SDK in the
executable would mean two runtimes with separate globals (the fiber entry
reading a different `lnc_boot` than the resume that started it).  `love.exe`
carries the game, the registry carries no Lua source, and the game directory
ships assets only.

The distribution directory contains:

| File | What |
| --- | --- |
| `love.exe` | the player executable (PE32+) |
| `liblove.dll` | the authentic engine linked against LuaNC |
| other `*.dll` | every MinGW runtime/library it needs (SDL2, OpenAL, decoders, libstdc++...) |
| `game/` | the game's assets, never Lua source |
| `licenses/` | LÖVE's, the project's and each bundled package's license, with `SOURCES.txt` naming versions |
| `love-native.json` | manifest: target, AOT build identity, size and SHA-256 of every file |

The Windows system libraries and the graphics/audio drivers belong to the
machine, exactly as in the Linux package.  The CI runner has no GPU, so the
test run copies Mesa's software `opengl32.dll` next to the executable for
the run only (`$BUILD/driver`); the shipped package never contains a GL
driver.

Verified in CI (run 51464178652): package of 31 files / ~100 MB, audit
passed, console build exit 0, and the packaged `love.exe` run from a fresh
directory writes `reason=escape ... keys=5 moves=3 ... poison=rejected`
with the window open and focused.

`audit_love_native_windows.sh` checks what "strict AOT" means on this
platform: PE32+, no Lua interpreter DLL imported, no PUC VM or LuaJIT
symbols, no Lua bytecode signature, no game source text, the AOT units
present as machine code in the engine, no `.lua` file in the game directory
and a manifest that matches every shipped file.  `run_love_native_windows.ps1`
then copies the package to a fresh directory, runs it with a fresh
`APPDATA`, posts the keys (Right, Right, Right, P, Escape) to its window and
requires the game's own log to show the paddle moved, the strict-AOT loader
probe rejected and a clean exit, plus the screenshot it wrote.
