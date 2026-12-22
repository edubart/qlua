/*
** $Id: ljit_s_t2.c $
** Copy-and-patch JIT: tier-2 stencils (register-cached numeric loops)
** See Copyright Notice in lua.h
**
** Tier-2 stencils pass a register file along the chain as extra
** preserve_none arguments: integers I0..I2 in r15/rdi/rsi (arguments)
** and I3/I4 in rbx/rbp (global register variables, callee-saved for the
** SysV helpers), floats F0..F7 in xmm0..xmm7.  The emitter allocates
** I0..I4 and F0..F6; F7 is its scratch: only the destination of an
** integer-to-float conversion (t2_fcvt_7_<i>) and the source of a float
** operation that follows it.  L, ci and base stay in r12/r13/r14, so a tier-2 stencil can
** tail-call any tier-1 code (the extra registers are then dead) and a
** tier-1 stencil can jump to a region entry (which loads the registers).
**
** Names (the compiler in ljit_r_t2.c builds them with snprintf):
**   t2_fop_<op>_<d>_<s>  Fd = Fd op Fs   op: add sub mul div rsub rdiv
**     radd rmul (Fd = Fs op Fd; register sources F0..F6 only)
**   t2_fop_<op>_<d>_k    Fd = Fd op K    (K: 8-byte constant, hole KC)
**   t2_fmov_<d>_<s|k>, t2_fneg_<d>, t2_fcvt_<d>_<i> (Fd = (double)Ii)
**   t2_iop_<op>_<d>_<s|k> Id = Id op Is   op: add sub rsub mul band bor bxor
**   t2_imov_<d>_<s|k>, t2_ineg_<d>
**     (also mod rmod idiv ridiv; t2_idivchk_<s>: X0 for divisors 0, -1)
**   t2_fcmp_<c>_<a>_<b>, t2_icmp_<c>_<a>_<b>  a, b: register or k;
**     c: lt le eq (TARGET when true) and nlt nle neq (TARGET when false)
**   t2_ldf_<d>, t2_ldi_<d>  guard the tag of slot RA and load (X0 fails)
**   t2_stf_<d>, t2_sti_<d>  write slot RA (value + tag)
**   slot-homed pairs (t2spill): t2_lmi_<d>, t2_lmf_<d> load slot RA's
**     payload unchecked; t2_spi_<d>, t2_spf_<d> store value + tag;
**     t2_iop_<op>_4_m (I4 op= slot RA), t2_icmp_<c>_4_m, t2_fcmp_<c>_6_m
**     (scratch vs slot RA); F7 is also a source of radd/rmul
**   t2_poll, t2_jmp, t2_forloop_<c>_<x>, t2_fforloop_<x>, t2_test[n]
** Tier-1 ABI: t2_probe (back-edges that enter regions), t2_deopt (count,
**   then TARGET).
*/

#define ljit_s_t2_c

#include "ljit_stencil.h"
#include "ljit_t2.h"


/* registers I3/I4: reserved in this file; preserved by SysV helpers */
register lua_Integer i3 __asm__("rbx");
register lua_Integer i4 __asm__("rbp");

#define T2_PARAMS	lua_State *L, CallInfo *ci, StkId base,  \
	lua_Integer i0, lua_Integer i1, lua_Integer i2,  \
	lua_Number f0, lua_Number f1, lua_Number f2, lua_Number f3,  \
	lua_Number f4, lua_Number f5, lua_Number f6, lua_Number f7
#define T2_ARGS	L, ci, base, i0, i1, i2, f0, f1, f2, f3, f4, f5, f6, f7

/* the code holes, seen with the tier-2 signature */
extern JIT_PN uintptr_t t2h_CONT (T2_PARAMS) __asm__("_JIT_CONT");
extern JIT_PN uintptr_t t2h_TARGET (T2_PARAMS) __asm__("_JIT_TARGET");
extern JIT_PN uintptr_t t2h_X0 (T2_PARAMS) __asm__("_JIT_X0");
extern JIT_PN uintptr_t t2h_X1 (T2_PARAMS) __asm__("_JIT_X1");

#define T2_STENCIL(name)	JIT_PN uintptr_t jit_st_t2_##name (T2_PARAMS)
#define T2_NEXT()	JIT_MUSTTAIL return t2h_CONT(T2_ARGS)
#define T2_GOTO(h)	JIT_MUSTTAIL return t2h_##h(T2_ARGS)

/* 8-byte constant of the region's pool */
#define T2_KF	(*(const lua_Number *)&JIT_DATA(KC))
#define T2_KI	(*(const lua_Integer *)&JIT_DATA(KC))

#define F(n)	f##n
#define I(n)	i##n


