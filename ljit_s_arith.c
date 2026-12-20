/*
** $Id: ljit_s_arith.c $
** Copy-and-patch JIT: ARITH family stencils
** See Copyright Notice in lua.h
**
** Owns: ADD, SUB, MUL, MOD, POW, DIV, IDIV, BAND, BOR, BXOR, SHL,
** SHR; ADDI, SHLI, SHRI; ADDK, SUBK, MULK, MODK, POWK, DIVK, IDIVK, BANDK,
** BORK, BXORK (variants by K type); MMBIN, MMBINI, MMBINK (out of line,
** savedpc = PC1 of the MMBIN); UNM, BNOT.  Emitter rule for the binary
** ops followed by MMBIN*: CONT = SKIP = pc+2 (fast path), TARGET = pc+1
** (the out-of-line MMBIN* stencil, slow path).
** Every opcode without a stencil here compiles to the per-pc exit stub.
** Helpers and the selector live in ljit_r_arith.c.  See the family
** author guide at the top of ljit_stencil.h.
**
** Semantics follow the op_arith* / op_bitwise* macros of lvm.c exactly:
** int+int -> integer op; otherwise both 'tonumberns' -> float op;
** otherwise the MMBIN* at pc+1 (TARGET).  Variants:
**   <OP>K__ki  K[C] is an integer that fits in 32 bits (KC_I immediate)
**   <OP>K__kf  K[C] is a float (the result is always a float)
** and straight variants (see JIT_STENCIL_STRAIGHT) chosen by the type
** hints of the operands: <OP>__i, <OP>__f, <OP>K__kis, <OP>K__kfs,
** ADDI__i, ADDI__f; <OP>__fw tests float x float first.
*/

#define ljit_s_arith_c

#include "ljit_stencil.h"


/* helpers (ljit_r_arith.c): libm through the core's own macros */
LUAJ_HELPER lua_Number luaJ_h_numpow (lua_State *L, lua_Number a,
                                      lua_Number b);
LUAJ_HELPER lua_Number luaJ_h_numidiv (lua_State *L, lua_Number a,
                                       lua_Number b);
typedef struct JitI2 { lua_Integer v; lua_Integer ok; } JitI2;
LUAJ_HELPER JitI2 luaJ_h_flt2int (lua_Number n);


/* integer operations of lvm.c (l_addi, ...) */
#define ji_add(a,b)	intop(+, a, b)
#define ji_sub(a,b)	intop(-, a, b)
#define ji_mul(a,b)	intop(*, a, b)
#define ji_band(a,b)	intop(&, a, b)
#define ji_bor(a,b)	intop(|, a, b)
#define ji_bxor(a,b)	intop(^, a, b)
#define ji_shl(a,b)	jit_shiftl(a, b)
#define ji_shr(a,b)	jit_shiftl(a, intop(-, 0, b))  /* luaV_shiftr */

/* luaV_idiv / luaV_mod with the special cases (0 and -1) out of line
   through the core functions (they raise for 0: savestate as lvm.c) */
#define ji_idiv(a,b)	jit_idiv(L, ci, a, b)
#define ji_mod(a,b)	jit_mod(L, ci, a, b)

/* float operations (luai_num* of llimits.h) */
#define jf_add(a,b)	luai_numadd(L, a, b)
#define jf_sub(a,b)	luai_numsub(L, a, b)
#define jf_mul(a,b)	luai_nummul(L, a, b)
#define jf_div(a,b)	luai_numdiv(L, a, b)
#define jf_mod(a,b)	luaV_modf(L, a, b)
#define jf_pow(a,b)	luaJ_h_numpow(L, a, b)
#define jf_idiv(a,b)	luaJ_h_numidiv(L, a, b)


