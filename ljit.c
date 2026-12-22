/*
** $Id: ljit.c $
** Copy-and-patch JIT: knobs, code arena, compile driver (selection,
** two-pass layout, patching, pcmap), entry and exit protocol, stats
** See Copyright Notice in lua.h
*/

#define _GNU_SOURCE

#define ljit_c
#define LUA_CORE

#include "lprefix.h"

#include "lua.h"

#include "ljit.h"

#if defined(LUA_USE_JIT)

#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

#include "ldebug.h"
#include "ldo.h"
#include "lfunc.h"
#include "lgc.h"
#include "lobject.h"
#include "lopcodes.h"
#include "lopnames.h"
#include "lstate.h"
#include "lstring.h"
#include "ltable.h"
#include "lvm.h"

#include "ljit_emit.h"
#include "ljit_t2.h"
#define JIT_STENCIL_TABLES
#include "ljit_stencils.h"

#if defined(__x86_64__)
#include "ljit_x86_64.h"
#else
#error "no JIT backend for this architecture"
#endif


/* the stencils were compiled for this very layout (ljit_emit.h) */
#define JIT_FPV(n,v)	JIT_FPV_##n = (v),
enum { JIT_FP_LIST(JIT_FPV) JIT_FPV_dummy_ };
#define JIT_FPCHK(n,e)  /* fails: stencils built for another layout */ \
  typedef char jit_fp_mismatch_##n[((long)(e) == (long)JIT_FPV_##n) ? 1 : -1];
JIT_FINGERPRINT(JIT_FPCHK)


/*
** {======================================================
** State and knobs
** =======================================================
*/

#define JIT_DEF_THRESHOLD	64

#define ARENA_CODE	((size_t)64 << 20)	/* code half (RX) */
#define ARENA_DATA	((size_t)32 << 20)	/* data half (RW) */
#define ARENA_SIZE	(ARENA_CODE + ARENA_DATA)
#define ARENA_PAGE	((size_t)4096)
/* Allocation unit of both arena halves.  64 bytes (a cache line, and the
   fetch and decoded-instruction windows of current x86 cores): every
   compiled function's code, and its cold part, starts on a line boundary,
   so that a function's hot code keeps its alignment when unrelated code
   (other stencils, other functions) changes size.  Without it single
   programs moved by up to 8.5% between builds with identical hot code. */
#define CODE_ALIGN	64
#define alignup(n)	(((n) + CODE_ALIGN - 1) & ~(size_t)(CODE_ALIGN - 1))
#define NCLASSES	1024	/* exact-size free lists up to 16 KB */

typedef struct FreeBlock {
  struct FreeBlock *next;
  uint32_t off, size;
} FreeBlock;

typedef struct Heap {  /* allocator of one arena half */
  size_t base, limit, used;  /* offsets in the arena */
  FreeBlock *cls[NCLASSES];  /* exact-size classes, in CODE_ALIGN units */
  FreeBlock *big;            /* larger blocks, first fit */
} Heap;

typedef struct JitState {
  JitLibEntry libtab[JIT_LIBTAB + JIT_LIBPAD];  /* first: luaJ_libtab */
  int on;           /* LUA_JIT */
  int threshold;    /* LUA_JIT_THRESHOLD */
  int stress;       /* LUA_JIT_STRESS=exit */
  int stats;        /* LUA_JIT_STATS */
  int nloopid;      /* LUA_JIT_LOOPS: ids of compiled Protos */
  const char *dump; /* LUA_JIT_DUMP: directory for code dumps, or NULL */
  unsigned off;     /* LUA_JIT_OFF: JIT_OFF(...) switches turned off */
  int arenatried;
  unsigned char *arena;  /* NULL until the first compilation */
  Heap code, data;
  const JitStencilSet *set;
  const unsigned char *rodata;  /* the set's rodata, inside the arena */
  void *helpers[JIT_NHELPERS + 1];
  /* stats */
  unsigned long ncompiled, nfailed, nfreed;
  unsigned long codebytes, databytes;
  unsigned long nexit[NUM_OPCODES];     /* exits before each opcode */
  unsigned long nnative[NUM_OPCODES];   /* compiled instances (static) */
  unsigned long nexec[NUM_OPCODES];     /* native executions */
  unsigned long ninstr;            /* instructions of compiled Protos */
  unsigned long t2codebytes;       /* of them, tier-2 code */
  unsigned long countbytes;        /* of them, LUA_JIT_STATS count items */
  double t1time, t2time;           /* seconds compiling (stats only) */
  JitT2Stats t2;
  unsigned long *sthot, *stcold;  /* LUA_JIT_STATS=2: per stencil, entries
                                     and entries into its cold part */
} JitState;

/* compiled code of one Proto */
typedef struct JitProto {
  unsigned char *code;
  uint32_t codeoff, codesize;   /* arena block */
  uint32_t dataoff, datasize;   /* arena block */
  unsigned char *data;
  uint32_t *pcmap;              /* [sizecode] offsets into 'code' */
  uint32_t *postmap;            /* [sizecode] of the CALLs' return points */
  uint32_t *nexec;              /* LUA_JIT_STATS: per-pc counters (data) */
  uint32_t *ncold;              /* LUA_JIT_STATS=2: per-item cold entries */
  int *itst;                    /* LUA_JIT_STATS=2: per item: stencil, pc
                                   whose counter counts its entries (-1) */
  int nitems;
  unsigned long nexits;
  int sizecode;
  int loopid;                   /* LUA_JIT_LOOPS: id in the census file */
  void *t2;                     /* tier-2 regions (ljit_r_t2.c) or NULL */
  void *t2deps;                 /* tier-2 regions that inlined this Proto
                                   (ljit_r_tr.c) or NULL */
} JitProto;

/*
** LUA_JIT_LOOPS=<file>: loop census (bench/census.lua reads it).  Implies
** LUA_JIT_STATS (per-pc tier-1 counters).  Lines:
**   C id source linedefined lastlinedefined sizecode   (compiled Proto)
**   N id pc count ...      (tier-1 executions per pc, when the Proto is freed)
**   T id head end state entries d.miss d.arith d.table d.type why whypc
**     [pc:reason:count ...]        (tier-2 candidate, ljit_r_t2.c)
** Statistics only: nothing changes when the variable is unset.
*/
FILE *luaJ_loopsf = NULL;


JitT2Stats *luaJ_t2_stats (JitState *js) { return &js->t2; }


static int envint (const char *name, int def) {
  const char *s = getenv(name);
  return (s != NULL && *s != '\0') ? atoi(s) : def;
}


/* default stencil of each opcode ('jit_st_<OPNAME>'), or JIT_ST_NONE */
static int jit_default[NUM_OPCODES];

#define jit_stname(i)	(jit_stencil_nblob + jit_stencil_noff[i])

/* 1 when the names are in strcmp order (ljitgen sorts them) */
static int jit_namesorted;

static int findstencil (const char *name) {
  int i;
  if (jit_namesorted) {
    int lo = 0, hi = JIT_NSTENCILS - 1;
    while (lo <= hi) {
      int mid = (lo + hi) / 2;
      int c = strcmp(jit_stname(mid), name);
      if (c == 0) return mid;
      else if (c < 0) lo = mid + 1;
      else hi = mid - 1;
    }
    return JIT_ST_NONE;
  }
  for (i = 0; i < JIT_NSTENCILS; i++)
    if (strcmp(jit_stname(i), name) == 0)
      return i;
  return JIT_ST_NONE;
}


/*
** Expand the packed generated table of 'set' into its JitStencil array
** (process-wide, like 'jit_default').
*/
static void expandset (const JitStencilSet *set) {
  int i, sorted = 1;
  for (i = 0; i < JIT_NSTENCILS; i++) {
    const JitStencilRec *r = &set->rec[i];
    JitStencil *s = &set->st[i];
    s->code = set->code + r->code;
    s->rel = set->rel + r->rel;
    s->size = r->size;
    s->nrel = r->nrel;
    s->tail_hole = r->tail_hole;
    s->csize = r->csize;
    if (i > 0 && strcmp(jit_stname(i - 1), jit_stname(i)) >= 0)
      sorted = 0;
  }
  jit_namesorted = sorted;
}

/* fill the process-wide tables, once: the first states of two threads may
   come here together */
static void inittables (void) {
  static int once = 0;  /* 1: being filled, 2: filled */
  int op, none = 0;
  if (__atomic_load_n(&once, __ATOMIC_ACQUIRE) == 2) return;
  if (__atomic_compare_exchange_n(&once, &none, 1, 0, __ATOMIC_ACQUIRE,
                                  __ATOMIC_ACQUIRE)) {
    expandset(&jit_base_set);
    for (op = 0; op < NUM_OPCODES; op++)
      jit_default[op] = findstencil(opnames[op]);
    __atomic_store_n(&once, 2, __ATOMIC_RELEASE);
  }
  else while (__atomic_load_n(&once, __ATOMIC_ACQUIRE) != 2) ;
}


/* LUA_JIT_OFF: comma-separated names of JIT_OFF_LIST */
static unsigned offmask (const char *s) {
#define JIT_OFF_NAME(n,str)	str,
  static const char *const names[] = { JIT_OFF_LIST(JIT_OFF_NAME) NULL };
#undef JIT_OFF_NAME
  unsigned m = 0;
  while (s != NULL && *s != '\0') {
    size_t len = strcspn(s, ",");
    int k;
    for (k = 0; names[k] != NULL; k++)
      if (strlen(names[k]) == len && strncmp(names[k], s, len) == 0) break;
    if (names[k] != NULL) m |= 1u << k;
    else if (len > 0)
      fprintf(stderr, "[jit] LUA_JIT_OFF: unknown name '%.*s'\n", (int)len, s);
    s += len + (s[len] == ',');
  }
  return m;
}


/* tier 2 compiles for a loop, a function or a failing guard that ran this
   often (in tier-1 code) */
unsigned luaJ_threshold (lua_State *L) {
  return (unsigned)G(L)->jit->threshold;
}


