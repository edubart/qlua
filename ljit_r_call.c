/*
** $Id: ljit_r_call.c $
** Copy-and-patch JIT: CALL family selector and helpers (normal ABI)
** See Copyright Notice in lua.h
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
#include "lvm.h"

#include "ljit_emit.h"
#include "ljit_stencils.h"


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
** 'pcall' (lbaselib.c) in its frame, without the C API; in a coroutine it
** takes the usual way, which needs no handler.
*/
static void callfirst (lua_State *L, void *ud) {
  luaD_callnoyield(L, L->ci->func.p + 2, LUA_MULTRET);
  UNUSED(ud);
}

/* 'pcall' in its frame, with the function in place: calls 'f' */
static int protect (lua_State *L, Pfunc f, void *ud) {
  StkId func = L->ci->func.p;
  if (l_unlikely(luaD_pcall(L, f, ud, savestack(L, func + 2), 0) != LUA_OK)) {
    setbfvalue(s2v(L->top.p));  /* false and the message, as 'finishpcall' */
    setobjs2s(L, L->top.p + 1, L->top.p - 1);
    L->top.p += 2;
    return 2;
  }
  adjustresults(L, LUA_MULTRET);
  return cast_int(L->top.p - (L->ci->func.p + 1));
}

static int fastpcall (lua_State *L) {
  StkId func = L->ci->func.p + 1, o = L->top.p;
  int n;
  if (!ok("pcall.ny", !yieldable(L)) || !ok("pcall.arg", o > func))
    return luaJ_pcall(L);
  lua_lock(L);
  for (L->top.p++; o > func; o--) setobjs2s(L, o, o - 1);
  setbtvalue(s2v(func));  /* first result if no errors */
  n = protect(L, callfirst, NULL);
  lua_unlock(L);
  return n;
}


/*
** An inlined 'pcall' that its region leaves.  It called the function where the
** arguments were ('ljit_r_tr.c', 'trypcall'); now that one moves to where 'pcall'
** has it, with all it called (n / 2 slots; n % 2: it did a tail call), and both
** get their frames.  'base': its R[0] in the region; 'fsize': of its frame, in
** bytes.  There are no pointers to these slots: a function that needs its
** upvalues closed is not inlined.
*/
void luaJ_h_pushpcall (lua_State *L, CallInfo *ci, StkId base, int n,
                       l_uint32 fsize) {
  CallInfo *nci = ci->next, *fci = nci->next;
  StkId func = base - 1;
  memmove(func + 1, func, cast_sizet(n / 2) * sizeof(StackValue));
  setbtvalue(s2v(func));  /* first result if no errors */
  setfvalue(s2v(func - 1), luaJ_pcall);
  if (!luaJ_mutated("t2.pcall.top")) L->top.p++;  /* (if an open instruction left it) */
  nci->func.p = func - 1;  /* (its callstatus: 'tr_pushpc') */
  nci->u.c.k = NULL; nci->u.c.old_errfunc = 0; nci->u.c.ctx = 0;
  nci->top.p = func + 1 + LUA_MINSTACK;
  fci->func.p = func + 1;
  fci->callstatus = (LUA_MULTRET + 1) | CIST_FRESH |
                    (n % 2 && !luaJ_mutated("t2.pcall.tail") ? CIST_TAIL : 0);
  fci->top.p = (StkId)((char *)(func + 2) + fsize);
  L->ci = fci;
}

/* the rest of what 'pcall' called, from the frame 'ci' on ('luaV_execute' leaves
   the first one, which is CIST_FRESH).  'inc': C calls that this counts as */
typedef struct Rest { CallInfo *ci; l_uint32 inc; } Rest;
static void callrest (lua_State *L, void *ud) {
  const Rest r = *(const Rest *)ud;
  L->ci = r.ci;
  if (!luaJ_mutated("t2.pcall.count")) L->nCcalls += r.inc;
  luaV_execute(L, r.ci);
}

/* that, under 'pci', which is made as 'pcall' has it (in a coroutine: as
   'lua_pcallk' does); returns the number of results */
static __attribute__((noinline))  /* (its 'r' must not live in a tail call) */
int runrest (lua_State *L, CallInfo *pci, CallInfo *ci, l_uint32 mm) {
  Rest r;
  int yields = yieldable(L);
  r.ci = ci;
  r.inc = (yields ? 1 : nyci) + mm;
  L->ci = pci;
  if (!yields) return protect(L, callrest, &r);
  pci->u.c.k = luaJ_finishpcall;
  pci->u2.funcidx = cast_int(savestack(L, pci->func.p + 2));
  pci->u.c.old_errfunc = L->errfunc;
  L->errfunc = 0;
  setoah(pci, L->allowhook);
  pci->callstatus |= CIST_YPCALL;
  callrest(L, &r);
  pci->callstatus &= ~CIST_YPCALL;
  L->errfunc = pci->u.c.old_errfunc;
  adjustresults(L, LUA_MULTRET);
  return cast_int(L->top.p - (pci->func.p + 1));
}

