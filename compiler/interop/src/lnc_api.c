/* LuaNC Native SDK - core implementation of the stack-based C API.
 *
 * This file is part of the SDK, not of the runtime: it is compiled into an
 * executable only when native modules are enabled (LNC_INTEROP).  It sees
 * the runtime's internal header because it *is* the bridge; modules only
 * see luanc/lnc.h and luanc/lnc_aux.h.
 *
 * Design notes (see compiler/interop/DESIGN.md):
 *   - lua_State owns a heap "API stack" of lnc_value slots.  The whole array
 *     is registered as a GC root, so values pushed by C code stay reachable
 *     exactly like values on the reference's stack.
 *   - C functions are runtime closures whose upvalue 0 is the lua_CFunction
 *     pointer; the trampoline seeds the API frame, calls it and copies the
 *     results the function left on top.
 *   - Calls from C into Lua go through the runtime call machinery using a
 *     window on the shared value stack (never a bare C array), so
 *     "all results" calls are bounded by the runtime stack like in Lua.
 */
#include "luanc_rt.h"

#include "luanc/lnc.h"
#include "luanc/lnc_aux.h"

#include "lnc_internal.h"

#include <errno.h>
#include <limits.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* LOVE runs every thread state on its own OS thread while the entry lists
 * below are process-wide: every access is serialized.  Holding the lock
 * never re-enters the collector (the runtime's GC does not touch these
 * lists), so a GC step cannot deadlock against a list operation.
 *
 * Invariant the rest relies on: a lnc_state (and its lua_State) is entered
 * by one OS thread at a time - LOVE gives every thread its own state.  So
 * the lifetime of a lua_State and S->rootblocks belong to the owning
 * thread; only the lists below are shared, and they are the only thing the
 * lock protects. */
#if defined(_WIN32)
#include <windows.h>
static SRWLOCK lnc_sdk_lock = SRWLOCK_INIT;
static void lnc_sdk_lock_enter(void) { AcquireSRWLockExclusive(&lnc_sdk_lock); }
static void lnc_sdk_lock_leave(void) { ReleaseSRWLockExclusive(&lnc_sdk_lock); }
#else
#include <pthread.h>
static pthread_mutex_t lnc_sdk_lock = PTHREAD_MUTEX_INITIALIZER;
static void lnc_sdk_lock_enter(void) { pthread_mutex_lock(&lnc_sdk_lock); }
static void lnc_sdk_lock_leave(void) { pthread_mutex_unlock(&lnc_sdk_lock); }
#endif

struct lua_State {
  lnc_state *S;
  lnc_thread *co;          /* thread this state represents (main if ismain) */
  lnc_value *stk;          /* API stack (a GC root) */
  int top;                 /* first free slot */
  int cap;
  int base;                /* first slot of the running C function's frame */
  lnc_closure *cl;         /* C closure being called (upvalues) */
  lnc_rootblock *rb;       /* root block covering stk */
  lua_CFunction panicf;    /* lua_atpanic handler for this state */
};

/* One API state per runtime thread that C code runs on.  The main thread's
 * state is anchored in the registry (it owns the SDK's finalizer); a
 * coroutine's state is created on demand and kept in this list so that the
 * same lua_State* is returned every time the thread is entered.  Entries are
 * kept until the process ends, like the thread objects the reference cannot
 * free while a lua_State* still points at them. */
typedef struct lnc_apithread {
  lnc_state *S;
  lnc_thread *co;
  lua_State *L;
  struct lnc_apithread *next;
} lnc_apithread;

static lnc_apithread *lnc_apithreads;

/* Registry key anchors: light userdata keys, so no string is allocated and
 * the key is stable for the process. */
static char lnc_key_state;
static char lnc_key_holder;

/* ------------------------------------------------------------------ */
/* Stack helpers                                                      */
/* ------------------------------------------------------------------ */

static void lnc_topset(lua_State *L, int n);

static void lnc_growapi(lua_State *L, int need) {
  if (need <= L->cap) return;
  {
    int newcap = L->cap > 0 ? L->cap : 32;
    int i;
    while (newcap < need) newcap *= 2;
    L->stk = (lnc_value *)realloc(L->stk, (size_t)newcap * sizeof(lnc_value));
    if (!L->stk) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
    for (i = L->cap; i < newcap; i++) L->stk[i] = lnc_nilv();
    L->cap = newcap;
    if (L->rb) { L->rb->values = L->stk; L->rb->n = L->top; }
  }
}

static void lnc_pushapi(lua_State *L, lnc_value v) {
  lnc_growapi(L, L->top + 1);
  L->stk[L->top] = v;
  lnc_topset(L, L->top + 1);
}

/* AOT registry bridge (see lnc_internal.h).  The registry function belongs to
 * one runtime state, not to the process: two independent states (an embedded
 * engine, a restarted application) must not see each other's registry. */
typedef struct lnc_aotentry {
  lnc_state *S;
  lnc_aot_open_fn fn;
  struct lnc_aotentry *next;
} lnc_aotentry;

static lnc_aotentry *lnc_aot_entries;

static lnc_aot_open_fn lnc_aot_for(lnc_state *S) {
  lnc_aotentry *e;
  lnc_aot_open_fn fn = NULL;
  lnc_sdk_lock_enter();
  for (e = lnc_aot_entries; e; e = e->next) if (e->S == S) { fn = e->fn; break; }
  lnc_sdk_lock_leave();
  return fn;
}

void lnc_sdk_set_aot_open(lua_State *L, lnc_aot_open_fn fn) {
  lnc_aotentry *e;
  lnc_sdk_lock_enter();
  for (e = lnc_aot_entries; e; e = e->next)
    if (e->S == L->S) { e->fn = fn; lnc_sdk_lock_leave(); return; }
  e = (lnc_aotentry *)malloc(sizeof(*e));
  if (!e) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
  e->S = L->S;
  e->fn = fn;
  e->next = lnc_aot_entries;
  lnc_aot_entries = e;
  lnc_sdk_lock_leave();
}

static void lnc_sdk_drop_state(lnc_state *S) {
  lnc_aotentry **pe;
  lnc_apithread **pt;
  lnc_sdk_lock_enter();
  for (pe = &lnc_aot_entries; *pe;) {
    lnc_aotentry *e = *pe;
    if (e->S == S) { *pe = e->next; free(e); } else pe = &e->next;
  }
  for (pt = &lnc_apithreads; *pt;) {
    lnc_apithread *t = *pt;
    if (t->S == S) {
      *pt = t->next;
      if (t->L->rb) { lnc_removeroot(S, t->L->rb); t->L->rb = NULL; }
      free(t->L->stk);
      free(t->L);
      free(t);
    } else {
      pt = &t->next;
    }
  }
  lnc_sdk_lock_leave();
}

int lnc_sdk_push_aot(lua_State *L, const char *name) {
  lnc_value fn;
  lnc_aot_open_fn open = lnc_aot_for(L->S);
  if (!open || !name) return 0;
  if (!open(L->S, name, &fn)) return 0;
  lnc_pushapi(L, fn);
  return 1;
}

static int lnc_aot_module_loader(lua_State *L) {
  const char *key = lua_tostring(L, lua_upvalueindex(1));
  lnc_value fn;
  int nargs = lua_gettop(L);
  lnc_aot_open_fn open = lnc_aot_for(L->S);
  if (!open || !key || !open(L->S, key, &fn))
    return luaL_error(L, "module '%s' is not compiled into this executable (strict AOT)",
                      key ? key : "?");
  lnc_pushapi(L, fn);
  lua_insert(L, 1);
  lua_call(L, nargs, LUA_MULTRET);
  return lua_gettop(L);
}

