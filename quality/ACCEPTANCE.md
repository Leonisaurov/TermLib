# Q11 focused validation (2026-12-24)

Focused validation of the integrated DYNABI 6 + Interop product at
`integration/g10-luanc` `eb797c0` (Quality Lab `feat/quality-lab`
`ebbf958`) **passed all Q11 gates** (core, sanitizers, Studio, distribution)
and the independent LÖVE Native job (L1-L3, video, joystick, portable
package) on Linux x86-64. Runs `51597901696` and `51597911609`; full report
and evidence: `reports/Q11_FOCUSED_VALIDATION.md` and
`reports/q11-evidence/`.

Q11 re-executed **QA-020** (PASS; independent launcher probe with `LUA`
unset/masked interpreters) and **QA-021** (PASS 3/3, 19 checks each with
`lua-language-server 3.19.4` on PATH), and revalidated QA-033/QA-034 with
executed evidence. QA-003/035/036 remain open. The Q9 report below is
**historical and preserved unchanged**: Q9 tested `2c4f2f8` with compiler
subtree `d560842` (**DYNABI 4**), and its verdicts — including Strict LuaNC
AOT REJECT, Native Dynamic REJECT, Studio APPROVE WITH CONDITIONS (QA-021),
native launcher REJECT (QA-020), Interop NOT VERIFIED and LÖVE Native
REJECT as experimental — are not rewritten. Q11 is a focused round, not a
full ecosystem acceptance; nothing was merged to `main` or released.

---

# Acceptance matrix and publication report (Q9)

Independent acceptance of the integrated candidate G14, per component. A green
CI of another agent is a candidate signal, never an acceptance. The Q8 report
below is kept as the historical baseline.

## Q9 pins

| Component | Commit | Category |
| --- | --- | --- |
| Quality Lab | current branch (round start `4421e36`) | this branch |
| TermLib / LuaMake (G14) | `2c4f2f8` | consolidated candidate: its own CI is green (`matrix` 51403043356, `G10 integration` 51403043423, `luanc` 51403057095) |
| LuaNC integrated | `ab920b2` | G11 checkpoint (DYNABI **4**); the product tree carries its merge `d560842` (`ab920b2` + 3 integration patches), not a byte-identical copy |
| LuaNC independent | `b29a86f` | candidate: `matrix` 51435304769 green, `luanc` 51435304513 completed red (was in progress at pin check) |
| Interop | `9e300d8` | last green checkpoint; `610c40a` has red CI (`luanc-interop` 51435812952, `matrix` 51435813002) |

Q9.0 reconciliation (`q9-evidence/checkpoints-q9.txt`): the product G14 tree is
`2c4f2f8` on `integration/g10-luanc` with every workflow green. Its compiler
subtree is **not byte-identical to `ab920b2`**: the tree hash equals the merge
`d560842` ("merge(luanc): G11 verified checkpoint ab920b2"), which adds three
integration patches (runtime/compiler discovery next to the executable in
`emit.lua` and `luanc_rt.c`, and `pty_apps.py`). And the integrated runtime is
**DYNABI 4**, not 5 (`emit.lua:14`, `luanc_rt.c:2549`): `luanc-dynamic-5`
appears only at `8c9ed1e` on the independent branch. The two are never
conflated: the integrated compiler is what ships; the independent one is a
candidate.

## Q9 campaigns

| Campaign | Run | Result |
| --- | --- | --- |
| g11: product G14 integrated campaign (+ product-harness PTY apps) | 51442144114 | gate rejected (3 blocking): `official-standard.json: 4 NEW official-suite results`, `g11-native-contract`, `g11-studio-e2e` |
| deep: official suite, PTY, cache/ABI, audits at the integrated pins | 51447124846 | gate rejected (4 blocking: `official-standard` 4 NEW, `official-all-strict` 5 NEW, `official-all-dynamic` 7 NEW, `luanc-pty-studio` with the old harness) |
| buildbench: build tool and compiler cache on the product tree | 51448539744 | PASS: compiler cache 14-16x |
| ASan focused on `cstack` (integrated compiler) | 51447125010 | runner shutdown signal: `cstack` produced no test result at `ab920b2` |

## Q9.1 G14 acceptance

| Item | Executed result | Evidence |
| --- | --- | --- |
| TermLib conventional suite | **PASS**: `730 passed, 0 failed, 0 skipped` (includes `test_objcache`, `test_luanc_backend`, `test_studio`) | g11 run, `termlib-suite.status` 0 |
| Inherited findings (`quality/repro/run.lua`) | **PASS**: 60 checks, 57 pass, 3 XPASS, 0 known, 0 new | g11 run, `q9-evidence/repro-standard-51442144114.json` |
| LuaMake conventional + dependency resolution | **PASS**: g11 audit 11 pass, 1 skip (Xmake absent); deep run 51447124846 with Xmake 3.1.3: 12/12 | `q9-evidence/luamake-audit-51442144114.md`, `q9-evidence/luamake-deep-51447124846.md` |
| Four native contract modalities | **PASS**: 22/22 with interpreters masked | contract output |
| Launcher without interpreters (**QA-020**) | **FAIL, persists**: launcher probe exit 99, "a Lua interpreter was invoked: build/native/no-lua/lua5.4" | `g11-native-contract.status` 1 |
| Native distribution install/relocate/upgrade/uninstall | **PASS** | `g11-native-distribution.status` 0 |
| Six native apps in PTY | **PASS**, all six including Studio | `g11-pty-*.status` 0 |
| Studio conventional E2E (**QA-021**) | **FAIL, persists**: 3/3 attempts, each "completion dialog opened" | `g11-studio-e2e*.status` 1 |
| Studio native PTY (**QA-026**) | **Not reproduced** with G14's harness: Studio starts and its full scenario passes. The harness now identifies it by the Files panel instead of a product title, so this is a pass of the updated assertion, not of the old one | `g11-pty-studio.status` 0 |
| Persistent backend selection / symbol navigation | covered by the product suite (`test_luanc_backend`, `test_studio`), green | TermLib suite |
| Real terminals, bounded soaks | **PASS** | `g11-terminals`, `g11-soak*` statuses |
| Product PTY audit, native audit, security audit | 12/12, 17/17, 15/15 | `q9-evidence/pty-audit-51442144114.md`, `q9-evidence/native-audit-51442144114.md`, `q9-evidence/security-audit-51442144114.md` |

The g11 `pty-audit.json` records `pin.product = 95b15f8` because the old
`quality/apps/pty_audit.py` wrote `GITHUB_SHA` (the lab commit), not the
audited tree; the run's pins are product `2c4f2f8` and LuaNC `ab920b2` in
`q9-evidence/provenance-51442144114.{json,md}`. The script now reads each
tree's `.quality-ref` like the native and security audits, so a future report
carries the product and compiler commits; the 12/12 result of the run stands.
| Integrated corpus `04_meta` | 1 ok, 12 fixed | `q9-evidence/corpus-integrated-51442144114.md` |
| Official sample (21 files, strict) at `ab920b2` | 4 pass, 3 skip, 10 known, **4 NEW**, 0 XPASS | `q9-evidence/official-standard-51442144114.md` |

The 4 NEW of the strict sample are `coroutine` (`:307`), `errors` (`:46`),
`locals` (`:95`, AOT boundary) and `sort` (`:297`, `load`). `coroutine` fails
here while it passed at `8c9ed1e` (Q8): the integrated checkpoint is older
than the independent branch.

**Full official matrix** (deep run 51447124846, 32 files per mode, `cstack`
excluded and reported below, `heavy` excluded by design). **Revision note**:
the official suite (and the 21-file sample of g11) runs the materialized
LuaNC tree `ab920b2` (`quality/.work/luanc/compiler/tools/luanc.lua`;
provenance `luanc.commit` = `ab920b2`), **not** the product's compiler subtree
(`2c4f2f8:compiler`, the `d560842` merge): the three integration patches were
not under test in the official runs. Only the g11 product-harness PTY apps
use `2c4f2f8`'s own `compiler/tests/pty_apps.py`.

| Mode | Exact partition (XPASS is a subset of PASS) |
| --- | --- |
| strict | **9 PASS (0 XPASS) + 5 SKIP + 11 KNOWN + 5 NEW + 2 EXCLUDED = 32** |
| dynamic | **15 PASS (2 XPASS) + 5 SKIP + 3 KNOWN + 7 NEW + 2 EXCLUDED = 32** |

- **Fully passed in both modes (9)**: `api`, `bwcoercion`, `closure`, `code`,
  `gengc`, `nextvar`, `tpack`, `tracegc`, `vararg`.
- **Pass in dynamic only (6)**: `bitwise` (missing `bit32` module), `goto`,
  `literals` (XPASS), `pm`, `strings` (XPASS), `utf8`.
- **Fails in both modes (6)**: `coroutine`, `db`, `errors`, `math` (dynamic
  PASS_STDOUT_DIFF), `sort` (dynamic PASS_STDOUT_DIFF), `verybig`.
- **Timeout (4)**: `calls` (dynamic), `constructs` (dynamic), `gc` (dynamic),
  `locals` (both; strict fails at the AOT boundary `:95`).
- **Environment SKIP (5)**: `attrib`, `big`, `events`, `files`, `main`.
- **`cstack` produced no test result at `ab920b2`**: while `cstack` runs, the
  runner receives a shutdown signal and the job ends (deep runs 51442143927
  and 51444870199 exit 143; ASan run 51447125010 logs "The runner has received
  a shutdown signal. This can happen when the runner service is stopped, or a
  manually started runner is canceled."). The cause (resource run-away vs.
  external stop/cancel) is **not established**; what is established is that
  no cstack verdict is produced. At `8c9ed1e` it failed normally at `:108`
  (Q8).
- Cross-check with the independent branch: at `8c9ed1e` (Q8) strict had 10
  PASS (3 XPASS) and dynamic 16 PASS (5 XPASS); `ab920b2` is slightly worse,
  consistent with being older (`coroutine` fails here, passes there).

## Q9.2 DYNABI convergence

- **Runtime identity**: the integrated tree is internally coherent at
  DYNABI 4 (`emit.lua:14`, `luanc_rt.c:2549`); the cache key hashes the ABI
  string (`luanc_rt.c:2822`) and a module whose ABI differs is refused
  (`luanc_rt.c:2976`). DYNABI 5 is not in the product - the migration belongs
  to the independent branch (`8c9ed1e`, `b29a86f`).
- **After install and relocate**: `g11-native-distribution` passes (restore,
  relocate, use, uninstall), which is the real convergence test: the runtime
  finds its own compiler next to the executable (the integration patch) and
  the relocated distribution works.
- **Cache identity and invalidation**: the dynamic cache/ABI tests pass at
  `ab920b2` (deep run 51447124846,
  `q9-evidence/luanc-dynamic-cache-51447124846.status` 0: identity, full
  content hash, private directory, concurrent and interrupted builds); the
  integrated corpus and the product suite pass.
