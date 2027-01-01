# LuaNC - Lua Native Compiler

LuaNC is the native compiler of the TermLib ecosystem: it takes ordinary
Lua 5.4 source and produces a native executable. You write plain Lua - no
annotations, no dialect, no new syntax.

It is not a wrapper around an existing compiler and it does not embed a
Lua interpreter in strict mode. The compiler itself is written in portable
Lua (5.1 through 5.5 hosts); the native runtime needed by the generated
executables is written in C.

```
Lua source -> lexer -> parser -> AST -> scope resolution -> IR (CFG)
           -> verification -> type analysis -> C backend -> cc -> executable
```

## Status (this branch)

| Area | State |
| --- | --- |
| Frontend: Lua 5.4 lexer, parser, AST, scope resolution | implemented |
| IR: slot CFG, verifier, dumper, type inference, `--explain` | implemented |
| Backend: C emitter + native runtime | implemented (Linux/POSIX) |
| Native executables without a Lua VM | implemented (mode C, strict) |
| Differential tests against `lua5.4` | see current corpus and CI logs; counts change by revision |
| Multi-module projects (static `require`, manifests, assets) | implemented; see project test runner |
| Standard library | base, string (with patterns), table, math, os, io (file handles), utf8, coroutine |
| `load` | runtime loading is implemented in Native Dynamic; experimental IR loading is a bounded opt-in subset |
| `debug` | implemented with documented Lua 5.4 differences in [docs/limitations.md](docs/limitations.md) |
| Self-hosting | stage 2: a native compiler rebuilds itself byte-identically |
| Bundle / compat modes, LLVM/WASM backends | roadmap |

See [STATUS.md](STATUS.md), [ROADMAP.md](ROADMAP.md) and
[docs/limitations.md](docs/limitations.md) for the precise, evidence-based
state. Nothing is marked done without a command and its output.

## Quick start

From `compiler/`:

```sh
# compile and link a native executable
lua tools/luanc.lua compile examples/hello.lua -o hello
./hello

# inspect the intermediate representations
lua tools/luanc.lua compile examples/hello.lua --emit=ast
lua tools/luanc.lua compile examples/hello.lua --emit=ir
lua tools/luanc.lua compile examples/hello.lua --emit=c -o hello.c

# build a project from a manifest (modules, assets, reproducible cache)
lua tools/luanc.lua build luanc.project.lua

# what stayed dynamic and why
lua tools/luanc.lua compile examples/hello.lua --emit=c --explain
```

Any Lua host works: `lua`, `lua5.4`, `lua5.5`, `luajit`.

## Dynamic loading policies

`--aot=strict` is the default. It produces an executable without an embedded
Lua VM or dynamic loader; source that requires dynamic loading is rejected at
compile time. `--aot=dynamic` keeps the established native loader as its
default. Dynamic executables require the LuaNC compiler and the platform's
supported toolchain at run time to compile newly loaded chunks.

An experimental, in-process IR interpreter can be included when building a
dynamic host. It is separately enabled at build time and selected per runtime
state:

```sh
# Build this host with the experimental IR loader compiled in.
LUANC_EXPERIMENTAL_IR_INTERP=1 lua tools/luanc.lua compile game.lua \
  --aot=dynamic -o game

# Opt into interpretation for dynamic load() calls in this process.
LUANC_LOAD_POLICY=interpreter ./game
```

An installer for a source-enabled Native Dynamic distribution can move the
first-use frontend build out of application startup by running this once as
the target user:

```sh
luanc prebuild-fastlib
```

The command builds a tiny interpreter-enabled probe and exercises the normal
in-process loader, which places the matching fastlib in that user's private
content-addressed cache. The cache key includes the target architecture,
dynamic ABI, runtime signature, compiler command/binary identity, and compiler
source tree. A later host with the same identity reuses it; an invalid
runtime-managed cache entry is removed and rebuilt when its matching sources
are present. An explicit `LUANC_FASTLIB` override remains fail-closed if it
cannot be loaded. This is a per-user install-time warmup, not a packaged
standalone compiler: it still needs the matching compiler sources and C
toolchain while prebuilding, and it does not remove native compiler
requirements for the default Native Dynamic policy.

The default policy remains native when `LUANC_LOAD_POLICY` is unset. A
fail-closed experimental JIT policy is also available on Linux x86-64 and
AArch64:

```sh
LUANC_LOAD_POLICY=jit ./game
```

In JIT policy, each loaded chunk starts in the IR evaluator. Only the
documented pure numeric subset promotes after three successful calls; other
accepted chunks stay interpreted. The JIT is an optional tier for that subset,
not LuaJIT compatibility or a general speed guarantee. For games, one state
can load a pure numeric helper and an effectful event script into the same
explicit environment: the helper can promote while the event script remains
interpreted. See
[docs/RUNTIME_LOADING_POLICY.md](docs/RUNTIME_LOADING_POLICY.md) for an
embedding example and policy behavior, and
[docs/IR_EVAL_COMPATIBILITY.md](docs/IR_EVAL_COMPATIBILITY.md) for the tested
interpreter subset and unsupported cases.

The explicit `_ENV` passed to `load` controls global name lookup. It is not a
security sandbox: it does not isolate native functions, C state, memory use,
or process resources. The experimental interpreter/JIT subset is not general
Lua 5.4 compatibility. Unsupported source and binary chunks fail rather than
silently switching to native compilation.

