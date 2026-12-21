/* LuaNC Native SDK - public C interface for native extensions.
 *
 * This header is the ABI contract between a native module and the LuaNC
 * runtime.  It deliberately exposes no runtime structure: only opaque
 * handles, plain scalar types and functions.  A module compiled against
 * this header never includes luanc_rt.h and never sees lnc_value,
 * lnc_table or any internal layout.
 *
 * The API is a stack-based interface in the shape of the Lua C API, so
 * existing Lua modules can be ported by changing their include path.  The
 * subset implemented today is listed in compiler/interop/CAPI_MATRIX.md;
 * functions not listed there are declared only when they are implemented.
 *
 * Versioning: LNC_SDK_VERSION is the interface version and
 * LNC_ABI_VERSION changes whenever the binary contract changes.  Modules
 * built for a different ABI version are refused at load time.
 */
#ifndef LUANC_LNC_H
#define LUANC_LNC_H

#include <stddef.h>
#include <stdint.h>
#include <stdarg.h>

#define LNC_SDK_VERSION_MAJOR 0
#define LNC_SDK_VERSION_MINOR 1
#define LNC_SDK_VERSION_PATCH 0
#define LNC_SDK_VERSION "0.1.0"
#define LNC_ABI_VERSION 1

#ifdef __cplusplus
extern "C" {
#endif

/* Opaque interface state handed to every C function. */
typedef struct lua_State lua_State;

typedef int64_t lua_Integer;
typedef uint64_t lua_Unsigned;
typedef double lua_Number;

typedef int (*lua_CFunction)(lua_State *L);
typedef ptrdiff_t lua_KContext;
typedef int (*lua_KFunction)(lua_State *L, int status, lua_KContext ctx);
typedef void *(*lua_Alloc)(void *ud, void *ptr, size_t osize, size_t nsize);

/* Value types: the numbering matches the Lua 5.4 C API so modules that
 * compare against LUA_T* keep working unchanged. */
#define LUA_TNONE          (-1)
#define LUA_TNIL           0
#define LUA_TBOOLEAN       1
#define LUA_TLIGHTUSERDATA 2
#define LUA_TNUMBER        3
#define LUA_TSTRING        4
#define LUA_TTABLE         5
#define LUA_TFUNCTION      6
#define LUA_TUSERDATA      7
#define LUA_TTHREAD        8

/* Number of types (LUA_TNIL .. LUA_TTHREAD). */
#define LUA_NUMTYPES 9

#define LUA_MULTRET (-1)
#define LUA_MINSTACK 20

/* Comparison operators for lua_compare (same numbering as the reference). */
#define LUA_OPEQ 1
#define LUA_OPLT 2
#define LUA_OPLE 3

#define LUA_REGISTRYINDEX (-1001000)
#define lua_upvalueindex(i) (LUA_REGISTRYINDEX - (i))

/* Status codes (same values as the reference). */
#define LUA_OK 0
#define LUA_YIELD 1
#define LUA_ERRRUN 2
#define LUA_ERRSYNTAX 3
#define LUA_ERRMEM 4
#define LUA_ERRERR 5

/* Registry reference sentinels. */
#define LUA_NOREF (-2)
#define LUA_REFNIL (-1)

/* GC options (lua_gc). */
#define LUA_GCSTOP 0
#define LUA_GCRESTART 1
#define LUA_GCCOLLECT 2
#define LUA_GCCOUNT 3
#define LUA_GCCOUNTB 4
#define LUA_GCSTEP 5
#define LUA_GCSETPAUSE 6
#define LUA_GCSETSTEPMUL 7
#define LUA_GCISRUNNING 9

/* --- State ---------------------------------------------------------- */
/* A state is created by the runtime, never by a module: there is no
 * lua_newstate in the LuaNC SDK (the executable owns its state).  The
 * host entry points below exist for engines that embed the runtime (the
 * LÖVE Native phase): a module must not call them. */
void lua_close(lua_State *L);

/* --- Basic stack operations ----------------------------------------- */
int lua_absindex(lua_State *L, int idx);
int lua_gettop(lua_State *L);
void lua_settop(lua_State *L, int idx);
void lua_pushvalue(lua_State *L, int idx);
void lua_rotate(lua_State *L, int idx, int n);
void lua_copy(lua_State *L, int fromidx, int toidx);
int lua_checkstack(lua_State *L, int n);
void lua_xmove(lua_State *from, lua_State *to, int n);

/* --- Access --------------------------------------------------------- */
int lua_type(lua_State *L, int idx);
const char *lua_typename(lua_State *L, int tp);
int lua_iscfunction(lua_State *L, int idx);
int lua_isfunction(lua_State *L, int idx);
int lua_istable(lua_State *L, int idx);
int lua_isuserdata(lua_State *L, int idx);
int lua_islightuserdata(lua_State *L, int idx);
int lua_isnil(lua_State *L, int idx);
int lua_isboolean(lua_State *L, int idx);
int lua_isthread(lua_State *L, int idx);
int lua_isnone(lua_State *L, int idx);
int lua_isnoneornil(lua_State *L, int idx);
int lua_isnumber(lua_State *L, int idx);
int lua_isstring(lua_State *L, int idx);
int lua_isinteger(lua_State *L, int idx);
int lua_toboolean(lua_State *L, int idx);
const char *lua_tolstring(lua_State *L, int idx, size_t *len);
lua_Number lua_tonumberx(lua_State *L, int idx, int *pisnum);
lua_Integer lua_tointegerx(lua_State *L, int idx, int *pisnum);
int lua_toboolean(lua_State *L, int idx);
const void *lua_topointer(lua_State *L, int idx);
void *lua_touserdata(lua_State *L, int idx);
lua_CFunction lua_tocfunction(lua_State *L, int idx);

/* --- Push ----------------------------------------------------------- */
void lua_pushnil(lua_State *L);
void lua_pushnumber(lua_State *L, lua_Number n);
void lua_pushinteger(lua_State *L, lua_Integer n);
const char *lua_pushlstring(lua_State *L, const char *s, size_t len);
const char *lua_pushstring(lua_State *L, const char *s);
const char *lua_pushfstring(lua_State *L, const char *fmt, ...);
const char *lua_pushvfstring(lua_State *L, const char *fmt, va_list argp);
void lua_pushcclosure(lua_State *L, lua_CFunction fn, int n);
void lua_pushboolean(lua_State *L, int b);
void lua_pushlightuserdata(lua_State *L, void *p);
void lua_pushglobaltable(lua_State *L);
void lua_createtable(lua_State *L, int narr, int nrec);

/* --- Get functions -------------------------------------------------- */
int lua_gettable(lua_State *L, int idx);
int lua_getfield(lua_State *L, int idx, const char *k);
int lua_geti(lua_State *L, int idx, lua_Integer n);
int lua_rawget(lua_State *L, int idx);
int lua_rawgeti(lua_State *L, int idx, lua_Integer n);
int lua_rawgetp(lua_State *L, int idx, const void *p);
int lua_rawequal(lua_State *L, int index1, int index2);
int lua_compare(lua_State *L, int index1, int index2, int op);
lua_Alloc lua_getallocf(lua_State *L, void **ud);
lua_Unsigned lua_rawlen(lua_State *L, int idx);
int lua_getglobal(lua_State *L, const char *name);
int lua_getmetatable(lua_State *L, int objindex);
void lua_getuservalue(lua_State *L, int idx);

/* --- Set functions -------------------------------------------------- */
void lua_settable(lua_State *L, int idx);
void lua_setfield(lua_State *L, int idx, const char *k);
void lua_seti(lua_State *L, int idx, lua_Integer n);
void lua_rawset(lua_State *L, int idx);
void lua_rawseti(lua_State *L, int idx, lua_Integer n);
void lua_rawsetp(lua_State *L, int idx, const void *p);
void lua_setglobal(lua_State *L, const char *name);
int lua_setmetatable(lua_State *L, int objindex);
void lua_setuservalue(lua_State *L, int idx);

/* --- Calls ---------------------------------------------------------- */
void lua_callk(lua_State *L, int nargs, int nresults, lua_KContext ctx,
               lua_KFunction k);
int lua_pcallk(lua_State *L, int nargs, int nresults, int errfunc,
               lua_KContext ctx, lua_KFunction k);
int lua_error(lua_State *L);
int lua_next(lua_State *L, int idx);
void lua_concat(lua_State *L, int n);
void lua_len(lua_State *L, int idx);
size_t lua_stringtonumber(lua_State *L, const char *s);
int lua_gc(lua_State *L, int what, ...);

/* --- Userdata ------------------------------------------------------- */
void *lua_newuserdatauv(lua_State *L, size_t size, int nuvalue);

/* --- Upvalues ------------------------------------------------------- */
const char *lua_getupvalue(lua_State *L, int funcindex, int n);
const char *lua_setupvalue(lua_State *L, int funcindex, int n);
void *lua_upvalueid(lua_State *L, int fidx, int n);
void lua_upvaluejoin(lua_State *L, int fidx1, int n1, int fidx2, int n2);

/* --- Coroutines / threads ------------------------------------------- */
lua_State *lua_newthread(lua_State *L);
int lua_resume(lua_State *L, lua_State *from, int nargs, int *nresults);
int lua_yieldk(lua_State *L, int nresults, lua_KContext ctx, lua_KFunction k);
int lua_yield(lua_State *L, int nresults);
int lua_pushthread(lua_State *L);
lua_State *lua_tothread(lua_State *L, int idx);
lua_CFunction lua_atpanic(lua_State *L, lua_CFunction panicf);
int lua_status(lua_State *L);
int lua_isyieldable(lua_State *L);

/* --- Lua 5.1 compatibility aliases (LÖVE Native phase) -------------- */
/* The engine ecosystem was written for the Lua 5.1 API; these aliases map
 * the parts that have an exact 5.4 equivalent.  lua_newthread/lua_resume
 * are provided above with their 5.4 signatures; LÖVE's luax_resume shim
 * selects the 5.4 call shape when LUA_VERSION_NUM is 504. */
#define lua_objlen(L, i) lua_rawlen(L, (i))
int lua_cpcall(lua_State *L, lua_CFunction func, void *ud);
int lua_getctx(lua_State *L, int *ctx);

/* --- Convenience macros (same shape as the reference) ---------------- */
#define lua_pop(L, n) lua_settop(L, -(n) - 1)
#define lua_insert(L, idx) lua_rotate(L, (idx), 1)
#define lua_remove(L, idx) (lua_rotate(L, (idx), -1), lua_pop(L, 1))
#define lua_replace(L, idx) (lua_copy(L, -1, (idx)), lua_pop(L, 1))
#define lua_tostring(L, i) lua_tolstring(L, (i), NULL)
#define lua_tonumber(L, i) lua_tonumberx(L, (i), NULL)
#define lua_tointeger(L, i) lua_tointegerx(L, (i), NULL)
#define lua_pushliteral(L, s) lua_pushstring(L, "" s)
#define lua_newtable(L) lua_createtable(L, 0, 0)
#define lua_register(L, n, f) \
  (lua_pushcfunction(L, (f)), lua_setglobal(L, (n)))
#define lua_pushcfunction(L, f) lua_pushcclosure(L, (f), 0)
#define lua_call(L, n, r) lua_callk(L, (n), (r), 0, NULL)
#define lua_pcall(L, n, r, f) lua_pcallk(L, (n), (r), (f), 0, NULL)
#define lua_newuserdata(L, s) lua_newuserdatauv(L, (s), 1)

#ifdef __cplusplus
}
#endif
#endif
