# Q13 remediation candidate ABI contract

- Root: `/home/runner/work/TermLib/TermLib/quality/.work/luanc`
- DYNABI: `luanc-dynamic-6`
- Runtime signature: `e6489cbde9343099`
- Header signature: `14a3c3488b6d6ac6`
- Result: **36 checks, 34 pass, 0 fail, 2 notes**

| Status | Check | Detail |
| --- | --- | --- |
| PASS | emit.lua declares expected ABI | line 15: luanc-dynamic-6 |
| PASS | luanc_rt.c declares expected ABI | line 2959: luanc-dynamic-6 |
| PASS | emit and runtime ABI agree | luanc-dynamic-6 vs luanc-dynamic-6 |
| PASS | signature computation succeeds | e6489cbde9343099 / 14a3c3488b6d6ac6 |
| PASS | runtime signature matches pin | e6489cbde9343099 expected e6489cbde9343099 |
| PASS | header signature matches pin | 14a3c3488b6d6ac6 expected 14a3c3488b6d6ac6 |
| PASS | differs from Q12 previous signature | current e6489cbde9343099/14a3c3488b6d6ac6; previous =a709aa68cb8224ec/=a92937fb809c3c75 |
| PASS | differs from Q11 integrated signature | current e6489cbde9343099/14a3c3488b6d6ac6 |
| PASS | backend module present: x64/init.lua | 237 bytes |
| PASS | backend module present: x64/asm.lua | 16883 bytes |
| PASS | backend module present: x64/emit.lua | 42274 bytes |
| PASS | backend module present: x64/fastlib.lua | 6704 bytes |
| PASS | backend module present: x64/undump.lua | 36860 bytes |
| PASS | backend module present: arm64/init.lua | 237 bytes |
| PASS | backend module present: arm64/asm.lua | 11486 bytes |
| PASS | backend module present: arm64/emit.lua | 34335 bytes |
| PASS | backend module present: arm64/fastlib.lua | 6706 bytes |
| PASS | runtime declares LNCJIT1 container |  |
| PASS | runtime rejects blob versions other than 3 | LNCJIT1 v3 parser |
| PASS | runtime validates 72-byte descriptors | entry descriptor boundary check |
| PASS | runtime covers x86-64 and AArch64 JIT guards | LNC_JIT defined for both archs |
| PASS | runtime has both architecture identities | x64/arm64 fastlib keys |
| PASS | x64 emitter emits LNCJIT1 blobs |  |
| PASS | arm64 emitter emits LNCJIT1 blobs |  |
| PASS | arm64 emitter computes metadata descriptors |  |
| PASS | runtime maps final executable memory R+X only |  |
| PASS | runtime has no PROT_WRITE|PROT_EXEC combination |  |
| PASS | AArch64 instruction cache synchronization present |  |
| PASS | chunk cache default budget is 16 MiB |  |
| PASS | budget zero disables persistent chunk caching |  |
| PASS | format dispatch present in fast compiler |  |
| PASS | runtime supports LUANC_JIT fallback switch |  |
| PASS | sanitizer function check confined to JIT call wrapper | no_sanitize("function") wrapper around indirect JIT entry |
| PASS | single no_sanitize annotation in runtime source | 1 occurrence(s) |
| INFO | sanitizer.coverage-caveat | internal fastlib build strips LUANC_CFLAGS for its own translation unit; host runtime/helpers and JIT harness remain sanitized; documented for Q13 |
| INFO | static.close-state-head-read | source review notes lnc_jit_closestate still evaluates head->kind after the free loop; security acceptance depends on Q13 sanitizer execution, not this note |
