# Technical decisions

Every entry records the decision, the reason and the consequence.
Numbers are stable: code comments reference them (D-004, D-005).

## D-001 - Namespace the compiler under `luanc.*`

The mission proposed `compiler/src/frontend`, `compiler/src/backend`, ...
LuaNC instead uses `compiler/src/luanc/<stage>/...` so that `require`
names are unambiguous when the library is embedded in luamake, Studio or
another build system (`require("luanc.frontend.parser")`, never a generic
`frontend.parser` that could collide). The CLI lives in
`compiler/tools/luanc.lua`.

## D-002 - Slot-based CFG IR with named operands

A register/slot IR with one basic-block CFG per function, operands stored
by name (`dst`, `a`, `b`, `base`, `nargs`, `nres`, `target`, ...). Reasons:
it maps cleanly from the Lua semantics already modelled by the reference
stack convention, it is target independent, and named operands keep dumps
and passes readable. Opcode metadata carries may-fail/may-GC/branch/
terminator properties for the verifier and `--explain`.

## D-003 - C backend first

C was chosen before LLVM/x86-64/ARM64/WASM because it is portable,
inspectable, uses the toolchains luamake already knows, enables cross
compilation in CI, and lets the C compiler perform register allocation and
optimization while we focus on semantics. The IR does not depend on C.

## D-004 - Numeric literals keep their source text

The compiler must run on Lua 5.1-5.5 hosts, and 5.1/LuaJIT have no 64-bit
integer type. Instead of implementing big integers in the compiler, a
numeric literal carries `{kind = "int"|"float", text = <source text>,
value = <double approximation>}`. The C backend emits the exact literal
(wrapping hex through `UINT64_C`, decimal through `INT64_C`), and constant
folding only uses the approximation when it is provably exact. Lua 5.4
integer semantics are preserved for the full 64-bit range without
depending on the host's number type.

## D-005 - Captured locals are boxed heap cells

Lua upvalues are shared and survive their stack frame. Rather than
implementing open upvalues that point into the stack, every *captured*
local is stored in a heap cell (`lnc_upval`) from its declaration; reads
and writes go through `GETCELL`/`SETCELL`, and closures capture the cell.
Non-captured locals stay in plain slots. Consequences: correct sharing,
fresh cells per loop iteration, no stack-closing opcodes, and a small cost
only for captured variables.

## D-006 - `_ENV` is an ordinary variable in the main chunk

The main chunk starts with an implicit local `_ENV` bound to the global
table, so globals are `_ENV.name`, user `local _ENV = t` shadows it by
normal scoping, and closures capture it like any upvalue. This reproduces
the reference behavior without special-casing global access in the
resolver.

## D-007 - Multiple results follow the stack convention on a shared value stack

Calls use the reference convention (function at `base`, results overwrite
`base..base+nres-1`, `-1` means "all") with a `top` variable in functions
that need it. Register windows are carved from a value stack in the
runtime (not from the C stack), so an all-results call expands in place up
to the stack limit (`LNC_MAXSTACK`, the same kind of bound as
`LUAI_MAXSTACK`) instead of being capped by a fixed frame margin. Each
thread owns one such stack (D-013). It is a fixed maximum allocated when
the thread is created: growing it would move live register windows, and
generated code holds direct pointers into it. Lua calls remain C calls, so
recursion depth is additionally bounded by the C stack; the runtime
detects exhaustion and raises a normal "stack overflow" error (L-033).

## D-008 - Own implementation; no compiler code reuse

LuaAOT, Pallene, LuaJIT and Bun were studied as references only. No code
from them is vendored or linked (see docs/research.md). The compiler is
pure Lua; the only non-Lua component is the native runtime emitted
programs need, written for LuaNC in C.

## D-009 - Precise mark-and-sweep GC with weak tables

