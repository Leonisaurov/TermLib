# Release-readiness checklist (G14, historical)

> **Historical G14 checklist.** Current integrated-candidate criteria and
> status (Product Engineering integration on `integration/g10-luanc`) are in
> [RELEASE_READINESS.md](RELEASE_READINESS.md), with the component matrix in
> [INTEGRATION_LEDGER.md](INTEGRATION_LEDGER.md). This G14 evidence and its
> Q9/Q11 historical verdicts are preserved unchanged.

Candidate: `integration/g10-luanc`, code head `eb797c0` (integrated DYNABI 6
compiler `9ba5959` merged as `21b013f`, plus the Interop I5 tree migrated
onto DYNABI 6 in `fd437e8`/`066cb34`, completed in `88741fa`, io.popen
fallback `b5d763c`, and Windows probes + Android prototype `d5debb0`, require-alias/platform fixes `78933ed`, concurrent CI fixes `82ce115`, stable window/macOS dylib/toolchain fixes and G14 docs `6aac559`, Termux stub executable fixes `8cf8ae4`, `3a282ac`, `ba21510`, reproducible tar modes/cache exclusion `db1cecd`, macOS ad-hoc codesign + `.luamake` asset exclusion `fcd15c3`, macOS package diagnostics `4e1d129` / `804efa6`, sdl2-compat libSDL3 bundling `a55476f`, -O0 sanitizer CI build `eb797c0`)
followed by docs commits. The last fully green conventional checkpoint before the
Interop integration is `465793b`; the `eb797c0` CI runs are recorded in
`G14_STATE.md`. Nothing is merged into `main`; no release or publication has
been performed. Q9 is closed and its verdicts/pins are unchanged. The focused
Q11 validation at `eb797c0` was completed by the Quality Lab (`feat/quality-lab`
`36bd7b5`, pin/workflow `ebbf958`; runs `51597901696` and `51597911609`):
all four Q11 gates and the independent LÖVE Linux x86-64 job passed, QA-020,
QA-021, QA-033 and QA-034 were corrected with executed evidence, while QA-003,
QA-035 and QA-036 remain open. Q11 is focused Linux x86-64 evidence, not full
ecosystem acceptance; Strict LuaNC AOT and Native Dynamic remain REJECT and
LÖVE Native remains experimental/opt-in. Report:
`../TermLib-quality/quality/reports/Q11_FOCUSED_VALIDATION.md`.
The checklist is a gate, not a plan: an item is ticked only with evidence at
the named commit.

## 1. Completed and independently validated

| Item | Evidence |
| --- | --- |
| TermLib conventional (library, six applications) | Quality Lab Q5 APROBAR (`53d9671`), Q9 APROBAR (`2c4f2f8`); TermLib suite 752/752 at Q11 `eb797c0` (run `51597901696`); suite job green at `465793b` |
| LuaMake conventional (resolver, packages, lockfiles) | Q5 (`53d9671`) / Q9 (`2c4f2f8`) APROBAR; LuaMake audit green in Q9 at `2c4f2f8`; Q11 at `eb797c0` LuaMake contract tests 14/14 |
| Studio (conventional) | Q5 (`53d9671`) / Q9 (`2c4f2f8`) APROBAR CON CONDICIONES / CON UNA LIMITACIÓN DOCUMENTADA (QA-021, see limitations). Q11 at `eb797c0`: QA-021 re-executed PASS 3/3, 19/19 checks each with `lua-language-server 3.19.4` and `clangd` on PATH (run `51597901696`); Q9 verdict preserved historically |
| Native distribution: install, upgrade, rollback, relocate, use masked, uninstall | Q4/Q7/Q9 (`2c4f2f8`) APROBAR; G10 integration jobs at `d1a13e0` (51489335920) and `465793b` (51502163337) pass `tools/dist_native_check.sh`; Q11 at `eb797c0` passes it too (uninstall removed 52 files, `native distribution: ok`) including the launcher with `LUA` unset and explicit override |
| Four LuaMake contract modalities (conventional, native, native+LuaNC backend, masked interpreters) | G10 integration 51489335920: 22/22 each; Q11 at `eb797c0`: 22/22 each (run `51597901696`) |
| Interop SDK (its own declared scope) | Q4/Q6 APROBAR at `9e300d8`; Q9 **NO VERIFICADO** (Q9 candidate `610c40a` had red CI); Q11 focused at `eb797c0`: gcc/clang 25/25 each, ASan/UBSan 25/25 (also GC stress 50), install 8/8, audit pass, SDK ABI 1 on Linux x86-64; QA-033 corrected |
| Conventional distribution candidate build | `lua tools/dist.lua package` reproducible (two consecutive builds byte-identical); Q11 at `eb797c0` reproduced both hashes (TermLib 395 files `41fa3118...`, LuaMake 76 files `9c573300...`) |
| Q11 focused independent validation (product `eb797c0`) | Quality Lab `feat/quality-lab` `36bd7b5` (pin/workflow `ebbf958`), runs `51597901696` (core, sanitizers, Studio, distribution all success) and `51597911609` (LÖVE job success); ABI 9/9 (`luanc-dynamic-6`, runtime `e15efcb726b4e995`, header `ce4f032c1d64eb6c`), official focused strict/dynamic 3 pass + 2 known (`errors:46`, `gc:122`) + 0 NEW each, corpus strict 100 (92 ok, 0 new, 8 known, 4 fixed) and dynamic 8 (7 ok, 0 new, 1 known), repro 60 (57 pass, 3 XPASS QA-003, 0 new); QA-020/021/033/034 corrected; raw evidence `../TermLib-quality/quality/reports/q11-evidence/`. Scope: Linux x86-64; not full ecosystem acceptance |

