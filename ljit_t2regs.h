/*
** $Id: ljit_t2regs.h $
** Copy-and-patch JIT: the registers of tier 2's stencils (ljit_s_t2.c,
** ljit_s_tm.c) and their signature
** See Copyright Notice in lua.h
**
** The integers gi0 to gi2 and gi6, and the floats gf0 to gf7, are arguments; gi6
** has the register of 'ci', which stencils of tier 2 take from L (tr_ci puts it
** back before code of tier 1).  The other integers are global register variables
** (named in the backend's header) or, without JIT_T2_I3, arguments too.  gi5 is
** the scratch, which calls destroy: it has a value only between the items of one
** instruction, and only stencils with 5 in their name use it.  gi7 (JIT_T2_I7:
** x86-64 with GCC) calls destroy too: T2_KEEP.  Which stencils call is listed in
** ljitgen_calls.lua, by which ljitgen checks all this.
*/

/* (GCC warns that calls destroy the scratch register, and has no option against
   that warning) */
#pragma GCC system_header

#if defined(JIT_T2_I3)
register lua_Integer gi3 __asm__(JIT_T2_I3);
register lua_Integer gi4 __asm__(JIT_T2_I4);
register lua_Integer gi5 __asm__(JIT_SCRATCH);
JIT_NOTE(".ljit.regions", jit_regions_, "");
#if defined(JIT_T2_I7)
register lua_Integer gi7 __asm__(JIT_T2_I7);
/* the statement 'call', which calls a function */
#define T2_KEEP(call)	{ lua_Integer i7_ = gi7; call; if (!JIT_MUTATED("t2.keep")) gi7 = i7_; }
#endif
#define T2_PARAMS35
#define T2_ARGS35
#else
#define T2_PARAMS35	lua_Integer gi3, lua_Integer gi4, lua_Integer gi5,
#define T2_ARGS35	gi3, gi4, gi5,
#endif

#if !defined(T2_KEEP)
#define T2_KEEP(call)	call;
#endif
#if !defined(JIT_T2_PINNED)
#define JIT_T2_PINNED(i1,i2)
#endif
#if !defined(JIT_ADDTO)
#define JIT_ADDTO(c,m)	c = intop(+, c, m)
#endif

/* the string of the character 'b', in Lua's cache of strings, else found where
   'internshrstr' (lstring.c) would, or NULL when there is none, it is dead, or a
   step of the collector is due */
static inline __attribute__((always_inline))
TString *jit_bytestr (global_State *g, unsigned b) {
  TString **known = &g->strcache[0][0] + b % (STRCACHE_N * STRCACHE_M);
  TString *c = *known;
  if ((jit_unlikely(c->shrlen != 1) && !JIT_MUTATED("t2.char.len")) ||
      jit_unlikely(cast_uchar(getshrstr(c)[0]) != b)) {
    for (c = g->strt.hash[lmod(luaS_hashchar(g->seed, b), g->strt.size)]; ;
         c = c->u.hnext) {
      if (jit_unlikely(c == NULL)) return NULL;
      if (cast_uchar(getshrstr(c)[0]) == b && c->shrlen == 1) break;
    }
    if (jit_unlikely(isdead(g, c)) && !JIT_MUTATED("t2.char.dead")) return NULL;
    if (jit_likely(b != 0) || JIT_MUTATED("t2.char.zero"))  /* ('luaS_new' would */
      *known = c;  /* find "\0" for "") */
  }
  return (jit_unlikely(JIT_GCDUE(g)) && !JIT_MUTATED("t2.char.gc")) ? NULL : c;
}

/* the same for the character at position 'i' (not one from the end) of 's' */
static inline __attribute__((always_inline))
TString *jit_charstr (global_State *g, const TString *s, lua_Integer i) {
  size_t k = (size_t)i;
  if (jit_unlikely(k - 1 >= tsslen(s)) && !JIT_MUTATED("t2.char.range")) return NULL;
  return jit_bytestr(g, cast_uchar(getstr(s)[k - 1]));
}

