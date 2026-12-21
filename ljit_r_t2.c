/*
** $Id: ljit_r_t2.c $
** Copy-and-patch JIT, tier 2: region selection, type inference,
** register assignment and emission of register-cached numeric loops
** See Copyright Notice in lua.h
**
** Overview (see also ljit_t2.h and ljit_s_t2.c):
** 1. luaJ_t2_select (tier-1 compile time): every innermost loop closed by
**    a JMP back or a FORLOOP whose body only has opcodes tier 2 knows
**    becomes a candidate; the TARGET holes of its tier-1 back-edge go to
**    an out-of-line t2_probe, patched with the address of its JitT2Ref
**    (and patched back to the loop head once the loop is given up).
** 2. luaJ_h_t2enter (first back-edge): the tags of the live frame give
**    the entry types; a forward dataflow over the body computes the type
**    of every slot at every pc (INT, FLT, or UNK = kept in memory); any
**    disagreement at a merge (CONFLICT), any unsupported operand type or
**    too many registers rejects the region for good.
** 3. Every (slot, type) pair used by a register instruction gets one
**    machine register for the whole region.  The code is: entry guards
**    and loads, the body in pc order, the back-edge (trap poll), then
**    out-of-line exit stubs that write back the cached registers of the
**    state of the edge and continue in the generic code of the target
**    pc (or the interpreter, for trap exits with hooks on).
*/

#define ljit_r_t2_c
#define LUA_CORE

#include "lprefix.h"

#include "lua.h"

#include "ljit.h"

#if defined(LUA_USE_JIT)

#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "ldebug.h"
#include "lobject.h"
#include "lopcodes.h"
#include "lstate.h"
#include "ltable.h"
#include "lvm.h"

#include "ljit_emit.h"
#include "ljit_stencils.h"
#include "ljit_t2.h"


LUAJ_HELPER void *luaJ_h_t2enter (lua_State *L, CallInfo *ci, JitT2Ref *r)
                                  LUAJ_COLD;
LUAJ_HELPER void luaJ_h_t2deopt (JitT2Ref *r, int reason);

static void t2_dropdeps (JitT2Proto *tp);


#define T2_MAXBODY	512	/* longest loop body considered */
#define T2_NFREG	7	/* allocatable float registers (F7: scratch) */
#define T2_NIREG	5	/* allocatable integer registers */
#define T2_SCRATCH	7
#define T2_MAXTRIES	4	/* compilations of a region on speculation failures */
#define T2_NRETRY	6	/* compiles retried after a rejection */
/* back-edges before retry 'n': the probe costs about 10 instructions per
   iteration while it counts down (all 6: 64K iterations) */
#define T2_COOLDOWN(n)	(1024u << (n))

/* slot types */
#define TY_UNK		0	/* in memory (any value) */
#define TY_INT		1
#define TY_FLT		2
#define TY_CONFLICT	3

#define isnumty(t)	((t) == TY_INT || (t) == TY_FLT)

/* R2.used: bits 1 << TY_INT, 1 << TY_FLT (pairs in registers), and: */
#define USED_TYPECHK	0x10	/* code depends on the slot's type */


/* process-wide statistics */
static struct {
  unsigned long ncand, ncompiled, nrejected, nentry, ndeopt[T2D_N];
  unsigned long nspill;  /* compiled regions with spilled pairs */
  char lastreject[64];
} t2stats;

static int t2on = -1;  /* LUA_JIT_T2 */


/*
** {======================================================
** Selection (tier-1 compile time)
** =======================================================
*/

static int sj (Instruction i) { return GETARG_sJ(i); }

/* opcodes a region body may contain */
static int supported (OpCode op) {
  switch (op) {
    case OP_MOVE: case OP_LOADI: case OP_LOADF: case OP_LOADK:
    case OP_ADD: case OP_SUB: case OP_MUL: case OP_DIV: case OP_MOD:
    case OP_IDIV: case OP_ADDK: case OP_SUBK: case OP_MULK: case OP_DIVK:
    case OP_MODK: case OP_IDIVK: case OP_ADDI: case OP_BAND: case OP_BOR:
    case OP_BXOR: case OP_BANDK: case OP_BORK: case OP_BXORK: case OP_UNM:
    case OP_SHL: case OP_SHR: case OP_SHLI: case OP_SHRI:
    case OP_MMBIN: case OP_MMBINI: case OP_MMBINK:
    case OP_LT: case OP_LE: case OP_EQ: case OP_LTI: case OP_LEI:
    case OP_GTI: case OP_GEI: case OP_EQI: case OP_EQK: case OP_TEST:
    case OP_JMP: case OP_GETTABLE: case OP_GETI: case OP_SETTABLE:
    case OP_SETI: case OP_GETUPVAL:
      return 1;
    default:
      return 0;
  }
}

/* opcodes a region runs as call-outs (their tier-1 stencil) */
static int callout (OpCode op) {
  switch (op) {
    case OP_CALL: case OP_GETFIELD: case OP_SETFIELD: case OP_GETTABUP:
    case OP_SETTABUP: case OP_SELF: case OP_LEN: case OP_CONCAT:
    case OP_CLOSURE: case OP_SETUPVAL: case OP_POW: case OP_POWK:
    case OP_NOT: case OP_BNOT: case OP_LOADNIL: case OP_LOADTRUE:
    case OP_LOADFALSE: case OP_CLOSE:
      return 1;
    default:
      return 0;
  }
}

/* the instruction at 'pc' can be a call-out: it has a real tier-1
   stencil and no L->top protocol with its neighbours */
static int calloutok (const JitCtx *J, int pc) {
  Instruction i = J->code[pc];
  OpCode op = GET_OPCODE(i);
  if (!callout(op) || J->pcinfo[pc].st == JIT_ST_exit ||
      J->pcinfo[pc].st == JIT_ST_NONE)
    return 0;
  if (op == OP_CALL && (GETARG_B(i) == 0 || GETARG_C(i) == 0)) return 0;
  return 1;
}

/*
** Loop nests: a numeric for loop wholly inside the body (its FORPREP
** and FORLOOP both in it) is part of the region (t2_forprep, inner
** FORLOOP in 'lower').
*/
static int t2_nestok (const Proto *p, int h, int e, int pc) {
  Instruction i = p->code[pc];
  int bx = GETARG_Bx(i);
  if (GET_OPCODE(i) == OP_FORPREP)
    return pc + bx + 1 < e && GET_OPCODE(p->code[pc + bx + 1]) == OP_FORLOOP;
  return pc - bx >= h && GET_OPCODE(p->code[pc - bx]) == OP_FORPREP;
}

static int precheck (const JitCtx *J, int h, int e) {
  const Proto *p = J->p;
  int pc;
  if (h < 0 || h > e || e - h >= T2_MAXBODY) return 0;
  for (pc = h; pc < e; pc++) {
    Instruction i = p->code[pc];
    OpCode op = GET_OPCODE(i);
    if ((op == OP_FORPREP || op == OP_FORLOOP) && t2_nestok(p, h, e, pc) &&
        !luaJ_isoff(J->L, JIT_OFF(T2NEST)))
      continue;
    if (!supported(op) && op != OP_CLOSE &&  /* (dead CLOSEs after breaks) */
        !calloutok(J, pc) &&
        !(op == OP_CALL && GETARG_B(i) >= 1 && GETARG_C(i) == 2))  /* inline? */
      return 0;
    if (op == OP_JMP && pc + 1 + sj(i) <= pc) return 0;  /* inner loop */
  }
  return 1;
}

static int iscmpop (OpCode op) {
  return (op >= OP_EQ && op <= OP_TESTSET);
}


void *luaJ_t2_select (JitCtx *J) {
  const Proto *p = J->p;
  int pc, n = 0;
  JitT2Proto *tp;
  if (t2on < 0) {
    const char *s = getenv("LUA_JIT_T2");
    t2on = !(s != NULL && *s != '\0' && atoi(s) == 0);
  }
  if (!t2on || luaJ_isoff(J->L, JIT_OFF(T2))) return NULL;
  /* count candidates */
  for (pc = 0; pc < J->sizecode; pc++) {
    Instruction i = J->code[pc];
    OpCode op = GET_OPCODE(i);
    int h = -1;
    if (op == OP_FORLOOP) h = pc + 1 - GETARG_Bx(i);
    else if (op == OP_JMP && sj(i) < 0 &&
             !(pc > 0 && iscmpop(GET_OPCODE(J->code[pc - 1]))))
      h = pc + 1 + sj(i);
    if (h >= 0 && precheck(J, h, pc)) n++;
  }
  if (n == 0) return NULL;
  tp = (JitT2Proto *)calloc(1, sizeof(JitT2Proto) +
                               (size_t)(n - 1) * sizeof(JitT2Ref));
  if (tp == NULL) return NULL;
  tp->t1st = (int *)malloc(2 * sizeof(int) * (size_t)J->sizecode);
  if (tp->t1st == NULL) { free(tp); return NULL; }
  for (pc = 0; pc < J->sizecode; pc++) {
    tp->t1st[2 * pc] = J->pcinfo[pc].st;
    tp->t1st[2 * pc + 1] = J->pcinfo[pc].post;
  }
  tp->p = (Proto *)p;
  tp->js = J->js;
  for (pc = 0; pc < J->sizecode; pc++) {
    Instruction i = J->code[pc];
    OpCode op = GET_OPCODE(i);
    int h = -1;
    if (op == OP_FORLOOP) h = pc + 1 - GETARG_Bx(i);
    else if (op == OP_JMP && sj(i) < 0 &&
             !(pc > 0 && iscmpop(GET_OPCODE(J->code[pc - 1]))))
      h = pc + 1 + sj(i);
    if (h >= 0 && precheck(J, h, pc)) {
      JitT2Ref *r = &tp->r[tp->n++];
      r->head = h; r->end = pc;
      r->isfor = (op == OP_FORLOOP);
      r->owner = tp;
      r->state = T2S_NEW;
      /* (the back-edge keeps its tier-1 stencil; ljit.c sends its TARGET
         holes to a t2_probe item) */
      t2stats.ncand++;
      /* (a for loop is entered at its FORPREP too, once compiled: ljit.c
         sends that FORPREP's CONT holes to a t2_fprobe item) */
    }
  }
  return tp;
}


uint64_t luaJ_t2_ref (void *t2, int pc) {
  JitT2Proto *tp = (JitT2Proto *)t2;
  int i;
  if (tp != NULL)
    for (i = 0; i < tp->n; i++)
      if (tp->r[i].end == pc ||
          (tp->r[i].isfor && tp->r[i].head - 1 == pc))  /* (t2_FORPREP) */
        return (uint64_t)(uintptr_t)&tp->r[i];
  lua_assert(0);
  return 0;
}


void luaJ_t2_free (struct JitState *js, void *t2) {
  JitT2Proto *tp = (JitT2Proto *)t2;
  int i, k;
  if (tp == NULL) return;
  t2_dropdeps(tp);
  for (i = 0; i < tp->n; i++) {
    JitT2Ref *r = &tp->r[i];
    t2stats.nentry += r->nentry;
    for (k = 0; k < T2D_N; k++) t2stats.ndeopt[k] += r->ndeopt[k];
    if (r->code) luaJ_codefree(js, r->code, r->codesize);
    while (r->old != NULL) {
      JitT2Old *o = r->old;
      r->old = o->next;
      luaJ_codefree(js, o->code, o->codesize);
      free(o);
    }
  }
  free(tp->t1st);
  free(tp);
}


void luaJ_t2_printstats (void) {
  fprintf(stderr, "[jit] tier2: candidates %lu, compiled %lu, rejected %lu"
          " (last: %s); entries %lu; deopts: miss %lu, arith %lu, "
          "table %lu, type %lu; spilling %lu\n", t2stats.ncand,
          t2stats.ncompiled,
          t2stats.nrejected, t2stats.lastreject[0] ? t2stats.lastreject : "-",
          t2stats.nentry, t2stats.ndeopt[T2D_MISS], t2stats.ndeopt[T2D_ARITH],
          t2stats.ndeopt[T2D_TABLE], t2stats.ndeopt[T2D_TYPE], t2stats.nspill);
}

/* }====================================================== */


/*
** {======================================================
** Region compiler
** =======================================================
*/

/* code references */
enum { K_NEXT, K_ITEM, K_PC, K_EXIT, K_ABS };

typedef struct Ref { int kind; int v; const void *abs; } Ref;

typedef struct T2Item {
  int st;
  Ref cont, target, x0;
  uint32_t ra, rb, a;
  int kc;              /* pool index or -1 */
  uint64_t pc0, pc1;
  uint32_t off, size;
  uint32_t coff;       /* offset of the stencil's cold part */
  /* call-outs: the pc whose tier-1 stencil this is (else -1), and the
     code holes only tier-1 stencils have */
  int t1pc;
  Ref skip, x1, x2, xt, post, entry0;
} T2Item;

/* exit kinds */
enum { EX_GENERIC, EX_INTERP, EX_DEOPT, EX_BACK,
       EX_EDGE };  /* write back the slots of 'state', then pc 'tpc' (or
                     exit 'reason' when >= 0) of the region */

typedef struct Exit {
  int tpc, kind, reason, noflush;
  int item;             /* first item of the stub */
  unsigned char *state; /* [ns] */
} Exit;

typedef struct R2 {
  lua_State *L;
  const Proto *p;
  const Instruction *code;
  JitT2Ref *r;
  int h, e, nb, ns;
  unsigned char *st;    /* in-states [nb][ns] */
  unsigned char *vis;   /* [nb] */
  unsigned char *live;  /* live-in slots [nb][ns] (exits: all live) */
  unsigned char *cur;   /* working state [ns] */
  const unsigned char *obs;  /* observed entry types [ns] */
  StkId base;           /* the live frame (compile time only) */
  LClosure *cl;
  unsigned char *used;  /* [ns]: bit TY_INT/TY_FLT used as register,
                           USED_TYPECHK */
  signed char *ireg, *freg;  /* [ns] register of (slot, INT/FLT) or -1 */
  int emit, mark;
  /* emission */
  T2Item *items; int nitems, maxitems;
  int *pcitem;          /* [nb + 1] */
  Exit *exits; int nexits, maxexits;
  uint64_t *pool; int npool, maxpool;
  const char *why;      /* rejection reason */
  int nomem;            /* 'newexit' failed: some exit reference is bad */
  /* call-outs and guard-loads */
  unsigned char *gpc;   /* [nb]: guard-loads an operand (a deopt point) */
  int retry;            /* rejected on a speculation: compile again later */
  int curpc;            /* instruction being lowered, and its in-state */
  const unsigned char *curin;
  /* inlined calls (t2_inlprep): slots >= nsf are VIRTUAL (registers of
     inlined callees above the caller's frame: never live at exits,
     never loaded or written back) */
  int nsf;              /* caller frame size (p->maxstacksize) */
  const Proto **inl;    /* [nb]: callee inlined at a CALL pc, or NULL */
  unsigned char *amove; /* [nb]: 1 + source slot of an aliased arg MOVE */
  /* spilling: pairs (slot, type) without a register stay typed in memory
     (value and tag always current); results are computed in the scratch
     register of their class and stored */
  unsigned *wcnt;       /* [2 * ns]: weighted uses of (slot, INT/FLT) */
  int iscr, fscr;       /* scratch registers (-1: nothing spilled) */
  int nco;              /* items of call-out write-backs and reloads */
  unsigned char *intr;  /* [nb]: intrinsic CALL kind (t2_intrprep), or 0 */
  int ncall;            /* call-outs that are calls */
  int ncold;            /* calls not inlined: callee not compiled yet */
  /* fixed-node field accesses (t2_xfield; emission only): per pc, a
     call-out (T2X_BAR) or the mode of a fixed access and the lsizenode
     it assumed; the offset and lsizenode of the current access */
  unsigned char *xf, *xlsz;
  uint32_t xoff, xlszc;
} R2;

#define fail(R,msg)	((R)->why = (msg), 0)
#define S(R,pc)		((R)->st + (size_t)((pc) - (R)->h) * (size_t)(R)->ns)
#define inbody(R,pc)	((pc) >= (R)->h && (pc) <= (R)->e)
#define LIVE(R,pc)	((R)->live + (size_t)((pc) - (R)->h) * (size_t)(R)->ns)


