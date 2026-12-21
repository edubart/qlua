/*
** $Id: ljit_s_rec.c $
** Copy-and-patch JIT: native self-recursion stencils (see ljit_rec.h)
** See Copyright Notice in lua.h
**
** Native-body stencils ('rec_*') take no arguments: the running native
** frame is in rbx ('rfr') and the lua_State in rbp ('rL'), both global
** register variables of this file (callee-saved for the SysV helper
** luaJ_h_recmat, never allocated by GCC here).  A self call is a real
** 'call' to the body's entry (code hole ENTRY0) with rfr = the callee's
** frame, allocated on the calling stencil's own C frame; the callee's
** 'rec_ret' restores rfr = rfr->prev and returns the integer result in
** rax.  Holes, as the rec emitter (ljit_r_rec.c) values them:
**   RA, RB, RC  byte offsets of s[A], s[B], s[C] in RecFrame
**   SB, SC      32-bit immediates;  PC0  64-bit constant (rec_loadk)
**   BX          pc of a CALL;  K  native depth budget
**   CONT, TARGET, ENTRY0  code (next item, branch target, body entry)
** Tier-1 ABI: CALL__rec, the self-call site that enters the native body.
*/

#define ljit_s_rec_c

#include "ljit_stencil.h"
#include "ljit_rec.h"
#include "ljit_s_call.h"


/* the callee frame lives on the calling stencil's C frame only during
   its call ("escapes" through rfr, which the callee restores) */
#pragma GCC diagnostic ignored "-Wmaybe-musttail-local-addr"

register RecFrame *rfr __asm__("rbx");
register lua_State *rL __asm__("rbp");

LUAJ_HELPER void luaJ_h_recmat (lua_State *L, RecFrame *f, RecProto *rp)
                                LUAJ_COLD;

typedef JIT_PN lua_Integer (*RecFn) (void);

extern JIT_PN lua_Integer rch_CONT (void) __asm__("_JIT_CONT");
extern JIT_PN lua_Integer rch_TARGET (void) __asm__("_JIT_TARGET");
extern JIT_PN lua_Integer rch_ENTRY0 (void) __asm__("_JIT_ENTRY0");

#define REC_STENCIL(name)	JIT_PN lua_Integer jit_st_rec_##name (void)
#define REC_NEXT()	JIT_MUSTTAIL return rch_CONT()
#define REC_GOTO(h)	JIT_MUSTTAIL return rch_##h()

/* slot at byte offset 'hole' of the running native frame */
#define RS(h)	(*(lua_Integer *)((char *)rfr + JIT_U32(h)))


/* moves and constants */
REC_STENCIL(move) { RS(RA) = RS(RB); REC_NEXT(); }
REC_STENCIL(loadk) { RS(RA) = (lua_Integer)JIT_U64(PC0); REC_NEXT(); }

/* arithmetic (wraps around, as lvm.c) */
#define REC_ARITH(name,op)  \
REC_STENCIL(name##_r) { RS(RA) = intop(op, RS(RB), RS(RC)); REC_NEXT(); }  \
REC_STENCIL(name##_k) { RS(RA) = intop(op, RS(RB), JIT_S32(SC)); REC_NEXT(); }

REC_ARITH(add, +)
REC_ARITH(sub, -)
REC_ARITH(mul, *)

/* compares: TARGET when the condition holds, else CONT */
#define REC_CMP(name,op)  \
REC_STENCIL(name##_r) {  \
  if (RS(RA) op RS(RB)) REC_GOTO(TARGET);  \
  REC_NEXT(); }  \
REC_STENCIL(name##_k) {  \
  if (RS(RA) op JIT_S32(SB)) REC_GOTO(TARGET);  \
  REC_NEXT(); }

REC_CMP(lt, <)
REC_CMP(le, <=)
REC_CMP(gt, >)
REC_CMP(ge, >=)
REC_CMP(eq, ==)

REC_STENCIL(jmp) { REC_GOTO(TARGET); }

REC_STENCIL(ret) {
  lua_Integer r = RS(RA);
  rfr = rfr->prev;
  return r;
}


/*
** Self call with 'n' arguments in s[A+1..A+n] and one result in s[A]:
** poll hooks and the depth budget (materialize: every native frame
** returns at once), then call the body with a new frame.
*/
#define REC_CALL(n)  \
REC_STENCIL(call_##n) {  \
  RecFrame nf;  \
  lua_Integer r;  \
  int i;  \
  rfr->pc = (int)JIT_U32(BX);  \
  nf.depth = rfr->depth + 1;  \
  if (jit_unlikely((rL->hookmask != 0) | (nf.depth > (int)JIT_U32(K)))) {  \
    luaJ_h_recmat(rL, rfr, (RecProto *)JIT_U64(REC));  \
    rfr = REC_MAT;  \
    return 0;  \
  }  \
  nf.prev = rfr;  \
  for (i = 0; i < (n); i++)  \
    nf.s[i] = *(lua_Integer *)((char *)rfr + JIT_U32(RA) +  \
                               (size_t)(i + 1) * sizeof(lua_Integer));  \
  rfr = &nf;  \
  r = rch_ENTRY0();  \
  if (jit_unlikely(rfr == REC_MAT))  \
    return 0;  /* materialized: unwind */  \
  RS(RA) = r;  \
  REC_NEXT();  \
}

REC_CALL(1)
REC_CALL(2)
REC_CALL(3)
REC_CALL(4)


/*
** Tier 1: CALL at a self-call site (fixed B = numparams + 1, C = 2) of a
** prototype with a native body.  Enter it when the callee is the running
** closure, its self upvalue still holds it, hooks are off, every
** argument is an integer and the callee's frame fits in the stack
** without growing it (else the normal self call).  The state is that of
** a CALL in progress (savedpc, jitret, L->top = ra + b), so that a
** materialization can build the callee frames on top of it.
*/
#define CALL_FAST_C	((void)0)

JIT_STENCIL(CALL__rec) {
  {
    StkId ra = JIT_RA;
    TValue *f = s2v(ra);
    if (CALL_FASTOK && jit_likely(ttisLclosure(f) &&
        clLvalue(f) == clLvalue(s2v(base - 1)) && L->hookmask == 0)) {
      RecProto *rp = (RecProto *)JIT_U64(REC);
      LClosure *cl = clLvalue(f);
      const TValue *uv = cl->upvals[rp->selfup]->v.p;
      int n = (int)JIT_U32(B) - 1;
      StkId top = ra + 1 + n;
      if (ttisLclosure(uv) && clLvalue(uv) == cl && rp->entry != NULL &&
          (char *)top + JIT_U32(FSIZE) < (char *)L->stack_last.p) {
        RecFrame root;
        lua_Integer r;
        int i;
        for (i = 0; i < n; i++) {
          const TValue *a = s2v(ra + 1 + i);
          if (!ttisinteger(a)) goto generic;
          root.s[i] = ivalue(a);
        }
        root.prev = NULL;
        root.depth = 0;
        L->top.p = top;
        JIT_SAVEPC();
        ci->u.l.jitret = JIT_ADDR(CONT);
        rp->nentry++;
        rL = L;
        rfr = &root;
        r = ((RecFn)rp->entry)();
        if (jit_unlikely(rfr == REC_MAT)) {
          ci = L->ci;  /* the newest materialized frame, before its CALL */
          JIT_EXIT(J_CONT);
        }
        setivalue(s2v(ra), r);  /* (the stack did not move) */
        L->top.p = ra + 1;
        JIT_NEXT();
      }
    }
  }
 generic: ;
  CALL_BODY_(0, 1)
}
