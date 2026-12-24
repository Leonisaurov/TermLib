# Integration ledger (G14)

This ledger records integration provenance and acceptance status. The
current integration round is recorded immediately below; the G14 sections
after it are historical and preserved (including Q9/Q11/Q12 evidence and
pins). Nothing in this ledger is a release authorization or an independent
acceptance created by the integration owner.

## Current integration state — Product Engineering integration (2026-12-24 UTC)

### Integration events and exact identities

| Event | Exact commit | Notes |
| --- | --- | --- |
| Integration base | `79b4cc0f843703625baf041d4576785b3799e7db` | previous `integration/g10-luanc`, Q11-integrated product code `eb797c0` + docs |
| Validated Product Engineering candidate | `2c3eefa715ea3c94a8b4783632272d23ca75d9d3` on `feat/product-engineering` | code `7a86ef07dce29c1b3d2cb1b6d3a92059273292b4`; docs/request/provenance head; own CI green at `2c3eefa` |
| Product integration merge | `0653e0166f60a2e0653483137c042b5bd3c8baeb` | `--no-ff` merge of `2c3eefa` onto `integration/g10-luanc`; tree identical to `2c3eefa` |
| Integration-only packaging fix | `3e18505f14dca1268539ac8b974103df0bfa9984` | excludes generated `compile_commands.json` from source archives; adds clean-tree regression probe and CI archive-stability assertion |
| Compiler subtree | `9ba5959a62c1c0b3293f244d28008e6186cfe3f1` merged as `21b013fd99fa631762dff60d140588584e2e3d3a`, plus Interop integration in `eb797c0` | unchanged by the Product Engineering merge (compiler diff vs `79b4cc0` empty); **DYNABI 6** (`luanc-dynamic-6`), runtime signature `e15efcb726b4e995`, header `ce4f032c1d64eb6c` |

Product branch CI evidence at exact `2c3eefa`:
- `matrix` push run `51666706397` — **success** (10/10: Lua 5.1–5.5,
  LuaJIT, Studio E2E, real terminals, ARM64 glibc, ARM64 Bionic/Termux).
- `G10 integration` workflow_dispatch run `51666712992` — **success** (4/4:
  native contract, distribution incl. `dist_product.py`,
  `reference_apps.py`, `native_install_check.py`, 45 budgets, Studio repeat,
  native distribution incl. reference via `luanc-run`).

### Component acceptance matrix (current)

