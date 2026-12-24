# LuaNC architecture

This document describes the implemented architecture and the intended
direction. Numbers and claims match `STATUS.md`; the rationale of each
choice is in `docs/decisions.md`.

## 1. Pipeline

```
source bytes
  -> luanc.frontend.lexer      tokens (line/col/byte offset)
  -> luanc.frontend.parser     AST (plain tables, fully positioned)
  -> luanc.semantic.resolve    bindings: locals/upvalues/_ENV, function records
  -> luanc.ir.lower            IR: one slot-based CFG per Lua function
  -> luanc.ir.verify           structural verification (hard gate)
  -> luanc.analysis.types      forward type inference (drives specialization)
  -> luanc.optimize.*         constant folding, MOVE folding, DCE, jump pruning
  -> luanc.backend.c.emit      C translation unit
  -> luanc.backend.c.build     cc -> native executable
```

Every stage is a separate module; `luanc.driver` only sequences them. The
CLI, the tests and future consumers (luamake, Studio) call the same
driver/library API.

## 2. Frontend

- **Lexer** follows `llex.c`: the numeral state machine consumes `1..2`
  as one malformed numeral, long brackets work for strings and comments,
  every 5.4 escape is decoded, newline pairs count as one line, and a
  leading shebang line is skipped.
- **Parser** is recursive descent over the complete 5.4 grammar with the
  reference binding powers. It enforces the return-is-last rule,
  assignment target validity, attribute names and a nesting limit
  (`MAX_DEPTH = 200`, the `LUAI_MAXCCALLS` equivalent).
- **AST** nodes are plain tables `{kind=..., line=..., col=..., ...}`;
  `frontend/ast.lua` documents every kind, walks acyclic annotated trees
  and never traverses binding metadata.
- **Resolver** annotates names with bindings and builds one function
  record per Lua function (parameters, locals with slots, upvalue
  descriptors, children). Globals are `_ENV.name`: the main chunk starts
  with an implicit local `_ENV`, so user `local _ENV = t` shadows it like
  in the reference. Upvalues are deduplicated by *source variable*, not by
  name, and every captured declaration is marked `captured`.

## 3. IR

The IR is register/slot based: each Lua function becomes a set of basic
blocks over a fixed slot file.

```
fn = { id, params, is_vararg, nslots, upvalues[], consts[], blocks[],
       has_cells, needs_top, slottypes, env_slot?, parent }
block = { id, instrs[], next?, intypes?, outtypes? }
instr = { op = "ADD", dst = 3, a = 1, b = 2, line = 7 }
```

Properties recorded by opcode metadata (`ir.OPS`): may-fail, may-GC,
terminator, branch. The representation stores:

- values and known/unknown types (`slottypes`, from analysis);
- basic blocks and control flow (`target`, `next` fallthrough);
- locals and captured variables (slots + `cells` for captured ones);
- calls with argument/result windows (`base`, `nargs`, `nres`, `-1` = all);
- multiple returns (`RETURN base -1`, `VARARG dst -1`, `SETLIST count -1`);
- table operations (`NEWTABLE`, `GET/SETTABLE`, `GET/SETFIELD`, `SETLIST`);
- side effects, may-fail and may-GC operations (metadata);
- suspension points (reserved: coroutines will mark `CALL` sites);
- specialized and generic paths: proven-integer operations emit wrapping
  int64 arithmetic, bitwise ops and direct comparisons; everything
  unproven keeps the generic checked path.

The verifier (`ir/verify.lua`) checks slot bounds, call windows, constant
and function references, jump targets, terminators/fallthrough, parent
upvalue references and unreachable blocks (warning). It is a hard gate:
the C backend never sees unverified IR.

## 4. Lowering conventions

- Locals keep resolver slots; temporaries are allocated after them and
  reset at statement boundaries.
- Captured locals are boxed (`NEWCELL`/`GETCELL`/`SETCELL`); a closure
  captures cells from its own frame (`cells[slot]`) or from its parent
  closure (`cl->upvals[i]`). This gives Lua's shared-upvalue semantics
  without open upvalues, and fresh cells per loop iteration.
- Calls follow the reference stack convention: function at `base`,
  arguments after it, results overwrite `base..base+nres-1`.
- `nres == -1` makes the generated code track `top`; `nargs == -1` reads
  `top - base - 1`.
- `and`/`or` lower to conditional branches. Numeric `for` uses
  `FORPREP`/`FORLOOP` with an exact port of the 5.4 overflow-safe counter
  logic. Generic `for` is desugared to ordinary calls while preserving
  the iterator/state/control slots.
- `goto`/`break` become CFG jumps; labels are resolved with the reference
  visibility and local-scope rules during lowering.

## 5. C backend

Each IR function becomes one C function:

```c
static int lnc_fn3(lnc_state *S, lnc_closure *cl, lnc_value *args,
                   int nargs, lnc_value *out, int outcap);
```

- The register file is `lnc_value *r`, a window carved from the runtime's
  shared value stack; the frame is registered with the GC
  (`lnc_pushframe`).
