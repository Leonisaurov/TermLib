/* Embedded JIT backend harness: compiles one runtime translation unit with
 * the runtime and exercises lnc_jit_install/open/call directly.  Used by
 * run_jit_backend_tests.lua for x86-64 and (cross/QEMU) AArch64 coverage
 * of codegen, AAPCS64/X64 ABI, executable-memory lifecycle and malformed
 * blob rejection.  No dlopen path is needed; a static libc suffices. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#define LNC_DYNAMIC 1
#define LNC_EXPERIMENTAL_IR_INTERP 1
#include "luanc_rt.c"

#ifdef LNC_HARNESS_STUB_DLOPEN
void *dlopen(const char *p, int f) { (void)p; (void)f; return NULL; }
void *dlsym(void *h, const char *n) { (void)h; (void)n; return NULL; }
int dlclose(void *h) { (void)h; return 0; }
char *dlerror(void) { return "dlopen unavailable in static harness"; }
#endif

static unsigned char *read_all(const char *path, size_t *len) {
  FILE *f = fopen(path, "rb");
  long n;
  unsigned char *buf;
  if (!f) return NULL;
  fseek(f, 0, SEEK_END);
  n = ftell(f);
  fseek(f, 0, SEEK_SET);
  if (n < 0) { fclose(f); return NULL; }
  buf = (unsigned char *)malloc((size_t)n + 1);
  if (!buf) { fclose(f); return NULL; }
  if (fread(buf, 1, (size_t)n, f) != (size_t)n) { free(buf); fclose(f); return NULL; }
  fclose(f);
  *len = (size_t)n;
  return buf;
}

static long long result_int(lnc_value v) {
  if (v.tag == LNC_TINT) return v.u.i;
  if (v.tag == LNC_TBOOL) return v.u.b;
  if (v.tag == LNC_TNUM) return (long long)v.u.n;
  return 0;
}

static int result_string_is(lnc_value v, const char *want) {
  size_t n = strlen(want);
  return v.tag == LNC_TSTR && ((lnc_str *)v.u.gc)->len == n &&
    memcmp(((lnc_str *)v.u.gc)->data, want, n) == 0;
}

static int many_result_call_count;
static int fixed_game_many(lnc_state *S, lnc_value *args, int nargs,
                           lnc_value *out, int outcap) {
  lnc_value values[4] = { lnc_intv(11), lnc_nilv(), lnc_intv(33), lnc_nilv() };
  int i;
  (void)S; (void)args; (void)nargs;
  many_result_call_count++;
  for (i = 0; i < 4 && i < outcap; i++) out[i] = values[i];
  return 4;
}

static int tail_return_inner_count;
static int tail_return_inner_calls;
static int tail_return_outer_calls;
static int tail_return_inner(lnc_state *S, lnc_value *args, int nargs,
                             lnc_value *out, int outcap) {
  int i;
  (void)S; (void)args; (void)nargs;
  tail_return_inner_calls++;
  for (i = 0; i < tail_return_inner_count && i < outcap; i++) out[i] = lnc_intv(i + 1);
  return tail_return_inner_count;
}

static int tail_return_outer(lnc_state *S, lnc_value *args, int nargs,
                             lnc_value *out, int outcap) {
  (void)S; (void)args;
  tail_return_outer_calls++;
  if (outcap > 0) out[0] = lnc_intv(nargs);
  return outcap > 0 ? 1 : 0;
}

static int open_vararg_call_count;
static int open_vararg_last_nargs;
static int open_vararg_echo(lnc_state *S, lnc_value *args, int nargs,
                            lnc_value *out, int outcap) {
  int i;
  (void)S;
  open_vararg_call_count++;
  for (i = 0; i < nargs && i < outcap; i++) out[i] = args[i];
  return nargs;
}

static int open_vararg_fixed_echo(lnc_state *S, lnc_value *args, int nargs,
                                  lnc_value *out, int outcap) {
  int i;
  (void)S;
  open_vararg_call_count++;
  open_vararg_last_nargs = nargs;
  for (i = 0; i < nargs && i < outcap; i++) out[i] = args[i];
  return outcap;
}

static int run_ir_vararg(void) {
  /* SETENV allocates/looks up the key before RETURNVARARGS forwards args.
   * Arguments passed through C arrays must stay GC-rooted across that work. */
  static const unsigned char program[] = {
    'L','N','C','I','R','1',0,0, 2,0, 2,0, 3,0,0,0,
    2, 9,0,0,0,0,0,0,0,
    4, 4,0, 'S','E','E','N',
    LNC_IR_LOADK, 1,0, 0,0, 0,0, 0,0,
    LNC_IR_SETENV, 1,0, 0,0, 0,0, 1,0,
    LNC_IR_RETURNVARARGS, 1,0, 1,0, 0,0, 0,0
  };
  lnc_state *S1 = lnc_newstate(), *S2 = lnc_newstate();
  lnc_value env1 = lnc_newtable(S1), env2;
  lnc_value err = lnc_nilv(), fn1, fn2, call1[5], call2[5], arg1, arg2;
  int ok = 1;
  /* Root state one's environment immediately, before any later allocation
   * in that state can collect while the table is only held in this C local. */
  lnc_pushroot(S1, env1);
  env2 = lnc_newtable(S2);
  lnc_pushroot(S2, env2);
  {
    /* The call writes the fixed prefix plus a variable result suffix into
     * the caller's explicitly bounded output window. */
    static const unsigned char open_call_program[] = {
      'L','N','C','I','R','1',0,0, 4,0, 4,0, 5,0,0,0,
      2, 9,0,0,0,0,0,0,0,
      4, 4,0, 'S','I','D','E',
      1, 1,
      4, 3,0, 'a','p','i',
      LNC_IR_LOADK, 1,0, 0,0, 0,0, 0,0,
      LNC_IR_LOADK, 2,0, 2,0, 0,0, 0,0,
      LNC_IR_SETENV, 2,0, 0,0, 0,0, 1,0,
      LNC_IR_GETENV, 2,0, 0,0, 0,0, 3,0,
      LNC_IR_CALLRETURN, 1,0, 1,0, 0,0, 0,0
    };
    unsigned char bad[sizeof open_call_program];
    lnc_value many1, many2, out[8], call[1], baderr = lnc_nilv();
    lnc_value side;
    int before;
    {
      lnc_value key1 = lnc_newstr_c(S1, "api"), key2 = lnc_newstr_c(S2, "api");
      lnc_value api1, api2;
      lnc_pushroot(S1, key1); lnc_pushroot(S2, key2);
      api1 = lnc_newcclosure(S1, fixed_game_many, 0);
      api2 = lnc_newcclosure(S2, fixed_game_many, 0);
      lnc_pushroot(S1, api1); lnc_pushroot(S2, api2);
      lnc_setfield(S1, env1, key1, api1); lnc_setfield(S2, env2, key2, api2);
      lnc_poproot(S1); lnc_poproot(S2);
      lnc_poproot(S1); lnc_poproot(S2);
    }
    many1 = lnc_ir_new_closure(S1, open_call_program, sizeof open_call_program, env1, &err);
    many2 = lnc_ir_new_closure(S2, open_call_program, sizeof open_call_program, env2, &err);
    if (many1.tag != LNC_TFUNC || many2.tag != LNC_TFUNC) ok = 0;
    if (many1.tag == LNC_TFUNC) lnc_pushroot(S1, many1);
    if (many2.tag == LNC_TFUNC) lnc_pushroot(S2, many2);
    many_result_call_count = 0;
    call[0] = many1;
    if (ok && (lnc_call_into(S1, call, 0, -1, out, 8) != 5 ||
          out[0].tag != LNC_TINT || out[0].u.i != 9 ||
          out[1].tag != LNC_TINT || out[1].u.i != 11 || out[2].tag != LNC_TNIL ||
          out[3].tag != LNC_TINT || out[3].u.i != 33 || out[4].tag != LNC_TNIL)) ok = 0;
    call[0] = many2;
    if (ok && (lnc_call_into(S2, call, 0, -1, out, 2) != 5 ||
          out[0].tag != LNC_TINT || out[0].u.i != 9 ||
          out[1].tag != LNC_TINT || out[1].u.i != 11)) ok = 0;
    before = many_result_call_count;
    lnc_setfield(S1, env1, lnc_newstr_c(S1, "SIDE"), lnc_nilv());
    memcpy(bad, open_call_program, sizeof bad);
    bad[sizeof bad - 4] = 17; /* CALLRETURN nargs exceeds its validated bound. */
    if (lnc_ir_new_closure(S1, bad, sizeof bad, env1, &baderr).tag != LNC_TNIL ||
        baderr.tag != LNC_TSTR || many_result_call_count != before) ok = 0;
    side = lnc_getfield(S1, env1, lnc_newstr_c(S1, "SIDE"));
    if (side.tag != LNC_TNIL) ok = 0; /* malformed bytecode rejected before SETENV */
    if (many2.tag == LNC_TFUNC) lnc_poproot(S2);
    if (many1.tag == LNC_TFUNC) lnc_poproot(S1);
    if (ok && many_result_call_count != 2) ok = 0;
  }
  {
    static const unsigned char malformed_header[] = { 'N', 'O', 'T', '-', 'L', 'N', 'C', 'I', 'R' };
    lnc_value rejected = lnc_ir_new_closure(S1, malformed_header,
      sizeof malformed_header, env1, &err);
    if (rejected.tag != LNC_TNIL || err.tag != LNC_TSTR) {
      fprintf(stderr, "malformed IR header was accepted or returned no diagnostic\n");
      ok = 0;
    }
  }
  {
    static const unsigned char tail_return_program[] = {
      'L','N','C','I','R','1',0,0, 21,0, 3,0, 4,0,0,0,
      4,3,0,'a','p','i',
      4,5,0,'i','n','n','e','r',
      4,6,0,'p','r','e','f','i','x',
      LNC_IR_LOADK, 2,0, 0,0, 0,0, 2,0,
      LNC_IR_GETENV, 1,0, 0,0, 0,0, 0,0,
      LNC_IR_GETENV, 3,0, 0,0, 0,0, 1,0,
      LNC_IR_CALLTAILRETURN, 1,0, 1,0, 0,0, 0,0
    };
    unsigned char malformed[sizeof tail_return_program];
    unsigned char one_result_program[sizeof tail_return_program];
    lnc_value outer_key = lnc_newstr_c(S1, "api");
    lnc_value inner_key;
    lnc_value outer_fn, inner_fn, tail_fn, call[1], out[8], protected_out[2];
    lnc_value outer_calls_before_error;
    int n;
    lnc_pushroot(S1, outer_key);
    inner_key = lnc_newstr_c(S1, "inner");
    lnc_pushroot(S1, inner_key);
    outer_fn = lnc_newcclosure(S1, tail_return_outer, 0);
    lnc_pushroot(S1, outer_fn);
    inner_fn = lnc_newcclosure(S1, tail_return_inner, 0);
    lnc_pushroot(S1, inner_fn);
    lnc_setfield(S1, env1, outer_key, outer_fn);
    lnc_setfield(S1, env1, inner_key, inner_fn);
    lnc_poproot(S1); lnc_poproot(S1);
    lnc_poproot(S1); lnc_poproot(S1);
    tail_fn = lnc_ir_new_closure(S1, tail_return_program,
                                 sizeof tail_return_program, env1, &err);
    if (tail_fn.tag != LNC_TFUNC) { fprintf(stderr, "tail-return closure rejected: %d\n", tail_fn.tag); ok = 0; }
    if (tail_fn.tag == LNC_TFUNC) lnc_pushroot(S1, tail_fn);
    tail_return_inner_calls = tail_return_outer_calls = 0;
    tail_return_inner_count = 15; /* prefix plus the maximum 15-value suffix is 16. */
    call[0] = tail_fn;
    n = ok ? lnc_call_into(S1, call, 0, -1, out, 8) : -1;
    if (n != 1 || out[0].tag != LNC_TINT || out[0].u.i != 16 ||
        tail_return_inner_calls != 1 || tail_return_outer_calls != 1) {
      fprintf(stderr, "tail-return max-window n=%d tag=%d value=%lld inner=%d outer=%d\n",
        n, out[0].tag, (long long)out[0].u.i, tail_return_inner_calls, tail_return_outer_calls);
      ok = 0;
    }
    memcpy(one_result_program, tail_return_program, sizeof one_result_program);
    one_result_program[73] = 1; /* Parenthesized inner call is adjusted to one result. */
    {
      lnc_value one_fn = lnc_ir_new_closure(S1, one_result_program,
        sizeof one_result_program, env1, &err);
      if (one_fn.tag != LNC_TFUNC) ok = 0;
      if (one_fn.tag == LNC_TFUNC) lnc_pushroot(S1, one_fn);
      tail_return_inner_count = 0;
      call[0] = one_fn;
      n = one_fn.tag == LNC_TFUNC ? lnc_call_into(S1, call, 0, -1, out, 8) : -1;
      if (n != 1 || out[0].tag != LNC_TINT || out[0].u.i != 2 ||
          tail_return_inner_calls != 2 || tail_return_outer_calls != 2) {
        fprintf(stderr, "tail-return parenthesized n=%d tag=%d value=%lld inner=%d outer=%d\n",
          n, out[0].tag, (long long)out[0].u.i, tail_return_inner_calls, tail_return_outer_calls);
        ok = 0;
      }
      if (one_fn.tag == LNC_TFUNC) lnc_poproot(S1);
    }
    memcpy(malformed, tail_return_program, sizeof malformed);
    malformed[69] = 16; /* CALLTAILRETURN prefix exceeds its validated bound. */
    outer_calls_before_error = lnc_intv(tail_return_outer_calls);
    if (lnc_ir_new_closure(S1, malformed, sizeof malformed, env1, &err).tag != LNC_TNIL ||
        err.tag != LNC_TSTR || tail_return_outer_calls != (int)outer_calls_before_error.u.i) {
      fprintf(stderr, "tail-return malformed rejected incorrectly err=%d outer=%d before=%lld\n",
        err.tag, tail_return_outer_calls, (long long)outer_calls_before_error.u.i);
      ok = 0;
    }
    memcpy(malformed, one_result_program, sizeof malformed);
    malformed[73] = 2; /* Only exact one-result adjustment is accepted. */
    if (lnc_ir_new_closure(S1, malformed, sizeof malformed, env1, &err).tag != LNC_TNIL ||
        err.tag != LNC_TSTR || tail_return_outer_calls != 2) ok = 0;
    tail_return_inner_count = 17; /* Runtime-sized result suffix now exceeds the old scratch cap. */
    {
      int savedtop = S1->stacktop;
      lnc_value *pargs = lnc_stack_alloc(S1, 2);
      pargs[0] = tail_fn;
      n = lnc_pcall(S1, pargs, 1, protected_out, 2);
      if (n != 2 || protected_out[0].tag != LNC_TBOOL || !protected_out[0].u.b ||
          protected_out[1].tag != LNC_TINT || protected_out[1].u.i != 18 ||
          tail_return_outer_calls != 3 ||
          tail_return_inner_calls != 3) {
        fprintf(stderr, "tail-return overflow pcall n=%d ok=%d err=%d inner=%d outer=%d\n",
          n, protected_out[0].u.b, protected_out[1].tag,
          tail_return_inner_calls, tail_return_outer_calls);
        ok = 0;
      }
      tail_return_inner_count = 0;
      pargs[0] = tail_fn; pargs[1] = lnc_nilv();
      n = lnc_pcall(S1, pargs, 1, protected_out, 2);
      if (n != 2 || protected_out[0].tag != LNC_TBOOL || !protected_out[0].u.b ||
          protected_out[1].tag != LNC_TINT || protected_out[1].u.i != 1 ||
          tail_return_outer_calls != 4 || tail_return_inner_calls != 4) {
        fprintf(stderr, "tail-return recovery pcall n=%d ok=%d tag=%d value=%lld inner=%d outer=%d\n",
          n, protected_out[0].u.b, protected_out[1].tag, (long long)protected_out[1].u.i,
          tail_return_inner_calls, tail_return_outer_calls);
        ok = 0;
      }
      S1->stacktop = savedtop;
    }
    if (tail_fn.tag == LNC_TFUNC) lnc_poproot(S1);
  }
  {
    /* The outer program writes SIDE before the nested package use, but its
     * embedded child has a truncated header and must be rejected at load. */
    static const unsigned char malformed_child[] = {
      'L','N','C','I','R','1',0,0, 2,0, 3,0, 4,0,0,0,
      4,4,0,'S','I','D','E',
      2,1,0,0,0,0,0,0,0,
      5,7,0,0,0, 1,0,0,0, 0,0, 0,
      LNC_IR_LOADK, 1,0, 0,0, 0,0, 1,0,
      LNC_IR_SETENV, 1,0, 0,0, 0,0, 0,0,
      LNC_IR_CLOSURE, 1,0, 0,0, 0,0, 2,0,
      LNC_IR_RETURN, 1,0, 0,0, 0,0, 1,0
    };
    lnc_value rejected = lnc_ir_new_closure(S1, malformed_child,
      sizeof malformed_child, env1, &err);
    lnc_value untouched = lnc_getfield(S1, env1, lnc_newstr_c(S1, "SIDE"));
    if (rejected.tag != LNC_TNIL || err.tag != LNC_TSTR || untouched.tag != LNC_TNIL) ok = 0;
  }
  {
    unsigned char bad[sizeof program];
    lnc_value rejected, untouched;
    memcpy(bad, program, sizeof bad);
    bad[51] = bad[52] = 0; /* RETURNVARARGS destination register 0 is invalid. */
    rejected = lnc_ir_new_closure(S1, bad, sizeof bad, env1, &err);
    untouched = lnc_getfield(S1, env1, lnc_newstr_c(S1, "SEEN"));
    if (rejected.tag != LNC_TNIL || err.tag != LNC_TSTR || untouched.tag != LNC_TNIL) ok = 0;
  }
  fn1 = lnc_ir_new_closure(S1, program, sizeof program, env1, &err);
  if (fn1.tag == LNC_TFUNC) lnc_pushroot(S1, fn1); else ok = 0;
  fn2 = lnc_ir_new_closure(S2, program, sizeof program, env2, &err);
  if (fn2.tag == LNC_TFUNC) lnc_pushroot(S2, fn2); else ok = 0;
  arg1 = lnc_newstr_c(S1, "state-one-value"); lnc_pushroot(S1, arg1);
  arg2 = lnc_newstr_c(S2, "state-two-value"); lnc_pushroot(S2, arg2);
  call1[0] = fn1; call1[1] = arg1; call1[2] = lnc_nilv(); call1[3] = lnc_intv(33);
  call2[0] = fn2; call2[1] = arg2; call2[2] = lnc_nilv(); call2[3] = lnc_boolv(0);
  lnc_poproot(S1); lnc_poproot(S2); /* The call window is the only C reference now. */
  if (ok && (lnc_call(S1, call1, 3, 4) != 4 || lnc_call(S2, call2, 3, 4) != 4 ||
      call1[0].tag != LNC_TINT || call1[0].u.i != 9 ||
      !result_string_is(call1[1], "state-one-value") || call1[2].tag != LNC_TNIL ||
      call1[3].tag != LNC_TINT || call1[3].u.i != 33 ||
      call2[0].tag != LNC_TINT || call2[0].u.i != 9 ||
      !result_string_is(call2[1], "state-two-value") || call2[2].tag != LNC_TNIL ||
      call2[3].tag != LNC_TBOOL || call2[3].u.b)) ok = 0;
  if (lnc_getfield(S1, env1, lnc_newstr_c(S1, "SEEN")).u.i != 9 ||
      lnc_getfield(S2, env2, lnc_newstr_c(S2, "SEEN")).u.i != 9) ok = 0;
  call1[0] = fn1;
  if (ok && (lnc_call(S1, call1, 0, 4) != 4 || call1[0].tag != LNC_TINT ||
      call1[0].u.i != 9 || call1[1].tag != LNC_TNIL ||
      call1[2].tag != LNC_TNIL || call1[3].tag != LNC_TNIL)) ok = 0;
  {
    static const unsigned char composed_program[] = {
      'L','N','C','I','R','1',0,0, 6,0, 2,0, 4,0,0,0,
      4,5,0,'o','u','t','e','r', 4,5,0,'i','n','n','e','r',
      LNC_IR_GETENV, 2,0, 0,0, 0,0, 0,0,
      LNC_IR_GETENV, 3,0, 0,0, 0,0, 1,0,
      LNC_IR_CALLTAILVARARGSCALL, 2,0, 0,0, 0,0, 1,0,
      LNC_IR_RETURN, 2,0, 0,0, 0,0, 1,0
    };
    unsigned char malformed[sizeof composed_program];
    lnc_value outer_key, inner_key, outer_fn, inner_fn;
    lnc_value composed_fn, call[18], out[2], protected_out[2], before_outer;
    int n, before_inner;
    outer_key = lnc_newstr_c(S1, "outer"); lnc_pushroot(S1, outer_key);
    inner_key = lnc_newstr_c(S1, "inner"); lnc_pushroot(S1, inner_key);
    outer_fn = lnc_newcclosure(S1, tail_return_outer, 0); lnc_pushroot(S1, outer_fn);
    inner_fn = lnc_newcclosure(S1, open_vararg_echo, 0); lnc_pushroot(S1, inner_fn);
    lnc_setfield(S1, env1, outer_key, outer_fn);
    lnc_setfield(S1, env1, inner_key, inner_fn);
    lnc_poproot(S1); lnc_poproot(S1); lnc_poproot(S1); lnc_poproot(S1);
    tail_return_outer_calls = 0;
    open_vararg_call_count = 0;
    composed_fn = lnc_ir_new_closure(S1, composed_program, sizeof composed_program, env1, &err);
    if (composed_fn.tag != LNC_TFUNC) ok = 0;
    if (composed_fn.tag == LNC_TFUNC) lnc_pushroot(S1, composed_fn);
    call[0] = composed_fn; call[1] = lnc_intv(11); call[2] = lnc_nilv(); call[3] = lnc_intv(33);
    n = composed_fn.tag == LNC_TFUNC ? lnc_call_into(S1, call, 3, 1, out, 1) : -1;
    if (n != 1 || out[0].tag != LNC_TINT || out[0].u.i != 3 ||
        open_vararg_call_count != 1 || tail_return_outer_calls != 1) {
      fprintf(stderr, "composed normal n=%d tag=%d value=%lld inner=%d outer=%d\n",
        n, out[0].tag, (long long)out[0].u.i, open_vararg_call_count,
        tail_return_outer_calls);
      ok = 0;
    }
    memcpy(malformed, composed_program, sizeof malformed);
    malformed[55] = 0; malformed[56] = 64; /* Packed parameter offset 1024 is invalid. */
    before_inner = open_vararg_call_count;
    before_outer = lnc_intv(tail_return_outer_calls);
    if (lnc_ir_new_closure(S1, malformed, sizeof malformed, env1, &err).tag != LNC_TNIL ||
        err.tag != LNC_TSTR || open_vararg_call_count != before_inner ||
        tail_return_outer_calls != (int)before_outer.u.i) {
      fprintf(stderr, "composed malformed err=%d inner=%d/%d outer=%d/%lld\n", err.tag,
        open_vararg_call_count, before_inner, tail_return_outer_calls,
        (long long)before_outer.u.i);
      ok = 0;
    }
    {
      int savedtop = S1->stacktop;
      lnc_value *pargs = lnc_stack_alloc(S1, 18);
      int i;
      pargs[0] = composed_fn;
      for (i = 0; i < 17; i++) pargs[i + 1] = lnc_intv(i);
      n = lnc_pcall(S1, pargs, 18, protected_out, 2);
      if (n != 2 || protected_out[0].tag != LNC_TBOOL || !protected_out[0].u.b ||
          protected_out[1].tag != LNC_TINT || protected_out[1].u.i != 17 ||
          tail_return_outer_calls != (int)before_outer.u.i + 1) {
        fprintf(stderr, "composed wide call n=%d ok=%d value=%lld outer=%d before=%lld\n",
          n, protected_out[0].u.b, (long long)protected_out[1].u.i,
          tail_return_outer_calls, (long long)before_outer.u.i);
        ok = 0;
      }
      pargs[0] = composed_fn; pargs[1] = lnc_intv(7);
      n = lnc_pcall(S1, pargs, 2, protected_out, 2);
      if (n != 2 || protected_out[0].tag != LNC_TBOOL || !protected_out[0].u.b ||
          protected_out[1].tag != LNC_TINT || protected_out[1].u.i != 1 ||
          tail_return_outer_calls != (int)before_outer.u.i + 2) {
        fprintf(stderr, "composed recovery n=%d ok=%d errtag=%d errvalue=%lld outer=%d\n",
          n, protected_out[0].u.b, protected_out[1].tag,
          (long long)protected_out[1].u.i, tail_return_outer_calls);
        ok = 0;
      }
      S1->stacktop = savedtop;
    }
    if (composed_fn.tag == LNC_TFUNC) lnc_poproot(S1);
  }
  {
    static const unsigned char composed_return_program[] = {
      'L','N','C','I','R','1',0,0, 24,0, 3,0, 4,0,0,0,
      4,5,0,'o','u','t','e','r', 4,5,0,'i','n','n','e','r',
      4,6,0,'p','r','e','f','i','x',
      LNC_IR_GETENV, 2,0, 0,0, 0,0, 0,0,
      LNC_IR_LOADK, 3,0, 0,0, 0,0, 2,0,
      LNC_IR_GETENV, 4,0, 0,0, 0,0, 1,0,
      LNC_IR_CALLTAILVARARGSCALLRETURN, 2,0, 1,0, 0,0, 0,0
    };
    unsigned char malformed[sizeof composed_return_program];
    lnc_value key_outer, key_inner, outer_fn, inner_fn, composed_fn;
    lnc_value call[18], out[8], protected_out[2], err2 = lnc_nilv();
    size_t opcode_at = 0, j;
    int before, n;
    key_outer = lnc_newstr_c(S1, "outer"); lnc_pushroot(S1, key_outer);
    key_inner = lnc_newstr_c(S1, "inner"); lnc_pushroot(S1, key_inner);
    outer_fn = lnc_newcclosure(S1, open_vararg_echo, 0); lnc_pushroot(S1, outer_fn);
    inner_fn = lnc_newcclosure(S1, open_vararg_echo, 0); lnc_pushroot(S1, inner_fn);
    lnc_setfield(S1, env1, key_outer, outer_fn);
    lnc_setfield(S1, env1, key_inner, inner_fn);
    lnc_poproot(S1); lnc_poproot(S1); lnc_poproot(S1); lnc_poproot(S1);
    memcpy(malformed, composed_return_program, sizeof malformed);
    for (j = 41; j + 9 <= sizeof malformed; j += 9) {
      if (malformed[j] == LNC_IR_CALLTAILVARARGSCALLRETURN) { opcode_at = j; break; }
    }
    if (!opcode_at) ok = 0;
    else { malformed[opcode_at + 5] = 0; malformed[opcode_at + 6] = 64; }
    before = open_vararg_call_count;
    if (lnc_ir_new_closure(S1, malformed, sizeof malformed, env1, &err2).tag != LNC_TNIL ||
        err2.tag != LNC_TSTR || open_vararg_call_count != before) {
      fprintf(stderr, "composed-return malformed bytecode ran callbacks or was accepted\n");
      ok = 0;
    }
    composed_fn = lnc_ir_new_closure(S1, composed_return_program,
      sizeof composed_return_program, env1, &err2);
    if (composed_fn.tag != LNC_TFUNC) ok = 0;
    if (composed_fn.tag == LNC_TFUNC) lnc_pushroot(S1, composed_fn);
    call[0] = composed_fn; call[1] = lnc_intv(11); call[2] = lnc_nilv(); call[3] = lnc_intv(33);
    n = composed_fn.tag == LNC_TFUNC ? lnc_call_into(S1, call, 3, -1, out, 8) : -1;
    if (n != 4 || !result_string_is(out[0], "prefix") || out[1].tag != LNC_TINT ||
        out[1].u.i != 11 || out[2].tag != LNC_TNIL || out[3].tag != LNC_TINT ||
        out[3].u.i != 33 || open_vararg_call_count != before + 2) {
      fprintf(stderr, "composed-return values/count mismatch n=%d callbacks=%d/%d\n",
        n, open_vararg_call_count, before);
      ok = 0;
    }
    if (opcode_at) {
      memcpy(malformed, composed_return_program, sizeof malformed);
      malformed[opcode_at + 8] |= 0x80; /* Inner result is parenthesized: request one. */
      {
        lnc_value one_fn = lnc_ir_new_closure(S1, malformed, sizeof malformed, env1, &err2);
        if (one_fn.tag != LNC_TFUNC) ok = 0;
        if (one_fn.tag == LNC_TFUNC) lnc_pushroot(S1, one_fn);
        call[0] = one_fn; call[1] = lnc_intv(11); call[2] = lnc_nilv(); call[3] = lnc_intv(33);
        n = one_fn.tag == LNC_TFUNC ? lnc_call_into(S1, call, 3, -1, out, 8) : -1;
        if (n != 2 || !result_string_is(out[0], "prefix") || out[1].tag != LNC_TINT ||
            out[1].u.i != 11) {
          fprintf(stderr, "composed-return parenthesized result adjustment failed\n");
          ok = 0;
        }
        if (one_fn.tag == LNC_TFUNC) lnc_poproot(S1);
      }
    }
    before = open_vararg_call_count;
    call[0] = composed_fn;
    if (lnc_call_into(S1, call, 0, -1, out, 8) != 1 ||
        !result_string_is(out[0], "prefix") || open_vararg_call_count != before + 2) {
      fprintf(stderr, "zero-result inner composed-return boundary mismatch\n");
      ok = 0;
    }
    before = open_vararg_call_count;
    {
      int savedtop = S1->stacktop;
      lnc_value *pargs = lnc_stack_alloc(S1, 18);
      pargs[0] = composed_fn;
      for (j = 0; j < 16; j++) pargs[j + 1] = lnc_intv((int64_t)j);
      n = lnc_pcall(S1, pargs, 17, protected_out, 2);
      if (n != 2 || protected_out[0].tag != LNC_TBOOL || !protected_out[0].u.b ||
          !result_string_is(protected_out[1], "prefix") || open_vararg_call_count != before + 2) {
        fprintf(stderr, "composed-return wide results n=%d status=%d value-tag=%d callbacks=%d/%d\n",
          n, protected_out[0].tag == LNC_TBOOL ? protected_out[0].u.b : -1,
          protected_out[1].tag, open_vararg_call_count, before);
        ok = 0;
      }
      call[0] = composed_fn; call[1] = lnc_intv(7); call[2] = lnc_nilv(); call[3] = lnc_intv(9);
      if (lnc_call_into(S1, call, 3, -1, out, 8) != 4 ||
          !result_string_is(out[0], "prefix") || out[1].tag != LNC_TINT || out[1].u.i != 7 ||
          out[2].tag != LNC_TNIL || out[3].tag != LNC_TINT || out[3].u.i != 9) {
        fprintf(stderr, "composed-return protected recovery failed\n");
        ok = 0;
      }
      S1->stacktop = savedtop;
    }
    if (composed_fn.tag == LNC_TFUNC) lnc_poproot(S1);
  }
  {
    static const unsigned char fixed_program[] = {
      'L','N','C','I','R','1',0,0, 7,0, 0,0, 3,0,0,0,
      LNC_IR_ARGFIXED, 1,0, 0,0, 0,0, 2,0,
      LNC_IR_VARARGFIXED, 3,0, 2,0, 0,0, 3,0,
      LNC_IR_RETURN, 3,0, 0,0, 0,0, 3,0
    };
    unsigned char malformed[sizeof fixed_program];
    lnc_value fixed1, fixed2, short_call[5], empty_call[5], extra_call[7], rejected;
    memcpy(malformed, fixed_program, sizeof malformed);
    malformed[32] = 6; malformed[33] = 0; /* VARARGFIXED destination count exceeds frame. */
    rejected = lnc_ir_new_closure(S1, malformed, sizeof malformed, env1, &err);
    if (rejected.tag != LNC_TNIL || err.tag != LNC_TSTR) ok = 0;
    fixed1 = lnc_ir_new_closure(S1, fixed_program, sizeof fixed_program, env1, &err);
    fixed2 = lnc_ir_new_closure(S2, fixed_program, sizeof fixed_program, env2, &err);
    if (fixed1.tag == LNC_TFUNC) lnc_pushroot(S1, fixed1); else ok = 0;
    if (fixed2.tag == LNC_TFUNC) lnc_pushroot(S2, fixed2); else ok = 0;
    short_call[0] = fixed1; short_call[1] = lnc_newstr_c(S1, "fixed"); short_call[2] = lnc_intv(99);
    lnc_pushroot(S1, short_call[1]);
    empty_call[0] = fixed2; empty_call[1] = lnc_intv(1);
    extra_call[0] = fixed1; extra_call[1] = lnc_intv(11); extra_call[2] = lnc_nilv();
    extra_call[3] = lnc_intv(33); extra_call[4] = lnc_newstr_c(S1, "extra");
    lnc_pushroot(S1, extra_call[4]);
    {
      int short_n = lnc_call(S1, short_call, 2, 3);
      int empty_n = lnc_call(S2, empty_call, 1, 3);
      int extra_n = lnc_call(S1, extra_call, 4, 3);
      if (ok && (short_n != 3 || short_call[0].tag != LNC_TNIL ||
          short_call[1].tag != LNC_TNIL || short_call[2].tag != LNC_TNIL || empty_n != 3 ||
          empty_call[0].tag != LNC_TNIL || empty_call[1].tag != LNC_TNIL ||
          empty_call[2].tag != LNC_TNIL || extra_n != 3 ||
          extra_call[0].tag != LNC_TINT || extra_call[0].u.i != 33 ||
          !result_string_is(extra_call[1], "extra") || extra_call[2].tag != LNC_TNIL)) {
        fprintf(stderr, "varargfixed n=%d/%d/%d short=%d(%.*s),%d,%d empty=%d,%d,%d extra=%d:%lld,%d,%d:%lld\n",
          short_n, empty_n, extra_n, short_call[0].tag,
          short_call[0].tag == LNC_TSTR ? (int)((lnc_str *)short_call[0].u.gc)->len : 0,
          short_call[0].tag == LNC_TSTR ? ((lnc_str *)short_call[0].u.gc)->data : "",
          short_call[1].tag, short_call[2].tag,
          empty_call[0].tag, empty_call[1].tag, empty_call[2].tag,
          extra_call[0].tag, (long long)extra_call[0].u.i, extra_call[1].tag,
          extra_call[2].tag, (long long)extra_call[2].u.i);
        ok = 0;
      }
    }
    lnc_poproot(S1); lnc_poproot(S1);
    if (fixed1.tag == LNC_TFUNC) lnc_poproot(S1);
    if (fixed2.tag == LNC_TFUNC) lnc_poproot(S2);
  }
  {
    /* A final returned call forwards the vararg suffix after one fixed input;
     * malformed offset metadata must reject before the prior SETENV. */
    static const unsigned char param_call_program[] = {
      'L','N','C','I','R','1',0,0, 20,0, 3,0, 4,0,0,0,
      4,4,0,'S','I','D','E',
      2,1,0,0,0,0,0,0,0,
      4,3,0,'a','p','i',
      LNC_IR_LOADK, 4,0, 0,0, 0,0, 1,0,
      LNC_IR_SETENV, 4,0, 0,0, 0,0, 0,0,
      LNC_IR_GETENV, 2,0, 0,0, 0,0, 2,0,
      LNC_IR_CALLTAILVARARGS, 2,0, 0,0, 1,0, 0,0
    };
    unsigned char malformed[sizeof param_call_program];
    lnc_value api_key = lnc_newstr_c(S1, "api"), side_key = lnc_newstr_c(S1, "SIDE");
    lnc_value api_fn, loaded, call[5], out[4];
    lnc_value side;
    size_t opcode_at = 0, i;
    int n;
    lnc_pushroot(S1, api_key);
    lnc_pushroot(S1, side_key);
    api_fn = lnc_newcclosure(S1, open_vararg_echo, 0);
    lnc_pushroot(S1, api_fn);
    lnc_setfield(S1, env1, api_key, api_fn);
    lnc_poproot(S1); /* api_fn; keep both key roots until after the call. */
    memcpy(malformed, param_call_program, sizeof malformed);
    for (i = 38; i + 9 <= sizeof malformed; i += 9) {
      if (malformed[i] == LNC_IR_CALLTAILVARARGS) { opcode_at = i; break; }
    }
    if (!opcode_at) ok = 0;
    else { malformed[opcode_at + 5] = 0; malformed[opcode_at + 6] = 4; } /* offset 1024 */
    open_vararg_call_count = 0;
    open_vararg_last_nargs = 0;
    if (lnc_ir_new_closure(S1, malformed, sizeof malformed, env1, &err).tag != LNC_TNIL ||
        err.tag != LNC_TSTR || open_vararg_call_count != 0) ok = 0;
    side = lnc_getfield(S1, env1, side_key);
    if (side.tag != LNC_TNIL) ok = 0; /* Full validation precedes SETENV. */
    loaded = lnc_ir_new_closure(S1, param_call_program, sizeof param_call_program, env1, &err);
    if (loaded.tag != LNC_TFUNC) ok = 0;
    if (loaded.tag == LNC_TFUNC) lnc_pushroot(S1, loaded);
    call[0] = loaded; call[1] = lnc_newstr_c(S1, "fixed"); lnc_pushroot(S1, call[1]);
    call[2] = lnc_intv(11); call[3] = lnc_nilv(); call[4] = lnc_intv(33);
    n = ok ? lnc_call_into(S1, call, 4, -1, out, 4) : -1;
    side = lnc_getfield(S1, env1, side_key);
    if (n != 3 || out[0].tag != LNC_TINT || out[0].u.i != 11 ||
        out[1].tag != LNC_TNIL || out[2].tag != LNC_TINT || out[2].u.i != 33 ||
        side.tag != LNC_TINT || side.u.i != 1 || open_vararg_call_count != 1) ok = 0;
    if (loaded.tag == LNC_TFUNC) lnc_poproot(S1);
    lnc_poproot(S1); /* fixed string argument */
    lnc_poproot(S1); lnc_poproot(S1); /* side_key and api_key */
  }
  {
    /* Non-tail open-vararg calls use a fixed result count. The explicit
     * prefix comes first, then only the actual arguments after fixed params. */
    static const unsigned char call_program[] = {
      'L','N','C','I','R','1',0,0, 16,0, 3,0, 5,0,0,0,
      4,5,0,'C','S','I','D','E',
      2,7,0,0,0,0,0,0,0,
      4,3,0,'a','p','i',
      LNC_IR_LOADK, 3,0, 1,0, 0,0, 1,0,
      LNC_IR_SETENV, 3,0, 0,0, 0,0, 0,0,
      LNC_IR_GETENV, 2,0, 0,0, 0,0, 2,0,
      LNC_IR_CALLVARARGS, 2,0, 1,0, 1,0, 4,0,
      LNC_IR_RETURN, 2,0, 0,0, 0,0, 4,0
    };
    unsigned char malformed[sizeof call_program];
    lnc_value api_key = lnc_newstr_c(S1, "api"), side_key = lnc_newstr_c(S1, "CSIDE");
    lnc_value api_fn, loaded, call[5], out[6], side;
    size_t opcode_at = 0, i;
    int n, call_ok = 1;
    lnc_pushroot(S1, api_key); lnc_pushroot(S1, side_key);
    api_fn = lnc_newcclosure(S1, open_vararg_fixed_echo, 0);
    lnc_pushroot(S1, api_fn);
    lnc_setfield(S1, env1, api_key, api_fn);
    lnc_poproot(S1);
    memcpy(malformed, call_program, sizeof malformed);
    for (i = 39; i + 9 <= sizeof malformed; i += 9) {
      if (malformed[i] == LNC_IR_CALLVARARGS) { opcode_at = i; break; }
    }
    if (!opcode_at) {
      fprintf(stderr, "CALLVARARGS opcode not found (len=%lu)\n",
        (unsigned long)sizeof malformed);
      call_ok = 0;
    }
    else { malformed[opcode_at + 5] = 0; malformed[opcode_at + 6] = 4; } /* parameter offset 1024 */
    open_vararg_call_count = 0;
    open_vararg_last_nargs = 0;
    {
      lnc_value badfn = lnc_ir_new_closure(S1, malformed, sizeof malformed, env1, &err);
      if (badfn.tag != LNC_TNIL || err.tag != LNC_TSTR || open_vararg_call_count != 0) {
        fprintf(stderr, "CALLVARARGS malformed result=%d err=%d callbacks=%d\n",
          badfn.tag, err.tag, open_vararg_call_count);
        call_ok = 0;
      }
    }
    side = lnc_getfield(S1, env1, side_key);
    if (side.tag != LNC_TNIL) call_ok = 0; /* Validation precedes SETENV. */
    loaded = lnc_ir_new_closure(S1, call_program, sizeof call_program, env1, &err);
    if (loaded.tag != LNC_TFUNC) {
      fprintf(stderr, "CALLVARARGS load rejected: %.*s\n",
        err.tag == LNC_TSTR ? (int)((lnc_str *)err.u.gc)->len : 0,
        err.tag == LNC_TSTR ? lnc_strdata(err) : "");
      call_ok = 0;
    }
    if (loaded.tag == LNC_TFUNC) lnc_pushroot(S1, loaded);
    call[0] = loaded; call[1] = lnc_intv(99); /* fixed parameter offset is one */
    call[2] = lnc_intv(11); call[3] = lnc_nilv(); call[4] = lnc_intv(33);
    n = call_ok ? lnc_call_into(S1, call, 4, -1, out, 4) : -1;
    side = lnc_getfield(S1, env1, side_key);
    if (n != 4 || out[0].tag != LNC_TINT || out[0].u.i != 7 ||
        out[1].tag != LNC_TINT || out[1].u.i != 11 || out[2].tag != LNC_TNIL ||
        out[3].tag != LNC_TINT || out[3].u.i != 33 || side.tag != LNC_TINT ||
        side.u.i != 7 || open_vararg_call_count != 1 || open_vararg_last_nargs != 4) {
      fprintf(stderr, "CALLVARARGS initial n=%d tags=%d,%d,%d,%d side=%d count=%d arity=%d\n",
        n, out[0].tag, out[1].tag, out[2].tag, out[3].tag, side.tag,
        open_vararg_call_count, open_vararg_last_nargs);
      call_ok = 0;
    }
    /* Sixteen incoming varargs plus one fixed prefix use the runtime-sized
     * input window. The callback keeps its requested four-result contract. */
    {
      lnc_value overflow[18], ignored[1], wide_out[4];
      int before = open_vararg_call_count;
      int wide_n;
      int j;
      overflow[0] = loaded; overflow[1] = lnc_intv(99);
      for (j = 2; j < 18; j++) overflow[j] = lnc_intv(j);
      if (loaded.tag == LNC_TFUNC) {
        wide_n = lnc_call_into(S1, overflow, 17, -1, wide_out, 4);
        if (wide_n != 4 || wide_out[0].tag != LNC_TINT || wide_out[0].u.i != 7 ||
            wide_out[1].tag != LNC_TINT || wide_out[1].u.i != 2 ||
            wide_out[3].tag != LNC_TINT || wide_out[3].u.i != 4 ||
            open_vararg_call_count != before + 1 || open_vararg_last_nargs != 17) {
          fprintf(stderr, "CALLVARARGS 17 inputs n=%d tags=%d,%d,%d,%d count=%d arity=%d\n",
            wide_n, wide_out[0].tag, wide_out[1].tag, wide_out[2].tag, wide_out[3].tag,
            open_vararg_call_count, open_vararg_last_nargs);
          call_ok = 0;
        }
        for (j = 2; j < 17; j++) overflow[j] = lnc_intv(j); /* 15 varargs + one prefix = 16 */
        if (lnc_call_into(S1, overflow, 16, 0, ignored, 0) != 0 ||
            open_vararg_call_count != before + 2) call_ok = 0;
        if (lnc_call_into(S1, call, 4, -1, out, 4) != 4 ||
            open_vararg_call_count != before + 3 || open_vararg_last_nargs != 4) call_ok = 0;
      }
      /* The 17-input call ran once and kept the requested fixed result count. */
    }
    if (loaded.tag == LNC_TFUNC) lnc_poproot(S1);
    lnc_poproot(S1); lnc_poproot(S1); /* side_key and api_key */
    if (!call_ok) ok = 0;
  }
  if (fn1.tag == LNC_TFUNC) lnc_poproot(S1);
  if (fn2.tag == LNC_TFUNC) lnc_poproot(S2);
  /* Keep both environment roots until the state is closed; later sections
   * register more callbacks into these tables and may allocate/collect. */
  {
    /* A common top window composes an open inner result with an outer call.
     * The malformed consumer must be rejected before either callback runs. */
    static const unsigned char top_program[] = {
      'L','N','C','I','R','1',0,0, 20,0, 2,0, 4,0,0,0,
      4,5,0,'o','u','t','e','r', 4,5,0,'i','n','n','e','r',
      LNC_IR_GETENV, 1,0, 0,0, 0,0, 0,0,
      LNC_IR_GETENV, 2,0, 0,0, 0,0, 1,0,
      LNC_IR_CALLTOP, 2,0, 0,0, 0,0, 0xff,0xff,
      LNC_IR_CALLTOP, 1,0, 0,0, 1,0, 0xfe,0xff
    };
    unsigned char malformed[sizeof top_program];
    lnc_value outer_key = lnc_newstr_c(S1, "outer");
    lnc_value inner_key = lnc_newstr_c(S1, "inner");
    lnc_value outer_fn, inner_fn, top_fn, call[1], out[8], baderr = lnc_nilv();
    int outer_before, inner_before, n;
    lnc_pushroot(S1, outer_key); lnc_pushroot(S1, inner_key);
    outer_fn = lnc_newcclosure(S1, open_vararg_echo, 0); lnc_pushroot(S1, outer_fn);
    inner_fn = lnc_newcclosure(S1, fixed_game_many, 0); lnc_pushroot(S1, inner_fn);
    lnc_setfield(S1, env1, outer_key, outer_fn);
    lnc_setfield(S1, env1, inner_key, inner_fn);
    if (lnc_getfield(S1, env1, lnc_newstr_c(S1, "inner")).tag != LNC_TFUNC ||
        lnc_getfield(S1, env1, lnc_newstr_c(S1, "outer")).tag != LNC_TFUNC) {
      fprintf(stderr, "common top-window environment lost a registered C callback\n");
      ok = 0;
    }
    many_result_call_count = open_vararg_call_count = 0;
    top_fn = lnc_ir_new_closure(S1, top_program, sizeof top_program, env1, &err);
    if (top_fn.tag != LNC_TFUNC) ok = 0;
    if (top_fn.tag == LNC_TFUNC) lnc_pushroot(S1, top_fn);
    call[0] = top_fn;
    n = top_fn.tag == LNC_TFUNC ? lnc_call_into(S1, call, 0, -1, out, 8) : -1;
    if (n != 4 || out[0].tag != LNC_TINT || out[0].u.i != 11 ||
        out[1].tag != LNC_TNIL || out[2].tag != LNC_TINT || out[2].u.i != 33 ||
        out[3].tag != LNC_TNIL || many_result_call_count != 1 ||
        open_vararg_call_count != 1) {
      fprintf(stderr, "common top-window nested call n=%d inner=%d outer=%d\n",
        n, many_result_call_count, open_vararg_call_count);
      ok = 0;
    }
    memcpy(malformed, top_program, sizeof malformed);
    malformed[sizeof malformed - 4] = 0; /* Consumer discards instead of consuming top. */
    outer_before = open_vararg_call_count; inner_before = many_result_call_count;
    if (lnc_ir_new_closure(S1, malformed, sizeof malformed, env1, &baderr).tag != LNC_TNIL ||
        baderr.tag != LNC_TSTR || outer_before != open_vararg_call_count ||
        inner_before != many_result_call_count) {
      fprintf(stderr, "malformed top-window consumer was accepted or executed\n");
      ok = 0;
    }
    if (top_fn.tag == LNC_TFUNC) lnc_poproot(S1);
    lnc_poproot(S1); lnc_poproot(S1); lnc_poproot(S1); lnc_poproot(S1);
  }
  lnc_closestate(S1); lnc_closestate(S2);
  return ok;
}

