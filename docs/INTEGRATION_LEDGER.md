# Integration ledger (G14)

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
DYNABI 6 product `5dfe2e7`; its verdict is pending/unavailable.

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
historical evaluation. A focused request (`docs/Q11_INTEROP_REQUEST.md`)
now covers the integrated DYNABI 6 + Interop candidate at `eb797c0`
(triggers 2, 3 and 4: Interop I5 CI green, DYNABI 6 product, QA-020/021
probe fixes). It is a request only: Q9 remains closed, no independent
verdict exists for `5dfe2e7`/`eb797c0`, and passing CI is never acceptance.

One row per front. "Verified checkpoint" means its own CI is green at that
exact commit and, for the integrated tree, the four contract modalities and
the native distribution also passed there. A branch tip whose CI is red is a
candidate, never a checkpoint.

| Front | Agent responsibility | Source branch | Exact source commit | Last fully green checkpoint / independent verdict | Runtime signature / ABI | Outstanding dependencies | Integration readiness | Known limitations |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| **TermLib / LuaMake / Studio (integration)** | product, LuaMake, Studio, distribution, integration contract | `integration/g10-luanc` (PR #1) | `eb797c0` (integrated DYNABI 6 + Interop I5 tree; docs ahead) | **Last fully green own-CI checkpoint before Interop: `465793b`** (G10 51502163337, matrix 51502163309 + 51502169327, Quality lab 51502169272, luanc 51502169276). **Q9 independently evaluated product `2c4f2f8`** (compiler subtree `d560842` based on `ab920b2`, DYNABI 4), not a DYNABI 6 product. The integrated DYNABI 6 + Interop candidate `eb797c0` is under CI (runs recorded in `G14_STATE.md`); its independent Quality Lab verdict is requested in `docs/Q11_INTEROP_REQUEST.md` and pending | integrated compiler subtree = LuaNC **`9ba5959`** (merged as `21b013f`) + the 3 integration patches + Interop runtime/SDK hooks and per-state AOT pools (D-017); **DYNABI 6** (`luanc-dynamic-6`); integrated runtime signature **`e15efcb726b4e995`**, header **`ce4f032c1d64eb6c`** (standalone `9ba5959`: runtime `f68ff7301de03aae`, header `b9d2b8cb53836bab`). Q9 product `2c4f2f8` was **DYNABI 4** | Q11 focused independent campaign on `eb797c0`; CI at `eb797c0`; Android application prototype (separate front); QA-021 luals PATH fix in the lab | **validated base `465793b`; DYNABI 6 + Interop integrated in `eb797c0`, CI pending/under verification; independent verdict of DYNABI 6 candidate pending** | QA-021 (environment: lua-language-server missing from PATH in the lab's g11 step; reproduced); QA-020 probe fixed, independent re-execution pending; LÖVE Native experimental/opt-in; Android NativeActivity AOT prototype executed in a local Android 14 x86_64 emulator (`docs/ANDROID_PROTOTYPE.md`); physical Android and LÖVE Android not validated |
| **LuaNC compiler** | compiler, runtime, ABI, official suite | `feat/lua-native-compiler` (PR #3) | `9ba5959` (G12.6, `[probe] [bench] [long] [dynprofile]`; branch docs tip `0fec9bd`) | **`9ba5959` is a fully green checkpoint**: luanc 51501693144 + matrix 51501693145 success; merged as `21b013f`. Earlier: `978df44` (51424255080/51424255103, own CI green, **not independently evaluated**); `02223a0` failed 51476303995; `ccde4be` luanc cancelled. **Q9 independently evaluated product `2c4f2f8` / integrated LuaNC `ab920b2` (subtree `d560842`, DYNABI 4)**, not `978df44` | **DYNABI 6** (D-016: `lnc_state`/`lnc_threadstate`/`lnc_frame`/`lnc_upval` layout, tag set, `LNC_TLIGHT`, `type_meta`; word-grouped runtime signature with an in-executable C helper); standalone runtime signature `f68ff7301de03aae`, header `b9d2b8cb53836bab`. Integrated with Interop hooks: `e15efcb726b4e995` / `ce4f032c1d64eb6c`. Intermediate `978df44` and independent `b29a86f`/`8c9ed1e` were **DYNABI 5**; Q9 integrated product `2c4f2f8` was **DYNABI 4** | none for the checkpoint; future compiler work continues on its branch; independent verdict for DYNABI 6 product `eb797c0` requested via Q11 and pending | **integrated** (`21b013f`; interop hooks in `eb797c0`); acceptance still belongs to Quality Lab | Q9 at product `2c4f2f8` / `ab920b2` (DYNABI 4): AOT strict 9/32 and Native Dynamic 15/32, both **RECHAZAR**; QA-003/023/025/026/031/032/033/035/036. Independent `b29a86f`/`8c9ed1e` used **DYNABI 5** and did not change the Q9 verdict |
| **Interop / LÖVE Native** | native SDK, authentic LÖVE engine, AOT registry, packaging | `feat/luanc-interop` (PR #4) | `9c682b9` (I5 checkpoint; docs tip `aa0bc24`); integrated into `integration/g10-luanc` by `fd437e8` (DYNABI 6 migration), path fix `066cb34`, completion `88741fa`, popen fallback `b5d763c`, Windows probes + Android prototype `d5debb0`, require-alias/platform fixes `78933ed`, CI fixes merged `82ce115`, stable window/macOS dylib fixes `6aac559`, Termux stub executable fixes `8cf8ae4`, `3a282ac`, `ba21510`, reproducible tar modes/cache exclusion `db1cecd`, macOS ad-hoc codesign + `.luamake` asset exclusion `fcd15c3`, macOS package diagnostics `4e1d129` / `804efa6`, sdl2-compat libSDL3 bundling `a55476f`, -O0 sanitizer CI build `eb797c0` | **I5 owner CI run 51515845512 on `aa0bc24` is green (11/11 jobs: Linux x86-64/ARM64, Windows and macOS LÖVE Native, gcc/clang, ASan+UBSan+GC stress, QEMU, compile-only portability); `9c682b9` also green in 51511073378; not independently verified**. Last independent own-scope approval: `9e300d8` (Q4/Q6); **Q9 at `2c4f2f8`: NO VERIFICADO** | migrated in one step onto **DYNABI 6** (`9ba5959` merged `21b013f`) and integrated (`eb797c0`); integrated runtime signature `e15efcb726b4e995`, header `ce4f032c1d64eb6c`; pinned ABI `luanc-dynamic-6`; SDK ABI 1 | independent Quality Lab Q11 campaign on `eb797c0`; Android application prototype/emulator (separate next front); physical gamepad hardware not present (virtual joystick test hook only) | **integrated experimental/opt-in**; owner IL tests green locally (25/25 interop suite, multistate 2/2, suite 752/752); CI evidence in `G14_STATE.md`; independent verdict pending Q11 | LÖVE Native experimental; Q9 RECHAZAR como experimental at `2c4f2f8`; Q9 never evaluated the DYNABI 6 integration; L3/thread APIs covered on owner CI but not independently executed; Android prototype is local x86_64 emulator only, not physical devices or LÖVE Android |
| **Quality Lab** | independent conformance verdicts, gate, pins | `feat/quality-lab` (PR #2) | `2b18ee9` (Q9) | Q9 report and verdicts consolidated at product `2c4f2f8` / compiler subtree `d560842` (`ab920b2` + 3 patches, DYNABI 4); independent LuaNC `b29a86f`/`8c9ed1e` DYNABI 5 | n/a | **Q9 closed; Q11 focused request on `eb797c0` posted/recorded in `docs/Q11_INTEROP_REQUEST.md`; no verdict yet.** QA-021 needs the luals PATH fix on the lab side | independent gate available; pins/verdicts not modified by the integration front | Q9: conventional alpha APROBAR CON CONDICIONES (QA-021); native launcher, LuaNC AOT strict, Native Dynamic RECHAZAR; Interop NO VERIFICADO; LÖVE Native RECHAZAR como experimental; conventional product APROBAR at `2c4f2f8` |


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
  pending/unavailable.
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
   `21b013f`; independent acceptance pending/unavailable, not inherited
   from Q9's DYNABI 4 product `2c4f2f8`).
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
