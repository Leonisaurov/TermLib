# Bounded LuaNC audit ledger

## LNC-DYN-LOAD-001 — numeric `load` mode

- **Baseline:** `feat/lua-native-compiler` at `c50acb9ce3436203d6782bf537e7a4e7337db41b`.
- **Reproduction:** PUC Lua 5.4.9 `load("return 7", "=numbermode", 3)` returns `nil` and `attempt to load a text chunk (mode is '3')`. LuaNC initially returned a callable function; after converting the number, its first correction still used a hard-coded `'b'` diagnostic. Both mismatches were observed in `tests/run_dynamic_tests.lua` before the final fix.
- **Correction:** convert numeric mode values to strings before both mode-check guards and include the converted mode in the shared text/binary diagnostic.
- **Regression:** `tests/dynamic/host.lua` asserts the numeric-mode result through the Native Dynamic host.
- **Validation:** PUC Lua 5.4.9 archive SHA-256 `2335b6c582a52654f94612bf10d2f4672805d05329aa6568b1d8cd9e5c6fb8e6`; `LUA=/tmp/lua-5.4.9-src/src/lua /tmp/lua-5.4.9-src/src/lua compiler/tests/run_dynamic_tests.lua` — 7 passed, 0 failed, including differential host output, warm cache, corrupted-cache rebuild, PUC binary chunks, and executable lifetime.
- **CI:** workflow `luanc`, run `52213686589`, was dispatched on code commit `b3a510a49f2886612e771f1f5f3cd06bf55d2e02`. Native Dynamic loading, cache identity/integrity and GC stress passed in the GCC job. The diagnostics job ended during runner shutdown at the Valgrind coroutine step; no Valgrind verdict was produced, so this is not evidence of a Valgrind defect.

## LNC-DYN-LOAD-GC-001 — root source across mode conversion

- **Source review:** `lnc_load_mode_error_bytes` converts numeric mode with allocating `lnc_tostring` before reading the source pointer. The reader piece and `loadfile` buffer are C locals, not explicit roots across that call. Focused pre-fix runs at GC stress 200 plus `MALLOC_PERTURB_=165` did not reproduce corruption; the lifetime gap was still unrooted in the implementation.
- **Correction:** root the reader piece for its mode check and root the collected `load`/`loadfile` chunk in `lnc_load_mode_error` across numeric conversion and diagnostic construction. Both roots are popped on the common return path.
- **Regression:** the Native Dynamic host now differentially checks numeric modes for direct text, a temporary reader-produced string, a temporary `loadfile` source, and a `string.dump` binary chunk.
- **Validation:** PUC Lua 5.4.9 focused harness with `MALLOC_PERTURB_=165` passed 7/7 at `LUANC_GCSTRESS=200`. Stress 1 did not reach the new cases: the harness failed earlier in the existing fastlib loader with `fastlib.lua:138: attempt to index a ? value (upvalue 'diagnostics')`; no claim is made for stress 1.
- **Final focused check:** after the root correction, the same PUC Lua 5.4.9 harness passed 7/7 again at GC stress 200 with `MALLOC_PERTURB_=165`, covering direct text, reader, file, and binary mode cases. No broad workflow was dispatched for this follow-up.
- **Next action:** keep independent Q12 validation open. The current head's leading-`#` load regression is covered in the same focused host fixture, but the green G14 run `51665295924` had a hidden `literals.lua:125` failure in job `159704148718`; do not treat that run as proof for this head.

## LNC-POLICY-001 — fail-closed per-state runtime loading policy

