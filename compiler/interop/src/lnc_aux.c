/* LuaNC Native SDK - auxiliary library implementation.
 *
 * Companion of lnc_api.c: helpers in the shape of lauxlib.h.  Everything
 * here is built on the public SDK only (no runtime internals), except the
 * userdata checks that live in lnc_api.c where the stack representation is
 * visible.
 */
#include "luanc/lnc.h"
#include "luanc/lnc_aux.h"

#include <errno.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#if defined(__unix__) || defined(__APPLE__)
#include <sys/wait.h>
#endif

void luaL_checkversion_(lua_State *L, lua_Number ver, size_t sz) {
  (void)L; (void)ver; (void)sz;
}

/* ------------------------------------------------------------------ */
/* Errors and argument checking                                       */
/* ------------------------------------------------------------------ */

void luaL_where(lua_State *L, int lvl) {
  (void)lvl;
  /* No debug information is available in an AOT executable; the reference
   * prefixes errors with "file:line:".  The SDK returns an empty prefix. */
  lua_pushliteral(L, "");
}

int luaL_error(lua_State *L, const char *fmt, ...) {
  va_list argp;
  va_start(argp, fmt);
  luaL_where(L, 1);
  lua_pushvfstring(L, fmt, argp);
  va_end(argp);
  lua_concat(L, 2);
  return lua_error(L);
}

int luaL_argerror(lua_State *L, int arg, const char *extramsg) {
  /* No function name is available without debug info. */
  return luaL_error(L, "bad argument #%d (%.200s)", arg, extramsg);
}

int luaL_typeerror(lua_State *L, int arg, const char *tname) {
  const char *msg;
  const char *typearg;
  if (lua_getmetatable(L, arg)) {
    lua_pushliteral(L, "__name");
    if (lua_rawget(L, -2) == LUA_TSTRING) {
      typearg = lua_tostring(L, -1);
    } else {
      lua_pop(L, 1);
      typearg = luaL_typename(L, arg);
    }
  } else {
    typearg = luaL_typename(L, arg);
  }
  msg = lua_pushfstring(L, "%s expected, got %s", tname, typearg);
  return luaL_argerror(L, arg, msg);
}

const char *luaL_checklstring(lua_State *L, int arg, size_t *len) {
  const char *s = lua_tolstring(L, arg, len);
  if (!s) luaL_typeerror(L, arg, "string");
  return s;
}

const char *luaL_optlstring(lua_State *L, int arg, const char *def, size_t *len) {
  if (lua_isnoneornil(L, arg)) {
    if (len) *len = (def ? strlen(def) : 0);
    return def;
  }
  return luaL_checklstring(L, arg, len);
}

lua_Number luaL_checknumber(lua_State *L, int arg) {
  int isnum;
  lua_Number d = lua_tonumberx(L, arg, &isnum);
  if (!isnum) luaL_typeerror(L, arg, "number");
  return d;
}

lua_Number luaL_optnumber(lua_State *L, int arg, lua_Number def) {
  return lua_isnoneornil(L, arg) ? def : luaL_checknumber(L, arg);
}

lua_Integer luaL_checkinteger(lua_State *L, int arg) {
  int isnum;
  lua_Integer d = lua_tointegerx(L, arg, &isnum);
  if (!isnum) luaL_typeerror(L, arg, "number");
  return d;
}

lua_Integer luaL_optinteger(lua_State *L, int arg, lua_Integer def) {
  return lua_isnoneornil(L, arg) ? def : luaL_checkinteger(L, arg);
}

void luaL_checkstack(lua_State *L, int sz, const char *msg) {
  if (!lua_checkstack(L, sz)) {
    if (msg) luaL_error(L, "stack overflow (%s)", msg);
    else luaL_error(L, "stack overflow");
  }
}

void luaL_checktype(lua_State *L, int arg, int t) {
  if (lua_type(L, arg) != t) {
    luaL_argerror(L, arg,
      lua_pushfstring(L, "%s expected, got %s", lua_typename(L, t),
                      luaL_typename(L, arg)));
  }
}

