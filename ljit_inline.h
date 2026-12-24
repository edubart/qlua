/*
** $Id: ljit_inline.h $
** What GCC shall inline in Lua's own files, where it chooses worse than with
** a profile ('make pgo').  The makefile puts this in front of them, with
** INLINE_<file> defined.
** See Copyright Notice in lua.h
*/

#define YES	static inline __attribute__((always_inline))
#define NO	static __attribute__((noinline))
#define ALSO	__attribute__((always_inline))  /* (called from outside) */
#if !defined(__clang__)
#pragma GCC diagnostic ignored "-Wredundant-decls"
#pragma GCC diagnostic ignored "-Wattributes"  /* (with 'inline': slower) */
/* (text of strings lies after their header; ways that are never taken) */
#pragma GCC diagnostic ignored "-Wstringop-overflow"
#endif

/* most strings are short: they are copied without a call */
#include "lprefix.h"
#include <string.h>
#define LOAD(T,p)	({ T v_; __builtin_memcpy(&v_, (p), sizeof(T)); v_; })
#define COPY(T,i)	__builtin_memcpy(to + (i), from + (i), sizeof(T))
YES void copy (void *d, const void *s, __SIZE_TYPE__ l) {
  char *to = (char *)d;
  const char *from = (const char *)s;
  if (__builtin_constant_p(l) || l > 16) __builtin_memcpy(d, s, l);
  else if (l >= 8) { COPY(long, 0); COPY(long, l - 8); }
  else if (l >= 4) { COPY(int, 0); COPY(int, l - 4); }
  else if (l > 0) { COPY(char, 0); COPY(char, l / 2); COPY(char, l - 1); }
}
#undef memcpy
#define memcpy	copy

#if defined(INLINE_lstring) || defined(ljit_r_lib_c) ||  \
    defined(ljit_r_intr_c)
/* strings are only compared for equality, mostly short ones */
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

ALSO struct TString *luaS_newlstr (struct lua_State *L, const char *str,
                                   __SIZE_TYPE__ l);

#define memcmp	differ

/* the hash of a string is known long before its place in memory: its node in
   the table that it is probably a key of can come meanwhile (ljit.h) */
#if defined(LUA_USE_JIT)
#define LUA_CORE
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
YES int insertkey (struct Table *t, const struct TValue *key,
                   struct TValue *value);
struct lua_State;
NO void rehash (struct lua_State *L, struct Table *t, const struct TValue *ek);
ALSO void luaH_finishset (struct lua_State *L, struct Table *t,
                          const struct TValue *key, struct TValue *value,
                          int hres);

#elif defined(INLINE_lcorolib)

struct lua_State;
YES int auxresume (struct lua_State *L, struct lua_State *co, int narg);

#elif defined(INLINE_ldo)

struct lua_State;
YES void unroll (struct lua_State *L, void *ud);

#elif defined(INLINE_lobject)

#include <stdlib.h>
struct lua_State; struct TValue;
/* seldom needed by 'lua_tolstring', which else needs no frame */
void luaO_tostring (struct lua_State *L, struct TValue *obj)
                   __attribute__((noinline));
extern double luaJ_strtod (const char *s, char **end);
#define strtod	luaJ_strtod

#elif defined(INLINE_lapi)

/* numbers to text without 'sprintf' (ljit_r_lib.c) */
#define luaO_tostringbuff	luaJ_num2str
#define luaO_tostring		luaJ_numtostr

#endif

#undef YES
#undef NO
#undef ALSO
