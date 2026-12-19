/* LuaNC native standard library (subset).
 *
 * Implemented: base functions, string (len, sub, upper, lower, rep, byte,
 * char, format, reverse), table (insert, remove, concat, unpack, pack,
 * sort), math, os (clock, time, getenv, exit) and io.write.
 * Not implemented yet (see docs/limitations.md): pattern matching,
 * coroutines, utf8, debug, file handles, load/require.
 */
#include "luanc_rt.h"
#include "luanc_pattern.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include <time.h>

static int lnc_ret1(lnc_value *out, int outcap, lnc_value v) {
  if (outcap < 1) return 0;
  out[0] = v;
  return 1;
}

static lnc_value lnc_arg(lnc_value *args, int nargs, int i) {
  return i <= nargs ? args[i - 1] : lnc_nilv();
}

static lnc_table *lnc_checktable(lnc_state *S, lnc_value *args, int nargs, int i) {
  lnc_table *t = lnc_as_table(lnc_arg(args, nargs, i));
  if (!t) lnc_runtime_error(S, "bad argument #%d (table expected, got %s)", i, lnc_typename(lnc_arg(args, nargs, i)));
  return t;
}

static lnc_str *lnc_checkstr(lnc_state *S, lnc_value *args, int nargs, int i) {
  lnc_value v = lnc_arg(args, nargs, i);
  if (v.tag != LNC_TSTR) lnc_runtime_error(S, "bad argument #%d (string expected, got %s)", i, lnc_typename(v));
  return (lnc_str *)v.u.gc;
}

static int64_t lnc_checkint(lnc_state *S, lnc_value *args, int nargs, int i) {
  lnc_value v = lnc_arg(args, nargs, i);
  lnc_value n;
  int64_t r;
  if ((v.tag == LNC_TINT || v.tag == LNC_TNUM || v.tag == LNC_TSTR) && lnc_tonumber(v, &n)) {
    if (n.tag == LNC_TINT) return n.u.i;
    {
      double d = n.u.n;
      if (d >= -9223372036854775808.0 && d < 9223372036854775808.0) {
        r = (int64_t)d;
        if ((double)r == d) return r;
      }
    }
  }
  lnc_runtime_error(S, "bad argument #%d (number has no integer representation)", i);
  return 0;
}

static double lnc_checknum(lnc_state *S, lnc_value *args, int nargs, int i) {
  lnc_value v = lnc_arg(args, nargs, i);
  if (v.tag == LNC_TINT) return (double)v.u.i;
  if (v.tag == LNC_TNUM) return v.u.n;
  if (v.tag == LNC_TSTR) {
    lnc_value n;
    if (lnc_tonumber(v, &n)) return n.tag == LNC_TINT ? (double)n.u.i : n.u.n;
  }
  lnc_runtime_error(S, "bad argument #%d (number expected, got %s)", i, lnc_typename(v));
  return 0;
}

/* ---------------- base library ---------------- */

static int lib_print(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  int i;
  (void)out; (void)outcap;
  for (i = 0; i < nargs; i++) {
    lnc_value s = lnc_tostring(S, args[i]);
    if (i > 0) fputc('\t', stdout);
    fwrite(((lnc_str *)s.u.gc)->data, 1, ((lnc_str *)s.u.gc)->len, stdout);
  }
  fputc('\n', stdout);
  return 0;
}

static int lib_type(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  (void)S;
  return lnc_ret1(out, outcap, lnc_newstr_c(S, lnc_typename(lnc_arg(args, nargs, 1))));
}

static int lib_tostring(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  return lnc_ret1(out, outcap, lnc_tostring(S, lnc_arg(args, nargs, 1)));
}

static int lib_tonumber(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value v = lnc_arg(args, nargs, 1);
  lnc_value base = lnc_arg(args, nargs, 2);
  if (base.tag == LNC_TNIL) {
    lnc_value n;
    if (lnc_tonumber(v, &n)) return lnc_ret1(out, outcap, n);
    return lnc_ret1(out, outcap, lnc_nilv());
  } else {
    int b = (int)lnc_checkint(S, args, nargs, 2);
    const char *s;
    size_t len;
    int neg = 0;
    int64_t acc = 0;
    size_t i = 0;
    if (b < 2 || b > 36) lnc_runtime_error(S, "bad argument #2 to 'tonumber' (base out of range)");
    if (v.tag != LNC_TSTR) {
      lnc_runtime_error(S, "bad argument #1 to 'tonumber' (string expected, got %s)", lnc_typename(v));
    }
    s = ((lnc_str *)v.u.gc)->data;
    len = ((lnc_str *)v.u.gc)->len;
    while (i < len && (s[i] == ' ' || s[i] == '\t' || s[i] == '\n' || s[i] == '\r')) i++;
    if (i < len && (s[i] == '-' || s[i] == '+')) { neg = s[i] == '-'; i++; }
    while (i < len && s[i] != ' ') {
      int d;
      char c = s[i];
      if (c >= '0' && c <= '9') d = c - '0';
      else if (c >= 'a' && c <= 'z') d = c - 'a' + 10;
      else if (c >= 'A' && c <= 'Z') d = c - 'A' + 10;
      else return lnc_ret1(out, outcap, lnc_nilv());
      if (d >= b) return lnc_ret1(out, outcap, lnc_nilv());
      acc = (int64_t)((uint64_t)acc * (uint64_t)b + (uint64_t)d);
      i++;
    }
    while (i < len && (s[i] == ' ' || s[i] == '\t' || s[i] == '\n' || s[i] == '\r')) i++;
    if (i != len) return lnc_ret1(out, outcap, lnc_nilv());
    return lnc_ret1(out, outcap, lnc_intv(neg ? (int64_t)(0u - (uint64_t)acc) : acc));
  }
}

static int lib_next(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value t = lnc_arg(args, nargs, 1);
  lnc_value k = lnc_arg(args, nargs, 2);
  lnc_value key;
  if (t.tag != LNC_TTABLE) lnc_runtime_error(S, "bad argument #1 to 'next' (table expected, got %s)", lnc_typename(t));
  key = lnc_next(S, t, k);
  if (key.tag == LNC_TNIL) return 0;
  if (outcap >= 1) out[0] = key;
  if (outcap >= 2) out[1] = lnc_rawget(S, t, key);
  return outcap < 2 ? outcap : 2;
}

