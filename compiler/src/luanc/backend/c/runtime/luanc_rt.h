/* LuaNC native runtime: public interface used by generated C code.
 *
 * The runtime provides Lua value semantics (tagged values, tables,
 * closures, metatables, errors, coroutines on separate C stacks and a
 * mark-and-sweep GC). Normal builds contain no bytecode interpreter;
 * experimental dynamic builds may include a narrow validated LNCIR1 loop.
 *
 * ABI summary for generated code:
 *   - every Lua function compiles to
 *       int f(lnc_state *S, lnc_closure *cl, lnc_value *args, int nargs,
 *             lnc_value *out, int outcap);
 *     returning the number of results (clamped to outcap);
 *   - a frame holds the register window `r` and, when captured locals
 *     exist, the boxed `cells`;
 *   - CALL uses the stack convention: function at base, arguments after
 *     it, results overwrite base..base+nres-1.
 */
#ifndef LUANC_RT_H
#define LUANC_RT_H

#include <stddef.h>
#include <stdint.h>
#include <setjmp.h>
#include <stdio.h>

/* Error helpers either transfer control to a protected boundary or
 * terminate the process.  Tell the compiler that callers cannot continue
 * past them (notably comparison helpers whose fallback is a runtime error). */
#if defined(_MSC_VER)
#define LNC_NORETURN __declspec(noreturn)
#elif defined(__GNUC__) || defined(__clang__)
#define LNC_NORETURN __attribute__((noreturn))
#else
#define LNC_NORETURN
#endif

/* Hard limit of a thread's value stack, like the reference's LUAI_MAXSTACK:
 * "all results" is bounded by resources, not by the static size of a frame. */
#define LNC_MAXSTACK 1000000

#ifdef __cplusplus
extern "C" {
#endif

typedef struct lnc_state lnc_state;
typedef struct lnc_gcobj lnc_gcobj;
typedef struct lnc_table lnc_table;
typedef struct lnc_upval lnc_upval;
typedef struct lnc_closure lnc_closure;
typedef struct lnc_frame lnc_frame;
typedef struct lnc_str lnc_str;
typedef struct lnc_file lnc_file;
typedef struct lnc_thread lnc_thread;
typedef struct lnc_ctx lnc_ctx;

typedef struct lnc_value {
  int tag;
  union {
    int b;
    int64_t i;
    double n;
    lnc_gcobj *gc;
  } u;
} lnc_value;

enum {
  LNC_TNIL = 0,
  LNC_TBOOL,
  LNC_TINT,
  LNC_TNUM,
  LNC_TSTR,
  LNC_TTABLE,
  LNC_TFUNC,
  LNC_TFILE,
  LNC_TTHREAD,
  LNC_TLIGHT
};

enum {
  LNC_GCSTR = 1,
  LNC_GCTABLE,
  LNC_GCCLOSURE,
  LNC_GCUPVAL,
  LNC_GCFILE,
  LNC_GCTHREAD
};

struct lnc_gcobj {
  lnc_gcobj *next;
  unsigned char type;
  unsigned char marked;
};

typedef int (*lnc_cfn)(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap);
typedef int (*lnc_cfn_up)(lnc_state *S, lnc_closure *cl, lnc_value *args, int nargs, lnc_value *out, int outcap);
typedef int (*lnc_luafn)(lnc_state *S, lnc_closure *cl, lnc_value *args, int nargs, lnc_value *out, int outcap);

/* Link-time native C module ABI. Modules are trusted native code linked into
 * an opt-in executable; this is not the PUC Lua C API. The descriptor and
 * callback are static for the process lifetime. `open` follows lnc_cfn and
 * normally returns one module table in out[0]. */
#define LNC_NATIVE_MODULE_ABI_VERSION 1u
#define LNC_NATIVE_MODULE_DYNABI "luanc-dynamic-7"
typedef struct lnc_native_module_v1 {
  uint32_t abi_version;
  uint32_t struct_size;
  const char *runtime_abi;
  const char *name;
  lnc_cfn open;
} lnc_native_module_v1;

#define LNC_NATIVE_MODULE_DEFINE(identifier, module_name, open_fn) \
  const lnc_native_module_v1 *lnc_native_module_##identifier##_v1(void) { \
    static const lnc_native_module_v1 module_ = { \
      LNC_NATIVE_MODULE_ABI_VERSION, (uint32_t)sizeof(lnc_native_module_v1), \
      LNC_NATIVE_MODULE_DYNABI, (module_name), (open_fn) \
    }; \
    return &module_; \
  }

struct lnc_upval {
  lnc_gcobj hdr;
  lnc_value v;
};

