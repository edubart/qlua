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
** Call protocol (stackless, design spec section 5): a compiled CALL to a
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
** needed: RETURN* leave through X0 when hooks are on; NULL when the
** caller is interpreted:
** J_CONT), or leave the driver (J_DONE) for CIST_FRESH frames.
*/

#define ljit_s_call_c

#include "ljit_stencil.h"


/*
** Return protocol (switch: build with -DJIT_ABL_NORETBASE for the old
** one).  A compiled CALL stores in 'jitret' the address of its POST
** companion (CALL__post), and every return path jumps there with 'ci' =
** the caller and 'base' = the result slot + 1 (the returning frame's
** 'func' + 1, i.e. its own 'base' in RETURN0/RETURN1, I4); POST turns it
** into the caller's base without a load: base - 1 - A.  This takes the
** two dependent loads ci->previous->func off the path from a return to
** the caller's next instruction.  C functions (luaJ_h_callslow) poll
** the trap themselves and enter POST the same way.
*/
#if !defined(JIT_ABL_NORETBASE)
#define CALL_RETADDR	JIT_ADDR(POST)
#else
#define CALL_RETADDR	JIT_ADDR(CONT)
#endif


LUAJ_HELPER JIT_PN uintptr_t luaJ_h_tailslow (lua_State *L, CallInfo *ci,
                                              StkId base, StkId ra, int b,
                                              int ck);
LUAJ_HELPER void luaJ_h_return (lua_State *L, CallInfo *ci, StkId ra,
                                int n, int nparams1, int k);
LUAJ_HELPER void luaJ_h_varargprep (lua_State *L, CallInfo *ci);


/*
** Continue in the caller after the frame 'ci' returned (luaD_poscall
** done, L->ci already the caller): label 'ret' of lvm.c.
*/
#define JIT_RETURNTO()  JIT_RETURNTO_(ci->callstatus, ci->previous)

/* the same with 'ci->callstatus' and 'ci->previous' already loaded */
#if !defined(JIT_ABL_NORETBASE)
/* POST takes the result slot + 1: 'func' + 1 of the frame that returned
   ('ci', luaD_poscall done: its results start at ci->func) */
#define RET_SETBASE(pci)	(base = ci->func.p + 1, ci = (pci))
/* the same in RETURN0/RETURN1 (no vararg frame: base - 1 is 'func', I4) */
#define RET_SETBASE01(pci)	(ci = (pci))
#else
#define RET_SETBASE(pci)	(ci = (pci), base = ci->func.p + 1)
#define RET_SETBASE01(pci)	RET_SETBASE(pci)
#endif
#define JIT_RETURNTO_(cs,pci)	JIT_RETURNTO_X(cs, pci, RET_SETBASE)
#define JIT_RETURNTO_X(cs,pci,setbase)  \
  { void *r_;  \
    if ((cs) & CIST_FRESH)  \
      JIT_EXIT(J_DONE);  /* end of this driver's frame */  \
    setbase(pci);  \
    r_ = ci->u.l.jitret;  \
    if (jit_likely(r_ != NULL))  \
      JIT_JUMP(r_);  /* compiled caller: right after its CALL */  \
    JIT_EXIT(J_CONT); }  /* interpreted caller */


LUAJ_HELPER JIT_PN uintptr_t luaJ_h_callslow (lua_State *L, CallInfo *ci,
                                              StkId base, StkId ra,
                                              int nresults, void *post);


/*
** OP_CALL.  'b0' tells whether B == 0 (arguments up to L->top).
*/
#if defined(HARDSTACKTESTS)
#define CALL_FASTOK	0	/* precall moves the stack at every call */
#else
#define CALL_FASTOK	1
#endif

#define CALL_BODY(b0)	CALL_BODY_(b0, 0)