- **Studio native PTY**: the deep run with `ab920b2`'s older harness still
  fails the `Studio` start text, while the g11 run with G14's harness passes
  the same app: the difference is the harness marker, now on the Files panel.

## Q9.3 Integrated performance (LuaMake and Studio)

`buildbench` run 51448539744 on one runner, 2 samples per condition, medians;
artifact `q9-evidence/build-cache-51448539744.{json,md}`. `termlib` is the
build tool only; `hello` and `studio` are the product's LuaNC compiling an
entry in Native Dynamic (the mode the apps run in; strict cannot resolve the
product's dynamic `require` without a manifest). Studio's TUI is not executed.

| Target | Condition | s | RSS MB | C invocations |
| --- | --- | --- | --- | --- |
| termlib (tool) | cold / warm / incremental / no_cache | 0.03 / 0.03 / 0.03 / 0.04 | 7.4 | 0 |
| hello (compile) | cold | 17.04 | 159.6 | 36 |
| hello (compile) | warm | **1.09** | 76.7 | 1 |
| hello (compile) | incremental | 1.06 | 76.7 | 1 |
| hello (compile) | no_cache | 16.97 | 159.5 | 36 |
| studio (compile) | cold | 44.52 | 287.9 | 75 |
| studio (compile) | warm | **3.24** | 192.5 | 1 |
| studio (compile) | incremental | 3.26 | 191.6 | 1 |
| studio (compile) | no_cache | 43.34 | 288.1 | 75 |

- **The object cache is the whole benefit of the compiler path**: 15.6x on
  `hello` and 13.7x on `studio` warm, with the C compiler invocations falling
  from 36/75 to 1; `no_cache` stays at the cold cost. A one-module change
  keeps the warm cost (the runtime objects are reused).
- **The measured build-tool target is negligible** (0.03 s, 0 C invocations):
  `termlib` is a pure-Lua package with no native step, so LuaMake's own object
  cache had no C object to cache for it. G14 does build and link native
  targets elsewhere (`libmathx.a`, `libgreet.so`, `app` in the g11 log), so
  the tool and compiler measurements are reported separately, never mixed.
- **Compiler identity**: the artifact records `pin.product = 2c4f2f8` and
  `pin.luanc = ""` because buildbench materializes no separate LuaNC tree; the
  probe invokes `$PRODUCT_ROOT/compiler/tools/luanc.lua`
  (`quality/perf/build_cache.lua:71`), i.e. the product's own `compiler/`
  subtree (`d560842` = `ab920b2` + 3 integration patches), not the pin
  `ab920b2` used by the official matrix.
- Limits: 2 samples; medians only; a different runner from the Q8 A/B, so the
  absolute seconds are not compared with Q8's.

## Q9.4 LuaNC G12

No consolidated G12 checkpoint exists. `b29a86f` (the independent tip) had its
`luanc` run 51435304513 in progress at check time; it has since completed red
(`matrix` 51435304769 is green). The last completed LuaNC CI runs were
`1a6b3d5` (`luanc` and `matrix` green) and `978df44`. No G12 campaign is run
and Q9 does not wait for it. The approved regressions stay: `closure` and
`nextvar` were promoted to mandatory in Q8 and remain in the baselines.

## Q9.5 Interop and LOVE Native

`610c40a` does not have green mandatory CI (`luanc-interop` 51435812952 and
`matrix` 51435813002 are red), so no campaign runs and QA-033/QA-034 are not
re-executed. LOVE Native stays at Q6's evidence (L1/L2 pass, L3 fails in both
harnesses). The SDK verdict is not repeated without a green checkpoint.

## Q9.6 Independent verdicts

| # | Component | Verdict | Reason |
| --- | --- | --- | --- |
| 1 | TermLib conventional | **APROBAR** | product suite green at `2c4f2f8` (`730 passed, 0 failed, 0 skipped`); inherited findings 60 checks (57 pass, 3 XPASS) |
| 2 | LuaMake conventional | **APROBAR** | audit green (11 pass, 1 skip without Xmake); dependency resolution exercised |
| 3 | Studio conventional | **APROBAR CON CONDICIONES** | QA-021 persists: the completion dialog fails 3/3 in the lab |
| 4 | Native launcher | **RECHAZAR** | QA-020 persists at G14: the probe invokes an interpreter (exit 99) |
| 5 | TermLib Native | **APROBAR** | install/relocate/upgrade/uninstall green |
| 6 | LuaNC AOT strict | **RECHAZAR** | 9 PASS of 32, 5 NEW, several files at the AOT contract; `cstack` produced no result (runner shutdown signal) |
| 7 | Native Dynamic | **RECHAZAR** | 15 PASS (2 XPASS) of 32, 7 NEW (timeouts, text diffs); better than strict, still far from the reference |
| 8 | Interop SDK | **NO VERIFICADO** in Q9 | no green checkpoint |
| 9 | LOVE Native | **RECHAZAR como experimental** | last evidence: L3 fails in both harnesses |
| 10 | Conventional alpha | **APROBAR CON CONDICIONES** | TermLib + LuaMake + Studio green except QA-021 |
| 11 | Integrated ecosystem | **RECHAZAR** | LuaNC and the native launcher are still rejected, and Interop is unverified |

**Verdict on G14**: the product integration is accepted for the conventional
alpha (TermLib, LuaMake, Studio with QA-021). It does not bring LuaNC out of
its rejected state, and it does not fix the native launcher. **The approval of
this report is not the approval of the product**: the report is the evidence,
each component keeps its own verdict.

---

# Q8 report (historical)

Independent acceptance of the integrated alpha candidate, per component. A
green CI of another agent is a candidate signal, never an acceptance. The Q7
report below is kept as the historical baseline.

## Q8 pins

| Component | Commit | Category |
| --- | --- | --- |
| Quality Lab | current branch (`be76995` for deep/ASan, `c686832` for the A/B; round start `7fcfb53`) | this branch |
| TermLib / LuaMake (G13) | `dede078` | consolidated checkpoint, unchanged since Q6 |
| LuaNC (G11) | `8c9ed1e` | candidate checkpoint: its own `luanc` run is red only for cancelled macOS |
| Interop | `9e300d8` | last green checkpoint; the candidate `e2a904b` has red mandatory CI |

Q8.0 reconciliation (`q8-evidence/checkpoints-q8.txt`): `8c9ed1e`'s `luanc` run
51379916800 is 13 jobs success + macOS (clang) cancelled + 2 skipped by design
(benchmarks on demand, diagnostics). The run concludes failure only for macOS,
a platform this lab cannot verify (it runs Linux x86-64). The last fully green
checkpoint is `ab920b2` (run 51310743211, 14 jobs success). `ab920b2` is an
ancestor of `8c9ed1e`, but the range changes the C emitter and the runtime
sources: there is **no code identity**, so the lab evaluates `8c9ed1e` itself.
Product `dede078` is unchanged (no product campaign repeated). Interop
`e2a904b`: `matrix` 51398845325 failed and `luanc-interop` was in progress at
pin time - not a green checkpoint, so no interop campaign runs.

## Q8 campaigns

| Campaign | Run | Result |
| --- | --- | --- |
| deep: official suite both modes, fuzz, benchmarks, six apps, Xmake, dynamic cache | 51402348472 | gate rejected: 4 blocking |
| ASan/UBSan focused on `coroutine`, `calls`, `pm`, `nextvar` | 51402411535 | no sanitizer error; 2 XPASS |
| A/B/C compile cost: G8 `ff212b4`, G10 `44af33c`, G11 `8c9ed1e`, one job | 51403391100 | G11 warm cache 14x at O1; the cold gap is not reduced |

Deep gate: `official-standard` 3 NEW, `official-all-strict` 5 NEW,
`official-all-dynamic` 7 NEW, `luanc-pty-studio` failed. XPASS:
corpus-standard (4), repro (3), official-standard (3), strict (3),
dynamic (5).

## Q8.1 Findings revalidation

| QA | State at G11 `8c9ed1e` | Evidence |
| --- | --- | --- |
| QA-023 `closure.lua` time | **CORRECTED with executed evidence** | `closure` passes in both modes (XPASS over a TIMEOUT baseline); a regression reopens it |
| QA-003 `wrap` error object | **OPEN, not closed**: the 50x run is green and `06_coroutines` passes its four checks, but it flipped at G9 | nondeterministic by the lab's own records |
| QA-026 native Studio PTY | **OPEN**: `start text 'Studio' never rendered`; the other five apps pass | repeated at G10 and G11 |
| QA-031 null `memcpy` | **UBSan-clean again; executed confirmation still partial** | ASan run 51402411535: `pm` stops at `:211` (missing `load`) before the fixed path, `nextvar` passes |
| QA-032 `ipairs` overflow | **CORRECTED and confirmed by execution**: `nextvar` passes in both modes | keeps its mandatory regression |
| QA-033 table use-after-free | **NOT RE-EXECUTED**: no green Interop checkpoint | owner ASan job green at `249a03a` |
| QA-035 `coroutine` segfault | **NOT CLOSED**: 0 crashes at G10/G11, `coroutine` passes both modes and ASan | 3 crashes at G9; one clean campaign is not proof for an intermittent crash |
| QA-036 `calls` segfault | **NOT CLOSED**: strict KNOWN at `:80`, dynamic TIMEOUT (NEW) | no crash reproduced, intermittent |

Closure rule: a deterministic-class failure (a TIMEOUT or a wrong result, like
QA-023) is closed when the executed revalidation passes in both modes; an
intermittent crash (QA-035/036) or a nondeterministic error (QA-003) is not
closed by one clean campaign.

Mandatory regressions stay active: QA-025, QA-028 and QA-032 pass; QA-029 does
not crash (strict `utf8` stays at the AOT boundary `:32`, dynamic `utf8` now
passes).

## Q8.2 Official conformance at G11

| Round | Pin | strict | dynamic |
| --- | --- | --- | --- |
| Q4 | `ff212b4` | 6 pass, 5 skip, 19 known, 1 NEW | 7 pass, 5 skip, 18 known, 1 NEW |
| Q6 | `592640c` | 6 pass, 5 skip, 15 known, 5 NEW | 9 pass, 5 skip, 10 known, 7 NEW, 2 XPASS |
| Q7 | `44af33c` | 7 pass, 5 skip, 13 known, 6 NEW, 1 XPASS | 11 pass, 5 skip, 5 known, 10 NEW, 1 XPASS |
| **Q8** | `8c9ed1e` | **10 pass, 5 skip, 11 known, 5 NEW, 3 XPASS** | **16 pass, 5 skip, 3 known, 7 NEW, 5 XPASS** |

**Exact partition** (`OFFICIAL_MATRIX.md`, raw `official-all-*-8c9ed1e.json`):
XPASS is a subset of PASS, never an extra category. Strict: 10 PASS
(3 XPASS) + 5 SKIP + 11 KNOWN + 5 NEW + 1 EXCLUDED = 32. Dynamic: 16 PASS
(5 XPASS) + 5 SKIP + 3 KNOWN + 7 NEW + 1 EXCLUDED = 32.

Classification:

