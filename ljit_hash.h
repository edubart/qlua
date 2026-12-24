/*
** $Id: ljit_hash.h $
** The hash of strings with the JIT, for lstring.c: as Lua's it depends on
** all bytes and the seed, but it reads 8 bytes at a time.  And the digits of
** numbers, written 8 at a time: a load of what several stores have just
** written has to wait for the cache
** See Copyright Notice in lua.h
*/

#ifndef ljit_hash_h
#define ljit_hash_h

#include <string.h>

#include "llimits.h"

/* a string of one character: all differ in the last 8 bits */
#define luaS_hashchar(seed,c)	((seed) ^ cast_uint(c))

static inline unsigned load4 (const char *p) {
  unsigned w;
  memcpy(&w, p, 4);
  return w;
}
static inline unsigned long long load8 (const char *p) {
  unsigned long long w;
  memcpy(&w, p, 8);
  return w;
}

/*
** Each step folds a product of 128 bits. Reads nothing outside the string
** (parts may overlap).
*/
#define HASHMUL		0x9E3779B97F4A7C15u  /* (golden ratio) */
static inline __attribute__((always_inline))
unsigned luaS_hash (const char *str, size_t l, unsigned seed) {
  unsigned long long h = seed ^ l * HASHMUL;
  const char *end = str + l;
  __extension__ unsigned __int128 p;
  if (l == 1) return luaS_hashchar(seed, cast_byte(*str));
  for (; end - str > 8; str += 8) {
    p = h ^ load8(str);
    p *= HASHMUL;
    h = (unsigned long long)p ^ (unsigned long long)(p >> 64);
  }
  if (l >= 8) h ^= load8(end - 8);
  else if (l >= 4)
    h ^= load4(str) ^ (unsigned long long)load4(end - 4) << 32;
  else if (l > 0)
    h ^= cast_byte(str[0]) | cast_uint(cast_byte(str[1])) << 8 |
         cast_uint(cast_byte(end[-1])) << 16;
  p = h;
  p *= HASHMUL;
  return cast_uint(p) ^ cast_uint(p >> 64);
}

/* the 8 decimal digits of 'u' (values, the first one in the lowest byte) */
static inline unsigned long long jit_8digits (unsigned u) {
  unsigned long long x = u / 10000 | (unsigned long long)(u % 10000) << 32;
  unsigned long long t = x * 10486 >> 20 & 0x7F0000007Fu;  /* (x / 100) */
  x = t | (x - 100 * t) << 16;
  t = x * 103 >> 10 & 0x000F000F000F000Fu;  /* (x / 10) */
  return t | (x - 10 * t) << 8;
}

#define JIT_ASCII0	0x3030303030303030u

/* how many of them are left without zeros in front (at least 1) */
#define jit_ndigits(w)	\
	(8 - cast_uint(__builtin_ctzll((w) | 1ull << 56)) / 8)

/* 'i' as characters in '*w'; returns how many, or 0 if it has too many digits */
static inline unsigned jit_int2word (long long i, unsigned long long *w) {
  unsigned long long u = (i < 0) ? 0 - (unsigned long long)i
                                 : (unsigned long long)i;
  unsigned n;
  if (u >= 10000000) return 0;
  *w = jit_8digits(cast_uint(u));
  n = jit_ndigits(*w);
  *w = (*w | JIT_ASCII0) >> 8 * (8 - n);
  if (i < 0) { *w = *w << 8 | '-'; n++; }
  return n;
}

#endif