#define CALL_BODY_(b0,self)  \
  StkId ra = JIT_RA;  \
  TValue *f = s2v(ra);  \
  StkId top = (b0) ? L->top.p : (StkId)((char *)ra + JIT_U32(RB));  \
  if (!(b0))  \
    L->top.p = top;  /* ra + b */  \
  JIT_SAVEPC();  \
  /* a compiled callee returns to POST (CONT with -DJIT_ABL_NORETBASE):  \
     RETURN* checked the hooks, so nothing is left to poll; after a C  \
     function luaJ_h_callslow polls (or POST does, with the switch) */  \
  ci->u.l.jitret = CALL_RETADDR;  \
  if (CALL_FASTOK && jit_likely(ttisLclosure(f))) {  \
    Proto *p;  \
    if ((self) && clLvalue(f) == clLvalue(s2v(base - 1))) {  \
      /* self call: the callee is this very prototype (compiled, this  \
         code), so its frame size is FSIZE and its prologue is ENTRY */  \
      CallInfo *nci = ci->next;  \
      if (jit_likely(nci != NULL &&  \
          ((char *)top + JIT_U32(FSIZE) < (char *)L->stack_last.p ||  \
           JIT_MUTATED("t1.call.stackself")))) {  \
        nci->func.p = ra;  \
        nci->callstatus = (l_uint32)JIT_U32(CALLST);  /* nresults + 1 */  \
        nci->top.p = (StkId)((char *)(ra + 1) + JIT_U32(FSIZE));  \
        L->ci = nci;  \
        ci = nci;  \
        base = ra + 1;  \
        JIT_GOTO(ENTRY);  \
      }  \
    }  \
    p = clLvalue(f)->p;  \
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
      nci->callstatus = (l_uint32)JIT_U32(CALLST);  /* nresults + 1 */  \
      nci->top.p = ntop;  \
      L->ci = nci;  \
      ci = nci;  \
      base = ra + 1;  \
      JIT_JUMP(entry);  \
    }  \
  }  \
  CALL_FAST_C;  /* intrinsics (CALL__intr1) */  \
  /* slow path tail-called (not called), so the stencil needs no frame */ \
  JIT_MUSTTAIL return luaJ_h_callslow(L, ci, base, ra,  \
                        (int)JIT_U32(NRES) - 1, JIT_ADDR(POST));

#define CALL_FAST_C	((void)0)

JIT_STENCIL(CALL) {
  CALL_BODY(0)
}


/*
** CALL that may call its own prototype (fixed B, checked by the
** selector): when the function value is the running closure (the value
** at base - 1), precall needs nothing from the callee's Proto and the
** jump goes straight to this code's prologue.
*/
JIT_STENCIL(CALL__self) {
  CALL_BODY_(0, 1)
}


/*
** CALL with one argument and one result (B == 2, C == 2): when the
** callee (not a Lua closure) is math.sqrt, math.floor or math.abs
** (recognized by address, see lmathlib.c) and the argument is a number,
** compute the result inline, exactly as the C function would (same
** result type and value; floor of a float outside the integer range
** stays a float: slow path).  Any other argument takes the call, which
** converts or raises the C function's error.  Not with hooks (the call
** hook must run), nor when precallC would allocate a CallInfo or grow
** the stack (INTR_CSTACK).
** Like a C call with one result, it leaves L->top = ra + 1, and what the
** C function pushed in the dead slot 'top' (see ljit_s_intr.c).
*/
LUAI_FUNC int luaJ_math_abs (lua_State *L);
LUAI_FUNC int luaJ_math_floor (lua_State *L);
LUAI_FUNC int luaJ_math_sqrt (lua_State *L);

/* address of external function 'f' (RIP-relative, like JIT_ADDR) */
#define JIT_FNADDR(f)	({ void *v_;  \
	__asm__("leaq %c1(%%rip), %0" : "=r"(v_) : "i"(f)); v_; })

/* precallC: 'next_ci' would not allocate and 'checkstackGCp(L,
   LUA_MINSTACK)' would not grow the stack (cases/call_intr_stackci.lua,
   call_intr_stackovf.lua); one pair of mutation points per stencil */
#define INTR_CSTACK(mci,mstk)  \
  ((ci->next != NULL || JIT_MUTATED(mci)) &&  \
   (L->stack_last.p - top > LUA_MINSTACK || JIT_MUTATED(mstk)))

#undef CALL_FAST_C
#define CALL_FAST_C  \
  if (ttislcf(f) &&  \
      jit_likely(L->hookmask == 0 || JIT_MUTATED("t1.intr.hook")) &&  \
      INTR_CSTACK("t1.intr.ci", "t1.intr.stack")) {  \
    void *fn = (void *)fvalue(f);  \
    TValue *x = s2v(ra + 1);  \
    if (fn == JIT_FNADDR(luaJ_math_sqrt)) {  \
      lua_Number d;  \
      if (ttisfloat(x)) d = fltvalue(x);  \
      else if (ttisinteger(x)) d = cast_num(ivalue(x));  \
      else goto slow;  \
      setfltvalue(f, __builtin_sqrt(d));  \
      setfltvalue(s2v(top), fltvalue(f));  /* the C function's push */  \
    }  \
    else if (fn == JIT_FNADDR(luaJ_math_floor)) {  \
      if (ttisfloat(x)) {  \
        lua_Number d = fltvalue(x);  \
        lua_Integer n;  \
        /* 'lua_numbertointeger(floor(d))' */  \
        if (!(d >= (lua_Number)LUA_MININTEGER &&  \
              d < -(lua_Number)LUA_MININTEGER)) goto slow;  /* or NaN */  \
        n = (lua_Integer)d;  /* truncation */  \
        if ((lua_Number)n > d) n--;  /* negative non-integral */  \
        setivalue(f, n);  \
        setivalue(s2v(top), n);  /* the push ('pushnumint') */  \
      }  \
      else if (ttisinteger(x)) { setivalue(f, ivalue(x)); }  /* no push */  \
      else goto slow;  \
    }  \
    else if (fn == JIT_FNADDR(luaJ_math_abs)) {  \
      if (ttisinteger(x)) {  \
        lua_Integer n = ivalue(x);  \
        if (n < 0) n = (lua_Integer)(0u - (lua_Unsigned)n);  \
        setivalue(f, n);  \
      }  \
      else if (ttisfloat(x)) { setfltvalue(f, __builtin_fabs(fltvalue(x))); }  \
      else goto slow;  \
      setobj(L, s2v(top), f);  /* the push */  \
    }  \
    else goto slow;  \
    L->top.p = ra + 1;  \
    JIT_NEXT();  \
  }  \
  slow:

JIT_STENCIL(CALL__intr1) {
  CALL_BODY(0)
}

/* CALL__intr1 that may call its own prototype (see CALL__self) */
JIT_STENCIL(CALL__intr1self) {
  CALL_BODY_(0, 1)
}

#undef CALL_FAST_C


/*
** CALL with two arguments and one result (B == 3, C == 2): when the
** callee (not a Lua closure) is string.byte (lstrlib.c), the first
** argument a string and the second an integer, compute 'string.byte(s,
** i)' inline: the byte at position i (negative: from the end) or nil
** when out of range (no value, adjusted to one result).  Anything else
** (coercions, floats, hooks) takes the normal call.
*/
LUAI_FUNC int luaJ_str_byte (lua_State *L);

#define CALL_FAST_C  \
  if (ttislcf(f) &&  \
      jit_likely(L->hookmask == 0 || JIT_MUTATED("t1.intr.byte.hook")) &&  \
      (fvalue(f) == (lua_CFunction)JIT_FNADDR(luaJ_str_byte) ||  \
       JIT_MUTATED("t1.intr.byte.ident")) &&  \
      INTR_CSTACK("t1.intr.byte.ci", "t1.intr.byte.stack")) {  \
    TValue *sv = s2v(ra + 1), *iv = s2v(ra + 2);  \
    if ((ttisstring(sv) || JIT_MUTATED("t1.intr.byte.strtype")) &&  \
        (ttisinteger(iv) || JIT_MUTATED("t1.intr.byte.inttype"))) {  \
      TString *ts = tsvalue(sv);  \
      size_t len = tsslen(ts);  \
      lua_Integer pi = ivalue(iv);  \
      /* 'posrelatI' and 'getendpos' agree on one position or none */  \
      size_t k = (pi >= 0) ? (size_t)pi : len + (size_t)pi + 1;  \
      if (k - 1 < len) {  /* one value, pushed at 'top' */  \
        setivalue(s2v(top), cast_uchar(getstr(ts)[k - 1]));  \
        setobj(L, f, s2v(top));  \
      }  \
      else { setnilvalue(f); }  /* no value, adjusted to one */  \
      L->top.p = ra + 1;  \
      JIT_NEXT();  \
    }  \
  }

JIT_STENCIL(CALL__intr2) {
  CALL_BODY(0)
}

/* CALL__intr2 that may call its own prototype (see CALL__self) */
JIT_STENCIL(CALL__intr2self) {
  CALL_BODY_(0, 1)
}

#undef CALL_FAST_C
#define CALL_FAST_C	((void)0)


JIT_STENCIL(CALL__b0) {
  CALL_BODY(1)
}


#if !defined(JIT_ABL_NORETBASE)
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
#else
/*
** Return point of a CALL to a C function (or an interpreted callee whose
** caller resumes through the pcmap) in the caller ('ci' is the caller,
** base already reloaded): 'updatetrap'.  Compiled Lua callees return to
** CONT instead (see CALL_BODY).
*/
JIT_STENCIL(CALL__post) {
  JIT_POLL(X1);
  JIT_NEXT();
}
#endif