static int lib_pairs(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value t = lnc_arg(args, nargs, 1);
  lnc_value mm = lnc_metamethod(S, t, "__pairs");
  if (mm.tag != LNC_TNIL) {
    lnc_value base[2];
    base[0] = mm; base[1] = t;
    lnc_call(S, base, 1, 3);
    if (outcap >= 1) out[0] = base[0];
    if (outcap >= 2) out[1] = base[1];
    if (outcap >= 3) out[2] = base[2];
    return outcap < 3 ? outcap : 3;
  }
  if (outcap >= 1) out[0] = lnc_getglobal(S, "next");
  if (outcap >= 2) out[1] = t;
  if (outcap >= 3) out[2] = lnc_nilv();
  return outcap < 3 ? outcap : 3;
}

static int lib_ipairsaux(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value t = lnc_arg(args, nargs, 1);
  int64_t i = 0;
  lnc_value n;
  if (lnc_arg(args, nargs, 2).tag != LNC_TNIL) i = lnc_checkint(S, args, nargs, 2);
  i++;
  if (t.tag == LNC_TTABLE) {
    n = lnc_rawget(S, t, lnc_intv(i));
  } else {
    n = lnc_gettable(S, t, lnc_intv(i));
  }
  if (n.tag == LNC_TNIL) return 0;
  if (outcap >= 1) out[0] = lnc_intv(i);
  if (outcap >= 2) out[1] = n;
  return outcap < 2 ? outcap : 2;
}

static int lib_ipairs(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value t = lnc_arg(args, nargs, 1);
  if (outcap >= 1) out[0] = lnc_newcclosure(S, lib_ipairsaux, 0);
  if (outcap >= 2) out[1] = t;
  if (outcap >= 3) out[2] = lnc_intv(0);
  return outcap < 3 ? outcap : 3;
}

static int lib_assert(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  int i;
  if (!lnc_truthy(lnc_arg(args, nargs, 1))) {
    lnc_value msg = lnc_arg(args, nargs, 2);
    if (msg.tag == LNC_TNIL) msg = lnc_newstr_c(S, "assertion failed!");
    lnc_error(S, msg);
  }
  for (i = 1; i <= nargs && i <= outcap; i++) out[i - 1] = args[i - 1];
  return nargs < outcap ? nargs : outcap;
}

static int lib_error(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value msg = lnc_arg(args, nargs, 1);
  (void)out; (void)outcap;
  lnc_error(S, msg);
  return 0;
}

static int lib_pcall(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  return lnc_pcall(S, args, nargs, out, outcap);
}

static int lib_xpcall(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  return lnc_xpcall(S, args, nargs, out, outcap);
}

static int lib_select(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value first = lnc_arg(args, nargs, 1);
  if (first.tag == LNC_TSTR && ((lnc_str *)first.u.gc)->len == 1 && ((lnc_str *)first.u.gc)->data[0] == '#') {
    return lnc_ret1(out, outcap, lnc_intv(nargs - 1));
  } else {
    int64_t n = lnc_checkint(S, args, nargs, 1);
    int64_t avail = nargs - 1;
    int64_t i;
    if (n < 0) n = avail + n + 1;
    if (n < 1) lnc_runtime_error(S, "bad argument #1 to 'select' (index out of range)");
    if (n > avail) return 0;
    for (i = n; i <= avail && (i - n) < outcap; i++) out[i - n] = args[i];
    return (int)(avail - n + 1) < outcap ? (int)(avail - n + 1) : outcap;
  }
}

static int lib_rawget(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  return lnc_ret1(out, outcap, lnc_rawget(S, lnc_arg(args, nargs, 1), lnc_arg(args, nargs, 2)));
}

static int lib_rawset(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value t = lnc_arg(args, nargs, 1);
  lnc_rawset(S, t, lnc_arg(args, nargs, 2), lnc_arg(args, nargs, 3));
  return lnc_ret1(out, outcap, t);
}

static int lib_rawequal(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value a = lnc_arg(args, nargs, 1), b = lnc_arg(args, nargs, 2);
  int eq;
  if (a.tag != b.tag) {
    if ((a.tag == LNC_TINT && b.tag == LNC_TNUM) || (a.tag == LNC_TNUM && b.tag == LNC_TINT)) {
      lnc_value n;
      int64_t i;
      eq = lnc_tonumber(a, &n) && n.tag == LNC_TINT && lnc_tonumber(b, &n) && n.tag == LNC_TINT && n.u.i == n.u.i;
      (void)i;
    } else eq = 0;
  } else if (a.tag == LNC_TNIL) eq = 1;
  else if (a.tag == LNC_TBOOL) eq = a.u.b == b.u.b;
  else if (a.tag == LNC_TINT) eq = a.u.i == b.u.i;
  else if (a.tag == LNC_TNUM) eq = a.u.n == b.u.n;
  else if (a.tag == LNC_TSTR) {
    lnc_str *x = (lnc_str *)a.u.gc, *y = (lnc_str *)b.u.gc;
    eq = x->len == y->len && memcmp(x->data, y->data, x->len) == 0;
  } else eq = a.u.gc == b.u.gc;
  return lnc_ret1(out, outcap, lnc_boolv(eq));
}

static int lib_rawlen(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value v = lnc_arg(args, nargs, 1);
  if (v.tag == LNC_TSTR) return lnc_ret1(out, outcap, lnc_intv((int64_t)((lnc_str *)v.u.gc)->len));
  return lnc_ret1(out, outcap, lnc_intv(lnc_rawlen(S, v)));
}

static lnc_value lnc_getfield_c(lnc_state *S, lnc_table *t, const char *name) {
  lnc_value k;
  lnc_pushroot(S, lnc_tablev(t));
  k = lnc_newstr_c(S, name);
  {
    lnc_value v = lnc_rawget(S, lnc_tablev(t), k);
    lnc_poproot(S);
    return v;
  }
}

static int lib_setmetatable(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value t = lnc_arg(args, nargs, 1);
  lnc_value mt = lnc_arg(args, nargs, 2);
  if (t.tag != LNC_TTABLE) lnc_runtime_error(S, "bad argument #1 to 'setmetatable' (table expected, got %s)", lnc_typename(t));
  if (mt.tag != LNC_TNIL && mt.tag != LNC_TTABLE) {
    lnc_runtime_error(S, "bad argument #2 to 'setmetatable' (nil or table expected, got %s)", lnc_typename(mt));
  }
  if (((lnc_table *)t.u.gc)->metatable) {
    lnc_value cur = lnc_tablev(((lnc_table *)t.u.gc)->metatable);
    lnc_value protected = lnc_getfield_c(S, (lnc_table *)cur.u.gc, "__metatable");
    if (protected.tag != LNC_TNIL) lnc_runtime_error(S, "cannot change a protected metatable");
  }
  ((lnc_table *)t.u.gc)->metatable = mt.tag == LNC_TTABLE ? (lnc_table *)mt.u.gc : NULL;
  return lnc_ret1(out, outcap, t);
}

