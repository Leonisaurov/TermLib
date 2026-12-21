/* LuaNC Native SDK - host-side declarations for generated glue code.
 *
 * This header is used by the C file the LuaNC driver generates to preload
 * native modules into a state.  It is not part of a module's SDK: a native
 * module only sees luanc/lnc.h and luanc/lnc_aux.h.
 */
#ifndef LUANC_LNC_HOST_H
#define LUANC_LNC_HOST_H

#include "luanc/lnc.h"

#ifdef __cplusplus
extern "C" {
#endif

struct lnc_state;

/* Returns (creating if needed) the C API state belonging to a runtime. */
lua_State *lnc_interop_state(struct lnc_state *S);

/* Registers `openf` as the loader of `name` in package.preload. */
int lnc_interop_register(struct lnc_state *S, const char *name,
                         lua_CFunction openf);

/* Generated per executable: preloads the native modules it links. */
void lnc_interop_open(struct lnc_state *S);

#ifdef __cplusplus
}
#endif
#endif
