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
** the address of its POST companion in 'ci->u.l.jitret' and jumps to the
** callee's prologue ('Proto.jit_entry') with ci = callee, base = callee
** base.  Every other case (C functions, __call, uncompiled callees, stack
** or CallInfo growth) goes through 'luaD_precall': a C function is done
** when it returns (continue at POST), a Lua callee goes back to the
** driver (J_CALL).  RETURN* do 'luaD_poscall' and continue in the caller
** through its 'jitret' (NULL when the caller is interpreted: J_CONT), or
** leave the driver (J_DONE) for CIST_FRESH frames.
*/

#define ljit_s_call_c

#include "ljit_stencil.h"


LUAJ_HELPER int luaJ_h_tailcall (lua_State *L, CallInfo *ci, StkId ra,
                                 int b, int nparams1, int k);
LUAJ_HELPER void luaJ_h_return (lua_State *L, CallInfo *ci, StkId ra,
                                int n, int nparams1, int k);
LUAJ_HELPER void luaJ_h_varargprep (lua_State *L, CallInfo *ci);


/*
** Continue in the caller after the frame 'ci' returned (luaD_poscall
** done, L->ci already the caller): label 'ret' of lvm.c.
*/
#define JIT_RETURNTO()  \
  { CallInfo *pci_;  void *r_;  \
    if (ci->callstatus & CIST_FRESH)  \
      JIT_EXIT(J_DONE);  /* end of this driver's frame */  \
    pci_ = ci->previous;  \
    ci = pci_;  \
    base = ci->func.p + 1;  \
    r_ = ci->u.l.jitret;  \
    if (jit_likely(r_ != NULL))  \
      JIT_JUMP(r_);  /* compiled caller: its CALL's POST */  \
    JIT_EXIT(J_CONT); }  /* interpreted caller */


/*
** OP_CALL.  'b0' tells whether B == 0 (arguments up to L->top).
*/
#if defined(HARDSTACKTESTS)
#define CALL_FASTOK	0	/* precall moves the stack at every call */
#else
#define CALL_FASTOK	1
#endif

#define CALL_BODY(b0)  \
  StkId ra = JIT_RA;  \
  TValue *f = s2v(ra);  \
  CallInfo *nci;  \
  if (!(b0))  \
    L->top.p = (StkId)((char *)ra + JIT_U32(RB));  /* ra + b */  \
  JIT_SAVEPC();  \
  ci->u.l.jitret = JIT_ADDR(POST);  /* callee returns into POST */  \
  if (CALL_FASTOK && jit_likely(ttisLclosure(f))) {  \
    Proto *p = clLvalue(f)->p;  \
    void *entry = p->jit_entry;  \
    nci = ci->next;  \
    if (jit_likely(entry != NULL && nci != NULL &&  \
        (char *)L->stack_last.p - (char *)L->top.p >  \
        (ptrdiff_t)p->maxstacksize * (ptrdiff_t)sizeof(StackValue))) {  \
      /* inline 'luaD_precall' + 'prepCallInfo'; the prologue completes  \
         missing parameters */  \
      nci->func.p = ra;  \
      nci->callstatus = (l_uint32)JIT_U32(CALLST);  /* nresults + 1 */  \
      nci->top.p = ra + 1 + p->maxstacksize;  \
      nci->u.l.savedpc = p->code;  \
      L->ci = nci;  \
      ci = nci;  \
      base = ra + 1;  \
      JIT_JUMP(entry);  \
    }  \
  }  \
  nci = luaD_precall(L, ra, (int)JIT_U32(NRES) - 1);  \
  if (nci == NULL) {  /* C function: done */  \
    JIT_RELOADBASE();  \
    JIT_GOTO(POST);  \
  }  \
  ci = nci;  \
  JIT_EXIT(J_CALL);  /* Lua function without code (or __call etc.) */


JIT_STENCIL(CALL) {
  CALL_BODY(0)
}


JIT_STENCIL(CALL__b0) {
  CALL_BODY(1)
}


/*
** Return point of a CALL in the caller ('ci' is the caller, base already
** reloaded): 'updatetrap'.
*/
JIT_STENCIL(CALL__post) {
  JIT_POLL(X1);
  JIT_NEXT();
}


/*
** OP_TAILCALL: everything up to 'luaD_pretailcall' (and the C-function
** case) in the helper.  A Lua callee reuses 'ci'; its prologue finds no
** missing parameters (pretailcall completed them) and checks hooks.
*/
JIT_STENCIL(TAILCALL) {
  int n;
  JIT_SAVEPC();
  n = luaJ_h_tailcall(L, ci, JIT_RA, (int)JIT_U32(B), (int)JIT_U32(C),
                      (int)JIT_U32(K));
  if (n < 0) {  /* Lua function */
    void *entry = ci_func(ci)->p->jit_entry;
    JIT_RELOADBASE();
    if (jit_likely(entry != NULL))
      JIT_JUMP(entry);
    JIT_EXIT(J_CALL);
  }
  if (jit_unlikely(L->hookmask))  /* 'updatetrap': interpreter goes on */
    { if (ci->callstatus & CIST_FRESH) JIT_EXIT(J_DONE);
      ci = ci->previous; JIT_EXIT(J_CONT); }
  JIT_RETURNTO();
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
  if (jit_unlikely(L->hookmask))  /* set by a __close: interpreter */
    { if (ci->callstatus & CIST_FRESH) JIT_EXIT(J_DONE);
      ci = ci->previous; JIT_EXIT(J_CONT); }
  JIT_RETURNTO();
}


JIT_STENCIL(RETURN0) {
  int nres;
  if (jit_unlikely(L->hookmask))
    JIT_GOTO(X0);
  nres = get_nresults(ci->callstatus);
  L->ci = ci->previous;  /* back to caller */
  L->top.p = base - 1;
  for (; jit_unlikely(nres > 0); nres--)
    setnilvalue(s2v(L->top.p++));  /* all results are nil */
  JIT_RETURNTO();
}


JIT_STENCIL(RETURN1) {
  int nres;
  if (jit_unlikely(L->hookmask))
    JIT_GOTO(X0);
  nres = get_nresults(ci->callstatus);
  L->ci = ci->previous;  /* back to caller */
  if (nres == 0)
    L->top.p = base - 1;  /* asked for no results */
  else {
    setobjs2s(L, base - 1, JIT_RA);  /* at least this result */
    L->top.p = base;
    for (; jit_unlikely(nres > 1); nres--)
      setnilvalue(s2v(L->top.p++));  /* complete missing results */
  }
  JIT_RETURNTO();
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


/* OP_VARARG: Protect(luaT_getvarargs(...)) */
JIT_STENCIL(VARARG) {
  JIT_SAVESTATE();
  luaT_getvarargs(L, ci, JIT_RA, (int)JIT_U32(C) - 1,
                  JIT_U32(K) ? (int)JIT_U32(B) : -1);
  JIT_RELOADBASE();
  JIT_POLL(X1);
  JIT_NEXT();
}


/* OP_GETVARG: pure (no errors, no allocation, no stack movement) */
JIT_STENCIL(GETVARG) {
  luaT_getvararg(ci, JIT_RA, JIT_vRC);
  JIT_NEXT();
}
