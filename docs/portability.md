# Portability

What was really built and executed, on which target, and what remains a
report or an expectation. Nothing here is a claim of native hardware
validation unless it says so.

## Summary

| Target | Status | Evidence |
| --- | --- | --- |
| Linux x86_64 (glibc) | verified | 326 tests on six interpreter families, 4 pty scenarios, native gcc/clang builds, packages, parallel builds |
| Linux ARM64 (glibc) under QEMU | verified (emulation) | cross-built C/C++/static/shared/mixed project, ELF AArch64 checked, executed under `qemu-aarch64`; 326 tests with the ARM64 Lua 5.3.6 interpreter |
| Android ARM64 (Bionic) | verified under QEMU | NDK-built statically linked Lua 5.4.9, 326 tests passed; Bionic libc, not the Termux app |
| Termux (Android app) | not validated | `tools/termux-check.lua` prepared; no authentic Termux environment available here |
| macOS / Windows / BSD | untested | POSIX backend expected to work on macOS/BSD; Windows is a plain-text fallback for TermLib and unsupported for luamake |

## ARM64 (Linux, glibc)

Toolchain acquired locally, never installed system-wide:

```
build/toolchains/arm64/root/          # GCC 16.2.0 aarch64-linux-gnu + glibc sysroot
```

The demo project lives in `tests/cross/arm64` (C, C++, static library,
shared library, mixed app with dependencies). Verify with:

```sh
PATH=$PWD/build/toolchains/arm64/root/usr/bin:$PATH \
ARM64_SYSROOT=$PWD/build/toolchains/arm64/root \
lua tests/cross/arm64/verify.lua
```

Result (generation 5): all builds ok, ELF machine AArch64 for the three
executables/shared object, `ar` archive ok, and the app runs under
`qemu-aarch64` printing `20 + 22 = 42` / `doubled is 84`.

### Full test suite under QEMU

An ARM64 Lua 5.3.6 interpreter was cross-built at
`build/arm64/lua-5.3.6/src/lua`, with a wrapper at `build/arm64/bin/lua`
that invokes `qemu-aarch64 -L <sysroot>`.

```sh
PATH=$PWD/build/toolchains/arm64/root/usr/bin:$PATH \
LUA=$PWD/build/arm64/bin/lua \
build/arm64/bin/lua tests/run.lua
# 326 passed, 0 failed
```

`LUA` is required because this kernel has no binfmt_misc registration for
aarch64: a raw `exec` of the ARM64 ELF from inside the suite fails with
`Exec format error`, while the wrapper (explicit `qemu-aarch64`) works.
That is an emulation-environment limitation, not a luamake or TermLib bug.

This is emulation, not ARM64 hardware: timing and hardware-specific
behaviour (instruction cache, real devices) are not validated.

## Android / Termux

### Android ARM64 (Bionic) under QEMU - verified

The Android NDK in this environment cross-builds Lua 5.4.9 for
`aarch64-linux-android21` and the resulting **Bionic** interpreter runs under
`qemu-aarch64` (statically linked, so no device linker is needed):

```sh
NDK=$ANDROID_HOME/ndk/29.0.14206865/toolchains/llvm/prebuilt/linux-x86_64
# in an unpacked lua-5.4.9:
make posix -j4 CC="$NDK/bin/aarch64-linux-android21-clang" \
  AR="$NDK/bin/llvm-ar rcu" RANLIB="$NDK/bin/llvm-ranlib" \
  MYCFLAGS="-DLUA_USE_POSIX" MYLDFLAGS="-static"
qemu-aarch64 src/lua -v
# wrapper so spawned subprocesses can start the ARM64 ELF:
#   #!/bin/sh
#   exec qemu-aarch64 <abs>/src/lua "$@"
LUA=<wrapper> qemu-aarch64 src/lua tests/run.lua   # 326 passed, 0 failed
```

This validates TermLib and luamake on Android's libc (Bionic), headers and
ARM64 code generation. It does not validate the Termux app, the Android
runtime sandbox, SELinux, permissions or a real device.

### Termux - not validated

What exists in this environment:

- Android SDK with platform-tools (`adb`), NDK `29.0.14206865`, emulator and
  an `Android14` AVD (x86_64, KVM present). Booting the AVD was not attempted:
  the host had less than 1 GB of available RAM (measured with `free`), which
  is not enough for an Android system image and could trigger the host OOM
  killer. This is an environmental limitation, not a project result.
- No Termux app, no rooted device, no Bionic userland accessible as an OS.

Why GNU/Linux under proot is not Termux validation: proot runs a glibc
userland on top of the host kernel; Termux is Android/Bionic with its own
`PREFIX`, linker, `/proc` restrictions, SELinux and app sandbox.

`tools/termux-check.lua` inspects `PREFIX`, `HOME`, `TMPDIR`, required POSIX
tools, `/proc` readability, `io.popen`, a real headless TermLib render and
the luamake launcher. On a non-Termux host it says so explicitly:

```sh
lua tools/termux-check.lua
# Termux detected: nil (diagnostic still useful on any POSIX host)
# summary: 5 ok, 0 failures, 24 notes
```

To validate for real on a device: install Termux, copy the repository, run
`lua tools/termux-check.lua`, then `lua tests/run.lua`. Keep the output as
evidence; do not record it as passed until it runs there.

## Paths and environment assumptions

- `PREFIX`/`HOME`/`TMPDIR` are read from the environment; no development
  directory is hardcoded in installed launchers (the generated launcher
  embeds the project root by design).
- luamake assumes POSIX shell tools (`sh`, `find`, `tar`, `mktemp`, `kill`,
  `sleep`); Termux provides them through `$PREFIX/bin`.
- `/proc/<pid>/stat` enables process identity and process-group
  cancellation. Where `/proc` is unavailable the engine degrades to
  bare-pid signalling (documented in [process.md](process.md)).
- Permissions: no privileged operations are required; the pty tests need a
  normal tty allocation.
