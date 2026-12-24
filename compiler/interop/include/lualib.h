/* Source-compatibility shim: <lualib.h> over the LuaNC SDK.
 *
 * The standard libraries are opened by the runtime, not by modules, so
 * nothing needs to be declared here for a module to compile.  The names
 * below exist so code that references them keeps compiling.
 */
#ifndef LUANC_COMPAT_LUALIB_H
#define LUANC_COMPAT_LUALIB_H

#include "luanc/lnc.h"

#define LUA_VERSUFFIX "_VERSION"

#define LUA_COLIBNAME "coroutine"
#define LUA_TABLIBNAME "table"
#define LUA_IOLIBNAME "io"
#define LUA_OSLIBNAME "os"
#define LUA_STRLIBNAME "string"
#define LUA_UTF8LIBNAME "utf8"
#define LUA_MATHLIBNAME "math"
#define LUA_DBLIBNAME "debug"
#define LUA_LOADLIBNAME "package"

#endif
