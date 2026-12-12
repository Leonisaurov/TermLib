# Handoff G5

Persistent state for whoever continues generation 5. Update after every
milestone and before large operations.

## Current state

- Generation: G5 (finishing what the previous agent left partially done).
- Last commit at the start of this session: `cb58455`; recovery commits
  `7a08108`, `a588338`, `35620cf`, `49ac85e`.
- Working tree: docs updated in this session (uncommitted until the next
  commit); no code changes uncommitted.
- G5 partial checkpoint (pre-commit recovery): `checkpoints/termlib-gen5-partial.tar.gz`
  (208 files, SHA-256 `05439811d0fb5ae258b1741258e389b5946c535a2f6a5ef1f64329443004c0bc`),
  plus `termlib-gen5-partial.patch` and `.sha256`.

## Completed milestones

### G5-R (recovery) - done

- Uncommitted G5 work backed up and committed in coherent commits.
- `tools/termux-check.lua` fixed: it used a non-existent `app:render()`; it
  now uses the real headless flow (`terminal.new{backend="headless"}` +
  `app:run()` + `app.last_plain`) and the launcher path is resolved from the
  script root. Executed: 5 ok, 0 failures on this host.
- G4 checkpoint re-verified: SHA-256 OK and 289 tests pass on isolated restore.
- 297 tests pass on Lua 5.1, 5.2, 5.3, 5.4, 5.5 and LuaJIT.
- 297 tests pass under qemu-aarch64 with the ARM64 Lua 5.3.6 (`LUA` wrapper
  required: no aarch64 binfmt_misc registration).
- 41/41 basic and 5/6 advanced differential scenarios; 8/14 external
  projects; 3 pty scenarios; 18 + 4x6 stress-path iterations.
- Process engine: fixed the real process-group cancellation bug found while
  stress-testing the recovered status-file fix; deterministic regressions
  added.

## Active milestone

### G5-P (packages and interoperability) - in progress

Next concrete action: implement `add_packages` end to end (target scope +
project scope), `add_requires` with `configs`, the xmake-style `package()`
definition DSL, and system package detection; then re-run the external
corpus aiming at >= 12/14.

## Architecture decisions (G5)

- The package manager (`luamake/package.lua`) resolves its own manifest
  format (`luamake.pkg`) from local/file/http repositories with a lockfile
  and SHA-256 integrity. Xmake-repo definitions are a separate, compatible
  front to be added, not a replacement.
- External build systems invoked from `on_install` (cmake/make/autoconf)
  are interoperability, never counted as luamake's own build engine.
- Process cancellation: `setsid` group + `/proc` identity; descendants that
  leave the group are outside the guarantee.

## Environment and artifacts

- Base repo: `/home/leonisauro/Develop/Lua/TermLib`.
- Interpreters: `build/interpreters/lua-5.{1,2,3}`, system `lua5.4`,
  `lua5.5`, `luajit`.
- ARM64 toolchain: `build/toolchains/arm64/root` (GCC 16.2.0, glibc
  sysroot), ARM64 Lua: `build/arm64/lua-5.3.6/src/lua`, wrapper
  `build/arm64/bin/lua`.
- Xmake reference: `build/xmake-ref/xmake-bundle-v3.1.3.linux.x86_64`,
  `build/xmake-home` (HOME for xmake; contains its package cache and an
  xmake-repo clone).
- External corpus clones: `build/corpus/external-g5/<name>`; results in
  `build/corpus/g5/results.lua`.
- Android: `ANDROID_HOME=/home/leonisauro/opt/android-sdk`, NDK
  `29.0.14206865`, AVD `Android14`, `adb` present.

## Reproduction commands

```sh
lua5.4 tests/run.lua
build/interpreters/lua-5.1.5/src/lua tests/run.lua        # same for 5.2, 5.3
lua5.5 tests/run.lua ; luajit tests/run.lua
python3 tests/pty_test.py
lua5.4 corpus/runner.lua
lua5.4 corpus/external_runner.lua
lua5.4 tests/stress_paths.lua 18
lua5.4 tools/termux-check.lua
PATH=$PWD/build/toolchains/arm64/root/usr/bin:$PATH \
ARM64_SYSROOT=$PWD/build/toolchains/arm64/root lua5.4 tests/cross/arm64/verify.lua
PATH=$PWD/build/toolchains/arm64/root/usr/bin:$PATH LUA=$PWD/build/arm64/bin/lua \
  build/arm64/bin/lua tests/run.lua
```

## Test log (G5 recovery session)

| Check | Result |
| --- | --- |
| six interpreter families | 297 passed, 0 failed each |
| ARM64 QEMU suite | 297 passed, 0 failed |
| PTY scenarios | 3 passed |
| stress paths 18 sequential | 18 passed |
| stress paths 4x6 concurrent | 24 passed |
| differential corpus basic | 41/41 |
| differential corpus advanced | 5/6 (recorded divergence) |
| external corpus | 8/14 equivalent-build |
| G4 checkpoint restore | 289 passed |

## Failures / blockers

- None blocking. Android/Termux remains unvalidated (no authentic environment).

## Artifact manifest

- Checkpoints: `checkpoints/` (G1..G4 baselines + G5 partial).
- Plans/benchmarks: `benchmarks/`, `docs/benchmarks.md`.
- Captures: `docs/captures/`.
