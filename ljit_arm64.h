/*
** $Id: ljit_arm64.h $
** Copy-and-patch JIT: arm64 (AArch64) backend; the interface is described
** in ljit_x86_64.h
** See Copyright Notice in lua.h
**
** Every value in the code is part of the instructions (movz/movk, or a
** 12-bit immediate), every address PC-relative (adrp, 4 GB) or a jump
** (128 MB).  The arena is anywhere: helpers are called through veneers in
** its first page.
**
** BTI: the arena is not mapped with PROT_BTI, so jumps into it are not
** checked; jumps out of it are direct, or go through x16, which every
** landing pad of a function accepts.
*/

#ifndef ljit_arm64_h
#define ljit_arm64_h

#include <stdint.h>
#include <string.h>

/* L = x20, ci = x21, base = x22 */
#define JIT_PN		__attribute__((preserve_none))
#define JIT_ARCH_T2	0
#define JIT_ARCH_JUMPSIZE	4	/* b */
#define JIT_ARCH_PAD	0	/* udf #0 */

/* (GCC may swap the operands of a commutative operation; the result of two
   NaNs is the first one) */
#define luaJ_numop2_(ins,r,a,b)  \
  __asm__("f" #ins " %d0, %d1, %d2" : "=w" (r) : "w" (a), "w" (b))


#if defined(ljit_stencil_h)	/* { stencils */

#define JIT_U32(h)	({ uintptr_t v_;  \
	__asm__("movz %w0, #:abs_g1:_JIT_" #h "\n\t"  \
	        "movk %w0, #:abs_g0_nc:_JIT_" #h : "=r"(v_)); v_; })
/* (the linker's rule for abs_g1_s: movn if the value is negative) */
#define JIT_S32(h)	({ int64_t v_;  \
	__asm__("movz %0, #:abs_g1_s:_JIT_" #h "\n\t"  \
	        "movk %0, #:abs_g0_nc:_JIT_" #h : "=r"(v_)); v_; })
/* an address: 48 bits (a larger one does not get patched, and the function
   stays in the interpreter) */
#define JIT_ABS48(sym)  \
	"movz %0, #:abs_g2:" sym "\n\t"  \
	"movk %0, #:abs_g1_nc:" sym "\n\t"  \
	"movk %0, #:abs_g0_nc:" sym
#define JIT_U64(h)	({ uint64_t v_;  \
	__asm__(JIT_ABS48("_JIT_" #h) : "=r"(v_)); v_; })
#define JIT_FNADDR(f)	({ void *v_;  \
	__asm__(JIT_ABS48("%c1") : "=r"(v_) : "i"(f)); v_; })
#define JIT_ADDR(h)	({ void *v_;  \
	__asm__("adrp %0, _JIT_" #h "\n\t"  \
	        "add %0, %0, #:lo12:_JIT_" #h : "=r"(v_)); v_; })
#define JIT_DADDR(h)	(&_JIT_##h)
#define JIT_DATAATTR	visibility("hidden")

#define JIT_PLUS(p,h)	JIT_PLUSOPAQUE(p, h)
#define JIT_PLUSOPAQUE(p,h)	({ char *p_;  \
	__asm__("add %0, %1, #:lo12:_JIT_" #h : "=r"(p_) : "r"(p)); p_; })

#define JIT_ISNZ(m)	((m) != 0)

#endif				/* } */


#if defined(ljit_c)		/* { ljit.c */

#define JIT_ARCH_NEAR	0
#define JIT_ARCH_CALLRANGE	((int64_t)1 << 27)
#define JIT_ARCH_VENEERSIZE	16
#define JIT_ARCH_PAGE	((size_t)65536)	/* (the system's: 4, 16 or 64 KB) */

/* JUMP26: b, bl; ADRP; LO12_<n>: bits 0-11 of an address, or a small value,
   for add and for loads and stores of 2^n bytes; G<n>: bits 16n to 16n+15,
   for movz and movk, 'S' and 'U' check that the value has 16n+16 bits */
enum { JIT_R_JUMP26, JIT_R_ADRP, JIT_R_LO12_0, JIT_R_LO12_1, JIT_R_LO12_2,
       JIT_R_LO12_3, JIT_R_G0, JIT_R_G1, JIT_R_G1S, JIT_R_G1U, JIT_R_G2U };

#define JIT_ARCH_ISCALL(kind)	((kind) == JIT_R_JUMP26)


/* the field of 'n' bits at bit 'at' of instruction 'i' := x */
#define setfield(i,at,n,x)  \
	((i) = ((i) & ~(((1u << (n)) - 1u) << (at))) |  \
	       (((uint32_t)(x) & ((1u << (n)) - 1u)) << (at)))

static int jit_arch_patch (unsigned char *P, int kind, uint64_t v) {
  uint64_t pc = (uint64_t)(uintptr_t)P;
  uint32_t i;
  memcpy(&i, P, 4);
  switch (kind) {
    case JIT_R_JUMP26: {
      int64_t d = (int64_t)(v - pc);
      if ((d & 3) || d < -((int64_t)1 << 27) || d >= ((int64_t)1 << 27))
        return 0;
      setfield(i, 0, 26, d >> 2);
      break;
    }
    case JIT_R_ADRP: {
      int64_t d = (int64_t)(v >> 12) - (int64_t)(pc >> 12);
      if (d < -((int64_t)1 << 20) || d >= ((int64_t)1 << 20)) return 0;
      setfield(i, 29, 2, d);
      setfield(i, 5, 19, d >> 2);
      break;
    }
    case JIT_R_LO12_0: case JIT_R_LO12_1: case JIT_R_LO12_2:
    case JIT_R_LO12_3: {
      int n = kind - JIT_R_LO12_0;
      if ((v & ((1u << n) - 1u)) != 0 ||
          (v >= 4096 && v < 65536))  /* no address, a value too large? */
        return 0;
      setfield(i, 10, 12, (v & 0xfff) >> n);
      break;
    }
    case JIT_R_G0: setfield(i, 5, 16, v); break;
    case JIT_R_G1U:
      if (v >> 32) return 0;
      /* FALLTHROUGH */
    case JIT_R_G1: setfield(i, 5, 16, v >> 16); break;
    case JIT_R_G1S: {
      int neg = ((int64_t)v < 0);
      if ((int64_t)v != (int64_t)(int32_t)v) return 0;
      setfield(i, 30, 1, !neg);  /* movn or movz */
      setfield(i, 5, 16, (neg ? ~v : v) >> 16);
      break;
    }
    case JIT_R_G2U:
      if (v >> 48) return 0;
      setfield(i, 5, 16, v >> 32);
      break;
    default:
      return 0;
  }
  memcpy(P, &i, 4);
  return 1;
}


/* (tier 2) such a jump stays */
static void jit_arch_nopjump (unsigned char *P) { (void)P; }


/* ldr x16, #8; br x16; .quad target */
static void jit_arch_veneer (unsigned char *at, const void *target) {
  static const uint32_t op[2] = { 0x58000050u, 0xd61f0200u };
  uint64_t t = (uint64_t)(uintptr_t)target;
  memcpy(at, op, 8);
  memcpy(at + 8, &t, 8);
}


/* after the code was written and before its pages become executable, so
   that no instruction is fetched from them in between */
#define jit_arch_flush(p,n)  \
	__builtin___clear_cache((char *)(p), (char *)(p) + (n))


/*
** Trampoline: x0 = L, x1 = ci, x2 = base, x3 = target.  Saves all that a
** function must preserve (x19-x30, d8-d15): stencils preserve nothing but
** the return address (x30).  hint #34 is 'bti c'.
*/
__asm__(
  ".text\n\t"
  ".p2align 4\n\t"
  ".globl luaJ_enter_asm\n\t"
  ".hidden luaJ_enter_asm\n\t"
  ".type luaJ_enter_asm, %function\n"
  "luaJ_enter_asm:\n\t"
  "hint #34\n\t"
  "stp x29, x30, [sp, #-160]!\n\t"
  "mov x29, sp\n\t"
  "stp x19, x20, [sp, #16]\n\t"
  "stp x21, x22, [sp, #32]\n\t"
  "stp x23, x24, [sp, #48]\n\t"
  "stp x25, x26, [sp, #64]\n\t"
  "stp x27, x28, [sp, #80]\n\t"
  "stp d8, d9, [sp, #96]\n\t"
  "stp d10, d11, [sp, #112]\n\t"
  "stp d12, d13, [sp, #128]\n\t"
  "stp d14, d15, [sp, #144]\n\t"
  "mov x20, x0\n\t"
  "mov x21, x1\n\t"
  "mov x22, x2\n\t"
  "blr x3\n\t"
  "ldp x19, x20, [sp, #16]\n\t"
  "ldp x21, x22, [sp, #32]\n\t"
  "ldp x23, x24, [sp, #48]\n\t"
  "ldp x25, x26, [sp, #64]\n\t"
  "ldp x27, x28, [sp, #80]\n\t"
  "ldp d8, d9, [sp, #96]\n\t"
  "ldp d10, d11, [sp, #112]\n\t"
  "ldp d12, d13, [sp, #128]\n\t"
  "ldp d14, d15, [sp, #144]\n\t"
  "ldp x29, x30, [sp], #160\n\t"
  "ret\n\t"
  ".size luaJ_enter_asm, .-luaJ_enter_asm\n\t"
  ".text\n"
);

#endif				/* } */

#endif
