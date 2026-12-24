/*
** $Id: ljit_inline.h $
** What GCC shall inline in Lua's own files, where it chooses worse than with
** a profile ('make pgo').  The makefile puts this in front of them, with
** INLINE_<file> defined.
** See Copyright Notice in lua.h
*/

#define YES	static inline __attribute__((always_inline))
#define NO	static __attribute__((noinline))

#if defined(INLINE_lstring) || defined(ljit_r_lib_c)
/* strings are only compared for equality, mostly short ones */
#include <string.h>
#define LOAD(T,p)	({ T v_; __builtin_memcpy(&v_, (p), sizeof(T)); v_; })
#define DIFF(T,i)	(LOAD(T, a + (i)) != LOAD(T, b + (i)))
YES int differ (const char *a, const char *b, __SIZE_TYPE__ l) {
  __SIZE_TYPE__ i;
  if (l < 4)
    return l > 0 && (DIFF(char, 0) || DIFF(char, l / 2) || DIFF(char, l - 1));
  if (l < 8) return DIFF(int, 0) || DIFF(int, l - 4);
  _Pragma("GCC novector") _Pragma("GCC unroll 1")
  for (i = 0; i < l - 8; i += 8)
    if (DIFF(long, i)) return 1;
  return DIFF(long, l - 8);
}
#endif

#if defined(INLINE_lstrlib)

struct MatchState;
/* the loop over a set is hot: alone in its function, it has the registers */
YES int singlematch (struct MatchState *ms, const char *s, const char *p,
                     const char *ep);
YES int matchbracketclass (int c, const char *p, const char *ec);
NO int match_class (int c, int cl);
NO const char *max_expand (struct MatchState *ms, const char *s,
                           const char *p, const char *ep);
YES const char *classend (struct MatchState *ms, const char *p);
YES void push_onecapture (struct MatchState *ms, int i, const char *s,
                          const char *e);

/* 'match_class' asks for the letter of a class ('cl') and its case, which no
   locale changes for the letters that are classes */
#include <ctype.h>
YES int lowerchar (int c) { return tolower(c); }
YES int islowerchar (int c) { return islower(c); }
#undef tolower
#undef islower
#define tolower(c)	LOWER_##c
#define islower(c)	ISLOWER_##c
#define LOWER_cl	(cl | 0x20)
#define ISLOWER_cl	(cl & 0x20)
#define LOWER_cast_uchar(c)	lowerchar(cast_uchar(c))
#define ISLOWER_c	islowerchar(c)

#elif defined(INLINE_lstring)

struct lua_State;
YES struct TString *internshrstr (struct lua_State *L, const char *str,
                                  __SIZE_TYPE__ l);
/* what makes a new string is apart, so that finding one needs no frame */
NO struct TString *createstrobj (struct lua_State *L, __SIZE_TYPE__ totalsize,
                                 unsigned char tag, unsigned h);
struct stringtable;
NO void growstrtab (struct lua_State *L, struct stringtable *tb);

#define memcmp	differ

/* the hash of a string is known long before its place in memory: its node in
   the table that it is probably a key of can come meanwhile (ljit.h) */
#if defined(LUA_USE_JIT)
#define LUA_CORE
#include "lprefix.h"
#include "lstate.h"
#include "ljit.h"
YES void prefetchnode (const JitHint *t, unsigned h) {
  if (t != NULL) __builtin_prefetch(t->node + (h & t->mask));
}
#undef lmod
#define lmod(s,size)	((void)HINT_##s, cast_uint(s) & cast_uint((size) - 1))
#define HINT_h	prefetchnode((const JitHint *)(const void *)g->jit, h)
#define HINT_p	p
#define HINT_ts	ts
#endif

#elif defined(INLINE_ltable)

struct Table; struct TValue;
YES union Node *mainpositionTV (const struct Table *t,
                                const struct TValue *key);

#elif defined(INLINE_lobject)

#include <stdlib.h>
extern double luaJ_strtod (const char *s, char **end);
#define strtod	luaJ_strtod

#endif

#undef YES
#undef NO
