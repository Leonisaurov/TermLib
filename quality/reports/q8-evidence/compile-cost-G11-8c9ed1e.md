# Compile-cost probe (independent)

- Pins: product `c686832`; LuaNC `8c9ed1e` (C); 25 corpus files, 3 samples each
- Host: AMD EPYC 9V45 96-Core Processor, 4 cores
- Instrument: GNU time around the LuaNC CLI (wall seconds and peak RSS of
  the CLI plus the C compiler it spawns); medians over all samples.
  Conditions are measured separately: cold (fresh cache per sample), warm
  (primed cache), no_cache (`--no-cache`), incremental (primed cache, one
  changed line). Never compare a warm number against a cold one.

| Condition | Mode | Level | Median s | Min s | Max s | Median RSS MB | Median size KB | Workload s | Cache files |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| cold | strict | O0 | 0.71 | 0.60 | 0.82 | 56.4 | 307.5 | 17.6 | 0 |
| warm | strict | O0 | 0.11 | 0.10 | 0.13 | 11.5 | 307.5 | 2.9 | 5 |
| no_cache | strict | O0 | 0.60 | 0.51 | 0.72 | 56.4 | 307.5 | 14.9 | 0 |
| incremental | strict | O0 | 0.12 | 0.10 | 0.33 | 11.6 | 307.5 | 2.9 | 5 |
| cold | strict | O1 | 1.71 | 1.48 | 1.97 | 73.8 | 247.2 | 42.4 | 0 |
| warm | strict | O1 | 0.12 | 0.11 | 0.15 | 11.5 | 247.2 | 3.0 | 5 |
| no_cache | strict | O1 | 1.64 | 1.38 | 1.97 | 73.8 | 247.2 | 40.5 | 0 |
| incremental | strict | O1 | 0.13 | 0.11 | 0.66 | 11.5 | 247.2 | 3.1 | 5 |
| cold | strict | O2 | 2.78 | 2.48 | 3.21 | 86.3 | 262.2 | 70.0 | 0 |
| warm | strict | O2 | 0.12 | 0.10 | 0.14 | 11.5 | 262.2 | 3.0 | 5 |
| no_cache | strict | O2 | 2.63 | 2.19 | 3.97 | 86.3 | 262.2 | 65.2 | 0 |
| incremental | strict | O2 | 0.12 | 0.10 | 0.88 | 11.5 | 262.2 | 3.0 | 5 |
| cold | dynamic | O1 | 1.75 | 1.49 | 2.01 | 74.4 | 261.4 | 43.6 | 0 |
| warm | dynamic | O1 | 0.12 | 0.10 | 0.15 | 11.5 | 261.4 | 3.0 | 5 |
| no_cache | dynamic | O1 | 1.77 | 1.47 | 2.02 | 74.4 | 261.4 | 43.3 | 0 |
| incremental | dynamic | O1 | 0.12 | 0.10 | 0.60 | 11.5 | 261.4 | 3.1 | 5 |

- Owner claim (`01_values.lua`, O1 strict, medians): cold 1570 ms (cache files 0), warm 110 ms (cache files 5), no_cache 1480 ms (cache files 0)
