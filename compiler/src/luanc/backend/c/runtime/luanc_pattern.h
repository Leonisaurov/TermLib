#ifndef LUANC_PATTERN_H
#define LUANC_PATTERN_H

#include "luanc_rt.h"

/* Lua 5.4 pattern library, implemented natively for LuaNC. */
int lnc_str_find(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap);
int lnc_str_match(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap);
int lnc_str_gmatch(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap);
int lnc_str_gsub(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap);

#endif
