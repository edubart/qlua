/*
** $Id: ljit_s_loop.c $
** Copy-and-patch JIT: LOOP family stencils
** See Copyright Notice in lua.h
**
** Owns: FORPREP (TARGET = loop exit), FORLOOP (TARGET = back-edge,
** trap poll), TFORPREP (TARGET = the TFORCALL), TFORCALL, TFORLOOP
** (TARGET = back-edge).
** Helpers: ljit_r_loop.c (FORPREP) and ljit_r_call.c (TFORCALL); the family
** has no variants (no selector).  See the family author guide at the top of
** ljit_stencil.h.
*/

#define ljit_s_loop_c

#include "ljit_stencil.h"


/*
** 'n' / 'd': the turns of a loop after the first one.  A division of 64 bits
** takes up to 90 cycles, more than the rest of a loop with few turns; steps are
** mostly powers of 2 (also -1), or small.
*/
static inline __attribute__((always_inline))
lua_Unsigned t_turns (lua_Unsigned n, lua_Unsigned d) {
  if (jit_likely((d & (d - 1u)) == 0) || JIT_MUTATED("t1.forprep.pow2"))
    return n >> __builtin_ctzll(d);
  if (JIT_FITS32(n, d) || JIT_MUTATED("t1.forprep.fits"))
    return (uint32_t)n / (uint32_t)d;
  return n / d;
}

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
      if (step != 1) count = t_turns(count, l_castS2U(step));
    }
    else if (step < 0) {  /* descending loop */
      if (init < limit)
        JIT_GOTO(TARGET);  /* skip the loop */
      count = l_castS2U(init) - l_castS2U(limit);
      /* 'step+1' avoids negating 'mininteger' */
      count = t_turns(count, l_castS2U(-(step + 1)) + 1u);
    }
    else
      goto slow;  /* step zero: error raised by the helper */
    chgivalue(s2v(ra), l_castU2S(count));  /* change init to count */
    setivalue(s2v(ra + 1), step);  /* change limit to step */
    chgivalue(s2v(ra + 2), init);  /* change step to init */
    JIT_NEXT();
  }
 slow: ;
#if defined(JIT_T2MODE)
  JIT_GOTO(X0);
#else
  JIT_SAVESTATE();  /* in case of errors */
  if (luaJ_h_forprep(L, ra))
    JIT_GOTO(TARGET);  /* skip the loop */
  JIT_NEXT();
#endif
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


#if !defined(JIT_T2MODE)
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
** The iterator of 'ipairs' ('ipairsaux' of lbaselib.c, recognized by
** its address) computed inline when the real call would neither run a
** hook, nor raise "C stack overflow" (ccall), nor allocate a CallInfo
** nor grow the stack (precallC), the state is a table and the control
** variable an integer (else luaL_checkinteger coerces or raises).  Then
** 'lua_geti' is luaV_fastgeti; an absent key reads nil only when no
** '__index' can answer (luaV_finishget: the metatable's cached absence
** flag), else the real call, as for tables with a hash part at the end of
** their array.  The temporaries above the results keep what they had (not
** what the C function pushes), the results are adjusted to C values as
** 'moveresults' does and L->top = ra + 3 + C as after the call.
** ipairsaux has no GC point and cannot yield.
*/

