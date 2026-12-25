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
** Concatenation of 'n' strings and numbers at 'ra' with a result of at most
** MAXJOIN characters, what 'luaV_concat' does with one 'luaS_newlstr': the
** operands stay above the result (the numbers as they are).  Its length in 'b',
** or -1: not that.  An empty operand is left to it where it may write the next
** one over it, or where the result is the other one, a long string.
*/
#define MAXJOIN		240

/* may 'n' operands at 'ra', the first one a long string, fit into 'room'?  (So
   that little is copied or made text in vain; a float has three at least) */
static int mayfit (StkId ra, unsigned int n, size_t room) {
  for (; n > 0; n--, ra++) {
    const TValue *o = s2v(ra);
    size_t k = ttisfloat(o) ? 3 : 1;
    if (ttisstring(o) && (k = tsslen(tsvalue(o))) == 0) return 0;
    if (k > room) return 0;
    room -= k;
  }
  return 1;
}

__attribute__((no_sanitize("address")))
static inline int shortjoin (StkId ra, unsigned int n, char *b) {
  size_t l = 0;
  unsigned int i;
  int fits = 0;
  for (i = 0; i < n; i++) {
    const TValue *o = s2v(ra + i);
    size_t k, j;
    if (ttisnumber(o))
      k = luaJ_num2str(o, b + l);
    else if (ttisshrstring(o)) {
      const char *s = getshrstr(tsvalue(o));
      k = cast_sizet(tsvalue(o)->shrlen);
      if (!ok("empty", k > 0 || (n == 2 && !ttislngstring(s2v(ra + 1 - i))))) return -1;
      /* (what it reads past the end is in the last 8 bytes of the string) */
      for (j = 0; j < k; j += 8) memcpy(b + l + j, s + j, 8);
    }
    else {
      if (!ok("str", ttisstring(o)) || (k = tsvalue(o)->u.lnglen) > MAXJOIN ||
          (!fits && l + k > MAXJOIN / 2 &&
           !(fits = mayfit(ra + i, n - i, MAXJOIN - l)))) return -1;
      memcpy(b + l, getlngstr(tsvalue(o)), k);
    }
    l += k;
    if (!ok("len", l <= MAXJOIN)) return -1;
  }
  return cast_int(l);
}

static int shortconcat (lua_State *L, StkId ra, unsigned int n) {
  char b[2 * MAXJOIN];
  int l = shortjoin(ra, n, b);
  if (l < 0) return 0;
  setsvalue2s(L, ra, luaS_newlstr(L, b, cast_sizet(l)));
  L->top.p = ra + 1;
  return 1;
}


/* the same, to slot 'to', in a region, which keeps values where a collection does not look */
int luaJ_h_join (lua_State *L, StkId ra, unsigned int n, StkId to) {
  char b[2 * MAXJOIN];
  int l = shortjoin(ra, n, b);
  TString *ts = (l < 0) ? NULL : luaJ_newlstr(L, b, cast_sizet(l));
  if (ts == NULL) return 0;
  setsvalue2s(L, to, ts);
  return 1;
}


/*
** Make strings of the numbers among the 'n' operands at 'ra', as 'luaV_concat'
** would: the last one first, and only if all are strings or numbers (else a
** metamethod may get the number).  Returns whether there was one.
*/
static __attribute__((noinline)) int numbers (lua_State *L, StkId ra, unsigned int n) {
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
