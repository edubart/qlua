/*
** $Id: ljit_s_load.c $
** Copy-and-patch JIT: LOAD family stencils
** See Copyright Notice in lua.h
**
** Owns: MOVE, LOADI, LOADF, LOADK, LOADKX (AX), LOADFALSE, LOADTRUE,
** LFALSESKIP (SKIP), LOADNIL, GETUPVAL, SETUPVAL (barrier), CLOSURE
** (objbarrier, checkGC with top=ra+1), CLOSE (re-executed), TBC, NOT,
** ERRNNIL, CONCAT (helper, top discipline).
** Helpers live in ljit_r_load.c; the family has no variants (no
** selector).  See the family author guide at the top of ljit_stencil.h.
*/

#define ljit_s_load_c

#include "ljit_stencil.h"


#if !defined(JIT_T2MODE)
JIT_STENCIL(MOVE) {
  setobjs2s(L, JIT_RA, JIT_RB);
  JIT_NEXT();
}
#endif


/* after an instruction of 'saws' (ljit.c): the type of what it gave.  The five bits
   tell all types but those of C functions with upvalues from Lua's */
#if !defined(JIT_T2MODE)
JIT_STENCIL(t1_saw) {
  *(uint32_t *)JIT_U64(TPL) |= (uint32_t)1 << (rawtt(JIT_vRA) & 31);
  JIT_NEXT();
}
#endif


JIT_STENCIL(LOADI) {
  setivalue(JIT_vRA, (lua_Integer)JIT_S32(SBX));
  JIT_NEXT();
}


JIT_STENCIL(LOADF) {
  setfltvalue(JIT_vRA, cast_num(JIT_S32(SBX)));
  JIT_NEXT();
}


JIT_STENCIL(LOADK) {
  setobj2s(L, JIT_RA, JIT_KBX);
  JIT_NEXT();
}


JIT_STENCIL(LOADFALSE) {
  setbfvalue(JIT_vRA);
  JIT_NEXT();
}


JIT_STENCIL(LOADTRUE) {
  setbtvalue(JIT_vRA);
  JIT_NEXT();
}


JIT_STENCIL(LOADNIL) {
  StkId ra = JIT_RA;
  uintptr_t b = JIT_U32(B);
  do {
    setnilvalue(s2v(ra++));
  } while (b--);
  JIT_NEXT();
}


#if !defined(JIT_T2MODE)
JIT_STENCIL(LOADKX) {
  setobj2s(L, JIT_RA, JIT_KAX);
  JIT_NEXT();  /* CONT skips the EXTRAARG */
}
#endif


JIT_STENCIL(LFALSESKIP) {
  setbfvalue(JIT_vRA);
  JIT_GOTO(SKIP);
}


JIT_STENCIL(NOT) {
  TValue *rb = JIT_vRB;
  if (l_isfalse(rb))
    setbtvalue(JIT_vRA);
  else
    setbfvalue(JIT_vRA);
  JIT_NEXT();
}


#if defined(JIT_T2MODE)
/* strings and numbers, with a short result.  When a collection is due tier 1
   does it this time; otherwise the site may be better off without */
JIT_STENCIL(CONCAT) {
  if (jit_likely(G(L)->GCdebt > 0)) {
    int ok;
    T2_KEEP(ok = luaJ_h_join(L, JIT_RA, (unsigned int)JIT_U32(B), JIT_RA))
    if (jit_likely(ok)) JIT_GOTO(CONT);  /* (JIT_NEXT would add moves) */
    if (G(L)->GCdebt > 0) JIT_GOTO(X1);
  }
  JIT_GOTO(X0);
}
#endif


#if !defined(JIT_T2MODE)
JIT_STENCIL(GETUPVAL) {
  setobj2s(L, JIT_RA, JIT_UPVAL()->v.p);
  JIT_NEXT();
}


JIT_STENCIL(SETUPVAL) {
  UpVal *uv = JIT_UPVAL();
  TValue *ra = JIT_vRA;
  setobj(L, uv->v.p, ra);
  luaC_barrier(L, uv, ra);  /* cannot run the GC or move the stack */
  JIT_NEXT();
}


/*
** Slow and allocating operations: helpers in ljit_r_load.c.  Each
** stencil sets savedpc first (I1); helpers that can run Lua code or the
** GC (finalizers can grow the stack) are followed by a base reload (I4)
** and a trap poll (I5).
*/


/* 'halfProtect(pushclosure)' + 'checkGC(L, ra + 1)': the trap is
   polled only when a GC step ran ('updatetrap' in lvm.c's checkGC), so
   that an asynchronous hook is seen where the interpreter sees it */
JIT_STENCIL(CLOSURE) {
  int gc;
  JIT_SAVEPC();
  gc = luaJ_h_closure(L, ci, JIT_RA, (unsigned int)JIT_U32(BX));
  JIT_RELOADBASE();
  if (jit_unlikely(gc) || JIT_MUTATED("t1.closure.gconly"))
    JIT_POLL(X1);
  JIT_NEXT();
}


/* top = ra + n; 'luaV_concat'; 'checkGC(L, L->top)' */
JIT_STENCIL(CONCAT) {
  JIT_SAVEPC();
  luaJ_h_concat(L, ci, JIT_RA, (unsigned int)JIT_U32(B));
  JIT_RELOADBASE();
  JIT_POLL(X1);
  JIT_NEXT();
}


/* Protect('luaF_close'); may yield: finishOp re-executes the CLOSE */
JIT_STENCIL(CLOSE) {
  JIT_SAVEPC();
  luaJ_h_close(L, ci, JIT_RA);
  JIT_RELOADBASE();
  JIT_POLL(X1);
  JIT_NEXT();
}


/* halfProtect('luaF_newtbcupval'): can only raise */
JIT_STENCIL(TBC) {
  StkId ra = JIT_RA;
  if (!l_isfalse(s2v(ra))) {  /* false/nil need nothing */
    JIT_SAVEPC();
    luaJ_h_tbc(L, ci, ra);
  }
  JIT_NEXT();
}


JIT_STENCIL(ERRNNIL) {
  if (jit_unlikely(!ttisnil(JIT_vRA))) {
    JIT_SAVEPC();
    luaJ_h_errnnil(L, ci, (unsigned int)JIT_U32(BX));
  }
  JIT_NEXT();
}
#endif
