/*
** $Id: ljit_s_t2.c $
** Copy-and-patch JIT: tier-2 stencils (operations on registers, calls and
** guards of regions)
** See Copyright Notice in lua.h
**
** Tier-2 stencils pass the registers I0..I5 and F0..F7 along the chain
** (ljit_t2regs.h).  The emitter allocates I0..I4 and F0..F6.  Its scratch
** registers are F7, live only within one instruction, and I5, the same, but
** that calls of C functions destroy it (t2_fcall, tm_ipnext).  L, ci and base
** stay in their registers, so a tier-2 stencil can tail-call any tier-1 code
** (the extra registers are then dead) and a tier-1 stencil can jump to a
** region entry (which loads the registers).
**
** Names (the region compiler, ljit_r_tr.c, builds them with 'stidx'):
**   t2_fop_<op>_<d>_<s|k>  Fd = Fd op Fs   op: add sub mul div
**   t2_iop_<op>_<d>_<s|k>  Id = Id op Is   op: add sub mul band bor bxor shl
**     shr mod idiv (t2_idivchk_<s>: X0 for divisors 0, -1); t2_iop_<op>_5_m:
**     I5 op= slot RA
**   t2_ishl, t2_ishr, t2_isar _<d>  Id << A, Id >> A (sar: with the sign)
**   t2_idivk, t2_imodk _<d>  Id // k, Id % k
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
#include "ljit_t2regs.h"


#define T2_STENCIL(name)	JIT_PN uintptr_t jit_st_t2_##name (T2_PARAMS)

/* 8-byte constant of the region's pool */
#define T2_KF	(*(const lua_Number *)&JIT_DATA(KC))
#define T2_KI	(*(const lua_Integer *)&JIT_DATA(KC))

#define F(n)	gf##n
#define I(n)	gi##n


/* iterators over the register numbers: the allocated ones (T2_IR) and I5 (F7:
   see above) */
#define T2_FD(M,a)	M(a,0) M(a,1) M(a,2) M(a,3) M(a,4) M(a,5) M(a,6)
#define T2_FS(M,a,d)	M(a,d,0) M(a,d,1) M(a,d,2) M(a,d,3) M(a,d,4)  \
			M(a,d,5) M(a,d,6)
#define T2_IR(M,a)	M(a,0) M(a,1) M(a,2) M(a,3) M(a,4)
#define T2_ID(M,a)	M(a,0) M(a,1) M(a,2) M(a,3) M(a,4) M(a,5)
#define T2_IS(M,a,d)	M(a,d,0) M(a,d,1) M(a,d,2) M(a,d,3) M(a,d,4) M(a,d,5)


/*
** {======================================================
** Float operations
** =======================================================
*/

#define FX_add(a,b)	luai_numadd(L, a, b)
#define FX_sub(a,b)	luai_numsub(L, a, b)
#define FX_mul(a,b)	luai_nummul(L, a, b)
#define FX_div(a,b)	luai_numdiv(L, a, b)

