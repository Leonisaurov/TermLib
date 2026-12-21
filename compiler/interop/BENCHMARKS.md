# Initial SDK benchmarks

A microbenchmark of the operations a native module performs most often.
It is not a claim about the whole compiler: it measures the SDK boundary.

## Method

`benchmarks/` is a native module (`bench.c`) plus a Lua driver
(`main.lua`).  For each case the driver collects garbage, runs 1,000,000
iterations and prints `os.clock()` time per operation.  Build and run:

```sh
lua5.4 compiler/tools/luanc.lua build compiler/interop/benchmarks/luanc.project.lua
./bench
```

Environment: this development machine (x86-64 Linux, `-O1`), gcc, one run.
Numbers vary with the machine, the optimizer and the background load; the
comparison between rows of the same run is what is meaningful.

## Results

| Case | ns/op | ops/s |
| --- | ---: | ---: |
| Lua no-op function | 12.1 | 82.7 M |
| C no-op function | 25.6 | 39.0 M |
| Lua `add` | 18.8 | 53.1 M |
| C `add` (two `luaL_checkinteger`) | 49.8 | 20.1 M |
| C `lua_newuserdatauv` (16 bytes) | 46.7 | 21.4 M |
| C `luaL_ref` + `lua_rawgeti` + `luaL_unref` | 154.0 | 6.5 M |

## Reading

- A C call costs about twice a Lua call: the trampoline copies the
  arguments onto the SDK stack, invokes the function and copies the
  results back.  That is the price of keeping the reference's stack
  discipline on a runtime whose C functions do not get a `lua_State` for
  free.
- Argument checks and userdata allocation dominate `add` and `newud`.
- References are registry-table operations; they are the most expensive
  of the common primitives.
- No optimization was attempted for these numbers.  They are a baseline
  to detect regressions, not a target.
