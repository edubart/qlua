/*
** $Id: ljit_match.h $
** Where a pattern can match at all, for lstrlib.c
** See Copyright Notice in lua.h
*/

#ifndef ljit_match_h
#define ljit_match_h

/*
** The first place from 's' on where the first item of 'p' matches, or the end
** of the subject: at the places before it 'match' would only fail.  If the
** item need not match, clears '*skip', for it is no use to ask again.  (An
** error in this item is one that 'match' would raise.)
*/
static __attribute__((noinline)) const char *nextplace (MatchState *ms,
                                            const char *s, const char *p, int *skip) {
  const char *const end = ms->src_end, *ep = p + 1;
  if (*p == '(') ep = ++p + 1;
  if (p == ms->p_end) goto noskip;
  switch (*p) {
    case '(': case ')': case '.': case '$': goto noskip;
    case L_ESC:
      if (*ep == 'b' || *ep == 'f' || isdigit(cast_uchar(*ep))) goto noskip;
      /* FALLTHROUGH */
    case '[': ep = classend(ms, p);
  }
  if (*ep == '*' || *ep == '?' || *ep == '-') goto noskip;
  if (*p == '[')
    while (s < end && !matchbracketclass(cast_uchar(*s), p, ep - 1)) s++;
  else if (*p == L_ESC && isalpha(cast_uchar(p[1])))
    while (s < end && !match_class(cast_uchar(*s), cast_uchar(p[1]))) s++;
  else if (s < end && *s != ep[-1]) {
    s = (const char *)memchr(s, ep[-1], ct_diff2sz(end - s));
    if (s == NULL) return end;
  }
  return s;
 noskip:
  *skip = 0;
  return s;
}

#endif
