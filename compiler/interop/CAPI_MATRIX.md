# C API compatibility matrix

Exact state of the Lua 5.4 C API subset implemented by `compiler/interop`.
No claim of full compatibility: this table is the claim.

Legend: **yes** implemented and exercised; **part** implemented with a
documented limitation; **n/a** deliberately unavailable in an AOT
executable; **no** not implemented (not declared by the SDK).

Evidence is the interop test runner (`tests/run_interop_tests.lua`):
`hello` = the SDK example, `api` = the SDK self-test module, `lfs` = the
authentic LuaFileSystem 1.9.0 suite.

## Core API (`luanc/lnc.h`)

### Stack and indices
| Function | Status | Notes |
| --- | --- | --- |
| `lua_absindex` | yes | |
| `lua_gettop` | yes | frame-relative |
| `lua_settop` | yes | negative indices included |
| `lua_pop` (macro) | yes | |
| `lua_pushvalue` | yes | |
| `lua_rotate` | yes | `lua_insert`/`lua_remove`/`lua_replace` are macros over it |
| `lua_copy` | yes | registry cannot be replaced |
| `lua_checkstack` | yes | grows the API stack; bounded by memory |
| `lua_xmove` | part | only between states of the same LuaNC runtime |
| independent states | yes | the C API, the AOT bridge and the generated AOT constant pools are all per runtime state: two states in one process share no stacks, registries or constants, and each frees its pools at close (`compiler/tests/run_multistate.lua` runs one AOT program on two states, closes one and keeps running the other) |
| `lua_upvalueindex` (macro) | yes | |

### Access and conversion
| Function | Status | Notes |
| --- | --- | --- |
| `lua_type`, `lua_typename` | yes | `LNC_TFILE` and full userdata both report userdata |
| `lua_is*` family | yes | `lua_isnumber`/`lua_isstring` follow the reference coercions |
| `lua_toboolean` | yes | |
| `lua_tolstring` | yes | number conversion happens in place; binary strings keep the length |
| `lua_tonumberx`, `lua_tointegerx` | yes | string coercion via the runtime's parser; integer conversion requires an exact value |
| `lua_topointer` | yes | |
| `lua_touserdata` | yes | full userdata payload, light pointer, io handle object |
| `lua_tocfunction` | yes | only for functions created by this SDK |
| `lua_tothread` | yes | returns the per-thread API state (same pointer for the same thread) |

### Push
| Function | Status | Notes |
| --- | --- | --- |
| `lua_pushnil`, `lua_pushnumber`, `lua_pushinteger`, `lua_pushboolean` | yes | |
| `lua_pushlstring`, `lua_pushstring`, `lua_pushliteral` | yes | data is copied into the runtime |
| `lua_pushfstring`, `lua_pushvfstring` | yes | `%s %d %I %f %g %p %c %U %u %x %%` |
| `lua_pushcclosure`, `lua_pushcfunction` | yes | up to `n` upvalues, shared cells |
| `lua_pushlightuserdata` | yes | immediate value, identity by pointer |
| `lua_pushglobaltable` | yes | |
| `lua_createtable`, `lua_newtable` | yes | size hints ignored (the runtime grows) |
| `lua_pushthread` | yes | pushes the running thread; returns 1 for the main thread |

### Tables and fields
| Function | Status | Notes |
| --- | --- | --- |
| `lua_gettable`, `lua_getfield`, `lua_geti` | yes | metamethods honored |
| `lua_rawget`, `lua_rawgeti`, `lua_rawgetp` | yes | |
| `lua_settable`, `lua_setfield`, `lua_seti` | yes | |
| `lua_rawset`, `lua_rawseti`, `lua_rawsetp` | yes | |
| `lua_rawequal` | yes | no metamethods |
| `lua_rawlen` | yes | strings, tables, userdata payload |
| `lua_getglobal`, `lua_setglobal` | yes | |
| `lua_next` | yes | follows the runtime's stable iteration |
| `lua_getmetatable`, `lua_setmetatable` | yes | set refuses io handles (their metatable is shared) |
| `lua_getuservalue`, `lua_setuservalue` | part | user value 1 only (`lua_getiuservalue`/`lua_setiuservalue` are not provided) |

### Calls and protected calls
| Function | Status | Notes |
| --- | --- | --- |
| `lua_callk` | part | a continuation is accepted but never called: the C function resumes in place after a yield (stackful coroutines), so the call returns normally |
| `lua_pcallk` | part | same continuation behaviour; message handler supported |
| `lua_error` | yes | longjmp through the runtime's protected boundary |
| `lua_concat` | yes | |
| `lua_len` | yes | metamethods honored |
| `lua_stringtonumber` | part | decimal/hex integers and decimal floats; no hex floats |
| `lua_gc` | part | collect/count/stop/restart/isrunning/setpause; step is a checkpoint, setstepmul is a no-op |
| `lua_load`, `lua_dump` | n/a | an AOT executable has no run-time loader (strict-mode contract) |

