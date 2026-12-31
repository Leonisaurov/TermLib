/* LuaNC native standard library.
 *
 * Implemented: base functions, string (including the pattern library),
 * table, math, os (clock, time, date, getenv, exit, remove, rename,
 * tmpname, difftime, execute), utf8 (char, len, codepoint, offset, codes,
 * charpattern), io (file handles with open/close/read/write/lines/seek/
 * flush/input/output/type, stdin/stdout/stderr) and coroutine (see
 * luanc_co.c; threads run on separate C stacks).
 * Also implemented: load/loadfile/dofile (statically resolved in strict
 * builds, compiled at run time in dynamic ones), package.path search for
 * dynamic requires, debug.getinfo/debug.traceback and __gc finalizers.
 * See docs/limitations.md for the remaining gaps.
 */
#include "luanc_rt.h"
#include "luanc_pattern.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdarg.h>
#include <math.h>
#include <time.h>
#include <ctype.h>
#include <errno.h>
#include <limits.h>
#include <locale.h>
#if defined(__unix__) || defined(__APPLE__) || defined(__BIONIC__)
#include <unistd.h>
#endif
#if defined(__unix__) || defined(__APPLE__)
#include <sys/wait.h>
#endif

static int lnc_ret1(lnc_value *out, int outcap, lnc_value v) {
  if (outcap < 1) return 0;
  out[0] = v;
  return 1;
}

static void lnc_error_at(lnc_state *S, lnc_value msg, int level);
static int debug_global_name(lnc_state *S, lnc_closure *cl, char *buf, size_t cap);

static inline lnc_value lnc_arg(lnc_value *args, int nargs, int i) {
  return i <= nargs ? args[i - 1] : lnc_nilv();
}

/* luaL_argerror: name the C library function by the call-site name when
 * the compiler recorded one (a field/method/global call), otherwise look
 * it up in package.loaded (a call through pcall or a stored value).  A
 * method call does not count `self` in the argument number. */
static void lnc_argerror(lnc_state *S, int arg, const char *fmt, ...) {
  char detail[256], nb[128];
  const char *name = NULL;
  lnc_frame *fr = S->frames;
  va_list ap;
  va_start(ap, fmt);
  vsnprintf(detail, sizeof detail, fmt, ap);
  va_end(ap);
  if (fr && fr->namewhat && strcmp(fr->namewhat, "method") == 0) {
    arg--;
    if (arg == 0) {
      lnc_runtime_error(S, "calling '%s' on bad self (%s)",
        (fr->name && fr->name[0]) ? fr->name : "?", detail);
      return;
    }
  }
  if (fr && fr->name && fr->name[0]) name = fr->name;
  else if (fr && fr->cl && debug_global_name(S, fr->cl, nb, sizeof nb)) name = nb;
  if (!name) name = "?";
  lnc_runtime_error(S, "bad argument #%d to '%s' (%s)", arg, name, detail);
}

static lnc_table *lnc_checktable(lnc_state *S, lnc_value *args, int nargs, int i) {
  lnc_table *t = lnc_as_table(lnc_arg(args, nargs, i));
  if (!t) lnc_argerror(S, i, "table expected, got %s", lnc_objtypename(S, lnc_arg(args, nargs, i)));
  return t;
}

/* luaL_len: the '#' of a value honoring __len, which must yield an integer.
 * Like aux_getn, a value that is not a table is accepted only when it has a
 * __len metamethod; otherwise the reference reports "table expected". */
static int64_t lnc_len_check(lnc_state *S, lnc_value v, int i) {
  lnc_value r;
  if (v.tag != LNC_TTABLE && lnc_metamethod(S, v, "__len").tag == LNC_TNIL)
    lnc_argerror(S, i, "table expected, got %s", lnc_objtypename(S, v));
  r = lnc_len(S, v);
  lnc_value n;
  if (lnc_tonumber(r, &n)) {
    if (n.tag == LNC_TINT) return n.u.i;
    {
      double d = n.u.n;
      if (d >= -9223372036854775808.0 && d < 9223372036854775808.0) {
        int64_t i = (int64_t)d;
        if ((double)i == d) return i;
      }
    }
  }
  lnc_runtime_error(S, "object length is not an integer");
  return 0;
}

static lnc_str *lnc_checkstr(lnc_state *S, lnc_value *args, int nargs, int i) {
  lnc_value v = lnc_arg(args, nargs, i);
  if (v.tag == LNC_TINT || v.tag == LNC_TNUM) {
    /* The reference coerces numbers to strings (luaL_checklstring).
     * Store the conversion back in the caller's argument window so it is
     * GC-rooted while the library function uses it. */
    v = lnc_tostring(S, v);
    args[i - 1] = v;
  }
  if (v.tag != LNC_TSTR) lnc_argerror(S, i, "string expected, got %s", lnc_objtypename(S, v));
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
    lnc_argerror(S, i, "number has no integer representation");
  }
  /* luaL_checkinteger on a non-number: name the expected type (and tell a
   * missing argument from an explicit nil, as the reference does). */
  if (v.tag == LNC_TNIL)
    lnc_argerror(S, i, "number expected, got %s", i > nargs ? "no value" : "nil");
  lnc_argerror(S, i, "number expected, got %s", lnc_objtypename(S, v));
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
  lnc_argerror(S, i, "number expected, got %s", lnc_objtypename(S, v));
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
  /* Like the reference (lua_writeline): flush every printed line, so output
   * interleaves predictably with child processes and pipes. */
  fflush(stdout);
  return 0;
}

static int lnc_warnon(lnc_state *S) {
  lnc_value v = lnc_rawget(S, lnc_tablev(S->registry), lnc_intv(6));
  /* Off until warn("@on"), like the reference (the standalone interpreter's
   * -W is exactly that call). */
  return v.tag == LNC_TINT && v.u.i != 0;
}

static void lnc_setwarnon(lnc_state *S, int on) {
  lnc_rawset(S, lnc_tablev(S->registry), lnc_intv(6), lnc_intv(on ? 1 : 0));
}

static int lib_warn(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  int i;
  (void)out; (void)outcap;
  for (i = 1; i <= nargs; i++) {
    lnc_value v = lnc_arg(args, nargs, i);
    if (v.tag != LNC_TSTR)
      lnc_runtime_error(S, "bad argument #%d to 'warn' (string expected, got %s)", i, lnc_objtypename(S, v));
  }
  if (nargs == 1) {
    /* A one-piece message starting with '@' is a control message: @off and
     * @on toggle warnings, @@ is a literal '@' (Lua 5.4 manual). */
    const char *m = lnc_strdata(args[0]);
    size_t len = lnc_strlen(args[0]);
    if (len > 1 && m[0] == '@') {
      if (strcmp(m, "@on") == 0) { lnc_setwarnon(S, 1); return 0; }
      if (strcmp(m, "@off") == 0) { lnc_setwarnon(S, 0); return 0; }
      if (m[1] == '@') {
        if (!lnc_warnon(S)) return 0;
        fputs("Lua warning: ", stderr);
        fwrite(m + 1, 1, len - 1, stderr);
        fputc('\n', stderr);
        return 0;
      }
      return 0;  /* some other control message */
    }
  }
  if (lnc_warnon(S)) {
    fputs("Lua warning: ", stderr);
    for (i = 0; i < nargs; i++) fwrite(lnc_strdata(args[i]), 1, lnc_strlen(args[i]), stderr);
    fputc('\n', stderr);
  }
  return 0;
}

static int lib_type(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  if (nargs < 1) lnc_runtime_error(S, "bad argument #1 to 'type' (value expected)");
  return lnc_ret1(out, outcap, lnc_newstr_c(S, lnc_typename(args[0])));
}

static int lib_tostring(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  if (nargs < 1) lnc_runtime_error(S, "bad argument #1 to 'tostring' (value expected)");
  return lnc_ret1(out, outcap, lnc_tostring(S, args[0]));
}

static int lib_tonumber(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value v = lnc_arg(args, nargs, 1);
  lnc_value base = lnc_arg(args, nargs, 2);
  if (nargs < 1) lnc_runtime_error(S, "bad argument #1 to 'tonumber' (value expected)");
  if (base.tag == LNC_TNIL) {
    lnc_value n;
    if (lnc_tonumber(v, &n)) return lnc_ret1(out, outcap, n);
    return lnc_ret1(out, outcap, lnc_nilv());
  } else {
    int b = (int)lnc_checkint(S, args, nargs, 2);
    const char *s;
    size_t len;
    int neg = 0, any = 0;
    int64_t acc = 0;
    size_t i = 0;
    if (b < 2 || b > 36) lnc_runtime_error(S, "bad argument #2 to 'tonumber' (base out of range)");
    if (v.tag != LNC_TSTR) {
      lnc_runtime_error(S, "bad argument #1 to 'tonumber' (string expected, got %s)", lnc_objtypename(S, v));
    }
    s = ((lnc_str *)v.u.gc)->data;
    len = ((lnc_str *)v.u.gc)->len;
    while (i < len && isspace((unsigned char)s[i])) i++;
    if (i < len && (s[i] == '-' || s[i] == '+')) { neg = s[i] == '-'; i++; }
    while (i < len && !isspace((unsigned char)s[i])) {
      int d;
      char c = s[i];
      if (c >= '0' && c <= '9') d = c - '0';
      else if (c >= 'a' && c <= 'z') d = c - 'a' + 10;
      else if (c >= 'A' && c <= 'Z') d = c - 'A' + 10;
      else return lnc_ret1(out, outcap, lnc_nilv());
      if (d >= b) return lnc_ret1(out, outcap, lnc_nilv());
      acc = (int64_t)((uint64_t)acc * (uint64_t)b + (uint64_t)d);
      any = 1;
      i++;
    }
    while (i < len && isspace((unsigned char)s[i])) i++;
    /* b_str2int: a sign or spaces alone is not a numeral */
    if (!any || i != len) return lnc_ret1(out, outcap, lnc_nilv());
    return lnc_ret1(out, outcap, lnc_intv(neg ? (int64_t)(0u - (uint64_t)acc) : acc));
  }
}

static int lib_next(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value t = lnc_arg(args, nargs, 1);
  lnc_value k = lnc_arg(args, nargs, 2);
  lnc_value key;
  if (t.tag != LNC_TTABLE) lnc_runtime_error(S, "bad argument #1 to 'next' (table expected, got %s)", lnc_objtypename(S, t));
  key = lnc_next(S, t, k);
  if (key.tag == LNC_TNIL) {
    /* the reference returns one nil, not zero results (next(t) is nil) */
    if (outcap >= 1) out[0] = lnc_nilv();
    return outcap >= 1 ? 1 : 0;
  }
  if (outcap >= 1) out[0] = key;
  if (outcap >= 2) out[1] = lnc_rawget(S, t, key);
  return outcap < 2 ? outcap : 2;
}

static int lib_pairs(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value t;
  /* luaL_checkany: nil is a value, a missing argument is not. */
  if (nargs < 1) lnc_runtime_error(S, "bad argument #1 to 'pairs' (value expected)");
  t = args[0];
  lnc_value mm = lnc_metamethod(S, t, "__pairs");
  if (mm.tag != LNC_TNIL) {
    /* Lua 5.4 still honours __pairs (only __ipairs was removed), and the call
       is requested with three results: the buffer must hold three values
       (QA-001: a 2-slot buffer was smashed). */
    lnc_value base[3];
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
  /* wrap like the reference (luaL_intop uses unsigned arithmetic): a signed
   * i++ at math.maxinteger is undefined behaviour */
  i = (int64_t)((uint64_t)i + 1u);
  /* lua_geti: a table's __index is honored too, not a raw access. */
  n = lnc_gettable(S, t, lnc_intv(i));
  if (n.tag == LNC_TNIL) {
    /* the reference returns one nil at the end (the loop stops on it);
     * the index is only returned together with a value */
    if (outcap >= 1) out[0] = lnc_nilv();
    return outcap >= 1 ? 1 : 0;
  }
  if (outcap >= 1) out[0] = lnc_intv(i);
  if (outcap >= 2) out[1] = n;
  return outcap < 2 ? outcap : 2;
}

static int lib_ipairs(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value t;
  if (nargs < 1) lnc_runtime_error(S, "bad argument #1 to 'ipairs' (value expected)");
  t = args[0];
  /* The reference returns the same iterator function on every call; keep it
   * in the registry (hidden) so it is created once per state. */
  lnc_value iter = lnc_rawget(S, lnc_tablev(S->registry), lnc_intv(1));
  if (iter.tag == LNC_TNIL) {
    iter = lnc_newcclosure(S, lib_ipairsaux, 0);
    lnc_pushroot(S, iter);
    lnc_rawset(S, lnc_tablev(S->registry), lnc_intv(1), iter);
    lnc_poproot(S);
  }
  if (outcap >= 1) out[0] = iter;
  if (outcap >= 2) out[1] = t;
  if (outcap >= 3) out[2] = lnc_intv(0);
  return outcap < 3 ? outcap : 3;
}

static int lib_assert(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  int i;
  if (nargs < 1 || !lnc_truthy(args[0])) {
    lnc_value msg;
    if (nargs < 1)
      lnc_runtime_error(S, "bad argument #1 to 'assert' (value expected)");
    /* An explicit nil message is kept (error(nil)), like luaB_assert. */
    msg = nargs >= 2 ? args[1] : lnc_newstr_c(S, "assertion failed!");
    lnc_error_at(S, msg, 1);
  }
  for (i = 1; i <= nargs && i <= outcap; i++) out[i - 1] = args[i - 1];
  return nargs < outcap ? nargs : outcap;
}

/* error(msg, level) prefixes position information like the reference:
 * level 1 is the line of the error call (the running function), level 2
 * the line where the current function was called, and so on up the frame
 * chain.  Only strings are prefixed.  The reporting function is the top C
 * frame (error/assert); the frame at `level` supplies the line. */
static void lnc_error_at(lnc_state *S, lnc_value msg, int level) {
  if (msg.tag == LNC_TSTR && level > 0) {
    lnc_frame *fr = S->frames;
    const char *where = NULL;
    int i;
    /* A C function reached by a tail call stands in for the Lua function
     * that tail-called it: level 1 is the tail call's own line. */
    if (level == 1 && fr && (fr->cl == NULL || fr->cl->is_c) && fr->istailcall) {
      where = fr->callwhere;
    } else {
      for (i = 0; i < level && fr; i++) fr = fr->prev;
      if (fr && fr->cl && !fr->cl->is_c)
        where = fr->currentline ? fr->currentline : fr->callwhere;
    }
    if (where) {
      lnc_str *s = (lnc_str *)msg.u.gc;
      size_t wl = strlen(where);
      size_t total = wl + 2 + s->len;
      char *buf = (char *)malloc(total + 1);
      if (buf) {
        memcpy(buf, where, wl);
        buf[wl] = ':';
        buf[wl + 1] = ' ';
        memcpy(buf + wl + 2, s->data, s->len);
        buf[total] = '\0';
        lnc_pushroot(S, msg);
        msg = lnc_newstr(S, buf, total);
        lnc_poproot(S);
        free(buf);
      }
    }
  }
  lnc_error(S, msg);
}

static int lib_error(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value msg = lnc_arg(args, nargs, 1);
  int level = nargs >= 2 ? (int)lnc_checkint(S, args, nargs, 2) : 1;
  (void)out; (void)outcap;
  lnc_error_at(S, msg, level);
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
      lnc_value na, nb;
      eq = lnc_tonumber(a, &na) && na.tag == LNC_TINT
        && lnc_tonumber(b, &nb) && nb.tag == LNC_TINT && na.u.i == nb.u.i;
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
  if (t.tag != LNC_TTABLE) lnc_runtime_error(S, "bad argument #1 to 'setmetatable' (table expected, got %s)", lnc_objtypename(S, t));
  if (mt.tag != LNC_TNIL && mt.tag != LNC_TTABLE) {
    lnc_runtime_error(S, "bad argument #2 to 'setmetatable' (nil or table expected, got %s)", lnc_objtypename(S, mt));
  }
  if (((lnc_table *)t.u.gc)->metatable) {
    lnc_value cur = lnc_tablev(((lnc_table *)t.u.gc)->metatable);
    lnc_value protected = lnc_getfield_c(S, (lnc_table *)cur.u.gc, "__metatable");
    if (protected.tag != LNC_TNIL) lnc_runtime_error(S, "cannot change a protected metatable");
  }
  ((lnc_table *)t.u.gc)->metatable = mt.tag == LNC_TTABLE ? (lnc_table *)mt.u.gc : NULL;
  if (mt.tag == LNC_TTABLE) {
    lnc_value gcm = lnc_getfield_c(S, (lnc_table *)mt.u.gc, "__gc");
    if (gcm.tag != LNC_TNIL) lnc_mark_finalizable(S, (lnc_gcobj *)t.u.gc);
  }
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
  /* Same option set and result shapes as the reference.  This runtime has a
   * single mark-and-sweep collector: the mode switches and tuning values are
   * remembered and reported, but every mode runs the same collector. */
  static const char *const opts[] = { "stop", "restart", "collect", "count",
    "step", "setpause", "setstepmul", "isrunning", "generational", "incremental", NULL };
  const char *opt = "collect";
  lnc_value o = lnc_arg(args, nargs, 1);
  int op;
  if (o.tag == LNC_TSTR) opt = lnc_strdata(o);
  else if (o.tag != LNC_TNIL)
    lnc_runtime_error(S, "bad argument #1 to 'collectgarbage' (string expected, got %s)", lnc_objtypename(S, o));
  for (op = 0; opts[op]; op++) if (strcmp(opts[op], opt) == 0) break;
  if (!opts[op])
    lnc_runtime_error(S, "bad argument #1 to 'collectgarbage' (invalid option '%s')", opt);
  {
    /* Options with a numeric argument validate it before the collector's
     * reentrancy check, like luaL_optinteger in the reference (a finalizer
     * gets nil from a valid call but an error from a badly typed one). */
    int arg2 = 0;
    int has2 = (nargs >= 2 && args[1].tag != LNC_TNIL);
    if (has2 && (op == 4 || op == 5 || op == 6))
      arg2 = (int)lnc_checkint(S, args, nargs, 2);
    if (S->gc_running) return lnc_ret1(out, outcap, lnc_nilv());  /* reentrant call: nil */
    /* Like the reference, a stopped collector leaves explicit steps inert
     * in generational mode (the 5.4 default), while incremental mode
     * still advances them.  In both modes `stop` only disables automatic
     * collections. */
    if (!S->gc_enabled && op == 4 && S->gc_mode)
      return lnc_ret1(out, outcap, lnc_boolv(0));
    switch (op) {
      case 0: S->gc_enabled = 0; return lnc_ret1(out, outcap, lnc_intv(0));
      case 1: S->gc_enabled = 1; return lnc_ret1(out, outcap, lnc_intv(0));
      case 2: S->gc_stepacc = 0; lnc_fullgc(S); return lnc_ret1(out, outcap, lnc_intv(0));
      case 3:  /* count: kilobytes as a float */
        if (outcap >= 1) out[0] = lnc_numv((double)S->bytes / 1024.0);
        return outcap >= 1 ? 1 : 0;
      case 4: {  /* step: work units until a cycle completes (full sweep) */
        int threshold = (S->gc_stepmul > 0) ? S->gc_stepmul : 100;
        int siz = has2 ? arg2 : 0;
        if (threshold < 20) threshold = 20;
        if (siz > 0) S->gc_stepacc += siz;
        else S->gc_stepacc += 1;
        if ((siz > 0 && siz >= threshold) || S->gc_stepacc >= threshold) {
          S->gc_stepacc = 0;
          lnc_fullgc(S);
          return lnc_ret1(out, outcap, lnc_boolv(1));
        }
        return lnc_ret1(out, outcap, lnc_boolv(0));
      }
      case 5: case 6: {  /* setpause / setstepmul: set when nonzero, return the old value */
        int p = has2 ? arg2 : 0;
        int prev = (op == 5) ? S->gc_pause : S->gc_stepmul;
        if (p != 0) {
          if (op == 5) S->gc_pause = p;
          else S->gc_stepmul = p;
        }
        return lnc_ret1(out, outcap, lnc_intv(prev));
      }
      case 7: return lnc_ret1(out, outcap, lnc_boolv(S->gc_enabled));
      case 8: case 9: {  /* mode switch: return the previous mode name */
        const char *prev = S->gc_mode ? "generational" : "incremental";
        S->gc_mode = (op == 8);
        return lnc_ret1(out, outcap, lnc_newstr_c(S, prev));
      }
    }
  }
  return 0;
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
  {
    /* Same bound as the reference: a string cannot exceed INT_MAX bytes. */
    size_t piece = s->len + (sep ? sep->len : 0);
    if (piece < s->len || piece > (size_t)INT_MAX / (size_t)n)
      lnc_runtime_error(S, "bad argument #2 to 'rep' (resulting string too large)");
  }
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
  char *buf;
  int i;
  lnc_value r;
  /* Validate every argument before allocating: an error here must not
   * leak the buffer. */
  for (i = 1; i <= nargs; i++) {
    int64_t c = lnc_checkint(S, args, nargs, i);
    if (c < 0 || c > 255) lnc_runtime_error(S, "bad argument #%d to 'char' (value out of range)", i);
  }
  buf = (char *)malloc((size_t)(nargs > 0 ? nargs : 1));
  if (!buf) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
  for (i = 1; i <= nargs; i++) buf[i - 1] = (char)lnc_checkint(S, args, nargs, i);
  r = lnc_newstr(S, buf, (size_t)nargs);
  free(buf);
  return lnc_ret1(out, outcap, r);
}

/* Validity of a conversion specification, as the reference checks it:
 * the accepted flags per conversion, at most two digits of width (which
 * cannot start with '0') and two of precision.  Anything else is invalid. */
static const char *format_get2digits(const char *s) {
  if (isdigit((unsigned char)*s)) {
    s++;
    if (isdigit((unsigned char)*s)) s++;
  }
  return s;
}

static void format_check(lnc_state *S, const char *form, const char *flags, int precision) {
  const char *spec = form + 1;  /* skip '%' */
  spec += strspn(spec, flags);  /* skip flags */
  if (*spec != '0') {  /* a width cannot start with '0' */
    spec = format_get2digits(spec);  /* skip width */
    if (*spec == '.' && precision) {
      spec++;
      spec = format_get2digits(spec);  /* skip precision */
    }
  }
  if (!isalpha((unsigned char)*spec))  /* did not go to the end? */
    lnc_runtime_error(S, "invalid conversion specification: '%s'", form);
}

static int lib_str_format(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_str *fmt = lnc_checkstr(S, args, nargs, 1);
  size_t i = 0;
  int argi = 1;
  /* build into a growing buffer */
  size_t cap = fmt->len + 64, len = 0;
  /* volatile: an error longjmps out of the middle of the loop and the
   * handler below must still see the current buffer */
  char *volatile buf = (char *)malloc(cap);
  jmp_buf jb;
  jmp_buf *olderr = S->errjmp;
  lnc_value result;
  if (!buf) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
  if (setjmp(jb) != 0) {
    /* an error escaped: release the buffer and re-raise it for the caller */
    S->errjmp = olderr;
    free(buf);
    lnc_error(S, S->error_value);
  }
  S->errjmp = &jb;
#define ENSURE(extra) do { \
    if (len + (extra) > cap) { \
      while (len + (extra) > cap) cap *= 2; \
      buf = (char *)realloc(buf, cap); \
      if (!buf) { fprintf(stderr, "luanc: out of memory\n"); exit(1); } \
    } \
  } while (0)
  /* Formats one conversion straight into the growable buffer.  A fixed
   * intermediate buffer would truncate long %s values and, worse, copy the
   * full would-be length out of a short buffer (snprintf returns the length
   * it would have written). */
#define APPEND_FORMAT(spec, ...) do { \
    int need_ = snprintf(NULL, 0, spec, __VA_ARGS__); \
    if (need_ < 0) lnc_runtime_error(S, "invalid conversion to 'format'"); \
    ENSURE((size_t)need_ + 1); \
    snprintf(buf + len, (size_t)need_ + 1, spec, __VA_ARGS__); \
    len += (size_t)need_; \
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
      while (i < fmt->len && strchr("-+ #0123456789.", fmt->data[i])) i++;
      if (i >= fmt->len) lnc_runtime_error(S, "invalid conversion to 'format'");
      (void)start;
      argi++;
      /* The reference reports a missing argument before trying to convert
       * it ("%d" with no value); %q accepts none (it prints nil). */
      if (argi > nargs && fmt->data[i] != 'q')
        lnc_runtime_error(S, "bad argument #%d to 'format' (no value)", argi);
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
        format_check(S, spec, (conversion == 'd' || conversion == 'i') ? "-+0 "
          : conversion == 'u' ? "-0" : "-#0", 1);
        memcpy(spec2, spec, slen - 1);
        spec2[slen - 1] = 'l';
        spec2[slen] = 'l';
        spec2[slen + 1] = conversion;
        spec2[slen + 2] = '\0';
        if (issigned) APPEND_FORMAT(spec2, (long long)v);
        else APPEND_FORMAT(spec2, (unsigned long long)v);
      } else if (fmt->data[i] == 'p') {
        lnc_value v = lnc_arg(args, nargs, argi);
        const void *ptr;
        slen = i - specstart + 1;
        if (slen >= sizeof(spec)) lnc_runtime_error(S, "format specifier too long");
        memcpy(spec, fmt->data + specstart, slen);
        spec[slen] = '\0';
        format_check(S, spec, "-", 0);
        switch (v.tag) {
          case LNC_TNIL: case LNC_TBOOL: case LNC_TINT: case LNC_TNUM: ptr = NULL; break;
          default: ptr = (const void *)v.u.gc; break;
        }
        if (ptr == NULL) {
          /* the reference formats nulls as the string "(null)" */
          spec[slen - 1] = 's';
          APPEND_FORMAT(spec, "(null)");
        } else {
          APPEND_FORMAT(spec, ptr);
        }
      } else if (fmt->data[i] == 'c') {
        int64_t v = lnc_checkint(S, args, nargs, argi);
        slen = i - specstart + 1;
        if (slen >= sizeof(spec)) lnc_runtime_error(S, "format specifier too long");
        memcpy(spec, fmt->data + specstart, slen);
        spec[slen] = '\0';
        format_check(S, spec, "-", 0);
        APPEND_FORMAT(spec, (int)v);
      } else if (fmt->data[i] == 'f' || fmt->data[i] == 'e' ||
                 fmt->data[i] == 'E' || fmt->data[i] == 'g' || fmt->data[i] == 'G' ||
                 fmt->data[i] == 'a' || fmt->data[i] == 'A') {
        double v = lnc_checknum(S, args, nargs, argi);
        slen = i - specstart + 1;
        if (slen >= sizeof(spec)) lnc_runtime_error(S, "format specifier too long");
        memcpy(spec, fmt->data + specstart, slen);
        spec[slen] = '\0';
        format_check(S, spec, "-+#0 ", 1);
        APPEND_FORMAT(spec, v);
      } else if (fmt->data[i] == 'q') {
        /* %q serializes a value that loads back as the same type and value:
         * strings quoted, numbers in a readable form, nil/booleans by name
         * (the reference's addliteral).  Modifiers are not allowed. */
        lnc_value v = lnc_arg(args, nargs, argi);
        if (i - specstart + 1 != 2)
          lnc_runtime_error(S, "invalid conversion to 'format' (specifier '%%q' cannot have modifiers)");
        if (v.tag == LNC_TSTR) {
          lnc_str *ss = (lnc_str *)v.u.gc;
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
        } else if (v.tag == LNC_TINT) {
          char tmp[32];
          int n2 = (v.u.i == INT64_MIN)
            ? snprintf(tmp, sizeof(tmp), "0x%llx", (unsigned long long)v.u.i)
            : snprintf(tmp, sizeof(tmp), "%lld", (long long)v.u.i);
          ENSURE((size_t)n2);
          memcpy(buf + len, tmp, (size_t)n2);
          len += (size_t)n2;
        } else if (v.tag == LNC_TNUM) {
          char tmp[64];
          int n2;
          double dn = v.u.n;
          if (dn == HUGE_VAL) n2 = snprintf(tmp, sizeof(tmp), "1e9999");
          else if (dn == -HUGE_VAL) n2 = snprintf(tmp, sizeof(tmp), "-1e9999");
          else if (dn != dn) n2 = snprintf(tmp, sizeof(tmp), "(0/0)");
          else {
            struct lconv *lc;
            n2 = snprintf(tmp, sizeof(tmp), "%a", dn);
            /* the reference always writes a dot as the radix character */
            lc = localeconv();
            if (lc && lc->decimal_point && lc->decimal_point[0] != '.') {
              char *pt = (char *)memchr(tmp, lc->decimal_point[0], (size_t)n2);
              if (pt) *pt = '.';
            }
          }
          ENSURE((size_t)n2);
          memcpy(buf + len, tmp, (size_t)n2);
          len += (size_t)n2;
        } else if (v.tag == LNC_TNIL || v.tag == LNC_TBOOL) {
          lnc_value sv = lnc_tostring(S, v);
          lnc_str *ss = (lnc_str *)sv.u.gc;
          ENSURE(ss->len);
          memcpy(buf + len, ss->data, ss->len);
          len += ss->len;
        } else {
          lnc_runtime_error(S, "bad argument #%d to 'format' (value has no literal form)", argi);
        }
        i++;
        continue;
      } else if (fmt->data[i] == 's') {
        lnc_value v = lnc_arg(args, nargs, argi);
        lnc_value sv = lnc_tostring(S, v);
        lnc_str *ss = (lnc_str *)sv.u.gc;
        slen = i - specstart + 1;
        if (slen >= sizeof(spec)) lnc_runtime_error(S, "format specifier too long");
        if (slen == 2) {
          /* plain %s keeps the whole byte string, embedded zeros included */
          ENSURE(ss->len);
          memcpy(buf + len, ss->data, ss->len);
          len += ss->len;
          i++;
          continue;
        }
        if (ss->len != strlen(ss->data)) {
          lnc_runtime_error(S, "bad argument #%d to 'format' (string contains zeros)", argi);
        }
        memcpy(spec, fmt->data + specstart, slen);
        spec[slen] = '\0';
        format_check(S, spec, "-", 1);
        APPEND_FORMAT(spec, ss->data);
        i++;
        continue;
      } else {
        lnc_runtime_error(S, "invalid conversion '%%%c' to 'format'", fmt->data[i]);
      }
      i++;
    }
  }
  result = lnc_newstr(S, buf, len);
  free(buf);
  S->errjmp = olderr;
  return lnc_ret1(out, outcap, result);