static int lib_getmetatable(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value v = lnc_arg(args, nargs, 1);
  lnc_table *mt = lnc_getmetatable(S, v);
  if (!mt) return lnc_ret1(out, outcap, lnc_nilv());
  {
    lnc_value protected = lnc_getfield_c(S, mt, "__metatable");
    if (protected.tag != LNC_TNIL) return lnc_ret1(out, outcap, protected);
  }
  return lnc_ret1(out, outcap, lnc_tablev(mt));
}

static int lib_collectgarbage(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  const char *opt = "collect";
  lnc_value o = lnc_arg(args, nargs, 1);
  if (o.tag == LNC_TSTR) opt = ((lnc_str *)o.u.gc)->data;
  if (strcmp(opt, "collect") == 0) {
    lnc_fullgc(S);
    return lnc_ret1(out, outcap, lnc_intv(0));
  } else if (strcmp(opt, "count") == 0) {
    return lnc_ret1(out, outcap, lnc_numv((double)S->bytes / 1024.0));
  } else if (strcmp(opt, "stop") == 0) {
    S->gc_enabled = 0;
    return lnc_ret1(out, outcap, lnc_intv(0));
  } else if (strcmp(opt, "restart") == 0) {
    S->gc_enabled = 1;
    return lnc_ret1(out, outcap, lnc_intv(0));
  } else if (strcmp(opt, "step") == 0) {
    lnc_fullgc(S);
    return lnc_ret1(out, outcap, lnc_boolv(1));
  }
  return lnc_ret1(out, outcap, lnc_intv(0));
}

/* ---------------- string library ---------------- */

static int lib_str_len(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  return lnc_ret1(out, outcap, lnc_intv((int64_t)lnc_checkstr(S, args, nargs, 1)->len));
}

static int lib_str_sub(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_str *s = lnc_checkstr(S, args, nargs, 1);
  int64_t i = lnc_checkint(S, args, nargs, 2);
  int64_t j = (nargs >= 3 && lnc_arg(args, nargs, 3).tag != LNC_TNIL) ? lnc_checkint(S, args, nargs, 3) : -1;
  int64_t len = (int64_t)s->len;
  if (i < 0) i = len + i + 1;
  if (j < 0) j = len + j + 1;
  if (i < 1) i = 1;
  if (j > len) j = len;
  if (i > j) return lnc_ret1(out, outcap, lnc_newstr(S, "", 0));
  return lnc_ret1(out, outcap, lnc_newstr(S, s->data + i - 1, (size_t)(j - i + 1)));
}

static int lib_str_upper(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_str *s = lnc_checkstr(S, args, nargs, 1);
  char *buf = (char *)malloc(s->len);
  size_t i;
  lnc_value r;
  if (!buf) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
  for (i = 0; i < s->len; i++) buf[i] = (char)((s->data[i] >= 'a' && s->data[i] <= 'z') ? s->data[i] - 32 : s->data[i]);
  r = lnc_newstr(S, buf, s->len);
  free(buf);
  return lnc_ret1(out, outcap, r);
}

static int lib_str_lower(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_str *s = lnc_checkstr(S, args, nargs, 1);
  char *buf = (char *)malloc(s->len);
  size_t i;
  lnc_value r;
  if (!buf) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
  for (i = 0; i < s->len; i++) buf[i] = (char)((s->data[i] >= 'A' && s->data[i] <= 'Z') ? s->data[i] + 32 : s->data[i]);
  r = lnc_newstr(S, buf, s->len);
  free(buf);
  return lnc_ret1(out, outcap, r);
}

static int lib_str_rep(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_str *s = lnc_checkstr(S, args, nargs, 1);
  int64_t n = lnc_checkint(S, args, nargs, 2);
  lnc_str *sep = NULL;
  size_t total, pos = 0;
  char *buf;
  lnc_value r;
  int64_t i;
  if (n <= 0) return lnc_ret1(out, outcap, lnc_newstr(S, "", 0));
  if (nargs >= 3 && lnc_arg(args, nargs, 3).tag != LNC_TNIL) sep = lnc_checkstr(S, args, nargs, 3);
  total = (size_t)n * s->len + (size_t)(n - 1) * (sep ? sep->len : 0);
  buf = (char *)malloc(total);
  if (!buf) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
  for (i = 0; i < n; i++) {
    if (i > 0 && sep) { memcpy(buf + pos, sep->data, sep->len); pos += sep->len; }
    memcpy(buf + pos, s->data, s->len);
    pos += s->len;
  }
  r = lnc_newstr(S, buf, total);
  free(buf);
  return lnc_ret1(out, outcap, r);
}

static int lib_str_reverse(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_str *s = lnc_checkstr(S, args, nargs, 1);
  char *buf = (char *)malloc(s->len);
  size_t i;
  lnc_value r;
  if (!buf) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
  for (i = 0; i < s->len; i++) buf[i] = s->data[s->len - 1 - i];
  r = lnc_newstr(S, buf, s->len);
  free(buf);
  return lnc_ret1(out, outcap, r);
}

static int lib_str_byte(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_str *s = lnc_checkstr(S, args, nargs, 1);
  int64_t i = (nargs >= 2 && lnc_arg(args, nargs, 2).tag != LNC_TNIL) ? lnc_checkint(S, args, nargs, 2) : 1;
  int64_t j = (nargs >= 3 && lnc_arg(args, nargs, 3).tag != LNC_TNIL) ? lnc_checkint(S, args, nargs, 3) : i;
  int64_t len = (int64_t)s->len;
  int n = 0;
  if (i < 0) i = len + i + 1;
  if (j < 0) j = len + j + 1;
  if (i < 1) i = 1;
  if (j > len) j = len;
  for (; i <= j && n < outcap; i++, n++) out[n] = lnc_intv((unsigned char)s->data[i - 1]);
  return n;
}

static int lib_str_char(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  char *buf = (char *)malloc((size_t)(nargs > 0 ? nargs : 1));
  int i;
  lnc_value r;
  if (!buf) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
  for (i = 1; i <= nargs; i++) {
    int64_t c = lnc_checkint(S, args, nargs, i);
    if (c < 0 || c > 255) lnc_runtime_error(S, "bad argument #%d to 'char' (value out of range)", i);
    buf[i - 1] = (char)c;
  }
  r = lnc_newstr(S, buf, (size_t)nargs);
  free(buf);
  return lnc_ret1(out, outcap, r);
}

