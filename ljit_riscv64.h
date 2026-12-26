/*
** $Id: ljit_riscv64.h $
** Copy-and-patch JIT: riscv64 (rv64g, lp64d) backend; the interface is
** described in ljit_x86_64.h
** See Copyright Notice in lua.h
**
** GCC has no 'preserve_none' here: stencils are C functions like any
** other, with everything in argument registers: L, ci, base, I0-I2 in
** a0-a5, F0-F7 in fa0-fa7.  The few that call a helper and go on save what
** they need around it; the slow paths are tail calls, which need nothing.
**
** Values are part of the instructions.  Jumps to code holes and calls are
** 'auipc' and 'jr' (2 GB), as GCC writes them; a jump is patched to a 'jal'
** (1 MB) when that reaches.  The arena is anywhere: helpers are called
** through veneers in its first page.
**
** A frame with more than 127 slots does not fit the 12 bits of 'addi': its
** function stays in the interpreter (or a loop that inlines so much in
** tier 1).
**
** Landing pads (Zicfilp): neither stencils nor the arena have any.  The
** makefile leaves ljit.o unmarked, so that no system enforces them.
*/

#ifndef ljit_riscv64_h
#define ljit_riscv64_h

#include <stdint.h>
#include <string.h>

#define JIT_PN		/* the C convention */
#define JIT_ARCH_JUMPSIZE	8	/* auipc, jr */
#define JIT_ARCH_PAD	0	/* (an illegal instruction) */

/* (no 'luaJ_numop2_': every operation returns the canonical NaN) */


#if defined(ljit_stencil_h)	/* { stencils */

/* ('const' functions: see ljit_arm64.h; '.reloc' makes one relocation for a
   sequence of instructions, or for an 'addi' that takes the whole value) */
#define JIT_VALUE(name,T,code)  \
	static inline __attribute__((always_inline, const))  \
	T name (const void *s) {  \
	  T v; __asm__(code : "=r"(v) : "i"(s)); return v; }

/* any int32 (addiw wraps around) */
JIT_VALUE(jit_32, int64_t, "lui %0, %%hi(%1)\n\t"
                           "addiw %0, %0, %%lo(%1)")
JIT_VALUE(jit_addr, void *, "lla %0, %1")

/* any 64-bit value */
static inline __attribute__((always_inline, const))
uintptr_t jit_64 (const void *s) {
  uintptr_t v, t;
  __asm__(".reloc ., R_RISCV_64, %2\n\t"
          "lui %0, 0\n\t"
          "addiw %0, %0, 0\n\t"
          "slli %0, %0, 32\n\t"
          "lui %1, 0\n\t"
          "addiw %1, %1, 0\n\t"
          "add %0, %0, %1" : "=&r"(v), "=&r"(t) : "i"(s));
  return v;
}

static inline __attribute__((always_inline, const))
char *jit_plus (const void *p, const void *s) {
  char *r;
  __asm__(".reloc ., R_RISCV_TPREL_LO12_I, %2\n\t"
          "addi %0, %1, 0" : "=r"(r) : "r"(p), "i"(s));
  return r;
}

#define JIT_U32(h)	((uintptr_t)jit_32(_JIT_##h))
#define JIT_S32(h)	jit_32(_JIT_##h)
#define JIT_U64(h)	((uint64_t)jit_64(_JIT_##h))
#define JIT_V64(h)	JIT_U64(h)
#define JIT_FREG	"f"	/* asm constraint: a float register */
#define JIT_FNADDR(f)	((void *)jit_64((const void *)(f)))
#define JIT_ADDR(h)	jit_addr((const void *)_JIT_##h)
#define JIT_DADDR(h)	(&_JIT_##h)
#define JIT_DATA(h)	(_JIT_##h)
#define JIT_DATAATTR	visibility("hidden")

#define JIT_PLUS(p,h)	jit_plus(p, _JIT_##h)
#define JIT_PLUSOPAQUE(p,h)	jit_plus(p, _JIT_##h)

