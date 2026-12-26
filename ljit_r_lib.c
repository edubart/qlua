/*
** $Id: ljit_r_lib.c $
** Copy-and-patch JIT: library functions called without a C frame
** See Copyright Notice in lua.h
**
** 'luaJ_libcall' is tried by the slow paths of CALL and TAILCALL
** (ljit_r_call.c) for light C functions.  It finds the function by its
** address, whatever name it was called under, and computes the common
** case on the Lua stack exactly as the library does: same results, same
** allocations, same values left in the dead slots above the call
** (debug.getlocal shows them as "(temporary)").  Everything else
** (errors, coercions, metamethods, results in a box, that is, a
** luaL_Buffer over LUAL_BUFFERSIZE, a GC step due) is refused before
** anything visible changed, and the real function is called.
**
** To add a function: write 'f_name' and add it to 'fasts'.  It gets its
** first argument 'a' and their number 'n', pushes its results at L->top
** (LUA_MINSTACK slots are free) and returns how many, or REFUSE.
*/

#define ljit_r_lib_c
#define LUA_CORE

#include "lprefix.h"

#include <ctype.h>
#include <locale.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

#include "lua.h"
#include "lauxlib.h"

#include "ljit.h"

#if defined(LUA_USE_JIT)

#include "lctype.h"
#include "lapi.h"
#include "ldo.h"
#include "lfunc.h"
#include "lgc.h"
#include "lobject.h"
#include "lstate.h"
#include "lstring.h"
#include "ltable.h"
#include "lvm.h"

#include "ljit_emit.h"
#include "ljit_hash.h"
#include "ljit_inline.h"


#define REFUSE		(-1)

/* guard 'c' unless mutation point 't1.lib.<p>' drops it */
#define ok(p,c)		((c) || luaJ_mutated("t1.lib." p))

/* the function 'f' of a library: 'g' with 'x' */
#define FAST(f,g,x)  \
static int f (lua_State *L, StkId a, int n) { return g(L, a, n, x); }


/*
** {======================================================
** Numbers to text
** =======================================================
*/

/* the first byte of the locale's decimal point ('localeconv' copies a lot) */
#if defined(LUA_USE_POSIX)
#include <langinfo.h>
#define decimalpoint()	(*nl_langinfo(RADIXCHAR))
#else
#define decimalpoint()	lua_getlocaledecpoint()
#endif

/* (all the powers that are exact) */
static const lua_Number p10[] = {1, 1e1, 1e2, 1e3, 1e4, 1e5, 1e6, 1e7, 1e8, 1e9,
  1e10, 1e11, 1e12, 1e13, 1e14, 1e15, 1e16, 1e17, 1e18, 1e19, 1e20, 1e21, 1e22};

/*
** The decimal digits of 'u' end at 'e'; returns where they start (writes up to
** 7 bytes before).
*/
static char *digits (char *e, lua_Unsigned u) {
  unsigned long long w;
  char *b;
  for (; u >= 100000000; u /= 100000000) {
    w = jit_8digits(cast_uint(u % 100000000)) | JIT_ASCII0;
    memcpy(e -= 8, &w, 8);
  }
  w = jit_8digits(cast_uint(u));
  b = e - jit_ndigits(w);
  w |= JIT_ASCII0;
  memcpy(e - 8, &w, 8);
  return b;
}

/* the same with a point (if not 0) before the last 'k' */
static char *pointdigits (char *e, lua_Unsigned u, int k, int point) {
  char *b = e;
  for (; k > 0; k--, u /= 10) *--b = cast_char('0' + u % 10);
  if (point) *--b = cast_char(point);
  return digits(b, u);
}

typedef unsigned __int128 Wide;

/*
** |n| * 10^k, 0 <= k <= 19, rounded to the nearest integer as 'printf' does:
** of the exact value m * 2^x, a tie to the even one.  NOROOM when that is too
** large (or 'n' no number).
*/
#define NOROOM	(~(lua_Unsigned)0)
static lua_Unsigned scaled (lua_Number n, int k) {
  lua_Unsigned m;
  int x;
  Wide v;
  if (!ok("fixed.range", l_mathop(fabs)(n) * p10[k] < 9e18)) return NOROOM;
  memcpy(&m, &n, sizeof(m));
  x = cast_int(m >> 52) & 0x7ff;  /* exponent, biased */
  m &= ((lua_Unsigned)1 << 52) - 1;
  if (x > 0) m |= (lua_Unsigned)1 << 52;  /* (else a tiny one or 0) */
  v = (Wide)m * (lua_Unsigned)p10[k];  /* < 2^117 */
  x = 1075 - x;  /* the value is v / 2^x */
  if (x <= 0) v <<= -x;
  else if (x >= 120) v = 0;
  else {
    const Wide half = (Wide)1 << (x - 1);
    const Wide rest = v & (2 * half - 1);
    v >>= x;
    if (rest > half || (rest == half &&
                        ((v & 1) || luaJ_mutated("t1.lib.fixed.even"))))
      v++;
  }
  return (lua_Unsigned)v;
}

/*
** The digits '*u' that '%.<p>g' writes for a > 0, p <= 18, and how many of them
** are after the point; or -1 when it writes an exponent (or k is too large).
** (The floats 1e-1 to 1e-4 are above these numbers, so that the comparisons
** find the exact place of the first digit.)
*/
static int shortest (lua_Number a, int p, lua_Unsigned *u) {
  static const lua_Number low[] = {1, 1e-1, 1e-2, 1e-3, 1e-4};
  int i = 0, k = p - 1;
  if (!ok("num.small", a >= 1e-4) || !(a < p10[p])) return -1;
  if (a < 1) { while (i < 4 && a < low[i]) i++; k += i; }
  else while (a >= p10[++i]) k--;
  if (!ok("num.digits", k <= 19)) return -1;
  *u = scaled(a, k);
  if (k == 0 && !ok("num.carry", *u < (lua_Unsigned)p10[p])) return -1;
#define STRIP(when,n,t)  when (k >= (n) && *u % (t) == 0) { *u /= (t); k -= (n); }
  STRIP(if, 8, 100000000) STRIP(if, 4, 10000) STRIP(while, 1, 10)
  return k;
}

