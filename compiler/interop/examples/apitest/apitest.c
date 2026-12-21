/* SDK self-test module: every check exercises one part of the C API the
 * adapter claims to implement.  A failure raises a Lua error, so a passing
 * run means the whole list passed. */
#include <luanc/lnc.h>
#include <luanc/lnc_aux.h>

#include <string.h>
#include <stdio.h>

#define CHECK(cond, msg) \
  do { if (!(cond)) luaL_error(L, "check failed: %s (line %d)", msg, __LINE__); } while (0)

static int t_stack(lua_State *L) {
  int top = lua_gettop(L);
  lua_pushnil(L);
  lua_pushinteger(L, 42);
  lua_pushstring(L, "x");
  CHECK(lua_gettop(L) == top + 3, "push grows the stack");
  CHECK(lua_type(L, top + 1) == LUA_TNIL, "nil type");
  CHECK(lua_type(L, top + 2) == LUA_TNUMBER, "number type");
  CHECK(lua_tointeger(L, top + 2) == 42, "integer roundtrip");
  CHECK(lua_type(L, top + 3) == LUA_TSTRING, "string type");
  CHECK(strcmp(lua_tostring(L, top + 3), "x") == 0, "string roundtrip");
  CHECK(lua_type(L, top + 99) == LUA_TNONE, "out of range index is none");
  CHECK(lua_tostring(L, top + 99) == NULL, "out of range tostring is NULL");
  lua_settop(L, top + 1);
  CHECK(lua_gettop(L) == top + 1, "settop positive");
  lua_pop(L, 1);
  CHECK(lua_gettop(L) == top, "pop");
  lua_pushinteger(L, 1); lua_pushinteger(L, 2); lua_pushinteger(L, 3);
  lua_rotate(L, top + 1, 1);
  CHECK(lua_tointeger(L, top + 1) == 3, "rotate");
  CHECK(lua_tointeger(L, top + 2) == 1, "rotate middle");
  CHECK(lua_tointeger(L, top + 3) == 2, "rotate end");
  lua_settop(L, top);
  return 0;
}

static int t_tables(lua_State *L) {
  lua_createtable(L, 4, 4);
  int t = lua_gettop(L);
  lua_pushstring(L, "v");
  lua_setfield(L, t, "k");
  lua_getfield(L, t, "k");
  CHECK(strcmp(lua_tostring(L, -1), "v") == 0, "set/get field");
  lua_pop(L, 1);
  lua_pushinteger(L, 7);
  lua_seti(L, t, 3);
  lua_geti(L, t, 3);
  CHECK(lua_tointeger(L, -1) == 7, "set/get integer field");
  lua_pop(L, 1);
  lua_pushinteger(L, 1); lua_seti(L, t, 1);
  lua_pushinteger(L, 2); lua_seti(L, t, 2);
  lua_pushstring(L, "raw");
  lua_setfield(L, t, "r");
  lua_pushstring(L, "r");
  lua_rawget(L, t);
  CHECK(strcmp(lua_tostring(L, -1), "raw") == 0, "rawget");
  lua_pop(L, 1);
  CHECK(lua_rawlen(L, t) == 3, "rawlen counts the array part");
  lua_pushnil(L);
  int count = 0;
  while (lua_next(L, t)) { count++; lua_pop(L, 1); }
  CHECK(count == 5, "next visits every key");
  lua_settop(L, t - 1);
  return 0;
}

static int t_strings(lua_State *L) {
  luaL_Buffer b;
  luaL_buffinit(L, &b);
  luaL_addstring(&b, "ab");
  luaL_addchar(&b, 'c');
  luaL_addlstring(&b, "de", 2);
  luaL_pushresult(&b);
  CHECK(strcmp(lua_tostring(L, -1), "abcde") == 0, "buffer");
  CHECK(lua_rawlen(L, -1) == 5, "buffer length");
  lua_pop(L, 1);
  lua_pushlstring(L, "a\0b", 3);
  size_t len;
  const char *s = lua_tolstring(L, -1, &len);
  CHECK(len == 3 && s[1] == '\0' && s[2] == 'b', "binary string");
  lua_pop(L, 1);
  lua_pushinteger(L, 12);
  lua_tolstring(L, -1, &len);
  CHECK(lua_type(L, -1) == LUA_TSTRING && strcmp(lua_tostring(L, -1), "12") == 0,
        "number conversion in place");
  lua_pop(L, 1);
  return 0;
}

