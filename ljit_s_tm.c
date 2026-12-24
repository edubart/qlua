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
#include "ljit_t2regs.h"

#undef JIT_STENCIL
#undef JIT_STENCIL_STRAIGHT
#undef JIT_NEXT
#undef JIT_GOTO
#define JIT_STENCIL(name)	JIT_PN uintptr_t jit_st_tm_##name (T2_PARAMS)
#define JIT_STENCIL_STRAIGHT(name)	JIT_STENCIL(name)
#define JIT_NEXT()	T2_NEXT()
#define JIT_GOTO(h)	T2_GOTO(h)

#include "ljit_s_table.c"
#include "ljit_s_load.c"
#include "ljit_s_cmp.c"
#include "ljit_s_arith.c"
#include "ljit_s_loop.c"
#include "ljit_s_intr.c"

#define F(n)	gf##n
#define I(n)	gi##n
#define EACHF(M)	M(0) M(1) M(2) M(3) M(4) M(5) M(6)
#define EACHI(M)	M(0) M(1) M(2) M(3) M(4) M(5)
#define EACHR(M)	M(0) M(1) M(2) M(3) M(4)  /* (without the scratch) */


/* upvalues: one that points into the running frame (lua_upvaluejoin)
   leaves the region, with every register in its slot */
/* (first the usual case: an open upvalue of a function further down) */
#define TM_INFRAME(v,rw)	(jit_unlikely((char *)(v) >= (char *)base) &&  \
	(size_t)((char *)(v) - (char *)base) <  \
	(size_t)((char *)L->stack_last.p - (char *)base) &&  \
	!JIT_MUTATED("t2.upv.frame" rw))

JIT_STENCIL(GETUPVAL) {
  TValue *v = JIT_UPVAL()->v.p;
  if (jit_unlikely(TM_INFRAME(v, "get"))) JIT_GOTO(X0);
  setobj2s(L, JIT_RA, v);
  JIT_NEXT();
}

JIT_STENCIL(SETUPVAL) {
  UpVal *uv = JIT_UPVAL();
  TValue *v = uv->v.p;
  TValue *ra = JIT_vRA;
  if (jit_unlikely(TM_INFRAME(v, "set"))) JIT_GOTO(X0);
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
  if (jit_unlikely(TM_INFRAME(v, "get"))) JIT_GOTO(X0);  \
  R(d) = v->value_.fld; JIT_NEXT(); }
#define UPV_SET(t,R,d,fld,tag)  \
JIT_STENCIL(setup##t##_##d) {  \
  TValue *v = JIT_UPVAL()->v.p;  \
  if (jit_unlikely(TM_INFRAME(v, "set"))) JIT_GOTO(X0);  \
  v->value_.fld = R(d); settt_(v, tag); JIT_NEXT(); }
#define UPV_F(d)  \
  UPV_D(f, F, d, n, LUA_VNUMFLT) UPV_SET(f, F, d, n, LUA_VNUMFLT)
#define UPV_I(d)  \
  UPV_D(i, I, d, i, LUA_VNUMINT) UPV_SET(i, I, d, i, LUA_VNUMINT)  \
  UPV_D(t, I, d, i, ctb(LUA_VTABLE))
EACHF(UPV_F)
EACHR(UPV_I)


/* key tag and value tag of a node, 'vt' the full tag (T_KV sets the
   collectable bit, which no number has) */
#define TM_KVR(vt)	((uint16_t)((ctb(LUA_VSHRSTR) << 8) | (vt)))

/* a TValue of the table in a register that GCC folds away */
#define TM_TV(nm,t)  \
  TValue nm; nm.value_.gc = (GCObject *)(uintptr_t)I(t);  \
  settt_(&nm, ctb(LUA_VTABLE));
#define TM_KKEY	(*(const lua_Integer *)&JIT_DATA(KC))
/* a key in a register: plus a constant ('ST_SUM', ljit_r_tr.c) */
#define KEY(k)	JIT_KEYPLUS(I(k))