/*
** 'luaO_tostringbuff' (lobject.c), without 'sprintf' for integers and for floats
** that need no exponent.  Of up to 15 digits 'u' and 10^k are exact, and the
** division gives what reading the decimal gives.
*/
#define MAXNUM	24  /* an integer has 20 characters at most, such a float 23 */
unsigned luaJ_num2str (const TValue *o, char *buff) {
  char num[2 * MAXNUM + 8], *const e = num + MAXNUM + 8, *b;  /* ('digits') */
  int neg;
  if (ttisinteger(o)) {
    unsigned long long w;
    unsigned int l = jit_int2word(ivalue(o), &w);
    if (l > 0) { memcpy(buff, &w, 8); return l; }
    neg = (ivalue(o) < 0);
    b = digits(e, neg ? 0u - l_castS2U(ivalue(o)) : l_castS2U(ivalue(o)));
  }
  else {
    const lua_Number n = fltvalue(o), a = l_mathop(fabs)(n);
    lua_Unsigned u = 0;
    int k = 0;
    neg = (signbit(n) != 0);
    if (a < 1e15 && a == cast_num((lua_Unsigned)a)) u = (lua_Unsigned)a;
    else if (a < 1e12) {  /* most have few decimals */
      do u = (lua_Unsigned)(a * p10[++k] + 0.5);
      while (cast_num(u) / p10[k] != a && k < 3);
      if (cast_num(u) / p10[k] != a) k = 0;
    }
    if (k > 0 || a == cast_num(u)) ;
    else if ((k = shortest(a, 15, &u)) < 0 ||
             (!ok("num.exact", cast_num(u) / p10[k] == a) &&
              (k = shortest(a, 17, &u)) < 0))
      return luaO_tostringbuff(o, buff);
    if (decimalpoint() != '.')  /* (no mutation point: needs a locale) */
      return luaO_tostringbuff(o, buff);
    b = (k == 0) ? pointdigits(e, u * 10, 1, '.') : pointdigits(e, u, k, '.');
  }
  if (neg) *--b = '-';
  memcpy(buff, b, MAXNUM);  /* (a constant size needs no call) */
  return cast_uint(e - b);
}

/* 'luaO_tostring' (for lapi.c, see ljit_inline.h), which 'lua_tolstring'
   seldom needs: with it in place, it would need a frame */
__attribute__((noinline)) void luaJ_numtostr (lua_State *L, TValue *o) {
  char buff[LUA_N2SBUFFSZ];
  unsigned l = luaJ_num2str(o, buff);
  setsvalue(L, o, luaS_newlstr(L, buff, l));
}

/*
** 'strtod' (for lobject.c, see ljit_inline.h).  Up to 2^53 the digits are an
** exact number 'u', and so is 10^k up to 22: 'u' * 10^k and 'u' / 10^k are
** rounded once, as 'strtod' does.  Of up to 19 digits the product has 128 bits;
** the quotient gets 63 or more, the last one set if there is a rest, and is
** then rounded.  What has more, or ends with anything but a '\0' or a space, is
** left to the C library.
*/
double luaJ_strtod (const char *s, char **end) {
  const char *p = s + (*s == '-'), *b = p;
  lua_Unsigned u = 0;
  lua_Number r;
  int n, k = 0;
  for (; lisdigit(cast_uchar(*p)); p++) u = u * 10 + cast_uint(*p - '0');
  n = cast_int(p - b);
  if (*p == '.') {
    for (b = ++p; lisdigit(cast_uchar(*p)); p++)
      u = u * 10 + cast_uint(*p - '0');
    k = cast_int(b - p);
  }
  if (n - k == 0 || !ok("read.digits", n - k <= 19)) return strtod(s, end);
  if ((*p | 0x20) == 'e') {
    int e = 0, neg = (p[1] == '-');
    b = (p += 1 + (neg || p[1] == '+'));
    for (; lisdigit(cast_uchar(*p)) && p - b < 5; p++) e = e * 10 + (*p - '0');
    if (p == b) return strtod(s, end);
    k += neg ? -e : e;
  }
  if (*p != '\0' && *p != ' ') return strtod(s, end);
  if (ok("read.exact", u <= (lua_Unsigned)1 << 53) &&
      ok("read.power", -22 <= k && k <= 22))
    r = k < 0 ? cast_num(u) / p10[-k & 31] : cast_num(u) * p10[k & 31];
  else if (0 <= k && ok("read.mul", k <= 19))
    r = cast_num((Wide)u * (lua_Unsigned)p10[k & 31]);
  else if (k < 0 && ok("read.div", k >= -19)) {
    const lua_Unsigned d = (lua_Unsigned)p10[-k & 31];
    const int z = __builtin_clzll(u);  /* (u > 2^53) */
    const Wide v = (Wide)(u << z) << 64;
    r = cast_num(v / d | (v % d != 0 && !luaJ_mutated("t1.lib.read.rest"))) *
        0x1p-64 / cast_num((lua_Unsigned)1 << z);
  }
  else return strtod(s, end);
  if (end != NULL) *end = cast_charp(p);
  return *s == '-' ? -r : r;
}

/* }====================================================== */


/* strings that builtins give or look for ('NM_...'): they stay, so that nobody
   has to search for them.  Those that were there before are fixed.  (Without
   the JIT too: the collector shall not run at other times then) */
void luaJ_initnames (lua_State *L) {
  static const char *const more[] = {"integer", "float", "__metatable",
                                     "__tostring", "true", "false", "__pairs"};
  JitHint *js = (JitHint *)(void *)G(L)->jit;
  int nm;
  for (nm = 0; nm < NM_ALL; nm++) {
    TString *ts = luaS_new(L, nm < LUA_NUMTYPES ? ttypename(nm)
                                               : more[nm - LUA_NUMTYPES]);
    if (G(L)->allgc == obj2gco(ts)) luaC_fix(L, obj2gco(ts));
    if (js != NULL) js->name[nm] = ts;
  }
}


/* registration arrays of the libraries (their functions' addresses) */
LUAI_DDEC(const luaL_Reg *const luaJ_baselib;)
LUAI_DDEC(const luaL_Reg *const luaJ_mathlib;)
LUAI_DDEC(const luaL_Reg *const luaJ_strlib;)
LUAI_DDEC(const luaL_Reg *const luaJ_tablib;)
LUAI_FUNC int luaJ_random (lua_State *L);  /* lmathlib.c */

/* 'res' = integer argument 'i' (from 0), or 'def' if absent */
#define optint(p,i,def,res)  \
  { if (n <= (i)) (res) = (def);  \
    else if (ok(p, ttisinteger(s2v(a + (i))))) (res) = ivalue(s2v(a + (i)));  \
    else return REFUSE; }


