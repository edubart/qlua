/*
** $Id: ljit_s_call.c $
** Copy-and-patch JIT: CALL family stencils
** See Copyright Notice in lua.h
**
** Owns: CALL (POST companion CALL__post, jitret), TAILCALL, RETURN, RETURN0,
** RETURN1, VARARGPREP, VARARG, GETVARG (5.5 vararg opcodes).  JMP and
** EXTRAARG stay with the core (ljit_s_core.c / ljit.c).
** Helpers and the selector live in ljit_r_call.c.  See the family
** author guide at the top of ljit_stencil.h.
**
** Call protocol (stackless): a compiled CALL to a
** compiled Lua function does the work of 'luaD_precall' inline, stores
** the address of its return point (POST) in 'ci->u.l.jitret' and
** jumps to the callee's prologue ('Proto.jit_entry') with ci = callee,
** base = callee base.  Every other case (C functions, __call, uncompiled
** callees, stack or CallInfo growth) is tail-called into
** 'luaJ_h_callslow' ('luaD_precall'): a C function is done when it
** returns (the helper polls the trap, then POST), a Lua callee goes
** back to the driver (J_CALL).  RETURN* do 'luaD_poscall' and continue
** in the caller through its 'jitret' (the CALL's POST companion, entered
** with base = the result slot + 1, see CALL__post; no trap poll
** needed: with hooks on RETURN* go back to the driver, RET_WITHHOOK; NULL
** when the caller is interpreted: J_CONT), or leave the driver (J_DONE)
** for CIST_FRESH frames.
*/

#define ljit_s_call_c

#include "ljit_stencil.h"


/*
** Return protocol.  A compiled CALL stores in 'jitret' the address of its POST
** companion (CALL__post), and every return path jumps there with 'ci' =
** the caller and 'base' = the result slot + 1 (the returning frame's
** 'func' + 1, i.e. its own 'base' in RETURN0/RETURN1, I4); POST turns it
** into the caller's base without a load: base - 1 - A.  This takes the
** two dependent loads ci->previous->func off the path from a return to
** the caller's next instruction.  C functions (luaJ_h_callslow) poll
** the trap themselves and enter POST the same way.
*/


/*
** Continue in the caller 'pci' after the frame 'ci', with callstatus 'cs',
** returned (luaD_poscall done, L->ci already the caller): label 'ret' of
** lvm.c.  'res1' is the result slot + 1, which POST takes.
*/
#define JIT_RETURNTO(cs,pci,res1)  \
  { void *r_;  \
    if ((cs) & CIST_FRESH)  \
      JIT_EXIT(J_DONE);  /* end of this driver's frame */  \
    base = (res1);  \
    ci = (pci);  \
    r_ = ci->u.l.jitret;  \
    if (jit_likely(r_ != NULL))  \
      JIT_JUMP(r_);  /* compiled caller: right after its CALL */  \
    JIT_EXIT(J_CONT); }  /* interpreted caller */


/*
** OP_CALL.  'b0' tells whether B == 0 (arguments up to L->top).
*/
#define CALL_BODY(b0)  \
  StkId ra = JIT_RA;  \
  TValue *f = s2v(ra);  \
  StkId top = (b0) ? L->top.p : (StkId)JIT_PLUS(ra, RB);  \
  if (!(b0))  \
    L->top.p = top;  /* ra + b */  \
  JIT_SAVEPC();  \
  /* a compiled callee returns to POST: RETURN* checked the hooks, so  \
     nothing is left to poll; after a C function luaJ_h_callslow polls */  \
  ci->u.l.jitret = JIT_ADDR(POST);  \
  if (JIT_CALLSOK && jit_likely(ttisLclosure(f))) {  \
    Proto *p = clLvalue(f)->p;  \
    void *entry = p->jit_entry;  \
    CallInfo *nci = ci->next;  \
    StkId ntop = ra + 1 + p->maxstacksize;  \
    /* 'checkstackp(L, fsize)': top + fsize < stack_last */  \
    if (jit_likely(entry != NULL && nci != NULL &&  \
        (top + p->maxstacksize < L->stack_last.p ||  \
         JIT_MUTATED("t1.call.stack")))) {  \
      /* inline 'luaD_precall' + 'prepCallInfo' ('savedpc' is dead until  \
         compiled code sets it, I1); the prologue completes missing  \
         parameters and tests the hooks */  \
      nci->func.p = ra;  \
      JIT_SETU32(nci->callstatus, CALLST);  /* nresults + 1 */  \
      nci->top.p = ntop;  \
      L->ci = nci;  \
      ci = nci;  \
      base = ra + 1;  \
      JIT_JUMP(entry);  \
    }  \
  }  \
  /* slow path tail-called (not called), so the stencil needs no frame */ \
  JIT_TAILHELPER(luaJ_h_callslow)(L, ci, base, ra,  \
                        (int)JIT_U32(C) - 1, JIT_ADDR(POST));

