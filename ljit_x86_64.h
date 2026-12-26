/*
** $Id: ljit_x86_64.h $
** Copy-and-patch JIT: x86-64 backend.  All that the C files know about
** the machine is here (the makefile has the compile flags of the
** stencils, ljitgen_x86_64.lua what the generator knows)
** See Copyright Notice in lua.h
**
** Interface every backend provides (included by ljit.h):
**
** to all files
**   JIT_PN: attribute of the stencils' calling convention: L, ci and base
**     in the first three argument registers, at least 6 arguments in
**     registers; preserve_none where the compiler has it
**   JIT_ARCH_JUMPSIZE: size of a stencil's final jump to a code hole
**     (JitStencil.tail_hole), dropped when it leads to the next item
**   JIT_ARCH_PAD: byte that fills gaps in the code (traps if executed)
**   luaJ_numop2_(ins,r,a,b): (optional) 'r = a ins b' for doubles, 'ins'
**     add or mul, with the operands in this order (ljit_numop.h)
**
** to the stencils (ljit_stencil.h says what each one is for)
**   JIT_U32(h) JIT_S32(h) JIT_U64(h) JIT_ADDR(h) JIT_FNADDR(f)
**   JIT_DADDR(h) JIT_DATA(h) JIT_DATAATTR JIT_ISNZ(m)
**   JIT_PLUS(p,h): pointer 'p' plus the value of hole 'h', a byte offset
**     in [0, 4096): slots, frame sizes and upvalues
**   JIT_PLUSOPAQUE(p,h): the same, computed where it stands
**   for tier 2: JIT_T2_I3, JIT_T2_I4: names of two registers that C
**     functions preserve and that are no argument of a stencil
**     (preserve_none: up to 6 integers and 8 floats), or not defined:
**     then they are arguments (clang: 10 integers and 8 floats);
**     JIT_SCRATCH: with them, the name of a third register, that no stencil
**     has for an argument; C functions may destroy it; JIT_T2_I7: a fourth, for
**     values; with JIT_T2_I7SAVED C functions preserve it; JIT_T2_MOVED(r):
**     (optional) the argument 'r' of a stencil moves elsewhere here, on a rare
**     path; JIT_T2_PINNED(i1,i2): (optional) I1 and I2
**     are in their registers here (else GCC moves them aside and back in
**     stencils with several ends); JIT_F2IGO(n,v,l), JIT_I2DT(i) and JIT_FTMP: (optional,
**     see there)
**     JIT_V64(h): any 64-bit value; JIT_DECJNZ(c,l); JIT_I2D(i): (optional)
**     an integer as a double; JIT_SHIFTK(ins,o,x,h): (optional) 'x o h' for a
**     shift 'o' (instruction 'ins') by a hole in [0, 63]; JIT_PLUSIDX(i,h):
**     (optional) integer 'i' plus a value in [0, 255] minus 128;
**     JIT_PLUSS32(i,h): (optional) 'i' plus any int32;
**     JIT_F2I(f): (optional) a double truncated, LUA_MININTEGER if that is no
**     integer
**
** to ljit.c
**   JIT_R_*: relocation kinds (ljitgen writes these names)
**   JIT_ARCH_ISCALL(kind): is it a call or a jump (which can go through a
**     veneer), not an address?
**   JIT_ARCH_NEAR: the arena must be so near the executable, or 0:
**     anywhere
**   JIT_ARCH_CALLRANGE (reach of a pc-relative call), JIT_ARCH_VENEERSIZE
**   jit_arch_patch(P, kind, v): write relocation 'kind' at P, where
**     v = S + A is absolute; returns 0 when 'v' does not fit; it may be
**     called again for the same P
**     (if a branch cannot reach in a function with over 1 MB of code, the
**     function stays in the interpreter)
**   jit_arch_nopjump(P): the jump whose operand is at P goes to the next
**     instruction: replace it by nothing (tier 2)
**   jit_arch_veneer(at, target): far jump to 'target' at 'at'
**   jit_arch_flush(p, n): make new code visible to instruction fetch; 0 if
**     the system refuses (only the first call is checked)
**   luaJ_enter_asm(L, ci, base, target): trampoline into compiled code, a
**     function with attribute JIT_ENTERABI: saves the registers its caller
**     needs, puts L, ci and base in those of the stencils and calls
**     'target'; returns the tagged CallInfo* the code returned.  (With
**     clang a macro: clang does all that itself, in whatever registers its
**     version has for preserve_none.  GCC would have to know of I3 and I4)
*/

#ifndef ljit_x86_64_h
#define ljit_x86_64_h