| Component | Exact identity | ABI / runtime | CI evidence | Security finding | Acceptance verdict | Remaining blocker / readiness |
| --- | --- | --- | --- | --- | --- | --- |
| **TermLib conventional** | integrated tree at merge `0653e01` + fix `3e18505` (Product Engineering `7a86ef0`/`2c3eefa`, base `79b4cc0`) | conventional pure Lua, Lua 5.1–5.5/LuaJIT; integrated compiler subtree unchanged **DYNABI 6** (`luanc-dynamic-6`, runtime `e15efcb726b4e995`, header `ce4f032c1d64eb6c`) | product branch `2c3eefa`: matrix `51666706397` + G10 `51666712992` success; integrated head runs recorded in `PRODUCT_PROVENANCE.md` | no new conventional finding; Q13 product trust-boundary review pending; SEC-005 partial (action SHA pinning / compiler workflows) remains owner item | Q9 historical **APROBAR** at `2c4f2f8`; Q11 focused at `eb797c0`; Q13 requested, **no verdict yet** | Q13 independent validation on integrated tree; green integrated CI; owner release authorization |
| **LuaMake conventional** | same integrated tree (`7a86ef0`/`2c3eefa` + `0653e01`/`3e18505`); `luamake/`, `bin/luamake`, `shared/process.lua` | pure Lua + host C compiler/shell; integrated compiler subtree unchanged DYNABI 6 | same product CI; no-op/incremental/lock/env invalidation tests and 45 budgets in G10 distribution job; local product evidence in `docs/HANDOFF_PRODUCT_ENGINEERING.md` | Q13 review scope: process temp/cancel, toolchain PATH scan/probe cache, package/cache; no new finding yet | Q9 historical **APROBAR** at `2c4f2f8`; Q11 focused at `eb797c0`; Q13 pending | Q13 independent validation; POSIX shell/GNU tar portability limitation; Windows unsupported |
| **Studio conventional** | same integrated tree; `studio/` + `src/termlib` | conventional pure Lua; integrated compiler subtree unchanged DYNABI 6 | product branch CI (matrix Studio E2E / G10 Studio repeat, `tests/studio_process_e2e.py`, `studio_love_e2e.py`); local 19/19 + process 7/7 evidence in handoff | OSC 52 clipboard deny-by-default/opt-in; process termination teardown under Q13 review; no new finding | Q9 **APROBAR CON CONDICIONES** (QA-021) historical; Q11 re-executed QA-021 PASS 3/3, 19/19; Q13 pending | Q13 pending; no integrated PTY terminal (documented); OSC 52 copy opt-in only, no clipboard read |
| **Reference applications** | `examples/reference/greeter`, `examples/reference/tasks` on integrated tree | conventional Lua + optional experimental LuaNC backend via `--lua-backend=luanc` | `tests/reference_apps.py` 13 checks in G10 distribution job at `2c3eefa` run `51666712992`; optional `luanc-run` path in G10 native-distribution job | no new finding; optional LuaNC backend remains experimental/out of conventional trust scope | not independently accepted separately; Q13 scope item 6 pending | Q13 independent validation |
| **Transactional installers & reproducible distribution** | `tools/dist.lua`, `tools/dist_install.lua`, `tools/native_install.c`, `tools/dist_native_check.sh`; integration fix `3e18505` | POSIX Lua/native C; archives include docs (hashes per tree) | `dist_product.py` (49 checks), `native_install_check.py` (24 checks), archive stability CI assertion, native distribution job at `2c3eefa` run `51666712992`; local `dist_product.py` pass after fix `3e18505` | Q13 review requested: manifest confinement, symlink/journal/tamper, lock stale-reclaim, unmanaged-file restore; no independent security verdict yet | Q4/Q7/Q9 historical distribution **APROBAR** at `2c4f2f8`; product stabilization not yet independently accepted | Q13 independent validation; exact clean-tree archive hashes in `PRODUCT_PROVENANCE.md`; Windows unsupported/POSIX tar assumptions |
| **Performance budgets** | `docs/PRODUCT_BUDGETS.md`, `tools/check_product_budgets.py`, `benchmarks/product_bench.py`, `benchmarks/app_workloads.lua` | conventional; no ABI change | 45 budgets executed in G10 distribution job at `2c3eefa` run `51666712992`; local `45 passed, 0 failed` recorded in handoff | n/a (regression guard, not certification) | not an acceptance; Q13 scope item 7 pending | keep as regression guard; Q13 re-run; shared-host timing caveat documented |
| **Quality Lab / Q13** | `feat/quality-lab` origin `a1a8bbbfc11e8e7e99d8beec89424dd44a978af5`; local Q13 follow-ups observed in the lab worktree are not pinned here; Q9 `2b18ee9`, Q11 `36bd7b5`, Q12 `f5c2402` | n/a | Q12 final run `51653597309`; Q13 origin `a1a8bbb` matrix runs `51668179852`/`51668185803` success; Q13 workflows `51668195848` failure (security audit/sanitizers) and `51668196140` cancelled/failed jobs at observation; Q13 fixes ongoing | **Q12/Security Lab at `007d5f4`: SEC-007 (High) and SEC-008 (Medium) CONFIRMED open**; SEC-001–003/006 residual/hardening; Q13 evaluating `b9ef892` not yet verdict | Q9 closed historical; Q11 focused pass; Q12 focused pass with open findings; **Q13 not accepted** | Q13 pins `q13.pin`/`q13-security.pin` currently name `PRODUCT_REF=133a110` (predates stabilization) and `LUANC_REF=b9ef892`; repin product to integrated candidate, complete Q13, preserve historical pins/reports |
| **LuaNC compiler (experimental)** | integrated baseline `9ba5959` merged `21b013f` + Interop hooks in `eb797c0`; candidate branch `feat/lua-native-compiler` tip `c50acb9ce3436203d6782bf537e7a4e7337db41b` (implementation `b9ef8926becccf5e8e9d69d3ce7264ff8eb2c55a`, CI fix `f75dd7a`; Q12 pin `007d5f4`) — **not integrated** | standalone candidate runtime `e6489cbde9343099`, header `14a3c3488b6d6ac6`, DYNABI 6 (`luanc-dynamic-6`), LNCJIT1 v3; integrated baseline runtime `e15efcb726b4e995`, header `ce4f032c1d64eb6c` | candidate `f75dd7a`: luanc `51665295924` + matrix `51665295841` success (15/15 jobs incl. macOS clang); `c50acb9` runs `51671051755`/`51671051895` queued/in progress at observation; Q12 owner CI at `007d5f4` red | **SEC-007 (High)** direct-JIT sanitizer SEGV `lnc_call:1499`, **SEC-008 (Medium)** close-path UAF `lnc_jit_closestate:3738` CONFIRMED at `007d5f4`; Q13 security pin evaluates `b9ef892` (no verdict yet); SEC-001–003/006 open/documented | Q9 **RECHAZAR** Strict AOT/Native Dynamic (DYNABI 4); Q11 focused pass not acceptance; Q12 core focused pass with open findings; **Strict AOT and Native Dynamic remain REJECTED**; Q13 pending | owner must publish clean green checkpoint and independent Q13/security verdict closing SEC-007/008 + QA-003/035/036 + `errors:46`/`gc:122`; do not integrate until gates met; `c50acb9` not the Q13 pin |
| **Interop SDK / LÖVE Native (experimental, integrated)** | I5 `9c682b9`/docs `aa0bc24` integrated on DYNABI 6 at `eb797c0`; unchanged here | integrated runtime `e15efcb726b4e995`, header `ce4f032c1d64eb6c`; DYNABI 6; SDK ABI 1 | owner CI at `ad5f204` luanc-interop `51597178329` success 12/12; Q11 focused independent validation at `eb797c0` (runs `51597901696`/`51597911609`) Linux x86-64 + LÖVE job pass | no new finding; Q11 QA-033/034 corrected with executed evidence; cross-platform/security review remains scoped | Q4/Q6 own scope APROBAR at `9e300d8`; Q9 NO VERIFICADO; Q11 focused pass (Linux x86-64), not full acceptance; remains experimental/opt-in | no promotion without new independent full-scope acceptance; Android separate candidate |
| **LÖVE Android (experimental, unintegrated)** | branch `feat/love-android-native` docs head `210703518415f695fb34d6ece013e096b2d868f8`, code `aa51255c281a43f0c3ab46474314f6bc22645aac` — **not in integration tree** | DYNABI 6 (`luanc-dynamic-6`), runtime `e15efcb726b4e995`, SDK ABI 1; authentic LÖVE 11.5 + upstream love-android | owner `love-android` run `51664101263` success at `aa51255` (LUAMake contract, native APK x86_64+arm64 audits, conventional reference APK, x86_64 emulator native+conventional, metrics compare); `matrix` run `51664101285` success; docs-only `2107035` matrix run `51666512421` cancelled by concurrency | native audit verifies APK/no interpreter/no source/no bytecode; **no independent Quality Lab/security validation**; debug signing | **no acceptance verdict**; owner handoff completed in `docs/ANDROID_NATIVE.md` on its branch; experimental/opt-in only | physical ARM64 device not executed; ARM64 emulator not claimed; coroutine+JNI probe missing; controlled release keystore absent; independent Quality Lab validation and integration owner decision required |
| **Android NativeActivity AOT prototype** | `d5debb0` historical `docs/ANDROID_PROTOTYPE.md` on integration tree | DYNABI 6; local Android 14 x86_64 emulator | local emulator execution recorded, no independent validation | n/a | historical experimental prototype only | superseded by LÖVE Android candidate handoff; not release scope |

