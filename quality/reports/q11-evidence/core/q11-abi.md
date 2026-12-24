# Q11 ABI contract check

- Product root: `/home/runner/work/TermLib/TermLib/quality/.work/product`
- DYNABI: `luanc-dynamic-6` (emit line 12, runtime line 2940)
- Integrated runtime signature: `e15efcb726b4e995`
- Integrated header signature: `ce4f032c1d64eb6c`
- Interop SDK ABI version: `1`

| Check | Result | Detail |
| --- | --- | --- |
| emit.lua declares the expected ABI | PASS | line 12: luanc-dynamic-6 |
| luanc_rt.c declares the expected ABI | PASS | line 2940: luanc-dynamic-6 |
| emit and runtime ABI strings agree | PASS | luanc-dynamic-6 vs luanc-dynamic-6 |
| integrated runtime signature matches the pin | PASS | e15efcb726b4e995 expected e15efcb726b4e995 |
| integrated header signature matches the pin | PASS | ce4f032c1d64eb6c expected ce4f032c1d64eb6c |
| integrated tree differs from standalone LuaNC 9ba5959 signatures | PASS | integrated e15efcb726b4e995/ce4f032c1d64eb6c |
| Interop AOT registry uses the compiler DYNABI contract | PASS | love_aot.lua references emit.DYNABI |
| LuaNC CLI version path prints the same ABI contract | PASS | cli.lua references emit.DYNABI |
| Interop SDK declares a stable ABI version | PASS | LNC_ABI_VERSION=1 at line 27 |

Result: **PASS**
