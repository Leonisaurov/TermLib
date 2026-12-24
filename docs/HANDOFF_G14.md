# HANDOFF G14 - consolidated integration, product maturity, coordinated fronts

Branch `integration/g10-luanc`, PR #1. Nothing is merged into `main`, no
release is published, no force-push. This handoff is the resumable summary;
the detailed records are `G13_STATE.md`, `G14_STATE.md` and
`INTEGRATION_LEDGER.md`.

## Current product state

- **Conventional alpha (TermLib + LuaMake + Studio): approved.** Quality Lab
  Q5 (`53d9671`) and Q9 (`2c4f2f8`) accepted the conventional product. At Q9
  the integrated product `2c4f2f8` carried compiler subtree `d560842`
  (`ab920b2` + 3 integration patches) and **DYNABI 4**; Q9 did not test
  `978df44`, DYNABI 5, or DYNABI 6. The integrated compiler later moved
  through the G12 checkpoint `978df44` (DYNABI 5, merged as `4805c45`, own CI
  green but never independently evaluated) to the G12.6 checkpoint `9ba5959`
  (**DYNABI 6**, D-016), merged as `21b013f`; product `5dfe2e7` is the exact
  DYNABI 6 integration checkpoint. Its independent Quality Lab verdict is
  pending/unavailable and does not inherit Q9 acceptance.
- **Q9 official verdicts at product `2c4f2f8` (Quality Lab `2b18ee9`) are
  preserved unchanged**: Strict LuaNC AOT **RECHAZAR**; Native Dynamic
  **RECHAZAR**; conventional G14 product **ACCEPT** (TermLib conventional
  APROBAR; LuaMake conventional APROBAR; TermLib Native APROBAR); Studio
  **APROBAR CON CONDICIONES** (QA-021); native launcher **RECHAZAR**
  (QA-020); Interop SDK **NO VERIFICADO**; LÖVE Native **RECHAZAR como
  experimental**; conventional alpha APROBAR CON CONDICIONES; integrated
  ecosystem RECHAZAR. Critical reviewer, mode B, round 4: **APPROVE**.
- **Q9 campaigns**: g11 51442144114 and deep 51447124846 at product `2c4f2f8`
  / integrated LuaNC `ab920b2`/subtree `d560842` (DYNABI 4); independent
  LuaNC `b29a86f`/`8c9ed1e` was DYNABI 5 and is not the integrated Q9
  product. Official suite (materialized `ab920b2`): strict 9/32 PASS,
  dynamic 15/32 PASS.
- **Validated checkpoints**: `465793b` (and `d1a13e0` before it, same code
  except docs and the `test_love` fixture) - every required workflow completed
  success at those heads: G10 integration 51502163337/51489335920, matrix
  51502163309 + 51502169327 / 51489342078 + 51489335919, Quality lab
  51502169272/51489342081, luanc 51502169276/51489342074 (incl. macOS).
- **Compiler convergence**: the standalone LuaNC G12.6 checkpoint `9ba5959`
  (DYNABI 6, D-016) completed `luanc` 51501693144 and `matrix` 51501693145
  green and was merged as `21b013f` (conflict-free; the 3 integration
  patches kept). Product `5dfe2e7` is the DYNABI 6 integration checkpoint:
  G10 integration 51510395940 success, matrix 51510400289 + 51510395853
  success, Quality lab 51510400321 success (CI workflow, not independent
  acceptance), luanc 51510400279 every job success except runner-cancelled
  macOS (re-run requested). Local evidence: suite 744/744, Studio E2E 19/19,
  C runtime `-fsyntax-only`, integrated runtime signature
  `b6fdf0f1a7763e4b` (standalone `f68ff7301de03aae`), header
  `b9d2b8cb53836bab`.
- After `ab7bb60`, code commits add the G14 Studio round (`8f97f0d`), the
  QA-021 E2E precondition and ledger (`b60823a`), the LOVE toolchain report
  and distribution checks (`51bf851`), and the symbols E2E / terminal-safe
  chords (`d1a13e0`); the rest is documentation. Their CI evidence is in
  `G14_STATE.md` (G14.6).

## Exact component revisions

