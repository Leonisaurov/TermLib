# Q13 independent JIT/runtime security audit

- Pins: product `133a110`, LuaNC `b9ef892`
- Result: **29 checks, 22 pass, 2 fail, 5 notes**

| Status | Check | Detail |
| --- | --- | --- |
| PASS | `static.no-WX-combination` | no PROT_WRITE\|PROT_EXEC mask |
| PASS | `static.initial-mmap-RW` | anonymous mapping starts readable/writable |
| PASS | `static.final-mprotect-RX` | final grant is PROT_READ\|PROT_EXEC |
| PASS | `static.mprotect-failure-unmaps` | failed mprotect unmaps before returning error |
| PASS | `static.x64-and-arm64-guards` | both arch backends present |
| PASS | `static.aarch64-icache-sync` | clear_cache after writing AArch64 code |
| PASS | `static.cache-owner-mode-check` | private cache checks reject non-dir/other-owner/group-world-writable |
| PASS | `static.cache-created-0700` | 0700 directories |
| PASS | `static.chunk-hash-verified` | chunk cache entry verified against full content hash |
| PASS | `static.cache-budget-present` | default 16 MiB admission budget + env override |
| PASS | `static.parser-v3-64bit-offset-bounds` | LNCJIT1 v3 descriptor/table/source ranges checked in 64-bit arithmetic |
| INFO | `trust.fastlib-cache` | lnc_jit_load_fastlib still dlopen()s fast-<key>.so after ABI/runtime checks without a full-content hash; SEC-002 remains a low hardening item |
| INFO | `trust.parser-hardening` | SEC-003 partially addressed (64-bit descriptor/table/source and fixup offsets); alignment/overlap coverage is not claimed |
| INFO | `runtime.no-sandbox` | Native Dynamic executes valid code with process privileges; cache/ABI checks are compatibility/integrity, not isolation |
| INFO | `static.close-state-head-read` | lnc_jit_closestate still reads head->kind after freeing nodes; SEC-008 acceptance is decided by executed sanitizer evidence |
| INFO | `sanitizer.fastlib-flags` | internal fastlib build strips LUANC_CFLAGS; host runtime/helpers and the JIT harness remain sanitized (documented coverage scope) |
| PASS | `maps.compile` |  |
| PASS | `maps.anonymous-rx-appears` | maps before=0 after=1 after_gc=0 rwx=0,0,0 values=42,42 |
| PASS | `maps.values-correct` | v1=42 v2=42 |
| PASS | `maps.no-RWX-mapping` | rwx=0,0,0 |
| PASS | `maps.released-after-GC` | after=1 after_gc=0 |
| PASS | `perm.compile` |  |
| FAIL | `cache.world-writable-refused` | rc=134 out="load\9true\9true\9true" err="================================================================= ==6700==ERROR: AddressSanitizer: heap-use-after-free on address 0x7ce40b5e" |
| FAIL | `cache.symlink-not-laundered` | rc=134 out="load\9true\9true\9true" err="================================================================= ==6724==ERROR: AddressSanitizer: heap-use-after-free on address 0x7bf9109e" |
| PASS | `fastlib.insecure-dir-not-used` | rc=0 fastlib_files=0 out="load\9false\9false\9false" err="" |
| PASS | `cache.corrupt-rejected-rebuilt` | rc=0/0 output_match=true repaired=true |
| PASS | `strict.compile` |  |
| PASS | `strict.dynamic-refused` | strict-load	true	true\|strict-dump	false	true\| |
| PASS | `strict.no-JIT-artifacts` | no LNCJIT1/fastlib/jit-install markers in strict executable |
