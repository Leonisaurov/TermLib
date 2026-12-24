# Pending work

Precise list of what is not done, partial, or unverified. Nothing here is
claimed as implemented elsewhere in the docs.

## Product Engineering integration (current, 2026-12-24 UTC)

- **Q13 independent product validation is pending.** The integrated
  candidate (`integration/g10-luanc` merge `0653e01` + packaging fix
  `3e18505`) has its request in
  [Q13_PRODUCT_VALIDATION_REQUEST.md](Q13_PRODUCT_VALIDATION_REQUEST.md).
  Quality Lab's observed Q13 pins still name product `133a110`
  (pre-stabilization) and LuaNC `b9ef892`; they must repin the product to the
  integrated tree before Q13 can accept transactional installers. Q9/Q11/Q12
  verdicts are historical and unchanged. Release criteria:
  [RELEASE_READINESS.md](RELEASE_READINESS.md).
- **Conventional release is not authorized:** no merge to `main`, no tag, no
  publication. Exact clean-tree archive hashes/sizes/counts and integration CI
  runs are recorded in `PRODUCT_PROVENANCE.md` (excluded from archives).
- **LuaNC experimental:** Q12/Security Lab at standalone `007d5f4` confirmed
  SEC-007 (High) and SEC-008 (Medium), QA-003/035/036 open and
  `errors:46`/`gc:122` gaps; Q13 Security Lab evaluates remediation
  `b9ef892` (no verdict); owner branch tip `c50acb9` is not integrated.
  Strict AOT and Native Dynamic remain rejected.
- **LÖVE Android experimental candidate (unintegrated):**
  `feat/love-android-native` code `aa51255` / handoff docs `2107035`
  (`docs/ANDROID_NATIVE.md` on its branch) has owner CI `love-android` run
  `51664101263` green (x86_64 emulator + native APK audits, conventional
  reference) but no independent Quality Lab validation, no physical ARM64
  device execution, no ARM64 emulator claim, no coroutine+JNI probe and no
  release keystore policy. It is not in the integrated tree or any release
  claim; see [RELEASE_READINESS.md](RELEASE_READINESS.md).
- **Product limits retained:** POSIX shell/GNU tar/rename assumptions and
  unsupported Windows for LuaMake/distribution; Studio has no integrated PTY
  terminal; OSC 52 clipboard write is opt-in (deny by default) with no
  system clipboard read; Q13 reviews installer journal/symlink/lock
  confinement, process temp cleanup, PATH scan/probe cache and input fuzzing.
  SEC-005 action SHA pinning/compiler workflow permissions remain owner items.

## Generation 9 (open at this checkpoint)

- External corpus: 93 authentic projects ran in CI; 10 were Xmake-buildable
  under those conditions, 3 equivalent, 7 incompatible. All 7 incompatible
  projects were fixed and re-run selectively (6 full equivalent pairs and the
  LightUSD luamake build). The target of 30 distinct Xmake-buildable
  repositories is **not reached**: the consolidated count is 25 (26 with
  `ctxco`). The 63 Xmake configuration failures are mostly an asymmetric CI
  environment (the Xmake side lacks the package repository/system packages),
  so the next step is a symmetric re-run, not a luamake fix. Details in
  [external-projects.md](external-projects.md).
- LuaNC: the evaluator contract is published (`docs/luanc.md`,
  `tests/test_evaluator.lua`, `tests/luanc_contract.lua`) but the compiler
  backend is not integrated into main. Nothing from the LuaNC branch is
  merged.
- Distribution: 0.5.0-dev internal candidates exist under `build/dist` with
  SHA-256 manifests; nothing is published.
- Studio: the intermittent first-run failure of the final Ctrl-Q stage under
  concurrent load (recorded in `HANDOFF_G8`) is now **reproduced**: in ten
  sequential CI runs, run 9 ended with the Studio process still alive
  (`code None`) after Ctrl-Q while every earlier stage passed. The state
  before the quit was not captured yet, so no cause is attributed; the
  research job keeps the evidence and never turns the gate red.
- Benchmarks: the G9 micro-benchmarks and the luamake load timing were
  re-run on this host; the competitive Xmake comparison and the document
  storage comparison were not re-run (same host class, recorded in
  [benchmarks.md](benchmarks.md)).
- The long campaigns remain bounded (30 s in CI, minutes locally), not
  hours-long.

## Generation 7 (open at this handoff)

- Object cache: the local content-addressed cache is implemented and audited
  (`luamake/objcache.lua`, opt-in with `--objcache`). Portable keys
  (`--objcache-portable`) are implemented and tested across independent
  checkouts. The optional remote cache (`--remote-cache=URL`) is implemented
  over a directory or HTTP (GET/PUT through curl) with validated downloads
  and a remote index; it has no authentication (integrity, not
  authenticity), and a concurrent index update can lose a marker (a miss,
  never a wrong hit).
