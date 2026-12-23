# Compile-cost probe (independent)

- Pins: product `c686832`; LuaNC `ff212b4` (A); 25 corpus files, 3 samples each
- Host: AMD EPYC 9V45 96-Core Processor, 4 cores
- Instrument: GNU time around the LuaNC CLI (wall seconds and peak RSS of
  the CLI plus the C compiler it spawns); medians over all samples.
  Conditions are measured separately: cold (fresh cache per sample), warm
  (primed cache), no_cache (`--no-cache`), incremental (primed cache, one
  changed line). Never compare a warm number against a cold one.

| Condition | Mode | Level | Median s | Min s | Max s | Median RSS MB | Median size KB | Workload s | Cache files |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| cold | strict | O0 | 0.57 | 0.47 | 1.39 | 51.0 | 256.2 | 14.4 | 0 |
| warm | strict | O0 | 0.55 | 0.46 | 0.63 | 51.0 | 256.2 | 13.7 | 0 |
| incremental | strict | O0 | 0.56 | 0.47 | 0.67 | 51.0 | 256.2 | 14.0 | 0 |
| cold | strict | O1 | 1.41 | 1.25 | 1.71 | 67.6 | 200.4 | 35.4 | 0 |
| warm | strict | O1 | 1.41 | 1.21 | 1.65 | 67.6 | 200.4 | 35.0 | 0 |
| incremental | strict | O1 | 1.43 | 1.25 | 1.65 | 69.1 | 200.4 | 36.0 | 0 |
| cold | strict | O2 | 2.32 | 2.11 | 2.77 | 80.4 | 208.4 | 58.6 | 0 |
| warm | strict | O2 | 2.38 | 2.09 | 2.75 | 80.4 | 208.4 | 59.4 | 0 |
| incremental | strict | O2 | 2.41 | 2.09 | 2.92 | 80.4 | 208.4 | 59.9 | 0 |
| cold | dynamic | O1 | 1.48 | 1.24 | 1.75 | 69.6 | 216.9 | 36.8 | 0 |
| warm | dynamic | O1 | 1.47 | 1.30 | 1.72 | 69.6 | 216.9 | 36.8 | 0 |
| incremental | dynamic | O1 | 1.48 | 1.30 | 1.68 | 69.6 | 216.9 | 37.0 | 0 |

- Owner claim (`01_values.lua`, O1 strict, medians): cold 1500 ms (cache files 0), warm 1460 ms (cache files 0)