#define JIT_ISNZ(m)	((m) != 0)

/* rv64g has no instruction for these, and GCC would call a function */
#define JIT_ZEROS(name,test,op)  \
	static inline __attribute__((always_inline, const))  \
	int name (uint64_t x) {  \
	  int n = 0, k;  \
	  for (k = 32; k != 0; k >>= 1)  \
	    if ((test) == 0) { n += k; x = x op k; }  \
	  return n; }
JIT_ZEROS(jit_ctz, x << (64 - k), >>)
JIT_ZEROS(jit_clz, x >> (64 - k), <<)
#define JIT_CTZ(x)	jit_ctz(x)
#define JIT_CLZ(x)	({ uint64_t x_ = (x); jit_clz(x_) + (x_ == 0); })

#define JIT_T2_I3	"s2"
#define JIT_T2_I4	"s3"
#define JIT_SCRATCH	"t6"
#define JIT_T2_I7	"s4"
#define JIT_T2_I7SAVED
#define JIT_DECJNZ(c,l)  \
	{ lua_Unsigned c_ = l_castS2U(c);  \
	  (c) = l_castU2S(c_ - 1u); if (c_ != 0) goto l; }

#endif				/* } */


#if defined(ljit_c)		/* { ljit.c */

#define JIT_ARCH_NEAR	0
#define JIT_ARCH_CALLRANGE	((int64_t)1 << 31)
#define JIT_ARCH_VENEERSIZE	24

/* JAL20: jal, between the parts of a stencil; JUMP: auipc and jalr; PCHI,
   PCLO_I, PCLO_S: auipc and what follows it, 'addi' and loads or stores;
   HI20, LO12: lui and addiw; SLOT: addi, all of a value below 2048;
   ABS64: the sequence of 'jit_64' */
enum { JIT_R_JAL20, JIT_R_JUMP, JIT_R_PCHI, JIT_R_PCLO_I, JIT_R_PCLO_S,
       JIT_R_HI20, JIT_R_LO12, JIT_R_SLOT, JIT_R_ABS64 };

#define JIT_ARCH_ISCALL(kind)	((kind) == JIT_R_JUMP)

#define fitsjal(d)	((d) >= -((int64_t)1 << 20) && (d) < ((int64_t)1 << 20))

/* instruction 'at' + 'k' with another immediate */
static void setimm (unsigned char *at, int k, uint32_t keep, uint32_t imm) {
  uint32_t i;
  memcpy(&i, at + 4 * k, 4);
  i = (i & keep) | (imm & ~keep);
  memcpy(at + 4 * k, &i, 4);
}
#define setu(at,k,v)	/* U: lui, auipc; for an 'addi' of the low bits */  \
	setimm(at, k, 0xfffu, (uint32_t)((uint64_t)(v) + 0x800))
#define seti(at,k,v)	/* I: addi, addiw, jalr, loads */  \
	setimm(at, k, 0xfffffu, (uint32_t)(v) << 20)
#define sets(at,k,v)	/* S: stores */  \
	setimm(at, k, 0x1fff07fu, ((uint32_t)(v) & 0xfe0u) << 20 |  \
	                          ((uint32_t)(v) & 0x1fu) << 7)

static uint32_t jalimm (int64_t d) {
  uint32_t u = (uint32_t)d;
  return (u & 0x100000u) << 11 | (u & 0x7feu) << 20 | (u & 0x800u) << 9 |
         (u & 0xff000u);
}

/* does 'd' fit 'lui' or 'auipc' and 12 bits? */
#define fits32(d)	((d) >= -((int64_t)1 << 31) &&  \
			 (d) < ((int64_t)1 << 31) - 0x800)

