/*
** $Id: ljit_r_load.c $
** Copy-and-patch JIT: LOAD family selector and helpers (normal ABI)
** See Copyright Notice in lua.h
**
** Owns: LOADKX (AX), LFALSESKIP (SKIP), GETUPVAL, SETUPVAL
** (barrier), CLOSURE (objbarrier, checkGC with top=ra+1), CLOSE
** (re-executed), TBC, NOT, ERRNNIL, CONCAT (helper, top discipline).
** MOVE, LOADI, LOADF, LOADK, LOADFALSE, LOADTRUE and LOADNIL are already
** done (ljit_s_load.c).
*/

#define ljit_r_load_c
#define LUA_CORE

#include "lprefix.h"

#include "lua.h"

#include "ljit.h"

#if defined(LUA_USE_JIT)

#include "lapi.h"
#include "ldebug.h"
#include "lfunc.h"
#include "lgc.h"
#include "lstate.h"
#include "lvm.h"

#include "ljit_emit.h"
#include "ljit_stencils.h"


/* prototypes of the helpers declared in ljit_s_load.c */
LUAJ_HELPER int luaJ_h_closure (lua_State *L, CallInfo *ci, StkId ra,
                                unsigned int bx);
LUAJ_HELPER void luaJ_h_concat (lua_State *L, CallInfo *ci, StkId ra,
                                unsigned int n);
LUAJ_HELPER void luaJ_h_close (lua_State *L, CallInfo *ci, StkId ra);
LUAJ_HELPER void luaJ_h_tbc (lua_State *L, CallInfo *ci, StkId ra);
LUAJ_HELPER l_noret luaJ_h_errnnil (lua_State *L, CallInfo *ci,
                                    unsigned int bx) LUAJ_COLD;


/* as in lvm.c */
#if !defined(luai_threadyield)
#define luai_threadyield(L)	{lua_unlock(L); lua_lock(L);}
#endif


/*
** OP_CLOSURE: 'halfProtect(pushclosure(...))' + 'checkGC(L, ra + 1)'
** (lvm.c).  The stencil already set savedpc; it reloads base and, when
** this returns 1 (a GC step ran: checkGC's 'updatetrap'; finalizers may
** have run), polls the trap.
*/
int luaJ_h_closure (lua_State *L, CallInfo *ci, StkId ra,
                    unsigned int bx) {
  int gc = 0;
  LClosure *cl = clLvalue(s2v(ci->func.p));
  StkId base = ci->func.p + 1;
  UpVal **encup = cl->upvals;
  Proto *p = cl->p->p[bx];
  int nup = p->sizeupvalues;
  Upvaldesc *uv = p->upvalues;
  LClosure *ncl;
  int i;
  L->top.p = ci->top.p;  /* 'savestate' */
  ncl = luaF_newLclosure(L, nup);
  ncl->p = p;
  setclLvalue2s(L, ra, ncl);  /* anchor new closure in stack */
  for (i = 0; i < nup; i++) {  /* fill in its upvalues */
    if (uv[i].instack)  /* upvalue refers to local variable? */
      ncl->upvals[i] = luaF_findupval(L, base + uv[i].idx);
    else  /* get upvalue from enclosing function */
      ncl->upvals[i] = encup[uv[i].idx];
    luaC_objbarrier(L, ncl, ncl->upvals[i]);
  }
  luaC_condGC(L, L->top.p = ra + 1, gc = 1);
  luai_threadyield(L);
  return gc;
}


/*
** OP_CONCAT: 'L->top = ra + n; ProtectNT(luaV_concat(L, n));
** checkGC(L, L->top)'.  A yield inside a __concat metamethod is
** completed by 'luaV_finishOp' (savedpc - 1 is this CONCAT).
*/
void luaJ_h_concat (lua_State *L, CallInfo *ci, StkId ra, unsigned int n) {
  (void)ci;
  L->top.p = ra + n;  /* mark the end of concat operands */
  luaV_concat(L, cast_int(n));
  luaC_condGC(L, (void)0, (void)0);  /* 'luaV_concat' ensures correct top */
  luai_threadyield(L);
}


/*
** OP_CLOSE: 'Protect(luaF_close(L, ra, LUA_OK, 1))'.  After a yield in
** a __close metamethod, 'luaV_finishOp' backs savedpc up so that the
** interpreter re-executes the CLOSE.
*/
void luaJ_h_close (lua_State *L, CallInfo *ci, StkId ra) {
  L->top.p = ci->top.p;
  luaF_close(L, ra, LUA_OK, 1);
}


/* OP_TBC: 'halfProtect(luaF_newtbcupval(L, ra))' */
void luaJ_h_tbc (lua_State *L, CallInfo *ci, StkId ra) {
  L->top.p = ci->top.p;
  luaF_newtbcupval(L, ra);
}


/* OP_ERRNNIL with R[A] ~= nil: 'halfProtect(luaG_errnnil(...))' */
l_noret luaJ_h_errnnil (lua_State *L, CallInfo *ci, unsigned int bx) {
  L->top.p = ci->top.p;
  luaG_errnnil(L, clLvalue(s2v(ci->func.p)), cast_int(bx));
}


/*
** Stencil for the instruction at 'pc' (an opcode this family owns), or
** JIT_ST_NONE for the default 'jit_st_<OPNAME>' (or the exit stub).
*/
int luaJ_select_load (JitCtx *J, int pc) {
  (void)J; (void)pc;
  return JIT_ST_NONE;
}

#endif
