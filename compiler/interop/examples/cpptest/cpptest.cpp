// SDK self-test written in C++: a C++ exception must be caught inside the
// native function and converted with luaL_error, never allowed to cross the
// SDK boundary (the runtime reports errors with longjmp, which would skip
// C++ destructors).  Userdata holding a C++ object must run its destructor
// exactly once from __gc.
#include <luanc/lnc.h>
#include <luanc/lnc_aux.h>

#include <cstdio>
#include <cstring>
#include <stdexcept>

namespace {

int alive = 0;

struct Tracker {
  Tracker() { alive++; }
  ~Tracker() { alive--; }
};

// Correct pattern: the exception is fully handled (its message copied)
// before luaL_error longjmps out of the function.
int cpp_throw(lua_State *L) {
  char msg[128];
  try {
    throw std::runtime_error("cpp failure");
  } catch (const std::exception &e) {
    std::snprintf(msg, sizeof(msg), "converted: %s", e.what());
  }
  return luaL_error(L, "%s", msg);
}

int cpp_ping(lua_State *L) {
  lua_pushinteger(L, 7);
  return 1;
}

int cpp_tracker_gc(lua_State *L) {
  Tracker *t = static_cast<Tracker *>(luaL_checkudata(L, 1, "cpptest.tracker"));
  t->~Tracker();
  return 0;
}

int cpp_tracker(lua_State *L) {
  void *p = lua_newuserdatauv(L, sizeof(Tracker), 0);
  new (p) Tracker();
  luaL_setmetatable(L, "cpptest.tracker");
  return 1;
}

int cpp_alive(lua_State *L) {
  lua_pushinteger(L, alive);
  return 1;
}

// A Lua callback invoked from C++ inside a protected call: an error in the
// callback comes back as a value, never as a longjmp across the C++ frame.
int cpp_safe_apply(lua_State *L) {
  int status;
  luaL_checktype(L, 1, LUA_TFUNCTION);
  lua_pushvalue(L, 1);
  lua_pushinteger(L, 21);
  status = lua_pcall(L, 1, 1, 0);
  if (status != LUA_OK) {
    lua_pushboolean(L, 0);
    lua_insert(L, -2);
    return 2;
  }
  lua_pushboolean(L, 1);
  lua_insert(L, -2);
  return 2;
}

const luaL_Reg api[] = {
  { "throw", cpp_throw },
  { "ping", cpp_ping },
  { "tracker", cpp_tracker },
  { "alive", cpp_alive },
  { "safe_apply", cpp_safe_apply },
  { NULL, NULL }
};

} // namespace

extern "C" int luaopen_cpptest(lua_State *L) {
  luaL_newmetatable(L, "cpptest.tracker");
  lua_pushcfunction(L, cpp_tracker_gc);
  lua_setfield(L, -2, "__gc");
  lua_pop(L, 1);
  luaL_newlib(L, api);
  return 1;
}

// rebuild marker
