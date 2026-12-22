/*
** $Id: ljit_s_cmp.c $
** Copy-and-patch JIT: CMP family stencils
** See Copyright Notice in lua.h
**
** Owns: EQ, LT, LE, EQK, EQI, LTI, LEI, GTI, GEI, TEST, TESTSET.
** Each consumes the following JMP: SKIP = pc+2, TARGET = the JMP's
** target, CONT = pc+1 (the JMP's standalone out-of-line stencil).
** Every opcode has four variants '<OP>__k<k><b>': 'k' is the k bit
** baked in (the jump is taken when cond == k) and 'b' ("b" or empty)
** marks a backward JMP, whose taken branch polls the trap (I5).  The
** fall-through is always SKIP (laid out right after the stencil).
** EQK has four sub-kinds by constant: i (integer fitting 32 bits),
** s (short string), t (nil/false/true: tag compare), g (generic).
** Metamethods and string orders go through core functions with
** savedpc = &cmp+1 (I1), so luaV_finishOp works after a yield.
** The selector lives in ljit_r_cmp.c.
*/

#define ljit_s_cmp_c

#include "ljit_stencil.h"


/*
** Final branch: jump to TARGET when 'cond == K' (polling the trap on a
** backward jump), else fall through to SKIP.
*/
#define CMP_JUMP(cond,K,B) {  \
	if ((cond) == (K)) {  \
	  if (B) JIT_POLL(XT);  \
	  JIT_GOTO(TARGET);  \
	}  \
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