struct lnc_closure {
  lnc_gcobj hdr;
  int is_c;
  union {
    lnc_cfn cfn;
    lnc_cfn_up cfnup;
    lnc_luafn lfn;
  } f;
  int nup;
  const char *source;   /* chunk that defined it ("@path"); NULL for C functions */
  int linedefined;      /* line where the function starts, 0 when unknown */
  const char *const *upnames; /* immutable generated names; non-owning */
  const char *const *localnames; /* immutable generated names; non-owning */
  int nslots;           /* static register count (debug.getlocal) */
  int nparams;          /* declared parameters (debug.getinfo 'u') */
  int isvararg;
  int ir_active_calls; /* nested LNCIR1 calls on this closure; protects outer validation identity */
  lnc_gcobj *ir_validated_code; /* strong reference to validated immutable LNCIR1 bytes */
  lnc_gcobj *ir_string_cache_code; /* byte string owning the shared decoded-constant cache */
  lnc_value *ir_string_constants; /* lazily decoded string constants for that code */
  uint16_t ir_string_constant_count;
  lnc_upval *upvals[1];
};

typedef struct lnc_tbc {
  int base;        /* frame base offset in the value stack */
  int slot;        /* register slot, for matching CLOSE requests */
  lnc_upval *cell; /* snapshot of the value; heap-held so unwinding is safe */
} lnc_tbc;

struct lnc_frame {
  lnc_value *r;
  int n;
  int base;            /* offset of r in S->stack; restored on pop */
  lnc_upval **cells;
  int ncells;          /* static size of cells (n may grow past it) */
  int tbc_base;        /* first entry in S->tbc belonging to this frame */
  const char *callwhere; /* source position of the call that created it */
  const char *currentline; /* source position of the call it is executing */
  lnc_closure *cl;     /* the function running in this frame */
  /* How the function was called ("f", "field"): recovered by codegen from
   * the call site's register and reported by debug.getinfo 'n'. */
  const char *name;
  const char *namewhat;
  int istailcall;         /* frame was entered through a tail call */
  lnc_frame *prev;
};

/* Per-thread execution state (D-013).  While a thread runs, these fields
 * live in lnc_state (they are copied there when it is resumed and back
 * here when it suspends); while it is suspended they live here.  Each
 * thread owns its value stack, its error jump chain and its
 * to-be-closed list, so suspended and running code never mix. */
typedef struct lnc_threadstate {
  lnc_frame *frames;
  lnc_value *stack;
  int stacktop;
  int stacksize;
  lnc_value error_value;
  jmp_buf *errjmp;
  /* Active error message handler (xpcall's errfunc, like the reference):
   * nil when none.  `errhandling` counts nested handler invocations so a
   * handler that keeps failing terminates with "error in error handling". */
  lnc_value errhandler;
  int errhandling;
  const char *where;
  lnc_tbc *tbc;
  int ntbc;
  int tbccap;
  lnc_value *tailbuf;
  int tailn;
  int tailcap;
  int calldepth;
  lnc_value *temp_roots;
  int ntemp;
  int captemp;
  char *cstack_base;
  size_t cstack_limit;
  int nny;             /* non-yieldable depth (C-call boundaries) */
  /* debug hooks: mask of LNC_HOOK*, the hook function, the count period
   * and how many instructions are left before the next count event. */
  int hookmask;
  int hookcount;
  int hookcountleft;
  lnc_value hook;
  int inhook;          /* running the hook itself: no re-entry */
  int hooktail;        /* the next Lua entry is a tail call: no call event */
  /* Name of the variable behind the operand of the instruction being
   * executed ("field 'huge'"), set by generated code and appended to type
   * errors; NULL when unknown.  A static C string, never a GC object. */
  const char *varinfo;
} lnc_threadstate;

enum {
  LNC_CORUNNING = 0,
  LNC_COSUSPENDED,
  LNC_CONORMAL,
  LNC_CODEAD
};

struct lnc_thread {
  lnc_gcobj hdr;
  lnc_state *S;
  lnc_threadstate st;      /* execution state while suspended */
  int status;
  int ismain;
  int started;
  int closing;             /* coroutine.close is unwinding this thread */
  int failed;              /* last transfer was an error */
  lnc_value entry;         /* function to run */
  lnc_value *xfer;         /* values crossing resume/yield */
  int nxfer;
  int xfercap;
  int nargs;               /* arguments of the entry call */
  lnc_thread *resumer;     /* thread that resumed us */
  lnc_ctx *ctx;            /* C stack context */
  char *cstack;            /* owned C stack (NULL for the main thread) */
  size_t cstack_size;
  void *asan_fake_stack;    /* ASan fiber bookkeeping */
  void *asan_bottom;       /* ASan stack bounds of this thread */
  size_t asan_size;
};

typedef struct lnc_node {
  lnc_value key;
  lnc_value value;
  int dead;
} lnc_node;

struct lnc_table {
  lnc_gcobj hdr;
  lnc_table *metatable;
  int asize;
  lnc_value *array;
  int hcap;
  lnc_node *nodes;
  int hcount;
  int hdead;
};

struct lnc_str {
  lnc_gcobj hdr;
  size_t len;
  uint32_t hash;
  char data[1];
};

