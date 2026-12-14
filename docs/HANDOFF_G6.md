# Handoff G6

Persistent state for generation 6. Updated after every verifiable unit of
work. The source of truth for the handoff; a continuation prompt may be
older than this file.

## Current state

- Start: `8159584` (G5 final relay), clean tree, branch `main`.
- HEAD at the final freeze: `81a9fda` (final audit conditions closed). The
  commit after it records this checkpoint. Relay-3 history: `5531f1b`
  (start), `a301adf` (compaction), `acd375a` (audit findings + compiler
  identity + luamake soak), `6d9eb2e` (relay-3 evidence + CI workflow),
  `0e2123b` (first final checkpoint), `293b2b5`/`19e3311` (captures, LuaJIT
  soak), `b4f5dcb` (external re-run), `81a9fda` (final audit). The previous
  relay produced `a24b50a` (Lua 5.1/5.2 hash syntax), `a9d2e17` (hot-path
  optimizations), `3c15520` (benchmark harness), `7edd7f6` (luamake vs Xmake
  results), `f4708d8` (indexed search), `165232b` (G5/G6 editor results),
  `9fdb879` (package end-to-end flows), `dd8fe7f` (rockspec), `b44282c`
  (editor soak), `bbe53df` (final matrix) and `5531f1b` (docs). Earlier G6
  relays: `dc57698` (Termux), `e4012f0` (recovery + module probe), `d1e47ec`
  (LSP).
- Active milestone: finishing G6. G7 has not started.
- Work consolidated by the current relay: the uncommitted
  `luamake/util.lua`, `luamake/cache.lua`, `benchmarks/competitive.py` and
  new `benchmarks/make_project.py` are audited, tested and committed.
- Checkpoints:
  - `checkpoints/termlib-gen5-relay2.tar.gz`, 222 files,
    SHA-256 `0527364d08004cf60c25582ea7d46abe3d7e715477e42067a67c8cc0f34ce79f`.
  - `checkpoints/termlib-gen6-partial.tar.gz`, 206 files (source only: no
    build outputs, caches, `.git` or nested checkpoints),
    SHA-256 `ad93b637627eef379605cca3a0afef7b32921c3e389e74f385f5eabdddc4a3a1`,
    per-file manifest `termlib-gen6-partial.manifest`. Taken before
    consolidating the uncommitted G6 work.
  - `checkpoints/termlib-gen6-relay2.tar.gz`, 208 files, same exclusions,
    SHA-256 `7baf30b3460764e16fcc424759aae601426a609ca095019e2cf59bb1c402276d`,
    per-file manifest `termlib-gen6-relay2.manifest`. Taken before
    consolidating the benchmark harness and the util/cache optimizations.
  - `checkpoints/termlib-gen6-relay3.tar.gz`, 239 files (source only),
    SHA-256 `b36e5a66c36a9956d73e6a808e8c59b8a8cbd4d09abe41e02465c7b4ae4fd2a5`,
    per-file manifest `termlib-gen6-relay3.manifest`. Frozen at `5531f1b`
    (clean tree) at the start of the final G6 relay; restored into an isolated
    directory and its suite passed (363).
  - `checkpoints/termlib-gen6-final.tar.gz`, 253 files (source only),
    SHA-256 `0faf87454eb13b2897473e9d14e93b43b5259afad5b6c63b5d134f097f5094f9`,
    per-file manifest `termlib-gen6-final.manifest`. Taken from the tree at
    `81a9fda`, restored into an isolated directory and executed there
    (390 passed). The manifests and checksums are tracked; the archives are
    local-only.

## Verification at the G6 recovery point

| Check | Result |
| --- | --- |
| `lua5.4 tests/run.lua` | 363 passed, 0 failed, 0 skipped |
| `lua5.5 tests/run.lua` | 363 passed, 0 failed, 0 skipped |
| `luajit tests/run.lua` | 363 passed, 0 failed, 0 skipped |
| Lua 5.1.5 / 5.2.4 / 5.3.6 (built locally) | 363 passed, 0 failed each |
| `CXX=clang++ lua5.5 tests/run.lua` | 359 passed, 0 failed, **3 skipped** (C++ modules: Clang backend not implemented) |
| Termux real device (Lua 5.4.9, Clang 21.1.8) | 359 passed, 0 failed, 4 skipped |
| PTY scenarios (host and Termux) | 4 passed each |
| ARM64/Bionic under QEMU | CI only: the user decided cross-architecture runs are not executed on this host |

