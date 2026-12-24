# LÖVE games written for Lua 5.1/LuaJIT on a Lua 5.4 runtime

LuaNC targets Lua 5.4 semantics.  LÖVE's C API compatibility layer
(`lnc.h` aliases, `luaL_register`, `lua_objlen`, `lua_cpcall`, ...) makes the
*engine* compile; it does not make LuaJIT games run unchanged.  This table is
the honest inventory for L1-L2.

| 5.1/LuaJIT feature | Lua 5.4 behaviour | What LOVE Native does |
| --- | --- | --- |
| `unpack(t)` | only `table.unpack` | boot compat sets `unpack = table.unpack` |
| `loadstring(s)` | only `load(s)` | not provided; strict AOT rejects run-time chunks through `load` with a diagnostic |
| `setfenv` / `getfenv` | removed (`_ENV` instead) | not provided; a game using them must be ported |
| `module(...)` | removed | not provided |
| `math.pow`, `math.mod`, `math.frexp`, `math.ldexp` | removed | documented; a port uses `^`, `%`, and arithmetic |
| `table.maxn` | removed | not provided |
| `string.gfind` | renamed `string.gmatch` | not provided |
| `bit` library (LuaJIT) | absent | not provided; `love.math` and Lua 5.4 operators cover most uses |
| `%d` with a float argument | error (`number has no integer representation`) | the runtime reports the 5.4 error |
| `os.execute` return | `ok, how, code` | the 5.4 shape (games that read the number break) |
| `coroutine.running()` | returns thread, ismain | the 5.4 shape |
| integer subtype | `1 // 1`, `math.type`, `%d` | 5.4 semantics; no 5.1 emulation |
| `string.format("%q")`, vararg `arg` | different | 5.4 semantics |
| `collectgarbage("count")` units | KiB | same |

The compat aliases are installed by the AOT launcher, not by the engine, and
are visible in the generated registry.  They are conveniences, not a claim of
Lua 5.1 language compatibility: `LUA_VERSION_NUM` stays 504 so the engine and
the game see the same runtime.
