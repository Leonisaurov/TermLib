/* LuaNC native runtime implementation.
 *
 * No interpreter: this file provides value semantics and services.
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
/* Short strings are interned (like the reference): equal byte sequences
 * share one object, so allocation, memory and string-key lookups all
 * shrink.  The intern table holds no GC marks - it is a weak cache: the
 * sweep drops entries whose string is unreachable. */
#define LNC_MAXSHORTLEN 64
#define LNC_STRTOMB ((lnc_str *)(uintptr_t)1)
static void lnc_strt_rehash(lnc_state *S, size_t newcap);
#define LNC_MININT INT64_MIN
#define LNC_MAXINT INT64_MAX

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
#ifdef LNC_INTEROP
    case LNC_TUSERDATA:
#endif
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
  lnc_memfree(S, c, sz);
}

/* Weak tables ------------------------------------------------------- */

static lnc_value lnc_table_getcstr(lnc_table *t, const char *key);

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
#ifdef LNC_INTEROP
    case LNC_TUSERDATA:
#endif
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
    /* Same as the current thread's frames: the running closure is a C
     * pointer in the frame, not a stack slot. */
    if (fr->cl) lnc_markobj(S, &fr->cl->hdr);
    for (i = 0; i < fr->n; i++) lnc_markvalue(S, fr->r[i]);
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
#ifdef LNC_INTEROP
      case LNC_GCUSERDATA: {
        lnc_udata *u = (lnc_udata *)o;
        int k;
        lnc_markobj(S, (lnc_gcobj *)u->metatable);
        for (k = 0; k < u->nuvalue; k++) lnc_markvalue(S, u->uv[k]);
        break;
      }
#endif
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
                      n->value.tag == LNC_TFILE
#ifdef LNC_INTEROP
                      || n->value.tag == LNC_TUSERDATA
#endif
                      ) && !n->value.u.gc->marked) {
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
#ifdef LNC_INTEROP
  if (o->type == LNC_GCUSERDATA) {
    v = lnc_gcv(LNC_TUSERDATA, o);
  } else
#endif
  if (o->type == LNC_GCTABLE) {
    v = lnc_tablev((lnc_table *)o);
  } else {
    return;
  }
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
    /* The running closure is a C pointer in the frame, not a stack slot:
     * without this a collection during the call could free the function
     * that is executing (reached by lazy pool initialization under GC
     * stress). */
    if (fr->cl) lnc_markobj(S, &fr->cl->hdr);
    for (i = 0; i < fr->n; i++) lnc_markvalue(S, fr->r[i]);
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
#ifdef LNC_INTEROP
            lnc_interop_thread_freed(S, t);
#endif
            lnc_thread_free_contents(S, t);
            lnc_memfree(S, o, sizeof(lnc_thread));
            break;
          }
#ifdef LNC_INTEROP
          case LNC_GCUSERDATA: {
            lnc_udata *u = (lnc_udata *)o;
            lnc_memfree(S, o, u->total);
            break;
          }
#endif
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
  if (!S->gc_enabled || S->gcstop) return;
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

#ifdef LNC_DYNAMIC
/* Defined with lnc_load_dynamic below; the shutdown path frees its nodes. */
static void lnc_dynmods_free(void *head);
#endif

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
#ifdef LNC_INTEROP
        lnc_interop_thread_freed(S, (lnc_thread *)o);
#endif
        lnc_thread_free_contents(S, (lnc_thread *)o);
        free(o);
        break;
#ifdef LNC_INTEROP
      case LNC_GCUSERDATA: {
        lnc_udata *u = (lnc_udata *)o;
        free(u);
        break;
      }
#endif
      default: free(o); break;
    }
    o = next;
  }
  while (S->rootblocks) {
    lnc_rootblock *n = S->rootblocks;
    S->rootblocks = n->next;
    free(n);
  }
  if (S->aot_pools) {
    int i;
    for (i = 0; i < S->aot_npools; i++) free(S->aot_pools[i]);
    free(S->aot_pools);
    S->aot_pools = NULL;
    S->aot_npools = 0;
  }
  free(S->markstack);
  free(S->weaklist);
  free(S->tailbuf);
  free(S->temp_roots);
  free(S->tbc);
  free(S->stack);
  free(S->finobj);
  free(S->strt);
