# QA-003 / QA-035 / QA-036 independent stress probes

- Pins: product `133a110`, LuaNC `b9ef892`
- Options: repeats=5, rounds=500
- Result: **14 checks, 13 pass, 1 fail**

| Status | Check | Detail |
| --- | --- | --- |
| PASS | `qa003.compile.O0` | qa003_stress.O0.strict |
| PASS | `qa003.compile.O1` | qa003_stress.O1.strict |
| PASS | `qa003.compile.O2` | qa003_stress.O2.strict |
| PASS | `qa003.stress-matches-puc` | 18 runs, 0 failures |
| PASS | `qa003.not-closed-without-zero-rate-proof` | clean stress is evidence, not closure; QA-003 remains listed until cause/zero-rate proof |
| PASS | `qa035.coroutine-strict.compile` | strict executable |
| PASS | `qa035.coroutine-strict.no-crash-or-hang` | 15 runs, 0 failures |
| PASS | `qa035.coroutine-strict.not-closed-without-cause` | intermittent historical finding; clean repetition does not close it |
| PASS | `qa035.coroutine-dynamic.compile` | dynamic executable |
| PASS | `qa035.coroutine-dynamic.no-crash-or-hang` | 15 runs, 0 failures |
| PASS | `qa035.coroutine-dynamic.not-closed-without-cause` | intermittent historical finding; clean repetition does not close it |
| PASS | `qa036.calls-dynamic.compile` | dynamic executable |
| FAIL | `qa036.calls-dynamic.no-crash-or-hang` | 15 runs, 11 failures: run=1 gc=0 rc=124 out_tail="testing functions and calls\ +\ +\ testing tail calls\ " err_tail="" \| run=1 gc=1 rc=124 out_tail="testing functions and calls\ +\ +\ testing tail calls\ " err_tail="" \| run=1 gc=50 rc=124 out_tail="testing f |
| PASS | `qa036.calls-dynamic.not-closed-without-cause` | intermittent historical finding; clean repetition does not close it |
