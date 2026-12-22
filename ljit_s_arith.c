/*
** $Id: ljit_s_arith.c $
** Copy-and-patch JIT: ARITH family stencils
** See Copyright Notice in lua.h
**
** Owns: ADD, SUB, MUL, MOD, POW, DIV, IDIV, BAND, BOR, BXOR, SHL,
** SHR; ADDI, SHLI, SHRI; ADDK, SUBK, MULK, MODK, POWK, DIVK, IDIVK, BANDK,
** BORK, BXORK; MMBIN, MMBINI, MMBINK (out of line,
** savedpc = PC1 of the MMBIN); UNM, BNOT.  Emitter rule for the binary
** ops followed by MMBIN*: CONT = SKIP = pc+2 (fast path), TARGET = pc+1
** (the out-of-line MMBIN* stencil, slow path).
** Every opcode without a stencil here compiles to the per-pc exit stub.
** Helpers live in ljit_r_arith.c; the family has no variants (no
** selector).  See the family author guide at the top of ljit_stencil.h.
**
** Semantics follow the op_arith* / op_bitwise* macros of lvm.c exactly:
** int+int -> integer op; otherwise both 'tonumberns' -> float op;
** otherwise the MMBIN* at pc+1 (TARGET).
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
  if (jit_unlikely(l_castS2U(n) + 1u <= 1u) && !JIT_MUTATED("t1.arith.idivzero")) {  /* -1 or 0 */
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
  if (jit_unlikely(l_castS2U(n) + 1u <= 1u) && !JIT_MUTATED("t1.arith.modzero")) {  /* -1 or 0 */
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
  if (jit_likely((ttisinteger(v1) && ttisinteger(v2)) ||  \
                 JIT_MUTATED("t1.arith.inttype"))) {  \
    lua_Integer i1_ = ivalue(v1); lua_Integer i2_ = ivalue(v2);  \
    setivalue(JIT_vRA, iop(i1_, i2_));  \
    JIT_NEXT();  \
  }  \
  if (jit_likely((ttisfloat(v1) && ttisfloat(v2)) ||  \
                 JIT_MUTATED("t1.arith.flttype"))) {  /* float path */  \
    setfltvalue(JIT_vRA, fop(fltvalue(v1), fltvalue(v2)));  \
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

#define ARITH_RR(OP,iop,fop)  \
JIT_STENCIL(OP) { ARITH_AUX(JIT_vRB, JIT_vRC, iop, fop) }

#define ARITHF_RR(OP,fop)  \
JIT_STENCIL(OP) { ARITHF_AUX(JIT_vRB, JIT_vRC, fop) }

#define ARITH_K(OP,iop,fop)  \
JIT_STENCIL(OP) { ARITH_AUX(JIT_vRB, JIT_KC, iop, fop) }

#define ARITHF_K(OP,fop)  \
JIT_STENCIL(OP) { ARITHF_AUX(JIT_vRB, JIT_KC, fop) }


ARITH_RR(ADD, ji_add, jf_add)
ARITH_RR(SUB, ji_sub, jf_sub)
ARITH_RR(MUL, ji_mul, jf_mul)
#if !defined(JIT_T2MODE)
ARITH_RR(MOD, ji_mod, jf_mod)
ARITH_RR(IDIV, ji_idiv, jf_idiv)
ARITHF_RR(POW, jf_pow)
#endif
ARITHF_RR(DIV, jf_div)

ARITH_K(ADDK, ji_add, jf_add)
ARITH_K(SUBK, ji_sub, jf_sub)
ARITH_K(MULK, ji_mul, jf_mul)
#if !defined(JIT_T2MODE)
ARITH_K(MODK, ji_mod, jf_mod)
ARITH_K(IDIVK, ji_idiv, jf_idiv)
ARITHF_K(POWK, jf_pow)
ARITHF_K(DIVK, jf_div)
#endif


/* op_arithI: R[B] + sC */
JIT_STENCIL(ADDI) {
  TValue *v1 = JIT_vRB;
  lua_Integer imm = (lua_Integer)JIT_S32(SC);
  if (jit_likely(ttisinteger(v1))) {
    setivalue(JIT_vRA, ji_add(ivalue(v1), imm));
    JIT_NEXT();
  }
  if (ttisfloat(v1)) {
    setfltvalue(JIT_vRA, jf_add(fltvalue(v1), cast_num(imm)));
    JIT_NEXT();
  }
  JIT_GOTO(TARGET);
}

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
#if defined(JIT_T2MODE)
#define TOINT(v,i)	(jit_likely(ttisinteger(v)) ? ((i) = ivalue(v), 1) : 0)
#else
#define TOINT(v,i)  \
  (jit_likely(ttisinteger(v)) ? ((i) = ivalue(v), 1) :  \
   (ttisfloat(v) && jit_flt2int(fltvalue(v), &(i))))
#endif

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


#if !defined(JIT_T2MODE)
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


#endif
/*
** {======================================================
** Unary
** =======================================================
*/

#if defined(JIT_T2MODE)
#define AR_TM1(tm)	JIT_GOTO(X0);
#else
#define AR_TM1(tm)  \
  JIT_SAVESTATE();  \
  luaT_trybinTM(L, rb, rb, JIT_RA, tm);  \
  MM_DONE();
#endif

JIT_STENCIL(UNM) {
  TValue *rb = JIT_vRB;
  lua_Number nb;
  if (jit_likely(ttisinteger(rb) || JIT_MUTATED("t1.unm.inttype"))) {
    lua_Integer ib = ivalue(rb);
    setivalue(JIT_vRA, intop(-, 0, ib));
    JIT_NEXT();
  }
  if (tonumberns(rb, nb)) {
    setfltvalue(JIT_vRA, luai_numunm(L, nb));
    JIT_NEXT();
  }
  AR_TM1(TM_UNM)
}

JIT_STENCIL(BNOT) {
  TValue *rb = JIT_vRB;
  lua_Integer ib;
  if (TOINT(rb, ib)) {
    setivalue(JIT_vRA, intop(^, ~l_castS2U(0), ib));
    JIT_NEXT();
  }
  AR_TM1(TM_BNOT)
}

/* }====================================================== */


/*
** {======================================================
** Result forwarding (see JIT_FWDI in ljit_stencil.h; switch
** -DJIT_ABL_NOFWD).  Producers '<OP>__fw': the int and float fast paths
** store R[A] and continue through FWDI/FWDF with the raw result.
** Consumers '<OP>__fw<t><pos>': t = i (the forwarded operand is known to
** be an integer equal to 'fv') or f (a float), pos = b, c or bc (which
** operand slots the producer's R[A] is).  The slot holds that same value
** (the producer stored it, nothing ran in between), so every path that
** is not the fast one falls back to the generic code reading the slots.
** =======================================================
*/
#if !defined(JIT_ABL_NOFWD)

#define FW_AUX(v1,v2,iop,fop) {  \
  if (jit_likely((ttisinteger(v1) && ttisinteger(v2)) ||  \
                 JIT_MUTATED("t1.fwd.pint"))) {  \
    lua_Integer r_ = iop(ivalue(v1), ivalue(v2));  \
    setivalue(JIT_vRA, r_);  \
    JIT_FWDI(r_);  \
  }  \
  if (jit_likely((ttisfloat(v1) && ttisfloat(v2)) ||  \
                 JIT_MUTATED("t1.fwd.pflt"))) {  \
    lua_Number r_ = fop(fltvalue(v1), fltvalue(v2));  \
    setfltvalue(JIT_vRA, r_);  \
    JIT_FWDF(r_);  \
  }  \
  ARITH_AUX(v1, v2, iop, fop) }

#define FWF_AUX(v1,v2,fop) {  \
  if (jit_likely((ttisfloat(v1) && ttisfloat(v2)) ||  \
                 JIT_MUTATED("t1.fwd.pfltf"))) {  \
    lua_Number r_ = fop(fltvalue(v1), fltvalue(v2));  \
    setfltvalue(JIT_vRA, r_);  \
    JIT_FWDF(r_);  \
  }  \
  ARITHF_AUX(v1, v2, fop) }