JIT_STENCIL(CALL) {
  CALL_BODY(0)
}


JIT_STENCIL(CALL__b0) {
  CALL_BODY(1)
}


/*
** Return point of every CALL ('jitret' and the C-function path of
** 'luaJ_h_callslow'), laid out right after the CALL and falling into the
** next instruction: entered with 'ci' = this frame and 'base' = R[A] + 1
** (where the callee's results start), it restores this frame's base.
** No trap poll: RETURN* test the hooks before returning and
** 'luaJ_h_callslow' polls after a C function.  Never JIT_GOTO(POST) with
** this frame's base.
*/
JIT_STENCIL(CALL__post) {
  base = (StkId)((char *)base - JIT_U32(RA)) - 1;
  JIT_NEXT();
}


/*
** OP_TAILCALL.  Fast path (compiled Lua callee, room on the stack): 'luaD_pretailcall' inline, then jump to the
** callee's prologue, which finds no missing parameters and checks hooks.
** Everything else is TAIL-called into 'luaJ_h_tailslow' (no frame here).
*/
/* (raises nothing and leaves the stack; L->top above all variables, as there) */
#define CLOSEUPVALS()  \
  if (L->openupval != NULL && uplevel(L->openupval) >= base &&  \
      !JIT_MUTATED("t1.ret.upval")) {  \
    StkId top_ = L->top.p;  \
    L->top.p = ci->top.p;  \
    luaF_closeupval(L, base);  \
    L->top.p = top_;  \
  }

#define TAILCALL_BODY(b0)  \
  StkId ra = JIT_RA;  \
  TValue *f = s2v(ra);  \
  int b = (b0) ? (int)(L->top.p - ra) : (int)JIT_U32(B);  \
  if (JIT_U32(K)) { CLOSEUPVALS() }  \
  if (JIT_CALLSOK && jit_likely(ttisLclosure(f))) {  \
    Proto *p = clLvalue(f)->p;  \
    void *entry = p->jit_entry;  \
    int nparams1 = (int)JIT_U32(C);  \
    /* delta is virtual 'func' - real 'func' (vararg functions) */  \
    int delta = (nparams1) ? ci->u.l.nextraargs + nparams1 : 0;  \
    if (jit_likely(entry != NULL &&  \
        (char *)L->stack_last.p - (char *)(ra + b) >  \
        ((ptrdiff_t)p->maxstacksize - delta) *  \
        (ptrdiff_t)sizeof(StackValue))) {  \
      StkId func = ci->func.p - delta;  \
      int i, nfix = p->numparams;  \
      ci->func.p = func;  /* restore 'func' (if vararg) */  \
      for (i = 0; i < b; i++)  /* move down function and arguments */  \
        setobjs2s(L, func + i, ra + i);  \
      for (; b <= nfix; b++)  /* (no mutation point: the 'entry'  \
                                  prologue fills from L->top too) */  \
        setnilvalue(s2v(func + b));  /* complete missing arguments */  \
      ci->top.p = func + 1 + p->maxstacksize;  \
      ci->u.l.savedpc = p->code;  \
      ci->callstatus = (ci->callstatus & ~MAX_CCMT) | CIST_TAIL;  \
      L->top.p = func + b;  \
      base = func + 1;  \
      JIT_JUMP(entry);  \
    }  \
  }  \
  if (!(b0))  \
    L->top.p = ra + b;  \
  JIT_SAVEPC();  \
  JIT_TAILHELPER(luaJ_h_tailslow)(L, ci, base, ra, b, (int)JIT_U32(C));