/* typed array loads: h[k] with the expected tag; ELSE: not in the array part */
#define PGET(h,k,tagv,ASSIGN,ELSE)  \
  Table *h_ = (h);  \
  T_ARRIDX(u_, k)  \
  if (jit_likely(u_ < h_->asize) || JIT_MUTATED("t2.arr.bound")) {  \
    Value *arr_ = h_->array;  \
    if (jit_likely(*(cast(lu_byte*, arr_) + sizeof(unsigned) + u_)  \
                   == (tagv)) || JIT_MUTATED("t2.arr.tag")) {  \
      const Value *v = &arr_[(lua_Integer)~u_]; ASSIGN; JIT_NEXT(); }  \
  }  \
  ELSE  \
  JIT_GOTO(X0);
#define PH(t)	((Table *)(uintptr_t)I(t))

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
    if (jit_likely(!JIT_ISNZ(h_->metatable)) || t_arrsetok(h_, arr_, u_) ||  \
        JIT_MUTATED("t2.arr.newindex")) {  \
      Value *v = &arr_[(lua_Integer)~u_];  \
      *(cast(lu_byte*, arr_) + sizeof(unsigned) + u_) = (tagv);  \
      ASSIGN; JIT_NEXT(); }  \
  }  \
  ELSE  \
  JIT_GOTO(X0);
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
  *(cast(lu_byte*, arr_) + sizeof(unsigned) + u_) = (tagv);  \
  arr_[(lua_Integer)~u_].ASSIGN; JIT_NEXT(); }
#define KSI(d,k,t)	KSET(kseti_##d, k, t, LUA_VNUMINT, i = I(d))

/* the same with the table in its slot: RB (gets) or RA (sets); hget and hset look
   into the hash part too, as for t[0] (apart: the others get no jump over it) */
#define HITEM(h,test,...)  \
  if (u_ >= (h)->asize && !isdummy(h)) {  \
    TValue *hs_ = t_hgetint(h, t_arrkey(u_));  \
    if (hs_ != NULL && (test)) { Value *v = &hs_->value_; __VA_ARGS__; JIT_NEXT(); } }
#define ATAB(tv)  \
  if (jit_unlikely(!ttistable(tv)) && !JIT_MUTATED("t2.arr.table"))  \
    JIT_GOTO(X0);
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
#define AMEM(ks,K)  \
JIT_STENCIL(agetm_##ks) {  \
  StkId ra = JIT_RA;  \
  TValue *rb = JIT_vRB;  \
  T_ARRGET(rb, K, s2v(ra))  \
  T_SLOW() }  \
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
#define ACC(d,ks,K)	AGETI(d, ks, K) ASET(i, I, d, i, LUA_VNUMINT, ks, K)
#define ACCS(ks,K)  \
  AGET(f, F, 7, n, LUA_VNUMFLT, ks, K) ASET(f, F, 7, n, LUA_VNUMFLT, ks, K)  \
  AMEM(ks, K)  \
  ACC(0, ks, K) ACC(1, ks, K) ACC(2, ks, K) ACC(3, ks, K) ACC(4, ks, K)  \
  AGETI(5, ks, K)
ACCS(0, KEY(0)) ACCS(1, KEY(1)) ACCS(2, KEY(2)) ACCS(3, KEY(3)) ACCS(4, KEY(4))
ACCS(5, KEY(5))
ACCS(k, TM_KKEY)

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

/* a constant that is no object: its value is PC0, its tag B */
#define PSK(ks,K,t)  \
JIT_STENCIL(psetk_##ks##_##t) {  \
  PSET(PH(t), K, (lu_byte)JIT_U32(B), v->i = (lua_Integer)JIT_V64(PC0), ) }

