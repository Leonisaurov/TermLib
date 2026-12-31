#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include <limits.h>
#include "luanc_rt.h"

static unsigned char *read_all(const char *path, size_t *len) {
  FILE *f = fopen(path, "rb");
  long n;
  unsigned char *buf;
  if (!f) return NULL;
  if (fseek(f, 0, SEEK_END) != 0) { fclose(f); return NULL; }
  n = ftell(f);
  if (n < 0 || fseek(f, 0, SEEK_SET) != 0) { fclose(f); return NULL; }
  buf = (unsigned char *)malloc((size_t)n ? (size_t)n : 1);
  if (!buf) { fclose(f); return NULL; }
  if (fread(buf, 1, (size_t)n, f) != (size_t)n) { free(buf); fclose(f); return NULL; }
  fclose(f); *len = (size_t)n; return buf;
}

static int fail(lnc_state *S, const char *where, lnc_value err) {
  if (err.tag == LNC_TSTR)
    fprintf(stderr, "FAIL %s: %.*s\n", where, (int)lnc_strlen(err), lnc_strdata(err));
  else fprintf(stderr, "FAIL %s\n", where);
  lnc_closestate(S);
  return 1;
}

static int parse_int(const char *text, int *out) {
  char *end = NULL;
  long value;
  errno = 0;
  value = strtol(text, &end, 10);
  if (errno || end == text || *end || value < 0 || value > INT_MAX) return 0;
  *out = (int)value;
  return 1;
}

int main(int argc, char **argv) {
  size_t doc_len = 0, trace_len = 0;
  unsigned char *doc = NULL, *trace = NULL;
  int iterations, seed;
  const char *expected;
  lnc_state *S = lnc_newstate();
  lnc_value env, err = lnc_nilv(), docfn, module, key, tracefn, tracefactory, result;
  lnc_value call[3];
  int n;
  if (argc < 6 || !parse_int(argv[3], &iterations) || iterations < 1 ||
      !parse_int(argv[4], &seed)) {
    fprintf(stderr, "usage: %s document.lncir trace.lncir iterations seed expected\n", argv[0]);
    lnc_closestate(S);
    return 2;
  }
  expected = argv[5];
  doc = read_all(argv[1], &doc_len); trace = read_all(argv[2], &trace_len);
  if (!doc || !trace) { fprintf(stderr, "FAIL read pre-generated IR inputs\n"); free(doc); free(trace); lnc_closestate(S); return 1; }
  lnc_openlibs(S);
  env = lnc_tablev(S->globals); lnc_pushroot(S, env);
  docfn = lnc_ir_new_closure(S, doc, doc_len, env, &err);
  if (docfn.tag != LNC_TFUNC) { free(doc); free(trace); return fail(S, "load document IR", err); }
  lnc_pushroot(S, docfn);
  call[0] = docfn;
  n = lnc_call(S, call, 0, 1);
  if (n != 1 || call[0].tag != LNC_TTABLE) { free(doc); free(trace); return fail(S, "execute document IR", err); }
  module = call[0]; lnc_pushroot(S, module);
  key = lnc_newstr_c(S, "DOC_DOCUMENT"); lnc_pushroot(S, key);
  lnc_setfield(S, env, key, module);
  lnc_poproot(S);
  tracefn = lnc_ir_new_closure(S, trace, trace_len, env, &err);
  free(doc); free(trace);
  if (tracefn.tag != LNC_TFUNC) return fail(S, "load trace IR", err);
  lnc_pushroot(S, tracefn);
  call[0] = tracefn;
  n = lnc_call(S, call, 0, 1);
  if (n != 1 || call[0].tag != LNC_TFUNC) return fail(S, "execute trace factory IR", err);
  tracefactory = call[0]; lnc_pushroot(S, tracefactory);
  call[0] = tracefactory; call[1] = lnc_intv(iterations); call[2] = lnc_intv(seed);
  n = lnc_call(S, call, 2, 1);
  if (n != 1 || call[0].tag != LNC_TSTR) return fail(S, "execute document trace IR", err);
  result = call[0]; lnc_pushroot(S, result);
  if (lnc_strlen(result) != strlen(expected) || memcmp(lnc_strdata(result), expected, strlen(expected)) != 0)
    return fail(S, "document trace differs from PUC oracle", lnc_nilv());
  printf("LNC_PREGENERATED_DOCUMENT_STRESS %.*s module=C trace=C input_ir=%zu+%zu\n",
    (int)lnc_strlen(result), lnc_strdata(result), doc_len, trace_len);
  lnc_closestate(S);
  return 0;
}
