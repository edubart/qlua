/*
** $Id: ljit_table.h $
** 'table.sort' and 'table.concat' without the C API, for ltablib.c (which
** includes this after its own functions), by the same steps as there.  An
** array of integers, of floats or of strings without an order function is
** sorted in its place, since nothing else can run meanwhile.
** See Copyright Notice in lua.h
*/

#ifndef ljit_table_h
#define ljit_table_h

#if defined(LUA_USE_JIT)

#include "lapi.h"
#include "ldebug.h"
#include "ldo.h"
#include "lgc.h"
#include "ljit.h"
#include "lobject.h"
#include "lstate.h"
#include "lstring.h"
#include "ltable.h"
#include "lvm.h"

/* the type of all items; S_COLL is for strings ordered by a locale */
enum {S_INT = LUA_VNUMINT, S_FLT = LUA_VNUMFLT, S_STR = LUA_TSTRING, S_COLL};

/* do strings have the order of their bytes? */
#if defined(__GLIBC__)
#include <langinfo.h>
#define bytesorder()	(nl_langinfo(_NL_COLLATE_NRULES) == NULL)
#else
#define bytesorder()	0
#endif

typedef void (*Sorter) (lua_State *L, Table *h, IdxT lo, IdxT up,
                        unsigned rnd);

#define item(i)		(*getArrVal(h, (i) - 1))
#define itemtag(i)	(*getArrTag(h, (i) - 1))


/* 'l_strcmp(a, b) < 0' for that order */
l_sinline int strless (const TString *a, const TString *b) {
  size_t la, lb, i;
  const char *x = getlstr(a, la), *y = getlstr(b, lb);
  const size_t l = (la < lb) ? la : lb;
  for (i = 0; i + 8 <= l; i += 8) {  /* go past what is equal */
    lua_Integer p, q;
    memcpy(&p, x + i, 8); memcpy(&q, y + i, 8);
    if (p != q) break;
  }
  for (; i < l; i++)
    if (x[i] != y[i]) return cast_uchar(x[i]) < cast_uchar(y[i]);
  return la < lb;
}


l_sinline int isless (lua_State *L, Value x, Value y, int type) {
  if (type == S_INT) return x.i < y.i;
  else if (type == S_FLT) return luai_numlt(x.n, y.n);
  else if (type == S_STR) return strless(gco2ts(x.gc), gco2ts(y.gc));
  else {
    TValue a, b;
    setsvalue(L, &a, gco2ts(x.gc));
    setsvalue(L, &b, gco2ts(y.gc));
    return luaV_lessthan(L, &a, &b);
  }
}


l_sinline void swap (Table *h, IdxT i, IdxT j, int type) {
  Value v = item(i);
  item(i) = item(j); item(j) = v;
  if (type == S_STR || type == S_COLL) {
    lu_byte t = itemtag(i);
    itemtag(i) = itemtag(j); itemtag(j) = t;
  }
}


/* 'auxsort' and 'partition' */
static inline __attribute__((always_inline)) void sortitems (lua_State *L,
             Table *h, IdxT lo, IdxT up, unsigned rnd, int type, Sorter self) {
  while (lo < up) {
    IdxT i, j, p, n;
    Value v;
    if (isless(L, item(up), item(lo), type)) swap(h, lo, up, type);
    if (up - lo == 1) return;
    p = (up - lo < RANLIMIT || rnd == 0) ? (lo + up)/2
                                         : choosePivot(lo, up, rnd);
    if (isless(L, item(p), item(lo), type)) swap(h, p, lo, type);
    else if (isless(L, item(up), item(p), type)) swap(h, p, up, type);
    if (up - lo == 2) return;
    v = item(p);
    swap(h, p, up - 1, type);
    for (i = lo, j = up - 1;;) {
      while (isless(L, item(++i), v, type))
        if (l_unlikely(i == up - 1))
          luaL_error(L, "invalid order function for sorting");
      while (isless(L, v, item(--j), type))
        if (l_unlikely(j < i))
          luaL_error(L, "invalid order function for sorting");
      if (j < i) break;
      swap(h, i, j, type);
    }
    swap(h, up - 1, i, type);
    if (i - lo < up - i) {
      self(L, h, lo, i - 1, rnd);
      n = i - lo; lo = i + 1;
    }
    else {
      self(L, h, i + 1, up, rnd);
      n = up - i; up = i - 1;
    }
    if ((up - lo) / 128 > n) rnd = l_randomizePivot(L);
  }
}

