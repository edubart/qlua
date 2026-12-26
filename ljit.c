/*
** $Id: ljit.c $
** Copy-and-patch JIT: knobs, code arena, compile driver (selection,
** two-pass layout, patching, pcmap), entry and exit protocol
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
#include "ljit_os.h"
#include "ljit_t2.h"
#define JIT_STENCIL_TABLES
#include "ljit_stencils.h"

/* trampoline into compiled code (backend) */
#if !defined(luaJ_enter_asm)
extern JIT_HIDDEN JIT_ENTERABI uintptr_t luaJ_enter_asm (lua_State *L,
                        CallInfo *ci, StkId base, const void *target);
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

/* tier 2 waits longer for a region: compiling one costs far more, which runs
   of a few milliseconds do not get back.  'worthwhile' (ljit_v_learn.c)
   says how long a failing guard waits, by the size of its version.  (Both measured
   on 109 programs and on short runs of 50 of them) */
#define JIT_DEF_THRESHOLD	64
#define JIT_DEF_T2REGION	1024
#define JIT_DEF_T2GUARD		256

/* one arena per state, all of them near the executable: the largest
   benchmark needs 1.1 MB of code */
#define ARENA_CODE	((size_t)24 << 20)	/* code part (RX) */
#define ARENA_DATA	((size_t)8 << 20)	/* data part (RW) */
#define ARENA_SIZE	(ARENA_CODE + ARENA_DATA)
#define ARENA_SHIFT	((size_t)4 << 20)	/* see 'mapnear' */
#define ARENA_PAGE	jit_os_pagesize()
/* Allocation unit of both parts.  64 bytes (a cache line, and the
   fetch and decoded-instruction windows of current x86 cores): every
   compiled function's code, and its cold part, starts on a line boundary,
   so that a function's hot code keeps its alignment when unrelated code
   (other stencils, other functions) changes size.  Without it single
   programs moved by up to 8.5% between builds with identical hot code. */
#define CODE_ALIGN	64
#define alignup(n)	(((n) + CODE_ALIGN - 1) & ~(size_t)(CODE_ALIGN - 1))
/* the start of the data part: a byte for each unit of the arena, 1 if used */
#define ARENA_MAP	(ARENA_SIZE / CODE_ALIGN)

typedef struct JitState {
  JitHint hint;     /* first (ljit.h) */
  JitLibEntry libtab[JIT_LIBTAB + JIT_LIBPAD];  /* second: luaJ_libtab */
  int on;           /* 0: code cannot be made executable any more */
  int threshold, t2region, t2guard;  /* LUA_JIT_THRESHOLD */
  int stress;       /* LUA_JIT_STRESS=exit */
  int stats;        /* LUA_JIT_STATS */
  const char *dump; /* LUA_JIT_DUMP: directory for code dumps, or NULL */
  short st[NUM_OPCODES];  /* default stencil of each opcode, 'jit_st_<OPNAME>' */
  int noroom;       /* 'arenasfreed' + 1 when there was no room, or 0 */
  unsigned char *arena;  /* NULL until the first compilation */
  void *helpers[JIT_NHELPERS + 1];
  int own;          /* 'luaJ_own' was made */
  JitT2Stats t2;
} JitState;

/* compiled code of one Proto */
typedef struct JitProto {
  unsigned char *code;
  uint32_t codesize;
  uint32_t dataoff, datasize;   /* arena block */
  unsigned char *data;
  JitPcInfo *pi;                /* [sizecode] selected stencils */
  uint32_t *pcmap;              /* [sizecode] offsets into 'code' */
  uint32_t *saw;                /* [sizecode] types of results ('t1_saw') */
  uint32_t start;               /* a call from C: pc 0, or its probe */
  uint32_t *postmap;            /* [sizecode] of the CALLs' return points */
  void *t2;                     /* tier-2 regions (ljit_r_t2.c) or NULL */
  void *t2deps;                 /* tier-2 regions that inlined this Proto
                                   (ljit_v.c) or NULL */
  JitTpl *tpls;                 /* templates of its constructors */
} JitProto;

/* arenas unmapped so far in this process: a state that found no room for
   its own tries again after that */
static int arenasfreed = 0;

JitT2Stats *luaJ_t2_stats (JitState *js) { return &js->t2; }


static int envint (const char *name, int def) {
  const char *s = getenv(name);
  return (s != NULL && *s != '\0') ? atoi(s) : def;
}


#define jit_stname(i)	(jit_stencil_nblob + jit_stencil_noff[i])

/* the stencil of a name, by the generated hash table 'jit_byname' (numbers + 1;
   one that finds its place taken is in the next free one).  h: for each letter c of it
   h * 31 + c */
int luaJ_findstencil (const char *name, uint32_t h) {
  int i;
  for (h = h * 2654435761u >> (32 - JIT_NAMEBITS); (i = jit_byname[h]) != 0;
       h = (h + 1) & ((1u << JIT_NAMEBITS) - 1))
    if (strcmp(jit_stname(i - 1), name) == 0) return i - 1;
  return JIT_ST_NONE;
}


/* tier 2 compiles for a loop or a function, or for a failing guard, that ran
   this often (in tier-1 code) */
unsigned luaJ_threshold (lua_State *L, int guard) {
  JitState *js = G(L)->jit;
  return (unsigned)(guard ? js->t2guard : js->t2region);
}

static int threshold (int def) {
  int n = envint("LUA_JIT_THRESHOLD", def);
  return (n < 0) ? 0 : n;
}


void luaJ_initstate (lua_State *L) {
  global_State *g = G(L);
  JitState *js;
  int op;
  g->jit = NULL;
  if (envint("LUA_JIT", 1) == 0)
    return;
  luaJ_mutate_init();  /* LUA_JIT_MUTATE (-DLUAJ_MUTATE builds only) */
  js = (JitState *)calloc(1, sizeof(JitState));
  if (js == NULL)
    return;  /* JIT off */
  js->on = 1;
  luaJ_libinit(js->libtab);
  js->threshold = threshold(JIT_DEF_THRESHOLD);
  js->t2region = threshold(JIT_DEF_T2REGION);
  js->t2guard = threshold(JIT_DEF_T2GUARD);
  {
    const char *s = getenv("LUA_JIT_STRESS");
    js->stress = (s != NULL && strcmp(s, "exit") == 0);
  }
  js->t2.off = (envint("LUA_JIT_TIER", 2) < 2);
  js->stats = envint("LUA_JIT_STATS", 0);
  js->dump = getenv("LUA_JIT_DUMP");
  if (js->dump != NULL && *js->dump == '\0') js->dump = NULL;
  for (op = 0; op < NUM_OPCODES; op++) {
    const char *s = opnames[op];
    uint32_t h = 0;
    while (*s != '\0') h = h * 31 + (unsigned char)*s++;
    js->st[op] = (short)luaJ_findstencil(opnames[op], h);
  }
  g->jit = js;
}


