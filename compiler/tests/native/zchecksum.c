/* Acceptance extension: a LuaNC C module wrapping the external zlib API. */
#include "luanc_rt.h"
#include <limits.h>
#include <zlib.h>

static int zchecksum_crc32(lnc_state *S, lnc_value *args, int nargs,
                           lnc_value *out, int outcap) {
  uLong crc;
  size_t len;
  if (nargs != 1) lnc_runtime_error(S, "zchecksum.crc32 expects one string");
  if (args[0].tag != LNC_TSTR)
    lnc_runtime_error(S, "zchecksum.crc32 expects a string");
  len = lnc_strlen(args[0]);
  if (len > UINT_MAX) lnc_runtime_error(S, "zchecksum.crc32 string is too long");
  crc = crc32(0L, Z_NULL, 0);
  crc = crc32(crc, (const Bytef *)lnc_strdata(args[0]), (uInt)len);
  if (outcap > 0) out[0] = lnc_intv((int64_t)(uint32_t)crc);
  return 1;
}

static int zchecksum_open(lnc_state *S, lnc_value *args, int nargs,
                          lnc_value *out, int outcap) {
  lnc_value module;
  (void)args;
  (void)nargs;
  module = lnc_newtable(S);
  lnc_pushroot(S, module);
  lnc_setfunc(S, lnc_as_table(module), "crc32", zchecksum_crc32);
  if (outcap > 0) out[0] = module;
  lnc_poproot(S);
  return 1;
}

LNC_NATIVE_MODULE_DEFINE(zchecksum, "zchecksum", zchecksum_open)
