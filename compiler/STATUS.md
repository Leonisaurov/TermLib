# LuaNC status

Updated for branch `feat/lua-native-compiler` in the independent worktree
`../TermLib-luanc`. See `git log` for the exact HEAD; this file describes
the delivered generation NC1+NC2 (vertical slice), not a promise.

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
- Standard library subset: base, string (including the full pattern
  library: find/match/gmatch/gsub), table, math, os
  (clock/time/date/getenv/exit), io.write/flush/read.

## Evidence (commands and results)

- `lua5.4 compiler/tests/run_tests.lua` -> 59 passed, 0 failed.
- Same suite on Lua 5.5 and LuaJIT -> 59 passed, 0 failed each.
- `lua5.4 compiler/tests/run_differential.lua` (compiles each program and
  compares stdout + exit code with lua5.4) -> 13 passed, 0 failed:
  values, arithmetic edges, control flow, functions (tail calls), tables,
  strings, metatables, errors, GC/cycles, multiple results, goto,
  closures, string patterns.
- `compiler/examples/hello.lua` compiled and executed: prints
  `hello, LuaNC` like the interpreter.
- GitHub Actions run 50464431841 (branch `feat/lua-native-compiler`,
  `.github/workflows/luanc.yml`): all 10 jobs passed - unit tests on Lua
  5.1.5/5.2.4/5.3.6/5.4.9/5.5.1/LuaJIT, native differential with gcc and
  clang, strict-artifact check (no Lua library or VM symbols), ASan+UBSan
  differential, and aarch64 cross execution under QEMU user emulation.
  The aarch64 result is emulated, not hardware.

## Platforms

| Platform | Compiled | Executed | Validated |
| --- | --- | --- | --- |
| Linux x86-64 (gcc, clang) | yes | yes | yes (differential corpus) |
| Linux ARM64 | CI workflow | CI (qemu) | pending CI run |
| Android/Termux ARM64 | CI workflow | CI (qemu) | pending CI run |
| Windows x86-64 | no (MSVC/VLA gap) | no | no |
| macOS | expected (clang) | no | no |
| WebAssembly | no backend yet | no | no |

"Compiled" never implies "validated": emulated runs are labelled as such.

## Known gaps

Summarized in `docs/limitations.md` (32 tracked entries). The most
important for real projects: no coroutines, no string patterns, no
`require`/module graph yet, no weak tables, `<close>` not on error paths,
no debug info, and all-results calls bounded by the frame margin.

## Modes

- strict: implemented (default).
- compat, bundle: accepted by the CLI, documented, not implemented.

## Next concrete action

1. Push `feat/lua-native-compiler` and let `.github/workflows/luanc.yml`
   run (multi-Lua unit matrix, gcc/clang differential, ASan/UBSan,
   aarch64 under QEMU).
2. Then NC4: module graph + `require` resolution, and the pattern library
   in the runtime (needed by real programs).
3. Then NC5 transformation passes on top of the verified IR.