static int lib_str_format(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_str *fmt = lnc_checkstr(S, args, nargs, 1);
  size_t i = 0;
  int argi = 1;
  /* build into a growing buffer */
  size_t cap = fmt->len + 64, len = 0;
  char *buf = (char *)malloc(cap);
  lnc_value result;
  if (!buf) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
#define ENSURE(extra) do { \
    if (len + (extra) > cap) { \
      while (len + (extra) > cap) cap *= 2; \
      buf = (char *)realloc(buf, cap); \
      if (!buf) { fprintf(stderr, "luanc: out of memory\n"); exit(1); } \
    } \
  } while (0)
  while (i < fmt->len) {
    char c = fmt->data[i];
    if (c != '%') { ENSURE(1); buf[len++] = c; i++; continue; }
    i++;
    if (i >= fmt->len) lnc_runtime_error(S, "invalid conversion '%%' to 'format'");
    if (fmt->data[i] == '%') { ENSURE(1); buf[len++] = '%'; i++; continue; }
    /* parse flags/width/precision up to the conversion */
    {
      size_t start = i;
      size_t specstart = i - 1; /* the '%' */
      char spec[32];
      size_t slen;
      char cbuf[128];
      int written = 0;
      while (i < fmt->len && strchr("-+ #0123456789.", fmt->data[i])) i++;
      if (i >= fmt->len) lnc_runtime_error(S, "invalid conversion to 'format'");
      (void)start;
      argi++;
      if (fmt->data[i] == 'd' || fmt->data[i] == 'i' ||
          fmt->data[i] == 'u' || fmt->data[i] == 'o' ||
          fmt->data[i] == 'x' || fmt->data[i] == 'X') {
        char conversion = fmt->data[i];
        char spec2[40];
        int issigned = (conversion == 'd' || conversion == 'i');
        int64_t v = lnc_checkint(S, args, nargs, argi);
        slen = i - specstart + 1;
        if (slen >= sizeof(spec)) lnc_runtime_error(S, "format specifier too long");
        memcpy(spec, fmt->data + specstart, slen);
        spec[slen] = '\0';
        memcpy(spec2, spec, slen - 1);
        spec2[slen - 1] = 'l';
        spec2[slen] = 'l';
        spec2[slen + 1] = conversion;
        spec2[slen + 2] = '\0';
        written = snprintf(cbuf, sizeof(cbuf), spec2,
                           issigned ? (long long)v : (unsigned long long)v);
      } else if (fmt->data[i] == 'c') {
        int64_t v = lnc_checkint(S, args, nargs, argi);
        cbuf[0] = (char)v;
        written = 1;
      } else if (fmt->data[i] == 'f' || fmt->data[i] == 'F' || fmt->data[i] == 'e' ||
                 fmt->data[i] == 'E' || fmt->data[i] == 'g' || fmt->data[i] == 'G') {
        double v = lnc_checknum(S, args, nargs, argi);
        slen = i - specstart + 1;
        if (slen >= sizeof(spec)) lnc_runtime_error(S, "format specifier too long");
        memcpy(spec, fmt->data + specstart, slen);
        spec[slen] = '\0';
        written = snprintf(cbuf, sizeof(cbuf), spec, v);
      } else if (fmt->data[i] == 's' || fmt->data[i] == 'q') {
        lnc_value v = lnc_arg(args, nargs, argi);
        lnc_value sv = lnc_tostring(S, v);
        lnc_str *ss = (lnc_str *)sv.u.gc;
        if (fmt->data[i] == 'q') {
          size_t k;
          ENSURE(ss->len * 4 + 2);
          buf[len++] = '"';
          for (k = 0; k < ss->len; k++) {
            unsigned char ch = (unsigned char)ss->data[k];
            if (ch == '"' || ch == '\\' || ch == '\n') {
              buf[len++] = '\\';
              buf[len++] = (char)ch;
            } else if (ch < 32 || ch == 127) {
              char tmp[10];
              int n2;
              if (!(ss->data[k + 1] >= '0' && ss->data[k + 1] <= '9'))
                n2 = snprintf(tmp, sizeof(tmp), "\\%d", (int)ch);
              else
                n2 = snprintf(tmp, sizeof(tmp), "\\%03d", (int)ch);
              ENSURE((size_t)n2);
              memcpy(buf + len, tmp, (size_t)n2);
              len += (size_t)n2;
            } else {
              buf[len++] = (char)ch;
            }
          }
          buf[len++] = '"';
          i++;
          continue;
        }
        ENSURE(ss->len);
        slen = i - specstart + 1;
        if (slen >= sizeof(spec)) lnc_runtime_error(S, "format specifier too long");
        memcpy(spec, fmt->data + specstart, slen);
        spec[slen] = '\0';
        written = snprintf(cbuf, sizeof(cbuf), spec, ss->data);
        ENSURE((size_t)written);
        memcpy(buf + len, cbuf, (size_t)written);
        len += (size_t)written;
        i++;
        continue;
      } else {
        lnc_runtime_error(S, "invalid conversion '%%%c' to 'format'", fmt->data[i]);
      }
      ENSURE((size_t)written);
      memcpy(buf + len, cbuf, (size_t)written);
      len += (size_t)written;
      i++;
    }
  }
  result = lnc_newstr(S, buf, len);
  free(buf);
  return lnc_ret1(out, outcap, result);
#undef ENSURE
}

/* ---------------- table library ---------------- */

static int lib_tbl_insert(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value t = lnc_arg(args, nargs, 1);
  int64_t len = lnc_rawlen(S, t);
  int64_t pos;
  lnc_value v;
  int64_t i;
  (void)out; (void)outcap;
  if (nargs == 2) { pos = len + 1; v = args[1]; }
  else if (nargs == 3) { pos = lnc_checkint(S, args, nargs, 2); v = args[2]; }
  else { lnc_runtime_error(S, "wrong number of arguments to 'insert'"); return 0; }
  if (pos < 1 || pos > len + 1) lnc_runtime_error(S, "bad argument #2 to 'insert' (position out of bounds)");
  for (i = len; i >= pos; i--) lnc_rawset(S, t, lnc_intv(i + 1), lnc_rawget(S, t, lnc_intv(i)));
  lnc_rawset(S, t, lnc_intv(pos), v);
  return 0;
}