/*
** 'luaS_newlstr', or NULL when there is no memory at once: the emergency
** collection that would follow sees neither the registers of a region nor what
** it keeps above L->top.
*/
static __attribute__((noinline))  /* (finding one needs no frame) */
TString *makestr (lua_State *L, const char *s, size_t l, unsigned h) {
  global_State *g = G(L);
  stringtable *tb = &g->strt;
  TString *ts, **list = &tb->hash[lmod(h, tb->size)];
  int isshort = (l <= LUAI_MAXSHORTLEN);
  size_t sz = isshort ? sizestrshr(l) : luaS_sizelngstr(l, LSTRREG);
  if (isshort && tb->nuse >= tb->size) return NULL;  /* (it has to grow) */
  ts = (TString *)(*g->frealloc)(g->ud, NULL, LUA_TSTRING, sz);
  if (l_unlikely(ts == NULL)) return NULL;
  g->GCdebt -= (l_mem)sz;
  ts->marked = luaC_white(g); ts->next = g->allgc; g->allgc = obj2gco(ts);
  ts->hash = h; ts->extra = 0;
  if (isshort) {
    ts->tt = LUA_VSHRSTR; ts->shrlen = cast(ls_byte, l);
    ts->u.hnext = *list; *list = ts; tb->nuse++;
    memcpy(getshrstr(ts), s, l); getshrstr(ts)[l] = '\0';
  }
  else {
    ts->tt = LUA_VLNGSTR; ts->shrlen = LSTRREG; ts->u.lnglen = l;
    ts->contents = cast_charp(ts) + offsetof(TString, falloc);
    if (s != NULL) memcpy(ts->contents, s, l);  /* (else the caller does) */
    ts->contents[l] = '\0';
  }
  return ts;
}

inline __attribute__((always_inline))  /* (in ljit_r_load.c too) */
TString *luaJ_newlstr (lua_State *L, const char *s, size_t l) {
  global_State *g = G(L);
  unsigned h = g->seed;
  if (l <= LUAI_MAXSHORTLEN) {
    TString *ts;
    h = luaS_hash(s, l, h);
    for (ts = g->strt.hash[lmod(h, g->strt.size)]; ts != NULL; ts = ts->u.hnext)
      if (l == cast_uint(ts->shrlen) && !differ(s, getshrstr(ts), l)) {
        if (isdead(g, ts)) changewhite(ts);
        return ts;
      }
  }
  return makestr(L, s, l, h);
}

/*
** The string, or NULL when 'luaC_checkGC' would act after
** it: before creating a long string (the real call will create it),
** after creating a short one (it will be found interned).
*/
static inline TString *newstr (lua_State *L, const char *s, size_t l) {
  int isshort = (l <= LUAI_MAXSHORTLEN);
  TString *ts;
  if (!isshort &&
      !ok("str.long", G(L)->GCdebt > (l_mem)luaS_sizelngstr(l, LSTRREG)))
    return NULL;
  ts = luaJ_mutated("t1.lib.str.memory") ? luaS_newlstr(L, s, l) : luaJ_newlstr(L, s, l);
  if (ts == NULL) return NULL;
#if defined(HARDMEMTESTS)
  if (gcrunning(G(L))) return NULL;  /* 'condchangemem' would run a GC */
#endif
  return (isshort && !ok("str.short", G(L)->GCdebt > 0)) ? NULL : ts;
}

static int pushstr (lua_State *L, const char *s, size_t l) {
  TString *ts = newstr(L, s, l);
  if (ts == NULL) return REFUSE;
  setsvalue2s(L, L->top.p, ts);
  L->top.p++;
  return 1;
}

/* the same as 'luaL_pushresult' leaves it for a buffer that never left its
   initial area (l <= LUAL_BUFFERSIZE): the buffer's placeholder is above it */
static int pushresult (lua_State *L, const char *s, size_t l) {
  int n = pushstr(L, s, l);
  if (n != REFUSE && !luaJ_mutated("t1.lib.dead.box"))
    setpvalue(s2v(L->top.p), (void *)L);
  return n;
}


/* first argument: a table without metatable, or NULL */
static Table *rawtable (StkId a, int n) {
  Table *t;
  if (!ok("tab.n", n >= 1) || !ok("tab.type", ttistable(s2v(a)))) return NULL;
  t = hvalue(s2v(a));
  return ok("tab.meta", t->metatable == NULL) ? t : NULL;
}


/*
** table.remove (t [, pos]) and table.insert (t, [pos,] v), sequences in
** the array part.  Moving values inside a table needs no barrier: it
** makes no new reference, and a table that is black while one of its
** values is white (which only the sweep phase makes) is not looked at
** again in this cycle.
*/
static int f_remove (lua_State *L, StkId a, int n) {
  lua_Integer size, pos;
  size_t nmove;
  Table *t = rawtable(a, n);
  if (t == NULL) return REFUSE;
  size = l_castU2S(luaH_getn(L, t));
  optint("remove.pos", 1, size, pos);
  if (!ok("remove.array", l_castS2U(size) <= t->asize) ||
      !ok("remove.range", l_castS2U(pos) - 1u < l_castS2U(size)))
    return REFUSE;
  pos--;  /* C index */
  arr2obj(t, pos, s2v(L->top.p));  /* the result */
  if (ttisnil(s2v(L->top.p))) setnilvalue(s2v(L->top.p));  /* not 'empty' */
  nmove = cast_sizet(size - 1 - pos);
  memmove(getArrTag(t, pos), getArrTag(t, pos + 1), nmove);
  memmove(getArrVal(t, size - 2), getArrVal(t, size - 1),
          nmove * sizeof(Value));
  *getArrTag(t, size - 1) = LUA_VNIL;
  L->top.p++;
  if (!luaJ_mutated("t1.lib.dead.nil")) setnilvalue(s2v(L->top.p));
  return 1;
}


/* table.insert (t, [pos,] v), where the array has room or grows */
static int f_insert (lua_State *L, StkId a, int n) {
  lua_Unsigned e, pos;  /* C indices */
  TValue *v = s2v(a + n - 1);
  Table *t = rawtable(a, n);
  if (t == NULL || !ok("insert.n", n == 2 || n == 3)) return REFUSE;
  pos = e = luaH_getn(L, t);  /* first empty element */
  /* a full array grows (the table is left in the dead slot) */
  if (e == t->asize && ok("insert.append", n == 2))
    return luaJ_append(L, s2v(a), l_castU2S(e) + 1, v, 0) ? 0 : REFUSE;
  if (!ok("insert.room", e < t->asize)) return REFUSE;
  if (n == 3) {
    lua_Integer p;
    optint("insert.pos", 1, 0, p);
    pos = l_castS2U(p) - 1u;
    if (!ok("insert.range", pos <= e)) return REFUSE;
  }
  if (!luaJ_mutated("t1.lib.dead.len"))  /* (what 'luaL_len' leaves) */
    setivalue(s2v(L->top.p), l_castU2S(e));
  if (pos < e) {
    if (!luaJ_mutated("t1.lib.dead.moved")) {  /* the last value moved */
      arr2obj(t, pos, s2v(L->top.p));
      if (ttisnil(s2v(L->top.p))) setnilvalue(s2v(L->top.p));
    }
    memmove(getArrTag(t, pos + 1), getArrTag(t, pos), cast_sizet(e - pos));
    memmove(getArrVal(t, e), getArrVal(t, e - 1),
            cast_sizet(e - pos) * sizeof(Value));
  }
  obj2arr(t, pos, v);
  if (!luaJ_mutated("t1.lib.insert.barrier"))
    luaC_barrierback(L, obj2gco(t), v);
  return 0;
}


