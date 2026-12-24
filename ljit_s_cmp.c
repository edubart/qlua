/*
** $Id: ljit_s_cmp.c $
** Copy-and-patch JIT: CMP family stencils
** See Copyright Notice in lua.h
**
** Owns: EQ, LT, LE, EQK, EQI, LTI, LEI, GTI, GEI, TEST, TESTSET.
** Each consumes the following JMP: SKIP = pc+2, TARGET = the JMP's
** target, CONT = pc+1 (the JMP's standalone out-of-line stencil).
** Every opcode has two variants '<OP>__k<k>': 'k' is the k bit baked in
** (the jump is taken when cond == k).  The fall-through is always SKIP
** (laid out right after the stencil).  TARGET of a backward JMP is the
** JMP's own stencil, which polls the trap (I5; ljit.c, 'coderef').
** EQK has four sub-kinds by constant: i (integer fitting 32 bits),
** s (short string), t (nil/false/true: tag compare), g (generic).
** Metamethods go through core functions with savedpc = &cmp+1 (I1), so
** luaV_finishOp works after a yield.
** The selector lives in ljit_r_cmp.c.
*/

#define ljit_s_cmp_c

#include "ljit_stencil.h"

#if !defined(JIT_T2MODE)
#define T2_KEEP(call)	call;
#endif


/*
** Final branch: jump to TARGET when 'cond == K', else fall through to
** SKIP.
*/
#define CMP_JUMP(cond,K) {  \
	if ((cond) == (K)) JIT_GOTO(TARGET);  \
	JIT_GOTO(SKIP); }


/*
** Call 'exp' (a Full core function: metamethods, may yield) as lvm.c's
** Protect does, then reload base and poll the trap; with hooks on, exit
** at the boundary the compare goes to (TARGET or pc+2).
*/
#if defined(JIT_T2MODE)
#define CMP_PROTECT(cond,exp,K)	{ cond = 0; JIT_GOTO(X0); }
#else
#define CMP_PROTECT(cond,exp,K) do {  \
	JIT_SAVESTATE();  \
	cond = (exp);  \
	JIT_RELOADBASE();  \
	if (jit_unlikely(ci->u.l.trap)) {  \
	  if (jit_likely(L->hookmask == 0)) ci->u.l.trap = 0;  \
	  else if ((cond) == (K)) JIT_GOTO(XT);  \
	  else JIT_GOTO(X2);  \
	} } while (0)
#endif


/* define the two variants of an opcode from 'BODY(K)' */
#define CMP_DEFINE(name,BODY)  \
	JIT_STENCIL(name##__k0) { BODY(0) }  \
	JIT_STENCIL(name##__k1) { BODY(1) }


/* OP_LT/OP_LE: 'op_order' of lvm.c.  The integer case addresses the
   slots as base+disp32 (JIT_vRA); the others recompute them
   (JIT_SLOWSLOT), so no slot address is kept in a register on the
   likely path. */
#define SRA	s2v(JIT_SLOWSLOT(RA))
#define SRB	s2v(JIT_SLOWSLOT(RB))

/* the number 'o' as a float, when that is exact for sure (as 'l_intfitsf',
   lvm.c, without a call for the others) */
static inline __attribute__((always_inline))
int cmp_flt (const TValue *o, lua_Number *n) {
  if (ttisfloat(o)) { *n = fltvalue(o); return 1; }
  if (!ttisinteger(o) || (l_castS2U(ivalue(o)) + (1ull << 53) > (1ull << 54) &&
                          !JIT_MUTATED("t1.cmp.exact"))) return 0;
  *n = cast_num(ivalue(o));
  return 1;
}

#define CMP_ORDER(opi,opf,strs,full,K) {  \
	int cond;  \
	lua_Number na, nb;  \
	if (jit_likely((ttisinteger(JIT_vRA) && ttisinteger(JIT_vRB)) ||  \
	               JIT_MUTATED("t1.cmp.inttype")))  \
	  cond = opi(ivalue(JIT_vRA), ivalue(JIT_vRB));  \
	else if (cmp_flt(SRA, &na) && cmp_flt(SRB, &nb))  \
	  cond = opf(na, nb);  \
	else if ((ttisstring(SRA) || JIT_MUTATED("t1.cmp.str")) &&  \
	         ttisstring(SRB) && JIT_CALLSOK)  \
	  T2_KEEP(cond = strs)  \
	else  /* large integers with floats, metamethods */  \
	  CMP_PROTECT(cond, full(L, SRA, SRB), K);  \
	CMP_JUMP(cond, K); }

#define l_lti(a,b)	((a) < (b))
#define l_lei(a,b)	((a) <= (b))
#define l_gti(a,b)	((a) > (b))
#define l_gei(a,b)	((a) >= (b))

#define BODY_LT(K)	CMP_ORDER(l_lti, luai_numlt,  \
	luaJ_h_strless(L, SRA, SRB), luaV_lessthan, K)