- **Fully passed in both modes (10)**: `api`, `bwcoercion`, `closure` (XPASS),
  `code`, `coroutine` (XPASS), `gengc`, `nextvar` (XPASS), `tpack`, `tracegc`,
  `vararg`.
- **Pass in dynamic only (6)**: `bitwise` (a missing `bit32` module, not the
  AOT contract), `goto`, `literals` (XPASS), `pm`, `strings` (XPASS), `utf8`.
- **Fails in every mode (6)**: `cstack`, `db`, `errors`, `math` (dynamic
  PASS_STDOUT_DIFF), `sort` (dynamic PASS_STDOUT_DIFF), `verybig`.
- **Timeout (4)**: `calls` (dynamic), `constructs` (dynamic), `gc` (dynamic),
  `locals` (dynamic; in strict `locals` fails at the AOT boundary `:95`).
- **Environment SKIP (5)**: `attrib`, `big`, `events`, `files`, `main`.
  **Excluded**: `heavy`.

NEW triage: strict `cstack:108`, `db:44`, `errors:46`, `locals:95` (AOT
boundary), `sort:297` (`load`); dynamic `calls` TIMEOUT, `locals` TIMEOUT,
`cstack:108`, `db:44`, `errors:30`, `math` PASS_STDOUT_DIFF (the random-seeds
line), `sort` PASS_STDOUT_DIFF (the msec line). Of these, only `db` (:33 ->
:44), `errors` strict (:21 -> :46) and `sort` strict (:98 -> :297) moved
deeper; `cstack:108` and `locals:95` are unchanged from Q7 and `errors`
dynamic moved shallower (:40 -> :30). `math` and `sort` in dynamic are
**presentation differences** (nondeterministic text: random seeds, timing),
not semantic errors; they stay listed as NEW until the owner triages them.

**Owner comparison.** The owner's G11 block claims 12 files passed in its
selection (`bitwise`, `bwcoercion`, `closure`, `coroutine`, `events`, `goto`,
`literals`, `nextvar`, `pm`, `strings`, `utf8`, `vararg`; `math` and `sort`
pass with a nondeterministic-text difference), 2 skip, `errors` at `:30`, and
`calls`/`constructs`/`gc`/`locals` TIMEOUT. The lab corroborates that set in
**dynamic** mode; in strict, `goto`, `pm`, `strings` and `utf8` stay at the AOT
contract and `bitwise` fails on the missing `bit32` module, distinctions the
owner's selection does not make.
`events` is SKIP in the lab because the PUC oracle cannot run it here (it
segfaults in both modes in this round): a **denominator difference**, not a
product result. `errors` at `:30` matches the lab's
dynamic run (strict fails later, at `:46`). The lab's independent 32-file
corpus also adds passing files the owner does not run: `api`, `code`,
`gengc`, `tpack`, `tracegc`.

## Q8.3 Performance

A/B/C in **one job on the same runner** (AMD EPYC 9V45, 4 cores), GNU time
around the LuaNC CLI on the fixed 25-file corpus, 3 samples per file and
level, medians (`q8-evidence/compile-cost-G{8,10,11}-*.{json,md}`). Conditions
are measured separately, never compared across: cold (fresh cache per
sample), warm (primed cache), no_cache (`--no-cache`; the flag exists only at
G11), incremental (primed cache, one changed line).

| Condition | Level/mode | G8 `ff212b4` | G10 `44af33c` | G11 `8c9ed1e` | G11 vs G8 |
| --- | --- | --- | --- | --- | --- |
| cold | O0 strict | 0.57 | 0.63 | 0.71 | **+25%** |
| cold | O1 strict | 1.41 | 1.58 | 1.71 | **+21%** |
| cold | O2 strict | 2.32 | 2.66 | 2.78 | **+20%** |
| cold | O1 dynamic | 1.48 | 1.61 | 1.75 | **+18%** |
| warm | O1 strict | 1.41 (no cache) | 1.59 (no cache) | **0.12** | |
| no_cache | O1 strict | - | - | 1.64 | |
| incremental | O1 strict | 1.43 (no cache) | 1.64 (no cache) | 0.13 | |
| cold RSS | O1 strict, MB | 67.6 | 73.5 | 73.8 | +9% |
| warm RSS | O1 strict, MB | 67.6 | 73.5 | 11.5 | |
| cold size | O1 strict, KB | 200.4 | 240.6 | 247.2 | +23% |

- **The warm-cache gain is real at G11 and only there.** Cache files before
  the measured samples: 5 at G11, **0 at G8 and G10** - their "warm" rows are
  cold recompiles and are never read as warm. At G11 the per-file median falls
  from 1.71 s to 0.12 s at O1 (14x; 23x at O2; workload 42.4 -> 3.0 s) and peak
  RSS from 73.8 to 11.5 MB. `no_cache` (1.64 s) stays at the cold cost, so the
  gain is the object cache, not a side effect.
- **Incremental rebuild**: with a primed cache and one changed line, 0.13 s at
  O1 against 1.71 s cold. The probe measures time and the cache content before
  the samples (5 files), not cache hits: the reuse of the runtime objects is
  the consistent explanation, not something the instrument proves by itself.
- **It does not reduce the cold gap.** Cold G11 is still 18-25% slower than G8
  (Q7 measured 16-17% on another machine; this same-runner A/B is the
  authoritative number) and slower than G10 at every level (O1 strict +8%).
  The cold cost per generation has not gone down.
- **Owner claim on `01_values`** (cold 1679 ms, warm 152 ms, `--no-cache`
  1564 ms): **REPRODUCED in direction at G11** - cold 1570 ms (-6.5%), warm
  110 ms (-28%), no_cache 1480 ms (-5.4%) with this independent instrument on
  another machine; the warm ratio differs most and the exact magnitude is not
  claimed. The 4.3x stage claim remains the owner's instrument's (NO
  VERIFICADO by this lab).
- **Runtime of the programs** (`perf.md` at G11, LuaNC O1 / PUC medians):
  startup 1.00, fib 1.50, tables 1.06, strings 1.00, patterns 0.67, gc 1.07.
  They are millisecond medians (7 samples after 2 warm-ups), so small values
  make the ratios coarse; G8/G10 runtime numbers come from another machine and
  are not compared here.

## Q8.4 Native Dynamic and ABI (DYNABI 5)

- **Identity**: `DYNABI` is `luanc-dynamic-5` (`emit.lua:14`,
  `luanc_rt.c:2608`); the runtime rejects a module whose ABI string differs
  (`luanc_rt.c:3004`). G8 and G10 were `luanc-dynamic-4`, so the bump is inside
  the G11 range (`q8-evidence/dynamic-cache-abi-8c9ed1e.txt`).
- **Executed**: `run_dynamic_cache_tests.lua` PASS in the deep run (status 0:
  cache identity, full content hash before loading, private cache directory,
  concurrent and interrupted builds); native artifact audit 17/17; Native
  Dynamic corpus 7 ok, 0 NEW; dynamic official suite 16 PASS.
- **Relocated distribution / auto-compilation**: product-side. The product pin
  is unchanged, so Q6's green native distribution stands and no g11 campaign
  is repeated.
- **Timeouts**: `calls`/`locals` dynamic TIMEOUT are not attributed to external
  compilation without measurement; the owner documents a per-chunk compile
  cost. The strict/dynamic separation is kept in every table above.

## Q8.5 TermLib and Interop

- **TermLib / LuaMake**: no new product candidate (`dede078` unchanged), so no
  product campaign is repeated; the Q6 verdicts and conditions stand
  (QA-020 launcher probe, QA-021 Studio popup). The Q8 deep run re-ran the
  product suite (green), the product PTY audit (12/12), the native audit
  (17/17), the security audit (15/15) and the LuaMake audit with Xmake
  (12/12) at the same pin.
- **Interop**: `e2a904b` is not a green checkpoint (`matrix` 51398845325
  failed), so no campaign runs and QA-033/034 are not re-executed; `9e300d8`
  remains the last green. LOVE Native stays at Q6's evidence (L1/L2 pass,
  L3 fails in both harnesses). The G11 evaluation is not delayed by Interop.

## Q8.6 Independent verdicts

| # | Component | Verdict | Reason |
| --- | --- | --- | --- |
| 1 | TermLib conventional | **APROBAR** | unchanged candidate; product suite and PTY audit green again |
| 2 | LuaMake conventional | **APROBAR** | Xmake differential 12/12 at the same pin |
| 3 | Studio | **APROBAR CON CONDICIONES** | QA-021 documented; owner confirmation pending (the E2E was not re-run in Q8: the pin is unchanged) |
| 4 | LuaMake native launcher | **RECHAZAR** | QA-020, no fix published at `dede078` |
| 5 | TermLib Native distribution | **APROBAR** | Q6 native distribution green; not re-run (unchanged pin) |
| 6 | LuaNC experimental | **RECHAZAR** - cannot leave the rejected state | the official suite improved (10 files fully passing both modes) and no crash reproduced, but 5 NEW strict and 7 NEW dynamic results remain, `calls`/`locals` time out, QA-026 fails and QA-035/036 are not closed |
| 7 | Interop SDK | **NO VERIFICADO** in Q8 | no green checkpoint; the Q4 approval stays historical |
| 8 | LOVE Native | **RECHAZAR como experimental** | last evidence: L3 fails in both harnesses; no new checkpoint |

**Conventional alpha** (TermLib + LuaMake + Studio): **APROBAR CON CONDICIONES**
(QA-021). **Ecosystem as a whole**: **RECHAZAR** - LuaNC still fails part of
the official suite and the launcher still invokes an interpreter.

**Answer to the priority question**: LuaNC G11 **cannot** leave the rejected
state. It made real progress (`closure`, `coroutine` and `nextvar` now pass in
both modes - 10 files fully pass; 16 of 32 pass in dynamic) and no crash
reproduced, but the official suite still has NEW results and timeouts,
QA-026 fails, and QA-035/036 stay open as intermittent.

---

# Q7 report (historical)

Independent acceptance of the integrated alpha candidate, per component. A
green CI of another agent is a candidate signal, never an acceptance. The Q6
report below is kept as the historical baseline.

## Q7 pins

| Component | Commit | Category |
| --- | --- | --- |
| Quality Lab | `188567e` (round start `965afbd`) | this branch |
| TermLib / LuaMake (G13) | `dede078` | consolidated checkpoint, unchanged since Q6 |
| LuaNC (G10) | `44af33c` | consolidated checkpoint (documentation over the green `3e482c5`) |
| Interop | `9e300d8` | last green checkpoint; the tip `ed0cfbe` is red and not pinned |

G10 identity (`q7-evidence/checkpoints-q7.txt`): `44af33c` is documentation only
(3 files, +33/-5) over `3e482c5`, whose `luanc` run 51235301197 is green (14 jobs
success + 2 skipped by design: *benchmarks (on demand)*, *diagnostics*). At
`44af33c` the `luanc` run 51240217383 was cancelled and `matrix` 51240217357 is
green, so the checkpoint is pinned by code identity, not by its own green run.
The LuaNC branch tip is later than the checkpoint and moved during this
round; a campaign never follows it.

