# Independent direct x86-64 backend verification

- Pins: product `e56c1ec`, LuaNC `007d5f4`
- Result: **33 checks, 20 pass, 13 fail, 1 notes**

| Status | Check | Detail |
| --- | --- | --- |
| PASS | `build.native-cli` | rc=0 seconds=31 built |
| PASS | `puc-fixture.dumped` | rc=0 bytes=237 |
| PASS | `semantic.puc-reference` | rc=0 bytes=339  |
| PASS | `semantic.dynamic-compile` | /home/runner/work/TermLib/TermLib/quality/.work/tmp/direct-backend-560ac8941ee0-1/build/semantic_host.O1.dynamic |
| FAIL | `direct.semantic-output` | rc=134 match=false AddressSanitizer:DEADLYSIGNAL ================================================================= ==4472==ERROR: AddressSanitizer: SEGV on unknown address 0x7f2931a75ff8 (pc 0x5628e90fc35f bp 0x7ffcb742 |
| PASS | `direct.one-fastlib-build` | compiler invocations=1 (expected 1 for fastlib only) |
| PASS | `direct.cache-all-LNCJIT1` | LNCJIT1=2 ELF=0 other=0 hashes=2 |
| PASS | `direct.cache-hashes-present` | hashes=2 blobs=2 |
| FAIL | `direct.warm-zero-invocations` | rc=134 invocations=1->1 |
| FAIL | `direct.strace-no-child-exec` | rc=134 execve=2 |
| PASS | `direct.strace-rx-mprotect` | PROT_READ\|PROT_EXEC observed |
| PASS | `maps.compile` |  |
| FAIL | `maps.anonymous-rx-appears` |  |
| FAIL | `maps.no-rwx-ever` | rwx=nil,nil,nil |
| FAIL | `maps.rx-released-after-gc` | after=nil after_gc=nil |
| FAIL | `maps.executed-value` | nil |
| PASS | `fallback.compile` |  |
| FAIL | `fallback.output-matches-puc` | rc=134 out="fallback\00942\00942" err="================================================================= ==4789==ERROR: AddressSanitizer: heap-use-after-free on address 0x7c025b7e0840 at pc 0x558a1d4" |
| PASS | `fallback.uses-ELF-fallback` | ELF=2 LNCJIT1=0 invocations=2 |
| FAIL | `fallback.warm-reuses-cache` | rc=134 invocations=2 |
| FAIL | `fallback.direct-vs-c-fallback` | rc=134 blobs=2 invocations=1 |
| PASS | `cache.corrupt-rejected-rebuilt` | rc=0 restored=true invocations=1->1 |
| PASS | `cache.missing-hash-rebuilt` | rc=0 restored=true |
| FAIL | `cache.flag-invalidation` | rc=134 blobs 2->4 invocations=1->1 |
| FAIL | `cache.compiler-identity-invalidation` | rc=134 invocations=1->2 |
| PASS | `strict.compile` |  |
| PASS | `strict.boundary-contract` | rc=0 out="load\9true\9true\|loadfile\9true\9true\|dofile\9false\9true\|dump\9false\9true\|staticliteral\9true\|" |
| PASS | `strict.no-JIT-markers` | no LNCJIT1/fastlib markers in strict artifact |
| PASS | `strict.deps.no-liblua` |  linux-vdso.so.1 (0x00007fac202fc000) libm.so.6 => /usr/lib/x86_64-linux-gnu/libm.so.6 (0x00007fac1f51e000) libresolv.so.2 => /usr/lib/x86_6 |
| FAIL | `strict.no-dlopen-or-puc-VM` | dlopen,dlopen |
| PASS | `separate.generate-units` | rc=0  |
| PASS | `separate.build` | /home/runner/work/TermLib/TermLib/quality/.work/tmp/direct-backend-560ac8941ee0-1/multistate/unit1.c:54:17: warning: assigning to 'const char **' from 'const char *const[1]' discards qualifiers [-Wincompatible-pointer-ty |
| PASS | `separate.run` | rc=0 out="multistate program ok alpha-beta-gamma " err="" |
| INFO | `multi-state-integration-only` | 007d5f4 has no lnc_aot_pool/lnc_aot_run API; two-state sharing/isolation is an integration 79b4cc0 feature and is not claimed by Q12 standalone evidence |
