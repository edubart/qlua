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
#define CMP_PROTECT(cond,exp,K) do {  \
	JIT_SAVESTATE();  \
	cond = (exp);  \
	JIT_RELOADBASE();  \
	if (jit_unlikely(ci->u.l.trap)) {  \
	  if (jit_likely(L->hookmask == 0)) ci->u.l.trap = 0;  \
	  else if ((cond) == (K)) JIT_GOTO(XT);  \
	  else JIT_GOTO(X2);  \
	} } while (0)


/* define the four direction variants of an opcode from 'BODY(K,B)' */
#define CMP_DEFINE(name,BODY)  \
	JIT_STENCIL(name##__k0) { BODY(0, 0) }  \
	JIT_STENCIL(name##__k1) { BODY(1, 0) }  \
	JIT_STENCIL(name##__k0b) { BODY(0, 1) }  \
	JIT_STENCIL(name##__k1b) { BODY(1, 1) }


/*
** Straight variants for hinted operand types ('<OP>__i<k><b>': integers
** likely, '<OP>__f<k><b>': floats likely): only the likely case stays on
** the main part (see JIT_STENCIL_STRAIGHT); same semantics.
*/
#define CMP_DEFINE_IF(name,BODYI,BODYF)  \
	JIT_STENCIL_STRAIGHT(name##__i0) { BODYI(0, 0) }  \
	JIT_STENCIL_STRAIGHT(name##__i1) { BODYI(1, 0) }  \
	JIT_STENCIL_STRAIGHT(name##__i0b) { BODYI(0, 1) }  \
	JIT_STENCIL_STRAIGHT(name##__i1b) { BODYI(1, 1) }  \
	JIT_STENCIL_STRAIGHT(name##__f0) { BODYF(0, 0) }  \
	JIT_STENCIL_STRAIGHT(name##__f1) { BODYF(1, 0) }  \
	JIT_STENCIL_STRAIGHT(name##__f0b) { BODYF(0, 1) }  \
	JIT_STENCIL_STRAIGHT(name##__f1b) { BODYF(1, 1) }


/* OP_LT/OP_LE: 'op_order' of lvm.c ('FF': float x float first).  The
   likely case addresses the slots as base+disp32 (JIT_vRA); the others
   recompute them (JIT_SLOWSLOT), so no slot address is kept in a
   register on the straight path. */
#define SRA	s2v(JIT_SLOWSLOT(RA))
#define SRB	s2v(JIT_SLOWSLOT(RB))
#define CMP_ORDER_(opi,opf,full,K,B,FF) {  \
	int cond;  \
	if (FF && jit_likely(ttisfloat(JIT_vRA) && ttisfloat(JIT_vRB)))  \
	  cond = opf(fltvalue(JIT_vRA), fltvalue(JIT_vRB));  \
	else if (!FF && jit_likely(ttisinteger(JIT_vRA) &&  \
	                           ttisinteger(JIT_vRB)))  \
	  cond = opi(ivalue(JIT_vRA), ivalue(JIT_vRB));  \
	else if (FF && ttisinteger(SRA) && ttisinteger(SRB))  \
	  cond = opi(ivalue(SRA), ivalue(SRB));  \
	else if (!FF && ttisfloat(SRA) && ttisfloat(SRB))  \
	  cond = opf(fltvalue(SRA), fltvalue(SRB));  \
	else  /* mixed numbers (LTnum/LEnum), strings, metamethods */  \
	  CMP_PROTECT(cond, full(L, SRA, SRB), K);  \
	CMP_JUMP(cond, K, B); }
#define CMP_ORDER(opi,opf,full,K,B)	CMP_ORDER_(opi,opf,full,K,B,0)
#define CMP_ORDERF(opi,opf,full,K,B)	CMP_ORDER_(opi,opf,full,K,B,1)

#define l_lti(a,b)	((a) < (b))
#define l_lei(a,b)	((a) <= (b))
#define l_gti(a,b)	((a) > (b))
#define l_gei(a,b)	((a) >= (b))

#define BODY_LT(K,B)	CMP_ORDER(l_lti, luai_numlt, luaV_lessthan, K, B)
#define BODY_LE(K,B)	CMP_ORDER(l_lei, luai_numle, luaV_lessequal, K, B)
#define BODY_LTF(K,B)	CMP_ORDERF(l_lti, luai_numlt, luaV_lessthan, K, B)
#define BODY_LEF(K,B)	CMP_ORDERF(l_lei, luai_numle, luaV_lessequal, K, B)
CMP_DEFINE(LT, BODY_LT)
CMP_DEFINE(LE, BODY_LE)
CMP_DEFINE_IF(LT, BODY_LT, BODY_LTF)
CMP_DEFINE_IF(LE, BODY_LE, BODY_LEF)


/* OP_LTI/LEI/GTI/GEI: 'op_orderI' of lvm.c ('FF': float first, e.g.
   for an integral float constant, 'x <= 4.0') */
#define CMP_ORDERI_(opi,opf,inv,tm,K,B,FF) {  \
	lua_Integer im = JIT_S32(SB);  \
	int cond;  \
	if (FF && jit_likely(ttisfloat(JIT_vRA)))  \
	  cond = opf(fltvalue(JIT_vRA), cast_num(im));  \
	else if (!FF && jit_likely(ttisinteger(JIT_vRA)))  \
	  cond = opi(ivalue(JIT_vRA), im);  \
	else if (FF && ttisinteger(SRA))  \
	  cond = opi(ivalue(SRA), im);  \
	else if (!FF && ttisfloat(SRA))  \
	  cond = opf(fltvalue(SRA), cast_num(im));  \
	else  \
	  CMP_PROTECT(cond, luaT_callorderiTM(L, SRA, (int)im, inv,  \
	              (int)JIT_U32(C), tm), K);  \
	CMP_JUMP(cond, K, B); }
#define CMP_ORDERI(opi,opf,inv,tm,K,B)  CMP_ORDERI_(opi,opf,inv,tm,K,B,0)

#define BODY_LTI(K,B)	CMP_ORDERI(l_lti, luai_numlt, 0, TM_LT, K, B)
#define BODY_LEI(K,B)	CMP_ORDERI(l_lei, luai_numle, 0, TM_LE, K, B)
#define BODY_GTI(K,B)	CMP_ORDERI(l_gti, luai_numgt, 1, TM_LT, K, B)
#define BODY_GEI(K,B)	CMP_ORDERI(l_gei, luai_numge, 1, TM_LE, K, B)
#define BODY_LTIF(K,B)	CMP_ORDERI_(l_lti, luai_numlt, 0, TM_LT, K, B, 1)
#define BODY_LEIF(K,B)	CMP_ORDERI_(l_lei, luai_numle, 0, TM_LE, K, B, 1)
#define BODY_GTIF(K,B)	CMP_ORDERI_(l_gti, luai_numgt, 1, TM_LT, K, B, 1)
#define BODY_GEIF(K,B)	CMP_ORDERI_(l_gei, luai_numge, 1, TM_LE, K, B, 1)
CMP_DEFINE(LTI, BODY_LTI)
CMP_DEFINE(LEI, BODY_LEI)
CMP_DEFINE(GTI, BODY_GTI)
CMP_DEFINE(GEI, BODY_GEI)
CMP_DEFINE_IF(LTI, BODY_LTI, BODY_LTIF)
CMP_DEFINE_IF(LEI, BODY_LEI, BODY_LEIF)
CMP_DEFINE_IF(GTI, BODY_GTI, BODY_GTIF)
CMP_DEFINE_IF(GEI, BODY_GEI, BODY_GEIF)


/* OP_EQ: luaV_equalobj, Protect-ed as in lvm.c except for the inline
   int/int and float/float cases */
#define BODY_EQ_(K,B,FF) {  \
	int cond;  \
	if (FF && jit_likely(ttisfloat(JIT_vRA) && ttisfloat(JIT_vRB)))  \
	  cond = luai_numeq(fltvalue(JIT_vRA), fltvalue(JIT_vRB));  \
	else if (!FF && jit_likely(ttisinteger(JIT_vRA) &&  \
	                           ttisinteger(JIT_vRB)))  \
	  cond = (ivalue(JIT_vRA) == ivalue(JIT_vRB));  \
	else if (FF && ttisinteger(SRA) && ttisinteger(SRB))  \
	  cond = (ivalue(SRA) == ivalue(SRB));  \
	else if (!FF && ttisfloat(SRA) && ttisfloat(SRB))  \
	  cond = luai_numeq(fltvalue(SRA), fltvalue(SRB));  \
	else  \
	  CMP_PROTECT(cond, luaV_equalobj(L, SRA, SRB), K);  \
	CMP_JUMP(cond, K, B); }
#define BODY_EQ(K,B)	BODY_EQ_(K,B,0)
#define BODY_EQF(K,B)	BODY_EQ_(K,B,1)
CMP_DEFINE(EQ, BODY_EQ)
CMP_DEFINE_IF(EQ, BODY_EQ, BODY_EQF)


/* OP_EQI: integer immediate */
#define CMP_EQINT_(kv,K,B,FF) {  \
	lua_Integer im = (kv);  \
	int cond;  \
	if (FF && jit_likely(ttisfloat(JIT_vRA)))  \
	  cond = luai_numeq(fltvalue(JIT_vRA), cast_num(im));  \
	else if (!FF && jit_likely(ttisinteger(JIT_vRA)))  \
	  cond = (ivalue(JIT_vRA) == im);  \
	else if (FF && ttisinteger(SRA))  \
	  cond = (ivalue(SRA) == im);  \
	else if (!FF && ttisfloat(SRA))  \
	  cond = luai_numeq(fltvalue(SRA), cast_num(im));  \
	else  \
	  cond = 0;  /* other types cannot be equal to a number */  \
	CMP_JUMP(cond, K, B); }
#define CMP_EQINT(kv,K,B)	CMP_EQINT_(kv,K,B,0)

#define BODY_EQI(K,B)	CMP_EQINT(JIT_S32(SB), K, B)
#define BODY_EQIF(K,B)	CMP_EQINT_(JIT_S32(SB), K, B, 1)
CMP_DEFINE(EQI, BODY_EQI)
CMP_DEFINE_IF(EQI, BODY_EQI, BODY_EQIF)


/*
** OP_EQK: luaV_rawequalobj(R[A], K[B]) (constants are basic types, no
** '__eq').  For an integer constant fitting 32 bits this is EQI's test
** (an int32 converts exactly to a float).
*/
#define BODY_EQKi(K,B)	CMP_EQINT(JIT_S32(KB_I), K, B)
CMP_DEFINE(EQK_i, BODY_EQKi)

/* short-string constant: short strings are interned; a long string can
   still be equal (external strings), so it takes the full test */
#define BODY_EQKs(K,B) {  \
	TValue *ra = JIT_vRA;  \
	int cond;  \
	if (jit_likely(rawtt(ra) == ctb(LUA_VSHRSTR)))  \
	  cond = (tsvalue(ra) == tsvalue(JIT_KB));  \
	else if (ttisstring(ra))  \
	  cond = luaV_equalobj(NULL, ra, JIT_DADDR(KB));  \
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

/* any other constant */
#define BODY_EQKg(K,B) {  \
	int cond = luaV_equalobj(NULL, JIT_vRA, JIT_DADDR(KB));  \
	CMP_JUMP(cond, K, B); }
CMP_DEFINE(EQK_g, BODY_EQKg)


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
