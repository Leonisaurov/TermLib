/* Host embedding test: an engine (not generated Lua code) creates the
 * runtime state, opens the libraries, loads a native module and closes the
 * state.  This is the L0 building block of LOVE_NATIVE.md. */
#include <luanc/lnc.h>
#include <luanc/lnc_aux.h>

#include <stdio.h>
#include <string.h>

extern int luaopen_hello(lua_State *L);

static int fail(const char *msg) {
  fprintf(stderr, "host_test: %s\n", msg);
  return 1;
}

int main(void) {
  lua_State *L = luaL_newstate();
  if (!L) return fail("no state");
  luaL_openlibs(L);

  lua_getglobal(L, "tostring");
  lua_pushinteger(L, 12);
  lua_call(L, 1, 1);
  if (strcmp(lua_tostring(L, -1), "12") != 0) return fail("tostring");
  lua_pop(L, 1);

  luaL_requiref(L, "hello", luaopen_hello, 1);
  lua_getglobal(L, "hello");
  lua_getfield(L, -1, "join");
  lua_createtable(L, 2, 0);
  lua_pushstring(L, "a");
  lua_rawseti(L, -2, 1);
  lua_pushstring(L, "b");
  lua_rawseti(L, -2, 2);
  lua_call(L, 1, 1);
  if (strcmp(lua_tostring(L, -1), "a,b") != 0) return fail("module call");
  lua_pop(L, 2);

  lua_close(L);
  printf("host ok\n");
  return 0;
}