/* copy of luaV_shiftl (lvm.c) so that it inlines */
static inline __attribute__((always_inline))
lua_Integer jit_shiftl (lua_Integer x, lua_Integer y) {
  if (y < 0) {  /* shift right? */
    if (y <= -l_numbits(lua_Integer)) return 0;
    else return intop(>>, x, -y);
  }
  else {  /* shift left */
    if (y >= l_numbits(lua_Integer)) return 0;
    else return intop(<<, x, y);
  }
}


/* luaV_idiv (lvm.c) with its special cases through the real function */
static inline __attribute__((always_inline))
lua_Integer jit_idiv (lua_State *L, CallInfo *ci, lua_Integer m,
                                                  lua_Integer n) {
  if (jit_unlikely(l_castS2U(n) + 1u <= 1u)) {  /* -1 or 0 */
    JIT_SAVESTATE();  /* in case of division by 0 */
    return luaV_idiv(L, m, n);
  }
  else {
    lua_Integer q = m / n;
    if ((m ^ n) < 0 && m % n != 0)
      q -= 1;
    return q;
  }
}


/* luaV_mod (lvm.c) with its special cases through the real function */
static inline __attribute__((always_inline))
lua_Integer jit_mod (lua_State *L, CallInfo *ci, lua_Integer m,
                                                 lua_Integer n) {
  if (jit_unlikely(l_castS2U(n) + 1u <= 1u)) {  /* -1 or 0 */
    JIT_SAVESTATE();  /* in case of division by 0 */
    return luaV_mod(L, m, n);
  }
  else {
    lua_Integer r = m % n;
    if (r != 0 && (r ^ n) < 0)
      r += n;
    return r;
  }
}


/*
** {======================================================
** Binary arithmetic (op_arith / op_arithf / op_arithK / op_arithfK)
** =======================================================
*/

/* op_arith_aux: int+int -> iop; numbers -> fop; else MMBIN (TARGET) */
#define ARITH_AUX(v1,v2,iop,fop) {  \
  lua_Number n1_, n2_;  \
  if (jit_likely(ttisinteger(v1) && ttisinteger(v2))) {  \
    lua_Integer i1_ = ivalue(v1); lua_Integer i2_ = ivalue(v2);  \
    setivalue(JIT_vRA, iop(i1_, i2_));  \
    JIT_NEXT();  \
  }  \
  if (jit_likely(ttisfloat(v1) && ttisfloat(v2))) {  /* float path */  \
    setfltvalue(JIT_vRA, fop(fltvalue(v1), fltvalue(v2)));  \
    JIT_NEXT();  \
  }  \
  if (tonumberns(v1, n1_) && tonumberns(v2, n2_)) {  \
    setfltvalue(JIT_vRA, fop(n1_, n2_));  \
    JIT_NEXT();  \
  }  \
  JIT_GOTO(TARGET); }

/* ARITH_AUX with the float x float case first (same semantics: the
   cases are disjoint) */
#define ARITH_AUXF(v1,v2,iop,fop) {  \
  lua_Number n1_, n2_;  \
  if (jit_likely(ttisfloat(v1) && ttisfloat(v2))) {  \
    setfltvalue(JIT_vRA, fop(fltvalue(v1), fltvalue(v2)));  \
    JIT_NEXT();  \
  }  \
  if (ttisinteger(v1) && ttisinteger(v2)) {  \
    lua_Integer i1_ = ivalue(v1); lua_Integer i2_ = ivalue(v2);  \
    setivalue(JIT_vRA, iop(i1_, i2_));  \
    JIT_NEXT();  \
  }  \
  if (tonumberns(v1, n1_) && tonumberns(v2, n2_)) {  \
    setfltvalue(JIT_vRA, fop(n1_, n2_));  \
    JIT_NEXT();  \
  }  \
  JIT_GOTO(TARGET); }

/* op_arithf_aux: numbers -> fop; else MMBIN (TARGET) */
#define ARITHF_AUX(v1,v2,fop) {  \
  lua_Number n1_, n2_;  \
  if (jit_likely(ttisfloat(v1) && ttisfloat(v2))) {  \
    setfltvalue(JIT_vRA, fop(fltvalue(v1), fltvalue(v2)));  \
    JIT_NEXT();  \
  }  \
  if (tonumberns(v1, n1_) && tonumberns(v2, n2_)) {  \
    setfltvalue(JIT_vRA, fop(n1_, n2_));  \
    JIT_NEXT();  \
  }  \
  JIT_GOTO(TARGET); }