JIT_STENCIL(TAILCALL) {
  TAILCALL_BODY(0)
}


JIT_STENCIL(TAILCALL__b0) {
  TAILCALL_BODY(1)
}


/*
** The same with B = 'n', where nothing is to be closed and the caller has
** no variable arguments ('func' and 'base' stay): the usual cases.  The
** prologue completes missing arguments, as after a CALL.
*/
#define TAILCALLN(name,atop,n,mut,ntop,move)  \
JIT_STENCIL(TAILCALL__##name) {  \
  StkId ra = JIT_RA, func = base - 1, top = L->top.p; (void)top;  \
  if (JIT_CALLSOK && jit_likely(ttisLclosure(s2v(ra)))) {  \
    Proto *p = clLvalue(s2v(ra))->p;  \
    void *entry = p->jit_entry;  \
    if (jit_likely(entry != NULL &&  \
                   (atop + p->maxstacksize < L->stack_last.p ||  \
                    JIT_MUTATED(mut)))) {  \
      move  \
      ci->top.p = base + p->maxstacksize;  \
      ci->callstatus = (ci->callstatus & ~MAX_CCMT) | CIST_TAIL;  \
      L->top.p = ntop;  \
      JIT_JUMP(entry);  \
    }  \
  }  \
  L->top.p = atop;  \
  JIT_SAVEPC();  \
  JIT_TAILHELPER(luaJ_h_tailslow)(L, ci, base, ra, (int)(n), 0); }

#define TMOVE(n,i)	if (n > i) setobjs2s(L, func + i, ra + i);
#define TAILCALLB(n)  \
  TAILCALLN(n, ra + n, n, "t1.tailn.stack", func + n,  \
    TMOVE(n, 0) TMOVE(n, 1) TMOVE(n, 2) TMOVE(n, 3))
TAILCALLB(1) TAILCALLB(2) TAILCALLB(3) TAILCALLB(4)
/* and with the arguments up to L->top */
TAILCALLN(v, top, top - ra, "t1.tailv.stack", func,
  do { setobjs2s(L, func, ra); func++; ra++; } while (ra < top);)


/*
** Hooks at a return (I6).  Compiled code runs only with hooks off, so a
** hook seen here was installed asynchronously (a signal) since the last
** poll, or by a __close handler: the interpreter's 'trap' would still be
** 0, and lvm.c's OP_RETURN* do 'luaD_poscall' (which runs the return
** hook) without tracing the RETURN itself, then go on in the caller
** with the trap set.
** RET_WITHHOOK(n,nparams1): the hook path ('n' results; never
** open upvalues), TAIL-called (luaJ_h_rethook, ljit_r_call.c) so that they
** need no stack frame on their hot path.
*/
#define RET_WITHHOOK(n,nparams1)  \
  { JIT_SAVEPC();  \
    JIT_TAILHELPER(luaJ_h_rethook)(L, ci, base, JIT_RA, (n), (nparams1)); }


/* OP_RETURN with nothing to close: the results move as in 'genmoveresults' (ldo.c) */
#define RETURN_SIMPLE()  \
  StkId ra = JIT_RA, res = base - 1;  \
  l_uint32 cs = ci->callstatus;  \
  CallInfo *pci = ci->previous;  \
  int nparams1 = (int)JIT_U32(C);  \
  int n = JIT_U32(B) ? (int)JIT_U32(B) - 1 : (int)(L->top.p - ra);  \
  int i, wanted = get_nresults(cs);  \
  if (jit_unlikely(L->hookmask) && !JIT_MUTATED("t1.retn.hook"))  \
    RET_WITHHOOK(n, nparams1);  \
  if (nparams1 && !JIT_MUTATED("t1.retn.vararg"))  \
    res -= ci->u.l.nextraargs + nparams1;  \
  if (wanted < 0) wanted = n;  \
  for (i = 0; i < wanted && i < n; i++)  \
    setobjs2s(L, res + i, ra + i);  \
  for (; i < wanted && !JIT_MUTATED("t1.retn.nilfill"); i++)  \
    setnilvalue2s(res + i);  \
  L->ci = pci;  /* back to caller */  \
  L->top.p = res + wanted;  \
  JIT_RETURNTO(cs, pci, res + 1);

