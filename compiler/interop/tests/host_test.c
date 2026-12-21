/* Host embedding test: an engine (not generated Lua code) creates the
 * runtime state, opens the libraries, loads a native module and closes the
 * state.  This is the L0 building block of LOVE_NATIVE.md. */
#include <luanc/lnc.h>
#include <luanc/lnc_aux.h>

#include <stdio.h>
#include <string.h>

extern int luaopen_hello(lua_State *L);

static int gc_finalized;
static int gc_count(lua_State *L) { (void)L; gc_finalized++; return 0; }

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

  /* Two independent states in one process, then one is closed while the
   * other keeps working (the shape of a restarted application). */
  {
    lua_State *A = luaL_newstate();
    lua_State *B = luaL_newstate();
    int ref;
    if (!A || !B) return fail("two states");
    luaL_openlibs(A);
    luaL_openlibs(B);

    /* references live in each state's registry, not in a process-wide one */
    lua_newtable(A);
    ref = luaL_ref(A, LUA_REGISTRYINDEX);
    lua_rawgeti(A, LUA_REGISTRYINDEX, ref);
    if (!lua_istable(A, -1)) return fail("ref in A");
    lua_pop(A, 1);
    lua_rawgeti(B, LUA_REGISTRYINDEX, ref);
    if (!lua_isnil(B, -1)) return fail("A's ref visible in B");
    lua_pop(B, 1);

    /* a finalizer runs for its own state only */
    {
      int i;
      for (i = 0; i < 2; i++) {
        lua_State *S = i == 0 ? A : B;
        lua_newuserdata(S, 8);
        lua_newtable(S);
        lua_pushcfunction(S, gc_count);
        lua_setfield(S, -2, "__gc");
        lua_setmetatable(S, -2);
        lua_pop(S, 1);
      }
    }
    lua_close(A);
    if (gc_finalized != 1) return fail("A's finalizer count");
    lua_pushinteger(B, 7);
    if (lua_tointeger(B, -1) != 7) return fail("B after A closed");
    lua_pop(B, 1);
    lua_close(B);
    if (gc_finalized != 2) return fail("B's finalizer count");
  }
  printf("host ok\n");
  return 0;
}