### Distribution provenance correction

The Product Engineering `PRODUCT_PROVENANCE.md` recorded
`termlib-0.5.0-dev.tar.gz` `394355f6...` with 420 files for `2c3eefa`.
That hash was produced with two ignored generated
`examples/reference/{greeter,tasks}/compile_commands.json` files present in
the working tree; a clean checkout packages 418 files and a different hash.
Integration fix `3e18505` excludes generated `compile_commands.json` from
source archives and adds a regression probe plus the CI archive-stability
assertion; the corrected clean-tree hashes, sizes and counts are recorded in
`PRODUCT_PROVENANCE.md`.

### Q13 coordination handoff

Documented request updated in
[Q13_PRODUCT_VALIDATION_REQUEST.md](Q13_PRODUCT_VALIDATION_REQUEST.md):
Quality Lab must repin the product revision to the integrated tree containing
merge `0653e01` and fix `3e18505` (the lab's existing `q13.pin` names
`133a110`, which predates the transactional installers and archive fix).
The Q13 security pin remains on LuaNC `b9ef892` separately; `c50acb9` is not
implicitly covered. Q9 historical (`2c4f2f8`, DYNABI 4), Q11 focused
(`eb797c0`) and Q12/Security Lab (`007d5f4`) verdicts/pins/evidence are
preserved unchanged. Strict AOT and Native Dynamic are rejected until the
relevant independent acceptance gates approve them.

