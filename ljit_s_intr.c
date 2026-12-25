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
#define INTR_GUARD(fn,top)  jit_likely(  \
  JIT_CALLSOK && ttislcf(f) &&  \
   (fvalue(f) == (lua_CFunction)JIT_FNADDR(fn) ||  \
    JIT_MUTATED("t1.intrs.ident")) &&  \
   CALL_FREE(top))
/* no hook, a CallInfo and stack */
#define CALL_FREE(top)  \
  ((L->hookmask == 0 || JIT_MUTATED("t1.im.hook")) &&  \
   (JIT_CI->next != NULL || JIT_MUTATED("t1.im.ci")) &&  \
   (L->stack_last.p - (top) > LUA_MINSTACK || JIT_MUTATED("t1.im.stack")))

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
#define INTR_PRE	INTR_PRE_((StkId)JIT_PLUS(ra, RB))
#define INTR_PRE_(end)  \
  StkId ra = JIT_RA;  \
  TValue *f = s2v(ra);  \
  StkId top = (end);  \
  L->top.p = top;  \
  JIT_SAVEPC();  \
  ci->u.l.jitret = JIT_ADDR(POST);

#define T2_KEEP(call)	call;

#define INTR_SLOW  \
  JIT_TAILHELPER(luaJ_h_callslow)(L, ci, base, ra,  \
                        (int)JIT_U32(C) - 1, JIT_ADDR(POST));
#endif

/* the end of a guard's block, and the real call */
#define INTR_END  \
  }  \
  goto slow;  /* (no warning when no test jumps there) */  \
 slow: ;  \
  INTR_SLOW

/*
** (Both guards are 'likely': the builtin's path is the stencil's hot
** part, the real call its cold part.)
** The identity guard of the math builtins: the callee is the function
** registered under the builtin's name in lmathlib.c's 'mathlib' array
** (hole CFN, patched by the emitter: 'luaJ_intr_cfn', ljit_r_intr.c),
** plus the other guards of INTR_GUARD.  One mutation point for each
** function's identity, shared ones for the others.
*/
#if defined(JIT_T2MODE)  /* checked before, for the region (see 'memop') */
#define MATH_GUARD(name,top)	((void)f, (void)(top), JIT_CALLSOK)
#define GUARD_(name,istype,fn,top)  \
  ((void)(top), JIT_CALLSOK && (istype) &&  \
   ((fn) == (lua_CFunction)JIT_U64(CFN) || JIT_MUTATED("t2.im.id")))
#else
#define MATH_GUARD(name,top)  jit_likely(MATH_GUARD_(name,top))
#define MATH_GUARD_(name,top)	GUARD_(name, ttislcf(f), fvalue(f), top)
#define GUARD_(name,istype,fn,top)  \
  (JIT_CALLSOK && (istype) &&  \
   ((fn) == (lua_CFunction)JIT_U64(CFN) ||  \
    JIT_MUTATED("t1.im." name ".id")) && CALL_FREE(top))
#endif