static void sortints (lua_State *L, Table *h, IdxT lo, IdxT up, unsigned rnd) {
  sortitems(L, h, lo, up, rnd, S_INT, sortints);
}

static void sortflts (lua_State *L, Table *h, IdxT lo, IdxT up, unsigned rnd) {
  sortitems(L, h, lo, up, rnd, S_FLT, sortflts);
}

static void sortstrs (lua_State *L, Table *h, IdxT lo, IdxT up, unsigned rnd) {
  sortitems(L, h, lo, up, rnd, S_STR, sortstrs);
}


static void sortcoll (lua_State *L, Table *h, IdxT lo, IdxT up, unsigned rnd) {
  sortitems(L, h, lo, up, rnd, S_COLL, sortcoll);
}


/*
** With an order function anything can happen between two steps.  So the
** values are in the stack, after the table and the function, and tables and
** calls that are not as usual go through the API, each time.
*/
#define slot(n)		(L->ci->func.p + (n))
enum {S_TABLE = 1, S_FUNC, S_PIVOT, S_X, S_Y};

l_sinline void get (lua_State *L, IdxT i, int to) {
  const TValue *t = s2v(slot(S_TABLE));
  if (l_likely(ttistable(t) && i - 1 < hvalue(t)->asize)) {
    const Table *h = hvalue(t);
    const lu_byte tag = itemtag(i);
    if (l_likely(!tagisempty(tag))) {
      TValue *v = s2v(slot(to));
      farr2val(h, i - 1, tag, v);
      return;
    }
  }
  lua_geti(L, S_TABLE, l_castU2S(i));
  lua_replace(L, to);
}

l_sinline void put (lua_State *L, IdxT i, int from) {
  const TValue *t = s2v(slot(S_TABLE));
  if (l_likely(ttistable(t) && i - 1 < hvalue(t)->asize &&
               !tagisempty(*getArrTag(hvalue(t), i - 1)))) {
    Table *h = hvalue(t);
    const TValue *v = s2v(slot(from));
    obj2arr(h, i - 1, v);
    luaC_barrierback(L, obj2gco(h), v);
  }
  else {
    lua_pushvalue(L, from);
    lua_seti(L, S_TABLE, l_castU2S(i));
  }
}

/* call the order function, as 'luaD_callnoyield' does */
l_sinline int ordered (lua_State *L, int x, int y) {
  const StkId func = L->top.p;
  CallInfo *ci = L->ci->next;
  const TValue *f = s2v(slot(S_FUNC));
  setobj2s(L, func, f);
  setobjs2s(L, func + 1, slot(x));
  setobjs2s(L, func + 2, slot(y));
  L->top.p = func + 3;
  lua_lock(L);
  if (l_likely(ttisLclosure(f) && ci != NULL &&
               clLvalue(f)->p->numparams <= 2 &&
               L->stack_last.p - L->top.p > clLvalue(f)->p->maxstacksize &&
               getCcalls(L) < LUAI_MAXCCALLS - 1)) {
    const Proto *p = clLvalue(f)->p;
    ci->func.p = func;
    ci->top.p = func + 1 + p->maxstacksize;
    ci->callstatus = (1 + 1) | CIST_FRESH;
    ci->u.l.savedpc = p->code;
    L->ci = ci;
    L->nCcalls += nyci;
    luaJ_execute(L, ci);
    L->nCcalls -= nyci;
  }
  else luaD_callnoyield(L, func, 1);
  lua_unlock(L);
  L->top.p--;
  return !l_isfalse(s2v(L->top.p));
}


