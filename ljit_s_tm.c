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
** any side effect that is not idempotent: X0 is the out-of-line BRIDGE,
** the ordinary tier-1 stencil of the same instruction.
** Names: 'tm_<tier-1 name>'.
*/

#define ljit_s_tm_c

#define JIT_T2MODE
#define JIT_ABL_NOFWD	/* no forwarding variants here */

#include "ljit_stencil.h"

register lua_Integer gi3 __asm__("rbx");
register lua_Integer gi4 __asm__("rbp");

#undef JIT_PARAMS
#undef JIT_ARGS
#define JIT_PARAMS	lua_State *L, CallInfo *ci, StkId base,  \
	lua_Integer gi0, lua_Integer gi1, lua_Integer gi2,  \
	lua_Number gf0, lua_Number gf1, lua_Number gf2, lua_Number gf3,  \
	lua_Number gf4, lua_Number gf5, lua_Number gf6, lua_Number gf7
#define JIT_ARGS	L, ci, base, gi0, gi1, gi2, gf0, gf1, gf2, gf3, gf4, gf5, gf6, gf7

extern JIT_PN uintptr_t tmh_CONT (JIT_PARAMS) __asm__("_JIT_CONT");
extern JIT_PN uintptr_t tmh_SKIP (JIT_PARAMS) __asm__("_JIT_SKIP");
extern JIT_PN uintptr_t tmh_TARGET (JIT_PARAMS) __asm__("_JIT_TARGET");
extern JIT_PN uintptr_t tmh_X0 (JIT_PARAMS) __asm__("_JIT_X0");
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
#undef JIT_FNADDR
#include "ljit_s_intr.c"

#define F(n)	gf##n
#define I(n)	gi##n
#define EACHF(M)	M(0) M(1) M(2) M(3) M(4) M(5) M(6)
#define EACHI(M)	M(0) M(1) M(2) M(3) M(4)


/* upvalues: one that points into the running frame (lua_upvaluejoin)
   takes the bridge, which has every register in its slot */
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

#define UPV_F(d)  \
JIT_STENCIL(getupf_##d) {  \
  TValue *v = JIT_UPVAL()->v.p;  \
  if (jit_unlikely(!ttisfloat(v)) && !JIT_MUTATED("t2.upv.ftag"))  \
    JIT_GOTO(X0);  \
  if (jit_unlikely(TM_INFRAME(v, "get"))) JIT_GOTO(X0);  \
  F(d) = fltvalue(v); JIT_NEXT(); }  \
JIT_STENCIL(setupf_##d) {  \
  TValue *v = JIT_UPVAL()->v.p;  \
  if (jit_unlikely(TM_INFRAME(v, "set"))) JIT_GOTO(X0);  \
  setfltvalue(v, F(d)); JIT_NEXT(); }
#define UPV_I(d)  \
JIT_STENCIL(getupi_##d) {  \
  TValue *v = JIT_UPVAL()->v.p;  \
  if (jit_unlikely(!ttisinteger(v)) && !JIT_MUTATED("t2.upv.itag"))  \
    JIT_GOTO(X0);  \
  if (jit_unlikely(TM_INFRAME(v, "get"))) JIT_GOTO(X0);  \
  I(d) = ivalue(v); JIT_NEXT(); }  \
JIT_STENCIL(setupi_##d) {  \
  TValue *v = JIT_UPVAL()->v.p;  \
  if (jit_unlikely(TM_INFRAME(v, "set"))) JIT_GOTO(X0);  \
  setivalue(v, I(d)); JIT_NEXT(); }
EACHF(UPV_F)
EACHI(UPV_I)


/* key tag and value tag of a node, 'vt' the full tag (T_KV sets the
   collectable bit, which no number has) */
#define TM_KVR(vt)	((uint16_t)((ctb(LUA_VSHRSTR) << 8) | (vt)))

/* integer FORLOOP with its count in memory (a loop with bridges): as tier
   1, and the control variable also in a register */
