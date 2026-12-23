/*
** $Id: ljit_r_table.c $
** Copy-and-patch JIT: TABLE family selector and helpers (normal ABI)
** See Copyright Notice in lua.h
**
** Owns: GETTABUP, GETTABLE, GETI, GETFIELD, SETTABUP, SETTABLE,
** SETI, SETFIELD, SELF, LEN, NEWTABLE (EXTRAARG: CONT = pc+2), SETLIST
** (EXTRAARG when k: CONT = pc+2; vB=0 reads L->top).
*/

#define ljit_r_table_c
#define LUA_CORE

#include "lprefix.h"

#include <string.h>

#include "lua.h"

#include "ljit.h"

#if defined(LUA_USE_JIT)

#include "ldebug.h"
#include "lfunc.h"
#include "lgc.h"
#include "lmem.h"
#include "lobject.h"
#include "lopcodes.h"
#include "lstate.h"
#include "ltable.h"
#include "lvm.h"

#include "ljit_emit.h"
#include "ljit_stencils.h"


LUAJ_HELPER void luaJ_h_newtable (lua_State *L, StkId ra, unsigned nh,
                                  unsigned na);
LUAJ_HELPER JIT_PN uintptr_t luaJ_h_tabslow (
    lua_State *L, CallInfo *ci, StkId base, void *cont) LUAJ_COLD;
LUAJ_HELPER JIT_PN uintptr_t luaJ_h_tabbarrier (
    lua_State *L, CallInfo *ci, StkId base, Table *h, void *cont);


/* guard 'c' unless mutation point 't1.append.<p>' drops it */
#define ok(p,c)		((c) || luaJ_mutated("t1.append." p))

/* bytes of an array part ('concretesize', ltable.c) */
#define ARRBYTES(n)	((n) * (sizeof(Value) + 1) + sizeof(unsigned))
#define SMALLARR	8  /* copied item by item */
#define NOVECTOR	_Pragma("GCC novector")

/*
** t[n + 1] = v, 'n' the size of the array part, when all its items have
** a value and 't' has neither a hash part nor a metatable: does what
** 'luaV_finishset' does, without 'rehash' (ltable.c) counting the keys.
** Keys 1 to n + 1 being all there, 'computesizes' would choose the
** smallest power of 2 that holds them, and no hash part.  Allocates and
** frees as 'luaH_resize' (ltable.c) does.  Returns 0,
** having done nothing, in any other case.  (A hot function of its own:
** GCC does not vectorize the loop inside its cold caller.)
*/
__attribute__((noinline, hot)) int luaJ_append (lua_State *L,
                    const TValue *o, lua_Integer key, const TValue *v) {
  Table *t;
  unsigned i, n, size;
  Value *arr, *old;
  lu_byte hole = 0;  /* (as wide as a tag, for the vectorizer) */
  if (!ok("table", ttistable(o))) return 0;
  t = hvalue(o);
  n = t->asize;
  if (!ok("key", l_castS2U(key) == cast(lua_Unsigned, n) + 1u) ||
      !ok("hash", isdummy(t)) ||
      !ok("mt", t->metatable == NULL) ||
      !ok("nil", !ttisnil(v)) ||  /* creates no key */
      /* n + 1 must be an array index, <= MAXASIZE (ltable.c; no mutation
         point: only a table with 2^30 items would tell) */
      n >= (1u << 24))
    return 0;
  /* with holes (t[n] ~= nil does not exclude them) 'computesizes' may
     choose a smaller array and put the key in a hash part */
  if (n <= SMALLARR) {
    NOVECTOR for (i = 0; i < n; i++)
      hole |= tagisempty(*getArrTag(t, i));
  }
  else for (i = 0; i < n; i++)
    hole |= tagisempty(*getArrTag(t, i));
  if (!ok("hole", !hole)) return 0;
  if (!luaJ_mutated("t1.append.dead"))
    sethvalue2s(L, L->top.p, t);  /* as luaV_finishset ('t' is in 'ra' too) */
  L->top.p++;
  /* luaH_resize(L, t, size, 0), 't' having no hash part */
  size = (n == 0) ? 1u : 2u << (31 - __builtin_clz(n));  /* > n */
  arr = cast(Value *, luaM_newblock(L, ARRBYTES(size))) + size;  /* may raise */
  L->top.p--;
  old = t->array;
  t->array = arr; t->asize = size;
  if (n <= SMALLARR) {
    NOVECTOR for (i = 0; i < n; i++) {
      arr[-1 - (int)i] = old[-1 - (int)i];
      *getArrTag(t, i) = (cast(lu_byte *, old) + sizeof(unsigned))[i];
    }
    NOVECTOR for (; i < size; i++) *getArrTag(t, i) = LUA_VEMPTY;
  }
  else {
    memcpy(arr - n, old - n, ARRBYTES(n));
    memset(getArrTag(t, n), LUA_VEMPTY, size - n);
  }
  *lenhint(t) = size / 2u;
  if (n > 0) luaM_freemem(L, old - n, ARRBYTES(n));
  obj2arr(t, n, v);
  if (!luaJ_mutated("t1.append.barrier"))
    luaC_barrierback(L, obj2gco(t), v);
  return 1;
}

