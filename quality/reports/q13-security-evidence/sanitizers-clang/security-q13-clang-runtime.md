# Q13 independent Native Dynamic runtime matrix

- Pins: product `133a110`, LuaNC `b9ef892`
- Result: **18 checks, 16 pass, 1 fail, 1 notes**

| Status | Check | Detail |
| --- | --- | --- |
| PASS | `reference.puc-runs` | rc=0 bytes=110 err= |
| PASS | `dynamic.compile` |  |
| PASS | `budget-host.compile` | /home/runner/work/TermLib/TermLib/quality/.work/tmp/q13-runtime-5590e6310db0-1/build/budget_host.O1.dynamic ref_rc=0 |
| PASS | `default.cold-matches-puc` | rc=0 match_puc=true sanitizer=false files=34 blobs=17 hash=17 elf=0 tmp=0 other=0 bytes=143360 err="" |
| PASS | `default.warm-reuses-cache` | rc=0 match_puc=true sanitizer=false files=34->34 blobs=17->17 err="" |
| PASS | `budget0.memory-only` | rc=0 match_puc=true sanitizer=false files=0 bytes=4096 err="" |
| PASS | `budget0.warm-memory-only` | rc=0 match_puc=true sanitizer=false files=0 bytes=4096 err="" |
| PASS | `budget-tiny.admission-rejects` | rc=0 match_puc=true sanitizer=false files=0 bytes=4096 err="" |
| PASS | `budget-mid.bounded-storage` | rc=0 match=true files=16 blobs=8 bytes=69632 budget=65536 sanitizer=false |
| PASS | `budget-mid.warm-semantics` | rc=0 match=true files=16 bytes=69632 budget=65536 sanitizer=false |
| PASS | `fallback.cold-matches-puc` | rc=0 match_puc=true sanitizer=false files=34 elf=17 blobs=0 bytes=1556480 err="" |
| PASS | `fallback.warm-matches-puc` | rc=0 match_puc=true sanitizer=false files=34->34 elf=17->17 err="" |
| PASS | `cache-refusal.compile` |  |
| FAIL | `cache-refusal.world-writable-refused` | rc=134 match=false mode=777 files=0 sanitizer=true out="load\9true\9true\9true" err="================================================================= ==5018==ERROR: AddressSanitizer: heap-use-after-free o" |
| PASS | `cache.corrupt-rejected-rebuilt` | rc=0 match_puc=true sanitizer=false initial_rc=0 restored=true files=34 err="" |
| PASS | `lifecycle.compile` |  |
| PASS | `lifecycle.gcstress-memory-only-matches-puc` | rc=0 match=true files=0 sanitizer=false err="" |
| INFO | `sanitizer.scope` | under ASan/UBSan this probe records close-path behavior (SEC-008) and direct-JIT call behavior (SEC-007) separately from unsanitized semantics |