static int stidx (const char *fmt, ...) __attribute__((format(printf, 1, 2)));
static int stidx (const char *fmt, ...) {
  char buf[64];
  va_list ap;
  va_start(ap, fmt);
  vsnprintf(buf, sizeof(buf), fmt, ap);
  va_end(ap);
  return luaJ_findstencil(buf);
}


static Ref ref (int kind, int v) { Ref r; r.kind = kind; r.v = v; r.abs = NULL; return r; }


static int newitem (R2 *R, int st) {
  T2Item *it;
  if (st < 0) { R->why = "missing stencil"; return -1; }
  if (R->nitems >= R->maxitems) {
    int n = R->maxitems ? 2 * R->maxitems : 256;
    T2Item *ni = (T2Item *)realloc(R->items, (size_t)n * sizeof(T2Item));
    if (ni == NULL) { R->why = "out of memory"; return -1; }
    R->items = ni; R->maxitems = n;
  }
  it = &R->items[R->nitems];
  memset(it, 0, sizeof(*it));
  it->st = st;
  it->cont = ref(K_NEXT, 0);
  it->target = ref(K_NEXT, 0);
  it->x0 = ref(K_NEXT, 0);
  it->kc = -1;
  it->t1pc = -1;
  return R->nitems++;
}


static int poolk (R2 *R, uint64_t bits) {
  int i;
  for (i = 0; i < R->npool; i++)
    if (R->pool[i] == bits) return i;
  if (R->npool >= R->maxpool) {
    int n = R->maxpool ? 2 * R->maxpool : 16;
    uint64_t *np = (uint64_t *)realloc(R->pool, (size_t)n * sizeof(uint64_t));
    if (np == NULL) return -1;
    R->pool = np; R->maxpool = n;
  }
  R->pool[R->npool] = bits;
  return R->npool++;
}

static int poolf (R2 *R, lua_Number x) {
  uint64_t b; memcpy(&b, &x, 8); return poolk(R, b);
}

static int pooli (R2 *R, lua_Integer x) {
  return poolk(R, (uint64_t)x);
}


/* exit stub for an edge to 'tpc' with state 'state' */
static int newexit (R2 *R, int tpc, int kind, int reason,
                    const unsigned char *state, int noflush) {
  int i;
  Exit *x;
  for (i = 0; i < R->nexits; i++) {
    x = &R->exits[i];
    if (x->tpc == tpc && x->kind == kind && x->reason == reason &&
        x->noflush == noflush && memcmp(x->state, state, (size_t)R->ns) == 0)
      return i;
  }
  if (R->nexits >= R->maxexits) {
    int n = R->maxexits ? 2 * R->maxexits : 16;
    Exit *ne = (Exit *)realloc(R->exits, (size_t)n * sizeof(Exit));
    if (ne == NULL) { R->nomem = 1; return -1; }
    R->exits = ne; R->maxexits = n;
  }
  x = &R->exits[R->nexits];
  x->state = (unsigned char *)malloc((size_t)R->ns);
  if (x->state == NULL) { R->nomem = 1; return -1; }
  memcpy(x->state, state, (size_t)R->ns);
  x->tpc = tpc; x->kind = kind; x->reason = reason; x->noflush = noflush;
  x->item = -1;
  return R->nexits++;
}


/*
** Successor edges: in analysis mode, merge the out-state into the
** successor's in-state (CONFLICT where they differ); in emission mode,
** return the reference for the edge.
*/
static int merge (R2 *R, int tpc, const unsigned char *s) {
  unsigned char *d;
  int k, changed = 0;
  if (!inbody(R, tpc) || R->emit || R->mark) return 0;
  d = S(R, tpc);
  if (!R->vis[tpc - R->h]) {
    memcpy(d, s, (size_t)R->ns);
    R->vis[tpc - R->h] = 2;  /* visited, needs (re)processing */
    return 1;
  }
  for (k = 0; k < R->ns; k++) {
    if (d[k] != s[k] && d[k] != TY_CONFLICT) {
      /* a dead slot is overwritten before any read or exit: its stale
         memory is never observed; a live one is kept in memory, the
         edges that have it in a register write it back ('edge') */
      int nt = TY_UNK;
      if (d[k] != nt) { d[k] = (unsigned char)nt; changed = 1; }
    }
  }
  if (changed) R->vis[tpc - R->h] = 2;
  return changed;
}

static Ref edge0 (R2 *R, int tpc, int isback);

/*
** An edge into the body whose target keeps in memory a live slot the
** source has in a register goes through an EX_EDGE stub that writes it
** back first.
*/
static Ref edge (R2 *R, int tpc, int isback) {
  Ref r = edge0(R, tpc, isback);
  unsigned char m[256];
  int k, any = 0;
  if (!R->emit || !inbody(R, tpc)) return r;
  for (k = 0; k < R->ns; k++) {
    int t = R->cur[k];
    m[k] = TY_UNK;
    if (S(R, tpc)[k] == TY_UNK && LIVE(R, tpc)[k] &&
        ((t == TY_INT && R->ireg[k] >= 0) || (t == TY_FLT && R->freg[k] >= 0))) {
      m[k] = (unsigned char)t;
      any = 1;
    }
  }
  if (!any) return r;
  lua_assert(r.kind == K_PC || r.kind == K_EXIT);
  return ref(K_EXIT, newexit(R, tpc, EX_EDGE, r.kind == K_EXIT ? r.v : -1,
                             m, 0));
}

/* a fall-through edge (the next emitted item is the code of 'tpc'),
   unless it needs a stub */
static int fallthru (R2 *R, int tpc) {
  Ref r = edge(R, tpc, 0);
  if (R->emit && r.kind == K_EXIT) {
    int it = newitem(R, JIT_ST_t2_jmp);
    if (it < 0) return 0;
    R->items[it].target = r;
  }
  return 1;
}

static Ref edge0 (R2 *R, int tpc, int isback) {
  merge(R, tpc, R->cur);
  if (!R->emit) return ref(K_NEXT, 0);
  if (tpc == R->h && isback) {
    /* back-edge stub: poll, then the head.  Its trap exit writes back
       the registers of THIS edge's state: the head state lacks slots
       dead at the head, whose registers are still newer than memory
       (a hook reading them with debug.getlocal must see them) */
    int xi = newexit(R, R->h, EX_INTERP, 0, R->cur, 0);
    return ref(K_EXIT, newexit(R, R->h, EX_BACK, xi, R->cur, 1));
  }
  if (inbody(R, tpc) && tpc != R->h) return ref(K_PC, tpc);
  if (tpc == R->h) return ref(K_PC, tpc);  /* forward into the head? */
  return ref(K_EXIT, newexit(R, tpc, EX_GENERIC, 0, R->cur, 0));
}

/* deopt exit before the current instruction (state 'in') */
static Ref deopt (R2 *R, int pc, int reason, const unsigned char *in) {
  if (!R->emit) return ref(K_NEXT, 0);
  return ref(K_EXIT, newexit(R, pc, EX_DEOPT, reason, in, 0));
}


/*
** Speculation for loads: the type of the value an upvalue holds now, or
** of the elements of the table a GETTABLE/GETI will index (found through
** the last writer of its slot before 'pc' in the body, or the frame).
*/
static int tagtype (lu_byte tag) {
  return tag == LUA_VNUMINT ? TY_INT : tag == LUA_VNUMFLT ? TY_FLT : TY_UNK;
}

static int specup (R2 *R, int up) {
  return tagtype(ttypetag(R->cl->upvals[up]->v.p));
}

static int spectable (R2 *R, int pc, int tslot) {
  const TValue *t = NULL;
  Table *h;
  int q, t0, t1;
  for (q = pc - 1; q >= R->h && t == NULL; q--) {
    Instruction i = R->code[q];
    if (testAMode(GET_OPCODE(i)) && GETARG_A(i) == tslot) {
      if (GET_OPCODE(i) != OP_GETUPVAL) return TY_UNK;
      t = R->cl->upvals[GETARG_B(i)]->v.p;
    }
  }
  if (t == NULL) t = s2v(R->base + tslot);
  if (!ttistable(t)) return TY_UNK;
  h = hvalue(t);
  if (h->asize == 0) return TY_UNK;
  t0 = tagtype(*getArrTag(h, 0));
  t1 = tagtype(*getArrTag(h, h->asize / 2));
  return (t0 == t1) ? t0 : TY_UNK;
}


/* operands */
typedef struct Opnd {
  int isk;            /* constant */
  int mem;            /* spilled: typed in memory, no register (emission) */
  int ty;             /* TY_INT / TY_FLT */
  int slot;
  lua_Integer i; lua_Number n;
} Opnd;

static void def (R2 *R, int slot, int ty);

/* a use or def of the pair (slot, ty) in the mark pass: weight for the
   register assignment (t2_regalloc) */
static int t2_depth (R2 *R, int pc);

static void t2_count (R2 *R, int slot, int ty) {
  unsigned *w = &R->wcnt[2 * slot + (ty == TY_FLT)];
  int d = t2_depth(R, R->curpc);
  if (*w < 0x40000000u) *w += 1u << (3 * (d > 3 ? 3 : d));  /* x8 a level */
}

/* is the pair (slot, ty) spilled (typed in memory, no register)? */
static int t2_spilled (R2 *R, int slot, int ty) {
  return (ty == TY_INT ? R->ireg[slot] : R->freg[slot]) < 0;
}

/* register to compute the value of (slot, ty) into: its own, or the
   scratch register of its class when spilled (stored by t2_dstore) */
static int t2_dreg (R2 *R, int slot, int ty) {
  if (ty == TY_INT) return R->ireg[slot] >= 0 ? R->ireg[slot] : R->iscr;
  return R->freg[slot] >= 0 ? R->freg[slot] : R->fscr;
}

/* after computing (slot, ty) into t2_dreg: store it when spilled */
static int t2_dstore (R2 *R, int slot, int ty) {
  int it;
  if (!R->emit || !t2_spilled(R, slot, ty)) return 1;
  it = newitem(R, ty == TY_INT ? stidx("t2_sti_%d", R->iscr)
                               : stidx("t2_stf_%d", R->fscr));
  if (it < 0) return 0;
  R->items[it].ra = (uint32_t)slot * sizeof(StackValue);
  return 1;
}

/*
** A slot in memory used as a number: speculate the type it held when the
** region was compiled, check it and load it into its register (deopt
** before the instruction when the type differs).  The pc becomes a deopt
** point for liveness (see 'analyze').
*/
static int guardload (R2 *R, int slot) {
  int spec;
  if (slot >= R->nsf) return fail(R, "virtual slot in memory");
  spec = tagtype(ttypetag(s2v(R->base + slot)));
  if (!isnumty(spec)) {  /* (maybe not written yet: try again later) */
    R->retry = 1;
    return fail(R, "non-numeric operand");
  }
  if (R->curin == NULL) return fail(R, "guard outside an instruction");
  R->gpc[R->curpc - R->h] = 1;
  def(R, slot, spec);
  if (R->emit) {
    int it = t2_spilled(R, slot, spec) ?
               newitem(R, spec == TY_INT ? JIT_ST_t2_chki : JIT_ST_t2_chkf) :
             newitem(R, spec == TY_INT ? stidx("t2_ldi_%d", R->ireg[slot])
                                       : stidx("t2_ldf_%d", R->freg[slot]));
    if (it < 0) return 0;
    R->items[it].ra = (uint32_t)slot * sizeof(StackValue);
    R->items[it].x0 = deopt(R, R->curpc, T2D_TYPE, R->curin);
  }
  return 1;
}

static int opreg (R2 *R, Opnd *o, int slot) {
  o->isk = 0; o->slot = slot; o->mem = 0;
  if (R->cur[slot] == TY_UNK && !guardload(R, slot)) return 0;
  o->ty = R->cur[slot];
  if (!isnumty(o->ty)) return fail(R, "non-numeric operand");
  if (R->mark) {
    R->used[slot] |= (unsigned char)(1 << o->ty);
    t2_count(R, slot, o->ty);
  }
  if (R->emit)
    o->mem = (o->ty == TY_INT ? R->ireg[slot] : R->freg[slot]) < 0;
  return 1;
}

static int opk (R2 *R, Opnd *o, const TValue *k) {
  o->isk = 1; o->slot = -1; o->mem = 0;
  if (ttisinteger(k)) { o->ty = TY_INT; o->i = ivalue(k); o->n = cast_num(o->i); }
  else if (ttisfloat(k)) { o->ty = TY_FLT; o->n = fltvalue(k); }
  else return fail(R, "non-numeric constant");
  return 1;
}

static int opimm (Opnd *o, lua_Integer v) {
  o->isk = 1; o->slot = -1; o->mem = 0;
  o->ty = TY_INT; o->i = v; o->n = cast_num(v);
  return 1;
}

static void def (R2 *R, int slot, int ty) {
  R->cur[slot] = (unsigned char)ty;
  if (R->mark && isnumty(ty)) {
    R->used[slot] |= (unsigned char)(1 << ty);
    t2_count(R, slot, ty);
  }
}

/* (a slot <= -2 names the scratch register: t2_cmpmem) */
static int rI (R2 *R, int slot) { return slot <= -2 ? R->iscr : R->ireg[slot]; }
static int rF (R2 *R, int slot) { return slot <= -2 ? R->fscr : R->freg[slot]; }


/* emit 'Fd = src' for any operand */
static int floadf (R2 *R, int d, const Opnd *o) {
  int it;
  if (o->isk) {
    it = newitem(R, stidx("t2_fmov_%d_k", d));
    if (it < 0) return 0;
    R->items[it].kc = poolf(R, o->n);
  }
  else if (o->mem) {  /* spilled */
    it = newitem(R, o->ty == TY_FLT ? stidx("t2_lmf_%d", d)
                                    : stidx("t2_fcvtm_%d", d));
    if (it < 0) return 0;
    R->items[it].ra = (uint32_t)o->slot * sizeof(StackValue);
  }
  else if (o->ty == TY_FLT) {
    if (rF(R, o->slot) == d) return 1;
    it = newitem(R, stidx("t2_fmov_%d_%d", d, rF(R, o->slot)));
  }
  else it = newitem(R, stidx("t2_fcvt_%d_%d", d, rI(R, o->slot)));
  return it >= 0;
}

/* emit 'Fd = Fd op src' */
static int fop (R2 *R, const char *op, int d, const Opnd *o) {
  int it;
  if (o->isk) {
    it = newitem(R, stidx("t2_fop_%s_%d_k", op, d));
    if (it < 0) return 0;
    R->items[it].kc = poolf(R, o->n);
    return 1;
  }
  if (o->mem) {  /* spilled: read from its slot */
    it = newitem(R, stidx("t2_fop_%s_%d_%s", op, d,
                          o->ty == TY_FLT ? "m" : "mi"));
    if (it < 0) return 0;
    R->items[it].rb = (uint32_t)o->slot * sizeof(StackValue);
    return 1;
  }
  if (o->ty == TY_INT) {  /* convert into the scratch register */
    if (newitem(R, stidx("t2_fcvt_%d_%d", T2_SCRATCH, rI(R, o->slot))) < 0)
      return 0;
    return newitem(R, stidx("t2_fop_%s_%d_%d", op, d, T2_SCRATCH)) >= 0;
  }
  return newitem(R, stidx("t2_fop_%s_%d_%d", op, d, rF(R, o->slot))) >= 0;
}

static int iload (R2 *R, int d, const Opnd *o) {
  int it;
  if (o->isk) {
    it = newitem(R, stidx("t2_imov_%d_k", d));
    if (it < 0) return 0;
    R->items[it].kc = pooli(R, o->i);
    return 1;
  }
  if (o->mem) {  /* spilled */
    it = newitem(R, stidx("t2_lmi_%d", d));
    if (it < 0) return 0;
    R->items[it].ra = (uint32_t)o->slot * sizeof(StackValue);
    return 1;
  }
  if (rI(R, o->slot) == d) return 1;
  return newitem(R, stidx("t2_imov_%d_%d", d, rI(R, o->slot))) >= 0;
}

