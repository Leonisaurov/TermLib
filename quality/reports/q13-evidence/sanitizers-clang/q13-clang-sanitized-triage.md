# Q13 sanitizer triage: direct JIT, fallback, lifecycle, control

- Pins: product `133a110`, LuaNC `b9ef892`
- Compiler: `clang`; `LUANC_CFLAGS=-fsanitize=address,undefined -fno-omit-frame-pointer -g -O0`
- Result: **15 checks, 14 pass, 1 fail**

| Status | Check | Detail |
| --- | --- | --- |
| PASS | `env.sanitizer-flags` | CC=clang LUANC_CFLAGS=-fsanitize=address,undefined -fno-omit-frame-pointer -g -O0 |
| PASS | `direct-jit.compile` | /home/runner/work/TermLib/TermLib/quality/.work/tmp/q13-sanitizer-triage-55db30ebea70-1/build/triage_host.O1.dynamic |
| PASS | `direct-jit.expected-output-no-sanitizer` | rc=0 match=true sanitizer=nil out="step1\0091\0091 \| step2\9function \| step3\0091\0092 \| step4\00942 \| " err="" |
| PASS | `fallback.compile` | /home/runner/work/TermLib/TermLib/quality/.work/tmp/q13-sanitizer-triage-55db30ebea70-1/build/triage_host.O1.dynamic |
| PASS | `fallback.expected-output-no-sanitizer` | rc=0 match=true sanitizer=nil out="step1\0091\0091 \| step2\9function \| step3\0091\0092 \| step4\00942 \| " err="" |
| PASS | `cache-refusal.compile` | /home/runner/work/TermLib/TermLib/quality/.work/tmp/q13-sanitizer-triage-55db30ebea70-1/build/triage_perm_host.O1.dynamic |
| FAIL | `cache-refusal.expected-output-no-sanitizer` | rc=134 match=true sanitizer=AddressSanitizer out="load\9true\9true \| " err="================================================================= \| ==6246==ERROR: AddressSanitizer: heap-use-after-free on address 0x7c0c6dbe0150 at pc 0x562e388d762e bp 0x7ffddb0641a0 sp 0x7ffddb064198 \| READ of size 4 at 0x7c0c6dbe0150 th |
| PASS | `budget-zero.compile` | /home/runner/work/TermLib/TermLib/quality/.work/tmp/q13-sanitizer-triage-55db30ebea70-1/build/triage_memory_only.O1.dynamic |
| PASS | `budget-zero.expected-output-no-sanitizer` | rc=0 match=true sanitizer=nil out="memory-only\00940\0093\00943 \| " err="" |
| PASS | `lifecycle-gcstress.compile` | /home/runner/work/TermLib/TermLib/quality/.work/tmp/q13-sanitizer-triage-55db30ebea70-1/build/triage_lifecycle.O1.dynamic |
| PASS | `lifecycle-gcstress.expected-output-no-sanitizer` | rc=0 match=true sanitizer=nil out="lifecycle\00940400 \| " err="" |
| PASS | `binary-roundtrip.compile` | /home/runner/work/TermLib/TermLib/quality/.work/tmp/q13-sanitizer-triage-55db30ebea70-1/build/triage_binary.O1.dynamic |
| PASS | `binary-roundtrip.expected-output-no-sanitizer` | rc=0 match=true sanitizer=nil out="binary\00942 \| " err="" |
| PASS | `control.compile` | /home/runner/work/TermLib/TermLib/quality/.work/tmp/q13-sanitizer-triage-55db30ebea70-1/build/triage_host.O1.dynamic |
| PASS | `control.unsanitized-expected-output` | rc=0 match=true out="step1\0091\0091 \| step2\9function \| step3\0091\0092 \| step4\00942 \| " err="" |
