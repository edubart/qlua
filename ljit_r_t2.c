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
**    disagreement at a merge on a live slot or any unsupported operand
**    type rejects the region for good.
** 3. Every (slot, type) pair used by a register instruction gets one
**    machine register for the whole region, or, beyond the registers,
**    lives typed in its own slot (t2spill: see ismem).  The code is: entry guards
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
#include "ltm.h"
#include "lvm.h"

#include "ljit_emit.h"
#include "ljit_stencils.h"
#include "ljit_t2.h"


LUAJ_HELPER void *luaJ_h_t2enter (lua_State *L, CallInfo *ci, JitT2Ref *r)
                                  LUAJ_COLD;
LUAJ_HELPER void luaJ_h_t2deopt (lua_State *L, CallInfo *ci, JitT2Ref *r,
                                 int reason);

static void freedeps (JitT2Ref *r);

/* test builds (T2DBG): the region running on this thread, or NULL
   (property LUAOUT, see 'luaout'); every entry back into this file from
   Lua code, a GC step or another region checks that it is NULL.  The
   stencils t2_dbgin/t2_dbgout and their helper exist in every build;
   only test builds emit them */
#if defined(LUAI_ASSERT)
#define T2DBG	1
#else
#define T2DBG	0
#endif
LUAJ_HELPER void luaJ_h_t2dbg (lua_State *L, JitT2Ref *r, int on);
static __thread const JitT2Ref *t2running;
void luaJ_h_t2dbg (lua_State *L, JitT2Ref *r, int on) {
  (void)L;
  if (on) {  /* entering: no region may be running (nor left by an error) */
    if (t2running != NULL) {
      fprintf(stderr, "[jit] tier2: region entered while another runs\n");
      abort();
    }
    t2running = r;
  }
  else {
    if (t2running != r) {
      fprintf(stderr, "[jit] tier2: region left that was not running\n");
      abort();
    }
    t2running = NULL;
  }
}
#define t2notrunning(what)  \
  { if (T2DBG && t2running != NULL) {  \
      fprintf(stderr, "[jit] tier2: %s while a region runs\n", what);  \
      abort(); } }

#define T2_MAXBODY	512	/* longest loop body considered */
#define T2_NFREG	7	/* allocatable float registers (F7: scratch) */
#define T2_NIREG	5	/* allocatable integer registers */
#define T2_SCRATCH	7
#define T2_MEM		(-2)	/* ireg/freg: the pair lives typed in its slot */

/* slot types */
#define TY_UNK		0	/* in memory (any value) */
#define TY_INT		1
#define TY_FLT		2

#define isnumty(t)	((t) == TY_INT || (t) == TY_FLT)

/* R2.used: bits 1 << TY_INT, 1 << TY_FLT (pairs in registers), and: */
#define USED_TYPECHK	0x10	/* code depends on the slot's type */

/* R2.pin: bits 1 << TY_INT, 1 << TY_FLT (FORLOOP control: always in a
   register), and: */
#define PIN_KEY		0x10	/* integer array key: register preferred */


/* process-wide statistics */
static struct {
  unsigned long ncand, ncompiled, nrejected, nentry, ndeopt[T2D_N];
  unsigned long ninlcomp, ninlent;  /* regions with an inlined body: compiled,
                                       entries (t2inl) */
  char lastreject[64];
} t2stats;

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

/* a call a region may contain (decided on the callee when compiled):
   one argument and one result, for a builtin (t2bi) */
static int callshape (lua_State *L, Instruction i) {
#if !defined(JIT_ABL_NOT2BI)
  if (GETARG_B(i) == 2 && GETARG_C(i) == 2 && !luaJ_isoff(L, JIT_OFF(T2BI)))
    return 1;
#endif
#if !defined(JIT_ABL_NOT2INL)
  /* fixed arguments, 0, 1 or 2 results (2: rejected by 'purebody', so
     that its mutation point has a candidate) */
  if (GETARG_B(i) >= 1 && GETARG_C(i) >= 1 && GETARG_C(i) <= 3 &&
      !luaJ_isoff(L, JIT_OFF(T2INL)))
    return 1;
#endif
  (void)L; (void)i;
  return 0;
}

static int precheck (const JitCtx *J, int h, int e) {
  const Proto *p = J->p;
  int pc;
  if (h < 0 || h > e || e - h >= T2_MAXBODY) return 0;
  for (pc = h; pc < e; pc++) {
    Instruction i = p->code[pc];
    OpCode op = GET_OPCODE(i);
    if (op == OP_CALL && callshape(J->L, i)) continue;
    if (!supported(op) && op != OP_CLOSE)  /* (dead CLOSEs after breaks) */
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
  t2notrunning("a function compiled");
  if (luaJ_isoff(J->L, JIT_OFF(T2))) return NULL;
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
      r->owner = tp;
      r->state = T2S_NEW;
      /* (the back-edge keeps its tier-1 stencil; ljit.c sends its TARGET
         holes to a t2_probe item) */
      t2stats.ncand++;
    }
  }
  return tp;
}


uint64_t luaJ_t2_ref (void *t2, int pc) {
  JitT2Proto *tp = (JitT2Proto *)t2;
  int i;
  if (tp != NULL)
    for (i = 0; i < tp->n; i++)
      if (tp->r[i].end == pc)
        return (uint64_t)(uintptr_t)&tp->r[i];
  lua_assert(0);
  return 0;
}


void luaJ_t2_free (struct JitState *js, void *t2) {
  JitT2Proto *tp = (JitT2Proto *)t2;
  int i, k;
  t2notrunning("a function's regions freed");
  if (tp == NULL) return;
  for (i = 0; i < tp->n; i++) {
    JitT2Ref *r = &tp->r[i];
    t2stats.nentry += r->nentry;
    if (r->deps != NULL) t2stats.ninlent += r->nentry;
    if (luaJ_loopsf != NULL && tp->loopid > 0) {
      int d;
      fprintf(luaJ_loopsf, "T %d %d %d %d %u %u %u %u %u %s %d", tp->loopid,
              r->head, r->end, r->state, r->nentry, r->ndeopt[0],
              r->ndeopt[1], r->ndeopt[2], r->ndeopt[3],
              r->why ? r->why : "-", r->why ? r->whypc : -1);
      fprintf(luaJ_loopsf, " R:%d:%d", r->nint, r->nflt);
      for (d = 0; d < 4 && r->dn[d]; d++)
        fprintf(luaJ_loopsf, " %u:%u:%u", r->dpc[d] >> 4, r->dpc[d] & 15,
                r->dn[d]);
      fputc('\n', luaJ_loopsf);
    }
    for (k = 0; k < T2D_N; k++) t2stats.ndeopt[k] += r->ndeopt[k];
    freedeps(r);
    if (r->code) luaJ_codefree(js, r->code, r->codesize);
  }
  free(tp);
}


void luaJ_t2_printstats (void) {
  fprintf(stderr, "[jit] tier2: candidates %lu, compiled %lu, rejected %lu"
          " (last: %s); entries %lu; deopts: miss %lu, arith %lu, "
          "table %lu, type %lu; inlined: compiled %lu, entries %lu\n",
          t2stats.ncand,
          t2stats.ncompiled,
          t2stats.nrejected, t2stats.lastreject[0] ? t2stats.lastreject : "-",
          t2stats.nentry, t2stats.ndeopt[T2D_MISS], t2stats.ndeopt[T2D_ARITH],
          t2stats.ndeopt[T2D_TABLE], t2stats.ndeopt[T2D_TYPE],
          t2stats.ninlcomp, t2stats.ninlent);
}

/* }====================================================== */


/*
** {======================================================
** Region compiler
** =======================================================
*/

/* code references */
enum { K_NEXT, K_PC, K_EXIT, K_ABS };

typedef struct Ref { int kind; int v; const void *abs; } Ref;

typedef struct T2Item {
  int st;
  Ref cont, target, x0;
  uint32_t ra, rb, a;
  int kc;              /* pool index or -1 */
  uint64_t pc0, pc1;
  uint32_t off, size;
  uint32_t coff;       /* offset of the stencil's cold part */
} T2Item;

/* exit kinds */
enum { EX_GENERIC, EX_INTERP, EX_DEOPT, EX_BACK };

typedef struct Exit {
  int tpc, kind, reason, noflush;
  int item;             /* first item of the stub */
  unsigned char *state; /* [ns] */
} Exit;

/* how the callee of a call is loaded (resolved statically through the
   instructions on the straight line before the call) */
#define CL_UPV		1	/* GETUPVAL idx: guarded at entry */
#define CL_SLOT		2	/* MOVE from slot idx, never written in the body:
				   guarded at entry */
#define CL_CALL		3	/* anything else: guarded at the call */

typedef struct Callee { int how, idx; const TValue *v; } Callee;

/* an inlined call (t2inl) */
typedef struct Inl {
  int call;             /* the CALL: caller pc (decision), then stream pc */
  int ra, b, nres;      /* function slot, B (1 + arguments), results */
  int len;              /* callee instructions spliced (through its RETURN) */
  const Proto *P;
  LClosure *cl;         /* the closure seen at compile time (speculation) */
  Callee c;
  int first, last;      /* its body in the stream */
  int lastx;            /* last body pc that may exit, or -1 */
} Inl;

#define T2_MAXINL	8	/* inlined calls per region */
#define T2_INLSIZE	30	/* longest inlined callee */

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
  StkId base;           /* the live frame (compile time only) */
  LClosure *cl;
  unsigned char *used;  /* [ns]: bit TY_INT/TY_FLT used as register,
                           USED_TYPECHK */
  signed char *ireg, *freg;  /* [ns] register of (slot, INT/FLT), -1 (not
                                used) or T2_MEM (kept typed in its slot) */
  unsigned *wt;         /* [2 * ns] weights of the (slot, INT/FLT) pairs */
  unsigned char *pin;   /* [ns] PIN_* bits */
  int iscr, fscr;       /* spill scratch registers (I4, F6), or -1 */
  int idst, fdst;       /* destination scratch (iscr/fscr; mutation point) */
  int emit, mark;
  /* emission */
  T2Item *items; int nitems, maxitems;
  int *pcitem;          /* [nb + 1] */
  Exit *exits; int nexits, maxexits;
  uint64_t *pool; int npool, maxpool;
  const char *why;      /* rejection reason */
  int nomem;            /* 'newexit' failed: some exit reference is bad */
  int conflict;         /* a live slot has two types at a merge */
  int curpc;            /* pc being lowered (LUA_JIT_LOOPS) */
  /* calls (t2bi) */
  int *pred;            /* [nb]: the only predecessor of pc, or -1 (several,
                           or the head) */
  struct { int how, idx, isproto; const void *v; } hg[8];  /* hoisted callee
                                                            guards */
  int nhg;
  unsigned char upchk[(MAXARG_B + 8) / 8];  /* upvalues of the running
                           closure that the region reads: alias guards at
                           the entry (t2_upvok) */
  unsigned room;        /* entry check t2_room: bytes of stack above base
                           a real call would need (0: no call) */
  /* the instruction stream (t2inl): the body with inlined callees spliced
     after their CALLs; pcs h..e index it ('stream pcs'), and are the
     caller's pcs up to the first inlined call */
  Instruction *vcode;   /* [nb] (R->code) */
  const Proto **vp;     /* [nb] the Proto of each instruction (constants) */
  int *vorig;           /* [nb] caller pc; for a callee instruction, the pc
                           of its CALL (where its exits restart) */
  signed char *vinl;    /* [nb] inlined body (index in inl) or -1 */
  signed char *vcall;   /* [nb] inlined CALL (index in inl) or -1 */
  int D;                /* stream length - caller body length */
  Inl inl[T2_MAXINL];
  int ninl;
  int inlx;             /* an exit after its body's 'lastx' (see 'deopt') */
  unsigned roomi;       /* t2_roomi: as 'room', for the inlined callees */
  /* property LUAOUT (see 'luaout'): some code of the region may run Lua
     code, a metamethod, a finalizer or a GC step */
  const char *luaout;   /* why (the first lowering that set it), or NULL */
  int inexit;           /* emitting exit stubs (out of the region) */
  unsigned char stsafe[(JIT_NSTENCILS + 7) / 8];  /* stencils 'stidx' built
                                                     from a LUAOUT-free family */
} R2;

#define fail(R,msg)	((R)->why = (msg), 0)
#define S(R,pc)		((R)->st + (size_t)((pc) - (R)->h) * (size_t)(R)->ns)
#define inbody(R,pc)	((pc) >= (R)->h && (pc) <= (R)->e)
#define LIVE(R,pc)	((R)->live + (size_t)((pc) - (R)->h) * (size_t)(R)->ns)