/* File handle (io.open, io.stdin...).  type() is "userdata" and methods
 * come from the shared file metatable. */
struct lnc_file {
  lnc_gcobj hdr;
  FILE *fp;
  int closed;
  int is_std;
  int is_pipe;   /* created by io.popen: closing waits for the child (pclose) */
};

typedef struct lnc_rootblock {
  lnc_value *values;
  int n;
  struct lnc_rootblock *next;
} lnc_rootblock;

struct lnc_state {
  lnc_gcobj *objects;
  lnc_table *globals;
  lnc_table *registry;
  /* The running thread's execution state (see lnc_threadstate): these
   * fields describe where the code running right now is.  A suspended
   * thread keeps its copy in its own lnc_thread. */
  lnc_frame *frames;
  lnc_rootblock *rootblocks;
  lnc_value *temp_roots;
  int ntemp;
  int captemp;
  lnc_value error_value;
  jmp_buf *errjmp;
  /* Active error message handler (xpcall's errfunc, like the reference):
   * nil when none.  `errhandling` counts nested handler invocations so a
   * handler that keeps failing terminates with "error in error handling". */
  lnc_value errhandler;
  int errhandling;
  const char *where;
  size_t bytes;
  size_t gc_threshold;
  int gc_enabled;
  int gc_mode;             /* 0 = incremental, 1 = generational (collectgarbage) */
  int gc_stepmul;          /* collectgarbage('setstepmul'): remembered value */
  int gc_stepacc;          /* work accumulated toward the next completed step cycle */
  /* LUANC_GCSTRESS=N: run a full collection every N allocations, to
   * surface missing GC roots (N=1 is the harshest setting). */
  int gc_stress;
  int gc_stress_count;
  int exit_code;
  lnc_table *string_meta;
  lnc_table *file_meta;
  /* Metatables set on values of a basic type with debug.setmetatable
   * (indexed by tag; strings and files keep their dedicated fields). */
  lnc_table *type_meta[LNC_TLIGHT + 1];
  lnc_value io_input;
  lnc_value io_output;
  lnc_table *modules;
  lnc_table *loaded;
  lnc_table *loading;
  lnc_gcobj **markstack;
  int marktop;
  int markcap;
  /* weak tables found in the current collection (keys/values/ephemerons) */
  lnc_table **weaklist;
  int nweak;
  int weakcap;
  lnc_value *tailbuf;
  int tailn;
  int tailcap;
  /* Intern table for short strings (weak: entries whose string becomes
   * unreachable are removed during the sweep, so it never keeps garbage
   * alive).  Open addressing with tombstones. */
  lnc_str **strt;
  size_t strtcap;          /* power of two, 0 when empty */
  size_t strtcount;        /* live entries */
  size_t strtdead;         /* tombstone entries */
  /* Register windows live on one shared value stack (not on the C
   * stack), so all-results calls can expand past any frame's static
   * size up to the stack limit, exactly like the reference's stack.
   * Each thread owns one such stack (per-thread state above). */
  lnc_value *stack;
  int stacktop;
  int stacksize;
  int calldepth;
  /* Pending to-be-closed variables, in declaration order across frames.
   * Kept in the state (not in frames) so error unwinding can read them
   * after a longjmp has invalidated the frames' C storage. */
  lnc_tbc *tbc;
  int ntbc;
  int tbccap;
  /* C stack guard: Lua calls are C calls, so pathological recursion can
   * exhaust the C stack before the value stack.  The runtime detects it
   * and raises a normal Lua error instead of crashing. */
  char *cstack_base;
  size_t cstack_limit;
  int nny;                 /* non-yieldable depth */
  /* debug hooks of the running thread (see lnc_threadstate) */
  int hookmask;
  int hookcount;
  int hookcountleft;
  lnc_value hook;
  int inhook;
  int hooktail;
  const char *varinfo;
  char varinfobuf[80];
  /* pending call-site name for the next frame (see lnc_pushframe) */
  const char *callname;
  const char *callwhat;
  int calltail;           /* pending name belongs to a tail call: C uses it, Lua drops it */
  int load_policy;        /* lnc_load_policy; per-state runtime code loading */
  const char *tailwhere;  /* position of the tail call (for a C callee's frame) */
  /* Snapshot of a Lua frame that is returning through a tail call: when the
   * callee is a C function the reference keeps the Lua frame visible below
   * it (caller levels, tracebacks); lnc_call materializes it. */
  lnc_frame tailframe;
  int tailframe_valid;
  lnc_thread *current;     /* thread whose state is loaded above */
  lnc_thread *mainthread;
  /* Objects whose metatable has __gc and whose finalizer has not run
   * yet, in marking order (finalizers run in reverse order).  They are
   * resurrected for one cycle when they become unreachable. */
  lnc_gcobj **finobj;
  int nfin;
  int fincap;
  int gc_running;          /* a collection is in progress (no reentry) */
  int gc_closing;          /* state close: new objects are not finalizable */
  /* LUANC_GCSTATS=1: cumulative allocation and collection counters,
   * printed to stderr when the state closes.  Profiling aid, no API. */
  size_t alloc_bytes;      /* bytes ever allocated by the runtime */
  size_t alloc_blocks;     /* allocation calls */
  size_t peak_bytes;       /* maximum live bytes seen */
  size_t alloc_type[8];    /* GC objects ever created, by type */
  size_t alloc_type_bytes[8];
  int gc_count;
  double gc_time;          /* seconds spent inside collections */
  double gc_pause_max;     /* longest single collection */
  int gc_stats;            /* counters enabled (LUANC_GCSTATS) */
  int gc_pause;            /* heap target as % of live bytes (LUANC_GCPAUSE) */
  /* Loaded Native Dynamic modules (G4.3), a list owned by this state.
   * void* so the layout is identical whether or not the loader is
   * compiled in (a loaded module shares this header). */
  void *dynmods;
  /* Nested resumes in flight, shared by every thread: the reference's
   * nCcalls limit makes an infinite recursion of coroutines raise "C
   * stack overflow" (each thread has its own C stack here). */
  int resume_depth;
};

