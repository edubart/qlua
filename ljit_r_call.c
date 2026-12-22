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

#include "ldebug.h"
#include "ldo.h"
#include "lfunc.h"
#include "lobject.h"
#include "lopcodes.h"
#include "lstate.h"
#include "ltm.h"

#include "ljit_emit.h"
#include "ljit_stencils.h"


/* a continuation in compiled code (stencil signature, see ljit_stencil.h) */
typedef __attribute__((preserve_none)) uintptr_t (*JitCont) (
    lua_State *L, CallInfo *ci, StkId base);


LUAJ_HELPER __attribute__((preserve_none)) uintptr_t luaJ_h_tailslow (
    lua_State *L, CallInfo *ci, StkId base, StkId ra, int b, int ck);
LUAJ_HELPER void luaJ_h_return (lua_State *L, CallInfo *ci, StkId ra,
                                int n, int nparams1, int k);
LUAJ_HELPER void luaJ_h_varargprep (lua_State *L, CallInfo *ci);
LUAJ_HELPER __attribute__((preserve_none)) uintptr_t luaJ_h_rethook (
    lua_State *L, CallInfo *ci, StkId base, StkId ra, int n) LUAJ_COLD;
LUAJ_FUNC int luaJ_select_intr (JitCtx *J, int pc);  /* ljit_r_intr.c */
LUAJ_HELPER __attribute__((preserve_none)) uintptr_t luaJ_h_callslow (
    lua_State *L, CallInfo *ci, StkId base, StkId ra, int nresults,
    void *post);


/*
** Slow path of OP_CALL (C functions, __call, uncompiled callees, stack
** or CallInfo growth), TAIL-called by the CALL stencils with their own
** signature (preserve_none: L, ci, base in r12, r13, r14), so that the
** stencils' fast path needs no stack frame.  L->top and savedpc are
** already set.  A C function is done: poll the trap and continue at the
** CALL's POST companion 'post' with base = R[A] + 1 (CALL__post; with
** -DJIT_ABL_NORETBASE: POST polls, base is the caller's).  Otherwise
** return to the driver (J_CALL) with the new frame.
*/
LUAI_FUNC int luaJ_yield (lua_State *L);  /* coroutine.yield (lcorolib.c) */

/* guard 'c' unless mutation point 't1.yield.<p>' drops it */
#define ok(p,c)		((c) || luaJ_mutated("t1.yield." p))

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
static int coyield (lua_State *L, CallInfo *ci, StkId func, int nresults) {
  int n = cast_int(L->top.p - func) - 1;
  if (!ok("hook", L->hookmask == 0) || !ok("ci", ci->next != NULL) ||
      !ok("stack", L->stack_last.p - L->top.p > LUA_MINSTACK) ||
      !ok("handler", L->errorJmp != NULL) || !ok("ny", yieldable(L)) ||
      !ok("depth", cast_int(getCcalls(L)) == L->base_ci.u2.nres))
    return 0;
#if defined(luai_userstateyield)  /* defined by the user (else in ldo.c) */
  luai_userstateyield(L, n);
#endif
  L->ci = ci = ci->next;
  ci->func.p = func;
  ci->callstatus = cast_uint(nresults + 1) | CIST_C;
  ci->top.p = L->top.p + LUA_MINSTACK;
  ci->u.c.k = NULL;
  ci->u2.nyield = n;
  L->status = LUA_YIELD;
  return 1;
}

#undef ok


uintptr_t luaJ_h_callslow (lua_State *L, CallInfo *ci, StkId base, StkId ra,
                           int nresults, void *post) {
  JitCont k;
#if !defined(JIT_ABL_NORETBASE)
  ptrdiff_t ra_ = savestack(L, ra);
#endif
  if (!luaJ_libcall(L, ci, ra, nresults)) {
    CallInfo *nci;
    if (ttislcf(s2v(ra)) && fvalue(s2v(ra)) == luaJ_yield &&
        coyield(L, ci, ra, nresults))
      return (uintptr_t)ci | J_DONE;
    nci = luaD_precall(L, ra, nresults);
    if (nci != NULL)
      return (uintptr_t)nci | J_CALL;  /* Lua function without code etc. */
  }
  /* C function: done */
  k = (JitCont)post;
#if !defined(JIT_ABL_NORETBASE)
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
#else
  base = ci->func.p + 1;
#endif
  { __attribute__((musttail)) return k(L, ci, base); }
}


