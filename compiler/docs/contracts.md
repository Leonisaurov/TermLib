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
| `--emit=dynamic` | native shared module for the Native Dynamic loader (D-014) |
| `--aot=strict\|dynamic\|compat\|bundle` | compilation mode (strict and dynamic implemented) |
| `-o`, `--output <path>` | output file (default: input basename) |
| `--root <dir>` | module root for `require` resolution (default: input directory) |
| `--chunkname <name>` | override the chunk name used in diagnostics |
| `--explain` | advisory report of dynamic slots, runtime operations, strict-mode concerns |
| `--keep` | keep intermediate build files |
| `-O0`, `-O1`, `-O2` | C optimization level (default `-O1`) |

Exit codes: `0` success, `1` compilation/diagnostic error, `2` usage
error. Diagnostics go to stderr with `file:line:col: stage: message`.

Environment: `CC` (C compiler), `LUANC_CFLAGS` (extra flags),
`LUANC_RUNNER` (prefix to execute produced binaries, used by the
differential runner for QEMU cross runs), `TMPDIR` (build directory),
`LUANC_OPTIMIZE` (optimization level for the test runners and loaded
chunks when set, default 1),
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

## Standard library surface (G8.2)

Three levels are kept apart; a function at one level is not implied at
another.

**In the runtime (strict and dynamic builds)**: base (`print`, `warn`,
`type`, `tostring`, `tonumber`, `ipairs`, `pairs`, `next`, `select`, `raw*`,
`pcall`, `xpcall`, `error`, `assert`, `_G`, `_VERSION`, `collectgarbage`,
and `load`/`loadfile`/`dofile` under the strict contract below), string
(patterns included, plus `pack`/`packsize`/`unpack`), table (`move`,
`sort` with the reference's order checks, `concat`/`insert`/`remove`
honoring `__len`), the full math library (`sin`, `cos`, `tan`, `asin`,
`acos`, `atan`, `exp`, `log`, `deg`, `rad`, `modf`, `ult`, `floor`, `ceil`,
`abs`, `max`, `min`, `sqrt`, `fmod`, `tointeger`, `type`, `random`,
`randomseed` and the constants), os (`clock`, `time`, `date` with `*t`,
`difftime`, `getenv`, `remove`, `rename`, `tmpname`, `execute`, `exit`,
`setlocale`), io (file handles, standard streams, `lines` with formats,
`open`, `tmpfile`, `popen`, `input`/`output`), utf8 (complete), coroutine,
and `debug.getinfo`/`debug.traceback`.  Every library is also an entry of
`package.loaded`, so `require("math")` works; `package.path`,
`package.cpath`, `package.searchpath` and `package.config` exist.

**Dynamic capabilities** (builds with the loader, `--aot=dynamic`): `load`,
`loadfile` and `dofile` of arbitrary source chunks and reader functions,
including explicit environment/mode handling; `string.dump` and loading
LuaNC binary snapshots; loading standard PUC Lua 5.4 binary chunks
(translated to IR and compiled natively); `require` of modules found
through `package.path`; Native Dynamic modules compiled at run time.

**Native extension roadmap** (the SDK/Interop surface, `docs/EXTENSIONS.md`):
general userdata with metatables, `package.loadlib` and loading through
`package.cpath` remain unsupported. `package.searchers` is a fixed search
order, not a customizable table. The separate opt-in link-time module
descriptor is described below.

Strict-AOT builds have a separate opt-in link-time native module interface:
`--native-module NAME=LIBRARY` registers an ABI-v1 `lnc_cfn` opener in
`package.preload`. It uses the LuaNC C value/state contract and linked native
code; it is not the PUC Lua C API or runtime `package.loadlib`. See
`compiler/docs/EXTENSIONS.md` for its descriptor, lifetime, and build rules.

**Deliberately not admitted in strict AOT**: creating code at run time
(`load`/`loadfile`/`dofile` of non-literal chunks return nil plus a
message, see the strict contract below), dynamic `require` without a
manifest, `string.dump` (raises "unable to dump given function"), and the
parts of `debug` beyond `getinfo`/`traceback`.

## Artifact contract

