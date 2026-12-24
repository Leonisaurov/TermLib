/* Coroutines on separate C stacks (D-013).
 *
 * Compiled Lua functions are ordinary C functions, so a yield deep inside
 * nested calls cannot return through the C frames without losing them.
 * Each coroutine therefore gets its own C stack (ucontext on POSIX,
 * fibers on Windows) and its own lnc_threadstate (value stack, frame
 * chain, error jump chain, to-be-closed list).  A yield swaps back to the
 * resumer; the suspended C stack is untouched, so pcall boundaries,
 * <close> variables and C library frames survive yields exactly as in
 * the reference.
 *
 * All shared data (heap, globals, registry, module tables) lives in
 * lnc_state and is shared by every thread; only the execution state is
 * per thread.
 */
#include "luanc_rt.h"

#include <stdlib.h>
#include <string.h>
#include <errno.h>

#if defined(_WIN32)
#  define LNC_WINDOWS 1
#  define LNC_TLS __declspec(thread)
#  include <windows.h>
#else
#  define LNC_POSIX 1
#  define LNC_TLS _Thread_local
#  include <sys/mman.h>
#  include <unistd.h>
#endif

/* Context switching backend:
 *   - Windows: fibers;
 *   - x86-64 / aarch64 with GCC or Clang: a minimal assembly switch that
 *     saves only the callee-saved registers (no signal-mask syscall, ~50x
 *     cheaper than swapcontext);
 *   - anything else POSIX: ucontext (portable but slow). */
#if !defined(LNC_WINDOWS)
#  if defined(__GNUC__) && defined(__x86_64__)
#    define LNC_ASM_SWITCH 1
#  elif defined(__GNUC__) && defined(__aarch64__)
#    define LNC_ASM_SWITCH 1
#  else
#    define LNC_UCONTEXT 1
#    include <ucontext.h>
#  endif
#endif

/* AddressSanitizer needs to be told about stack switches, otherwise its
 * redzones and fake stack bookkeeping are wrong across a yield.  The hooks
 * live in the ASan runtime and are declared here only when compiling with
 * ASan, so normal builds have no dependency on them. */
#if defined(__SANITIZE_ADDRESS__)
#  define LNC_ASAN 1
#elif defined(__has_feature)
#  if __has_feature(address_sanitizer)
#    define LNC_ASAN 1
#  endif
#endif

#ifdef LNC_ASAN
extern void __sanitizer_start_switch_fiber(void **fake_stack_save, const void *bottom, size_t size);
extern void __sanitizer_finish_switch_fiber(void *fake_stack_save, const void **bottom_old, size_t *size_old);
#endif

/* Default C stack for a coroutine; LUANC_COSTACK (KiB) overrides it. */
#define LNC_COSTACK_DEFAULT ((size_t)1 << 20)

struct lnc_ctx {
#if defined(LNC_WINDOWS)
  LPVOID fiber;
#elif defined(LNC_ASM_SWITCH)
  void *sp;              /* saved stack pointer of the suspended context */
#else
  ucontext_t uc;
#endif
};

#if defined(LNC_ASM_SWITCH)
/* void lnc_asm_switch(void **from_sp, void *to_sp)
 *
 * Saves the callee-saved register set of the caller on its own stack,
 * stores that stack pointer in *from_sp, then restores the register set
 * of to_sp and returns into it.  A fresh context is a prepared stack (see
 * lnc_ctx_create) whose bottom frame returns into lnc_co_entry.
 */
#if defined(__x86_64__)
#if defined(__APPLE__)
#  define LNC_ASM_PROLOGUE_X64 ".globl _lnc_asm_switch\n_lnc_asm_switch:\n"
#  define LNC_ASM_EPILOGUE_X64 ""
#else
#  define LNC_ASM_PROLOGUE_X64 \
    ".globl lnc_asm_switch\n" \
    ".type lnc_asm_switch, @function\n" \
    "lnc_asm_switch:\n"
#  define LNC_ASM_EPILOGUE_X64 ".size lnc_asm_switch, .-lnc_asm_switch\n"
#endif
__asm__(
  ".text\n"
  LNC_ASM_PROLOGUE_X64
  "  pushq %rbp\n"
  "  pushq %rbx\n"
  "  pushq %r12\n"
  "  pushq %r13\n"
  "  pushq %r14\n"
  "  pushq %r15\n"
  "  movq %rsp, (%rdi)\n"
  "  movq %rsi, %rsp\n"
  "  popq %r15\n"
  "  popq %r14\n"
  "  popq %r13\n"
  "  popq %r12\n"
  "  popq %rbx\n"
  "  popq %rbp\n"
  "  ret\n"
  LNC_ASM_EPILOGUE_X64);