/* 'string.sub(s, i [, j])' (str_sub of lstrlib.c) */
JIT_STENCIL(CALL__sub) {
  INTR_PRE
  if (MATH_GUARD("sub", top)) {
    int done;
    T2_KEEP(done = luaJ_h_sub(L, ra, top))
    if (jit_likely(done)) JIT_NEXT();
  }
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
#define SELECT(name,pre)  \
JIT_STENCIL(name) {  \
  pre  \
  if (INTR_GUARD(luaJ_select, top)) {  \
    size_t b = cast_sizet((char *)top - (char *)ra);  \
    __asm__("" : "+r"(b));  /* (no relocation can have an offset) */  \
    lua_Integer n = (lua_Integer)(b / sizeof(StackValue)) - 1;  /* arguments */  \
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
  INTR_SLOW  \
}

SELECT(CALL__isel, INTR_PRE)
#if !defined(JIT_T2MODE)
SELECT(CALL__isel0, INTR_PRE_(L->top.p))
#endif


/*
** The '...' of 'select(n, ...)' with one result, and the CALL after it: only
** the argument asked for is copied, from where the extra arguments are.
*/
JIT_STENCIL(VARARG__sel) {
  StkId ra = JIT_RA;
  TValue *f = s2v(ra - 2);
  const TValue *sel = s2v(ra - 1);
  CallInfo *c = JIT_CI;
  int nx = c->u.l.nextraargs;
  if (INTR_GUARD(luaJ_select, ra + nx)) {
    if (ttisinteger(sel)) {
      lua_Integer i = ivalue(sel);
      if (i < 0) i += nx + 1;
      if (i >= 1 || JIT_MUTATED("t1.vararg.selrange")) {
        if (i <= nx) { setobj(L, f, s2v(c->func.p - nx + (i - 1))); }
        else { setnilvalue(f); }
        JIT_GOTO(SKIP);
      }
    }
    else if (ttisstring(sel) && getstr(tsvalue(sel))[0] == '#') {
      setivalue(f, nx);
      JIT_GOTO(SKIP);
    }
  }
#if defined(JIT_T2MODE)
  JIT_GOTO(X0);
#else
  JIT_SAVESTATE();
  luaT_getvarargs(L, ci, ra, -1, -1);
  JIT_RELOADBASE();
  JIT_POLL(X1);
  JIT_NEXT();
#endif
}


/*
** 'table.insert(t, v)' and 'table.remove(t)' (ltablib.c) of a table without
** a metatable, when the end of its list is found in the array part next to
** the hint, as 'luaH_getn' finds it (same border, same new hint), and an
** insertion has room there.  'e': the length.  No GC point.
*/
#define TAB_BEGIN(name)  \
  INTR_PRE  \
  if (MATH_GUARD(name, top) && jit_likely(ttistable(s2v(ra + 1)))) {  \
    Table *h = hvalue(s2v(ra + 1));  \
    unsigned asize = h->asize, k, e;  \
    /* tag of array key i (1 <= i <= asize) is tags[i] */  \
    lu_byte *tags = cast(lu_byte*, h->array) + sizeof(unsigned) - 1;  \
    if (jit_unlikely(h->metatable != NULL) && !JIT_MUTATED("t1.tab.mt"))  \
      goto slow;  \
    if (jit_unlikely(asize == 0)) goto slow;  \
    k = *lenhint(h);  \
    if (k == 0) k = 1;  \
    if (tagisempty(tags[k])) {  \
      if (k > 1 && tagisempty(tags[k - 1]) && !JIT_MUTATED("t1.tab.prev"))  \
        goto slow;  \
      e = k - 1;  \
    }

#define TAB_NEXT(i)	(k + (i) <= asize && tagisempty(tags[k + (i)]))

JIT_STENCIL(CALL__tinsert) {
  TAB_BEGIN("insert")
    else if (jit_likely(TAB_NEXT(1))) e = k;
    else if (TAB_NEXT(2)) e = k + 1;
    else goto slow;
    {
      const TValue *v = s2v(ra + 2);
      lu_byte tt = rawtt(v);
      Value vv = v->value_;
      *lenhint(h) = e;
      tags[e + 1] = tt; h->array[-1 - (lua_Integer)e] = vv;
      if (!JIT_MUTATED("t1.lib.dead.len"))
        setivalue(s2v(top), (lua_Integer)e);
      L->top.p = ra;
      JIT_BARRIERNEXT(h, tt, vv, "t1.tab.barrier")
    }
  INTR_END
}

#define TREMOVE(name,res)  \
JIT_STENCIL(name) {  \
  TAB_BEGIN("remove")  \
    else if (TAB_NEXT(1)) e = k;  \
    else if (TAB_NEXT(2)) e = k + 1;  \
    else if (k + 1 >= asize && (isdummy(h) || JIT_MUTATED("t1.tab.hash")))  \
      e = asize;  /* (t[k + 1] is there) */  \
    else goto slow;  \
    if (jit_unlikely(e == 0)) goto slow;  /* (it is t[0]) */  \
    {  \
      Value vv = h->array[-(lua_Integer)e];  \
      lu_byte tt = tags[e];  \
      *lenhint(h) = e;  \
      tags[e] = LUA_VNIL;  \
      s2v(top)->value_ = vv; settt_(s2v(top), tt);  \
      if (!JIT_MUTATED("t1.lib.dead.nil")) setnilvalue(s2v(top + 1));  \
      if (res) { f->value_ = vv; settt_(f, tt); }  \
      L->top.p = ra + (res);  \
      JIT_NEXT();  \
    }  \
  INTR_END  \
}
TREMOVE(CALL__tremove, 1)
TREMOVE(CALL__tremove0, 0)


#if defined(JIT_T2MODE)
/*
** Any library function with a fast version (PC1: 'luaJ_libkeep'), for a fixed
** number of arguments and results.  When it refuses for the collector's sake
** tier 1 does the call this time; otherwise the site may be better off without.
*/
JIT_STENCIL(CALL__lib) {
  INTR_PRE
  if (jit_likely(JIT_CALLSOK && ttislcf(f)) &&  /* ('|': one call below) */
      jit_likely((fvalue(f) == (lua_CFunction)JIT_U64(CFN)) |
                 JIT_MUTATED("t2.lib.id"))) {
    int ok;
    L->top.p = top;
    T2_KEEP(ok = luaJ_libfast(L, JIT_CI, ra, (int)JIT_U32(C) - 1,
                              (JitLibFn)JIT_U64(PC1)))
    if (jit_likely(ok)) JIT_NEXT();
    if (G(L)->GCdebt <= 0) JIT_GOTO(X0);
  }
  JIT_GOTO(X1);
}
#endif


/*
** {======================================================
** The math library (lmathlib.c), and what is like it.  Each computes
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
  INTR_END  \
 done:  \
  L->top.p = ra + 1;  \
  JIT_NEXT();

/* the result: in R[A] and, as the library's push, in the dead slot (regions
   leave that one out) */
#if defined(JIT_T2MODE)
#define PUSHED(st)
#else
#define PUSHED(st)	st;
#endif
#define MATH_RETI(v)  \
  { lua_Integer r_ = (v);  \
    PUSHED(setivalue(s2v(top), r_)) setivalue(f, r_); goto done; }
#define MATH_RETF(v)  \
  { lua_Number r_ = (v);  \
    PUSHED(setfltvalue(s2v(top), r_)) setfltvalue(f, r_); goto done; }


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

/*
** Other functions with one result that need no memory (lbaselib.c, lmathlib.c,
** lstrlib.c); 'y' is the second argument.  What the core computes without
** side effects is a call of the core.
*/
#define y	s2v(ra + 2)

#define MATH_RETNIL()  \
  { setnilvalue(s2v(top)); setnilvalue(f); goto done; }
#define MATH_RETB(c)  \
  { int t_ = (c) ? LUA_VTRUE : LUA_VFALSE;  \
    settt_(s2v(top), t_); settt_(f, t_); goto done; }

/*
** 'type(v)' (luaB_type of lbaselib.c) and 'math.type(x)' (math_type of
** lmathlib.c), the same name, with one argument: the string that is pushed, if
** 'lua_pushstring' would collect nothing.
*/
JIT_STENCIL(CALL__itype) {
  INTR_PRE
  const TValue *x = s2v(ra + 1);
  int nm = ttype(x);
  int isty = val_(f).f == (lua_CFunction)JIT_FNADDR(luaJ_type);  /* (if it is one) */
  TString *r;
  if (GUARD_("type", ttislcf(f),
             isty ? (lua_CFunction)JIT_U64(CFN) : val_(f).f, top) &&
      /* (a GC point, as in stock Lua) */
      (!JIT_GCDUE(G(L)) || JIT_MUTATED("t1.intrs.type.gc"))) {
    if (!isty) {  /* 'math.type' */
      if (!ttisnumber(x)) MATH_RETNIL()
      nm = ttisinteger(x) ? NM_INTEGER : NM_FLOAT;
    }
    r = luaJ_name(L, nm);
    setsvalue2s(L, top, r);  /* (the library's push: debug.getlocal sees it) */
    setsvalue2s(L, ra, r);
    goto done;
  MATH_END
}

/* tonumber(x): a number itself (lua_settop: no push) */
JIT_STENCIL(CALL__tonumber) {
  MATH_BEGIN("tonumber")
    if (jit_likely(ttisnumber(x))) { setobj(L, f, x); goto done; }
    if (ttisstring(x)) {
      TString *ts = tsvalue(x);
      size_t n;
      T2_KEEP(n = luaO_str2num(getstr(ts), s2v(top)))
      if (n == tsslen(ts) + 1 || JIT_MUTATED("t1.im.tonumber.len")) {
        setobj(L, f, s2v(top)); goto done;
      }
    }
    MATH_RETNIL()
  MATH_END
}

/* math.tointeger(x); a string may be a numeral: real call */
JIT_STENCIL(CALL__tointeger) {
  MATH_BEGIN("tointeger")
    if (ttisinteger(x)) MATH_RETI(ivalue(x))
    if (ttisfloat(x)) {
      lua_Number d = fltvalue(x);
      if (MATH_FITS(d) &&
          ((lua_Number)(lua_Integer)d == d ||
           JIT_MUTATED("t1.im.tointeger.frac")))
        MATH_RETI((lua_Integer)d)
    }
    else if (ttisstring(x) && !JIT_MUTATED("t1.im.tointeger.str")) goto slow;
    MATH_RETNIL()
  MATH_END
}

JIT_STENCIL(CALL__ult) {
  MATH_BEGIN("ult")
    if ((ttisinteger(x) || JIT_MUTATED("t1.im.ult.x")) &&
        (ttisinteger(y) || JIT_MUTATED("t1.im.ult.y")))
      MATH_RETB(l_castS2U(ivalue(x)) < l_castS2U(ivalue(y)))
  MATH_END
}

/* math.fmod(x, y) of integers; 0 is an error, -1 may overflow.  Of a positive
   float or integer and a float: x - trunc(x / y) * y, rounded once, is exact
   where it is a remainder (else the quotient was rounded) */
JIT_STENCIL(CALL__fmod) {
  MATH_BEGIN("fmod")
    if ((ttisinteger(x) || JIT_MUTATED("t1.im.fmod.x")) &&
        (ttisinteger(y) || JIT_MUTATED("t1.im.fmod.y")) &&
        (l_castS2U(ivalue(y)) + 1u > 1u || JIT_MUTATED("t1.im.fmod.zero")))
      MATH_RETI(ivalue(x) % ivalue(y))
#if defined(__FP_FAST_FMA)  /* (else it is a C function) */
    if (ttisfloat(y) && (ttisfloat(x) || ttisinteger(x))) {
      lua_Number b = fltvalue(y);
      lua_Number a = ttisfloat(x) ? fltvalue(x) : cast_num(ivalue(x));
      lua_Number r = __builtin_fma(-__builtin_floor(a / b), b, a);
      if ((a > 0 && r >= 0 && r < b) || JIT_MUTATED("t1.im.fmod.float"))
        MATH_RETF(r)
    }
#endif
  MATH_END
}

/* rawequal(x, y): 'luaV_rawequalobj', here for two values of one variant that
   are equal when their bits are */
JIT_STENCIL(CALL__rawequal) {
  MATH_BEGIN("rawequal")
    int r;
    if (rawtt(x) == rawtt(y) && !ttisfloat(x) && !ttislngstring(x))
      r = (ttisnil(x) || ttisboolean(x) || val_(x).i == val_(y).i ||
           JIT_MUTATED("t1.im.rawequal.val"));
    else T2_KEEP(r = luaV_rawequalobj(x, y))
    MATH_RETB(r)
  MATH_END
}

/* rawlen(x), and string.len(x) of a string */
#define LENGTH(name,id,table)  \
JIT_STENCIL(name) {  \
  MATH_BEGIN(id)  \
    if (table) {  \
      lua_Unsigned n;  \
      T2_KEEP(n = luaH_getn(L, hvalue(x)))  \
      MATH_RETI(l_castU2S(n))  \
    }  \
    if (ttisstring(x) || JIT_MUTATED("t1.im." id ".str"))  \
      MATH_RETI(cast_st2S(tsslen(tsvalue(x))))  \
  MATH_END  \
}
LENGTH(CALL__rawlen, "rawlen", ttistable(x))
LENGTH(CALL__len, "len", 0)

/* string.byte(x [, y]) with one result: the byte at position 'pos' (negative:
   from the end), or no value */
#define BYTE(name,args,pos)  \
JIT_STENCIL(name) {  \
  MATH_BEGIN("byte")  \
    if (jit_likely(ttisstring(x) || JIT_MUTATED("t1.im.byte.str")) &&  \
        jit_likely(args)) {  \
      const TString *ts = tsvalue(x);  \
      size_t l = tsslen(ts), i = l_castS2U(pos);  \
      if (jit_unlikely((pos) < 0)) i += l + 1;  \
      if (jit_likely(i - 1 < l) || JIT_MUTATED("t1.im.byte.range"))  \
        MATH_RETI(cast_uchar(getstr(ts)[i - 1]))  \
      setnilvalue(f); goto done;  \
    }  \
  MATH_END  \
}
BYTE(CALL__byte1, 1, 1)
BYTE(CALL__ibyte, ttisinteger(y) || JIT_MUTATED("t1.im.byte.int"), ivalue(y))

/* rawget(x, y): the value replaces the key */
JIT_STENCIL(CALL__rawget) {
  MATH_BEGIN("rawget")
    if (ttistable(x) || JIT_MUTATED("t1.im.rawget.table")) {
      const Table *h = hvalue(x);
      lu_byte tag;
      if (ttisshrstring(y)) {
        const Node *n = MAINPOS(h, tsvalue(y)->hash);
        while (!keyisshrstr(n) || keyval(n).gc != val_(y).gc) {
          if (gnext(n) == 0) { setnilvalue(y); goto got; }
          n += gnext(n);
        }
        if (isempty(gval(n))) setnilvalue(y);
        else setobj(L, y, gval(n));
      }
      else if (ttisinteger(y) && l_castS2U(ivalue(y)) - 1u < h->asize) {
        lua_Unsigned k = l_castS2U(ivalue(y)) - 1u;
        tag = *getArrTag(h, k);
        setnilvalue(y);
        if (!tagisempty(tag)) farr2val(h, k, tag, y);
      }
      else {
        T2_KEEP(tag = luaH_get(hvalue(x), y, y))
        if (tagisempty(tag)) setnilvalue(y);
      }
     got:
      setobj(L, f, y);
      goto done;
    }
  MATH_END
}

/* next(x): the first key, or nil */
JIT_STENCIL(CALL__next1) {
  MATH_BEGIN("next")
    if (ttistable(x) || JIT_MUTATED("t1.im.next.table")) {
      int more;
      Table *h = hvalue(x);
      if (jit_likely(h->asize > 0) && !tagisempty(*getArrTag(h, 0))) {
        setivalue(y, 1);
        farr2val(h, 0, *getArrTag(h, 0), s2v(ra + 3));
        setivalue(f, 1);
        goto done;
      }
      if (h->asize == 0) {  /* the first node with a value */
        const Node *n = h->node, *end = n + sizenode(h);
        for (; n < end; n++)
          if (!isempty(gval(n))) {
            getnodekey(L, y, n);
            setobj(L, s2v(ra + 3), gval(n));
            setobj(L, f, y);
            goto done;
          }
        MATH_RETNIL()
      }
      setnilvalue(y);
      T2_KEEP(more = luaH_next(L, hvalue(x), ra + 2))
      if (!more) setnilvalue(y);
      setobj(L, f, y);
      goto done;
    }
  MATH_END
}

/* is the short string 'k' no key of 'mt'? */
static inline __attribute__((always_inline))
int intr_lacks (const Table *mt, const TString *k) {
  const Node *n = MAINPOS(mt, k->hash);
  while (!keyisshrstr(n) || keystrval(n) != k) {
    if (jit_likely(gnext(n) == 0)) return 1;
    n += gnext(n);
  }
  return 0;
}

/* the end of those that take only some values: a region then does without, but
   for a step of the collector tier 1 does the call this time */
#if defined(JIT_T2MODE)
#define MATH_ENDX	}  \
  goto slow;  \
 slow:  \
  if (JIT_GCDUE(G(L))) JIT_GOTO(X0);  \
  JIT_GOTO(X1);  \
 done:  \
  L->top.p = ra + 1;  \
  JIT_NEXT();
#else
#define MATH_ENDX	MATH_END
#endif

/* tostring(x) of a string, a boolean, nil or a number, if its type has no
   "__tostring" (the metatable of strings is there, as that of booleans is not).
   The library looks for that name, or pushes the result: a GC point */
JIT_STENCIL(CALL__tostr) {
  MATH_BEGIN("tostring")
    TString *r;
    if (!JIT_GCDUE(G(L)) || JIT_MUTATED("t1.im.tostring.gc")) {
      const Table *mt = G(L)->mt[ttype(x)];
      if (jit_likely(ttisstring(x))) {
        if (jit_likely(mt != NULL && (intr_lacks(mt, luaJ_name(L, NM_TOSTRING)) ||
                                      JIT_MUTATED("t1.im.tostring.smeta")))) {
          r = tsvalue(x);
          PUSHED(setnilvalue(s2v(top + 1)))  /* (what the search leaves) */
         got:
          PUSHED(setsvalue(L, s2v(top), r))
          setsvalue(L, f, r);
          goto done;
        }
      }
      else if (mt == NULL || JIT_MUTATED("t1.im.tostring.meta")) {
        if (ttype(x) <= LUA_TBOOLEAN) {
          r = luaJ_name(L, ttisnil(x) ? LUA_TNIL : ttistrue(x) ? NM_TRUE : NM_FALSE);
          goto got;
        }
        if (ttisnumber(x) || JIT_MUTATED("t1.im.tostring.num")) {
          T2_KEEP(r = luaJ_h_numstr(L, x))
          if (jit_likely(r != NULL)) goto got;
        }
      }
    }
  MATH_ENDX
}

/* string.char(x) */
#if !defined(JIT_T2MODE)
#define jit_bytestr(g,b)	NULL
#endif
JIT_STENCIL(CALL__char) {
  MATH_BEGIN("char")
    if (jit_likely(ttisinteger(x) || JIT_MUTATED("t1.im.char.int")) &&
        jit_likely(l_castS2U(ivalue(x)) <= UCHAR_MAX || JIT_MUTATED("t1.im.char.range"))) {
      TString *r = jit_bytestr(G(L), cast_uchar(ivalue(x)));
      if (jit_unlikely(r == NULL)) T2_KEEP(r = luaJ_h_char(L, ivalue(x)))
      if (jit_likely(r != NULL)) {
        PUSHED(setsvalue(L, s2v(top), r);
               setpvalue(s2v(top + 1), (void *)L))  /* (the library's buffer) */
        setsvalue(L, f, r);
        goto done;
      }
    }
  MATH_ENDX
}

/* getmetatable(x), if the metatable has no "__metatable".
   The library looks for that string: a GC point */
JIT_STENCIL(CALL__getmt) {
  MATH_BEGIN("getmetatable")
    Table *mt = ttistable(x) ? hvalue(x)->metatable :
                      ttisfulluserdata(x) ? uvalue(x)->metatable :
                      G(L)->mt[ttype(x)];
    if (mt == NULL) MATH_RETNIL()
    if ((!JIT_GCDUE(G(L)) || JIT_MUTATED("t1.im.getmetatable.gc")) &&
        jit_likely(intr_lacks(mt, luaJ_name(L, NM_META)) ||
                   JIT_MUTATED("t1.im.getmetatable.field"))) {
      PUSHED(sethvalue(L, s2v(top + 1), mt); setnilvalue(s2v(top + 2));
             sethvalue(L, s2v(top), mt))  /* (what the search leaves) */
      sethvalue(L, f, mt); goto done;
    }
  MATH_END
}

/*
** math.random() and math.random([m,] n), 'nextrand' and 'project' of
** lmathlib.c: a C closure, whose upvalue is the generator's state.
*/
#define ROTL(v,n)	(((v) << (n)) | ((v) >> (64 - (n))))
static inline __attribute__((always_inline)) uint64_t nextrand (uint64_t *s) {
  uint64_t s0 = s[0], s1 = s[1], s2 = s[2] ^ s0, s3 = s[3] ^ s1;
  s[0] = s0 ^ s3; s[1] = s1 ^ s2; s[2] = s2 ^ (s1 << 17); s[3] = ROTL(s3, 45);
  return ROTL(s1 * 5, 7) * 9;
}
/* 0 to 'n', as 'project' does it */
static inline __attribute__((always_inline)) uint64_t randomto (uint64_t *s, uint64_t n) {
  uint64_t lim = n ? ~(uint64_t)0 >> __builtin_clzll(n) : 0, r;
  do {
    r = nextrand(s) & lim;
    __asm__("" : "+m"(*(uint64_t (*)[4])s));  /* (not in registers) */
  } while (jit_unlikely(r > n));
  return r;
}

/* 'low', 'up': the limits, checked before the state changes */
#define RANDOM(nargs,low,up)  \
JIT_STENCIL(CALL__random##nargs) {  \
  INTR_PRE  \
  if (jit_likely(GUARD_("random", ttisCclosure(f), clCvalue(f)->f, top))) {  \
    uint64_t *s = (uint64_t *)getudatamem(uvalue(&clCvalue(f)->upvalue[0]));  \
    const TValue *x = s2v(ra + 1);  \
    if ((nargs) == 0)  \
      MATH_RETF((lua_Number)(int64_t)(nextrand(s) >> 11) * 0x1p-53)  \
    if (((nargs) < 1 || ttisinteger(x) || JIT_MUTATED("t1.im.random.x")) &&  \
        ((nargs) < 2 || ttisinteger(y) || JIT_MUTATED("t1.im.random.y")) &&  \
        ((low) <= (up) || JIT_MUTATED("t1.im.random.empty"))) {  \
      uint64_t r = randomto(s, l_castS2U(up) - l_castS2U(low));  \
      MATH_RETI(l_castU2S(r + l_castS2U(low)))  \
    }  \
  MATH_END  \
}
RANDOM(0, 0, 0)
RANDOM(1, 1, ivalue(x))
RANDOM(2, ivalue(x), ivalue(y))

/* the 'n' results of a call for any number of them, nil after them: 'set' gives
   number k (from 0) in 'r' */
#define MATH_RETMANY(set)  \
  { lua_Integer c = (lua_Integer)JIT_U32(C), k;  \
    __asm__("" : "+r"(c));  /* (no relocation can have an offset) */  \
    if (c == 0) c = n + 1;  \
    for (k = 0; k < c - 1; k++) {  \
      TValue *r = s2v(ra + k);  \
      setnilvalue(r);  \
      if (k < n) set  \
    }  \
    L->top.p = ra + c - 1;  \
    JIT_NEXT(); }

#define z	s2v(ra + 3)
/* table.unpack(x [, y [, z]]): up to 200 items of the array part; without a
   metatable a hole is nil */
#define UNPACK(name,from,to,left)  \
JIT_STENCIL(name) {  \
  MATH_BEGIN("unpack")  \
    if ((ttistable(x) || JIT_MUTATED("t1.im.unpack.table")) &&  \
        (hvalue(x)->metatable == NULL || JIT_MUTATED("t1.im.unpack.mt"))) {  \
      const Table *h = hvalue(x);  \
      lua_Integer i = from, e, n;  \
      to  \
      n = i > e ? 0 : intop(+, intop(-, e, i), 1);  \
      if (((i >= 1 && e <= (lua_Integer)h->asize) ||  \
           JIT_MUTATED("t1.im.unpack.range")) &&  \
          ((n >= 0 && n <= 200 && L->stack_last.p - top > n) ||  \
           JIT_MUTATED("t1.im.unpack.room"))) {  \
        left  \
        i--;  \
        MATH_RETMANY(if (!tagisempty(*getArrTag(h, i + k)))  \
                       farr2val(h, i + k, *getArrTag(h, i + k), r);)  \
      }  \
    }  \
  INTR_END  \
}
#define UNPACKI(o,no)	(jit_likely(ttisinteger(o)) ? ivalue(o) : (no))
/* the length: the hint where it is right (see OP_LEN) */
#define UNPACKN  \
  { size_t k = h->asize > 0 ? *lenhint(h) : 0;  \
    const lu_byte *tags = cast(lu_byte*, h->array) + sizeof(unsigned) - 1;  \
    if (jit_likely(k > 0) && jit_likely(!tagisempty(tags[k])) &&  \
        (k < h->asize ? tagisempty(tags[k + 1]) : isdummy(h)))  \
      e = (lua_Integer)k;  \
    else T2_KEEP(e = l_castU2S(luaH_getn(L, hvalue(x)))) }
#define UNPACKL		PUSHED(if (n == 0) setivalue(s2v(top), e))  /* ('luaL_len') */
UNPACK(CALL__unpack1, 1, UNPACKN, UNPACKL)
UNPACK(CALL__unpack2, UNPACKI(y, 0), UNPACKN, UNPACKL)
/* (the library asks for the length here too, which moves the hint) */
UNPACK(CALL__unpack3, UNPACKI(y, 0), UNPACKN e = UNPACKI(z, LUA_MAXINTEGER);, )

/* string.byte(x, y [, z]) */
#define BYTES(name,last)  \
JIT_STENCIL(name) {  \
  MATH_BEGIN("bytes")  \
    if ((ttisstring(x) || JIT_MUTATED("t1.im.bytes.str")) &&  \
        ((ttisinteger(y) && ttisinteger(last)) ||  \
         JIT_MUTATED("t1.im.bytes.int"))) {  \
      const char *s = getstr(tsvalue(x)) - 1;  \
      lua_Integer l = cast_st2S(tsslen(tsvalue(x)));  \
      lua_Integer i = ivalue(y), e = ivalue(last), n;  \
      if (i < 0) i += l + 1;  \
      if (e < 0) e += l + 1;  \
      if (e > l && !JIT_MUTATED("t1.im.bytes.end")) e = l;  \
      n = i > e ? 0 : intop(+, intop(-, e, i), 1);  \
      if ((i >= 1 || JIT_MUTATED("t1.im.bytes.start")) &&  \
          (n <= LUA_MINSTACK || JIT_MUTATED("t1.im.bytes.room"))) {  \
        PUSHED(for (lua_Integer k = 0; k < n; k++)  \
                 setivalue(s2v(top + k), cast_uchar(s[i + k])))  \
        MATH_RETMANY({ setivalue(r, cast_uchar(s[i + k])); })  \
      }  \
    }  \
  INTR_END  \
}
BYTES(CALL__bytes2, y)
BYTES(CALL__bytes, z)

#undef y
#undef z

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
MATH_FLT1(CALL__mdeg, "deg", d * (180.0 / MATH_PI))
MATH_FLT1(CALL__mrad, "rad", d * (MATH_PI / 180.0))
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


/* }====================================================== */
