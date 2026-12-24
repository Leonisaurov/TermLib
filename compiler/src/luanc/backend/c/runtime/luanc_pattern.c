/* Lua 5.4 pattern matching and the string functions that use it:
 * find, match, gmatch and gsub.
 *
 * This is an original implementation written for LuaNC from the
 * documented pattern language; no Lua source file is copied.  The
 * matcher is a recursive backtracking engine with a depth guard, as in
 * the reference semantics.
 */
#include "luanc_pattern.h"

#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define LNC_MAXCAPTURES 32
#define LNC_MAXMATCHDEPTH 200
#define CAP_UNFINISHED (-1)
#define CAP_POSITION (-2)

typedef struct LncMatch {
  lnc_state *S;
  const char *src_init;
  const char *src_end;
  const char *p_end;
  int matchdepth;
  struct { const char *init; ptrdiff_t len; } capture[LNC_MAXCAPTURES];
  int level;
} LncMatch;

static const char *do_match(LncMatch *ms, const char *s, const char *p);

/* ---------------- small buffer ---------------- */

typedef struct {
  char *data;
  size_t len;
  size_t cap;
} LncBuf;

static void buf_grow(LncBuf *b, size_t extra) {
  if (b->len + extra > b->cap) {
    size_t newcap = b->cap ? b->cap : 64;
    while (b->len + extra > newcap) newcap *= 2;
    b->data = (char *)realloc(b->data, newcap);
    if (!b->data) {
      fprintf(stderr, "luanc: out of memory\n");
      exit(1);
    }
    b->cap = newcap;
  }
}

static void buf_add(LncBuf *b, const char *s, size_t n) {
  /* memcpy with a null destination is undefined even for n == 0, and
   * buf_grow leaves data NULL while the capacity needed is zero. */
  if (n == 0) return;
  buf_grow(b, n);
  memcpy(b->data + b->len, s, n);
  b->len += n;
}

static void buf_addchar(LncBuf *b, char c) {
  buf_grow(b, 1);
  b->data[b->len++] = c;
}

/* ---------------- argument helpers ---------------- */

static lnc_value arg_at(lnc_value *args, int nargs, int i) {
  return i <= nargs ? args[i - 1] : lnc_nilv();
}

static lnc_str *check_str(lnc_state *S, lnc_value *args, int nargs, int i) {
  lnc_value v = arg_at(args, nargs, i);
  if (v.tag == LNC_TINT || v.tag == LNC_TNUM) {
    /* numbers are coerced like the reference; the converted value stays in
     * the caller's argument window so the GC sees it */
    v = lnc_tostring(S, v);
    args[i - 1] = v;
  }
  if (v.tag != LNC_TSTR) {
    lnc_runtime_error(S, "bad argument #%d (string expected, got %s)", i, lnc_objtypename(S, v));
  }
  return (lnc_str *)v.u.gc;
}

static int64_t opt_int(lnc_state *S, lnc_value *args, int nargs, int i, int64_t def) {
  lnc_value v = arg_at(args, nargs, i);
  lnc_value n;
  if (v.tag == LNC_TNIL) return def;
  if (lnc_tonumber(v, &n)) {
    if (n.tag == LNC_TINT) return n.u.i;
    if (n.u.n >= -9223372036854775808.0 && n.u.n < 9223372036854775808.0) {
      return (int64_t)n.u.n;
    }
  }
  lnc_runtime_error(S, "bad argument #%d (number expected, got %s)", i, lnc_objtypename(S, v));
  return 0;
}

/* ---------------- character classes ---------------- */

static int match_class(int c, int cl) {
  int res;
  unsigned char uc = (unsigned char)c;
  switch (tolower(cl)) {
    case 'a': res = isalpha(uc); break;
    case 'c': res = iscntrl(uc); break;
    case 'd': res = isdigit(uc); break;
    case 'g': res = isgraph(uc); break;
    case 'l': res = islower(uc); break;
    case 'p': res = ispunct(uc); break;
    case 's': res = isspace(uc); break;
    case 'u': res = isupper(uc); break;
    case 'w': res = isalnum(uc); break;
    case 'x': res = isxdigit(uc); break;
    case 'z': res = (uc == 0); break;
    default: return cl == c;
  }
  if (isupper(cl)) res = !res;   /* uppercase classes are the complement */
  return res;
}

