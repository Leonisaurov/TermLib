# Product performance and size budgets

Explicit product-level budgets for the conventional TermLib + LuaMake +
Studio toolchain. They are **regression guards**, not Quality Lab acceptance
or a certification: a green budget run means the measured workload stayed
inside the documented product envelope on that host. Quality Lab verdicts
remain separate and unchanged (Q9 historical, Q11 focused Linux x86-64;
Q12/Security Lab focused on standalone LuaNC `007d5f4`; Q13 product
stabilization validation requested/in progress, not acceptance).

Enforced by:

```sh
python3 tools/check_product_budgets.py --repeat 2
```

The checker runs `benchmarks/product_bench.py` (LuaMake builds with a
compiled logging `cc` wrapper, TermLib micro-benchmarks, representative
`benchmarks/app_workloads.lua`, controlled idle loop, Studio PTY startup/idle
RSS, and archive sizes/members after `tools/dist.lua package`) and fails on
any exceeded budget. Thresholds include headroom for shared/loaded CI hosts
while still catching regressions to the pre-optimization behavior.

## Measurement method

- Environment: Linux x86-64, Lua 5.4, `cc`, `/proc`; medians over repeated
  runs. The development host may have concurrent agent activity, so ratios
  between equivalent runs are more meaningful than absolute microseconds.
- LuaMake fixture: 10 translation units, compiled logging `cc` wrapper,
  `-j4`; no-op builds must invoke **0** compilers/linkers and must not rewrite
  cache, toolchain cache or `compile_commands.json`.
- TermLib micro-benchmarks: `benchmarks/bench.lua` (unchanged public API).
- Representative workloads: `benchmarks/app_workloads.lua` (input bursts,
  Unicode/ASCII full frames, 200k-row Unicode list, 1M-row styled
  VirtualList, 100k-row Table, 5k-line Editor, realistic 120-frame headless
  app).
- Idle CPU: `benchmarks/idle_loop.lua` (mock timed terminal, 3000 ticks) and
  Studio PTY idle CPU over a 2 s window after startup settles.
- Distribution size: reproducible `lua tools/dist.lua package` archives.

## Budgets

| Area | Budget | Measured after this round |
| --- | --- | --- |
| LuaMake startup | <= 50 ms | ~5.6 ms |
| LuaMake 10-TU no-op build (median) | <= 100 ms | ~26.5 ms |
| LuaMake no-op compiler/linker invocations | == 0 | 0 |
| LuaMake no-op cache/toolchain/compile_commands rewrites | == 0 | 0 |
| LuaMake one-file edit compile+link invocations | <= 3 | 2 |
| LuaMake one-file edit wall | <= 500 ms | ~131 ms |
| LuaMake shared-header edit wall | <= 800 ms | ~256 ms |
| LuaMake clean `-j4` build | <= 1.0 s | ~267 ms |
| TermLib full paint 200x60 | <= 2000 µs | ~1237 µs |
| TermLib diff 5 cells | <= 1600 µs | ~968 µs |
| TermLib regional diff | <= 100 µs | ~18 µs |
| TermLib headless app frame | <= 6000 µs | ~3924 µs |
| TermLib list draw 10k items | <= 3500 µs | ~2373 µs |
| TermLib scroll view draw | <= 500 µs | ~244 µs |
| TermLib box layout 50 children | <= 700 µs | ~274 µs |
| TermLib benchmark peak RSS | <= 20 MB | ~15.4 MB |
| Idle app loop CPU per tick | <= 1.2 µs | ~0.57–0.81 µs |
| Terminal size polls / 3000 idle ticks | <= 350 | 302 |
| Input plain 3 KB burst | <= 5000 µs | ~1709 µs |
| Input mixed 5 KB burst | <= 3000 µs | ~1326 µs |
| Input bracketed paste 5 KB | <= 50 µs | ~2.9 µs |
| Screen fill + box 120x40 | <= 1000 µs | ~345 µs |
| Screen ASCII full frame 120x40 | <= 1000 µs | ~543 µs |
| Screen Unicode full frame 80x24 | <= 500 µs | ~185 µs |
| List draw 200k Unicode rows | <= 3000 µs | ~1312 µs |
| VirtualList 1M styled rows | <= 2000 µs | ~752 µs |
| Table draw 100k rows | <= 1200 µs | ~416 µs |
| Editor draw 5k-line document | <= 1500 µs | ~725 µs |
| Editor page scroll 5k lines | <= 2000 µs | ~1011 µs |
| Editor 100 inserts + undo | <= 50 ms | ~19.4 ms |
| Realistic headless app 120 frames | <= 600 ms | ~210 ms |
| Workload peak RSS | <= 90 MB | ~62.5 MB |
| Studio startup to first output | <= 200 ms | ~55 ms |
| Studio idle CPU per 2 s | <= 150 ms | ~50–60 ms |
| Studio RSS (minimal project) | <= 12 MB | ~6.9 MB |
| TermLib source archive size / members | <= 4 MB / 600 | ~2.43 MB / ~510 |
| LuaMake source archive size / members | <= 300 KB / 160 | ~186 KB / ~131 |
| Source archives exclude `build/`, caches, generated `compile_commands.json` and bytecode | required | verified |

## Before vs after (this round)

