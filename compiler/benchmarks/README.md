# Benchmarks

Environment-dependent measurements, kept to compare representations and
detect regressions. They are **not** promises and not compatibility
evidence.

```sh
lua5.4 compiler/benchmarks/run.lua                    # AOT C backend corpus
lua5.4 compiler/benchmarks/run.lua fib --runs=5       # one, more samples
lua5.4 compiler/benchmarks/run.lua --levels=0,1        # chosen levels
lua5.4 compiler/benchmarks/jit.lua                     # direct JIT vs C/PUC/LuaJIT
lua5.4 compiler/benchmarks/jit.lua fib --runs=5        # one benchmark
```

`jit.lua` measures the direct Native Dynamic backend against the C AOT
backend, the C-toolchain dynamic fallback, PUC Lua 5.4 and LuaJIT:
external columns are median process wall time; `dyn-c`/`dyn-jit` are
warm-execution CPU times on a loaded chunk; `jload` is the direct JIT
load/compile time per chunk; a cold unique-chunk line compares direct JIT
load CPU with the C fallback's wall time (fresh cache per run, startup
subtracted).  Results are environment-dependent and not promises.

`CC` selects the C compiler, `LUA` the reference interpreter. LuaJIT is
measured when installed. For every cell the harness runs the program
`--runs` times and reports the **median**; a `!` marks a spread above
10% (`(max-min)/median`), so noisy cells are visible instead of hidden.

The corpus covers arithmetic and calls (`fib`), loops (`loop`), tables,
strings and patterns (`string`, `parse`), closures, concatenation, GC
pressure (`gc`), coroutines (pipelines, nested resumes), compiling Lua
code with LuaNC itself (`compile`), and file IO (`files`).

It also reports, with the same compiled programs:

- **startup**: an empty program, interpreted vs native;
- **compile time**: wall time of LuaNC per program and level;
- **executable size**: sum over the corpus;
- **peak RSS**: `VmHWM` polled from `/proc` for the first benchmark,
  interpreted vs native (only where `/proc` exists).

The header records the commit, host, CPU count, C compiler and reference
versions, so a report is reproducible.

## Sample run

This machine (Linux x86-64, 3 CPUs, gcc 16, Lua 5.4.9, LuaJIT 2.1),
`--levels=1 --runs=5`, after the G4 runtime work (string interning, DCE
liveness in place):

```
bench        lua(ms)   jit(ms)       -O1   O1 vs lua
fib           21.6      8.7     23.8      0.91x
loop          81.8     51.3    113.0      0.72x
table         87.1     93.4     53.4      1.63x
string        23.4!    18.3     25.1      0.93x
closures     579.2    420.3    508.5      1.14x
concat       153.1!    76.8!    90.5      1.69x
gc            85.7     34.0!    64.1      1.34x
coroutines    12.2      9.0     22.3      0.54x
parse         57.2     43.9     68.7      0.83x
compile      510.0!   300.1!   829.8      0.61x
files          8.3      7.9      7.9      1.05x

total        1619.5    1063.6   1807.1
```

(`!` marks cells with more than 10% spread; the totals are sums of
medians, not a benchmark themselves.)

Coroutine switching uses the assembly context switch on x86-64/aarch64
(see `D-013`), which is what took `coroutines` from ~0.17x to ~0.54x;
`compile` runs the compiler itself over a generated chunk and is the
clearest remaining gap.

## Per-stage profile

`profile.lua` times each pipeline stage around the exact module calls the
driver makes, with the same source and iteration count as `compile.lua`.
Run it interpreted and natively for a like-for-like comparison:

```sh
lua5.4 compiler/benchmarks/profile.lua
lua5.4 compiler/tools/luanc.lua compile compiler/benchmarks/profile.lua \
  --root compiler/src -o /tmp/profile && /tmp/profile
```

8 iterations, milliseconds (native vs interpreted, same host):

```
stage      native   lua
parse       143.2   76.6
resolve      22.0   11.2
lower        83.3   47.5
verify       81.2   54.1
fold         40.2   24.2
types       222.1  181.6
dce         211.7  129.6
total       803.8  524.9
```

## Measuring allocations and the GC

The runtime keeps cumulative counters (allocations by object type, peak
live bytes, collections and their total/max pause). They are always
compiled in but only print when enabled:

```sh
LUANC_GCSTATS=1 ./program        # counters on stderr at exit
LUANC_GCPAUSE=400 ./program     # heap target = 400% of live bytes
```

For the profile workload above (8 iterations): 127 MB allocated in
1.12M blocks (18k strings after interning - was 551k -, 328k tables,
172k closures, 366k upvalue cells), peak live 18.8 MB, 24 collections
taking 165 ms (max pause 12 ms) - the GC is ~20% of the native time.
`LUANC_GCPAUSE` trades memory for collection frequency: on the same
workload 200 (default) runs in 816 ms at 19 MB peak, 300 in 754 ms at
28 MB, 400 in 761 ms at 36 MB and 800 in 681 ms at 41 MB (single runs;
the 300/400 cell is within noise of each other).

## Interpretation

The backend emits tagged values with a fully checked generic runtime, but
the common numeric, comparison and table paths are inlined fast paths and
the type analysis specializes proven-integer operations. On this corpus
LuaNC at `-O1` is at or above PUC Lua in most loads (table, concat, gc,
closures, loop), close on string/fib, and still far from LuaJIT on
allocation-heavy or call-heavy code.

What the AOT path provides beyond speed: no parse/compile at startup, no
bytecode or JIT warm-up, a small standalone executable (~115 KB for the
whole corpus at -O1), lower peak memory than the interpreter, and a
platform path that does not need a JIT (for example ARM64 Android or
consoles).

Further work is NC5: more aggressive specialization, unboxing, inlining
and loop optimization, with `--explain` reporting what stayed dynamic.
Do not optimize by removing checks: a wrong assumption must never become
undefined behavior.
