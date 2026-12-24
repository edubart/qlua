/*
** $Id: ljit_r_call.c $
** Copy-and-patch JIT: CALL family selector and helpers (normal ABI)
** See Copyright Notice in lua.h
**
** Owns: CALL (POST companion CALL__post, jitret), TAILCALL, RETURN, RETURN0,
** RETURN1, VARARGPREP, VARARG, GETVARG (5.5 vararg opcodes).  JMP and
** EXTRAARG stay with the core (ljit_s_core.c / ljit.c).
*/

#define ljit_r_call_c
#define LUA_CORE

#include "lprefix.h"

#include "lua.h"

#include "ljit.h"

#if defined(LUA_USE_JIT)

#include "lapi.h"
#include "ldebug.h"
#include "ldo.h"
#include "lfunc.h"
#include "lgc.h"
#include "lobject.h"
#include "lopcodes.h"
#include "lstate.h"
#include "ltable.h"
#include "ltm.h"

#include "ljit_emit.h"
#include "ljit_stencils.h"


LUAJ_HELPER JIT_PN uintptr_t luaJ_h_tailslow (
    lua_State *L, CallInfo *ci, StkId base, StkId ra, int b, int ck);
LUAJ_HELPER void luaJ_h_return (lua_State *L, CallInfo *ci, StkId ra,
                                int n, int nparams1, int k);
LUAJ_HELPER void luaJ_h_varargprep (lua_State *L, CallInfo *ci);
LUAJ_HELPER JIT_PN uintptr_t luaJ_h_rethook (
    lua_State *L, CallInfo *ci, StkId base, StkId ra, int n,
    int nparams1) LUAJ_COLD;
LUAJ_FUNC int luaJ_select_intr (JitCtx *J, int pc);  /* ljit_r_intr.c */
LUAJ_HELPER JIT_PN uintptr_t luaJ_h_callslow (
    lua_State *L, CallInfo *ci, StkId base, StkId ra, int nresults,
    void *post);


LUAI_FUNC int luaJ_yield (lua_State *L);  /* coroutine.yield (lcorolib.c) */
LUAI_FUNC int luaJ_next (lua_State *L);  /* lbaselib.c */
LUAJ_HELPER void luaJ_h_tforcall (lua_State *L, StkId func, int nresults);

/* guard 'c' unless mutation point 't1.<p>' drops it */
#define ok(p,c)		((c) || luaJ_mutated("t1." p))

/*
** The frame of a C function called at 'func' with arguments up to L->top, as
** 'precallC' makes it; or NULL, with nothing done, when that would run a hook,
** allocate a CallInfo or grow the stack.
*/
l_sinline CallInfo *cframe (lua_State *L, StkId func, int nresults) {
  CallInfo *ci = L->ci->next;
#if defined(HARDSTACKTESTS)
  return NULL;  /* precall moves the stack at every call */
#endif
  if (!ok("cframe.hook", L->hookmask == 0) || !ok("cframe.ci", ci != NULL) ||
      !ok("cframe.stack", L->stack_last.p - L->top.p > LUA_MINSTACK))
    return NULL;
  ci->func.p = func;
  ci->callstatus = cast_uint(nresults + 1) | CIST_C;
  ci->top.p = L->top.p + LUA_MINSTACK;
  L->ci = ci;
  return ci;
}

/*
** Call 'coroutine.yield' (at 'func', arguments up to L->top) without its
** 'longjmp', which costs more than the rest of a switch: leave the state
** that 'precallC' and 'lua_yieldk' leave; the caller returns J_DONE, so
** that 'luaV_execute' returns, and so do 'unroll' and 'resume' (ldo.c),
** to 'lua_resume'.  There must be no other C function to jump over: the
** number of C calls must be the one that 'lua_resume' left in 'base_ci'.
** That is of this 'lua_resume' if the thread runs in one: with a handler
** and yieldable ('luaD_pcall' makes a handler too, but not yieldable).
** Else do nothing and return 0.
*/
static int coyield (lua_State *L, StkId func, int nresults) {
  int n = cast_int(L->top.p - func) - 1;
  CallInfo *ci;
  if (!ok("yield.handler", L->errorJmp != NULL) ||
      !ok("yield.ny", yieldable(L)) ||
      !ok("yield.depth", cast_int(getCcalls(L)) == L->base_ci.u2.nres) ||
      (ci = cframe(L, func, nresults)) == NULL)
    return 0;
  ci->u.c.k = NULL;
#if defined(luai_userstateyield)  /* defined by the user (else in ldo.c) */
  lua_unlock(L);  /* as in 'lua_yieldk' */
  luai_userstateyield(L, n);
  lua_lock(L);
#endif
  ci->u2.nyield = n;
  L->status = LUA_YIELD;
  return 1;
}


