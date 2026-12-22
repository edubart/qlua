/*
** $Id: ljit_r_tr.c $
** Copy-and-patch JIT, tier 2: the region compiler (overview: ljit_t2.h)
** See Copyright Notice in lua.h
**
** A region is a range of pcs [h, e] closed by a back-edge; it accepts
** every opcode.  Three kinds of code for an instruction:
**  - a register operation (the t2_* stencils, typed field access);
**  - a register-preserving copy of its tier-1 stencil (tm_*): operands
**    and result in their slots, the cached registers survive;
**  - a BRIDGE: every dirty register is stored, the ordinary tier-1
**    stencil runs with its continuations in the region, and after it
**    every slot is untyped memory.
** The slow path of the first two kinds writes the registers back and
** continues in tier 1.
**
** State of a slot at a pc: type (unknown, INT, FLT, TAB), in memory or in
** a register, clean or dirty (memory out of date); or a COPY of another
** slot or upvalue: a MOVE, and so the arguments of an inlined call, is
** only done when one of the two slots changes, and uses of the copy use
** its source.  The analysis only chooses states; every edge is made true
** by explicit code (stores, guarded loads, tag checks), so its heuristics
** cannot make the code wrong.  A pc may have up to TR_MAXVER versions: two
** that differ in the types of live numbers, and, in an inner loop, one for
** all iterations but the first, which starts with everything the end of
** the loop knows (types and functions checked, dead values in registers).
**
** Passes: ANT (backward, per pc: slots used as a number before the next
** bridge or definition), ANALYZE (forward to a fixpoint), MARK (final
** routes, webs of (node, slot) sharing a register, weights), coloring
** by weight, EMIT (chains of nodes, then edge stubs, bridges, exits).
** The same function 'lower' runs in the last three.
*/

#define ljit_r_tr_c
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
#include "lopnames.h"
#include "lstate.h"
#include "lstring.h"
#include "ltable.h"
#include "ltm.h"
#include "lvm.h"

#include "ljit_emit.h"
#include "ljit_stencils.h"
#include "ljit_t2.h"


LUAI_FUNC int luaJ_math_abs (lua_State *L);
LUAI_FUNC int luaJ_math_floor (lua_State *L);
LUAI_FUNC int luaJ_math_sqrt (lua_State *L);
LUAJ_FUNC lua_CFunction luaJ_intr_cfn (int st);

#define TY_UNK	0
#define TY_INT	1
#define TY_FLT	2
#define TY_ANY	3	/* guess: do not treat as a number */
#define TY_TAB	3	/* state: a table (its pointer when in a register) */
#define TY_NUM	4	/* guess: a number, sometimes INT and sometimes FLT */
#define ST_REG	4
#define ST_DIRTY	8
#define ST_NUM	16	/* state: in memory, INT or FLT as far as known (two
			   types where paths meet): a guess, its use checks */
#define ST_COPY	32	/* state: has the value of slot (or upvalue) SRC; dirty:
			   not copied yet */
#define ST_FUN	64	/* state, in memory: number SRC is a context: a closure
			   of its Proto; FN_C + m: the C function of 'mathop';
			   FN_ANY: any value.  An upvalue in this state, or in a
			   register, is no slot of the region's frame */
#define SRC(x)	((x) >> 8)
#define COPYOF(s)	(ST_COPY | ST_DIRTY | (s) << 8)
#define ISCOPY(v,s)	(((v) | ST_DIRTY) == COPYOF(s))
#define SAMECOPY(v,o)	(((v) & ST_COPY) && ((v) | ST_DIRTY) == ((o) | ST_DIRTY))
#define FUNOF(n)	(ST_FUN | (n) << 8)
#define FN_C	240
#define FN_ANY	255
#define TYPE(x)	((x) & 3)
typedef unsigned short State;
#define ISNUM(v)	((v) == ST_NUM || TYPE(v) == TY_INT || TYPE(v) == TY_FLT)

#define TR_MAXPC	1200	/* longest region (instructions) */
#define TR_MAXNODES	3000
#define TR_MAXVER	3	/* nodes per pc: int and float accumulators, and the
				   loop after its first iteration */
#define TR_MINGAIN	30	/* cost rule: percent of the executed instructions
				   that must hit a register */
#define NIREG	5
#define NFREG	7

/* a fact: what a failed guard saw */
#define FB_NOHOIST	5	/* do not load the slot on edges into pc */
#define FB_NOITEMS	6	/* the check of 'items' failed */
typedef struct TRFb {
  const Proto *p;      /* (only compared) */
  int pc; short slot; short ty;
} TRFb;

/* one compiled version of a region */
typedef struct TRVer {
  struct TRVer *next;
  unsigned char *code; size_t size;
  struct TRGuard *guards;
  int nfb;
  TRFb fb[1];          /* [nfb]: its facts */
} TRVer;

typedef struct TRGuard {
  void *to;            /* where to go on, or NULL: tier 1 (first: tr_deopt) */
  JitT2Ref *r; TRVer *v;
  struct TRGuard *next;
  const Proto *p; int pc, slot;  /* what to learn about */
  int fslot, nr;       /* the slot in the region's frame; its slots */
  int hoist;
  int off;             /* of a load that missed: its frame in the region's,
                          else -1 */
  int at;              /* where the region goes on, or -1: in inlined code */
  int tried;
  uint32_t n, n0;      /* failures; entries of the region at the first one */
} TRGuard;

LUAJ_HELPER void *luaJ_h_trdeopt (lua_State *L, CallInfo *ci, TRGuard *g);

/* LUA_JIT_T2REGS=N: at most N registers per class (tests) */
static int maxregs (int n) {
  static int m = -1;
  if (m < 0) { const char *s = getenv("LUA_JIT_T2REGS"); m = s ? atoi(s) : 99; }
  return n < m ? n : m;
}

static int trdebug (void) {
  static int f = -1;
  if (f < 0) { const char *s = getenv("LUA_JIT_T2DEBUG"); f = s ? atoi(s) : 0; }
  return f;
}


/* what ANT asks for: a number, a table pointer */
#define W_NUM	1
#define W_TAB	2
#define W_FUN	4	/* called */
#define WANTS(a,ty)	((a) & ((ty) == TY_TAB ? W_TAB : W_NUM))

/* code references */
enum { K_NEXT, K_NODE, K_STUB, K_EXIT, K_ITEM, K_ABS };
typedef struct Ref { int kind; int v; const void *abs; } Ref;

typedef struct Item {
  int st;
  Ref cont, target, x0, skip, xt, post, x1, x2;
  uint32_t ra, rb, a;
  int kc;              /* pool index or -1 */
  uint32_t uvb, cs;
  int pushed;          /* 'base' is that of the inlined callee */
  int t1pc;            /* value holes are those of tier 1 at this pc, or -1 */
  uint64_t pc0, pc1;
  int baked; uint32_t noff, nlsz;  /* holes B and C: a baked node */
  uint32_t off, size, coff;
  int srcpc, role;     /* (dump) pc lowered; 0 in line, 1 edge stub, 2 exit */
} Item;

/* registers and types at one point (emission) */
typedef struct Snap { State *st; signed char *reg; } Snap;

typedef struct Exit { int kind, tpc, slot, hoist, pushed; Snap s; int item; } Exit;
enum { EX_T1, EX_INTERP, EX_GUARD,
       EX_SLOW, EX_LOAD };  /* slow path of an instruction: tier 1 runs it;
                               LOAD: of a typed load, whose type is counted */

typedef struct Stub { Snap from; int node, poll, tpc, item, pop; } Stub;

/* facts about the value of a slot: bit i: a table with node size and offset 'nc'
   (an inline cache) of the key 'key', its value of type 'ty' (layout i); or,
   without 'key', with floats in its array part from the index to the limit
   of the counted loop in slot 'nc' */
typedef uint64_t Facts;
#define MAXFACTS	64
typedef struct Layout { uint32_t nc; int ty; const GCObject *key; } Layout;

typedef struct TNode {
  int pc, dirty, nsucc, reach;
  int succ[3];
  int item;            /* first item, or -1 */
  int steady;          /* of an inner loop after its first iteration */
  State *in, *out;     /* what is known of each slot before and after it */
  unsigned char *forced;
  Facts *facts;        /* before it */
} TNode;

typedef struct Opnd {
  int isk, ty, slot, reg, mem;
  lua_Integer i; lua_Number n;
} Opnd;

enum { M_ANALYZE, M_MARK, M_EMIT };

/* a function whose code is in the region: 0: the running one; others:
   inlined callees, their bytecode renumbered into the region's frame and
   appended to 'code' */
typedef struct Ctx {
  Proto *p; LClosure *cl; JitPcInfo *pi;
  int off;             /* its R[0] in the region's frame */
  int start, n;        /* its pcs in 'code' */
  int parent, callpc, depth;
  int loops;           /* has any */
} Ctx;
/* the last pseudo-slot: ST_ROOM when the checks that hold until the next
   bridge were made (region valid, CallInfos, stack: 'lowinline') */
#define ROOM(R)	((R)->ns - 1)
#define ST_ROOM	TY_INT
#define TR_MAXCTX	40
#define TR_MAXINL	900
#define TR_MAXTRIES	20

typedef struct TR {
  lua_State *L;
  Proto *p;
  Instruction *code;       /* [vn] */
  short *ctxof;            /* [vn] */
  int *retto;              /* [vn] where an inlined return goes, or -1 */
  short *inl;              /* [vn] context a CALL is inlined as, or 0 */
  int vn, maxvn, nctx;
  Ctx ctx[TR_MAXCTX];
  int pop;                 /* context whose frames are pushed now */
  JitT2Ref *r; TRVer *v;
  int live;                /* where the frame is, if known, or -1 */
  int at, xn, xitem;       /* second entry: its pc (or -1), node, item */
  int h, e, nb;
  int nr, ns;          /* frame slots; and with the upvalues after them */
  StkId base; LClosure *cl;
  TValue specbuf[8];              /* 'specdef': an array's value */
  unsigned char *antin, *antout;  /* [nb][ns] */
  unsigned char *plan;            /* [nb] */
  unsigned *weight;               /* [nb] */
  short *loop;                    /* [vn] head of the innermost loop around
                                     the pc if no other is in it, or -1 */
  short *lend;                    /* of a loop's start: see 'loops' */
  unsigned w;                     /* (MARK) weight of the current node */
  int *vers;                      /* [nb] node or -1 */
  TNode *nodes; int nnodes, maxnodes;
  unsigned char *tmpw;            /* [ns] ('merge') */
  int mode, n, pc;                /* current node and its pc */
  State *cur;                     /* [ns] */
  signed char *creg;              /* [ns] register of cur (EMIT) */
  Facts *facts;                   /* [ns] now */
  Layout layout[MAXFACTS]; int nlayout;
  size_t ncells;                  /* size of the next three: 2 * nodes * ns */
  int *web;                       /* union-find */
  unsigned *wwt; signed char *wcol;
  int iscr, fscr, needi, needf;
  Item *items; int nitems, maxitems;
  Exit *exits; int nexits, maxexits;
  Stub *stubs; int nstubs, maxstubs;
  uint64_t *pool; int npool, maxpool;
  int next;                       /* node to lay out next, or -1 */
  int role;                       /* (dump) of the items emitted now */
  unsigned long gain, bridges, total;
  void *mem;                      /* chunks to free, linked */
  char *top; size_t left;         /* free space of the last one */
  State *insave;                  /* the in-states before 'spill' */
  int weak;                       /* 'fixup' made one of them weaker */
  const char *why;
} TR;

#define fail(R,msg)	((R)->why = (msg), 0)
#define inr(R,pc)	(((pc) >= (R)->h && (pc) <= (R)->e) ||  \
			 (R)->ctxof[pc] > 0)
#define CT(R,pc)	(&(R)->ctx[(R)->ctxof[pc]])
#define KT(R,pc)	(CT(R,pc)->p->k)
#define PI(R,pc)	(&CT(R,pc)->pi[(pc) - CT(R,pc)->start])
#define AIN(R,pc)	((R)->antin + (size_t)((pc) - (R)->h) * (size_t)(R)->ns)
#define AOUT(R,pc)	((R)->antout + (size_t)((pc) - (R)->h) * (size_t)(R)->ns)
#define IN(R,n)		((R)->nodes[n].in)
#define OUT(R,n)	((R)->nodes[n].out)
#define FORCED(R,n)	((R)->nodes[n].forced)

#define TR_CHUNK	((size_t)16 << 10)

/* memory that lives as long as the compilation; 'tmem': zeroed */
static void *tmemraw (TR *R, size_t n) {
  char *m;
  n = (n + 16) & ~(size_t)15;  /* (never 0) */
  if (n > R->left) {
    size_t k = n > TR_CHUNK ? n : TR_CHUNK;
    void **c = (void **)malloc(16 + k);
    if (c == NULL) { R->why = "out of memory"; return NULL; }
    *c = R->mem; R->mem = c;
    R->top = (char *)c + 16; R->left = k;
  }
  m = R->top;
  R->top += n; R->left -= n;
  return m;
}

static void *tmem (TR *R, size_t n) {
  void *m = tmemraw(R, n);
  return m ? memset(m, 0, n) : NULL;
}

#define GROW(R,arr,n,max,T)  \
  { if ((n) >= (max)) {  \
      int k_ = (max) ? 2 * (max) : 128;  \
      T *a_ = (T *)realloc((arr), (size_t)k_ * sizeof(T));  \
      if (a_ == NULL) { (R)->why = "out of memory"; return -1; }  \
      (arr) = a_; (max) = k_; } }


/*
** {======================================================
** Speculation: values and types in the live frame (compile time)
** =======================================================
*/

static int tagtype (const TValue *v) {
  if (v == NULL) return TY_UNK;
  return ttisinteger(v) ? TY_INT : ttisfloat(v) ? TY_FLT : TY_UNK;
}

static int tgt (TR *R, int pc, int h) {
  Ctx *c = CT(R, pc);
  if (R->retto[pc] >= 0) return R->retto[pc];
  if (pc - c->start >= c->n) return pc;  /* (padding) */
  return c->start + luaJ_t1target(c->p, pc - c->start, h);
}

static TRFb *findfact (TRVer *v, const Proto *p, int pc, int slot, int hoist) {
  int i;
  for (i = 0; i < v->nfb; i++)
    if (v->fb[i].p == p && v->fb[i].pc == pc && v->fb[i].slot == slot &&
        (hoist ? v->fb[i].ty == FB_NOHOIST - 1 + hoist
               : v->fb[i].ty < FB_NOHOIST))
      return &v->fb[i];
  return NULL;
}

static TRFb *findfb (TR *R, int pc, int slot, int hoist) {
  Ctx *c = CT(R, pc);
  return findfact(R->v, c->p, pc - c->start, slot - c->off, hoist);
}

static const TValue *frameval (TR *R, int s) {
  if (s >= R->nr) return R->cl->upvals[s - R->nr]->v.p;
  if (R->base + s >= R->L->stack_last.p) return NULL;
  return s2v(R->base + s);
}

/* the slots the instruction at pc writes: 'lo' to 'hi' - 1 */
static void wrslots (TR *R, int pc, int *lo, int *hi) {
  Instruction i = R->code[pc];
  OpCode op = GET_OPCODE(i);
  int a = GETARG_A(i), n = (testAMode(op) != 0);
  switch (op) {
    case OP_CALL: case OP_VARARG: n = 256; break;  /* all from A */
    case OP_TFORCALL: a += 3; n = 256; break;
    case OP_SELF: n = 2; break;
    case OP_LOADNIL: n = GETARG_B(i) + 1; break;
    case OP_FORLOOP: case OP_FORPREP: n = 3; break;
    case OP_TESTSET: n = 1; break;
    case OP_SETUPVAL: a = R->nr; n = 256; break;  /* any upvalue */
    case OP_SETTABUP: case OP_SETTABLE: case OP_SETI: case OP_SETFIELD:
    case OP_JMP: case OP_EXTRAARG: case OP_SETLIST: n = 0; break;
    default: break;
  }
  if (n == 0) a = 0;  /* (A may be no slot) */
  *lo = a; *hi = a + n;
}

static const TValue *specdef (TR *R, int pc, int depth, int *ty);

/* the value slot 's' probably has when 'pc' runs, or NULL ('*ty': its
   type when only that is known) */
static const TValue *specval (TR *R, int pc, int s, int depth, int *ty) {
  int q, lo, hi;
  *ty = TY_UNK;
  if (depth > 6) return NULL;
  for (q = pc - 1; q >= (R->ctxof[pc] ? CT(R, pc)->start : R->h); q--) {
    OpCode op = GET_OPCODE(R->code[q]);
    if (R->ctxof[q] != R->ctxof[pc]) continue;
    if (op == OP_EXTRAARG || op == OP_MMBIN || op == OP_MMBINI ||
        op == OP_MMBINK) continue;
    wrslots(R, q, &lo, &hi);
    if (s >= lo && s < hi && (s < R->nr || op == OP_SETUPVAL)) {
      const TValue *v;
      if (op == OP_FORPREP && s == GETARG_A(R->code[q]) + 2 && R->live > q &&
          R->live <= q + 1 + GETARG_Bx(R->code[q]) && !luaJ_mutated("t2.ver.index"))
        return frameval(R, s);  /* (compiled in mid-loop: its index now) */
      if (op == OP_FORPREP) {  /* the loop's type: that of its start */
        v = specval(R, q, GETARG_A(R->code[q]), depth + 1, ty);
        if (*ty == TY_UNK) *ty = tagtype(v);
        if (*ty == TY_UNK) *ty = TY_INT;
        return NULL;
      }
      if (op == OP_SELF && s == GETARG_A(R->code[q]) + 1)
        return specval(R, q, GETARG_B(R->code[q]), depth + 1, ty);
      if (findfb(R, q, s, 0) != NULL) {
        *ty = findfb(R, q, s, 0)->ty;  /* seen */
        return NULL;
      }
      v = specdef(R, q, depth + 1, ty);
      if (v != NULL || *ty != TY_UNK) return v;
      break;
    }
  }
  if (R->ctxof[pc] > 0) {  /* a parameter: the caller's argument */
    Ctx *c = CT(R, pc);
    if (s >= c->off + c->p->numparams) return NULL;
    return specval(R, c->callpc, s, depth + 1, ty);
  }
  return frameval(R, s);
}

/* t[k], 'k' a short string, through tables in '__index' */
static const TValue *tabget (TR *R, const TValue *t, const TValue *k) {
  int lvl;
  for (lvl = 0; lvl < 3 && t != NULL && ttistable(t); lvl++) {
    Table *mt = hvalue(t)->metatable;
    const TValue *v = luaH_Hgetshortstr(hvalue(t), tsvalue(k));
    if (!isempty(v)) return v;
    t = mt ? luaH_Hgetshortstr(mt, G(R->L)->tmname[TM_INDEX]) : NULL;
  }
  return NULL;
}

#define MAXSAMPLE	64
/* t[k], or another value of the array */
static const TValue *arrval (const TValue *t, lua_Integer k, TValue *buf) {
  Table *h;
  if (t == NULL || !ttistable(t)) return NULL;
  h = hvalue(t);
  if (l_castS2U(k) - 1u >= h->asize) {
    int n = h->asize < MAXSAMPLE ? (int)h->asize : MAXSAMPLE;
    for (k = 1; k <= n && tagisempty(*getArrTag(h, k - 1)); k++) ;
    if (k > n) return NULL;
  }
  if (tagisempty(*getArrTag(h, k - 1))) return NULL;
  farr2val(h, k - 1, *getArrTag(h, k - 1), buf);
  return buf;
}

/* the value the instruction at 'pc' probably defines (its R[A]) */
static const TValue *specdef (TR *R, int pc, int depth, int *ty) {
  Instruction i = R->code[pc];
  const TValue *t, *k;
  int d;
  *ty = TY_UNK;
  if (depth > 6) return NULL;
  switch (GET_OPCODE(i)) {
    case OP_MOVE: return specval(R, pc, GETARG_B(i), depth, ty);
    case OP_GETUPVAL: return CT(R, pc)->cl->upvals[GETARG_B(i)]->v.p;
    case OP_GETTABUP:
      return tabget(R, CT(R, pc)->cl->upvals[GETARG_B(i)]->v.p, &KT(R, pc)[GETARG_C(i)]);
    case OP_SELF: case OP_GETFIELD:
      t = specval(R, pc, GETARG_B(i), depth, &d);
      return tabget(R, t, &KT(R, pc)[GETARG_C(i)]);
    case OP_GETI:
      t = specval(R, pc, GETARG_B(i), depth, &d);
      return arrval(t, GETARG_C(i), &R->specbuf[depth]);
    case OP_GETTABLE:
      t = specval(R, pc, GETARG_B(i), depth, &d);
      k = specval(R, pc, GETARG_C(i), depth, &d);
      if (k != NULL && ttisshrstring(k)) return tabget(R, t, k);
      return arrval(t, (k != NULL && ttisinteger(k)) ? ivalue(k) : 1,
                    &R->specbuf[depth]);
    case OP_LOADI: case OP_LEN: *ty = TY_INT; return NULL;
    case OP_LOADF: *ty = TY_FLT; return NULL;
    case OP_LOADK: return &KT(R, pc)[GETARG_Bx(i)];
    case OP_DIV: case OP_DIVK: case OP_POW: case OP_POWK:
      *ty = TY_FLT; return NULL;
    case OP_BAND: case OP_BOR: case OP_BXOR: case OP_BANDK: case OP_BORK:
    case OP_BXORK: case OP_SHL: case OP_SHR: case OP_SHLI: case OP_SHRI:
    case OP_BNOT:
      *ty = TY_INT; return NULL;
    case OP_ADDK: case OP_SUBK: case OP_MULK: case OP_ADDI: case OP_MODK:
    case OP_IDIVK: case OP_UNM:
      t = specval(R, pc, GETARG_B(i), depth, &d);
      if (GET_OPCODE(i) == OP_ADDI && t != NULL && ttisinteger(t)) {
        TValue *o = &R->specbuf[depth];
        setivalue(o, intop(+, ivalue(t), GETARG_sC(i)));
        return o;
      }
      if (GET_OPCODE(i) != OP_ADDI && GET_OPCODE(i) != OP_UNM && d != TY_ANY &&
          ttisfloat(&KT(R, pc)[GETARG_C(i)])) { *ty = TY_FLT; return NULL; }
      *ty = d ? d : tagtype(t);
      return NULL;
    case OP_ADD: case OP_SUB: case OP_MUL: case OP_MOD: case OP_IDIV: {
      int d2;
      t = specval(R, pc, GETARG_B(i), depth, &d);
      if (d == 0) d = tagtype(t);
      t = specval(R, pc, GETARG_C(i), depth, &d2);
      if (d2 == 0) d2 = tagtype(t);
      *ty = (d == TY_FLT || d2 == TY_FLT) ? TY_FLT
          : (d == TY_ANY || d2 == TY_ANY) ? TY_UNK
          : (d == TY_NUM || d2 == TY_NUM) ? TY_NUM : (d && d2) ? TY_INT : 0;
      return NULL;
    }
    case OP_CALL: {
      const char *nm = luaJ_stencilname(PI(R, pc)->st);
      if (GETARG_C(i) != 2) return NULL;
      if (R->inl[pc]) {  /* the value it returns */
        Ctx *c = &R->ctx[R->inl[pc]];
        int q;
        for (q = c->start; q < c->start + c->n; q++)
          if (R->ctxof[q] == R->inl[pc] && R->retto[q] >= 0 &&
              GET_OPCODE(R->code[q]) == OP_MOVE)
            return specval(R, q, GETARG_B(R->code[q]), depth, ty);
        return NULL;
      }
      if (!strcmp(nm, "CALL__mfloor") || !strcmp(nm, "CALL__ibyte") ||
          !strcmp(nm, "CALL__mceil")) *ty = TY_INT;
      else if (!strcmp(nm, "CALL__msqrt") || !strcmp(nm, "CALL__msin") ||
               !strcmp(nm, "CALL__mcos") || !strcmp(nm, "CALL__mexp"))
        *ty = TY_FLT;
      return NULL;
    }
    default: return NULL;
  }
}