/*
** emit 'slot = src' for a pair (slot, src->ty) (spilled: computed in the
** scratch register, or copied memory to memory, and stored)
*/
static int t2_setslot (R2 *R, int slot, const Opnd *o) {
  int ty = o->ty;
  if (!R->emit) return 1;
  if (o->mem && t2_spilled(R, slot, ty)) {  /* memory to memory */
    int it;
    if (o->slot == slot) return 1;
    it = newitem(R, JIT_ST_t2_movemem);
    if (it < 0) return 0;
    R->items[it].ra = (uint32_t)slot * sizeof(StackValue);
    R->items[it].rb = (uint32_t)o->slot * sizeof(StackValue);
    return 1;
  }
  if (!o->isk && !o->mem && t2_spilled(R, slot, ty)) {  /* store its reg */
    int it = newitem(R, ty == TY_INT ? stidx("t2_sti_%d", rI(R, o->slot))
                                     : stidx("t2_stf_%d", rF(R, o->slot)));
    if (it < 0) return 0;
    R->items[it].ra = (uint32_t)slot * sizeof(StackValue);
    return 1;
  }
  if (ty == TY_INT) { if (!iload(R, t2_dreg(R, slot, ty), o)) return 0; }
  else if (!floadf(R, t2_dreg(R, slot, ty), o)) return 0;
  return t2_dstore(R, slot, ty);
}

/* emit 'slot = -src' */
static int t2_unm (R2 *R, int slot, const Opnd *o) {
  int d;
  if (!R->emit) return 1;
  d = t2_dreg(R, slot, o->ty);
  if (o->ty == TY_INT) {
    if (!iload(R, d, o) || newitem(R, stidx("t2_ineg_%d", d)) < 0) return 0;
  }
  else if (!floadf(R, d, o) || newitem(R, stidx("t2_fneg_%d", d)) < 0)
    return 0;
  return t2_dstore(R, slot, o->ty);
}

/* emit 'Id = Id op src'; returns the item */
static int iop (R2 *R, const char *fmt, const char *op, int d, const Opnd *o) {
  char name[48];
  int it;
  if (o->isk) {
    snprintf(name, sizeof(name), fmt, op);
    it = newitem(R, stidx("%s_%d_k", name, d));
    if (it >= 0) R->items[it].kc = pooli(R, o->i);
    return it;
  }
  snprintf(name, sizeof(name), fmt, op);
  if (o->mem) {  /* spilled: read from its slot */
    it = newitem(R, stidx("%s_%d_m", name, d));
    if (it >= 0) R->items[it].rb = (uint32_t)o->slot * sizeof(StackValue);
    return it;
  }
  return newitem(R, stidx("%s_%d_%d", name, d, rI(R, o->slot)));
}


/* binary arithmetic: R[a] = b op c */
static int arith (R2 *R, int pc, OpCode op, int a, Opnd *b, Opnd *c,
                  const unsigned char *in) {
  const char *name;
  int comm = 0, rt;
  switch (op) {
    case OP_ADD: case OP_ADDK: case OP_ADDI: name = "add"; comm = 1; break;
    case OP_SUB: case OP_SUBK: name = "sub"; break;
    case OP_MUL: case OP_MULK: name = "mul"; comm = 1; break;
    case OP_DIV: case OP_DIVK: name = "div"; break;
    case OP_MOD: case OP_MODK: name = "mod"; break;
    case OP_IDIV: case OP_IDIVK: name = "idiv"; break;
    case OP_BAND: case OP_BANDK: name = "band"; comm = 1; break;
    case OP_BOR: case OP_BORK: name = "bor"; comm = 1; break;
    case OP_BXOR: case OP_BXORK: name = "bxor"; comm = 1; break;
    case OP_SHL: case OP_SHLI: name = "shl"; break;
    case OP_SHR: case OP_SHRI: name = "shr"; break;
    default: return fail(R, "arith op");
  }
  if (strcmp(name, "div") == 0) rt = TY_FLT;
  else if (b->ty == TY_INT && c->ty == TY_INT) rt = TY_INT;
  else if (name[0] == 'b' || (name[0] == 's' && name[1] == 'h') ||
           strcmp(name, "mod") == 0 ||
           strcmp(name, "idiv") == 0)
    return fail(R, "float mod/idiv/bitwise");
  else rt = TY_FLT;
  if (rt == TY_INT && (strcmp(name, "mod") == 0 ||
                       strcmp(name, "idiv") == 0)) {
    if (c->isk && l_castS2U(c->i) + 1u <= 1u)
      return fail(R, "constant divisor 0 or -1");
    if (!c->isk && R->emit) {  /* check before touching any register */
      int it = c->mem ? newitem(R, JIT_ST_t2_idivchk_m)
                      : newitem(R, stidx("t2_idivchk_%d", rI(R, c->slot)));
      if (it < 0) return 0;
      R->items[it].rb = (uint32_t)c->slot * sizeof(StackValue);
      R->items[it].x0 = deopt(R, pc, T2D_ARITH, in);
    }
  }
  def(R, a, rt);
  if (!R->emit) return 1;
  if (rt == TY_INT) {
    int d = t2_dreg(R, a, TY_INT);
    char rname[8];
    if (!b->isk && !b->mem && rI(R, b->slot) == d) { /* d op= c */ }
    else if (!c->isk && !c->mem && rI(R, c->slot) == d) {
      if (comm) { Opnd *t = b; b = c; c = t; }
      else {  /* d = b op d */
        snprintf(rname, sizeof(rname), "r%s", name);
        return iop(R, "t2_iop_%s", rname, d, b) >= 0 &&
               t2_dstore(R, a, TY_INT);
      }
    }
    else if (!iload(R, d, b)) return 0;
    return iop(R, "t2_iop_%s", name, d, c) >= 0 && t2_dstore(R, a, TY_INT);
  }
  else {
    int d = t2_dreg(R, a, TY_FLT);
    if (!b->isk && !b->mem && b->ty == TY_FLT && rF(R, b->slot) == d)
      return fop(R, name, d, c) && t2_dstore(R, a, TY_FLT);
    if (!c->isk && !c->mem && c->ty == TY_FLT && rF(R, c->slot) == d) {
      char rname[8];
      /* a commutative op may swap only when 'b' cannot be a NaN: with two
         NaNs x86 returns the first operand's (sign, payload), as stock */
      if (comm && (b->isk || b->ty == TY_INT))
        return fop(R, name, d, b) && t2_dstore(R, a, TY_FLT);
      snprintf(rname, sizeof(rname), "r%s", name);  /* d = b op d */
      return fop(R, rname, d, b) && t2_dstore(R, a, TY_FLT);
    }
    if (!floadf(R, d, b)) return 0;
    return fop(R, name, d, c) && t2_dstore(R, a, TY_FLT);
  }
}


/*
** Spilled compare operands: the second one is read from its slot (the
** '_m' variants) unless the first is a constant; the others are loaded
** into the scratch register.  Afterwards a spilled 'x' names the scratch
** (x->mem cleared, x->slot left) — see t2_scrslot.
*/
static int t2_cmpmem (R2 *R, int isflt, Opnd *x, Opnd *y) {
  Opnd *ld = NULL;
  if (x->mem) ld = x;
  else if (y->mem && x->isk) ld = y;
  if (ld == NULL) return 1;
  /* (both spilled: 'x' goes to the scratch, 'y' stays in memory) */
  if (isflt) { if (!floadf(R, R->fscr, ld)) return 0; }
  else if (!iload(R, R->iscr, ld)) return 0;
  ld->mem = 0;
  ld->slot = -2 - ld->slot;  /* now names the scratch: see rI/rF */
  return 1;
}

/*
** compare 'x cond y' where cond in lt le eq; the branch goes to 'J'
** when (cond == k), else to pc+2.
*/
static int compare (R2 *R, int pc, const char *cond, Opnd *x, Opnd *y,
                    int k, int J) {
  int isflt, it;
  Ref rj, rn;
  char ax[8], ay[8];
  if (x->ty == TY_INT && y->ty == TY_INT) isflt = 0;
  else if (x->ty == TY_FLT && y->ty == TY_FLT) isflt = 1;
  else if (x->ty == TY_FLT && y->isk && y->ty == TY_INT &&
           y->i >= -((lua_Integer)1 << 53) && y->i <= ((lua_Integer)1 << 53))
    isflt = 1;  /* exact conversion of the constant */
  else if (y->ty == TY_FLT && x->isk && x->ty == TY_INT &&
           x->i >= -((lua_Integer)1 << 53) && x->i <= ((lua_Integer)1 << 53))
    isflt = 1;
  else return fail(R, "mixed int/float compare");
  rj = edge(R, J, J <= pc);
  rn = edge(R, pc + 2, 0);
  if (!R->emit) return 1;
  if (!t2_cmpmem(R, isflt, x, y)) return 0;
  if (x->isk) strcpy(ax, "k");
  else snprintf(ax, sizeof(ax), "%d", isflt ? rF(R, x->slot) : rI(R, x->slot));
  if (y->isk) strcpy(ay, "k");
  else if (y->mem) strcpy(ay, "m");
  else snprintf(ay, sizeof(ay), "%d", isflt ? rF(R, y->slot) : rI(R, y->slot));
  /* TARGET = pc+2 (falls through after the tail is stripped) */
  it = newitem(R, stidx("t2_%ccmp_%s%s_%s_%s", isflt ? 'f' : 'i',
                        k ? "n" : "", cond, ax, ay));
  if (it < 0) return 0;
  R->items[it].target = rn;
  R->items[it].cont = rj;
  if (y->mem) R->items[it].rb = (uint32_t)y->slot * sizeof(StackValue);
  if (x->isk || y->isk) {
    const Opnd *o = x->isk ? x : y;
    R->items[it].kc = isflt ? poolf(R, o->n) : pooli(R, o->i);
  }
  return 1;
}


/*
** {------------------------------------------------------
** Call-outs: the tier-1 stencil of the instruction inside the region
** -------------------------------------------------------
*/

/* slots [*lo, *hi) the call-out at 'pc' may write (memory-typed after) */
static void calloutdefs (R2 *R, int pc, int *lo, int *hi) {
  Instruction i = R->code[pc];
  OpCode op = GET_OPCODE(i);
  int a = GETARG_A(i);
  *lo = a; *hi = a;
  switch (op) {
    case OP_CALL: case OP_CONCAT: *hi = R->ns; break;  /* + temporaries */
    case OP_SELF: *hi = a + 2; break;
    case OP_LOADNIL: *hi = a + GETARG_B(i) + 1; break;
    default: if (testAMode(op)) *hi = a + 1; break;
  }
  if (*hi > R->ns) *hi = R->ns;
}

static int flush (R2 *R, const unsigned char *state);
static int t2_emitroom (R2 *R, Ref x);

/* state of exits that write nothing back (every slot current) */
static const unsigned char nostate[256] = {0};

/* exit to the interpreter before 'tpc' with every slot current */
static Ref xinterp (R2 *R, int tpc) {
  if (tpc < 0 || tpc >= R->p->sizecode) tpc = R->curpc;
  return ref(K_EXIT, newexit(R, tpc, EX_INTERP, 0, nostate, 1));
}

static Ref absref (const void *addr) {
  Ref r; r.kind = K_ABS; r.v = 0; r.abs = addr; return r;
}

/* set the code holes of the tier-1 item 'it' of the call-out at 'pc' */
static void calloutrefs (R2 *R, int it, int pc, Ref cont, Ref post) {
  const Proto *p = R->p;
  Instruction i = R->code[pc];
  OpCode op = GET_OPCODE(i);
  int ext = (op == OP_NEWTABLE || op == OP_LOADKX) ? 1 : 0;
  T2Item *item = &R->items[it];
  item->t1pc = pc;
  item->cont = cont;
  item->post = post;
  if (op >= OP_ADDI && op <= OP_SHR)  /* TARGET: the MMBIN slow path */
    item->target = absref(luaJ_pcaddr(p, pc + 1));
  else
    item->target = xinterp(R, pc);
  item->skip = (pc + 2 + ext < p->sizecode) ?
               absref(luaJ_pcaddr(p, pc + 2 + ext)) : xinterp(R, pc);
  item->x0 = xinterp(R, pc);
  item->x1 = xinterp(R, pc + 1);
  item->x2 = xinterp(R, pc + 2);
  item->xt = xinterp(R, pc);
  item->entry0 = absref(luaJ_pcaddr(p, 0));
}

/* per-pc marks of the fixed-node field accesses (t2_xfield) */
#define T2X_BAR		1	/* a call-out: anything may happen */

static int t2_xalloc (R2 *R) {
  if (R->xf == NULL) {
    R->xf = (unsigned char *)calloc((size_t)R->nb, 1);
    R->xlsz = (unsigned char *)calloc((size_t)R->nb, 1);
    if (R->xf == NULL || R->xlsz == NULL) return 0;
  }
  return 1;
}

/* the instruction at 'pc' is emitted as a call-out */
static int t2_xbar (R2 *R, int pc) {
  if (!R->emit) return 1;
  if (!t2_xalloc(R)) return fail(R, "out of memory");
  R->xf[pc - R->h] = T2X_BAR;
  return 1;
}

/*
** Write back every cached register; run the tier-1 stencil (and its POST
** companion); then reload every typed slot through a guard (deopt after
** the instruction, all slots current) and go on.
*/
static int lowercallout (R2 *R, int pc, const unsigned char *in) {
  OpCode op = GET_OPCODE(R->code[pc]);
  int contpc = (op >= OP_ADDI && op <= OP_SHR) ? pc + 2 : pc + 1;
  int lo, hi, s, it, main, post;
  int st = R->r->owner->t1st[2 * pc], pst = R->r->owner->t1st[2 * pc + 1];
  Ref rn;
  if (!t2_xbar(R, pc)) return 0;
  if (st == JIT_ST_NONE || st == JIT_ST_exit) return fail(R, "call-out stencil");
  calloutdefs(R, pc, &lo, &hi);
  for (s = lo; s < hi; s++) def(R, s, TY_UNK);
  for (s = R->nsf; s < R->ns; s++)  /* (virtual: dead, registers clobbered) */
    R->cur[s] = TY_UNK;
  rn = edge(R, contpc, 0);
  if (!R->emit) return 1;
  it = R->nitems;
  if (!flush(R, in)) return 0;
  R->nco += R->nitems - it;
  if (op == OP_CALL) R->ncall++;
  main = newitem(R, st);
  if (main < 0) return 0;
  post = -1;
  if (pst != JIT_ST_NONE) {
    post = newitem(R, pst);
    if (post < 0) return 0;
  }
  /* (both continue at the reloads, right after them) */
  calloutrefs(R, main, pc, ref(K_ITEM, R->nitems),
              post >= 0 ? ref(K_ITEM, post) : xinterp(R, pc));
  if (post >= 0)
    calloutrefs(R, post, pc, ref(K_ITEM, R->nitems), xinterp(R, pc));
  for (s = 0; s < R->nsf; s++) {
    int t = R->cur[s];
    if (t == TY_INT && R->ireg[s] >= 0)
      it = newitem(R, stidx("t2_ldi_%d", R->ireg[s]));
    else if (t == TY_FLT && R->freg[s] >= 0)
      it = newitem(R, stidx("t2_ldf_%d", R->freg[s]));
    else if (t == TY_INT) it = newitem(R, JIT_ST_t2_chki);
    else if (t == TY_FLT) it = newitem(R, JIT_ST_t2_chkf);
    else continue;
    if (it < 0) return 0;
    R->nco++;
    R->items[it].ra = (uint32_t)s * sizeof(StackValue);
    R->items[it].x0 = ref(K_EXIT, newexit(R, contpc, EX_DEOPT, T2D_TYPE,
                                          nostate, 1));
  }
  if (!t2_emitroom(R, ref(K_EXIT, newexit(R, contpc, EX_DEOPT, T2D_TYPE,
                                          nostate, 1))))
    return 0;
  it = newitem(R, JIT_ST_t2_jmp);
  if (it < 0) return 0;
  R->items[it].target = rn;
  return 1;
}