/* 'auxsort' and 'partition' */
static void sortcalls (lua_State *L, IdxT lo, IdxT up, unsigned rnd) {
  while (lo < up) {
    IdxT i, j, p, n;
    get(L, lo, S_X); get(L, up, S_Y);
    if (ordered(L, S_Y, S_X)) { put(L, lo, S_Y); put(L, up, S_X); }
    if (up - lo == 1) return;
    p = (up - lo < RANLIMIT || rnd == 0) ? (lo + up)/2
                                         : choosePivot(lo, up, rnd);
    get(L, p, S_X); get(L, lo, S_Y);
    if (ordered(L, S_X, S_Y)) { put(L, p, S_Y); put(L, lo, S_X); }
    else {
      get(L, up, S_Y);
      if (ordered(L, S_Y, S_X)) { put(L, p, S_Y); put(L, up, S_X); }
    }
    if (up - lo == 2) return;
    get(L, p, S_PIVOT); get(L, up - 1, S_Y);
    put(L, p, S_Y); put(L, up - 1, S_PIVOT);
    for (i = lo, j = up - 1;;) {
      while (get(L, ++i, S_X), ordered(L, S_X, S_PIVOT))
        if (l_unlikely(i == up - 1))
          luaL_error(L, "invalid order function for sorting");
      while (get(L, --j, S_Y), ordered(L, S_PIVOT, S_Y))
        if (l_unlikely(j < i))
          luaL_error(L, "invalid order function for sorting");
      if (j < i) break;
      put(L, i, S_Y); put(L, j, S_X);
    }
    put(L, up - 1, S_X); put(L, i, S_PIVOT);
    if (i - lo < up - i) {
      sortcalls(L, lo, i - 1, rnd);
      n = i - lo; lo = i + 1;
    }
    else {
      sortcalls(L, i + 1, up, rnd);
      n = up - i; up = i - 1;
    }
    if ((up - lo) / 128 > n) rnd = l_randomizePivot(L);
  }
}


static int fast_sort (lua_State *L) {
  const TValue *t = s2v(L->ci->func.p + 1);
  if (lua_isnoneornil(L, 2) && lua_istable(L, 1) &&
      hvalue(t)->metatable == NULL) {
    Table *h = hvalue(t);
    lua_Unsigned n = luaH_getn(L, h), i;
    if (n <= 1) return 0;
    if (n <= h->asize && n < cast_uint(INT_MAX)) {
      int type = itemtag(1), strs = (novariant(type) == LUA_TSTRING);
      for (i = 2; i <= n; i++)
        if (strs ? novariant(itemtag(i)) != LUA_TSTRING : itemtag(i) != type)
          return sort(L);
      if (type == S_INT) sortints(L, h, 1, cast(IdxT, n), 0);
      else if (type == S_FLT) sortflts(L, h, 1, cast(IdxT, n), 0);
      else if (!strs) return sort(L);
      else if (bytesorder()) sortstrs(L, h, 1, cast(IdxT, n), 0);
      else sortcoll(L, h, 1, cast(IdxT, n), 0);
      return 0;
    }
  }
  else if (lua_isfunction(L, 2)) {
    lua_Integer n = (ttistable(t) && hvalue(t)->metatable == NULL)
                    ? l_castU2S(luaH_getn(L, hvalue(t)))
                    : aux_getn(L, 1, TAB_RW);
    if (n > 1) {
      luaL_argcheck(L, n < INT_MAX, 1, "array too big");
      lua_settop(L, S_Y);
      sortcalls(L, 1, (IdxT)n, 0);
    }
    return 0;
  }
  return sort(L);
}


/* 'addfield'; a string that has room in the buffer is copied from its table */
l_sinline void additem (lua_State *L, luaL_Buffer *b, lua_Integer i) {
  const TValue *t = s2v(L->ci->func.p + 1);
  if (l_likely(ttistable(t))) {
    Table *h = hvalue(t);
    const lua_Unsigned u = l_castS2U(i) - 1u;
    if (u < h->asize && novariant(*getArrTag(h, u)) == LUA_TSTRING) {
      size_t l;
      const char *s = getlstr(gco2ts(getArrVal(h, u)->gc), l);
      if (l <= b->size - b->n) {
        memcpy(b->b + b->n, s, l);
        b->n += l;
        return;
      }
    }
  }
  addfield(L, b, i);
}


static int fast_concat (lua_State *L) {
  luaL_Buffer b;
  size_t lsep;
  const char *sep;
  lua_Integer i, last;
  if (!lua_istable(L, 1)) return tconcat(L);
  last = luaL_len(L, 1);
  sep = luaL_optlstring(L, 2, "", &lsep);
  i = luaL_optinteger(L, 3, 1);
  last = luaL_optinteger(L, 4, last);
  luaL_buffinit(L, &b);
  for (; i < last; i++) {
    additem(L, &b, i);
    luaL_addlstring(&b, sep, lsep);
  }
  if (i == last)  /* add last value (if interval was not empty) */
    additem(L, &b, i);
  luaL_pushresult(&b);
  return 1;
}

/* (from here on, for the list of functions) */
#define sort		fast_sort
#define tconcat		fast_concat

#endif

#endif
