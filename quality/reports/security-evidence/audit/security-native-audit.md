# Native artifact audit

- Pins: product `e56c1ec`, LuaNC `007d5f4`; gcc/clang as available on the host
- Result: **17 checks, 17 pass, 0 fail, 0 skip**

| Status | Check | Detail |
| --- | --- | --- |
| PASS | `strict.compile` | /home/runner/work/TermLib/TermLib/quality/.work/tmp/native-audit-557cb7e85c40-1/build/prog.O1.strict |
| PASS | `strict.output` | rc=0 out="sum=6\9hello, quality\ " |
| PASS | `strict.empty.env` | rc=0 out="sum=6\9hello, quality\ " |
| PASS | `deps.no.liblua` |  linux-vdso.so.1 (0x00007f5f99780000) libm.so.6 => /usr/lib/x86_64-linux-gnu/libm.so.6 (0x00007f5f9965d000) libc.so.6 => /usr/lib/x86_64-linux-gnu/libc.so.6 (0x |
| PASS | `deps.libc` |  |
| PASS | `symbols.no.lua.vm` |  |
| PASS | `artifact.no.bytecode` | no \27Lua signature |
| PASS | `artifact.no.source` | code text not embedded |
| PASS | `emit.c.direct` | rc=0 bytes=5325 direct=true out="" err="" |
| PASS | `runtime.no.child.exec` | execve count=1 |
| PASS | `cc.gcc` | sum=6	hello, quality  |
| PASS | `cc.clang` | sum=6	hello, quality  |
| PASS | `strict.dynamic.load` | rc=0 out="strict-nil\ " |
| PASS | `dynamic.load` | rc=0 out="loaded\00942" err="" |
| PASS | `dynamic.needs.compiler` | rc=0 out="strict-nil" err="" |
| PASS | `dynamic.has.dlopen` | dlopen referenced |
| PASS | `strict.no.dlopen` | dlopen not referenced |
