/*
** $Id: ljit_s_intr.c $
** Copy-and-patch JIT: CALL variants computing standard-library functions
** inline (string.sub, string.char, string.byte, type, select, and the
** math library's functions of one number)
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


/*
** Guards common to every intrinsic: 'fn' is the callee, 'top' the
** call's L->top (ra + B).  precallC: 'checkstackp(L, LUA_MINSTACK)'
** would not grow the stack and 'next_ci' would not allocate (without
** them the place of a "stack overflow" error and the memory count
** differ from stock: cases/call_intr_stackci.lua).
*/
#define INTR_GUARD(fn,top)  jit_likely(INTR_GUARD_(fn,top))
#define INTR_GUARD_(fn,top)  \
  (JIT_CALLSOK && ttislcf(f) &&  \
   (fvalue(f) == (lua_CFunction)JIT_FNADDR(fn) ||  \
    JIT_MUTATED("t1.intrs.ident")) &&  \
   (L->hookmask == 0 || JIT_MUTATED("t1.intrs.hook")) &&  \
   (JIT_CI->next != NULL || JIT_MUTATED("t1.intrs.ci")) &&  \
   (L->stack_last.p - (top) > LUA_MINSTACK || JIT_MUTATED("t1.intrs.stack")))

/* the CALL's state (savedpc for memory errors; L->top covers the
   arguments; the return point for a Lua callee reached through the
   real call) and the real call */
#if defined(JIT_T2MODE)
#define INTR_PRE  \
  StkId ra = JIT_RA;  \
  TValue *f = s2v(ra);  \
  StkId top = (StkId)JIT_PLUS(ra, RB);
#define INTR_SLOW	JIT_GOTO(X0);
#else
#define INTR_PRE  \
  StkId ra = JIT_RA;  \
  TValue *f = s2v(ra);  \
  StkId top = (StkId)JIT_PLUS(ra, RB);  \
  L->top.p = top;  \
  JIT_SAVEPC();  \
  ci->u.l.jitret = JIT_ADDR(POST);

#define INTR_SLOW  \
  JIT_TAILHELPER(luaJ_h_callslow)(L, ci, base, ra,  \
                        (int)JIT_U32(C) - 1, JIT_ADDR(POST));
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
  (JIT_CALLSOK && ttislcf(f) &&  \
   (fvalue(f) == (lua_CFunction)JIT_U64(CFN) ||  \
    JIT_MUTATED("t1.im." name ".id")) && MATH_ROOM(top))