/*
** The region was left there: 'ci' is the innermost frame, its savedpc set.  The
** rest runs as 'pcall' runs it, and compiled code goes on after the call.
** Metamethods in between count already ('luaJ_mmframe'), but not after an error.
*/
uintptr_t luaJ_h_pcallrest (lua_State *L, CallInfo *ci, StkId base, StkId ra,
                            int n, void *post) {
  CallInfo *pci = ci->previous;
  l_uint32 mm = 0, old;
  JitCont k;
  UNUSED(ra); UNUSED(post);
  for (; isLua(pci); pci = pci->previous)
    mm += (pci->u.l.jitret == (void *)luaJ_h_mmpost &&
           !luaJ_mutated("t2.pcall.mm"));
  old = L->nCcalls -= mm;
  n = runrest(L, pci, ci, mm);
  L->nCcalls = old;
  luaD_poscall(L, pci, n);
  ci = pci->previous;
  if (!luaJ_mutated("t2.pcall.poll") && luaJ_trapped(L, ci))
    return (uintptr_t)ci | J_INTERP;
  base = pci->func.p + 1;  /* (its results are from 'func' on) */
  k = (JitCont)ci->u.l.jitret;
  { JIT_CONTINUE(k, luaJ_h_pcallrest, ci, base, NULL, 0, NULL); }
}


/*
** The C function at 'func' with the arguments up to L->top, its fast version
** (ljit_r_lib.c) if it has one: where its results are, the last below L->top;
** or NULL, with nothing done, when it needs 'luaD_precall'.
*/
l_sinline StkId callc (lua_State *L, CallInfo *ci, StkId func, int nresults) {
  CallInfo *nci;
  lua_CFunction f;
  int n;
  if (ttislcf(s2v(func))) {
    f = fvalue(s2v(func));
    if (luaJ_libcall(L, ci, func, f, nresults)) return func;
  }
  else if (ttisCclosure(s2v(func))) f = clCvalue(s2v(func))->f;
  else return NULL;
  if ((nci = cframe(L, func, nresults)) == NULL) return NULL;
  lua_unlock(L);
  n = (f == luaJ_pcall) ? fastpcall(L) : (*f)(L);
  lua_lock(L);
  api_checknelems(L, n);
  if (!ok("ccall.hook", L->hookmask == 0) ||
      !ok("ccall.tbc", !(nci->callstatus & CIST_TBC)))
    luaD_poscall(L, nci, n);
  else {
    luaJ_moveres(L, nci->func.p, n, nresults);
    L->ci = ci;
  }
  return nci->func.p;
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
  StkId res;
  if (ttislcf(s2v(ra)) && fvalue(s2v(ra)) == luaJ_yield && coyield(L, ra, nresults))
    return (uintptr_t)ci | J_DONE;
  if ((res = callc(L, ci, ra, nresults)) == NULL) {
    ptrdiff_t ra_ = savestack(L, ra);
    CallInfo *nci = luaD_precall(L, ra, nresults);
    if (nci != NULL) {  /* Lua function */
      k = (JitCont)ci_func(nci)->p->jit_entry;
      if (k == NULL) return (uintptr_t)nci | J_CALL;
      { JIT_CONTINUE(k, luaJ_h_callslow, nci, nci->func.p + 1, NULL, 0, NULL); }
    }
    res = restorestack(L, ra_);
  }
  /* C function: done */
  k = (JitCont)post;
  /* 'updatetrap' (lvm.c OP_CALL); with hooks, the interpreter goes on at
     the next instruction (savedpc, set by the CALL: J_INTERP as the exit
     stub X1 would do) */
  if (!luaJ_mutated("t1.call.cpoll") && luaJ_trapped(L, ci))
    return (uintptr_t)ci | J_INTERP;
  /* POST takes the callee's base: R[A] + 1 (see CALL__post) */
  base = res + 1;
  { JIT_CONTINUE(k, luaJ_h_callslow, ci, base, NULL, 0, NULL); }
}


