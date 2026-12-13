# Handoff G5

Persistent state for whoever continues generation 5. Update after every
milestone and before large operations. This file is the source of truth for
the handoff; a continuation prompt may be older than it.

## Current state (second G5 relay, after package consolidation)

- HEAD: `36f43ad` (Studio inspection views). Commits this relay, oldest first:
  - `f07f82d` indexed hybrid document (TermLib)
  - `8600d05` compile_commands.json, public flags, option semantics
  - `587b8df` add_files `|` exclusions
  - `1e7d05b` exclusion tail matching
  - `06599e4` multi-cursor editor
  - `d6c925a` project modules, configure checks, build-time config files
  - `a02e16b` Studio global search
  - `36f43ad` Studio target/graph/package views + Escape-to-close dialogs
- Working tree: documentation updates only (this file, external-projects.md).
- Checkpoints:
  - `checkpoints/termlib-gen5-packages.tar.gz` (215 files, SHA-256
    `ba975224b984d6a36ec71f9b3781902f57e0e449071c8cf6609f2700ab24470d`)
    is the pre-commit recovery point of the package work.
  - `checkpoints/termlib-gen5-partial.tar.gz` (208 files,
    `05439811d0fb5ae258b1741258e389b5946c535a2f6a5ef1f64329443004c0bc`).

## Milestone state

### G5-R (recovery) - done

- G4 checkpoint SHA-256 verified and restored in isolation: 289 tests.
- Process engine: status-file race and process-group cancellation fixed;
  deterministic regressions.
- 297 tests on six interpreter families before the later features.

### G5-P (packages) - consolidated

- add_packages (target/project), add_requires configs/optional/system,
  inline and Xmake-repo package definitions, backtracking resolver,
  source builds in a subprocess, SHA-256, safe tar/zip extraction, shared
  cache, pkg-config/host-Python system packages, lockfile with configs.
- External corpus after consolidation: **13/14 equivalent builds**
  (all 14 build with Xmake 3.1.3 here). The remaining project,
  xmake-template, needs the C++ modules subsystem and a git-sourced package
  whose recipe builds with Xmake. See docs/external-projects.md.
- tbox builds end to end: its `check_interfaces` module runs as a project
  script module with real compiler probes.
- Interoperability is labelled: CUnit is built by its CMake recipe;
  raylib comes from pkg-config; pybind11 includes come from the host Python.

### G5-C (builder tools)

- compile_commands.json exported (all native sources, real argv, absolute
  directory, deduplicated, deterministic) and tested.
- Public `{public = true}` flag propagation implemented.
- Still pending: response files, code-generation rules, toolchain-change
  invalidation tests, language-rule extensibility (see pending.md).

### G5-E (editor / framework)

- Indexed hybrid document `document.indexed()`: persistent treap piece
  table + line index, grouped undo/redo, O(log n) offset/line lookup.
  Randomized reference-model test (400 ops), 1 MB line, CRLF, line/col.
- Editor: multi-cursor editing (Ctrl+click), display word-wrap (`wrap`).
- Still pending: editor storage migration to the hybrid document, word
  boundary wrap, block editing, incremental highlight invalidation.

### G5-S (Studio)

- Global project search (Ctrl-F), target inspector (Ctrl-T), dependency
  graph (Ctrl-G), package list with update action (Ctrl-K); public
  `luamake/inspect.lua`; Escape closes dialogs from any focused child.
- Captures regenerated from real headless runs in `docs/captures/`.

## Next concrete action

1. Run the final six-interpreter matrix and refresh docs/testing.md.
2. Update docs/benchmarks.md with the document benchmark (running).
3. Continue G5-Q: competitive luamake vs Xmake benchmark, fuzzing soak,
   distribution verification.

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

## Environment and artifacts

- Base repo: `/home/leonisauro/Develop/Lua/TermLib`.
- Interpreters: `build/interpreters/lua-5.{1,2,3}`, system `lua5.4`,
  `lua5.5`, `luajit`.
- ARM64 toolchain: `build/toolchains/arm64/root` (GCC 16.2.0, glibc
  sysroot), ARM64 Lua: `build/arm64/lua-5.3.6/src/lua`, wrapper
  `build/arm64/bin/lua`.
- Xmake reference: `build/xmake-ref/xmake-bundle-v3.1.3.linux.x86_64`,
  `build/xmake-home` (HOME; package cache and xmake-repo clone).
- External corpus clones: `build/corpus/external-g5/<name>`; results in
  `build/corpus/g5/results.lua`; shared package cache
  `build/corpus/g5-cache`.
- Android: `ANDROID_HOME=/home/leonisauro/opt/android-sdk`, NDK
  `29.0.14206865`, AVD `Android14`, `adb` present.

## Reproduction commands

```sh
lua5.4 tests/run.lua
build/interpreters/lua-5.1.5/src/lua tests/run.lua        # same for 5.2, 5.3
lua5.5 tests/run.lua ; luajit tests/run.lua
python3 tests/pty_test.py
lua5.4 corpus/runner.lua
LUAMAKE_XMAKE_REPO=$PWD/build/xmake-home/.xmake/repositories/xmake-repo \
LUAMAKE_PACKAGE_CACHE=$PWD/build/corpus/g5-cache LUAMAKE_PREFER_SYSTEM=1 \
  lua5.4 corpus/external_runner.lua
lua5.4 tests/stress_paths.lua 18
lua5.4 tools/termux-check.lua
lua5.4 benchmarks/document_bench.lua
PATH=$PWD/build/toolchains/arm64/root/usr/bin:$PATH \
ARM64_SYSROOT=$PWD/build/toolchains/arm64/root lua5.4 tests/cross/arm64/verify.lua
PATH=$PWD/build/toolchains/arm64/root/usr/bin:$PATH LUA=$PWD/build/arm64/bin/lua \
  build/arm64/bin/lua tests/run.lua
```

## Test log

| Check | Result | State |
| --- | --- | --- |
| six interpreter families | 297 each | before editor/Studio features |
| Lua 5.4 after all features | 324 passed | working tree |
| ARM64 QEMU suite | 297 passed | before editor/Studio features |
| pty scenarios | 3 passed | before editor changes |
| stress 18 + 4x6 | 18 + 24 passed | before latest changes |
| differential basic/advanced | 41/41, 5/6 | unchanged |
| external corpus | 13/14 equivalent | full runner, current packages |
| G4 checkpoint restore | 289 passed | verified |

The final matrix on all six interpreters must be re-run after the editor and
Studio changes.

## Failures / blockers

- xmake-template: C++ modules subsystem (large) and a git-sourced package
  whose recipe builds with Xmake.
- Android/Termux: no authentic validation yet.

## Artifact manifest

- Checkpoints: `checkpoints/` (G1..G4, G5 partial, G5 packages).
- Benchmarks: `benchmarks/`, `docs/benchmarks.md`.
- Captures: `docs/captures/`.
