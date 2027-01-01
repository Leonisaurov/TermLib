#include "luanc_rt.h"
#include <stdio.h>

extern const lnc_native_module_v1 *lnc_native_module_zchecksum_v1(void);

int main(void) {
  const lnc_native_module_v1 *module = lnc_native_module_zchecksum_v1();
  lnc_state *a = lnc_newstate();
  lnc_state *b = lnc_newstate();
  lnc_value av = lnc_nilv(), bv = lnc_nilv();
  int an, bn;
  if (!module || !a || !b) return 2;
  lnc_openlibs(a);
  lnc_openlibs(b);
  an = module->open(a, NULL, 0, &av, 1);
  lnc_pushroot(a, av);
  bn = module->open(b, NULL, 0, &bv, 1);
  lnc_pushroot(b, bv);
  if (an != 1 || bn != 1 || av.tag != LNC_TTABLE || bv.tag != LNC_TTABLE ||
      av.u.gc == bv.u.gc) return 3;
  lnc_fullgc(a);
  lnc_fullgc(b);
  if (av.tag != LNC_TTABLE || bv.tag != LNC_TTABLE) return 4;
  lnc_poproot(b);
  lnc_poproot(a);
  lnc_closestate(b);
  lnc_closestate(a);
  puts("NATIVE_C_MODULE_STATES=ok distinct-tables=2 rooted-across-fullgc=true");
  return 0;
}
