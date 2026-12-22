/*
** $Id: ljit_r_mm.c $
** Copy-and-patch JIT: metamethods that are Lua functions, without C
** See Copyright Notice in lua.h
**
** 'luaT_callTMres' runs a metamethod in a 'luaV_execute' of its own.  Here
** compiled code pushes its frame and jumps to its code, as an OP_CALL does.
** What tells such a call from an OP_CALL is 'jitret' of the caller:
** 'luaJ_h_mmpost', which finishes the caller's instruction (the one before
** its 'savedpc') with the result.  All else is as in luaD_call:
** - it counts in 'nCcalls', which has the same limit then;
** - a return with hooks on, or in the interpreter, finishes the instruction
**   there ('luaJ_mmreturned');
** - after a yield, or an error that a pcall in a coroutine catches, 'unroll'
**   runs what is left: the C frames are lost and the count starts again.
**   Then these frames become CIST_FRESH, as the others are, for 'unroll' to
**   finish ('luaJ_mmunwind').
** Whatever is not that simple is left to C (also comparisons, whose jump would
** be to do, and '__newindex': no program gained): 'mmframe' returns NULL.
*/

#define ljit_r_mm_c
#define LUA_CORE

#include "lprefix.h"

#include <limits.h>

#include "lua.h"

#include "ljit.h"

#if defined(LUA_USE_JIT)

#include "ldebug.h"
#include "ldo.h"
#include "lgc.h"
#include "lobject.h"
#include "lopcodes.h"
#include "lstate.h"
#include "ltable.h"
#include "ltm.h"
#include "lvm.h"

#include "ljit_emit.h"

#define PN	__attribute__((preserve_none))

/* a continuation in compiled code (stencil signature, see ljit_stencil.h) */
typedef PN uintptr_t (*JitCont) (lua_State *L, CallInfo *ci, StkId base);
#define GOTO(k,ci)  \
  { __attribute__((musttail)) return ((JitCont)(k))(L, ci, ci->func.p + 1); }

LUAJ_HELPER PN uintptr_t luaJ_h_mmslow (lua_State *L, CallInfo *ci,
                                        StkId base, void *cont);

/* guard 'c' unless mutation point 't1.mm.<p>' drops it */
#define ok(p,c)		((c) || luaJ_mutated("t1.mm." p))


/*
** Push the frame of a call f(p1, p2), with one result, for the current
** instruction of 'ci' ('savestate' done), whose code goes on at 'cont'.
*/
CallInfo *luaJ_mmframe (lua_State *L, CallInfo *ci, const TValue *f,
                        const TValue *p1, const TValue *p2, void *cont) {
  StkId func = L->top.p;
  CallInfo *nci = ci->next;
  Proto *p;
  if (!ttisLclosure(f)) return NULL;
  p = clLvalue(f)->p;
#if defined(HARDSTACKTESTS)
  return NULL;  /* (precall moves the stack at every call) */
#endif
  if (p->jit_entry == NULL || nci == NULL ||
      !ok("ccalls", getCcalls(L) + 1 < LUAI_MAXCCALLS) ||
      !ok("stack", L->stack_last.p - func > p->maxstacksize + 3))
    return NULL;
  setobj2s(L, func, f);
  setobj2s(L, func + 1, p1);
  setobj2s(L, func + 2, p2);
  L->top.p = func + 3;
  if (!luaJ_mutated("t1.mm.count")) L->nCcalls++;
  ci->u.l.jitret = (void *)luaJ_h_mmpost;
  /* ('nres' is for a frame that is closing variables: this one is not) */
  ci->u2.nres = cast_int((char *)cont - (char *)ci_func(ci)->p->jit_entry);
  nci->func.p = func;
  nci->callstatus = 1 + 1;  /* nresults + 1 */
  nci->top.p = func + 1 + p->maxstacksize;
  L->ci = nci;
  return nci;
}


/* the metamethod called for the current instruction of L->ci returned */
static void mmfinish (lua_State *L) {
  if (!luaJ_mutated("t1.mm.uncount")) L->nCcalls--;
  luaV_finishOp(L);
}

/* the same in compiled code */
uintptr_t luaJ_h_mmpost (lua_State *L, CallInfo *ci, StkId base) {
  UNUSED(base);
  mmfinish(L);
  GOTO((char *)ci_func(ci)->p->jit_entry + ci->u2.nres, ci)
}

/* a Lua function returned to 'ci', and compiled code does not go on: was it
   a metamethod called by 'luaJ_mmframe'? */
void luaJ_mmreturned (lua_State *L, CallInfo *ci) {
  if (ci->u.l.jitret == (void *)luaJ_h_mmpost && !luaJ_mutated("t1.mm.interp")) {
    mmfinish(L);
    ci->u.l.jitret = NULL;
  }
}

