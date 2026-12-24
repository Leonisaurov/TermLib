# Resource exhaustion probe

- Pins: product `e56c1ec`, LuaNC `007d5f4`
- Result: **11 checks, 9 pass, 0 fail, 2 notes**

| Status | Check | Detail |
| --- | --- | --- |
| PASS | `compile` |  |
| PASS | `run.completes` | rc=0 out="RESULT mode=release n=64 fd_before=6 fd_after=6 rx_before=0 rx_after=0" err="" |
| PASS | `cache.grows-with-unique-chunks` | chunk cache files=128 (expected >= 128 for 64 unique chunks), bytes=86903 |
| PASS | `mappings.released-after-gc` | rx_before=0 rx_after=0 |
| PASS | `file-descriptors.bounded` | fd_before=6 fd_after=6 |
| PASS | `mappings.retained-while-closures-live` | rx_bytes_before=0 rx_bytes_after=65536 n=16 |
| PASS | `cache.cleanup-removes-all` | removed cache files=128 bytes=86903 |
| PASS | `stack.compile` |  |
| PASS | `stack.overflow-catchable` | rc=0 out="stack\9false\9true\9true" err="" |
| INFO | `cache.no-built-in-budget` | content-addressed chunk cache grows without eviction/budget; measured linear growth over unique chunks; L-035 documents manual cleanup; applications must set OS quotas/cleanup and must not run untrusted code. |
| INFO | `isolation.not-a-sandbox` | resource measurements are not execution isolation: Native Dynamic executes arbitrary Lua/native/I/O within the process user's permissions. |