#define FOP_DS(op,d,s)  \
T2_STENCIL(fop_##op##_##d##_##s) { F(d) = FX_##op(F(d), F(s)); T2_NEXT(); }
#define FOP_D(op,d)  T2_FS(FOP_DS, op, d) FOP_DS(op, d, 7)  \
T2_STENCIL(fop_##op##_##d##_k) { F(d) = FX_##op(F(d), T2_KF); T2_NEXT(); }

T2_FD(FOP_D, add)
T2_FD(FOP_D, sub)
T2_FD(FOP_D, mul)
T2_FD(FOP_D, div)
T2_FS(FOP_DS, add, 7)
T2_FS(FOP_DS, sub, 7)
T2_FS(FOP_DS, mul, 7)
T2_FS(FOP_DS, div, 7)
#define FMOV_DS(x,d,s)  \
T2_STENCIL(fmov_##d##_##s) { F(d) = F(s); T2_NEXT(); }
#define FMOV_S7(x,d)	FMOV_DS(x, d, 7)
#define FMOV_D(x,d)  T2_FS(FMOV_DS, x, d)  \
T2_STENCIL(fmov_##d##_k) { F(d) = T2_KF; T2_NEXT(); }  \
T2_STENCIL(fneg_##d) { F(d) = luai_numunm(L, F(d)); T2_NEXT(); }

T2_FD(FMOV_D, x)
T2_FS(FMOV_DS, x, 7)
T2_FD(FMOV_S7, x)
T2_STENCIL(fmov_7_k) { F(7) = T2_KF; T2_NEXT(); }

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

/* builtins: math.sqrt and math.abs of a float, in place */
#define FBI_D(x,d)  \
T2_STENCIL(fsqrt_##d) { F(d) = __builtin_sqrt(F(d)); T2_NEXT(); }  \
T2_STENCIL(fabs_##d) { F(d) = __builtin_fabs(F(d)); T2_NEXT(); }
T2_FD(FBI_D, x)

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

/* I5 = I5 op slot RA: the scratch I5 is the destination and the
   source is slot-homed (its payload, typed: no tag check) */
#define IOPM(op)  \
T2_STENCIL(iop_##op##_5_m) { I(5) = IX_##op(I(5), ivalue(JIT_vRA)); T2_NEXT(); }
IOPM(add) IOPM(sub) IOPM(mul) IOPM(band) IOPM(bor) IOPM(bxor) IOPM(shl)
IOPM(shr) IOPM(mod) IOPM(idiv)

/* divisor 0 or -1: deopt (the generic code raises or special-cases) */
#define IDIVCHK_S(x,s)  \
T2_STENCIL(idivchk_##s) {  \
  if (jit_unlikely(l_castS2U(I(s)) + 1u <= 1u) &&  \
      !JIT_MUTATED("t2.idiv.zero")) T2_GOTO(X0);  \
  T2_NEXT(); }

T2_ID(IDIVCHK_S, x)

/* builtins (lmathlib.c): Id = math.floor(F7), math.ceil(F7) (X0 when the
   result is no integer: out of range or NaN, as 'lua_numbertointeger');
   Id = math.abs(Id); Fd = math.sqrt(Fd), math.abs(Fd); math.min and max:
   see below */
#if defined(JIT_F2I)  /* (-2^63 does not pass) */
#define F2I(n,f)	(n = JIT_F2I(f), JIT_F2IOK(n))
#else
#define F2I(n,f)	((f) >= (lua_Number)LUA_MININTEGER &&  \
	(f) < -(lua_Number)LUA_MININTEGER ? (n = (lua_Integer)(f), 1) : (n = 0))
#endif
#define FROUND(nm,x,d,off,step)  \
T2_STENCIL(f##nm##_##d##_7) {  \
  lua_Number v_ = F(7); lua_Integer n_;  \
  if (jit_unlikely(!F2I(n_, v_)) &&  \
      !JIT_MUTATED("t2.bi." #nm "range")) T2_GOTO(X0);  \
  /* on the wrong side; a branch, so that the usual case does not wait for  \
     the conversion back */  \
  if (jit_unlikely(cast_num(n_) off v_)) { __asm__("" : "+r"(n_)); n_ step; }  \
  I(d) = n_; T2_NEXT(); }
#define FROUND_D(x,d)	FROUND(floor, x, d, >, --) FROUND(ceil, x, d, <, ++)
T2_ID(FROUND_D, x)

/* I5 = F7 as an integer (X0 when it is none) */
T2_STENCIL(ftoi_5_7) {
  lua_Integer n_;
  if (jit_unlikely(!jit_ftoi(F(7), &n_))) T2_GOTO(X0);
  I(5) = n_; T2_NEXT();
}

/* F7 or Id = the least or greatest of it and 's' (a register, or slot RA):
   as C writes it, for NaNs and the zeros, with 'lua_compare' (OP_LT) of 's'
   and what is there (max: the other way) */
#define SETMIN(a,b)	a = (b) < (a) ? (b) : (a)
#define SETMAX(a,b)	a = (a) < (b) ? (b) : (a)
#define FMINMAX_S(x,s)  \
T2_STENCIL(fmin_7_##s) { SETMIN(F(7), F(s)); T2_NEXT(); }  \
T2_STENCIL(fmax_7_##s) { SETMAX(F(7), F(s)); T2_NEXT(); }
T2_FD(FMINMAX_S, x)
T2_STENCIL(fmin_7_m) { SETMIN(F(7), fltvalue(JIT_vRA)); T2_NEXT(); }
T2_STENCIL(fmax_7_m) { SETMAX(F(7), fltvalue(JIT_vRA)); T2_NEXT(); }
#define IMINMAX_DS(d,s)  \
T2_STENCIL(imin_##d##_##s) { SETMIN(I(d), I(s)); T2_NEXT(); }  \
T2_STENCIL(imax_##d##_##s) { SETMAX(I(d), I(s)); T2_NEXT(); }
#define IMINMAX_D(x,d)  T2_IR(IMINMAX_DS, d)  \
T2_STENCIL(imin_##d##_m) { SETMIN(I(d), ivalue(JIT_vRA)); T2_NEXT(); }  \
T2_STENCIL(imax_##d##_m) { SETMAX(I(d), ivalue(JIT_vRA)); T2_NEXT(); }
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

#define CMP_BODY(c,x,y)  \
  { if (CX_##c(x, y)) T2_GOTO(TARGET); T2_NEXT(); }

#define FCMP_AB(c,a,b)	T2_STENCIL(fcmp_##c##_##a##_##b) CMP_BODY(c, F(a), F(b))
#define FCMP_K(c,a)  \
  T2_STENCIL(fcmp_##c##_##a##_k) CMP_BODY(c, F(a), T2_KF)
/* (floats: the first operand in the scratch register, so that there are
   not 7 times as many; the copy costs nothing measurable) */
#define FCMP(c)  T2_FS(FCMP_AB, c, 7) FCMP_K(c, 7)  \
  T2_STENCIL(fcmp_##c##_7_m) CMP_BODY(c, F(7), fltvalue(JIT_vRA))
FCMP(lt) FCMP(le) FCMP(eq) FCMP(nlt) FCMP(nle) FCMP(neq)

/* the float F7 with an integer (X0: see t2_fcvtx) */
#define FCMPI_BODY(c,i)  {  \
  lua_Integer i_ = (i);  \
  if (jit_unlikely(!T2_FITSF(i_))) T2_GOTO(X0);  \
  CMP_BODY(c, F(7), cast_num(i_)) }
#define FCMPI_B(c,b)	T2_STENCIL(fcmpi_##c##_7_##b) FCMPI_BODY(c, I(b))
#define FCMPI(c)  T2_IR(FCMPI_B, c)  \
  T2_STENCIL(fcmpi_##c##_7_m) FCMPI_BODY(c, ivalue(JIT_vRA))
FCMPI(lt) FCMPI(le) FCMPI(eq) FCMPI(nlt) FCMPI(nle) FCMPI(neq)

#define ICMP_AB(c,a,b)	T2_STENCIL(icmp_##c##_##a##_##b) CMP_BODY(c, I(a), I(b))
#define ICMP_K(c,a)  \
  T2_STENCIL(icmp_##c##_##a##_k) CMP_BODY(c, I(a), T2_KI)
#define ICMP_A(c,a)  T2_IS(ICMP_AB, c, a) ICMP_K(c, a)  \
  T2_STENCIL(icmp_##c##_k_##a) CMP_BODY(c, T2_KI, I(a))

#define CMPS(c)	T2_ID(ICMP_A, c)

CMPS(lt) CMPS(le) CMPS(nlt) CMPS(nle)

/* eq, neq: the constant or the higher register second */
#define T2_PAIRS(M,c)  \
  M(c,0,0) M(c,0,1) M(c,0,2) M(c,0,3) M(c,0,4) M(c,0,5) M(c,1,1) M(c,1,2)  \
  M(c,1,3) M(c,1,4) M(c,1,5) M(c,2,2) M(c,2,3) M(c,2,4) M(c,2,5) M(c,3,3)  \
  M(c,3,4) M(c,3,5) M(c,4,4) M(c,4,5)
#define CMPE(c)	T2_ID(ICMP_K, c) T2_PAIRS(ICMP_AB, c)
CMPE(eq) CMPE(neq)

/* compares with an integer slot (the first operand is in the scratch I5) */
#define ICMPM(c)  \
  T2_STENCIL(icmp_##c##_5_m) CMP_BODY(c, I(5), ivalue(JIT_vRA))
ICMPM(lt) ICMPM(le) ICMPM(eq) ICMPM(nlt) ICMPM(nle) ICMPM(neq)

/* OP_MOVE of a slot kept in memory */
T2_STENCIL(movemem) { setobjs2s(L, JIT_RA, JIT_RB); T2_NEXT(); }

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
T2_FD(SLOTF_D, x)
T2_ID(SLOTI_D, x)
T2_STENCIL(smi_5) { JIT_vRA->value_.i = I(5); T2_NEXT(); }
#define STSUM(x,d,i)  \
T2_STENCIL(sts_##d) {  \
  lua_Integer i_ = JIT_KEYPLUS(i); TValue *v_ = JIT_vRA;  \
  setivalue(v_, i_); T2_NEXT(); }
#define STSUM_D(x,d)	STSUM(x, d, I(d))
T2_IR(STSUM_D, x) STSUM(x, m, ivalue(JIT_vRB))
T2_STENCIL(lmf_7) { F(7) = fltvalue(JIT_vRA); T2_NEXT(); }

/* only check the type of a slot */
#define CHK(t,tag)  \
T2_STENCIL(chk##t) {  \
  if (jit_unlikely(rawtt(JIT_vRA) != (tag)) && !JIT_MUTATED("t2.entry.chk"))  \
    T2_GOTO(X0);  \
  T2_NEXT(); }
CHK(f, LUA_VNUMFLT) CHK(i, LUA_VNUMINT) CHK(t, ctb(LUA_VTABLE))

/* a slot that has an integer or a float, as a float operand */
T2_STENCIL(ldn_7) {
  TValue *v_ = JIT_vRA;
  if (jit_likely(ttisfloat(v_))) { F(7) = fltvalue(v_); T2_NEXT(); }
  if (jit_unlikely(!ttisinteger(v_)) && !JIT_MUTATED("t2.ldn.tag")) T2_GOTO(X0);
  F(7) = cast_num(ivalue(v_)); T2_NEXT();
}


/* back-edge trap poll (I5): with hooks, leave through X0 (write-back,
   then the interpreter at the loop head) */
T2_STENCIL(poll) {
  if (jit_unlikely(JIT_ISNZ(ci->u.l.trap)) && !JIT_MUTATED("t2.jmp.poll")) {
    if (jit_likely(L->hookmask == 0)) ci->u.l.trap = 0;
    else T2_GOTO(X0);
  }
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
  I(i) = intop(+, I(i), ivalue(JIT_vRB));  \
  if (jit_unlikely(JIT_ISNZ(ci->u.l.trap)) &&  \
      !JIT_MUTATED("t2.for.poll")) goto trap;  \
 count:  \
  JIT_DECJNZ(I(c), loop);  \
  I(i) = intop(-, I(i), ivalue(JIT_vRB));  \
  I(c) = 0;  \
  T2_NEXT();  \
 loop: ;  \
  T2_GOTO(TARGET);  \
 trap:  \
  __asm__ volatile ("");  /* (or GCC merges the two tests) */  \
  if (I(c) == 0) goto count;  \
  if (jit_likely(L->hookmask == 0)) { ci->u.l.trap = 0; goto count; }  \
  I(c) = l_castU2S(l_castS2U(I(c)) - 1u);  \
  T2_GOTO(X0); }
#define FORLOOP_C(M,c,a,b,d,e)	M(x,c,a) M(x,c,b) M(x,c,d) M(x,c,e)

FORLOOP_C(FORLOOP_CX, 0, 1,2,3,4) FORLOOP_C(FORLOOP_CX, 1, 0,2,3,4)
FORLOOP_C(FORLOOP_CX, 2, 0,1,3,4) FORLOOP_C(FORLOOP_CX, 3, 0,1,2,4)
FORLOOP_C(FORLOOP_CX, 4, 0,1,2,3)

/* the same with the count in its slot RA, and the index in Ix or (m) in its
   slot, the one after the step */
#define FORLOOPM(nm,X)  \
T2_STENCIL(forloopm_##nm) {  \
  lua_Unsigned n_ = l_castS2U(ivalue(JIT_vRA));  \
  if (jit_unlikely(n_ == 0)) T2_NEXT();  \
  JIT_vRA->value_.i = l_castU2S(n_ - 1u);  \
  X = intop(+, X, ivalue(JIT_vRB));  \
  if (jit_unlikely(JIT_ISNZ(ci->u.l.trap)) &&  \
      !JIT_MUTATED("t2.form.poll")) {  \
    if (jit_likely(L->hookmask == 0)) ci->u.l.trap = 0;  \
    else T2_GOTO(X0);  \
  }  \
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
** registers.  T2_INFRAME: 'v' is in this thread's stack at or above
** 'base' (the running frame: no frame is above it while a region runs;
** a closed upvalue, or one into another thread's stack, is never there).
**   tr_upok: an upvalue of the running closure does not point there.
*/
#define T2_INFRAME(v)	((char *)(v) >= (char *)s2v(base) +  \
                                       (JIT_MUTATED("t2.upv.base") ? 1 : 0) &&  \
                         (char *)(v) < (char *)s2v(L->stack_last.p + EXTRA_STACK))
T2_STENCIL(tr_upok) {
  if (jit_unlikely(T2_INFRAME(JIT_UPVAL()->v.p)) && !JIT_MUTATED("t2.upv.ok"))
    T2_GOTO(X0);
  T2_NEXT(); }
T2_STENCIL(tr_movup) { setobj(L, JIT_vRA, JIT_UPVAL()->v.p); T2_NEXT(); }

/* upvalue B of the inlined callee, the Lua closure in slot RB */
#define T2_UPVC	(clLvalue(JIT_vRB)->upvals[JIT_U32(B)]->v.p)
#define T2_UPVOK(v,mut)  \
  if (jit_unlikely(T2_INFRAME(v)) && !JIT_MUTATED(mut)) T2_GOTO(X0);
T2_STENCIL(t2_upm_c) {
  TValue *v_ = T2_UPVC;
  T2_UPVOK(v_, "t2.upv.cframe")
  setobj2s(L, JIT_RA, v_); T2_NEXT(); }
#define UPC_D(t,R,d,fld,tag)  \
T2_STENCIL(t2_up##t##_c_##d) {  \
  TValue *v_ = T2_UPVC;  \
  T2_UPVOK(v_, "t2.upv.cframe")  \
  if (jit_unlikely(rawtt(v_) != (tag)) && !JIT_MUTATED("t2.upval.tag")) T2_GOTO(X0);  \
  R(d) = v_->value_.fld; T2_NEXT(); }
#define UPFC_D(x,d)	UPC_D(f, F, d, n, LUA_VNUMFLT)
#define UPIC_D(x,d)	UPC_D(i, I, d, i, LUA_VNUMINT)

T2_ID(UPIC_D, x)
T2_FD(UPFC_D, x)

/* that upvalue := slot RA (when it needs a barrier tier 1 stores), or Id, Fd */
T2_STENCIL(t2_setupm) {
  UpVal *uv = clLvalue(JIT_vRB)->upvals[JIT_U32(B)];
  TValue *v = uv->v.p, *ra = JIT_vRA;
  T2_UPVOK(v, "t2.upv.csetm")
  if (iscollectable(ra) && isblack(uv) && iswhite(gcvalue(ra)) &&
      !JIT_MUTATED("t2.upv.cbarrier")) T2_GOTO(X0);
  setobj(L, v, ra); T2_NEXT(); }
#define SUPC_D(t,R,d,fld,tag)  \
T2_STENCIL(t2_setup##t##_##d) {  \
  TValue *v = T2_UPVC;  \
  T2_UPVOK(v, "t2.upv.cset")  \
  v->value_.fld = R(d); settt_(v, tag); T2_NEXT(); }
#define SUPFC_D(x,d)	SUPC_D(f, F, d, n, LUA_VNUMFLT)
#define SUPIC_D(x,d)	SUPC_D(i, I, d, i, LUA_VNUMINT)

T2_ID(SUPIC_D, x)
T2_FD(SUPFC_D, x)

/*
** Builtins.  t2_chkfn: the light C function in slot RA is the one at PC0.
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
  if (jit_unlikely(!T2_ISFN(JIT_vRA, JIT_U64(PC0))) &&
      !JIT_MUTATED("t2.bi.fn")) T2_GOTO(X0);
  T2_NEXT(); }
typedef lua_Number (*T2Fn1) (lua_Number);
typedef lua_Number (*T2Fn2) (lua_Number, lua_Number);
#define FDEAD(k,n)	if ((n) >= (k)) __asm__("# F" #n : "=" JIT_FREG(F(n)));
#define FCALLK(name,k,call)  \
T2_STENCIL(name##_##k) {  \
  F(7) = call;  \
  FDEAD(k,0) FDEAD(k,1) FDEAD(k,2) FDEAD(k,3) FDEAD(k,4) FDEAD(k,5) FDEAD(k,6)  \
  T2_NEXT(); }
#define FCALL(x,k)  \
  FCALLK(t2_fcall1, k, ((T2Fn1)JIT_U64(PC0))(F(7)))  \
  FCALLK(t2_fcall2, k, ((T2Fn2)JIT_U64(PC0))(F(7), F(6)))
T2_FD(FCALL, x)
FCALLK(t2_fcall1, 7, ((T2Fn1)JIT_U64(PC0))(F(7)))
/* OP_CLOSE of slot RA with nothing to close */
T2_STENCIL(tr_noclose) {
  StkId ra = JIT_RA;
  if (jit_unlikely(L->tbclist.p >= ra) && !JIT_MUTATED("t2.close.tbc")) T2_GOTO(X0);
  if (jit_unlikely(L->openupval != NULL && uplevel(L->openupval) >= ra) &&
      !JIT_MUTATED("t2.close.upval")) T2_GOTO(X0);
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
#define T2_MIXMM(name,a,b,x,y)  \
T2_STENCIL(name) {  \
  StkId ra = JIT_RA;  \
  const TValue *v = s2v(ra + 1), *w = s2v(ra + 2);  \
  lua_Number nv, nw;  \
  T2_MIXNUM(nv, v)  \
  T2_MIXNUM(nw, w)  \
  if (luai_numlt(x, y) || (jit_unlikely(nv == nw) && t2_lttie(a, b, nv))) v = w;  \
  setobj(L, s2v(ra), v);  \
  setobj(L, s2v(ra + 3), v);  \
  T2_NEXT(); }
T2_MIXMM(tr_mixmin, w, v, nw, nv)
T2_MIXMM(tr_mixmax, v, w, nv, nw)
/* the top after an open call: the slot after its only result */
T2_STENCIL(tr_settop) { L->top.p = JIT_RA; T2_NEXT(); }
/* R[A] := the C function PC0 */
T2_STENCIL(tr_setfn) {
  TValue *v = JIT_vRA;
  v->value_.f = (lua_CFunction)JIT_U64(PC0); settt_(v, LUA_VLCF);
  T2_NEXT(); }
/* slot RA is not false (assert) */
T2_STENCIL(tr_true) {
  if (jit_unlikely(l_isfalse(JIT_vRA)) && !JIT_MUTATED("t2.bi.true"))
    T2_GOTO(X0);
  T2_NEXT(); }
/* R[A] := the string key PC0 of the table in the upvalue UVB of the inlined
   callee, the Lua closure in slot RB; B, C: its node, as in the baked accesses
   (ljit_s_tm.c) */
T2_STENCIL(tr_getglob) {
  const TValue *v = (*(UpVal **)JIT_PLUS(clLvalue(JIT_vRB), UVB))->v.p;
  const Node *n;
  T2_UPVOK(v, "t2.glob.cframe")
  if (jit_unlikely(!ttistable(v)) && !JIT_MUTATED("t2.glob.table")) T2_GOTO(X0);
  if (jit_unlikely(hvalue(v)->lsizenode != JIT_U32(C)) &&
      !JIT_MUTATED("t2.glob.size")) T2_GOTO(X0);
  n = (const Node *)((char *)hvalue(v)->node + JIT_U32(B));
  if (jit_unlikely(keyval(n).gc != (GCObject *)JIT_U64(PC0) || !keyisshrstr(n)) &&
      !JIT_MUTATED("t2.glob.key")) T2_GOTO(X0);
  if (jit_unlikely(isempty(gval(n))) && !JIT_MUTATED("t2.glob.nil")) T2_GOTO(X0);
  setobj2s(L, JIT_RA, gval(n));
  T2_NEXT(); }
/* R[A] := the C function PC0, if that is what the key K[1] has in the table that
   the key K[0] has in the table in upvalue UVB; B, C: the node of the first key,
   A, CALLST: of the second.  (libc: the upvalue is one of the inlined callee, the
   Lua closure in slot RB) */
#define T2_LIBNODE(n,t,size,off,key,mut)  \
  if (jit_unlikely((t)->lsizenode != (size)) && !JIT_MUTATED(mut "size"))  \
    T2_GOTO(X0);  \
  n = (const Node *)((char *)(t)->node + (off));  \
  if (jit_unlikely(keyval(n).gc != (key) || !keyisshrstr(n)) &&  \
      !JIT_MUTATED(mut "key")) T2_GOTO(X0);
#define T2_LIBFN(name,up)  \
T2_STENCIL(name) {  \
  const TValue *v = (up)->v.p;  \
  GCObject *const *k = (GCObject *const *)(const void *)&JIT_DATA(KC);  \
  const Node *n;  \
  TValue *ra = JIT_vRA;  \
  T2_UPVOK(v, "t2.lib.frame")  \
  if (jit_unlikely(!ttistable(v)) && !JIT_MUTATED("t2.lib.table")) T2_GOTO(X0);  \
  T2_LIBNODE(n, hvalue(v), JIT_U32(C), JIT_U32(B), k[0], "t2.lib.")  \
  if (jit_unlikely(!ttistable(gval(n))) && !JIT_MUTATED("t2.lib.table2"))  \
    T2_GOTO(X0);  \
  T2_LIBNODE(n, hvalue(gval(n)), JIT_U32(CALLST), JIT_U32(A), k[1], "t2.lib.f")  \
  if (jit_unlikely(!ttislcf(gval(n)) ||  \
                   fvalue(gval(n)) != (lua_CFunction)JIT_U64(PC0)) &&  \
      !JIT_MUTATED("t2.lib.fn")) T2_GOTO(X0);  \
  ra->value_.f = (lua_CFunction)JIT_U64(PC0); settt_(ra, LUA_VLCF);  \
  T2_NEXT(); }
T2_LIBFN(tr_lib, JIT_UPVAL())
T2_LIBFN(tr_libc, *(UpVal **)JIT_PLUS(clLvalue(JIT_vRB), UVB))
/*
** Inlined calls.  tr_room_<d>: the region is still valid (PC1: its 'entry',
** cleared when a Proto it inlined is freed; the address may be another
** Proto's by now), and real calls, 'd' deep, would neither allocate a CallInfo
** nor grow the stack (B: bytes).  It holds until the next bridge.
*/
#define T2_NOCI1	(ci->next == NULL)
#define T2_NOCI2	(T2_NOCI1 || ci->next->next == NULL)
#define T2_NOCI3	(T2_NOCI2 || ci->next->next->next == NULL)
#define T2_NOCI4	(T2_NOCI3 || ci->next->next->next->next == NULL)
#define TR_ROOM_(name,d,more)  \
T2_STENCIL(name##_##d) {  \
  if (jit_unlikely(*(void *const *)JIT_U64(PC1) == NULL)) T2_GOTO(X1);  \
  if (jit_unlikely(T2_NOCI##d) && !JIT_MUTATED("t2.room.ci")) T2_GOTO(X1);  \
  if (jit_unlikely((size_t)((char *)L->stack_last.p - (char *)base) <=  \
                   (size_t)JIT_U32(B)) &&  \
      !JIT_MUTATED("t2.room.stack")) T2_GOTO(X1);  \
  more T2_NEXT(); }
/* tr_roomc_<d>: and the C calls that 'd' metamethods count as */
#define TR_ROOM(d)  \
  TR_ROOM_(tr_room, d, )  \
  TR_ROOM_(tr_roomc, d,  \
    if (jit_unlikely(getCcalls(L) + 4 >= LUAI_MAXCCALLS) &&  \
        !JIT_MUTATED("t2.room.ccalls")) T2_GOTO(X1);)
TR_ROOM(1) TR_ROOM(2) TR_ROOM(3)
#define T2_ROOM(d)  \
T2_STENCIL(t2_room_##d) {  \
  if (jit_unlikely(T2_NOCI##d) && !JIT_MUTATED("t2.bi.ci")) T2_GOTO(X0);  \
  if (jit_unlikely(getCcalls(L) + 1 >= LUAI_MAXCCALLS) &&  \
      !JIT_MUTATED("t2.bi.ccalls")) T2_GOTO(X0);  /* (iterators) */  \
  if (jit_unlikely((size_t)((char *)L->stack_last.p - (char *)base) <=  \
                   (size_t)JIT_U32(A)) && !JIT_MUTATED("t2.bi.stack"))  \
    T2_GOTO(X0);  \
  T2_NEXT(); }
T2_ROOM(1) T2_ROOM(2) T2_ROOM(3) T2_ROOM(4)
/* R[A] is a closure of the Proto PC0 (tr_chkfnu: the upvalue is) */
#define T2_ISCL(v)	(ttisLclosure(v) &&  \
	(uint64_t)(uintptr_t)clLvalue(v)->p == JIT_U64(PC0))
T2_STENCIL(tr_chkfn) {
  if (jit_unlikely(!T2_ISCL(JIT_vRA)) && !JIT_MUTATED("t2.call.fn")) T2_GOTO(X0);
  T2_NEXT(); }
T2_STENCIL(tr_isfn) {  /* (one of several: to its code) */
  if (T2_ISCL(JIT_vRA) || JIT_MUTATED("t2.call.isfn")) T2_GOTO(TARGET);
  T2_NEXT(); }
T2_STENCIL(tr_chkfnu) {  /* (which is no slot of the running frame) */
  if (jit_unlikely(!T2_ISCL(JIT_UPVAL()->v.p)) && !JIT_MUTATED("t2.call.fnu"))
    T2_GOTO(X0);
  T2_NEXT(); }
/* R[A] is the closure PC1, of the Proto PC0 (its address may be another's by
   now); := that closure */
T2_STENCIL(tr_chkcl) {
  const TValue *v = JIT_vRA;
  if (jit_unlikely(!ttisLclosure(v) ||
                   (uint64_t)(uintptr_t)gcvalue(v) != JIT_U64(PC1) ||
                   (uint64_t)(uintptr_t)clLvalue(v)->p != JIT_U64(PC0)) &&
      !JIT_MUTATED("t2.method.cl")) T2_GOTO(X0);
  T2_NEXT(); }
T2_STENCIL(tr_setcl) {
  TValue *v = JIT_vRA;
  v->value_.gc = (GCObject *)JIT_U64(PC1); settt_(v, ctb(LUA_VLCL));
  T2_NEXT(); }
/* the '__index' function, of Proto PC0, of the table in slot RB, which does not
   have the string PC1; B, C: the node of '__index' in the metatable, as in
   the baked accesses (ljit_s_tm.c).  To slot RA, and the key two slots on */
T2_STENCIL(tr_mmindex) {
  const TValue *o = JIT_vRB;
  GCObject *key = (GCObject *)JIT_U64(PC1);
  const Table *mt;
  const Node *n;
  StkId ra = JIT_RA;
  if (jit_unlikely(!ttistable(o)) && !JIT_MUTATED("t2.mm.table")) T2_GOTO(X0);
  n = gnode(hvalue(o), lmod(gco2ts(key)->hash, sizenode(hvalue(o))));
  for (;;) {
    int nx = gnext(n);
    if (jit_unlikely(keyval(n).gc == key) && keyisshrstr(n) &&
        !isempty(gval(n)) && !JIT_MUTATED("t2.mm.key")) T2_GOTO(X0);
    if (nx == 0) break;
    n += nx;
  }
  mt = hvalue(o)->metatable;
  if (jit_unlikely(mt == NULL) && !JIT_MUTATED("t2.mm.nomt")) T2_GOTO(X0);
  if (jit_unlikely(mt->lsizenode != JIT_U32(C)) && !JIT_MUTATED("t2.mm.size"))
    T2_GOTO(X0);
  n = (const Node *)((char *)mt->node + JIT_U32(B));
  if (jit_unlikely(keyval(n).gc != obj2gco(G(L)->tmname[TM_INDEX])) &&
      !JIT_MUTATED("t2.mm.event")) T2_GOTO(X0);
  o = gval(n);
  if (jit_unlikely(!T2_ISCL(o)) && !JIT_MUTATED("t2.mm.fn")) T2_GOTO(X0);
  s2v(ra)->value_.gc = o->value_.gc; settt_(s2v(ra), ctb(LUA_VLCL));
  s2v(ra + 2)->value_.gc = key; settt_(s2v(ra + 2), ctb(LUA_VSHRSTR));
  T2_NEXT(); }
/* is the value in slot RA of type A?  TARGET if it is not, or if it is */
T2_STENCIL(tr_typeis) {
  if (ttype(JIT_vRA) != (int)JIT_U32(A)) T2_GOTO(TARGET);
  T2_NEXT(); }
T2_STENCIL(tr_typeisnt) {
  if (ttype(JIT_vRA) == (int)JIT_U32(A)) T2_GOTO(TARGET);
  T2_NEXT(); }
T2_STENCIL(tr_nil) { setnilvalue(JIT_vRA); T2_NEXT(); }

/* operators: the metamethod named PC1, of Proto PC0, of the table in slot RB
   (operv: RB has the metatable itself); B, C: its node, as above.  To slot RA */
#define T2_OPER(name,get)  \
T2_STENCIL(name) {  \
  const TValue *o = JIT_vRB;  \
  const Table *mt;  \
  const Node *n;  \
  TValue *ra = JIT_vRA;  \
  get  \
  if (jit_unlikely(mt->lsizenode != JIT_U32(C)) && !JIT_MUTATED("t2.op.size"))  \
    T2_GOTO(X0);  \
  n = (const Node *)((char *)mt->node + JIT_U32(B));  \
  if (jit_unlikely(keyval(n).gc != (GCObject *)JIT_U64(PC1) ||  \
                   !keyisshrstr(n)) && !JIT_MUTATED("t2.op.event")) T2_GOTO(X0);  \
  o = gval(n);  \
  if (jit_unlikely(!T2_ISCL(o)) && !JIT_MUTATED("t2.op.fn")) T2_GOTO(X0);  \
  ra->value_.gc = o->value_.gc; settt_(ra, ctb(LUA_VLCL));  \
  T2_NEXT(); }
T2_OPER(tr_oper,
  if (jit_unlikely(!ttistable(o)) && !JIT_MUTATED("t2.op.table")) T2_GOTO(X0);
  mt = hvalue(o)->metatable;
  if (jit_unlikely(mt == NULL) && !JIT_MUTATED("t2.op.nomt")) T2_GOTO(X0);)
T2_OPER(tr_operv, mt = hvalue(o);)
/* numbers have no metatable (isnum: and slot RA is one) */
#define T2_NUMMT  \
  if (jit_unlikely(G(L)->mt[LUA_TNUMBER] != NULL) && !JIT_MUTATED("t2.op.nummt"))  \
    T2_GOTO(X0);
T2_STENCIL(tr_nummt) { T2_NUMMT T2_NEXT(); }
T2_STENCIL(tr_isnum) {
  if (jit_unlikely(!ttisnumber(JIT_vRA)) && !JIT_MUTATED("t2.op.num")) T2_GOTO(X0);
  T2_NUMMT T2_NEXT(); }

/*
** Virtual tables (ljit_r_virt.h).
*/
/* slot RA := the constant at PC0 */
T2_STENCIL(tr_setk) {
  TValue *v = JIT_vRA;
  const TValue *k = (const TValue *)JIT_U64(PC0);
  setobj(L, v, k); T2_NEXT(); }
T2_STENCIL(tr_notnil) {
  if (jit_unlikely(ttisnil(JIT_vRA)) && !JIT_MUTATED("t2.virt.nil")) T2_GOTO(X0);
  T2_NEXT(); }
/* a metatable that the collector does not care for: neither '__gc' nor '__mode'
   (bits that luaT_gettm sets) */
#define T2_PLAINMT(v)  \
  if (jit_unlikely(!ttistable(v) ||  \
      (~hvalue(v)->flags & (1u << TM_GC | 1u << TM_MODE)) != 0) &&  \
      !JIT_MUTATED("t2.virt.mt")) T2_GOTO(X0);
T2_STENCIL(tr_mtok) { const TValue *v = JIT_vRA; T2_PLAINMT(v) T2_NEXT(); }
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
/* slot RA := the string key PC0 of the '__index' table of the metatable in slot
   RB.  B, C: the node of '__index'; A, CALLST: that of the key */
#define T2_VNODE(n,h,sz,off,k)  \
  if (jit_unlikely((h)->lsizenode != (sz)) && !JIT_MUTATED("t2.virt.size"))  \
    T2_GOTO(X0);  \
  n = (const Node *)((char *)(h)->node + (off));  \
  if (jit_unlikely(keyval(n).gc != (k) || !keyisshrstr(n)) &&  \
      !JIT_MUTATED("t2.virt.key")) T2_GOTO(X0);
T2_STENCIL(tr_vmethod) {
  const Table *h = hvalue(JIT_vRB);
  const Node *n;
  TValue *ra = JIT_vRA;
  T2_VNODE(n, h, JIT_U32(C), JIT_U32(B), obj2gco(G(L)->tmname[TM_INDEX]))
  if (jit_unlikely(!ttistable(gval(n))) && !JIT_MUTATED("t2.virt.index")) T2_GOTO(X0);
  h = hvalue(gval(n));
  T2_VNODE(n, h, JIT_U32(CALLST), JIT_U32(A), (GCObject *)JIT_U64(PC0))
  if (jit_unlikely(isempty(gval(n))) && !JIT_MUTATED("t2.virt.empty")) T2_GOTO(X0);
  setobj(L, ra, gval(n));
  T2_NEXT(); }
T2_STENCIL(tr_gcdue) {
  if (jit_unlikely(G(L)->GCdebt <= 0) && !JIT_MUTATED("t2.virt.gc")) T2_GOTO(X0);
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
  for (c = ci; c != NULL; c = c->previous) if (isLua(c)) c->u.l.trap = 1; })
T2_FORCE(tr_exit, 1, )
#endif

/* }====================================================== */


/*
** {======================================================
** Tier-1 ABI: back-edges that enter regions, deopt counting
** =======================================================
*/

LUAJ_HELPER void *luaJ_h_t2enter (lua_State *L, CallInfo *ci, JitT2Ref *r)
                                  LUAJ_COLD;
/* out-of-line probe of a region candidate: the TARGET holes of its
   tier-1 back-edge (JMP__back, FORLOOP, ...: after their trap poll) come
   here until the loop is rejected for good (luaJ_t2_unprobe).  Enter the
   region of T2REF, or continue at TARGET (the generic head) */
JIT_STENCIL(t2_probe) {
  JitT2Ref *r = (JitT2Ref *)JIT_U64(T2REF);
  void *e = r->entry;
  if (jit_likely(e != NULL)) JIT_JUMP(e);
  if (r->state == T2S_NEW) {
    e = luaJ_h_t2enter(L, ci, r);
    if (e != NULL) JIT_JUMP(e);
  }
  JIT_GOTO(TARGET);
}

/* a type guard failed (PC1: its TRGuard, ljit_r_tr.c); all registers are
   already in their slots: on in the version made for it, if there is one (or
   is now), else in tier 1 */
struct TRGuard;
LUAJ_HELPER void *luaJ_h_trdeopt (lua_State *L, CallInfo *ci,
                                  struct TRGuard *g);
JIT_STENCIL(tr_deopt) {
  void *e = *(void **)JIT_U64(PC1);  /* 'to' */
  if (jit_likely(e != NULL)) JIT_JUMP(e);
  e = luaJ_h_trdeopt(L, ci, (struct TRGuard *)JIT_U64(PC1));
  if (e != NULL) JIT_JUMP(e);
  JIT_GOTO(TARGET);
}

/* a virtual table is made in slot RA (PC0: its VTpl); all registers are in
   their slots */
LUAJ_HELPER void luaJ_h_real (lua_State *L, StkId base, StkId ra, void *d);
JIT_STENCIL(tr_real) {
  luaJ_h_real(L, base, JIT_RA, (void *)JIT_U64(PC0));
  JIT_NEXT();
}
/* at an exit to the instruction before PC0, after that; A: it uses L->top.
   X0: a hook is set by now */
LUAJ_HELPER void luaJ_h_gcstep (lua_State *L, CallInfo *ci,
                                const Instruction *pc, int top);
LUAJ_HELPER void luaJ_h_moreroom (lua_State *L, CallInfo *ci,
                                  const Instruction *pc, int top, int need);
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
                  (int)JIT_U32(CALLST));
  JIT_RELOADBASE();
  JIT_POLL(X0);
  JIT_NEXT();
}

/* frames of inlined calls, made real for a bridge or an exit in the
   callee: RB: its R[0] from the caller's (bytes), A: its frame size in
   bytes, CALLST: callstatus, PC0: the caller's savedpc, PC1: where the CALL
   returns to in tier 1 */
#define TR_PUSH(st)  \
  CallInfo *nci = ci->next;  \
  lua_assert(nci != NULL);  /* (tr_room; frames in use are not freed) */  \
  ci->u.l.savedpc = (const Instruction *)JIT_U64(PC0);  \
  ci->u.l.jitret = (void *)JIT_U64(PC1);  \
  base = (StkId)((char *)base + JIT_U32(RB));  \
  nci->func.p = base - 1;  \
  nci->callstatus = (l_uint32)(st);  \
  nci->top.p = (StkId)((char *)base + JIT_U32(A));  \
  L->ci = nci; ci = nci;
JIT_STENCIL(tr_push) { TR_PUSH(JIT_U32(CALLST)) JIT_NEXT(); }
/* that of an '__index' function, as 'luaJ_mmframe' makes it (PC1: its 'jitret';
   one result); the caller goes on in tier 1, at CALLST from its 'jit_entry' */
#define TR_PUSHMM(name,st)  \
JIT_STENCIL(name) {  \
  ci->u2.nres = (int)JIT_U32(CALLST);  \
  if (!JIT_MUTATED("t2.mm.count")) L->nCcalls++;  \
  TR_PUSH(st)  \
  JIT_NEXT();  \
}
TR_PUSHMM(tr_pushmm, 1 + 1)
TR_PUSHMM(tr_pushmt, (1 + 1) | CIST_TAIL)  /* (after a tail call) */
JIT_STENCIL(tr_pop) {
  ci = ci->previous; L->ci = ci;
  base = (StkId)((char *)base - JIT_U32(RB));
  JIT_NEXT();
}

/* }====================================================== */