/* the C frames of coroutine 'L' are gone (after an error), or about to go: a
   yield, when the calls that count in 'nCcalls' since the resume are the only
   ones to look at (those before it went through here) */
void luaJ_mmunwind (lua_State *L, int yield) {
  int n = yield ? cast_int(getCcalls(L)) - L->base_ci.u2.nres : INT_MAX;
  CallInfo *ci = L->ci;
  if (G(L)->jit == NULL || luaJ_mutated("t1.mm.unwind")) return;
  for (; n > 0 && ci != &L->base_ci; ci = ci->previous) {
    CallInfo *pci = ci->previous;
    int counts = !isLua(pci) || (isLua(ci) && (ci->callstatus & CIST_FRESH));
    if (!counts && isLua(ci) && pci->u.l.jitret == (void *)luaJ_h_mmpost) {
      ci->callstatus |= CIST_FRESH;
      counts = 1;
    }
    n -= counts;
  }
}


/* 'luaV_finishget'; but the frame of an '__index' that is a Lua function is
   returned (else NULL: done) */
CallInfo *luaJ_mmget (lua_State *L, CallInfo *ci, const TValue *t,
                      TValue *key, StkId val, lu_byte tag, void *cont) {
  int loop;
  for (loop = 0; loop < 2000; loop++) {  /* MAXTAGLOOP (lvm.c) */
    const TValue *tm = (tag == LUA_VNOTABLE) ? luaT_gettmbyobj(L, t, TM_INDEX)
                     : fasttm(L, hvalue(t)->metatable, TM_INDEX);
    if (tm == NULL) { setnilvalue(s2v(val)); return NULL; }
    if (!ttistable(tm)) {
      CallInfo *nci = luaJ_mmframe(L, ci, tm, t, key, cont);
      if (nci == NULL) luaV_finishget(L, t, key, val, tag);  /* (ends there) */
      return nci;
    }
    t = tm;
    luaV_fastget(t, key, s2v(val), luaH_get, tag);
    if (!tagisempty(tag)) return NULL;
  }
  luaG_runerror(L, "'__index' chain too long; possible loop");
}


/*
** The operator at 'savedpc' - 1 ('savestate' done): arithmetic or OP_LEN.
** Returns the frame of its metamethod; or NULL: done.
*/
static CallInfo *docall (lua_State *L, CallInfo *ci, void *cont) {
  const Instruction *pc = ci->u.l.savedpc - 1;
  Instruction i = *pc;
  OpCode op = GET_OPCODE(i);
  StkId base = ci->func.p + 1, res = base + GETARG_A(i);
  const TValue *p1 = s2v(res), *p2 = s2v(base + GETARG_B(i)), *tm;
  TMS ev = TM_LEN;
  TValue aux;
  CallInfo *nci;
  switch (op) {
    case OP_MMBIN: case OP_MMBINI: case OP_MMBINK:
      res = base + GETARG_A(pc[-1]);
      ev = cast(TMS, GETARG_C(i));
      if (op == OP_MMBINI) { setivalue(&aux, GETARG_sB(i)); p2 = &aux; }
      else if (op == OP_MMBINK) p2 = &ci_func(ci)->p->k[GETARG_B(i)];
      if (op != OP_MMBIN && GETARG_k(i))
        { const TValue *t = p1; p1 = p2; p2 = t; }  /* flipped */
      break;
    case OP_UNM: ev = TM_UNM; p1 = p2; break;
    case OP_BNOT: ev = TM_BNOT; p1 = p2; break;
    default: lua_assert(op == OP_LEN); p1 = p2;
  }
  tm = luaT_gettmbyobj(L, p1, ev);
  if (ttisnil(tm)) tm = luaT_gettmbyobj(L, p2, ev);
  nci = luaJ_mmframe(L, ci, tm, p1, p2, cont);
  if (nci == NULL) {
    if (op == OP_LEN) luaV_objlen(L, res, p1);
    else luaT_trybinTM(L, p1, p2, res, ev);
  }
  return nci;
}

/* slow path of the stencils of these operators, TAIL-called */
uintptr_t luaJ_h_mmslow (lua_State *L, CallInfo *ci, StkId base, void *cont) {
  CallInfo *nci = docall(L, ci, cont);
  UNUSED(base);
  if (nci != NULL)
    GOTO(ci_func(nci)->p->jit_entry, nci)
  if (l_unlikely(ci->u.l.trap)) {  /* 'Protect' */
    if (L->hookmask == 0) ci->u.l.trap = 0;
    else return (uintptr_t)ci | J_INTERP;
  }
  GOTO(cont, ci)
}

#endif