| Component | Source branch | Exact commit | Status |
| --- | --- | --- | --- |
| TermLib / LuaMake / Studio | `integration/g10-luanc` | `21b013f` (merge of `9ba5959`) + docs; DYNABI 6 product `5dfe2e7` | **last fully green checkpoint `465793b`** (G10 51502163337, matrix 51502163309 + 51502169327, Quality lab 51502169272, luanc 51502169276); Q9 independently evaluated product `2c4f2f8` (DYNABI 4); DYNABI 6 product `5dfe2e7` CI green except runner-cancelled macOS re-run, independent verdict pending/unavailable |
| LuaNC compiler | `feat/lua-native-compiler` | `9ba5959` (G12.6, **DYNABI 6**, D-016) | **fully green checkpoint (own CI)**: luanc 51501693144 + matrix 51501693145; merged as `21b013f`; independent verdict pending/unavailable. Previous integration checkpoint `978df44` (DYNABI 5, merged `4805c45`) had own CI green, no independent verdict. Q9's integrated compiler was `ab920b2`/`d560842` at product `2c4f2f8`, **DYNABI 4**; independent LuaNC `b29a86f`/`8c9ed1e` was DYNABI 5 |
| Interop / LÖVE Native | `feat/luanc-interop` | I5 checkpoint `9c682b9` (docs tip `aa0bc24`); owner CI run 51511073378 green (11/11 jobs) | last independent own-scope approval `9e300d8` (Q4/Q6; **Q9 at `2c4f2f8`: NO VERIFICADO**, candidate `610c40a` red CI); I5 `9c682b9` is owner-CI green but not independently verified; branch still DYNABI 4 -> single migration directly onto the validated DYNABI 6 runtime (`9ba5959`, merged `21b013f`, product `5dfe2e7`; independent verdict pending/unavailable); not merged |
| Quality Lab | `feat/quality-lab` | `2b18ee9` (Q9) | Q9 closed; **no active Q10 campaign**; DYNABI 6 product `5dfe2e7` independent verdict pending/unavailable |

Integration requirements for a compiler checkpoint and for Interop are
written in `docs/INTEGRATION_LEDGER.md` (ABI, runtime signature, CI, native
tests, sanitizer tests, LÖVE walkthrough, distribution guarantees).

Integrated compiler subtree = LuaNC `9ba5959` (merged as `21b013f`) + the
same 3 integration patches (`emit.lua` runtime search, `luanc_rt.c`
sibling-compiler lookup, `pty_apps.py` torn-path normalization). **DYNABI 6**
(`luanc-dynamic-6`); integrated runtime signature `b6fdf0f1a7763e4b`, header
`b9d2b8cb53836bab` (standalone `9ba5959` runtime `f68ff7301de03aae`, same
header; modules are never shared across trees). Q9's independently tested
product was `2c4f2f8`, whose compiler subtree was `d560842` based on
`ab920b2` and **DYNABI 4**, not `978df44`/DYNABI 5 or `5dfe2e7`/DYNABI 6.
Independent LuaNC `b29a86f`/`8c9ed1e` used DYNABI 5. The intermediate DYNABI 5
checkpoint `978df44` (merged `4805c45`) and the later DYNABI 6 integration at
`5dfe2e7` remain distinct historical checkpoints; the latter has independent
verdict pending/unavailable.

## Completed work (this round)

- **QA-020**: attributed and fixed at the probe: the lab job exports
  `LUA=lua5.4` globally and the launcher's documented first line honors
  `$LUA`; the probe now tests the default with `env -u LUA` and the override
  separately. CI: four modalities 22/22, probe and override PASS.
- **QA-021**: reproduced and attributed: the lab's g11 step adds
  lua-language-server to `GITHUB_PATH` in the same step that runs the E2E, so
  it is not on PATH. Local reproduction with the server hidden has the exact
  g11 signature (only `completion dialog opened` fails). E2E now prints a
  `PRECONDITION` line and labels the check. QA-021 remains a documented
  limitation until the lab re-executes with the server exported.
- **Distribution**: `dist_native_check.sh` asserts the C runtime file set is
  unchanged across upgrade and rollback, exercises the generated launcher
  with `LUA` unset and with an explicit override; archives are reproducible
  (two consecutive builds byte-identical).
