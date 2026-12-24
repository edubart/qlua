/*
** $Id: ljit_inline.h $
** What GCC shall inline in Lua's own files, where it chooses worse than with
** a profile ('make pgo').  The makefile puts this in front of them, with
** INLINE_<file> defined.
** See Copyright Notice in lua.h
*/

#define YES	static inline __attribute__((always_inline))
#define NO	static __attribute__((noinline))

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

#elif defined(INLINE_lstring)

struct lua_State;
YES struct TString *internshrstr (struct lua_State *L, const char *str,
                                  __SIZE_TYPE__ l);

#elif defined(INLINE_ltable)

struct Table; struct TValue;
YES union Node *mainpositionTV (const struct Table *t,
                                const struct TValue *key);

#endif

#undef YES
#undef NO
