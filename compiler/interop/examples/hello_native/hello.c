/* Example native module for the LuaNC Native SDK.
 *
 * It exercises the parts of the C API a real module needs: library
 * registration, userdata with a metatable and a finalizer, strings and
 * buffers, tables, closures with upvalues, protected calls and registry
 * references.  See compiler/interop/README.md for the build command.
 */
#include <luanc/lnc.h>
#include <luanc/lnc_aux.h>

#include <stdio.h>
#include <string.h>

typedef struct {
  int value;
} counter;

/* ---- userdata ------------------------------------------------------ */

static counter *check_counter(lua_State *L, int idx) {
  return (counter *)luaL_checkudata(L, idx, "hello.counter");
}

static int counter_add(lua_State *L) {
  counter *c = check_counter(L, 1);
  c->value += (int)luaL_checkinteger(L, 2);
  lua_pushinteger(L, c->value);
  return 1;
}

static int counter_tostring(lua_State *L) {
  counter *c = check_counter(L, 1);
  lua_pushfstring(L, "counter(%d)", c->value);
  return 1;
}

static int counter_gc(lua_State *L) {
  counter *c = check_counter(L, 1);
  printf("counter(%d) finalized\n", c->value);
  return 0;
}

static int hello_newcounter(lua_State *L) {
  int v = (int)luaL_optinteger(L, 1, 0);
  counter *c = (counter *)lua_newuserdatauv(L, sizeof(counter), 0);
  c->value = v;
  luaL_setmetatable(L, "hello.counter");
  return 1;
}

/* ---- strings and buffers ------------------------------------------ */

static int hello_join(lua_State *L) {
  luaL_Buffer b;
  const char *sep = luaL_optstring(L, 2, ",");
  int first = 1;
  luaL_checktype(L, 1, LUA_TTABLE);
  luaL_buffinit(L, &b);
  lua_pushnil(L);
  while (lua_next(L, 1)) {
    if (!first) luaL_addstring(&b, sep);
    first = 0;
    luaL_addvalue(&b);
  }
  luaL_pushresult(&b);
  return 1;
}

/* ---- protected calls ----------------------------------------------- */

static int hello_protect(lua_State *L) {
  int status;
  luaL_checktype(L, 1, LUA_TFUNCTION);
  lua_pushvalue(L, 1);
  status = lua_pcall(L, 0, 1, 0);
  if (status != LUA_OK) {
    lua_pushboolean(L, 0);
    lua_insert(L, -2);
    return 2; /* false, error */
  }
  lua_pushboolean(L, 1);
  lua_insert(L, -2);
  return 2; /* true, result */
}

/* ---- closures and upvalues ----------------------------------------- */

static int closure_call(lua_State *L) {
  lua_Integer n = lua_tointeger(L, lua_upvalueindex(1));
  n++;
  lua_pushinteger(L, n);
  lua_pushvalue(L, -1);
  lua_replace(L, lua_upvalueindex(1));
  return 1;
}

static int hello_closure(lua_State *L) {
  lua_pushinteger(L, luaL_optinteger(L, 1, 0));
  lua_pushcclosure(L, closure_call, 1);
  return 1;
}

/* ---- registry references ------------------------------------------- */

static int hello_store(lua_State *L) {
  int ref;
  luaL_checkany(L, 1);
  lua_pushvalue(L, 1);
  ref = luaL_ref(L, LUA_REGISTRYINDEX);
  lua_pushinteger(L, ref);
  return 1;
}

static int hello_fetch(lua_State *L) {
  int ref = (int)luaL_checkinteger(L, 1);
  lua_rawgeti(L, LUA_REGISTRYINDEX, ref);
  luaL_unref(L, LUA_REGISTRYINDEX, ref);
  return 1;
}

/* ---- identity and type --------------------------------------------- */

static int hello_ident(lua_State *L) {
  luaL_checkany(L, 1);
  lua_pushvalue(L, 1);
  return 1;
}

static int hello_typeof(lua_State *L) {
  luaL_checkany(L, 1);
  lua_pushstring(L, luaL_typename(L, 1));
  return 1;
}

/* ---- library registration ------------------------------------------ */

static const luaL_Reg hello_funcs[] = {
  { "newcounter", hello_newcounter },
  { "join", hello_join },
  { "protect", hello_protect },
  { "closure", hello_closure },
  { "store", hello_store },
  { "fetch", hello_fetch },
  { "ident", hello_ident },
  { "typeof", hello_typeof },
  { NULL, NULL }
};

static const luaL_Reg counter_methods[] = {
  { "add", counter_add },
  { "__tostring", counter_tostring },
  { "__gc", counter_gc },
  { NULL, NULL }
};

int luaopen_hello(lua_State *L) {
  luaL_newmetatable(L, "hello.counter");
  luaL_setfuncs(L, counter_methods, 0);
  lua_pushvalue(L, -1);
  lua_setfield(L, -2, "__index");
  lua_pop(L, 1);
  luaL_newlib(L, hello_funcs);
  return 1;
}
