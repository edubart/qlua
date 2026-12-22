/*
** $Id: ljit_numop.h $
** Copy-and-patch JIT: float '+' and '*' with their operand order pinned
** See Copyright Notice in lua.h
**
** Included by ljit.h only, so it applies to the files that include ljit.h:
** the interpreter loop (lvm.c), the stencils and the JIT runtime.  It
** replaces llimits.h's default 'luai_numadd' and 'luai_nummul'.
**
** Why: when both operands are NaNs, x86 'addsd'/'mulsd' return the NaN of
** the first source operand (its sign and payload), and GCC treats these
** instructions as commutative: depending on register allocation it may
** compute 'b+a' for 'a+b'.  Stock Lua's build keeps the C order; the
** JIT build of luaV_execute (its hooks change register allocation) did
** not, so '-(0/0) + 0/0' printed '-nan' in the interpreter and 'nan' in
** stock and in compiled code (testes-jit/cases/nan_sign.lua, under
** stockdiff.sh).  A one-instruction asm (not volatile: GCC may still CSE,
** hoist or drop it) fixes the order without costing a move
** ('luaJ_numop2_', in the backend's header).
**
** AArch64 'fadd' and 'fmul' also return the first of two NaNs, and GCC
** swaps their operands too.  A backend that does not define 'luaJ_numop2_'
** keeps llimits.h's C expressions (RISC-V returns the canonical NaN).
*/

#ifndef ljit_numop_h
#define ljit_numop_h

#include "llimits.h"


#if defined(luaJ_numop2_)	/* (backend) */

static inline __attribute__((always_inline))
double luaJ_numadd_ (double a, double b) {
  double r;
  luaJ_numop2_(add, r, a, b);
  return r;
}

static inline __attribute__((always_inline))
double luaJ_nummul_ (double a, double b) {
  double r;
  luaJ_numop2_(mul, r, a, b);
  return r;
}

#undef luai_numadd
#undef luai_nummul
#define luai_numadd(L,a,b)	((void)L, luaJ_numadd_((a), (b)))
#define luai_nummul(L,a,b)	((void)L, luaJ_nummul_((a), (b)))

#endif

#endif