JIT_STENCIL(RETURN__simple) {
  RETURN_SIMPLE()
}


/*
** OP_RETURN that may have upvalues or variables to close: with variables,
** 'luaJ_h_retclose' does the rest, TAIL-called as above.
*/
#define NOTBC	(L->tbclist.p < base || JIT_MUTATED("t1.ret.tbc"))
#define RETURN_CLOSE()  \
  { JIT_SAVEPC();  \
    JIT_TAILHELPER(luaJ_h_retclose)(L, ci, base, JIT_RA,  \
                                    (int)JIT_U32(B) - 1, (int)JIT_U32(C)); }

JIT_STENCIL(RETURN) {
  if (jit_likely(NOTBC)) {
    CLOSEUPVALS()
    RETURN_SIMPLE()
  }
  RETURN_CLOSE()
}


/* the same with 'n' results in the usual cases: no hooks, and all of them
   wanted, whether the caller asked for 'n' or for any number (0 in
   CIST_NRESULTS; one test for both where n + 1 is one bit).  'res': where they
   go; 'before', 'rest': what comes before and the other cases */
#define RET_ANY(n)	(((n) + 1) & (n) ? 0 : (n) + 1)
#define RET_USUAL(n,fresh)  \
  ((ci->callstatus & (CIST_NRESULTS | fresh) & ~(l_uint32)RET_ANY(n)) ==  \
     (RET_ANY(n) ? 0 : n + 1) &&  \
   (jit_likely(!JIT_ISNZ(L->hookmask)) || JIT_MUTATED("t1.retn.hook")))
#define RET_MOVE(n,res)  \
  { StkId res_ = (res);  \
    if (n > 0) setobjs2s(L, res_, JIT_RA);  \
    if (n > 1) setobjs2s(L, res_ + 1, JIT_RA + 1);  \
    if (n > 2) setobjs2s(L, res_ + 2, JIT_RA + 2);  \
    L->top.p = res_ + n;  \
    L->ci = ci = ci->previous;  \
    base = res_ + 1; }
#define RETURNN(name,n,before,res,rest)  \
JIT_STENCIL(name) {  \
  before  \
  if (jit_likely(RET_USUAL(n, CIST_FRESH))) {  \
    void *r_;  \
    RET_MOVE(n, res)  \
    r_ = ci->u.l.jitret;  \
    if (jit_likely(r_ != NULL))  \
      JIT_JUMP(r_);  /* compiled caller: right after its CALL */  \
    JIT_EXIT(J_CONT);  \
  }  \
  __asm__("" : "+r"(base), "+r"(ci));  /* (nothing from here goes above) */  \
  if (RET_USUAL(n, 0)) {  /* called from C */  \
    RET_MOVE(n, res)  \
    JIT_EXIT(J_DONE);  \
  }  \
  rest }

RETURNN(RETURN0, 0, , base - 1, RETURN_SIMPLE())
RETURNN(RETURN1, 1, , base - 1, RETURN_SIMPLE())
RETURNN(RETURN__2, 2, , base - 1, RETURN_SIMPLE())
RETURNN(RETURN__3, 3, , base - 1, RETURN_SIMPLE())
/* one result of a function with '...' */
RETURNN(RETURN__va1, 1, , base - 1 - (JIT_MUTATED("t1.retn.vararg") ? 0 :
          ci->u.l.nextraargs + (int)JIT_U32(C)), RETURN_SIMPLE())
/* where something may be left to close */
#define RET_CLOSE1	if (jit_unlikely(!NOTBC)) RETURN_CLOSE() CLOSEUPVALS()
RETURNN(RETURN__k0, 0, RET_CLOSE1, base - 1, RETURN_SIMPLE())
RETURNN(RETURN__k1, 1, RET_CLOSE1, base - 1, RETURN_SIMPLE())


/*
** OP_VARARGPREP: 'luaT_adjustvarargs' (moves the frame) plus the call
** hook when the trap is set (I6); the hook case leaves at X1.
*/
JIT_STENCIL(VARARGPREP) {
  JIT_SAVEPC();
  luaJ_h_varargprep(L, ci);
  JIT_RELOADBASE();
  JIT_POLL(X1);
  JIT_NEXT();
}


