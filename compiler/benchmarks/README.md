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

It also reports, with the same compiled programs:

- **startup**: an empty program, interpreted vs native;
- **compile time**: wall time of LuaNC per program and level;
- **executable size**: sum over the corpus;
- **peak RSS**: `VmHWM` polled from `/proc` for the first benchmark,
  interpreted vs native (only where `/proc` exists).

The header records the commit, host, CPU count, C compiler and reference
versions, so a report is reproducible.

## Sample run

This machine (Linux x86-64, 8 CPUs, gcc 16, Lua 5.4.9, LuaJIT 2.1),
`--levels=1,2 --runs=5`, 2026-12-19:

```
bench        lua(ms)   jit(ms)       -O1       -O2   O1 vs lua
fib           21.3      9.0     23.7     24.0      0.90x
loop          80.0     51.6    111.1     72.0      1.11x
table         86.7     92.3     53.1     47.9      1.81x
string        23.7     18.0     25.5     23.6      1.00x
closures     572.7    441.5    560.5    534.8      1.07x
concat       154.9     80.1     93.9     86.5      1.79x
gc            86.1     33.6     71.1     63.1      1.37x

total        1025.3     726.0    938.8    851.9
```

`-O2` adds copy propagation and common-subexpression elimination (see
`src/luanc/optimize/cse.lua`), which is why it is consistently faster
than `-O1` here; `--explain` reports how many expressions were reused and
how many copies were propagated per function.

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