static int match_bracket(int c, const char *p, const char *ec) {
  int sig = 1;
  if (*(p + 1) == '^') {
    sig = 0;
    p++;
  }
  while (++p < ec) {
    if (*p == '%') {
      p++;
      if (match_class(c, (unsigned char)*p)) return sig;
    } else if (*(p + 1) == '-' && (p + 2 < ec)) {
      p += 2;
      if ((unsigned char)*(p - 2) <= c && c <= (unsigned char)*p) return sig;
    } else if ((unsigned char)*p == c) {
      return sig;
    }
  }
  return sig == 0 ? 1 : 0;
}

static int single_match(int c, const char *p, const char *ep) {
  switch (*p) {
    case '.': return 1;
    case '%': return match_class(c, (unsigned char)*(p + 1));
    case '[': return match_bracket(c, p, ep - 1);
    default: return (unsigned char)*p == c;
  }
}

static const char *class_end(LncMatch *ms, const char *p) {
  switch (*p++) {
    case '%':
      if (p >= ms->p_end) lnc_runtime_error(ms->S, "malformed pattern (ends with '%%')");
      return p + 1;
    case '[':
      if (*p == '^') p++;
      do {
        if (p >= ms->p_end) lnc_runtime_error(ms->S, "malformed pattern (missing ']')");
        if (*(p++) == '%' && p < ms->p_end) p++;
      } while (*p != ']');
      return p + 1;
    default:
      return p;
  }
}

/* ---------------- captures ---------------- */

static int capture_to_close(LncMatch *ms) {
  int level = ms->level - 1;
  for (; level >= 0; level--) {
    if (ms->capture[level].len == CAP_UNFINISHED) return level;
  }
  return -1;
}

static const char *start_capture(LncMatch *ms, const char *s, const char *p, int what) {
  const char *res;
  int level = ms->level;
  if (level >= LNC_MAXCAPTURES) lnc_runtime_error(ms->S, "too many captures");
  ms->capture[level].len = what;
  ms->capture[level].init = s;
  ms->level = level + 1;
  res = do_match(ms, s, p);
  if (res == NULL) ms->level--;
  return res;
}

static const char *end_capture(LncMatch *ms, const char *s, const char *p) {
  const char *res;
  int l = capture_to_close(ms);
  if (l < 0) lnc_runtime_error(ms->S, "invalid pattern capture");
  ms->capture[l].len = s - ms->capture[l].init;
  res = do_match(ms, s, p);
  if (res == NULL) ms->capture[l].len = CAP_UNFINISHED;
  return res;
}

static const char *match_capture(LncMatch *ms, const char *s, int l) {
  size_t len;
  l = l - '1';
  if (l < 0 || l >= ms->level || ms->capture[l].len == CAP_UNFINISHED) {
    lnc_runtime_error(ms->S, "invalid capture index %%%d", (int)(l + 1));
  }
  len = (size_t)ms->capture[l].len;
  if ((size_t)(ms->src_end - s) >= len && memcmp(ms->capture[l].init, s, len) == 0) {
    return s + len;
  }
  return NULL;
}

static lnc_value one_capture(LncMatch *ms, int i, const char *s, const char *e) {
  if (i >= ms->level) {
    if (i == 0) return lnc_newstr(ms->S, s, (size_t)(e - s));
    lnc_runtime_error(ms->S, "invalid capture index %%%d", i + 1);
  } else {
    ptrdiff_t l = ms->capture[i].len;
    if (l == CAP_UNFINISHED) lnc_runtime_error(ms->S, "unfinished capture");
    if (l == CAP_POSITION) return lnc_intv(ms->capture[i].init - ms->src_init + 1);
    return lnc_newstr(ms->S, ms->capture[i].init, (size_t)l);
  }
  return lnc_nilv();
}

static int push_captures(LncMatch *ms, const char *s, const char *e, lnc_value *out, int outcap) {
  int i;
  int nlevels = (ms->level == 0 && s) ? 1 : ms->level;
  for (i = 0; i < nlevels; i++) {
    if (i >= outcap) break;
    out[i] = one_capture(ms, i, s, e);
  }
  return nlevels < outcap ? nlevels : outcap;
}

