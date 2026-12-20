/*
** $Id: ljit_s_table.c $
** Copy-and-patch JIT: TABLE family stencils
** See Copyright Notice in lua.h
**
** Owns: GETTABUP, GETTABLE, GETI, GETFIELD, SETTABUP, SETTABLE,
** SETI, SETFIELD, SELF, LEN, NEWTABLE (EXTRAARG: CONT = pc+2), SETLIST
** (EXTRAARG when k: CONT = pc+2; vB=0 reads L->top).
** Helpers and the selector live in ljit_r_table.c.  See the family
** author guide at the top of ljit_stencil.h.
**
** Every stencil mirrors its case in luaV_execute (lvm.c): the fast paths
** are the core's luaV_fastget/fastgeti/fastset/fastseti (copied as
** T_FAST* with branch hints; they inline the array part), the slow
** paths are 'Protect'-ed calls to luaV_finishget/luaV_finishset
** (metamethods: may reallocate the stack, yield or set hooks), followed
** by a base reload and a trap poll.
** Variants '__k' take the value to store (RKC) from K[C] instead of
** R[C]; NEWTABLE/SETLIST '__k' add the EXTRAARG.
*/

#define ljit_s_table_c

#include "ljit_stencil.h"
#include "lapi.h"


/* 'Protect' tail of a slow path: base and trap after a Full call */
#define T_AFTERCALL(xh)	{ JIT_RELOADBASE(); JIT_POLL(xh); }

/* as in lvm.c */
#if !defined(luai_threadyield)
#define luai_threadyield(L)	{lua_unlock(L); lua_lock(L);}
#endif

/* 'checkGC(L, c)' of lvm.c */
#define T_CHECKGC(c)  \
	{ luaC_condGC(L, (JIT_SAVEPC(), L->top.p = (c)), (void)0);  \
	  luai_threadyield(L); }

/* slow paths of GETI/SETI: luaV_finishget/finishset with an integer
   key (a TValue on the native stack cannot cross a musttail) */
LUAJ_HELPER void luaJ_h_finishgeti (lua_State *L, const TValue *t,
                                    lua_Integer k, StkId ra, lu_byte tag)
                                    LUAJ_COLD;
LUAJ_HELPER void luaJ_h_finishseti (lua_State *L, const TValue *t,
                                    lua_Integer k, TValue *val, int hres)
                                    LUAJ_COLD;

/*
** luaV_fastget/fastgeti/fastset/fastseti of lvm.h, verbatim except for
** the branch hint (GCC otherwise lays the slow path out first)
*/
#define T_FASTGET(t,k,res,f,tag) \
  (tag = (jit_unlikely(!ttistable(t)) ? LUA_VNOTABLE : f(hvalue(t), k, res)))
#define T_FASTGETI(t,k,res,tag) \
  if (jit_unlikely(!ttistable(t))) tag = LUA_VNOTABLE; \
  else { luaH_fastgeti(hvalue(t), k, res, tag); }
#define T_FASTSET(t,k,val,hres,f) \
  (hres = (jit_unlikely(!ttistable(t)) ? HNOTATABLE : f(hvalue(t), k, val)))
#define T_FASTSETI(t,k,val,hres) \
  if (jit_unlikely(!ttistable(t))) hres = HNOTATABLE; \
  else { luaH_fastseti(hvalue(t), k, val, hres); }

/* upvalue 'idx' of the running closure */
#define T_UPVAL(idx)	(clLvalue(s2v(ci->func.p))->upvals[idx]->v.p)


/*
** {======================================================
** Gets
** =======================================================
*/

JIT_STENCIL(GETTABUP) {
  StkId ra = JIT_RA;
  TValue *upval = T_UPVAL(JIT_U32(B));
  TString *key = tsvalue(JIT_KC);  /* key must be a short string */
  lu_byte tag;
  T_FASTGET(upval, key, s2v(ra), luaH_getshortstr, tag);
  if (jit_unlikely(tagisempty(tag))) {
    JIT_SAVESTATE();
    luaV_finishget(L, upval, JIT_DADDR(KC), ra, tag);
    T_AFTERCALL(X1);
  }
  JIT_NEXT();
}