/* the type to expect in slot 's' (in memory) when 'pc' uses it as a
   number: INT or FLT, or ANY when it is no number or has several types */
static int guessn (TR *R, int pc, int s) {
  const TRFb *f = findfb(R, pc, s, 0);
  const TValue *v;
  int ty;
  if (f != NULL) return f->ty;
  v = specval(R, pc, s, 0, &ty);
  if (ty != TY_UNK) return ty;
  ty = tagtype(v);
  if (ty != TY_UNK) return ty;
  if (v != NULL && (ttisstring(v) || ttisboolean(v) || ttisfunction(v)))
    return TY_ANY;
  switch (GET_OPCODE(R->code[pc])) {  /* no idea: wrong at most once */
    case OP_DIV: case OP_DIVK: return TY_FLT;
    case OP_EQ: case OP_EQK: case OP_EQI: return TY_ANY;
    case OP_ADDK: case OP_SUBK: case OP_MULK:
      return ttisfloat(&KT(R, pc)[GETARG_C(R->code[pc])]) ? TY_FLT : TY_INT;
    default: return TY_INT;
  }
}

static int guess (TR *R, int pc, int s) {
  int ty = guessn(R, pc, s);
  return ty == TY_NUM ? TY_ANY : ty;
}

/* expected type of the value the instruction at 'pc' puts in slot 'a'. */
static int guessdef (TR *R, int pc, int a) {
  const TRFb *f = findfb(R, pc, a, 0);
  const TValue *v;
  int ty;
  if (f != NULL) ty = f->ty;
  else {
    v = specdef(R, pc, 0, &ty);
    if (ty == TY_UNK) ty = tagtype(v);
    if (ty == TY_UNK && v == NULL && R->ctxof[pc] == 0)
      ty = tagtype(frameval(R, a));
  }
  return ty == TY_UNK ? TY_ANY : ty;
}

static int guesstab (TR *R, int pc, int s) {
  const TValue *v;
  int ty;
  if (findfb(R, pc, s, 0)) return 0;
  v = specval(R, pc, s, 0, &ty);
  return v != NULL && ttistable(v);
}

/* the typed result to compute for the load at 'pc' into slot 'a': INT,
   FLT, TAB, or 0 for any value into the slot */
static int desttype (TR *R, int pc, int a) {
  int w = AOUT(R, pc)[a], ty = TY_ANY;
  if (w & W_NUM) ty = guessdef(R, pc, a);
  if (ty == TY_NUM) return 0;
  if (ty != TY_ANY) return ty;
  if ((w & W_TAB) && findfb(R, pc, a, 0) == NULL) {
    const TValue *v = specdef(R, pc, 0, &ty);
    if (v != NULL && ttistable(v)) return TY_TAB;
  }
  return 0;
}

/* }====================================================== */


/*
** {======================================================
** Plans: which kind of code an instruction gets (types permitting)
** =======================================================
*/

enum { P_BRIDGE, P_TM, P_ARITH, P_UNM, P_CMP, P_MOVE, P_LOADN, P_GET, P_SET,
       P_GETFIELD, P_SETFIELD, P_GETUPV, P_SETUPV, P_FORLOOP, P_MATH1,
       P_JMP, P_INLINE, P_RETJ, P_NIL };

static int stidx (const char *fmt, ...) __attribute__((format(printf, 1, 2)));
static int stidx (const char *fmt, ...) {
  char buf[64];
  va_list ap;
  va_start(ap, fmt);
  vsnprintf(buf, sizeof(buf), fmt, ap);
  va_end(ap);
  if (trdebug() > 1 && luaJ_findstencil(buf) < 0)
    fprintf(stderr, "[jit] tier2: no stencil %s\n", buf);
  return luaJ_findstencil(buf);
}

/* the register-preserving copy of the tier-1 stencil of 'pc', or -1 */
static int tmst (TR *R, int pc) {
  OpCode op = GET_OPCODE(R->code[pc]);
  if (R->ctxof[pc] > 0 && (op == OP_GETUPVAL || op == OP_SETUPVAL ||
                           op == OP_GETTABUP || op == OP_SETTABUP))
    return -1;  /* (they use the running closure) */
  if (op == OP_LEN && R->loop[pc] < 0)
    return -1;  /* (outside inner loops: the bridge leaves these the registers) */
  return stidx("tm_%s", luaJ_stencilname(PI(R, pc)->st));
}

/* the math builtin with a register version that 'pc' calls: 1 floor,
   2 sqrt, 3 abs, or 0; '*fn': the C function */
static int mathop (TR *R, int pc, lua_CFunction *fn) {
  Instruction i = R->code[pc];
  int st = PI(R, pc)->st, ty;
  if (GETARG_B(i) != 2 || GETARG_C(i) != 2) return 0;
  if (st == JIT_ST_CALL__mfloor || st == JIT_ST_CALL__msqrt ||
      st == JIT_ST_CALL__mabs)
    *fn = luaJ_intr_cfn(st);
  else if (st == JIT_ST_CALL || st == JIT_ST_CALL__self) {
    const TValue *v = specval(R, pc, GETARG_A(i), 0, &ty);
    if (v == NULL || !ttislcf(v)) return 0;
    *fn = fvalue(v);
  }
  else return 0;
  return *fn == luaJ_math_floor ? 1 : *fn == luaJ_math_sqrt ? 2 :
         *fn == luaJ_math_abs ? 3 : 0;
}

/* arithmetic with a float result when one operand is a float */
#define ISADDMUL(op)  ((op) == OP_ADD || (op) == OP_SUB || (op) == OP_MUL ||  \
	(op) == OP_DIV || (op) == OP_ADDK || (op) == OP_SUBK ||  \
	(op) == OP_MULK || (op) == OP_DIVK)

static int makeplan (TR *R, int pc) {
  Instruction i = R->code[pc];
  OpCode op = GET_OPCODE(i);
  int mem;
  int a = GETARG_A(i), b = getarg(i, POS_B, SIZE_B),
      c = getarg(i, POS_C, SIZE_C);
  if (pc - CT(R, pc)->start >= CT(R, pc)->n) return P_BRIDGE;  /* padding */
  if (R->retto[pc] >= 0)
    return op == OP_MOVE ? P_MOVE : op == OP_JMP ? P_RETJ : P_NIL;
  if (R->inl[pc]) return P_INLINE;
  mem = tmst(R, pc) >= 0 ? P_TM : P_BRIDGE;
  switch (op) {
    case OP_ADD: case OP_SUB: case OP_MUL: case OP_DIV: case OP_MOD:
    case OP_IDIV: case OP_BAND: case OP_BOR: case OP_BXOR: case OP_SHL:
    case OP_SHR: {
      int x = guess(R, pc, b), y = guess(R, pc, c);
      if (ISADDMUL(op)) {  /* (decided by 'lower') */
        x = guessn(R, pc, b); y = guessn(R, pc, c);
      }
      if (x == TY_ANY || y == TY_ANY) return mem;
      if ((op == OP_MOD || op == OP_IDIV || op >= OP_BAND) &&
          (x == TY_FLT || y == TY_FLT)) return mem;
      return P_ARITH;
    }
    case OP_ADDK: case OP_SUBK: case OP_MULK: case OP_DIVK: case OP_MODK:
    case OP_IDIVK: case OP_BANDK: case OP_BORK: case OP_BXORK:
    case OP_ADDI: case OP_SHRI: case OP_SHLI: {
      int x = guess(R, pc, b);
      if (ISADDMUL(op) &&
          ttisfloat(&KT(R, pc)[c])) x = guessn(R, pc, b);
      if (x == TY_ANY) return mem;
      if (op == OP_MODK || op == OP_IDIVK || op == OP_BANDK ||
          op == OP_BORK || op == OP_BXORK) {
        const TValue *k = &KT(R, pc)[c];
        if (x == TY_FLT || !ttisinteger(k)) return mem;
        if ((op == OP_MODK || op == OP_IDIVK) &&
            l_castS2U(ivalue(k)) + 1u <= 1u) return mem;
      }
      if ((op == OP_SHRI || op == OP_SHLI) && x == TY_FLT) return mem;
      return P_ARITH;
    }
    case OP_UNM: return guess(R, pc, b) == TY_ANY ? mem : P_UNM;
    case OP_EQ: case OP_LT: case OP_LE: {
      int x = guess(R, pc, a), y = guess(R, pc, b);
      return (x == y && x != TY_ANY) ? P_CMP : mem;
    }
    case OP_EQK: {
      const TValue *k = &KT(R, pc)[b];
      return (tagtype(k) != TY_UNK && guess(R, pc, a) == tagtype(k)) ? P_CMP
                                                                     : mem;
    }
    case OP_EQI: case OP_LTI: case OP_LEI: case OP_GTI: case OP_GEI:
      return guess(R, pc, a) == TY_ANY ? mem : P_CMP;
    case OP_MOVE: return P_MOVE;
    case OP_LOADI: case OP_LOADF: return P_LOADN;
    case OP_LOADK: return tagtype(&KT(R, pc)[GETARG_Bx(i)]) ? P_LOADN : mem;
    case OP_JMP: return P_JMP;
    case OP_GETTABLE:
      return guess(R, pc, c) == TY_INT ? P_GET : mem;
    case OP_GETI: return P_GET;
    case OP_SETTABLE:
      return guess(R, pc, b) == TY_INT ? P_SET : mem;
    case OP_SETI: return P_SET;
    case OP_GETFIELD: return P_GETFIELD;
    case OP_SETFIELD: return !GETARG_k(i) ? P_SETFIELD : mem;
    case OP_GETUPVAL: return P_GETUPV;
    case OP_SETUPVAL: return R->ctxof[pc] ? mem : P_SETUPV;
    case OP_FORLOOP: return P_FORLOOP;
    case OP_CALL: {
      lua_CFunction fn;
      if (mathop(R, pc, &fn) && guess(R, pc, a + 1) != TY_ANY) return P_MATH1;
      return mem;
    }
    default: return mem;
  }
}

/* }====================================================== */


/*
** {======================================================
** ANT: slots used as a number on some path before a bridge or a new
** value (backward, on pcs)
** =======================================================
*/

/* successors of 'pc' inside or outside the region */
static int succs (TR *R, int pc, int *t) {
  Instruction i = R->code[pc];
  OpCode op = GET_OPCODE(i);
  int n = 0;
  if (R->retto[pc] >= 0) { t[0] = R->retto[pc]; return 1; }
  if (R->inl[pc]) { t[0] = R->ctx[R->inl[pc]].start; return 1; }
  switch (op) {
    case OP_RETURN: case OP_RETURN0: case OP_RETURN1: case OP_TAILCALL:
      return 0;
    case OP_JMP: case OP_TFORPREP:
      t[0] = tgt(R, pc, JIT_HOLE_TARGET); return 1;
    case OP_FORPREP: case OP_FORLOOP: case OP_TFORLOOP:
      t[n++] = pc + 1;
      t[n++] = tgt(R, pc, JIT_HOLE_TARGET); return n;
    case OP_LFALSESKIP: t[0] = pc + 2; return 1;
    default:
      if (op >= OP_EQ && op <= OP_TESTSET) {
        t[0] = pc + 2; t[1] = tgt(R, pc, JIT_HOLE_TARGET);
        return 2;
      }
      t[0] = tgt(R, pc, JIT_HOLE_CONT);
      return 1;
  }
}

static int numuses (TR *R, int pc, int *u) {
  Instruction i = R->code[pc];
  OpCode op = GET_OPCODE(i);
  int a = GETARG_A(i), b = getarg(i, POS_B, SIZE_B),
      c = getarg(i, POS_C, SIZE_C);
  switch (R->plan[pc]) {
    case P_ARITH:
      u[0] = b;
      if (op >= OP_ADD && op <= OP_SHR) { u[1] = c; return 2; }
      return 1;
    case P_UNM: u[0] = b; return 1;
    case P_CMP:
      u[0] = a;
      if (op == OP_EQ || op == OP_LT || op == OP_LE) { u[1] = b; return 2; }
      return 1;
    case P_GET: u[0] = c; return op == OP_GETTABLE;
    case P_SET: u[0] = b; return op == OP_SETTABLE;
    case P_FORLOOP: u[0] = a; u[1] = a + 2; u[2] = a + 1; return 3;
    case P_MATH1: u[0] = a + 1; return 1;
    default: return 0;
  }
}

/* the slot used as a table, or -1 */
static int tabuse (TR *R, int pc) {
  Instruction i = R->code[pc];
  switch (R->plan[pc]) {
    case P_GET: case P_GETFIELD: return GETARG_B(i);
    case P_SET: case P_SETFIELD: return GETARG_A(i);
    default: return -1;
  }
}

#define ADDW(x,w)	{ int w_ = (w); if (w_ & ~(x)) { (x) |= (unsigned char)w_; changed = 1; } }

/* add the bits of n bytes 's' to 'd'; are there new ones? */
static int addall (unsigned char *d, const unsigned char *s, int n) {
  uint64_t x, y, more = 0;
  int changed = 0;
  for (; n >= 8; n -= 8, d += 8, s += 8) {
    memcpy(&x, d, 8); memcpy(&y, s, 8);
    more |= y & ~x; x |= y;
    memcpy(d, &x, 8);
  }
  for (; n > 0; n--, d++, s++) ADDW(*d, *s)
  return changed | (more != 0);
}

static int ant (TR *R) {
  int pc, k, j, lo, hi, changed, t[2], u[4];
  do {
    changed = 0;
    for (pc = R->vn - 1; pc >= R->h; pc--) {
      unsigned char *o = AOUT(R, pc), *n = AIN(R, pc);
      Instruction i = R->code[pc];
      OpCode op = GET_OPCODE(i);
      int pl = R->plan[pc], a = GETARG_A(i);
      if (!inr(R, pc)) continue;
      k = succs(R, pc, t);
      for (j = 0; j < k; j++)
        if (inr(R, t[j])) changed |= addall(o, AIN(R, t[j]), R->ns);
      if (pl != P_BRIDGE) {
        wrslots(R, pc, &lo, &hi);
        if (lo < R->nr && hi > R->nr) hi = R->nr;
        if (op == OP_FORLOOP || pl == P_INLINE) lo = hi = 0;
        changed |= addall(n, o, lo);
        if (hi < R->ns) changed |= addall(n + hi, o + hi, R->ns - hi);
      }
      if (op == OP_MOVE) ADDW(n[GETARG_B(i)], o[a])
      else if (op == OP_GETUPVAL && !R->ctxof[pc])
        ADDW(n[R->nr + GETARG_B(i)], o[a])
      else if (op == OP_SETUPVAL)
        ADDW(n[a], o[R->nr + GETARG_B(i)] & W_NUM)
      k = numuses(R, pc, u);
      for (j = 0; j < k; j++) ADDW(n[u[j]], W_NUM)
      if (pl == P_INLINE || pl == P_MATH1) ADDW(n[a], W_FUN)
      if ((j = tabuse(R, pc)) >= 0 && !(n[j] & W_TAB) && guesstab(R, pc, j))
        ADDW(n[j], W_TAB)
    }
  } while (changed);
  return 1;
}

/* }====================================================== */


/*
** {======================================================
** Items, exits, stubs (EMIT)
** =======================================================
*/

static Ref ref (int kind, int v) {
  Ref r; r.kind = kind; r.v = v; r.abs = NULL; return r;
}

static int newitem (TR *R, int st) {
  Item *it;
  if (st < 0) { R->why = "missing stencil"; return -1; }
  GROW(R, R->items, R->nitems, R->maxitems, Item)
  it = &R->items[R->nitems];
  memset(it, 0, sizeof(*it));
  it->st = st;
  it->kc = it->t1pc = -1;
  it->pushed = (R->pop > 0);
  it->srcpc = R->pc; it->role = R->role;
  return R->nitems++;
}

static int poolk (TR *R, uint64_t bits) {
  int i;
  for (i = 0; i < R->npool; i++)
    if (R->pool[i] == bits) return i;
  GROW(R, R->pool, R->npool, R->maxpool, uint64_t)
  R->pool[R->npool] = bits;
  return R->npool++;
}
static int poolf (TR *R, lua_Number x) {
  uint64_t b; memcpy(&b, &x, 8); return poolk(R, b);
}
static int pooli (TR *R, lua_Integer x) { return poolk(R, (uint64_t)x); }

static int slotitem (TR *R, int st, int slot) {
  int it = newitem(R, st);
  if (it >= 0) R->items[it].ra = (uint32_t)slot * sizeof(StackValue);
  return it;
}

static Snap snap (TR *R) {
  Snap s;
  s.st = (State *)tmemraw(R, (size_t)R->ns * sizeof(State));
  s.reg = (signed char *)tmemraw(R, (size_t)R->ns);
  if (s.st == NULL || s.reg == NULL) { s.st = NULL; return s; }
  memcpy(s.st, R->cur, (size_t)R->ns * sizeof(State));
  memcpy(s.reg, R->creg, (size_t)R->ns);
  return s;
}

/* an exit with the current state: to tier 1 or the interpreter at 'tpc',
   or a failed guard on 'slot' */
static Ref newexit (TR *R, int kind, int tpc, int gpc, int slot, int hoist) {
  int i, s;
  Exit *x;
  if (R->mode != M_EMIT) return ref(K_NEXT, 0);
  for (i = 0; i < R->nexits; i++) {
    x = &R->exits[i];
    if (x->kind != kind || x->tpc != tpc || x->slot != slot ||
        x->hoist != (hoist | gpc << 2) || x->pushed != R->pop) continue;
    for (s = 0; s < R->ns; s++) {
      int v = x->s.st[s], c = R->cur[s];
      if (!((v | c) & ST_DIRTY)) continue;
      if ((v != c || ((v & ST_REG) && x->s.reg[s] != R->creg[s]))) break;
      if ((v & ST_COPY) && (x->s.st[SRC(v)] != R->cur[SRC(v)] ||
                            x->s.reg[SRC(v)] != R->creg[SRC(v)])) break;
    }
    if (s == R->ns || luaJ_mutated("t2.exit.share")) return ref(K_EXIT, i);
  }
  if (R->nexits >= R->maxexits) {
    int k = R->maxexits ? 2 * R->maxexits : 128;
    Exit *a = (Exit *)realloc(R->exits, (size_t)k * sizeof(Exit));
    if (a == NULL) { R->why = "out of memory"; return ref(K_EXIT, -1); }
    R->exits = a; R->maxexits = k;
  }
  x = &R->exits[R->nexits];
  x->kind = kind; x->tpc = tpc; x->slot = slot;
  x->hoist = hoist | gpc << 2; x->item = -1; x->pushed = R->pop;
  x->s = snap(R);
  if (x->s.st == NULL) return ref(K_EXIT, -1);
  return ref(K_EXIT, R->nexits++);
}

static int storeslot (TR *R, int ty, int reg, int slot) {
  return slotitem(R, stidx(ty == TY_INT ? "t2_sti_%d" : ty == TY_FLT
                           ? "t2_stf_%d" : "tm_stt_%d", reg), slot) >= 0;
}

/* an item on upvalue 's' (a slot after the frame's) of the running closure */
static int upvitem (TR *R, int st, int s) {
  int it = newitem(R, st);
  if (it >= 0)
    R->items[it].uvb = (uint32_t)(offsetof(LClosure, upvals) +
                                  (size_t)(s - R->nr) * sizeof(UpVal *));
  return it;
}

/* load slot (or upvalue) 's' into 'reg'; 'known': its tag is known */
static int loaditem (TR *R, int s, int ty, int known, int reg) {
  if (s >= R->nr) {
    return upvitem(R, stidx(ty == TY_INT ? "tm_getupi_%d" : ty == TY_FLT
                            ? "tm_getupf_%d" : "tm_getupt_%d", reg), s);
  }
  if (known)
    return slotitem(R, stidx(ty == TY_INT ? "t2_lmi_%d" : ty == TY_FLT
                             ? "t2_lmf_%d" : "tm_lmt_%d", reg), s);
  return slotitem(R, stidx(ty == TY_INT ? "t2_ldi_%d" : ty == TY_FLT
                           ? "t2_ldf_%d" : "tm_ldt_%d", reg), s);
}