/* iterators over the allocated register numbers (F7: see above) */
#define T2_FD(M,a)	M(a,0) M(a,1) M(a,2) M(a,3) M(a,4) M(a,5) M(a,6)
#define T2_FS(M,a,d)	M(a,d,0) M(a,d,1) M(a,d,2) M(a,d,3) M(a,d,4)  \
			M(a,d,5) M(a,d,6)
#define T2_ID(M,a)	M(a,0) M(a,1) M(a,2) M(a,3) M(a,4)
#define T2_IS(M,a,d)	M(a,d,0) M(a,d,1) M(a,d,2) M(a,d,3) M(a,d,4)
#define T2_FI(M,a,d)	M(a,d,0) M(a,d,1) M(a,d,2) M(a,d,3) M(a,d,4)


/*
** {======================================================
** Float operations
** =======================================================
*/

#define FX_add(a,b)	luai_numadd(L, a, b)
#define FX_sub(a,b)	luai_numsub(L, a, b)
#define FX_mul(a,b)	luai_nummul(L, a, b)
#define FX_div(a,b)	luai_numdiv(L, a, b)
#define FX_rsub(a,b)	luai_numsub(L, b, a)
#define FX_rdiv(a,b)	luai_numdiv(L, b, a)
#define FX_radd(a,b)	luai_numadd(L, b, a)
#define FX_rmul(a,b)	luai_nummul(L, b, a)