/* any value in memory */
#define PMM(ks,K,t)  \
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
#define RITEM(k)	(hvalue(JIT_vRB)->array[-I(k)].n)
#define XITEM(k,t)	(((Value *)(uintptr_t)I(t))[-I(k)].n)
#define ARR(t)  \
JIT_STENCIL(arr_##t) {  \
  I(t) = (lua_Integer)(uintptr_t)hvalue(JIT_vRB)->array; JIT_NEXT(); }
EACHR(ARR)
#define RNG(k)  \
JIT_STENCIL(rchk_##k) {  \
  const Table *h = hvalue(JIT_vRB);  \
  lua_Unsigned u = l_castS2U(I(k)) - 1u, n = l_castS2U(ivalue(JIT_vRA));  \
  uint64_t w, x = LUA_VNUMFLT * (uint64_t)0x0101010101010101u;  \
  const lu_byte *p, *e;  \
  __asm__("" : "+r"(x));  \
  if (jit_unlikely((ivalue(s2v(JIT_RA + 1)) != 1 &&  \
                    !JIT_MUTATED("t2.items.step")) ||  \
                   (u >= h->asize && !JIT_MUTATED("t2.items.first")) ||  \
                   (n >= h->asize - u && !JIT_MUTATED("t2.items.last"))))  \
    JIT_GOTO(X0);  \
  p = getArrTag(h, u); e = p + n + 1;  \
  for (; e - p > 8; p += 8) {  \
    __builtin_memcpy(&w, p, 8);  \
    if (jit_unlikely(w != x) && !JIT_MUTATED("t2.items.tags")) JIT_GOTO(X0);  \
  }  \
  __builtin_memcpy(&w, e - 8, 8);  /* (values and size are before the tags) */  \
  if (jit_unlikely((w ^ x) >> (64 - 8 * (e - p)) != 0) &&  \
      !JIT_MUTATED("t2.items.tail")) JIT_GOTO(X0);  \
  JIT_NEXT(); }  \
JIT_STENCIL(rgetf_7_##k) { F(7) = RITEM(k); JIT_NEXT(); }  \
JIT_STENCIL(rsetf_7_##k) { RITEM(k) = F(7); JIT_NEXT(); }
EACHI(RNG)

/*
** ipairs: has the table in slot RB an item after index k, in the array part?  If
** it has none at all, the two variables (slot RA) are nil, and the loop ends; X1:
** '__index' may give one.
*/
#define IPNEXT(k)  \
JIT_STENCIL(ipnext_##k) {  \
  const TValue *rb = JIT_vRB;  \
  if (jit_likely(ttistable(rb)) || JIT_MUTATED("t2.ip.table")) {  \
    Table *h = hvalue(rb);  \
    lua_Unsigned u = l_castS2U(I(k));  \
    TValue v;  \
    if (jit_likely(u < h->asize) && jit_likely(!tagisempty(*getArrTag(h, u))))  \
      JIT_NEXT();  \
    if (tagisempty(luaH_getint(h, l_castU2S(u + 1u), &v)) ||  \
        JIT_MUTATED("t2.ip.hash")) {  \
      StkId ra = JIT_RA;  \
      if (h->metatable != NULL && !(h->metatable->flags & (1u << TM_INDEX)) &&  \
          !JIT_MUTATED("t2.ip.meta")) JIT_GOTO(X1);  \
      setnilvalue(s2v(ra)); setnilvalue(s2v(ra + 1));  \
      JIT_GOTO(TARGET); } }  \
  JIT_GOTO(X0); }
EACHI(IPNEXT)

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
#define BK_TAG(n,tagv,rw)	(T_KVTAGS(n) == TM_KVR(tagv) ||  \
				 JIT_MUTATED("t2.bk." rw "tag"))
/* (the value's tag 'tg', loaded once) */
#define BK_NONNIL(tg,rw)  \
  (jit_likely(novariant(tg) != LUA_TNIL) || JIT_MUTATED("t2.bk." rw "nil"))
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
  JIT_GOTO(X0); }