void lnc_sdk_register_aot_module(lua_State *L, const char *name, const char *key) {
  lua_getglobal(L, "package");
  if (!lua_istable(L, -1)) { lua_pop(L, 1); return; }
  lua_getfield(L, -1, "preload");
  if (!lua_istable(L, -1)) { lua_pop(L, 2); return; }
  lua_pushstring(L, key);
  lua_pushcclosure(L, lnc_aot_module_loader, 1);
  lua_setfield(L, -2, name);
  lua_pop(L, 2);
}

/* Resolve an index to a stack slot.  Pseudo indices are handled by
 * lnc_indexvalue; this returns NULL for them and for invalid indices. */
static lnc_value *lnc_indexaddr(lua_State *L, int idx) {
  if (idx > 0) {
    if (idx > L->top - L->base) return NULL;
    return &L->stk[L->base + idx - 1];
  }
  if (idx > LUA_REGISTRYINDEX) {
    if (-idx > L->top) return NULL;
    return &L->stk[L->top + idx];
  }
  return NULL;
}

/* Any acceptable index: stack slot, registry or upvalue.  Returns 1 when
 * the index is valid and writes the value to *out. */
static int lnc_indexvalue(lua_State *L, int idx, lnc_value *out) {
  if (idx == LUA_REGISTRYINDEX) {
    *out = lnc_tablev(L->S->registry);
    return 1;
  }
  if (idx < LUA_REGISTRYINDEX) {
    int n = LUA_REGISTRYINDEX - idx;
    if (L->cl && n >= 0 && n < L->cl->nup && L->cl->upvals[n]) {
      *out = L->cl->upvals[n]->v;
      return 1;
    }
    *out = lnc_nilv();
    return 1;
  }
  {
    lnc_value *v = lnc_indexaddr(L, idx);
    if (!v) return 0;
    *out = *v;
    return 1;
  }
}

static lnc_value lnc_index2value(lua_State *L, int idx) {
  lnc_value v = lnc_nilv();
  lnc_indexvalue(L, idx, &v);
  return v;
}

/* Every mutation of `top` must also move the GC root window: slots above
 * the top are dead values and must not keep objects alive. */
static void lnc_topset(lua_State *L, int n) {
  L->top = n;
  if (L->rb) L->rb->n = n;
}

/* ------------------------------------------------------------------ */
/* Interface state (one per runtime state)                             */
/* ------------------------------------------------------------------ */

/* Frees the API state at close.  It is a plain runtime C function (not a
 * trampoline) so it never re-enters the API being destroyed. */
static int lnc_api_free_state(lnc_state *S, lnc_value *args, int nargs,
                              lnc_value *out, int outcap) {
  lua_State *L = (lua_State *)lnc_touserdata(args[0]);
  if (L) L = *(lua_State **)L;
  (void)nargs; (void)out; (void)outcap;
  /* Everything the SDK allocated for this state goes with it: the AOT
   * registry association and every coroutine API state.  A restarted
   * application starts clean. */
  lnc_sdk_drop_state(S);
  if (L) {
    if (L->rb) { lnc_removeroot(S, L->rb); L->rb = NULL; }
    free(L->stk);
    free(L);
  }
  return 0;
}

lua_State *lnc_interop_state(struct lnc_state *St) {
  lnc_state *S = (lnc_state *)St;
  lnc_value key = lnc_newlightud(&lnc_key_state);
  lnc_value v = lnc_rawget(S, lnc_tablev(S->registry), key);
  lua_State *L;
  if (v.tag == LNC_TLIGHTUD) return (lua_State *)v.u.gc;
  L = (lua_State *)calloc(1, sizeof(lua_State));
  if (!L) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
  L->S = S;
  L->co = S->mainthread;
  L->cap = 32;
  L->stk = (lnc_value *)malloc((size_t)L->cap * sizeof(lnc_value));
  if (!L->stk) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
  {
    int i;
    for (i = 0; i < L->cap; i++) L->stk[i] = lnc_nilv();
  }
  lnc_addroot(S, L->stk, L->cap);
  L->rb = S->rootblocks;
  /* Keep the state reachable and give it a finalizer: a userdata whose
   * payload is the pointer, with a metatable built directly on the runtime
   * (no API re-entry during close). */
  {
    lnc_value holder = lnc_newuserdata(S, sizeof(lua_State *), 0);
    lnc_table *mt;
    lnc_value hv;
    lnc_pushroot(S, holder);
    mt = lnc_newtable_raw(S);
    lnc_pushroot(S, lnc_tablev(mt));
    {
      /* Root each temporary: with GC stress the string allocation can
       * collect an unrooted closure created as the other argument. */
      lnc_value gck = lnc_newstr_c(S, "__gc");
      lnc_pushroot(S, gck);
      lnc_value gcf = lnc_newcclosure(S, lnc_api_free_state, 0);
      lnc_pushroot(S, gcf);
      lnc_rawset(S, lnc_tablev(mt), gck, gcf);
      lnc_poproot(S);
      lnc_poproot(S);
    }
    *(lua_State **)lnc_touserdata(holder) = L;
    ((lnc_udata *)holder.u.gc)->metatable = mt;
    lnc_mark_finalizable(S, holder.u.gc);
    lnc_rawset(S, lnc_tablev(S->registry), key, lnc_newlightud(L));
    hv = holder;
    lnc_rawset(S, lnc_tablev(S->registry), lnc_newlightud(&lnc_key_holder), hv);
    lnc_poproot(S);
    lnc_poproot(S);
  }
  return L;
}

/* Returns the API state of `co`, creating it on first entry.  Creation only
 * mallocs and registers a GC root; it never allocates a Lua object, so it is
 * safe to call from a trampoline. */
/* The runtime calls this just before a thread object is freed: the entry in
 * lnc_apithreads must go with it, or it would dangle and a new coroutine at
 * the same address would inherit the old stack. */
void lnc_interop_thread_freed(lnc_state *S, lnc_thread *t) {
  lnc_apithread **pt;
  lnc_sdk_lock_enter();
  for (pt = &lnc_apithreads; *pt; pt = &(*pt)->next) {
    lnc_apithread *e = *pt;
    if (e->S == S && e->co == t) {
      *pt = e->next;
      if (e->L->rb) { lnc_removeroot(S, e->L->rb); e->L->rb = NULL; }
      free(e->L->stk);
      free(e->L);
      free(e);
      lnc_sdk_lock_leave();
      return;
    }
  }
  lnc_sdk_lock_leave();
}

static lua_State *lnc_api_thread_state(lnc_state *S, lnc_thread *co) {
  lnc_apithread *t;
  lua_State *L;
  int i;
  if (!co || co == S->mainthread) return lnc_interop_state(S);
  lnc_sdk_lock_enter();
  for (t = lnc_apithreads; t; t = t->next)
    if (t->S == S && t->co == co) { L = t->L; lnc_sdk_lock_leave(); return L; }
  L = (lua_State *)calloc(1, sizeof(lua_State));
  if (!L) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
  L->S = S;
  L->co = co;
  L->cap = 32;
  L->stk = (lnc_value *)malloc((size_t)L->cap * sizeof(lnc_value));
  if (!L->stk) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
  for (i = 0; i < L->cap; i++) L->stk[i] = lnc_nilv();
  lnc_addroot(S, L->stk, L->cap);
  L->rb = S->rootblocks;
  t = (lnc_apithread *)malloc(sizeof(*t));
  if (!t) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
  t->S = S;
  t->co = co;
  t->L = L;
  t->next = lnc_apithreads;
  lnc_apithreads = t;
  lnc_sdk_lock_leave();
  return L;
}

