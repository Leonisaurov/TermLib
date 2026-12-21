/* Source-compatibility shim: a Lua 5.4-shaped <lua.h> over the LuaNC SDK.
 *
 * A module that includes <lua.h> gets the LuaNC native API.  This is the
 * "source compatibility" level of compiler/interop/DESIGN.md: the module
 * source is unmodified, the binary is linked against LuaNC, not PUC Lua.
 */
#ifndef LUANC_COMPAT_LUA_H
#define LUANC_COMPAT_LUA_H

#include "luanc/lnc.h"

#define LUA_VERSION_MAJOR "5"
#define LUA_VERSION_MINOR "4"
#define LUA_VERSION_NUM 504
#define LUA_VERSION_RELEASE "0"
#define LUA_VERSION "Lua 5.4"
#define LUA_RELEASE "Lua 5.4 (LuaNC SDK)"
#define LUA_COPYRIGHT "LuaNC Native SDK"
#define LUA_AUTHORS "LuaNC"

#define LUA_GNAME "_G"

/* The SDK does no internal consistency checks; modules that use the
 * reference's assert sites compile unchanged. */
#ifndef lua_assert
#define lua_assert(c) ((void)0)
#endif

#endif
