# Independent performance methodology (Q12)

Purpose: compare the direct x86-64 backend candidate (`007d5f4`) with PUC Lua
5.4, LuaJIT where comparable, and the previous LuaNC G12.6 C backend
(`0fec9bd`) without confusing compilation speed with execution speed or
introducing arbitrary acceptance thresholds into the conformance contract.

Executable: `quality/perf/backend.lua` (runs only in GitHub Actions under
`profile=q12`, job `Q12 performance methodology`). It materializes exact pins
from `quality/pins/q12.pin` (`LUANC_REF`, `PREV_LUANC_REF`) and reports
medians/min/max per condition from one runner.

## Workloads and separation of conditions

| Category | What is measured | Notes |
| --- | --- | --- |
| Startup latency | `print(0)` execution time for PUC, LuaJIT, previous strict executable, candidate strict executable | Process launch + minimal script; median/min/max over samples after warm-up |
| Compilation latency | LuaNC CLI `compile -O1` on a fixed arithmetic/table/closure workload (`compile_workload`) for previous vs candidate | GNU `time` wall seconds, peak RSS and generated executable bytes; not compared to interpreted runs |
| Warm execution | Prebuilt strict executables (and PUC/LuaJIT source) on `fib`, `tables`, `strings`, `gc` workloads | Output checked against PUC before timing; mismatch excluded, never averaged |
| End-to-end | Compile + first run of `fib` for previous vs candidate LuaNC strict | Includes compile plus execution; contrasted with warm execution only, not mixed into it |
| Peak memory | Peak RSS from `/usr/bin/time` during compile and execution conditions | Per condition; not a single conflated number |
| Generated code size | Executable bytes for each strict compile; dynamic cache bytes/files for runtime chunks | Storage vs code size reported separately |
| GC behavior | `gc` workload normal vs `LUANC_GCSTRESS=50` for both LuaNC trees; PUC/LuaJIT normal as context | Shows GC stress cost; not compared as an equivalence requirement |
| Dynamic runtime chunks | `N=12` unique `load()` chunks plus a warm reload pass for previous (C-toolchain path) and candidate (in-process LNCJIT1 path) | Cold/warm process wall time, peak RSS, chunk cache files/bytes, derived cold ms/chunk; native CLI built once per tree; both outputs validated against PUC |

## Rules

- Same runner for all engines within a run; host CPU/OS, sample count, warm-up
  count and pins are recorded in JSON/Markdown.
- A timing is accepted only when the program's exit code and stdout match the
  PUC reference; mismatches are reported as invalid and excluded, never
  averaged.
- Medians and min–max ranges are reported; variability is visible rather than
  hidden. No arbitrary latency/size threshold is used as a gate.
- Cold and warm cache conditions, static and dynamic paths, and compile vs
  execution phases are always reported separately.
- Dynamic cold per-chunk cost is derived as `(cold_s - warm_s) * 1000 / N`
  (end-to-end, including publication/GC/test work), and is labelled as
  derived — not as a pure compiler stage measurement.
- This methodology is evidence for the focused Q12 evaluation; it does not
  alter Q9/Q11 performance claims or acceptance criteria.

Results are recorded in the Q12 report and in the `q12-perf` CI artifact.
