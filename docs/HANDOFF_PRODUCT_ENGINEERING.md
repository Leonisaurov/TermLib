# Product engineering handoff

Branch: `feat/product-engineering`, based on validated integration candidate
`79b4cc0` (product code `eb797c0`). This branch does not touch the
compiler-core, Android or Quality Lab branches, and does not change the
compiler/runtime ABI or any Q9/Q11 evidence.

## Implemented changes

### LuaMake

- `luamake init [--template lua|love-native] [DIR]` now has a default `lua`
  template (`xmake.lua`, `main.lua`, `src/`, `tests/`, README) and keeps the
  existing `love-native` template. It refuses non-empty directories, validates
  names, and prints the next commands.
- `luamake package` no longer uses a TermLib-only hard-coded member list. It
  archives the project's own top-level entries (excluding `build/`,
  `.luamake/`, `.xmake/`, `.git/`, `checkpoints/`, `corpus/`, archives and
  bytecode) with sorted members, fixed timestamps/owners and normalized modes:
  generic projects package correctly and repeated packaging is byte-identical.
- No-op writes eliminated: `luamake/util.lua` gained changed-only and atomic
  changed-only writers; `cache.lua`, `configfiles.lua`, `compile_commands.json`
  and generated launchers/bundles are not rewritten when bytes are unchanged.
  Toolchain probes are cached in `.luamake/toolchain.lua` keyed by command,
  resolved path and size/nanosecond mtime; shell wrappers are always probed for
  correctness when their dynamic `--version` changes. A no-op build invokes **0
  compilers/linkers** and does not touch cache/compile_commands.
- CLI: `inspect [--json]`, `list --json`, `graph --json`, `--jobs=N`, and
  `inspect` selects the default run target (`inspect.default_run`).
- Studio uses that default target for F4/palette `run` instead of hard-coding
  `hello`; palette gained `test` and `new-project`; status bar only invalidates
  on text change; non-git projects skip git polling; git/file polls moved to
  5 s.

### TermLib runtime

- `Screen` reuses cell tables in `set`/`clear`/`copy_region_from`, avoiding
  one table allocation per cell per frame.
- Printable ASCII fast paths in `Screen:print`, `unicode.clusters`,
  `unicode.width` and `unicode.strwidth`; full-paint fast path in
  `Screen:render`; diff scan inlines cell comparisons.
- Parser returns a shared empty result when no bytes are pending; timers avoid
  allocating when nothing is due; resize polling checks `stty size` every
  10 ticks (1 s) instead of 5 (0.5 s).
- All visual/public APIs preserved; 764 suite tests (including Unicode
  conformance, screen/render regions, PTY resize) pass.

### Reference projects and onboarding

- Added `examples/reference/greeter/`: compact multi-module LuaMake project
  (library bundle + binary + test target, dependency, config asset, deterministic
  package + relocation).
- Added `apps/notes/README.md`, `examples/reference/README.md` and
  `docs/quickstart.md`; README links the quick start.
- `tests/dist_product.py` is the install-to-application smoke test:
  repeat package byte-identical, unpack standalone `luamake` archive, install
  into a prefix containing spaces, `inspect --json`, `init`, build/run/test,
  package, relocate, verify no build/cache files, reinstall, uninstall leaves 0
  files and `MANIFEST.sha256` verifies.
- `tools/dist.lua` now excludes `build/`, `.luamake/`, `.xmake/` and bytecode
  from source archives so local builds do not contaminate distributions.

## Measurements

Environment: shared Linux x86-64 host (Lua 5.4, concurrent agents active),
median of repeated runs. Ratios are more meaningful than absolute times under
external load.

### LuaMake (native C fixture, 10 TUs, logging compiled `cc` wrapper)

| Metric | Baseline `79b4cc0` | Product branch | Change |
| --- | ---: | ---: | --- |
| No-op build median | 35.2 ms | 38.1 ms | noise / probe-cache stat cost |
| No-op compiler/linker invocations | 5 | **0** | eliminated |
| No-op rewrites cache / compile_commands | yes / yes | **no / no** | eliminated |
| Single-file edit compiler calls | 3 (+1 link) | **2 (+1 link)** | one probe removed |
| Single-file edit wall | 146 ms | 149 ms | same |
| Header edit compiler calls | 12 | **11** | one probe removed |
| Clean `-j4` wall / calls | 276 ms / 12 | 288 ms / 12 | same work |
| `init` | **fails** (missing template) | works, files created | defect fixed |
| `inspect --json` | unavailable | works | new |
| Generic `package` + relocate | **omitted project files** | archive includes all project files, relocated build/run works | defect fixed |

