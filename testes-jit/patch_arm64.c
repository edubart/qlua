/* patch_arm64.c -- jit_arch_patch, jit_arch_jump, jit_arch_veneer and
   jit_arch_nopjump against an independent decoder, at every border */
#include <stdio.h>
#include <stdint.h>
#include <stdlib.h>
#include <sys/mman.h>
#define ljit_c
#include "ljit_arm64.h"
static int bad;
#define CK(c) ((c) ? (void)0 : (void)(bad++, printf("line %d: %s (v %llx)\n", __LINE__, #c, (unsigned long long)v)))
static int64_t sx (uint64_t x, int n) { return (int64_t)(x << (64 - n)) >> (64 - n); }
static uint32_t rd (void *p) { uint32_t i; memcpy(&i, p, 4); return i; }
static void wr (void *p, uint32_t i) { memcpy(p, &i, 4); }
/* what the instruction refers to / its value */
static uint64_t dec (unsigned char *P, uint64_t in) {
  uint32_t i = rd(P); uint64_t pc = (uint64_t)P;
  if ((i & 0x7c000000) == 0x14000000) return pc + sx(i & 0x3ffffff, 26) * 4;
  if ((i & 0xff000010) == 0x54000000 || (i & 0x7e000000) == 0x34000000) return pc + sx((i >> 5) & 0x7ffff, 19) * 4;
  if ((i & 0x9f000000) == 0x90000000) return (pc & ~0xfffull) + (sx(((i >> 5) & 0x7ffff) << 2 | ((i >> 29) & 3), 21) << 12);
  if ((i & 0x7f800000) == 0x52800000 || (i & 0x7f800000) == 0x12800000 || (i & 0x7f800000) == 0x72800000) {
    int sh = ((i >> 21) & 3) * 16; uint64_t m = (uint64_t)((i >> 5) & 0xffff) << sh;
    uint64_t r = (i & 0x60000000) == 0x60000000 ? (in & ~(0xffffull << sh)) | m : (i & 0x40000000) ? m : ~m;
    return (i >> 31) ? r : (uint32_t)r;
  }
  if ((i & 0x3b000000) == 0x39000000) return (uint64_t)((i >> 10) & 0xfff) << ((i >> 30) & 3);
  if ((i & 0x7fc00000) == 0x11000000) return (i >> 10) & 0xfff;
  abort();
}
int main (void) {
  unsigned char *m = mmap(NULL, 1 << 20, 7, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
  unsigned char *P; int k, o; uint64_t v = 0;
  static const uint32_t br[] = { 0x14000000, 0x94000000, 0x17ffffff };
  static const uint32_t cb[] = { 0x54000000, 0x5400000d, 0xb4000013, 0x35ffffff, 0x54ffffe1 };
  for (o = 0; o < 8192; o += 4) {
    P = m + 65536 + o; uint64_t pc = (uint64_t)P;
    for (k = 0; k < 3; k++) {
      int64_t R = 1ll << 27, d[] = { -R, -R + 4, -4, 0, 4, R - 4 }, x[] = { -R - 4, R, R + 4, 1, 2, -1, 1ll << 40, INT64_MIN };
      for (int j = 0; j < 6; j++) { wr(P, br[k]); v = pc + d[j]; CK(jit_arch_patch(P, JIT_R_JUMP26, v)); CK(dec(P, 0) == v); CK((rd(P) ^ br[k]) >> 26 == 0); }
      for (int j = 0; j < 8; j++) { wr(P, br[k]); v = pc + x[j]; CK(!jit_arch_patch(P, JIT_R_JUMP26, v)); CK(rd(P) == br[k]); }
    }
    for (k = 0; k < 5; k++) {
      int64_t R = 1ll << 20, d[] = { -R, -R + 4, -4, 0, 4, R - 4 }, x[] = { -R - 4, R, 2, 1ll << 33 };
      for (int j = 0; j < 6; j++) { wr(P, cb[k]); v = pc + d[j]; CK(jit_arch_patch(P, JIT_R_BCOND19, v)); CK(dec(P, 0) == v); CK(((rd(P) ^ cb[k]) & 0xff00001f) == 0); }
      for (int j = 0; j < 4; j++) { wr(P, cb[k]); v = pc + x[j]; CK(!jit_arch_patch(P, JIT_R_BCOND19, v)); CK(rd(P) == cb[k]); }
    }
    { int64_t R = 1ll << 32, pg = pc & ~0xfffll, d[] = { -R, -R + 4096, -4096, -1, 0, 4095, 4096, R - 4096, R - 1 }, x[] = { -R - 1, R, R + 4096, 1ll << 45 };
      for (int j = 0; j < 9; j++) { wr(P, 0x9000001f); v = pg + d[j]; CK(jit_arch_patch(P, JIT_R_ADRP, v)); CK(dec(P, 0) == (v & ~0xfffull)); CK((rd(P) & 0x9f00001f) == 0x9000001f); }
      for (int j = 0; j < 4; j++) { wr(P, 0x90000003); v = pg + x[j]; CK(!jit_arch_patch(P, JIT_R_ADRP, v)); } }
  }
  P = m;
  { static const uint32_t ld[] = { 0x39400041, 0x79400041, 0xb9400041, 0xf9400041 }, ad = 0x91000041;
    for (k = 0; k < 4; k++)
      for (v = 0; v < 4200; v++) for (int hi = 0; hi < 2; hi++) {
        uint64_t s = v; int ok;
        if (hi) v += 0x7f1234567000ull;
        wr(P, ld[k]); ok = jit_arch_patch(P, JIT_R_LO12_0 + k, v);
        CK(ok == ((v & ((1u << k) - 1)) == 0 && (hi || v < 4096)));
        if (ok) { CK(dec(P, 0) == (v & 0xfff)); CK(((rd(P) ^ ld[k]) & ~(0xfffu << 10)) == 0); } else CK(rd(P) == ld[k]);
        v = s;
      }
    for (v = 0; v < 4096; v++) { wr(P, ad); CK(jit_arch_patch(P, JIT_R_LO12_0, v)); CK(dec(P, 0) == v); }
    for (v = 4096; v < 1u << 20; v += 16) { wr(P, ad); int ok = jit_arch_patch(P, JIT_R_LO12_0, v); CK(ok == (v >= 65536)); }  /* (a value above 64 K passes for an address) */
  }
  { static const uint64_t s[] = { 0, 1, 0xffff, 0x10000, 0x7fffffff, 0x80000000, 0xffffffff, 0x100000000, 0xffffffffffff, 0x1000000000000,
      0xb400007fdeadbee0, ~0ull, -1ull << 16, (-1ull << 16) - 1, (uint64_t)INT32_MIN, (uint64_t)INT32_MIN - 1, 0x8000000000000000, 0x123456789abcdef0 };
    for (k = 0; k < (int)(sizeof s / sizeof *s); k++) for (int again = 0; again < 2; again++) {
      uint64_t r; int ok; v = s[k];
      if (!again) { wr(P, 0x52a00000); wr(P + 4, 0x72800000); }              /* U32 */
      ok = jit_arch_patch(P, JIT_R_G1U, v) && jit_arch_patch(P + 4, JIT_R_G0, v);
      CK(ok == (v >> 32 == 0)); if (ok) { r = dec(P + 4, dec(P, 0)); CK(r == v); }
      if (!again) { wr(P + 8, 0xd2a00000); wr(P + 12, 0xf2800000); }         /* S32 */
      ok = jit_arch_patch(P + 8, JIT_R_G1S, v) && jit_arch_patch(P + 12, JIT_R_G0, v);
      CK(ok == ((int64_t)v == (int32_t)v)); if (ok) { r = dec(P + 12, dec(P + 8, 0)); CK(r == v); }
      if (!again) { wr(P + 16, 0xd2c00000); wr(P + 20, 0xf2a00000); wr(P + 24, 0xf2800000); }  /* abs */
      ok = jit_arch_patch(P + 16, JIT_R_G2U, v) && jit_arch_patch(P + 20, JIT_R_G1, v) && jit_arch_patch(P + 24, JIT_R_G0, v);
      CK(ok == (v >> 48 == 0)); if (ok) { r = dec(P + 24, dec(P + 20, dec(P + 16, 0))); CK(r == v); }
      if (!again) { wr(P + 28, 0xd2e00000); wr(P + 32, 0xf2c00000); wr(P + 36, 0xf2a00000); wr(P + 40, 0xf2800000); }
      ok = jit_arch_patch(P + 28, JIT_R_G3, v) && jit_arch_patch(P + 32, JIT_R_G2, v) && jit_arch_patch(P + 36, JIT_R_G1, v) && jit_arch_patch(P + 40, JIT_R_G0, v);
      CK(ok); r = dec(P + 40, dec(P + 36, dec(P + 32, dec(P + 28, 0)))); CK(r == v);
    } }
  { extern int abs (int); int (*f) (int) = (int (*) (int))(void *)(m + 4096);  /* the veneer runs */
    jit_arch_veneer(m + 4096, (void *)abs); __builtin___clear_cache((char *)m + 4096, (char *)m + 4112); CK(f(-7) == 7);
    jit_arch_jump(m + 8192, (uint64_t)(m + 4096)); __builtin___clear_cache((char *)m + 8192, (char *)m + 8196); CK(((int (*) (int))(void *)(m + 8192))(-9) == 9);
    jit_arch_nopjump(m + 8192); CK(rd(m + 8192) == 0xd503201f); wr(P, 0x94000001); jit_arch_nopjump(P); CK(rd(P) == 0x94000001);
    wr(P, 0x54000001); jit_arch_nopjump(P); CK(rd(P) == 0x54000001); }
  printf("%s\n", bad ? "FAILED" : "ok"); return bad != 0;
}