static int lib_tbl_remove(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value t = lnc_arg(args, nargs, 1);
  int64_t len = lnc_rawlen(S, t);
  int64_t pos = (nargs >= 2) ? lnc_checkint(S, args, nargs, 2) : len;
  lnc_value v;
  int64_t i;
  if (pos < 1 || pos > len || len == 0) {
    if (pos == len || len == 0) return lnc_ret1(out, outcap, lnc_nilv());
    lnc_runtime_error(S, "bad argument #2 to 'remove' (position out of bounds)");
  }
  v = lnc_rawget(S, t, lnc_intv(pos));
  for (i = pos; i < len; i++) lnc_rawset(S, t, lnc_intv(i), lnc_rawget(S, t, lnc_intv(i + 1)));
  lnc_rawset(S, t, lnc_intv(len), lnc_nilv());
  return lnc_ret1(out, outcap, v);
}

static int lib_tbl_concat(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value t = lnc_arg(args, nargs, 1);
  lnc_value sepv = lnc_arg(args, nargs, 2);
  const char *sep = "";
  size_t seplen = 0;
  int64_t i = (nargs >= 3 && lnc_arg(args, nargs, 3).tag != LNC_TNIL) ? lnc_checkint(S, args, nargs, 3) : 1;
  int64_t j = (nargs >= 4 && lnc_arg(args, nargs, 4).tag != LNC_TNIL) ? lnc_checkint(S, args, nargs, 4) : lnc_rawlen(S, t);
  size_t cap = 64, len = 0;
  char *buf;
  int64_t k;
  lnc_value r;
  if (t.tag != LNC_TTABLE) lnc_runtime_error(S, "bad argument #1 to 'concat' (table expected, got %s)", lnc_typename(t));
  if (sepv.tag == LNC_TSTR) { sep = ((lnc_str *)sepv.u.gc)->data; seplen = ((lnc_str *)sepv.u.gc)->len; }
  else if (sepv.tag != LNC_TNIL) lnc_runtime_error(S, "bad argument #2 to 'concat' (string expected)");
  buf = (char *)malloc(cap);
  if (!buf) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
  for (k = i; k <= j; k++) {
    lnc_value v = lnc_rawget(S, t, lnc_intv(k));
    lnc_value sv;
    lnc_str *ss;
    if (v.tag != LNC_TSTR && v.tag != LNC_TINT && v.tag != LNC_TNUM) {
      lnc_runtime_error(S, "invalid value (at index %lld) in table for 'concat'", (long long)k);
    }
    sv = (v.tag == LNC_TSTR) ? v : lnc_tostring(S, v);
    ss = (lnc_str *)sv.u.gc;
    while (len + ss->len + seplen + 1 > cap) {
      cap *= 2;
      buf = (char *)realloc(buf, cap);
      if (!buf) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
    }
    if (k > i) { memcpy(buf + len, sep, seplen); len += seplen; }
    memcpy(buf + len, ss->data, ss->len);
    len += ss->len;
  }
  r = lnc_newstr(S, buf, len);
  free(buf);
  return lnc_ret1(out, outcap, r);
}

static int lib_tbl_unpack(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value t = lnc_arg(args, nargs, 1);
  int64_t i = (nargs >= 2 && lnc_arg(args, nargs, 2).tag != LNC_TNIL) ? lnc_checkint(S, args, nargs, 2) : 1;
  int64_t j = (nargs >= 3 && lnc_arg(args, nargs, 3).tag != LNC_TNIL) ? lnc_checkint(S, args, nargs, 3) : lnc_rawlen(S, t);
  int n = 0;
  for (; i <= j && n < outcap; i++, n++) out[n] = lnc_rawget(S, t, lnc_intv(i));
  return n;
}

static int lib_tbl_pack(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value t = lnc_newtable(S);
  int i;
  lnc_pushroot(S, t);
  for (i = 1; i <= nargs; i++) lnc_rawset(S, t, lnc_intv(i), args[i - 1]);
  lnc_rawset(S, t, lnc_newstr_c(S, "n"), lnc_intv(nargs));
  lnc_poproot(S);
  return lnc_ret1(out, outcap, t);
}

static int lnc_sort_lt(lnc_state *S, lnc_value cmpfun, lnc_value a, lnc_value b) {
  if (cmpfun.tag != LNC_TNIL) {
    /* One spare slot for __call insertion. */
    lnc_value base[4];
    base[0] = cmpfun; base[1] = a; base[2] = b;
    lnc_call(S, base, 2, 1);
    return lnc_truthy(base[0]);
  }
  return lnc_lt(S, a, b);
}

static void lnc_sort_sift(lnc_state *S, lnc_value t, int64_t root, int64_t end, lnc_value cmpfun) {
  while (root * 2 + 1 <= end) {
    int64_t child = root * 2 + 1;
    lnc_value rc = lnc_rawget(S, t, lnc_intv(child + 1));
    if (child + 1 <= end &&
        lnc_sort_lt(S, cmpfun, rc, lnc_rawget(S, t, lnc_intv(child + 2)))) {
      child++;
      rc = lnc_rawget(S, t, lnc_intv(child + 1));
    }
    lnc_value rv = lnc_rawget(S, t, lnc_intv(root + 1));
    if (!lnc_sort_lt(S, cmpfun, rv, rc)) return;
    lnc_rawset(S, t, lnc_intv(root + 1), rc);
    lnc_rawset(S, t, lnc_intv(child + 1), rv);
    root = child;
  }
}

static int lib_tbl_sort(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value t = lnc_arg(args, nargs, 1);
  int64_t n = lnc_rawlen(S, t);
  lnc_value cmpfun = lnc_arg(args, nargs, 2);
  int64_t i;
  (void)out; (void)outcap;
  if (t.tag != LNC_TTABLE) lnc_runtime_error(S, "bad argument #1 to 'sort' (table expected, got %s)", lnc_typename(t));
  /* heapsort: O(n log n) worst case, no recursion */
  for (i = n / 2 - 1; i >= 0; i--) lnc_sort_sift(S, t, i, n - 1, cmpfun);
  for (i = n - 1; i > 0; i--) {
    lnc_value a = lnc_rawget(S, t, lnc_intv(1));
    lnc_value b = lnc_rawget(S, t, lnc_intv(i + 1));
    lnc_rawset(S, t, lnc_intv(1), b);
    lnc_rawset(S, t, lnc_intv(i + 1), a);
    lnc_sort_sift(S, t, 0, i - 1, cmpfun);
  }
  return 0;
}

/* ---------------- math library ---------------- */