/*
** The value a MOVE writes into 'slot' is next read by
** a call-out (an argument): the first later instruction of the same
** straight-line code that names 'slot' is a call-out.  Then the value is
** stored straight into the slot (memory-typed), not into a register.
*/
static int feedscallout (R2 *R, int pc, int slot) {
  int q;
  for (q = pc + 1; q < R->e; q++) {
    Instruction i = R->code[q];
    OpCode op = GET_OPCODE(i);
    int a = GETARG_A(i);
    if (op == OP_CALL && R->inl != NULL && R->inl[q - R->h] != NULL)
      return 0;  /* (inlined: reads its arguments from registers) */
    if (op == OP_CALL && R->intr != NULL && R->intr[q - R->h])
      return 0;  /* (intrinsic: reads its argument from a register) */
    if (callout(op)) {
      if (op == OP_CALL)
        return (slot >= a && slot < a + GETARG_B(i));
      return (a == slot || getarg(i, POS_B, SIZE_B) == slot ||
              getarg(i, POS_C, SIZE_C) == slot);
    }
    if (testTMode(op) || op == OP_JMP || op == OP_FORLOOP) return 0;
    if (a == slot || getarg(i, POS_B, SIZE_B) == slot ||
        getarg(i, POS_C, SIZE_C) == slot)
      return 0;
  }
  return 0;
}

/* store the typed value of operand 'o' into 'slot' (memory-typed) */
static int storeslot (R2 *R, int slot, const Opnd *o) {
  int it;
  def(R, slot, TY_UNK);
  if (!R->emit) return 1;
  lua_assert(!o->isk);
  if (o->mem) {  /* spilled: memory to memory */
    if (o->slot == slot) return 1;
    it = newitem(R, JIT_ST_t2_movemem);
    if (it < 0) return 0;
    R->items[it].rb = (uint32_t)o->slot * sizeof(StackValue);
  }
  else if (o->ty == TY_INT) it = newitem(R, stidx("t2_sti_%d", rI(R, o->slot)));
  else it = newitem(R, stidx("t2_stf_%d", rF(R, o->slot)));
  if (it < 0) return 0;
  R->items[it].ra = (uint32_t)slot * sizeof(StackValue);
  return 1;
}

/* }------------------------------------------------------ */


/*
** {======================================================
** Inlining of small Lua leaf functions
**
** A CALL in a region (B != 0, C == 2) whose callee is a Lua closure
** with a straight-line body of arithmetic on its parameters (no calls,
** loops, branches, upvalues, varargs, register divisors) runs inline:
** the callee's register r is the caller's slot A+1+r, exactly as in a
** real call (so the slots the debug API can see as temporaries after
** the call hold what they would hold); slots at or above the caller's
** frame size are VIRTUAL (never live at exits, never written back).
** A guard (t2_chkcl1) checks the Proto of the closure in slot A; and
** t2_chkroom, at region entry and after each call-out, that the real
** call would neither grow the stack nor allocate a CallInfo
** (so skipping it skips no error, no allocation); when it fails the
** region deopts BEFORE the CALL, which then runs in full.  Nothing in
** the inlined body can fail, so there is no deopt inside it.
** Arguments set by 'MOVE A+1+r, src' right before the CALL are ALIASED:
** the MOVE writes the slot in memory only (typed, no register) and the
** callee reads src's register.
** The Proto is identified by address: t2deps disables the region when
** the inlined Proto is freed (luaJ_t2_protofree), so that address is
** never reused under it.
** =======================================================
*/

#define T2_MAXINL	64	/* longest inlined callee */

/* the value a CALL will call: last writer of slot 'fs' before 'cpc' in
   the body (GETUPVAL: the upvalue now; MOVE from a slot the body never
   writes: that slot now), else NULL */
static const TValue *inlvalue (R2 *R, int cpc, int fs) {
  int q;
  for (q = cpc - 1; q >= R->h; q--) {
    Instruction i = R->code[q];
    if (testAMode(GET_OPCODE(i)) && GETARG_A(i) == fs) {
      if (GET_OPCODE(i) == OP_GETUPVAL)
        return R->cl->upvals[GETARG_B(i)]->v.p;
      if (GET_OPCODE(i) == OP_MOVE) {
        int src = GETARG_B(i), k;
        for (k = R->h; k <= R->e; k++) {
          Instruction j = R->code[k];
          if (testAMode(GET_OPCODE(j)) && GETARG_A(j) == src) return NULL;
        }
        return s2v(R->base + src);
      }
      return NULL;
    }
  }
  return NULL;
}

static int inlop (OpCode op) {
  switch (op) {
    case OP_MOVE: case OP_LOADI: case OP_LOADF: case OP_LOADK:
    case OP_ADD: case OP_SUB: case OP_MUL: case OP_DIV:
    case OP_BAND: case OP_BOR: case OP_BXOR: case OP_SHL: case OP_SHR:
    case OP_ADDK: case OP_SUBK: case OP_MULK: case OP_DIVK: case OP_MODK:
    case OP_IDIVK: case OP_BANDK: case OP_BORK: case OP_BXORK:
    case OP_ADDI: case OP_SHRI: case OP_SHLI: case OP_UNM:
    case OP_MMBIN: case OP_MMBINI: case OP_MMBINK:
      return 1;
    default: return 0;  /* (OP_MOD/OP_IDIV: a register divisor deopts) */
  }
}

/* can 'f' be inlined at a call with 'nargs' arguments? */
static int inlok (const Proto *f, int nargs) {
  int q;
  if (f->numparams != nargs || isvararg(f) ||
      f->sizecode > T2_MAXINL || f->sizeupvalues != 0)
    return 0;
  for (q = 0; q < f->sizecode; q++) {
    Instruction i = f->code[q];
    OpCode op = GET_OPCODE(i);
    if (op == OP_RETURN1) return 1;
    if (op == OP_RETURN)
      return (GETARG_B(i) == 2 && !GETARG_k(i));
    if (!inlop(op)) return 0;
  }
  return 0;
}

/* does the body of 'f' (to its return) write register 'r'? */
static int inlwrites (const Proto *f, int r) {
  int q;
  for (q = 0; q < f->sizecode; q++) {
    Instruction i = f->code[q];
    OpCode op = GET_OPCODE(i);
    if (op == OP_RETURN1 || op == OP_RETURN) break;
    if (testAMode(op) && GETARG_A(i) == r) return 1;
  }
  return 0;
}

static int iscallcand (Instruction i) {
  return (GET_OPCODE(i) == OP_CALL && GETARG_B(i) >= 1 && GETARG_C(i) == 2);
}

/* does a branch of the body land in (lo, hi]? */
static int jumpsinto (R2 *R, int lo, int hi) {
  int pc;
  for (pc = R->h; pc <= R->e; pc++) {
    Instruction i = R->code[pc];
    OpCode op = GET_OPCODE(i);
    int t;
    if (op == OP_JMP) t = pc + 1 + GETARG_sJ(i);
    else if (iscmpop(op) && pc + 1 <= R->e)  /* the jump is pc + 1 */
      continue;
    else if (op == OP_FORLOOP) t = pc + 1 - GETARG_Bx(i);
    else if (op == OP_FORPREP) t = pc + GETARG_Bx(i) + 2;
    else continue;
    if (t > lo && t <= hi) return 1;
  }
  return 0;
}

/* pre-pass over the body (before the dataflow): find the inlined calls
   and the aliased arg MOVEs; returns the extended frame size or -1 */
static int t2_inlprep (R2 *R) {
  int pc, ns = R->nsf;
  for (pc = R->h; pc <= R->e; pc++) {
    Instruction i = R->code[pc];
    int A, nargs, r, win = 1;
    const TValue *fv;
    const Proto *f;
    if (!iscallcand(i) || luaJ_isoff(R->L, JIT_OFF(T2INLINE))) continue;
    if (R->inl == NULL) {
      R->inl = (const Proto **)calloc((size_t)R->nb, sizeof(Proto *));
      R->amove = (unsigned char *)calloc((size_t)R->nb, 1);
      if (R->inl == NULL || R->amove == NULL) return fail(R, "out of memory") - 1;
    }
    A = GETARG_A(i); nargs = GETARG_B(i) - 1;
    /* (a call that cannot be inlined stays a call-out: inl[] NULL) */
    fv = inlvalue(R, pc, A);
    if (fv == NULL || !ttisLclosure(fv)) continue;
    f = clLvalue(fv)->p;
    if (!inlok(f, nargs)) continue;
    /* compiled, so that freeing it calls luaJ_t2_protofree */
    /* (not compiled yet: try again later, once tier 1 has compiled it
       from a live frame; compiling it here, without type hints, gives it
       slower tier-1 code for all its other calls) */
    if (f->jit == NULL) { R->ncold++; continue; }
    if (A + 1 + f->maxstacksize > 255) continue;
    R->inl[pc - R->h] = f;
    if (A + 1 + f->maxstacksize > ns) ns = A + 1 + f->maxstacksize;
    /* the arguments set by MOVEs from slots below A, in a block */
    if (pc - nargs < R->h || jumpsinto(R, pc - nargs, pc)) win = 0;
    for (r = 0; win && r < nargs; r++) {
      Instruction m = R->code[pc - nargs + r];
      if (GET_OPCODE(m) != OP_MOVE || GETARG_A(m) != A + 1 + r ||
          GETARG_B(m) >= A)
        win = 0;
    }
    for (r = 0; win && r < nargs; r++)
      if (!inlwrites(f, r))
        R->amove[pc - nargs + r - R->h] =
          (unsigned char)(1 + GETARG_B(R->code[pc - nargs + r]));
  }
  return ns;
}

/* an aliased arg MOVE: typed copy into the slot's memory only (and into
   its register too, if the slot has one for that type elsewhere) */
static int t2_argmove (R2 *R, int pc) {
  Instruction i = R->code[pc];
  int a = GETARG_A(i), bs = GETARG_B(i);
  int t;
  Opnd b;
  if (!opreg(R, &b, bs)) return 0;
  t = b.ty;  /* (after a guard-load of a slot in memory: its type) */
  R->cur[a] = (unsigned char)t;  /* (no register use) */
  if (R->emit) {
    int it = b.mem ? newitem(R, JIT_ST_t2_movemem) :
             newitem(R, t == TY_INT ? stidx("t2_sti_%d", rI(R, bs))
                                    : stidx("t2_stf_%d", rF(R, bs)));
    if (it < 0) return 0;
    R->items[it].ra = (uint32_t)a * sizeof(StackValue);
    R->items[it].rb = (uint32_t)bs * sizeof(StackValue);
    if (t == TY_INT && rI(R, a) >= 0) { if (!iload(R, rI(R, a), &b)) return 0; }
    else if (t == TY_FLT && rF(R, a) >= 0 && !floadf(R, rF(R, a), &b))
      return 0;
  }
  if (!fallthru(R, pc + 1)) return 0;
  return 1;
}

/* callee register 'r' of the inlined CALL at 'cpc' as a slot */
static int inlslot (R2 *R, int cpc, int r) {
  Instruction ci = R->code[cpc];
  int A = GETARG_A(ci), nargs = GETARG_B(ci) - 1;
  if (r < nargs && R->amove[cpc - nargs + r - R->h])
    return R->amove[cpc - nargs + r - R->h] - 1;
  return A + 1 + r;
}

/*
** The invariant half of the inline guard (see t2_chkroom in ljit_s_t2.c)
** at region entry and after every call-out, for the highest slot any
** inlined call of the region needs; 'x' is the exit when it fails.
*/
static int t2_emitroom (R2 *R, Ref x) {
  int pc, room = 0, it;
  if (R->inl == NULL) return 1;
  for (pc = R->h; pc <= R->e; pc++) {
    const Proto *f = R->inl[pc - R->h];
    Instruction ci = R->code[pc];
    int top;
    if (f == NULL) continue;
    top = GETARG_A(ci) + GETARG_B(ci) + f->maxstacksize;  /* A+1+nargs+fs */
    if (top > room) room = top;
  }
  if (room == 0) return 1;
  it = newitem(R, JIT_ST_t2_chkroom);
  if (it < 0) return 0;
  R->items[it].rb = (uint32_t)room * sizeof(StackValue);
  R->items[it].pc1 = (uint64_t)(uintptr_t)R->r;  /* (enabled?) */
  R->items[it].x0 = x;
  return 1;
}

static int t2_inline (R2 *R, int pc, const unsigned char *in) {
  Instruction ci = R->code[pc];
  int A = GETARG_A(ci);
  const Proto *f = (R->inl != NULL) ? R->inl[pc - R->h] : NULL;
  int q;
  if (f == NULL) return fail(R, "call");
  if (R->cur[A] != TY_UNK) return fail(R, "call: cached callee");
  if (R->emit) {  /* (the rest of the guard: t2_emitroom) */
    int it = newitem(R, JIT_ST_t2_chkcl1);
    if (it < 0) return 0;
    R->items[it].ra = (uint32_t)A * sizeof(StackValue);
    R->items[it].pc0 = (uint64_t)(uintptr_t)f;
    R->items[it].x0 = deopt(R, pc, T2D_TYPE, in);
  }
  for (q = 0; q < f->sizecode; q++) {
    Instruction i = f->code[q];
    OpCode op = GET_OPCODE(i);
    int a = inlslot(R, pc, GETARG_A(i));
    Opnd b, c;
    switch (op) {
      case OP_MOVE: {
        if (!opreg(R, &b, inlslot(R, pc, GETARG_B(i)))) return 0;
        def(R, a, b.ty);
        if (!t2_setslot(R, a, &b)) return 0;
        break;
      }
      case OP_LOADI: case OP_LOADF: case OP_LOADK: {
        if (op == OP_LOADK) { if (!opk(R, &b, &f->k[GETARG_Bx(i)])) return 0; }
        else { opimm(&b, GETARG_sBx(i)); if (op == OP_LOADF) b.ty = TY_FLT; }
        def(R, a, b.ty);
        if (!t2_setslot(R, a, &b)) return 0;
        break;
      }
      case OP_ADD: case OP_SUB: case OP_MUL: case OP_DIV:
      case OP_BAND: case OP_BOR: case OP_BXOR: case OP_SHL: case OP_SHR:
        if (!opreg(R, &b, inlslot(R, pc, GETARG_B(i))) ||
            !opreg(R, &c, inlslot(R, pc, GETARG_C(i))))
          return 0;
        goto doarith;
      case OP_ADDK: case OP_SUBK: case OP_MULK: case OP_DIVK: case OP_MODK:
      case OP_IDIVK: case OP_BANDK: case OP_BORK: case OP_BXORK:
        if (!opreg(R, &b, inlslot(R, pc, GETARG_B(i))) ||
            !opk(R, &c, &f->k[GETARG_C(i)]))
          return 0;
        if ((op == OP_BANDK || op == OP_BORK || op == OP_BXORK) &&
            c.ty != TY_INT)
          return fail(R, "bitwise float constant");
        goto doarith;
      case OP_SHLI:
        if (!opreg(R, &c, inlslot(R, pc, GETARG_B(i)))) return 0;
        opimm(&b, GETARG_sC(i));
        goto doarith;
      case OP_ADDI: case OP_SHRI:
        if (!opreg(R, &b, inlslot(R, pc, GETARG_B(i)))) return 0;
        opimm(&c, GETARG_sC(i));
      doarith:
        /* (no register divisor: arith emits no deopt here) */
        if (!arith(R, pc, op, a, &b, &c, in)) return 0;
        q++;  /* skip the MMBIN* */
        break;
      case OP_UNM:
        if (!opreg(R, &b, inlslot(R, pc, GETARG_B(i)))) return 0;
        def(R, a, b.ty);
        if (!t2_unm(R, a, &b)) return 0;
        break;
      case OP_RETURN1: case OP_RETURN:  /* the result goes to slot A */
        if (!opreg(R, &b, a)) return 0;
        def(R, A, b.ty);
        if (!t2_setslot(R, A, &b)) return 0;
        if (!fallthru(R, pc + 1)) return 0;
        return 1;
      default:
        return fail(R, "call: opcode");
    }
  }
  return fail(R, "call: no return");
}


/* regions with inlined Protos (to disable when one is freed) */
typedef struct T2Dep { const Proto *f; JitT2Ref *r; } T2Dep;
static T2Dep *t2deps;
static int nt2deps, maxt2deps;

static int t2_adddeps (R2 *R) {
  int pc;
  if (R->inl == NULL) return 1;
  for (pc = R->h; pc <= R->e; pc++) {
    const Proto *f = R->inl[pc - R->h];
    if (f == NULL) continue;
    if (nt2deps >= maxt2deps) {
      int n = maxt2deps ? 2 * maxt2deps : 16;
      T2Dep *nd = (T2Dep *)realloc(t2deps, (size_t)n * sizeof(T2Dep));
      if (nd == NULL) return fail(R, "out of memory");
      t2deps = nd; maxt2deps = n;
    }
    t2deps[nt2deps].f = f;
    t2deps[nt2deps].r = R->r;
    nt2deps++;
  }
  return 1;
}