- **Studio**: build progress/cancel states (`studio/buildstate.lua`),
  diagnostics navigation (`studio/diagnostics.lua`, Shift-F9 /
  Alt-Shift-F9), global search options (`studio/search.lua`, ignore case,
  live count, limit), symbols outline driven in the E2E (Alt-O, 19 checks),
  workspace state saved every 5 s, complete key list in help and docs.
- **LÖVE preparation**: `luamake love check` reports the Interop toolchain
  (`interop tools: 5/5 found` against the Interop branch's tree); no Interop
  runtime imported, nothing reimplemented.
- **Corpus**: `python3-xcbgen` in the corpus image made `raylib-xmake-starter`
  equivalent (run 51473377279); union 25/30; the five remaining inspected
  statically and classified (benchbox, xmake-template: Xmake internals;
  Termina, ttp: upstream both-fail; pybind11_xmake: environment-divergent).
- **Documentation**: `G14_STATE.md`, `INTEGRATION_LEDGER.md`,
  `HANDOFF_G14.md`, updated `G13_STATE.md`, `distribution.md`,
  `love-native.md`, `studio.md`, `pending.md`, `external-projects.md`, PR #1
  body, PR #2 comments (QA-020 attribution, QA-021 attribution).

## Pending integrations

- **LuaNC G12.6+**: `9ba5959` (DYNABI 6) is already merged (`21b013f`,
  product `5dfe2e7`) with its own CI green; future work waits for a
  checkpoint whose own `luanc` is green. On merge, re-run contract, native
  distribution and the six apps; never chase a red tip and never override
  compiler semantics with integration patches.
- **Interop / LÖVE Native**: I5 checkpoint `9c682b9` (docs tip `aa0bc24`)
  has owner CI run 51511073378 green (11/11 jobs, including functional
  L1-L3; not independently verified), meeting campaign trigger 2; it is
  still **DYNABI 4**, so it must be rebased onto **DYNABI 6** (`9ba5959`
  merged `21b013f`) before G14.2 integration. Then merge `compiler/interop`,
  wire `build`/`run`/`package` to its tools (`tools/love_aot.lua`,
  `love/love_native_build.sh`, `love/package_love_native.sh`) and run the
  target walkthrough. Stays experimental and opt-in.
- **Quality Lab**: Q9 is closed; **no active Q10 campaign**. Product
  `5dfe2e7` incorporates the validated compiler checkpoint `9ba5959`
  (trigger 4), and Interop `9c682b9` has owner CI green (trigger 2), so
  focused validation is justified at those exact commits under the campaign
  policy in `INTEGRATION_LEDGER.md`. Do not request a broad or repetitive
  campaign. If a focused round runs, QA-021 still needs the luals PATH fix
  on the lab side.

## Reproduction commands

```sh
# base checks (light)
lua5.4 tests/run.lua                         # 744 passed, 0 failed
LUA=lua5.4 python3 tests/studio_e2e.py       # 19 checks, exit 0 (needs lua-language-server + clangd)
# QA-021 negative reproduction
PATH=/usr/bin:/bin LUA=/usr/bin/lua5.4 python3 tests/studio_e2e.py
# integration contracts and distribution are CI jobs
lua5.4 tools/g10_native_contract.lua         # 4 modalities + launcher probe/override
sh tools/dist_native_check.sh                # native distribution acceptance
lua5.4 tools/dist.lua package                # reproducible conventional archives
# corpus selective
gh workflow run corpus.yml --ref integration/g10-luanc \
  -f manifest=corpus/g10_manifest.lua -f only=raylib -f shards=1
```

## CI runs

| Check | Run | Result |
| --- | --- | --- |
| `ab7bb60` G10 integration / matrix / Quality lab / luanc | 51478937079 / 51478937037, 51478943539 / 51478943446 / 51478943475 | all success (incl. macOS) |
| `51bf851` G10 integration (distribution checks) / Quality lab | 51488217245 / 51488224054 | success / success |
| `465793b` G10 integration / matrix / Quality lab / luanc | 51502163337 / 51502163309, 51502169327 / 51502169272 / 51502169276 | **all success** (fully green checkpoint) |
| `9ba5959` compiler checkpoint (DYNABI 6) | luanc 51501693144, matrix 51501693145 | **all success**; merged as `21b013f` |
| Q9 independent at product `2c4f2f8` / `ab920b2` (DYNABI 4) | g11 51442144114; deep 51447124846; buildbench 51448539744 | independent verdicts in `../TermLib-quality/quality/ACCEPTANCE.md`; not Q9 at `978df44` |
| Interop I5 owner CI at `9c682b9` (DYNABI 4, not independently verified) | luanc-interop 51511073378 | **success**, 11/11 jobs per `compiler/interop/HANDOFF.md` / campaign request; campaign trigger 2 exists, still needs DYNABI 6 rebase and independent validation |
| `5dfe2e7` DYNABI 6 integrated expectation | G10 integration 51510395940: contract 22/22 ×4, probe + override PASS, distribution ok; matrix 51510400289 + 51510395853 success; Quality lab 51510400321 success (CI workflow, not independent acceptance); luanc 51510400279 every job success except `macOS (clang)` cancelled by the runner (re-run requested) |
| `d1a13e0` G10 integration / matrix / Quality lab / luanc | 51489335920 / 51489342078, 51489335919 / 51489342081 / 51489342074 | **all success** (fully green checkpoint) |
| `51bf851` G10 integration / matrix / Quality lab | 51488217245 / 51488217236, 51488224124 / 51488224054 | success (its `luanc` 51488224034 cancelled by the next push) |
| Corpus selective raylib | 51473377279 (at `397bd48`) | success, equivalent-build |

## Known failures / limitations

- QA-021 (environment-conditioned lab assertion at Q9 product `2c4f2f8`,
  documented in the alpha claim, regression test kept; attributed to luals
  missing from PATH in the lab's g11 step). The lab re-execution remains
  pending; no active Q10 campaign.
- QA-020: RECHAZAR at Q9 product `2c4f2f8`; the lab must re-execute the fixed
  probe in a triggered focused campaign, and the native launcher stays
  outside the alpha claim.
- Experimental components not approved: LuaNC (Q9 at product `2c4f2f8` /
  integrated LuaNC `ab920b2`, subtree `d560842`, **DYNABI 4**: AOT strict
  9/32, Native Dynamic 15/32, both RECHAZAR; QA-003/023/025/026/031/032/033/
  035/036), LÖVE Native (Q9 RECHAZAR como experimental), Interop SDK (Q9 NO
  VERIFICADO; approved only in its own scope at `9e300d8` in Q4/Q6; current
  I5 checkpoint `9c682b9` has owner CI run 51511073378 green but is not
  independently verified and is still DYNABI 4). Independent LuaNC
  `b29a86f`/`8c9ed1e` used DYNABI 5; the intermediate `978df44` (DYNABI 5)
  and DYNABI 6 product `5dfe2e7` have no independent verdict
  (pending/unavailable for `5dfe2e7`).
- LOCAL heavy builds are not allowed: the native contract/distribution
  builds run in GitHub Actions (the local memory guard kills them).
- The queue on GitHub Actions was slow in this round; a queued run is not a
  result until it completes.

## Recommended next actions

1. Read the final CI of the head that includes this handoff (docs-only over
   `d1a13e0`); fix nothing unless a job fails.
2. LuaNC G12.6 `9ba5959` is already merged as `21b013f` (product
   `5dfe2e7`). Future compiler work waits for the next fully green
   checkpoint; merge only that checkpoint and re-run the integration CI.
   Never chase a red tip; request focused lab validation only when a
   concrete campaign trigger applies.
3. Interop I5 checkpoint `9c682b9` has owner CI green (run 51511073378)
   but is still **DYNABI 4**; rebase onto **DYNABI 6** (`9ba5959`/`21b013f`)
   before G14.2 integration. Campaign trigger 2 exists at `9c682b9` for
   focused independent validation (no active campaign).
4. **Quality Lab**: Q9 closed; no active Q10 campaign. A new round only on a
   concrete trigger; product `5dfe2e7` satisfies trigger 4 (validated
   compiler checkpoint `9ba5959` incorporated) and Interop `9c682b9`
   satisfies trigger 2 (owner CI functional matrix green), so focused
   independent validation is justified at those exact commits. Record any
   later conclusions in `G14_STATE.md` as a separate historical evaluation
   without editing Quality Lab pins or verdicts; never launch a broad
   repetitive campaign.
5. No merge into `main`, no release, no publish without explicit owner
   authorization.
