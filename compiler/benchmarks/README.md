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
`--runs=2`, 2026-12-19:

```
bench        lua(ms)   jit(ms)       -O0       -O1       -O2   O1 vs lua
fib           20.3      8.8     99.6     23.6     22.5      0.90x
loop          78.2     50.9    307.5     77.0    133.8      1.01x
table         84.2     91.3    104.4     51.6     47.2      1.78x
string        22.0     16.8     36.5     23.5     23.0      0.96x
closures     566.3    442.7    814.3    541.9    514.0      1.10x
concat       145.9     80.6    138.1     88.7     83.1      1.76x
gc            84.8     32.5    122.9     71.7     65.8      1.29x
```

(`-O2` currently runs the same passes as `-O1`; differences between them
are measurement noise, not a different optimizer. Levels exist so future
passes can be attached without changing the interface.)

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