/* the regions of 'tp' are being freed */
static void t2_dropdeps (JitT2Proto *tp) {
  int i = 0;
  while (i < nt2deps) {
    if (t2deps[i].r >= &tp->r[0] && t2deps[i].r < &tp->r[tp->n])
      t2deps[i] = t2deps[--nt2deps];
    else i++;
  }
}

/* 'f' is being freed: disable the regions that inlined it */
void luaJ_t2_protofree (Proto *f) {
  int i = 0;
  while (i < nt2deps) {
    if (t2deps[i].f == f) {
      t2deps[i].r->entry = NULL;
      t2deps[i].r->state = T2S_OFF;
      t2deps[i].r->dead = 1;  /* (its old code may still run: see chkcl) */
      t2deps[i] = t2deps[--nt2deps];
    }
    else i++;
  }
}

/* }====================================================== */


/*
** {======================================================
** Fields with constant short-string keys, and intrinsic calls
**
** GETFIELD/GETTABUP of a key present in the table (as observed when the
** region is compiled) load it typed into a register (int/float, the
** type it had) or untyped into the slot; SETFIELD/SETTABUP over a
** present non-nil value store a register, a numeric constant or a
** slot.  The table is never cached (memory-typed slot or upvalue).  The
** stencils (ljit_s_t2.c) use the site's tier-1 node cache and deopt
** before the instruction on any other case (no table, key absent or
** nil, other type), where the generic code does the full work.
** A CALL (B == 2, C == 2) whose callee is observed to be math.sqrt (or
** math.abs on a float) computes it on registers behind a guard on the
** callee's identity (t2_chkcf, deopt before the CALL).
** =======================================================
*/

/* (lmathlib.c; declared there too in the amalgamation) */
#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wredundant-decls"
LUAI_FUNC int luaJ_math_abs (lua_State *L);
LUAI_FUNC int luaJ_math_sqrt (lua_State *L);
#pragma GCC diagnostic pop

/* the value slot 'slot' is expected to hold before 'pc' (speculation
   only; every use is guarded): its last writer in the body when that is
   an upvalue, a field or a copy, else the slot in the live frame */
static const TValue *t2_specval (R2 *R, int pc, int slot, int depth) {
  int q;
  if (depth > 4) return NULL;
  for (q = pc - 1; q >= R->h; q--) {
    Instruction i = R->code[q];
    OpCode op = GET_OPCODE(i);
    const TValue *t = NULL, *kk;
    if (!testAMode(op) || GETARG_A(i) != slot) continue;
    switch (op) {
      case OP_GETUPVAL: return R->cl->upvals[GETARG_B(i)]->v.p;
      case OP_MOVE: return t2_specval(R, q, GETARG_B(i), depth + 1);
      case OP_GETTABUP: t = R->cl->upvals[GETARG_B(i)]->v.p; break;
      case OP_GETFIELD: t = t2_specval(R, q, GETARG_B(i), depth + 1); break;
      default: q = R->h; continue;  /* (the frame's value) */
    }
    kk = &R->p->k[GETARG_C(i)];
    if (t == NULL || !ttistable(t) || !ttisshrstring(kk)) return NULL;
    return luaH_Hgetshortstr(hvalue(t), tsvalue(kk));
  }
  if (slot >= R->nsf) return NULL;
  return s2v(R->base + slot);
}

/*
** Fixed-node field access (emission of a GETFIELD/SETFIELD at 'pc' on
** the table in slot 'ts', speculated 'tv', short-string key 'kk'): the
** key's node offset in 'tv' is baked into the stencil (t2_x*, see
** ljit_s_t2.c).  Mode 't' checks the table (tag, lsizenode) and the key
** at that node; inside a straight-line span (no branch lands in it, no
** call-out, no write of slot 'ts'), a later access to the same slot
** value needs no table check (mode 'k': key only) and a later access to
** the same key no check at all (mode 'b').  Nothing a region runs
** outside call-outs can move a key: specialized field stores only
** overwrite present values (no insertion, no rehash), array stores stay
** inside the array part; values are never cached (each access loads or
** stores memory and loads check the value tag), so stores through
** other slots that alias the same table are seen.  Returns the mode
** (R->xoff, R->xlszc: the offset and lsizenode), or 0 for the generic
** field stencils.
*/
static int t2_xfield (R2 *R, int pc, int ts, const TValue *kk,
                      const TValue *tv) {
  Table *h = hvalue(tv);
  const TValue *fv = luaH_Hgetshortstr(h, tsvalue(kk));
  const char *nb = (const char *)h->node;
  size_t off;
  int q, mode = 't';
  if (isdummy(h) || (const char *)fv < nb ||
      (const char *)fv >= (const char *)(h->node + sizenode(h)))
    return 0;
  off = (size_t)((const char *)fv - nb);
  if (off % sizeof(Node) != 0 || off >= 0x40000000u) return 0;
  if (!t2_xalloc(R)) return 0;
  for (q = pc - 1; q >= R->h; q--) {
    Instruction i = R->code[q];
    OpCode op = GET_OPCODE(i);
    int lo, hi, qa = GETARG_A(i);
    if (R->xf[q - R->h] == T2X_BAR || jumpsinto(R, q, pc)) break;
    if (op == OP_FORPREP || op == OP_FORLOOP) { lo = qa; hi = qa + 4; }
    else calloutdefs(R, q, &lo, &hi);
    if (ts >= lo && ts < hi) break;  /* (written after its own read) */
    if (R->xf[q - R->h] > T2X_BAR && R->xlsz[q - R->h] == h->lsizenode &&
        (op == OP_GETFIELD ? GETARG_B(i) : qa) == ts) {
      lua_assert(op == OP_GETFIELD || op == OP_SETFIELD);
      if (tsvalue(&R->p->k[op == OP_GETFIELD ? GETARG_C(i) : GETARG_B(i)]) ==
          tsvalue(kk)) {
        mode = 'b';
        break;
      }
      mode = 'k';
    }
  }
  R->xf[pc - R->h] = (unsigned char)mode;
  R->xlsz[pc - R->h] = h->lsizenode;
  R->xoff = (uint32_t)off;
  R->xlszc = h->lsizenode;
  return mode;
}

/* the stencil of a field access: 't2_<pre><op>[_<opnd>]', or with a
   fixed node (mode 'xm') 't2_x<op>[_<opnd>]_<xm>' */
static int t2_fstidx (int xm, const char *pre, const char *op, int opnd) {
  char o[16];
  if (opnd == -2) strcpy(o, "_k");
  else if (opnd >= 0) snprintf(o, sizeof(o), "_%d", opnd);
  else o[0] = '\0';
  if (xm) return stidx("t2_x%s%s_%c", op, o, xm);
  return stidx("t2_%s%s%s", pre, op, o);
}

static int t2_field (R2 *R, int pc, const unsigned char *in) {
  const Proto *p = R->p;
  Instruction i = R->code[pc];
  OpCode op = GET_OPCODE(i);
  int a = GETARG_A(i);
  int isget = (op == OP_GETFIELD || op == OP_GETTABUP);
  int isup = (op == OP_GETTABUP || op == OP_SETTABUP);
  int ts = isup ? -1 : isget ? GETARG_B(i) : a;  /* table slot */
  const TValue *kk = &p->k[isget ? GETARG_C(i) : GETARG_B(i)];
  const TValue *tv, *fv;
  const char *pre = isup ? "u" : "f";
  uint64_t cache;
  int it = -1, xm = 0;
  if (isup) tv = R->cl->upvals[isget ? GETARG_B(i) : a]->v.p;
  else tv = t2_specval(R, pc, ts, 0);
  if (luaJ_isoff(R->L, JIT_OFF(T2FIELD)) ||
      !ttisshrstring(kk) || tv == NULL || !ttistable(tv) ||
      (ts >= 0 && R->cur[ts] != TY_UNK) ||
      !luaJ_t1hole(p, pc, JIT_HOLE_NCACHE, &cache))
    return lowercallout(R, pc, in);
  fv = luaH_Hgetshortstr(hvalue(tv), tsvalue(kk));
  if (ttisnil(fv)) return lowercallout(R, pc, in);
  if (R->emit && !isup && !luaJ_isoff(R->L, JIT_OFF(T2FIXED)))
    xm = t2_xfield(R, pc, ts, kk, tv);
  if (isget) {
    int spec = tagtype(ttypetag(fv));
    def(R, a, spec);
    if (R->emit) {
      /* (spilled: into the scratch register, then stored) */
      if (spec == TY_INT)
        it = newitem(R, t2_fstidx(xm, pre, "geti", t2_dreg(R, a, spec)));
      else if (spec == TY_FLT)
        it = newitem(R, t2_fstidx(xm, pre, "getf", t2_dreg(R, a, spec)));
      else it = newitem(R, t2_fstidx(xm, pre, "getm", -1));
      if (it < 0) return 0;
      R->items[it].ra = (uint32_t)a * sizeof(StackValue);
      if (isup) R->items[it].a = (uint32_t)GETARG_B(i);
      else R->items[it].rb = (uint32_t)ts * sizeof(StackValue);
    }
  }
  else {
    int cs = GETARG_C(i), vt;
    Opnd c;
    if (GETARG_k(i)) {
      if (!ttisnumber(&p->k[cs])) return lowercallout(R, pc, in);
      opk(R, &c, &p->k[cs]);
      vt = c.ty;
    }
    else {
      vt = R->cur[cs];
      if (vt == TY_CONFLICT) return lowercallout(R, pc, in);
      if (isnumty(vt) && !opreg(R, &c, cs)) return 0;
      c.isk = 0;
      /* (spilled: the slot is current, store it as a value in memory) */
      if (isnumty(vt) && R->emit && c.mem) vt = TY_UNK;
    }
    if (R->emit) {
      if (c.isk)
        it = newitem(R, t2_fstidx(xm, pre, vt == TY_INT ? "seti" : "setf", -2));
      else if (vt == TY_INT) it = newitem(R, t2_fstidx(xm, pre, "seti", rI(R, cs)));
      else if (vt == TY_FLT) it = newitem(R, t2_fstidx(xm, pre, "setf", rF(R, cs)));
      else it = newitem(R, t2_fstidx(xm, pre, "setm", -1));
      if (it < 0) return 0;
      if (c.isk)
        R->items[it].kc = vt == TY_INT ? pooli(R, c.i) : poolf(R, c.n);
      if (isup) R->items[it].a = (uint32_t)a;
      else R->items[it].ra = (uint32_t)a * sizeof(StackValue);
      R->items[it].rb = (uint32_t)cs * sizeof(StackValue);
    }
  }
  if (R->emit) {
    R->items[it].pc0 = (uint64_t)(uintptr_t)tsvalue(kk);
    R->items[it].pc1 = cache;
    if (xm) {  /* (fixed node: A = its offset, PC1 = lsizenode) */
      R->items[it].a = R->xoff;
      R->items[it].pc1 = R->xlszc;
    }
    R->items[it].x0 = deopt(R, pc, T2D_TABLE, in);
    if (isget && isnumty(R->cur[a]) && !t2_dstore(R, a, R->cur[a])) return 0;
  }
  return fallthru(R, pc + 1);
}

/* the intrinsic a CALL at 'pc' is expected to call (0: none, 1: sqrt,
   2: abs) */
static int t2_intrkind (R2 *R, int pc) {
  Instruction i = R->code[pc];
  const TValue *fv;
  if (GET_OPCODE(i) != OP_CALL || GETARG_B(i) != 2 || GETARG_C(i) != 2)
    return 0;
  fv = t2_specval(R, pc, GETARG_A(i), 0);
  if (fv == NULL || !ttislcf(fv)) return 0;
  if (fvalue(fv) == luaJ_math_sqrt) return 1;
  if (fvalue(fv) == luaJ_math_abs) return 2;
  return 0;
}

/* pre-pass: mark the intrinsic CALLs (their argument MOVEs then feed a
   register, see feedscallout) */
static int t2_intrprep (R2 *R) {
  int pc;
  if (luaJ_isoff(R->L, JIT_OFF(T2INTR))) return 1;  /* none */
  for (pc = R->h; pc <= R->e; pc++) {
    int k;
    if (R->inl != NULL && R->inl[pc - R->h] != NULL) continue;
    k = t2_intrkind(R, pc);
    if (k == 0) continue;
    if (R->intr == NULL) {
      R->intr = (unsigned char *)calloc((size_t)R->nb, 1);
      if (R->intr == NULL) return fail(R, "out of memory");
    }
    R->intr[pc - R->h] = (unsigned char)k;
  }
  return 1;
}

static int t2_intrinsic (R2 *R, int pc, const unsigned char *in) {
  Instruction i = R->code[pc];
  int A = GETARG_A(i), k = R->intr[pc - R->h];
  int t = R->cur[A + 1];
  Opnd b;
  if (R->cur[A] != TY_UNK || t == TY_CONFLICT ||
      (t == TY_UNK && (A + 1 >= R->nsf ||
                       !isnumty(tagtype(ttypetag(s2v(R->base + A + 1)))))))
    return lowercallout(R, pc, in);
  if (k == 2 && (t == TY_INT || (t == TY_UNK &&
                 ttisinteger(s2v(R->base + A + 1)))))
    return lowercallout(R, pc, in);  /* (integer abs) */
  if (R->emit) {
    int it = newitem(R, JIT_ST_t2_chkcf);
    if (it < 0) return 0;
    R->items[it].ra = (uint32_t)A * sizeof(StackValue);
    R->items[it].pc0 = (uint64_t)(uintptr_t)(k == 1 ? luaJ_math_sqrt
                                                     : luaJ_math_abs);
    R->items[it].x0 = deopt(R, pc, T2D_TYPE, in);
  }
  if (!opreg(R, &b, A + 1)) return 0;
  def(R, A, TY_FLT);
  if (R->emit) {
    int d = t2_dreg(R, A, TY_FLT);  /* (spilled: scratch, then stored) */
    if (!floadf(R, d, &b)) return 0;
    if (newitem(R, stidx(k == 1 ? "t2_fsqrt_%d" : "t2_fabs_%d", d)) < 0)
      return 0;
    if (!t2_dstore(R, A, TY_FLT)) return 0;
  }
  return fallthru(R, pc + 1);
}

/* }====================================================== */


/*
** {======================================================
** Loop nests: integer for loops inside the region's body
**
** FORPREP: init, limit and step must be integers (else the region is
** rejected); their registers are stored, t2_forprep (ljit_s_t2.c) does
** lvm.c's 'forprep' in memory (step 0: deopt before the FORPREP, where
** the generic code raises the error; loop skipped: TARGET with the
** slots unchanged, as lvm.c), and the count and the control variable
** are loaded into their registers.  The step (slot A+1) stays in memory:
** the FORLOOP stencils read it there and the body never writes it.
** The inner FORLOOP is the t2_forloop stencil (it polls the trap, exit
** to the interpreter at the inner head with every register written back).
** =======================================================
*/

static int t2_forprep (R2 *R, int pc, const unsigned char *in) {
  Instruction i = R->code[pc];
  int a = GETARG_A(i), k, it;
  Opnd o[3];
  Ref rs;
  if (!inbody(R, pc + GETARG_Bx(i) + 1) || pc + GETARG_Bx(i) + 1 >= R->e)
    return fail(R, "for loop not nested");
  for (k = 0; k < 3; k++) {
    if (R->cur[a + k] == TY_CONFLICT) return fail(R, "conflict");
    if (!opreg(R, &o[k], a + k)) return 0;
    if (o[k].ty != TY_INT) return fail(R, "inner for-loop types");
  }
  if (R->emit) {  /* registers to memory (spilled: already there) */
    for (k = 0; k < 3; k++) {
      if (o[k].mem) continue;
      it = newitem(R, stidx("t2_sti_%d", rI(R, a + k)));
      if (it < 0) return 0;
      R->items[it].ra = (uint32_t)(a + k) * sizeof(StackValue);
    }
  }
  rs = edge(R, pc + GETARG_Bx(i) + 2, 0);  /* (skipped: slots unchanged) */
  if (R->emit) {
    it = newitem(R, JIT_ST_t2_forprep);
    if (it < 0) return 0;
    R->items[it].ra = (uint32_t)a * sizeof(StackValue);
    R->items[it].target = rs;
    R->items[it].x0 = deopt(R, pc, T2D_ARITH, in);
  }
  def(R, a + 1, TY_UNK);  /* the step, in memory */
  def(R, a, TY_INT);      /* the count */
  def(R, a + 2, TY_INT);  /* the control variable */
  if (R->emit) {
    for (k = 0; k < 3; k += 2) {
      if (t2_spilled(R, a + k, TY_INT)) return fail(R, "spilled inner loop");
      it = newitem(R, stidx("t2_lmi_%d", rI(R, a + k)));
      if (it < 0) return 0;
      R->items[it].ra = (uint32_t)(a + k) * sizeof(StackValue);
    }
  }
  return fallthru(R, pc + 1);
}