int luaJ_isoff (lua_State *L, unsigned mask) {
  JitState *js = G(L)->jit;
  return js != NULL && (js->off & mask) != 0;
}


void luaJ_initstate (lua_State *L) {
  global_State *g = G(L);
  JitState *js;
  g->jit = NULL;
  if (envint("LUA_JIT", 1) == 0)
    return;
  luaJ_mutate_init();  /* LUA_JIT_MUTATE (-DLUAJ_MUTATE builds only) */
  js = (JitState *)calloc(1, sizeof(JitState));
  if (js == NULL)
    return;  /* JIT off */
  js->on = 1;
  luaJ_libinit(js->libtab);
  js->threshold = envint("LUA_JIT_THRESHOLD", JIT_DEF_THRESHOLD);
  if (js->threshold < 0) js->threshold = 0;
  {
    const char *s = getenv("LUA_JIT_STRESS");
    js->stress = (s != NULL && strcmp(s, "exit") == 0);
  }
  js->stats = envint("LUA_JIT_STATS", 0);
  if (js->stats >= 2) {  /* per-stencil cold-part entries */
    js->sthot = (unsigned long *)calloc(2 * (size_t)JIT_NSTENCILS,
                                        sizeof(unsigned long));
    if (js->sthot == NULL) js->stats = 1;
    else js->stcold = js->sthot + JIT_NSTENCILS;
  }
  {
    const char *s = getenv("LUA_JIT_LOOPS");
    if (s != NULL && *s != '\0' && luaJ_loopsf == NULL &&
        (luaJ_loopsf = fopen(s, "w")) != NULL && !js->stats)
      js->stats = 1;
  }
  js->dump = getenv("LUA_JIT_DUMP");
  if (js->dump != NULL && *js->dump == '\0') js->dump = NULL;
  js->off = offmask(getenv("LUA_JIT_OFF"));
  js->set = &jit_base_set;
  inittables();
  g->jit = js;
}


static void *t2enter_timed (lua_State *L, CallInfo *ci, JitT2Ref *r);


static void printstats (JitState *js) {
  int op;
  fprintf(stderr, "[jit] protos compiled %lu, failed %lu, freed %lu; "
          "code %lu bytes, data %lu bytes\n", js->ncompiled, js->nfailed,
          js->nfreed, js->codebytes, js->databytes);
  fprintf(stderr, "[jit] compile: tier1 %lu instructions, %lu code bytes "
          "(+%lu of count items), %.3f ms; tier2 %lu code bytes, %.3f ms\n",
          js->ninstr, js->codebytes - js->t2codebytes - js->countbytes,
          js->countbytes, js->t1time * 1e3,
          js->t2codebytes, js->t2time * 1e3);
  fprintf(stderr, "[jit] %-12s %10s %12s %12s\n", "opcode", "compiled",
          "native-exec", "exits");
  for (op = 0; op < NUM_OPCODES; op++) {
    if (js->nnative[op] || js->nexec[op] || js->nexit[op])
      fprintf(stderr, "[jit] %-12s %10lu %12lu %12lu\n", opnames[op],
              js->nnative[op], js->nexec[op], js->nexit[op]);
  }
  if (js->sthot != NULL) {  /* LUA_JIT_STATS=2 */
    int st;
    for (st = 0; st < JIT_NSTENCILS; st++)
      if (js->sthot[st] || js->stcold[st])
        fprintf(stderr, "[jit] stencil %-28s entries %12lu cold %12lu\n",
                jit_stname(st), js->sthot[st], js->stcold[st]);
  }
}


void luaJ_closestate (lua_State *L) {
  JitState *js = G(L)->jit;
  int i;
  if (js == NULL) return;
  if (js->stats) {
    printstats(js); luaJ_t2_printstats(&js->t2);
  }
  for (i = 0; i < NCLASSES; i++) {
    FreeBlock *b, *nb;
    for (b = js->code.cls[i]; b; b = nb) { nb = b->next; free(b); }
    for (b = js->data.cls[i]; b; b = nb) { nb = b->next; free(b); }
  }
  {
    FreeBlock *b, *nb;
    for (b = js->code.big; b; b = nb) { nb = b->next; free(b); }
    for (b = js->data.big; b; b = nb) { nb = b->next; free(b); }
  }
  if (js->arena != NULL)
    munmap(js->arena, ARENA_SIZE);
  free(js->sthot);
  free(js);
  G(L)->jit = NULL;
  if (luaJ_loopsf != NULL) { fclose(luaJ_loopsf); luaJ_loopsf = NULL; }
}


void luaJ_initproto (lua_State *L, Proto *p) {
  JitState *js = G(L)->jit;
  p->jit = NULL;
  p->jit_entry = NULL;
  p->jithot = (js != NULL && js->on) ? js->threshold : JIT_HOT_NEVER;
}

/* }====================================================== */


/*
** {======================================================
** Arena: one reservation near the executable's text (so that rel32
** calls reach the helpers), code half RX and data half RW.  W^X: the
** pages of a new function are made RW only while it is written.
** =======================================================
*/

static unsigned char *mapnear (const void *anchor) {
  int flags = MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE;
  uintptr_t a = (uintptr_t)anchor & ~(((uintptr_t)2 << 20) - 1);
  uintptr_t step = (uintptr_t)64 << 20;
  uintptr_t d;
  for (d = step; d < ((uintptr_t)1 << 30); d += step) {  /* within 1 GB */
    int dir;
    for (dir = 0; dir < 2; dir++) {  /* below first: brk grows above */
      uintptr_t h;
      void *p;
      if (dir == 0) {
        if (a < d + ARENA_SIZE) continue;
        h = a - d - ARENA_SIZE;
      }
      else h = a + d;
      p = mmap((void *)h, ARENA_SIZE, PROT_READ | PROT_WRITE,
               flags | MAP_FIXED_NOREPLACE, -1, 0);
      if (p == (void *)h) return (unsigned char *)p;
      if (p != MAP_FAILED) munmap(p, ARENA_SIZE);  /* flag ignored */
    }
  }
  return NULL;
}


/* distance check for rel32 from anywhere in the arena to 'p' */
static int reachable (JitState *js, const void *p) {
  int64_t d1 = (int64_t)((uintptr_t)p - (uintptr_t)js->arena);
  int64_t d2 = (int64_t)((uintptr_t)p - (uintptr_t)(js->arena + ARENA_SIZE));
  int64_t lim = JIT_ARCH_NEAR_RANGE - ((int64_t)1 << 20);
  return (d1 > -lim && d1 < lim && d2 > -lim && d2 < lim);
}


#define JIT_HADDR(n)	extern char jit_hsym_##n[] __asm__(#n);
JIT_HELPER_LIST(JIT_HADDR)
#define JIT_HENTRY(n)	(void *)jit_hsym_##n,
static void *const jit_helper_addr[JIT_NHELPERS + 1] = {
  JIT_HELPER_LIST(JIT_HENTRY) NULL
};


static int arenainit (JitState *js) {
  const JitStencilSet *set = js->set;
  size_t off;
  int i;
  js->arenatried = 1;
  js->arena = mapnear((const void *)&luaV_execute);
  if (js->arena == NULL)
    return 0;
  /* probe W^X transitions on the code half */
  if (mprotect(js->arena, ARENA_CODE, PROT_READ | PROT_EXEC) != 0 ||
      mprotect(js->arena, ARENA_PAGE, PROT_READ | PROT_WRITE) != 0) {
    munmap(js->arena, ARENA_SIZE);
    js->arena = NULL;
    return 0;
  }
  /* first code page: rodata blob and veneers for far helpers */
  memcpy(js->arena, set->rodata, set->rodata_size);
  js->rodata = js->arena;
  off = (set->rodata_size + 15) & ~(size_t)15;
  for (i = 0; i < JIT_NHELPERS; i++) {
    void *h = jit_helper_addr[i];
    if (reachable(js, h))
      js->helpers[i] = h;
    else {  /* e.g. a libc function: go through a veneer */
      if (off + JIT_ARCH_VENEER_SIZE > ARENA_PAGE) {
        munmap(js->arena, ARENA_SIZE);
        js->arena = NULL;
        return 0;
      }
      jit_arch_veneer(js->arena + off, h);
      js->helpers[i] = js->arena + off;
      off += 16;
    }
  }
  if (js->stats && reachable(js, (void *)t2enter_timed))
    js->helpers[JIT_HELPER_luaJ_h_t2enter] = (void *)t2enter_timed;
  jit_arch_flush(js->arena, off);
  if (mprotect(js->arena, ARENA_PAGE, PROT_READ | PROT_EXEC) != 0) {
    munmap(js->arena, ARENA_SIZE);
    js->arena = NULL;
    return 0;
  }
  js->code.base = js->code.used = ARENA_PAGE;
  js->code.limit = ARENA_CODE;
  js->data.base = js->data.used = ARENA_CODE;
  js->data.limit = ARENA_SIZE;
  return 1;
}


/* allocate 'size' bytes (rounded up to CODE_ALIGN, as heapfree does);
   returns the arena offset, or 0 when the half is exhausted */
static uint32_t heapalloc (Heap *h, size_t size) {
  size_t c;
  size = alignup(size);
  c = size / CODE_ALIGN;
  FreeBlock *b;
  uint32_t off;
  if (c < NCLASSES && (b = h->cls[c]) != NULL) {
    h->cls[c] = b->next;
    off = b->off;
    free(b);
    return off;
  }
  if (c >= NCLASSES) {
    FreeBlock **pb;
    for (pb = &h->big; (b = *pb) != NULL; pb = &b->next) {
      if (b->size == size) {
        *pb = b->next;
        off = b->off;
        free(b);
        return off;
      }
    }
  }
  if (h->used + size > h->limit)
    return 0;
  off = (uint32_t)h->used;
  h->used += size;
  return off;
}