#define MATH_ROOM(top)  \
  ((L->hookmask == 0 || JIT_MUTATED("t1.im.hook")) &&  \
   (JIT_CI->next != NULL || JIT_MUTATED("t1.im.ci")) &&  \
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
  if (jit_likely(JIT_CALLSOK && ttislcf(f) &&
      (L->hookmask == 0 || JIT_MUTATED("t1.intr.byte.hook")) &&
      (fvalue(f) == (lua_CFunction)JIT_FNADDR(luaJ_str_byte) ||
       JIT_MUTATED("t1.intr.byte.ident")) &&
      (JIT_CI->next != NULL || JIT_MUTATED("t1.intr.byte.ci")) &&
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

JIT_STENCIL(CALL__itype) {
  INTR_PRE
  if (INTR_GUARD(luaJ_type, top)) {
    TString *r = luaJ_h_intrtype(L, ttype(s2v(ra + 1)));
    INTR_RESULT(r)
  }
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
  StkId top = (b0) ? L->top.p : (StkId)JIT_PLUS(ra, RB);  \
  if (!(b0)) L->top.p = top;  \
  JIT_SAVEPC();  \
  ci->u.l.jitret = JIT_ADDR(POST);  \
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
** The math library (lmathlib.c): functions of one number.  Each computes
** exactly what the C function computes, stores what that pushed in the
** dead slot 'top' (= R[A] + B), and takes the real call for anything else
** (strings, other types: the library's coercions and errors).  No GC point
** (pushed numbers do not check the GC).
** =======================================================
*/


#include <math.h>

#define MATH_BEGIN(name)  \
  INTR_PRE  \
  if (MATH_GUARD(name, top)) {  \
    TValue *x = s2v(ra + 1);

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

/* 'lua_numbertointeger' range: [-2^63, 2^63) (false for NaN) */
#define MATH_FITS(d)  \
  ((d) >= (lua_Number)LUA_MININTEGER && (d) < -(lua_Number)LUA_MININTEGER)


/* math.floor(x), math.ceil(x): an integer is its own floor (lua_settop: no
   push); a float 'pushnumint(floor(x))': out of the integer range (or NaN) the
   result is a float (real call).  'adjust' corrects the truncated 'n' */
#define MATH_ROUND(name,adjust)  \
JIT_STENCIL(CALL__m##name) {  \
  MATH_BEGIN(#name)  \
    if (ttisinteger(x)) { setivalue(f, ivalue(x)); goto done; }  \
    if (ttisfloat(x) || JIT_MUTATED("t1.im." #name ".num")) {  \
      lua_Number d = fltvalue(x);  \
      if (MATH_FITS(d) || JIT_MUTATED("t1.im." #name ".range")) {  \
        lua_Integer n = (lua_Integer)d;  \
        adjust;  \
        MATH_RETI(n)  \
      }  \
    }  \
  MATH_END  \
}
MATH_ROUND(floor, if ((lua_Number)n > d) n--)  /* negative non-integral */
MATH_ROUND(ceil, if ((lua_Number)n < d) n++)  /* positive non-integral */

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

#if !defined(LUA_RAND32)
/*
** 'math.random' without arguments, with an upper limit and with both limits
** (integers; not 'random(0)'): xoshiro256** as in lmathlib.c, on the state in
** the C closure's upvalue.  An empty interval takes the real call, before the
** state has changed.
*/
LUAI_FUNC int luaJ_random (lua_State *L);

static inline __attribute__((always_inline))
lua_Unsigned nextrand (lua_Unsigned *s) {
  lua_Unsigned s0 = s[0], s1 = s[1], s2 = s[2] ^ s0, s3 = s[3] ^ s1;
  lua_Unsigned r = s1 * 5;
  s[0] = s0 ^ s3; s[1] = s1 ^ s2; s[2] = s2 ^ (s1 << 17);
  s[3] = (s3 << 45) | (s3 >> 19);
  return ((r << 7) | (r >> 57)) * 9;
}

#define RANDOM(st,isint,result)  \
JIT_STENCIL(st) {  \
  INTR_PRE  \
  if (jit_likely(JIT_CALLSOK && ttisCclosure(f) &&  \
      (clCvalue(f)->f == (lua_CFunction)JIT_FNADDR(luaJ_random) ||  \
       JIT_MUTATED("t1.im.random.id")) && MATH_ROOM(top))) {  \
    const TValue *u = &clCvalue(f)->upvalue[0];  \
    if (jit_likely(isint) && jit_likely(ttisfulluserdata(u))) {  \
      lua_Unsigned *s = (lua_Unsigned *)(void *)getudatamem(uvalue(u));  \
      result  \
      setobj(L, s2v(top), f);  /* the library's push */  \
      L->top.p = ra + 1;  \
      JIT_NEXT();  \
    }  \
  }  \
 slow: ;  \
  INTR_SLOW  \
}

/* 'I2d': the 53 highest bits */
RANDOM(CALL__mrand0, 1,
  setfltvalue(f, (lua_Number)(lua_Integer)(nextrand(s) >> 11) * 0x1p-53);
  if (0) goto slow;)

/* 'project' into [0, hi - lo] */
#define RANDINT(lo,hi)  \
  lua_Integer lo_ = (lo), hi_ = (hi);  \
  lua_Unsigned n = l_castS2U(hi_) - l_castS2U(lo_), r;  \
  if (jit_unlikely(lo_ > hi_) && !JIT_MUTATED("t1.rand.empty")) goto slow;  \
  /* (the same draws: 'lim' is 0 for one value) */  \
  do r = nextrand(s) & (~(lua_Unsigned)0 >> __builtin_clzll(n | 1)) &  \
         ((n != 0) | JIT_MUTATED("t1.rand.one") ? ~(lua_Unsigned)0 : 0);  \
  while (r > n);  \
  setivalue(f, l_castU2S(r + l_castS2U(lo_)));

RANDOM(CALL__mrand1,
  ttisinteger(s2v(ra + 1)) || JIT_MUTATED("t1.rand.int"),
  RANDINT(1, ivalue(s2v(ra + 1))))
RANDOM(CALL__mrand2,
  (ttisinteger(s2v(ra + 1)) || JIT_MUTATED("t1.rand.int1")) &&
  (ttisinteger(s2v(ra + 2)) || JIT_MUTATED("t1.rand.int2")),
  RANDINT(ivalue(s2v(ra + 1)), ivalue(s2v(ra + 2))))
#endif

/* functions of a float: 'lua_pushnumber(L, l_mathop(fn)(luaL_checknumber(L,
   1)))'; math.atan(y) is atan2(y, 1), math.log(x) is log(x) */
#define MATH_FLT1(st,name,expr)  \
JIT_STENCIL(st) {  \
  MATH_BEGIN(name)  \
    lua_Number d;  \
    if (jit_likely(ttisfloat(x))) d = fltvalue(x);  \
    else if (ttisinteger(x)) d = cast_num(ivalue(x));  \
    else if (JIT_MUTATED("t1.im." name ".num")) d = fltvalue(x);  \
    else goto slow;  \
    MATH_RETF(expr)  \
  MATH_END  \
}

MATH_FLT1(CALL__msqrt, "sqrt", __builtin_sqrt(d))
#if !defined(JIT_T2MODE)
MATH_FLT1(CALL__msin, "sin", sin(d))
MATH_FLT1(CALL__mcos, "cos", cos(d))
MATH_FLT1(CALL__masin, "asin", asin(d))
MATH_FLT1(CALL__matan, "atan", atan2(d, 1))
MATH_FLT1(CALL__mexp, "exp", exp(d))
MATH_FLT1(CALL__mlog, "log", log(d))
#endif


/* }====================================================== */