- Blocks become C labels; terminators and fallthrough become `goto`.
- Every IR operation becomes a concrete runtime call (`r[d] =
  lnc_add(S, r[a], r[b])`) - there is no opcode table and no dispatch
  loop in the generated code or the runtime.
- String constants live in a per-function static pool registered as a GC
  root; integer/float/boolean/nil constants are emitted as C literals
  preserving their Lua type and exact literal text.
- `S->where` is set to `file:line` before may-fail operations, so runtime
  errors carry the Lua source position.
- Register windows live on a runtime value stack (`LNC_MAXSTACK`
  slots, one per thread): all-results calls expand in place up to that
  limit, exactly like the reference's stack, instead of being capped by a
  fixed frame margin. The frame's `n` and the stack top are extended after
  such a call so the GC sees every result.
- Tail calls copy the callee and arguments to a runtime trampoline buffer
  and return a sentinel; the call driver loops, so `return f()` does not
  grow the C stack.

## 6. Native runtime (C)

- `lnc_value` is a 16-byte tagged value: nil, boolean, int64, double,
  string, table, function.
- Heap objects are GC-managed: strings, tables, closures, upvalue cells.
- Tables have an array part and an open-addressing hash part with
  tombstones (so `next` remains valid when the current key is deleted).
- A precise mark-and-sweep collector roots the globals, registry, frames
  (registers and cells), constant pools, temporary roots, error object and
  tail buffer. Cycles are collected.
- Arithmetic is an exact port of Lua 5.4 integer semantics (unsigned
  wrapping, floor division/modulo, logical shifts) with double fallbacks;
  mixed int/float comparisons are exact across the full 64-bit range.
- Metamethods are looked up per the reference rules; `__eq` requires the
  same metamethod on both operands.
- Errors use `setjmp`/`longjmp` per protected call; `pcall`/`xpcall`
  restore the frame list and value stack on unwind. The runtime never
  interprets Lua.
- Pending `<close>` variables are tracked in the state (not in frames),
  each value snapshotted in a heap cell, so error unwinding can close them
  in reverse order with the error object even after a `longjmp`; a failing
  `__close` replaces the error and the rest still close.
- Weak tables (`__mode` keys/values) and ephemerons are integrated in the
  mark phase; dead entries are cleared after ephemeron convergence.
- Threads: every coroutine is a GC object owning its execution state
  (value stack, frames, error chain, to-be-closed list) and a C stack
  (`ucontext` on POSIX, fibers on Windows; guard page, 1 MiB default).
  `lnc_state` holds the running thread's state; resume/yield swap states
  and switch stacks (D-013). The collector roots the running and main
  threads and follows reachable threads, so unreachable coroutines and
  cycles through them are collected.
- The standard library is a native subset (see README/limitations).

## 7. Modes

- **strict** (implemented): no interpreter, no VM, no source at runtime.
  Dynamic code loading is reported by `--explain` and will be a
  compile-time diagnostic once `load`/`require` exist in the runtime.
- **compat** (roadmap): same AOT core plus explicitly identified
  interpreter fallbacks, always reported.
- **bundle** (roadmap): executable carrying an interpreter for
  distribution; explicitly not AOT.

## 8. Whole projects (NC4 design)

A module graph feeds the same pipeline: each Lua module is compiled as a
function set, `require` is resolved statically where possible,
`package.loaded` becomes a runtime table, unresolved requires need a
manifest entry or produce a strict-mode diagnostic. Separate compilation
keeps per-module IR and C objects with an incremental cache. The luamake
package system remains the only package manager; LuaNC does not grow a
second one.

## 9. Direct native backends and self-hosting

The C backend remains the AOT code generator and the explicit fallback for
Native Dynamic.  For Native Dynamic on Linux x86-64, `luanc.backend.x64`
consumes verified IR and emits position-independent x86-64 machine code in
`LNCJIT1` version-3 blobs, mapped executable (RW then RX) and bound to a
64-entry helper table; data base and value-stack pointer live in
callee-saved r12/r13 with cached instruction encodings.  Linux AArch64
uses `luanc.backend.arm64` with the same IR, helper ABI, metadata and blob
container (AAPCS64, x19 data base/x20 frame window, W^X mapping with
instruction-cache synchronization).  The in-process fast compiler modules
(`x64/fastlib.lua`, `arm64/fastlib.lua`, LuaNC dynamic modules cached
under the fastlib cache) compile source and PUC 5.4 binary chunks without
starting a C compiler; `x64/undump.lua` translates the stock 5.4 binary
format to IR first.  The persistent chunk cache is bounded by
`LUANC_DYNCACHE_BUDGET` (default 16 MiB; 0 = memory-only), and program
mappings are released when their last closure is swept.  The C-toolchain
fallback remains for other targets.

The IR stays target independent; LLVM IR or WebAssembly can be added
without touching the frontend.  The compiler is written in Lua compatible
with 5.1-5.5 and compiles itself: stage 0 (hosted), stage 1 (native
compiler), stage 2 (native compiler compiling itself), then equivalence
and reproducibility checks.