static int captures_to_array(LncMatch *ms, const char *s, const char *e, lnc_value *out, int max) {
  int i;
  int nlevels = (ms->level == 0 && s) ? 1 : ms->level;
  if (nlevels > max) lnc_runtime_error(ms->S, "too many captures");
  for (i = 0; i < nlevels; i++) out[i] = one_capture(ms, i, s, e);
  return nlevels;
}

/* ---------------- matcher ---------------- */

static const char *match_expand(LncMatch *ms, const char *s, const char *p, const char *ep, int min) {
  ptrdiff_t i = 0;
  if (!min) {
    while (s + i < ms->src_end && single_match((unsigned char)s[i], p, ep)) i++;
    while (i >= 0) {
      const char *res = do_match(ms, s + i, ep + 1);
      if (res) return res;
      i--;
    }
    return NULL;
  }
  for (;;) {
    const char *res = do_match(ms, s + i, ep + 1);
    if (res) return res;
    if (s + i < ms->src_end && single_match((unsigned char)s[i], p, ep)) i++;
    else return NULL;
  }
}

static const char *do_match(LncMatch *ms, const char *s, const char *p) {
  const char *res;
  if (ms->matchdepth-- == 0) lnc_runtime_error(ms->S, "pattern too complex");
  while (p < ms->p_end) {
    int c = (unsigned char)*p;
    if (c == '(') {
      if (p + 1 < ms->p_end && p[1] == ')') res = start_capture(ms, s, p + 2, CAP_POSITION);
      else res = start_capture(ms, s, p + 1, CAP_UNFINISHED);
      ms->matchdepth++;
      return res;
    } else if (c == ')') {
      res = end_capture(ms, s, p + 1);
      ms->matchdepth++;
      return res;
    } else if (c == '$' && p + 1 == ms->p_end) {
      ms->matchdepth++;
      return (s == ms->src_end) ? s : NULL;
    } else if (c == '%' && p + 1 < ms->p_end && p[1] == 'b') {
      const char *q = p + 2;
      int b, e2, cont = 1;
      if (q + 1 >= ms->p_end) {
        lnc_runtime_error(ms->S, "malformed pattern (missing arguments to '%%b')");
      }
      if (s >= ms->src_end || *s != *q) { ms->matchdepth++; return NULL; }
      b = (unsigned char)*q;
      e2 = (unsigned char)q[1];
      while (++s < ms->src_end) {
        if ((unsigned char)*s == e2) {
          if (--cont == 0) break;
        } else if ((unsigned char)*s == b) {
          cont++;
        }
      }
      if (cont != 0 || s >= ms->src_end) { ms->matchdepth++; return NULL; }
      s++; /* consume the closing char */
      p += 4;
      continue;
    } else if (c == '%' && p + 1 < ms->p_end && p[1] == 'f') {
      const char *ep;
      int previous;
      p += 2;
      if (p >= ms->p_end || *p != '[') {
        lnc_runtime_error(ms->S, "missing '[' after '%%f' in pattern");
      }
      ep = class_end(ms, p);
      previous = (s == ms->src_init) ? 0 : (unsigned char)*(s - 1);
      if (!match_bracket(previous, p, ep - 1) &&
          match_bracket((unsigned char)*s, p, ep - 1)) {
        p = ep;
        continue;
      }
      ms->matchdepth++;
      return NULL;
    } else if (c == '%' && p + 1 < ms->p_end && p[1] >= '0' && p[1] <= '9') {
      s = match_capture(ms, s, (unsigned char)p[1]);
      if (s == NULL) { ms->matchdepth++; return NULL; }
      p += 2;
      continue;
    } else {
      const char *ep = class_end(ms, p);
      int suffix = (ep < ms->p_end) ? (unsigned char)*ep : 0;
      if (s >= ms->src_end || !single_match((unsigned char)*s, p, ep)) {
        if (suffix == '*' || suffix == '?' || suffix == '-') {
          p = ep + 1;
          continue;
        }
        ms->matchdepth++;
        return NULL;
      }
      switch (suffix) {
        case '?': {
          res = do_match(ms, s + 1, ep + 1);
          if (res) { ms->matchdepth++; return res; }
          p = ep + 1;
          continue;
        }
        case '+': res = match_expand(ms, s + 1, p, ep, 0); ms->matchdepth++; return res;
        case '*': res = match_expand(ms, s, p, ep, 0); ms->matchdepth++; return res;
        case '-': res = match_expand(ms, s, p, ep, 1); ms->matchdepth++; return res;
        default:
          s++;
          p = ep;
          continue;
      }
    }
  }
  ms->matchdepth++;
  return s;
}