/* the inlined body a stream pc belongs to, or -1 (caller code) */
static int vinl (R2 *R, int pc) {
  return inbody(R, pc) ? R->vinl[pc - R->h] : -1;
}

/* the Proto of the instruction at stream pc 'pc' */
#define VP(R,pc)	((R)->vp[(pc) - (R)->h])

/* the caller pc of stream pc 'v' (out of the body: shifted by the
   inlined instructions; an inlined callee's instruction: its CALL) */
static int callerpc (R2 *R, int v) {
  if (v < R->h) return v;
  if (v > R->e) return v - R->D;
  return R->vorig[v - R->h];
}

/* upvalue 'idx' of the closure running the instruction at 'pc' (compile
   time: the caller's, or the inlined callee's closure seen at compile
   time) */
static const TValue *upvalv (R2 *R, int pc, int idx) {
  int k = vinl(R, pc);
  LClosure *cl = (k >= 0) ? R->inl[k].cl : R->cl;
  return cl->upvals[idx]->v.p;
}

/* slot 's' of the live frame, or NULL when it is beyond the stack (an
   inlined callee's frame may extend past the caller's) */
static const TValue *frameval (R2 *R, int s) {
  if (R->base + s >= R->L->stack_last.p) return NULL;
  return s2v(R->base + s);
}


/*
** {======================================================
** Property LUAOUT: "no Lua code runs inside a region"
**
** Inside a region (from its entry to an exit stub) no Lua code, no
** metamethod, no finalizer and no GC step may run: the hoisted callee
** guards (CL_UPV, CL_SLOT: checked once at the entry), the alias rule
** of inlining ('upslot' and 'slotwritten' look only at the region's own
** instructions) and inlining itself (a body whose inputs nothing in the
** region changes) are sound only then.  The property is EXPLICIT: every
** item of the region's entry and body is a stencil whose family is
** listed below as running no such code ('stidx' families, and the
** JIT_ST_* ones in 'luaoutsafe'); any other stencil sets LUAOUT, as does
** a lowering that calls 'luaout' itself; with LUAOUT set, a region with
** an inlined call or a hoisted callee guard is REJECTED ('compileregion').
** Exit stubs run after the region (their write-backs, 'exit', 't2_deopt'
** and JMP leave it): they are not checked.
**
** Every stencil and helper a region can reach today, and why it runs no
** Lua code, metamethod, finalizer or GC step (ljit_s_t2.c):
**   t2_count, t2_poll (trap read; with hooks it EXITS: the hook runs
**     after the region), t2_jmp, t2_forloop_*, t2_fforloop_*:
**     counters and control flow;
**   t2_chki/chkf, t2_ldi/ldf (tag guards, X0), t2_sti/stf, t2_lmi/lmf,
**     t2_spi/spf (register <-> slot moves), t2_movemem (setobjs2s);
**   t2_iop_*, t2_fop_*, t2_imov/fmov/ineg/fneg/fcvt, t2_idivchk (X0 for
**     divisors 0, -1), t2_icmp_*, t2_fcmp_*, t2_test/ntest (l_isfalse:
**     a tag test), t2_ffloor (X0 when no integer), t2_iabs, t2_fabs,
**     t2_fsqrt: register arithmetic (the math builtins are not called);
**   t2_ageti/agetf/agetm: array-part reads; a missing key, an empty
**     slot (where __index would run) or a non-table EXITS;
**   t2_aseti/asetf/asetm/asetmk: array-part stores; an empty slot of a
**     table whose metatable may have __newindex EXITS (checknoTM only
**     reads the flags); asetm/asetmk call luaC_barrierback_ (lgc.c),
**     which only re-grays the table: no allocation, no step, no
**     finalizer;
**   t2_upm/upi/upf, t2_upm_c/upi_c/upf_c: upvalue reads (a tag guard);
**   t2_upvok/upvok_c/upvat_c: upvalue alias guards (pointer compares);
**   t2_chkfn/chkupfn/chkproto/chkupproto, t2_room/roomi: identity and
**     stack/CallInfo room checks (X0).
** Helpers: none is called inside a region (t2_deopt's luaJ_h_t2deopt
** runs in an exit stub: counting, 'growdeopt' reads the table only).
** Tier-1 code (an exit's target) is out of the region.  No stencil of a
** region allocates, so no GC step (luaC_checkGC) and no finalizer can
** run, and none raises an error.
**
** Test builds (LUAI_ASSERT) also check it at run time: the region entry
** sets a thread-local mark that every exit stub clears (t2_dbgin and
** t2_dbgout, luaJ_h_t2dbg), and every way back into this file's code that
** Lua code or a GC step would take (a region entry or compilation,
** luaJ_h_t2deopt, a Proto or a region being freed) asserts it is clear.
** =======================================================
*/

/* set LUAOUT: the region may run Lua code (see above) */
static void luaout (R2 *R, const char *why) {
  if (R->luaout == NULL) R->luaout = why;
}

/* stencil families (formats of 'stidx') that run no Lua code */
static const char *const luaoutfree[] = {
  "t2_agetf_%d_%s", "t2_ageti_%d_%s", "t2_agetm_%s", "t2_asetf_%d_%s",
  "t2_aseti_%d_%s", "t2_asetmk_%s", "t2_asetm_%s", "t2_%ccmp_%s%s_%s_%s",
  "t2_fabs_%d", "t2_fcvt_%d_%d", "t2_ffloor_%d_%d", "t2_fforloop_%d",
  "t2_fmov_%d_%d", "t2_fmov_%d_k", "t2_fneg_%d", "t2_fop_%s_%d_%d",
  "t2_fop_%s_%d_k", "t2_forloop_%d_%d", "t2_fsqrt_%d", "t2_iabs_%d",
  "t2_idivchk_%d", "t2_imov_%d_%d", "t2_imov_%d_k", "t2_ineg_%d",
  "t2_iop_%s_%d_%d", "t2_iop_%s_%d_k", "t2_iop_%s_%d_m", "t2_ldf_%d",
  "t2_ldi_%d", "t2_lmf_%d", "t2_lmi_%d", "t2_spf_%d", "t2_spi_%d",
  "t2_stf_%d", "t2_sti_%d", "t2_upf_c_%d", "t2_upf_%d", "t2_upi_c_%d",
  "t2_upi_%d"
};

/* JIT_ST_* stencils (not built by 'stidx') that run no Lua code */
static int luaoutsafe (int st) {
  return st == JIT_ST_t2_count || st == JIT_ST_t2_chki ||
         st == JIT_ST_t2_chkf || st == JIT_ST_t2_chkfn ||
         st == JIT_ST_t2_chkupfn || st == JIT_ST_t2_chkproto ||
         st == JIT_ST_t2_chkupproto || st == JIT_ST_t2_room ||
         st == JIT_ST_t2_roomi || st == JIT_ST_t2_movemem ||
         st == JIT_ST_t2_jmp || st == JIT_ST_t2_test ||
         st == JIT_ST_t2_ntest || st == JIT_ST_t2_poll ||
         st == JIT_ST_t2_upm || st == JIT_ST_t2_upm_c ||
         st == JIT_ST_t2_upvok || st == JIT_ST_t2_upvok_c ||
         st == JIT_ST_t2_upvat_c ||
         st == JIT_ST_t2_dbgin;  /* (test builds: a thread-local store) */
}

static int stidx_ (R2 *R, const char *fmt, ...)
                   __attribute__((format(printf, 2, 3)));
static int stidx_ (R2 *R, const char *fmt, ...) {
  char buf[64];
  va_list ap;
  int st;
  size_t k;
  va_start(ap, fmt);
  vsnprintf(buf, sizeof(buf), fmt, ap);
  va_end(ap);
  st = luaJ_findstencil(buf);
  if (st >= 0 && st < JIT_NSTENCILS)
    for (k = 0; k < sizeof(luaoutfree) / sizeof(luaoutfree[0]); k++)
      if (strcmp(fmt, luaoutfree[k]) == 0) {
        R->stsafe[st >> 3] |= (unsigned char)(1u << (st & 7));
        break;
      }
  return st;
}
#define stidx(...)	stidx_(R, __VA_ARGS__)

/* }====================================================== */


static Ref ref (int kind, int v) { Ref r; r.kind = kind; r.v = v; r.abs = NULL; return r; }


