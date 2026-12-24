# Integration ledger (G14)

One row per front. "Verified checkpoint" means its own CI is green at that
exact commit and, for the integrated tree, the four contract modalities and
the native distribution also passed there. A branch tip whose CI is red is a
candidate, never a checkpoint.

| Front | Agent responsibility | Source branch | Exact source commit | Last independently verified checkpoint | Runtime signature / ABI | Outstanding dependencies | Integration readiness | Known limitations |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| **TermLib / LuaMake / Studio (integration)** | product, LuaMake, Studio, distribution, integration contract | `integration/g10-luanc` (PR #1) | `21b013f` (merge of LuaNC `9ba5959`) + docs | **`465793b`** was the last fully green checkpoint before the compiler merge (`d1a13e0` before it, same code): G10 integration 51502163337, matrix 51502163309 + 51502169327, Quality lab 51502169272, luanc 51502169276 all success. The merged `21b013f` (head `5dfe2e7`) passed G10 integration 51510395940, matrix 51510400289 + 51510395853 and Quality lab 51510400321; luanc 51510400279 passed every job except a runner-cancelled macOS (re-run) | integrated compiler subtree = LuaNC **`9ba5959`** (merged as `21b013f`) + the same 3 integration patches (`emit.lua` runtime search, `luanc_rt.c` sibling compiler, `pty_apps.py` torn-path); **DYNABI 6** (`luanc-dynamic-6`); integrated runtime signature `b6fdf0f1a7763e4b`, header `b9d2b8cb53836bab` (standalone `9ba5959`: runtime `f68ff7301de03aae`, same header) | Quality Lab Q10 on the new head; an Interop green checkpoint rebased onto DYNABI 6 for G14.2; integration CI of `21b013f` | **validated base `465793b`; DYNABI 6 integration under CI** | QA-021 (environment: lua-language-server missing from PATH in the lab's g11 step; reproduced); QA-020 probe fixed, lab re-execution pending; native launcher, LuaNC and LÖVE Native outside the alpha claim |
| **LuaNC compiler** | compiler, runtime, ABI, official suite | `feat/lua-native-compiler` (PR #3) | `9ba5959` (G12.6, `[probe] [bench] [long] [dynprofile]`) | **`9ba5959` is a fully green checkpoint**: luanc 51501693144 + matrix 51501693145 success; merged as `21b013f`. Earlier: `978df44` (51424255080/51424255103); `02223a0` failed 51476303995; `ccde4be` luanc cancelled | **DYNABI 6** (D-016: `lnc_state`/`lnc_threadstate`/`lnc_frame`/`lnc_upval` layout, tag set, `LNC_TLIGHT`, `type_meta`; word-grouped runtime signature with an in-executable C helper); standalone runtime signature `f68ff7301de03aae`, header `b9d2b8cb53836bab` | none for the checkpoint; future compiler work continues on its branch | **integrated** (`21b013f`); acceptance still belongs to Quality Lab | Q9 at `978df44`: AOT strict 9/32, Native Dynamic 15/32; QA-003/023/025/026/031/032/033/035/036 |
| **Interop / LÖVE Native** | native SDK, authentic LÖVE engine, AOT registry, packaging | `feat/luanc-interop` (PR #4) | `abb7337` | `9e300d8` (last green; SDK approved in its own scope in Q4/Q6; Q9: not verified) | branch is still **DYNABI 4**; it must rebase onto the accepted baseline runtime in a **single migration** (DYNABI 5 today, or DYNABI 6 if that checkpoint is accepted) and rebuild its modules with that runtime signature | mandatory CI green (matrix 51502732151 failed at `abb7337`; `luanc-interop` 51502732241 in progress; earlier heads red); rebase to the accepted ABI and runtime signature | **not ready**; the LuaMake front-end (`luamake love check`) reports the five Interop tools (`5/5 found` against their tree) but tool discovery is not lifecycle proof | LÖVE Native experimental; L3/thread APIs not implemented; no independent lab execution yet |
| **Quality Lab** | independent conformance verdicts, gate, pins | `feat/quality-lab` (PR #2) | `2b18ee9` (Q9) | Q9 report and verdicts consolidated | n/a | Q10 pinned to the integration head and to `978df44` (not to the moving compiler tip); QA-021 re-run with the server actually on PATH | independent gate available | Q9: conventional alpha APROBAR CON CONDICIONES (QA-021); native launcher, LuaNC AOT strict, Native Dynamic rejected; Interop not verified; LÖVE Native rejected as experimental |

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

- **Baseline before this gate: DYNABI 5** (`978df44` merged as `4805c45`),
  the last compiler baseline evaluated by Quality Lab (Q9). It is preserved
  as the validated conventional product state.
- **Candidate replacement: DYNABI 6** (standalone LuaNC G12.6, `9ba5959`,
  decision D-016). D-016 is coherent: G12.6 changes observable layout/tag
  state of the public header (`lnc_state` error-handler and tail-call state,
  GC step/closing flags; `lnc_threadstate`; `lnc_frame.istailcall`;
  `LNC_TLIGHT` tag; shorter `lnc_upval`) and also changes the runtime
  signature hash implementation, so keeping `luanc-dynamic-5` would conflate
  two incompatible layouts. Moving to `luanc-dynamic-6` is the right call.
- **Accepted**: `9ba5959` completed both its `luanc` (51501693144) and its
  `matrix` (51501693145) green at that exact commit. G12.6 / DYNABI 6 is the
  validated compiler checkpoint and was merged into the integration branch as
  `21b013f` (conflict-free; integration patches preserved; integration CI
  pending at the time of writing).
- **Single migration target**: DYNABI 6 is the target for **both** the
  integrated product and Interop. Interop rebases directly from its current
  ABI 4 onto the `9ba5959` runtime sources and rebuilds its modules; there
  is no intermediate ABI 4 -> 5 migration. `978df44` / DYNABI 5 remains the
  last Quality-Lab-tested compiler baseline until Q10 evaluates the new
  product commit.
- **Signatures**: the integrated runtime signature was recomputed from the
  merged sources: **`b6fdf0f1a7763e4b`**, header `b9d2b8cb53836bab`
  (standalone `9ba5959`: runtime `f68ff7301de03aae`, same header; the
  difference is the sibling-compiler integration patch in `luanc_rt.c`). All
  DYNABI 5 caches and modules are invalidated by identity and never reused.
- **Validation after the merge**: four contract modalities, launcher probe
  with `LUA` unset and override, native distribution (install/upgrade/
  rollback/relocate/use masked/uninstall), six native apps in PTY, Studio
  E2E, the complete CI matrix, and Quality Lab focused validation on the
  exact product commit.

## Integration requirements for Interop / LÖVE Native

A checkpoint of `feat/luanc-interop` is integrated only with:

1. **Compatible compiler baseline**: rebased onto a validated checkpoint of
   `feat/lua-native-compiler` (not a red tip), with one runtime tree.
2. **Matching dynamic ABI**: `lnc-dynabi` identical to the integrated
   compiler's `DYNABI` (today `luanc-dynamic-5`; `luanc-dynamic-6` if that
   compiler checkpoint is accepted after a coordinated migration).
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