static void heapfree (Heap *h, uint32_t off, size_t size) {
  size_t c;
  FreeBlock *b = (FreeBlock *)malloc(sizeof(FreeBlock));
  size = alignup(size);
  c = size / CODE_ALIGN;
  if (b == NULL) return;  /* leak the block */
  b->off = off;
  b->size = (uint32_t)size;
  if (c < NCLASSES) { b->next = h->cls[c]; h->cls[c] = b; }
  else { b->next = h->big; h->big = b; }
}


static int setprot (JitState *js, uint32_t off, size_t size, int prot) {
  uintptr_t s = (uintptr_t)(js->arena + off) & ~(uintptr_t)(ARENA_PAGE - 1);
  uintptr_t e = (uintptr_t)(js->arena + off + size + ARENA_PAGE - 1) &
                ~(uintptr_t)(ARENA_PAGE - 1);
  return mprotect((void *)s, e - s, prot) == 0;
}

/* }====================================================== */


/*
** {======================================================
** Compile driver
** =======================================================
*/

/* opcode classes the emitter special-cases */
#define isarith(op)	((op) >= OP_ADDI && (op) <= OP_SHR)  /* + MMBIN* */
#define ismmbin(op)	((op) >= OP_MMBIN && (op) <= OP_MMBINK)
#define iscmp(op)	((op) >= OP_EQ && (op) <= OP_TESTSET)  /* + JMP */
#define usesextra(i)	(GET_OPCODE(i) == OP_LOADKX || \
	GET_OPCODE(i) == OP_NEWTABLE || \
	(GET_OPCODE(i) == OP_SETLIST && GETARG_k(i)))

/* per-pc flags (JitPcInfo.flags) */
#define PF_CONSUMED	1	/* fused into pc-1: out-of-line standalone */
#define PF_DEAD		2	/* EXTRAARG: never entered */
#define PF_EXTRA	4	/* instruction uses the next EXTRAARG */

/* code references (what a code hole points to) */
enum { R_PC, R_XSTUB, R_XCSTUB, R_POST, R_NEXT, R_PROBE, R_ENTRY, R_FWD };

/* items of the code stream */
enum { I_ENTRY, I_COUNT, I_MAIN, I_POST, I_OOL, I_XSTUB, I_XCSTUB, I_FWD };

typedef struct Item {
  int st;      /* stencil */
  int pc;      /* instruction whose operands value the holes */
  int role;    /* I_* */
  uint32_t off, size;
  uint32_t coff;  /* offset of the stencil's cold part */
  uint32_t soff;  /* LUA_JIT_STATS=2: offset of its count stubs */
} Item;

typedef struct Comp {
  JitCtx J;
  JitState *js;
  Item *items;
  int nitems, maxitems;
  int *first;    /* [n] item index of pcmap[pc] */
  int *postit;   /* [n] item index of POST of pc, or -1 */
  int *xstub;    /* [n] item index of exit stub before pc, or -1 */
  int *xcstub;   /* [n] item index of J_CONT exit stub before pc, or -1 */
  int *fwd;      /* [2n] item index of the forwarded consumer variant
                    that FWDI (fwd[pc]) / FWDF (fwd[n+pc]) of the
                    producer at pc go to, or -1 (then: CONT) */
  int *probe;    /* [n] item index of the t2_probe of a back-edge pc, or
                    -1 (NULL: no tier-2 candidates) */
  size_t ksize;  /* bytes of the constant pool in the data block */
} Comp;


static int additem (Comp *C, int st, int pc, int role) {
  if (C->nitems >= C->maxitems)
    return -1;
  C->items[C->nitems].st = st;
  C->items[C->nitems].pc = pc;
  C->items[C->nitems].role = role;
  return C->nitems++;
}


typedef int (*Selector) (JitCtx *J, int pc);

static Selector familyof (OpCode op) {
  switch (op) {
    case OP_CALL: case OP_TAILCALL: case OP_RETURN: case OP_RETURN0:
    case OP_RETURN1: case OP_VARARGPREP: case OP_VARARG: case OP_GETVARG:
      return luaJ_select_call;
    case OP_MOVE: case OP_LOADI: case OP_LOADF: case OP_LOADK:
    case OP_LOADKX: case OP_LOADFALSE: case OP_LFALSESKIP:
    case OP_LOADTRUE: case OP_LOADNIL: case OP_GETUPVAL: case OP_SETUPVAL:
    case OP_CLOSURE: case OP_CLOSE: case OP_TBC: case OP_NOT:
    case OP_ERRNNIL: case OP_CONCAT:
      return luaJ_select_load;
    case OP_GETTABUP: case OP_GETTABLE: case OP_GETI: case OP_GETFIELD:
    case OP_SETTABUP: case OP_SETTABLE: case OP_SETI: case OP_SETFIELD:
    case OP_NEWTABLE: case OP_SELF: case OP_LEN: case OP_SETLIST:
      return luaJ_select_table;
    case OP_FORLOOP: case OP_FORPREP: case OP_TFORPREP: case OP_TFORCALL:
    case OP_TFORLOOP:
      return luaJ_select_loop;
    default:
      if (iscmp(op)) return luaJ_select_cmp;
      /* core (JMP, EXTRAARG) and the arithmetic family (no variants) */
      return NULL;
  }
}


/* selection order: family selector, 'jit_st_<OPNAME>', exit stub */
static int selectst (Comp *C, int pc) {
  Instruction i = C->J.code[pc];
  OpCode op = GET_OPCODE(i);
  Selector sel = familyof(op);
  int st = JIT_ST_NONE;
  if (sel != NULL)
    st = sel(&C->J, pc);
  else if (op == OP_JMP) {
    int sj = getarg(i, POS_sJ, SIZE_sJ) - OFFSET_sJ;
    st = (sj < 0) ? JIT_ST_JMP__back : JIT_ST_JMP;
  }
  if (st == JIT_ST_NONE)
    st = jit_default[op];
  if (st == JIT_ST_NONE)
    st = JIT_ST_exit;
  return st;
}


/* structural validation (invariant I20) */
static int validate (const Proto *p) {
  int pc, n = p->sizecode;
  for (pc = 0; pc < n; pc++) {
    Instruction i = p->code[pc];
    OpCode op = GET_OPCODE(i);
    OpCode next = (pc + 1 < n) ? GET_OPCODE(p->code[pc + 1]) : NUM_OPCODES;
    if (isarith(op) && !ismmbin(next)) return 0;
    if (iscmp(op) && next != OP_JMP) return 0;
    if (usesextra(i) && next != OP_EXTRAARG) return 0;
    if (op == OP_TFORPREP) {
      int t = pc + 1 + getarg(i, POS_Bx, SIZE_Bx);
      if (t + 1 >= n || GET_OPCODE(p->code[t]) != OP_TFORCALL ||
          GET_OPCODE(p->code[t + 1]) != OP_TFORLOOP)
        return 0;
    }
  }
  return 1;
}


/* branch target of the instruction at 'pc' (-1 if none) */
static int branchtarget (const Proto *p, int pc) {
  Instruction i = p->code[pc];
  int bx = getarg(i, POS_Bx, SIZE_Bx);
  switch (GET_OPCODE(i)) {
    case OP_JMP: return pc + 1 + getarg(i, POS_sJ, SIZE_sJ) - OFFSET_sJ;
    case OP_FORPREP: return pc + bx + 2;
    case OP_FORLOOP: case OP_TFORLOOP: return pc + 1 - bx;
    case OP_TFORPREP: return pc + 1 + bx;
    default:
      if (isarith(GET_OPCODE(i))) return pc + 1;  /* MMBIN: slow path */
      if (iscmp(GET_OPCODE(i)))  /* the consumed JMP's target */
        return pc + 2 + getarg(p->code[pc + 1], POS_sJ, SIZE_sJ) - OFFSET_sJ;
      return -1;
  }
}


/* reference of code hole 'h' of item 'it' as (kind, pc) */
static int coderef (Comp *C, const Item *it, int h, int *rpc) {
  const Proto *p = C->J.p;
  int pc = it->pc, n = p->sizecode;
  int kind = R_PC, t;
  Instruction i = p->code[pc];
  int ext = (C->J.pcinfo[pc].flags & PF_EXTRA) ? 1 : 0;
  if (it->role == I_COUNT && (h == JIT_HOLE_CONT || h == JIT_HOLE_FWDI ||
                              h == JIT_HOLE_FWDF)) {  /* (FWD: count__fw) */
    *rpc = 0;
    return R_NEXT;
  }
  if (it->role == I_ENTRY && C->probe != NULL && C->probe[n - 1] >= 0) {
    *rpc = n - 1;  /* the whole function is a tier-2 candidate */
    return R_PROBE;
  }
  if (it->role == I_ENTRY ||  /* prologue: falls into pc 0 */
      (it->st == JIT_ST_t2_probe && pc == n - 1)) {
    *rpc = 0;
    return R_PC;
  }
  if (it->role == I_XCSTUB) {  /* exit__cont with hooks: the code of pc */
    *rpc = pc;
    return R_PC;
  }
  if (it->role == I_MAIN && C->probe != NULL && C->probe[pc] >= 0 &&
      h == JIT_HOLE_TARGET) {
    *rpc = pc;  /* tier-2 candidate back-edge */
    return R_PROBE;
  }
  switch (h) {
    case JIT_HOLE_CONT:
      t = (isarith(GET_OPCODE(i)) ? pc + 2 : pc + 1 + ext);
      break;
    case JIT_HOLE_SKIP: t = pc + 2 + ext; break;
    case JIT_HOLE_TARGET:
      t = branchtarget(p, pc);
      if (t < 0) { kind = R_XSTUB; t = pc; }
      break;
    case JIT_HOLE_X0: kind = R_XSTUB; t = pc; break;
    case JIT_HOLE_X1: kind = R_XSTUB; t = pc + 1; break;
    case JIT_HOLE_X2: kind = R_XSTUB; t = pc + 2; break;
    case JIT_HOLE_XT:
      kind = R_XSTUB; t = branchtarget(p, pc);
      if (t < 0) t = pc;
      break;
    case JIT_HOLE_POST: kind = R_POST; t = pc; break;
    case JIT_HOLE_ENTRY: kind = R_ENTRY; t = 0; break;
    case JIT_HOLE_FWDI: case JIT_HOLE_FWDF: {
      int f = pc + (h == JIT_HOLE_FWDF ? n : 0);
      if (C->fwd[f] >= 0) { *rpc = f; return R_FWD; }
      t = pc + 2;  /* no forwarded variant: the consumer reads the slot */
      break;
    }
    default: kind = R_XSTUB; t = pc; break;
  }
  if (t < 0 || t >= n) {  /* never executed (e.g. after the last RETURN) */
    kind = R_XSTUB;
    t = pc;
  }
  else if (kind == R_PC && C->js->stress &&
           it->role != I_XSTUB && it->role != I_XCSTUB)
    kind = R_XCSTUB;  /* LUA_JIT_STRESS=exit: return to the driver */
  *rpc = t;
  return kind;
}