static int newitem (R2 *R, int st) {
  T2Item *it;
  if (st < 0) { R->why = "missing stencil"; return -1; }
  if (!R->inexit && !luaoutsafe(st) &&
      !(st < JIT_NSTENCILS && (R->stsafe[st >> 3] & (1u << (st & 7)))))
    luaout(R, "a stencil that may run Lua code");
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
  tpc = callerpc(R, tpc);  /* exits go to caller pcs */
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
** successor's in-state; in emission mode, return the reference for the
** edge.  A slot whose type differs between the paths that meet is kept
** in memory when it is dead there (overwritten before any read or exit:
** its stale memory is never observed); when it is live the region is
** rejected.
*/
static void merge (R2 *R, int tpc, const unsigned char *s) {
  unsigned char *d;
  int k, changed = 0;
  if (!inbody(R, tpc) || R->emit || R->mark) return;
  d = S(R, tpc);
  if (!R->vis[tpc - R->h]) {
    memcpy(d, s, (size_t)R->ns);
    R->vis[tpc - R->h] = 2;  /* visited, needs (re)processing */
    return;
  }
  for (k = 0; k < R->ns; k++) {
    if (d[k] != s[k]) {
      if (LIVE(R, tpc)[k]) R->conflict = 1;
      if (d[k] != TY_UNK) { d[k] = TY_UNK; changed = 1; }
    }
  }
  if (changed) R->vis[tpc - R->h] = 2;
}

static Ref edge (R2 *R, int tpc, int isback) {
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
  if (inbody(R, tpc)) return ref(K_PC, tpc);
  return ref(K_EXIT, newexit(R, tpc, EX_GENERIC, 0, R->cur, 0));
}

static int inlret (R2 *R, int k);

/* a fall-through edge (the next emitted item is the code of 'tpc'),
   unless it needs a stub */
static int fallthru (R2 *R, int tpc) {
  Ref r;
  int k = vinl(R, R->curpc);
  if (k >= 0 && vinl(R, tpc) != k && !inlret(R, k)) return 0;
  r = edge(R, tpc, 0);
  if (R->emit && r.kind == K_EXIT) {
    int it = newitem(R, JIT_ST_t2_jmp);
    if (it < 0) return 0;
    R->items[it].target = r;
  }
  return 1;
}

/* deopt exit before the current instruction (state 'in') */
static Ref deopt (R2 *R, int pc, int reason, const unsigned char *in) {
  int k;
  if (!R->emit) return ref(K_NEXT, 0);
  k = vinl(R, pc);
  if (k >= 0) {
    /* inside an inlined body (t2inl): restart at the CALL, which tier 1
       then makes for real.  The slots of the call (function, arguments)
       are the body's inputs, unchanged by it: written back from their
       registers.  The callee's other slots keep their memory, which is
       what stock has there before the call: 'inlcall' stored the
       caller's registers for them at the CALL, and the body writes no
       memory there before its last exit ('memdefok') */
    unsigned char st[256];
    int s;
    /* 'lastx' (flatten, from lv_deopts) must cover every exit: the rules
       that keep the callee's slots exact for a restart stop there.  An
       exit it missed rejects the region (a safety net: never seen) */
    if (pc > R->inl[k].lastx) R->inlx = 1;
    memcpy(st, in, (size_t)R->ns);
    for (s = R->inl[k].ra + R->inl[k].b; s < R->ns; s++) st[s] = TY_UNK;
    return ref(K_EXIT, newexit(R, pc, EX_DEOPT, reason, st, 0));
  }
  return ref(K_EXIT, newexit(R, pc, EX_DEOPT, reason, in, 0));
}

/* a body instruction writes slot 'slot' in memory now: refused before
   the body's last exit for a callee slot (see 'deopt') */
static int memdefok (R2 *R, int slot) {
  int k = vinl(R, R->curpc);
  if (!R->emit || k < 0) return 1;
  if (slot >= R->inl[k].ra + R->inl[k].b && R->curpc < R->inl[k].lastx)
    return fail(R, "inlined memory def");
  return 1;
}


/*
** Speculation for loads: the type of the value an upvalue holds now, or
** of the elements of the table a GETTABLE/GETI will index (found through
** the last writer of its slot before 'pc' in the body, or the frame).
*/
static int tagtype (lu_byte tag) {
  return tag == LUA_VNUMINT ? TY_INT : tag == LUA_VNUMFLT ? TY_FLT : TY_UNK;
}

static int specup (R2 *R, int pc, int up) {
  return tagtype(ttypetag(upvalv(R, pc, up)));
}

/* (speculation only, so upstream's A-mode bit is enough here: the typed
   loads it chooses are guarded; a CALL below 'tslot' does not end the
   search, so an inlined body's table parameter is typed from the frame) */
static int spectable (R2 *R, int pc, int tslot) {
  const TValue *t = NULL;
  Table *h;
  int q, t0, t1;
  for (q = pc - 1; q >= R->h && t == NULL; q--) {
    Instruction i = R->code[q];
    if (testAMode(GET_OPCODE(i)) && GETARG_A(i) == tslot) {
      if (GET_OPCODE(i) != OP_GETUPVAL) return TY_UNK;
      t = upvalv(R, q, GETARG_B(i));
    }
  }
  if (t == NULL) t = frameval(R, tslot);
  if (t == NULL || !ttistable(t)) return TY_UNK;
  h = hvalue(t);
  if (h->asize == 0) return TY_UNK;
  t0 = tagtype(*getArrTag(h, 0));
  t1 = tagtype(*getArrTag(h, h->asize / 2));
  return (t0 == t1) ? t0 : TY_UNK;
}


/* operands */
typedef struct Opnd {
  int isk;            /* constant */
  int ty;             /* TY_INT / TY_FLT */
  int slot;
  lua_Integer i; lua_Number n;
} Opnd;

/* the register of the pair (slot, ty) */
static int t2_reg (R2 *R, int slot, int ty) {
  return ty == TY_INT ? R->ireg[slot] : R->freg[slot];
}

static int opreg (R2 *R, Opnd *o, int slot) {
  o->isk = 0; o->slot = slot;
  o->ty = R->cur[slot];
  if (!isnumty(o->ty)) return fail(R, "non-numeric operand");
  if (R->mark) {
    R->used[slot] |= (unsigned char)(1 << o->ty);
    R->wt[2 * slot + o->ty - 1] += 2;  /* a use of a slot-homed pair: a load */
  }
  return 1;
}

static int opk (R2 *R, Opnd *o, const TValue *k) {
  o->isk = 1; o->slot = -1;
  if (ttisinteger(k)) { o->ty = TY_INT; o->i = ivalue(k); o->n = cast_num(o->i); }
  else if (ttisfloat(k)) { o->ty = TY_FLT; o->n = fltvalue(k); }
  else return fail(R, "non-numeric constant");
  return 1;
}

static int opimm (Opnd *o, lua_Integer v) {
  o->isk = 1; o->slot = -1;
  o->ty = TY_INT; o->i = v; o->n = cast_num(v);
  return 1;
}

static void def (R2 *R, int slot, int ty) {
  R->cur[slot] = (unsigned char)ty;
  if (R->mark && isnumty(ty)) {
    R->used[slot] |= (unsigned char)(1 << ty);
    R->wt[2 * slot + ty - 1] += 3;  /* a def: computed in a scratch, stored */
  }
}

static int rI (R2 *R, int slot) { return R->ireg[slot]; }
static int rF (R2 *R, int slot) { return R->freg[slot]; }


/*
** Slot-homed pairs (switch t2spill).  A (slot, ty) pair with no register
** (T2_MEM) lives in its own Lua slot, typed: the slot holds the pair's
** exact value AND tag at every pc where the slot has type 'ty'.  The
** entry checks the tag once (t2_chki/t2_chkf); every def computes into
** the destination scratch (I4 / F6, taken out of allocation only in
** regions that spill that class) and stores value and tag (t2_spi_<d> /
** t2_spf_<d>); exits write nothing for it; uses load the payload without
** a tag check (t2_lmi_<d> / t2_lmf_<d>) into the operand's own target or
** into a scratch (I4, F6 or F7), or read it as a memory operand (I4 op=
** slot: t2_iop_<op>_4_m; compares t2_icmp_<c>_4_m, t2_fcmp_<c>_6_m).
*/
static int ismem (R2 *R, const Opnd *o) {
  return !o->isk && t2_reg(R, o->slot, o->ty) == T2_MEM;
}

/* emit 'register d of class ty = payload of slot' (typed: no check) */
static int ldslot (R2 *R, int ty, int d, int slot) {
  int it = newitem(R, ty == TY_INT ? stidx("t2_lmi_%d", d)
                                   : stidx("t2_lmf_%d", d));
  if (it < 0) return 0;
  R->items[it].ra = (uint32_t)slot * sizeof(StackValue);
  return 1;
}

/* the register an instruction computes the pair (slot, ty) into */
static int dreg (R2 *R, int slot, int ty) {
  int r = t2_reg(R, slot, ty);
  if (r != T2_MEM) return r;
  return ty == TY_INT ? R->idst : R->fdst;
}

/* after computing (slot, ty) into dreg: a slot-homed pair stores value
   and tag at once */
static int stdef (R2 *R, int slot, int ty) {
  int it;
  if (!R->emit || t2_reg(R, slot, ty) != T2_MEM) return 1;
  if (!memdefok(R, slot)) return 0;
  it = newitem(R, ty == TY_INT ? stidx("t2_spi_%d", R->idst)
                               : stidx("t2_spf_%d", R->fdst));
  if (it < 0) return 0;
  R->items[it].ra = (uint32_t)slot * sizeof(StackValue);
  return 1;
}

/* the integer register holding operand 'o' (a slot-homed one is loaded
   into the integer scratch) or -1 on failure */
static int iopnd (R2 *R, const Opnd *o) {
  if (!ismem(R, o)) return rI(R, o->slot);
  return ldslot(R, TY_INT, R->iscr, o->slot) ? R->iscr : -1;
}


/* emit 'Fd = src' for any operand */
static int floadf (R2 *R, int d, const Opnd *o) {
  int it;
  if (o->isk) {
    it = newitem(R, stidx("t2_fmov_%d_k", d));
    if (it < 0) return 0;
    R->items[it].kc = poolf(R, o->n);
  }
  else if (o->ty == TY_FLT) {
    if (ismem(R, o)) return ldslot(R, TY_FLT, d, o->slot);
    if (rF(R, o->slot) == d) return 1;
    it = newitem(R, stidx("t2_fmov_%d_%d", d, rF(R, o->slot)));
  }
  else {
    int s = iopnd(R, o);
    if (s < 0) return 0;
    it = newitem(R, stidx("t2_fcvt_%d_%d", d, s));
  }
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
  if (o->ty == TY_INT) {  /* convert into the scratch register */
    int s = iopnd(R, o);
    if (s < 0 || newitem(R, stidx("t2_fcvt_%d_%d", T2_SCRATCH, s)) < 0)
      return 0;
    return newitem(R, stidx("t2_fop_%s_%d_%d", op, d, T2_SCRATCH)) >= 0;
  }
  if (ismem(R, o))  /* load into the scratch register */
    return ldslot(R, TY_FLT, T2_SCRATCH, o->slot) &&
           newitem(R, stidx("t2_fop_%s_%d_%d", op, d, T2_SCRATCH)) >= 0;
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
  if (ismem(R, o)) return ldslot(R, TY_INT, d, o->slot);
  if (rI(R, o->slot) == d) return 1;
  return newitem(R, stidx("t2_imov_%d_%d", d, rI(R, o->slot))) >= 0;
}

/* emit 'slot = src' for a pair (slot, src->ty) */
static int t2_setslot (R2 *R, int slot, const Opnd *o) {
  int d;
  if (!R->emit) return 1;
  d = dreg(R, slot, o->ty);
  if (o->ty == TY_INT) return iload(R, d, o) && stdef(R, slot, TY_INT);
  return floadf(R, d, o) && stdef(R, slot, TY_FLT);
}

/* emit 'slot = -src' */
static int t2_unm (R2 *R, int slot, const Opnd *o) {
  int d;
  if (!R->emit) return 1;
  d = dreg(R, slot, o->ty);
  if (o->ty == TY_INT)
    return iload(R, d, o) && newitem(R, stidx("t2_ineg_%d", d)) >= 0 &&
           stdef(R, slot, TY_INT);
  return floadf(R, d, o) && newitem(R, stidx("t2_fneg_%d", d)) >= 0 &&
         stdef(R, slot, TY_FLT);
}

/* emit 'Id = Id op src' */
static int iop (R2 *R, const char *op, int d, const Opnd *o) {
  int it;
  if (o->isk) {
    it = newitem(R, stidx("t2_iop_%s_%d_k", op, d));
    if (it >= 0) R->items[it].kc = pooli(R, o->i);
    return it >= 0;
  }
  if (ismem(R, o)) {
    if (d == R->iscr) {  /* the scratch is the destination: memory operand */
      it = newitem(R, stidx("t2_iop_%s_%d_m", op, d));
      if (it >= 0) R->items[it].ra = (uint32_t)o->slot * sizeof(StackValue);
      return it >= 0;
    }
    return ldslot(R, TY_INT, R->iscr, o->slot) &&
           newitem(R, stidx("t2_iop_%s_%d_%d", op, d, R->iscr)) >= 0;
  }
  return newitem(R, stidx("t2_iop_%s_%d_%d", op, d, rI(R, o->slot))) >= 0;
}


/* binary arithmetic: R[a] = b op c */
static int arith (R2 *R, int pc, OpCode op, int a, Opnd *b, Opnd *c,
                  const unsigned char *in) {
  const char *name;
  char rname[8];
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
      int s = iopnd(R, c), it;
      if (s < 0) return 0;
      it = newitem(R, stidx("t2_idivchk_%d", s));
      if (it < 0) return 0;
      R->items[it].x0 = deopt(R, pc, T2D_ARITH, in);
    }
  }
  def(R, a, rt);
  if (!R->emit) return 1;
  d = dreg(R, a, rt);
  snprintf(rname, sizeof(rname), "r%s", name);  /* d = b op d */
  if (rt == TY_INT) {
    if (!b->isk && rI(R, b->slot) == d) { /* d op= c */ }
    else if (!c->isk && rI(R, c->slot) == d) {
      if (!comm) return iop(R, rname, d, b) && stdef(R, a, rt);
      { Opnd *t = b; b = c; c = t; }
    }
    else if (!iload(R, d, b)) return 0;
    return iop(R, name, d, c) && stdef(R, a, rt);
  }
  if (!b->isk && b->ty == TY_FLT && rF(R, b->slot) == d)
    return fop(R, name, d, c) && stdef(R, a, rt);
  if (!c->isk && c->ty == TY_FLT && rF(R, c->slot) == d) {
    /* a commutative op may swap only when 'b' cannot be a NaN: with two
       NaNs x86 returns the first operand's (sign, payload), as stock */
    if (comm && (b->isk || b->ty == TY_INT))
      return fop(R, name, d, b) && stdef(R, a, rt);
    return fop(R, rname, d, b) && stdef(R, a, rt);
  }
  return floadf(R, d, b) && fop(R, name, d, c) && stdef(R, a, rt);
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
  {  /* slot-homed operands: x (or the only one) into the scratch, a
        second one as a memory operand */
    int ty = isflt ? TY_FLT : TY_INT, sc = isflt ? R->fscr : R->iscr;
    int xm = ismem(R, x), ym = ismem(R, y);
    if (xm || ym) {
      if (!ldslot(R, ty, sc, xm ? x->slot : y->slot)) return 0;
    }
    if (x->isk) strcpy(ax, "k");
    else if (xm) snprintf(ax, sizeof(ax), "%d", sc);
    else snprintf(ax, sizeof(ax), "%d", isflt ? rF(R, x->slot) : rI(R, x->slot));
    if (y->isk) strcpy(ay, "k");
    else if (ym && xm) strcpy(ay, "m");
    else if (ym) snprintf(ay, sizeof(ay), "%d", sc);
    else snprintf(ay, sizeof(ay), "%d", isflt ? rF(R, y->slot) : rI(R, y->slot));
  }
  /* TARGET = pc+2 (falls through after the tail is stripped) */
  it = newitem(R, stidx("t2_%ccmp_%s%s_%s_%s", isflt ? 'f' : 'i',
                        k ? "n" : "", cond, ax, ay));
  if (it < 0) return 0;
  R->items[it].target = rn;
  R->items[it].cont = rj;
  if (!x->isk && !y->isk && ismem(R, x) && ismem(R, y))
    R->items[it].ra = (uint32_t)y->slot * sizeof(StackValue);
  if (x->isk || y->isk) {
    const Opnd *o = x->isk ? x : y;
    R->items[it].kc = isflt ? poolf(R, o->n) : pooli(R, o->i);
  }
  return 1;
}


