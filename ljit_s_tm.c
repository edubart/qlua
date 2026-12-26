/*
** $Id: ljit_s_tm.c $
** Copy-and-patch JIT, tier 2: register-preserving copies of the tier-1
** stencils (ljit_r_tr.c), and access to upvalues, arrays and fields
** See Copyright Notice in lua.h
**
** The tier-1 families are compiled a second time with the tier-2
** signature (JIT_T2MODE): operands and result in their Lua slots as in
** tier 1, but the integer and float registers of a region pass through.
** What tier 1 does in a helper or in the core leaves through X0 before
** any side effect that is not idempotent: tier 1 runs the instruction again.
** Names: 'tm_<tier-1 name>'.
*/

#define ljit_s_tm_c

#define JIT_T2MODE

#include "ljit_stencil.h"
#include "ljit_hash.h"
#include "ljit_t2regs.h"

#undef JIT_STENCIL
#undef JIT_STENCIL_STRAIGHT
#undef JIT_NEXT
#undef JIT_GOTO
#define JIT_STENCIL(name)	JIT_PN uintptr_t jit_st_tm_##name (T2_PARAMS)
#define JIT_STENCIL_STRAIGHT(name)	JIT_STENCIL(name)
#define JIT_NEXT()	T2_NEXT()
#define JIT_GOTO(h)	T2_GOTO(h)

/* what follows is rare: it, not the usual path, moves the arguments whose
   registers it needs, and has no value of that path in a register */
#if defined(JIT_T2_I7)
#define T2_MOVED(r)  \
	{ __typeof__(r) m_; __asm__ ("movq %1, %0" : "=rm"(m_) : "r"(r)); r = m_; }
#else
#define T2_MOVED(r)
#endif
#define T_COLDREGS()  \
	{ __asm__ volatile ("" : : : "memory"); T2_MOVED(gi1) T2_MOVED(gi2) T2_MOVED(base) }

#include "ljit_s_table.c"
#include "ljit_s_load.c"
#include "ljit_s_cmp.c"
#include "ljit_s_arith.c"
#include "ljit_s_loop.c"
#include "ljit_s_intr.c"

#define EACHF(M)	M(0) M(1) M(2) M(3) M(4) M(5) M(6)
#if defined(JIT_T2_I7)
#define EACHR(M)	M(0) M(1) M(2) M(3) M(4) M(6) M(7)
#else
#define EACHR(M)	M(0) M(1) M(2) M(3) M(4) M(6)
#endif
#define EACHI(M)	EACHR(M) M(5)  /* (the scratch too) */


/* upvalues (for one that may point into the running frame: 'tr_upok') */
JIT_STENCIL(GETUPVAL) {
  TValue *v = JIT_UPVAL()->v.p;
  setobj2s(L, JIT_RA, v);
  JIT_NEXT();
}

JIT_STENCIL(SETUPVAL) {
  UpVal *uv = JIT_UPVAL();
  TValue *v = uv->v.p;
  TValue *ra = JIT_vRA;
  setobj(L, v, ra);
  if (iscollectable(ra) && isblack(uv) && iswhite(gcvalue(ra)) &&
      !JIT_MUTATED("t2.upv.barrier"))
    JIT_GOTO(X0);  /* (stores again, with the barrier) */
  JIT_NEXT();
}

