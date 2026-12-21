/*
** $Id: ljit_s_call.h $
** Copy-and-patch JIT: the CALL stencil body, shared by ljit_s_call.c and
** ljit_s_rec.c (CALL__rec falls back to it).  Stencil sources only.
** See Copyright Notice in lua.h
*/

#ifndef ljit_s_call_h
#define ljit_s_call_h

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
  /* a compiled callee returns straight to the next instruction (CONT):  \
     RETURN* checked the hooks, so nothing is left to poll; the C-call  \
     path below goes through POST, which polls */  \
  ci->u.l.jitret = JIT_ADDR(CONT);  \
  if (CALL_FASTOK && jit_likely(ttisLclosure(f))) {  \
    Proto *p;  \
    if ((self) && clLvalue(f) == clLvalue(s2v(base - 1))) {  \
      /* self call: the callee is this very prototype (compiled, this  \
         code), so its frame size is FSIZE and, as the selector checked  \
         that the call passes at least numparams arguments, it starts  \
         at pc 0 (I21) */  \
      CallInfo *nci = ci->next;  \
      if (jit_likely(nci != NULL &&  \
          (char *)top + JIT_U32(FSIZE) < (char *)L->stack_last.p)) {  \
        nci->func.p = ra;  \
        nci->callstatus = (l_uint32)JIT_U32(CALLST);  /* nresults + 1 */  \
        nci->top.p = (StkId)((char *)(ra + 1) + JIT_U32(FSIZE));  \
        L->ci = nci;  \
        ci = nci;  \
        base = ra + 1;  \
        JIT_GOTO(ENTRY0);  \
      }  \
    }  \
    p = clLvalue(f)->p;  \
    void *entry = p->jit_entry;  \
    CallInfo *nci = ci->next;  \
    StkId ntop = ra + 1 + p->maxstacksize;  \
    /* 'checkstackp(L, fsize)': top + fsize < stack_last */  \
    if (jit_likely(entry != NULL && nci != NULL &&  \
        top + p->maxstacksize < L->stack_last.p)) {  \
      /* inline 'luaD_precall' + 'prepCallInfo' ('savedpc' is dead until  \
         compiled code sets it, I1; the prologue sets it before its hook  \
         exit) */  \
      nci->func.p = ra;  \
      nci->callstatus = (l_uint32)JIT_U32(CALLST);  /* nresults + 1 */  \
      nci->top.p = ntop;  \
      L->ci = nci;  \
      ci = nci;  \
      base = ra + 1;  \
      /* no missing parameters: skip the prologue (I21) */  \
      if (!(b0) && jit_likely(p->numparams < (int)JIT_U32(B)))  \
        JIT_JUMP((char *)entry + JIT_U32(ESKIP));  \
      JIT_JUMP(entry);  /* completes missing parameters */  \
    }  \
  }  \
  CALL_FAST_C;  /* intrinsics (CALL__intr1) */  \
  /* slow path tail-called (not called), so the stencil needs no frame */ \
  JIT_MUSTTAIL return luaJ_h_callslow(L, ci, base, ra,  \
                        (int)JIT_U32(NRES) - 1, JIT_ADDR(POST));


#endif
