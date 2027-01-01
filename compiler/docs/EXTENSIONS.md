# Extensions and the C interface - coordination contract

Status: experimental (LuaNC branch `feat/luanc-static-native-module-abi`).
This page is the agreed surface between three owners and describes what exists **today** and
what is proposed next; nothing here is a stable public API. Changing an
agreed item needs a `D-###` decision in `decisions.md`, this page updated,
and an ABI bump when it is incompatible.

Owners:

- **LuaNC** (this branch): runtime internals, the `lnc_*` headers, ABI
  strings, cache identity, code generation, and the opt-in link-time module
  descriptor.
- **Interop**: a broader C API, general userdata, runtime `package.loadlib`
  and `package.cpath` loading, and LÖVE as a later experimental target.
- **Quality Lab**: adversarial regressions; it reports and tests, it does
  not change the runtime.

## 1. What exists today

- `lnc_value`: a 16-byte tagged value (`luanc_rt.h`). Tags are internal;
  the layout is part of the ABI.
- C functions: `lnc_cfn` (no upvalues) and `lnc_cfn_up` (a C closure with
  upvalues); libraries register them with `lnc_setfunc` / `lnc_setfield`.
- Module registry: `package.preload` and `package.loaded` are the real
  tables `require` uses (`S->modules`, `S->loaded`); generated units call
  `lnc_register_module`.
- Userdata: `lnc_file` (`FILE*`) is the only userdata type today, with a
  metatable for its methods and `__gc`/`__close`.
- Native Dynamic ABI (`luanc-dynamic-7`): a shared module exports
  `lnc_dynabi()`, `lnc_dynruntime()`, `lnc_dyninit()` and `lnc_dynopen()`;
  the host executable exports the runtime symbols. Modules are linked with
  `-Bsymbolic`.  On Linux x86-64 dynamic chunks use the in-process fast
  compiler and `LNCJIT1` native program blobs mapped by the host (G13);
  `lnc_register_dump`/`lnc_dump_function` are additive runtime declarations
  for `string.dump` metadata.
- Link-time native modules (extension ABI v1): a strict-AOT executable can
  opt in with repeatable `--native-module NAME=LIBRARY` arguments. The
  generated host links each library, validates its static descriptor, and
  registers its `lnc_cfn` opener in `package.preload`. This uses the existing
  `lnc_state`/`lnc_value` heap and is not `package.loadlib` or the PUC Lua C
  API. Default strict executables do not link or expose these modules.
- Errors: `lnc_error` raises an arbitrary value; `lnc_runtime_error` formats
  a message with the current source location; `lnc_pcall`/`lnc_xpcall` are
  the protected boundaries.
- GC: `lnc_gcnew` for managed objects, root stacks (`lnc_pushroot`,
  `lnc_addroot`), `__gc` finalizers.
- State: `lnc_newstate`/`lnc_closestate`, the globals table, `io_input`
  and `io_output`.

## 2. Link-time native module ABI v1

The ABI is intentionally narrow and additive. A library exports one
descriptor function per module; the suffix must match the module name passed
to the CLI:

```c
static int zchecksum_open(lnc_state *S, lnc_value *args, int nargs,
                          lnc_value *out, int outcap);
LNC_NATIVE_MODULE_DEFINE(zchecksum, "zchecksum", zchecksum_open)
```

Build and use a static archive with the real compiler entry point:

```sh
cc -std=c11 -I/path/to/luanc/runtime -c zchecksum.c -o zchecksum.o
ar rcs libzchecksum.a zchecksum.o
LUANC_NATIVE_LDFLAGS=-lz luanc compile app.lua --aot=strict \\
  --native-module=zchecksum=libzchecksum.a -o app
```

`lnc_native_module_v1` carries an interface version, descriptor size, exact
runtime ABI string, module name, and `lnc_cfn` open callback. Before
registration, generated code checks every field and rejects a mismatch before
the Lua entry chunk runs. `require`
calls the opener in the current state; it should return one module table.
Callbacks use checked `lnc_value` arguments/results directly, can raise
protected LuaNC errors with `lnc_runtime_error`, and must explicitly root C
locals across allocating API calls with `lnc_pushroot`/`lnc_poproot`. Library
code and descriptor storage remain linked for the process lifetime. C module
state must be created per `lnc_state`; process-global mutable state is not
isolated. A raised LuaNC error can longjmp to a surrounding protected call,
so extension callbacks must release locks or external resources before
raising.

This option is strict-AOT executable only and requires an explicit library
input; it does not change default executables. `LUANC_NATIVE_LDFLAGS` carries
additional dependencies such as `-lz`. Static archives are the portable
choice. A linked shared library is loaded by the platform dynamic linker at
process startup and needs its normal runtime search path. The executable
exports the LuaNC runtime symbols when native modules are linked. Native
extensions are trusted in-process code, not a sandbox. General userdata,
`package.loadlib`, runtime `package.cpath` loading, and PUC Lua C API
compatibility remain unsupported.