int lnc_interop_register(struct lnc_state *St, const char *name, lua_CFunction openf) {  lnc_state *S = (lnc_state *)St;
  lua_State *L = lnc_interop_state(S);
  int base = L->top;
  lua_pushcfunction(L, openf);
  lnc_register_module(S, name, L->stk[base]);
  lnc_topset(L, base);
  return 1;
}

/* ------------------------------------------------------------------ */
/* C function trampoline                                              */
/* ------------------------------------------------------------------ */

/* Optional host hook run around every Lua C function invoked from the SDK.
 * Embedded engines use it to move calls that carry platform state (for
 * example Android JNI, whose stack checks require the host pthread stack)
 * onto a bounded host stack without changing the runtime or its ABI. */
typedef int (*lnc_c_call_bridge_fn)(lua_State *L, lua_CFunction fn);
static lnc_c_call_bridge_fn lnc_c_call_bridge = NULL;

void lnc_set_c_call_bridge(lnc_c_call_bridge_fn bridge) {
  lnc_c_call_bridge = bridge;
}

static int lnc_api_trampoline(lnc_state *S, lnc_closure *cl, lnc_value *args,
                              int nargs, lnc_value *out, int outcap) {
  lua_State *L = lnc_api_thread_state(S, S->current);
  lua_CFunction fn = (lua_CFunction)(intptr_t)cl->upvals[0]->v.u.i;
  int base = L->top;
  int oldbase = L->base;
  lnc_closure *oldcl = L->cl;
  int i, n;
  lnc_growapi(L, base + nargs + 1);
  for (i = 0; i < nargs; i++) lnc_pushapi(L, args[i]);
  L->base = base;
  L->cl = cl;
  n = lnc_c_call_bridge != NULL ? lnc_c_call_bridge(L, fn) : fn(L);
  if (n < 0) n = 0;
  if (n > L->top - base) n = L->top - base;
  {
    /* Keep the first results, like the reference: if the caller wants
     * fewer than the function produced, the extra ones are discarded. */
    int first = L->top - n;
    int want = n < outcap ? n : outcap;
    for (i = 0; i < want; i++) out[i] = L->stk[first + i];
    n = want;
  }
  lnc_topset(L, base);
  L->base = oldbase;
  L->cl = oldcl;
  return n;
}

/* ------------------------------------------------------------------ */
/* Basic stack operations                                             */
/* ------------------------------------------------------------------ */

int lua_absindex(lua_State *L, int idx) {
  if (idx > 0 || idx <= LUA_REGISTRYINDEX) return idx;
  return L->top - L->base + idx + 1;
}

int lua_gettop(lua_State *L) { return L->top - L->base; }

void lua_settop(lua_State *L, int idx) {
  if (idx >= 0) {
    int n = L->base + idx;
    if (n > L->top) {
      int i;
      lnc_growapi(L, n);
      for (i = L->top; i < n; i++) L->stk[i] = lnc_nilv();
    }
    lnc_topset(L, n);
  } else {
    int n = L->top + idx + 1;
    if (n < L->base) n = L->base;
    lnc_topset(L, n);
  }
}

void lua_pushvalue(lua_State *L, int idx) {
  lnc_value v;
  if (!lnc_indexvalue(L, idx, &v)) v = lnc_nilv();
  lnc_pushapi(L, v);
}

void lua_rotate(lua_State *L, int idx, int n) {
  int p = lua_absindex(L, idx) - 1 + L->base;
  int len = L->top - p;
  int i;
  if (len <= 1) return;
  n = n % len;
  if (n < 0) n += len;
  if (n == 0) return;
  {
    lnc_value *tmp = (lnc_value *)malloc((size_t)n * sizeof(lnc_value));
    if (!tmp) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
    for (i = 0; i < n; i++) tmp[i] = L->stk[L->top - n + i];
    memmove(&L->stk[p + n], &L->stk[p], (size_t)(len - n) * sizeof(lnc_value));
    for (i = 0; i < n; i++) L->stk[p + i] = tmp[i];
    free(tmp);
  }
}

void lua_copy(lua_State *L, int fromidx, int toidx) {
  lnc_value v;
  if (!lnc_indexvalue(L, fromidx, &v)) v = lnc_nilv();
  if (toidx == LUA_REGISTRYINDEX) return; /* cannot replace the registry */
  if (toidx < LUA_REGISTRYINDEX) {
    int n = LUA_REGISTRYINDEX - toidx;
    if (L->cl && n >= 0 && n < L->cl->nup && L->cl->upvals[n]) L->cl->upvals[n]->v = v;
    return;
  }
  {
    lnc_value *dst = lnc_indexaddr(L, toidx);
    if (dst) *dst = v;
  }
}

int lua_checkstack(lua_State *L, int n) {
  if (n < 0) return 0;
  lnc_growapi(L, L->top + n);
  return 1;
}

void lua_xmove(lua_State *from, lua_State *to, int n) {
  int i;
  if (from == to || n <= 0) return;
  if (from->S != to->S) return; /* different runtimes: no transfer */
  if (n > from->top) n = from->top;
  lnc_growapi(to, to->top + n);
  for (i = 0; i < n; i++) lnc_pushapi(to, from->stk[from->top - n + i]);
  lnc_topset(from, from->top - n);
}

/* ------------------------------------------------------------------ */
/* Type conversions                                                   */
/* ------------------------------------------------------------------ */

int lua_type(lua_State *L, int idx) {
  lnc_value v;
  if (!lnc_indexvalue(L, idx, &v)) return LUA_TNONE;
  switch (v.tag) {
    case LNC_TNIL: return LUA_TNIL;
    case LNC_TBOOL: return LUA_TBOOLEAN;
    case LNC_TINT: case LNC_TNUM: return LUA_TNUMBER;
    case LNC_TSTR: return LUA_TSTRING;
    case LNC_TTABLE: return LUA_TTABLE;
    case LNC_TFUNC: return LUA_TFUNCTION;
    case LNC_TFILE: return LUA_TUSERDATA;
    case LNC_TTHREAD: return LUA_TTHREAD;
#ifdef LNC_INTEROP
    case LNC_TUSERDATA: return LUA_TUSERDATA;
    case LNC_TLIGHTUD: return LUA_TLIGHTUSERDATA;
#endif
    default: return LUA_TNONE;
  }
}

const char *lua_typename(lua_State *L, int tp) {
  (void)L;
  switch (tp) {
    case LUA_TNONE: return "no value";
    case LUA_TNIL: return "nil";
    case LUA_TBOOLEAN: return "boolean";
    case LUA_TLIGHTUSERDATA: return "userdata";
    case LUA_TNUMBER: return "number";
    case LUA_TSTRING: return "string";
    case LUA_TTABLE: return "table";
    case LUA_TFUNCTION: return "function";
    case LUA_TUSERDATA: return "userdata";
    case LUA_TTHREAD: return "thread";
    default: return "?";
  }
}

int lua_iscfunction(lua_State *L, int idx) {
  lnc_value v;
  if (!lnc_indexvalue(L, idx, &v)) return 0;
  return v.tag == LNC_TFUNC && ((lnc_closure *)v.u.gc)->is_c != 0;
}