JIT_STENCIL(ADD__fw) FW_AUX(JIT_vRB, JIT_vRC, ji_add, jf_add)
JIT_STENCIL(SUB__fw) FW_AUX(JIT_vRB, JIT_vRC, ji_sub, jf_sub)
JIT_STENCIL(MUL__fw) FW_AUX(JIT_vRB, JIT_vRC, ji_mul, jf_mul)
JIT_STENCIL(DIV__fw) FWF_AUX(JIT_vRB, JIT_vRC, jf_div)
JIT_STENCIL(ADDK__fw) FW_AUX(JIT_vRB, JIT_KC, ji_add, jf_add)
JIT_STENCIL(SUBK__fw) FW_AUX(JIT_vRB, JIT_KC, ji_sub, jf_sub)
JIT_STENCIL(MULK__fw) FW_AUX(JIT_vRB, JIT_KC, ji_mul, jf_mul)
JIT_STENCIL(DIVK__fw) FWF_AUX(JIT_vRB, JIT_KC, jf_div)

JIT_STENCIL(ADDI__fw) {
  TValue *v1 = JIT_vRB;
  lua_Integer imm = (lua_Integer)JIT_S32(SC);
  if (jit_likely(ttisinteger(v1) || JIT_MUTATED("t1.fwd.pinti"))) {
    lua_Integer r = ji_add(ivalue(v1), imm);
    setivalue(JIT_vRA, r);
    JIT_FWDI(r);
  }
  if (ttisfloat(v1) || JIT_MUTATED("t1.fwd.pflti")) {
    lua_Number r = jf_add(fltvalue(v1), cast_num(imm));
    setfltvalue(JIT_vRA, r);
    JIT_FWDF(r);
  }
  JIT_GOTO(TARGET);
}

