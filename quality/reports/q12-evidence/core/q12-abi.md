# Q12 standalone compiler ABI contract

- Root: `/home/runner/work/TermLib/TermLib/quality/.work/luanc`
- DYNABI: `luanc-dynamic-6`
- Runtime signature: `a709aa68cb8224ec`
- Header signature: `a92937fb809c3c75`

| Check | Result | Detail |
| --- | --- | --- |
| emit.lua declares expected ABI | PASS | line 15: luanc-dynamic-6 |
| luanc_rt.c declares expected ABI | PASS | line 2946: luanc-dynamic-6 |
| emit and runtime ABI agree | PASS | luanc-dynamic-6 vs luanc-dynamic-6 |
| signature computation succeeds | PASS | a709aa68cb8224ec / a92937fb809c3c75 |
| runtime signature matches pin | PASS | a709aa68cb8224ec expected a709aa68cb8224ec |
| header signature matches pin | PASS | a92937fb809c3c75 expected a92937fb809c3c75 |
| differs from previous G12.6 standalone signature | PASS | current a709aa68cb8224ec/a92937fb809c3c75; previous =f68ff7301de03aae/=b9d2b8cb53836bab |
| differs from Q11 integrated signature | PASS | current a709aa68cb8224ec/a92937fb809c3c75 |
| direct x86-64 backend module present: init.lua | PASS | 237 bytes |
| direct x86-64 backend module present: asm.lua | PASS | 9936 bytes |
| direct x86-64 backend module present: emit.lua | PASS | 31334 bytes |
| direct x86-64 backend module present: fastlib.lua | PASS | 5775 bytes |
| direct x86-64 backend module present: undump.lua | PASS | 36681 bytes |
| runtime declares LNCJIT1 blob format | PASS |  |
| runtime maps executable memory with mprotect | PASS |  |
| runtime final mprotect is R+X (no RWX request) | PASS | PROT_READ \| PROT_EXEC |
| fast compiler dispatches load/dump/undump | PASS |  |
| runtime supports LUANC_JIT fallback switch | PASS |  |
| dump declarations present in runtime header | PASS |  |

Result: **PASS** (19 pass, 0 fail)