## Q9 authoritative checkpoint (Quality Lab `2b18ee9`)

Q9 is closed. The independently tested product was `2c4f2f8` (G14) on
`integration/g10-luanc`; its integrated compiler subtree is the merge
`d560842` = LuaNC `ab920b2` + the 3 integration patches, not a byte copy.
That product and subtree are **DYNABI 4** (`emit.lua:14`,
`luanc_rt.c:2549`). The independent LuaNC revisions `b29a86f` and `8c9ed1e`
are **DYNABI 5**; they are separate from the Q9-tested product. Later
integration checkpoints (`978df44`, DYNABI 5, merged as `4805c45`; and the
G12.6 checkpoint `9ba5959`, DYNABI 6, merged as `21b013f` at product
`5dfe2e7`) are distinct historical states and are **never retroactively
attributed to Q9**. No independent Quality Lab verdict exists for the
DYNABI 6 product `5dfe2e7`; its verdict is pending/unavailable. Q11 was a
separate focused validation at `eb797c0` (not `5dfe2e7`, not a Q9 rewrite):
runs `51597901696`/`51597911609`, report
`../TermLib-quality/quality/reports/Q11_FOCUSED_VALIDATION.md`.

Official Q9 verdicts at product `2c4f2f8` are preserved unchanged:

| Component | Q9 verdict |
| --- | --- |
| TermLib conventional | **APROBAR** |
| LuaMake conventional | **APROBAR** |
| Studio | **APROBAR CON CONDICIONES** — QA-021 |
| Conventional G14 product | **ACCEPT / APROBAR** (TermLib APROBAR; LuaMake APROBAR; TermLib Native APROBAR; Studio APROBAR CON CONDICIONES — QA-021; conventional alpha APROBAR CON CONDICIONES; integrated ecosystem RECHAZAR) |
| Native launcher | **RECHAZAR** — QA-020 |
| TermLib Native distribution | **APROBAR** |
| Strict LuaNC AOT | **RECHAZAR** (9/32 PASS) |
| Native Dynamic | **RECHAZAR** (15/32 PASS) |
| Interop SDK | **NO VERIFICADO** |
| LÖVE Native | **RECHAZAR como experimental** |