/* Values ------------------------------------------------------------- */

static inline lnc_value lnc_nilv(void) {
  lnc_value v; v.tag = LNC_TNIL; v.u.i = 0; return v;
}
static inline lnc_value lnc_boolv(int b) {
  lnc_value v; v.tag = LNC_TBOOL; v.u.b = b ? 1 : 0; return v;
}
static inline lnc_value lnc_intv(int64_t i) {
  lnc_value v; v.tag = LNC_TINT; v.u.i = i; return v;
}
static inline lnc_value lnc_numv(double n) {
  lnc_value v; v.tag = LNC_TNUM; v.u.n = n; return v;
}
static inline lnc_value lnc_gcv(int tag, void *p) {
  lnc_value v; v.tag = tag; v.u.gc = (lnc_gcobj *)p; return v;
}
static inline lnc_value lnc_strv(lnc_str *s) { return lnc_gcv(LNC_TSTR, s); }
static inline lnc_value lnc_tablev(lnc_table *t) { return lnc_gcv(LNC_TTABLE, t); }
static inline lnc_value lnc_closurev(lnc_closure *c) { return lnc_gcv(LNC_TFUNC, c); }
static inline lnc_value lnc_threadv(lnc_thread *t) { return lnc_gcv(LNC_TTHREAD, t); }
/* Light userdata: a non-collectable pointer identity (debug.upvalueid). */
static inline lnc_value lnc_lightv(void *p) { return lnc_gcv(LNC_TLIGHT, p); }

/* Address of the real C stack pointer.  A local variable's address cannot
 * be used when AddressSanitizer is active: with its fake stack the variable
 * may live on the heap and the distance to the stack base becomes
 * meaningless.  The asm paths read the actual stack pointer. */
static inline char *lnc_cstack_ptr(void) {
#if defined(__GNUC__) && defined(__x86_64__)
  char *sp; __asm__ volatile ("movq %%rsp, %0" : "=r"(sp)); return sp;
#elif defined(__GNUC__) && defined(__aarch64__)
  char *sp; __asm__ volatile ("mov %0, sp" : "=r"(sp)); return sp;
#else
  char here; return &here;
#endif
}

static inline int lnc_truthy(lnc_value v) {
  return v.tag != LNC_TNIL && !(v.tag == LNC_TBOOL && v.u.b == 0);
}
static inline int lnc_isnil(lnc_value v) { return v.tag == LNC_TNIL; }
static inline int lnc_isnum(lnc_value v) { return v.tag == LNC_TINT || v.tag == LNC_TNUM; }
static inline int lnc_isstr(lnc_value v) { return v.tag == LNC_TSTR; }
static inline int lnc_istable(lnc_value v) { return v.tag == LNC_TTABLE; }
static inline const char *lnc_strdata(lnc_value v) { return ((lnc_str *)v.u.gc)->data; }
static inline size_t lnc_strlen(lnc_value v) { return ((lnc_str *)v.u.gc)->len; }

/* State -------------------------------------------------------------- */

lnc_state *lnc_newstate(void);
void lnc_closestate(lnc_state *S);
void lnc_openlibs(lnc_state *S);