void luaJ_closestate (lua_State *L) {
  JitState *js = G(L)->jit;
  if (js == NULL) return;
  if (js->stats) luaJ_t2_printstats(&js->t2);
#if defined(LUAJ_STATS)
  luaJ_costprint();
#endif
  if (js->arena != NULL) {
    jit_os_unmap(js->arena, ARENA_SIZE);
    __atomic_add_fetch(&arenasfreed, 1, __ATOMIC_RELAXED);
  }
  free(js->t2.mem);
  free(js->hint.lids);
  free(js);
  G(L)->jit = NULL;
}


/* what 'js' has as its key in 't': a table, or NULL */
static Table *tableof (const JitState *js, Table *t) {
  TValue k, v;
  setpvalue(&k, (void *)(uintptr_t)js);
  return (t != NULL && luaH_get(t, &k, &v) == LUA_VTABLE) ? hvalue(&v) : NULL;
}

/* The JIT's own table in the registry, or NULL.  It is made with the first Proto, before
   any program runs: a new key in the registry could disturb one that traverses it */
Table *luaJ_own (lua_State *L) {
  return tableof(G(L)->jit, hvalue(&G(L)->l_registry));
}

static void newown (lua_State *L, void *ud) {
  JitState *js = (JitState *)ud;
  Table *reg = hvalue(&G(L)->l_registry);
  TValue k, v;
  sethvalue(L, &v, luaH_new(L));
  setpvalue(&k, js);
  luaH_set(L, reg, &k, &v);
  luaC_barrierback(L, obj2gco(reg), &v);
  js->own = 1;
}


void luaJ_initproto (lua_State *L, Proto *p) {
  JitState *js = G(L)->jit;
  if (js != NULL && !js->own) {
    lu_byte stop = G(L)->gcstopem;
    G(L)->gcstopem = 1;  /* (nothing refers to 'p' yet) */
    (void)luaD_rawrunprotected(L, newown, js);
    G(L)->gcstopem = stop;
  }
  p->jit = NULL;
  p->jit_entry = NULL;
  p->jithot = (js != NULL && js->on) ? js->threshold : JIT_HOT_NEVER;
}

/* }====================================================== */


/*
** {======================================================
** Arena: one reservation, near the executable's text if calls have to
** reach the helpers from there, code part RX and data part RW.  W^X: the
** pages of a new function are made RW only while it is written.
** (With two mappings of the same memory nothing would change its
** protection, but it would be shared: after a 'fork' parent and child would
** write into each other's code.)
** =======================================================
*/

/* Not a multiple of 16 MB from the text: Intel's branch predictor knows a
   branch by the low 24 bits of its address, so jumps of compiled code and of
   the C functions it calls threw each other out (up to 20% of the time). */
static unsigned char *mapnear (const void *anchor) {
  uintptr_t a = ((uintptr_t)anchor & ~(((uintptr_t)2 << 20) - 1)) + ARENA_SHIFT;
  uintptr_t reach = JIT_ARCH_NEAR - ((uintptr_t)16 << 20);
  uintptr_t d;
  int above;
  if (JIT_ARCH_NEAR == 0)
    return (unsigned char *)jit_os_map(NULL, ARENA_SIZE);
  for (above = 0; above < 2; above++) {  /* (brk grows above) */
    for (d = ARENA_SIZE; d + ARENA_SIZE <= reach; d += ARENA_SIZE) {
      uintptr_t h = above ? a + d : a - d - ARENA_SIZE;
      void *p;
      if (!above && a < d + ARENA_SIZE) break;
      p = jit_os_map((void *)h, ARENA_SIZE);
      if (p != NULL) return (unsigned char *)p;
    }
  }
  return NULL;
}


/* a divisor m = (2^k - 1) | 1 and 2^64 / m, rounded up, or 0 when m is 1 (see
   'jit_hashmod') */
#define MODK(k)	{ (k) < 2 ? 0 : UINT64_MAX / (((uint64_t)1 << (k)) - ((k) > 1)) + 1,  \
	          (((uint64_t)1 << (k)) - 1) | 1 }
#define MODK4(k)	MODK(k), MODK(k + 1), MODK(k + 2), MODK(k + 3)
const uint64_t luaJ_modk[32][2] = { MODK4(0), MODK4(4), MODK4(8), MODK4(12),
  MODK4(16), MODK4(20), MODK4(24), MODK4(28) };


/* does a call from anywhere in the arena reach 'p'? */
static int reachable (JitState *js, const void *p) {
  int64_t d1 = (int64_t)((uintptr_t)p - (uintptr_t)js->arena);
  int64_t d2 = (int64_t)((uintptr_t)p - (uintptr_t)(js->arena + ARENA_SIZE));
  int64_t lim = JIT_ARCH_CALLRANGE - ((int64_t)1 << 20);
  return (d1 > -lim && d1 < lim && d2 > -lim && d2 < lim);
}


#define JIT_HADDR(n)	extern char jit_hsym_##n[] __asm__(#n);
JIT_HELPER_LIST(JIT_HADDR)
#define JIT_HENTRY(n)	(void *)jit_hsym_##n,
static void *const jit_helper_addr[JIT_NHELPERS + 1] = {
  JIT_HELPER_LIST(JIT_HENTRY) NULL
};