Precise roots (globals, registry, threads, frames, constant pools, temp
roots, error object, tail buffer) with a real cycle collector. Weak
tables (`__mode` keys/values) and ephemerons are integrated in the mark
phase, and `__gc` finalizers (reverse order, resurrection, state close)
run after the sweep. Short strings are interned in a weak table the
sweep cleans. `collectgarbage` accepts the reference arguments but `step`
performs a full collection: the collector is stop-the-world, not
incremental. The heap target after a collection is `LUANC_GCPAUSE`
percent of the live bytes (default 200, like the reference's pause);
`LUANC_GCSTATS=1` prints allocation and collection counters at exit.

## D-010 - Host portability separate from target language

The compiler sources avoid 5.4-only features (no `goto`, integer division
or bitwise operators in the compiler itself) so it runs on the Lua 5.1-5.5
families supported by TermLib. The *compiled language* is Lua 5.4; the
host version never changes language semantics. Other Lua versions will be
explicit targets later, never an accident of the host.

## D-011 - Strict mode first

Mode C (strict AOT) is the goal, so it is implemented first: no
interpreter in the artifact, no bytecode VM, no source at runtime. Bundle
and compat modes are designed but not implemented; the CLI accepts their
names and never silently downgrades a request.

## D-012 - The verifier is a hard gate

Every IR consumer runs `luanc.ir.verify` first. Structural bugs (bad slot,
missing terminator, dangling target, bad upvalue reference) abort the
compilation with an internal diagnostic instead of generating wrong C.
Unreachable blocks are warnings, not errors, because dead code is legal
Lua.

## D-013 - Coroutines run on separate C stacks; runtime state is per thread

Compiled Lua functions are ordinary C functions, so a `yield` deep inside
nested calls cannot return through the C frames without losing them.
LuaNC gives every coroutine its own C stack (`ucontext`/`swapcontext` on
POSIX, fibers on Windows) instead of turning compiled code into a
resumable state machine or embedding a bytecode interpreter. A `yield`
swaps back to the resumer and `resume` swaps in; the suspended C stack is
untouched, so pcall boundaries, `<close>` variables and C library frames
survive yields exactly as in the reference.

Implemented shape:

- Every thread is a GC object (`lnc_thread`) holding its execution state:
  frame chain, its own value stack (D-007), error jump chain,
  to-be-closed list, tail buffer, temporary roots and C stack bounds.
  While a thread runs, that state lives in `lnc_state` (the fields are
  copied there on resume and back on suspend); `lnc_state` keeps the
  global parts (heap, GC lists, registry, module tables, globals).
- The collector marks the running thread and the main thread as roots and
  follows reachable threads through values; marking a thread walks its
  saved state. Unreachable coroutines are collected like any other
  object, including cycles through closures and upvalues.
- C stacks are mmap'ed with a guard page (POSIX), 1 MiB by default
  (`LUANC_COSTACK`, in KiB, overrides it). The recursion guard measures
  the real stack pointer, so ASan's fake stack cannot distort it, and the
  ASan fiber hooks (`__sanitizer_start_switch_fiber`) annotate every
  switch.
- Semantics verified differentially against the reference: yield from
  nested functions, through pcall/xpcall, resume arguments and multiple
  results, errors (including that an uncaught error leaves pending
  `<close>` variables for `coroutine.close`, as the reference does),
  nested coroutines and the running/suspended/normal/dead states, closing
  suspended threads, shared closures, GC of unreachable threads and
  cycles, and non-yieldable boundaries (`table.sort` comparator, `gsub`
  replacement; yields in `__close` are allowed like the reference).

## D-014 - Native Dynamic: in-process native modules behind a versioned ABI

A program compiled in `dynamic` mode may consume new Lua code at run
time.  The chunk is compiled to a native shared object by the installed
LuaNC and loaded into the *same process and state*: one heap, one GC,
shared globals, tables, closures, upvalues, `_ENV`, coroutines and error
handling.  No interpreter and no second runtime copy are involved.

Two strategies were evaluated:

- **A - in-process shared modules (chosen for the prototype).** The host
  executable exports its runtime symbols (`-rdynamic`); a module is a
  PIC shared object that leaves every `lnc_*` symbol undefined and
  exports `lnc_dynabi()` (ABI version), `lnc_dyninit(state)` (constant
  pools as roots, once) and `lnc_dynopen(state, env, out)` (build the
  chunk closure on the host state).  ABI versioning is explicit: the
  host compares `lnc_dynabi()` before calling anything and refuses a
  mismatch.  Advantages: full `load` semantics (any Lua value crosses the
  boundary because there is one heap), shared closures and coroutines.
  Risks: the module is native code in the address space (same trust as
  any linked code), the header/state layout is ABI, and the code can never
  be unloaded safely.
- **B - external compilation plus an auxiliary process protocol.** Useful
  for build tools (a driver compiles a project out of process), but it
  cannot implement `load`: closures and tables cannot cross a process
  boundary without serialization limits, so it does not replace the
  semantics.  It stays an option for tooling, not for the runtime.

The cache identity is a content hash over the chunk bytes, the chunk
name, the ABI string, the *content* of every file named by the compiler
command (a rebuilt compiler at the same path invalidates it), the codegen
flags, the runtime signature, `CC`, and OS/architecture.  The runtime
signature is a hash of the runtime sources, compiled into the host
(`LNC_RUNTIME_SIG`) and exported by each module (`lnc_dynruntime()`): a
module built by a different runtime is refused before it can touch the
host state, and the ABI (`lnc_dynabi()`, currently `luanc-dynamic-6`) is
checked first.  The artifact is published atomically (module first,
checksum second, checksum only when the published file is the one this
process built) and accepted only when its full content hash matches the
recorded checksum (not a magic number).  The cache holds executable code,
so the directory must be private to the user (owned by them and not
group/world writable; created 0700) and is refused otherwise.  Hashes
protect integrity but do not authenticate provenance: loading a native
library means trusting its code, exactly like any linked library, and the
program decides when to call `load`.

The wrapper the compiler builds for a loader chunk
(`--load-chunk`) is `local _ENV = ... return function(...) <chunk>
end`: the environment is captured at load time, the loaded function's
varargs are exactly its caller's, and every `load` call creates
independent closures.  The loader writes the chunk as written and
`--chunkname` carries the reference's chunk id into diagnostics; a
chunk that does not compile is reported against the original source in
the reference's format (`chunkid:line: message near token`), not
against the wrapper.
Modules are linked with `-Bsymbolic`: without it ELF interposition binds
the module's own `lnc_unit_N_init` reference to the host executable's
copy and the module's constant pools stay empty (found by running
LuaMake natively).