/* item index a reference resolves to */
static int resolve (Comp *C, int itidx, int kind, int t) {
  switch (kind) {
    case R_PC: return C->first[t];
    case R_XSTUB: return C->xstub[t];
    case R_XCSTUB: return C->xcstub[t];
    case R_POST: return C->postit[t] >= 0 ? C->postit[t] : C->xstub[t];
    case R_PROBE: return C->probe[t];
    case R_ENTRY: return 0;  /* the prologue is the first item */
    case R_FWD: return C->fwd[t];
    default: return itidx + 1;  /* R_NEXT */
  }
}


/* make sure every stub some item refers to exists */
static int needstubs (Comp *C, int from, int to) {
  const JitStencil *S = C->js->set->st;
  int it;
  for (it = from; it < to; it++) {
    const JitStencil *s = &S[C->items[it].st];
    int r;
    for (r = 0; r < s->nrel; r++) {
      const JitReloc *R = &s->rel[r];
      int kind, t;
      if (R->target != JIT_T_HOLE || jit_hole_class[R->id] != JIT_HC_CODE)
        continue;
      kind = coderef(C, &C->items[it], R->id, &t);
      if (kind == R_XSTUB || kind == R_POST) {
        if (kind == R_POST && C->postit[t] >= 0) continue;
        if (C->xstub[t] < 0) {
          C->xstub[t] = additem(C, JIT_ST_exit, t, I_XSTUB);
          if (C->xstub[t] < 0) return 0;
        }
      }
      else if (kind == R_XCSTUB && C->xcstub[t] < 0) {
        C->xcstub[t] = additem(C, JIT_ST_exit__cont, t, I_XCSTUB);
        if (C->xcstub[t] < 0) return 0;
      }
    }
  }
  return 1;
}


static TValue *kslot (JitProto *jp, const Proto *p, int idx) {
  if (idx < 0 || idx >= p->sizek) idx = p->sizek;  /* dummy */
  return (TValue *)jp->data + idx;
}

static int64_t kint32 (const Proto *p, int idx) {
  if (idx < p->sizek && ttisinteger(&p->k[idx])) {
    lua_Integer v = ivalue(&p->k[idx]);
    if (v >= INT32_MIN && v <= INT32_MAX) return (int64_t)v;
  }
  return 0;
}

static int64_t khash (const Proto *p, int idx) {
  if (idx < p->sizek && ttisshrstring(&p->k[idx]))
    return (int32_t)tsvalue(&p->k[idx])->hash;
  return 0;
}


LUAJ_FUNC lua_CFunction luaJ_intr_cfn (int st);  /* ljit_r_intr.c */

/* value of value/data hole 'h' for the instruction at 'pc' */
static uint64_t holevalue (Comp *C, JitProto *jp, int pc, int h) {
  const Proto *p = C->J.p;
  Instruction i = p->code[pc];
  int n = p->sizecode;
  int ivabc = (getOpMode(GET_OPCODE(i)) == ivABC);
  int b = ivabc ? getarg(i, POS_vB, SIZE_vB) : getarg(i, POS_B, SIZE_B);
  int c = ivabc ? getarg(i, POS_vC, SIZE_vC) : getarg(i, POS_C, SIZE_C);
  int bx = getarg(i, POS_Bx, SIZE_Bx);
  int ax = (pc + 1 < n) ? getarg(p->code[pc + 1], POS_Ax, SIZE_Ax) : 0;
  int ext = (C->J.pcinfo[pc].flags & PF_EXTRA) ? 1 : 0;
  switch (h) {
    case JIT_HOLE_RA: return (uint64_t)GETARG_A(i) * sizeof(StackValue);
    case JIT_HOLE_RB: return (uint64_t)b * sizeof(StackValue);
    case JIT_HOLE_RC: return (uint64_t)c * sizeof(StackValue);
    case JIT_HOLE_A: return (uint64_t)GETARG_A(i);
    case JIT_HOLE_B: return (uint64_t)b;
    case JIT_HOLE_C: return (uint64_t)c;
    case JIT_HOLE_BX: return (uint64_t)bx;
    case JIT_HOLE_AX: return (uint64_t)ax;
    case JIT_HOLE_K: return (uint64_t)getarg(i, POS_k, 1);
    case JIT_HOLE_NRES: return (uint64_t)c;
    case JIT_HOLE_CALLST: return (uint64_t)c;
    case JIT_HOLE_NPARAMS: return (uint64_t)p->numparams * sizeof(StackValue);
    case JIT_HOLE_FSIZE: return (uint64_t)p->maxstacksize * sizeof(StackValue);
    case JIT_HOLE_UVB:
      return (uint64_t)(offsetof(LClosure, upvals) + (size_t)b * sizeof(UpVal *));
    case JIT_HOLE_SB: return (uint64_t)(int64_t)sC2int(getarg(i, POS_B, SIZE_B));
    case JIT_HOLE_SC: return (uint64_t)(int64_t)sC2int(getarg(i, POS_C, SIZE_C));
    case JIT_HOLE_SBX: return (uint64_t)(int64_t)(bx - OFFSET_sBx);
    case JIT_HOLE_KB_I: return (uint64_t)kint32(p, b);
    case JIT_HOLE_KB_HASH: return (uint64_t)khash(p, b);
    case JIT_HOLE_KC_HASH: return (uint64_t)khash(p, c);
    case JIT_HOLE_PC0: return (uint64_t)(uintptr_t)(p->code + pc);
    case JIT_HOLE_PC1: return (uint64_t)(uintptr_t)(p->code + pc + 1 + ext);
    case JIT_HOLE_KB: return (uint64_t)(uintptr_t)kslot(jp, p, b);
    case JIT_HOLE_KC: return (uint64_t)(uintptr_t)kslot(jp, p, c);
    case JIT_HOLE_KBX: return (uint64_t)(uintptr_t)kslot(jp, p, bx);
    case JIT_HOLE_KAX: return (uint64_t)(uintptr_t)kslot(jp, p, ax);
    case JIT_HOLE_T2REF: return luaJ_t2_ref(C->J.t2, pc);
    case JIT_HOLE_MUT: return luaJ_muthole;
    case JIT_HOLE_CFN:
      return (uint64_t)(uintptr_t)luaJ_intr_cfn(C->J.pcinfo[pc].st);
    case JIT_HOLE_NCACHE:
      return (uint64_t)(uintptr_t)(jp->data + C->ksize) +
             (uint64_t)pc * JIT_NCACHE_N * sizeof(uint32_t);
    case JIT_HOLE_NEXEC:
      return (uint64_t)(uintptr_t)(jp->nexec ? jp->nexec + pc
                                   : (uint32_t *)kslot(jp, p, -1));
    default: lua_assert(0); return 0;
  }
}


/* the stencil of item 'it' ends in a jump to the next item? */
static int strippable (Comp *C, int it) {
  const JitStencil *s = &C->js->set->st[C->items[it].st];
  int kind, t;
  if (s->tail_hole < 0 || it + 1 >= C->nitems)
    return 0;
  if (C->probe != NULL && C->probe[C->items[it].pc] >= 0 &&
      C->items[it].role == I_MAIN)
    return 0;  /* (its TARGET jumps are patched later: keep them all) */
  kind = coderef(C, &C->items[it], s->tail_hole, &t);
  return resolve(C, it, kind, t) == it + 1;
}


/*
** LUA_JIT_STATS=2: is 'R' a jump from the hot part of 's' into its cold
** part?  Each one goes through a count stub (after the cold parts) that
** counts entries into the cold part per item.
*/
static int iscoldentry (JitState *js, const JitStencil *s,
                        const JitReloc *R) {
  return js->stats >= 2 && R->target == JIT_T_LOCAL &&
         R->kind == JIT_R_PC32 && R->offset < s->size &&
         (uint32_t)R->addend >= s->size;
}


static int patchitem (Comp *C, JitProto *jp, int it) {
  JitState *js = C->js;
  Item *item = &C->items[it];
  const JitStencil *s = &js->set->st[item->st];
  unsigned char *code = jp->code + item->off;
  unsigned char *cold = jp->code + item->coff - s->size;  /* image-based */
  int r;
  memcpy(code, s->code, item->size);
  if (s->csize) memcpy(cold + s->size, s->code + s->size, s->csize);
  for (r = 0; r < s->nrel; r++) {
    const JitReloc *R = &s->rel[r];
    unsigned char *P = (R->offset < s->size ? code : cold) + R->offset;
    uint64_t v;
    if (R->offset >= item->size && R->offset < s->size)
      continue;  /* in the stripped tail jump */
    switch (R->target) {
      case JIT_T_LOCAL:
        v = (uint64_t)(uintptr_t)(((uint32_t)R->addend < s->size ? code : cold)
                                  + R->addend);
        if (iscoldentry(js, s, R)) {  /* through a count stub */
          unsigned char *stub = jp->code + item->soff;
          item->soff += JIT_ARCH_COUNTSTUB_SIZE;
          if (!jit_arch_countstub(stub, jp->ncold + it, (void *)(uintptr_t)v))
            return 0;
          v = (uint64_t)(uintptr_t)stub;
        }
        if (!jit_arch_patch(P, R->kind, v + (uint64_t)(int64_t)R->id))
          return 0;
        continue;
      case JIT_T_HOLE:
        if (jit_hole_class[R->id] == JIT_HC_CODE) {
          int t, kind = coderef(C, item, R->id, &t);
          int ti = resolve(C, it, kind, t);
          lua_assert(ti >= 0 && ti < C->nitems);
          v = (uint64_t)(uintptr_t)(jp->code + C->items[ti].off);
        }
        else
          v = holevalue(C, jp, item->pc, R->id);
        break;
      case JIT_T_HELPER: v = (uint64_t)(uintptr_t)js->helpers[R->id]; break;
      case JIT_T_SELF: v = (uint64_t)(uintptr_t)code; break;
      case JIT_T_RODATA: v = (uint64_t)(uintptr_t)js->rodata; break;
      default: return 0;
    }
    v += (uint64_t)(int64_t)R->addend;
    if (!jit_arch_patch(P, R->kind, v))
      return 0;
  }
  return 1;
}