### Userdata, upvalues, coroutines
| Function | Status | Notes |
| --- | --- | --- |
| `lua_newuserdatauv`, `lua_newuserdata` | yes | aligned payload, user values, finalizer through the metatable |
| `lua_getupvalue`, `lua_setupvalue` | yes | C and Lua closures; no debug names (empty string) |
| `lua_upvalueid`, `lua_upvaluejoin` | yes | |
| `lua_status` | part | `LUA_OK` or `LUA_YIELD` from the runtime thread status; a dead thread with an error reports `LUA_OK` (the error is returned by `lua_resume`) |
| `lua_isyieldable` | yes | false on the main thread or at a non-yieldable C boundary |
| `lua_newthread`, `lua_resume`, `lua_yield(k)` | part | one API state per runtime thread, created on demand and freed when the thread object is collected (the runtime notifies the SDK) or when the runtime state closes; `lua_resume` on the main state runs the function below the arguments (the shape LOVE's boot relies on); a `lua_KFunction` is never called because the C function itself resumes after the yield (a side-effecting continuation is not supported); results are capped at 64 values per resume/yield |
| `lua_close` | yes | host entry point: closes a state created by `luaL_newstate` |
| `lua_arith`, `lua_compare`, `lua_atpanic`, `lua_version`, `lua_getallocf`, `lua_setallocf`, `lua_setwarnf`, `lua_warning`, `lua_getextraspace`, `lua_newstate` | no | the runtime creates the state (`luaL_newstate` is the host entry point) |
| `lua_objlen` (5.1 alias) | yes | macro over `lua_rawlen` |
| `lua_cpcall` (5.1) | yes | protected call with a light userdata argument |

## Auxiliary library (`luanc/lnc_aux.h`)

| Function | Status | Notes |
| --- | --- | --- |
| `luaL_checkversion_` | yes | no-op |
| `luaL_getmetafield`, `luaL_callmeta` | yes | |
| `luaL_tolstring` | yes | `__tostring`, then the reference fallbacks |
| `luaL_argerror`, `luaL_typeerror` | yes | no function name in the message (no debug info) |
| `luaL_checklstring`, `luaL_checkstring`, `luaL_optlstring`, `luaL_optstring` | yes | |
| `luaL_checknumber`, `luaL_optnumber`, `luaL_checkinteger`, `luaL_optinteger` | yes | |
| `luaL_checkstack`, `luaL_checktype`, `luaL_checkany`, `luaL_checkoption` | yes | |
| `luaL_checkudata`, `luaL_testudata` | yes | metatable identity; the `FILE*` bridge is documented in INTEGRATION.md |
| `luaL_where` | part | empty prefix: AOT executables carry no debug info |
| `luaL_error` | yes | |
| `luaL_fileresult` | yes | |
| `luaL_execresult` | part | POSIX exit/signal decoding; the reference's exact tuple differs on Windows |
| `luaL_newmetatable`, `luaL_setmetatable` | yes | |
| `luaL_ref`, `luaL_unref` | yes | registry or any table, free list included |
| `luaL_loadbufferx`, `luaL_loadstring`, `luaL_loadfilex` | n/a | always returns the AOT error |
| `luaL_len` | yes | |
| `luaL_gsub` | yes | |
| `luaL_setfuncs`, `luaL_newlib`, `luaL_newlibtable`, `luaL_getsubtable` | yes | |
| `luaL_traceback` | part | message only, no stack |
| `luaL_requiref` | yes | |
| `luaL_Buffer` family | yes | `buffinit`, `prepbuffer`, `prepbuffsize`, `addlstring`, `addstring`, `addchar`, `addvalue`, `pushresult`, `pushresultsize`, `buffinitsize` |
| `luaL_Stream` | yes | type provided for source compatibility |
| `luaL_newstate`, `luaL_openlibs` | yes | host entry points for embedding engines (LÖVE Native L0); a module must not call them |
| `luaL_register` (Lua 5.1) | yes | register a library table in `package.loaded` and a global |

## Authentic-module evidence

| Module | Version / commit | Surface used | Result |
| --- | --- | --- | --- |
| LuaFileSystem | 1.9.0, `146ab45` | userdata, metatables, `luaL_checkudata`, `luaL_Stream`, `lua_push*`, `lua_setfield`, `luaL_newlib`, `luaL_error` | its own `tests/test.lua` prints `Ok!` and exits 0, also under ASan/UBSan with `LUANC_GCSTRESS=50` and `500` |
| LPeg | 1.1.0, `759d3d7` | upvalues, userdata, `luaL_Buffer`, `lua_compare`, `lua_getallocf`, `lua_pushfstring`, `luaL_argerror` | authentic `test.lua` (truncated only before the `re` module section) passes in dynamic mode; it found and fixed two SDK bugs (`lua_pushlstring(NULL, 0)` and C precision in `lua_pushvfstring`) |

## What "no" would take

The missing core pieces for full 5.4 surface are `lua_load`/`lua_dump`
(contradicted by the AOT contract), and debug information (`luaL_where`,
function names, `luaL_traceback`).  Each is tracked in `ROADMAP.md` with its
impact and cost.