## Tests

```sh
lua5.4 tests/run_tests.lua          # unit tests (frontend, IR, codegen)
lua5.4 tests/run_differential.lua   # compile + compare against lua5.4
lua5.4 tests/run_project_tests.lua  # multi-module projects
lua5.4 tests/run_ecosystem_tests.lua # genuine TermLib modules, compiled
lua5.4 tests/run_selfhost.lua       # the compiler's own modules, compiled
lua5.4 tests/run_dynamic_tests.lua  # Native Dynamic JIT, binary chunks, lifetime
lua5.4 tests/run_dynamic_cache_tests.lua  # cache identity/budget/ABI contracts
lua5.4 tests/run_jit_backend_tests.lua    # x64/AArch64 embedded-blob harness
LUANC_EXPERIMENTAL_IR_INTERP=1 lua5.4 tests/run_ir_load_tests.lua # experimental generated-host path
lua5.4 tests/run_luamake_tests.lua        # LuaMake integration
lua5.4 tests/run_dist_tests.lua           # installable archive in a clean prefix
lua5.4 tests/fuzz.lua --seed=1 --count=20   # deterministic differential fuzzing
lua5.4 ../compiler/tools/aot_audit.lua      # strict-AOT artifact audit
lua5.4 ../compiler/tools/selfhost_audit.lua # self-compilation inventory
lua5.4 benchmarks/jit.lua           # direct JIT vs C backend/PUC/LuaJIT
```

`LUANC_OPTIMIZE=0|1|2` runs the corpus at another optimization level and
`LUANC_GCSTRESS=N` forces a full collection every N allocations to
surface missing GC roots.

For the generated-host IR loader test, set
`LUANC_EXPERIMENTAL_IR_INTERP=1` while the test builds its dynamic host. The
runner can also use `LUANC_IR_RUN_GCSTRESS=1` to stress the already-built host
without forcing slow GC during the frontend build.

The differential runner needs a reference interpreter (`LUA` env var,
default `lua5.4`) and a C compiler (`CC`, default `cc`). Cross-execution in
CI uses `LUANC_RUNNER` (for example `qemu-aarch64 -L /usr/aarch64-linux-gnu`).

## Layout

```
compiler/
  README.md  ROADMAP.md  ARCHITECTURE.md  STATUS.md  HANDOFF.md
  docs/          research, decisions, limitations, contracts
  src/luanc/     the compiler library (pure Lua)
    frontend/    lexer, parser, AST, diagnostics
    semantic/    scope resolution, _ENV, upvalue capture
    ir/          IR model, lowering, verifier, dumper
    analysis/    type inference, --explain
    optimize/    constant folding, DCE with liveness
    backend/c/   C emitter, build driver, native runtime
    backend/x64/ direct x86-64 Native Dynamic backend + fast compiler
    backend/arm64/ direct AArch64 Native Dynamic backend + fast compiler
  tests/         unit tests + differential corpus
  benchmarks/    comparative measurement harness (not promises)
  examples/      small compilable programs
  tools/luanc.lua  CLI entry point
```

The mission's proposed tree (`src/frontend`, `src/backend`, ...) was
adjusted to namespace every module under `luanc.*`; see
[docs/decisions.md](docs/decisions.md), D-001.

## Compilation modes

The mode is selected with `--aot=`:

- **A - bundle** (`--aot=bundle`): executable carrying an interpreter and
  the program. A compatibility reference, explicitly *not* AOT. (Roadmap.)
- **B - compatible AOT** (`--aot=compat`): reaches as many functions and
  modules as possible while allowing documented interpreter fallbacks.
  (Roadmap; every fallback must be reported.)
- **C - strict AOT** (`--aot=strict`, current default and the goal):
  the executable runs without a Lua interpreter, JIT, bytecode VM or Lua
  source. Unresolvable dynamic code is a compile-time diagnostic.
- **D - Native Dynamic** (`--aot=dynamic`): strict plus a loader that
  compiles new chunks at run time and executes them natively in the same
  state (see `docs/contracts.md` and D-014).  On Linux x86-64 and Linux
  AArch64 the in-process fast compiler emits target machine code in
  `LNCJIT1` version-3 blobs mapped by the host; other targets use the
  C-toolchain module fallback.  The persistent chunk cache is bounded by
  `LUANC_DYNCACHE_BUDGET` (default 16 MiB; 0 = memory-only).
  Needs a LuaNC compiler and, for the fast compiler module or fallback,
  a C toolchain; produced executables are not self-contained.

Today `strict` and `dynamic` are implemented; `bundle` and `compat` are
accepted by the option parser and documented as pending, never silently
downgraded.

The opt-in link-time Raylib bridge is described in
[`docs/RAYLIB_BRIDGE.md`](docs/RAYLIB_BRIDGE.md). It is a small strict-AOT
binding, not a general Lua C API or dynamic module system.

## Design principles

1. The user writes conventional Lua 5.4. No required annotations.
2. The compiler stays pure Lua: no FFI or native modules in TermLib or
   luamake. The generated program's runtime is a separate C library.
3. A wrong type inference must never become undefined behavior: the
   runtime representation is always a tagged value and every unproven
   assumption keeps its check.
4. The official interpreter is the behavioral oracle; differential tests
   decide.
5. No hidden interpreter: strict-mode artifacts contain no opcode
   dispatch loop.