static int lib_math_floor(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value v = lnc_arg(args, nargs, 1);
  if (v.tag == LNC_TINT) return lnc_ret1(out, outcap, v);
  {
    double d = lnc_checknum(S, args, nargs, 1);
    double f = floor(d);
    if (f >= -9223372036854775808.0 && f < 9223372036854775808.0) return lnc_ret1(out, outcap, lnc_intv((int64_t)f));
    return lnc_ret1(out, outcap, lnc_numv(f));
  }
}

static int lib_math_ceil(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value v = lnc_arg(args, nargs, 1);
  if (v.tag == LNC_TINT) return lnc_ret1(out, outcap, v);
  {
    double d = lnc_checknum(S, args, nargs, 1);
    double f = ceil(d);
    if (f >= -9223372036854775808.0 && f < 9223372036854775808.0) return lnc_ret1(out, outcap, lnc_intv((int64_t)f));
    return lnc_ret1(out, outcap, lnc_numv(f));
  }
}

static int lib_math_abs(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value v = lnc_arg(args, nargs, 1);
  if (v.tag == LNC_TINT) {
    return lnc_ret1(out, outcap, lnc_intv(v.u.i < 0 ? (int64_t)(0u - (uint64_t)v.u.i) : v.u.i));
  }
  return lnc_ret1(out, outcap, lnc_numv(fabs(lnc_checknum(S, args, nargs, 1))));
}

static int lib_math_max(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value m = lnc_arg(args, nargs, 1);
  int i;
  if (nargs < 1) lnc_runtime_error(S, "bad argument #1 to 'max' (number expected, got no value)");
  for (i = 2; i <= nargs; i++) {
    if (lnc_lt(S, m, args[i - 1])) m = args[i - 1];
  }
  return lnc_ret1(out, outcap, m);
}

static int lib_math_min(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value m = lnc_arg(args, nargs, 1);
  int i;
  if (nargs < 1) lnc_runtime_error(S, "bad argument #1 to 'min' (number expected, got no value)");
  for (i = 2; i <= nargs; i++) {
    if (lnc_lt(S, args[i - 1], m)) m = args[i - 1];
  }
  return lnc_ret1(out, outcap, m);
}

static int lib_math_sqrt(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  return lnc_ret1(out, outcap, lnc_numv(sqrt(lnc_checknum(S, args, nargs, 1))));
}

static int lib_math_fmod(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value a = lnc_arg(args, nargs, 1), b = lnc_arg(args, nargs, 2);
  lnc_value na, nb;
  if (lnc_tonumber(a, &na) && lnc_tonumber(b, &nb) && na.tag == LNC_TINT && nb.tag == LNC_TINT) {
    if (nb.u.i == 0) lnc_runtime_error(S, "bad argument #2 to 'fmod' (zero)");
    if (nb.u.i == -1) return lnc_ret1(out, outcap, lnc_intv(0));
    return lnc_ret1(out, outcap, lnc_intv(na.u.i % nb.u.i));
  }
  return lnc_ret1(out, outcap, lnc_numv(fmod(lnc_checknum(S, args, nargs, 1), lnc_checknum(S, args, nargs, 2))));
}

static int lib_math_tointeger(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value v = lnc_arg(args, nargs, 1), n;
  if (lnc_tonumber(v, &n)) {
    if (n.tag == LNC_TINT) return lnc_ret1(out, outcap, n);
    {
      double d = n.u.n;
      if (d >= -9223372036854775808.0 && d < 9223372036854775808.0) {
        int64_t i = (int64_t)d;
        if ((double)i == d) return lnc_ret1(out, outcap, lnc_intv(i));
      }
    }
  }
  return lnc_ret1(out, outcap, lnc_nilv());
}

static int lib_math_type(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value v = lnc_arg(args, nargs, 1);
  if (v.tag == LNC_TINT) return lnc_ret1(out, outcap, lnc_newstr_c(S, "integer"));
  if (v.tag == LNC_TNUM) return lnc_ret1(out, outcap, lnc_newstr_c(S, "float"));
  return lnc_ret1(out, outcap, lnc_nilv());
}

static uint64_t lnc_randstate = 88172645463325252ULL;

static int lib_math_random(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  uint64_t x = lnc_randstate;
  x ^= x << 13; x ^= x >> 7; x ^= x << 17;
  lnc_randstate = x;
  if (nargs == 0) {
    return lnc_ret1(out, outcap, lnc_numv((double)(x >> 11) / 9007199254740992.0));
  } else if (nargs == 1) {
    int64_t m = lnc_checkint(S, args, nargs, 1);
    if (m == 0) return lnc_ret1(out, outcap, lnc_intv((int64_t)x));
    return lnc_ret1(out, outcap, lnc_intv((int64_t)(x % (uint64_t)m) + 1));
  } else {
    int64_t lo = lnc_checkint(S, args, nargs, 1);
    int64_t hi = lnc_checkint(S, args, nargs, 2);
    if (lo > hi) lnc_runtime_error(S, "bad argument #1 to 'random' (interval is empty)");
    return lnc_ret1(out, outcap, lnc_intv(lo + (int64_t)(x % (uint64_t)(hi - lo + 1))));
  }
}

static int lib_math_randomseed(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  (void)S;
  lnc_randstate = (uint64_t)lnc_checkint(S, args, nargs, 1) ^ 0x9e3779b97f4a7c15ULL;
  return lnc_ret1(out, outcap, lnc_nilv());
}

/* ---------------- os library ---------------- */

static int lib_os_clock(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  (void)S; (void)args; (void)nargs;
  return lnc_ret1(out, outcap, lnc_numv((double)clock() / (double)CLOCKS_PER_SEC));
}

static int lib_os_time(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value t = lnc_arg(args, nargs, 1);
  if (t.tag == LNC_TTABLE) {
    struct tm tm;
    memset(&tm, 0, sizeof(tm));
    lnc_value v = lnc_rawget(S, t, lnc_newstr_c(S, "year"));
    tm.tm_year = (int)(v.tag == LNC_TINT ? v.u.i : 0) - 1900;
    v = lnc_rawget(S, t, lnc_newstr_c(S, "month"));
    tm.tm_mon = (int)(v.tag == LNC_TINT ? v.u.i : 1) - 1;
    v = lnc_rawget(S, t, lnc_newstr_c(S, "day"));
    tm.tm_mday = (int)(v.tag == LNC_TINT ? v.u.i : 1);
    v = lnc_rawget(S, t, lnc_newstr_c(S, "hour"));
    tm.tm_hour = (int)(v.tag == LNC_TINT ? v.u.i : 12);
    v = lnc_rawget(S, t, lnc_newstr_c(S, "min"));
    tm.tm_min = (int)(v.tag == LNC_TINT ? v.u.i : 0);
    v = lnc_rawget(S, t, lnc_newstr_c(S, "sec"));
    tm.tm_sec = (int)(v.tag == LNC_TINT ? v.u.i : 0);
    return lnc_ret1(out, outcap, lnc_intv((int64_t)mktime(&tm)));
  }
  return lnc_ret1(out, outcap, lnc_intv((int64_t)time(NULL)));
}

