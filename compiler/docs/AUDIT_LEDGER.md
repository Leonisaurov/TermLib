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

## LNC-GC-FASTLIB-001 — root newly loaded compiler closure

- **Baseline:** new branch `fix/luanc-fastlib-gc-root`, based on policy/ABI head `ad88990f824dff5821454e0ebe755da7871a6757`.
- **Reproduction and root cause:** PUC 5.4.9 `run_dynamic_tests.lua` at `LUANC_GCSTRESS=1` previously reached `fastlib.lua:138` and failed indexing captured `diagnostics`. In `lnc_jit_get_compiler`, the loaded dispatcher was only a C local after `lnc_jit_load_fastlib`; creating the replacement registry key allocated before `fn` was rooted. That GC could sweep the returned dispatcher and its captured module tables.
- **Correction:** pushroot the loaded function before allocating the replacement key, then store both in the registry and pop both roots.
- **Validation:** normal PUC 5.4.9 `run_dynamic_tests.lua` passed 7/7 after the fix. Under GC stress 1, the original `diagnostics` upvalue failure did not recur, but the broader harness still failed at `host.lua:88` (loadfile returned nil, then called) and warm/corrupt-cache cases; therefore stress-1 is not green and additional failures remain to diagnose. The fixed log was `/tmp/lnc-stress1-fixed.log`.
- **Next action:** isolate the remaining stress-1 `loadfile`/cache failures in a minimal host fixture; do not claim full stress-1 correctness from this root fix.