#ifdef LNC_DYNAMIC
  /* The dlopen handles stay loaded (their code may be referenced by closures
   * until the process ends), but the per-state bookkeeping is this state's
   * memory and goes with it. */
  lnc_dynmods_free(S->dynmods);
  S->dynmods = NULL;
#endif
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

#ifdef LNC_INTEROP
void lnc_removeroot(lnc_state *S, lnc_rootblock *rb) {
  lnc_rootblock **p = &S->rootblocks;
  while (*p && *p != rb) p = &(*p)->next;
  if (*p) { *p = rb->next; free(rb); }
}
#endif

lnc_value *lnc_aot_pool(lnc_state *S, int id, int npool, int nconst) {
  if (!S->aot_pools) {
    if (id >= npool) lnc_runtime_error(S, "AOT pool id out of range");
    S->aot_pools = (lnc_value **)calloc((size_t)npool, sizeof(lnc_value *));
    if (!S->aot_pools) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
    S->aot_npools = npool;
  }
  if (!S->aot_pools[id]) {
    S->aot_pools[id] = (lnc_value *)calloc((size_t)nconst, sizeof(lnc_value));
    if (!S->aot_pools[id]) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
    lnc_addroot(S, S->aot_pools[id], nconst);
  }
  return S->aot_pools[id];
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

static void lnc_rawset_body(lnc_state *S, lnc_value tv, lnc_value kv, lnc_value vv) {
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

void lnc_rawset(lnc_state *S, lnc_value tv, lnc_value kv, lnc_value vv) {
  /* The key and the value may be fresh objects held only in C locals, and
   * growing the table allocates: a collection must not run and free them
   * mid-operation.  Nothing here calls back into Lua, so a short pause of
   * the collector is enough (and is restored even when the operation
   * raises, by the protected-call error path). */
  int stop = S->gcstop;
  S->gcstop = stop + 1;
  lnc_rawset_body(S, tv, kv, vv);
  S->gcstop = stop;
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

#ifdef LNC_INTEROP
/* Full userdata (interop extension): metatable, `nuvalue` user values and
 * `size` bytes of payload, all in one GC allocation.  The payload is aligned
 * for any C type and its address is stable for the object's lifetime. */
lnc_value lnc_newuserdata(lnc_state *S, size_t size, int nuvalue) {
  size_t off, total, align = _Alignof(max_align_t);
  lnc_udata *u;
  int i;
  if (nuvalue < 0) nuvalue = 0;
  off = offsetof(lnc_udata, uv) + (size_t)nuvalue * sizeof(lnc_value);
  off = (off + align - 1) & ~(align - 1);
  total = off + size;
  lnc_checkgc(S);
  u = (lnc_udata *)lnc_gcnew(S, LNC_GCUSERDATA, total);
  u->metatable = NULL;
  u->len = size;
  u->nuvalue = nuvalue;
  u->total = total;
  for (i = 0; i < nuvalue; i++) u->uv[i] = lnc_nilv();
  memset((char *)u + off, 0, size);
  return lnc_gcv(LNC_TUSERDATA, u);
}

lnc_value lnc_newlightud(void *p) {
  lnc_value v;
  v.tag = LNC_TLIGHTUD;
  v.u.gc = (lnc_gcobj *)p;
  return v;
}

void *lnc_touserdata(lnc_value v) {
  if (v.tag == LNC_TLIGHTUD) return (void *)v.u.gc;
  if (v.tag == LNC_TUSERDATA) {
    lnc_udata *u = (lnc_udata *)v.u.gc;
    size_t off = offsetof(lnc_udata, uv) + (size_t)u->nuvalue * sizeof(lnc_value);
    size_t align = _Alignof(max_align_t);
    off = (off + align - 1) & ~(align - 1);
    return (char *)u + off;
  }
  return NULL;
}

int lnc_isuserdata(lnc_value v) { return v.tag == LNC_TUSERDATA; }
int lnc_islightud(lnc_value v) { return v.tag == LNC_TLIGHTUD; }
#endif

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

int lnc_call(lnc_state *S, lnc_value *base, int nargs, int nres) {
  lnc_value *outbase = base;
  lnc_frame *outowner;
  int outcap;
  int have_tailframe = 0;
  lnc_frame tailfr;
  const char *tailwhere_kept = NULL;
  int rooted = 0;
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
    if ((size_t)used_ > limit_) lnc_runtime_error(S, "stack overflow");
  }
  if (!lnc_in_stack(S, base)) {
    /* base may live in a plain C array (the generated main does this), which
     * the GC does not scan.  Root the function and its arguments for the
     * whole call, not just the collection below: the running frame keeps the
     * closure in C memory, so a collection during the call could free it
     * (heap-use-after-free in debug.getinfo under GC stress).  On error the
     * roots are dropped by the protected call that catches it (ntemp). */
    int i;
    for (i = 0; i <= nargs; i++) lnc_pushroot(S, base[i]);
    rooted = nargs + 1;
  }
  outowner = lnc_owner_frame(S, outbase);
  lnc_checkgc(S);
  if (nres >= 0) {
    outcap = nres;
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
      n = cl->f.lfn(S, cl, base + 1, nargs, outbase, outcap);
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
      if (rooted) S->ntemp -= rooted;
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
    if (rooted) S->ntemp -= rooted;
    return n;
  }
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
#ifdef LNC_INTEROP
    case LNC_TUSERDATA: return "userdata";
#endif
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
#ifdef LNC_INTEROP
  else if (v.tag == LNC_TUSERDATA) mt = ((lnc_udata *)v.u.gc)->metatable;
#endif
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

static lnc_value lnc_table_getcstr(lnc_table *t, const char *key) {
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
#ifdef LNC_INTEROP
  if (v.tag == LNC_TUSERDATA) return ((lnc_udata *)v.u.gc)->metatable;
#endif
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
#ifdef LNC_INTEROP
  else if (v.tag == LNC_TUSERDATA) ((lnc_udata *)v.u.gc)->metatable = mt;
#endif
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
#ifdef LNC_INTEROP
    case LNC_TUSERDATA: {
      lnc_value m1;
      if (a.u.gc == b.u.gc) return 1;
      /* Lua 5.4: __eq comes from the first operand, else from the second. */
      m1 = lnc_metamethod(S, a, "__eq");
      if (m1.tag == LNC_TNIL) m1 = lnc_metamethod(S, b, "__eq");
      if (m1.tag == LNC_TNIL) return 0;
      return lnc_truthy(lnc_callmeta(S, m1, a, b, "__eq"));
    }
#endif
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
    case LNC_TTABLE: case LNC_TFUNC: case LNC_TFILE: case LNC_TTHREAD: case LNC_TLIGHT:
#ifdef LNC_INTEROP
    case LNC_TUSERDATA:
#endif
    {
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
#ifdef LNC_INTEROP
        else if (v.tag == LNC_TUSERDATA) {
          lnc_udata *u = (lnc_udata *)v.u.gc;
          if (u->metatable) {
            lnc_value nm = lnc_table_getcstr(u->metatable, "__name");
            if (nm.tag == LNC_TSTR) name = ((lnc_str *)nm.u.gc)->data;
          }
        }
#endif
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
  int oldgcstop = S->gcstop;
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
  S->gcstop = oldgcstop;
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
  int oldgcstop = S->gcstop;
  const char *oldwhere = S->where;
  if (nargs < 1) {
    lnc_runtime_error(S, "bad argument #1 to 'pcall' (value expected)");
  }
  /* pcall installs no message handler for its protected call (the
   * reference passes errfunc = 0), so errors it catches never reach an
   * enclosing xpcall handler. */
  S->errhandler = lnc_nilv();
  S->errhandling = 0;
  if (setjmp(jb) == 0) {
    int n;
    S->errjmp = &jb;
    n = lnc_call(S, args, nargs - 1, -1);
    S->errjmp = olderr;
    S->nny = oldnny;
    S->errhandler = oldhandler;
    S->errhandling = oldne;
    S->where = oldwhere;
    S->gcstop = oldgcstop;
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
    S->errhandling = 0;
    S->gcstop = oldgcstop;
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
  int oldgcstop = S->gcstop;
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
    S->gcstop = oldgcstop;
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
    S->gcstop = oldgcstop;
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
    S->gcstop = 0;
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
#include <unistd.h>
#include <sys/stat.h>
#include <sys/types.h>

#define LNC_DYNABI "luanc-dynamic-6"

/* Content signature of the runtime this host carries (set by build.lua from
 * the runtime sources); dynamic modules export theirs and must match. */
#ifndef LNC_RUNTIME_SIG
#define LNC_RUNTIME_SIG "unspecified"
#endif

/* One loaded shared module per cache key; the handle stays open for the
 * life of the process (its code may be referenced by live closures). */
struct lnc_dynmod {
  struct lnc_dynmod *next;
  uint64_t key;
  void *handle;
  int inited;
};
typedef struct lnc_dynmod lnc_dynmod;

static void lnc_dynmods_free(void *head) {
  lnc_dynmod *mod = (lnc_dynmod *)head;
  while (mod) {
    lnc_dynmod *next = mod->next;
    free(mod);
    mod = next;
  }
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

#if defined(__linux__)
#include <unistd.h>
#endif
static const char *lnc_compiler_path(void) {
  const char *env = getenv("LUANC_BIN");
  static char buf[1300];
  if (env && *env) return env;
#if defined(__linux__)
  /* The compiler shipped next to this executable is the one to use: the
   * native distribution installs bin/luamake and bin/luanc together, so no
   * PATH or environment setup is required. */
  {
    char exe[1024];
    ssize_t len = readlink("/proc/self/exe", exe, sizeof exe - 1);
    if (len > 0) {
      char *slash;
      exe[len] = '\0';
      slash = strrchr(exe, '/');
      if (slash) {
        *slash = '\0';
        snprintf(buf, sizeof buf, "%s/luanc", exe);
        if (access(buf, X_OK) == 0) return buf;
        snprintf(buf, sizeof buf, "%s/../bin/luanc", exe);
        if (access(buf, X_OK) == 0) return buf;
      }
    }
  }
#endif
  return "luanc";
}

lnc_value lnc_load_dynamic(lnc_state *S, lnc_value chunk, lnc_value name, lnc_value env, lnc_value *err) {
  *err = lnc_nilv();
#ifndef LNC_DYNAMIC
  (void)chunk; (void)name; (void)env;
  *err = lnc_newstr_c(S, "dynamic code loading is not available in strict AOT mode");
  return lnc_nilv();
#else
  lnc_str *src = (lnc_str *)chunk.u.gc;
  const char *compiler = lnc_compiler_path();
  const char *cc = getenv("CC");
  char dir[1024], sopath[1200], hashpath[1200], tmpso[1200], tmpsrc[1200];
  char chunkid[512];
  uint64_t key = 1469598103934665603ULL;
  char *so = NULL, *want = NULL;
  size_t solen = 0, wantlen = 0;
  int valid = 0, fresh = 0;
  double t0;
  lnc_dynmod *mod;
  void *handle = NULL;

  (void)name;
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

  /* Executable modules are loaded from here: the directory must be private
   * to this user (see lnc_cache_private). */
  if (!lnc_cache_private(dir)) {
    char msg[1200];
    snprintf(msg, sizeof msg,
      "the dynamic cache directory is not private (owned by the user, not group/world writable): %s", dir);
    *err = lnc_newstr_c(S, msg);
    return lnc_nilv();
  }

  /* Identity of the artifact: chunk content (and name, which appears in
   * error messages) plus everything that changes the generated module:
   * the runtime signatures, the compiler and C toolchain content, the
   * codegen flags, the platform and the source. */
  lnc_chunkid(chunkid, sizeof chunkid, src->data, src->len,
    name.tag == LNC_TSTR ? ((lnc_str *)name.u.gc)->data : NULL);
  key = lnc_hash64(LNC_DYNABI, strlen(LNC_DYNABI), key);
  key = lnc_hash64(LNC_RUNTIME_SIG, strlen(LNC_RUNTIME_SIG), key);
  key = lnc_hash64(chunkid, strlen(chunkid), key);
  key = lnc_hash_command(key, compiler);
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

  /* A cached module is used only if its full content hash matches the one
   * recorded when it was published (no magic-number-only checks). */
  t0 = lnc_now_us();
  so = lnc_readall(sopath, &solen);
  want = lnc_readall(hashpath, &wantlen);
  if (so && want) {
    uint64_t h = lnc_hash64(so, solen, 0x9e3779b97f4a7c15ULL);
    char hex[32];
    int n = snprintf(hex, sizeof hex, "%016llx", (unsigned long long)h);
    if (wantlen >= (size_t)n && memcmp(want, hex, (size_t)n) == 0) valid = 1;
  }
  free(so);
  free(want);
  lnc_dynstat("cache", chunkid, lnc_now_us() - t0, valid ? "hit=1" : "hit=0");

  if (!valid) {
    /* The compiler receives the chunk as written and wraps it itself
     * (--load-chunk): the entry convention is the loader's, the main
     * chunk receives the environment and returns the loaded function,
     * whose own varargs are exactly the caller's.  _ENV is captured
     * (named _ENV) rather than copied, so debug.getupvalue exposes it as
     * upvalue 1 like the reference; the cell belongs to this load call,
     * so an assignment to _ENV inside the chunk cannot reach the caller.
     * Errors come back in the reference's format, against the original
     * source. */
    char qsrc[1400], qout[1400], qerr[1400], qname[600], cmd[4600], errfile[1200];
    char literal[600], optflag[16] = "";
    const char *optlevel = getenv("LUANC_OPTIMIZE");
    int st;
    lnc_mkdirs(dir);
    snprintf(tmpsrc, sizeof tmpsrc, "%s/tmp-%ld-%016llx.lua", dir,
      (long)getpid(), (unsigned long long)key);
    snprintf(tmpso, sizeof tmpso, "%s/tmp-%ld-%016llx.so", dir,
      (long)getpid(), (unsigned long long)key);
    snprintf(errfile, sizeof errfile, "%s.err", tmpso);
    if (!lnc_writeall(tmpsrc, src->data, src->len)) {
      *err = lnc_newstr_c(S, "cannot write the chunk for native compilation");
      return lnc_nilv();
    }
    lnc_shquote(qsrc, sizeof qsrc, tmpsrc);
    lnc_shquote(qout, sizeof qout, tmpso);
    lnc_shquote(qerr, sizeof qerr, errfile);
    /* '=' makes the already-rendered chunk id a literal name. */
    snprintf(literal, sizeof literal, "=%s", chunkid);
    lnc_shquote(qname, sizeof qname, literal);
    /* The optimization level is part of the cache key: honor it here too
     * (the same variable selects the level of the test runners). */
    if (optlevel && *optlevel) snprintf(optflag, sizeof optflag, " -O%s", optlevel);
    snprintf(cmd, sizeof cmd,
      "%s compile %s --aot=dynamic --emit=dynamic%s --load-chunk --chunkname %s -o %s 2> %s",
      compiler, qsrc, optflag, qname, qout, qerr);
    t0 = lnc_now_us();
    st = system(cmd);
    lnc_dynstat("compile", chunkid, lnc_now_us() - t0, st == 0 ? "ok=1" : "ok=0");
    remove(tmpsrc);
    if (st != 0) {
      char *msg = lnc_readall(errfile, &wantlen);
      remove(tmpso);
      remove(errfile);
      if (msg) {
        size_t mlen = wantlen;
        /* load() returns a single line: drop the trailing newline */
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
      if (!data) {
        *err = lnc_newstr_c(S, "the compiler produced no native module");
        return lnc_nilv();
      }
      h = lnc_hash64(data, len, 0x9e3779b97f4a7c15ULL);
      free(data);
      hn = snprintf(hex, sizeof hex, "%016llx\n", (unsigned long long)h);
      /* Publish atomically: the module first, the checksum after, so an
       * interrupted publish is rejected as incomplete.  Concurrent builds
       * of the same chunk may race on the rename; the checksum is only
       * written when the module now at the final path is the one we built
       * (both are equivalent, but a checksum must match its file). */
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
          char hashtmp[1300];
          snprintf(hashtmp, sizeof hashtmp, "%s.tmp-%ld", hashpath, (long)getpid());
          if (lnc_writeall(hashtmp, hex, (size_t)hn)) rename(hashtmp, hashpath);
          else remove(hashtmp);
        }
      }
      fresh = 1;
    }
  }

  /* One handle per module; loaded code is never unloaded. */
  for (mod = (lnc_dynmod *)S->dynmods; mod; mod = mod->next) {
    if (mod->key == key) { handle = mod->handle; break; }
  }
  if (!handle) {
    const char *(*abi)(void);
    t0 = lnc_now_us();
    handle = dlopen(sopath, RTLD_NOW | RTLD_LOCAL);
    lnc_dynstat("dlopen", chunkid, lnc_now_us() - t0, handle ? "ok=1" : "ok=0");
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
    mod->next = (lnc_dynmod *)S->dynmods;
    mod->handle = handle;
    mod->key = key;
    mod->inited = 0;
    S->dynmods = mod;
  }
  for (mod = (lnc_dynmod *)S->dynmods; mod; mod = mod->next) {
    if (mod->key == key) break;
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
    if (env.tag == LNC_TNIL) env = lnc_tablev(S->globals);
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
