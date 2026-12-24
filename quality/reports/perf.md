# Reproducible performance bench

- Pins: product `2f35570`, LuaNC `ec99150`
- Host: AMD EPYC 9V45 96-Core Processor, 4 cores, Linux 7.0.0-1024-azure x86_64 GNU/Linux
- Engines: puc, luajit, luanc O0/O1/O2; LuaJIT: LuaJIT 2.1.1761786044; gcc: ; clang: 
- 7 samples after 2 warm-ups; median, min and max in ms; a MISMATCH is excluded, never averaged

| Program | Engine | Level | Median | Min | Max | Compile | Size | Valid |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| startup | puc | - | 3 | 3 | 4 | - | - | true |
| startup | luajit | - | 3 | 3 | 3 | - | - | true |
| startup | luanc | 0 | 3 | 3 | 4 | 0 | 180248 | true |
| startup | luanc | 1 | 3 | 3 | 3 | 2000 | 144144 | true |
| startup | luanc | 2 | 3 | 3 | 8 | 2000 | 151824 | true |
| fib | puc | - | 5 | 5 | 5 | - | - | true |
| fib | luajit | - | 4 | 4 | 7 | - | - | true |
| fib | luanc | 0 | 19 | 18 | 20 | 1000 | 180496 | true |
| fib | luanc | 1 | 6 | 6 | 8 | 1000 | 148304 | true |
| fib | luanc | 2 | 6 | 6 | 8 | 2000 | 151880 | true |
| tables | puc | - | 15 | 15 | 17 | - | - | true |
| tables | luajit | - | 4 | 4 | 4 | - | - | true |
| tables | luanc | 0 | 49 | 48 | 54 | 0 | 180344 | true |
| tables | luanc | 1 | 18 | 18 | 20 | 1000 | 148240 | true |
| tables | luanc | 2 | 17 | 17 | 21 | 2000 | 151824 | true |
| strings | puc | - | 8 | 7 | 8 | - | - | true |
| strings | luajit | - | 7 | 6 | 8 | - | - | true |
| strings | luanc | 0 | 10 | 10 | 11 | 1000 | 180344 | true |
| strings | luanc | 1 | 8 | 8 | 9 | 1000 | 148240 | true |
| strings | luanc | 2 | 7 | 7 | 8 | 2000 | 151824 | true |
| patterns | puc | - | 4 | 4 | 4 | - | - | true |
| patterns | luajit | - | 4 | 4 | 4 | - | - | true |
| patterns | luanc | 0 | 4 | 4 | 5 | 0 | 180328 | true |
| patterns | luanc | 1 | 4 | 4 | 4 | 2000 | 144144 | true |
| patterns | luanc | 2 | 4 | 4 | 4 | 2000 | 151824 | true |
| gc | puc | - | 18 | 17 | 18 | - | - | true |
| gc | luajit | - | 14 | 14 | 15 | - | - | true |
| gc | luanc | 0 | 26 | 26 | 31 | 0 | 180288 | true |
| gc | luanc | 1 | 19 | 18 | 20 | 1000 | 144144 | true |
| gc | luanc | 2 | 18 | 18 | 19 | 2000 | 151824 | true |