The 4 skips are always listed by the harness: 3 C++ modules (Clang backend not
implemented) and 1 Rust extension (no `rustc`).

Distribution: the packaged archive was unpacked in an unrelated directory,
built, its full suite passed (363), an isolated prefix install loaded
`require("termlib")` from an unrelated directory and uninstalled to 0 files;
the regenerated rockspec (49 modules) installs and removes a rock in an
isolated LuaRocks tree.

Since `a9d2e17` (hot-path optimizations), a no-op build of a 61-source C
project takes ~45 ms instead of 545 ms and spawns 6 external processes
instead of 259. `3c15520` adds the competitive benchmark harness
(percentiles, raw JSON, artifact equivalence, jobs sweep).

The harness now reports `PASS/FAIL/SKIP` separately and lists every skip with
its name and reason; a missing precondition can no longer turn into a silent
pass. The C++ module probe compiles a real interface unit, records the
compiler identity and version, and distinguishes "Clang backend not
implemented" from "toolchain without effective support".

## G6-A baseline reproduced

| Check | Result |
| --- | --- |
| Six interpreter families (5.1.5, 5.2.4, 5.3.6 built; 5.4.9, 5.5.1 system; LuaJIT) | 328 passed, 0 failed each (G5 suite) |
| ARM64 Linux glibc under QEMU (Lua 5.3.6) - recorded in an earlier relay, not run on this host | 328 passed, 0 failed |
| Android ARM64 Bionic under QEMU (NDK Lua 5.4.9) - recorded in an earlier relay, not run on this host | 328 passed, 0 failed |
| Real PTY scenarios | 4 passed |
| Differential corpus (self-authored) | basic 41/41, advanced 5/6, legacy external 0/5 |
| External corpus (14 authentic projects) | Xmake 14/14, luamake 13/14, equivalent 13/14 |

The suite is now **352 tests** and passes on the interpreters available on
this host (5.4, 5.5, LuaJIT); the 5.1/5.2/5.3 builds must be recreated for the
final matrix.

*(Historical totals in this file are from earlier G6 relays; the final G6
candidate is 390 tests. The G7 baseline is recorded in HANDOFF_G7.md.)*

## G6-E (indexed editor) - done

- `Editor` stores its text in `document.indexed()`; cursors stay in
  (line, grapheme column) and byte offsets are derived explicitly.
- Undo is one treap-root checkpoint per step (`checkpoint`/`restore`), so a
  snapshot never copies the text; multi-cursor edits are one step.
- `document_indexed` pieces are capped at 4 KiB, each with a lazy newline
  index; inserted text lives in segment tables instead of one growing
  string, and the relay-3 compaction reclaims the dead bytes and drops
  unreferenced segments (see below). This fixed real O(n) line lookups.
- `tests/fuzz_editor.lua`: reproducible seeds over edits, moves, selections,
  multi-cursor inserts, undo/redo and Unicode, compared with a plain-string
  model; failures preserved under `build/fuzz-editor-failures/`.
- `benchmarks/editor_bench.lua` measures the widget itself.

Through the real widget (Lua 5.5, x86_64), G5 editor vs G6 editor:

| lines | open G5 | open G6 | edit+undo G5 | edit+undo G6 | save G5 | save G6 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 1k | 0.0056 | 0.0014 | 0.0002 | 0.0002 | 0.0039 | 0.0001 |
| 10k | 0.0546 | 0.0139 | 0.0012 | 0.0002 | 0.0375 | 0.0012 |
| 100k | 0.5485 | 0.1427 | 0.0125 | 0.0002 | 0.3509 | 0.0166 |

G6 at 1M lines: open 1.51 s, draw 8 ms, edit+undo 0.4 ms, search 68 ms,
scroll 1 ms, save 0.19 s, Lua heap 64 MB, peak RSS 264 MB. Search regressed
against G5 (7 ms -> 14 ms at 100k lines) and the 264 MB peak RSS is still
unexplained; both are open investigations, not accepted costs.