/* table.move (a1, f, e, t [, a2]) inside of the array parts */
static int f_move (lua_State *L, StkId a, int n) {
  Table *from = rawtable(a, n), *to = from;
  lua_Integer f, e;
  lua_Unsigned p, m;  /* C index in 'to', number of values */
  if (from == NULL || !ok("move.n", n == 4 || n == 5) ||
      (n == 5 && (to = rawtable(a + 4, 1)) == NULL) ||
      !ok("move.int", ttisinteger(s2v(a + 1)) && ttisinteger(s2v(a + 2)) &&
                      ttisinteger(s2v(a + 3)))) return REFUSE;
  f = ivalue(s2v(a + 1)); e = ivalue(s2v(a + 2));
  p = l_castS2U(ivalue(s2v(a + 3))) - 1u;
  if (e >= f) {
    m = l_castS2U(e) - l_castS2U(f) + 1u;
    if (!ok("move.from", f >= 1 && e <= (lua_Integer)from->asize) ||
        !ok("move.to", p < to->asize && m <= to->asize - p)) return REFUSE;
    memmove(getArrTag(to, p), getArrTag(from, f - 1), m);
    memmove(getArrVal(to, p + m - 1), getArrVal(from, e - 1), m * sizeof(Value));
    if (isblack(to) && !luaJ_mutated("t1.lib.move.barrier"))
      luaC_barrierback_(L, obj2gco(to));
  }
  setobjs2s(L, L->top.p, n == 5 ? a + 4 : a);
  L->top.p++;
  return 1;
}


/* math.min, math.max (...): all integers or all floats */
static int minmax (lua_State *L, StkId a, int n, int max) {
  StkId m = a;
  int i, isint;
  if (!ok("minmax.n", n >= 1)) return REFUSE;
  isint = ttisinteger(s2v(a));
  if (!isint && !ok("minmax.first", ttisfloat(s2v(a)))) return REFUSE;
  for (i = 1; i < n; i++) {
    const TValue *x = s2v(max ? m : a + i);  /* is x < y? */
    const TValue *y = s2v(max ? a + i : m);
    if (!ok("minmax.same", ttypetag(s2v(a + i)) == ttypetag(s2v(a))))
      return REFUSE;
    if (isint ? (val_(x).i < val_(y).i) : luai_numlt(val_(x).n, val_(y).n))
      m = a + i;
  }
  setobjs2s(L, L->top.p, m);
  L->top.p++;
  return 1;
}

FAST(f_min, minmax, 0)
FAST(f_max, minmax, 1)


/* setmetatable (t, mt), 't' without a metatable, 'mt' a table */
static int f_setmetatable (lua_State *L, StkId a, int n) {
  Table *mt, *t = rawtable(a, n);
  if (t == NULL || !ok("setmt.n", n == 2) ||
      !ok("setmt.type", ttistable(s2v(a + 1))))
    return REFUSE;
  mt = hvalue(s2v(a + 1));
  t->metatable = mt;
  if (!luaJ_mutated("t1.lib.setmt.barrier"))
    luaC_objbarrier(L, obj2gco(t), mt);
  if (!luaJ_mutated("t1.lib.setmt.fin"))
    luaC_checkfinalizer(L, obj2gco(t), mt);
  L->top.p--;  /* the result is the first argument */
  return 1;
}


/* rawset (t, k, v) of a key that is there, or whose place is free ('luaH_pset',
   which sees to the cache of absent metamethods) */
static int f_rawset (lua_State *L, StkId a, int n) {
  if (!ok("rawset.n", n == 3) || !ok("rawset.table", ttistable(s2v(a))) ||
      luaH_pset(hvalue(s2v(a)), s2v(a + 1), s2v(a + 2)) != HOK) return REFUSE;
  if (!luaJ_mutated("t1.lib.rawset.barrier"))
    luaC_barrierback(L, gcvalue(s2v(a)), s2v(a + 2));
  L->top.p -= 2;  /* the result is the first argument */
  return 1;
}


/* would 'luaC_checkGC' collect? */
static int gcdue (lua_State *L) {
#if defined(HARDMEMTESTS)
  if (gcrunning(G(L))) return 1;
#endif
  return G(L)->GCdebt <= 0;
}

/* type (v): its name is a string that is there */
static int f_type (lua_State *L, StkId a, int n) {
  if (!ok("type.n", n >= 1) || !ok("type.gc", !gcdue(L))) return REFUSE;
  setsvalue2s(L, L->top.p, luaJ_name(L, ttype(s2v(a))));
  L->top.p++;
  return 1;
}

/* getmetatable (v), if there is no "__metatable" */
static int f_getmetatable (lua_State *L, StkId a, int n) {
  const TValue *o = s2v(a);
  StkId r = L->top.p;
  Table *mt;
  if (!ok("getmt.n", n >= 1)) return REFUSE;
  mt = ttistable(o) ? hvalue(o)->metatable :
       ttisfulluserdata(o) ? uvalue(o)->metatable : G(L)->mt[ttype(o)];
  if (mt == NULL) setnilvalue(s2v(r));
  else {
    if (!ok("getmt.gc", !gcdue(L)) ||
        !ok("getmt.field", !luaJ_f_hidden(L, mt, NULL))) return REFUSE;
    sethvalue2s(L, r, mt);
    sethvalue2s(L, r + 1, mt); setnilvalue(s2v(r + 2));  /* (as the search leaves it) */
  }
  L->top.p++;
  return 1;
}

/* rawget (t, k): the value replaces the key */
static int f_rawget (lua_State *L, StkId a, int n) {
  TValue *k = s2v(a + 1);
  if (!ok("rawget.n", n == 2) || !ok("rawget.table", ttistable(s2v(a))))
    return REFUSE;
  UNUSED(L);
  if (tagisempty(luaH_get(hvalue(s2v(a)), k, k))) setnilvalue(k);
  return 1;
}