static int lib_os_getenv(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_str *s = lnc_checkstr(S, args, nargs, 1);
  const char *v = getenv(s->data);
  if (!v) return lnc_ret1(out, outcap, lnc_nilv());
  return lnc_ret1(out, outcap, lnc_newstr_c(S, v));
}

static int lib_os_exit(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  int code = 0;
  lnc_value v = lnc_arg(args, nargs, 1);
  (void)out; (void)outcap;
  if (v.tag == LNC_TBOOL) code = v.u.b ? 0 : 1;
  else if (v.tag == LNC_TINT) code = (int)v.u.i;
  else if (v.tag == LNC_TNUM) code = (int)v.u.n;
  fflush(stdout);
  exit(code);
  return 0;
}

static int lib_os_date(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
    lnc_value fmt = lnc_arg(args, nargs, 1);
    const char *f = "%c";
    struct tm *tmp;
    time_t t = (nargs >= 2 && lnc_arg(args, nargs, 2).tag != LNC_TNIL)
      ? (time_t)lnc_checkint(S, args, nargs, 2) : time(NULL);
    struct tm tmv;
    char buf[256];
    if (fmt.tag == LNC_TSTR) f = ((lnc_str *)fmt.u.gc)->data;
    tmp = (f[0] == '!') ? gmtime(&t) : localtime(&t);
    if (!tmp) return lnc_ret1(out, outcap, lnc_nilv());
    tmv = *tmp;
    if (f[0] == '!') f++;
    if (strftime(buf, sizeof(buf), f, &tmv) == 0) return lnc_ret1(out, outcap, lnc_newstr(S, "", 0));
    return lnc_ret1(out, outcap, lnc_newstr_c(S, buf));
}

/* ---------------- io library ---------------- */

static int lib_io_write(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  int i;
  (void)out; (void)outcap;
  for (i = 0; i < nargs; i++) {
    lnc_value v = args[i];
    if (v.tag == LNC_TSTR) fwrite(((lnc_str *)v.u.gc)->data, 1, ((lnc_str *)v.u.gc)->len, stdout);
    else if (v.tag == LNC_TINT) fprintf(stdout, "%lld", (long long)v.u.i);
    else if (v.tag == LNC_TNUM) fprintf(stdout, "%.14g", v.u.n);
    else lnc_runtime_error(S, "bad argument #%d to 'write' (string expected, got %s)", i + 1, lnc_typename(v));
  }
  return 0;
}

static int lib_io_flush(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  (void)S; (void)args; (void)nargs;
  fflush(stdout);
  return lnc_ret1(out, outcap, lnc_boolv(1));
}

static int lib_io_read(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  char buf[4096];
  lnc_value fmt = lnc_arg(args, nargs, 1);
  if (fmt.tag == LNC_TSTR && ((lnc_str *)fmt.u.gc)->data[0] == 'n') {
    double d;
    if (scanf("%lf", &d) != 1) return lnc_ret1(out, outcap, lnc_nilv());
    return lnc_ret1(out, outcap, lnc_numv(d));
  }
  if (!fgets(buf, sizeof(buf), stdin)) return lnc_ret1(out, outcap, lnc_nilv());
  {
    size_t len = strlen(buf);
    if (len > 0 && buf[len - 1] == '\n') len--;
    return lnc_ret1(out, outcap, lnc_newstr(S, buf, len));
  }
}

/* ---------------- registration ---------------- */

static void lnc_setfunc(lnc_state *S, lnc_table *t, const char *name, lnc_cfn fn) {
  lnc_value f = lnc_newcclosure(S, fn, 0);
  lnc_pushroot(S, f);
  {
    lnc_value k = lnc_newstr_c(S, name);
    lnc_rawset(S, lnc_tablev(t), k, f);
  }
  lnc_poproot(S);
}

static lnc_table *lnc_newlib(lnc_state *S, const char *name) {
  lnc_value t = lnc_newtable(S);
  lnc_pushroot(S, t);
  lnc_setglobal(S, name, t);
  lnc_poproot(S);
  return (lnc_table *)t.u.gc;
}

void lnc_register_module(lnc_state *S, const char *name, lnc_value loader) {
  lnc_pushroot(S, loader);
  {
    lnc_value k = lnc_newstr_c(S, name);
    lnc_rawset(S, lnc_tablev(S->modules), k, loader);
  }
  lnc_poproot(S);
}

int lnc_require(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value name = lnc_arg(args, nargs, 1);
  lnc_value v, loader;
  if (name.tag != LNC_TSTR) {
    lnc_runtime_error(S, "bad argument #1 to 'require' (string expected, got %s)", lnc_typename(name));
  }
  v = lnc_rawget(S, lnc_tablev(S->loaded), name);
  if (v.tag != LNC_TNIL) {
    if (v.tag == LNC_TTABLE && v.u.gc == (lnc_gcobj *)S->loading) {
      lnc_runtime_error(S, "loop or previous error loading module '%s'", lnc_strdata(name));
    }
    return lnc_ret1(out, outcap, v);
  }
  loader = lnc_rawget(S, lnc_tablev(S->modules), name);
  if (loader.tag == LNC_TNIL) {
    lnc_runtime_error(S, "module '%s' not found", lnc_strdata(name));
  }
  lnc_rawset(S, lnc_tablev(S->loaded), name, lnc_tablev(S->loading));
  {
    lnc_value base[3];
    base[0] = loader;
    base[1] = name;
    base[2] = lnc_nilv();
    lnc_call(S, base, 2, 1);
    if (base[0].tag != LNC_TNIL) {
      lnc_rawset(S, lnc_tablev(S->loaded), name, base[0]);
    } else {
      lnc_value cur = lnc_rawget(S, lnc_tablev(S->loaded), name);
      if (cur.tag == LNC_TTABLE && cur.u.gc == (lnc_gcobj *)S->loading) {
        lnc_rawset(S, lnc_tablev(S->loaded), name, lnc_boolv(1));
      }
    }
  }
  return lnc_ret1(out, outcap, lnc_rawget(S, lnc_tablev(S->loaded), name));
}

