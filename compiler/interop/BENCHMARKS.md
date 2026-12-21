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
| Lua no-op function | 12.4 | 80.8 M |
| C no-op function | 26.4 | 37.9 M |
| Lua `add` | 18.0 | 55.4 M |
| C `add` (two `luaL_checkinteger`) | 50.5 | 19.8 M |
| C `lua_newuserdatauv` (16 bytes) | 54.5 | 18.4 M |
| C `luaL_ref` + `lua_rawgeti` + `luaL_unref` | 167.8 | 5.96 M |

Re-measured in I3 on the merged LuaNC runtime (the earlier I1 numbers were
12.1 / 25.6 / 18.8 / 49.8 / 46.7 / 154.0): the C-boundary costs moved a
little, the Lua costs stayed the same, and the qualitative reading below
did not change.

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

# LÖVE Native against conventional LÖVE

Different question, different rules: here the whole game runs on the
authentic engine, once with LuaJIT (the reference LÖVE) and once with
LuaNC.  Both runs use the same machine, the same software OpenGL
(llvmpipe under Xvfb), the same game and the same input script, so the
game and engine costs are shared and the difference is the Lua runtime
and the Lua <-> C++ boundary.

Method: `love/love_native_l2.sh` drives both builds with xdotool, then
prints, from each game's own state log:

- `startup <label> <s> to window`: wall time from launching the executable
  to the X window being mapped (coarse: includes process start and engine
  boot);
- `frame cost <label> <frames> frames in <s> = <ms>/frame`: the game's
  averaged `love.update + love.draw` time under load (the L2 game draws a
  canvas, a shader, physics and audio).

These are indicators from a shared CI runner, not a controlled benchmark:
the numbers vary with the runner's load, and a single run is not a
statistical result.  What they can show is the order of magnitude and
whether AOT is competitive on this workload; they cannot show that one is
faster in general.

Measured in the `love-native` job of run 50897655203 (ubuntu-22.04,
llvmpipe, the distribution's LÖVE 11.3 with LuaJIT as the reference):

| Metric | LOVE Native (LuaNC, LÖVE 11.5) | Conventional LÖVE (LuaJIT, 11.3) |
| --- | ---: | ---: |
| startup to window | 1.02 s | 1.02 s |
| frame cost (L2 workload) | 3.99 ms/frame (2238 frames) | 4.02 ms/frame (2224 frames) |

Reading: no meaningful difference on this workload.  The L2 frame is
dominated by the software OpenGL rasterizer and Box2D, so the Lua runtime
share is small; AOT is competitive here but is **not** claimed to be faster
than LuaJIT in general.  A workload that isolates Lua call cost (the SDK
microbenchmarks above) or a heavier game script would be the right way to
see the difference, and the numbers above cannot tell the engine versions
apart from the runtimes.

What is measured where:

| Cost | Source |
| --- | --- |
| game logic (Lua) | the L2 game, identical source in both runs |
| Lua <-> C++ calls | LÖVE's wrappers, called by the same game |
| engine (C++) | identical LÖVE source (11.5; the reference is the distribution's build) |
| runtime (Lua) | LuaJIT 2.1 vs LuaNC |

The reference comes from the distribution's LÖVE package, so its engine
version may differ from the pinned 11.5 tree (recorded in the CI log):
the game code and the rendering path are what is compared, not two
identical engine builds.