int lua_isfunction(lua_State *L, int idx) { return lua_type(L, idx) == LUA_TFUNCTION; }
int lua_istable(lua_State *L, int idx) { return lua_type(L, idx) == LUA_TTABLE; }
int lua_isuserdata(lua_State *L, int idx) {
  int t = lua_type(L, idx);
  return t == LUA_TUSERDATA || t == LUA_TLIGHTUSERDATA;
}
int lua_islightuserdata(lua_State *L, int idx) { return lua_type(L, idx) == LUA_TLIGHTUSERDATA; }
int lua_isnil(lua_State *L, int idx) { return lua_type(L, idx) == LUA_TNIL; }
int lua_isboolean(lua_State *L, int idx) { return lua_type(L, idx) == LUA_TBOOLEAN; }
int lua_isthread(lua_State *L, int idx) { return lua_type(L, idx) == LUA_TTHREAD; }
int lua_isnone(lua_State *L, int idx) { return lua_type(L, idx) == LUA_TNONE; }
int lua_isnoneornil(lua_State *L, int idx) { return lua_type(L, idx) <= 0; }

int lua_isnumber(lua_State *L, int idx) {
  lnc_value v, n;
  if (!lnc_indexvalue(L, idx, &v)) return 0;
  return lnc_tonumber(v, &n);
}

int lua_isstring(lua_State *L, int idx) {
  int t = lua_type(L, idx);
  return t == LUA_TSTRING || t == LUA_TNUMBER;
}

int lua_isinteger(lua_State *L, int idx) {
  lnc_value v;
  if (!lnc_indexvalue(L, idx, &v)) return 0;
  return v.tag == LNC_TINT;
}

int lua_toboolean(lua_State *L, int idx) {
  lnc_value v;
  if (!lnc_indexvalue(L, idx, &v)) return 0;
  return lnc_truthy(v);
}

const char *lua_tolstring(lua_State *L, int idx, size_t *len) {
  lnc_value *slot = lnc_indexaddr(L, idx);
  lnc_value v;
  if (!slot) {
    if (!lnc_indexvalue(L, idx, &v)) { if (len) *len = 0; return NULL; }
  } else {
    v = *slot;
  }
  if (v.tag == LNC_TSTR) {
    if (len) *len = lnc_strlen(v);
    return lnc_strdata(v);
  }
  if (v.tag == LNC_TINT || v.tag == LNC_TNUM) {
    lnc_value s = lnc_tostring(L->S, v);
    if (slot) *slot = s;
    if (len) *len = lnc_strlen(s);
    return lnc_strdata(s);
  }
  if (len) *len = 0;
  return NULL;
}

lua_Number lua_tonumberx(lua_State *L, int idx, int *pisnum) {
  lnc_value v, n;
  if (!lnc_indexvalue(L, idx, &v) || !lnc_tonumber(v, &n)) {
    if (pisnum) *pisnum = 0;
    return 0;
  }
  if (pisnum) *pisnum = 1;
  return n.tag == LNC_TINT ? (lua_Number)n.u.i : n.u.n;
}

lua_Integer lua_tointegerx(lua_State *L, int idx, int *pisnum) {
  lnc_value v, n;
  if (!lnc_indexvalue(L, idx, &v) || !lnc_tonumber(v, &n)) {
    if (pisnum) *pisnum = 0;
    return 0;
  }
  if (n.tag == LNC_TINT) {
    if (pisnum) *pisnum = 1;
    return n.u.i;
  }
  {
    double d = n.u.n;
    if (d >= -9223372036854775808.0 && d < 9223372036854775808.0 &&
        (double)(int64_t)d == d) {
      if (pisnum) *pisnum = 1;
      return (int64_t)d;
    }
  }
  if (pisnum) *pisnum = 0;
  return 0;
}

const void *lua_topointer(lua_State *L, int idx) {
  lnc_value v;
  if (!lnc_indexvalue(L, idx, &v)) return NULL;
  switch (v.tag) {
    case LNC_TSTR: return lnc_strdata(v);
    case LNC_TTABLE: case LNC_TFUNC: case LNC_TFILE: case LNC_TTHREAD:
      return v.u.gc;
#ifdef LNC_INTEROP
    case LNC_TUSERDATA: return v.u.gc;
    case LNC_TLIGHTUD: return v.u.gc;
#endif
    default: return NULL;
  }
}

void *lua_touserdata(lua_State *L, int idx) {
  lnc_value v;
  if (!lnc_indexvalue(L, idx, &v)) return NULL;
#ifdef LNC_INTEROP
  if (v.tag == LNC_TUSERDATA || v.tag == LNC_TLIGHTUD) return lnc_touserdata(v);
#endif
  if (v.tag == LNC_TFILE) return v.u.gc;
  return NULL;
}

lua_CFunction lua_tocfunction(lua_State *L, int idx) {
  lnc_value v;
  if (!lnc_indexvalue(L, idx, &v)) return NULL;
  if (v.tag != LNC_TFUNC) return NULL;
  {
    lnc_closure *cl = (lnc_closure *)v.u.gc;
    if (cl->is_c == 2 && cl->f.cfnup == lnc_api_trampoline && cl->nup > 0 &&
        cl->upvals[0]) {
      return (lua_CFunction)(intptr_t)cl->upvals[0]->v.u.i;
    }
  }
  return NULL;
}

/* ------------------------------------------------------------------ */
/* Push functions                                                     */
/* ------------------------------------------------------------------ */

void lua_pushnil(lua_State *L) { lnc_pushapi(L, lnc_nilv()); }
void lua_pushnumber(lua_State *L, lua_Number n) { lnc_pushapi(L, lnc_numv((double)n)); }
void lua_pushinteger(lua_State *L, lua_Integer n) { lnc_pushapi(L, lnc_intv((int64_t)n)); }
void lua_pushboolean(lua_State *L, int b) { lnc_pushapi(L, lnc_boolv(b)); }

const char *lua_pushlstring(lua_State *L, const char *s, size_t len) {
  lnc_value v;
  /* The reference accepts a NULL pointer when the length is zero: the
   * result is the empty string and the pointer is never dereferenced. */
  if (!s) {
    if (len > 0) { lnc_pushapi(L, lnc_nilv()); return NULL; }
    s = "";
  }
  v = lnc_newstr(L->S, s, len);
  lnc_pushapi(L, v);
  return lnc_strdata(v);
}

const char *lua_pushstring(lua_State *L, const char *s) {
  if (!s) { lua_pushnil(L); return NULL; }
  return lua_pushlstring(L, s, strlen(s));
}

