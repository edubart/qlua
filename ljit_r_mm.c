/*
** $Id: ljit_r_mm.c $
** Copy-and-patch JIT: metamethods (and iterators) that are Lua functions,
** without C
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
** Whatever is not that simple is left to C: 'luaJ_mmframe' returns NULL.
*/

#define ljit_r_mm_c
#define LUA_CORE

#include "lprefix.h"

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


/* guard 'c' unless mutation point 't1.mm.<p>' drops it */
#define ok(p,c)		((c) || luaJ_mutated("t1.mm." p))


/*
** Push the frame of a call f(p1, p2), with one result, or f(p1, p2, p3), with
** none ('p3' not NULL), for the current
** instruction of 'ci' ('savestate' done), whose code goes on at 'cont'.
*/
CallInfo *luaJ_mmframe (lua_State *L, CallInfo *ci, const TValue *f,
                        const TValue *p1, const TValue *p2, const TValue *p3,
                        void *cont) {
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
      !ok("stack", L->stack_last.p - func > p->maxstacksize + 4))
    return NULL;
  setobj2s(L, func, f);
  setobj2s(L, func + 1, p1);
  setobj2s(L, func + 2, p2);
  if (p3 != NULL) setobj2s(L, func + 3, p3);
  L->top.p = func + 3 + (p3 != NULL);
  if (!luaJ_mutated("t1.mm.count")) L->nCcalls++;
  ci->u.l.jitret = (void *)luaJ_h_mmpost;
  /* ('nres' is for a frame that is closing variables: this one is not) */
  ci->u2.nres = cast_int((char *)cont - (char *)ci_func(ci)->p->jit_entry);
  nci->func.p = func;
  nci->callstatus = 1 + (p3 == NULL);  /* nresults + 1 */
  nci->top.p = func + 1 + p->maxstacksize;
  L->ci = nci;
  return nci;
}


/* the same for the iterator, a Lua function, of a TFORCALL: its arguments are in
   place above 'func' (L->top after them), and its results come there */
CallInfo *luaJ_h_tforframe (lua_State *L, CallInfo *ci, StkId func,
                            int nresults, void *cont) {
  CallInfo *nci;
  L->top.p = func;
  nci = luaJ_mmframe(L, ci, s2v(func), s2v(func + 1), s2v(func + 2), NULL, cont);
  if (nci != NULL) nci->callstatus = cast_uint(nresults + 1);
  L->top.p = func + 3;
  return nci;
}


/* comparisons: the metamethod's result decides about the JMP after them */
#define ISCMP(i)	(GET_OPCODE(i) >= OP_EQ && GET_OPCODE(i) <= OP_GEI)

/* the metamethod called for the current instruction of L->ci returned */
static void mmfinish (lua_State *L) {
  CallInfo *ci = L->ci;
  const Instruction *pc = ci->u.l.savedpc - 1;
  if (!luaJ_mutated("t1.mm.uncount")) L->nCcalls--;
  if (GET_OPCODE(*pc) == OP_MMBIN) {  /* the usual one, inline */
    L->top.p--;
    setobjs2s(L, ci->func.p + 1 + GETARG_A(pc[-1]), L->top.p);
  }
  else luaV_finishOp(L);  /* (nothing for a TFORCALL) */
}

/* the same in compiled code */
uintptr_t luaJ_h_mmpost (lua_State *L, CallInfo *ci, StkId base) {
  JitCont k;
  const Instruction *pc = ci->u.l.savedpc - 1;
  mmfinish(L);
  UNUSED(base);
  k = (JitCont)((char *)ci_func(ci)->p->jit_entry + ci->u2.nres);
  if (ISCMP(*pc) && !luaJ_mutated("t1.mm.cmppost"))  /* its jump, or not */
    k = (JitCont)luaJ_pcaddr(ci_func(ci)->p, pcRel(ci->u.l.savedpc, ci_func(ci)->p) + 1);
  { __attribute__((musttail)) return k(L, ci, ci->func.p + 1); }
}

/* a Lua function returned to 'ci', and compiled code does not go on: was it
   a metamethod called by 'luaJ_mmframe'? */
void luaJ_mmreturned (lua_State *L, CallInfo *ci) {
  if (ci->u.l.jitret == (void *)luaJ_h_mmpost && !luaJ_mutated("t1.mm.interp")) {
    const Instruction *pc = ci->u.l.savedpc;
    mmfinish(L);
    ci->u.l.jitret = NULL;
    if (GET_OPCODE(pc[-1]) == OP_TFORCALL && !luaJ_mutated("t1.mm.tforloop"))
      /* do the TFORLOOP too, which no hook sees after a TFORCALL */
      ci->u.l.savedpc = pc + 1 - (ttisnil(s2v(ci->func.p + 4 + GETARG_A(*pc)))
                                  ? 0 : GETARG_Bx(*pc));
    if (ISCMP(pc[-1]) && ci->u.l.savedpc == pc && !luaJ_mutated("t1.mm.cmpjump"))
      ci->u.l.savedpc = pc + 1 + GETARG_sJ(*pc);  /* (nor the JMP of these) */
  }
  if (l_unlikely(L->hookmask)) luaJ_halfmade(L, ci);
}

/* bit of 'callstatus': 'luaJ_mmunwind' saw this frame, and all below it */
#define CIST_MMSEEN	(CIST_FIN << 1)

/* the C frames of coroutine 'L' below L->ci are gone (after an error), or
   about to go (a yield) */
void luaJ_mmunwind (lua_State *L) {
  CallInfo *ci = L->ci;
  if (G(L)->jit == NULL || luaJ_mutated("t1.mm.unwind")) return;
  for (; ci != &L->base_ci && !(ci->callstatus & CIST_MMSEEN);
       ci = ci->previous) {
    CallInfo *pci = ci->previous;
    if (isLua(ci) && isLua(pci) && pci->u.l.jitret == (void *)luaJ_h_mmpost)
      ci->callstatus |= CIST_FRESH;
    ci->callstatus |= CIST_MMSEEN;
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
      CallInfo *nci = luaJ_mmframe(L, ci, tm, t, key, NULL, cont);
      if (nci == NULL) luaV_finishget(L, t, key, val, tag);  /* (ends there) */
      return nci;
    }
    t = tm;
    luaV_fastget(t, key, s2v(val), luaH_get, tag);
    if (!tagisempty(tag)) return NULL;
  }
  luaG_runerror(L, "'__index' chain too long; possible loop");
}

/* the frame of the '__newindex' function for t[key] = val, 't' a table with a
   metatable and without 'key'; NULL if 'luaV_finishset' has to do it */
CallInfo *luaJ_mmset (lua_State *L, CallInfo *ci, const TValue *t,
                      const TValue *key, const TValue *val, void *cont) {
  const TValue *tm = fasttm(L, hvalue(t)->metatable, TM_NEWINDEX);
  return (tm == NULL) ? NULL : luaJ_mmframe(L, ci, tm, t, key, val, cont);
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
  nci = luaJ_mmframe(L, ci, tm, p1, p2, NULL, cont);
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
    { JIT_CONTINUE((JitCont)ci_func(nci)->p->jit_entry, luaJ_h_mmslow,
                   nci, nci->func.p + 1, NULL); }
  if (luaJ_trapped(L, ci)) return (uintptr_t)ci | J_INTERP;  /* 'Protect' */
  { JIT_CONTINUE((JitCont)cont, luaJ_h_mmslow, ci, ci->func.p + 1, NULL); }
}

#endif