/* next (t [, k]) */
static int f_next (lua_State *L, StkId a, int n) {
  int more;
  if (!ok("next.n", n == 1 || n == 2) || !ok("next.table", ttistable(s2v(a))))
    return REFUSE;
  if (n == 1) setnilvalue(s2v(a + 1));
  more = luaJ_nextkey(L, hvalue(s2v(a)), s2v(a + 1), a + 1);
  if (!ok("next.key", more >= 0)) return REFUSE;  /* (or it raises the error) */
  if (!more) setnilvalue(s2v(a + 1));
  L->top.p = a + 2 + more;
  return 1 + more;
}

/* table.unpack (t [, i [, j]]) inside of the array part */
static int f_unpack (lua_State *L, StkId a, int n) {
  Table *t = rawtable(a, n);
  lua_Integer i, e, len;
  lua_Unsigned k, m;
  if (t == NULL) return REFUSE;
  optint("unpack.i", 1, 1, i);
  len = l_castU2S(luaH_getn(L, t));
  optint("unpack.e", 2, len, e);
  if (!luaJ_mutated("t1.lib.dead.unpack"))  /* (what 'luaL_len' leaves) */
    setivalue(s2v(L->top.p), len);
  if (i > e) return 0;
  if (!ok("unpack.range", i >= 1 && e <= (lua_Integer)t->asize)) return REFUSE;
  m = l_castS2U(e) - l_castS2U(i) + 1u;
  if (!ok("unpack.stack", (lua_Unsigned)(L->stack_last.p - L->top.p) > m))
    return REFUSE;
  for (k = l_castS2U(i) - 1u; k < l_castS2U(e); k++, L->top.p++) {
    lu_byte tag = *getArrTag(t, k);
    farr2val(t, k, tagisempty(tag) ? LUA_VNIL : tag, s2v(L->top.p));
  }
  return cast_int(m);
}


/* ipairs (x) */
static int f_ipairs (lua_State *L, StkId a, int n) {
  if (!ok("ipairs.n", n >= 1)) return REFUSE;
  setfvalue(s2v(L->top.p), luaJ_ipairsaux);
  setobjs2s(L, L->top.p + 1, a);
  setivalue(s2v(L->top.p + 2), 0);
  L->top.p += 3;
  return 3;
}


/* first argument: a string and its length, or NULL */
static const char *strarg (StkId a, int n, size_t *l) {
  if (!ok("strarg.n", n >= 1) || !ok("strarg.type", ttisstring(s2v(a))))
    return NULL;
  return getlstr(tsvalue(s2v(a)), *l);
}


/* 'posrelatI' and 'getendpos' of lstrlib.c, for a string of length 'l' */
l_sinline lua_Integer startpos (lua_Integer i, lua_Integer l) {
  return (i > 0) ? i : (i == 0 || i < -l) ? 1 : l + i + 1;
}
l_sinline lua_Integer endpos (lua_Integer j, lua_Integer l) {
  return (j > l) ? l : (j >= 0) ? j : (j < -l) ? 0 : l + j + 1;
}

/* string.len (s) */
static int f_len (lua_State *L, StkId a, int n) {
  size_t l;
  if (strarg(a, n, &l) == NULL) return REFUSE;
  setivalue(s2v(L->top.p), cast_st2S(l));
  L->top.p++;
  return 1;
}

/* string.byte (s [, i [, j]]) */
static int f_byte (lua_State *L, StkId a, int n) {
  size_t l;
  const char *s = strarg(a, n, &l);
  lua_Integer i, j, k;
  if (s == NULL) return REFUSE;
  optint("byte.i", 1, 1, i);
  optint("byte.j", 2, i, j);
  i = startpos(i, (lua_Integer)l);
  j = endpos(j, (lua_Integer)l);
  if (i > j) return 0;
  if (!ok("byte.n", j - i < LUA_MINSTACK)) return REFUSE;
  for (k = i; k <= j; k++, L->top.p++)
    setivalue(s2v(L->top.p), cast_uchar(s[k - 1]));
  return cast_int(j - i) + 1;
}

/* string.char (...) */
static int f_char (lua_State *L, StkId a, int n) {
  char buf[LUAI_MAXSHORTLEN];
  unsigned long long w = 0;  /* (few are written at once: see ljit_hash.h) */
  int i;
  if (!ok("char.n", n <= LUAI_MAXSHORTLEN)) return REFUSE;
  for (i = 0; i < n; i++) {
    const TValue *o = s2v(a + i);
    if (!ok("char.int", ttisinteger(o)) ||
        !ok("char.range", l_castS2U(ivalue(o)) <= UCHAR_MAX)) return REFUSE;
    buf[i] = cast_char(cast_uchar(ivalue(o)));
    w = w >> 8 | l_castS2U(ivalue(o)) << 56;
  }
  if (n > 0 && n <= 8) { w >>= 64 - 8 * n; memcpy(buf, &w, 8); }
  return pushresult(L, buf, cast_sizet(n));
}

/* string.rep (s, n) */
static int f_rep (lua_State *L, StkId a, int n) {
  char buf[LUAL_BUFFERSIZE];
  size_t l, i, all;
  const char *s = strarg(a, n, &l);
  lua_Integer k;
  if (s == NULL || !ok("rep.n", n == 2 && ttisinteger(s2v(a + 1)))) return REFUSE;
  k = ivalue(s2v(a + 1));
  if (k <= 0 || l == 0) return pushstr(L, "", 0);
  if (!ok("rep.buf", l <= sizeof(buf) && k <= (lua_Integer)(sizeof(buf) / l)))
    return REFUSE;
  all = l * cast_sizet(k);
  if (l == 1) memset(buf, *s, all);
  else for (i = 0; i < all; i += l) memcpy(buf + i, s, l);
  return pushresult(L, buf, all);
}

/* has 's' none of the characters "^$*+?.([%-"? */
int luaJ_istext (const TString *ts) {
  size_t l, i;
  const char *s = getlstr(ts, l);
#define SPECIAL(c)	((lua_Unsigned)1 << ((c) - '$'))
  for (i = 0; i < l; i++) {
    unsigned c = cast_uchar(s[i]) - '$';
    if (c < 64 && ((SPECIAL('$') | SPECIAL('%') | SPECIAL('(') | SPECIAL('*') |
        SPECIAL('+') | SPECIAL('-') | SPECIAL('.') | SPECIAL('?') | SPECIAL('[') |
        SPECIAL('^')) >> c & 1)) return 0;
  }
  return 1;
}