/* consumers: forwarded operand x other operand 'o' (a slot or K[C]) */
#define FWC_I(name,o,expi,expf,generic)  \
JIT_STENCIL_FI(name) {  \
  TValue *o_ = (o);  \
  if (jit_likely(ttisinteger(o_) || JIT_MUTATED("t1.fwd.oint"))) {  \
    lua_Integer x = ivalue(o_); (void)x;  \
    expi; JIT_NEXT(); }  \
  if (ttisfloat(o_) || JIT_MUTATED("t1.fwd.oflt")) {  \
    lua_Number x = fltvalue(o_); (void)x;  \
    lua_Number fvn = cast_num(fv); (void)fvn; expf; JIT_NEXT(); }  \
  generic }

#define FWC_F(name,o,expi,expf,generic)  \
JIT_STENCIL_FF(name) {  \
  TValue *o_ = (o);  \
  if (jit_likely(ttisfloat(o_) || JIT_MUTATED("t1.fwd.fflt"))) {  \
    lua_Number x = fltvalue(o_); expf; JIT_NEXT(); }  \
  if (ttisinteger(o_) || JIT_MUTATED("t1.fwd.fint")) {  \
    lua_Number x = cast_num(ivalue(o_));  \
    expf; JIT_NEXT(); }  \
  generic }