## Q7 campaigns

| Campaign | Run | Result |
| --- | --- | --- |
| deep: official suite both modes, fuzz, benchmarks, six apps, Xmake | 51243955030 | gate rejected: 4 blocking |
| ASan/UBSan focused on official `coroutine`, `calls` | 51243970396 | no crash: known `coroutine:238`, `calls:80` |
| A/B compile-cost probe, G8 and G10 in one job | 51248876549 | G10 is slower on this workload |

Deep gate: `official-standard` 4 NEW, `official-all-strict` 6 NEW,
`official-all-dynamic` 10 NEW, `luanc-pty-studio` failed. XPASS: corpus
`06_coroutines` (4), repro QA-003 (3), official `tpack` in both modes.

## Q7.1 LuaNC G10 revalidation

| QA | State at G10 `44af33c` | Evidence |
| --- | --- | --- |
| QA-031 null `memcpy` | **CORRECTED IN THE SOURCE**, UBSan no longer reports it | `buf_add` returns before `memcpy` when `n == 0`; the sanitized `pm` run now stops at `pm:211` (missing `load`) before that path, so the executed confirmation is partial |
| QA-032 `ipairs` overflow | **CORRECTED IN THE SOURCE**, UBSan no longer reports it | the increment is unsigned (`(uint64_t)i + 1u`); `nextvar` now fails later, at `:488` |
| QA-033 table use-after-free | **NOT RE-EXECUTED** | Interop front: the tip is red, no campaign; the owner's ASan job was green at `249a03a` (`7c5a79e`) |
| QA-035 coroutine segfault | **NOT CLOSED**: 0 crashes at G10 (1 campaign, both modes), 3 crashes at G9 | one clean campaign is not proof for an intermittent crash |
| QA-036 calls segfault | **NOT CLOSED**: 0 crashes at G10; `calls` dynamic is now TIMEOUT | same |
| QA-003 `wrap` error object | **OPEN**: the 50x run was green, but the corpus `06_coroutines` XPASSed here and failed at G9 | nondeterministic by the lab's own records |
| QA-023 `closure.lua` time | **OPEN**: `closure` TIMEOUT (>120 s) in both modes | no measurable progress |
| QA-026 native Studio PTY | **OPEN**: `start text 'Studio' never rendered`; the other five apps pass | owner LuaNC |

Mandatory regressions: QA-025 passes (dynamic corpus, no entry left), QA-028
passes, QA-029 no longer crashes (strict `utf8` stops at the AOT boundary `:32`,
dynamic now **passes**).

## Q7.2 Official conformance at G10

| Round | Pin | strict | dynamic |
| --- | --- | --- | --- |
| Q3 | `b712999` | 6 pass, 5 skip, 19 known, 1 NEW | 7 pass, 5 skip, 9 known, 10 NEW, 1 XPASS |
| Q4 | `ff212b4` | 6 pass, 5 skip, 19 known, 1 NEW | 7 pass, 5 skip, 18 known, 1 NEW |
| Q6 | `592640c` | 6 pass, 5 skip, 15 known, 5 NEW | 9 pass, 5 skip, 10 known, 7 NEW, 2 XPASS |
| **Q7** | `44af33c` | **7 pass, 5 skip, 13 known, 6 NEW, 1 XPASS** | **11 pass, 5 skip, 5 known, 10 NEW, 1 XPASS** |

Classification (`OFFICIAL_MATRIX.md`, raw `official-all-*-44af33c.json`):

- **Complete in both modes (7)**: `api`, `bwcoercion`, `code`, `gengc`,
  `tpack` (XPASS, promoted), `tracegc`, `vararg`.
- **Pass in dynamic only (4)**: `bitwise` (AOT contract), `goto`, `pm`,
  `utf8` - all real dynamic passes now.
- **Crashes**: none in this campaign (G9 had `coroutine` in both modes and
  `calls` in dynamic).
- **Incompatible with the strict contract**: `constructs`, `math`, `verybig`
  (KNOWN) and `utf8` (KNOWN, the `load()` boundary).
- **Timeout**: `closure` (both), `gc` (dynamic), `calls` and `locals`
  (dynamic; the owner documents the per-chunk compile cost).
- **Moved deeper, still failing (NEW signature)**: `db` (`:16` -> `:33`),
  `errors` (`:20` -> `:21`/`:40`), `nextvar` (`:456` -> `:488`), `sort`
  (`:16` -> `:98`), `math` dynamic (`:47` -> `:418`), `strings` dynamic
  (`:15` -> `:407`), `constructs` dynamic, `cstack` (`:108`), `locals` strict
  (now the AOT boundary at `:95`).
- **Environment SKIP (5)**: `attrib`, `big`, `events`, `files`, `main`.
  **Excluded**: `heavy`.

The owner's seven files, revalidated: `bitwise` (dynamic), `bwcoercion`,
`goto` (dynamic), `pm` (dynamic), `utf8` (dynamic), `vararg` pass as claimed;
`events` is SKIP in the lab because the PUC oracle cannot run it here (it
segfaults in dynamic mode, it fails an assertion in strict) - a **denominator
difference**, not a product result. `tpack` passes in both
modes. The lab's selection is the full 32-file `--all` run in both modes; the
owner's list has 21 entries, so files like `api`, `code`, `db`,
`cstack`, `gengc` and `tracegc` have no owner counterpart.

Debug front: the official `db` file now fails at `:33` (was `:16` at G9), so the
debug tests progress further but still fail; the individual hook kinds are not
isolated by the official file, and the owner's per-hook evidence is its own,
not the lab's.

## Q7.3 Performance

The owner's numbers come from `benchmarks/profile.lua` (the compiler compiling
itself), interpreted vs native, at `bf0c08d`: types 136.8/204.9 -> 31.5/46.9 ms
(4.3x), total 438.4/739.7 -> 330.8/529.9 ms (-24%), and 1473 KB retained after a
collection instead of 2943 KB. The lab's instrument is independent: GNU time
around the LuaNC CLI on the fixed 25-file corpus, measuring wall seconds and
peak RSS of the whole compile (CLI + gcc), with both revisions in **one job on
the same machine**.

| Mode | Level | G8 median s | G10 median s | Delta | G8 RSS MB | G10 RSS MB | G8 size KB | G10 size KB |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| strict | O0 | 0.56 | 0.65 | **+16%** | 50.9 | 55.3 | 256.2 | 300.7 |
| strict | O1 | 1.44 | 1.69 | **+17%** | 67.6 | 72.3 | 200.4 | 240.6 |
| strict | O2 | 2.45 | 2.85 | **+16%** | 78.9 | 84.4 | 208.4 | 258.0 |
| dynamic | O1 | 1.59 | 1.65 | +4% | 68.3 | 72.8 | 216.9 | 257.1 |

- **Types 4.3x faster: NO VERIFICADO.** The lab's instrument is end-to-end and
  cannot isolate a compiler stage; the claim is the owner's instrument's.
- **Total -24%: NO REPRODUCIDO.** On the corpus the G10 compile is 16-17%
  slower at O0/O1/O2 (3 samples per file and level; the direction holds for
  24-25 of 25 files in strict and 23 of 25 in dynamic), with 7% more peak
  RSS and 17-24% larger artifacts, which the C compiler also pays for.
- **Retained memory -50%: NO REPRODUCIDO** by the lab's proxy (peak RSS is 7%
  higher, not 50% lower); it is a different quantity from "retained after a
  collection".
- **Generated code**: the LuaNC/PUC ratio at O1 (each run on its own machine)
  is roughly neutral: fib 1.14 -> 1.20, gc 1.09 -> 1.07, tables 1.09 -> 1.06,
  patterns 1.00 -> 0.67, startup and strings 1.00. The two runs had different
  CPUs, so no change is attributed to the engine; `patterns` (1.00 -> 0.67)
  is the only one worth re-measuring.
- **Native Dynamic cost**: at G10 the dynamic O1 compile (1.65 s) is at the
  strict O1 cost (1.69 s) on the same machine; at G8 it was 10% over strict.
  The run-time per-chunk compile cost is what the owner documents for the
  dynamic timeouts (`calls`, `locals`, `gc`, `constructs`).

The owner may still be right about the stage it measured; the lab cannot
generalize a stage improvement into an overall speedup, and on the corpus the
overall cost did not improve.

## Q7.4 TermLib and LuaMake

No new product candidate: `dede078` is unchanged since Q6, so no product
campaign is repeated (`matrix` and `G10 integration` remain green there). The
Q6 acceptance and its conditions stand: QA-020 (launcher probe, exit 99) and
QA-021 (Studio popup in the g11 job) remain open, and QA-028/QA-030 remain
mandatory. The Q7 deep run re-ran the product suite and the PTY audit at the
same pin (both green), but not the g11 campaign.

## Q7.5 Interop and LOVE Native