**G13 update (same DYNABI 6).** On Linux x86-64 the dynamic loader no
longer starts a C compiler per chunk.  The host loads an in-process fast
compiler module (`compiler/src/luanc/backend/x64/fastlib.lua`, itself a
LuaNC dynamic module cached under `$XDG_CACHE_HOME/luanc/fastlib` and
keyed by ABI, runtime signature, compiler command content and source-tree
content).  Chunks and PUC 5.4 binary chunks are lowered to IR and emitted
as position-independent x86-64 machine code in `LNCJIT1` blobs; the
runtime maps a blob executable, applies pointer fixups to a 64-entry
helper table, creates the entry closure and unmaps the blob when its last
closure is swept.  The dynamic cache stores those blobs (with `.so`
filenames for compatibility) plus full-content checksums; publication
stays atomic.  A raw source chunk is now the main function itself with
`_ENV` as its first upvalue (no factory wrapper), matching the reference's
`debug.getinfo` and `debug.getupvalue`; `string.dump` emits an `LNCBIN1`
source snapshot (source kind 2) and `load` recompiles it.  The external C
toolchain path is retained as a fallback on non-x86-64 platforms or when
no fast compiler module is available.  The public `lnc_state`/`lnc_frame`
layout and tag values did not change, so `DYNABI` remains
`luanc-dynamic-6`; the runtime signature changed, so every existing
dynamic module and fastlib cache entry must be rebuilt.  Two additive
public declarations (`lnc_register_dump`, `lnc_dump_function`) support
`string.dump`; existing modules are unaffected by their presence.

## D-015 - Native library ABI: the same module interface

The Native Dynamic module interface is also the library ABI (NC4/NC7):
a compiled library is a shared object exporting `lnc_dynabi`,
`lnc_dyninit` and `lnc_dynopen` (or plain `lnc_*` functions for a C
extension), loaded into a host that owns the state.  Static libraries
are the same objects linked into the executable.  There is deliberately
no PUC-Lua C API compatibility claim: `lnc_value` is a tagged 16-byte
struct, not `lua_State`/`lua_State*` stacks, so a PUC C module cannot be
loaded without a compatibility layer that does not exist yet.  Userdata
is a runtime object type (`LNC_TFILE` is the first one); a general
`lnc_newuserdata` with metatables and `__gc` is the next step for C
extensions.

## D-016 - DYNABI 6 for the G12 frame, error-handler and GC state

G12.6 adds observable state layout and tag changes to the public header:
`lnc_state` gains the active error handler/depth (`errhandler`,
`errhandling`), tail-call pending state (`calltail`, `tailwhere`,
`tailframe`, `tailframe_valid`), step-progress and closing flag
(`gc_stepacc`, `gc_closing`); `lnc_threadstate` carries `errhandler` and
`errhandling` for suspended threads; `lnc_frame` gains `istailcall`;
`LNC_TLIGHT` is a new tag (with `type_meta` sized for it); and
`lnc_upval` no longer stores a per-cell `id` (upvalueid returns light
userdata).  These are internal fields, but the documented contract treats
the public header (`lnc_state`/`lnc_frame` layout and tag values) as part
of the Native Dynamic ABI, and the installed SDK manifest, `luanc
version`, and the ABI check of a loaded module all name that string.
Keeping `luanc-dynamic-5` would make the SDK version conflate two
incompatible layouts even though the runtime signature would still
refuse a mixed pair.  Both protections apply: `DYNABI` moves to
`luanc-dynamic-6` and every runtime signature changes with the sources.

