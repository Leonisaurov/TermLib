# Sanitizer triage: Native Dynamic direct JIT vs C fallback

- Pins: product `e56c1ec`, LuaNC `007d5f4`
- Compiler: `clang`; `LUANC_CFLAGS=-fsanitize=address,undefined -fno-omit-frame-pointer -g -O0`
- Result: **9 checks, 6 pass, 3 fail**

| Status | Check | Detail |
| --- | --- | --- |
| PASS | `env.sanitizer-flags` | CC=clang LUANC_CFLAGS=-fsanitize=address,undefined -fno-omit-frame-pointer -g -O0 |
| PASS | `jit-sanitized.compile` | /home/runner/work/TermLib/TermLib/quality/.work/tmp/sanitizer-triage-556d3beb7900-1/build/triage_host.O1.dynamic |
| FAIL | `jit-sanitized.expected-output` | rc=134 match=false out="step1\0091\0091 \| " err="AddressSanitizer:DEADLYSIGNAL \| ================================================================= \| ==5589==ERROR: AddressSanitizer: SEGV on unknown address 0x7f6cb50d9ff8 (pc 0x55a83e1d135f bp 0x7ffdf93155b0 sp 0x7ffdf9314b40 T0) \| ==5589==The si |
| PASS | `fallback-sanitized.compile` | /home/runner/work/TermLib/TermLib/quality/.work/tmp/sanitizer-triage-556d3beb7900-1/build/triage_host.O1.dynamic |
| FAIL | `fallback-sanitized.expected-output` | rc=134 match=true out="step1\0091\0091 \| step2\9function \| step3\0091\0092 \| step4\00942 \| " err="================================================================= \| ==5712==ERROR: AddressSanitizer: heap-use-after-free on address 0x7bf789fe0bc0 at pc 0x562e1890561e bp 0x7fff14b616c0 sp 0x7fff14 |
| PASS | `control-unsanitized.compile` | /home/runner/work/TermLib/TermLib/quality/.work/tmp/sanitizer-triage-556d3beb7900-1/build/triage_host.O1.dynamic |
| PASS | `control-unsanitized.expected-output` | rc=0 match=true out="step1\0091\0091 \| step2\9function \| step3\0091\0092 \| step4\00942 \| " err="" |
| PASS | `perm-sanitized.compile` | /home/runner/work/TermLib/TermLib/quality/.work/tmp/sanitizer-triage-556d3beb7900-1/build/triage_perm_host.O1.dynamic |
| FAIL | `perm-sanitized.expected-output` | rc=134 match=true out="load\9true\9true \| " err="================================================================= \| ==5958==ERROR: AddressSanitizer: heap-use-after-free on address 0x7c803afe0220 at pc 0x564b0397661e bp 0x7ffc97c84540 sp 0x7ffc97c84538 \| READ of size 4 at 0x7c803afe0220 thread T0 |
