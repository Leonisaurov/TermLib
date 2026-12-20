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
collection and weak tables/ephemerons, coroutines on separate C stacks
(D-013), `__gc` finalizers, the string pattern library, and the stdlib
subset listed in README.

Missing, tracked in `docs/limitations.md`: debug information and stack
traces, userdata and C modules, run-time code loading (strict contract;
the `dynamic` mode implements a native loader, G4.3).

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

Separate compilation (G3.3): one translation unit per module, a
content-addressed object cache and incremental linking; a corrupt cached
object is rejected, and clean rebuilds are byte-identical.

Pending: distribution of libraries, C modules.

Native Dynamic (G4.3): in `dynamic` mode a program compiles new chunks at
run time into native shared modules loaded into the same state (D-014),
and `load("literal")` is resolved ahead of time (G4.2).
Contract sketch in `docs/contracts.md`.

## NC5 - Optimizer: partial

- Type inference over the IR (per-instruction operand types at the
  dataflow fixed point) and `--explain` reporting are implemented.
  `--explain` shows specialized vs unspecialized operations, the reason
  each stayed dynamic and how many tag-check pairs were removed.
- Implemented passes: conservative constant folding, MOVE-to-LOADK
  folding, jump pruning and CFG normalization, dead code elimination over
  CFG liveness, and type-proven integer specialization in the C backend
  (wrapping arithmetic, bitwise ops, comparisons). `-O0` disables all of
  them and emits the generic checked path.
- `-O2` adds copy propagation and block-local common-subexpression
  elimination for pure proven-integer computations (`optimize/cse.lua`),
  with conservative invalidation at calls, redefinitions and scrubbed
  slots. Measured on the corpus: total 938.8ms at -O1 vs 851.9ms at -O2
  (PUC Lua 1025.3ms), median of 5 runs - environment-dependent numbers,
  see `benchmarks/README.md`.
- Not implemented: inlining, escape analysis, unboxing, loop
  optimization, SSA. `-O3` currently runs the same passes as `-O2`
  (documented; no fictitious levels).
- Invariant already enforced by design: an unproven assumption keeps its
  runtime check, and optimizations may never change observable results
  (the differential corpus runs at -O0, -O1 and -O2).

## NC6 - Backends and portability: partial

- C backend implemented. LLVM IR, direct x86-64/ARM64, WebAssembly are
  future backends sharing the same IR.
- Linux x86-64: compiled and executed locally.
- Linux ARM64: cross-compiled and executed under QEMU in CI. This is
  GNU/Linux ARM64, not Android/Bionic.
- Android / Termux, Windows, macOS, WASM: no validated run yet; anything
  cross-compiled or emulated belongs to CI (`.github/workflows/luanc.yml`)
  and nothing is claimed until it has run.
- The C backend needs a C99 compiler (gcc/clang); MSVC is not audited yet.

## NC7 - Integration: partial

- Standalone CLI (`compiler/tools/luanc.lua`) and embeddable library
  (`require("luanc")`) exist.
- luamake integration (`luamake compile ...`) and Studio consumers are
  planned; the shared contracts are documented in `docs/contracts.md` and
  must be coordinated with the main luamake agent before touching shared
  components.

## NC8 - Self-hosting: stage 2 reached

- The self-compilation inventory (`tools/selfhost_audit.lua`) parses the
  compiler's own sources and cross-checks every used name against what the
  native runtime provides: the library has no gaps.
- `tests/run_selfhost.lua` compiles the authentic lexer, parser, verifier
  (frontend + resolver + lowering) and the whole frontend + optimizer + C
  generator into native executables, and their output is byte-identical
  to the interpreted run. No module is reimplemented in C.
- `compile_exe.lua` closes stage 1 end to end: a natively compiled compiler
  compiles a program (invoking the system C compiler through the real
  driver), runs the result and prints its output.
- Stage 2/3 (`selfhost/stage2/rebuild.lua`): a native compiler compiles the
  full compiler sources (resolved from the source tree at run time) and
  rebuilds itself; the rebuilt compiler (stage2) and the one it produces
  (stage3) are byte-identical executables that emit the same C and compile
  working programs. The real CLI is also compiled natively and used as the
  compiler. No Lua interpreter runs any of these stages - only the C
  toolchain is external.
- Remaining: stage-3 comparison against stage-2 across environments
  (the test already checks byte identity on one host). The distribution
  CLI rebuilds itself byte-identically, and static resolution of
  `load("literal")` plus the Native Dynamic loader cover projects that
  load code at run time.