/*
** The call of TFORCALL: 'luaD_call', but 'next' (lbaselib.c) with a table, that
** is, a loop over 'pairs', is computed here.  It has a frame for its error
** ("invalid key to 'next'"), and leaves the same values above its results.
*/
void luaJ_h_tforcall (lua_State *L, StkId func, int nresults) {
  CallInfo *ci;
  if (ttislcf(s2v(func)) && ok("next.ident", fvalue(s2v(func)) == luaJ_next) &&
      ok("next.tab", ttistable(s2v(func + 1))) &&
      ok("next.ccalls", getCcalls(L) + 1 < LUAI_MAXCCALLS) &&
      (ci = cframe(L, func, nresults)) != NULL) {
    int j = 1;
    L->nCcalls++;
    if (luaH_next(L, hvalue(s2v(func + 1)), func + 2)) {
      if (nresults >= 2) { setobjs2s(L, func + 1, func + 3); }
      j = 2;
    }
    else setnilvalue(s2v(func + 2));
    setobjs2s(L, func, func + 2);
    for (; j < nresults; j++) setnilvalue(s2v(func + j));
    L->top.p = func + nresults;
    L->nCcalls--;
    L->ci = ci->previous;
  }
  else luaD_call(L, func, nresults);
}


/*
** Slow path of OP_CALL (C functions, __call, uncompiled callees, stack
** or CallInfo growth), TAIL-called by the CALL stencils with their own
** signature (JIT_PN: L, ci, base in registers), so that the
** stencils' fast path needs no stack frame.  L->top and savedpc are
** already set.  A C function is done: poll the trap and continue at the
** CALL's POST companion 'post' with base = R[A] + 1 (CALL__post).
** A Lua function (called through '__call') continues at its prologue;
** without code yet, return to the driver (J_CALL) with the new frame.
*/
uintptr_t luaJ_h_callslow (lua_State *L, CallInfo *ci, StkId base, StkId ra,
                           int nresults, void *post) {
  JitCont k;
  ptrdiff_t ra_ = savestack(L, ra);
  if (!luaJ_libcall(L, ci, ra, nresults)) {
    CallInfo *nci;
    lua_CFunction f = ttislcf(s2v(ra)) ? fvalue(s2v(ra)) :
                      ttisCclosure(s2v(ra)) ? clCvalue(s2v(ra))->f : NULL;
    if (f == luaJ_yield && coyield(L, ra, nresults))
      return (uintptr_t)ci | J_DONE;
    if (f != NULL && (nci = cframe(L, ra, nresults)) != NULL) {
      int n;
      lua_unlock(L);
      n = (*f)(L);
      lua_lock(L);
      api_checknelems(L, n);
      if ((unsigned)nresults > 1 || !ok("ccall.hook", L->hookmask == 0) ||
          !ok("ccall.tbc", !(nci->callstatus & CIST_TBC)))
        luaD_poscall(L, nci, n);
      else {  /* the same for no result or one */
        ra = nci->func.p;
        if (nresults > 0 && n > 0) { setobjs2s(L, ra, L->top.p - n); }
        else if (nresults > 0) setnilvalue(s2v(ra));
        L->top.p = ra + nresults;
        L->ci = nci->previous;
      }
    }
    else if ((nci = luaD_precall(L, ra, nresults)) != NULL) {  /* Lua function */
      k = (JitCont)ci_func(nci)->p->jit_entry;
      if (k == NULL) return (uintptr_t)nci | J_CALL;
      { JIT_CONTINUE(k, luaJ_h_callslow, nci, nci->func.p + 1, NULL, 0, NULL); }
    }
  }
  /* C function: done */
  k = (JitCont)post;
  /* 'updatetrap' (lvm.c OP_CALL); with hooks, the interpreter goes on at
     the next instruction (savedpc, set by the CALL: J_INTERP as the exit
     stub X1 would do) */
  if (l_unlikely(ci->u.l.trap) && !luaJ_mutated("t1.call.cpoll")) {
    if (L->hookmask == 0)
      ci->u.l.trap = 0;
    else
      return (uintptr_t)ci | J_INTERP;
  }
  /* POST takes the callee's base: R[A] + 1 (see CALL__post) */
  base = restorestack(L, ra_) + 1;
  { JIT_CONTINUE(k, luaJ_h_callslow, ci, base, NULL, 0, NULL); }
}


