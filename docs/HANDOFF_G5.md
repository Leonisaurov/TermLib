# Handoff G5

Persistent state for whoever continues generation 5. Update after every
milestone and before large operations. This file is the source of truth for
the handoff; a continuation prompt may be older than it.

## Current state (second G5 relay)

- HEAD after this relay's commits: `47c33a9` plus the final docs commit.
- Commits this relay, oldest first:
  - `f07f82d` indexed hybrid document (TermLib)
  - `8600d05` compile_commands.json, public flags, option semantics
  - `587b8df` add_files `|` exclusions
  - `1e7d05b` exclusion tail matching
  - `06599e4` multi-cursor editor
  - `d6c925a` project modules, configure checks, build-time config files
  - `a02e16b` Studio global search
  - `36f43ad` Studio target/graph/package views + Escape-to-close dialogs
  - `6b72577` docs: 328 tests, 13/14 external, indexed benchmark
  - `36e90db` competitive luamake vs Xmake benchmark
  - `3d021e2` self-testing archive + verified LuaRocks install
  - `714269a` final relay docs + Studio PTY test
  - `bf16eea` display word-wrap in the Editor
  - `581c27b` document fuzz campaign + process batch
  - `47c33a9` response files
- Checkpoints:
  - `checkpoints/termlib-gen5-packages.tar.gz` (215 files, SHA-256
    `ba975224b984d6a36ec71f9b3781902f57e0e449071c8cf6609f2700ab24470d`)
    is the pre-commit recovery point of the package work.
  - `checkpoints/termlib-gen5-partial.tar.gz` (208 files,
    `05439811d0fb5ae258b1741258e389b5946c535a2f6a5ef1f64329443004c0bc`).

## Verification matrix (final for this relay)

| Check | Result |
| --- | --- |
| Six interpreter families (5.1, 5.2, 5.3, 5.4, 5.5, LuaJIT) | 328 passed, 0 failed each |
| ARM64 Linux (glibc) under QEMU, Lua 5.3.6 | 328 passed, 0 failed |
| Android ARM64 (Bionic) under QEMU, NDK-built static Lua 5.4.9 | 328 passed, 0 failed |
| Real PTY scenarios | 4 passed (keyboard/Ctrl-C, mouse, resize, Studio global search) |
| Unicode 15.1.0 GraphemeBreakTest | 1187 cases, 0 failed (inside the suite) |
| Stress paths | 18 sequential passed |
| Differential corpus | basic 41/41, advanced 5/6 |
| External corpus (14 authentic projects) | **13/14 equivalent builds** |
| G4 checkpoint restore | SHA-256 OK, 289 passed |
| Source archive unpacked and run | 328 passed |
| LuaRocks isolated install/load/remove | verified |
| Document benchmark | lines / gap / piece / indexed (docs/benchmarks.md) |
| Competitive benchmark | luamake vs Xmake on sv (docs/benchmarks.md) |

Commands: see [testing.md](testing.md), [portability.md](portability.md),
[external-projects.md](external-projects.md), [benchmarks.md](benchmarks.md)
and [distribution.md](distribution.md).

## Milestone state

### G5-P (packages) - done for this generation

- add_packages (target/project), add_requires configs/optional/system,
  inline and Xmake-repo package definitions, backtracking resolver,
  source builds in a subprocess, SHA-256, safe tar/zip extraction, shared
  cache, pkg-config/host-Python system packages, lockfile.
- tbox builds end to end (its `check_interfaces` module runs with real
  compiler probes); apue-xmake needs script-relative `remove_files`;
  template-xmake-cpp needs inline `package()`; c-tour builds CUnit through
  its CMake recipe; raylib uses the system package; pybind11 uses the host
  Python headers.

### G5-C (builder) - partial

- compile_commands.json exported and tested; public flags; option checks.
- Pending: response files, code-generation rules, language-rule
  extensibility (see pending.md).

### G5-E (editor/framework) - partial

- Indexed hybrid document with reference-model tests and benchmarks.
- Editor multi-cursor and display word-wrap.
- Pending: Editor storage migration, word-aware wrap, block editing,
  incremental highlighter.

### G5-S (Studio) - partial

- Global search, target inspector, dependency graph, package list with
  async update; public inspection API; captures from real runs.
- Pending: configurable keybindings, package install detail, PTY flow beyond
  search/quit.

### G5-T (portability)

- ARM64 glibc under QEMU and Android/Bionic under QEMU verified. Termux app
  and hardware are not validated; the AVD was not booted (host had <1 GB
  available RAM).

### G5-Q (benchmarks/fuzzing/distribution)

- Competitive and document benchmarks recorded.
- Distribution: rock verified, archive self-testing.
- Pending: long soak/fuzz campaign, more repetitions/percentiles.

## Next concrete action

1. Migrate the Editor widget to `document.indexed()` (G5-E) or implement
   code-generation rules (G5-C).
2. Before the final generation report: a long fuzz/soak campaign and more
   repetitions/percentiles for the benchmarks.

## Architecture decisions (G5)

- luamake resolves its own manifest format and Xmake-style package
  definitions; xmake-repo is a repository, not a build engine.
- `on_install` recipes that invoke cmake/make/autoconf/meson are
  interoperability, recorded in the install metadata; never counted as
  luamake's own engine.
- System-provided packages (pkg-config, host Python) are labelled.
- Process cancellation: `setsid` group + `/proc` identity; descendants that
  leave the group are outside the guarantee.
- Config files (`add_configfiles`) are generated at build time after
  `on_config` hooks, because hooks set configvars.
- Xmake target flags are private unless marked `{public = true}`.

## Environment and artifacts

- Base repo: `/home/leonisauro/Develop/Lua/TermLib`.
- Interpreters: `build/interpreters/lua-5.{1,2,3}`, system `lua5.4`,
  `lua5.5`, `luajit`.
- ARM64 toolchain: `build/toolchains/arm64/root` (GCC 16.2.0, glibc
  sysroot), ARM64 Lua: `build/arm64/lua-5.3.6/src/lua`, wrapper
  `build/arm64/bin/lua`.
- Android: NDK `29.0.14206865`, Bionic Lua
  `build/android/lua-5.4.9/src/lua` (static), wrapper
  `build/android/bin/lua`, AVD `Android14` (not booted).
- Xmake reference: `build/xmake-ref/xmake-bundle-v3.1.3.linux.x86_64`,
  `build/xmake-home` (HOME; package cache and xmake-repo clone).
- External corpus clones: `build/corpus/external-g5/<name>`; results
  `build/corpus/g5/results.lua`; shared package cache
  `build/corpus/g5-cache`.

## Failures / blockers

- xmake-template: needs the C++ modules subsystem and a git-sourced package
  whose recipe builds with Xmake.
- Termux app, Android runtime sandbox and real devices: not validated.
- No hardware ARM64.

## Artifact manifest

- Checkpoints: `checkpoints/` (G1..G4, G5 partial, G5 packages).
- Benchmarks: `benchmarks/`, `docs/benchmarks.md`.
- Captures: `docs/captures/` (studio and per-dialog frames from real runs).
