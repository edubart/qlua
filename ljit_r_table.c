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


/* a continuation in compiled code (stencil signature, see ljit_stencil.h) */
typedef __attribute__((preserve_none)) uintptr_t (*JitCont) (
    lua_State *L, CallInfo *ci, StkId base);

LUAJ_HELPER void luaJ_h_newtable (lua_State *L, StkId ra, unsigned nh,
                                  unsigned na);
LUAJ_HELPER __attribute__((preserve_none)) uintptr_t luaJ_h_tabslow (
    lua_State *L, CallInfo *ci, StkId base, void *cont) LUAJ_COLD;
LUAJ_HELPER __attribute__((preserve_none)) uintptr_t luaJ_h_tabbarrier (
    lua_State *L, CallInfo *ci, StkId base, Table *h, void *cont);


/*
** Slow path of every table get/set stencil (GETTABUP, GETTABLE, GETI,
** GETFIELD, SELF, SETTABUP, SETTABLE, SETI, SETFIELD), TAIL-called with
** the stencil signature (preserve_none, like 'luaJ_h_callslow'), so that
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
  switch (GET_OPCODE(i)) {
    case OP_GETTABUP: {
      TValue *upval = cl->upvals[GETARG_B(i)]->v.p;
      TValue *rc = k + GETARG_C(i);
      luaV_fastget(upval, tsvalue(rc), s2v(ra), luaH_getshortstr, tg);
      if (tagisempty(tg))
        { luaV_finishget(L, upval, rc, ra, tg); prot = 1; }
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
        { luaV_finishget(L, rb, rc, ra, tg); prot = 1; }
      break;
    }
    case OP_GETI: {
      TValue *rb = s2v(base + GETARG_B(i));
      int c = GETARG_C(i);
      luaV_fastgeti(rb, c, s2v(ra), tg);
      if (tagisempty(tg)) {
        TValue key;
        setivalue(&key, c);
        { luaV_finishget(L, rb, &key, ra, tg); prot = 1; }
      }
      break;
    }
    case OP_GETFIELD: {
      TValue *rb = s2v(base + GETARG_B(i));
      TValue *rc = k + GETARG_C(i);
      luaV_fastget(rb, tsvalue(rc), s2v(ra), luaH_getshortstr, tg);
      if (tagisempty(tg))
        { luaV_finishget(L, rb, rc, ra, tg); prot = 1; }
      break;
    }
    case OP_SELF: {
      TValue *rb = s2v(base + GETARG_B(i));
      TValue *rc = k + GETARG_C(i);
      setobj2s(L, ra + 1, rb);
      luaV_fastget(rb, tsvalue(rc), s2v(ra), luaH_getshortstr, tg);
      if (tagisempty(tg))
        { luaV_finishget(L, rb, rc, ra, tg); prot = 1; }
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
  { __attribute__((musttail)) return ((JitCont)cont)(L, ci, base); }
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
  { __attribute__((musttail)) return ((JitCont)cont)(L, ci, base); }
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