static int t2_innerloop (R2 *R, int pc) {
  Instruction i = R->code[pc];
  int a = GETARG_A(i), h2 = pc + 1 - GETARG_Bx(i);
  Ref rb, rx;
  if (h2 <= R->h || GET_OPCODE(R->code[h2 - 1]) != OP_FORPREP)
    return fail(R, "inner FORLOOP");
  if (R->cur[a] != TY_INT || R->cur[a + 2] != TY_INT ||
      R->cur[a + 1] != TY_UNK)
    return fail(R, "inner for-loop types");
  if (R->mark) {
    R->used[a] |= 1 << TY_INT;
    R->used[a + 2] |= 1 << TY_INT;
  }
  rb = edge(R, h2, 0);  /* the stencil polls */
  rx = edge(R, pc + 1, 0);
  if (R->emit) {
    int it;
    if (t2_spilled(R, a, TY_INT) || t2_spilled(R, a + 2, TY_INT))
      return fail(R, "spilled inner loop");
    it = newitem(R, stidx("t2_iforloop_%d_%d", rI(R, a), rI(R, a + 2)));
    if (it < 0) return 0;
    R->items[it].ra = (uint32_t)a * sizeof(StackValue);
    R->items[it].rb = (uint32_t)(a + 1) * sizeof(StackValue);
    R->items[it].target = rb;
    R->items[it].cont = rx;
    R->items[it].x0 = ref(K_EXIT, newexit(R, h2, EX_INTERP, 0, R->cur, 0));
    R->items[it].x1 = ref(K_EXIT, newexit(R, pc, EX_GENERIC, 0, R->cur, 0));
  }
  return 1;
}

/* loop depth of 'pc' inside the body (weights of the register choice) */
static int t2_depth (R2 *R, int pc) {
  int q, d = 0;
  for (q = pc; q < R->e; q++) {
    Instruction i = R->code[q];
    if (GET_OPCODE(i) == OP_FORLOOP && q + 1 - GETARG_Bx(i) <= pc) d++;
  }
  return d;
}

/* }====================================================== */


/*
** Lower the instruction at 'pc' with in-state R->cur (changed to the
** out-state); merge/emit its edges.  Returns 0 to reject the region.
*/
static int lower (R2 *R, int pc) {
  const Proto *p = R->p;
  Instruction i = R->code[pc];
  OpCode op = GET_OPCODE(i);
  int a = GETARG_A(i);
  unsigned char in[256];
  Opnd b, c;
  memcpy(in, R->cur, (size_t)R->ns);
  R->curpc = pc; R->curin = in;
  switch (op) {
    case OP_MOVE: {
      int bs = GETARG_B(i);
      int t = R->cur[bs];
      if (R->amove && R->amove[pc - R->h]) return t2_argmove(R, pc);
      if (t == TY_CONFLICT) return fail(R, "conflict");
      if (t == TY_UNK) {  /* memory to memory */
        def(R, a, TY_UNK);
        if (R->emit) {
          int it = newitem(R, JIT_ST_t2_movemem);
          if (it < 0) return 0;
          R->items[it].ra = (uint32_t)a * sizeof(StackValue);
          R->items[it].rb = (uint32_t)bs * sizeof(StackValue);
        }
        if (!fallthru(R, pc + 1)) return 0;
        return 1;
      }
      if (!opreg(R, &b, bs)) return 0;
      if (a != bs && feedscallout(R, pc, a)) {
        if (!storeslot(R, a, &b)) return 0;
        if (!fallthru(R, pc + 1)) return 0;
        return 1;
      }
      def(R, a, t);
      if (!t2_setslot(R, a, &b)) return 0;
      if (!fallthru(R, pc + 1)) return 0;
      return 1;
    }
    case OP_LOADI: case OP_LOADF: {
      lua_Integer v = GETARG_sBx(i);
      opimm(&b, v);
      if (op == OP_LOADF) b.ty = TY_FLT;
      def(R, a, b.ty);
      if (!t2_setslot(R, a, &b)) return 0;
      if (!fallthru(R, pc + 1)) return 0;
      return 1;
    }
    case OP_LOADK: {
      if (!ttisnumber(&p->k[GETARG_Bx(i)]) && R->r->owner->t1st != NULL)
        return lowercallout(R, pc, in);  /* strings, ... */
      if (!opk(R, &b, &p->k[GETARG_Bx(i)])) return 0;
      def(R, a, b.ty);
      if (!t2_setslot(R, a, &b)) return 0;
      if (!fallthru(R, pc + 1)) return 0;
      return 1;
    }
    case OP_ADD: case OP_SUB: case OP_MUL: case OP_DIV: case OP_MOD:
    case OP_IDIV: case OP_BAND: case OP_BOR: case OP_BXOR:
      if (!opreg(R, &b, GETARG_B(i)) || !opreg(R, &c, GETARG_C(i)))
        return 0;
      goto doarith;
    case OP_ADDK: case OP_SUBK: case OP_MULK: case OP_DIVK: case OP_MODK:
    case OP_IDIVK: case OP_BANDK: case OP_BORK: case OP_BXORK:
      if (!opreg(R, &b, GETARG_B(i)) || !opk(R, &c, &p->k[GETARG_C(i)]))
        return 0;
      if ((op == OP_BANDK || op == OP_BORK || op == OP_BXORK) &&
          c.ty != TY_INT)
        return fail(R, "bitwise float constant");
      goto doarith;
    case OP_SHLI:  /* sC << R[B] */
      if (!opreg(R, &c, GETARG_B(i))) return 0;
      opimm(&b, GETARG_sC(i));
      goto doarith;
    case OP_SHL: case OP_SHR:
      if (!opreg(R, &b, GETARG_B(i)) || !opreg(R, &c, GETARG_C(i)))
        return 0;
      goto doarith;
    case OP_ADDI: case OP_SHRI:
      if (!opreg(R, &b, GETARG_B(i))) return 0;
      opimm(&c, GETARG_sC(i));
    doarith:
      if (!arith(R, pc, op, a, &b, &c, in)) return 0;
      if (!fallthru(R, pc + 2)) return 0;  /* skip the MMBIN* */
      return 1;
    case OP_UNM: {
      if (!opreg(R, &b, GETARG_B(i))) return 0;
      def(R, a, b.ty);
      if (!t2_unm(R, a, &b)) return 0;
      if (!fallthru(R, pc + 1)) return 0;
      return 1;
    }
    case OP_LT: case OP_LE: case OP_EQ: {
      int J = pc + 2 + GETARG_sJ(R->code[pc + 1]);
      if (!opreg(R, &b, a) || !opreg(R, &c, GETARG_B(i))) return 0;
      return compare(R, pc, op == OP_LT ? "lt" : op == OP_LE ? "le" : "eq",
                     &b, &c, GETARG_k(i), J);
    }
    case OP_EQK: {
      int J = pc + 2 + GETARG_sJ(R->code[pc + 1]);
      if (!opreg(R, &b, a) || !opk(R, &c, &p->k[GETARG_B(i)])) return 0;
      if (b.ty != c.ty) return fail(R, "EQK mixed");
      return compare(R, pc, "eq", &b, &c, GETARG_k(i), J);
    }
    case OP_LTI: case OP_LEI: case OP_GTI: case OP_GEI: case OP_EQI: {
      int J = pc + 2 + GETARG_sJ(R->code[pc + 1]);
      int k = GETARG_k(i);
      if (!opreg(R, &b, a)) return 0;
      opimm(&c, GETARG_sB(i));
      switch (op) {
        case OP_LTI: return compare(R, pc, "lt", &b, &c, k, J);
        case OP_LEI: return compare(R, pc, "le", &b, &c, k, J);
        case OP_GTI: return compare(R, pc, "lt", &c, &b, k, J);
        case OP_GEI: return compare(R, pc, "le", &c, &b, k, J);
        default: return compare(R, pc, "eq", &b, &c, k, J);
      }
    }
    case OP_TEST: {
      int J = pc + 2 + GETARG_sJ(R->code[pc + 1]);
      int k = GETARG_k(i);
      int t = R->cur[a];
      Ref rj, rn;
      if (t == TY_CONFLICT) return fail(R, "conflict");
      if (isnumty(t)) {  /* never false: (false == k) skips the jump */
        Ref rr;
        /* decided statically on the slot's type: if that type comes from
           the head, the entry must check it even without a register */
        if (R->mark) R->used[a] |= USED_TYPECHK;
        rr = edge(R, k ? J : pc + 2, k && J <= pc);
        if (R->emit) {
          int it = newitem(R, JIT_ST_t2_jmp);
          if (it < 0) return 0;
          R->items[it].target = rr;
        }
        return 1;
      }
      rj = edge(R, J, J <= pc);
      rn = edge(R, pc + 2, 0);
      if (R->emit) {  /* l_isfalse == k: pc+2 */
        int it = newitem(R, k ? JIT_ST_t2_test : JIT_ST_t2_ntest);
        if (it < 0) return 0;
        R->items[it].ra = (uint32_t)a * sizeof(StackValue);
        R->items[it].target = rn;
        R->items[it].cont = rj;
      }
      return 1;
    }
    case OP_JMP: {
      int t = pc + 1 + GETARG_sJ(i);
      Ref rr;
      if (t <= pc && t != R->h) return fail(R, "inner back jump");
      rr = edge(R, t, t <= pc);
      if (R->emit) {
        int it = newitem(R, JIT_ST_t2_jmp);
        if (it < 0) return 0;
        R->items[it].target = rr;
      }
      return 1;
    }
    case OP_GETTABLE: case OP_GETI: {
      /* typed by the slot's observed type at entry (guarded), else kept
         in memory; off the array fast path: deopt */
      int bs = GETARG_B(i);
      int spec = spectable(R, pc, bs);
      char ks[8];
      if (R->cur[bs] != TY_UNK) return fail(R, "indexing a cached value");
      if (op == OP_GETI) opimm(&c, GETARG_C(i));
      else if (!opreg(R, &c, GETARG_C(i))) return 0;
      if (c.ty != TY_INT) return fail(R, "float key");
      def(R, a, spec);
      if (R->emit) {
        int it;
        if (c.isk) strcpy(ks, "k");
        else {
          if (c.mem && !iload(R, R->iscr, &c)) return 0;  /* (spilled) */
          snprintf(ks, sizeof(ks), "%d", c.mem ? R->iscr : rI(R, c.slot));
        }
        if (spec == TY_INT)
          it = newitem(R, stidx("t2_ageti_%d_%s", t2_dreg(R, a, spec), ks));
        else if (spec == TY_FLT)
          it = newitem(R, stidx("t2_agetf_%d_%s", t2_dreg(R, a, spec), ks));
        else it = newitem(R, stidx("t2_agetm_%s", ks));
        if (it < 0) return 0;
        R->items[it].ra = (uint32_t)a * sizeof(StackValue);
        R->items[it].rb = (uint32_t)bs * sizeof(StackValue);
        if (c.isk) R->items[it].kc = pooli(R, c.i);
        R->items[it].x0 = deopt(R, pc, T2D_TABLE, in);
        if (isnumty(spec) && !t2_dstore(R, a, spec)) return 0;
      }
      if (!fallthru(R, pc + 1)) return 0;
      return 1;
    }
    case OP_SETTABLE: case OP_SETI: {
      int cs = GETARG_C(i);
      char ks[8];
      int vt;
      if (R->cur[a] != TY_UNK) return fail(R, "indexing a cached value");
      if (op == OP_SETI) opimm(&b, GETARG_B(i));
      else if (!opreg(R, &b, GETARG_B(i))) return 0;
      if (b.ty != TY_INT) return fail(R, "float key");
      if (GETARG_k(i)) vt = -1;  /* constant */
      else {
        vt = R->cur[cs];
        if (vt == TY_CONFLICT) return fail(R, "conflict");
        if (isnumty(vt) && !opreg(R, &c, cs)) return 0;
      }
      if (R->emit) {
        int it;
        if (b.isk) strcpy(ks, "k");
        else {
          if (b.mem && !iload(R, R->iscr, &b)) return 0;  /* (spilled) */
          snprintf(ks, sizeof(ks), "%d", b.mem ? R->iscr : rI(R, b.slot));
        }
        if (isnumty(vt) && c.mem) vt = TY_UNK;  /* (spilled: from memory) */
        if (vt == TY_INT) it = newitem(R, stidx("t2_aseti_%d_%s", rI(R, cs), ks));
        else if (vt == TY_FLT) it = newitem(R, stidx("t2_asetf_%d_%s", rF(R, cs), ks));
        else if (vt == TY_UNK) it = newitem(R, stidx("t2_asetm_%s", ks));
        else it = newitem(R, stidx("t2_asetmk_%s", ks));
        if (it < 0) return 0;
        R->items[it].ra = (uint32_t)a * sizeof(StackValue);
        R->items[it].rb = (uint32_t)cs * sizeof(StackValue);
        if (vt == -1) R->items[it].pc0 = (uint64_t)(uintptr_t)&p->k[cs];
        if (b.isk) R->items[it].kc = pooli(R, b.i);
        R->items[it].x0 = deopt(R, pc, T2D_TABLE, in);
      }
      if (!fallthru(R, pc + 1)) return 0;
      return 1;
    }
    case OP_GETUPVAL: {
      int spec = specup(R, GETARG_B(i));
      def(R, a, spec);
      if (R->emit) {
        int it;
        if (spec == TY_INT) it = newitem(R, stidx("t2_upi_%d", t2_dreg(R, a, spec)));
        else if (spec == TY_FLT) it = newitem(R, stidx("t2_upf_%d", t2_dreg(R, a, spec)));
        else it = newitem(R, JIT_ST_t2_upm);
        if (it < 0) return 0;
        R->items[it].ra = (uint32_t)a * sizeof(StackValue);
        R->items[it].a = (uint32_t)GETARG_B(i);  /* (B hole: see below) */
        R->items[it].x0 = deopt(R, pc, T2D_TYPE, in);
        if (isnumty(spec) && !t2_dstore(R, a, spec)) return 0;
      }
      if (!fallthru(R, pc + 1)) return 0;
      return 1;
    }
    case OP_FORPREP:
      return t2_forprep(R, pc, in);
    case OP_FORLOOP: {
      Ref rb, rx;
      int t = R->cur[a];
      if (pc != R->e) return t2_innerloop(R, pc);
      if (t == TY_INT && R->cur[a + 1] == TY_INT && R->cur[a + 2] == TY_INT) {
        if (R->mark) {
          R->used[a] |= 1 << TY_INT;
          R->used[a + 2] |= 1 << TY_INT;
        }
      }
      else if (t == TY_FLT && R->cur[a + 1] == TY_FLT &&
               R->cur[a + 2] == TY_FLT) {
        if (R->mark) R->used[a + 2] |= 1 << TY_FLT;
      }
      else return fail(R, "for-loop types");
      rb = edge(R, R->h, 0);  /* the stencil polls */
      rx = edge(R, pc + 1, 0);
      if (R->emit) {
        int it;
        if (t == TY_INT)
          it = newitem(R, stidx("t2_forloop_%d_%d", rI(R, a), rI(R, a + 2)));
        else
          it = newitem(R, stidx("t2_fforloop_%d", rF(R, a + 2)));
        if (it < 0) return 0;
        R->items[it].ra = (uint32_t)a * sizeof(StackValue);
        R->items[it].rb = (uint32_t)(a + 1) * sizeof(StackValue);
        R->items[it].target = rb;
        R->items[it].cont = rx;
        R->items[it].x0 = ref(K_EXIT, newexit(R, R->h, EX_INTERP, 0,
                                              R->cur, 0));
      }
      return 1;
    }
    case OP_GETFIELD: case OP_SETFIELD: case OP_GETTABUP: case OP_SETTABUP:
      return t2_field(R, pc, in);
    case OP_CALL:
      if (R->inl != NULL && R->inl[pc - R->h] != NULL)
        return t2_inline(R, pc, in);
      if (R->intr != NULL && R->intr[pc - R->h])
        return t2_intrinsic(R, pc, in);
      /* else a call-out */
      /* FALLTHROUGH */
    default:
      if (callout(op) && R->r->owner->t1st != NULL)
        return lowercallout(R, pc, in);
      return fail(R, "opcode");
  }
}