/* integer register op with an int32 constant (K[C] integer: KC_I) */
#define ARITH_KI(iop,fop) {  \
  TValue *v1_ = JIT_vRB;  \
  lua_Integer k_ = (lua_Integer)JIT_S32(KC_I);  \
  if (jit_likely(ttisinteger(v1_))) {  \
    setivalue(JIT_vRA, iop(ivalue(v1_), k_));  \
    JIT_NEXT();  \
  }  \
  if (ttisfloat(v1_)) {  \
    setfltvalue(JIT_vRA, fop(fltvalue(v1_), cast_num(k_)));  \
    JIT_NEXT();  \
  }  \
  JIT_GOTO(TARGET); }

/* any number op a float constant (K[C] float): always a float op */
#define ARITH_KF(fop) {  \
  TValue *v1_ = JIT_vRB;  \
  lua_Number n1_;  \
  if (jit_likely(ttisfloat(v1_))) {  \
    setfltvalue(JIT_vRA, fop(fltvalue(v1_), fltvalue(JIT_KC)));  \
    JIT_NEXT();  \
  }  \
  if (tonumberns(v1_, n1_)) {  \
    setfltvalue(JIT_vRA, fop(n1_, fltvalue(JIT_KC)));  \
    JIT_NEXT();  \
  }  \
  JIT_GOTO(TARGET); }

/* default (types unknown) and variants for hinted types: __i both
   operands likely integers (straight), __f both likely floats
   (straight), __fw one likely a float (float first, the mixed case
   stays warm) */
