# Independent direct-backend performance methodology

- Pins: product `e56c1ec`, candidate LuaNC `007d5f4`, previous LuaNC `0fec9bd`
- Host: AMD EPYC 9V45 96-Core Processor; Linux 7.0.0-1024-azure x86_64 GNU/Linux; samples=3; same runner for all engines; output validated against PUC before timing
- Conditions are separate: startup, compile, warm execution, end-to-end, GC normal vs GCSTRESS=50, dynamic cold vs warm cache.
- No arbitrary acceptance thresholds are applied here; medians/min/max are evidence, not a verdict.

## Compile latency / peak RSS / real code size (strict compile workload)

| Tree | Workload | rc | Seconds | Peak RSS KB | Executable bytes |
| --- | --- | ---: | ---: | ---: | ---: |
| prev | startup | 0 | 3.110 | 76192 | 201680 |
| cand | startup | 0 | 1.560 | 77580 | 205912 |
| prev | fib | 0 | 0.080 | 31280 | 205904 |
| cand | fib | 0 | 0.080 | 31296 | 206040 |
| prev | tables | 0 | 0.070 | 30260 | 205776 |
| cand | tables | 0 | 0.070 | 30068 | 205912 |
| prev | strings | 0 | 0.070 | 29904 | 205776 |
| cand | strings | 0 | 0.070 | 29876 | 205912 |
| prev | gc | 0 | 0.070 | 29080 | 201680 |
| cand | gc | 0 | 0.070 | 29096 | 205912 |
| prev | compile_workload | 0 | 0.100 | 31932 | 214408 |
| cand | compile_workload | 0 | 0.100 | 31988 | 214544 |

## Warm execution (median ms, min–max; peak RSS KB)

| Workload | Engine | Valid | Median ms | Min–Max ms | Peak RSS KB |
| --- | --- | --- | ---: | --- | ---: |
| startup | puc | true | 0.0 | 0.0–0.0 | 7740 |
| startup | luajit | true | 0.0 | 0.0–0.0 | 7772 |
| startup | luanc_prev | true | 0.0 | 0.0–0.0 | 7796 |
| startup | luanc_cand | true | 0.0 | 0.0–0.0 | 7716 |
| fib | puc | true | 0.0 | 0.0–0.0 | 7644 |
| fib | luajit | true | 0.0 | 0.0–0.0 | 7872 |
| fib | luanc_prev | true | 0.0 | 0.0–0.0 | 7756 |
| fib | luanc_cand | true | 0.0 | 0.0–0.0 | 7752 |
| tables | puc | true | 0.0 | 0.0–0.0 | 7824 |
| tables | luajit | true | 0.0 | 0.0–0.0 | 7740 |
| tables | luanc_prev | true | 0.0 | 0.0–0.0 | 7656 |
| tables | luanc_cand | true | 0.0 | 0.0–0.0 | 7708 |
| strings | puc | true | 0.0 | 0.0–0.0 | 7800 |
| strings | luajit | true | 0.0 | 0.0–0.0 | 7700 |
| strings | luanc_prev | true | 0.0 | 0.0–0.0 | 7636 |
| strings | luanc_cand | true | 0.0 | 0.0–0.0 | 7860 |
| gc | puc | true | 0.0 | 0.0–0.0 | 8132 |
| gc | luajit | true | 0.0 | 0.0–0.0 | 7724 |
| gc | luanc_prev | true | 0.0 | 0.0–0.0 | 8840 |
| gc | luanc_cand | true | 0.0 | 0.0–0.0 | 8828 |

## End-to-end (compile + first run, median ms)

| Tree | Workload | Median ms | Min–Max |
| --- | --- | ---: | --- |
| prev | fib | 30.0 | 30.0–30.0 |
| cand | fib | 30.0 | 30.0–30.0 |

## GC workload: normal vs LUANC_GCSTRESS=50

| Engine | Valid | Median ms | Min–Max | Peak RSS KB |
| --- | --- | ---: | --- | ---: |
| puc | true | 0.0 | 0.0–0.0 | 8168 |
| luajit | true | 0.0 | 0.0–0.0 | 7756 |
| luanc_prev | true | 0.0 | 0.0–0.0 | 8840 |
| luanc_prev_gcstress50 | true | 230.0 | 230.0–230.0 | 8936 |
| luanc_cand | true | 0.0 | 0.0–0.0 | 8880 |
| luanc_cand_gcstress50 | true | 240.0 | 240.0–240.0 | 9016 |

## Dynamic runtime chunks (N unique + N warm loads)

| Tree | Cold valid | Cold s | Cold RSS KB | Warm valid | Warm s | Warm RSS KB | Cache files cold→warm | Cache bytes cold→warm | Derived cold ms/chunk |
| --- | --- | ---: | ---: | --- | ---: | ---: | --- | --- | ---: |
| prev | true | 1.280 | 28312 | true | 0.080 | 7868 | 24→24 | 198444→198444 | 100.00 |
| cand | true | 16.740 | 229524 | true | 0.000 | 7556 | 24→24 | 16287→16287 | 1395.00 |

Validity: compile=true, execution=true, dynamic=true