static int t_refs(lua_State *L) {
  lua_pushstring(L, "kept");
  int ref = luaL_ref(L, LUA_REGISTRYINDEX);
  CHECK(ref > 0, "ref is positive");
  lua_rawgeti(L, LUA_REGISTRYINDEX, ref);
  CHECK(strcmp(lua_tostring(L, -1), "kept") == 0, "ref roundtrip");
  lua_pop(L, 1);
  luaL_unref(L, LUA_REGISTRYINDEX, ref);
  lua_rawgeti(L, LUA_REGISTRYINDEX, ref);
  CHECK(lua_isnil(L, -1), "unref clears the slot");
  lua_pop(L, 1);
  lua_pushnil(L);
  CHECK(luaL_ref(L, LUA_REGISTRYINDEX) == LUA_REFNIL, "nil ref");
  return 0;
}

static int up_called = 0;
static int up_fn(lua_State *L) {
  up_called++;
  lua_pushinteger(L, lua_tointeger(L, lua_upvalueindex(1)) + 1);
  lua_pushvalue(L, -1);
  lua_replace(L, lua_upvalueindex(1));
  return 1;
}

static int t_upvalues(lua_State *L) {
  up_called = 0;
  lua_pushinteger(L, 10);
  lua_pushcclosure(L, up_fn, 1);
  lua_pushvalue(L, -1);
  lua_call(L, 0, 1);
  CHECK(lua_tointeger(L, -1) == 11, "upvalue shared by the closure");
  lua_pop(L, 1);
  lua_pushvalue(L, -1);
  lua_call(L, 0, 1);
  CHECK(lua_tointeger(L, -1) == 12, "upvalue updated in place");
  CHECK(up_called == 2, "both calls reached the function");
  lua_pop(L, 2);
  return 0;
}

static int ud_gc_count = 0;
static int ud_gc(lua_State *L) {
  (void)luaL_checkudata(L, 1, "apitest.ud");
  ud_gc_count++;
  return 0;
}

static int t_userdata(lua_State *L) {
  luaL_newmetatable(L, "apitest.ud");
  lua_pushcfunction(L, ud_gc);
  lua_setfield(L, -2, "__gc");
  lua_pushstring(L, "ud");
  lua_setfield(L, -2, "__name");
  lua_pop(L, 1);

  int *p = (int *)lua_newuserdatauv(L, sizeof(int), 2);
  *p = 123;
  luaL_setmetatable(L, "apitest.ud");
  lua_pushstring(L, "uv0");
  lua_setuservalue(L, -2);
  int ud = lua_gettop(L);

  int *q = (int *)lua_touserdata(L, ud);
  CHECK(q == p && *q == 123, "userdata payload identity");
  CHECK(luaL_testudata(L, ud, "apitest.ud") == p, "checkudata by metatable");

  lua_newtable(L);
  lua_pushvalue(L, ud);
  lua_pushvalue(L, ud);
  lua_rawset(L, -3); /* key == value: object identity as table key */
  lua_pushvalue(L, ud);
  CHECK(lua_rawget(L, -2) != LUA_TNIL, "userdata identity as key");
  lua_pop(L, 2);

  lua_getuservalue(L, ud);
  CHECK(strcmp(lua_tostring(L, -1), "uv0") == 0, "user value");
  lua_pop(L, 1);

  lua_pushlightuserdata(L, p);
  lua_pushlightuserdata(L, p);
  CHECK(lua_rawequal(L, -1, -2), "light userdata equality");
  CHECK(lua_touserdata(L, -1) == p, "light userdata payload");
  CHECK(lua_type(L, -1) == LUA_TLIGHTUSERDATA, "light userdata type");
  lua_pop(L, 2);

  lua_settop(L, ud - 1); /* drop the userdata; __gc runs at collection */
  lua_gc(L, LUA_GCCOLLECT);
  if (ud_gc_count != 1) luaL_error(L, "finalizer count %d", ud_gc_count);
  lua_gc(L, LUA_GCCOLLECT);
  if (ud_gc_count != 1) luaL_error(L, "finalizer count after second gc %d", ud_gc_count);
  return 0;
}

static int thread_yielder(lua_State *L) {
  lua_pushinteger(L, 1);
  lua_yield(L, 1);
  lua_pushinteger(L, 2);
  return 1;
}