- Generated C is one translation unit per module with separate
  compilation (G3.3); they are linked with `luanc_rt.c` and
  `luanc_lib.c` from `src/luanc/backend/c/runtime/` plus `-lm`, all
  orchestrated by the driver (a single unit is still what `--emit=c`
  prints for one chunk).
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
Static resolution (G4.2): `load("literal")` - and `load(s, name, mode, env)`
- is compiled ahead of time when the whole program never declares or
assigns the global `load`, the first argument is a string literal, the
mode (if literal) allows text, and, without an explicit env argument,
`_ENV` is not shadowed at the call site.  Each evaluation creates fresh
independent closures; an explicit env is evaluated at load time and
captured; a chunk that does not parse yields `nil, <message>` like the
reference (the message text is LuaNC's).  Not resolved (strict error):
non-literal chunks, binary-only mode, `load` captured into another name,
a shadowed `_ENV` without env, and `loadfile`/`dofile` resources.
Bundle/compat modes, which may carry an interpreter, are separate and
not implemented yet.

## Modes contract (G4.3)

The modes are separate and never downgrade silently:

| Mode | Meaning |
| --- | --- |
| `strict` (default) | code resolved at build time; no compilation or interpretation of arbitrary chunks at run time. `load` of unresolvable chunks returns nil plus the strict error. |
| `dynamic` | strict plus the Native Dynamic loader (D-014): an unresolvable `load`/`loadfile` compiles the chunk at run time (on Linux x86-64 and Linux AArch64 through an in-process fast compiler and direct target machine code; other targets keep the C-toolchain module path) and executes it natively in the same state. Needs a LuaNC compiler and, for the fallback/fastlib build, a C toolchain. |
| `compat` | AOT with declared interpreter fallbacks - designed, not implemented. |
| `bundle` | interpreter plus program packaged together - explicitly not native compilation, not implemented. |

A request for an unimplemented mode is an error, never a fallback to
another mode.

## Native Dynamic contract (G4.3)

- **Loader.** In a `dynamic` build the runtime's `load(chunk, name,
  mode, env)` and `loadfile(path, mode, env)` fall back to the native
  loader when static resolution does not apply. On Linux x86-64 and
  Linux AArch64 the loader loads an in-process fast compiler module
  (built once with `LUANC_BIN` and cached under
  `$XDG_CACHE_HOME/luanc/fastlib`, or supplied by `LUANC_FASTLIB`), which
  lowers source or PUC 5.4 bytecode to the target backend's `LNCJIT1`
  version-3 blob; the runtime maps it executable (W^X: RW during
  relocation, then RX; instruction cache cleared on AArch64) and opens
  the returned closure (unmapping when the last closure is swept, with a
  closure credit reserved before allocation so GC cannot race a reopen).
  `LUANC_BIN` is the compiler command (default `luanc`; it may be an
  executable or a command such as `lua tools/luanc.lua` - every file it
  names is hashed), `CC` the C compiler (fallback platform path),
  `LUANC_RUNTIME_DIR` the runtime sources, `LUANC_DYNCACHE` the module
  cache (default `$XDG_CACHE_HOME/luanc/dynamic` or
  `~/.cache/luanc/dynamic`; it must be private to the user - owned by
  them and not group/world writable - and is created with mode 0700).
  `LUANC_DYNCACHE_BUDGET` bounds persistent chunk-cache storage (allocated
  bytes, k/m/g suffix; default 16 MiB; `0` = memory-only compilation).
  Binary chunks: `string.dump` emits a standard 31-byte Lua 5.4 header
  plus `LNCBIN1` source snapshot; standard PUC 5.4 binary chunks are
  translated to IR (little-endian 8-byte integer/number layout, exact
  Lua 5.4 header validation, malformed/truncated/over-deep inputs
  rejected with controlled errors) and compiled natively. No other PUC
  or LuaJIT binary format is accepted.
- **ABI.** A module exports `lnc_dynabi()` (version string, currently
  `luanc-dynamic-7`), `lnc_dynruntime()` (content signature of the
  runtime it was built with), `lnc_dyninit(lnc_state*)` and
  `lnc_dynopen(lnc_state*, lnc_value env, lnc_value *out)`. The host
  checks the ABI string and the runtime signature before calling (the
  invalidation policy of the dynamic and object caches is in
  `docs/EXTENSIONS.md`); a
  mismatch is an error. The host exports its runtime symbols
  (`-rdynamic`); the module carries no runtime of its own.
- **Cache identity.** Chunk bytes, raw chunk name, ABI string, runtime
  signature, the content of the compiler command's files (a rebuilt
  compiler at the same path is a different compiler), `CC`, codegen flags
  (`LUANC_CFLAGS`, `LUANC_OPTIMIZE`), the link mode (`LUANC_DYNLINK`), OS
  and architecture. Publishing is atomic (blob then checksum); entries
  are trusted only when their full content hash matches (a corrupted or
  checksum-less entry is rejected and rebuilt in process). The cache is
  bounded by `LUANC_DYNCACHE_BUDGET`; oversized caches are pruned once
  and a full cache admits only fitting entries (no per-chunk churn), all
  lock-free, and removing entries is always safe. Native blob installation re-validates header,
  version, layout, metadata bounds, entry upvalue count and every fixup
  target before making the mapping executable.
- **Trust.** Loading code is the program's decision, not an implicit
  capability: nothing is loaded until `load` is called, and the cache is
  under the user's own directory. Hashes protect integrity, not
  provenance: loading a native module trusts its code like any linked
  library.
- **Not covered by the prototype:** loading modules that `require` names
  absent from the host (sources are still needed to compile unknown
  imports), unloading shared ELF modules (JIT program mappings are
  reclaimed when unreachable), Windows/macOS validation (Linux x86-64 is
  the locally validated fast-JIT platform; Linux AArch64 direct code is
  validated by the embedded-blob QEMU harness, not by the full dlopen
  loader; the C-toolchain fallback exists for other targets). Android
  Bionic and Apple executable-memory restrictions (W^X/MAP_JIT
  entitlements) are not bypassed or claimed.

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
runtime error, never code generation). `load`/`loadfile`/`dofile` exist
in the runtime but raise or return an explicit strict-mode error (see the
contract above); `--explain` reports references to them.

The artifact cache (`LUANC_CACHE`, default `$XDG_CACHE_HOME/luanc` or
`~/.cache/luanc`) is keyed by compiler version, mode, level, C compiler,
flags, runtime sources and every module source: the same inputs restore
the same executable, and no timestamp or absolute path enters the key.

## luamake contract (G3.8, versioned)

LuaMake is the only package manager and repository build system of the
ecosystem; LuaNC is a toolchain it can drive.  Neither project embeds the
other: luamake resolves packages and dependencies, LuaNC compiles a closed
module graph, and they meet through this contract (the CLI and the Lua
library API below).  Changes to shared luamake sources are coordinated
with the main TermLib agent through Git and handoff documents; nothing
here breaks the standalone `luanc` CLI.

**Detection.**
- `luanc` on `PATH`, or the library through `package.path`
  (`require("luanc")` -> `{ version, modes, compile_string, compile_file,
  dump_ir }`; `luanc.backend.c.compile` is the C backend).
- Capability probe: `luanc version` prints `luanc <version>` on stdout,
  exit 0.  Consumers must not parse file layout, only this contract.

**Compilation profiles.**  A profile is `{ aot: "strict", optimize:
0..3, target: <cc triple or nil>, emit: "exe"|"c"|"ir" }`.  Strict is the
only implemented AOT mode today; a consumer asking for compat/bundle gets
a clear error, never a silent downgrade.  The same profile maps 1:1 to
`LUANC_OPTIMIZE`/`--aot`/`-O` on the CLI.

**Modules and resolution.**  The module graph is closed by the caller:
- statically reachable `require("literal")` modules are resolved by the
  `read_module(name)` callback the consumer supplies (luamake answers it
  from its package tree; the CLI answers it from the manifest root);
- modules selected at run time are listed in the manifest (`modules`),
  and assets are embedded as modules (`assets`);
- dynamic `require(variable)` is a strict-mode diagnostic unless the
  manifest closes the set.
LuaNC never searches `package.path` at run time in a strict artifact.

**Artifacts.**
- `--emit=exe`: the executable at `-o` (default: input basename).
- `--emit=c`: one C translation unit on stdout, for inspection or an
  external build; with separate compilation the per-module units are an
  internal detail unless requested.
- `--emit=ir`/`ast`: deterministic text dumps for tooling.
- Exit codes: 0 success, 1 compilation or diagnostics, 2 usage.

**Diagnostics.**  Errors are `luanc: <chunkname>:<line>:<col>: <stage>:
<message>` on stderr (`stage` = lexical|syntax|semantic|internal);
warnings and `--explain` notes go to stdout.  Consumers may parse the
`file:line:col` prefix only.

**Cache.**  `LUANC_CACHE` (default `$XDG_CACHE_HOME/luanc` or
`~/.cache/luanc`) holds content-addressed artifacts: whole executables and,
for projects, one object per module plus runtime objects.  Keys contain
compiler version, mode, level, C compiler and flags, runtime sources and
every module source - never timestamps or absolute paths - so a cache is
shareable and a clean rebuild is byte-identical.  A corrupt entry is
rejected by magic number, never used.  The library enables the cache per
call (`opts.cache`), so a consumer that wants no cache simply does not
enable it.

**Cross compilation.**  `CC=<target>-gcc` plus `LUANC_RUNNER` (for tests,
e.g. `qemu-aarch64 -L /usr/aarch64-linux-gnu`) is the whole mechanism; an
ARM64 GNU/Linux run is not an Android/Bionic validation and must be
labelled separately.

**Distribution.**  A strict executable is self-contained (no Lua
interpreter, no bytecode, no source); the C toolchain is needed only to
build it.  Luamake packages the executable like any other built
artifact; LuaNC does not define a second package format.

## Studio contract (proposed, NC7)

Studio consumes the library API for: diagnostics (`stage/file/line/col/
message`), AST and IR inspection (`--emit=ast|ir` equivalents), navigation
from an IR instruction to its source line (`instr.line`), optimization
visualization (`--explain` plus future per-pass diffs), target management,
native compilation and benchmark reports. All of it is headless: Studio is
only one consumer and the compiler works without TermLib or Studio.
