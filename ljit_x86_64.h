/*
** $Id: ljit_x86_64.h $
** Copy-and-patch JIT: x86-64 backend (the only machine-specific runtime
** code; included by ljit.c only)
** See Copyright Notice in lua.h
**
** Interface every backend provides:
**   JIT_ARCH_NAME, JIT_ARCH_NEAR_RANGE (reach of a pc-relative call/jump),
**   JIT_ARCH_VENEER_SIZE
**   jit_arch_patch(P, kind, v): write relocation 'kind' (JIT_R_*) at P,
**     where v = S + A is absolute; returns 0 when 'v' does not fit
**   jit_arch_veneer(at, target): far jump to 'target' at 'at'
**   jit_arch_flush(p, n): make new code visible to instruction fetch
**   jit_arch_nops(p, n): fill n bytes with no-op instructions (padding
**     that execution may fall through)
**   luaJ_enter_asm(L, ci, base, target): normal-ABI trampoline into
**     compiled code; saves the callee-saved registers, pins L/ci/base in
**     the stencil registers (r12/r13/r14) and calls 'target'; returns
**     the tagged CallInfo* the code returned
*/

#ifndef ljit_x86_64_h
#define ljit_x86_64_h

#include <stdint.h>
#include <string.h>

#define JIT_ARCH_NAME		"x86_64"
#define JIT_ARCH_NEAR_RANGE	((int64_t)1 << 31)
#define JIT_ARCH_VENEER_SIZE	14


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


/* jmp *0(%rip); .quad target */
static void jit_arch_veneer (unsigned char *at, const void *target) {
  static const unsigned char op[6] = { 0xff, 0x25, 0, 0, 0, 0 };
  uint64_t t = (uint64_t)(uintptr_t)target;
  memcpy(at, op, 6);
  memcpy(at + 6, &t, 8);
}


/* fill 'n' bytes at 'p' with as few NOP instructions as possible
   (recommended multi-byte forms, valid on every x86-64 CPU) */
static void jit_arch_nops (unsigned char *p, size_t n) {
  static const unsigned char nop[9][9] = {
    { 0x90 },
    { 0x66, 0x90 },
    { 0x0f, 0x1f, 0x00 },
    { 0x0f, 0x1f, 0x40, 0x00 },
    { 0x0f, 0x1f, 0x44, 0x00, 0x00 },
    { 0x66, 0x0f, 0x1f, 0x44, 0x00, 0x00 },
    { 0x0f, 0x1f, 0x80, 0x00, 0x00, 0x00, 0x00 },
    { 0x0f, 0x1f, 0x84, 0x00, 0x00, 0x00, 0x00, 0x00 },
    { 0x66, 0x0f, 0x1f, 0x84, 0x00, 0x00, 0x00, 0x00, 0x00 },
  };
  while (n > 0) {
    size_t k = n > 9 ? 9 : n;
    memcpy(p, nop[k - 1], k);
    p += k; n -= k;
  }
}


/* x86 keeps instruction fetch coherent with stores */
#define jit_arch_flush(p,n)	((void)(p), (void)(n))


/*
** Trampoline: SysV in (rdi = L, rsi = ci, rdx = base, rcx = target).
** 6 pushes + 8 bytes keep %rsp 16-byte aligned at the 'call', so the
** stencils see the normal SysV stack alignment for their helper calls.
** Compiled code never returns here except through 'ret' (stackless
** calls), and errors leave it through longjmp, which restores everything.
*/
uintptr_t luaJ_enter_asm (lua_State *L, CallInfo *ci, StkId base,
                          const void *target)
                          __attribute__((visibility("hidden")));
__asm__(
  ".text\n\t"
  ".p2align 4\n\t"
  ".globl luaJ_enter_asm\n\t"
  ".hidden luaJ_enter_asm\n\t"
  ".type luaJ_enter_asm, @function\n"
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
  ".size luaJ_enter_asm, .-luaJ_enter_asm\n\t"
  ".text\n"
);

#endif