/* integer-capable binary ops: R[B] op R[C], R[B] op K[C] */
#define FW_CONS(OP,iop,fop)  \
  FWC_I(OP##__fwib, JIT_vRC, setivalue(JIT_vRA, iop(fv, x)),  \
        setfltvalue(JIT_vRA, fop(fvn, x)),  \
        ARITH_AUX(JIT_vRB, JIT_vRC, iop, fop))  \
  FWC_I(OP##__fwic, JIT_vRB, setivalue(JIT_vRA, iop(x, fv)),  \
        setfltvalue(JIT_vRA, fop(x, fvn)),  \
        ARITH_AUX(JIT_vRB, JIT_vRC, iop, fop))  \
  FWC_F(OP##__fwfb, JIT_vRC, (void)0, setfltvalue(JIT_vRA, fop(fv, x)),  \
        ARITH_AUX(JIT_vRB, JIT_vRC, iop, fop))  \
  FWC_F(OP##__fwfc, JIT_vRB, (void)0, setfltvalue(JIT_vRA, fop(x, fv)),  \
        ARITH_AUX(JIT_vRB, JIT_vRC, iop, fop))  \
  JIT_STENCIL_FI(OP##__fwibc) { setivalue(JIT_vRA, iop(fv, fv)); JIT_NEXT(); }  \
  JIT_STENCIL_FF(OP##__fwfbc) { setfltvalue(JIT_vRA, fop(fv, fv)); JIT_NEXT(); }  \
  FWC_I(OP##K__fwib, JIT_KC, setivalue(JIT_vRA, iop(fv, x)),  \
        setfltvalue(JIT_vRA, fop(fvn, x)),  \
        ARITH_AUX(JIT_vRB, JIT_KC, iop, fop))  \
  FWC_F(OP##K__fwfb, JIT_KC, (void)0, setfltvalue(JIT_vRA, fop(fv, x)),  \
        ARITH_AUX(JIT_vRB, JIT_KC, iop, fop))

FW_CONS(ADD, ji_add, jf_add)
FW_CONS(SUB, ji_sub, jf_sub)
FW_CONS(MUL, ji_mul, jf_mul)

/* float-only DIV: both operands converted (tonumberns) */
#define FW_CONSF(OP,fop)  \
  FWC_I(OP##__fwib, JIT_vRC, setfltvalue(JIT_vRA, fop(cast_num(fv), cast_num(x))),  \
        setfltvalue(JIT_vRA, fop(fvn, x)), ARITHF_AUX(JIT_vRB, JIT_vRC, fop))  \
  FWC_I(OP##__fwic, JIT_vRB, setfltvalue(JIT_vRA, fop(cast_num(x), cast_num(fv))),  \
        setfltvalue(JIT_vRA, fop(x, fvn)), ARITHF_AUX(JIT_vRB, JIT_vRC, fop))  \
  FWC_F(OP##__fwfb, JIT_vRC, (void)0, setfltvalue(JIT_vRA, fop(fv, x)),  \
        ARITHF_AUX(JIT_vRB, JIT_vRC, fop))  \
  FWC_F(OP##__fwfc, JIT_vRB, (void)0, setfltvalue(JIT_vRA, fop(x, fv)),  \
        ARITHF_AUX(JIT_vRB, JIT_vRC, fop))  \
  JIT_STENCIL_FI(OP##__fwibc) { setfltvalue(JIT_vRA, fop(cast_num(fv), cast_num(fv))); JIT_NEXT(); }  \
  JIT_STENCIL_FF(OP##__fwfbc) { setfltvalue(JIT_vRA, fop(fv, fv)); JIT_NEXT(); }  \
  FWC_I(OP##K__fwib, JIT_KC, setfltvalue(JIT_vRA, fop(cast_num(fv), cast_num(x))),  \
        setfltvalue(JIT_vRA, fop(fvn, x)), ARITHF_AUX(JIT_vRB, JIT_KC, fop))  \
  FWC_F(OP##K__fwfb, JIT_KC, (void)0, setfltvalue(JIT_vRA, fop(fv, x)),  \
        ARITHF_AUX(JIT_vRB, JIT_KC, fop))

FW_CONSF(DIV, jf_div)

JIT_STENCIL_FI(ADDI__fwib) {
  setivalue(JIT_vRA, ji_add(fv, (lua_Integer)JIT_S32(SC)));
  JIT_NEXT();
}
JIT_STENCIL_FF(ADDI__fwfb) {
  setfltvalue(JIT_vRA, jf_add(fv, cast_num((lua_Integer)JIT_S32(SC))));
  JIT_NEXT();
}

#endif
/* }====================================================== */
