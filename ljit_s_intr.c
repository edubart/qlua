/*
** $Id: ljit_s_intr.c $
** Copy-and-patch JIT: CALL variants computing standard-library functions
** inline (string.sub, string.char, string.byte, type, select, and the
** math library's pure numeric functions)
** See Copyright Notice in lua.h
**
** Selected by 'luaJ_select_intr' (ljit_r_intr.c) for CALLs whose callee
** was loaded under the function's name (a layout choice only: every
** variant is correct for any callee).  Each one checks the IDENTITY of
** the light C function in the callee slot (exported by lstrlib.c,
** lbaselib.c, or found by name in lmathlib.c's registration array),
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

LUAI_FUNC int luaJ_str_byte (lua_State *L);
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
#define INTR_GUARD(fn,top)  jit_likely(INTR_GUARD_(fn,top))
#define INTR_GUARD_(fn,top)  \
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
#if defined(JIT_T2MODE)
#define INTR_PRE  \
  StkId ra = JIT_RA;  \
  TValue *f = s2v(ra);  \
  StkId top = (StkId)((char *)ra + JIT_U32(RB));
#define INTR_SLOW	JIT_GOTO(X0);
#else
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
#endif

/*
** (Both guards are 'likely': the builtin's path is the stencil's hot
** part, the real call its cold part.)
** The identity guard of the math builtins: the callee is the function
** registered under the builtin's name in lmathlib.c's 'mathlib' array
** (hole CFN, patched by the emitter: 'luaJ_intr_cfn', ljit_r_intr.c),
** plus the other guards of INTR_GUARD.  One mutation point for each
** function's identity, shared ones for the others.
*/
#define MATH_GUARD(name,top)  jit_likely(MATH_GUARD_(name,top))
#define MATH_GUARD_(name,top)  \
  (INTR_OK && ttislcf(f) &&  \
   (fvalue(f) == (lua_CFunction)JIT_U64(CFN) ||  \
    JIT_MUTATED("t1.im." name ".id")) &&  \
   (L->hookmask == 0 || JIT_MUTATED("t1.im.hook")) &&  \
   (ci->next != NULL || JIT_MUTATED("t1.im.ci")) &&  \
   (L->stack_last.p - (top) > LUA_MINSTACK || JIT_MUTATED("t1.im.stack")))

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