#undef JIT_CI
#define JIT_CI	(L->ci)

/* iterators: T2_xx(M, args...) is M(args..., n) for all registers n of a set.
   Integers: those for values (T2_IR), and the scratch too (T2_ID).  Floats: those
   for values (T2_FD), and the scratch too (T2_FD7).  T2_IRS, T2_IS, T2_FE and T2_FS
   are the same as T2_IR, T2_ID and T2_FD, for one inside of another */
#if defined(JIT_T2_I7)
#define T2_WITH7(x)	x
#else
#define T2_WITH7(x)
#endif
#define T2_IR(M,...)  \
	M(__VA_ARGS__ __VA_OPT__(,) 0) M(__VA_ARGS__ __VA_OPT__(,) 1)  \
	M(__VA_ARGS__ __VA_OPT__(,) 2) M(__VA_ARGS__ __VA_OPT__(,) 3)  \
	M(__VA_ARGS__ __VA_OPT__(,) 4)  \
	M(__VA_ARGS__ __VA_OPT__(,) 6) T2_WITH7(M(__VA_ARGS__ __VA_OPT__(,) 7))
#define T2_IRS(M,...)  \
	M(__VA_ARGS__ __VA_OPT__(,) 0) M(__VA_ARGS__ __VA_OPT__(,) 1)  \
	M(__VA_ARGS__ __VA_OPT__(,) 2) M(__VA_ARGS__ __VA_OPT__(,) 3)  \
	M(__VA_ARGS__ __VA_OPT__(,) 4)  \
	M(__VA_ARGS__ __VA_OPT__(,) 6) T2_WITH7(M(__VA_ARGS__ __VA_OPT__(,) 7))
#define T2_ID(M,...)  \
	M(__VA_ARGS__ __VA_OPT__(,) 0) M(__VA_ARGS__ __VA_OPT__(,) 1)  \
	M(__VA_ARGS__ __VA_OPT__(,) 2) M(__VA_ARGS__ __VA_OPT__(,) 3)  \
	M(__VA_ARGS__ __VA_OPT__(,) 4) M(__VA_ARGS__ __VA_OPT__(,) 5)  \
	M(__VA_ARGS__ __VA_OPT__(,) 6) T2_WITH7(M(__VA_ARGS__ __VA_OPT__(,) 7))
#define T2_IS(M,...)  \
	M(__VA_ARGS__ __VA_OPT__(,) 0) M(__VA_ARGS__ __VA_OPT__(,) 1)  \
	M(__VA_ARGS__ __VA_OPT__(,) 2) M(__VA_ARGS__ __VA_OPT__(,) 3)  \
	M(__VA_ARGS__ __VA_OPT__(,) 4) M(__VA_ARGS__ __VA_OPT__(,) 5)  \
	M(__VA_ARGS__ __VA_OPT__(,) 6) T2_WITH7(M(__VA_ARGS__ __VA_OPT__(,) 7))
#define T2_FD(M,...)  \
	M(__VA_ARGS__ __VA_OPT__(,) 0) M(__VA_ARGS__ __VA_OPT__(,) 1)  \
	M(__VA_ARGS__ __VA_OPT__(,) 2) M(__VA_ARGS__ __VA_OPT__(,) 3)  \
	M(__VA_ARGS__ __VA_OPT__(,) 4) M(__VA_ARGS__ __VA_OPT__(,) 5)  \
	M(__VA_ARGS__ __VA_OPT__(,) 6)
#define T2_FE(M,...)  \
	M(__VA_ARGS__ __VA_OPT__(,) 0) M(__VA_ARGS__ __VA_OPT__(,) 1)  \
	M(__VA_ARGS__ __VA_OPT__(,) 2) M(__VA_ARGS__ __VA_OPT__(,) 3)  \
	M(__VA_ARGS__ __VA_OPT__(,) 4) M(__VA_ARGS__ __VA_OPT__(,) 5)  \
	M(__VA_ARGS__ __VA_OPT__(,) 6)