/*
** Liveness (backward).  Every slot is live at exits, at back-edges (the
** trap exit) and before instructions that can deopt.
*/
static int lv_succ (R2 *R, int pc, int *t) {
  Instruction i = R->code[pc];
  OpCode op = GET_OPCODE(i);
  switch (op) {
    case OP_JMP: t[0] = pc + 1 + GETARG_sJ(i); return 1;
    case OP_FORLOOP: t[0] = pc + 1 - GETARG_Bx(i); t[1] = pc + 1; return 2;
    case OP_FORPREP: t[0] = pc + 1; t[1] = pc + GETARG_Bx(i) + 2; return 2;
    case OP_LT: case OP_LE: case OP_EQ: case OP_EQK: case OP_EQI:
    case OP_LTI: case OP_LEI: case OP_GTI: case OP_GEI: case OP_TEST:
      t[0] = pc + 2; t[1] = pc + 2 + GETARG_sJ(R->code[pc + 1]); return 2;
    default:
      if (op >= OP_ADDI && op <= OP_SHR) { t[0] = pc + 2; return 1; }
      t[0] = pc + 1; return 1;
  }
}

static int lv_deopts (R2 *R, int pc) {
  Instruction i = R->code[pc];
  if (R->gpc != NULL && R->gpc[pc - R->h]) return 1;  /* guard-load */
  if (callout(GET_OPCODE(i))) return 1;
  switch (GET_OPCODE(i)) {
    case OP_GETTABLE: case OP_GETI: case OP_SETTABLE: case OP_SETI:
    case OP_MOD: case OP_IDIV: case OP_CLOSE: case OP_MMBIN:
    case OP_MMBINI: case OP_MMBINK:
    case OP_FORPREP:  /* (step 0) */
    case OP_CALL:  /* (inlined: t2_chkcl) */
      return 1;
    case OP_GETUPVAL: return specup(R, GETARG_B(i)) != TY_UNK;
    default: return 0;
  }
}

/* uses (1) and defs (2) of the instruction at 'pc' into 'u' */
static void lv_usedef (R2 *R, int pc, unsigned char *u) {
  Instruction i = R->code[pc];
  OpCode op = GET_OPCODE(i);
  int a = GETARG_A(i);  /* (raw fields: no mode assertions) */
  int b = getarg(i, POS_B, SIZE_B), c = getarg(i, POS_C, SIZE_C);
  switch (op) {
    case OP_MOVE: case OP_UNM: u[b] |= 1; u[a] |= 2; break;
    case OP_LOADI: case OP_LOADF: case OP_LOADK: case OP_GETUPVAL:
      u[a] |= 2; break;
    case OP_ADD: case OP_SUB: case OP_MUL: case OP_DIV: case OP_MOD:
    case OP_IDIV: case OP_BAND: case OP_BOR: case OP_BXOR: case OP_SHL:
    case OP_SHR: case OP_GETTABLE:
      u[b] |= 1; u[c] |= 1; u[a] |= 2; break;
    case OP_ADDK: case OP_SUBK: case OP_MULK: case OP_DIVK: case OP_MODK:
    case OP_IDIVK: case OP_BANDK: case OP_BORK: case OP_BXORK:
    case OP_ADDI: case OP_SHRI: case OP_SHLI: case OP_GETI:
      u[b] |= 1; u[a] |= 2; break;
    case OP_LT: case OP_LE: case OP_EQ: u[a] |= 1; u[b] |= 1; break;
    case OP_EQK: case OP_EQI: case OP_LTI: case OP_LEI: case OP_GTI:
    case OP_GEI: case OP_TEST:
      u[a] |= 1; break;
    case OP_SETTABLE: u[a] |= 1; u[b] |= 1; if (!GETARG_k(i)) u[c] |= 1; break;
    case OP_SETI: u[a] |= 1; if (!GETARG_k(i)) u[c] |= 1; break;
    case OP_FORLOOP: case OP_FORPREP:
      u[a] |= 1; u[a + 1] |= 1; u[a + 2] |= 1; break;
    case OP_CALL: {  /* inlined: uses the function and arguments, defines
                        slot A and the callee registers its body writes */
      const Proto *f = (R->inl != NULL) ? R->inl[pc - R->h] : NULL;
      int k;
      for (k = a; k < a + b; k++) u[k] |= 1;
      u[a] |= 2;
      if (f != NULL)
        for (k = 0; k < f->maxstacksize; k++)
          if (inlwrites(f, k)) u[a + 1 + k] |= 2;
      break;
    }
    default: break;
  }
}

static void liveness (R2 *R) {
  unsigned char u[256], out[256];
  int pc, changed, k, n, j, t[2];
  memset(R->live, 0, (size_t)R->nb * (size_t)R->ns);
  do {
    changed = 0;
    for (pc = R->e; pc >= R->h; pc--) {
      unsigned char *L = LIVE(R, pc);
      if (lv_deopts(R, pc)) {
        for (k = 0; k < R->nsf; k++)  /* (virtual slots: never) */
          if (!L[k]) { L[k] = 1; changed = 1; }
        continue;
      }
      memset(out, 0, (size_t)R->ns);
      n = lv_succ(R, pc, t);
      for (j = 0; j < n; j++) {
        if (!inbody(R, t[j]) || t[j] <= pc)  /* exit or back-edge */
          memset(out, 1, (size_t)R->nsf);
        else
          for (k = 0; k < R->ns; k++) out[k] |= LIVE(R, t[j])[k];
      }
      memset(u, 0, (size_t)R->ns);
      lv_usedef(R, pc, u);
      for (k = 0; k < R->ns; k++) {
        unsigned char v = (u[k] & 1) || (out[k] && !(u[k] & 2));
        if (v && !L[k]) { L[k] = 1; changed = 1; }
      }
    }
  } while (changed);
}


/* dataflow to a fixpoint from the entry state at the head */
static int analyze1 (R2 *R, const unsigned char *entry);

/* guard-loads found by the dataflow are deopt points: redo the liveness
   and the dataflow until the set is stable */
static int analyze (R2 *R, const unsigned char *entry) {
  unsigned char *seen = (unsigned char *)calloc((size_t)R->nb, 1);
  int round, ok = 0;
  if (seen == NULL) return fail(R, "out of memory");
  for (round = 0; round < 8; round++) {
    memcpy(seen, R->gpc, (size_t)R->nb);
    memset(R->vis, 0, (size_t)R->nb);
    memset(R->st, 0, (size_t)R->nb * (size_t)R->ns);
    if (!analyze1(R, entry)) break;
    if (memcmp(seen, R->gpc, (size_t)R->nb) == 0) { ok = 1; break; }
  }
  if (!ok && round == 8) R->why = "guard fixpoint";
  free(seen);
  return ok;
}

/*
** A slot typed at entry that conflicts at the head (e.g. callee frame
** garbage above a call-out, memory-typed on the back-edge) enters in
** memory instead (always sound: memory is canonical at entry); redo.
*/
static int analyzeentry (R2 *R, unsigned char *entry) {
  int round, s, demoted;
  for (round = 0; round < 4; round++) {
    if (!analyze(R, entry)) return 0;
    demoted = 0;
    for (s = 0; s < R->ns; s++) {
      if (S(R, R->h)[s] == TY_CONFLICT && entry[s] != TY_UNK) {
        entry[s] = TY_UNK;
        demoted = 1;
      }
    }
    if (!demoted) return 1;
  }
  return 1;  /* (the conflict check rejects it) */
}

static int analyze1 (R2 *R, const unsigned char *entry) {
  int pc, changed;
  int k;
  liveness(R);
  memcpy(S(R, R->h), entry, (size_t)R->ns);
  for (k = 0; k < R->ns; k++)  /* dead at the head: not loaded */
    if (!LIVE(R, R->h)[k]) S(R, R->h)[k] = TY_UNK;
  R->vis[0] = 2;
  do {
    changed = 0;
    for (pc = R->h; pc <= R->e; pc++) {
      if (R->vis[pc - R->h] != 2) continue;
      R->vis[pc - R->h] = 1;
      memcpy(R->cur, S(R, pc), (size_t)R->ns);
      if (!lower(R, pc)) return 0;
      changed = 1;
    }
  } while (changed);
  return 1;
}


/* resolve a reference of item 'it' to an address */
static const unsigned char *resolve (R2 *R, unsigned char *code, int it,
                                     Ref r) {
  int ti;
  switch (r.kind) {
    case K_NEXT: ti = it + 1; break;
    case K_ITEM: ti = r.v; break;
    case K_PC: ti = R->pcitem[r.v - R->h]; break;
    case K_EXIT: ti = R->exits[r.v].item; break;
    default: return (const unsigned char *)r.abs;
  }
  if (ti < 0 || ti >= R->nitems) return NULL;
  return code + R->items[ti].off;
}

static int resolveitem (R2 *R, int it, Ref r) {
  switch (r.kind) {
    case K_NEXT: return it + 1;
    case K_ITEM: return r.v;
    case K_PC: return R->pcitem[r.v - R->h];
    case K_EXIT: return R->exits[r.v].item;
    default: return -1;
  }
}

static Ref *holeref (T2Item *item, int h) {
  switch (h) {
    case JIT_HOLE_CONT: return &item->cont;
    case JIT_HOLE_TARGET: return &item->target;
    case JIT_HOLE_X0: return &item->x0;
    case JIT_HOLE_SKIP: return &item->skip;
    case JIT_HOLE_X1: return &item->x1;
    case JIT_HOLE_X2: return &item->x2;
    case JIT_HOLE_XT: return &item->xt;
    case JIT_HOLE_POST: return &item->post;
    case JIT_HOLE_ENTRY0: return &item->entry0;
    default: return NULL;
  }
}


/* write-back stores of the cached registers of 'state' */
static int flush (R2 *R, const unsigned char *state) {
  int s, it;
  for (s = 0; s < R->nsf; s++) {  /* (virtual slots: never) */
    if (state[s] == TY_INT && R->ireg[s] >= 0)
      it = newitem(R, stidx("t2_sti_%d", R->ireg[s]));
    else if (state[s] == TY_FLT && R->freg[s] >= 0)
      it = newitem(R, stidx("t2_stf_%d", R->freg[s]));
    else continue;
    if (it < 0) return 0;
    R->items[it].ra = (uint32_t)s * sizeof(StackValue);
  }
  return 1;
}


/* the entry from the FORPREP: guards and loads of the head state that
   fail to the generic head (memory is current), then the body */
static int t2_entry2 (R2 *R) {
  int s, it, x = newexit(R, R->h, EX_GENERIC, 0, nostate, 1);
  if (x < 0) return fail(R, "out of memory");
  for (s = 0; s < R->ns; s++) {
    int t = S(R, R->h)[s];
    if (t == TY_INT && R->ireg[s] >= 0)
      it = newitem(R, stidx("t2_ldi_%d", R->ireg[s]));
    else if (t == TY_FLT && R->freg[s] >= 0)
      it = newitem(R, stidx("t2_ldf_%d", R->freg[s]));
    else if (t == TY_INT && (R->used[s] & (USED_TYPECHK | (1 << TY_INT))))
      it = newitem(R, JIT_ST_t2_chki);
    else if (t == TY_FLT && (R->used[s] & (USED_TYPECHK | (1 << TY_FLT))))
      it = newitem(R, JIT_ST_t2_chkf);
    else continue;
    if (it < 0) return 0;
    R->items[it].ra = (uint32_t)s * sizeof(StackValue);
    R->items[it].x0 = ref(K_EXIT, x);
  }
  if (!t2_emitroom(R, ref(K_EXIT, x))) return 0;
  it = newitem(R, JIT_ST_t2_count);  /* (entered: weighs the deopts) */
  if (it < 0) return 0;
  R->items[it].pc1 = (uint64_t)(uintptr_t)&R->r->nentry;
  it = newitem(R, JIT_ST_t2_jmp);
  if (it < 0) return 0;
  R->items[it].target = ref(K_PC, R->h);
  return 1;
}