- C++ modules: two backends exist, selected by a real compiler probe: GCC
  (`-fmodules-ts`, implicit BMI cache) and Clang (explicit PCM per interface
  through `--precompile`, objects from the PCM, transitive `-fmodule-file`
  closure, partitions). Pending: exporting PCMs across dependency targets
  (imports are resolved within one target), header units, and the
  `xmake-template` project, which also needs a git-sourced package built by
  Xmake itself.
- External corpus: 13/14 at G7 (the same single incompatibility as G6). The
  expansion to at least 30 authentic projects is not done.
- Package SDK: the demo repository (`examples/repository/`) and a TermLib
  consumer exist; the documented recipe SDK, the security matrix and the
  full reproducibility checks are partial.
- TermLib framework: widget-owned resources and document transactions exist.
  Pending: more professional components (data grid/tree virtualization,
  forms with validation, command palette widget, diff and log viewers),
  advanced layout checks on tiny terminals, and the accessibility matrix.
- Studio: LSP definition navigation is asserted; project panels, session
  restore, multi-project workspaces and configurable keybindings are pending.
- New independent applications (beyond Studio, Notes, Files, Monitor): not
  developed yet.
- Distribution: no G7 release candidate or changelog yet; no rock published.
- Termux at this candidate: the device is reachable but had no Lua
  interpreter; see [portability.md](portability.md) for the exact state.

## Xmake interoperability

- External projects: **13/14** build with luamake without modifying their
  build files (all 14 build with Xmake 3.1.3 here). Only `xmake-template`
  remains: it needs the C++ modules subsystem (scanner, header units, BMI
  ordering) and a git-sourced package whose own recipe builds with Xmake.
  Table and per-project notes in [external-projects.md](external-projects.md).
- Package definitions: a subset of the Xmake package DSL is implemented.
  An API outside the subset fails with a clear diagnostic instead of being
  ignored (see the matrix in [xmake-compatibility.md](xmake-compatibility.md)).
- Git repository URLs for packages are rejected; a pinned archive is
  required.
- Only Xmake 3.1.3 was tested.

## TermLib editor

- The Editor stores its text in `document.indexed()` (persistent treap,
  4 KiB pieces, lazy line index, root-checkpoint undo); see the G6 handoff.
- Multi-cursor editing, display word-wrap (now word-aware), code folding and
  line bookmarks are implemented. Multiple non-contiguous selections per
  cursor, block (column) editing and incremental highlighter invalidation are
  not.
- Undo is one treap-root checkpoint per step, so a snapshot never copies the
  text and a multi-cursor edit is a single step.
- The widget benchmark covers 1k to 1M lines through the public API
  (`benchmarks/editor_bench.lua`); long-run resource behaviour is covered by
  `tests/soak.lua` and the section below.

### Memory growth under sustained editing (attributed and fixed)

`tests/soak.lua` repeats real Editor operations for a fixed duration and
samples the heap after a full collection. Attribution on the pre-fix tree
(Lua 5.4, 2000-line document, seed 1234, 20 s) split the 2.87 MB of heap
growth into roughly: **2.3 MB of current-tree fragmentation** (split/merge
churn leaves one new node and piece per edit: 4520 pieces for a 100 KB
document against 27 in a fresh tree), **0.45 MB of undo roots** (200
entries), **0.17 MB of segment data and string headers**, **32 KB of
newline caches** and the rest table overhead. The append-only segment list
was a retention pin, not the dominant consumer: it kept every inserted
segment alive forever, but the segments themselves were small.

Fix (every part is bounded per call):

- pieces reference their segment table directly, so a segment is collected
  with its last live piece (the append-only list is gone);
- `checkpoint()` roots are registered weakly and
  `Document:compact_segments()` rewrites live pieces in place, merging the
  byte ranges still reachable from **any** live root (external snapshots and
  undo/redo included) and reclaiming the dead bytes of partially used
  segments;
- `Document:defrag()` coalesces the current tree one window at a time with
  canonical CHUNK pieces and fresh balancing priorities;
- the Editor bounds history by entries (200) and by bytes
  (`max_undo_bytes`, 8 MB by default). When the byte budget is exceeded the
  oldest half of the undo history is discarded first, then the oldest redo
  entries; the current text is never discarded.

Same campaign with automatic compaction (Editor default), Lua 5.4:

| Duration | Operations | Heap first -> last | Last-quarter median | RSS |
| ---: | ---: | ---: | ---: | ---: |
| 20 s | 20 400 | 1.27 -> 1.88 MB | 1.89 MB | 4.7 -> 9.3 MB |
| 60 s | 34 600 | 1.27 -> 2.02 MB | 1.95 MB | 4.7 -> 9.5 MB |
| 120 s | 46 600 | 1.27 -> 2.09 MB | 2.01 MB | 4.7 -> 10.5 MB |
| 300 s | 68 600 | 1.27 -> 2.26 MB | 2.08 MB | 4.8 -> 12.9 MB |

The 300 s attribution at the end of the campaign: current tree 189 KB,
history 612 KB, 170 segments holding 109 KB (all live bytes, fully
compacted), 196 current nodes (fragmentation 7.3, bounded). The residual is
the intentionally retained undo history inside its byte budget, not a leak.
Compaction cost measured over a 60 s campaign: 22 calls, p50 4.03 ms,
p99 = max 11.12 ms (no long pause).

