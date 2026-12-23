# Revision matrix

Every audit statement refers to a commit in this table, never to a branch tip
that may have moved. `PINS` holds the same pins in short form.

## Revisions

| Revision | Commit | Tree | What it is |
| --- | --- | --- | --- |
| TermLib main (current) | `e56c1ec` | TermLib, LuaMake | current `origin/main` |
| TermLib G9-Final | `2f56c16` | TermLib, LuaMake | base of `feat/quality-lab` |
| TermLib G11-Final | `5bb169d` | TermLib + LuaNC | G11 checkpoint inside the integration branch |
| Integration G13 (tip at Q3.0) | `f2c28b7` | TermLib + LuaNC + LuaMake | `integration/g10-luanc`, 2026-12-22 |
| LuaNC G7 (last consolidated) | `beba6cf` | LuaNC | last fully green `luanc` CI on `feat/lua-native-compiler` |
| LuaNC G11 | `8c9ed1e` | LuaNC | checkpoint evaluated at Q8; last fully green is `ab920b2` |
| LuaNC (tip at Q3.0) | `b712999` | LuaNC | `feat/lua-native-compiler`, exploratory |
| Interop I4 | `83f0636` | LuaNC + SDK | `feat/luanc-interop`, I4 published (multi-state AOT registry) |
| LuaNC G5 | `34a754e` | LuaNC | previous checkpoint, kept for regression comparison |
| G10 checkpoint | `c9b8338` | TermLib + LuaNC | historical integration record |

## Q4.0 candidate pins (2026-12-22)

Fixed in `quality/pins/*.pin` for the Q4 campaign. A green owner CI is a
candidate signal, never an acceptance: only this lab's pinned run decides.

| Component | Commit | Delta since Q3 | Owner CI observed at pin time |
| --- | --- | --- | --- |
| Integration G13 successor | `53d9671` | 5 commits after `f2c28b7` (`ab492ba` locate the C runtime from nested build dirs, `18b2ce5` Studio LuaNC backend selection, `d7f9de0`, `3b41940`, `53d9671` docs) | `matrix` push and `G10 integration` push green; the `luanc` pull-request run `50955447164` failed one job: *TermLib applications (PTY, native vs reference)*, Notes visual equivalence (reference-only text) |
| LuaNC G8 | `ff212b4` | 6 commits after `b712999`, including `84fa711` (`ipairs` honors `__index`) and `ff212b4` (DYNABI 4 for the G8 state layout) | `luanc` push `50953759610` and `matrix` push `50953759651` green |
| Interop | `8629874` | LOVE Ogg/Theora video decoded by the engine | still in progress at pin time (`matrix` running; `luanc-interop` run cancelled) - the SDK verdict waits for its green checkpoint |
| Quality Lab | `3bee650` | Q3 closing checkpoint | this branch |

The Q3 pinned candidate (`f2c28b7`, `b712999`, `83f0636`) remains the
historical record of that round; no Q4 result overwrites its reports.

## Q3.0 reconciliation (2026-12-22)

Observed with `git ls-remote` and each own continuity document
(`docs/G13_STATE.md`, `compiler/STATUS.md`, `compiler/interop/HANDOFF.md`):

| Component | Tip observed | Consolidated? | Continuity document says |
| --- | --- | --- | --- |
| Quality Lab | `18b1655` | yes (this branch) | pinned campaigns; Q2 accepted the lab |
| Integration G13 | `f2c28b7` | CI: not fully green (see below) | QA-019/020/021 re-checked at the tip; pins: product = tip, LuaNC = last consolidated checkpoint |
| LuaNC | `b712999` | **no**: last green `luanc` CI is G7 `beba6cf` | ephemeron convergence still open (QA-004); official-suite conformance work in progress |
| Interop I4 | `83f0636` | merged LuaNC `c57a815` + `fee385c`; its own CI is the interop workflow | LÖVE Native L1/L2, AOT manifest, packaging, SDK lifecycle |

The Q2 historical baseline pins stay in their own reports: product `5019548`,
LuaNC `84983ea`, Interop `8082131`. They are **not** overwritten by a Q3
campaign.

### G13 workflow failures at `f2c28b7` (investigated)

Run `50929663329` (G10 integration):

