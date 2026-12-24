# Independent direct x86-64 backend verification

- Pins: product `133a110`, LuaNC `b9ef892`
- Result: **33 checks, 33 pass, 0 fail, 1 notes**

| Status | Check | Detail |
| --- | --- | --- |
| PASS | `build.native-cli` | rc=0 seconds=20 built |
| PASS | `puc-fixture.dumped` | rc=0 bytes=237 |
| PASS | `semantic.puc-reference` | rc=0 bytes=339  |
| PASS | `semantic.dynamic-compile` | /home/runner/work/TermLib/TermLib/quality/.work/tmp/direct-backend-55b58ee2eee0-1/build/semantic_host.O1.dynamic |
| PASS | `direct.semantic-output` | rc=0 match=true  |
| PASS | `direct.one-fastlib-build` | compiler invocations=1 (expected 1 for fastlib only) |
| PASS | `direct.cache-all-LNCJIT1` | LNCJIT1=15 ELF=0 other=0 hashes=15 |
| PASS | `direct.cache-hashes-present` | hashes=15 blobs=15 |
| PASS | `direct.warm-zero-invocations` | rc=0 invocations=1->1 |
| PASS | `direct.strace-no-child-exec` | rc=0 execve=1 |
| PASS | `direct.strace-rx-mprotect` | PROT_READ\|PROT_EXEC observed |
| PASS | `maps.compile` |  |
| PASS | `maps.anonymous-rx-appears` | maps before=0 after=1 after_gc=0 rwx=0,0,0 value=42 |
| PASS | `maps.no-rwx-ever` | rwx=0,0,0 |
| PASS | `maps.rx-released-after-gc` | after=1 after_gc=0 |
| PASS | `maps.executed-value` | 42 |
| PASS | `fallback.compile` |  |
| PASS | `fallback.output-matches-puc` | rc=0 out="fallback\00942\00942" err="" |
| PASS | `fallback.uses-ELF-fallback` | ELF=2 LNCJIT1=0 invocations=2 |
| PASS | `fallback.warm-reuses-cache` | rc=0 invocations=2 |
| PASS | `fallback.direct-vs-c-fallback` | rc=0 blobs=2 invocations=1 |
| PASS | `cache.corrupt-rejected-rebuilt` | rc=0 restored=true invocations=1->1 |
| PASS | `cache.missing-hash-rebuilt` | rc=0 restored=true |
| PASS | `cache.flag-invalidation` | rc=0 blobs 2->4 invocations=1->1 |
| PASS | `cache.compiler-identity-invalidation` | rc=0 invocations=1->2 |
| PASS | `strict.compile` |  |
| PASS | `strict.boundary-contract` | rc=0 out="load\9true\9true\|loadfile\9true\9true\|dofile\9false\9true\|dump\9false\9true\|staticliteral\9true\|" |
| PASS | `strict.no-JIT-markers` | no LNCJIT1/fastlib markers in strict artifact |
| PASS | `strict.deps.no-liblua` |  linux-vdso.so.1 (0x00007f854afad000) libm.so.6 => /usr/lib/x86_64-linux-gnu/libm.so.6 (0x00007f854ae87000) libc.so.6 => /usr/lib/x86_64-lin |
| PASS | `strict.no-dlopen-or-puc-VM` |  |
| PASS | `separate.generate-units` | rc=0  |
| PASS | `separate.build` | /home/runner/work/TermLib/TermLib/quality/.work/tmp/direct-backend-55b58ee2eee0-1/multistate/unit1.c: In function ‘lnc_fn1’: /home/runner/work/TermLib/TermLib/quality/.work/tmp/direct-backend-55b58ee2eee0-1/multistat |
| PASS | `separate.run` | rc=0 out="multistate program ok alpha-beta-gamma " err="" |
| INFO | `multi-state-integration-only` | 007d5f4 has no lnc_aot_pool/lnc_aot_run API; two-state sharing/isolation is an integration 79b4cc0 feature and is not claimed by Q12 standalone evidence |