/* the same and the load */
#define BLF(t)  \
JIT_STENCIL(blcf_7_##t) {  \
  Table *h = PH(t);  \
  if (BK_SIZE(h))  \
    BKTK(h, LUA_VNUMFLT, "f", F(7) = fltvalue(gval(BK_AT(p_))))  \
  JIT_GOTO(X0); }  \
JIT_STENCIL(blkf_7_##t) {  \
  BKTK(PH(t), LUA_VNUMFLT, "f", F(7) = fltvalue(gval(BK_AT(p_))))  \
  JIT_GOTO(X0); }
#define BKCS(r)  \
  BKC(f, r, LUA_VNUMFLT) BKC(i, r, LUA_VNUMINT) BKC(t, r, ctb(LUA_VTABLE))
EACHR(BKCS)
EACHR(BLF)
#define BKA(d,t,nm,ASSIGN)  \
JIT_STENCIL(nm##_##d##_##t) {  \
  TValue *v = gval(BK_NODE(PH(t))); ASSIGN; JIT_NEXT(); }
#define BKF(d,t)  \
  BKA(d, t, bgetf, F(d) = fltvalue(v)) BKA(d, t, bsetf, v->value_.n = F(d))
#define BKG(d,t)  \
  BKA(d, t, bgeti, I(d) = ivalue(v))  \
  BKA(d, t, bgett, I(d) = (lua_Integer)(uintptr_t)gcvalue(v))
#define BKI(d,t)	BKG(d, t) BKA(d, t, bseti, v->value_.i = I(d))
/* any value of the node, or whatever comes next */
#define BK_ANY(h,rw,more)  \
  if (BK_SIZE(h)) {  \
    char *p_ = (char *)(h)->node;  \
    if (jit_likely(BK_KEY(BK_AT(p_)))) {  \
      __asm__("" : "+r"(p_));  \
      if (jit_likely(keyisshrstr(BK_AT(p_)))) {  \
        lu_byte tg_ = rawtt(gval(BK_AT(p_)));  \
        __asm__("" : "+r"(tg_));  \
        if (BK_NONNIL(tg_, rw)) { more; } } } }
#define BK_GET(h,res)  \
  BK_ANY(h, "get", Value v_ = gval(BK_AT(p_))->value_;  \
                   (res)->value_ = v_; settt_(res, tg_); JIT_NEXT())
#define BK_SET(h,rc)  \
  BK_ANY(h, "set", lu_byte vt_ = rawtt(rc); Value vv_ = (rc)->value_;  \
                   gval(BK_AT(p_))->value_ = vv_;  \
                   settt_(gval(BK_AT(p_)), vt_); T_BARRIERNEXT(h, vt_, vv_))
#define BKM(t)  \
JIT_STENCIL(bgetm_##t) {  \
  Table *h = PH(t);  \
  BK_GET(h, JIT_vRA)  \
  JIT_GOTO(X0); }  \
JIT_STENCIL(bsetm_##t) {  \
  Table *h = PH(t);  \
  const TValue *rc = JIT_vRC;  \
  BK_SET(h, rc)  \
  JIT_GOTO(X0); }