#define FLM(d)  \
JIT_STENCIL(forloopm_##d) {  \
  StkId ra = JIT_RA;  \
  lua_Unsigned count;  \
  if (jit_unlikely(!ttisinteger(s2v(ra + 1))) &&  \
      !JIT_MUTATED("t2.for.step")) JIT_GOTO(X0);  \
  if (jit_unlikely(!ttisinteger(s2v(ra + 2))) &&  \
      !JIT_MUTATED("t2.for.idx")) JIT_GOTO(X0);  \
  count = l_castS2U(ivalue(s2v(ra)));  \
  if (jit_likely(count > 0)) {  \
    lua_Integer idx = intop(+, ivalue(s2v(ra + 2)), ivalue(s2v(ra + 1)));  \
    chgivalue(s2v(ra), l_castU2S(count - 1));  \
    chgivalue(s2v(ra + 2), idx);  \
    I(d) = idx;  \
    JIT_POLL(XT);  \
    JIT_GOTO(TARGET);  \
  }  \
  JIT_NEXT(); }
EACHI(FLM)


/* integer keys in a register, any value in memory (array part, nil and
   hash part as tier 1) */
#define AGM(k)  \
JIT_STENCIL(agm_##k) {  \
  StkId ra = JIT_RA;  \
  TValue *rb = JIT_vRB;  \
  T_ARRGET_(rb, I(k), s2v(ra))  \
  T_SLOW() }  \
JIT_STENCIL(asm_##k) {  \
  StkId ra = JIT_RA;  \
  T_ARRSET_(s2v(ra), I(k), JIT_vRC)  \
  T_SLOW() }  \
JIT_STENCIL(asmk_##k) {  \
  StkId ra = JIT_RA;  \
  T_ARRSET_(s2v(ra), I(k), JIT_DADDR(KC))  \
  T_SLOW() }
EACHI(AGM)


/*
** Table pointers in registers (type TAB of ljit_r_tr.c): the register
** holds the Table *, its slot may be out of date.  TM_TV makes a TValue
** of it that GCC folds away.
*/
#define TM_TV(nm,t)  \
  TValue nm; nm.value_.gc = (GCObject *)(uintptr_t)I(t);  \
  settt_(&nm, ctb(LUA_VTABLE));
#define TM_KKEY	(*(const lua_Integer *)&JIT_DATA(KC))

#define TABS(d)  \
JIT_STENCIL(ldt_##d) {  \
  TValue *ra = JIT_vRA;  \
  if (jit_unlikely(!ttistable(ra)) && !JIT_MUTATED("t2.tab.tag"))  \
    JIT_GOTO(X0);  \
  I(d) = (lua_Integer)(uintptr_t)gcvalue(ra); JIT_NEXT(); }  \
JIT_STENCIL(lmt_##d) {  /* (known to be a table) */  \
  I(d) = (lua_Integer)(uintptr_t)hvalue(JIT_vRA); JIT_NEXT(); }  \
JIT_STENCIL(stt_##d) {  \
  TValue *ra = JIT_vRA;  \
  ra->value_.gc = (GCObject *)(uintptr_t)I(d);  \
  settt_(ra, ctb(LUA_VTABLE)); JIT_NEXT(); }  \
JIT_STENCIL(getupt_##d) {  \
  TValue *v = JIT_UPVAL()->v.p;  \
  if (jit_unlikely(!ttistable(v)) && !JIT_MUTATED("t2.upv.ttag"))  \
    JIT_GOTO(X0);  \
  if (jit_unlikely(TM_INFRAME(v, "get"))) JIT_GOTO(X0);  \
  I(d) = (lua_Integer)(uintptr_t)gcvalue(v); JIT_NEXT(); }
EACHI(TABS)
JIT_STENCIL(chkt) {
  if (jit_unlikely(!ttistable(JIT_vRA)) && !JIT_MUTATED("t2.tab.chk"))
    JIT_GOTO(X0);
  JIT_NEXT();
}

/* typed array loads: h[k] with the expected tag */
#define PGET(h,k,tagv,ASSIGN)  \
  Table *h_ = (h);  \
  T_ARRIDX(u_, k)  \
  if (jit_likely(u_ < h_->asize) || JIT_MUTATED("t2.arr.bound")) {  \
    Value *arr_ = h_->array;  \
    if (jit_likely(*(cast(lu_byte*, arr_) + sizeof(unsigned) + u_)  \
                   == (tagv)) || JIT_MUTATED("t2.arr.tag")) {  \
      const Value *v = &arr_[(lua_Integer)~u_]; ASSIGN; JIT_NEXT(); }  \
  }  \
  JIT_GOTO(X0);