static void match_init(LncMatch *ms, lnc_state *S, const char *src, size_t srclen,
                       const char *p, size_t plen) {
  ms->S = S;
  ms->src_init = src;
  ms->src_end = src + srclen;
  ms->p_end = p + plen;
  ms->level = 0;
  ms->matchdepth = LNC_MAXMATCHDEPTH;
}

/* ---------------- find / match ---------------- */

static const char *mem_find(const char *s1, size_t l1, const char *s2, size_t l2) {
  if (l2 == 0) return s1;
  while (l1 >= l2) {
    /* Only positions with l2 bytes left can match: never read past the end. */
    const char *p = (const char *)memchr(s1, *s2, l1 - l2 + 1);
    if (!p) return NULL;
    if (memcmp(p, s2, l2) == 0) return p;
    l1 -= (size_t)(p - s1) + 1;
    s1 = p + 1;
  }
  return NULL;
}

static int find_aux(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap, int find) {
  lnc_str *s = check_str(S, args, nargs, 1);
  lnc_str *p = check_str(S, args, nargs, 2);
  int64_t init = opt_int(S, args, nargs, 3, 1);
  if (init < 0) init = (int64_t)s->len + init + 1;
  if (init < 1) init = 1;
  if (init > (int64_t)s->len + 1) {
    if (outcap >= 1) out[0] = lnc_nilv();
    return outcap >= 1 ? 1 : 0;
  }
  if (find && lnc_truthy(arg_at(args, nargs, 4))) {
    const char *pos = mem_find(s->data + init - 1, s->len - (size_t)(init - 1), p->data, p->len);
    if (!pos) {
      if (outcap >= 1) out[0] = lnc_nilv();
      return outcap >= 1 ? 1 : 0;
    }
    if (outcap >= 1) out[0] = lnc_intv(pos - s->data + 1);
    if (outcap >= 2) out[1] = lnc_intv(pos - s->data + (int64_t)p->len);
    return outcap < 2 ? outcap : 2;
  }
  {
    int anchor = (p->len > 0 && p->data[0] == '^');
    const char *pp = p->data + (anchor ? 1 : 0);
    size_t plen = p->len - (anchor ? 1 : 0);
    const char *s1 = s->data + init - 1;
    LncMatch ms;
    while (s1 <= s->data + s->len) {
      const char *e;
      match_init(&ms, S, s->data, s->len, pp, plen);
      e = do_match(&ms, s1, pp);
      if (e) {
        if (find) {
          int n = 0;
          if (n < outcap) out[n] = lnc_intv(s1 - s->data + 1);
          n++;
          if (n < outcap) out[n] = lnc_intv(e - s->data);
          n++;
          if (n < outcap) n += push_captures(&ms, NULL, NULL, out + n, outcap - n);
          return n < outcap ? n : outcap;
        }
        return push_captures(&ms, s1, e, out, outcap);
      }
      s1++;
      if (anchor) break;
    }
  }
  if (outcap >= 1) out[0] = lnc_nilv();
  return outcap >= 1 ? 1 : 0;
}

int lnc_str_find(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  return find_aux(S, args, nargs, out, outcap, 1);
}

int lnc_str_match(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  return find_aux(S, args, nargs, out, outcap, 0);
}

/* ---------------- gmatch ---------------- */