static int chkitem (TR *R, int s, int ty) {
  return slotitem(R, ty == TY_INT ? JIT_ST_t2_chki : ty == TY_FLT
                     ? JIT_ST_t2_chkf : JIT_ST_tm_chkt, s);
}

#define srcof(R,s)	((R)->cur[s] & ST_COPY ? SRC((R)->cur[s]) : (s))

/* (EMIT) the value of 'b', a slot or upvalue, into the memory of slot 'k' */
static int copymem (TR *R, int k, int b) {
  int it;
  if (R->cur[b] & ST_REG)
    return storeslot(R, TYPE(R->cur[b]), R->creg[b], k);
  if (b >= R->nr) {
    if ((it = upvitem(R, JIT_ST_tr_movup, b)) < 0) return 0;
    R->items[it].ra = (uint32_t)k * sizeof(StackValue);
    return 1;
  }
  if ((it = slotitem(R, JIT_ST_t2_movemem, k)) < 0) return 0;
  R->items[it].rb = (uint32_t)b * sizeof(StackValue);
  return 1;
}

/* bring the memory of slot 's' up to date; its register (or that it is a
   copy) stays valid */
static int flush1 (TR *R, int s) {
  if (!(R->cur[s] & ST_DIRTY)) return 1;
  R->cur[s] &= (State)~ST_DIRTY;
  if (R->mode != M_EMIT) return 1;
  if (R->cur[s] & ST_COPY) return copymem(R, s, SRC(R->cur[s]));
  return storeslot(R, TYPE(R->cur[s]), R->creg[s], s);
}

/* }====================================================== */


/*
** {======================================================
** Nodes, routes and edges
** =======================================================
*/

static int newnode (TR *R, int pc, int ver) {
  TNode *n;
  if (R->nnodes >= R->maxnodes) return -1;
  n = &R->nodes[R->nnodes];
  memset(n, 0, sizeof(*n));
  n->pc = pc; n->item = -1;
  n->in = (State *)tmem(R, (size_t)R->ns * (2 * sizeof(State) + 1));
  if (n->in == NULL) return -1;
  n->out = n->in + R->ns;
  n->forced = (unsigned char *)(n->out + R->ns);
  n->facts = (Facts *)tmem(R, (size_t)R->ns * sizeof(Facts));
  if (n->facts == NULL) return -1;
  R->vers[(pc - R->h) * TR_MAXVER + ver] = R->nnodes;
  return R->nnodes++;
}

#define nohoist(R,pc,s)	(findfb(R, pc, s, 1) != NULL)

/* what the state 'v' of slot 'k' in 's' is once a pending copy is done */
static int settled (const State *s, int k) {
  int v = s[k];
  if (v & ST_COPY) {
    int f = s[SRC(v)];
    return (f & ST_REG) ? (TYPE(f) | ST_REG | (v & ST_DIRTY)) :
           (f == ST_NUM) ? f : TYPE(f);
  }
  return (v & ST_FUN) ? 0 : v;
}

/* the state at the start of 'N' of a slot that has the states 'v' on an
   edge and 'o' on the others; 'w': what the code after N asks for */
static int meet (TR *R, TNode *N, int k, int v, int o, int w,
                 unsigned char *forced) {
  if (*forced && o == ST_NUM)  /* (a third edge may bring no number) */
    return (ISNUM(v) || luaJ_mutated("t2.meet.num")) ? o : 0;
  if (*forced || v == o) return o;
  if (ISNUM(v) && ISNUM(o) && k < R->nr &&
      (v == ST_NUM || o == ST_NUM || TYPE(v) != TYPE(o))) {
    *forced = 1; return ST_NUM;
  }
  if (TYPE(v) && TYPE(o) && TYPE(v) != TYPE(o)) {
    *forced = 1;
    return luaJ_mutated("t2.meet.type") ? o : 0;
  }
  if ((v & ST_REG) && (o & ST_REG)) return o | v;
  if ((v | o) & ST_REG) {
    int rg = (v & ST_REG) ? v : o, mm = (v & ST_REG) ? o : v;
    if (WANTS(w, TYPE(rg)) && !nohoist(R, N->pc, k)) return rg;
    return (TYPE(mm) == TYPE(rg)) ? TYPE(rg) : 0;
  }
  if (TYPE(v) == TYPE(o)) return o;
  /* known on one side: checked on the edges of the other */
  return (WANTS(w, TYPE(v | o)) && !nohoist(R, N->pc, k)) ? TYPE(v | o) : 0;
}

/* the state 's' as the target sees it: a clean register that no one uses
   before the next bridge is dropped */
static void merge (TR *R, int m, const State *s) {
  TNode *N = &R->nodes[m];
  State *d = IN(R, m);
  unsigned char *F = FORCED(R, m), *A = R->tmpw;
  int k, changed = 0;
  memcpy(A, AIN(R, N->pc), (size_t)R->ns);
  for (k = 0; k < R->nr; k++)  /* a use of a copy is one of its source */
    if (s[k] & ST_COPY) A[SRC(s[k])] |= AIN(R, N->pc)[k];
  for (k = R->ns - 1; k >= 0; k--) {  /* (sources that are upvalues first) */
    int v = s[k], o = d[k], n, up = (k >= R->nr && k != ROOM(R));
    if ((v & (ST_REG | ST_DIRTY)) == ST_REG && !WANTS(A[k], TYPE(v)))
      v = up ? FUNOF(FN_ANY) : TYPE(v);
    if (N->dirty == 0) n = ((v & ST_REG) && nohoist(R, N->pc, k)) ? 0 : v;
    else if (v == o) n = o;
    else if (SAMECOPY(v, o)) n = v | o;
    else if (up && v && o)
      n = !((v | o) & ST_REG) || F[k] || ((v & o & ST_REG) &&
          TYPE(v) != TYPE(o)) || nohoist(R, N->pc, k) ? FUNOF(FN_ANY)
          : (v & ST_REG) ? v : o;
    else
      n = meet(R, N, k, settled(s, k), settled(d, k), A[k], &F[k]);
    if (up && !(n & (ST_REG | ST_FUN))) n = 0;
    if ((n & ST_COPY) && SRC(n) >= R->nr && d[SRC(n)] == 0) n = 0;
    if (n != o) { d[k] = (State)n; changed = 1; }
  }
  for (k = 0; k < R->ns; k++) {
    Facts f = N->dirty == 0 ? R->facts[k] : N->facts[k] &
              (luaJ_mutated("t2.fact.meet") ? ~(Facts)0 : R->facts[k]);
    if (f != N->facts[k]) { N->facts[k] = f; changed = 1; }
  }
  if (changed || N->dirty == 0) N->dirty = 2;
}

/*
** Facts.  Between two bridges no table is resized, no collection runs and no
** other code: what does that is a bridge, or a slow path, which leaves.  A
** node keeps its place, its key, and the type of its value, but for a store
** of any value to a string key ('nofacts'), which may change the type or put
** a new key in a node without a value.  Stores from number registers keep the
** type.  Facts belong to values: a slot that changes gets those of the new one.
** The floats of a loop go with a store of another type by an integer key, and
** when it starts again, with another range ('noitems').
*/
#define nofacts(R)	memset((R)->facts, 0, (size_t)(R)->ns * sizeof(Facts))

/* forget the items of loop 'l', or of all (-1) */
static void noitems (TR *R, int l) {
  Facts f = 0;
  int i, s;
  for (i = 0; i < R->nlayout; i++) {
    const Layout *y = &R->layout[i];
    if (y->key == NULL && (l < 0 || (int)y->nc == l)) f |= (Facts)1 << i;
  }
  for (s = 0; f && s < R->ns; s++) R->facts[s] &= ~f;
}

/* from those before the current instruction to those after it */
static void factsafter (TR *R) {
  int pc = R->pc, op = GET_OPCODE(R->code[pc]), a = GETARG_A(R->code[pc]);
  int s, hi, b = getarg(R->code[pc], POS_B, SIZE_B);
  Facts f = (op == OP_MOVE || op == OP_SELF) ? R->facts[b] :
            (op == OP_GETUPVAL && !R->ctxof[pc]) ? R->facts[R->nr + b] : 0;
  if (R->inl[pc] || luaJ_mutated("t2.fact.slot")) return;
  for (wrslots(R, pc, &s, &hi); s < hi && s < R->ns; s++) R->facts[s] = 0;
  if (f) R->facts[a + (op == OP_SELF)] = f;
  if (op == OP_FORPREP && !luaJ_mutated("t2.fact.loop")) noitems(R, a);
}

/* does the state 's' at a back-edge know more than node 'n', the loop's
   start: values not stored yet, types, functions, facts? */
static int knowsmore (TR *R, const State *s, int n) {
  const State *d = IN(R, n);
  int k;
  for (k = 0; k < R->nr; k++)
    if (((s[k] & ST_DIRTY) && !(d[k] & ST_DIRTY)) ||
        (s[k] != d[k] && (s[k] & ST_FUN)) ||
        (R->facts[k] & ~R->nodes[n].facts[k])) return 1;
  return 0;
}

/* the node of 'tpc' for state 's'.  The first iteration of an inner loop
   has its own nodes when the others start with more in registers; and there
   is another node when a live number has the other type ('local s = 0;
   for ... s = s + x end') */
static int route (TR *R, int tpc, const State *s) {
  int *v = &R->vers[(tpc - R->h) * TR_MAXVER];
  int k, i, best = -1, bc = 1 << 30, steady = -1, pc = R->nodes[R->n].pc;
  for (k = 0; k < TR_MAXVER && v[k] >= 0; k++) {
    const State *d = IN(R, v[k]);
    const unsigned char *A = AIN(R, tpc);
    int c = 0;
    if (R->nodes[v[k]].steady) { steady = v[k]; continue; }
    for (i = 0; i < R->nr; i++)
      if (A[i] & W_NUM) {
        int x = settled(d, i), y = settled(s, i);
        if (ISNUM(x) && ISNUM(y) && TYPE(x) && TYPE(y) && TYPE(x) != TYPE(y))
          c++;
      }
    if (c < bc) { bc = c; best = v[k]; }
  }
  if (R->loop[tpc] >= 0 && R->loop[pc] == R->loop[tpc]) {
    int back = (tpc == R->loop[tpc]);  /* (only its end jumps there) */
    if (back || R->nodes[R->n].steady) {
      if (steady >= 0) return steady;
      if (R->mode == M_ANALYZE && k < TR_MAXVER &&
          (!back || best < 0 || bc > 0 || knowsmore(R, s, best))) {
        int n = newnode(R, tpc, k);
        if (n >= 0) { R->nodes[n].steady = 1; return n; }
      }
    }
  }
  if (bc > 0 && R->mode == M_ANALYZE && k < TR_MAXVER - (R->loop[tpc] >= 0 &&
                                                         steady < 0)) {
    int n = newnode(R, tpc, k);
    if (n >= 0) return n;
  }
  return best >= 0 ? best : steady;
}

static int webfind (TR *R, int x) {
  while (R->web[x] != x) { R->web[x] = R->web[R->web[x]]; x = R->web[x]; }
  return x;
}
static void webjoin (TR *R, int a, int b) {
  a = webfind(R, a); b = webfind(R, b);
  if (a != b) { R->web[b] = a; R->wwt[a] += R->wwt[b]; }
}
#define WIN(R,n,s)	(2 * ((n) * (R)->ns + (s)))
#define WOUT(R,n,s)	(WIN(R,n,s) + 1)

/* (EMIT) the register planned for 's', of type 'ty', after this node; or -1
   (also when it was planned with another type: its number is a register of
   the other class, which may be in use) */
static int outreg (TR *R, int s, int ty) {
  if (TYPE(OUT(R, R->n)[s]) != ty && !luaJ_mutated("t2.out.type")) return -1;
  return R->wcol[webfind(R, WOUT(R, R->n, s))];
}

/* give 's' the state "in a register" as the out-state of this node;
   returns its register, or -1 when it lives typed in its slot */
static int setreg (TR *R, int s, int ty, int dirty) {
  if (R->mode == M_EMIT) {
    int c = outreg(R, s, ty);
    if (c < 0) {
      R->cur[s] = (State)(s < R->nr ? ty : FUNOF(FN_ANY));
      return -1;
    }
    R->creg[s] = (signed char)c;
  }
  R->cur[s] = (State)(ty | ST_REG | (dirty ? ST_DIRTY : 0));
  return R->mode == M_EMIT ? R->creg[s] : 0;
}

static Ref guardx (TR *R, int tpc, int gpc, int slot, int hoist) {
  return newexit(R, EX_GUARD, tpc, gpc, slot, hoist);
}

/* (EMIT) register 'd' := register 's', of type 'ty' */
static int movereg (TR *R, int ty, int d, int s) {
  return d == s || newitem(R, stidx(ty == TY_FLT ? "t2_fmov_%d_%d"
                                                 : "t2_imov_%d_%d", d, s)) >= 0;
}

/* 'k' is no copy any more, but a value in memory */
static int endcopy (TR *R, int k) {
  int n;
  if (!flush1(R, k)) return 0;
  n = settled(R->cur, k);
  R->cur[k] = (State)((n & ST_REG) ? TYPE(n) : n);
  return 1;
}

/* slot 'b' (or every upvalue, 'b' == nr) is about to change: its pending
   copies get their value.  The first one, in a register if 'b' is in one,
   is the source of the others from now on */
static int killcopies (TR *R, int b) {
  int k;
  if (b < R->nr ? luaJ_mutated("t2.copy.kill") : luaJ_mutated("t2.copy.killup"))
    return 1;
  for (k = 0; k < R->nr; k++) {
    int v = R->cur[k], f, j, c;
    if (!(v & ST_COPY) || (b < R->nr ? SRC(v) != b : SRC(v) < b)) continue;
    f = R->cur[SRC(v)];
    if (R->mode != M_EMIT) {
      int rg = (f & ST_REG) && ((v & ST_DIRTY) ||
                                WANTS(AOUT(R, R->pc)[k], TYPE(f)));
      if (rg) setreg(R, k, TYPE(f), v & ST_DIRTY);
      else if (!endcopy(R, k)) return 0;
      if (R->mode == M_MARK && rg)
        R->wwt[webfind(R, WOUT(R, R->n, k))] += R->w;
    }
    else if ((OUT(R, R->n)[k] & ST_REG) &&
             (c = R->wcol[webfind(R, WOUT(R, R->n, k))]) >= 0) {
      int ty = TYPE(OUT(R, R->n)[k]);
      if ((f & ST_REG) && TYPE(f) == ty) {
        if (!movereg(R, ty, c, R->creg[SRC(v)])) return 0;
      }
      else {  /* (the source found no register) */
        int it = loaditem(R, SRC(v), ty, TYPE(f) == ty, c);
        if (it < 0) return 0;
        if (TYPE(f) != ty) {
          Ref g = guardx(R, R->pc, R->pc, k, 0); R->items[it].x0 = g;
        }
      }
      setreg(R, k, ty, v & ST_DIRTY);
    }
    else if (!endcopy(R, k)) return 0;
    for (j = k + 1; j < R->nr; j++)
      if (SAMECOPY(R->cur[j], v))
        R->cur[j] = (State)(COPYOF(k) & (R->cur[j] | ~ST_DIRTY));
  }
  return 1;
}

/* nothing is known of 'a' any more ('mut': but for a function) */
static void forget (TR *R, int a, int mut) {
  if (!(mut && (R->cur[a] & ST_FUN))) R->cur[a] = 0;
}

/* a store into an upvalue may change any other (two may be one variable) */
static void forgetupv (TR *R) {
  int s;
  if (luaJ_mutated("t2.upv.store")) return;
  for (s = R->nr; s < ROOM(R); s++) R->cur[s] = 0;
}

/* slot 'a' gets any value, in memory */
static int defmem (TR *R, int a) {
  if (!killcopies(R, a)) return 0;
  forget(R, a, luaJ_mutated("t2.fun.store"));
  return 1;
}

/* does a pending copy 'f' go to a register on an edge to state 't'? */
#define edgereg(R,f,t)	(((f) & ST_COPY) && ((t) & ST_REG) &&  	((R)->cur[SRC(f)] & ST_REG) && TYPE((R)->cur[SRC(f)]) == TYPE(t))

/* load or check the slots so that the state R->cur becomes the in-state
   of node m (EMIT); guards leave to tier 1 at m's pc */
static int fixup (TR *R, int m) {
  State *d = IN(R, m);
  int s, it, tpc = R->nodes[m].pc;
  for (s = 0; s < R->nr; s++) {  /* copies that do not stay pending */
    int f = R->cur[s], t = d[s];
    if (!(f & ST_COPY)) continue;
    if (SAMECOPY(f, t)) {
      if (!(t & ST_DIRTY) && !flush1(R, s)) return 0;
      R->cur[s] = (State)t;
    }
    else if (edgereg(R, f, t)) {
      int c = R->wcol[webfind(R, WIN(R, m, s))];
      if (!movereg(R, TYPE(t), c, R->creg[SRC(f)])) return 0;
      R->creg[s] = (signed char)c;
      R->cur[s] = (State)(TYPE(t) | ST_REG | (f & ST_DIRTY));
    }
    else if (!endcopy(R, s)) return 0;
  }
  for (s = 0; s < R->ns; s++)  /* stores first */
    if ((R->cur[s] & (ST_DIRTY | ST_COPY)) == ST_DIRTY &&
        !((d[s] & ST_DIRTY) && TYPE(d[s]) == TYPE(R->cur[s])))
      if (!flush1(R, s)) return 0;
  for (s = 0; s < ROOM(R); s++) {  /* registers that do not stay: a load
                                  below may take them, and a guard fail */
    int f = R->cur[s];
    if ((f & ST_REG) && !((d[s] & ST_REG) && TYPE(d[s]) == TYPE(f)) &&
        !luaJ_mutated("t2.edge.drop"))
      R->cur[s] = (State)(s < R->nr ? TYPE(f) : FUNOF(FN_ANY));
  }
  for (s = 0; s < R->ns; s++) {
    int f = R->cur[s], t = d[s];
    if (t == 0) { R->cur[s] = 0; continue; }
    if (t == ST_NUM) { R->cur[s] = ST_NUM; continue; }
    if (t == FUNOF(FN_ANY) && s >= R->nr) {
      if (!(f & (ST_REG | ST_FUN))) {
        Ref g = guardx(R, tpc, tpc, s, 1);
        if ((it = upvitem(R, JIT_ST_tr_upok, s)) < 0) return 0;
        R->items[it].x0 = g;
      }
      R->cur[s] = (State)t; continue;
    }
    if ((t & (ST_COPY | ST_FUN)) || s == ROOM(R)) {
      if (f != t) {  /* 'spill' made this node take another route than in
                        MARK, which does not give m this: m does without,
                        and all is emitted again.  (A copy keeps the type it
                        was planned with; an upvalue still is no slot of the
                        frame: its pending copies need that) */
        State *p = &R->insave[(size_t)m * (size_t)R->ns];
        d[s] = (State)((t & ST_COPY) ? TYPE(p[SRC(t)]) :
                       (s >= R->nr && s != ROOM(R)) ? FUNOF(FN_ANY) : 0);
        p[s] = d[s];
        R->weak = 1;
      }
      continue;
    }
    if (t & ST_REG) {
      int c = R->wcol[webfind(R, WIN(R, m, s))];
      if ((f & ST_REG) && TYPE(f) == TYPE(t)) {
        if (R->creg[s] != c) return fail(R, "web");
        R->cur[s] = (State)t;
        continue;
      }
      if (TYPE(f) == TYPE(t))  /* known type: no check */
        it = loaditem(R, s, TYPE(t), 1, c);
      else {
        it = loaditem(R, s, TYPE(t), 0, c);
        if (it < 0) return 0;
        { Ref g = guardx(R, tpc, tpc, s, 1); R->items[it].x0 = g; }
      }
      if (it < 0) return 0;
      R->creg[s] = (signed char)c;
      R->cur[s] = (State)(TYPE(t) | ST_REG);
    }
    else if (TYPE(f) != TYPE(t)) {
      it = chkitem(R, s, TYPE(t));
      if (it < 0) return 0;
      { Ref g = guardx(R, tpc, tpc, s, 1); R->items[it].x0 = g; }
      R->cur[s] = (State)t;
    }
  }
  return 1;
}

static int needfix (TR *R, int m) {
  const State *d = IN(R, m);
  int s;
  for (s = 0; s < R->ns; s++) {
    int f = R->cur[s], t = d[s];
    if (f == t) continue;
    if (SAMECOPY(f, t) && (t & ST_DIRTY)) continue;
    if ((f | t) & ST_COPY) return 1;
    if (t & ST_FUN) {
      if (t == FUNOF(FN_ANY) && (f & (ST_REG | ST_FUN))) continue;
      return 1;
    }
    if ((f & ST_DIRTY) && !((t & ST_DIRTY) && TYPE(t) == TYPE(f))) return 1;
    if (t == ST_NUM) continue;
    if (t & ST_REG) { if (!(f & ST_REG) || TYPE(f) != TYPE(t)) return 1; }
    else if (t && TYPE(t) != TYPE(f)) return 1;
  }
  return 0;
}

/* the edge number 'k' of the current node, to 'tpc'; the node it goes to,
   -1: out of the region, -2: error */
