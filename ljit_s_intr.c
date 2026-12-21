/*
** $Id: ljit_s_intr.c $
** Copy-and-patch JIT: CALL variants computing standard-library functions
** inline (string.sub, string.char)
** See Copyright Notice in lua.h
**
** Selected by 'luaJ_select_intr' (ljit_r_intr.c) for CALLs whose callee
** was loaded under the function's name (a layout choice only: every
** variant is correct for any callee).  Each one checks the IDENTITY of
** the light C function in the callee slot (exported by lstrlib.c),
** that hooks are off, the argument types, that the real call would not
** need a new CallInfo nor grow the stack (precallC), and that the
** garbage collector would not run (the real call runs luaC_checkGC inside
** the C function's frame, where a finalizer sees it in tracebacks): then
** the result is computed exactly as the library computes it.  Anything
** else takes the real call ('luaJ_h_callslow'), so that errors,
** coercions and GC steps come from the library itself.
*/

#define ljit_s_intr_c

#include "ljit_stencil.h"


LUAJ_HELPER JIT_PN uintptr_t luaJ_h_callslow (lua_State *L, CallInfo *ci,
                                              StkId base, StkId ra,
                                              int nresults, void *post);

LUAI_FUNC int luaJ_str_sub (lua_State *L);
LUAI_FUNC int luaJ_str_char (lua_State *L);

/* address of external function 'f' (RIP-relative, like JIT_ADDR) */
#define JIT_FNADDR(f)	({ void *v_;  \
	__asm__("leaq %c1(%%rip), %0" : "=r"(v_) : "i"(f)); v_; })

#if defined(HARDSTACKTESTS)
#define INTR_OK		0	/* precall moves the stack at every call */
#else
#define INTR_OK		1
#endif

/*
** Guards common to every intrinsic: 'fn' is the callee, 'top' the
** call's L->top (ra + B).  precallC: 'checkstackp(L, LUA_MINSTACK)'
** would not grow the stack and 'next_ci' would not allocate.  These two
** have no mutation point: without them only memory accounting changes
** (no CallInfo allocated: GC timing, which differs between builds
** anyway) or, for the stack, the place of a "stack overflow" error at
** the full stack, which no case can reach in reasonable time (a scratch
** test showed the mutant failing there).
*/
#define INTR_GUARD(fn,top)  \
  (INTR_OK && ttislcf(f) &&  \
   (fvalue(f) == (lua_CFunction)JIT_FNADDR(fn) ||  \
    JIT_MUTATED("t1.intrs.ident")) &&  \
   (L->hookmask == 0 || JIT_MUTATED("t1.intrs.hook")) &&  \
   ci->next != NULL && L->stack_last.p - (top) > LUA_MINSTACK)

/* where a compiled Lua callee returns: the same as a plain CALL (see
   CALL_RETADDR in ljit_s_call.c: POST, entered with base = R[A] + 1) */
#if !defined(JIT_ABL_NORETBASE)
#define INTR_RETADDR	JIT_ADDR(POST)
#else
#define INTR_RETADDR	JIT_ADDR(CONT)
#endif

/* the CALL's state (savedpc for memory errors; L->top covers the
   arguments; the return point for a Lua callee reached through the
   real call) and the real call */
#define INTR_PRE  \
  StkId ra = JIT_RA;  \
  TValue *f = s2v(ra);  \
  StkId top = (StkId)((char *)ra + JIT_U32(RB));  \
  L->top.p = top;  \
  JIT_SAVEPC();  \
  ci->u.l.jitret = INTR_RETADDR;

#define INTR_SLOW  \
  JIT_MUSTTAIL return luaJ_h_callslow(L, ci, base, ra,  \
                        (int)JIT_U32(NRES) - 1, JIT_ADDR(POST));

/*
** The result string, created by 'luaJ_h_intrstr' (ljit_r_intr.c): NULL
** when the GC would run now; then the real call does it all again (a
** short string is found interned: no allocation, so the debt is the
** same) and runs the step in its own frame.  Otherwise one result,
** L->top = ra + 1 as after a C call.
*/
LUAJ_HELPER TString *luaJ_h_intrstr (lua_State *L, const char *s, size_t l);
LUAJ_HELPER TString *luaJ_h_intrchar (lua_State *L, int c);

#define INTR_RESULT(ts)  \
  if ((ts) == NULL) goto slow;  \
  setsvalue2s(L, ra, ts);  \
  L->top.p = ra + 1;  \
  JIT_POLL(X1);  \
  JIT_NEXT();


/*
** 'string.sub(s, i [, j])' (str_sub of lstrlib.c) with a string and
** integer positions, when the result is a short string.  'nargs' is 2
** or 3 (B - 1).
*/
#define SUB_BODY(nargs)  \
  INTR_PRE  \
  if (INTR_GUARD(luaJ_str_sub, top)) {  \
    TValue *sv = s2v(ra + 1), *iv = s2v(ra + 2), *jv = s2v(ra + 3);  \
    if ((ttisstring(sv) || JIT_MUTATED("t1.intrs.sub.str")) &&  \
        (ttisinteger(iv) || JIT_MUTATED("t1.intrs.sub.i")) &&  \
        ((nargs) == 2 || ttisinteger(jv) ||  \
         JIT_MUTATED("t1.intrs.sub.j"))) {  \
      TString *ts = tsvalue(sv);  \
      size_t l = tsslen(ts);  \
      lua_Integer pos = ivalue(iv);  \
      lua_Integer epos = ((nargs) == 2) ? -1 : ivalue(jv);  \
      size_t start, end;  \
      /* 'posrelatI' */  \
      if (pos > 0) start = (size_t)pos;  \
      else if (pos == 0) start = 1;  \
      else if (pos < -(lua_Integer)l) start = 1;  \
      else start = l + (size_t)pos + 1;  \
      /* 'getendpos' */  \
      if (epos > (lua_Integer)l) end = l;  \
      else if (epos >= 0) end = (size_t)epos;  \
      else if (epos < -(lua_Integer)l) end = 0;  \
      else end = l + (size_t)epos + 1;  \
      if (start > end)  /* 'lua_pushliteral(L, "")': the same string */  \
        start = 1, end = 0;  \
      /* (long results: luaJ_h_intrstr's fallback would allocate twice;  \
         no mutation point: only memory accounting would change) */  \
      if ((end - start) + 1 <= LUAI_MAXSHORTLEN) {  \
        TString *r = luaJ_h_intrstr(L, getstr(ts) + start - 1,  \
                                    (end - start) + 1);  \
        INTR_RESULT(r)  \
      }  \
    }  \
  }  \
 slow: ;  \
  INTR_SLOW

JIT_STENCIL(CALL__isub2) {
  SUB_BODY(2)
}

JIT_STENCIL(CALL__isub3) {
  SUB_BODY(3)
}


/*
** 'string.char(c)' (str_char of lstrlib.c) with one integer in [0, 255]
** (anything else raises in the library: real call).
*/
JIT_STENCIL(CALL__ichar) {
  INTR_PRE
  if (INTR_GUARD(luaJ_str_char, top)) {
    TValue *cv = s2v(ra + 1);
    if ((ttisinteger(cv) || JIT_MUTATED("t1.intrs.char.int")) &&
        ((lua_Unsigned)ivalue(cv) <= (lua_Unsigned)UCHAR_MAX ||
         JIT_MUTATED("t1.intrs.char.range"))) {
      TString *r = luaJ_h_intrchar(L, (int)ivalue(cv));
      INTR_RESULT(r)
    }
  }
 slow: ;
  INTR_SLOW
}