#define UPV_D(t,R,d,fld,tag)  \
JIT_STENCIL(getup##t##_##d) {  \
  TValue *v = JIT_UPVAL()->v.p;  \
  if (jit_unlikely(rawtt(v) != (tag)) && !JIT_MUTATED("t2.upv." #t "tag"))  \
    JIT_GOTO(X0);  \
  R(d) = v->value_.fld; JIT_NEXT(); }
#define UPV_SET(t,R,d,fld,tag)  \
JIT_STENCIL(setup##t##_##d) {  \
  TValue *v = JIT_UPVAL()->v.p;  \
  v->value_.fld = R(d); settt_(v, tag); JIT_NEXT(); }
#define UPV_F(d)  \
  UPV_D(f, F, d, n, LUA_VNUMFLT) UPV_SET(f, F, d, n, LUA_VNUMFLT)
#define UPV_I(d)  \
  UPV_D(i, I, d, i, LUA_VNUMINT) UPV_SET(i, I, d, i, LUA_VNUMINT)  \
  UPV_D(t, I, d, i, ctb(LUA_VTABLE))
EACHF(UPV_F)
EACHR(UPV_I)
UPV_D(t, I, 5, i, ctb(LUA_VTABLE))
UPV_D(i, I, 5, i, LUA_VNUMINT)


/* key tag and value tag of a node, 'vt' the full tag (T_KV sets the
   collectable bit, which no number has) */
#define TM_KVR(vt)	((ctb(LUA_VSHRSTR) << 8) | (vt))

/* a TValue of the table in a register that GCC folds away */
#define TM_TV(nm,t)  \
  TValue nm; nm.value_.gc = (GCObject *)(uintptr_t)I(t);  \
  settt_(&nm, ctb(LUA_VTABLE));
#define TM_KKEY	(JIT_S32(KI) + 1)
/* a key in a register: plus a constant ('ST_SUM', ljit_r_tr.c) */
#define KEY(k)	JIT_KEYPLUS(I(k))

/* typed array loads: h[k] with the expected tag; ELSE: not in the array part */
#define PGET(h,k,tagv,ASSIGN,ELSE)  \
  Table *h_ = (h);  \
  T_ARRIDX(u_, k)  \
  if (jit_likely(u_ < h_->asize) || JIT_MUTATED("t2.arr.bound")) {  \
    Value *arr_ = h_->array;  \
    if (jit_likely(T_ARRTAG(arr_, u_)  \
                   == (tagv)) || JIT_MUTATED("t2.arr.tag")) {  \
      const Value *v = &T_ARRVAL(arr_, u_); ASSIGN; JIT_NEXT(); }  \
  }  \
  ELSE  \
  JIT_GOTO(X0);
#define PH(t)	((Table *)(uintptr_t)I(t))

/* 'v' with tag 'tg', a number: of the frequent kind, into its scratch register,
   or of the other one, into the slot and on at TARGET */
#define WAYS(tg,ASSIGN,tag,v,other)  {  \
  if (jit_likely((tg) == (tag))) { ASSIGN; JIT_NEXT(); }  \
  if (jit_likely((tg) == (other)) || JIT_MUTATED("t2.way.tag")) {  \
    TValue *ra_ = JIT_vRA;  \
    ra_->value_ = *(v); settt_(ra_, other); JIT_GOTO(TARGET); } }
#define WAYS_5(tg,v)	WAYS(tg, I(5) = (v)->i, LUA_VNUMINT, v, LUA_VNUMFLT)
#define WAYS_7(tg,v)	WAYS(tg, F(7) = (v)->n, LUA_VNUMFLT, v, LUA_VNUMINT)
#define QGET(d,h,K)  \
  Table *h_ = (h);  \
  T_ARRIDX(u_, K)  \
  if (jit_likely(u_ < h_->asize) || JIT_MUTATED("t2.way.bound")) {  \
    Value *arr_ = h_->array;  \
    lu_byte tg_ = T_ARRTAG(arr_, u_);  \
    WAYS_##d(tg_, &T_ARRVAL(arr_, u_)) }  \
  JIT_GOTO(X0);
#define PGF(d,ks,K,t)  \
JIT_STENCIL(pgetf_##d##_##ks##_##t) { PGET(PH(t), K, LUA_VNUMFLT, F(d) = v->n, ) }
#define PGI(d,ks,K,t)  \
JIT_STENCIL(pgeti_##d##_##ks##_##t) { PGET(PH(t), K, LUA_VNUMINT, I(d) = v->i, ) }
#define PGT(d,ks,K,t)  \
JIT_STENCIL(pgett_##d##_##ks##_##t) { PGET(PH(t), K, ctb(LUA_VTABLE),  \
                                I(d) = (lua_Integer)(uintptr_t)v->gc, ) }
#define PSET(h,k,tagv,ASSIGN,ELSE)  \
  Table *h_ = (h);  \
  T_ARRIDX(u_, k)  \
  if (jit_likely(u_ < h_->asize) || JIT_MUTATED("t2.arr.setbound")) {  \
    Value *arr_ = h_->array;  \
    if (jit_likely(!JIT_ISNZ(h_->metatable)) || T_ARRSETOK(h_, arr_, u_) ||  \
        JIT_MUTATED("t2.arr.newindex")) {  \
      Value *v = &T_ARRVAL(arr_, u_);  \
      T_ARRTAG(arr_, u_) = (tagv);  \
      ASSIGN; JIT_NEXT(); }  \
  }  \
  ELSE  \
  JIT_GOTO(X0);
/* an integer or a float, as a float: 'v', with tag 'tg' (both made and then one
   chosen, without a branch: there may be no pattern in the types) */
#define NUMTOF(tg,v)  {  \
  Value n_ = *(v), f_;  \
  f_.n = cast_num(n_.i);  \
  __asm__("" : "+r"(f_.i));  \
  if ((tg) == LUA_VNUMINT) n_.i = f_.i;  \
  F(7) = n_.n; }
#define ISNUM(tg)	(novariant(tg) == LUA_TNUMBER || JIT_MUTATED("t2.num.tag"))
#define NGET(h,K)  \
  Table *h_ = (h);  \
  T_ARRIDX(u_, K)  \
  if (jit_likely(u_ < h_->asize) || JIT_MUTATED("t2.num.bound")) {  \
    Value *arr_ = h_->array;  \
    lu_byte tg_ = T_ARRTAG(arr_, u_);  \
    if (jit_likely(ISNUM(tg_))) {  \
      NUMTOF(tg_, &T_ARRVAL(arr_, u_)) JIT_NEXT(); } }  \
  JIT_GOTO(X0);
#define PGN(ks,K,t)  \
JIT_STENCIL(pgetn_7_##ks##_##t) { NGET(PH(t), K) }
#define PGQ(d,ks,K,t)  \
JIT_STENCIL(pgetq_##d##_##ks##_##t) { QGET(d, PH(t), K) }
#define PSF(d,ks,K,t)  \
JIT_STENCIL(psetf_##d##_##ks##_##t) { PSET(PH(t), K, LUA_VNUMFLT, v->n = F(d), ) }
#define PSI(d,ks,K,t)  \
JIT_STENCIL(pseti_##d##_##ks##_##t) { PSET(PH(t), K, LUA_VNUMINT, v->i = I(d), ) }

/* a store of a number into an item known to have a value ('LY_ITEM',
   ljit_r_tr.c): the array has it, and '__newindex' does not matter */
#define KSET(nm,k,t,tagv,ASSIGN)  \
JIT_STENCIL(nm##_##k##_##t) {  \
  Value *arr_ = PH(t)->array;  \
  T_ARRIDX(u_, KEY(k))  \
  T_ARRTAG(arr_, u_) = (tagv);  \
  T_ARRVAL(arr_, u_).ASSIGN; JIT_NEXT(); }
#define KSI(d,k,t)	KSET(kseti_##d, k, t, LUA_VNUMINT, i = I(d))

/* the same with the table in its slot: RB (gets) or RA (sets); hget and hset look
   into the hash part too, as for t[0] (apart: the others get no jump over it) */
#define HITEM(h,test,...)  \
  if (u_ >= (h)->asize && !isdummy(h)) {  \
    TValue *hs_ = t_hgetint(h, T_ARRKEY(u_));  \
    if (hs_ != NULL && (test)) { Value *v = &hs_->value_; __VA_ARGS__; JIT_NEXT(); } }
#define ATAB(tv)  \
  T2_X0IF(!ttistable(tv), "t2.arr.table")
#define AGET(t,R,d,fld,tag,ks,K)  \
JIT_STENCIL(aget##t##_##d##_##ks) {  \
  TValue *rb = JIT_vRB;  \
  ATAB(rb) { PGET(hvalue(rb), K, tag, R(d) = v->fld, ) } }  \
JIT_STENCIL(hget##t##_##d##_##ks) {  \
  TValue *rb = JIT_vRB;  \
  ATAB(rb) { PGET(hvalue(rb), K, tag, R(d) = v->fld,  \
    HITEM(h_, rawtt(hs_) == (tag) || JIT_MUTATED("t2.hash.tag"), R(d) = v->fld)) } }
#define ASET(t,R,d,fld,tag,ks,K)  \
JIT_STENCIL(aset##t##_##d##_##ks) {  \
  TValue *ra = JIT_vRA;  \
  ATAB(ra) { PSET(hvalue(ra), K, tag, v->fld = R(d), ) } }  \
JIT_STENCIL(hset##t##_##d##_##ks) {  \
  TValue *ra = JIT_vRA;  \
  ATAB(ra) { PSET(hvalue(ra), K, tag, v->fld = R(d),  \
    HITEM(h_, !isempty(hs_) || JIT_MUTATED("t2.hash.empty"),  \
          v->fld = R(d); settt_(hs_, tag))) } }
/* (any value in memory: array part, nil and hash part as tier 1; k: a
   constant, at PC0) */
#define AGQ(d,ks,K)  \
JIT_STENCIL(agetq_##d##_##ks) {  \
  TValue *rb = JIT_vRB;  \
  ATAB(rb) { QGET(d, hvalue(rb), K) } }
#define AGN(ks,K)  \
JIT_STENCIL(agetn_7_##ks) {  \
  TValue *rb = JIT_vRB;  \
  ATAB(rb) { NGET(hvalue(rb), K) } }
#define AMEM(ks,K)  \
JIT_STENCIL(agetm_##ks) {  \
  StkId ra = JIT_RA;  \
  TValue *rb = JIT_vRB;  \
  T_ARRGET(rb, K, s2v(ra))  \
  T_SLOW() }  \
AGN(ks,K) AGQ(5,ks,K) AGQ(7,ks,K)  \
JIT_STENCIL(asetm_##ks) {  \
  StkId ra = JIT_RA;  \
  T_ARRSET(s2v(ra), K, JIT_vRC)  \
  T_SLOW() }  \
JIT_STENCIL(asetk_##ks) {  \
  StkId ra = JIT_RA;  \
  T_ARRSET(s2v(ra), K, (const TValue *)JIT_U64(PC0))  \
  T_SLOW() }
#define AGETI(d,ks,K)  \
  AGET(i, I, d, i, LUA_VNUMINT, ks, K) AGET(t, I, d, i, ctb(LUA_VTABLE), ks, K)
#define ACC(ks,K,d)	AGETI(d, ks, K) ASET(i, I, d, i, LUA_VNUMINT, ks, K)
#define ACCS(ks,K)  \
  AGET(f, F, 7, n, LUA_VNUMFLT, ks, K) ASET(f, F, 7, n, LUA_VNUMFLT, ks, K)  \
  AMEM(ks, K)  \
  T2_IR(ACC, ks, K) AGETI(5, ks, K)
#define ACCSR(k)	ACCS(k, KEY(k))
EACHI(ACCSR)

/* after a store that missed, all in the slots: the item after the last of a full
   array.  The region goes on.  PC0: a constant value, or 0 */
#define GROW(nm,test,key)  \
JIT_STENCIL(grow_##nm) {  \
  const TValue *v;  \
  int done;  \
  if (!ttistable(JIT_vRA) || !(test) ||  \
      l_castS2U(key) - 1u != hvalue(JIT_vRA)->asize) JIT_NEXT();  \
  T_COLDREGS();  \
  v = (const TValue *)JIT_U64(PC0);  \
  if (v == NULL) v = JIT_vRB;  \
  T2_KEEP(done = luaJ_append(L, JIT_vRA, key, v, 1))  \
  if (done) JIT_GOTO(TARGET);  \
  JIT_NEXT(); }
#define GROWKEY	((const TValue *)JIT_PLUS(base, A))
GROW(m, ttisinteger(GROWKEY), ivalue(GROWKEY))
GROW(k, 1, (lua_Integer)JIT_U32(A))
/* then any other new key ('setback').  Without nodes only a name finds a place */
JIT_STENCIL(grow_v) {
  const TValue *v;
  int done;
  if (!ttistable(JIT_vRA) || (isdummy(hvalue(JIT_vRA)) && !ttisshrstring(GROWKEY)))
    JIT_NEXT();
  T_COLDREGS();
  v = (const TValue *)JIT_U64(PC0);
  if (v == NULL) v = JIT_vRB;
  T2_KEEP(done = luaJ_newitem(L, hvalue(JIT_vRA), GROWKEY, v))
  if (done) JIT_GOTO(TARGET);
  JIT_NEXT(); }

/* after a store that missed, all in the slots: go on only if the hash part has
   the item.  Else it is a new key: nothing to learn, and as the next ones are
   likely to be new too, 15 of them are not looked up (PC1: how many still).
   A: a constant key */
#define NEWKEY(nm,test,key)  \
JIT_STENCIL(newkey_##nm) {  \
  const TValue *ra = JIT_vRA;  \
  int *skip = (int *)JIT_U64(PC1);  \
  if (*skip > 0) { --*skip; JIT_GOTO(X0); }  \
  if (ttistable(ra) && (test)) {  \
    const TValue *v = t_hgetint(hvalue(ra), key);  \
    if (v != NULL && !isempty(v)) JIT_NEXT(); }  \
  *skip = 15; JIT_GOTO(X0); }
NEWKEY(m, ttisinteger(JIT_vRB), ivalue(JIT_vRB))
NEWKEY(k, 1, (lua_Integer)JIT_U32(A))

/* a constant that is no object: its value is PC0, its tag B; (b) nil, false or
   true, which are tags without a value: the lines of the values stay out of the
   cache */
#define PSK(ks,K,t)  \
JIT_STENCIL(psetk_##ks##_##t) {  \
  PSET(PH(t), K, (lu_byte)JIT_U32(B), v->i = (lua_Integer)JIT_V64(PC0), ) }  \
JIT_STENCIL(psetb_##ks##_##t) {  \
  PSET(PH(t), K, (lu_byte)JIT_U32(B), (void)v, ) }

/* the item with this key is no table */
#define NAT(ks,K,t)  \
JIT_STENCIL(natm_##ks##_##t) {  \
  Table *h_ = PH(t);  \
  T_ARRIDX(u_, K)  \
  if (jit_likely(u_ < h_->asize) &&  \
      jit_unlikely(T_ARRTAG(h_->array, u_)  \
                   == ctb(LUA_VTABLE)) && !JIT_MUTATED("t2.keep.tab"))  \
    JIT_GOTO(X0);  \
  JIT_NEXT(); }

/* the value with tag 'tg' of table 'h' is only looked at: TARGET if it is false
   (v), nil (n), or not the string PC1 (s) */
#define LOOK_v(tg,v)	((tg) != LUA_VFALSE || JIT_MUTATED("t2.look.false"))
#define LOOK_n(tg,v)	1
#define LOOK_s(tg,v)	(((tg) == ctb(LUA_VSHRSTR) || JIT_MUTATED("t2.look.tag")) &&  \
			 (v).gc == (GCObject *)JIT_U64(PC1))
#define LOOK(how,h,tg,v)  \
  if (jit_likely(novariant(tg) != LUA_TNIL)) {  \
    if (LOOK_##how(tg, v)) JIT_NEXT();  \
    JIT_GOTO(TARGET); }  \
  if ((h)->metatable == NULL || JIT_MUTATED("t2.look.meta")) JIT_GOTO(TARGET);
#define XLOOK(nm,H,how,K)  \
JIT_STENCIL(nm) {  \
  Table *h = H;  \
  T_ARRIDX(i_, K)  \
  if (jit_likely(i_ < h->asize) || JIT_MUTATED("t2.getb.bound")) {  \
    lu_byte tg_ = T_ARRTAG(h->array, i_);  \
    LOOK(how, h, tg_, 0) }  \
  else {  \
    Table *g_ = t_cold(h);  \
    const TValue *hs_ = t_hgetint(g_, T_ARRKEY(i_));  \
    lu_byte tg_ = hs_ != NULL ? rawtt(hs_) : LUA_VNIL;  \
    LOOK(how, g_, tg_, 0) }  \
  JIT_GOTO(X0); }
#define ALOOK(ks,K)  /* (the table in its slot) */  \
XLOOK(alookv_##ks, hvalue(JIT_vRB), v, K) XLOOK(alookn_##ks, hvalue(JIT_vRB), n, K)
#define ALOOKR(k)	ALOOK(k, KEY(k))
EACHI(ALOOKR)
/* any value in memory */
#define PMM(ks,K,t)  \
XLOOK(plookv_##ks##_##t, PH(t), v, K) XLOOK(plookn_##ks##_##t, PH(t), n, K)  \
JIT_STENCIL(pgetm_##ks##_##t) {  \
  StkId ra = JIT_RA;  \
  TM_TV(tv, t)  \
  T_ARRGET(&tv, K, s2v(ra))  \
  T_SLOW() }  \
JIT_STENCIL(psetm_##ks##_##t) {  \
  TM_TV(tv, t)  \
  T_ARRSET(&tv, K, JIT_vRC)  \
  T_SLOW() }

/*
** Items of a counted loop ('items', ljit_r_tr.c), the table in slot RB.
** rchk: from key k on, as many as the loop's count (slot RA) says, step 1 (the
** next slot), are floats in the array part.  rget, rset: one of them.  arr: the
** address of the array, for xget and xset (below): the same, by it.
*/
#define RITEM(k)	(hvalue(JIT_vRB)->array[-l_castU2S(KEY(k))].n)
#define XITEM(k,t)	(((Value *)(uintptr_t)I(t))[-l_castU2S(KEY(k))].n)
#define ARR(t)  \
JIT_STENCIL(arr_##t) {  \
  I(t) = (lua_Integer)(uintptr_t)hvalue(JIT_vRB)->array; JIT_NEXT(); }
EACHR(ARR)
#define RGS(k,d)  \
JIT_STENCIL(rgetf_##d##_##k) { F(d) = RITEM(k); JIT_NEXT(); }  \
JIT_STENCIL(rsetf_##d##_##k) { RITEM(k) = F(d); JIT_NEXT(); }
#if defined(__SSE4_1__)
typedef long long T2Tags __attribute__((vector_size(16), aligned(1)));
/* the tags from p on, 32 at a time, while more than 32 are left before 'e' */
#define T2_TAGS32(p,e,x,M,LEAVEIF)  \
  if (p < e - 32) {  \
    const T2Tags y_ = (T2Tags){0} + (long long)x, m_ = (T2Tags){0} + (long long)(M);  \
    do {  \
      const T2Tags *t_ = (const T2Tags *)(const void *)p;  \
      T2Tags d_ = ((t_[0] | m_) ^ y_) | ((t_[1] | m_) ^ y_);  \
      LEAVEIF(!__builtin_ia32_ptestz128(d_, d_), "t2.items.tags32")  \
      p += 32;  \
    } while (p < e - 32);  \
  }
#else
#define T2_TAGS32(p,e,x,M,LEAVEIF)
#endif
#define RNG(k)  \
JIT_STENCIL(rchk_##k) {  \
  const Table *h = hvalue(JIT_vRB);  \
  lua_Unsigned u = KEY(k) - 1u, n = l_castS2U(ivalue(JIT_vRA));  \
  uint64_t w, x = LUA_VNUMFLT * (uint64_t)0x0101010101010101u;  \
  const lu_byte *p, *e;  \
  __asm__("" : "+r"(x));  \
  if (jit_unlikely((ivalue(s2v(JIT_RA + 1)) != 1 &&  \
                    !JIT_MUTATED("t2.items.step")) ||  \
                   (u >= h->asize && !JIT_MUTATED("t2.items.first")) ||  \
                   (n >= h->asize - u && !JIT_MUTATED("t2.items.last"))))  \
    JIT_GOTO(X0);  \
  p = getArrTag(h, u);  \
  /* the last 8 (of fewer, those before the first: values and size are there) */  \
  __builtin_memcpy(&w, p + n - 7, 8);  \
  w ^= x;  \
  if (jit_likely(n < 8)) w >>= (n ^ 7) * 8;  \
  T2_X0IF(w != 0, "t2.items.tail")  \
  if (jit_unlikely(n >= 8)) {  \
    e = p + n + 1;  \
    T2_TAGS32(p, e, x, 0, T2_X0IF)  \
    for (; p < e - 8; p += 8) {  \
      __builtin_memcpy(&w, p, 8);  \
      T2_X0IF(w != x, "t2.items.tags")  \
    }  \
  }  \
  JIT_NEXT(); }  \
T2_FD(RGS,k)
EACHI(RNG)

/*
** ipairs: has the table in slot RB an item after index k, in the array part?  If
** it has none at all, the two variables (slot RA) are nil, and the loop ends; X1:
** '__index' may give one; X2: the hash part has one.  The table in
** register t: the item to its slot (m) or, if it has that type, a scratch register.
*/
#define IPNEXT(nm,k,TAB,ITEM,IFHASH)  \
JIT_STENCIL(ipnext##nm) {  \
  TAB {  \
    lua_Unsigned u = l_castS2U(I(k));  \
    const TValue *v = NULL;  \
    if (jit_likely(u < h->asize)) {  \
      lu_byte tg = *getArrTag(h, u);  \
      ITEM  \
    }  \
    else if (!isdummy(h)) {  \
      T_COLDREGS();  \
      v = t_hgetint(h, l_castU2S(u + 1u));  \
    }  \
    if (v == NULL || isempty(v) ||  \
        JIT_MUTATED("t2.ip.hash")) {  \
      StkId ra = JIT_RA;  \
      if (h->metatable != NULL && !(h->metatable->flags & (1u << TM_INDEX)) &&  \
          !JIT_MUTATED("t2.ip.meta")) JIT_GOTO(X1);  \
      setnilvalue(s2v(ra)); setnilvalue(s2v(ra + 1));  \
      JIT_GOTO(TARGET); }  \
    IFHASH }  \
  JIT_GOTO(X0); }
#define IP_SLOT  \
  const TValue *rb = JIT_vRB; Table *h = (Table *)rb->value_.gc;  \
  if (jit_likely(ttistable(rb)) || JIT_MUTATED("t2.ip.table"))
#define IP_ITEM(tagv,ASSIGN)  \
  if (jit_likely(tg == (tagv)) || JIT_MUTATED("t2.ip.tag")) {  \
    ASSIGN; JIT_NEXT(); }  \
  if (!tagisempty(tg)) JIT_GOTO(X0);
#define IP_1(k)	IPNEXT(_##k, k, IP_SLOT,  \
  if (jit_likely(!tagisempty(tg))) JIT_NEXT();, )
#define IP_2(t,k)  \
  IPNEXT(m_5_##k##_##t, k, Table *h = PH(t);,  \
    if (jit_likely(!tagisempty(tg))) {  \
      TValue *r = s2v(JIT_RA + 1);  \
      r->value_ = h->array[(lua_Integer)~u]; settt_(r, tg); JIT_NEXT(); }, JIT_GOTO(X2);)  \
  IPNEXT(i_5_##k##_##t, k, Table *h = PH(t);,  \
    IP_ITEM(LUA_VNUMINT, I(5) = h->array[(lua_Integer)~u].i), JIT_GOTO(X2);)  \
  IPNEXT(t_5_##k##_##t, k, Table *h = PH(t);,  \
    IP_ITEM(ctb(LUA_VTABLE), I(5) = h->array[(lua_Integer)~u].i), JIT_GOTO(X2);)  \
  IPNEXT(f_7_##k##_##t, k, Table *h = PH(t);,  \
    IP_ITEM(LUA_VNUMFLT, F(7) = h->array[(lua_Integer)~u].n), JIT_GOTO(X2);)
EACHI(IP_1)
#define IP_T(t)	T2_ID(IP_2,t)
EACHR(IP_T)

/*
** 'luaH_next' of the table in slot RB and the key in slot RA, to slot RA and the
** next one; at the end both are nil, and the loop ends.  A key of the hash part
** is mostly the one of the node that PC0 remembers (its index); else a short
** string is looked up, and for others X1.
*/
#define NEXTLAST	(*(uint32_t *)JIT_U64(PC0))
#define NEXTITEM(c,h)  /* the key is an index of the array part */  \
  (rawtt(c) == LUA_VNUMINT && l_castS2U(ivalue(c)) - 1u < (h)->asize)
/* the first item from node 'n', which has index 'i', on */
#define NEXTNODE  \
  for (; i < size; i++, n++) {  \
    if (jit_likely(!isempty(gval(n)))) {  \
      const Node *n_ = n;  \
      NEXTLAST = (uint32_t)i;  \
      T_OWN(n_)  \
      setobj(L, JIT_vRA + 1, gval(n_));  \
      JIT_vRA->value_ = keyval(n_); settt_(JIT_vRA, keytt(n_));  \
      JIT_NEXT();  \
    }  \
  }
JIT_STENCIL(pnext) {
  T2_X0IF(!ttistable(JIT_vRB), "t2.next.table")
  if (!NEXTITEM(JIT_vRA, hvalue(JIT_vRB)) && jit_likely(!ttisnil(JIT_vRA))) {
    const Table *h = hvalue(JIT_vRB);
    size_t i = NEXTLAST, size = sizenode(h);
    if (jit_likely(i < size) || JIT_MUTATED("t2.next.size")) {
      const Node *n = gnode(h, i);
      if (jit_likely(keytt(n) == rawtt(JIT_vRA) || JIT_MUTATED("t2.next.tag")) &&
          jit_likely(keyval(n).i == JIT_vRA->value_.i || JIT_MUTATED("t2.next.key"))) {
        i++; n++;
        NEXTNODE
        goto end;
      }
    }
  }
  __asm__ volatile ("" : : : "memory");  /* (no values shared with that way) */
  { TValue *c = JIT_vRA;
    const Table *h = hvalue(JIT_vRB);
    const Node *n;
    size_t i = 0, size;
    if (NEXTITEM(c, h)) i = (size_t)ivalue(c);
    else if (!ttisnil(c)) {
      if (!ttisshrstring(c)) JIT_GOTO(X1);
      n = MAINPOS(h, tsvalue(c)->hash);
      while (keyval(n).gc != c->value_.gc || !keyisshrstr(n)) {
        if (gnext(n) == 0) JIT_GOTO(X1);
        n += gnext(n);
      }
      i = (size_t)(n - gnode(h, 0)) + 1; n++;
      goto hash;
    }
    for (; i < h->asize; i++) {
      lu_byte tag = *getArrTag(h, i);
      if (jit_likely(!tagisempty(tag))) {
        setivalue(c, (lua_Integer)i + 1);
        farr2val(h, i, tag, c + 1);
        JIT_NEXT();
      }
    }
    i = 0; n = gnode(h, 0);
   hash:
    size = sizenode(h);
    NEXTNODE
  }
 end:
  setnilvalue(JIT_vRA); setnilvalue(JIT_vRA + 1);
  JIT_GOTO(TARGET);
}

/*
** Baked field access: the node offset, the table size and the key are
** immediates that the region compiler takes from the site's warm inline
** cache (holes B, C, PC0).  The checks are those of the cache; any other
** layout or type is the slow path.
*/
#define BK_NODE(h)	((Node *)((char *)(h)->node + JIT_U32(B)))
#define BK_SIZEIS(h,o)  \
  (jit_likely(JIT_EQ8((h)->lsizenode, o)) || JIT_MUTATED("t2.bk.size"))
#define BK_SIZE(h)	BK_SIZEIS(h, C)
#define BK_KEY(n)	(keyval(n).gc == (GCObject *)JIT_U64(PC0) ||  \
			 JIT_MUTATED("t2.bk.key"))
#define BK_TAG(n,tagv,rw)	(jit_kvtags(n) == TM_KVR(tagv) ||  \
				 JIT_MUTATED("t2.bk." rw "tag"))
/* (the value's tag 'tg', loaded once) */
#define BK_NONNIL(tg,rw)  \
  (jit_likely(novariant(tg) != LUA_TNIL) || JIT_MUTATED("t2.bk." rw "nil"))
/* may this value of table 'h' be replaced?  Not nil, nor a function in a watched
   table, which may be a method ('T_OVER'; '__index' never comes here: 'kind',
   ljit_r_tr.c) */
#define BK_OVER(h,tg,rw)  \
  (T_PLAIN(tg, 0) ||  \
   (novariant(tg) == LUA_TNIL ? JIT_MUTATED("t2.bk." rw "nil") :  \
    !(t_cold(h)->flags & WATCHED) || JIT_MUTATED("t2.bk." rw "fn") ||  \
    T_CHANGED(h)))
/* check type and key of the node, then 'more'.  (The 'asm': or GCC computes the
   node's address, instead of three uses with the offset in them) */
#define BK_AT(p)	((Node *)((p) + JIT_U32(B)))
#define BKTK(h,tagv,ty,more)  {  \
  char *p_ = (char *)(h)->node;  \
  if (jit_likely(BK_TAG(BK_AT(p_), tagv, ty))) {  \
    __asm__("" : "+r"(p_));  \
    if (jit_likely(BK_KEY(BK_AT(p_)))) {  \
      __asm__("" : "+r"(p_)); more; JIT_NEXT(); } } }
/* a typed access relies on a check of the layout and of the value's type
   (facts, ljit_r_tr.c): 'c', or 'k' when the size is known */
#define BKC(ty,t,tagv)  \
JIT_STENCIL(bkc##ty##_##t) {  \
  Table *h = PH(t);  \
  if (BK_SIZE(h)) BKTK(h, tagv, #ty, )  \
  JIT_GOTO(X0); }  \
JIT_STENCIL(bkk##ty##_##t) {  \
  BKTK(PH(t), tagv, #ty, )  \
  JIT_GOTO(X0); }  \
JIT_STENCIL(bkq##ty##_##t) {  \
  BKQK(PH(t), tagv, #ty, )  \
  JIT_GOTO(X0); }
/* the table has layout B ('luaJ_givelid'): all its keys are known.  One without a
   number gets it */
#define LID(t)  \
JIT_STENCIL(lid_##t) {  \
  Table *h = PH(t);  \
  int id;  \
  if (jit_likely(h->node->u.lid == JIT_U32(B)) || JIT_MUTATED("t2.lid")) JIT_NEXT();  \
  T_COLDREGS();  \
  T2_KEEP(id = luaJ_h_haslid(L, h, (int)JIT_U32(B)))  \
  if (t == 5) I(5) = (lua_Integer)(uintptr_t)h;  \
  if (id) JIT_NEXT();  \
  JIT_GOTO(X0); }
EACHI(LID)
/* 'q': the key is known, too (and alive, as it has a value) */
#define BKQK(h,tagv,ty,more)  {  \
  char *p_ = (char *)(h)->node;  \
  if (jit_likely(rawtt(gval(BK_AT(p_))) == (tagv)) || JIT_MUTATED("t2.bkq.tag")) {  \
    more; JIT_NEXT(); } }
/* the same and the load */
#define BL(ty,R,t,d,tagv,fld)  \
JIT_STENCIL(blc##ty##_##d##_##t) {  \
  Table *h = PH(t);  \
  if (BK_SIZE(h))  \
    BKTK(h, tagv, #ty, R(d) = (__typeof__(R(d)))gval(BK_AT(p_))->value_.fld)  \
  JIT_GOTO(X0); }  \
JIT_STENCIL(blk##ty##_##d##_##t) {  \
  BKTK(PH(t), tagv, #ty, R(d) = (__typeof__(R(d)))gval(BK_AT(p_))->value_.fld)  \
  JIT_GOTO(X0); }  \
JIT_STENCIL(blq##ty##_##d##_##t) {  \
  BKQK(PH(t), tagv, #ty, R(d) = (__typeof__(R(d)))gval(BK_AT(p_))->value_.fld)  \
  JIT_GOTO(X0); }
#define BLF(h,d)	BL(f, F, h, d, LUA_VNUMFLT, n)
#define BLI(h,d)  \
  BL(i, I, h, d, LUA_VNUMINT, i) BL(t, I, h, d, ctb(LUA_VTABLE), i)
#define BKCS(r)  \
  BKC(f, r, LUA_VNUMFLT) BKC(i, r, LUA_VNUMINT) BKC(t, r, ctb(LUA_VTABLE))
EACHI(BKCS)
#define BL_T(t)	T2_FD(BLF,t) BLF(t,7) T2_ID(BLI,t)
EACHI(BL_T)
#define BKA(d,t,nm,ASSIGN)  \
JIT_STENCIL(nm##_##d##_##t) {  \
  TValue *v = gval(BK_NODE(PH(t))); ASSIGN; JIT_NEXT(); }
#define BKF(t,d)  \
  BKA(d, t, bgetf, F(d) = fltvalue(v)) BKA(d, t, bsetf, v->value_.n = F(d))
#define BKG(t,d)  \
  BKA(d, t, bgeti, I(d) = ivalue(v))  \
  BKA(d, t, bgett, I(d) = (lua_Integer)(uintptr_t)gcvalue(v))
#define BKI(t,d)	BKG(t, d) BKA(d, t, bseti, v->value_.i = I(d))
/* any value of the node, or whatever comes next.  'how' (see 'nodeknown'): b: the
   size and the key are to be checked, s: the key, q: nothing */
#define HOW_b	0
#define HOW_s	1
#define HOW_q	2
#define BK_ANYH(how,h,OK,...)  \
  if (how >= HOW_s || BK_SIZE(h)) {  \
    char *p_ = (char *)(h)->node;  \
    if (how == HOW_q || jit_likely(BK_KEY(BK_AT(p_)))) {  \
      __asm__("" : "+r"(p_));  \
      if (how == HOW_q || jit_likely(keyisshrstr(BK_AT(p_)))) {  \
        lu_byte tg_ = rawtt(gval(BK_AT(p_)));  \
        __asm__("" : "+r"(tg_));  \
        if (OK) { __VA_ARGS__; } } } }
#define BLOOK(how,p,t)  \
JIT_STENCIL(how##look##p##_##t) {  \
  Table *h = PH(t);  \
  BK_ANYH(HOW_##how, h, 1, LOOK(p, h, tg_, gval(BK_AT(p_))->value_))  \
  JIT_GOTO(X0); }
#define BLOOKS(how,t)	BLOOK(how,v,t) BLOOK(how,n,t) BLOOK(how,s,t)
#define BK_GET(how,h,res)  \
  BK_ANYH(how, h, BK_NONNIL(tg_, "get"), Value v_ = gval(BK_AT(p_))->value_;  \
                   (res)->value_ = v_; settt_(res, tg_); JIT_NEXT())
#define BK_SET(how,h,rc)  \
  BK_ANYH(how, h, BK_OVER(h, tg_, "set"),  \
                   lu_byte vt_ = rawtt(rc); Value vv_ = (rc)->value_;  \
                   gval(BK_AT(p_))->value_ = vv_;  \
                   jit_setkvtags(gval(BK_AT(p_)), vt_); T_BARRIERNEXT(h, vt_, vv_))
/* a number of either type: read as a float ('NUMTOF'), or as what it is ('WAYS'),
   written with its tag (y; w: the key is there) */
#define BKN(how,t)  \
JIT_STENCIL(how##getn_7_##t) {  \
  Table *h = PH(t);  \
  BK_ANYH(HOW_##how, h, BK_NONNIL(tg_, "get"), if (jit_likely(ISNUM(tg_))) {  \
                     NUMTOF(tg_, &gval(BK_AT(p_))->value_) JIT_NEXT(); })  \
  JIT_GOTO(X0); }
#define BKQ(how,d,t)  \
JIT_STENCIL(how##getq_##d##_##t) {  \
  Table *h = PH(t);  \
  BK_ANYH(HOW_##how, h, BK_NONNIL(tg_, "get"),  \
          WAYS_##d(tg_, &gval(BK_AT(p_))->value_))  \
  JIT_GOTO(X0); }
#define BKNH(how,t)	BKN(how,t) BKQ(how,5,t) BKQ(how,7,t)
#define BKNUM(t)	BKNH(b, t) BKNH(s, t) BKNH(q, t)
#define BKPUT(nm,how,t,ASSIGN,tag)  \
JIT_STENCIL(nm##_##t) {  \
  Table *h = PH(t);  \
  BK_ANYH(HOW_##how, h, BK_OVER(h, tg_, "set"), gval(BK_AT(p_))->value_.ASSIGN;  \
                   settt_(gval(BK_AT(p_)), tag); JIT_NEXT())  \
  JIT_GOTO(X0); }
#define BKPUTF(t,d)  \
  BKPUT(ysetf_##d, b, t, n = F(d), LUA_VNUMFLT) BKPUT(wsetf_##d, q, t, n = F(d), LUA_VNUMFLT)
#define BKPUTI(t,d)  \
  BKPUT(yseti_##d, b, t, i = I(d), LUA_VNUMINT) BKPUT(wseti_##d, q, t, i = I(d), LUA_VNUMINT)
#define BKMH(how,t)  \
JIT_STENCIL(how##getm_##t) {  \
  Table *h = PH(t);  \
  BK_GET(HOW_##how, h, JIT_vRA)  \
  JIT_GOTO(X0); }  \
JIT_STENCIL(how##setm_##t) {  \
  Table *h = PH(t);  \
  const TValue *rc = JIT_vRC;  \
  BK_SET(HOW_##how, h, rc)  \
  JIT_GOTO(X0); }  \
JIT_STENCIL(how##setk_##t) {  \
  Table *h = PH(t);  \
  const TValue *rc = JIT_KC;  \
  BK_SET(HOW_##how, h, rc)  \
  JIT_GOTO(X0); }
#define BKM(t)	BKMH(b, t) BKMH(s, t) BKMH(q, t)  \
  BLOOKS(b, t) BLOOKS(s, t) BLOOKS(q, t)

/*
** Constructors.  newt_5_<k>: the copy of template PC1 in the scratch register, or X0;
** F0 to F<k-1> and the integers are preserved (as in t2_fcall, ljit_s_t2.c).
** nset: a field of such a table, which has the key at the node of hole B, no
** metatable, and needs no barrier: it is new, and no collection runs in between.
*/
#define NEWT(k)  \
JIT_STENCIL(newt_5_##k) {  \
  Table *t; T2_KEEP(t = luaJ_h_newtpl(L, (JitTpl *)JIT_U64(PC1)))  \
  FDEADS(k) FDEAD(k,7)  \
  if (jit_unlikely(t == NULL)) JIT_GOTO(X0);  \
  I(5) = (lua_Integer)(uintptr_t)t; JIT_NEXT(); }
EACHF(NEWT) NEWT(7)
/* len_5_<k>: the length of the table in I5, as OP_LEN gets it, to I5 (X0: it may
   have a '__len'); it preserves what newt does */
#define LENR(k)  \
JIT_STENCIL(len_5_##k) {  \
  if (jit_unlikely(!T_NOLEN(PH(5)))) JIT_GOTO(X0);  \
  T_LENGTH(PH(5), n, { I(5) = (lua_Integer)n; JIT_NEXT(); },  \
                 { Table *h; T_COLDREGS(); T2_MOVED(I(5)) h = PH(5);  \
                   T2_KEEP(I(5) = l_castU2S(luaH_getn(L, h)))  \
                   FDEADS(k) FDEAD(k,7)  \
                   JIT_NEXT(); }) }
EACHF(LENR) LENR(7)
/* sub_5_<k>: slot RA = string.sub of the string in slot A, from I5 to the integer
   in slot RB or, if PC0 is -1, to the end; it preserves what newt does.  One of a
   single character mostly exists already */
#define SUB_J	(JIT_vRB->value_.i | (lua_Integer)JIT_U64(PC0))
#define SUBSTR(k)  \
JIT_STENCIL(sub_5_##k) {  \
  const TValue *o = (TValue *)JIT_PLUS(base, A);  \
  lua_Integer j = SUB_J;  \
  TString *s;  \
  if ((I(5) == j || JIT_MUTATED("t2.sub.char")) &&  \
      jit_likely((s = jit_charstr(G(L), tsvalue(o), I(5))) != NULL)) {  \
    JIT_vRA->value_.gc = obj2gco(s); settt_(JIT_vRA, ctb(LUA_VSHRSTR));  \
    JIT_NEXT();  \
  }  \
  T_COLDREGS();  \
  T2_KEEP(s = luaJ_h_substr(L, tsvalue(o), I(5), j))  \
  FDEADS(k) FDEAD(k,7)  \
  if (jit_unlikely(s == NULL)) JIT_GOTO(X0);  \
  setsvalue2s(L, JIT_RA, s);  \
  JIT_NEXT(); }
EACHF(SUBSTR) SUBSTR(7)
#define NSET(name,t,val,tag)  \
JIT_STENCIL(name##_##t) {  \
  TValue *v = gval(BK_NODE(PH(t)));  \
  v->value_.val; settt_(v, tag); JIT_NEXT(); }
#define NSETR(t,d)  \
  NSET(nseti_##d, t, i = I(d), LUA_VNUMINT)  \
  NSET(nsett_##d, t, gc = (GCObject *)(uintptr_t)I(d), ctb(LUA_VTABLE))
#define NSETF(t,d)  \
  NSET(nsetf_##d, t, n = F(d), LUA_VNUMFLT)
#define NSETS(t)  \
  T2_IR(NSETR, t) T2_FD(NSETF, t)  \
JIT_STENCIL(nsetk_##t) {  \
  setobj(L, gval(BK_NODE(PH(t))), JIT_KC); JIT_NEXT(); }  \
JIT_STENCIL(nsetm_##t) {  \
  if (jit_unlikely(ttisnil(JIT_vRC)) && !JIT_MUTATED("t2.nset.nil"))  \
    T_NILFIELD(PH(t))  \
  setobj(L, gval(BK_NODE(PH(t))), JIT_vRC); JIT_NEXT(); }
EACHI(NSETS)

/* items of a constructor, B of them after its table: only into an array part
   that has the room (tier 1 resizes it) and without a barrier */
JIT_STENCIL(SETLIST) {
  const TValue *v = JIT_vRA, *e = v + JIT_U32(B);
  Table *h = hvalue(v);
  unsigned i = JIT_U32(C);
  Value *val;  /* (it goes down) */
  lu_byte *tag;
  __asm__("" : "+r"(i));  /* (a number, no address) */
  val = getArrVal(h, i); tag = getArrTag(h, i);
  if (jit_unlikely(JIT_U32(B) + i > h->asize) || jit_unlikely(isblack(h)))
    JIT_GOTO(X0);
  _Pragma("GCC unroll 1") _Pragma("GCC novector")
  while (v != e) {
    v++;
    *tag++ = rawtt(v); *val-- = v->value_;
  }
  JIT_NEXT();
}

/* tier 1's accesses, first where the site's cache says: what is not there goes
   the general way (T_COLDREGS) */
JIT_STENCIL(bGETFIELD) {
  StkId ra = JIT_RA;
  TValue *rb = JIT_vRB;
  if (jit_likely(ttistable(rb))) { BK_GET(HOW_b, hvalue(rb), s2v(ra)) }
  T_COLDREGS();
  T_GETSTR(rb)
}
#define T_BSETFIELD(name,isk)  \
JIT_STENCIL(name) {  \
  StkId ra = JIT_RA;  \
  const TValue *rc = T_RKC(isk);  \
  if (jit_likely(ttistable(s2v(ra)))) { BK_SET(HOW_b, hvalue(s2v(ra)), rc) }  \
  T_COLDREGS();  \
  T_SETSTR_FAST(s2v(ra), rc, 0)  \
  T_SLOW()  \
}
T_BSETFIELD(bSETFIELD, 0)
T_BSETFIELD(bSETFIELD__k, 1)
JIT_STENCIL(bGETTABUP) {
  StkId ra = JIT_RA;
  TValue *upval = JIT_UPVAL()->v.p;
  if (jit_likely(ttistable(upval))) { BK_GET(HOW_b, hvalue(upval), s2v(ra)) }
  T_COLDREGS();
  T_GETSTR(upval)
}
/* a method, a Lua function in the table that is '__index' of the metatable.  The
   node of '__index' (PC1): holes A and K; that of the method: BX and AX */
#define BS_NODE(h,o)	((Node *)((char *)(h)->node + JIT_U32(o)))
#define BS_IS(n,k,vt,mut)  \
  ((jit_likely(keyval(n).gc == (GCObject *)(k)) || JIT_MUTATED(mut "key")) &&  \
   (jit_likely(jit_kvtags(n) == TM_KVR(vt)) || JIT_MUTATED(mut "tag")))
/* what table 'h' itself has for 'key' goes to R[A]; if it has nothing, all goes on */
#define TM_OWN(h,key)  \
  { const Node *n = MAINPOS(h, JIT_S32(KC_HASH));  \
    for (;;) {  \
      int nx;  \
      if (jit_unlikely(keyval(n).gc == obj2gco(key))) {  \
        T_COLDREGS();  \
        if (!isempty(gval(n)) && keyisshrstr(n)) {  \
          setobj(L, s2v(ra), gval(n)); JIT_NEXT(); }  \
      }  \
      nx = gnext(n);  \
      if (jit_likely(nx == 0)) break;  \
      n += nx;  \
    } }
/* what the metatable 'mt' leads to for 'key', if that is known, or 3 */
#define TM_WAY(m,mt,key)  \
  ((jit_likely((m)->mt == mt) || JIT_MUTATED("t2.method.mt")) &&  \
   (jit_likely((m)->key == key) || JIT_MUTATED("t2.method.key")) &&  \
   (jit_likely((m)->seen == luaJ_changes) ||  \
    JIT_MUTATED("t2.method.seen")) ? (m)->v : 3)
#if defined(LUAI_ASSERT) || defined(LUAJ_T2CHECK)
/* test builds look all the same: did any store forget 'luaJ_ifwatched'? */
#define TM_CKWAY(v,mt,key)  \
  if (v != 3) {  \
    const TValue *f_ = t_hgetstr(mt, G(L)->tmname[TM_INDEX]);  \
    const Table *h_ = (f_ != NULL && ttistable(f_)) ? hvalue(f_) : NULL;  \
    if (h_ != NULL && !(v & 1)) f_ = t_hgetstr(h_, key);  \
    if (h_ == NULL || !((v & 1) ? v == (uintptr_t)h_ + 1 : f_ != NULL &&  \
        (ttisLclosure(f_) ? v == (uintptr_t)gcvalue(f_) :  \
         ttislcf(f_) && v == (uintptr_t)fvalue(f_) + 2)))  \
      luaJ_h_assertfail(__LINE__);  \
  }
#else
#define TM_CKWAY(v,mt,key)
#endif
/* the method K[C] of an object: its own, or along the metatables whose way is
   known ('JitMethod'), else looked for and noted */
JIT_STENCIL(SELF) {
  StkId ra = JIT_RA;
  TValue *rb = JIT_vRB;
  Value o = rb->value_;
  lu_byte tt = rawtt(rb);
  const TString *key = tsvalue(JIT_KC);
  Table *mt;
  JitMethod *m;
  uintptr_t v;
  int k;
  s2v(ra + 1)->value_ = o; settt_(s2v(ra + 1), tt);
  if (jit_likely(tt == ctb(LUA_VTABLE))) {
    const Table *h = gco2t(o.gc);
    TM_OWN(h, key)
    mt = h->metatable;
  }
  else if (novariant(tt) == LUA_TSTRING) mt = G(L)->mt[LUA_TSTRING];
  else if (tt == ctb(LUA_VUSERDATA)) mt = gco2u(o.gc)->metatable;
  else JIT_GOTO(X0);
  m = luaJ_method(L, mt, JIT_S32(KC_HASH));
  v = TM_WAY(m, mt, key); TM_CKWAY(v, mt, key)
  if (jit_likely((v & 3) == 0)) {
    s2v(ra)->value_.p = (void *)v; settt_(s2v(ra), ctb(LUA_VLCL));
    JIT_NEXT();
  }
  T_COLDREGS();
  for (k = 0; k < 100; k++) {  /* (it may be a circle) */
    const Table *h;
    if (v == 3) {
      const TValue *f;
      if (mt == NULL) {
        if (rawtt(s2v(ra + 1)) != ctb(LUA_VTABLE)) break;  /* an error */
        setnilvalue(s2v(ra)); JIT_NEXT();
      }
      f = t_hgetstr(mt, G(L)->tmname[TM_INDEX]);
      if (f == NULL || !ttistable(f)) break;
      h = hvalue(f);
      f = t_hgetstr(h, key);
      if (f == NULL || isempty(f)) v = (uintptr_t)h + 1;
      else if (ttisLclosure(f)) v = (uintptr_t)gcvalue(f);
      else if (ttislcf(f) && !((uintptr_t)fvalue(f) & 3))
        v = (uintptr_t)fvalue(f) + 2;
      else { setobj(L, s2v(ra), f); JIT_NEXT(); }
      mt->flags |= WATCHED; ((Table *)(uintptr_t)h)->flags |= WATCHED;
      m->mt = mt; m->key = key; m->seen = luaJ_changes; m->v = v;
    }
    if (!(v & 1)) {
      s2v(ra)->value_.p = (void *)(v & ~(uintptr_t)2);
      settt_(s2v(ra), v & 2 ? LUA_VLCF : ctb(LUA_VLCL));
      JIT_NEXT();
    }
    h = (const Table *)(v - 1);
    TM_OWN(h, key)
    mt = h->metatable;
    m = luaJ_method(L, mt, JIT_S32(KC_HASH));
    v = TM_WAY(m, mt, key); TM_CKWAY(v, mt, key)
  }
  JIT_GOTO(X0);
}
/* R[A] := the string key PC0 of the table in the upvalue UVB of the inlined
   callee, the Lua closure in slot RB */
#define BK_ISTAB(v)	(jit_likely(ttistable(v)) || JIT_MUTATED("t2.lib.table"))
#define BK_UPVC	(*(UpVal **)JIT_PLUS(clLvalue(JIT_vRB), UVB))
JIT_STENCIL(bglobal) {
  const TValue *v = BK_UPVC->v.p;
  if (BK_ISTAB(v))
    { BK_GET(HOW_b, hvalue(v), JIT_vRA) }
  JIT_GOTO(X0);
}
/* R[A] := the C function PC0, if that is what the key K[1] has in the table that
   the key K[0] has in the table in upvalue UVB; the node of the second: holes A
   and K.  (blibc: the upvalue is one of the inlined callee, as above; blibe: only
   the check, where the region is entered; blibf, blibg: K[0] has the function.)
   K[2] is the table that the upvalue had, and K[3] where 'luaJ_changes' is kept
   when all this was seen last, of tables that are watched from then on; but not
   in a program that changes such tables often */
#define LIB_CHANGES	512
#define BK_SEEN(k)	(*(unsigned long *)k[3])
#if defined(LUAI_ASSERT) || defined(LUAJ_T2CHECK)
#define BK_CKSEEN(h,TWO,k,f)  \
  { const TValue *v_ = t_hgetstr(h, (TString *)k[0]);  \
    if (TWO && v_ != NULL && ttistable(v_))  \
      v_ = t_hgetstr(hvalue(v_), (TString *)k[1]);  \
    if (v_ == NULL || !ttislcf(v_) || v_->value_.p != f)  \
      luaJ_h_assertfail(__LINE__); }
#else
#define BK_CKSEEN(h,TWO,k,f)	{}
#endif
#define BK_LIB(name,up,TWO,set)  \
JIT_STENCIL(name) {  \
  const TValue *v = (up)->v.p;  \
  void *const *k = (void *const *)(const void *)&JIT_DATA(KC);  \
  void *f = (void *)JIT_U64(PC0);  \
  if (BK_ISTAB(v)) {  \
    Table *h = hvalue(v), *t = h;  \
    if ((jit_likely((void *)h == k[2]) || JIT_MUTATED("t2.lib.env")) &&  \
        (jit_likely(BK_SEEN(k) == luaJ_changes) || JIT_MUTATED("t2.lib.seen")))  \
      BK_CKSEEN(h, TWO, k, f)  \
    else {  \
      const Node *n = BK_NODE(h);  \
      if (!BK_SIZE(h)) JIT_GOTO(X0);  \
      if (TWO) {  \
        if (!BS_IS(n, k[0], ctb(LUA_VTABLE), "t2.lib.")) JIT_GOTO(X0);  \
        t = hvalue(gval(n)); n = BS_NODE(t, A);  \
        if (!BK_SIZEIS(t, K)) JIT_GOTO(X0);  \
      }  \
      if (!BS_IS(n, k[TWO], LUA_VLCF, "t2.lib.f") ||  \
          !(gval(n)->value_.p == f || JIT_MUTATED("t2.lib.fn"))) JIT_GOTO(X0);  \
      if ((void *)h == k[2] && (BK_SEEN(k) | luaJ_changes) < LIB_CHANGES) {  \
        h->flags |= WATCHED; t->flags |= WATCHED;  \
        BK_SEEN(k) = luaJ_changes; }  \
    }  \
    if (set) { JIT_vRA->value_.p = f; settt_(JIT_vRA, LUA_VLCF); }  \
    JIT_NEXT(); }  \
  JIT_GOTO(X0); }
BK_LIB(blib, JIT_UPVAL(), 1, 1)
BK_LIB(blibc, BK_UPVC, 1, 1)
BK_LIB(blibe, JIT_UPVAL(), 1, 0)
BK_LIB(blibf, JIT_UPVAL(), 0, 1)
BK_LIB(blibg, BK_UPVC, 0, 1)

/* table 't' in a register, key 'k' in another or constant; the value in a third
   one, or loaded into one of the two.  The scratch register: of a store, for one
   of the two */
#define PF_KT(k,K,t)  \
  PGN(k,K,t) PGQ(5,k,K,t) PGQ(7,k,K,t) NAT(k,K,t)  \
  T2_FD(PF_F,k,K,t) T2_IS(PF_GET,k,K,t) T2_IR(PF_SET,k,K,t)  \
  PSK(k,K,t) PMM(k,K,t) PSF(7,k,K,t)
#define PF_F(k,K,t,d)	PGF(d,k,K,t) PSF(d,k,K,t)
#define PF_GET(k,K,t,d)	PGI(d,k,K,t) PGT(d,k,K,t)
#define PF_SET(k,K,t,d)	PSI(d,k,K,t)
#define PF_KSET(k,t,d)	KSI(d,k,t)
#define PF_X(k,t,d)  \
  JIT_STENCIL(xgetf_##d##_##k##_##t) { F(d) = XITEM(k, t); JIT_NEXT(); }  \
  JIT_STENCIL(xsetf_##d##_##k##_##t) { XITEM(k, t) = F(d); JIT_NEXT(); }  \
  KSF(d,k,t)
#define KSF(d,k,t)	KSET(ksetf_##d, k, t, LUA_VNUMFLT, n = F(d))
#define PF_KR(t,k)  \
  T2_FE(PF_X,k,t) KSF(7,k,t) PF_KT(k,KEY(k),t) T2_IR(PF_KSET,k,t)
#define PF_T(t)	T2_ID(PF_KR,t)
EACHI(PF_T)
/* the same with a constant key: its index is in the code */
#undef T_ARRIDX
#undef T_ARRVAL
#undef T_ARRKEY
#define T_ARRIDX(u,k)	lua_Unsigned u = JIT_DISP(KI);
#define T_ARRVAL(arr,u)	(*(Value *)((char *)(arr) + JIT_DISP(KV)))
#define T_ARRKEY(u)	TM_KKEY
#define PF_TK(t)	PF_KT(k,TM_KKEY,t)
EACHI(PF_TK)
ACCS(k, TM_KKEY)
ALOOK(k, TM_KKEY)
#define BK_T(t)  \
  T2_FD(BKF,t) BKF(t,7) T2_IR(BKI,t) BKG(t,5) BKM(t)  \
  BKNUM(t) T2_FD(BKPUTF,t) BKPUTF(t,7) T2_IR(BKPUTI,t)
EACHI(BK_T)

/* the value of the string in slot RC, of any type or a typed one */
#define DGET(nm,t,use)  \
JIT_STENCIL(nm##_##t) {  \
  Table *h = PH(t);  \
  const TValue *rc = JIT_vRC;  \
  if (jit_likely(ttisshrstring(rc)) || JIT_MUTATED("t2.dget.str")) {  \
    const TValue *v = t_hgetstr(h, tsvalue(rc));  \
    use }  \
  JIT_GOTO(X0); }
#define DGETM  \
  if (jit_likely(v != NULL && !isempty(v))) { setobj(L, JIT_vRA, v); JIT_NEXT(); }  \
  if (h->metatable == NULL || JIT_MUTATED("t2.dget.meta")) {  \
    setnilvalue(JIT_vRA); JIT_NEXT(); }
#define DTYPE(tag,ASSIGN)  \
  if (jit_likely(v != NULL) && (jit_likely(rawtt(v) == (tag)) ||  \
      JIT_MUTATED("t2.dget.tag"))) { ASSIGN; JIT_NEXT(); }
#define DLOOK(how)  \
  if (v != NULL) { LOOK(how, h, rawtt(v), 0) }  \
  else if (h->metatable == NULL || JIT_MUTATED("t2.dget.meta")) JIT_GOTO(TARGET);
#define DGI(t,d)  \
  DGET(dgeti_##d, t, DTYPE(LUA_VNUMINT, I(d) = ivalue(v)))  \
  DGET(dgett_##d, t, DTYPE(ctb(LUA_VTABLE), I(d) = (lua_Integer)(uintptr_t)gcvalue(v)))
#define DG_T(t)  \
  DGET(dgetm, t, DGETM) DGET(dlookv, t, DLOOK(v)) DGET(dlookn, t, DLOOK(n))  \
  DGET(dgetf_7, t, DTYPE(LUA_VNUMFLT, F(7) = fltvalue(v)))  \
  T2_IR(DGI,t)
EACHI(DG_T)

/* a field of tables of several layouts: at the nodes of the site's inline cache
   (tier 1's), where there must be a value; of type 'tagv', if typed */
#define FG_WAY(c,ok,use)  \
  if (jit_likely(T_CVALID(h, c)) || JIT_MUTATED("t2.bk.gsize")) {  \
    Node *n = T_CNODE(h, c);  \
    if (jit_likely(ok) && jit_likely(BK_KEY(n))) { use; JIT_NEXT(); } }
#define FG(nm,t,way2,ok,use)  \
JIT_STENCIL(nm##_##t) {  \
  Table *h = PH(t);  \
  FG_WAY(*T_CACHE0, ok, use) FG_WAY(*way2, ok, use)  \
  JIT_GOTO(X0); }
#define FG_ANY	(keyisshrstr(n) && BK_NONNIL(rawtt(gval(n)), "g"))
#define FG_TYPE(tagv)	BK_TAG(n, tagv, "g")
#define FG_OVER	(keyisshrstr(n) && BK_OVER(h, rawtt(gval(n)), "gset"))
#define FG_SET(tag,ASSIGN)	{ TValue *v = gval(n); ASSIGN; settt_(v, tag); }
#define FGI(t,d)  \
  FG(fseti_##d, t, T_CACHE1, FG_OVER, FG_SET(LUA_VNUMINT, v->value_.i = I(d)))  \
  FG(fgeti_##d, t, T_CACHE3, FG_TYPE(LUA_VNUMINT), I(d) = ivalue(gval(n)))  \
  FG(fgett_##d, t, T_CACHE3, FG_TYPE(ctb(LUA_VTABLE)),  \
     I(d) = (lua_Integer)(uintptr_t)gcvalue(gval(n)))
#define FGF(t,d)  \
  FG(fgetf_##d, t, T_CACHE3, FG_TYPE(LUA_VNUMFLT), F(d) = fltvalue(gval(n)))  \
  FG(fsetf_##d, t, T_CACHE1, FG_OVER, FG_SET(LUA_VNUMFLT, v->value_.n = F(d)))
#define FG_T(t)  \
  T2_IS(FGI,t) T2_FD(FGF,t) FGF(t,7)  \
  FG(fgetm, t, T_CACHE3, FG_ANY, setobj(L, JIT_vRA, gval(n)))  \
  FG(fsetm, t, T_CACHE1, FG_OVER, const TValue *rc = JIT_vRC; Value vv = rc->value_;  \
     lu_byte vt = rawtt(rc); gval(n)->value_ = vv; jit_setkvtags(gval(n), vt);  \
     T_BARRIERNEXT(h, vt, vv))
EACHI(FG_T)
/* any field, also one without a value: tier 1's code for a table in a register */
#define OGET(t)  \
JIT_STENCIL(ogetm_##t) {  \
  StkId ra = JIT_RA;  \
  Table *h = PH(t);  \
  T_GETSTRH(h)  \
  JIT_GOTO(X0); }
EACHI(OGET)


/* slot RA: its tag is the constant B (vise: with bit 4); a boolean from its tag; and
   the tag of what was stored there: B, a string's, a boolean's */
JIT_STENCIL(vis) { T2_X0IF(!JIT_EQ8(rawtt(JIT_vRA), B), "t2.val.is") JIT_NEXT(); }
JIT_STENCIL(vise) {
  T2_X0IF((lu_byte)(rawtt(JIT_vRA) | 0x10) != (lu_byte)JIT_U32(B), "t2.val.ise") JIT_NEXT(); }
/* F7 = the number in slot RA, which is the same as a float; its tag */
JIT_STENCIL(vslotn) {
  const TValue *v = JIT_vRA;
  if (ttisinteger(v)) {
    T2_X0IF(l_castS2U(ivalue(v)) + (1ull << 53) > (1ull << 54), "t2.val.slotfit")
    F(7) = cast_num(ivalue(v));
  }
  else {
    T2_X0IF(!ttisfloat(v), "t2.val.slotn")
    F(7) = fltvalue(v);
  }
  JIT_NEXT();
}
/* I5 = 0 if slot RA is nil, else 1: it has the tag B */
JIT_STENCIL(vslotis_5) {
  T2_X0IF(!JIT_EQ8(rawtt(JIT_vRA), B) && !ttisstrictnil(JIT_vRA), "t2.val.slotis")
  I(5) = !ttisstrictnil(JIT_vRA);
  JIT_NEXT();
}
/* the value in slot RA goes to the address I5 + SC, and its tag to I5 + KI */
JIT_STENCIL(vputa_5) {
  char *p = (char *)(uintptr_t)I(5);
  *(Value *)(void *)(p + JIT_DISP(SC)) = JIT_vRA->value_;
  *(lu_byte *)(p + JIT_DISP(KI)) = rawtt(JIT_vRA);
  JIT_NEXT();
}
JIT_STENCIL(vsloti_5) { I(5) = rawtt(JIT_vRA); JIT_NEXT(); }
/* slot RA becomes the value at the address I5 + SC with the tag at I5 + KI */
JIT_STENCIL(vgetn_5) {
  const char *p = (const char *)(uintptr_t)I(5);
  JIT_vRA->value_ = *(const Value *)(const void *)(p + JIT_DISP(SC));
  settt_(JIT_vRA, *(const lu_byte *)(p + JIT_DISP(KI)));
  JIT_NEXT();
}
/* are the values in slots RA and RB equal?  X0: maybe by '__eq' */
JIT_STENCIL(vsame_5) {
  const TValue *a = JIT_vRA, *b = JIT_vRB;
  int same;
  if (rawtt(a) == rawtt(b) && !ttisfloat(a) &&
      (a->value_.i == b->value_.i || ttisnil(a) || ttisboolean(a))) same = 1;
  else if (ttypetag(a) != ttypetag(b)) {
    same = ttisnumber(a) && ttisnumber(b) &&
           (ttisfloat(a) ? luai_numeq(fltvalue(a), cast_num(ivalue(b))) &&
                           l_castS2U(ivalue(b)) + (1ull << 53) <= (1ull << 54)
                         : luai_numeq(fltvalue(b), cast_num(ivalue(a))) &&
                           l_castS2U(ivalue(a)) + (1ull << 53) <= (1ull << 54));
    T2_X0IF(ttisnumber(a) && ttisnumber(b) && !same &&
            l_castS2U(ttisfloat(a) ? ivalue(b) : ivalue(a)) + (1ull << 53) > (1ull << 54),
            "t2.val.samebig")
  }
  else if (ttisfloat(a)) same = luai_numeq(fltvalue(a), fltvalue(b));
  else {
    same = 0;
    T2_X0IF((ttistable(a) && (hvalue(a)->metatable != NULL ||
                              hvalue(b)->metatable != NULL)) ||
            ttisfulluserdata(a) || ttislngstring(a), "t2.val.same")
  }
  I(5) = same;
  JIT_NEXT();
}
/* I5 = the metatable of the value in slot RA, or 0; X0: it has a "__metatable" */
JIT_STENCIL(vmtof_5) {
  const TValue *x = JIT_vRA;
  const Table *mt = ttistable(x) ? hvalue(x)->metatable :
                    ttisfulluserdata(x) ? uvalue(x)->metatable : G(L)->mt[ttype(x)];
  if (mt != NULL) {
    const TString *k = luaJ_name(L, NM_META);
    const Node *n = MAINPOS(mt, k->hash);
    while (1) {
      T2_X0IF(keyisshrstr(n) && keystrval(n) == k, "t2.val.mtof")
      if (jit_likely(gnext(n) == 0)) break;
      n += gnext(n);
    }
  }
  I(5) = (lua_Integer)(uintptr_t)mt;
  JIT_NEXT();
}
/* is the value in slot RA the string PC0 with the tag B? */
JIT_STENCIL(vanyeq_5) {
  I(5) = JIT_EQ8(rawtt(JIT_vRA), B) && val_(JIT_vRA).gc == (GCObject *)JIT_U64(PC0);
  JIT_NEXT();
}
JIT_STENCIL(vbool_5) { I(5) = rawtt(JIT_vRA) >> 4; JIT_NEXT(); }
JIT_STENCIL(vsome_5) { I(5) = !ttisnil(JIT_vRA); JIT_NEXT(); }
/* slot RA := the constant PC0 with the tag B; the pointer in register d with the tag B;
   the string there; the boolean there */
JIT_STENCIL(vputk) {
  JIT_vRA->value_.i = l_castU2S(JIT_U64(PC0)); JIT_SET8(JIT_vRA->tt_, B) JIT_NEXT(); }
#define VPUTP(d)  \
JIT_STENCIL(vputp_##d) { JIT_vRA->value_.i = I(d); JIT_SET8(JIT_vRA->tt_, B) JIT_NEXT(); }  \
JIT_STENCIL(vputs_##d) {  \
  JIT_vRA->value_.i = I(d);  \
  settt_(JIT_vRA, ctb(((const GCObject *)(uintptr_t)I(d))->tt)); JIT_NEXT(); }  \
JIT_STENCIL(vputb_##d) { settt_(JIT_vRA, cast_byte(LUA_VFALSE | I(d) << 4)); JIT_NEXT(); }
EACHI(VPUTP)

/*
** {===============================================  JIT_NEXT();
}
** The value compiler (ljit_r_val.h): flat memory.  A place is the address in
** register t, plus 8 times register n (for bytes: once; _k: no such register),
** plus the constant SC
** ================================================  JIT_NEXT();
}
*/

#define VAT(t)	((char *)(uintptr_t)I(t) + JIT_DISP(SC))
#define VOFS(x,s)	I(x) * (s)
#define VPUTGET(R,ty,fld,d,nm,ofs,t)  \
JIT_STENCIL(vget##ty##_##d##_##nm##_##t) {  \
  R(d) = ((Value *)(VAT(t) + ofs))->fld; JIT_NEXT(); }  \
JIT_STENCIL(vput##ty##_##d##_##nm##_##t) {  \
  ((Value *)(VAT(t) + ofs))->fld = R(d); JIT_NEXT(); }
#define VF_D(x,t,d)	VPUTGET(F, f, n, d, x, VOFS(x, 8), t)
#define VI_D(x,t,d)	VPUTGET(I, i, i, d, x, VOFS(x, 8), t)
#define VFK_D(t,d)	VPUTGET(F, f, n, d, k, 0, t)
#define VIK_D(t,d)	VPUTGET(I, i, i, d, k, 0, t)
/* the byte there, a tag, is the constant B */
#define VTAG(nm,ofs,t)  \
JIT_STENCIL(vtag_##nm##_##t) {  \
  T2_X0IF(!JIT_EQ8(*(lu_byte *)(VAT(t) + ofs), B), "t2.val.tag")  \
  JIT_NEXT(); }
/* the same with bit 4, which one variant has */
#define VTAGE(nm,ofs,t)  \
JIT_STENCIL(vtage_##nm##_##t) {  \
  T2_X0IF(!JIT_EQ8((lu_byte)(*(lu_byte *)(VAT(t) + ofs) | 0x10), B), "t2.val.tage")  \
  JIT_NEXT(); }
/* the byte there := the constant B, or the byte in I5: the tag of the string or of the
   boolean in Id */
#define VPUTT(nm,ofs,t)  \
JIT_STENCIL(vputt_##nm##_##t) {  \
  JIT_SET8(*(lu_byte *)(VAT(t) + ofs), B) JIT_NEXT(); }  \
JIT_STENCIL(vputb_5_##nm##_##t) {  \
  *(lu_byte *)(VAT(t) + ofs) = (lu_byte)I(5); JIT_NEXT(); }
#define VTAGOF(d)  \
JIT_STENCIL(vtagofs_5_##d) {  \
  I(5) = ctb(((GCObject *)(uintptr_t)I(d))->tt); JIT_NEXT(); }  \
JIT_STENCIL(vtagofb_5_##d) { I(5) = LUA_VFALSE | I(d) << 4; JIT_NEXT(); }
EACHI(VTAGOF)
/* a boolean from its tag there */
#define VGETB(nm,ofs,t)  \
JIT_STENCIL(vgetb_5_##nm##_##t) {  \
  I(5) = *(lu_byte *)(VAT(t) + ofs) >> 4; JIT_NEXT(); }
/* the tag there */
#define VGETT(nm,ofs,t)  \
JIT_STENCIL(vgett_5_##nm##_##t) {  \
  I(5) = *(lu_byte *)(VAT(t) + ofs); JIT_NEXT(); }
/* Item n + SC of table t (from 0 on) is there and nil or of type B; or the array is
   full up to it and grows: it is 0 then.  X1: tier 1 does it */
#define VGROW(nm,x,t)  \
JIT_STENCIL(grow_##nm##_##t) {  \
  {  \
    const Table *h = PH(t);  \
    lua_Unsigned u = l_castS2U(x);  \
    if (jit_likely(u < h->asize || JIT_MUTATED("t2.val.growb"))) {  \
      lu_byte g = *getArrTag(h, u) & 0x0f;  \
      T2_X0IF(g != 0 && g != (lu_byte)JIT_U32(B), "t2.val.growt")  \
      JIT_NEXT();  \
    }  \
  }  \
  {  \
    int done;  \
    Table *h;  \
    lua_Unsigned u;  \
    T_COLDREGS();  \
    h = PH(t); u = l_castS2U(x);  \
    T2_KEEP(done = luaJ_growitem(L, h, u))  \
    if (jit_likely(done > 0)) JIT_NEXT();  \
    if (done < 0) JIT_GOTO(X0);  \
    JIT_GOTO(X1);  \
  } }
/* the value of item u of the array of 'h' (without the 'asm' GCC computes 8 * u first) */
static inline __attribute__((always_inline))
Value *t_arrval (const Table *h, lua_Unsigned u) {
  lua_Integer m = ~l_castU2S(u);
  __asm__ ("" : "+r" (m));
  return &h->array[m];
}
/* Item n + SC of table t (from 0 on) has the type of the name, in the array or not: F7
   or I5 becomes it */
#define VGETA(ty,nm,tt,to,fld,x,t)  \
JIT_STENCIL(vgeta##ty##_##nm##_##t) {  \
  const Table *h = PH(t);  \
  const TValue *v;  \
  lua_Unsigned u = l_castS2U(JIT_PLUSS32(x, SC));  \
  if (jit_likely(u < h->asize)) {  \
    T2_X0IF(*getArrTag(h, u) != tt, "t2.val.getaty")  \
    to = t_arrval(h, u)->fld; JIT_NEXT();  \
  }  \
  v = t_hgetint(h, l_castU2S(u + 1u));  \
  T2_X0IF(v == NULL || rawtt(v) != tt, "t2.val.getahash")  \
  to = v->value_.fld;  \
  JIT_NEXT(); }
#define VGETAS(nm,x,t)  \
  VGETA(f, nm, LUA_VNUMFLT, F(7), n, x, t) VGETA(i_5, nm, LUA_VNUMINT, I(5), i, x, t)
/* slot RA becomes item n + SC of table t, from 0 on */
#define VGET(nm,x,t)  \
JIT_STENCIL(vget_##nm##_##t) {  \
  const Table *h = PH(t);  \
  TValue *r = JIT_vRA;  \
  lua_Unsigned u = l_castS2U(JIT_PLUSS32(x, SC));  \
  if (jit_likely(u < h->asize)) {  \
    r->value_ = *t_arrval(h, u); settt_(r, *getArrTag(h, u));  \
    if (!tagisempty(rawtt(r))) JIT_NEXT();  \
  }  \
  else {  \
    const TValue *v = t_hgetint(h, l_castU2S(u + 1u));  \
    if (v != NULL && !isempty(v)) {  \
      r->value_ = v->value_; settt_(r, rawtt(v)); JIT_NEXT();  \
    }  \
  }  \
  T2_X0IF(h->metatable != NULL, "t2.val.getmt")  \
  setnilvalue(r);  \
  JIT_NEXT(); }
/* slot RA becomes the field 'key' of a table, or what its metatables lead to; or X0:
   that is a function, or far away.  The key is PC0, or I5: a string (vgets), but no
   long one (X0), or another object (vgetv) */
#define VGETF_(nm,t,T,k,CK,FIND)  \
JIT_STENCIL(nm##_5_##t) {  \
  const Table *h = PH(t);  \
  const T *key = (const T *)k;  \
  TValue *r = JIT_vRA;  \
  const TValue *v;  \
  CK  \
  v = FIND(h, key);  \
  if (jit_unlikely(v == NULL || isempty(v))) {  \
    const Table *h1 = h;  \
    int left = 16;  /* (they may lead in a circle) */  \
    do {  \
      if (h1->metatable == NULL ||  \
          (v = t_hgetstr(h1->metatable, G(L)->tmname[TM_INDEX])) == NULL || isempty(v)) {  \
        setnilvalue(r); JIT_NEXT();  \
      }  \
      T2_X0IF(!ttistable(v) || --left == 0, "t2.val.getfmt")  \
      h1 = hvalue(v);  \
      v = FIND(h1, key);  \
    } while (v == NULL || isempty(v));  \
  }  \
  r->value_ = v->value_; settt_(r, rawtt(v)); JIT_NEXT();  \
}
/* the value that 'h' has for an object that is no string, or NULL */
static inline __attribute__((always_inline))
TValue *t_hgetgco (const Table *h, const GCObject *key) {
  const Node *n = gnode(h, jit_hashmod(h, point2uint(key)));
  for (;;) {
    int nx = gnext(n);
    if (keyval(n).gc == key && keytt(n) == ctb(key->tt)) return gval((Node *)(uintptr_t)n);
    if (nx == 0) return NULL;
    n += nx;
  }
}
#define VGETF(t)  \
  VGETF_(vgetf, t, TString, JIT_U64(PC0), , t_hgetstr)  \
  VGETF_(vgets, t, TString, (uintptr_t)I(5),  \
         T2_X0IF(key->tt == LUA_VLNGSTR, "t2.val.getlong"), t_hgetstr)  \
  VGETF_(vgetv, t, GCObject, (uintptr_t)I(5), , t_hgetgco)
/* needs a store of 'r' to 'h' no barrier? */
#define NOBARRIER(h,r)	(!isblack(obj2gco(h)) || !iscollectable(r) || !iswhite(gcvalue(r)))
/* the field I5, as in 'vgets' and 'vgetv', becomes slot RA; or X1: tier 1 does it */
#define VSETV_(nm,t,FIND)  \
JIT_STENCIL(nm##_5_##t) {  \
  Table *h = PH(t);  \
  GCObject *key = (GCObject *)(uintptr_t)I(5);  \
  TValue *v = NULL;  \
  int done;  \
  if (jit_likely(key->tt != LUA_VLNGSTR)) {  \
    v = FIND;  \
    if (v != NULL &&  \
        (NOBARRIER(h, JIT_vRA) || JIT_MUTATED("t2.val.setvblack")) &&  \
        (!(h->flags & WATCHED) || JIT_MUTATED("t2.val.setvwatch")) &&  \
        (!isempty(v) || h->metatable == NULL ||  \
         h->metatable->flags & (1u << TM_NEWINDEX) || JIT_MUTATED("t2.val.setvnew"))) {  \
      if (isempty(v) && !JIT_MUTATED("t2.val.setvflags")) invalidateTMcache(h);  \
      v->value_ = JIT_vRA->value_; settt_(v, rawtt(JIT_vRA)); JIT_NEXT();  \
    }  \
  }  \
  { Table *volatile h1 = h; GCObject *volatile key1 = key;  /* (h, key: any register) */  \
    TValue *volatile v1 = v;  \
    T_COLDREGS();  \
    T2_KEEP(done = luaJ_setkey(L, h1, key1, JIT_vRA, v1)) }  \
  if (done) JIT_NEXT();  \
  JIT_GOTO(X1); }
/* the same for the key in slot RB, of any type */
#define VANYKEY(t)  \
JIT_STENCIL(vgetw_##t) {  \
  int done;  \
  T2_KEEP(done = luaJ_getany(PH(t), JIT_vRB, JIT_vRA))  \
  if (jit_likely(done)) JIT_NEXT();  \
  JIT_GOTO(X0); }  \
JIT_STENCIL(vsetw_##t) {  \
  int done;  \
  T2_KEEP(done = luaJ_setany(L, PH(t), JIT_vRB, JIT_vRA))  \
  if (jit_likely(done)) JIT_NEXT();  \
  JIT_GOTO(X1); }
EACHR(VANYKEY)
#define VSETV(t)  \
  VSETV_(vsets, t, (TValue *)(uintptr_t)t_hgetstr(h, (const TString *)(const void *)key))  \
  VSETV_(vsetv, t, t_hgetgco(h, key))
/* the item becomes slot RA, wherever it is; or X1: tier 1 does it */
#define VSET(nm,x,t)  \
JIT_STENCIL(vset_##nm##_##t) {  \
  Table *h = PH(t);  \
  lua_Unsigned u = l_castS2U(JIT_PLUSS32(x, SC));  \
  int done;  \
  if (jit_likely(NOBARRIER(h, JIT_vRA) || JIT_MUTATED("t2.val.setblack"))) {  \
    if (jit_likely(u < h->asize)) {  \
      if (!tagisempty(*getArrTag(h, u)) || JIT_MUTATED("t2.val.setnew")) {  \
        *t_arrval(h, u) = JIT_vRA->value_; *getArrTag(h, u) = rawtt(JIT_vRA); JIT_NEXT();  \
      }  \
    }  \
    else if (jit_likely(u < INT_MAX)) {  /* (a division needs the stack) */  \
      TValue *v = t_hgetint(h, l_castU2S(u + 1u));  \
      if (v != NULL && !isempty(v)) {  \
        v->value_ = JIT_vRA->value_; settt_(v, rawtt(JIT_vRA)); JIT_NEXT();  \
      }  \
    }  \
  }  \
  { Table *volatile h1 = h; volatile lua_Integer k1 = l_castU2S(u + 1u);  /* (as in VSETV_) */  \
    T_COLDREGS();  \
    T2_KEEP(done = luaJ_setitem(L, h1, k1, JIT_vRA)) }  \
  if (done) JIT_NEXT();  \
  JIT_GOTO(X1); }
/* the array in register t; the place there of the tag of item n (KI), and of its value
   (SC) for m = -n.  (Without the 'asm' GCC computes t + n - 9 * n for that, and with
   the same 'm' for two ways it adds before both) */
#define VNUMAT(t,n)  \
  char *arr = (char *)(uintptr_t)I(t);  \
  lu_byte *g = (lu_byte *)arr + (n) + JIT_DISP(KI);  \
  lua_Integer m = -(n);  \
  __asm__ ("" : "+r" (m));
#define VNUMV(m)	((Value *)(void *)(arr + 8 * (m) + JIT_DISP(SC)))
/* Fd = that item, a number that is the same as a float, and I5 = its tag */
#define VNUM(nm,x,t,d)  \
JIT_STENCIL(vnum_5_##d##_##nm##_##t) {  \
  VNUMAT(t, x)  \
  I(5) = *g;  \
  if (I(5) == LUA_VNUMINT && !JIT_MUTATED("t2.val.numint")) {  \
    lua_Integer m1 = m, i;  \
    __asm__ ("" : "+r" (m1));  \
    i = VNUMV(m1)->i;  \
    T2_X0IF(l_castS2U((i >> 53) + 1) > 1, "t2.val.numfit")  \
    F(d) = cast_num(i);  \
  }  \
  else F(d) = VNUMV(m)->n;  \
  JIT_NEXT(); }
#define VNUM_N(n,t,d)	VNUM(n, I(n), t, d)
#define VNUM_K(t,d)	VNUM(k, 0, t, d)
/* Fd = that item, rounded if it has to be */
#define VNUMF(nm,x,t,d)  \
JIT_STENCIL(vnumf_##d##_##nm##_##t) {  \
  VNUMAT(t, x)  \
  if (*g == LUA_VNUMINT) {  \
    lua_Integer m1 = m;  \
    __asm__ ("" : "+r" (m1));  \
    F(d) = cast_num(VNUMV(m1)->i);  \
  }  \
  else F(d) = VNUMV(m)->n;  \
  JIT_NEXT(); }
#define VNUMF_N(n,t,d)	VNUMF(n, I(n), t, d)
#define VNUMF_K(t,d)	VNUMF(k, 0, t, d)
/* it becomes Fd, or the integer of the same value if its tag, I5, says so */
#define VPUTN(nm,x,t,d)  \
JIT_STENCIL(vputn_5_##d##_##nm##_##t) {  \
  VNUMAT(t, x)  \
  if (t == 5) JIT_NEXT();  /* (never used, and GCC would take the array to be 0) */  \
  *g = cast_byte(I(5));  \
  if (I(5) == LUA_VNUMINT) {  \
    lua_Integer m1 = m;  \
    __asm__ ("" : "+r" (m1));  \
    VNUMV(m1)->i = (lua_Integer)F(d);  \
  }  \
  else VNUMV(m)->n = F(d);  \
  JIT_NEXT(); }
#define VPUTN_N(n,t,d)	VPUTN(n, I(n), t, d)
#define VPUTN_K(t,d)	VPUTN(k, 0, t, d)
/* it must be a boolean, and is a test: to TARGET if it is true ('y'), or false */
#define VTSTB(c,is,not,nm,ofs,t)  \
JIT_STENCIL(vtstb_##c##_##nm##_##t) {  \
  lu_byte tt = *(lu_byte *)(VAT(t) + ofs);  \
  if (tt == is) JIT_GOTO(TARGET);  \
  T2_X0IF(tt != not, "t2.val.tstb")  \
  JIT_NEXT(); }
/* the same for what was checked before */
#define VTSTC(c,is,nm,ofs,t)  \
JIT_STENCIL(vtstc_##c##_##nm##_##t) {  \
  if (*(lu_byte *)(VAT(t) + ofs) == is) JIT_GOTO(TARGET);  \
  JIT_NEXT(); }
#define VTSTBS(nm,ofs,t)  \
  VTSTB(y, LUA_VTRUE, LUA_VFALSE, nm, ofs, t)  \
  VTSTB(n, LUA_VFALSE, LUA_VTRUE, nm, ofs, t)  \
  VTSTC(y, LUA_VTRUE, nm, ofs, t) VTSTC(n, LUA_VFALSE, nm, ofs, t)
#define V_NT(t,n)  \
  VTSTBS(n, VOFS(n, 1), t)  \
  VGROW(n, JIT_PLUSS32(I(n), SC), t) VGET(n, I(n), t) VSET(n, I(n), t)  \
  VGETAS(n, I(n), t) VPUTT(n, VOFS(n, 1), t)  \
  T2_FD(VPUTN_N,n,t) VPUTN_N(n,t,7) T2_FD(VNUM_N,n,t) VNUM_N(n,t,7)  \
  VTAGE(n, VOFS(n, 1), t) VGETB(n, VOFS(n, 1), t) VGETT(n, VOFS(n, 1), t)  \
  T2_FD(VNUMF_N,n,t) VNUMF_N(n,t,7)  \
  T2_FD(VF_D,n,t) VF_D(n,t,7) T2_ID(VI_D,n,t) VTAG(n, VOFS(n, 1), t)
/* a table of 2^B nodes; that at offset SC has the short string PC0 as its key */
#define VKEY(t)  \
JIT_STENCIL(vkey_##t) {  \
  const Table *h = PH(t);  \
  const Node *n = (const Node *)(const void *)((const char *)h->node + JIT_DISP(SC));  \
  T2_X0IF(!JIT_EQ8(h->lsizenode, B), "t2.val.nodes")  \
  T2_X0IF(!keyisshrstr(n) || (uint64_t)(uintptr_t)keyval(n).gc != JIT_U64(PC0),  \
          "t2.val.key")  \
  JIT_NEXT(); }
EACHI(VKEY)
/* I5 = the address of the value that the table in register t has for the string I5
   (vfind), or for the object I5 with tag B (vfindp); PC1: a nil */
#define VFIND(nm,t,CK,START,SAME)  \
JIT_STENCIL(nm##_5_##t) {  \
  const Table *h = PH(t);  \
  const GCObject *key = (const GCObject *)(uintptr_t)I(5);  \
  const Node *n;  \
  CK  \
  for (n = START; keyval(n).gc != key || !(SAME); n += gnext(n))  \
    if (gnext(n) == 0) { I(5) = JIT_U64(PC1); JIT_NEXT(); }  \
  I(5) = (lua_Integer)(uintptr_t)gval(n);  \
  JIT_NEXT(); }
#define VFINDS(t)  \
  VFIND(vfind, t, T2_X0IF(key->tt != LUA_VSHRSTR, "t2.val.short"),  \
        MAINPOS(h, ((const TString *)key)->hash), keyisshrstr(n))  \
  VFIND(vfindp, t, , gnode(h, jit_hashmod(h, point2uint(key))),  \
        keytt(n) == JIT_U32(B))
EACHR(VFINDS)
/* the same for the short string PC0 with hash KO */
#define VFINDK(t)  \
JIT_STENCIL(vfindk_5_##t) {  \
  const Table *h = PH(t);  \
  const Node *n;  \
  for (n = MAINPOS(h, JIT_U32(KO));  \
       jit_unlikely((uint64_t)(uintptr_t)keyval(n).gc != JIT_U64(PC0) || !keyisshrstr(n));  \
       n += gnext(n))  \
    if (gnext(n) == 0) { I(5) = JIT_U64(PC1); JIT_NEXT(); }  \
  I(5) = (lua_Integer)(uintptr_t)gval(n);  \
  JIT_NEXT(); }  \
/* I5 = 0 if the value at I5 is a nil, and the metatables of the table lead to none by the  \
   key PC0; 1 if its tag is B; else it goes to slot RA (a nil: as an absent key) and X0 */  \
JIT_STENCIL(vatis_5_##t) {  \
  const TValue *v = (const TValue *)(uintptr_t)I(5);  \
  TValue *r = JIT_vRA;  \
  if (jit_likely(JIT_EQ8(rawtt(v), B))) { I(5) = 1; JIT_NEXT(); }  \
  if (jit_likely(ttisnil(v))) {  \
    const Table *m = PH(t)->metatable;  \
    int left = 16;  /* (they may lead in a circle) */  \
    while (m != NULL) {  \
      const TValue *x = t_hgetstr(m, G(L)->tmname[TM_INDEX]);  \
      if (x == NULL || isempty(x)) { m = NULL; break; }  \
      if (!ttistable(x) || --left == 0) break;  \
      m = hvalue(x);  \
      x = t_hgetstr(m, (const TString *)JIT_U64(PC0));  \
      if (x != NULL && !isempty(x)) break;  \
      m = m->metatable;  \
    }  \
    if (jit_likely(m == NULL) || JIT_MUTATED("t2.val.atmeta")) { I(5) = 0; JIT_NEXT(); }  \
  }  \
  r->value_ = v->value_; settt_(r, ttisnil(v) ? LUA_VABSTKEY : rawtt(v));  \
  T2_X0IF(1, "t2.val.atis")  \
  JIT_NEXT(); }
EACHR(VFINDK)
/* the value at register t has the tag B (vattage: with bit 4; vatnil: is a nil), or as
   before */
#define VATTAG(nm,t,SAME)  \
JIT_STENCIL(nm##_##t) {  \
  const TValue *v = (const TValue *)(const void *)PH(t);  \
  TValue *r = JIT_vRA;  \
  if (jit_likely(SAME)) JIT_NEXT();  \
  r->value_ = v->value_; settt_(r, rawtt(v));  \
  T2_X0IF(1, "t2.val.attag")  \
  JIT_NEXT(); }
#define VATTAGS(t)  \
  VATTAG(vatnil, t, ttisnil(v))  \
  VATTAG(vattag, t, JIT_EQ8(rawtt(v), B))  \
  VATTAG(vattage, t, (lu_byte)(rawtt(v) | 0x10) == (lu_byte)JIT_U32(B))
EACHI(VATTAGS)
/* the index (register n plus SC, or SC) is one of the array part of the table */
#define VBND(nm,u,t)  \
JIT_STENCIL(vbnd_##nm##_##t) {  \
  T2_X0IF((lua_Unsigned)(u) >= PH(t)->asize, "t2.val.bound")  \
  JIT_NEXT(); }
#define VBND_N(t,n)	VBND(n, JIT_PLUSS32(I(n), SC), t)
#define V_T(t)  \
  VGETF(t) VSETV(t)  \
  VTSTBS(k, 0, t)  \
  VGROW(k, JIT_S32(SC), t) VGETAS(k, 0, t) VGET(k, 0, t) VSET(k, 0, t) VPUTT(k, 0, t)  \
  T2_FD(VPUTN_K,t) VPUTN_K(t,7) T2_FD(VNUM_K,t) VNUM_K(t,7)  \
  VTAGE(k, 0, t) VGETB(k, 0, t) VGETT(k, 0, t)  \
  T2_IR(V_NT,t) T2_FD(VNUMF_K,t) VNUMF_K(t,7) T2_FD(VFK_D,t) VFK_D(t,7)  \
  T2_ID(VIK_D,t) VTAG(k, 0, t) T2_ID(VBND_N,t) VBND(k, JIT_U32(SC), t)
EACHI(V_T)

/* the items of the table in register t from index I5 plus KO on, up to that
   plus SC times register c (or a constant), are there (X1) and all have
   the tag that PC1 has 8 times ('e': or its variant without bit 4).  VSAME: how many
   of 8 tags are the same, from the last one down */
#define VSAME(w)	(__builtin_clzg((w), 64) >> 3)
#define VALLIF(c,m)	if (jit_unlikely((c) && !JIT_MUTATED(m))) goto other;
/* a tag from p on differs: does the first that does say that there is no item yet? */
#define VALLOTHER(p,x,M)  \
 other:  \
  while (((*(p) | (M)) & 0xff) == ((x) & 0xff)) (p)++;  \
  if (tagisempty(*(p))) JIT_GOTO(X1);  \
  JIT_GOTO(X0);
#define VALL(nm,t,c,N,M)  \
JIT_STENCIL(nm##_5_##t##_##c) {  \
  const Table *h = PH(t);  \
  lua_Integer n = (N) * (lua_Integer)JIT_S32(SC);  \
  lua_Unsigned u = l_castS2U(JIT_KEYPLUS(I(5))) - 1u, v = u + l_castS2U(n);  \
  uint64_t w, x = JIT_U64(PC1);  \
  const lu_byte *p, *e;  \
  if (jit_unlikely((l_castS2U(N) >= h->asize && !JIT_MUTATED("t2.val.count")) ||  \
                   (u >= h->asize && !JIT_MUTATED("t2.val.first")) ||  \
                   (v >= h->asize && !JIT_MUTATED("t2.val.last"))))  \
    JIT_GOTO(X1);  \
  if (n < 0) { u = v; n = -n; }  \
  p = getArrTag(h, u);  \
  /* the last 8 (of fewer, those before the first: values and size are there) */  \
  __builtin_memcpy(&w, p + n - 7, 8);  \
  w = (w | (M)) ^ x;  \
  if (jit_unlikely(VSAME(w) <= n)) {  \
    VALLIF(n < 8 || w != 0, "t2.val.tail")  \
    e = p + n + 1;  \
    T2_TAGS32(p, e, x, (M), VALLIF)  \
    for (; p < e - 8; p += 8) {  \
      __builtin_memcpy(&w, p, 8);  \
      VALLIF((w | (M)) != x, "t2.val.tags")  \
    }  \
  }  \
  JIT_NEXT();  \
  VALLOTHER(p, x, (M)) }
/* the same for step 1 (u: the first), and from index 1 on (vall0, vall0e) */
#define VALL1(nm,t,c,N,M,U)  \
JIT_STENCIL(nm##_##t##_##c) {  \
  const Table *h = PH(t);  \
  lua_Unsigned u = (U), n = l_castS2U(N);  \
  uint64_t w, x = JIT_U64(PC1);  \
  const lu_byte *p, *e;  \
  if (jit_unlikely((!__builtin_constant_p(U) &&  \
                    u >= h->asize && !JIT_MUTATED("t2.val.first1")) ||  \
                   (n >= h->asize - u && !JIT_MUTATED("t2.val.last1"))))  \
    JIT_GOTO(X1);  \
  p = getArrTag(h, u); e = p + n;  \
  __builtin_memcpy(&w, e - 7, 8);  \
  w = (w | (M)) ^ x;  \
  if (jit_unlikely(l_castS2U(VSAME(w)) <= n)) {  \
    VALLIF(n < 8 || w != 0, "t2.val.tail1")  \
    e++;  \
    T2_TAGS32(p, e, x, (M), VALLIF)  \
    for (; p < e - 8; p += 8) {  \
      __builtin_memcpy(&w, p, 8);  \
      VALLIF((w | (M)) != x, "t2.val.tags1")  \
    }  \
  }  \
  JIT_NEXT();  \
  VALLOTHER(p, x, (M)) }
#define VALLKC	(*(const lua_Integer *)&JIT_DATA(KC))
#define VALL_C(nm,M,t,c)	VALL(nm, t, c, I(c), M)
#define VALL1_C(nm,M,t,c)  \
  VALL1(nm##1_5, t, c, I(c), M, l_castS2U(JIT_KEYPLUS(I(5))) - 1u)  \
  VALL1(nm##0, t, c, I(c), M, 0)
#define VALL_(nm,M,t)  \
  T2_IR(VALL_C,nm,M,t) VALL(nm, t, k, VALLKC, M)  \
  T2_IR(VALL1_C,nm,M,t) VALL1(nm##0, t, k, VALLKC, M, 0)
#define VALLS(t)	VALL_(vall, 0, t) VALL_(valle, 0x1010101010101010u, t)
EACHR(VALLS)

/* I5 := how many items of the table in register t, from index I5 + 1 on, have the
   tag B ('e': or its variant without bit 4).  After them 'ipairs' must end: with no item in the array part, nor in the
   hash part, nor by '__index' */
#define VRUN_(nm,t,M)  \
JIT_STENCIL(nm##_5_##t) {  \
  Table *h = PH(t);  \
  lua_Unsigned u = l_castS2U(I(5)), n = h->asize;  \
  lua_Integer c = 0;  \
  if (jit_likely(u < n)) {  \
    const lu_byte *b = getArrTag(h, u), *p = b, *e = b + (n - u);  \
    uint64_t w, x = JIT_U32(B) * (uint64_t)0x0101010101010101u;  \
    __asm__("" : "+r"(x));  \
    for (; e - p >= 8; p += 8) {  \
      __builtin_memcpy(&w, p, 8);  \
      if ((w = (w | (M)) ^ x) != 0) { p += __builtin_ctzll(w) >> 3; goto end; }  \
    }  \
    if (p < e) {  /* the last 8; before the first tag are the values and the size */  \
      __builtin_memcpy(&w, e - 8, 8);  \
      w = ((w | (M)) ^ x) >> (8 - (e - p)) * 8;  \
      p = (w != 0) ? p + (__builtin_ctzll(w) >> 3) : e;  \
    }  \
   end:  \
    T2_X0IF(p < e && !tagisempty(*p), "t2.val.run")  \
    c = p - b; u += l_castS2U(c);  \
  }  \
  if (u >= n && jit_unlikely(!isdummy(h))) {  \
    const TValue *v;  \
    T_COLDREGS();  \
    v = t_hgetint(h, l_castU2S(u + 1u));  \
    T2_X0IF(v != NULL && !isempty(v), "t2.val.runhash")  \
  }  \
  T2_X0IF(h->metatable != NULL && !(h->metatable->flags & (1u << TM_INDEX)),  \
          "t2.val.runmeta")  \
  I(5) = c;  \
  JIT_NEXT(); }
#define VRUN(t)	VRUN_(vrun, t, 0) VRUN_(vrune, t, 0x1010101010101010u)
EACHR(VRUN)

/* I5 = the entry after I5 of the table in register t, which has no array part: a
   node, 0 before the first and after the last one; the same of indices, for a table
   that has nothing else; the node whose key is what slot RA has */
#define VNEXT(t)  \
JIT_STENCIL(vnexth_5_##t) {  \
  const Table *h = PH(t);  \
  const Node *n = (const Node *)(uintptr_t)I(5), *e = gnode(h, sizenode(h));  \
  if (n != NULL) n++;  \
  else { T2_X0IF(h->asize != 0, "t2.val.nextarr") n = gnode(h, 0); }  \
  while (jit_likely(n < e) && jit_unlikely(isempty(gval(n)))) n++;  \
  if (jit_unlikely(n >= e)) n = NULL;  \
  I(5) = (lua_Integer)(uintptr_t)n; JIT_NEXT(); }  \
JIT_STENCIL(vnexta_5_##t) {  \
  Table *h = PH(t);  \
  lua_Unsigned u = l_castS2U(I(5)), n = h->asize;  \
  while (u < n && tagisempty(*getArrTag(h, u))) u++;  \
  if (jit_unlikely(u >= n)) { T2_X0IF(!isdummy(h), "t2.val.nexthash") u = ~(lua_Unsigned)0; }  \
  I(5) = l_castU2S(u + 1u); JIT_NEXT(); }  \
JIT_STENCIL(vnopairs_##t) {  \
  const Table *mt = PH(t)->metatable;  \
  T2_X0IF(mt != NULL && !intr_lacks(mt, luaJ_name(L, NM_PAIRS)), "t2.val.pairsmt")  \
  JIT_NEXT(); }  \
JIT_STENCIL(vnextk_5_##t) {  \
  int more;  \
  T2_KEEP(more = luaJ_nextkey(L, PH(t), JIT_vRA, (StkId)(void *)JIT_vRB))  \
  if (jit_unlikely(more < 0)) JIT_GOTO(X0);  \
  I(5) = more; JIT_NEXT(); }  \
JIT_STENCIL(vnode_5_##t) {  \
  const Table *h = PH(t);  \
  const TValue *k = JIT_vRA;  \
  const Node *n = gnode(h, 0), *e = gnode(h, sizenode(h));  \
  while (n < e && (keytt(n) != rawtt(k) || keyval(n).i != k->value_.i)) n++;  \
  T2_X0IF(n == e || h->asize != 0, "t2.val.node")  \
  I(5) = (lua_Integer)(uintptr_t)n; JIT_NEXT(); }
EACHR(VNEXT)

/* slot RA has the item with the index in register n of the table in register t */
#define VITEM(t,n)  \
JIT_STENCIL(vitem_##n##_##t) {  \
  const Table *h = PH(t);  \
  const TValue *v = JIT_vRA;  \
  lua_Unsigned u = l_castS2U(I(n)) - 1u;  \
  T2_X0IF(u >= h->asize, "t2.val.itembound")  \
  T2_X0IF(*getArrTag(h, u) != rawtt(v) ||  \
          (h->array[(lua_Integer)~u].i != v->value_.i && !ttisboolean(v)),  \
          "t2.val.item")  \
  JIT_NEXT(); }
#define VITEMS(t)	T2_ID(VITEM,t)
EACHR(VITEMS)

/* an integer that is the same as a float; slot RA has a float: as an integer if In is
   the tag of one; slot RA becomes nil if In is 0 */
#define VFITI(n)  \
JIT_STENCIL(vfiti_##n) {  \
  T2_X0IF(l_castS2U(I(n)) + (1ull << 53) > (1ull << 54), "t2.val.fiti")  \
  JIT_NEXT(); }  \
JIT_STENCIL(vint_##n) {  \
  if (I(n) == LUA_VNUMINT) setivalue(JIT_vRA, (lua_Integer)fltvalue(JIT_vRA));  \
  JIT_NEXT(); }  \
JIT_STENCIL(vnil_##n) {  \
  if (I(n) == 0) setnilvalue(JIT_vRA);  \
  JIT_NEXT(); }
/* the float in Fd, if its tag It is that of an integer: could be one, and exact as
   the result of two of them (no NaN: x % 0); 0.0 for -0.0 */
#define VFIX(d,t)  \
JIT_STENCIL(vfitf_##d##_##t) {  \
  T2_X0IF(I(t) == LUA_VNUMINT && l_mathop(fabs)(F(d)) >= 0x1p53, "t2.val.fitadd")  \
  JIT_NEXT(); }  \
JIT_STENCIL(vfix_##d##_##t) {  \
  if (I(t) == LUA_VNUMINT) {  \
    T2_X0IF(!(l_mathop(fabs)(F(d)) < 0x1p53), "t2.val.fitf")  \
    F(d) += JIT_MUTATED("t2.val.fixzero") ? -0.0 : 0.0;  \
  }  \
  JIT_NEXT(); }
#define VFIXS(d)	T2_ID(VFIX,d)
EACHI(VFITI)
EACHF(VFIXS) VFIXS(7)

/* Id = where the running closure has upvalue UVB; the length of a table */
#define VMISC(t,d)  \
JIT_STENCIL(vlen_##d##_##t) {  \
  Table *h = PH(t);  \
  if (jit_unlikely(!T_NOLEN(h))) JIT_GOTO(X0);  \
  T_LENGTH(h, n, { I(d) = (lua_Integer)n; JIT_NEXT(); },  \
              { lua_Unsigned n_; T_COLDREGS(); T2_KEEP(n_ = luaH_getn(L, h))  \
                I(d) = l_castU2S(n_); JIT_NEXT(); }) }
#define VUPV(d)  \
JIT_STENCIL(vupv_##d) {  \
  I(d) = (lua_Integer)(uintptr_t)JIT_UPVAL()->v.p; JIT_NEXT(); }  \
T2_ID(VMISC,d)
EACHI(VUPV)
/* the object in Id is stored into the table in register t, or into upvalue UVB; and
   something else is stored over a method, or over nil */
#define VBARR(t,d)  \
JIT_STENCIL(vbarr_##d##_##t) {  \
  Table *h = PH(t);  \
  Value v;  \
  v.gc = (GCObject *)(uintptr_t)I(d);  \
  JIT_BARRIERNEXT(h, ctb(LUA_VTABLE), v, "t2.val.barrier") }
#define VBARR_T(t)  \
  T2_IR(VBARR,t) VBARR(t,5)  \
JIT_STENCIL(vwatch_##t) {  \
  Table *h = PH(t);  \
  if (jit_unlikely(h->flags & WATCHED) && !JIT_MUTATED("t2.val.watch"))  \
    (void)T_CHANGED(h);  \
  JIT_NEXT(); }  \
JIT_STENCIL(vbaru_##t) {  \
  UpVal *uv = JIT_UPVAL();  \
  GCObject *o = (GCObject *)(uintptr_t)I(t);  \
  if (jit_likely(!isblack(uv) || !iswhite(o)) || JIT_MUTATED("t2.val.baru"))  \
    JIT_NEXT();  \
  T_COLDREGS();  \
  T2_KEEP(luaC_barrier_(L, obj2gco(uv), o))  \
  JIT_NEXT(); }
EACHI(VBARR_T)
/* strings, by pointer: Id = the length of that in register s; where its characters
   are; the byte at I5 plus register i or SC (long ones: of any kind) */
#define VSTR(s,d)  \
JIT_STENCIL(vslen_##d##_##s) {  \
  const TString *s_ = VSP(s);  \
  I(d) = (lua_Integer)tsslen(s_); JIT_NEXT(); }  \
JIT_STENCIL(vsptr_##d##_##s) {  \
  I(d) = (lua_Integer)(uintptr_t)getstr(VSP(s)); JIT_NEXT(); }
#define VSP(s)	((const TString *)(uintptr_t)I(s))
#define VBYTE(d,nm,i)  \
JIT_STENCIL(vbyte_5_##d##_##nm) {  \
  I(d) = *(const lu_byte *)((uintptr_t)I(5) + (uintptr_t)(i)); JIT_NEXT(); }
#define VBYTE_D(d,i)	VBYTE(d, i, JIT_PLUSS32(I(i), SC))
/* is register i plus SC, unsigned, less than n? */
#define VBELOW(i,n)  \
JIT_STENCIL(vbelow_##i##_##n) {  \
  T2_X0IF((lua_Unsigned)JIT_PLUSS32(I(i), SC) >= l_castS2U(I(n)), "t2.val.below")  \
  JIT_NEXT(); }
/* Id = the string of the byte in register b */
#define VCHAR(b,d)  \
JIT_STENCIL(vchar_##d##_##b) {  \
  TString *c = jit_bytestr(G(L), (unsigned)I(b) & 0xff);  \
  if (jit_unlikely(c == NULL)) JIT_GOTO(X0);  \
  I(d) = (lua_Integer)(uintptr_t)c; JIT_NEXT(); }
#define VSTRS(r)  \
  T2_ID(VSTR, r) VBYTE(r, k, JIT_S32(SC)) T2_IR(VBYTE_D, r) T2_ID(VBELOW, r) T2_ID(VCHAR, r)
EACHI(VSTRS)
/* the function PC0 of ljit_r_lib.c with the B values from slot RA on; its results
   follow them.  The first k floats are kept.  It did nothing: X0: for now, since
   there is no memory without the collector; X1: it does not know such values */
#define VFAST(k)  \
JIT_STENCIL(vfast_##k) {  \
  StkId a = JIT_RA;  \
  int n = (int)JIT_U32(B);  \
  T_COLDREGS();  \
  L->top.p = a + n;  \
  T2_KEEP(n = ((JitLibFn)JIT_U64(PC0))(L, a, n))  \
  L->top.p = L->ci->top.p;  \
  FDEADS(k) FDEAD(k,7)  \
  if (jit_unlikely(n < 0)) {  \
    if (G(L)->GCdebt <= 0 || G(L)->strt.nuse >= G(L)->strt.size) JIT_GOTO(X0);  \
    JIT_GOTO(X1); }  \
  JIT_NEXT(); }  \
/* I5 = are the strings I5 and F7, by pointer, equal?  Or: PC0 of them */  \
JIT_STENCIL(vstreq_5_##k) {  \
  VSTR2  \
  lua_Integer r = (a == b);  \
  if (!r && jit_unlikely(!strisshr(a) || !strisshr(b)) && !JIT_MUTATED("t2.val.long"))  \
    T2_KEEP(r = luaS_eqstr(a, b))  \
  FDEADS(k) FDEAD(k,7)  \
  I(5) = r; JIT_NEXT(); }  \
JIT_STENCIL(vstrtab_5_##k) {  /* two tables; 2: one may have a '__eq' that says it */  \
  VSTR2  \
  lua_Integer r = (a == b);  \
  if (!r && jit_unlikely(!checknoTM(gco2t(obj2gco(a))->metatable, TM_EQ) ||  \
                         !checknoTM(gco2t(obj2gco(b))->metatable, TM_EQ)))  \
    T2_KEEP(r = luaJ_f_tabeq(L, gco2t(obj2gco(a)), gco2t(obj2gco(b))))  \
  FDEADS(k) FDEAD(k,7)  \
  I(5) = r; JIT_NEXT(); }  \
JIT_STENCIL(vstrfn_5_##k) {  \
  VSTR2  \
  int r;  \
  T2_KEEP(r = ((int (*) (lua_State *, void *, void *))JIT_U64(PC0))(L, a, b))  \
  FDEADS(k) FDEAD(k,7)  \
  I(5) = r; JIT_NEXT(); }
/* I5 = string.sub of the string in slot RA, from I5 to F7, an integer, too */
#define VSUB(k)  \
JIT_STENCIL(vsub_5_##k) {  \
  const TString *s = gco2ts(JIT_vRA->value_.gc);  \
  lua_Integer j;  \
  TString *r;  \
  __builtin_memcpy(&j, &F(7), sizeof(j));  \
  if ((I(5) != j && !JIT_MUTATED("t2.val.sub")) ||  \
      jit_unlikely((r = jit_charstr(G(L), s, j)) == NULL)) {  \
    T_COLDREGS();  \
    T2_KEEP(r = luaJ_h_substr(L, s, I(5), j))  \
    FDEADS(k) FDEAD(k,7)  \
    if (jit_unlikely(r == NULL)) JIT_GOTO(X0);  \
    I(5) = (lua_Integer)(uintptr_t)r; JIT_NEXT(); }  /* (else floats are copied) */  \
  I(5) = (lua_Integer)(uintptr_t)r; JIT_NEXT(); }
EACHF(VSUB) VSUB(7)
#define VSTR2  \
  uint64_t b_;  \
  TString *a = (TString *)(uintptr_t)I(5), *b;  \
  __builtin_memcpy(&b_, &F(7), sizeof(b_)); b = (TString *)(uintptr_t)b_;
EACHF(VFAST) VFAST(7)
/* F7 = the bits of I5 */
JIT_STENCIL(vfbits_5) {
  lua_Integer i = I(5); __builtin_memcpy(&F(7), &i, sizeof(i)); JIT_NEXT(); }
/* math.random, with its state, a userdata, in register s: a float in F7; I5 = 0 to
   I5 */
#define VRST(s)	((uint64_t *)getudatamem((Udata *)(uintptr_t)I(s)))
#define VRND(s)  \
JIT_STENCIL(vrndf_##s) {  \
  F(7) = (lua_Number)(int64_t)(nextrand(VRST(s)) >> 11) * 0x1p-53;  \
  JIT_NEXT(); }  \
JIT_STENCIL(vrndi_5_##s) {  \
  uint64_t *s_ = VRST(s);  \
  I(5) = l_castU2S(randomto(s_, l_castS2U(I(5)))); JIT_NEXT(); }
EACHR(VRND) VRND(5)

/* the address in register t is (is not) that of slot RB (of a slot below RB) */
#define VUPS(t)  \
JIT_STENCIL(vups_##t) {  \
  T2_X0IF((char *)(uintptr_t)I(t) != (char *)JIT_vRB, "t2.val.ups")  \
  JIT_NEXT(); }  \
JIT_STENCIL(vnups_##t) {  \
  T2_X0IF((size_t)((char *)(uintptr_t)I(t) - (char *)base) < JIT_U32(RB),  \
          "t2.val.nups")  \
  JIT_NEXT(); }  \
JIT_STENCIL(vself_##t) {  /* it is the running closure */  \
  T2_X0IF((GCObject *)(uintptr_t)I(t) != gcvalue(s2v(base - 1)), "t2.val.self")  \
  JIT_NEXT(); }
EACHI(VUPS)
/* slot RA = I5 - Ic (m: slot RB) + KO: a loop's index, from its last value and count */
#define VREST(c,x)  \
JIT_STENCIL(vrest_5_##c) {  \
  lua_Integer i_ = I(5) - (x); TValue *v_ = JIT_vRA;  \
  setivalue(v_, JIT_KEYPLUS(i_)); JIT_NEXT(); }
#define VREST_D(c)	VREST(c, I(c))
EACHR(VREST_D) VREST(m, val_(JIT_vRB).i)  /* (it has no tag there) */
/* the end of a turn: count in c, index in i, the step SC */
#define VLOOP(c,i)  \
JIT_STENCIL(vloop_##c##_##i) {  \
  I(i) = JIT_PLUSS32(I(i), SC);  \
  JIT_DECJNZ(I(c), loop);  \
  JIT_NEXT();  \
 loop: ;  \
  JIT_GOTO(TARGET); }
#define VLOOP_C(c)	T2_IR(VLOOP,c)  \
JIT_STENCIL(vcount_##c) {  \
  JIT_DECJNZ(I(c), loop);  \
  JIT_NEXT();  \
 loop: ;  \
  JIT_GOTO(TARGET); }
EACHR(VLOOP_C)
/* (the count is in slot RA) */
#if !defined(JIT_DECJNZM)
#define JIT_DECJNZM(c,l)	do { if ((c)-- != 0) goto l; } while (0)
#endif
JIT_STENCIL(vcount_m) {
  JIT_DECJNZM(val_(JIT_vRA).i, loop);
  JIT_NEXT();
 loop: ;
  JIT_GOTO(TARGET);
}

/* }====================================================== */
