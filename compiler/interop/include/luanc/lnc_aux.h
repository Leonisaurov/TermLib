/* LuaNC Native SDK - auxiliary library (luaL_* subset).
 *
 * Follows the shape of lauxlib.h from Lua 5.4 so an existing module can be
 * recompiled by pointing its includes at this SDK.  The implemented subset
 * is tracked in compiler/interop/CAPI_MATRIX.md.
 */
#ifndef LUANC_LNC_AUX_H
#define LUANC_LNC_AUX_H

#include <stddef.h>
#include <stdio.h>

#include "luanc/lnc.h"

#ifdef __cplusplus
extern "C" {
#endif

#define LUAL_BUFFERSIZE 1024

typedef struct luaL_Reg {
  const char *name;
  lua_CFunction func;
} luaL_Reg;

/* File-handle userdata layout of the reference lauxlib.  LuaNC's io handles
 * are native file values, not userdata; luaL_checkudata("FILE*") still
 * accepts them so source-compatible modules can use their FILE *. */
typedef struct luaL_Stream {
  FILE *f;
  lua_CFunction closef;
} luaL_Stream;

#define LUA_NOREF (-2)
#define LUA_REFNIL (-1)

#define luaL_getmetatable(L, n) \
  (lua_getfield(L, LUA_REGISTRYINDEX, (n)))
#define luaL_argcheck(L, cond, arg, extramsg) \
  ((void)((cond) || luaL_argerror(L, (arg), (extramsg))))
#define luaL_argexpected(L, cond, arg, tname) \
  ((void)((cond) || luaL_typeerror(L, (arg), (tname))))
#define luaL_checkstring(L, n) (luaL_checklstring(L, (n), NULL))
#define luaL_optstring(L, n, d) (luaL_optlstring(L, (n), (d), NULL))
#define luaL_typename(L, i) lua_typename(L, lua_type(L, (i)))
#define luaL_dofile(L, fn) \
  (luaL_loadfile(L, fn) || lua_pcall(L, 0, LUA_MULTRET, 0))
#define luaL_dostring(L, s) \
  (luaL_loadstring(L, s) || lua_pcall(L, 0, LUA_MULTRET, 0))
#define luaL_newlibtable(L, l) \
  lua_createtable(L, 0, (int)(sizeof(l) / sizeof((l)[0]) - 1))
#define luaL_newlib(L, l) \
  (luaL_newlibtable(L, l), luaL_setfuncs(L, l, 0))
#define luaL_pushfail(L) lua_pushnil(L)

void luaL_checkversion_(lua_State *L, lua_Number ver, size_t sz);
#define luaL_checkversion(L) \
  luaL_checkversion_(L, 504.0, (size_t)sizeof(lua_Integer))

/* Host entry points (engines embedding the runtime) and Lua 5.1 aliases. */
lua_State *luaL_newstate(void);
void luaL_openlibs(lua_State *L);
void luaL_register(lua_State *L, const char *libname, const luaL_Reg *l);

int luaL_getmetafield(lua_State *L, int obj, const char *e);
int luaL_callmeta(lua_State *L, int obj, const char *e);
const char *luaL_tolstring(lua_State *L, int idx, size_t *len);
int luaL_argerror(lua_State *L, int arg, const char *extramsg);
int luaL_typeerror(lua_State *L, int arg, const char *tname);
const char *luaL_checklstring(lua_State *L, int arg, size_t *len);
const char *luaL_optlstring(lua_State *L, int arg, const char *def, size_t *len);
lua_Number luaL_checknumber(lua_State *L, int arg);
lua_Number luaL_optnumber(lua_State *L, int arg, lua_Number def);
lua_Integer luaL_checkinteger(lua_State *L, int arg);
lua_Integer luaL_optinteger(lua_State *L, int arg, lua_Integer def);
void luaL_checkstack(lua_State *L, int sz, const char *msg);
void luaL_checktype(lua_State *L, int arg, int t);
void luaL_checkany(lua_State *L, int arg);
int luaL_checkoption(lua_State *L, int arg, const char *def,
                     const char *const lst[]);
void *luaL_checkudata(lua_State *L, int ud, const char *tname);
void *luaL_testudata(lua_State *L, int ud, const char *tname);
void luaL_where(lua_State *L, int lvl);
int luaL_error(lua_State *L, const char *fmt, ...);
int luaL_fileresult(lua_State *L, int stat, const char *fname);
int luaL_execresult(lua_State *L, int stat);

int luaL_newmetatable(lua_State *L, const char *tname);
void luaL_setmetatable(lua_State *L, const char *tname);
int luaL_ref(lua_State *L, int t);
void luaL_unref(lua_State *L, int t, int ref);
int luaL_loadbufferx(lua_State *L, const char *buff, size_t sz,
                     const char *name, const char *mode);
int luaL_loadbuffer(lua_State *L, const char *buff, size_t sz,
                    const char *name);
int luaL_loadstring(lua_State *L, const char *s);
int luaL_loadfilex(lua_State *L, const char *filename, const char *mode);
#define luaL_loadfile(L, f) luaL_loadfilex(L, (f), NULL)
lua_Integer luaL_len(lua_State *L, int idx);
const char *luaL_gsub(lua_State *L, const char *s, const char *p, const char *r);
void luaL_setfuncs(lua_State *L, const luaL_Reg *l, int nup);
int luaL_getsubtable(lua_State *L, int idx, const char *fname);
void luaL_traceback(lua_State *L, lua_State *L1, const char *msg, int level);
void luaL_requiref(lua_State *L, const char *modname, lua_CFunction openf,
                  int glb);

/* luaL_Buffer: growable byte buffer. */
typedef struct luaL_Buffer {
  char *b;
  size_t size;
  size_t n;
  lua_State *L;
} luaL_Buffer;

#define luaL_buffinit(L, B) \
  ((B)->L = (L), (B)->b = NULL, (B)->size = 0, (B)->n = 0)
#define luaL_prepbuffer(B) luaL_prepbuffsize(B, LUAL_BUFFERSIZE)
#define luaL_buffinitsize(L, B, sz) (luaL_buffinit(L, B), luaL_prepbuffsize(B, sz))

char *luaL_prepbuffsize(luaL_Buffer *B, size_t sz);
void luaL_addlstring(luaL_Buffer *B, const char *s, size_t l);
void luaL_addstring(luaL_Buffer *B, const char *s);
void luaL_addvalue(luaL_Buffer *B);
void luaL_addchar(luaL_Buffer *B, char c);
void luaL_pushresult(luaL_Buffer *B);
void luaL_pushresultsize(luaL_Buffer *B, size_t sz);

#ifdef __cplusplus
}
#endif

#endif
