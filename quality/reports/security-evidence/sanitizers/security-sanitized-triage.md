# Sanitizer triage: Native Dynamic direct JIT vs C fallback

- Pins: product `e56c1ec`, LuaNC `007d5f4`
- Compiler: `clang`; `LUANC_CFLAGS=-fsanitize=address,undefined -fno-omit-frame-pointer -g -O0`
- Result: **9 checks, 6 pass, 3 fail**

| Status | Check | Detail |
| --- | --- | --- |
| PASS | `env.sanitizer-flags` | CC=clang LUANC_CFLAGS=-fsanitize=address,undefined -fno-omit-frame-pointer -g -O0 |
| PASS | `jit-sanitized.compile` | /home/runner/work/TermLib/TermLib/quality/.work/tmp/sanitizer-triage-561d3c617900-1/build/triage_host.O1.dynamic |
| FAIL | `jit-sanitized.expected-output` | rc=134 match=false out="step1\0091\0091 \| " err="AddressSanitizer:DEADLYSIGNAL \| ================================================================= \| ==4903==ERROR: AddressSanitizer: SEGV on unknown address 0x7f1e4a654ff8 (pc 0x5581069e535f bp 0x7ffda71f2910 sp 0x7ffda71f1ea0 T0) \| ==4903==The si |
| PASS | `fallback-sanitized.compile` | /home/runner/work/TermLib/TermLib/quality/.work/tmp/sanitizer-triage-561d3c617900-1/build/triage_host.O1.dynamic |
| FAIL | `fallback-sanitized.expected-output` | rc=134 match=true out="step1\0091\0091 \| step2\9function \| step3\0091\0092 \| step4\00942 \| " err="================================================================= \| ==5023==ERROR: AddressSanitizer: heap-use-after-free on address 0x7ca02ede0bc0 at pc 0x563994d1661e bp 0x7ffd1f00d000 sp 0x7ffd1f |
| PASS | `control-unsanitized.compile` | /home/runner/work/TermLib/TermLib/quality/.work/tmp/sanitizer-triage-561d3c617900-1/build/triage_host.O1.dynamic |
| PASS | `control-unsanitized.expected-output` | rc=0 match=true out="step1\0091\0091 \| step2\9function \| step3\0091\0092 \| step4\00942 \| " err="" |
| PASS | `perm-sanitized.compile` | /home/runner/work/TermLib/TermLib/quality/.work/tmp/sanitizer-triage-561d3c617900-1/build/triage_perm_host.O1.dynamic |
| FAIL | `perm-sanitized.expected-output` | rc=134 match=true out="load\9true\9true \| " err="================================================================= \| ==5269==ERROR: AddressSanitizer: heap-use-after-free on address 0x7c3ab1de0220 at pc 0x560499fe661e bp 0x7ffd87a628c0 sp 0x7ffd87a628b8 \| READ of size 4 at 0x7c3ab1de0220 thread T0 |