/* string.find (s, p [, i [, plain]]) without special characters in 'p' */
static int f_find (lua_State *L, StkId a, int n) {
  size_t l, lp;
  lua_Integer from;
  const char *s = strarg(a, n, &l), *p, *q;
  if (s == NULL || !ok("find.p", n >= 2 && ttisstring(s2v(a + 1)))) return REFUSE;
  p = getlstr(tsvalue(s2v(a + 1)), lp);
  optint("find.i", 2, 1, from);
  if (!ok("find.text", (n >= 4 && !l_isfalse(s2v(a + 3))) ||
                       luaJ_istext(tsvalue(s2v(a + 1))))) return REFUSE;
  from = startpos(from, (lua_Integer)l) - 1;
  if (ok("find.end", from <= (lua_Integer)l && lp <= l - cast_sizet(from))) {
    const char *end = s + (l - lp) + 1;  /* it cannot start there */
    for (q = s + from; ; q++) {
      if (lp > 0 && (q = (const char *)memchr(q, *p, cast_sizet(end - q))) == NULL)
        break;
      if (memcmp(q, p, lp) == 0) {
        setivalue(s2v(L->top.p), q - s + 1);
        setivalue(s2v(L->top.p + 1), (q - s) + (lua_Integer)lp);
        L->top.p += 2;
        return 2;
      }
    }
  }
  setnilvalue(s2v(L->top.p));
  L->top.p++;
  return 1;
}


/* string.sub (s, i, j), or NULL as 'newstr' */
__attribute__((flatten))  /* ('newstr' too, twice) */
TString *luaJ_h_substr (lua_State *L, const TString *str, lua_Integer i,
                        lua_Integer j) {
  const char *s = getstr(str);
  lua_Integer l = (lua_Integer)tsslen(str);
  i = startpos(i, l);
  j = endpos(j, l);
  if (i > j) s = "", i = 1, j = 0;
  return i == j ? newstr(L, s + i - 1, 1)  /* (compiled for it alone) */
                : newstr(L, s + i - 1, (size_t)(j - i) + 1);
}


/* a .. b .. c, of strings and numbers (a 'JitLibFn', for the value compiler) */
int luaJ_f_concat (lua_State *L, StkId a, int n) {
  char num[LUA_N2SBUFFSZ], *b;
  TString *ts;
  size_t l = 0;
  int i, k = -1, some = 0;  /* the last operand that is not empty; how many */
  if (luaJ_h_join(L, a, cast_uint(n), L->top.p)) {
    if (!ok("cat.gc", G(L)->GCdebt > 0)) return REFUSE;
    L->top.p++;
    return 1;
  }
  for (i = 0; i < n; i++) {
    size_t s = ttisstring(s2v(a + i)) ? tsslen(tsvalue(s2v(a + i)))
                                      : luaJ_num2str(s2v(a + i), num);
    if (s > 0) { k = i; some++; }
    l += s;
  }
  if (!ok("cat.short", l > LUAI_MAXSHORTLEN)) return REFUSE;
  if (ok("cat.one", some == 1) && ttisstring(s2v(a + k))) {  /* (the same object) */
    setobjs2s(L, L->top.p, a + k);
    L->top.p++;
    return 1;
  }
  if ((ts = newstr(L, NULL, l)) == NULL) return REFUSE;
  for (b = ts->contents, i = 0; i < n; i++, b += l) {
    const char *s = num;
    if (ttisstring(s2v(a + i))) s = getlstr(tsvalue(s2v(a + i)), l);
    else l = luaJ_num2str(s2v(a + i), num);
    memcpy(b, s, l);
  }
  setsvalue2s(L, L->top.p, ts);
  L->top.p++;
  return 1;
}


/* the last 'n' values on the stack go to 'a', with nils after them up to 8 */
static void results (lua_State *L, StkId a, int n) {
  StkId r = L->top.p - n;
  if (n > 8) n = 8;
  L->top.p = a + 8;
  for (; n > 0; n--, a++, r++) setobjs2s(L, a, r);
  memset(a, LUA_VNIL, 8 * sizeof(StackValue));  /* (a few stores; there is room) */
}

/* 'precallC' and the rest of a call, whose results are found in 'func' */
static void docall (lua_State *L, void *func) {
  StkId a = (StkId)func;
  CallInfo *ci = L->ci, *c = ci->next;
  int n;
  c->func.p = a; c->top.p = L->top.p + LUA_MINSTACK;
  c->callstatus = CIST_C;
  L->ci = c;
  lua_unlock(L);
  n = (*fvalue(s2v(a)))(L);
  lua_lock(L);
  if ((c->callstatus & CIST_TBC) && !luaJ_mutated("t1.lib.pcall.box"))
    luaF_close(L, a, CLOSEKTOP, 0);  /* (a buffer that 'gsub' did not need) */
  L->ci = ci;
  results(L, a, n);
}

/*
** The C function in slot 'a' of the n - 1 values after it, for the value compiler: its
** results replace them, with nils after them up to 8.  It is one that has no effect but
** new strings and calls nothing for such arguments.  It must not collect, as regions
** have objects in registers, so the collector is off; what it would have done is due
** after the call.  When it fails nothing has happened, and the real call does it again.
** luaJ_f_calls is for arguments of which none is an object other than a string.
*/
int luaJ_f_calls (lua_State *L, StkId a, int n) {
  global_State *g = G(L);
  CallInfo *ci = L->ci;
  lu_byte stp = g->gcstp, stopem = g->gcstopem, hooks = L->allowhook;
  ptrdiff_t errfunc = L->errfunc;
  int st;
  UNUSED(n);
  if (!ok("pcall.gc", g->GCdebt > 0) || L->hookmask || ci->next == NULL ||
      L->stack_last.p - L->top.p < JIT_CALLROOM - 8) return REFUSE;
  g->gcstp |= GCSTPGC; g->gcstopem = 1; L->errfunc = 0;
  /* an error looks for the line in the frame of the region, which need not have a pc */
  ci->u.l.savedpc = clLvalue(s2v(ci->func.p))->p->code + 1;
  st = luaD_rawrunprotected(L, docall, a);
  if (l_unlikely(st != LUA_OK)) {
    L->ci = ci; L->allowhook = hooks;
    luaD_closeprotected(L, savestack(L, a), cast(TStatus, st));  /* (its buffer) */
  }
  g->gcstp = stp; g->gcstopem = stopem; L->errfunc = errfunc;
  return st == LUA_OK ? 1 : REFUSE;
}
int luaJ_f_call (lua_State *L, StkId a, int n) {
  int j;
  for (j = 1; j < n; j++) {
    const TValue *o = s2v(a + j);
    if (!ok("pcall.fn", !ttisfunction(o)) ||
        (ttistable(o) && !ok("pcall.meta", hvalue(o)->metatable == NULL)) ||
        ttisfulluserdata(o) || ttisthread(o)) return REFUSE;
  }
  return luaJ_f_calls(L, a, n);
}

