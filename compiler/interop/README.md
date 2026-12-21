# LuaNC Native SDK (compiler/interop)

Experimental interoperability between LuaNC, C and the Lua native-module
ecosystem.  Branch: `feat/luanc-interop`, worktree `../TermLib-interop`.

This directory is self-contained: the SDK headers, its implementation, the
vendored authentic modules, the examples, the tests and the design documents
live here.  The compiler changes it needs are guarded and listed in
`INTEGRATION.md`.

## Layout

```
include/luanc/lnc.h        public core SDK (opaque state, versioned)
include/luanc/lnc_aux.h    auxiliary library
include/luanc/lnc_host.h   host/glue declarations (generated code only)
include/{lua,lauxlib,lualib,luaconf}.h  source-compatibility shims
src/lnc_api.c              stack-based C API adapter over the runtime
src/lnc_aux.c              luaL_* implementation
vendor/luafilesystem/      authentic LuaFileSystem 1.9.0 (MIT), provenance
vendor/lpeg/               authentic LPeg 1.1.0 (MIT), provenance
examples/hello_native/     SDK example: userdata, buffers, closures, refs
examples/apitest/          one check per implemented C API area
examples/lfs/              the authentic LuaFileSystem test suite
examples/lpeg/             the authentic LPeg test suite (dynamic mode)
examples/bindings/         declarative libm bindings (AOT generated)
examples/cpptest/          C++ module: exception conversion, object lifetime
examples/love_native/      LOVE Native L1 game (same code as conventional LOVE)
love/                      LOVE build integration, patch set and CI script
benchmarks/                SDK microbenchmarks (BENCHMARKS.md)
tools/bindgen.lua          declarative C declaration -> C wrappers
tools/nativepack.lua       native package builder (manifest, integrity)
tools/love_aot.lua         LÖVE snippets + game -> native AOT registry
tests/run_interop_tests.lua  the interop suite
tests/host_test.c          host embedding (engine owns the state)
CMakeLists.txt             the SDK as a static library (LOVE Native build)
```

## Quick start

From the repository root:

```
# run a program that uses a native module
lua5.4 compiler/tools/luanc.lua build compiler/interop/examples/hello_native/luanc.project.lua
./hello_native

# the SDK's own test suite (builds every example and runs the authentic
# LuaFileSystem suite)
lua5.4 compiler/interop/tests/run_interop_tests.lua

# regenerate the libm bindings
lua5.4 compiler/interop/tools/bindgen.lua \
  compiler/interop/examples/bindings/cmath_binding.lua \
  compiler/interop/examples/bindings/bindings.c
```

A manifest opts into native modules explicitly:

```lua
return {
  name = "app", main = "main.lua", output = "app",
  interop = {
    modules = {
      { name = "hello", open = "luaopen_hello",
        sources = { "hello.c" }, include = { "." } },
    },
  },
}
```

## What is real

- Full and light userdata with metatables, user values and finalizers on the
  LuaNC runtime - not a table emulation.
- The C API adapter is a stack over the runtime; it never executes Lua.
- LuaFileSystem 1.9.0 and LPeg 1.1.0 are compiled from their unmodified
  sources and pass their own test suites, also under ASan/UBSan with GC
  stress for LuaFileSystem.
- Declarative bindings are compiled ahead of time; no declaration is parsed
  and no `libffi` is required.
- Native packages carry an ABI, toolchain identity and per-file SHA-256.

## What is not claimed

- No full Lua 5.4 API compatibility: `CAPI_MATRIX.md` is the exact claim.
- No binary compatibility with PUC Lua `.so` modules.
- Thread/coroutine API states exist (one per runtime thread) but are kept
  until process exit, and continuations run to completion; L4 still owns the
  full thread/continuation semantics.
- No `lua_load`/`lua_dump` by AOT contract.
- LÖVE Native L1 is proven locally end to end (authentic LÖVE 11.5 + AOT
  game under Xvfb); the graphical CI run is pending the runner queue.

## Documents

| File | Content |
| --- | --- |
| `DESIGN.md` | architecture, three compatibility levels, alternatives |
| `INTEGRATION.md` | runtime/compiler contract and open findings |
| `CAPI_MATRIX.md` | every API function and its exact status |
| `DISTRIBUTION.md` | native package format, static vs shared, LuaMake/LuaRocks |
| `PORTABILITY.md` | platform matrix and what is validated where |
| `ROADMAP.md` | next phases, including LÖVE Native |
| `LOVE_NATIVE.md` | LÖVE research, 5.1 compat design, milestones |
| `COMPAT_51.md` | Lua 5.1/LuaJIT game features on a 5.4 runtime |
| `PACKAGING.md` | distribution shapes, dependencies, static limits, licenses |
| `LUAMAKE_LOVE.md` | proposed LuaMake contract for LÖVE native projects |
| `RUNTIME_GC_REPORT.md` | GC defects reproduced with GCSTRESS=1 + ASan |
| `BENCHMARKS.md` | SDK microbenchmarks and methodology |
| `LICENSES.md` | licenses and provenance of every component |
| `HANDOFF.md` | state of the branch, evidence and next actions |

## Licensing and provenance

The SDK is part of TermLib (see the repository license).  Vendored
LuaFileSystem keeps its MIT license (`vendor/luafilesystem/LICENSE`) and its
provenance is recorded in `vendor/luafilesystem/PROVENANCE.md`.  LÖVE is
referenced by `LOVE_NATIVE.md` and `love/` (a patch and build scripts applied
to a pinned checkout); nothing from it is copied into this branch.