Q9 independently evaluated product `2c4f2f8` with integrated compiler subtree
`d560842` (`ab920b2` + 3 integration patches), **DYNABI 4**. The later DYNABI
5 (`978df44` merged `4805c45`), DYNABI 6 (`9ba5959` merged `21b013f`, product
`5dfe2e7`) and the DYNABI 6 + Interop integrated candidate `eb797c0`
(runtime signature `e15efcb726b4e995`, header `ce4f032c1d64eb6c`) are
distinct and are **not** covered by Q9. Q11 focused validation at `eb797c0`
passed its executed Linux x86-64 scope and does not change Q9 verdicts or
declare full ecosystem acceptance; passing CI (including the integration CI's
Quality lab workflow run) is not independent acceptance.

## 2. Completed and focused-validated (Q11 executed; follow-ups remain)

| Item | What was verified locally / in the integration CI | Needed |
| --- | --- | --- |
| QA-020 probe fix (`env -u LUA` default, explicit override) | contract probe + override PASS in CI at `d1a13e0`, `465793b` and `5dfe2e7`; Q11 independent probe at `eb797c0` PASS (run `51597901696`) | **Done in Q11**: QA-020 corrected in lab; independent probe passes default with `env -u LUA`/masked interpreters and checks the `LUA=lua5.4` override separately (exit 99); Q9 historical verdict at `2c4f2f8` unchanged |
| QA-021 attribution and E2E precondition label | reproduction with the server hidden from PATH matches the g11 signature exactly; 19/19 with the server on PATH; Q11 at `eb797c0` luals 3.19.4 + clangd verified on PATH before E2E | **Done in Q11**: E2E 3/3, 19/19 checks each (run `51597901696`); QA-021 corrected in lab; Q9 historical verdict at `2c4f2f8` unchanged |
| Studio G14 round (`buildstate`, diagnostics navigation, search options, Alt-O outline in E2E, 5 s workspace persistence, full key list) plus LOVE create/configure/check/build/run/package actions and palette PTY E2E (`78933ed`/`eb797c0`) | `test_studio` and `test_love` green in suite 752/752; Studio E2E 19/19 at `465793b`; Q11 at `eb797c0` Studio E2E 3/3, 19/19 checks each; LOVE palette helpers unit-tested | **Done in Q11**: core/Studio gates passed; LÖVE Linux x86-64 independent job passed; Q9/Q11 evidence recorded |
| LOVE Native lifecycle through LuaMake (`eb797c0`) | `init --template love-native` → `love check` → `build` → `run` → `package` locally; suite 752/752, compiler 100/100, multistate 2/2, Interop 25/25; integration CI at docs head `ad5f204` luanc-interop `51597178329` **success 12/12** incl. Linux x86-64/ARM64, Windows, macOS, LÖVE jobs, ASan+GC stress, LuaMake lifecycle; Q11 independent LÖVE Linux x86-64 job `51597911609` **success** (L1/L2/L3/video/joystick/portable package) | **Q11 done** (Linux x86-64; QA-034 corrected); 100-run L3 GC-stress is owner CI not lab (`LOVE_NATIVE_STRESS=0` in lab profile); Android NativeActivity prototype local emulator only (`docs/ANDROID_PROTOTYPE.md`), physical devices not available |
| Integrated compiler: DYNABI 6 (`9ba5959` merged as `21b013f`; historical integration product `5dfe2e7`) | compiler checkpoint green: `luanc` 51501693144 + `matrix` 51501693145 at `9ba5959`; merged cleanly; historical `5dfe2e7` CI green except runner-cancelled macOS; Q11 at `eb797c0`: ABI 9/9, compiler tests 100/100, differential gcc/clang 40/40 each, dynamic 5/5, cache/ABI 17/17, sanitizers Interop 25/25 + GC stress 25/25, multistate 2/2, official focused strict/dynamic 3 pass + 2 known (`errors:46`, `gc:122`) + 0 NEW each, corpus 0 NEW; report `../TermLib-quality/quality/reports/Q11_FOCUSED_VALIDATION.md`. Q9 evaluated the earlier **DYNABI 4** product `2c4f2f8` (subtree `d560842` based on `ab920b2`), not `978df44`/DYNABI 5 or DYNABI 6 | **Q11 focused validation passed its scripted gates at `eb797c0`**; Strict LuaNC AOT and Native Dynamic remain **RECHAZAR** (`errors:46`, `gc:122` unresolved), QA-003/035/036 open; no full compiler acceptance; future rounds require a new trigger |
| Corpus union 25/30 (`raylib-xmake-starter` equivalent after the xcbgen image fix) | selective run 51473377279 at `397bd48` | next full campaign when convenient (not a release gate) |