static int arenainit (JitState *js) {
  size_t off;
  int i;
  js->arena = mapnear((const void *)&luaV_execute);
  if (js->arena == NULL)
    return 0;
  /* probe W^X transitions on the code part */
  if ((JIT_OS_COMMITS &&
       (!jit_os_protect(js->arena, ARENA_PAGE, JIT_OS_RW) ||
        !jit_os_protect(js->arena + ARENA_CODE, ARENA_MAP, JIT_OS_RW))) ||
      !jit_os_protect(js->arena, JIT_OS_COMMITS ? ARENA_PAGE : ARENA_CODE,
                      JIT_OS_RX) ||
      !jit_os_protect(js->arena, ARENA_PAGE, JIT_OS_RW))
    goto fail;
  /* first code page: rodata blob and veneers for far helpers */
  memcpy(js->arena, jit_rodata, sizeof(jit_rodata));
  off = (sizeof(jit_rodata) + 15) & ~(size_t)15;
  for (i = 0; i < JIT_NHELPERS; i++) {
    void *h = jit_helper_addr[i];
    if (reachable(js, h))
      js->helpers[i] = h;
    else {  /* e.g. a libc function: go through a veneer */
      if (off + JIT_ARCH_VENEERSIZE > ARENA_PAGE) goto fail;
      jit_arch_veneer(js->arena + off, h);
      js->helpers[i] = js->arena + off;
      off += (JIT_ARCH_VENEERSIZE + 15) & ~(size_t)15;
    }
  }
  if (jit_arch_flush(js->arena, off) &&
      jit_os_protect(js->arena, ARENA_PAGE, JIT_OS_RX))
    return 1;
 fail:
  jit_os_unmap(js->arena, ARENA_SIZE);
  js->arena = NULL;
  return 0;
}


/* allocate 'size' bytes (rounded up to CODE_ALIGN) in the code or the data
   part: the first place that is large enough; returns the arena offset, or
   0 when there is none */
static uint32_t heapalloc (JitState *js, int iscode, size_t size) {
  unsigned char *map = js->arena + ARENA_CODE;
  unsigned char *p = map + (iscode ? 2 * ARENA_PAGE : ARENA_CODE + ARENA_MAP) /
                           CODE_ALIGN;
  unsigned char *end = map + (iscode ? ARENA_CODE : ARENA_SIZE) / CODE_ALIGN;
  size_t n = alignup(size) / CODE_ALIGN;
  while ((p = (unsigned char *)memchr(p, 0, (size_t)(end - p))) != NULL &&
         (size_t)(end - p) >= n) {
    unsigned char *q = (unsigned char *)memchr(p, 1, n);
    if (q == NULL) {
      memset(p, 1, n);
      return (uint32_t)((size_t)(p - map) * CODE_ALIGN);
    }
    p = q;
  }
  return 0;
}


static void heapfree (JitState *js, uint32_t off, size_t size) {
  memset(js->arena + ARENA_CODE + off / CODE_ALIGN, 0,
         alignup(size) / CODE_ALIGN);
}


static int setprot (JitState *js, uint32_t off, size_t size, int prot) {
  uintptr_t s = (uintptr_t)(js->arena + off) & ~(uintptr_t)(ARENA_PAGE - 1);
  uintptr_t e = (uintptr_t)(js->arena + off + size + ARENA_PAGE - 1) &
                ~(uintptr_t)(ARENA_PAGE - 1);
  return jit_os_protect((void *)s, e - s, prot);
}

/* Make code writable, whose pages have other code, too.  First the second page, which has
   none, shows that the system still makes such pages executable again: a program can
   enter a sandbox that refuses it (PR_SET_MDWE, seccomp).  Then what is compiled stays
   in use, and nothing more is compiled */