const char *lua_pushvfstring(lua_State *L, const char *fmt, va_list argp) {
  size_t cap = 64, n = 0;
  char *buf = (char *)malloc(cap);
  if (!buf) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
  while (*fmt) {
    if (*fmt != '%') {
      if (n + 1 >= cap) { cap *= 2; buf = (char *)realloc(buf, cap); }
      buf[n++] = *fmt++;
      continue;
    }
    fmt++;
    if (*fmt == '%') {
      if (n + 1 >= cap) { cap *= 2; buf = (char *)realloc(buf, cap); }
      buf[n++] = '%';
      fmt++;
      continue;
    }
    {
      char tmp[256];
      int len = 0;
      /* Lua-specific conversions have no C equivalent. */
      if (*fmt == 'I') {
        len = snprintf(tmp, sizeof(tmp), "%lld", (long long)va_arg(argp, lua_Integer));
        fmt++;
      } else if (*fmt == 'U') {
        len = snprintf(tmp, sizeof(tmp), "%lu", va_arg(argp, unsigned long));
        fmt++;
      } else {
        /* Collect the whole C conversion specification (flags, width,
         * precision, length modifier, conversion) and let the C library
         * format it: real modules pass things like %.200s to
         * luaL_argerror. */
        char spec[32];
        size_t sl = 0;
        char conv;
        spec[sl++] = '%';
        while (*fmt && strchr("-+ #0", *fmt) && sl + 2 < sizeof(spec)) spec[sl++] = *fmt++;
        while (*fmt >= '0' && *fmt <= '9' && sl + 2 < sizeof(spec)) spec[sl++] = *fmt++;
        if (*fmt == '.') {
          spec[sl++] = *fmt++;
          while (*fmt >= '0' && *fmt <= '9' && sl + 2 < sizeof(spec)) spec[sl++] = *fmt++;
        }
        conv = *fmt;
        if (!conv) break;
        spec[sl++] = conv;
        spec[sl] = '\0';
        switch (conv) {
          case 's': {
            const char *s = va_arg(argp, const char *);
            if (!s) s = "(null)";
            len = snprintf(tmp, sizeof(tmp), spec, s);
            break;
          }
          case 'd': case 'i':
            len = snprintf(tmp, sizeof(tmp), spec, va_arg(argp, int));
            break;
          case 'u': case 'x': case 'X': case 'o':
            len = snprintf(tmp, sizeof(tmp), spec, va_arg(argp, unsigned int));
            break;
          case 'f': case 'g': case 'e': case 'G': case 'E':
            len = snprintf(tmp, sizeof(tmp), spec, va_arg(argp, double));
            break;
          case 'p':
            len = snprintf(tmp, sizeof(tmp), spec, va_arg(argp, void *));
            break;
          case 'c':
            len = snprintf(tmp, sizeof(tmp), spec, va_arg(argp, int));
            break;
          default:
            len = snprintf(tmp, sizeof(tmp), "%%%c", conv);
            break;
        }
        fmt++;
      }
      if (len < 0) len = 0;
      if ((size_t)len >= sizeof(tmp)) len = (int)sizeof(tmp) - 1;
      while (n + (size_t)len + 1 > cap) { cap *= 2; buf = (char *)realloc(buf, cap); }
      memcpy(buf + n, tmp, (size_t)len);
      n += (size_t)len;
    }
  }
  {
    const char *res = lua_pushlstring(L, buf, n);
    free(buf);
    return res;
  }
}

const char *lua_pushfstring(lua_State *L, const char *fmt, ...) {
  const char *res;
  va_list ap;
  va_start(ap, fmt);
  res = lua_pushvfstring(L, fmt, ap);
  va_end(ap);
  return res;
}

void lua_pushcclosure(lua_State *L, lua_CFunction fn, int n) {
  lnc_state *S = L->S;
  int base, i;
  lnc_value cv;
  lnc_closure *cl;
  if (n < 0) n = 0;
  if (n > L->top - L->base) n = L->top - L->base;
  base = L->top - n;
  cv = lnc_newcclosure_up(S, lnc_api_trampoline, n + 1);
  lnc_pushapi(L, cv); /* rooted before any further allocation */
  cl = (lnc_closure *)cv.u.gc;
  cl->upvals[0] = lnc_newupval(S, lnc_intv((int64_t)(intptr_t)fn));
  for (i = 0; i < n; i++) cl->upvals[i + 1] = lnc_newupval(S, L->stk[base + i]);
  L->stk[base] = cv;
  lnc_topset(L, base + 1);
}

void lua_pushlightuserdata(lua_State *L, void *p) {
#ifdef LNC_INTEROP
  lnc_pushapi(L, lnc_newlightud(p));
#else
  (void)L; (void)p;
#endif
}

void lua_pushglobaltable(lua_State *L) {
  lnc_pushapi(L, lnc_tablev(L->S->globals));
}

void lua_createtable(lua_State *L, int narr, int nrec) {
  (void)narr; (void)nrec;
  lnc_pushapi(L, lnc_newtable(L->S));
}

/* ------------------------------------------------------------------ */
/* Get functions                                                      */
/* ------------------------------------------------------------------ */

int lua_gettable(lua_State *L, int idx) {
  int i = lua_absindex(L, idx);
  lnc_value t = lnc_index2value(L, i);
  lnc_value k = L->stk[L->top - 1];
  L->stk[L->top - 1] = lnc_gettable(L->S, t, k);
  return lua_type(L, -1);
}

int lua_getfield(lua_State *L, int idx, const char *k) {
  int i = lua_absindex(L, idx);
  lnc_value t = lnc_index2value(L, i);
  lnc_value key = lnc_newstr_c(L->S, k ? k : "");
  lnc_pushapi(L, key);
  L->stk[L->top - 1] = lnc_gettable(L->S, t, key);
  return lua_type(L, -1);
}

int lua_geti(lua_State *L, int idx, lua_Integer n) {
  int i = lua_absindex(L, idx);
  lnc_value t = lnc_index2value(L, i);
  lnc_pushapi(L, lnc_gettable(L->S, t, lnc_intv((int64_t)n)));
  return lua_type(L, -1);
}

int lua_rawget(lua_State *L, int idx) {
  int i = lua_absindex(L, idx);
  lnc_value t = lnc_index2value(L, i);
  lnc_value k = L->stk[L->top - 1];
  L->stk[L->top - 1] = lnc_rawget(L->S, t, k);
  return lua_type(L, -1);
}

int lua_rawgeti(lua_State *L, int idx, lua_Integer n) {
  int i = lua_absindex(L, idx);
  lnc_value t = lnc_index2value(L, i);
  lnc_pushapi(L, lnc_rawget(L->S, t, lnc_intv((int64_t)n)));
  return lua_type(L, -1);
}

int lua_rawgetp(lua_State *L, int idx, const void *p) {
  int i = lua_absindex(L, idx);
  lnc_value t = lnc_index2value(L, i);
  lnc_value k;
#ifdef LNC_INTEROP
  k = lnc_newlightud((void *)p);
#else
  k = lnc_intv((int64_t)(intptr_t)p);
#endif
  lnc_pushapi(L, lnc_rawget(L->S, t, k));
  return lua_type(L, -1);
}

static int lnc_raw_equal(lnc_value a, lnc_value b) {
  if (a.tag != b.tag) {
    if (a.tag == LNC_TINT && b.tag == LNC_TNUM) {
      return (double)a.u.i == b.u.n && (int64_t)b.u.n == a.u.i;
    }
    if (a.tag == LNC_TNUM && b.tag == LNC_TINT) {
      return (double)b.u.i == a.u.n && (int64_t)a.u.n == b.u.i;
    }
    return 0;
  }
  switch (a.tag) {
    case LNC_TNIL: return 1;
    case LNC_TBOOL: return a.u.b == b.u.b;
    case LNC_TINT: return a.u.i == b.u.i;
    case LNC_TNUM: return a.u.n == b.u.n;
    case LNC_TSTR: {
      size_t la = lnc_strlen(a), lb = lnc_strlen(b);
      return la == lb && memcmp(lnc_strdata(a), lnc_strdata(b), la) == 0;
    }
    default: return a.u.gc == b.u.gc;
  }
}

int lua_rawequal(lua_State *L, int index1, int index2) {
  lnc_value a = lnc_index2value(L, index1);
  lnc_value b = lnc_index2value(L, index2);
  return lnc_raw_equal(a, b);
}