#undef ok


/*
** Slow path of every table get/set stencil (GETTABUP, GETTABLE, GETI,
** GETFIELD, SELF, SETTABUP, SETTABLE, SETI, SETFIELD), TAIL-called with
** the stencil signature (JIT_PN, like 'luaJ_h_callslow'), so that
** the stencils' fast paths need no stack frame.  The stencil has done
** 'savestate' (savedpc = PC1, L->top = ci->top); the instruction is
** savedpc[-1].  Its fast attempts have no visible side effects, so this
** does the whole instruction from scratch, exactly as its case in
** luaV_execute (lvm.c), then the 'Protect' tail: reload base, poll the
** trap when luaV_finishget/luaV_finishset ran (lvm.c's Protect covers
** only those; with hooks on: exit before pc+1 = savedpc, X1), go on at
** 'cont' (the stencil's CONT).
*/
uintptr_t luaJ_h_tabslow (lua_State *L, CallInfo *ci, StkId base,
                          void *cont) {
  Instruction i = ci->u.l.savedpc[-1];
  LClosure *cl = clLvalue(s2v(ci->func.p));
  TValue *k = cl->p->k;
  StkId ra = base + GETARG_A(i);
  lu_byte tg;
  int hres;
  int prot = 0;  /* a 'Protect'-ed call ran (lvm.c's 'updatetrap') */
  CallInfo *nci = NULL;  /* a metamethod to run (ljit_r_mm.c) */
  switch (GET_OPCODE(i)) {
    case OP_GETTABUP: {
      TValue *upval = cl->upvals[GETARG_B(i)]->v.p;
      TValue *rc = k + GETARG_C(i);
      luaV_fastget(upval, tsvalue(rc), s2v(ra), luaH_getshortstr, tg);
      if (tagisempty(tg))
        { nci = luaJ_mmget(L, ci, upval, rc, ra, tg, cont); prot = 1; }
      break;
    }
    case OP_GETTABLE: {
      TValue *rb = s2v(base + GETARG_B(i));
      TValue *rc = s2v(base + GETARG_C(i));
      if (ttisinteger(rc)) {
        luaV_fastgeti(rb, ivalue(rc), s2v(ra), tg);
      }
      else
        luaV_fastget(rb, rc, s2v(ra), luaH_get, tg);
      if (tagisempty(tg))
        { nci = luaJ_mmget(L, ci, rb, rc, ra, tg, cont); prot = 1; }
      break;
    }
    case OP_GETI: {
      TValue *rb = s2v(base + GETARG_B(i));
      int c = GETARG_C(i);
      luaV_fastgeti(rb, c, s2v(ra), tg);
      if (tagisempty(tg)) {
        TValue key;
        setivalue(&key, c);
        { nci = luaJ_mmget(L, ci, rb, &key, ra, tg, cont); prot = 1; }
      }
      break;
    }
    case OP_GETFIELD: {
      TValue *rb = s2v(base + GETARG_B(i));
      TValue *rc = k + GETARG_C(i);
      luaV_fastget(rb, tsvalue(rc), s2v(ra), luaH_getshortstr, tg);
      if (tagisempty(tg))
        { nci = luaJ_mmget(L, ci, rb, rc, ra, tg, cont); prot = 1; }
      break;
    }
    case OP_SELF: {
      TValue *rb = s2v(base + GETARG_B(i));
      TValue *rc = k + GETARG_C(i);
      setobj2s(L, ra + 1, rb);
      luaV_fastget(rb, tsvalue(rc), s2v(ra), luaH_getshortstr, tg);
      if (tagisempty(tg))
        { nci = luaJ_mmget(L, ci, rb, rc, ra, tg, cont); prot = 1; }
      break;
    }
    case OP_SETTABUP: {
      TValue *upval = cl->upvals[GETARG_A(i)]->v.p;
      TValue *rb = k + GETARG_B(i);
      TValue *rc = TESTARG_k(i) ? k + GETARG_C(i) : s2v(base + GETARG_C(i));
      luaV_fastset(upval, tsvalue(rb), rc, hres, luaH_psetshortstr);
      if (hres == HOK)
        luaV_finishfastset(L, upval, rc);
      else
        { luaV_finishset(L, upval, rb, rc, hres); prot = 1; }
      break;
    }
    case OP_SETTABLE: {
      TValue *rb = s2v(base + GETARG_B(i));
      TValue *rc = TESTARG_k(i) ? k + GETARG_C(i) : s2v(base + GETARG_C(i));
      if (ttisinteger(rb)) {
        if (luaJ_append(L, s2v(ra), ivalue(rb), rc))
          { prot = !luaJ_mutated("t1.append.poll"); break; }
        luaV_fastseti(s2v(ra), ivalue(rb), rc, hres);
      }
      else {
        luaV_fastset(s2v(ra), rb, rc, hres, luaH_pset);
      }
      if (hres == HOK)
        luaV_finishfastset(L, s2v(ra), rc);
      else
        { luaV_finishset(L, s2v(ra), rb, rc, hres); prot = 1; }
      break;
    }
    case OP_SETI: {
      int b = GETARG_B(i);
      TValue *rc = TESTARG_k(i) ? k + GETARG_C(i) : s2v(base + GETARG_C(i));
      if (luaJ_append(L, s2v(ra), b, rc))
        { prot = !luaJ_mutated("t1.append.poll"); break; }
      luaV_fastseti(s2v(ra), b, rc, hres);
      if (hres == HOK)
        luaV_finishfastset(L, s2v(ra), rc);
      else {
        TValue key;
        setivalue(&key, b);
        { luaV_finishset(L, s2v(ra), &key, rc, hres); prot = 1; }
      }
      break;
    }
    case OP_SETFIELD: {
      TValue *rb = k + GETARG_B(i);
      TValue *rc = TESTARG_k(i) ? k + GETARG_C(i) : s2v(base + GETARG_C(i));
      luaV_fastset(s2v(ra), tsvalue(rb), rc, hres, luaH_psetshortstr);
      if (hres == HOK)
        luaV_finishfastset(L, s2v(ra), rc);
      else
        { luaV_finishset(L, s2v(ra), rb, rc, hres); prot = 1; }
      break;
    }
    default: lua_assert(0);
  }
  if (nci != NULL) {
    JitCont entry = (JitCont)ci_func(nci)->p->jit_entry;
    JIT_CONTINUE(entry, luaJ_h_tabslow, nci, nci->func.p + 1, NULL);
  }
  base = ci->func.p + 1;  /* 'Protect' */
  /* only after luaV_finishget/finishset, as lvm.c: a hit of the fast
     path there does not refresh the interpreter's trap */
  if (l_unlikely(ci->u.l.trap) &&
      (prot || luaJ_mutated("t1.tabslow.protonly"))) {
    if (L->hookmask == 0)
      ci->u.l.trap = 0;
    else  /* exit before pc+1 (X1): savedpc already points there */
      return (uintptr_t)ci | J_INTERP;
  }
  { JIT_CONTINUE((JitCont)cont, luaJ_h_tabslow, ci, base, NULL); }
}


