# Benchmarks

Environment-dependent measurements, kept to compare representations
and detect regressions. They are **not** promises and not compatibility
evidence.

```sh
lua5.4 compiler/benchmarks/run.lua            # all benchmarks
lua5.4 compiler/benchmarks/run.lua fib --runs=3
```

`CC` selects the C compiler, `LUA` the reference interpreter. LuaJIT is
measured when installed. The harness compiles each program with LuaNC,
times reference / LuaJIT / native with wall-clock `date +%s%N`, and prints
medians.

## Sample run

This machine (Linux x86-64, gcc 16, Lua 5.4.9, LuaJIT 2.1), `--runs=1`,
2026-12-19:

```
bench         lua(ms)    jit(ms) native(ms)     vs lua
fib              21.6        8.5       42.6      0.51x
loop             79.9       51.1      226.8      0.35x
table            88.3       92.9      593.8      0.15x
string           26.2       18.4       31.9      0.82x
```

## Interpretation

The current backend emits the generic, fully checked runtime path for
every operation: tagged 16-byte values, a runtime call per arithmetic or
index operation, and a fixed register array. It is therefore slower than
interpreted PUC Lua on arithmetic-heavy code and much slower than LuaJIT,
as the table shows. What the AOT path already provides is different:
no parse/compile at startup, no bytecode or JIT warm-up, a small
standalone executable, and a platform path that does not need a JIT
(for example ARM64 Android or consoles).

Closing the performance gap is NC5: type-driven specialization, unboxing,
inlining and loop optimization, with `--explain` reporting what stayed
dynamic. Do not optimize by removing checks: a wrong assumption must
never become undefined behavior.
