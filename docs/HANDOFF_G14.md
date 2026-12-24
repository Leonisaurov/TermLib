# HANDOFF G14 - consolidated integration, product maturity, coordinated fronts

Branch `integration/g10-luanc`, PR #1. Nothing is merged into `main`, no
release is published, no force-push. This handoff is the resumable summary;
the detailed records are `G13_STATE.md`, `G14_STATE.md` and
`INTEGRATION_LEDGER.md`.

## Current product state

- **Conventional alpha (TermLib + LuaMake + Studio): approved.** Quality Lab
  Q5 (`53d9671`) and Q9 (`2c4f2f8`) accepted the conventional product; the
  integrated compiler in this branch is the later consolidated LuaNC G12
  checkpoint (`978df44`, DYNABI 5), merged as `4805c45`.
- **Validated checkpoints**: `465793b` (and `d1a13e0` before it, same code
  except docs and the `test_love` fixture) - every required workflow completed
  success at those heads: G10 integration 51502163337/51489335920, matrix
  51502163309 + 51502169327 / 51489342078 + 51489335919, Quality lab
  51502169272/51489342081, luanc 51502169276/51489342074 (incl. macOS).
- **Compiler convergence**: the standalone LuaNC G12.6 checkpoint `9ba5959`
  (DYNABI 6, D-016) completed `luanc` 51501693144 and `matrix` 51501693145
  green and was merged as `21b013f` (conflict-free; the 3 integration
  patches kept). The merged head awaits its own CI; local evidence: suite
  744/744, Studio E2E 19/19, C runtime `-fsyntax-only`, integrated runtime
  signature `b6fdf0f1a7763e4b` (standalone `f68ff7301de03aae`), header
  `b9d2b8cb53836bab`.
- After `ab7bb60`, code commits add the G14 Studio round (`8f97f0d`), the
  QA-021 E2E precondition and ledger (`b60823a`), the LOVE toolchain report
  and distribution checks (`51bf851`), and the symbols E2E / terminal-safe
  chords (`d1a13e0`); the rest is documentation. Their CI evidence is in
  `G14_STATE.md` (G14.6).

## Exact component revisions

| Component | Source branch | Exact commit | Status |
| --- | --- | --- | --- |
| TermLib / LuaMake / Studio | `integration/g10-luanc` | `21b013f` (merge of `9ba5959`) + this docs commit | **last fully green checkpoint `465793b`** (G10 51502163337, matrix 51502163309 + 51502169327, Quality lab 51502169272, luanc 51502169276); `21b013f` awaiting CI |
| LuaNC compiler | `feat/lua-native-compiler` | `9ba5959` (G12.6, **DYNABI 6**, D-016) | **fully green checkpoint**: luanc 51501693144 + matrix 51501693145; merged as `21b013f`. Previous baseline `978df44` (DYNABI 5) |
| Interop / LÖVE Native | `feat/luanc-interop` | head `abb7337` (matrix 51502732151 failed; `luanc-interop` queued/in progress) | last verified `9e300d8` (SDK approved in its own scope in Q4/Q6); branch still DYNABI 4 -> single migration directly onto the accepted DYNABI 6 runtime (`9ba5959`); not merged |
| Quality Lab | `feat/quality-lab` | `2b18ee9` (Q9) | independent gate; Q10 requested on this checkpoint |

Integration requirements for a compiler checkpoint and for Interop are
written in `docs/INTEGRATION_LEDGER.md` (ABI, runtime signature, CI, native
tests, sanitizer tests, LÖVE walkthrough, distribution guarantees).

Integrated compiler subtree = LuaNC `9ba5959` (merged as `21b013f`) + the
same 3 integration patches (`emit.lua` runtime search, `luanc_rt.c`
sibling-compiler lookup, `pty_apps.py` torn-path normalization). **DYNABI 6**
(`luanc-dynamic-6`); integrated runtime signature `b6fdf0f1a7763e4b`, header
`b9d2b8cb53836bab` (standalone `9ba5959` runtime `f68ff7301de03aae`, same
header; modules are never shared across trees). The previous DYNABI 5
baseline (`978df44`) was the last one evaluated by Quality Lab (Q9).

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
  body, PR #2 comments (QA-020 attribution, QA-021 attribution, Q10 request).

## Pending integrations

- **LuaNC G12.6+**: wait for a checkpoint whose own `luanc` is green; on
  merge, re-run contract, native distribution and the six apps, then ask the
  lab to validate the exact product commit. Never chase a red tip; never
  override compiler semantics with integration patches.
- **Interop / LÖVE Native**: needs a green mandatory CI checkpoint rebased
  onto DYNABI 5; then merge `compiler/interop`, wire `build`/`run`/`package`
  to its tools (`tools/love_aot.lua`, `love/love_native_build.sh`,
  `love/package_love_native.sh`) and run the target walkthrough. Stays
  experimental and opt-in.
- **Quality Lab Q10** on the exact head of this commit (comment posted on
  PR #2); with the luals PATH fix on the lab side for QA-021.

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
| `5dfe2e7` DYNABI 6 integrated expectation | G10 integration 51510395940: contract 22/22 ×4, probe + override PASS, distribution ok; matrix 51510400289 + 51510395853 success; Quality lab 51510400321 success; luanc 51510400279 every job success except `macOS (clang)` cancelled by the runner (re-run requested) |
| `d1a13e0` G10 integration / matrix / Quality lab / luanc | 51489335920 / 51489342078, 51489335919 / 51489342081 / 51489342074 | **all success** (fully green checkpoint) |
| `51bf851` G10 integration / matrix / Quality lab | 51488217245 / 51488217236, 51488224124 / 51488224054 | success (its `luanc` 51488224034 cancelled by the next push) |
| Corpus selective raylib | 51473377279 (at `397bd48`) | success, equivalent-build |

## Known failures / limitations

- QA-021 (environment-conditioned lab assertion, documented in the alpha
  claim, regression test kept; attributed to luals missing from PATH in the
  lab's g11 step).
- QA-020: the lab must re-execute the fixed probe; native launcher stays
  outside the alpha claim.
- Experimental components not approved: LuaNC (Q9: AOT strict 9/32, Native
  Dynamic 15/32; QA-003/023/025/026/031/032/033/035/036), LÖVE Native
  (experimental), Interop SDK (in its own scope at `9e300d8`).
- LOCAL heavy builds are not allowed: the native contract/distribution
  builds run in GitHub Actions (the local memory guard kills them).
- The queue on GitHub Actions was slow in this round; a queued run is not a
  result until it completes.

## Recommended next actions

1. Read the final CI of the head that includes this handoff (docs-only over
   `d1a13e0`); fix nothing unless a job fails.
2. Watch `feat/lua-native-compiler` for the next fully green checkpoint
   (the G12.6 `02223a0` is red); merge only that checkpoint and request a
   new lab round on the resulting product commit.
3. Watch `feat/luanc-interop` for a green checkpoint rebased onto DYNABI 5;
   then start G14.2 integration.
4. On Quality Lab Q10: record its actual conclusions in `G14_STATE.md`; do
   not edit its pins or verdicts.
5. No merge into `main`, no release, no publish without explicit owner
   authorization.