/* Runtime code-loading policy is independent of compilation mode. */
enum lnc_load_policy {
  LNC_LOAD_NATIVE = 0,
  LNC_LOAD_DISABLED = 1,
  LNC_LOAD_INTERPRETER = 2,
  /* Experimental IR-first mode: eligible pure chunks can promote to direct
   * LNCJIT1 after the configured hot-call threshold. */
  LNC_LOAD_JIT = 3
};
int lnc_set_load_policy(lnc_state *S, int policy);
int lnc_get_load_policy(const lnc_state *S);
#ifdef LNC_EXPERIMENTAL_IR_INTERP
/* Experimental serialized IR subset; not connected to load/loadfile policy. */
enum {
  LNC_IR_LOADK = 1, LNC_IR_MOVE, LNC_IR_ADD, LNC_IR_SUB, LNC_IR_MUL,
  LNC_IR_DIV, LNC_IR_IDIV, LNC_IR_MOD, LNC_IR_EQ, LNC_IR_LT, LNC_IR_LE,
  LNC_IR_GETENV, LNC_IR_SETENV, LNC_IR_JMP, LNC_IR_JMPIF,
  LNC_IR_JMPIFNOT, LNC_IR_SCRUB, LNC_IR_RETURN, LNC_IR_UNM,
  LNC_IR_NEWTABLE, LNC_IR_GETTABLE, LNC_IR_SETTABLE,
  LNC_IR_GETFIELD, LNC_IR_SETFIELD, LNC_IR_CALL, LNC_IR_RETURNVARARGS,
  LNC_IR_VARARGFIXED, LNC_IR_GETUPVAL, LNC_IR_SETUPVAL, LNC_IR_NEWCELL,
  LNC_IR_GETCELL, LNC_IR_SETCELL, LNC_IR_CLOSE, LNC_IR_CLOSURE,
  LNC_IR_CALLRETURN, LNC_IR_ARGFIXED, LNC_IR_CALLTAIL, LNC_IR_CALLTAILRETURN,
  LNC_IR_SETLIST, LNC_IR_SETLISTCALL, LNC_IR_SETLISTVARARGS,
  LNC_IR_CALLTAILVARARGS, LNC_IR_CALLVARARGS, LNC_IR_CALLTAILVARARGSCALL,
  LNC_IR_CALLTAILVARARGSCALLRETURN, LNC_IR_CALLTOP, LNC_IR_SETLISTTOP,
  LNC_IR_RETURN_TOP, LNC_IR_TBC, LNC_IR_NOT, LNC_IR_CONCAT, LNC_IR_TAILCALL,
  LNC_IR_LEN, LNC_IR_FORPREP, LNC_IR_FORLOOP, LNC_IR_SCRUBCELL
};
int lnc_ir_eval_subset(lnc_state *S, const unsigned char *program, size_t len,
                       lnc_value env, lnc_value *out, int outcap, int *outn,
                       lnc_value *err, uint32_t max_steps);
lnc_value lnc_ir_new_closure(lnc_state *S, const unsigned char *program,
                             size_t len, lnc_value env, lnc_value *err);
lnc_value lnc_ir_new_tiered_closure(lnc_state *S, const unsigned char *program,
                                    size_t len, lnc_value env, lnc_value source,
                                    lnc_value name, lnc_value *err);
#endif
void lnc_addroot(lnc_state *S, lnc_value *values, int n);
void lnc_setargs(lnc_state *S, int argc, char **argv);
void lnc_register_module(lnc_state *S, const char *name, lnc_value loader);
/* string.dump metadata for native functions in dynamic builds (strict
 * builds register nothing and dump_function reports 0). */
void lnc_register_dump(lnc_state *S, const void *fn, const char *src, size_t len,
                       const char *chunkname, int local_id, int kind);
int lnc_dump_function(lnc_state *S, lnc_closure *cl, int strip, lnc_value *out);
/* C locals are not traced. Protect a GC value across later allocations with
 * lnc_pushroot and balance it with lnc_poproot when it is no longer needed. */
void lnc_pushroot(lnc_state *S, lnc_value v);
void lnc_poproot(lnc_state *S);

/* Allocation (may trigger the GC) ------------------------------------ */

lnc_value lnc_newstr(lnc_state *S, const char *data, size_t len);
lnc_value lnc_newtable(lnc_state *S);
lnc_value lnc_newclosure(lnc_state *S, lnc_luafn fn, int nup);
lnc_value lnc_newcclosure(lnc_state *S, lnc_cfn fn, int nup);
lnc_value lnc_newcclosure_up(lnc_state *S, lnc_cfn_up fn, int nup);
lnc_upval *lnc_newupval(lnc_state *S, lnc_value v);
lnc_value lnc_newfile(lnc_state *S, FILE *fp, int is_std);
lnc_value lnc_newpipe(lnc_state *S, FILE *fp);void lnc_checkgc(lnc_state *S);
void lnc_fullgc(lnc_state *S);

/* Frames and calls --------------------------------------------------- */

void lnc_initregs(lnc_value *r, int n);
void lnc_setparams(lnc_value *r, int nparams, lnc_value *args, int nargs);
lnc_value *lnc_stack_alloc(lnc_state *S, int n);
void lnc_pushframe(lnc_state *S, lnc_frame *fr, lnc_value *r, int n, lnc_upval **cells, int ncells);
void lnc_popframe(lnc_state *S, lnc_frame *fr);
int lnc_vararg(lnc_state *S, lnc_value *args, int nargs, int nparams, lnc_value *out, int n, int outcap);
int lnc_call(lnc_state *S, lnc_value *base, int nargs, int nres);
void lnc_tailcall(lnc_state *S, lnc_value *base, int nargs);
int lnc_return(lnc_value *out, int outcap, lnc_value *vals, int n);

