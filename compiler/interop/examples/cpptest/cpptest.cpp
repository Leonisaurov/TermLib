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

const luaL_Reg api[] = {
  { "throw", cpp_throw },
  { "ping", cpp_ping },
  { "tracker", cpp_tracker },
  { "alive", cpp_alive },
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