static int table_list_calls;
static int table_list_return_count;
static int table_list_many(lnc_state *S, lnc_value *args, int nargs,
                           lnc_value *out, int outcap) {
  lnc_value first = lnc_newtable(S), kept, last;
  int i;
  (void)args; (void)nargs;
  table_list_calls++;
  lnc_pushroot(S, first);
  kept = lnc_newstr_c(S, "kept");
  lnc_pushroot(S, kept);
  last = lnc_newtable(S);
  lnc_pushroot(S, last);
  for (i = 0; i < outcap && i < table_list_return_count; i++) out[i] = lnc_nilv();
  if (outcap > 0) out[0] = first;
  if (outcap > 1) out[1] = kept;
  if (outcap > 3) out[3] = last;
  if (outcap > 16 && table_list_return_count > 16) out[16] = lnc_intv(17);
  lnc_poproot(S); lnc_poproot(S); lnc_poproot(S);
  return table_list_return_count;
}

static int run_ir_setlist(const char *path, size_t first_ins) {
  size_t nbytes = 0, at;
  unsigned char *program = read_all(path, &nbytes), *bad = NULL;
  lnc_state *S1 = lnc_newstate(), *S2 = lnc_newstate();
  lnc_value env1 = lnc_newtable(S1), env2 = lnc_newtable(S2), key1, key2;
  lnc_value api1, api2, fn1, fn2, err = lnc_nilv(), out1[8], out2[8];
  lnc_value call1[1], call2[1], protected_out[2];
  size_t setlist_at = nbytes;
  int ok = 1, n1, n2, savedtop;
  if (!program || !S1 || !S2) ok = 0;
  if (ok) {
    lnc_pushroot(S1, env1); lnc_pushroot(S2, env2);
    key1 = lnc_newstr_c(S1, "many"); lnc_pushroot(S1, key1);
    key2 = lnc_newstr_c(S2, "many"); lnc_pushroot(S2, key2);
    api1 = lnc_newcclosure(S1, table_list_many, 0); lnc_pushroot(S1, api1);
    api2 = lnc_newcclosure(S2, table_list_many, 0); lnc_pushroot(S2, api2);
    lnc_setfield(S1, env1, key1, api1); lnc_setfield(S2, env2, key2, api2);
    lnc_poproot(S1); lnc_poproot(S2);
    lnc_poproot(S1); lnc_poproot(S2);
    for (at = first_ins; at + 9 <= nbytes; at += 9) {
      if (program[at] == LNC_IR_SETLISTCALL || program[at] == LNC_IR_SETLISTTOP) {
        setlist_at = at; break;
      }
    }
    if (setlist_at == nbytes) ok = 0;
  }
  if (ok) {
    bad = (unsigned char *)malloc(nbytes);
    if (!bad) ok = 0;
  }
  if (ok) {
    int before;
    memcpy(bad, program, nbytes);
    bad[setlist_at + 5] = 50; /* fixed prefix is bounded to 49 list slots */
    before = table_list_calls;
    err = lnc_nilv();
    if (lnc_ir_new_closure(S1, bad, nbytes, env1, &err).tag != LNC_TNIL ||
        err.tag != LNC_TSTR || table_list_calls != before) ok = 0;
    memcpy(bad, program, nbytes);
    bad[setlist_at + 3] = 255; bad[setlist_at + 4] = 255; /* call register outside frame */
    err = lnc_nilv();
    if (lnc_ir_new_closure(S1, bad, nbytes, env1, &err).tag != LNC_TNIL ||
        err.tag != LNC_TSTR || table_list_calls != before) ok = 0;
  }
  if (ok) {
    fn1 = lnc_ir_new_closure(S1, program, nbytes, env1, &err);
    fn2 = lnc_ir_new_closure(S2, program, nbytes, env2, &err);
    if (fn1.tag != LNC_TFUNC || fn2.tag != LNC_TFUNC) ok = 0;
    if (fn1.tag == LNC_TFUNC) lnc_pushroot(S1, fn1);
    if (fn2.tag == LNC_TFUNC) lnc_pushroot(S2, fn2);
    table_list_return_count = 5;
    table_list_calls = 0;
    call1[0] = fn1; call2[0] = fn2;
    n1 = ok ? lnc_call_into(S1, call1, 0, -1, out1, 8) : -1;
    n2 = ok ? lnc_call_into(S2, call2, 0, -1, out2, 8) : -1;
    if (n1 != 7 || n2 != 7 || !result_string_is(out1[0], "prefix") ||
        !result_string_is(out2[0], "prefix") || out1[1].tag != LNC_TTABLE ||
        !result_string_is(out1[2], "kept") || out1[3].tag != LNC_TNIL ||
        out1[4].tag != LNC_TTABLE || out1[5].tag != LNC_TNIL || out1[6].tag != LNC_TNIL ||
        out2[1].tag != LNC_TTABLE || out2[4].tag != LNC_TTABLE ||
        out1[1].u.gc == out2[1].u.gc || out1[4].u.gc == out2[4].u.gc || table_list_calls != 2) ok = 0;
    table_list_return_count = 17;
    savedtop = S1->stacktop;
    {
      lnc_value *args = lnc_stack_alloc(S1, 2);
      args[0] = fn1;
      n1 = lnc_pcall(S1, args, 1, protected_out, 2);
    }
    if (n1 != 2 || protected_out[0].tag != LNC_TBOOL || !protected_out[0].u.b ||
        !result_string_is(protected_out[1], "prefix") || table_list_calls != 3) ok = 0;
    S1->stacktop = savedtop;
    table_list_return_count = 5;
    call1[0] = fn1;
    n1 = lnc_call_into(S1, call1, 0, -1, out1, 8);
    if (n1 != 7 || !result_string_is(out1[0], "prefix") ||
        out1[1].tag != LNC_TTABLE || out1[4].tag != LNC_TTABLE || table_list_calls != 4) ok = 0;
    table_list_return_count = 17;
    call1[0] = fn1;
    n1 = lnc_call_into(S1, call1, 0, -1, out1, 8);
    if (n1 != 7 || !result_string_is(out1[0], "prefix") || out1[6].tag != LNC_TINT ||
        out1[6].u.i != 17 || table_list_calls != 5) ok = 0;
    if (fn1.tag == LNC_TFUNC) lnc_poproot(S1);
    if (fn2.tag == LNC_TFUNC) lnc_poproot(S2);
  }
  if (S1) { lnc_poproot(S1); lnc_closestate(S1); }
  if (S2) { lnc_poproot(S2); lnc_closestate(S2); }
  free(bad); free(program);
  return ok;
}