#define FOP_DS(op,d,s)  \
T2_STENCIL(fop_##op##_##d##_##s) { F(d) = FX_##op(F(d), F(s)); T2_NEXT(); }
#define FOP_D(op,d)  T2_FS(FOP_DS, op, d) FOP_DS(op, d, 7)  \
T2_STENCIL(fop_##op##_##d##_k) { F(d) = FX_##op(F(d), T2_KF); T2_NEXT(); }

T2_FD(FOP_D, add)
T2_FD(FOP_D, sub)
T2_FD(FOP_D, mul)
T2_FD(FOP_D, div)
T2_FD(FOP_D, rsub)
T2_FD(FOP_D, rdiv)
/* radd/rmul: only register sources (a constant is never a NaN); F7
   holds a slot-homed float loaded by t2_lmf_7 */
#define FOPR_D(op,d)	T2_FS(FOP_DS, op, d) FOP_DS(op, d, 7)
T2_FD(FOPR_D, radd)
T2_FD(FOPR_D, rmul)

#define FMOV_DS(x,d,s)  \
T2_STENCIL(fmov_##d##_##s) { F(d) = F(s); T2_NEXT(); }
#define FMOV_D(x,d)  T2_FS(FMOV_DS, x, d)  \
T2_STENCIL(fmov_##d##_k) { F(d) = T2_KF; T2_NEXT(); }  \
T2_STENCIL(fneg_##d) { F(d) = luai_numunm(L, F(d)); T2_NEXT(); }

T2_FD(FMOV_D, x)

#define FCVT_DI(x,d,i)  \
T2_STENCIL(fcvt_##d##_##i) { F(d) = cast_num(I(i)); T2_NEXT(); }
#define FCVT_D(x,d)	T2_FI(FCVT_DI, x, d)

T2_FD(FCVT_D, x)
FCVT_D(x, 7)

/* builtins (t2bi): math.sqrt and math.abs of a float, in place */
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
#define IX_rsub(a,b)	intop(-, b, a)
#define IX_mul(a,b)	intop(*, a, b)
#define IX_band(a,b)	intop(&, a, b)
#define IX_bor(a,b)	intop(|, a, b)
#define IX_bxor(a,b)	intop(^, a, b)

/* luaV_shiftl (lvm.c) */
static inline __attribute__((always_inline))
lua_Integer t2_shiftl (lua_Integer x, lua_Integer y) {
  if (y < 0) {
    if (y <= -l_numbits(lua_Integer)) return 0;
    else return intop(>>, x, -y);
  }
  else {
    if (y >= l_numbits(lua_Integer)) return 0;
    else return intop(<<, x, y);
  }
}
#define IX_shl(a,b)	t2_shiftl(a, b)
#define IX_shr(a,b)	t2_shiftl(a, intop(-, 0, b))
#define IX_rshl(a,b)	t2_shiftl(b, a)
#define IX_rshr(a,b)	t2_shiftl(b, intop(-, 0, a))

#define IOP_DS(op,d,s)  \
T2_STENCIL(iop_##op##_##d##_##s) { I(d) = IX_##op(I(d), I(s)); T2_NEXT(); }
#define IOP_D(op,d)  T2_IS(IOP_DS, op, d)  \
T2_STENCIL(iop_##op##_##d##_k) { I(d) = IX_##op(I(d), T2_KI); T2_NEXT(); }

T2_ID(IOP_D, add)
T2_ID(IOP_D, sub)
T2_ID(IOP_D, rsub)
T2_ID(IOP_D, mul)
T2_ID(IOP_D, band)
T2_ID(IOP_D, bor)
T2_ID(IOP_D, bxor)
T2_ID(IOP_D, shl)
T2_ID(IOP_D, shr)
T2_ID(IOP_D, rshl)
T2_ID(IOP_D, rshr)

#define IMOV_DS(x,d,s)  \
T2_STENCIL(imov_##d##_##s) { I(d) = I(s); T2_NEXT(); }
#define IMOV_D(x,d)  T2_IS(IMOV_DS, x, d)  \
T2_STENCIL(imov_##d##_k) { I(d) = T2_KI; T2_NEXT(); }  \
T2_STENCIL(ineg_##d) { I(d) = intop(-, 0, I(d)); T2_NEXT(); }

T2_ID(IMOV_D, x)


/* luaV_mod / luaV_idiv (lvm.c) for divisors other than 0 and -1 */
static inline __attribute__((always_inline))
lua_Integer t2_mod (lua_Integer m, lua_Integer n) {
  lua_Integer r = m % n;
  if (r != 0 && (r ^ n) < 0)
    r += n;
  return r;
}

static inline __attribute__((always_inline))
lua_Integer t2_idiv (lua_Integer m, lua_Integer n) {
  lua_Integer q = m / n;
  if ((m ^ n) < 0 && m % n != 0)
    q -= 1;
  return q;
}

#define IX_mod(a,b)	t2_mod(a, b)
#define IX_rmod(a,b)	t2_mod(b, a)
#define IX_idiv(a,b)	t2_idiv(a, b)
#define IX_ridiv(a,b)	t2_idiv(b, a)

/* (the divisor was checked by t2_idivchk or is a constant) */
T2_ID(IOP_D, mod)
T2_ID(IOP_D, rmod)
T2_ID(IOP_D, idiv)
T2_ID(IOP_D, ridiv)

/* I4 = I4 op slot RA: the spill scratch I4 is the destination and the
   source is slot-homed (its payload, typed: no tag check) */
#define IOPM(op)  \
T2_STENCIL(iop_##op##_4_m) { I(4) = IX_##op(I(4), ivalue(JIT_vRA)); T2_NEXT(); }
IOPM(add) IOPM(sub) IOPM(mul) IOPM(band) IOPM(bor) IOPM(bxor) IOPM(shl)
IOPM(shr) IOPM(mod) IOPM(idiv)

/* divisor 0 or -1: deopt (the generic code raises or special-cases) */
#define IDIVCHK_S(x,s)  \
T2_STENCIL(idivchk_##s) {  \
  if (jit_unlikely(l_castS2U(I(s)) + 1u <= 1u)) T2_GOTO(X0);  \
  T2_NEXT(); }

T2_ID(IDIVCHK_S, x)

/* builtins (t2bi, lmathlib.c): Id = math.floor(Fs) (X0 when the result
   is no integer: out of range or NaN, as 'lua_numbertointeger');
   Id = math.abs(Id); Fd = math.sqrt(Fd), math.abs(Fd) */
#define FFLOOR_DS(x,d,s)  \
T2_STENCIL(ffloor_##d##_##s) {  \
  lua_Number v_ = F(s); lua_Integer n_;  \
  if (jit_unlikely(!(v_ >= (lua_Number)LUA_MININTEGER &&  \
                     v_ < -(lua_Number)LUA_MININTEGER)) &&  \
      !JIT_MUTATED("t2.bi.floorrange")) T2_GOTO(X0);  \
  n_ = (lua_Integer)v_;  /* truncation */  \
  /* negative non-integral; a branch, so that the usual case does not wait  \
     for the conversion back */  \
  if (jit_unlikely((lua_Number)n_ > v_)) { __asm__("" : "+r"(n_)); n_--; }  \
  I(d) = n_; T2_NEXT(); }
#define FFLOOR_D(x,d)	T2_FS(FFLOOR_DS, x, d) FFLOOR_DS(x, d, 7)
T2_ID(FFLOOR_D, x)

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
#define FCMP_A(c,a)  T2_FS(FCMP_AB, c, a)  \
  T2_STENCIL(fcmp_##c##_##a##_k) CMP_BODY(c, F(a), T2_KF)  \
  T2_STENCIL(fcmp_##c##_k_##a) CMP_BODY(c, T2_KF, F(a))

#define ICMP_AB(c,a,b)	T2_STENCIL(icmp_##c##_##a##_##b) CMP_BODY(c, I(a), I(b))
#define ICMP_A(c,a)  T2_IS(ICMP_AB, c, a)  \
  T2_STENCIL(icmp_##c##_##a##_k) CMP_BODY(c, I(a), T2_KI)  \
  T2_STENCIL(icmp_##c##_k_##a) CMP_BODY(c, T2_KI, I(a))

#define CMPS(c)	T2_FD(FCMP_A, c) T2_ID(ICMP_A, c)

CMPS(lt) CMPS(le) CMPS(eq) CMPS(nlt) CMPS(nle) CMPS(neq)

/* compares with a slot-homed second operand (the first one is in the
   spill scratch I4 / F6) */
#define ICMPM(c)  \
  T2_STENCIL(icmp_##c##_4_m) CMP_BODY(c, I(4), ivalue(JIT_vRA))  \
  T2_STENCIL(fcmp_##c##_6_m) CMP_BODY(c, F(6), fltvalue(JIT_vRA))
ICMPM(lt) ICMPM(le) ICMPM(eq) ICMPM(nlt) ICMPM(nle) ICMPM(neq)

/* OP_MOVE of a slot kept in memory */
T2_STENCIL(movemem) { setobjs2s(L, JIT_RA, JIT_RB); T2_NEXT(); }

/* OP_TEST on a slot kept in memory: TARGET when false (test) / true */
T2_STENCIL(test) { if (l_isfalse(JIT_vRA)) T2_GOTO(TARGET); T2_NEXT(); }
T2_STENCIL(ntest) { if (!l_isfalse(JIT_vRA)) T2_GOTO(TARGET); T2_NEXT(); }

/* }====================================================== */


/*
** {======================================================
** Entry guards/loads, write-back, control
** =======================================================
*/

#define LDF_D(x,d)  \
T2_STENCIL(ldf_##d) {  \
  TValue *v_ = JIT_vRA;  \
  if (jit_unlikely(!ttisfloat(v_)) && !JIT_MUTATED("t2.entry.ftag")) T2_GOTO(X0);  \
  F(d) = fltvalue(v_); T2_NEXT(); }  \
T2_STENCIL(stf_##d) { setfltvalue(JIT_vRA, F(d)); T2_NEXT(); }

#define LDI_D(x,d)  \
T2_STENCIL(ldi_##d) {  \
  TValue *v_ = JIT_vRA;  \
  if (jit_unlikely(!ttisinteger(v_)) && !JIT_MUTATED("t2.entry.itag")) T2_GOTO(X0);  \
  I(d) = ivalue(v_); T2_NEXT(); }  \
T2_STENCIL(sti_##d) { setivalue(JIT_vRA, I(d)); T2_NEXT(); }

T2_FD(LDF_D, x)
T2_ID(LDI_D, x)

/* a slot that has an integer or a float, as a float operand */
T2_STENCIL(ldn_7) {
  TValue *v_ = JIT_vRA;
  if (jit_likely(ttisfloat(v_))) { F(7) = fltvalue(v_); T2_NEXT(); }
  if (jit_unlikely(!ttisinteger(v_))) T2_GOTO(X0);
  F(7) = cast_num(ivalue(v_)); T2_NEXT();
}

/* slot-homed pairs (ljit_r_t2.c, t2spill): load the payload of slot RA
   without a tag check (the dataflow proves the type and the entry checked
   it), and store value AND tag on every def */
#define LMI_D(x,d)  \
T2_STENCIL(lmi_##d) { I(d) = ivalue(JIT_vRA); T2_NEXT(); }  \
T2_STENCIL(spi_##d) {  \
  TValue *v_ = JIT_vRA; val_(v_).i = I(d);  \
  if (!JIT_MUTATED("t2.spill.tag")) settt_(v_, LUA_VNUMINT);  \
  T2_NEXT(); }
#define LMF_D(x,d)  \
T2_STENCIL(lmf_##d) { F(d) = fltvalue(JIT_vRA); T2_NEXT(); }  \
T2_STENCIL(spf_##d) {  \
  TValue *v_ = JIT_vRA; val_(v_).n = F(d);  \
  if (!JIT_MUTATED("t2.spill.tag")) settt_(v_, LUA_VNUMFLT);  \
  T2_NEXT(); }

T2_ID(LMI_D, x)
T2_FD(LMF_D, x)
T2_STENCIL(lmf_7) { F(7) = fltvalue(JIT_vRA); T2_NEXT(); }

/* entry guard of a slot typed at the head but kept in memory */
T2_STENCIL(chki) { if (jit_unlikely(!ttisinteger(JIT_vRA)) && !JIT_MUTATED("t2.entry.chk")) T2_GOTO(X0); T2_NEXT(); }
T2_STENCIL(chkf) { if (jit_unlikely(!ttisfloat(JIT_vRA)) && !JIT_MUTATED("t2.entry.chk")) T2_GOTO(X0); T2_NEXT(); }


/* back-edge trap poll (I5): with hooks, leave through X0 (write-back,
   then the interpreter at the loop head) */
T2_STENCIL(poll) {
  if (jit_unlikely(JIT_ISNZ(ci->u.l.trap))) {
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
  if (jit_unlikely(JIT_ISNZ(ci->u.l.trap))) goto trap;  \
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
#define FORLOOP_C(x,c)	T2_IS(FORLOOP_CX, x, c)

T2_ID(FORLOOP_C, x)

/* float FORLOOP: control variable in Fx, limit in slot RA, step in RB */
#define FFORLOOP_X(x,i)  \
T2_STENCIL(fforloop_##i) {  \
  lua_Number step_ = fltvalue(JIT_vRB);  \
  lua_Number limit_ = fltvalue(JIT_vRA);  \
  lua_Number idx_ = luai_numadd(L, F(i), step_);  \
  if (luai_numlt(0, step_) ? luai_numle(idx_, limit_)  \
                           : luai_numle(limit_, idx_)) {  \
    F(i) = idx_;  \
    if (jit_unlikely(ci->u.l.trap)) {  \
      if (jit_likely(L->hookmask == 0)) ci->u.l.trap = 0;  \
      else T2_GOTO(X0);  \
    }  \
    T2_GOTO(TARGET);  \
  }  \
  T2_NEXT(); }

T2_FD(FFORLOOP_X, x)

/* }====================================================== */


/*
** {======================================================
** Arrays (Lua 5.5 array part: separate tags) and upvalues.  The table
** is in slot RB (gets) / RA (sets), never cached; the key is an integer
** register or a constant (KC); anything off the fast path leaves
** through X0 (deopt before the instruction, which the generic code
** then runs in full).
** =======================================================
*/

#undef T2_STENCIL
#define T2_STENCIL(name)	JIT_PN uintptr_t jit_st_##name (T2_PARAMS)

/* h = array table in 'tv' with key 'k' in its array part, else X0 */
#define T2_ARR(tv,k,h,u)  \
  Table *h; lua_Unsigned u;  \
  if (jit_unlikely(!ttistable(tv))) T2_GOTO(X0);  \
  h = hvalue(tv); u = l_castS2U(k) - 1u;  \
  if (jit_unlikely(u >= h->asize)) T2_GOTO(X0);

/* typed loads: Rd = t[k] when its tag is the expected one */
#define AGET(nm,REG,tagv,fld,KEY,ks,d)  \
T2_STENCIL(nm##_##d##_##ks) {  \
  T2_ARR(JIT_vRB, KEY, h_, u_)  \
  if (jit_unlikely(*getArrTag(h_, u_) != (tagv))) T2_GOTO(X0);  \
  REG(d) = getArrVal(h_, u_)->fld; T2_NEXT(); }

#define AGETI_DK(x,d,k)	AGET(t2_ageti, I, LUA_VNUMINT, i, I(k), k, d)
#define AGETF_DK(x,d,k)	AGET(t2_agetf, F, LUA_VNUMFLT, n, I(k), k, d)
#define AGETI_D(x,d)	T2_IS(AGETI_DK, x, d)  \
	AGET(t2_ageti, I, LUA_VNUMINT, i, T2_KI, k, d)
#define AGETF_D(x,d)	T2_FI(AGETF_DK, x, d)  \
	AGET(t2_agetf, F, LUA_VNUMFLT, n, T2_KI, k, d)

T2_ID(AGETI_D, x)
T2_FD(AGETF_D, x)

/* untyped load into slot RA (any non-empty value) */
#define AGETM(ks,KEY)  \
T2_STENCIL(t2_agetm_##ks) {  \
  lu_byte tag_;  \
  T2_ARR(JIT_vRB, KEY, h_, u_)  \
  tag_ = *getArrTag(h_, u_);  \
  if (jit_unlikely(tagisempty(tag_))) T2_GOTO(X0);  \
  farr2val(h_, u_, tag_, JIT_vRA); T2_NEXT(); }
#define AGETM_K(x,k)	AGETM(k, I(k))

T2_ID(AGETM_K, x)
AGETM(k, T2_KI)

/* stores into t[k], t in slot RA: present value or no __newindex */
#define T2_ASET(KEY,h,u,tag)  \
  lu_byte *tag;  \
  T2_ARR(JIT_vRA, KEY, h, u)  \
  tag = getArrTag(h, u);  \
  if (jit_unlikely(!(checknoTM(h->metatable, TM_NEWINDEX) ||  \
                     !tagisempty(*tag)))) T2_GOTO(X0);

#define ASET(nm,REG,tagv,fld,KEY,ks,v)  \
T2_STENCIL(nm##_##v##_##ks) {  \
  T2_ASET(KEY, h_, u_, t_)  \
  *t_ = (tagv); getArrVal(h_, u_)->fld = REG(v); T2_NEXT(); }

#define ASETI_VK(x,v,k)	ASET(t2_aseti, I, LUA_VNUMINT, i, I(k), k, v)
#define ASETF_VK(x,v,k)	ASET(t2_asetf, F, LUA_VNUMFLT, n, I(k), k, v)
#define ASETI_V(x,v)	T2_IS(ASETI_VK, x, v)  \
	ASET(t2_aseti, I, LUA_VNUMINT, i, T2_KI, k, v)
#define ASETF_V(x,v)	T2_FI(ASETF_VK, x, v)  \
	ASET(t2_asetf, F, LUA_VNUMFLT, n, T2_KI, k, v)

T2_ID(ASETI_V, x)
T2_FD(ASETF_V, x)

/* any value (slot RB, or the constant at address PC0) with barrier */
#define ASETM(nm,ks,KEY,VAL)  \
T2_STENCIL(nm##_##ks) {  \
  const TValue *v_ = (VAL);  \
  T2_ASET(KEY, h_, u_, t_)  \
  obj2arr(h_, u_, v_);  \
  luaC_barrierback(L, obj2gco(h_), v_);  \
  T2_NEXT(); }
#define ASETM_K(x,k)	ASETM(t2_asetm, k, I(k), JIT_vRB)  \
	ASETM(t2_asetmk, k, I(k), (const TValue *)JIT_U64(PC0))

T2_ID(ASETM_K, x)
ASETM(t2_asetm, k, T2_KI, JIT_vRB)
ASETM(t2_asetmk, k, T2_KI, (const TValue *)JIT_U64(PC0))

/* upvalue B: untyped into slot RA, or typed into a register */
#define T2_UPV	(clLvalue(s2v(ci->func.p))->upvals[JIT_U32(B)]->v.p)
T2_STENCIL(t2_upm) { setobj2s(L, JIT_RA, T2_UPV); T2_NEXT(); }
#define UPI_D(x,d)  \
T2_STENCIL(t2_upi_##d) {  \
  TValue *v_ = T2_UPV;  \
  if (jit_unlikely(!ttisinteger(v_)) && !JIT_MUTATED("t2.upval.tag")) T2_GOTO(X0);  \
  I(d) = ivalue(v_); T2_NEXT(); }
#define UPF_D(x,d)  \
T2_STENCIL(t2_upf_##d) {  \
  TValue *v_ = T2_UPV;  \
  if (jit_unlikely(!ttisfloat(v_)) && !JIT_MUTATED("t2.upval.tag")) T2_GOTO(X0);  \
  F(d) = fltvalue(v_); T2_NEXT(); }

T2_ID(UPI_D, x)
T2_FD(UPF_D, x)

/* t2inl: upvalue B of the inlined callee, the Lua closure in slot RB */
#define T2_UPVC	(clLvalue(JIT_vRB)->upvals[JIT_U32(B)]->v.p)
T2_STENCIL(t2_upm_c) { setobj2s(L, JIT_RA, T2_UPVC); T2_NEXT(); }
#define UPIC_D(x,d)  \
T2_STENCIL(t2_upi_c_##d) {  \
  TValue *v_ = T2_UPVC;  \
  if (jit_unlikely(!ttisinteger(v_)) && !JIT_MUTATED("t2.upval.tag")) T2_GOTO(X0);  \
  I(d) = ivalue(v_); T2_NEXT(); }
#define UPFC_D(x,d)  \
T2_STENCIL(t2_upf_c_##d) {  \
  TValue *v_ = T2_UPVC;  \
  if (jit_unlikely(!ttisfloat(v_)) && !JIT_MUTATED("t2.upval.tag")) T2_GOTO(X0);  \
  F(d) = fltvalue(v_); T2_NEXT(); }

T2_ID(UPIC_D, x)
T2_FD(UPFC_D, x)

/*
** Upvalue alias guards (X0).  Lua's nesting does not bound where an open
** upvalue points: lua_upvaluejoin can re-target one at any local of any
** live frame, the running one included, whose slots a region keeps in
** registers.  T2_INFRAME: 'v' is in this thread's stack at or above
** 'base' (the running frame: no frame is above it while a region runs;
** a closed upvalue, or one into another thread's stack, is never there).
**   t2_upvok: upvalue B of the running closure does not point there;
**   t2_upvok_c: neither does upvalue B of the Lua closure in slot RB;
**   t2_upvat_c: it points there only at slot RA (a direct child's own
**     'instack' capture, which the region does not write).
*/
#define T2_INFRAME(v)	((char *)(v) >= (char *)s2v(base) +  \
                                       (JIT_MUTATED("t2.upv.base") ? 1 : 0) &&  \
                         (char *)(v) < (char *)s2v(L->stack_last.p + EXTRA_STACK))
T2_STENCIL(t2_upvok) {
  if (jit_unlikely(T2_INFRAME(T2_UPV))) T2_GOTO(X0);
  T2_NEXT(); }
T2_STENCIL(t2_upvok_c) {
  if (jit_unlikely(T2_INFRAME(T2_UPVC))) T2_GOTO(X0);
  T2_NEXT(); }
T2_STENCIL(t2_upvat_c) {
  TValue *v_ = T2_UPVC;
  if (jit_unlikely(T2_INFRAME(v_) && v_ != JIT_vRA)) T2_GOTO(X0);
  T2_NEXT(); }

/*
** Calls in regions (ljit_r_t2.c, t2bi).  Identity guards on the callee:
** the light C function in slot RA / upvalue B is the one at PC0.  The
** entry check t2_room holds when the real call would neither allocate a
** CallInfo ('next_ci') nor grow the stack ('checkstackGCp'): 'ci->next'
** exists and stack_last - base > A bytes (the largest top + LUA_MINSTACK
** of the region's calls).  All exit through X0.
*/
#define T2_ISFN(v,f)	(ttislcf(v) && (uintptr_t)fvalue(v) == (uintptr_t)(f))
T2_STENCIL(t2_chkfn) {
  if (jit_unlikely(!T2_ISFN(JIT_vRA, JIT_U64(PC0)))) T2_GOTO(X0);
  T2_NEXT(); }
T2_STENCIL(t2_chkupfn) {
  if (jit_unlikely(!T2_ISFN(T2_UPV, JIT_U64(PC0)))) T2_GOTO(X0);
  T2_NEXT(); }
/* t2inl: the Lua closure in slot RA / upvalue B has the Proto at PC0;
   t2_roomi: t2_room for the inlined callees (A: the largest top + frame
   size; 'luaD_precall' grows the stack when stack_last - top <= fsize) */
#define T2_ISPROTO(v,pr)	(ttisLclosure(v) &&  \
                         (uintptr_t)clLvalue(v)->p == (uintptr_t)(pr))
T2_STENCIL(t2_chkproto) {
  if (jit_unlikely(!T2_ISPROTO(JIT_vRA, JIT_U64(PC0)))) T2_GOTO(X0);
  T2_NEXT(); }
T2_STENCIL(t2_chkupproto) {
  if (jit_unlikely(!T2_ISPROTO(T2_UPV, JIT_U64(PC0)))) T2_GOTO(X0);
  T2_NEXT(); }
T2_STENCIL(t2_roomi) {
  if (jit_unlikely(ci->next == NULL) && !JIT_MUTATED("t2.inl.ci")) T2_GOTO(X0);
  if (jit_unlikely((size_t)((char *)L->stack_last.p - (char *)base) <=
                   (size_t)JIT_U32(A)) && !JIT_MUTATED("t2.inl.stack"))
    T2_GOTO(X0);
  T2_NEXT(); }
T2_STENCIL(t2_room) {
  if (jit_unlikely(ci->next == NULL) && !JIT_MUTATED("t2.bi.ci")) T2_GOTO(X0);
  if (jit_unlikely((size_t)((char *)L->stack_last.p - (char *)base) <=
                   (size_t)JIT_U32(A)) && !JIT_MUTATED("t2.bi.stack"))
    T2_GOTO(X0);
  T2_NEXT(); }

#undef T2_STENCIL
#define T2_STENCIL(name)	JIT_PN uintptr_t jit_st_t2_##name (T2_PARAMS)

/* }====================================================== */


/*
** {======================================================
** Tier-1 ABI: back-edges that enter regions, deopt counting
** =======================================================
*/

LUAJ_HELPER void *luaJ_h_t2enter (lua_State *L, CallInfo *ci, JitT2Ref *r)
                                  LUAJ_COLD;
/* enter the region of T2REF, or continue at TARGET (the generic head) */
#define T2_ENTER() {  \
  JitT2Ref *r_ = (JitT2Ref *)JIT_U64(T2REF);  \
  void *e_ = r_->entry;  \
  if (jit_likely(e_ != NULL)) JIT_JUMP(e_);  \
  if (r_->state == T2S_NEW) {  \
    e_ = luaJ_h_t2enter(L, ci, r_);  \
    if (e_ != NULL) JIT_JUMP(e_);  \
  }  \
  JIT_GOTO(TARGET); }


/* out-of-line probe of a region candidate: the TARGET holes of its
   tier-1 back-edge (JMP__back, FORLOOP, ...: after their trap poll) come
   here until the loop is rejected for good (luaJ_t2_unprobe) */
JIT_STENCIL(t2_probe) {
  T2_ENTER();
}


/* }====================================================== */

/* total regions (ljit_r_tr.c): a type guard failed; all registers are
   already in their slots: record it (guard in PC1), then tier 1 */
struct TRGuard;
LUAJ_HELPER void luaJ_h_trdeopt (lua_State *L, CallInfo *ci,
                                 struct TRGuard *g);
JIT_STENCIL(tr_deopt) {
  luaJ_h_trdeopt(L, ci, (struct TRGuard *)JIT_U64(PC1));
  JIT_GOTO(TARGET);
}

/* frames of inlined calls, made real for a bridge or an exit in the
   callee: RB: its R[0] from the caller's (bytes), A: its frame size in
   bytes, CALLST: callstatus, PC0: the caller's savedpc, PC1: where the CALL
   returns to in tier 1 */
JIT_STENCIL(tr_push) {
  CallInfo *nci = ci->next;
  if (jit_unlikely(nci == NULL)) nci = luaE_extendCI(L, 1);
  ci->u.l.savedpc = (const Instruction *)JIT_U64(PC0);
  ci->u.l.jitret = (void *)JIT_U64(PC1);
  base = (StkId)((char *)base + JIT_U32(RB));
  nci->func.p = base - 1;
  nci->callstatus = (l_uint32)JIT_U32(CALLST);
  nci->top.p = (StkId)((char *)base + JIT_U32(A));
  L->ci = nci; ci = nci;
  JIT_NEXT();
}
JIT_STENCIL(tr_pop) {
  ci = ci->previous; L->ci = ci;
  base = (StkId)((char *)base - JIT_U32(RB));
  JIT_NEXT();
}
/* an inlined call: the region is still valid (PC1: its 'entry', cleared when
   a Proto it inlined is freed; the address may be another Proto's by now),
   R[A] is a closure of the Proto PC0, and the real call would neither
   allocate a CallInfo ('d' calls deep) nor grow the stack (B: bytes) */
#define TR_CHKCALL(d,NOCI)  \
JIT_STENCIL(tr_chkcall_##d) {  \
  const TValue *f = JIT_vRA;  \
  if (jit_unlikely(*(void *const *)JIT_U64(PC1) == NULL)) JIT_GOTO(X1);  \
  if (jit_unlikely(!ttisLclosure(f) ||  \
                   (uint64_t)(uintptr_t)clLvalue(f)->p != JIT_U64(PC0)))  \
    JIT_GOTO(X0);  \
  if (jit_unlikely(NOCI)) JIT_GOTO(X1);  \
  if (jit_unlikely((size_t)((char *)L->stack_last.p - (char *)base) <=  \
                   (size_t)JIT_U32(B))) JIT_GOTO(X1);  \
  JIT_NEXT(); }
/* the part that holds until the next bridge */
#define TR_ROOMCHK(d,NOCI)  \
JIT_STENCIL(tr_room_##d) {  \
  if (jit_unlikely(*(void *const *)JIT_U64(PC1) == NULL)) JIT_GOTO(X1);  \
  if (jit_unlikely(NOCI)) JIT_GOTO(X1);  \
  if (jit_unlikely((size_t)((char *)L->stack_last.p - (char *)base) <=  \
                   (size_t)JIT_U32(B))) JIT_GOTO(X1);  \
  JIT_NEXT(); }
TR_ROOMCHK(1, ci->next == NULL)
TR_ROOMCHK(2, ci->next == NULL || ci->next->next == NULL)
TR_ROOMCHK(3, ci->next == NULL || ci->next->next == NULL ||  \
              ci->next->next->next == NULL)
TR_CHKCALL(1, ci->next == NULL)
TR_CHKCALL(2, ci->next == NULL || ci->next->next == NULL)
TR_CHKCALL(3, ci->next == NULL || ci->next->next == NULL ||  \
              ci->next->next->next == NULL)
/* the same after a tr_chkcall with no bridge between: only the function */
JIT_STENCIL(tr_chkfn) {
  const TValue *f = JIT_vRA;
  if (jit_unlikely(!ttisLclosure(f) ||
                   (uint64_t)(uintptr_t)clLvalue(f)->p != JIT_U64(PC0)))
    JIT_GOTO(X0);
  JIT_NEXT();
}
/* the same for a closure in an upvalue, which must not be a slot of the
   running frame (ljit_r_tr.c, FN_ANY) */
JIT_STENCIL(tr_chkfnu) {
  const TValue *f = JIT_UPVAL()->v.p;
  if (jit_unlikely(!ttisLclosure(f) ||
                   (uint64_t)(uintptr_t)clLvalue(f)->p != JIT_U64(PC0)))
    JIT_GOTO(X0);
  JIT_NEXT();
}
JIT_STENCIL(tr_upok) {
  if (jit_unlikely(T2_INFRAME(JIT_UPVAL()->v.p))) JIT_GOTO(X0);
  JIT_NEXT();
}
JIT_STENCIL(tr_movup) {
  const TValue *v = JIT_UPVAL()->v.p;
  setobj(L, JIT_vRA, v); JIT_NEXT();
}
JIT_STENCIL(tr_nil) { setnilvalue(JIT_vRA); JIT_NEXT(); }
