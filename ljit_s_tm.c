/*
** $Id: ljit_s_tm.c $
** Copy-and-patch JIT: register-preserving copies of the tier-1 stencils
** (total regions, ljit_r_tr.c) and typed field access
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

JIT_T2_GLOBALS(gi3, gi4);

#undef JIT_PARAMS
#undef JIT_ARGS
#define JIT_PARAMS	lua_State *L, CallInfo *ci, StkId base,  \
	lua_Integer gi0, lua_Integer gi1, lua_Integer gi2,  \
	JIT_T2_PARAMS34(gi3, gi4)  \
	lua_Number gf0, lua_Number gf1, lua_Number gf2, lua_Number gf3,  \
	lua_Number gf4, lua_Number gf5, lua_Number gf6, lua_Number gf7
#define JIT_ARGS	L, ci, base, gi0, gi1, gi2, JIT_T2_ARGS34(gi3, gi4)  \
	gf0, gf1, gf2, gf3, gf4, gf5, gf6, gf7

extern JIT_PN uintptr_t tmh_CONT (JIT_PARAMS) __asm__("_JIT_CONT");
extern JIT_PN uintptr_t tmh_SKIP (JIT_PARAMS) __asm__("_JIT_SKIP");
extern JIT_PN uintptr_t tmh_TARGET (JIT_PARAMS) __asm__("_JIT_TARGET");
extern JIT_PN uintptr_t tmh_X0 (JIT_PARAMS) __asm__("_JIT_X0");
extern JIT_PN uintptr_t tmh_X1 (JIT_PARAMS) __asm__("_JIT_X1");
extern JIT_PN uintptr_t tmh_XT (JIT_PARAMS) __asm__("_JIT_XT");

#undef JIT_STENCIL
#undef JIT_STENCIL_STRAIGHT
#undef JIT_NEXT
#undef JIT_GOTO
#define JIT_STENCIL(name)	JIT_PN uintptr_t jit_st_tm_##name (JIT_PARAMS)
#define JIT_STENCIL_STRAIGHT(name)	JIT_STENCIL(name)
#define JIT_NEXT()	JIT_MUSTTAIL return tmh_CONT(JIT_ARGS)
#define JIT_GOTO(h)	JIT_MUSTTAIL return tmh_##h(JIT_ARGS)

#include "ljit_s_table.c"
#include "ljit_s_load.c"
#include "ljit_s_cmp.c"
#include "ljit_s_arith.c"
#include "ljit_s_loop.c"
#include "ljit_s_intr.c"

#define F(n)	gf##n
#define I(n)	gi##n
#define EACHF(M)	M(0) M(1) M(2) M(3) M(4) M(5) M(6)
#define EACHI(M)	M(0) M(1) M(2) M(3) M(4)
#define gi9	((lua_Integer)(uintptr_t)hvalue(JIT_vRB))	/* STUDY: a table in its slot */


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
EACHI(UPV_I)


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

/* STUDY: the array of a table by its address in a register (or, 9, in the slot RB);
   its size is in the slot after RB.  hdr: both, of a table; hdn: that has no
   metatable */
#define gu0 gi0
#define gu1 gi1
#define gu2 gi2
#define gu3 gi3
#define gu4 gi4
#define gu9 ivalue(JIT_vRB)
#define UITEM(k,h,test,...)  \
  T_ARRIDX(u_, k)  \
  if (jit_likely(u_ < l_castS2U((JIT_vRB + 1)->value_.i))) {  \
    char *arr_ = (char *)(uintptr_t)gu##h;  \
    lu_byte *tag_ = cast(lu_byte*, arr_) + sizeof(unsigned) + u_; (void)tag_;  \
    if (jit_likely(test)) {  \
      Value *v = &((Value *)arr_)[(lua_Integer)~u_]; __VA_ARGS__; JIT_NEXT(); } }  \
  JIT_GOTO(X0);