#undef APPEND_FORMAT
#undef ENSURE
}

/* ---------------- table library ---------------- */

static int lib_tbl_insert(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value t = lnc_arg(args, nargs, 1);
  int64_t len = lnc_len_check(S, t, 1);
  int64_t pos;
  lnc_value v;
  int64_t i;
  (void)out; (void)outcap;
  /* tinsert: the first empty position wraps like luaL_intop, the explicit
   * position is validated in unsigned arithmetic, and access honors the
   * table's metamethods (lua_geti/lua_seti). */
  {
    int64_t e = (int64_t)((uint64_t)len + 1u);
    if (nargs == 2) { pos = e; v = args[1]; }
    else if (nargs == 3) {
      pos = lnc_checkint(S, args, nargs, 2);
      v = args[2];
      if (!((uint64_t)pos - 1u < (uint64_t)e))
        lnc_runtime_error(S, "bad argument #2 to 'insert' (position out of bounds)");
      for (i = e; i > pos; i--)
        lnc_settable(S, t, lnc_intv(i), lnc_gettable(S, t, lnc_intv(i - 1)));
    } else {
      lnc_runtime_error(S, "wrong number of arguments to 'insert'");
      return 0;
    }
  }
  lnc_settable(S, t, lnc_intv(pos), v);
  return 0;
}

static int lib_tbl_remove(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value t = lnc_arg(args, nargs, 1);
  int64_t len = lnc_len_check(S, t, 1);
  int64_t pos = (nargs >= 2) ? lnc_checkint(S, args, nargs, 2) : len;
  lnc_value v;
  int64_t i;
  /* Like tremove: the default position is #t (which can be 0, so a[0] is
   * removed), and an explicit position is valid in [0, #t]. */
  if (pos != len && (uint64_t)pos - 1u > (uint64_t)len)
    lnc_runtime_error(S, "bad argument #2 to 'remove' (position out of bounds)");
  v = lnc_gettable(S, t, lnc_intv(pos));
  for (i = pos; i < len; i++) lnc_settable(S, t, lnc_intv(i), lnc_gettable(S, t, lnc_intv(i + 1)));
  lnc_settable(S, t, lnc_intv(i), lnc_nilv());  /* i == max(pos, #t), like the reference */
  return lnc_ret1(out, outcap, v);
}

static int lib_tbl_move(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value a1 = lnc_arg(args, nargs, 1);
  int64_t f = lnc_checkint(S, args, nargs, 2);
  int64_t e = lnc_checkint(S, args, nargs, 3);
  int64_t t = lnc_checkint(S, args, nargs, 4);
  lnc_value a2 = lnc_arg(args, nargs, 5);
  if (a1.tag != LNC_TTABLE)
    lnc_runtime_error(S, "bad argument #1 to 'move' (table expected, got %s)", lnc_objtypename(S, a1));
  if (a2.tag == LNC_TNIL) a2 = a1;
  else if (a2.tag != LNC_TTABLE)
    lnc_runtime_error(S, "bad argument #5 to 'move' (table expected, got %s)", lnc_objtypename(S, a2));
  if (e >= f) {  /* otherwise, nothing to move */
    int64_t n, i;
    if (!(f > 0 || e < INT64_MAX + f))
      lnc_runtime_error(S, "bad argument #3 to 'move' (too many elements to move)");
    n = e - f + 1;  /* number of elements to move */
    if (!(t <= INT64_MAX - n + 1))
      lnc_runtime_error(S, "bad argument #4 to 'move' (destination wrap around)");
    if (t > e || t <= f || a1.u.gc != a2.u.gc) {
      for (i = 0; i < n; i++) {
        /* root the value: rawset may grow the table and collect it */
        lnc_value v = lnc_gettable(S, a1, lnc_intv(f + i));
        lnc_pushroot(S, v);
        lnc_settable(S, a2, lnc_intv(t + i), v);
        lnc_poproot(S);
      }
    } else {  /* overlapping ranges: copy backwards */
      for (i = n - 1; i >= 0; i--) {
        lnc_value v = lnc_gettable(S, a1, lnc_intv(f + i));
        lnc_pushroot(S, v);
        lnc_settable(S, a2, lnc_intv(t + i), v);
        lnc_poproot(S);
      }
    }
  }
  return lnc_ret1(out, outcap, a2);
}

static int lib_tbl_concat(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value t = lnc_arg(args, nargs, 1);
  lnc_value sepv = lnc_arg(args, nargs, 2);
  const char *sep = "";
  size_t seplen = 0;
  int64_t i = (nargs >= 3 && lnc_arg(args, nargs, 3).tag != LNC_TNIL) ? lnc_checkint(S, args, nargs, 3) : 1;
  int64_t j = (nargs >= 4 && lnc_arg(args, nargs, 4).tag != LNC_TNIL) ? lnc_checkint(S, args, nargs, 4) : lnc_len_check(S, t, 1);
  size_t cap = 64, len = 0;
  char *buf;
  int64_t k;
  lnc_value r;
  if (t.tag != LNC_TTABLE) lnc_runtime_error(S, "bad argument #1 to 'concat' (table expected, got %s)", lnc_objtypename(S, t));
  if (sepv.tag == LNC_TSTR) { sep = ((lnc_str *)sepv.u.gc)->data; seplen = ((lnc_str *)sepv.u.gc)->len; }
  else if (sepv.tag != LNC_TNIL) lnc_runtime_error(S, "bad argument #2 to 'concat' (string expected)");
  buf = (char *)malloc(cap);
  if (!buf) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
  /* Iterate to `j` without k++ past it: with j == math.maxinteger the
   * increment would wrap to math.mininteger and the loop would never end. */
  for (k = i; i <= j; k++) {
    lnc_value v = lnc_gettable(S, t, lnc_intv(k));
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
    if (k == j) break;
  }
  r = lnc_newstr(S, buf, len);
  free(buf);
  return lnc_ret1(out, outcap, r);
}

static int lib_tbl_unpack(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value t = lnc_arg(args, nargs, 1);
  int64_t i = (nargs >= 2 && lnc_arg(args, nargs, 2).tag != LNC_TNIL) ? lnc_checkint(S, args, nargs, 2) : 1;
  int64_t j = (nargs >= 3 && lnc_arg(args, nargs, 3).tag != LNC_TNIL) ? lnc_checkint(S, args, nargs, 3) : lnc_len_check(S, t, 1);
  uint64_t n;
  int k = 0;
  if (i > j) return 0;  /* empty range */
  n = (uint64_t)j - (uint64_t)i;  /* number of elements minus 1 (no overflow) */
  /* The reference also fails when the results cannot fit the stack
   * (lua_checkstack), which is what makes unpack(t, 1, maxinteger) an
   * error rather than a short read. */
  if (n >= (uint64_t)INT_MAX || n + 1 > (uint64_t)(S->stacksize - S->stacktop))
    lnc_runtime_error(S, "too many results to unpack");
  for (; i <= j && k < outcap; i++, k++) out[k] = lnc_gettable(S, t, lnc_intv(i));
  return k;
}

static int lib_tbl_pack(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value t = lnc_newtable(S);
  int i;
  lnc_pushroot(S, t);
  for (i = 1; i <= nargs; i++) lnc_rawset(S, t, lnc_intv(i), args[i - 1]);
  {
    /* the key is a fresh string: root it across the insertion, which may
     * grow the table and run the GC */
    lnc_value k = lnc_newstr_c(S, "n");
    lnc_pushroot(S, k);
    lnc_rawset(S, t, k, lnc_intv(nargs));
    lnc_poproot(S);
  }
  lnc_poproot(S);
  return lnc_ret1(out, outcap, t);
}

static int lnc_sort_lt(lnc_state *S, lnc_value cmpfun, lnc_value a, lnc_value b) {
  if (cmpfun.tag != LNC_TNIL) {
    /* One spare slot for __call insertion. */
    lnc_value base[4];
    int r;
    base[0] = cmpfun; base[1] = a; base[2] = b;
    lnc_inctny(S);   /* the comparator cannot yield (reference rule) */
    lnc_call(S, base, 2, 1);
    lnc_dectny(S);
    r = lnc_truthy(base[0]);
    return r;
  }
  return lnc_lt(S, a, b);
}

static void sort_set2(lnc_state *S, lnc_value t, int64_t i, int64_t j) {
  lnc_value a = lnc_gettable(S, t, lnc_intv(i));
  lnc_value b = lnc_gettable(S, t, lnc_intv(j));
  lnc_settable(S, t, lnc_intv(i), b);
  lnc_settable(S, t, lnc_intv(j), a);
}

/* Partition [lo, up] around the pivot a[up - 1].  The checks against the
 * pivot's bounds detect an inconsistent order function, like the reference
 * (the manual makes behavior undefined when the comparator changes the
 * table, so the pivot is the only value kept rooted). */
static int64_t sort_partition(lnc_state *S, lnc_value t, int64_t lo, int64_t up, lnc_value cmpfun) {
  int64_t i = lo;     /* will be incremented before first use */
  int64_t j = up - 1;  /* will be decremented before first use */
  lnc_value pivot = lnc_gettable(S, t, lnc_intv(up - 1));
  lnc_pushroot(S, pivot);
  for (;;) {
    /* repeat ++i while a[i] < P */
    while (lnc_sort_lt(S, cmpfun, lnc_gettable(S, t, lnc_intv(++i)), pivot)) {
      if (i == up - 1)  /* a[i] < P but a[up - 1] == P ?? */
        lnc_runtime_error(S, "invalid order function for sorting");
    }
    /* repeat --j while P < a[j] */
    while (lnc_sort_lt(S, cmpfun, pivot, lnc_gettable(S, t, lnc_intv(--j)))) {
      if (j < i)  /* j < i but a[j] > P ?? */
        lnc_runtime_error(S, "invalid order function for sorting");
    }
    if (j < i) {  /* no elements out of place? */
      sort_set2(S, t, up - 1, i);  /* swap pivot with a[i] */
      lnc_poproot(S);
      return i;
    }
    sort_set2(S, t, i, j);  /* restore the invariant and repeat */
  }
}

/* Quicksort with the reference's pivot choice (the middle element; the
 * reference only randomizes very large, repeatedly unbalanced ranges). */
static void sort_aux(lnc_state *S, lnc_value t, int64_t lo, int64_t up, lnc_value cmpfun) {
  while (lo < up) {  /* tail recursion on the larger interval */
    int64_t p;
    lnc_value vlo = lnc_gettable(S, t, lnc_intv(lo));
    lnc_value vup = lnc_gettable(S, t, lnc_intv(up));
    if (lnc_sort_lt(S, cmpfun, vup, vlo)) sort_set2(S, t, lo, up);
    if (up - lo == 1) return;  /* only 2 elements */
    p = (lo + up) / 2;  /* middle element is a good pivot */
    {
      lnc_value vp = lnc_gettable(S, t, lnc_intv(p));
      lnc_value vl = lnc_gettable(S, t, lnc_intv(lo));
      if (lnc_sort_lt(S, cmpfun, vp, vl)) sort_set2(S, t, p, lo);
      else {
        lnc_value vu = lnc_gettable(S, t, lnc_intv(up));
        if (lnc_sort_lt(S, cmpfun, vu, vp)) sort_set2(S, t, p, up);
      }
    }
    if (up - lo == 2) return;  /* only 3 elements */
    sort_set2(S, t, p, up - 1);  /* swap pivot with a[up - 1] */
    p = sort_partition(S, t, lo, up, cmpfun);
    if (p - lo < up - p) {  /* lower interval is smaller? */
      sort_aux(S, t, lo, p - 1, cmpfun);
      lo = p + 1;
    } else {
      sort_aux(S, t, p + 1, up, cmpfun);
      up = p - 1;
    }
  }
}