static int t_thread(lua_State *L) {
  lua_State *NL = lua_newthread(L);
  int threadidx = lua_gettop(L);
  int nres = 0;
  CHECK(lua_type(L, -1) == LUA_TTHREAD, "newthread pushes a thread");
  CHECK(lua_tothread(L, -1) == NL, "tothread returns the same state");
  CHECK(lua_status(NL) == LUA_OK, "fresh thread status");
  CHECK(lua_pushthread(NL) == 0, "pushthread on a coroutine returns 0");
  lua_pop(NL, 1);
  lua_pushcfunction(NL, thread_yielder);
  CHECK(lua_resume(NL, L, 0, &nres) == LUA_YIELD && nres == 1,
        "resume until the first yield");
  CHECK(lua_tointeger(NL, -1) == 1, "yielded value");
  lua_pop(NL, 1);
  CHECK(lua_resume(NL, L, 0, &nres) == LUA_OK && nres == 1,
        "resume to completion");
  CHECK(lua_tointeger(NL, -1) == 2, "final value");
  lua_pop(NL, 1);
  CHECK(lua_resume(NL, L, 0, &nres) == LUA_ERRRUN, "resuming a dead thread fails");
  lua_pop(NL, 1);
  lua_settop(L, threadidx - 1);
  return 0;
}

static int reenter_c(lua_State *L) {
  lua_pushinteger(L, lua_tointeger(L, 1) * 2);
  return 1;
}

static int t_reentrant(lua_State *L) {
  int ref;
  lua_getglobal(L, "apitest_reenter");
  CHECK(lua_isfunction(L, -1), "callback exists");
  lua_pushcfunction(L, reenter_c);
  lua_pushinteger(L, 21);
  CHECK(lua_pcall(L, 2, 1, 0) == LUA_OK, "C -> Lua -> C call");
  CHECK(lua_tointeger(L, -1) == 42, "value roundtrip through the callback");
  lua_pop(L, 1);
  /* A callback retained by reference must stay valid across a collection. */
  lua_getglobal(L, "apitest_callback");
  CHECK(lua_isfunction(L, -1), "callback for the ref exists");
  ref = luaL_ref(L, LUA_REGISTRYINDEX);
  lua_gc(L, LUA_GCCOLLECT);
  lua_rawgeti(L, LUA_REGISTRYINDEX, ref);
  CHECK(lua_isfunction(L, -1), "referenced callback survives a collection");
  lua_pushinteger(L, 7);
  CHECK(lua_pcall(L, 1, 1, 0) == LUA_OK, "call the retained callback");
  CHECK(lua_tointeger(L, -1) == 14, "retained callback result");
  lua_pop(L, 1);
  luaL_unref(L, LUA_REGISTRYINDEX, ref);
  return 0;
}

static int pc_raises(lua_State *L) {
  (void)L;
  luaL_error(L, "intentional");
  return 0;
}

static int t_pcall(lua_State *L) {
  int top = lua_gettop(L);
  lua_pushcfunction(L, pc_raises);
  int st = lua_pcall(L, 0, 0, 0);
  CHECK(st != LUA_OK, "error is reported");
  CHECK(lua_gettop(L) == top + 1, "error object on the stack");
  CHECK(strstr(lua_tostring(L, -1), "intentional") != NULL, "error message");
  lua_pop(L, 1);
  lua_pushcfunction(L, t_stack);
  CHECK(lua_pcall(L, 0, 0, 0) == LUA_OK, "successful pcall");
  return 0;
}

static int t_misc(lua_State *L) {
  CHECK(lua_checkstack(L, 200), "checkstack");
  lua_pushboolean(L, 1);
  CHECK(lua_toboolean(L, -1) == 1, "boolean");
  lua_pop(L, 1);
  lua_pushinteger(L, 5);
  lua_pushinteger(L, 6);
  lua_concat(L, 2);
  CHECK(strcmp(lua_tostring(L, -1), "56") == 0, "concat");
  lua_pop(L, 1);
  lua_pushfstring(L, "%s-%d-%I", "f", 2, (lua_Integer)9);
  CHECK(strcmp(lua_tostring(L, -1), "f-2-9") == 0, "pushfstring");
  lua_pop(L, 1);
  lua_getglobal(L, "tostring");
  CHECK(lua_isfunction(L, -1), "getglobal");
  lua_pop(L, 1);
  return 0;
}

static const luaL_Reg api[] = {
  { "stack", t_stack },
  { "tables", t_tables },
  { "strings", t_strings },
  { "refs", t_refs },
  { "upvalues", t_upvalues },
  { "userdata", t_userdata },
  { "pcall", t_pcall },
  { "thread", t_thread },
  { "reentrant", t_reentrant },
  { "misc", t_misc },
  { NULL, NULL }
};

int luaopen_apitest(lua_State *L) {
  luaL_newlib(L, api);
  return 1;
}
