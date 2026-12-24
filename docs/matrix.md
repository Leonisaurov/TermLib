# G11 verification matrix

Branch `integration/g10-luanc` (PR #1). PASS means the command ran and
succeeded on this branch; a documented limitation is named, never counted as
PASS.

| Item | Status | Evidence | Commit |
| --- | --- | --- | --- |
| LuaMake contract, four modalities | PASS | g10 workflow 50773221605: conventional, native, native + LuaNC backend and native with every interpreter masked, each exactly 22/22, exit 0, no tolerated failure | bc6a7b2 |
| Native distribution | PASS | g10 workflow 50773221605: built and verified, installed with the artifact's own installer, unpacked tree deleted, prefix relocated, C and Lua projects, package from a local repository, `luanc-run`, explicit AOT, six apps on a PTY (expected marker, reaction to a key or resize, exit 0, termios restored, idle CPU 0-7%), complete uninstall to empty | bc6a7b2 |
| Studio E2E repeated | PASS | ten runs green in 50773221605 after the EOF-wait race fix (the app closes the terminal before the LSP shutdown; the test polled too early). The mandatory single Studio E2E runs in the matrix job | bc6a7b2 |
| TermLib suite (six families) | PASS | matrix run 50773229507: six Lua families, Studio E2E, real terminals, ARM64 glibc and Bionic | bc6a7b2 |
| External corpus (30 pinned) | 23 equivalent of 30 | final campaign 50790488715 on the code-final commit: 27 Xmake-buildable, 24 LuaMake-built, 23 equivalent; the other 7 causes are in `external-projects.md`. `raylib-xmake-starter` was equivalent in two earlier rounds (union: 24) | 5c6d516 |

# G10 verification matrix

Branch `integration/g10-luanc`. PASS means the command ran and succeeded on
this branch; a documented limitation is named, never counted as PASS.

| Item | Status | Evidence | Commit |
| --- | --- | --- | --- |
| TermLib suite (Lua 5.4) | PASS | `lua tests/run.lua`: 696 passed, 0 failed | 615d63d |
| TermLib suite (six families) | PASS | matrix run 50725430426: all six Lua families, Studio E2E, real terminals, ARM64 glibc and Bionic | 489aecf |
| LuaNC unit suite | PASS | `lua5.4 compiler/tests/run_tests.lua`: 93 passed | 615d63d |
| LuaNC differential | PASS | `lua5.4 compiler/tests/run_differential.lua`: 24 passed | 615d63d |
| LuaNC Native Dynamic | PASS | `lua5.4 compiler/tests/run_dynamic_tests.lua`: 5 passed | 615d63d |
| LuaMake contract, conventional | PASS | `tests/luanc_contract.lua`: 22/22 | 615d63d |
| LuaMake contract, native + LuaNC backend | PASS | `tools/g10_native_contract.lua`: 22/22 | 615d63d |
| LuaMake contract, plain native | PARTIAL | 20/22: the two dynamic-require checks need `package.path` search (L-007) | 615d63d |
| Native with every interpreter masked | PARTIAL | no interpreter invoked; same two L-007 checks | 615d63d |
| Native applications | PARTIAL | six compile and render on a PTY; none exits on a key (runtime `io.stdin:read` does not block) | 615d63d |
| ARM64 Bionic | PASS | run 50725430426 (the earlier failure was the test fixture's `/bin/sh`, now the real shell) | 489aecf |
| External corpus (30 pinned) | 22 equivalent of 30 after the fixes | `corpus/g10_manifest.lua`, campaign 50710840593; remaining causes in `external-projects.md` | 108f486 |
| Security audit | PASS (2 partials documented) | `docs/G10_SECURITY_AUDIT.md` | 615d63d |
| Performance comparison | PASS | `docs/benchmarks.md` G10 table: native 28 ms, interpreted 30 ms, Xmake 266 ms on the same C project; RSS not attributable with the local harness | 5ef9060 |
| Studio repeated E2E | REPRODUCED, CAUSE NOT ATTRIBUTED | ten sequential runs in CI: run 9 failed at the final Ctrl-Q (process alive, code None) | 69ae5c6 |
| Native distribution | PASS | `termlib-native-0.5.0-dev.tar.gz`: 41 files verified; install, consumer C build+run without PATH setup, uninstall leaves 0 entries | a109118 |

# G9 verification matrix

Every row was executed on this tree unless it says otherwise. PASS means the
command ran and succeeded; SKIP and NOT RUN are never counted as PASS. The
commit column reads "G9-Final" for rows produced on the final checkpoint
(the tag names the pushed commit).

## Core matrix (G9)

| Item | Status | Evidence | Commit |
| --- | --- | --- | --- |
| Lua 5.1.5 | PASS | `tests/run.lua`: 686 passed, 0 failed | G9-Final |
| Lua 5.2.4 | PASS | 686 passed (a sandbox bug in `load_data` was found and fixed here) | G9-Final |
| Lua 5.3.6 | PASS | 686 passed | G9-Final |
| Lua 5.4.9 | PASS | 686 passed | G9-Final |
| Lua 5.5.1 | PASS | 686 passed | G9-Final |
| LuaJIT 2.1 | PASS | 686 passed | G9-Final |
| LuaNC evaluator contract | PASS | `tests/test_evaluator.lua` on all six families | G9-Final |
| LuaNC end-to-end contract | PASS | `tests/luanc_contract.lua`: 22 passed, 0 failed | G9-Final |
| PTY scenarios | PASS | `python3 tests/pty_test.py`: 4/4 | G9-Final |
| Studio E2E (real PTY) | PASS | `python3 tests/studio_e2e.py`: all stages, clean Ctrl-Q | G9-Final |
| Package repository/SDK | PASS | `examples/repository/demo.lua`: 12 steps, 0 failed | G9-Final |
| External corpus (G9 CI) | 93 examined, 10 Xmake-buildable, 3 equivalent, 7 incompatible | run 50599035585 artifacts; see `external-projects.md` | G9-Final |
| Corpus acquisition goal | 30 distinct Xmake-buildable repositories (union across campaigns) | consolidated union; conditions differ per campaign, no rate is claimed | G9-Final |
| Seven G9 incompatibilities | PASS (fixed) | 5 full equivalent pairs + LightUSD and cpu_offline_renderer luamake builds after the fixes | G9-Final |
| Corpus consolidation | PASS | `tools/corpus_consolidate.lua`: 115 unique (repo, commit) entries, no pooled denominators | G9-Final |
| Distribution TermLib 0.5.0-dev | PASS | `MANIFEST.sha256`: 377 files; suite inside the archive passes | G9-Final |
| Distribution luamake 0.5.0-dev | PASS | 73 files; install 30, build+run a C project, uninstall leaves 0 entries | G9-Final |
| LuaRocks rockspec 0.5.0-1 | PASS | isolated tree install, load from an unrelated dir, clean remove | G9-Final |
| Remote object cache + authenticated origin | PASS | `test_remote_cache` in the suite | G9-Final |
| Constant-time tag comparison / credential redaction | PASS | `test_remote_cache` adversarial cases | G9-Final |
| Editor G9 (replace all in place, all occurrences, multi-cursor, rectangular) | PASS | `test_widgets2` G9 blocks | G9-Final |
| Studio G9 (keybindings, panel persistence, buffer recovery) | PASS | `test_studio` G9 blocks + E2E | G9-Final |
| Fuzz/soak in CI | EXTENDED | `matrix.yml`: document fuzz 30x600, editor fuzz 20x500, editor soak 30 s, build soak 30 s | G9-Final |

# G8 verification matrix

Every row is executed unless it says otherwise. Results are associated with
the commits they were produced on; the tree keeps moving, so a row is only as
fresh as its commit. PASS means the command ran and succeeded here; SKIP and
NOT RUN are never counted as PASS.

## Core matrix

| Item | Status | Evidence | Commit |
| --- | --- | --- | --- |
| Lua 5.1.5 | PASS | `tests/run.lua`: 627 passed, 0 failed | `56276c1` |
| Lua 5.2.4 | PASS | 627 passed | `56276c1` |
| Lua 5.3.6 | PASS | 627 passed | `56276c1` |
| Lua 5.4.9 | PASS | 627 passed | `56276c1` |
| Lua 5.5.1 | PASS | 627 passed | `56276c1` |
| LuaJIT 2.1 | PASS | 627 passed | `56276c1` |
| Unicode 15.1.0 official | PASS | 1187 conformance cases inside the suite | `028e693` |
| PTY scenarios | PASS | `python3 tests/pty_test.py`: 4/4; 12 consecutive runs without a failure after the Studio search fix | `7ecf122` |
| Studio E2E (real PTY) | PASS | run 50464146581 (CI, all 9 jobs green) and locally | `232a9f6` |
| LSP | PARTIAL | definition navigation exercised manually only | - |
| Fuzz campaign | NOT RUN this session | last recorded campaign belongs to an earlier generation | - |
| Soak campaigns | PASS | `tests/soak.lua 20` on 5.2: 1.42 MB growth (limit 2); 60 s: 1.45 MB with a plateau (last-quarter median 3.23 MB vs last 3.21 MB) | `0e5e137` |
| DB Explorer independent | PASS | installed-prefix PTY run (G8-Apps1-independence) | `1629736` |
| Log Viewer independent | PASS | installed-prefix PTY run, `LUA_PATH=PREFIX/lib` | `de28d98` |
| Local package repository | PASS | `examples/repository/demo.lua`: 12 steps, 0 failed | `f93b8b6` + fixes `028e693` |
| Packages (unit) | PASS | `test_package` 28+ blocks on six families | `028e693` |
| Extensions | PASS | `test_plugin`, external extension builds | `028e693` |
| External corpus | 14 equivalent of 16 Xmake-buildable | 14 original + 28 probed; see `external-projects.md` | `893eeff` |
| Object cache | PASS | `test_objcache`; portable-key adversarial audit PARTIAL | `028e693` |
| Distribution candidates | PASS | 349-file TermLib archive (604 tests inside), 61-module rock, 69-file luamake archive; see `distribution.md` | `8c378ba` |
| Termux (Bionic userland) | PASS | Termux Docker userland, `lua5.4 tests/run.lua`: 620 passed, 0 failed, 3 skipped (rustc absent; GCC modules backend absent because Termux's g++ is Clang) at `7cdd498`; re-run pending after the editor additions | `7cdd498` |
| Termux (real device) | BLOCKED | `adb devices` empty in this relay; historical run in `portability.md` | - |
| ARM64 glibc CI | PASS | run 50464146581: `arm64v8/ubuntu:22.04` under QEMU, full suite | `232a9f6` |
| ARM64 Bionic CI | PASS | run 50464146581: `termux/termux-docker:aarch64` under QEMU, full suite | `232a9f6` |

Every earlier row stays attributed to the commit it ran on; `1a630fb`
recorded 619 per family before this relay's additions.

## GitHub Actions (CI)

The remote repository's first run, [50453103233](https://github.com/Leonisaurov/TermLib/actions/runs/50453103233),
failed on the push of `5e7f566`. Each failure was diagnosed, not retried:

| Job | Failure | Cause and fix |
| --- | --- | --- |
| Lua 5.1/5.3/5.4/LuaJIT | C++ modules test | GCC importers ran before their interface in parallel builds (`gcm.cache/hello.gcm` missing). Fixed in `luamake/build.lua`: importers depend on the transitive interface closure; the BMI is an output with a digest; the probe does a real BMI round trip. Regression with a heavy interface at `jobs = 2`. |
| Lua 5.2 | Editor soak | The harness retained one table per sample (~1 MB of the heap it measured). `tests/soak.lua` keeps scalars and streams the CSV; 60 s campaign plateaus at 1.45 MB. |
| Studio E2E | `build/studio-e2e.log` | A clean checkout has no `build/`; the test created no directory and used a developer-specific temp path. Both fixed. |
| Studio E2E / PTY | Intermittent exit | Root cause found: the global search walked the project synchronously in the event loop, so Ctrl-Q waited 1.4-8.6 s (and >20 s under strace). The search is now asynchronous (`7ecf122`); quit latency is 0.01 s and the PTY harness asserts it. |
| Lua 5.5 | install 404 | `leafo/gh-actions-lua@v11` has no 5.5 build; the workflow builds the official tarball with its SHA-256 verified. |
| ARM64 glibc | suite | Missing `g++` (mixed C/C++ and modules), `curl` (download failure path) and `sqlite3` (database fixture); the Termux runs then exposed the real Bionic issues. |

Run [50459188753](https://github.com/Leonisaurov/TermLib/actions/runs/50459188753)
after those fixes: **8 of 9 jobs green** - all six Lua families, ARM64 glibc
and ARM64 Termux/Bionic. Run 50463032859 repeated the result (ARM64 glibc
green again, confirming the earlier apt segfault was emulator flakiness);
the only red job was still Studio E2E, on three checks:

Run **50464146581** at `232a9f6` was the first fully green run: all nine
jobs, Studio E2E included (clangd and lua-language-server installed,
output-synchronized stages). Run **50468690267** at `c3b53eb` is green on all
ten jobs, adding the real-terminal job (tmux, kitty and foot, isolated under
Xvfb).

- "completion dialog opened" and "diagnostics dialog opened" need a language
  server; the job installed none. `clangd` is now installed.
- "broken build produced a hello.c diagnostic" was a timing race: the fixed
  delays could undo and save the broken file before the asynchronous build
  finished reading it. The stages now synchronize on the application's own
  output (a wait stage that shifts the remaining schedule), and the overall
  timeout is only a cap for a genuine hang.
- The diagnostic regex required `hello.c:<n>error` with no column; it now
  accepts `hello.c:<line>:<col>: error`.

A separate, still-open exit observation: after the blocking-search fix the
Studio process always restores the terminal and finishes every traced step
(loop, cleanup, detach, layers, LSP shutdown, session save), but in this
sandboxed host it occasionally does not exit for 90 s, reported in state R
with an already empty address space and file table. It was not reproduced
under a debug hook (timing-dependent) and CI's latest Studio job did exit
cleanly, so no cause is claimed; it is recorded here rather than hidden.

## Applications

| Application | Tests | Independent run | Captures |
| --- | --- | --- | --- |
| DB Explorer | `test_dbexplorer` (21) + `test_dbexplorer_app` (17) + `stress_dbexplorer` (24 checks at 100k, 18 at 1M) | yes (PTY, installed TermLib) | `docs/captures/dbexplorer.*` |
| Log Viewer | `test_logviewer` (15) + `test_logviewer_app` (14) | yes (PTY, installed TermLib) | `docs/captures/logviewer.*` |

## Benchmarks

Recorded in `benchmarks.md`: DB Explorer at 1k/100k/1M rows, Log Viewer at
1M/5M lines, the G7 object-cache comparison, and the historical G7/Xmake
numbers. Not re-run this session: the G7-vs-G8 TermLib micro-benchmarks and
the luamake-vs-Xmake competitive suite (their harnesses exist).

## Not covered (honest gaps)

- Remote object cache (P2, design only).
- Real kitty/foot terminal runs (no display) and screen-reader compatibility.
- Studio document-level extensions and full symbol navigation.
- Notes keyboard matrix.
- 30-project external corpus: not reachable with the projects available on
  this host (16 Xmake-buildable).
