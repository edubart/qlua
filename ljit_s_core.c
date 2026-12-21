/*
** $Id: ljit_s_core.c $
** Copy-and-patch JIT: internal stencils (owned by the JIT core)
** See Copyright Notice in lua.h
**
** entry       function prologue (Proto.jit_entry), for stackless calls
** exit        per-pc exit stub: savedpc = PC0, J_INTERP
** exit__cont  stress-mode exit stub: savedpc = PC0, J_CONT
** count       LUA_JIT_STATS: per-pc native execution counter
** count__fw<t>  the same before a forwarded consumer (ljit.c, addfwd)
** JMP         unconditional jump (forward: no trap poll)
** JMP__back   backward jump: polls the trap (signals, hooks)
*/

#define ljit_s_core_c

#include "ljit_stencil.h"


/*
** Prologue of a compiled function, entered by a compiled CALL after it
** prepared the callee's CallInfo ('ci') exactly as 'luaD_precall' does,
** except for the missing fixed parameters, which are completed here
** (moving L->top, as precall does).  Calls with hooks on go back to the
** driver, which runs the call hook and the interpreter.
*/
JIT_STENCIL(entry) {
  StkId lim = JIT_SLOT(NPARAMS);  /* base + numparams */
  while (jit_unlikely(L->top.p < lim) && !JIT_MUTATED("t1.entry.nilfill")) {
    setnilvalue(s2v(L->top.p));
    L->top.p++;
  }
  if (jit_unlikely(L->hookmask) && !JIT_MUTATED("t1.entry.hook")) {
    ci->u.l.savedpc = (const Instruction *)JIT_U64(PC0);  /* p->code */
    JIT_EXIT(J_CALL);
  }
  JIT_NEXT();  /* falls into pc 0 */
}


/* exit to the interpreter before the instruction at PC0 */
JIT_STENCIL(exit) {
  (void)L; (void)base;
  ci->u.l.savedpc = (const Instruction *)JIT_U64(PC0);
  JIT_EXIT(J_INTERP);
}


/*
** LUA_JIT_STRESS=exit: stop before PC0, let the driver re-enter.  A hook
** set since the last trap poll (asynchronously: lua_sethook from a
** signal or an allocation) is not seen here: the interpreter would see it
** only at its next 'updatetrap', where compiled code polls; the driver
** would interpret on with 'trap' set and count instructions the
** interpreter does not count.  So go on in the code of PC0 (CONT), as
** compiled code without stress does.
*/
JIT_STENCIL(exit__cont) {
  (void)base;
  if (jit_unlikely(L->hookmask) && !JIT_MUTATED("t1.stress.hook"))
    JIT_NEXT();
  ci->u.l.savedpc = (const Instruction *)JIT_U64(PC0);
  JIT_EXIT(J_CONT);
}


/* LUA_JIT_STATS: count native executions of an instruction */
JIT_STENCIL(count) {
  JIT_DATA(NEXEC)++;
  JIT_NEXT();
}

#if !defined(JIT_ABL_NOFWD)
/* the same before a forwarded consumer: passes the forwarded value on */
JIT_STENCIL_FI(count__fwi) {
  JIT_DATA(NEXEC)++;
  JIT_FWDI(fv);
}
JIT_STENCIL_FF(count__fwf) {
  JIT_DATA(NEXEC)++;
  JIT_FWDF(fv);
}
#endif


/* OP_JMP forward: nothing to do but jump (no poll needed: hooks can only
   be set through a call, a return or a signal; back-edges poll) */
JIT_STENCIL(JMP) {
  JIT_GOTO(TARGET);
}


/* OP_JMP backward: 'dojump' + 'updatetrap'; with hooks on, exit before
   the target instruction (the jump itself is done) */
JIT_STENCIL(JMP__back) {
  JIT_POLL(XT);
  JIT_GOTO(TARGET);
}