## G6-L (Xmake compatibility) - partial

- Git-sourced packages: clone, pinned ref/commit, commit recorded in the
  package metadata and lockfile; lockfile commit is checked out on reuse.
- `package.tools.xmake` interoperability implemented and recorded as an
  external engine (a package recipe delegating to Xmake is interoperability,
  like the CMake recipes).
- Dotted module resolution (`actions.configure` as a function inside
  `actions.lua`) and module-name hooks for `on_config`/`after_build`/`on_run`.
- Code generators (`add_generator`) with declared inputs/outputs, content
  invalidation, ordering, compile_commands integration and failure cleanup.
- C++ modules for GCC interface units (topological order, BMI cache,
  importer invalidation). Clang is reported as "backend not implemented",
  never as "the toolchain has no modules".
- `xmake-template` still builds its git/Xmake package and loads its modules,
  then blocks on `import('core.project.config')` and the rest of Xmake's
  target API. It remains the one incompatible project (13/14).

## Relay 3 progress

- R3-M0 done: `5531f1b` frozen as `checkpoints/termlib-gen6-relay3.tar.gz`
  (239 files, SHA-256
  `b36e5a66c36a9956d73e6a808e8c59b8a8cbd4d09abe41e02465c7b4ae4fd2a5`,
  manifest `termlib-gen6-relay3.manifest`), restored and executed (363).
- R3-M1 done: attribution of the soak growth (see `docs/pending.md`):
  current-tree fragmentation 2.3 MB, undo roots 0.45 MB, segment data and
  headers 0.17 MB, newline caches 32 KB. The append-only segment list was a
  retention pin, not the dominant consumer.
- R3-M2/M3 done in `a301adf` and hardened in `acd375a`: pieces reference
  their segment directly, checkpoints are registered weakly and released
  explicitly, `compact_segments()` rewrites live pieces in place with a
  per-call byte budget, `defrag()` coalesces one window per call, and the
  Editor has a byte budget for history plus automatic bounded compaction.
- R3-M4 done: the 1M-line editor benchmark still reads open 1.469 s, draw
  8 ms, edit+undo 0.2 ms, search 3 ms, scroll 1 ms, save 0.242 s, heap
  63.2 MB, peak RSS 270.7 MB (`lua5.5 benchmarks/editor_bench.lua ...`).
- R3-M5 partial: `tests/soak_luamake.lua` covers clean/incremental builds,
  header and flag changes, failed compiles, corrupt caches, interrupted
  builds, concurrent builds (same and independent projects) and special
  paths. 60 s campaign: 279 operations, all 8 scenarios pass, heap
  340 -> 358 KB, RSS 3.6 -> 4.2 MB. Cache audit: the compile signature now
  includes the compiler identity (`--version`), closing an in-place upgrade
  hole; a content-addressed object cache is G7 design.
- R3-M6 done: `e6c9cb8` adds read-only Git integration (status, diff with
  hunk navigation, history, external-change detection) and
  `tests/studio_e2e.py`, a real-PTY flow that passes 16 checks: explorer
  navigation, multi-cursor edit + undo verified on disk, global search,
  completion, targets, dependency graph, a real broken build with a
  diagnostic, fix + rebuild, editing during an external run, run output,
  cancellation, Git status and a diff hunk.
- R3-M7 partial: basic differential corpus 41/41 compatible at this HEAD;
  external corpus not re-executed at this HEAD (last full run `bbe53df`:
  Xmake 14/14, luamake 13/14). CI matrix prepared in
  `.github/workflows/matrix.yml` and **not executed**.
- R3-M8 partial: distribution re-verified at this candidate (archive built
  and tested in isolation: 390; install/load/uninstall: 0 files; LuaRocks
  make/load/remove). Termux is blocked: the device is reachable but has no
  Lua interpreter and `pkg install lua54` timed out.
- Final interpreter matrix at this candidate: **390 passed, 0 failed** on
  Lua 5.1.5, 5.2.4, 5.3.6, 5.4.9, 5.5.1 (built locally) and LuaJIT.