#define ARITH_RR(OP,iop,fop)  \
JIT_STENCIL(OP) { ARITH_AUX(JIT_vRB, JIT_vRC, iop, fop) }  \
JIT_STENCIL_STRAIGHT(OP##__i) { ARITH_AUX(JIT_vRB, JIT_vRC, iop, fop) }  \
JIT_STENCIL_STRAIGHT(OP##__f) { ARITH_AUXF(JIT_vRB, JIT_vRC, iop, fop) }  \
JIT_STENCIL(OP##__fw) { ARITH_AUXF(JIT_vRB, JIT_vRC, iop, fop) }

#define ARITHF_RR(OP,fop)  \
JIT_STENCIL(OP) { ARITHF_AUX(JIT_vRB, JIT_vRC, fop) }

/* __ki/__kf by the type of K[C]; the straight __kis/__kfs when R[B] is
   likely an integer/a float too */
#define ARITH_K(OP,iop,fop)  \
JIT_STENCIL(OP) { ARITH_AUX(JIT_vRB, JIT_KC, iop, fop) }  \
JIT_STENCIL(OP##__ki) ARITH_KI(iop, fop)  \
JIT_STENCIL_STRAIGHT(OP##__kis) ARITH_KI(iop, fop)  \
JIT_STENCIL(OP##__kf) ARITH_KF(fop)  \
JIT_STENCIL_STRAIGHT(OP##__kfs) ARITH_KF(fop)

#define ARITHF_K(OP,fop)  \
JIT_STENCIL(OP) { ARITHF_AUX(JIT_vRB, JIT_KC, fop) }  \
JIT_STENCIL(OP##__kf) ARITH_KF(fop)  \
JIT_STENCIL_STRAIGHT(OP##__kfs) ARITH_KF(fop)


ARITH_RR(ADD, ji_add, jf_add)
ARITH_RR(SUB, ji_sub, jf_sub)
ARITH_RR(MUL, ji_mul, jf_mul)
ARITH_RR(MOD, ji_mod, jf_mod)
ARITH_RR(IDIV, ji_idiv, jf_idiv)
ARITHF_RR(POW, jf_pow)
ARITHF_RR(DIV, jf_div)

ARITH_K(ADDK, ji_add, jf_add)
ARITH_K(SUBK, ji_sub, jf_sub)
ARITH_K(MULK, ji_mul, jf_mul)
ARITH_K(MODK, ji_mod, jf_mod)
ARITH_K(IDIVK, ji_idiv, jf_idiv)
ARITHF_K(POWK, jf_pow)
ARITHF_K(DIVK, jf_div)


/* op_arithI: R[B] + sC; __i/__f straight variants for hinted R[B] */
#define ADDI_INT(v1,imm,lk)  \
  if (lk(ttisinteger(v1))) {  \
    setivalue(JIT_vRA, ji_add(ivalue(v1), imm));  \
    JIT_NEXT();  \
  }
#define ADDI_FLT(v1,imm,lk)  \
  if (lk(ttisfloat(v1))) {  \
    setfltvalue(JIT_vRA, jf_add(fltvalue(v1), cast_num(imm)));  \
    JIT_NEXT();  \
  }
#define BODY_ADDI(first,second) {  \
  TValue *v1 = JIT_vRB;  \
  lua_Integer imm = (lua_Integer)JIT_S32(SC);  \
  first(v1, imm, jit_likely)  \
  second(v1, imm, )  \
  JIT_GOTO(TARGET); }

JIT_STENCIL(ADDI) BODY_ADDI(ADDI_INT, ADDI_FLT)
JIT_STENCIL_STRAIGHT(ADDI__i) BODY_ADDI(ADDI_INT, ADDI_FLT)
JIT_STENCIL_STRAIGHT(ADDI__f) BODY_ADDI(ADDI_FLT, ADDI_INT)

/* }====================================================== */


/*
** {======================================================
** Bitwise (op_bitwise / op_bitwiseK, SHLI, SHRI)
** =======================================================
*/

/* float -> integer conversion of 'tointegerns' (returned in rax:rdx, so
   that no local has its address taken across the tail call) */
static inline __attribute__((always_inline))
int jit_flt2int (lua_Number n, lua_Integer *i) {
  JitI2 r = luaJ_h_flt2int(n);
  *i = r.v;
  return r.ok;
}

/* 'tointegerns': integers inline, floats through the core */
#define TOINT(v,i)  \
  (jit_likely(ttisinteger(v)) ? ((i) = ivalue(v), 1) :  \
   (ttisfloat(v) && jit_flt2int(fltvalue(v), &(i))))

#define BITWISE_RR(OP,op)  \
JIT_STENCIL(OP) {  \
  TValue *v1 = JIT_vRB;  \
  TValue *v2 = JIT_vRC;  \
  lua_Integer i1, i2;  \
  if (jit_likely(ttisinteger(v1) && ttisinteger(v2))) {  \
    setivalue(JIT_vRA, op(ivalue(v1), ivalue(v2)));  \
    JIT_NEXT();  \
  }  \
  if (TOINT(v1, i1) && TOINT(v2, i2)) {  \
    setivalue(JIT_vRA, op(i1, i2));  \
    JIT_NEXT();  \
  }  \
  JIT_GOTO(TARGET);  \
}

/* K[C] is always an integer here (lvm.c reads ivalue(v2) directly) */
#define BITWISE_K(OP,op)  \
JIT_STENCIL(OP) {  \
  TValue *v1 = JIT_vRB;  \
  lua_Integer i1;  \
  if (TOINT(v1, i1)) {  \
    setivalue(JIT_vRA, op(i1, ivalue(JIT_KC)));  \
    JIT_NEXT();  \
  }  \
  JIT_GOTO(TARGET);  \
}  \
JIT_STENCIL(OP##__ki) {  \
  TValue *v1 = JIT_vRB;  \
  lua_Integer i1;  \
  if (TOINT(v1, i1)) {  \
    setivalue(JIT_vRA, op(i1, (lua_Integer)JIT_S32(KC_I)));  \
    JIT_NEXT();  \
  }  \
  JIT_GOTO(TARGET);  \
}

BITWISE_RR(BAND, ji_band)
BITWISE_RR(BOR, ji_bor)
BITWISE_RR(BXOR, ji_bxor)
BITWISE_RR(SHL, ji_shl)
BITWISE_RR(SHR, ji_shr)

BITWISE_K(BANDK, ji_band)
BITWISE_K(BORK, ji_bor)
BITWISE_K(BXORK, ji_bxor)


/* sC << R[B] */
JIT_STENCIL(SHLI) {
  TValue *rb = JIT_vRB;
  lua_Integer ib;
  if (TOINT(rb, ib)) {
    setivalue(JIT_vRA, jit_shiftl((lua_Integer)JIT_S32(SC), ib));
    JIT_NEXT();
  }
  JIT_GOTO(TARGET);
}

/* R[B] >> sC */
JIT_STENCIL(SHRI) {
  TValue *rb = JIT_vRB;
  lua_Integer ib;
  if (TOINT(rb, ib)) {
    setivalue(JIT_vRA, jit_shiftl(ib, -(lua_Integer)JIT_S32(SC)));
    JIT_NEXT();
  }
  JIT_GOTO(TARGET);
}

/* }====================================================== */


/*
** {======================================================
** Metamethod fallbacks (out of line, slow path of the op at pc-1)
** =======================================================
*/

/* destination of the arithmetic instruction just before this MMBIN* */
#define MM_RESULT()  \
  (base + GETARG_A(((const Instruction *)JIT_U64(PC0))[-1]))

/* after a metamethod: Protect's updatetrap (I4, I5) */
#define MM_DONE()  { JIT_RELOADBASE(); JIT_POLL(X1); JIT_NEXT(); }

JIT_STENCIL(MMBIN) {
  StkId result = MM_RESULT();
  JIT_SAVESTATE();
  luaT_trybinTM(L, JIT_vRA, JIT_vRB, result, (TMS)JIT_U32(C));
  MM_DONE();
}

JIT_STENCIL(MMBINI) {
  StkId result = MM_RESULT();
  JIT_SAVESTATE();
  luaT_trybiniTM(L, JIT_vRA, (lua_Integer)JIT_S32(SB), (int)JIT_U32(K),
                 result, (TMS)JIT_U32(C));
  MM_DONE();
}

JIT_STENCIL(MMBINK) {
  StkId result = MM_RESULT();
  TValue *imm = &clLvalue(s2v(ci->func.p))->p->k[JIT_U32(B)];
  JIT_SAVESTATE();
  luaT_trybinassocTM(L, JIT_vRA, imm, (int)JIT_U32(K), result,
                     (TMS)JIT_U32(C));
  MM_DONE();
}

/* }====================================================== */


/*
** {======================================================
** Unary
** =======================================================
*/

JIT_STENCIL(UNM) {
  TValue *rb = JIT_vRB;
  lua_Number nb;
  if (jit_likely(ttisinteger(rb))) {
    lua_Integer ib = ivalue(rb);
    setivalue(JIT_vRA, intop(-, 0, ib));
    JIT_NEXT();
  }
  if (tonumberns(rb, nb)) {
    setfltvalue(JIT_vRA, luai_numunm(L, nb));
    JIT_NEXT();
  }
  JIT_SAVESTATE();
  luaT_trybinTM(L, rb, rb, JIT_RA, TM_UNM);
  MM_DONE();
}

JIT_STENCIL(BNOT) {
  TValue *rb = JIT_vRB;
  lua_Integer ib;
  if (TOINT(rb, ib)) {
    setivalue(JIT_vRA, intop(^, ~l_castS2U(0), ib));
    JIT_NEXT();
  }
  JIT_SAVESTATE();
  luaT_trybinTM(L, rb, rb, JIT_RA, TM_BNOT);
  MM_DONE();
}

/* }====================================================== */