/*
** {======================================================
** Calls (switch t2bi)
** =======================================================
*/

LUAI_FUNC int luaJ_math_abs (lua_State *L);
LUAI_FUNC int luaJ_math_floor (lua_State *L);
LUAI_FUNC int luaJ_math_sqrt (lua_State *L);

static int lv_succ (R2 *R, int pc, int *t);
static void lv_usedef (R2 *R, int pc, unsigned char *u);

/*
** {======================================================
** Register writes and operands of the opcodes regions and inlined bodies
** may contain, DECLARED here rather than inferred from upstream's opmode
** bits: the alias rule ('slotwritten'), callee resolution ('callee'),
** the parameter-write check and the renumbering of inlined bodies
** ('purebody', 'renum') read only this table.  An opcode with no entry
** writes every register (and an inlined body with it is rejected).  The
** table is checked once against upstream's testAMode bits ('opwok'):
** when they disagree, inlining and the hoisted guards are off (and test
** builds assert).
** =======================================================
*/

#define OW_UNDECL	0	/* no entry: may write anything */
#define OW_NONE		1	/* writes no register */
#define OW_A		2	/* writes R[A] only */
#define OW_ABOVE	3	/* writes R[A] and any register above it */

/* register operands besides A (always a register): B, C, and C only when
   k is 0 (a register; else a constant) */
#define OR_B		1
#define OR_C		2
#define OR_CK		4

typedef struct OpW { unsigned char w, regs; } OpW;

static const OpW opw[NUM_OPCODES] = {
  [OP_MOVE] = {OW_A, OR_B}, [OP_LOADI] = {OW_A, 0}, [OP_LOADF] = {OW_A, 0},
  [OP_LOADK] = {OW_A, 0}, [OP_GETUPVAL] = {OW_A, 0},
  [OP_ADD] = {OW_A, OR_B|OR_C}, [OP_SUB] = {OW_A, OR_B|OR_C},
  [OP_MUL] = {OW_A, OR_B|OR_C}, [OP_DIV] = {OW_A, OR_B|OR_C},
  [OP_MOD] = {OW_A, OR_B|OR_C}, [OP_IDIV] = {OW_A, OR_B|OR_C},
  [OP_BAND] = {OW_A, OR_B|OR_C}, [OP_BOR] = {OW_A, OR_B|OR_C},
  [OP_BXOR] = {OW_A, OR_B|OR_C}, [OP_SHL] = {OW_A, OR_B|OR_C},
  [OP_SHR] = {OW_A, OR_B|OR_C},
  [OP_ADDK] = {OW_A, OR_B}, [OP_SUBK] = {OW_A, OR_B}, [OP_MULK] = {OW_A, OR_B},
  [OP_DIVK] = {OW_A, OR_B}, [OP_MODK] = {OW_A, OR_B},
  [OP_IDIVK] = {OW_A, OR_B}, [OP_BANDK] = {OW_A, OR_B},
  [OP_BORK] = {OW_A, OR_B}, [OP_BXORK] = {OW_A, OR_B},
  [OP_ADDI] = {OW_A, OR_B}, [OP_SHLI] = {OW_A, OR_B},
  [OP_SHRI] = {OW_A, OR_B}, [OP_UNM] = {OW_A, OR_B},
  [OP_GETTABLE] = {OW_A, OR_B|OR_C}, [OP_GETI] = {OW_A, OR_B},
  [OP_SETTABLE] = {OW_NONE, OR_B|OR_CK}, [OP_SETI] = {OW_NONE, OR_CK},
  /* (MMBIN*: the metamethod's result goes to the A of the arithmetic
     before it, declared there) */
  [OP_MMBIN] = {OW_NONE, OR_B}, [OP_MMBINI] = {OW_NONE, 0},
  [OP_MMBINK] = {OW_NONE, 0},
  [OP_LT] = {OW_NONE, OR_B}, [OP_LE] = {OW_NONE, OR_B},
  [OP_EQ] = {OW_NONE, OR_B}, [OP_EQK] = {OW_NONE, 0},
  [OP_LTI] = {OW_NONE, 0}, [OP_LEI] = {OW_NONE, 0}, [OP_GTI] = {OW_NONE, 0},
  [OP_GEI] = {OW_NONE, 0}, [OP_EQI] = {OW_NONE, 0}, [OP_TEST] = {OW_NONE, 0},
  [OP_JMP] = {OW_NONE, 0}, [OP_CLOSE] = {OW_NONE, 0},
  [OP_CALL] = {OW_ABOVE, 0}, [OP_FORLOOP] = {OW_ABOVE, 0},
};

/* does the table agree with upstream's opmodes (testAMode: the opcode
   writes R[A])?  Checked once */
static int opwok (void) {
  static int ok = -1;
  if (ok < 0) {
    int op, good = 1;
    for (op = 0; op < NUM_OPCODES; op++) {
      int w = opw[op].w;
      if (w == OW_UNDECL) continue;
      if ((w == OW_A || w == OW_ABOVE) != (testAMode(op) != 0))
        good = 0;  /* (no mutation point: with today's table, equivalent) */
    }
    lua_assert(good);
    ok = good;
  }
  return ok;
}

/* does the instruction write register 's'?  (undeclared: yes) */
static int writes (Instruction i, int s) {
  int a = GETARG_A(i);
  switch (opw[GET_OPCODE(i)].w) {
    case OW_NONE: return 0;
    case OW_A: return s == a;
    case OW_ABOVE: return s >= a;
    default: return 1;
  }
}

/* }====================================================== */


/* is slot 's' written anywhere in the body?  (a call writes its own slot
   and everything above it) */
static int slotwritten (R2 *R, int s) {
  int pc;
  if (!opwok()) return 1;
  for (pc = R->h; pc <= R->e; pc++)
    if (writes(R->code[pc], s)) return 1;
  return 0;
}

/* the callee of the CALL at 'pc' (slot 'ra'): found through the writer of
   'ra' on the straight line before the call (every path to the call runs
   it, and nothing writes 'ra' in between) */
static int callee (R2 *R, int pc, int ra, Callee *c) {
  int q = pc;
  for (;;) {
    Instruction i;
    q = R->pred[q - R->h];
    if (q < 0 || !opwok()) return fail(R, "callee load");
    i = R->code[q];
    if (writes(i, ra)) break;  /* (a call clobbers its frame: rejected
                                  below, as any writer but these two) */
  }
  if (vinl(R, q) >= 0) return fail(R, "callee load");  /* (t2inl: loaded
                                                     inside an inlined body) */
  {
    Instruction i = R->code[q];
    if (GET_OPCODE(i) == OP_GETUPVAL) {
      c->how = CL_UPV; c->idx = GETARG_B(i);
      c->v = R->cl->upvals[c->idx]->v.p;
    }
    else if (GET_OPCODE(i) == OP_MOVE) {
      c->idx = GETARG_B(i);
      c->how = (slotwritten(R, c->idx) && !luaJ_mutated("t2.bi.hoist"))
               ? CL_CALL : CL_SLOT;
      c->v = s2v(R->base + c->idx);
    }
    else return fail(R, "callee load");
  }
  return 1;
}

/* the callee guard: hoisted to the region entry (recorded by the mark
   pass, emitted by emitregion) or at the call */
static int calleeguard (R2 *R, int pc, int ra, const Callee *c,
                        const void *v, int isproto,
                        const unsigned char *in) {
  if (c->how != CL_CALL) {
    if (R->mark) {
      int k;
      for (k = 0; k < R->nhg; k++)
        if (R->hg[k].how == c->how && R->hg[k].idx == c->idx) {
          if (R->hg[k].v != v || R->hg[k].isproto != isproto)
            return fail(R, "callee guards");
          return 1;
        }
      if (R->nhg >= (int)(sizeof(R->hg) / sizeof(R->hg[0])))
        return fail(R, "callee guards");
      R->hg[R->nhg].how = c->how; R->hg[R->nhg].idx = c->idx;
      R->hg[R->nhg].v = v; R->hg[R->nhg].isproto = isproto;
      R->nhg++;
    }
    return 1;
  }
  if (R->cur[ra] != TY_UNK) return fail(R, "callee type");
  if (R->emit && !(isproto ? luaJ_mutated("t2.inl.proto")
                            : luaJ_mutated("t2.bi.ident.call"))) {
    int it = newitem(R, isproto ? JIT_ST_t2_chkproto : JIT_ST_t2_chkfn);
    if (it < 0) return 0;
    R->items[it].ra = (uint32_t)ra * sizeof(StackValue);
    R->items[it].pc0 = (uint64_t)(uintptr_t)v;
    R->items[it].x0 = deopt(R, pc, T2D_TYPE, in);
  }
  return 1;
}

/*
** Upvalue alias guards.  The region keeps slots of the running frame in
** registers, and its stack copy is stale; an upvalue read in the region
** must not point at one.  Lua's nesting would ensure it (a closure's
** upvalues point into its parent's frames, below the running one), but
** lua_upvaluejoin (the debug API) can re-target an open upvalue at any
** live local, so the static rules (the hoisted callee guards, the
** caller's own upvalue reads, 'upslot' for inlined bodies) are checked
** at run time: the running closure's upvalues at the entry (nothing in
** a region re-targets an upvalue or replaces the running closure:
** LUAOUT), an inlined callee's at its CALL, after its Proto guard (a
** restart there makes the real call).
*/
static int upaliasentry (R2 *R, int missx) {
  int u, it;
  if (luaJ_mutated("t2.upv.alias")) return 1;
  for (u = 0; u <= MAXARG_B; u++) {
    if (!(R->upchk[u / 8] & (1u << (u % 8)))) continue;
    it = newitem(R, JIT_ST_t2_upvok);
    if (it < 0) return 0;
    R->items[it].a = (uint32_t)u;
    R->items[it].x0 = ref(K_EXIT, missx);
  }
  return 1;
}

static int upslot (R2 *R, const Proto *P, int u);

/* the inlined callee's upvalues (in slot n->ra, the call's state 'in') */
static int upaliascall (R2 *R, int pc, const Inl *n,
                        const unsigned char *in) {
  unsigned char done[(MAXARG_B + 8) / 8];
  int k;
  if (!R->emit || luaJ_mutated("t2.inl.upv.alias")) return 1;
  memset(done, 0, sizeof(done));
  for (k = 0; k < n->len; k++) {
    Instruction ci = n->P->code[k];
    int u, s, it;
    if (GET_OPCODE(ci) != OP_GETUPVAL) continue;
    u = GETARG_B(ci);
    if (done[u / 8] & (1u << (u % 8))) continue;
    done[u / 8] |= (unsigned char)(1u << (u % 8));
    s = upslot(R, n->P, u);  /* (the slot it may point at, or none) */
    if (s >= 0 && s < n->ra) {
      if (luaJ_mutated("t2.inl.upv.at")) continue;
      it = newitem(R, JIT_ST_t2_upvat_c);
      if (it < 0) return 0;
      R->items[it].ra = (uint32_t)s * sizeof(StackValue);
    }
    else {
      it = newitem(R, JIT_ST_t2_upvok_c);
      if (it < 0) return 0;
    }
    R->items[it].rb = (uint32_t)n->ra * sizeof(StackValue);
    R->items[it].a = (uint32_t)u;
    R->items[it].x0 = deopt(R, pc, T2D_TYPE, in);
  }
  return 1;
}

/* entry part: hoisted callee guards and the stack/CallInfo check */
static int callentry (R2 *R, int missx) {
  int k, it;
  if (!upaliasentry(R, missx)) return 0;
  for (k = 0; k < R->nhg; k++) {
    int up = (R->hg[k].how == CL_UPV);
    if (R->hg[k].isproto ? luaJ_mutated("t2.inl.proto") :
        up ? luaJ_mutated("t2.bi.ident.up") : luaJ_mutated("t2.bi.ident.slot"))
      continue;
    if (R->hg[k].isproto)
      it = newitem(R, up ? JIT_ST_t2_chkupproto : JIT_ST_t2_chkproto);
    else
      it = newitem(R, up ? JIT_ST_t2_chkupfn : JIT_ST_t2_chkfn);
    if (it < 0) return 0;
    if (up) R->items[it].a = (uint32_t)R->hg[k].idx;
    else R->items[it].ra = (uint32_t)R->hg[k].idx * sizeof(StackValue);
    R->items[it].pc0 = (uint64_t)(uintptr_t)R->hg[k].v;
    R->items[it].x0 = ref(K_EXIT, missx);
  }
  if (R->room > 0) {
    it = newitem(R, JIT_ST_t2_room);
    if (it < 0) return 0;
    R->items[it].a = R->room;
    R->items[it].x0 = ref(K_EXIT, missx);
  }
  if (R->roomi > 0) {
    it = newitem(R, JIT_ST_t2_roomi);
    if (it < 0) return 0;
    R->items[it].a = R->roomi;
    R->items[it].x0 = ref(K_EXIT, missx);
  }
  return 1;
}