static int edgenode (TR *R, int tpc) {
  TNode *N = &R->nodes[R->n];
  int m, s;
  factsafter(R);
  if (!inr(R, tpc)) return -1;
  if (R->mode == M_EMIT) {
    m = N->succ[N->nsucc++];
    for (s = 0; s < R->ns; s++)
      if (R->nodes[m].facts[s] & ~R->facts[s] &&
          !luaJ_mutated("t2.fact.meet")) {  /* (not checked: the table
                                    found no register; as in 'fixup') */
        R->nodes[m].facts[s] &= R->facts[s]; R->weak = 1;
      }
    return m;
  }
  if ((m = route(R, tpc, R->cur)) < 0) return -2;
  N = &R->nodes[R->n];
  if (R->mode == M_ANALYZE) merge(R, m, R->cur);
  else {  /* MARK */
    const State *in = IN(R, R->n), *d = IN(R, m);
    N->succ[N->nsucc++] = m;
    if (!R->nodes[m].reach) R->nodes[m].reach = 1;
    for (s = 0; s < R->ns; s++) {
      int c = R->cur[s];
      if (edgereg(R, c, d[s]) && c != d[s]) c = d[s];
      if (!(c & ST_REG)) continue;
      OUT(R, R->n)[s] = (State)c;  /* (union over the edges) */
      if ((in[s] & ST_REG) && TYPE(in[s]) == TYPE(c))
        webjoin(R, WIN(R, R->n, s), WOUT(R, R->n, s));
      if ((d[s] & ST_REG) && TYPE(d[s]) == TYPE(c))
        webjoin(R, WOUT(R, R->n, s), WIN(R, m, s));
    }
  }
  return m;
}

/* a branch edge: a reference to the target or to an out-of-line stub */
static int branch (TR *R, int tpc, int poll, Ref *rr) {
  int m = edgenode(R, tpc);
  Stub *b;
  *rr = ref(K_NEXT, 0);
  if (m == -2) return fail(R, "too many nodes");
  if (R->mode != M_EMIT) return 1;
  if (m == -1 && !poll && !R->pop) { *rr = newexit(R, EX_T1, tpc, 0, 0, 0); return 1; }
  if (m >= 0 && !poll && !R->pop && !needfix(R, m)) { *rr = ref(K_NODE, m); return 1; }
  if (R->nstubs >= R->maxstubs) {
    int k = R->maxstubs ? 2 * R->maxstubs : 64;
    Stub *a = (Stub *)realloc(R->stubs, (size_t)k * sizeof(Stub));
    if (a == NULL) return fail(R, "out of memory");
    R->stubs = a; R->maxstubs = k;
  }
  b = &R->stubs[R->nstubs];
  b->from = snap(R); b->node = m; b->poll = poll; b->tpc = tpc; b->item = -1;
  b->pop = R->pop;
  if (b->from.st == NULL) return 0;
  *rr = ref(K_STUB, R->nstubs++);
  return 1;
}

/* make the frames of context 'c' real / leave them (all registers are in
   their slots) */
static int pushframes (TR *R, int c) {
  Ctx *x = &R->ctx[c], *y;
  int it, cpc;
  if (c == 0) return 1;
  if (!pushframes(R, x->parent)) return 0;
  y = &R->ctx[x->parent];
  cpc = x->callpc - y->start;
  if ((it = newitem(R, JIT_ST_tr_push)) < 0) return 0;
  R->items[it].rb = (uint32_t)(x->off - y->off) * sizeof(StackValue);
  R->items[it].a = (uint32_t)x->p->maxstacksize * sizeof(StackValue);
  R->items[it].cs = (uint32_t)GETARG_C(R->code[x->callpc]);
  R->items[it].pc0 = (uint64_t)(uintptr_t)(y->p->code + cpc + 1);
  R->items[it].pc1 = (uint64_t)(uintptr_t)luaJ_postaddr(y->p, cpc);
  return 1;
}
static int popframes (TR *R, int c) {
  for (; c != 0; c = R->ctx[c].parent) {
    int it = newitem(R, JIT_ST_tr_pop);
    if (it < 0) return 0;
    R->items[it].rb = (uint32_t)(R->ctx[c].off - R->ctx[R->ctx[c].parent].off)
                      * sizeof(StackValue);
  }
  return 1;
}

/* the fall-through edge: its fix-ups in line, then the target */
static int fall (TR *R, int tpc) {
  int m = edgenode(R, tpc), it;
  if (m == -2) return fail(R, "too many nodes");
  if (R->mode != M_EMIT) return 1;
  if (R->pop) {
    int c = R->pop;
    R->pop = 0;
    if (!popframes(R, c)) return 0;
  }
  if (m == -1) {
    Ref x = newexit(R, EX_T1, tpc, 0, 0, 0);
    if ((it = newitem(R, JIT_ST_t2_jmp)) < 0) return 0;
    R->items[it].target = x;
    return 1;
  }
  if (!fixup(R, m)) return 0;
  if (R->nodes[m].item < 0) R->next = m;  /* laid out right here */
  else {
    if ((it = newitem(R, JIT_ST_t2_jmp)) < 0) return 0;
    R->items[it].target = ref(K_NODE, m);
  }
  return 1;
}

/* }====================================================== */


/*
** {======================================================
** Operands (as ljit_r_t2.c, with a register per operand)
** =======================================================
*/

/* (MARK) a use of the register of 's' */
static void countuse (TR *R, int s) {
  if (R->mode != M_MARK) return;
  R->wwt[webfind(R, (IN(R, R->n)[s] & ST_REG) ? WIN(R, R->n, s)
                    : WOUT(R, R->n, s))] += 2 * R->w;
  R->gain += R->w;
}

/* what the code after this instruction, which defines slot 'dst' (or -1),
   asks for 's' and its pending copies (nothing for 'dst' itself: its
   register is that of the new value) */
static int wantout (TR *R, int s, int dst) {
  const unsigned char *A = AOUT(R, R->pc);
  int k, w = A[s];
  if (s == dst) return 0;
  for (k = 0; k < R->nr; k++)
    if (k != dst && ISCOPY(R->cur[k], s)) w |= A[k];
  return w;
}

/* the slot whose memory has the value of 's' (its own for an upvalue) */
static int memof (TR *R, int s) {
  int b = srcof(R, s);
  if (b < R->nr) return flush1(R, b) ? b : -1;
  if (R->mode == M_EMIT && !copymem(R, s, b)) return -1;
  return s;
}

/* slot 'a' as a number of type 'ty' (0: guess) for this instruction;
   'dst': the slot the instruction defines, or -1 */
static int opreg (TR *R, Opnd *o, int a, int dst) {
  int s = srcof(R, a), c = R->cur[s], ty = TYPE(c), it;
  o->isk = 0; o->slot = s; o->mem = 0; o->reg = 0;
  if (c & ST_REG) {
    o->ty = ty; o->reg = R->creg[s];
    countuse(R, s);
    return 1;
  }
  if (ty == TY_UNK) ty = guess(R, R->pc, a);
  if (ty == TY_ANY) return fail(R, "operand");
  o->ty = ty;
  if (wantout(R, s, dst) & W_NUM) {  /* used again: into its register */
    int known = (TYPE(c) == ty), before = R->cur[s];
    int rg = setreg(R, s, ty, 0);
    if (rg >= 0) {
      o->reg = rg;
      if (R->mode == M_EMIT) {
        R->cur[s] = (State)before;  /* (state at the guard) */
        it = loaditem(R, s, ty, known, rg);
        if (it < 0) return 0;
        if (!known) { Ref g = guardx(R, R->pc, R->pc, a, 0); R->items[it].x0 = g; }
        setreg(R, s, ty, 0);
      }
      return 1;
    }
    R->cur[s] = (State)before;
  }
  o->mem = 1;
  if (s >= R->nr && (o->slot = memof(R, a)) < 0) return 0;
  if (TYPE(c) != ty) {
    if (R->mode == M_EMIT) {
      it = slotitem(R, ty == TY_INT ? JIT_ST_t2_chki : JIT_ST_t2_chkf, o->slot);
      if (it < 0) return 0;
      { Ref g = guardx(R, R->pc, R->pc, a, 0); R->items[it].x0 = g; }
    }
    if (s < R->nr) R->cur[s] = (State)ty;
  }
  return 1;
}

/* slot 's', which is in a register, as an operand of its type */
static int regopnd (TR *R, Opnd *o, int s) {
  s = srcof(R, s);
  o->isk = 0; o->slot = s; o->mem = 0;
  o->ty = TYPE(R->cur[s]); o->reg = R->creg[s];
  countuse(R, s);
  return 1;
}
#define inreg(R,s)	(R->cur[srcof(R, s)] & ST_REG)

/* slot 'a' as the table operand: '*t' its register, or -1: in its slot */
static int tabopnd (TR *R, int a, int dst, int *t) {
  int s = srcof(R, a), c = R->cur[s], rg, it;
  Opnd o;
  *t = -1;
  if ((c & ST_REG) && TYPE(c) == TY_TAB) {
    regopnd(R, &o, s);
    *t = o.reg;
    return 1;
  }
  if ((c & ST_REG) || !(wantout(R, s, dst) & W_TAB) || !guesstab(R, R->pc, a))
    return flush1(R, a);
  rg = setreg(R, s, TY_TAB, 0);
  if (rg < 0) { R->cur[s] = (State)c; return flush1(R, a); }
  if (R->mode == M_EMIT) {
    R->cur[s] = (State)c;
    if ((it = loaditem(R, s, TY_TAB, TYPE(c) == TY_TAB, rg)) < 0) return 0;
    if (TYPE(c) != TY_TAB) {
      Ref g = guardx(R, R->pc, R->pc, a, 0); R->items[it].x0 = g;
    }
    setreg(R, s, TY_TAB, 0);
  }
  *t = rg;
  return 1;
}

static void opk (Opnd *o, const TValue *k) {
  o->isk = 1; o->slot = -1; o->mem = 0; o->reg = 0;
  if (ttisinteger(k)) { o->ty = TY_INT; o->i = ivalue(k); o->n = cast_num(o->i); }
  else { o->ty = TY_FLT; o->n = fltvalue(k); o->i = 0; }
}

static void opimm (Opnd *o, lua_Integer v) {
  o->isk = 1; o->slot = -1; o->mem = 0; o->reg = 0;
  o->ty = TY_INT; o->i = v; o->n = cast_num(v);
}

static int scr (TR *R, int ty) {
  int r = (ty != TY_FLT) ? R->iscr : R->fscr;
  if (r < 0) {
    if (ty != TY_FLT) R->needi = 1; else R->needf = 1;
    R->why = "scratch";
  }
  return r;
}

static int ldslot (TR *R, int ty, int d, int slot) {
  return slotitem(R, stidx(ty == TY_INT ? "t2_lmi_%d" : ty == TY_FLT
                           ? "t2_lmf_%d" : "tm_lmt_%d", d), slot) >= 0;
}

/* define slot 'a' with type 'ty'; '*d' the register to compute it in */
static int def (TR *R, int a, int ty, int *d) {
  int r;
  if (!killcopies(R, a)) return 0;
  r = setreg(R, a, ty, 1);
  if (R->mode == M_MARK) R->wwt[webfind(R, WOUT(R, R->n, a))] += R->w;
  if (R->mode != M_EMIT) { *d = 0; return 1; }
  *d = (r >= 0) ? r : scr(R, ty);
  return *d >= 0;
}

static int stdef (TR *R, int a, int ty, int d) {
  if (R->mode != M_EMIT) return 1;
  return (R->cur[a] & ST_REG) || storeslot(R, ty, d, a);
}

static int iopnd (TR *R, const Opnd *o) {
  int s;
  if (!o->mem) return o->reg;
  s = scr(R, TY_INT);
  if (s < 0) return -1;
  return ldslot(R, TY_INT, s, o->slot) ? s : -1;
}

static int floadf (TR *R, int d, const Opnd *o) {
  int it, s;
  if (o->isk) {
    if ((it = newitem(R, stidx("t2_fmov_%d_k", d))) < 0) return 0;
    R->items[it].kc = poolf(R, o->n);
    return 1;
  }
  if (o->ty == TY_FLT) {
    if (o->mem) return ldslot(R, TY_FLT, d, o->slot);
    if (o->reg == d) return 1;
    return newitem(R, stidx("t2_fmov_%d_%d", d, o->reg)) >= 0;
  }
  if ((s = iopnd(R, o)) < 0) return 0;
  return newitem(R, stidx("t2_fcvt_%d_%d", d, s)) >= 0;
}

static int fop (TR *R, const char *op, int d, const Opnd *o) {
  int it;
  if (o->isk) {
    if ((it = newitem(R, stidx("t2_fop_%s_%d_k", op, d))) < 0) return 0;
    R->items[it].kc = poolf(R, o->n);
    return 1;
  }
  if (o->ty == TY_INT) {
    int s = iopnd(R, o);
    return s >= 0 && newitem(R, stidx("t2_fcvt_7_%d", s)) >= 0 &&
           newitem(R, stidx("t2_fop_%s_%d_7", op, d)) >= 0;
  }
  if (o->mem)
    return ldslot(R, TY_FLT, 7, o->slot) &&
           newitem(R, stidx("t2_fop_%s_%d_7", op, d)) >= 0;
  return newitem(R, stidx("t2_fop_%s_%d_%d", op, d, o->reg)) >= 0;
}

static int iload (TR *R, int d, const Opnd *o) {
  int it;
  if (o->isk) {
    if ((it = newitem(R, stidx("t2_imov_%d_k", d))) < 0) return 0;
    R->items[it].kc = pooli(R, o->i);
    return 1;
  }
  if (o->mem) return ldslot(R, TY_INT, d, o->slot);
  if (o->reg == d) return 1;
  return newitem(R, stidx("t2_imov_%d_%d", d, o->reg)) >= 0;
}

static int iop (TR *R, const char *op, int d, const Opnd *o) {
  int it, s;
  if (o->isk) {
    if ((it = newitem(R, stidx("t2_iop_%s_%d_k", op, d))) < 0) return 0;
    R->items[it].kc = pooli(R, o->i);
    return 1;
  }
  if (o->mem) {
    if (d == R->iscr)
      return slotitem(R, stidx("t2_iop_%s_%d_m", op, d), o->slot) >= 0;
    if ((s = iopnd(R, o)) < 0) return 0;
    return newitem(R, stidx("t2_iop_%s_%d_%d", op, d, s)) >= 0;
  }
  return newitem(R, stidx("t2_iop_%s_%d_%d", op, d, o->reg)) >= 0;
}

/* }====================================================== */


/*
** {======================================================
** Memory operations and bridges
** =======================================================
*/

/* slots a memory operation reads (or may leave unchanged on some path)
   and those it writes, as ranges */
typedef struct RW { int nr, nw; struct { int lo, hi; } r[4], w[4]; } RW;
#define RD(x)	(rw->r[rw->nr].lo = rw->r[rw->nr].hi = (x), rw->nr++)
#define WR(x)	(rw->w[rw->nw].lo = rw->w[rw->nw].hi = (x), rw->nw++)

static int rwof (TR *R, int pc, RW *rw) {
  Instruction i = R->code[pc];
  OpCode op = GET_OPCODE(i);
  int a = GETARG_A(i), b = getarg(i, POS_B, SIZE_B),
      c = getarg(i, POS_C, SIZE_C), k = getarg(i, POS_k, 1);
  rw->nr = rw->nw = 0;
  switch (op) {
    case OP_MOVE: case OP_NOT: case OP_LEN: case OP_UNM:
    case OP_GETI: case OP_GETFIELD:
    case OP_ADDI: case OP_ADDK: case OP_SUBK: case OP_MULK: case OP_DIVK:
      RD(b); WR(a); break;
    case OP_ADD: case OP_SUB: case OP_MUL: case OP_DIV:
      RD(b); RD(c); WR(a); break;
    case OP_GETTABLE:  /* (table and key may be pending copies) */
      if (!luaJ_mutated("t2.rw.get")) { RD(b); RD(c); }
      WR(a); break;
    case OP_SELF: RD(b); WR(a); WR(a + 1); break;
    case OP_LOADI: case OP_LOADF: case OP_LOADK: case OP_LOADKX:
    case OP_LOADFALSE: case OP_LOADTRUE: case OP_LFALSESKIP:
    case OP_GETUPVAL: case OP_GETTABUP:
      WR(a); break;
    case OP_LOADNIL: WR(a); rw->w[0].hi = a + b; break;
    case OP_SETUPVAL: RD(a); break;
    case OP_SETTABUP: if (!k && !luaJ_mutated("t2.rw.setup")) RD(c); break;
    case OP_SETTABLE: RD(a); RD(b); if (!k) RD(c); break;
    case OP_SETI: RD(a); if (!k) RD(c); break;
    case OP_SETFIELD: RD(a); if (!k) RD(c); break;
    case OP_EQ: case OP_LT: case OP_LE: RD(a); RD(b); break;
    case OP_EQK: case OP_EQI: case OP_LTI: case OP_LEI: case OP_GTI:
    case OP_GEI: case OP_TEST: RD(a); break;
    case OP_TESTSET: RD(a); RD(b); WR(a); break;
    case OP_FORPREP: case OP_FORLOOP:
      RD(a); rw->r[0].hi = a + 2; WR(a); rw->w[0].hi = a + 2; break;
    case OP_TFORLOOP: RD(a + 3); break;
    case OP_CALL:  /* (a builtin with fixed arguments: its result, and the
                      push of the C function above the arguments) */
      if (b == 0) return 0;
      RD(a); rw->r[0].hi = a + b - 1; WR(a); WR(a + b); WR(a + b + 1);
      if (luaJ_mutated("t2.rw.call")) break;
      if (a + b < R->nr) RD(a + b);  /* (some write neither: keep them) */
      if (a + b + 1 < R->nr) RD(a + b + 1);
      break;
    default: return 0;
  }
  return 1;
}

/* the slow path of the instruction at 'pc' from the current state (EMIT);
   'load': a load of a value of known type */
static Ref newslow (TR *R, int pc, int load) {
  return newexit(R, load ? EX_LOAD : EX_SLOW, pc, pc,
                 load ? GETARG_A(R->code[pc]) : 0, 0);
}

static void setrefs (Item *it, Ref cont, Ref skip, Ref target) {
  it->cont = cont; it->skip = skip; it->target = target;
}

/*
** The edges of an instruction that keeps tier 1's continuations (memory
** operations, bridges); 'it': its item, 'w': its slow path.
*/
static int t1edges (TR *R, int pc, int it, Ref w, int bridge) {
  Instruction i = R->code[pc];
  OpCode op = GET_OPCODE(i);
  Ref cont = ref(K_NEXT, 0), skip = cont, target = cont, xt = cont;
  int tt = tgt(R, pc, JIT_HOLE_TARGET), next = pc + 1;
  int iscmp = (op >= OP_EQ && op <= OP_TESTSET);
  switch (op) {
    case OP_RETURN: case OP_RETURN0: case OP_RETURN1: case OP_TAILCALL:
      return 1;
    case OP_TFORPREP:
      if (!branch(R, tt, 0, &target)) return 0;
      next = -1; break;
    case OP_FORPREP: case OP_FORLOOP: case OP_TFORLOOP:
      if (!branch(R, tt, 0, &target)) return 0;
      break;
    case OP_LFALSESKIP: next = pc + 2; break;
    default:
      if (iscmp) {
        if (!branch(R, tt, tt <= pc, &target)) return 0;
        next = pc + 2;
      }
      else {
        next = tgt(R, pc, JIT_HOLE_CONT);
        /* arithmetic: TARGET is the metamethod (MMBIN*), in tier 1 */
        if (op >= OP_ADDI && op <= OP_SHR && bridge)
          target = newexit(R, EX_T1, pc + 1, 0, 0, 0);
      }
  }
  if (R->mode == M_EMIT) {
    if (iscmp || op == OP_FORLOOP || op == OP_TFORLOOP)
      xt = newexit(R, EX_INTERP, tt, 0, 0, 0);
    skip = cont = ref(K_ITEM, R->nitems + (PI(R, pc)->post != JIT_ST_NONE && bridge));
    if (it >= 0) {
      setrefs(&R->items[it], cont, skip, target);
      R->items[it].xt = xt;
      if (!bridge && op >= OP_ADDI && op <= OP_SHR)
        R->items[it].target = w;
    }
    if (bridge && PI(R, pc)->post != JIT_ST_NONE) {
      int p = newitem(R, PI(R, pc)->post);
      if (p < 0) return 0;
      R->items[p].t1pc = pc;
      R->items[p].cont = ref(K_NEXT, 0);
      R->items[p].x1 = newexit(R, EX_INTERP, pc + 1, 0, 0, 0);
      R->items[it].post = ref(K_ITEM, p);
      R->items[it].cont = ref(K_ITEM, p + 1);
    }
  }
  if (next < 0) { R->pop = 0; return 1; }
  return fall(R, next);
}

/* the slot at its function's ci->top, when the stencil may write it
   (T_CITOP): with inlined code around, one of the region; or -1 */
static int topslot (TR *R, int pc, int st) {
  const JitStencil *s = luaJ_stencil(R->L, st);
  int k, top = CT(R, pc)->off + CT(R, pc)->p->maxstacksize;
  for (k = 0; k < s->nrel; k++)
    if (s->rel[k].target == JIT_T_HOLE && s->rel[k].id == JIT_HOLE_FSIZE)
      return (top < R->nr && !luaJ_mutated("t2.rw.top")) ? top : -1;
  return -1;
}

/* after a bridge: canonical memory, nothing known */
static int bridge (TR *R, int pc) {
  int s, it = -1;
  for (s = 0; s < R->ns && !luaJ_mutated("t2.bridge.flush"); s++)
    if (!flush1(R, s)) return 0;
  for (s = 0; s < R->ns; s++)
    forget(R, s, luaJ_mutated("t2.fun.bridge") && s != ROOM(R));
  if (!luaJ_mutated("t2.fact.bridge")) nofacts(R);
  if (R->mode == M_MARK) R->bridges += R->w;
  if (R->mode == M_EMIT) {
    if (!pushframes(R, R->ctxof[pc])) return 0;
    R->pop = R->ctxof[pc];
    it = newitem(R, PI(R, pc)->st);
    if (it < 0) return 0;
    R->items[it].t1pc = pc;
    { Ref a = newexit(R, EX_INTERP, pc, 0, 0, 0),
          b = newexit(R, EX_INTERP, tgt(R, pc, JIT_HOLE_CONT), 0, 0, 0),
          c = newexit(R, EX_INTERP, pc + 2, 0, 0, 0);
      int e = tgt(R, pc, JIT_HOLE_CONT) == pc + 2;
      R->items[it].x0 = a;
      R->items[it].x1 = e ? newexit(R, EX_INTERP, pc + 1, 0, 0, 0) : b;
      R->items[it].x2 = c; }
  }
  return t1edges(R, pc, it, ref(K_NEXT, 0), 1);
}

