# Independent JIT security audit

- Pins: product `e56c1ec`, LuaNC `007d5f4`
- Result: **27 checks, 12 pass, 8 fail, 7 notes**

| Status | Check | Detail |
| --- | --- | --- |
| PASS | `static.no-WX-combination` | no PROT_WRITE\|PROT_EXEC mask in runtime |
| PASS | `static.initial-mmap-W-only` | anonymous mapping starts PROT_READ\|PROT_WRITE |
| PASS | `static.final-mprotect-RX` | mprotect grants PROT_READ\|PROT_EXEC only |
| PASS | `static.mprotect-failure-unmaps` | failed mprotect unmaps before returning error |
| INFO | `arch.scope` | direct backend guarded for x86-64 (LNC_JIT_X64); no AArch64 JIT at this pin. Future AArch64 needs explicit instruction-cache invalidation after writing code. |
| INFO | `icache.x86-64` | x86-64 has coherent instruction/data caches; no explicit flush required for this backend. |
| PASS | `static.cache-owner-mode-check` | lnc_cache_private rejects non-directory/other-owner/group-world-writable |
| PASS | `static.cache-created-0700` | directories are created 0700 |
| PASS | `static.chunk-hash-verified` | chunk cache entry verified against full content hash before use |
| INFO | `trust.fastlib-cache` | fastlib is loaded from a private 0700 directory keyed by ABI/runtime/source/compiler key, but dlopen does not re-verify a full-content checksum of fast-<key>.so; same-user cache is trusted executable state (documented hardening item). |
| INFO | `trust.chunk-cache` | the .hash sidecar detects corruption/incomplete publication; it is not an authenticity signature. A same-user writer can replace both files, which is equivalent to same-user code execution. |
| INFO | `trust.environment` | LUANC_BIN/LUANC_RUNTIME_DIR/LUANC_SRC/LUANC_CFLAGS/LUANC_FASTLIB are trusted configuration; applications must not let untrusted input set them. |
| INFO | `static.native-blob-header` | LNCJIT1 loader checks magic/version/helper count/sizes/counts/fixups; crafted-cache hardening remains to use overflow-safe 64-bit arithmetic and alignment checks for every header offset. |
| INFO | `icache.future` | x86-64 only; architecture-specific icache sync required before enabling another ISA. |
| PASS | `maps.compile` |  |
| FAIL | `maps.anonymous-rx-appears` |  |
| FAIL | `maps.values-correct` | v1=nil v2=nil |
| FAIL | `maps.no-RWX-mapping` | rwx=nil,nil,nil |
| FAIL | `maps.released-after-GC` | after=nil after_gc=nil |
| PASS | `perm.compile` |  |
| FAIL | `cache.world-writable-refused` | rc=134 out="load\9true\9true\9true" err="================================================================= ==4613==ERROR: AddressSanitizer: heap-use-after-free on address 0x7c9e3b7e0060 at pc 0x560fba9" |
| FAIL | `cache.symlink-not-laundered` | rc=134 out="load\9true\9true\9true" err="================================================================= ==4640==ERROR: AddressSanitizer: heap-use-after-free on address 0x7cdb01de0060 at pc 0x561be52" |
| FAIL | `fastlib.insecure-dir-not-used` | rc=134 fastlib_files=0 out="load\9false\9false\9false" err="================================================================= ==4675==ERROR: AddressSanitizer: heap-use-after-free on address 0x7c1d555e03e0 at pc 0x557a35d" |
| FAIL | `cache.corrupt-rejected-rebuilt` | rc=0/134 output_match=false repaired=true |
| PASS | `strict.compile` |  |
| PASS | `strict.dynamic-refused` | strict-load	true	true\|strict-dump	false	true\| |
| PASS | `strict.no-JIT-artifacts` | no LNCJIT1/fastlib/jit-install markers in strict executable |
