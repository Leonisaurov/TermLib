# Independent direct-backend performance methodology

- Pins: product `133a110`, candidate LuaNC `b9ef892`, previous LuaNC `007d5f4`
- Host: Intel(R) Xeon(R) 6975P-C; Linux 7.0.0-1021-aws x86_64 GNU/Linux; samples=3; same runner for all engines; output validated against PUC before timing
- Conditions are separate: startup, compile, warm execution, end-to-end, GC normal vs GCSTRESS=50, dynamic cold vs warm cache.
- No arbitrary acceptance thresholds are applied here; medians/min/max are evidence, not a verdict.

## Compile latency / peak RSS / real code size (strict compile workload)

| Tree | Workload | rc | Seconds | Peak RSS KB | Executable bytes |
| --- | --- | ---: | ---: | ---: | ---: |
| prev | startup | 0 | 2.870 | 77348 | 205912 |
| cand | startup | 0 | 1.660 | 77456 | 205952 |
| prev | fib | 0 | 0.090 | 31264 | 206040 |
| cand | fib | 0 | 0.090 | 31124 | 206080 |
| prev | tables | 0 | 0.080 | 30140 | 205912 |
| cand | tables | 0 | 0.080 | 30000 | 205952 |
| prev | strings | 0 | 0.080 | 29828 | 205912 |
| cand | strings | 0 | 0.080 | 29856 | 205952 |
| prev | gc | 0 | 0.070 | 29180 | 205912 |
| cand | gc | 0 | 0.070 | 29048 | 205952 |
| prev | compile_workload | 0 | 0.110 | 31848 | 214544 |
| cand | compile_workload | 0 | 0.110 | 31996 | 214592 |

## Warm execution (median ms, min–max; peak RSS KB)

| Workload | Engine | Valid | Median ms | Min–Max ms | Peak RSS KB |
| --- | --- | --- | ---: | --- | ---: |
| startup | puc | true | 0.0 | 0.0–0.0 | 7616 |
| startup | luajit | true | 0.0 | 0.0–0.0 | 7704 |
| startup | luanc_prev | true | 0.0 | 0.0–0.0 | 7812 |
| startup | luanc_cand | true | 0.0 | 0.0–0.0 | 7592 |
| fib | puc | true | 0.0 | 0.0–0.0 | 7664 |
| fib | luajit | true | 0.0 | 0.0–0.0 | 7728 |
| fib | luanc_prev | true | 0.0 | 0.0–0.0 | 7784 |
| fib | luanc_cand | true | 0.0 | 0.0–0.0 | 7660 |
| tables | puc | true | 0.0 | 0.0–0.0 | 7608 |
| tables | luajit | true | 0.0 | 0.0–0.0 | 7572 |
| tables | luanc_prev | true | 0.0 | 0.0–0.0 | 7692 |
| tables | luanc_cand | true | 0.0 | 0.0–0.0 | 7616 |
| strings | puc | true | 0.0 | 0.0–0.0 | 7848 |
| strings | luajit | true | 0.0 | 0.0–0.0 | 7672 |
| strings | luanc_prev | true | 0.0 | 0.0–0.0 | 7596 |
| strings | luanc_cand | true | 0.0 | 0.0–0.0 | 7592 |
| gc | puc | true | 0.0 | 0.0–0.0 | 8124 |
| gc | luajit | true | 0.0 | 0.0–0.0 | 7696 |
| gc | luanc_prev | true | 0.0 | 0.0–0.0 | 8868 |
| gc | luanc_cand | true | 0.0 | 0.0–0.0 | 8848 |

## End-to-end (compile + first run, median ms)

| Tree | Workload | Median ms | Min–Max |
| --- | --- | ---: | --- |
| prev | fib | 40.0 | 40.0–40.0 |
| cand | fib | 40.0 | 40.0–40.0 |

## GC workload: normal vs LUANC_GCSTRESS=50

| Engine | Valid | Median ms | Min–Max | Peak RSS KB |
| --- | --- | ---: | --- | ---: |
| puc | true | 0.0 | 0.0–0.0 | 8152 |
| luajit | true | 0.0 | 0.0–0.0 | 7628 |
| luanc_prev | true | 0.0 | 0.0–0.0 | 8884 |
| luanc_prev_gcstress50 | true | 280.0 | 280.0–300.0 | 9024 |
| luanc_cand | true | 0.0 | 0.0–10.0 | 8844 |
| luanc_cand_gcstress50 | true | 290.0 | 280.0–300.0 | 8960 |

## Dynamic runtime chunks (N unique + N warm loads)

| Tree | Cold valid | Cold s | Cold RSS KB | Warm valid | Warm s | Warm RSS KB | Cache files cold→warm | Cache bytes cold→warm | Derived cold ms/chunk |
| --- | --- | ---: | ---: | --- | ---: | ---: | --- | --- | ---: |
| prev | true | 18.670 | 228396 | true | 0.000 | 7612 | 24→24 | 16287→16287 | 1555.83 |
| cand | true | 37.200 | 267876 | true | 0.000 | 7528 | 24→24 | 16959→16959 | 3100.00 |

Validity: compile=true, execution=true, dynamic=true