JIT_STENCIL(GETTABLE) {
  StkId ra = JIT_RA;
  TValue *rb = JIT_vRB;
  TValue *rc = JIT_vRC;
  lu_byte tag;
  if (ttisinteger(rc)) {  /* fast track for integers? */
    T_FASTGETI(rb, ivalue(rc), s2v(ra), tag);
  }
  else
    T_FASTGET(rb, rc, s2v(ra), luaH_get, tag);
  if (jit_unlikely(tagisempty(tag))) {
    JIT_SAVESTATE();
    luaV_finishget(L, rb, rc, ra, tag);
    T_AFTERCALL(X1);
  }
  JIT_NEXT();
}


JIT_STENCIL(GETI) {
  StkId ra = JIT_RA;
  TValue *rb = JIT_vRB;
  lua_Integer c = (lua_Integer)JIT_S32(C);  /* S32: no 'C-1' reloc */
  lu_byte tag;
  T_FASTGETI(rb, c, s2v(ra), tag);
  if (jit_unlikely(tagisempty(tag))) {
    JIT_SAVESTATE();
    luaJ_h_finishgeti(L, rb, c, ra, tag);
    T_AFTERCALL(X1);
  }
  JIT_NEXT();
}


JIT_STENCIL(GETFIELD) {
  StkId ra = JIT_RA;
  TValue *rb = JIT_vRB;
  TString *key = tsvalue(JIT_KC);  /* key must be a short string */
  lu_byte tag;
  T_FASTGET(rb, key, s2v(ra), luaH_getshortstr, tag);
  if (jit_unlikely(tagisempty(tag))) {
    JIT_SAVESTATE();
    luaV_finishget(L, rb, JIT_DADDR(KC), ra, tag);
    T_AFTERCALL(X1);
  }
  JIT_NEXT();
}


JIT_STENCIL(SELF) {
  StkId ra = JIT_RA;
  TValue *rb = JIT_vRB;
  TString *key = tsvalue(JIT_KC);  /* key must be a short string */
  lu_byte tag;
  setobj2s(L, ra + 1, rb);
  T_FASTGET(rb, key, s2v(ra), luaH_getshortstr, tag);
  if (jit_unlikely(tagisempty(tag))) {
    JIT_SAVESTATE();
    luaV_finishget(L, rb, JIT_DADDR(KC), ra, tag);
    T_AFTERCALL(X1);
  }
  JIT_NEXT();
}


JIT_STENCIL(LEN) {
  JIT_SAVESTATE();
  luaV_objlen(L, JIT_RA, JIT_vRB);
  T_AFTERCALL(X1);
  JIT_NEXT();
}

/* }====================================================== */


/*
** {======================================================
** Sets ('rc' is RKC: R[C], or K[C] in the '__k' variants)
** =======================================================
*/

#define T_RKC(isk)	((isk) ? JIT_DADDR(KC) : JIT_vRC)

/* finish a set: barrier on success, 'Protect'-ed luaV_finishset if not */
#define T_FINISHSET(t,key,rc,hres)  \
  if (jit_likely(hres == HOK))  \
    luaV_finishfastset(L, t, rc);  \
  else {  \
    JIT_SAVESTATE();  \
    luaV_finishset(L, t, key, rc, hres);  \
    T_AFTERCALL(X1);  \
  }


#define T_SETTABUP(name,isk)  \
JIT_STENCIL(name) {  \
  int hres;  \
  TValue *upval = T_UPVAL(JIT_U32(A));  \
  TValue *rc = T_RKC(isk);  \
  TString *key = tsvalue(JIT_KB);  /* key must be a short string */  \
  T_FASTSET(upval, key, rc, hres, luaH_psetshortstr);  \
  T_FINISHSET(upval, JIT_DADDR(KB), rc, hres)  \
  JIT_NEXT();  \
}

T_SETTABUP(SETTABUP, 0)
T_SETTABUP(SETTABUP__k, 1)


#define T_SETTABLE(name,isk)  \
JIT_STENCIL(name) {  \
  StkId ra = JIT_RA;  \
  int hres;  \
  TValue *rb = JIT_vRB;  /* key (table is in 'ra') */  \
  TValue *rc = T_RKC(isk);  /* value */  \
  if (ttisinteger(rb)) {  /* fast track for integers? */  \
    T_FASTSETI(s2v(ra), ivalue(rb), rc, hres);  \
  }  \
  else {  \
    T_FASTSET(s2v(ra), rb, rc, hres, luaH_pset);  \
  }  \
  T_FINISHSET(s2v(ra), rb, rc, hres)  \
  JIT_NEXT();  \
}

T_SETTABLE(SETTABLE, 0)
T_SETTABLE(SETTABLE__k, 1)


