/*
** $Id: ljit_s_t2.c $
** Copy-and-patch JIT: tier-2 stencils (operations on registers, calls and
** guards of regions)
** See Copyright Notice in lua.h
**
** Tier-2 stencils pass the registers I0..I7 and F0..F7 along the chain
** (ljit_t2regs.h).  The emitter allocates all but the scratch registers: F7,
** live only within one instruction, and I5, the same, but that calls of C
** functions destroy it (t2_fcall, tm_LEN).  L and base stay in their
** registers, and tr_ci puts 'ci' back into its own, so that tier-1 code can
** follow (the extra registers are then dead); a tier-1 stencil can jump to a
** region entry (which loads the registers).
**
** Names (the region compiler, ljit_r_tr.c, builds them with 'stidx'):
**   t2_fop_<op>_<d>_<a>_<s|k|m>  Fd = Fa op Fs   op: add sub mul div
**   t2_iop_<op>_<d>_<s|k>  Id = Id op Is   op: add sub mul band bor bxor shl
**     shr mod idiv (t2_idivchk_<s>: X0 for divisors 0, -1); t2_iop_<op>_5_m:
**     I5 op= slot RA
**   t2_ishl, t2_ishr, t2_isar _<d>  Id << A, Id >> A (sar: with the sign)
**   t2_idivk, t2_imodk _<d>  Id // k, Id % k
**   t2_iop_fdiv_<d>_<s|m>, t2_ifdivk_<d>, t2_ifdivp_<d>  math.floor(Id / s): by a
**     register or slot, the constant k, 2^A (X0 when the result is no integer)
**   t2_fmov, t2_imov _<d>_<s|k>, t2_fneg, t2_ineg _<d>, t2_fcvt_<d>_<i>
**   t2_ftoi_5_7  I5 = F7, which has an integer value (else X0)
**   t2_ffloor, t2_fceil _<d>_7  Id = the integer below or above F7
**   t2_fmin, t2_fmax _7_<s|m>, t2_imin, t2_imax _<d>_<s|m>
**   t2_fcvtx_7_<i>  t2_fcvt_7_<i>, X0 when it may not be exact
**   t2_fcmp_<c>_<a>_<b>, t2_icmp_<c>_<a>_<b>  a, b: register, k, or m (slot
**     RA); c: lt le eq (TARGET when true), nlt nle neq (when false)
**   t2_fcmpi_<c>_7_<i|m>  F7 with an integer, X0 as t2_fcvtx
**   t2_ld<t>_<d>  guard the tag of slot RA and load (X0 fails); t2_lm<t>_<d>
**     load unchecked; t2_st<t>_<d> store; t2_smi_5 only the value, the tag
**     being there; t2_sts_<i|m> store the sum of an integer (m: slot RB) and
**     KO; t2_chk<t> only guard.  <t>: f, i, or t: a table, its pointer in an
**     integer register (type TAB of ljit_r_tr.c), while the slot may be out
**     of date
**   tm_* (ljit_s_tm.c): tier 1's stencils and table accesses, registers kept
**   tr_*: calls and guards of regions
** Tier-1 ABI: t2_probe (back-edges and prologues that enter regions).
*/

#define ljit_s_t2_c

#include "ljit_stencil.h"
#include "ljit_t2.h"
#include "ljit_hash.h"
#include "ljit_t2regs.h"


#define T2_STENCIL(name)	JIT_PN uintptr_t jit_st_t2_##name (T2_PARAMS)

/* 8-byte constant of the region's pool */
#define T2_KF	(*(const lua_Number *)&JIT_DATA(KC))
/* a number of slot v as such: values that regions keep in memory have no tag */
#define T2_MF(v)	(val_(v).n)
#define T2_MI(v)	(val_(v).i)
#define T2_KI	(*(const lua_Integer *)&JIT_DATA(KC))

#if !defined(JIT_F2IGO)
#define JIT_F2IGO(n,v,l)  \
	{ if (jit_unlikely(!(v >= (lua_Number)LUA_MININTEGER &&  \
	                     v < -(lua_Number)LUA_MININTEGER))) goto l;  \
	  n = (lua_Integer)(v); }
#define JIT_I2DT(i)	cast_num(i)
#endif
#if defined(JIT_F2I)
#define T2_F2I(n,v,l)	((n) = JIT_F2I(v))
#else
#define T2_F2I(n,v,l)	JIT_F2IGO(n, v, l)
#endif



/*
** {======================================================
** Float operations
** =======================================================
*/

#define FX_add(a,b)	luai_numadd(L, a, b)
#define FX_sub(a,b)	luai_numsub(L, a, b)
#define FX_mul(a,b)	luai_nummul(L, a, b)
#define FX_div(a,b)	luai_numdiv(L, a, b)