#define UD(d,ks,K,h)  \
JIT_STENCIL(ugeti_##d##_##ks##_##h) { UITEM(K, h, *tag_ == LUA_VNUMINT, I(d) = v->i) }  \
JIT_STENCIL(ugett_##d##_##ks##_##h) { UITEM(K, h, *tag_ == ctb(LUA_VTABLE), I(d) = (lua_Integer)(uintptr_t)v->gc) }  \
JIT_STENCIL(useti_##d##_##ks##_##h) { UITEM(K, h, 1, *tag_ = LUA_VNUMINT; v->i = I(d)) }
#define UK(ks,K,h)  \
JIT_STENCIL(ugetf_7_##ks##_##h) { UITEM(K, h, *tag_ == LUA_VNUMFLT, F(7) = v->n) }  \
JIT_STENCIL(usetf_7_##ks##_##h) { UITEM(K, h, 1, *tag_ = LUA_VNUMFLT; v->n = F(7)) }  \
UD(0,ks,K,h) UD(1,ks,K,h) UD(2,ks,K,h) UD(3,ks,K,h) UD(4,ks,K,h)
#define UH(h) UK(0,KEY(0),h) UK(1,KEY(1),h) UK(2,KEY(2),h) UK(3,KEY(3),h) UK(4,KEY(4),h) UK(k,(*(const lua_Integer *)&JIT_DATA(KC)),h)
EACHI(UH) UH(9)
#define UHSET(h)  \
  JIT_vRA->value_.i = (lua_Integer)(uintptr_t)(h)->array; (JIT_vRA + 1)->value_.i = (lua_Integer)(h)->asize;
#define UHDR(d,t)  \
JIT_STENCIL(hdr_##d##_##t) { Table *h = PH(t); UHSET(h) I(d) = JIT_vRA->value_.i; JIT_NEXT(); }  \
JIT_STENCIL(hdn_##d##_##t) { Table *h = PH(t);  \
  if (jit_unlikely(h->metatable != NULL)) JIT_GOTO(X0);  \
  UHSET(h) I(d) = JIT_vRA->value_.i; JIT_NEXT(); }
#define UHDRM(t)  \
JIT_STENCIL(hdr_9_##t) { Table *h = PH(t); UHSET(h) JIT_NEXT(); }  \
JIT_STENCIL(hdn_9_##t) { Table *h = PH(t);  \
  if (jit_unlikely(h->metatable != NULL)) JIT_GOTO(X0);  \
  UHSET(h) JIT_NEXT(); }
#define UHDRS(t) UHDR(0,t) UHDR(1,t) UHDR(2,t) UHDR(3,t) UHDR(4,t) UHDRM(t)
EACHI(UHDRS) UHDRS(9)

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
#define ACC(d,ks,K)  \
  AGET(i, I, d, i, LUA_VNUMINT, ks, K) AGET(t, I, d, i, ctb(LUA_VTABLE), ks, K)  \
  ASET(i, I, d, i, LUA_VNUMINT, ks, K)
#define ACCS(ks,K)  \
  AGET(f, F, 7, n, LUA_VNUMFLT, ks, K) ASET(f, F, 7, n, LUA_VNUMFLT, ks, K)  \
  AMEM(ks, K)  \
  ACC(0, ks, K) ACC(1, ks, K) ACC(2, ks, K) ACC(3, ks, K) ACC(4, ks, K)
ACCS(0, KEY(0)) ACCS(1, KEY(1)) ACCS(2, KEY(2)) ACCS(3, KEY(3)) ACCS(4, KEY(4))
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
EACHI(ARR)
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
#define BK_OK(h,n)  \
  Node *n = BK_NODE(h);  \
  if (jit_likely((h)->lsizenode == JIT_U32(C)) || JIT_MUTATED("t2.bk.size"))
#define BK_KEY(n)	(keyval(n).gc == (GCObject *)JIT_U64(PC0) ||  \
			 JIT_MUTATED("t2.bk.key"))
#define BK_TAG(n,tagv,rw)	(T_KVTAGS(n) == TM_KVR(tagv) ||  \
				 JIT_MUTATED("t2.bk." rw "tag"))
#define BK_NONNIL(n,rw)	(!ttisnil(gval(n)) || JIT_MUTATED("t2.bk." rw "nil"))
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
  if (jit_likely(h->lsizenode == JIT_U32(C)) || JIT_MUTATED("t2.bk.size"))  \
    BKTK(h, tagv, #ty, )  \
  JIT_GOTO(X0); }  \
JIT_STENCIL(bkk##ty##_##t) {  \
  BKTK(PH(t), tagv, #ty, )  \
  JIT_GOTO(X0); }
/* the same and the load */
#define BLF(t)  \
JIT_STENCIL(blcf_7_##t) {  \
  Table *h = PH(t);  \
  if (jit_likely(h->lsizenode == JIT_U32(C)) || JIT_MUTATED("t2.bk.size"))  \
    BKTK(h, LUA_VNUMFLT, "f", F(7) = fltvalue(gval(BK_AT(p_))))  \
  JIT_GOTO(X0); }  \
JIT_STENCIL(blkf_7_##t) {  \
  BKTK(PH(t), LUA_VNUMFLT, "f", F(7) = fltvalue(gval(BK_AT(p_))))  \
  JIT_GOTO(X0); }
#define BKCS(r)  \
  BKC(f, r, LUA_VNUMFLT) BKC(i, r, LUA_VNUMINT) BKC(t, r, ctb(LUA_VTABLE))
EACHI(BKCS)
EACHI(BLF)
BKCS(9) BLF(9)
#define BKA(d,t,nm,ASSIGN)  \
JIT_STENCIL(nm##_##d##_##t) {  \
  TValue *v = gval(BK_NODE(PH(t))); ASSIGN; JIT_NEXT(); }
#define BKF(d,t)  \
  BKA(d, t, bgetf, F(d) = fltvalue(v)) BKA(d, t, bsetf, v->value_.n = F(d))
#define BKI(d,t)  \
  BKA(d, t, bgeti, I(d) = ivalue(v)) BKA(d, t, bseti, v->value_.i = I(d))  \
  BKA(d, t, bgett, I(d) = (lua_Integer)(uintptr_t)gcvalue(v))
#define BKM(t)  \
JIT_STENCIL(bgetm_##t) {  \
  Table *h = PH(t);  \
  BK_OK(h, n) {  \
    if (jit_likely(BK_KEY(n)) && jit_likely(keyisshrstr(n)) &&  \
        jit_likely(BK_NONNIL(n, "get"))) {  \
      setobj(L, JIT_vRA, gval(n)); JIT_NEXT(); } }  \
  JIT_GOTO(X0); }  \
JIT_STENCIL(bsetm_##t) {  \
  Table *h = PH(t);  \
  BK_OK(h, n) {  \
    if (jit_likely(BK_KEY(n)) && jit_likely(keyisshrstr(n)) &&  \
        jit_likely(BK_NONNIL(n, "set"))) {  \
      const TValue *rc = JIT_vRC; lu_byte vt = rawtt(rc);  \
      Value vv = rc->value_;  \
      gval(n)->value_ = vv; settt_(gval(n), vt);  \
      T_BARRIERNEXT(h, vt, vv) } }  \
  JIT_GOTO(X0); }

/* table 't' in a register, key 'k' in another or constant; an integer is
   loaded or stored through a third one, but for a load into the table's own
   (4: the scratch register) or the key's; floats through F7 */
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
PGI(4,0,KEY(0),4) PGI(4,1,KEY(1),4) PGI(4,2,KEY(2),4) PGI(4,3,KEY(3),4)
PGI(4,k,TM_KKEY,4)
PGT(4,4,KEY(4),0) PGT(4,4,KEY(4),1) PGT(4,4,KEY(4),2) PGT(4,4,KEY(4),3)
#define PGT_KC(t)  \
  PGT(0,k,TM_KKEY,t) PGT(1,k,TM_KKEY,t) PGT(2,k,TM_KKEY,t)  \
  PGT(3,k,TM_KKEY,t) PGT(4,k,TM_KKEY,t)
EACHI(PGT_KC)
#define BK_T(t)  \
  BKF(7,t) BKI(0,t) BKI(1,t) BKI(2,t) BKI(3,t) BKI(4,t) BKM(t)
EACHI(BK_T)
BK_T(9)