void luaL_checkany(lua_State *L, int arg) {
  if (lua_type(L, arg) == LUA_TNONE) luaL_argerror(L, arg, "value expected");
}

int luaL_checkoption(lua_State *L, int arg, const char *def,
                     const char *const lst[]) {
  const char *name = (def) ? luaL_optstring(L, arg, def) : luaL_checkstring(L, arg);
  int i;
  for (i = 0; lst[i]; i++) {
    if (strcmp(lst[i], name) == 0) return i;
  }
  return luaL_argerror(L, arg,
    lua_pushfstring(L, "invalid option '%s'", name));
}

/* ------------------------------------------------------------------ */
/* Metatables and fields                                              */
/* ------------------------------------------------------------------ */

int luaL_getmetafield(lua_State *L, int obj, const char *e) {
  if (!lua_getmetatable(L, obj)) return 0;
  lua_getfield(L, -1, e);
  if (lua_isnil(L, -1)) {
    lua_pop(L, 2);
    return 0;
  }
  lua_rotate(L, -2, -1);
  lua_pop(L, 1);
  return 1;
}

int luaL_callmeta(lua_State *L, int obj, const char *e) {
  obj = lua_absindex(L, obj);
  if (!luaL_getmetafield(L, obj, e)) return 0;
  lua_pushvalue(L, obj);
  lua_call(L, 1, 1);
  return 1;
}

const char *luaL_tolstring(lua_State *L, int idx, size_t *len) {
  idx = lua_absindex(L, idx);
  if (luaL_callmeta(L, idx, "__tostring")) {
    if (!lua_isstring(L, -1)) luaL_error(L, "'__tostring' must return a string");
  } else {
    switch (lua_type(L, idx)) {
      case LUA_TNIL: lua_pushliteral(L, "nil"); break;
      case LUA_TBOOLEAN:
        lua_pushstring(L, lua_toboolean(L, idx) ? "true" : "false");
        break;
      case LUA_TNUMBER: case LUA_TSTRING:
        lua_pushvalue(L, idx);
        lua_tolstring(L, -1, NULL);
        break;
      default:
        lua_pushfstring(L, "%s: %p", luaL_typename(L, idx),
                        lua_topointer(L, idx));
        break;
    }
  }
  return lua_tolstring(L, -1, len);
}

int luaL_newmetatable(lua_State *L, const char *tname) {
  if (lua_getfield(L, LUA_REGISTRYINDEX, tname) != LUA_TNIL) {
    return 0; /* name already in use */
  }
  lua_pop(L, 1);
  lua_createtable(L, 0, 2);
  lua_pushstring(L, tname);
  lua_setfield(L, -2, "__name");
  lua_pushvalue(L, -1);
  lua_setfield(L, LUA_REGISTRYINDEX, tname);
  return 1;
}

void luaL_setmetatable(lua_State *L, const char *tname) {
  luaL_getmetatable(L, tname);
  lua_setmetatable(L, -2);
}

/* ------------------------------------------------------------------ */
/* References                                                         */
/* ------------------------------------------------------------------ */

int luaL_ref(lua_State *L, int t) {
  int ref;
  if (lua_isnil(L, -1)) {
    lua_pop(L, 1);
    return LUA_REFNIL;
  }
  t = lua_absindex(L, t);
  lua_rawgeti(L, t, 0);
  ref = (int)lua_tointeger(L, -1);
  lua_pop(L, 1);
  if (ref != 0) {
    lua_rawgeti(L, t, ref);   /* next free entry, above the value */
    lua_rawseti(L, t, 0);     /* t[0] = next free */
    lua_rawseti(L, t, ref);   /* t[ref] = value */
  } else {
    ref = (int)lua_rawlen(L, t) + 1;
    lua_rawseti(L, t, ref);
  }
  return ref;
}

void luaL_unref(lua_State *L, int t, int ref) {
  if (ref >= 0) {
    t = lua_absindex(L, t);
    lua_rawgeti(L, t, 0);
    lua_rawseti(L, t, ref);
    lua_pushinteger(L, ref);
    lua_rawseti(L, t, 0);
  }
}