/* define the four direction variants of an opcode from 'BODY(K,B)' */
#define CMP_DEFINE(name,BODY)  \
	JIT_STENCIL(name##__k0) { BODY(0, 0) }  \
	JIT_STENCIL(name##__k1) { BODY(1, 0) }  \
	JIT_STENCIL(name##__k0b) { BODY(0, 1) }  \
	JIT_STENCIL(name##__k1b) { BODY(1, 1) }

/* orders: register-preserving copies only of the forward variants, and
   none of those with an immediate (regions compare numbers in registers;
   the rest, metamethods, is the bridge) */
#if defined(JIT_T2MODE)
#define CMP_DEFINEO(name,BODY)  \
	JIT_STENCIL(name##__k0) { BODY(0, 0) }  \
	JIT_STENCIL(name##__k1) { BODY(1, 0) }
#else
#define CMP_DEFINEO(name,BODY)	CMP_DEFINE(name, BODY)
#endif


/* OP_LT/OP_LE: 'op_order' of lvm.c.  The integer case addresses the
   slots as base+disp32 (JIT_vRA); the others recompute them
   (JIT_SLOWSLOT), so no slot address is kept in a register on the
   likely path. */
#define SRA	s2v(JIT_SLOWSLOT(RA))
#define SRB	s2v(JIT_SLOWSLOT(RB))
#define CMP_ORDER(opi,opf,full,K,B) {  \
	int cond;  \
	if (jit_likely((ttisinteger(JIT_vRA) && ttisinteger(JIT_vRB)) ||  \
	               JIT_MUTATED("t1.cmp.inttype")))  \
	  cond = opi(ivalue(JIT_vRA), ivalue(JIT_vRB));  \
	else if ((ttisfloat(SRA) && ttisfloat(SRB)) || JIT_MUTATED("t1.cmp.flttype"))  \
	  cond = opf(fltvalue(SRA), fltvalue(SRB));  \
	else  /* mixed numbers (LTnum/LEnum), strings, metamethods */  \
	  CMP_PROTECT(cond, full(L, SRA, SRB), K);  \
	CMP_JUMP(cond, K, B); }

#define l_lti(a,b)	((a) < (b))
#define l_lei(a,b)	((a) <= (b))
#define l_gti(a,b)	((a) > (b))
#define l_gei(a,b)	((a) >= (b))

#define BODY_LT(K,B)	CMP_ORDER(l_lti, luai_numlt, luaV_lessthan, K, B)
#define BODY_LE(K,B)	CMP_ORDER(l_lei, luai_numle, luaV_lessequal, K, B)
CMP_DEFINEO(LT, BODY_LT)
CMP_DEFINEO(LE, BODY_LE)


#if !defined(JIT_T2MODE)
/* OP_LTI/LEI/GTI/GEI: 'op_orderI' of lvm.c */
#define CMP_ORDERI(opi,opf,inv,tm,K,B) {  \
	lua_Integer im = JIT_S32(SB);  \
	int cond;  \
	if (jit_likely(ttisinteger(JIT_vRA) || JIT_MUTATED("t1.cmpi.inttype")))  \
	  cond = opi(ivalue(JIT_vRA), im);  \
	else if (ttisfloat(SRA) || JIT_MUTATED("t1.cmpi.flttype"))  \
	  cond = opf(fltvalue(SRA), cast_num(im));  \
	else  \
	  CMP_PROTECT(cond, luaT_callorderiTM(L, SRA, (int)im, inv,  \
	              (int)JIT_U32(C), tm), K);  \
	CMP_JUMP(cond, K, B); }

#define BODY_LTI(K,B)	CMP_ORDERI(l_lti, luai_numlt, 0, TM_LT, K, B)
#define BODY_LEI(K,B)	CMP_ORDERI(l_lei, luai_numle, 0, TM_LE, K, B)
#define BODY_GTI(K,B)	CMP_ORDERI(l_gti, luai_numgt, 1, TM_LT, K, B)
#define BODY_GEI(K,B)	CMP_ORDERI(l_gei, luai_numge, 1, TM_LE, K, B)
CMP_DEFINE(LTI, BODY_LTI)
CMP_DEFINE(LEI, BODY_LEI)
CMP_DEFINE(GTI, BODY_GTI)
CMP_DEFINE(GEI, BODY_GEI)
#endif


#if defined(JIT_T2MODE)
/* no call: values of one tag compare raw (but tables and userdata with a
   metatable, and long strings); other pairs by the generic code */
#define BODY_EQ(K,B) {  \
	int cond;  \
	const TValue *a_ = JIT_vRA, *b_ = JIT_vRB;  \
	lu_byte ta_ = rawtt(a_), tb_ = rawtt(b_);  \
	if (ta_ == tb_) {  \
	  if (ta_ == LUA_VNUMFLT)  \
	    cond = luai_numeq(fltvalue(a_), fltvalue(b_));  \
	  else if (ta_ == LUA_VNUMINT)  \
	    cond = (ivalue(a_) == ivalue(b_));  \
	  else if (ta_ & BIT_ISCOLLECTABLE) {  \
	    if (gcvalue(a_) == gcvalue(b_)) cond = 1;  \
	    else if (ta_ == ctb(LUA_VSHRSTR)) cond = 0;  \
	    else if (ta_ == ctb(LUA_VTABLE) && hvalue(a_)->metatable == NULL  \
	             && hvalue(b_)->metatable == NULL) cond = 0;  \
	    else JIT_GOTO(X0);  \
	  }  \
	  else if (ta_ == LUA_VNIL || ta_ == LUA_VFALSE || ta_ == LUA_VTRUE)  \
	    cond = 1;  \
	  else JIT_GOTO(X0);  \
	}  \
	else if (novariant(ta_) != novariant(tb_)) cond = 0;  \
	else JIT_GOTO(X0);  \
	CMP_JUMP(cond, K, B); }
#else
/* OP_EQ: luaV_equalobj, Protect-ed as in lvm.c except for the inline
   int/int and float/float cases */
#define BODY_EQ(K,B) {  \
	int cond;  \
	if (jit_likely(ttisinteger(JIT_vRA) && ttisinteger(JIT_vRB)))  \
	  cond = (ivalue(JIT_vRA) == ivalue(JIT_vRB));  \
	else if (ttisfloat(SRA) && ttisfloat(SRB))  \
	  cond = luai_numeq(fltvalue(SRA), fltvalue(SRB));  \
	else  \
	  CMP_PROTECT(cond, luaV_equalobj(L, SRA, SRB), K);  \
	CMP_JUMP(cond, K, B); }
#endif
CMP_DEFINE(EQ, BODY_EQ)


/* OP_EQI: integer immediate */
#define CMP_EQINT(kv,K,B) {  \
	lua_Integer im = (kv);  \
	int cond;  \
	if (jit_likely(ttisinteger(JIT_vRA)))  \
	  cond = (ivalue(JIT_vRA) == im);  \
	else if (ttisfloat(SRA))  \
	  cond = luai_numeq(fltvalue(SRA), cast_num(im));  \
	else  \
	  cond = 0;  /* other types cannot be equal to a number */  \
	CMP_JUMP(cond, K, B); }

#define BODY_EQI(K,B)	CMP_EQINT(JIT_S32(SB), K, B)
CMP_DEFINE(EQI, BODY_EQI)


/*
** OP_EQK: luaV_rawequalobj(R[A], K[B]) (constants are basic types, no
** '__eq').  For an integer constant fitting 32 bits this is EQI's test
** (an int32 converts exactly to a float).
*/
#define BODY_EQKi(K,B)	CMP_EQINT(JIT_S32(KB_I), K, B)
CMP_DEFINE(EQK_i, BODY_EQKi)

#if defined(JIT_T2MODE)
#define CMP_LSTREQ(cond,ra)	{ cond = 0; JIT_GOTO(X0); }
#else
#define CMP_LSTREQ(cond,ra)	cond = luaV_equalobj(NULL, ra, JIT_DADDR(KB));
#endif
/* short-string constant: short strings are interned; a long string can
   still be equal (external strings), so it takes the full test */
#define BODY_EQKs(K,B) {  \
	TValue *ra = JIT_vRA;  \
	int cond;  \
	if (jit_likely(rawtt(ra) == ctb(LUA_VSHRSTR)))  \
	  cond = (tsvalue(ra) == tsvalue(JIT_KB));  \
	else if (ttisstring(ra))  \
	  CMP_LSTREQ(cond, ra)  \
	else  \
	  cond = 0;  \
	CMP_JUMP(cond, K, B); }