static int emitregion (R2 *R, CallInfo *ci) {
  int pc, it, s, missx, e2;
  size_t poolsize, codesize, total;
  unsigned char *blk, *code;
  (void)ci;
  R->emit = 1;
  R->pcitem = (int *)malloc(sizeof(int) * (size_t)(R->nb + 1));
  if (R->pcitem == NULL) return fail(R, "out of memory");
  /* entry: count, guards and loads */
  it = newitem(R, JIT_ST_t2_count);
  if (it < 0) return 0;
  R->items[it].pc1 = (uint64_t)(uintptr_t)&R->r->nentry;
  missx = newexit(R, R->h, EX_DEOPT, T2D_MISS, S(R, R->h), 1);
  if (missx < 0) return fail(R, "out of memory");
  for (s = 0; s < R->ns; s++) {
    int t = S(R, R->h)[s];
    if (t == TY_INT && R->ireg[s] >= 0)
      it = newitem(R, stidx("t2_ldi_%d", R->ireg[s]));
    else if (t == TY_FLT && R->freg[s] >= 0)
      it = newitem(R, stidx("t2_ldf_%d", R->freg[s]));
    /* typed at the head, in no register, but the type decided code
       (OP_TEST): the type is still an assumption to check */
    else if (t == TY_INT && (R->used[s] & (USED_TYPECHK | (1 << TY_INT))))
      it = newitem(R, JIT_ST_t2_chki);  /* (or spilled) */
    else if (t == TY_FLT && (R->used[s] & (USED_TYPECHK | (1 << TY_FLT))))
      it = newitem(R, JIT_ST_t2_chkf);
    else continue;
    if (it < 0) return 0;
    R->items[it].ra = (uint32_t)s * sizeof(StackValue);
    R->items[it].x0 = ref(K_EXIT, missx);
  }
  if (!t2_emitroom(R, ref(K_EXIT, missx))) return 0;
  /* body */
  for (pc = R->h; pc <= R->e; pc++) {
    R->pcitem[pc - R->h] = R->nitems;
    if (!R->vis[pc - R->h]) continue;  /* unreachable (MMBIN, ...) */
    memcpy(R->cur, S(R, pc), (size_t)R->ns);
    if (!lower(R, pc)) return 0;
  }
  /* a body dominated by the write-backs and reloads of its call-outs
     runs slower than its tier-1 code (e.g. field accesses on every line);
     so does any body with a call that is not inlined: the call costs
     what it costs either way, the write-back and reload come on top
     (M13: closures, json, heapsort, strings ran 0.3-5% more instructions
     with such regions than without tier 2) */
  if (R->nco * 3 > R->nitems * 2)
    return fail(R, "call-out overhead");
  if (R->ncall > 0)
    return fail(R, "call not inlined");
  /* the FORPREP entry (JitT2Ref.entry2): the same guards and loads,
     failing to the tier-1 head without counting a deopt */
  e2 = R->nitems;
  if (!t2_entry2(R)) return 0;
  /* back-edge stubs (poll, then the head), right after the body */
  for (s = 0; s < R->nexits; s++) {
    Exit *x = &R->exits[s];
    if (x->kind != EX_BACK) continue;
    x->item = it = newitem(R, JIT_ST_t2_poll);
    if (it < 0) return 0;
    R->items[it].x0 = ref(K_EXIT, x->reason);
    it = newitem(R, JIT_ST_t2_jmp);
    if (it < 0) return 0;
    R->items[it].target = ref(K_PC, R->h);
  }
  /* exit stubs (the list may grow while emitting: none do) */
  for (s = 0; s < R->nexits; s++) {
    Exit *x = &R->exits[s];
    if (x->kind == EX_BACK) continue;
    x->item = R->nitems;
    if (!x->noflush && !flush(R, x->state)) return 0;
    if (x->kind == EX_EDGE) {
      it = newitem(R, JIT_ST_t2_jmp);
      if (it < 0) return 0;
      R->items[it].target = x->reason >= 0 ? ref(K_EXIT, x->reason)
                                           : ref(K_PC, x->tpc);
    }
    else if (x->kind == EX_INTERP) {
      it = newitem(R, JIT_ST_exit);
      if (it < 0) return 0;
      R->items[it].pc0 = (uint64_t)(uintptr_t)(R->p->code + x->tpc);
    }
    else {
      it = newitem(R, x->kind == EX_DEOPT ? JIT_ST_t2_deopt : JIT_ST_JMP);
      if (it < 0) return 0;
      R->items[it].pc1 = (uint64_t)(uintptr_t)R->r;
      R->items[it].a = (uint32_t)x->reason;
      R->items[it].target.kind = K_ABS;
      R->items[it].target.abs = luaJ_pcaddr(R->p, x->tpc);
    }
  }
  if (R->nomem)  /* callers do not check 'newexit': refs may be -1 */
    return fail(R, "out of memory");
  /* layout */
  poolsize = ((size_t)R->npool * 8 + 15) & ~(size_t)15;
  codesize = 0;
  for (it = 0; it < R->nitems; it++) {
    T2Item *item = &R->items[it];
    const JitStencil *st = luaJ_stencil(R->L, item->st);
    item->off = (uint32_t)codesize;
    item->size = st->size;
    if (st->tail_hole >= 0) {
      Ref *rr = holeref(item, st->tail_hole);
      if (rr != NULL && resolveitem(R, it, *rr) == it + 1)
        item->size -= 5;
    }
    codesize += item->size;
  }
  /* cold parts (relaid-out stencils' slow blocks) after the hot code */
  for (it = 0; it < R->nitems; it++) {
    T2Item *item = &R->items[it];
    const JitStencil *st = luaJ_stencil(R->L, item->st);
    item->coff = (uint32_t)codesize;
    codesize += st->csize;
  }
  total = (poolsize + codesize + 15) & ~(size_t)15;
  blk = luaJ_codealloc(R->L, total);
  if (blk == NULL) return fail(R, "no code space");
  if (R->npool > 0) memcpy(blk, R->pool, (size_t)R->npool * 8);
  code = blk + poolsize;
  for (it = 0; it < R->nitems; it++) {
    T2Item *item = &R->items[it];
    const JitStencil *st = luaJ_stencil(R->L, item->st);
    unsigned char *P = code + item->off;
    unsigned char *cold = code + item->coff - st->size;  /* image-based */
    int k;
    memcpy(P, st->code, item->size);
    if (st->csize) memcpy(cold + st->size, st->code + st->size, st->csize);
    for (k = 0; k < st->nrel; k++) {
      const JitReloc *rel = &st->rel[k];
      uint64_t hv = 0;
      if (rel->offset >= item->size && rel->offset < st->size)
        continue;  /* in the stripped tail jump */
      if (rel->target == JIT_T_HOLE) {
        Ref *rr = holeref(item, rel->id);
        if (rr != NULL) {
          const unsigned char *t = resolve(R, code, it, *rr);
          if (t == NULL) { R->why = "unresolved"; goto bad; }
          hv = (uint64_t)(uintptr_t)t;
        }
        else if (item->t1pc >= 0) {  /* call-out: tier-1 operands */
          if (!luaJ_t1hole(R->p, item->t1pc, rel->id, &hv)) {
            R->why = "call-out hole"; goto bad;
          }
        }
        else switch (rel->id) {
          case JIT_HOLE_RA: hv = item->ra; break;
          case JIT_HOLE_RB: hv = item->rb; break;
          case JIT_HOLE_A: case JIT_HOLE_B: hv = item->a; break;
          case JIT_HOLE_PC0: hv = item->pc0; break;
          case JIT_HOLE_PC1: hv = item->pc1; break;
          case JIT_HOLE_KC:
            if (item->kc < 0) { R->why = "no constant"; goto bad; }
            hv = (uint64_t)(uintptr_t)(blk + (size_t)item->kc * 8);
            break;
          default: R->why = "unknown hole"; goto bad;
        }
      }
      if (!luaJ_patchreloc(R->L, st, P, cold, rel, hv)) { R->why = "patch"; goto bad; }
    }
  }
  if (total > poolsize + codesize)
    memset(code + codesize, 0xcc, total - poolsize - codesize);
  if (!luaJ_codeseal(R->L, blk, total)) {
    R->why = "seal";
    return 0;  /* leaked on purpose: the JIT is off now */
  }
  R->r->code = blk;
  R->r->codesize = total;
  /* (regions with call-outs pay their entry and exit for few
     iterations: from the FORPREP, only call-out-free ones) */
  R->r->entry2 = R->nco == 0 ? (void *)(code + R->items[e2].off)
                             : (void *)luaJ_pcaddr(R->p, R->h);
  R->r->entry = code;
  luaJ_dumpregion(R->L, "t2", blk, total, R->p, R->h);
  return 1;
 bad:
  luaJ_codeseal(R->L, blk, total);
  luaJ_codefree(G(R->L)->jit, blk, total);
  return 0;
}


/*
** Register assignment of the pairs (slot, ty) used as numbers: all of
** them when they fit; else the heaviest ones (mark-pass use counts) get
** all but one register, which becomes the class's scratch, and the rest
** are SPILLED (typed in memory).  Virtual slots (inlined callees) and
** the FORLOOP's counter and control variable must have registers.
*/
#define T2_FORCED	0x80000000u

static int t2_regalloc (R2 *R, int ty) {
  int nreg = (ty == TY_INT) ? T2_NIREG : T2_NFREG;
  signed char *reg = (ty == TY_INT) ? R->ireg : R->freg;
  unsigned w[256];
  int s, n = 0, k;
  Instruction fl = R->code[R->e];
  for (s = 0; s < R->ns; s++) {
    if (ty == TY_INT) R->ireg[s] = R->freg[s] = -1;
    w[s] = 0;
    if (!(R->used[s] & (1 << ty))) continue;
    n++;
    w[s] = 1 + R->wcnt[2 * s + (ty == TY_FLT)];
    if (s >= R->nsf) w[s] |= T2_FORCED;
  }
  if (GET_OPCODE(fl) == OP_FORLOOP) {
    int a = GETARG_A(fl);
    if (ty == TY_INT && (R->used[a] & (1 << TY_INT))) w[a] |= T2_FORCED;
    if (R->used[a + 2] & (1 << ty)) w[a + 2] |= T2_FORCED;
  }
  for (k = R->h; k < R->e; k++) {  /* inner loops: count, control */
    Instruction q = R->code[k];
    if (GET_OPCODE(q) == OP_FORLOOP && ty == TY_INT) {
      int a = GETARG_A(q);
      if (R->used[a] & (1 << TY_INT)) w[a] |= T2_FORCED;
      if (R->used[a + 2] & (1 << TY_INT)) w[a + 2] |= T2_FORCED;
    }
  }
  if (n <= nreg) {  /* everything fits: slot order */
    for (s = 0, k = 0; s < R->ns; s++)
      if (w[s] != 0) reg[s] = (signed char)k++;
    return 1;
  }
  if (luaJ_isoff(R->L, JIT_OFF(T2SPILL)))
    return fail(R, "too many values (spilling off)");
  nreg--;  /* the last one is the scratch */
  if (ty == TY_INT) R->iscr = nreg; else R->fscr = nreg;
  for (k = 0; k < nreg; k++) {
    int best = -1;
    for (s = 0; s < R->ns; s++)
      if (w[s] != 0 && reg[s] < 0 && (best < 0 || w[s] > w[best])) best = s;
    if (best < 0) break;
    reg[best] = (signed char)k;
  }
  for (s = 0; s < R->ns; s++)
    if ((w[s] & T2_FORCED) && reg[s] < 0)
      return fail(R, "spilled loop or inlined value");
  return 1;
}


/* (before the dataflow) every CALL of the body is inlined or an
   intrinsic: else the region is rejected anyway ('emitregion') */
static int t2_callfree (R2 *R) {
  int pc;
  for (pc = R->h; pc <= R->e; pc++)
    if (GET_OPCODE(R->code[pc]) == OP_CALL &&
        !(R->inl != NULL && R->inl[pc - R->h] != NULL) &&
        !(R->intr != NULL && R->intr[pc - R->h] != 0))
      return fail(R, R->ncold ? "callee not compiled" : "call not inlined");
  return 1;
}


/*
** Rejections that do not depend on the types of the live frame: the
** same loop is rejected again whatever the frame holds, so it is never
** retried (and its probe is removed).
*/
static int t2_final (const char *why) {
  static const char *const structural[] = {
    "call-out overhead", "call not inlined", "spilled loop or inlined value",
    "spilled inner loop",
    "frame size", "missing stencil", "call-out stencil", "call: opcode",
    "call: no return", "for loop not nested", "inner FORLOOP",
    "inner back jump", "opcode", "arith op", "constant divisor 0 or -1",
    "call-out hole", "unknown hole", "unresolved", "no code space", NULL
  };
  int k;
  for (k = 0; structural[k] != NULL; k++)
    if (strcmp(why, structural[k]) == 0) return 1;
  return 0;
}


static int compileregion (lua_State *L, CallInfo *ci, JitT2Ref *r) {
  const Proto *p = r->owner->p;
  StkId base = ci->func.p + 1;
  unsigned char entry[256];
  R2 R;
  int s, nf = 0, ni = 0, ok = 0;
  memset(&R, 0, sizeof(R));
  R.L = L; R.p = p; R.code = p->code; R.r = r;
  R.h = r->head; R.e = r->end; R.nb = R.e - R.h + 1;
  R.ns = R.nsf = p->maxstacksize;
  R.why = "?";
  R.obs = entry;
  R.base = base;
  R.cl = clLvalue(s2v(ci->func.p));
  if (R.ns <= 0 || R.ns > 255) { R.why = "frame size"; goto done; }
  if ((R.ns = t2_inlprep(&R)) < 0) goto done;
  if (!t2_intrprep(&R)) goto done;
  if (!t2_callfree(&R)) goto done;
  R.st = (unsigned char *)calloc((size_t)R.nb, (size_t)R.ns);
  R.vis = (unsigned char *)calloc((size_t)R.nb, 1);
  R.live = (unsigned char *)calloc((size_t)R.nb, (size_t)R.ns);
  R.cur = (unsigned char *)calloc((size_t)R.ns, 1);
  R.used = (unsigned char *)calloc((size_t)R.ns, 1);
  R.ireg = (signed char *)malloc((size_t)R.ns);
  R.freg = (signed char *)malloc((size_t)R.ns);
  R.gpc = (unsigned char *)calloc((size_t)R.nb, 1);
  R.wcnt = (unsigned *)calloc((size_t)R.ns * 2, sizeof(unsigned));
  R.iscr = R.fscr = -1;
  if (!R.st || !R.vis || !R.live || !R.cur || !R.used || !R.ireg || !R.freg ||
      !R.gpc || !R.wcnt) {
    R.why = "out of memory";
    goto done;
  }
  /* observed entry types */
  for (s = 0; s < R.ns; s++) {
    const TValue *v = s2v(base + s);
    entry[s] = (s >= R.nsf) ? TY_UNK :  /* (virtual) */
               ttisinteger(v) ? TY_INT : ttisfloat(v) ? TY_FLT : TY_UNK;
  }
  if (!analyzeentry(&R, entry)) goto done;
  /* mark pass: which (slot, type) pairs live in registers */
  R.mark = 1;
  for (s = R.h; s <= R.e; s++) {
    if (!R.vis[s - R.h]) continue;
    memcpy(R.cur, S(&R, s), (size_t)R.ns);
    if (!lower(&R, s)) goto done;
  }
  R.mark = 0;
  if (memchr(S(&R, R.h), TY_CONFLICT, (size_t)R.ns) != NULL) {
    R.why = "conflict at head";
    goto done;
  }
  for (s = R.h; s <= R.e; s++) {  /* no conflicts anywhere (v1) */
    if (R.vis[s - R.h] && memchr(S(&R, s), TY_CONFLICT, (size_t)R.ns) != NULL) {
      R.why = "conflict";
      goto done;
    }
  }
  (void)nf; (void)ni;
  if (!t2_regalloc(&R, TY_INT) || !t2_regalloc(&R, TY_FLT)) goto done;
  ok = t2_adddeps(&R) && emitregion(&R, ci);
 done:
  if (!ok) {
    snprintf(t2stats.lastreject, sizeof(t2stats.lastreject), "%s@%d",
             R.why, r->head + 1);
    t2stats.nrejected++;
    if (luaJ_statson(L))
      fprintf(stderr, "[jit] tier2: reject loop at pc %d (line %d): %s\n",
              r->head + 1, luaG_getfuncline(p, r->head), R.why);
  }
  else {
    t2stats.ncompiled++;
    if (R.iscr >= 0 || R.fscr >= 0) t2stats.nspill++;
  }
  if (!ok && t2_final(R.why)) {  /* never again */
    R.retry = 0;
    r->nretry = T2_NRETRY;
  }
  if (!ok && R.retry && r->ntries < T2_MAXTRIES) {
    r->ntries++;
    r->retry = 1;
  }
  else r->retry = 0;
  for (s = 0; s < R.nexits; s++) free(R.exits[s].state);
  free(R.exits); free(R.items); free(R.pool); free(R.pcitem);
  free(R.st); free(R.vis); free(R.live); free(R.cur); free(R.used);
  free(R.ireg); free(R.freg); free(R.gpc);
  free(R.inl); free(R.amove); free(R.wcnt); free(R.intr);
  free(R.xf); free(R.xlsz);
  return ok;
}


/*
** A region disabled by deopts is compiled again (from the types of a
** later live frame): keep its code (frames may still be running it, or
** suspended in its call-outs) until the Proto is freed.
*/
static int t2_retire (JitT2Ref *r) {
  JitT2Old *o = (JitT2Old *)malloc(sizeof(JitT2Old));
  int k;
  if (o == NULL) { r->state = T2S_OFF; return 0; }
  o->code = r->code; o->codesize = r->codesize;
  o->next = r->old; r->old = o;
  r->code = NULL; r->codesize = 0; r->entry = NULL;
  t2stats.nentry += r->nentry; r->nentry = 0;
  for (k = 0; k < T2D_N; k++) {
    t2stats.ndeopt[k] += r->ndeopt[k];
    r->ndeopt[k] = 0;
  }
  r->ntries = 0;
  return 1;
}


/*
** First back-edge of a candidate loop: compile its region from the
** live frame.  Never throws, allocates no Lua memory, runs no Lua code.
*/
void *luaJ_h_t2enter (lua_State *L, CallInfo *ci, JitT2Ref *r) {
  if (r->code != NULL && !t2_retire(r)) return NULL;
  r->state = T2S_OFF;
  if (G(L)->jit == NULL || !compileregion(L, ci, r)) {
    if (r->retry > 0) {  /* a speculation failed: try at a later back-edge */
      r->retry--;
      r->state = T2S_NEW;
    }
    else if (G(L)->jit != NULL && r->nretry < T2_NRETRY) {  /* later, again */
      r->cooldown = T2_COOLDOWN(r->nretry);
      r->nretry++;
      r->state = T2S_NEW;
    }
    else if (G(L)->jit != NULL)  /* given up: plain tier-1 back-edge */
      luaJ_t2_unprobe(r);
    return NULL;
  }
  r->state = T2S_ON;
  return r->entry;
}


/* a guard failed: count; disable regions that keep failing */
void luaJ_h_t2deopt (JitT2Ref *r, int reason) {
  uint32_t n = ++r->ndeopt[reason];
  if (n >= 64 && n * 4 > r->nentry && r->entry != NULL) {
    r->entry = NULL;
    r->state = T2S_OFF;
    if (!r->dead && r->nretry < T2_NRETRY) {  /* compile again, later */
      r->cooldown = T2_COOLDOWN(r->nretry);
      r->nretry++;
      r->state = T2S_NEW;
    }
    else luaJ_t2_unprobe(r);  /* given up: plain tier-1 back-edge */
  }
}

/* }====================================================== */

#endif