static int gmatch_iter(lnc_state *S, lnc_closure *cl, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_str *s = (lnc_str *)cl->upvals[0]->v.u.gc;
  lnc_str *p = (lnc_str *)cl->upvals[1]->v.u.gc;
  int64_t start = cl->upvals[2]->v.u.i;
  int64_t lastmatch = cl->upvals[3]->v.u.i;  /* end of the last accepted match (-1: none) */
  int64_t i;
  (void)args; (void)nargs;
  for (i = start; i <= (int64_t)s->len; i++) {
    LncMatch ms;
    const char *e;
    match_init(&ms, S, s->data, s->len, p->data, p->len);
    e = do_match(&ms, s->data + i, p->data);
    /* An empty match exactly at the end of the previous match is rejected:
     * the loop then advances one byte, like the reference. */
    if (e && (int64_t)(e - s->data) != lastmatch) {
      int64_t end = e - s->data;
      cl->upvals[2]->v = lnc_intv(end);
      cl->upvals[3]->v = lnc_intv(end);
      return push_captures(&ms, s->data + i, e, out, outcap);
    }
  }
  return 0;
}

int lnc_str_gmatch(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_str *s = check_str(S, args, nargs, 1);
  lnc_str *p = check_str(S, args, nargs, 2);
  /* The optional init is relative to the end when negative and starts at 1
   * (the reference's posrelatI).  It is not clamped above len+1: a position
   * past the end simply matches nothing. */
  int64_t init = 1;
  if (nargs >= 3 && args[2].tag != LNC_TNIL) {
    init = opt_int(S, args, nargs, 3, 1);
    if (init == 0) init = 1;
    else if (init < 0) {
      if (init < -(int64_t)s->len) init = 1;
      else init = (int64_t)s->len + init + 1;
    }
  }
  lnc_value clv = lnc_newcclosure_up(S, gmatch_iter, 4);
  lnc_closure *cl;
  lnc_pushroot(S, clv);
  cl = (lnc_closure *)clv.u.gc;
  cl->upvals[0] = lnc_newupval(S, lnc_strv(s));
  cl->upvals[1] = lnc_newupval(S, lnc_strv(p));
  cl->upvals[2] = lnc_newupval(S, lnc_intv(init - 1));
  cl->upvals[3] = lnc_newupval(S, lnc_intv(-1));
  lnc_poproot(S);
  if (outcap >= 1) out[0] = clv;
  return outcap >= 1 ? 1 : 0;
}

/* ---------------- gsub ---------------- */

static void add_whole_or_error(LncBuf *b, lnc_value v, const char *s, const char *e) {
  if (v.tag == LNC_TSTR) {
    buf_add(b, ((lnc_str *)v.u.gc)->data, ((lnc_str *)v.u.gc)->len);
  } else if (v.tag == LNC_TINT) {
    char tmp[64];
    int n = snprintf(tmp, sizeof(tmp), "%lld", (long long)v.u.i);
    buf_add(b, tmp, (size_t)n);
  } else if (v.tag == LNC_TNUM) {
    char tmp[64];
    int n = snprintf(tmp, sizeof(tmp), "%.14g", v.u.n);
    buf_add(b, tmp, (size_t)n);
  } else {
    buf_add(b, s, (size_t)(e - s));
  }
}

static void add_s(LncMatch *ms, LncBuf *b, const char *s, const char *e, lnc_str *news) {
  size_t i;
  for (i = 0; i < news->len; i++) {
    char c = news->data[i];
    if (c != '%') {
      buf_addchar(b, c);
    } else {
      i++;
      if (i >= news->len) lnc_runtime_error(ms->S, "invalid use of '%%' in replacement string");
      c = news->data[i];
      if (c == '%') {
        buf_addchar(b, '%');
      } else if (c == '0') {
        buf_add(b, s, (size_t)(e - s));
      } else if (c >= '1' && c <= '9') {
        lnc_value cap = one_capture(ms, c - '1', s, e);
        add_whole_or_error(b, cap, s, e);
      } else {
        lnc_runtime_error(ms->S, "invalid use of '%%' in replacement string");
      }
    }
  }
}

/* Appends one replacement; returns whether it changed the subject (the
 * reference returns the original string when nothing changed). */
