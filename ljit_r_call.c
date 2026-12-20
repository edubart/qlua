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


LUAJ_HELPER int luaJ_h_tailcall (lua_State *L, CallInfo *ci, StkId ra,
                                 int b, int nparams1, int k);
LUAJ_HELPER void luaJ_h_return (lua_State *L, CallInfo *ci, StkId ra,
                                int n, int nparams1, int k);
LUAJ_HELPER void luaJ_h_varargprep (lua_State *L, CallInfo *ci);


/*
** OP_TAILCALL (lvm.c), savedpc already set.  Returns -1 for a Lua callee
** (its frame replaced 'ci'), or the number of results of a C function
** (the caller already finished with 'luaD_poscall').
*/
int luaJ_h_tailcall (lua_State *L, CallInfo *ci, StkId ra, int b,
                     int nparams1, int k) {
  int n;
  /* delta is virtual 'func' - real 'func' (vararg functions) */
  int delta = (nparams1) ? ci->u.l.nextraargs + nparams1 : 0;
  if (b != 0)
    L->top.p = ra + b;
  else  /* previous instruction set top */
    b = cast_int(L->top.p - ra);
  if (k) {
    luaF_closeupval(L, ci->func.p + 1);  /* close upvalues from current call */
    lua_assert(L->tbclist.p < ci->func.p + 1);  /* no pending tbc variables */
  }
  if ((n = luaD_pretailcall(L, ci, ra, b, delta)) < 0)  /* Lua function? */
    return -1;
  ci->func.p -= delta;  /* restore 'func' (if vararg) */
  luaD_poscall(L, ci, n);  /* finish caller */
  return n;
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
    case OP_CALL:
      J->pcinfo[pc].post = JIT_ST_CALL__post;
      return (getarg(i, POS_B, SIZE_B) == 0) ? JIT_ST_CALL__b0 : JIT_ST_CALL;
    default:
      return JIT_ST_NONE;
  }
}

#endif