#elif defined(__aarch64__)
#if defined(__APPLE__)
#  define LNC_ASM_PROLOGUE_ARM64 ".globl _lnc_asm_switch\n_lnc_asm_switch:\n"
#  define LNC_ASM_EPILOGUE_ARM64 ""
#else
#  define LNC_ASM_PROLOGUE_ARM64 \
    ".globl lnc_asm_switch\n" \
    ".type lnc_asm_switch, %function\n" \
    "lnc_asm_switch:\n"
#  define LNC_ASM_EPILOGUE_ARM64 ".size lnc_asm_switch, .-lnc_asm_switch\n"
#endif
__asm__(
  ".text\n"
  LNC_ASM_PROLOGUE_ARM64
  "  stp x19, x20, [sp, #-160]!\n"
  "  mov x9, sp\n"
  "  stp x21, x22, [sp, #16]\n"
  "  stp x23, x24, [sp, #32]\n"
  "  stp x25, x26, [sp, #48]\n"
  "  stp x27, x28, [sp, #64]\n"
  "  stp x29, x30, [sp, #80]\n"
  "  stp d8, d9, [sp, #96]\n"
  "  stp d10, d11, [sp, #112]\n"
  "  stp d12, d13, [sp, #128]\n"
  "  stp d14, d15, [sp, #144]\n"
  "  str x9, [x0]\n"
  "  mov sp, x1\n"
  "  ldp x19, x20, [sp]\n"
  "  ldp x21, x22, [sp, #16]\n"
  "  ldp x23, x24, [sp, #32]\n"
  "  ldp x25, x26, [sp, #48]\n"
  "  ldp x27, x28, [sp, #64]\n"
  "  ldp x29, x30, [sp, #80]\n"
  "  ldp d8, d9, [sp, #96]\n"
  "  ldp d10, d11, [sp, #112]\n"
  "  ldp d12, d13, [sp, #128]\n"
  "  ldp d14, d15, [sp, #144]\n"
  "  add sp, sp, #160\n"
  "  ret\n"
  LNC_ASM_EPILOGUE_ARM64);
#endif
void lnc_asm_switch(void **from_sp, void *to_sp);
#endif

/* The coroutine whose entry function is about to run.  makecontext passes
 * no arguments and fibers get theirs from the API, so the swap sets this
 * immediately before switching; only one thread runs at a time.  Thread
 * local: two OS threads may each be inside their own state's swap. */
static LNC_TLS lnc_thread *lnc_boot;

static void lnc_co_entry(void);

/* ------------------------------------------------------------------ */
/* Execution state: lnc_state <-> lnc_thread                          */
/* ------------------------------------------------------------------ */

void lnc_thread_save(lnc_state *S) {
  lnc_thread *t = S->current;
  lnc_threadstate *st = &t->st;
  st->frames = S->frames;
  st->stack = S->stack;
  st->stacktop = S->stacktop;
  st->stacksize = S->stacksize;
  st->error_value = S->error_value;
  st->errjmp = S->errjmp;
  st->errhandler = S->errhandler;
  st->errhandling = S->errhandling;
  st->where = S->where;
  st->tbc = S->tbc;
  st->ntbc = S->ntbc;
  st->tbccap = S->tbccap;
  st->tailbuf = S->tailbuf;
  st->tailn = S->tailn;
  st->tailcap = S->tailcap;
  st->calldepth = S->calldepth;
  st->temp_roots = S->temp_roots;
  st->ntemp = S->ntemp;
  st->captemp = S->captemp;
  st->cstack_base = S->cstack_base;
  st->cstack_limit = S->cstack_limit;
  st->nny = S->nny;
  st->hookmask = S->hookmask;
  st->hookcount = S->hookcount;
  st->hookcountleft = S->hookcountleft;
  st->hook = S->hook;
  st->inhook = S->inhook;
  st->hooktail = S->hooktail;
  st->varinfo = S->varinfo;
}

void lnc_thread_load(lnc_state *S, lnc_thread *t) {
  lnc_threadstate *st = &t->st;
  S->current = t;
  S->frames = st->frames;
  S->stack = st->stack;
  S->stacktop = st->stacktop;
  S->stacksize = st->stacksize;
  S->error_value = st->error_value;
  S->errjmp = st->errjmp;
  S->errhandler = st->errhandler;
  S->errhandling = st->errhandling;
  S->where = st->where;
  S->tbc = st->tbc;
  S->ntbc = st->ntbc;
  S->tbccap = st->tbccap;
  S->tailbuf = st->tailbuf;
  S->tailn = st->tailn;
  S->tailcap = st->tailcap;
  S->calldepth = st->calldepth;
  S->temp_roots = st->temp_roots;
  S->ntemp = st->ntemp;
  S->captemp = st->captemp;
  S->cstack_base = st->cstack_base;
  S->cstack_limit = st->cstack_limit;
  S->nny = st->nny;
  S->hookmask = st->hookmask;
  S->hookcount = st->hookcount;
  S->hookcountleft = st->hookcountleft;
  S->hook = st->hook;
  S->inhook = st->inhook;
  S->hooktail = st->hooktail;
  S->varinfo = st->varinfo;
}

