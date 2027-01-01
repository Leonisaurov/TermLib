#include "luanc_rt.h"

static int zchecksum_open(lnc_state *S, lnc_value *args, int nargs,
                          lnc_value *out, int outcap) {
  (void)S; (void)args; (void)nargs; (void)out; (void)outcap;
  return 0;
}

const lnc_native_module_v1 *lnc_native_module_zchecksum_v1(void) {
  static const lnc_native_module_v1 module = {
    LNC_NATIVE_MODULE_ABI_VERSION,
    (uint32_t)sizeof(lnc_native_module_v1),
    LNC_NATIVE_MODULE_DYNABI,
    "different_name",
    zchecksum_open
  };
  return &module;
}