#define BODY_LE(K)	CMP_ORDER(l_lei, luai_numle,  \
	!luaJ_h_strless(L, SRB, SRA), luaV_lessequal, K)
CMP_DEFINE(LT, BODY_LT)
CMP_DEFINE(LE, BODY_LE)


/* OP_LTI/LEI/GTI/GEI: 'op_orderI' of lvm.c */
#define CMP_ORDERI(opi,opf,inv,tm,K) {  \
	lua_Integer im = JIT_S32(SB);  \
	int cond;  \
	if (jit_likely(ttisinteger(JIT_vRA) || JIT_MUTATED("t1.cmpi.inttype")))  \
	  cond = opi(ivalue(JIT_vRA), im);  \
	else if (ttisfloat(SRA) || JIT_MUTATED("t1.cmpi.flttype"))  \
	  cond = opf(fltvalue(SRA), cast_num(im));  \
	else  \
	  CMP_PROTECT(cond, luaT_callorderiTM(L, SRA, (int)im, inv,  \
	              (int)JIT_U32(C), tm), K);  \
	CMP_JUMP(cond, K); }

#define BODY_LTI(K)	CMP_ORDERI(l_lti, luai_numlt, 0, TM_LT, K)
#define BODY_LEI(K)	CMP_ORDERI(l_lei, luai_numle, 0, TM_LE, K)
#define BODY_GTI(K)	CMP_ORDERI(l_gti, luai_numgt, 1, TM_LT, K)
#define BODY_GEI(K)	CMP_ORDERI(l_gei, luai_numge, 1, TM_LE, K)
CMP_DEFINE(LTI, BODY_LTI)
CMP_DEFINE(LEI, BODY_LEI)
CMP_DEFINE(GTI, BODY_GTI)
CMP_DEFINE(GEI, BODY_GEI)


#if defined(JIT_T2MODE)
/* a metatable known to have no '__eq' */
#define CMP_NOEQ(mt)	((mt) == NULL || ((mt)->flags & (1u << TM_EQ)) ||  \
			 JIT_MUTATED("t2.eq.meta"))
/* no call: values of one tag compare raw (but tables and userdata with a
   metatable, and long strings); other pairs by the generic code */
#define BODY_EQ(K) {  \
	int cond;  \
	const TValue *a_ = JIT_vRA, *b_ = JIT_vRB;  \
	lua_Number na, nb;  \
	lu_byte ta_ = rawtt(a_), tb_ = rawtt(b_);  \
	if (jit_likely(ta_ == tb_)) {  \
	  if (ta_ == LUA_VNUMFLT)  \
	    cond = luai_numeq(fltvalue(a_), fltvalue(b_));  \
	  else if (ta_ == LUA_VNUMINT)  \
	    cond = (ivalue(a_) == ivalue(b_));  \
	  else if (ta_ & BIT_ISCOLLECTABLE) {  \
	    if (gcvalue(a_) == gcvalue(b_)) cond = 1;  \
	    else if (ta_ == ctb(LUA_VSHRSTR)) cond = 0;  \
	    else if (ta_ == ctb(LUA_VTABLE) && CMP_NOEQ(hvalue(a_)->metatable)  \
	             && CMP_NOEQ(hvalue(b_)->metatable)) cond = 0;  \
	    else JIT_GOTO(X0);  \
	  }  \
	  else if (ta_ == LUA_VNIL || ta_ == LUA_VFALSE || ta_ == LUA_VTRUE)  \
	    cond = 1;  \
	  else JIT_GOTO(X0);  \
	}  \
	else if (novariant(ta_) != novariant(tb_) ||  \
	         novariant(ta_) == LUA_TBOOLEAN) cond = 0;  \
	else if (cmp_flt(a_, &na) && cmp_flt(b_, &nb)) cond = luai_numeq(na, nb);  \
	else JIT_GOTO(X0);  \
	CMP_JUMP(cond, K); }