#define T2_FS(M,...)  \
	M(__VA_ARGS__ __VA_OPT__(,) 0) M(__VA_ARGS__ __VA_OPT__(,) 1)  \
	M(__VA_ARGS__ __VA_OPT__(,) 2) M(__VA_ARGS__ __VA_OPT__(,) 3)  \
	M(__VA_ARGS__ __VA_OPT__(,) 4) M(__VA_ARGS__ __VA_OPT__(,) 5)  \
	M(__VA_ARGS__ __VA_OPT__(,) 6)
#define T2_FD7(M,...)	T2_FD(M,__VA_ARGS__) M(__VA_ARGS__ __VA_OPT__(,) 7)
#define T2_FE7(M,...)	T2_FE(M,__VA_ARGS__) M(__VA_ARGS__ __VA_OPT__(,) 7)
#define T2_FS7(M,...)	T2_FS(M,__VA_ARGS__) M(__VA_ARGS__ __VA_OPT__(,) 7)

/* poll for hooks: instead of the trap of 'ci', which is set with them */
#define T2_HOOKED	JIT_ISNZ(L->hookmask)

#define T2_PARAMS	lua_State *L, lua_Integer gi6, StkId base,  \
	lua_Integer gi0, lua_Integer gi1, lua_Integer gi2, T2_PARAMS35  \
	lua_Number gf0, lua_Number gf1, lua_Number gf2, lua_Number gf3,  \
	lua_Number gf4, lua_Number gf5, lua_Number gf6, lua_Number gf7
#define T2_ARGS	L, gi6, base, gi0, gi1, gi2, T2_ARGS35  \
	gf0, gf1, gf2, gf3, gf4, gf5, gf6, gf7

/* the code holes, seen with this signature */
extern JIT_PN uintptr_t t2h_CONT (T2_PARAMS) __asm__("_JIT_CONT");
extern JIT_PN uintptr_t t2h_SKIP (T2_PARAMS) __asm__("_JIT_SKIP");
extern JIT_PN uintptr_t t2h_TARGET (T2_PARAMS) __asm__("_JIT_TARGET");
extern JIT_PN uintptr_t t2h_X0 (T2_PARAMS) __asm__("_JIT_X0");
extern JIT_PN uintptr_t t2h_X1 (T2_PARAMS) __asm__("_JIT_X1");
extern JIT_PN uintptr_t t2h_X2 (T2_PARAMS) __asm__("_JIT_X2");
extern JIT_PN uintptr_t t2h_XT (T2_PARAMS) __asm__("_JIT_XT");
#define T2_NEXT()	{ JIT_T2_PINNED(gi1, gi2) JIT_MUSTTAIL return t2h_CONT(T2_ARGS); }
#define T2_GOTO(h)	JIT_MUSTTAIL return t2h_##h(T2_ARGS)
/* a check: when 'c' is true, the code leaves through X0 (or X1), unless the
   mutant 'mut' is on */
#define T2_LEAVEIF(h,c,mut)	{ if (jit_unlikely(c) && !JIT_MUTATED(mut)) T2_GOTO(h); }
#define T2_X0IF(c,mut)	T2_LEAVEIF(X0, c, mut)
#define T2_X1IF(c,mut)	T2_LEAVEIF(X1, c, mut)
/* what FCALLK leaves in the float registers from 'k' on: nothing */
#define FDEAD(k,n)	if ((n) >= (k)) __asm__("# F" #n : "=" JIT_FREG(gf##n));
#define FDEADS(k)  \
	FDEAD(k,0) FDEAD(k,1) FDEAD(k,2) FDEAD(k,3) FDEAD(k,4) FDEAD(k,5) FDEAD(k,6)
/* and F7 has nothing either */
#define FDEADS7(k)	FDEADS(k) FDEAD(k,7)
/* the operand 'n' of a stencil: a register, or what a source defines as gik, gfm... */
#define F(n)	gf##n
#define I(n)	gi##n
