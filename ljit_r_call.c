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
LUAJ_HELPER __attribute__((preserve_none)) uintptr_t luaJ_h_callslow (
    lua_State *L, CallInfo *ci, StkId base, StkId ra, int nresults,
    void *post);


/*
** Slow path of OP_CALL (C functions, __call, uncompiled callees, stack
** or CallInfo growth), TAIL-called by the CALL stencils with their own
** signature (preserve_none: L, ci, base in r12, r13, r14), so that the
** stencils' fast path needs no stack frame.  L->top and savedpc are
** already set.  A C function is done: continue at the CALL's POST
** companion 'post' (it polls the trap) with base reloaded.  Otherwise
** return to the driver (J_CALL) with the new frame.
*/
uintptr_t luaJ_h_callslow (lua_State *L, CallInfo *ci, StkId base, StkId ra,
                           int nresults, void *post) {
  JitCont k;
  CallInfo *nci = luaD_precall(L, ra, nresults);
  if (nci != NULL)
    return (uintptr_t)nci | J_CALL;  /* Lua function without code etc. */
  /* C function: done */
  k = (JitCont)post;
  base = ci->func.p + 1;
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
  /* delta is virtual 'func' - real 'func' (vararg functions) */
  int delta = (nparams1) ? ci->u.l.nextraargs + nparams1 : 0;
  if (k) {
    luaF_closeupval(L, ci->func.p + 1);  /* close upvalues from current call */
    lua_assert(L->tbclist.p < ci->func.p + 1);  /* no pending tbc variables */
  }
  if ((n = luaD_pretailcall(L, ci, ra, b, delta)) < 0) {  /* Lua function? */
    JitCont entry = (JitCont)ci_func(ci)->p->jit_entry;
    base = ci->func.p + 1;
    if (entry != NULL)
      { __attribute__((musttail)) return entry(L, ci, base); }
    return (uintptr_t)ci | J_CALL;
  }
  ci->func.p -= delta;  /* restore 'func' (if vararg) */
  luaD_poscall(L, ci, n);  /* finish caller */
  if (ci->callstatus & CIST_FRESH)
    return (uintptr_t)ci | J_DONE;  /* end of this driver's frame */
  ci = ci->previous;
  if (l_unlikely(L->hookmask))  /* 'updatetrap': interpreter goes on */
    return (uintptr_t)ci | J_CONT;
  else {  /* JIT_RETURNTO */
    JitCont r = (JitCont)ci->u.l.jitret;
    base = ci->func.p + 1;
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
      /* a self call would pass enough arguments to skip the prologue? */
      int self = (b != 0 && b - 1 >= J->p->numparams) &&
                 !luaJ_isoff(J->L, JIT_OFF(SELFCALL));
      int intr = !luaJ_isoff(J->L, JIT_OFF(INTR));
      int intr2 = intr && !luaJ_isoff(J->L, JIT_OFF(INTR2));
      /* callee slot just produced by SELF ('obj:m(...)'): a method, never
         one of the C intrinsics (a choice of layout only: the plain
         variants are correct for any callee) */
      int meth = (pc > 0 && GET_OPCODE(luaJ_instr(J, pc - 1)) == OP_SELF &&
                  GETARG_A(luaJ_instr(J, pc - 1)) == GETARG_A(i));
      J->pcinfo[pc].post = JIT_ST_CALL__post;
      /* the prototype has a native self-recursive body (ljit_rec.h):
         every CALL in it is a self call with numparams arguments and
         one result */
      if (J->rec != NULL && b - 1 == J->p->numparams &&
          getarg(i, POS_C, SIZE_C) == 2)
        return JIT_ST_CALL__rec;
      if (meth && b != 0)
        return self ? JIT_ST_CALL__self : JIT_ST_CALL;
      if (intr && b == 2 && getarg(i, POS_C, SIZE_C) == 2)  /* one arg., one result */
        return self ? JIT_ST_CALL__intr1self : JIT_ST_CALL__intr1;
      if (intr2 && b == 3 && getarg(i, POS_C, SIZE_C) == 2)  /* two args., one res. */
        return self ? JIT_ST_CALL__intr2self : JIT_ST_CALL__intr2;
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
      if (b == 0) return JIT_ST_TAILCALL__b0;
      /* not vararg (C == 0), no upvalues to close (k == 0)? */
      if (getarg(i, POS_C, SIZE_C) == 0 && getarg(i, POS_k, 1) == 0 &&
          !luaJ_isoff(J->L, JIT_OFF(TAILFIX))) {
        switch (b) {
          case 1: return JIT_ST_TAILCALL__f1;
          case 2: return JIT_ST_TAILCALL__f2;
          case 3: return JIT_ST_TAILCALL__f3;
          case 4: return JIT_ST_TAILCALL__f4;
        }
      }
      return JIT_ST_TAILCALL;
    }
    default:
      return JIT_ST_NONE;
  }
}

#endif
