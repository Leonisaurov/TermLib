# Bounded LuaNC audit ledger

## LNC-DYN-LOAD-001 — numeric `load` mode

- **Baseline:** `feat/lua-native-compiler` at `c50acb9ce3436203d6782bf537e7a4e7337db41b`.
- **Reproduction:** PUC Lua 5.4.9 `load("return 7", "=numbermode", 3)` returns `nil` and `attempt to load a text chunk (mode is '3')`. LuaNC initially returned a callable function; after converting the number, its first correction still used a hard-coded `'b'` diagnostic. Both mismatches were observed in `tests/run_dynamic_tests.lua` before the final fix.
- **Correction:** convert numeric mode values to strings before both mode-check guards and include the converted mode in the shared text/binary diagnostic.
- **Regression:** `tests/dynamic/host.lua` asserts the numeric-mode result through the Native Dynamic host.
- **Validation:** PUC Lua 5.4.9 archive SHA-256 `2335b6c582a52654f94612bf10d2f4672805d05329aa6568b1d8cd9e5c6fb8e6`; `LUA=/tmp/lua-5.4.9-src/src/lua /tmp/lua-5.4.9-src/src/lua compiler/tests/run_dynamic_tests.lua` — 7 passed, 0 failed, including differential host output, warm cache, corrupted-cache rebuild, PUC binary chunks, and executable lifetime.
- **CI:** workflow `luanc`, run `52213686589`, was dispatched on code commit `b3a510a49f2886612e771f1f5f3cd06bf55d2e02`. At this ledger update, Native Dynamic loading, cache identity/integrity and GC stress passed in the GCC job; the run is still in progress. The diagnostics job failed at the Valgrind coroutine step; its detailed log is not available until the run completes.
- **Next action:** after run `52213686589` completes, inspect the Valgrind log and remaining job outcomes, then update this ledger. Keep independent Q12 validation open. The current head's leading-`#` load regression is covered in the same focused host fixture, but the green G14 run `51665295924` had a hidden `literals.lua:125` failure in job `159704148718`; do not treat that run as proof for this head.
