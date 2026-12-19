# Integration contracts

LuaNC is a standalone tool and a reusable Lua library. This file records
the interfaces other TermLib components (luamake, Studio, apps) may rely
on. They are versioned: breaking changes require a decision entry.

## CLI contract

Entry point: `compiler/tools/luanc.lua` (also `luanc` when installed on
PATH by luamake).

```
luanc compile <file> [options]
luanc check <file>            -- frontend + IR verification only
luanc version | help
```

Options:

| Option | Meaning |
| --- | --- |
| `--emit=ast` | annotated AST dump (text) |
| `--emit=ir` | IR dump (text, deterministic) |
| `--emit=c` | generated C translation unit |
| `--emit=exe` | native executable (default) |
| `--aot=strict\|compat\|bundle` | compilation mode (strict implemented) |
| `-o`, `--output <path>` | output file (default: input basename) |
| `--explain` | advisory report of dynamic slots, runtime operations, strict-mode concerns |
| `--keep` | keep intermediate build files |
| `-O0`, `-O1`, `-O2` | C optimization level (default `-O1`) |

Exit codes: `0` success, `1` compilation/diagnostic error, `2` usage
error. Diagnostics go to stderr with `file:line:col: stage: message`.

Environment: `CC` (C compiler), `LUANC_CFLAGS` (extra flags),
`LUANC_RUNNER` (prefix to execute produced binaries, used by the
differential runner for QEMU cross runs), `TMPDIR` (build directory),
`LUANC_OPTIMIZE` (optimization level for the test runners, default 1),
`LUANC_GCSTRESS` (full GC every N allocations, for root-correctness
testing), `LUANC_RUNTIME_DIR` (where the C runtime sources live, for
embedding).

## Library contract

```lua
local luanc = require("luanc")          -- compiler/src on package.path
luanc.version
luanc.compile_string(source, chunkname, opts) -> result
luanc.compile_file(path, opts) -> result | nil, err
luanc.dump_ir(lowered)
```

`opts`: `emit` (`"ast" | "resolved" | "ir" | "c" | "exe"`), `mode`,
`output`, `optimize`, `backend` (function `lowered, opts -> result`; use
`require("luanc.backend.c").compile`), `explain`, `keep`.

Result shapes: `{stage="ast", ast}`, `{stage="resolved", resolved}`,
`{stage="ir", ir, warnings}`, `{stage="c", code, ir}`,
`{stage="exe", path, ir}`.

Diagnostics are tables with `stage`, `file`, `line`, `col`, `message`
and a `__tostring` rendering. Consumers may inspect fields instead of
parsing the text.

## Artifact contract

- Generated C is a single translation unit including `luanc_rt.h`; it is
  linked with `luanc_rt.c` and `luanc_lib.c` from
  `src/luanc/backend/c/runtime/` plus `-lm`.
- Strict-mode executables contain no Lua interpreter, no bytecode VM and
  no Lua source. Constants (string literals) are data, not source.
- IR dumps are deterministic for the same input and stable enough for
  snapshot tests within a compiler version.

## Dynamic code in strict mode (G3.4 contract)

A strict-AOT artifact carries no interpreter and no compiler, so code
produced at run time cannot be executed.  The runtime is explicit about
it instead of leaving the names absent:

| Name | Behavior in a strict artifact |
| --- | --- |
| `load(chunk, name, mode, env)` | returns `nil, "dynamic code loading is not available in strict AOT mode"` |
| `loadfile(path, mode, env)` | same |
| `dofile(path)` | raises the same message (like any dofile error) |
| `string.dump(f)` | raises "unable to dump given function" (every function is native) |

`--explain` still reports references to these globals in the IR.
Statically resolvable loads (`load("literal")`) can be compiled ahead of
time by a future compiler pass; until that exists they follow the table
above.  Bundle/compat modes, which may carry an interpreter, are separate
and not implemented yet.

## Manifest contract (NC4)
`luanc build [manifest]` reads a Lua file (default `luanc.project.lua`)
returning a table:

| Field | Meaning |
| --- | --- |
| `main` | entry file relative to the manifest (default `main.lua`) |
| `root` | module root (default: manifest directory) |
| `modules` | extra modules compiled and registered for run-time `require` |
| `assets` | files embedded as modules (`require(name)` returns the bytes) |
| `output` | executable path (default `name` or `app`) |
| `optimize` | optimization level |
| `mode` | `strict` (default), `compat`, `bundle` |

Dynamic `require(variable)` is a strict-mode diagnostic *unless* a
manifest is used: then the manifest closes the set of modules and the
lookup happens at run time in the compiled registry (a missing name is a
runtime error, never code generation). `load`/`loadfile`/`dofile` are
absent from the runtime: strict mode has no contract for them yet, and
`--explain` reports references to them.

The artifact cache (`LUANC_CACHE`, default `$XDG_CACHE_HOME/luanc` or
`~/.cache/luanc`) is keyed by compiler version, mode, level, C compiler,
flags, runtime sources and every module source: the same inputs restore
the same executable, and no timestamp or absolute path enters the key.

## luamake contract (proposed, NC7)

`luamake compile <file> -o <app>` delegates to the LuaNC library (not by
shelling out), reusing luamake's package resolution for modules (NC4).
LuaNC never introduces its own package manager and luamake never depends
on TermLib. The two projects are coupled only through this documented
API; changes to shared luamake sources are coordinated with the main
TermLib agent through Git and handoff documents.

## Studio contract (proposed, NC7)

Studio consumes the library API for: diagnostics (`stage/file/line/col/
message`), AST and IR inspection (`--emit=ast|ir` equivalents), navigation
from an IR instruction to its source line (`instr.line`), optimization
visualization (`--explain` plus future per-pass diffs), target management,
native compilation and benchmark reports. All of it is headless: Studio is
only one consumer and the compiler works without TermLib or Studio.
