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
| Differential tests against `lua5.4` | 20 programs passing |
| Multi-module projects (static `require`, manifests, assets) | implemented; 2 project tests passing |
| Standard library | base, string (with patterns), table, math, os, io (file handles), utf8, coroutine |
| `load`, `debug` | not yet (a strict-mode contract exists for `load`) |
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
lua5.4 tests/fuzz.lua --seed=1 --count=20   # deterministic differential fuzzing
lua5.4 tools/aot_audit.lua          # strict-AOT artifact audit
lua5.4 tools/selfhost_audit.lua     # self-compilation inventory
lua5.4 benchmarks/jit.lua           # direct JIT vs C backend/PUC/LuaJIT
```

`LUANC_OPTIMIZE=0|1|2` runs the corpus at another optimization level and
`LUANC_GCSTRESS=N` forces a full collection every N allocations to
surface missing GC roots.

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