CMP_DEFINE(EQK_s, BODY_EQKs)

/* nil/false/true constant: equal iff same variant tag */
#define BODY_EQKt(K,B) {  \
	TValue *ra = JIT_vRA;  \
	int cond = (ttypetag(ra) == ttypetag(JIT_KB));  \
	CMP_JUMP(cond, K, B); }
CMP_DEFINE(EQK_t, BODY_EQKt)

#if !defined(JIT_T2MODE)
/* any other constant */
#define BODY_EQKg(K,B) {  \
	int cond = luaV_equalobj(NULL, JIT_vRA, JIT_DADDR(KB));  \
	CMP_JUMP(cond, K, B); }
CMP_DEFINE(EQK_g, BODY_EQKg)
#endif


/* OP_TEST */
#define BODY_TEST(K,B) {  \
	int cond = !l_isfalse(JIT_vRA);  \
	CMP_JUMP(cond, K, B); }
CMP_DEFINE(TEST, BODY_TEST)


/* OP_TESTSET: jump (after R[A] := R[B]) when !l_isfalse(R[B]) == k */
#define BODY_TESTSET(K,B) {  \
	TValue *rb = JIT_vRB;  \
	if (l_isfalse(rb) == (K))  \
	  JIT_GOTO(SKIP);  \
	setobj2s(L, JIT_RA, rb);  \
	if (B) JIT_POLL(XT);  \
	JIT_GOTO(TARGET); }
CMP_DEFINE(TESTSET, BODY_TESTSET)


/*
** {======================================================
** Result forwarding consumers (see ljit_s_arith.c, '__fw'): the operand
** that the preceding arithmetic produced arrives as 'fv' (integer for
** '__fwi<pos>', float for '__fwf<pos>'); the other operand is read from
** its slot; anything but the fast case runs the generic body (the slot
** holds the forwarded value).  Names: '<OP>__k<k><b>__fw<t><pos>'.
** =======================================================
*/
#if !defined(JIT_ABL_NOFWD)