The executable acceptance test is `compiler/tests/run_native_module_tests.sh`.
It builds a separate zlib-backed archive, compiles a strict application via
the CLI, checks normal and forced-GC calls with a binary string, checks a
protected type error and recovery, rejects both an interface-version mismatch
and a stale runtime ABI string, and rejects use in Native Dynamic mode. A
direct runtime harness also opens the same extension in two states and checks
that their module tables are distinct and remain rooted across full GC.
It also rejects invalid and duplicate names, a Lua-module name collision, a
missing library and a missing descriptor. Its cache test replaces the archive
at the same path and confirms the changed bytes cause a cache miss and changed
program behavior, while an unchanged archive is reused.

## 3. Extension points proposed for Interop

Names and semantics to agree on before implementing (Interop owns the
implementation; LuaNC wires it into the runtime):

```c
/* General userdata: a GC-managed block with a metatable. */
void *lnc_newuserdata(lnc_state *S, size_t size);   /* returns the block */
void *lnc_touserdata(lnc_state *S, lnc_value v);     /* NULL if not userdata */
lnc_value lnc_getmetatable(lnc_state *S, lnc_value v);
void lnc_setmetatable(lnc_state *S, lnc_value v, lnc_value mt);

/* Native C modules: the equivalent of package.loadlib. */
int lnc_loadlib(lnc_state *S, const char *path, const char *init,
                lnc_value *out);  /* 0 on success, error value in out */
```

Rules agreed for these:

- Userdata is a GC object; its metatable is an ordinary table; `__gc` runs
  once at collection; `__close` participates in `<close>` like any value.
- There is **no** PUC `lua_State` compatibility claim: a C module written
  for PUC Lua needs a compatibility layer that does not exist (D-015).
- The `lnc_value` layout, the tag values and the `lnc_cfn` signature are
  frozen within an ABI string. A change bumps `DYNABI` (`emit.lua`) and
  with it the runtime signature.
- G8 added two internal `lnc_state` fields (`gc_mode` and `gc_stepmul`, for
  `collectgarbage`); the public header is part of the runtime signature and
  `DYNABI` moved to `luanc-dynamic-4`, so a module built before the change
  is refused instead of mixing layouts.
- G11 changed the internal layout of `lnc_state` again (the shared depth
  counter of nested resumes) and `DYNABI` moved to `luanc-dynamic-5`.
- G12.6 changed the layout again (error-handler state, tail-call frame
  state, GC step/closing flags, frame `istailcall`, the `LNC_TLIGHT` tag
  and the shorter `lnc_upval`) and `DYNABI` moved to
  `luanc-dynamic-6` (D-016).  The runtime signature also changed because
  its hash implementation is word-grouped and backed by an identical C
  helper inside LuaNC executables.
- G13 added the in-process x86-64 JIT/fastlib path and two additive
  declarations (`lnc_register_dump`, `lnc_dump_function`) without changing
  `lnc_state`/`lnc_frame` layout, tags or `lnc_value`; `DYNABI` stays
  `luanc-dynamic-6`, while the runtime signature changes, so existing
  dynamic modules and fastlib cache entries must be rebuilt.
- G14 adds the direct AArch64 backend, bounded chunk caching, binary-chunk
  metadata (`lastlinedefined`) and the internal `lnc_jit_fn_lastline`
  helper.  Public structs and tags are still unchanged, so `DYNABI`
  remains `luanc-dynamic-6`; the runtime signature changes again and all
  native dynamic modules/fastlibs/caches must be rebuilt.  `LNCJIT1`
  blobs now carry version 3 (72-byte function descriptors with
  `lastlinedefined`); blobs of earlier versions are rejected as unsupported versions.
  Architecture is part of every chunk/fastlib cache key (`x86_64` vs
  `aarch64`) and of the JIT key prefix (`lnc-jit-x64-2` vs
  `lnc-jit-arm64-1`), so x86-64 and AArch64 caches never mix.
- Every runtime export a dynamic module can call is covered by the runtime
  signature hash, and the dynamic cache refuses a module built by another
  runtime or ABI (already tested in `run_dynamic_cache_tests.lua`).
- A C extension is a plain shared object exporting `lnc_*` functions; a
  Lua module is the `lnc_dyn*` interface. Static libraries are the same
  objects linked into the executable (D-015).

### Runtime compatibility and artifact invalidation (DYNABI 7)

The runtime has exactly **one implementation**:
`compiler/src/luanc/backend/c/runtime/*.c|h` in this branch. Every
consumer - the installed CLI and SDK, Interop's modules, LÖVE, the
Quality Lab's builds - must take it from a LuaNC build; nobody vendors or
patches a private copy. A consumer that needs a runtime change asks for
it here (LuaNC owns runtime internals, see the table below).

Two strings identify a build:

| String | Where | What it covers |
| --- | --- | --- |
| `DYNABI` (`luanc-dynamic-7`) | `emit.lua` and `luanc_rt.c` | the frozen ABI: `lnc_value` layout, tag values, `lnc_cfn` signature, `lnc_state`/`lnc_frame` layout |
| `LNC_RUNTIME_SIG` | generated from the runtime exports | every `lnc_*` symbol and prototype a module may call |