#else
/* OP_EQ: luaV_equalobj, Protect-ed as in lvm.c except for the inline
   int/int and float/float cases */
#define BODY_EQ(K) {  \
	int cond;  \
	lua_Number na, nb;  \
	if (jit_likely(ttisinteger(JIT_vRA) && ttisinteger(JIT_vRB)))  \
	  cond = (ivalue(JIT_vRA) == ivalue(JIT_vRB));  \
	else if (cmp_flt(SRA, &na) && cmp_flt(SRB, &nb))  \
	  cond = luai_numeq(na, nb);  \
	else  \
	  CMP_PROTECT(cond, luaV_equalobj(L, SRA, SRB), K);  \
	CMP_JUMP(cond, K); }
#endif
CMP_DEFINE(EQ, BODY_EQ)


/* OP_EQI: integer immediate */
#define CMP_EQINT(kv,K) {  \
	lua_Integer im = (kv);  \
	int cond;  \
	if (jit_likely(ttisinteger(JIT_vRA)))  \
	  cond = (ivalue(JIT_vRA) == im);  \
	else if (ttisfloat(SRA))  \
	  cond = luai_numeq(fltvalue(SRA), cast_num(im));  \
	else  \
	  cond = 0;  /* other types cannot be equal to a number */  \
	CMP_JUMP(cond, K); }

#define BODY_EQI(K)	CMP_EQINT(JIT_S32(SB), K)
CMP_DEFINE(EQI, BODY_EQI)


/*
** OP_EQK: luaV_rawequalobj(R[A], K[B]) (constants are basic types, no
** '__eq').  For an integer constant fitting 32 bits this is EQI's test
** (an int32 converts exactly to a float).
*/
#define BODY_EQKi(K)	CMP_EQINT(JIT_S32(KB_I), K)
CMP_DEFINE(EQK_i, BODY_EQKi)

#if defined(JIT_T2MODE)
#define CMP_LSTREQ(cond,ra)	{ cond = 0; JIT_GOTO(X0); }
#else
#define CMP_LSTREQ(cond,ra)	cond = luaV_equalobj(NULL, ra, JIT_DADDR(KB));
#endif
/* short-string constant: short strings are interned; a long string can
   still be equal (external strings), so it takes the full test */
#define BODY_EQKs(K) {  \
	TValue *ra = JIT_vRA;  \
	int cond;  \
	if (jit_likely(rawtt(ra) == ctb(LUA_VSHRSTR)))  \
	  cond = (tsvalue(ra) == tsvalue(JIT_KB));  \
	else if (ttisstring(ra))  \
	  CMP_LSTREQ(cond, ra)  \
	else  \
	  cond = 0;  \
	CMP_JUMP(cond, K); }
CMP_DEFINE(EQK_s, BODY_EQKs)

/* nil/false/true constant: equal iff same variant tag */
#define BODY_EQKt(K) {  \
	TValue *ra = JIT_vRA;  \
	int cond = (ttypetag(ra) == ttypetag(JIT_KB));  \
	CMP_JUMP(cond, K); }
CMP_DEFINE(EQK_t, BODY_EQKt)

#if !defined(JIT_T2MODE)
/* any other constant */
#define BODY_EQKg(K) {  \
	int cond = luaV_equalobj(NULL, JIT_vRA, JIT_DADDR(KB));  \
	CMP_JUMP(cond, K); }
CMP_DEFINE(EQK_g, BODY_EQKg)
#endif


/* OP_TEST */
#define BODY_TEST(K) {  \
	int cond = !l_isfalse(JIT_vRA);  \
	CMP_JUMP(cond, K); }
CMP_DEFINE(TEST, BODY_TEST)


/* OP_TESTSET: jump (after R[A] := R[B]) when !l_isfalse(R[B]) == k */
#define BODY_TESTSET(K) {  \
	TValue *rb = JIT_vRB;  \
	if (l_isfalse(rb) == (K))  \
	  JIT_GOTO(SKIP);  \
	setobj2s(L, JIT_RA, rb);  \
	JIT_GOTO(TARGET); }
CMP_DEFINE(TESTSET, BODY_TESTSET)