#include <stdint.h>
#include <string.h>

/* L = r12, ci = r13, base = r14 */
#if defined(_WIN64)
/* the registers of the other systems; the C functions that stencils call have
   the convention of Windows, which preserves rbx and rbp too */
#define JIT_PN		__attribute__((preserve_none, sysv_abi))
#else
#define JIT_PN		__attribute__((preserve_none))
#endif
#define JIT_ARCH_JUMPSIZE	5	/* jmp rel32 */
#define JIT_ARCH_PAD	0xcc	/* int3 */

/* the 2-operand form takes 'a' in the destination register; (clang always
   chooses the memory of "xm") */
#if defined(__clang__)
#define JIT_XM		"x"
#else
#define JIT_XM		"xm"
#endif
#if defined(__SSE2_MATH__)
#if defined(__AVX__)
#define luaJ_numop2_(ins,r,a,b)  \
  __asm__("v" #ins "sd %2, %1, %0" : "=x" (r) : "x" (a), JIT_XM (b))
#else
#define luaJ_numop2_(ins,r,a,b)  \
  __asm__(#ins "sd %2, %0" : "=x" (r) : "0" (a), JIT_XM (b))
#endif
#endif


#if defined(ljit_stencil_h)	/* { stencils */

#if defined(__FMA__) && !defined(__FP_FAST_FMA)
#define __FP_FAST_FMA	1	/* (clang does not say so on x86) */
#endif

/* u32: value in [0, 2^31); GCC folds it into imm32/disp32.  JIT_PLUS: loads
   and stores use base+disp32 directly */
#if !defined(_WIN64)
#define JIT_U32(h)	((uintptr_t)_JIT_##h)
#define JIT_PLUS(p,h)	((char *)(p) + JIT_U32(h))
#else	/* (there it takes every address PC-relatively) */
static inline __attribute__((always_inline, const))
uintptr_t jit_u32 (const void *s) {
  uintptr_t v; __asm__("movl $%c1, %k0" : "=r"(v) : "i"(s)); return v;
}
static inline __attribute__((always_inline, const))
char *jit_plus (const void *p, const void *s) {
  char *r; __asm__("leaq %c1(%2), %0" : "=r"(r) : "i"(s), "r"(p)); return r;
}
#define JIT_U32(h)	jit_u32(_JIT_##h)
#define JIT_PLUS(p,h)	jit_plus(p, _JIT_##h)
#endif
/* 'i' plus a value in [0, 255] minus 128: in one byte (disp32 made loops with
   many array accesses up to 12% slower) */
#if !defined(_WIN64)
#define JIT_PLUSIDX(i,h)	({ uint64_t v_;  \
	__asm__("leaq 1(%2), %0\n\t.reloc .-1, R_X86_64_8, %c1-128"  \
	        : "=r"(v_) : "i"(_JIT_##h), "r"((int64_t)(i))); v_; })
#endif
/* 'i' plus any int32 */
#define JIT_PLUSS32(i,h)	({ int64_t v_;  \
	__asm__("leaq %c1(%2), %0" : "=r"(v_) : "i"(_JIT_##h), "r"((int64_t)(i))); v_; })
/* is the byte 'm' in memory the value of hole 'h', at most 127? */
#if !defined(_WIN64) && !defined(__clang__)
#define JIT_EQ8(m,h)	({ int f_;  \
	__asm__("cmpb $1, %b1\n\t.reloc .-1, R_X86_64_8, %c2"  \
	        : "=@cce"(f_) : "qm"(m), "i"(_JIT_##h)); f_; })
/* the byte 'm' := the constant h */
#define JIT_SET8(m,h)	__asm__("movb $1, %0\n\t.reloc .-1, R_X86_64_8, %c1"  \
	                        : "=m"(m) : "i"(_JIT_##h));
#endif
/* 'cvttsd2si': LUA_MININTEGER for NaN and what is out of range */
#define JIT_F2I(f)	({ int64_t i_;  \
	__asm__("cvttsd2siq %1, %0" : "=r"(i_) : "x"((double)(f))); i_; })
/* s32: any int32; 'movq $imm32' is sign-extending (R_X86_64_32S only) */
#define JIT_S32(h)	({ int64_t v_;  \
	__asm__("movq $%c1, %0" : "=r"(v_) : "i"(_JIT_##h)); v_; })
/* the same as an immediate or a displacement (with mutation points, and always on
   Windows, it gets into a register, where the sign matters) */
#if !defined(LUAJ_MUTATE) && !defined(_WIN64)
#define JIT_DISP(h)	JIT_U32(h)
#endif
/* u64: any 64-bit value (movabs, R_X86_64_64) */
#define JIT_U64(h)	({ uint64_t v_;  \
	__asm__("movabs $%c1, %0" : "=r"(v_) : "i"(_JIT_##h)); v_; })
/* address of code hole 'h' as a value (RIP-relative lea) */
#define JIT_ADDR(h)	({ void *v_;  \
	__asm__("leaq %c1(%%rip), %0" : "=r"(v_) : "i"(_JIT_##h)); v_; })
/* address of external function 'f' as a value */
#define JIT_FNADDR(f)	({ void *v_;  \
	__asm__("leaq %c1(%%rip), %0" : "=r"(v_) : "i"(f)); v_; })
/* address of data hole 'h' as a value (never let GCC materialize it:
   in the small code model it would use an absolute imm32) */
#define JIT_DADDR(h)	({ __typeof__(&_JIT_##h) v_;  \
	__asm__("leaq %c1(%%rip), %0" : "=r"(v_) : "i"(&_JIT_##h)); v_; })
#define JIT_DATA(h)	(_JIT_##h)	/* (GCC accesses it directly) */
#if defined(__ELF__)
#define JIT_DATAATTR	weak, visibility("hidden")
#else
#define JIT_DATAATTR	/* empty */
#endif

/* by an opaque 'lea' */
#define JIT_PLUSOPAQUE(p,h)	({ char *p_;  \
	__asm__("leaq %c1(%2), %0" : "=r"(p_) : "i"(_JIT_##h), "r"(p));  \
	p_; })

/* is the field 'm' in memory not zero?  (one fused compare and branch; GCC
   loads it into a register first) */
#if defined(__clang__)
#define JIT_ISNZ(m)	((m) != 0)
/* an integer as a double: without the 'xorps', which clang leaves out, it
   waits for the last value of the register (in the next stencil's loop) */
#define JIT_I2D(i)	({ double d_ = 0;  \
	__asm__("cvtsi2sdq %1, %0" : "+x"(d_) : "r"((int64_t)(i))); d_; })
#else
#define JIT_ISNZ(m)	({ int f_;  \
	__asm__("cmp%z1 $0, %1" : "=@ccne"(f_) : "m"(m)); f_; })
#endif
/* the 32-bit field 'm' in memory gets the value of hole 'h', not by a register */
#define JIT_SETU32(m,h)	__asm__("movl %1, %0" : "=m"(m) : "i"(_JIT_##h))
/* tier 2: I0-I2 in r15, rdi, rsi, F0-F7 in xmm0-xmm7 */
#if !defined(__clang__)	/* (clang: arguments, in rdx, rcx and r8) */
#define JIT_T2_I3	"rbx"
#define JIT_T2_I4	"rbp"
#define JIT_SCRATCH	"r11"
#define JIT_T2_I7	"r9"
#define JIT_T2_PINNED(i1,i2)	__asm__ ("" : : "D"(i1), "S"(i2));
#define JIT_T2_MOVED(r)  \
	{ __typeof__(r) m_; __asm__ ("movq %1, %0" : "=rm"(m_) : "r"(r)); r = m_; }
#endif
#define JIT_V64(h)	JIT_U64(h)
#if !defined(_WIN64)	/* (COFF has no 8-bit relocation) */
#define JIT_SHIFTK(ins,o,x,h)	({ __typeof__(x) v_ = (x);  \
	__asm__(#ins "q %1, %0" : "+r"(v_) : "i"(_JIT_##h) : "cc"); v_; })
#endif
#define JIT_FREG	"x"	/* asm constraint: a float register */
/* 'if (c-- != 0) goto l' for an integer register */
#define JIT_DECJNZ(c,l)  \
	__asm__ goto("subq $1, %0; jnc %l[" #l "]" : "+r"(c) : : "cc" : l)
/* the same in memory */
#define JIT_DECJNZM(c,l)  \
	__asm__ goto("subq $1, %0; jnc %l[" #l "]" : "+m"(c) : : "cc" : l)
/* n = the integer part of the float 'v', or 'goto l' (out of range, NaN, and
   for the least integer) */
#define JIT_F2IGO(n,v,l)  \
	__asm__ goto("cvttsd2siq %1, %0; cmpq $1, %0; jo %l[" #l "]"  \
	             : "=r"(n) : JIT_FREG(v) : "cc" : l)
/* JIT_I2D in a register that no argument has (GCC would take one of theirs and
   save it) */
#define JIT_FTMP	__asm__("xmm8")
#define JIT_I2DT(i)	({ register double d_ JIT_FTMP;  \
	__asm__("pxor %0, %0; cvtsi2sdq %1, %0" : "=x"(d_) : "r"((int64_t)(i))); d_; })

#endif				/* } */


#if defined(ljit_c)		/* { ljit.c */

/* rel32 calls reach the helpers from everywhere in the arena */
#define JIT_ARCH_NEAR	((int64_t)1 << 31)
#define JIT_ARCH_CALLRANGE	((int64_t)1 << 31)
#define JIT_ARCH_VENEERSIZE	14

enum { JIT_R_ABS64, JIT_R_ABS8, JIT_R_ABS32, JIT_R_ABS32S, JIT_R_PC32 };

/* (stencils take addresses of functions of the executable only: they are
   near, and need no veneer) */
#define JIT_ARCH_ISCALL(kind)	1


static int jit_arch_patch (unsigned char *P, int kind, uint64_t v) {
  switch (kind) {
    case JIT_R_ABS64:
      memcpy(P, &v, 8);
      return 1;
    case JIT_R_ABS32: {
      uint32_t x = (uint32_t)v;
      if (v != (uint64_t)x) return 0;
      memcpy(P, &x, 4);
      return 1;
    }
    case JIT_R_ABS32S: {
      int32_t x = (int32_t)v;
      if ((int64_t)v != (int64_t)x) return 0;
      memcpy(P, &x, 4);
      return 1;
    }
    case JIT_R_ABS8:
      *P = (unsigned char)v;
      return v + 128 < 256;
    case JIT_R_PC32: {
      int64_t d = (int64_t)(v - (uint64_t)(uintptr_t)P);
      int32_t x = (int32_t)d;
      if (d != (int64_t)x) return 0;
      memcpy(P, &x, 4);
      return 1;
    }
    default:
      return 0;
  }
}


/* the 5-byte jump whose rel32 is at 'P' leads to the next instruction:
   make it a 5-byte nop */
static void jit_arch_nopjump (unsigned char *P) {
  static const unsigned char op[5] = { 0x0f, 0x1f, 0x44, 0, 0 };
  if (P[-1] == 0xe9) memcpy(P - 1, op, 5);
}


/* jmp *0(%rip); .quad target */
static void jit_arch_veneer (unsigned char *at, const void *target) {
  static const unsigned char op[6] = { 0xff, 0x25, 0, 0, 0, 0 };
  uint64_t t = (uint64_t)(uintptr_t)target;
  memcpy(at, op, 6);
  memcpy(at + 6, &t, 8);
}


/* x86 keeps instruction fetch coherent with stores */
#define jit_arch_flush(p,n)	((void)(p), (void)(n), 1)


/*
** Trampoline: SysV in (rdi = L, rsi = ci, rdx = base, rcx = target).
** 6 pushes + 8 bytes keep %rsp 16-byte aligned at the 'call', so the
** stencils see the normal SysV stack alignment for their helper calls.
** Compiled code never returns here except through 'ret' (stackless
** calls), and errors leave it through longjmp, which restores everything.
*/
#if defined(__clang__)
#define luaJ_enter_asm(L,ci,b,to)	((JitCont)(to))(L, ci, b)
#else
#if defined(_WIN64)
#define JIT_ENTERABI	__attribute__((sysv_abi))
#else
#define JIT_ENTERABI	/* empty */
#endif
__asm__(
  ".text\n\t"
  ".p2align 4\n\t"
  ".globl luaJ_enter_asm\n\t"
#if defined(__ELF__)
  ".hidden luaJ_enter_asm\n\t"
  ".type luaJ_enter_asm, @function\n"
#endif
  "luaJ_enter_asm:\n\t"
  "pushq %rbp\n\t"
  "pushq %rbx\n\t"
  "pushq %r12\n\t"
  "pushq %r13\n\t"
  "pushq %r14\n\t"
  "pushq %r15\n\t"
  "subq $8, %rsp\n\t"
  "movq %rdi, %r12\n\t"
  "movq %rsi, %r13\n\t"
  "movq %rdx, %r14\n\t"
  "callq *%rcx\n\t"
  "addq $8, %rsp\n\t"
  "popq %r15\n\t"
  "popq %r14\n\t"
  "popq %r13\n\t"
  "popq %r12\n\t"
  "popq %rbx\n\t"
  "popq %rbp\n\t"
  "retq\n\t"
#if defined(__ELF__)
  ".size luaJ_enter_asm, .-luaJ_enter_asm\n\t"
#endif
  ".text\n"
);
#endif

#endif				/* } */

#endif
