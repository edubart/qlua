/*
** $Id: ljit_r_load.c $
** Copy-and-patch JIT: LOAD family helpers (normal ABI)
** See Copyright Notice in lua.h
**
** Of the opcodes of ljit_s_load.c these have a helper: CLOSURE, CONCAT,
** CLOSE, TBC and ERRNNIL.
*/

#define ljit_r_load_c
#define LUA_CORE

#include "lprefix.h"

#include "lua.h"

#include "ljit.h"

#if defined(LUA_USE_JIT)

#include <string.h>

#include "lapi.h"
#include "ldebug.h"
#include "lfunc.h"
#include "lgc.h"
#include "lstate.h"
#include "lstring.h"
#include "lvm.h"

#include "ljit_emit.h"


/* prototypes of the helpers declared in ljit_s_load.c */
LUAJ_HELPER int luaJ_h_closure (lua_State *L, CallInfo *ci, StkId ra,
                                unsigned int bx);
LUAJ_HELPER void luaJ_h_concat (lua_State *L, CallInfo *ci, StkId ra,
                                unsigned int n);
LUAJ_HELPER void luaJ_h_close (lua_State *L, CallInfo *ci, StkId ra);
LUAJ_HELPER void luaJ_h_tbc (lua_State *L, CallInfo *ci, StkId ra);
LUAJ_HELPER l_noret luaJ_h_errnnil (lua_State *L, CallInfo *ci,
                                    unsigned int bx) LUAJ_COLD;


/*
** OP_CLOSURE: 'halfProtect(pushclosure(...))' + 'checkGC(L, ra + 1)'
** (lvm.c).  The stencil already set savedpc; it reloads base and, when
** this returns 1 (a GC step ran: checkGC's 'updatetrap'; finalizers may
** have run), polls the trap.
*/
int luaJ_h_closure (lua_State *L, CallInfo *ci, StkId ra,
                    unsigned int bx) {
  int gc = 0;
  LClosure *cl = clLvalue(s2v(ci->func.p));
  StkId base = ci->func.p + 1;
  UpVal **encup = cl->upvals;
  Proto *p = cl->p->p[bx];
  int nup = p->sizeupvalues;
  Upvaldesc *uv = p->upvalues;
  LClosure *ncl;
  int i;
  L->top.p = ci->top.p;  /* 'savestate' */
  ncl = luaF_newLclosure(L, nup);
  ncl->p = p;
  setclLvalue2s(L, ra, ncl);  /* anchor new closure in stack */
  for (i = 0; i < nup; i++) {  /* fill in its upvalues */
    if (uv[i].instack)  /* upvalue refers to local variable? */
      ncl->upvals[i] = luaF_findupval(L, base + uv[i].idx);
    else  /* get upvalue from enclosing function */
      ncl->upvals[i] = encup[uv[i].idx];
    luaC_objbarrier(L, ncl, ncl->upvals[i]);
  }
  luaC_condGC(L, L->top.p = ra + 1, gc = 1);
  luai_threadyield(L);
  return gc;
}


/* guard 'c' unless mutation point 't1.concat.<p>' drops it */
#define ok(p,c)		((c) || luaJ_mutated("t1.concat." p))

/*
** Concatenation of 'n' short strings and numbers at 'ra' with a short result,
** what 'luaV_concat' does with one 'luaS_newlstr': the operands stay above the
** result (the numbers as they are).  0: not that.  An empty operand of several is left to it, for it may
** write the next one over it.
*/
static int shortconcat (lua_State *L, StkId ra, unsigned int n) {
  char b[LUAI_MAXSHORTLEN + LUA_N2SBUFFSZ];
  size_t l = 0;
  unsigned int i;
  for (i = 0; i < n; i++) {
    const TValue *o = s2v(ra + i);
    const char *s;
    size_t k;
    if (ttisnumber(o)) {
      l += luaJ_num2str(o, b + l);
      if (!ok("numlen", l <= LUAI_MAXSHORTLEN)) return 0;
      continue;
    }
    if (!ok("str", ttisshrstring(o))) return 0;
    k = cast_sizet(tsvalue(o)->shrlen);
    s = getshrstr(tsvalue(o));
    if (!ok("len", k <= LUAI_MAXSHORTLEN - l) || !ok("empty", k > 0 || n == 2)) return 0;
    if (k >= 8) {  /* (without a call; the ends overlap) */
      size_t j;
      for (j = 0; j + 8 < k; j += 8) memcpy(b + l + j, s + j, 8);
      memcpy(b + l + k - 8, s + k - 8, 8);
    }
    else if (k >= 4) {
      memcpy(b + l, s, 4); memcpy(b + l + k - 4, s + k - 4, 4);
    }
    else {
      size_t j;
      for (j = 0; j < k; j++) b[l + j] = s[j];
    }
    l += k;
  }
  setsvalue2s(L, ra, luaS_newlstr(L, b, l));
  L->top.p = ra + 1;
  return 1;
}


/*
** Make strings of the numbers among the 'n' operands at 'ra', as 'luaV_concat'
** would: the last one first, and only if all are strings or numbers (else a
** metamethod may get the number).  Returns whether there was one.
*/
static int numbers (lua_State *L, StkId ra, unsigned int n) {
  unsigned int i, some = 0;
  for (i = 0; i < n; i++) {
    if (!ok("num", ttisstring(s2v(ra + i)) || ttisnumber(s2v(ra + i)))) return 0;
    some |= ttisnumber(s2v(ra + i));
  }
  for (i = n; some && i-- > 0; ) {
    if (ttisnumber(s2v(ra + i))) {
      char b[LUA_N2SBUFFSZ];
      size_t l = luaJ_num2str(s2v(ra + i), b);
      setsvalue2s(L, ra + i, luaS_newlstr(L, b, l));
    }
  }
  return cast_int(some);
}


/*
** OP_CONCAT: 'L->top = ra + n; ProtectNT(luaV_concat(L, n));
** checkGC(L, L->top)'.  A yield inside a __concat metamethod is
** completed by 'luaV_finishOp' (savedpc - 1 is this CONCAT).
*/
void luaJ_h_concat (lua_State *L, CallInfo *ci, StkId ra, unsigned int n) {
  (void)ci;
  L->top.p = ra + n;  /* mark the end of concat operands */
  if (!shortconcat(L, ra, n)) {
    if (!numbers(L, ra, n) || !shortconcat(L, ra, n))
      luaV_concat(L, cast_int(n));
  }
  luaC_condGC(L, (void)0, (void)0);  /* 'luaV_concat' ensures correct top */
  luai_threadyield(L);
}


/*
** OP_CLOSE: 'Protect(luaF_close(L, ra, LUA_OK, 1))'.  After a yield in
** a __close metamethod, 'luaV_finishOp' backs savedpc up so that the
** interpreter re-executes the CLOSE.
*/
void luaJ_h_close (lua_State *L, CallInfo *ci, StkId ra) {
  L->top.p = ci->top.p;
  luaF_close(L, ra, LUA_OK, 1);
}


/* OP_TBC: 'halfProtect(luaF_newtbcupval(L, ra))' */
void luaJ_h_tbc (lua_State *L, CallInfo *ci, StkId ra) {
  L->top.p = ci->top.p;
  luaF_newtbcupval(L, ra);
}


/* OP_ERRNNIL with R[A] ~= nil: 'halfProtect(luaG_errnnil(...))' */
l_noret luaJ_h_errnnil (lua_State *L, CallInfo *ci, unsigned int bx) {
  L->top.p = ci->top.p;
  luaG_errnnil(L, clLvalue(s2v(ci->func.p)), cast_int(bx));
}

#endif