## 3. Experimental (not approved; outside any alpha claim)

| Track | State |
| --- | --- |
| LuaNC compiler | Q9 at product `2c4f2f8` (compiler subtree `d560842` = `ab920b2` + 3 patches, **DYNABI 4**): AOT strict **RECHAZAR** (official suite 9/32 PASS, 5 NEW) and Native Dynamic **RECHAZAR** (15/32 PASS, 7 NEW); QA-003/023/025/026/031/032/033/035/036. Independent LuaNC `b29a86f`/`8c9ed1e` used **DYNABI 5** and was not accepted. G12 `978df44` (DYNABI 5, own CI green) and G12.6 `9ba5959` (DYNABI 6, own CI green) remain distinct not-accepted candidates; Q11 at `eb797c0` (DYNABI 6) passed focused ABI/compiler/corpus/Interop/sanitizer gates but focused official/lua suite has known `errors:46`/`gc:122` failures and 0 NEW, so strict AOT and Native Dynamic remain RECHAZAR; QA-003/035/036 open; no full acceptance. |
| Native launcher (`luamake`-generated target launcher) | QA-020 **RECHAZAR** at Q9 product `2c4f2f8` (historical, preserved); **Q11 at `eb797c0` re-executed the fixed independent probe as PASS** (default with `env -u LUA`/masked interpreters; explicit `LUA=lua5.4` override checked separately, exit 99) and four contract modalities 22/22; QA-020 corrected in the lab; `$LUA` precedence documented |
| LÖVE Native | experimental and opt-in; Q9 **RECHAZAR como experimental** at `2c4f2f8` (historical, preserved). I5 `9c682b9`/`aa0bc24` integrated onto DYNABI 6 at `eb797c0` with LuaMake lifecycle, platform packages, Studio actions and `love-native.json`; integration CI at docs head `ad5f204` luanc-interop `51597178329` **success 12/12** incl. Linux x86-64/ARM64, Windows, macOS, LÖVE jobs, ASan+UBSan+GC stress, LuaMake lifecycle. **Q11 independent Linux x86-64 job `51597911609` success**: authentic engine, L1/L2/L3/video/joystick/portable-package pass (QA-034 corrected); `LOVE_NATIVE_STRESS=0` (100-run L3 stress is owner CI). Remains experimental/opt-in; cross-platform evidence is owner CI, not independent; Android NativeActivity prototype local emulator only, not physical devices or LÖVE Android |
| Interop SDK | approved only in its own scope at `9e300d8` (Q4/Q6); Q9 at `2c4f2f8` **NO VERIFICADO** (historical, preserved). I5 `9c682b9` integrated onto DYNABI 6 at `eb797c0` (runtime `e15efcb726b4e995`, header `ce4f032c1d64eb6c`); **Q11 focused at `eb797c0` verified Linux x86-64 scope**: gcc/clang Interop 25/25 each, ASan/UBSan 25/25 normal and with GC stress 50 (lume suite included; QA-033 corrected), install/relocate 8/8, artifact audit pass, SDK ABI 1; owner CI at `ad5f204` luanc-interop 12/12 incl. macOS/Windows/Linux ARM64; Q9 verdict unchanged; no full cross-platform lab acceptance |