/*
** LUA_JIT_DUMP=dir: write the code of each compiled prototype to
** 'dir/<pid>-<n>.bin' and its item list (offset, size, pc, stencil) to
** 'dir/<pid>-<n>.txt' (look: objdump -D -b binary -mi386:x86-64 <n>.bin),
** with the addresses testes-jit/dumpcheck.lua needs to check every
** branch: code, data block, arena (rodata and veneer page), helpers.
** 'n' counts across all states of the process.
*/
static unsigned long ljit_dumpseq = 0;

static void dumpcode (Comp *C, JitProto *jp, size_t codesize) {
  JitState *js = C->js;
  const Proto *p = C->J.p;
  char name[512];
  FILE *f;
  int it;
  unsigned long seq = ljit_dumpseq++;
  snprintf(name, sizeof(name), "%s/%ld-%lu.bin", js->dump, (long)getpid(), seq);
  if ((f = fopen(name, "wb")) == NULL) return;
  fwrite(jp->code, 1, codesize, f);
  fclose(f);
  snprintf(name, sizeof(name), "%s/%ld-%lu.txt", js->dump, (long)getpid(), seq);
  if ((f = fopen(name, "w")) == NULL) return;
  fprintf(f, "%s:%d code %p size %lu data %p size %lu arena %p page %lu\n",
          p->source ? getstr(p->source) : "?", p->linedefined,
          (void *)jp->code, (unsigned long)codesize, (void *)jp->data,
          (unsigned long)jp->datasize, (void *)js->arena,
          (unsigned long)ARENA_PAGE);
  for (it = 0; it < JIT_NHELPERS; it++)
    fprintf(f, "helper %p %p\n", js->helpers[it], jit_helper_addr[it]);
  for (it = 0; it < C->nitems; it++) {
    const Item *item = &C->items[it];
    const JitStencil *s = &js->set->st[item->st];
    fprintf(f, "%6x %4u cold %6x %4u  pc %3d %-8s %s\n", item->off,
            item->size, item->coff, s->csize, item->pc,
            opnames[GET_OPCODE(p->code[item->pc])],
            jit_stname(item->st));
  }
  for (it = 0; it < p->sizecode; it++)
    fprintf(f, "pcmap %d %x\n", it, (unsigned)jp->pcmap[it]);
  fclose(f);
}


/*
** Tier-2 probes: the back-edge of each region candidate keeps its tier-1
** stencil, but its TARGET holes resolve to an out-of-line t2_probe item
** of the same pc (whose own TARGET is the loop head), which enters (or
** compiles) the region; when tier 2 gives the loop up, luaJ_t2_unprobe
** patches those holes to the loop head.
*/
static int t2probes (Comp *C) {
  JitT2Proto *tp = (JitT2Proto *)C->J.t2;
  int n = C->J.sizecode, i, pc;
  C->probe = (int *)malloc(sizeof(int) * (size_t)n);
  if (C->probe == NULL) return 0;
  for (pc = 0; pc < n; pc++) C->probe[pc] = -1;
  for (i = 0; i < tp->n; i++) {
    int e = tp->r[i].end;
    if (C->first[e] < 0 || C->J.pcinfo[e].st == JIT_ST_exit) continue;
    C->probe[e] = additem(C, JIT_ST_t2_probe, e, I_OOL);
    if (C->probe[e] < 0) return 0;
  }
  return 1;
}

/* (after pass 2) where the probed items are, for luaJ_t2_unprobe */
static void t2probed (Comp *C, JitProto *jp) {
  JitT2Proto *tp = (JitT2Proto *)C->J.t2;
  const JitStencil *S = C->js->set->st;
  int it, i;
  for (it = 0; it < C->nitems; it++) {
    const Item *item = &C->items[it];
    int pc = item->pc, t, kind;
    JitT2Probe *pr;
    if (item->role == I_ENTRY) pc = C->J.sizecode - 1;
    else if (item->role != I_MAIN || pc == C->J.sizecode - 1) continue;
    if (C->probe[pc] < 0) continue;
    for (i = 0; i < tp->n; i++)
      if (tp->r[i].end == pc) break;
    if (i == tp->n) continue;
    pr = &tp->r[i].probe;
    kind = coderef(C, &C->items[C->probe[pc]], JIT_HOLE_TARGET, &t);
    pr->to = jp->code + C->items[resolve(C, C->probe[pc], kind, t)].off;
    pr->code = jp->code + item->off;
    pr->cold = jp->code + item->coff - S[item->st].size;
    pr->size = item->size;
    pr->st = item->st;
    pr->hole = (item->role == I_ENTRY) ? JIT_HOLE_CONT : JIT_HOLE_TARGET;
  }
}


static void freejp (JitState *js, JitProto *jp) {
  if (jp->codesize) heapfree(&js->code, jp->codeoff, jp->codesize);
  if (jp->datasize) heapfree(&js->data, jp->dataoff, jp->datasize);
  luaJ_t2_free(js, jp->t2);
  free(jp->pcmap);
  free(jp->itst);
  free(jp->postmap);
  free(jp);
}


/*
** {======================================================
** Result forwarding (switch -DJIT_ABL_NOFWD; stencils: '__fw' in
** ljit_s_arith.c and ljit_s_cmp.c, holes FWDI/FWDF in ljit_stencil.h)
**
** A producer P at pc (arithmetic, fast paths with a known result type)
** whose fall-through successor is the consumer Q at pc+2 (after P's
** MMBIN) reading R[A of P] gets the variant '<P>__fw': it stores R[A]
** as always, then continues with the raw value in a register through
** FWDI (int) / FWDF (float).  Soundness:
**  - the forwarded consumer variant is an extra item (role I_FWD) laid
**    out after P's main item; it is never in the pcmap, never a branch
**    target, never a stub: only P's FWDI/FWDF holes reach it.  Every
**    other way into pc+2 (jumps, returns, OSR, exits, resumption, the
**    slow paths of P) goes to Q's regular stencil, which reads the slot.
**    So no rule about jump targets is needed: a jump into pc+2 cannot
**    reach the variant.
**  - P's FWDI/FWDF paths are the int/int and float/float fast paths, so
**    the type is known statically; the value passed is the value just
**    stored, and nothing runs between the store and Q.  The slot holds
**    the same value, so every non-fast path of Q reads the slots.
**  - a missing variant (or a type the consumer does not take) resolves
**    to CONT, i.e. Q's regular stencil (the extra argument is ignored).
**  - LUA_JIT_STRESS=exit: P->Q through FWDI/FWDF is one step (no exit
**    in between; the slot is stored, so an exit there would only skip
**    the variant); Q's own continuations exit as every instruction's
**    do, and Q's slow paths exit to the interpreter at pc+2 with the
**    slot already stored, as from the regular stencil.
**  - LUA_JIT_STATS: a 'count__fw<t>' item before each variant counts Q.
** Selection goes through the tables below (JIT_ST_ constants, so that
** stencilrefs.lua sees every variant).  Emitter decisions with a
** mutation point: 'fwd.ptype' (FWDI goes to the int variant, FWDF to
** the float one), 'fwd.pos' (operand position of the forwarded value),
** 'fwd.reads' (Q reads R[A of P] at that position).  P's successor is
** pc+2 by construction (an arithmetic CONT, coderef), not a decision.
** =======================================================
*/
#if !defined(JIT_ABL_NOFWD)

enum { FP_A, FP_B, FP_C, FP_BC };  /* forwarded operand position(s) */

/* producers: default stencil -> forwarding variant */
static const short fwdprod[][2] = {
  { JIT_ST_ADD, JIT_ST_ADD__fw }, { JIT_ST_SUB, JIT_ST_SUB__fw },
  { JIT_ST_MUL, JIT_ST_MUL__fw }, { JIT_ST_DIV, JIT_ST_DIV__fw },
  { JIT_ST_ADDK, JIT_ST_ADDK__fw }, { JIT_ST_SUBK, JIT_ST_SUBK__fw },
  { JIT_ST_MULK, JIT_ST_MULK__fw }, { JIT_ST_DIVK, JIT_ST_DIVK__fw },
  { JIT_ST_ADDI, JIT_ST_ADDI__fw }
};