- *Native distribution restore and use*: product failure. After installing,
  upgrading, rolling back and relocating the prefix, the C project phase fails
  with `error: the native module was built with a different LuaNC runtime than
  this host`. Both the module and the host come from the same package, so the
  runtime identity check is refusing a relocated package: a relocatability
  defect, not a flake. Re-checked independently by the g11 campaign
  (`dist_native_check.sh`).
- *Native LuaMake contract*: `fatal error: luanc_rt.h: No such file or
  directory` while the job's native LuaNC CLI compiles a unit, then `launcher
  probe (no interpreter): FAIL (exit 127)`. The job uses `leafo/gh-actions-lua`
  (which sets `LUA`), the environment condition QA-020 already names. My g11
  campaign runs the same contract with the host `lua5.4`: if it passes there,
  the failure is environment-dependent CLI/runtime discovery, still a defect.

Run `50929663333` (matrix):

- *ARM64 Android Bionic (Termux, QEMU)*: the product suite reports `717
  passed, 1 failed, 5 skipped`; the only failure is `love native contract /
  checks a pinned engine commit in a git checkout`. The LOVE contract is an
  experimental component and the job has no engine checkout: a test-scope
  problem (it should skip without the engine), not a core failure. The other
  red lines in that log are the suite's intentional negative tests.
- Everything else in the matrix passes (Lua 5.1-5.5, LuaJIT, glibc QEMU, real
  terminals, Studio E2E).

## Configurations (Q3 pinned campaign)

Every campaign's exact commits come from `quality/pins/<profile>.pin` and are
repeated in its `provenance.md`. The table describes what each front runs.

| Front | Revisions | Platform | Configuration |
| --- | --- | --- | --- |
| Differential corpus | pinned product + LuaNC | Linux x86-64 | `-O0`, `-O1`, `-O2`, `-O1` + `LUANC_GCSTRESS=50`; oracle PUC Lua 5.4.9 |
| Inherited findings | same | same | `-O0/-O1/-O2` per case; QA-003 repeated 50x per level |
| Official suite (strict AOT) | same | same | `lua-5.4.9-tests` adapted, `-O1`, `--aot=strict` |
| Official suite (Native Dynamic) | same | same | `lua-5.4.9-tests` adapted, `-O1`, `--aot=dynamic` |
| Native audit | same | same | gcc and clang; strict AOT and Native Dynamic |
| Security audit | same + TermLib | same | dynamic cache, data/script loading, CLI secrets |
| LuaMake audit | same | same | gcc; xmake differential only in CI (xmake 3.1.3) |
| PTY apps | TermLib / LuaNC apps | same | real PTY: idle CPU, input after timeouts, resize, termios, exit |
| Fuzz | pinned LuaNC | same | seeded valid/invalid generators, reduction |
| Benchmarks | pinned LuaNC | same | PUC 5.4.9 vs LuaNC `-O0/1/2` vs LuaJIT 2.1 |
| Product G11/G13 | pinned product | same | four LuaMake modalities, native distribution, six apps, Studio E2E, terminals, soaks |
| Interop SDK | pinned Interop | same | SDK suite, artifact audit, no regressions; LÖVE Native in its own job |

## Platform notes

- Host: Linux x86-64, 8 cores, 6 GB RAM; gcc 16.2.1, clang 23.1.7, PUC Lua
  5.4.9, LuaJIT 2.1.
- ARM64/Bionic and Windows runs are CI-only (never QEMU on the host).
- No `xmake` on the host: the Xmake differential runs in the deep CI profile.
- Interop: the interop profile runs its own gates from the materialized tree;
  no interop checkpoint is merged into the product.
- The LuaNC branch moves quickly: each report records the commit it used, and
  a branch name is never evidence.

## Q5.0 reconciliation (2026-12-22)

Observed after Q4 (`git fetch`, each workflow's own runs):

| Component | Tip | Candidate? | Evidence |
| --- | --- | --- | --- |
| Quality Lab | `0dd50cd` | yes (this branch) | Q4 report and verdicts |
| Integration G13 | `53d9671` | yes, unchanged | product `matrix` and `G10 integration` green |
| LuaNC | `3f243c7` | **no** | its `luanc` run is red: native differential gcc/clang, macOS, ASan/UBSan (`12_closures` line 20: `true\tnil` vs `true`), cross aarch64. `ff212b4` stays the last green checkpoint |
| Interop | `f618c79` | **no** | its `luanc-interop` run is red (QA-033 ASan heap-use-after-free in the table hash path under lume; QA-034 `love_native_build.sh` committed without the executable bit, exit 126); `matrix` red on Bionic. `9e300d8` stays the last green checkpoint |

No pin changed in Q5.0: a revision whose own CI is red is not a checkpoint,
and a green CI is still only a candidate signal.

## Q6.0 reconciliation (2026-12-22)

Observed before the Q6 campaigns (`git ls-remote`, `gh run list`, each
workflow's own runs):

| Component | Tip | Candidate? | Evidence |
| --- | --- | --- | --- |
| Quality Lab | `0f5141e` | yes (this branch) | own CI green at `0f5141e` (matrix 50989815632, Quality lab 50989815502); Q5 report |
| Integration G13 | `dede078` | yes | matrix 50988885895 and G10 integration 50988877856 green; its `luanc` run 50988885936 has *macOS (clang)* cancelled - not a code failure, recorded as is |
| LuaNC G9 | `592640c` | yes, by code identity | docs-only (3 files, +57 lines) over `57b5bb5`, whose `luanc` run 50996388576 is green (the G9 status document reports 14 jobs success + 1 skipped) and `matrix` 50996388833 green; the `592640c` `luanc` run 51000412515 was **cancelled**, and `matrix` 51000412526 was in progress at pin time |
| Interop | `249a03a` | **no** | `luanc-interop` 50991667443 and `matrix` 50991667654 red; `9e300d8` stays the last green checkpoint |

The Q6 pins are `dede078` / `592640c` / `9e300d8` (Interop is recorded only:
no interop campaign runs while its tip is red). `592640c` is pinned because
its **code** is the green `57b5bb5` plus documentation, not because of a green
run of its own; the lab's pinned campaign is the independent authority. A green
owner CI is a candidate signal, never an acceptance.

## Q6 campaign record (2026-12-22)

Every run's `provenance.md` repeats these values; the pin file is sourced by
the workflow, never assumed.

| Profile | Pin file (sha256) | Product | LuaNC | Interop | Run |
| --- | --- | --- | --- | --- | --- |
| deep | `deep.pin` (`ae3b14d22762`) | `dede078` | `592640c` | `9e300d8` | 51002685106 |
| g11 | `g11.pin` (`6c0830f6ddff`) | `dede078` | `592640c` | `9e300d8` | 51002739077 |
| love (focused) | `interop.pin` (`d498b8d0876d`), `interop_ref` input `249a03a` | - | - | `249a03a` | 51005954417 |
| asan (focused) | `g11.pin` (`6c0830f6ddff`) | - | `592640c` | - | 51008222593 |

The Q5 historical reports keep their own pins (`53d9671` / `ff212b4` /
`9e300d8`); nothing in this round overwrites them. The full official reports
of Q6 are `official-all-strict-592640c.json` and
`official-all-dynamic-592640c.json`, summarised in `OFFICIAL_MATRIX.md`; the
Q4 matrix is archived as `q4-evidence/OFFICIAL_MATRIX-ff212b4.md`.

## Q7.0 reconciliation (2026-12-22)

Observed before the Q7 campaigns (`git ls-remote`, `gh run list`, each
workflow's own runs):

| Component | Checkpoint | Candidate? | Evidence |
| --- | --- | --- | --- |
| Quality Lab | `965afbd` | yes (this branch) | Q6 report |
| LuaNC G10 | `44af33c` | yes, by code identity | documentation only (3 files, +33/-5) over `3e482c5`, whose `luanc` run 51235301197 is green (14 jobs success + 2 skipped by design: *benchmarks (on demand)* and *diagnostics*); the `44af33c` `luanc` run 51240217383 was **cancelled**, `matrix` 51240217357 green |
| Integration G13 | `dede078` | yes, unchanged | Q6: `matrix` and `G10 integration` green |
| Interop | `ed0cfbe` | **not yet** | its `luanc-interop` 51241565286 and `matrix` 51241565315 were in progress at pin time; `9e300d8` stays the last green checkpoint |

The LuaNC branch tip (observed `4fb3dbb` at Q7.0) is later than the
checkpoint and moved during the round; a campaign never follows it. The Q7
pins are `dede078` / `44af33c` / `9e300d8` (Interop recorded only until its
mandatory CI is green).

## Q7 campaign record (2026-12-22)

| Profile | Pin file (sha256) | Product | LuaNC | Interop | Run |
| --- | --- | --- | --- | --- | --- |
| deep | `deep.pin` (`8a51dbf195c4`) | `dede078` | `44af33c` | `9e300d8` | 51243955030 |
| asan (focused) | `g11.pin` (`ae500883c1d9`) | - | `44af33c` | - | 51243970396 |
| bench A/B (focused) | `deep.pin` (`8a51dbf195c4`) | - | `ff212b4` and `44af33c` | - | 51248876549 |

The Q6 historical reports keep their own pins (`dede078` / `592640c` /
`9e300d8`); nothing in this round overwrites them. The Q6 official matrix is
archived as `q6-evidence/OFFICIAL_MATRIX-592640c.md`, and the G10 raw reports
are `official-all-strict-44af33c.json` and `official-all-dynamic-44af33c.json`.
No Interop campaign ran: `ed0cfbe` has red mandatory CI (`luanc-interop`
51241565286, `matrix` 51241565315).

## Q8.0 reconciliation (2026-12-23)

Observed before the Q8 campaigns (`git fetch`, `gh run view`, each workflow's
own runs); the full evidence is `reports/q8-evidence/checkpoints-q8.txt`.

| Component | Checkpoint | Candidate? | Evidence |
| --- | --- | --- | --- |
| Quality Lab | `7fcfb53` | yes (this branch) | Q7 report, critic round 3 APROBAR |
| LuaNC G11 | `8c9ed1e` | yes, evaluated as itself | its `luanc` run 51379916800: 13 jobs success + macOS cancelled + 2 skipped by design; the run is red only for macOS, which the lab cannot verify. Last fully green checkpoint `ab920b2` (run 51310743211, 14 jobs). No code identity between the two: the range changes the C emitter and the runtime sources |
| Integration G13 | `dede078` | yes, unchanged | Q6: `matrix` and `G10 integration` green |
| Interop | `e2a904b` | **not yet** | `matrix` 51398845325 failed, `luanc-interop` 51398845327 in progress at check time; `9e300d8` stays the last green checkpoint |

The Q8 pins are `dede078` / `8c9ed1e` / `9e300d8` (Interop recorded only until
its mandatory CI is green).

## Q8 campaign record (2026-12-23)

| Profile | Pin file (sha256) | Product | LuaNC | Interop | Run |
| --- | --- | --- | --- | --- | --- |
| deep/all | `deep.pin` | `dede078` | `8c9ed1e` | `9e300d8` | 51402348472 |
| asan (focused) | `g11.pin` | - | `8c9ed1e` | - | 51402411535 |
| bench A/B/C (focused) | `deep.pin` | - | `ff212b4`, `44af33c`, `8c9ed1e` | - | 51403391100 |

The Q7 historical reports keep their own pins (`dede078` / `44af33c` /
`9e300d8`); nothing in this round overwrites them. The Q7 official matrix is
archived as `q7-evidence/OFFICIAL_MATRIX-44af33c.md`, and the G11 raw reports
are `official-all-strict-8c9ed1e.json` and `official-all-dynamic-8c9ed1e.json`.
No Interop campaign ran: `e2a904b` has red mandatory CI (`matrix`
51398845325).

## Q9.0 reconciliation (2026-12-23)

Observed before the Q9 campaigns (`git fetch`, `gh run view`, each workflow's
own runs); the full evidence is `reports/q9-evidence/checkpoints-q9.txt`.

| Component | Checkpoint | Candidate? | Evidence |
| --- | --- | --- | --- |
| Quality Lab | `95b15f8` (g11), `5a7447c` (deep, ASan), `0eca063` (buildbench) | yes (this branch) | Q8 report, critic round 3 APROBAR |
| LuaNC G11 | `ab920b2` | yes, evaluated as itself | last fully green `luanc` checkpoint (run 51310743211: 14 jobs success + 2 skipped by design). DYNABI **4** (`emit.lua:14`, `luanc_rt.c:2549`); `luanc-dynamic-5` appears only at `8c9ed1e`/`b29a86f` on the independent branch |
| Integration G14 | `2c4f2f8` | yes | own CI green: `matrix` 51403043356, `G10 integration` 51403043423, `luanc` 51403057095, its own Quality lab 51403057238. Its compiler subtree hash equals the merge `d560842` = `ab920b2` + 3 integration patches (`emit.lua`, `luanc_rt.c`, `pty_apps.py`), not `ab920b2` byte for byte |
| LuaNC independent | `b29a86f` | **no** | DYNABI 5; `matrix` 51435304769 green, `luanc` 51435304513 red (was in progress at pin check); no consolidated G12 checkpoint |
| Interop | `610c40a` | **no** | `luanc-interop` 51435812952 and `matrix` 51435813002 red; `9e300d8` stays the last green checkpoint |

The Q9 pins are `2c4f2f8` / `ab920b2` / `9e300d8` (Interop recorded only until
its mandatory CI is green).

## Q9 campaign record (2026-12-23)

| Profile | Pin file (sha256 at run) | Product | LuaNC | Interop | Lab | Run |
| --- | --- | --- | --- | --- | --- | --- |
| g11 | `g11.pin` (`9d89b96135f6`) | `2c4f2f8` | `ab920b2` | `9e300d8` | `95b15f8` | 51442144114 |
| deep/all (`cstack` excluded) | `deep.pin` (`bf25b55dcc3d`) | `2c4f2f8` | `ab920b2` | `9e300d8` | `5a7447c` | 51447124846 |
| buildbench | `deep.pin` (`bf25b55dcc3d`) | `2c4f2f8` | product subtree | - | `0eca063` | 51448539744 |
| asan (focused, `cstack`) | `g11.pin` (`9d89b96135f6`) | - | `ab920b2` | - | `5a7447c` | 51447125010 |

Two earlier deep runs with `cstack` included (51442143927, 51444870199) ended
with exit 143 while `cstack` ran; deep 51447124846 excludes `cstack`
(`official_exclude=cstack`). At `ab920b2` `cstack` produced no test result
(the runner received a shutdown signal; the cause - resource run-away vs.
external stop/cancel - is not established). The official suite runs the
materialized `ab920b2` tree, not the product's patched compiler subtree;
buildbench measures `$PRODUCT_ROOT/compiler/tools/luanc.lua`, so its JSON has
`pin.luanc` empty and `product = 2c4f2f8`.

The Q8 historical reports keep their own pins (`dede078` / `8c9ed1e` /
`9e300d8`); nothing in this round overwrites them. The Q8 official matrix is
archived as `q8-evidence/OFFICIAL_MATRIX-8c9ed1e.md`; the Q9 raw reports are
`official-all-strict-ab920b2.{json,md}` and
`official-all-dynamic-ab920b2.{json,md}`; the build-cache evidence is
`q9-evidence/build-cache-51448539744.{json,md}`. The run provenances are
copied as `q9-evidence/provenance-51442144114.{json,md}` and
`provenance-51447124846.{json,md}`. The g11 `pty-audit.json` records
`pin.product = 95b15f8` (the lab commit) because the old
`quality/apps/pty_audit.py` wrote `GITHUB_SHA`; the run provenance pins
product `2c4f2f8` and LuaNC `ab920b2`, and the script now records product and
LuaNC pins from each tree's `.quality-ref` like the native and security
audits (the 12/12 result is unchanged). The pin comments corrected
`DYNABI 5` -> `DYNABI 4` after the campaigns; the pinned SHAs are unchanged.

**Q9 verdicts**: TermLib conventional APROBAR; LuaMake conventional APROBAR;
Studio APROBAR CON CONDICIONES (QA-021); native launcher RECHAZAR (QA-020);
TermLib Native distribution APROBAR; LuaNC AOT strict RECHAZAR and Native
Dynamic RECHAZAR (the compiler cannot leave the state); Interop SDK NO
VERIFICADO this round; LOVE Native RECHAZAR as experimental. Conventional
alpha APROBAR CON CONDICIONES; integrated ecosystem RECHAZAR.