/* ------------------------------------------------------------------ */
/* Loading (not available in AOT executables)                         */
/* ------------------------------------------------------------------ */

/* Defined by lnc_api.c: pushes a chunk precompiled into this executable. */
int lnc_sdk_push_aot(lua_State *L, const char *name);

static int lnc_no_load(lua_State *L, const char *name) {
  if (lnc_sdk_push_aot(L, name)) return LUA_OK;
  lua_pushfstring(L, "unable to load %s: this LuaNC executable was compiled "
                     "ahead of time and has no run-time loader",
                  name ? name : "chunk");
  return LUA_ERRSYNTAX;
}

int luaL_loadbufferx(lua_State *L, const char *buff, size_t sz,
                     const char *name, const char *mode) {
  (void)buff; (void)sz; (void)mode;
  return lnc_no_load(L, name);
}

int luaL_loadbuffer(lua_State *L, const char *buff, size_t sz,
                    const char *name) {
  return luaL_loadbufferx(L, buff, sz, name, NULL);
}

int luaL_loadstring(lua_State *L, const char *s) {
  /* Never consult the AOT registry: the registry is keyed by chunk name, and
   * a string chunk whose text happens to be a module name must not resolve
   * to that module.  Strict AOT has no run-time compiler. */
  (void)s;
  lua_pushfstring(L, "unable to load a string chunk: this LuaNC executable "
                     "was compiled ahead of time and has no run-time loader");
  return LUA_ERRSYNTAX;
}

int luaL_loadfilex(lua_State *L, const char *filename, const char *mode) {
  (void)mode;
  return lnc_no_load(L, filename);
}

/* ------------------------------------------------------------------ */
/* Misc                                                               */
/* ------------------------------------------------------------------ */

lua_Integer luaL_len(lua_State *L, int idx) {
  lua_Integer l;
  int isnum;
  lua_len(L, idx);
  l = lua_tointegerx(L, -1, &isnum);
  if (!isnum) luaL_error(L, "object length is not an integer");
  lua_pop(L, 1);
  return l;
}

const char *luaL_gsub(lua_State *L, const char *s, const char *p, const char *r) {
  const char *wild;
  size_t l = strlen(p);
  luaL_Buffer b;
  luaL_buffinit(L, &b);
  while ((wild = strstr(s, p)) != NULL) {
    luaL_addlstring(&b, s, (size_t)(wild - s));
    luaL_addstring(&b, r);
    s = wild + l;
  }
  luaL_addstring(&b, s);
  luaL_pushresult(&b);
  return lua_tostring(L, -1);
}

void luaL_setfuncs(lua_State *L, const luaL_Reg *l, int nup) {
  luaL_checkstack(L, nup, "too many upvalues");
  for (; l->name != NULL; l++) {
    if (l->func == NULL) {
      lua_pushboolean(L, 0);
    } else {
      int i;
      for (i = 0; i < nup; i++) lua_pushvalue(L, -nup);
      lua_pushcclosure(L, l->func, nup);
    }
    lua_setfield(L, -(nup + 2), l->name);
  }
  lua_pop(L, nup);
}

int luaL_getsubtable(lua_State *L, int idx, const char *fname) {
  if (lua_getfield(L, idx, fname) == LUA_TTABLE) {
    return 1;
  }
  lua_pop(L, 1);
  idx = lua_absindex(L, idx);
  lua_createtable(L, 0, 0);
  lua_pushvalue(L, -1);
  lua_setfield(L, idx, fname);
  return 0;
}

void luaL_traceback(lua_State *L, lua_State *L1, const char *msg, int level) {
  (void)L1; (void)level;
  if (msg) lua_pushstring(L, msg);
  else lua_pushliteral(L, "");
}

void luaL_requiref(lua_State *L, const char *modname, lua_CFunction openf,
                   int glb) {
  lua_getfield(L, LUA_REGISTRYINDEX, modname);
  if (!lua_istable(L, -1)) {
    lua_pop(L, 1);
    lua_pushcfunction(L, openf);
    lua_pushstring(L, modname);
    lua_call(L, 1, 1);
    lua_pushvalue(L, -1);
    lua_setfield(L, LUA_REGISTRYINDEX, modname);
  }
  if (glb) {
    lua_pushvalue(L, -1);
    lua_setglobal(L, modname);
  }
}