- **Baseline:** new branch `feat/luanc-load-policy`, based on pushed `fix/luanc-load-numeric-mode` at `825623954984a29194d453d987075c3c3913c21c`.
- **Prior stress finding:** PUC 5.4.9 `run_dynamic_tests.lua` at `LUANC_GCSTRESS=1` fails in `x64/fastlib.lua:138` (`diagnostics` upvalue invalid) on both `8256239` and exact initial compiler head `c50acb9ce3436203d6782bf537e7a4e7337db41b`; `b3a510a` also reproduced it. Thus it predates the numeric-mode fix. No root cause or correction is claimed.
- **First slice:** added per-state `lnc_set_load_policy` / `lnc_get_load_policy`. Native Dynamic defaults to native loading; strict AOT defaults disabled and retains its prior loader error. Disabled rejects before reader callbacks and file access at public `load`, `loadfile`, `dofile` and filesystem `require`, with a second guard at `lnc_load_dynamic`. Preloaded modules remain available. Interpreter selection and unknown values fail closed; no fallback exists. The state-layout change increments the dynamic module ABI to 7.
- **Contract:** `compiler/docs/RUNTIME_LOADING_POLICY.md` records separation from compile mode, explicit interpreter non-support, and that `_ENV` or disabled dynamic loading does not create a security sandbox. Capability allowlists and resource/isolation controls remain separate future work.
- **Validation:** `run_jit_backend_tests.lua` passed 5/5, including two-state isolation, zero reader callbacks, denied source/binary/file/dofile paths, static preload require, and unsupported/unknown policy rejection. `run_tests.lua` passed 98/98. `tools/aot_audit.lua` passed with no Lua library, VM symbols, or opcode dispatch in the strict artifact. After ABI 7, PUC Lua 5.4.9 `run_dynamic_tests.lua` passed 7/7 and `run_dynamic_cache_tests.lua` passed 19/19, including both runtime mismatch directions and ABI mismatch.
- **Next action:** see `LNC-GC-FASTLIB-001` for the isolated fastlib closure root correction and remaining stress-1 failures. Interpreter policy stays unavailable until a real in-process evaluator and its supported operation contract are implemented.

## LNC-GC-FASTLIB-001 — root fast compiler and source handoffs

- **Baseline:** new branch `fix/luanc-fastlib-gc-root`, based on policy/ABI head `ad88990f824dff5821454e0ebe755da7871a6757`.
- **Reproduction and root cause:** a minimal `fastlib_gc.lua` fixture, run with PUC 5.4.9 and `LUANC_GCSTRESS=1`, failed on the pre-fix `ad88990` branch at `fastlib.lua:138`, indexing captured `diagnostics`. In `lnc_jit_get_compiler`, the loaded dispatcher was only a C local after `lnc_jit_load_fastlib`; allocating the replacement registry key could sweep the returned dispatcher and its captured module tables.
- **Correction:** root the loaded function before allocating the replacement key. Also root reader-returned chunks before default chunk-name allocation, `loadfile` source before chunk-name allocation, and `dofile` source/stripped source across loader entry.
- **Regression and validation:** the minimal fixture forces a syntax diagnostic (reading `diagnostics`), then checks valid source load, reader load, shebang `loadfile`, and `dofile`. At stress 1 the pre-fix branch fails with the exact `diagnostics` upvalue error; the fixed branch passes. Normal PUC 5.4.9 `run_dynamic_tests.lua` passes 7/7 after the source-root changes.
- **Remaining:** the broad stress-1 suite has not been verified green. Before the source-root corrections it exposed a loadfile parse error (`/tmp/luanc-host-shebang.lua:1: unexpected symbol near '@'`), later reader/warm/cache failures, and the last full stress-1 run was stopped while the cold host exceeded the runner timeout. The minimal regression now covers those source handoffs; a complete stress-1 campaign remains open.

## LNC-IR-EVAL-001 — isolated real evaluator subset

- **Baseline:** new branch `feat/luanc-ir-interpreter-prototype`, based on corrected policy/source-root head `400132db1b4942fa2ec8132db614655cb338a8f6`.
- **Implementation:** added an explicit lowered-IR evaluator in `ir/eval_subset.lua`: one root function, arithmetic, comparisons, environment access, basic control-flow, scrubs, returns, and a step limit. Unsupported instructions fail explicitly. It does not compile or load native code.
- **Oracle:** `run_tests.lua` exercises independent environments, arithmetic/branch results against PUC Lua 5.4.9, and explicit unsupported-call rejection; 100/100 pass.
- **Boundary:** this evaluator runs in the compiler's host Lua process and uses host Lua values. It does not share the C runtime's `lnc_value` heap, closures, or coroutines and is not the public interpreter policy. Details and remaining runtime requirements are in `docs/IR_EVAL_SUBSET.md`.