/* the C function that a real call would run needs 'top' + LUA_MINSTACK
   slots ('checkstackGCp' in precallC) */
static void needroom (R2 *R, int top, int n) {
  unsigned b = (unsigned)(top + n) * (unsigned)sizeof(StackValue);
  if (b > R->room) R->room = b;
}

enum { BI_FLOOR, BI_SQRT, BI_ABS };

/*
** R[ra] = math.floor/sqrt/abs(R[ra+1]) (B = 2, C = 2): the result in a
** register; what the C function pushes (its result, at ra+2 = L->top of
** the call) is stored there as value and tag, as the real call leaves it
** in that dead slot (floor of an integer pushes nothing).  floor of a
** float with no integer result deopts before the call.
*/
static int builtin (R2 *R, int pc, int ra, int bi, const unsigned char *in) {
  Opnd b;
  int rt, push, d, it;
  if (!opreg(R, &b, ra + 1)) return 0;
  switch (bi) {
    case BI_FLOOR: rt = TY_INT; push = (b.ty == TY_FLT); break;
    case BI_SQRT: rt = TY_FLT; push = 1; break;
    default: rt = b.ty; push = 1; break;
  }
  needroom(R, ra + 2, LUA_MINSTACK);
  def(R, ra, rt);
  /* the push slot: written in memory only, so its state stays TY_UNK
     (see pushslots) */
  if (push && ra + 2 < R->ns) R->cur[ra + 2] = TY_UNK;
  if (!R->emit) return 1;
  d = dreg(R, ra, rt);
  if (bi == BI_FLOOR && b.ty == TY_INT) {
    if (!iload(R, d, &b)) return 0;
  }
  else if (bi == BI_FLOOR) {
    int s = ismem(R, &b) ? T2_SCRATCH : rF(R, b.slot);
    if (s == T2_SCRATCH && !ldslot(R, TY_FLT, s, b.slot)) return 0;
    it = newitem(R, stidx("t2_ffloor_%d_%d", d, s));
    if (it < 0) return 0;
    R->items[it].x0 = deopt(R, pc, T2D_ARITH, in);
  }
  else if (rt == TY_INT) {  /* abs of an integer */
    if (!iload(R, d, &b) || newitem(R, stidx("t2_iabs_%d", d)) < 0) return 0;
  }
  else {
    if (!floadf(R, d, &b) ||
        newitem(R, bi == BI_SQRT ? stidx("t2_fsqrt_%d", d)
                                 : stidx("t2_fabs_%d", d)) < 0)
      return 0;
  }
  if (!stdef(R, ra, rt)) return 0;
  if (push && !luaJ_mutated("t2.bi.push")) {  /* the C function's push */
    it = newitem(R, rt == TY_INT ? stidx("t2_spi_%d", d)
                                 : stidx("t2_spf_%d", d));
    if (it < 0) return 0;
    R->items[it].ra = (uint32_t)(ra + 2) * sizeof(StackValue);
  }
  return 1;
}

/*
** An inlined call (t2inl): the guard that the callee is a closure of the
** inlined Proto, the room the real call would need, and the body follows
** in the stream.  When the body can exit (restarting at this CALL), the
** caller's registers of the slots the callee may write are stored first,
** so that those slots hold, at any restart, what stock has there before
** the call (see 'deopt').
*/
static int inlcall (R2 *R, int pc, const Inl *n, const unsigned char *in) {
  int s;
  unsigned b;
  if (R->cur[n->ra] != TY_UNK) return fail(R, "callee type");
  if (!calleeguard(R, pc, n->ra, &n->c, (const void *)n->P, 1, in) ||
      !upaliascall(R, pc, n, in))
    return 0;
  /* luaD_precall: no stack growth when stack_last - top > fsize, with
     top = ra + B; a CallInfo to reuse (both invariant in a region) */
  b = (unsigned)(n->ra + n->b + n->P->maxstacksize) *
      (unsigned)sizeof(StackValue);
  if (b > R->roomi) R->roomi = b;
  if (R->emit && n->lastx >= 0 && !luaJ_mutated("t2.inl.restart")) {
    for (s = n->ra + n->b; s < R->ns; s++) {
      int it;
      if (in[s] == TY_INT && R->ireg[s] >= 0)
        it = newitem(R, stidx("t2_sti_%d", R->ireg[s]));
      else if (in[s] == TY_FLT && R->freg[s] >= 0)
        it = newitem(R, stidx("t2_stf_%d", R->freg[s]));
      else continue;
      if (it < 0) return 0;
      R->items[it].ra = (uint32_t)s * sizeof(StackValue);
    }
  }
  return fallthru(R, pc + 1);
}

/*
** The end of an inlined body (the edge back to the caller): the callee's
** temporaries (above its arguments) are stored as the real call leaves
** them in its dead frame, and are in memory from then on (TY_UNK), so
** that the loop head does not depend on their types (stock also writes
** some of those slots between calls: 'luaV_finishset' anchors a table at
** the caller's top).
*/
static int inlret (R2 *R, int k) {
  const Inl *n = &R->inl[k];
  int s, top = n->ra + 1 + n->P->maxstacksize;
  for (s = n->ra + n->b; s < top && s < R->ns; s++) {
    if (R->emit && !luaJ_mutated("t2.inl.ret")) {
      int it;
      if (R->cur[s] == TY_INT && R->ireg[s] >= 0)
        it = newitem(R, stidx("t2_sti_%d", R->ireg[s]));
      else if (R->cur[s] == TY_FLT && R->freg[s] >= 0)
        it = newitem(R, stidx("t2_stf_%d", R->freg[s]));
      else it = -2;  /* (in memory already) */
      if (it == -1) return 0;
      if (it >= 0) R->items[it].ra = (uint32_t)s * sizeof(StackValue);
    }
    R->cur[s] = TY_UNK;
  }
  return 1;
}

static int t2call (R2 *R, int pc, const unsigned char *in) {
  Instruction i = R->code[pc];
  int ra = GETARG_A(i);
  Callee c;
  if (R->vcall[pc - R->h] >= 0)
    return inlcall(R, pc, &R->inl[(int)R->vcall[pc - R->h]], in);
  if (!callee(R, pc, ra, &c)) return 0;
  if (GETARG_B(i) == 2 && GETARG_C(i) == 2 && ttislcf(c.v)) {
    lua_CFunction f = fvalue(c.v);
    int bi = (f == luaJ_math_floor) ? BI_FLOOR : (f == luaJ_math_sqrt) ?
             BI_SQRT : (f == luaJ_math_abs) ? BI_ABS : -1;
    if (bi >= 0) {
      if (!calleeguard(R, pc, ra, &c, (const void *)f, 0, in) ||
          !builtin(R, pc, ra, bi, in))
        return 0;
      return fallthru(R, pc + 1);
    }
  }
  return fail(R, "callee");
}

/*
** The slot above a builtin call's argument (R[A+2], where the C function
** pushes its result) is in memory (TY_UNK) from the region entry on, so
** that the paths with and without the push agree, when no other body
** instruction reads or writes it: then nothing depends on its type.
*/
static void pushslots (R2 *R, unsigned char *entry) {
  unsigned char u[256];
  int pc, s;
  memset(u, 0, (size_t)R->ns);
  for (pc = R->h; pc <= R->e; pc++) lv_usedef(R, pc, u);
  for (pc = R->h; pc <= R->e; pc++) {
    Instruction i = R->code[pc];
    s = GETARG_A(i) + 2;
    if (GET_OPCODE(i) == OP_CALL && R->vcall[pc - R->h] < 0 && s < R->ns &&
        !u[s])
      entry[s] = TY_UNK;
  }
}

/* the predecessor of every body pc when it has only one (for 'callee') */
static void preds (R2 *R) {
  int pc, j, n, t[2];
  for (pc = 0; pc < R->nb; pc++) R->pred[pc] = -2;  /* none yet */
  R->pred[0] = -1;  /* the head: entry and back-edges */
  for (pc = R->h; pc <= R->e; pc++) {
    OpCode op = GET_OPCODE(R->code[pc]);
    if (op == OP_MMBIN || op == OP_MMBINI || op == OP_MMBINK)
      continue;  /* never run: the arithmetic before it skips it */
    n = lv_succ(R, pc, t);
    for (j = 0; j < n; j++)
      if (inbody(R, t[j])) {
        int *p = &R->pred[t[j] - R->h];
        *p = (*p == -2) ? pc : -1;
      }
  }
  for (pc = 0; pc < R->nb; pc++)
    if (R->pred[pc] == -2) R->pred[pc] = -1;
}

/* }====================================================== */