/*
** GC barrier of a fast table set ('luaC_barrierback' with the barrier
** needed), TAIL-called so that the stencil needs no frame; 'cont' is
** the stencil's CONT.  luaC_barrierback_ only marks: no GC step, no
** stack movement, nothing to poll.
*/
uintptr_t luaJ_h_tabbarrier (lua_State *L, CallInfo *ci, StkId base,
                             Table *h, void *cont) {
  luaC_barrierback_(L, obj2gco(h));
  { JIT_CONTINUE((JitCont)cont, luaJ_h_tabbarrier, ci, base, NULL, NULL); }
}


/*
** OP_NEWTABLE: 'luaH_new', the table in 'ra', then what 'luaH_resize'
** does for an empty table: the same blocks in the same order (array,
** then hash), without its copy of the old parts.  Hash parts with a
** 'lastfree' field (8 nodes or more, ltable.c) go to luaH_resize.
** Layout of the parts: ltable.h.
*/
void luaJ_h_newtable (lua_State *L, StkId ra, unsigned nh, unsigned na) {
  Table *t = luaH_new(L);  /* memory allocation */
  sethvalue2s(L, ra, t);
  if (nh >= 8 && !luaJ_mutated("t1.newtable.lastfree")) {
    luaH_resize(L, t, na, nh);  /* idem */
    return;
  }
  if (na > 0) {
    Value *a = cast(Value *, luaM_malloc_(L,
                      na * (sizeof(Value) + 1) + sizeof(unsigned), 0));
    t->array = a + na;  /* between values and tags */
    *lenhint(t) = na / 2u;
    memset(getArrTag(t, 0), LUA_VEMPTY, na);
    t->asize = na;
  }
  if (nh > 0) {
    unsigned i;
    Node *n = cast(Node *, luaM_malloc_(L, nh * sizeof(Node), 0));
    for (i = 0; i < nh; i++) {
      gnext(&n[i]) = 0;
      setnilkey(&n[i]);
      setempty(gval(&n[i]));
    }
    t->node = n;
    t->lsizenode = cast_byte(nh >> 1);  /* log2 of 1, 2, 4 */
    setnodummy(t);
  }
}


/*
** Stencil for the instruction at 'pc' (an opcode this family owns), or
** JIT_ST_NONE for the default 'jit_st_<OPNAME>' (or the exit stub).
*/
int luaJ_select_table (JitCtx *J, int pc) {
  Instruction i = luaJ_instr(J, pc);
  int k = (int)getarg(i, POS_k, 1);  /* RKC is a constant? EXTRAARG? */
  switch (GET_OPCODE(i)) {
    case OP_SETTABUP: return k ? JIT_ST_SETTABUP__k : JIT_ST_SETTABUP;
    case OP_SETTABLE: return k ? JIT_ST_SETTABLE__k : JIT_ST_SETTABLE;
    case OP_SETI: return k ? JIT_ST_SETI__k : JIT_ST_SETI;
    case OP_SETFIELD: return k ? JIT_ST_SETFIELD__k : JIT_ST_SETFIELD;
    case OP_NEWTABLE: return k ? JIT_ST_NEWTABLE__k : JIT_ST_NEWTABLE;
    case OP_SETLIST: return k ? JIT_ST_SETLIST__k : JIT_ST_SETLIST;
    default: return JIT_ST_NONE;  /* default stencil */
  }
}

#endif
