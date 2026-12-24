# Resource exhaustion probe

- Pins: product `133a110`, LuaNC `b9ef892`
- Result: **12 checks, 10 pass, 0 fail, 2 notes**

| Status | Check | Detail |
| --- | --- | --- |
| PASS | `cache.default-budget-declared` | runtime declares default 16 MiB chunk-cache budget and env override |
| PASS | `compile` |  |
| PASS | `run.completes` | rc=0 out="RESULT mode=release n=64 fd_before=6 fd_after=6 rx_before=0 rx_after=0" err="" |
| PASS | `cache.grows-with-unique-chunks` | chunk cache files=128 (expected >= 128 for 64 unique chunks), bytes=90487 |
| PASS | `mappings.released-after-gc` | rx_before=0 rx_after=0 |
| PASS | `file-descriptors.bounded` | fd_before=6 fd_after=6 |
| PASS | `mappings.retained-while-closures-live` | rx_bytes_before=0 rx_bytes_after=65536 n=16 |
| PASS | `cache.cleanup-removes-all` | removed cache files=128 bytes=90487 |
| PASS | `stack.compile` |  |
| PASS | `stack.overflow-catchable` | rc=0 out="stack\9false\9true\9true" err="" |
| INFO | `cache.default-budget-q13` | default LUANC_DYNCACHE_BUDGET=16 MiB bounds persistent chunk-cache admission/disk growth (0 = memory-only); no per-chunk compile quota exists and retained closures keep RX mappings until GC (L-035); applications must set OS quotas/cleanup and must not run untr |
| INFO | `isolation.not-a-sandbox` | resource measurements are not execution isolation: Native Dynamic executes arbitrary Lua/native/I/O within the process user's permissions. |
