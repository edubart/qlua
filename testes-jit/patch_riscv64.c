/*
** patch_riscv64.c -- jit_arch_patch and jit_arch_veneer (ljit_riscv64.h) at
** their borders: what the patched instructions compute, by an interpreter of
** those few.  Run by port.sh riscv64
*/

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/mman.h>

#define ljit_c
#include "ljit_riscv64.h"

static int bad;
#define CK(c) ((c) ? (void)0 : (void)(bad++,  \
	printf("line %d: %s (%llx)\n", __LINE__, #c, (unsigned long long)v)))

/* run 'n' instructions from P; x[]: registers; returns where control goes,
   or the address of the last load or store */
static uint64_t x[32];
static uint64_t run (unsigned char *P, int n) {
  uint64_t pc = (uint64_t)P, at = 0;
  for (; n > 0; n--) {
    uint32_t i, rd, rs; int64_t I;
    memcpy(&i, (void *)pc, 4);
    rd = i >> 7 & 31; rs = i >> 15 & 31; I = (int32_t)i >> 20;
    switch (i & 0x7f) {
      case 0x17: x[rd] = pc + (uint64_t)(int64_t)(int32_t)(i & 0xfffff000u); break;
      case 0x37: x[rd] = (uint64_t)(int64_t)(int32_t)(i & 0xfffff000u); break;
      case 0x1b: x[rd] = (uint64_t)(int64_t)(int32_t)(x[rs] + (uint64_t)I); break;
      case 0x13: x[rd] = (i >> 12 & 7) == 1 ? x[rs] << (I & 63) : x[rs] + (uint64_t)I; break;
      case 0x33: x[rd] = x[rs] + x[i >> 20 & 31]; break;
      case 0x03: at = x[rs] + (uint64_t)I; break;
      case 0x23: at = x[rs] + (uint64_t)((int64_t)((int32_t)i >> 25) * 32 + rd); break;
      case 0x67: return (x[rs] + (uint64_t)I) & ~(uint64_t)1;
      case 0x6f: return pc + (uint64_t)((int64_t)((int32_t)i >> 31) * (1 << 20) +
        (int64_t)((i & 0xff000u) | (i >> 9 & 0x800u) | (i >> 20 & 0x7feu)));
      default: abort();
    }
    x[0] = 0; pc += 4;
  }
  return at;
}

static void put (unsigned char *P, const uint32_t *w, int n) { memcpy(P, w, 4 * (size_t)n); }

int main (void) {
  static const uint32_t jump[] = { 0x317, 0x30067 }, call[] = { 0x97, 0x80e7 }, jal[] = { 0x6f },
    load[] = { 0x797, 0x7b783 }, store[] = { 0x717, 0xf73023 }, lla[] = { 0x797, 0x78793 },
    i32[] = { 0x7b7, 0x7879b }, slot[] = { 0x60793 },
    abs64[] = { 0x7b7, 0x7879b, 0x2079793, 0x737, 0x7071b, 0xe787b3 };
  static const int64_t M = 1 << 20, G = (int64_t)1 << 31;
  const int64_t d[] = { 0, 4, -4, 2046, 2048, 2050, -2048, -2050, 4094, 4096, 0x7fffe, 0x80000, -0x80000, M - 2, -M,
    M, -M - 2, M + 2048, G - 0x802, -G };  /* (all reach) */
  const int64_t far[] = { G - 0x800, G, -G - 2, (int64_t)1 << 40, INT64_MIN, 1, 4097 };
  unsigned char *m = (unsigned char *)mmap(NULL, 1 << 16, PROT_READ | PROT_WRITE | PROT_EXEC,
                                           MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
  uint64_t v = 0;
  int j, k, o;
  for (o = 0; o < 8192; o += 4) {
    unsigned char *P = m + o;
    for (k = 0; k < 2; k++) {
      put(P, k ? call : jump, 2);  /* (then patched over and over) */
      for (j = 0; j < (int)(sizeof(d) / sizeof(*d)); j++) {
        v = (uint64_t)P + (uint64_t)d[j];
        CK(jit_arch_patch(P, JIT_R_JUMP, v) && run(P, 2) == v);
        CK((P[0] == 0x6f) == (k == 0 && d[j] >= -M && d[j] < M));
        if (k == 1) CK((P[4] & 0x80) != 0 && (P[5] & 0xf) == 0);  /* links ra */
      }
      for (j = 0; j < 7; j++) { v = (uint64_t)P + (uint64_t)far[j]; CK(!jit_arch_patch(P, JIT_R_JUMP, v)); }
    }
    put(P, jal, 1);
    for (j = 0; j < 20; j++) {
      int ok = d[j] >= -M && d[j] < M && (d[j] & 1) == 0;
      v = (uint64_t)P + (uint64_t)d[j];
      CK(jit_arch_patch(P, JIT_R_JAL20, v) == ok && (!ok || run(P, 1) == v));
    }
    for (k = 0; k < 3; k++)
      for (j = 0; j < 27; j++) {
        int64_t dd = j < 20 ? d[j] : far[j - 20];
        int ok = dd >= -G && dd < G - 0x800;
        v = (uint64_t)P + (uint64_t)dd;
        put(P, k == 0 ? load : k == 1 ? store : lla, 2);
        CK(jit_arch_patch(P, JIT_R_PCHI, v) == ok);
        if (!ok) continue;
        CK(jit_arch_patch(P + 4, k == 1 ? JIT_R_PCLO_S : JIT_R_PCLO_I, v));
        CK(k == 2 ? (run(P, 2), x[15] == v) : run(P, 2) == v);
      }
  }
  put(m, i32, 2); put(m + 16, abs64, 6); put(m + 64, slot, 1);
  for (j = 0; j < 64; j++)
    for (k = -2049; k <= 2049; k++) {
      int ok;
      v = ((uint64_t)1 << j) + (uint64_t)(int64_t)k;
      if (k & 1) v = ~v;
      ok = ((int64_t)v == (int32_t)v);
      CK(jit_arch_patch(m, JIT_R_HI20, v) == ok);
      if (ok) { CK(jit_arch_patch(m + 4, JIT_R_LO12, v)); run(m, 2); CK(x[15] == v); }
      CK(jit_arch_patch(m + 16, JIT_R_ABS64, v)); run(m + 16, 6); CK(x[15] == v);
      x[12] = 1000; ok = v < 2048;
      CK(jit_arch_patch(m + 64, JIT_R_SLOT, v) == ok);
      if (ok) { run(m + 64, 1); CK(x[15] == 1000 + v); }
    }
  jit_arch_veneer(m + 4096, (void *)&abs);  /* (this one runs) */
  CK(jit_arch_flush(m + 4096, 32));
  { int (*f) (int) = (int (*) (int))(void *)(m + 4096); CK(f(-7) == 7); }
  printf("%s\n", bad ? "FAILED" : "patches at all borders: ok");
  return bad != 0;
}
