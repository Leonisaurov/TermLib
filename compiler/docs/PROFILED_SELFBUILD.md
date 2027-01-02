# LuaNC self-build profiling

This report records one Linux x86-64 native self-build comparison. It is
specific to the compiler source and host below; it is not a general LuaNC
performance claim.

## Phase trace

The compiler's existing `LUANC_DYNPROFILE` output now includes parsing and
resolution, optimization subpasses, C emission, object cache key/lookup/copy/
hash/restore, and C compiler/link wall time. `os.clock` phases are process
CPU time; `cc` and `link` are measured as wall time in their subprocess.
Profiling is opt-in. The profile writer flushes before the C backend's shell
timer appends its record, avoiding mixed lines from two file writers.

Host/toolchain: Linux x86-64, kernel 6.18.64, GCC 14.2.0, PUC Lua 5.4.9.
The traced command compiled the compiler's own CLI with its warmed object
cache:

```bash
LUANC_CACHE=/tmp/luanc-phase-profile/cache \
LUANC_DYNPROFILE=/tmp/luanc-phase-profile/warm-v4.log \
./luanc-profiled-v4 compile tools/luanc.lua --root src -o luanc-profiled-v4
```

One traced run took 7.090 s wall. It recorded 27 parsed modules (384 ms
combined) and 27 resolved modules (105 ms combined); the full frontend phase
was 861 ms. Lowering was 290 ms. Optimization was 2.640 s, including 2.293 s
in DCE: 1.260 s liveness, 669 ms pruning, and 146 ms effects analysis. C
emission took 1.045 s. The backend restored 31 objects; those restores used
68 ms copy and 27 ms SHA-256 time in the traced run. No `cc` phase was
recorded because all object units were cache hits. Linking took 213 ms wall.
The phase timers are nested and profiling itself adds work, so their values
should not be summed as wall time.

The trace falsified cache restore as the dominant warm cost for this
self-build. The repeated full CFG liveness scans in DCE were the largest
measured subphase. DCE now uses a predecessor worklist: blocks are initially
visited in reverse order, and a block's predecessors are revisited only when
its live-in set grows. Live sets remain monotone; the transfer function and
instruction-removal rules are unchanged.

## Matched warm self-build A/B

The baseline executable had the full-scan DCE implementation; the candidate
had the predecessor worklist. Both used the same compiler source snapshot,
GCC 14.2.0, compile options, input, and independent warmed object caches.
Each sample ran the native CLI to compile `tools/luanc.lua` with
`--root src -o self-cli`, then ran the resulting CLI's `version` smoke. Five
counterbalanced paired blocks were run in the order shown:

| Block order | Baseline wall | Worklist wall |
| --- | ---: | ---: |
| worklist, baseline | 6.555 s | 5.601 s |
| worklist, baseline | 6.946 s | 5.825 s |
| worklist, baseline | 5.894 s | 6.467 s |
| baseline, worklist | 7.003 s | 6.678 s |
| worklist, baseline | 7.241 s | 7.163 s |

The sampled medians were 6.946 s baseline and 6.467 s worklist (6.9% lower
for this batch); ranges overlapped (5.894–7.241 s and 5.601–7.163 s). Every
self-build output had SHA-256
`91647b1e99feaf40307b7ebc02820fd2278da03d7a3198bf8b3877fad2e2eba3` in both
variants, and each reported `luanc 0.1.0-alpha.1 (native dynamic abi
luanc-dynamic-7)`. A separately compiled 100-iteration smoke printed
`phase-smoke\t5050` in both variants; executable SHA-256 was
`8fb676945f5b79c7498e00d4bcc8b9cf55a8bbc947a14297c9326190bdc21bdf` and
stdout SHA-256 was
`06e497fcb08aaed9defc4621fb35e8fe2afeec1deca106ba96a548518e74fedd` for
both. The suite also passed all 104 compiler tests after the change.

This small batch supports keeping the worklist change for this compiler
self-build; the overlapping ranges do not establish a general speedup.

## DCE differential and queue bound

The worklist regression in `tests/test_optimizer.lua` compares the production
pruner with a test-only copy of the former full-scan liveness fixed point.
Both start from independently lowered, unoptimized IR; only the liveness
scheduler is substituted. It compares the final human-readable IR for nested
loops/back edges, chained diamond joins, a `goto`-unreachable local, nested
closures with a mutable capture, effectful calls and potentially failing
arithmetic, and a generated CFG with 96 diamonds inside a loop. The latter
exercises repeated propagation over a larger cyclic graph. The full local PUC
Lua 5.4.9 compiler suite passed 105/105 after adding this test.
LuaJIT 2.1 also passed the focused differential and full 105-test suite.

The queue is now a circular buffer with capacity equal to the number of CFG
blocks. `queued` ensures each block has at most one pending entry; each pop
clears its buffer slot before processing. This replaces the previous
append-only queue, which retained every historical enqueue until liveness
returned. Storage is therefore bounded by the CFG size even if a cyclic graph
re-enqueues blocks repeatedly. The differential test confirms the bounded
queue produces the same pruned IR as full-scan liveness on seven fixtures,
including a CFG with an explicit self-edge.

As an independent native behavior check, the prior full-scan self-hosted CLI
and worklist self-hosted CLI compiled the same strict-AOT fixture containing
nested loops, branches, a mutable captured variable, and a protected failing
arithmetic expression. Both executables printed `6\t7\t11\tfalse`, matching
PUC Lua 5.4.9 byte-for-byte. The two native executable hashes were identical
(`0a8ddea882fb3015cc80202e7ff87af995e3c397d9362fa2e9c3013e5c1a8fce`); both
stdout hashes were identical
(`96d8cbf4bd4ac036f89489999494c1f59e42cf13752c99ac2665ef26b95139f1`).
This executable comparison used the already-built baseline and worklist
variants; the current circular-buffer storage change is separately checked
against full-scan IR by the unit test.

## Lua 5.1 test compatibility

The Lua 5.1.5 CI job exposed a pre-existing reference-test issue: the IR
subset test called the Lua 5.2+ four-argument `load(source, name, mode,
environment)` API. That exact test blob was identical at the pre-streaming
parent and the PR head. The test now uses `loadstring` plus `setfenv` on Lua
5.1/LuaJIT, and keeps `load(..., "t", env)` for newer Lua. The fix is test
compatibility only; it does not change compiler behavior.