The standalone compiler on this branch moved 5 -> 6.  The integrated
product's earlier pin was still at DYNABI 4 (`feat/quality-lab` record);
that is a separate product state and is not evidence that 6 is a move
from 4.  Interop and any installed SDK must take the runtime sources from
the new LuaNC pin and rebuild their modules; old modules are refused with
`incompatible native module ABI` when only the ABI differs or `the native
module was built with a different LuaNC runtime than this host` when the
runtime content differs.  The G12.6 runtime also changes the signature
hash implementation (word-grouped portable hash plus an identical C
helper inside LuaNC executables), so all pre-G12.6 dynamic caches are
invalidated by identity.

## D-017 - Bounded chunk cache and lightweight dynamic compile tier

The content-addressed chunk cache is bounded by `LUANC_DYNCACHE_BUDGET`
(allocated bytes, default 16 MiB; 0 disables persistence).  An oversized
cache is pruned once at startup; a full cache admits only entries that
fit (no per-chunk eviction churn: measured constructs otherwise rewrote
its whole budget for every unique chunk while peak disk stayed bounded).
The live JIT program index and unmapped programs keep only what reachable
closures require.  The C fallback obeys the same budget and unlinks an
unpersisted module after `dlopen`.  For small `-O1` chunk compilations the in-process JIT skips
the type pass and DCE (which only remove dead instructions and cost more
than they save for one-shot chunks); `-O2` keeps the full optimizer and
`LUANC_FAST_TIER_MAX=0` disables the lightweight tier.  The cache keeps
the legacy `.so`/`.hash` slot names for compatibility, but entries are
`LNCJIT1` blobs on the direct backends.

## D-018 - Shared IR, per-target direct emitters (x86-64 and AArch64)

The frontend, verifier, optimizer, binary undump translation, metadata
layout and 64-entry runtime helper ABI are target independent.  Direct
code generation lives in `backend/x64` and `backend/arm64`; each keeps
its data base and value-stack pointer in callee-saved registers (r12/r13
or x19/x20), calls the same helper table through a PC-relative/register
addressed slot, and maps `LNCJIT1` blobs with write-then-execute
protection (plus instruction-cache maintenance on AArch64).  Blob
version 3 carries a 72-byte descriptor including `lastlinedefined`; the
cache key includes architecture and target-specific JIT prefixes.  The
C-toolchain path remains the explicit fallback whenever a direct backend
is unavailable; Android/Apple platform JIT restrictions are not bypassed.

## D-019 - Per-state runtime loading policy

Compilation mode and runtime loading policy are separate. Native Dynamic
states preserve native loading by default; strict AOT remains loader-free.
Hosts may disable dynamic code per state, with guards before `load` reader
callbacks, file access from `loadfile`/`dofile`, and filesystem `require`,
plus a guard at `lnc_load_dynamic`. Preloaded modules remain available.
Interpreter mode is reserved and rejected until an in-process evaluator
exists; no native fallback is permitted. This policy is not a capability
sandbox, and `_ENV` is not process isolation. The added state field requires
DYNABI 7.

## D-020 - Opt-in link-time native module descriptor

Strict-AOT executables may link native C modules through an explicit
`--native-module NAME=LIBRARY` option. Each module exports the descriptor
function named `lnc_native_module_NAME_v1`, using the additive
`lnc_native_module_v1` descriptor and the existing `lnc_cfn` callback
contract. The generated host validates descriptor version, size, runtime ABI,
name and opener before registering it in `package.preload`; `require` then opens the
module in the current LuaNC state. Extra library dependencies are supplied
as `LUANC_NATIVE_LDFLAGS`.

This is an opt-in link-time interface for trusted code, not `package.loadlib`,
general userdata, a security boundary, or PUC Lua C API compatibility. The
library and descriptor remain resident for the process lifetime; per-state
module values belong to the `lnc_state` passed to the opener. The descriptor
has its own ABI version, so this additive declaration does not change
`lnc_state`, `lnc_frame`, tags or `lnc_value` layout and does not bump
DYNABI 7. Because the runtime header and signature change, preexisting
content-addressed runtime/module artifacts must still be rebuilt or rejected
by signature as usual. Default strict executables remain unchanged unless
the explicit option is supplied.
