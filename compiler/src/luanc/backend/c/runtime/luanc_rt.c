#ifndef _GNU_SOURCE
#define _GNU_SOURCE 1
#endif

/* LuaNC native runtime implementation.
 *
 * Normal builds provide value semantics and services without an interpreter;
 * the experimental dynamic IR subset is guarded by an explicit build macro.
 * Memory is managed by a precise mark-and-sweep collector.  GC safe
 * points are allocation entry points; every GC value that must survive
 * another allocation is either reachable from a root (frame, constant
 * pool, registry) or protected with lnc_pushroot.
 */
#include "luanc_rt.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include <stdarg.h>
#include <inttypes.h>
#include <limits.h>
#include <time.h>
#if defined(__unix__) || defined(__APPLE__)
#include <sys/resource.h>
#endif

#define LNC_INITIAL_GC ((size_t)1024 * 1024)
/* Direct x86-64 native dynamic backend: the compiler emits machine code
 * for a loaded chunk and the runtime maps it into this process.  Only
 * built into dynamic hosts on Linux x86-64; all other targets keep the
 * external C toolchain path. */
#if defined(LNC_DYNAMIC) && defined(__linux__) && \
    (defined(__x86_64__) || defined(__aarch64__))
#define LNC_JIT 1
#endif
#ifdef LNC_JIT
static void lnc_jit_release_luafn(lnc_state *S, lnc_luafn fn);
static void lnc_jit_closestate(lnc_state *S);
#endif
/* Short strings are interned (like the reference): equal byte sequences
 * share one object, so allocation, memory and string-key lookups all
 * shrink.  The intern table holds no GC marks - it is a weak cache: the
 * sweep drops entries whose string is unreachable. */
#define LNC_MAXSHORTLEN 64
#define LNC_STRTOMB ((lnc_str *)(uintptr_t)1)
static void lnc_strt_rehash(lnc_state *S, size_t newcap);
#define LNC_MININT INT64_MIN
#define LNC_MAXINT INT64_MAX
#define LNC_IR_STRING_CACHE_LIMIT 64u

/* ------------------------------------------------------------------ */
/* Memory and GC objects                                              */
/* ------------------------------------------------------------------ */

static void *lnc_mem(lnc_state *S, size_t sz) {
  void *p = malloc(sz ? sz : 1);
  if (p == NULL) {
    fprintf(stderr, "luanc: out of memory\n");
    exit(1);
  }
  S->bytes += sz;
  S->alloc_bytes += sz;
  S->alloc_blocks++;
  if (S->bytes > S->peak_bytes) S->peak_bytes = S->bytes;
  return p;
}

static void lnc_memfree(lnc_state *S, void *p, size_t sz) {
  if (p) {
    free(p);
    if (S->bytes >= sz) S->bytes -= sz; else S->bytes = 0;
  }
}

static lnc_gcobj *lnc_gcnew(lnc_state *S, int type, size_t sz) {
  lnc_gcobj *o = (lnc_gcobj *)lnc_mem(S, sz);
  o->type = (unsigned char)type;
  o->marked = 0;
  o->next = S->objects;
  S->objects = o;
  S->alloc_type[type]++;
  S->alloc_type_bytes[type] += sz;
  return o;
}

static void lnc_markobj(lnc_state *S, lnc_gcobj *o);

static void lnc_markvalue(lnc_state *S, lnc_value v) {
  switch (v.tag) {
    case LNC_TSTR: case LNC_TTABLE: case LNC_TFUNC: case LNC_TFILE: case LNC_TTHREAD:
      lnc_markobj(S, v.u.gc);
      break;
    default: break;
  }
}

static void lnc_markobj(lnc_state *S, lnc_gcobj *o) {
  if (o == NULL || o->marked) return;
  o->marked = 1;
  if (S->marktop >= S->markcap) {
    int newcap = S->markcap ? S->markcap * 2 : 64;
    lnc_gcobj **ns = (lnc_gcobj **)realloc(S->markstack, (size_t)newcap * sizeof(lnc_gcobj *));
    if (!ns) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
    S->markstack = ns;
    S->markcap = newcap;
  }
  S->markstack[S->marktop++] = o;
}

static void lnc_freestr(lnc_state *S, lnc_str *s) {
  size_t sz = offsetof(lnc_str, data) + s->len + 1;
  lnc_memfree(S, s, sz);
}

static void lnc_freetable(lnc_state *S, lnc_table *t) {
  if (t->array) lnc_memfree(S, t->array, (size_t)t->asize * sizeof(lnc_value));
  if (t->nodes) lnc_memfree(S, t->nodes, (size_t)t->hcap * sizeof(lnc_node));
  lnc_memfree(S, t, sizeof(lnc_table));
}

static void lnc_freeclosure(lnc_state *S, lnc_closure *c) {
  size_t sz = sizeof(lnc_closure) + (size_t)(c->nup > 0 ? c->nup - 1 : 0) * sizeof(lnc_upval *);
  if (c->ir_string_constants)
    lnc_memfree(S, c->ir_string_constants,
                (size_t)c->ir_string_constant_count * sizeof(lnc_value));
#ifdef LNC_JIT
  if (!c->is_c && c->f.lfn) lnc_jit_release_luafn(S, c->f.lfn);
#endif
  lnc_memfree(S, c, sz);
}

/* Weak tables ------------------------------------------------------- */

/* Most callers use literal metamethod names. Keep this helper inline so the
 * compiler can fold their length and hash setup into each call site. */
static inline lnc_value lnc_table_getcstr(lnc_table *t, const char *key);

/* 0 = strong, 1 = weak keys, 2 = weak values, 3 = ephemeron. */
static int lnc_table_weakness(lnc_table *t) {
  lnc_value mode;
  int w = 0;
  if (!t->metatable) return 0;
  mode = lnc_table_getcstr(t->metatable, "__mode");
  if (mode.tag == LNC_TSTR) {
    lnc_str *s = (lnc_str *)mode.u.gc;
    if (memchr(s->data, 'k', s->len)) w |= 1;
    if (memchr(s->data, 'v', s->len)) w |= 2;
  }
  return w;
}

static void lnc_addweak(lnc_state *S, lnc_table *t) {
  if (S->nweak >= S->weakcap) {
    int newcap = S->weakcap ? S->weakcap * 2 : 8;
    lnc_table **n = (lnc_table **)realloc(S->weaklist, (size_t)newcap * sizeof(lnc_table *));
    if (!n) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
    S->weaklist = n;
    S->weakcap = newcap;
  }
  S->weaklist[S->nweak++] = t;
}

/* A value that vanishes from a weak table unless it is reachable
 * elsewhere.  Strings are never removed (they are values for weakness in
 * the reference) and are marked so they stay alive while referenced. */
static int lnc_cleared(lnc_state *S, lnc_value v) {
  switch (v.tag) {
    case LNC_TSTR:
      ((lnc_gcobj *)v.u.gc)->marked = 1;
      return 0;
    case LNC_TTABLE: case LNC_TFUNC: case LNC_TFILE: case LNC_TTHREAD:
      return !v.u.gc->marked;
    default:
      return 0;
  }
}

/* Marks everything a thread holds: its entry, transferred values, the
 * thread it is waiting for, and its execution state (value stack, frame
 * cells, pending to-be-closed cells, error object, tail buffer and
 * temporary roots).  The running thread's state lives in lnc_state; a
 * suspended thread's in its own struct. */
static void lnc_markthread(lnc_state *S, lnc_thread *t) {
  lnc_frame *fr;
  lnc_value *stack;
  int stacktop, ntbc, tailn, ntemp, i;
  lnc_tbc *tbc;
  lnc_value error_value;
  lnc_value errhandler;
  lnc_value *tailbuf, *temp_roots;
  lnc_value hook;

  lnc_markvalue(S, t->entry);
  for (i = 0; i < t->nxfer; i++) lnc_markvalue(S, t->xfer[i]);
  if (t->resumer) lnc_markobj(S, &t->resumer->hdr);
  if (t == S->current) {
    fr = S->frames;
    stack = S->stack; stacktop = S->stacktop;
    tbc = S->tbc; ntbc = S->ntbc;
    error_value = S->error_value;
    errhandler = S->errhandler;
    tailbuf = S->tailbuf; tailn = S->tailn;
    temp_roots = S->temp_roots; ntemp = S->ntemp;
    hook = S->hook;
  } else {
    fr = t->st.frames;
    stack = t->st.stack; stacktop = t->st.stacktop;
    tbc = t->st.tbc; ntbc = t->st.ntbc;
    error_value = t->st.error_value;
    errhandler = t->st.errhandler;
    tailbuf = t->st.tailbuf; tailn = t->st.tailn;
    temp_roots = t->st.temp_roots; ntemp = t->st.ntemp;
    hook = t->st.hook;
  }
  for (i = 0; i < stacktop; i++) lnc_markvalue(S, stack[i]);
  for (; fr; fr = fr->prev) {
    for (i = 0; i < fr->n; i++) lnc_markvalue(S, fr->r[i]);
    /* the running function's closure: after a tail call it may exist only
     * here (AddressSanitizer caught debug.getinfo reading it) */
    if (fr->cl) lnc_markobj(S, &fr->cl->hdr);
    if (fr->cells) {
      for (i = 0; i < fr->ncells; i++) if (fr->cells[i]) lnc_markobj(S, &fr->cells[i]->hdr);
    }
  }
  for (i = 0; i < ntbc; i++) if (tbc[i].cell) lnc_markobj(S, &tbc[i].cell->hdr);
  lnc_markvalue(S, error_value);
  lnc_markvalue(S, errhandler);
  for (i = 0; i < tailn; i++) lnc_markvalue(S, tailbuf[i]);
  for (i = 0; i < ntemp; i++) lnc_markvalue(S, temp_roots[i]);
  lnc_markvalue(S, hook);
}

static void lnc_propagate(lnc_state *S) {
  int i;
  while (S->marktop > 0) {
    lnc_gcobj *o = S->markstack[--S->marktop];
    switch (o->type) {
      case LNC_GCSTR:
        break;
      case LNC_GCTABLE: {
        lnc_table *t = (lnc_table *)o;
        int weak = lnc_table_weakness(t);
        lnc_markobj(S, (lnc_gcobj *)t->metatable);
        if (weak != 0) lnc_addweak(S, t);
        if ((weak & 2) == 0) {
          for (i = 0; i < t->asize; i++) lnc_markvalue(S, t->array[i]);
        }
        for (i = 0; i < t->hcap; i++) {
          if ((weak & 1) == 0) lnc_markvalue(S, t->nodes[i].key);
          /* With weak keys the value is an ephemeron: it is marked later
           * only if the key turns out to be reachable. */
          if (!t->nodes[i].dead && weak == 0) lnc_markvalue(S, t->nodes[i].value);
        }
        break;
      }
      case LNC_GCCLOSURE: {
        lnc_closure *c = (lnc_closure *)o;
        if (c->ir_validated_code) lnc_markobj(S, c->ir_validated_code);
        if (c->ir_string_cache_code) lnc_markobj(S, c->ir_string_cache_code);
        for (i = 0; i < c->ir_string_constant_count; i++)
          lnc_markvalue(S, c->ir_string_constants[i]);
        for (i = 0; i < c->nup; i++) {
          if (c->upvals[i]) lnc_markobj(S, &c->upvals[i]->hdr);
        }
        break;
      }
      case LNC_GCUPVAL: {
        lnc_upval *u = (lnc_upval *)o;
        lnc_markvalue(S, u->v);
        break;
      }
      case LNC_GCTHREAD:
        lnc_markthread(S, (lnc_thread *)o);
        break;
      default:
        break;
    }
  }
}

/* Ephemerons: a value is reachable when its key is.  Iterate to a fixed
 * point because marking one value can mark another ephemeron's key. */
static void lnc_converge_ephemerons(lnc_state *S) {
  int changed = 1;
  while (changed) {
    int i;
    changed = 0;
    for (i = 0; i < S->nweak; i++) {
      lnc_table *t = S->weaklist[i];
      int w = lnc_table_weakness(t);
      int j;
      /* Ephemerons are tables with weak keys and strong values ('k').
       * With weak values too ('kv') the reference puts the table in the
       * all-weak list instead: its values are cleared even when the key
       * (a number, say) is alive. */
      if (w != 1) continue;
      for (j = 0; j < t->hcap; j++) {
        lnc_node *n = &t->nodes[j];
        if (n->dead || n->key.tag == LNC_TNIL) continue;
        if (!lnc_cleared(S, n->key) && n->value.tag != LNC_TNIL) {
          if (n->value.tag == LNC_TSTR) {
            lnc_markobj(S, n->value.u.gc);
          } else if ((n->value.tag == LNC_TTABLE || n->value.tag == LNC_TFUNC ||
                      n->value.tag == LNC_TFILE) && !n->value.u.gc->marked) {
            lnc_markobj(S, n->value.u.gc);
            changed = 1;
          }
        }
      }
    }
    if (changed) lnc_propagate(S);
  }
}

static void lnc_clearweak(lnc_state *S) {
  int i;
  for (i = 0; i < S->nweak; i++) {
    lnc_table *t = S->weaklist[i];
    int w = lnc_table_weakness(t);
    int j;
    if (w & 2) {
      for (j = 0; j < t->asize; j++) {
        if (t->array[j].tag != LNC_TNIL && lnc_cleared(S, t->array[j])) {
          t->array[j] = lnc_nilv();
        }
      }
      for (j = 0; j < t->hcap; j++) {
        lnc_node *n = &t->nodes[j];
        if (!n->dead && n->key.tag != LNC_TNIL && lnc_cleared(S, n->value)) {
          n->dead = 1;
          n->value = lnc_nilv();
          t->hcount--;
          t->hdead++;
        }
      }
    }
    if (w & 1) {
      for (j = 0; j < t->hcap; j++) {
        lnc_node *n = &t->nodes[j];
        if (!n->dead && n->key.tag != LNC_TNIL && lnc_cleared(S, n->key)) {
          n->dead = 1;
          n->value = lnc_nilv();
          t->hcount--;
          t->hdead++;
        }
      }
    }
  }
}

/* Finalizers ------------------------------------------------------- */

void lnc_mark_finalizable(lnc_state *S, lnc_gcobj *o) {
  int i;
  /* Objects created by a finalizer during state close are not queued for
   * finalization (the reference's GCSTPCLS), or a finalizer that creates
   * another finalizable object would never end. */
  if (S->gc_closing) return;
  for (i = 0; i < S->nfin; i++) if (S->finobj[i] == o) return;
  if (S->nfin >= S->fincap) {
    int newcap = S->fincap ? S->fincap * 2 : 8;
    lnc_gcobj **n = (lnc_gcobj **)realloc(S->finobj, (size_t)newcap * sizeof(lnc_gcobj *));
    if (!n) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
    S->finobj = n;
    S->fincap = newcap;
  }
  S->finobj[S->nfin++] = o;
}

static void lnc_finobj_remove(lnc_state *S, lnc_gcobj *o) {
  int i;
  for (i = 0; i < S->nfin; i++) {
    if (S->finobj[i] == o) {
      S->finobj[i] = S->finobj[--S->nfin];
      return;
    }
  }
}

/* Runs the __gc metamethod of `o` once, protected: errors in finalizers are
 * ignored (the reference only warns, and warnings are off by default).
 * Only tables can carry metatables in this runtime. */
static void lnc_call_finalizer(lnc_state *S, lnc_gcobj *o) {
  lnc_value v, mm;
  lnc_value base[3];
  if (o->type != LNC_GCTABLE) return;
  v = lnc_tablev((lnc_table *)o);
  mm = lnc_metamethod(S, v, "__gc");
  if (mm.tag == LNC_TNIL) return;
  base[0] = mm;
  base[1] = v;
  {
    const char *oldname = S->callname, *oldwhat = S->callwhat;
    S->callname = "__gc";
    S->callwhat = "metamethod";
    lnc_pcall(S, base, 2, NULL, 0);
    S->callname = oldname;
    S->callwhat = oldwhat;
  }
}

void lnc_fullgc(lnc_state *S) {
  int i;
  lnc_rootblock *rb;
  lnc_frame *fr;
  lnc_gcobj **pending = NULL;
  int npending = 0;
  clock_t stats_t0 = 0;

  if (S->gc_running) return;
  S->gc_running = 1;
  if (S->gc_stats) stats_t0 = clock();

  S->nweak = 0;

  /* roots */
  lnc_markobj(S, (lnc_gcobj *)S->globals);
  lnc_markobj(S, (lnc_gcobj *)S->registry);
  if (S->mainthread) lnc_markobj(S, (lnc_gcobj *)S->mainthread);
  if (S->current && S->current != S->mainthread) lnc_markobj(S, (lnc_gcobj *)S->current);
  lnc_markobj(S, (lnc_gcobj *)S->string_meta);
  lnc_markobj(S, (lnc_gcobj *)S->file_meta);
  {
    int i;
    for (i = 0; i <= LNC_TLIGHT; i++) lnc_markobj(S, (lnc_gcobj *)S->type_meta[i]);
  }
  lnc_markvalue(S, S->io_input);
  lnc_markvalue(S, S->io_output);
  lnc_markobj(S, (lnc_gcobj *)S->modules);
  lnc_markobj(S, (lnc_gcobj *)S->loaded);
  lnc_markobj(S, (lnc_gcobj *)S->loading);
  for (fr = S->frames; fr; fr = fr->prev) {
    for (i = 0; i < fr->n; i++) lnc_markvalue(S, fr->r[i]);
    if (fr->cl) lnc_markobj(S, &fr->cl->hdr);
    if (fr->cells) {
      for (i = 0; i < fr->ncells; i++) if (fr->cells[i]) lnc_markobj(S, &fr->cells[i]->hdr);
    }
  }
  for (rb = S->rootblocks; rb; rb = rb->next) {
    for (i = 0; i < rb->n; i++) lnc_markvalue(S, rb->values[i]);
  }
  for (i = 0; i < S->ntemp; i++) lnc_markvalue(S, S->temp_roots[i]);
  for (i = 0; i < S->ntbc; i++) if (S->tbc[i].cell) lnc_markobj(S, &S->tbc[i].cell->hdr);
  lnc_markvalue(S, S->error_value);
  lnc_markvalue(S, S->errhandler);
  for (i = 0; i < S->tailn; i++) lnc_markvalue(S, S->tailbuf[i]);

  /* propagate */
  lnc_propagate(S);

  /* weak tables: ephemeron fixed point, then clear dead entries.  This
   * runs before finalizable objects are resurrected: like the reference, a
   * weak reference to an object with a pending finalizer is cleared in the
   * same cycle that runs the finalizer. */
  lnc_converge_ephemerons(S);
  lnc_clearweak(S);

  /* Resurrect unreachable objects that still owe a finalizer: they (and
   * everything they reference) survive this cycle and the finalizers run
   * after the sweep in reverse order of registration. */
  if (S->nfin > 0) {
    int np = 0;
    pending = (lnc_gcobj **)malloc((size_t)S->nfin * sizeof(lnc_gcobj *));
    if (!pending) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
    for (i = 0; i < S->nfin; i++) {
      lnc_gcobj *o = S->finobj[i];
      if (!o->marked) {
        lnc_markobj(S, o);
        pending[np++] = o;
      }
    }
    npending = np;
    lnc_propagate(S);
    /* Resurrection can make weak tables (or keys of ephemerons) reachable
     * for the first time; run the weak pass again, as the reference does
     * after markbeingfnz, so a weak __gc metamethod is cleared before the
     * finalizer is looked up. */
    if (np > 0) {
      lnc_converge_ephemerons(S);
      lnc_clearweak(S);
    }
  }

  /* The intern table is a weak cache: drop every entry this cycle did not
   * mark, so it never keeps a string alive.  Runs after resurrection
   * propagation (a resurrected table may reference strings). */
  if (S->strtcap) {
    size_t si, live = 0, tomb = 0, removed = 0;
    size_t before = S->strtcount;
    for (si = 0; si < S->strtcap; si++) {
      lnc_str *e = S->strt[si];
      if (e == LNC_STRTOMB) {
        tomb++;
      } else if (e) {
        if (e->hdr.marked) {
          live++;
        } else {
          S->strt[si] = LNC_STRTOMB;
          tomb++;
          removed++;
        }
      }
    }
    if (S->gc_stats && live + removed != before) {
      fprintf(stderr, "luanc: intern count drifted: %zu recorded, %zu+%zu found\n",
        before, live, removed);
    }
    S->strtcount = live;
    S->strtdead = tomb;
    /* Tombstones slow every probe; if they dominate, compact now (the
     * array is already being scanned once per collection). */
    if (S->strtdead * 2 > S->strtcap) lnc_strt_rehash(S, S->strtcap);
  }

  /* sweep */
  {
    lnc_gcobj *o;
    lnc_gcobj **p = &S->objects;
    while (*p) {
      o = *p;
      if (o->marked) {
        o->marked = 0;
        p = &o->next;
      } else {
        *p = o->next;
        switch (o->type) {
          case LNC_GCSTR: lnc_freestr(S, (lnc_str *)o); break;
          case LNC_GCTABLE: lnc_freetable(S, (lnc_table *)o); break;
          case LNC_GCCLOSURE: lnc_freeclosure(S, (lnc_closure *)o); break;
          case LNC_GCUPVAL: lnc_memfree(S, o, sizeof(lnc_upval)); break;
          case LNC_GCFILE: {
            lnc_file *f = (lnc_file *)o;
            if (!f->closed && !f->is_std && f->fp) {
              if (f->is_pipe) pclose(f->fp); else fclose(f->fp);
            }
            lnc_memfree(S, o, sizeof(lnc_file));
            break;
          }
          case LNC_GCTHREAD: {
            lnc_thread *t = (lnc_thread *)o;
            lnc_thread_free_contents(S, t);
            lnc_memfree(S, o, sizeof(lnc_thread));
            break;
          }
          default: lnc_memfree(S, o, 0); break;
        }
      }
    }
  }

  /* Run the finalizers queued above; the object was already unlinked from
   * the finalizable list so a resurrection cannot finalize it twice. */
  for (i = npending - 1; i >= 0; i--) {
    lnc_finobj_remove(S, pending[i]);
    lnc_call_finalizer(S, pending[i]);
  }
  free(pending);

  if (S->gc_stats) {
    double dt = (double)(clock() - stats_t0) / CLOCKS_PER_SEC;
    S->gc_time += dt;
    if (dt > S->gc_pause_max) S->gc_pause_max = dt;
    S->gc_count++;
  }
  S->gc_running = 0;
  S->gc_stepacc = 0;
  S->gc_threshold = (size_t)((double)S->bytes * (double)S->gc_pause / 100.0);
  if (S->gc_threshold < LNC_INITIAL_GC) S->gc_threshold = LNC_INITIAL_GC;
}

void lnc_checkgc(lnc_state *S) {
  if (!S->gc_enabled) return;
  if (S->gc_running) return;
  if (S->gc_stress > 0) {
    S->gc_stress_count++;
    if (S->gc_stress_count % S->gc_stress == 0) lnc_fullgc(S);
    return;
  }
  if (S->bytes > S->gc_threshold) lnc_fullgc(S);
}

lnc_state *lnc_newstate(void) {
  lnc_state *S = (lnc_state *)calloc(1, sizeof(lnc_state));
  if (!S) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
  S->bytes = sizeof(lnc_state);
#ifdef LNC_DYNAMIC
  S->load_policy = LNC_LOAD_NATIVE;
#if defined(LNC_EXPERIMENTAL_IR_INTERP) && defined(LNC_JIT)
  if (getenv("LUANC_LOAD_POLICY") &&
      strcmp(getenv("LUANC_LOAD_POLICY"), "interpreter") == 0)
    S->load_policy = LNC_LOAD_INTERPRETER;
  else if (getenv("LUANC_LOAD_POLICY") &&
           strcmp(getenv("LUANC_LOAD_POLICY"), "jit") == 0)
    S->load_policy = LNC_LOAD_JIT;
#endif
#else
  S->load_policy = LNC_LOAD_DISABLED;
#endif
  S->gc_threshold = LNC_INITIAL_GC;
  S->gc_enabled = 1;
  S->gc_mode = 1;      /* the reference's default mode is generational */
  S->gc_stepmul = 100;  /* the reference's default step multiplier */
  {
    const char *stress = getenv("LUANC_GCSTRESS");
    if (stress && stress[0]) {
      int n = atoi(stress);
      S->gc_stress = n > 0 ? n : 1;
    }
  }
  S->gc_stats = getenv("LUANC_GCSTATS") != NULL;
  {
    /* Heap target after a collection: pause% of the live bytes.  The
     * reference's default pause is 200%; a larger value trades memory for
     * fewer collections (measured, see benchmarks/README.md). */
    const char *pause = getenv("LUANC_GCPAUSE");
    int p = pause && pause[0] ? atoi(pause) : 0;
    S->gc_pause = p >= 100 ? p : 200;
  }
  S->error_value = lnc_nilv();
  S->errhandler = lnc_nilv();
  S->stacksize = LNC_MAXSTACK;
  S->stack = (lnc_value *)malloc((size_t)S->stacksize * sizeof(lnc_value));
  if (!S->stack) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
  S->stacktop = 0;
  {
    S->cstack_base = lnc_cstack_ptr();
    S->cstack_limit = (size_t)4 << 20;
#if defined(__unix__) || defined(__APPLE__)
    {
      struct rlimit rl;
      if (getrlimit(RLIMIT_STACK, &rl) == 0 && rl.rlim_cur != RLIM_INFINITY &&
          rl.rlim_cur > ((size_t)1 << 20)) {
        S->cstack_limit = (size_t)rl.rlim_cur / 5 * 4; /* keep 20% headroom */
      }
    }
#endif
  }
  S->globals = lnc_newtable_raw(S);
  S->registry = lnc_newtable_raw(S);
  /* The main thread: its execution state is the one in lnc_state. */
  {
    /* Zero first, link after: memset over a linked object would erase
     * its `next` pointer and cut the GC list. */
    lnc_thread *main = (lnc_thread *)lnc_mem(S, sizeof(lnc_thread));
    memset(main, 0, sizeof(lnc_thread));
    main->hdr.type = LNC_GCTHREAD;
    main->hdr.marked = 0;
    main->hdr.next = S->objects;
    S->objects = &main->hdr;
    main->S = S;
    main->ismain = 1;
    main->started = 1;
    main->status = LNC_CORUNNING;
    main->entry = lnc_nilv();
    S->mainthread = main;
    S->current = main;
  }
  return S;
}

int lnc_set_load_policy(lnc_state *S, int policy) {
  if (!S || (policy != LNC_LOAD_NATIVE && policy != LNC_LOAD_DISABLED &&
             policy != LNC_LOAD_INTERPRETER && policy != LNC_LOAD_JIT)) return 0;
  /* Never reinterpret an unavailable backend as native compilation. */
  if (policy == LNC_LOAD_INTERPRETER || policy == LNC_LOAD_JIT) {
#if !defined(LNC_DYNAMIC) || !defined(LNC_EXPERIMENTAL_IR_INTERP) || !defined(LNC_JIT)
    return 0;
#endif
  }
#ifndef LNC_DYNAMIC
  if (policy == LNC_LOAD_NATIVE) return 0;
#endif
  S->load_policy = policy;
  return 1;
}

int lnc_get_load_policy(const lnc_state *S) {
  return S ? S->load_policy : LNC_LOAD_DISABLED;
}

void lnc_closestate(lnc_state *S) {
  lnc_gcobj *o;
  /* Closing the state runs every pending finalizer, reachable or not, in
   * reverse registration order (like lua_close).  A finalizer may register
   * new ones, so drain the list; the guard bounds pathological re-registration. */
  S->gc_closing = 1;
  {
    int guard = 0;
    while (S->nfin > 0 && guard++ < 100000) {
      lnc_gcobj *fin = S->finobj[--S->nfin];
      lnc_call_finalizer(S, fin);
    }
  }
  o = S->objects;
  while (o) {
    lnc_gcobj *next = o->next;
    switch (o->type) {
      case LNC_GCSTR: lnc_freestr(S, (lnc_str *)o); break;
      case LNC_GCTABLE: lnc_freetable(S, (lnc_table *)o); break;
      case LNC_GCCLOSURE: lnc_freeclosure(S, (lnc_closure *)o); break;
      case LNC_GCUPVAL: free(o); break;
      case LNC_GCTHREAD:
        lnc_thread_free_contents(S, (lnc_thread *)o);
        free(o);
        break;
      default: free(o); break;
    }
    o = next;
  }
  while (S->rootblocks) {
    lnc_rootblock *n = S->rootblocks;
    S->rootblocks = n->next;
    free(n);
  }
#ifdef LNC_JIT
  lnc_jit_closestate(S);
#endif
  free(S->markstack);
  free(S->weaklist);
  free(S->tailbuf);
  free(S->temp_roots);
  free(S->tbc);
  free(S->stack);
  free(S->finobj);
  free(S->strt);
  if (S->gc_stats) {
    static const char *tnames[] = { "?", "str", "table", "closure", "upval", "file", "thread" };
    int ti;
    fprintf(stderr,
      "luanc gc stats: allocated %zu bytes in %zu blocks; peak live %zu bytes; "
      "%d collections in %.1f ms (max pause %.2f ms)\n",
      S->alloc_bytes, S->alloc_blocks, S->peak_bytes,
      S->gc_count, S->gc_time * 1000.0, S->gc_pause_max * 1000.0);
    for (ti = 1; ti <= 7; ti++) {
      if (S->alloc_type[ti]) {
        fprintf(stderr, "  %-8s %9zu objects %12zu bytes\n",
          tnames[ti], S->alloc_type[ti], S->alloc_type_bytes[ti]);
      }
    }
  }
  free(S);
}

void lnc_addroot(lnc_state *S, lnc_value *values, int n) {
  lnc_rootblock *rb = (lnc_rootblock *)malloc(sizeof(lnc_rootblock));
  if (!rb) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
  rb->values = values;
  rb->n = n;
  rb->next = S->rootblocks;
  S->rootblocks = rb;
}

void lnc_pushroot(lnc_state *S, lnc_value v) {
  if (S->ntemp >= S->captemp) {
    int newcap = S->captemp ? S->captemp * 2 : 16;
    lnc_value *n = (lnc_value *)realloc(S->temp_roots, (size_t)newcap * sizeof(lnc_value));
    if (!n) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
    S->temp_roots = n;
    S->captemp = newcap;
  }
  S->temp_roots[S->ntemp++] = v;
}

void lnc_poproot(lnc_state *S) {
  if (S->ntemp > 0) S->ntemp--;
}

/* ------------------------------------------------------------------ */
/* Strings                                                            */
/* ------------------------------------------------------------------ */

static uint32_t lnc_hashbytes(const char *s, size_t len) {
  uint32_t h = 2166136261u;
  size_t i;
  for (i = 0; i < len; i++) {
    h ^= (uint32_t)(unsigned char)s[i];
    h *= 16777619u;
  }
  return h;
}

/* Short strings are interned: see the comment at LNC_MAXSHORTLEN. */

static void lnc_strt_rehash(lnc_state *S, size_t newcap) {
  lnc_str **old = S->strt;
  size_t oldcap = S->strtcap, i;
  S->strt = (lnc_str **)calloc(newcap, sizeof(lnc_str *));
  if (!S->strt) {
    fprintf(stderr, "luanc: out of memory (interning %zu entries into %zu slots)\n",
      S->strtcount, newcap);
    exit(1);
  }
  S->strtcap = newcap;
  S->strtdead = 0;
  {
    size_t n = 0;
    for (i = 0; i < oldcap; i++) {
      lnc_str *e = old[i];
      if (e && e != LNC_STRTOMB) {
        size_t j = e->hash & (newcap - 1);
        while (S->strt[j]) j = (j + 1) & (newcap - 1);
        S->strt[j] = e;
        n++;
      }
    }
    S->strtcount = n;   /* recounted from the table itself */
  }
  free(old);
}

/* Looks (data,len,hash) up in the intern table.  No allocation: a hit
 * returns the shared string, a miss returns NULL. */
static lnc_str *lnc_intern_get(lnc_state *S, const char *data, size_t len, uint32_t hash) {
  size_t mask, i;
  if (!S->strtcap) return NULL;
  mask = S->strtcap - 1;
  i = hash & mask;
  for (;;) {
    lnc_str *e = S->strt[i];
    if (!e) return NULL;
    if (e != LNC_STRTOMB && e->hash == hash && e->len == len &&
        memcmp(e->data, data, len) == 0) {
      return e;
    }
    i = (i + 1) & mask;
  }
}

/* Inserts s; no equal entry exists (lnc_intern_get missed). */
static void lnc_intern_put(lnc_state *S, lnc_str *s) {
  size_t mask, i, tomb;
  if ((S->strtcount + S->strtdead + 1) * 4 >= S->strtcap * 3) {
    /* Grow when the live entries alone need more room; otherwise the
     * pressure comes from tombstones and a same-size rehash compacts them. */
    if (S->strtcap == 0 || (S->strtcount + 1) * 4 >= S->strtcap * 3) {
      lnc_strt_rehash(S, S->strtcap ? S->strtcap * 2 : 128);
    } else {
      lnc_strt_rehash(S, S->strtcap);
    }
  }
  mask = S->strtcap - 1;
  i = s->hash & mask;
  tomb = 0;
  for (;;) {
    lnc_str *e = S->strt[i];
    if (!e) break;
    if (e == LNC_STRTOMB) {
      if (!tomb) tomb = i + 1;
    }
    i = (i + 1) & mask;
  }
  if (tomb) { i = tomb - 1; S->strtdead--; }
  S->strtcount++;
  S->strt[i] = s;
}

lnc_value lnc_newstr(lnc_state *S, const char *data, size_t len) {
  lnc_str *s;
  uint32_t hash = lnc_hashbytes(data, len);
  if (len <= LNC_MAXSHORTLEN) {
    s = lnc_intern_get(S, data, len, hash);
    if (s) return lnc_strv(s);   /* shared: no allocation at all */
  }
  lnc_checkgc(S);
  s = (lnc_str *)lnc_gcnew(S, LNC_GCSTR, offsetof(lnc_str, data) + len + 1);
  s->len = len;
  s->hash = hash;
  if (len) memcpy(s->data, data, len);
  s->data[len] = '\0';
  if (len <= LNC_MAXSHORTLEN) lnc_intern_put(S, s);
  return lnc_strv(s);
}

lnc_value lnc_newstr_c(lnc_state *S, const char *s) {
  return lnc_newstr(S, s, strlen(s));
}

/* ------------------------------------------------------------------ */
/* Tables                                                             */
/* ------------------------------------------------------------------ */

static inline lnc_value lnc_normkey(lnc_value k) {
  if (k.tag == LNC_TNUM) {
    double d = k.u.n;
    if (d >= -9223372036854775808.0 && d < 9223372036854775808.0) {
      int64_t i = (int64_t)d;
      if ((double)i == d) { k.tag = LNC_TINT; k.u.i = i; }
    }
  }
  return k;
}

static uint32_t lnc_hashvalue(lnc_value k) {
  switch (k.tag) {
    case LNC_TNIL: return 0;
    case LNC_TBOOL: return k.u.b ? 1u : 2u;
    case LNC_TINT: {
      uint64_t x = (uint64_t)k.u.i;
      x ^= x >> 33; x *= 0xff51afd7ed558ccdULL; x ^= x >> 33;
      return (uint32_t)x;
    }
    case LNC_TNUM: {
      union { double d; uint64_t u; } c;
      c.d = k.u.n;
      return (uint32_t)(c.u ^ (c.u >> 32));
    }
    case LNC_TSTR: return ((lnc_str *)k.u.gc)->hash;
    default: return (uint32_t)(((uintptr_t)k.u.gc) >> 3);
  }
}

static int lnc_keyequal(lnc_value a, lnc_value b) {
  if (a.tag != b.tag) return 0;
  switch (a.tag) {
    case LNC_TNIL: return 1;
    case LNC_TBOOL: return a.u.b == b.u.b;
    case LNC_TINT: return a.u.i == b.u.i;
    case LNC_TNUM: return a.u.n == b.u.n;
    case LNC_TSTR: {
      lnc_str *x = (lnc_str *)a.u.gc, *y = (lnc_str *)b.u.gc;
      return x == y || (x->len == y->len && x->hash == y->hash &&
                        memcmp(x->data, y->data, x->len) == 0);
    }
    default: return a.u.gc == b.u.gc;
  }
}

static lnc_value lnc_table_rawget(lnc_table *t, lnc_value k);

static int lnc_table_find(lnc_table *t, lnc_value key) {
  uint32_t mask, i;
  if (t->hcap == 0) return -1;
  mask = (uint32_t)t->hcap - 1;
  i = lnc_hashvalue(key) & mask;
  for (;;) {
    lnc_node *n = &t->nodes[i];
    if (n->key.tag == LNC_TNIL && !n->dead) return -1;
    if (!n->dead && lnc_keyequal(n->key, key)) return (int)i;
    i = (i + 1) & mask;
  }
}

static void lnc_table_rehash(lnc_state *S, lnc_table *t, int newcap) {
  lnc_node *old = t->nodes;
  int oldcap = t->hcap;
  int i;
  t->nodes = (lnc_node *)lnc_mem(S, (size_t)newcap * sizeof(lnc_node));
  memset(t->nodes, 0, (size_t)newcap * sizeof(lnc_node));
  t->hcap = newcap;
  t->hcount = 0;
  t->hdead = 0;
  for (i = 0; i < oldcap; i++) {
    if (old[i].key.tag != LNC_TNIL && !old[i].dead) {
      uint32_t mask = (uint32_t)newcap - 1;
      uint32_t j = lnc_hashvalue(old[i].key) & mask;
      while (t->nodes[j].key.tag != LNC_TNIL) j = (j + 1) & mask;
      t->nodes[j] = old[i];
      t->hcount++;
    }
  }
  if (old) lnc_memfree(S, old, (size_t)oldcap * sizeof(lnc_node));
}

static void lnc_table_hashset(lnc_state *S, lnc_table *t, lnc_value key, lnc_value value) {
  int idx = lnc_table_find(t, key);
  uint32_t mask, i;
  int tomb = -1, slot;
  if (idx >= 0) { t->nodes[idx].value = value; return; }
  if (t->hcap == 0 || (t->hcount + t->hdead + 1) * 4 >= t->hcap * 3) {
    lnc_table_rehash(S, t, t->hcap ? t->hcap * 2 : 8);
  }
  mask = (uint32_t)t->hcap - 1;
  i = lnc_hashvalue(key) & mask;
  for (;;) {
    lnc_node *n = &t->nodes[i];
    if (n->key.tag == LNC_TNIL) {
      if (!n->dead) break;
      if (tomb < 0) tomb = (int)i;
    } else if (n->dead && tomb < 0) {
      tomb = (int)i;
    }
    i = (i + 1) & mask;
  }
  slot = tomb >= 0 ? tomb : (int)i;
  if (t->nodes[slot].dead) { t->nodes[slot].dead = 0; t->hdead--; }
  t->nodes[slot].key = key;
  t->nodes[slot].value = value;
  t->hcount++;
}

static void lnc_table_hashdelete(lnc_table *t, lnc_value key) {
  int idx = lnc_table_find(t, key);
  if (idx >= 0) {
    t->nodes[idx].dead = 1;
    t->nodes[idx].value = lnc_nilv();
    t->hcount--;
    t->hdead++;
  }
}

lnc_table *lnc_newtable_raw(lnc_state *S) {
  lnc_table *t;
  lnc_checkgc(S);
  t = (lnc_table *)lnc_gcnew(S, LNC_GCTABLE, sizeof(lnc_table));
  t->metatable = NULL;
  t->asize = 0;
  t->array = NULL;
  t->hcap = 0;
  t->nodes = NULL;
  t->hcount = 0;
  t->hdead = 0;
  return t;
}

lnc_value lnc_newtable(lnc_state *S) {
  return lnc_tablev(lnc_newtable_raw(S));
}

lnc_table *lnc_as_table(lnc_value v) {
  return v.tag == LNC_TTABLE ? (lnc_table *)v.u.gc : NULL;
}

static void lnc_table_growarray(lnc_state *S, lnc_table *t, int newsize) {
  int i;
  if (newsize <= t->asize) return;
  t->array = (lnc_value *)realloc(t->array, (size_t)newsize * sizeof(lnc_value));
  if (!t->array) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
  S->bytes += (size_t)(newsize - t->asize) * sizeof(lnc_value);
  for (i = t->asize; i < newsize; i++) {
    /* migrate any hash entry for the same integer key */
    lnc_value key = lnc_intv(i + 1);
    int idx = lnc_table_find(t, key);
    if (idx >= 0) {
      t->array[i] = t->nodes[idx].value;
      t->nodes[idx].dead = 1;
      t->nodes[idx].value = lnc_nilv();
      t->hcount--;
      t->hdead++;
    } else {
      t->array[i] = lnc_nilv();
    }
  }
  t->asize = newsize;
}

static lnc_value lnc_table_rawget(lnc_table *t, lnc_value k) {
  int idx;
  k = lnc_normkey(k);
  if (k.tag == LNC_TINT && k.u.i >= 1 && k.u.i <= t->asize) {
    return t->array[k.u.i - 1];
  }
  idx = lnc_table_find(t, k);
  if (idx >= 0) return t->nodes[idx].value;
  return lnc_nilv();
}

lnc_value lnc_rawget(lnc_state *S, lnc_value tv, lnc_value kv) {
  lnc_table *t = lnc_as_table(tv);
  if (!t) lnc_runtime_error(S, "bad argument (table expected, got %s)", lnc_objtypename(S, tv));
  return lnc_table_rawget(t, kv);
}

void lnc_rawset(lnc_state *S, lnc_value tv, lnc_value kv, lnc_value vv) {
  lnc_table *t = lnc_as_table(tv);
  lnc_value k = lnc_normkey(kv);
  if (!t) lnc_runtime_error(S, "bad argument (table expected, got %s)", lnc_objtypename(S, tv));
  if (k.tag == LNC_TNIL) lnc_runtime_error(S, "table index is nil");
  if (k.tag == LNC_TNUM && k.u.n != k.u.n) lnc_runtime_error(S, "table index is NaN");
  if (k.tag == LNC_TINT && k.u.i >= 1 && k.u.i <= t->asize) {
    t->array[k.u.i - 1] = vv;
    if (t->hcount + t->hdead > 0) lnc_table_hashdelete(t, k);
    return;
  }
  if (vv.tag == LNC_TNIL) {
    lnc_table_hashdelete(t, k);
    return;
  }
  if (k.tag == LNC_TINT && k.u.i == (int64_t)t->asize + 1) {
    /* Sequential integer keys stay in the array part and grow it
     * geometrically: t[#t+1] = v is O(1) amortized, not hash-bound. */
    int newsize = t->asize < 4 ? 4 : t->asize * 2;
    if (newsize < (int)k.u.i) newsize = (int)k.u.i;
    lnc_table_growarray(S, t, newsize);
    t->array[k.u.i - 1] = vv;
    return;
  }
  lnc_table_hashset(S, t, k, vv);
}

int64_t lnc_rawlen(lnc_state *S, lnc_value tv) {
  lnc_table *t = lnc_as_table(tv);
  int64_t n;
  if (!t) lnc_runtime_error(S, "bad argument (table expected, got %s)", lnc_objtypename(S, tv));
  n = t->asize;
  if (n > 0 && t->array[n - 1].tag == LNC_TNIL) {
    /* Binary search for a border: array[lo-1] ~= nil (or lo == 0) and
     * array[hi-1] == nil.  A linear scan here is O(asize - #t) per call. */
    int64_t lo = 0, hi = n;
    while (hi - lo > 1) {
      int64_t mid = lo + (hi - lo) / 2;
      if (t->array[mid - 1].tag == LNC_TNIL) hi = mid;
      else lo = mid;
    }
    n = lo;
  }
  while (t->hcount > 0) {
    if (lnc_table_rawget(t, lnc_intv(n + 1)).tag == LNC_TNIL) break;
    n++;
  }
  return n;
}

lnc_value lnc_next(lnc_state *S, lnc_value tv, lnc_value kv) {
  lnc_table *t = lnc_as_table(tv);
  lnc_value k;
  int64_t start = 0;
  int64_t i;
  int j;
  if (!t) lnc_runtime_error(S, "bad argument (table expected, got %s)", lnc_objtypename(S, tv));
  k = lnc_normkey(kv);
  if (k.tag == LNC_TNIL) {
    start = 0;
  } else if (k.tag == LNC_TINT && k.u.i >= 1 && k.u.i <= t->asize) {
    start = k.u.i;
  } else {
    int idx = -1;
    int jj;
    if (t->hcap > 0) {
      uint32_t mask = (uint32_t)t->hcap - 1;
      uint32_t j = lnc_hashvalue(k) & mask;
      for (;;) {
        lnc_node *n = &t->nodes[j];
        if (n->key.tag == LNC_TNIL && !n->dead) break;
        if (lnc_keyequal(n->key, k)) { idx = (int)j; break; }
        j = (j + 1) & mask;
      }
    }
    if (idx < 0) lnc_runtime_error(S, "invalid key to 'next'");
    /* Iteration follows the node array order, like the reference
     * implementation: no wrap-around. */
    for (jj = idx + 1; jj < t->hcap; jj++) {
      lnc_node *n = &t->nodes[jj];
      if (!n->dead && n->key.tag != LNC_TNIL) return n->key;
    }
    return lnc_nilv();
  }
  for (i = start; i < t->asize; i++) {
    if (t->array[i].tag != LNC_TNIL) return lnc_intv(i + 1);
  }
  for (j = 0; j < t->hcap; j++) {
    lnc_node *n = &t->nodes[j];
    if (!n->dead && n->key.tag != LNC_TNIL) return n->key;
  }
  return lnc_nilv();
}

/* ------------------------------------------------------------------ */
/* Closures and upvalues                                              */
/* ------------------------------------------------------------------ */

lnc_upval *lnc_newupval(lnc_state *S, lnc_value v) {
  lnc_upval *u;
  lnc_checkgc(S);
  u = (lnc_upval *)lnc_gcnew(S, LNC_GCUPVAL, sizeof(lnc_upval));
  u->v = v;
  return u;
}

lnc_value lnc_newfile(lnc_state *S, FILE *fp, int is_std) {
  lnc_file *f;
  lnc_checkgc(S);
  f = (lnc_file *)lnc_gcnew(S, LNC_GCFILE, sizeof(lnc_file));
  f->fp = fp;
  f->closed = 0;
  f->is_std = is_std;
  f->is_pipe = 0;
  return lnc_gcv(LNC_TFILE, f);
}

/* A pipe handle from io.popen: closing it waits for the child process. */
lnc_value lnc_newpipe(lnc_state *S, FILE *fp) {
  lnc_value v = lnc_newfile(S, fp, 0);
  ((lnc_file *)v.u.gc)->is_pipe = 1;
  return v;
}

lnc_value lnc_newclosure(lnc_state *S, lnc_luafn fn, int nup) {
  lnc_closure *c;
  int i;
  size_t sz = sizeof(lnc_closure) + (size_t)(nup > 0 ? nup - 1 : 0) * sizeof(lnc_upval *);
  lnc_checkgc(S);
  c = (lnc_closure *)lnc_gcnew(S, LNC_GCCLOSURE, sz);
  c->is_c = 0;
  c->f.lfn = fn;
  c->nup = nup;
  c->source = NULL;
  c->linedefined = 0;
  c->upnames = NULL;
  c->localnames = NULL;
  c->nslots = 0;
  c->nparams = 0;
  c->isvararg = 1;  /* C functions receive any number of arguments */
  c->ir_active_calls = 0;
  c->ir_validated_code = NULL;
  c->ir_string_cache_code = NULL;
  c->ir_string_constants = NULL;
  c->ir_string_constant_count = 0;
  for (i = 0; i < nup; i++) c->upvals[i] = NULL;
  return lnc_closurev(c);
}

lnc_value lnc_newcclosure(lnc_state *S, lnc_cfn fn, int nup) {
  lnc_closure *c;
  int i;
  size_t sz = sizeof(lnc_closure) + (size_t)(nup > 0 ? nup - 1 : 0) * sizeof(lnc_upval *);
  lnc_checkgc(S);
  c = (lnc_closure *)lnc_gcnew(S, LNC_GCCLOSURE, sz);
  c->is_c = 1;
  c->f.cfn = fn;
  c->nup = nup;
  c->source = NULL;
  c->linedefined = 0;
  c->upnames = NULL;
  c->localnames = NULL;
  c->nslots = 0;
  c->nparams = 0;
  c->isvararg = 1;  /* C functions receive any number of arguments */
  c->ir_active_calls = 0;
  c->ir_validated_code = NULL;
  c->ir_string_cache_code = NULL;
  c->ir_string_constants = NULL;
  c->ir_string_constant_count = 0;
  for (i = 0; i < nup; i++) c->upvals[i] = NULL;
  return lnc_closurev(c);
}

lnc_value lnc_newcclosure_up(lnc_state *S, lnc_cfn_up fn, int nup) {
  lnc_closure *c;
  int i;
  size_t sz = sizeof(lnc_closure) + (size_t)(nup > 0 ? nup - 1 : 0) * sizeof(lnc_upval *);
  lnc_checkgc(S);
  c = (lnc_closure *)lnc_gcnew(S, LNC_GCCLOSURE, sz);
  c->is_c = 2;
  c->f.cfnup = fn;
  c->nup = nup;
  c->source = NULL;
  c->linedefined = 0;
  c->upnames = NULL;
  c->localnames = NULL;
  c->nslots = 0;
  c->nparams = 0;
  c->isvararg = 1;  /* C functions receive any number of arguments */
  c->ir_active_calls = 0;
  c->ir_validated_code = NULL;
  c->ir_string_cache_code = NULL;
  c->ir_string_constants = NULL;
  c->ir_string_constant_count = 0;
  for (i = 0; i < nup; i++) c->upvals[i] = NULL;
  return lnc_closurev(c);
}

/* ------------------------------------------------------------------ */
/* Frames and calls                                                   */
/* ------------------------------------------------------------------ */

void lnc_initregs(lnc_value *r, int n) {
  int i;
  for (i = 0; i < n; i++) r[i] = lnc_nilv();
}

void lnc_setparams(lnc_value *r, int nparams, lnc_value *args, int nargs) {
  int i;
  for (i = 0; i < nparams; i++) r[i] = i < nargs ? args[i] : lnc_nilv();
}

void lnc_pushframe(lnc_state *S, lnc_frame *fr, lnc_value *r, int n, lnc_upval **cells, int ncells) {
  fr->r = r;
  fr->n = n;
  fr->base = (int)(r - S->stack);
  fr->cells = cells;
  fr->ncells = ncells;
  fr->tbc_base = S->ntbc;
  fr->callwhere = S->where;
  fr->currentline = NULL;
  fr->cl = NULL;
  fr->istailcall = S->calltail;
  if (S->calltail) {
    /* A Lua function reached by a tail call does not inherit the call-site
     * name (its frame replaces the caller's); a C function in tail position
     * gets a new frame and keeps it, so lnc_call clears calltail before it
     * pushes a C frame. */
    fr->name = NULL;
    fr->namewhat = NULL;
    S->callname = NULL;
    S->callwhat = NULL;
    S->calltail = 0;
  } else {
    fr->name = S->callname;
    fr->namewhat = S->callwhat;
    S->callname = NULL;
    S->callwhat = NULL;
  }
  fr->prev = S->frames;
  /* While this frame runs, the one below it is suspended in this call:
   * that call is its current line (debug.getinfo 'l' of outer levels). */
  if (fr->prev) fr->prev->currentline = S->where;
  S->frames = fr;
}

void lnc_popframe(lnc_state *S, lnc_frame *fr) {
  if (S->frames == fr) S->frames = fr->prev;
  if (fr->base >= 0 && fr->base <= S->stacktop) S->stacktop = fr->base;
  /* Normal exits close their variables explicitly; anything left here
   * belongs to a frame that is gone and must not leak into later calls. */
  if (S->ntbc > fr->tbc_base) S->ntbc = fr->tbc_base;
  /* Back to the caller's current line: a C function called next reports
   * its own position, not the last line of the function that returned
   * (assert(f()) used to blame a line inside f). */
  S->where = fr->callwhere;
}

lnc_value *lnc_stack_alloc(lnc_state *S, int n) {
  lnc_value *block;
  if (n < 0) n = 0;
  if (S->stacktop + n > S->stacksize) {
    lnc_runtime_error(S, "stack overflow");
  }
  block = &S->stack[S->stacktop];
  S->stacktop += n;
  return block;
}

/* Is this pointer part of the shared value stack?  Results are expanded in
 * place only when they live there; C helper arrays keep their own bound. */
static int lnc_in_stack(lnc_state *S, lnc_value *p) {
  uintptr_t a = (uintptr_t)p;
  return a >= (uintptr_t)S->stack &&
         a < (uintptr_t)(S->stack + S->stacksize);
}

int lnc_vararg(lnc_state *S, lnc_value *args, int nargs, int nparams, lnc_value *out, int n, int outcap) {
  int avail = nargs - nparams;
  int want, i;
  (void)S;
  if (avail < 0) avail = 0;
  want = (n < 0) ? avail : n;
  if (want > outcap) want = outcap;
  for (i = 0; i < want; i++) out[i] = i < avail ? args[nparams + i] : lnc_nilv();
  return want;
}

int lnc_return(lnc_value *out, int outcap, lnc_value *vals, int n) {
  int i;
  if (n < 0) n = 0;
  if (outcap < 0) outcap = n;
  for (i = 0; i < n && i < outcap; i++) out[i] = vals[i];
  return n < outcap ? n : outcap;
}

static void lnc_growtail(lnc_state *S, int need) {
  if (need > S->tailcap) {
    int newcap = S->tailcap ? S->tailcap : 8;
    while (newcap < need) newcap *= 2;
    S->tailbuf = (lnc_value *)realloc(S->tailbuf, (size_t)newcap * sizeof(lnc_value));
    if (!S->tailbuf) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
    S->tailcap = newcap;
  }
}

void lnc_tailcall(lnc_state *S, lnc_value *base, int nargs) {
  int i;
  int fromtail = (base == S->tailbuf);
  /* One spare slot: the trampoline may insert a __call function. */
  lnc_growtail(S, nargs + 3);
  if (fromtail) base = S->tailbuf;  /* realloc may have moved the buffer */
  for (i = 0; i <= nargs; i++) S->tailbuf[i] = base[i];
  S->tailn = nargs + 1;
}

/* Frame that owns a destination window inside the shared value stack:
 * the innermost live frame whose register window overlaps `p`.  C frames
 * have n == 0 and own no registers (their closure is rooted by the GC). */
static lnc_frame *lnc_owner_frame(lnc_state *S, lnc_value *p) {
  lnc_frame *fr;
  for (fr = S->frames; fr; fr = fr->prev) {
    if (fr->n > 0 && p >= fr->r && p < fr->r + fr->n) return fr;
  }
  return NULL;
}

/* True when the innermost active frame is a Lua function: metamethods
 * called now are named from a bytecode operation (luaG_funcnamefromcode),
 * not from an internal C library call. */
static int lnc_lua_context(lnc_state *S) {
  lnc_frame *fr = S->frames;
  return fr != NULL && fr->cl != NULL && !fr->cl->is_c;
}

/* Direct JIT blobs have no Clang UBSan function-type hash before their
 * entry point; calling through this wrapper disables only the function
 * pointer type check for that indirect call (ASan/UBSan still instrument
 * the runtime and helpers). */
#if defined(__clang__)
__attribute__((no_sanitize("function")))
#endif
static int lnc_call_lua(lnc_luafn fn, lnc_state *S, lnc_closure *cl,
                        lnc_value *args, int nargs, lnc_value *out, int outcap) {
  return fn(S, cl, args, nargs, out, outcap);
}

static int lnc_call_into(lnc_state *S, lnc_value *base, int nargs, int nres,
                         lnc_value *outbase, int explicit_outcap) {
  lnc_frame *outowner;
  int outcap;
  int have_tailframe = 0;
  lnc_frame tailfr;
  const char *tailwhere_kept = NULL;
  {
    /* Lua calls are C calls: detect C stack exhaustion before it crashes.
     * While a message handler runs after an overflow, the reference still
     * lets it execute (its reserved C-stack margin, LUAI_MAXCCALLS vs
     * MAXCCALLS/10*11), so allow a bounded grace area for that. */
    char *here_ = lnc_cstack_ptr();
    ptrdiff_t used_ = S->cstack_base ? (S->cstack_base - here_) : 0;
    size_t limit_ = S->cstack_limit;
    if (used_ < 0) used_ = -used_;
    if (S->errhandling > 0) limit_ += ((size_t)768 << 10);
    if ((size_t)used_ > limit_) {
      if (S->errhandling > 0)
        lnc_runtime_error(S, "error in error handling");
      lnc_runtime_error(S, "stack overflow");
    }
  }
  {
    /* base may live in a plain C array (the generated main does this), which
     * the GC does not scan.  Root the function and its arguments across the
     * collection below: no frame exists yet to keep them alive. */
    int i;
    for (i = 0; i <= nargs; i++) lnc_pushroot(S, base[i]);
    lnc_checkgc(S);
    for (i = 0; i <= nargs; i++) lnc_poproot(S);
  }
  outowner = lnc_owner_frame(S, outbase);
  if (nres >= 0) {
    outcap = nres;
  } else if (explicit_outcap >= 0) {
    outcap = explicit_outcap;
  } else if (lnc_in_stack(S, outbase)) {
    /* All results: the shared stack is the bound, not the frame. */
    outcap = S->stacksize - (int)(outbase - S->stack);
  } else if (S->tailbuf != NULL && outbase >= S->tailbuf &&
             outbase < S->tailbuf + S->tailcap) {
    /* A tail call stages its results in the tail buffer and the trampoline
     * propagates them: the buffer is the bound (a frame-based bound here is
     * garbage and dropped every result after a yield). */
    outcap = (int)(S->tailbuf + S->tailcap - outbase);
  } else {
    lnc_frame *fr = outowner;
    outcap = fr ? fr->n - (int)(outbase - fr->r) : 0;
    if (outcap < 0) outcap = 0;
  }
  for (;;) {
    lnc_value f = base[0];
    lnc_closure *cl;
    int n;
    if (f.tag != LNC_TFUNC) {
      lnc_value mm = lnc_metamethod(S, f, "__call");
      if (mm.tag == LNC_TNIL) {
        /* A type error raised by a C-level call (pcall(3), a bad callback)
         * has no source position or variable detail in the reference.  A
         * tail-called callee still carries the popped Lua function's tail
         * call position and operand name (luaG_typeerror on the tailcall). */
        if (S->calltail || have_tailframe) {
          char emsg[384], full[512];
          snprintf(emsg, sizeof emsg, "attempt to call a %s value%s",
                   lnc_objtypename(S, f), lnc_varinfo(S));
          if (S->tailwhere) snprintf(full, sizeof full, "%s: %s", S->tailwhere, emsg);
          else snprintf(full, sizeof full, "%s", emsg);
          lnc_error(S, lnc_newstr_c(S, full));
        }
        if (!lnc_lua_context(S)) {
          char emsg[256];
          snprintf(emsg, sizeof emsg, "attempt to call a %s value",
                   lnc_objtypename(S, f));
          lnc_error(S, lnc_newstr_c(S, emsg));
        }
        lnc_runtime_error(S, "attempt to call a %s value%s", lnc_objtypename(S, f), lnc_varinfo(S));
      }
      if (base == S->tailbuf) {
        /* A __call chain over a tail call shifts one more value in on every
        * link: grow the tail buffer (calls.lua builds a chain of 10000) and
        * refresh the pointer. */
        lnc_growtail(S, nargs + 4);
        base = S->tailbuf;
        S->tailn = nargs + 2;
      } else if (lnc_in_stack(S, base)) {
        /* Reserve the extra argument slot for the __call shift. */
        int need = (int)(base - S->stack) + nargs + 2;
        lnc_frame *fr = S->frames;
        if (need > S->stacksize) {
          lnc_runtime_error(S, "stack overflow (call)");
        }
        if (need > S->stacktop) {
          S->stacktop = need;
          if (fr != NULL && fr->n > 0 && need > fr->base + fr->n) fr->n = need - fr->base;
        }
      }
      for (n = nargs; n >= 0; n--) base[n + 1] = base[n];
      base[0] = mm;
      nargs++;
      continue;
    }
    cl = (lnc_closure *)f.u.gc;
    if (cl->is_c) {
      /* A C function runs with a frame of its own, like a Lua function:
       * debug.getinfo/error handlers/tracebacks see it as a C level (the
       * reference's CallInfo for a C function).  It owns no registers
       * (n = 0); its closure is rooted through fr->cl. */
      lnc_frame cfr;
      /* A C function emits call/return hook events like the reference
       * (Lua functions do it in their own prologue and return sites).  A
       * tail call already reported its tail event: it is not a new call. */
      int tail = S->hooktail;
      int from_tail = S->calltail;
      lnc_frame *caller_frame = S->frames;
      const char *caller_where = S->where;
      S->calltail = 0;  /* a C callee keeps a tail call's call-site name */
      lnc_pushframe(S, &cfr, S->stack, 0, NULL, 0);
      cfr.cl = cl;
      cfr.istailcall = from_tail;
      /* A Lua function tail-calling a C function is still the caller's
       * source level in error positions and tracebacks: carry its last
       * line into the C frame and keep a synthesized Lua frame below it
       * (the reference keeps that Lua CallInfo visible under the C one). */
      if (from_tail) {
        cfr.callwhere = tailwhere_kept ? tailwhere_kept : S->tailwhere;
        if (have_tailframe) {
          tailfr.prev = caller_frame;
          cfr.prev = &tailfr;
          /* cfr is the top frame; lnc_pushframe already set S->frames to it */
          have_tailframe = 0;
        }
      }
      S->where = NULL;  /* no Lua source line inside a C function */
      S->hooktail = 0;
      {
        /* The caller's operand name belongs to its instruction, not to
         * calls this C function makes with lua_call (pcall(3) has no
         * "(local '...')" detail). */
        const char *saved_varinfo = S->varinfo;
        S->varinfo = NULL;
        if (!tail && S->hookmask) lnc_hook_call(S);
        if (cl->is_c == 1) {
          n = cl->f.cfn(S, base + 1, nargs, outbase, outcap);
        } else {
          n = cl->f.cfnup(S, cl, base + 1, nargs, outbase, outcap);
        }
        S->varinfo = saved_varinfo;
      }
      /* A return mask may have been installed or cleared by the C call
       * itself (sethook inside a __close runs before this return event). */
      lnc_hook_return(S);
      S->frames = caller_frame;
      S->where = caller_where;
      /* C functions never return the tail-call marker, but pop first so
       * that any future use keeps the frame chain balanced. */
      if (n == -1) {
        base = S->tailbuf;
        nargs = S->tailn - 1;
        continue;
      }
    } else {
      /* A Lua callee replaces the tail-calling Lua frame: drop the
       * snapshot (only a C callee keeps the Lua frame below it). */
      have_tailframe = 0;
      n = lnc_call_lua(cl->f.lfn, S, cl, base + 1, nargs, outbase, outcap);
      if (n == -1) {
        if (S->tailframe_valid) {
          tailfr = S->tailframe;
          S->tailframe_valid = 0;
          /* The snapshot's registers belong to the popped frame: keep the
           * frame visible to callers/tracebacks without owning stack
           * slots (n = 0) or captured-cell pointers (the C frame that
           * held them is gone). */
          tailfr.r = S->stack;
          tailfr.n = 0;
          tailfr.cells = NULL;
          tailfr.ncells = 0;
          tailwhere_kept = S->tailwhere;
          tailfr.currentline = tailwhere_kept;
          have_tailframe = 1;
        }
        base = S->tailbuf;
        nargs = S->tailn - 1;
        continue;
      }
    }
    if (nres >= 0) {
      int i;
      for (i = n; i < outcap; i++) outbase[i] = lnc_nilv();
      return nres;
    }
    /* Publish the results just written: the caller frame must keep them
     * visible to the GC and the next nested call must not overlap them. */
    if (lnc_in_stack(S, outbase)) {
      int off = (int)(outbase - S->stack);
      int end = off + n;
      if (end > S->stacksize) end = S->stacksize;
      if (outowner != NULL && end > outowner->base + outowner->n)
        outowner->n = end - outowner->base;
      if (end > S->stacktop) S->stacktop = end;
    }
    return n;
  }
}

int lnc_call(lnc_state *S, lnc_value *base, int nargs, int nres) {
  return lnc_call_into(S, base, nargs, nres, base, -1);
}

/* ------------------------------------------------------------------ */
/* Errors                                                             */
/* ------------------------------------------------------------------ */

/* Number of nested message-handler invocations the reference reaches
 * before giving up through LUA_ERRERR; enough to reproduce its observable
 * "error in error handling" result without exhausting our C stack. */
#define LNC_MAXERRHANDLING 200

void lnc_error(lnc_state *S, lnc_value err) {
  S->error_value = err;
  if (S->errhandler.tag == LNC_TFUNC) {
    if (S->errhandling >= LNC_MAXERRHANDLING) {
      S->error_value = lnc_newstr_c(S, "error in error handling");
      if (S->errjmp) longjmp(*S->errjmp, 1);
      fprintf(stderr, "lua: error in error handling\n");
      exit(EXIT_FAILURE);
    }
    {
      /* luaG_errormsg invokes the protected call's message handler here,
       * while the erroring frames are still alive, and throws the value the
       * handler returns.  An error inside the handler re-enters lnc_error
       * with the same handler (it remains installed), exactly like the
       * reference's recursive luaG_errormsg.  The throw after a successful
       * handler bypasses this C stack and lands on the protected boundary. */
      jmp_buf *oldjb = S->errjmp;
      const char *oldwhere = S->where;
      const char *oldcallname = S->callname;
      const char *oldcallwhat = S->callwhat;
      lnc_value base[2];
      base[0] = S->errhandler;
      base[1] = err;
      S->errhandling++;
      lnc_inctny(S);
      S->callname = NULL;
      S->callwhat = NULL;
      S->calltail = 0;
      lnc_call(S, base, 1, 1);
      /* Handler returned normally: its first result is the error object. */
      S->errhandling--;
      lnc_dectny(S);
      S->where = oldwhere;
      S->callname = oldcallname;
      S->callwhat = oldcallwhat;
      S->errjmp = oldjb;
      S->error_value = base[0];
      if (S->errjmp) longjmp(*S->errjmp, 1);
      err = S->error_value;
    }
  }
  if (S->errjmp) longjmp(*S->errjmp, 1);
  {
    lnc_value msg = lnc_tostring(S, err);
    if (msg.tag == LNC_TSTR) fprintf(stderr, "lua: %s\n", lnc_strdata(msg));
    else fprintf(stderr, "lua: (error object is a %s value)\n", lnc_typename(err));
  }
  exit(EXIT_FAILURE);
}

/* Source position an error raised in the current context carries, like
 * luaG_runerror/luaL_error: a Lua frame reports its current line (the one
 * in S->where); a C library function reports the line of its Lua caller
 * (where it was called from); a C function called from C has no line. */
static const char *lnc_error_position(lnc_state *S) {
  lnc_frame *fr = S->frames;
  if (fr == NULL) return S->where;
  if (fr->cl != NULL && !fr->cl->is_c) return S->where;
  /* A C frame's callwhere is the Lua caller's line (NULL when a C function
   * called it); a tail-called C function carries the tail call's line. */
  return fr->callwhere;
}

/* " (field 'x')" for the operand named by generated code, or "" */
const char *lnc_varinfo(lnc_state *S) {
  if (!S->varinfo) return "";
  snprintf(S->varinfobuf, sizeof S->varinfobuf, " (%s)", S->varinfo);
  return S->varinfobuf;
}

/* The variable detail of a binary arithmetic operation.  The emitter may
 * have stored both operand names separated by '\1'; the reference names
 * the operand that is not a number (luaG_opinterror). */
const char *lnc_varinfo2(lnc_state *S, lnc_value a, lnc_value b) {
  const char *s = S->varinfo;
  const char *sep;
  if (!s) return "";
  sep = strchr(s, '\1');
  if (sep != NULL) {
    int a_num = (a.tag == LNC_TINT || a.tag == LNC_TNUM);
    const char *pick = a_num ? sep + 1 : s;
    int len = pick == s ? (int)(sep - s) : (int)strlen(pick);
    snprintf(S->varinfobuf, sizeof S->varinfobuf, " (%.*s)", len, pick);
    return S->varinfobuf;
  }
  snprintf(S->varinfobuf, sizeof S->varinfobuf, " (%s)", s);
  return S->varinfobuf;
}

void lnc_runtime_error(lnc_state *S, const char *fmt, ...) {
  char msg[512];
  char full[768];
  const char *where;
  va_list ap;
  va_start(ap, fmt);
  vsnprintf(msg, sizeof(msg), fmt, ap);
  va_end(ap);
  where = lnc_error_position(S);
  if (where) snprintf(full, sizeof(full), "%s: %s", where, msg);
  else snprintf(full, sizeof(full), "%s", msg);
  lnc_error(S, lnc_newstr_c(S, full));
}

/* ------------------------------------------------------------------ */
/* Basic helpers                                                      */
/* ------------------------------------------------------------------ */

const char *lnc_typename(lnc_value v) {
  switch (v.tag) {
    case LNC_TNIL: return "nil";
    case LNC_TBOOL: return "boolean";
    case LNC_TINT: case LNC_TNUM: return "number";
    case LNC_TSTR: return "string";
    case LNC_TTABLE: return "table";
    case LNC_TFUNC: return "function";
    case LNC_TFILE: case LNC_TLIGHT: return "userdata";
    case LNC_TTHREAD: return "thread";
    default: return "?";
  }
}

/* Like the reference's luaT_objtypename: tables and full userdata report
 * their metatable's __name when it is a string, so "My Type" or "FILE*"
 * appear in error messages (never in type()). */
const char *lnc_objtypename(lnc_state *S, lnc_value v) {
  lnc_table *mt = NULL;
  if (v.tag == LNC_TTABLE) mt = ((lnc_table *)v.u.gc)->metatable;
  else if (v.tag == LNC_TFILE) mt = S->file_meta;
  if (mt) {
    lnc_value n = lnc_table_getcstr(mt, "__name");
    if (n.tag == LNC_TSTR) return lnc_strdata(n);
  }
  return lnc_typename(v);
}

lnc_value lnc_getglobal(lnc_state *S, const char *name) {
  lnc_value k = lnc_newstr_c(S, name);
  lnc_pushroot(S, k);
  {
    lnc_value v = lnc_table_rawget(S->globals, k);
    lnc_poproot(S);
    return v;
  }
}

void lnc_setglobal(lnc_state *S, const char *name, lnc_value v) {
  lnc_value k;
  lnc_pushroot(S, v);
  k = lnc_newstr_c(S, name);
  lnc_pushroot(S, k);
  lnc_rawset(S, lnc_tablev(S->globals), k, v);
  lnc_poproot(S);
  lnc_poproot(S);
}

void lnc_setargs(lnc_state *S, int argc, char **argv) {
  int i;
  lnc_value t = lnc_newtable(S);
  lnc_pushroot(S, t);
  for (i = 0; i < argc; i++) {
    lnc_value s = lnc_newstr_c(S, argv[i]);
    lnc_rawset(S, t, lnc_intv(i), s);
  }
  {
    const char *arg0 = getenv("LUANC_ARG0");
    if (arg0 && *arg0) {
      /* fresh string as the value: root it across the insertion */
      lnc_value v = lnc_newstr_c(S, arg0);
      lnc_pushroot(S, v);
      lnc_rawset(S, t, lnc_intv(0), v);
      lnc_poproot(S);
    }
  }
  lnc_setglobal(S, "arg", t);
  lnc_poproot(S);
}

/* ------------------------------------------------------------------ */
/* Number conversions                                                 */
/* ------------------------------------------------------------------ */

static int lnc_str2int(const char *s, int64_t *result) {
  uint64_t a = 0;
  int empty = 1, neg = 0;
  const uint64_t maxi = (uint64_t)LNC_MAXINT;
  while (*s == ' ' || *s == '\t' || *s == '\n' || *s == '\r' || *s == '\f' || *s == '\v') s++;
  if (*s == '-') { neg = 1; s++; }
  if (s[0] == '0' && (s[1] == 'x' || s[1] == 'X')) {
    s += 2;
    for (;; s++) {
      int d;
      char c = *s;
      if (c >= '0' && c <= '9') d = c - '0';
      else if (c >= 'a' && c <= 'f') d = c - 'a' + 10;
      else if (c >= 'A' && c <= 'F') d = c - 'A' + 10;
      else break;
      a = a * 16 + (uint64_t)d;
      empty = 0;
    }
  } else {
    for (;; s++) {
      int d;
      char c = *s;
      if (c < '0' || c > '9') break;
      d = c - '0';
      if (a >= maxi / 10 && (a > maxi / 10 || (uint64_t)d > maxi % 10 + (uint64_t)neg)) return 0;
      a = a * 10 + (uint64_t)d;
      empty = 0;
    }
  }
  while (*s == ' ' || *s == '\t' || *s == '\n' || *s == '\r' || *s == '\f' || *s == '\v') s++;
  if (empty || *s != '\0') return 0;
  *result = (int64_t)(neg ? 0u - a : a);
  return 1;
}

static int lnc_str2d(const char *s, double *result) {
  char *endptr;
  if (strpbrk(s, "nN")) return 0;
  endptr = NULL;
  *result = strtod(s, &endptr);
  if (endptr == s) return 0;
  while (*endptr == ' ' || *endptr == '\t' || *endptr == '\n' ||
         *endptr == '\r' || *endptr == '\f' || *endptr == '\v') endptr++;
  return *endptr == '\0';
}

/* Convert a string value to a number value.  The string must not contain
 * embedded NUL bytes (same rule as the reference luaO_str2num length check). */
static int lnc_strtonumber(lnc_value v, lnc_value *out) {
  lnc_str *s = (lnc_str *)v.u.gc;
  int64_t i;
  double d;
  if (strlen(s->data) != s->len) return 0;
  if (lnc_str2int(s->data, &i)) {
    out->tag = LNC_TINT; out->u.i = i;
    return 1;
  }
  if (lnc_str2d(s->data, &d)) {
    out->tag = LNC_TNUM; out->u.n = d;
    return 1;
  }
  return 0;
}

int lnc_tonumber(lnc_value v, lnc_value *out) {
  if (v.tag == LNC_TINT || v.tag == LNC_TNUM) { *out = v; return 1; }
  if (v.tag == LNC_TSTR) return lnc_strtonumber(v, out);
  return 0;
}

static int lnc_toint(lnc_value v, int64_t *out) {
  if (v.tag == LNC_TINT) { *out = v.u.i; return 1; }
  if (v.tag == LNC_TNUM) {
    double d = v.u.n;
    if (d >= -9223372036854775808.0 && d < 9223372036854775808.0) {
      int64_t i = (int64_t)d;
      if ((double)i == d) { *out = i; return 1; }
    }
  }
  return 0;
}

static int lnc_tonumforarith(lnc_value v, lnc_value *out) {
  if (v.tag == LNC_TINT || v.tag == LNC_TNUM) { *out = v; return 1; }
  if (v.tag == LNC_TSTR) return lnc_strtonumber(v, out);
  return 0;
}

static int lnc_tofloat(lnc_value v, double *out) {
  if (v.tag == LNC_TINT) { *out = (double)v.u.i; return 1; }
  if (v.tag == LNC_TNUM) { *out = v.u.n; return 1; }
  return 0;
}

/* Format a number the way Lua 5.4 does (integer or float). */
static int lnc_num2buf(lnc_value v, char *buf, size_t sz, size_t *len) {
  int n;
  if (v.tag == LNC_TINT) {
    n = snprintf(buf, sz, "%" PRId64, v.u.i);
  } else if (v.tag == LNC_TNUM) {
    n = snprintf(buf, sz, "%.14g", v.u.n);
    if (n > 0 && strspn(buf, "-0123456789") == (size_t)n) {
      if ((size_t)n + 2 < sz) {
        buf[n++] = '.';
        buf[n++] = '0';
        buf[n] = '\0';
      }
    }
  } else {
    return 0;
  }
  *len = (size_t)n;
  return 1;
}

/* ------------------------------------------------------------------ */
/* Metatables                                                         */
/* ------------------------------------------------------------------ */

static inline lnc_value lnc_table_getcstr(lnc_table *t, const char *key) {
  size_t len;
  uint32_t hash, mask, i;
  if (!t || t->hcap == 0) return lnc_nilv();
  len = strlen(key);
  hash = lnc_hashbytes(key, len);
  mask = (uint32_t)t->hcap - 1;
  i = hash & mask;
  for (;;) {
    lnc_node *n = &t->nodes[i];
    if (n->key.tag == LNC_TNIL && !n->dead) return lnc_nilv();
    if (!n->dead && n->key.tag == LNC_TSTR) {
      lnc_str *s = (lnc_str *)n->key.u.gc;
      if (s->len == len && s->hash == hash && memcmp(s->data, key, len) == 0) return n->value;
    }
    i = (i + 1) & mask;
  }
}

/* The reference has one metatable per basic TYPE: integers and floats are
 * both 'number' (luaT_typenames), so they share the entry. */
static int lnc_meta_tag(int tag) {
  return tag == LNC_TNUM ? LNC_TINT : tag;
}

lnc_table *lnc_getmetatable(lnc_state *S, lnc_value v) {
  if (v.tag == LNC_TTABLE) return ((lnc_table *)v.u.gc)->metatable;
  if (v.tag == LNC_TSTR) return S->string_meta;
  if (v.tag == LNC_TFILE) return S->file_meta;
  if (v.tag >= 0 && v.tag <= LNC_TLIGHT) return S->type_meta[lnc_meta_tag(v.tag)];
  return NULL;
}

/* debug.setmetatable: the metatable of any value.  Tables (and userdata)
 * keep their own; every other type shares one metatable per type, like the
 * reference's G(L)->mt[]. */
void lnc_setmetatable(lnc_state *S, lnc_value v, lnc_table *mt) {
  if (v.tag == LNC_TTABLE) ((lnc_table *)v.u.gc)->metatable = mt;
  else if (v.tag == LNC_TSTR) S->string_meta = mt;
  else if (v.tag == LNC_TFILE) S->file_meta = mt;
  else if (v.tag >= 0 && v.tag <= LNC_TLIGHT) S->type_meta[lnc_meta_tag(v.tag)] = mt;
}

lnc_value lnc_metamethod(lnc_state *S, lnc_value v, const char *event) {
  return lnc_table_getcstr(lnc_getmetatable(S, v), event);
}

/* One spare slot in each local array: lnc_call shifts the arguments up by
 * one when the callee is reached through a __call metamethod. */
static lnc_value lnc_call1(lnc_state *S, lnc_value f, lnc_value a) {
  lnc_value base[3];
  base[0] = f; base[1] = a;
  lnc_call(S, base, 1, 1);
  return base[0];
}

static lnc_value lnc_call2(lnc_state *S, lnc_value f, lnc_value a, lnc_value b) {
  lnc_value base[4];
  base[0] = f; base[1] = a; base[2] = b;
  lnc_call(S, base, 2, 1);
  return base[0];
}

/* Calls a metamethod with the reference's error naming: an uncallable
 * metamethod reports metamethod '<event>' (luaG_funcnamefromcode), not the
 * name of an operand.  The saved detail is restored on success.  When the
 * call comes from a Lua bytecode operation the callee's frame is named
 * <event> / metamethod too (debug.getinfo 'n' and tracebacks). */
static lnc_value lnc_callmeta(lnc_state *S, lnc_value mm, lnc_value a, lnc_value b,
                              const char *event) {
  const char *saved = S->varinfo;
  char buf[32];
  snprintf(buf, sizeof buf, "metamethod '%s'", event + 2);  /* skip "__" */
  S->varinfo = buf;
  if (lnc_lua_context(S)) {
    S->callname = event + 2;
    S->callwhat = "metamethod";
  }
  {
    lnc_value r = lnc_call2(S, mm, a, b);
    S->varinfo = saved;
    return r;
  }
}

static lnc_value lnc_call3(lnc_state *S, lnc_value f, lnc_value a, lnc_value b, lnc_value c) {
  lnc_value base[5];
  base[0] = f; base[1] = a; base[2] = b; base[3] = c;
  lnc_call(S, base, 3, 1);
  return base[0];
}

/* ------------------------------------------------------------------ */
/* Indexing                                                           */
/* ------------------------------------------------------------------ */

lnc_value lnc_gettable(lnc_state *S, lnc_value tv, lnc_value kv) {
  lnc_value t = tv;
  int loop;
  for (loop = 0; loop < 2000; loop++) {
    if (t.tag == LNC_TTABLE) {
      lnc_table *tab = (lnc_table *)t.u.gc;
      lnc_value v = lnc_table_rawget(tab, kv);
      if (v.tag != LNC_TNIL) return v;
      if (tab->metatable == NULL) return lnc_nilv();
      {
        lnc_value h = lnc_table_getcstr(tab->metatable, "__index");
        if (h.tag == LNC_TNIL) return lnc_nilv();
        if (h.tag == LNC_TFUNC) {
          if (lnc_lua_context(S)) { S->callname = "index"; S->callwhat = "metamethod"; }
          return lnc_call2(S, h, t, kv);
        }
        /* A table is indexed again; anything else (a number, say) is the
         * new object, so the next round raises "attempt to index".  The
         * failing value is the handler, not the original operand: the
         * reference names it from that register, and a name tracked for
         * the operand would be wrong. */
        t = h; S->varinfo = NULL; continue;
      }
    } else {
      lnc_value h = lnc_metamethod(S, t, "__index");
      if (h.tag == LNC_TNIL) {
        lnc_runtime_error(S, "attempt to index a %s value%s", lnc_objtypename(S, t), lnc_varinfo(S));
      }
      if (h.tag == LNC_TFUNC) {
        if (lnc_lua_context(S)) { S->callname = "index"; S->callwhat = "metamethod"; }
        return lnc_call2(S, h, t, kv);
      }
      t = h; S->varinfo = NULL; continue;
    }
  }
  lnc_runtime_error(S, "'__index' chain too long; possible loop");
  return lnc_nilv();
}

void lnc_settable(lnc_state *S, lnc_value tv, lnc_value kv, lnc_value vv) {
  lnc_value t = tv;
  int loop;
  for (loop = 0; loop < 2000; loop++) {
    if (t.tag == LNC_TTABLE) {
      lnc_table *tab = (lnc_table *)t.u.gc;
      if (tab->metatable == NULL) {
        lnc_rawset(S, t, kv, vv);
        return;
      }
      if (lnc_table_rawget(tab, kv).tag != LNC_TNIL) {
        lnc_rawset(S, t, kv, vv);
        return;
      }
      {
        lnc_value h = lnc_table_getcstr(tab->metatable, "__newindex");
        if (h.tag == LNC_TNIL) { lnc_rawset(S, t, kv, vv); return; }
        if (h.tag == LNC_TFUNC) {
          if (lnc_lua_context(S)) { S->callname = "newindex"; S->callwhat = "metamethod"; }
          lnc_call3(S, h, t, kv, vv);
          return;
        }
        t = h; S->varinfo = NULL; continue;
      }
    } else {
      lnc_value h = lnc_metamethod(S, t, "__newindex");
      if (h.tag == LNC_TNIL) {
        lnc_runtime_error(S, "attempt to index a %s value%s", lnc_objtypename(S, t), lnc_varinfo(S));
      }
      if (h.tag == LNC_TFUNC) {
        if (lnc_lua_context(S)) { S->callname = "newindex"; S->callwhat = "metamethod"; }
        lnc_call3(S, h, t, kv, vv);
        return;
      }
      t = h; S->varinfo = NULL; continue;
    }
  }
  lnc_runtime_error(S, "'__newindex' chain too long; possible loop");
}

lnc_value lnc_getfield(lnc_state *S, lnc_value t, lnc_value k) {
  return lnc_gettable(S, t, k);
}

void lnc_setfield(lnc_state *S, lnc_value t, lnc_value k, lnc_value v) {
  lnc_settable(S, t, k, v);
}

void lnc_setlist(lnc_state *S, lnc_value t, int start, lnc_value *vals, int n) {
  lnc_table *tab = lnc_as_table(t);
  int i;
  if (!tab) lnc_runtime_error(S, "bad argument (table expected)");
  if (n <= 0) return;
  if (start + n - 1 > tab->asize) lnc_table_growarray(S, tab, start + n - 1);
  for (i = 0; i < n; i++) {
    /* goes through rawset to keep array/hash invariants */
    lnc_rawset(S, t, lnc_intv(start + i), vals[i]);
  }
  /* The reference pops these values from its stack.  This runtime scans the
   * whole static frame, so the slots must be cleared explicitly or a stale
   * value stays reachable (an ephemeron key survives its own cycle). */
  for (i = 0; i < n; i++) vals[i] = lnc_nilv();
}

/* ------------------------------------------------------------------ */
/* Arithmetic                                                         */
/* ------------------------------------------------------------------ */

enum {
  LNC_A_ADD, LNC_A_SUB, LNC_A_MUL, LNC_A_DIV, LNC_A_IDIV, LNC_A_MOD, LNC_A_POW,
  LNC_A_BAND, LNC_A_BOR, LNC_A_BXOR, LNC_A_SHL, LNC_A_SHR, LNC_A_UNM, LNC_A_BNOT
};

static const char *const lnc_arith_event[] = {
  "__add", "__sub", "__mul", "__div", "__idiv", "__mod", "__pow",
  "__band", "__bor", "__bxor", "__shl", "__shr", "__unm", "__bnot",
};

static int64_t lnc_iadd(int64_t a, int64_t b) { return (int64_t)((uint64_t)a + (uint64_t)b); }
static int64_t lnc_isub(int64_t a, int64_t b) { return (int64_t)((uint64_t)a - (uint64_t)b); }
static int64_t lnc_imul(int64_t a, int64_t b) { return (int64_t)((uint64_t)a * (uint64_t)b); }
static int64_t lnc_ineg(int64_t a) { return (int64_t)(0u - (uint64_t)a); }

static int64_t lnc_iidiv(lnc_state *S, int64_t a, int64_t b) {
  if (b == 0) lnc_runtime_error(S, "attempt to divide by zero");
  if (b == -1) return lnc_ineg(a);
  {
    int64_t q = a / b;
    if ((a % b != 0) && ((a < 0) != (b < 0))) q--;
    return q;
  }
}

static int64_t lnc_imod(lnc_state *S, int64_t a, int64_t b) {
  if (b == 0) lnc_runtime_error(S, "attempt to perform 'n%%0'");
  if (b == -1) return 0;
  {
    int64_t r = a % b;
    if (r != 0 && ((r < 0) != (b < 0))) r += b;
    return r;
  }
}

static double lnc_nmod(double a, double b) {
  double r = fmod(a, b);
  if (r != 0 && ((r < 0) != (b < 0))) r += b;
  return r;
}

static int64_t lnc_shiftl(int64_t x, int64_t y) {
  const int nbits = 64;
  if (y < 0) {
    if (y <= -nbits) return 0;
    return (int64_t)((uint64_t)x >> (uint64_t)(-y));
  }
  if (y >= nbits) return 0;
  return (int64_t)((uint64_t)x << (uint64_t)y);
}

static int64_t lnc_shiftr(int64_t x, int64_t y) {
  return lnc_shiftl(x, lnc_ineg(y));
}

static lnc_value lnc_arith(lnc_state *S, int op, lnc_value a, lnc_value b) {
  int isbit = op >= LNC_A_BAND && op <= LNC_A_SHR;
  if (op == LNC_A_UNM) {
    lnc_value na;
    if (lnc_tonumforarith(a, &na)) {
      if (na.tag == LNC_TINT) return lnc_intv(lnc_ineg(na.u.i));
      return lnc_numv(-na.u.n);
    }
  } else if (op == LNC_A_BNOT) {
    int64_t ia;
    if (lnc_toint(a, &ia)) return lnc_intv((int64_t)~(uint64_t)ia);
  } else if (isbit) {
    int64_t ia, ib;
    if (lnc_toint(a, &ia) && lnc_toint(b, &ib)) {
      int64_t r;
      switch (op) {
        case LNC_A_BAND: r = (int64_t)((uint64_t)ia & (uint64_t)ib); break;
        case LNC_A_BOR: r = (int64_t)((uint64_t)ia | (uint64_t)ib); break;
        case LNC_A_BXOR: r = (int64_t)((uint64_t)ia ^ (uint64_t)ib); break;
        case LNC_A_SHL: r = lnc_shiftl(ia, ib); break;
        default: r = lnc_shiftr(ia, ib); break;
      }
      return lnc_intv(r);
    }
  } else {
    lnc_value na, nb;
    if (lnc_tonumforarith(a, &na) && lnc_tonumforarith(b, &nb)) {
      if (op == LNC_A_DIV || op == LNC_A_POW) {
        double x = na.tag == LNC_TINT ? (double)na.u.i : na.u.n;
        double y = nb.tag == LNC_TINT ? (double)nb.u.i : nb.u.n;
        return lnc_numv(op == LNC_A_DIV ? x / y : pow(x, y));
      }
      if (na.tag == LNC_TINT && nb.tag == LNC_TINT) {
        int64_t x = na.u.i, y = nb.u.i;
        switch (op) {
          case LNC_A_ADD: return lnc_intv(lnc_iadd(x, y));
          case LNC_A_SUB: return lnc_intv(lnc_isub(x, y));
          case LNC_A_MUL: return lnc_intv(lnc_imul(x, y));
          case LNC_A_IDIV: return lnc_intv(lnc_iidiv(S, x, y));
          default: return lnc_intv(lnc_imod(S, x, y));
        }
      } else {
        double x = na.tag == LNC_TINT ? (double)na.u.i : na.u.n;
        double y = nb.tag == LNC_TINT ? (double)nb.u.i : nb.u.n;
        switch (op) {
          case LNC_A_ADD: return lnc_numv(x + y);
          case LNC_A_SUB: return lnc_numv(x - y);
          case LNC_A_MUL: return lnc_numv(x * y);
          case LNC_A_IDIV: return lnc_numv(floor(x / y));
          default: return lnc_numv(lnc_nmod(x, y));
        }
      }
    }
  }
  {
    const char *event = lnc_arith_event[op];
    lnc_value mm = lnc_metamethod(S, a, event);
    if (mm.tag == LNC_TNIL && op != LNC_A_UNM && op != LNC_A_BNOT) mm = lnc_metamethod(S, b, event);
    if (mm.tag == LNC_TNIL) {
      lnc_value bad = a;
      if (isbit || op == LNC_A_BNOT) {
        int64_t tmp;
        /* A number without an exact integer value is its own error, as in
         * the reference (luaG_tointerror). */
        if (lnc_isnum(a) && !lnc_toint(a, &tmp))
          lnc_runtime_error(S, "number%s has no integer representation", lnc_varinfo2(S, a, b));
        if (op != LNC_A_BNOT && lnc_isnum(b) && !lnc_toint(b, &tmp))
          lnc_runtime_error(S, "number%s has no integer representation", lnc_varinfo2(S, a, b));
        if (lnc_isnum(a)) bad = b;
        lnc_runtime_error(S, "attempt to perform bitwise operation on a %s value%s", lnc_objtypename(S, bad), lnc_varinfo2(S, a, b));
      } else {
        lnc_value tmp;
        if (lnc_tonumforarith(a, &tmp)) bad = b;
        lnc_runtime_error(S, "attempt to perform arithmetic on a %s value%s", lnc_objtypename(S, bad), lnc_varinfo2(S, a, b));
      }
    }
    /* Unary operators call the metamethod with the operand twice,
     * like the reference (its callbinTM always passes two arguments). */
    if (op == LNC_A_UNM || op == LNC_A_BNOT)
      return lnc_callmeta(S, mm, a, a, lnc_arith_event[op]);
    return lnc_callmeta(S, mm, a, b, lnc_arith_event[op]);
  }
}

lnc_value lnc_add_slow(lnc_state *S, lnc_value a, lnc_value b) { return lnc_arith(S, LNC_A_ADD, a, b); }
lnc_value lnc_sub_slow(lnc_state *S, lnc_value a, lnc_value b) { return lnc_arith(S, LNC_A_SUB, a, b); }
lnc_value lnc_mul_slow(lnc_state *S, lnc_value a, lnc_value b) { return lnc_arith(S, LNC_A_MUL, a, b); }
lnc_value lnc_div_slow(lnc_state *S, lnc_value a, lnc_value b) { return lnc_arith(S, LNC_A_DIV, a, b); }
lnc_value lnc_idiv_slow(lnc_state *S, lnc_value a, lnc_value b) { return lnc_arith(S, LNC_A_IDIV, a, b); }
lnc_value lnc_mod_slow(lnc_state *S, lnc_value a, lnc_value b) { return lnc_arith(S, LNC_A_MOD, a, b); }
lnc_value lnc_pow(lnc_state *S, lnc_value a, lnc_value b) { return lnc_arith(S, LNC_A_POW, a, b); }
lnc_value lnc_band_slow(lnc_state *S, lnc_value a, lnc_value b) { return lnc_arith(S, LNC_A_BAND, a, b); }
lnc_value lnc_bor_slow(lnc_state *S, lnc_value a, lnc_value b) { return lnc_arith(S, LNC_A_BOR, a, b); }
lnc_value lnc_bxor_slow(lnc_state *S, lnc_value a, lnc_value b) { return lnc_arith(S, LNC_A_BXOR, a, b); }
lnc_value lnc_shl(lnc_state *S, lnc_value a, lnc_value b) { return lnc_arith(S, LNC_A_SHL, a, b); }
lnc_value lnc_shr(lnc_state *S, lnc_value a, lnc_value b) { return lnc_arith(S, LNC_A_SHR, a, b); }
lnc_value lnc_unm_slow(lnc_state *S, lnc_value a) { return lnc_arith(S, LNC_A_UNM, a, a); }
lnc_value lnc_bnot(lnc_state *S, lnc_value a) { return lnc_arith(S, LNC_A_BNOT, a, a); }

/* ------------------------------------------------------------------ */
/* Comparisons                                                        */
/* ------------------------------------------------------------------ */

/* i < f, exact for every int64/double pair */
static int lnc_lt_int_float(int64_t i, double f) {
  if (f != f) return 0;
  if (f >= 9223372036854775808.0) return 1;
  if (f < -9223372036854775808.0) return 0;
  {
    double c = ceil(f);
    if (c >= 9223372036854775808.0) return 1;
    return i < (int64_t)c;
  }
}

/* f < i */
static int lnc_lt_float_int(double f, int64_t i) {
  if (f != f) return 0;
  if (f >= 9223372036854775808.0) return 0;
  if (f < -9223372036854775808.0) return 1;
  return (int64_t)floor(f) < i;
}

static int lnc_le_int_float(int64_t i, double f) {
  if (f != f) return 0;
  if (f >= 9223372036854775808.0) return 1;
  if (f < -9223372036854775808.0) return 0;
  return i <= (int64_t)floor(f);
}

static int lnc_le_float_int(double f, int64_t i) {
  if (f != f) return 0;
  if (f >= 9223372036854775808.0) return 0;
  if (f < -9223372036854775808.0) return 1;
  {
    double c = ceil(f);
    if (c >= 9223372036854775808.0) return 1;
    return (int64_t)c <= i;
  }
}

static int lnc_strcompare(lnc_value a, lnc_value b) {
  lnc_str *x = (lnc_str *)a.u.gc, *y = (lnc_str *)b.u.gc;
  size_t m = x->len < y->len ? x->len : y->len;
  int c = m ? memcmp(x->data, y->data, m) : 0;
  if (c != 0) return c;
  if (x->len == y->len) return 0;
  return x->len < y->len ? -1 : 1;
}

int lnc_lt_slow(lnc_state *S, lnc_value a, lnc_value b) {
  if (a.tag == LNC_TINT && b.tag == LNC_TINT) return a.u.i < b.u.i;
  if (a.tag == LNC_TNUM && b.tag == LNC_TNUM) return a.u.n < b.u.n;
  if (a.tag == LNC_TINT && b.tag == LNC_TNUM) return lnc_lt_int_float(a.u.i, b.u.n);
  if (a.tag == LNC_TNUM && b.tag == LNC_TINT) return lnc_lt_float_int(a.u.n, b.u.i);
  if (a.tag == LNC_TSTR && b.tag == LNC_TSTR) return lnc_strcompare(a, b) < 0;
  {
    lnc_value mm = lnc_metamethod(S, a, "__lt");
    if (mm.tag == LNC_TNIL) mm = lnc_metamethod(S, b, "__lt");
    if (mm.tag == LNC_TNIL) {
      const char *n1 = lnc_objtypename(S, a), *n2 = lnc_objtypename(S, b);
      if (strcmp(n1, n2) == 0) lnc_runtime_error(S, "attempt to compare two %s values", n1);
      lnc_runtime_error(S, "attempt to compare %s with %s", n1, n2);
    }
    return lnc_truthy(lnc_callmeta(S, mm, a, b, "__lt"));
  }
}

int lnc_le_slow(lnc_state *S, lnc_value a, lnc_value b) {
  if (a.tag == LNC_TINT && b.tag == LNC_TINT) return a.u.i <= b.u.i;
  if (a.tag == LNC_TNUM && b.tag == LNC_TNUM) return a.u.n <= b.u.n;
  if (a.tag == LNC_TINT && b.tag == LNC_TNUM) return lnc_le_int_float(a.u.i, b.u.n);
  if (a.tag == LNC_TNUM && b.tag == LNC_TINT) return lnc_le_float_int(a.u.n, b.u.i);
  if (a.tag == LNC_TSTR && b.tag == LNC_TSTR) return lnc_strcompare(a, b) <= 0;
  {
    lnc_value mm = lnc_metamethod(S, a, "__le");
    if (mm.tag == LNC_TNIL) mm = lnc_metamethod(S, b, "__le");
    if (mm.tag != LNC_TNIL) return lnc_truthy(lnc_callmeta(S, mm, a, b, "__le"));
    /* No __le: the reference tries b < a and negates it. */
    mm = lnc_metamethod(S, b, "__lt");
    if (mm.tag == LNC_TNIL) mm = lnc_metamethod(S, a, "__lt");
    if (mm.tag != LNC_TNIL) return !lnc_truthy(lnc_callmeta(S, mm, b, a, "__lt"));
    {
      const char *n1 = lnc_objtypename(S, a), *n2 = lnc_objtypename(S, b);
      if (strcmp(n1, n2) == 0) lnc_runtime_error(S, "attempt to compare two %s values", n1);
      lnc_runtime_error(S, "attempt to compare %s with %s", n1, n2);
    }
  }
}

int lnc_equal_slow(lnc_state *S, lnc_value a, lnc_value b) {
  if (a.tag != b.tag) {
    if (a.tag == LNC_TINT && b.tag == LNC_TNUM) {
      int64_t i;
      return lnc_toint(b, &i) && a.u.i == i;
    }
    if (a.tag == LNC_TNUM && b.tag == LNC_TINT) {
      int64_t i;
      return lnc_toint(a, &i) && b.u.i == i;
    }
    return 0;
  }
  switch (a.tag) {
    case LNC_TNIL: return 1;
    case LNC_TBOOL: return a.u.b == b.u.b;
    case LNC_TINT: return a.u.i == b.u.i;
    case LNC_TNUM: return a.u.n == b.u.n;
    case LNC_TSTR: return lnc_strcompare(a, b) == 0;
    case LNC_TTABLE: {
      lnc_value m1;
      if (a.u.gc == b.u.gc) return 1;
      /* Lua 5.4: __eq comes from the first operand, else from the second;
       * it does not have to be the same function in both metatables. */
      m1 = lnc_metamethod(S, a, "__eq");
      if (m1.tag == LNC_TNIL) m1 = lnc_metamethod(S, b, "__eq");
      if (m1.tag == LNC_TNIL) return 0;
      return lnc_truthy(lnc_callmeta(S, m1, a, b, "__eq"));
    }
    default: return a.u.gc == b.u.gc;
  }
}

lnc_value lnc_concat(lnc_state *S, lnc_value a, lnc_value b) {
  char abuf[64], bbuf[64];
  size_t alen, blen;
  const char *ap = NULL, *bp = NULL;
  if (a.tag == LNC_TSTR) { ap = ((lnc_str *)a.u.gc)->data; alen = ((lnc_str *)a.u.gc)->len; }
  else if (a.tag == LNC_TINT || a.tag == LNC_TNUM) lnc_num2buf(a, abuf, sizeof(abuf), &alen), ap = abuf;
  if (b.tag == LNC_TSTR) { bp = ((lnc_str *)b.u.gc)->data; blen = ((lnc_str *)b.u.gc)->len; }
  else if (b.tag == LNC_TINT || b.tag == LNC_TNUM) lnc_num2buf(b, bbuf, sizeof(bbuf), &blen), bp = bbuf;
  if (ap && bp) {
    /* Build the result in one allocation: no temporary C buffer and no
     * second copy.  a and b are rooted because the GC may run here. */
    lnc_str *s;
    size_t total = alen + blen;
    lnc_pushroot(S, a);
    lnc_pushroot(S, b);
    lnc_checkgc(S);
    s = (lnc_str *)lnc_gcnew(S, LNC_GCSTR, offsetof(lnc_str, data) + total + 1);
    memcpy(s->data, ap, alen);
    memcpy(s->data + alen, bp, blen);
    s->data[total] = '\0';
    s->len = total;
    s->hash = lnc_hashbytes(s->data, total);
    lnc_poproot(S);
    lnc_poproot(S);
    return lnc_strv(s);
  }
  {
    lnc_value mm = lnc_metamethod(S, a, "__concat");
    if (mm.tag == LNC_TNIL) mm = lnc_metamethod(S, b, "__concat");
    if (mm.tag == LNC_TNIL) {
      lnc_value bad = a;
      if (a.tag == LNC_TSTR || a.tag == LNC_TINT || a.tag == LNC_TNUM) bad = b;
      lnc_runtime_error(S, "attempt to concatenate a %s value", lnc_objtypename(S, bad));
    }
    if (lnc_lua_context(S)) { S->callname = "concat"; S->callwhat = "metamethod"; }
    return lnc_call2(S, mm, a, b);
  }
}

lnc_value lnc_len(lnc_state *S, lnc_value a) {
  if (a.tag == LNC_TSTR) return lnc_intv((int64_t)((lnc_str *)a.u.gc)->len);
  if (a.tag == LNC_TTABLE) {
    lnc_table *t = (lnc_table *)a.u.gc;
    lnc_value mm = lnc_table_getcstr(t->metatable, "__len");
    if (mm.tag != LNC_TNIL) {
      if (lnc_lua_context(S)) { S->callname = "len"; S->callwhat = "metamethod"; }
      return lnc_call2(S, mm, a, a);  /* the operand twice, like the reference */
    }
    return lnc_intv(lnc_rawlen(S, a));
  }
  {
    lnc_value mm = lnc_metamethod(S, a, "__len");
    if (mm.tag != LNC_TNIL) {
      if (lnc_lua_context(S)) { S->callname = "len"; S->callwhat = "metamethod"; }
      return lnc_call2(S, mm, a, a);
    }
  }
  lnc_runtime_error(S, "attempt to get length of a %s value", lnc_objtypename(S, a));
  return lnc_nilv();
}

/* ------------------------------------------------------------------ */
/* Tostring / tonumber helpers                                        */
/* ------------------------------------------------------------------ */

lnc_value lnc_tostring(lnc_state *S, lnc_value v) {
  switch (v.tag) {
    case LNC_TNIL: return lnc_newstr_c(S, "nil");
    case LNC_TBOOL: return lnc_newstr_c(S, v.u.b ? "true" : "false");
    case LNC_TINT: case LNC_TNUM: {
      char buf[64];
      size_t len;
      lnc_num2buf(v, buf, sizeof(buf), &len);
      return lnc_newstr(S, buf, len);
    }
    case LNC_TSTR: return v;
    case LNC_TTABLE: case LNC_TFUNC: case LNC_TFILE: case LNC_TTHREAD: case LNC_TLIGHT: {
      lnc_value mm = lnc_metamethod(S, v, "__tostring");
      if (mm.tag != LNC_TNIL) {
        lnc_value r = lnc_call2(S, mm, v, v);
        if (r.tag != LNC_TSTR && r.tag != LNC_TINT && r.tag != LNC_TNUM)
          lnc_runtime_error(S, "'__tostring' must return a string");
        return r;
      }
      {
        char buf[64];
        const char *name = lnc_objtypename(S, v);
        if (v.tag == LNC_TTABLE) {
          /* tostring honors a metatable __name (type() does not). */
          lnc_table *t = (lnc_table *)v.u.gc;
          if (t->metatable) {
            lnc_value nm = lnc_table_getcstr(t->metatable, "__name");
            if (nm.tag == LNC_TSTR) name = ((lnc_str *)nm.u.gc)->data;
          }
        }
        {
          int n = snprintf(buf, sizeof(buf), "%s: %p", name, (void *)v.u.gc);
          return lnc_newstr(S, buf, (size_t)n);
        }
      }
    }
    default: return lnc_newstr_c(S, "?");
  }
}

/* ------------------------------------------------------------------ */
/* Numeric for                                                        */
/* ------------------------------------------------------------------ */

/* Convert the limit for an integer loop; returns 1 when the loop must be
 * skipped (reference forlimit). */
static int lnc_forlimit(lnc_state *S, int64_t init, lnc_value lim, int64_t *p, int64_t step) {
  if (lim.tag == LNC_TINT) {
    *p = lim.u.i;
  } else if (lim.tag == LNC_TNUM) {
    double f = lim.u.n;
    double t = (step < 0) ? ceil(f) : floor(f);
    if (t >= -9223372036854775808.0 && t < 9223372036854775808.0) {
      *p = (int64_t)t;
    } else if (t != t) { /* NaN */
      if (step > 0) return 1;
      *p = LNC_MININT;
    } else if (t > 0) {
      if (step < 0) return 1;
      *p = LNC_MAXINT;
    } else {
      if (step > 0) return 1;
      *p = LNC_MININT;
    }
  } else {
    lnc_value n;
    if (!lnc_tonumber(lim, &n) || !lnc_isnum(n)) {
      lnc_runtime_error(S, "bad 'for' limit (number expected, got %s)",
        lnc_objtypename(S, lim));
    }
    return lnc_forlimit(S, init, n, p, step);
  }
  return step > 0 ? init > *p : init < *p;
}

int lnc_forprep(lnc_state *S, lnc_value *base) {
  lnc_value initv = base[0], limitv = base[1], stepv = base[2];
  if (initv.tag == LNC_TINT && stepv.tag == LNC_TINT) {
    int64_t step = stepv.u.i;
    int64_t limit;
    uint64_t count;
    if (step == 0) lnc_runtime_error(S, "'for' step is zero");
    if (lnc_forlimit(S, initv.u.i, limitv, &limit, step)) return 0;
    if (step > 0) {
      count = (uint64_t)limit - (uint64_t)initv.u.i;
      if (step != 1) count /= (uint64_t)step;
    } else {
      count = (uint64_t)initv.u.i - (uint64_t)limit;
      count /= (uint64_t)(-(step + 1)) + 1u;
    }
    base[3] = initv;          /* control variable */
    base[4].tag = LNC_TINT;   /* iteration counter */
    base[4].u.i = (int64_t)count;
    return 1;
  } else {
    double init, limit, step;
    lnc_value n;
    if (!lnc_tonumber(limitv, &n) || !lnc_tofloat(n, &limit)) {
      lnc_runtime_error(S, "bad 'for' limit (number expected, got %s)",
        lnc_objtypename(S, limitv));
    }
    if (!lnc_tonumber(stepv, &n) || !lnc_tofloat(n, &step)) {
      lnc_runtime_error(S, "bad 'for' step (number expected, got %s)",
        lnc_objtypename(S, stepv));
    }
    if (!lnc_tonumber(initv, &n) || !lnc_tofloat(n, &init)) {
      lnc_runtime_error(S, "bad 'for' initial value (number expected, got %s)",
        lnc_objtypename(S, initv));
    }
    if (step == 0) lnc_runtime_error(S, "'for' step is zero");
    if (step > 0 ? limit < init : init < limit) return 0;
    base[0] = lnc_numv(init);
    base[1] = lnc_numv(limit);
    base[2] = lnc_numv(step);
    base[3] = lnc_numv(init);
    base[4] = lnc_nilv();
    return 1;
  }
}

int lnc_fornext_slow(lnc_state *S, lnc_value *base) {
  (void)S;
  if (base[0].tag == LNC_TINT) {
    uint64_t count = (uint64_t)base[4].u.i;
    if (count > 0) {
      int64_t idx = lnc_iadd(base[3].u.i, base[2].u.i);
      base[4].u.i = (int64_t)(count - 1);
      base[3].u.i = idx;
      return 1;
    }
    return 0;
  } else if (base[0].tag == LNC_TNUM) {
    double step = base[2].u.n;
    double idx = base[0].u.n + step;
    double limit = base[1].u.n;
    if (step > 0 ? idx <= limit : limit <= idx) {
      base[0].u.n = idx;
      base[3].u.n = idx;
      return 1;
    }
    return 0;
  }
  return 0;
}

/* ------------------------------------------------------------------ */
/* To-be-closed variables                                             */
/* ------------------------------------------------------------------ */

static void lnc_tbc_grow(lnc_state *S) {
  if (S->ntbc >= S->tbccap) {
    int newcap = S->tbccap ? S->tbccap * 2 : 8;
    lnc_tbc *n = (lnc_tbc *)realloc(S->tbc, (size_t)newcap * sizeof(lnc_tbc));
    if (!n) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
    S->tbc = n;
    S->tbccap = newcap;
  }
}

/* A <close> variable became active: reject non-closable values now (like
 * the reference) and snapshot the value in a heap cell so that error
 * unwinding never reads dead C stack storage. */
void lnc_tbc_register(lnc_state *S, lnc_frame *fr, int slot, int iscell) {
  lnc_value v = iscell ? fr->cells[slot]->v : fr->r[slot];
  if (!(v.tag == LNC_TNIL || (v.tag == LNC_TBOOL && v.u.b == 0))) {
    if (lnc_metamethod(S, v, "__close").tag == LNC_TNIL) {
      const char *vname = NULL;
      if (fr->cl && fr->cl->localnames && slot >= 0 && slot < fr->cl->nslots)
        vname = fr->cl->localnames[slot];
      if (!vname || !vname[0]) vname = "?";
      lnc_runtime_error(S, "variable '%s' got a non-closable value", vname);
    }
  }
  lnc_tbc_grow(S);
  S->tbc[S->ntbc].base = fr->base;
  S->tbc[S->ntbc].slot = slot;
  S->tbc[S->ntbc].cell = lnc_newupval(S, v);
  S->ntbc++;
}

void lnc_close_value_err(lnc_state *S, lnc_value v, lnc_value err) {
  lnc_value mm;
  if (v.tag == LNC_TNIL || (v.tag == LNC_TBOOL && v.u.b == 0)) return;
  mm = lnc_metamethod(S, v, "__close");
  {
    /* One spare slot for __call insertion.  The value was closable when
     * registered, but its metatable can change in between: a removed or
     * uncallable __close is an error at close time, reported as an attempt
     * to call the metamethod (luaG_callerror's "metamethod 'close'"). */
    lnc_value base[4];
    const char *oldname = S->callname, *oldwhat = S->callwhat;
    const char *oldvarinfo = S->varinfo;
    base[0] = mm;
    base[1] = v;
    base[2] = err;
    S->varinfo = "metamethod 'close'";
    if (mm.tag != LNC_TFUNC && lnc_metamethod(S, mm, "__call").tag == LNC_TNIL) {
      lnc_runtime_error(S, "attempt to call a %s value%s", lnc_objtypename(S, mm), lnc_varinfo(S));
    }
    /* A scope being closed by Lua code (OP_CLOSE) names the callee
     * "close"/"metamethod"; during error unwinding the caller is a C frame
     * and the reference leaves the handler unnamed. */
    if (lnc_lua_context(S)) {
      S->callname = "close";
      S->callwhat = "metamethod";
    }
    lnc_call(S, base, 2, 0);
    S->varinfo = oldvarinfo;
    S->callname = oldname;
    S->callwhat = oldwhat;
  }
}

void lnc_close_value(lnc_state *S, lnc_value v) {
  lnc_close_value_err(S, v, lnc_nilv());
}

/* Normal scope exit: close this frame's pending variables until `level`
 * entries remain.  Idempotent, like the reference's OP_CLOSE. */
void lnc_close_to(lnc_state *S, lnc_frame *fr, int level) {
  while (S->ntbc > fr->tbc_base + level) {
    lnc_tbc e = S->tbc[--S->ntbc];
    lnc_close_value(S, e.cell->v);
  }
}

static void lnc_close_protected(lnc_state *S, lnc_value v, lnc_value *err) {
  jmp_buf jb;
  jmp_buf *old = S->errjmp;
  int oldnny = S->nny;
  int oldne = S->errhandling;
  const char *oldwhere = S->where;
  if (setjmp(jb) == 0) {
    S->errjmp = &jb;
    lnc_close_value_err(S, v, *err);
    S->errjmp = old;
  } else {
    S->errjmp = old;
    *err = S->error_value;
    S->callname = NULL;
    S->callwhat = NULL;
    S->calltail = 0;
  }
  S->nny = oldnny;
  S->errhandling = oldne;
  S->where = oldwhere;
}

/* Error unwinding: close every pending variable of frames at or above
 * `stacklevel`, innermost first.  A failing __close replaces the error
 * object and the remaining variables are still closed with it (the same
 * behavior as luaD_closeprotected in the reference). */
void lnc_unwind_tbc(lnc_state *S, int stacklevel, lnc_value *err) {
  const char *saved_where = S->where;
  S->where = NULL;
  S->error_value = *err;
  while (S->ntbc > 0 && S->tbc[S->ntbc - 1].base >= stacklevel) {
    lnc_tbc e = S->tbc[--S->ntbc];
    lnc_value v = e.cell->v;
    lnc_frame *saved_frames = S->frames;
    int saved_top = S->stacktop;
    int saved_ntemp = S->ntemp;
    S->error_value = *err;
    lnc_close_protected(S, v, err);
    S->frames = saved_frames;
    S->stacktop = saved_top;
    S->ntemp = saved_ntemp;
  }
  S->where = saved_where;
  S->error_value = *err;
}

/* ------------------------------------------------------------------ */
/* Protected calls                                                    */
/* ------------------------------------------------------------------ */

int lnc_pcall(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  jmp_buf jb;
  jmp_buf *olderr = S->errjmp;
  lnc_frame *oldframes = S->frames;
  int oldntemp = S->ntemp;
  int oldtop = S->stacktop;
  int oldnny = S->nny;
  int oldinhook = S->inhook;
  int oldhooktail = S->hooktail;
  lnc_value oldhandler = S->errhandler;
  int oldne = S->errhandling;
  const char *oldwhere = S->where;
  if (nargs < 1) {
    lnc_runtime_error(S, "bad argument #1 to 'pcall' (value expected)");
  }
  /* pcall installs no message handler for its protected call (the
   * reference passes errfunc = 0), so errors it catches never reach an
   * enclosing xpcall handler.  The handler depth/count is kept: the C
   * stack is still deep inside an outer message handler, and an overflow
   * there reports "error in error handling" like the reference's
   * error-while-handling-stack-error check. */
  S->errhandler = lnc_nilv();
  if (setjmp(jb) == 0) {
    int n;
    S->errjmp = &jb;
    n = lnc_call(S, args, nargs - 1, -1);
    S->errjmp = olderr;
    S->nny = oldnny;
    S->errhandler = oldhandler;
    S->errhandling = oldne;
    S->where = oldwhere;
    /* out may alias args (the C API does exactly that): shift the results up
     * by one, from the end, before writing the status in out[0]. */
    {
      int keep = outcap >= 2 ? (n < outcap - 1 ? n : outcap - 1) : 0;
      int i;
      for (i = keep; i >= 1; i--) out[i] = args[i - 1];
    }
    if (outcap >= 1) out[0] = lnc_boolv(1);
    return (n + 1 > outcap) ? outcap : n + 1;
  } else {
    int n = 0;
    lnc_value err = S->error_value;
    S->frames = oldframes;
    S->stacktop = oldtop;
    S->errjmp = olderr;
    S->ntemp = oldntemp;
    S->nny = oldnny;
    /* A hook that raised is the reason this caught error may exist: leave
     * the flags as the protected code found them (a pcall inside a hook
     * must stay inside it). */
    S->inhook = oldinhook;
    S->hooktail = oldhooktail;
    S->callname = NULL;
    S->callwhat = NULL;
    S->calltail = 0;
    S->where = oldwhere;
    /* pcall's own C frame is still on the C stack and remains the top
     * frame: debug.getinfo from a __close handler sees it as a C level
     * named "pcall" (its call-site name), like the reference. */
    lnc_unwind_tbc(S, oldtop, &err);
    S->errhandler = oldhandler;
    S->errhandling = oldne;
    S->error_value = err;
    if (outcap >= 1) { out[0] = lnc_boolv(0); n = 1; }
    if (outcap >= 2) { out[1] = err; n = 2; }
    return n;
  }
}

/* ------------------------------------------------------------------ */
/* Debug hooks                                                        */
/* ------------------------------------------------------------------ */

/* Calls the hook function with the event (and the line for line events).
 * The hook runs on the caller's stack: a hook that yields suspends this C
 * frame with the coroutine and continues when it is resumed.  `inhook`
 * stops hooks from hooking themselves; a pcall that catches an error
 * raised by a hook clears it (see lnc_pcall). */
static void lnc_runhook(lnc_state *S, const char *event, int line, int hasline) {
  lnc_value base[3];
  if (S->inhook || S->hook.tag != LNC_TFUNC) return;
  S->inhook = 1;
  base[0] = S->hook;
  base[1] = lnc_newstr_c(S, event);
  base[2] = hasline ? lnc_intv(line) : lnc_nilv();
  lnc_call(S, base, 2, 0);  /* the reference always passes (event, line) */
  S->inhook = 0;
}

void lnc_hook_call(lnc_state *S) {
  if (!(S->hookmask & LNC_HOOKCALL)) return;
  lnc_runhook(S, "call", 0, 0);
}

void lnc_hook_return(lnc_state *S) {
  if (!(S->hookmask & LNC_HOOKRET)) return;
  lnc_runhook(S, "return", 0, 0);
}

void lnc_hook_tail(lnc_state *S) {
  if (!(S->hookmask & LNC_HOOKCALL)) return;
  lnc_runhook(S, "tail call", 0, 0);
}

void lnc_hook_count(lnc_state *S) {
  if (S->inhook || !(S->hookmask & LNC_HOOKCOUNT)) return;
  if (--S->hookcountleft > 0) return;
  S->hookcountleft = S->hookcount;
  lnc_runhook(S, "count", 0, 0);
}

void lnc_hook_line(lnc_state *S, int line) {
  if (S->inhook) return;
  lnc_hook_count(S);
  if (S->hookmask & LNC_HOOKLINE) lnc_runhook(S, "line", line, 1);
}

int lnc_xpcall(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  jmp_buf jb;
  jmp_buf *olderr = S->errjmp;
  lnc_frame *oldframes = S->frames;
  int oldntemp = S->ntemp;
  int oldtop = S->stacktop;
  int oldnny = S->nny;
  int oldinhook = S->inhook;
  int oldhooktail = S->hooktail;
  lnc_value oldhandler = S->errhandler;
  int oldne = S->errhandling;
  const char *oldwhere = S->where;
  /* The handler is not an argument of the protected call: it is saved
   * before the arguments are shifted down (PUC rotates it below f).  It is
   * read before setjmp, so it survives a longjmp.  Like luaB_xpcall the
   * argument checks happen before the call starts (and before errfunc is
   * replaced): a bad handler raises with the enclosing handler still set. */
  lnc_value handler;
  if (nargs < 2) {
    lnc_runtime_error(S, "bad argument #2 to 'xpcall' (function expected, got no value)");
  }
  handler = args[1];
  if (handler.tag != LNC_TFUNC) {
    lnc_runtime_error(S, "bad argument #2 to 'xpcall' (function expected, got %s)",
      lnc_objtypename(S, handler));
  }
  S->errhandler = handler;
  S->errhandling = 0;
  if (setjmp(jb) == 0) {
    int n, i;
    S->errjmp = &jb;
    for (i = 1; i < nargs - 1; i++) args[i] = args[i + 1];
    n = lnc_call(S, args, nargs - 2, -1);
    S->errjmp = olderr;
    S->nny = oldnny;
    S->errhandler = oldhandler;
    S->errhandling = oldne;
    S->where = oldwhere;
    /* out may alias args (the C API does exactly that): shift the results up
     * by one, from the end, before writing the status in out[0]. */
    {
      int keep = outcap >= 2 ? (n < outcap - 1 ? n : outcap - 1) : 0;
      int i;
      for (i = keep; i >= 1; i--) out[i] = args[i - 1];
    }
    if (outcap >= 1) out[0] = lnc_boolv(1);
    return (n + 1 > outcap) ? outcap : n + 1;
  } else {
    int n = 0;
    /* The message handler already ran at the point of the error (see
     * lnc_error); this is the value it returned (or the original error
     * when it is not a function). */
    lnc_value err = S->error_value;
    S->frames = oldframes;
    S->stacktop = oldtop;
    S->errjmp = olderr;
    S->ntemp = oldntemp;
    S->nny = oldnny;
    /* A hook that raised is the reason this caught error may exist: leave
     * the flags as the protected code found them (a pcall inside a hook
     * must stay inside it). */
    S->inhook = oldinhook;
    S->hooktail = oldhooktail;
    S->callname = NULL;
    S->callwhat = NULL;
    S->calltail = 0;
    S->where = oldwhere;
    S->errhandling = 0;
    /* xpcall's own C frame is still on the C stack and stays the top frame
     * during the close unwinding: debug.getinfo from a __close sees a C
     * level named "xpcall" (like the reference).  The message handler
     * remains installed while the close variables run: a failing __close
     * is itself processed by the handler before it replaces the error. */
    lnc_unwind_tbc(S, oldtop, &err);
    S->errhandler = oldhandler;
    S->errhandling = oldne;
    S->error_value = err;
    if (outcap >= 1) { out[0] = lnc_boolv(0); n = 1; }
    if (outcap >= 2) { out[1] = err; n = 2; }
    return n;
  }
}

/* Entry point for the generated main: a protected call that closes the
 * whole to-be-closed chain on an uncaught error, prints the message and
 * records the exit code, like the reference standalone interpreter. */
int lnc_callmain(lnc_state *S, lnc_value *base, int nargs, int nres) {
  jmp_buf jb;
  jmp_buf *olderr = S->errjmp;
  lnc_frame *oldframes = S->frames;
  lnc_frame rootfr;       /* the reference's C entry point below the main chunk */
  int oldntemp = S->ntemp;
  int oldtop = S->stacktop;
  int oldnny = S->nny;
  lnc_value oldhandler = S->errhandler;
  int oldne = S->errhandling;
  const char *oldwhere = S->where;
  /* In the reference the main chunk is called by a C function (lua.c's
   * pmain): that unnamed C level is the bottom of every main-thread
   * traceback ("[C]: in ?") and shows up in debug.getinfo.  Represent it
   * as a frame with no closure (cl = NULL). */
  lnc_pushframe(S, &rootfr, S->stack, 0, NULL, 0);
  rootfr.cl = NULL;
  rootfr.name = NULL;
  rootfr.namewhat = NULL;
  rootfr.istailcall = 0;
  S->where = NULL;
  S->errhandler = lnc_nilv();
  S->errhandling = 0;
  if (setjmp(jb) == 0) {
    int n;
    S->errjmp = &jb;
    n = lnc_call(S, base, nargs, nres);
    S->errjmp = olderr;
    S->nny = oldnny;
    S->where = oldwhere;
    S->errhandler = oldhandler;
    S->errhandling = oldne;
    S->frames = rootfr.prev;
    return n;
  } else {
    lnc_value err = S->error_value;
    S->frames = &rootfr;   /* keep the bottom C level for the close handlers */
    S->stacktop = oldtop;
    S->errjmp = olderr;
    S->ntemp = oldntemp;
    S->nny = oldnny;
    S->where = NULL;
    S->callname = NULL;
    S->callwhat = NULL;
    S->calltail = 0;
    S->errhandling = 0;
    lnc_unwind_tbc(S, oldtop, &err);
    S->frames = oldframes;
    S->where = oldwhere;
    S->errhandler = oldhandler;
    S->errhandling = oldne;
    S->error_value = err;
    {
      lnc_value msg = lnc_tostring(S, err);
      if (msg.tag == LNC_TSTR) fprintf(stderr, "lua: %s\n", lnc_strdata(msg));
      else fprintf(stderr, "lua: (error object is a %s value)\n", lnc_typename(err));
    }
    S->exit_code = 1;
    return 0;
  }
}

/* ------------------------------------------------------------------ */
/* Native Dynamic loading (G4.3)                                       */
/* ------------------------------------------------------------------ */

#ifdef LNC_DYNAMIC
#include <dlfcn.h>
#include <fcntl.h>
#include <sys/mman.h>
#include <unistd.h>
#include <sys/stat.h>
#include <sys/types.h>
#if defined(__linux__)
#include <linux/memfd.h>
#include <sys/syscall.h>
#endif

#define LNC_DYNABI LNC_NATIVE_MODULE_DYNABI

#if defined(__aarch64__)
#define LNC_JIT_ARCH_NAME "arm64"
#define LNC_JIT_FASTLIB_REL "luanc/backend/arm64/fastlib.lua"
#define LNC_JIT_FASTLIB_KEY "lnc-fastlib-arm64-1"
#define LNC_JIT_CHUNK_KEY "lnc-jit-arm64-1"
#else
#define LNC_JIT_ARCH_NAME "x64"
#define LNC_JIT_FASTLIB_REL "luanc/backend/x64/fastlib.lua"
#define LNC_JIT_FASTLIB_KEY "lnc-fastlib-x64-2"
#define LNC_JIT_CHUNK_KEY "lnc-jit-x64-2"
#endif

/* Content signature of the runtime this host carries (set by build.lua from
 * the runtime sources); dynamic modules export theirs and must match. */
#ifndef LNC_RUNTIME_SIG
#define LNC_RUNTIME_SIG "unspecified"
#endif
#ifndef LNC_FASTLIB_PACKAGE_MANIFEST_SHA256
#define LNC_FASTLIB_PACKAGE_MANIFEST_SHA256 ""
#endif
#ifndef LNC_FASTLIB_PACKAGE_REQUIRED
#define LNC_FASTLIB_PACKAGE_REQUIRED 0
#endif
#ifndef LNC_FASTLIB_PACKAGE_CC_IDENTITY
#define LNC_FASTLIB_PACKAGE_CC_IDENTITY ""
#endif
#ifndef LNC_FASTLIB_PACKAGE_CFLAGS
#define LNC_FASTLIB_PACKAGE_CFLAGS ""
#endif
#ifndef LNC_FASTLIB_PACKAGE_CACHE_KEY
#define LNC_FASTLIB_PACKAGE_CACHE_KEY ""
#endif
#ifndef LNC_FASTLIB_PACKAGE_SOURCE_ID
#define LNC_FASTLIB_PACKAGE_SOURCE_ID ""
#endif
#ifndef LNC_FASTLIB_PACKAGE_SOURCE_SHA256
#define LNC_FASTLIB_PACKAGE_SOURCE_SHA256 ""
#endif
#ifndef LNC_FASTLIB_PACKAGE_COMPILER_ID
#define LNC_FASTLIB_PACKAGE_COMPILER_ID ""
#endif
#ifndef LNC_FASTLIB_PACKAGE_COMPILER_SHA256
#define LNC_FASTLIB_PACKAGE_COMPILER_SHA256 ""
#endif
#ifndef LNC_FASTLIB_PACKAGE_FRONTEND_SHA256
#define LNC_FASTLIB_PACKAGE_FRONTEND_SHA256 ""
#endif

typedef struct lnc_jitfn lnc_jitfn;

/* One loaded shared module per cache key; the handle stays open for the
 * life of the process (its code may be referenced by live closures). */
typedef struct lnc_dynmod {
  struct lnc_dynmod *next;
  struct lnc_dynmod *prev;
  struct lnc_dynmod *hnext; /* JIT program hash chain (kind == 2) */
  lnc_jitfn *jit_fns;       /* function-address index entries owned by prog */
  int kind;                 /* 0 shared module, 1 fast compiler, 2 JIT program */
  uint64_t key;
  void *handle;
  int inited;
  /* JIT program fields (kind == 2) */
  void *jit_mem;
  size_t jit_mapsize;
  unsigned char *jit_code;
  size_t jit_codesize;
  unsigned char *jit_data;
  size_t jit_entry_code;
  size_t jit_entry_desc;
  int jit_closures;
  int jit_entry_mode;       /* 0 wrapper chunk, 1 standalone function */
  int jit_entry_nup;
  unsigned char *jit_source;
  size_t jit_source_len;
  int jit_source_kind;
  /* Chunk-cache budget accounting (sentinel node kind 6).  Private to the
   * runtime; not part of any public header or ABI. */
  uint64_t cache_bytes;
  int cache_scanned;
} lnc_dynmod;

/* O(1) lookup for installed JIT programs by content key and for JIT
 * function addresses (closure release and string.dump metadata).  Kept
 * private behind a registry light userdata. */
#define LNC_JIT_BUCKETS 8192
struct lnc_jitfn {
  const void *addr;
  lnc_dynmod *prog;
  const char *chunkname;
  int local_id;
  int kind;
  int lastline;
  lnc_jitfn *hnext;
  lnc_jitfn *pnext;
};
typedef struct lnc_jit_index {
  lnc_dynmod *keyb[LNC_JIT_BUCKETS];
  lnc_jitfn *codeb[LNC_JIT_BUCKETS];
} lnc_jit_index;

static uint32_t lnc_jit_hkey(uint64_t k) {
  k ^= k >> 33;
  k *= 0xff51afd7ed558ccdULL;
  k ^= k >> 33;
  return (uint32_t)k & (LNC_JIT_BUCKETS - 1);
}

static uint32_t lnc_jit_hptr(const void *p) {
  uintptr_t x = (uintptr_t)p;
  x ^= x >> 16;
  x *= 0x7feb352dU;
  x ^= x >> 15;
  return (uint32_t)x & (LNC_JIT_BUCKETS - 1);
}

static lnc_jit_index *lnc_jit_index_get(lnc_state *S, int create) {
  lnc_dynmod *h = (lnc_dynmod *)S->dynmods;
  if (h && h->kind == 6) return (lnc_jit_index *)h->jit_mem;
  if (!create) return NULL;
  {
    lnc_jit_index *idx = (lnc_jit_index *)calloc(1, sizeof *idx);
    lnc_dynmod *sent = (lnc_dynmod *)calloc(1, sizeof *sent);
    if (!idx || !sent) { free(idx); free(sent); return NULL; }
    /* The index is anchored as a head sentinel node (kind 6) so no public
     * lnc_state field changes; insertions go after it. */
    sent->kind = 6;
    sent->jit_mem = idx;
    sent->next = h;
    if (h) h->prev = sent;
    S->dynmods = sent;
    return idx;
  }
}

static void lnc_dynmod_add(lnc_state *S, lnc_dynmod *m) {
  lnc_dynmod *h = (lnc_dynmod *)S->dynmods;
  if (h && h->kind == 6) {
    m->prev = h;
    m->next = h->next;
    if (h->next) h->next->prev = m;
    h->next = m;
    return;
  }
  m->prev = NULL;
  m->next = h;
  if (h) h->prev = m;
  S->dynmods = m;
}

static void lnc_dynmod_remove(lnc_state *S, lnc_dynmod *m) {
  if (m->prev) m->prev->next = m->next;
  else S->dynmods = m->next;
  if (m->next) m->next->prev = m->prev;
  m->prev = m->next = NULL;
}

static uint64_t lnc_hash64(const void *data, size_t len, uint64_t h) {
  const unsigned char *p = (const unsigned char *)data;
  size_t i;
  for (i = 0; i < len; i++) { h ^= p[i]; h *= 1099511628211ULL; }
  return h;
}

static uint64_t lnc_hash_file(uint64_t h, const char *path) {
  FILE *f = fopen(path, "rb");
  char buf[65536];
  size_t n;
  if (!f) return h;
  while ((n = fread(buf, 1, sizeof buf, f)) > 0) h = lnc_hash64(buf, n, h);
  fclose(f);
  return h;
}

/* Identity of a compiler command: every whitespace-separated word is hashed
 * as text and, when it names an existing file, its content is hashed too.
 * A rebuilt compiler at the same path therefore invalidates the cache - the
 * command name alone does not identify it. */
static uint64_t lnc_hash_command(uint64_t h, const char *cmd) {
  const char *p = cmd;
  while (p && *p) {
    const char *start;
    char tok[1024];
    size_t n;
    while (*p == ' ' || *p == '\t' || *p == '\n') p++;
    if (!*p) break;
    start = p;
    while (*p && *p != ' ' && *p != '\t' && *p != '\n') p++;
    n = (size_t)(p - start);
    if (n < sizeof tok) {
      memcpy(tok, start, n);
      tok[n] = '\0';
      h = lnc_hash64(tok, n, h);
      h = lnc_hash_file(h, tok);
    }
  }
  return h;
}

static void lnc_put32(unsigned char *p, uint32_t v) {
  p[0] = (unsigned char)(v & 0xff);
  p[1] = (unsigned char)((v >> 8) & 0xff);
  p[2] = (unsigned char)((v >> 16) & 0xff);
  p[3] = (unsigned char)((v >> 24) & 0xff);
}

static void lnc_dump_node_add(lnc_state *S, const void *fn, const char *src, size_t len,
                              const char *chunkname, int local_id, int kind, void *owner) {
  lnc_dynmod *m = (lnc_dynmod *)calloc(1, sizeof *m);
  if (!m) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
  m->kind = 5;
  m->jit_code = (unsigned char *)fn;
  m->jit_data = (unsigned char *)src;
  m->jit_codesize = len;
  m->handle = (void *)chunkname;
  m->jit_entry_code = (size_t)local_id;
  m->jit_entry_desc = (size_t)kind;
  m->jit_mem = owner;
  lnc_dynmod_add(S, m);
}

void lnc_register_dump(lnc_state *S, const void *fn, const char *src, size_t len,
                       const char *chunkname, int local_id, int kind) {
  lnc_dump_node_add(S, fn, src, len, chunkname, local_id, kind, NULL);
}

int lnc_dump_function(lnc_state *S, lnc_closure *cl, int strip, lnc_value *out) {
  lnc_dynmod *m;
  const char *src = NULL, *name = NULL;
  size_t srclen = 0, nlen = 0, total;
  unsigned char *buf;
  int kind = 0, lid = 0, found = 0;
  if (!cl || cl->is_c) return 0;
  {
    lnc_jit_index *idx = lnc_jit_index_get(S, 0);
    if (idx) {
      lnc_jitfn *e;
      for (e = idx->codeb[lnc_jit_hptr((const void *)cl->f.lfn)]; e; e = e->hnext) {
        if (e->addr == (const void *)cl->f.lfn) {
          lnc_dynmod *p = e->prog;
          if (!p || !p->jit_source || p->jit_source_len == 0) return 0;
          src = (const char *)p->jit_source;
          srclen = p->jit_source_len;
          name = e->chunkname;
          kind = e->kind;
          lid = e->local_id;
          found = 1;
          break;
        }
      }
    }
  }
  if (!found) {
    for (m = (lnc_dynmod *)S->dynmods; m; m = m->next) {
      if (m->kind == 5 && m->jit_code == (unsigned char *)cl->f.lfn) break;
    }
    if (!m) return 0;
    src = (const char *)m->jit_data;
    srclen = m->jit_codesize;
    name = (const char *)m->handle;
    kind = (int)m->jit_entry_desc;
    lid = (int)m->jit_entry_code;
  }
  if (!name) name = "?";
  nlen = strlen(name);
  total = 31 + 28 + srclen + nlen;
  buf = (unsigned char *)malloc(total);
  if (!buf) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
  memset(buf, 0, 31);
  buf[0] = 0x1b; buf[1] = 'L'; buf[2] = 'u'; buf[3] = 'a';
  buf[4] = 0x54; buf[5] = 0;
  buf[6] = 0x19; buf[7] = 0x93; buf[8] = 0x0d; buf[9] = 0x0a;
  buf[10] = 0x1a; buf[11] = 0x0a;
  buf[12] = 4; buf[13] = 8; buf[14] = 8;
  {
    uint64_t ci = 0x5678;
    double cn = 370.5;
    memcpy(buf + 15, &ci, 8);
    memcpy(buf + 23, &cn, 8);
  }
  memcpy(buf + 31, "LNCBIN1\0", 8);
  lnc_put32(buf + 39, strip ? 1u : 0u);
  lnc_put32(buf + 43, (uint32_t)kind);
  lnc_put32(buf + 47, (uint32_t)lid);
  lnc_put32(buf + 51, (uint32_t)srclen);
  lnc_put32(buf + 55, (uint32_t)nlen);
  if (srclen) memcpy(buf + 59, src, srclen);
  memcpy(buf + 59 + srclen, name, nlen);
  *out = lnc_newstr(S, (const char *)buf, total);
  free(buf);
  return 1;
}

/* Hashing the compiler executable content on every load() dominated the
 * per-chunk cost (a 3 MB CLI x 200k chunks).  The command identity is
 * memoized per state; the wrapper content is still checked in every new
 * process, which is when a rebuilt compiler must invalidate the cache. */
static uint64_t lnc_command_identity(lnc_state *S, const char *compiler) {
  lnc_dynmod *m;
  for (m = (lnc_dynmod *)S->dynmods; m; m = m->next) {
    if (m->kind == 4 && m->jit_mem && strcmp((char *)m->jit_mem, compiler) == 0)
      return m->key;
  }
  {
    uint64_t h = 1469598103934665603ULL;
    h = lnc_hash_command(h, compiler);
    m = (lnc_dynmod *)calloc(1, sizeof *m);
    if (m) {
      m->kind = 4;
      m->key = h;
      m->jit_mem = strdup(compiler);
      lnc_dynmod_add(S, m);
    }
    return h;
  }
}

static uint64_t lnc_mix64(uint64_t h, uint64_t x) {
  return lnc_hash64(&x, sizeof x, h);
}

static char *lnc_readall(const char *path, size_t *len) {
  FILE *f = fopen(path, "rb");
  long n;
  char *buf;
  if (!f) return NULL;
  fseek(f, 0, SEEK_END);
  n = ftell(f);
  fseek(f, 0, SEEK_SET);
  if (n < 0) { fclose(f); return NULL; }
  buf = (char *)malloc((size_t)n + 1);
  if (!buf) { fclose(f); return NULL; }
  if (fread(buf, 1, (size_t)n, f) != (size_t)n) { free(buf); fclose(f); return NULL; }
  fclose(f);
  buf[n] = '\0';
  *len = (size_t)n;
  return buf;
}

static int lnc_writeall(const char *path, const char *data, size_t len) {
  FILE *f = fopen(path, "wb");
  if (!f) return 0;
  if (fwrite(data, 1, len, f) != len) { fclose(f); return 0; }
  return fclose(f) == 0;
}

static int lnc_mkdirs(const char *path) {
  char tmp[1024];
  size_t len = strlen(path), i;
  if (len >= sizeof(tmp)) return 0;
  memcpy(tmp, path, len + 1);
  for (i = 1; i < len; i++) {
    if (tmp[i] == '/') {
      tmp[i] = '\0';
      mkdir(tmp, 0700);
      tmp[i] = '/';
    }
  }
  mkdir(tmp, 0700);
  return 1;
}

/* A cache of executable modules must be private to the user: a directory
 * someone else can write to is a way to plant code in this process.  A
 * directory owned by the user but merely readable by others is tightened
 * to 0700 instead of refused. */
static int lnc_cache_private(const char *dir) {
  struct stat st;
  if (stat(dir, &st) != 0) return 1; /* absent: it will be created 0700 */
  if (!S_ISDIR(st.st_mode)) return 0;
  if (st.st_uid != geteuid()) return 0;
  if (st.st_mode & 0022) return 0; /* group/world writable: refuse */
  if (st.st_mode & 0077) chmod(dir, 0700);
  return 1;
}

static void lnc_shquote(char *dst, size_t cap, const char *s) {
  size_t n = 0;
  if (cap > 2) dst[n++] = '\'';
  for (; *s && n + 5 < cap; s++) {
    if (*s == '\'') { memcpy(dst + n, "'\\''", 4); n += 4; }
    else dst[n++] = *s;
  }
  if (n + 1 < cap) dst[n++] = '\'';
  dst[n] = '\0';
}

/* The reference's chunk id for messages: "=name"/"@file" prefixes are
 * stripped, anything else becomes [string "first line..."] truncated like
 * luaO_chunkid.  Used as the compiled chunk's chunk name. */
static void lnc_chunkid(char *dst, size_t cap, const char *src, size_t len, const char *name) {
  /* luaO_chunkid with LUA_IDSIZE 60: '=name' is the name, '@file' the path
   * (tail-kept), anything else a [string "..."] of the first line.  Mirrors
   * chunkid() in compiler/src/luanc/frontend/diagnostics.lua. */
  const char *source = name ? name : src;
  size_t srclen = name ? strlen(name) : len;
  size_t idsize = cap < 60 ? cap : 60;
  size_t n = 0;
  if (idsize > 16 && srclen > 0 && source[0] == '=') {
    source++; srclen--;
    n = srclen <= idsize - 1 ? srclen : idsize - 1;
    memcpy(dst, source, n);
  } else if (idsize > 16 && srclen > 0 && source[0] == '@') {
    source++; srclen--;
    if (srclen <= idsize - 1) { n = srclen; memcpy(dst, source, n); }
    else {
      size_t keep = idsize - 4;
      memcpy(dst, "...", 3);
      memcpy(dst + 3, source + srclen - keep, keep);
      n = 3 + keep;
    }
  } else {
    const char *nl = srclen ? (const char *)memchr(source, '\n', srclen) : NULL;
    size_t room = idsize > 15 ? idsize - 15 : 1;
    size_t t = nl ? (size_t)(nl - source) : srclen;
    int trunc = nl != NULL || t >= room;
    if (t > room) t = room;
    memcpy(dst, "[string \"", 9);
    memcpy(dst + 9, source, t);
    n = 9 + t;
    if (trunc) { memcpy(dst + n, "...", 3); n += 3; }
    memcpy(dst + n, "\"]", 2);
    n += 2;
  }
  dst[n < cap ? n : cap - 1] = '\0';
}
#else
void lnc_register_dump(lnc_state *S, const void *fn, const char *src, size_t len,
                       const char *chunkname, int local_id, int kind) {
  (void)S; (void)fn; (void)src; (void)len; (void)chunkname;
  (void)local_id; (void)kind;
}
int lnc_dump_function(lnc_state *S, lnc_closure *cl, int strip, lnc_value *out) {
  (void)S; (void)cl; (void)strip; (void)out;
  return 0;
}
#endif

#ifdef LNC_DYNAMIC
/* Phase timing for the Native Dynamic loader, enabled by LUANC_DYNPROFILE
 * (a file that receives one line per phase).  Wall time: a miss waits for
 * the compiler subprocess, so CPU time would hide most of the cost. */
static double lnc_now_us(void) {
  struct timespec ts;
  if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) return 0;
  return (double)ts.tv_sec * 1e6 + (double)ts.tv_nsec / 1e3;
}

static void lnc_dynstat(const char *phase, const char *key, double us, const char *extra) {
  const char *path = getenv("LUANC_DYNPROFILE");
  FILE *fp;
  if (!path || !*path) return;
  fp = fopen(path, "a");
  if (!fp) return;
  fprintf(fp, "dyn phase=%s us=%.0f key=%s%s%s\n", phase, us, key,
          extra && *extra ? " " : "", extra ? extra : "");
  fclose(fp);
}
#endif

/* ------------------------------------------------------------------ */
/* Direct x86-64 Native Dynamic backend                                */
/* ------------------------------------------------------------------ */
#ifdef LNC_JIT
#include <sys/mman.h>
#include <errno.h>

typedef struct lnc_jitfndesc {
  const char *source;
  int64_t linedefined;
  int64_t nparams;
  int64_t isvararg;
  int64_t nslots;
  const char *const *upnames;
  const char *const *localnames;
  void *prog;
  int64_t lastlinedefined;
} lnc_jitfndesc;

/* Simple pointer-ABI wrappers called by generated machine code.  The
 * generated code never relies on struct layout: it only passes values as
 * lnc_value* and through these helpers. */
static void lnc_jit_initregs(lnc_value *r, int n) { lnc_initregs(r, n); }
static void lnc_jit_setparams(lnc_value *r, int np, lnc_value *args, int nargs) {
  lnc_setparams(r, np, args, nargs);
}
static lnc_value *lnc_jit_stack_alloc(lnc_state *S, int n) { return lnc_stack_alloc(S, n); }
static void lnc_jit_pushframe(lnc_state *S, lnc_frame *fr, lnc_value *r, int n,
                              lnc_upval **cells, int ncells) {
  lnc_pushframe(S, fr, r, n, cells, ncells);
}
static void lnc_jit_popframe(lnc_state *S, lnc_frame *fr) { lnc_popframe(S, fr); }
static void lnc_jit_setframecl(lnc_frame *fr, lnc_closure *cl) { fr->cl = cl; }
static void lnc_jit_setenv(lnc_state *S, lnc_value *dst) { *dst = lnc_tablev(S->globals); }
static void lnc_jit_entry_hook(lnc_state *S) {
  if (S->hooktail) S->hooktail = 0;
  else if (S->hookmask) lnc_hook_call(S);
}
static void lnc_jit_hook_count(lnc_state *S) { if (S->hookmask) lnc_hook_count(S); }
static void lnc_jit_setwhere(lnc_state *S, const char *where, int line) {
  S->where = where;
  S->varinfo = NULL;
  if (S->hookmask) lnc_hook_line(S, line);
}
static void lnc_jit_varinfo(lnc_state *S, const char *v) { S->varinfo = v; }
static void lnc_jit_zerocells(void *cells, int n) {
  memset(cells, 0, (size_t)(n > 0 ? n : 0) * sizeof(void *));
}
static void lnc_jit_move(lnc_value *dst, lnc_value *src) { *dst = *src; }
static void lnc_jit_loadstr(lnc_state *S, lnc_value *dst, const char *data, int len) {
  *dst = lnc_newstr(S, data, (size_t)(len > 0 ? len : 0));
}
static void lnc_jit_loadint(lnc_value *dst, int64_t i) { *dst = lnc_intv(i); }
static void lnc_jit_loadnumbits(lnc_value *dst, uint64_t bits) {
  double d;
  memcpy(&d, &bits, sizeof d);
  *dst = lnc_numv(d);
}
static void lnc_jit_loadbool(lnc_value *dst, int b) { *dst = lnc_boolv(b); }
static void lnc_jit_loadnil(lnc_value *dst) { *dst = lnc_nilv(); }
static void lnc_jit_newtable(lnc_state *S, lnc_value *dst) { *dst = lnc_newtable(S); }
static void lnc_jit_gettable(lnc_state *S, lnc_value *dst, lnc_value *t, lnc_value *k) {
  *dst = lnc_gettable(S, *t, *k);
}
static void lnc_jit_settable(lnc_state *S, lnc_value *t, lnc_value *k, lnc_value *v) {
  lnc_settable(S, *t, *k, *v);
}
static void lnc_jit_getfield(lnc_state *S, lnc_value *dst, lnc_value *t,
                             const char *key, int len) {
  lnc_value k = lnc_newstr(S, key, (size_t)(len > 0 ? len : 0));
  lnc_pushroot(S, k);
  *dst = lnc_getfield(S, *t, k);
  lnc_poproot(S);
}
static void lnc_jit_setfield(lnc_state *S, lnc_value *t, const char *key, int len,
                             lnc_value *v) {
  lnc_value k = lnc_newstr(S, key, (size_t)(len > 0 ? len : 0));
  lnc_pushroot(S, k);
  lnc_setfield(S, *t, k, *v);
  lnc_poproot(S);
}
static void lnc_jit_getupval(lnc_closure *cl, lnc_value *dst, int idx) {
  *dst = cl->upvals[idx]->v;
}
static void lnc_jit_setupval(lnc_closure *cl, int idx, lnc_value *src) {
  cl->upvals[idx]->v = *src;
}
static void lnc_jit_newcell(lnc_state *S, lnc_upval **slot, lnc_value *src) {
  *slot = lnc_newupval(S, src ? *src : lnc_nilv());
}
static void lnc_jit_getcell(lnc_value *dst, lnc_upval **slot) {
  *dst = (*slot)->v;
}
static void lnc_jit_setcell(lnc_upval **slot, lnc_value *src) { (*slot)->v = *src; }
static void lnc_jit_clearcell(lnc_upval **slot) { *slot = NULL; }
static void lnc_jit_clink_cell(lnc_value *dst, int idx, lnc_upval **slot) {
  lnc_closure *c = (lnc_closure *)dst->u.gc;
  c->upvals[idx] = slot ? *slot : NULL;
}
static void lnc_jit_clink_up(lnc_value *dst, int idx, lnc_closure *parent, int pidx) {
  lnc_closure *c = (lnc_closure *)dst->u.gc;
  c->upvals[idx] = parent->upvals[pidx];
}
static void lnc_jit_newclosure(lnc_state *S, lnc_value *dst, void *fnptr, int nup,
                               const lnc_jitfndesc *d) {
  lnc_value v = lnc_newclosure(S, (lnc_luafn)fnptr, nup);
  lnc_closure *c = (lnc_closure *)v.u.gc;
  lnc_dynmod *p = (lnc_dynmod *)d->prog;
  c->source = d->source;
  c->linedefined = (int)d->linedefined;
  c->nparams = (int)d->nparams;
  c->isvararg = (int)d->isvararg;
  c->nslots = (int)d->nslots;
  c->upnames = d->upnames;
  c->localnames = d->localnames;
  if (p && p->kind == 2) p->jit_closures++;
  *dst = v;
}
static void lnc_jit_add(lnc_state *S, lnc_value *dst, lnc_value *a, lnc_value *b) {
  *dst = lnc_add(S, *a, *b);
}
static void lnc_jit_sub(lnc_state *S, lnc_value *dst, lnc_value *a, lnc_value *b) {
  *dst = lnc_sub(S, *a, *b);
}
static void lnc_jit_mul(lnc_state *S, lnc_value *dst, lnc_value *a, lnc_value *b) {
  *dst = lnc_mul(S, *a, *b);
}
static void lnc_jit_div(lnc_state *S, lnc_value *dst, lnc_value *a, lnc_value *b) {
  *dst = lnc_div(S, *a, *b);
}
static void lnc_jit_idiv(lnc_state *S, lnc_value *dst, lnc_value *a, lnc_value *b) {
  *dst = lnc_idiv(S, *a, *b);
}
static void lnc_jit_mod(lnc_state *S, lnc_value *dst, lnc_value *a, lnc_value *b) {
  *dst = lnc_mod(S, *a, *b);
}
static void lnc_jit_pow(lnc_state *S, lnc_value *dst, lnc_value *a, lnc_value *b) {
  *dst = lnc_pow(S, *a, *b);
}
static void lnc_jit_band(lnc_state *S, lnc_value *dst, lnc_value *a, lnc_value *b) {
  *dst = lnc_band(S, *a, *b);
}
static void lnc_jit_bor(lnc_state *S, lnc_value *dst, lnc_value *a, lnc_value *b) {
  *dst = lnc_bor(S, *a, *b);
}
static void lnc_jit_bxor(lnc_state *S, lnc_value *dst, lnc_value *a, lnc_value *b) {
  *dst = lnc_bxor(S, *a, *b);
}
static void lnc_jit_shl(lnc_state *S, lnc_value *dst, lnc_value *a, lnc_value *b) {
  *dst = lnc_shl(S, *a, *b);
}
static void lnc_jit_shr(lnc_state *S, lnc_value *dst, lnc_value *a, lnc_value *b) {
  *dst = lnc_shr(S, *a, *b);
}
static void lnc_jit_unm(lnc_state *S, lnc_value *dst, lnc_value *a) {
  *dst = lnc_unm(S, *a);
}
static void lnc_jit_bnot(lnc_state *S, lnc_value *dst, lnc_value *a) {
  *dst = lnc_bnot(S, *a);
}
static void lnc_jit_lnot(lnc_value *dst, lnc_value *a) {
  *dst = lnc_boolv(!lnc_truthy(*a));
}
static void lnc_jit_len(lnc_state *S, lnc_value *dst, lnc_value *a) {
  *dst = lnc_len(S, *a);
}
static void lnc_jit_eq(lnc_state *S, lnc_value *dst, lnc_value *a, lnc_value *b) {
  *dst = lnc_boolv(lnc_equal(S, *a, *b));
}
static void lnc_jit_lt(lnc_state *S, lnc_value *dst, lnc_value *a, lnc_value *b) {
  *dst = lnc_boolv(lnc_lt(S, *a, *b));
}
static void lnc_jit_le(lnc_state *S, lnc_value *dst, lnc_value *a, lnc_value *b) {
  *dst = lnc_boolv(lnc_le(S, *a, *b));
}
static void lnc_jit_concat(lnc_state *S, lnc_value *dst, lnc_value *a, lnc_value *b) {
  *dst = lnc_concat(S, *a, *b);
}
static int lnc_jit_truthy(lnc_value *a) { return lnc_truthy(*a); }
static int lnc_jit_call(lnc_state *S, lnc_value *base, int nargs, int nres) {
  return lnc_call(S, base, nargs, nres);
}
static void lnc_jit_setcallname(lnc_state *S, const char *name, const char *what, int tail) {
  S->callname = name;
  S->callwhat = what;
  S->calltail = tail;
}
static void lnc_jit_tailcall(lnc_state *S, lnc_frame *fr, lnc_value *base, int nargs) {
  if (S->hookmask) { lnc_hook_tail(S); S->hooktail = 1; }
  S->tailwhere = S->where;
  lnc_tailcall(S, base, nargs);
  S->tailframe = *fr;
  S->tailframe_valid = 1;
  lnc_popframe(S, fr);
}
static int lnc_jit_ret(lnc_state *S, lnc_frame *fr, lnc_value *out, int outcap,
                       lnc_value *vals, int n) {
  if (S->hookmask) lnc_hook_return(S);
  lnc_popframe(S, fr);
  return lnc_return(out, outcap, vals, n);
}
static int lnc_jit_vararg(lnc_value *args, int nargs, int np, lnc_value *dst, int n, int cap) {
  return lnc_vararg(NULL, args, nargs, np, dst, n, cap);
}
static int lnc_jit_forprep(lnc_state *S, lnc_value *base) { return lnc_forprep(S, base); }
static int lnc_jit_fornext(lnc_state *S, lnc_value *base) { return lnc_fornext(S, base); }
static void lnc_jit_setlist(lnc_state *S, lnc_value *t, int start, lnc_value *base, int n) {
  lnc_setlist(S, *t, start, base, n);
}
static void lnc_jit_tbc(lnc_state *S, lnc_frame *fr, int slot, int iscell) {
  lnc_tbc_register(S, fr, slot, iscell);
}
static void lnc_jit_close_to(lnc_state *S, lnc_frame *fr, int level) {
  lnc_close_to(S, fr, level);
}
static void lnc_jit_scrub(lnc_value *r, int base, int count) {
  int i;
  for (i = 0; i < count; i++) r[base + i] = lnc_nilv();
}

static void *const lnc_jit_helpers[] = {
  (void *)lnc_jit_initregs, (void *)lnc_jit_setparams, (void *)lnc_jit_stack_alloc,
  (void *)lnc_jit_pushframe, (void *)lnc_jit_popframe, (void *)lnc_jit_setframecl,
  (void *)lnc_jit_setenv, (void *)lnc_jit_entry_hook, (void *)lnc_jit_hook_count,
  (void *)lnc_jit_setwhere, (void *)lnc_jit_varinfo, (void *)lnc_jit_zerocells,
  (void *)lnc_jit_move, (void *)lnc_jit_loadstr, (void *)lnc_jit_loadint,
  (void *)lnc_jit_loadnumbits, (void *)lnc_jit_loadbool, (void *)lnc_jit_loadnil,
  (void *)lnc_jit_newtable, (void *)lnc_jit_gettable, (void *)lnc_jit_settable,
  (void *)lnc_jit_getfield, (void *)lnc_jit_setfield, (void *)lnc_jit_getupval,
  (void *)lnc_jit_setupval, (void *)lnc_jit_newcell, (void *)lnc_jit_getcell,
  (void *)lnc_jit_setcell, (void *)lnc_jit_clearcell, (void *)lnc_jit_clink_cell,
  (void *)lnc_jit_clink_up, (void *)lnc_jit_newclosure, (void *)lnc_jit_add,
  (void *)lnc_jit_sub, (void *)lnc_jit_mul, (void *)lnc_jit_div,
  (void *)lnc_jit_idiv, (void *)lnc_jit_mod, (void *)lnc_jit_pow,
  (void *)lnc_jit_band, (void *)lnc_jit_bor, (void *)lnc_jit_bxor,
  (void *)lnc_jit_shl, (void *)lnc_jit_shr, (void *)lnc_jit_unm,
  (void *)lnc_jit_bnot, (void *)lnc_jit_lnot, (void *)lnc_jit_len,
  (void *)lnc_jit_eq, (void *)lnc_jit_lt, (void *)lnc_jit_le,
  (void *)lnc_jit_concat, (void *)lnc_jit_truthy, (void *)lnc_jit_call,
  (void *)lnc_jit_setcallname, (void *)lnc_jit_tailcall, (void *)lnc_jit_ret,
  (void *)lnc_jit_vararg, (void *)lnc_jit_forprep, (void *)lnc_jit_fornext,
  (void *)lnc_jit_setlist, (void *)lnc_jit_tbc, (void *)lnc_jit_close_to,
  (void *)lnc_jit_scrub
};
#define LNC_JIT_HELPER_COUNT (sizeof(lnc_jit_helpers) / sizeof(lnc_jit_helpers[0]))

static uint32_t lnc_jit_rd32(const unsigned char *p) {
  return (uint32_t)p[0] | ((uint32_t)p[1] << 8) |
         ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}
static uint64_t lnc_jit_rd64(const unsigned char *p) {
  return (uint64_t)lnc_jit_rd32(p) | ((uint64_t)lnc_jit_rd32(p + 4) << 32);
}

static lnc_dynmod *lnc_jit_find_prog(lnc_state *S, uint64_t key, int by_key) {
  lnc_dynmod *p;
  if (by_key) {
    lnc_jit_index *idx = lnc_jit_index_get(S, 0);
    if (idx) {
      for (p = idx->keyb[lnc_jit_hkey(key)]; p; p = p->hnext) {
        if (p->key == key) return p;
      }
      return NULL;
    }
  }
  for (p = (lnc_dynmod *)S->dynmods; p; p = p->next) {
    if (p->kind != 2) continue;
    if (by_key) { if (p->key == key) return p; }
  }
  return NULL;
}

static lnc_jitfn *lnc_jitfn_find(lnc_jit_index *idx, const void *addr) {
  lnc_jitfn *e;
  for (e = idx->codeb[lnc_jit_hptr(addr)]; e; e = e->hnext) {
    if (e->addr == addr) return e;
  }
  return NULL;
}

int lnc_jit_fn_lastline(lnc_state *S, const void *lfn) {
  lnc_jit_index *idx = lnc_jit_index_get(S, 0);
  if (idx) {
    lnc_jitfn *e = lnc_jitfn_find(idx, lfn);
    if (e) return e->lastline;
  }
  return -1;
}

static void lnc_jitfn_add(lnc_jit_index *idx, lnc_dynmod *prog, const void *addr,
                          const char *chunkname, int lid, int kind, int lastline) {
  lnc_jitfn *e = (lnc_jitfn *)calloc(1, sizeof *e);
  uint32_t b;
  if (!e) return;
  e->addr = addr;
  e->prog = prog;
  e->chunkname = chunkname;
  e->local_id = lid;
  e->kind = kind;
  e->lastline = lastline;
  b = lnc_jit_hptr(addr);
  e->hnext = idx->codeb[b];
  idx->codeb[b] = e;
  e->pnext = prog->jit_fns;
  prog->jit_fns = e;
}

static void lnc_jit_unlink_free(lnc_state *S, lnc_dynmod *prog) {
  lnc_jit_index *idx = lnc_jit_index_get(S, 0);
  if (idx) {
    lnc_dynmod **pp = &idx->keyb[lnc_jit_hkey(prog->key)];
    while (*pp) {
      if (*pp == prog) { *pp = prog->hnext; break; }
      pp = &(*pp)->hnext;
    }
    while (prog->jit_fns) {
      lnc_jitfn *e = prog->jit_fns;
      lnc_jitfn **ep;
      prog->jit_fns = e->pnext;
      ep = &idx->codeb[lnc_jit_hptr(e->addr)];
      while (*ep) {
        if (*ep == e) { *ep = e->hnext; break; }
        ep = &(*ep)->hnext;
      }
      free(e);
    }
  } else {
    while (prog->jit_fns) {
      lnc_jitfn *e = prog->jit_fns;
      prog->jit_fns = e->pnext;
      free(e);
    }
  }
  lnc_dynmod_remove(S, prog);
  if (prog->jit_mem && prog->jit_mapsize)
    munmap(prog->jit_mem, prog->jit_mapsize);
  free(prog);
}

static void lnc_jit_release_luafn(lnc_state *S, lnc_luafn fn) {
  lnc_dynmod *p = NULL;
  lnc_jit_index *idx = lnc_jit_index_get(S, 0);
  if (idx) {
    lnc_jitfn *e = lnc_jitfn_find(idx, (const void *)fn);
    if (!e) return;
    p = e->prog;
  } else {
    uintptr_t addr = (uintptr_t)fn;
    for (p = (lnc_dynmod *)S->dynmods; p; p = p->next) {
      uintptr_t base, end;
      if (p->kind != 2 || !p->jit_code) continue;
      base = (uintptr_t)p->jit_code;
      end = base + p->jit_codesize;
      if (addr >= base && addr < end) break;
    }
    if (!p) return;
  }
  if (p->jit_closures > 0) p->jit_closures--;
  if (p->jit_closures == 0) lnc_jit_unlink_free(S, p);
}

static void lnc_jit_closestate(lnc_state *S) {
  lnc_dynmod *head = (lnc_dynmod *)S->dynmods;
  lnc_jit_index *idx = (head && head->kind == 6) ? (lnc_jit_index *)head->jit_mem : NULL;
  lnc_dynmod **pp = (lnc_dynmod **)&S->dynmods;
  while (*pp) {
    lnc_dynmod *p = *pp;
    if (p->kind == 2) {
      *pp = p->next;
      while (p->jit_fns) {
        lnc_jitfn *e = p->jit_fns;
        p->jit_fns = e->pnext;
        free(e);
      }
      if (p->jit_mem && p->jit_mapsize) munmap(p->jit_mem, p->jit_mapsize);
      free(p);
    } else if (p->kind == 4) {
      *pp = p->next;
      free(p->jit_mem);
      free(p);
    } else if (p->kind == 5) {
      *pp = p->next;
      free(p);
    } else {
      pp = &p->next;
    }
  }
  if (idx) free(idx);
  if (head && head->kind == 6) {
    lnc_dynmod *next = head->next;
    if (next) next->prev = NULL;
    S->dynmods = next;
    free(head);
  }
}

static lnc_dynmod *lnc_jit_install(lnc_state *S, const unsigned char *blob, size_t len,
                                   uint64_t key, char *errbuf, size_t errcap) {
  uint32_t version, code_size, data_size, nfixups, helper_count, entry_code, entry_desc;
  uint32_t entry_mode, entry_nup, nfuncs, ftab_off, source_off, source_len, source_kind;
  size_t header = 64, total, maplen, i;
  unsigned char *mem;
  lnc_dynmod *prog;
  long pagesz;

  if (len < header || memcmp(blob, "LNCJIT1\0", 8) != 0) {
    snprintf(errbuf, errcap, "invalid native program header");
    return NULL;
  }
  version = lnc_jit_rd32(blob + 8);
  code_size = lnc_jit_rd32(blob + 12);
  data_size = lnc_jit_rd32(blob + 16);
  nfixups = lnc_jit_rd32(blob + 20);
  helper_count = lnc_jit_rd32(blob + 24);
  entry_code = lnc_jit_rd32(blob + 28);
  entry_desc = lnc_jit_rd32(blob + 32);
  entry_mode = lnc_jit_rd32(blob + 36);
  entry_nup = lnc_jit_rd32(blob + 40);
  nfuncs = lnc_jit_rd32(blob + 44);
  ftab_off = lnc_jit_rd32(blob + 48);
  source_off = lnc_jit_rd32(blob + 52);
  source_len = lnc_jit_rd32(blob + 56);
  source_kind = lnc_jit_rd32(blob + 60);
  if (version != 3 || helper_count != (uint32_t)LNC_JIT_HELPER_COUNT) {
    snprintf(errbuf, errcap, "unsupported native program version");
    return NULL;
  }
  if ((code_size & 7u) != 0 || data_size < helper_count * 8) {
    snprintf(errbuf, errcap, "malformed native program layout");
    return NULL;
  }
  if (entry_mode > 1 || entry_code >= code_size ||
      (uint64_t)entry_desc + 72 > data_size ||
      entry_nup > 255 ||
      (uint64_t)ftab_off + (uint64_t)nfuncs * 16 > data_size ||
      (source_len > 0 && (uint64_t)source_off + source_len > data_size)
#if defined(__aarch64__)
      || (entry_code & 3u) != 0
#endif
      ) {
    snprintf(errbuf, errcap, "malformed native program metadata");
    return NULL;
  }
  if ((size_t)len < header + (size_t)code_size + (size_t)data_size ||
      (size_t)len - header - code_size - data_size < (size_t)nfixups * 16) {
    snprintf(errbuf, errcap, "truncated native program");
    return NULL;
  }
  total = (size_t)code_size + (size_t)data_size;
  pagesz = sysconf(_SC_PAGESIZE);
  if (pagesz <= 0) pagesz = 4096;
  maplen = (total + (size_t)pagesz - 1) / (size_t)pagesz * (size_t)pagesz;
  mem = (unsigned char *)mmap(NULL, maplen, PROT_READ | PROT_WRITE,
                              MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
  if (mem == MAP_FAILED) {
    snprintf(errbuf, errcap, "cannot allocate executable memory");
    return NULL;
  }
  memcpy(mem, blob + header, code_size);
  memcpy(mem + code_size, blob + header + code_size, data_size);
  prog = (lnc_dynmod *)calloc(1, sizeof *prog);
  if (!prog) {
    munmap(mem, maplen);
    snprintf(errbuf, errcap, "out of memory");
    return NULL;
  }
  prog->kind = 2;
  prog->key = key;
  prog->jit_mem = mem;
  prog->jit_mapsize = maplen;
  prog->jit_code = mem;
  prog->jit_codesize = code_size;
  prog->jit_data = mem + code_size;
  prog->jit_entry_code = entry_code;
  prog->jit_entry_desc = entry_desc;
  prog->jit_closures = 0;
  prog->jit_entry_mode = (int)entry_mode;
  prog->jit_entry_nup = (int)entry_nup;
  prog->jit_source = source_len ? (prog->jit_data + source_off) : NULL;
  prog->jit_source_len = source_len;
  prog->jit_source_kind = (int)source_kind;
  /* Fill the helper pointer slots at the start of the data area. */
  for (i = 0; i < LNC_JIT_HELPER_COUNT; i++) {
    uint64_t v = (uint64_t)(uintptr_t)lnc_jit_helpers[i];
    unsigned char *slot = prog->jit_data + i * 8;
    memcpy(slot, &v, 8);
  }
  /* Apply absolute pointer fixups. */
  {
    const unsigned char *fx = blob + header + code_size + data_size;
    for (i = 0; i < nfixups; i++, fx += 16) {
      uint32_t kind = lnc_jit_rd32(fx);
      uint32_t off = lnc_jit_rd32(fx + 4);
      uint64_t arg = lnc_jit_rd64(fx + 8);
      uint64_t v;
      if ((uint64_t)off + 8 > data_size) {
        munmap(mem, maplen);
        free(prog);
        snprintf(errbuf, errcap, "malformed native program fixup");
        return NULL;
      }
      if (kind == 0) {
        if (arg > data_size) {
          munmap(mem, maplen);
          free(prog);
          snprintf(errbuf, errcap, "malformed native program fixup");
          return NULL;
        }
        v = (uint64_t)(uintptr_t)(prog->jit_data + arg);
      } else if (kind == 1) {
        if (arg >= code_size) {
          munmap(mem, maplen);
          free(prog);
          snprintf(errbuf, errcap, "malformed native program fixup");
          return NULL;
        }
        v = (uint64_t)(uintptr_t)(prog->jit_code + arg);
      } else if (kind == 2) {
        v = (uint64_t)(uintptr_t)prog;
      } else {
        munmap(mem, maplen);
        free(prog);
        snprintf(errbuf, errcap, "unknown native program fixup");
        return NULL;
      }
      memcpy(prog->jit_data + off, &v, 8);
    }
  }
  if (mprotect(mem, maplen, PROT_READ | PROT_EXEC) != 0) {
    munmap(mem, maplen);
    free(prog);
    snprintf(errbuf, errcap, "cannot make native code executable");
    return NULL;
  }
#if defined(__aarch64__) && (defined(__GNUC__) || defined(__clang__))
  __builtin___clear_cache((char *)mem, (char *)mem + code_size);
#endif
  lnc_dynmod_add(S, prog);
  /* Index the program by content key and each function's code address for
   * closure release and string.dump metadata (no linear scans per load or
   * per collected closure). */
  {
    lnc_jit_index *idx = lnc_jit_index_get(S, 1);
    if (idx) {
      uint32_t kb = lnc_jit_hkey(key);
      prog->hnext = idx->keyb[kb];
      idx->keyb[kb] = prog;
      if (nfuncs > 0) {
        const unsigned char *ft = prog->jit_data + ftab_off;
        for (i = 0; i < nfuncs; i++) {
          const unsigned char *e = ft + i * 16;
          uint32_t co = lnc_jit_rd32(e);
          uint32_t doff = lnc_jit_rd32(e + 4);
          uint32_t lid = lnc_jit_rd32(e + 8);
          if (co < code_size && (uint64_t)doff + 72 <= data_size
#if defined(__aarch64__)
              && (co & 3u) == 0
#endif
              ) {
            const lnc_jitfndesc *d = (const lnc_jitfndesc *)(prog->jit_data + doff);
            lnc_jitfn_add(idx, prog, prog->jit_code + co,
              d->source, (int)lid, (int)source_kind, (int)d->lastlinedefined);
          }
        }
      }
      if (entry_code < code_size && !lnc_jitfn_find(idx, prog->jit_code + entry_code)) {
        const lnc_jitfndesc *d = (const lnc_jitfndesc *)(prog->jit_data + entry_desc);
        lnc_jitfn_add(idx, prog, prog->jit_code + entry_code,
          d->source, 0, (int)source_kind, (int)d->lastlinedefined);
      }
    }
  }
  return prog;
}

static lnc_value lnc_jit_open_prog(lnc_state *S, lnc_dynmod *prog, lnc_value env) {
  const lnc_jitfndesc *d = (const lnc_jitfndesc *)(prog->jit_data + prog->jit_entry_desc);
  lnc_value base[2];
  int nup = prog->jit_entry_mode == 1 ? prog->jit_entry_nup : 0;
  lnc_value v;
  lnc_closure *c;
  /* Reserve the closure credit before lnc_newclosure: allocating the
   * closure can trigger the GC, which may sweep the last dead closure of
   * this same program (when a cached program is reopened) and release its
   * executable mapping.  The program must stay alive until the new closure
   * is linked to it. */
  prog->jit_closures++;
  v = lnc_newclosure(S, (lnc_luafn)(prog->jit_code + prog->jit_entry_code), nup);
  c = (lnc_closure *)v.u.gc;
  c->source = d->source;
  c->linedefined = (int)d->linedefined;
  c->nparams = (int)d->nparams;
  c->isvararg = (int)d->isvararg;
  c->nslots = (int)d->nslots;
  c->upnames = d->upnames;
  c->localnames = d->localnames;
  if (prog->jit_entry_mode == 1) {
    int i;
    lnc_value first = env;
    lnc_pushroot(S, v);
    for (i = 0; i < nup; i++) c->upvals[i] = lnc_newupval(S, lnc_nilv());
    if (nup > 0 && c->upvals[0]) c->upvals[0]->v = first;
    lnc_poproot(S);
    return v;
  }
  base[0] = v;
  base[1] = env;
  lnc_call(S, base, 1, 1);
  return base[0];
}

/* Install a compiled JIT blob and open its entry closure on `env`.
 * A program already installed for the same content key is reused. */
static lnc_value lnc_jit_load_blob(lnc_state *S, const unsigned char *blob, size_t len,
                                   uint64_t key, lnc_value env, lnc_value *err) {
  char errbuf[256];
  lnc_dynmod *prog = lnc_jit_find_prog(S, key, 1);
  lnc_value result;
  if (!prog) {
    prog = lnc_jit_install(S, blob, len, key, errbuf, sizeof errbuf);
    if (!prog) { *err = lnc_newstr_c(S, errbuf); return lnc_nilv(); }
  }
  result = lnc_jit_open_prog(S, prog, env);
  if (result.tag != LNC_TFUNC) {
    *err = lnc_newstr_c(S, "the native module did not produce a function");
    return lnc_nilv();
  }
  return result;
}

#include <dirent.h>

static int lnc_jit_file_exists(const char *p) {
  FILE *f = fopen(p, "rb");
  if (f) { fclose(f); return 1; }
  return 0;
}

static int lnc_jit_cmpstr(const void *a, const void *b) {
  return strcmp(*(const char *const *)a, *(const char *const *)b);
}

typedef struct {
  uint32_t h[8];
  uint64_t bits;
  unsigned char block[64];
  size_t used;
} lnc_sha256;

static uint32_t lnc_sha_rotr(uint32_t x, unsigned n) {
  return (x >> n) | (x << (32u - n));
}

static void lnc_sha256_block(lnc_sha256 *c, const unsigned char *p) {
  static const uint32_t k[64] = {
    0x428a2f98u,0x71374491u,0xb5c0fbcfu,0xe9b5dba5u,0x3956c25bu,0x59f111f1u,0x923f82a4u,0xab1c5ed5u,
    0xd807aa98u,0x12835b01u,0x243185beu,0x550c7dc3u,0x72be5d74u,0x80deb1feu,0x9bdc06a7u,0xc19bf174u,
    0xe49b69c1u,0xefbe4786u,0x0fc19dc6u,0x240ca1ccu,0x2de92c6fu,0x4a7484aau,0x5cb0a9dcu,0x76f988dau,
    0x983e5152u,0xa831c66du,0xb00327c8u,0xbf597fc7u,0xc6e00bf3u,0xd5a79147u,0x06ca6351u,0x14292967u,
    0x27b70a85u,0x2e1b2138u,0x4d2c6dfcu,0x53380d13u,0x650a7354u,0x766a0abbu,0x81c2c92eu,0x92722c85u,
    0xa2bfe8a1u,0xa81a664bu,0xc24b8b70u,0xc76c51a3u,0xd192e819u,0xd6990624u,0xf40e3585u,0x106aa070u,
    0x19a4c116u,0x1e376c08u,0x2748774cu,0x34b0bcb5u,0x391c0cb3u,0x4ed8aa4au,0x5b9cca4fu,0x682e6ff3u,
    0x748f82eeu,0x78a5636fu,0x84c87814u,0x8cc70208u,0x90befffau,0xa4506cebu,0xbef9a3f7u,0xc67178f2u
  };
  uint32_t w[64], a,b,d,e,f,g,h,cc;
  unsigned i;
  for (i = 0; i < 16; i++) {
    w[i] = ((uint32_t)p[i*4] << 24) | ((uint32_t)p[i*4+1] << 16) |
           ((uint32_t)p[i*4+2] << 8) | (uint32_t)p[i*4+3];
  }
  for (; i < 64; i++) {
    uint32_t s0 = lnc_sha_rotr(w[i-15],7) ^ lnc_sha_rotr(w[i-15],18) ^ (w[i-15] >> 3);
    uint32_t s1 = lnc_sha_rotr(w[i-2],17) ^ lnc_sha_rotr(w[i-2],19) ^ (w[i-2] >> 10);
    w[i] = w[i-16] + s0 + w[i-7] + s1;
  }
  a=c->h[0]; b=c->h[1]; cc=c->h[2]; d=c->h[3];
  e=c->h[4]; f=c->h[5]; g=c->h[6]; h=c->h[7];
  for (i = 0; i < 64; i++) {
    uint32_t s1 = lnc_sha_rotr(e,6) ^ lnc_sha_rotr(e,11) ^ lnc_sha_rotr(e,25);
    uint32_t ch = (e & f) ^ (~e & g);
    uint32_t t1 = h + s1 + ch + k[i] + w[i];
    uint32_t s0 = lnc_sha_rotr(a,2) ^ lnc_sha_rotr(a,13) ^ lnc_sha_rotr(a,22);
    uint32_t maj = (a & b) ^ (a & cc) ^ (b & cc);
    uint32_t t2 = s0 + maj;
    h=g; g=f; f=e; e=d+t1; d=cc; cc=b; b=a; a=t1+t2;
  }
  c->h[0]+=a; c->h[1]+=b; c->h[2]+=cc; c->h[3]+=d;
  c->h[4]+=e; c->h[5]+=f; c->h[6]+=g; c->h[7]+=h;
}

static void lnc_sha256_init(lnc_sha256 *c) {
  static const uint32_t init[8] = {
    0x6a09e667u,0xbb67ae85u,0x3c6ef372u,0xa54ff53au,
    0x510e527fu,0x9b05688cu,0x1f83d9abu,0x5be0cd19u
  };
  memcpy(c->h, init, sizeof init);
  c->bits = 0;
  c->used = 0;
}

static void lnc_sha256_update(lnc_sha256 *c, const unsigned char *p, size_t n) {
  c->bits += (uint64_t)n * 8u;
  while (n) {
    size_t take = 64 - c->used;
    if (take > n) take = n;
    memcpy(c->block + c->used, p, take);
    c->used += take; p += take; n -= take;
    if (c->used == 64) { lnc_sha256_block(c, c->block); c->used = 0; }
  }
}

static void lnc_sha256_final(lnc_sha256 *c, unsigned char out[32]) {
  unsigned i;
  uint64_t bits = c->bits;
  c->block[c->used++] = 0x80;
  if (c->used > 56) {
    while (c->used < 64) c->block[c->used++] = 0;
    lnc_sha256_block(c, c->block); c->used = 0;
  }
  while (c->used < 56) c->block[c->used++] = 0;
  for (i = 0; i < 8; i++) c->block[63-i] = (unsigned char)(bits >> (i*8));
  lnc_sha256_block(c, c->block);
  for (i = 0; i < 8; i++) {
    out[i*4] = (unsigned char)(c->h[i] >> 24);
    out[i*4+1] = (unsigned char)(c->h[i] >> 16);
    out[i*4+2] = (unsigned char)(c->h[i] >> 8);
    out[i*4+3] = (unsigned char)c->h[i];
  }
}

static void lnc_jit_sha256_hex(const unsigned char digest[32], char out[65]) {
  static const char hex[] = "0123456789abcdef";
  unsigned i;
  for (i = 0; i < 32; i++) {
    out[i*2] = hex[digest[i] >> 4];
    out[i*2+1] = hex[digest[i] & 15];
  }
  out[64] = '\0';
}

static uint64_t lnc_jit_hash_tree(uint64_t h, const char *root) {
  DIR *d = opendir(root);
  struct dirent *de;
  char **names = NULL;
  int n = 0, cap = 0, i;
  if (!d) return h;
  while ((de = readdir(d)) != NULL) {
    if (strcmp(de->d_name, ".") == 0 || strcmp(de->d_name, "..") == 0) continue;
    if (n >= cap) {
      int nc = cap ? cap * 2 : 32;
      char **nn = (char **)realloc(names, (size_t)nc * sizeof(char *));
      if (!nn) break;
      names = nn; cap = nc;
    }
    names[n++] = strdup(de->d_name);
  }
  closedir(d);
  if (n > 1) qsort(names, (size_t)n, sizeof(char *), lnc_jit_cmpstr);
  for (i = 0; i < n; i++) {
    char path[2048];
    struct stat st;
    snprintf(path, sizeof path, "%s/%s", root, names[i]);
    if (stat(path, &st) == 0) {
      if (S_ISDIR(st.st_mode)) {
        h = lnc_hash64("d", 1, h);
        h = lnc_hash64(names[i], strlen(names[i]) + 1, h);
        h = lnc_jit_hash_tree(h, path);
      } else if (S_ISREG(st.st_mode)) {
        h = lnc_hash64("f", 1, h);
        h = lnc_hash64(names[i], strlen(names[i]) + 1, h);
        h = lnc_hash_file(h, path);
      }
    }
    free(names[i]);
  }
  free(names);
  return h;
}

static int lnc_jit_srcroot_check(const char *dir, char *out, size_t cap) {
  char probe[2048];
  int n;
  if (!dir || !*dir) return 0;
  n = snprintf(probe, sizeof probe, "%s/%s", dir, LNC_JIT_FASTLIB_REL);
  if (n < 0 || (size_t)n >= sizeof probe) return 0;
  if (!lnc_jit_file_exists(probe)) return 0;
  n = snprintf(out, cap, "%s", dir);
  if (n < 0 || (size_t)n >= cap) return 0;
  return 1;
}

static int lnc_jit_compiler_dir(const char *compiler, char *dir, size_t cap) {
  char tok[4096];
  const char *p = compiler;
  size_t n = 0;
  char *slash;
  while (*p && *p != ' ' && *p != '\t' && n + 1 < sizeof tok) tok[n++] = *p++;
  if (*p && *p != ' ' && *p != '\t') return 0;
  tok[n] = '\0';
  if (!tok[0]) return 0;
  if (!strchr(tok, '/')) {
    /* Search PATH for the command. */
    const char *path = getenv("PATH");
    while (path && *path) {
      const char *sep = strchr(path, ':');
      size_t len = sep ? (size_t)(sep - path) : strlen(path);
      char cand[8192];
      int written;
      if (len == 0) written = snprintf(cand, sizeof cand, "./%s", tok);
      else if (len > (size_t)INT_MAX) written = -1;
      else written = snprintf(cand, sizeof cand, "%.*s/%s", (int)len, path, tok);
      if (written >= 0 && (size_t)written < sizeof cand && lnc_jit_file_exists(cand)) {
        size_t candlen = (size_t)written;
        if (candlen >= sizeof tok) return 0;
        memcpy(tok, cand, candlen + 1);
        break;
      }
      if (!sep) break;
      path = sep + 1;
    }
  }
  slash = strrchr(tok, '/');
  if (!slash) return 0;
  if (slash == tok) { snprintf(dir, cap, "/"); return 1; }
  *slash = '\0';
  if (strlen(tok) >= cap) return 0;
  memcpy(dir, tok, strlen(tok) + 1);
  return 1;
}

static int lnc_jit_find_srcroot(const char *compiler, char *out, size_t cap) {
  const char *src = getenv("LUANC_SRC");
  const char *rt = getenv("LUANC_RUNTIME_DIR");
  char cand[2048], cdir[1024];
  if (src && *src) {
    if (lnc_jit_srcroot_check(src, out, cap)) return 1;
    snprintf(cand, sizeof cand, "%s/src", src);
    if (lnc_jit_srcroot_check(cand, out, cap)) return 1;
  }
  if (rt && *rt) {
    snprintf(cand, sizeof cand, "%s/../../../..", rt);
    if (lnc_jit_srcroot_check(cand, out, cap)) return 1;
    snprintf(cand, sizeof cand, "%s/../lib/src", rt);
    if (lnc_jit_srcroot_check(cand, out, cap)) return 1;
  }
  if (lnc_jit_compiler_dir(compiler, cdir, sizeof cdir)) {
    snprintf(cand, sizeof cand, "%s/../share/luanc/lib/src", cdir);
    if (lnc_jit_srcroot_check(cand, out, cap)) return 1;
    snprintf(cand, sizeof cand, "%s/../../share/luanc/lib/src", cdir);
    if (lnc_jit_srcroot_check(cand, out, cap)) return 1;
    snprintf(cand, sizeof cand, "%s/../compiler/src", cdir);
    if (lnc_jit_srcroot_check(cand, out, cap)) return 1;
  }
  if (lnc_jit_srcroot_check("compiler/src", out, cap)) return 1;
  return 0;
}

static int lnc_jit_prepare_fastdir(char *dir, size_t cap) {
  const char *xdg = getenv("XDG_CACHE_HOME");
  const char *home = getenv("HOME");
  if (xdg && *xdg) snprintf(dir, cap, "%s/luanc/fastlib", xdg);
  else if (home && *home) snprintf(dir, cap, "%s/.cache/luanc/fastlib", home);
  else snprintf(dir, cap, "/tmp/luanc-fastlib-%ld", (long)geteuid());
  if (!lnc_cache_private(dir)) return 0;
  lnc_mkdirs(dir);
  return lnc_cache_private(dir);
}

static int lnc_jit_build_fastlib(const char *compiler, const char *srcroot,
                                 const char *outpath, char *errbuf, size_t errcap) {
  char srcfile[2048], tmp[1400], errfile[1400];
  char qsrc[2100], qroot[2100], qout[1500], qerr[1500];
  char *cmd;
  size_t clen;
  int st;
  snprintf(srcfile, sizeof srcfile, "%s/%s", srcroot, LNC_JIT_FASTLIB_REL);
  snprintf(tmp, sizeof tmp, "%s.tmp-%ld", outpath, (long)getpid());
  snprintf(errfile, sizeof errfile, "%s.err-%ld", outpath, (long)getpid());
  lnc_shquote(qsrc, sizeof qsrc, srcfile);
  lnc_shquote(qroot, sizeof qroot, srcroot);
  lnc_shquote(qout, sizeof qout, tmp);
  lnc_shquote(qerr, sizeof qerr, errfile);
  clen = strlen(compiler) + strlen(qsrc) + strlen(qroot) + strlen(qout) + strlen(qerr) + 192;
  cmd = (char *)malloc(clen);
  if (!cmd) return 0;
  /* The compiler module is a large multi-unit translation unit; compiling
   * it under ASan/UBSan takes many minutes and exceeds CI budgets, while the
   * host runtime and every JIT blob remain sanitized.  Strip the sanitizer
   * flags from LUANC_CFLAGS only for this internal build. */
  snprintf(cmd, clen,
    "env -u LUANC_CFLAGS %s compile %s --root %s --aot=dynamic --emit=dynamic -O2 -o %s 2> %s",
    compiler, qsrc, qroot, qout, qerr);
  st = system(cmd);
  free(cmd);
  if (st != 0) {
    size_t elen = 0;
    char *em = lnc_readall(errfile, &elen);
    if (em) {
      while (elen > 0 && (em[elen - 1] == '\n' || em[elen - 1] == '\r')) elen--;
      snprintf(errbuf, errcap, "%.*s", (int)(elen < errcap - 1 ? elen : errcap - 1), em);
      free(em);
    } else snprintf(errbuf, errcap, "fastlib build failed (exit %d)", st);
    remove(tmp);
    remove(errfile);
    return 0;
  }
  remove(errfile);
  if (rename(tmp, outpath) != 0) { remove(tmp); return 0; }
  return 1;
}

static lnc_value lnc_jit_load_fastlib(lnc_state *S, const char *path, int *ok) {
  void *handle;
  const char *(*abi)(void);
  const char *(*rtsig)(void);
  void (*initfn)(lnc_state *);
  int (*openfn)(lnc_state *, lnc_value, lnc_value *);
  lnc_value result = lnc_nilv();
  lnc_dynmod *node;
  *ok = 0;
  handle = dlopen(path, RTLD_NOW | RTLD_LOCAL);
  if (!handle) return lnc_nilv();
  abi = (const char *(*)(void))dlsym(handle, "lnc_dynabi");
  if (!abi || strcmp(abi(), LNC_DYNABI) != 0) { dlclose(handle); return lnc_nilv(); }
  rtsig = (const char *(*)(void))dlsym(handle, "lnc_dynruntime");
  if (!rtsig || strcmp(rtsig(), LNC_RUNTIME_SIG) != 0) { dlclose(handle); return lnc_nilv(); }
  initfn = (void (*)(lnc_state *))dlsym(handle, "lnc_dyninit");
  if (initfn) initfn(S);
  openfn = (int (*)(lnc_state *, lnc_value, lnc_value *))dlsym(handle, "lnc_dynopen");
  if (!openfn) { dlclose(handle); return lnc_nilv(); }
  if (openfn(S, lnc_tablev(S->globals), &result) != 0 || result.tag != LNC_TFUNC) {
    dlclose(handle);
    return lnc_nilv();
  }
  node = (lnc_dynmod *)calloc(1, sizeof *node);
  if (node) {
    node->kind = 1;
    node->handle = handle;
    lnc_dynmod_add(S, node);
  }
  *ok = 1;
  return result;
}

static void lnc_jit_debug_msg(const char *msg);

/* An opt-in packaged fastlib is pinned by the generated host, not by the
 * adjacent manifest alone.  Package mode is enabled only when the build
 * embeds the manifest SHA-256; missing files or mismatched identity fail
 * closed and never fall through to the compiler/cache path. */
static int lnc_jit_manifest_field(const char *data, size_t len, const char *name,
                                  char *out, size_t cap) {
  size_t pos = 0, nlen = strlen(name);
  int found = 0;
  while (pos < len) {
    size_t end = pos, eq, vlen;
    while (end < len && data[end] != '\n') end++;
    if (end == pos) return 0;
    eq = pos;
    while (eq < end && data[eq] != '=') eq++;
    if (eq == end || eq - pos == 0) return 0;
    if (eq - pos == nlen && memcmp(data + pos, name, nlen) == 0) {
      if (found) return 0;
      vlen = end - eq - 1;
      if (vlen + 1 > cap) return 0;
      memcpy(out, data + eq + 1, vlen);
      out[vlen] = '\0';
      found = 1;
    }
    pos = end + (end < len ? 1 : 0);
  }
  return found;
}

static int lnc_jit_read_pinned_manifest(const char *path, char **data_out,
                                        size_t *len_out) {
  int fd, flags = O_RDONLY;
  struct stat st;
  char *data;
  size_t len, pos = 0;
  unsigned char extra;
  ssize_t got;
  lnc_sha256 sha;
  unsigned char digest[32];
  char hex[65];
#ifdef O_CLOEXEC
  flags |= O_CLOEXEC;
#endif
#ifdef O_NOFOLLOW
  flags |= O_NOFOLLOW;
#else
  lnc_jit_debug_msg("package mode requires O_NOFOLLOW support");
  return 0;
#endif
  if (!path || path[0] != '/') return 0;
  fd = open(path, flags);
  if (fd < 0) return 0;
  if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode) || st.st_size <= 0 ||
      (uint64_t)st.st_size > 16384u) {
    close(fd);
    lnc_jit_debug_msg("package manifest is not a bounded regular file");
    return 0;
  }
  len = (size_t)st.st_size;
  data = (char *)malloc(len + 1);
  if (!data) { close(fd); return 0; }
  while (pos < len) {
    got = read(fd, data + pos, len - pos);
    if (got < 0 && errno == EINTR) continue;
    if (got <= 0) { free(data); close(fd); return 0; }
    pos += (size_t)got;
  }
  do { got = read(fd, &extra, 1); } while (got < 0 && errno == EINTR);
  close(fd);
  if (got != 0 || memchr(data, '\0', len) != NULL) {
    free(data);
    lnc_jit_debug_msg("package manifest changed while reading or contains NUL");
    return 0;
  }
  data[len] = '\0';
  lnc_sha256_init(&sha);
  lnc_sha256_update(&sha, (const unsigned char *)data, len);
  lnc_sha256_final(&sha, digest);
  lnc_jit_sha256_hex(digest, hex);
  if (strcmp(hex, LNC_FASTLIB_PACKAGE_MANIFEST_SHA256) != 0) {
    free(data);
    lnc_jit_debug_msg("package manifest digest mismatch");
    return 0;
  }
  *data_out = data;
  *len_out = len;
  return 1;
}

static int lnc_jit_manifest_is_strict(const char *data, size_t len) {
  static const char *const keys[] = {
    "format", "artifact", "artifact_sha256", "cache_key", "abi", "runtime",
    "target", "source_sha256", "source_id", "compiler_sha256", "compiler_id",
    "cc_identity", "cflags", "frontend_sha256"
  };
  unsigned seen = 0;
  size_t pos = 0;
  unsigned lines = 0;
  if (len == 0 || data[len - 1] != '\n') return 0;
  while (pos < len) {
    size_t end = pos, eq, i;
    unsigned bit = 0;
    while (end < len && data[end] != '\n') end++;
    if (end == len || end == pos) return 0;
    eq = pos;
    while (eq < end && data[eq] != '=') eq++;
    if (eq == pos || eq == end) return 0;
    for (i = pos; i < eq; i++) if (data[i] == '\r' || data[i] == '\0') return 0;
    for (i = eq + 1; i < end; i++) if (data[i] == '\r' || data[i] == '\0') return 0;
    for (i = 0; i < sizeof keys / sizeof keys[0]; i++) {
      size_t n = strlen(keys[i]);
      if (eq - pos == n && memcmp(data + pos, keys[i], n) == 0) {
        bit = 1u << i;
        break;
      }
    }
    if (!bit || (seen & bit)) return 0;
    seen |= bit;
    lines++;
    pos = end + 1;
  }
  return lines == sizeof keys / sizeof keys[0] && seen == ((1u << lines) - 1u);
}

/* Read and hash artifact bytes from one no-follow fd, copying those exact
 * bytes to a sealed Linux memfd.  dlopen later uses only this immutable file,
 * never the mutable package pathname.  Package mode fails closed elsewhere. */
static int lnc_jit_package_snapshot_impl(const char *path, const char *expected_sha,
                                         int *snapshot_out) {
#if defined(__linux__) && defined(SYS_memfd_create) && defined(MFD_ALLOW_SEALING) && \
    defined(F_ADD_SEALS) && defined(F_GET_SEALS) && defined(F_SEAL_WRITE) && \
    defined(F_SEAL_GROW) && defined(F_SEAL_SHRINK) && defined(F_SEAL_SEAL) && defined(O_NOFOLLOW)
  int src = -1, snap = -1, flags = O_RDONLY | O_CLOEXEC | O_NOFOLLOW;
  struct stat st;
  uint64_t remain;
  lnc_sha256 sha;
  unsigned char digest[32], buf[65536];
  char hex[65];
  int seals;
  ssize_t n;
  size_t off;
  src = open(path, flags);
  if (src < 0 || fstat(src, &st) != 0 || !S_ISREG(st.st_mode) || st.st_size <= 0 ||
      (uint64_t)st.st_size > (512u * 1024u * 1024u)) {
    if (src >= 0) close(src);
    lnc_jit_debug_msg("package artifact is not a bounded regular file");
    return 0;
  }
  snap = (int)syscall(SYS_memfd_create, "luanc-fastlib", MFD_CLOEXEC | MFD_ALLOW_SEALING);
  if (snap < 0) { close(src); lnc_jit_debug_msg("sealed memfd unavailable"); return 0; }
  lnc_sha256_init(&sha);
  remain = (uint64_t)st.st_size;
  while (remain) {
    size_t want = remain < sizeof buf ? (size_t)remain : sizeof buf;
    do { n = read(src, buf, want); } while (n < 0 && errno == EINTR);
    if (n <= 0) goto fail;
    lnc_sha256_update(&sha, buf, (size_t)n);
    off = 0;
    while (off < (size_t)n) {
      ssize_t w = write(snap, buf + off, (size_t)n - off);
      if (w < 0 && errno == EINTR) continue;
      if (w <= 0) goto fail;
      off += (size_t)w;
    }
    remain -= (uint64_t)n;
  }
  do { n = read(src, buf, 1); } while (n < 0 && errno == EINTR);
  close(src); src = -1;
  if (n != 0) goto fail;
  lnc_sha256_final(&sha, digest);
  lnc_jit_sha256_hex(digest, hex);
  if (strcmp(hex, expected_sha) != 0) {
    lnc_jit_debug_msg("package artifact digest mismatch");
    goto fail;
  }
  if (fcntl(snap, F_ADD_SEALS, F_SEAL_WRITE | F_SEAL_GROW | F_SEAL_SHRINK | F_SEAL_SEAL) != 0) goto fail;
  seals = fcntl(snap, F_GET_SEALS);
  if (seals < 0 || (seals & (F_SEAL_WRITE | F_SEAL_GROW | F_SEAL_SHRINK | F_SEAL_SEAL)) !=
      (F_SEAL_WRITE | F_SEAL_GROW | F_SEAL_SHRINK | F_SEAL_SEAL)) goto fail;
  *snapshot_out = snap;
  return 1;
fail:
  if (src >= 0) close(src);
  if (snap >= 0) close(snap);
  lnc_jit_debug_msg("cannot create verified immutable package snapshot");
  return 0;
#else
  (void)path;
  (void)expected_sha;
  (void)snapshot_out;
  lnc_jit_debug_msg("package mode requires sealed Linux memfd support");
  return 0;
#endif
}

static int lnc_jit_package_snapshot(const char *path, const char *expected_sha,
                                    int *snapshot_out) {
  double started = lnc_now_us();
  int ok = lnc_jit_package_snapshot_impl(path, expected_sha, snapshot_out);
  lnc_dynstat("package_snapshot", "fastlib", lnc_now_us() - started,
              ok ? "sealed=1" : "sealed=0");
  return ok;
}

static int lnc_jit_verify_packaged_fastlib(const char *path, const char *manifest_path,
                                           int *snapshot_out) {
  double started = lnc_now_us();
  char artifact[512], artifact_sha[80], cache_key[80], source_sha[80];
  char compiler_sha[80], compiler_id[80], cc_identity[256], cflags[512], frontend_sha[80];
  char abi[128], runtime[256], target[64], format[80], source_id[80];
  char *manifest = NULL;
  size_t manifest_len = 0;
  const char *base;
  int ok;
  if (!lnc_jit_read_pinned_manifest(manifest_path, &manifest, &manifest_len)) return 0;
  if (!lnc_jit_manifest_is_strict(manifest, manifest_len)) {
    free(manifest);
    lnc_jit_debug_msg("package manifest has malformed, duplicate or unknown fields");
    return 0;
  }
  ok = lnc_jit_manifest_field(manifest, manifest_len, "format", format, sizeof format) &&
       lnc_jit_manifest_field(manifest, manifest_len, "artifact", artifact, sizeof artifact) &&
       lnc_jit_manifest_field(manifest, manifest_len, "artifact_sha256", artifact_sha, sizeof artifact_sha) &&
       lnc_jit_manifest_field(manifest, manifest_len, "cache_key", cache_key, sizeof cache_key) &&
       lnc_jit_manifest_field(manifest, manifest_len, "abi", abi, sizeof abi) &&
       lnc_jit_manifest_field(manifest, manifest_len, "runtime", runtime, sizeof runtime) &&
       lnc_jit_manifest_field(manifest, manifest_len, "target", target, sizeof target) &&
       lnc_jit_manifest_field(manifest, manifest_len, "source_sha256", source_sha, sizeof source_sha) &&
       lnc_jit_manifest_field(manifest, manifest_len, "source_id", source_id, sizeof source_id) &&
       lnc_jit_manifest_field(manifest, manifest_len, "compiler_sha256", compiler_sha, sizeof compiler_sha) &&
       lnc_jit_manifest_field(manifest, manifest_len, "compiler_id", compiler_id, sizeof compiler_id) &&
       lnc_jit_manifest_field(manifest, manifest_len, "cc_identity", cc_identity, sizeof cc_identity) &&
       lnc_jit_manifest_field(manifest, manifest_len, "cflags", cflags, sizeof cflags) &&
       lnc_jit_manifest_field(manifest, manifest_len, "frontend_sha256", frontend_sha, sizeof frontend_sha);
  free(manifest);
  if (!ok) { lnc_jit_debug_msg("package manifest fields exceed limits"); return 0; }
  base = strrchr(path, '/');
  base = base ? base + 1 : path;
  if (strcmp(format, "LUANC-FASTLIB-PACKAGE-1") != 0 || strcmp(artifact, base) != 0 ||
      strcmp(cache_key, LNC_FASTLIB_PACKAGE_CACHE_KEY) != 0 ||
      strcmp(abi, LNC_DYNABI) != 0 || strcmp(runtime, LNC_RUNTIME_SIG) != 0 ||
      strcmp(target, LNC_JIT_ARCH_NAME) != 0 ||
      strcmp(source_id, LNC_FASTLIB_PACKAGE_SOURCE_ID) != 0 ||
      strcmp(source_sha, LNC_FASTLIB_PACKAGE_SOURCE_SHA256) != 0 ||
      strcmp(compiler_id, LNC_FASTLIB_PACKAGE_COMPILER_ID) != 0 ||
      strcmp(compiler_sha, LNC_FASTLIB_PACKAGE_COMPILER_SHA256) != 0 ||
      strcmp(frontend_sha, LNC_FASTLIB_PACKAGE_FRONTEND_SHA256) != 0 ||
      strcmp(cc_identity, LNC_FASTLIB_PACKAGE_CC_IDENTITY) != 0 ||
      strcmp(cflags, LNC_FASTLIB_PACKAGE_CFLAGS) != 0) {
    lnc_jit_debug_msg("package build identity mismatch");
    return 0;
  }
  if (strlen(artifact_sha) != 64 || strlen(cache_key) != 16 ||
      strlen(source_id) != 16 || strlen(compiler_id) != 16 ||
      strlen(source_sha) != 64 || strlen(compiler_sha) != 64 ||
      strlen(frontend_sha) != 64 || strlen(cc_identity) == 0 || strlen(cflags) == 0 ||
      !path || path[0] != '/') {
    lnc_jit_debug_msg("package manifest identity field is incomplete");
    return 0;
  }
  {
    double manifest_us = lnc_now_us() - started;
    int ok = lnc_jit_package_snapshot(path, artifact_sha, snapshot_out);
    lnc_dynstat("package_manifest", "fastlib", manifest_us,
                ok ? "verified=1" : "verified=0");
    return ok;
  }
}

static void lnc_jit_debug_msg(const char *msg) {
  if (getenv("LUANC_JIT_DEBUG")) fprintf(stderr, "luanc jit: %s\n", msg);
}

static lnc_value lnc_jit_get_compiler(lnc_state *S) {
  lnc_value key = lnc_newstr_c(S, "__luanc_fastcompiler");
  lnc_value fn;
#if !LNC_FASTLIB_PACKAGE_REQUIRED
  const char *compiler = getenv("LUANC_BIN");
  char srcroot[2048], fastdir[1024], libpath[1400], errbuf[512];
  const char *forced = getenv("LUANC_FASTLIB");
  int have_src = 0;
  uint64_t keyhash;
#endif
  int ok = 0;

#if !LNC_FASTLIB_PACKAGE_REQUIRED
  if (!compiler || !*compiler) compiler = "luanc";
#endif
  lnc_pushroot(S, key);
  fn = lnc_rawget(S, lnc_tablev(S->registry), key);
  lnc_poproot(S);
  if (fn.tag == LNC_TFUNC) return fn;

#if LNC_FASTLIB_PACKAGE_REQUIRED
  {
    const char *package_path = getenv("LUANC_FASTLIB_PACKAGE");
    const char *manifest_path = getenv("LUANC_FASTLIB_MANIFEST");
    int snapshot_fd = -1;
    char snapshot_path[64];
    double verify_t0 = lnc_now_us();
    int verify_ok = package_path && manifest_path &&
      lnc_jit_verify_packaged_fastlib(package_path, manifest_path, &snapshot_fd);
    lnc_dynstat("package_verify_total", "fastlib", lnc_now_us() - verify_t0,
                verify_ok ? "ok=1" : "ok=0");
    if (!verify_ok) {
      lnc_jit_debug_msg("packaged fastlib manifest, digest or identity mismatch");
      return lnc_nilv();
    }
    if (snprintf(snapshot_path, sizeof snapshot_path, "/proc/self/fd/%d", snapshot_fd) >=
        (int)sizeof snapshot_path) {
      close(snapshot_fd);
      lnc_jit_debug_msg("sealed package snapshot path is too long");
      return lnc_nilv();
    }
    verify_t0 = lnc_now_us();
    fn = lnc_jit_load_fastlib(S, snapshot_path, &ok);
    lnc_dynstat("package_dlopen", "fastlib", lnc_now_us() - verify_t0,
                ok ? "ok=1" : "ok=0");
    close(snapshot_fd);
    if (!ok) {
      lnc_jit_debug_msg("packaged fastlib failed ABI/runtime validation");
      return lnc_nilv();
    }
  }
#else
  if (forced && *forced) {
    fn = lnc_jit_load_fastlib(S, forced, &ok);
    if (!ok) {
      lnc_jit_debug_msg("cannot load LUANC_FASTLIB");
      return lnc_nilv();
    }
  } else {
    if (!lnc_jit_prepare_fastdir(fastdir, sizeof fastdir)) {
      lnc_jit_debug_msg("fastlib cache directory is not private");
      return lnc_nilv();
    }
    have_src = lnc_jit_find_srcroot(compiler, srcroot, sizeof srcroot);
    keyhash = 1469598103934665603ULL;
    keyhash = lnc_hash64(LNC_JIT_FASTLIB_KEY, strlen(LNC_JIT_FASTLIB_KEY), keyhash);
    keyhash = lnc_hash64(LNC_DYNABI, strlen(LNC_DYNABI), keyhash);
    keyhash = lnc_hash64(LNC_RUNTIME_SIG, strlen(LNC_RUNTIME_SIG), keyhash);
    keyhash = lnc_mix64(keyhash, lnc_command_identity(S, compiler));
    if (have_src) keyhash = lnc_jit_hash_tree(keyhash, srcroot);
    snprintf(libpath, sizeof libpath, "%s/fast-%016llx.so", fastdir,
      (unsigned long long)keyhash);
    {
      int cached = lnc_jit_file_exists(libpath);
      if (!cached) {
        if (!have_src) {
          lnc_jit_debug_msg("fastlib not found and compiler sources not located");
          return lnc_nilv();
        }
        if (!lnc_jit_build_fastlib(compiler, srcroot, libpath, errbuf, sizeof errbuf)) {
          lnc_jit_debug_msg(errbuf);
          return lnc_nilv();
        }
        fn = lnc_jit_load_fastlib(S, libpath, &ok);
        if (!ok) {
          remove(libpath);
          lnc_jit_debug_msg("new fast compiler library failed ABI/runtime validation");
          return lnc_nilv();
        }
      } else {
        fn = lnc_jit_load_fastlib(S, libpath, &ok);
        if (!ok) {
          /* A bad cached library may be stale or corrupt, so rebuild it once.
           * A newly built library is never compiled twice in the same load. */
          if (!have_src) {
            lnc_jit_debug_msg("cached fast compiler library is invalid and sources are unavailable");
            return lnc_nilv();
          }
          remove(libpath);
          if (!lnc_jit_build_fastlib(compiler, srcroot, libpath, errbuf, sizeof errbuf)) {
            lnc_jit_debug_msg(errbuf);
            return lnc_nilv();
          }
          fn = lnc_jit_load_fastlib(S, libpath, &ok);
          if (!ok) {
            remove(libpath);
            lnc_jit_debug_msg("rebuilt fast compiler library failed ABI/runtime validation");
            return lnc_nilv();
          }
        }
      }
    }
  }
#endif
  /* Read the registry key again after possible GC in load_fastlib. */
  /* The newly returned compiler closure is still only a C local.  Creating
   * the replacement key can collect it (and captured modules such as
   * `diagnostics`) under LUANC_GCSTRESS=1, before it reaches the registry. */
  lnc_pushroot(S, fn);
  key = lnc_newstr_c(S, "__luanc_fastcompiler");
  lnc_pushroot(S, key);
  lnc_rawset(S, lnc_tablev(S->registry), key, fn);
  lnc_poproot(S);
  lnc_poproot(S);
  return fn;
}

/* Returns 1 when the in-process compiler produced a blob, 0 when it
 * reported a chunk error (err set), -1 when no compiler is available. */
static int lnc_jit_fast_compile_op(lnc_state *S, lnc_value chunk, lnc_value namev,
                                   int optimize, const char *operation,
                                   const char **out_data, size_t *out_len,
                                   lnc_value *out_blob, lnc_value *err) {
  lnc_value fn = lnc_jit_get_compiler(S);
  lnc_value base[5];
  if (fn.tag != LNC_TFUNC) return -1;
  lnc_pushroot(S, chunk);
  lnc_pushroot(S, namev);
  base[1] = lnc_newstr_c(S, operation);
  lnc_pushroot(S, base[1]);
  base[0] = fn;
  base[2] = chunk;
  base[3] = namev;
  base[4] = lnc_intv(optimize);
  lnc_call(S, base, 4, 2);
  lnc_poproot(S);
  lnc_poproot(S);
  lnc_poproot(S);
  if (base[0].tag != LNC_TSTR) {
    if (base[1].tag == LNC_TSTR) *err = base[1];
    else *err = lnc_newstr_c(S, "chunk compilation failed");
    return 0;
  }
  if (out_blob) *out_blob = base[0];
  *out_data = lnc_strdata(base[0]);
  *out_len = lnc_strlen(base[0]);
  return 1;
}

static int lnc_jit_fast_compile(lnc_state *S, lnc_value chunk, lnc_value namev,
                                int optimize, const char **out_data, size_t *out_len,
                                lnc_value *err) {
  return lnc_jit_fast_compile_op(S, chunk, namev, optimize, "load",
                                 out_data, out_len, NULL, err);
}

#define LNC_IR_JIT_HOT_THRESHOLD 3
/* Compile one already-hot, statically eligible IR chunk to an in-memory
 * LNCJIT1 program.  This deliberately bypasses the disk chunk cache and the
 * external C toolchain.  Returning nil means “keep interpreting”; callers
 * preserve the already computed result and retry is suppressed by the
 * closure's tier state. */
static lnc_value lnc_jit_compile_tiered(lnc_state *S, lnc_value source,
                                        lnc_value name, lnc_value env) {
  const char *blobdata = NULL;
  size_t bloblen = 0;
  lnc_value blob = lnc_nilv(), ferr = lnc_nilv(), result = lnc_nilv();
  uint64_t key = 0x9e3779b97f4a7c15ULL;
  int compiled;
  char errbuf[256];
  if (source.tag != LNC_TSTR || (name.tag != LNC_TSTR && name.tag != LNC_TNIL))
    return lnc_nilv();
  compiled = lnc_jit_fast_compile_op(S, source, name, 1, "load",
                                     &blobdata, &bloblen, &blob, &ferr);
  if (compiled != 1 || !blobdata || bloblen < 8 ||
      memcmp(blobdata, "LNCJIT1\0", 8) != 0) {
    if (getenv("LUANC_JIT_DEBUG"))
      fprintf(stderr, "luanc tiered-jit: promotion stayed IR (frontend status=%d)\n", compiled);
    return lnc_nilv();
  }
  /* The frontend returns a GC string.  Root it before doing any operation
   * that can collect, and derive an architecture/runtime/source/name key so
   * this state never confuses a different program with the promoted one. */
  lnc_pushroot(S, blob);
  key = lnc_hash64("lnc-tiered-jit-v1", sizeof("lnc-tiered-jit-v1") - 1, key);
  key = lnc_hash64(LNC_JIT_CHUNK_KEY, strlen(LNC_JIT_CHUNK_KEY), key);
  key = lnc_hash64(LNC_DYNABI, strlen(LNC_DYNABI), key);
  key = lnc_hash64(LNC_RUNTIME_SIG, strlen(LNC_RUNTIME_SIG), key);
  key = lnc_mix64(key, lnc_strlen(source));
  key = lnc_hash64(lnc_strdata(source), lnc_strlen(source), key);
  if (name.tag == LNC_TSTR) {
    key = lnc_mix64(key, lnc_strlen(name));
    key = lnc_hash64(lnc_strdata(name), lnc_strlen(name), key);
  }
  {
    lnc_dynmod *prog = lnc_jit_find_prog(S, key, 1);
    if (!prog) prog = lnc_jit_install(S, (const unsigned char *)blobdata,
                                      bloblen, key, errbuf, sizeof errbuf);
    if (prog) result = lnc_jit_open_prog(S, prog, env);
  }
  lnc_poproot(S);
  if (result.tag != LNC_TFUNC) {
    if (getenv("LUANC_JIT_DEBUG"))
      fprintf(stderr, "luanc tiered-jit: promotion stayed IR (install/open failed)\n");
    return lnc_nilv();
  }
  if (getenv("LUANC_JIT_DEBUG"))
    fprintf(stderr, "luanc tiered-jit: promotion=ok threshold=%d\n",
            LNC_IR_JIT_HOT_THRESHOLD);
  return result;
}

static int lnc_jit_fast_dump_compile(lnc_state *S, const char *source, size_t srclen,
                                     const char *chunkname, int kind, int target_id,
                                     int strip, int optimize, const char **out_data,
                                     size_t *out_len, lnc_value *err) {
  lnc_value fn = lnc_jit_get_compiler(S);
  lnc_value op, srcv, namev, base[8];
  if (fn.tag != LNC_TFUNC) return -1;
  op = lnc_newstr_c(S, "dump");
  lnc_pushroot(S, op);
  srcv = lnc_newstr(S, source, srclen);
  lnc_pushroot(S, srcv);
  namev = lnc_newstr_c(S, chunkname);
  lnc_pushroot(S, namev);
  base[0] = fn;
  base[1] = op;
  base[2] = srcv;
  base[3] = namev;
  base[4] = lnc_intv(kind);
  base[5] = lnc_intv(target_id);
  base[6] = lnc_intv(strip);
  base[7] = lnc_intv(optimize);
  lnc_call(S, base, 7, 2);
  lnc_poproot(S);
  lnc_poproot(S);
  lnc_poproot(S);
  if (base[0].tag != LNC_TSTR) {
    if (base[1].tag == LNC_TSTR) *err = base[1];
    else *err = lnc_newstr_c(S, "cannot load the binary chunk");
    return 0;
  }
  *out_data = lnc_strdata(base[0]);
  *out_len = lnc_strlen(base[0]);
  return 1;
}

static int lnc_jit_fast_undump(lnc_state *S, const char *data, size_t len,
                               lnc_value name, const char **out_data,
                               size_t *out_len, lnc_value *err) {
  lnc_value fn = lnc_jit_get_compiler(S);
  lnc_value op, srcv, namev, base[4];
  if (fn.tag != LNC_TFUNC) return -1;
  op = lnc_newstr_c(S, "undump");
  lnc_pushroot(S, op);
  srcv = lnc_newstr(S, data, len);
  lnc_pushroot(S, srcv);
  if (name.tag == LNC_TSTR)
    namev = lnc_newstr(S, lnc_strdata(name), lnc_strlen(name));
  else
    namev = lnc_newstr_c(S, "=?");
  lnc_pushroot(S, namev);
  base[0] = fn;
  base[1] = op;
  base[2] = srcv;
  base[3] = namev;
  lnc_call(S, base, 3, 2);
  lnc_poproot(S);
  lnc_poproot(S);
  lnc_poproot(S);
  if (base[0].tag != LNC_TSTR) {
    if (base[1].tag == LNC_TSTR) *err = base[1];
    else *err = lnc_newstr_c(S, "cannot load the binary chunk");
    return 0;
  }
  *out_data = lnc_strdata(base[0]);
  *out_len = lnc_strlen(base[0]);
  return 1;
}

/* ---- Bounded persistent chunk cache --------------------------------
 *
 * Every unique load() chunk used to become a <key>.so + <key>.hash pair.
 * On a workload of 205k unique snippets that is a multi-gigabyte pile of
 * tiny files (allocation overhead dominates the payload, ~3 KB per blob).
 * The cache is therefore bounded by an allocated-size budget
 * (LUANC_DYNCACHE_BUDGET bytes, default 16 MiB; 0 disables persistent
 * chunk caching entirely - chunks compile in memory and native code is
 * still mapped and reclaimed with its closures).  When the budget is
 * exceeded the oldest quarter of entries is pruned; lookups remain
 * content-addressed and a pruned entry simply recompiles.  Concurrency
 * stays lock-free: publication is atomic, pruning unlinks verified
 * entries, and a loader that loses a race sees a miss and recompiles.
 */
#define LNC_CACHE_DEFAULT_BUDGET (16ULL * 1024ULL * 1024ULL)

static uint64_t lnc_cache_budget(void) {
  const char *v = getenv("LUANC_DYNCACHE_BUDGET");
  char *end = NULL;
  unsigned long long n;
  if (!v || !*v) return LNC_CACHE_DEFAULT_BUDGET;
  errno = 0;
  n = strtoull(v, &end, 10);
  if (errno != 0 || !end || end == v) return LNC_CACHE_DEFAULT_BUDGET;
  if (*end == 'k' || *end == 'K') n *= 1024ULL;
  else if (*end == 'm' || *end == 'M') n *= 1024ULL * 1024ULL;
  else if (*end == 'g' || *end == 'G') n *= 1024ULL * 1024ULL * 1024ULL;
  else if (*end != '\0') return LNC_CACHE_DEFAULT_BUDGET;
  return (uint64_t)n;
}

static lnc_dynmod *lnc_cache_node(lnc_state *S) {
  lnc_dynmod *h;
  if (!S) return NULL;
  h = (lnc_dynmod *)S->dynmods;
  if (h && h->kind == 6) return h;
  lnc_jit_index_get(S, 1);
  h = (lnc_dynmod *)S->dynmods;
  return (h && h->kind == 6) ? h : NULL;
}

static uint64_t lnc_cache_file_blocks(const char *path, long long *mtime) {
  struct stat st;
  uint64_t bytes;
  if (stat(path, &st) != 0 || !S_ISREG(st.st_mode)) return 0;
  if (mtime) {
#if defined(__APPLE__)
    *mtime = (long long)st.st_mtimespec.tv_sec;
#else
    *mtime = (long long)st.st_mtim.tv_sec;
#endif
  }
  bytes = (uint64_t)st.st_size;
  if (st.st_blocks > 0) {
    uint64_t blocks = (uint64_t)st.st_blocks * 512ULL;
    if (blocks > bytes) bytes = blocks;
  } else {
    bytes = (bytes + 4095ULL) & ~4095ULL;
  }
  return bytes;
}

typedef struct lnc_cache_ent {
  char *path;
  long long mtime;
  uint64_t bytes;
} lnc_cache_ent;

static int lnc_cache_cmp_mtime(const void *a, const void *b) {
  const lnc_cache_ent *x = (const lnc_cache_ent *)a;
  const lnc_cache_ent *y = (const lnc_cache_ent *)b;
  if (x->mtime < y->mtime) return -1;
  if (x->mtime > y->mtime) return 1;
  return strcmp(x->path, y->path);
}

static uint64_t lnc_cache_scan(const char *dir, uint64_t *entries_out) {
  DIR *d = opendir(dir);
  struct dirent *de;
  uint64_t total = 0, entries = 0;
  if (!d) { if (entries_out) *entries_out = 0; return 0; }
  while ((de = readdir(d)) != NULL) {
    size_t n = strlen(de->d_name);
    char path[1400];
    long long mt = 0;
    if (n > 3 && strcmp(de->d_name + n - 3, ".so") == 0) {
      snprintf(path, sizeof path, "%s/%s", dir, de->d_name);
      total += lnc_cache_file_blocks(path, &mt);
      {
        char hp[1400];
        size_t hn = (size_t)(n - 3);
        if (hn < sizeof path - 8) {
          snprintf(hp, sizeof hp, "%s/%.*s.hash", dir, (int)hn, de->d_name);
          total += lnc_cache_file_blocks(hp, NULL);
        }
      }
      entries++;
    }
  }
  closedir(d);
  if (entries_out) *entries_out = entries;
  return total;
}

/* Remove the oldest entries until the accounted bytes are at most target.
 * Files belonging to the entry are unlinked as a pair; a concurrent reader
 * either sees the old verified blob or a miss. */
static void lnc_cache_prune(const char *dir, uint64_t target, const char *keep_so) {
  DIR *d = opendir(dir);
  struct dirent *de;
  lnc_cache_ent *ents = NULL;
  size_t ne = 0, cap = 0, i;
  uint64_t total = 0;
  if (!d) return;
  while ((de = readdir(d)) != NULL) {
    size_t n = strlen(de->d_name);
    char path[1400], hp[1400];
    long long mt = 0;
    uint64_t bytes;
    if (!(n > 3 && strcmp(de->d_name + n - 3, ".so") == 0)) continue;
    snprintf(path, sizeof path, "%s/%s", dir, de->d_name);
    if (keep_so && strcmp(path, keep_so) == 0) continue;
    bytes = lnc_cache_file_blocks(path, &mt);
    if (bytes == 0) continue;
    snprintf(hp, sizeof hp, "%s/%.*s.hash", dir, (int)(n - 3), de->d_name);
    bytes += lnc_cache_file_blocks(hp, NULL);
    total += bytes;
    if (ne == cap) {
      size_t nc = cap ? cap * 2 : 64;
      lnc_cache_ent *nn = (lnc_cache_ent *)realloc(ents, nc * sizeof *nn);
      if (!nn) break;
      ents = nn;
      cap = nc;
    }
    if (ne < cap) {
      ents[ne].path = strdup(path);
      if (!ents[ne].path) break;
      ents[ne].mtime = mt;
      ents[ne].bytes = bytes;
      ne++;
    }
  }
  closedir(d);
  if (ne > 1) qsort(ents, ne, sizeof *ents, lnc_cache_cmp_mtime);
  for (i = 0; i < ne && total > target; i++) {
    char hp[1400];
    size_t n = strlen(ents[i].path);
    remove(ents[i].path);
    if (n > 3) {
      snprintf(hp, sizeof hp, "%.*s.hash", (int)(n - 3), ents[i].path);
      remove(hp);
    }
    if (ents[i].bytes >= total) total = 0;
    else total -= ents[i].bytes;
  }
  for (i = 0; i < ne; i++) free(ents[i].path);
  free(ents);
}

/* Reserve room for one entry; returns 1 when it may be persisted, 0 when
 * persistent caching is disabled or the budget cannot fit it. */
static int lnc_cache_reserve(lnc_state *S, const char *dir, const char *sopath,
                             size_t blob_len) {
  uint64_t budget = lnc_cache_budget();
  lnc_dynmod *node;
  uint64_t entry = ((uint64_t)blob_len + 4095ULL) / 4096ULL * 4096ULL;
  if (budget == 0) return 0;
  entry += 4096ULL; /* the .hash file occupies at least one block */
  node = lnc_cache_node(S);
  if (!node) return 0;
  if (!node->cache_scanned) {
    node->cache_bytes = lnc_cache_scan(dir, NULL);
    node->cache_scanned = 1;
    /* One initial prune recovers an oversized/legacy cache.  Afterwards a
     * full cache uses admission control instead of churning on every new
     * unique chunk: measured constructs workloads otherwise rewrote the
     * whole budget thousands of times while every chunk was unique. */
    if (node->cache_bytes > budget) {
      uint64_t target = budget - budget / 4;
      lnc_cache_prune(dir, target, sopath);
      node->cache_bytes = lnc_cache_scan(dir, NULL);
    }
  }
  if (node->cache_bytes + entry > budget) return 0;
  node->cache_bytes += entry;
  return 1;
}

static int lnc_jit_publish_blob(lnc_state *S, const char *dir, const char *tmpso,
                                const char *sopath, const char *hashpath,
                                const char *data, size_t len, int *published) {
  uint64_t h;
  char hex[32], hashtmp[1400];
  int hn;
  if (published) *published = 0;
  if (!lnc_cache_reserve(S, dir, sopath, len)) return 1; /* memory-only */
  if (!lnc_writeall(tmpso, data, len)) { remove(tmpso); return 0; }
  h = lnc_hash64(data, len, 0x9e3779b97f4a7c15ULL);
  hn = snprintf(hex, sizeof hex, "%016llx\n", (unsigned long long)h);
  if (rename(tmpso, sopath) != 0) { remove(tmpso); return 0; }
  {
    size_t nowlen = 0;
    char *now = lnc_readall(sopath, &nowlen);
    uint64_t nh = now ? lnc_hash64(now, nowlen, 0x9e3779b97f4a7c15ULL) : 0;
    free(now);
    if (nh == h) {
      int n = snprintf(hashtmp, sizeof hashtmp, "%s.tmp-%ld", hashpath, (long)getpid());
      if (n < 0 || (size_t)n >= sizeof hashtmp) { remove(sopath); return 0; }
      if (lnc_writeall(hashtmp, hex, (size_t)hn)) rename(hashtmp, hashpath);
      else remove(hashtmp);
    }
  }
  if (published) *published = 1;
  return 1;
}


static int lnc_bin_rd32(const unsigned char *p) {
  return (int)((uint32_t)p[0] | ((uint32_t)p[1] << 8) |
               ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24));
}

/* Loads a LuaNC binary chunk: standard 5.4 31-byte header followed by the
 * LNCBIN1 body (strip flag, source kind, target function id, source bytes
 * and original chunk name).  The source is recompiled natively in-process
 * by the fast compiler; the selected function becomes a standalone native
 * closure with fresh upvalue cells (first upvalue = env/globals, like the
 * reference). */
static lnc_value lnc_load_binary(lnc_state *S, lnc_str *src, lnc_value name,
                                 lnc_value env, lnc_value *err) {
  const unsigned char *p = (const unsigned char *)src->data;
  size_t len = src->len;
  static const unsigned char hdr[15] = {
    0x1b, 'L', 'u', 'a', 0x54, 0x00, 0x19, 0x93, 0x0d, 0x0a, 0x1a, 0x0a,
    4, 8, 8
  };
  unsigned char numbytes[8];
  double expect;
  uint64_t expint = 0x5678;
  unsigned char intbytes[8];
  size_t srclen, namelen;
  int flags, kind, tid;
  char *namebuf;
  const char *bdata = NULL;
  size_t blen = 0;
  lnc_value ferr = lnc_nilv();
  int cr;
  uint64_t key;
  if (len < 31) {
    *err = lnc_newstr_c(S, "truncated binary chunk");
    return lnc_nilv();
  }
  if (memcmp(p, hdr, 15) != 0) {
    *err = lnc_newstr_c(S, "corrupted binary chunk header");
    return lnc_nilv();
  }
  memcpy(intbytes, &expint, 8);
  expect = 370.5;
  memcpy(numbytes, &expect, 8);
  if (memcmp(p + 15, intbytes, 8) != 0 || memcmp(p + 23, numbytes, 8) != 0) {
    *err = lnc_newstr_c(S, "corrupted binary chunk header");
    return lnc_nilv();
  }
  if (len < 31 + 8) {
    *err = lnc_newstr_c(S, "truncated binary chunk");
    return lnc_nilv();
  }
  if (memcmp(p + 31, "LNCBIN1\0", 8) != 0) {
    /* A standard Lua 5.4 binary chunk (bytecode): translate to IR and
     * compile natively through the fast compiler. */
    const char *ubdata = NULL;
    size_t ublen = 0;
    lnc_value uferr = lnc_nilv();
    int ucr;
    uint64_t ukey;
    ucr = lnc_jit_fast_undump(S, (const char *)p, len, name, &ubdata, &ublen, &uferr);
    if (ucr == -1) {
      *err = lnc_newstr_c(S, "the native compiler is unavailable for binary chunks");
      return lnc_nilv();
    }
    if (ucr == 0) {
      *err = uferr.tag == LNC_TSTR ? uferr
        : lnc_newstr_c(S, "bad binary format (cannot compile chunk)");
      return lnc_nilv();
    }
    ukey = 1469598103934665603ULL;
    ukey = lnc_hash64("lnc-bin-2", 9, ukey);
    ukey = lnc_hash64(LNC_RUNTIME_SIG, strlen(LNC_RUNTIME_SIG), ukey);
    ukey = lnc_hash64(src->data, src->len, ukey);
    return lnc_jit_load_blob(S, (const unsigned char *)ubdata, ublen, ukey, env, err);
  }
  if (len < 59) {
    *err = lnc_newstr_c(S, "truncated binary chunk");
    return lnc_nilv();
  }
  flags = lnc_bin_rd32(p + 39);
  kind = lnc_bin_rd32(p + 43);
  tid = lnc_bin_rd32(p + 47);
  srclen = (size_t)(uint32_t)lnc_bin_rd32(p + 51);
  namelen = (size_t)(uint32_t)lnc_bin_rd32(p + 55);
  if (srclen > len - 59 || namelen > len - 59 - srclen) {
    *err = lnc_newstr_c(S, "truncated binary chunk");
    return lnc_nilv();
  }
  if (kind != 0 && kind != 1 && kind != 2) {
    *err = lnc_newstr_c(S, "corrupted binary chunk");
    return lnc_nilv();
  }
  namebuf = (char *)malloc(namelen + 1);
  if (!namebuf) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
  memcpy(namebuf, p + 59 + srclen, namelen);
  namebuf[namelen] = '\0';
  {
    int opt = 1;
    const char *optlevel = getenv("LUANC_OPTIMIZE");
    if (optlevel && *optlevel) { int o = atoi(optlevel); if (o >= 0) opt = o; }
    cr = lnc_jit_fast_dump_compile(S, (const char *)(p + 59), srclen, namebuf,
      kind, tid, (flags & 1), opt, &bdata, &blen, &ferr);
  }
  free(namebuf);
  if (cr == -1) {
    *err = lnc_newstr_c(S, "the native compiler is unavailable for binary chunks");
    return lnc_nilv();
  }
  if (cr == 0) {
    *err = ferr.tag == LNC_TSTR ? ferr : lnc_newstr_c(S, "cannot compile the binary chunk");
    return lnc_nilv();
  }
  key = 1469598103934665603ULL;
  key = lnc_hash64("lnc-bin-1", 9, key);
  key = lnc_hash64(LNC_RUNTIME_SIG, strlen(LNC_RUNTIME_SIG), key);
  key = lnc_hash64(src->data, src->len, key);
  return lnc_jit_load_blob(S, (const unsigned char *)bdata, blen, key, env, err);
}

#endif /* LNC_JIT */


#ifndef LNC_JIT
int lnc_jit_fn_lastline(lnc_state *S, const void *lfn) {
  (void)S; (void)lfn;
  return -1;
}
#endif

lnc_value lnc_load_dynamic(lnc_state *S, lnc_value chunk, lnc_value name, lnc_value env, lnc_value *err) {
  *err = lnc_nilv();
#ifndef LNC_DYNAMIC
  (void)chunk; (void)name; (void)env;
  *err = lnc_newstr_c(S, "dynamic code loading is not available in strict AOT mode");
  return lnc_nilv();
#else
  if (S->load_policy == LNC_LOAD_DISABLED) {
    *err = lnc_newstr_c(S, "dynamic code loading is disabled by policy");
    return lnc_nilv();
  }
  if (S->load_policy == LNC_LOAD_INTERPRETER || S->load_policy == LNC_LOAD_JIT) {
#if defined(LNC_EXPERIMENTAL_IR_INTERP) && defined(LNC_JIT)
    lnc_str *isrc = (lnc_str *)chunk.u.gc;
    const char *irbytes = NULL;
    size_t irlen = 0;
    int compiled;
    lnc_value irblob = lnc_nilv();
    lnc_value closure;
    if (isrc->len > 0 && (unsigned char)isrc->data[0] == 0x1b) {
      *err = lnc_newstr_c(S, "binary chunks are not supported by interpreter loading");
      return lnc_nilv();
    }
    {
      double frontend_t0 = lnc_now_us();
      compiled = lnc_jit_fast_compile_op(S, chunk, name, 1, "load-ir",
                                         &irbytes, &irlen, &irblob, err);
      lnc_dynstat("load_ir", "chunk", lnc_now_us() - frontend_t0,
                  compiled == 1 ? "ok=1" : "ok=0");
    }
    if (getenv("LUANC_JIT_DEBUG"))
      fprintf(stderr, "luanc jit: experimental load-ir status=%d len=%lu magic=%d error=%s\n",
        compiled, (unsigned long)irlen,
        irbytes && irlen >= 8 && memcmp(irbytes, "LNCIR1\0\0", 8) == 0,
        err->tag == LNC_TSTR ? ((lnc_str *)err->u.gc)->data : "none");
    if (compiled != 1) {
      if (compiled < 0) *err = lnc_newstr_c(S, "interpreter compiler frontend is unavailable");
      return lnc_nilv();
    }
    lnc_pushroot(S, irblob);
    if (S->load_policy == LNC_LOAD_JIT)
      closure = lnc_ir_new_tiered_closure(S, (const unsigned char *)irbytes,
                                          irlen, env, chunk, name, err);
    else
      closure = lnc_ir_new_closure(S, (const unsigned char *)irbytes, irlen, env, err);
    lnc_poproot(S);
    if (closure.tag != LNC_TFUNC) {
      if (err->tag != LNC_TSTR) *err = lnc_newstr_c(S, "cannot create interpreter closure");
      return lnc_nilv();
    }
    return closure;
#else
    *err = lnc_newstr_c(S, "IR loading is not implemented in this build");
    return lnc_nilv();
#endif
  }
  if (S->load_policy != LNC_LOAD_NATIVE) {
    const char *msg = "invalid dynamic code loading policy";
    *err = lnc_newstr_c(S, msg);
    return lnc_nilv();
  }
  lnc_str *src = (lnc_str *)chunk.u.gc;
#ifdef LNC_JIT
  if (src->len > 0 && (unsigned char)src->data[0] == 0x1b)
    return lnc_load_binary(S, src, name, env, err);
#endif
  const char *compiler = getenv("LUANC_BIN");
  const char *cc = getenv("CC");
  char dir[1024], sopath[1300], hashpath[1300], tmpso[1400];
  char chunkid[512];
  uint64_t key = 1469598103934665603ULL;
  char *so = NULL, *want = NULL;
  size_t solen = 0, wantlen = 0;
  int valid = 0, fresh = 0;
  double t0;
  lnc_dynmod *mod;
  void *handle = NULL;
  const char *openpath;
  const char *rawname;
  size_t rawnamelen;
  lnc_value rawnamev;

  if (!compiler || !*compiler) compiler = "luanc";
  if (!cc || !*cc) cc = "cc";

  /* Cache location. */
  {
    const char *cache = getenv("LUANC_DYNCACHE");
    if (cache && *cache) {
      snprintf(dir, sizeof dir, "%s", cache);
    } else {
      const char *xdg = getenv("XDG_CACHE_HOME");
      const char *home = getenv("HOME");
      if (xdg && *xdg) snprintf(dir, sizeof dir, "%s/luanc/dynamic", xdg);
      else if (home && *home) snprintf(dir, sizeof dir, "%s/.cache/luanc/dynamic", home);
      else snprintf(dir, sizeof dir, "/tmp/luanc-dynamic");
    }
  }

  if (!lnc_cache_private(dir)) {
    char msg[1200];
    snprintf(msg, sizeof msg,
      "the dynamic cache directory is not private (owned by the user, not group/world writable): %s", dir);
    *err = lnc_newstr_c(S, msg);
    return lnc_nilv();
  }

  /* Identity of the artifact.  The raw chunk name is the reference's
   * source name (load's default is the source text itself); the rendered
   * chunkid is only the diagnostic/log form. */
  lnc_chunkid(chunkid, sizeof chunkid, src->data, src->len,
    name.tag == LNC_TSTR ? ((lnc_str *)name.u.gc)->data : NULL);
  if (name.tag == LNC_TSTR) {
    rawname = lnc_strdata(name);
    rawnamelen = lnc_strlen(name);
    rawnamev = name;
  } else {
    rawname = src->data;
    rawnamelen = src->len;
    rawnamev = chunk;
  }
  key = lnc_hash64(LNC_DYNABI, strlen(LNC_DYNABI), key);
  key = lnc_hash64(LNC_RUNTIME_SIG, strlen(LNC_RUNTIME_SIG), key);
#ifdef LNC_JIT
  key = lnc_hash64(LNC_JIT_CHUNK_KEY, strlen(LNC_JIT_CHUNK_KEY), key);
#endif
  key = lnc_hash64(rawname, rawnamelen, key);
  key = lnc_mix64(key, lnc_command_identity(S, compiler));
  key = lnc_hash64(cc, strlen(cc), key);
  {
    const char *cflags = getenv("LUANC_CFLAGS");
    const char *optimize = getenv("LUANC_OPTIMIZE");
    const char *dynlink = getenv("LUANC_DYNLINK");
    if (cflags && *cflags) key = lnc_hash64(cflags, strlen(cflags), key);
    if (optimize && *optimize) key = lnc_hash64(optimize, strlen(optimize), key);
    if (dynlink && *dynlink) key = lnc_hash64(dynlink, strlen(dynlink), key);
  }
#if defined(__linux__)
  key = lnc_hash64("linux", 5, key);
#elif defined(__APPLE__)
  key = lnc_hash64("darwin", 6, key);
#elif defined(__FreeBSD__)
  key = lnc_hash64("freebsd", 7, key);
#endif
#if defined(__x86_64__)
  key = lnc_hash64("x86_64", 6, key);
#elif defined(__aarch64__)
  key = lnc_hash64("aarch64", 7, key);
#elif defined(__i386__)
  key = lnc_hash64("i386", 4, key);
#endif
  key = lnc_hash64(src->data, src->len, key);
  snprintf(sopath, sizeof sopath, "%s/%016llx.so", dir, (unsigned long long)key);
  snprintf(hashpath, sizeof hashpath, "%s/%016llx.hash", dir, (unsigned long long)key);
  openpath = sopath;
#ifdef LNC_JIT
  /* An identical chunk already installed in this state reuses its native
   * program directly, without recompiling or touching the disk cache. */
  {
    lnc_dynmod *memprog = lnc_jit_find_prog(S, key, 1);
    if (memprog) {
      double mt = lnc_now_us();
      lnc_value mr = lnc_jit_open_prog(S, memprog, env);
      lnc_dynstat("jitopen", chunkid, lnc_now_us() - mt,
        (mr.tag == LNC_TFUNC) ? "ok=1 mem=1" : "ok=0 mem=1");
      if (mr.tag != LNC_TFUNC) {
        *err = lnc_newstr_c(S, "the native module did not produce a function");
        return lnc_nilv();
      }
      return mr;
    }
  }
#endif

  /* Cache lookup (skipped when persistent chunk caching is disabled). */
  t0 = lnc_now_us();
  if (lnc_cache_budget() != 0) {
    so = lnc_readall(sopath, &solen);
    want = lnc_readall(hashpath, &wantlen);
    if (so && want) {
      uint64_t h = lnc_hash64(so, solen, 0x9e3779b97f4a7c15ULL);
      char hex[32];
      int n = snprintf(hex, sizeof hex, "%016llx", (unsigned long long)h);
      if (wantlen >= (size_t)n && memcmp(want, hex, (size_t)n) == 0) valid = 1;
    }
    free(want);
  }
  lnc_dynstat("cache", chunkid, lnc_now_us() - t0, valid ? "hit=1" : "hit=0");

  if (valid) {
#ifdef LNC_JIT
    if (solen >= 8 && memcmp(so, "LNCJIT1\0", 8) == 0) {
      lnc_value result;
      t0 = lnc_now_us();
      result = lnc_jit_load_blob(S, (const unsigned char *)so, solen, key, env, err);
      lnc_dynstat("jitopen", chunkid, lnc_now_us() - t0,
        (result.tag == LNC_TFUNC) ? "ok=1" : "ok=0");
      free(so);
      return result;
    }
#endif
    free(so);
    so = NULL;
    solen = 0;
  } else {
    free(so);
    so = NULL;
    solen = 0;
  }

  if (!valid) {
#ifdef LNC_JIT
    {
      const char *jitoff = getenv("LUANC_JIT");
      if (!jitoff || strcmp(jitoff, "0") != 0) {
        int opt = 1;
        const char *optlevel = getenv("LUANC_OPTIMIZE");
        const char *bdata = NULL;
        size_t blen = 0;
        lnc_value ferr = lnc_nilv();
        int cr;
        if (optlevel && *optlevel) {
          int o = atoi(optlevel);
          if (o >= 0) opt = o;
        }
        t0 = lnc_now_us();
        cr = lnc_jit_fast_compile(S, chunk, rawnamev, opt, &bdata, &blen, &ferr);
        lnc_dynstat("fastcompile", chunkid, lnc_now_us() - t0,
          cr == 1 ? "ok=1" : cr == 0 ? "ok=0" : "unavail=1");
        if (cr == 0) {
          *err = ferr.tag == LNC_TSTR ? ferr : lnc_newstr_c(S, "native compilation of the chunk failed");
          return lnc_nilv();
        }
        if (cr == 1) {
          char tmperr[1400];
          double tp;
          snprintf(tmpso, sizeof tmpso, "%s/tmp-%ld-%016llx.so", dir,
            (long)getpid(), (unsigned long long)key);
          snprintf(tmperr, sizeof tmperr, "%s.tmp-%ld", sopath, (long)getpid());
          lnc_mkdirs(dir);
          int did_publish = 0;
          tp = lnc_now_us();
          if (!lnc_jit_publish_blob(S, dir, tmpso, sopath, hashpath, bdata, blen,
                                    &did_publish)) {
            *err = lnc_newstr_c(S, "cannot publish the native module");
            return lnc_nilv();
          }
          lnc_dynstat("publish", chunkid, lnc_now_us() - tp,
            did_publish ? "ok=1" : "mem=1");
          fresh = did_publish;
          {
            char errbuf[256];
            lnc_dynmod *prog = lnc_jit_find_prog(S, key, 1);
            lnc_value result;
            tp = lnc_now_us();
            if (!prog) {
              prog = lnc_jit_install(S, (const unsigned char *)bdata, blen, key,
                                     errbuf, sizeof errbuf);
              if (!prog) {
                *err = lnc_newstr_c(S, errbuf);
                return lnc_nilv();
              }
            }
            result = lnc_jit_open_prog(S, prog, env);
            lnc_dynstat("jitopen", chunkid, lnc_now_us() - tp,
              (result.tag == LNC_TFUNC) ? "ok=1" : "ok=0");
            if (result.tag != LNC_TFUNC) {
              *err = lnc_newstr_c(S, "the native module did not produce a function");
              return lnc_nilv();
            }
            (void)fresh;
            return result;
          }
        }
      }
    }
#endif
    {
      /* Existing external C toolchain compilation path (non-x86-64 or
       * when the fast compiler is unavailable). */
      char qsrc[5604], qout[5604], qerr[5604], qname[2100], errfile[1408];
      char tmpsrc[1400];
      char literal[600], optflag[16] = "";
      char *cmd = NULL;
      size_t cmdcap;
      const char *optlevel = getenv("LUANC_OPTIMIZE");
      int st, srcpathlen, sopathlen, errpathlen;
      lnc_mkdirs(dir);
      srcpathlen = snprintf(tmpsrc, sizeof tmpsrc, "%s/tmp-%ld-%016llx.lua", dir,
        (long)getpid(), (unsigned long long)key);
      sopathlen = snprintf(tmpso, sizeof tmpso, "%s/tmp-%ld-%016llx.so", dir,
        (long)getpid(), (unsigned long long)key);
      errpathlen = snprintf(errfile, sizeof errfile, "%s.err", tmpso);
      if (srcpathlen < 0 || (size_t)srcpathlen >= sizeof tmpsrc ||
          sopathlen < 0 || (size_t)sopathlen >= sizeof tmpso ||
          errpathlen < 0 || (size_t)errpathlen >= sizeof errfile) {
        *err = lnc_newstr_c(S, "dynamic cache path is too long");
        return lnc_nilv();
      }
      if (!lnc_writeall(tmpsrc, src->data, src->len)) {
        *err = lnc_newstr_c(S, "cannot write the chunk for native compilation");
        return lnc_nilv();
      }
      lnc_shquote(qsrc, sizeof qsrc, tmpsrc);
      lnc_shquote(qout, sizeof qout, tmpso);
      lnc_shquote(qerr, sizeof qerr, errfile);
      if (rawnamelen > 0 && rawnamelen < 400 && memchr(rawname, '\0', rawnamelen) == NULL) {
        memcpy(literal, rawname, rawnamelen);
        literal[rawnamelen] = '\0';
      } else {
        snprintf(literal, sizeof literal, "=%s", chunkid);
      }
      lnc_shquote(qname, sizeof qname, literal);
      if (optlevel && *optlevel) snprintf(optflag, sizeof optflag, " -O%s", optlevel);
      cmdcap = strlen(compiler) + strlen(qsrc) + strlen(optflag) + strlen(qname) +
        strlen(qout) + strlen(qerr) + 128;
      cmd = (char *)malloc(cmdcap);
      if (!cmd) {
        remove(tmpsrc);
        *err = lnc_newstr_c(S, "out of memory preparing dynamic compile command");
        return lnc_nilv();
      }
      snprintf(cmd, cmdcap,
        "%s compile %s --aot=dynamic --emit=dynamic%s --load-chunk --chunkname %s -o %s 2> %s",
        compiler, qsrc, optflag, qname, qout, qerr);
      t0 = lnc_now_us();
      st = system(cmd);
      free(cmd);
      lnc_dynstat("compile", chunkid, lnc_now_us() - t0, st == 0 ? "ok=1" : "ok=0");
      remove(tmpsrc);
      if (st != 0) {
        char *msg = lnc_readall(errfile, &wantlen);
        remove(errfile);
        remove(tmpso);
        if (msg) {
          size_t mlen = wantlen;
          while (mlen > 0 && (msg[mlen - 1] == '\n' || msg[mlen - 1] == '\r')) mlen--;
          *err = lnc_newstr(S, msg, mlen);
          free(msg);
        } else {
          *err = lnc_newstr_c(S, "native compilation of the chunk failed");
        }
        return lnc_nilv();
      }
      remove(errfile);
      {
        size_t len = 0;
        char *data = lnc_readall(tmpso, &len);
        uint64_t h;
        char hex[32];
        int hn;
        int did_publish = 0;
        if (!data) {
          remove(tmpso);
          *err = lnc_newstr_c(S, "the compiler produced no native module");
          return lnc_nilv();
        }
        h = lnc_hash64(data, len, 0x9e3779b97f4a7c15ULL);
        free(data);
        hn = snprintf(hex, sizeof hex, "%016llx\n", (unsigned long long)h);
        /* Bound the C-fallback cache with the same budget as the JIT cache;
         * when it is disabled/full the module file is loaded and unlinked
         * after dlopen instead of being persisted. */
        if (lnc_cache_reserve(S, dir, sopath, len)) {
          if (rename(tmpso, sopath) != 0) {
            remove(tmpso);
            *err = lnc_newstr_c(S, "cannot publish the native module");
            return lnc_nilv();
          }
          {
            size_t nowlen = 0;
            char *now = lnc_readall(sopath, &nowlen);
            uint64_t nh = now ? lnc_hash64(now, nowlen, 0x9e3779b97f4a7c15ULL) : 0;
            free(now);
            if (nh == h) {
              char hashtmp[1400];
              int pn = snprintf(hashtmp, sizeof hashtmp, "%s.tmp-%ld", hashpath, (long)getpid());
              if (pn < 0 || (size_t)pn >= sizeof hashtmp) {
                remove(sopath);
                *err = lnc_newstr_c(S, "dynamic cache path is too long");
                return lnc_nilv();
              }
              if (lnc_writeall(hashtmp, hex, (size_t)hn)) rename(hashtmp, hashpath);
              else remove(hashtmp);
            }
          }
          did_publish = 1;
          fresh = 1;
        }
        if (!did_publish) openpath = tmpso;
      }
    }
  }

  /* One handle per module; loaded code is never unloaded. */
  for (mod = (lnc_dynmod *)S->dynmods; mod; mod = mod->next) {
    if (mod->kind == 0 && mod->key == key) { handle = mod->handle; break; }
  }
  if (!handle) {
    const char *(*abi)(void);
    t0 = lnc_now_us();
    handle = dlopen(openpath, RTLD_NOW | RTLD_LOCAL);
    lnc_dynstat("dlopen", chunkid, lnc_now_us() - t0, handle ? "ok=1" : "ok=0");
    if (openpath != sopath) remove(openpath);
    if (!handle) {
      const char *dlerr = dlerror();
      *err = lnc_newstr_c(S, dlerr ? dlerr : "cannot load the native module");
      return lnc_nilv();
    }
    abi = (const char *(*)(void))dlsym(handle, "lnc_dynabi");
    if (!abi || strcmp(abi(), LNC_DYNABI) != 0) {
      dlclose(handle);
      *err = lnc_newstr_c(S, "incompatible native module ABI");
      return lnc_nilv();
    }
    {
      const char *(*rtsig)(void) = (const char *(*)(void))dlsym(handle, "lnc_dynruntime");
      if (!rtsig || strcmp(rtsig(), LNC_RUNTIME_SIG) != 0) {
        dlclose(handle);
        *err = lnc_newstr_c(S, "the native module was built with a different LuaNC runtime than this host");
        return lnc_nilv();
      }
    }
    mod = (lnc_dynmod *)malloc(sizeof *mod);
    if (!mod) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
    memset(mod, 0, sizeof *mod);
    mod->kind = 0;
    mod->handle = handle;
    mod->key = key;
    mod->inited = 0;
    lnc_dynmod_add(S, mod);
  }
  for (mod = (lnc_dynmod *)S->dynmods; mod; mod = mod->next) {
    if (mod->kind == 0 && mod->key == key) break;
  }
  if (mod && !mod->inited) {
    void (*initfn)(lnc_state *) = (void (*)(lnc_state *))dlsym(mod->handle, "lnc_dyninit");
    if (initfn) initfn(S);
    mod->inited = 1;
  }
  {
    int (*openfn)(lnc_state *, lnc_value, lnc_value *) =
      (int (*)(lnc_state *, lnc_value, lnc_value *))dlsym(handle, "lnc_dynopen");
    lnc_value result;
    if (!openfn) {
      *err = lnc_newstr_c(S, "the native module has no entry point");
      return lnc_nilv();
    }
    t0 = lnc_now_us();
    {
      int ost = openfn(S, env, &result);
      lnc_dynstat("open", chunkid, lnc_now_us() - t0, ost == 0 ? "ok=1" : "ok=0");
      if (ost != 0 || result.tag != LNC_TFUNC) {
        *err = lnc_newstr_c(S, "the native module did not produce a function");
        return lnc_nilv();
      }
    }
    (void)fresh;
    return result;
  }
#endif
}

#ifdef LNC_EXPERIMENTAL_IR_INTERP
/* LNCIR1 experimental runtime format:
 *   8-byte magic, u16 register count, u16 constant count, u32 instruction count
 *   constants: tag + payload (nil=0, bool=1, int64=2, f64=3, str-u16=4)
 *   instructions: opcode-u8, x-u16, y-u16, z-u16, imm-u16
 * RETURNVARARGS copies the fixed prefix at x (count y), then forwards incoming
 * arguments beginning at z (the fixed-parameter count). VARARGFIXED copies
 * exactly imm incoming varargs beginning at y, padding missing values with
 * nil. SETLISTVARARGS packs its fixed prefix in z[5:0] and parameter offset in
 * z[15:6]. CALLTAILVARARGS uses y for the fixed argument prefix and z for the
 * same parameter offset. CALLVARARGS uses y for a fixed argument prefix, z for
 * the parameter offset, and imm for a fixed result count. ARGFIXED initializes
 * a nested closure's fixed parameter registers from the same rooted call window.
 * CALLTAILVARARGSCALL and CALLTAILVARARGSCALLRETURN use x/y for the outer fixed-prefix call window, pack
 * the current function's parameter offset in z[13:4] and the inner call's
 * fixed-argument prefix in z[3:0]. imm's high bit requests the inner call's
 * one-result parenthesized adjustment; the first uses its low bits for the
 * outer fixed result count, while the RETURN form sends all outer results to
 * the current caller.
 * All integers are little endian. Validation completes before execution. */
static uint16_t lnc_ir_u16(const unsigned char *p) {
  return (uint16_t)p[0] | (uint16_t)((uint16_t)p[1] << 8);
}
static uint32_t lnc_ir_u32(const unsigned char *p) {
  return (uint32_t)p[0] | ((uint32_t)p[1] << 8) |
    ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}
static uint64_t lnc_ir_u64(const unsigned char *p) {
  uint64_t v = 0;
  int i;
  for (i = 7; i >= 0; i--) v = (v << 8) | p[i];
  return v;
}
static int lnc_ir_constant(const unsigned char *p, size_t len, size_t *at,
                           lnc_state *S, lnc_value *out) {
  unsigned tag;
  size_t pos = *at;
  uint64_t bits;
  int64_t iv;
  double dv;
  if (pos >= len) return 0;
  tag = p[pos++];
  if (tag == 0) *out = lnc_nilv();
  else if (tag == 1) {
    if (pos >= len || p[pos] > 1) return 0;
    *out = lnc_boolv(p[pos++]);
  } else if (tag == 2) {
    if (len - pos < 8) return 0;
    bits = lnc_ir_u64(p + pos); memcpy(&iv, &bits, 8); pos += 8;
    *out = lnc_intv(iv);
  } else if (tag == 3) {
    if (len - pos < 8) return 0;
    bits = lnc_ir_u64(p + pos); memcpy(&dv, &bits, 8); pos += 8;
    *out = lnc_numv(dv);
  } else if (tag == 4) {
    uint16_t n;
    if (len - pos < 2) return 0;
    n = lnc_ir_u16(p + pos); pos += 2;
    if (len - pos < n) return 0;
    *out = lnc_newstr(S, (const char *)p + pos, n); pos += n;
  } else return 0;
  *at = pos;
  return 1;
}

static void lnc_ir_clear_string_constants(lnc_state *S, lnc_closure *cl) {
  if (!cl) return;
  if (cl->ir_string_constants)
    lnc_memfree(S, cl->ir_string_constants,
                (size_t)cl->ir_string_constant_count * sizeof(lnc_value));
  cl->ir_string_cache_code = NULL;
  cl->ir_string_constants = NULL;
  cl->ir_string_constant_count = 0;
}

static int lnc_ir_cached_constant(const unsigned char *program, size_t len,
                                  const size_t *cpos, uint16_t nconst,
                                  uint16_t index, lnc_state *S, lnc_closure *cl,
                                  lnc_gcobj *code_identity,
                                  lnc_value *out) {
  size_t at;
  if (index >= nconst) return 0;
  if (cl && cl->ir_string_cache_code != code_identity) {
    lnc_ir_clear_string_constants(S, cl);
    cl->ir_string_cache_code = code_identity;
  }
  if (cl && index < cl->ir_string_constant_count && cl->ir_string_constants &&
      cl->ir_string_constants[index].tag == LNC_TSTR) {
    *out = cl->ir_string_constants[index];
    return 1;
  }
  at = cpos[index];
  if (!lnc_ir_constant(program, len, &at, S, out)) return 0;
  if (cl && out->tag == LNC_TSTR && index < LNC_IR_STRING_CACHE_LIMIT) {
    uint16_t cache_count = nconst < LNC_IR_STRING_CACHE_LIMIT ? nconst : LNC_IR_STRING_CACHE_LIMIT;
    if (cl->ir_string_constant_count != cache_count) {
      lnc_ir_clear_string_constants(S, cl);
      if (cache_count) {
        cl->ir_string_constants = (lnc_value *)lnc_mem(S, (size_t)cache_count * sizeof(lnc_value));
        memset(cl->ir_string_constants, 0, (size_t)cache_count * sizeof(lnc_value));
        cl->ir_string_constant_count = cache_count;
      }
    }
    cl->ir_string_constants[index] = *out;
  }
  return 1;
}

static int lnc_ir_validate_bytes_context(const unsigned char *program, size_t len,
                                         uint16_t nup, unsigned depth,
                                         const char **why);
#define LNC_IR_MAX_CLOSURE_DEPTH 8u
#define LNC_IR_MAX_PROGRAM_BYTES (1024u * 1024u)
typedef struct lnc_ir_window {
  lnc_value *values;
  int count;
  int saved_top;
} lnc_ir_window;

/* Open vararg windows have a runtime arity. Stage them on the shared Lua
 * value stack so every value stays GC-visible while the callee/table grows.
 * The VM stack limit is the resource bound; no IR-specific small arity cap. */
static lnc_ir_window lnc_ir_stage_window(lnc_state *S,
                                         const lnc_value *prefix, uint32_t nprefix,
                                         const lnc_value *suffix, uint32_t nsuffix) {
  lnc_ir_window w;
  uint64_t total = (uint64_t)nprefix + (uint64_t)nsuffix;
  uint32_t i;
  if (total > INT_MAX) lnc_runtime_error(S, "LNCIR1 open window length overflow");
  w.count = (int)total;
  w.saved_top = S->stacktop;
  if (w.count > S->stacksize - S->stacktop)
    lnc_runtime_error(S, "LNCIR1 open window exceeds available Lua stack");
  w.values = lnc_stack_alloc(S, w.count);
  for (i = 0; i < nprefix; i++) w.values[i] = prefix[i];
  for (i = 0; i < nsuffix; i++) w.values[nprefix + i] = suffix[i];
  return w;
}

static void lnc_ir_restore_window(lnc_state *S, lnc_ir_window *w) {
  S->stacktop = w->saved_top;
  w->values = NULL;
  w->count = 0;
}

/* Call-produced open results live in the shared Lua stack, outside the
 * serialized register file. lnc_call_into writes a returned tuple into the
 * unused stack tail and publishes that tail only after the callee returns;
 * this keeps the result window GC-visible without preallocating an arbitrary
 * result count or leaving uninitialized values on the GC-scanned stack. */
static lnc_ir_window lnc_ir_call_window(lnc_state *S, lnc_value *base,
                                        int nargs, int want) {
  lnc_ir_window w;
  int cap;
  w.saved_top = S->stacktop;
  cap = S->stacksize - w.saved_top;
  if (want >= 0 && want > cap)
    lnc_runtime_error(S, "LNCIR1 fixed result window exceeds available stack");
  w.values = &S->stack[w.saved_top];
  w.count = lnc_call_into(S, base, nargs, want, w.values, cap);
  if (w.count < 0 || w.count > cap)
    lnc_runtime_error(S, "LNCIR1 call result exceeds available stack window");
  S->stacktop = w.saved_top + w.count;
  return w;
}

static int lnc_ir_closure_call(lnc_state *S, lnc_closure *cl,
                               lnc_value *args, int nargs,
                               lnc_value *out, int outcap);

static int lnc_ir_eval_subset_args(lnc_state *S, const unsigned char *program,
                                   size_t len, lnc_closure *cl,
                                   lnc_gcobj *code_identity, lnc_value env,
                                   uint16_t ncaptures,
                                   lnc_value *args, int nargs,
                                   lnc_value *out, int outcap, int *outn,
                                   lnc_value *err, uint32_t max_steps,
                                   int already_validated) {
  uint16_t nregs, nconst;
  uint32_t nins, pc, steps = 0;
  size_t at = 16, ins_at;
  unsigned char ctags[4096];
  size_t cpos[4096];
  int savedtop, savedtemp, status = 0;
  int root_i;
  uint32_t open_base = 0;
  int open_count = 0, open_saved_top = 0;
  lnc_value *open_values = NULL;
  int open_live = 0;
  lnc_upval *cells[4096];
  lnc_frame irframe, *savedframes;
  lnc_value *regs;
  char whybuf[256];
  const char *why = "invalid LNCIR1 program";
  if (outn) *outn = 0;
  if (err) *err = lnc_nilv();
  if (!S || !program || len < 16 || memcmp(program, "LNCIR1\0\0", 8) != 0)
    goto invalid;
  if (len > LNC_IR_MAX_PROGRAM_BYTES) goto invalid;
  if (outcap < 0 || (outcap > 0 && !out) || nargs < 0 || (nargs > 0 && !args)) goto invalid;
  if (!already_validated &&
      !lnc_ir_validate_bytes_context(program, len, ncaptures, 0, &why)) goto invalid;
  nregs = lnc_ir_u16(program + 8);
  nconst = lnc_ir_u16(program + 10);
  nins = lnc_ir_u32(program + 12);
  if (nregs < 2 || nregs > 4096 || nconst > 4096 || nins == 0 || nins > 100000)
    goto invalid;
  memset(ctags, 0, sizeof ctags);
  memset(cpos, 0, sizeof cpos);
  /* Skip and structurally validate constants without creating GC objects. */
  for (pc = 0; pc < nconst; pc++) {
    unsigned tag;
    if (at >= len) goto invalid;
    cpos[pc] = at; tag = program[at]; ctags[pc] = (unsigned char)tag; at++;
    if (tag == 0) continue;
    if (tag == 1) { if (at >= len || program[at] > 1) goto invalid; at++; continue; }
    if (tag == 2 || tag == 3) { if (len - at < 8) goto invalid; at += 8; continue; }
    if (tag == 4) {
      uint16_t n;
      if (len - at < 2) goto invalid;
      n = lnc_ir_u16(program + at); at += 2;
      if (len - at < n) goto invalid;
      at += n; continue;
    }
    if (tag == 5) {
      uint32_t n;
      if (len - at < 4) goto invalid;
      n = lnc_ir_u32(program + at); at += 4;
      if (len - at < n) goto invalid;
      at += n; continue;
    }
    goto invalid;
  }
  ins_at = at;
  if ((uint64_t)nins * 9u > (uint64_t)(len - ins_at) || len - ins_at != (size_t)nins * 9u)
    goto invalid;
  if (S->stacktop + nregs > S->stacksize) { why = "LNCIR1 register stack overflow"; goto invalid; }
  /* C callers may pass arguments in an unscanned local array. Preserve them
   * across allocations performed by environment/table operations before an
   * open return copies them to its result window. */
  savedtemp = S->ntemp;
  for (root_i = 0; root_i < nargs; root_i++) lnc_pushroot(S, args[root_i]);
  lnc_pushroot(S, env);
  savedtop = S->stacktop;
  regs = lnc_stack_alloc(S, nregs);
  lnc_initregs(regs, nregs);
  regs[0] = env;
  memset(cells, 0, sizeof cells);
  memset(&irframe, 0, sizeof irframe);
  savedframes = S->frames;
  irframe.r = regs; irframe.n = nregs; irframe.base = (int)(regs - S->stack);
  irframe.cells = cells; irframe.ncells = nregs; irframe.cl = cl;
  irframe.tbc_base = S->ntbc; irframe.callwhere = S->where; irframe.prev = savedframes;
  S->frames = &irframe;
  if (!max_steps) max_steps = 100000;
  pc = 0;
  while (pc < nins) {
    const unsigned char *q = program + ins_at + (size_t)pc * 9;
    unsigned op = q[0];
    uint16_t x = lnc_ir_u16(q + 1), y = lnc_ir_u16(q + 3);
    uint16_t z = lnc_ir_u16(q + 5), imm = lnc_ir_u16(q + 7);
    lnc_value key;
    if (++steps > max_steps) { why = "LNCIR1 step limit exceeded"; status = -1; break; }
    if (op == LNC_IR_LOADK) {
      if (!lnc_ir_cached_constant(program, len, cpos, nconst, imm, S, cl,
                                  code_identity, &regs[x])) {
        why = "invalid LNCIR1 constant"; status = -1; break;
      }
    } else if (op == LNC_IR_ARGFIXED) {
      uint16_t i;
      for (i = 0; i < imm; i++)
        regs[x + i] = i < nargs ? S->temp_roots[savedtemp + i] : lnc_nilv();
    } else if (op == LNC_IR_MOVE) regs[x] = regs[y];
    else if (op == LNC_IR_ADD) regs[x] = lnc_add(S, regs[y], regs[z]);
    else if (op == LNC_IR_SUB) regs[x] = lnc_sub(S, regs[y], regs[z]);
    else if (op == LNC_IR_MUL) regs[x] = lnc_mul(S, regs[y], regs[z]);
    else if (op == LNC_IR_DIV) regs[x] = lnc_div(S, regs[y], regs[z]);
    else if (op == LNC_IR_IDIV) regs[x] = lnc_idiv(S, regs[y], regs[z]);
    else if (op == LNC_IR_MOD) regs[x] = lnc_mod(S, regs[y], regs[z]);
    else if (op == LNC_IR_UNM) regs[x] = lnc_unm(S, regs[y]);
    else if (op == LNC_IR_LEN) regs[x] = lnc_len(S, regs[y]);
    else if (op == LNC_IR_FORPREP) {
      if (!lnc_forprep(S, &regs[x])) pc = imm;
      else pc++;
      continue;
    } else if (op == LNC_IR_FORLOOP) {
      if (S->hookmask) lnc_hook_count(S);
      if (lnc_fornext(S, &regs[x])) pc = imm;
      else pc++;
      continue;
    } else if (op == LNC_IR_SCRUBCELL) cells[x] = NULL;
    else if (op == LNC_IR_NOT)
      regs[x] = lnc_boolv(regs[y].tag == LNC_TNIL ||
                          (regs[y].tag == LNC_TBOOL && !regs[y].u.b));
    else if (op == LNC_IR_CONCAT) regs[x] = lnc_concat(S, regs[y], regs[z]);
    else if (op == LNC_IR_EQ) regs[x] = lnc_boolv(lnc_equal(S, regs[y], regs[z]));
    else if (op == LNC_IR_LT) regs[x] = lnc_boolv(lnc_lt(S, regs[y], regs[z]));
    else if (op == LNC_IR_LE) regs[x] = lnc_boolv(lnc_le(S, regs[y], regs[z]));
    else if (op == LNC_IR_GETENV || op == LNC_IR_SETENV) {
      if (!lnc_ir_cached_constant(program, len, cpos, nconst, imm, S, cl,
                                  code_identity, &key)) {
        why = "invalid LNCIR1 key"; status = -1; break;
      }
      lnc_pushroot(S, key);
      if (op == LNC_IR_GETENV) regs[x] = lnc_getfield(S, regs[0], key);
      else lnc_setfield(S, regs[0], key, regs[x]);
      lnc_poproot(S);
    } else if (op == LNC_IR_NEWTABLE) {
      regs[x] = lnc_newtable(S);
    } else if (op == LNC_IR_SETLIST) {
      lnc_setlist(S, regs[x], (int)imm, &regs[y], (int)z);
    } else if (op == LNC_IR_SETLISTTOP) {
      lnc_ir_window list;
      uint64_t total;
      if (!open_live || open_base != (uint32_t)y + z || z > 49 ||
          (uint64_t)imm + z + open_count > 65536u || regs[x].tag != LNC_TTABLE)
        lnc_runtime_error(S, "LNCIR1 invalid open table-list result window");
      total = (uint32_t)z + open_count;
      if (total > INT_MAX) lnc_runtime_error(S, "LNCIR1 open table-list count overflow");
      list = lnc_ir_stage_window(S, &regs[y], z, open_values, (uint32_t)open_count);
      lnc_setlist(S, regs[x], (int)imm, list.values, list.count);
      lnc_ir_restore_window(S, &list);
      S->stacktop = open_saved_top;
      open_count = 0;
      open_live = 0;
      open_values = NULL;
    } else if (op == LNC_IR_SETLISTCALL) {
      lnc_ir_window values, list;
      uint32_t prefix = (uint32_t)(z & 255u);
      uint32_t callnargs = (uint32_t)(z >> 8);
      uint32_t listbase = (uint32_t)y - prefix;
      uint64_t nlist;
      if (regs[x].tag != LNC_TTABLE || regs[y].tag != LNC_TFUNC)
        lnc_runtime_error(S, "experimental IR open table-list call requires table and function closures");
      values = lnc_ir_call_window(S, &regs[y], (int)callnargs, -1);
      nlist = (uint64_t)prefix + (uint64_t)values.count;
      if ((uint64_t)imm + nlist > 65536u || nlist > INT_MAX)
        lnc_runtime_error(S, "LNCIR1 open table-list index overflow");
      list = lnc_ir_stage_window(S, &regs[listbase], prefix,
                                 values.values, (uint32_t)values.count);
      lnc_setlist(S, regs[x], (int)imm, list.values, list.count);
      lnc_ir_restore_window(S, &list);
      lnc_ir_restore_window(S, &values);
    } else if (op == LNC_IR_SETLISTVARARGS) {
      lnc_ir_window list;
      uint32_t prefix = (uint32_t)(z & 63u);
      uint32_t argbase = (uint32_t)(z >> 6);
      uint32_t nvarargs = nargs > argbase ? (uint32_t)nargs - argbase : 0;
      uint32_t listbase = (uint32_t)y - prefix;
      if (regs[x].tag != LNC_TTABLE)
        lnc_runtime_error(S, "experimental IR open vararg table-list requires a table");
      if ((uint64_t)imm + prefix + nvarargs > 65536u)
        lnc_runtime_error(S, "LNCIR1 open vararg table-list index overflow");
      list = lnc_ir_stage_window(S, &regs[listbase], prefix,
                                 nvarargs ? S->temp_roots + savedtemp + argbase : NULL,
                                 nvarargs);
      lnc_setlist(S, regs[x], (int)imm, list.values, list.count);
      lnc_ir_restore_window(S, &list);
    } else if (op == LNC_IR_GETTABLE) {
      regs[x] = lnc_gettable(S, regs[y], regs[z]);
    } else if (op == LNC_IR_SETTABLE) {
      lnc_settable(S, regs[x], regs[y], regs[z]);
    } else if (op == LNC_IR_GETFIELD || op == LNC_IR_SETFIELD) {
      if (!lnc_ir_cached_constant(program, len, cpos, nconst, imm, S, cl,
                                  code_identity, &key)) {
        why = "invalid LNCIR1 field key"; status = -1; break;
      }
      lnc_pushroot(S, key);
      if (op == LNC_IR_GETFIELD) regs[x] = lnc_getfield(S, regs[y], key);
      else lnc_setfield(S, regs[x], key, regs[y]);
      lnc_poproot(S);
    } else if (op == LNC_IR_GETUPVAL || op == LNC_IR_SETUPVAL) {
      uint16_t index = op == LNC_IR_GETUPVAL ? y : x;
      if (!cl || index >= ncaptures || (uint32_t)index + 2u >= (uint32_t)cl->nup ||
          !cl->upvals[index + 2])
        lnc_runtime_error(S, "invalid LNCIR1 captured upvalue");
      if (op == LNC_IR_GETUPVAL) regs[x] = cl->upvals[index + 2]->v;
      else cl->upvals[index + 2]->v = regs[y];
    } else if (op == LNC_IR_NEWCELL) {
      cells[x] = lnc_newupval(S, z ? regs[y] : lnc_nilv());
    } else if (op == LNC_IR_GETCELL) {
      if (!cells[y]) lnc_runtime_error(S, "invalid LNCIR1 local capture cell");
      regs[x] = cells[y]->v;
    } else if (op == LNC_IR_SETCELL) {
      if (!cells[x]) lnc_runtime_error(S, "invalid LNCIR1 local capture cell");
      cells[x]->v = regs[y];
    } else if (op == LNC_IR_TBC) {
      if (x >= nregs || y > 1 || (y && !cells[x]))
        lnc_runtime_error(S, "invalid LNCIR1 to-be-closed slot");
      lnc_tbc_register(S, &irframe, (int)x, (int)y);
    } else if (op == LNC_IR_CLOSE) {
      if (x > (uint16_t)nregs)
        lnc_runtime_error(S, "invalid LNCIR1 close level");
      lnc_close_to(S, &irframe, (int)x);
    } else if (op == LNC_IR_CLOSURE) {
      size_t p = cpos[imm] + 1;
      uint32_t package_len = lnc_ir_u32(program + p); p += 4;
      uint32_t child_len = lnc_ir_u32(program + p);
      uint16_t child_nup = lnc_ir_u16(program + p + 4), i;
      const unsigned char *desc = program + p + 6;
      const unsigned char *child = desc + (size_t)child_nup * 3u;
      lnc_value child_code = lnc_newstr(S, (const char *)child, child_len);
      lnc_value child_cl;
      lnc_closure *nc;
      (void)package_len; /* The complete package was checked before execution. */
      lnc_pushroot(S, child_code);
      child_cl = lnc_newcclosure_up(S, lnc_ir_closure_call, (int)child_nup + 2);
      lnc_pushroot(S, child_cl);
      nc = (lnc_closure *)child_cl.u.gc;
      nc->ir_validated_code = child_code.u.gc;
      nc->upvals[0] = lnc_newupval(S, child_code);
      nc->upvals[1] = lnc_newupval(S, regs[0]);
      for (i = 0; i < child_nup; i++) {
        const unsigned char *d = desc + (size_t)i * 3u;
        uint16_t slot = lnc_ir_u16(d + 1);
        if (d[0] == 1 && slot < nregs && cells[slot])
          nc->upvals[i + 2] = cells[slot];
        else if (d[0] == 2 && cl && slot < ncaptures &&
                 (uint32_t)slot + 2u < (uint32_t)cl->nup && cl->upvals[slot + 2])
          nc->upvals[i + 2] = cl->upvals[slot + 2];
        else
          lnc_runtime_error(S, "invalid LNCIR1 closure capture source");
      }
      regs[x] = child_cl;
      lnc_poproot(S);
      lnc_poproot(S);
    } else if (op == LNC_IR_CALLTOP) {
      lnc_value results[8], discard;
      lnc_ir_window callargs, result_window;
      int have_callargs = 0;
      int old_open_saved_top = open_saved_top;
      int callnargs, want, nresults, callcap;
      lnc_value *callout;
      if (z > 1 || y > 16 || regs[x].tag != LNC_TFUNC)
        lnc_runtime_error(S, "LNCIR1 invalid open-result call window");
      if (z) {
        if (!open_live || open_base != (uint32_t)x + y + 1u ||
            (uint64_t)y + (uint64_t)open_count > INT_MAX)
          lnc_runtime_error(S, "LNCIR1 open-result argument window does not match top");
        callnargs = (int)y + (int)open_count;
        callargs = lnc_ir_stage_window(S, &regs[x], (uint32_t)y + 1u,
                                       open_values, (uint32_t)open_count);
        have_callargs = 1;
      } else {
        if (open_live) lnc_runtime_error(S, "LNCIR1 unconsumed open-result window");
        callnargs = (int)y;
      }
      {
        lnc_value *callbase = have_callargs ? callargs.values : &regs[x];
      if (imm == 0xfffeu) {
        want = -1;
        callout = outcap > 0 ? out : &discard;
        callcap = outcap;
      } else if (imm == 0xffffu) {
        want = -1;
        callout = &S->stack[S->stacktop];
        callcap = S->stacksize - S->stacktop;
      } else {
        if (imm > 8) lnc_runtime_error(S, "LNCIR1 fixed result count is invalid");
        want = (int)imm;
        callout = results;
        callcap = want;
      }
      nresults = lnc_call_into(S, callbase, callnargs, want, callout, callcap);
      if (nresults < 0)
        lnc_runtime_error(S, "LNCIR1 open-window call failed or exceeded its result bound");
      if (imm == 0xfffeu) {
        if (have_callargs) {
          lnc_ir_restore_window(S, &callargs);
          S->stacktop = old_open_saved_top;
          open_count = 0;
          open_live = 0;
          open_values = NULL;
        }
        if (outn) *outn = nresults;
        status = 1;
        break;
      } else if (imm == 0xffffu) {
        if (nresults > callcap)
          lnc_runtime_error(S, "LNCIR1 open result exceeds available stack window");
        result_window.values = callout;
        result_window.count = nresults;
        result_window.saved_top = have_callargs ? callargs.saved_top : S->stacktop - nresults;
        if (have_callargs) {
          memmove(&S->stack[old_open_saved_top], result_window.values,
                  (size_t)nresults * sizeof(lnc_value));
          S->stacktop = old_open_saved_top + nresults;
          result_window.values = &S->stack[old_open_saved_top];
          result_window.saved_top = old_open_saved_top;
        } else {
          S->stacktop = result_window.saved_top + nresults;
        }
        open_base = x;
        open_saved_top = result_window.saved_top;
        open_values = result_window.values;
        open_count = nresults;
        open_live = 1;
      } else {
        if (nresults != want) lnc_runtime_error(S, "LNCIR1 fixed result count mismatch");
        for (int i = 0; i < nresults; i++) regs[x + (uint32_t)i] = results[i];
        if (have_callargs) {
          lnc_ir_restore_window(S, &callargs);
          S->stacktop = old_open_saved_top;
        }
        open_count = 0;
        open_live = 0;
        open_values = NULL;
      }
      }
    } else if (op == LNC_IR_CALL) {
      if (regs[x].tag != LNC_TFUNC)
        lnc_runtime_error(S, "experimental IR calls require a function closure");
      if (lnc_call(S, &regs[x], (int)y, (int)z) != (int)z) {
        why = "LNCIR1 fixed call returned an invalid result count"; status = -1; break;
      }
    } else if (op == LNC_IR_CALLVARARGS) {
      lnc_ir_window callargs;
      lnc_value *results;
      uint32_t nvarargs = nargs > z ? (uint32_t)nargs - z : 0;
      uint32_t i;
      int nresults;
      if (regs[x].tag != LNC_TFUNC)
        lnc_runtime_error(S, "experimental IR non-tail vararg call requires a function closure");
      callargs = lnc_ir_stage_window(S, &regs[x], (uint32_t)y + 1u,
                                     nvarargs ? S->temp_roots + savedtemp + z : NULL,
                                     nvarargs);
      results = lnc_stack_alloc(S, (int)imm);
      /* GC scans every value below stacktop, including these result slots
       * while lnc_call_into runs. Initialize them before publishing them. */
      for (i = 0; i < imm; i++) results[i] = lnc_nilv();
      nresults = lnc_call_into(S, callargs.values, callargs.count - 1,
                               (int)imm, results, (int)imm);
      if (nresults != (int)imm)
        lnc_runtime_error(S, "LNCIR1 non-tail open vararg call returned an invalid result count");
      for (i = 0; i < imm; i++) regs[x + i] = results[i];
      lnc_ir_restore_window(S, &callargs);
    } else if (op == LNC_IR_CALLTAILVARARGSCALL ||
               op == LNC_IR_CALLTAILVARARGSCALLRETURN) {
      lnc_ir_window innerargs, values, outerargs;
      lnc_value results[8];
      lnc_value discard;
      uint32_t innerbase = (uint32_t)x + y + 1u;
      uint32_t innerprefix = z & 15u;
      uint32_t paramoff = z >> 4;
      uint32_t nvarargs = nargs > paramoff ? (uint32_t)nargs - paramoff : 0;
      uint32_t outerargc;
      int nresults;
      int return_all = op == LNC_IR_CALLTAILVARARGSCALLRETURN;
      int inner_one = (imm & 0x8000u) != 0;
      uint32_t outer_nres = imm & 0x7fffu;
      lnc_value *callout = return_all ? (outcap > 0 ? out : &discard) : results;
      int callcap = return_all ? outcap : (int)outer_nres;
      if (regs[x].tag != LNC_TFUNC || regs[innerbase].tag != LNC_TFUNC)
        lnc_runtime_error(S, "experimental IR composed open call requires function closures");
      innerargs = lnc_ir_stage_window(S, &regs[innerbase], innerprefix + 1u,
        nvarargs ? S->temp_roots + savedtemp + paramoff : NULL, nvarargs);
      values = lnc_ir_call_window(S, innerargs.values, innerargs.count - 1,
                                  inner_one ? 1 : -1);
      outerargs = lnc_ir_stage_window(S, &regs[x], (uint32_t)y + 1u,
                                      values.values, (uint32_t)values.count);
      outerargc = (uint32_t)outerargs.count - 1u;
      nresults = lnc_call_into(S, outerargs.values, (int)outerargc,
        return_all ? -1 : (int)outer_nres, callout, callcap);
      if ((!return_all && nresults != (int)outer_nres) || (return_all && nresults < 0))
        lnc_runtime_error(S, "LNCIR1 composed outer call returned an invalid result count");
      if (return_all) {
        if (outn) *outn = nresults;
        status = 1;
      } else {
        uint32_t i;
        for (i = 0; i < outer_nres; i++) regs[x + i] = results[i];
      }
      lnc_ir_restore_window(S, &outerargs);
      lnc_ir_restore_window(S, &values);
      lnc_ir_restore_window(S, &innerargs);
      if (return_all) break;
    } else if (op == LNC_IR_CALLRETURN) {
      uint32_t callbase = (uint32_t)x + y;
      uint32_t prefix = y;
      int prefix_copy, callcap, ncall;
      size_t i;
      lnc_value discard;
      lnc_value *callout;
      if (callbase >= nregs || regs[callbase].tag != LNC_TFUNC)
        lnc_runtime_error(S, "experimental IR open-result call requires a function closure");
      prefix_copy = prefix < (uint32_t)outcap ? (int)prefix : outcap;
      for (i = 0; i < (size_t)prefix_copy; i++) {
        out[i] = regs[x + i];
        lnc_pushroot(S, out[i]);
      }
      callcap = outcap > (int)prefix ? outcap - (int)prefix : 0;
      callout = callcap > 0 ? out + prefix : &discard;
      ncall = lnc_call_into(S, &regs[callbase], (int)z, -1, callout, callcap);
      if (ncall < 0 || (uint64_t)prefix + (uint64_t)ncall > INT_MAX)
        lnc_runtime_error(S, "LNCIR1 open-result call count overflow");
      if (outn) *outn = (int)prefix + ncall;
      status = 1; break;
    } else if (op == LNC_IR_CALLTAIL) {
      lnc_ir_window values, outerargs;
      uint32_t innerbase = (uint32_t)x + y + 1u;
      if (regs[x].tag != LNC_TFUNC || regs[innerbase].tag != LNC_TFUNC)
        lnc_runtime_error(S, "experimental IR open-argument call requires function closures (%u,%u at %u,%u)",
                          (unsigned)regs[x].tag, (unsigned)regs[innerbase].tag,
                          (unsigned)x, (unsigned)innerbase);
      values = lnc_ir_call_window(S, &regs[innerbase], (int)z, -1);
      outerargs = lnc_ir_stage_window(S, &regs[x], (uint32_t)y + 1u,
                                      values.values, (uint32_t)values.count);
      if (lnc_call_into(S, outerargs.values, outerargs.count - 1, (int)imm,
                        &regs[x], -1) != (int)imm)
        lnc_runtime_error(S, "LNCIR1 outer call returned an invalid result count");
      lnc_ir_restore_window(S, &outerargs);
      lnc_ir_restore_window(S, &values);
    } else if (op == LNC_IR_CALLTAILRETURN) {
      lnc_ir_window values, outerargs;
      lnc_value discard;
      uint32_t innerbase = (uint32_t)x + y + 1u;
      int nresults;
      lnc_value *callout = outcap > 0 ? out : &discard;
      if (regs[x].tag != LNC_TFUNC || regs[innerbase].tag != LNC_TFUNC)
        lnc_runtime_error(S, "experimental IR open-return call requires function closures");
      values = lnc_ir_call_window(S, &regs[innerbase], (int)z, imm ? 1 : -1);
      outerargs = lnc_ir_stage_window(S, &regs[x], (uint32_t)y + 1u,
                                      values.values, (uint32_t)values.count);
      nresults = lnc_call_into(S, outerargs.values, outerargs.count - 1,
                               -1, callout, outcap);
      if (nresults < 0) lnc_runtime_error(S, "LNCIR1 open return call failed");
      lnc_ir_restore_window(S, &outerargs);
      lnc_ir_restore_window(S, &values);
      if (outn) *outn = nresults;
      status = 1; break;
    } else if (op == LNC_IR_CALLTAILVARARGS) {
      lnc_ir_window callargs;
      lnc_value discard;
      uint32_t nvarargs = nargs > z ? (uint32_t)nargs - z : 0;
      int nresults;
      lnc_value *callout = outcap > 0 ? out : &discard;
      if (regs[x].tag != LNC_TFUNC)
        lnc_runtime_error(S, "experimental IR open vararg return requires a function closure");
      callargs = lnc_ir_stage_window(S, &regs[x], (uint32_t)y + 1u,
                                     nvarargs ? S->temp_roots + savedtemp + z : NULL,
                                     nvarargs);
      nresults = lnc_call_into(S, callargs.values, callargs.count - 1,
                               -1, callout, outcap);
      lnc_ir_restore_window(S, &callargs);
      if (nresults < 0) lnc_runtime_error(S, "LNCIR1 open vararg return call failed");
      if (outn) *outn = nresults;
      status = 1; break;
    } else if (op == LNC_IR_TAILCALL) {
      lnc_value discard;
      lnc_value *callout = outcap > 0 ? out : &discard;
      int nresults;
      if (regs[x].tag != LNC_TFUNC)
        lnc_runtime_error(S, "experimental IR final call requires a function closure");
      nresults = lnc_call_into(S, &regs[x], (int)y, -1, callout, outcap);
      if (nresults < 0) lnc_runtime_error(S, "LNCIR1 final call failed");
      if (outn) *outn = nresults;
      status = 1; break;
    } else if (op == LNC_IR_JMP) { pc = imm; continue; }
    else if (op == LNC_IR_JMPIF || op == LNC_IR_JMPIFNOT) {
      int truthy = regs[x].tag != LNC_TNIL && !(regs[x].tag == LNC_TBOOL && !regs[x].u.b);
      if ((op == LNC_IR_JMPIF && truthy) || (op == LNC_IR_JMPIFNOT && !truthy)) pc = imm;
      else pc = z;
      continue;
    } else if (op == LNC_IR_SCRUB) {
      uint16_t i; for (i = 0; i < imm; i++) regs[x + i] = lnc_nilv();
    } else if (op == LNC_IR_RETURN) {
      uint16_t i;
      for (i = 0; i < imm && i < outcap; i++) out[i] = regs[x + i];
      if (outn) *outn = imm;
      status = 1; break;
    } else if (op == LNC_IR_RETURN_TOP) {
      uint32_t i, total;
      if (!open_live || z != open_base || z != (uint32_t)x + y || y > 15)
        lnc_runtime_error(S, "LNCIR1 invalid open return result window");
      total = (uint32_t)y + open_count;
      for (i = 0; i < y && i < (uint32_t)outcap; i++) out[i] = regs[x + i];
      for (i = 0; i < open_count && (uint64_t)y + i < (uint32_t)outcap; i++)
        out[y + i] = open_values[i];
      if (outn) *outn = (int)total;
      S->stacktop = open_saved_top;
      open_count = 0;
      open_live = 0;
      open_values = NULL;
      status = 1; break;
    } else if (op == LNC_IR_RETURNVARARGS) {
      uint32_t nvarargs = nargs > z ? (uint32_t)nargs - z : 0;
      uint64_t total = (uint64_t)y + (uint64_t)nvarargs;
      size_t copied, copied_args, i;
      if (total > INT_MAX) {
        why = "LNCIR1 vararg result count overflow"; status = -1; break;
      }
      copied = total < (uint64_t)outcap ? (size_t)total : (size_t)outcap;
      copied_args = copied > y ? copied - y : 0;
      /* Copy the fixed prefix first: out may start at the same Lua stack
       * address as this frame's regs, and an open-vararg suffix can overlap
       * those source registers. The varargs come from rooted temp storage. */
      for (i = 0; i < y && i < copied; i++) out[i] = regs[x + i];
      for (i = 0; i < copied_args; i++) out[y + i] = S->temp_roots[savedtemp + z + i];
      if (outn) *outn = (int)total;
      status = 1; break;
    } else if (op == LNC_IR_VARARGFIXED) {
      uint16_t i;
      for (i = 0; i < imm; i++)
        regs[x + i] = (uint32_t)y + i < nargs ? S->temp_roots[savedtemp + y + i] : lnc_nilv();
    }
    pc++;
  }
  S->frames = savedframes;
  S->stacktop = savedtop;
  S->ntemp = savedtemp;
  if (status == 0) {
    unsigned lastop = nins ? program[ins_at + (size_t)(nins - 1) * 9] : 0;
    size_t used;
    unsigned k, limit = nins < 32 ? nins : 32;
    used = (size_t)snprintf(whybuf, sizeof whybuf,
      "LNCIR1 fell off end without RETURN (regs=%u consts=%u pc=%u nins=%u ops=",
      (unsigned)nregs, (unsigned)nconst, (unsigned)pc, (unsigned)nins);
    for (k = 0; k < limit && used < sizeof whybuf; k++)
      used += (size_t)snprintf(whybuf + used, sizeof whybuf - used, "%s%u",
        k ? "," : "", (unsigned)program[ins_at + (size_t)k * 9]);
    (void)snprintf(whybuf + (used < sizeof whybuf ? used : sizeof whybuf - 1),
      used < sizeof whybuf ? sizeof whybuf - used : 1, ") last-op=%u", lastop);
    why = whybuf; status = -1;
  }
  if (status < 0 && err) *err = lnc_newstr_c(S, why);
  return status;
invalid:
  if (err) *err = lnc_newstr_c(S, why);
  return -1;
}

int lnc_ir_eval_subset(lnc_state *S, const unsigned char *program, size_t len,
                       lnc_value env, lnc_value *out, int outcap, int *outn,
                       lnc_value *err, uint32_t max_steps) {
  return lnc_ir_eval_subset_args(S, program, len, NULL, NULL, env, 0, NULL, 0, out, outcap,
                                 outn, err, max_steps, 0);
}

static int lnc_ir_closure_call(lnc_state *S, lnc_closure *cl,
                               lnc_value *args, int nargs,
                               lnc_value *out, int outcap) {
  jmp_buf jb;
  jmp_buf *olderr = S->errjmp;
  lnc_frame *oldframes = S->frames;
  int oldtop = S->stacktop;
  int oldntemp = S->ntemp;
  int oldnny = S->nny;
  int oldne = S->errhandling;
  int oldhooktail = S->hooktail;
  const char *oldwhere = S->where;
  lnc_value code = cl->upvals[0]->v;
  lnc_value env = cl->upvals[1]->v;
  int old_ir_active_calls = cl->ir_active_calls;
  int root_code;
  int n = 0;
  lnc_value err = lnc_nilv();
  if (code.tag != LNC_TSTR || outcap < 0 || (outcap > 0 && !out))
    lnc_runtime_error(S, "invalid experimental IR closure state");
  root_code = old_ir_active_calls > 0 || cl->ir_validated_code != code.u.gc;
  if (cl->ir_validated_code != code.u.gc) lnc_ir_clear_string_constants(S, cl);
  if (root_code) lnc_pushroot(S, code);
  cl->ir_active_calls = old_ir_active_calls + 1;
  if (setjmp(jb) == 0) {
    int status;
    double eval_t0 = lnc_now_us();
    S->errjmp = &jb;
    status = lnc_ir_eval_subset_args(S, (const unsigned char *)lnc_strdata(code),
                                    lnc_strlen(code), cl, code.u.gc, env,
                                    cl->nup >= 2 ? (uint16_t)(cl->nup - 2) : 0,
                                    args, nargs, out,
                                    outcap, &n, &err, 100000,
                                    cl->ir_validated_code == code.u.gc);
    lnc_dynstat("ir_exec", "closure", lnc_now_us() - eval_t0,
                status == 1 ? "ok=1" : "ok=0");
    if (status == 1 && old_ir_active_calls == 0) cl->ir_validated_code = code.u.gc;
    S->errjmp = olderr;
    S->nny = oldnny;
    S->where = oldwhere;
    if (root_code) lnc_poproot(S);
    cl->ir_active_calls = old_ir_active_calls;
    if (status != 1) lnc_error(S, err);
    return n;
  }
  err = S->error_value;
  S->frames = oldframes;
  S->stacktop = oldtop;
  S->errjmp = olderr;
  S->ntemp = oldntemp;
  S->nny = oldnny;
  S->hooktail = oldhooktail;
  S->callname = NULL;
  S->callwhat = NULL;
  S->calltail = 0;
  S->where = oldwhere;
  S->errhandling = oldne;
  cl->ir_active_calls = old_ir_active_calls;
  lnc_error(S, err);
  return 0;
}

static int lnc_ir_validate_bytes_context(const unsigned char *program, size_t len,
                                         uint16_t nup, unsigned depth,
                                         const char **why) {
  uint16_t nregs = 0, nconst = 0;
  uint32_t nins = 0, pc = 0;
  size_t at = 16, ins_at = 0;
  int ins_offset_valid = 0;
  unsigned char ctags[4096];
  uint32_t top_base = 0;
  int top_live = 0;
  if (!program || len < 16 || len > LNC_IR_MAX_PROGRAM_BYTES ||
      depth > LNC_IR_MAX_CLOSURE_DEPTH || memcmp(program, "LNCIR1\0\0", 8) != 0) goto invalid;
  nregs = lnc_ir_u16(program + 8);
  nconst = lnc_ir_u16(program + 10);
  nins = lnc_ir_u32(program + 12);
  if (nregs < 2 || nregs > 4096 || nconst > 4096 || nins == 0 || nins > 100000) goto invalid;
  memset(ctags, 0, sizeof ctags);
  for (pc = 0; pc < nconst; pc++) {
    unsigned tag;
    if (at >= len) goto invalid;
    tag = program[at]; ctags[pc] = (unsigned char)tag; at++;
    if (tag == 0) continue;
    if (tag == 1) { if (at >= len || program[at] > 1) goto invalid; at++; continue; }
    if (tag == 2 || tag == 3) { if (len - at < 8) goto invalid; at += 8; continue; }
    if (tag == 4) {
      uint16_t n;
      if (len - at < 2) goto invalid;
      n = lnc_ir_u16(program + at); at += 2;
      if (len - at < n) goto invalid;
      at += n; continue;
    }
    if (tag == 5) {
      uint32_t package_len, child_len;
      uint16_t child_nup, i;
      size_t package_at, child_at, expected;
      if (len - at < 4) goto invalid;
      package_len = lnc_ir_u32(program + at); at += 4;
      if (len - at < package_len || package_len < 6) goto invalid;
      package_at = at;
      child_len = lnc_ir_u32(program + package_at);
      child_nup = lnc_ir_u16(program + package_at + 4);
      expected = 6u + (size_t)child_nup * 3u + child_len;
      if (child_nup > 255 || expected != package_len) goto invalid;
      for (i = 0; i < child_nup; i++) {
        const unsigned char *d = program + package_at + 6u + (size_t)i * 3u;
        uint16_t slot = lnc_ir_u16(d + 1);
        if ((d[0] == 1 && slot >= nregs) || (d[0] == 2 && slot >= nup) ||
            (d[0] != 1 && d[0] != 2)) goto invalid;
      }
      child_at = package_at + 6u + (size_t)child_nup * 3u;
      if (depth >= LNC_IR_MAX_CLOSURE_DEPTH ||
          !lnc_ir_validate_bytes_context(program + child_at, child_len,
                                         child_nup, depth + 1, why)) goto invalid;
      at += package_len; continue;
    }
    goto invalid;
  }
  ins_at = at;
  ins_offset_valid = 1;
  if ((uint64_t)nins * 9u != (uint64_t)(len - ins_at)) goto invalid;
  for (pc = 0; pc < nins; pc++) {
    const unsigned char *q = program + ins_at + (size_t)pc * 9;
    unsigned op = q[0];
    uint16_t x = lnc_ir_u16(q + 1), y = lnc_ir_u16(q + 3);
    uint16_t z = lnc_ir_u16(q + 5), imm = lnc_ir_u16(q + 7);
    if (top_live && op != LNC_IR_CALLTOP && op != LNC_IR_SETLISTTOP &&
        op != LNC_IR_RETURN_TOP) goto invalid;
    if (op == LNC_IR_LOADK) { if (x == 0 || x >= nregs || imm >= nconst || ctags[imm] > 4) goto invalid; }
    else if (op == LNC_IR_MOVE) { if (x == 0 || x >= nregs || y == 0 || y >= nregs) goto invalid; }
    else if (op >= LNC_IR_ADD && op <= LNC_IR_LE) {
      if (x == 0 || x >= nregs || y == 0 || y >= nregs || z == 0 || z >= nregs) goto invalid;
    } else if (op == LNC_IR_GETENV || op == LNC_IR_SETENV) {
      if (x == 0 || x >= nregs || imm >= nconst || ctags[imm] != 4) goto invalid;
    } else if (op == LNC_IR_JMP) { if (imm >= nins) goto invalid; }
    else if (op == LNC_IR_JMPIF || op == LNC_IR_JMPIFNOT) {
      if (x == 0 || x >= nregs || z >= nins || imm >= nins) goto invalid;
    } else if (op == LNC_IR_SCRUB) {
      if (x == 0 || (uint32_t)x + imm > nregs) goto invalid;
    } else if (op == LNC_IR_RETURN) {
      if ((x == 0 && imm != 0) || (uint32_t)x + imm > nregs) goto invalid;
    } else if (op == LNC_IR_UNM) {
      if (x == 0 || x >= nregs || y == 0 || y >= nregs) goto invalid;
    } else if (op == LNC_IR_LEN) {
      if (x == 0 || x >= nregs || y == 0 || y >= nregs || z != 0 || imm != 0) goto invalid;
    } else if (op == LNC_IR_FORPREP || op == LNC_IR_FORLOOP) {
      if (x == 0 || (uint32_t)x + 4 >= nregs || y != 0 || z != 0 || imm >= nins) goto invalid;
    } else if (op == LNC_IR_SCRUBCELL) {
      if (x == 0 || x >= nregs || y != 0 || z != 0 || imm != 0) goto invalid;
    } else if (op == LNC_IR_NOT) {
      if (x == 0 || x >= nregs || y == 0 || y >= nregs || z != 0 || imm != 0) goto invalid;
    } else if (op == LNC_IR_CONCAT) {
      if (x == 0 || x >= nregs || y == 0 || y >= nregs || z == 0 || z >= nregs || imm != 0)
        goto invalid;
    } else if (op == LNC_IR_NEWTABLE) {
      if (x == 0 || x >= nregs) goto invalid;
    } else if (op == LNC_IR_SETLIST) {
      if (x == 0 || x >= nregs || (uint32_t)y + z > nregs ||
          z > 50 || imm == 0 || (uint32_t)imm + z > 65536u) goto invalid;
    } else if (op == LNC_IR_SETLISTTOP) {
      if (!top_live || x == 0 || x >= nregs || z > 49 || y == 0 ||
          (uint32_t)y + z != top_base || (uint64_t)imm + z > 65536u ||
          top_base >= nregs) goto invalid;
      top_live = 0;
    } else if (op == LNC_IR_RETURN_TOP) {
      if (!top_live || x == 0 || y > 15 || z != (uint32_t)x + y ||
          z != top_base || z >= nregs || imm != 0) goto invalid;
      top_live = 0;
    } else if (op == LNC_IR_SETLISTCALL) {
      uint32_t prefix = (uint32_t)(z & 255u);
      uint32_t callnargs = (uint32_t)(z >> 8);
      if (prefix > 49 || y < prefix || x == 0 || x >= nregs ||
          y == 0 || (uint32_t)y + callnargs + 2u > nregs || imm == 0) goto invalid;
    } else if (op == LNC_IR_SETLISTVARARGS) {
      uint32_t prefix = (uint32_t)(z & 63u);
      if (x == 0 || x >= nregs || y == 0 || y >= nregs || prefix > 49 || y < prefix ||
          imm == 0 || (uint32_t)imm + prefix > 65536u) goto invalid;
    } else if (op == LNC_IR_GETTABLE || op == LNC_IR_SETTABLE) {
      if (x == 0 || x >= nregs || y == 0 || y >= nregs || z == 0 || z >= nregs) goto invalid;
    } else if (op == LNC_IR_GETFIELD || op == LNC_IR_SETFIELD) {
      if (x == 0 || x >= nregs || y == 0 || y >= nregs || imm >= nconst || ctags[imm] != 4) goto invalid;
    } else if (op == LNC_IR_CALL) {
      if (x == 0 || y > 16 || z > 8 ||
          (uint32_t)x + y + 2u > nregs || (uint32_t)x + z > nregs) goto invalid;
    } else if (op == LNC_IR_CALLTOP) {
      if (x == 0 || x >= nregs || y > 16 || z > 1 ||
          (uint32_t)x + y + 1u > nregs) goto invalid;
      if (z) {
        if (!top_live || y > 15 || top_base != (uint32_t)x + y + 1u ||
            (uint32_t)x + y + 2u > nregs) goto invalid;
      } else if (top_live) goto invalid;
      if (imm == 0xffffu) {
        top_live = 1;
        top_base = x;
      } else if (imm == 0xfffeu) {
        if (!z) goto invalid;
        top_live = 0;
      } else {
        if (imm > 8 || (uint32_t)x + imm > nregs) goto invalid;
        top_live = 0;
      }
    } else if (op == LNC_IR_CALLRETURN) {
      uint32_t callbase = (uint32_t)x + y;
      if (x == 0 || z > 16 || imm != 0 || callbase == 0 ||
          callbase + z + 2u > nregs) goto invalid;
    } else if (op == LNC_IR_CALLTAIL) {
      uint32_t innerbase = (uint32_t)x + y + 1u;
      if (x == 0 || y > 15 || imm > 8 || innerbase + z + 1u > nregs) goto invalid;
    } else if (op == LNC_IR_CALLTAILRETURN) {
      uint32_t innerbase = (uint32_t)x + y + 1u;
      if (x == 0 || y > 15 || imm > 1 || innerbase + z + 1u > nregs) goto invalid;
    } else if (op == LNC_IR_CALLTAILVARARGS) {
      if (x == 0 || y > 15 || z > 1023 || imm != 0 ||
          (uint32_t)x + y + 1u > nregs) goto invalid;
    } else if (op == LNC_IR_CALLVARARGS) {
      if (x == 0 || y > 15 || z > 1023 || imm > 8 ||
          (uint32_t)x + y + 1u > nregs || (uint32_t)x + imm > nregs) goto invalid;
    } else if (op == LNC_IR_CALLTAILVARARGSCALL) {
      uint32_t innerbase = (uint32_t)x + y + 1u;
      uint32_t innerprefix = z & 15u;
      uint32_t paramoff = z >> 4;
      uint32_t outer_nres = imm & 0x7fffu;
      if (x == 0 || y > 15 || paramoff > 1023 || outer_nres > 8 ||
          innerbase + innerprefix + 2u > nregs ||
          (uint32_t)x + outer_nres > nregs) goto invalid;
    } else if (op == LNC_IR_CALLTAILVARARGSCALLRETURN) {
      uint32_t innerbase = (uint32_t)x + y + 1u;
      uint32_t innerprefix = z & 15u;
      uint32_t paramoff = z >> 4;
      if (x == 0 || y > 15 || paramoff > 1023 || (imm & 0x7fffu) != 0 ||
          innerbase + innerprefix + 2u > nregs)
        goto invalid;
    } else if (op == LNC_IR_RETURNVARARGS) {
      if (x == 0 || x >= nregs || (uint32_t)x + y > nregs || z > 1023 || imm != 0) goto invalid;
    } else if (op == LNC_IR_VARARGFIXED) {
      if (x == 0 || x >= nregs || (uint32_t)x + imm > nregs || y > 1023 || z != 0) goto invalid;
    } else if (op == LNC_IR_ARGFIXED) {
      if (x == 0 || (uint32_t)x + imm > nregs || y != 0 || z != 0) goto invalid;
    } else if (op == LNC_IR_GETUPVAL) {
      if (x == 0 || x >= nregs || y >= nup || z != 0 || imm != 0) goto invalid;
    } else if (op == LNC_IR_SETUPVAL) {
      if (x >= nup || y == 0 || y >= nregs || z != 0 || imm != 0) goto invalid;
    } else if (op == LNC_IR_NEWCELL) {
      if (x >= nregs || z > 1 || (z && y >= nregs) || (!z && y != 0) || imm != 0) goto invalid;
    } else if (op == LNC_IR_GETCELL) {
      if (x == 0 || x >= nregs || y >= nregs || z != 0 || imm != 0) goto invalid;
    } else if (op == LNC_IR_SETCELL) {
      if (x >= nregs || y == 0 || y >= nregs || z != 0 || imm != 0) goto invalid;
    } else if (op == LNC_IR_TBC) {
      if (x >= nregs || y > 1 || z != 0 || imm != 0) goto invalid;
    } else if (op == LNC_IR_CLOSE) {
      if (x > nregs || y != 0 || z != 0 || imm != 0) goto invalid;
    } else if (op == LNC_IR_TAILCALL) {
      if (x == 0 || y > 16 || (uint32_t)x + y + 1u > nregs || z != 0 || imm != 0)
        goto invalid;
    } else if (op == LNC_IR_CLOSURE) {
      if (x == 0 || x >= nregs || imm >= nconst || ctags[imm] != 5 || y != 0 || z != 0) goto invalid;
    } else goto invalid;
  }
  if (top_live) goto invalid;
  return 1;
invalid:
  if (getenv("LUANC_IR_DEBUG")) {
    const unsigned char *bad = (ins_offset_valid && program && ins_at <= len && pc < nins &&
      (uint64_t)nins * 9u <= (uint64_t)(len - ins_at)) ?
      program + ins_at + (size_t)pc * 9u : NULL;
    if (bad)
      fprintf(stderr, "luanc ir: invalid serialized window program len=%lu regs=%u consts=%u ins=%u pc=%u op=%u x=%u y=%u z=%u imm=%u top=%u base=%u\n",
              (unsigned long)len, (unsigned)nregs, (unsigned)nconst, (unsigned)nins,
              (unsigned)pc, (unsigned)bad[0], (unsigned)lnc_ir_u16(bad + 1),
              (unsigned)lnc_ir_u16(bad + 3), (unsigned)lnc_ir_u16(bad + 5),
              (unsigned)lnc_ir_u16(bad + 7), (unsigned)top_live, (unsigned)top_base);
    else
      fprintf(stderr, "luanc ir: invalid serialized window program len=%lu regs=%u consts=%u ins=%u pc=%u\n",
              (unsigned long)len, (unsigned)nregs, (unsigned)nconst,
              (unsigned)nins, (unsigned)pc);
  }
  if (why) *why = "invalid LNCIR1 program";
  return 0;
}

static int lnc_ir_validate_bytes(const unsigned char *program, size_t len,
                                 const char **why) {
  return lnc_ir_validate_bytes_context(program, len, 0, 0, why);
}

/* The tiered JIT slice promotes only a structurally restricted opcode set:
 * numeric/boolean/nil constants, register moves, bounded copies of incoming
 * varargs, arithmetic, comparisons, validated numeric FORPREP/FORLOOP control
 * flow, branches, and exactly one result from every RETURN. Unused string
 * constants may exist in a chunk's pool, but loading one, calls, environment access, tables, and all other operations
 * stay interpreted. Arithmetic still uses the same runtime helpers as the IR
 * evaluator; numeric-string conversion and runtime __add/__sub/etc. methods
 * may therefore be observable. This is not a guarantee that all inputs are
 * effect-free or a sandbox boundary. */
#ifdef LNC_JIT
static int lnc_ir_jit_eligible(const unsigned char *program, size_t len,
                               const char **reason) {
  uint16_t nconst = lnc_ir_u16(program + 10);
  uint32_t nins = lnc_ir_u32(program + 12), pc;
  size_t at = 16;
  unsigned char const_tags[4096];
  int returns = 0;
  uint16_t i;
  (void)len; /* caller first validates the complete serialized payload */
  if (reason) *reason = "unsupported-opcode-or-effect";
  for (i = 0; i < nconst; i++) {
    unsigned tag = program[at++];
    const_tags[i] = (unsigned char)tag;
    if (tag == 0) continue;
    if (tag == 1) { at++; continue; }
    if (tag == 2 || tag == 3) { at += 8; continue; }
    if (tag == 4) {
      at += 2 + lnc_ir_u16(program + at);
      continue;
    }
    if (tag == 5) {
      if (reason) *reason = "nested-closure";
      if (getenv("LUANC_JIT_DEBUG"))
        fprintf(stderr, "luanc tiered-jit: ineligible constant tag=5 index=%u reason=nested-closure\n",
                (unsigned)i);
      return 0;
    }
    if (reason) *reason = "invalid-constant";
    if (getenv("LUANC_JIT_DEBUG"))
      fprintf(stderr, "luanc tiered-jit: ineligible constant tag=%u index=%u reason=invalid-constant\n",
              tag, (unsigned)i);
    return 0;
  }
  for (pc = 0; pc < nins; pc++) {
    const unsigned char *q = program + at + (size_t)pc * 9;
    unsigned op = q[0];
    uint16_t imm = lnc_ir_u16(q + 7);
    if (op == LNC_IR_LOADK) {
      if (imm >= nconst || const_tags[imm] > 3) {
        if (reason) *reason = "string-or-invalid-loadk";
        return 0;
      }
    }
    if (op == LNC_IR_RETURN) {
      if (imm != 1) {
        if (reason) *reason = "non-single-return";
        return 0;
      }
      returns++;
    } else if (op == LNC_IR_LOADK || op == LNC_IR_MOVE ||
               op == LNC_IR_VARARGFIXED ||
               (op >= LNC_IR_ADD && op <= LNC_IR_LE) || op == LNC_IR_UNM ||
               op == LNC_IR_FORPREP || op == LNC_IR_FORLOOP ||
               op == LNC_IR_JMP || op == LNC_IR_JMPIF ||
               op == LNC_IR_JMPIFNOT || op == LNC_IR_SCRUB) {
      continue;
    } else {
      if (reason) *reason = "unsupported-opcode";
      if (getenv("LUANC_JIT_DEBUG"))
        fprintf(stderr, "luanc tiered-jit: ineligible opcode=%u pc=%u imm=%u\n",
                op, pc, imm);
      return 0;
    }
  }
  return returns != 0;
}

static const char *const lnc_ir_tiered_upnames[] = {
  "ir", "environment", "source", "chunkname", "jit", "calls"
};

static int lnc_ir_tiered_closure_call(lnc_state *S, lnc_closure *cl,
                                      lnc_value *args, int nargs,
                                      lnc_value *out, int outcap) {
  jmp_buf jb;
  jmp_buf *olderr = S->errjmp;
  lnc_frame *oldframes = S->frames;
  int oldtop = S->stacktop;
  int oldntemp = S->ntemp;
  int oldnny = S->nny;
  int oldne = S->errhandling;
  int oldhooktail = S->hooktail;
  const char *oldwhere = S->where;
  lnc_value code = cl->upvals[0]->v;
  lnc_value env = cl->upvals[1]->v;
  lnc_value source = cl->upvals[2]->v;
  lnc_value name = cl->upvals[3]->v;
  lnc_value native = cl->upvals[4]->v;
  int old_ir_active_calls = cl->ir_active_calls;
  int root_code;
  int n = 0;
  lnc_value native_inline[17];
  lnc_value *volatile native_heap = NULL;
  lnc_value err = lnc_nilv();
  if (code.tag != LNC_TSTR || outcap < 0 || (outcap > 0 && !out))
    lnc_runtime_error(S, "invalid tiered IR closure state");
  root_code = old_ir_active_calls > 0 || cl->ir_validated_code != code.u.gc;
  if (cl->ir_validated_code != code.u.gc) lnc_ir_clear_string_constants(S, cl);
  if (root_code) lnc_pushroot(S, code);
  cl->ir_active_calls = old_ir_active_calls + 1;
  if (setjmp(jb) == 0) {
    S->errjmp = &jb;
    if (native.tag == LNC_TFUNC) {
      lnc_value *base = native_inline;
      size_t slots;
      if (nargs < 0 || (nargs > 0 && !args))
        lnc_runtime_error(S, "invalid native tier argument window");
      slots = (size_t)nargs + 1u;
      if (slots > sizeof(native_inline) / sizeof(native_inline[0])) {
        if (slots > SIZE_MAX / sizeof(*native_heap))
          lnc_runtime_error(S, "native tier argument window is too large");
        native_heap = (lnc_value *)malloc(slots * sizeof(*native_heap));
        if (!native_heap) lnc_runtime_error(S, "cannot allocate native tier call window");
        base = (lnc_value *)native_heap;
      }
      base[0] = native;
      if (nargs > 0) memcpy(base + 1, args, (size_t)nargs * sizeof(*args));
      n = lnc_call(S, base, nargs, 1);
      if (outcap > 0) out[0] = base[0];
      if (native_heap) {
        free((void *)native_heap);
        native_heap = NULL;
      }
      if (getenv("LUANC_JIT_DEBUG"))
        fprintf(stderr, "luanc tiered-jit: dispatch=native\n");
      S->errjmp = olderr;
      S->nny = oldnny;
      S->where = oldwhere;
      if (root_code) lnc_poproot(S);
      cl->ir_active_calls = old_ir_active_calls;
      return n;
    }
    {
      double eval_t0 = lnc_now_us();
      int status = lnc_ir_eval_subset_args(S, (const unsigned char *)lnc_strdata(code),
                                           lnc_strlen(code), cl, code.u.gc, env, 0, args, nargs, out,
                                           outcap, &n, &err, 100000,
                                           cl->ir_validated_code == code.u.gc);
      lnc_dynstat("ir_exec", "tiered-closure", lnc_now_us() - eval_t0,
                  status == 1 ? "ok=1" : "ok=0");
      if (status != 1) {
        if (root_code) lnc_poproot(S);
        cl->ir_active_calls = old_ir_active_calls;
        S->errjmp = olderr;
        S->nny = oldnny;
        S->where = oldwhere;
        lnc_error(S, err);
      }
      if (old_ir_active_calls == 0) cl->ir_validated_code = code.u.gc;
    }
    {
      lnc_value calls = cl->upvals[5]->v;
      int64_t count = calls.tag == LNC_TINT ? calls.u.i : 0;
      if (count < LNC_IR_JIT_HOT_THRESHOLD) {
        count++;
        cl->upvals[5]->v = lnc_intv(count);
        if (count == LNC_IR_JIT_HOT_THRESHOLD) {
          lnc_value promoted = lnc_jit_compile_tiered(S, source, name, env);
          if (promoted.tag == LNC_TFUNC) cl->upvals[4]->v = promoted;
        }
      }
    }
    S->errjmp = olderr;
    S->nny = oldnny;
    S->where = oldwhere;
    if (root_code) lnc_poproot(S);
    cl->ir_active_calls = old_ir_active_calls;
    return n;
  }
  err = S->error_value;
  S->frames = oldframes;
  S->stacktop = oldtop;
  S->errjmp = olderr;
  S->ntemp = oldntemp;
  S->nny = oldnny;
  S->hooktail = oldhooktail;
  S->callname = NULL;
  S->callwhat = NULL;
  S->calltail = 0;
  S->where = oldwhere;
  S->errhandling = oldne;
  if (native_heap) free((void *)native_heap);
  cl->ir_active_calls = old_ir_active_calls;
  lnc_error(S, err);
  return 0;
}
#endif

lnc_value lnc_ir_new_closure(lnc_state *S, const unsigned char *program,
                             size_t len, lnc_value env, lnc_value *err) {
  lnc_value code, closure;
  const char *why = "invalid LNCIR1 program";
  if (err) *err = lnc_nilv();
  if (!S || !program || !len || len > (size_t)1024 * 1024)
    return lnc_nilv();
  if (!lnc_ir_validate_bytes(program, len, &why)) {
    if (err) *err = lnc_newstr_c(S, why);
    return lnc_nilv();
  }
  lnc_pushroot(S, env);
  code = lnc_newstr(S, (const char *)program, len);
  lnc_pushroot(S, code);
  closure = lnc_newcclosure_up(S, lnc_ir_closure_call, 2);
  lnc_pushroot(S, closure);
  ((lnc_closure *)closure.u.gc)->upvals[0] = lnc_newupval(S, code);
  ((lnc_closure *)closure.u.gc)->upvals[1] = lnc_newupval(S, env);
  ((lnc_closure *)closure.u.gc)->ir_validated_code = code.u.gc;
  lnc_poproot(S);
  lnc_poproot(S);
  lnc_poproot(S);
  return closure;
}

lnc_value lnc_ir_new_tiered_closure(lnc_state *S, const unsigned char *program,
                                    size_t len, lnc_value env, lnc_value source,
                                    lnc_value name, lnc_value *err) {
  const char *why = "invalid LNCIR1 program";
  if (err) *err = lnc_nilv();
  if (!S || !program || !len || len > (size_t)1024 * 1024 ||
      source.tag != LNC_TSTR || (name.tag != LNC_TSTR && name.tag != LNC_TNIL))
    return lnc_nilv();
  if (!lnc_ir_validate_bytes(program, len, &why)) {
    if (err) *err = lnc_newstr_c(S, why);
    return lnc_nilv();
  }
#ifndef LNC_JIT
  (void)env; (void)source; (void)name;
  if (err) *err = lnc_newstr_c(S, "tiered JIT loading is unavailable on this target");
  return lnc_nilv();
#else
  lnc_value code, owned_source, owned_name, closure;
  const char *reason = NULL;
  if (!lnc_ir_jit_eligible(program, len, &reason)) {
    if (getenv("LUANC_JIT_DEBUG"))
      fprintf(stderr, "luanc tiered-jit: fallback=IR reason=%s\n",
              reason ? reason : "unknown");
    return lnc_ir_new_closure(S, program, len, env, err);
  }
  lnc_pushroot(S, env);
  lnc_pushroot(S, source);
  lnc_pushroot(S, name);
  code = lnc_newstr(S, (const char *)program, len);
  lnc_pushroot(S, code);
  owned_source = lnc_newstr(S, lnc_strdata(source), lnc_strlen(source));
  lnc_pushroot(S, owned_source);
  if (name.tag == LNC_TSTR)
    owned_name = lnc_newstr(S, lnc_strdata(name), lnc_strlen(name));
  else
    owned_name = lnc_newstr_c(S, "=(load)");
  lnc_pushroot(S, owned_name);
  closure = lnc_newcclosure_up(S, lnc_ir_tiered_closure_call, 6);
  lnc_pushroot(S, closure);
  ((lnc_closure *)closure.u.gc)->upnames = lnc_ir_tiered_upnames;
  ((lnc_closure *)closure.u.gc)->upvals[0] = lnc_newupval(S, code);
  ((lnc_closure *)closure.u.gc)->upvals[1] = lnc_newupval(S, env);
  ((lnc_closure *)closure.u.gc)->upvals[2] = lnc_newupval(S, owned_source);
  ((lnc_closure *)closure.u.gc)->upvals[3] = lnc_newupval(S, owned_name);
  ((lnc_closure *)closure.u.gc)->upvals[4] = lnc_newupval(S, lnc_nilv());
  ((lnc_closure *)closure.u.gc)->upvals[5] = lnc_newupval(S, lnc_intv(0));
  ((lnc_closure *)closure.u.gc)->ir_validated_code = code.u.gc;
  lnc_poproot(S);
  lnc_poproot(S);
  lnc_poproot(S);
  lnc_poproot(S);
  lnc_poproot(S);
  lnc_poproot(S);
  lnc_poproot(S);
  return closure;
#endif
}
#endif