/* is it a pattern with which string.find cannot fail?  Those with captures, which may
   be strings to be made, do not count.  (Matching nests no deeper than it has items) */
int luaJ_issure (const TString *ts) {
  size_t l;
  const char *p = getlstr(ts, l), *e = p + l;
  if (l >= 100) return 0;
  while (p < e) {
    int c = *p++, set = (c == '[');
    if (c == '(' || c == ')') return 0;
    if (set && p < e && *p == '^') p++;
    if (set) c = *p++;  /* (the first one is no end) */
    do {
      if (p > e) return 0;
      if (c == '%') {
        if (p == e || (!set && (lisdigit(cast_uchar(*p)) || *p == 'b' || *p == 'f')))
          return 0;
        p++;
      }
    } while (set && (c = *p++) != ']');
  }
  return 1;
}

/* string.find with one: no error to be caught, no string made */
int luaJ_f_sure (lua_State *L, StkId a, int n) {
  UNUSED(n);
  if (L->hookmask || L->ci->next == NULL ||
      L->stack_last.p - L->top.p < JIT_CALLROOM - 8) return REFUSE;
  docall(L, a);
  return 1;
}

/* the same for string.find, mostly without a call */
int luaJ_f_find (lua_State *L, StkId a, int n) {
  int r = f_find(L, a + 1, n - 1);
  if (r == REFUSE) return luaJ_f_calls(L, a, n);
  results(L, a, r);
  return 1;
}

/* tonumber of a string, in its place */
int luaJ_f_tonumber (lua_State *L, StkId a, int n) {
  const TString *ts = tsvalue(s2v(a));
  TValue o;
  UNUSED(L); UNUSED(n);
  if (luaO_str2num(getstr(ts), &o) == tsslen(ts) + 1) { setobj2s(L, a, &o); }
  else setnilvalue(s2v(a));
  return 1;
}


/* a < b */
int luaJ_f_strless (lua_State *L, TString *a, TString *b) {
  TValue x, y;
  val_(&x).gc = obj2gco(a); settt_(&x, ctb(a->tt));
  val_(&y).gc = obj2gco(b); settt_(&y, ctb(b->tt));
  return luaJ_h_strless(L, &x, &y);
}


/* does the metatable 'mt' have the field that 'getmetatable' gives instead? */
int luaJ_f_hidden (lua_State *L, Table *mt, Table *b) {
  UNUSED(b);
  return !isempty(luaH_Hgetshortstr(mt, luaJ_name(L, NM_META)));
}

/* are these two tables equal?  2: one may have a '__eq' that says it */
int luaJ_f_tabeq (lua_State *L, Table *a, Table *b) {
  if (a == b) return 1;
  return (fasttm(L, a->metatable, TM_EQ) || fasttm(L, b->metatable, TM_EQ)) ? 2 : 0;
}


/* string.lower, string.upper (s) */
l_sinline int mapcase (lua_State *L, StkId a, int n, int how) {
  char buf[LUAL_BUFFERSIZE];
  size_t l, i;
  const char *s = strarg(a, n, &l);
  if (s == NULL || !ok("case.buf", l <= sizeof(buf))) return REFUSE;
  for (i = 0; i < l; i++)
    buf[i] = (how == 2) ? s[l - 1 - i] :
             cast_char(how ? toupper(cast_uchar(s[i])) : tolower(cast_uchar(s[i])));
  return pushresult(L, buf, l);
}

FAST(f_lower, mapcase, 0)
FAST(f_upper, mapcase, 1)
FAST(f_reverse, mapcase, 2)


/* does '%s' (luaL_tolstring) use the string itself? */
static int plainstrings (lua_State *L) {
  Table *mt = G(L)->mt[LUA_TSTRING];
  TValue v;
  return mt != NULL && tagisempty(luaH_getshortstr(mt, luaJ_name(L, NM_TOSTRING), &v));
}


/*
** string.format (f, ...): '%%'; '%[-][width]s' of a string or a number;
** '%[-|0][width]' and 'd' or 'x' of an integer, '[.digits]f' or 'g' of a number.
** The library makes a string of a number for '%s', and a box for '%f' but
** at the start of the result (it asks for a whole buffer); this does not.
*/
static int f_format (lua_State *L, StkId a, int n) {
  char buf[LUAL_BUFFERSIZE];
  char *b = buf;
  const char *const be = buf + sizeof(buf);
  int arg = 0, strs = 0;
  size_t l;
  const char *f = strarg(a, n, &l), *fe;
  if (f == NULL) return REFUSE;
  for (fe = f + l; f < fe; f++) {
    char num[LUA_N2SBUFFSZ], *const e = num + sizeof(num);
    const char *s;  /* the item without sign and padding */
    int left, zero, neg = 0, width = 0, i;
    const TValue *o;
    if (!ok("fmt.buf", be - b >= 120)) return REFUSE;  /* its MAX_ITEM */
    if (*f != '%' || *++f == '%') { *b++ = *f; continue; }
    if (!ok("fmt.arg", ++arg < n)) return REFUSE;
    o = s2v(a + arg);
    left = (*f == '-');
    zero = (*f == '0');
    f += left + zero;
    if (*f != '0')  /* (another flag) */
      for (i = 0; i < 2 && lisdigit(cast_uchar(*f)); i++)
        width = width * 10 + (*f++ - '0');
    if (*f == 's') {
      if (ttisnumber(o) && ok("fmt.nmeta", G(L)->mt[LUA_TNUMBER] == NULL))
        { l = luaJ_num2str(o, num); s = num; }
      else {
        if (!ok("fmt.s", ttisstring(o))) return REFUSE;
        if (strs++ == 0 && !ok("fmt.meta", plainstrings(L))) return REFUSE;
        s = getlstr(tsvalue(o), l);
      }
      if (!ok("fmt.sbuf", l <= cast_sizet(be - b)) ||
          !ok("fmt.szero", !zero) ||  /* (an error) */
          (left + width > 0 &&  /* idem */
           !ok("fmt.snul", memchr(s, '\0', l) == NULL)))
        return REFUSE;
    }
    else {
      if (*f == 'd' || *f == 'x') {
        lua_Integer v;
        lua_Unsigned u;
        char *p = e;
        if (ttisinteger(o)) v = ivalue(o);
        else if (!ok("fmt.d", ttisfloat(o) && luaV_flttointeger(fltvalue(o), &v, F2Ieq)))
          return REFUSE;
        u = l_castS2U(v);
        if (*f == 'x')
          do { *--p = "0123456789abcdef"[u & 15]; } while ((u >>= 4) != 0);
        else {
          unsigned long long w;
          if (width == 0 && (l = jit_int2word(v, &w)) > 0) {
            memcpy(b, &w, 8); b += l;
            continue;
          }
          neg = (v < 0);
          p = digits(p, neg ? 0u - u : u);
        }
        s = p;
      }
      else {
        int k = 6;  /* precision */
        lua_Number x = 0;
        lua_Unsigned u = 0;
        if (*f == '.')
          for (k = 0, f++, i = 0; i < 2 && lisdigit(cast_uchar(*f)); i++)
            k = k * 10 + (*f++ - '0');
        if (!ok("fmt.f", tonumberns(o, x)) ||
            decimalpoint() != '.') return REFUSE;  /* (no mutation point, as above) */
        if (*f == 'f') {
          if (!ok("fmt.prec", k <= 19) || (u = scaled(x, k)) == NOROOM) return REFUSE;
        }
        else if (*f != 'g' || !ok("fmt.gprec", k <= 18) ||
                 (k = x == 0 ? 0 : shortest(l_mathop(fabs)(x), k + (k == 0), &u)) < 0)
          return REFUSE;
        s = pointdigits(e, u, k, k > 0 ? '.' : 0);
        neg = (signbit(x) != 0);
      }
      l = cast_sizet(e - s);
    }
    width -= cast_int(l) + neg;  /* padding */
    if (!left && !zero) for (; width > 0; width--) *b++ = ' ';
    if (neg) *b++ = '-';
    if (zero) for (; width > 0; width--) *b++ = '0';
    memcpy(b, s, l); b += l;
    for (; width > 0; width--) *b++ = ' ';
  }
  if (strs && !luaJ_mutated("t1.lib.dead.meta"))
    setnilvalue(s2v(L->top.p + 2));  /* as the search for '__tostring' */
  return pushresult(L, buf, cast_sizet(b - buf));
}


