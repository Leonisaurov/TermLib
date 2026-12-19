# Portability

What was really built and executed, on which target, and what remains a
report or an expectation. Nothing here is a claim of native hardware
validation unless it says so.

## Summary

| Target | Status | Evidence |
| --- | --- | --- |
| Linux x86_64 (glibc) | verified | six interpreter families in CI (run 50463032859) and locally; native gcc/clang builds, packages, parallel builds |
| Linux ARM64 (glibc) under QEMU | verified in CI (emulation only) | run 50463032859: full suite in `arm64v8/ubuntu:22.04` under QEMU; QEMU never runs on the development host |
| Android ARM64 (Bionic) | verified | Termux Docker userland (Bionic libc): 620 passed, 0 failed, 3 documented skips locally at `7cdd498`; the same userland runs the suite under QEMU in CI (run 50463032859) |
| Termux (Android app, real device) | historical | Samsung SM-G781U, Android 13, Termux 0.119.0-beta.3, Lua 5.4.9: 349 passed, 4 documented skips; not revalidated in this relay (`adb devices` empty) |
| Real terminal emulators | verified, isolated | `sh tests/terminals.sh`: tmux (headless), kitty (own Xvfb) and foot (Weston on that Xvfb) render Studio or run the app loop and exit cleanly on Ctrl-Q; also green in CI (run 50468690267) |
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
# 328 passed, 0 failed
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
LUA=<wrapper> qemu-aarch64 src/lua tests/run.lua   # 328 passed, 0 failed
```

This validates TermLib and luamake on Android's libc (Bionic), headers and
ARM64 code generation. It does not validate the Termux app, the Android
runtime sandbox, SELinux, permissions or a real device.

### Termux userland in Docker - real Bionic, 2026-12-19

A genuine Termux userland from `termux/termux-docker` runs the full suite
against Bionic. It is executed natively as x86_64 on the development host
(no emulation) and as aarch64 under QEMU in GitHub Actions, which is the only
place QEMU is allowed:

```sh
docker run --rm -v "$PWD:/work" -w /work termux/termux-docker:x86_64 \
  bash -c 'pkg install -y lua54 make clang sqlite git && lua5.4 tests/run.lua'
# 620 passed, 0 failed, 3 skipped (rustc absent; GCC modules backend absent
# because Termux's g++ is Clang)
```

This environment found and drove real portability fixes, all with
regressions:

- generated Lua launchers used `#!/bin/sh`, which does not exist on Android;
  the shebang is now `/system/bin/sh` when `/bin/sh` is absent;
- test wrappers had the same `/bin/sh` assumption (a `harness.shell_shebang`
  helper);
- SQLite 3.55 prints strings with control characters as `unistr('...')` in
  `-quote` mode; the DB Explorer parser now decodes those escapes;
- the GCC-modules test assumed a `gcm.cache` BMI even when the real backend
  is Clang (Termux ships `g++` as a link to `clang++`), and the modules probe
  now requires a real BMI round trip.

The physical device was not available in this relay (`adb devices` empty), so
the historical Termux-app evidence below is still the only device run.

### Termux - real device (historical evidence)

> **Not revalidated at the final G6 candidate nor in G7.** The device is
> reachable through `tx`, but it currently has no Lua interpreter installed
> (`command -v lua5.4 lua` is empty) and `pkg install lua54` times out. The
> G7 diagnosis: the package server answers (HTTP 200), 2.5 GB are free, but a
> `pkg install nano` started by an earlier session is still running and holds
> the termux-nix lock (`termux-nix: otro pkg lleva más de 120s operando`).
> Killing it mid-activation could corrupt the device's Nix environment, so it
> was left alone. The results in this section belong to an earlier revision
> and are not attributed to the current HEAD. Reproduce with
> `tools/termux-validate.sh` once the toolchain is installed.