#define TFORCALL_IPAIRS  \
  if (jit_likely(JIT_CALLSOK && ttislcf(s2v(ra)) &&  \
      (fvalue(s2v(ra)) == (lua_CFunction)JIT_FNADDR(luaJ_ipairsaux) ||  \
       JIT_MUTATED("t1.iter.ident")) &&  \
      (!JIT_ISNZ(L->hookmask) || JIT_MUTATED("t1.iter.hook")) &&  \
      (getCcalls(L) < LUAI_MAXCCALLS - 1 || JIT_MUTATED("t1.iter.ccalls")) &&  \
      (JIT_CI->next != NULL || JIT_MUTATED("t1.iter.ci")) &&  \
      (ra + 6 + LUA_MINSTACK < L->stack_last.p ||  \
       JIT_MUTATED("t1.iter.stack")))) {  \
    TValue *tv = s2v(ra + 1), *cv = s2v(ra + 3);  \
    if (jit_likely(ttistable(tv) || JIT_MUTATED("t1.iter.tab")) &&  \
        jit_likely(ttisinteger(cv) || JIT_MUTATED("t1.iter.int"))) {  \
      lua_Integer k = intop(+, ivalue(cv), 1);  \
      lua_Unsigned u = l_castS2U(k) - 1u;  \
      Table *tab = hvalue(tv), *mt = tab->metatable;  \
      Value *arr = tab->array;  \
      unsigned nres;  \
      lu_byte tag = LUA_VEMPTY;  \
      if (jit_likely(u < tab->asize))  \
        tag = *(cast(lu_byte*, arr) + sizeof(unsigned) + u);  \
      else if (!isdummy(tab) && !JIT_MUTATED("t1.iter.hash")) goto slow;  \
      if (jit_unlikely(tagisempty(tag)) && mt != NULL &&  \
          !(mt->flags & (1u << TM_INDEX)) && !JIT_MUTATED("t1.iter.mt"))  \
        goto slow;  /* (luaV_finishget: '__index') */  \
      if (jit_likely(!tagisempty(tag))) {  /* two results: k, v */  \
        Value v = arr[(lua_Integer)~u];  \
        setivalue(s2v(ra + 3), k);  \
        s2v(ra + 4)->value_ = v; settt_(s2v(ra + 4), tag);  \
      }  \
      else {  /* one result: nil */  \
        setnilvalue(s2v(ra + 3));  \
        setnilvalue(s2v(ra + 4));  \
      }  \
      L->top.p = ra + 5;  \
      nres = (unsigned)JIT_U32(C);  \
      __asm__("" : "+r"(nres));  /* (a plain value: no PC-relative use) */  \
      if (jit_likely(nres == 2)) JIT_NEXT();  \
      if (nres < 2)  /* (the copy of the state) */  \
        setobjs2s(L, ra + 4, ra + 1);  \
      L->top.p = ra + 3 + nres;  \
      for (; nres > 2; nres--) setnilvalue(s2v(ra + 2 + nres));  \
      JIT_NEXT();  \
    }  \
  }  \
 slow:  \
  __asm__("" : "+r"(ra));  /* (nothing from here goes above) */


/*
** OP_TFORCALL: call the iterator as luaD_call does (ProtectNT); it can
** move the stack, run hooks or yield (finishOp resumes at the TFORLOOP,
** savedpc = PC1).  Then lvm.c goes to the TFORLOOP (savedpc, always next)
** without fetching it, so a trap the call set does not trace the
** TFORLOOP: with hooks on, do its jump here and let the interpreter go on
** at the loop body or after the loop (J_CONT: trap = 1 from there on).
** A Lua function is called without C, as metamethods are (ljit_r_mm.c).
*/
JIT_STENCIL(TFORCALL) {
  StkId ra = JIT_RA;
  TFORCALL_IPAIRS
  setobjs2s(L, ra + 5, ra + 3);  /* copy the control variable */
  setobjs2s(L, ra + 4, ra + 1);  /* copy state */
  setobjs2s(L, ra + 3, ra);  /* copy function */
  L->top.p = ra + 3 + 3;
  JIT_SAVEPC();
  if (ttisLclosure(s2v(ra))) {
    CallInfo *nci = luaJ_h_tforframe(L, ci, ra + 3, (int)JIT_U32(C),
                                     JIT_ADDR(CONT));
    if (jit_likely(nci != NULL)) {
      ci = nci;
      base = nci->func.p + 1;
      JIT_JUMP(ci_func(ci)->p->jit_entry);
    }
  }
  luaJ_h_tforcall(L, ra + 3, (int)JIT_U32(C));
  JIT_RELOADBASE();
  if (jit_unlikely(ci->u.l.trap) && !JIT_MUTATED("t1.trap.poll")) {
    if (jit_likely(L->hookmask == 0))
      ci->u.l.trap = 0;
    else if (JIT_MUTATED("t1.tfor.hookloop"))
      JIT_GOTO(X1);  /* (there the interpreter traces TFORLOOP) */
    else {
      const Instruction *npc = ci->u.l.savedpc;  /* the TFORLOOP */
      if (!ttisnil(s2v(JIT_RA + 3)))  /* continue loop? */
        npc = npc + 1 - getarg(*npc, POS_Bx, SIZE_Bx);  /* jump back */
      else
        npc++;
      ci->u.l.savedpc = npc;
      JIT_EXIT(J_CONT);
    }
  }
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
#endif
