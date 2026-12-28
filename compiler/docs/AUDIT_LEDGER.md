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