/*
** OP_TAILCALL (lvm.c) slow path, TAIL-called by the TAILCALL stencils
** (JIT_PN, see 'luaJ_h_callslow'); savedpc and L->top already set,
** 'b' is the number of arguments + 1; 'ck' is C | k << 8 (six
** arguments at most: GCC passes no more in registers).  A Lua callee
** (its frame replaced 'ci') continues at its prologue (or the driver
** runs it: J_CALL); after a C function the caller is finished and control
** goes back to its caller, as JIT_RETURNTO does.
*/
uintptr_t luaJ_h_tailslow (lua_State *L, CallInfo *ci, StkId base, StkId ra,
                           int b, int ck) {
  int nparams1 = ck & 0xff;  /* C */
  int k = ck >> 8;  /* k */
  int n;
  StkId res;
  /* delta is virtual 'func' - real 'func' (vararg functions) */
  int delta = (nparams1) ? ci->u.l.nextraargs + nparams1 : 0;
  if (k) {
    luaF_closeupval(L, ci->func.p + 1);  /* close upvalues from current call */
    lua_assert(L->tbclist.p < ci->func.p + 1);  /* no pending tbc variables */
  }
  if (luaJ_libcall(L, ci, ra, LUA_MULTRET))
    n = cast_int(L->top.p - ra);
  else if ((n = luaD_pretailcall(L, ci, ra, b, delta)) < 0) {  /* Lua function? */
    JitCont entry = (JitCont)ci_func(ci)->p->jit_entry;
    base = ci->func.p + 1;
    if (entry != NULL)
      { JIT_CONTINUE(entry, luaJ_h_tailslow, ci, base, NULL, 0, 0); }
    return (uintptr_t)ci | J_CALL;
  }
  ci->func.p -= delta;  /* restore 'func' (if vararg) */
  if (n == 1 && !L->hookmask &&  /* the usual case of the rest, inline */
      (ci->callstatus & (CIST_NRESULTS | CIST_FRESH)) == 1 + 1) {
    JitCont r = (JitCont)ci->previous->u.l.jitret;
    res = ci->func.p;
    setobjs2s(L, res, L->top.p - 1);
    L->top.p = base = res + 1;
    L->ci = ci = ci->previous;
    if (r != NULL)
      { JIT_CONTINUE(r, luaJ_h_tailslow, ci, base, NULL, 0, 0); }
    return (uintptr_t)ci | J_CONT;
  }
  luaD_poscall(L, ci, n);  /* finish caller */
  res = ci->func.p;  /* where its results went */
  if (ci->callstatus & CIST_FRESH)
    return (uintptr_t)ci | J_DONE;  /* end of this driver's frame */
  ci = ci->previous;
  if (l_unlikely(L->hookmask) &&  /* 'updatetrap': interpreter goes on */
      !luaJ_mutated("t1.tail.hook")) {  /* cases/call_tail_hook.lua */
    luaJ_mmreturned(L, ci);
    return (uintptr_t)ci | J_CONT;
  }
  else {  /* JIT_RETURNTO */
    JitCont r = (JitCont)ci->u.l.jitret;
    base = res + 1;  /* POST takes the result slot + 1 (CALL__post) */
    if (r != NULL)  /* compiled caller: after its CALL */
      { JIT_CONTINUE(r, luaJ_h_tailslow, ci, base, NULL, 0, 0); }
    return (uintptr_t)ci | J_CONT;  /* interpreted caller */
  }
}