static int lib_tbl_sort(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value t = lnc_arg(args, nargs, 1);
  lnc_value cmpfun = lnc_arg(args, nargs, 2);
  int64_t n;
  (void)out; (void)outcap;
  if (t.tag != LNC_TTABLE)
    lnc_argerror(S, 1, "table expected, got %s", lnc_objtypename(S, t));
  n = lnc_len_check(S, t, 1);
  if (cmpfun.tag != LNC_TNIL && cmpfun.tag != LNC_TFUNC)
    lnc_argerror(S, 2, "function expected, got %s", lnc_objtypename(S, cmpfun));
  if (n > 1) {
    if (!(n < INT_MAX)) lnc_argerror(S, 1, "array too big");
    sort_aux(S, t, 1, n, cmpfun);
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
  if (nargs < 1) lnc_runtime_error(S, "bad argument #1 to 'math.max' (value expected)");
  for (i = 2; i <= nargs; i++) {
    if (lnc_lt(S, m, args[i - 1])) m = args[i - 1];
  }
  return lnc_ret1(out, outcap, m);
}

static int lib_math_min(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value m = lnc_arg(args, nargs, 1);
  int i;
  if (nargs < 1) lnc_runtime_error(S, "bad argument #1 to 'math.min' (value expected)");
  for (i = 2; i <= nargs; i++) {
    if (lnc_lt(S, args[i - 1], m)) m = args[i - 1];
  }
  return lnc_ret1(out, outcap, m);
}

static int lib_math_sqrt(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  return lnc_ret1(out, outcap, lnc_numv(sqrt(lnc_checknum(S, args, nargs, 1))));
}

/* ---------------- math library: trigonometry and friends ---------------- */

/* M_PI is not guaranteed by C99, so the value is spelled out. */
#define LNC_PI 3.141592653589793238462643383279502884

static int lib_math_sin(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  return lnc_ret1(out, outcap, lnc_numv(sin(lnc_checknum(S, args, nargs, 1))));
}

static int lib_math_cos(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  return lnc_ret1(out, outcap, lnc_numv(cos(lnc_checknum(S, args, nargs, 1))));
}

static int lib_math_tan(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  return lnc_ret1(out, outcap, lnc_numv(tan(lnc_checknum(S, args, nargs, 1))));
}

static int lib_math_asin(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  return lnc_ret1(out, outcap, lnc_numv(asin(lnc_checknum(S, args, nargs, 1))));
}

static int lib_math_acos(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  return lnc_ret1(out, outcap, lnc_numv(acos(lnc_checknum(S, args, nargs, 1))));
}

static int lib_math_atan(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  double y = lnc_checknum(S, args, nargs, 1);
  lnc_value x = lnc_arg(args, nargs, 2);
  if (x.tag == LNC_TNIL) return lnc_ret1(out, outcap, lnc_numv(atan(y)));
  return lnc_ret1(out, outcap, lnc_numv(atan2(y, lnc_checknum(S, args, nargs, 2))));
}

static int lib_math_exp(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  return lnc_ret1(out, outcap, lnc_numv(exp(lnc_checknum(S, args, nargs, 1))));
}

static int lib_math_log(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  double x = lnc_checknum(S, args, nargs, 1);
  lnc_value bv = lnc_arg(args, nargs, 2);
  double base;
  if (bv.tag == LNC_TNIL) return lnc_ret1(out, outcap, lnc_numv(log(x)));
  base = lnc_checknum(S, args, nargs, 2);
  if (base == 2.0) return lnc_ret1(out, outcap, lnc_numv(log2(x)));
  if (base == 10.0) return lnc_ret1(out, outcap, lnc_numv(log10(x)));
  return lnc_ret1(out, outcap, lnc_numv(log(x) / log(base)));
}

static int lib_math_deg(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  return lnc_ret1(out, outcap, lnc_numv(lnc_checknum(S, args, nargs, 1) * (180.0 / LNC_PI)));
}

static int lib_math_rad(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  return lnc_ret1(out, outcap, lnc_numv(lnc_checknum(S, args, nargs, 1) * (LNC_PI / 180.0)));
}

static int lib_math_modf(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value v = lnc_arg(args, nargs, 1);
  if (v.tag == LNC_TINT) {
    /* the number is its own integer part */
    if (outcap >= 1) out[0] = v;
    if (outcap >= 2) out[1] = lnc_numv(0.0);
    return outcap < 2 ? outcap : 2;
  } else {
    double n = lnc_checknum(S, args, nargs, 1);
    /* integer part rounds toward zero; the fraction needs the inf test */
    double ip = (n < 0) ? ceil(n) : floor(n);
    /* Like the reference's pushnumint: the integer part is an integer value
     * when it is exactly representable, a float otherwise (inf, huge). */
    if (outcap >= 1) out[0] = (ip >= -9223372036854775808.0 && ip < 9223372036854775808.0)
      ? lnc_intv((int64_t)ip) : lnc_numv(ip);
    if (outcap >= 2) out[1] = lnc_numv((n == ip) ? 0.0 : (n - ip));
    return outcap < 2 ? outcap : 2;
  }
}

static int lib_math_ult(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  int64_t a = lnc_checkint(S, args, nargs, 1);
  int64_t b = lnc_checkint(S, args, nargs, 2);
  return lnc_ret1(out, outcap, lnc_boolv((uint64_t)a < (uint64_t)b));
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

/* ---------------- math.random: xoshiro256**, like the reference -------- */
/* The same algorithm and seeding as lmathlib.c: a seeded sequence is
 * identical to the reference's, which programs may rely on.  The state
 * lives in the registry (keys 2..5) so it belongs to one lnc_state, like
 * the reference's global_State: two states on two threads never share a
 * sequence (it used to be a process-wide static). */

#define LNC_RAND_REG 2

static uint64_t lnc_rotl64(uint64_t x, int n) {
  return (x << n) | (x >> (64 - n));
}

static uint64_t lnc_nextrand(uint64_t *state) {
  uint64_t state0 = state[0], state1 = state[1];
  uint64_t state2 = state[2] ^ state0;
  uint64_t state3 = state[3] ^ state1;
  uint64_t res = lnc_rotl64(state1 * 5, 7) * 9;
  state[0] = state0 ^ state3;
  state[1] = state1 ^ state2;
  state[2] = state2 ^ (state1 << 17);
  state[3] = lnc_rotl64(state3, 45);
  return res;
}

/* 53 significant bits, as a float in [0,1) */
static double lnc_i2d(uint64_t x) {
  return (double)(x >> 11) * (0.5 / 4503599627370496.0);  /* 2^-53 */
}

static void lnc_randstore(lnc_state *S, const uint64_t s[4]) {
  int i;
  for (i = 0; i < 4; i++) {
    lnc_rawset(S, lnc_tablev(S->registry), lnc_intv(LNC_RAND_REG + i), lnc_intv((int64_t)s[i]));
  }
}

static void lnc_setseed(uint64_t *state, uint64_t n1, uint64_t n2) {
  int i;
  state[0] = n1;
  state[1] = 0xff;  /* avoid a zero state */
  state[2] = n2;
  state[3] = 0;
  for (i = 0; i < 16; i++) lnc_nextrand(state);
}

static void lnc_randload(lnc_state *S, uint64_t s[4]) {
  int i;
  int seeded = 0;
  for (i = 0; i < 4; i++) {
    lnc_value v = lnc_rawget(S, lnc_tablev(S->registry), lnc_intv(LNC_RAND_REG + i));
    if (v.tag == LNC_TINT) {
      s[i] = (uint64_t)v.u.i;
      if (i == 0) seeded = 1;
    } else {
      s[i] = (i == 1) ? 0xffu : 0u;
    }
  }
  if (!seeded) {
    /* First use: the reference seeds from the time and the state address. */
    lnc_setseed(s, (uint64_t)time(NULL), (uint64_t)(size_t)S);
    lnc_randstore(S, s);
  }
}

static uint64_t lnc_project(uint64_t ran, uint64_t n, uint64_t *state) {
  if ((n & (n + 1)) == 0) return ran & n;  /* n + 1 is a power of 2 */
  {
    uint64_t lim = n;
    lim |= lim >> 1; lim |= lim >> 2; lim |= lim >> 4; lim |= lim >> 8;
    lim |= lim >> 16; lim |= lim >> 32;
    while ((ran &= lim) > n) ran = lnc_nextrand(state);
    return ran;
  }
}

static int lib_math_random(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  uint64_t rs[4];
  uint64_t rv;
  int64_t low = 1, up;
  lnc_randload(S, rs);
  rv = lnc_nextrand(rs);
  switch (nargs) {
    case 0:
      lnc_randstore(S, rs);
      return lnc_ret1(out, outcap, lnc_numv(lnc_i2d(rv)));
    case 1:
      up = lnc_checkint(S, args, nargs, 1);
      if (up == 0) { lnc_randstore(S, rs); return lnc_ret1(out, outcap, lnc_intv((int64_t)rv)); }
      break;
    case 2:
      low = lnc_checkint(S, args, nargs, 1);
      up = lnc_checkint(S, args, nargs, 2);
      break;
    default:
      lnc_runtime_error(S, "wrong number of arguments");
      return 0;
  }
  if (low > up) lnc_runtime_error(S, "bad argument #1 to 'random' (interval is empty)");
  {
    uint64_t p = lnc_project(rv, (uint64_t)up - (uint64_t)low, rs);
    lnc_randstore(S, rs);
    return lnc_ret1(out, outcap, lnc_intv((int64_t)(p + (uint64_t)low)));
  }
}

static int lib_math_randomseed(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  uint64_t rs[4];
  int64_t n1, n2;
  if (nargs < 1) {
    n1 = (int64_t)time(NULL);
    n2 = (int64_t)(size_t)S;
  } else {
    n1 = lnc_checkint(S, args, nargs, 1);
    n2 = (nargs >= 2 && args[1].tag != LNC_TNIL) ? lnc_checkint(S, args, nargs, 2) : 0;
  }
  lnc_setseed(rs, (uint64_t)n1, (uint64_t)n2);
  lnc_randstore(S, rs);
  if (outcap >= 1) out[0] = lnc_intv(n1);
  if (outcap >= 2) out[1] = lnc_intv(n2);
  return outcap < 2 ? outcap : 2;
}

/* ---------------- string.pack / unpack / packsize ---------------- */

#define LNC_MAXINTSIZE 16
#define LNC_NB CHAR_BIT
#define LNC_MC ((1 << LNC_NB) - 1)
#define LNC_SZINT ((int)sizeof(int64_t))
#define LNC_PACKPADBYTE 0x00

typedef struct {
  lnc_state *S;
  const char *name;  /* for argument error messages */
  int islittle;
  int maxalign;
} lnc_packheader;

typedef enum {
  LNC_KINT, LNC_KUINT, LNC_KFLOAT, LNC_KNUMBER, LNC_KDOUBLE,
  LNC_KCHAR, LNC_KSTRING, LNC_KZSTR, LNC_KPADDING, LNC_KPADDALIGN, LNC_KNOP
} lnc_koption;

static int lnc_native_little(void) {
  union { int dummy; char little; } u;
  u.dummy = 1;
  return u.little;
}

static int pack_digit(int c) { return '0' <= c && c <= '9'; }

static int pack_getnum(lnc_state *S, const char **fmt, int df) {
  (void)S;
  if (!pack_digit(**fmt)) return df;
  {
    int a = 0;
    do {
      a = a * 10 + (*((*fmt)++) - '0');
    } while (pack_digit(**fmt) && a <= (INT_MAX - 9) / 10);
    return a;
  }
}

static int pack_getnumlimit(lnc_state *S, const char **fmt, int df) {
  int sz = pack_getnum(S, fmt, df);
  if (sz > LNC_MAXINTSIZE || sz <= 0)
    lnc_runtime_error(S, "integral size (%d) out of limits [1,%d]", sz, LNC_MAXINTSIZE);
  return sz;
}

static void pack_initheader(lnc_state *S, lnc_packheader *h, const char *name) {
  h->S = S;
  h->name = name;
  h->islittle = lnc_native_little();
  h->maxalign = 1;
}

static lnc_koption pack_getoption(lnc_packheader *h, const char **fmt, int *size) {
  struct cD { char c; union { double d; void *p; long l; long long ll; } u; };
  lnc_state *S = h->S;
  int opt = *((*fmt)++);
  *size = 0;
  switch (opt) {
    case 'b': *size = (int)sizeof(char); return LNC_KINT;
    case 'B': *size = (int)sizeof(char); return LNC_KUINT;
    case 'h': *size = (int)sizeof(short); return LNC_KINT;
    case 'H': *size = (int)sizeof(short); return LNC_KUINT;
    case 'l': *size = (int)sizeof(long); return LNC_KINT;
    case 'L': *size = (int)sizeof(long); return LNC_KUINT;
    case 'j': *size = (int)sizeof(int64_t); return LNC_KINT;
    case 'J': *size = (int)sizeof(int64_t); return LNC_KUINT;
    case 'T': *size = (int)sizeof(size_t); return LNC_KUINT;
    case 'f': *size = (int)sizeof(float); return LNC_KFLOAT;
    case 'n': *size = (int)sizeof(double); return LNC_KNUMBER;
    case 'd': *size = (int)sizeof(double); return LNC_KDOUBLE;
    case 'i': *size = pack_getnumlimit(S, fmt, (int)sizeof(int)); return LNC_KINT;
    case 'I': *size = pack_getnumlimit(S, fmt, (int)sizeof(int)); return LNC_KUINT;
    case 's': *size = pack_getnumlimit(S, fmt, (int)sizeof(size_t)); return LNC_KSTRING;
    case 'c':
      *size = pack_getnum(S, fmt, -1);
      if (*size == -1) lnc_runtime_error(S, "missing size for format option 'c'");
      return LNC_KCHAR;
    case 'z': return LNC_KZSTR;
    case 'x': *size = 1; return LNC_KPADDING;
    case 'X': return LNC_KPADDALIGN;
    case ' ': break;
    case '<': h->islittle = 1; break;
    case '>': h->islittle = 0; break;
    case '=': h->islittle = lnc_native_little(); break;
    case '!': {
      const int maxalign = (int)offsetof(struct cD, u);
      h->maxalign = pack_getnumlimit(S, fmt, maxalign);
      break;
    }
    default: lnc_runtime_error(S, "invalid format option '%c'", opt);
  }
  return LNC_KNOP;
}

static lnc_koption pack_getdetails(lnc_packheader *h, size_t totalsize,
                                   const char **fmt, int *psize, int *ntoalign) {
  lnc_state *S = h->S;
  lnc_koption opt = pack_getoption(h, fmt, psize);
  int align = *psize;  /* usually, alignment follows size */
  if (opt == LNC_KPADDALIGN) {  /* 'X' gets alignment from following option */
    if (**fmt == '\0' || pack_getoption(h, fmt, &align) == LNC_KCHAR || align == 0)
      lnc_runtime_error(S, "bad argument #1 to '%s' (invalid next option for option 'X')", h->name);
  }
  if (align <= 1 || opt == LNC_KCHAR)  /* need no alignment? */
    *ntoalign = 0;
  else {
    if (align > h->maxalign)  /* enforce maximum alignment */
      align = h->maxalign;
    if ((align & (align - 1)) != 0)  /* not a power of 2? */
      lnc_runtime_error(S, "bad argument #1 to '%s' (format asks for alignment not power of 2)", h->name);
    *ntoalign = (align - (int)(totalsize & (align - 1))) & (align - 1);
  }
  return opt;
}

/* Pack integer 'n' with 'size' bytes: sign extension beyond an int64. */
static void packint(char *buff, uint64_t n, int islittle, int size, int neg) {
  int i;
  buff[islittle ? 0 : size - 1] = (char)(n & LNC_MC);  /* first byte */
  for (i = 1; i < size; i++) {
    n >>= LNC_NB;
    buff[islittle ? i : size - 1 - i] = (char)(n & LNC_MC);
  }
  if (neg && size > LNC_SZINT) {  /* negative number needs sign extension? */
    for (i = LNC_SZINT; i < size; i++)
      buff[islittle ? i : size - 1 - i] = (char)LNC_MC;
  }
}

/* Copy 'size' bytes correcting endianness when needed. */
static void copywithendian(char *dest, const char *src, int size, int islittle) {
  if (islittle == lnc_native_little())
    memcpy(dest, src, (size_t)size);
  else {
    dest += size - 1;
    while (size-- != 0) *(dest--) = *(src++);
  }
}

/* First pass: validate every argument and compute the exact result size. */
static size_t pack_totalsize(lnc_packheader *h, const char *fmt, lnc_value *args, int nargs) {
  lnc_state *S = h->S;
  size_t totalsize = 0;
  int arg = 1;
  while (*fmt != '\0') {
    int size, ntoalign;
    lnc_koption opt = pack_getdetails(h, totalsize, &fmt, &size, &ntoalign);
    arg++;
    switch (opt) {
      case LNC_KINT: {
        int64_t n = lnc_checkint(S, args, nargs, arg);
        if (size < LNC_SZINT) {  /* need overflow check? */
          int64_t lim = (int64_t)1 << ((size * LNC_NB) - 1);
          if (!(-lim <= n && n < lim))
            lnc_runtime_error(S, "bad argument #%d to 'pack' (integer overflow)", arg);
        }
        break;
      }
      case LNC_KUINT: {
        int64_t n = lnc_checkint(S, args, nargs, arg);
        if (size < LNC_SZINT)  /* need overflow check? */
          if (!((uint64_t)n < ((uint64_t)1 << (size * LNC_NB))))
            lnc_runtime_error(S, "bad argument #%d to 'pack' (unsigned overflow)", arg);
        break;
      }
      case LNC_KFLOAT: case LNC_KNUMBER: case LNC_KDOUBLE:
        lnc_checknum(S, args, nargs, arg);
        break;
      case LNC_KCHAR: {
        if (lnc_checkstr(S, args, nargs, arg)->len > (size_t)size)
          lnc_runtime_error(S, "bad argument #%d to 'pack' (string longer than given size)", arg);
        break;
      }
      case LNC_KSTRING: {
        size_t len = lnc_checkstr(S, args, nargs, arg)->len;
        if (!(size >= (int)sizeof(size_t) || len < ((size_t)1 << (size * LNC_NB))))
          lnc_runtime_error(S, "bad argument #%d to 'pack' (string length does not fit in given size)", arg);
        if (len > (size_t)INT_MAX - totalsize)
          lnc_runtime_error(S, "bad argument #1 to 'pack' (format result too large)");
        totalsize += len;
        break;
      }
      case LNC_KZSTR: {
        lnc_str *s = lnc_checkstr(S, args, nargs, arg);
        if (strlen(s->data) != s->len)
          lnc_runtime_error(S, "bad argument #%d to 'pack' (string contains zeros)", arg);
        if (s->len + 1 > (size_t)INT_MAX - totalsize)
          lnc_runtime_error(S, "bad argument #1 to 'pack' (format result too large)");
        totalsize += s->len + 1;
        break;
      }
      case LNC_KPADDING: case LNC_KPADDALIGN: case LNC_KNOP:
        arg--;  /* these options take no argument */
        break;
    }
    /* MAXSIZE in the reference is INT_MAX, not SIZE_MAX: a result that does
     * not fit a Lua string is rejected even on a 64-bit host. */
    if ((size_t)ntoalign + (size_t)size > (size_t)INT_MAX - totalsize)
      lnc_runtime_error(S, "bad argument #1 to 'pack' (format result too large)");
    totalsize += (size_t)ntoalign + (size_t)size;
  }
  return totalsize;
}

/* Second pass: everything was validated, so only writes happen here. */
static void pack_fill(lnc_packheader *h, const char *fmt, lnc_value *args, int nargs, char *buf) {
  lnc_state *S = h->S;
  size_t pos = 0;
  int arg = 1;
  while (*fmt != '\0') {
    int size, ntoalign;
    lnc_koption opt = pack_getdetails(h, pos, &fmt, &size, &ntoalign);
    while (ntoalign-- > 0) buf[pos++] = LNC_PACKPADBYTE;
    arg++;
    switch (opt) {
      case LNC_KINT: {
        int64_t n = lnc_checkint(S, args, nargs, arg);
        packint(buf + pos, (uint64_t)n, h->islittle, size, (n < 0));
        break;
      }
      case LNC_KUINT: {
        int64_t n = lnc_checkint(S, args, nargs, arg);
        packint(buf + pos, (uint64_t)n, h->islittle, size, 0);
        break;
      }
      case LNC_KFLOAT: {
        float f = (float)lnc_checknum(S, args, nargs, arg);
        copywithendian(buf + pos, (const char *)&f, (int)sizeof(f), h->islittle);
        break;
      }
      case LNC_KNUMBER: {
        double f = lnc_checknum(S, args, nargs, arg);
        copywithendian(buf + pos, (const char *)&f, (int)sizeof(f), h->islittle);
        break;
      }
      case LNC_KDOUBLE: {
        double f = lnc_checknum(S, args, nargs, arg);
        copywithendian(buf + pos, (const char *)&f, (int)sizeof(f), h->islittle);
        break;
      }
      case LNC_KCHAR: {
        lnc_str *s = lnc_checkstr(S, args, nargs, arg);
        memcpy(buf + pos, s->data, s->len);
        memset(buf + pos + s->len, LNC_PACKPADBYTE, (size_t)size - s->len);
        break;
      }
      case LNC_KSTRING: {
        lnc_str *s = lnc_checkstr(S, args, nargs, arg);
        packint(buf + pos, (uint64_t)s->len, h->islittle, size, 0);
        memcpy(buf + pos + size, s->data, s->len);
        pos += s->len;  /* the string body is not part of the option size */
        break;
      }
      case LNC_KZSTR: {
        lnc_str *s = lnc_checkstr(S, args, nargs, arg);
        memcpy(buf + pos, s->data, s->len);
        buf[pos + s->len] = '\0';
        pos += s->len + 1;
        break;
      }
      case LNC_KPADDING: buf[pos] = LNC_PACKPADBYTE; arg--; break;
      case LNC_KPADDALIGN: case LNC_KNOP: arg--; break;
    }
    pos += (size_t)size;
  }
}

static int lib_str_pack(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_packheader h;
  lnc_str *fmt = lnc_checkstr(S, args, nargs, 1);
  size_t total;
  char *buf;
  lnc_value r;
  pack_initheader(S, &h, "pack");
  total = pack_totalsize(&h, fmt->data, args, nargs);
  buf = (char *)malloc(total > 0 ? total : 1);
  if (!buf) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
  pack_fill(&h, fmt->data, args, nargs, buf);
  r = lnc_newstr(S, buf, total);
  free(buf);
  return lnc_ret1(out, outcap, r);
}

static int lib_str_packsize(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_packheader h;
  lnc_str *fmt = lnc_checkstr(S, args, nargs, 1);
  size_t totalsize = 0;
  const char *f = fmt->data;
  pack_initheader(S, &h, "packsize");
  while (*f != '\0') {
    int size, ntoalign;
    lnc_koption opt = pack_getdetails(&h, totalsize, &f, &size, &ntoalign);
    if (opt == LNC_KSTRING || opt == LNC_KZSTR)
      lnc_runtime_error(S, "bad argument #1 to 'packsize' (variable-length format)");
    size += ntoalign;  /* total space used by option */
    if ((size_t)size > (size_t)INT_MAX - totalsize)
      lnc_runtime_error(S, "bad argument #1 to 'packsize' (format result too large)");
    totalsize += (size_t)size;
  }
  return lnc_ret1(out, outcap, lnc_intv((int64_t)totalsize));
}

/* Unpack an integer with 'size' bytes; sign-extend small sizes and reject
 * extra bytes that would not fit. */
static int64_t unpackint(lnc_state *S, const char *str, int islittle, int size, int issigned) {
  uint64_t res = 0;
  int i;
  int limit = (size <= LNC_SZINT) ? size : LNC_SZINT;
  for (i = limit - 1; i >= 0; i--) {
    res <<= LNC_NB;
    res |= (uint64_t)(unsigned char)str[islittle ? i : size - 1 - i];
  }
  if (size < LNC_SZINT) {  /* smaller than an int64? */
    if (issigned) {  /* needs sign extension? */
      uint64_t mask = (uint64_t)1 << (size * LNC_NB - 1);
      res = ((res ^ mask) - mask);
    }
  } else if (size > LNC_SZINT) {  /* must check unread bytes */
    int mask = (!issigned || (int64_t)res >= 0) ? 0 : LNC_MC;
    for (i = limit; i < size; i++) {
      if ((unsigned char)str[islittle ? i : size - 1 - i] != mask)
        lnc_runtime_error(S, "%d-byte integer does not fit into Lua Integer", size);
    }
  }
  return (int64_t)res;
}

static size_t pack_posrelatI(int64_t pos, size_t len) {
  if (pos > 0) return (size_t)pos;
  else if (pos == 0) return 1;
  else if (pos < -(int64_t)len) return 1;
  else return len + (size_t)pos + 1;
}

static int lib_str_unpack(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_packheader h;
  lnc_str *fmt = lnc_checkstr(S, args, nargs, 1);
  lnc_str *data = lnc_checkstr(S, args, nargs, 2);
  size_t ld = data->len;
  size_t pos = pack_posrelatI((nargs >= 3 && lnc_arg(args, nargs, 3).tag != LNC_TNIL)
    ? lnc_checkint(S, args, nargs, 3) : 1, ld) - 1;
  const char *f = fmt->data;
  int n = 0;  /* number of results */
  if (pos > ld) lnc_runtime_error(S, "bad argument #3 to 'unpack' (initial position out of string)");
  pack_initheader(S, &h, "unpack");
  while (*f != '\0') {
    int size, ntoalign;
    lnc_koption opt = pack_getdetails(&h, pos, &f, &size, &ntoalign);
    if (!((size_t)ntoalign + (size_t)size <= ld - pos))
      lnc_runtime_error(S, "bad argument #2 to 'unpack' (data string too short)");
    pos += (size_t)ntoalign;  /* skip alignment */
    n++;
    switch (opt) {
      case LNC_KINT: case LNC_KUINT: {
        int64_t res = unpackint(S, data->data + pos, h.islittle, size, (opt == LNC_KINT));
        if (n <= outcap) out[n - 1] = lnc_intv(res);
        break;
      }
      case LNC_KFLOAT: {
        float v;
        copywithendian((char *)&v, data->data + pos, (int)sizeof(v), h.islittle);
        if (n <= outcap) out[n - 1] = lnc_numv((double)v);
        break;
      }
      case LNC_KNUMBER: {
        double v;
        copywithendian((char *)&v, data->data + pos, (int)sizeof(v), h.islittle);
        if (n <= outcap) out[n - 1] = lnc_numv(v);
        break;
      }
      case LNC_KDOUBLE: {
        double v;
        copywithendian((char *)&v, data->data + pos, (int)sizeof(v), h.islittle);
        if (n <= outcap) out[n - 1] = lnc_numv(v);
        break;
      }
      case LNC_KCHAR: {
        if (n <= outcap) out[n - 1] = lnc_newstr(S, data->data + pos, (size_t)size);
        break;
      }
      case LNC_KSTRING: {
        size_t len = (size_t)unpackint(S, data->data + pos, h.islittle, size, 0);
        if (len > ld - pos - (size_t)size)
          lnc_runtime_error(S, "bad argument #2 to 'unpack' (data string too short)");
        if (n <= outcap) out[n - 1] = lnc_newstr(S, data->data + pos + size, len);
        pos += len;  /* skip string */
        break;
      }
      case LNC_KZSTR: {
        size_t len = strlen(data->data + pos);
        if (!(pos + len < ld))
          lnc_runtime_error(S, "bad argument #2 to 'unpack' (unfinished string for format 'z')");
        if (n <= outcap) out[n - 1] = lnc_newstr(S, data->data + pos, len);
        pos += len + 1;  /* skip string plus final '\0' */
        break;
      }
      case LNC_KPADDALIGN: case LNC_KPADDING: case LNC_KNOP:
        n--;  /* undo increment */
        break;
    }
    pos += (size_t)size;
  }
  if (n + 1 <= outcap) out[n] = lnc_intv((int64_t)pos + 1);  /* next position */
  n++;
  return n > outcap ? outcap : n;
}

/* ---------------- os library ---------------- */

static int lib_os_clock(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  (void)S; (void)args; (void)nargs;
  return lnc_ret1(out, outcap, lnc_numv((double)clock() / (double)CLOCKS_PER_SEC));
}

/* Field access for date tables, with the reference's rules: an absent
 * field uses the default (or is an error when it is negative), any other
 * non-integer value is an error, and the value must fit an int after the
 * delta. */
static int64_t os_getfield(lnc_state *S, lnc_value t, const char *key,
                           int64_t def, int64_t delta) {
  lnc_value k = lnc_newstr_c(S, key);
  lnc_value v, n;
  lnc_pushroot(S, k);
  v = lnc_gettable(S, t, k);
  lnc_poproot(S);
  if (v.tag != LNC_TNIL) {
    int ok = 0;
    int64_t res = 0;
    if (lnc_tonumber(v, &n)) {
      if (n.tag == LNC_TINT) { res = n.u.i; ok = 1; }
      else {
        double d = n.u.n;
        if (d >= -9223372036854775808.0 && d < 9223372036854775808.0) {
          res = (int64_t)d;
          if ((double)res == d) ok = 1;
        }
      }
    }
    if (!ok) lnc_runtime_error(S, "field '%s' is not an integer", key);
    if (!(res >= 0 ? res - delta <= INT_MAX : (int64_t)INT_MIN + delta <= res))
      lnc_runtime_error(S, "field '%s' is out-of-bound", key);
    return res - delta;
  }
  if (def < 0) lnc_runtime_error(S, "field '%s' missing in date table", key);
  return def;
}

static int os_getboolfield(lnc_state *S, lnc_value t, const char *key) {
  lnc_value k = lnc_newstr_c(S, key);
  lnc_value v;
  lnc_pushroot(S, k);
  v = lnc_gettable(S, t, k);
  lnc_poproot(S);
  if (v.tag == LNC_TNIL) return -1;  /* undefined */
  return lnc_truthy(v);
}

static void os_setfield(lnc_state *S, lnc_value t, const char *key, int value, int delta) {
  lnc_value k = lnc_newstr_c(S, key);
  lnc_pushroot(S, k);
  lnc_settable(S, t, k, lnc_intv((int64_t)value + delta));
  lnc_poproot(S);
}

static void os_setboolfield(lnc_state *S, lnc_value t, const char *key, int value) {
  lnc_value k;
  if (value < 0) return;  /* undefined: leave the field alone */
  k = lnc_newstr_c(S, key);
  lnc_pushroot(S, k);
  lnc_settable(S, t, k, lnc_boolv(value));
  lnc_poproot(S);
}

/* Write the (possibly normalized) fields back, like the reference. */
static void os_setallfields(lnc_state *S, lnc_value t, struct tm *stm) {
  os_setfield(S, t, "year", stm->tm_year, 1900);
  os_setfield(S, t, "month", stm->tm_mon, 1);
  os_setfield(S, t, "day", stm->tm_mday, 0);
  os_setfield(S, t, "hour", stm->tm_hour, 0);
  os_setfield(S, t, "min", stm->tm_min, 0);
  os_setfield(S, t, "sec", stm->tm_sec, 0);
  os_setfield(S, t, "yday", stm->tm_yday, 1);
  os_setfield(S, t, "wday", stm->tm_wday, 1);
  os_setboolfield(S, t, "isdst", stm->tm_isdst);
}

static int lib_os_time(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value t = lnc_arg(args, nargs, 1);
  if (t.tag == LNC_TNIL) return lnc_ret1(out, outcap, lnc_intv((int64_t)time(NULL)));
  if (t.tag != LNC_TTABLE)
    lnc_runtime_error(S, "bad argument #1 to 'time' (table expected, got %s)", lnc_objtypename(S, t));
  {
    struct tm tm;
    time_t res;
    memset(&tm, 0, sizeof(tm));
    tm.tm_year = (int)os_getfield(S, t, "year", -1, 1900);
    tm.tm_mon = (int)os_getfield(S, t, "month", -1, 1);
    tm.tm_mday = (int)os_getfield(S, t, "day", -1, 0);
    tm.tm_hour = (int)os_getfield(S, t, "hour", 12, 0);
    tm.tm_min = (int)os_getfield(S, t, "min", 0, 0);
    tm.tm_sec = (int)os_getfield(S, t, "sec", 0, 0);
    tm.tm_isdst = os_getboolfield(S, t, "isdst");
    res = mktime(&tm);
    if (res == (time_t)-1)
      lnc_runtime_error(S, "time result cannot be represented in this installation");
    os_setallfields(S, t, &tm);  /* normalized fields back into the table */
    return lnc_ret1(out, outcap, lnc_intv((int64_t)res));
  }
}

static int lib_os_getenv(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_str *s = lnc_checkstr(S, args, nargs, 1);
  const char *v = getenv(s->data);
  if (!v) return lnc_ret1(out, outcap, lnc_nilv());
  return lnc_ret1(out, outcap, lnc_newstr_c(S, v));
}

static int lib_os_exit(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  int code = 0;
  int close = 0;
  lnc_value v = lnc_arg(args, nargs, 1);
  (void)out; (void)outcap;
  if (v.tag == LNC_TBOOL) { close = v.u.b; code = v.u.b ? 0 : 1; }
  else if (v.tag == LNC_TINT) code = (int)v.u.i;
  else if (v.tag == LNC_TNUM) code = (int)v.u.n;
  if (nargs >= 2) close = lnc_truthy(lnc_arg(args, nargs, 2));
  if (close) {
    /* Runs pending finalizers; the state is gone afterwards. */
    lnc_closestate(S);
  } else {
    fflush(stdout);
  }
  exit(code);
  return 0;
}

/* Dynamic code loading in strict mode (G3.4 contract).
 *
 * A strict-AOT artifact contains no interpreter and no compiler, so it
 * cannot execute code produced at run time.  load/loadfile follow their
 * reference contract (nil plus a message for unusable code) instead of
 * being absent - a program that probes for them gets an explanation, not
 * "attempt to call a nil value" - and dofile, which raises in the
 * reference, raises here too.  Statically resolvable loads are a future
 * compiler feature (compile the literal chunk ahead of time), documented
 * in docs/contracts.md. */
/* Mode check on the first piece of a chunk: a binary chunk starts with ESC
 * (the PUC signature byte), everything else is text.  Mirrors the
 * reference messages for load/loadfile. */
static lnc_value lnc_load_mode_message(lnc_state *S, int is_bin,
                                       lnc_value mode) {
  static const char *text_prefix = "attempt to load a text chunk (mode is '";
  static const char *binary_prefix = "attempt to load a binary chunk (mode is '";
  static const char *suffix = "')";
  lnc_str *m = (lnc_str *)mode.u.gc;
  const char *prefix = is_bin ? binary_prefix : text_prefix;
  size_t plen = strlen(prefix), slen = strlen(suffix), n;
  char *buf;
  lnc_value result;
  if (m->len > SIZE_MAX - plen - slen) return lnc_newstr_c(S, "load mode is too long");
  n = plen + m->len + slen;
  buf = (char *)malloc(n ? n : 1);
  if (!buf) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
  memcpy(buf, prefix, plen);
  memcpy(buf + plen, m->data, m->len);
  memcpy(buf + plen + m->len, suffix, slen);
  lnc_pushroot(S, mode);
  result = lnc_newstr(S, buf, n);
  lnc_poproot(S);
  free(buf);
  return result;
}

static lnc_value lnc_load_mode_error_bytes(lnc_state *S, lnc_value mode,
                                           const char *data, size_t len) {
  lnc_str *m;
  int has_t = 0, has_b = 0, is_bin;
  /* luaL_checklstring, used by PUC's load/loadfile, accepts numbers by
   * converting them to strings.  Keep that behavior for mode values too. */
  if (lnc_isnum(mode)) mode = lnc_tostring(S, mode);
  if (mode.tag != LNC_TSTR) return lnc_nilv();
  m = (lnc_str *)mode.u.gc;
  has_t = memchr(m->data, 't', m->len) != NULL;
  has_b = memchr(m->data, 'b', m->len) != NULL;
  is_bin = len > 0 && (unsigned char)data[0] == 0x1b;
  if (is_bin && !has_b)
    return lnc_load_mode_message(S, 1, mode);
  if (!is_bin && !has_t)
    return lnc_load_mode_message(S, 0, mode);
  return lnc_nilv();
}

/* Collects a reader function's pieces into one source string (the
 * reference calls it until it returns nil).  A piece that is not a string
 * (or a number, which the reference accepts) yields nil plus a positioned
 * error message.  The mode is checked on the first non-empty piece so a
 * rejected reader is not drained (it may be infinite or error later). */
static lnc_value lnc_readchunks(lnc_state *S, lnc_value reader, lnc_value mode,
                                lnc_value *err) {
  char *buf = NULL;
  size_t len = 0, cap = 0;
  lnc_value result;
  int oldtop = S->stacktop;
  lnc_value *win;
  lnc_pushroot(S, reader);
  /* pcall's protected call needs a stack-resident function window so the
   * reader's results are not discarded as an out-of-stack C array. */
  win = lnc_stack_alloc(S, 1);
  for (;;) {
    lnc_value outs[2];
    lnc_value piece;
    int n;
    win[0] = reader;
    n = lnc_pcall(S, win, 1, outs, 2);
    S->stacktop = oldtop + 1;
    if (n < 1 || outs[0].tag != LNC_TBOOL || outs[0].u.b == 0) {
      /* A reader that raises propagates as load's nil,error result. */
      free(buf);
      S->stacktop = oldtop;
      lnc_poproot(S);
      *err = (n >= 2) ? outs[1] : lnc_nilv();
      return lnc_nilv();
    }
    piece = (n >= 2) ? outs[1] : lnc_nilv();
    if (piece.tag == LNC_TNIL) break;
    /* The reference's reader check is lua_isstring: numbers are accepted
     * and converted. */
    if (lnc_isnum(piece)) piece = lnc_tostring(S, piece);
    if (piece.tag != LNC_TSTR) {
      char msg[768];
      /* Called from the C load function: the Lua caller's line is the C
       * frame's callwhere (S->where is NULL while a C function runs). */
      const char *where = S->frames ? S->frames->callwhere : S->where;
      if (where) snprintf(msg, sizeof msg, "%s: reader function must return a string", where);
      else snprintf(msg, sizeof msg, "reader function must return a string");
      free(buf);
      S->stacktop = oldtop;
      lnc_poproot(S);
      *err = lnc_newstr_c(S, msg);
      return lnc_nilv();
    }
    {
      lnc_str *s = (lnc_str *)piece.u.gc;
      /* An empty string ends the reader, like the reference's
       * generic_reader (calls.lua read1 returns "" past the end). */
      if (s->len == 0) break;
      if (len == 0) {
        lnc_value merr;
        /* Numeric mode conversion can allocate and collect.  The reader's
         * piece is a C local, so keep its string alive while inspecting it. */
        lnc_pushroot(S, piece);
        merr = lnc_load_mode_error_bytes(S, mode, s->data, s->len);
        lnc_poproot(S);
        if (merr.tag != LNC_TNIL) {
          free(buf);
          S->stacktop = oldtop;
          lnc_poproot(S);
          *err = merr;
          return lnc_nilv();
        }
      }
      if (len + s->len + 1 > cap) {
        size_t ncap = (len + s->len + 1) * 2 + 64;
        char *nb = (char *)realloc(buf, ncap);
        if (!nb) { free(buf); lnc_poproot(S); fprintf(stderr, "luanc: out of memory\n"); exit(1); }
        buf = nb;
        cap = ncap;
      }
      memcpy(buf + len, s->data, s->len);
      len += s->len;
    }
  }
  S->stacktop = oldtop;
  lnc_poproot(S);
  result = lnc_newstr(S, buf ? buf : "", len);
  free(buf);
  return result;
}

/* Mode check after a chunk string is collected. */
static lnc_value lnc_load_mode_error(lnc_state *S, lnc_value mode, lnc_value chunk) {
  lnc_str *c;
  lnc_value result;
  if (chunk.tag != LNC_TSTR) return lnc_nilv();
  c = (lnc_str *)chunk.u.gc;
  /* loadfile keeps its freshly read source in a C local.  Root it before
   * lnc_load_mode_error_bytes converts a numeric mode and may collect. */
  lnc_pushroot(S, chunk);
  result = lnc_load_mode_error_bytes(S, mode, c->data, c->len);
  lnc_poproot(S);
  return result;
}

/* Policy preflight for Lua entry points.  Keep this before reader callbacks,
 * filesystem probes, or file reads.  Strict AOT retains its historical loader
 * diagnostic from lnc_load_dynamic. */
static lnc_value lnc_load_policy_error(lnc_state *S) {
#ifdef LNC_DYNAMIC
  if (S->load_policy == LNC_LOAD_NATIVE) return lnc_nilv();
  if (S->load_policy == LNC_LOAD_DISABLED)
    return lnc_newstr_c(S, "dynamic code loading is disabled by policy");
  if (S->load_policy == LNC_LOAD_INTERPRETER) {
#ifdef LNC_EXPERIMENTAL_IR_INTERP
    return lnc_nilv();
#else
    return lnc_newstr_c(S, "interpreter loading is not implemented");
#endif
  }
  if (S->load_policy == LNC_LOAD_JIT) {
#ifdef LNC_EXPERIMENTAL_IR_INTERP
    return lnc_nilv();
#else
    return lnc_newstr_c(S, "tiered JIT loading is not implemented on this target");
#endif
  }
  return lnc_newstr_c(S, "invalid dynamic code loading policy");
#else
  (void)S;
  return lnc_nilv();
#endif
}

static int lib_load(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap)
{
  lnc_value chunk = lnc_arg(args, nargs, 1);
  lnc_value name = lnc_arg(args, nargs, 2);
  lnc_value mode = lnc_arg(args, nargs, 3);
  lnc_value env = lnc_arg(args, nargs, 4);
  lnc_value vals[2], err = lnc_nilv();
  int chunk_rooted = 0;
  err = lnc_load_policy_error(S);
  if (err.tag != LNC_TNIL) {
    vals[0] = lnc_nilv(); vals[1] = err;
    return lnc_return(out, outcap, vals, 2);
  }
  /* An omitted env argument uses the globals table; an explicit nil is
   * kept as nil (the reference distinguishes the two). */
  if (nargs < 4) env = lnc_tablev(S->globals);
  if (chunk.tag == LNC_TFUNC) {
    lnc_value rerr = lnc_nilv();
    chunk = lnc_readchunks(S, chunk, mode, &rerr);
    if (chunk.tag != LNC_TSTR) {
      vals[0] = lnc_nilv();
      vals[1] = rerr;
      return lnc_return(out, outcap, vals, 2);
    }
    /* The reader result is now only a C local.  Root it before allocating a
     * default chunk name or running any further mode/loader work. */
    lnc_pushroot(S, chunk);
    chunk_rooted = 1;
    if (name.tag == LNC_TNIL) name = lnc_newstr_c(S, "=(load)");
  }
  if (chunk.tag != LNC_TSTR) {
    vals[0] = lnc_nilv();
    vals[1] = lnc_newstr_c(S, "bad argument #1 to 'load' (string expected)");
    if (chunk_rooted) lnc_poproot(S);
    return lnc_return(out, outcap, vals, 2);
  }
  if (!chunk_rooted) lnc_pushroot(S, chunk);
  {
    lnc_value merr = lnc_load_mode_error(S, mode, chunk);
    if (merr.tag != LNC_TNIL) {
      vals[0] = lnc_nilv();
      vals[1] = merr;
      lnc_poproot(S);
      return lnc_return(out, outcap, vals, 2);
    }
  }
  /* Loading can compile and run the collector; the source, name and env
   * are C locals here, so root them on the VM stack/roots for the call. */
  lnc_pushroot(S, name);
  lnc_pushroot(S, env);
  vals[0] = lnc_load_dynamic(S, chunk, name, env, &err);
  lnc_poproot(S);
  lnc_poproot(S);
  lnc_poproot(S);
  if (vals[0].tag == LNC_TFUNC) return lnc_return(out, outcap, vals, 1);
  vals[1] = err;
  return lnc_return(out, outcap, vals, 2);
}

/* Reads a file (or stdin when path is nil) into a fresh Lua string. */
static lnc_value lnc_readsource(lnc_state *S, lnc_value path)
{
  FILE *fp = stdin;
  char *buf = NULL;
  size_t len = 0, cap = 0;
  lnc_value result;
  if (path.tag == LNC_TSTR) {
    fp = fopen(((lnc_str *)path.u.gc)->data, "rb");
    if (!fp) return lnc_nilv();
  }
  for (;;) {
    size_t n;
    if (len + 4096 > cap) {
      char *nb;
      cap = cap ? cap * 2 : 8192;
      nb = (char *)realloc(buf, cap);
      if (!nb) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
      buf = nb;
    }
    n = fread(buf + len, 1, cap - len, fp);
    len += n;
    if (n == 0) break;
  }
  if (fp != stdin) fclose(fp);
  result = lnc_newstr(S, buf ? buf : "", len);
  free(buf);
  return result;
}

/* loadfile skips a leading '#' line (luaL_loadfilex): the line is blanked,
 * keeping the line count.  Returns `src` unchanged when there is no
 * shebang. */
static lnc_value lnc_strip_shebang(lnc_state *S, lnc_value src) {
  lnc_str *s = (lnc_str *)src.u.gc;
  size_t i;
  char *buf;
  lnc_value out;
  if (src.tag != LNC_TSTR || s->len == 0 || s->data[0] != '#') return src;
  for (i = 0; i < s->len && s->data[i] != '\n'; i++) {}
  buf = (char *)malloc(s->len);
  if (!buf) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
  memcpy(buf, s->data, s->len);
  memset(buf, ' ', i);
  lnc_pushroot(S, src);
  out = lnc_newstr(S, buf, s->len);
  lnc_poproot(S);
  free(buf);
  return out;
}

static int lib_loadfile(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap)
{
  lnc_value path = lnc_arg(args, nargs, 1);
  lnc_value mode = lnc_arg(args, nargs, 2);
  lnc_value env = lnc_arg(args, nargs, 3);
  lnc_value vals[2], err = lnc_nilv();
  err = lnc_load_policy_error(S);
  if (err.tag != LNC_TNIL) {
    vals[0] = lnc_nilv(); vals[1] = err;
    return lnc_return(out, outcap, vals, 2);
  }
  if (nargs < 3) env = lnc_tablev(S->globals);
  if (path.tag != LNC_TSTR && path.tag != LNC_TNIL) {
    vals[0] = lnc_nilv();
    vals[1] = lnc_newstr_c(S, "loadfile: file name expected");
    return lnc_return(out, outcap, vals, 2);
  }
  vals[0] = lnc_readsource(S, path);
  if (vals[0].tag != LNC_TSTR) {
    vals[0] = lnc_nilv();
    vals[1] = lnc_newstr_c(S, "cannot open file");
    return lnc_return(out, outcap, vals, 2);
  }
  vals[0] = lnc_strip_shebang(S, vals[0]);
  /* Keep file contents alive across chunk-name allocation and dynamic load. */
  lnc_pushroot(S, vals[0]);
  {
    lnc_value merr = lnc_load_mode_error(S, mode, vals[0]);
    if (merr.tag != LNC_TNIL) {
      vals[0] = lnc_nilv();
      vals[1] = merr;
      lnc_poproot(S);
      return lnc_return(out, outcap, vals, 2);
    }
  }
  {
    lnc_value p = lnc_arg(args, nargs, 1);
    lnc_value lname;
    char nb[1400];
    if (p.tag == LNC_TSTR) {
      const char *ps = ((lnc_str *)p.u.gc)->data;
      snprintf(nb, sizeof nb, "@%s", ps);
      lnc_pushroot(S, p);
      lname = lnc_newstr_c(S, nb);
      lnc_poproot(S);
    } else {
      lname = lnc_newstr_c(S, "=stdin");
    }
    lnc_pushroot(S, lname);
    vals[0] = lnc_load_dynamic(S, vals[0], lname, env, &err);
    lnc_poproot(S);
  }
  lnc_poproot(S);
  if (vals[0].tag == LNC_TFUNC) return lnc_return(out, outcap, vals, 1);
  vals[1] = err;
  return lnc_return(out, outcap, vals, 2);
}

static int lib_dofile(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap)
{
  lnc_value path = lnc_arg(args, nargs, 1);
  lnc_value env = lnc_arg(args, nargs, 2);
  lnc_value err = lnc_nilv();
  lnc_value src;
  err = lnc_load_policy_error(S);
  if (err.tag != LNC_TNIL) lnc_error(S, err);
  if (nargs < 2) env = lnc_tablev(S->globals);
  src = lnc_readsource(S, path);
  lnc_value f;
  if (src.tag != LNC_TSTR) {
    /* The reference reports the open failure instead of loading nothing. */
    char msg[300];
    if (path.tag == LNC_TSTR)
      snprintf(msg, sizeof msg, "cannot open %s", ((lnc_str *)path.u.gc)->data);
    else
      snprintf(msg, sizeof msg, "cannot read stdin");
    lnc_error(S, lnc_newstr_c(S, msg));
  }
  lnc_pushroot(S, src);
  {
    lnc_value lname;
    lnc_value loadsrc;
    if (path.tag == LNC_TSTR) {
      const char *ps = ((lnc_str *)path.u.gc)->data;
      char nb[1400];
      snprintf(nb, sizeof nb, "@%s", ps);
      lnc_pushroot(S, path);
      lname = lnc_newstr_c(S, nb);
      lnc_poproot(S);
    } else {
      lname = lnc_newstr_c(S, "=stdin");
    }
    loadsrc = lnc_strip_shebang(S, src);
    lnc_pushroot(S, loadsrc);
    lnc_pushroot(S, lname);
    f = lnc_load_dynamic(S, loadsrc, lname, env, &err);
    lnc_poproot(S);
    lnc_poproot(S);
  }
  lnc_poproot(S);
  lnc_value spare[1];
  lnc_value *base = outcap >= 1 ? out : spare;
  int n;
  if (f.tag != LNC_TFUNC) lnc_error(S, err);
  base[0] = f;
  n = lnc_call(S, base, 0, -1);
  if (base != out) return 0;
  return n < outcap ? n : outcap;
}

static int lib_str_dump(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap)
{
  lnc_value f = lnc_arg(args, nargs, 1);
  lnc_value strip = lnc_arg(args, nargs, 2);
  lnc_value res = lnc_nilv();
  if (f.tag != LNC_TFUNC || ((lnc_closure *)f.u.gc)->is_c)
    lnc_runtime_error(S, "unable to dump given function");
  if (!lnc_dump_function(S, (lnc_closure *)f.u.gc, lnc_truthy(strip), &res))
    lnc_runtime_error(S, "unable to dump given function");
  return lnc_ret1(out, outcap, res);
}

static int os_date_table(lnc_state *S, struct tm *tmv, lnc_value *out, int outcap) {
  static const char *const names[] = { "sec", "min", "hour", "day", "month",
    "year", "wday", "yday", "isdst" };
  int values[8];
  lnc_value t = lnc_newtable(S);
  int i;
  values[0] = tmv->tm_sec; values[1] = tmv->tm_min; values[2] = tmv->tm_hour;
  values[3] = tmv->tm_mday; values[4] = tmv->tm_mon + 1; values[5] = tmv->tm_year + 1900;
  values[6] = tmv->tm_wday + 1; values[7] = tmv->tm_yday + 1;
  lnc_pushroot(S, t);
  for (i = 0; i < 9; i++) {
    /* rawset may allocate and collect the key: root it across the call */
    lnc_value k = lnc_newstr_c(S, names[i]);
    lnc_pushroot(S, k);
    if (i == 8) {
      /* an undefined DST flag is left absent, like the reference */
      if (tmv->tm_isdst >= 0) lnc_rawset(S, t, k, lnc_boolv(tmv->tm_isdst > 0));
    } else lnc_rawset(S, t, k, lnc_intv(values[i]));
    lnc_poproot(S);
  }
  lnc_poproot(S);
  return lnc_ret1(out, outcap, t);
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
    if (strcmp(f, "*t") == 0) return os_date_table(S, &tmv, out, outcap);
    if (strftime(buf, sizeof(buf), f, &tmv) == 0) return lnc_ret1(out, outcap, lnc_newstr(S, "", 0));
    return lnc_ret1(out, outcap, lnc_newstr_c(S, buf));
}

/* ---------------- os library (extras) ---------------- */

static int lib_os_remove(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_str *name = lnc_checkstr(S, args, nargs, 1);
  if (remove(name->data) != 0) {
    int e = errno;
    char buf[512];
    snprintf(buf, sizeof(buf), "%s: %s", name->data, strerror(e));
    if (outcap >= 1) out[0] = lnc_nilv();
    if (outcap >= 2) out[1] = lnc_newstr_c(S, buf);
    if (outcap >= 3) out[2] = lnc_intv(e);
    return outcap >= 3 ? 3 : outcap >= 2 ? 2 : 1;
  }
  return lnc_ret1(out, outcap, lnc_boolv(1));
}

static int lib_os_rename(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_str *from = lnc_checkstr(S, args, nargs, 1);
  lnc_str *to = lnc_checkstr(S, args, nargs, 2);
  if (rename(from->data, to->data) != 0) {
    int e = errno;
    char buf[512];
    snprintf(buf, sizeof(buf), "%s: %s", from->data, strerror(e));
    if (outcap >= 1) out[0] = lnc_nilv();
    if (outcap >= 2) out[1] = lnc_newstr_c(S, buf);
    if (outcap >= 3) out[2] = lnc_intv(e);
    return outcap >= 3 ? 3 : outcap >= 2 ? 2 : 1;
  }
  return lnc_ret1(out, outcap, lnc_boolv(1));
}

static int lib_os_tmpname(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  char tmpl[] = "/tmp/lua_XXXXXX";
  int fd;
  (void)args; (void)nargs;
#if defined(__unix__) || defined(__APPLE__)
  fd = mkstemp(tmpl);
  if (fd < 0) lnc_runtime_error(S, "unable to generate a unique filename");
  close(fd);
  return lnc_ret1(out, outcap, lnc_newstr_c(S, tmpl));
#else
  lnc_runtime_error(S, "os.tmpname is not supported on this platform");
  return 0;
#endif
}

static int lib_os_difftime(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  double t2 = lnc_checknum(S, args, nargs, 1);
  double t1 = (nargs >= 2) ? lnc_checknum(S, args, nargs, 2) : 0;
  return lnc_ret1(out, outcap, lnc_numv(difftime((time_t)t2, (time_t)t1)));
}

static int lib_os_execute(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value cmd = lnc_arg(args, nargs, 1);
  int st;
  if (cmd.tag == LNC_TNIL) {
#if defined(__BIONIC__)
    /* Bionic declares system's command parameter nonnull. Android's system()
     * launches /system/bin/sh, so answer Lua's shell-availability query
     * directly instead of passing NULL through that nonnull API. */
    return lnc_ret1(out, outcap, lnc_boolv(access("/system/bin/sh", X_OK) == 0));
#else
    return lnc_ret1(out, outcap, lnc_boolv(system(NULL) != 0));
#endif
  }
  if (cmd.tag != LNC_TSTR) {
    lnc_runtime_error(S, "bad argument #1 to 'execute' (string expected, got %s)", lnc_objtypename(S, cmd));
  }
  st = system(((lnc_str *)cmd.u.gc)->data);
#if defined(__unix__) || defined(__APPLE__)
  if (st == -1) {
    if (outcap >= 1) out[0] = lnc_nilv();
    if (outcap >= 2) out[1] = lnc_newstr_c(S, "exit");
    if (outcap >= 3) out[2] = lnc_intv(-1);
    return outcap >= 3 ? 3 : outcap;
  }
  if (WIFEXITED(st)) {
    int code = WEXITSTATUS(st);
    if (outcap >= 1) out[0] = code == 0 ? lnc_boolv(1) : lnc_nilv();
    if (outcap >= 2) out[1] = lnc_newstr_c(S, "exit");
    if (outcap >= 3) out[2] = lnc_intv(code);
    return outcap >= 3 ? 3 : outcap;
  }
  if (outcap >= 1) out[0] = lnc_nilv();
  if (outcap >= 2) out[1] = lnc_newstr_c(S, "signal");
  if (outcap >= 3) out[2] = lnc_intv(WTERMSIG(st));
  return outcap >= 3 ? 3 : outcap;
#else
  if (st == 0) return lnc_ret1(out, outcap, lnc_boolv(1));
  if (outcap >= 1) out[0] = lnc_nilv();
  if (outcap >= 2) out[1] = lnc_newstr_c(S, "exit");
  if (outcap >= 3) out[2] = lnc_intv(st);
  return outcap >= 3 ? 3 : outcap;
#endif
}

static int lib_os_setlocale(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  static const int cat[] = { LC_ALL, LC_COLLATE, LC_CTYPE, LC_MONETARY, LC_NUMERIC, LC_TIME };
  static const char *const catnames[] = { "all", "collate", "ctype", "monetary", "numeric", "time", NULL };
  lnc_value lv = lnc_arg(args, nargs, 1);
  lnc_value ov = lnc_arg(args, nargs, 2);
  const char *l = NULL;
  const char *r;
  int op = 0, i;
  if (lv.tag == LNC_TSTR) l = lnc_strdata(lv);
  else if (lv.tag != LNC_TNIL)
    lnc_runtime_error(S, "bad argument #1 to 'setlocale' (string expected, got %s)", lnc_objtypename(S, lv));
  if (ov.tag == LNC_TSTR) {
    const char *o = lnc_strdata(ov);
    for (i = 0; catnames[i]; i++) if (strcmp(catnames[i], o) == 0) { op = i; break; }
    if (!catnames[i]) lnc_runtime_error(S, "bad argument #2 to 'setlocale' (invalid option '%s')", o);
  } else if (ov.tag != LNC_TNIL) {
    lnc_runtime_error(S, "bad argument #2 to 'setlocale' (string expected, got %s)", lnc_objtypename(S, ov));
  }
  r = setlocale(cat[op], l);
  return lnc_ret1(out, outcap, r ? lnc_newstr_c(S, r) : lnc_nilv());
}

/* ---------------- utf8 library ---------------- */

/* Decodes one UTF-8 sequence at *pos (0-based byte index).  Returns 0 on
 * an invalid or truncated sequence; lax accepts surrogates and values
 * above 0x10FFFF (like Lua 5.4's lax mode). */
static int utf8_decode(const char *s, size_t len, size_t *pos, uint32_t *cp, int lax) {
  const unsigned char *p = (const unsigned char *)s;
  size_t i = *pos;
  unsigned c;
  int n, k;
  uint32_t res;
  if (i >= len) return 0;
  c = p[i];
  if (c < 0x80) { *cp = c; *pos = i + 1; return 1; }
  if (c < 0xC2) return 0;
  if (c < 0xE0) { n = 1; res = c & 0x1F; }
  else if (c < 0xF0) { n = 2; res = c & 0x0F; }
  else if (c < 0xF8) { n = 3; res = c & 0x07; }
  else if (c < 0xFC) { n = 4; res = c & 0x03; }
  else if (c < 0xFE) { n = 5; res = c & 0x01; }
  else return 0;
  if (i + (size_t)n >= len) return 0;
  for (k = 1; k <= n; k++) {
    unsigned cc = p[i + k];
    if ((cc & 0xC0) != 0x80) return 0;
    res = (res << 6) | (cc & 0x3F);
  }
  if (n == 2 && res < 0x800) return 0;
  if (n == 3 && res < 0x10000) return 0;
  if (n == 4 && res < 0x200000) return 0;
  if (n == 5 && res < 0x4000000) return 0;
  if (!lax) {
    if (res > 0x10FFFF) return 0;
    if (res >= 0xD800 && res <= 0xDFFF) return 0;
  }
  *cp = res;
  *pos = i + (size_t)n + 1;
  return 1;
}

/* 1-based Lua position -> 0-based byte index, clamped like the reference. */
static size_t utf8_posrelat(int64_t pos, size_t len) {
  if (pos >= 0) return (size_t)pos;
  if (-pos > (int64_t)len + 1) return 0;
  return len + (size_t)pos + 1;
}

static int64_t utf8_argpos(lnc_state *S, lnc_value *args, int nargs, int i, int64_t def) {
  lnc_value v = lnc_arg(args, nargs, i);
  if (v.tag == LNC_TNIL) return def;
  return lnc_checkint(S, args, nargs, i);
}

/* Length of the extended UTF-8 encoding of v.  The reference accepts up to
 * 0x7FFFFFFF in utf8.char (6 bytes), not just the Unicode maximum. */
static int utf8_enc_len(unsigned v) {
  return v < 0x80 ? 1 : v < 0x800 ? 2 : v < 0x10000 ? 3
    : v < 0x200000 ? 4 : v < 0x4000000 ? 5 : 6;
}

static int lib_utf8_char(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  /* One pass validates and sizes: the buffer holds up to 6 bytes per
   * argument, so a fixed array would overflow on the third code point. */
  size_t len = 0;
  char *buf, *p;
  lnc_value result;
  int i;
  for (i = 1; i <= nargs; i++) {
    int64_t cp = lnc_checkint(S, args, nargs, i);
    if (cp < 0 || cp > 0x7FFFFFFF) lnc_runtime_error(S, "bad argument #%d to 'char' (value out of range)", i);
    len += (size_t)utf8_enc_len((unsigned)cp);
  }
  buf = (char *)malloc(len > 0 ? len : 1);
  if (!buf) lnc_runtime_error(S, "not enough memory");
  p = buf;
  for (i = 1; i <= nargs; i++) {
    unsigned v = (unsigned)lnc_checkint(S, args, nargs, i);
    int n = utf8_enc_len(v), j;
    if (n == 1) {
      *p++ = (char)v;
    } else {
      *p++ = (char)(((0xFFu << (8 - n)) & 0xFFu) | (v >> (6 * (n - 1))));
      for (j = n - 2; j >= 0; j--) *p++ = (char)(0x80 | ((v >> (6 * j)) & 0x3F));
    }
  }
  result = lnc_newstr(S, buf, len);
  free(buf);
  return lnc_ret1(out, outcap, result);
}

static int lib_utf8_len(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_str *s = lnc_checkstr(S, args, nargs, 1);
  int64_t n = 0;
  int64_t posi = (int64_t)utf8_posrelat(utf8_argpos(S, args, nargs, 2, 1), s->len);
  int64_t posj = (int64_t)utf8_posrelat(utf8_argpos(S, args, nargs, 3, -1), s->len);
  int lax = lnc_truthy(lnc_arg(args, nargs, 4));
  if (!(1 <= posi && --posi <= (int64_t)s->len))
    lnc_runtime_error(S, "bad argument #2 to 'len' (initial position out of bounds)");
  if (!(--posj < (int64_t)s->len))
    lnc_runtime_error(S, "bad argument #3 to 'len' (final position out of bounds)");
  while (posi <= posj) {  /* the reference's loop includes the last byte */
    size_t start = (size_t)posi;
    uint32_t cp;
    size_t p = (size_t)posi;
    int ok = utf8_decode(s->data, s->len, &p, &cp, lax);
    posi = (int64_t)p;
    if (!ok) {
      if (outcap >= 1) out[0] = lnc_nilv();
      if (outcap >= 2) out[1] = lnc_intv((int64_t)start + 1);
      return outcap >= 2 ? 2 : 1;
    }
    n++;
  }
  return lnc_ret1(out, outcap, lnc_intv(n));
}

static int lib_utf8_codepoint(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_str *s = lnc_checkstr(S, args, nargs, 1);
  size_t posi = utf8_posrelat(utf8_argpos(S, args, nargs, 2, 1), s->len);
  size_t posj = utf8_posrelat(utf8_argpos(S, args, nargs, 3, (int64_t)posi), s->len);
  int lax = lnc_truthy(lnc_arg(args, nargs, 4));
  int n = 0;
  if (!(posi >= 1))
    lnc_runtime_error(S, "bad argument #2 to 'codepoint' (out of bounds)");
  if (!(posj <= s->len))
    lnc_runtime_error(S, "bad argument #3 to 'codepoint' (out of bounds)");
  if (posi > 0) posi--;
  while (posi < posj && n < outcap) {
    uint32_t cp;
    if (!utf8_decode(s->data, s->len, &posi, &cp, lax)) {
      lnc_runtime_error(S, "invalid UTF-8 code");
    }
    out[n++] = lnc_intv((int64_t)cp);
  }
  return n;
}

static int lib_utf8_offset(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_str *s = lnc_checkstr(S, args, nargs, 1);
  int64_t n = lnc_checkint(S, args, nargs, 2);
  size_t len = s->len;
  int64_t posi = (n >= 0) ? 1 : (int64_t)len + 1;
  posi = (int64_t)utf8_posrelat(utf8_argpos(S, args, nargs, 3, posi), len);
  if (!(1 <= posi && --posi <= (int64_t)len))
    lnc_runtime_error(S, "bad argument #3 to 'offset' (position out of bounds)");
  if (n == 0) {
    /* find the beginning of the current byte sequence */
    while (posi > 0 && posi < (int64_t)len && (((unsigned char)s->data[posi]) & 0xC0) == 0x80) posi--;
  } else {
    if (posi < (int64_t)len && (((unsigned char)s->data[posi]) & 0xC0) == 0x80)
      lnc_runtime_error(S, "initial position is a continuation byte");
    if (n < 0) {
      while (n < 0 && posi > 0) {  /* move back */
        do {  /* find the beginning of the previous character */
          posi--;
        } while (posi > 0 && (((unsigned char)s->data[posi]) & 0xC0) == 0x80);
        n++;
      }
    } else {
      n--;  /* do not move for the first character */
      while (n > 0 && posi < (int64_t)len) {
        posi++;  /* move to the next byte */
        while (posi < (int64_t)len && (((unsigned char)s->data[posi]) & 0xC0) == 0x80) posi++;
        n--;
      }
    }
  }
  if (n != 0) return lnc_ret1(out, outcap, lnc_nilv());
  return lnc_ret1(out, outcap, lnc_intv(posi + 1));
}

static int utf8_iter_impl(lnc_state *S, lnc_value *args, int nargs,
                          lnc_value *out, int outcap, int lax) {
  lnc_str *s = lnc_checkstr(S, args, nargs, 1);
  /* The control value is a lua_Unsigned in the reference: a negative value
   * becomes huge and simply means "past the end" (nil, no error). */
  uint64_t n = (uint64_t)lnc_checkint(S, args, nargs, 2);
  size_t pos;
  uint32_t cp;
  if (n < s->len) {
    while (n < s->len && (((unsigned char)s->data[n]) & 0xC0) == 0x80) n++;
  }
  if (n >= s->len) return 0;  /* no more code points */
  pos = (size_t)n;
  if (!utf8_decode(s->data, s->len, &pos, &cp, lax)
      || (pos < s->len && (((unsigned char)s->data[pos]) & 0xC0) == 0x80)) {
    lnc_runtime_error(S, "invalid UTF-8 code");
  }
  if (outcap >= 1) out[0] = lnc_intv((int64_t)n + 1);
  if (outcap >= 2) out[1] = lnc_intv((int64_t)cp);
  return outcap >= 2 ? 2 : outcap;
}

static int lib_utf8_iter(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  return utf8_iter_impl(S, args, nargs, out, outcap, 0);
}

static int lib_utf8_iter_lax(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  return utf8_iter_impl(S, args, nargs, out, outcap, 1);
}

static int lib_utf8_codes(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value s = lnc_arg(args, nargs, 1);
  int lax = lnc_truthy(lnc_arg(args, nargs, 2));
  if (s.tag != LNC_TSTR) lnc_runtime_error(S, "bad argument #1 to 'codes' (string expected, got %s)", lnc_objtypename(S, s));
  if (lnc_strlen(s) > 0 && (((unsigned char)lnc_strdata(s)[0]) & 0xC0) == 0x80)
    lnc_runtime_error(S, "invalid UTF-8 code");
  if (outcap >= 1) out[0] = lnc_newcclosure(S, lax ? lib_utf8_iter_lax : lib_utf8_iter, 0);
  if (outcap >= 2) out[1] = s;
  if (outcap >= 3) out[2] = lnc_intv(0);
  return outcap < 3 ? outcap : 3;
}

/* ---------------- debug library ---------------- */

/* Find closure `target` in package.loaded up to two levels down and build
 * a dotted name (luaL_traceback's pushglobalfuncname): "_G.error" is
 * reported as "error", module functions as "debug.traceback". */
static int debug_findfield(lnc_gcobj *target, lnc_table *t, int level,
                           char *buf, size_t cap, size_t len) {
  int i;
  if (t == NULL || level <= 0) return 0;
  for (i = 0; i < t->hcap; i++) {
    lnc_node *n = &t->nodes[i];
    lnc_str *k;
    lnc_value v;
    if (n->dead || n->key.tag != LNC_TSTR) continue;
    k = (lnc_str *)n->key.u.gc;
    v = n->value;
    if (v.tag == LNC_TFUNC && v.u.gc == target) {
      if (len + k->len >= cap) continue;
      memcpy(buf + len, k->data, k->len);
      buf[len + k->len] = '\0';
      return 1;
    }
    if (v.tag == LNC_TTABLE && level > 1 && len + k->len + 1 < cap) {
      memcpy(buf + len, k->data, k->len);
      buf[len + k->len] = '.';
      if (debug_findfield(target, (lnc_table *)v.u.gc, level - 1,
                          buf, cap, len + k->len + 1))
        return 1;
      buf[len] = '\0';
    }
  }
  return 0;
}

/* Name of `cl` as a global or module function, or 0 when it has none. */
static int debug_global_name(lnc_state *S, lnc_closure *cl, char *buf, size_t cap) {
  if (cl == NULL || S->loaded == NULL) return 0;
  buf[0] = '\0';
  if (!debug_findfield(&cl->hdr, S->loaded, 2, buf, cap, 0)) return 0;
  if (strncmp(buf, "_G.", 3) == 0) memmove(buf, buf + 3, strlen(buf + 3) + 1);
  return buf[0] != '\0';
}

/* Name used in "bad argument #N to '<name>'": the call-site name stored in
 * the running C function's frame, or its global name when it was called
 * through a value (pcall(debug.setuservalue, ...)), like luaL_argerror. */
static const char *debug_curfunc_name(lnc_state *S, char *buf, size_t cap,
                                      const char *fallback) {
  lnc_frame *fr = S->frames;
  if (fr && fr->name && fr->name[0]) return fr->name;
  if (fr && fr->cl && debug_global_name(S, fr->cl, buf, cap)) return buf;
  return fallback ? fallback : "?";
}

static void debug_argerror(lnc_state *S, int arg, const char *fallback,
                           const char *fmt, ...) {
  char detail[256], nb[128];
  const char *name;
  va_list ap;
  va_start(ap, fmt);
  vsnprintf(detail, sizeof detail, fmt, ap);
  va_end(ap);
  name = debug_curfunc_name(S, nb, sizeof nb, fallback);
  lnc_runtime_error(S, "bad argument #%d to '%s' (%s)", arg, name, detail);
}

static int64_t debug_checkint(lnc_state *S, lnc_value *args, int nargs, int i,
                              const char *fallback) {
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
    debug_argerror(S, i, fallback, "number has no integer representation");
  }
  if (v.tag == LNC_TNIL)
    debug_argerror(S, i, fallback, "number expected, got %s", i > nargs ? "no value" : "nil");
  debug_argerror(S, i, fallback, "number expected, got %s", lnc_objtypename(S, v));
  return 0;
}

/* Frame at `level` counting level 0 as the topmost active frame (for the
 * running thread, the C function making the debug call itself: every C
 * function runs with a frame of its own).  Every frame, Lua or C, is a
 * level, exactly like the reference's CallInfo chain. */
static lnc_frame *debug_tframe(lnc_state *S, lnc_thread *t, int64_t level) {
  lnc_frame *fr;
  if (level < 0) return NULL;
  fr = (t && t != S->current) ? t->st.frames : S->frames;
  while (fr && level > 0) { fr = fr->prev; level--; }
  return fr;
}

/* The line of a "source:line" position, or -1. */
static int where_line(const char *where) {
  const char *p, *last = NULL;
  int line = 0;
  if (!where) return -1;
  for (p = where; *p; p++) if (*p == ':') last = p;
  if (!last || last[1] < '0' || last[1] > '9') return -1;
  for (p = last + 1; *p >= '0' && *p <= '9'; p++) line = line * 10 + (*p - '0');
  return line;
}

/* Current line of a frame: C frames (and the closure-less bottom frame of
 * the main thread) have none; a Lua frame reports the line its code is
 * executing, which while it is inspected from below is the call it is
 * suspended in. */
static int frame_currentline(lnc_frame *fr) {
  if (!fr || !fr->cl || fr->cl->is_c) return -1;
  return where_line(fr->currentline ? fr->currentline : fr->callwhere);
}

static const char *frame_source(lnc_frame *fr) {
  return fr && fr->cl && fr->cl->source ? fr->cl->source : "=[C]";
}

/* luaO_chunkid: '=name' keeps name, '@file' keeps the tail of the path,
 * anything else renders the first line as [string "..."] (idsize 60). */
static void debug_short_src(const char *source, char *buf, size_t cap) {
  const char *s = source ? source : "?";
  size_t idsize = cap < 60 ? cap : 60;
  size_t n = 0;
  if (idsize > 16 && s[0] == '=') {
    s++;
    n = strlen(s);
    if (n > idsize - 1) n = idsize - 1;
    memcpy(buf, s, n);
  } else if (idsize > 16 && s[0] == '@') {
    size_t len;
    s++;
    len = strlen(s);
    if (len <= idsize - 1) {
      n = len;
      memcpy(buf, s, n);
    } else {
      size_t keep = idsize - 4;
      memcpy(buf, "...", 3);
      memcpy(buf + 3, s + len - keep, keep);
      n = 3 + keep;
    }
  } else {
    const char *nl = strchr(s, '\n');
    size_t len = nl ? (size_t)(nl - s) : strlen(s);
    size_t room = idsize > 15 ? idsize - 15 : 1;
    int trunc = nl != NULL || len >= room;
    if (len > room) len = room;
    memcpy(buf, "[string \"", 9);
    memcpy(buf + 9, s, len);
    n = 9 + len;
    if (trunc) { memcpy(buf + n, "...", 3); n += 3; }
    memcpy(buf + n, "\"]", 2);
    n += 2;
  }
  buf[n < cap ? n : cap - 1] = '\0';
}

/* debug.getinfo builds fields with fresh strings on both sides: the key can
 * be collected while the value is being created, so both are rooted across
 * the assignment (maximum GC stress caught it as a use-after-free). */
static void debug_setfield(lnc_state *S, lnc_value t, const char *key, lnc_value v) {
  lnc_value k;
  lnc_pushroot(S, v);
  k = lnc_newstr_c(S, key);
  lnc_pushroot(S, k);
  lnc_setfield(S, t, k, v);
  lnc_poproot(S);
  lnc_poproot(S);
}

static int lib_debug_getinfo(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value lv = lnc_arg(args, nargs, 1);
  lnc_thread *th = NULL;
  int argi = 1;
  lnc_value wv;
  const char *what;
  lnc_closure *cl = NULL;
  int currentline = -1;
  int is_main = 0;
  int istail = 0;
  const char *fname = NULL;  /* how the inspected function was called */
  const char *fwhat = "";
  lnc_value t;
  if (lv.tag == LNC_TTHREAD) { th = (lnc_thread *)lv.u.gc; argi = 2; lv = lnc_arg(args, nargs, 2); }
  wv = lnc_arg(args, nargs, argi + 1);
  what = wv.tag == LNC_TSTR ? ((lnc_str *)wv.u.gc)->data : "flnStu";
  /* The reference rejects unknown option letters (lua_getinfo returns 0). */
  {
    const char *p;
    for (p = what; *p; p++) {
      if (!strchr("flnStuL", *p)) {
        debug_argerror(S, argi + 1, "getinfo", "invalid option");
      }
    }
  }
  if (lv.tag == LNC_TFUNC) {
    cl = (lnc_closure *)lv.u.gc;
    is_main = (cl && !cl->is_c && cl->linedefined == 0);
  } else {
    int64_t level = debug_checkint(S, args, nargs, argi, "getinfo");
    if (level < 0) return lnc_ret1(out, outcap, lnc_nilv());
    {
      lnc_frame *fr = debug_tframe(S, th, level);
      if (!fr) return lnc_ret1(out, outcap, lnc_nilv());
      cl = fr->cl;
      fname = fr->name;
      fwhat = fr->namewhat ? fr->namewhat : "";
      currentline = frame_currentline(fr);
      is_main = (cl && !cl->is_c && cl->linedefined == 0);
      istail = fr->istailcall ? 1 : 0;
    }
  }
  t = lnc_newtable(S);
  lnc_pushroot(S, t);
  if (strchr(what, 'S')) {
    const char *source = cl && cl->source ? cl->source : "=[C]";
    char shortbuf[64];
    debug_short_src(source, shortbuf, sizeof shortbuf);
    debug_setfield(S, t, "source", lnc_newstr_c(S, source));
    debug_setfield(S, t, "short_src", lnc_newstr_c(S, shortbuf));
    debug_setfield(S, t, "what", lnc_newstr_c(S,
      !cl || cl->is_c ? "C" : is_main ? "main" : "Lua"));
    debug_setfield(S, t, "linedefined", lnc_intv(cl && !cl->is_c ? cl->linedefined : -1));
    debug_setfield(S, t, "lastlinedefined",
      lnc_intv(cl && !cl->is_c ? lnc_jit_fn_lastline(S, (const void *)cl->f.lfn) : -1));
  }
  if (strchr(what, 'l')) {
    debug_setfield(S, t, "currentline", lnc_intv(currentline));
  }
  if (strchr(what, 'u')) {
    debug_setfield(S, t, "nups", lnc_intv(cl ? cl->nup : 0));
    debug_setfield(S, t, "nparams", lnc_intv(cl ? cl->nparams : 0));
    debug_setfield(S, t, "isvararg", lnc_boolv(cl ? cl->isvararg : 1));
  }
  if (strchr(what, 't')) {
    debug_setfield(S, t, "istailcall", lnc_boolv(istail));
  }
  if (strchr(what, 'f') && cl) {
    debug_setfield(S, t, "func", lnc_closurev(cl));
  }
  if (strchr(what, 'n')) {
    /* Codegen recovers the name used at the call site from the register's
     * origin (local, upvalue, field, method, global) and stores it in the
     * callee's frame. */
    debug_setfield(S, t, "name", fname ? lnc_newstr_c(S, fname) : lnc_nilv());
    debug_setfield(S, t, "namewhat", lnc_newstr_c(S, fwhat));
  }
  lnc_poproot(S);
  return lnc_ret1(out, outcap, t);
}

static void trace_append_n(char **buf, size_t *len, size_t *cap,
                           const char *text, size_t n) {
  if (*len + n + 1 > *cap) {
    size_t ncap = (*len + n + 1) * 2 + 64;
    char *nb = (char *)realloc(*buf, ncap);
    if (!nb) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
    *buf = nb;
    *cap = ncap;
  }
  memcpy(*buf + *len, text, n);
  *len += n;
  (*buf)[*len] = '\0';
}

static void trace_append(char **buf, size_t *len, size_t *cap, const char *text) {
  trace_append_n(buf, len, cap, text, strlen(text));
}

static int lib_debug_traceback(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value lv = lnc_arg(args, nargs, 1);
  lnc_thread *th = NULL;
  int argi = 1;
  lnc_value msgv, levelv;
  int64_t level;
  char *buf = NULL;
  size_t len = 0, cap = 0;
  int rooted = 0;
  lnc_frame *fr;
  /* debug.traceback([thread,] [message [, level]]) */
  if (lv.tag == LNC_TTHREAD) { th = (lnc_thread *)lv.u.gc; argi = 2; }
  msgv = lnc_arg(args, nargs, argi);
  levelv = lnc_arg(args, nargs, argi + 1);
  /* lua_tostring converts numbers in place; any other non-string value is
   * returned untouched by db_traceback before a traceback is built. */
  if (msgv.tag == LNC_TINT || msgv.tag == LNC_TNUM) msgv = lnc_tostring(S, msgv);
  if (levelv.tag == LNC_TNIL) {
    level = (th && th != S->current) ? 0 : 1;
  } else {
    level = debug_checkint(S, args, nargs, argi + 1, "traceback");
  }
  if (msgv.tag != LNC_TSTR && msgv.tag != LNC_TNIL)
    return lnc_ret1(out, outcap, msgv);
  if (msgv.tag == LNC_TSTR) {
    lnc_str *m = (lnc_str *)msgv.u.gc;
    lnc_pushroot(S, msgv);
    rooted = 1;
    trace_append_n(&buf, &len, &cap, m->data, m->len);
    trace_append(&buf, &len, &cap, "\n");
  }
  trace_append(&buf, &len, &cap, "stack traceback:");
  if (level >= 0) {
    for (fr = debug_tframe(S, th, level); fr; fr = fr->prev) {
      const char *source = frame_source(fr);
      char shortbuf[64], head[192];
      int line = frame_currentline(fr);
      int is_c = (!fr->cl || fr->cl->is_c);
      debug_short_src(source, shortbuf, sizeof shortbuf);
      if (line > 0)
        snprintf(head, sizeof head, "\n\t%s:%d: in ", shortbuf, line);
      else
        snprintf(head, sizeof head, "\n\t%s: in ", shortbuf);
      trace_append(&buf, &len, &cap, head);
      {
        char gname[160];
        if (fr->cl && debug_global_name(S, fr->cl, gname, sizeof gname)) {
          char part[256];
          snprintf(part, sizeof part, "function '%s'", gname);
          trace_append(&buf, &len, &cap, part);
        } else if (fr->namewhat && fr->namewhat[0] && fr->name && fr->name[0]) {
          char part[384];
          snprintf(part, sizeof part, "%s '%s'", fr->namewhat, fr->name);
          trace_append(&buf, &len, &cap, part);
        } else if (!is_c && fr->cl && fr->cl->linedefined == 0) {
          trace_append(&buf, &len, &cap, "main chunk");
        } else if (!is_c && fr->cl) {
          char part[192];
          snprintf(part, sizeof part, "function <%s:%d>", shortbuf, fr->cl->linedefined);
          trace_append(&buf, &len, &cap, part);
        } else {
          trace_append(&buf, &len, &cap, "?");
        }
      }
      if (fr->istailcall) {
        trace_append(&buf, &len, &cap, "\n\t(...tail calls...)");
      }
    }
  }
  {
    lnc_value result = lnc_newstr(S, buf ? buf : "", len);
    if (rooted) lnc_poproot(S);
    free(buf);
    return lnc_ret1(out, outcap, result);
  }
}

/* Internal helper exposed through the registry: hashes a sequence of
 * optional names and file contents with the exact same algorithm as
 * portable_hash_pair below (used by the compiler when it runs inside a
 * LuaNC executable, where the C loop replaces hundreds of thousands of
 * interpreted arithmetic calls). */
typedef struct lnc_sig_hash {
  uint32_t h1, h2;
  unsigned char buf[4];
  int nbuf;
} lnc_sig_hash;

static void lnc_sig_word(lnc_sig_hash *h, uint32_t w) {
  h->h1 = (uint32_t)((uint64_t)h->h1 * 131u + w);
  h->h2 = (uint32_t)((uint64_t)h->h2 * 257u + w);
}

static void lnc_sig_byte(lnc_sig_hash *h, unsigned char b) {
  h->buf[h->nbuf++] = b;
  if (h->nbuf == 4) {
    uint32_t w = ((uint32_t)h->buf[0] << 24) | ((uint32_t)h->buf[1] << 16) |
                 ((uint32_t)h->buf[2] << 8) | (uint32_t)h->buf[3];
    lnc_sig_word(h, w);
    h->nbuf = 0;
  }
}

static void lnc_sig_feed(lnc_sig_hash *h, const unsigned char *data, size_t n) {
  size_t i = 0;
  while (h->nbuf != 0 && i < n) lnc_sig_byte(h, data[i++]);
  while (i + 3 < n) {
    uint32_t w = ((uint32_t)data[i] << 24) | ((uint32_t)data[i + 1] << 16) |
                 ((uint32_t)data[i + 2] << 8) | (uint32_t)data[i + 3];
    lnc_sig_word(h, w);
    i += 4;
  }
  while (i < n) lnc_sig_byte(h, data[i++]);
}

static void lnc_sig_finish_byte(lnc_sig_hash *h, unsigned char b) {
  h->h1 = (uint32_t)((uint64_t)h->h1 * 131u + b);
  h->h2 = (uint32_t)((uint64_t)h->h2 * 257u + b);
}

static void lnc_sig_feed_file(lnc_sig_hash *h, const char *path) {
  FILE *fp = fopen(path, "rb");
  unsigned char buf[65536];
  size_t got;
  if (!fp) return;  /* a missing file is the empty string, like readfile */
  while ((got = fread(buf, 1, sizeof buf, fp)) > 0) lnc_sig_feed(h, buf, got);
  fclose(fp);
}

static int lib_hash_parts(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_sig_hash h;
  char hex[24];
  int i;
  h.h1 = 5381;
  h.h2 = 5381;
  h.nbuf = 0;
  if (nargs % 2 != 0)
    lnc_runtime_error(S, "bad argument #%d to '__luanc_hash_parts' (path expected)", nargs);
  for (i = 0; i < nargs; i += 2) {
    lnc_value name = args[i], file = args[i + 1];
    if (name.tag == LNC_TSTR) {
      lnc_sig_feed(&h, (const unsigned char *)lnc_strdata(name), lnc_strlen(name));
      lnc_sig_byte(&h, 0);
    }
    if (file.tag != LNC_TSTR)
      lnc_runtime_error(S, "bad argument #%d to '__luanc_hash_parts' (string expected)", i + 2);
    lnc_sig_feed_file(&h, lnc_strdata(file));
    if (i + 2 < nargs) lnc_sig_byte(&h, 0);
  }
  for (i = 0; i < h.nbuf; i++) lnc_sig_finish_byte(&h, h.buf[i]);
  snprintf(hex, sizeof hex, "%08x%08x", (unsigned)h.h1, (unsigned)h.h2);
  return lnc_ret1(out, outcap, lnc_newstr_c(S, hex));
}

static int lib_debug_getregistry(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  (void)args; (void)nargs;
  return lnc_ret1(out, outcap, lnc_tablev(S->registry));
}

static int lib_debug_getmetatable(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value v = lnc_arg(args, nargs, 1);
  lnc_table *mt = lnc_getmetatable(S, v);
  return lnc_ret1(out, outcap, mt ? lnc_tablev(mt) : lnc_nilv());
}

/* A register's name: the last local declared in that slot, or a
 * placeholder for compiler temporaries (the reference has no name either
 * for values that are not active locals). */
static const char *debug_reg_name(lnc_closure *cl, int n) {
  const char *name = (cl->localnames && n <= cl->nslots) ? cl->localnames[n - 1] : NULL;
  return (name && *name) ? name : "(temporary)";
}

/* The value of a register: captured locals live in their cell. */
static lnc_value debug_reg_get(lnc_frame *fr, int n) {
  if (fr->cells && n - 1 < fr->ncells && fr->cells[n - 1]) return fr->cells[n - 1]->v;
  return fr->r[n - 1];
}

static void debug_reg_set(lnc_frame *fr, int n, lnc_value v) {
  if (fr->cells && n - 1 < fr->ncells && fr->cells[n - 1]) fr->cells[n - 1]->v = v;
  else fr->r[n - 1] = v;
}

static int lib_debug_getlocal(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value lv = lnc_arg(args, nargs, 1);
  lnc_thread *th = NULL;
  int argi = 1;
  int64_t n;
  lnc_frame *fr;
  lnc_closure *cl;
  const char *name;
  if (lv.tag == LNC_TTHREAD) { th = (lnc_thread *)lv.u.gc; argi = 2; lv = lnc_arg(args, nargs, 2); }
  n = debug_checkint(S, args, nargs, argi + 1, "getlocal");
  if (lv.tag == LNC_TFUNC) {
    /* A function: only the name of the n-th local is returned. */
    cl = (lnc_closure *)lv.u.gc;
    if (cl->is_c || n < 1 || n > cl->nslots) return 0;
    name = debug_reg_name(cl, (int)n);
    if (name[0] == '(') return 0;
    return lnc_ret1(out, outcap, lnc_newstr_c(S, name));
  }
  {
    int64_t level = debug_checkint(S, args, nargs, argi, "getlocal");
    fr = debug_tframe(S, th, level);
    if (!fr) debug_argerror(S, argi, "getlocal", "level out of range");
  }
  if (!fr->cl || fr->cl->is_c) return lnc_ret1(out, outcap, lnc_nilv());  /* C function: no locals */
  cl = fr->cl;
  if (n > 0) {
    if (n > fr->n) return 0;
    if (outcap >= 1) out[0] = lnc_newstr_c(S, debug_reg_name(cl, (int)n));
    if (outcap >= 2) out[1] = debug_reg_get(fr, (int)n);
    return outcap < 2 ? outcap : 2;
  } else if (n < 0) {
    /* Varargs are not exposed: the frame's extra registers are shared with
     * the caller's window and reading them was a use-after-free under ASan
     * (the official coroutine.lua reads them through debug.getlocal(co, 0)). */
    return 0;
  }
  return 0;
}

static int lib_debug_setlocal(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value lv = lnc_arg(args, nargs, 1);
  lnc_thread *th = lv.tag == LNC_TTHREAD ? (lnc_thread *)lv.u.gc : NULL;
  int argi = th ? 2 : 1;
  int64_t level = debug_checkint(S, args, nargs, argi, "setlocal");
  int64_t n = debug_checkint(S, args, nargs, argi + 1, "setlocal");
  lnc_value v = lnc_arg(args, nargs, argi + 2);
  lnc_frame *fr = debug_tframe(S, th, level);
  if (!fr) debug_argerror(S, argi, "setlocal", "level out of range");
  if (!fr->cl || fr->cl->is_c) return lnc_ret1(out, outcap, lnc_newstr_c(S, "(C temporary)"));
  if (n < 1 || n > fr->n) return 0;
  debug_reg_set(fr, (int)n, v);
  return lnc_ret1(out, outcap, lnc_newstr_c(S, debug_reg_name(fr->cl, (int)n)));
}

static lnc_closure *debug_closure(lnc_state *S, lnc_value v, const char *fn);
static int debug_upvalue_index(lnc_state *S, lnc_closure *cl, lnc_value *args, int nargs);

static int lib_debug_upvalueid(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_closure *cl = debug_closure(S, lnc_arg(args, nargs, 1), "upvalueid");
  int n = debug_upvalue_index(S, cl, args, nargs);
  lnc_upval *u;
  if (n < 0) return lnc_ret1(out, outcap, lnc_nilv());  /* one nil, like the reference */
  u = cl->upvals[n - 1];
  /* A light userdata identifying the upvalue cell, like the reference:
   * shared cells (two closures or upvaluejoin) compare equal, piecewise. */
  return lnc_ret1(out, outcap, lnc_lightv(u));
}

/* Lua 5.4 user values belong to full userdata.  This runtime's only full
 * userdata are file handles (0 user values) and light userdata comes from
 * upvalueid; both are rejected with the reference's type error. */
static int lib_debug_setuservalue(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value u = lnc_arg(args, nargs, 1);
  if (u.tag != LNC_TFILE) {
    const char *tn = (u.tag == LNC_TLIGHT) ? "light userdata" : lnc_objtypename(S, u);
    debug_argerror(S, 1, "setuservalue", "userdata expected, got %s", tn);
  }
  /* luaL_checkany(L, 2): a value must be present, but nil is a value. */
  if (nargs < 2) {
    debug_argerror(S, 2, "setuservalue", "value expected");
  }
  /* File handles have no user values in 5.4: lua_setiuservalue fails and
   * the reference returns nil. */
  return lnc_ret1(out, outcap, lnc_nilv());
}

static int lib_debug_getuservalue(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  /* Optional n: luaL_optinteger(L, 2, 1) is checked before the type. */
  if (nargs >= 2 && args[1].tag != LNC_TNIL)
    (void)debug_checkint(S, args, nargs, 2, "getuservalue");
  /* Non-userdata or out-of-range index: a single nil, like the reference. */
  return lnc_ret1(out, outcap, lnc_nilv());
}

static int lib_debug_upvaluejoin(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_closure *c1 = debug_closure(S, lnc_arg(args, nargs, 1), "upvaluejoin");
  int n1 = (int)lnc_checkint(S, args, nargs, 2);
  lnc_closure *c2 = debug_closure(S, lnc_arg(args, nargs, 3), "upvaluejoin");
  int n2 = (int)lnc_checkint(S, args, nargs, 4);
  (void)out; (void)outcap;
  if (n1 < 1 || n1 > c1->nup)
    lnc_runtime_error(S, "bad argument #2 to 'upvaluejoin' (invalid upvalue index)");
  if (n2 < 1 || n2 > c2->nup)
    lnc_runtime_error(S, "bad argument #4 to 'upvaluejoin' (invalid upvalue index)");
  c1->upvals[n1 - 1] = c2->upvals[n2 - 1];
  return 0;
}

/* Optional thread first argument of sethook/gethook: returns it and how
 * many arguments it consumed (0 or 1). */
static lnc_thread *debug_opt_thread(lnc_value *args, int nargs, int *off) {
  *off = 0;
  if (nargs >= 1 && args[0].tag == LNC_TTHREAD) {
    *off = 1;
    return (lnc_thread *)args[0].u.gc;
  }
  return NULL;
}

static int lib_debug_sethook(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  int off;
  lnc_thread *t = debug_opt_thread(args, nargs, &off);
  lnc_value *rest = args + off;
  int nrest = nargs - off;
  lnc_value h = lnc_arg(rest, nrest, 1);
  lnc_value m = lnc_arg(rest, nrest, 2);
  lnc_value c = lnc_arg(rest, nrest, 3);
  int mask = 0, count = 0;
  (void)out; (void)outcap;
  if (h.tag != LNC_TNIL) {
    const char *ms;
    if (h.tag != LNC_TFUNC)
      lnc_runtime_error(S, "bad argument #1 to 'sethook' (function expected, got %s)", lnc_objtypename(S, h));
    if (m.tag == LNC_TNUM || m.tag == LNC_TINT) m = lnc_tostring(S, m);  /* luaL_checkstring coerces */
    if (m.tag != LNC_TSTR)
      lnc_runtime_error(S, "bad argument #2 to 'sethook' (string expected, got %s)",
        m.tag == LNC_TNIL ? (nrest < 2 ? "no value" : "nil") : lnc_objtypename(S, m));
    /* The reference ignores characters it does not know. */
    for (ms = m.tag == LNC_TSTR ? lnc_strdata(m) : ""; *ms; ms++) {
      if (*ms == 'c') mask |= LNC_HOOKCALL;
      else if (*ms == 'r') mask |= LNC_HOOKRET;
      else if (*ms == 'l') mask |= LNC_HOOKLINE;
    }
    if (c.tag != LNC_TNIL) {
      count = (int)lnc_checkint(S, rest, nrest, 3);
      if (count > 0) mask |= LNC_HOOKCOUNT;  /* gethook still reports it */
    }
    /* An empty mask turns hooks off, hook function included (lua_sethook). */
    if (mask == 0) { h = lnc_nilv(); count = 0; }
  }
  /* `inhook` is not touched: setting a hook from inside a hook must not
   * re-enable hook recursion (the reference keeps allowhook off). */
  if (t && t != S->current) {
    t->st.hookmask = mask;
    t->st.hookcount = count;
    t->st.hookcountleft = count;
    t->st.hook = h;
  } else {
    S->hookmask = mask;
    S->hookcount = count;
    S->hookcountleft = count;
    S->hook = h;
    if (t) {  /* the running thread: keep its saved copy in step too */
      t->st.hookmask = mask;
      t->st.hookcount = count;
      t->st.hookcountleft = count;
      t->st.hook = h;
    }
  }
  return 0;
}

static int lib_debug_gethook(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  int off;
  lnc_thread *t = debug_opt_thread(args, nargs, &off);
  int mask, count;
  lnc_value h;
  char buf[4];
  int n = 0;
  (void)off;
  if (t && t != S->current) {
    mask = t->st.hookmask; count = t->st.hookcount; h = t->st.hook;
  } else {
    mask = S->hookmask; count = S->hookcount; h = S->hook;
  }
  if (mask & LNC_HOOKCALL) buf[n++] = 'c';
  if (mask & LNC_HOOKRET) buf[n++] = 'r';
  if (mask & LNC_HOOKLINE) buf[n++] = 'l';
  buf[n] = 0;
  /* The reference returns a single nil when no hook is set. */
  if (h.tag == LNC_TNIL) return lnc_ret1(out, outcap, lnc_nilv());
  if (outcap >= 1) out[0] = h;
  if (outcap >= 2) out[1] = lnc_newstr_c(S, buf);
  if (outcap >= 3) out[2] = lnc_intv(count);
  return outcap < 3 ? outcap : 3;
}

static int lib_debug_setmetatable(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value v = lnc_arg(args, nargs, 1);
  lnc_value mt = lnc_arg(args, nargs, 2);
  if (mt.tag != LNC_TNIL && mt.tag != LNC_TTABLE) {
    lnc_runtime_error(S, "bad argument #2 to 'setmetatable' (nil or table expected)");
  }
  lnc_setmetatable(S, v, mt.tag == LNC_TTABLE ? (lnc_table *)mt.u.gc : NULL);
  return lnc_ret1(out, outcap, v);
}

static lnc_closure *debug_closure(lnc_state *S, lnc_value v, const char *fn) {
  if (v.tag != LNC_TFUNC) {
    lnc_runtime_error(S, "bad argument #1 to '%s' (function expected, got %s)", fn, lnc_objtypename(S, v));
  }
  return (lnc_closure *)v.u.gc;
}

/* 1-based upvalue index, or -1 when out of range (the reference returns nil
 * instead of raising for a bad n). */
static int debug_upvalue_index(lnc_state *S, lnc_closure *cl, lnc_value *args, int nargs) {
  int64_t n = lnc_checkint(S, args, nargs, 2);
  if (n < 1 || n > cl->nup) return -1;
  return (int)n;
}

static lnc_value debug_upvalue_name(lnc_state *S, lnc_closure *cl, int n) {
  const char *name = cl->upnames ? cl->upnames[n - 1] : NULL;
  return lnc_newstr_c(S, name ? name : "");
}

static int lib_debug_getupvalue(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_closure *cl = debug_closure(S, lnc_arg(args, nargs, 1), "getupvalue");
  int n = debug_upvalue_index(S, cl, args, nargs);
  /* No upvalue with that index: the reference returns no results at all. */
  if (n < 0) return 0;
  if (outcap >= 1) out[0] = debug_upvalue_name(S, cl, n);
  if (outcap >= 2) out[1] = cl->upvals[n - 1]->v;
  return outcap < 2 ? outcap : 2;
}

static int lib_debug_setupvalue(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_closure *cl = debug_closure(S, lnc_arg(args, nargs, 1), "setupvalue");
  int n = debug_upvalue_index(S, cl, args, nargs);
  if (n < 0) return 0;
  cl->upvals[n - 1]->v = lnc_arg(args, nargs, 3);
  return lnc_ret1(out, outcap, debug_upvalue_name(S, cl, n));
}

/* ---------------- io library ---------------- */

static lnc_file *check_file(lnc_state *S, lnc_value *args, int nargs, int i) {
  lnc_value v = lnc_arg(args, nargs, i);
  if (v.tag != LNC_TFILE) {
    lnc_argerror(S, i, "FILE* expected, got %s",
      i > nargs ? "no value" : lnc_objtypename(S, v));
  }
  return (lnc_file *)v.u.gc;
}

static FILE *check_open(lnc_state *S, lnc_file *f) {
  if (f->closed || !f->fp) lnc_runtime_error(S, "attempt to use a closed file");
  return f->fp;
}

/* Closes f; returns the child exit status for pipes (-1 otherwise). */
static int close_file(lnc_state *S, lnc_file *f) {
  int status = -1;
  (void)S;
  if (f->is_std) return -1;
  if (!f->closed && f->fp) {
    if (f->is_pipe) status = pclose(f->fp);
    else fclose(f->fp);
  }
  f->closed = 1;
  f->fp = NULL;
  return status;
}

/* Reads one line: keeps the newline when `keepnl`, nil at EOF. */
static void read_line(lnc_state *S, FILE *fp, int keepnl, lnc_value *res) {
  size_t cap = 128, len = 0;
  char *buf = (char *)malloc(cap);
  int c = EOF;
  if (!buf) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
  while ((c = fgetc(fp)) != EOF) {
    if (len + 2 > cap) {
      char *nb = (char *)realloc(buf, cap * 2);
      if (!nb) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
      buf = nb;
      cap *= 2;
    }
    buf[len++] = (char)c;
    if (c == '\n') break;
  }
  if (c == EOF && len == 0) { free(buf); *res = lnc_nilv(); return; }
  if (!keepnl && len > 0 && buf[len - 1] == '\n') len--;
  *res = lnc_newstr(S, buf, len);
  free(buf);
}

static void read_all(lnc_state *S, FILE *fp, lnc_value *res) {
  size_t cap = 4096, len = 0, n;
  char *buf = (char *)malloc(cap);
  if (!buf) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
  while ((n = fread(buf + len, 1, cap - len, fp)) > 0) {
    len += n;
    if (len == cap) {
      char *nb = (char *)realloc(buf, cap * 2);
      if (!nb) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
      buf = nb;
      cap *= 2;
    }
  }
  *res = lnc_newstr(S, buf, len);
  free(buf);
}

static void read_count(lnc_state *S, FILE *fp, size_t count, lnc_value *res) {
  char *buf;
  size_t n;
  if (count == 0) {
    /* Like the reference: read(0) tests whether anything is left.  It
     * returns "" when a character is available (put back) and nil at EOF. */
    int c = getc(fp);
    if (c == EOF) { *res = lnc_nilv(); return; }
    ungetc(c, fp);
    *res = lnc_newstr(S, "", 0);
    return;
  }
  buf = (char *)malloc(count);
  if (!buf) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
  n = fread(buf, 1, count, fp);
  if (n == 0) { free(buf); *res = lnc_nilv(); return; }
  *res = lnc_newstr(S, buf, n);
  free(buf);
}

/* Reads a numeral: like the reference (5.4.9 read_number), it reads the
 * longest valid numeral prefix into a buffer and converts it; only the
 * lookahead character is pushed back, so an invalid token is consumed up
 * to that prefix and conversion failure yields nil. */
typedef struct {
  FILE *f;
  int c;   /* current character (look ahead) */
  int n;   /* elements in buff */
  char buff[201];  /* L_MAXLENNUM + 1 */
} lnc_rn;

static int rn_next(lnc_rn *rn) {
  if (rn->n >= 200) { rn->buff[0] = '\0'; return 0; }  /* overflow: invalid */
  rn->buff[rn->n++] = (char)rn->c;
  rn->c = fgetc(rn->f);
  return 1;
}

static int rn_test2(lnc_rn *rn, const char *set) {
  if (rn->c == set[0] || rn->c == set[1]) return rn_next(rn);
  return 0;
}

static int rn_digits(lnc_rn *rn, int hex) {
  int count = 0;
  while ((hex ? isxdigit(rn->c) : isdigit(rn->c)) && rn_next(rn)) count++;
  return count;
}

static void read_number(lnc_state *S, FILE *fp, lnc_value *res) {
  lnc_rn rn;
  int count = 0, hex = 0;
  lnc_value v, num;
  rn.f = fp; rn.n = 0;
  do { rn.c = fgetc(fp); } while (isspace(rn.c));  /* skip spaces */
  rn_test2(&rn, "-+");                             /* optional sign */
  if (rn_test2(&rn, "00")) {
    if (rn_test2(&rn, "xX")) hex = 1;              /* hexadecimal numeral */
    else count = 1;                               /* initial '0' is a digit */
  }
  count += rn_digits(&rn, hex);                    /* integral part */
  if (rn_test2(&rn, ".")) count += rn_digits(&rn, hex);  /* fractional part */
  if (count > 0 && rn_test2(&rn, hex ? "pP" : "eE")) {   /* exponent mark */
    rn_test2(&rn, "-+");                           /* exponent sign */
    rn_digits(&rn, 0);                             /* exponent digits */
  }
  ungetc(rn.c, fp);                               /* unread look-ahead char */
  rn.buff[rn.n] = '\0';
  if (rn.buff[0] == '\0') { *res = lnc_nilv(); return; }
  v = lnc_newstr(S, rn.buff, (size_t)rn.n);
  if (lnc_tonumber(v, &num)) *res = num;
  else *res = lnc_nilv();
}

/* A real read error replaces the results, like luaL_fileresult: nil, the
 * message for the saved errno and the error number. */
static int read_error(lnc_state *S, lnc_value *out, int outcap) {
  int e = errno;
  if (outcap >= 1) out[0] = lnc_nilv();
  if (outcap >= 2) out[1] = lnc_newstr_c(S, strerror(e));
  if (outcap >= 3) out[2] = lnc_intv(e);
  return outcap >= 3 ? 3 : outcap >= 2 ? 2 : outcap >= 1 ? 1 : 0;
}

/* argbase is the number of arguments before the formats in the Lua call
 * (1 for file:read and lines iterators, whose first argument is the file),
 * so argument-error messages use the reference's numbering. */
static int io_read_impl(lnc_state *S, FILE *fp, lnc_value *fmts, int nfmt,
                        int argbase, lnc_value *out, int outcap) {
  int n = 0, i;
  /* Like the reference (g_read): each read starts from a clean stream
   * state.  A terminal in raw mode with min 0/time 1 makes read(2) return
   * 0 on a timeout, which stdio reports as EOF; without this the stream
   * would stay at EOF and never see later input. */
  clearerr(fp);
  errno = 0;
  if (nfmt == 0) {
    lnc_value v;
    read_line(S, fp, 0, &v);
    if (outcap >= 1) out[0] = v;
    if (ferror(fp)) return read_error(S, out, outcap);
    return outcap >= 1 ? 1 : 0;
  }
  for (i = 0; i < nfmt && n < outcap; i++) {
    lnc_value fmt = fmts[i];
    lnc_value v = lnc_nilv();
    if (fmt.tag == LNC_TSTR) {
      const char *fdata = ((lnc_str *)fmt.u.gc)->data;
      size_t flen = ((lnc_str *)fmt.u.gc)->len;
      char spec = fdata[0];
      if (spec == '*' && flen > 1) spec = fdata[1]; /* "*a" is "a" */
      if (spec == 'l') read_line(S, fp, 0, &v);
      else if (spec == 'L') read_line(S, fp, 1, &v);
      else if (spec == 'a') read_all(S, fp, &v);
      else if (spec == 'n') read_number(S, fp, &v);
      else lnc_runtime_error(S, "bad argument #%d to 'read' (invalid format)", argbase + i + 1);
    } else if (lnc_isnum(fmt)) {
      int64_t count;
      if (fmt.tag == LNC_TINT) count = fmt.u.i;
      else {
        /* A count is an integer: the reference rejects a float without an
         * exact integer representation. */
        double d = fmt.u.n;
        if (!(d >= -9223372036854775808.0 && d < 9223372036854775808.0) ||
            (double)(int64_t)d != d) {
          lnc_runtime_error(S, "bad argument #%d to 'read' (number has no integer representation)", argbase + i + 1);
        }
        count = (int64_t)d;
      }
      if (count < 0) lnc_runtime_error(S, "bad argument #%d to 'read' (invalid format)", argbase + i + 1);
      read_count(S, fp, (size_t)count, &v);
    } else {
      lnc_runtime_error(S, "bad argument #%d to 'read' (invalid format)", argbase + i + 1);
    }
    out[n++] = v;
    if (v.tag == LNC_TNIL) break;
  }
  if (ferror(fp)) return read_error(S, out, outcap);
  return n;
}

static int io_write_impl(lnc_state *S, FILE *fp, lnc_value *args, int nargs) {
  int i;
  for (i = 0; i < nargs; i++) {
    lnc_value v = args[i];
    if (v.tag == LNC_TSTR) fwrite(((lnc_str *)v.u.gc)->data, 1, ((lnc_str *)v.u.gc)->len, fp);
    else if (v.tag == LNC_TINT) fprintf(fp, "%lld", (long long)v.u.i);
    else if (v.tag == LNC_TNUM) fprintf(fp, "%.14g", v.u.n);
    else lnc_runtime_error(S, "bad argument #%d to 'write' (string expected, got %s)", i + 1, lnc_objtypename(S, v));
  }
  return 0;
}

static int lib_file_read(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_file *f = check_file(S, args, nargs, 1);
  return io_read_impl(S, check_open(S, f), args + 1, nargs - 1, 1, out, outcap);
}

static int lib_file_write(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_file *f = check_file(S, args, nargs, 1);
  io_write_impl(S, check_open(S, f), args + 1, nargs - 1);
  return lnc_ret1(out, outcap, args[0]);
}

static int lib_file_flush(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_file *f = check_file(S, args, nargs, 1);
  fflush(check_open(S, f));
  return lnc_ret1(out, outcap, args[0]);
}

static int lib_file_close(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_file *f = check_file(S, args, nargs, 1);
  int status = close_file(S, f);
  if (f->is_pipe && status >= 0) {
    /* like the reference: true/nil, "exit"|"signal", code */
    lnc_value vals[3];
    if (WIFEXITED(status)) {
      vals[0] = lnc_boolv(WEXITSTATUS(status) == 0);
      vals[1] = lnc_newstr_c(S, "exit");
      vals[2] = lnc_intv(WEXITSTATUS(status));
    } else {
      vals[0] = lnc_nilv();
      vals[1] = lnc_newstr_c(S, "signal");
      vals[2] = lnc_intv(WTERMSIG(status));
    }
    return lnc_return(out, outcap, vals, 3);
  }
  return lnc_ret1(out, outcap, lnc_boolv(1));
}

static int lib_file_seek(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_file *f = check_file(S, args, nargs, 1);
  FILE *fp = check_open(S, f);
  lnc_value w = lnc_arg(args, nargs, 2);
  const char *whence = "cur";
  int64_t off = 0;
  int wc;
  if (w.tag == LNC_TSTR) whence = ((lnc_str *)w.u.gc)->data;
  else if (w.tag != LNC_TNIL) lnc_runtime_error(S, "bad argument #2 to 'seek' (string expected)");
  if (nargs >= 3) off = lnc_checkint(S, args, nargs, 3);
  wc = strcmp(whence, "set") == 0 ? SEEK_SET
     : strcmp(whence, "end") == 0 ? SEEK_END
     : strcmp(whence, "cur") == 0 ? SEEK_CUR : -1;
  if (wc < 0) lnc_runtime_error(S, "bad argument #2 to 'seek' (invalid option '%s')", whence);
  if (fseek(fp, (long)off, wc) != 0) {
    if (outcap >= 1) out[0] = lnc_nilv();
    if (outcap >= 2) out[1] = lnc_newstr_c(S, strerror(errno));
    return outcap >= 2 ? 2 : 1;
  }
  return lnc_ret1(out, outcap, lnc_intv((int64_t)ftell(fp)));
}

/* Iterator shared by io.lines and file:lines: upvalues are the file, a
 * table of formats, whether EOF must close the file and the format count
 * (the table's array size can be larger than the number of formats). */
static int io_lines_iter(lnc_state *S, lnc_closure *cl, lnc_value *args, int nargs,
                         lnc_value *out, int outcap) {
  lnc_file *f = (lnc_file *)cl->upvals[0]->v.u.gc;
  lnc_table *fmts = (lnc_table *)cl->upvals[1]->v.u.gc;
  int closeeof = lnc_truthy(cl->upvals[2]->v);
  int nfmt = (int)cl->upvals[3]->v.u.i;
  FILE *fp;
  int n;
  (void)args; (void)nargs;
  fp = check_open(S, f);
  n = io_read_impl(S, fp, fmts->array, nfmt, 1, out, outcap);
  if (n == 0 || out[0].tag == LNC_TNIL) {
    /* first result false: EOF or error; error information is raised */
    if (n > 1) lnc_error(S, out[1]);
    if (closeeof) close_file(S, f);
    if (outcap >= 1) out[0] = lnc_nilv();
    return outcap >= 1 ? 1 : 0;
  }
  return n;  /* every requested value, not just the first */
}

static lnc_value make_lines(lnc_state *S, lnc_value file, int closeeof,
                            lnc_value *fmts, int nfmt) {
  lnc_value clv;
  lnc_closure *cl;
  lnc_value ft;
  int i;
  /* The caller's file may be a fresh object (io.lines(path) creates it just
   * before): root it across the allocations below, which can collect. */
  lnc_pushroot(S, file);
  clv = lnc_newcclosure_up(S, io_lines_iter, 4);
  lnc_pushroot(S, clv);
  cl = (lnc_closure *)clv.u.gc;
  ft = lnc_newtable(S);
  lnc_pushroot(S, ft);
  for (i = 0; i < nfmt; i++) lnc_rawset(S, ft, lnc_intv(i + 1), fmts[i]);
  cl->upvals[0] = lnc_newupval(S, file);
  cl->upvals[1] = lnc_newupval(S, ft);
  cl->upvals[2] = lnc_newupval(S, lnc_boolv(closeeof));
  cl->upvals[3] = lnc_newupval(S, lnc_intv(nfmt));
  lnc_poproot(S);
  lnc_poproot(S);
  lnc_poproot(S);
  return clv;
}

static int lib_file_lines(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  check_file(S, args, nargs, 1);
  return lnc_ret1(out, outcap, make_lines(S, args[0], 0, args + 1, nargs - 1));
}

static int lib_io_lines(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value v = lnc_arg(args, nargs, 1);
  if (v.tag == LNC_TNIL) {
    return lnc_ret1(out, outcap, make_lines(S, S->io_input, 0, args + 1, nargs - 1));
  }
  if (v.tag == LNC_TSTR) {
    FILE *fp = fopen(((lnc_str *)v.u.gc)->data, "r");
    lnc_value fv;
    if (!fp) lnc_runtime_error(S, "cannot open file '%s' (%s)", ((lnc_str *)v.u.gc)->data, strerror(errno));
    fv = lnc_newfile(S, fp, 0);
    /* formats are every argument after the file name */
    return lnc_ret1(out, outcap, make_lines(S, fv, 1, args + 1, nargs - 1));
  }
  lnc_runtime_error(S, "bad argument #1 to 'lines' (string expected, got %s)", lnc_objtypename(S, v));
  return 0;
}

static int lib_io_open(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_str *name = lnc_checkstr(S, args, nargs, 1);
  lnc_value mv = lnc_arg(args, nargs, 2);
  const char *mode = "r";
  FILE *fp;
  if (mv.tag == LNC_TSTR) mode = ((lnc_str *)mv.u.gc)->data;
  else if (mv.tag != LNC_TNIL) lnc_runtime_error(S, "bad argument #2 to 'open' (string expected)");
  if (mode[0] != 'r' && mode[0] != 'w' && mode[0] != 'a') {
    lnc_runtime_error(S, "bad argument #2 to 'open' (invalid mode)");
  }
  fp = fopen(name->data, mode);
  if (!fp) {
    if (outcap >= 1) out[0] = lnc_nilv();
    if (outcap >= 2) out[1] = lnc_newstr(S, "", 0);
    if (outcap >= 2) {
      int e = errno;
      char buf[512];
      snprintf(buf, sizeof(buf), "%s: %s", name->data, strerror(e));
      out[1] = lnc_newstr_c(S, buf);
      if (outcap >= 3) out[2] = lnc_intv(e);
    }
    return outcap >= 3 ? 3 : outcap >= 2 ? 2 : 1;
  }
  return lnc_ret1(out, outcap, lnc_newfile(S, fp, 0));
}

static int lib_io_tmpfile(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  FILE *fp;
  (void)args; (void)nargs;
  fp = tmpfile();
  if (!fp) {
    int e = errno;
    if (outcap >= 1) out[0] = lnc_nilv();
    if (outcap >= 2) out[1] = lnc_newstr_c(S, strerror(e));
    if (outcap >= 3) out[2] = lnc_intv(e);
    return outcap >= 3 ? 3 : outcap >= 2 ? 2 : 1;
  }
  return lnc_ret1(out, outcap, lnc_newfile(S, fp, 0));
}

static int lib_io_popen(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_str *cmd = lnc_checkstr(S, args, nargs, 1);
  lnc_value mv = lnc_arg(args, nargs, 2);
  const char *mode = "r";
  FILE *fp;
  if (mv.tag == LNC_TSTR) mode = ((lnc_str *)mv.u.gc)->data;
  else if (mv.tag != LNC_TNIL) lnc_runtime_error(S, "bad argument #2 to 'popen' (string expected)");
  if (strcmp(mode, "r") != 0 && strcmp(mode, "w") != 0) {
    lnc_runtime_error(S, "bad argument #2 to 'popen' (invalid mode)");
  }
  fp = popen(cmd->data, mode);
  if (!fp) {
    if (outcap >= 1) out[0] = lnc_nilv();
    if (outcap >= 2) {
      int e = errno;
      char buf[512];
      snprintf(buf, sizeof(buf), "%s: %s", cmd->data, strerror(e));
      out[1] = lnc_newstr_c(S, buf);
      if (outcap >= 3) out[2] = lnc_intv(e);
    }
    return outcap >= 2 ? 2 : 1;
  }
  return lnc_ret1(out, outcap, lnc_newpipe(S, fp));
}

static int lib_io_close(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value v = lnc_arg(args, nargs, 1);
  lnc_file *f = (v.tag == LNC_TFILE) ? (lnc_file *)v.u.gc : (lnc_file *)S->io_output.u.gc;
  close_file(S, f);
  return lnc_ret1(out, outcap, lnc_boolv(1));
}

static int lib_io_flush(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_file *f = (lnc_file *)S->io_output.u.gc;
  (void)args; (void)nargs;
  fflush(check_open(S, f));
  return lnc_ret1(out, outcap, lnc_boolv(1));
}

static int lib_io_write(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_file *f = (lnc_file *)S->io_output.u.gc;
  io_write_impl(S, check_open(S, f), args, nargs);
  return lnc_ret1(out, outcap, S->io_output);
}

static int lib_io_read(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_file *f = (lnc_file *)S->io_input.u.gc;
  return io_read_impl(S, check_open(S, f), args, nargs, 0, out, outcap);
}

static int lib_io_input(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value v = lnc_arg(args, nargs, 1);
  if (v.tag == LNC_TFILE) {
    check_open(S, (lnc_file *)v.u.gc);
    S->io_input = v;
  } else if (v.tag == LNC_TSTR) {
    FILE *fp = fopen(((lnc_str *)v.u.gc)->data, "r");
    if (!fp) lnc_runtime_error(S, "cannot open file '%s' (%s)", ((lnc_str *)v.u.gc)->data, strerror(errno));
    S->io_input = lnc_newfile(S, fp, 0);
  } else if (v.tag != LNC_TNIL) {
    lnc_runtime_error(S, "bad argument #1 to 'input' (FILE* expected, got %s)",
      lnc_objtypename(S, v));
  }
  return lnc_ret1(out, outcap, S->io_input);
}

static int lib_io_output(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value v = lnc_arg(args, nargs, 1);
  if (v.tag == LNC_TFILE) {
    check_open(S, (lnc_file *)v.u.gc);
    S->io_output = v;
  } else if (v.tag == LNC_TSTR) {
    FILE *fp = fopen(((lnc_str *)v.u.gc)->data, "w");
    if (!fp) lnc_runtime_error(S, "cannot open file '%s' (%s)", ((lnc_str *)v.u.gc)->data, strerror(errno));
    S->io_output = lnc_newfile(S, fp, 0);
  } else if (v.tag != LNC_TNIL) {
    lnc_runtime_error(S, "bad argument #1 to 'output' (FILE* expected, got %s)",
      lnc_objtypename(S, v));
  }
  return lnc_ret1(out, outcap, S->io_output);
}

static int lib_io_type(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value v = lnc_arg(args, nargs, 1);
  (void)S;
  if (v.tag != LNC_TFILE) return lnc_ret1(out, outcap, lnc_nilv());
  return lnc_ret1(out, outcap, lnc_newstr_c(S, ((lnc_file *)v.u.gc)->closed ? "closed file" : "file"));
}

/* __tostring for file handles; the address is informational only. */
static int file_tostring(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_file *f = check_file(S, args, nargs, 1);
  char buf[64];
  if (f->closed) return lnc_ret1(out, outcap, lnc_newstr_c(S, "file (closed)"));
  snprintf(buf, sizeof(buf), "file (%p)", (void *)f->fp);
  return lnc_ret1(out, outcap, lnc_newstr_c(S, buf));
}

/* ---------------- registration ---------------- */

/* Shared with luanc_co.c (declared in luanc_rt.h). */
void lnc_setfunc(lnc_state *S, lnc_table *t, const char *name, lnc_cfn fn) {
  lnc_value f = lnc_newcclosure(S, fn, 0);
  lnc_pushroot(S, f);
  {
    lnc_value k = lnc_newstr_c(S, name);
    lnc_rawset(S, lnc_tablev(t), k, f);
  }
  lnc_poproot(S);
}

/* Registers a plain field; the audit tool recognizes this shape. */
static void lnc_setlibfield(lnc_state *S, lnc_table *t, const char *name, lnc_value v) {
  lnc_pushroot(S, v);
  {
    lnc_value k = lnc_newstr_c(S, name);
    lnc_pushroot(S, v);
    lnc_pushroot(S, k);
    lnc_rawset(S, lnc_tablev(t), k, v);
    lnc_poproot(S);
    lnc_poproot(S);
  }
  lnc_poproot(S);
}

lnc_table *lnc_newlib(lnc_state *S, const char *name) {
  lnc_value t = lnc_newtable(S);
  lnc_pushroot(S, t);
  lnc_setglobal(S, name, t);
  {
    /* Like luaL_requiref: the library is also an entry of package.loaded,
     * so require("math") returns it. */
    lnc_value k = lnc_newstr_c(S, name);
    lnc_pushroot(S, k);
    lnc_rawset(S, lnc_tablev(S->loaded), k, t);
    lnc_poproot(S);
  }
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

/* The Lua searcher from package.path (dynamic builds): the first readable
 * file matching a template is compiled by the native loader and returned.
 * A file that exists but does not compile raises its diagnostic (the
 * reference would instead report it through the "not found" message). */

/* ---------------- package.searchers ----------------
 *
 * require asks the functions in package.searchers, in order, exactly like
 * the reference.  The table is an ordinary one: replacing an entry changes
 * how modules are found.  Strict AOT builds have no file system loader (the
 * modules are compiled in and preloaded), dynamic ones search package.path
 * and compile the file at run time. */

static int searcher_preload(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value name = lnc_arg(args, nargs, 1);
  lnc_value loader;
  char msg[600];
  if (name.tag != LNC_TSTR)
    lnc_runtime_error(S, "bad argument #1 to 'searcher_preload' (string expected, got %s)", lnc_objtypename(S, name));
  loader = lnc_rawget(S, lnc_tablev(S->modules), name);
  if (loader.tag == LNC_TNIL) {
    snprintf(msg, sizeof msg, "\n\tno field package.preload['%s']", lnc_strdata(name));
    return lnc_ret1(out, outcap, lnc_newstr_c(S, msg));
  }
  if (outcap >= 1) out[0] = loader;
  if (outcap >= 2) out[1] = lnc_newstr_c(S, ":preload:");
  return outcap < 2 ? outcap : 2;
}

static int searcher_lua(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value name = lnc_arg(args, nargs, 1);
  if (name.tag != LNC_TSTR)
    lnc_runtime_error(S, "bad argument #1 to 'searcher_lua' (string expected, got %s)", lnc_objtypename(S, name));
#ifdef LNC_DYNAMIC
  {
    lnc_value policy_err = lnc_load_policy_error(S);
    if (policy_err.tag != LNC_TNIL) lnc_error(S, policy_err);
  }
  lnc_value pkg = lnc_getglobal(S, "package");
  lnc_value path = pkg.tag == LNC_TTABLE ? lnc_getfield(S, pkg, lnc_newstr_c(S, "path")) : lnc_nilv();
  const char *modname = lnc_strdata(name), *p;
  char modpath[512], fname[1200];
  char *msgbuf = NULL;
  size_t msglen = 0, msgcap = 0;
  size_t i, j = 0;
  if (path.tag == LNC_TSTR) {
    for (i = 0; modname[i] && j + 1 < sizeof modpath; i++) {
      modpath[j++] = modname[i] == '.' ? '/' : modname[i];
    }
    modpath[j] = '\0';
    p = lnc_strdata(path);
    while (*p) {
      const char *sep = strchr(p, ';');
      size_t tlen = sep ? (size_t)(sep - p) : strlen(p);
      size_t n = 0, q;
      while (*p == ';') { p++; if (!*p) break; }
      if (!*p) break;
      sep = strchr(p, ';');
      tlen = sep ? (size_t)(sep - p) : strlen(p);
      for (q = 0; q < tlen; q++) {
        if (p[q] == '?') {
          size_t k, ml = strlen(modpath);
          if (n + ml + 1 >= sizeof fname) break;
          for (k = 0; k < ml; k++) fname[n++] = modpath[k];
        } else if (n + 2 < sizeof fname) {
          fname[n++] = p[q];
        }
      }
      fname[n] = '\0';
      if (n > 0) {
        FILE *probe = fopen(fname, "r");
        if (probe) {
          lnc_value src, err = lnc_nilv(), f;
          fclose(probe);
          src = lnc_readsource(S, lnc_newstr_c(S, fname));
          {
            char nb[1400];
            lnc_value lname;
            snprintf(nb, sizeof nb, "@%s", fname);
            lnc_pushroot(S, name);
            lname = lnc_newstr_c(S, nb);
            lnc_poproot(S);
            lnc_pushroot(S, lname);
            f = lnc_load_dynamic(S, src, lname, lnc_tablev(S->globals), &err);
            lnc_poproot(S);
          }
          if (f.tag != LNC_TFUNC) lnc_error(S, err);
          free(msgbuf);
          if (outcap >= 1) out[0] = f;
          if (outcap >= 2) out[1] = lnc_newstr_c(S, fname);
          return outcap < 2 ? outcap : 2;
        }
        {
          size_t need = (size_t)snprintf(NULL, 0, "\n\tno file '%s'", fname);
          if (msglen + need + 1 > msgcap) {
            msgcap = (msglen + need + 1) * 2;
            msgbuf = (char *)realloc(msgbuf, msgcap);
            if (!msgbuf) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
          }
          msglen += (size_t)snprintf(msgbuf + msglen, msgcap - msglen, "\n\tno file '%s'", fname);
        }
      }
      if (!sep) break;
      p = sep + 1;
    }
  }
  {
    lnc_value r = lnc_newstr(S, msgbuf ? msgbuf : "", msglen);
    free(msgbuf);
    return lnc_ret1(out, outcap, r);
  }
#else
  (void)name; (void)args; (void)nargs;
  return lnc_ret1(out, outcap,
    lnc_newstr_c(S, "\n\tstrict AOT mode: only preloaded modules"));
#endif
}

/* The C loaders exist so that a program that inspects them sees the
 * reference's shape; loading a shared library is Interop's surface
 * (package.loadlib), not implemented here. */
static int searcher_c(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value name = lnc_arg(args, nargs, 1);
  if (name.tag != LNC_TSTR)
    lnc_runtime_error(S, "bad argument #1 to 'searcher_c' (string expected, got %s)", lnc_objtypename(S, name));
  lnc_value pkg = lnc_getglobal(S, "package");
  lnc_value cpath = pkg.tag == LNC_TTABLE ? lnc_getfield(S, pkg, lnc_newstr_c(S, "cpath")) : lnc_nilv();
  const char *modname = lnc_strdata(name), *p;
  char modpath[512];
  char *msgbuf = NULL;
  size_t msglen = 0, msgcap = 0;
  size_t i, j = 0;
  if (cpath.tag == LNC_TSTR) {
    for (i = 0; modname[i] && j + 1 < sizeof modpath; i++) {
      modpath[j++] = modname[i] == '.' ? '/' : modname[i];
    }
    modpath[j] = '\0';
    p = lnc_strdata(cpath);
    while (*p) {
      const char *sep;
      size_t tlen, q, n = 0;
      char fname[1200];
      while (*p == ';') { p++; if (!*p) break; }
      if (!*p) break;
      sep = strchr(p, ';');
      tlen = sep ? (size_t)(sep - p) : strlen(p);
      for (q = 0; q < tlen; q++) {
        if (p[q] == '?') {
          size_t k, ml = strlen(modpath);
          if (n + ml + 1 >= sizeof fname) break;
          for (k = 0; k < ml; k++) fname[n++] = modpath[k];
        } else if (n + 2 < sizeof fname) {
          fname[n++] = p[q];
        }
      }
      fname[n] = '\0';
      {
        size_t need = (size_t)snprintf(NULL, 0, "\n\tno file '%s'", fname);
        if (msglen + need + 1 > msgcap) {
          msgcap = (msglen + need + 1) * 2;
          msgbuf = (char *)realloc(msgbuf, msgcap);
          if (!msgbuf) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
        }
        msglen += (size_t)snprintf(msgbuf + msglen, msgcap - msglen, "\n\tno file '%s'", fname);
      }
      if (!sep) break;
      p = sep + 1;
    }
  }
  {
    lnc_value r = lnc_newstr(S, msgbuf ? msgbuf : "", msglen);
    free(msgbuf);
    return lnc_ret1(out, outcap, r);
  }
}

static int searcher_croot(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  (void)args; (void)nargs;
  return lnc_ret1(out, outcap, lnc_newstr(S, "", 0));
}

int lnc_require(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value name = lnc_arg(args, nargs, 1);
  lnc_value v, loader = lnc_nilv(), extra = lnc_nilv();
  if (name.tag != LNC_TSTR) {
    lnc_runtime_error(S, "bad argument #1 to 'require' (string expected, got %s)", lnc_objtypename(S, name));
  }
  v = lnc_rawget(S, lnc_tablev(S->loaded), name);
  if (v.tag != LNC_TNIL) {
    if (v.tag == LNC_TTABLE && v.u.gc == (lnc_gcobj *)S->loading) {
      lnc_runtime_error(S, "loop or previous error loading module '%s'", lnc_strdata(name));
    }
    return lnc_ret1(out, outcap, v);
  }
  {
    lnc_value pkg = lnc_getglobal(S, "package");
    lnc_value searchers = pkg.tag == LNC_TTABLE
      ? lnc_getfield(S, pkg, lnc_newstr_c(S, "searchers")) : lnc_nilv();
    char *msgbuf = NULL;
    size_t msglen = 0, msgcap = 0;
    int i, n;
    if (searchers.tag != LNC_TTABLE) {
      lnc_runtime_error(S, "'package.searchers' must be a table");
    }
    n = (int)lnc_rawlen(S, searchers);
    for (i = 1; i <= n; i++) {
      lnc_value base[3];
      base[0] = lnc_rawget(S, searchers, lnc_intv(i));
      base[1] = name;
      base[2] = lnc_nilv();
      lnc_call(S, base, 1, 2);
      if (base[0].tag == LNC_TFUNC) {
        loader = base[0];
        extra = base[1];
        /* The loader must survive any collection before it is called. */
        lnc_pushroot(S, loader);
        lnc_pushroot(S, extra);
        break;
      }
      if (base[1].tag == LNC_TSTR) {
        const char *m = lnc_strdata(base[1]);
        size_t ml = lnc_strlen(base[1]);
        if (msglen + ml + 1 > msgcap) {
          msgcap = (msglen + ml + 1) * 2;
          msgbuf = (char *)realloc(msgbuf, msgcap);
          if (!msgbuf) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
        }
        memcpy(msgbuf + msglen, m, ml);
        msglen += ml;
      }
    }
    if (loader.tag == LNC_TNIL) {
      char head[600];
      lnc_value msg;
      snprintf(head, sizeof head, "module '%s' not found:", lnc_strdata(name));
      {
        size_t hl = strlen(head);
        char *all = (char *)malloc(hl + msglen + 1);
        if (!all) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
        memcpy(all, head, hl);
        if (msglen) memcpy(all + hl, msgbuf, msglen);
        msg = lnc_newstr(S, all, hl + msglen);
        free(all);
      }
      free(msgbuf);
      lnc_error(S, msg);
    }
    free(msgbuf);
  }
  lnc_rawset(S, lnc_tablev(S->loaded), name, lnc_tablev(S->loading));
  {
    lnc_value base[3];
    base[0] = loader;
    base[1] = name;
    base[2] = extra;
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
  lnc_poproot(S);
  lnc_poproot(S);
  return lnc_ret1(out, outcap, lnc_rawget(S, lnc_tablev(S->loaded), name));
}

/* package.searchpath(name, path [, sep [, rep]]): replaces sep ('.') by rep
 * ('/') in name and tries every ';'-separated template with '?' replaced by
 * the result.  Returns the first readable file or nil plus the list of
 * candidates, like the reference. */
static int lib_package_searchpath(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_str *name = lnc_checkstr(S, args, nargs, 1);
  lnc_str *path = lnc_checkstr(S, args, nargs, 2);
  lnc_value sepv = lnc_arg(args, nargs, 3), repv = lnc_arg(args, nargs, 4);
  const char *sep = sepv.tag == LNC_TSTR ? lnc_strdata(sepv) : ".";
  const char *rep = repv.tag == LNC_TSTR ? lnc_strdata(repv) : "/";
  size_t seplen = strlen(sep), replen = strlen(rep), nmlen = name->len;
  const char *nm = name->data;
  char *trans, *cand, *msg = NULL;
  size_t translen, count = 0, maxcand, msglen = 0, msgcap = 0;
  const char *p;
  int found = 0;
  if (seplen > 0) {
    size_t i = 0;
    while (i + seplen <= nmlen) {
      if (memcmp(nm + i, sep, seplen) == 0) { count++; i += seplen; }
      else i++;
    }
  } else {
    sep = ""; seplen = 0;
  }
  translen = nmlen - count * seplen + count * replen;
  trans = (char *)malloc(translen + 1);
  if (!trans) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
  {
    size_t i = 0, o = 0;
    while (i < nmlen) {
      if (seplen > 0 && i + seplen <= nmlen && memcmp(nm + i, sep, seplen) == 0) {
        memcpy(trans + o, rep, replen); o += replen; i += seplen;
      } else trans[o++] = nm[i++];
    }
    trans[o] = '\0';
  }
  maxcand = path->len + translen + 1;
  cand = (char *)malloc(maxcand);
  if (!cand) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
  p = path->data;
  while (*p) {
    const char *semi, *q;
    size_t tlen, o = 0;
    FILE *probe;
    while (*p == ';') p++;  /* empty templates are skipped */
    if (!*p) break;
    semi = strchr(p, ';');
    tlen = semi ? (size_t)(semi - p) : strlen(p);
    for (q = p; q < p + tlen; q++) {
      if (*q == '?') {
        memcpy(cand + o, trans, translen); o += translen;
      } else cand[o++] = *q;
    }
    cand[o] = '\0';
    probe = fopen(cand, "r");
    if (probe) { fclose(probe); found = 1; break; }
    /* remember the candidate in the error message */
    {
      size_t need = (size_t)snprintf(NULL, 0, "\n\tno file '%s'", cand);
      if (msglen + need + 1 > msgcap) {
        msgcap = (msglen + need + 1) * 2;
        msg = (char *)realloc(msg, msgcap);
        if (!msg) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
      }
      snprintf(msg + msglen, need + 1, "\n\tno file '%s'", cand);
      msglen += need;
    }
    p = semi ? semi + 1 : p + tlen;
  }
  if (found) {
    lnc_value r = lnc_newstr_c(S, cand);
    free(trans); free(cand); free(msg);
    return lnc_ret1(out, outcap, r);
  }
  free(trans); free(cand);
  if (outcap >= 1) out[0] = lnc_nilv();
  if (outcap >= 2) out[1] = lnc_newstr(S, msg ? msg : "", msg ? msglen : 0);
  free(msg);
  return outcap >= 2 ? 2 : 1;
}

void lnc_openlibs(lnc_state *S) {
  lnc_table *G = S->globals;
  lnc_table *strlib, *tbllib, *mathlib, *oslib, *iolib, *utf8lib, *filelib;
  lnc_value string_mt, file_mt;

  /* module registry used by require */
  S->modules = lnc_newtable_raw(S);
  S->loaded = lnc_newtable_raw(S);
  S->loading = lnc_newtable_raw(S);
  /* Internal content-hash helper for the compiler's signature module. */
  lnc_setfunc(S, S->registry, "__luanc_hash_parts", lib_hash_parts);

  /* base */
  lnc_setfunc(S, G, "print", lib_print);
  lnc_setfunc(S, G, "warn", lib_warn);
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
  lnc_setfunc(S, G, "load", lib_load);
  lnc_setfunc(S, G, "loadfile", lib_loadfile);
  lnc_setfunc(S, G, "dofile", lib_dofile);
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
    lnc_value k = lnc_newstr_c(S, "_G");
    lnc_pushroot(S, k);
    lnc_rawset(S, lnc_tablev(S->loaded), k, lnc_tablev(G));
    lnc_poproot(S);
  }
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
  {
    lnc_value dblib = lnc_newtable(S);
    lnc_pushroot(S, dblib);
    lnc_setfunc(S, (lnc_table *)dblib.u.gc, "getinfo", lib_debug_getinfo);
    lnc_setfunc(S, (lnc_table *)dblib.u.gc, "sethook", lib_debug_sethook);
    lnc_setfunc(S, (lnc_table *)dblib.u.gc, "gethook", lib_debug_gethook);
    lnc_setfunc(S, (lnc_table *)dblib.u.gc, "traceback", lib_debug_traceback);
    lnc_setfunc(S, (lnc_table *)dblib.u.gc, "getregistry", lib_debug_getregistry);
    lnc_setfunc(S, (lnc_table *)dblib.u.gc, "getmetatable", lib_debug_getmetatable);
    lnc_setfunc(S, (lnc_table *)dblib.u.gc, "setmetatable", lib_debug_setmetatable);
    lnc_setfunc(S, (lnc_table *)dblib.u.gc, "getupvalue", lib_debug_getupvalue);
    lnc_setfunc(S, (lnc_table *)dblib.u.gc, "setupvalue", lib_debug_setupvalue);
    lnc_setfunc(S, (lnc_table *)dblib.u.gc, "getlocal", lib_debug_getlocal);
    lnc_setfunc(S, (lnc_table *)dblib.u.gc, "setlocal", lib_debug_setlocal);
    lnc_setfunc(S, (lnc_table *)dblib.u.gc, "upvalueid", lib_debug_upvalueid);
    lnc_setfunc(S, (lnc_table *)dblib.u.gc, "upvaluejoin", lib_debug_upvaluejoin);
    lnc_setfunc(S, (lnc_table *)dblib.u.gc, "setuservalue", lib_debug_setuservalue);
    lnc_setfunc(S, (lnc_table *)dblib.u.gc, "getuservalue", lib_debug_getuservalue);
    lnc_setglobal(S, "debug", dblib);
    {
      lnc_value k = lnc_newstr_c(S, "debug");
      lnc_pushroot(S, k);
      lnc_rawset(S, lnc_tablev(S->loaded), k, dblib);
      lnc_poproot(S);
    }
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
  lnc_setfunc(S, strlib, "pack", lib_str_pack);
  lnc_setfunc(S, strlib, "packsize", lib_str_packsize);
  lnc_setfunc(S, strlib, "unpack", lib_str_unpack);
  lnc_setfunc(S, strlib, "dump", lib_str_dump);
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
  lnc_setfunc(S, tbllib, "move", lib_tbl_move);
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
  lnc_setfunc(S, mathlib, "sin", lib_math_sin);
  lnc_setfunc(S, mathlib, "cos", lib_math_cos);
  lnc_setfunc(S, mathlib, "tan", lib_math_tan);
  lnc_setfunc(S, mathlib, "asin", lib_math_asin);
  lnc_setfunc(S, mathlib, "acos", lib_math_acos);
  lnc_setfunc(S, mathlib, "atan", lib_math_atan);
  lnc_setfunc(S, mathlib, "exp", lib_math_exp);
  lnc_setfunc(S, mathlib, "log", lib_math_log);
  lnc_setfunc(S, mathlib, "deg", lib_math_deg);
  lnc_setfunc(S, mathlib, "rad", lib_math_rad);
  lnc_setfunc(S, mathlib, "modf", lib_math_modf);
  lnc_setfunc(S, mathlib, "ult", lib_math_ult);
  lnc_setfunc(S, mathlib, "fmod", lib_math_fmod);
  lnc_setfunc(S, mathlib, "tointeger", lib_math_tointeger);
  lnc_setfunc(S, mathlib, "type", lib_math_type);
  lnc_setfunc(S, mathlib, "random", lib_math_random);
  lnc_setfunc(S, mathlib, "randomseed", lib_math_randomseed);
  /* the reference seeds the generator with time and address at open */
  {
    uint64_t rs[4];
    lnc_setseed(rs, (uint64_t)time(NULL), (uint64_t)(size_t)S);
    lnc_randstore(S, rs);
  }
  {
    lnc_setlibfield(S, mathlib, "pi", lnc_numv(3.141592653589793));
    lnc_setlibfield(S, mathlib, "huge", lnc_numv(HUGE_VAL));
    lnc_setlibfield(S, mathlib, "maxinteger", lnc_intv(INT64_MAX));
    lnc_setlibfield(S, mathlib, "mininteger", lnc_intv(INT64_MIN));
  }

  /* os */
  oslib = lnc_newlib(S, "os");
  lnc_setfunc(S, oslib, "clock", lib_os_clock);
  lnc_setfunc(S, oslib, "time", lib_os_time);
  lnc_setfunc(S, oslib, "date", lib_os_date);
  lnc_setfunc(S, oslib, "getenv", lib_os_getenv);
  lnc_setfunc(S, oslib, "exit", lib_os_exit);
  lnc_setfunc(S, oslib, "remove", lib_os_remove);
  lnc_setfunc(S, oslib, "rename", lib_os_rename);
  lnc_setfunc(S, oslib, "tmpname", lib_os_tmpname);
  lnc_setfunc(S, oslib, "difftime", lib_os_difftime);
  lnc_setfunc(S, oslib, "execute", lib_os_execute);
  lnc_setfunc(S, oslib, "setlocale", lib_os_setlocale);

  /* utf8 */
  utf8lib = lnc_newlib(S, "utf8");
  lnc_setfunc(S, utf8lib, "char", lib_utf8_char);
  lnc_setfunc(S, utf8lib, "len", lib_utf8_len);
  lnc_setfunc(S, utf8lib, "codepoint", lib_utf8_codepoint);
  lnc_setfunc(S, utf8lib, "offset", lib_utf8_offset);
  lnc_setfunc(S, utf8lib, "codes", lib_utf8_codes);
  {
    /* charpattern = "[\0-\x7F\xC2-\xFD][\x80-\xBF]*" */
    static const char pat[] = "[\0-\x7F\xC2-\xFD][\x80-\xBF]*";
    lnc_setlibfield(S, utf8lib, "charpattern", lnc_newstr(S, pat, sizeof(pat) - 1));
  }

  /* io: file handles share one metatable; methods are its __index */
  filelib = (lnc_table *)lnc_newtable(S).u.gc;
  {
    lnc_value flv = lnc_tablev(filelib);
    lnc_pushroot(S, flv);
    lnc_setfunc(S, filelib, "read", lib_file_read);
    lnc_setfunc(S, filelib, "write", lib_file_write);
    lnc_setfunc(S, filelib, "lines", lib_file_lines);
    lnc_setfunc(S, filelib, "seek", lib_file_seek);
    lnc_setfunc(S, filelib, "close", lib_file_close);
    lnc_setfunc(S, filelib, "flush", lib_file_flush);
    file_mt = lnc_newtable(S);
    lnc_pushroot(S, file_mt);
    {
      lnc_value k = lnc_newstr_c(S, "__index");
      lnc_pushroot(S, flv);
      lnc_pushroot(S, k);
      lnc_rawset(S, file_mt, k, flv);
      lnc_poproot(S);
      lnc_poproot(S);
    }
    {
      /* Each freshly allocated key/value must be rooted while the next
       * allocation runs: with LUANC_GCSTRESS a GC can happen inside
       * lnc_newstr_c/lnc_newcclosure and collect an unrooted temporary
       * (heap-use-after-free later seen in lnc_propagate). */
      lnc_value k = lnc_newstr_c(S, "__name");
      lnc_pushroot(S, k);
      lnc_value v = lnc_newstr_c(S, "FILE*");
      lnc_pushroot(S, v);
      lnc_rawset(S, file_mt, k, v);
      lnc_poproot(S);
      lnc_poproot(S);
    }
    {
      lnc_value k = lnc_newstr_c(S, "__close");
      lnc_pushroot(S, k);
      lnc_value v = lnc_newcclosure(S, lib_file_close, 0);
      lnc_pushroot(S, v);
      lnc_rawset(S, file_mt, k, v);
      lnc_poproot(S);
      lnc_poproot(S);
    }
    {
      lnc_value k = lnc_newstr_c(S, "__tostring");
      lnc_pushroot(S, k);
      lnc_value v = lnc_newcclosure(S, file_tostring, 0);
      lnc_pushroot(S, v);
      lnc_rawset(S, file_mt, k, v);
      lnc_poproot(S);
      lnc_poproot(S);
    }
    {
      /* The reference exposes a __gc metamethod on file handles; calling it
       * without a handle is an argument error named '__gc'. */
      lnc_value k = lnc_newstr_c(S, "__gc");
      lnc_pushroot(S, k);
      lnc_value v = lnc_newcclosure(S, lib_file_close, 0);
      lnc_pushroot(S, v);
      lnc_rawset(S, file_mt, k, v);
      lnc_poproot(S);
      lnc_poproot(S);
    }
    lnc_poproot(S);
    lnc_poproot(S);
  }
  {
    /* The reference names a file handle "FILE*" (LUA_FILEHANDLE) in
     * messages; type() still says userdata. */
    lnc_value k = lnc_newstr_c(S, "__name");
    lnc_pushroot(S, k);
    lnc_value v = lnc_newstr_c(S, "FILE*");
    lnc_pushroot(S, v);
    lnc_rawset(S, file_mt, k, v);
    lnc_poproot(S);
    lnc_poproot(S);
  }
  S->file_meta = (lnc_table *)file_mt.u.gc;

  iolib = lnc_newlib(S, "io");
  lnc_setfunc(S, iolib, "write", lib_io_write);
  lnc_setfunc(S, iolib, "flush", lib_io_flush);
  lnc_setfunc(S, iolib, "read", lib_io_read);
  lnc_setfunc(S, iolib, "open", lib_io_open);
  lnc_setfunc(S, iolib, "tmpfile", lib_io_tmpfile);
  lnc_setfunc(S, iolib, "popen", lib_io_popen);
  lnc_setfunc(S, iolib, "close", lib_io_close);
  lnc_setfunc(S, iolib, "lines", lib_io_lines);
  lnc_setfunc(S, iolib, "input", lib_io_input);
  lnc_setfunc(S, iolib, "output", lib_io_output);
  lnc_setfunc(S, iolib, "type", lib_io_type);
  {
    lnc_value in = lnc_newfile(S, stdin, 1);
    lnc_value ou, er;
    lnc_pushroot(S, in);
    ou = lnc_newfile(S, stdout, 1);
    lnc_pushroot(S, ou);
    er = lnc_newfile(S, stderr, 1);
    lnc_pushroot(S, er);
    S->io_input = in;
    S->io_output = ou;
    lnc_setlibfield(S, iolib, "stdin", in);
    lnc_setlibfield(S, iolib, "stdout", ou);
    lnc_setlibfield(S, iolib, "stderr", er);
    lnc_poproot(S); lnc_poproot(S); lnc_poproot(S);
  }

  lnc_open_coroutine(S);

  /* ---------------- package library ---------------- */

/* package: config is plain data; loaded/preload are the very tables
   * require uses, so user code that inspects or edits them sees the real
   * module state.  path is LUA_PATH (or a default) because dynamic builds
   * search it at run time; strict builds compile every module in and never
   * use it (L-007). */
  {
    lnc_table *pkg = lnc_newlib(S, "package");
    const char *lp = getenv("LUA_PATH");
    const char *def = "./?.lua;./?/init.lua";
    char pathbuf[2048];
    size_t n = 0;
#if defined(_WIN32)
    lnc_setlibfield(S, pkg, "config", lnc_newstr_c(S, "\\\n;\n?\n!\n-\n"));
#else
    lnc_setlibfield(S, pkg, "config", lnc_newstr_c(S, "/\n;\n?\n!\n-\n"));
#endif
    lnc_setlibfield(S, pkg, "loaded", lnc_tablev(S->loaded));
    lnc_setlibfield(S, pkg, "preload", lnc_tablev(S->modules));
    if (lp && *lp) {
      /* ";;" means the default path, like the reference */
      const char *q = lp;
      while (*q && n + 1 < sizeof pathbuf) {
        if (q[0] == ';' && q[1] == ';') {
          size_t dl = strlen(def);
          if (n + dl + 3 < sizeof pathbuf) {
            pathbuf[n++] = ';';
            memcpy(pathbuf + n, def, dl);
            n += dl;
            pathbuf[n++] = ';';
          }
          q += 2;
        } else {
          pathbuf[n++] = *q++;
        }
      }
    } else {
      n = strlen(def);
      memcpy(pathbuf, def, n);
    }
    pathbuf[n] = '\0';
    lnc_setlibfield(S, pkg, "path", lnc_newstr_c(S, pathbuf));
    {
      /* Dynamic C loading (package.loadlib) is Interop's surface, so cpath
       * only reflects the environment or the Linux default template. */
      const char *cp = getenv("LUA_CPATH");
      lnc_setlibfield(S, pkg, "cpath", lnc_newstr_c(S, (cp && *cp) ? cp : "./?.so"));
    }
    lnc_setfunc(S, pkg, "searchpath", lib_package_searchpath);
    {
      lnc_value searchers = lnc_newtable(S);
      lnc_pushroot(S, searchers);
      {
        /* the closure is fresh: root it across the insertion, which
         * may grow the table and run the GC */
        lnc_value f = lnc_newcclosure(S, searcher_preload, 0);
        lnc_pushroot(S, f);
        lnc_rawset(S, searchers, lnc_intv(1), f);
        lnc_poproot(S);
      }
      {
        /* the closure is fresh: root it across the insertion, which
         * may grow the table and run the GC */
        lnc_value f = lnc_newcclosure(S, searcher_lua, 0);
        lnc_pushroot(S, f);
        lnc_rawset(S, searchers, lnc_intv(2), f);
        lnc_poproot(S);
      }
      {
        /* the closure is fresh: root it across the insertion, which
         * may grow the table and run the GC */
        lnc_value f = lnc_newcclosure(S, searcher_c, 0);
        lnc_pushroot(S, f);
        lnc_rawset(S, searchers, lnc_intv(3), f);
        lnc_poproot(S);
      }
      {
        /* the closure is fresh: root it across the insertion, which
         * may grow the table and run the GC */
        lnc_value f = lnc_newcclosure(S, searcher_croot, 0);
        lnc_pushroot(S, f);
        lnc_rawset(S, searchers, lnc_intv(4), f);
        lnc_poproot(S);
      }
      lnc_setlibfield(S, pkg, "searchers", searchers);
      lnc_poproot(S);
    }
  }
}