/* consumers: (selected stencil, position) -> int / float variant */
typedef struct FwdCons { short st, pos, vi, vf; } FwdCons;
#define FWC_ARITH(OP)  \
  { JIT_ST_##OP, FP_B, JIT_ST_##OP##__fwib, JIT_ST_##OP##__fwfb },  \
  { JIT_ST_##OP, FP_C, JIT_ST_##OP##__fwic, JIT_ST_##OP##__fwfc },  \
  { JIT_ST_##OP, FP_BC, JIT_ST_##OP##__fwibc, JIT_ST_##OP##__fwfbc },  \
  { JIT_ST_##OP##K, FP_B, JIT_ST_##OP##K__fwib, JIT_ST_##OP##K__fwfb },
#define FWC_ORD1(OP,K)  \
  { JIT_ST_##OP##__##K, FP_A, JIT_ST_##OP##__##K##__fwia,  \
    JIT_ST_##OP##__##K##__fwfa },  \
  { JIT_ST_##OP##__##K, FP_B, JIT_ST_##OP##__##K##__fwib,  \
    JIT_ST_##OP##__##K##__fwfb },
#define FWC_IMM1(OP,K)  \
  { JIT_ST_##OP##__##K, FP_A, JIT_ST_##OP##__##K##__fwia,  \
    JIT_ST_##OP##__##K##__fwfa },
#define FWC_K4(F,OP)	F(OP,k0) F(OP,k1) F(OP,k0b) F(OP,k1b)
static const FwdCons fwdcons[] = {
  FWC_ARITH(ADD) FWC_ARITH(SUB) FWC_ARITH(MUL) FWC_ARITH(DIV)
  { JIT_ST_ADDI, FP_B, JIT_ST_ADDI__fwib, JIT_ST_ADDI__fwfb },
  FWC_K4(FWC_ORD1, LT) FWC_K4(FWC_ORD1, LE)
  FWC_K4(FWC_IMM1, LTI) FWC_K4(FWC_IMM1, LEI)
  FWC_K4(FWC_IMM1, GTI) FWC_K4(FWC_IMM1, GEI)
};
#undef FWC_ARITH
#undef FWC_ORD1
#undef FWC_IMM1
#undef FWC_K4


/* position(s) of R[a] among the operands of consumer 'q' (-1: none) */
static int fwdpos (Instruction q, int a) {
  switch (GET_OPCODE(q)) {
    case OP_ADD: case OP_SUB: case OP_MUL: case OP_DIV: {
      int b = GETARG_B(q) == a, c = GETARG_C(q) == a;
      if (luaJ_mutated("fwd.reads")) b = 1;
      return (b && c) ? FP_BC : b ? FP_B : c ? FP_C : -1;
    }
    case OP_ADDK: case OP_SUBK: case OP_MULK: case OP_DIVK: case OP_ADDI:
      return (GETARG_B(q) == a || luaJ_mutated("fwd.reads")) ? FP_B : -1;
    case OP_LT: case OP_LE: {
      int qa = GETARG_A(q) == a, qb = GETARG_B(q) == a;
      if (luaJ_mutated("fwd.reads")) qa = !qb;
      return (qa && qb) ? -1 : qa ? FP_A : qb ? FP_B : -1;
    }
    case OP_LTI: case OP_LEI: case OP_GTI: case OP_GEI:
      return (GETARG_A(q) == a || luaJ_mutated("fwd.reads")) ? FP_A : -1;
    default: return -1;
  }
}

static void fwdselect (Comp *C) {
  const Proto *p = C->J.p;
  int n = p->sizecode, pc;
  for (pc = 0; pc + 2 < n; pc++) {
    int a = GETARG_A(p->code[pc]), cpc = pc + 2, cst = C->J.pcinfo[cpc].st;
    int pst = JIT_ST_NONE, pos, k;
    const FwdCons *fc = NULL;
    for (k = 0; k < (int)(sizeof(fwdprod) / sizeof(fwdprod[0])); k++)
      if (fwdprod[k][0] == C->J.pcinfo[pc].st) pst = fwdprod[k][1];
    if (pst == JIT_ST_NONE ||
        (C->J.pcinfo[cpc].flags & (PF_DEAD | PF_CONSUMED)))
      continue;
    pos = fwdpos(p->code[cpc], a);
    if (pos < 0) continue;
    if (luaJ_mutated("fwd.pos"))  /* b <-> c, a <-> b */
      pos = pos == FP_B ? (isarith(GET_OPCODE(p->code[cpc])) ? FP_C : FP_A)
          : pos == FP_C ? FP_B : pos == FP_A ? FP_B : pos;
    for (k = 0; k < (int)(sizeof(fwdcons) / sizeof(fwdcons[0])); k++)
      if (fwdcons[k].st == cst && fwdcons[k].pos == pos) fc = &fwdcons[k];
    if (fc == NULL) continue;
    C->J.pcinfo[pc].st = pst;
    /* stencil numbers until the layout adds the items */
    C->fwd[pc] = luaJ_mutated("fwd.ptype") ? fc->vf : fc->vi;
    C->fwd[n + pc] = luaJ_mutated("fwd.ptype") ? fc->vi : fc->vf;
  }
}

/* lay out the forwarded consumers of producer 'pc' (after its items);
   fwdselect left stencil numbers in C->fwd, replaced by item indices */
static int addfwd (Comp *C, int pc) {
  int n = C->J.p->sizecode, t;
  for (t = 0; t < 2; t++) {
    int f = pc + t * n, st = C->fwd[f], it = -1;
    if (st < 0) continue;
    if (C->js->stats)  /* counts Q, passes the value on (I_COUNT, R_NEXT) */
      it = additem(C, t == 0 ? JIT_ST_count__fwi : JIT_ST_count__fwf,
                   pc + 2, I_COUNT);
    C->fwd[f] = additem(C, st, pc + 2, I_FWD);
    if (C->fwd[f] < 0) return 0;
    if (it >= 0) C->fwd[f] = it;
  }
  return 1;
}

#else
#define fwdselect(C)	((void)(C))
#define addfwd(C,pc)	1
#endif
/* }====================================================== */


static int compile (lua_State *L, JitState *js, Proto *p) {
  int n = p->sizecode;
  int pc, it, entryit, ok = 0;
  size_t codesize, hotend, coldend, datasize, ksize;
  JitProto *jp = NULL;
  Comp C;
  memset(&C, 0, sizeof(C));
  if (n <= 0 || !validate(p))
    return 0;
  C.js = js;
  C.J.L = L; C.J.p = p; C.J.code = p->code; C.J.sizecode = n;
  C.J.js = js;
  C.maxitems = 9 * n + 4;  /* (+ tier-2 probes) */
  C.J.pcinfo = (JitPcInfo *)calloc((size_t)n, sizeof(JitPcInfo));
  C.items = (Item *)calloc((size_t)C.maxitems, sizeof(Item));
  C.first = (int *)malloc(sizeof(int) * 6 * (size_t)n);
  jp = (JitProto *)calloc(1, sizeof(JitProto));
  if (!C.J.pcinfo || !C.items || !C.first || !jp) goto done;
  C.postit = C.first + n; C.xstub = C.first + 2 * n; C.xcstub = C.first + 3 * n;
  C.fwd = C.first + 4 * n;
  for (pc = 0; pc < 6 * n; pc++) C.first[pc] = -1;
  /* selection */
  for (pc = 0; pc < n; pc++) {
    C.J.pcinfo[pc].post = JIT_ST_NONE;
    if (usesextra(p->code[pc])) {
      C.J.pcinfo[pc].flags |= PF_EXTRA;
      C.J.pcinfo[pc + 1].flags |= PF_DEAD;
    }
  }
  for (pc = 0; pc < n; pc++) {
    OpCode op = GET_OPCODE(p->code[pc]);
    if (C.J.pcinfo[pc].flags & PF_DEAD) continue;
    C.J.pcinfo[pc].st = selectst(&C, pc);
    if ((isarith(op) || iscmp(op)) && C.J.pcinfo[pc].st != JIT_ST_exit)
      C.J.pcinfo[pc + 1].flags |= PF_CONSUMED;  /* MMBIN*, JMP */
  }
  fwdselect(&C);
  jp->t2 = C.J.t2 = luaJ_t2_select(&C.J);  /* tier-2 back-edges */
  /* layout: prologue, hot stream, out-of-line stream, stubs */
  entryit = additem(&C, JIT_ST_entry, 0, I_ENTRY);
  for (pc = 0; pc < n; pc++) {
    JitPcInfo *pi = &C.J.pcinfo[pc];
    if (pi->flags & (PF_DEAD | PF_CONSUMED)) continue;
    if (js->stats && pi->st != JIT_ST_exit)
      C.first[pc] = additem(&C, JIT_ST_count, pc, I_COUNT);
    it = additem(&C, pi->st, pc, I_MAIN);
    if (C.first[pc] < 0) C.first[pc] = it;
    if (pi->st == JIT_ST_exit) C.xstub[pc] = it;
    else js->nnative[GET_OPCODE(p->code[pc])]++;
    if (pi->post != JIT_ST_NONE)
      C.postit[pc] = additem(&C, pi->post, pc, I_POST);
    if (!addfwd(&C, pc)) goto done;
  }
  for (pc = 0; pc < n; pc++) {
    JitPcInfo *pi = &C.J.pcinfo[pc];
    if (!(pi->flags & PF_CONSUMED)) continue;
    if (js->stats && pi->st != JIT_ST_exit)
      C.first[pc] = additem(&C, JIT_ST_count, pc, I_COUNT);
    it = additem(&C, pi->st, pc, I_OOL);
    if (C.first[pc] < 0) C.first[pc] = it;
    if (pi->st == JIT_ST_exit) C.xstub[pc] = it;
    else js->nnative[GET_OPCODE(p->code[pc])]++;
  }
  if (C.J.t2 != NULL && !t2probes(&C)) goto done;
  if (C.nitems >= C.maxitems || !needstubs(&C, 0, C.nitems))
    goto done;
  for (pc = 0; pc < n; pc++) {  /* EXTRAARG: re-enter at its owner */
    if (C.J.pcinfo[pc].flags & PF_DEAD) C.first[pc] = C.first[pc - 1];
    lua_assert(C.first[pc] >= 0);
  }
  /* pass 1: sizes and offsets */
  codesize = 0;
  for (it = 0; it < C.nitems; it++) {
    const JitStencil *s = &js->set->st[C.items[it].st];
    C.items[it].off = (uint32_t)codesize;
    C.items[it].size = s->size - (strippable(&C, it) ? 5 : 0);
    codesize += C.items[it].size;
    if (C.items[it].role == I_COUNT)  /* stats only: not in the totals */
      js->countbytes += C.items[it].size;
  }
  hotend = codesize;
  codesize = alignup(codesize);  /* cold part on its own line (int3 pad) */
  for (it = 0; it < C.nitems; it++) {  /* cold parts after the hot code */
    C.items[it].coff = (uint32_t)codesize;
    codesize += js->set->st[C.items[it].st].csize;
  }
  coldend = codesize;
  if (js->stats >= 2) {  /* count stubs of the cold entries */
    for (it = 0; it < C.nitems; it++) {
      const JitStencil *s = &js->set->st[C.items[it].st];
      int r;
      C.items[it].soff = (uint32_t)codesize;
      for (r = 0; r < s->nrel; r++)
        if (iscoldentry(js, s, &s->rel[r]))
          codesize += JIT_ARCH_COUNTSTUB_SIZE;
    }
    coldend = codesize;
  }
  codesize = alignup(codesize);
  ksize = ((size_t)p->sizek + 1) * sizeof(TValue);
  C.ksize = ksize;  /* the NCACHE slots follow the constant pool */
  datasize = ksize + (size_t)n * JIT_NCACHE_N * sizeof(uint32_t) +
             (js->stats ? (size_t)n * sizeof(uint32_t) : 0) +
             (js->stats >= 2 ? (size_t)C.nitems * sizeof(uint32_t) : 0);
  datasize = alignup(datasize);
  if (codesize > UINT32_MAX / 2 || datasize > UINT32_MAX / 2) goto done;
  jp->pcmap = (uint32_t *)malloc(sizeof(uint32_t) * (size_t)n);
  if (jp->pcmap == NULL) goto done;
  jp->postmap = (uint32_t *)calloc((size_t)n, sizeof(uint32_t));
  if (jp->postmap == NULL) goto done;
  jp->codeoff = heapalloc(&js->code, codesize);
  if (jp->codeoff == 0) goto done;
  jp->codesize = (uint32_t)codesize;
  jp->dataoff = heapalloc(&js->data, datasize);
  if (jp->dataoff == 0) goto done;
  jp->datasize = (uint32_t)datasize;
  jp->code = js->arena + jp->codeoff;
  jp->data = js->arena + jp->dataoff;
  jp->sizecode = n;
  /* data block: constant pool (+ dummy), NCACHE slots, stats counters */
  if (p->sizek > 0)  /* p->k may be NULL */
    memcpy(jp->data, p->k, (size_t)p->sizek * sizeof(TValue));
  setnilvalue((TValue *)jp->data + p->sizek);
  memset(jp->data + ksize, 0, (size_t)n * JIT_NCACHE_N * sizeof(uint32_t));
  if (js->stats) {
    jp->nexec = (uint32_t *)(jp->data + ksize +
                             (size_t)n * JIT_NCACHE_N * sizeof(uint32_t));
    memset(jp->nexec, 0, (size_t)n * sizeof(uint32_t));
  }
  if (js->stats >= 2) {
    jp->ncold = jp->nexec + n;
    memset(jp->ncold, 0, (size_t)C.nitems * sizeof(uint32_t));
    jp->itst = (int *)malloc(2 * sizeof(int) * (size_t)C.nitems);
    if (jp->itst == NULL) goto done;
    jp->nitems = C.nitems;
    for (it = 0; it < C.nitems; it++) {
      int role = C.items[it].role;
      jp->itst[2 * it] = C.items[it].st;
      jp->itst[2 * it + 1] = (role == I_MAIN || role == I_OOL ||
                              role == I_POST) ? C.items[it].pc : -1;
    }
  }
  /* pass 2: copy and patch */
  if (!setprot(js, jp->codeoff, codesize, PROT_READ | PROT_WRITE))
    goto done;
  ok = 1;
  for (it = 0; it < C.nitems && ok; it++)
    ok = patchitem(&C, jp, it);
  if (ok) {  /* pad the gap before the cold parts and the tail with int3 */
    memset(jp->code + hotend, 0xcc, C.items[0].coff - hotend);
    memset(jp->code + coldend, 0xcc, codesize - coldend);
  }
  jit_arch_flush(jp->code, codesize);
  if (!setprot(js, jp->codeoff, codesize, PROT_READ | PROT_EXEC)) {
    js->on = 0;  /* cannot make code executable any more */
    ok = 0;
  }
  if (!ok) goto done;
  for (pc = 0; pc < n; pc++)
    jp->pcmap[pc] = C.items[C.first[pc]].off;
  for (it = 1; it < C.nitems; it++) {
    int q = C.items[it].pc;
    if (q >= 0 && q < n && C.J.pcinfo[q].post != JIT_ST_NONE &&
        C.items[it].st == C.J.pcinfo[q].post)
      jp->postmap[q] = C.items[it].off;
  }
  if (C.probe != NULL) t2probed(&C, jp);
  if (js->dump) dumpcode(&C, jp, coldend);
  if (luaJ_loopsf != NULL) {
    jp->loopid = ++js->nloopid;
    if (jp->t2 != NULL) ((JitT2Proto *)jp->t2)->loopid = jp->loopid;
    fprintf(luaJ_loopsf, "C %d %s %d %d %d\n", jp->loopid,
            p->source ? getstr(p->source) : "=?", p->linedefined,
            p->lastlinedefined, p->sizecode);
  }
  p->jit = jp;
  p->jit_entry = jp->code + C.items[entryit].off;
  js->ncompiled++;
  js->codebytes += codesize;
  js->databytes += datasize;
  jp = NULL;
 done:
  if (jp != NULL) freejp(js, jp);
  free(C.J.pcinfo);
  free(C.items);
  free(C.first);
  free(C.probe);
  return ok;
}


/*
** Compile 'p' if it is not compiled yet.  Never throws, never runs the
** GC, never allocates through lua_Alloc.  On failure the prototype is
** never tried again.
*/
static double nowsec (void) {  /* stats only */
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (double)ts.tv_sec + (double)ts.tv_nsec * 1e-9;
}


/* LUA_JIT_STATS: luaJ_h_t2enter (tier-2 compilation) timed; the helper
   table points the stencils here instead */
void *luaJ_h_t2enter (lua_State *L, CallInfo *ci, JitT2Ref *r);
static void *t2enter_timed (lua_State *L, CallInfo *ci, JitT2Ref *r) {
  JitState *js = G(L)->jit;
  double t0 = nowsec(), t1 = js->t1time;
  void *e = luaJ_h_t2enter(L, ci, r);
  /* (minus the tier-1 compilation of an inlined callee, luaJ_t2_depsof) */
  js->t2time += nowsec() - t0 - (js->t1time - t1);
  return e;
}


static int compileproto (lua_State *L, Proto *p) {
  JitState *js = G(L)->jit;
  int ok;
  if (p->jit != NULL) return 1;
  if (js == NULL || !js->on) { p->jithot = JIT_HOT_NEVER; return 0; }
  if (js->arena == NULL && (js->arenatried || !arenainit(js))) {
    js->on = 0;
    p->jithot = JIT_HOT_NEVER;
    return 0;
  }
  if (js->stats) {
    double t0 = nowsec();
    ok = compile(L, js, p);
    js->t1time += nowsec() - t0;
    if (ok) js->ninstr += (unsigned long)p->sizecode;
  }
  else ok = compile(L, js, p);
  if (!ok) {
    js->nfailed++;
    p->jithot = JIT_HOT_NEVER;
    return 0;
  }
  p->jithot = 0;
  return 1;
}


void luaJ_freeproto_ (lua_State *L, Proto *p) {
  JitState *js = G(L)->jit;
  JitProto *jp = p->jit;
  p->jit = NULL;
  p->jit_entry = NULL;
  if (js == NULL) return;
  if (jp->nexec != NULL) {
    int pc;
    for (pc = 0; pc < jp->sizecode; pc++)
      js->nexec[GET_OPCODE(p->code[pc])] += jp->nexec[pc];
    if (jp->itst != NULL && js->sthot != NULL) {
      int it;
      for (it = 0; it < jp->nitems; it++) {
        int st = jp->itst[2 * it], ipc = jp->itst[2 * it + 1];
        if (ipc >= 0) js->sthot[st] += jp->nexec[ipc];
        js->stcold[st] += jp->ncold[it];
      }
    }
    if (luaJ_loopsf != NULL && jp->loopid > 0) {
      fprintf(luaJ_loopsf, "N %d", jp->loopid);
      for (pc = 0; pc < jp->sizecode; pc++)
        if (jp->nexec[pc]) fprintf(luaJ_loopsf, " %d:%u", pc, jp->nexec[pc]);
      fputc('\n', luaJ_loopsf);
    }
  }
  js->nfreed++;
  luaJ_t2_depsfree(jp->t2deps);  /* regions that inlined 'p' die with it */
  freejp(js, jp);
}


/* tier 2: the list head of the regions that inline 'p', which is
   compiled now if it is not yet (its JIT data must exist so that freeing
   'p' reaches luaJ_t2_depsfree); NULL if it cannot be compiled */
void **luaJ_t2_depsof (lua_State *L, Proto *p) {
  if (p->jit == NULL && !compileproto(L, p)) return NULL;
  return &p->jit->t2deps;
}

/* }====================================================== */


/*
** {======================================================
** Entry and exit (driver side, see luaV_execute)
** =======================================================
*/

/* the interpreter is about to run 'ci' at 'savedpc' (a call, a return
   into it or a resume) and either its prototype is compiled or its
   hotness counter underflowed: compile if needed; can we enter compiled
   code there now? */
int luaJ_hotentry (lua_State *L, CallInfo *ci) {
  Proto *p = ci_func(ci)->p;
  if (L->hookmask != 0)  /* compiled code never runs with hooks on */
    return 0;
  return (p->jit_entry != NULL || compileproto(L, p));
}


/* back-off after exits, so that unsupported opcodes in hot loops do not
   make the driver ping-pong forever */
static int backoff (JitProto *jp) {
  unsigned long e = jp->nexits;
  return (e < 256) ? 0 : (e < (1ul << 18) ? (int)(e >> 4) : (1 << 14));
}


/* back-edge counter underflow in the interpreter ('savedpc' is the jump
   target): compile if needed; can we enter compiled code there now? */
int luaJ_backedge (lua_State *L, CallInfo *ci) {
  Proto *p = ci_func(ci)->p;
  if (p->jit == NULL && !compileproto(L, p))
    return 0;
  p->jithot = backoff(p->jit);
  return (L->hookmask == 0 && ci->u.l.trap == 0);
}


uintptr_t luaJ_run (lua_State *L, CallInfo *ci) {
  Proto *p = ci_func(ci)->p;
  JitProto *jp = p->jit;
  ptrdiff_t pc = ci->u.l.savedpc - p->code;
  lua_assert(jp != NULL && L->hookmask == 0);
  lua_assert(0 <= pc && pc < p->sizecode);
  return luaJ_enter_asm(L, ci, ci->func.p + 1, jp->code + jp->pcmap[pc]);
}


/* compiled code exited (J_INTERP) before the instruction at savedpc */
void luaJ_interp (lua_State *L, CallInfo *ci) {
  Proto *p = ci_func(ci)->p;
  JitProto *jp = p->jit;
  JitState *js = G(L)->jit;
  if (jp != NULL) {
    jp->nexits++;
    p->jithot = backoff(jp);
  }
  if (js != NULL && js->stats)
    js->nexit[GET_OPCODE(*ci->u.l.savedpc)]++;
}


/*
** Tier-2 emitter support (ljit_r_t2.c): stencils, code blocks in the
** arena (RW until sealed) and relocation patching.
*/
const JitStencil *luaJ_stencil (lua_State *L, int st) {
  return &G(L)->jit->set->st[st];
}

int luaJ_findstencil (const char *name) {
  return findstencil(name);
}

unsigned char *luaJ_codealloc (lua_State *L, size_t size) {
  JitState *js = G(L)->jit;
  uint32_t off;
  if (js == NULL || js->arena == NULL) return NULL;
  off = heapalloc(&js->code, size);
  if (off == 0) return NULL;
  if (!setprot(js, off, size, PROT_READ | PROT_WRITE)) {
    heapfree(&js->code, off, size);
    return NULL;
  }
  js->codebytes += size;
  js->t2codebytes += size;  /* (only tier 2 allocates here) */
  return js->arena + off;
}

int luaJ_codeseal (lua_State *L, unsigned char *code, size_t size) {
  JitState *js = G(L)->jit;
  jit_arch_flush(code, size);
  if (!setprot(js, (uint32_t)(code - js->arena), size,
               PROT_READ | PROT_EXEC)) {
    js->on = 0;
    return 0;
  }
  return 1;
}

void luaJ_codefree (struct JitState *js, unsigned char *code, size_t size) {
  heapfree(&js->code, (uint32_t)(code - js->arena), size);
}

/* LUA_JIT_DUMP: append the address range of code that is not a tier-1
   prototype ('kind': t2 region) to 'dir/regions.txt', so
   profilers can attribute samples to it (bench/profile.sh) */
void luaJ_dumpregion (lua_State *L, const char *kind, const void *code,
                      size_t size, const Proto *p, int pc) {
  JitState *js = G(L)->jit;
  char name[512];
  FILE *f;
  if (js == NULL || js->dump == NULL) return;
  snprintf(name, sizeof(name), "%s/regions.txt", js->dump);
  if ((f = fopen(name, "a")) == NULL) return;
  fprintf(f, "%s %p %lu %s:%d pc %d\n", kind, code, (unsigned long)size,
          p->source ? getstr(p->source) : "?", p->linedefined, pc);
  fclose(f);
}

/* tier 2 gave the candidate 'r' up: its back-edge goes to the loop head,
   its prologue to pc 0, directly from now on (see t2probes) */
void luaJ_t2_unprobe (JitT2Ref *r) {
  JitState *js = r->owner->js;
  JitT2Probe *pr = &r->probe;
  const JitStencil *s;
  unsigned char *lo = NULL, *hi = NULL;
  int k;
  if (js == NULL || !js->on || pr->code == NULL) return;
  s = &js->set->st[pr->st];
  for (k = 0; k < 2; k++) {  /* 0: extent; 1: patch */
    int i;
    for (i = 0; i < s->nrel; i++) {
      const JitReloc *R = &s->rel[i];
      unsigned char *P;
      if (R->target != JIT_T_HOLE || R->id != pr->hole ||
          (R->offset >= pr->size && R->offset < s->size))
        continue;
      P = (R->offset < s->size ? pr->code : pr->cold) + R->offset;
      if (k == 0) {
        if (lo == NULL || P - 1 < lo) lo = P - 1;
        if (hi == NULL || P + 8 > hi) hi = P + 8;
      }
      else if (!jit_arch_patch(P, R->kind, (uint64_t)(uintptr_t)pr->to +
                                           (uint64_t)(int64_t)R->addend))
        lua_assert(0);  /* (it was patched once with a target as near) */
      else if (P + 4 == (unsigned char *)pr->to && P + 4 == pr->code + pr->size)
        jit_arch_nopjump(P);  /* a prologue falls into pc 0 again */
    }
    if (lo == NULL) break;
    if (k == 0 && !setprot(js, (uint32_t)(lo - js->arena),
                           (size_t)(hi - lo), PROT_READ | PROT_WRITE))
      return;  /* (keeps probing) */
  }
  pr->code = NULL;
  if (lo == NULL) return;
  jit_arch_flush(lo, (size_t)(hi - lo));
  if (!setprot(js, (uint32_t)(lo - js->arena), (size_t)(hi - lo),
               PROT_READ | PROT_EXEC))
    js->on = 0;
}


/* patch relocation 'R' of stencil 's', whose main part was copied at
   'code' and whose cold part (if any) at 'cold' + s->size (image-based,
   as in 'patchitem'); 'hv' is the value of its hole (when R is a hole
   reference) */
int luaJ_patchreloc (lua_State *L, const JitStencil *s, unsigned char *code,
                     unsigned char *cold, const JitReloc *R, uint64_t hv) {
  JitState *js = G(L)->jit;
  unsigned char *P = (R->offset < s->size ? code : cold) + R->offset;
  uint64_t v;
  switch (R->target) {
    case JIT_T_LOCAL:
      v = (uint64_t)(uintptr_t)(((uint32_t)R->addend < s->size ? code : cold)
                                + R->addend);
      return jit_arch_patch(P, R->kind, v + (uint64_t)(int64_t)R->id);
    case JIT_T_HOLE: v = hv; break;
    case JIT_T_HELPER: v = (uint64_t)(uintptr_t)js->helpers[R->id]; break;
    case JIT_T_SELF: v = (uint64_t)(uintptr_t)code; break;
    case JIT_T_RODATA: v = (uint64_t)(uintptr_t)js->rodata; break;
    default: return 0;
  }
  v += (uint64_t)(int64_t)R->addend;
  return jit_arch_patch(P, R->kind, v);
}

/* generic (tier-1) code address of 'pc' of compiled 'p' */
const void *luaJ_pcaddr (const Proto *p, int pc) {
  return p->jit->code + p->jit->pcmap[pc];
}

const void *luaJ_postaddr (const Proto *p, int pc) {
  return p->jit->code + p->jit->postmap[pc];
}

/* tier-1 items inside a region (see ljit_emit.h) */
static void t1comp (lua_State *L, Proto *p, JitPcInfo *pi, Comp *C) {
  memset(C, 0, sizeof(*C));
  C->js = G(L)->jit;
  C->J.L = L; C->J.p = p; C->J.code = p->code; C->J.sizecode = p->sizecode;
  C->J.js = C->js; C->J.pcinfo = pi;
  C->ksize = ((size_t)p->sizek + 1) * sizeof(TValue);
}

JitPcInfo *luaJ_t1select (lua_State *L, Proto *p) {
  int pc, n = p->sizecode;
  Comp C;
  JitPcInfo *pi = (JitPcInfo *)calloc((size_t)n, sizeof(JitPcInfo));
  if (pi == NULL) return NULL;
  t1comp(L, p, pi, &C);
  for (pc = 0; pc < n; pc++) {
    pi[pc].post = JIT_ST_NONE;
    if (usesextra(p->code[pc])) {
      pi[pc].flags |= PF_EXTRA;
      pi[pc + 1].flags |= PF_DEAD;
    }
  }
  for (pc = 0; pc < n; pc++)
    if (!(pi[pc].flags & PF_DEAD)) pi[pc].st = selectst(&C, pc);
  return pi;
}

uint64_t luaJ_t1hole (lua_State *L, Proto *p, JitPcInfo *pi, int pc, int h) {
  Comp C;
  t1comp(L, p, pi, &C);
  return holevalue(&C, p->jit, pc, h);
}

int luaJ_t1target (const Proto *p, int pc, int h) {
  Instruction i = p->code[pc];
  int ext = usesextra(i) ? 1 : 0;
  switch (h) {
    case JIT_HOLE_CONT: return isarith(GET_OPCODE(i)) ? pc + 2 : pc + 1 + ext;
    case JIT_HOLE_SKIP: return pc + 2 + ext;
    case JIT_HOLE_TARGET: case JIT_HOLE_XT: return branchtarget(p, pc);
    case JIT_HOLE_X0: return pc;
    case JIT_HOLE_X1: return pc + 1;
    case JIT_HOLE_X2: return pc + 2;
    default: return -1;
  }
}

const char *luaJ_stencilname (int st) { return jit_stname(st); }

int luaJ_statson (lua_State *L) {
  return G(L)->jit != NULL && G(L)->jit->stats;
}


#if defined(LUAI_ASSERT)
/* failed 'lua_assert' inside a stencil */
l_noret luaJ_h_assertfail (int line) {
  fprintf(stderr, "lua: JIT stencil assertion failed (stencil line %d)\n",
          line);
  abort();
}
#endif

/* }====================================================== */

#endif