A host and a module are compatible only when **both** match. The check is
made at load time, before any code runs: `lnc_dynabi()` and
`lnc_dynruntime()` are compared with the host's values and a mismatch is
refused with `incompatible native module ABI` or `the native module was
built with a different LuaNC runtime than this host`.

The runtime signature covers every runtime C source and the public and
pattern headers in a fixed order.  The implementation is a portable
word-grouped polynomial hash; when the compiler runs as a LuaNC
executable it uses the identical C helper registered in its runtime
(`__luanc_hash_parts`) and otherwise the portable Lua loop.  Both produce
the same string (the host and a native compiler were checked against each
other).  The full-signature check is why a module from a different
runtime cannot touch the host state even when the ABI string matches; the
ABI string additionally versions the SDK/install manifest and is checked
first (D-016).

Artifacts are invalidated by identity, never by timestamp:

- **Dynamic module cache** (`$XDG_CACHE_HOME/luanc/dynamic`): the key
  hashes the chunk source and raw chunk name, `DYNABI`, the runtime
  signature, the compiler command *and the content of the compiler binary*,
  the C compiler name, `LUANC_CFLAGS`/`LUANC_OPTIMIZE`/`LUANC_DYNLINK`, the
  platform and the architecture. On Linux x86-64 and AArch64 an entry is a
  `LNCJIT1` version-3 blob (stored as `<key>.so`) describing code, data,
  fixups and 72-byte function metadata (`lnc_jitfndesc` with
  `lastlinedefined`); the C-toolchain fallback stores an ELF shared module
  in the same slot scheme. Each entry is published atomically and verified
  by its full content hash on use, so an interrupted or concurrent publish
  is rejected as incomplete (the loader rebuilds it in process).  A
  compiler upgrade therefore cannot reuse modules it did not produce.  A
  compiler supplied as an interpreted script identifies only the files
  named on its command line; an installed native CLI embeds the compiler
  modules in its content hash.  The fast compiler module itself lives in
  `$XDG_CACHE_HOME/luanc/fastlib/fast-<key>.so`, keyed by `DYNABI`, runtime
  signature, architecture, compiler command content and compiler
  source-tree content.
  The chunk cache is bounded by `LUANC_DYNCACHE_BUDGET` (allocated bytes;
  suffix `k`/`m`/`g` accepted; default 16 MiB; `0` disables persistent
  chunk caching). An oversized cache is pruned once at scan time; a full
  cache uses admission control (new entries that do not fit are compiled
  in memory without eviction churn), bounding peak and cumulative writes;
  the C fallback obeys the same budget and unlinks an unpersisted
  temporary module after `dlopen`. Cache entries use only the legacy
  `.so` suffix for compatibility and are safe to remove at any time.
  Binary format contracts: `LNCBIN1` is the dynamic runtime's own source
  snapshot (standard 31-byte Lua 5.4 header + `LNCBIN1\0` + flags/kind/
  target id/source/chunk name); standard PUC Lua 5.4 bytecode with
  little-endian 8-byte integer/number layout is translated to IR and
  native code (nested protos/upvalues/constants/line and local metadata,
  stripped chunks, varargs and closures; PUC-loaded functions cannot be
  re-dumped). No other PUC version or LuaJIT bytecode is supported.
- **Object cache** (runtime and generated units): objects are keyed by the
  content of the sources and flags that produced them; a runtime edit
  rebuilds them.
- **Installed SDK/distribution**: the ABI string is printed by
  `luanc version` (`abi ...`) and recorded in the distribution manifest;
  the main agent updates the installed SDK only from a published
  checkpoint, never by copying individual runtime files.

To move the ABI: a `D-###` decision, bump `DYNABI` in both places, update
this page and `decisions.md`, run the dynamic-cache contract tests, and
announce the new string in the checkpoint handoff. Modules built against an
older string keep working only with a host of that same string; mixing
them is refused, never silently reconciled.

## 4. Quality Lab regression intake

- A regression arrives either as a differential program
  (`compiler/tests/differential/`, compared byte for byte with the
  reference: stdout and exit code) or as a focused unit test
  (`compiler/tests/test_*.lua`). It is named by symptom, not by fix.
- Priority: semantic errors first, then memory corruption and safety,
  then cosmetic differences.
- A confirmed regression is fixed here with the corpus entry committed
  first: it must fail before the fix and pass after it.
- Memory reports come with sanitizer evidence (ASan/UBSan job) and, for
  root bugs, a `LUANC_GCSTRESS=N` reproduction.

## 5. Coordination rules

| Change | Owner | Required |
| --- | --- | --- |
| Runtime internals, code generation | LuaNC | tests + differential + STATUS |
| C API, userdata, loadlib, LÖVE | Interop | this page + D decision |
| New adversarial tests | Quality Lab | corpus entry + report |
| Incompatible ABI change | whoever needs it | D decision, `DYNABI` bump, contract tests |
| LuaMake / TermLib behaviour | the TermLib owners | `docs/ECOSYSTEM.md` |

The dynamic cache is the compatibility boundary: a module built against a
different runtime signature is refused with a clear error instead of being
loaded, so an ABI change can never silently mix incompatible objects.