int lua_compare(lua_State *L, int index1, int index2, int op) {
  lnc_value a = lnc_index2value(L, index1);
  lnc_value b = lnc_index2value(L, index2);
  switch (op) {
    case LUA_OPEQ: return lnc_equal(L->S, a, b);
    case LUA_OPLT: return lnc_lt(L->S, a, b);
    case LUA_OPLE: return lnc_le(L->S, a, b);
    default: return 0;
  }
}

/* No custom allocator is exposed by the runtime yet; the default one is
 * the C library's, which is what the runtime itself uses. */
static void *lnc_default_alloc(void *ud, void *ptr, size_t osize, size_t nsize) {
  (void)ud; (void)osize;
  if (nsize == 0) { free(ptr); return NULL; }
  return realloc(ptr, nsize);
}

lua_Alloc lua_getallocf(lua_State *L, void **ud) {
  (void)L;
  if (ud) *ud = NULL;
  return lnc_default_alloc;
}

lua_Unsigned lua_rawlen(lua_State *L, int idx) {
  lnc_value v;
  if (!lnc_indexvalue(L, idx, &v)) return 0;
  if (v.tag == LNC_TSTR) return (lua_Unsigned)lnc_strlen(v);
  if (v.tag == LNC_TTABLE) return (lua_Unsigned)lnc_rawlen(L->S, v);
#ifdef LNC_INTEROP
  if (v.tag == LNC_TUSERDATA) return (lua_Unsigned)((lnc_udata *)v.u.gc)->len;
#endif
  return 0;
}

int lua_getglobal(lua_State *L, const char *name) {
  lnc_pushapi(L, lnc_getglobal(L->S, name));
  return lua_type(L, -1);
}

int lua_getmetatable(lua_State *L, int objindex) {
  lnc_value v = lnc_index2value(L, objindex);
  lnc_table *mt = lnc_getmetatable(L->S, v);
  if (!mt) return 0;
  lnc_pushapi(L, lnc_tablev(mt));
  return 1;
}

void lua_getuservalue(lua_State *L, int idx) {
  lnc_value v;
  if (!lnc_indexvalue(L, idx, &v)) { lua_pushnil(L); return; }
#ifdef LNC_INTEROP
  if (v.tag == LNC_TUSERDATA) {
    lnc_udata *u = (lnc_udata *)v.u.gc;
    lnc_pushapi(L, u->nuvalue > 0 ? u->uv[0] : lnc_nilv());
    return;
  }
#endif
  lua_pushnil(L);
}

/* ------------------------------------------------------------------ */
/* Set functions                                                      */
/* ------------------------------------------------------------------ */

void lua_settable(lua_State *L, int idx) {
  int i = lua_absindex(L, idx);
  lnc_value t = lnc_index2value(L, i);
  lnc_value k = L->stk[L->top - 2];
  lnc_value v = L->stk[L->top - 1];
  lnc_settable(L->S, t, k, v);
  lnc_topset(L, L->top - 2);
}

void lua_setfield(lua_State *L, int idx, const char *k) {
  int i = lua_absindex(L, idx);
  lnc_value t = lnc_index2value(L, i);
  lnc_value key = lnc_newstr_c(L->S, k ? k : "");
  lnc_value v = L->stk[L->top - 1];
  lnc_pushroot(L->S, key);
  lnc_settable(L->S, t, key, v);
  lnc_poproot(L->S);
  lnc_topset(L, L->top - 1);
}

void lua_seti(lua_State *L, int idx, lua_Integer n) {
  int i = lua_absindex(L, idx);
  lnc_value t = lnc_index2value(L, i);
  lnc_value v = L->stk[L->top - 1];
  lnc_settable(L->S, t, lnc_intv((int64_t)n), v);
  lnc_topset(L, L->top - 1);
}

void lua_rawset(lua_State *L, int idx) {
  int i = lua_absindex(L, idx);
  lnc_value t = lnc_index2value(L, i);
  lnc_value k = L->stk[L->top - 2];
  lnc_value v = L->stk[L->top - 1];
  lnc_rawset(L->S, t, k, v);
  lnc_topset(L, L->top - 2);
}

void lua_rawseti(lua_State *L, int idx, lua_Integer n) {
  int i = lua_absindex(L, idx);
  lnc_value t = lnc_index2value(L, i);
  lnc_value v = L->stk[L->top - 1];
  lnc_rawset(L->S, t, lnc_intv((int64_t)n), v);
  lnc_topset(L, L->top - 1);
}

void lua_rawsetp(lua_State *L, int idx, const void *p) {
  int i = lua_absindex(L, idx);
  lnc_value t = lnc_index2value(L, i);
  lnc_value v = L->stk[L->top - 1];
#ifdef LNC_INTEROP
  lnc_rawset(L->S, t, lnc_newlightud((void *)p), v);
#else
  lnc_rawset(L->S, t, lnc_intv((int64_t)(intptr_t)p), v);
#endif
  lnc_topset(L, L->top - 1);
}

void lua_setglobal(lua_State *L, const char *name) {
  lnc_value v = L->stk[L->top - 1];
  lnc_topset(L, L->top - 1);
  lnc_setglobal(L->S, name, v);
}

int lua_setmetatable(lua_State *L, int objindex) {
  lnc_value v = lnc_index2value(L, objindex);
  lnc_value m = L->stk[L->top - 1]; lnc_topset(L, L->top - 1);
  lnc_table *mt = (m.tag == LNC_TTABLE) ? (lnc_table *)m.u.gc : NULL;
  if (v.tag == LNC_TTABLE) {
    ((lnc_table *)v.u.gc)->metatable = mt;
    return 1;
  }
#ifdef LNC_INTEROP
  if (v.tag == LNC_TUSERDATA) {
    lnc_udata *u = (lnc_udata *)v.u.gc;
    u->metatable = mt;
    if (mt) {
      lnc_value gc = lnc_rawget(L->S, lnc_tablev(mt), lnc_newstr_c(L->S, "__gc"));
      if (gc.tag != LNC_TNIL) lnc_mark_finalizable(L->S, &u->hdr);
    }
    return 1;
  }
#endif
  return 0;
}

void lua_setuservalue(lua_State *L, int idx) {
  lnc_value v;
  if (!lnc_indexvalue(L, idx, &v)) { lnc_topset(L, L->top - 1); return; }
#ifdef LNC_INTEROP
  if (v.tag == LNC_TUSERDATA) {
    lnc_udata *u = (lnc_udata *)v.u.gc;
    if (u->nuvalue > 0) { u->uv[0] = L->stk[L->top - 1]; lnc_topset(L, L->top - 1); }
    else lnc_topset(L, L->top - 1);
    return;
  }
#endif
  lnc_topset(L, L->top - 1);
}

/* ------------------------------------------------------------------ */
/* Calls                                                              */
/* ------------------------------------------------------------------ */

/* Build a call block on the shared value stack: [func, args...].
 * Returns the block and stores the previous stack top in *oldtop. */
static lnc_value *lnc_callblock(lua_State *L, int func, int nargs, int *oldtop) {
  lnc_state *S = L->S;
  lnc_value *block;
  int i;
  *oldtop = S->stacktop;
  block = lnc_stack_alloc(S, nargs + 1);
  for (i = 0; i <= nargs; i++) block[i] = L->stk[func + i];
  return block;
}

static void lnc_finishcall(lua_State *L, int func, lnc_value *block, int n,
                           int oldtop) {
  int i;
  lnc_topset(L, func);
  for (i = 0; i < n; i++) lnc_pushapi(L, block[i]);
  L->S->stacktop = oldtop;
}

