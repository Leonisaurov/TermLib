# Compile-cost probe (independent)

- Pins: product `c686832`; LuaNC `44af33c` (B); 25 corpus files, 3 samples each
- Host: AMD EPYC 9V45 96-Core Processor, 4 cores
- Instrument: GNU time around the LuaNC CLI (wall seconds and peak RSS of
  the CLI plus the C compiler it spawns); medians over all samples.
  Conditions are measured separately: cold (fresh cache per sample), warm
  (primed cache), no_cache (`--no-cache`), incremental (primed cache, one
  changed line). Never compare a warm number against a cold one.

| Condition | Mode | Level | Median s | Min s | Max s | Median RSS MB | Median size KB | Workload s | Cache files |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| cold | strict | O0 | 0.63 | 0.52 | 0.73 | 56.1 | 300.7 | 15.6 | 0 |
| warm | strict | O0 | 0.62 | 0.51 | 0.74 | 56.1 | 300.7 | 15.3 | 0 |
| incremental | strict | O0 | 0.60 | 0.50 | 0.74 | 56.1 | 300.7 | 14.9 | 0 |
| cold | strict | O1 | 1.58 | 1.35 | 1.86 | 73.5 | 240.6 | 39.5 | 0 |
| warm | strict | O1 | 1.59 | 1.38 | 1.84 | 73.5 | 240.6 | 39.8 | 0 |
| incremental | strict | O1 | 1.64 | 1.41 | 1.91 | 73.5 | 240.6 | 40.8 | 0 |
| cold | strict | O2 | 2.66 | 2.17 | 3.27 | 85.9 | 258.0 | 65.8 | 0 |
| warm | strict | O2 | 2.56 | 2.17 | 2.94 | 85.8 | 258.0 | 63.6 | 0 |
| incremental | strict | O2 | 2.54 | 2.15 | 3.00 | 85.9 | 258.4 | 62.9 | 0 |
| cold | dynamic | O1 | 1.61 | 1.39 | 1.83 | 74.0 | 257.1 | 39.9 | 0 |
| warm | dynamic | O1 | 1.66 | 1.46 | 2.00 | 74.1 | 257.1 | 41.7 | 0 |
| incremental | dynamic | O1 | 1.71 | 1.42 | 2.07 | 74.0 | 257.1 | 42.6 | 0 |

- Owner claim (`01_values.lua`, O1 strict, medians): cold 1410 ms (cache files 0), warm 1430 ms (cache files 0)