/* Raw table access --------------------------------------------------- */

lnc_value lnc_rawget(lnc_state *S, lnc_value t, lnc_value k);
void lnc_rawset(lnc_state *S, lnc_value t, lnc_value k, lnc_value v);
int64_t lnc_rawlen(lnc_state *S, lnc_value t);
lnc_value lnc_next(lnc_state *S, lnc_value t, lnc_value k);

/* Operations used by generated code ---------------------------------- */

lnc_value lnc_gettable(lnc_state *S, lnc_value t, lnc_value k);
void lnc_settable(lnc_state *S, lnc_value t, lnc_value k, lnc_value v);
lnc_value lnc_getfield(lnc_state *S, lnc_value t, lnc_value k);
void lnc_setfield(lnc_state *S, lnc_value t, lnc_value k, lnc_value v);
void lnc_setlist(lnc_state *S, lnc_value t, int start, lnc_value *vals, int n);

lnc_value lnc_pow(lnc_state *S, lnc_value a, lnc_value b);
lnc_value lnc_shl(lnc_state *S, lnc_value a, lnc_value b);
lnc_value lnc_shr(lnc_state *S, lnc_value a, lnc_value b);
lnc_value lnc_bnot(lnc_state *S, lnc_value a);
lnc_value lnc_len(lnc_state *S, lnc_value a);
lnc_value lnc_concat(lnc_state *S, lnc_value a, lnc_value b);

/* Native Dynamic loading (G4.3): compiles the chunk into a native shared
 * module with the installed LuaNC and loads it into this state, sharing
 * one heap, GC, globals table and closure space.  Returns the chunk
 * function, or nil with *err set.  A strict-mode build (no loader
 * compiled in) returns nil plus the strict-AOT error. */
lnc_value lnc_load_dynamic(lnc_state *S, lnc_value chunk, lnc_value name, lnc_value env, lnc_value *err);

/* Fast paths for the frequent cases, inlined into generated code.  They
 * duplicate no semantics: anything they do not handle goes to the exact
 * generic implementation (coercions, metamethods, error messages). */
lnc_value lnc_add_slow(lnc_state *S, lnc_value a, lnc_value b);
lnc_value lnc_sub_slow(lnc_state *S, lnc_value a, lnc_value b);
lnc_value lnc_mul_slow(lnc_state *S, lnc_value a, lnc_value b);
lnc_value lnc_div_slow(lnc_state *S, lnc_value a, lnc_value b);
lnc_value lnc_idiv_slow(lnc_state *S, lnc_value a, lnc_value b);
lnc_value lnc_mod_slow(lnc_state *S, lnc_value a, lnc_value b);
lnc_value lnc_band_slow(lnc_state *S, lnc_value a, lnc_value b);
lnc_value lnc_bor_slow(lnc_state *S, lnc_value a, lnc_value b);
lnc_value lnc_bxor_slow(lnc_state *S, lnc_value a, lnc_value b);
lnc_value lnc_unm_slow(lnc_state *S, lnc_value a);
int lnc_equal_slow(lnc_state *S, lnc_value a, lnc_value b);
int lnc_lt_slow(lnc_state *S, lnc_value a, lnc_value b);
int lnc_le_slow(lnc_state *S, lnc_value a, lnc_value b);
int lnc_fornext_slow(lnc_state *S, lnc_value *base);

static inline lnc_value lnc_add(lnc_state *S, lnc_value a, lnc_value b) {
  if (a.tag == LNC_TINT && b.tag == LNC_TINT) {
    return lnc_intv((int64_t)((uint64_t)a.u.i + (uint64_t)b.u.i));
  }
  if (a.tag == LNC_TNUM && b.tag == LNC_TNUM) return lnc_numv(a.u.n + b.u.n);
  return lnc_add_slow(S, a, b);
}

static inline lnc_value lnc_sub(lnc_state *S, lnc_value a, lnc_value b) {
  if (a.tag == LNC_TINT && b.tag == LNC_TINT) {
    return lnc_intv((int64_t)((uint64_t)a.u.i - (uint64_t)b.u.i));
  }
  if (a.tag == LNC_TNUM && b.tag == LNC_TNUM) return lnc_numv(a.u.n - b.u.n);
  return lnc_sub_slow(S, a, b);
}

static inline lnc_value lnc_mul(lnc_state *S, lnc_value a, lnc_value b) {
  if (a.tag == LNC_TINT && b.tag == LNC_TINT) {
    return lnc_intv((int64_t)((uint64_t)a.u.i * (uint64_t)b.u.i));
  }
  if (a.tag == LNC_TNUM && b.tag == LNC_TNUM) return lnc_numv(a.u.n * b.u.n);
  return lnc_mul_slow(S, a, b);
}