Quality Lab critical reviewer, mode B, round 4: **APPROVE**. CI success
(including the integration CI's `Quality lab` workflow run) is a candidate
signal, never independent Quality Lab acceptance.

## Quality Lab campaign policy

There is **no active Q10 campaign**. No repetitive validation campaigns or
waiting processes are launched. A new round is requested only when a
concrete trigger occurs:

1. LuaNC G12 reaches a consolidated checkpoint with mandatory CI green.
2. Interop reaches a consolidated checkpoint with functional tests green.
3. A new integrated candidate fixes QA-020 or QA-021.
4. A new integrated candidate incorporates a validated compiler checkpoint.

A request names the exact candidate commit, states the precise changes and
reproduction evidence, asks for focused independent validation, preserves
existing pins and verdicts, and records any new campaign as a separate
historical evaluation. The focused Q11 request
(`docs/Q11_INTEROP_REQUEST.md`) covered the integrated DYNABI 6 + Interop
candidate at `eb797c0` (triggers 2, 3 and 4) and was executed by the Quality
Lab (`feat/quality-lab` `36bd7b5`, pin/workflow `ebbf958`): runs
`51597901696` (core, sanitizers, Studio QA-021, distribution all success)
and `51597911609` (independent LÖVE Linux x86-64 job success) **passed the
Q11 scripted gates and independent LÖVE job**. QA-020, QA-021, QA-033 and
QA-034 were corrected with executed evidence; QA-003, QA-035 and QA-036
remain open; Strict LuaNC AOT/Native Dynamic remain RECHAZAR (`errors:46`,
`gc:122`). Q9 remains closed and unchanged; Q11 is focused Linux x86-64
evidence, not a full ecosystem acceptance, and passing CI is never
acceptance. No Q10 is active.

One row per front. "Verified checkpoint" means its own CI is green at that
exact commit and, for the integrated tree, the four contract modalities and
the native distribution also passed there. A branch tip whose CI is red is a
candidate, never a checkpoint.

| Front | Agent responsibility | Source branch | Exact source commit | Last fully green checkpoint / independent verdict | Runtime signature / ABI | Outstanding dependencies | Integration readiness | Known limitations |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| **TermLib / LuaMake / Studio (integration)** | product, LuaMake, Studio, distribution, integration contract | `integration/g10-luanc` (PR #1) | `eb797c0` (integrated DYNABI 6 + Interop I5 tree; docs head `ad5f204`) | **Last fully green own-CI checkpoint before Interop: `465793b`** (G10 51502163337, matrix 51502163309 + 51502169327, Quality lab 51502169272, luanc 51502169276). **Q9 independently evaluated product `2c4f2f8`** (compiler subtree `d560842` based on `ab920b2`, DYNABI 4), not a DYNABI 6 product. **Q11 focused validation passed at `eb797c0`** (runs `51597901696`/`51597911609`, report on lab `36bd7b5`); Q9 verdicts unchanged; focused Linux x86-64 scope, not full ecosystem acceptance | integrated compiler subtree = LuaNC **`9ba5959`** (merged as `21b013f`) + the 3 integration patches + Interop runtime/SDK hooks and per-state AOT pools (D-017); **DYNABI 6** (`luanc-dynamic-6`); integrated runtime signature **`e15efcb726b4e995`**, header **`ce4f032c1d64eb6c`** (standalone `9ba5959`: runtime `f68ff7301de03aae`, header `b9d2b8cb53836bab`). Q9 product `2c4f2f8` was **DYNABI 4** | Integration CI at docs head `ad5f204` green for G10/matrix/luanc-interop/Quality lab; luanc PR `51597186915` **success** (all 14 executed jobs incl. macOS; benchmarks/diagnostics skipped by design); Android application prototype (separate front) | **validated base `465793b`; DYNABI 6 + Interop integrated in `eb797c0`; Q11 focused validation passed (scripted gates + independent LÖVE Linux x86-64); no full ecosystem acceptance** | QA-020/021 corrected in lab by Q11; QA-003/035/036 open; LuaNC strict/native dynamic remain RECHAZAR (`errors:46`, `gc:122`); LÖVE Native experimental/opt-in; Android NativeActivity AOT prototype local x86_64 emulator only; physical Android and LÖVE Android not validated |
| **LuaNC compiler** | compiler, runtime, ABI, official suite | `feat/lua-native-compiler` (PR #3) | `9ba5959` (G12.6, `[probe] [bench] [long] [dynprofile]`; branch docs tip `0fec9bd`) | **`9ba5959` is a fully green checkpoint**: luanc 51501693144 + matrix 51501693145 success; merged as `21b013f`. Earlier: `978df44` (51424255080/51424255103, own CI green, **not independently evaluated**); `02223a0` failed 51476303995; `ccde4be` luanc cancelled. **Q9 independently evaluated product `2c4f2f8` / integrated LuaNC `ab920b2` (subtree `d560842`, DYNABI 4)**, not `978df44`. Q11 focused gates at `eb797c0` passed (ABI/differential/corpus/Interop); strict AOT and Native Dynamic remain **RECHAZAR** | **DYNABI 6** (D-016: `lnc_state`/`lnc_threadstate`/`lnc_frame`/`lnc_upval` layout, tag set, `LNC_TLIGHT`, `type_meta`; word-grouped runtime signature with an in-executable C helper); standalone runtime signature `f68ff7301de03aae`, header `b9d2b8cb53836bab`. Integrated with Interop hooks: `e15efcb726b4e995` / `ce4f032c1d64eb6c`. Intermediate `978df44` and independent `b29a86f`/`8c9ed1e` were **DYNABI 5**; Q9 integrated product `2c4f2f8` was **DYNABI 4** | none for the checkpoint; Q11 focused validation executed at `eb797c0` (not full compiler acceptance); future compiler work continues on its branch and needs a new trigger | **integrated** (`21b013f`; interop hooks in `eb797c0`); acceptance still belongs to Quality Lab and is not granted | Q9 at product `2c4f2f8` / `ab920b2` (DYNABI 4): AOT strict 9/32 and Native Dynamic 15/32, both **RECHAZAR**; QA-003/023/025/026/031/032/033/035/036. Q11 at `eb797c0`: focused official strict/dynamic 5 files each 3 pass (coroutine XPASS), 2 known (`errors:46`, `gc:122`), 0 NEW; QA-003/035/036 remain open |
| **Interop / LÖVE Native** | native SDK, authentic LÖVE engine, AOT registry, packaging | `feat/luanc-interop` (PR #4) | `9c682b9` (I5 checkpoint; docs tip `aa0bc24`); integrated into `integration/g10-luanc` by `fd437e8` (DYNABI 6 migration), path fix `066cb34`, completion `88741fa`, popen fallback `b5d763c`, Windows probes + Android prototype `d5debb0`, require-alias/platform fixes `78933ed`, CI fixes merged `82ce115`, stable window/macOS dylib fixes `6aac559`, Termux stub executable fixes `8cf8ae4`, `3a282ac`, `ba21510`, reproducible tar modes/cache exclusion `db1cecd`, macOS ad-hoc codesign + `.luamake` asset exclusion `fcd15c3`, macOS package diagnostics `4e1d129` / `804efa6`, sdl2-compat libSDL3 bundling `a55476f`, -O0 sanitizer CI build `eb797c0` | **I5 owner CI run 51515845512 on `aa0bc24` is green (11/11 jobs); `9c682b9` also green in 51511073378**. Last independent own-scope approval: `9e300d8` (Q4/Q6); **Q9 at `2c4f2f8`: NO VERIFICADO**. **Q11 focused validation at `eb797c0` passed on Linux x86-64**: Interop gcc/clang 25/25 each, ASan/UBSan 25/25 normal and with GC stress 50, install/relocate 8/8, artifact audit pass, SDK ABI 1; QA-033 corrected with executed evidence | migrated in one step onto **DYNABI 6** (`9ba5959` merged `21b013f`) and integrated (`eb797c0`); integrated runtime signature `e15efcb726b4e995`, header `ce4f032c1d64eb6c`; pinned ABI `luanc-dynamic-6`; SDK ABI 1 | Android application prototype/emulator (separate next front); physical gamepad hardware not present (virtual joystick test hook only); independent lab is Linux x86-64 (Windows/macOS/ARM64 owner CI at `ad5f204` green) | **integrated experimental/opt-in**; owner CI at `ad5f204` all 12 luanc-interop jobs success incl. Linux x86-64/ARM64, Windows, macOS authentic LÖVE/LuaMake lifecycle and ASan+GC stress; Q11 independent LÖVE Linux x86-64 L1/L2/L3/video/joystick/portable-package pass; QA-034 corrected; no full acceptance | LÖVE Native experimental; Q9 RECHAZAR como experimental at `2c4f2f8` preserved; Q11 Linux x86-64 single L3 (100-run L3 stress is owner CI, not lab); Android prototype local x86_64 emulator only, not physical devices or LÖVE Android |
| **Quality Lab** | independent conformance verdicts, gate, pins | `feat/quality-lab` (PR #2) | `36bd7b5` (Q11 report; pin/workflow `ebbf958`; Q9 `2b18ee9`) | Q9 report and verdicts consolidated at product `2c4f2f8` / compiler subtree `d560842` (`ab920b2` + 3 patches, DYNABI 4); independent LuaNC `b29a86f`/`8c9ed1e` DYNABI 5. **Q11 focused validation at `eb797c0` passed** scripted gates and independent LÖVE Linux x86-64 job (runs `51597901696`/`51597911609`; report `quality/reports/Q11_FOCUSED_VALIDATION.md`); Q9 verdicts/pins unchanged | n/a | **Q9 closed; Q11 complete; no active Q10 campaign.** New rounds only on a concrete trigger; platform CI evidence belongs to the integration front | independent gate available; Q9 historical + Q11 focused pass; integration pins/verdicts not modified by the integration front | Q9 historical verdicts unchanged; Q11 corrections in lab: QA-020, QA-021, QA-033, QA-034; open: QA-003/035/036; Strict LuaNC AOT/Native Dynamic RECHAZAR (`errors:46`/`gc:122`); LÖVE Native experimental/opt-in; Q11 scope Linux x86-64 |


## Integration requirements for a compiler checkpoint

A LuaNC checkpoint is migrated into this branch only when all of these hold:

1. Its own `luanc` and `matrix` workflows are fully green at that exact
   commit (a cancelled job is a superseded run only if a later run of the
   same head completed; otherwise it is re-run, not assumed).
2. Its ABI decision is explicit: `DYNABI` in `emit.lua` and `luanc_rt.c`
   agree, `docs/EXTENSIONS.md` states the change, and the dynamic
   cache/ABI test (`run_dynamic_cache_tests.lua`) passes.
3. The integration branch is rebuilt from the merged sources (never a mixed
   cache or an older module): four contract modalities 22/22, launcher probe
   with `LUA` unset and override, native distribution (install, upgrade,
   rollback, relocate, use masked, uninstall), six native apps in PTY and
   the Studio E2E.
4. Integration patches stay minimal: emit/runtime search next to the
   executable, sibling-compiler discovery, no runtime semantics overridden.
5. Quality Lab re-executes its official suite, repro cases and dynamic
   cache/ABI tests at the resulting product commit.

## ABI convergence strategy (G14 final gate)

- **Last independently evaluated baseline: DYNABI 4** — Quality Lab Q9 tested
  product `2c4f2f8` with compiler subtree `d560842` (`ab920b2` + 3 integration
  patches) and recorded **DYNABI 4** (`emit.lua:14`, `luanc_rt.c:2549`). The
  independent LuaNC branch (`b29a86f`, `8c9ed1e`) used **DYNABI 5** and was
  not Q9's integrated product.
- **Intermediate integration checkpoint: DYNABI 5** — `978df44` (own CI
  green: `luanc` 51424255080, `matrix` 51424255103) was merged as `4805c45`.
  It was **not** independently evaluated by Q9 or any later Quality Lab
  round; it is not the Q9-tested compiler baseline.
- **Candidate replacement: DYNABI 6** (standalone LuaNC G12.6, `9ba5959`,
  decision D-016). D-016 is coherent: G12.6 changes observable layout/tag
  state of the public header (`lnc_state` error-handler and tail-call state,
  GC step/closing flags; `lnc_threadstate`; `lnc_frame.istailcall`;
  `LNC_TLIGHT` tag; shorter `lnc_upval`) and also changes the runtime
  signature hash implementation, so keeping `luanc-dynamic-5` would conflate
  two incompatible layouts. Moving to `luanc-dynamic-6` is the right call.
- **Validated compiler checkpoint (CI green, not independently accepted)**:
  `9ba5959` completed both its `luanc` (51501693144) and its `matrix`
  (51501693145) green at that exact commit. G12.6 / DYNABI 6 is the
  validated compiler checkpoint and was merged into the integration branch
  as `21b013f` (conflict-free; integration patches preserved). Product
  `5dfe2e7` is the distinct DYNABI 6 integration checkpoint; its integration
  CI passed G10 integration 51510395940, matrix 51510400289 + 51510395853
  and Quality lab 51510400321, with `luanc` 51510400279 passing every job
  except a runner-cancelled macOS (re-run requested). These are CI results,
  not independent acceptance, and do not retroactively change Q9.
- **Single migration target**: DYNABI 6 is the target for **both** the
  integrated product and Interop. Interop rebases directly from its current
  ABI 4 onto the `9ba5959` runtime sources and rebuilds its modules; there
  is no intermediate ABI 4 -> 5 migration. The last Quality-Lab-tested
  compiler baseline remains **DYNABI 4** (`ab920b2`/`d560842` at product
  `2c4f2f8`). `978df44` / DYNABI 5 was an intermediate integration
  checkpoint, and product `5dfe2e7` / DYNABI 6 has independent verdict
  pending/unavailable; Q11 separately focused on `eb797c0` and passed its
  scripted gates/Linux x86-64 LÖVE job without changing LuaNC's rejected
  verdicts.
- **Signatures**: the integrated runtime signature after the Interop
  migration was recomputed from the merged sources:
  **`e15efcb726b4e995`**, header **`ce4f032c1d64eb6c`** (standalone `9ba5959`:
  runtime `f68ff7301de03aae`, header `b9d2b8cb53836bab`; the differences are
  the sibling-compiler integration patch in `luanc_rt.c` and the guarded
  Interop runtime hooks/per-state AOT pools). All DYNABI 5 caches and modules
  are invalidated by identity and never reused; the `abi=` string is part of
  every LÖVE AOT registry identity.
- **Validation after the merge**: four contract modalities, launcher probe
  with `LUA` unset and override, native distribution (install/upgrade/
  rollback/relocate/use masked/uninstall), six native apps in PTY, Studio
  E2E, the complete CI matrix, and focused independent Quality Lab
  validation on the exact product commit only when a concrete campaign
  trigger occurs (no active Q10 campaign).

## Integration requirements for Interop / LÖVE Native

A checkpoint of `feat/luanc-interop` is integrated only with:

1. **Compatible compiler baseline**: rebased onto a validated checkpoint of
   `feat/lua-native-compiler` (not a red tip; current validated checkpoint
   `9ba5959`, DYNABI 6), with one runtime tree.
2. **Matching dynamic ABI**: `lnc-dynabi` identical to the integrated
   compiler's `DYNABI` (**`luanc-dynamic-6`**, from `9ba5959` merged as
   `21b013f`; Q11 focused validation at `eb797c0` passed the scripted ABI/
   Interop/LÖVE gates but is not full compiler acceptance and is not
   inherited from Q9's DYNABI 4 product `2c4f2f8`).
3. **Compatible runtime signature**: its modules and SDK built from the same
   `luanc_rt.*`/`luanc_lib.*`/`luanc_co.*`/`luanc_pattern.*` sources; host
   and module signatures must match (`lnc_dynruntime`).
4. **Passing mandatory CI**: `luanc-interop` and `matrix` green at the exact
   commit (including Bionic), plus its own LOVE Windows/macOS/Linux jobs.
5. **Passing native compilation and sanitizer tests**: LuaNC native
   differential (gcc/clang), ASan+UBSan, the Interop SDK suite, the host
   embedding/multistate test.
6. **Reproducible LÖVE Native walkthrough**: `init` from the `love-native`
   template, `check`, `build` (AOT registry + authentic engine), `run` from
   its own distribution directory, asset archive and package; the packaged
   game runs without a Lua interpreter and no bytecode/source ships.
7. **Clear distribution guarantees**: which libraries are static (liblove,
   SDK), which stay dynamic (SDL2/OpenAL on Linux), the platform bundles
   (macOS frameworks, Windows DLLs), and the `LICENSES/` notices.

This branch does not rewrite the Interop runtime, SDK or LÖVE implementation;
it only orchestrates their published tools (`tools/love_aot.lua`,
`tools/love_native_cli.lua`, `tools/install_sdk.sh`,
`love/love_native_build.sh`, `love/package_love_native.sh`).

## Rules kept

- Only a consolidated, green checkpoint is merged; tips are not chased.
- Nothing from another front's worktree is touched; sources are read through
  `git show`/`git archive` of the remote branch.
- Independent verdicts and pins belong to Quality Lab and are not edited
  here; this ledger records them as observed.
- The integrated compiler is the merge of the checkpoint plus the minimal
  integration patches; it is never presented as byte-identical to upstream.