void lua_callk(lua_State *L, int nargs, int nresults, lua_KContext ctx,
               lua_KFunction k) {
  int func = L->top - nargs - 1;
  int oldtop;
  lnc_value *block;
  (void)ctx;
  if (k) {
    /* Continuations are not implemented: the call is completed before
     * returning, which is the documented fallback of lua_callk. */
  }
  block = lnc_callblock(L, func, nargs, &oldtop);
  if (nresults == LUA_MULTRET) {
    int n = lnc_call(L->S, block, nargs, -1);
    lnc_finishcall(L, func, block, n, oldtop);
  } else {
    lnc_call(L->S, block, nargs, nresults);
    lnc_finishcall(L, func, block, nresults, oldtop);
  }
}

int lua_pcallk(lua_State *L, int nargs, int nresults, int errfunc,
               lua_KContext ctx, lua_KFunction k) {
  lnc_state *S = L->S;
  int func = L->top - nargs - 1;
  int oldtop;
  int savedbase = L->base;
  lnc_value handler = lnc_nilv();
  lnc_value *block;
  int hashandler = 0;
  int status, n;
  (void)ctx; (void)k;
  if (errfunc != 0) {
    hashandler = lnc_indexvalue(L, errfunc, &handler);
  }
  oldtop = S->stacktop;
  block = lnc_stack_alloc(S, nargs + 1 + (hashandler ? 1 : 0));
  if (hashandler) {
    int i;
    block[0] = L->stk[func];
    block[1] = handler;
    for (i = 0; i < nargs; i++) block[i + 2] = L->stk[func + 1 + i];
    n = lnc_xpcall(S, block, nargs + 2, block, S->stacksize - (int)(block - S->stack));
  } else {
    int i;
    for (i = 0; i <= nargs; i++) block[i] = L->stk[func + i];
    n = lnc_pcall(S, block, nargs + 1, block, S->stacksize - (int)(block - S->stack));
  }
  status = lnc_truthy(block[0]) ? LUA_OK : LUA_ERRRUN;
  if (status == LUA_OK) {
    int i;
    int nres = n - 1;
    lnc_topset(L, func);
    if (nresults == LUA_MULTRET) {
      for (i = 0; i < nres; i++) lnc_pushapi(L, block[i + 1]);
    } else {
      for (i = 0; i < nresults; i++) {
        lnc_pushapi(L, i < nres ? block[i + 1] : lnc_nilv());
      }
    }
  } else {
    lnc_topset(L, func);
    lnc_pushapi(L, n >= 2 ? block[1] : lnc_nilv());
    L->base = savedbase;
  }
  S->stacktop = oldtop;
  return status;
}

int lua_error(lua_State *L) {
  lnc_value v = L->stk[L->top - 1];
  lnc_error(L->S, v);
  return 0;
}

int lua_next(lua_State *L, int idx) {
  int i = lua_absindex(L, idx);
  lnc_value t = lnc_index2value(L, i);
  lnc_value k = L->stk[L->top - 1]; lnc_topset(L, L->top - 1);
  lnc_value nk = lnc_next(L->S, t, k);
  if (nk.tag == LNC_TNIL) return 0;
  lnc_pushapi(L, nk);
  lnc_pushapi(L, lnc_rawget(L->S, t, nk));
  return 1;
}

void lua_concat(lua_State *L, int n) {
  if (n <= 0) { lua_pushliteral(L, ""); return; }
  if (n == 1) return;
  {
    int base = L->top - n;
    int i;
    for (i = base + 1; i < L->top; i++) {
      L->stk[base] = lnc_concat(L->S, L->stk[base], L->stk[i]);
    }
    lnc_topset(L, base + 1);
  }
}

void lua_len(lua_State *L, int idx) {
  lnc_value v = lnc_index2value(L, idx);
  lnc_pushapi(L, lnc_len(L->S, v));
}

size_t lua_stringtonumber(lua_State *L, const char *s) {
  char *end;
  size_t len = strlen(s);
  long long i;
  double d;
  if (len == 0) return 0;
  errno = 0;
  i = strtoll(s, &end, 0);
  if (end == s + len && errno == 0) {
    lua_pushinteger(L, (lua_Integer)i);
    return len + 1;
  }
  errno = 0;
  d = strtod(s, &end);
  if (end == s + len) {
    lua_pushnumber(L, (lua_Number)d);
    return len + 1;
  }
  return 0;
}

int lua_gc(lua_State *L, int what, ...) {
  lnc_state *S = L->S;
  va_list ap;
  int res = 0;
  va_start(ap, what);
  switch (what) {
    case LUA_GCSTOP: S->gc_enabled = 0; break;
    case LUA_GCRESTART: S->gc_enabled = 1; break;
    case LUA_GCCOLLECT: lnc_fullgc(S); break;
    case LUA_GCCOUNT: res = (int)(S->bytes >> 10); break;
    case LUA_GCCOUNTB: res = (int)(S->bytes & 0x3ff); break;
    case LUA_GCSTEP: lnc_checkgc(S); res = 1; break;
    case LUA_GCSETPAUSE: {
      int v = va_arg(ap, int);
      res = S->gc_pause;
      if (v > 0) S->gc_pause = v;
      break;
    }
    case LUA_GCSETSTEPMUL: res = 0; break;
    case LUA_GCISRUNNING: res = S->gc_enabled; break;
    default: res = -1; break;
  }
  va_end(ap);
  return res;
}

/* ------------------------------------------------------------------ */
/* Userdata                                                           */
/* ------------------------------------------------------------------ */

void *lua_newuserdatauv(lua_State *L, size_t size, int nuvalue) {
  lnc_value v = lnc_newuserdata(L->S, size, nuvalue);
  lnc_pushapi(L, v);
  return lnc_touserdata(v);
}

/* --- Metatable helpers for userdata (also used by the aux library) --- */

/* Non-NULL closef marker for the FILE* compatibility stream above. */
static int lnc_file_marker(lua_State *L) {
  (void)L;
  return 0;
}

void *luaL_testudata(lua_State *L, int ud, const char *tname) {
  void *p = lua_touserdata(L, ud);
  if (!p) return NULL;
#ifdef LNC_INTEROP
  {
    lnc_value v;
    lnc_indexvalue(L, ud, &v);
    if (v.tag == LNC_TFILE && tname && strcmp(tname, "FILE*") == 0) {
      /* LuaNC io handles are native file values.  The reference exposes
       * them as luaL_Stream userdata; hand out a temporary stream so
       * source-compatible modules can read the FILE *.  closef is a
       * non-NULL marker: modules use it to tell open files from closed
       * ones (the file's own lifetime belongs to the runtime). */
      luaL_Stream *fh = (luaL_Stream *)lua_newuserdatauv(L, sizeof(luaL_Stream), 0);
      fh->f = ((lnc_file *)v.u.gc)->fp;
      fh->closef = lnc_file_marker;
      return fh;
    }
  }
#endif
  if (lua_getmetatable(L, ud)) {
    luaL_getmetatable(L, tname);
    if (!lua_rawequal(L, -1, -2)) p = NULL;
    lua_pop(L, 2);
    return p;
  }
  return NULL;
}

void *luaL_checkudata(lua_State *L, int ud, const char *tname) {
  void *p = luaL_testudata(L, ud, tname);
  if (!p) luaL_typeerror(L, ud, tname);
  return p;
}

/* ------------------------------------------------------------------ */
/* Upvalues                                                           */
/* ------------------------------------------------------------------ */