/* (C functions may have compressed instructions: their addresses are even) */
static int jit_arch_patch (unsigned char *P, int kind, uint64_t v) {
  int64_t d = (int64_t)(v - (uint64_t)(uintptr_t)P);
  switch (kind) {
    case JIT_R_JAL20:
      if ((d & 1) || !fitsjal(d)) return 0;
      setimm(P, 0, 0xfffu, jalimm(d));
      return 1;
    case JIT_R_JUMP: {
      static const uint32_t near[2] = { 0x6fu, 0x13u };  /* j; nop */
      static const uint32_t far[2] = { 0x317u, 0x30067u };  /* auipc; jr t1 */
      uint32_t i;
      memcpy(&i, P + 4, 4);
      if ((d & 1) || !fits32(d)) return 0;
      if ((i & 0xf80u) == 0) {  /* no link: a jump, not a call */
        memcpy(P, fitsjal(d) ? near : far, 8);
        if (fitsjal(d)) return jit_arch_patch(P, JIT_R_JAL20, v);
      }
      setu(P, 0, d); seti(P, 1, d);
      return 1;
    }
    case JIT_R_PCHI:
      if (!fits32(d)) return 0;
      setu(P, 0, d);
      return 1;
    case JIT_R_PCLO_I: seti(P, 0, d + 4); return 1;  /* (from the auipc) */
    case JIT_R_PCLO_S: sets(P, 0, d + 4); return 1;
    case JIT_R_HI20:
      if ((int64_t)v != (int64_t)(int32_t)v) return 0;
      setu(P, 0, v);
      return 1;
    case JIT_R_LO12: seti(P, 0, v); return 1;
    case JIT_R_SLOT:
      if (v >= 2048) return 0;
      seti(P, 0, v);
      return 1;
    case JIT_R_ABS64: {
      int32_t lo = (int32_t)v;
      uint64_t hi = (v - (uint64_t)(int64_t)lo) >> 32;
      setu(P, 0, hi); seti(P, 1, hi);
      setu(P, 3, lo); seti(P, 4, lo);
      return 1;
    }
    default:
      return 0;
  }
}


/* (tier 2) such a jump stays: it is a short one */
#define jit_arch_nopjump(P)	((void)(P))


/* auipc t1, 0; ld t1, 16(t1); jr t1; .quad target */
static void jit_arch_veneer (unsigned char *at, const void *target) {
  static const uint32_t op[4] = { 0x317u, 0x1033303u, 0x30067u, 0 };
  uint64_t t = (uint64_t)(uintptr_t)target;
  memcpy(at, op, 16);
  memcpy(at + 16, &t, 8);
}


/*
** (what '__builtin___clear_cache' calls: the vdso or the kernel, for all
** harts this process runs on or moves to.  Never a bare 'fence.i', which is
** for this hart only.)  Before the pages become executable, as on arm64.
** It is a system call, which a sandbox may refuse.
*/
extern int __riscv_flush_icache (void *, void *, unsigned long);
#define jit_arch_flush(p,n)  \
	(__riscv_flush_icache((char *)(p), (char *)(p) + (n), 0) == 0)


/*
** Trampoline: a0 = L, a1 = ci, a2 = base, as in stencils, a3 = target.
** Stencils preserve what C functions do, but for I3, I4 and I7.
*/
#define JIT_ENTERABI	/* empty */
__asm__(
  ".text\n\t"
  ".p2align 4\n\t"
  ".globl luaJ_enter_asm\n\t"
  ".hidden luaJ_enter_asm\n\t"
  ".type luaJ_enter_asm, @function\n"
  "luaJ_enter_asm:\n\t"
  "addi sp, sp, -32\n\t"
  "sd ra, 24(sp)\n\t"
  "sd s2, 16(sp)\n\t"
  "sd s3, 8(sp)\n\t"
  "sd s4, 0(sp)\n\t"
  "jalr a3\n\t"
  "ld ra, 24(sp)\n\t"
  "ld s2, 16(sp)\n\t"
  "ld s3, 8(sp)\n\t"
  "ld s4, 0(sp)\n\t"
  "addi sp, sp, 32\n\t"
  "ret\n\t"
  ".size luaJ_enter_asm, .-luaJ_enter_asm\n\t"
  ".text\n"
);

#endif				/* } */

#endif
