/*
** $Id: ljit_s_t2.c $
** Copy-and-patch JIT: tier-2 stencils (register-cached numeric loops)
** See Copyright Notice in lua.h
**
** Tier-2 stencils pass a register file along the chain as extra
** preserve_none arguments: integers I0..I2 in r15/rdi/rsi (arguments)
** and I3/I4 in rbx/rbp (global register variables, callee-saved for the
** SysV helpers), floats F0..F7 in xmm0..xmm7 (F7 is the compiler's
** scratch).  L, ci and base stay in r12/r13/r14, so a tier-2 stencil can
** tail-call any tier-1 code (the extra registers are then dead) and a
** tier-1 stencil can jump to a region entry (which loads the registers).
**
** Names (the compiler in ljit_r_t2.c builds them with snprintf):
**   t2_fop_<op>_<d>_<s>  Fd = Fd op Fs   op: add sub mul div rsub rdiv
**   t2_fop_<op>_<d>_k    Fd = Fd op K    (K: 8-byte constant, hole KC)
**   t2_fmov_<d>_<s|k>, t2_fneg_<d>, t2_fcvt_<d>_<i> (Fd = (double)Ii)
**   t2_iop_<op>_<d>_<s|k> Id = Id op Is   op: add sub rsub mul band bor bxor
**   t2_imov_<d>_<s|k>, t2_ineg_<d>
**     (also mod rmod idiv ridiv; t2_idivchk_<s>: X0 for divisors 0, -1)
**   t2_fcmp_<c>_<a>_<b>, t2_icmp_<c>_<a>_<b>  a, b: register or k;
**     c: lt le eq (TARGET when true) and nlt nle neq (TARGET when false)
**   t2_ldf_<d>, t2_ldi_<d>  guard the tag of slot RA and load (X0 fails)
**   t2_stf_<d>, t2_sti_<d>  write slot RA (value + tag)
**   t2_poll, t2_jmp, t2_forloop_<c>_<x>, t2_fforloop_<x>, t2_test[n]
** Tier-1 ABI: t2_JMP, t2_FORLOOP (back-edges that enter regions),
**   t2_deopt (count, then TARGET).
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


/* iterators over register numbers */
#define T2_FD(M,a)	M(a,0) M(a,1) M(a,2) M(a,3) M(a,4) M(a,5) M(a,6) M(a,7)
#define T2_FS(M,a,d)	M(a,d,0) M(a,d,1) M(a,d,2) M(a,d,3) M(a,d,4)  \
			M(a,d,5) M(a,d,6) M(a,d,7)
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