### TermLib micro-benchmarks (`lua5.4 benchmarks/bench.lua`, 5-run median µs/op)

| Benchmark | Baseline | Product branch | Change |
| --- | ---: | ---: | --- |
| screen.new 200x60 | 3376 | 3167 | ~6% faster |
| render full paint 200x60 | 2600 | **1200** | **2.17x faster** |
| render diff 5 cells | 1353 | **1036** | **1.31x faster** |
| render regional diff | 21.5 | **15.2** | **1.41x faster** |
| app headless frame | 5230 | **3650** | **1.43x faster** |
| list draw 10k items | 4696 | **2496** | **1.88x faster** |
| scroll view draw | 1005 | **250** | **4.0x faster** |
| box layout 50 children | 618 | 271 | measured improvement (GC reduction) |
| parser.feed (23 events) | 17.9 | 17.5 | unchanged/noise |
| unicode mixed strwidth / clusters | 462 / 411 | 447 / 404 | unchanged/noise |
| peak RSS | 18.4 MB | **15.3 MB** | **-17%** |

Controlled idle loop (`benchmarks/idle_loop.lua`, 3000 ticks, mock timed
terminal, 5-run median):

| Metric | Baseline | Product branch | Change |
| --- | ---: | ---: | --- |
| CPU per idle tick | 1.279 µs | **0.570 µs** | **2.24x less** |
| `size()` polls / 3000 ticks | 602 | **302** | **-50%** |

Real-PTY idle CPU (2.5 s minimal app) was overlapping/noisy on the shared host
(median ~0.041-0.058 s in repeated batches); the controlled loop isolates the
UI loop and confirms no regression in the event/timer path.

### Studio (PTY, minimal project, 5-run median)

| Metric | Baseline | Product branch | Change |
| --- | ---: | ---: | --- |
| Startup to first output | 74 ms | **66 ms** | **~11% faster** |
| Idle CPU / 2 s window | 130 ms | **80 ms** | **~38% less** |
| Peak RSS | 8168 KB | **7040 KB** | **~14% less** |

Status-bar invalidation only on change and skipping git for non-repositories
remove the idle redraw/process work; startup RSS/CPU differences also benefit
from the Screen/Unicode changes.

### Reference application and distribution results

- `examples/reference/greeter`: build, run (`Hello, TermLib!`), test
  (`greeter tests ok`), package, unpack -> build -> run -> test all pass.
- Native TermLib reference: `tools/native_apps.lua` compiled `apps/notes` to a
  7.9 MB ELF and ran it headless on a temp notes directory (exit 0).
- Native LÖVE desktop reference: `compiler/interop/examples/love_native2`
  remains the L2 fixture validated by the existing love-lifecycle CI/Q11
  (experimental, opt-in); no engine build was added to this branch.
- `tests/dist_product.py`: 15/15 checks PASS.

## Verification commands

```sh
lua5.4 tests/run.lua                         # 764 passed, 0 failed, 0 skipped
lua5.4 compiler/tests/run_tests.lua          # 100 passed, 0 failed
lua5.4 compiler/tests/run_multistate.lua     # 2 passed, 0 failed
python3 tests/studio_e2e.py                  # 19/19 checks pass
python3 tests/studio_love_e2e.py             # 7/7 checks pass
python3 tests/pty_test.py                    # keyboard/mouse/resize/PTY pass
python3 tests/dist_product.py                # 15/15 checks pass
python3 benchmarks/product_bench.py --repeat 3 --json
# single-file reproducibility probes
lua5.4 bin/luamake -P examples/reference/greeter build/run/test/package
```

## Integration handoff

1. Review/merge `feat/product-engineering` (no compiler-core, Android or
   Quality Lab branch changes; no `main` merge/tag/publish).
2. No ABI/runtime signature change: DYNABI 6 `e15efcb726b4e995` /
   header `ce4f032c1d64eb6c` remain unchanged.
3. Re-run the existing matrix and Studio/love lifecycle jobs; new files are
   `luamake/json.lua`, `luamake/templates.lua`, `examples/reference/`,
   `docs/quickstart.md`, `benchmarks/idle_loop.lua`,
   `benchmarks/product_bench.py`, `tests/dist_product.py`.
4. Distribution archives must be regenerated after merge because source/doc
   bytes changed; `tests/dist_product.py` checks reproducibility and
   install/relocation/uninstall.
5. Known limitations: LuaMake still requires a POSIX shell; toolchain probe
   stat is one shell call per compiler per build (no compiler invocation);
   `luamake love` remains experimental/opt-in and its engine build stays in
   CI; Android/device validation remains the other agents' scope;
   Studio still lacks a PTY terminal and clipboard (documented).
