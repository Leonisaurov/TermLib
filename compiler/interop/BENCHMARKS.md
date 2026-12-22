# Initial SDK benchmarks

A microbenchmark of the operations a native module performs most often.
It is not a claim about the whole compiler: it measures the SDK boundary.

## Method

`benchmarks/` is a native module (`bench.c`) plus a Lua driver
(`main.lua`).  For each case the driver collects garbage, runs 1,000,000
iterations, repeats that five times and prints the median with the
min..max spread (a single run on a shared machine is not a result).
Build and run:

```sh
lua5.4 compiler/tools/luanc.lua build compiler/interop/benchmarks/luanc.project.lua
./bench
```

Environment: this development machine (x86-64 Linux, `-O1`), gcc, five
repetitions.  Numbers vary with the machine, the optimizer and the
background load; the comparison between rows of the same run is what is
meaningful.

## Results

| Case | Median ns/op | Min..max | ops/s |
| --- | ---: | ---: | ---: |
| Lua no-op function | 12.0 | 11.9..12.2 | 83.2 M |
| C no-op function | 25.4 | 25.2..25.5 | 39.3 M |
| Lua `add` | 18.8 | 18.7..18.8 | 53.2 M |
| C `add` (two `luaL_checkinteger`) | 50.0 | 48.8..50.4 | 20.0 M |
| Lua method (`t.field`) | 27.4 | 26.7..27.6 | 36.5 M |
| C `lua_newuserdatauv` (16 bytes) | 47.5 | 47.2..47.7 | 21.1 M |
| C `luaL_ref` + `lua_rawgeti` + `luaL_unref` | 165.9 | 164.4..171.3 | 6.03 M |
| C function with a string argument | 37.4 | 37.3..37.6 | 26.8 M |
| Lua table insert (`t[i] = i`) | 7.1 | 7.0..10.9 | 141.5 M |
| Lua `pcall` | 32.0 | 31.3..32.2 | 31.2 M |
| Lua coroutine create + resume | 7480.9 | 7330.5..7681.3 | 0.134 M |
| Lua closure create + call | 26.2 | 26.0..26.6 | 38.2 M |
| Lua `string.format("%d")` | 142.1 | 139.9..151.7 | 7.04 M |

Measured in I4 on the merged LuaNC runtime with five repetitions.  The
spread is narrow (under 2% except for the table insert, whose first
repetition pays for growing the table), so the medians are stable enough
to compare rows; they are still one machine.

The coroutine row is the one real cost of the stackful design: each
coroutine gets its own C stack, so create+resume is two orders of
magnitude more expensive than a function call.  A game creating a
coroutine per event (not per frame) is fine; one creating thousands per
frame would not be.  This is a measured property of the design (D-013),
not a regression.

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