## 4. Blocked component integrations

| Component | Blocked on |
| --- | --- |
| LuaNC G12.6 / DYNABI 6 (`9ba5959`, integrated `eb797c0`) | merged as `21b013f`, interop hooks integrated in `eb797c0`; Q11 focused validation passed scripted gates at `eb797c0` (Linux x86-64) but Strict LuaNC AOT and Native Dynamic remain **RECHAZAR** (`errors:46`, `gc:122` unresolved) and QA-003/035/036 remain open; full compiler acceptance not granted; CI at docs head `ad5f204` recorded in `G14_STATE.md` |
| Interop / LÖVE Native (`9c682b9`, integrated `eb797c0`) | integrated onto DYNABI 6; Q11 focused validation passed (Interop gcc/clang 25/25, ASan/UBSan incl GC stress 50, install/audit, LÖVE Linux x86-64 L1-L3/video/joystick/package; QA-033/034 corrected); owner CI at `ad5f204` luanc-interop `51597178329` success 12/12 incl. macOS/Windows/ARM64; LÖVE stays experimental/opt-in; Android prototype local emulator only, LÖVE Android/physical devices remain next portability front |

## 5. Known limitations

- **QA-021**: documented limitation of the alpha; context-dependent lab
  assertion caused by `lua-language-server` missing from PATH in the lab's
  g11 step (`GITHUB_PATH` is not applied inside the running step). **Q11 at
  `eb797c0` re-executed QA-021 as PASS 3/3, 19/19 checks each with luals
  3.19.4 and clangd verified on PATH**; corrected in the lab; Q9 historical
  verdict at `2c4f2f8` is unchanged and the regression test stays.
- **Native launcher / LuaNC / LÖVE Native**: see experimental table. QA-020
  corrected in the lab by Q11 at `eb797c0`; LuaNC strict/native dynamic remain
  RECHAZAR; LÖVE Native remains experimental/opt-in.
- **LuaNC documented limitations** (`compiler/docs/limitations.md`):
  L-026 (strict AOT has no bytecode loader for `load(string.dump(f))`),
  L-038 (the high-volume `constructs` workload still exceeds the 900 s
  official timeout because every distinct `load()` chunk requires external
  native C compilation; no interpreter or bytecode VM is introduced to
  evade this), L-011 (debug locals/C-stack temporary differences) and
  L-023 (GC semantic differences) remain documented.
  QA-003, QA-023, QA-026, QA-035 and QA-036 are **not independently
  closed** (QA-003 nondeterministic; QA-035/036 intermittent; Q11 confirmed
  QA-003 3 XPASS and `coroutine` passing but does not close QA-035);
  focused Q11 official leaves `errors:46`/`gc:122` known unresolved;
  Quality Lab Q9 remains closed and no Q10 campaign is active.
- A lone ESC in Studio is resolved after the terminal read timeout; key
  sequences closer than that can merge (documented in `pending.md`; tested
  interval in the E2E).