/*
** OP_TAILCALL (lvm.c) slow path, TAIL-called by the TAILCALL stencils
** (JIT_PN, see 'luaJ_h_callslow'); savedpc and L->top already set,
** 'b' is the number of arguments + 1, 'nparams1' is C; upvalues are closed.
** A Lua callee
** (its frame replaced 'ci') continues at its prologue (or the driver
** runs it: J_CALL); after a C function the caller is finished and control
** goes back to its caller, as JIT_RETURNTO does.
*/
uintptr_t luaJ_h_tailslow (lua_State *L, CallInfo *ci, StkId base, StkId ra,
                           int b, int nparams1) {
  int n;
  StkId res;
  JitCont r;
  /* delta is virtual 'func' - real 'func' (vararg functions) */
  int delta = (nparams1) ? ci->u.l.nextraargs + nparams1 : 0;
  lua_assert(L->tbclist.p < ci->func.p + 1);  /* no pending tbc variables */
  if ((res = callc(L, ci, ra, LUA_MULTRET)) != NULL)
    n = cast_int(L->top.p - res);
  else if ((n = luaD_pretailcall(L, ci, ra, b, delta)) < 0) {  /* Lua function? */
    JitCont entry = (JitCont)ci_func(ci)->p->jit_entry;
    base = ci->func.p + 1;
    if (entry != NULL)
      { JIT_CONTINUE(entry, luaJ_h_tailslow, ci, base, NULL, 0, 0); }
    return (uintptr_t)ci | J_CALL;
  }
  ci->func.p -= delta;  /* restore 'func' (if vararg) */
  if (l_likely(L->hookmask == 0)) {  /* finish caller */
    luaJ_moveres(L, ci->func.p, n, get_nresults(ci->callstatus));
    L->ci = ci->previous;
  }
  else luaD_poscall(L, ci, n);
  res = ci->func.p;  /* where its results went */
  if (ci->callstatus & CIST_FRESH)
    return (uintptr_t)ci | J_DONE;  /* end of this driver's frame */
  ci = ci->previous;
  if (l_unlikely(L->hookmask) &&  /* 'updatetrap': interpreter goes on */
      !luaJ_mutated("t1.tail.hook")) {  /* cases/call_tail_hook.lua */
    luaJ_mmreturned(L, ci);
    return (uintptr_t)ci | J_CONT;
  }
  /* JIT_RETURNTO */
  r = (JitCont)ci->u.l.jitret;
  base = res + 1;  /* POST takes the result slot + 1 (CALL__post) */
  if (r != NULL)  /* compiled caller: after its CALL */
    { JIT_CONTINUE(r, luaJ_h_tailslow, ci, base, NULL, 0, 0); }
  return (uintptr_t)ci | J_CONT;  /* interpreted caller */
}


/*
** OP_RETURN (lvm.c), savedpc already set; 'n' is B - 1.
*/
static void doreturn (lua_State *L, CallInfo *ci, StkId ra, int n,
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
** interpreter (J_CONT with hooks on: trap = 1).
*/
uintptr_t luaJ_h_rethook (lua_State *L, CallInfo *ci, StkId base, StkId ra,
                          int n, int nparams1) {
  UNUSED(base);
  doreturn(L, ci, ra, n, nparams1, 0);
  if (ci->callstatus & CIST_FRESH)
    return (uintptr_t)ci | (uintptr_t)J_DONE;
  luaJ_mmreturned(L, ci->previous);
  return (uintptr_t)ci->previous | (uintptr_t)J_CONT;
}


/*
** OP_RETURN with something to close, TAIL-called too.  A hook may have run in
** 'luaD_poscall', or have been set by a '__close' (call_tail_hook.lua).
*/
uintptr_t luaJ_h_retclose (lua_State *L, CallInfo *ci, StkId base, StkId ra,
                           int n, int nparams1) {
  JitCont r;
  doreturn(L, ci, ra, n, nparams1, 1);
  if (ci->callstatus & CIST_FRESH)
    return (uintptr_t)ci | J_DONE;
  base = ci->func.p + 1;  /* (its results are from 'func' on) */
  ci = ci->previous;
  if (l_unlikely(L->hookmask) && !luaJ_mutated("t1.ret.closehook"))
    luaJ_mmreturned(L, ci);
  else if ((r = (JitCont)ci->u.l.jitret) != NULL)  /* JIT_RETURNTO */
    { JIT_CONTINUE(r, luaJ_h_retclose, ci, base, NULL, 0, 0); }
  return (uintptr_t)ci | J_CONT;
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
    case OP_VARARG: {
      Instruction n = luaJ_instr(J, pc + 1);
      if (GETARG_k(i)) return JIT_ST_NONE;
      if (GETARG_C(i) == 0 && GET_OPCODE(n) == OP_CALL && GETARG_B(n) == 0 &&
          GETARG_A(n) + 2 == GETARG_A(i) && GETARG_C(n) == 2 &&
          luaJ_select_intr(J, pc + 1) == JIT_ST_CALL__isel0)
        return JIT_ST_VARARG__sel;
      return JIT_ST_VARARG__hid;
    }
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
      switch (GETARG_B(i) + (GETARG_C(i) ? 1000 : 0) + (GETARG_k(i) ? 2000 : 0)) {
        case 3: return JIT_ST_RETURN__2;
        case 4: return JIT_ST_RETURN__3;
        case 1002: return JIT_ST_RETURN__va1;
        case 2001: return JIT_ST_RETURN__k0;
        case 2002: return JIT_ST_RETURN__k1;
        default: return GETARG_k(i) ? JIT_ST_NONE : JIT_ST_RETURN__simple;
      }
    default:
      return JIT_ST_NONE;
  }
}

#endif