/*
** OP_RETURN (lvm.c), savedpc already set; 'n' is B - 1.
*/
void luaJ_h_return (lua_State *L, CallInfo *ci, StkId ra, int n,
                    int nparams1, int k) {
  if (n < 0)  /* not fixed? */
    n = cast_int(L->top.p - ra);  /* get what is available */
  if (k) {  /* may there be open upvalues? */
    ptrdiff_t ra_ = savestack(L, ra);
    ci->u2.nres = n;  /* save number of returns */
    if (L->top.p < ci->top.p)
      L->top.p = ci->top.p;
    luaF_close(L, ci->func.p + 1, CLOSEKTOP, 1);
    ra = restorestack(L, ra_);  /* 'updatestack' */
  }
  if (nparams1)  /* vararg function? */
    ci->func.p -= ci->u.l.nextraargs + nparams1;
  L->top.p = ra + n;  /* set call for 'luaD_poscall' */
  luaD_poscall(L, ci, n);
}


/*
** Hook path of the returns (ljit_s_call.c, RET_WITHHOOK), TAIL-called
** with the stencil signature, savedpc already set: lvm.c's 'luaD_poscall'
** with 'n' results (it runs the return hook), then its label 'ret':
** leave the driver for a fresh frame, else go on in the caller in the
** interpreter (J_CONT with hooks on: trap = 1).  OP_RETURN with 'k'
** comes here with 'n' -1, its 'luaD_poscall' done.
*/
uintptr_t luaJ_h_rethook (lua_State *L, CallInfo *ci, StkId base, StkId ra,
                          int n, int nparams1) {
  UNUSED(base);
  if (n >= 0) luaJ_h_return(L, ci, ra, n, nparams1, 0);
  if (ci->callstatus & CIST_FRESH)
    return (uintptr_t)ci | (uintptr_t)J_DONE;
  luaJ_mmreturned(L, ci->previous);
  return (uintptr_t)ci->previous | (uintptr_t)J_CONT;
}


/*
** OP_VARARGPREP (lvm.c), savedpc already set.
*/
void luaJ_h_varargprep (lua_State *L, CallInfo *ci) {
  luaT_adjustvarargs(L, ci, ci_func(ci)->p);
  if (l_unlikely(ci->u.l.trap)) {  /* previous "Protect" updated trap */
    luaD_hookcall(L, ci);
    L->oldpc = 1;  /* next opcode will be seen as a "new" line */
  }
}


/*
** Stencil for the instruction at 'pc' (an opcode this family owns), or
** JIT_ST_NONE for the default 'jit_st_<OPNAME>' (or the exit stub).
*/
int luaJ_select_call (JitCtx *J, int pc) {
  Instruction i = luaJ_instr(J, pc);
  switch (GET_OPCODE(i)) {
    case OP_CALL: {
      int st = luaJ_select_intr(J, pc);  /* library intrinsics */
      J->pcinfo[pc].post = JIT_ST_CALL__post;
      if (st != JIT_ST_NONE) return st;
      return (GETARG_B(i) == 0) ? JIT_ST_CALL__b0 : JIT_ST_CALL;
    }
    case OP_VARARGPREP:  /* (hid: hidden varargs, no vararg table) */
      return (J->p->flag & PF_VATAB) ? JIT_ST_NONE : JIT_ST_VARARGPREP__hid;
    case OP_VARARG: return GETARG_k(i) ? JIT_ST_NONE : JIT_ST_VARARG__hid;
    case OP_TAILCALL:
      if (GETARG_B(i) == 0) return GETARG_C(i) || GETARG_k(i) ? JIT_ST_TAILCALL__b0
                                                            : JIT_ST_TAILCALL__v;
      switch (GETARG_C(i) || GETARG_k(i) ? 0 : GETARG_B(i)) {
        case 1: return JIT_ST_TAILCALL__1;
        case 2: return JIT_ST_TAILCALL__2;
        case 3: return JIT_ST_TAILCALL__3;
        case 4: return JIT_ST_TAILCALL__4;
        default: return JIT_ST_TAILCALL;
      }
    case OP_RETURN:
      return GETARG_k(i) ? JIT_ST_NONE : GETARG_B(i) == 3 ? JIT_ST_RETURN__2 :
             GETARG_B(i) == 4 ? JIT_ST_RETURN__3 : JIT_ST_RETURN__simple;
    default:
      return JIT_ST_NONE;
  }
}

#endif