/* the node the site's inline cache names, when it has seen one layout only:
   immediates for the b* stencils ('way2': index of its second way) */
static uint32_t bakedsite (TR *R, int pc, int way2) {
  Ctx *c = CT(R, pc);
  const uint32_t *nc;
  nc = (const uint32_t *)(uintptr_t)luaJ_t1hole(R->L, c->p, c->pi,
                                               pc - c->start, JIT_HOLE_NCACHE);
  if (nc[way2] != 0 && nc[way2] != nc[0]) return 0;
  return nc[0];
}

static void bake (TR *R, int it, uint32_t nc, const TValue *key) {
  Item *i = &R->items[it];
  i->baked = 1; i->noff = nc >> 8; i->nlsz = nc & 0xff;
  i->pc0 = (uint64_t)(uintptr_t)gcvalue(key);
}

/* a builtin called at 'pc', by an inlined callee: is there a CallInfo for
   it?  (Its stencil looks at the first free one, which is the callee's) */
static int builtinci (TR *R, int pc, Ref w) {
  int it;
  if (R->ctxof[pc] == 0) return 1;
  if ((it = newitem(R, stidx("t2_cis_%d", CT(R, pc)->depth))) < 0) return 0;
  R->items[it].x0 = w;
  return 1;
}

/* the upvalue whose table the instruction gets or sets, or -1 */
static int tabup (TR *R, int pc) {
  Instruction i = R->code[pc];
  return GET_OPCODE(i) == OP_GETTABUP ? R->nr + GETARG_B(i) :
         GET_OPCODE(i) == OP_SETTABUP ? R->nr + GETARG_A(i) : -1;
}

/* a register-preserving copy of tier 1's code, or the bridge.  (An upvalue
   that is a slot of the running frame may be out of date: the bridge) */
static int memop (TR *R, int pc) {
  RW rw_, *rw = &rw_;
  int k, s, it = -1, st = tmst(R, pc), v = tabup(R, pc);
  Ref w = ref(K_NEXT, 0);
  if (st < 0 || !rwof(R, pc, rw)) return bridge(R, pc);
  if ((k = topslot(R, pc, st)) >= 0) { RD(k); WR(k); R->facts[k] = 0; }
  if (GET_OPCODE(R->code[pc]) >= OP_SETTABUP &&
      GET_OPCODE(R->code[pc]) <= OP_SETFIELD && !luaJ_mutated("t2.fact.tmset"))
    nofacts(R);
  for (k = 0; k < rw->nr; k++)
    for (s = rw->r[k].lo; s <= rw->r[k].hi && s < R->ns; s++)
      if (!flush1(R, s)) return 0;
  for (k = 0; k < rw->nw; k++)
    for (s = rw->w[k].lo; s <= rw->w[k].hi && s < R->nr; s++)
      if (!killcopies(R, s)) return 0;
  if (GET_OPCODE(R->code[pc]) == OP_SETUPVAL && !killcopies(R, R->nr)) return 0;
  if (R->mode == M_EMIT) {
    w = newslow(R, pc, 0);
    if (v >= 0 && !(R->cur[v] & (ST_REG | ST_FUN)) &&
        !luaJ_mutated("t2.tabup.ok")) {
      if ((it = upvitem(R, JIT_ST_tr_upok, v)) < 0) return 0;
      R->items[it].x0 = w;
    }
    if (GET_OPCODE(R->code[pc]) == OP_CALL && !builtinci(R, pc, w)) return 0;
    if ((it = newitem(R, st)) < 0) return 0;
    R->items[it].t1pc = pc;
    R->items[it].x0 = w;
  }
  if (v >= 0 && !(R->cur[v] & (ST_REG | ST_FUN))) R->cur[v] = FUNOF(FN_ANY);
  for (k = 0; k < rw->nw; k++)
    for (s = rw->w[k].lo; s <= rw->w[k].hi && s < R->nr; s++)
      forget(R, s, luaJ_mutated("t2.fun.store"));
  if (GET_OPCODE(R->code[pc]) == OP_SETUPVAL)
    forgetupv(R);
  if (GET_OPCODE(R->code[pc]) == OP_FORPREP) {
    int a = GETARG_A(R->code[pc]);  /* (the copy: integer loops only) */
    R->cur[a] = R->cur[a + 1] = R->cur[a + 2] = TY_INT;
  }
  return t1edges(R, pc, it, w, 0);
}

/* }====================================================== */


/*
** {======================================================
** Register operations
** =======================================================
*/

static int arith (TR *R, int pc, OpCode op, int a, Opnd *b, Opnd *c) {
  const char *name;
  int comm = 0, rt, d;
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
    default: name = "shr"; break;
  }
  if (op == OP_DIV || op == OP_DIVK) rt = TY_FLT;
  else rt = (b->ty == TY_INT && c->ty == TY_INT) ? TY_INT : TY_FLT;
  if ((op == OP_MOD || op == OP_IDIV) && R->mode == M_EMIT) {
    int s = iopnd(R, c), it;
    if (s < 0) return 0;
    if ((it = newitem(R, stidx("t2_idivchk_%d", s))) < 0) return 0;
    { Ref x = newexit(R, EX_T1, pc, 0, 0, 0); R->items[it].x0 = x; }
  }
  if (!def(R, a, rt, &d)) return 0;
  if (R->mode == M_EMIT) {
    int ok;
    if (rt == TY_INT) {
      if (!b->isk && !b->mem && b->reg == d) ok = iop(R, name, d, c);
      else if (!c->isk && !c->mem && c->reg == d) {
        int t;
        if (comm) ok = iop(R, name, d, b);
        else if (op == OP_SUB)  /* b - d == -d + b */
          ok = newitem(R, stidx("t2_ineg_%d", d)) >= 0 && iop(R, "add", d, b);
        else ok = (t = scr(R, TY_INT)) >= 0 && iload(R, t, b) &&
                  iop(R, name, t, c) &&
                  newitem(R, stidx("t2_imov_%d_%d", d, t)) >= 0;
      }
      else ok = iload(R, d, b) && iop(R, name, d, c);
    }
    else {
      if (!b->isk && b->ty == TY_FLT && !b->mem && b->reg == d)
        ok = fop(R, name, d, c);
      else if (!c->isk && c->ty == TY_FLT &&
               !c->mem && c->reg == d)
        /* (two NaNs: the result is the first operand, so no exchange) */
        ok = (comm && (b->isk || b->ty == TY_INT || luaJ_mutated("t2.arith.nan")))
             ? fop(R, name, d, b) :
             floadf(R, 7, b) && fop(R, name, 7, c) &&
             newitem(R, stidx("t2_fmov_%d_7", d)) >= 0;
      else ok = floadf(R, d, b) && fop(R, name, d, c);
    }
    if (!ok || !stdef(R, a, rt, d)) return 0;
  }
  return fall(R, pc + 2);
}

static int compare (TR *R, int pc, const char *cond, Opnd *x, Opnd *y,
                    int k, int J) {
  int isflt = (x->ty == TY_FLT || y->ty == TY_FLT), it;
  int sc = -1;
  Ref rj;
  char ax[8], ay[8];
  if (R->mode == M_EMIT) {
    if (isflt) {  /* the first operand in F7 */
      if (!floadf(R, 7, x)) return 0;
      sc = 7;
    }
    else if ((x->mem || y->mem) &&
             ((sc = scr(R, TY_INT)) < 0 ||
              !ldslot(R, TY_INT, sc, x->mem ? x->slot : y->slot))) return 0;
    if (x->isk && !isflt) strcpy(ax, "k");
    else snprintf(ax, sizeof(ax), "%d", x->mem || isflt ? sc : x->reg);
    if (y->isk) strcpy(ay, "k");
    else if (y->mem && (x->mem || isflt)) strcpy(ay, "m");
    else snprintf(ay, sizeof(ay), "%d", y->mem ? sc : y->reg);
    if (*cond == 'e' && !isflt && *ay >= '0' && *ay < *ax)  /* the lower one first */
      { char c = *ax; *ax = *ay; *ay = c; }
  }
  if (!branch(R, J, J <= pc, &rj)) return 0;
  if (R->mode == M_EMIT) {
    /* TARGET when !(cond == k), i.e. to pc + 2, which falls through */
    it = newitem(R, stidx("t2_%ccmp_%s%s_%s_%s", isflt ? 'f' : 'i',
                          k ? "" : "n", cond, ax, ay));
    if (it < 0) return 0;
    R->items[it].target = rj;
    R->items[it].cont = ref(K_ITEM, it + 1);
    if (y->mem && (x->mem || isflt))
      R->items[it].ra = (uint32_t)y->slot * sizeof(StackValue);
    if (y->isk || (x->isk && !isflt)) {
      const Opnd *o = y->isk ? y : x;
      R->items[it].kc = isflt ? poolf(R, o->n) : pooli(R, o->i);
    }
  }
  return fall(R, pc + 2);
}

/* the type an operand has or would be guessed to have */
static int peekn (TR *R, int s) {
  int c = R->cur[srcof(R, s)], ty = TYPE(c);
  return ty ? ty : c == ST_NUM ? TY_NUM : guessn(R, R->pc, s);
}
static int peek (TR *R, int s) {
  int ty = peekn(R, s);
  return ty == TY_NUM ? TY_ANY : ty;
}

/* R[a] := R[b] ('b' may be an upvalue): done when one of them changes or
   the slot is needed */
static int lowmove (TR *R, int pc, int a, int b) {
  b = srcof(R, b);
  if (a != b) {
    if (!killcopies(R, a)) return 0;
    R->cur[a] = (State)COPYOF(b);
    if (R->mode == M_MARK && (R->cur[b] & ST_REG))
      R->gain += R->w;
  }
  return fall(R, tgt(R, pc, JIT_HOLE_CONT));
}

/* item with tier-1 value holes of 'pc' and the slow path 'w' */
static int t1item (TR *R, int st, int pc, Ref w) {
  int it = newitem(R, st);
  if (it < 0) return -1;
  R->items[it].t1pc = pc;
  R->items[it].x0 = w;
  return it;
}

/* the number of a layout, or MAXFACTS */
static int layoutof (TR *R, uint32_t nc, const GCObject *key, int ty) {
  int i;
  for (i = 0; i < R->nlayout; i++)
    if (R->layout[i].nc == nc && R->layout[i].key == key &&
        R->layout[i].ty == ty) return i;
  if (i < MAXFACTS) {
    R->layout[i].nc = nc; R->layout[i].key = key; R->layout[i].ty = ty;
    R->nlayout++;
  }
  return i;
}
#define hasfact(R,s,i)	((i) < MAXFACTS && ((R)->facts[s] >> (i) & 1))

/* fact 'i' was checked for the value of slot 's' (and its copies) */
static void newfact (TR *R, int s, int i) {
  int k;
  for (k = 0; k < R->ns && i < MAXFACTS; k++)
    if (srcof(R, k) == s) R->facts[k] |= (Facts)1 << i;
}

/* before a typed access at 'pc' (cache 'nc') to 'key' of the table of slot
   'a', in register 't': its layout is checked, unless known ('w': slow path) */
static int layoutchk (TR *R, int pc, int a, int t, uint32_t nc,
                      const TValue *key, int ty, Ref w) {
  int k, it, sized = 0, s = srcof(R, a);
  int i = layoutof(R, nc, gcvalue(key), ty);
  if (hasfact(R, s, i)) return 1;
  for (k = 0; k < R->nlayout; k++)
    sized |= (R->facts[s] >> k & 1) && R->layout[k].key != NULL &&
             (R->layout[k].nc & 0xff) == (nc & 0xff);
  if (R->mode == M_EMIT) {
    it = t1item(R, stidx("tm_bk%c%c_%d", "ck"[sized], "?ift"[ty], t), pc, w);
    if (it < 0) return 0;
    bake(R, it, nc, key);
  }
  newfact(R, s, i);
  return 1;
}

/*
** Floats by the index of a loop: 'for i = lo, hi do ... a[i] ... end'.  Its
** first iteration checks all of them at once; the others read and store them
** without looking at size and tags.  (Not in the loop's own region: that is
** entered in the middle, after each time that the loop was left, and would
** check all again.)  Is it known that item R[c] of the table R[b] is a float?
** If so, returns the slot that has the table in memory (not 'b' when that is
** a copy: it might be written for this only, each time); -1: no; -2: error.
*/
static int items (TR *R, int pc, int b, int c, int check) {
  int i, k, it, s = srcof(R, b), l = srcof(R, c) - 2;
  int h = R->loop[pc], e = h < 0 ? 0 : R->lend[h];
  if (e == 0 || GETARG_A(R->code[e]) != l || s >= R->nr) return -1;
  i = layoutof(R, (uint32_t)l, NULL, TY_FLT);
  if (!hasfact(R, s, i)) {
    int st = R->cur[s], used = (R->mode == M_ANALYZE);
    if (!check || i == MAXFACTS || R->nodes[R->n].steady ||
        (!R->r->fun && h == R->h) || findfb(R, pc, b, 2) != NULL ||
        (TYPE(st) != TY_TAB && (TYPE(st) || !guesstab(R, pc, b)))) return -1;
    for (k = 0; k < TR_MAXVER; k++) {  /* do the other iterations use it? */
      int m = R->vers[(h - R->h) * TR_MAXVER + k];
      used |= (m >= 0 && R->nodes[m].steady && (R->nodes[m].facts[s] >> i & 1));
    }
    if (!used) return -1;
    if (!flush1(R, s) || !flush1(R, l) || !flush1(R, l + 1)) return -2;
    if (R->mode == M_EMIT) {
      Opnd x;
      Ref g;
      int r;
      if (TYPE(st) != TY_TAB) {
        if ((it = chkitem(R, s, TY_TAB)) < 0) return -2;
        g = guardx(R, pc, pc, s, 0); R->items[it].x0 = g;
      }
      if (!opreg(R, &x, c, -1) || (r = iopnd(R, &x)) < 0) return -2;
      g = guardx(R, pc, pc, b, 2);
      if ((it = slotitem(R, stidx("tm_rchk_%d", r), l)) < 0) return -2;
      R->items[it].rb = (uint32_t)s * sizeof(StackValue);
      R->items[it].x0 = g;
    }
    newfact(R, s, i);
  }
  return flush1(R, s) ? s : -2;
}

/* access 'it' to the table in slot 's' */
static void isitem (TR *R, int it, int s) {
  R->items[it].t1pc = -1; R->items[it].rb = (uint32_t)s * sizeof(StackValue);
}

/* a typed load of R[a]: stencil <pre>{i,f,t}_<d><key>; 'kc': pool index of
   a constant integer key, or -1; 'el': see 'items' */
static int typedload (TR *R, int pc, int a, int ty, const char *pre,
                      const char *key, int kc, int el) {
  Ref w = (el < 0) ? newslow(R, pc, 1) : ref(K_NEXT, 0);
  int d;
  if (strcmp(pre, "tm_bget") == 0 &&
      !layoutchk(R, pc, GETARG_B(R->code[pc]), key[1] - '0', bakedsite(R, pc, 3),
                 &KT(R, pc)[GETARG_C(R->code[pc])], ty, w)) return 0;
  if (!def(R, a, ty, &d)) return 0;
  if (R->mode == M_EMIT) {
    int it, via7 = (ty == TY_FLT);
    if (ty == TY_TAB && strcmp(pre, "t2_aget") == 0) pre = "tm_aget";
    it = t1item(R, stidx("%s%c_%d%s", pre, "?ift"[ty], via7 ? 7 : d, key),
                pc, w);
    if (it < 0) return 0;
    R->items[it].kc = kc;
    if (el >= 0) isitem(R, it, el);
    if (via7 && d != 7 && newitem(R, stidx("t2_fmov_%d_7", d)) < 0) return 0;
    if (strcmp(pre, "tm_bget") == 0)
      bake(R, it, bakedsite(R, pc, 3), &KT(R, pc)[GETARG_C(R->code[pc])]);
    if (!stdef(R, a, ty, d)) return 0;
  }
  return fall(R, pc + 1);
}

/* a table that has no register but is known to be one: through the scratch
   register, unless the key ('o') has it */
static int tabscr (TR *R, int s, const Opnd *o) {
  int c = R->cur[srcof(R, s)];
  if (R->mode != M_EMIT || R->iscr < 0 || (c & ST_REG) || TYPE(c) != TY_TAB ||
      (o != NULL && o->mem)) return -1;
  return ldslot(R, TY_TAB, R->iscr, s) ? R->iscr : -1;
}

static int lowget (TR *R, int pc) {
  Instruction i = R->code[pc];
  int a = GETARG_A(i), b = GETARG_B(i), isk = GET_OPCODE(i) == OP_GETI;
  int ty, t = -1, kc = -1, el = -1;
  Opnd c;
  char ks[24];
  if (!isk && peek(R, GETARG_C(i)) != TY_INT) return memop(R, pc);
  ty = desttype(R, pc, a);
  if (!isk && ty == TY_FLT && (el = items(R, pc, b, GETARG_C(i), 1)) < -1)
    return 0;
  if (el < 0 && !tabopnd(R, b, a, &t)) return 0;
  if (!isk && !opreg(R, &c, GETARG_C(i), a)) return 0;
  if (el < 0 && t < 0) t = tabscr(R, b, isk ? NULL : &c);
  if (R->mode == M_EMIT) {
    if (isk) { strcpy(ks, "_k"); kc = pooli(R, GETARG_C(i)); }
    else {
      int s = iopnd(R, &c);
      if (s < 0) return 0;
      snprintf(ks, sizeof(ks), "_%d", s);
    }
    if (t >= 0) snprintf(ks + strlen(ks), 12, "_%d", t);
  }
  if (ty != 0)
    return typedload(R, pc, a, ty, el >= 0 ? "tm_rget" : t >= 0 ? "tm_pget"
                                                         : "t2_aget", ks, kc, el);
  if (R->mode == M_EMIT && t < 0 && isk)
    return memop(R, pc);  /* (a copy: a bridge would not fit the plan) */
  if (R->mode == M_EMIT) {
    int it, st = (t >= 0) ? stidx("tm_pgetm%s", ks)
              : stidx("tm_agm%s", ks);
    if (!killcopies(R, a)) return 0;
    if ((it = t1item(R, st, pc, newslow(R, pc, 0))) < 0) return 0;
    R->items[it].kc = kc;
  }
  if (!defmem(R, a)) return 0;
  return fall(R, pc + 1);
}

static int lowset (TR *R, int pc) {
  Instruction i = R->code[pc];
  int a = GETARG_A(i), isk = GET_OPCODE(i) == OP_SETI, c = GETARG_C(i);
  int vk = GETARG_k(i), it, t = -1, kc = -1, isreg, el = -1;
  Ref w;
  int knum = vk && !iscollectable(&KT(R, pc)[c]);
  Opnd b, v;
  char ks[24];
  if (!isk && peek(R, GETARG_B(i)) != TY_INT) return memop(R, pc);
  if ((vk ? tagtype(&KT(R, pc)[c]) : TYPE(R->cur[srcof(R, c)])) != TY_FLT) {
    if (!luaJ_mutated("t2.fact.store")) noitems(R, -1);
  }
  else if (!isk && !vk && inreg(R, c) &&
           (el = items(R, pc, a, GETARG_B(i), 0)) < -1) return 0;
  if (el < 0 && !tabopnd(R, a, -1, &t)) return 0;
  if (!isk && !opreg(R, &b, GETARG_B(i), -1)) return 0;
  isreg = !vk && inreg(R, c) && TYPE(R->cur[srcof(R, c)]) != TY_TAB;
  if (!vk && !isreg && !flush1(R, c)) return 0;
  if (el < 0 && t < 0 && !(isreg && R->creg[srcof(R, c)] == R->iscr))
    t = tabscr(R, a, isk ? NULL : &b);
  if (t < 0 && !isreg && isk) return memop(R, pc);
  if (t >= 0 && vk && !knum && R->mode == M_EMIT) {  /* (an object) */
    if (!flush1(R, a)) return 0;
    t = -1;
    if (isk) return memop(R, pc);
  }
  if (isreg && !regopnd(R, &v, c)) return 0;
  if (R->mode == M_EMIT) {
    if (isk) { strcpy(ks, "k"); kc = pooli(R, GETARG_B(i)); }
    else {
      int s = iopnd(R, &b);
      if (s < 0) return 0;
      snprintf(ks, sizeof(ks), "%d", s);
    }
    if (t >= 0) snprintf(ks + strlen(ks), 12, "_%d", t);
    w = (el < 0) ? newslow(R, pc, 0) : ref(K_NEXT, 0);
    if (isreg && v.ty == TY_FLT && v.reg != 7) {
      if (newitem(R, stidx("t2_fmov_7_%d", v.reg)) < 0) return 0;
      v.reg = 7;
    }
    if (isreg)
      it = stidx("%s%c_%d_%s", el >= 0 ? "tm_rset" : t >= 0 ? "tm_pset"
                 : "t2_aset", "?if"[v.ty], v.reg, ks);
    else if (t >= 0)
      it = stidx("tm_pset%s_%s", vk ? "k" : "m", ks);
    else it = stidx("tm_as%s_%s", vk ? "mk" : "m", ks);
    if ((it = t1item(R, it, pc, w)) < 0) return 0;
    R->items[it].kc = kc;
    if (el >= 0) isitem(R, it, el);
    if (vk && knum && t >= 0) {
      R->items[it].baked = 1; R->items[it].noff = rawtt(&KT(R, pc)[c]);
      memcpy(&R->items[it].pc0, &KT(R, pc)[c].value_, sizeof(uint64_t));
    }
    else if (vk) R->items[it].pc0 = (uint64_t)(uintptr_t)&KT(R, pc)[c];
  }
  return fall(R, pc + 1);
}