/* F(d) = F(a) op F(b), a constant, or (m) a slot */
#define FOP(op,d,a,b,B)  \
T2_STENCIL(fop_##op##_##d##_##a##_##b) { F(d) = FX_##op(F(a), B); T2_NEXT(); }
#define FOP_R(op,d,a,b)	FOP(op, d, a, b, F(b))
#define FOP_A(op,d,a)  \
  T2_FS(FOP_R, op, d, a) FOP_R(op, d, a, 7) FOP(op, d, a, k, T2_KF)  \
  FOP(op, d, a, m, T2_MF(JIT_vRA))
#define FOP_D(op,d)	T2_FE(FOP_A, op, d) FOP_A(op, d, 7)

T2_FD(FOP_D, add) FOP_D(add, 7)
T2_FD(FOP_D, sub) FOP_D(sub, 7)
T2_FD(FOP_D, mul) FOP_D(mul, 7)
T2_FD(FOP_D, div) FOP_D(div, 7)
#if defined(__FP_FAST_FMA)  /* (and 'floor' is an instruction) */
#define FX_idiv(a,b)	__builtin_floor(luai_numdiv(L, a, b))
FOP_A(idiv, 7, 7)
#endif
#define FMOV_DS(x,d,s)  \
T2_STENCIL(fmov_##d##_##s) { F(d) = F(s); T2_NEXT(); }
#define FMOV_S7(x,d)	FMOV_DS(x, d, 7)
#define FMOV_D(x,d)  T2_FS(FMOV_DS, x, d)  \
T2_STENCIL(fmov_##d##_k) { F(d) = T2_KF; T2_NEXT(); }

T2_FD(FMOV_D, x)
FMOV_D(x, 7)
T2_FD(FMOV_S7, x)

#define FCVT_DI(x,d,i)  \
T2_STENCIL(fcvt_##d##_##i) { F(d) = cast_num(I(i)); T2_NEXT(); }
#define FCVT_D(x,d)	T2_IS(FCVT_DI, x, d)

T2_FD(FCVT_D, x)
FCVT_D(x, 7)

/* an integer to compare with a float: X0 when it may not be exact as a float
   (more than 53 bits: two points, for the largest and the smallest) */
#define T2_FITSF(i)  \
  (((lua_Unsigned)1 << 53) + l_castS2U(i) <= ((lua_Unsigned)2 << 53) ||  \
   ((i) > 0 ? JIT_MUTATED("t2.cmp.fitmax") : JIT_MUTATED("t2.cmp.fitmin")))
#define FCVTX_I(x,i)  \
T2_STENCIL(fcvtx_7_##i) {  \
  if (jit_unlikely(!T2_FITSF(I(i)))) T2_GOTO(X0);  \
  F(7) = cast_num(I(i)); T2_NEXT(); }
T2_ID(FCVTX_I, x)

/* -x, and the builtins math.sqrt and math.abs of a float, in place */
#define FBI_D(x,d)  \
T2_STENCIL(fneg_##d) { F(d) = luai_numunm(L, F(d)); T2_NEXT(); }  \
T2_STENCIL(fsqrt_##d) { F(d) = __builtin_sqrt(F(d)); T2_NEXT(); }  \
T2_STENCIL(fabs_##d) { F(d) = __builtin_fabs(F(d)); T2_NEXT(); }
T2_FD(FBI_D, x)
FBI_D(x, 7)

/* }====================================================== */


/*
** {======================================================
** Integer operations (wrap around, as lvm.c)
** =======================================================
*/

#define IX_add(a,b)	intop(+, a, b)
#define IX_sub(a,b)	intop(-, a, b)
#define IX_mul(a,b)	intop(*, a, b)
#define IX_band(a,b)	intop(&, a, b)
#define IX_bor(a,b)	intop(|, a, b)
#define IX_bxor(a,b)	intop(^, a, b)

#define IX_shl(a,b)	jit_shiftl(a, b)
#define IX_shr(a,b)	jit_shiftl(a, intop(-, 0, b))  /* luaV_shiftr */

#define IOP_DS(op,d,s)  \
T2_STENCIL(iop_##op##_##d##_##s) { I(d) = IX_##op(I(d), I(s)); T2_NEXT(); }
#define IOP_R(op,d)	T2_IS(IOP_DS, op, d)
#define IOP_D(op,d)  IOP_R(op, d)  \
T2_STENCIL(iop_##op##_##d##_k) { I(d) = IX_##op(I(d), T2_KI); T2_NEXT(); }

T2_ID(IOP_D, add)
/* Id = Is + an int32 */
#define IADDK_DS(d,s)  \
T2_STENCIL(iop_add_##d##_##s##_k) { I(d) = JIT_PLUSS32(I(s), SC); T2_NEXT(); }
#define IADDK_D(x,d)	T2_IS(IADDK_DS, d)
T2_ID(IADDK_D, x)
T2_ID(IOP_D, sub)
T2_ID(IOP_D, mul)
T2_ID(IOP_D, band)
T2_ID(IOP_D, bor)
T2_ID(IOP_D, bxor)
T2_ID(IOP_R, shl)
T2_ID(IOP_R, shr)

#define IMOV_DS(x,d,s)  \
T2_STENCIL(imov_##d##_##s) { I(d) = I(s); T2_NEXT(); }
#define IMOV_D(x,d)  T2_IS(IMOV_DS, x, d)  \
T2_STENCIL(imov_##d##_k) { I(d) = T2_KI; T2_NEXT(); }  \
T2_STENCIL(ineg_##d) { I(d) = intop(-, 0, I(d)); T2_NEXT(); }

T2_ID(IMOV_D, x)


#define IX_mod(a,b)	jit_mod(a, b)
#define IX_idiv(a,b)	jit_idiv(a, b)

/* (the divisor was checked by t2_idivchk or is a constant) */
T2_ID(IOP_D, mod)
T2_ID(IOP_D, idiv)

/* by a constant greater than 0 ('idivk' in ljit_r_tr.c): a power of 2, or the
   multiplier, shift and divisor at KC.  A negative n is floored through its
   complement: floor(n / c) == ~floor(~n / c) */
static inline __attribute__((always_inline))
lua_Unsigned t2_idivk (lua_Integer i, const lua_Unsigned *k) {
  lua_Unsigned neg = (lua_Unsigned)(i >> 63);
  lua_Unsigned n = (lua_Unsigned)i ^ neg;
  return ((lua_Unsigned)(((unsigned __int128)n * k[0]) >> 64) >> (k[1] & 63)) ^ neg;
}
#define T2_KP	((const lua_Unsigned *)(const void *)&JIT_DATA(KC))
/* (shifts by the constant A, 0 to 63) */
#define ISHK(d,nm,o,T)  \
T2_STENCIL(i##nm##_##d) {  \
  I(d) = (lua_Integer)JIT_SHIFTK(nm, o, (T)I(d), A); T2_NEXT(); }
#define IDIVK_D(x,d)  \
ISHK(d, shl, <<, lua_Unsigned) ISHK(d, shr, >>, lua_Unsigned)  \
ISHK(d, sar, >>, lua_Integer)  \
T2_STENCIL(idivk_##d) {  \
  I(d) = l_castU2S(t2_idivk(I(d), T2_KP)); T2_NEXT(); }  \
T2_STENCIL(imodk_##d) {  \
  const lua_Unsigned *k = T2_KP;  \
  I(d) = l_castU2S(l_castS2U(I(d)) - t2_idivk(I(d), k) * k[2]); T2_NEXT(); }
T2_ID(IDIVK_D, x)

/* Id = Id op slot RA: the source is slot-homed (its payload, typed: no tag check) */
#define IOPM(op,d)  \
T2_STENCIL(iop_##op##_##d##_m) {  \
  I(d) = IX_##op(I(d), T2_MI(JIT_vRA)); T2_NEXT(); }
T2_ID(IOPM, add) T2_ID(IOPM, sub) T2_ID(IOPM, mul) T2_ID(IOPM, band) T2_ID(IOPM, bor)
T2_ID(IOPM, bxor) IOPM(shl, 5) IOPM(shr, 5) T2_ID(IOPM, mod) T2_ID(IOPM, idiv)
/* slot RA, an integer without a tag, += an int32 */
T2_STENCIL(iincm) {
  Value *v = &val_(JIT_vRA);
  v->i = JIT_PLUSS32(v->i, SC); T2_NEXT(); }

/* Id = math.fmod(Id, Ib) of integers, for such a divisor */
#define IREM(d,b)  \
T2_STENCIL(irem_##d##_##b) { I(d) = I(d) % I(b); T2_NEXT(); }
#define IREMS(x,d)	T2_IS(IREM, d)
T2_ID(IREMS, x)
/* divisor 0 or -1: deopt (the generic code raises or special-cases) */
#define IDIVCHK_S(x,s)  \
T2_STENCIL(isk_##s) {  \
  T2_X0IF(I(s) != T2_KI, "t2.isk")  \
  T2_NEXT(); }  \
T2_STENCIL(idivchk_##s) {  \
  T2_X0IF(l_castS2U(I(s)) + 1u <= 1u, "t2.idiv.zero")  \
  T2_NEXT(); }

T2_ID(IDIVCHK_S, x)

/* builtins (lmathlib.c): Id = math.floor(F7), math.ceil(F7) (X0 when the
   result is no integer: out of range or NaN, as 'lua_numbertointeger');
   Id = math.abs(Id); Fd = math.sqrt(Fd), math.abs(Fd); math.min and max:
   see below */
#define FROUND(nm,x,d,off,step)  \
T2_STENCIL(f##nm##_##d##_7) {  \
  lua_Integer n_;  \
  JIT_F2IGO(n_, F(7), out);  /* truncation */  \
  /* on the wrong side; a branch, so that the usual case does not wait for  \
     the conversion back */  \
  if (jit_unlikely(JIT_I2DT(n_) off F(7))) { __asm__("" : "+r"(n_)); n_ step; }  \
  I(d) = n_; T2_NEXT();  \
 out:  \
  if (JIT_MUTATED("t2.bi." #nm "range")) { I(d) = 0; T2_NEXT(); }  \
  T2_GOTO(X0); }
#define FROUND_D(x,d)	FROUND(floor, x, d, >, --) FROUND(ceil, x, d, <, ++)
T2_ID(FROUND_D, x)

/* math.floor(x / y) of two integers.  The integer quotient is the same as the
   floor of the rounded one when 0 < y and -2^53 <= x < 2^53.  For y <= 2^53 both
   are exact as floats, and if x/y is below an integer q it is so by 1/y or more,
   while half a unit in the last place below q is q * 2^-54 at most, and
   y * q <= x + y - 1 < 2^54 (q > 0; for q < 0, |q| * 2^-53, and y * |q| < |x|);
   so no quotient is rounded to an integer above it.  For y > 2^53, which is at
   least 2^53 as a float, both are 0 (x >= 0) or -1.  Else, with floats */
#define FDIV_BITS	((lua_Unsigned)1 << 53)
#define FDIVX(x)  \
  jit_likely(l_castS2U(x) + FDIV_BITS < 2 * FDIV_BITS || JIT_MUTATED("t2.fdiv.x"))
#define FDIVY(y)  \
  jit_likely((y) > 0 || JIT_MUTATED("t2.fdiv.y"))
#define FDIV(nm,d,y,test,quick)  \
T2_STENCIL(nm) {  \
  lua_Integer x_ = I(d), y_ = (y), n_;  \
  if (test) { quick; }  \
  else {  \
    register lua_Number q_ __asm__("xmm8") = JIT_I2DT(x_);  \
    q_ /= cast_num(y_);  \
    JIT_F2IGO(n_, q_, out);  \
    if (cast_num(n_) > q_) n_--;  \
  }  \
  I(d) = n_; T2_NEXT();  \
 out: ;  \
  T2_GOTO(X0); }
#define FDIV_QUICK  \
  if (JIT_FITS32(x_, y_))  \
    n_ = (lua_Integer)((uint32_t)x_ / (uint32_t)y_);  \
  else if (jit_likely(x_ >= 0) || JIT_MUTATED("t2.fdiv.neg")) n_ = x_ / y_;  \
  else n_ = ~(~x_ / y_);  /* (the remainder comes later than the quotient) */
#define FDIV_DS(x,d,s)  \
FDIV(iop_fdiv_##d##_##s, d, I(s), FDIVX(x_) && FDIVY(y_), FDIV_QUICK)
#define FDIV_D(x,d)  T2_IS(FDIV_DS, x, d)  \
FDIV(ifdivk_##d, d, l_castU2S(T2_KP[2]), FDIVX(x_),  \
     n_ = l_castU2S(t2_idivk(x_, T2_KP)))  \
FDIV(ifdivp_##d, d, (lua_Integer)1 << (JIT_U32(A) & 63), FDIVX(x_),  \
     n_ = JIT_SHIFTK(sar, >>, x_, A))
T2_ID(FDIV_D, x)
FDIV(iop_fdiv_5_m, 5, T2_MI(JIT_vRA), FDIVX(x_) && FDIVY(y_), FDIV_QUICK)

/* I5 = F7 as an integer (X0 when it is none) */
#define FTOI(x,d)  \
T2_STENCIL(ftoi_##d##_7) {  \
  lua_Integer n_;  \
  T2_F2I(n_, F(7), out);  /* (what is out of range differs below) */  \
  if (jit_unlikely(JIT_I2DT(n_) != F(7)) && !JIT_MUTATED("t2.ftoi.frac")) goto out;  \
  I(d) = n_; T2_NEXT();  \
 out: ;  \
  T2_GOTO(X0);  \
}
T2_ID(FTOI, x)

/* F7 or Id = the least or greatest of it and 's' (a register, or slot RA):
   as C writes it, for NaNs and the zeros, with 'lua_compare' (OP_LT) of 's'
   and what is there (max: the other way) */
#define SETMIN(a,b)	a = (b) < (a) ? (b) : (a)
#define SETMAX(a,b)	a = (a) < (b) ? (b) : (a)
#define FMINMAX_S(x,s)  \
T2_STENCIL(fmin_7_##s) { SETMIN(F(7), F(s)); T2_NEXT(); }  \
T2_STENCIL(fmax_7_##s) { SETMAX(F(7), F(s)); T2_NEXT(); }
T2_FD(FMINMAX_S, x)
T2_STENCIL(fmin_7_m) { SETMIN(F(7), T2_MF(JIT_vRA)); T2_NEXT(); }
T2_STENCIL(fmax_7_m) { SETMAX(F(7), T2_MF(JIT_vRA)); T2_NEXT(); }
T2_STENCIL(fmin_7_k) { SETMIN(F(7), T2_KF); T2_NEXT(); }
T2_STENCIL(fmax_7_k) { SETMAX(F(7), T2_KF); T2_NEXT(); }
/* I5 = the bit in which the tags of an integer and of a float differ, if F7 is less than
   's'; else 0 */
#define TLESS(s,x)  \
T2_STENCIL(tless_5_7_##s) { I(5) = (lua_Integer)(F(7) < (x)) << 4; T2_NEXT(); }
#define TLESS_S(x,s)	TLESS(s, F(s))
T2_FD(TLESS_S, x) TLESS(m, T2_MF(JIT_vRA)) TLESS(k, T2_KF)
#define IMINMAX_DS(d,s)  \
T2_STENCIL(imin_##d##_##s) { SETMIN(I(d), I(s)); T2_NEXT(); }  \
T2_STENCIL(imax_##d##_##s) { SETMAX(I(d), I(s)); T2_NEXT(); }
#define IMINMAX_D(x,d)  T2_IS(IMINMAX_DS, d)  \
T2_STENCIL(imin_##d##_m) { SETMIN(I(d), T2_MI(JIT_vRA)); T2_NEXT(); }  \
T2_STENCIL(imax_##d##_m) { SETMAX(I(d), T2_MI(JIT_vRA)); T2_NEXT(); }
T2_ID(IMINMAX_D, x)

#define IABS_D(x,d)  \
T2_STENCIL(iabs_##d) {  \
  if (I(d) < 0) I(d) = (lua_Integer)(0u - (lua_Unsigned)I(d));  \
  T2_NEXT(); }
T2_ID(IABS_D, x)

/* }====================================================== */


/*
** {======================================================
** Compare and branch: TARGET when the condition holds (lt le eq) or
** when it does not (nlt nle neq); CONT otherwise
** =======================================================
*/

#define CX_lt(a,b)	((a) < (b))
#define CX_le(a,b)	((a) <= (b))
#define CX_eq(a,b)	((a) == (b))
#define CX_nlt(a,b)	(!((a) < (b)))
#define CX_nle(a,b)	(!((a) <= (b)))
#define CX_neq(a,b)	(!((a) == (b)))

/* (not T2_NEXT: after 'a == b' GCC would pass one register in both places) */
#define CMP_BODY(c,x,y)  \
  { if (CX_##c(x, y)) T2_GOTO(TARGET); T2_GOTO(CONT); }

#define FCMP_AB(c,a,b)	T2_STENCIL(fcmp_##c##_##a##_##b) CMP_BODY(c, F(a), F(b))
#define FCMP_K(c,a)  \
  T2_STENCIL(fcmp_##c##_##a##_k) CMP_BODY(c, F(a), T2_KF)
/* (floats: the first operand in the scratch register, so that there are
   not 7 times as many; the copy costs nothing measurable) */
#define FCMP(c)  T2_FS(FCMP_AB, c, 7) FCMP_K(c, 7)  \
  T2_STENCIL(fcmp_##c##_7_m) CMP_BODY(c, F(7), T2_MF(JIT_vRA))
FCMP(lt) FCMP(le) FCMP(eq) FCMP(nlt) FCMP(nle) FCMP(neq)

/* the float F7 with an integer (X0: see t2_fcvtx) */
#define FCMPI_BODY(c,i)  {  \
  lua_Integer i_ = (i);  \
  if (jit_unlikely(!T2_FITSF(i_))) T2_GOTO(X0);  \
  CMP_BODY(c, F(7), JIT_I2DT(i_)) }
#define FCMPI_B(c,b)	T2_STENCIL(fcmpi_##c##_7_##b) FCMPI_BODY(c, I(b))
#define FCMPI(c)  T2_IS(FCMPI_B, c)  \
  T2_STENCIL(fcmpi_##c##_7_m) FCMPI_BODY(c, T2_MI(JIT_vRA))
FCMPI(lt) FCMPI(le) FCMPI(eq) FCMPI(nlt) FCMPI(nle) FCMPI(neq)

#define ICMP_AB(c,a,b)	T2_STENCIL(icmp_##c##_##a##_##b) CMP_BODY(c, I(a), I(b))
#define ICMP_K(c,a)  \
  T2_STENCIL(icmp_##c##_##a##_k) CMP_BODY(c, I(a), T2_KI)
#define ICMP_A(c,a)  T2_IS(ICMP_AB, c, a) ICMP_K(c, a)  \
  T2_STENCIL(icmp_##c##_k_##a) CMP_BODY(c, T2_KI, I(a))

#define CMPS(c)	T2_ID(ICMP_A, c)

CMPS(lt) CMPS(le) CMPS(eq) CMPS(nlt) CMPS(nle) CMPS(neq)

/* compares with an integer slot (the first operand is in the scratch I5) */
#define ICMPM(c)  \
  T2_STENCIL(icmp_##c##_5_m) CMP_BODY(c, I(5), T2_MI(JIT_vRA))
ICMPM(lt) ICMPM(le) ICMPM(eq) ICMPM(nlt) ICMPM(nle) ICMPM(neq)

/* OP_MOVE of a slot kept in memory */
T2_STENCIL(movemem) { setobjs2s(L, JIT_RA, JIT_RB); T2_NEXT(); }
/* movemem_<type>: of a known type */
#define MOVEMEM(t,tag)  \
T2_STENCIL(movemem_##t) {  \
  TValue *v_ = JIT_vRA; v_->value_ = JIT_vRB->value_; settt_(v_, tag); T2_NEXT(); }
MOVEMEM(i, LUA_VNUMINT) MOVEMEM(f, LUA_VNUMFLT) MOVEMEM(t, ctb(LUA_VTABLE))

/* }====================================================== */


/*
** {======================================================
** Entry guards/loads, write-back, control
** =======================================================
*/

/* load slot RA of a type, with or without a check of its tag; store it */
#define SLOT_D(t,R,d,fld,tag)  \
T2_STENCIL(ld##t##_##d) {  \
  TValue *v_ = JIT_vRA;  \
  if (jit_unlikely(rawtt(v_) != (tag)) && !JIT_MUTATED("t2.entry." #t "tag"))  \
    T2_GOTO(X0);  \
  R(d) = v_->value_.fld; T2_NEXT(); }  \
T2_STENCIL(lm##t##_##d) { R(d) = JIT_vRA->value_.fld; T2_NEXT(); }  \
T2_STENCIL(st##t##_##d) {  \
  TValue *v_ = JIT_vRA;  \
  v_->value_.fld = R(d); settt_(v_, tag); T2_NEXT(); }
#define SLOTF_D(x,d)	SLOT_D(f, F, d, n, LUA_VNUMFLT)
#define SLOTI_D(x,d)  \
  SLOT_D(i, I, d, i, LUA_VNUMINT) SLOT_D(t, I, d, i, ctb(LUA_VTABLE))
T2_FD(SLOTF_D, x) SLOTF_D(x, 7)
T2_ID(SLOTI_D, x)
/* only the value: the tag of the slot is not that of an object, see 'vbare' in ljit_r_val.h */
#define SLOTV_F(x,d)	T2_STENCIL(smf_##d) { JIT_vRA->value_.n = F(d); T2_NEXT(); }
#define SLOTV_I(x,d)	T2_STENCIL(smi_##d) { JIT_vRA->value_.i = I(d); T2_NEXT(); }
T2_FD(SLOTV_F, x) SLOTV_F(x, 7)
T2_ID(SLOTV_I, x)
#define STSUM(x,d,i)  \
T2_STENCIL(sts_##d) {  \
  lua_Integer i_ = JIT_KEYPLUS(i); TValue *v_ = JIT_vRA;  \
  setivalue(v_, i_); T2_NEXT(); }
#define STSUM_D(x,d)	STSUM(x, d, I(d))
T2_IR(STSUM_D, x) STSUM(x, m, T2_MI(JIT_vRB))

/* only check the type of a slot */
#define CHK(t,tag)  \
T2_STENCIL(chk##t) {  \
  T2_X0IF(rawtt(JIT_vRA) != (tag), "t2.entry.chk")  \
  T2_NEXT(); }
CHK(f, LUA_VNUMFLT) CHK(i, LUA_VNUMINT) CHK(t, ctb(LUA_VTABLE))

/* a slot that has an integer or a float, as a float operand */
T2_STENCIL(ldn_7) {
  TValue *v_ = JIT_vRA;
  if (jit_likely(ttisfloat(v_))) { F(7) = fltvalue(v_); T2_NEXT(); }
  T2_X0IF(!ttisinteger(v_), "t2.ldn.tag")
  F(7) = cast_num(ivalue(v_)); T2_NEXT();
}
/* a slot that has an integer or a float: the one goes on, in the scratch register
   or register 7, the other one to TARGET */
T2_STENCIL(num_5) {
  TValue *v_ = JIT_vRA;
  if (ttisinteger(v_)) { I(5) = ivalue(v_); T2_NEXT(); }
  T2_X0IF(!ttisfloat(v_), "t2.way.ask")
  T2_GOTO(TARGET);
}
T2_STENCIL(num_7) {
  TValue *v_ = JIT_vRA;
  if (jit_likely(ttisfloat(v_))) { F(7) = fltvalue(v_); T2_NEXT(); }
  T2_X0IF(!ttisinteger(v_), "t2.way.ask")
  T2_GOTO(TARGET);
}

/* back-edge trap poll (I5): with hooks, leave through X0 (write-back,
   then the interpreter at the loop head) */
T2_STENCIL(poll) {
  T2_X0IF(T2_HOOKED, "t2.jmp.poll")
  T2_NEXT();
}
/* with the jump back in one branch; the exit is what follows */
T2_STENCIL(pollj) {
  if (!T2_HOOKED || JIT_MUTATED("t2.jmp.poll")) T2_GOTO(TARGET);
  T2_NEXT();
}

T2_STENCIL(jmp) { T2_GOTO(TARGET); }

/* count an entry (the address of a uint32_t counter in PC1) */
T2_STENCIL(count) {
  (*(uint32_t *)JIT_U64(PC1))++;
  T2_NEXT();
}


/* integer FORLOOP: count in Ic, control variable in Ix, step in slot RB
   (never written in the loop); TARGET = loop body, X0 = trap exit.  The
   usual way is one taken branch: step first, and take the step back when
   the count was 0 (the loop is over: both as before) */
#define FORLOOP_CX(x,c,i)  \
T2_STENCIL(forloop_##c##_##i) {  \
  JIT_ADDTO(I(i), T2_MI(JIT_vRB));  \
  if (jit_unlikely(T2_HOOKED) && !JIT_MUTATED("t2.for.poll")) goto trap;  \
 count:  \
  JIT_DECJNZ(I(c), loop);  \
  I(i) = intop(-, I(i), T2_MI(JIT_vRB));  \
  I(c) = 0;  \
  T2_NEXT();  \
 loop: ;  \
  T2_GOTO(TARGET);  \
 trap:  \
  __asm__ volatile ("");  /* (or GCC merges the two tests) */  \
  if (I(c) == 0) goto count;  \
  I(c) = l_castU2S(l_castS2U(I(c)) - 1u);  \
  T2_GOTO(X0); }
/* (those with one register for both are never used) */
#define FORLOOP_C(x,c)	T2_IS(FORLOOP_CX, x, c)
T2_IR(FORLOOP_C, x)

/* the same with the count in its slot RA, and the index in Ix or (m) in its
   slot, the one after the step */
#define FORLOOPM(nm,X)  \
T2_STENCIL(forloopm_##nm) {  \
  lua_Unsigned n_;  \
  if (jit_unlikely(__builtin_sub_overflow(l_castS2U(T2_MI(JIT_vRA)),  \
                                          (lua_Unsigned)1, &n_))) T2_NEXT();  \
  JIT_vRA->value_.i = l_castU2S(n_);  \
  X = intop(+, X, T2_MI(JIT_vRB));  \
  T2_X0IF(T2_HOOKED, "t2.form.poll")  \
  T2_GOTO(TARGET); }
#define FORLOOPM_D(x,d)	FORLOOPM(d, I(d))
T2_IR(FORLOOPM_D, x)
FORLOOPM(m, s2v(JIT_RB + 1)->value_.i)

/* }====================================================== */


/*
** {======================================================
** Upvalues of inlined callees, builtins and calls (any name, not 't2_*')
** =======================================================
*/

#undef T2_STENCIL
#define T2_STENCIL(name)	JIT_PN uintptr_t jit_st_##name (T2_PARAMS)

/*
** Upvalue alias guards (X0).  Lua's nesting does not bound where an open
** upvalue points: lua_upvaluejoin can re-target one at any local of any
** live frame, the running one included, whose slots a region keeps in
** registers.  T2_INFRAME: 'v' is one of the FSIZE bytes of slots that the
** region has at 'base' (a closed upvalue, or one into another thread's stack,
** is never there).
**   tr_upok: an upvalue of the running closure does not point there;
**   tr_upokc: nor does one of the inlined callee, the closure in slot RB.
*/
#define T2_INFRAME(v)  \
	((uintptr_t)(v) - (uintptr_t)s2v(base) -  \
	 (JIT_MUTATED("t2.upv.base") ? 1 : 0) < JIT_U32(FSIZE))
T2_STENCIL(tr_upok) {
  T2_X0IF(T2_INFRAME(JIT_UPVAL()->v.p), "t2.upv.ok")
  T2_NEXT(); }
T2_STENCIL(tr_upself) {  /* that upvalue is the running closure */
  const TValue *v = JIT_UPVAL()->v.p;
  T2_X0IF(!ttisLclosure(v) || gcvalue(v) != gcvalue(s2v(base - 1)), "t2.self.fn")
  T2_NEXT(); }
T2_STENCIL(tr_movup) { setobj(L, JIT_vRA, JIT_UPVAL()->v.p); T2_NEXT(); }

/* upvalue B of the inlined callee, the Lua closure in slot RB */
#define T2_UPVCL	(*(UpVal **)JIT_PLUS(clLvalue(JIT_vRB), UVB))
#define T2_UPVC	(T2_UPVCL->v.p)
T2_STENCIL(tr_upokc) {
  T2_X0IF(T2_INFRAME(T2_UPVC), "t2.upv.cframe")
  T2_NEXT(); }
T2_STENCIL(t2_upm_c) {
  TValue *v_ = T2_UPVC;
  setobj2s(L, JIT_RA, v_); T2_NEXT(); }
#define UPC_D(t,R,d,fld,tag)  \
T2_STENCIL(t2_up##t##_c_##d) {  \
  TValue *v_ = T2_UPVC;  \
  T2_X0IF(rawtt(v_) != (tag), "t2.upval.tag")  \
  R(d) = v_->value_.fld; T2_NEXT(); }
#define UPFC_D(x,d)	UPC_D(f, F, d, n, LUA_VNUMFLT)
#define UPIC_D(x,d)	UPC_D(i, I, d, i, LUA_VNUMINT)
#define UPTC_D(x,d)	UPC_D(t, I, d, i, ctb(LUA_VTABLE))

T2_ID(UPIC_D, x)
T2_ID(UPTC_D, x)
T2_FD(UPFC_D, x)

/* that upvalue := slot RA (when it needs a barrier tier 1 stores), or Id, Fd */
T2_STENCIL(t2_setupm) {
  UpVal *uv = T2_UPVCL;
  TValue *v = uv->v.p, *ra = JIT_vRA;
  if (iscollectable(ra) && isblack(uv) && iswhite(gcvalue(ra)) &&
      !JIT_MUTATED("t2.upv.cbarrier")) T2_GOTO(X0);
  setobj(L, v, ra); T2_NEXT(); }
#define SUPC_D(t,R,d,fld,tag)  \
T2_STENCIL(t2_setup##t##_##d) {  \
  TValue *v = T2_UPVC;  \
  v->value_.fld = R(d); settt_(v, tag); T2_NEXT(); }
#define SUPFC_D(x,d)	SUPC_D(f, F, d, n, LUA_VNUMFLT)
#define SUPIC_D(x,d)	SUPC_D(i, I, d, i, LUA_VNUMINT)

T2_ID(SUPIC_D, x)
T2_FD(SUPFC_D, x)

/* the integer in slot RA is the constant KC, or X0 */
T2_STENCIL(t2_step) {
  T2_X0IF(T2_MI(JIT_vRA) != T2_KI, "t2.carry.step")
  T2_NEXT(); }

/*
** Builtins.  t2_chkfn: the light C function in slot RA is the one at PC0
** (t2_chkfnu: in the upvalue; t2_ufn_c: in upvalue B of the closure in slot RB).
** t2_room_<d> holds when the real call, by a callee inlined 'd' - 1 deep, would
** neither allocate a CallInfo ('next_ci') nor grow the stack
** ('checkstackGCp'): stack_last - base > A bytes (its top + LUA_MINSTACK).
** Both exit through X0.
** t2_fcall<n>_<k>: F7 = the C function at PC0 of F7 (and F6, with n 2), a
** pure function of floats.  F0 to F<k-1> and the integers are preserved: the
** region compiler chooses 'k', so that only registers in use are saved.
*/
#define T2_ISFN(v,f)	(ttislcf(v) && (uintptr_t)fvalue(v) == (uintptr_t)(f))
T2_STENCIL(t2_chkfn) {
  T2_X0IF(!T2_ISFN(JIT_vRA, JIT_U64(PC0)), "t2.bi.fn")
  T2_NEXT(); }
T2_STENCIL(t2_chkfnu) {
  const TValue *v = JIT_UPVAL()->v.p;
  T2_X0IF(!T2_ISFN(v, JIT_U64(PC0)), "t2.bi.fnu")
  T2_NEXT(); }
T2_STENCIL(t2_ufn_c) {
  const TValue *v = T2_UPVC;
  T2_X0IF(!T2_ISFN(v, JIT_U64(PC0)), "t2.bi.fnc")
  T2_NEXT(); }
typedef lua_Number (*T2Fn1) (lua_Number);
typedef lua_Number (*T2Fn2) (lua_Number, lua_Number);
#define FCALLK(name,k,pre,call)  \
T2_STENCIL(name##_##k) {  \
  pre  \
  T2_KEEP(F(7) = call)  \
  FDEADS(k)  \
  T2_NEXT(); }
/* t2_fcallm_<k>: the same for '%'.  Let r = a - q*b, exactly, with an integer q.
   If 0 <= r < b, q is floor(a / b) also where a / b was rounded; if a < 0, r is
   rounded once, as in 'luai_nummod'.  (The function returns -0 for a multiple
   of b when a is negative or -0.)  t2_fcallp: KC is 1 / b */
#if defined(__FP_FAST_FMA)  /* (and 'floor' is an instruction) */
#define T2_FMOD(a,b,quot)  \
  lua_Number r_ = __builtin_fma(-__builtin_floor(quot), b, a);  \
  if (jit_likely(((r_ < (b) || JIT_MUTATED("t2.fmod.below")) && (r_ > 0 ||  \
        (r_ == 0 && (!__builtin_signbit(a) || JIT_MUTATED("t2.fmod.zero"))))) ||  \
      JIT_MUTATED("t2.fmod.up"))) {  \
    a = r_; T2_NEXT(); }
#define T2_MODP(a,b,d)  \
  r_ = __builtin_fma(-__builtin_floor((a) * T2_KF), b, a);  \
  if (jit_likely(r_ > 0 || (r_ == 0 && (!__builtin_signbit(a) ||  \
                                        JIT_MUTATED("t2.fmodp.zero"))))) {  \
    d = r_; T2_NEXT(); }
/* math.fmod: only of a positive a */
#define T2_CMOD(a,b)  \
  lua_Number r_ = __builtin_fma(-__builtin_floor(a / b), b, a);  \
  if (jit_likely((a > 0 && r_ >= 0 && r_ < b) || JIT_MUTATED("t2.val.fmod"))) {  \
    a = r_; T2_NEXT(); }
#else
#define T2_FMOD(a,b,quot)	/* empty */
#define T2_CMOD(a,b)	/* empty */
#define T2_MODP(a,b,d)	/* empty */
#endif
#define FCALLM(name,k,quot)  \
  FCALLK(name, k, T2_FMOD(F(7), F(6), quot), ((T2Fn2)JIT_U64(PC0))(F(7), F(6)))
#define FCALL(x,k)  \
  FCALLM(t2_fcallm, k, F(7) / F(6))  \
  FCALLM(t2_fcallp, k, F(7) * T2_KF)  \
  FCALLK(t2_fcall1, k, , ((T2Fn1)JIT_U64(PC0))(F(7)))  \
  FCALLK(t2_fcall2, k, , ((T2Fn2)JIT_U64(PC0))(F(7), F(6)))
T2_FD(FCALL, x)
FCALLK(t2_fcall1, 7, , ((T2Fn1)JIT_U64(PC0))(F(7)))
/* t2_vcall2_5_<k>, t2_vcallm_5_<k>: as t2_fcall2 and m (and
   t2_vcallf_5_<k>: math.fmod), but the
   second argument is in I5, as bits, so that no float register has to be free;
   t2_vbits_5_<s> puts it there */
#define VARG2  \
  lua_Integer b_ = I(5); lua_Number y; __builtin_memcpy(&y, &b_, sizeof(y));
#define VCALL(x,k)  \
  FCALLK(t2_vcall2_5, k, VARG2, ((T2Fn2)JIT_U64(PC0))(F(7), y))  \
  FCALLK(t2_vcallm_5, k, VARG2 T2_FMOD(F(7), y, F(7) / y),  \
         ((T2Fn2)JIT_U64(PC0))(F(7), y))  \
  FCALLK(t2_vcallf_5, k, VARG2 T2_CMOD(F(7), y),  \
         ((T2Fn2)JIT_U64(PC0))(F(7), y))  \
T2_STENCIL(t2_vbits_5_##k) {  \
  lua_Integer b_; __builtin_memcpy(&b_, &F(k), sizeof(b_)); I(5) = b_; T2_NEXT(); }
T2_FD(VCALL, x) VCALL(x, 7)
/* t2_fmodp_<d>_<a>: '%' by a power of 2 from 1 on, whose bits are PC0 and 1 / it KC:
   the quotient is exact or nearly 0, so that r > 0 is all there is to ask */
#define FMODP(a,d)  \
T2_STENCIL(t2_fmodp_##d##_##a) {  \
  uint64_t b_ = JIT_U64(PC0); lua_Number y, r_ = 0;  \
  __builtin_memcpy(&y, &b_, sizeof(y));  \
  T2_MODP(F(a), y, F(d))  \
  T2_KEEP(r_ = luaJ_h_nummod(F(a), y))  \
  F(d) = r_;  \
  T2_NEXT(); }
#define FMODPD(x,a)	T2_FD(FMODP, a) FMODP(a, 7)
T2_FS(FMODPD, x) FMODPD(x, 7)
/* OP_CLOSE of slot RA with nothing to close */
T2_STENCIL(tr_noclose) {
  StkId ra = JIT_RA;
  T2_X0IF(L->tbclist.p >= ra, "t2.close.tbc")
  T2_X0IF(jit_likely(L->openupval != NULL) && uplevel(L->openupval) >= ra, "t2.close.upval")
  T2_NEXT(); }
/* math.min and math.max of an integer and a float, in the slots after RA: the
   one it is to RA, and to the slot after them, as the C function pushes it.
   Compared as floats: rounding keeps the order, but may make them equal */
#define T2_MIXNUM(n,v)  \
  if (ttisfloat(v)) n = fltvalue(v);  \
  else if (ttisinteger(v) || JIT_MUTATED("t2.mix.num")) n = cast_num(ivalue(v));  \
  else T2_GOTO(X0);
/* 'a' < 'b', both of which are 'n' as floats */
static inline __attribute__((always_inline))
int t2_lttie (const TValue *a, const TValue *b, lua_Number n) {
  int ia = ttisinteger(a), ib = ttisinteger(b);
  if (JIT_MUTATED("t2.mix.tie")) return 0;
  if ((!ia && !ib) || (n == 0x1p63 && !(ia && ib))) return ia && !ib;
  return (ia ? ivalue(a) : (lua_Integer)n) < (ib ? ivalue(b) : (lua_Integer)n);
}
/* (the slot after the operands gets the result too) */
#define T2_MIXMM(name,a,b,x,y)  \
T2_STENCIL(name) {  \
  StkId ra = JIT_RA, p, e = JIT_RB;  \
  const TValue *v = s2v(ra + 1), *w;  \
  lua_Number nv, nw;  \
  T2_MIXNUM(nv, v)  \
  for (p = ra + 2; p < e; p++) {  \
    w = s2v(p);  \
    T2_MIXNUM(nw, w)  \
    if (luai_numlt(x, y) || (jit_unlikely(nv == nw) && t2_lttie(a, b, nv)))  \
      { v = w; nv = nw; }  \
  }  \
  setobj(L, s2v(ra), v);  \
  setobj(L, s2v(e), v);  \
  T2_NEXT(); }
T2_MIXMM(tr_mixmin, w, v, nw, nv)
T2_MIXMM(tr_mixmax, v, w, nv, nw)
/* the top after an open call: the slot after its only result */
T2_STENCIL(tr_settop) { L->top.p = JIT_RA; T2_NEXT(); }
/* no code: the instruction gives slot RA the function PC0, for which the
   template A is.  (For the self-check: maybe nobody stores it) */
T2_STENCIL(tr_isknown) { T2_NEXT(); }
/* R[A] := the C function PC0 */
T2_STENCIL(tr_setfn) {
  TValue *v = JIT_vRA;
  v->value_.f = (lua_CFunction)JIT_U64(PC0); settt_(v, LUA_VLCF);
  T2_NEXT(); }
/* R[A] := the number with the bits PC0 */
T2_STENCIL(tr_seti) { setivalue(JIT_vRA, l_castU2S(JIT_U64(PC0))); T2_NEXT(); }
T2_STENCIL(tr_setf) {
  settt_(JIT_vRA, LUA_VNUMFLT); val_(JIT_vRA).i = l_castU2S(JIT_U64(PC0));
  T2_NEXT(); }
/* slot RA is not false (assert) */
T2_STENCIL(tr_true) {
  T2_X0IF(l_isfalse(JIT_vRA), "t2.bi.true")
  T2_NEXT(); }
/*
** Inlined calls.  tr_room_<d>: the region is still valid (PC1: its 'entry',
** cleared when a Proto it inlined is freed; the address may be another
** Proto's by now), and real calls, 'd' deep, would neither allocate a CallInfo
** nor grow the stack (B: bytes).  It holds until the next bridge.
*/
#define T2_NOCI1	(JIT_CI->next == NULL)
#define T2_NOCI2	(T2_NOCI1 || JIT_CI->next->next == NULL)
#define T2_NOCI3	(T2_NOCI2 || JIT_CI->next->next->next == NULL)
#define T2_NOCI4	(T2_NOCI3 || JIT_CI->next->next->next->next == NULL)
#define T2_NOCI5	(T2_NOCI4 || JIT_CI->next->next->next->next->next == NULL)
#define TR_ROOM_(name,d,more)  \
T2_STENCIL(name##_##d) {  \
  T2_ROOMOK(d, X1, B, "t2.room")  \
  more T2_NEXT(); }
#define T2_ALIVE	if (jit_unlikely(*(void *const *)JIT_U64(PC1) == NULL)) T2_GOTO(X1);
#define T2_ROOMOK(d,x,h,mp)  \
  if (jit_unlikely(T2_NOCI##d) && !JIT_MUTATED(mp ".ci")) T2_GOTO(x);  \
  if (jit_unlikely((char *)base + JIT_U32(h) >= (char *)L->stack_last.p) &&  \
      !JIT_MUTATED(mp ".stack")) T2_GOTO(x);
/* tr_roomc_<d>: and the C calls that 'd' metamethods count as */
#define TR_ROOM(d)  \
  TR_ROOM_(tr_room, d, T2_ALIVE)  \
  TR_ROOM_(tr_rooms, d, )  \
  TR_ROOM_(tr_roomc, d, T2_ALIVE  \
    T2_X1IF(getCcalls(L) >= LUAI_MAXCCALLS - 4, "t2.room.ccalls"))
TR_ROOM(1) TR_ROOM(2) TR_ROOM(3) TR_ROOM(4)
/* after a call: its CallInfo is still there ('luaE_shrinkCI' keeps the first
   free one), but a collection in it may have shrunk the stack */
T2_STENCIL(tr_roomn_1) {
  T2_X1IF((char *)base + JIT_U32(B) >= (char *)L->stack_last.p, "t2.room.shrink")
  T2_NEXT(); }
#define T2_ROOM(d)  \
T2_STENCIL(t2_room_##d) {  \
  T2_ROOMOK(d, X0, A, "t2.bi")  \
  T2_NEXT(); }
T2_ROOM(1) T2_ROOM(2) T2_ROOM(3) T2_ROOM(4) T2_ROOM(5)
/* no collection is due */
T2_STENCIL(tr_nodue) {
  T2_X0IF(G(L)->GCdebt <= 0, "t2.val.due")
  T2_NEXT(); }
/* an iterator may be called: it counts as a C call */
T2_STENCIL(tr_ccalls) {
  T2_X0IF(getCcalls(L) + 1 >= LUAI_MAXCCALLS, "t2.bi.ccalls")
  T2_NEXT(); }
/* R[A] is a closure of the Proto PC0 (tr_chkfnu: the upvalue is) */
#define T2_ISCL(v)	(ttisLclosure(v) &&  \
	(uint64_t)(uintptr_t)clLvalue(v)->p == JIT_U64(PC0))
T2_STENCIL(tr_chkfn) {
  T2_X0IF(!T2_ISCL(JIT_vRA), "t2.call.fn")
  T2_NEXT(); }
T2_STENCIL(tr_chkup) {  /* the upvalue B of this closure is the slot RB */
  T2_X0IF(clLvalue(JIT_vRA)->upvals[JIT_U32(B)]->v.p != JIT_vRB, "t2.call.up")
  T2_NEXT(); }
T2_STENCIL(tr_isfn) {  /* (one of several: to its code) */
  if (T2_ISCL(JIT_vRA) || JIT_MUTATED("t2.call.isfn")) T2_GOTO(TARGET);
  T2_NEXT(); }
T2_STENCIL(tr_chkfnu) {  /* (which is no slot of the running frame) */
  T2_X0IF(!T2_ISCL(JIT_UPVAL()->v.p), "t2.call.fnu")
  T2_NEXT(); }
/* R[A] is the closure PC1, of the Proto PC0 (its address may be another's by
   now); := that closure */
T2_STENCIL(tr_chkcl) {
  const TValue *v = JIT_vRA;
  T2_X0IF(!ttisLclosure(v) || (uint64_t)(uintptr_t)gcvalue(v) != JIT_U64(PC1) ||
          (uint64_t)(uintptr_t)clLvalue(v)->p != JIT_U64(PC0), "t2.method.cl")
  T2_NEXT(); }
T2_STENCIL(tr_setcl) {
  TValue *v = JIT_vRA;
  v->value_.gc = (GCObject *)JIT_U64(PC1); settt_(v, ctb(LUA_VLCL));
  T2_NEXT(); }
/* the node of string 'k' in table 't', or NULL */
#define TR_FIND(n,t,k)  \
  for (n = MAINPOS(t, gco2ts(k)->hash);  \
       !(keyval(n).gc == (k) && keyisshrstr(n));  \
       n += gnext(n)) if (gnext(n) == 0) { n = NULL; break; }
/* R[A] is a table with metatable PC1 that has no string PC0, like all tables of
   layout B ('luaJ_lidlacks') */
#define TR_OBJOF(nm,obj)  \
T2_STENCIL(nm) {  \
  const TValue *o = obj;  \
  GCObject *key;  \
  const Node *n;  \
  T2_X0IF(!ttistable(o), "t2.class.table")  \
  T2_X0IF((uint64_t)(uintptr_t)hvalue(o)->metatable != JIT_U64(PC1), "t2.class.other")  \
  if (jit_likely(hvalue(o)->node->u.lid == JIT_U32(B)) ||  \
      JIT_MUTATED("t2.class.lid")) { TR_CKLID  T2_NEXT(); }  \
  key = (GCObject *)JIT_U64(PC0);  \
  TR_FIND(n, hvalue(o), key)  \
  T2_X0IF(n != NULL, "t2.class.own")  \
  T2_NEXT(); }
#if defined(LUAI_ASSERT) || defined(LUAJ_T2CHECK)
#define TR_CKLID  \
  key = (GCObject *)JIT_U64(PC0);  \
  TR_FIND(n, hvalue(o), key)  if (n != NULL) luaJ_h_assertfail(__LINE__);
#else
#define TR_CKLID
#endif
TR_OBJOF(tr_objof, JIT_vRA)
TR_OBJOF(tr_objof_u, JIT_UPVAL()->v.p)  /* (_u: in an upvalue) */
/* its metatable, K[2], leads to the closure PC1, of the Proto K[0], for this
   key: with '__index' (K[1]) in the node A, K of the metatable and the key in
   the node BX, AX of that table (1); over one more table, whose metatable has
   '__index' in the node B, C (2); or over any number of them */
#define TR_K(n)	((void *const *)(const void *)&JIT_DATA(KC))[n]
#define TR_AT(n,t,o,sz,k,vt)  \
  T2_X0IF(!JIT_EQ8((t)->lsizenode, sz), "t2.class.size")  \
  n = (const Node *)((char *)(t)->node + JIT_U32(o));  \
  T2_X0IF(keyval(n).gc != (k), "t2.class.key")  \
  T2_X0IF(jit_kvtags(n) != ((ctb(LUA_VSHRSTR) << 8) | (vt)), "t2.class.tag")
/* the closure expected, of the Proto K[0] (its address may be another's by now) */
#define TR_ISM(v)	((uint64_t)(uintptr_t)gcvalue(v) == JIT_U64(PC1) &&  \
	(clLvalue(v)->p == (Proto *)TR_K(0) ||  \
	 JIT_MUTATED("t2.class.proto")))
/* (1) 'luaJ_changes' when all this was seen last, of tables that are watched */
#define TR_SEEN	(*(unsigned long *)TR_K(3))
#if defined(LUAI_ASSERT) || defined(LUAJ_T2CHECK)
/* test builds look all the same: did any store forget 'luaJ_ifwatched'? */
#define TR_CKSEEN  \
  TR_FIND(n, t, index)  \
  if (n != NULL && ttistable(gval(n))) {  \
    t = hvalue(gval(n));  \
    TR_FIND(n, t, key)  \
  }  \
  if (n == NULL || !ttisLclosure(gval(n)) || !TR_ISM(gval(n)))  \
    luaJ_h_assertfail(__LINE__);
#define TR_CKSEEN2  \
  TR_FIND(n, t, index)  \
  if (n == NULL || (t = hvalue(gval(n))) != c) luaJ_h_assertfail(__LINE__);  \
  TR_FIND(n, t, key)  \
  if (n != NULL) luaJ_h_assertfail(__LINE__);  \
  t = t->metatable;  \
  TR_CKSEEN
#define TR_CKOWN  \
  n = NULL; TR_FIND(n, t, (GCObject *)JIT_U64(PC0))  \
  if (n == NULL || !ttisLclosure(gval(n)) || !TR_ISM(gval(n)))  \
    luaJ_h_assertfail(__LINE__);
#else
#define TR_CKSEEN
#define TR_CKSEEN2
#define TR_CKOWN
#endif
#define TR_LEADSTO(nm,SAME,parent)  \
T2_STENCIL(nm) {  \
  GCObject *key = (GCObject *)JIT_U64(PC0);  \
  GCObject *index = (GCObject *)TR_K(1);  \
  const Table *t = (const Table *)TR_K(2), *mt = t;  \
  const Node *n;  \
  int flags = mt->flags;  \
  if (jit_likely(TR_SEEN == luaJ_changes)) { SAME }  \
  TR_AT(n, t, A, K, index, ctb(LUA_VTABLE))  \
  t = hvalue(gval(n));  \
  parent  \
  TR_AT(n, t, BX, AX, key, ctb(LUA_VLCL))  \
  T2_X0IF(!TR_ISM(gval(n)), "t2.class.method")  \
  if ((flags & t->flags & WATCHED) && TR_SEEN != NEVERSEEN)  \
    TR_SEEN = luaJ_changes;  \
  T2_NEXT(); }
#define TR_SAME	TR_CKSEEN  T2_NEXT();
TR_LEADSTO(tr_leadsto1, TR_SAME, )
/* (2) K[4] is the class: it lacks the key if it has the layout K[6], and leads on
   if its metatable is K[5], which is watched, too; K[4] is 0 for a class without a
   layout number */
TR_LEADSTO(tr_leadsto2,
  const Table *c = (const Table *)TR_K(4);
  if (jit_likely((uintptr_t)c->node->u.lid == (uintptr_t)TR_K(6) || JIT_MUTATED("t2.class.midlid")) &&
      jit_likely(c->metatable == (Table *)TR_K(5) || JIT_MUTATED("t2.class.over"))) {
    TR_CKSEEN2  T2_NEXT(); },
  if (t != TR_K(4)) flags = 0;
  TR_FIND(n, t, key)
  T2_X0IF(n != NULL, "t2.class.lacks")
  t = t->metatable;
  T2_X0IF(t == NULL, "t2.class.nomt")
  TR_AT(n, t, B, C, index, ctb(LUA_VTABLE))
  if (flags & WATCHED && TR_SEEN != NEVERSEEN) {
    ((Table *)(uintptr_t)t)->flags |= WATCHED;
    hvalue(gval(n))->flags |= WATCHED;
  }
  t = hvalue(gval(n));)
TR_LEADSTO(tr_mtleads1, TR_SAME, )
/* the metatable itself has the closure, in the node A, K */
T2_STENCIL(tr_mtleads0) {
  Table *t = (Table *)TR_K(2);
  const Node *n;
  if (jit_likely(TR_SEEN == luaJ_changes || JIT_MUTATED("t2.class.seen"))) {
    TR_CKOWN  T2_NEXT(); }
  TR_AT(n, t, A, K, (GCObject *)JIT_U64(PC0), ctb(LUA_VLCL))
  T2_X0IF(!TR_ISM(gval(n)), "t2.class.method")
  if (TR_SEEN != NEVERSEEN) { t->flags |= WATCHED; TR_SEEN = luaJ_changes; }
  T2_NEXT(); }
/* R[A] is a table with the metatable PC1; is the table PC1 */
T2_STENCIL(tr_hasmt) {
  const TValue *o = JIT_vRA;
  T2_X0IF(!ttistable(o), "t2.class.table")
  T2_X0IF((uint64_t)(uintptr_t)hvalue(o)->metatable != JIT_U64(PC1), "t2.class.other")
  T2_NEXT(); }
T2_STENCIL(tr_ismt) {
  T2_X0IF((uint64_t)(uintptr_t)gcvalue(JIT_vRA) != JIT_U64(PC1), "t2.class.mt")
  T2_NEXT(); }
/* the same for strings, to the C function PC1 */
T2_STENCIL(tr_strlib) {
  const Table *t = G(L)->mt[LUA_TSTRING];
  const Node *n;
  T2_X0IF(t == NULL, "t2.str.nomt")
  TR_AT(n, t, A, K, obj2gco(G(L)->tmname[TM_INDEX]), ctb(LUA_VTABLE))
  t = hvalue(gval(n));
  TR_AT(n, t, BX, AX, (GCObject *)JIT_U64(PC0), LUA_VLCF)
  T2_X0IF((uint64_t)(uintptr_t)fvalue(gval(n)) != JIT_U64(PC1), "t2.str.fn")
  T2_NEXT(); }
T2_STENCIL(tr_isstr) {
  T2_X0IF(!ttisstring(JIT_vRA), "t2.str.type")
  T2_NEXT(); }
T2_STENCIL(tr_isshr) {
  T2_X0IF(!ttisshrstring(JIT_vRA), "t2.eqs.type")
  T2_NEXT(); }
T2_STENCIL(tr_eqshr) {  /* the short string in slot RA is that at PC0 */
  if ((uint64_t)(uintptr_t)JIT_vRA->value_.gc != JIT_U64(PC0)) T2_GOTO(TARGET);
  T2_NEXT(); }
/* Id = the byte of the string in slot RB at a position, if it has it */
#define SBYTE(d,nm,i)  \
T2_STENCIL(t2_sbyte_##d##_##nm) {  \
  const TString *s = tsvalue(JIT_vRB);  \
  lua_Integer p = (i);  \
  size_t len = tsslen(s), k = jit_likely(p >= 0) ? (size_t)p : len + (size_t)p + 1;  \
  T2_X0IF(k - 1 >= len, "t2.str.range")  \
  I(d) = cast_uchar(getstr(s)[k - 1]); T2_NEXT(); }
#define SBYTE_S(d,s)	SBYTE(d, s, I(s))
#define SBYTE_D(x,d)  T2_IR(SBYTE_S, d) SBYTE(d, m, T2_MI(JIT_vRA))
T2_ID(SBYTE_D, x)
/* R[A] = the string of the character at position Is of the string in slot RB */
#define SCHAR(x,i)  \
T2_STENCIL(tr_schar_##i) {  \
  TString *c = jit_charstr(G(L), tsvalue(JIT_vRB), I(i));  \
  if (jit_unlikely(c == NULL)) T2_GOTO(X0);  \
  JIT_vRA->value_.gc = obj2gco(c); settt_(JIT_vRA, ctb(LUA_VSHRSTR));  \
  T2_NEXT(); }
T2_IS(SCHAR, x)
/* (after 16 the classes form a cycle, maybe: that is an error in Lua) */
#define TR_LEADSANY(nm,obj)  \
T2_STENCIL(nm) {  \
  GCObject *key = (GCObject *)JIT_U64(PC0);  \
  GCObject *index = obj2gco(G(L)->tmname[TM_INDEX]);  \
  const Table *t = hvalue(obj);  \
  int turns;  \
  for (turns = 0; turns < 16 || JIT_MUTATED("t2.class.cycle"); turns++) {  \
    const Node *n;  \
    t = t->metatable;  \
    T2_X0IF(t == NULL, "t2.class.end")  \
    TR_FIND(n, t, index)  \
    if ((jit_unlikely(n == NULL) || jit_unlikely(!ttistable(gval(n)))) &&  \
        !JIT_MUTATED("t2.class.index")) T2_GOTO(X0);  \
    t = hvalue(gval(n));  \
    TR_FIND(n, t, key)  \
    if (n != NULL) {  \
      T2_X0IF(!ttisLclosure(gval(n)) || !TR_ISM(gval(n)), "t2.class.far")  \
      T2_NEXT();  \
    }  \
  }  \
  T2_GOTO(X0);  \
}
TR_LEADSANY(tr_leadsto, JIT_vRA)
TR_LEADSANY(tr_leadsto_u, JIT_UPVAL()->v.p)
/* the '__index' function, of Proto PC0, of the table in slot RB, which does not
   have the key: the string PC1, or an integer or string in the slot PC1; B, C:
   the node of '__index' in the metatable, as in the baked accesses
   (ljit_s_tm.c).  To slot RA, and the key two slots on */
#define TR_MMINDEX(name,KEY,PLACE)  \
T2_STENCIL(name) {  \
  const TValue *o = JIT_vRB;  \
  const TValue *k = (const TValue *)((char *)base + JIT_U64(PC1));  \
  const Table *h, *mt;  \
  const Node *n;  \
  GCObject *key = KEY;  \
  StkId ra = JIT_RA;  \
  int tt = ctb(LUA_VSHRSTR);  \
  T2_X0IF(!ttistable(o), "t2.mm.table")  \
  h = hvalue(o);  \
  PLACE  \
  for (;;) {  \
    int nx = gnext(n);  \
    if (jit_unlikely(keyval(n).gc == key) && keytt(n) == tt &&  \
        !isempty(gval(n)) && !JIT_MUTATED("t2.mm.key")) T2_GOTO(X0);  \
    if (nx == 0) break;  \
    n += nx;  \
  }  \
  mt = h->metatable;  \
  T2_X0IF(mt == NULL, "t2.mm.nomt")  \
  T2_X0IF(mt->lsizenode != JIT_U32(C), "t2.mm.size")  \
  n = (const Node *)((char *)mt->node + JIT_U32(B));  \
  T2_X0IF(keyval(n).gc != obj2gco(G(L)->tmname[JIT_U32(A)]), "t2.mm.event")  \
  o = gval(n);  \
  T2_X0IF(!T2_ISCL(o), "t2.mm.fn")  \
  s2v(ra)->value_.gc = o->value_.gc; settt_(s2v(ra), ctb(LUA_VLCL));  \
  s2v(ra + 2)->value_.gc = key; settt_(s2v(ra + 2), cast_byte(tt));  \
  T2_NEXT(); }
#define MM_STR	n = MAINPOS(h, gco2ts(key)->hash);
/* (that of an integer: 'hashint') */
#define MM_ANY  \
  tt = rawtt(k);  \
  if (tt == LUA_VNUMINT) {  \
    lua_Unsigned u = l_castS2U(ivalue(k));  \
    if (u - 1u < h->asize && !tagisempty(*getArrTag(h, u - 1u)) &&  \
        !JIT_MUTATED("t2.mm.item")) T2_GOTO(X0);  \
    n = (h->lsizenode == 0) ? gnode(h, 0) : u <= cast_uint(INT_MAX)  \
      ? gnode(h, jit_hashmod(h, (unsigned)u))  \
      : gnode(h, u % ((sizenode(h)-1u) | 1u));  \
  }  \
  else if (tt == ctb(LUA_VSHRSTR) || JIT_MUTATED("t2.mm.keytype")) { MM_STR }  \
  else T2_GOTO(X0);
TR_MMINDEX(tr_mmindex, (UNUSED(k), (GCObject *)JIT_U64(PC1)), MM_STR)
TR_MMINDEX(tr_mmindexk, k->value_.gc, MM_ANY)
T2_STENCIL(tr_setk) {
  const TValue *k = (const TValue *)JIT_U64(PC0);
  setobj(L, JIT_vRA, k); T2_NEXT(); }
/* is the value in slot RA of type A, or has it this tag (KO: what counts of its
   tag)?  TARGET if it is not, or if it is */
T2_STENCIL(tr_typeis) {
  if ((rawtt(JIT_vRA) & (int)JIT_U32(KO)) != (int)JIT_U32(A)) T2_GOTO(TARGET);
  T2_NEXT(); }
T2_STENCIL(tr_typeisnt) {
  if ((rawtt(JIT_vRA) & (int)JIT_U32(KO)) == (int)JIT_U32(A)) T2_GOTO(TARGET);
  T2_NEXT(); }
T2_STENCIL(tr_istrue) { setbtvalue(JIT_vRA); T2_NEXT(); }
T2_STENCIL(tr_nil) { setnilvalue(JIT_vRA); T2_NEXT(); }

/* 'n': the node of table 'h' at the offset in hole 'off', if the table has the
   size in hole 'sz' and this node the string 'k' */
#define T2_NODE(n,h,sz,off,k,mut)  \
  T2_X0IF((h)->lsizenode != JIT_U32(sz), "t2." mut ".size")  \
  n = (const Node *)((char *)(h)->node + JIT_U32(off));  \
  T2_X0IF(keyval(n).gc != (k) || !keyisshrstr(n), "t2." mut ".key")

/* operators: the metamethod named PC1, of Proto PC0, of the table in slot RB
   (operv: RB has the metatable itself); B, C: its node, as above.  To slot RA */
#define T2_OPER(name,get)  \
T2_STENCIL(name) {  \
  const TValue *o = JIT_vRB;  \
  const Table *mt;  \
  const Node *n;  \
  TValue *ra = JIT_vRA;  \
  get  \
  T2_NODE(n, mt, C, B, (GCObject *)JIT_U64(PC1), "op")  \
  o = gval(n);  \
  T2_X0IF(!T2_ISCL(o), "t2.op.fn")  \
  ra->value_.gc = o->value_.gc; settt_(ra, ctb(LUA_VLCL));  \
  T2_NEXT(); }
T2_OPER(tr_oper,
  T2_X0IF(!ttistable(o), "t2.op.table")
  mt = hvalue(o)->metatable;
  T2_X0IF(mt == NULL, "t2.op.nomt"))
T2_OPER(tr_operv, mt = hvalue(o);)
/* '==': two tables; the same one is equal without a call */
T2_STENCIL(tr_same) {
  const TValue *o = JIT_vRA, *o2 = JIT_vRB;
  T2_X0IF(!ttistable(o) || !ttistable(o2), "t2.op.eqtab")
  if (hvalue(o) == hvalue(o2) && !JIT_MUTATED("t2.op.same")) T2_GOTO(TARGET);
  T2_NEXT(); }
/* numbers have no metatable (isnum: and slot RA is one) */
#define T2_NUMMT  \
  T2_X0IF(G(L)->mt[LUA_TNUMBER] != NULL, "t2.op.nummt")
T2_STENCIL(tr_nummt) { T2_NUMMT T2_NEXT(); }
T2_STENCIL(tr_isnum) {
  T2_X0IF(!ttisnumber(JIT_vRA), "t2.op.num")
  T2_NUMMT T2_NEXT(); }

/*
** Virtual tables (ljit_r_virt.h).
*/
T2_STENCIL(tr_notnil) {
  T2_X0IF(ttisnil(JIT_vRA), "t2.virt.nil")
  T2_NEXT(); }
/* a metatable that the collector does not care for: neither '__gc' nor '__mode'
   (bits that luaT_gettm sets) */
#define T2_PLAINMT(v)  \
  T2_X0IF(!ttistable(v) ||  \
          (~hvalue(v)->flags & (1u << TM_GC | 1u << TM_MODE)) != 0, "t2.virt.mt")
T2_STENCIL(tr_mtok) { const TValue *v = JIT_vRA; T2_PLAINMT(v) T2_NEXT(); }
/* and may get no '__newindex' with a new key of a table that has it */
T2_STENCIL(tr_nonew) {
  if (jit_unlikely(!(hvalue(JIT_vRA)->flags & (1u << TM_NEWINDEX)))) T2_GOTO(X0);
  T2_NEXT(); }
/* 'pairs' of slot RA is 'next' with it */
T2_STENCIL(tr_nomt) {
  T2_X0IF(!ttistable(JIT_vRA), "t2.pairs.table")
  T2_X0IF(hvalue(JIT_vRA)->metatable != NULL, "t2.pairs.mt")
  T2_NEXT(); }

/* RA := setmetatable(RA+1, RA+2), of a table that has none */
T2_STENCIL(tr_setmt) {
  StkId ra = JIT_RA;
  const TValue *v = s2v(ra + 2);
  Table *h;
  if (jit_unlikely(!ttistable(s2v(ra + 1)))) T2_GOTO(X0);
  h = hvalue(s2v(ra + 1));
  T2_PLAINMT(v)
  if (jit_unlikely(h->metatable != NULL) || jit_unlikely(isblack(h))) T2_GOTO(X0);
  h->metatable = hvalue(v);
  setobj(L, s2v(ra), s2v(ra + 1));
  T2_NEXT(); }
T2_STENCIL(tr_gcdue) {
  T2_X0IF(G(L)->GCdebt <= 0, "t2.virt.gc")
  T2_NEXT(); }

#if defined(LUAI_ASSERT) || defined(LUAJ_T2CHECK)
/* a check that fails on purpose, a poll that finds a hook, and the count of an
   exit (ljit_r_force.h; PC1: its Force: down from [0], again from [1], hits [2],
   the hook's count [3]; PC0: the hook) */
#define T2_FORCE(nm,c,...)  \
T2_STENCIL(nm) {  \
  uint32_t *f = (uint32_t *)JIT_U64(PC1);  \
  if (jit_unlikely(c)) { f[2]++; __VA_ARGS__ }  \
  T2_NEXT(); }
T2_FORCE(tr_force, --f[0] == 0, f[0] = f[1]; T2_GOTO(X0);)
T2_FORCE(tr_hook, --f[0] == 0, {
  CallInfo *c;
  f[0] = f[1];
  L->hook = (lua_Hook)JIT_U64(PC0);
  L->basehookcount = L->hookcount = (int)f[3];
  L->hookmask = LUA_MASKCOUNT;
  for (c = JIT_CI; c != NULL; c = c->previous) if (isLua(c)) c->u.l.trap = 1; })
T2_FORCE(tr_exit, 1, )
#endif

/* }====================================================== */


/*
** {======================================================
** Tier-1 ABI: back-edges that enter regions, deopt counting
** =======================================================
*/

/* out-of-line probe of a region candidate: the TARGET holes of its
   tier-1 back-edge (JMP__back, FORLOOP, ...: after their trap poll) come
   here until the loop is rejected for good (luaJ_t2_unprobe).  Enter the
   region of T2REF, or continue at TARGET (the generic head) */
JIT_STENCIL(t2_probe) {
  JitT2Ref *r = (JitT2Ref *)JIT_U64(T2REF);
  void *e = r->entry;
  if (jit_likely(e != NULL)) JIT_JUMP(e);
  if (r->nhot != 0 && --r->nhot == 0) {
    e = luaJ_h_t2enter(L, ci, r);
    if (e != NULL) JIT_JUMP(e);
  }
  JIT_GOTO(TARGET);
}

/* a type guard failed (PC1: its TRGuard, ljit_r_tr.c); all registers are
   already in their slots: on in the version made for it, if there is one (or
   is now), else in tier 1 */
JIT_STENCIL(tr_deopt) {
  void *e = *(void **)JIT_U64(PC1);  /* 'to' */
  if (jit_likely(e != NULL)) JIT_JUMP(e);
  e = luaJ_h_trdeopt(L, ci, (struct TRGuard *)JIT_U64(PC1));
  if (e != NULL) JIT_JUMP(e);
  JIT_GOTO(TARGET);
}

/* the check PC0 failed (PC1: where to say so) */
JIT_STENCIL(tr_why) {
  *(uint64_t *)JIT_U64(PC1) = JIT_U64(PC0);
  JIT_GOTO(TARGET);
}

/* a virtual table is made in slot RA (PC0: its VTpl); all registers are in
   their slots */
JIT_STENCIL(tr_real) {
  luaJ_h_real(L, base, JIT_RA, (void *)JIT_U64(PC0));
  JIT_NEXT();
}
/* at an exit to the instruction before PC0, after that; A: it uses L->top.
   X0: a hook is set by now */
JIT_STENCIL(tr_gcstep) {
  if (jit_unlikely(G(L)->GCdebt <= 0)) {
    luaJ_h_gcstep(L, ci, (const Instruction *)JIT_U64(PC0), (int)JIT_U32(A));
    JIT_RELOADBASE();
    JIT_POLL(X0);
  }
  JIT_NEXT();
}

/* the same at an exit for a lack of CallInfos or stack slots, which tier 1 may
   not need: it would come back as it is */
JIT_STENCIL(tr_moreroom) {
  luaJ_h_moreroom(L, ci, (const Instruction *)JIT_U64(PC0), (int)JIT_U32(A),
                  (int)JIT_U32(CALLST), (JitT2Ref *)JIT_U64(PC1));
  JIT_RELOADBASE();
  JIT_POLL(X0);
  JIT_NEXT();
}

/* frames of inlined calls, made real for a bridge or an exit in the
   callee: RB: its R[0] from the caller's (bytes), A: its frame size in
   bytes, CALLST: callstatus, PC0: the caller's savedpc, PC1: where the CALL
   returns to in tier 1 */
#define TR_PUSH(h)  \
  TR_FRAME(h, (StkId)((char *)base + JIT_U32(RB)), (void *)JIT_U64(PC1))
#define TR_FRAME(h,newbase,ret)  \
  CallInfo *nci = ci->next;  \
  lua_assert(nci != NULL);  /* (tr_room; frames in use are not freed) */  \
  ci->u.l.savedpc = (const Instruction *)JIT_U64(PC0);  \
  ci->u.l.jitret = (ret);  \
  base = (newbase);  \
  nci->func.p = base - 1;  \
  JIT_SETU32(nci->callstatus, h);  \
  nci->top.p = (StkId)((char *)base + JIT_U32(A));  \
  L->ci = nci; ci = nci;
/* 'ci' again in its register, for code of tier 1 */
JIT_STENCIL(tr_ci) { ci = L->ci; JIT_NEXT(); }
JIT_STENCIL(tr_push) { TR_PUSH(CALLST) JIT_NEXT(); }
/* and that of a function with '...' (B: how many there are), as 'OP_VARARGPREP'
   leaves it */
JIT_STENCIL(tr_pushva) {
  TR_PUSH(CALLST)
  if (!JIT_MUTATED("t2.varg.count")) ci->u.l.nextraargs = (int)JIT_U32(B);
  JIT_NEXT();
}
/* that of an '__index' or '__newindex' function, as 'luaJ_mmframe' makes it (PC1:
   its 'jitret', B: callstatus); the caller goes on in tier 1, at CALLST from its 'jit_entry' */
JIT_STENCIL(tr_pushmm) {
  ci->u2.nres = (int)JIT_U32(CALLST);
  if (!JIT_MUTATED("t2.mm.count")) L->nCcalls++;
  TR_PUSH(B)
  JIT_NEXT();
}
/* 'pcall' and the function that it calls: what this has moves up by one (C: twice
   the slots, + 1 after a tail call), since 'true' goes below it.  A, B: as above */
JIT_STENCIL(tr_pushpc) {
  luaJ_h_pushpcall(L, ci, (StkId)((char *)base + JIT_U32(RB)), (int)JIT_U32(C),
                   JIT_U32(A));
  JIT_SETU32(ci->next->callstatus, CALLST);
  ci->u.l.savedpc = (const Instruction *)JIT_U64(PC0);
  ci->u.l.jitret = (void *)JIT_U64(PC1);
  ci = L->ci; base = ci->func.p + 1;
  JIT_NEXT();
}
/* an exit inside of it, to PC0 */
JIT_STENCIL(tr_pcrest) {
  ci->u.l.savedpc = (const Instruction *)JIT_U64(PC0);
  JIT_TAILHELPER(luaJ_h_pcallrest)(L, ci, base, NULL, 0, NULL);
}
/* CALL of a known, compiled function, where there is room (T2_ROOMOK), at R[A]:
   to its entry PC1; tr_callself: to the running closure, at TARGET, which does
   not look at L->top.  A: the callee's frame, RB: L->top from R[A] */
#define TR_CALL(name,before,go)  \
JIT_STENCIL(name) {  \
  StkId ra = JIT_RA;  \
  before;  \
  TR_FRAME(CALLST, ra + 1, JIT_ADDR(POST))  \
  go; }
TR_CALL(tr_call,
  if (!JIT_MUTATED("t2.call.top")) L->top.p = (StkId)((char *)ra + JIT_U32(RB)),
  JIT_JUMP((void *)JIT_U64(PC1)))
TR_CALL(tr_callself,
  s2v(ra)->value_ = s2v(base - 1)->value_; settt_(s2v(ra), ctb(LUA_VLCL)),
  JIT_GOTO(TARGET))
JIT_STENCIL(tr_pop) {
  ci = ci->previous; L->ci = ci;
  base = (StkId)((char *)base - JIT_U32(RB));
  JIT_NEXT();
}

/* }====================================================== */
