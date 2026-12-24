# Integration contract: LuaNC runtime <-> Native SDK

This file is the negotiation artifact between the interop branch
(`feat/luanc-interop`) and the LuaNC runtime owner.  Nothing here is merged
into the compiler branch until that owner accepts it.  The goal is that the
default compiler build is byte-for-byte unaffected and that the extension is
a small, reviewable, guarded addition.

## 1. Ground rules

- Every runtime-side addition is inside `#ifdef LNC_INTEROP`.  A build
  without `-DLNC_INTEROP` compiles the same code paths as before.
- No existing struct field is added, removed, reordered or resized.  The
  extension adds new tags (as macros), one new GC object type, one new
  struct (`lnc_udata`) and new functions.
  - Integration note (DYNABI 6, `integration/g10-luanc` `6aac559`): the
    merged runtime adds the public `gcstop` field and the per-state AOT
    pools (`aot_pools`/`aot_npools`, D-017).  The integrated runtime
    signature is `e15efcb726b4e995` and header identity `ce4f032c1d64eb6c`;
    DYNABI stays `luanc-dynamic-6`, and modules are never shared across
    trees.
- The adapter (`compiler/interop/src/lnc_api.c`, `lnc_aux.c`) lives outside
  the runtime directory.  It includes `luanc_rt.h` because it is the bridge;
  modules never do.
- Public module ABI: `compiler/interop/include/luanc/lnc.h` (opaque
  `lua_State`, plain scalar types, versioned).  `lnc_aux.h` is the auxiliary
  library.  `lnc_host.h` is only for generated glue.

## 2. Runtime changes (luanc_rt.h / luanc_rt.c)

### 2.1 Header

| Addition | Purpose |
| --- | --- |
| `LNC_TLIGHTUD` (9), `LNC_TUSERDATA` (10) | value tags for light and full userdata |
| `LNC_GCUSERDATA` (7) | GC object type of a full userdata |
| `struct lnc_udata` | header + metatable + payload length + user values + payload |
| `lnc_newuserdata`, `lnc_newlightud`, `lnc_touserdata`, `lnc_isuserdata`, `lnc_islightud` | allocation and inspection primitives |

`lnc_value` already has a 16-byte tagged layout; userdata reuse the `gc`
union member, so `sizeof(lnc_value)` does not change.

### 2.2 Implementation hooks

Each is either guarded or a no-op for existing types:

1. `lnc_markvalue`: mark `LNC_TUSERDATA` (light userdata are immediate).
2. `lnc_cleared`: weak-table clearing sees userdata as collectable.
3. Ephemeron convergence: userdata values are marked like tables.
4. `lnc_propagate`: `LNC_GCUSERDATA` marks its metatable and user values.
5. `lnc_call_finalizer`: a userdata with `__gc` is finalized like a table;
   errors stay protected and swallowed.
6. Sweep and `lnc_closestate`: free the userdata allocation by its recorded
   total size.
7. `lnc_typename`: both userdata kinds report `"userdata"`.
8. `lnc_getmetatable`: full userdata return their own metatable; light
   userdata have none.
9. `lnc_tostring`: `__tostring`, `__name` and the default `userdata: %p`.
10. `lnc_equal_slow`: `__eq` applies to full userdata (not to light ones).

Finalizer registration is *not* in the runtime: `lua_setmetatable` in the
adapter calls `lnc_mark_finalizable` when it attaches a metatable with
`__gc`, mirroring `luaC_checkfinalizer`.

11. When a thread object is swept or the state closes,
    `lnc_interop_thread_freed(S, t)` lets the SDK release the API state it
    keeps for that coroutine; `lnc_removeroot(S, rb)` unlinks one root block
    registered with `lnc_addroot`.  Both are declared under `LNC_INTEROP` and
    implemented by the SDK, so a build without the SDK does not reference
    them.  Without the hook a coroutine's API state (and a permanent GC root
    of the thread) would accumulate until the process ended.

