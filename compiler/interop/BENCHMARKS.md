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

# Threads, channels and states (LÖVE Native vs conventional LÖVE)

The costs that only exist once a game uses the engine's threading: creating
and closing a thread state, moving data between states through a channel,
and coroutines.  `benchmarks/love/` is a small LÖVE game (`main.lua`,
`idle.lua`, `echo.lua`); the corpus runner builds and runs it unchanged:

```sh
compiler/interop/love/love_native_corpus.sh \
  <love-native> <love-src> <build> <work> compiler/interop/benchmarks/love
love compiler/interop/benchmarks/love            # the reference
```

Every case runs five times and reports the median with the min..max spread,
per operation.

| Case | LOVE Native (LuaNC, LÖVE 11.5) | Conventional LÖVE (LuaJIT, 11.5) |
| --- | ---: | ---: |
| Lua call | 14.5 ns | not measurable (LuaJIT optimizes the loop away) |
| Thread state create + body + join | 1674.5 us | 188.3 us |
| Channel round trip (push + demand) | 3.9 us | 5.6 us |
| Coroutine create + resume | 7.9 us | 0.13 us |
| Memory after 40 thread states, closed | 6.25 KB | 7.50 KB |

Measured on the development machine (Xvfb, llvmpipe, same game), one run
each, five repetitions.  The machine is shared and noisy (the thread row
moved 1.4..3.0 ms between repetitions); the ratios are the readable part,
not the third digit.

Reading:

- **Coroutines cost the C stack** (7.9 us vs 0.13 us): the stackful design
  (D-013) allocates a stack per coroutine; LuaJIT's are stackless.  A game
  that creates a coroutine per event is fine, one that creates thousands
  per frame is not.
- **A thread state is ~9x more expensive than under LuaJIT** (1.7 ms): each
  state runs `luaL_openlibs`, the AOT registry setup, and the requires a
  thread needs.  The registry setup initializes *every* constant pool of
  the executable, not only the modules the thread loads - the next
  optimization is per-unit lazy initialization (`lnc_aot_pool` growing the
  outer array, `lnc_unit_N_init` guarded by its own pool), and this row is
  how its effect would be measured.  It is not a correctness problem: the
  pool contents belong to the state and are freed at close.
- **Channel traffic is comparable** to LuaJIT's (both go through the same
  C++ Channel with Variant copies; the difference is inside the noise).
- **Memory does not grow with the number of states**: after 40 closed
  states the live heap is what one open state needs (the AOT pools are
  per state and freed at close).

# Sizes (I4)

The shipped artefacts, measured on this checkout (`dist.lua` and
`tools/install_sdk.sh`):

| Artefact | Size |
| --- | ---: |
| Compiler distribution tarball (`luanc-0.1.0-alpha.1-linux-x86_64.tar.gz`) | 833 KB compressed |
| Compiler distribution, staged | 3.0 MB (2 880 127 bytes) |
| Installed SDK prefix (`install_sdk.sh`) | 1.5 MB (1 162 670 bytes) |
| A LOVE Native executable + engine library | the engine dominates: tens of MB depending on build type (Release, stripped or not); the game code is a few hundred KB of machine code |

The SDK prefix is what a game project links against; the compiler is only
needed to build, never to run the AOT artifact (`audit_love_native.sh`).

# Lazy AOT constant pools (I5.4)

Each compiled function now creates its constant pool on first use (D-016), so
a state pays only for the functions it runs.  Measured with the LOVE
benchmark (`benchmarks/love`, thread create+join), alternating the two
executables built from the same engine and host, five runs each:

| Case | Eager pools (before) | Lazy pools (after) |
| --- | ---: | ---: |
| thread create+join, median of 5 | 684 us/op | 349 us/op |

The per-run dispersion is wide (the host is shared; the benchmark prints its
own min..max), but the ranges do not overlap: 640..754 before, 101..366
after.  Every other case of the benchmark stays in its noise band, so the
change is a win on state creation and not a cost on calls (the entry guard is
one predictable branch).

Memory follows the same rule: a state allocates `(nconst + 1)` values for each
function it actually calls, instead of every pool of the program; a thread
state that runs an idle body no longer carries the game's whole constant
table.  Pools are still per state, rooted at creation and freed at close
(`lnc_aot_pool`), so isolation and restart are unchanged.