static int lowgetfield (TR *R, int pc) {
  Instruction i = R->code[pc];
  int a = GETARG_A(i), ty, t, it;
  uint32_t nc = bakedsite(R, pc, 3);
  char ks[24];
  if (nc == 0) return memop(R, pc);
  if (!tabopnd(R, GETARG_B(i), a, &t)) return 0;
  if (t < 0) return memop(R, pc);
  ty = desttype(R, pc, a);
  snprintf(ks, sizeof(ks), "_%d", t);
  if (ty != 0) return typedload(R, pc, a, ty, "tm_bget", ks, -1, -1);
  if (!killcopies(R, a)) return 0;
  if (R->mode == M_EMIT) {
    it = t1item(R, stidx("tm_bgetm_%d", t), pc, newslow(R, pc, 0));
    if (it < 0) return 0;
    bake(R, it, nc, &KT(R, pc)[GETARG_C(i)]);
  }
  if (!defmem(R, a)) return 0;
  return fall(R, pc + 1);
}

static int lowsetfield (TR *R, int pc) {
  Instruction i = R->code[pc];
  int c = GETARG_C(i), t, st;
  Ref w;
  uint32_t nc = bakedsite(R, pc, 1);
  Opnd v;
  if (nc == 0) return memop(R, pc);
  if (!tabopnd(R, GETARG_A(i), -1, &t)) return 0;
  if (t < 0) return memop(R, pc);
  v.reg = -1; v.ty = 0;
  if (inreg(R, c) && TYPE(R->cur[srcof(R, c)]) != TY_TAB) {
    if (!regopnd(R, &v, c)) return 0;
  }
  else if (!flush1(R, c)) return 0;
  else if (TYPE(R->cur[srcof(R, c)]) == TY_FLT) v.ty = TY_FLT;
  w = newslow(R, pc, 0);
  if (v.ty != 0) {
    if (!layoutchk(R, pc, GETARG_A(i), t, nc, &KT(R, pc)[GETARG_B(i)], v.ty, w))
      return 0;
  }
  else if (!luaJ_mutated("t2.fact.set")) nofacts(R);
  if (R->mode == M_EMIT) {
    if (v.reg < 0 && v.ty == TY_FLT) {
      v.reg = 7;  /* from its slot */
      if (!ldslot(R, TY_FLT, 7, c)) return 0;
    }
    if (v.reg >= 0 && v.ty == TY_FLT && v.reg != 7) {
      if (newitem(R, stidx("t2_fmov_7_%d", v.reg)) < 0) return 0;
      v.reg = 7;
    }
    if (v.reg < 0) st = stidx("tm_bsetm_%d", t);
    else st = stidx("tm_bset%c_%d_%d", "?if"[v.ty], v.reg, t);
    if ((st = t1item(R, st, pc, w)) < 0) return 0;
    bake(R, st, nc, &KT(R, pc)[GETARG_B(i)]);
  }
  return fall(R, pc + 1);
}

static int lowgetupval (TR *R, int pc) {
  Instruction i = R->code[pc];
  int a = GETARG_A(i), v = R->nr + GETARG_B(i), d = -1, ty, it;
  Ref w;
  if (!(R->cur[v] & (ST_REG | ST_FUN))) {
    if ((ty = desttype(R, pc, a)) != 0) {
      w = newslow(R, pc, 1);
      d = setreg(R, v, ty, 0);
      if (d >= 0 && R->mode == M_EMIT) {
        if ((it = loaditem(R, v, ty, 0, d)) < 0) return 0;
        R->items[it].x0 = w;
      }
    }
    else if (!(AOUT(R, pc)[a] & (W_NUM | W_TAB | W_FUN))) return memop(R, pc);
    else R->cur[v] = FUNOF(FN_ANY);
    if (d < 0 && R->mode == M_EMIT) {  /* it stays where it is */
      R->cur[v] = 0;
      w = newslow(R, pc, 0);
      if ((it = upvitem(R, JIT_ST_tr_upok, v)) < 0) return 0;
      R->items[it].x0 = w;
      R->cur[v] = FUNOF(FN_ANY);
    }
  }
  return lowmove(R, pc, a, v);
}

/* GETUPVAL of an inlined callee: its closure is in the slot before its
   frame; an upvalue that is a slot of the region's frames takes the bridge */
static int lowgetupval_c (TR *R, int pc) {
  Instruction i = R->code[pc];
  int a = GETARG_A(i), f = CT(R, pc)->off - 1, it, d = 0;
  Ref w = ref(K_NEXT, 0);
  int ty = desttype(R, pc, a);
  if (ty == TY_TAB) ty = 0;
  if ((f = memof(R, f)) < 0 || !killcopies(R, a)) return 0;
  if (R->mode == M_EMIT) {
    w = newslow(R, pc, 0);
    if ((it = newitem(R, JIT_ST_t2_upvok_c)) < 0) return 0;
    R->items[it].rb = (uint32_t)f * sizeof(StackValue);
    R->items[it].a = (uint32_t)GETARG_B(i);
    R->items[it].x0 = w;
  }
  if (ty != 0 && !def(R, a, ty, &d)) return 0;
  if (R->mode == M_EMIT) {
    it = ty == 0 ? slotitem(R, JIT_ST_t2_upm_c, a)
                 : newitem(R, stidx("t2_up%c_c_%d", "?if"[ty], d));
    if (it < 0) return 0;
    R->items[it].rb = (uint32_t)f * sizeof(StackValue);
    R->items[it].a = (uint32_t)GETARG_B(i);
    R->items[it].x0 = w;
    if (ty != 0 && !stdef(R, a, ty, d)) return 0;
  }
  if (ty == 0) R->cur[a] = 0;
  return fall(R, pc + 1);
}

/* stack slots and depth that every inlined call of the region may need */
static int callroom (TR *R, int *dep) {
  int k, room = 0;
  *dep = 1;
  for (k = 1; k < R->nctx; k++) {
    Ctx *y = &R->ctx[k];
    int n = y->off + GETARG_B(R->code[y->callpc]) - 1 + y->p->maxstacksize;
    if (n > room) room = n;
    if (y->depth > *dep) *dep = y->depth;
  }
  return room;
}

/* a Lua call that continues in the callee's code: R[A] still is a closure
   of the same function, and its frame fits in the stack.  Neither changes
   before the next bridge (or a store to the slot) */
static int lowinline (TR *R, int pc) {
  int x = R->inl[pc], a = GETARG_A(R->code[pc]), it, s = srcof(R, a);
  int f = R->cur[s];
  Ctx *c = &R->ctx[x];
  if (R->mode == M_MARK) R->gain += 6 * R->w;
  if (!(f & ST_FUN) || SRC(f) >= TR_MAXCTX || R->ctx[SRC(f)].p != c->p ||
      !R->cur[ROOM(R)]) {
    int dep, room = callroom(R, &dep), up = (s >= R->nr && R->cur[ROOM(R)]);
    int k = up ? a : memof(R, a);
    if (k < 0) return 0;
    if (R->mode == M_EMIT) {
      it = up ? upvitem(R, JIT_ST_tr_chkfnu, s)
              : slotitem(R, R->cur[ROOM(R)] ? JIT_ST_tr_chkfn
                                            : stidx("tr_chkcall_%d", dep), k);
      if (it < 0) return 0;
      R->items[it].pc0 = (uint64_t)(uintptr_t)c->p;
      R->items[it].pc1 = (uint64_t)(uintptr_t)&R->r->entry;
      R->items[it].a = (uint32_t)(room * (int)sizeof(StackValue));
      { Ref g = guardx(R, pc, pc, a, 0), y = newexit(R, EX_T1, pc, 0, 0, 0);
        R->items[it].x0 = g; R->items[it].x1 = y; }
    }
    R->cur[s] = (State)FUNOF(x);
    R->cur[ROOM(R)] = ST_ROOM;
  }
  return fall(R, c->start);
}

static int lowsetupval (TR *R, int pc) {
  Instruction i = R->code[pc];
  int a = GETARG_A(i), v = R->nr + GETARG_B(i), d, ty;
  Opnd x;
  if (!killcopies(R, R->nr)) return 0;  /* (first: 'a' may be one) */
  if (!inreg(R, a) || TYPE(R->cur[srcof(R, a)]) == TY_TAB)
    return memop(R, pc);
  regopnd(R, &x, a);
  ty = x.ty;
  if (R->mode == M_EMIT &&
      t1item(R, stidx("tm_setup%c_%d", "?if"[ty], x.reg), pc,
             newslow(R, pc, 0)) < 0) return 0;
  forgetupv(R);
  if (WANTS(AOUT(R, pc)[v], ty)) {
    d = setreg(R, v, ty, 0);
    if (R->mode == M_EMIT && d >= 0 &&
        !(ty == TY_INT ? iload(R, d, &x) : floadf(R, d, &x))) return 0;
  }
  return fall(R, pc + 1);
}

static int lowforloop (TR *R, int pc) {
  int a = GETARG_A(R->code[pc]), h = tgt(R, pc, JIT_HOLE_TARGET);
  int ty = TYPE(R->cur[a + 1]), it = -1, d;
  Ref rb, x;
  Opnd c, v;
  if (ty == TY_UNK) ty = guess(R, pc, a + 1);
  if (ty != TY_INT) return memop(R, pc);
  if (!killcopies(R, a + 2)) return 0;
  if (inr(R, h) && (AIN(R, h)[a] & W_NUM) && peek(R, a) == TY_INT &&
      peek(R, a + 2) == TY_INT) {  /* count and index in registers */
    int di;
    if (!flush1(R, a + 1)) return 0;
    if (TYPE(R->cur[a + 1]) != TY_INT) {
      if (R->mode == M_EMIT) {
        if ((it = slotitem(R, JIT_ST_t2_chki, a + 1)) < 0) return 0;
        { Ref g = guardx(R, pc, pc, a + 1, 0); R->items[it].x0 = g; }
      }
      R->cur[a + 1] = TY_INT;
    }
    if (!opreg(R, &c, a, a) || !opreg(R, &v, a + 2, a + 2)) return 0;
    if (R->mode != M_EMIT ||
        (outreg(R, a, TY_INT) >= 0 && outreg(R, a + 2, TY_INT) >= 0)) {
      if (!def(R, a, TY_INT, &d) || !def(R, a + 2, TY_INT, &di)) return 0;
      if (R->mode == M_EMIT && (!iload(R, d, &c) || !iload(R, di, &v))) return 0;
      if (!branch(R, h, 0, &rb)) return 0;
      if (R->mode == M_EMIT) {
        x = newexit(R, EX_INTERP, h, 0, 0, 0);
        if ((it = slotitem(R, stidx("t2_forloop_%d_%d", d, di), a)) < 0) return 0;
        R->items[it].rb = (uint32_t)(a + 1) * sizeof(StackValue);
        R->items[it].target = rb; R->items[it].x0 = x;
        R->items[it].cont = ref(K_ITEM, it + 1);
      }
      return fall(R, pc + 1);
    }
    /* no registers for them: in memory, typed, as tier 1 */
    if (!flush1(R, a) || !flush1(R, a + 2)) return 0;
    x = newslow(R, pc, 0);
    if ((it = t1item(R, stidx("tm_FORLOOP"), pc, x)) < 0) return 0;
    R->cur[a] = R->cur[a + 2] = TY_INT;
    x = newexit(R, EX_INTERP, h, 0, 0, 0);
    if (!branch(R, h, 0, &rb)) return 0;
    R->items[it].target = rb; R->items[it].xt = x;
    R->items[it].cont = ref(K_ITEM, it + 1);
    return fall(R, pc + 1);
  }
  return memop(R, pc);
}

static int lowmath (TR *R, int pc) {
  int a = GETARG_A(R->code[pc]), d, it, rt, s, known, k = -1;
  Ref w = ref(K_NEXT, 0);
  lua_CFunction fn = NULL;
  int m = mathop(R, pc, &fn);
  Opnd b;
  if (m == 0 || peek(R, a + 1) == TY_ANY) return memop(R, pc);
  if (a + 2 < R->nr && (!flush1(R, a + 2) || !killcopies(R, a + 2))) return 0;
  if (!opreg(R, &b, a + 1, a)) return 0;
  s = srcof(R, a);
  known = (R->cur[s] == FUNOF(FN_C + m));
  if (!known && (k = memof(R, a)) < 0) return 0;
  if (R->mode == M_EMIT) {
    w = newslow(R, pc, 0);
    if (!known) {
      if ((it = slotitem(R, JIT_ST_t2_chkfn, k)) < 0) return 0;
      R->items[it].pc0 = (uint64_t)(uintptr_t)fn;
      R->items[it].x0 = w;
    }
    if (!builtinci(R, pc, w) || (it = newitem(R, JIT_ST_t2_room)) < 0)
      return 0;
    R->items[it].a = (uint32_t)((a + 2 + LUA_MINSTACK) * (int)sizeof(StackValue));
    R->items[it].x0 = w;
  }
  rt = (m == 1) ? TY_INT : (m == 2) ? TY_FLT : b.ty;
  if (a + 2 < R->nr) R->cur[a + 2] = 0;
  R->cur[s] = (State)FUNOF(FN_C + m);
  if (!def(R, a, rt, &d)) return 0;
  if (R->mode == M_EMIT) {
    if (m == 1 && b.ty == TY_FLT) {
      if (!floadf(R, 7, &b)) return 0;
      if ((it = newitem(R, stidx("t2_ffloor_%d_7", d))) < 0) return 0;
      R->items[it].x0 = w;
    }
    else if (rt == TY_INT) {
      if (!iload(R, d, &b)) return 0;
      if (m == 3 && newitem(R, stidx("t2_iabs_%d", d)) < 0) return 0;
    }
    else if (!floadf(R, d, &b) ||
             newitem(R, stidx(m == 2 ? "t2_fsqrt_%d" : "t2_fabs_%d", d)) < 0)
      return 0;
    if (!stdef(R, a, rt, d)) return 0;
    if (!(m == 1 && b.ty == TY_INT) && !luaJ_mutated("t2.bi.dead") &&
        !storeslot(R, rt, d, a + 2)) return 0;
  }
  return fall(R, pc + 1);
}


/* one instruction: from the state R->cur; 0 on failure */
static int lower (TR *R, int n) {
  int pc = R->nodes[n].pc;
  Instruction i = R->code[pc];
  OpCode op = GET_OPCODE(i);
  int a = GETARG_A(i), b = getarg(i, POS_B, SIZE_B), d;
  Opnd x, y;
  R->n = n; R->pc = pc; R->pop = 0;
  R->nodes[n].nsucc = 0;
  R->w = R->weight[pc - R->h];
  if (R->loop[pc] >= 0 && !R->nodes[n].steady) {  /* first iteration only? */
    const int *v = &R->vers[(pc - R->h) * TR_MAXVER];
    int k;
    for (k = 0; k < TR_MAXVER; k++)
      if (v[k] >= 0 && R->nodes[v[k]].steady) R->w = (R->w + 7) / 8;
  }
  memcpy(R->cur, IN(R, n), (size_t)R->ns * sizeof(State));
  memcpy(R->facts, R->nodes[n].facts, (size_t)R->ns * sizeof(Facts));
  if (R->mode == M_EMIT) {
    int s;
    for (s = 0; s < R->ns; s++)
      if (R->cur[s] & ST_REG)
        R->creg[s] = R->wcol[webfind(R, WIN(R, n, s))];
    if (R->r->owner->rexec != NULL) {  /* LUA_JIT_STATS */
      int it = newitem(R, JIT_ST_t2_count);
      if (it < 0) return 0;
      { int q = pc;  /* (inlined code counts at the region's CALL) */
        while (R->ctxof[q] > 0) q = CT(R, q)->callpc;
        R->items[it].pc1 = (uint64_t)(uintptr_t)&R->r->owner->rexec[q]; }
    }
  }
  if (R->mode == M_MARK) R->total += R->w;
  switch (R->plan[pc]) {
    case P_BRIDGE: return bridge(R, pc);
    case P_ARITH: {
      int xt, yt, s;
      if (op == OP_SHLI) { opimm(&x, GETARG_sC(i)); y.slot = b; y.isk = 0; }
      else { x.slot = b; x.isk = 0; }
      if (op == OP_ADDI || op == OP_SHRI) opimm(&y, GETARG_sC(i));
      else if (op >= OP_ADDK && op <= OP_BXORK) opk(&y, &KT(R, pc)[GETARG_C(i)]);
      else if (op != OP_SHLI) { y.slot = GETARG_C(i); y.isk = 0; }
      xt = x.isk ? x.ty : peekn(R, x.slot);
      yt = y.isk ? y.ty : peekn(R, y.slot);
      if (ISADDMUL(op) &&
          ((xt == TY_NUM && yt == TY_FLT) || (xt == TY_FLT && yt == TY_NUM))) {
        /* INT or FLT with a float: converted when loaded, float result */
        Opnd *m = (xt == TY_NUM) ? &x : &y, *o = (xt == TY_NUM) ? &y : &x;
        if (!o->isk && !opreg(R, o, o->slot, a)) return 0;
        if ((s = memof(R, m->slot)) < 0) return 0;
        if (R->mode == M_EMIT) {
          int it = slotitem(R, JIT_ST_t2_ldn_7, s);
          if (it < 0) return 0;
          { Ref g = guardx(R, pc, pc, m->slot, 0); R->items[it].x0 = g; }
        }
        if (R->mode == M_MARK) R->gain += R->w;
        m->mem = 0; m->ty = TY_FLT; m->reg = 7;
        return arith(R, pc, op, a, &x, &y);
      }
      if (xt == TY_NUM) xt = TY_ANY;
      if (yt == TY_NUM) yt = TY_ANY;
      if (xt == TY_ANY || yt == TY_ANY ||
          ((xt == TY_FLT || yt == TY_FLT) && op != OP_ADD && op != OP_SUB &&
           op != OP_MUL && op != OP_DIV && op != OP_ADDK && op != OP_SUBK &&
           op != OP_MULK && op != OP_DIVK && op != OP_ADDI))
        return memop(R, pc);
      if (!x.isk && !opreg(R, &x, x.slot, a)) return 0;
      if (!y.isk && !opreg(R, &y, y.slot, a)) return 0;
      return arith(R, pc, op, a, &x, &y);
    }
    case P_UNM: {
      if (peek(R, b) == TY_ANY) return memop(R, pc);
      if (!opreg(R, &x, b, a) || !def(R, a, x.ty, &d)) return 0;
      if (R->mode == M_EMIT &&
          (!(x.ty == TY_INT ? iload(R, d, &x) : floadf(R, d, &x)) ||
           newitem(R, stidx(x.ty == TY_INT ? "t2_ineg_%d" : "t2_fneg_%d", d)) < 0 ||
           !stdef(R, a, x.ty, d))) return 0;
      return fall(R, pc + 1);
    }
    case P_CMP: {
      int J = tgt(R, pc, JIT_HOLE_TARGET), k = GETARG_k(i);
      int xt = peek(R, a), yt;
      const char *cd = "eq";
      if (op == OP_EQ || op == OP_LT || op == OP_LE) yt = peek(R, b);
      else if (op == OP_EQK) { opk(&y, &KT(R, pc)[b]); yt = y.ty; }
      else { opimm(&y, GETARG_sB(i)); yt = xt; }
      if (xt == TY_ANY || xt != yt) return memop(R, pc);
      if (!opreg(R, &x, a, -1)) return 0;
      if ((op == OP_EQ || op == OP_LT || op == OP_LE) && !opreg(R, &y, b, -1))
        return 0;
      if (op == OP_LT || op == OP_LTI || op == OP_GTI) cd = "lt";
      else if (op == OP_LE || op == OP_LEI || op == OP_GEI) cd = "le";
      if (op == OP_GTI || op == OP_GEI)
        return compare(R, pc, cd, &y, &x, k, J);
      return compare(R, pc, cd, &x, &y, k, J);
    }
    case P_MOVE: return lowmove(R, pc, a, b);
    case P_LOADN: {
      if (!(AOUT(R, pc)[a] & W_NUM)) return memop(R, pc);
      if (op == OP_LOADK) opk(&x, &KT(R, pc)[GETARG_Bx(i)]);
      else { opimm(&x, GETARG_sBx(i)); if (op == OP_LOADF) x.ty = TY_FLT; }
      if (!def(R, a, x.ty, &d)) return 0;
      if (R->mode == M_EMIT &&
          (!(x.ty == TY_INT ? iload(R, d, &x) : floadf(R, d, &x)) ||
           !stdef(R, a, x.ty, d))) return 0;
      return fall(R, pc + 1);
    }
    case P_JMP: {
      int t = tgt(R, pc, JIT_HOLE_TARGET);
      if (t > pc) return fall(R, t);
      {
        Ref rr;
        if (R->mode == M_EMIT) {  /* (in line: no jump to a stub and back) */
          Ref p = newexit(R, EX_INTERP, t, 0, 0, 0);
          int it = newitem(R, JIT_ST_t2_poll);
          if (it < 0) return 0;
          R->items[it].x0 = p;
        }
        if (!branch(R, t, 0, &rr)) return 0;
        if (R->mode == M_EMIT) {
          int it = newitem(R, JIT_ST_t2_jmp);
          if (it < 0) return 0;
          R->items[it].target = rr;
        }
        return 1;
      }
    }
    case P_GET: return lowget(R, pc);
    case P_SET: return lowset(R, pc);
    case P_GETFIELD: return lowgetfield(R, pc);
    case P_SETFIELD: return lowsetfield(R, pc);
    case P_GETUPV: return R->ctxof[pc] ? lowgetupval_c(R, pc)
                                       : lowgetupval(R, pc);
    case P_INLINE: return lowinline(R, pc);
    case P_RETJ: return fall(R, R->retto[pc]);
    case P_NIL:
      if (!defmem(R, a)) return 0;
      if (R->mode == M_EMIT && slotitem(R, JIT_ST_tr_nil, a) < 0) return 0;
      return fall(R, R->retto[pc]);
    case P_SETUPV: return lowsetupval(R, pc);
    case P_FORLOOP: return lowforloop(R, pc);
    case P_MATH1: return lowmath(R, pc);
    default: return memop(R, pc);
  }
}

