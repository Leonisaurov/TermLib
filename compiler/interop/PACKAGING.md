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