static inline lnc_value lnc_div(lnc_state *S, lnc_value a, lnc_value b) {
  if (a.tag == LNC_TINT && b.tag == LNC_TINT) {
    return lnc_numv((double)a.u.i / (double)b.u.i);
  }
  if (a.tag == LNC_TNUM && b.tag == LNC_TNUM) return lnc_numv(a.u.n / b.u.n);
  return lnc_div_slow(S, a, b);
}

static inline lnc_value lnc_band(lnc_state *S, lnc_value a, lnc_value b) {
  if (a.tag == LNC_TINT && b.tag == LNC_TINT) {
    return lnc_intv((int64_t)((uint64_t)a.u.i & (uint64_t)b.u.i));
  }
  return lnc_band_slow(S, a, b);
}

static inline lnc_value lnc_bor(lnc_state *S, lnc_value a, lnc_value b) {
  if (a.tag == LNC_TINT && b.tag == LNC_TINT) {
    return lnc_intv((int64_t)((uint64_t)a.u.i | (uint64_t)b.u.i));
  }
  return lnc_bor_slow(S, a, b);
}

static inline lnc_value lnc_bxor(lnc_state *S, lnc_value a, lnc_value b) {
  if (a.tag == LNC_TINT && b.tag == LNC_TINT) {
    return lnc_intv((int64_t)((uint64_t)a.u.i ^ (uint64_t)b.u.i));
  }
  return lnc_bxor_slow(S, a, b);
}

static inline lnc_value lnc_unm(lnc_state *S, lnc_value a) {
  if (a.tag == LNC_TINT) return lnc_intv((int64_t)(0 - (uint64_t)a.u.i));
  if (a.tag == LNC_TNUM) return lnc_numv(-a.u.n);
  return lnc_unm_slow(S, a);
}

static inline int lnc_equal(lnc_state *S, lnc_value a, lnc_value b) {
  if (a.tag == b.tag) {
    switch (a.tag) {
      case LNC_TNIL: return 1;
      case LNC_TBOOL: return a.u.b == b.u.b;
      case LNC_TINT: return a.u.i == b.u.i;
      case LNC_TNUM: return a.u.n == b.u.n;
      case LNC_TSTR: if (a.u.gc == b.u.gc) return 1; break;
      default: break;
    }
  }
  return lnc_equal_slow(S, a, b);
}

static inline int lnc_lt(lnc_state *S, lnc_value a, lnc_value b) {
  if (a.tag == LNC_TINT && b.tag == LNC_TINT) return a.u.i < b.u.i;
  if (a.tag == LNC_TNUM && b.tag == LNC_TNUM) return a.u.n < b.u.n;
  return lnc_lt_slow(S, a, b);
}

static inline int lnc_le(lnc_state *S, lnc_value a, lnc_value b) {
  if (a.tag == LNC_TINT && b.tag == LNC_TINT) return a.u.i <= b.u.i;
  if (a.tag == LNC_TNUM && b.tag == LNC_TNUM) return a.u.n <= b.u.n;
  return lnc_le_slow(S, a, b);
}

static inline lnc_value lnc_idiv(lnc_state *S, lnc_value a, lnc_value b) {
  if (a.tag == LNC_TINT && b.tag == LNC_TINT && b.u.i != 0) {
    int64_t x = a.u.i, y = b.u.i;
    if (y == -1) return lnc_intv((int64_t)(0 - (uint64_t)x));
    {
      int64_t q = x / y;
      if ((x % y != 0) && ((x < 0) != (y < 0))) q--;
      return lnc_intv(q);
    }
  }
  return lnc_idiv_slow(S, a, b);
}

static inline lnc_value lnc_mod(lnc_state *S, lnc_value a, lnc_value b) {
  if (a.tag == LNC_TINT && b.tag == LNC_TINT && b.u.i != 0) {
    int64_t x = a.u.i, y = b.u.i;
    if (y == -1) return lnc_intv(0);
    {
      int64_t r = x % y;
      if (r != 0 && ((r < 0) != (y < 0))) r += y;
      return lnc_intv(r);
    }
  }
  return lnc_mod_slow(S, a, b);
}

/* Type-proven integer modulo path emitted by the C backend. The slow path
 * remains responsible for Lua's divide-by-zero diagnostic. */
static inline lnc_value lnc_mod_int(lnc_state *S, lnc_value a, lnc_value b) {
  int64_t x = a.u.i, y = b.u.i;
  int64_t r;
  if (y == 0) return lnc_mod_slow(S, a, b);
  if (y == -1) return lnc_intv(0); /* avoid C's INT64_MIN % -1 UB */
  r = x % y;
  if (r != 0 && ((r < 0) != (y < 0))) r += y;
  return lnc_intv(r);
}

int lnc_forprep(lnc_state *S, lnc_value *base);