/* }====================================================== */


/*
** {======================================================
** Passes
** =======================================================
*/

static int analyze (TR *R) {
  int n, changed, steps = 0;
  R->mode = M_ANALYZE;
  do {
    changed = 0;
    for (n = 0; n < R->nnodes; n++) {
      if (R->nodes[n].dirty != 2) continue;
      R->nodes[n].dirty = 1;
      if (!lower(R, n)) return 0;
      changed = 1;
      if (++steps > 40 * R->maxnodes) return fail(R, "no fixpoint");
    }
  } while (changed);
  return 1;
}

static int mark (TR *R) {
  int n, k, changed;
  size_t cells = 2 * (size_t)R->nnodes * (size_t)R->ns;
  R->mode = M_MARK;
  R->gain = R->bridges = R->total = 0;
  for (n = 0; n < R->nnodes; n++) {
    R->nodes[n].reach = 0;
    memset(OUT(R, n), 0, (size_t)R->ns * sizeof(State));
  }
  if (cells > R->ncells) {
    R->web = (int *)tmemraw(R, cells * sizeof(int));
    R->wwt = (unsigned *)tmemraw(R, cells * sizeof(unsigned));
    R->wcol = (signed char *)tmem(R, cells);
    if (!R->web || !R->wwt || !R->wcol) return 0;
    R->ncells = cells;
  }
  memset(R->wwt, 0, cells * sizeof(unsigned));
  for (k = 0; k < (int)cells; k++) R->web[k] = k;
  R->nodes[0].reach = R->nodes[R->xn].reach = 1;
  do {
    changed = 0;
    for (n = 0; n < R->nnodes; n++) {
      if (R->nodes[n].reach != 1) continue;
      R->nodes[n].reach = 2;
      if (!lower(R, n)) return 0;
      changed = 1;
    }
  } while (changed);
  return 1;
}

typedef struct Web { int root, isf; unsigned wt; } Web;
static int cmpweb (const void *a, const void *b) {
  const Web *x = (const Web *)a, *y = (const Web *)b;
  if (x->wt != y->wt) return x->wt > y->wt ? -1 : 1;
  return x->root - y->root;
}

/* registers by decreasing weight; a web that finds none lives in memory */
static int color (TR *R) {
  int x = 0, nw = 0, n, s, i;
  size_t cells = 2 * (size_t)R->nnodes * (size_t)R->ns;
  int *busy;  /* per node: registers taken (integer bits 0.., float 8..) */
  int *first, *next;  /* per web, its places (+ 1), linked */
  Web *w;
  R->iscr = R->needi ? NIREG - 1 : -1;
  R->fscr = R->needf ? NFREG - 1 : -1;
  first = (int *)tmem(R, cells * sizeof(int));
  next = (int *)tmemraw(R, cells * sizeof(int));
  busy = (int *)tmem(R, (size_t)R->nnodes * sizeof(int));
  if (!first || !next || !busy) return 0;
  for (n = 0; n < R->nnodes; n++)
    for (s = 0; s < R->ns; s++)
      for (i = 0; i < 2; i++, x++) {
        int r;
        if (!((i ? OUT(R, n) : IN(R, n))[s] & ST_REG) || !R->nodes[n].reach)
          continue;
        r = webfind(R, x);
        nw += (first[r] == 0);
        next[x] = first[r]; first[r] = x + 1;
      }
  w = (Web *)tmem(R, (size_t)nw * sizeof(Web));
  if (w == NULL) return 0;
  for (i = 0, n = 0; i < nw; n++)
    if (first[n] != 0) {
      x = first[n] - 1;
      s = x / 2 % R->ns; x = (x & 1) ? OUT(R, x / (2 * R->ns))[s]
                                     : IN(R, x / (2 * R->ns))[s];
      w[i].root = n; w[i].wt = R->wwt[n];
      w[i++].isf = (TYPE(x) == TY_FLT);
    }
  qsort(w, (size_t)nw, sizeof(Web), cmpweb);
  memset(R->wcol, -1, cells);
  for (i = 0; i < nw; i++) {
    int used = 0, c, isf = w[i].isf;
    int nr = maxregs(isf ? NFREG - (R->fscr >= 0) : NIREG - (R->iscr >= 0));
    for (x = first[w[i].root]; x > 0; x = next[x - 1])
      used |= busy[(x - 1) / (2 * R->ns)];
    if (isf) used >>= 8;
    for (c = 0; c < nr && (used & (1 << c)); c++) ;
    if (c == nr) {
      if (trdebug() > 1)
        fprintf(stderr, "  web %d spilled (weight %u)\n", w[i].root, w[i].wt);
      continue;
    }
    R->wcol[w[i].root] = (signed char)c;
    for (x = first[w[i].root]; x > 0; x = next[x - 1])
      busy[(x - 1) / (2 * R->ns)] |= 1 << (c + (isf ? 8 : 0));
  }
  return 1;
}

/* the in-states before 'spill': kept in, or taken from, 'save' */
static void savein (TR *R, State *save, int back) {
  size_t sz = (size_t)R->ns * sizeof(State);
  int n;
  for (n = 0; n < R->nnodes; n++, save += R->ns)
    if (back) memcpy(IN(R, n), save, sz);
    else memcpy(save, IN(R, n), sz);
}

/* states of the webs without a register: typed, in their slots */
static void spill (TR *R) {
  int n, s;
  for (n = 0; n < R->nnodes; n++)
    for (s = 0; s < R->ns; s++)
      if ((IN(R, n)[s] & ST_REG) && R->wcol[webfind(R, WIN(R, n, s))] < 0)
        IN(R, n)[s] = (State)(s < R->nr ? TYPE(IN(R, n)[s])
                                        : FUNOF(FN_ANY));
}

static void useSnap (TR *R, const Snap *s) {
  memcpy(R->cur, s->st, (size_t)R->ns * sizeof(State));
  memcpy(R->creg, s->reg, (size_t)R->ns);
}

static int emitexit (TR *R, Exit *x) {
  int s, it, cx = R->ctxof[x->tpc];
  Ctx *c = &R->ctx[cx];
  x->item = R->nitems;
  R->pop = 0; R->pc = x->tpc;
  useSnap(R, &x->s);
  for (s = 0; s < R->ns; s++) {
    if (x->kind >= EX_SLOW ? luaJ_mutated("t2.slow.flush")
                           : luaJ_mutated("t2.exit.flush")) break;
    if (!flush1(R, s)) return 0;
  }
  if (x->kind == EX_GUARD || x->kind == EX_LOAD) {
    int gpc = x->hoist >> 2;
    Ctx *gc = CT(R, gpc);
    TRGuard *g = (TRGuard *)calloc(1, sizeof(TRGuard));
    if (g == NULL) return fail(R, "out of memory");
    g->r = R->r; g->v = R->v; g->next = R->v->guards; R->v->guards = g;
    g->p = gc->p; g->pc = gpc - gc->start; g->slot = x->slot - gc->off;
    g->hoist = x->hoist & 3; g->fslot = x->slot; g->nr = R->nr;
    g->off = (x->kind == EX_LOAD) ? gc->off : -1;
    g->at = (cx == 0) ? x->tpc : -1;
    if ((it = newitem(R, JIT_ST_tr_deopt)) < 0) return 0;
    R->items[it].pc1 = (uint64_t)(uintptr_t)g;
    R->items[it].target = ref(K_ITEM, R->nitems);
  }
  if (!x->pushed && !pushframes(R, cx)) return 0;
  if (x->kind == EX_INTERP) {
    if ((it = newitem(R, JIT_ST_exit)) < 0) return 0;
    R->items[it].pc0 = (uint64_t)(uintptr_t)(c->p->code + (x->tpc - c->start));
    return 1;
  }
  if ((it = newitem(R, JIT_ST_t2_jmp)) < 0) return 0;
  R->items[it].target.kind = K_ABS;
  R->items[it].target.abs = luaJ_pcaddr(c->p, x->tpc - c->start);
  return 1;
}

/*
** An entry: an edge from memory, of which nothing is known, to node 'n'.
** Region code is reached in these ways:
** - through r->entry: at a call of the function or a back-edge (T2_ENTER),
**   also right after the compilation (luaJ_h_t2enter);
** - through a guard's link (TRGuard.to), to the second entry or, when the
**   check is at the region's head, to the first, at any time later;
** - by a return after a bridge, also in a coroutine resumed since.
** The first two come here, where tr_room looks whether the inlined Protos
** are alive: a link may outlive them.  The last does not, but a bridge makes
** the region forget ROOM and all functions, so that the next inlined call
** has a tr_chkcall, which looks again; and what is running (the callee
** around a bridge inside of it) has a real frame, which keeps it alive.
*/
static int emitentry (TR *R, int n) {
  R->pc = R->nodes[n].pc; R->pop = 0;
  memset(R->cur, 0, (size_t)R->ns * sizeof(State));
  nofacts(R);
  if (R->nctx > 1) {  /* once for its calls */
    int it, dep, room = callroom(R, &dep);
    Ref x = newexit(R, EX_T1, R->pc, 0, 0, 0);
    if ((it = newitem(R, stidx("tr_room_%d", dep))) < 0) return 0;
    R->items[it].a = (uint32_t)(room * (int)sizeof(StackValue));
    R->items[it].pc1 = (uint64_t)(uintptr_t)
      ((n == 0 ? luaJ_mutated("t2.room.head") : luaJ_mutated("t2.room.link"))
       ? (void **)&R->r->owner : &R->r->entry);
    R->items[it].x1 = x;
    R->cur[ROOM(R)] = ST_ROOM;
  }
  return fixup(R, n);
}

static int emit (TR *R) {
  int n, it, ns, nx;
  R->mode = M_EMIT;
  R->role = R->weak = 0;
  R->nitems = R->nexits = R->nstubs = R->npool = 0;
  for (n = 0; n < R->nnodes; n++) R->nodes[n].item = -1;
  if ((it = newitem(R, JIT_ST_t2_count)) < 0) return 0;
  R->items[it].pc1 = (uint64_t)(uintptr_t)&R->r->nentry;
  if (!emitentry(R, 0)) return 0;
  R->next = 0;
  for (;;) {  /* chains of nodes */
    int chain = (R->next >= 0);
    if (!chain) {
      int best = -1;
      for (n = 0; n < R->nnodes; n++)
        if (R->nodes[n].reach && R->nodes[n].item < 0 &&
            (best < 0 || R->nodes[n].pc < R->nodes[best].pc)) best = n;
      if (best < 0) break;
      R->next = best;
    }
    n = R->next; R->next = -1;
    R->nodes[n].item = R->nitems;
    if (!lower(R, n)) return 0;
  }
  if (R->xn > 0) {
    R->role = 1; R->xitem = R->nitems;
    if (!emitentry(R, R->xn)) return 0;
    if ((it = newitem(R, JIT_ST_t2_jmp)) < 0) return 0;
    R->items[it].target = ref(K_NODE, R->xn);
  }
  for (ns = nx = 0;;) {  /* stubs and exits */
    if (ns < R->nstubs) {
      Stub b = R->stubs[ns];
      R->role = 1;
      R->stubs[ns++].item = R->nitems;
      useSnap(R, &b.from);
      R->pop = 0;
      if (b.pop && !popframes(R, b.pop)) return 0;
      if (b.poll) {
        Ref x = newexit(R, EX_INTERP, b.tpc, 0, 0, 0);
        if ((it = newitem(R, JIT_ST_t2_poll)) < 0) return 0;
        R->items[it].x0 = x;
      }
      if (b.node < 0) {
        Ref x = newexit(R, EX_T1, b.tpc, 0, 0, 0);
        if ((it = newitem(R, JIT_ST_t2_jmp)) < 0) return 0;
        R->items[it].target = x;
      }
      else {
        if (!fixup(R, b.node)) return 0;
        if ((it = newitem(R, JIT_ST_t2_jmp)) < 0) return 0;
        R->items[it].target = ref(K_NODE, b.node);
      }
    }
    else if (R->weak) return fail(R, "state");
    else if (nx < R->nexits) {
      Exit x = R->exits[nx];
      R->role = 2;
      if (!emitexit(R, &x)) return 0;
      R->exits[nx++].item = x.item;
    }
    else break;
  }
  return R->why == NULL;
}


static int resolveitem (TR *R, int it, Ref r) {
  switch (r.kind) {
    case K_NEXT: return it + 1;
    case K_NODE: return R->nodes[r.v].item;
    case K_STUB: return R->stubs[r.v].item;
    case K_EXIT: return r.v < 0 ? -1 : R->exits[r.v].item;
    case K_ITEM: return r.v;
    default: return -1;
  }
}

static Ref *holeref (Item *item, int h) {
  switch (h) {
    case JIT_HOLE_CONT: return &item->cont;
    case JIT_HOLE_TARGET: return &item->target;
    case JIT_HOLE_SKIP: return &item->skip;
    case JIT_HOLE_X0: return &item->x0;
    case JIT_HOLE_X1: return &item->x1;
    case JIT_HOLE_X2: return &item->x2;
    case JIT_HOLE_XT: return &item->xt;
    case JIT_HOLE_POST: return &item->post;
    default: return NULL;
  }
}

/* which of A, B, C are registers of the frame */
static int regargs (Instruction i) {
  OpCode op = GET_OPCODE(i);
  int m = 1;
  if (op == OP_JMP || op == OP_EXTRAARG || op == OP_SETTABUP) m = 0;
  if ((op >= OP_ADDI && op <= OP_SHR) || op == OP_MOVE ||
      op == OP_GETTABLE || op == OP_GETI || op == OP_GETFIELD ||
      op == OP_SELF || op == OP_UNM || op == OP_BNOT || op == OP_NOT ||
      op == OP_LEN ||
      op == OP_EQ || op == OP_LT || op == OP_LE || op == OP_TESTSET ||
      op == OP_MMBIN || op == OP_SETTABLE) m |= 2;
  if ((op >= OP_ADD && op <= OP_SHR) || op == OP_GETTABLE) m |= 4;
  if ((op == OP_SETTABLE || op == OP_SETI || op == OP_SETFIELD ||
       op == OP_SETTABUP) && !GETARG_k(i)) m |= 4;
  return m;
}

static uint64_t t1hole (TR *R, Item *it, int h) {
  Ctx *c = CT(R, it->t1pc);
  int pc = it->t1pc - c->start;
  uint64_t v = luaJ_t1hole(R->L, c->p, c->pi, pc, h);
  if (!it->pushed && c->off > 0) {  /* 'base' is the region's */
    int m = regargs(c->p->code[pc]);
    if ((h == JIT_HOLE_RA && (m & 1)) || (h == JIT_HOLE_RB && (m & 2)) ||
        (h == JIT_HOLE_RC && (m & 4)) ||
        (h == JIT_HOLE_FSIZE && !luaJ_mutated("t2.inl.top")))
      v += (uint64_t)c->off * sizeof(StackValue);
  }
  return v;
}

/* LUA_JIT_DUMP: the items of a region */
static void dumpitems (TR *R, const unsigned char *code) {
  const char *d = getenv("LUA_JIT_DUMP");
  char name[512];
  FILE *f;
  int it;
  if (d == NULL || *d == '\0') return;
  snprintf(name, sizeof(name), "%s/items.txt", d);
  if ((f = fopen(name, "a")) == NULL) return;
  for (it = 0; it < R->nitems; it++) {
    Item *i = &R->items[it];
    fprintf(f, "%lx %u %lx %u %s %d %s %d %d\n",
            (unsigned long)(uintptr_t)(code + i->off), i->size,
            (unsigned long)(uintptr_t)(code + i->coff),
            luaJ_stencil(R->L, i->st)->csize, luaJ_stencilname(i->st),
            i->srcpc + 1, opnames[GET_OPCODE(R->code[i->srcpc])], i->role,
            CT(R, i->srcpc)->p->linedefined);
  }
  fclose(f);
  snprintf(name, sizeof(name), "%s/region-%lx.bin", d, (unsigned long)(uintptr_t)code);
  if ((f = fopen(name, "wb")) == NULL) return;
  it = R->nitems - 1;
  fwrite(code, 1, R->items[it].coff + luaJ_stencil(R->L, R->items[it].st)->csize, f);
  fclose(f);
}