#define T_SETI(name,isk)  \
JIT_STENCIL(name) {  \
  StkId ra = JIT_RA;  \
  int hres;  \
  lua_Integer b = (lua_Integer)JIT_S32(B);  /* S32: no 'B-1' reloc */  \
  TValue *rc = T_RKC(isk);  \
  T_FASTSETI(s2v(ra), b, rc, hres);  \
  if (jit_likely(hres == HOK))  \
    luaV_finishfastset(L, s2v(ra), rc);  \
  else {  \
    JIT_SAVESTATE();  \
    luaJ_h_finishseti(L, s2v(ra), b, rc, hres);  \
    T_AFTERCALL(X1);  \
  }  \
  JIT_NEXT();  \
}

T_SETI(SETI, 0)
T_SETI(SETI__k, 1)


#define T_SETFIELD(name,isk)  \
JIT_STENCIL(name) {  \
  StkId ra = JIT_RA;  \
  int hres;  \
  TValue *rc = T_RKC(isk);  \
  TString *key = tsvalue(JIT_KB);  /* key must be a short string */  \
  T_FASTSET(s2v(ra), key, rc, hres, luaH_psetshortstr);  \
  T_FINISHSET(s2v(ra), JIT_DADDR(KB), rc, hres)  \
  JIT_NEXT();  \
}

T_SETFIELD(SETFIELD, 0)
T_SETFIELD(SETFIELD__k, 1)

/* }====================================================== */


/*
** {======================================================
** Constructors
** =======================================================
*/

/*
** OP_NEWTABLE (always followed by its EXTRAARG: CONT = pc+2, PC1
** includes it, and an exit after it is X2).  vB is log2(hash size)+1,
** vC the array size; '__k' adds EXTRAARG * (MAXARG_vC + 1).  savedpc is
** set before the allocation too (the interpreter leaves it stale there:
** memory errors do not report positions, so this changes nothing).
*/
#define T_NEWTABLE(name,isk)  \
JIT_STENCIL(name) {  \
  StkId ra = JIT_RA;  \
  unsigned b = (unsigned)JIT_U32(B);  /* log2(hash size) + 1 */  \
  unsigned c = (unsigned)JIT_U32(C);  /* array size */  \
  Table *t;  \
  if (b > 0)  \
    b = 1u << (b - 1);  /* hash size is 2^(b - 1) */  \
  if (isk)  \
    c += (unsigned)JIT_U32(AX) * (MAXARG_vC + 1);  \
  JIT_SAVEPC();  \
  L->top.p = ra + 1;  /* correct top in case of emergency GC */  \
  t = luaH_new(L);  /* memory allocation */  \
  sethvalue2s(L, ra, t);  \
  if (b != 0 || c != 0)  \
    luaH_resize(L, t, c, b);  /* idem */  \
  T_CHECKGC(ra + 1);  \
  T_AFTERCALL(X2);  \
  JIT_NEXT();  \
}

T_NEWTABLE(NEWTABLE, 0)
T_NEWTABLE(NEWTABLE__k, 1)


/*
** OP_SETLIST: vB = 0 means "up to L->top" (set by the preceding open
** CALL/VARARG, I3); otherwise top = ci->top for emergency GCs.  '__k'
** has an EXTRAARG (CONT = pc+2).  No Lua code can run here (resizing
** the array only allocates), so neither base nor trap change.
*/
#define T_SETLIST(name,isk)  \
JIT_STENCIL(name) {  \
  StkId ra = JIT_RA;  \
  unsigned n = (unsigned)JIT_U32(B);  \
  unsigned last = (unsigned)JIT_U32(C);  \
  Table *h = hvalue(s2v(ra));  \
  if (n == 0)  \
    n = (unsigned)(L->top.p - ra) - 1;  /* get up to the top */  \
  else  \
    L->top.p = ci->top.p;  /* correct top in case of emergency GC */  \
  last += n;  \
  if (isk)  \
    last += (unsigned)JIT_U32(AX) * (MAXARG_vC + 1);  \
  if (jit_unlikely(last > h->asize)) {  /* needs more space? */  \
    JIT_SAVEPC();  \
    luaH_resizearray(L, h, last);  /* preallocate it at once */  \
  }  \
  for (; n > 0; n--) {  \
    TValue *val = s2v(ra + n);  \
    obj2arr(h, last - 1, val);  \
    last--;  \
    luaC_barrierback(L, obj2gco(h), val);  \
  }  \
  JIT_NEXT();  \
}

T_SETLIST(SETLIST, 0)
T_SETLIST(SETLIST__k, 1)

/* }====================================================== */
