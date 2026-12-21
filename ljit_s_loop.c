/*
** $Id: ljit_s_loop.c $
** Copy-and-patch JIT: LOOP family stencils
** See Copyright Notice in lua.h
**
** Owns: FORPREP (TARGET = loop exit), FORLOOP (TARGET = back-edge,
** trap poll), TFORPREP (TARGET = the TFORCALL), TFORCALL (luaD_call via
** ccall), TFORLOOP (TARGET = back-edge).
** Every opcode without a stencil here compiles to the per-pc exit stub.
** Helpers and the selector live in ljit_r_loop.c.  See the family
** author guide at the top of ljit_stencil.h.
*/

#define ljit_s_loop_c

#include "ljit_stencil.h"


/* full 'forprep' of lvm.c (any types, errors); 1 = skip the loop */
LUAJ_HELPER int luaJ_h_forprep (lua_State *L, StkId ra) LUAJ_COLD;


/*
** OP_FORPREP: inline integer loop with an integer limit (the 'forprep'
** and 'forlimit' of lvm.c specialized); anything else (float loops,
** coercions, errors, zero step) in the helper, after 'savestate'.
** TARGET = pc + Bx + 2 (skip the loop).
*/
JIT_STENCIL(FORPREP) {
  StkId ra = JIT_RA;
  TValue *pinit = s2v(ra);
  TValue *plimit = s2v(ra + 1);
  TValue *pstep = s2v(ra + 2);
  if (jit_likely((ttisinteger(pinit) && ttisinteger(pstep) &&
                  ttisinteger(plimit)) || JIT_MUTATED("t1.forprep.inttype"))) {
    lua_Integer init = ivalue(pinit);
    lua_Integer step = ivalue(pstep);
    lua_Integer limit = ivalue(plimit);
    lua_Unsigned count;
    if (jit_likely(step > 0)) {  /* ascending loop? */
      if (init > limit)
        JIT_GOTO(TARGET);  /* skip the loop */
      count = l_castS2U(limit) - l_castS2U(init);
      if (step != 1) {  /* avoid division in the too common case */
        /* (keep GCC from turning this into an unconditional 'div') */
        lua_Unsigned d = l_castS2U(step);
        __asm__("" : "+r"(d));
        count /= d;
      }
    }
    else if (step < 0) {  /* descending loop */
      if (init < limit)
        JIT_GOTO(TARGET);  /* skip the loop */
      count = l_castS2U(init) - l_castS2U(limit);
      /* 'step+1' avoids negating 'mininteger' */
      count /= l_castS2U(-(step + 1)) + 1u;
    }
    else
      goto slow;  /* step zero: error raised by the helper */
    chgivalue(s2v(ra), l_castU2S(count));  /* change init to count */
    setivalue(s2v(ra + 1), step);  /* change limit to step */
    chgivalue(s2v(ra + 2), init);  /* change step to init */
    JIT_NEXT();
  }
 slow:
  JIT_SAVESTATE();  /* in case of errors */
  if (luaJ_h_forprep(L, ra))
    JIT_GOTO(TARGET);  /* skip the loop */
  JIT_NEXT();
}


/*
** OP_FORLOOP: back-edge to TARGET = pc + 1 - Bx; polls the trap on the
** taken branch (exit before TARGET with hooks on).  The loop is left
** through CONT.
*/
JIT_STENCIL(FORLOOP) {
  StkId ra = JIT_RA;
  if (jit_likely(ttisinteger(s2v(ra + 1)))) {  /* integer loop? */
    lua_Unsigned count = l_castS2U(ivalue(s2v(ra)));
    if (jit_likely(count > 0 || JIT_MUTATED("t1.forloop.count"))) {  /* still more iterations? */
      lua_Integer step = ivalue(s2v(ra + 1));
      lua_Integer idx = ivalue(s2v(ra + 2));  /* control variable */
      chgivalue(s2v(ra), l_castU2S(count - 1));  /* update counter */
      idx = intop(+, idx, step);  /* add step to index */
      chgivalue(s2v(ra + 2), idx);  /* update control variable */
      JIT_POLL(XT);
      JIT_GOTO(TARGET);  /* jump back */
    }
  }
  else {  /* float loop ('floatforloop' of lvm.c) */
    lua_Number step = fltvalue(s2v(ra + 1));
    lua_Number limit = fltvalue(s2v(ra));
    lua_Number idx = fltvalue(s2v(ra + 2));  /* control variable */
    idx = luai_numadd(L, idx, step);  /* increment index */
    if (luai_numlt(0, step) ? luai_numle(idx, limit)
                            : luai_numle(limit, idx)) {
      chgfltvalue(s2v(ra + 2), idx);  /* update control variable */
      JIT_POLL(XT);
      JIT_GOTO(TARGET);  /* jump back */
    }
  }
  JIT_NEXT();  /* loop is over */
}


/*
** OP_TFORPREP: swap the control and closing variables, mark the closing
** variable as to-be-closed (halfProtect), then go to the TFORCALL
** (TARGET = pc + 1 + Bx).
*/
JIT_STENCIL(TFORPREP) {
  StkId ra = JIT_RA;
  TValue temp;  /* to swap control and closing variables */
  setobj(L, &temp, s2v(ra + 3));
  setobjs2s(L, ra + 3, ra + 2);
  setobj2s(L, ra + 2, &temp);
  JIT_SAVESTATE();
  if (!l_isfalse(s2v(ra + 2)))  /* (luaF_newtbcupval ignores false) */
    luaF_newtbcupval(L, ra + 2);  /* can raise; never moves the stack */
  JIT_GOTO(TARGET);
}


/*
** OP_TFORCALL: call the iterator through luaD_call (ProtectNT); it can
** move the stack, run hooks or yield (finishOp resumes at the TFORLOOP,
** savedpc = PC1).  Then CONT = the TFORLOOP.
*/
JIT_STENCIL(TFORCALL) {
  StkId ra = JIT_RA;
  setobjs2s(L, ra + 5, ra + 3);  /* copy the control variable */
  setobjs2s(L, ra + 4, ra + 1);  /* copy state */
  setobjs2s(L, ra + 3, ra);  /* copy function */
  L->top.p = ra + 3 + 3;
  JIT_SAVEPC();
  luaD_call(L, ra + 3, (int)JIT_U32(C));
  JIT_RELOADBASE();
  JIT_POLL(X1);
  JIT_NEXT();
}


/* OP_TFORLOOP: back-edge to TARGET = pc + 1 - Bx while R[A+3] ~= nil */
JIT_STENCIL(TFORLOOP) {
  if (!ttisnil(s2v(JIT_RA + 3))) {  /* continue loop? */
    JIT_POLL(XT);
    JIT_GOTO(TARGET);  /* jump back */
  }
  JIT_NEXT();
}