#define FWCMP_DEFINE(name,BODY)  \
	BODY(name##__k0, 0, 0) BODY(name##__k1, 1, 0)  \
	BODY(name##__k0b, 0, 1) BODY(name##__k1b, 1, 1)

/* LT/LE with R[A] (pos a) or R[B] (pos b) forwarded */
#define FWORD(nm,opi,opf,full,K,B)  \
JIT_STENCIL_FI(nm##__fwia) {  \
  int cond; TValue *o = JIT_vRB;  \
  if (jit_likely(ttisinteger(o) || JIT_MUTATED("t1.fwd.cmpia")))  \
    cond = opi(fv, ivalue(o));  \
  else CMP_PROTECT(cond, full(L, SRA, SRB), K);  \
  CMP_JUMP(cond, K, B); }  \
JIT_STENCIL_FI(nm##__fwib) {  \
  int cond; TValue *o = JIT_vRA;  \
  if (jit_likely(ttisinteger(o) || JIT_MUTATED("t1.fwd.cmpib")))  \
    cond = opi(ivalue(o), fv);  \
  else CMP_PROTECT(cond, full(L, SRA, SRB), K);  \
  CMP_JUMP(cond, K, B); }  \
JIT_STENCIL_FF(nm##__fwfa) {  \
  int cond; TValue *o = JIT_vRB;  \
  if (jit_likely(ttisfloat(o) || JIT_MUTATED("t1.fwd.cmpfa")))  \
    cond = opf(fv, fltvalue(o));  \
  else CMP_PROTECT(cond, full(L, SRA, SRB), K);  \
  CMP_JUMP(cond, K, B); }  \
JIT_STENCIL_FF(nm##__fwfb) {  \
  int cond; TValue *o = JIT_vRA;  \
  if (jit_likely(ttisfloat(o) || JIT_MUTATED("t1.fwd.cmpfb")))  \
    cond = opf(fltvalue(o), fv);  \
  else CMP_PROTECT(cond, full(L, SRA, SRB), K);  \
  CMP_JUMP(cond, K, B); }

#define FWBODY_LT(nm,K,B)	FWORD(nm, l_lti, luai_numlt, luaV_lessthan, K, B)
#define FWBODY_LE(nm,K,B)	FWORD(nm, l_lei, luai_numle, luaV_lessequal, K, B)
FWCMP_DEFINE(LT, FWBODY_LT)
FWCMP_DEFINE(LE, FWBODY_LE)

/* LTI/LEI/GTI/GEI with R[A] forwarded: no type test at all */
#define FWORDI(nm,opi,opf,K,B)  \
JIT_STENCIL_FI(nm##__fwia) {  \
  int cond = opi(fv, (lua_Integer)JIT_S32(SB));  \
  CMP_JUMP(cond, K, B); }  \
JIT_STENCIL_FF(nm##__fwfa) {  \
  int cond = opf(fv, cast_num((lua_Integer)JIT_S32(SB)));  \
  CMP_JUMP(cond, K, B); }

#define FWBODY_LTI(nm,K,B)	FWORDI(nm, l_lti, luai_numlt, K, B)
#define FWBODY_LEI(nm,K,B)	FWORDI(nm, l_lei, luai_numle, K, B)
#define FWBODY_GTI(nm,K,B)	FWORDI(nm, l_gti, luai_numgt, K, B)
#define FWBODY_GEI(nm,K,B)	FWORDI(nm, l_gei, luai_numge, K, B)
FWCMP_DEFINE(LTI, FWBODY_LTI)
FWCMP_DEFINE(LEI, FWBODY_LEI)
FWCMP_DEFINE(GTI, FWBODY_GTI)
FWCMP_DEFINE(GEI, FWBODY_GEI)

#endif
/* }====================================================== */
