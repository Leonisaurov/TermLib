/* Source-compatibility shim: <luaconf.h> over the LuaNC SDK. */
#ifndef LUANC_COMPAT_LUACONF_H
#define LUANC_COMPAT_LUACONF_H

#include "luanc/lnc.h"
#include <stdint.h>
#include <stdio.h>

#define LUA_MAXINTEGER INT64_MAX
#define LUA_MININTEGER INT64_MIN
#define LUA_MAXUNSIGNED UINT64_MAX
#define LUAI_MAXSTACK 1000000
#define LUAI_UMEM 0
#define lua_getlocaledecpoint() ('.')
#define lua_writestring(s, l) fwrite((s), sizeof(char), (l), stdout)
#define lua_writeline() (fputs("\n", stdout))
#define lua_writestringerror(s, p) fprintf(stderr, (s), (p))

#endif