/* tostring (v), a string or a number without '__tostring' */
static int f_tostring (lua_State *L, StkId a, int n) {
  if (!ok("tostr.n", n >= 1)) return REFUSE;
  if (ttisnumber(s2v(a)) && ok("tostr.nmeta", G(L)->mt[LUA_TNUMBER] == NULL)) {
    char buf[LUA_N2SBUFFSZ];
    return pushstr(L, buf, luaJ_num2str(s2v(a), buf));
  }
  if (ttisboolean(s2v(a)) && ok("tostr.bmeta", G(L)->mt[LUA_TBOOLEAN] == NULL))
    return ttistrue(s2v(a)) ? pushstr(L, "true", 4) : pushstr(L, "false", 5);
  if (!ok("tostr.s", ttisstring(s2v(a))) ||
      !ok("tostr.smeta", plainstrings(L)))
    return REFUSE;
  setobjs2s(L, L->top.p, a);
  if (!luaJ_mutated("t1.lib.dead.tostr")) setnilvalue(s2v(L->top.p + 1));
  L->top.p++;
  return 1;
}


static const struct { char lib; const char *name; JitLibFn f; } fasts[] = {
  {'t', "remove", f_remove}, {'t', "insert", f_insert}, {'t', "move", f_move},
  {'m', "min", f_min}, {'m', "max", f_max},
  {'s', "char", f_char}, {'s', "rep", f_rep}, {'s', "reverse", f_reverse},
  {'s', "lower", f_lower}, {'s', "upper", f_upper}, {'s', "format", f_format},
  {'b', "setmetatable", f_setmetatable}, {'b', "ipairs", f_ipairs},
  {'b', "rawset", f_rawset}, {'b', "tostring", f_tostring},
  {'b', "type", f_type}, {'b', "getmetatable", f_getmetatable},
  {'b', "rawget", f_rawget}, {'b', "next", f_next},
  {'t', "unpack", f_unpack}, {'s', "len", f_len},
  {'s', "byte", f_byte},
};
#define NFASTS	(sizeof(fasts) / sizeof(fasts[0]))


static const luaL_Reg *library (char lib) {
  return (lib == 't') ? luaJ_tablib : (lib == 's') ? luaJ_strlib
       : (lib == 'b') ? luaJ_baselib : luaJ_mathlib;
}

/* the C function registered as 'name' in library 'lib' */
lua_CFunction luaJ_libfn (char lib, const char *name) {
  const luaL_Reg *r = library(lib);
  if (lib == 'r') return luaJ_random;  /* (needs its state) */
  while (strcmp(r->name, name) != 0) r++;  /* (it is there) */
  return r->func;
}

/* the name of 'cf' and its library, or "" and 0 */
const char *luaJ_libname (lua_CFunction cf, char *lib) {
  const char *s;
  const luaL_Reg *r;
  for (s = "tsbm"; (*lib = *s) != 0; s++)
    for (r = library(*s); r->name != NULL; r++) if (r->func == cf) return r->name;
  return "";
}


/* the fast version of the function 'name' in library 'lib' */
JitLibFn luaJ_fastlib (char lib, const char *name) {
  size_t i = 0;
  while (fasts[i].lib != lib || strcmp(fasts[i].name, name) != 0) i++;  /* (idem) */
  return fasts[i].f;
}


/* fill 'tab' (zeroed): open addressing, with room at the end for the
   longest run, so that a search does not wrap around */
void luaJ_libinit (JitLibEntry *tab) {
  size_t i;
  for (i = 0; i < NFASTS; i++) {
    lua_CFunction cf = luaJ_libfn(fasts[i].lib, fasts[i].name);
    JitLibEntry *e = tab + luaJ_libslot(cf);
    while (e->cf != NULL) e++;
    e->cf = cf;
    e->f = fasts[i].f;
    lua_assert(e < tab + JIT_LIBTAB + JIT_LIBPAD - 1);
  }
}


/*
** Call 'f' for the function at 'func' with the arguments up to L->top
** and move its results to 'func' ('wanted' of them, or all and L->top
** after them), or return 0 with nothing done.  Guards: no hook, and
** 'precallC' would neither allocate a CallInfo nor grow the stack.
*/
int luaJ_libfast (lua_State *L, CallInfo *ci, StkId func, int wanted,
                  JitLibFn f) {
  int n;
#if defined(HARDSTACKTESTS)
  return 0;  /* precall moves the stack at every call */
#endif
  if (!ok("hook", L->hookmask == 0) || !ok("ci", ci->next != NULL) ||
      !ok("stack", L->stack_last.p - L->top.p > LUA_MINSTACK))
    return 0;
  n = f(L, func + 1, cast_int(L->top.p - func) - 1);
  if (n == REFUSE) return 0;
  luaJ_moveres(L, func, n, wanted);
  return 1;
}

#endif
