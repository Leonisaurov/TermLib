# LuaNC Interop - architecture

Status: experimental prototype, branch `feat/luanc-interop` (I1).
Audience: compiler/runtime maintainers and native-module authors.

## 1. The problem

LuaNC compiles Lua ahead of time to C and links it with a native runtime.
A native extension, however, is written in C against a *stack machine*
interface: it receives an opaque `lua_State *`, pushes and pops values, and
expects the host to turn those values into Lua values.  The host here is not
PUC Lua: the LuaNC runtime has its own calling convention, its own value
representation and its own GC.  Interop therefore means providing the stack
machine as an adapter over the LuaNC runtime - not embedding a second Lua.

Three compatibility levels are worth separating because they have different
costs and cannot be reached by the same mechanism:

| Level | Meaning | Mechanism | Status |
| --- | --- | --- | --- |
| 1. Native SDK | A module is written against the LuaNC API (`luanc/lnc.h`). | Direct ABI, no adaptation. | Implemented (this branch) |
| 2. Source compatibility | An unmodified Lua 5.4 module compiles against the SDK. | `lua.h`/`lauxlib.h` shims over the SDK + a stack-based adapter. | Implemented for the subset in `CAPI_MATRIX.md`; authentic LuaFileSystem runs its own suite |
| 3. Binary compatibility | An existing `.so` built against PUC Lua loads unchanged. | Requires PUC's internal ABI (value layout, stack, upvalues) or a full emulation layer. | Out of scope for I1; research line |

Level 3 is *not* implied by level 2.  A `.so` compiled against PUC Lua
references PUC's exported C API and expects PUC's `lua_State` layout, its
`lua_Number` boxing and its stack discipline; matching the source API is not
enough.  It is kept as a later research line (roadmap L3) and is not
simulated.

## 2. What the reference APIs do (I1.0 research summary)

- **Lua 5.4 C API**: `lua_State` is the interface to one thread of a state;
  values live in a stack indexed 1..top, with pseudo-indices for the registry
  and C upvalues.  Strings are immutable and interned; userdata are raw
  blocks with an optional metatable and user values; errors are raised with
  `longjmp` through protected calls (`lua_pcall`).  The registry is a table
  for module bookkeeping and references.
- **Auxiliary library**: `luaL_*` wraps the C API for argument checking,
  metatables by name, module registration (`luaL_newlib`), references
  (`luaL_ref`) and buffers.  Real modules depend on it as much as on the
  core API.
- **LuaJIT FFI**: parses C declarations at run time and calls functions
  through libffi-like machinery, with its own cdata/gc64 types.  It is
  convenient but inherently JIT/dynamic: declarations are parsed from
  strings and code is generated at run time.  It is a good *design*
  reference for declarative bindings, not an implementation strategy for
  AOT.
- **LuaRocks**: distribution and dependency management for Lua modules;
  rockspecs name C sources, external libraries and include paths.  It is
  the ecosystem's package format, so our distribution format (I1.6) is
  designed as a superset of what a rockspec needs to express for C parts.
- **Shared module systems**: PUC's `package.loadlib`/`require` convention
  (`luaopen_<name>`), LuaJIT's `luaL_openlib`, and LÖVE's own module
  registry.  The convention is stable: a loader symbol plus a module name.
- **libffi**: the portable low-level calling convention library.  It is an
  optional dependency for fully dynamic calls; it must not become a hard
  requirement of the compiler or of AOT executables.
- **Other language interops**: Python's limited C API, Ruby's C API,
  JavaScript's N-API, and Rust's `extern "C"` all converge on the same
  pattern - an opaque handle, a stack of values, a versioned header, and a
  clear ownership rule for every value crossing the boundary.  The SDK
  follows that pattern.

## 3. Architecture of the prototype

```
 module.c  -- includes only luanc/lnc.h, luanc/lnc_aux.h (or lua.h/lauxlib.h shims)
    |
    v
 lnc_api.c / lnc_aux.c        the adapter: lua_State over lnc_state, stack,
    |                        trampoline, refs, metatables, buffers
    v
 luanc_rt.h / luanc_rt.c      the LuaNC runtime (values, tables, GC, calls)
    ^
    |  guarded extension (LNC_INTEROP): full/light userdata, metatable and
    |  finalizer support - the integration contract in INTEGRATION.md
```

- **The public ABI is opaque.**  `lua_State` is an incomplete type in
  `lnc.h`; the struct lives in the adapter alone.  A module can't depend on
  the runtime's layout or version.
- **The adapter is not an interpreter.**  It never executes Lua; it moves
  values between a C stack and the runtime and calls the runtime's own call
  machinery.  Compiled Lua functions and C functions are both first-class
  closures of the same runtime.
- **The API stack is a GC root.**  Its array is registered with the
  runtime, so C code can hold values across arbitrary allocation without
  extra pinning.  Slots are the unit of rooting: a value is alive exactly
  while it is on the stack.
- **C calls into Lua go through the shared value stack.**  A call window is
  allocated on the runtime stack, so "all results" calls are bounded by
  the runtime limit and not by a C array size.
- **The module registry is the runtime's `package.preload`.**  Generated
  glue registers each linked module by name; `require` then follows the
  normal path (cache, loader, result) of the runtime.
- **One adapter per runtime state.**  It is stored in the registry, created
  lazily and freed at state close by a finalizer.

### Userdata and resource ownership (I1.2)