int luaL_fileresult(lua_State *L, int stat, const char *fname) {
  int en = errno;
  if (stat) {
    lua_pushboolean(L, 1);
    return 1;
  }
  lua_pushnil(L);
  if (fname) lua_pushfstring(L, "%s: %s", fname, strerror(en));
  else lua_pushstring(L, strerror(en));
  lua_pushinteger(L, en);
  return 3;
}

int luaL_execresult(lua_State *L, int stat) {
  if (stat == -1) return luaL_fileresult(L, 0, NULL);
#if defined(__unix__) || defined(__APPLE__)
  if (WIFSIGNALED(stat)) {
    lua_pushnil(L);
    lua_pushstring(L, strsignal(WTERMSIG(stat)));
    lua_pushinteger(L, WTERMSIG(stat));
    lua_pushboolean(L, 1);
    return 4;
  }
  stat = WEXITSTATUS(stat);
#endif
  if (stat == 0) {
    lua_pushboolean(L, 1);
    lua_pushliteral(L, "exit");
    lua_pushinteger(L, 0);
    return 3;
  }
  lua_pushnil(L);
  lua_pushliteral(L, "exit");
  lua_pushinteger(L, stat);
  return 3;
}

/* ------------------------------------------------------------------ */
/* Buffers                                                            */
/* ------------------------------------------------------------------ */

void luaL_buffinit(lua_State *L, luaL_Buffer *B) {
  B->L = L;
  B->b = NULL;
  B->size = 0;
  B->n = 0;
}

char *luaL_prepbuffsize(luaL_Buffer *B, size_t sz) {
  if (B->n + sz > B->size) {
    size_t newsize = B->size ? B->size : 64;
    while (newsize < B->n + sz) newsize *= 2;
    B->b = (char *)realloc(B->b, newsize);
    if (!B->b) {
      fprintf(stderr, "luanc: out of memory\n");
      exit(1);
    }
    B->size = newsize;
  }
  return B->b + B->n;
}

void luaL_addlstring(luaL_Buffer *B, const char *s, size_t l) {
  if (l == 0) return;
  memcpy(luaL_prepbuffsize(B, l), s, l);
  B->n += l;
}

void luaL_addstring(luaL_Buffer *B, const char *s) {
  luaL_addlstring(B, s, strlen(s));
}

void luaL_addchar(luaL_Buffer *B, char c) {
  *luaL_prepbuffsize(B, 1) = c;
  B->n++;
}

void luaL_addvalue(luaL_Buffer *B) {
  size_t l;
  const char *s = lua_tolstring(B->L, -1, &l);
  if (s) luaL_addlstring(B, s, l);
  lua_pop(B->L, 1);
}

void luaL_pushresult(luaL_Buffer *B) {
  lua_pushlstring(B->L, B->b, B->n);
  free(B->b);
  B->b = NULL;
  B->size = 0;
  B->n = 0;
}

void luaL_pushresultsize(luaL_Buffer *B, size_t sz) {
  B->n += sz; /* the bytes are already in place */
  luaL_pushresult(B);
}

/* Lua 5.1 module registration: the library table is created (or reused from
 * package.loaded), stored in the global of the same name, and the functions
 * are registered into it.  Used by LÖVE and other 5.1-era engines. */
void luaL_register(lua_State *L, const char *libname, const luaL_Reg *l) {
  if (libname) {
    luaL_getsubtable(L, LUA_REGISTRYINDEX, "_LOADED");
    lua_getfield(L, -1, libname);
    if (!lua_istable(L, -1)) {
      lua_pop(L, 1);
      lua_createtable(L, 0, 8);
      lua_pushvalue(L, -1);
      lua_setfield(L, -3, libname);
      lua_pushvalue(L, -1);
      lua_setglobal(L, libname);
    }
    lua_remove(L, -2); /* _LOADED */
  } else {
    luaL_checkstack(L, 1, "too many upvalues");
  }
  if (l) luaL_setfuncs(L, l, 0);
}