static int run_ir_vararg_setlist(const char *path, size_t first_ins) {
  size_t nbytes = 0, at;
  unsigned char *program = read_all(path, &nbytes), *bad = NULL;
  lnc_state *S1 = lnc_newstate(), *S2 = lnc_newstate();
  lnc_value env1 = lnc_newtable(S1), env2 = lnc_newtable(S2);
  lnc_value fn1 = lnc_nilv(), fn2 = lnc_nilv(), err = lnc_nilv();
  lnc_value shared1 = lnc_nilv(), shared2 = lnc_nilv();
  lnc_value str1 = lnc_nilv(), str2 = lnc_nilv();
  lnc_value call1[18], call2[4], out1[8], out2[8], wide_out[8];
  size_t setlist_at = nbytes;
  int ok = 1, n1 = -1, n2 = -1, savedtop;
  if (!program || !S1 || !S2) ok = 0;
  if (ok) {
    lnc_pushroot(S1, env1); lnc_pushroot(S2, env2);
    for (at = first_ins; at + 9 <= nbytes; at += 9) {
      if (program[at] == LNC_IR_SETLISTVARARGS) { setlist_at = at; break; }
    }
    if (setlist_at == nbytes) ok = 0;
    bad = (unsigned char *)malloc(nbytes);
    if (!bad) ok = 0;
  }
  if (ok) {
    int before;
    memcpy(bad, program, nbytes);
    bad[setlist_at + 5] = 50; /* More than 49 fixed fields in this batch. */
    before = table_list_calls;
    if (lnc_ir_new_closure(S1, bad, nbytes, env1, &err).tag != LNC_TNIL ||
        err.tag != LNC_TSTR || table_list_calls != before) ok = 0;
    memcpy(bad, program, nbytes);
    bad[setlist_at + 3] = 255; bad[setlist_at + 4] = 255; /* vararg register outside frame */
    err = lnc_nilv();
    if (lnc_ir_new_closure(S1, bad, nbytes, env1, &err).tag != LNC_TNIL ||
        err.tag != LNC_TSTR || table_list_calls != before) ok = 0;
  }
  if (ok) {
    fn1 = lnc_ir_new_closure(S1, program, nbytes, env1, &err);
    fn2 = lnc_ir_new_closure(S2, program, nbytes, env2, &err);
    if (fn1.tag != LNC_TFUNC || fn2.tag != LNC_TFUNC) ok = 0;
    if (fn1.tag == LNC_TFUNC) lnc_pushroot(S1, fn1);
    if (fn2.tag == LNC_TFUNC) lnc_pushroot(S2, fn2);
    shared1 = lnc_newtable(S1); lnc_pushroot(S1, shared1);
    shared2 = lnc_newtable(S2); lnc_pushroot(S2, shared2);
    str1 = lnc_newstr_c(S1, "allocated-one"); lnc_pushroot(S1, str1);
    str2 = lnc_newstr_c(S2, "allocated-two"); lnc_pushroot(S2, str2);
    call1[0] = fn1; call1[1] = shared1; call1[2] = str1; call1[3] = lnc_nilv();
    call1[4] = lnc_intv(44); call1[5] = lnc_nilv();
    call2[0] = fn2; call2[1] = shared2; call2[2] = str2;
    n1 = ok ? lnc_call_into(S1, call1, 5, -1, out1, 8) : -1;
    n2 = ok ? lnc_call_into(S2, call2, 2, -1, out2, 8) : -1;
    if (n1 != 7 || n2 != 7 || !result_string_is(out1[0], "prefix") ||
        out1[1].tag != LNC_TTABLE || out1[1].u.gc != shared1.u.gc ||
        !result_string_is(out1[2], "allocated-one") || out1[3].tag != LNC_TNIL ||
        out1[4].tag != LNC_TINT || out1[4].u.i != 44 || out1[5].tag != LNC_TNIL ||
        out2[1].tag != LNC_TTABLE || out2[1].u.gc != shared2.u.gc ||
        !result_string_is(out2[2], "allocated-two") || out2[3].tag != LNC_TNIL || out1[6].tag != LNC_TNIL ||
        out1[1].u.gc == out2[1].u.gc) {
      fprintf(stderr, "vararg-setlist values n=%d/%d tags=%d,%d,%d,%d,%d,%d other=%d,%d,%d ptr=%d\n",
        n1, n2, out1[0].tag, out1[1].tag, out1[2].tag, out1[3].tag, out1[4].tag, out1[5].tag,
        out2[1].tag, out2[2].tag, out2[3].tag,
        out1[1].tag == LNC_TTABLE && out1[1].u.gc == shared1.u.gc); ok = 0;
    }
    call1[0] = fn1;
    for (int i = 1; i <= 16; i++) call1[i] = lnc_intv(i);
    n1 = lnc_call_into(S1, call1, 16, -1, out1, 8);
    if (n1 != 7 || !result_string_is(out1[0], "prefix") || out1[1].tag != LNC_TINT ||
        out1[1].u.i != 1 || out1[6].tag != LNC_TINT || out1[6].u.i != 16) {
      fprintf(stderr, "vararg-setlist 16-result boundary n=%d tags=%d,%d values=%lld/%lld\n",
        n1, out1[1].tag, out1[6].tag, (long long)out1[1].u.i, (long long)out1[6].u.i); ok = 0;
    }
    call1[0] = fn1;
    n1 = lnc_call_into(S1, call1, 0, -1, out1, 8);
    if (n1 != 7 || !result_string_is(out1[0], "prefix") ||
        out1[1].tag != LNC_TNIL || out1[5].tag != LNC_TNIL) { fprintf(stderr, "vararg-setlist zero count n=%d tags=%d,%d\n", n1, out1[0].tag, out1[1].tag); ok = 0; }
    savedtop = S1->stacktop;
    {
      lnc_value *many = lnc_stack_alloc(S1, 18);
      int i;
      many[0] = fn1;
      for (i = 1; i <= 17; i++) many[i] = lnc_intv(i);
      n1 = lnc_call_into(S1, many, 17, -1, wide_out, 8);
    }
    if (n1 != 7 || !result_string_is(wide_out[0], "prefix") ||
        wide_out[1].tag != LNC_TINT || wide_out[1].u.i != 1 ||
        wide_out[6].tag != LNC_TINT || wide_out[6].u.i != 16) {
      fprintf(stderr, "vararg-setlist 17-input call n=%d tags=%d,%d,%d values=%lld/%lld\n",
        n1, wide_out[0].tag, wide_out[1].tag, wide_out[6].tag,
        (long long)wide_out[1].u.i, (long long)wide_out[6].u.i);
      ok = 0;
    }
    S1->stacktop = savedtop;
    call1[0] = fn1; call1[1] = shared1;
    n1 = lnc_call_into(S1, call1, 1, -1, out1, 8);
    if (n1 != 7 || !result_string_is(out1[0], "prefix") ||
        out1[1].tag != LNC_TTABLE || out1[1].u.gc != shared1.u.gc) { fprintf(stderr, "vararg-setlist recovery n=%d tags=%d,%d\n", n1, out1[0].tag, out1[1].tag); ok = 0; }
    if (fn1.tag == LNC_TFUNC) lnc_poproot(S1);
    if (fn2.tag == LNC_TFUNC) lnc_poproot(S2);
    lnc_poproot(S1); lnc_poproot(S1); lnc_poproot(S1);
    lnc_poproot(S2); lnc_poproot(S2); lnc_poproot(S2);
  }
  if (S1) { lnc_poproot(S1); lnc_closestate(S1); }
  if (S2) { lnc_poproot(S2); lnc_closestate(S2); }
  free(bad); free(program);
  return ok;
}