#define FOP_DS(op,d,s)  \
T2_STENCIL(fop_##op##_##d##_##s) { F(d) = FX_##op(F(d), F(s)); T2_NEXT(); }
#define FOP_D(op,d)  T2_FS(FOP_DS, op, d)  \
T2_STENCIL(fop_##op##_##d##_k) { F(d) = FX_##op(F(d), T2_KF); T2_NEXT(); }

T2_FD(FOP_D, add)
T2_FD(FOP_D, sub)
T2_FD(FOP_D, mul)
T2_FD(FOP_D, div)
T2_FD(FOP_D, rsub)
T2_FD(FOP_D, rdiv)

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

/* divisor 0 or -1: deopt (the generic code raises or special-cases) */
#define IDIVCHK_S(x,s)  \
T2_STENCIL(idivchk_##s) {  \
  if (jit_unlikely(l_castS2U(I(s)) + 1u <= 1u)) T2_GOTO(X0);  \
  T2_NEXT(); }

T2_ID(IDIVCHK_S, x)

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
  if (jit_unlikely(!ttisfloat(v_))) T2_GOTO(X0);  \
  F(d) = fltvalue(v_); T2_NEXT(); }  \
T2_STENCIL(stf_##d) { setfltvalue(JIT_vRA, F(d)); T2_NEXT(); }

#define LDI_D(x,d)  \
T2_STENCIL(ldi_##d) {  \
  TValue *v_ = JIT_vRA;  \
  if (jit_unlikely(!ttisinteger(v_))) T2_GOTO(X0);  \
  I(d) = ivalue(v_); T2_NEXT(); }  \
T2_STENCIL(sti_##d) { setivalue(JIT_vRA, I(d)); T2_NEXT(); }

T2_FD(LDF_D, x)
T2_ID(LDI_D, x)

/* spilled pairs (typed in memory, no register): unchecked loads of slot
   RA, and second operands read from slot RB (the tag is known) */
#define T2_MI	ivalue(JIT_vRB)
#define T2_MF	fltvalue(JIT_vRB)
#define LMF_D(x,d)  \
T2_STENCIL(lmf_##d) { F(d) = fltvalue(JIT_vRA); T2_NEXT(); }  \
T2_STENCIL(fcvtm_##d) { F(d) = cast_num(ivalue(JIT_vRA)); T2_NEXT(); }
#define LMI_D(x,d)  \
T2_STENCIL(lmi_##d) { I(d) = ivalue(JIT_vRA); T2_NEXT(); }
T2_FD(LMF_D, x)
T2_ID(LMI_D, x)

#define FOPM_D(op,d)  \
T2_STENCIL(fop_##op##_##d##_m) { F(d) = FX_##op(F(d), T2_MF); T2_NEXT(); }  \
T2_STENCIL(fop_##op##_##d##_mi) { F(d) = FX_##op(F(d), cast_num(T2_MI)); T2_NEXT(); }
T2_FD(FOPM_D, add)
T2_FD(FOPM_D, sub)
T2_FD(FOPM_D, mul)
T2_FD(FOPM_D, div)
T2_FD(FOPM_D, rsub)
T2_FD(FOPM_D, rdiv)

#define IOPM_D(op,d)  \
T2_STENCIL(iop_##op##_##d##_m) { I(d) = IX_##op(I(d), T2_MI); T2_NEXT(); }
T2_ID(IOPM_D, add)
T2_ID(IOPM_D, sub)
T2_ID(IOPM_D, rsub)
T2_ID(IOPM_D, mul)
T2_ID(IOPM_D, band)
T2_ID(IOPM_D, bor)
T2_ID(IOPM_D, bxor)
T2_ID(IOPM_D, shl)
T2_ID(IOPM_D, shr)
T2_ID(IOPM_D, rshl)
T2_ID(IOPM_D, rshr)
T2_ID(IOPM_D, mod)
T2_ID(IOPM_D, rmod)
T2_ID(IOPM_D, idiv)
T2_ID(IOPM_D, ridiv)

T2_STENCIL(idivchk_m) {
  if (jit_unlikely(l_castS2U(T2_MI) + 1u <= 1u)) T2_GOTO(X0);
  T2_NEXT(); }

#define FCMPM_A(c,a)	T2_STENCIL(fcmp_##c##_##a##_m) CMP_BODY(c, F(a), T2_MF)
#define ICMPM_A(c,a)	T2_STENCIL(icmp_##c##_##a##_m) CMP_BODY(c, I(a), T2_MI)
#define CMPSM(c)	T2_FD(FCMPM_A, c) T2_ID(ICMPM_A, c)

CMPSM(lt) CMPSM(le) CMPSM(eq) CMPSM(nlt) CMPSM(nle) CMPSM(neq)

/* entry guard of a slot typed at the head but kept in memory */
T2_STENCIL(chki) { if (jit_unlikely(!ttisinteger(JIT_vRA))) T2_GOTO(X0); T2_NEXT(); }
T2_STENCIL(chkf) { if (jit_unlikely(!ttisfloat(JIT_vRA))) T2_GOTO(X0); T2_NEXT(); }


/* back-edge trap poll (I5): with hooks, leave through X0 (write-back,
   then the interpreter at the loop head) */
T2_STENCIL(poll) {
  if (jit_unlikely(ci->u.l.trap)) {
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
   (never written in the loop); TARGET = loop body, X0 = trap exit */
#define FORLOOP_CX(x,c,i)  \
T2_STENCIL(forloop_##c##_##i) {  \
  if (jit_likely(I(c) != 0)) {  /* unsigned count > 0 */  \
    I(c) = l_castU2S(l_castS2U(I(c)) - 1);  \
    I(i) = intop(+, I(i), ivalue(JIT_vRB));  \
    if (jit_unlikely(ci->u.l.trap)) {  \
      if (jit_likely(L->hookmask == 0)) ci->u.l.trap = 0;  \
      else T2_GOTO(X0);  \
    }  \
    T2_GOTO(TARGET);  \
  }  \
  T2_NEXT(); }
#define FORLOOP_C(x,c)	T2_IS(FORLOOP_CX, x, c)

T2_ID(FORLOOP_C, x)

/* FORLOOP of a loop nested in the region: as above, but the step in
   slot RB is checked first (a call-out may have changed it with
   debug.setlocal): not an integer, X1 (the generic FORLOOP) */
#define IFORLOOP_CX(x,c,i)  \
T2_STENCIL(iforloop_##c##_##i) {  \
  if (jit_unlikely(!ttisinteger(JIT_vRB))) T2_GOTO(X1);  \
  if (jit_likely(I(c) != 0)) {  /* unsigned count > 0 */  \
    I(c) = l_castU2S(l_castS2U(I(c)) - 1);  \
    I(i) = intop(+, I(i), ivalue(JIT_vRB));  \
    if (jit_unlikely(ci->u.l.trap)) {  \
      if (jit_likely(L->hookmask == 0)) ci->u.l.trap = 0;  \
      else T2_GOTO(X0);  \
    }  \
    T2_GOTO(TARGET);  \
  }  \
  T2_NEXT(); }
#define IFORLOOP_C(x,c)	T2_IS(IFORLOOP_CX, x, c)

T2_ID(IFORLOOP_C, x)

/* FORPREP of a nested loop: init, limit and step are integers in slots
   RA, RA+1, RA+2 ('forprep' of lvm.c); TARGET skips the loop (slots
   unchanged), X0 for a zero step (the generic code raises the error) */
T2_STENCIL(forprep) {
  StkId ra = JIT_RA;
  lua_Integer init = ivalue(s2v(ra));
  lua_Integer limit = ivalue(s2v(ra + 1));
  lua_Integer step = ivalue(s2v(ra + 2));
  lua_Unsigned count;
  if (jit_likely(step > 0)) {
    if (init > limit) T2_GOTO(TARGET);
    count = l_castS2U(limit) - l_castS2U(init);
    if (step != 1) {
      lua_Unsigned d = l_castS2U(step);
      __asm__("" : "+r"(d));
      count /= d;
    }
  }
  else if (step < 0) {
    if (init < limit) T2_GOTO(TARGET);
    count = l_castS2U(init) - l_castS2U(limit);
    count /= l_castS2U(-(step + 1)) + 1u;
  }
  else T2_GOTO(X0);
  chgivalue(s2v(ra), l_castU2S(count));
  setivalue(s2v(ra + 1), step);
  chgivalue(s2v(ra + 2), init);
  T2_NEXT();
}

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
  if (jit_unlikely(!ttisinteger(v_))) T2_GOTO(X0);  \
  I(d) = ivalue(v_); T2_NEXT(); }
#define UPF_D(x,d)  \
T2_STENCIL(t2_upf_##d) {  \
  TValue *v_ = T2_UPV;  \
  if (jit_unlikely(!ttisfloat(v_))) T2_GOTO(X0);  \
  F(d) = fltvalue(v_); T2_NEXT(); }

T2_ID(UPI_D, x)
T2_FD(UPF_D, x)

#undef T2_STENCIL
#define T2_STENCIL(name)	JIT_PN uintptr_t jit_st_t2_##name (T2_PARAMS)

/* }====================================================== */


/*
** {======================================================
** Inlined calls of Lua leaf functions (ljit_r_t2.c, t2_inline)
** =======================================================
*/

/* guard of an inlined CALL: the function in slot RA is a Lua closure
   of the Proto in PC0, and the real call would neither grow the stack
   (slot RB = func + nargs + 1 + framesize, see luaD_precall) nor
   allocate a CallInfo, no hook is on, and the region PC1 is still
   enabled; else X0 (deopt before the CALL) */
T2_STENCIL(chkcl) {
  const TValue *v_ = JIT_vRA;
  if (jit_unlikely(!ttisLclosure(v_) ||
                   clLvalue(v_)->p != (Proto *)JIT_U64(PC0) ||
                   JIT_RB >= L->stack_last.p || ci->next == NULL ||
                   L->hookmask != 0 ||  /* (a call-out set a hook) */
                   /* the Proto was freed by a call-out (its address may
                      be reused): region PC1 disabled */
                   ((const JitT2Ref *)JIT_U64(PC1))->entry == NULL))
    T2_GOTO(X0);
  T2_NEXT();
}

/* the closure-only half of chkcl: the stack-room, CallInfo, hook and
   region checks are invariant in a region except across call-outs, so
   they run once at entry and after each call-out (t2_chkroom, RB = the
   highest slot an inlined call needs) */
T2_STENCIL(chkcl1) {
  const TValue *v_ = JIT_vRA;
  if (jit_unlikely(!ttisLclosure(v_) ||
                   clLvalue(v_)->p != (Proto *)JIT_U64(PC0)))
    T2_GOTO(X0);
  T2_NEXT();
}

T2_STENCIL(chkroom) {
  if (jit_unlikely(JIT_RB >= L->stack_last.p || ci->next == NULL ||
                   L->hookmask != 0 ||
                   ((const JitT2Ref *)JIT_U64(PC1))->entry == NULL))
    T2_GOTO(X0);
  T2_NEXT();
}

/* }====================================================== */


/*
** {======================================================
** Fields with constant short-string keys (GETFIELD/SETFIELD/GETTABUP/
** SETTABUP, ljit_r_t2.c t2_field).  The key (a TString) is in PC0; PC1
** is the address of the site's tier-1 node cache (NCACHE slot 0,
** encoding '(byte offset << 8) | lsizenode', see ljit_s_table.c), tried
** first and refreshed after a chain walk.  Only a key PRESENT with a
** non-nil value is handled (then no metamethod can apply); anything
** else leaves through X0 (deopt before the instruction).
** =======================================================
*/

#undef T2_STENCIL
#define T2_STENCIL(name)	JIT_PN uintptr_t jit_st_##name (T2_PARAMS)

/* the node of short string 'key' in 'h', or NULL */
static inline __attribute__((always_inline))
Node *t2_fnode (const Table *h, const TString *key, uint32_t *cache) {
  uint32_t c = *cache;
  Node *n;
  if (jit_likely((lu_byte)c == h->lsizenode)) {
    n = (Node *)((char *)h->node + (c >> 8));
    if (jit_likely(keyisshrstr(n) && keyval(n).gc == obj2gco(key)))
      return n;
  }
  n = h->node + lmod(key->hash, sizenode(h));
  for (;;) {
    if (keyisshrstr(n) && keyval(n).gc == obj2gco(key)) {
      size_t off = (size_t)((char *)n - (char *)h->node);
      if (off < (1u << 24))
        *cache = ((uint32_t)off << 8) | (uint32_t)h->lsizenode;
      return n;
    }
    else {
      int nx = gnext(n);
      if (nx == 0) return NULL;
      n += nx;
    }
  }
}

#define T2_FKEY		((const TString *)JIT_U64(PC0))
#define T2_FCACHE	((uint32_t *)JIT_U64(PC1))

/* v = value slot of the key in the table 'tv', else X0 */
#define T2_FSLOT(tv,v)  \
  TValue *v; { const TValue *tt_ = (tv); Node *n_;  \
  if (jit_unlikely(!ttistable(tt_))) T2_GOTO(X0);  \
  n_ = t2_fnode(hvalue(tt_), T2_FKEY, T2_FCACHE);  \
  if (jit_unlikely(n_ == NULL)) T2_GOTO(X0);  \
  v = gval(n_); }

/* table in slot RB (GETFIELD: fget) or in upvalue B (GETTABUP: uget) */
#define FGET(nm,TV,REG,tagv,fld,d)  \
T2_STENCIL(nm##_##d) {  \
  T2_FSLOT(TV, v_)  \
  if (jit_unlikely(rawtt(v_) != (tagv))) T2_GOTO(X0);  \
  REG(d) = v_->value_.fld; T2_NEXT(); }
#define FGETI_D(x,d)	FGET(t2_fgeti, JIT_vRB, I, LUA_VNUMINT, i, d)  \
	FGET(t2_ugeti, T2_UPV, I, LUA_VNUMINT, i, d)
#define FGETF_D(x,d)	FGET(t2_fgetf, JIT_vRB, F, LUA_VNUMFLT, n, d)  \
	FGET(t2_ugetf, T2_UPV, F, LUA_VNUMFLT, n, d)

T2_ID(FGETI_D, x)
T2_FD(FGETF_D, x)

/* any non-nil value into slot RA */
#define FGETM(nm,TV)  \
T2_STENCIL(nm) {  \
  T2_FSLOT(TV, v_)  \
  if (jit_unlikely(ttisnil(v_))) T2_GOTO(X0);  \
  setobj2s(L, JIT_RA, v_); T2_NEXT(); }

FGETM(t2_fgetm, JIT_vRB)
FGETM(t2_ugetm, T2_UPV)

/* stores over a present non-nil value (luaH_psetshortstr's first case;
   a number needs no barrier); table in slot RA (fset) or upvalue B
   (uset); value: a register, a constant (KC), or slot RB (with the
   barrier of luaV_finishfastset) */
#define FSET(nm,TV,ks,setv)  \
T2_STENCIL(nm##_##ks) {  \
  T2_FSLOT(TV, v_)  \
  if (jit_unlikely(ttisnil(v_))) T2_GOTO(X0);  \
  setv; T2_NEXT(); }
#define FSETI_V(x,v)	FSET(t2_fseti, JIT_vRA, v, setivalue(v_, I(v)))  \
	FSET(t2_useti, T2_UPV, v, setivalue(v_, I(v)))
#define FSETF_V(x,v)	FSET(t2_fsetf, JIT_vRA, v, setfltvalue(v_, F(v)))  \
	FSET(t2_usetf, T2_UPV, v, setfltvalue(v_, F(v)))

T2_ID(FSETI_V, x)
T2_FD(FSETF_V, x)
FSET(t2_fseti, JIT_vRA, k, setivalue(v_, T2_KI))
FSET(t2_useti, T2_UPV, k, setivalue(v_, T2_KI))
FSET(t2_fsetf, JIT_vRA, k, setfltvalue(v_, T2_KF))
FSET(t2_usetf, T2_UPV, k, setfltvalue(v_, T2_KF))

#define FSETM(nm,TV)  \
T2_STENCIL(nm) {  \
  const TValue *src_ = JIT_vRB;  \
  const TValue *t_ = (TV);  \
  T2_FSLOT(t_, v_)  \
  if (jit_unlikely(ttisnil(v_))) T2_GOTO(X0);  \
  setobj(L, v_, src_);  \
  luaC_barrierback(L, gcvalue(t_), src_);  \
  T2_NEXT(); }

FSETM(t2_fsetm, JIT_vRA)
FSETM(t2_usetm, T2_UPV)

/*
** Fixed-node field access (t2_xfield in ljit_r_t2.c): the key's node is
** at byte offset A of the table's node array (observed at compile time).
** Mode t: check that the slot holds a table with lsizenode PC1 and that
** the node holds the key PC0.  Mode k: an earlier access to the same
** slot value in the same straight-line span (nothing between can
** resize a table) checked the table: check the key only.  Mode b: that
** key was checked too: no check.  Then as fget/fset (value tag, nil).
*/
#define T2_XTAB_t(tt)	if (jit_unlikely(!ttistable(tt) ||  \
	hvalue(tt)->lsizenode != (lu_byte)JIT_U64(PC1))) T2_GOTO(X0);
#define T2_XTAB_k(tt)
#define T2_XTAB_b(tt)
#define T2_XKEY_t(n)	if (jit_unlikely(!keyisshrstr(n) ||  \
	keyval(n).gc != obj2gco(T2_FKEY))) T2_GOTO(X0);
#define T2_XKEY_k(n)	T2_XKEY_t(n)
#define T2_XKEY_b(n)

#define T2_XSLOT(tv,m,v)  \
  TValue *v; { const TValue *tt_ = (tv); Node *n_;  \
  T2_XTAB_##m(tt_)  \
  n_ = (Node *)((char *)hvalue(tt_)->node + JIT_U32(A));  \
  T2_XKEY_##m(n_)  \
  v = gval(n_); }

#define XGET(nm,REG,tagv,fld,d,m)  \
T2_STENCIL(nm##_##d##_##m) {  \
  T2_XSLOT(JIT_vRB, m, v_)  \
  if (jit_unlikely(rawtt(v_) != (tagv))) T2_GOTO(X0);  \
  REG(d) = v_->value_.fld; T2_NEXT(); }
#define XGETI_D(x,d)	XGET(t2_xgeti, I, LUA_VNUMINT, i, d, t)  \
	XGET(t2_xgeti, I, LUA_VNUMINT, i, d, k)  \
	XGET(t2_xgeti, I, LUA_VNUMINT, i, d, b)
#define XGETF_D(x,d)	XGET(t2_xgetf, F, LUA_VNUMFLT, n, d, t)  \
	XGET(t2_xgetf, F, LUA_VNUMFLT, n, d, k)  \
	XGET(t2_xgetf, F, LUA_VNUMFLT, n, d, b)

T2_ID(XGETI_D, x)
T2_FD(XGETF_D, x)

#define XGETM(m)  \
T2_STENCIL(t2_xgetm_##m) {  \
  T2_XSLOT(JIT_vRB, m, v_)  \
  if (jit_unlikely(ttisnil(v_))) T2_GOTO(X0);  \
  setobj2s(L, JIT_RA, v_); T2_NEXT(); }

XGETM(t) XGETM(k) XGETM(b)

#define XSET(nm,ks,m,setv)  \
T2_STENCIL(nm##_##ks##_##m) {  \
  T2_XSLOT(JIT_vRA, m, v_)  \
  if (jit_unlikely(ttisnil(v_))) T2_GOTO(X0);  \
  setv; T2_NEXT(); }
#define XSETI_V(x,v)	XSET(t2_xseti, v, t, setivalue(v_, I(v)))  \
	XSET(t2_xseti, v, k, setivalue(v_, I(v)))  \
	XSET(t2_xseti, v, b, setivalue(v_, I(v)))
#define XSETF_V(x,v)	XSET(t2_xsetf, v, t, setfltvalue(v_, F(v)))  \
	XSET(t2_xsetf, v, k, setfltvalue(v_, F(v)))  \
	XSET(t2_xsetf, v, b, setfltvalue(v_, F(v)))

T2_ID(XSETI_V, x)
T2_FD(XSETF_V, x)
XSET(t2_xseti, k, t, setivalue(v_, T2_KI))
XSET(t2_xseti, k, k, setivalue(v_, T2_KI))
XSET(t2_xseti, k, b, setivalue(v_, T2_KI))
XSET(t2_xsetf, k, t, setfltvalue(v_, T2_KF))
XSET(t2_xsetf, k, k, setfltvalue(v_, T2_KF))
XSET(t2_xsetf, k, b, setfltvalue(v_, T2_KF))

#define XSETM(m)  \
T2_STENCIL(t2_xsetm_##m) {  \
  const TValue *src_ = JIT_vRB;  \
  const TValue *t_ = JIT_vRA;  \
  T2_XSLOT(t_, m, v_)  \
  if (jit_unlikely(ttisnil(v_))) T2_GOTO(X0);  \
  setobj(L, v_, src_);  \
  luaC_barrierback(L, gcvalue(t_), src_);  \
  T2_NEXT(); }

XSETM(t) XSETM(k) XSETM(b)

/* the callee in slot RA is the light C function PC0 (an intrinsic, see
   CALL__intr1 in ljit_s_call.c) and no hook is on; else X0 */
T2_STENCIL(t2_chkcf) {
  const TValue *v_ = JIT_vRA;
  if (jit_unlikely(!ttislcf(v_) || (void *)fvalue(v_) != (void *)JIT_U64(PC0) ||
                   L->hookmask != 0))
    T2_GOTO(X0);
  T2_NEXT();
}

#define FSQRT_D(x,d)  \
T2_STENCIL(t2_fsqrt_##d) { F(d) = __builtin_sqrt(F(d)); T2_NEXT(); }  \
T2_STENCIL(t2_fabs_##d) { F(d) = __builtin_fabs(F(d)); T2_NEXT(); }

T2_FD(FSQRT_D, x)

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
LUAJ_HELPER void luaJ_h_t2deopt (JitT2Ref *r, int reason);

/* enter the region of T2REF, or continue at TARGET (the generic head) */
#define T2_ENTER() {  \
  JitT2Ref *r_ = (JitT2Ref *)JIT_U64(T2REF);  \
  void *e_ = r_->entry;  \
  if (jit_likely(e_ != NULL)) JIT_JUMP(e_);  \
  if (r_->state == T2S_NEW) {  \
    if (jit_likely(r_->cooldown == 0)) {  \
      e_ = luaJ_h_t2enter(L, ci, r_);  \
      if (e_ != NULL) JIT_JUMP(e_);  \
    }  \
    else r_->cooldown--;  \
  }  \
  JIT_GOTO(TARGET); }


/* OP_JMP backward closing a region candidate */
JIT_STENCIL(t2_JMP) {
  JIT_POLL(XT);
  T2_ENTER();
}


/* OP_FORLOOP closing a region candidate (FORLOOP of ljit_s_loop.c) */
JIT_STENCIL(t2_FORLOOP) {
  StkId ra = JIT_RA;
  if (jit_likely(ttisinteger(s2v(ra + 1)))) {  /* integer loop? */
    lua_Unsigned count = l_castS2U(ivalue(s2v(ra)));
    if (jit_likely(count > 0)) {  /* still more iterations? */
      lua_Integer step = ivalue(s2v(ra + 1));
      lua_Integer idx = ivalue(s2v(ra + 2));  /* control variable */
      chgivalue(s2v(ra), l_castU2S(count - 1));  /* update counter */
      idx = intop(+, idx, step);  /* add step to index */
      chgivalue(s2v(ra + 2), idx);  /* update control variable */
      JIT_POLL(XT);
      T2_ENTER();
    }
  }
  else {  /* float loop ('floatforloop' of lvm.c) */
    lua_Number step = fltvalue(s2v(ra + 1));
    lua_Number limit = fltvalue(s2v(ra));
    lua_Number idx = fltvalue(s2v(ra + 2));  /* control variable */
    idx = luai_numadd(L, idx, step);  /* increment index */
    if (luai_numlt(0, step) ? luai_numle(idx, limit)
                            : luai_numle(limit, idx)) {
      chgfltvalue(s2v(ra + 2), idx);  /* update control variable */
      JIT_POLL(XT);
      T2_ENTER();
    }
  }
  JIT_NEXT();  /* loop is over */
}


LUAJ_HELPER int luaJ_h_forprep (lua_State *L, StkId ra) LUAJ_COLD;

/* OP_FORPREP of a region candidate closed by its FORLOOP (FORPREP of
   ljit_s_loop.c): when the loop runs and its region is compiled, enter
   it at the head (the first iteration runs in the region too); never
   compiles (the body has not run yet: its slots hold nothing typical) */
JIT_STENCIL(t2_FORPREP) {
  StkId ra = JIT_RA;
  TValue *pinit = s2v(ra);
  TValue *plimit = s2v(ra + 1);
  TValue *pstep = s2v(ra + 2);
  if (jit_likely(ttisinteger(pinit) && ttisinteger(pstep) &&
                 ttisinteger(plimit))) {
    lua_Integer init = ivalue(pinit);
    lua_Integer step = ivalue(pstep);
    lua_Integer limit = ivalue(plimit);
    lua_Unsigned count;
    if (jit_likely(step > 0)) {
      if (init > limit)
        JIT_GOTO(TARGET);  /* skip the loop */
      count = l_castS2U(limit) - l_castS2U(init);
      if (step != 1) {
        lua_Unsigned d = l_castS2U(step);
        __asm__("" : "+r"(d));
        count /= d;
      }
    }
    else if (step < 0) {
      if (init < limit)
        JIT_GOTO(TARGET);  /* skip the loop */
      count = l_castS2U(init) - l_castS2U(limit);
      count /= l_castS2U(-(step + 1)) + 1u;
    }
    else
      goto slow;  /* step zero: error raised by the helper */
    chgivalue(s2v(ra), l_castU2S(count));
    setivalue(s2v(ra + 1), step);
    chgivalue(s2v(ra + 2), init);
  }
  else {
   slow:
    JIT_SAVESTATE();  /* in case of errors */
    if (luaJ_h_forprep(L, ra))
      JIT_GOTO(TARGET);  /* skip the loop */
  }
  {
    JitT2Ref *r_ = (JitT2Ref *)JIT_U64(T2REF);
    if (jit_likely(r_->entry != NULL) && !ci->u.l.trap) JIT_JUMP(r_->entry2);
  }
  JIT_NEXT();
}


/* a guard failed (the cached registers are already written back):
   count it (region in PC1, reason in A), then the generic code */
JIT_STENCIL(t2_deopt) {
  luaJ_h_t2deopt((JitT2Ref *)JIT_U64(PC1), (int)JIT_U32(A));
  JIT_GOTO(TARGET);
}

/* }====================================================== */