static lnc_upval *lnc_getupval(lnc_value f, int n) {
  if (f.tag != LNC_TFUNC) return NULL;
  {
    lnc_closure *cl = (lnc_closure *)f.u.gc;
    if (cl->is_c == 2 && cl->f.cfnup == lnc_api_trampoline) {
      /* upvalue 0 is the C function pointer itself */
      if (n >= 1 && n < cl->nup) return cl->upvals[n];
      return NULL;
    }
    if (n >= 1 && n <= cl->nup) return cl->upvals[n - 1];
  }
  return NULL;
}

const char *lua_getupvalue(lua_State *L, int funcindex, int n) {
  lnc_value f = lnc_index2value(L, funcindex);
  lnc_upval *u = lnc_getupval(f, n);
  if (!u) return NULL;
  lnc_pushapi(L, u->v);
  return "";
}

const char *lua_setupvalue(lua_State *L, int funcindex, int n) {
  lnc_value f = lnc_index2value(L, funcindex);
  lnc_upval *u = lnc_getupval(f, n);
  if (!u) { lnc_topset(L, L->top - 1); return NULL; }
  u->v = L->stk[L->top - 1]; lnc_topset(L, L->top - 1);
  return "";
}

void *lua_upvalueid(lua_State *L, int fidx, int n) {
  lnc_value f = lnc_index2value(L, fidx);
  return (void *)lnc_getupval(f, n);
}

void lua_upvaluejoin(lua_State *L, int fidx1, int n1, int fidx2, int n2) {
  lnc_value f1 = lnc_index2value(L, fidx1);
  lnc_value f2 = lnc_index2value(L, fidx2);
  lnc_upval *u2 = lnc_getupval(f2, n2);
  if (f1.tag != LNC_TFUNC || !u2) return;
  {
    lnc_closure *cl = (lnc_closure *)f1.u.gc;
    int idx;
    if (cl->is_c == 2 && cl->f.cfnup == lnc_api_trampoline) idx = n1;
    else idx = n1 - 1;
    if (idx >= 0 && idx < cl->nup) cl->upvals[idx] = u2;
  }
}

/* ------------------------------------------------------------------ */
/* Coroutines                                                         */
/* ------------------------------------------------------------------ */

int lua_status(lua_State *L) {
  lnc_thread *co = L->co;
  if (!co || co->ismain) return LUA_OK;
  if (co->status == LNC_COSUSPENDED && co->started) return LUA_YIELD;
  return LUA_OK;
}

int lua_isyieldable(lua_State *L) {
  if (L->co && L->co->ismain) return 0;
  return L->S->nny == 0;
}

lua_CFunction lua_atpanic(lua_State *L, lua_CFunction panicf) {
  lua_CFunction old = L->panicf;
  L->panicf = panicf;
  return old;
}

/* 5.1 continuation context: this SDK runs continuations to completion, so a
 * continuation is never entered after a yield and the context is always 0. */
int lua_getctx(lua_State *L, int *ctx) {
  (void)L;
  if (ctx) *ctx = 0;
  return LUA_OK;
}

lua_State *lua_newthread(lua_State *L) {
  lnc_thread *t = lnc_newthread(L->S);
  lua_State *NL = lnc_api_thread_state(L->S, t);
  lnc_pushapi(L, lnc_threadv(t));
  return NL;
}

int lua_pushthread(lua_State *L) {
  lnc_thread *co = L->co ? L->co : L->S->mainthread;
  lnc_pushapi(L, lnc_threadv(co));
  return co->ismain ? 1 : 0;
}

lua_State *lua_tothread(lua_State *L, int idx) {
  lnc_value v;
  if (!lnc_indexvalue(L, idx, &v) || v.tag != LNC_TTHREAD) return NULL;
  return lnc_api_thread_state(L->S, (lnc_thread *)v.u.gc);
}

/* Resumes `L`.  Two shapes are supported, matching what the reference does:
 * a thread state (created by lua_newthread or lua_tothread), and the main
 * state, where lua_resume runs the function sitting below the arguments -
 * LÖVE's boot path relies on exactly that behaviour. */
int lua_resume(lua_State *L, lua_State *from, int nargs, int *nresults) {
  (void)from;
  if (L->co == NULL || L->co->ismain) {
    int base = L->top - nargs - 1;
    int status;
    if (base < 0) {
      lua_pushstring(L, "cannot resume dead coroutine");
      if (nresults) *nresults = 1;
      return LUA_ERRRUN;
    }
    status = lua_pcallk(L, nargs, LUA_MULTRET, 0, 0, NULL);
    if (nresults) *nresults = L->top - base - (status == LUA_OK ? 0 : 1);
    if (status != LUA_OK && nresults) *nresults = 1;
    return status;
  }
  {
    lnc_thread *co = L->co;
    int fresh = !co->started;
    int consumed = nargs + (fresh ? 1 : 0);
    /* Like the reference, resume consumes the function and arguments from
     * the thread's stack before running it.  Keep a private copy so the
     * values stay valid while the thread executes. */
    lnc_value *args = (lnc_value *)malloc((size_t)(consumed > 0 ? consumed : 1) * sizeof(lnc_value));
    lnc_value out[64];
    int n, i;
    if (!args) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
    for (i = 0; i < consumed; i++) args[i] = L->stk[L->top - consumed + i];
    lnc_topset(L, L->top - consumed);
    if (fresh) {
      if (consumed < 1 || args[0].tag != LNC_TFUNC) {
        free(args);
        lua_pushstring(L, "cannot resume dead coroutine");
        if (nresults) *nresults = 1;
        return LUA_ERRRUN;
      }
      co->entry = args[0];
      n = lnc_resume(L->S, co, args + 1, nargs, out, 64);
    } else {
      n = lnc_resume(L->S, co, args, nargs, out, 64);
    }
    free(args);
    if (n < 0) {
      lnc_pushapi(L, out[0]);
      if (nresults) *nresults = 1;
      return LUA_ERRRUN;
    }
    for (i = 0; i < n; i++) lnc_pushapi(L, out[i]);
    if (nresults) *nresults = n;
    return co->status == LNC_COSUSPENDED ? LUA_YIELD : LUA_OK;
  }
}

/* Yields from a running coroutine.  Unlike the reference this returns when
 * the coroutine is resumed again (the runtime keeps C stacks), so it also
 * works for C functions written for the 5.1 API.  Continuations are not
 * entered; `k` and `ctx` are accepted for source compatibility only. */
int lua_yieldk(lua_State *L, int nresults, lua_KContext ctx, lua_KFunction k) {
  lnc_value out[64];
  lnc_value *vals = L->stk + (L->top - nresults);
  int n, i;
  (void)ctx; (void)k;
  n = lnc_yield(L->S, vals, nresults, out, 64);
  lnc_topset(L, L->top - nresults);
  for (i = 0; i < n; i++) lnc_pushapi(L, out[i]);
  return n;
}

int lua_yield(lua_State *L, int nresults) {
  return lua_yieldk(L, nresults, 0, NULL);
}

/* ------------------------------------------------------------------ */
/* Host entry points (embedding engines)                              */
/* ------------------------------------------------------------------ */

lua_State *luaL_newstate(void) {
  lnc_state *S = lnc_newstate();
  return lnc_interop_state(S);
}

void luaL_openlibs(lua_State *L) {
  lnc_openlibs(L->S);
}

void lua_close(lua_State *L) {
  if (L) lnc_closestate(L->S);
}

int lua_cpcall(lua_State *L, lua_CFunction func, void *ud) {
  int status;
  lua_pushcfunction(L, func);
  lua_pushlightuserdata(L, ud);
  status = lua_pcall(L, 1, 0, 0);
  return status;
}