- Corpus: 5 of 30 not equivalent, classified as Xmake internals (benchbox,
  xmake-template), upstream both-fail (Termina, ttp) and environment
  divergent (pybind11_xmake); no project-specific exception.
- Studio: no integrated terminal, no clipboard; definition/hover/palette are
  not driven by the E2E.

## 6. Distribution tracks and their guarantees

Six tracks, never collapsed into one verdict:

1. **TermLib conventional** - pure Lua library and apps on a Lua interpreter.
2. **LuaMake conventional** - `bin/luamake` + `luamake/` on a Lua interpreter.
3. **TermLib Native** - native distribution (LuaNC-compiled apps and
   LuaMake), installable/relocatable/upgradeable, no interpreter needed to
   run; launcher override `$LUA` documented.
4. **LuaNC** - experimental compiler/runtime; not accepted.
5. **Interop SDK** - separate front, accepted in its own scope only.
6. **LÖVE Native** - experimental, opt-in; Interop-owned implementation.

**Distribution hashes**: the archive includes `docs/`, so any documentation
commit changes the `.tar.gz` bytes. The hashes recorded in `G14_STATE.md`
were regenerated from a clean `git archive` of the final code commit
`eb797c0` (two runs byte-identical: TermLib 395 files `41fa3118...`,
LuaMake 76 files `9c573300...`; independent Q11 run 51597901696 reproduced
both; install/uninstall left 0 entries) and
belong to that exact tree, not to any later docs commit; at a release tag
they must be regenerated with `lua tools/dist.lua package` and published
from that build. No stale hash is reused (earlier `88741fa` hashes were 393
files `a7d566de...` / 76 files `a19bf48a...`; intermediate `6aac559` 395
files `df844f26...` / 76 files `dc95692e...`; `8cf8ae4` `93ab08af...` / `163d2e51...`; `ba21510` `9f8b04fe...` /
`cf1903ba...`; `fcd15c3` `5bdfad94...` / `6486bcc7...`; `a55476f` `d788ea0b...` / `8b66e186...`).

## 7. Infrastructure failures (not product failures)

- GitHub Actions runner shortages: a `macOS (clang)` job was cancelled on a
  superseded head (`397bd48`, 51473376993); the rerun/next head completed it
  green (`ab7bb60` 51478943475, `d1a13e0` 51489342074).
- Pushes cancel the previous workflow run in the same concurrency group;
  `cancelled` on a superseded head is not a product failure (e.g. `luanc`
  51488224034 on `51bf851`).
- The external corpus mirror needed pinning; the Bionic job's Termux mirror
  is pinned with `TERMUX_PKG_NO_MIRROR_SELECT=1` and `openssl` installed.

## 8. Gates before publication (owner authorization still required)

1. Q11 focused validation for `eb797c0` is complete and its evidence/report
   are recorded (lab `36bd7b5`, runs `51597901696`/`51597911609`): QA-020,
   QA-021, QA-033 and QA-034 corrected; QA-003/035/036 open; Strict LuaNC
   AOT/Native Dynamic remain REJECT; focused Linux x86-64 scope only, not a
   full ecosystem acceptance. Q9 is closed and its verdicts are unchanged;
   unresolved findings are recorded, not hidden.
2. The candidate head's own CI is green at docs head `ad5f204` (docs-only over
   `eb797c0`): G10 integration `51597178368`, matrix `51597178296` +
   `51597186922`, luanc-interop `51597178329`, Quality lab workflow
   `51597186910`, luanc PR `51597186915` **success** (all 14 executed jobs incl. macOS clang, ASan+UBSan differential, cross aarch64, Android Bionic; benchmarks/diagnostics skipped by design); actual
   IDs/results are recorded in `G14_STATE.md`.
3. Distribution candidates rebuilt at the release tag with fresh hashes;
   install/upgrade/rollback/relocate/uninstall re-verified (`dist_native_check.sh`
   and the conventional install check).
4. Release notes carry QA-021 with its regression test and the six-track
   separation; experimental components are not advertised as supported.
5. Explicit owner authorization for a version tag, `main` merge or any
   publication. None of these has been done.