Device: Samsung `SM-G781U`, Android 13 (SDK 33), `arm64-v8a`, Termux
`0.119.0-beta.3`. Toolchain in Termux: Lua 5.4.9 (installed as `lua5.4`, with
no `lua` alias), Clang 21.1.8 (also behind the `gcc`/`g++` names), GNU Make
4.4.1, git 2.56.1, Python 3.14.10. The repository was copied into the Termux
home and driven through the Termux app itself (no proot, no glibc userland).

Results (source at the G6 recovery commit plus the Termux fixes, revalidated
after the util/cache optimizations of `a9d2e17`):

| Check | Result |
| --- | --- |
| `lua5.4 tools/termux-check.lua` | 5 ok, 0 failures, 28 notes |
| `lua5.4 tests/run.lua` | **355 passed, 0 failed, 4 skipped** |
| `python3 tests/pty_test.py` | 4 passed (keyboard/Ctrl-C, mouse, resize, Studio search) |
| `lua5.4 bin/luamake build hello` | built |
| `lua5.4 bin/luamake install <prefix>`, load from it, `uninstall` | TermLib 0.3.0 loads from the isolated prefix; 4 artifacts removed |
| `lua5.4 bin/luamake -P <repo> build hello` from `$HOME` | works from another directory |
| Notes outside the tree (`TERMLIB_SRC` = separate TermLib copy) | built, ran in a real pty (`docs/captures/notes-termux.png`), quit with Ctrl-Q |

The 4 skips are explicit and printed by the harness:

- 3 x C++ modules: `g++` is Clang 21.1.8; Clang accepts module interfaces
  natively but luamake only implements the GCC `-fmodules-ts` pipeline, so
  the backend is reported as not implemented (not as "the toolchain has no
  modules").
- 1 x Rust extension: `rustc` is not installed.

Android facts that the tests now handle portably instead of assuming:

- Hardlinks cannot be created in app data (SELinux), so the malicious-archive
  test builds the TAR bytes directly (a hardlink entry and a FIFO entry) and
  checks that the extractor rejects them; the host filesystem is irrelevant.
- `file` is not shipped; tests inspect the archive/ELF magic in Lua.
- `lua` may not exist; the launcher (`bin/luamake`), the generated app
  launcher, `termux-check`, `termux-validate.sh` and the pty tests all detect
  `LUA`, then `lua`, `lua5.5`...`lua5.1`, `luajit`.

The earlier AVD note is superseded for this front: the AVD was not booted
because the host had less than 1 GB of available RAM, but a real device was
available and is stronger evidence. GNU/Linux under proot is still not
accepted as Termux evidence.

`tools/termux-check.lua` inspects `PREFIX`, `HOME`, `TMPDIR`, required POSIX
tools, `/proc` readability, `io.popen`, a real headless TermLib render and the
luamake launcher. On a non-Termux host it says so explicitly:

```sh
lua tools/termux-check.lua
# Termux detected: nil (diagnostic still useful on any POSIX host)
```

`tools/termux-validate.sh` runs the whole package (probe, suite, pty, fuzz,
stress) and stores logs plus SHA-256 sums under `build/termux-evidence/`.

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

## Real terminal emulators (isolated)

`sh tests/terminals.sh` drives the real emulators, never the user's desktop:

| Terminal | Method | What is asserted |
| --- | --- | --- |
| tmux | a detached session, text read with `capture-pane` | Studio renders, Ctrl-F opens the search, Ctrl-Q ends the session |
| kitty | its own Xvfb display (`Xvfb -displayfd`, a free number), driven with `kitty @ get-text` / `send-text` | Studio renders, Ctrl-F opens the search, Ctrl-Q exits |
| foot | Weston `x11-backend` on that same Xvfb (gives foot a real seat), app loop self-quitting | the TermLib app enters and leaves the terminal cleanly |

Isolation rules (learned the hard way): the X display number is allocated
with `-displayfd`, never hardcoded, so a client can never connect to the
user's own X server; every process is killed by its recorded pid, never by
`pkill -f` with a broad pattern; tmux sessions are named per process.

foot exposes no text-capture protocol, so its check is a start-and-exit
smoke of a real app loop rather than a rendering assertion; kitty and tmux
capture the rendered text.