static inline int lnc_fornext(lnc_state *S, lnc_value *base) {
  if (base[0].tag == LNC_TINT) {
    uint64_t count = (uint64_t)base[4].u.i;
    if (count > 0) {
      base[3].u.i = (int64_t)((uint64_t)base[3].u.i + (uint64_t)base[2].u.i);
      base[4].u.i = (int64_t)(count - 1);
      return 1;
    }
    return 0;
  }
  return lnc_fornext_slow(S, base);
}

void lnc_close_value(lnc_state *S, lnc_value v);
void lnc_close_value_err(lnc_state *S, lnc_value v, lnc_value err);
void lnc_tbc_register(lnc_state *S, lnc_frame *fr, int slot, int iscell);
void lnc_close_to(lnc_state *S, lnc_frame *fr, int level);
void lnc_unwind_tbc(lnc_state *S, int stacklevel, lnc_value *err);
int lnc_callmain(lnc_state *S, lnc_value *base, int nargs, int nres);

/* Debug hooks (debug.sethook) --------------------------------------- */

#define LNC_HOOKCALL  1
#define LNC_HOOKRET   2
#define LNC_HOOKLINE  4
#define LNC_HOOKCOUNT 8

/* Emitted by generated code: a call event at function entry, a return
 * event before returning (a tail call event instead for tail calls), and
 * line/count events whenever the current source line changes or a loop
 * jumps back.  Every entry point returns immediately when no hook is set,
 * so the check in generated code is a single load and branch. */
void lnc_hook_call(lnc_state *S);
void lnc_hook_return(lnc_state *S);
void lnc_hook_tail(lnc_state *S);
void lnc_hook_line(lnc_state *S, int line);
void lnc_hook_count(lnc_state *S);

/* Threads and coroutines (D-013) ------------------------------------- */

/* A thread is a GC object holding a suspended execution state: its own
 * value stack, frame chain, error jump chain and to-be-closed list.  The
 * running thread's state is loaded in lnc_state; resuming swaps them. */
lnc_thread *lnc_newthread(lnc_state *S);
void lnc_thread_save(lnc_state *S);
void lnc_thread_load(lnc_state *S, lnc_thread *t);
void lnc_thread_release_ctx(lnc_thread *t);
/* Resume `co` with `args`.  Returns the number of values written to `out`
 * (the yielded or returned values of `co`), or -1 when the coroutine
 * raised: then out[0] is the error object. */
int lnc_resume(lnc_state *S, lnc_thread *co, lnc_value *args, int nargs, lnc_value *out, int outcap);
int lnc_yield(lnc_state *S, lnc_value *vals, int n, lnc_value *out, int outcap);
void lnc_open_coroutine(lnc_state *S);
void lnc_inctny(lnc_state *S);   /* enter a non-yieldable boundary */
void lnc_dectny(lnc_state *S);
void lnc_thread_free_contents(lnc_state *S, lnc_thread *t);

/* Finalizers: register an object whose metatable has __gc (the finalizer
 * runs once, in reverse registration order, when it becomes unreachable or
 * when the state is closed). */
void lnc_mark_finalizable(lnc_state *S, lnc_gcobj *o);

/* Library registration helpers shared by luanc_lib.c and luanc_co.c */
lnc_table *lnc_newlib(lnc_state *S, const char *name);
void lnc_setfunc(lnc_state *S, lnc_table *t, const char *name, lnc_cfn fn);

/* Errors ------------------------------------------------------------- */

LNC_NORETURN void lnc_error(lnc_state *S, lnc_value err);
LNC_NORETURN void lnc_runtime_error(lnc_state *S, const char *fmt, ...);
/* " (field 'x')" for the operand named by generated code, or "" */
const char *lnc_varinfo(lnc_state *S);
const char *lnc_varinfo2(lnc_state *S, lnc_value a, lnc_value b);

/* Helpers shared with the standard library --------------------------- */

const char *lnc_typename(lnc_value v);
const char *lnc_objtypename(lnc_state *S, lnc_value v);
lnc_value lnc_tostring(lnc_state *S, lnc_value v);
int lnc_tonumber(lnc_value v, lnc_value *out); /* 1 on success */
lnc_table *lnc_as_table(lnc_value v);
lnc_value lnc_getglobal(lnc_state *S, const char *name);
void lnc_setglobal(lnc_state *S, const char *name, lnc_value v);
lnc_table *lnc_newtable_raw(lnc_state *S);
lnc_value lnc_newstr_c(lnc_state *S, const char *s);
lnc_value lnc_metamethod(lnc_state *S, lnc_value v, const char *event);
lnc_table *lnc_getmetatable(lnc_state *S, lnc_value v);
void lnc_setmetatable(lnc_state *S, lnc_value v, lnc_table *mt);
int lnc_jit_fn_lastline(lnc_state *S, const void *lfn);
int lnc_pcall(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap);
int lnc_xpcall(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap);
int lnc_require(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap);

#ifdef __cplusplus
}
#endif
#endif