Not evaluated this round. The Interop tip `ed0cfbe` is not a checkpoint:
`luanc-interop` 51241565286 and `matrix` 51241565315 are red. No campaign runs
and QA-033/QA-034 are not re-executed (QA-034 is fixed in the source, QA-033 was
green in the owner's ASan job at `249a03a`). The last lab evidence for LOVE
Native stays Q6's: L1/L2 pass, L3 fails in both the lab and the owner's job.
When a green Interop checkpoint exists, the full list (SDK installed and
relocated, multi-state, lazy AOT pools, LOVE L1-L4, threads and channels,
external game corpus, audio/video, LuaMake init/build/run/package, Linux and
Windows distribution) is re-run.

## Q7.6 Independent verdicts

| # | Component | Verdict | Reason |
| --- | --- | --- | --- |
| 1 | TermLib conventional | **APROBAR** | unchanged candidate; Q6 evidence stands, product suite and PTY audit green again in Q7 |
| 2 | LuaMake conventional | **APROBAR** | four modalities 22/22 and the Xmake differential 12/12 stand (unchanged pin; deep audit 12/12 again) |
| 3 | Studio | **APROBAR CON CONDICIONES** | QA-021 documented; owner confirmation pending (the E2E was not re-run in Q7: the pin is unchanged) |
| 4 | LuaMake native launcher | **RECHAZAR** | QA-020, no fix published at `dede078` |
| 5 | TermLib Native distribution | **APROBAR** | Q6 native distribution green; not re-run (unchanged pin) |
| 6 | LuaNC experimental | **RECHAZAR** - cannot leave the rejected state | no crash this round, but 6/10 NEW official results, QA-026, QA-023, QA-003, and QA-035/036 not closed |
| 7 | Interop SDK | **NO VERIFICADO** in Q7 | the tip is red; the Q4 approval stays historical |
| 8 | LOVE Native | **RECHAZAR como experimental** | last evidence: L3 fails in both harnesses; no new checkpoint |

**Conventional alpha** (TermLib + LuaMake + Studio): **APROBAR CON CONDICIONES**
(QA-021). **Ecosystem as a whole**: **RECHAZAR** - LuaNC still fails the official
suite and the launcher still invokes an interpreter.

**Answer to the priority question**: LuaNC G10 **cannot** leave the rejected
state: it fixed several findings and stopped crashing in this campaign, but it
has open critical/intermittent items and no complete official file set close to
the reference.

---

# Q6 report (historical)

Independent acceptance of the integrated alpha candidate of TermLib, LuaMake,
LuaNC and Interop, decided **per component**. A green CI of another agent is a
candidate signal, never an acceptance; only this lab's pinned campaigns decide.
The Q5 report below is kept as the historical baseline.

## Q6 pins

| Component | Commit | Category |
| --- | --- | --- |
| Quality Lab | campaigns at `1db0c91` (deep, g11), `1de6e8b` (love), `6af2efc` (asan); round start `0f5141e`, report `2ec7487` | this branch |
| TermLib / LuaMake (G13) | `dede078` | consolidated checkpoint |
| LuaNC (G9) | `592640c` | consolidated checkpoint (documentation over the green `57b5bb5`) |
| Interop | `9e300d8` | last green checkpoint; the tip `249a03a` is red and not pinned |

Checkpoint evidence (`q6-evidence/checkpoints-q6.txt`): G13 `dede078` has
`matrix` 50988885895 and `G10 integration` 50988877856 green, and its `luanc`
run 50988885936 only had *macOS (clang)* cancelled. G9 `592640c` has `matrix`
51000412526 green; its `luanc` run 51000412515 was **cancelled**, and its code
is `57b5bb5` (`luanc` 50996388576 green; the G9 status document reports 14 jobs success + 1 skipped) plus
documentation. Interop `249a03a` has `luanc-interop` 50991667443 and `matrix`
50991667654 red. The owner's I5 checkpoint `2b02087` is also red or cancelled,
so no green Interop candidate exists.

## Q6 campaigns

| Campaign | Run | Gate |
| --- | --- | --- |
| deep: official suite in both modes, fuzz, benchmarks, PTY of the six apps | 51002685106 | **REJECTED**, 4 blocking |
| g11: integrated G13 product | 51002739077 | **REJECTED**, 3 blocking |
| LOVE focused at Interop `249a03a` | 51005954417 | L1/L2 pass, L3 fails |
| ASan/UBSan focused on official `coroutine` | 51008222593 | no crash reproduced |

Deep gate: `official-standard` 4 NEW, `official-all-strict` 5 NEW,
`official-all-dynamic` 7 NEW, `luanc-pty-studio` failed; XPASS: repro QA-003
(3), dynamic `goto`/`pm` (2).
G11 gate: `official-standard` 4 NEW, `g11-native-contract` failed,
`g11-studio-e2e` failed; XPASS: corpus `06_coroutines` (4), repro QA-003 (3).

## Q6.1 LuaNC G9 revalidation

| QA | State at G9 `592640c` | Evidence |
| --- | --- | --- |
| QA-029 `utf8.char` stack smash | **CORREGIDO** | no crash: strict stops at the AOT boundary (`utf8.lua:32`), dynamic fails at `utf8.lua:178`; under ASan/UBSan (deep 51002685106, `official-sanitized`) `utf8` reports no sanitizer error, only the AOT boundary at `:32`; the buffer is sized in the source |
| QA-025 `load` environment | **CORREGIDO** | `dyn_06_references` passes in the Native Dynamic corpus; promoted to mandatory |
| QA-028 `ipairs`/`__index` | corrected at `ff212b4`, still passing | mandatory repro and corpus, no XPASS |
| QA-031 `buf_add` null `memcpy` | **PRESENT** | UBSan `luanc_pattern.c:56`, official `pm` |
| QA-032 `ipairs` counter overflow | **PRESENT** | UBSan `luanc_lib.c:257`, official `nextvar` |
| QA-003 `wrap` error object | **OPEN** | the 50x repro run was green at every level, but the corpus `06_coroutines` failed at all four checks in the same campaign and passed in the g11 run: nondeterministic |
| QA-023 `closure.lua` time | **OPEN** | `closure` TIMEOUT (>120 s) in both modes |
| QA-026 native Studio PTY | **OPEN** | `FAIL studio (native): start text 'Studio' never rendered`; the other five apps pass |
| QA-035 coroutine segfault (new) | **CONFIRMED** | signal 11 in strict, in dynamic and in the g11 campaign (official sample against LuaNC `592640c`); ASan does not reproduce it (known `:238` instead) |
| QA-036 calls segfault (new) | **CONFIRMED** | signal 11 in Native Dynamic |

Owner-communicated fixes are not accepted until their regression executes: QA-029
and QA-025 are accepted because the lab executed them; QA-031/032 are not fixed
despite the G9 block listing.

## Q6.2 Official conformance at G9

| Round | Pin | strict | dynamic |
| --- | --- | --- | --- |
| Q3 | `b712999` | 6 pass, 5 skip, 19 known, 1 NEW | 7 pass, 5 skip, 9 known, 10 NEW |
| Q4 | `ff212b4` | 6 pass, 5 skip, 19 known, 1 NEW | 7 pass, 5 skip, 18 known, 1 NEW |
| Q5 | `ff212b4` | no full campaign (only the standard sample) | - |
| **Q6** | `592640c` | **6 pass, 5 skip, 15 known, 5 NEW** | **9 pass, 5 skip, 10 known, 7 NEW, 2 XPASS** |

Classification (`OFFICIAL_MATRIX.md`, raw `official-all-*-592640c.json`):

- **Complete in both modes (6)**: `api`, `bwcoercion`, `code`, `gengc`,
  `tracegc`, `vararg` - the same set as Q4.
- **Pass in dynamic only (3)**: `bitwise` (AOT contract), `goto` and `pm`
  (XPASS, promoted).
- **Crashes (NEW)**: `coroutine` in both modes (QA-035) and `calls` in dynamic
  (QA-036).
- **Incompatible with the strict contract**: `constructs`, `math`, `verybig`
  (KNOWN) and `utf8` (now at the same `load()` boundary instead of crashing).
- **Timeout**: `closure` (both), `constructs` and `gc` (dynamic), all KNOWN.
- **Moved deeper, still failing (NEW signature)**: `cstack` (`:24` -> `:108`),
  `locals` (`:74` -> `:75`, the `_ENV` upvalue name), `nextvar` (`:8` -> `:456`,
  `table.remove` on `[0]`), `errors` dynamic (`tostring` -> `tonumber`).
- **Environment SKIP (5)**: `attrib`, `big`, `events`, `files`, `main` (the
  oracle itself cannot run them here). **Excluded by design**: `heavy`.

Real progress: in dynamic, 7 files passed in Q4 and 9 pass now - 2 of them XPASS (`goto`, `pm`), that is 7 already passing plus 2 KNOWN files now passing and promoted; the `utf8` stack smash is gone.
The fall of the "known" count is not all progress: signatures that moved are NEW
until triaged, and partial advances are not counted as passing files.

## Q6.3 G13 acceptance at `dede078`

Passing in the g11 campaign: the TermLib suite, **all four LuaMake contract
modalities 22/22**, the native distribution (restore, relocate, use, uninstall),
real terminals (tmux, kitty, foot), the bounded soaks, the product PTY audit
(12/12) and the deep LuaMake audit with Xmake 3.1.3 (12/12). In the deep
campaign the six native apps pass except Studio, and the Notes PTY scenario
passes (the LuaNC pin's `pty_apps.py`: the app runs, quits and restores
termios; the notes scenario creates and saves notes and reopens one,
`pty_apps.py:187-227` and `:350-356`, so user data is preserved). The
**visual normalization of `3161b28` is NO VERIFICADO** by this lab: the fix
lives in the G13 tree and the only step that runs `pty_apps.py` uses the LuaNC
pin `592640c`, which does not contain it.

Failing:

- **QA-020 (launcher)**: the four modalities pass, but the launcher probe of a
  binary target with no interpreter still invokes one (exit 99). The product
  has not published a fix at `dede078`.
- **QA-021 (Studio E2E)**: 3/3 attempts fail on `completion dialog opened` in
  the g11 job, while the minimal job passed 3/3 at `53d9671`
  (`q5-evidence/studio-minimal-50987795827.txt`). The completion inserts text
  and every other check passes; the exact interfering factor is not
  identified, and a UI race under load is not excluded. Documented limitation
  with an open question for the Studio owner; the regression stays active.
- The four NEW official entries of the g11 job belong to **LuaNC**, not to
  TermLib: they run the official suite against the LuaNC pin.

## Q6.4 Interop and LOVE Native

No Interop SDK campaign runs this round: the tip is red (the focused LOVE run is not a campaign and runs no SDK tests). Static/owner evidence
(`q6-evidence/interop-249a03a-static.txt`):

- **QA-034 fixed in the source (not re-executed)**: `love_native_build.sh` is `100755` at
  `249a03a` and `05a3ff6` invokes it through bash. The LOVE job at that commit
  now fails at L3, no longer at the permission.
- **QA-033**: the owner's *ASan + UBSan + GC stress* job is green at `249a03a`
  and `7c5a79e` roots the C-array call values across the call. Lab re-execution
  waits for a green Interop checkpoint.

LOVE Native, comparable conditions (`q6-evidence/love-249a03a-lab.txt`): at
the same commit, runner image, LOVE 11.5 source and script, the lab run
51005954417 passes **L1 and L2** and fails **L3** ("native run 1 did not exit
cleanly"), while the owner passes L1/L2 and fails L3 ("run 2"). The old lab L1
failure ("Untitled" window, at `9e300d8`) no longer reproduces at `249a03a`;
that is consistent with the post-`9e300d8` LOVE build-path fixes (`0b160ab`,
`05a3ff6`), but the cause is not isolated. L3 fails in both environments, so it
is not specific to the lab's setup; whether the cause is the engine or the L3
driver script is not determined, and no exact cause is attributed. I5 is not consolidated and the SDK/LÖVE walkthrough is not verified.

## Q6.5 Independent verdicts

| # | Component | Verdict | Reason |
| --- | --- | --- | --- |
| 1 | TermLib conventional | **APROBAR** | suite, product PTY 12/12, real terminals and soaks green at `dede078` |
| 2 | LuaMake conventional | **APROBAR** | four modalities 22/22 each and the Xmake 3.1.3 differential 12/12 |
| 3 | Studio | **APROBAR CON CONDICIONES** | QA-021 documented (popup assertion context-dependent, functionality works); owner must confirm the timing and the release notes must record it |
| 4 | LuaMake native launcher | **RECHAZAR** | QA-020: the probe without an interpreter invokes one (exit 99) |
| 5 | TermLib Native distribution | **APROBAR** | native distribution restore/relocate/use/uninstall green at `dede078` |
| 6 | LuaNC experimental | **RECHAZAR** | QA-035/036 crashes first, then QA-031/032, QA-023, QA-026, QA-003; 6 of 32 official files complete in strict, 9 in dynamic |
| 7 | Interop SDK | **NO VERIFICADO en Q6** | no green Interop checkpoint; the Q4 approval at `9e300d8` remains historical, not revalidated |
| 8 | LOVE Native | **RECHAZAR como experimental** | L3 fails in both the lab and the owner's job at `249a03a` |

**Conventional alpha** (TermLib + LuaMake + Studio): **APROBAR CON CONDICIONES**
(QA-021 documented and confirmed by the Studio owner). The native launcher,
LuaNC, LOVE Native and Interop are outside that claim: they are experimental or
unverified and are not presented as supported.

**Ecosystem as a whole**: **RECHAZAR** today - LuaNC crashes on the official
suite and the native launcher still invokes an interpreter.

**Before publishing the conventional alpha**: record QA-021 in the release
notes, keep its regression test, and have the Studio owner confirm whether the
assertion's timing is fixed or accepted.

---

# Q5 report (historical)

Independent acceptance of the future integrated alpha candidate of TermLib,
LuaMake, LuaNC and Interop. This report decides **per component**: a documented
limitation of an experimental extension is not an automatic blocker of the
others. The Q4 report below is kept as the historical baseline.

A green CI of another agent is a **candidate signal, never an acceptance**.

## Q5 pins

| Component | Commit | Category |
| --- | --- | --- |
| Quality Lab | `ba5151c` (round start `0dd50cd`) | pinned candidate (this branch) |
| TermLib / LuaMake (G13) | `53d9671` | pinned candidate, unchanged from Q4 |
| LuaNC | `ff212b4` | pinned candidate: the last green checkpoint |
| Interop | `9e300d8` | pinned candidate: the last green checkpoint |

Tips observed at Q5.0 are **not** pinned: LuaNC `3f243c7` (its `luanc` run is red:
native differential gcc/clang, macOS, ASan/UBSan with a `12_closures` line 20
mismatch `true\tnil` vs `true`, cross aarch64) and Interop `f618c79` (its
`luanc-interop` run is red: QA-033 ASan heap-use-after-free, QA-034 missing
executable bit; `matrix` red on Bionic). A revision whose own CI is red is not a
checkpoint.

Per-campaign Interop pin: the interop campaign's pin file names the last green
checkpoint `9e300d8`; the standard/g11/deep pin files still name `8629874`, the
mission's candidate, and their provenance records it. No interop test runs in
those profiles - the value is recorded, not executed.

## Q5 evidence

| Check | Run | Outcome |
| --- | --- | --- |
| standard workflow at the Q4 checkpoint | 50985210979 at `0dd50cd` | gate rejects only the official `utf8` (QA-029); the XPASS entries are QA-003 |
| Studio, minimal job (mirrors the owner's matrix job) | 50987795827 | **3/3 attempts pass** (exit 0), 2m33s |
| Studio in the g11 job (Q4) | 50967041295 | 3/3 attempts fail only the completion-popup header |

## Q5.1 Studio (QA-021)

The same commit `53d9671`, the same test, the same pinned lua-language-server
3.19.4, clangd and runner image give opposite results depending on the job:

- **Minimal job** (`studio-e2e`, run 50987795827): gh-actions-lua 5.4, luals,
  clangd, a real git checkout of the pinned commit, nothing else - 3/3 pass.
- **Long g11 job** (runs 50964079619, 50967041295): after the PTY suites,
  terminals, soaks and audits - 3/3 fail on `FAIL completion dialog opened`
  (`'Completion (' never appeared in 15.0s`), while the completion still
  inserts text and every other check passes.

So reception and insertion are functional; the failing part is the harness's
fixed-time capture of the popup header, which depends on the surrounding job
(most plausibly latency of the language server or of the UI under the state the
earlier steps leave). The two experiments differ in many factors, so a Studio
UI race under load is **not excluded**: the failure is environment-dependent,
the exact interfering factor is not identified, and it is not proven to be
purely visual. Classification: **documented limitation with an open question
for the Studio owner**; the regression test is kept (`q5-evidence/`
`studio-minimal-50987795827.txt` for the passing job).

## Q5.2 Launcher and distribution (QA-020)

Not revalidated: the product tip is still `53d9671` and no launcher fix is
published there. QA-028 and QA-030 stay mandatory tests (both corrected in Q4):
a regression reopens them as NEW. The native contract's four modalities pass;
the launcher probe of a binary target still invokes an interpreter (QA-020).

## Q5.3 LuaNC

No consolidated checkpoint exists: the tip's own CI is red (see Q5 pins). The
tip also carries static fixes that are **not accepted without executed
evidence**:

- `6c3e376`: `utf8.char` now sizes its buffer (QA-029 candidate fix) and
  `load` environments are chunk-local (QA-025 candidate fix).
- QA-031 (`buf_add` null `memcpy`) and QA-032 (`ipairs` counter overflow) are
  still present statically in the source at `3f243c7` (read with `git show`;
  the lab did not execute that tip).

QA-003, QA-023, QA-025 and QA-026 stay open. LuaNC is not approved: it has an
unexpected abort (QA-029), unresolved sanitizer evidence at its own tip, and
QA-033 (heap-use-after-free) observed in the Interop tree.

## Q5.4 Interop and LOVE Native

- **Interop SDK** stays approved in its own scope from the Q4 run at `9e300d8`.
- The Interop tip `f618c79` is not a checkpoint: QA-034 (the LOVE build script
  committed `100644`, exit 126 in the owner's CI) and QA-033 (ASan
  heap-use-after-free in `lnc_hashvalue` under the lume suite) are its own CI's
  evidence (`q5-evidence/interop-tip-f618c79.txt`). I5 is not consolidated.
- **LOVE Native** remains not executable in this lab: three runs (two with
  pinned log excerpts) build the authentic engine and open a window titled
  `Untitled` that never runs the game's `main.lua`, while the owner's job is
  green at `9e300d8`. The cause is not attributed. The independent LuaMake
  LÖVE walkthrough (init, build, run, package, `5049515`) cannot be verified
  until I5 is consolidated.

## Q5.5 Definitive acceptance of the conventional alpha

| Component | Verdict | Reason |
| --- | --- | --- |
| TermLib conventional | **APROBAR** | TermLib suite and PTY audit (`hello`, `studio`) green in the Q5 standard run; real terminals and bounded soaks green in the Q4 g11 run at the same pin (50964079619), cited as such |
| LuaMake conventional | **APROBAR** | four contract modalities 22/22 (Q4 g11 run 50967041295) and the Xmake 3.1.3 differential green (Q4 deep run 50964558638), same pin; the Q5 standard run skips xmake (deep only) |
| Studio | **APROBAR CON CONDICIONES** | QA-021 is documented as a limitation (popup assertion context-dependent; functionality works), but the owner should confirm the timing and it must appear in the release notes |
| **Overall conventional alpha** (TermLib + LuaMake + Studio) | **APROBAR CON CONDICIONES** | the only condition is QA-021's documentation and the Studio owner's confirmation; no blocking defect is known in the conventional scope |

**Must be met before publishing**: record QA-021 in the release notes and keep
its regression test; the Studio owner confirms whether the assertion's timing
(the interfering step) is fixed or accepted.

**Documented non-blocking limitations**: QA-021 (context-dependent popup
assertion; 3/3 pass in the minimal job, 3/3 fail in the g11 job).
**Kept out of the alpha claim (experimental, not approved)**: LuaNC (QA-029,
QA-031, QA-032, QA-033, QA-003, QA-023, QA-025, QA-026), the native launcher
(QA-020), LOVE Native (not executable here), and the Interop SDK is approved
only in its own scope. None of them is presented as supported.

---

# Q4 report (historical)

Independent acceptance of the future integrated alpha candidate of TermLib,
LuaMake, LuaNC and Interop. This report decides **per component**: a documented
limitation of an experimental extension is not an automatic blocker of the
others.

A green CI of another agent is a **candidate signal, never an acceptance**:
every verdict below comes from this lab's own pinned campaign.

## Q4 pins

| Component | Commit | Category |
| --- | --- | --- |
| Quality Lab | campaigns at `33568fe`, `16b5742`, `4320e3d`; triage and report on this branch (`725949b` onwards) | pinned candidate (this branch) |
| TermLib / LuaMake (G13 successor) | `53d96714b2469cd5462ae7ac377f85936393f94e` | pinned candidate |
| LuaNC (G8) | `ff212b4621ae4ce1ecae8354635e83d2c57fbc2a` | pinned candidate (`luanc` + `matrix` CI green) |
| Interop | `8629874` in the standard/g11/deep campaigns; `9e300d8` in the interop campaign | pinned candidate (`9e300d8` is the first fully green `luanc-interop` checkpoint, run 50963497801) |
| Historical baseline (Q3) | product `f2c28b7`, LuaNC `b712999`, Interop `83f0636` | historical, never overwritten |
| Historical baseline (Q2) | product `5019548`, LuaNC `84983ea`, Interop `8082131` | historical, never overwritten |

The mission named Interop `8629874`; its `luanc-interop` workflow was cancelled by
later pushes (its matrix was green), so the interop campaign used `9e300d8`, two
commits later (a test and a docs commit), whose run is green in every job. The
other campaigns of the round ran with `8629874`, as their provenance records.

At the G13 successor the product's `matrix` and `G10 integration` runs are green,
but its `luanc` pull-request run 50955447164 failed one job: *TermLib applications
(PTY, native vs reference)*, Notes visual equivalence (reference-only text). The
lab's `luanc-pty-notes` passed at the same pin, so that failure did not reproduce.

## Q4 evidence (every run pins its commits in its provenance)

| Campaign | Run | Lab | TermLib | LuaNC | Interop | Outcome |
| --- | --- | --- | --- | --- | --- | --- |
| standard | 50964060392 | `33568fe` | `53d9671` | `ff212b4` | `8629874` | gate rejects: QA-029 official `utf8`; QA-028 XPASS triaged and promoted |
| g11 | 50964079619 | `33568fe` | `53d9671` | `ff212b4` | `8629874` | native distribution green; contract 22/22 x4; launcher probe fails; Studio E2E fails; official `utf8` |
| g11 repeated Studio | 50967041295 | `16b5742` | `53d9671` | `ff212b4` | `8629874` | Studio 3/3 attempts fail only the completion popup header; distribution green; launcher probe fails |
| deep/all (strict + dynamic) | 50964558638 | `33568fe` | `53d9671` | `ff212b4` | `8629874` | strict 6 pass/5 skip/19 known/1 NEW; dynamic 7/5/18/1; QA-003 150/150; Studio PTY fails, five apps pass; fuzz, benchmarks and audits green |
| interop | 50970724891 | `b6d21a6` | `53d9671` | `ff212b4` | `9e300d8` | Interop SDK suite, artifact audit and regressions exit 0; LOVE Native job fails at L1 |
| deep with sanitizers | 50972873895 | `4320e3d` | `53d9671` | `ff212b4` | `8629874` | UBSan names the QA-029 overflow (`lib_utf8_char`, `char buf[8]`), plus QA-031 (`pm`) and QA-032 (`nextvar`) |

## Q4.1 priority findings

| Finding | Q4 status | Evidence |
| --- | --- | --- |
| QA-028 `ipairs`/`__index` | **CORRECTED** (`84fa711`) | repro O0/O1/O2 and `14_tables` all levels; promoted to mandatory |
| QA-030 relocated distribution | **CORRECTED** | distribution lifecycle green; `d7f9de0`: the test had deleted a live runtime file, the identity check was right |
| QA-020 native contract | **PARTIAL** | four modalities 22/22 with interpreters masked (`ab492ba`); the launcher probe still invokes an interpreter (exit 99) |
| QA-021 Studio completion dialog | **INCIERTO** | 3/3 synchronized lab attempts fail only the popup header assertion while completion inserts text; the product matrix and 10x jobs are green at the same commit |
| QA-029 official `utf8` | **CONFIRMED open** (critical), site named | stack smash, signal 6, in strict and Native Dynamic; UBSan run 50972873895: `lib_utf8_char` writes past `char buf[8]` (`luanc_lib.c:2200`) |
| QA-025 loaded chunk env | **CONFIRMED open** | Native Dynamic corpus `dyn_06_references`: `reassign false false` |
| QA-003 `coroutine.wrap` | **intermittent** | 3 levels x 50 repeats all OK in the deep campaign (`reports/repro-qa003-50964558638.json`), while another standard run failed `06_coroutines` at three levels: rate not zero, stays baselined |
| QA-023 `closure` timeout | **CONFIRMED open** | TIMEOUT in both modes (120 s) |
| QA-026 native Studio PTY | **CONFIRMED open** | `luanc-pty-studio` exit 1; notes, files, monitor, dbexplorer, logviewer pass |

## Q4.3 runtime compatibility (DYNABI 4)

`ff212b4` bumps the Native Dynamic ABI to `luanc-dynamic-4` (a `lnc_state` layout
change). The commit states the intent: a module built before the change is
refused by the runtime signature check. That is a design statement from the
commit (`ff212b4`), not something the lab staged and observed.

- Every campaign materializes **source snapshots** (`setup.sh` = `git archive`
  of a published commit) and every CI run starts on a fresh runner workspace.
  `setup.sh` does not clear a reused directory (`mkdir -p` + extract), so a
  local `.work` directory reused across runs is not a snapshot guarantee; the
  CI runs are. No committed shared object exists in the pinned trees, and the
  only ELF files are three fixtures of the examples/tests
  (`q4-evidence/dynabi-tree.txt`: the rust-c example's `.o` and `app`, and
  `compiler/tests/manifests/app/manifest_app`); every campaign program is
  built through `luanc.lua` from the materialized sources.
- Within a run, a host and the modules it loads are built from the same pinned
  tree; the native distribution test is the front where an installed host and
  its installed modules meet, and its lifecycle is green at `53d9671`.
- Differential corpus at `ff212b4`: strict 0 NEW (the QA-028 area promoted
  after passing); Native Dynamic 2 NEW in the run, triaged afterwards into
  `quality/baseline-dynamic.txt` (commit `725949b`): `dyn_06_references` =
  QA-025 and `dyn_02_load_error` = chunk-name diagnostic difference. The run
  report itself lists them as NEW; the reclassification is later.
- Official matrix both modes: the strict mode is identical to Q3 (6 pass,
  5 skip, 19 known, 1 NEW); the dynamic mode has the same complete-pass count
  (7) and its NEW count fell from 10 to 1 because the Q3 dynamic NEWs were
  triaged into `oracle/baseline-dynamic.txt` - the remaining NEW is `utf8`
  (QA-029) in both modes.
- Sanitizers: the product's own ASan/UBSan jobs are green at `ff212b4` (owner
  CI), and the lab's sanitized official run (50972873895) executed
  `utf8`, `strings`, `pm` and `nextvar`: UBSan reports the QA-029 overflow in
  `lib_utf8_char`, a null-destination `memcpy` in `buf_add` (QA-031, `pm`) and
  the `ipairs` counter overflow (QA-032, `nextvar`); `strings` stops at its
  known missing-stdlib line. UBSan halts at the first error, so ASan did not
  get to add a second report at those sites.

## Q4.4 Interop and LOVE Native

- **Interop SDK**: approved for its own declared scope at `9e300d8` - the SDK
  suite, artifact audit and regression suite exit 0 in run 50970724891.
- **LOVE Native**: the owner's checkpoint at `9e300d8` is green including the
  LOVE job, but this lab cannot execute L1: two runs with pinned log excerpts
  (`50946146676` at `83f0636`, `50970724891` at `9e300d8`; a third,
  `50943470766`, is recorded in the Q3 report) build the authentic engine,
  open a window titled `Untitled` (800x600) and never run the game's
  `main.lua`, so the search for a `LOVE Native` window times out
  (`quality/reports/q4-evidence/love-l1-*.txt`). The logged AOT registry lines
  of the fixture block match the owner's (same module keys, hashes and source
  sizes in the first block; the full registry is not compared), and both
  workflows use the same engine commit, patch, dependency list and script. The
  cause is **not attributed**: a harness/environment difference and a
  load-dependent race in the product are both possible, and the lab cannot
  confirm L1/L2 independently. Owner runs: green at `b8cbc2f`, then at
  `cbb669a` the game ran and failed on input timing (`moves=2`).

## Q4 verdicts

| Component | Verdict | Reason |
| --- | --- | --- |
| TermLib conventional (library, apps) | **APROBAR CON CONDICIONES** | TermLib suite, PTY audit (`hello`, `studio`), real terminals and soaks green; the six applications' PTY runs in the lab are the native LuaNC builds (only Studio fails, QA-026). Condition: QA-021 completion-popup assertion is INCIERTO |
| Studio | **APROBAR CON CONDICIONES** | the E2E is red only on the completion-popup header in 3/3 attempts (51 PASS lines, one FAIL each: `q4-evidence/studio-e2e-50967041295.txt`); the native Studio PTY is QA-026, under LuaNC |
| LuaMake conventional | **APROBAR** | the four contract modalities report 22/22 (`q4-evidence/native-contract-50967041295.txt`) and the Xmake differential (v3.1.3, pinned in `quality.yml`) is green; the contract step's only red is the launcher probe (QA-020, judged separately) |
| LuaMake native launcher | **RECHAZAR** | QA-020 partial: a binary target's launcher invokes an interpreter when none is available |
| TermLib Native distribution | **APROBAR** | QA-030 corrected: install, upgrade, rollback, relocation, use without an interpreter, uninstall |
| LuaNC experimental | **RECHAZAR** | QA-029 (critical crash in both modes), QA-025, QA-026, QA-023, QA-003, QA-031/032 (UB, low); only 6-7 of 32 official files fully pass |
| Interop SDK experimental | **APROBAR** (its own declared scope) | suite, artifact audit and regressions green at the green checkpoint |
| LOVE Native experimental | **NO APROBADO como experimental** | the lab could not execute L1 (harness-side, deterministic); the owner's green checkpoint is not independently confirmed |
| **Overall first alpha** (TermLib + LuaMake + Studio, conventional runtime) | **APROBAR CON CONDICIONES** | condition: QA-021 must be resolved or accepted as a known Studio limitation; the native and experimental extensions (LuaNC, native distribution apps, Interop, LOVE) stay out of the alpha claim |

---

# Q3 report (historical baseline)

## Pins of this campaign

| Component | Commit | Category |
| --- | --- | --- |
| Quality Lab | `18b1655` | pinned candidate (this branch) |
| TermLib / LuaMake (G13) | `f2c28b7893939cefe6c31fc1ada6451ceb8f27b9` | pinned candidate |
| LuaNC | `b71299936825ccdf6e57601f5dda2f2bd5e732bc` | exploratory (no post-G7 green CI) |
| Interop | `83f0636f4592d6ad40848821be25056ec1e528bd` | pinned candidate (I4) |
| Historical baseline (Q2) | product `5019548`, LuaNC `84983ea`, Interop `8082131` | historical, never overwritten |

The LuaNC pin is the tip at reconciliation, not a consolidated checkpoint: the
last fully green `luanc` CI is G7 `beba6cf`. A result at the tip is
**exploratory progress** until LuaNC publishes a green checkpoint; it is never
reported as "test passed" because a later stage was reached.

## Criteria per component

Scale for every criterion: PASS (executed, expected result), FAIL (executed,
wrong result), OPEN (a registered finding, with its QA id), NOT EXECUTED
(never counted as a pass).

### Declared scope of each component (from its own documentation)

| Component | Declared scope | Alpha relevance |
| --- | --- | --- |
| TermLib | TUI framework and widget set, pure Lua, POSIX/plain-text/headless backends, Lua 5.1-5.5 + LuaJIT | shipping core |
| LuaMake | `xmake.lua`-compatible build tool, package manager with lockfiles and SHA-256 integrity, native C/C++ builds | shipping core |
| TermLib Studio | demo IDE built on TermLib's public API and LuaMake | shipping demo |
| LuaNC | experimental native compiler; strict AOT contract and Native Dynamic; Linux x86-64 primary; documented gaps (`package.loadlib` L-007, searchers L-020, debug library) | experimental |
| Interop SDK | experimental C API compatibility layer; runtime extension guarded by `LNC_INTEROP`; LuaFileSystem, LPeg, LuaSocket | experimental |
| LOVE Native | experimental, opt-in; L1/L2 games through the authentic engine; thread APIs are L3/L4 work | experimental |

### TermLib conventional (the library and the six applications)

Scope that ships: `src/`, `apps/`, the TermLib suite and the applications on
PUC Lua 5.4.

- TermLib suite green on the pinned product tree.
- PTY audit of the six applications: start screen, keys after expired reads,
  resize, quit, exit code, termios, no surviving process.
- Studio end-to-end (real PTY, pinned lua-language-server).
- Real terminals (tmux, kitty, foot), bounded soaks.
- No NEW corpus finding on the product tree with the reference interpreter.

### LuaMake (conventional and native)

- The TermLib suite includes the LuaMake tests (resolver included).
- Four-modality contract against a native LuaMake: conventional, native,
  masked interpreters, package app/modules.
- Dependency resolution and lockfiles; incremental build; Xmake 3.1.3
  differential.
- Native distribution: install, upgrade with rollback, relocation, use with
  every interpreter masked, uninstall.

### LuaNC experimental (compiler and runtime)

- Official Lua 5.4.9 suite, adapted, per mode (strict AOT and Native Dynamic),
  with every file classified: complete pass, partial execution, known, new,
  justified exclusion, timeout, strict-AOT incompatible.
- Differential corpus at -O0/-O1/-O2 + GC stress: no NEW failure.
- The 27 registered findings re-executed; a finding is corrected only when its
  regression runs and shows the expected result.
- Native artifact audit (AOT vs Native Dynamic), security audit.
- No crash, sanitizer report or unexpected abort in any campaign.

### TermLib Native (the native distribution and the native applications)

- Native artifact is a toolchain: restore, relocate, use without an
  interpreter, uninstall.
- Six applications compiled by LuaNC pass their PTY scenarios.
- Studio native and Studio E2E.

### Interop SDK

- SDK suite: LuaFileSystem (own suite), LPeg (own suite, up to its documented
  register limit), LuaSocket, declarative bindings, C++ module, host embedding
  with two independent states, native package format with corruption
  detection.
- Artifact audit: no Lua interpreter, no PUC/LuaJIT VM symbols, no bytecode,
  AOT functions are machine code.
- No regression in the compiler suite.

### LOVE Native (experimental, opt-in)

- Authentic LÖVE 11.5 engine built against the SDK from a pinned source.
- L1: window, rendering, input, update, clean exit; L2: images, quads, fonts,
  canvas, shader, camera, audio, physics, mouse, resize, persistence, with
  conventional LÖVE as reference.
- Native audit, AOT manifest determinism, portable package runs from its own
  directory.
- Multithreading: only when available and documented.
- A limitation of this extension is classified as experimental, never as a
  TermLib/LuaMake blocker.

### Official-suite categories (Q3.3)

Each file is classified per mode from its own report (`run_official.lua`), and
the two modes are merged by `official_matrix.lua`:

- **complete pass**: `PASS` in the mode.
- **partial execution**: the program ran and stopped at a failing line
  (recorded with its line).
- **known failure**: `KNOWN` with an unchanged cause signature (`fail:pm:193`,
  `module:bit32`, `timeout`, ...).
- **new failure**: `NEW` - unlisted or a changed signature.
- **justified exclusion**: `EXCLUDED` (`heavy`, resource-limit file, run on
  demand) or `SKIP` (the oracle itself cannot run the file on this host -
  environment, never a LuaNC result).
- **timeout**: `TIMEOUT`.
- **strict-AOT incompatible**: strict mode fails at the dynamic-loading
  contract boundary (category `aot-contract`), or strict fails while dynamic
  passes. Not a pass in either case.

## Known limitations that are not automatic blockers

Documented by the component itself; they are classified as *documented
limitation* or *experimental incompatibility*, not as alpha-blocking defects of
the shipping product. They still appear in the component's own verdict.

- **LuaNC**: `package.loadlib` needs the Interop SDK (L-007/L-020);
  `package.searchers` is not customizable (L-020); the debug library is
  `getinfo`/`traceback` only (L-011); strict AOT refuses run-time chunks by
  contract; dynamic C loading is Linux-only.
- **Interop / LOVE Native**: `love.thread` APIs are L3/L4 work (thread states
  can run compiled code, the thread APIs are not implemented);
  continuations run to completion without resumption; run-time compilation is
  rejected in strict mode.
- **TermLib**: none declared. Any failure here is a blocker candidate.

## Impact classes

- **alpha-blocking**: breaks the declared core scope of a shipping component.
- **new regression**: a corrected or passing case fails again at a pinned
  candidate.
- **documented limitation**: recorded by the product (L-xxx or a limitation
  entry) and not a silent gap.
- **experimental incompatibility**: only reachable through an opt-in
  experimental extension.
- **infrastructure**: the failure is in the CI environment or job wiring, not
  in the product; proved by a passing independent execution of the same check.

## Results

Filled by the Q3 campaigns: `quality-standard-*`, `quality-all-4`,
`quality-g11-4`, `quality-interop-2` (run ids in the evidence table below).

### Q3.1 revalidation plan of the 27 findings

| Finding | Severity | Revalidation channel | Owner |
| --- | --- | --- | --- |
| QA-001..017, QA-022, QA-024 | mixed | `repro-standard.json` (19 minimal cases, every level) + differential corpus | LuaNC agent |
| QA-003 | high | `repro-qa003.json` (50 runs per level; flake rate, never averaged) | LuaNC agent |
| QA-018 | critical | every campaign compiles the runtime |
| QA-019 | high | TermLib suite on the g11 product tree | TermLib/LuaMake agent |
| QA-020 | high | `g11-native-contract` (four modalities, masked interpreters) | TermLib/LuaMake agent |
| QA-021 | medium | `g11-studio-e2e` (real PTY, lua-language-server 3.19.4) | TermLib/Studio agent |
| QA-023 | high | official `closure.lua` in `official-standard`/`official-all-*` | LuaNC agent |
| QA-025 | high | `corpus-dynamic.json` (Native Dynamic corpus) | LuaNC agent |
| QA-026 | medium | `luanc-pty-studio` (deep PTY suite) | LuaNC agent |
| QA-027 | medium | corpus `04_meta` (`le.fallback`) | LuaNC agent |

A finding is CORRECTED only when its regression executes and shows the
expected result; an absent case or an unexecuted campaign is never a fix.

### Revalidation result at the pinned candidate

LuaNC `b712999`, product `f2c28b7` (standard run 50938705768 and deep run
50945051368):

- **Corrected with an executed regression**: QA-004, QA-007, QA-022, QA-027
  (repro or corpus, every level) and QA-019 (TermLib suite at `f2c28b7`).
  They are now mandatory: a failure is NEW again.
- **Intermittent, still open**: QA-003. 150/150 runs passed in the deep
  campaign, yet the same revision failed at -O1/-O2/GC-stress in another
  campaign: the rate is not zero and one green run is not a fix.
- **Still open at `b712999`**: QA-023 (`closure.lua` exceeds 120 s in both
  modes), QA-025 (`dyn_06_references`), QA-026 (native Studio PTY),
  **QA-028** (`ipairs` ignores `__index`) and **QA-029** (official
  `utf8.lua` aborts with a stack smash).
- **Product**: QA-020 re-confirmed, **QA-030** registered (relocated native
  distribution), QA-021 partial (`completion dialog` only; diagnostics and
  the rest pass with `.git`+`clangd`; the product's 10x job is green).

## Evidence (every run pins its commits in its provenance)

| Campaign | Run | Lab | TermLib | LuaNC | Interop | Outcome |
| --- | --- | --- | --- | --- | --- | --- |
| standard | 50938705768 | `208f6f5` | `f2c28b7` | `b712999` | `83f0636` | gate rejects: 2 NEW official (`strings` boundary, `utf8` crash) |
| g11 | 50938239609 | `18b1655` | `f2c28b7` | `b712999` | `83f0636` | gate rejects: QA-020, QA-030, QA-021 |
| all (strict + dynamic) | 50938238679 | `18b1655` | `f2c28b7` | `b712999` | `83f0636` | gate rejects: official NEW (strict 2, dynamic 4), QA-026 |
| interop | 50941138125 | `b3367c9` | `f2c28b7` | `b712999` | `83f0636` | Interop SDK green; LOVE job failed |
| standard | 50941121718 | `b3367c9` | `f2c28b7` | `b712999` | `83f0636` | gate rejects: QA-028 NEW, QA-003 flake, 2 official |
| standard | 50943459889 | `7e9d70c` | `f2c28b7` | `b712999` | `83f0636` | gate rejects: 2 NEW official only |
| interop | 50943470766 | `017155c` | `f2c28b7` | `b712999` | `83f0636` | Interop SDK green; LOVE L1 failed |
| g11 | 50945128586 | `017155c` | `f2c28b7` | `b712999` | `83f0636` | gate rejects: QA-020, QA-030, QA-021, QA-029 |
| all (strict + dynamic) | 50945051368 | `017155c` | `f2c28b7` | `b712999` | `83f0636` | gate rejects: QA-029 (strict), dynamic NEWs triaged, QA-026 |
| interop | quality-interop-5 | `017155c` | `f2c28b7` | `b712999` | `83f0636` | LOVE Native repeat: same L1 window failure |

Every gate rejection above is a product or suite result; the audits (native,
security, LuaMake), PTY audit, fuzz (200 valid + 50 invalid, 0 failed),
benchmarks and LuaNC PTY suite (five of six applications) are green in the
deep run 50938238679 / 50945051368, and the TermLib suite is 723/723.

### Official Lua 5.4.9 matrix (Q3.3)

Full matrix generated by `official_matrix.lua` and committed as
`reports/OFFICIAL_MATRIX.md` (run 50945051368; strict and dynamic of the same
pin; `LUANC_BIN` pinned so dynamic mode really compiles its chunks):

| Mode | Files | Complete pass | SKIP (environment) | Excluded | Known | NEW |
| --- | --- | --- | --- | --- | --- | --- |
| strict AOT | 32 | 6 | 5 | 1 (`heavy`) | 19 | 1 (`utf8`, QA-029) |
| Native Dynamic | 32 | 7 | 5 | 1 (`heavy`) | 9 | 10 (triaged in `baseline-dynamic.txt`) |

- **Strict AOT**: 3 files stop at the contract boundary (`constructs`,
  `math`, `verybig`), 1 timeout (`closure`, QA-023), 18 run and fail at a
  line, 6 complete, 5 skipped by the oracle itself, `heavy` excluded on
  purpose (it exhausted a runner: exit 143).
- **Native Dynamic**: `bitwise` passes fully (strict-AOT incompatible), and
  it has its own failures: `math` and `strings` fail *earlier* than in strict
  mode, `constructs` and `gc` hit the 120 s timeout (possibly the per-chunk
  compiler cost, still a failing class), `verybig` hits the register limit.
  The two-mode comparison is the honest measure: dynamic is not "strict plus
  more passes".
- `utf8.lua` crashes in both modes: QA-029.

### Component verdicts (Q3.6/Q3.7)

| Component | Verdict | Reason |
| --- | --- | --- |
| TermLib conventional (library, six apps, Studio) | **APROBAR CON CONDICIONES** | suite 723/723, PTY 12/12, real terminals, soaks; condition: QA-021's completion-dialog check is INCIERTO (lab fails it once, the product's 10x job is green) |
| LuaMake conventional | **APROBAR** | resolver and package tests in the TermLib suite, Xmake 3.1.3 differential green |
| LuaMake native contract | **RECHAZAR** | QA-020: the masked-interpreter modality cannot find `luanc_rt.h` and the launcher probe exits 127 - "no interpreter after bootstrap" is not proven |
| TermLib Native distribution | **RECHAZAR** | QA-030: a relocated prefix refuses its own modules |
| LuaNC experimental | **RECHAZAR** | QA-029 (critical crash), QA-028, QA-025, QA-026, QA-023, QA-003; official suite far from complete (6-7 of 32 files fully pass) |
| Interop SDK experimental | **APROBAR** (its own declared scope) | SDK suite 19/19, artifact audit, compiler suite 94/94; LÖVE Native is judged separately |
| LOVE Native experimental | **RECHAZAR como experimental** (lab could not execute it; the owner's CI is green) | two independent runs (`quality-interop-4`, `quality-interop-5`) built the authentic engine and opened its window, but the game never reached `love.load` (title never set; empty game output), so L1/L2 were never executed here. The SDK compiling is not a LÖVE validation; the owner's own CI is the only green record. Multithreading is documented as L3/L4 work and is not claimed. |

**Overall for the first alpha (TermLib + LuaMake + Studio, conventional
runtime): APROBAR CON CONDICIONES.** The conditions are QA-021's remaining
check and keeping the experimental native extensions (LuaNC, native
distribution, Interop, LOVE Native) out of the alpha claim until their own
verdicts change.