Baseline is the previous product-engineering head `2557f95`; the measurements
below are the local repeat-3 run of `benchmarks/product_bench.py` with the
host caveat above.

### LuaMake

| Metric | Before (`2557f95`) | After | Change |
| --- | ---: | ---: | --- |
| No-op build median (10 TUs) | 34.1 ms | **26.5 ms** | ~22% faster |
| No-op external execs (`strace`) | 16 | **10** | 5 shell probes only |
| Depfile parse, 3000 paths | 32.3 ms | **7.8 ms** | ~4.2× faster |
| One-file edit wall | 145 ms | **131 ms** | ~10% faster |
| Shared-header edit wall | 273 ms | **256 ms** | ~6% faster |
| Clean `-j4` build | 282 ms | **267 ms** | ~5% faster |

New LuaMake behavior: source hashes and digests are computed in one pass and
read once per file; compile/source flags are cached per target/language;
object directories are checked once per build; depfile tokenization jumps
between special bytes; `which()` scans PATH in Lua; host `uname` is lazy and
combined; the lock reads its parent pid from `/proc` on Linux; process jobs
share one private temp directory per process (no per-job `mktemp`/`rm -rf`),
finished manager jobs clean up automatically and scheduler polling backs off.

### TermLib representative workloads

| Workload | Before (`2557f95`) | After | Change |
| --- | ---: | ---: | --- |
| Screen fill + box 120x40 | 2367 µs | **345 µs** | ~6.8× faster |
| List draw 200k Unicode rows | 3430 µs | **1312 µs** | ~2.6× faster |
| VirtualList 1M styled rows | 1441 µs | **752 µs** | ~1.9× faster |
| Table draw 100k rows | 1136 µs | **416 µs** | ~2.7× faster |
| Input plain 3 KB chunk | 5663 µs | **1709 µs** | ~3.3× faster |
| Input mixed 5 KB | 2854 µs | **1326 µs** | ~2.2× faster |
| Screen ASCII frame 120x40 | 648 µs | **543 µs** | ~1.2× faster |
| Unicode sanitize ASCII 1.3 KB | 64 µs | **23 µs** | ~2.8× faster |
| Unicode fit ASCII 1.3 KB | 58 µs | **27 µs** | ~2.2× faster |
| Realistic headless app 120 frames | 251 ms | **210 ms** | ~1.2× faster |
| Unicode clusters (repeated UI text) | 410 µs | **19 µs** | bounded split cache |
| Editor draw 5k-line document | 750 µs | **725 µs** | ~same |
| Editor page scroll 5k lines | 1010 µs | **1011 µs** | same |
| Editor 100 inserts + undo | 19.7 ms | **19.4 ms** | same |
| Peak RSS (micro / workload) | 15.3 / 64.1 MB | **15.4 / 62.5 MB** | ~same |

The micro-benchmark full paint and diff render stay within noise of
`2557f95`; the large gains are in the representative app workloads
(vectorized fills/borders, Unicode list/table rows, input parsing, Unicode
sanitize/fit and bounded cluster-split caching). Screen cells are still
reused in place and parser buffers are parsed with a linear cursor, not
quadratic slicing. Long unique text is not cached (`> 2048` bytes bypass the
cache; the cache is bounded to 512 entries).

### Studio

| Metric | Before (`2557f95`) | After | Change |
| --- | ---: | ---: | --- |
| Startup to first output | 53 ms | **55 ms** | noise |
| Idle CPU / 2 s window | 70 ms | **50–60 ms** | ~14–29% less |
| RSS (minimal project) | 7520 KB | **6992 KB** | ~7% less |

Studio now also kills an active build/run/git job on quit, cleans its job
files, and exposes clipboard copy through OSC 52 (`Alt-C` or palette `copy`,
opt-in with `TERMLIB_OSC52=allow`). Compared with the original pre-product
baseline (`79b4cc0`: 74 ms startup, 130 ms idle CPU, 8168 KB RSS) the
cumulative change remains 74→55 ms startup, 130→50–60 ms idle CPU,
8168→6992 KB RSS.

### Distribution

Source archives now actually exclude nested `build/`, `.luamake/`, `.xmake/`,
`__pycache__`/bytecode and generated `compile_commands.json` files (the
previous `(^|/)` Lua pattern did not match nested components, and the
integration fix `3e18505` closed the ignored `compile_commands.json` leak
from reference-app builds), so local app/test builds no longer leak into the
archives and packaging before or after reference-app tests is byte-identical:

| Archive | Before | After |
| --- | ---: | ---: |
| `termlib-0.5.0-dev.tar.gz` | 8.73 MB / 511 members (included app builds) | **~2.43 MB / ~510 members** |
| `luamake-0.5.0-dev.tar.gz` | 179 KB / 129 members | **~186 KB / ~131 members** |

Archives are byte-identical across repeated packaging and caller umasks, have
sorted members with normalized owner/mtime/mode, and carry `MANIFEST.sha256`
and `SHA256SUMS`. Exact archive hashes belong to the tree they were built
from; record/regenerate them at the release candidate (see
[distribution.md](distribution.md)). The integrated candidate's exact
clean-tree hashes/sizes/counts are in `PRODUCT_PROVENANCE.md` (excluded from
the archives), not in this document, so later docs commits do not invalidate
a recorded value by themselves.
