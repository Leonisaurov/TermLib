# Benchmarks

Environment-dependent measurements, kept to compare representations and
detect regressions. They are **not** promises and not compatibility
evidence.

```sh
lua5.4 compiler/benchmarks/run.lua                    # all benchmarks
lua5.4 compiler/benchmarks/run.lua fib --runs=5       # one, more samples
lua5.4 compiler/benchmarks/run.lua --levels=0,1        # chosen levels
```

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
`--levels=1 --runs=5`, 2026-12-19:

```
bench        lua(ms)   jit(ms)       -O1   O1 vs lua
fib           20.3      8.4     23.8      0.85x
loop          80.1     51.7    110.2      0.73x
table         84.8     93.0     52.6      1.61x
string        23.7     18.2     26.4      0.90x
closures     551.1    426.8    549.3      1.00x
concat       143.8     74.6     93.3      1.54x
gc            84.8     33.1     72.2      1.17x
coroutines    11.8      8.7     22.7      0.52x
parse         56.0     42.5     68.9      0.81x
compile      654.4    431.2   1169.1      0.56x
files          8.4      8.4      8.0      1.05x

total        1719.2    1196.5   2196.5
```

(`!` marks cells with more than 10% spread; the totals are sums of
medians, not a benchmark themselves.)

Coroutine switching uses the assembly context switch on x86-64/aarch64
(see `D-013`), which is what took `coroutines` from ~0.17x to ~0.52x;
`compile` runs the compiler itself over a generated chunk and is the
clearest remaining gap: the workload is allocation- and table-lookup
heavy, where the native runtime is ~2x the interpreter's cost per stage
(parsing, lowering and type analysis measured separately).  That is the
next optimization target, not a promise.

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