static int add_value(LncMatch *ms, LncBuf *b, const char *s, const char *e, lnc_value repl) {
  lnc_state *S = ms->S;
  if (repl.tag == LNC_TSTR) {
    add_s(ms, b, s, e, (lnc_str *)repl.u.gc);
    return 1;
  } else if (repl.tag == LNC_TINT || repl.tag == LNC_TNUM) {
    add_whole_or_error(b, repl, s, e);
    return 1;
  } else if (repl.tag == LNC_TFUNC) {
    lnc_value base[1 + LNC_MAXCAPTURES];
    int nargs, i;
    base[0] = repl;
    nargs = captures_to_array(ms, s, e, base + 1, LNC_MAXCAPTURES);
    for (i = 1; i <= nargs; i++) lnc_pushroot(S, base[i]);
    lnc_inctny(S);   /* the replacement function cannot yield (reference rule) */
    lnc_call(S, base, nargs, 1);
    lnc_dectny(S);
    for (i = 1; i <= nargs; i++) lnc_poproot(S);
    if (base[0].tag == LNC_TSTR || base[0].tag == LNC_TINT || base[0].tag == LNC_TNUM) {
      add_whole_or_error(b, base[0], s, e);
      return 1;
    } else if (lnc_truthy(base[0])) {
      lnc_runtime_error(S, "invalid replacement value (a %s)", lnc_objtypename(S, base[0]));
    } else {
      buf_add(b, s, (size_t)(e - s));  /* keep the original text */
      return 0;
    }
  } else if (repl.tag == LNC_TTABLE) {
    lnc_value key = one_capture(ms, 0, s, e);
    lnc_value v;
    lnc_pushroot(S, key);
    v = lnc_gettable(S, repl, key);
    lnc_poproot(S);
    if (v.tag == LNC_TSTR || v.tag == LNC_TINT || v.tag == LNC_TNUM) {
      add_whole_or_error(b, v, s, e);
      return 1;
    } else if (lnc_truthy(v)) {
      lnc_runtime_error(S, "invalid replacement value (a %s)", lnc_objtypename(S, v));
    } else {
      buf_add(b, s, (size_t)(e - s));  /* keep the original text */
      return 0;
    }
  } else {
    lnc_runtime_error(S, "bad argument #3 to 'gsub' (string/function/table expected)");
  }
  return 0;
}

int lnc_str_gsub(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_str *s = check_str(S, args, nargs, 1);
  lnc_str *p = check_str(S, args, nargs, 2);
  lnc_value repl = arg_at(args, nargs, 3);
  int64_t max_n = (arg_at(args, nargs, 4).tag != LNC_TNIL)
    ? opt_int(S, args, nargs, 4, (int64_t)s->len + 1)
    : (int64_t)s->len + 1;
  int anchor = (p->len > 0 && p->data[0] == '^');
  const char *pp = p->data + (anchor ? 1 : 0);
  size_t plen = p->len - (anchor ? 1 : 0);
  const char *src = s->data;
  const char *s1 = src;
  const char *lastmatch = NULL;  /* end of the last accepted match */
  int changed = 0;
  int64_t n = 0;
  LncBuf b = { NULL, 0, 0 };

  if (repl.tag != LNC_TSTR && repl.tag != LNC_TINT && repl.tag != LNC_TNUM &&
      repl.tag != LNC_TFUNC && repl.tag != LNC_TTABLE) {
    lnc_runtime_error(S, "bad argument #3 to 'gsub' (string/function/table expected)");
  }
  while (n < max_n) {
    LncMatch ms;
    const char *e;
    match_init(&ms, S, src, s->len, pp, plen);
    e = do_match(&ms, s1, pp);
    if (e && e != lastmatch) {  /* match? (an empty match at the end of the last one is not) */
      n++;
      changed = add_value(&ms, &b, s1, e, repl) | changed;
      s1 = lastmatch = e;
    } else if (s1 < src + s->len) {  /* otherwise, skip one character */
      buf_addchar(&b, *s1++);
    } else {
      break;
    }
    if (anchor) break;
  }
  if (!changed) {  /* no changes? return the original string */
    free(b.data);
    if (outcap >= 1) out[0] = lnc_strv(s);
    if (outcap >= 2) out[1] = lnc_intv(n);
    return outcap < 2 ? outcap : 2;
  }
  if (s1 < src + s->len) buf_add(&b, s1, (size_t)(src + s->len - s1));
  {
    lnc_value result = lnc_newstr(S, b.data ? b.data : "", b.len);
    free(b.data);
    if (outcap >= 1) out[0] = result;
    if (outcap >= 2) out[1] = lnc_intv(n);
    return outcap < 2 ? outcap : 2;
  }
}