static int opencode (JitState *js, uint32_t off, size_t size) {
  unsigned char *p = js->arena + ARENA_PAGE;
  if (!js->on || !jit_os_protect(p, ARENA_PAGE, JIT_OS_RW)) return 0;
  if (!jit_os_protect(p, ARENA_PAGE, JIT_OS_RX) && !luaJ_mutated("t1.code.refused")) {
    js->on = 0;
    return 0;
  }
  return setprot(js, off, size, JIT_OS_RW);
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

/* (the first ones in ljitgen.lua) */
#define iscodehole(h)	((h) <= JIT_HOLE_POST)

/* code references (what a code hole points to) */
enum { R_PC, R_XSTUB, R_XCSTUB, R_POST, R_PROBE, R_SAW };

/* items of the code stream */
enum { I_ENTRY, I_MAIN, I_POST, I_OOL, I_XSTUB, I_XCSTUB, I_SAW };

typedef struct Item {
  int st;      /* stencil */
  int pc;      /* instruction whose operands value the holes */
  int role;    /* I_* */
  uint32_t off, size;
  uint32_t coff;  /* offset of the stencil's cold part */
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
  int *sawit;    /* [n] item index of t1_saw of pc, or -1 */
  int *probe;    /* [n] item index of the t2_probe of a back-edge pc, or
                    -1 (NULL: no tier-2 candidates) */
  size_t ksize;  /* bytes of the constant pool in the data block */
} Comp;


/* does tier 1 note the types of what this instruction gives (R[A])?  The regions
   go by them ('vslotsaw') */
static int saws (Instruction i) {
  switch (GET_OPCODE(i)) {
    case OP_CALL: return GETARG_C(i) != 1;
    case OP_GETTABLE: case OP_GETI: case OP_GETFIELD: case OP_GETTABUP: return 1;
    default: return 0;
  }
}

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
    case OP_GETTABUP: case OP_GETTABLE: case OP_GETI: case OP_GETFIELD:
    case OP_SETTABUP: case OP_SETTABLE: case OP_SETI: case OP_SETFIELD:
    case OP_NEWTABLE: case OP_SELF: case OP_LEN: case OP_SETLIST:
      return luaJ_select_table;
    default:
      if (iscmp(op)) return luaJ_select_cmp;
      return NULL;  /* the others have no variants */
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
    st = C->js->st[op];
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


/* the pc that code hole 'h' of the instruction at 'pc' leads to (-1: none) */
int luaJ_t1target (const Proto *p, int pc, int h) {
  Instruction i = p->code[pc];
  switch (h) {
    case JIT_HOLE_CONT:
      return isarith(GET_OPCODE(i)) ? pc + 2 : pc + 1 + usesextra(i);
    case JIT_HOLE_SKIP: return pc + 2 + usesextra(i);
    case JIT_HOLE_TARGET: case JIT_HOLE_XT: return branchtarget(p, pc);
    case JIT_HOLE_X0: return pc;
    case JIT_HOLE_X1: return pc + 1;
    case JIT_HOLE_X2: return pc + 2;
    default: return -1;
  }
}


/* the tier-2 candidate whose back-edge goes through TARGET of item 'it'
   (a compare's: through its JMP), or -1 */
static int probeof (Comp *C, const Item *it) {
  int pc = it->pc;
  if (C->probe == NULL || it->st == JIT_ST_t2_probe) return -1;
  if (it->role == I_OOL) pc--;
  else if (it->role != I_MAIN || iscmp(GET_OPCODE(C->J.code[pc]))) return -1;
  return (C->probe[pc] >= 0 && pc < C->J.sizecode - 1) ? pc : -1;
}


/* is 'it' what goes to the code of the function, which may be a tier-2
   candidate as a whole: the prologue, or OP_VARARGPREP? */
static int isprologue (Comp *C, const Item *it) {
  return isvararg(C->J.p) ? it->role == I_MAIN && it->pc == 0
                          : it->role == I_ENTRY;
}


/* reference of code hole 'h' of item 'it' as (kind, pc) */
static int coderef (Comp *C, const Item *it, int h, int *rpc) {
  const Proto *p = C->J.p;
  int pc = it->pc, n = p->sizecode;
  int kind = R_PC, t;
  if (h == JIT_HOLE_CONT && isprologue(C, it) && C->probe != NULL &&
      C->probe[n - 1] >= 0) {
    *rpc = n - 1;
    return R_PROBE;
  }
  if (it->role == I_ENTRY) {  /* prologue: falls into pc 0 */
    *rpc = 0;
    return R_PC;
  }
  if (it->st == JIT_ST_t2_probe && pc == n - 1) {
    *rpc = isvararg(p) != 0;
    return R_PC;
  }
  if (it->role == I_XCSTUB) {  /* exit__cont with hooks: the code of pc */
    *rpc = pc;
    return R_PC;
  }
  if (it->role == I_MAIN && h == JIT_HOLE_TARGET &&
      iscmp(GET_OPCODE(p->code[pc])) && branchtarget(p, pc) <= pc) {
    *rpc = pc + 1;  /* a backward jump: its own stencil polls the trap */
    return R_PC;
  }
  if (h == JIT_HOLE_TARGET && (t = probeof(C, it)) >= 0) {
    *rpc = t;
    return R_PROBE;
  }
  if (h == JIT_HOLE_CONT && (it->role == I_MAIN || it->role == I_POST) &&
      C->sawit[pc] >= 0) {
    *rpc = pc;
    return R_SAW;
  }
  t = luaJ_t1target(p, pc, h);
  if (h == JIT_HOLE_POST) { kind = R_POST; t = pc; }
  else if (h == JIT_HOLE_X0 || h == JIT_HOLE_X1 || h == JIT_HOLE_X2 ||
           h == JIT_HOLE_XT) kind = R_XSTUB;
  if (t < 0 || t >= n) {  /* no target, or never executed (e.g. after the
                             last RETURN) */
    kind = R_XSTUB;
    t = pc;
  }
  else if (kind == R_PC && C->js->stress)
    kind = R_XCSTUB;  /* LUA_JIT_STRESS=exit: return to the driver */
  *rpc = t;
  return kind;
}


/* item index a reference resolves to */
static int resolve (Comp *C, int kind, int t) {
  switch (kind) {
    case R_PC: return C->first[t];
    case R_XSTUB: return C->xstub[t];
    case R_XCSTUB: return C->xcstub[t];
    case R_POST: return C->postit[t] >= 0 ? C->postit[t] : C->xstub[t];
    case R_SAW: return C->sawit[t];
    default: return C->probe[t];  /* R_PROBE */
  }
}


/* make sure every stub some item refers to exists */
static int needstubs (Comp *C, int from, int to) {
  int it;
  for (it = from; it < to; it++) {
    const JitStencil *s = &jit_stencils[C->items[it].st];
    int r, h = -1;
    for (r = 0; r < s->nrel; r++) {
      const JitReloc *R = &jit_strel(s)[r];
      int kind, t;
      if (R->target != JIT_T_HOLE || !iscodehole(R->id)) break;
      if (R->id == h) continue;
      h = R->id;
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

static int64_t khash (const Proto *p, int idx) {
  if (idx < p->sizek && ttisshrstring(&p->k[idx]))
    return (int32_t)tsvalue(&p->k[idx])->hash;
  return 0;
}


/* value of value/data hole 'h' for the instruction at 'pc' */
static inline uint64_t holevalue (Comp *C, JitProto *jp, int pc, int h) {
  const Proto *p = C->J.p;
  Instruction i = p->code[pc];
  int n = p->sizecode;
  int ivabc = (getOpMode(GET_OPCODE(i)) == ivABC);
  int b = ivabc ? getarg(i, POS_vB, SIZE_vB) : getarg(i, POS_B, SIZE_B);
  int c = ivabc ? getarg(i, POS_vC, SIZE_vC) : getarg(i, POS_C, SIZE_C);
  int bx = getarg(i, POS_Bx, SIZE_Bx);
  int ax = (pc + 1 < n) ? getarg(p->code[pc + 1], POS_Ax, SIZE_Ax) : 0;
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
    case JIT_HOLE_CALLST: return (uint64_t)c;
    case JIT_HOLE_NPARAMS: return (uint64_t)p->numparams * sizeof(StackValue);
    case JIT_HOLE_FSIZE: return (uint64_t)p->maxstacksize * sizeof(StackValue);
    case JIT_HOLE_UVB:
      return (uint64_t)(offsetof(LClosure, upvals) + (size_t)b * sizeof(UpVal *));
    case JIT_HOLE_SB: return (uint64_t)(int64_t)sC2int(getarg(i, POS_B, SIZE_B));
    case JIT_HOLE_SC: return (uint64_t)(int64_t)sC2int(getarg(i, POS_C, SIZE_C));
    case JIT_HOLE_SBX: return (uint64_t)(int64_t)(bx - OFFSET_sBx);
    case JIT_HOLE_KB_HASH: return (uint64_t)khash(p, b);
    case JIT_HOLE_KC_HASH: return (uint64_t)khash(p, c);
    case JIT_HOLE_PC0: return (uint64_t)(uintptr_t)(p->code + pc);
    case JIT_HOLE_PC1: return (uint64_t)(uintptr_t)(p->code + pc + 1 +
                                                       usesextra(i));
    case JIT_HOLE_KB: return (uint64_t)(uintptr_t)kslot(jp, p, b);
    case JIT_HOLE_KC: return (uint64_t)(uintptr_t)kslot(jp, p, c);
    case JIT_HOLE_KBX: return (uint64_t)(uintptr_t)kslot(jp, p, bx);
    case JIT_HOLE_KAX: return (uint64_t)(uintptr_t)kslot(jp, p, ax);
    case JIT_HOLE_T2REF:
      return (uint64_t)(uintptr_t)luaJ_t2_ref(C->J.t2, pc);
    case JIT_HOLE_TPL:
      if (saws(i)) return (uint64_t)(uintptr_t)(jp->saw + pc);  /* ('t1_saw') */
      return (uint64_t)(uintptr_t)C->J.pcinfo[pc].tpl;
    case JIT_HOLE_MUT: return luaJ_muthole;
    case JIT_HOLE_NCACHE:
      return (uint64_t)(uintptr_t)(jp->data + C->ksize) +
             (uint64_t)pc * JIT_NCACHE_N * sizeof(uint32_t);
    default: lua_assert(0); return 0;
  }
}


/* the stencil of item 'it' ends in a jump to the next item? */
static int strippable (Comp *C, int it) {
  const JitStencil *s = &jit_stencils[C->items[it].st];
  int kind, t;
  if (s->tail_hole < 0 || it + 1 >= C->nitems)
    return 0;
  if (probeof(C, &C->items[it]) >= 0)
    return 0;  /* (its TARGET jumps are patched later: keep them all) */
  kind = coderef(C, &C->items[it], s->tail_hole, &t);
  return resolve(C, kind, t) == it + 1;
}


/* patch relocation 'R' of stencil 's', whose main part was copied at
   'code' and whose cold part (if any) at 'cold' + s->size (image-based
   offsets); 'hv' is the value of its hole (when R is a hole reference) */
static inline __attribute__((always_inline))
int patchreloc (const JitState *js, const JitStencil *s, unsigned char *code,
                unsigned char *cold, const JitReloc *R, uint64_t hv) {
  unsigned char *P = (R->offset < s->size ? code : cold) + R->offset;
  uint64_t v;
  switch (R->target) {
    case JIT_T_LOCAL:
      v = (uint64_t)(uintptr_t)(((uint32_t)R->addend < s->size ? code : cold)
                                + R->addend);
      return jit_arch_patch(P, R->kind, v + (uint64_t)(int64_t)R->id);
    case JIT_T_HOLE: v = hv; break;
    case JIT_T_HELPER:  /* where a call goes (maybe a veneer), or the address */
      v = (uint64_t)(uintptr_t)(JIT_ARCH_ISCALL(R->kind) ? js->helpers[R->id]
                                                         : jit_helper_addr[R->id]);
      break;
    case JIT_T_SELF: v = (uint64_t)(uintptr_t)code; break;
    case JIT_T_RODATA: v = (uint64_t)(uintptr_t)js->arena; break;
    default: return 0;
  }
  v += (uint64_t)(int64_t)R->addend;
  return jit_arch_patch(P, R->kind, v);
}

int luaJ_patchreloc (lua_State *L, const JitStencil *s, unsigned char *code,
                     unsigned char *cold, const JitReloc *R, uint64_t hv) {
  return patchreloc(G(L)->jit, s, code, cold, R, hv);
}


static int patchitem (Comp *C, JitProto *jp, int it) {
  Item *item = &C->items[it];
  const JitStencil *s = &jit_stencils[item->st];
  unsigned char *code = jp->code + item->off;
  unsigned char *cold = jp->code + item->coff - s->size;  /* image-based */
  uint64_t v = 0;
  int r, h = -1;  /* 'v': of hole 'h' */
  memcpy(code, jit_stcode(s), item->size);
  if (s->csize) memcpy(cold + s->size, jit_stcode(s) + s->size, s->csize);
  for (r = 0; r < s->nrel; r++) {
    const JitReloc *R = &jit_strel(s)[r];
    if (R->offset >= item->size && R->offset < s->size)
      continue;  /* in the stripped tail jump */
    if (R->target == JIT_T_HOLE && R->id != h) {
      h = R->id;
      if (iscodehole(h)) {
        int t, kind = coderef(C, item, h, &t);
        int ti = resolve(C, kind, t);
        lua_assert(ti >= 0 && ti < C->nitems);
        v = (uint64_t)(uintptr_t)(jp->code + C->items[ti].off);
      }
      else
        v = holevalue(C, jp, item->pc, h);
    }
    if (!patchreloc(C->js, s, code, cold, R, v))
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
    const JitStencil *s = &jit_stencils[item->st];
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
** stencil, but its TARGET holes (a compare: those of its JMP) resolve to
** an out-of-line t2_probe item of the candidate's last pc (whose own
** TARGET is the loop head), which enters (or compiles) the region; when
** tier 2 gives the loop up, luaJ_t2_unprobe patches those holes to the
** loop head.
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
  int it;
  for (it = 0; it < C->nitems; it++) {
    const Item *item = &C->items[it];
    int pc, t, kind;
    JitT2Probe *pr;
    if (!isprologue(C, item)) pc = probeof(C, item);
    else pc = C->probe[C->J.sizecode - 1] >= 0 ? C->J.sizecode - 1 : -1;
    if (pc < 0) continue;
    pr = &luaJ_t2_ref(C->J.t2, pc)->probe;
    kind = coderef(C, &C->items[C->probe[pc]], JIT_HOLE_TARGET, &t);
    pr->to = jp->code + C->items[resolve(C, kind, t)].off;
    pr->code = jp->code + item->off;
    pr->cold = jp->code + item->coff - jit_stencils[item->st].size;
    pr->size = item->size;
    pr->st = item->st;
    pr->hole = isprologue(C, item) ? JIT_HOLE_CONT : JIT_HOLE_TARGET;
  }
}


static void freejp (JitState *js, JitProto *jp) {
  if (jp->codesize) luaJ_codefree(js, jp->code, jp->codesize);
  if (jp->datasize) heapfree(js, jp->dataoff, jp->datasize);
  luaJ_t2_free(js, jp->t2);
  while (jp->tpls != NULL) {
    JitTpl *next = jp->tpls->next;
    free(jp->tpls);
    jp->tpls = next;
  }
  free(jp->pi);
  free(jp->pcmap);
  free(jp->postmap);
  free(jp);
}


/* the types that tier 1 saw the instruction at 'pc' give, as 't1_saw' notes them; 0:
   it notes none, or did not run it */
uint32_t luaJ_t1saw (const Proto *p, int pc) {
  return p->jit != NULL ? p->jit->saw[pc] : 0;
}

/* did tier 1 find the field or method of the instruction at 'pc' at more than one place?
   (Its second cache is used then: T_CACHE3, of a store T_CACHE1) */
int luaJ_t1moved (const Proto *p, int pc) {
  int k = 3;
  switch (GET_OPCODE(p->code[pc])) {
    case OP_SETFIELD: k = 1; break;
    case OP_GETFIELD: case OP_SELF: break;
    default: return 0;
  }
  return p->jit != NULL &&
         p->jit->saw[(pc - p->sizecode) * JIT_NCACHE_N + k] != JIT_NONODE;
}

static int compile (lua_State *L, JitState *js, Proto *p) {
  int n = p->sizecode;
  int pc, it, entryit, ok = 0;
  int *from;
  size_t codesize, hotend, coldend, datasize, ksize;
  JitProto *jp = NULL;
  Comp C;
  memset(&C, 0, sizeof(C));
  if (n <= 0 || !validate(p))
    return 0;
  C.js = js;
  C.J.L = L; C.J.p = p; C.J.code = p->code; C.J.sizecode = n;
  C.J.js = js;
  C.maxitems = 6 * n + 4;  /* (stencil, POST, t1_saw, two stubs,
                              tier-2 probe) */
  C.items = (Item *)malloc((size_t)C.maxitems * sizeof(Item));
  C.first = (int *)malloc(sizeof(int) * 6 * (size_t)n);
  jp = (JitProto *)calloc(1, sizeof(JitProto));
  if (!C.items || !C.first || !jp) goto done;
  C.J.pcinfo = jp->pi = (JitPcInfo *)calloc((size_t)n, sizeof(JitPcInfo));
  if (jp->pi == NULL) goto done;
  C.postit = C.first + n; C.xstub = C.first + 2 * n; C.xcstub = C.first + 3 * n;
  C.sawit = C.first + 4 * n;
  for (pc = 0; pc < 5 * n; pc++) C.first[pc] = -1;
  /* selection */
  C.J.from = from = C.first + 5 * n;
  for (pc = 0; pc < n; pc++) from[pc] = n;
  for (pc = 0; pc < n; pc++) {
    int t = branchtarget(p, pc);
    C.J.pcinfo[pc].post = JIT_ST_NONE;
    if (t >= 0 && (t <= pc || from[t] > pc)) from[t] = (t > pc) ? pc : -1;
    if (usesextra(p->code[pc])) C.J.pcinfo[pc + 1].flags |= PF_DEAD;
  }
  for (pc = 0; pc < n; pc++) {
    OpCode op = GET_OPCODE(p->code[pc]);
    if (C.J.pcinfo[pc].flags & PF_DEAD) continue;
    C.J.pcinfo[pc].st = (short)selectst(&C, pc);
    if ((isarith(op) || iscmp(op)) && C.J.pcinfo[pc].st != JIT_ST_exit)
      C.J.pcinfo[pc + 1].flags |= PF_CONSUMED;  /* MMBIN*, JMP */
  }
  jp->tpls = C.J.tpls;
  jp->t2 = C.J.t2 = luaJ_t2_select(&C.J);  /* tier-2 back-edges */
  /* layout: prologue, hot stream, out-of-line stream, stubs */
  entryit = additem(&C, JIT_ST_entry, 0, I_ENTRY);
  for (pc = 0; pc < n; pc++) {
    JitPcInfo *pi = &C.J.pcinfo[pc];
    if (pi->flags & (PF_DEAD | PF_CONSUMED)) continue;
    C.first[pc] = it = additem(&C, pi->st, pc, I_MAIN);
    if (pi->st == JIT_ST_exit) C.xstub[pc] = it;
    if (pi->post != JIT_ST_NONE)
      C.postit[pc] = additem(&C, pi->post, pc, I_POST);
    if (saws(p->code[pc]))
      C.sawit[pc] = additem(&C, JIT_ST_t1_saw, pc, I_SAW);
  }
  for (pc = 0; pc < n; pc++) {
    JitPcInfo *pi = &C.J.pcinfo[pc];
    if (!(pi->flags & PF_CONSUMED)) continue;
    C.first[pc] = it = additem(&C, pi->st, pc, I_OOL);
    if (pi->st == JIT_ST_exit) C.xstub[pc] = it;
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
    const JitStencil *s = &jit_stencils[C.items[it].st];
    C.items[it].off = (uint32_t)codesize;
    C.items[it].size = s->size - (strippable(&C, it) ? JIT_ARCH_JUMPSIZE : 0u);
    codesize += C.items[it].size;
  }
  hotend = codesize;
  codesize = alignup(codesize);  /* cold part on its own line */
  for (it = 0; it < C.nitems; it++) {  /* cold parts after the hot code */
    C.items[it].coff = (uint32_t)codesize;
    codesize += jit_stencils[C.items[it].st].csize;
  }
  coldend = codesize;
  codesize = alignup(codesize);
  ksize = ((size_t)p->sizek + 1) * sizeof(TValue);
  C.ksize = ksize;  /* the NCACHE slots follow the constant pool */
  datasize = ksize + (size_t)n * (JIT_NCACHE_N + 1) * sizeof(uint32_t);
  datasize = alignup(datasize);
  if (codesize > UINT32_MAX / 2 || datasize > UINT32_MAX / 2) goto done;
  jp->pcmap = (uint32_t *)malloc(sizeof(uint32_t) * (size_t)n);
  if (jp->pcmap == NULL) goto done;
  jp->postmap = (uint32_t *)calloc((size_t)n, sizeof(uint32_t));
  if (jp->postmap == NULL) goto done;
  jp->dataoff = heapalloc(js, 0, datasize);
  if (jp->dataoff == 0) goto done;
  jp->datasize = (uint32_t)datasize;
  if (JIT_OS_COMMITS && !setprot(js, jp->dataoff, datasize, JIT_OS_RW))
    goto done;
  jp->data = js->arena + jp->dataoff;
  /* data block: constant pool (+ dummy), NCACHE slots */
  if (p->sizek > 0)  /* p->k may be NULL */
    memcpy(jp->data, p->k, (size_t)p->sizek * sizeof(TValue));
  setnilvalue((TValue *)jp->data + p->sizek);
  for (it = 0; it < n * JIT_NCACHE_N; it++)
    ((uint32_t *)(void *)(jp->data + ksize))[it] = JIT_NONODE;
  jp->saw = (uint32_t *)(void *)(jp->data + ksize) + n * JIT_NCACHE_N;
  memset(jp->saw, 0, (size_t)n * sizeof(uint32_t));
  /* pass 2: copy and patch (from here on to the end: the pages of the code are
     not executable meanwhile) */
  jp->code = luaJ_codealloc(L, codesize);
  if (jp->code == NULL) goto done;
  jp->codesize = (uint32_t)codesize;
  ok = 1;
  for (it = 0; it < C.nitems && ok; it++)
    ok = patchitem(&C, jp, it);
  /* fill the gap before the cold parts and the tail */
  memset(jp->code + hotend, JIT_ARCH_PAD, C.items[0].coff - hotend);
  memset(jp->code + coldend, JIT_ARCH_PAD, codesize - coldend);
  ok = luaJ_codeseal(L, jp->code, codesize) && ok;
  if (!ok) goto done;
  for (pc = 0; pc < n; pc++)
    jp->pcmap[pc] = C.items[C.first[pc]].off;
  for (it = 1; it < C.nitems; it++) {
    int q = C.items[it].pc;
    if (q >= 0 && q < n && C.J.pcinfo[q].post != JIT_ST_NONE &&
        C.items[it].st == C.J.pcinfo[q].post)
      jp->postmap[q] = C.items[it].off;
  }
  jp->start = jp->pcmap[0];
  if (C.probe != NULL) {
    t2probed(&C, jp);
    if (C.probe[n - 1] >= 0 && !isvararg(p))
      jp->start = C.items[C.probe[n - 1]].off;
  }
  if (js->dump) dumpcode(&C, jp, coldend);
  p->jit = jp;
  p->jit_entry = jp->code + C.items[entryit].off;
  jp = NULL;
 done:
  if (jp != NULL) freejp(js, jp);
  free(C.items);
  free(C.first);
  free(C.probe);
  return ok;
}


/*
** Compile 'p' if it is not compiled yet.  Never throws, never runs the
** GC, never allocates through lua_Alloc.  On failure the prototype is
** never tried again, unless there was only no room for an arena.
*/
static int compileproto (lua_State *L, Proto *p) {
  JitState *js = G(L)->jit;
  if (p->jit != NULL) return 1;
  if (js == NULL || !js->on) { p->jithot = JIT_HOT_NEVER; return 0; }
  if (js->arena == NULL) {
    int now = __atomic_load_n(&arenasfreed, __ATOMIC_RELAXED) + 1;
    if (js->noroom == now || !costof(1, arenainit(js))) {
      js->noroom = now;
      p->jithot = 1 << 14;  /* see again later */
      return 0;
    }
  }
  if (!costof(1, compile(L, js, p))) {
    p->jithot = JIT_HOT_NEVER;
    return 0;
  }
  costadd(1, p->jit->codesize);
  p->jithot = 0;
  return 1;
}


/* One closure of each Proto that a call in a region found (up to NFNS): its upvalues
   show what those of others will be.  They are in a table with weak values, which
   'luaJ_own' has */
#define NFNS	64
static void newfns (lua_State *L, void *ud) {
  JitState *js = (JitState *)ud;
  Table *own = luaJ_own(L), *mt, *t = luaH_new(L);
  TValue k, v;
  sethvalue2s(L, L->top.p, t); L->top.p++;
  setpvalue(&k, js);
  luaH_set(L, own, &k, s2v(L->top.p - 1));
  luaC_barrierback(L, obj2gco(own), s2v(L->top.p - 1));
  luaH_resize(L, t, NFNS, 0);
  t->metatable = mt = luaH_new(L);
  luaC_objbarrier(L, t, mt);
  setsvalue(L, &k, G(L)->tmname[TM_MODE]);
  setsvalue(L, &v, G(L)->tmname[TM_DIV]);  /* (a mode with a 'v', never collected) */
  luaH_set(L, mt, &k, &v);
  invalidateTMcache(mt);
}

#define FNAT(p)		((lua_Integer)((uintptr_t)(p) / 64 % NFNS) + 1)
/* 'cl' is one of them; NULL: make the table (nothing is above the frame) */
void luaJ_keepfn (lua_State *L, LClosure *cl) {
  JitState *js = G(L)->jit;
  Table *own = luaJ_own(L), *t = tableof(js, own);
  TValue v;
  if (cl == NULL && own != NULL && t == NULL) {
    ptrdiff_t top = savestack(L, L->top.p);
    if (L->top.p < L->ci->top.p) L->top.p = L->ci->top.p;
    (void)luaD_rawrunprotected(L, newfns, js);
    L->top.p = restorestack(L, top);
  }
  if (cl == NULL || t == NULL) return;
  setclLvalue(L, &v, cl);
  luaH_setint(L, t, FNAT(cl->p), &v);
  luaC_barrierback(L, obj2gco(t), &v);
}

/* that of 'p', or NULL */
LClosure *luaJ_keptfn (lua_State *L, const Proto *p) {
  Table *t = tableof(G(L)->jit, luaJ_own(L));
  TValue v;
  if (t == NULL || luaH_getint(t, FNAT(p), &v) != ctb(LUA_VLCL)) return NULL;
  return clLvalue(&v)->p == p ? clLvalue(&v) : NULL;
}


void luaJ_freeproto_ (lua_State *L, Proto *p) {
  JitState *js = G(L)->jit;
  JitProto *jp = p->jit;
  JitTpl *t;
  p->jit = NULL;
  p->jit_entry = NULL;
  if (js == NULL) return;
  luaJ_t2_depsfree(jp->t2deps);  /* regions that inlined 'p' die with it */
  for (t = jp->tpls; t != NULL && !(G(L)->gcstp & GCSTPCLS); t = t->next) {
    TValue at;  /* the names that 'morekeys' keeps for it */
    Table *own = luaJ_own(L);
    setpvalue(&at, t);
    if (t->base != t && own != NULL && !luaJ_mutated("t1.morekeys.drop"))
      (void)luaH_pset(own, &at, &G(L)->nilvalue);
  }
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


/* back-edge counter underflow in the interpreter ('savedpc' is the jump
   target): compile if needed; can we enter compiled code there now? */
int luaJ_backedge (lua_State *L, CallInfo *ci) {
  Proto *p = ci_func(ci)->p;
  if (p->jit == NULL && !compileproto(L, p))
    return 0;
  p->jithot = 0;
  return (L->hookmask == 0 && ci->u.l.trap == 0);
}


uintptr_t luaJ_run (lua_State *L, CallInfo *ci) {
  Proto *p = ci_func(ci)->p;
  JitProto *jp = p->jit;
  ptrdiff_t pc = ci->u.l.savedpc - p->code;
  lua_assert(jp != NULL);  /* (a signal may just have set a hook) */
  lua_assert(0 <= pc && pc < p->sizecode);
  return luaJ_enter_asm(L, ci, ci->func.p + 1, jp->code +
           ((pc == 0 && (ci->callstatus & CIST_FRESH)) ? jp->start
                                                       : jp->pcmap[pc]));
}


/* The interpreter goes on in 'ci', which may have run compiled code, at 'savedpc'.  If that
   is inside of table constructors, their keys without a value get out of the way: the
   interpreter would leave those that are nil in their places, which changes the order of
   'next' (cases/t2_order.lua) */
void luaJ_halfmade (lua_State *L, CallInfo *ci) {
  const Proto *p = ci_func(ci)->p;
  const JitTpl *t = p->jit != NULL ? p->jit->tpls : NULL;
  int pc = cast_int(ci->u.l.savedpc - p->code);
  for (; t != NULL && !luaJ_mutated("t1.halfmade"); t = t->next) {
    const TValue *o = s2v(ci->func.p + 1 + t->reg);
    if (t->pc < pc && pc <= t->last && ttistable(o))
      luaJ_tplplaces(L, hvalue(o), t, NULL);
  }
}


/* compiled code exited (J_INTERP) before the instruction at savedpc */
void luaJ_interp (lua_State *L, CallInfo *ci) {
  Proto *p = ci_func(ci)->p;
  luaJ_halfmade(L, ci);
  /* (an exit may leave the 'top' of a call before; no instruction reads it) */
  lua_assert(luaP_isIT(*ci->u.l.savedpc) || (cast_void(L->top.p = ci->top.p), 1));
  if (p->jit != NULL) p->jithot = 0;
}


/*
** Tier-2 emitter support (ljit_v.c): stencils, code blocks in the
** arena (RW until sealed) and relocation patching.
*/
const JitStencil *luaJ_stencil (int st) {
  return &jit_stencils[st];
}

unsigned char *luaJ_codealloc (lua_State *L, size_t size) {
  JitState *js = G(L)->jit;
  uint32_t off;
  off = heapalloc(js, 1, size);
  if (off == 0) return NULL;
  if (!opencode(js, off, size)) {
    heapfree(js, off, size);
    return NULL;
  }
  return js->arena + off;
}

int luaJ_codeseal (lua_State *L, unsigned char *code, size_t size) {
  JitState *js = G(L)->jit;
  (void)jit_arch_flush(code, size);
  if (!setprot(js, (uint32_t)(code - js->arena), size, JIT_OS_RX)) {
    js->on = 0;  /* cannot make code executable any more */
    return 0;
  }
  return 1;
}

void luaJ_codefree (struct JitState *js, unsigned char *code, size_t size) {
  heapfree(js, (uint32_t)(code - js->arena), size);
}

/* LUA_JIT_DUMP: append the address range of a region to 'dir/regions.txt',
   so that profilers can attribute samples to it (bench/profile.sh) */
void luaJ_dumpregion (lua_State *L, const void *code, size_t size,
                      const Proto *p, int pc) {
  JitState *js = G(L)->jit;
  char name[512];
  FILE *f;
  if (js->dump == NULL) return;
  snprintf(name, sizeof(name), "%s/regions.txt", js->dump);
  if ((f = fopen(name, "a")) == NULL) return;
  fprintf(f, "t2 %p %lu %s:%d pc %d\n", code, (unsigned long)size,
          p->source ? getstr(p->source) : "?", p->linedefined, pc);
  fclose(f);
}

/* the back-edge or prologue of the candidate 'r' goes to 'to' directly from now
   on, not through its probe (see t2probes) */
void luaJ_t2_relink (JitT2Ref *r, const void *to) {
  JitState *js = r->owner->js;
  JitT2Probe *pr = &r->probe;
  const JitStencil *s;
  size_t size;
  uint32_t off;
  int i;
  if (pr->code == NULL) return;
  s = &jit_stencils[pr->st];
  off = (uint32_t)(pr->code - js->arena);
  size = (size_t)(pr->cold + s->size + s->csize - pr->code);
  if (!opencode(js, off, size))
    return;  /* (as it was; a dead region leaves by itself: tr_room) */
  for (i = 0; i < s->nrel; i++) {
    const JitReloc *R = &jit_strel(s)[i];
    unsigned char *P = (R->offset < s->size ? pr->code : pr->cold) + R->offset;
    if (R->target != JIT_T_HOLE || R->id != pr->hole ||
        (R->offset >= pr->size && R->offset < s->size))
      continue;
    if (!jit_arch_patch(P, R->kind, (uint64_t)(uintptr_t)to +
                                    (uint64_t)(int64_t)R->addend))
      lua_assert(0);  /* (it was patched once with a target as near) */
    else if (P + 4 == (const unsigned char *)to && P + 4 == pr->code + pr->size)
      jit_arch_nopjump(P);  /* a prologue falls into pc 0 again */
  }
  (void)jit_arch_flush(pr->code, size);
  if (!setprot(js, off, size, JIT_OS_RX))
    js->on = 0;
}


/* tier 2 gives the candidate 'r' up: to the loop head or pc 0 */
void luaJ_t2_unprobe (JitT2Ref *r) {
  r->entry = NULL; r->state = T2S_OFF;
  luaJ_t2_relink(r, r->probe.to);
  r->probe.code = NULL;
}


/* generic (tier-1) code address of 'pc' of compiled 'p' */
const void *luaJ_pcaddr (const Proto *p, int pc) {
  return p->jit->code + p->jit->pcmap[pc];
}

const void *luaJ_postaddr (const Proto *p, int pc) {
  return p->jit->code + p->jit->postmap[pc];
}

/* tier-1 items inside a region (see ljit_emit.h) */
const JitPcInfo *luaJ_t1select (const Proto *p) { return p->jit->pi; }

uint64_t luaJ_t1hole (lua_State *L, const Proto *p, int pc, int h) {
  Comp C;
  memset(&C, 0, sizeof(C));
  C.js = G(L)->jit;
  C.J.L = L; C.J.p = (Proto *)(uintptr_t)p;  /* (only read) */
  C.J.code = p->code; C.J.sizecode = p->sizecode;
  C.J.js = C.js; C.J.pcinfo = p->jit->pi;
  C.ksize = ((size_t)p->sizek + 1) * sizeof(TValue);
  return holevalue(&C, p->jit, pc, h);
}

const char *luaJ_stencilname (int st) { return jit_stname(st); }

int luaJ_statson (lua_State *L) {
  return G(L)->jit->stats;
}


#if defined(LUAI_ASSERT) || defined(LUAJ_T2CHECK)
/* failed 'lua_assert' inside a stencil */
l_noret luaJ_h_assertfail (int line) {
  fprintf(stderr, "lua: JIT stencil assertion failed (stencil line %d)\n",
          line);
  abort();
}
#endif

/* }====================================================== */

#endif