/* the code; its address, or NULL */
static unsigned char *finish (TR *R) {
  int it;
  size_t poolsize = ((size_t)R->npool * 8 + 15) & ~(size_t)15;
  size_t codesize = 0, total;
  unsigned char *blk, *code;
  for (it = 0; it < R->nitems; it++) {
    Item *item = &R->items[it];
    const JitStencil *st = luaJ_stencil(R->L, item->st);
    item->off = (uint32_t)codesize;
    item->size = st->size;
    if (st->tail_hole >= 0) {
      Ref *rr = holeref(item, st->tail_hole);
      if (rr != NULL && resolveitem(R, it, *rr) == it + 1) item->size -= 5;
    }
    codesize += item->size;
  }
  for (it = 0; it < R->nitems; it++) {
    R->items[it].coff = (uint32_t)codesize;
    codesize += luaJ_stencil(R->L, R->items[it].st)->csize;
  }
  total = (poolsize + codesize + 15) & ~(size_t)15;
  blk = luaJ_codealloc(R->L, total);
  if (blk == NULL) { R->why = "no code space"; return NULL; }
  if (R->npool > 0) memcpy(blk, R->pool, (size_t)R->npool * 8);
  code = blk + poolsize;
  for (it = 0; it < R->nitems; it++) {
    Item *item = &R->items[it];
    const JitStencil *st = luaJ_stencil(R->L, item->st);
    unsigned char *P = code + item->off, *cold = code + item->coff - st->size;
    int k;
    memcpy(P, st->code, item->size);
    if (st->csize) memcpy(cold + st->size, st->code + st->size, st->csize);
    for (k = 0; k < st->nrel; k++) {
      const JitReloc *rel = &st->rel[k];
      uint64_t hv = 0;
      if (rel->offset >= item->size && rel->offset < st->size) continue;
      if (rel->target == JIT_T_HOLE) {
        Ref *rr = holeref(item, rel->id);
        if (rr != NULL) {
          if (rr->kind == K_ABS) hv = (uint64_t)(uintptr_t)rr->abs;
          else {
            int t = resolveitem(R, it, *rr);
            if (t < 0 || t >= R->nitems) { R->why = "unresolved"; goto bad; }
            hv = (uint64_t)(uintptr_t)(code + R->items[t].off);
          }
        }
        else if (rel->id == JIT_HOLE_ENTRY)
          hv = (uint64_t)(uintptr_t)CT(R, item->t1pc)->p->jit_entry;
        else if (rel->id == JIT_HOLE_PC0 && (item->pc0 != 0 || item->baked)) hv = item->pc0;
        else if (item->baked && rel->id == JIT_HOLE_B) hv = item->noff;
        else if (item->baked && rel->id == JIT_HOLE_C) hv = item->nlsz;
        else if (item->t1pc >= 0 && !(rel->id == JIT_HOLE_KC && item->kc >= 0))
          hv = t1hole(R, item, rel->id);
        else switch (rel->id) {
          case JIT_HOLE_RA: hv = item->ra; break;
          case JIT_HOLE_RB: hv = item->rb; break;
          case JIT_HOLE_A: case JIT_HOLE_B: hv = item->a; break;
          case JIT_HOLE_UVB: hv = item->uvb; break;
          case JIT_HOLE_CALLST: hv = item->cs; break;
          case JIT_HOLE_PC0: hv = item->pc0; break;
          case JIT_HOLE_PC1: hv = item->pc1; break;
          case JIT_HOLE_MUT: hv = luaJ_muthole; break;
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
  if (!luaJ_codeseal(R->L, blk, total)) { R->why = "seal"; return NULL; }
  R->v->code = blk; R->v->size = total;
  luaJ_dumpregion(R->L, "t2", blk, total, R->p, R->h);
  dumpitems(R, code);
  return code;
 bad:
  luaJ_codeseal(R->L, blk, total);
  luaJ_codefree(G(R->L)->jit, blk, total);
  return NULL;
}


static void weights (TR *R) {
  int pc, q, c;
  for (c = 0; c < R->nctx; c++) {
    int lo = c ? R->ctx[c].start : R->h;
    int hi = c ? lo + R->ctx[c].n - 1 : R->e;
    for (pc = lo; pc <= hi; pc++)
      R->weight[pc - R->h] = c ? R->weight[R->ctx[c].callpc - R->h] : 1;
    for (pc = lo; pc <= hi; pc++) {
      int t, k[2], j, n = R->retto[pc] >= 0 || R->inl[pc] ? 0 : succs(R, pc, k);
      if (c == 0 && pc == hi) break;
      for (j = 0; j < n; j++) {
        t = k[j];
        if (t > pc || t < lo + (c == 0 && !R->r->fun)) continue;
        for (q = t; q <= pc; q++)
          if (R->weight[q - R->h] < 32768) R->weight[q - R->h] *= 8;
      }
    }
  }
}

/* the innermost loops ('loop'); an inlined callee without loops belongs to
   the one of its call */
static int isbridge (TR *R, int pc) {
  OpCode op = GET_OPCODE(R->code[pc]);
  return R->plan[pc] == P_BRIDGE &&  /* (MMBIN: its operation jumps over it) */
         op != OP_MMBIN && op != OP_MMBINI && op != OP_MMBINK;
}

static void loops (TR *R) {
  int c, pc, q, j;
  memset(R->loop, -1, (size_t)R->maxvn * sizeof(short));
  for (c = R->nctx - 1; c >= 0; c--) {  /* (callees first) */
    int lo = c ? R->ctx[c].start : R->h;
    int hi = c ? lo + R->ctx[c].n - 1 : R->e;
    for (pc = lo; pc <= hi; pc++) {
      int k[2], n = R->retto[pc] >= 0 || R->inl[pc] ? 0 : succs(R, pc, k);
      for (j = 0; j < n; j++) {
        int t = k[j], inner = 0;
        if (t > pc || t < lo) continue;
        for (q = t; q <= pc; q++)
          inner |= isbridge(R, q) ||
                   (R->loop[q] >= 0 && R->loop[q] != t) ||
                   (R->inl[q] && R->ctx[R->inl[q]].loops);
        for (q = t; q <= pc && !inner; q++) R->loop[q] = (short)t;
        R->ctx[c].loops = 1;
      }
    }
    for (pc = lo; pc <= hi; pc++)
      if (R->inl[pc]) R->ctx[c].loops |= R->ctx[R->inl[pc]].loops;
  }
  for (c = 1; c < R->nctx; c++)
    for (q = 0; q < R->ctx[c].n + 2; q++)
      if (!R->ctx[c].loops)
        R->loop[R->ctx[c].start + q] = R->loop[R->ctx[c].callpc];
  /* 'lend': the FORLOOP that is the only way out (a loop that is left early
     may be too short to pay for a check of all its items) */
  memset(R->lend, 0, (size_t)R->maxvn * sizeof(short));
  for (pc = R->h; pc < R->vn; pc++)
    if (inr(R, pc) && R->loop[pc] >= 0 && !R->inl[pc] && R->retto[pc] < 0 &&
        GET_OPCODE(R->code[pc]) == OP_FORLOOP) R->lend[R->loop[pc]] = (short)pc;
  for (pc = R->h; pc < R->vn; pc++) {
    int h = R->loop[pc], k[2];
    if (!inr(R, pc) || h < 0 || pc == R->lend[h]) continue;
    for (j = succs(R, pc, k) - 1; j >= 0; j--)
      if (!inr(R, k[j]) || R->loop[k[j]] != h) R->lend[h] = 0;
  }
}

/*
** {======================================================
** Inlining: the callee's bytecode, renumbered into the frame of the
** region, is appended to 'code'; its returns become moves that continue
** after the call
** =======================================================
*/

static Instruction renumber (Instruction i, int off) {
  int m = regargs(i);
  if (m & 1) SETARG_A(i, GETARG_A(i) + off);
  if (m & 2) setarg(i, getarg(i, POS_B, SIZE_B) + off, POS_B, SIZE_B);
  if (m & 4) setarg(i, getarg(i, POS_C, SIZE_C) + off, POS_C, SIZE_C);
  return i;
}

static void inlinecalls (TR *R, int lo, int hi, int depth);

static int tryinline (TR *R, int pc, int depth) {
  Instruction i = R->code[pc];
  int a = GETARG_A(i), c = GETARG_C(i), ty, k, x, d;
  int svn = R->vn, sctx = R->nctx, snr = R->nr, off = a + 1, self = 0;
  const TValue *v;
  LClosure *cl;
  Proto *q;
  Ctx *X;
  unsigned char *reach;
  if (GETARG_B(i) == 0 || (c != 1 && c != 2) || depth > 3 ||
      R->nctx >= TR_MAXCTX || findfb(R, pc, a, 0) != NULL) return 0;
  v = specval(R, pc, a, 0, &ty);
  if (v == NULL || !ttisLclosure(v)) return 0;
  cl = clLvalue(v); q = cl->p;
  if (isvararg(q) ||
      q->sizecode > 70 || q->numparams > GETARG_B(i) - 1 ||
      off + q->maxstacksize > 200 || R->vn + q->sizecode + 2 > R->maxvn)
    return 0;
  for (k = R->ctxof[pc]; ; k = R->ctx[k].parent) {
    if (R->ctx[k].p == q) self++;
    if (k == 0) break;
  }
  if (self > 1) return 0;
  for (k = 0; k < cl->nupvalues; k++)  /* (it would take the bridge) */
    if (cl->upvals[k] == NULL ||
        (cl->upvals[k]->v.p >= s2v(R->base) &&
         cl->upvals[k]->v.p < s2v(R->base + 250))) return 0;
  if (luaJ_t2_depsof(R->L, q) == NULL || q->jit == NULL ||
      q->jit_entry == NULL) return 0;  /* (compiles it) */
  x = R->nctx++;
  X = &R->ctx[x];
  X->p = q; X->cl = cl; X->off = off; X->start = R->vn; X->n = q->sizecode;
  X->parent = R->ctxof[pc]; X->callpc = pc; X->depth = depth;
  X->pi = luaJ_t1select(R->L, q);
  if (X->pi == NULL) { R->nctx = sctx; return 0; }
  reach = (unsigned char *)calloc((size_t)q->sizecode + 2, 1);
  if (reach == NULL) goto no;
  for (k = 0; k < q->sizecode + 2; k++) {
    int vp = X->start + k;
    R->code[vp] = k < q->sizecode ? renumber(q->code[k], off)
                                  : CREATE_sJ(OP_JMP, OFFSET_sJ, 0);
    R->ctxof[vp] = (short)x; R->retto[vp] = -1; R->inl[vp] = 0;
  }
  R->vn += q->sizecode + 2;
  /* returns */
  for (k = 0; k < q->sizecode; k++) {
    Instruction o = q->code[k];
    OpCode op = GET_OPCODE(o);
    int vp = X->start + k, nr;
    if (op == OP_RETURN0) nr = 0;
    else if (op == OP_RETURN1) nr = 1;
    else if (op == OP_RETURN && !GETARG_k(o) && GETARG_C(o) == 0 &&
             (GETARG_B(o) == 1 || GETARG_B(o) == 2)) nr = GETARG_B(o) - 1;
    else if (op == OP_RETURN || op == OP_TAILCALL) continue;
    else continue;
    R->retto[vp] = pc + 1;
    if (c == 1) R->code[vp] = CREATE_sJ(OP_JMP, OFFSET_sJ, 0);
    else if (nr == 0) R->code[vp] = CREATE_ABCk(OP_LOADNIL, a, 0, 0, 0);
    else R->code[vp] = CREATE_ABCk(OP_MOVE, a, GETARG_A(o) + off, 0, 0);
  }
  R->inl[pc] = (short)x;
  if (R->nr < off + q->maxstacksize) R->nr = off + q->maxstacksize;
  inlinecalls(R, X->start, X->start + X->n - 1, depth + 1);
  /* reachable code: no bridges, which would make the frame real */
  reach[0] = 1;
  do {
    d = 0;
    for (k = 0; k < q->sizecode; k++) {
      int t[2], n, j, vp = X->start + k;
      OpCode op = GET_OPCODE(R->code[vp]);
      if (reach[k] != 1) continue;
      reach[k] = 2; d = 1;
      if (op == OP_RETURN || op == OP_TAILCALL) goto no;
      if (makeplan(R, vp) == P_BRIDGE) goto no;
      if (R->retto[vp] >= 0) continue;
      if (R->inl[vp]) { t[0] = vp + 1; n = 1; }
      else n = succs(R, vp, t);
      for (j = 0; j < n; j++)
        if (t[j] >= X->start && t[j] < X->start + q->sizecode &&
            !reach[t[j] - X->start]) reach[t[j] - X->start] = 1;
    }
  } while (d);
  free(reach);
  return 1;
 no:
  free(reach);
  R->inl[pc] = 0;
  while (R->nctx > sctx) free(R->ctx[--R->nctx].pi);
  R->vn = svn; R->nr = snr;
  return 0;
}

static void inlinecalls (TR *R, int lo, int hi, int depth) {
  int pc;
  for (pc = lo; pc <= hi; pc++)
    if (GET_OPCODE(R->code[pc]) == OP_CALL && R->retto[pc] < 0 &&
        luaJ_stencilname(PI(R, pc)->st) != NULL)
      tryinline(R, pc, depth);
}

/* }====================================================== */

static void debuglist (TR *R) {
  int it, n;
  for (n = 0; n < R->nnodes; n++) {
    TNode *N = &R->nodes[n];
    int s;
    if (!N->reach) continue;
    fprintf(stderr, " n%d%s pc %d %s plan %d w %u item %d in:", n, N->steady ? "s" : "", N->pc + 1,
            opnames[GET_OPCODE(R->code[N->pc])],
            R->plan[N->pc], R->weight[N->pc - R->h], N->item);
    for (s = 0; s < R->ns; s++) {
      int v = IN(R, n)[s];
      if (v & (ST_COPY | ST_FUN))
        fprintf(stderr, " %d%c%d", s, v & ST_COPY ? '=' : 'F', SRC(v));
      else if (v) fprintf(stderr, " %d:%c%s%d", s, "?ift"[TYPE(v)],
                     (v & ST_DIRTY) ? "*" : (v & ST_REG) ? "" : "m",
                     (v & ST_REG) ? R->wcol[webfind(R, WIN(R, n, s))] : 0);
    }
    fprintf(stderr, " ->");
    for (s = 0; s < N->nsucc; s++) fprintf(stderr, " n%d", N->succ[s]);
    fputc('\n', stderr);
  }
  if (trdebug() > 2) fprintf(stderr, "  code %p\n", (void *)R->v->code);
  if (trdebug() > 2)
    for (it = 0; it < R->nitems; it++) {
      Item *i = &R->items[it];
      fprintf(stderr, "  %d %x+%u %s t1pc %d ra %d -> c%d t%d x%d\n", it, i->off,
              i->size, luaJ_stencilname(i->st), i->t1pc,
              (int)(i->ra / sizeof(StackValue)), resolveitem(R, it, i->cont),
              resolveitem(R, it, i->target), resolveitem(R, it, i->x0));
    }
}


#if defined(LUAI_ASSERT) || defined(LUAJ_T2CHECK)
#include "ljit_r_trck.h"
#else
#define ckregion(R)	((void)0)
#endif

static void freever (struct JitState *js, TRVer *v) {
  while (v->guards != NULL) {
    TRGuard *g = v->guards;
    v->guards = g->next;
    free(g);
  }
  if (v->code) luaJ_codefree(js, v->code, v->size);
  free(v);
}

/* a version of region 'r' to be: with the facts of the one the guard 'g'
   is in, and what 'g' saw ('ty').  Only the place that failed gets less
   typed: one type, then any number; or any value, if it saw what it expected
   (an item that is not in the array part).  So it fails a few times at most.
   NULL: nothing new */
static TRVer *newver (const TRGuard *g, int ty) {
  int n = g ? g->v->nfb : 0;
  TRVer *v = (TRVer *)calloc(1, sizeof(TRVer) + (size_t)n * sizeof(TRFb));
  TRFb *f;
  if (v == NULL || g == NULL) return v;
  memcpy(v->fb, g->v->fb, (size_t)n * sizeof(TRFb));
  v->nfb = n;
  f = findfact(v, g->p, g->pc, g->slot, g->hoist);
  if (f == NULL) {
    f = &v->fb[v->nfb++];
    f->p = g->p; f->pc = g->pc; f->slot = (short)g->slot; f->ty = (short)ty;
  }
  else {
    if (f->ty == ty && ty < FB_NOHOIST && !luaJ_mutated("t2.ver.any"))
      ty = TY_ANY;
    else if (f->ty != ty)
      ty = (ty == TY_ANY || f->ty == TY_ANY || luaJ_mutated("t2.ver.num"))
           ? TY_ANY : TY_NUM;
    if (f->ty == ty) { free(v); return NULL; }
    f->ty = (short)ty;
  }
  return v;
}

/* compile region 'r' for the live frame 'ci', whose registers are in their
   slots: the first version ('g' NULL), or one for the guard 'g' that saw
   'ty'.  Where to go on in it, or NULL: in tier 1 */
void *luaJ_tr_compile (lua_State *L, CallInfo *ci, JitT2Ref *r,
                       const TRGuard *g, int ty) {
  Proto *p = r->owner->p;
  TR R_, *R = &R_;
  int pc, tries, first;
  unsigned char *code = NULL;
  void *to = NULL;
  size_t nb, ns;
  State *save;
  memset(R, 0, sizeof(*R));
  R->L = L; R->p = p; R->r = r;
  if ((R->v = newver(g, ty)) == NULL) return NULL;
  luaJ_t2_clock(L, -1);
  R->live = g ? g->at : -1;
  /* is it where the region is entered from now on?  A load that gave another
     type may do so again.  The type of a slot is a matter of this entry: the
     new version is one more choice, entered where its check fails, unless
     most entries end in it (and there were some) */
  first = (g == NULL || g->at < 0 || g->off >= 0 || luaJ_mutated("t2.ver.first") ||
           4 * (uint64_t)g->n > 3 * (uint64_t)(r->nentry - g->n0) + 16);
  R->at = (first || luaJ_mutated("t2.ver.entry")) ? -1 : g->at;
  R->h = r->head; R->e = r->end;
  R->nr = p->maxstacksize;
  R->ns = R->nr;
  R->base = ci->func.p + 1; R->cl = clLvalue(s2v(ci->func.p));
  if (R->e - R->h + 1 > TR_MAXPC || R->ns < 1 || R->ns > 250) { R->why = "too large"; goto done; }
  R->maxvn = p->sizecode + 2 + TR_MAXINL;
  R->code = (Instruction *)tmem(R, (size_t)R->maxvn * sizeof(Instruction));
  R->ctxof = (short *)tmem(R, (size_t)R->maxvn * sizeof(short));
  R->retto = (int *)tmem(R, (size_t)R->maxvn * sizeof(int));
  R->inl = (short *)tmem(R, (size_t)R->maxvn * sizeof(short));
  R->plan = (unsigned char *)tmem(R, (size_t)R->maxvn);
  R->loop = (short *)tmem(R, (size_t)R->maxvn * sizeof(short));
  R->lend = (short *)tmem(R, (size_t)R->maxvn * sizeof(short));
  R->nctx = 1;
  R->ctx[0].p = p; R->ctx[0].cl = R->cl; R->ctx[0].n = p->sizecode;
  R->ctx[0].pi = luaJ_t1select(L, p);
  if (R->why != NULL || R->ctx[0].pi == NULL) goto done;
  memcpy(R->code, p->code, (size_t)p->sizecode * sizeof(Instruction));
  R->code[p->sizecode] = R->code[p->sizecode + 1] = CREATE_sJ(OP_JMP, OFFSET_sJ, 0);
  memset(R->retto, -1, (size_t)R->maxvn * sizeof(int));
  R->vn = p->sizecode + 2;
  inlinecalls(R, R->h, R->e, 1);
  R->ns = R->nr + p->sizeupvalues + 1;
  if (R->ns > 250) { R->why = "too large"; goto done; }
  R->nb = R->vn - R->h;
  nb = (size_t)R->nb; ns = (size_t)R->ns;
  R->maxnodes = R->nb * TR_MAXVER;
  if (R->maxnodes > TR_MAXNODES) R->maxnodes = TR_MAXNODES;
  R->antin = (unsigned char *)tmem(R, nb * ns);
  R->antout = (unsigned char *)tmem(R, nb * ns);
  R->weight = (unsigned *)tmem(R, nb * sizeof(unsigned));
  R->vers = (int *)tmem(R, nb * TR_MAXVER * sizeof(int));
  R->nodes = (TNode *)tmemraw(R, (size_t)R->maxnodes * sizeof(TNode));
  R->cur = (State *)tmem(R, ns * sizeof(State));
  R->tmpw = (unsigned char *)tmem(R, ns);
  R->facts = (Facts *)tmem(R, ns * sizeof(Facts));
  R->creg = (signed char *)tmem(R, ns);
  if (R->why != NULL) goto done;
  memset(R->vers, -1, nb * TR_MAXVER * sizeof(int));
  for (pc = R->h; pc < R->vn; pc++)
    if (inr(R, pc)) R->plan[pc] = (unsigned char)makeplan(R, pc);
  weights(R);
  loops(R);
  if (!ant(R)) goto done;
  if (newnode(R, R->h, 0) < 0) goto done;
  R->nodes[0].dirty = 2;  /* all in memory, unknown */
  if (R->at > R->h) {
    if ((R->xn = newnode(R, R->at, 0)) < 0) goto done;
    R->nodes[R->xn].dirty = 2;
  }
  if (R->nctx > 1) IN(R, 0)[ROOM(R)] = IN(R, R->xn)[ROOM(R)] = ST_ROOM;
  if (!analyze(R) || !mark(R)) goto done;
  if (R->gain * 100 < R->total * TR_MINGAIN || R->gain == 0) {
    R->why = R->gain ? "too little in registers" : "nothing in registers";
    if (g != NULL && first && !luaJ_mutated("t2.ver.pay")) {
      /* (it paid only while the checks held) */
      r->entry = NULL; r->state = T2S_OFF;
      luaJ_t2_unprobe(r);
    }
    goto done;
  }
  save = (State *)tmemraw(R, (size_t)R->nnodes * ns * sizeof(State));
  if (save == NULL) goto done;
  savein(R, save, 0);
  R->insave = save;
  for (tries = 0; tries < TR_MAXTRIES; tries++) {
    savein(R, save, 1);  /* (undo 'spill') */
    if (!color(R)) goto done;
    spill(R);
    R->why = NULL;
    if (emit(R)) { ckregion(R); code = finish(R); break; }
    if (R->why == NULL || (strcmp(R->why, "scratch") != 0 &&
                           (strcmp(R->why, "state") != 0 ||
                            luaJ_mutated("t2.edge.fact")))) break;
  }
 done:
  if (trdebug() || luaJ_statson(L)) {
    const char *k = r->fun ? "function" : "loop";
    int line = luaG_getfuncline(p, r->head);
    if (code == NULL)
      fprintf(stderr, "[jit] tier2: reject %s at pc %d (line %d): %s\n",
              k, r->head + 1, line, R->why ? R->why : "?");
    else
      fprintf(stderr, "[jit] tier2: compiled %s at pc %d-%d (line %d): "
              "%d bytes, %d nodes, weights: %lu in registers, %lu bridges, "
              "%lu all; %d inlined, version %d\n", k, r->head + 1,
              r->end + 1, line, (int)R->v->size, R->nnodes, R->gain,
              R->bridges, R->total, R->nctx - 1, r->nver + 1);
    if (trdebug() > 1 && R->nnodes > 0 && R->web != NULL) debuglist(R);
  }
  for (pc = 1; code != NULL && pc < R->nctx; pc++)
    if (!luaJ_t2_adddep(L, r, R->ctx[pc].p)) code = NULL;
  if (code == NULL) {
    if (g == NULL && R->why) { r->why = R->why; r->whypc = R->pc; }
    freever(G(L)->jit, R->v);
  }
  else {
    R->v->next = r->ver; r->ver = R->v; r->nver++; r->size += R->v->size;
    luaJ_t2_stats(G(L)->jit)->ncompiled++;
    luaJ_t2_stats(G(L)->jit)->ninlcomp += (R->nctx > 1);
    to = R->xn > 0 ? code + R->items[R->xitem].off : R->at < 0 && g ? NULL : code;
    if (first) r->entry = code;
  }
  while (R->mem != NULL) { void *m = R->mem; R->mem = *(void **)m; free(m); }
  while (R->nctx > 0) free(R->ctx[--R->nctx].pi);
  free(R->items); free(R->exits); free(R->stubs);
  free(R->pool);
  luaJ_t2_clock(L, 1);
  return to;
}


/* the type of what the load of 'g', which missed, is about to give */
static int loadtype (CallInfo *ci, const TRGuard *g) {
  Instruction i = g->p->code[g->pc];
  StkId base = ci->func.p + 1 + g->off;
  const TValue *b = s2v(base + GETARG_B(i));
  TValue k, v;
  if (luaJ_mutated("t2.peek.type")) return TY_UNK;
  switch (GET_OPCODE(i)) {
    case OP_GETUPVAL:  /* (of the region's closure: not when inlined) */
      lua_assert(g->off == 0);
      return tagtype(clLvalue(s2v(ci->func.p))->upvals[GETARG_B(i)]->v.p);
    case OP_GETI: setivalue(&k, GETARG_C(i)); break;
    case OP_GETFIELD: k = g->p->k[GETARG_C(i)]; break;
    default: k = *s2v(base + GETARG_C(i));
  }
  if (!ttistable(b) || tagisempty(luaH_get(hvalue(b), &k, &v))) return TY_UNK;
  return tagtype(&v);
}

/* a type guard failed (all registers are in their slots; what was inlined
   has no frame yet): when it keeps failing, make a version for what it saw */
void *luaJ_h_trdeopt (lua_State *L, CallInfo *ci, TRGuard *g) {
  JitT2Ref *r = g->r;
  int ty;
  r->ndeopt++;
  if (g->n == 0) g->n0 = r->nentry;
  if (g->tried || ++g->n < luaJ_threshold(L) * (uint32_t)(r->nver * r->nver) ||
      g->n * 32 < r->nentry ||
      r->state != T2S_ON || (r->size >= T2_MAXCODE &&
                             !luaJ_mutated("t2.ver.cap"))) return NULL;
  g->tried = 1;
  ty = (g->hoist && !luaJ_mutated("t2.fb.nohoist")) ? FB_NOHOIST - 1 + g->hoist :
       g->off >= 0 ? loadtype(ci, g) :
       tagtype(g->fslot < g->nr ? s2v(ci->func.p + 1 + g->fslot)
               : clLvalue(s2v(ci->func.p))->upvals[g->fslot - g->nr]->v.p);
  if (trdebug())
    fprintf(stderr, "[jit] tier2: guard at pc %d slot %d hoist %d fails\n",
            g->pc + 1, g->slot, g->hoist);
  g->to = luaJ_tr_compile(L, ci, r, g, ty ? ty : TY_ANY);
  return g->to;
}

void luaJ_tr_free (struct JitState *js, JitT2Ref *r) {
  while (r->ver != NULL) {
    TRVer *v = r->ver;
    r->ver = v->next;
    freever(js, v);
  }
}

void luaJ_tr_freeproto (JitT2Proto *tp) {
  if (tp->rexec != NULL) {
    unsigned long long n = 0;
    int pc;
    for (pc = 0; pc < tp->p->sizecode; pc++) n += tp->rexec[pc];
    fprintf(stderr, "[jit] tier2: %llu instructions run in regions\n", n);
    free(tp->rexec);
  }
}

/* }====================================================== */

#endif
