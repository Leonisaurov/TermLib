// SDK microbenchmarks: the cost of crossing the C boundary and of the
// operations native modules do most often.
#include <luanc/lnc.h>
#include <luanc/lnc_aux.h>

static int b_noop(lua_State *L) { (void)L; return 0; }

static int b_add(lua_State *L) {
  lua_Integer a = luaL_checkinteger(L, 1);
  lua_Integer b = luaL_checkinteger(L, 2);
  lua_pushinteger(L, a + b);
  return 1;
}

static int b_newud(lua_State *L) {
  void *p = lua_newuserdatauv(L, 16, 0);
  *(int *)p = 1;
  return 1;
}

static int b_refroundtrip(lua_State *L) {
  int r;
  lua_pushinteger(L, 1);
  r = luaL_ref(L, LUA_REGISTRYINDEX);
  lua_rawgeti(L, LUA_REGISTRYINDEX, r);
  luaL_unref(L, LUA_REGISTRYINDEX, r);
  return 0;
}

static int b_strlen(lua_State *L) {
  size_t n = 0;
  luaL_checklstring(L, 1, &n);
  lua_pushinteger(L, (lua_Integer)n);
  return 1;
}

static const luaL_Reg api[] = {
  { "noop", b_noop },
  { "add", b_add },
  { "newud", b_newud },
  { "refroundtrip", b_refroundtrip },
  { "strlen", b_strlen },
  { NULL, NULL }
};

int luaopen_bench(lua_State *L) {
  luaL_newlib(L, api);
  return 1;
}