## 3. Compiler changes (outside the runtime)

All of them are inert unless the manifest declares `interop`.

| File | Change | Default behavior |
| --- | --- | --- |
| `backend/c/emit.lua` | include `luanc/lnc_host.h` and call `lnc_interop_open(S)` after `lnc_openlibs` when `opts.interop` | unchanged |
| `backend/c/build.lua` | when `opts.interop`: `-DLNC_INTEROP`, SDK include path, compile SDK + glue + module sources, extra link flags | unchanged |
| `backend/c/init.lua` | interop builds always use the separate-compilation path | unchanged |
| `driver.lua` | pass the manifest `interop` table (paths resolved), allow `require` of native modules in the module graph, include the SDK and module sources in the artifact cache key | unchanged |
| `manifest.lua` | no schema change needed: manifests are Lua tables and `interop` is read by the driver | unchanged |

The generated glue file is:

```c
#include "luanc_rt.h"
#include "luanc/lnc_host.h"
extern int luaopen_<module>(lua_State *L);
void lnc_interop_open(lnc_state *S) {
  lnc_interop_register(S, "<module>", luaopen_<module>);
}
```

## 4. ABI and versioning

- `LNC_SDK_VERSION` (`0.1.0`) is the interface version.  `LNC_ABI_VERSION`
  (`1`) increments on any binary-incompatible change of `lnc.h`/`lnc_aux.h`
  or of the adapter's expectations of the runtime.
- Static modules are linked into the executable, so the toolchain checks
  them at link time.  Shared modules (roadmap) will carry the ABI version and
  the runtime signature and be refused when they differ - the same rule
  Native Dynamic modules already follow.
- The interop tags are private to the `LNC_INTEROP` build.  Mixing an object
  compiled with the extension and one without it is an ABI error; the build
  defines the macro for every translation unit of an interop executable.

## 5. Acceptance checklist for the runtime owner

- [ ] `lua5.4 compiler/tests/run_tests.lua` passes.
- [ ] `lua5.4 compiler/tests/run_differential.lua` passes.
- [ ] The same suites pass with `-DLNC_INTEROP` added to the C flags.
- [ ] `compiler/interop/tests/run_interop_tests.lua` passes (SDK + authentic
      LuaFileSystem).
- [ ] ASan/UBSan builds of the interop examples are clean.
- [ ] `LUANC_GCSTRESS` runs of the interop examples are clean (see the
      pre-existing GC-stress finding below).
- [ ] `python3 tools/check-docs.py` passes if docs are touched.

## 6. Open findings for the runtime owner

1. **GC-stress defects (fixed in this branch, awaiting runtime owner
   review).**  `LUANC_GCSTRESS=1` under ASan found three heap-use-after-free
   bugs in the unmodified runtime, before any interop code ran: unrooted
   temporaries in `lnc_openlibs`, `lnc_call` collecting a C-array base, and
   `lnc_pcall` overwriting its first result when the output aliases the
   arguments.  Root cause, exact commands, ASan traces and the fixes are in
   `RUNTIME_GC_REPORT.md`; `hello.lua` and the SDK examples now run at
   `GCSTRESS=1`.  The long authentic suites are still validated at
   `GCSTRESS=50..1000` (a full collection per allocation is quadratic).
2. **`lnc_call_finalizer` only finalized tables.**  The reference finalizes
   userdata and threads; this extension adds userdata when `LNC_INTEROP` is
   defined.  Threads remain as before.
3. **`luaL_Stream` bridge.**  LuaNC io handles are `LNC_TFILE`, not
   userdata.  `luaL_checkudata(L, i, "FILE*")` returns a temporary
   `luaL_Stream` (pushed as a userdata) with the real `FILE *` and a non-NULL
   `closef` marker.  Source-compatible modules (LuaFileSystem) work; the
   temporary value stays on the stack for the duration of the C call.