## LNC-IR-RUNTIME-001 — experimental C runtime evaluator slice

- **Baseline:** new branch `feat/luanc-runtime-ir-interpreter`, based on the verified standalone compiler head `489a5f9404bbe1116a43dc96010872cd19351532`.
- **Implementation:** added `lnc_ir_eval_subset` behind `LNC_EXPERIMENTAL_IR_INTERP`. It executes validated serialized `LNCIR1` lowered-IR fixtures on the existing C runtime state and value heap. The supported test subset includes constants/moves, arithmetic and comparisons, conditional/unconditional control flow, environment reads/writes, scrubs, fixed returns, and a step bound. Unsupported opcodes and malformed boundaries fail closed. The public source loader and interpreter load policy remain unchanged.
- **Oracle and isolation:** the native C harness evaluates the same immutable serialized fixture in two independent states and matches PUC Lua 5.4.9 for environment updates, both branch outcomes, and `-9007199254740993 // 3` (exact integer result `-3002399751580331`). The invocation does not compile a loaded snippet or create a temporary shared object.
- **Negative checks:** the focused harness rejects a bad opcode, register index, constant index, conditional taken/fallthrough targets, and a program exceeding the step limit.
- **AOT boundary:** only the test harness defines `LNC_EXPERIMENTAL_IR_INTERP`; the production runtime macro is absent by default. Verify again with `tools/aot_audit.lua` before commit.
- **Source-root review:** `lib_dofile` roots its source before allocating the name, and `lnc_strip_shebang` roots its input internally. The returned stripped source is rooted immediately before loader entry; `lib_loadfile` similarly roots the stripped source before later allocations. No additional issue found in this focused review.
- **Next action:** keep the slice experimental. The next milestone is a reviewed serialization/loader integration design plus supported ownership, error, closure/call, GC, and capability contracts; do not expose `LNC_LOAD_INTERPRETER` or claim full Lua support from this subset.

## LNC-IR-CALLABLE-001 — GC-owned callable bytecode slice

- **Baseline:** new branch `feat/luanc-ir-runtime-callable`, based on pushed runtime evaluator commit `317d222e0a086a3ff14188e0d1eb88d5e368981e`.
- **Implementation:** added experimental `lnc_ir_new_closure`, which copies serialized IR into an immutable runtime string and stores it with the captured environment in GC-managed upvalues. Calls use the ordinary C closure path. The evaluator no longer allocates validation arrays on the C heap; protected runtime throws restore the saved frame, stack, temporary-root count, error-jump chain, and call state before rethrowing. Output pointers/capacities are checked, zero-result calls execute safely, and closure bytecode has a 1 MiB cap and 100,000-step execution bound.
- **Behavior checks:** repeated calls in two independent states retained their environments and matched the PUC 5.4.9 oracle. An integer divide-by-zero closure was caught by `pcall`, returned the error, and a subsequent valid call succeeded, showing VM state recovery.
- **GC/sanitizer:** `LUANC_IR_ONLY=1 LUANC_GCSTRESS=1` with GCC ASan+UBSan passed 1/1. The full suite under stress is not claimed: its separate existing policy harness case trips a stale C-closure root in test setup; this failure is outside the new closure case.
- **Regular checks:** `run_jit_backend_tests.lua` passed 6/6 normally; the 100/100 unit suite and strict AOT audit are rerun in this branch before commit.
- **Boundary:** this is callable serialized IR, not a source loader. Test Lua emits the fixture; there is still no compiler frontend serializer in the embedded runtime, and public `LNC_LOAD_INTERPRETER` stays unsupported. Next actionable milestone: design/implement a frontend-to-LNCIR1 source path with pre-effect validation, then integrate only after cleanup, operation coverage, and loader semantics are separately verified.