static int policy_reader_calls;
static int policy_reader(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  (void)S; (void)args; (void)nargs;
  policy_reader_calls++;
  if (outcap > 0) out[0] = lnc_nilv();
  return outcap > 0 ? 1 : 0;
}

static int policy_module(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  (void)S; (void)args; (void)nargs;
  if (outcap > 0) out[0] = lnc_boolv(1);
  return outcap > 0 ? 1 : 0;
}

static int fixed_call_count;
static int fixed_game_add(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  fixed_call_count++;
  if (nargs != 2 || outcap < 1) return 0;
  out[0] = lnc_add(S, args[0], args[1]);
  return 1;
}

static int is_policy_error(lnc_value v) {
  const char *msg = "dynamic code loading is disabled by policy";
  return v.tag == LNC_TSTR && ((lnc_str *)v.u.gc)->len == strlen(msg) &&
    memcmp(((lnc_str *)v.u.gc)->data, msg, strlen(msg)) == 0;
}

int main(int argc, char **argv) {
  size_t len = 0;
  unsigned char *blob;
  lnc_state *S;
  char errbuf[256];
  if (argc >= 2 && strcmp(argv[1], "--ir-vararg") == 0) {
    int ok = run_ir_vararg();
    puts(ok ? "OK LNCIR1 varargs and common top-window calls in two states" :
               "FAIL LNCIR1 varargs and common top-window calls in two states");
    return ok ? 0 : 1;
  }
  if (argc >= 4 && strcmp(argv[1], "--ir-setlist") == 0) {
    int ok = run_ir_setlist(argv[2], (size_t)strtoull(argv[3], NULL, 0));
    puts(ok ? "OK LNCIR1 open table-list calls preserve values and roots in two states" :
             "FAIL LNCIR1 open table-list calls preserve values and roots in two states");
    return ok ? 0 : 1;
  }
  if (argc >= 4 && strcmp(argv[1], "--ir-vararg-setlist") == 0) {
    int ok = run_ir_vararg_setlist(argv[2], (size_t)strtoull(argv[3], NULL, 0));
    puts(ok ? "OK LNCIR1 open vararg table-list preserves counts, roots, and state isolation" :
             "FAIL LNCIR1 open vararg table-list preserves counts, roots, and state isolation");
    return ok ? 0 : 1;
  }
  if (argc >= 3 && strcmp(argv[1], "--ir-reject") == 0) {
    size_t nbytes = 0;
    unsigned char *program = read_all(argv[2], &nbytes);
    lnc_state *R = lnc_newstate();
    lnc_value env = lnc_newtable(R), key, err = lnc_nilv(), loaded, side;
    int ok;
    lnc_pushroot(R, env);
    key = lnc_newstr_c(R, "SIDE"); lnc_pushroot(R, key);
    loaded = program ? lnc_ir_new_closure(R, program, nbytes, env, &err) : lnc_nilv();
    side = lnc_getfield(R, env, key);
    ok = program && loaded.tag == LNC_TNIL && err.tag == LNC_TSTR && side.tag == LNC_TNIL;
    free(program);
    lnc_poproot(R); lnc_poproot(R);
    lnc_closestate(R);
    puts(ok ? "OK malformed nested capture rejected before effects" :
             "FAIL malformed nested capture rejection/effect boundary");
    return ok ? 0 : 1;
  }
  if (argc >= 2 && strcmp(argv[1], "--policy") == 0) {
    lnc_state *S1 = lnc_newstate(), *S2 = lnc_newstate();
    lnc_value err = lnc_nilv(), loaded;
    lnc_value src = lnc_newstr_c(S1, "return 42");
    lnc_value name = lnc_newstr_c(S1, "=policy-test");
    lnc_openlibs(S1); lnc_openlibs(S2);
    int checkbits = 0;
    int ok = lnc_get_load_policy(S1) == LNC_LOAD_NATIVE &&
      lnc_get_load_policy(S2) == LNC_LOAD_NATIVE &&
      lnc_set_load_policy(S1, LNC_LOAD_DISABLED) &&
      lnc_get_load_policy(S1) == LNC_LOAD_DISABLED &&
      lnc_get_load_policy(S2) == LNC_LOAD_NATIVE &&
#if defined(LNC_EXPERIMENTAL_IR_INTERP) && defined(LNC_JIT)
      lnc_set_load_policy(S1, LNC_LOAD_INTERPRETER) &&
      lnc_get_load_policy(S1) == LNC_LOAD_INTERPRETER &&
      lnc_set_load_policy(S2, LNC_LOAD_JIT) &&
      lnc_get_load_policy(S2) == LNC_LOAD_JIT &&
      lnc_get_load_policy(S1) == LNC_LOAD_INTERPRETER &&
      lnc_set_load_policy(S2, LNC_LOAD_NATIVE) &&
      lnc_set_load_policy(S1, LNC_LOAD_DISABLED) &&
#else
      !lnc_set_load_policy(S1, LNC_LOAD_INTERPRETER) &&
      !lnc_set_load_policy(S2, LNC_LOAD_JIT) &&
#endif
      !lnc_set_load_policy(S2, 99) &&
      lnc_get_load_policy(S1) == LNC_LOAD_DISABLED &&
      lnc_get_load_policy(S2) == LNC_LOAD_NATIVE;
    loaded = lnc_load_dynamic(S1, src, name, lnc_tablev(S1->globals), &err);
    ok = ok && loaded.tag == LNC_TNIL && err.tag == LNC_TSTR &&
      ((lnc_str *)err.u.gc)->len == strlen("dynamic code loading is disabled by policy") &&
      memcmp(((lnc_str *)err.u.gc)->data, "dynamic code loading is disabled by policy",
        strlen("dynamic code loading is disabled by policy")) == 0;
    /* Exercise the user-facing entry points, including paths that must not
     * invoke a reader or touch a file while policy is disabled. */
    {
      lnc_value call[4], out[3], reader, loadfile, dofile, require, pkg, preload;
      policy_reader_calls = 0;
      reader = lnc_newcclosure(S1, policy_reader, 0);
      call[0] = lnc_getglobal(S1, "load"); call[1] = reader;
      (void)lnc_call(S1, call, 1, 2);
      ok = ok && call[0].tag == LNC_TNIL && is_policy_error(call[1]) && policy_reader_calls == 0;
      if (call[0].tag == LNC_TNIL && is_policy_error(call[1]) && policy_reader_calls == 0) checkbits |= 1;
      {
        static const char binary[] = "\033Lua\x54\0";
        call[0] = lnc_getglobal(S1, "load");
        call[1] = lnc_newstr(S1, binary, sizeof binary - 1);
        (void)lnc_call(S1, call, 1, 2);
        ok = ok && call[0].tag == LNC_TNIL && is_policy_error(call[1]);
        if (call[0].tag == LNC_TNIL && is_policy_error(call[1])) checkbits |= 2;
      }
      loadfile = lnc_getglobal(S1, "loadfile");
      call[0] = loadfile; call[1] = lnc_newstr_c(S1, "/tmp/luanc-policy-no-file");
      (void)lnc_call(S1, call, 1, 2);
      ok = ok && call[0].tag == LNC_TNIL && is_policy_error(call[1]);
      if (call[0].tag == LNC_TNIL && is_policy_error(call[1])) checkbits |= 4;
      dofile = lnc_getglobal(S1, "dofile");
      call[0] = lnc_getglobal(S1, "pcall"); call[1] = dofile;
      call[2] = lnc_newstr_c(S1, "/tmp/luanc-policy-no-file");
      (void)lnc_pcall(S1, call + 1, 2, out, 2);
      ok = ok && out[0].tag == LNC_TBOOL && !out[0].u.b && is_policy_error(out[1]);
      if (out[0].tag == LNC_TBOOL && !out[0].u.b && is_policy_error(out[1])) checkbits |= 8;
      pkg = lnc_getglobal(S1, "package"); preload = lnc_getfield(S1, pkg, lnc_newstr_c(S1, "preload"));
      lnc_setfield(S1, preload, lnc_newstr_c(S1, "policy_static"), lnc_newcclosure(S1, policy_module, 0));
      require = lnc_getglobal(S1, "require"); call[0] = require;
      call[1] = lnc_newstr_c(S1, "policy_static");
      (void)lnc_call(S1, call, 1, 1);
      ok = ok && call[0].tag == LNC_TBOOL && call[0].u.b;
      if (call[0].tag == LNC_TBOOL && call[0].u.b) checkbits |= 16;
    }
    S2->load_policy = 99;
    loaded = lnc_load_dynamic(S2, src, name, lnc_tablev(S2->globals), &err);
    ok = ok && loaded.tag == LNC_TNIL && err.tag == LNC_TSTR &&
      strstr(((lnc_str *)err.u.gc)->data, "invalid dynamic code loading policy") != NULL;
    if (loaded.tag == LNC_TNIL && err.tag == LNC_TSTR && strstr(((lnc_str *)err.u.gc)->data, "invalid dynamic code loading policy")) checkbits |= 32;
    lnc_closestate(S1); lnc_closestate(S2);
    printf("%s per-state load policy bits=%d\n", ok ? "OK" : "FAIL", checkbits);
    return ok ? 0 : 1;
  }
  if (argc >= 2 && strcmp(argv[1], "--ir-eval") == 0) {
    size_t nbytes = 0;
    unsigned char *program = argc > 2 ? read_all(argv[2], &nbytes) : NULL;
    lnc_state *S1 = lnc_newstate(), *S2 = lnc_newstate();
    lnc_value env1 = lnc_newtable(S1), env2 = lnc_newtable(S2);
    lnc_value out1[2], out2[2], err = lnc_nilv(), key;
    lnc_value fn1, fn2, call1[2], call2[2];
    int n1 = 0, n2 = 0;
    int ok = program && argc >= 9;
    int64_t v1 = argc > 3 ? strtoll(argv[3], NULL, 0) : 2;
    int64_t v2 = argc > 4 ? strtoll(argv[4], NULL, 0) : 5;
    int64_t want1 = argc > 5 ? strtoll(argv[5], NULL, 0) : 9;
    int64_t want2 = argc > 6 ? strtoll(argv[6], NULL, 0) : 7;
    int64_t wantdiv = argc > 7 ? strtoll(argv[7], NULL, 0) : -3074457345618258603LL;
    size_t first_ins = argc > 8 ? (size_t)strtoull(argv[8], NULL, 0) : 16;
    size_t table_first = argc > 11 ? (size_t)strtoull(argv[11], NULL, 0) : 0;
    size_t call_first = argc > 13 ? (size_t)strtoull(argv[13], NULL, 0) : 0;
    lnc_pushroot(S1, env1);
    lnc_pushroot(S2, env2);
    lnc_setfield(S1, env1, lnc_newstr_c(S1, "VALUE"), lnc_intv(v1));
    lnc_setfield(S2, env2, lnc_newstr_c(S2, "VALUE"), lnc_intv(v2));
    if (ok) {
      fn1 = lnc_ir_new_closure(S1, program, nbytes, env1, &err);
      fn2 = lnc_ir_new_closure(S2, program, nbytes, env2, &err);
      if (fn1.tag == LNC_TFUNC) lnc_pushroot(S1, fn1);
      if (fn2.tag == LNC_TFUNC) lnc_pushroot(S2, fn2);
      call1[0] = fn1; call2[0] = fn2;
      if (fn1.tag != LNC_TFUNC || fn2.tag != LNC_TFUNC ||
          lnc_call(S1, call1, 0, 2) != 2 || lnc_call(S2, call2, 0, 2) != 2) ok = 0;
      out1[0] = call1[0]; out1[1] = call1[1];
      out2[0] = call2[0]; out2[1] = call2[1];
      int r1 = lnc_ir_eval_subset(S1, program, nbytes, env1, out1, 2, &n1, &err, 10000);
      int r2 = lnc_ir_eval_subset(S2, program, nbytes, env2, out2, 2, &n2, &err, 10000);
      key = lnc_newstr_c(S1, "ANSWER");
      ok = r1 == 1 && r2 == 1 && n1 == 2 && n2 == 2 &&
        out1[0].tag == LNC_TINT && out1[0].u.i == want1 &&
        out2[0].tag == LNC_TINT && out2[0].u.i == want2 &&
        out1[1].tag == LNC_TINT && out1[1].u.i == wantdiv &&
        out2[1].tag == LNC_TINT && out2[1].u.i == wantdiv &&
        lnc_getfield(S1, env1, key).u.i == v1 + 1 &&
        lnc_getfield(S2, env2, lnc_newstr_c(S2, "ANSWER")).u.i == v2 + 1;
      /* Repeated calls use the closure-owned immutable IR and captured env. */
      call1[0] = fn1; call2[0] = fn2;
      if (lnc_call(S1, call1, 0, 2) != 2 || lnc_call(S2, call2, 0, 2) != 2 ||
          call1[0].tag != LNC_TINT || call1[0].u.i != want1 ||
          call2[0].tag != LNC_TINT || call2[0].u.i != want2) ok = 0;
      call1[0] = fn1;
      if (lnc_call(S1, call1, 0, 0) != 0) ok = 0;
      /* Whole-program validation rejects bad opcodes, registers, constants,
       * and both serialized branch targets before executing anything. */
      if (first_ins < nbytes) {
        unsigned char *bad = (unsigned char *)malloc(nbytes);
        if (!bad) ok = 0;
        else {
          lnc_value baderr = lnc_nilv(); int badn = 0;
          memcpy(bad, program, nbytes); bad[first_ins] = 255;
          if (lnc_ir_eval_subset(S1, bad, nbytes, env1, out1, 2, &badn, &baderr, 100) != -1 || baderr.tag != LNC_TSTR) ok = 0;
          baderr = lnc_nilv();
          if (lnc_ir_new_closure(S1, bad, nbytes, env1, &baderr).tag != LNC_TNIL || baderr.tag != LNC_TSTR) ok = 0;
          memcpy(bad, program, nbytes); bad[first_ins + 1] = 255;
          baderr = lnc_nilv();
          if (lnc_ir_eval_subset(S1, bad, nbytes, env1, out1, 2, &badn, &baderr, 100) != -1 || baderr.tag != LNC_TSTR) ok = 0;
          memcpy(bad, program, nbytes); bad[first_ins + 7] = 255; bad[first_ins + 8] = 255;
          baderr = lnc_nilv();
          if (lnc_ir_eval_subset(S1, bad, nbytes, env1, out1, 2, &badn, &baderr, 100) != -1 || baderr.tag != LNC_TSTR) ok = 0;
          {
            size_t at;
            int saw_conditional = 0;
            for (at = first_ins; at + 9 <= nbytes; at += 9) {
              unsigned op = bad[at];
              if (op == LNC_IR_JMP) {
                memcpy(bad, program, nbytes); bad[at + 7] = 255; bad[at + 8] = 255;
                baderr = lnc_nilv();
                if (lnc_ir_eval_subset(S1, bad, nbytes, env1, out1, 2, &badn, &baderr, 100) != -1 || baderr.tag != LNC_TSTR) ok = 0;
              } else if (op == LNC_IR_JMPIF || op == LNC_IR_JMPIFNOT) {
                memcpy(bad, program, nbytes); bad[at + 5] = 255; bad[at + 6] = 255;
                baderr = lnc_nilv();
                if (lnc_ir_eval_subset(S1, bad, nbytes, env1, out1, 2, &badn, &baderr, 100) != -1 || baderr.tag != LNC_TSTR) ok = 0;
                memcpy(bad, program, nbytes); bad[at + 7] = 255; bad[at + 8] = 255;
                baderr = lnc_nilv();
                if (lnc_ir_eval_subset(S1, bad, nbytes, env1, out1, 2, &badn, &baderr, 100) != -1 || baderr.tag != LNC_TSTR) ok = 0;
                saw_conditional = 1;
              }
            }
            if (!saw_conditional) ok = 0;
          }
          baderr = lnc_nilv();
          if (lnc_ir_eval_subset(S1, program, nbytes, env1, out1, 2, &badn, &baderr, 1) != -1 || baderr.tag != LNC_TSTR) ok = 0;
          free(bad);
        }
      } else ok = 0;
      if (argc > 9) {
        size_t zlen = 0;
        unsigned char *zprog = read_all(argv[9], &zlen);
        if (!zprog) ok = 0;
        else {
          lnc_value zfn = lnc_ir_new_closure(S1, zprog, zlen, env1, &err);
          lnc_value pargs[1], pout[2];
          int pn;
          pargs[0] = zfn;
          pn = lnc_pcall(S1, pargs, 1, pout, 2);
          if (pn != 2 || pout[0].tag != LNC_TBOOL || pout[0].u.b || pout[1].tag != LNC_TSTR) ok = 0;
          call1[0] = fn1;
          if (lnc_call(S1, call1, 0, 2) != 2 || call1[0].tag != LNC_TINT || call1[0].u.i != want1) ok = 0;
          free(zprog);
        }
      }
      if (argc > 11) {
        size_t tlen = 0, at;
        unsigned char *tprog = read_all(argv[10], &tlen);
        lnc_value tfn1, tfn2, tcall[4], terr = lnc_nilv();
        int tn1, tn2, saw_gettable = 0;
        if (!tprog || table_first >= tlen) ok = 0;
        else {
          tfn1 = lnc_ir_new_closure(S1, tprog, tlen, env1, &terr);
          if (tfn1.tag == LNC_TFUNC) lnc_pushroot(S1, tfn1);
          tfn2 = lnc_ir_new_closure(S2, tprog, tlen, env2, &terr);
          if (tfn2.tag == LNC_TFUNC) lnc_pushroot(S2, tfn2);
          tcall[0] = tfn1; tn1 = lnc_call(S1, tcall, 0, 3);
          if (tn1 != 3 || tcall[0].tag != LNC_TINT || tcall[0].u.i != v1 ||
              tcall[1].tag != LNC_TINT || tcall[1].u.i != v1 * 2 ||
              tcall[2].tag != LNC_TINT || tcall[2].u.i != v1 * 3) ok = 0;
          tcall[0] = tfn2; tn2 = lnc_call(S2, tcall, 0, 3);
          if (tn2 != 3 || tcall[0].tag != LNC_TINT || tcall[0].u.i != v2 ||
              tcall[1].tag != LNC_TINT || tcall[1].u.i != v2 * 2 ||
              tcall[2].tag != LNC_TINT || tcall[2].u.i != v2 * 3) ok = 0;
          for (at = table_first; at + 9 <= tlen; at += 9) {
            if (tprog[at] == LNC_IR_GETTABLE) {
              unsigned char *bad = (unsigned char *)malloc(tlen);
              if (!bad) ok = 0;
              else {
                memcpy(bad, tprog, tlen); bad[at + 1] = bad[at + 2] = 0;
                terr = lnc_nilv();
                if (lnc_ir_new_closure(S1, bad, tlen, env1, &terr).tag != LNC_TNIL || terr.tag != LNC_TSTR) ok = 0;
                free(bad);
              }
              saw_gettable = 1; break;
            }
          }
          if (!saw_gettable || lnc_getfield(S1, env1, lnc_newstr_c(S1, "SIDE")).tag != LNC_TNIL) ok = 0;
          if (tfn1.tag == LNC_TFUNC) lnc_poproot(S1);
          if (tfn2.tag == LNC_TFUNC) lnc_poproot(S2);
        }
        free(tprog);
      }
      if (argc > 13) {
        size_t clen = 0, at;
        unsigned char *cprog = read_all(argv[12], &clen);
        lnc_value cfn1, cfn2, ccall[4], cerr = lnc_nilv();
        int cn1, cn2, saw_call = 0;
        if (!cprog || call_first >= clen) ok = 0;
        else {
          /* C API temporaries are not implicitly rooted. Keep both keys and
           * callback closures alive across setfield's possible allocation. */
          lnc_value key1 = lnc_newstr_c(S1, "game_add"), key2 = lnc_newstr_c(S2, "game_add");
          lnc_value api1, api2;
          lnc_pushroot(S1, key1); lnc_pushroot(S2, key2);
          api1 = lnc_newcclosure(S1, fixed_game_add, 0);
          api2 = lnc_newcclosure(S2, fixed_game_add, 0);
          lnc_pushroot(S1, api1); lnc_pushroot(S2, api2);
          lnc_setfield(S1, env1, key1, api1); lnc_setfield(S2, env2, key2, api2);
          lnc_poproot(S1); lnc_poproot(S2);
          lnc_poproot(S1); lnc_poproot(S2);
          fixed_call_count = 0;
          cfn1 = lnc_ir_new_closure(S1, cprog, clen, env1, &cerr);
          if (cfn1.tag == LNC_TFUNC) lnc_pushroot(S1, cfn1);
          cfn2 = lnc_ir_new_closure(S2, cprog, clen, env2, &cerr);
          if (cfn2.tag == LNC_TFUNC) lnc_pushroot(S2, cfn2);
          ccall[0] = cfn1; cn1 = lnc_call(S1, ccall, 0, 1);
          if (cn1 != 1 || ccall[0].tag != LNC_TINT || ccall[0].u.i != v1 + 4) ok = 0;
          ccall[0] = cfn2; cn2 = lnc_call(S2, ccall, 0, 1);
          if (cn2 != 1 || ccall[0].tag != LNC_TINT || ccall[0].u.i != v2 + 4 || fixed_call_count != 2) ok = 0;
          for (at = call_first; at + 9 <= clen; at += 9) {
            if (cprog[at] == LNC_IR_CALL) {
              unsigned char *bad = (unsigned char *)malloc(clen);
              if (!bad) ok = 0;
              else {
                memcpy(bad, cprog, clen); bad[at + 1] = bad[at + 2] = 0;
                cerr = lnc_nilv();
                if (lnc_ir_new_closure(S1, bad, clen, env1, &cerr).tag != LNC_TNIL || cerr.tag != LNC_TSTR || fixed_call_count != 2) ok = 0;
                memcpy(bad, cprog, clen); bad[at + 3] = 17; bad[at + 4] = 0;
                cerr = lnc_nilv();
                if (lnc_ir_new_closure(S1, bad, clen, env1, &cerr).tag != LNC_TNIL || cerr.tag != LNC_TSTR || fixed_call_count != 2) ok = 0;
                memcpy(bad, cprog, clen); bad[at + 5] = 9; bad[at + 6] = 0;
                cerr = lnc_nilv();
                if (lnc_ir_new_closure(S1, bad, clen, env1, &cerr).tag != LNC_TNIL || cerr.tag != LNC_TSTR || fixed_call_count != 2) ok = 0;
                free(bad);
              }
              saw_call = 1; break;
            }
          }
          if (!saw_call) ok = 0;
          if (cfn1.tag == LNC_TFUNC) lnc_poproot(S1);
          if (cfn2.tag == LNC_TFUNC) lnc_poproot(S2);
        }
        free(cprog);
      }
      {
        /* LNCIR1 RETURNVARARGS: return one fixed prefix followed by every
         * incoming argument. The call's input/output window overlaps, so
         * this also checks the runtime uses overlap-safe movement. */
        static const unsigned char vararg_program[] = {
          'L','N','C','I','R','1',0,0, 2,0, 1,0, 2,0,0,0,
          2, 9,0,0,0,0,0,0,0,
          LNC_IR_LOADK, 1,0, 0,0, 0,0, 0,0,
          LNC_IR_RETURNVARARGS, 1,0, 1,0, 0,0, 0,0
        };
        lnc_value vf1 = lnc_ir_new_closure(S1, vararg_program, sizeof vararg_program, env1, &err);
        lnc_value vf2;
        lnc_value vc1[5], vc2[5];
        if (vf1.tag == LNC_TFUNC) lnc_pushroot(S1, vf1);
        vf2 = lnc_ir_new_closure(S2, vararg_program, sizeof vararg_program, env2, &err);
        if (vf2.tag == LNC_TFUNC) lnc_pushroot(S2, vf2);
        vc1[0] = vf1; vc1[1] = lnc_intv(11); vc1[2] = lnc_nilv(); vc1[3] = lnc_intv(33);
        vc2[0] = vf2; vc2[1] = lnc_intv(7); vc2[2] = lnc_nilv(); vc2[3] = lnc_boolv(0);
        if (vf1.tag != LNC_TFUNC || vf2.tag != LNC_TFUNC ||
            lnc_call(S1, vc1, 3, 4) != 4 || lnc_call(S2, vc2, 3, 4) != 4 ||
            vc1[0].tag != LNC_TINT || vc1[0].u.i != 9 ||
            vc1[1].tag != LNC_TINT || vc1[1].u.i != 11 ||
            vc1[2].tag != LNC_TNIL || vc1[3].tag != LNC_TINT || vc1[3].u.i != 33 ||
            vc2[0].tag != LNC_TINT || vc2[0].u.i != 9 ||
            vc2[1].tag != LNC_TINT || vc2[1].u.i != 7 ||
            vc2[2].tag != LNC_TNIL || vc2[3].tag != LNC_TBOOL || vc2[3].u.b) ok = 0;
        vc1[0] = vf1; vc1[1] = lnc_intv(-2);
        if (lnc_call(S1, vc1, 1, 4) != 4 || vc1[0].tag != LNC_TINT || vc1[0].u.i != 9 ||
            vc1[1].tag != LNC_TINT || vc1[1].u.i != -2 || vc1[2].tag != LNC_TNIL ||
            vc1[3].tag != LNC_TNIL) ok = 0;
        if (vf1.tag == LNC_TFUNC) lnc_poproot(S1);
        if (vf2.tag == LNC_TFUNC) lnc_poproot(S2);
      }
    }
    if (ok) puts("OK LNCIR1 runtime interpreter");
    else fprintf(stderr, "FAIL LNCIR1 runtime interpreter: %s\n",
      err.tag == LNC_TSTR ? ((lnc_str *)err.u.gc)->data : "invalid result");
    free(program); lnc_closestate(S1); lnc_closestate(S2);
    return ok ? 0 : 1;
  }
  if (argc < 3) { fprintf(stderr, "usage: harness <blob> <expect> [args...]\n"); return 2; }
  blob = read_all(argv[1], &len);
  if (!blob) { fprintf(stderr, "cannot read %s\n", argv[1]); return 2; }

  if (strcmp(argv[2], "--reject") == 0) {
    lnc_dynmod *prog;
    S = lnc_newstate();
    lnc_openlibs(S);
    prog = lnc_jit_install(S, blob, len, 1, errbuf, sizeof errbuf);
    if (prog) printf("LOADED\n");
    else printf("REJECTED %s\n", errbuf);
    lnc_closestate(S);
    free(blob);
    return prog ? 1 : 0;
  }

  if (strcmp(argv[2], "--states") == 0) {
    lnc_state *S1 = lnc_newstate(), *S2 = lnc_newstate();
    lnc_dynmod *p1, *p2;
    lnc_value fn, base[2];
    long long g1, g2, g2b;
    lnc_openlibs(S1); lnc_openlibs(S2);
    p1 = lnc_jit_install(S1, blob, len, 1, errbuf, sizeof errbuf);
    p2 = lnc_jit_install(S2, blob, len, 1, errbuf, sizeof errbuf);
    if (!p1 || !p2) { printf("FAIL install\n"); return 1; }
    lnc_setglobal(S1, "XX", lnc_intv(7));
    lnc_setglobal(S2, "XX", lnc_intv(8));
    fn = lnc_jit_open_prog(S1, p1, lnc_tablev(S1->globals));
    base[0] = fn; lnc_call(S1, base, 0, 1); g1 = result_int(base[0]);
    fn = lnc_jit_open_prog(S2, p2, lnc_tablev(S2->globals));
    base[0] = fn; lnc_call(S2, base, 0, 1); g2 = result_int(base[0]);
    lnc_closestate(S1);
    /* S2 must stay usable after S1 closes. */
    fn = lnc_jit_open_prog(S2, p2, lnc_tablev(S2->globals));
    base[0] = fn; lnc_call(S2, base, 0, 1); g2b = result_int(base[0]);
    lnc_closestate(S2);
    if (g1 == 8 && g2 == 9 && g2b == 9) printf("OK states %lld %lld %lld\n", g1, g2, g2b);
    else { printf("FAIL states %lld %lld %lld\n", g1, g2, g2b); free(blob); return 1; }
    free(blob);
    return 0;
  }

  if (strcmp(argv[2], "--lifecycle") == 0) {
    lnc_dynmod *prog;
    lnc_value env, base[2];
    long long sum = 0;
    int i;
    S = lnc_newstate();
    lnc_openlibs(S);
    prog = lnc_jit_install(S, blob, len, 1, errbuf, sizeof errbuf);
    if (!prog) { printf("FAIL install %s\n", errbuf); return 1; }
    env = lnc_tablev(S->globals);
    for (i = 1; i <= 200; i++) {
      lnc_value fn;
      prog = lnc_jit_find_prog(S, 1, 1);
      if (!prog) {
        prog = lnc_jit_install(S, blob, len, 1, errbuf, sizeof errbuf);
        if (!prog) { printf("FAIL reinstall %s\n", errbuf); return 1; }
      }
      fn = lnc_jit_open_prog(S, prog, env);
      if (fn.tag != LNC_TFUNC) { printf("FAIL open\n"); return 1; }
      base[0] = fn;
      base[1] = lnc_intv(i);
      lnc_call(S, base, 1, 1);
      sum += result_int(base[0]);
      base[0] = lnc_nilv();
      if (i % 10 == 0) lnc_fullgc(S);
    }
    lnc_fullgc(S);
    lnc_closestate(S);
    printf("OK lifecycle %lld\n", sum);
    free(blob);
    return 0;
  }

  S = lnc_newstate();
  lnc_openlibs(S);
  {
    lnc_dynmod *prog = lnc_jit_install(S, blob, len, 1, errbuf, sizeof errbuf);
    lnc_value fn, base[10];
    int nargs = argc - 3, i, n;
    long long expect, got;
    if (!prog) { printf("install failed: %s\n", errbuf); return 3; }
    lnc_setglobal(S, "XX", lnc_intv(7));
    fn = lnc_jit_open_prog(S, prog, lnc_tablev(S->globals));
    if (fn.tag != LNC_TFUNC) { printf("open failed tag=%d\n", fn.tag); return 4; }
    /* Keep the entry closure reachable across C-side setup; lnc_call roots
     * its own argument window, but arbitrary C locals are not GC roots. */
    lnc_pushroot(S, fn);
    base[0] = fn;
    for (i = 0; i < nargs && i < 9; i++) base[i + 1] = lnc_intv(strtoll(argv[3 + i], NULL, 0));
    n = lnc_call(S, base, nargs, 1);
    got = result_int(base[0]);
    expect = strtoll(argv[2], NULL, 0);
    printf("%s got=%lld tag=%d n=%d expect=%lld\n",
      (n >= 1 && got == expect) ? "OK" : "FAIL", got, base[0].tag, n, expect);
    lnc_poproot(S);
    lnc_closestate(S);
    free(blob);
    return (n >= 1 && got == expect) ? 0 : 1;
  }
}