void lnc_inctny(lnc_state *S) { S->nny++; }
void lnc_dectny(lnc_state *S) { if (S->nny > 0) S->nny--; }

/* ------------------------------------------------------------------ */
/* C stack contexts                                                   */
/* ------------------------------------------------------------------ */

#ifndef LNC_WINDOWS

static size_t lnc_costack_size(void) {
  const char *env = getenv("LUANC_COSTACK");
  if (env && env[0]) {
    long kib = strtol(env, NULL, 10);
    if (kib > 0) return (size_t)kib * 1024;
  }
  return LNC_COSTACK_DEFAULT;
}

static size_t lnc_pagesize(void) {
  long ps = sysconf(_SC_PAGESIZE);
  return ps > 0 ? (size_t)ps : (size_t)4096;
}

/* One mmap'ed stack with a PROT_NONE guard page at the bottom (stacks grow
 * down), so an overflow faults at the guard instead of corrupting memory
 * silently; the runtime's own limit check usually raises first. */
static char *lnc_alloc_cstack(size_t *usable, size_t *guard) {
  size_t ps = lnc_pagesize();
  size_t total = ((*usable + ps - 1) / ps) * ps + ps;
  char *p = (char *)mmap(NULL, total, PROT_READ | PROT_WRITE,
                        MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
  if (p == MAP_FAILED) return NULL;
  if (mprotect(p, ps, PROT_NONE) != 0) {
    munmap(p, total);
    return NULL;
  }
  *guard = ps;
  *usable = total - ps;
  return p;
}

/* Live coroutine C stacks: a failed mmap reports how many are held, which
 * separates a leak from a genuine limit.  Thread local like the stacks. */
static LNC_TLS long lnc_cstacks_live = 0;

static void lnc_free_cstack(lnc_thread *t) {
  if (t->cstack) {
    munmap(t->cstack, t->cstack_size);
    t->cstack = NULL;
    if (lnc_cstacks_live > 0) lnc_cstacks_live--;
  }
}

#else /* LNC_WINDOWS */

static size_t lnc_costack_size(void) {
  const char *env = getenv("LUANC_COSTACK");
  if (env && env[0]) {
    long kib = strtol(env, NULL, 10);
    if (kib > 0) return (size_t)kib * 1024;
  }
  return LNC_COSTACK_DEFAULT;
}

static void lnc_free_cstack(lnc_thread *t) {
  (void)t; /* the fiber owns its stack and DeleteFiber releases it */
}

#endif

/* Creates the C stack and context of a coroutine thread. */
static void lnc_ctx_create(lnc_thread *t) {
  size_t size = lnc_costack_size();
  t->ctx = (lnc_ctx *)calloc(1, sizeof(lnc_ctx));
  if (!t->ctx) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
#if defined(LNC_WINDOWS)
  t->ctx->fiber = CreateFiberEx(0, size, 0, (LPFIBER_START_ROUTINE)lnc_co_entry, NULL);
  if (!t->ctx->fiber) { fprintf(stderr, "luanc: cannot allocate a coroutine stack\n"); exit(1); }
  t->st.cstack_limit = size / 5 * 4;
#else
  {
    size_t guard = 0;
    char *p = lnc_alloc_cstack(&size, &guard);
    if (!p) {
      fprintf(stderr, "luanc: cannot allocate a coroutine stack (%zu bytes, %ld live): %s\n",
              size, lnc_cstacks_live, strerror(errno));
      exit(1);
    }
    lnc_cstacks_live++;
    t->cstack = p;
    t->cstack_size = size + guard;
    t->st.cstack_limit = size / 5 * 4;
    t->st.cstack_base = NULL; /* set from the real frame address at entry */
#if defined(LNC_ASM_SWITCH)
    /* Prepare the bottom frame the switch will "return" into: the saved
     * registers are all zero except the return address of lnc_co_entry. */
    {
      uintptr_t top = ((uintptr_t)(p + guard + size)) & ~(uintptr_t)15;
#if defined(__x86_64__)
      /* stack: r15 r14 r13 r12 rbx rbp entry; after `ret` the entry runs
       * with rsp % 16 == 8, as a called function expects. */
      uintptr_t *sp = (uintptr_t *)((top - 7 * sizeof(uintptr_t)) & ~(uintptr_t)15);
      int i;
      for (i = 0; i < 6; i++) sp[i] = 0;
      sp[6] = (uintptr_t)lnc_co_entry;
      t->ctx->sp = sp;
#elif defined(__aarch64__)
      char *sp = (char *)(top - 160);
      memset(sp, 0, 160);
      *(uintptr_t *)(sp + 88) = (uintptr_t)lnc_co_entry; /* x30: return address */
      t->ctx->sp = sp;
#endif
    }
#else
    getcontext(&t->ctx->uc);
    t->ctx->uc.uc_stack.ss_sp = p + guard;
    t->ctx->uc.uc_stack.ss_size = size;
    t->ctx->uc.uc_link = NULL;
    makecontext(&t->ctx->uc, lnc_co_entry, 0);
#endif
  }
#endif
}

void lnc_thread_release_ctx(lnc_thread *t) {
  if (!t->ctx) return;
#if defined(LNC_WINDOWS)
  if (t->ctx->fiber) {
    /* The main thread's "fiber" is the thread itself (ConvertThreadToFiber in
     * lnc_ctx_switch), and a state close runs on it: DeleteFiber on the
     * running fiber is undefined and ends the thread behind LÖVE's back, so
     * the process hangs on its remaining threads.  Give the thread its Win32
     * identity back instead.  Coroutine fibers are only deleted when they
     * are not the one running. */
    if (t->ctx->fiber == GetCurrentFiber()) {
      if (IsThreadAFiber()) ConvertFiberToThread();
    } else {
      DeleteFiber(t->ctx->fiber);
    }
  }
#else
  lnc_free_cstack(t);
#endif
  free(t->ctx);
  t->ctx = NULL;
}

static void lnc_ctx_ensure(lnc_thread *t) {
  if (!t->ctx) {
    t->ctx = (lnc_ctx *)calloc(1, sizeof(lnc_ctx));
    if (!t->ctx) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
  }
}

static void lnc_ctx_switch(lnc_thread *from, lnc_thread *to) {
  lnc_ctx_ensure(from);
  lnc_ctx_ensure(to);
#ifdef LNC_ASAN
  __sanitizer_start_switch_fiber(&from->asan_fake_stack, to->asan_bottom, to->asan_size);
#endif
#if defined(LNC_WINDOWS)
  if (!from->ctx->fiber) {
    /* the first switch converts the running thread into a fiber */
    if (!IsThreadAFiber()) ConvertThreadToFiber(NULL);
    from->ctx->fiber = GetCurrentFiber();
  }
  SwitchToFiber(to->ctx->fiber);
#elif defined(LNC_ASM_SWITCH)
  lnc_asm_switch(&from->ctx->sp, to->ctx->sp);
#else
  swapcontext(&from->ctx->uc, &to->ctx->uc);
#endif
#ifdef LNC_ASAN
  __sanitizer_finish_switch_fiber(from->asan_fake_stack, NULL, NULL);
#endif
}

/* ------------------------------------------------------------------ */
/* Transfer buffer between resume and yield                           */
/* ------------------------------------------------------------------ */

static void *lnc_co_alloc(lnc_state *S, size_t sz) {
  void *p = malloc(sz ? sz : 1);
  if (!p) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
  S->bytes += sz;
  return p;
}

static void lnc_co_free(lnc_state *S, void *p, size_t sz) {
  if (p) {
    free(p);
    if (S->bytes >= sz) S->bytes -= sz; else S->bytes = 0;
  }
}

/* Values crossing a resume/yield must live outside both stacks: after the
 * switch the writer's stack may be overwritten by the reader. */
static void lnc_xfer_set(lnc_thread *co, lnc_value *vals, int n) {
  lnc_state *S = co->S;
  int i;
  if (n < 0) n = 0;
  if (n > co->xfercap) {
    int cap = co->xfercap ? co->xfercap : 8;
    lnc_value *p;
    while (cap < n) cap *= 2;
    p = (lnc_value *)realloc(co->xfer, (size_t)cap * sizeof(lnc_value));
    if (!p) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
    S->bytes += (size_t)(cap - co->xfercap) * sizeof(lnc_value);
    co->xfer = p;
    co->xfercap = cap;
  }
  for (i = 0; i < n; i++) co->xfer[i] = vals[i];
  co->nxfer = n;
}

static int lnc_xfer_to(lnc_thread *co, lnc_value *out, int outcap) {
  int i, n = co->nxfer;
  if (n > outcap) n = outcap;
  if (n < 0) n = 0;
  for (i = 0; i < n; i++) out[i] = co->xfer[i];
  return n;
}

/* ------------------------------------------------------------------ */
/* Thread lifecycle                                                   */
/* ------------------------------------------------------------------ */

lnc_thread *lnc_newthread(lnc_state *S) {
  lnc_thread *t = (lnc_thread *)lnc_co_alloc(S, sizeof(lnc_thread));
  memset(t, 0, sizeof(*t));
  t->hdr.type = LNC_GCTHREAD;
  t->hdr.marked = 0;
  t->hdr.next = S->objects;
  S->objects = &t->hdr;
  t->S = S;
  t->status = LNC_COSUSPENDED;
  t->entry = lnc_nilv();
  t->st.stacksize = LNC_MAXSTACK;
  /* One virtual stack per thread.  It is deliberately not counted in
   * S->bytes (the main stack is not counted either): pages are committed
   * lazily by the OS, and counting it would distort the GC threshold. */
  t->st.stack = (lnc_value *)malloc((size_t)LNC_MAXSTACK * sizeof(lnc_value));
  if (!t->st.stack) { fprintf(stderr, "luanc: out of memory\n"); exit(1); }
  t->st.stacktop = 0;
  {
    size_t asan_bottom_init = 0;
    (void)asan_bottom_init;
    t->asan_bottom = NULL;
    t->asan_size = 0;
  }
  lnc_ctx_create(t);
#ifdef LNC_ASAN
  if (t->cstack) {
    /* ucontext stacks are known: bottom is the guard end of the mapping */
    t->asan_bottom = t->cstack;
    t->asan_size = t->cstack_size;
  }
#endif
  return t;
}

/* Frees a collected thread.  Called from the sweep phase (see luanc_rt.c);
 * a running thread is a root and is never collected. */
void lnc_thread_free_contents(lnc_state *S, lnc_thread *t) {
  if (t->ismain) {
    /* While the main thread runs, its execution buffers are the ones in
     * lnc_state, which lnc_closestate frees itself; its saved state may
     * hold the same pointers, so nothing here is freed twice. */
    if (t->xfer) {
      lnc_co_free(S, t->xfer, (size_t)t->xfercap * sizeof(lnc_value));
      t->xfer = NULL;
    }
    lnc_thread_release_ctx(t);
    return;
  }
  if (t->st.stack) {
    free(t->st.stack);
    t->st.stack = NULL;
  }
  if (t->st.tbc) {
    lnc_co_free(S, t->st.tbc, (size_t)t->st.tbccap * sizeof(lnc_tbc));
    t->st.tbc = NULL;
  }
  if (t->st.tailbuf) {
    lnc_co_free(S, t->st.tailbuf, (size_t)t->st.tailcap * sizeof(lnc_value));
    t->st.tailbuf = NULL;
  }
  if (t->st.temp_roots) {
    lnc_co_free(S, t->st.temp_roots, (size_t)t->st.captemp * sizeof(lnc_value));
    t->st.temp_roots = NULL;
  }
  if (t->xfer) {
    lnc_co_free(S, t->xfer, (size_t)t->xfercap * sizeof(lnc_value));
    t->xfer = NULL;
  }
  lnc_thread_release_ctx(t);
}

/* ------------------------------------------------------------------ */
/* Switching                                                          */
/* ------------------------------------------------------------------ */

static void lnc_co_entry(void) {
  lnc_thread *co = lnc_boot;
  lnc_state *S = co->S;
  jmp_buf jb;
  int n;

  lnc_boot = NULL;
#ifdef LNC_ASAN
  {
    const void *bottom_old = NULL;
    size_t size_old = 0;
    __sanitizer_finish_switch_fiber(NULL, &bottom_old, &size_old);
    if (S->mainthread && S->mainthread->asan_bottom == NULL) {
      S->mainthread->asan_bottom = (void *)bottom_old;
      S->mainthread->asan_size = size_old;
    }
  }
#endif
  lnc_thread_load(S, co);
  co->started = 1;
  if (!S->cstack_base) S->cstack_base = lnc_cstack_ptr();
  if (setjmp(jb) == 0) {
    S->errjmp = &jb;
    n = lnc_call(S, S->stack, co->nargs, -1);
    lnc_xfer_set(co, S->stack, n);
    S->stacktop = 0;
  } else {
    /* An uncaught error kills the coroutine, but (like the reference) its
     * pending to-be-closed variables are NOT run here: they stay in the
     * saved state until coroutine.close enters the thread again.  The frame
     * chain is dropped: after the longjmp those C frames are dead memory
     * that later calls reuse, so the GC must never walk them again. */
    lnc_value err = S->error_value;
    S->errjmp = NULL;
    S->frames = NULL;
    S->stacktop = 0;
    /* a hook that raised leaves the guard set; the thread is dead but
     * coroutine.close re-enters it to unwind <close> values */
    S->inhook = 0;
    S->hooktail = 0;
    S->errhandler = lnc_nilv();
    S->errhandling = 0;
    S->callname = NULL;
    S->callwhat = NULL;
    S->calltail = 0;
    lnc_xfer_set(co, &err, 1);
    co->failed = 1;
  }
  co->status = LNC_CODEAD;
  co->resumer->status = LNC_CORUNNING;
  lnc_thread_save(S);
  for (;;) {
    lnc_ctx_switch(co, co->resumer);
    /* Only coroutine.close re-enters a dead thread: unwind its pending
     * variables here, on its own stack, then leave for good. */
    if (co->closing) {
      lnc_value err = co->nxfer > 0 ? co->xfer[0] : lnc_nilv();
      co->closing = 0;
      /* A message handler left active by a suspended xpcall applies only
       * to its protected call; coroutine.close unwinds outside it, so
       * closing errors are reported raw, like the reference. */
      S->errhandler = lnc_nilv();
      S->errhandling = 0;
      S->nny++;
      lnc_unwind_tbc(S, 0, &err);
      S->nny--;
      S->frames = NULL;
      S->stacktop = 0;
      S->ntbc = 0;
      S->errjmp = NULL;
      S->errhandler = lnc_nilv();
      S->errhandling = 0;
      co->status = LNC_CODEAD;
      co->resumer->status = LNC_CORUNNING;
      co->failed = !lnc_isnil(err);
      if (co->failed) lnc_xfer_set(co, &err, 1);
      else lnc_xfer_set(co, NULL, 0);
      lnc_thread_save(S);
    }
  }
}

int lnc_resume(lnc_state *S, lnc_thread *co, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_thread *cur = S->current;
  int i;

  if (co->status == LNC_CODEAD) {
    if (outcap > 0) out[0] = lnc_newstr_c(S, "cannot resume dead coroutine");
    return -1;
  }
  if (co->status != LNC_COSUSPENDED) {
    if (outcap > 0) out[0] = lnc_newstr_c(S, "cannot resume non-suspended coroutine");
    return -1;
  }
  /* The reference's C-call limit (nCcalls) is shared by every coroutine, so
   * an infinite recursion of resumes fails with "C stack overflow".  Here
   * each thread has its own C stack, so the depth is counted in the shared
   * state instead. */
  if (S->resume_depth >= 200) {
    if (outcap > 0) out[0] = lnc_newstr_c(S, "C stack overflow");
    return -1;
  }
  S->resume_depth++;
  /* Copy the arguments while the caller is still the running thread: they
   * live on its stack and must cross into the thread's heap buffer before
   * any switch (and any allocation) can invalidate that reasoning. */
  if (co->started) lnc_xfer_set(co, args, nargs);
  /* While `co` runs, the resumer is suspended inside the C frame of
   * resume/resume's caller (pushed by lnc_call): the reference's
   * debug.getinfo/getlocal number levels from it. */
  lnc_thread_save(S);
  lnc_thread_load(S, co);
  co->resumer = cur;
  if (!co->started) {
    if (nargs + 1 > S->stacksize) {
      lnc_thread_save(S);
      lnc_thread_load(S, cur);
      lnc_runtime_error(S, "stack overflow");
    }
    S->stack[0] = co->entry;
    for (i = 0; i < nargs; i++) S->stack[i + 1] = args[i];
    S->stacktop = nargs + 1;
    co->nargs = nargs;
  }
  lnc_thread_save(S);
  cur->status = LNC_CONORMAL;
  co->status = LNC_CORUNNING;
  co->failed = 0;
  if (!co->started) lnc_boot = co;
  lnc_ctx_switch(cur, co);
  lnc_thread_load(S, cur);
  S->resume_depth--;
  if (co->failed) {
    if (outcap > 0) out[0] = co->nxfer > 0 ? co->xfer[0] : lnc_nilv();
    return -1;
  }
  return lnc_xfer_to(co, out, outcap);
}

int lnc_yield(lnc_state *S, lnc_value *vals, int n, lnc_value *out, int outcap) {
  lnc_thread *co = S->current;
  /* These two errors are raised by the C yield function itself, so the
   * reference reports them without a source position. */
  if (co->ismain) {
    lnc_error(S, lnc_newstr_c(S, "attempt to yield from outside a coroutine"));
  }
  if (S->nny > 0) {
    lnc_error(S, lnc_newstr_c(S, "attempt to yield across a C-call boundary"));
  }
  lnc_xfer_set(co, vals, n);
  /* The C frame of the yield function (pushed by lnc_call) is on this
   * thread's stack while suspended: debug.getlocal/getinfo number levels
   * from it (no locals), like the reference's CallInfo.  It lives on this
   * C stack, which the suspension preserves. */
  lnc_thread_save(S);
  co->status = LNC_COSUSPENDED;
  co->resumer->status = LNC_CORUNNING;
  lnc_ctx_switch(co, co->resumer);
  if (co->closing) {
    /* coroutine.close: unwind this thread on its own stack, then leave for
     * good.  The Lua code that called yield is never resumed. */
    lnc_value err = lnc_nilv();
    /* Closing runs outside any suspended xpcall: its message handler must
     * not transform __close errors (reference coroutine.lua:496-512). */
    S->errhandler = lnc_nilv();
    S->errhandling = 0;
    S->nny++;
    lnc_unwind_tbc(S, 0, &err);
    S->nny--;
    S->frames = NULL;
    S->stacktop = 0;
    S->ntbc = 0;
    S->errhandler = lnc_nilv();
    S->errhandling = 0;
    co->status = LNC_CODEAD;
    co->resumer->status = LNC_CORUNNING;
    co->failed = !lnc_isnil(err);
    if (co->failed) lnc_xfer_set(co, &err, 1);
    else lnc_xfer_set(co, NULL, 0);
    lnc_thread_save(S);
    lnc_ctx_switch(co, co->resumer);
    for (;;) {
    }
  }
  return lnc_xfer_to(co, out, outcap);
}

/* ------------------------------------------------------------------ */
/* coroutine library                                                  */
/* ------------------------------------------------------------------ */

static lnc_thread *co_check(lnc_state *S, lnc_value *args, int nargs, int idx, const char *fn) {
  if (idx > nargs || args[idx - 1].tag != LNC_TTHREAD) {
    lnc_value v = idx <= nargs ? args[idx - 1] : lnc_nilv();
    lnc_runtime_error(S, "bad argument #%d to '%s' (thread expected, got %s)",
      idx, fn, idx <= nargs ? lnc_objtypename(S, v) : "no value");
  }
  return (lnc_thread *)args[idx - 1].u.gc;
}

static int co_status_of(lnc_state *S, lnc_thread *co) {
  if (co == S->current) return LNC_CORUNNING;
  return co->status;
}

static int lib_co_create(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_thread *co;
  if (nargs < 1 || args[0].tag != LNC_TFUNC) {
    lnc_value v = nargs >= 1 ? args[0] : lnc_nilv();
    lnc_runtime_error(S, "bad argument #1 to 'create' (function expected, got %s)",
      nargs >= 1 ? lnc_objtypename(S, v) : "no value");
  }
  co = lnc_newthread(S);
  co->entry = args[0];
  if (outcap >= 1) out[0] = lnc_threadv(co);
  return outcap >= 1 ? 1 : 0;
}

static int lib_co_resume(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_thread *co = co_check(S, args, nargs, 1, "resume");
  int n;
  if (outcap < 1) {
    lnc_resume(S, co, args + 1, nargs - 1, out, 0);
    return 0;
  }
  n = lnc_resume(S, co, args + 1, nargs - 1, out + 1, outcap - 1);
  if (n < 0) {
    out[0] = lnc_boolv(0);
    return outcap >= 2 ? 2 : 1;
  }
  out[0] = lnc_boolv(1);
  return 1 + n;
}

static int lib_co_yield(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  return lnc_yield(S, args, nargs, out, outcap);
}

static void lnc_close_enter(lnc_state *S, lnc_thread *co, lnc_thread *cur);
static int lnc_close_result(lnc_state *S, lnc_thread *co, lnc_value *out, int outcap);

/* coroutine.wrap closes a dead coroutine before propagating its error: the
 * pending <close> variables run on the coroutine's own stack and an error
 * they raise replaces the original one (auxwrap calls lua_closethread). */
static lnc_value wrap_close_error(lnc_state *S, lnc_thread *co, lnc_value err) {
  if (co->status == LNC_CODEAD && co->st.ntbc > 0) {
    lnc_value res[2];
    lnc_close_enter(S, co, S->current);
    (void)lnc_close_result(S, co, res, 2);
    if (!lnc_truthy(res[0])) err = res[1];
  }
  return err;
}

static int lib_co_wrap_call(lnc_state *S, lnc_closure *cl, lnc_value *args, int nargs,
                            lnc_value *out, int outcap) {
  lnc_thread *co = (lnc_thread *)cl->upvals[0]->v.u.gc;
  if (outcap <= 0) {
    /* The call discards its results, but the error object still has to be
     * raised: read it through a local window (a zero outcap used to lose
     * it - QA-003). */
    lnc_value err;
    int n = lnc_resume(S, co, args, nargs, &err, 1);
    if (n < 0) {
      err = wrap_close_error(S, co, err);
      lnc_error(S, err);
    }
    return 0;
  }
  {
    int n = lnc_resume(S, co, args, nargs, out, outcap);
    if (n < 0) {
      lnc_value err = wrap_close_error(S, co, out[0]);
      lnc_error(S, err);
    }
    return n;
  }
}

static int lib_co_wrap(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_thread *co;
  lnc_value clv;
  lnc_closure *cl;
  if (nargs < 1 || args[0].tag != LNC_TFUNC) {
    lnc_runtime_error(S, "bad argument #1 to 'wrap' (function expected, got %s)",
      nargs >= 1 ? lnc_objtypename(S, args[0]) : "no value");
  }
  co = lnc_newthread(S);
  /* The new thread is not reachable yet: root it until the closure holds it. */
  lnc_pushroot(S, lnc_threadv(co));
  co->entry = args[0];
  clv = lnc_newcclosure_up(S, lib_co_wrap_call, 1);
  lnc_pushroot(S, clv);
  cl = (lnc_closure *)clv.u.gc;
  cl->upvals[0] = lnc_newupval(S, lnc_threadv(co));
  lnc_poproot(S);
  lnc_poproot(S);
  if (outcap >= 1) out[0] = clv;
  return outcap >= 1 ? 1 : 0;
}

static int lib_co_running(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  (void)args; (void)nargs;
  if (outcap >= 1) out[0] = lnc_threadv(S->current);
  if (outcap >= 2) out[1] = lnc_boolv(S->current->ismain);
  return outcap >= 2 ? 2 : outcap;
}

static int lib_co_status(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_thread *co = co_check(S, args, nargs, 1, "status");
  const char *name;
  switch (co_status_of(S, co)) {
    case LNC_CORUNNING: name = "running"; break;
    case LNC_COSUSPENDED: name = "suspended"; break;
    case LNC_CONORMAL: name = "normal"; break;
    default: name = "dead"; break;
  }
  if (outcap >= 1) out[0] = lnc_newstr_c(S, name);
  return outcap >= 1 ? 1 : 0;
}

static int lib_co_isyieldable(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_value v = nargs >= 1 ? args[0] : lnc_nilv();
  int yieldable;
  if (v.tag == LNC_TNIL) v = lnc_threadv(S->current);
  else if (v.tag != LNC_TTHREAD)
    lnc_runtime_error(S, "bad argument #1 to 'isyieldable' (thread expected, got %s)", lnc_objtypename(S, v));
  if (v.u.gc == (lnc_gcobj *)S->current) {
    yieldable = !S->current->ismain && S->nny == 0;
  } else {
    lnc_thread *co = (lnc_thread *)v.u.gc;
    /* A suspended coroutine can yield; the main thread never can; a
     * coroutine running somewhere else in the chain is not yieldable. */
    yieldable = !co->ismain && co->status == LNC_COSUSPENDED;
  }
  if (outcap >= 1) out[0] = lnc_boolv(yieldable);
  return outcap >= 1 ? 1 : 0;
}

/* Reads the outcome of a close (or of a dead coroutine) from its transfer
 * buffer and resets it. */
static int lnc_close_result(lnc_state *S, lnc_thread *co, lnc_value *out, int outcap) {
  int failed = co->failed;
  lnc_value err = failed && co->nxfer > 0 ? co->xfer[0] : lnc_nilv();
  (void)S;
  co->failed = 0;
  co->nxfer = 0;
  co->st.stacktop = 0;
  if (failed) {
    if (outcap >= 1) out[0] = lnc_boolv(0);
    if (outcap >= 2) out[1] = err;
    return outcap >= 2 ? 2 : 1;
  }
  if (outcap >= 1) out[0] = lnc_boolv(1);
  return outcap >= 1 ? 1 : 0;
}

/* Enters `co` so it can unwind its pending to-be-closed variables on its
 * own stack (coroutine.close), then comes back. */
static void lnc_close_enter(lnc_state *S, lnc_thread *co, lnc_thread *cur) {
  co->closing = 1;
  lnc_thread_save(S);
  lnc_thread_load(S, co);
  co->resumer = cur;
  lnc_thread_save(S);
  cur->status = LNC_CONORMAL;
  co->status = LNC_CORUNNING;
  lnc_ctx_switch(cur, co);
  lnc_thread_load(S, cur);
  co->closing = 0;
}

static int lib_co_close(lnc_state *S, lnc_value *args, int nargs, lnc_value *out, int outcap) {
  lnc_thread *co = co_check(S, args, nargs, 1, "close");
  lnc_thread *cur = S->current;
  if (co == cur || co->status == LNC_CONORMAL || co->status == LNC_CORUNNING) {
    lnc_runtime_error(S, "cannot close a %s coroutine",
      co == cur ? "running" : "normal");
  }
  if (co->status == LNC_CODEAD && co->st.ntbc > 0) {
    /* Died with pending <close> variables: run them on its stack. */
    lnc_close_enter(S, co, cur);
    return lnc_close_result(S, co, out, outcap);
  }
  if (co->status == LNC_CODEAD || !co->started) {
    co->status = LNC_CODEAD;
    return lnc_close_result(S, co, out, outcap);
  }
  /* Suspended at a yield: enter the thread and let yield unwind it. */
  lnc_close_enter(S, co, cur);
  return lnc_close_result(S, co, out, outcap);
}

void lnc_open_coroutine(lnc_state *S) {
  lnc_table *lib = lnc_newlib(S, "coroutine");
  lnc_setfunc(S, lib, "create", lib_co_create);
  lnc_setfunc(S, lib, "resume", lib_co_resume);
  lnc_setfunc(S, lib, "yield", lib_co_yield);
  lnc_setfunc(S, lib, "wrap", lib_co_wrap);
  lnc_setfunc(S, lib, "running", lib_co_running);
  lnc_setfunc(S, lib, "status", lib_co_status);
  lnc_setfunc(S, lib, "isyieldable", lib_co_isyieldable);
  lnc_setfunc(S, lib, "close", lib_co_close);
}