/*
** Lower the instruction at 'pc' with in-state R->cur (changed to the
** out-state); merge/emit its edges.  Returns 0 to reject the region.
*/
static int lower (R2 *R, int pc) {
  const Proto *p = VP(R, pc);
  Instruction i = R->code[pc];
  OpCode op = GET_OPCODE(i);
  int a = GETARG_A(i);
  unsigned char in[256];
  Opnd b, c;
  R->curpc = pc;
  memcpy(in, R->cur, (size_t)R->ns);
  switch (op) {
    case OP_MOVE: {
      int bs = GETARG_B(i);
      int t = R->cur[bs];
      if (t == TY_UNK) {  /* memory to memory */
        def(R, a, TY_UNK);
        if (R->emit) {
          int it;
          if (!memdefok(R, a)) return 0;
          it = newitem(R, JIT_ST_t2_movemem);
          if (it < 0) return 0;
          R->items[it].ra = (uint32_t)a * sizeof(StackValue);
          R->items[it].rb = (uint32_t)bs * sizeof(StackValue);
        }
        if (!fallthru(R, pc + 1)) return 0;
        return 1;
      }
      if (!opreg(R, &b, bs)) return 0;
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
      char ks[12];
      if (R->cur[bs] != TY_UNK) return fail(R, "indexing a cached value");
      if (op == OP_GETI) opimm(&c, GETARG_C(i));
      else if (!opreg(R, &c, GETARG_C(i))) return 0;
      if (c.ty != TY_INT) return fail(R, "float key");
      if (R->mark && !c.isk) R->pin[c.slot] |= PIN_KEY;
      def(R, a, spec);
      if (R->emit) {
        int it;
        if (c.isk) strcpy(ks, "k");
        else {
          int s = iopnd(R, &c);
          if (s < 0) return 0;
          snprintf(ks, sizeof(ks), "%d", s);
        }
        if (spec == TY_INT)
          it = newitem(R, stidx("t2_ageti_%d_%s", dreg(R, a, TY_INT), ks));
        else if (spec == TY_FLT)
          it = newitem(R, stidx("t2_agetf_%d_%s", dreg(R, a, TY_FLT), ks));
        else {
          if (!memdefok(R, a)) return 0;
          it = newitem(R, stidx("t2_agetm_%s", ks));
        }
        if (it < 0) return 0;
        R->items[it].ra = (uint32_t)a * sizeof(StackValue);
        R->items[it].rb = (uint32_t)bs * sizeof(StackValue);
        if (c.isk) R->items[it].kc = pooli(R, c.i);
        R->items[it].x0 = deopt(R, pc, T2D_TABLE, in);
        if (isnumty(spec) && !stdef(R, a, spec)) return 0;
      }
      if (!fallthru(R, pc + 1)) return 0;
      return 1;
    }
    case OP_SETTABLE: case OP_SETI: {
      int cs = GETARG_C(i);
      char ks[12];
      int vt;
      if (R->cur[a] != TY_UNK) return fail(R, "indexing a cached value");
      if (op == OP_SETI) opimm(&b, GETARG_B(i));
      else if (!opreg(R, &b, GETARG_B(i))) return 0;
      if (b.ty != TY_INT) return fail(R, "float key");
      if (R->mark && !b.isk) R->pin[b.slot] |= PIN_KEY;
      if (GETARG_k(i)) vt = -1;  /* constant */
      else {
        vt = R->cur[cs];
        if (isnumty(vt) && !opreg(R, &c, cs)) return 0;
      }
      if (R->emit) {
        int it;
        if (b.isk) strcpy(ks, "k");
        else {
          int s = iopnd(R, &b);
          if (s < 0) return 0;
          snprintf(ks, sizeof(ks), "%d", s);
        }
        /* a slot-homed value is exact in its slot: stored as any value */
        if (isnumty(vt) && t2_reg(R, cs, vt) == T2_MEM) vt = TY_UNK;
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
      int spec = specup(R, pc, GETARG_B(i));
      int k = vinl(R, pc);
      def(R, a, spec);
      if (R->mark && k < 0)  /* (its alias guard: 'upaliasentry') */
        R->upchk[GETARG_B(i) / 8] |= (unsigned char)(1u << (GETARG_B(i) % 8));
      if (R->emit) {
        int it;
        if (k >= 0) {  /* t2inl: through the callee's closure, in its slot */
          if (spec == TY_INT) it = newitem(R, stidx("t2_upi_c_%d", dreg(R, a, TY_INT)));
          else if (spec == TY_FLT) it = newitem(R, stidx("t2_upf_c_%d", dreg(R, a, TY_FLT)));
          else it = memdefok(R, a) ? newitem(R, JIT_ST_t2_upm_c) : -1;
          if (it >= 0)
            R->items[it].rb = (uint32_t)R->inl[k].ra * sizeof(StackValue);
        }
        else if (spec == TY_INT) it = newitem(R, stidx("t2_upi_%d", dreg(R, a, TY_INT)));
        else if (spec == TY_FLT) it = newitem(R, stidx("t2_upf_%d", dreg(R, a, TY_FLT)));
        else it = newitem(R, JIT_ST_t2_upm);
        if (it < 0) return 0;
        R->items[it].ra = (uint32_t)a * sizeof(StackValue);
        R->items[it].a = (uint32_t)GETARG_B(i);  /* (B hole: see below) */
        /* only the typed reads exit (t2_upm/upm_c have no X0; 'lv_deopts'
           agrees, and so must 'lastx': see 'deopt') */
        if (isnumty(spec)) R->items[it].x0 = deopt(R, pc, T2D_TYPE, in);
        if (isnumty(spec) && !stdef(R, a, spec)) return 0;
      }
      if (!fallthru(R, pc + 1)) return 0;
      return 1;
    }
    case OP_FORLOOP: {
      Ref rb, rx;
      int t = R->cur[a];
      if (pc != R->e) return fail(R, "inner FORLOOP");
      if (t == TY_INT && R->cur[a + 1] == TY_INT && R->cur[a + 2] == TY_INT) {
        if (R->mark) {
          R->used[a] |= 1 << TY_INT;
          R->used[a + 2] |= 1 << TY_INT;
          R->pin[a] |= 1 << TY_INT;
          R->pin[a + 2] |= 1 << TY_INT;
          /* the stencil reads the step from its slot as an integer: no
             Lua code writes it, but debug.setlocal can (between entries),
             and OP_FORLOOP tests its type on every iteration */
          if (!luaJ_mutated("t2.for.chk")) R->used[a + 1] |= USED_TYPECHK;
        }
        else if (R->emit && (rI(R, a) < 0 || rI(R, a + 2) < 0))
          return fail(R, "for-loop control in memory");
      }
      else if (t == TY_FLT && R->cur[a + 1] == TY_FLT &&
               R->cur[a + 2] == TY_FLT) {
        if (R->mark) {
          R->used[a + 2] |= 1 << TY_FLT;
          R->pin[a + 2] |= 1 << TY_FLT;
          /* the step decides the loop's kind, as above (the limit is
             read as a float unchecked, as floatforloop does) */
          if (!luaJ_mutated("t2.ffor.chk")) R->used[a + 1] |= USED_TYPECHK;
        }
        else if (R->emit && rF(R, a + 2) < 0)
          return fail(R, "for-loop control in memory");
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
    case OP_CALL:
      return t2call(R, pc, in);
    default:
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
  switch (GET_OPCODE(i)) {
    case OP_GETTABLE: case OP_GETI: case OP_SETTABLE: case OP_SETI:
    case OP_MOD: case OP_IDIV: case OP_CLOSE: case OP_MMBIN:
    case OP_MMBINI: case OP_MMBINK: case OP_CALL:
      return 1;
    case OP_GETUPVAL: return specup(R, pc, GETARG_B(i)) != TY_UNK;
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
    case OP_GETUPVAL:  /* (in an inlined body: reads the callee's slot) */
      if (vinl(R, pc) >= 0) u[R->inl[(int)R->vinl[pc - R->h]].ra] |= 1;
      u[a] |= 2; break;
    case OP_LOADI: case OP_LOADF: case OP_LOADK:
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
    case OP_FORLOOP:
      u[a] |= 1; u[a + 1] |= 1; u[a + 2] |= 1; break;
    case OP_CALL: {  /* (the C function's push above: neither) */
      int k;
      for (k = a; k < a + b && k < R->ns; k++) u[k] |= 1;
      if (R->vcall[pc - R->h] < 0)
        u[a] |= 2;  /* (inlined: the body's RETURN writes it) */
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
        for (k = 0; k < R->ns; k++)
          if (!L[k]) { L[k] = 1; changed = 1; }
        continue;
      }
      memset(out, 0, (size_t)R->ns);
      n = lv_succ(R, pc, t);
      for (j = 0; j < n; j++) {
        if (!inbody(R, t[j]) || t[j] <= pc)  /* exit or back-edge */
          memset(out, 1, (size_t)R->ns);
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
static int analyze (R2 *R, const unsigned char *entry) {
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
      if (R->conflict) return fail(R, "conflict");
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
    default: return NULL;
  }
}


/*
** LUA_JIT_T2LIST=file (debug): append each compiled region's item list
** (stencil content hash, kept size, holes, references as item indices),
** with no absolute address, so that two builds can be compared region by
** region: same lines = same machine code up to the arena's addresses.
*/
static void listregion (R2 *R) {
  static int checked = 0;
  static const char *fname = NULL;
  FILE *f;
  int it;
  if (!checked) { fname = getenv("LUA_JIT_T2LIST"); checked = 1; }
  if (fname == NULL || *fname == '\0' || (f = fopen(fname, "a")) == NULL)
    return;
  fprintf(f, "R %.80s:%d %d %d items %d pool %d\n",
          R->p->source ? getstr(R->p->source) : "?", R->p->linedefined,
          R->h, R->e, R->nitems, R->npool);
  for (it = 0; it < R->nitems; it++) {
    const T2Item *item = &R->items[it];
    const JitStencil *st = luaJ_stencil(R->L, item->st);
    uint32_t h = 2166136261u, k;
    for (k = 0; k < st->size + st->csize; k++)
      h = (h ^ st->code[k]) * 16777619u;
    fprintf(f, " %08x %u %u %u %u %d %d %d %d %d %d\n", h, item->size,
            item->ra, item->rb, item->a, item->kc, item->pc0 != 0,
            resolveitem(R, it, item->cont), resolveitem(R, it, item->target),
            resolveitem(R, it, item->x0), item->target.kind == K_ABS);
  }
  for (it = 0; it < R->npool; it++)
    fprintf(f, " k %llx\n", (unsigned long long)R->pool[it]);
  fclose(f);
}


/* write-back stores of the cached registers of 'state' */
static int flush (R2 *R, const unsigned char *state) {
  int s, it;
  for (s = 0; s < R->ns; s++) {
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


static int emitregion (R2 *R) {
  int pc, it, s, missx;
  size_t poolsize, codesize, total;
  unsigned char *blk, *code;
  R->emit = 1;
  R->pcitem = (int *)malloc(sizeof(int) * (size_t)(R->nb + 1));
  if (R->pcitem == NULL) return fail(R, "out of memory");
  if (T2DBG) {  /* test builds: the mark "a region is running" (luaout) */
    it = newitem(R, JIT_ST_t2_dbgin);
    if (it < 0) return 0;
    R->items[it].pc1 = (uint64_t)(uintptr_t)R->r;
  }
  /* entry: count, guards and loads */
  it = newitem(R, JIT_ST_t2_count);
  if (it < 0) return 0;
  R->items[it].pc1 = (uint64_t)(uintptr_t)&R->r->nentry;
  missx = newexit(R, R->h, EX_DEOPT, T2D_MISS, S(R, R->h), 1);
  if (missx < 0) return fail(R, "out of memory");
  if (!callentry(R, missx)) return 0;
  for (s = 0; s < R->ns; s++) {
    int t = S(R, R->h)[s];
    if (t == TY_INT && R->ireg[s] >= 0)
      it = newitem(R, stidx("t2_ldi_%d", R->ireg[s]));
    else if (t == TY_FLT && R->freg[s] >= 0)
      it = newitem(R, stidx("t2_ldf_%d", R->freg[s]));
    /* typed at the head, in no register, but the type decided code
       (OP_TEST): the type is still an assumption to check */
    else if (t != TY_UNK && t2_reg(R, s, t) == T2_MEM &&
             luaJ_mutated("t2.spill.chk"))
      continue;  /* (slot-homed live-in pair: its tag is checked here) */
    else if (t == TY_INT && (R->used[s] & (USED_TYPECHK | (1 << TY_INT))))
      it = newitem(R, JIT_ST_t2_chki);
    else if (t == TY_FLT && (R->used[s] & (USED_TYPECHK | (1 << TY_FLT))))
      it = newitem(R, JIT_ST_t2_chkf);
    else continue;
    if (it < 0) return 0;
    R->items[it].ra = (uint32_t)s * sizeof(StackValue);
    R->items[it].x0 = ref(K_EXIT, missx);
  }
  /* body */
  for (pc = R->h; pc <= R->e; pc++) {
    R->pcitem[pc - R->h] = R->nitems;
    if (!R->vis[pc - R->h]) continue;  /* unreachable (MMBIN, ...) */
    memcpy(R->cur, S(R, pc), (size_t)R->ns);
    if (!lower(R, pc)) return 0;
  }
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
  if (luaJ_mutated("t2.luaout.fake"))  /* (the property, as if set) */
    luaout(R, "t2.luaout.fake");
  /* exit stubs (the list may grow while emitting: none do) */
  R->inexit = 1;
  for (s = 0; s < R->nexits; s++) {
    Exit *x = &R->exits[s];
    if (x->kind == EX_BACK) continue;
    x->item = R->nitems;
    if (!x->noflush && !luaJ_mutated("t2.exit.flush") && !flush(R, x->state))
      return 0;
    if (T2DBG) {  /* (the region is left) */
      it = newitem(R, JIT_ST_t2_dbgout);
      if (it < 0) return 0;
      R->items[it].pc1 = (uint64_t)(uintptr_t)R->r;
    }
    if (x->kind == EX_INTERP) {
      it = newitem(R, JIT_ST_exit);
      if (it < 0) return 0;
      R->items[it].pc0 = (uint64_t)(uintptr_t)(R->p->code + x->tpc);
    }
    else {
      it = newitem(R, x->kind == EX_DEOPT ? JIT_ST_t2_deopt : JIT_ST_JMP);
      if (it < 0) return 0;
      R->items[it].pc1 = (uint64_t)(uintptr_t)R->r;
      /* (t2_deopt: the exit pc above the reason, for LUA_JIT_LOOPS) */
      R->items[it].a = (uint32_t)(x->kind == EX_DEOPT ?
                                  (x->tpc << 4 | x->reason) : x->reason);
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
        else switch (rel->id) {
          case JIT_HOLE_RA: hv = item->ra; break;
          case JIT_HOLE_RB: hv = item->rb; break;
          case JIT_HOLE_A: case JIT_HOLE_B: hv = item->a; break;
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
  if (!luaJ_codeseal(R->L, blk, total)) {
    R->why = "seal";
    return 0;  /* leaked on purpose: the JIT is off now */
  }
  R->r->code = blk;
  R->r->codesize = total;
  R->r->entry = code;
  listregion(R);
  luaJ_dumpregion(R->L, "t2", blk, total, R->p, R->h);
  return 1;
 bad:
  luaJ_codeseal(R->L, blk, total);
  luaJ_codefree(G(R->L)->jit, blk, total);
  return 0;
}


/* LUA_JIT_T2REGS=n (testing): at most n registers per class for pairs
   that may live in their slot (FORLOOP control pairs still get theirs) */
static int t2regs (void) {
  static int n = -1;
  if (n < 0) {
    const char *s = getenv("LUA_JIT_T2REGS");
    n = (s != NULL && *s >= '0' && *s <= '9') ? atoi(s) : 99;
  }
  return n;
}

/*
** Register assignment: every pair (slot, ty) used as a number gets its
** own register of its class, in slot order.  With more pairs than
** registers (or than LUA_JIT_T2REGS), the last register of the class
** becomes the spill scratch and the pairs with the highest priority get
** the others: FORLOOP control pairs always, then integer array keys, then
** by weight (2 per use, 3 per def: a read-only loop invariant costs the
** least in its slot), lower slot first; the rest live in their slots
** (T2_MEM).  Registers are still given in slot order.  Without t2spill, a
** loop with more pairs than registers is rejected.
*/
static int t2_regalloc (R2 *R, int ty) {
  int nreg = (ty == TY_INT) ? T2_NIREG : T2_NFREG;
  signed char *reg = (ty == TY_INT) ? R->ireg : R->freg;
  int s, k = 0, n = 0;
  for (s = 0; s < R->ns; s++) {
    if (ty == TY_INT) R->ireg[s] = R->freg[s] = -1;
    if (R->used[s] & (1 << ty)) n++;
  }
  if (n <= nreg && n <= t2regs()) {  /* everything in registers */
    for (s = 0; s < R->ns; s++)
      if (R->used[s] & (1 << ty)) reg[s] = (signed char)k++;
    return 1;
  }
#if defined(JIT_ABL_NOT2SPILL)
  return fail(R, "too many values");
#else
  {
  int nsel, nmust = 0;
  if (luaJ_isoff(R->L, JIT_OFF(T2SPILL))) return fail(R, "too many values");
  /* select: 1 = register, 0 = slot */
  for (s = 0; s < R->ns; s++)
    if ((R->used[s] & (1 << ty)) && (R->pin[s] & (1 << ty))) {
      reg[s] = 1; nmust++;
    }
  nsel = nreg - 1;
  if (nsel > t2regs()) nsel = t2regs();
  if (nsel < nmust) nsel = nmust;
  if (nsel > nreg - 1) return fail(R, "too many values");
  for (k = nmust; k < nsel; k++) {
    int best = -1;
    unsigned bw = 0;
    for (s = 0; s < R->ns; s++) {
      unsigned w;
      if (!(R->used[s] & (1 << ty)) || reg[s] == 1) continue;
      w = R->wt[2 * s + ty - 1] + 1;
      if (ty == TY_INT && (R->pin[s] & PIN_KEY)) w += 1u << 24;
      if (w > bw) { bw = w; best = s; }
    }
    if (best < 0) break;
    reg[best] = 1;
  }
  for (s = 0, k = 0; s < R->ns; s++) {
    if (!(R->used[s] & (1 << ty))) continue;
    reg[s] = (reg[s] == 1) ? (signed char)k++ : (signed char)T2_MEM;
  }
  if (ty == TY_INT) {
    R->iscr = T2_NIREG - 1;
    R->idst = luaJ_mutated("t2.spill.scratch") ? 0 : R->iscr;
  }
  else {
    R->fscr = T2_NFREG - 1;
    R->fdst = luaJ_mutated("t2.spill.scratch") ? 0 : R->fscr;
  }
  return 1;
  }
#endif
}


/*
** {======================================================
** Inlining of pure Lua callees (switch t2inl)
**
** A CALL whose callee resolves ('callee') to a Lua closure of a PURE
** Proto P is followed, in the instruction stream the region is compiled
** from, by P's body: its registers renumbered to the stock slots of the
** callee frame (base ra+1), its RETURN1 turned into a MOVE to ra.  The
** stream is analyzed, allocated and emitted like caller code; constants
** come from each instruction's own Proto, upvalues through the callee's
** closure (in slot ra).  Any exit inside the body restarts at the CALL
** (tier 1 makes the real call from scratch): sound because the body is
** pure, so the real call computes the same from the same inputs (slots
** ra..ra+B-1, which the body never writes, P's upvalues, which nothing
** in the region writes, and tables, which the body only reads), and its
** errors, hooks and tracebacks come from a real frame.  The slots stock
** leaves after a real call (result or closure in ra, the arguments, the
** callee's last temporaries) are the ones the body writes: every slot is
** written back at every exit.
** =======================================================
*/

/* opcodes an inlined body may contain (besides its RETURN): region
   opcodes with declared writes and operands ('opw') */
static int inlop (OpCode op) {
  return supported(op) && op != OP_JMP && !iscmpop(op) &&
         opw[op].w != OW_UNDECL;
}

/* renumber the registers of a callee instruction to the caller's frame
   (its register operands: 'opw') */
static Instruction renum (Instruction i, int base) {
  int regs = opw[GET_OPCODE(i)].regs;
  SETARG_A(i, GETARG_A(i) + base);
  if (regs & OR_B) SETARG_B(i, GETARG_B(i) + base);
  if ((regs & OR_C) || ((regs & OR_CK) && !GETARG_k(i)))
    SETARG_C(i, GETARG_C(i) + base);
  return i;
}

/*
** Is P pure for a call with 'nargs' arguments and 'nres' results: may its
** body run in place of the call and restart at the CALL on any exit?
** Returns the number of instructions to splice (through its first RETURN)
** or 0.  Each clause is a mutation point, except where the mutant is
** equivalent: a vararg Proto starts with VARARGPREP and a backward jump is
** a JMP, neither in 'inlop'; the size limit is not a soundness rule.
*/
static int purebody (const Proto *P, int nargs, int nres) {
  int k, p;
  if (!opwok()) return 0;
  if (P->numparams != nargs && !luaJ_mutated("t2.inl.pure.nparams"))
    return 0;  /* (missing parameters are nil, extra ones temporaries) */
  if (nres > 1 && !luaJ_mutated("t2.inl.pure.nres"))
    return 0;  /* (the other results are nil) */
  for (k = 0; k < P->sizecode && k < T2_INLSIZE; k++) {
    Instruction i = P->code[k];
    OpCode op = GET_OPCODE(i);
    if (op == OP_RETURN0 || op == OP_RETURN1) {
      if (op == OP_RETURN0 && nres > 0) return 0;  /* (a nil result) */
      return k + 1;
    }
    if (op == OP_SETTABLE || op == OP_SETI) {  /* stores: not pure */
      if (!luaJ_mutated("t2.inl.pure.set")) return 0;
    }
    else if (!inlop(op)) return 0;
    /* (an opcode with no declared writes is not in 'inlop': no mutation
       point, the mutant would be equivalent) */
    if (opw[op].w == OW_UNDECL) return 0;
    for (p = 0; p < P->numparams; p++)
      if (writes(i, p) && !luaJ_mutated("t2.inl.pure.param"))
        return 0;  /* writes a parameter: the restart would see it */
  }
  return 0;
}

/* is P nested, at any depth, in f?  (a complete walk of f's tree, whose
   depth the parser bounds: nested functions take C levels) */
static int nested (const Proto *f, const Proto *P) {
  int i;
  for (i = 0; i < f->sizep; i++)
    if (f->p[i] == P || nested(f->p[i], P)) return 1;
  return 0;
}

/*
** Can a closure of P read, through an upvalue, a local of the running
** activation (of the caller's Proto)?  A closure captures locals only of
** its parent's frame (OP_CLOSURE: 'instack' descriptors), and copies the
** rest from its parent's closure.  So: a direct child of the caller reads
** slot 'idx' of a caller frame for an 'instack' descriptor and nothing of
** it otherwise; a Proto not nested in the caller reads nothing of it; a
** deeper descendant may read anything (not followed: rejected).  Returns
** the slot, -1 (none) or MAXARG_A + 1 (any: above every ra, so rejected).
*/
static int upslot (R2 *R, const Proto *P, int u) {
  int i;
  for (i = 0; i < R->p->sizep; i++)
    if (R->p->p[i] == P)
      return P->upvalues[u].instack ? P->upvalues[u].idx : -1;
  return nested(R->p, P) ? MAXARG_A + 1 : -1;
}

/* may the CALL at caller pc 'pc' be inlined?  Fills 'n' */
static int inlinable (R2 *R, int pc, Inl *n) {
  Instruction i = R->code[pc];
  const char *why = R->why;
  const Proto *P;
  int k;
  n->ra = GETARG_A(i); n->b = GETARG_B(i); n->nres = GETARG_C(i) - 1;
  if (n->b < 1 || n->nres < 0) return 0;
  if (!callee(R, pc, n->ra, &n->c)) { R->why = why; return 0; }
  if (!ttisLclosure(n->c.v)) return 0;
  n->cl = clLvalue(n->c.v);
  n->P = P = n->cl->p;
  if (n->ra + 1 + P->maxstacksize > 255) return 0;
  n->len = purebody(P, n->b - 1, n->nres);
  if (n->len == 0) return 0;
  for (k = 0; k < n->len; k++) {  /* upvalues read: not region-written */
    Instruction ci = P->code[k];
    if (GET_OPCODE(ci) == OP_GETUPVAL) {
      int s = upslot(R, P, GETARG_B(ci));
      if (s >= 0 && (s >= n->ra || slotwritten(R, s)) &&
          !luaJ_mutated("t2.inl.upv"))
        return 0;
    }
  }
  /* its JIT data holds the list of the regions to kill when it is freed */
  if (luaJ_t2_depsof(R->L, (Proto *)P) == NULL) return 0;
  n->call = pc;
  return 1;
}

/* per-stream-pc arrays (code, Proto, caller pc, body, call) for 'nb' */
static int streamalloc (R2 *R, int nb) {
  free(R->vcode); free(R->vp); free(R->vorig); free(R->vinl); free(R->vcall);
  R->vcode = (Instruction *)malloc(sizeof(Instruction) * (size_t)nb);
  R->vp = (const Proto **)malloc(sizeof(Proto *) * (size_t)nb);
  R->vorig = (int *)malloc(sizeof(int) * (size_t)nb);
  R->vinl = (signed char *)malloc((size_t)nb);
  R->vcall = (signed char *)malloc((size_t)nb);
  return (R->vcode && R->vp && R->vorig && R->vinl && R->vcall);
}

static void vset (R2 *R, int v, Instruction i, const Proto *p, int orig,
                  int inl, int call) {
  R->vcode[v - R->h] = i; R->vp[v - R->h] = p; R->vorig[v - R->h] = orig;
  R->vinl[v - R->h] = (signed char)inl; R->vcall[v - R->h] = (signed char)call;
}

/*
** Build the stream: the caller's body, each inlined callee's body after
** its CALL; the caller's jumps re-encoded to the new positions (targets
** out of the body move by D, see 'callerpc').
*/
static int flatten (R2 *R) {
  int nb0 = R->nb, e0 = R->e, h = R->h, n = R->nb, pc, v, k;
  int *vpos;
  for (k = 0; k < R->ninl; k++) n += R->inl[k].len;
  if (!streamalloc(R, n)) return fail(R, "out of memory");
  vpos = (int *)malloc(sizeof(int) * (size_t)nb0);
  if (vpos == NULL) return fail(R, "out of memory");
  v = h;
  for (pc = h, k = 0; pc <= e0; pc++) {
    int call = (k < R->ninl && R->inl[k].call == pc) ? k : -1;
    vpos[pc - h] = v;
    vset(R, v++, R->p->code[pc], R->p, pc, -1, call);
    if (call >= 0) {
      Inl *in = &R->inl[k++];
      int j, base = in->ra + 1;
      in->call = v - 1;
      in->first = v;
      for (j = 0; j < in->len; j++) {
        Instruction i = in->P->code[j];
        OpCode op = GET_OPCODE(i);
        if (op == OP_RETURN1) {
          if (in->nres > 0)  /* the result moves to the function slot */
            vset(R, v++, CREATE_ABCk(OP_MOVE, in->ra, GETARG_A(i) + base,
                                     0, 0), in->P, pc, call, -1);
        }
        else if (op != OP_RETURN0)
          vset(R, v++, renum(i, base), in->P, pc, call, -1);
      }
      in->last = v - 1;
    }
  }
  R->nb = v - h;
  R->e = v - 1;
  R->D = R->nb - nb0;
  R->code = R->vcode - h;  /* (indexed by stream pc) */
  for (pc = h; pc <= e0; pc++) {  /* re-encode the caller's jumps */
    int vv = vpos[pc - h];
    Instruction *ip = &R->vcode[vv - h];
    OpCode op = GET_OPCODE(*ip);
    int t;
    if (op == OP_JMP) t = pc + 1 + GETARG_sJ(*ip);
    else if (op == OP_FORLOOP) t = pc + 1 - GETARG_Bx(*ip);
    else continue;
    t = (t < h) ? t : (t <= e0) ? vpos[t - h] : t + R->D;
    if (op == OP_JMP) SETARG_sJ(*ip, t - (vv + 1));
    else SETARG_Bx(*ip, (vv + 1) - t);
  }
  free(vpos);
  for (k = 0; k < R->ninl; k++) {  /* the last body pc that may exit */
    Inl *in = &R->inl[k];
    in->lastx = -1;
    for (v = in->first; v <= in->last; v++) {
      OpCode op = GET_OPCODE(R->code[v]);
      if (lv_deopts(R, v) &&  /* (MMBIN*: skipped by their arithmetic) */
          op != OP_MMBIN && op != OP_MMBINI && op != OP_MMBINK)
        in->lastx = v;
    }
  }
  return 1;
}

/* dependencies: a region dies when a Proto it inlined is freed */
typedef struct T2Dep {
  JitT2Ref *r;
  struct T2Dep *pnext, **pprev;  /* the Proto's list (pprev NULL: off it) */
  struct T2Dep *rnext;           /* the region's list */
} T2Dep;

static int adddeps (R2 *R) {
  int k;
  for (k = 0; k < R->ninl; k++) {
    void **head = luaJ_t2_depsof(R->L, (Proto *)R->inl[k].P);
    T2Dep *d;
    if (head == NULL || (d = (T2Dep *)malloc(sizeof(T2Dep))) == NULL)
      return 0;
    d->r = R->r;
    d->rnext = R->r->deps; R->r->deps = d;
    d->pnext = (T2Dep *)*head;
    d->pprev = (T2Dep **)head;
    if (d->pnext) d->pnext->pprev = &d->pnext;
    *head = d;
  }
  return 1;
}

/* a Proto is freed: kill the regions that inlined it (its address may be
   reused by another Proto, which the guards would take for it) */
void luaJ_t2_depsfree (void *deps) {
  T2Dep *d = (T2Dep *)deps, *next;
  t2notrunning("a Proto freed");
  for (; d != NULL; d = next) {
    next = d->pnext;
    if (!luaJ_mutated("t2.inl.inval")) {
      d->r->entry = NULL;
      d->r->state = T2S_OFF;
      luaJ_t2_unprobe(d->r);
    }
    d->pnext = NULL; d->pprev = NULL;
  }
}

static void freedeps (JitT2Ref *r) {
  T2Dep *d = r->deps, *next;
  for (; d != NULL; d = next) {
    next = d->rnext;
    if (d->pprev != NULL) {
      *d->pprev = d->pnext;
      if (d->pnext) d->pnext->pprev = d->pprev;
    }
    free(d);
  }
  r->deps = NULL;
}

/* choose the calls to inline (on the caller's stream) and splice them */
static int inlining (R2 *R) {
  int pc;
#if defined(JIT_ABL_NOT2INL)
  return 1;
#endif
  if (luaJ_isoff(R->L, JIT_OFF(T2INL))) return 1;
  for (pc = R->h; pc <= R->e && R->ninl < T2_MAXINL; pc++)
    if (GET_OPCODE(R->code[pc]) == OP_CALL &&
        inlinable(R, pc, &R->inl[R->ninl]))
      R->ninl++;
  return (R->ninl == 0) ? 1 : flatten(R);
}

/* }====================================================== */


static int compileregion (lua_State *L, CallInfo *ci, JitT2Ref *r) {
  const Proto *p = r->owner->p;
  StkId base = ci->func.p + 1;
  unsigned char entry[256];
  R2 R;
  int s, ok = 0;
  memset(&R, 0, sizeof(R));
  R.L = L; R.p = p; R.r = r;
  R.h = r->head; R.e = r->end; R.nb = R.e - R.h + 1;
  R.ns = p->maxstacksize;
  R.why = "?";
  R.base = base;
  R.cl = clLvalue(s2v(ci->func.p));
  R.curpc = -1;
  if (R.ns <= 0 || R.ns > 255) { R.why = "frame size"; goto done; }
  /* the caller's stream, its predecessors (callee resolution) */
  R.pred = (int *)malloc(sizeof(int) * (size_t)R.nb);
  if (R.pred == NULL || !streamalloc(&R, R.nb)) {
    R.why = "out of memory";
    goto done;
  }
  for (s = R.h; s <= R.e; s++) vset(&R, s, p->code[s], p, s, -1, -1);
  R.code = R.vcode - R.h;
  preds(&R);
  if (!inlining(&R)) goto done;
  for (s = 0; s < R.ninl; s++) {  /* the callee frames */
    int top = R.inl[s].ra + 1 + R.inl[s].P->maxstacksize;
    if (top > R.ns) R.ns = top;
  }
  if (R.ninl > 0) {
    free(R.pred);
    R.pred = (int *)malloc(sizeof(int) * (size_t)R.nb);
  }
  R.st = (unsigned char *)calloc((size_t)R.nb, (size_t)R.ns);
  R.vis = (unsigned char *)calloc((size_t)R.nb, 1);
  R.live = (unsigned char *)calloc((size_t)R.nb, (size_t)R.ns);
  R.cur = (unsigned char *)calloc((size_t)R.ns, 1);
  R.used = (unsigned char *)calloc((size_t)R.ns, 1);
  R.ireg = (signed char *)malloc((size_t)R.ns);
  R.freg = (signed char *)malloc((size_t)R.ns);
  R.wt = (unsigned *)calloc((size_t)R.ns * 2, sizeof(unsigned));
  R.pin = (unsigned char *)calloc((size_t)R.ns, 1);
  R.iscr = R.fscr = R.idst = R.fdst = -1;
  if (!R.st || !R.vis || !R.live || !R.cur || !R.used || !R.ireg || !R.freg ||
      !R.wt || !R.pin || !R.pred) {
    R.why = "out of memory";
    goto done;
  }
  if (R.ninl > 0) preds(&R);
  /* observed entry types */
  for (s = 0; s < R.ns; s++) {
    const TValue *v = frameval(&R, s);
    entry[s] = (v == NULL) ? TY_UNK : ttisinteger(v) ? TY_INT :
               ttisfloat(v) ? TY_FLT : TY_UNK;
  }
  for (s = 0; s < R.ninl; s++) {  /* callee temporaries: see 'inlret' */
    int k, top = R.inl[s].ra + 1 + R.inl[s].P->maxstacksize;
    for (k = R.inl[s].ra + R.inl[s].b; k < top; k++) entry[k] = TY_UNK;
  }
  pushslots(&R, entry);
  if (!analyze(&R, entry)) goto done;
  /* mark pass: which (slot, type) pairs live in registers */
  R.mark = 1;
  for (s = R.h; s <= R.e; s++) {
    if (!R.vis[s - R.h]) continue;
    memcpy(R.cur, S(&R, s), (size_t)R.ns);
    if (!lower(&R, s)) goto done;
  }
  R.mark = 0;
  R.curpc = -1;
  for (s = 0; s < R.ns; s++) {  /* (LUA_JIT_LOOPS) */
    if (R.used[s] & (1 << TY_INT)) r->nint++;
    if (R.used[s] & (1 << TY_FLT)) r->nflt++;
  }
  if (!t2_regalloc(&R, TY_INT) || !t2_regalloc(&R, TY_FLT)) goto done;
  ok = emitregion(&R);
  if (ok && R.luaout != NULL && (R.ninl > 0 || R.nhg > 0)) {
    /* LUAOUT: inlining and hoisted callee guards are unsound */
    r->entry = NULL;
    R.why = "Lua code in a region with inlined calls or hoisted guards";
    ok = 0;
  }
  if (ok && R.inlx) {
    r->entry = NULL;
    R.why = "inlined exit";
    ok = 0;
  }
  if (ok && !adddeps(&R)) {  /* (no list: the region cannot be kept) */
    r->entry = NULL;
    R.why = "out of memory";
    ok = 0;
  }
 done:
  if (!ok) {
    r->why = R.why;
    r->whypc = (R.curpc >= 0 && R.vorig != NULL) ? callerpc(&R, R.curpc) : -1;
    freedeps(r);
    snprintf(t2stats.lastreject, sizeof(t2stats.lastreject), "%s@%d",
             R.why, r->head + 1);
    t2stats.nrejected++;
    if (luaJ_statson(L))
      fprintf(stderr, "[jit] tier2: reject loop at pc %d (line %d): %s\n",
              r->head + 1, luaG_getfuncline(p, r->head), R.why);
  }
  else {
    t2stats.ncompiled++;
    if (R.ninl > 0) t2stats.ninlcomp++;
  }
  for (s = 0; s < R.nexits; s++) free(R.exits[s].state);
  free(R.exits); free(R.items); free(R.pool); free(R.pcitem);
  free(R.st); free(R.vis); free(R.live); free(R.cur); free(R.used);
  free(R.ireg); free(R.freg); free(R.wt); free(R.pin); free(R.pred);
  free(R.vcode); free(R.vp); free(R.vorig); free(R.vinl); free(R.vcall);
  return ok;
}


/*
** First back-edge of a candidate loop: compile its region from the
** live frame.  Never throws, allocates no Lua memory, runs no Lua code.
** A loop is compiled at most once: when it is rejected, its back-edge
** goes straight to the loop head from then on.
*/
void *luaJ_h_t2enter (lua_State *L, CallInfo *ci, JitT2Ref *r) {
  t2notrunning("a loop compiled");
  r->state = T2S_OFF;
  if (G(L)->jit == NULL) return NULL;
  if (!compileregion(L, ci, r)) {
    luaJ_t2_unprobe(r);
    return NULL;
  }
  r->state = T2S_ON;
  return r->entry;
}


/*
** Growth deopts (switch t2grow): the table store that failed at 'pc' is a
** SETTABLE/SETI of the key asize+1, absent from the hash part, into a
** table with no __newindex: tier 1 will insert that key (growing the
** table), so such deopts are bounded by the table's rehashes and do not
** count towards giving the region up.  Only reads the frame (exact after
** the exit's write-back) and the table; never allocates or throws.
*/
#if !defined(JIT_ABL_NOT2GROW)
static int growdeopt (lua_State *L, CallInfo *ci, JitT2Ref *r, int pc) {
  const Proto *p = r->owner->p;
  StkId base = ci->func.p + 1;
  Instruction i;
  const TValue *tv;
  Table *h;
  lua_Integer key;
  TValue v;
  if (pc < 0 || pc >= p->sizecode) return 0;
  i = p->code[pc];
  if (GET_OPCODE(i) == OP_SETI) key = GETARG_B(i);
  else if (GET_OPCODE(i) == OP_SETTABLE) {
    const TValue *kv = s2v(base + GETARG_B(i));
    if (!ttisinteger(kv)) return 0;
    key = ivalue(kv);
  }
  else return 0;
  tv = s2v(base + GETARG_A(i));
  if (!ttistable(tv)) return 0;
  h = hvalue(tv);
  if (l_castS2U(key) != (lua_Unsigned)h->asize + 1u &&
      !luaJ_mutated("t2.grow.key"))
    return 0;
  if (!tagisempty(luaH_getint(h, key, &v)) && !luaJ_mutated("t2.grow.hash"))
    return 0;
  if (!checknoTM(h->metatable, TM_NEWINDEX) && !luaJ_mutated("t2.grow.tm"))
    return 0;
  (void)L;
  return 1;
}
#endif


/* a guard failed: count; give up regions that keep failing (their code
   stays allocated, as a frame may still run it, until the Proto is
   freed) */
void luaJ_h_t2deopt (lua_State *L, CallInfo *ci, JitT2Ref *r, int a) {
  int reason = a & 15;
  uint32_t n = ++r->ndeopt[reason];
  t2notrunning("a deopt counted");  /* (the exit stub cleared it) */
#if !defined(JIT_ABL_NOT2GROW)
  if (reason == T2D_TABLE && !luaJ_isoff(L, JIT_OFF(T2GROW)) &&
      growdeopt(L, ci, r, a >> 4))
    r->ngrow++;
  if (reason == T2D_TABLE) n -= r->ngrow;
#endif
  if (luaJ_loopsf != NULL) {  /* census: which guard */
    int d;
    for (d = 0; d < 4; d++)
      if (r->dn[d] == 0 || r->dpc[d] == (uint32_t)a) {
        r->dpc[d] = (uint32_t)a; r->dn[d]++;
        break;
      }
  }
  if (n >= 64 && n * 4 > r->nentry && r->entry != NULL) {
    r->entry = NULL;
    r->state = T2S_OFF;
    luaJ_t2_unprobe(r);
  }
}

/* }====================================================== */

#endif
