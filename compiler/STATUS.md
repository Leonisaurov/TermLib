# LuaNC status

Updated for branch `feat/lua-native-compiler` in the independent worktree
`../TermLib-luanc`. See `git log` for the exact HEAD; this file describes
what is verified today, not a promise.

## What works today

- Full Lua 5.4 syntax: lexer + parser + AST (all grammar constructs).
- Scope resolution with `_ENV`, shadowing, upvalue capture chains,
  `<const>` enforcement and vararg rules.
- IR: slot-based CFG per function, verifier (hard gate), deterministic
  dumps, type inference, `--explain`.
- C backend: direct C code per IR operation, no dispatch loop.
- Native runtime in C: tagged values, int64/double semantics, strings,
  tables, closures/cells, metatables, protected calls, mark-and-sweep GC.
- Native executables on Linux x86-64 (gcc and clang).
- Multi-module projects: static `require("literal")` graph, `package.loaded`,
  cached modules and circular-require detection.
- Standard library subset: base, string (including the full pattern
  library: find/match/gmatch/gsub), table, math, os
  (clock/time/date/getenv/exit), io.write/flush/read.

## Evidence (commands and results)

- `lua5.4 compiler/tests/run_tests.lua` -> 64 passed, 0 failed.
- Same suite on Lua 5.5 and LuaJIT -> 64 passed, 0 failed each.
- `lua5.4 compiler/tests/run_differential.lua` (compiles each program and
  compares stdout + exit code with lua5.4) -> 19 passed, 0 failed:
  values, arithmetic edges, control flow, functions (tail calls), tables,
  strings, metatables, errors, GC/cycles, multiple results (including
  thousands of results through calls, constructors, pcall and tail
  chains), goto, closures, string patterns, `<close>` (order, error
  unwinding, failing `__close`, xpcall, break/goto, generic for,
  captured variables, non-closable values), file handles + utf8 + os,
  binary strings with embedded zeros, and weak tables/ephemerons.
- `lua5.4 compiler/tests/run_selfhost.lua` -> 10 passed, 0 failed: the
  authentic lexer, parser, verifier (frontend + resolver + lowering), the
  whole frontend + optimizer + C generator, and a natively compiled
  compiler that compiles and runs programs end to end, all producing
  byte-identical output to the interpreted versions.
- `lua5.4 compiler/tools/selfhost_audit.lua` -> the compiler library has
  no runtime gaps (tools/tests may use host-only io.popen/package.path).
- `lua5.4 compiler/tools/aot_audit.lua` -> strict-AOT audit passed (no Lua
  library or VM symbols, no opcode dispatch in the generated C, no source
  embedded, correct output from an empty environment, compiled functions
  present in the disassembly).
- `lua5.4 compiler/tests/run_project_tests.lua` -> 2 passed, 0 failed:
  a five-module project (shared modules, module functions, closures kept
  across requires) and a circular-require project whose failure mode
  matches the reference on stdout and exit code.
- `compiler/examples/hello.lua` compiled and executed: prints
  `hello, LuaNC` like the interpreter.
- GitHub Actions run 50464431841 (branch `feat/lua-native-compiler`,
  `.github/workflows/luanc.yml`): all 10 jobs passed - unit tests on Lua
  5.1.5/5.2.4/5.3.6/5.4.9/5.5.1/LuaJIT, native differential with gcc and
  clang, strict-artifact check (no Lua library or VM symbols), ASan+UBSan
  differential, and aarch64 cross execution under QEMU user emulation.
  The aarch64 result is emulated, not hardware.

## Performance

Honest current numbers in `benchmarks/README.md`: the native executable is
between 0.15x and 0.82x of PUC Lua on the sample benchmarks and below
LuaJIT, because every operation is the generic checked runtime path.
Closing that gap is NC5 (specialization/unboxing/inlining); no result is
promised before it is measured.

## Platforms
| Platform | Compiled | Executed | Validated |
| --- | --- | --- | --- |
| Linux x86-64 (gcc, clang) | yes | yes | yes (differential corpus) |
| Linux ARM64 | CI workflow | CI (qemu) | yes, emulated (CI) |
| Android/Termux ARM64 | CI workflow | CI (qemu) | yes, emulated (CI) |
| Windows x86-64 | no (MSVC/VLA gap) | no | no |
| macOS | expected (clang) | no | no |
| WebAssembly | no backend yet | no | no |

"Compiled" never implies "validated": emulated runs are labelled as such.

## Known gaps

Summarized in `docs/limitations.md` (tracked entries). The most important
for real projects: no coroutines, no weak tables or finalizers, no
`load`, no debug info, and non-tail recursion depth bounded by the C
stack (a clean error, not a crash).

## Modes

- strict: implemented (default).
- compat, bundle: accepted by the CLI, documented, not implemented.

## Next concrete action

1. Push and let `.github/workflows/luanc.yml` validate the module work
   (multi-Lua unit matrix, gcc/clang differential + projects, ASan/UBSan,
   aarch64 under QEMU).
2. NC4 continuation: manifests for dynamic modules, project configuration,
   separate compilation and an incremental link cache.
3. Runtime completeness needed by real applications: coroutines, weak
   tables, io file handles, `load`.
4. NC5: DCE and type-driven specialization with `--explain` as feedback.
