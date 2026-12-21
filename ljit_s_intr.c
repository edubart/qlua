/*
** $Id: ljit_s_intr.c $
** Copy-and-patch JIT: CALL variants computing standard-library functions
** inline (string.sub, string.char, type, select)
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
LUAI_FUNC int luaJ_type (lua_State *L);
LUAI_FUNC int luaJ_select (lua_State *L);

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
** would not grow the stack and 'next_ci' would not allocate (without
** them the place of a "stack overflow" error and the memory count
** differ from stock: cases/call_intr_stackci.lua).
*/
#define INTR_GUARD(fn,top)  \
  (INTR_OK && ttislcf(f) &&  \
   (fvalue(f) == (lua_CFunction)JIT_FNADDR(fn) ||  \
    JIT_MUTATED("t1.intrs.ident")) &&  \
   (L->hookmask == 0 || JIT_MUTATED("t1.intrs.hook")) &&  \
   (ci->next != NULL || JIT_MUTATED("t1.intrs.ci")) &&  \
   (L->stack_last.p - (top) > LUA_MINSTACK || JIT_MUTATED("t1.intrs.stack")))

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
** L->top = ra + 1 as after a C call, and the library's push also left in
** the dead slot 'top' (= ra + B), where debug.getlocal sees it as a
** "(temporary)" from a later callee (cases/call_intr_deadslots.lua).
*/
LUAJ_HELPER TString *luaJ_h_intrstr (lua_State *L, const char *s, size_t l);
LUAJ_HELPER TString *luaJ_h_intrchar (lua_State *L, int c);
LUAJ_HELPER TString *luaJ_h_intrtype (lua_State *L, int t);

#define INTR_RESULT(ts)  \
  if ((ts) == NULL) goto slow;  \
  setsvalue2s(L, top, ts);  \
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
      /* the library's buffer placeholder (a light userdata) stays
         above its result (luaL_buffinit, luaL_pushresult) */
      if (r != NULL) { setpvalue(s2v(top + 1), (void *)L); }
      INTR_RESULT(r)
    }
  }
 slow: ;
  INTR_SLOW
}


/*
** 'type(v)' (luaB_type of lbaselib.c) with one argument: the type name
** that 'lua_pushstring(L, lua_typename(L, t))' pushes, through the same
** string cache ('luaJ_h_intrtype'; NULL when its GC check would act).
*/
JIT_STENCIL(CALL__itype) {
  INTR_PRE
  if (INTR_GUARD(luaJ_type, top)) {
    TString *r = luaJ_h_intrtype(L, ttype(s2v(ra + 1)));
    INTR_RESULT(r)
  }
 slow: ;
  INTR_SLOW
}


/*
** 'select(n, ...)' (luaB_select of lbaselib.c) with one result: a string
** first argument starting with '#' gives the number of the other
** arguments; an integer 'n' (negative: from the end; 1 <= n after the
** adjustment, else the library raises) gives argument n + 1, or nil when
** the library returns no value.  Anything else (floats, coercions,
** errors) takes the real call.  'select' has no GC point.  B == 0: the
** arguments end at L->top (set by the VARARG or call before, I3).
*/
#define SELECT_BODY(b0)  \
  StkId ra = JIT_RA;  \
  TValue *f = s2v(ra);  \
  StkId top = (b0) ? L->top.p : (StkId)((char *)ra + JIT_U32(RB));  \
  if (!(b0)) L->top.p = top;  \
  JIT_SAVEPC();  \
  ci->u.l.jitret = INTR_RETADDR;  \
  if (INTR_GUARD(luaJ_select, top)) {  \
    lua_Integer n;  /* number of arguments */  \
    if (b0) n = top - (ra + 1);  \
    else {  /* B - 1 (opaque: no 'B-1' relocation) */  \
      n = (lua_Integer)JIT_U32(B);  \
      __asm__("" : "+r"(n));  \
      n--;  \
    }  \
    TValue *sel = s2v(ra + 1);  \
    if (n >= 1 || JIT_MUTATED("t1.intrs.sel.none")) {  \
      if ((ttisstring(sel) || JIT_MUTATED("t1.intrs.sel.str")) &&  \
          (getstr(tsvalue(sel))[0] == '#' ||  \
           JIT_MUTATED("t1.intrs.sel.hash"))) {  \
        setivalue(s2v(top), n - 1);  /* the library's push */  \
        setivalue(f, n - 1);  \
        L->top.p = ra + 1;  \
        JIT_NEXT();  \
      }  \
      else if (ttisinteger(sel) || JIT_MUTATED("t1.intrs.sel.int")) {  \
        lua_Integer i = ivalue(sel);  \
        if (i < 0) i = n + i;  \
        else if (i > n) i = n;  \
        if (1 <= i || JIT_MUTATED("t1.intrs.sel.range")) {  \
          if (i < n) { setobjs2s(L, ra, ra + 1 + i); }  \
          else { setnilvalue(f); }  /* no value, adjusted to one */  \
          L->top.p = ra + 1;  \
          JIT_NEXT();  \
        }  \
      }  \
    }  \
  }  \
  INTR_SLOW

JIT_STENCIL(CALL__isel) {
  SELECT_BODY(0)
}

JIT_STENCIL(CALL__isel0) {
  SELECT_BODY(1)
}