/*
** Constructors.  newt_5_<k>: the copy of template PC1 in the scratch register, or X0;
** F0 to F<k-1> and the integers are preserved (as in t2_fcall, ljit_s_t2.c).
** nset: a field of such a table, which has the key at the node of hole B, no
** metatable, and needs no barrier: it is new, and no collection runs in between.
*/
LUAJ_HELPER Table *luaJ_h_newtpl (lua_State *L, const JitTpl *tpl);
#define TM_FDEAD(k,n)  \
	if ((n) >= (k)) __asm__("# F" #n : "=" JIT_FREG(F(n)));
#define NEWT(k)  \
JIT_STENCIL(newt_5_##k) {  \
  Table *t = luaJ_h_newtpl(L, (const JitTpl *)JIT_U64(PC1));  \
  TM_FDEAD(k,0) TM_FDEAD(k,1) TM_FDEAD(k,2) TM_FDEAD(k,3) TM_FDEAD(k,4)  \
  TM_FDEAD(k,5) TM_FDEAD(k,6) TM_FDEAD(k,7)  \
  if (jit_unlikely(t == NULL)) JIT_GOTO(X0);  \
  I(5) = (lua_Integer)(uintptr_t)t; JIT_NEXT(); }
EACHF(NEWT) NEWT(7)
#define NSET(name,t,val,tag)  \
JIT_STENCIL(name##_##t) {  \
  TValue *v = gval(BK_NODE(PH(t)));  \
  v->value_.val; settt_(v, tag); JIT_NEXT(); }
#define NSETR(d,t)  \
  NSET(nseti_##d, t, i = I(d), LUA_VNUMINT)  \
  NSET(nsett_##d, t, gc = (GCObject *)(uintptr_t)I(d), ctb(LUA_VTABLE))
#define NSETS(t)  \
  NSETR(0, t) NSETR(1, t) NSETR(2, t) NSETR(3, t) NSETR(4, t)  \
  NSET(nsetf_7, t, n = F(7), LUA_VNUMFLT)  \
JIT_STENCIL(nsetk_##t) {  \
  setobj(L, gval(BK_NODE(PH(t))), JIT_KC); JIT_NEXT(); }  \
JIT_STENCIL(nsetm_##t) {  \
  const TValue *rc = JIT_vRC;  \
  if (jit_unlikely(ttisnil(rc)) && !JIT_MUTATED("t2.nset.nil")) JIT_GOTO(X0);  \
  setobj(L, gval(BK_NODE(PH(t))), rc); JIT_NEXT(); }
EACHI(NSETS)

/* items of a constructor, B of them after its table: only into an array part
   that has the room (tier 1 resizes it) and without a barrier */
JIT_STENCIL(SETLIST) {
  const TValue *v = JIT_vRA;
  Table *h = hvalue(v);
  unsigned n = JIT_U32(B), i = JIT_U32(C);
  if (jit_unlikely(n + i > h->asize) || jit_unlikely(isblack(h))) JIT_GOTO(X0);
  _Pragma("GCC unroll 1") _Pragma("GCC novector")
  for (; n > 0; n--) {
    v = s2v((StkId)(uintptr_t)v + 1);
    obj2arr(h, i, v);
    i++;
  }
  JIT_NEXT();
}

/* tier 1's accesses, first where the site's cache says: what is not there goes
   the general way (BK_ELSE: with no value of the first in a register) */
#define BK_ELSE()	__asm__ volatile ("" : : : "memory")
JIT_STENCIL(bGETFIELD) {
  StkId ra = JIT_RA;
  TValue *rb = JIT_vRB;
  if (jit_likely(ttistable(rb))) { BK_GET(hvalue(rb), s2v(ra)) }
  BK_ELSE();
  T_GETSTR(rb, 0)
}
#define T_BSETFIELD(name,isk)  \
JIT_STENCIL(name) {  \
  StkId ra = JIT_RA;  \
  const TValue *rc = T_RKC(isk);  \
  if (jit_likely(ttistable(s2v(ra)))) { BK_SET(hvalue(s2v(ra)), rc) }  \
  BK_ELSE();  \
  T_SETSTR_FAST(s2v(ra), rc, 0)  \
  T_SLOW()  \
}
T_BSETFIELD(bSETFIELD, 0)
T_BSETFIELD(bSETFIELD__k, 1)
JIT_STENCIL(bGETTABUP) {
  StkId ra = JIT_RA;
  TValue *upval = JIT_UPVAL()->v.p;
  if (jit_likely(ttistable(upval))) { BK_GET(hvalue(upval), s2v(ra)) }
  BK_ELSE();
  T_GETSTR(upval, 0)
}
/* a method, a Lua function in the table that is '__index' of the metatable.  The
   node of '__index' (PC1): holes A and K; that of the method: BX and AX */
#define BS_NODE(h,o)	((Node *)((char *)(h)->node + JIT_U32(o)))
#define BS_IS(n,k,vt,mut)  \
  ((jit_likely(keyval(n).gc == (GCObject *)(k)) ||  \
    JIT_MUTATED("t2.self." mut "key")) &&  \
   (jit_likely(T_KVTAGS(n) == T_KV(vt)) || JIT_MUTATED("t2.self." mut "tag")))
JIT_STENCIL(bSELF) {
  StkId ra = JIT_RA;
  TValue *rb = JIT_vRB;
  Value v = rb->value_;
  lu_byte tt = rawtt(rb);
  s2v(ra + 1)->value_ = v; settt_(s2v(ra + 1), tt);
  if (jit_likely(tt == ctb(LUA_VTABLE))) {
    Table *h = gco2t(v.gc), *mt, *c;
    if (BK_SIZE(h)) {
      GCObject *key = (GCObject *)JIT_U64(PC0);
      Node *n = BK_NODE(h);
      while (jit_likely(keyval(n).gc != key)) {
        int nx = gnext(n);
        if (jit_unlikely(nx != 0)) { n += nx; continue; }
        mt = h->metatable;
        if (jit_unlikely(mt == NULL) || !BK_SIZEIS(mt, K)) break;
        n = BS_NODE(mt, A);
        if (!BS_IS(n, JIT_U64(PC1), LUA_VTABLE, "index")) break;
        c = hvalue(gval(n));
        if (!BK_SIZEIS(c, AX)) break;
        n = BS_NODE(c, BX);
        if (!BS_IS(n, key, LUA_VLCL, "method")) break;
        setclLvalue(L, s2v(ra), clLvalue(gval(n)));
        JIT_NEXT();
      }
    }
    BK_ELSE();
    if (jit_likely(t_getstr(L, h, tsvalue(JIT_KC), T_HK_KC, s2v(ra), 1)))
      JIT_NEXT();
  }
  else if (novariant(tt) == LUA_TSTRING &&
           t_selfstr(L, tsvalue(JIT_KC), T_HK_KC, s2v(ra)))
    JIT_NEXT();
  T_SLOW()
}

/* SELF of the object in a register, whose class and method are guessed: a chain
   of tables ('JitChain') checked where they are.  Other classes go the general
   way; X0: it is not the closure expected (it is in R[A]), TARGET: the slow path.
   (The size: an array may be where a larger one was, with its old nodes) */
#define MS_TAB(tb,l,mut)  \
  ((jit_likely((tb) == (l)->h) || JIT_MUTATED("t2.chain." mut)) &&  \
   (jit_likely((tb)->node == (l)->node) || JIT_MUTATED("t2.chain.node")) &&  \
   jit_likely((tb)->lsizenode == (l)->lsize))
#define MS_NODE(n,k,vt,mut)  \
  ((jit_likely(keyval(n).gc == (GCObject *)(k)) ||  \
    JIT_MUTATED("t2.chain." mut "key")) &&  \
   (jit_likely(T_KVTAGS(n) == T_KV(vt)) || JIT_MUTATED("t2.chain." mut "tag")))
#define MS_IS(tv)  \
  ((jit_likely(clLvalue(tv) == k->cl) || JIT_MUTATED("t2.chain.cl")) &&  \
   jit_likely(clLvalue(tv)->p == k->p))  /* (its address may be another's by now) */
#define MS_METHOD(l)  \
  if (MS_NODE((l)->m, key, LUA_VLCL, "m") && MS_IS(gval((l)->m))) {  \
    setclLvalue(L, s2v(ra), clLvalue(gval((l)->m)));  \
    JIT_NEXT(); }
#define MSELF(name,t,more)  \
JIT_STENCIL(name##_##t) {  \
  StkId ra = JIT_RA;  \
  const JitChain *k = (const JitChain *)(const void *)&JIT_DATA(KC);  \
  GCObject *key = (GCObject *)JIT_U64(PC0);  \
  Table *h = PH(t);  \
  if (BK_SIZE(h)) {  \
    Node *n = BK_NODE(h);  \
    while (jit_likely(keyval(n).gc != key)) {  \
      int nx = gnext(n);  \
      if (jit_unlikely(nx != 0)) { n += nx; continue; }  \
      {  \
        Table *c = h->metatable;  \
        if (MS_TAB(c, &k->l[0], "class") &&  \
            MS_NODE(k->l[0].idx, k->ename, LUA_VTABLE, "i") &&  \
            (jit_likely(hvalue(gval(k->l[0].idx)) == c) ||  \
             JIT_MUTATED("t2.chain.own"))) { more }  \
        break;  \
      }  \
    }  \
  }  \
  BK_ELSE();  \
  if (jit_unlikely(!t_getstr(L, h, gco2ts(key), T_HK_KC, s2v(ra), 1)))  \
    JIT_GOTO(TARGET);  \
  if ((jit_likely(ttisLclosure(s2v(ra))) && MS_IS(s2v(ra))) ||  \
      JIT_MUTATED("t2.chain.other")) JIT_NEXT();  \
  JIT_GOTO(X0); }
#define MS_1	MS_METHOD(&k->l[0])
/* the class lacks it; its metatable's '__index' is a table that has it */
#define MS_2  \
  if ((jit_likely(keyval(k->l[0].m).gc != key) || JIT_MUTATED("t2.chain.absent")) &&  \
      (jit_likely(gnext(k->l[0].m) == 0) || JIT_MUTATED("t2.chain.next"))) {  \
    c = c->metatable;  \
    if (MS_TAB(c, &k->l[1], "meta") &&  \
        MS_NODE(k->l[1].idx, k->ename, LUA_VTABLE, "p")) {  \
      c = hvalue(gval(k->l[1].idx));  \
      if (MS_TAB(c, &k->l[2], "parent")) { MS_METHOD(&k->l[2]) }  \
    }  \
  }
#define MSELF_T(t)	MSELF(mself1, t, MS_1) MSELF(mself2, t, MS_2)
EACHI(MSELF_T)

/* table 't' in a register, key 'k' in another or constant; an integer is
   loaded or stored through a third one, or loaded into the key's; floats
   through F7 */
#define PF_KT(k,K,t)	\
  PGF(7,k,K,t) PSF(7,k,K,t) PSK(k,K,t) PMM(k,K,t)
#define PF_I(k,K,t,a,b,c)  \
  PGI(a,k,K,t) PGI(b,k,K,t) PGI(c,k,K,t)  \
  PSI(a,k,K,t) PSI(b,k,K,t) PSI(c,k,K,t)
#define PF_KR(k,t,a,b,c)  \
  JIT_STENCIL(xgetf_7_##k##_##t) { F(7) = XITEM(k, t); JIT_NEXT(); }  \
  JIT_STENCIL(xsetf_7_##k##_##t) { XITEM(k, t) = F(7); JIT_NEXT(); }  \
  KSET(ksetf_7, k, t, LUA_VNUMFLT, n = F(7))  \
  KSI(a,k,t) KSI(b,k,t) KSI(c,k,t) KSI(k,k,t)  \
  PF_KT(k,KEY(k),t) PF_I(k,KEY(k),t,a,b,c) PGI(k,k,KEY(k),t) PSI(k,k,KEY(k),t)  \
  PGT(t,k,KEY(k),t) PGT(a,k,KEY(k),t) PGT(b,k,KEY(k),t) PGT(c,k,KEY(k),t)
#define PF_KC(t,a,b,c,d)  \
  PF_KT(k,TM_KKEY,t) PF_I(k,TM_KKEY,t,a,b,c) PGI(d,k,TM_KKEY,t)  \
  PSI(d,k,TM_KKEY,t)
PF_KR(0,1,2,3,4) PF_KR(0,2,1,3,4) PF_KR(0,3,1,2,4) PF_KR(0,4,1,2,3)
PF_KR(1,0,2,3,4) PF_KR(1,2,0,3,4) PF_KR(1,3,0,2,4) PF_KR(1,4,0,2,3)
PF_KR(2,0,1,3,4) PF_KR(2,1,0,3,4) PF_KR(2,3,0,1,4) PF_KR(2,4,0,1,3)
PF_KR(3,0,1,2,4) PF_KR(3,1,0,2,4) PF_KR(3,2,0,1,4) PF_KR(3,4,0,1,2)
PF_KR(4,0,1,2,3) PF_KR(4,1,0,2,3) PF_KR(4,2,0,1,3) PF_KR(4,3,0,1,2)
PF_KC(0,1,2,3,4) PF_KC(1,0,2,3,4) PF_KC(2,0,1,3,4) PF_KC(3,0,1,2,4)
PF_KC(4,0,1,2,3)
/* the same with the scratch register (5) as the value of a load, the key or
   the table; it may be two of them for a load */
#define PF_V5(k,t)	PGI(5,k,KEY(k),t) PGT(5,k,KEY(k),t)
#define PF_K5(v,t)	PGI(v,5,KEY(5),t) PSI(v,5,KEY(5),t) KSI(v,5,t)
#define PF_T5(v,k)	PF_I5(v,k,KEY(k)) PGT(v,k,KEY(k),5) KSI(v,k,5)
#define PF_I5(v,k,K)	PGI(v,k,K,5) PSI(v,k,K,5)
#define PF_5(r,a,b,c,d)  \
  PF_V5(a,r) PF_V5(b,r) PF_V5(c,r) PF_V5(d,r)  \
  PGI(5,k,TM_KKEY,r)  \
  JIT_STENCIL(xgetf_7_5_##r) { F(7) = XITEM(5, r); JIT_NEXT(); }  \
  JIT_STENCIL(xsetf_7_5_##r) { XITEM(5, r) = F(7); JIT_NEXT(); }  \
  KSET(ksetf_7, 5, r, LUA_VNUMFLT, n = F(7)) PF_KT(5,KEY(5),r)  \
  PF_K5(a,r) PF_K5(b,r) PF_K5(c,r) PF_K5(d,r) PGI(5,5,KEY(5),r)  \
  PGT(a,5,KEY(5),r) PGT(b,5,KEY(5),r) PGT(c,5,KEY(5),r) PGT(d,5,KEY(5),r)  \
  PGT(r,5,KEY(5),r) PGT(5,5,KEY(5),r)  \
  KSET(ksetf_7, r, 5, LUA_VNUMFLT, n = F(7)) PF_KT(r,KEY(r),5)  \
  PF_T5(a,r) PF_T5(b,r) PF_T5(c,r) PF_T5(d,r) PF_T5(r,r)  \
  PGI(5,r,KEY(r),5) PGT(5,r,KEY(r),5) PF_I5(r,k,TM_KKEY)
PF_5(0,1,2,3,4) PF_5(1,0,2,3,4) PF_5(2,0,1,3,4) PF_5(3,0,1,2,4) PF_5(4,0,1,2,3)
PF_KT(k,TM_KKEY,5) PGI(5,k,TM_KKEY,5)
#define PGT_KC(t)  \
  PGT(0,k,TM_KKEY,t) PGT(1,k,TM_KKEY,t) PGT(2,k,TM_KKEY,t)  \
  PGT(3,k,TM_KKEY,t) PGT(4,k,TM_KKEY,t) PGT(5,k,TM_KKEY,t)
EACHI(PGT_KC)
#define BK_T(t)  \
  BKF(7,t) BKI(0,t) BKI(1,t) BKI(2,t) BKI(3,t) BKI(4,t) BKG(5,t) BKM(t)
EACHR(BK_T)