#if !defined(JIT_T2MODE)
/*
** 'string.sub(s, i [, j])' (str_sub of lstrlib.c) with a string and
** integer positions, when the result is a short string.  'nargs' is 2
** or 3 (B - 1).  (INTR_GUARD_, without 'likely': its work ends in a call,
** which ljitgen puts in the cold part anyway, and the hint made GCC
** compute start - 1 apart, two more instructions on every call.)
*/
#define SUB_BODY(nargs)  \
  INTR_PRE  \
  if (INTR_GUARD_(luaJ_str_sub, top)) {  \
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


#endif
/*
** 'string.byte(s, i)' (str_byte of lstrlib.c) with a string and an
** integer: the byte at position i (negative: from the end), pushed at
** 'top', or nil when out of range (no value, adjusted to one result).
** Anything else (coercions, floats) takes the real call.  No GC point.
*/
JIT_STENCIL(CALL__ibyte) {
  INTR_PRE
  if (jit_likely(INTR_OK && ttislcf(f) &&
      (L->hookmask == 0 || JIT_MUTATED("t1.intr.byte.hook")) &&
      (fvalue(f) == (lua_CFunction)JIT_FNADDR(luaJ_str_byte) ||
       JIT_MUTATED("t1.intr.byte.ident")) &&
      (ci->next != NULL || JIT_MUTATED("t1.intr.byte.ci")) &&
      (L->stack_last.p - top > LUA_MINSTACK ||
       JIT_MUTATED("t1.intr.byte.stack")))) {
    TValue *sv = s2v(ra + 1), *iv = s2v(ra + 2);
    if ((ttisstring(sv) || JIT_MUTATED("t1.intr.byte.strtype")) &&
        (ttisinteger(iv) || JIT_MUTATED("t1.intr.byte.inttype"))) {
      TString *ts = tsvalue(sv);
      size_t len = tsslen(ts);
      lua_Integer pi = ivalue(iv);
      /* 'posrelatI' and 'getendpos' agree on one position or none */
      size_t k = (pi >= 0) ? (size_t)pi : len + (size_t)pi + 1;
      if (k - 1 < len) {  /* one value, pushed at 'top' */
        setivalue(s2v(top), cast_uchar(getstr(ts)[k - 1]));
        setobj(L, f, s2v(top));
      }
      else { setnilvalue(f); }  /* no value, adjusted to one */
      L->top.p = ra + 1;
      JIT_NEXT();
    }
  }
  INTR_SLOW
}


#if !defined(JIT_T2MODE)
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
LUAJ_HELPER TString *luaJ_h_intrmtype (lua_State *L, int isint);

JIT_STENCIL(CALL__itype) {
  INTR_PRE
#if !defined(JIT_ABL_NOMISC)
  if (INTR_GUARD(luaJ_type, top)) {
    TString *r = luaJ_h_intrtype(L, ttype(s2v(ra + 1)));
    INTR_RESULT(r)
  }
#endif
#if !defined(JIT_ABL_NOMATH)
  /* 'math.type(x)' (math_type of lmathlib.c), the same name: a number
     gives "integer" or "float" ('lua_pushstring', a GC point:
     'luaJ_h_intrmtype'), any other value fail (nil, no GC point) */
  if (MATH_GUARD("type", top)) {
    TValue *x = s2v(ra + 1);
    if (ttisnumber(x) || JIT_MUTATED("t1.im.type.num")) {
      TString *r = luaJ_h_intrmtype(L, ttisinteger(x));
      INTR_RESULT(r)
    }
    setnilvalue(s2v(top));  /* luaL_pushfail */
    setnilvalue(f);
    L->top.p = ra + 1;
    JIT_NEXT();
  }
#endif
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


#endif
/*
** {======================================================
** The math library (lmathlib.c): functions whose result is a pure
** function of numeric arguments, with the arity the selector checked.
** Each computes exactly what the C function computes when every argument
** is a number (an integer converted as 'luaL_checknumber' does, result
** subtype as the library's push), stores what the C function pushed in
** the dead slot 'top' (= R[A] + B), and takes the real call for anything
** else (strings, other types: the library's coercions and errors).  No
** GC point (pushed numbers, booleans and nil do not check the GC).
** -DJIT_ABL_NOMATH builds without them.
** =======================================================
*/

#if !defined(JIT_ABL_NOMATH)

#include <math.h>

#define MATH_BEGIN(name)  \
  INTR_PRE  \
  if (MATH_GUARD(name, top)) {  \
    TValue *x = s2v(ra + 1);  \
    TValue *y = s2v(ra + 2);  \
    (void)y;

#define MATH_END  \
  }  \
  goto slow;  /* (no warning when no test jumps there) */  \
 slow: ;  \
  INTR_SLOW  \
 done:  \
  L->top.p = ra + 1;  \
  JIT_NEXT();

/* the result: in R[A] and, as the library's push, in the dead slot */
#define MATH_RETI(v)  \
  { lua_Integer r_ = (v);  \
    setivalue(s2v(top), r_); setivalue(f, r_); goto done; }
#define MATH_RETF(v)  \
  { lua_Number r_ = (v);  \
    setfltvalue(s2v(top), r_); setfltvalue(f, r_); goto done; }

/* 'luaL_checknumber' of a number 'v' into 'd'; others take the call */
#define MATH_TONUM(v,d,m)  \
  if (jit_likely(ttisfloat(v))) d = fltvalue(v);  \
  else if (ttisinteger(v)) d = cast_num(ivalue(v));  \
  else if (JIT_MUTATED(m)) d = fltvalue(v);  \
  else goto slow;

/* 'lua_numbertointeger' range: [-2^63, 2^63) (false for NaN) */
#define MATH_FITS(d)  \
  ((d) >= (lua_Number)LUA_MININTEGER && (d) < -(lua_Number)LUA_MININTEGER)


/* math.floor(x): an integer is its own floor (lua_settop: no push);
   a float 'pushnumint(floor(x))': out of the integer range (or NaN) the
   result is a float (real call) */
JIT_STENCIL(CALL__mfloor) {
  MATH_BEGIN("floor")
    if (ttisinteger(x)) { setivalue(f, ivalue(x)); goto done; }
    if (ttisfloat(x) || JIT_MUTATED("t1.im.floor.num")) {
      lua_Number d = fltvalue(x);
      if (MATH_FITS(d) || JIT_MUTATED("t1.im.floor.range")) {
        lua_Integer n = (lua_Integer)d;  /* truncation */
        if ((lua_Number)n > d) n--;  /* negative non-integral */
        MATH_RETI(n)
      }
    }
  MATH_END
}

/* math.ceil(x), the same with 'ceil' */
JIT_STENCIL(CALL__mceil) {
  MATH_BEGIN("ceil")
    if (ttisinteger(x)) { setivalue(f, ivalue(x)); goto done; }
    if (ttisfloat(x) || JIT_MUTATED("t1.im.ceil.num")) {
      lua_Number d = fltvalue(x);
      if (MATH_FITS(d) || JIT_MUTATED("t1.im.ceil.range")) {
        lua_Integer n = (lua_Integer)d;  /* truncation */
        if ((lua_Number)n < d) n++;  /* positive non-integral */
        MATH_RETI(n)
      }
    }
  MATH_END
}

/* math.abs(x): wrapping negation of an integer; fabs of a float */
JIT_STENCIL(CALL__mabs) {
  MATH_BEGIN("abs")
    if (ttisinteger(x)) {
      lua_Integer n = ivalue(x);
      if (n < 0) n = (lua_Integer)(0u - (lua_Unsigned)n);
      MATH_RETI(n)
    }
    if (ttisfloat(x) || JIT_MUTATED("t1.im.abs.num"))
      MATH_RETF(__builtin_fabs(fltvalue(x)))
  MATH_END
}

/*
** math.tointeger(x) ('lua_tointegerx' with LUA_FLOORN2I = F2Ieq): an
** integer itself; a float with an exact integer value in range that
** integer, any other float fail (nil).  (The range test is not a
** mutation point: on x86-64 an out-of-range conversion gives
** LUA_MININTEGER, which differs from 'd', so its mutant is equivalent;
** the test is there because the conversion is undefined in C.)
*/
JIT_STENCIL(CALL__mtoint) {
  MATH_BEGIN("tointeger")
    if (ttisinteger(x)) MATH_RETI(ivalue(x))
    if (ttisfloat(x) || JIT_MUTATED("t1.im.tointeger.num")) {
      lua_Number d = fltvalue(x);
      if (MATH_FITS(d)) {
        lua_Integer n = (lua_Integer)d;
        if ((lua_Number)n == d) MATH_RETI(n)
      }
      setnilvalue(s2v(top));  /* luaL_pushfail */
      setnilvalue(f);
      goto done;
    }
  MATH_END
}

/* one-argument functions of a float: 'lua_pushnumber(L, l_mathop(fn)(
   luaL_checknumber(L, 1)))'; math.atan(y) is atan2(y, 1) (the default
   of 'luaL_optnumber(L, 2, 1)'), math.log(x) is log(x) */
#define MATH_FLT1(st,name,expr)  \
JIT_STENCIL(st) {  \
  MATH_BEGIN(name)  \
    lua_Number d;  \
    MATH_TONUM(x, d, "t1.im." name ".num")  \
    MATH_RETF(expr)  \
  MATH_END  \
}

MATH_FLT1(CALL__msqrt, "sqrt", __builtin_sqrt(d))
#if !defined(JIT_T2MODE)
MATH_FLT1(CALL__msin, "sin", sin(d))
MATH_FLT1(CALL__mcos, "cos", cos(d))
MATH_FLT1(CALL__mtan, "tan", tan(d))
MATH_FLT1(CALL__masin, "asin", asin(d))
MATH_FLT1(CALL__macos, "acos", acos(d))
MATH_FLT1(CALL__matan, "atan", atan2(d, 1))
MATH_FLT1(CALL__mexp, "exp", exp(d))
MATH_FLT1(CALL__mlog, "log", log(d))
#endif


/*
** math.min(x, y) / math.max(x, y) (math_min / math_max with two
** arguments): 'lua_compare(L, i, imin, LUA_OPLT)' resp. 'lua_compare(L,
** imax, i, LUA_OPLT)', so the FIRST minimal (maximal) argument, NaN
** never replacing nor replaced, and 'lua_pushvalue' of it with its own
** subtype.  Mixed integer/float pairs through luaV_lessthan (LTnum, no
** metamethods for numbers, cannot raise).  Not numbers: the real call
** (strings compare there; others raise from the C function).
*/
#if defined(JIT_T2MODE)
#define MATH_MIXEDLT(r,lt)	{ r = NULL; goto slow; }
#else
#define MATH_MIXEDLT(r,lt)	r = luaV_lessthan(L, lt##L, lt##R) ? lt##W : lt##K;
#endif
#define MATH_MINMAX(st,name,lt)  \
JIT_STENCIL(st) {  \
  MATH_BEGIN(name)  \
    const TValue *a = x, *b = y, *r;  \
    (void)a; (void)b;  \
    if (ttisinteger(x) && ttisinteger(y))  \
      r = (ivalue(lt##L) < ivalue(lt##R)) ? lt##W : lt##K;  \
    else if (ttisfloat(x) && ttisfloat(y))  \
      r = (fltvalue(lt##L) < fltvalue(lt##R)) ? lt##W : lt##K;  \
    else if ((ttisnumber(x) && ttisnumber(y)) ||  \
             JIT_MUTATED("t1.im." name ".num"))  \
      MATH_MIXEDLT(r, lt)  \
    else goto slow;  \
    setobj(L, s2v(top), r);  \
    setobj(L, f, r);  \
    goto done;  \
  MATH_END  \
}

/* min: y < x ? y : x;  max: x < y ? y : x */
#define MIN_L	b
#define MIN_R	a
#define MIN_W	b
#define MIN_K	a
#define MAX_L	a
#define MAX_R	b
#define MAX_W	b
#define MAX_K	a
MATH_MINMAX(CALL__mmin, "min", MIN_)
MATH_MINMAX(CALL__mmax, "max", MAX_)


/*
** math.fmod(a, b) (math_fmod): two integers give the C remainder (the
** divisors 0, an error in the library: real call, and -1, 0 to avoid
** the overflow); any other pair of numbers fmod of the floats.
*/
JIT_STENCIL(CALL__mfmod) {
  MATH_BEGIN("fmod")
    lua_Number na, nb;
    if (ttisinteger(x) && ttisinteger(y)) {
      lua_Integer d = ivalue(y);
      if ((lua_Unsigned)d + 1u <= 1u) {  /* special cases: -1 or 0 */
        if (d == 0 && !JIT_MUTATED("t1.im.fmod.zero"))
          goto slow;  /* "bad argument #2 to 'fmod' (zero)" */
        MATH_RETI(0)
      }
      MATH_RETI(ivalue(x) % d)
    }
#if defined(JIT_T2MODE)
    (void)na; (void)nb; goto slow;
#else
    MATH_TONUM(x, na, "t1.im.fmod.num")
    MATH_TONUM(y, nb, "t1.im.fmod.num")
    MATH_RETF(fmod(na, nb))
#endif
  MATH_END
}


/* math.ult(m, n) of two integers (floats with an integer value convert
   in 'luaL_checkinteger': real call) */
JIT_STENCIL(CALL__mult) {
  MATH_BEGIN("ult")
    if ((ttisinteger(x) && ttisinteger(y)) || JIT_MUTATED("t1.im.ult.int")) {
      if ((lua_Unsigned)ivalue(x) < (lua_Unsigned)ivalue(y)) {
        setbtvalue(s2v(top)); setbtvalue(f);
      }
      else { setbfvalue(s2v(top)); setbfvalue(f); }
      goto done;
    }
  MATH_END
}

#endif

/* }====================================================== */