/*
** OP_TAILCALL (lvm.c) slow path, TAIL-called by the TAILCALL stencils
** (preserve_none, see 'luaJ_h_callslow'); savedpc and L->top already set,
** 'b' is the number of arguments + 1; 'ck' is C | k << 8 (six
** arguments at most: GCC passes no more in registers).  A Lua callee
** (its frame replaced 'ci') continues at its prologue (or the driver runs it: J_CALL); after
** a C function the caller is finished and control goes back to its
** caller, as JIT_RETURNTO does.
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
      { __attribute__((musttail)) return entry(L, ci, base); }
    return (uintptr_t)ci | J_CALL;
  }
  ci->func.p -= delta;  /* restore 'func' (if vararg) */
  luaD_poscall(L, ci, n);  /* finish caller */
  res = ci->func.p;  /* where its results went */
  if (ci->callstatus & CIST_FRESH)
    return (uintptr_t)ci | J_DONE;  /* end of this driver's frame */
  ci = ci->previous;
  if (l_unlikely(L->hookmask) &&  /* 'updatetrap': interpreter goes on */
      !luaJ_mutated("t1.tail.hook"))  /* cases/call_tail_hook.lua */
    return (uintptr_t)ci | J_CONT;
  else {  /* JIT_RETURNTO */
    JitCont r = (JitCont)ci->u.l.jitret;
#if !defined(JIT_ABL_NORETBASE)
    base = res + 1;  /* POST takes the result slot + 1 (CALL__post) */
#else
    base = ci->func.p + 1;
#endif
    if (r != NULL)  /* compiled caller: after its CALL */
      { __attribute__((musttail)) return r(L, ci, base); }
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
** Hook path of RETURN0/RETURN1 (ljit_s_call.c, RET_WITHHOOK), TAIL-called
** with the stencil signature, savedpc already set: lvm.c's 'luaD_poscall'
** with 'n' results (it runs the return hook), then its label 'ret':
** leave the driver for a fresh frame, else go on in the caller in the
** interpreter (J_CONT with hooks on: trap = 1).
*/
uintptr_t luaJ_h_rethook (lua_State *L, CallInfo *ci, StkId base, StkId ra,
                          int n) {
  UNUSED(base);
  luaJ_h_return(L, ci, ra, n, 0, 0);
  if (ci->callstatus & CIST_FRESH)
    return (uintptr_t)ci | (uintptr_t)J_DONE;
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
      int b = getarg(i, POS_B, SIZE_B);
      int self = (b != 0) && !luaJ_isoff(J->L, JIT_OFF(SELFCALL));
      J->pcinfo[pc].post = JIT_ST_CALL__post;
      { int st = luaJ_select_intr(J, pc);  /* library intrinsics */
        if (st == JIT_ST_CALL__intr1 && self) return JIT_ST_CALL__intr1self;
        if (st != JIT_ST_NONE) return st; }
      if (b == 0) return JIT_ST_CALL__b0;
      return self ? JIT_ST_CALL__self : JIT_ST_CALL;
    }
    case OP_VARARGPREP: case OP_VARARG:
      if (luaJ_isoff(J->L, JIT_OFF(VARARG))) return JIT_ST_NONE;
      if (GET_OPCODE(i) == OP_VARARG)  /* no vararg table? */
        return (getarg(i, POS_k, 1) == 0) ? JIT_ST_VARARG__hid : JIT_ST_NONE;
      /* hidden varargs (no vararg table)? */
      return (J->p->flag & PF_VATAB) ? JIT_ST_NONE : JIT_ST_VARARGPREP__hid;
    case OP_TAILCALL: {
      int b = getarg(i, POS_B, SIZE_B);
      return (b == 0) ? JIT_ST_TAILCALL__b0 : JIT_ST_TAILCALL;
    }
    default:
      return JIT_ST_NONE;
  }
}

#endif