/*
** OP_TAILCALL.  Fast path (compiled Lua callee, no upvalues to close,
** room on the stack): 'luaD_pretailcall' inline, then jump to the
** callee's prologue, which finds no missing parameters and checks hooks.
** Everything else is TAIL-called into 'luaJ_h_tailslow' (no frame here).
*/
#define TAILCALL_BODY(b0)  \
  StkId ra = JIT_RA;  \
  TValue *f = s2v(ra);  \
  int b = (b0) ? (int)(L->top.p - ra) : (int)JIT_U32(B);  \
  if (CALL_FASTOK && jit_likely(ttisLclosure(f) && JIT_U32(K) == 0)) {  \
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
  JIT_MUSTTAIL return luaJ_h_tailslow(L, ci, base, ra, b,  \
                       (int)JIT_U32(C) | ((int)JIT_U32(K) << 8));


JIT_STENCIL(TAILCALL) {
  TAILCALL_BODY(0)
}


JIT_STENCIL(TAILCALL__b0) {
  TAILCALL_BODY(1)
}


/*
** OP_RETURN (general case): 'luaJ_h_return' does everything up to and
** including 'luaD_poscall'.
*/
JIT_STENCIL(RETURN) {
  if (jit_unlikely(L->hookmask))
    JIT_GOTO(X0);  /* the interpreter runs the return hook (I6) */
  JIT_SAVEPC();
  luaJ_h_return(L, ci, JIT_RA, (int)JIT_U32(B) - 1, (int)JIT_U32(C),
                (int)JIT_U32(K));
  if (jit_unlikely(L->hookmask) &&  /* set by a __close: interpreter */
      !JIT_MUTATED("t1.ret.closehook"))  /* cases/call_tail_hook.lua */
    { if (ci->callstatus & CIST_FRESH) JIT_EXIT(J_DONE);
      ci = ci->previous; JIT_EXIT(J_CONT); }
  JIT_RETURNTO();
}


JIT_STENCIL(RETURN0) {
  l_uint32 cs;
  CallInfo *pci;
  int nres;
  if (jit_unlikely(L->hookmask))
    JIT_GOTO(X0);
  cs = ci->callstatus;
  pci = ci->previous;
  nres = get_nresults(cs);
  L->ci = pci;  /* back to caller */
  L->top.p = base - 1;
  for (; jit_unlikely(nres > 0); nres--)
    setnilvalue(s2v(L->top.p++));  /* all results are nil */
  JIT_RETURNTO_X(cs, pci, RET_SETBASE01);
}


JIT_STENCIL(RETURN1) {
  l_uint32 cs;
  CallInfo *pci;
  int nres;
  if (jit_unlikely(L->hookmask))
    JIT_GOTO(X0);
  cs = ci->callstatus;
  pci = ci->previous;
  L->ci = pci;  /* back to caller */
  /* common case in one test: one result wanted, not a fresh frame */
  if (jit_likely((cs & (CIST_NRESULTS | CIST_FRESH)) == 1 + 1)) {
    void *r_;
    setobjs2s(L, base - 1, JIT_RA);
    L->top.p = base;
    ci = pci;
#if defined(JIT_ABL_NORETBASE)
    base = ci->func.p + 1;
#endif  /* else this frame's 'base' is what POST takes */
    r_ = ci->u.l.jitret;
    if (jit_likely(r_ != NULL))
      JIT_JUMP(r_);  /* compiled caller: right after its CALL */
    JIT_EXIT(J_CONT);  /* interpreted caller */
  }
  nres = get_nresults(cs);
  if (nres == 1) {
    setobjs2s(L, base - 1, JIT_RA);
    L->top.p = base;
  }
  else if (nres == 0)
    L->top.p = base - 1;  /* asked for no results */
  else {
    StkId t;
    setobjs2s(L, base - 1, JIT_RA);  /* at least this result */
    t = base;
    for (; nres > 1; nres--)
      setnilvalue(s2v(t++));  /* complete missing results (or MULTRET) */
    L->top.p = t;
  }
  JIT_RETURNTO_X(cs, pci, RET_SETBASE01);
}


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
  if (CALL_FASTOK && jit_likely(ci->u.l.trap == 0 &&
      (char *)L->stack_last.p - (char *)top >
      (ptrdiff_t)JIT_U32(FSIZE) + (ptrdiff_t)sizeof(StackValue))) {
    StkId lim = JIT_SLOT(NPARAMS);  /* old base + numparams */
    StkId p;
    /* nextra = totalargs - nfixparams */
    ci->u.l.nextraargs = cast_int(top - lim);
    setobjs2s(L, top, func);  /* function after the extra arguments */
    for (p = func + 1; p < lim; p++) {  /* fixed parameters */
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
** Pure otherwise: no error, no GC, no hook.
*/
JIT_STENCIL(VARARG__hid) {
  StkId ra = JIT_RA;
  int nargs = ci->u.l.nextraargs;
  int wanted = (int)JIT_U32(C) - 1;
  StkId src = ci->func.p - nargs;
  int i, touse;
  if (wanted < 0) {
    if (!CALL_FASTOK || jit_unlikely((char *)L->stack_last.p - (char *)ci->top.p <=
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
  JIT_NEXT();
}


/* OP_GETVARG: pure (no errors, no allocation, no stack movement) */
JIT_STENCIL(GETVARG) {
  luaT_getvararg(ci, JIT_RA, JIT_vRC);
  JIT_NEXT();
}