/*
** VARARGPREP of a function with hidden varargs (no vararg table): when
** the trap is clear and 'luaD_checkstack(L, maxstacksize + 1)' would not
** grow the stack, do 'buildhiddenargs' inline (no error, no GC, no hook
** possible); anything else goes to the full VARARGPREP above.
*/
JIT_STENCIL(VARARGPREP__hid) {
  StkId func = ci->func.p;
  StkId top = L->top.p;  /* >= base + numparams (prologue) */
  if (JIT_CALLSOK && jit_likely(ci->u.l.trap == 0 &&
      (char *)L->stack_last.p - (char *)top >
      (ptrdiff_t)JIT_U32(FSIZE) + (ptrdiff_t)sizeof(StackValue))) {
    StkId lim = JIT_SLOT(NPARAMS);  /* old base + numparams */
    StkId p;
    /* nextra = totalargs - nfixparams */
    ci->u.l.nextraargs = cast_int(top - lim);
    setobjs2s(L, top, func);  /* function after the extra arguments */
    for (p = func + 1; jit_unlikely(p < lim); p++) {  /* fixed parameters */
      setobjs2s(L, top + (p - func), p);
      setnilvalue2s(p);  /* erase original parameter (for GC) */
    }
    /* 'func' now lives after the hidden arguments: func + totalargs + 1
       is the old top */
    ci->top.p += top - func;
    ci->func.p = top;
    L->top.p = top + (lim - func);
    /* vararg parameter (register numparams) is nil, as in
       'luaT_adjustvarargs': the slot holds stale stack contents, visible
       to debug.getlocal and marked by the GC */
    setnilvalue2s(L->top.p);
    base = top + 1;
    JIT_NEXT();
  }
  JIT_SAVEPC();
  luaJ_h_varargprep(L, ci);
  JIT_RELOADBASE();
  JIT_POLL(X1);
  JIT_NEXT();
}


/* OP_VARARG: Protect(luaT_getvarargs(...)) */
JIT_STENCIL(VARARG) {
  JIT_SAVESTATE();
  luaT_getvarargs(L, ci, JIT_RA, (int)JIT_U32(C) - 1,
                  JIT_U32(K) ? (int)JIT_U32(B) : -1);
  JIT_RELOADBASE();
  JIT_POLL(X1);
  JIT_NEXT();
}


/*
** OP_VARARG without a vararg table (k == 0): 'luaT_getvarargs' inline.
** Only C == 0 (all values) can grow the stack ('checkstackp' against
** L->top = ci->top, as Protect left it): that case goes to the helper.
** Pure otherwise: no error, no GC, no hook; then the trap poll of
** 'Protect'.
*/
JIT_STENCIL(VARARG__hid) {
  StkId ra = JIT_RA;
  int nargs = ci->u.l.nextraargs;
  int wanted = (int)JIT_U32(C) - 1;
  StkId src = ci->func.p - nargs;
  int i, touse;
  if (jit_likely(wanted < 0)) {
    if (!JIT_CALLSOK || jit_unlikely((char *)L->stack_last.p - (char *)ci->top.p <=
                     (ptrdiff_t)nargs * (ptrdiff_t)sizeof(StackValue))) {
      JIT_SAVESTATE();
      luaT_getvarargs(L, ci, ra, -1, -1);
      JIT_RELOADBASE();
      JIT_POLL(X1);
      JIT_NEXT();
    }
    touse = wanted = nargs;
    L->top.p = ra + nargs;  /* next instruction will need top */
  }
  else
    touse = (nargs > wanted) ? wanted : nargs;
  for (i = 0; i < touse; i++)
    setobjs2s(L, ra + i, src + i);
  for (; i < wanted && !JIT_MUTATED("t1.vararg.nilfill"); i++)
    setnilvalue2s(ra + i);
  /* lvm.c's 'Protect(luaT_getvarargs(...))' refreshes the trap: an
     asynchronous hook is seen at the next instruction */
  if (!JIT_MUTATED("t1.vararg.poll"))
    JIT_POLL(X1);
  JIT_NEXT();
}


/* OP_GETVARG: pure (no errors, no allocation, no stack movement) */
JIT_STENCIL(GETVARG) {
  luaT_getvararg(ci, JIT_RA, JIT_vRC);
  JIT_NEXT();
}