- Independent adversarial review (`critico`, mode B) of the compaction
  confirmed four defects (stale redo after disabling history, per-segment but
  unbounded per-call segment work, redo-only history budget, single-pass
  trimming) plus one open question (`_group_root` not in the live roots).
  All five were fixed and covered by tests in `acd375a`.
- Incidental defect found by the extended document fuzz and fixed: an undo
  that reached an empty document lost its redo entry because `nil` cannot
  live in a Lua array (empty-root sentinel added).

- Final adversarial review of the candidate (`critico`, mode B, at
  `6d9eb2e`): approve with conditions. The conditions were fixed afterwards:
  `soak_luamake` now fails when a scenario never ran or the Lua heap grows
  beyond max(2 MB, 50 %); `compact_segments` charges its byte budget only for
  segments it actually rebuilds, so a small budget always makes progress and
  the test asserts `deferred == 0`; `tests/studio_e2e.py` now asserts the
  global search output, that completion really inserted text, and that only
  one run finished with exit 0 (the other was cancelled). The soak duration
  is documented as CPU time, and the QEMU rows in the G6-A table are labelled
  as recorded evidence from an earlier relay.

## Decisions

- Keep G5 (`8159584`) as the stable baseline; all G6 work is small commits on
  top, with checkpoints before risky milestones.
- The Editor keeps its public API (line/grapheme coordinates) while the
  storage changes; `self.lines` is gone (it was internal; no caller outside
  the widget used it).
- Generated sources are literal `add_files` entries declared by a generator;
  missing explicit files are still dropped otherwise.
- C++ modules support is a documented GCC subset, not a claim of full
  toolchain coverage.
- A skip is only for a missing precondition and is always reported with its
  name, capability, probe result and platform; a defect stays a failure.

## Final relay (relay 3) micro-milestones

Each milestone is committed and this file is updated before the next one.

| ID | Work | Acceptance |
| --- | --- | --- |
| R3-M0 | Freeze `5531f1b` | Clean tree, checkpoint `relay3` with full SHA-256, restored suite 363 |
| R3-M1 | Attribute the soak growth | Instrumented breakdown per retention class (visible, undo roots, snapshots, unreachable segments, indexes, caches, interpreter) on the same seed/load |
| R3-M2 | Segment reclamation | Pieces reference their segment directly, checkpoints are registered weakly, `document:compact()` rewrites live pieces in place; content invariant before/after, undo/redo and external snapshots survive |
| R3-M3 | History budget + incremental compaction | Documented policy, bounded history, bounded work per call (no long pauses), soak heap stabilizes after warm-up |
| R3-M4 | Editor benchmark parity | 1M-line open/edit/undo/search/save and heap/RSS compared with the pre-compaction numbers; any trade-off quantified |
| R3-M5 | luamake soak + object cache audit | Reproducible campaigns, integrity checks, cache-key analysis; design handed to G7 if too large |
| R3-M6 | Studio E2E + Git | Real PTY flow with authentic captures |
| R3-M7 | External corpus + CI preparation | Functional validation table; cross matrix prepared, classified as not executed without CI |
| R3-M8 | Packages + Termux + distribution | Recovered package evidence, final Termux run, independent installs, final checkpoint restored |

## Close of relay 3

The G6 candidate is consolidated at `6d9eb2e` (plus the docs commit that
records the final checkpoint): 390/0/0 on the six interpreter families,
Studio PTY E2E 16/16, distribution re-verified, final checkpoint restored and
executed. G7 has not started.

Explicitly not closed, with the reason:

- Termux at the final candidate: device reachable but no Lua interpreter,
  `pkg install lua54` timed out (see `docs/portability.md`).
- External corpus full re-run: not executed at this HEAD; last full run at
  `bbe53df` (Xmake 14/14, luamake 13/14); the basic differential subset is
  41/41 at this HEAD.
- Cross-architecture matrix: prepared in `.github/workflows/matrix.yml` and
  not executed (no authorized remote; QEMU is never run on this host).
- LSP definition navigation: exercised manually, not asserted by the E2E
  script.

## Next concrete action

1. Re-run `tools/termux-validate.sh` on the device once its Lua toolchain is
   installed again.
2. Execute the CI matrix after an authorized push.
3. G7 work (content-addressed object cache, Clang C++ modules backend) is
   designed but not started.