Without compaction the same 20 s campaign ends at 3.99 MB (last-quarter
median 3.93) and fails the leak threshold. A 2000-line document under a
bounded history plateaus around 2 MB of heap; unlimited snapshots or an
unbounded history still retain memory by design. RSS is higher than the Lua
heap because of allocator retention, not live Lua objects. A heap/RSS trend
chart for the 60 s campaign is generated from the CSV samples with
`tools/memory_chart.lua` and stored at `docs/captures/soak-memory.svg`.

## luamake

- MSVC/Windows, precompiled headers, code-generation rules and several DSL
  functions remain unsupported (see the matrix). Response files are
  supported (`@file` when a command line exceeds the threshold).
- Process cancellation cannot trap SIGINT in pure Lua; descendants that
  leave the process group are outside the guarantee (documented in
  [process.md](process.md)).
- Package source builds are native luamake only up to fetch/verify/extract/
  resolve/install; recipes that invoke cmake/make/autoconf/meson are
  interoperability and are labelled as such.
- Development dependencies and optional-dependency subtree pruning are
  partial; remote repositories were verified against a local HTTP server
  and the local xmake-repo clone, not arbitrary internet mirrors.
- LuaRocks package format is documented as incompatible; no rock was
  published.
- The object cache is implemented (`luamake/objcache.lua`, opt-in with
  `--objcache`): content-addressed entries, exact identity, atomic publish,
  integrity checks, LRU budget and inspection commands. Cross-project reuse
  works when the relative layout and flags are identical (a shared
  `--objcache-dir`); `--objcache-portable` normalizes checkout paths and the
  compiler identity so independent checkouts can share artifacts. An optional
  remote cache (`--remote-cache=URL`, directory or HTTP) reuses entries
  between installations with validated downloads and a remote index; it is
  untrusted input (integrity, not authenticity) and never fails a build. The
  soak campaign (`tests/soak_luamake.lua`) covers
  clean/incremental builds, header and flag changes, failed compiles, corrupt
  caches, interrupted builds, concurrent builds (same and independent
  projects) and special paths; install/uninstall stays covered by the package
  suite.

## Studio

- Global search, target inspector, dependency graph and package list are
  implemented; package install/update runs asynchronously through luamake.
- Git integration is read-only (status, diff with hunk navigation, history,
  external-change detection through `editor:changed_on_disk`).
- No integrated terminal emulator (the output panel is stdout/stderr and is
  presented as such).
- No system clipboard read; clipboard copy is explicit/opt-in through OSC 52
  (`TERMLIB_OSC52=allow`, deny by default; `Alt-C` or palette `copy`) and has
  no readback API. Keybindings are configurable per project in
  `.luamake/studio.lua` (`keys`).
- `tests/studio_e2e.py` drives the real PTY flow, including the symbols
  outline (Alt-O). LSP definition navigation and LSP hover are exercised
  manually; the command palette is not driven by the E2E, so the LuaNC
  backend toggle (`luanc-backend`) is covered by `tests/test_studio.lua`
  only. Building the symbols test showed that a lone ESC is resolved after
  the terminal read timeout: the E2E must leave at least that interval
  between an ESC and the next key (the dialog-close stages nearer than that
  can be merged into one escape sequence).

## Portability

- Termux on the real device (SM-G781U, Android 13, arm64) is **reachable**
  through `tx` but was not revalidated at the final G6 candidate: the device
  currently has no Lua interpreter installed (`command -v lua5.4 lua` is
  empty) and `pkg install lua54` timed out (the surviving package processes
  were killed). The reproducible commands are `tools/termux-validate.sh`; the
  last recorded run (349 passed, 4 documented skips, 4 pty scenarios) belongs
  to an earlier revision and is not attributed to this HEAD.
- ARM64 Linux is verified under QEMU emulation only (no hardware), and that
  matrix is CI-only by the user's decision: QEMU is never run on this host.
  See [portability.md](portability.md).
- macOS, Windows, BSD: untested.
- Fengari: not run.

## Benchmarks

- Competitive luamake vs Xmake timings exist for the scenarios in
  [benchmarks.md](benchmarks.md) (`7edd7f6`); they are not re-run per commit.
- The Editor and build-engine soaks now cover long-run resource behaviour
  (`tests/soak.lua`, `tests/soak_luamake.lua`); they are bounded campaigns,
  not hours-long ones.
- Document benchmarks remain medians of a few runs on one machine; the soak
  adds percentiles for compaction only.

## Distribution

- No rock was published; the `luamake` name still conflicts with an existing
  project (rename alternatives are listed in distribution.md).
- G8 built and verified **internal** distribution candidates
  (`tools/dist.lua`, `build/dist/*.tar.gz` with SHA-256 manifests); nothing is
  published. The independent applications and the local package repository
  are still pending, so the candidates do not yet include them.
