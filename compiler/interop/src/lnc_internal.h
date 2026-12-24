/* LuaNC Native SDK - internal bridge between the SDK and an AOT registry.
 *
 * Not part of the public SDK: this header names the runtime value type, so
 * only code compiled against the runtime internals (lnc_api.c and the
 * generated AOT registry) includes it.
 */
#ifndef LUANC_LNC_INTERNAL_H
#define LUANC_LNC_INTERNAL_H

#include "luanc_rt.h"

#include "luanc/lnc.h"

#ifdef __cplusplus
extern "C" {
#endif

/* Resolves an AOT module by name, pushing its compiled function on `out`.
 * Returns 1 when found, 0 otherwise.  Implemented by the generated registry
 * (compiler/interop/tools/love_aot.lua) and registered by the launcher. */
typedef int (*lnc_aot_open_fn)(lnc_state *S, const char *name, lnc_value *out);

void lnc_sdk_set_aot_open(lua_State *L, lnc_aot_open_fn fn);

/* Called by luaL_loadbufferx/luaL_loadfilex: pushes the precompiled chunk
 * when the registry knows `name`. */
int lnc_sdk_push_aot(lua_State *L, const char *name);

/* Registers `key` in package.preload under `name`: requiring `name` opens the
 * AOT module through the registry. */
void lnc_sdk_register_aot_module(lua_State *L, const char *name, const char *key);

#ifdef __cplusplus
}
#endif
#endif
