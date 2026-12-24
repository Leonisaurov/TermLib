# LuaJIT FFI in an AOT world - strategy (I5.3)

Status: investigation.  Nothing here is claimed as implemented; the
recommendation is the one the corpus evidence supports.

## Why it matters

Two pinned corpus projects fail for this reason alone and for no other:

- `lilybeevee/bab-be-u` (`bc707d9`): `lib/discordRPC.lua` declares Discord's
  C API with `ffi.cdef` and calls it through `ffi.load`.
- `a327ex/SNKRX` (`6b93a64`, MIT): `engine/external/clipper.lua` declares the
  polyclipping API, loads `polyclipping`, wraps pointers with `ffi.gc` and
  reads C structs.

Both run under conventional LÖVE (which ships LuaJIT).  They are not broken
games: they use a LuaJIT extension.  A truthful compatibility table says so
(`corpus/README.md`), and the question is what could be offered instead.

`ffi` is not one feature but four, with different feasibility:

| Use | Example | AOT feasibility |
| --- | --- | --- |
| `cdef` of a C API + `ffi.load` | both projects | high: it is a binding to a C library |
| pointer wrappers with `ffi.gc` | clipper paths | high: userdata with a `__gc` in a native module |
| C structs and arrays in Lua memory | clipper vertices | medium: needs a struct layout and accessor generation |
| callbacks from C into Lua, varargs, `ffi.cast` tricks | not in these two | low in strict AOT |

## The four strategies

1. **Existing declarative bindings.**  The SDK already has one:
   `compiler/interop/tools/bindgen.lua` reads a declaration table (functions,
   argument types, ownership) and emits plain C wrappers built AOT.  It covers
   what these two projects need first (functions, `const char *`, `void *`,
   `owned` returns); arrays, callbacks and struct layout are its documented
   gaps (`DISTRIBUTION.md`).  Cost: writing one declaration per library - the
   `cdef` in the game is already that declaration, in another syntax.

2. **Ahead-of-time generation of bindings from `ffi.cdef`.**  The `cdef` calls
   in both projects are string literals in source, so a tool can extract them
   at build time.  Parsing C declarations is the hard part; reuse the
   bindgen emitter by translating the parsed declarations into its table.
   Dynamic `cdef` (a string built at run time) would be an error in strict
   AOT, like any run-time compilation.  This is the most automatic path but
   the largest tool.

3. **C library integration through the SDK.**  Treat the library as what it
   is: a C dependency of the project.  Build it (or link the system one),
   write a small module with `bindgen`, and call it from Lua with ordinary
   functions.  This is the smallest and most predictable route for a game
   like SNKRX, whose ffi use is one library wrapper; it is also the only one
   that gives the same AOT guarantees as the rest of the SDK.  The cost is
   per-library work, not per-game special cases when the module is reusable.

4. **A limited, explicit `ffi` compatibility layer.**  A module that offers
   `cdef`/`new`/`cast` over dlopen.  It can only work in Native Dynamic (it
   loads code at run time), and it would be a second, weaker execution model
   of the ffi - the "silent LuaJIT dependency" this project refuses.  If it
   exists at all, it must be an explicit `set_mode("dynamic")` choice,
   documented as such, never a fallback of strict AOT.

## Recommendation

- Strict AOT: strategy 3 (native module + `bindgen`) for libraries a game
  needs, with strategy 2 as the long-term automation once the cdef parser is
  written.  The `bindgen` declaration is the single source of the binding.
- Dynamic mode: strategy 4 can be explored later, explicitly, never as a
  default.
- The corpus keeps both games as classified failures ("requires LuaJIT's
  ffi"), so progress is visible: the day a strategy lands, the same pinned
  commit must compile and run with no game-specific patch.

No general LuaJIT FFI compatibility is claimed: `ffi` is not part of the
strict AOT language, and `CAPI_MATRIX.md` lists what the SDK actually
provides.