- **Full userdata** are real GC objects: an object header, a metatable,
  `nuvalue` user values and an aligned raw payload in one allocation.  The
  payload address is stable, so pointer identity works as a table key.
- **Light userdata** are immediate values carrying a C pointer; they have
  no metatable and no lifetime, exactly like the reference.
- **Metatables** are ordinary runtime tables.  `__index`, `__newindex`,
  `__gc`, `__eq`, `__len`, `__tostring` and `__name` all resolve through
  the runtime's metamethod lookup.
- **Finalizers** are registered when a metatable with `__gc` is attached to
  a userdata (mirroring `luaC_checkfinalizer`), run once at collection or
  at state close, and errors inside them are swallowed (protected).
- **Resurrection**: a finalized object stays alive for the cycle that runs
  its finalizer, exactly like the runtime already does for tables.
- **Coroutines**: a suspended thread's stack is marked by the runtime, so
  userdata referenced only from a suspended coroutine stay alive.
- **No double free / use after free**: the runtime owns the userdata
  allocation; the module owns only what it stores in the payload and must
  release it in `__gc` (or earlier with an explicit close).  `__gc` runs
  once per object.

Known limitation: `lua_State` is per runtime state, not per coroutine, so
two coroutines that both re-enter C with interleaved frames share one API
stack.  Frames are nested LIFO and correct for normal use; a coroutine that
yields from inside a C function while another resumes is a documented
open item (the runtime's `nny` non-yieldable boundary already rejects most
such cases).

## 4. Alternatives considered (I1.0)

| Option | Cost | Risk | Verdict |
| --- | --- | --- | --- |
| Embed PUC Lua as a second state for modules | low initial | two heaps, two GCs, values can't cross; explicitly forbidden by the mission | rejected |
| Interpret PUC bytecode for modules | medium | needs a full VM and defeats AOT | rejected |
| Rewrite each module against a bespoke non-stack API | per module | breaks the ecosystem: every module would need a fork | rejected for compatibility; kept as level 1 (native SDK) |
| Stack adapter over the runtime (chosen) | medium | the adapter must mirror the API's edge cases | chosen |
| Full binary compatibility with PUC `.so` | very high | requires PUC layout emulation | deferred research line |
| libffi for every native call | low | dynamic dependency, less AOT, harder to audit | optional only for the dynamic binding path |

Costs and risks of the chosen path: the adapter adds one indirection per
API operation (values are copied between the API stack and runtime stack),
and the compatibility surface must be grown incrementally and tested
against real modules.  Both are bounded and measurable; the matrix records
exactly what is implemented.

## 5. Direct C library bindings (I1.5)

Declarative bindings are compiled ahead of time into C wrappers:

```lua
return {
  name = "cmath",
  library = { kind = "static", link = "m" },
  functions = {
    { name = "sqrt", ret = "double", args = { "double" } },
    { name = "pow", ret = "double", args = { "double", "double" } },
  },
}
```

The generator (`compiler/interop/tools/bindgen.lua`) emits plain C wrappers
that use the SDK: conversions are explicit (`luaL_checknumber`,
`lua_pushnumber`), ownership is documented per type, and no declaration is
parsed at run time.  Supported prototype types: scalars, strings
(`const char *` in, `const char *`/buffer out), pointers as light userdata,
and fixed structs by reference.  Arrays, callbacks and ownership transfer are
designed in `DISTRIBUTION.md` and implemented incrementally.  The dynamic
path (`dlopen` + optional libffi) is an option, never a dependency of the
compiler: an AOT executable can be built with zero dynamic-binding code.

## 6. Distribution (I1.6)

A native package is a directory (or archive) with a manifest, public
headers, static and/or shared artifacts, and a toolchain identity.  The
manifest schema and the integrity rules are in `DISTRIBUTION.md`.  Static
linking is the default for self-contained applications; shared modules are
for extensible applications and carry the ABI version in the manifest.

## 7. Portability (I1.7)

The adapter is plain C11 with no platform-specific code.  The runtime
extension adds no OS dependency.  The matrix in `PORTABILITY.md` records
what is compiled and what is executed per platform; heavy or foreign
platforms run only in CI (QEMU for aarch64, macOS runner, Android NDK
cross-compile, Windows compile-only), following the existing LuaNC rule
that "compiled" never implies "validated".

## 8. Security model

- The SDK header is the only source a module includes; internal headers
  are not installed.
- Indices are bounds-checked: an invalid index is `LUA_TNONE`, not a wild
  pointer.
- Userdata metatables are checked by identity (`luaL_checkudata`); a value
  of the wrong type raises a Lua error instead of casting.
- The API stack is rooted, so GC can run at any allocation point.
- Finalizers run protected; an error in `__gc` cannot corrupt the state.
- A module cannot create or destroy the runtime state; the executable owns
  its lifetime.
- Resource release is scripted by the module (`close` method plus `__gc`
  fallback), and double close is the module's documented responsibility;
  the SDK gives it the tools (user values, marker fields, `__gc` once).

## 9. What this prototype does not do

- It does not run PUC `.so` files (level 3).
- It does not implement `debug`, stack traces, `lua_load`/`lua_dump`, or
  `lua_newthread` in the C API.
- It does not guarantee one `lua_State` per coroutine.
- It does not hide the `FILE*` adaptation for `luaL_Stream`.
- It does not claim full Lua 5.4 API compatibility: the exact matrix is
  the claim.
