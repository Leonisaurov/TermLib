# LuaNC roadmap (NC1 - NC8)

Status vocabulary: **done** (implemented and verified by a command),
**partial** (some capabilities implemented, the rest listed), **planned**
(design only). This file is the single place that answers "where are we".

## NC1 - Frontend bootstrap: done

- Lua 5.4 lexer in portable Lua: full token set, long brackets, all
  escapes, exact numeral state machine, CRLF pairs, shebang.
- Recursive-descent parser for the complete 5.4 grammar, including
  `<const>`/`<close>` attributes, goto/labels, method definitions and every
  call/table form.
- AST of plain positioned tables; structured diagnostics (file, line,
  column, stage); `--emit=ast`.
- Lexical scope resolution: locals, shadowing, upvalues with deduplicated
  capture chains, `_ENV` as an ordinary variable, const rules, vararg
  scoping, 200-locals limit.
- Positive and negative tests: `compiler/tests/test_lexer.lua`,
  `test_parser.lua`, `test_resolve.lua`.
- Host portability tested on Lua 5.4, 5.5 and LuaJIT; the compiled
  language is fixed to Lua 5.4 semantics regardless of the host.

## NC2 - First real native compilation: done (for the implemented subset)

- IR: slot-based CFG with named operands, opcode metadata, verifier,
  deterministic dumper (`--emit=ir`).
- C backend: direct C control flow per IR block, no opcode dispatch.
- Native runtime in C: tagged values, tables, strings, closures, cells,
  metatables, protected errors, GC.
- Real executables produced with `cc`; the differential programs match
  `lua5.4` byte for byte on stdout and exit codes.

## NC3 - Runtime and dynamic semantics: partial

Implemented and differentially tested: nil/booleans, int64 and double
(including wraparound, floor division/modulo, shifts, mixed comparisons),
binary strings, identity, tables with metatables, closures and shared
upvalues, varargs, multiple results, proper tail calls (trampoline),
metamethods (`__index`, `__newindex`, arithmetic, comparison, `__len`,
`__concat`, `__call`, `__tostring`, `__eq`, `__lt`, `__le`, `__close`),
`pcall`/`xpcall`, error propagation, mark-and-sweep GC with cycle
collection, the string pattern library, and the stdlib subset listed in
README.

Missing, tracked in `docs/limitations.md`: coroutines, weak tables,
finalizers, debug information and stack traces, userdata, file handles.

## NC4 - Whole projects: partial

Implemented: static module graph resolution for `require("literal")`
(transitively, deduplicated), each module compiled as an independent root
chunk with globally remapped function ids, one executable containing all
modules, a runtime module registry with `package.loaded`/`package.preload`
semantics, cached modules, circular-require detection, and a strict-mode
diagnostic for dynamic `require(...)` without a manifest.

Project manifests (`luanc.project.lua`, `luanc build`) add: explicit
inclusion of modules selected dynamically at run time (the set is closed
and fully compiled - no code generation at run time), static assets as
modules with byte-exact content, build configuration (main, root, output,
optimize, mode) and a reproducible whole-artifact cache keyed by the
compiler, flags, runtime sources and every module source.

Pending: per-module separate compilation and incremental linking (the
cache is at artifact level), distribution of libraries, C modules.
Contract sketch in `docs/contracts.md`.

## NC5 - Optimizer: partial

- Type inference over the IR and `--explain` reporting are implemented.
- Implemented pass: conservative constant folding (only exact integer
  arithmetic on small operands, boolean/nil folding, small-integer
  comparisons), MOVE-to-LOADK folding and jump threading. `-O0` disables
  IR optimizations.
- Not implemented: constant propagation across blocks, DCE, CSE, inlining,
  escape analysis, specialization, unboxing, loop optimization.
- Invariant already enforced by design: an unproven assumption keeps its
  runtime check, and optimizations may never change observable results
  (the differential corpus runs with optimizations enabled).

## NC6 - Backends and portability: partial

- C backend implemented. LLVM IR, direct x86-64/ARM64, WebAssembly are
  future backends sharing the same IR.
- Linux x86-64: compiled and executed locally.
- Linux ARM64 / Android / Termux / Windows / macOS / WASM: cross-compiled
  and emulated runs belong to CI (`.github/workflows/luanc.yml`); nothing
  is claimed until it has run.
- The C backend currently needs C99 with VLAs (gcc/clang); MSVC is a
  known gap.

## NC7 - Integration: partial

- Standalone CLI (`compiler/tools/luanc.lua`) and embeddable library
  (`require("luanc")`) exist.
- luamake integration (`luamake compile ...`) and Studio consumers are
  planned; the shared contracts are documented in `docs/contracts.md` and
  must be coordinated with the main luamake agent before touching shared
  components.

## NC8 - Self-hosting: planned

Long-term: stage 0 (compiler on the official interpreter), stage 1 (native
compiler produced by stage 0), stage 2 (stage-1 compiles itself),
equivalence and reproducibility checks, then luamake, TermLib, Notes, DB
Explorer, Log Viewer and Studio. Self-hosting is not claimed while the
native compiler still needs a Lua interpreter to run its own
implementation.