void lnc_openlibs(lnc_state *S) {
  lnc_table *G = S->globals;
  lnc_table *strlib, *tbllib, *mathlib, *oslib, *iolib;
  lnc_value string_mt;

  /* module registry used by require */
  S->modules = lnc_newtable_raw(S);
  S->loaded = lnc_newtable_raw(S);
  S->loading = lnc_newtable_raw(S);

  /* base */
  lnc_setfunc(S, G, "print", lib_print);
  lnc_setfunc(S, G, "type", lib_type);
  lnc_setfunc(S, G, "tostring", lib_tostring);
  lnc_setfunc(S, G, "tonumber", lib_tonumber);
  lnc_setfunc(S, G, "next", lib_next);
  lnc_setfunc(S, G, "pairs", lib_pairs);
  lnc_setfunc(S, G, "ipairs", lib_ipairs);
  lnc_setfunc(S, G, "assert", lib_assert);
  lnc_setfunc(S, G, "error", lib_error);
  lnc_setfunc(S, G, "pcall", lib_pcall);
  lnc_setfunc(S, G, "xpcall", lib_xpcall);
  lnc_setfunc(S, G, "select", lib_select);
  lnc_setfunc(S, G, "rawget", lib_rawget);
  lnc_setfunc(S, G, "rawset", lib_rawset);
  lnc_setfunc(S, G, "rawequal", lib_rawequal);
  lnc_setfunc(S, G, "rawlen", lib_rawlen);
  lnc_setfunc(S, G, "setmetatable", lib_setmetatable);
  lnc_setfunc(S, G, "getmetatable", lib_getmetatable);
  lnc_setfunc(S, G, "collectgarbage", lib_collectgarbage);
  lnc_setfunc(S, G, "require", lnc_require);
  lnc_setglobal(S, "_VERSION", lnc_newstr_c(S, "Lua 5.4"));
  lnc_setglobal(S, "_G", lnc_tablev(G));
  {
    lnc_value pkg = lnc_newtable(S);
    lnc_pushroot(S, pkg);
    {
      lnc_value k = lnc_newstr_c(S, "loaded");
      lnc_rawset(S, pkg, k, lnc_tablev(S->loaded));
      k = lnc_newstr_c(S, "preload");
      lnc_rawset(S, pkg, k, lnc_tablev(S->modules));
    }
    lnc_setglobal(S, "package", pkg);
    lnc_poproot(S);
  }

  /* string */
  strlib = lnc_newlib(S, "string");
  lnc_setfunc(S, strlib, "len", lib_str_len);
  lnc_setfunc(S, strlib, "sub", lib_str_sub);
  lnc_setfunc(S, strlib, "upper", lib_str_upper);
  lnc_setfunc(S, strlib, "lower", lib_str_lower);
  lnc_setfunc(S, strlib, "rep", lib_str_rep);
  lnc_setfunc(S, strlib, "reverse", lib_str_reverse);
  lnc_setfunc(S, strlib, "byte", lib_str_byte);
  lnc_setfunc(S, strlib, "char", lib_str_char);
  lnc_setfunc(S, strlib, "format", lib_str_format);
  lnc_setfunc(S, strlib, "find", lnc_str_find);
  lnc_setfunc(S, strlib, "match", lnc_str_match);
  lnc_setfunc(S, strlib, "gmatch", lnc_str_gmatch);
  lnc_setfunc(S, strlib, "gsub", lnc_str_gsub);
  /* strings index the string library */
  string_mt = lnc_newtable(S);
  lnc_pushroot(S, string_mt);
  {
    lnc_value k = lnc_newstr_c(S, "__index");
    lnc_rawset(S, string_mt, k, lnc_tablev(strlib));
  }
  lnc_poproot(S);
  S->string_meta = (lnc_table *)string_mt.u.gc;

  /* table */
  tbllib = lnc_newlib(S, "table");
  lnc_setfunc(S, tbllib, "insert", lib_tbl_insert);
  lnc_setfunc(S, tbllib, "remove", lib_tbl_remove);
  lnc_setfunc(S, tbllib, "concat", lib_tbl_concat);
  lnc_setfunc(S, tbllib, "unpack", lib_tbl_unpack);
  lnc_setfunc(S, tbllib, "pack", lib_tbl_pack);
  lnc_setfunc(S, tbllib, "sort", lib_tbl_sort);

  /* math */
  mathlib = lnc_newlib(S, "math");
  lnc_setfunc(S, mathlib, "floor", lib_math_floor);
  lnc_setfunc(S, mathlib, "ceil", lib_math_ceil);
  lnc_setfunc(S, mathlib, "abs", lib_math_abs);
  lnc_setfunc(S, mathlib, "max", lib_math_max);
  lnc_setfunc(S, mathlib, "min", lib_math_min);
  lnc_setfunc(S, mathlib, "sqrt", lib_math_sqrt);
  lnc_setfunc(S, mathlib, "fmod", lib_math_fmod);
  lnc_setfunc(S, mathlib, "tointeger", lib_math_tointeger);
  lnc_setfunc(S, mathlib, "type", lib_math_type);
  lnc_setfunc(S, mathlib, "random", lib_math_random);
  lnc_setfunc(S, mathlib, "randomseed", lib_math_randomseed);
  {
    lnc_value k = lnc_newstr_c(S, "pi");
    lnc_rawset(S, lnc_tablev(mathlib), k, lnc_numv(3.141592653589793));
    k = lnc_newstr_c(S, "huge");
    lnc_rawset(S, lnc_tablev(mathlib), k, lnc_numv(HUGE_VAL));
    k = lnc_newstr_c(S, "maxinteger");
    lnc_rawset(S, lnc_tablev(mathlib), k, lnc_intv(INT64_MAX));
    k = lnc_newstr_c(S, "mininteger");
    lnc_rawset(S, lnc_tablev(mathlib), k, lnc_intv(INT64_MIN));
  }

  /* os */
  oslib = lnc_newlib(S, "os");
  lnc_setfunc(S, oslib, "clock", lib_os_clock);
  lnc_setfunc(S, oslib, "time", lib_os_time);
  lnc_setfunc(S, oslib, "date", lib_os_date);
  lnc_setfunc(S, oslib, "getenv", lib_os_getenv);
  lnc_setfunc(S, oslib, "exit", lib_os_exit);

  /* io */
  iolib = lnc_newlib(S, "io");
  lnc_setfunc(S, iolib, "write", lib_io_write);
  lnc_setfunc(S, iolib, "flush", lib_io_flush);
  lnc_setfunc(S, iolib, "read", lib_io_read);
}