#define PH(t)	((Table *)(uintptr_t)I(t))

#define PGF(d,ks,K,t)  \
JIT_STENCIL(pgetf_##d##_##ks##_##t) { PGET(PH(t), K, LUA_VNUMFLT, F(d) = v->n) }
#define PGI(d,ks,K,t)  \
JIT_STENCIL(pgeti_##d##_##ks##_##t) { PGET(PH(t), K, LUA_VNUMINT, I(d) = v->i) }
#define PGT(d,ks,K,t)  \
JIT_STENCIL(pgett_##d##_##ks##_##t) { PGET(PH(t), K, ctb(LUA_VTABLE),  \
                                I(d) = (lua_Integer)(uintptr_t)v->gc) }
#define AGT(d,ks,K)  \
JIT_STENCIL(agett_##d##_##ks) {  \
  TValue *rb = JIT_vRB;  \
  if (jit_unlikely(!ttistable(rb)) && !JIT_MUTATED("t2.arr.table"))  \
    JIT_GOTO(X0);  \
  { PGET(hvalue(rb), K, ctb(LUA_VTABLE),  \
         I(d) = (lua_Integer)(uintptr_t)v->gc) } }

#define PSET(t,k,tagv,ASSIGN)  \
  Table *h_ = PH(t);  \
  T_ARRIDX(u_, k)  \
  if (jit_likely(u_ < h_->asize) || JIT_MUTATED("t2.arr.setbound")) {  \
    Value *arr_ = h_->array;  \
    if (jit_likely(!JIT_ISNZ(h_->metatable)) || t_arrsetok(h_, arr_, u_) ||  \
        JIT_MUTATED("t2.arr.newindex")) {  \
      Value *v = &arr_[(lua_Integer)~u_];  \
      *(cast(lu_byte*, arr_) + sizeof(unsigned) + u_) = (tagv);  \
      ASSIGN; JIT_NEXT(); }  \
  }  \
  JIT_GOTO(X0);
#define PSF(d,ks,K,t)  \
JIT_STENCIL(psetf_##d##_##ks##_##t) { PSET(t, K, LUA_VNUMFLT, v->n = F(d)) }
#define PSI(d,ks,K,t)  \
JIT_STENCIL(pseti_##d##_##ks##_##t) { PSET(t, K, LUA_VNUMINT, v->i = I(d)) }

/* a constant that is no object: its value is PC0, its tag B */
#define PSK(ks,K,t)  \
JIT_STENCIL(psetk_##ks##_##t) {  \
  PSET(t, K, (lu_byte)JIT_U32(B), v->i = (lua_Integer)JIT_U64(PC0)) }

/* any value in memory */
#define PMM(ks,K,t)  \
JIT_STENCIL(pgetm_##ks##_##t) {  \
  StkId ra = JIT_RA;  \
  TM_TV(tv, t)  \
  T_ARRGET_(&tv, K, s2v(ra))  \
  T_SLOW() }  \
JIT_STENCIL(psetm_##ks##_##t) {  \
  TM_TV(tv, t)  \
  T_ARRSET_(&tv, K, JIT_vRC)  \
  T_SLOW() }

/*
** Baked field access: the node offset, the table size and the key are
** immediates that the region compiler takes from the site's warm inline
** cache (holes B, C, PC0).  The checks are those of the cache; any other
** layout or type is the slow path.
*/
#define BK_OK(h,n)  \
  Node *n = (Node *)((char *)(h)->node + JIT_U32(B));  \
  if (jit_likely((h)->lsizenode == JIT_U32(C)) || JIT_MUTATED("t2.bk.size"))
#define BK_KEY(n)	(keyval(n).gc == (GCObject *)JIT_U64(PC0) ||  \
			 JIT_MUTATED("t2.bk.key"))
#define BK_TAG(n,tagv,rw)	(T_KVTAGS(n) == TM_KVR(tagv) ||  \
				 JIT_MUTATED("t2.bk." rw "tag"))
#define BK_NONNIL(n,rw)	(!ttisnil(gval(n)) || JIT_MUTATED("t2.bk." rw "nil"))
#define BKG(d,t,nm,ASSIGN,tagv)  \
JIT_STENCIL(nm##_##d##_##t) {  \
  Table *h = PH(t);  \
  BK_OK(h, n) {  \
    if (jit_likely(BK_TAG(n, tagv, "get")) && jit_likely(BK_KEY(n))) {  \
      const TValue *v = gval(n); ASSIGN; JIT_NEXT(); } }  \
  JIT_GOTO(X0); }
#define BKS(d,t,nm,ASSIGN,tagv)  \
JIT_STENCIL(nm##_##d##_##t) {  \
  Table *h = PH(t);  \
  BK_OK(h, n) {  \
    if (jit_likely(BK_TAG(n, tagv, "set")) && jit_likely(BK_KEY(n))) {  \
      TValue *v = gval(n); ASSIGN; JIT_NEXT(); } }  /* (over its own type) */  \
  JIT_GOTO(X0); }
#define BKF(d,t)  \
  BKG(d, t, bgetf, F(d) = fltvalue(v), LUA_VNUMFLT)  \
  BKS(d, t, bsetf, v->value_.n = F(d), LUA_VNUMFLT)
#define BKI(d,t)  \
  BKG(d, t, bgeti, I(d) = ivalue(v), LUA_VNUMINT)  \
  BKG(d, t, bgett, I(d) = (lua_Integer)(uintptr_t)gcvalue(v), ctb(LUA_VTABLE))  \
  BKS(d, t, bseti, v->value_.i = I(d), LUA_VNUMINT)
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
  PF_KT(k,I(k),t) PF_I(k,I(k),t,a,b,c) PGI(k,k,I(k),t) PSI(k,k,I(k),t)  \
  PGT(t,k,I(k),t) PGT(a,k,I(k),t) PGT(b,k,I(k),t) PGT(c,k,I(k),t)
#define PF_KC(t,a,b,c,d)  \
  PF_KT(k,TM_KKEY,t) PF_I(k,TM_KKEY,t,a,b,c) PGI(d,k,TM_KKEY,t)  \
  PSI(d,k,TM_KKEY,t)
#define AGTS(k,K)  \
  AGT(0,k,K) AGT(1,k,K) AGT(2,k,K) AGT(3,k,K) AGT(4,k,K)
PF_KR(0,1,2,3,4) PF_KR(0,2,1,3,4) PF_KR(0,3,1,2,4) PF_KR(0,4,1,2,3)
PF_KR(1,0,2,3,4) PF_KR(1,2,0,3,4) PF_KR(1,3,0,2,4) PF_KR(1,4,0,2,3)
PF_KR(2,0,1,3,4) PF_KR(2,1,0,3,4) PF_KR(2,3,0,1,4) PF_KR(2,4,0,1,3)
PF_KR(3,0,1,2,4) PF_KR(3,1,0,2,4) PF_KR(3,2,0,1,4) PF_KR(3,4,0,1,2)
PF_KR(4,0,1,2,3) PF_KR(4,1,0,2,3) PF_KR(4,2,0,1,3) PF_KR(4,3,0,1,2)
PF_KC(0,1,2,3,4) PF_KC(1,0,2,3,4) PF_KC(2,0,1,3,4) PF_KC(3,0,1,2,4)
PF_KC(4,0,1,2,3)
PGI(4,0,I(0),4) PGI(4,1,I(1),4) PGI(4,2,I(2),4) PGI(4,3,I(3),4)
PGI(4,k,TM_KKEY,4)
PGT(4,4,I(4),0) PGT(4,4,I(4),1) PGT(4,4,I(4),2) PGT(4,4,I(4),3)
#define PGT_KC(t)  \
  PGT(0,k,TM_KKEY,t) PGT(1,k,TM_KKEY,t) PGT(2,k,TM_KKEY,t)  \
  PGT(3,k,TM_KKEY,t) PGT(4,k,TM_KKEY,t)
EACHI(PGT_KC)
AGTS(0,I(0)) AGTS(1,I(1)) AGTS(2,I(2)) AGTS(3,I(3)) AGTS(4,I(4))
AGTS(k,TM_KKEY)
#define BK_T(t)  \
  BKF(7,t) BKI(0,t) BKI(1,t) BKI(2,t) BKI(3,t) BKI(4,t) BKM(t)
EACHI(BK_T)
