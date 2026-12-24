/*
** $Id: ljit_t2regs.h $
** Copy-and-patch JIT: the registers of tier 2's stencils (ljit_s_t2.c,
** ljit_s_tm.c) and their signature
** See Copyright Notice in lua.h
**
** The integers gi0 to gi2 and the floats gf0 to gf7 are arguments.  gi3, gi4
** and gi5 are global register variables (JIT_T2_I3, JIT_T2_I4 and JIT_SCRATCH
** of the backend's header) or, without JIT_T2_I3, arguments too.  gi5 is the
** scratch, which calls destroy: it has a value only between the items of one
** instruction (ljitgen and testes-jit/scratchcheck.sh refuse a stencil that
** uses it and has no 5 in its name, or after a call).
*/

/* (GCC warns that calls destroy the scratch register, and has no option against
   that warning) */
#pragma GCC system_header

#if defined(JIT_T2_I3)
register lua_Integer gi3 __asm__(JIT_T2_I3);
register lua_Integer gi4 __asm__(JIT_T2_I4);
register lua_Integer gi5 __asm__(JIT_SCRATCH);
JIT_NOTE(".ljit.scratch", jit_scratch_, JIT_SCRATCH);
#define T2_PARAMS35
#define T2_ARGS35
#else
#define T2_PARAMS35	lua_Integer gi3, lua_Integer gi4, lua_Integer gi5,
#define T2_ARGS35	gi3, gi4, gi5,
#endif

#define T2_PARAMS	lua_State *L, CallInfo *ci, StkId base,  \
	lua_Integer gi0, lua_Integer gi1, lua_Integer gi2, T2_PARAMS35  \
	lua_Number gf0, lua_Number gf1, lua_Number gf2, lua_Number gf3,  \
	lua_Number gf4, lua_Number gf5, lua_Number gf6, lua_Number gf7
#define T2_ARGS	L, ci, base, gi0, gi1, gi2, T2_ARGS35  \
	gf0, gf1, gf2, gf3, gf4, gf5, gf6, gf7

/* the code holes, seen with this signature */
extern JIT_PN uintptr_t t2h_CONT (T2_PARAMS) __asm__("_JIT_CONT");
extern JIT_PN uintptr_t t2h_SKIP (T2_PARAMS) __asm__("_JIT_SKIP");
extern JIT_PN uintptr_t t2h_TARGET (T2_PARAMS) __asm__("_JIT_TARGET");
extern JIT_PN uintptr_t t2h_X0 (T2_PARAMS) __asm__("_JIT_X0");
extern JIT_PN uintptr_t t2h_X1 (T2_PARAMS) __asm__("_JIT_X1");
extern JIT_PN uintptr_t t2h_XT (T2_PARAMS) __asm__("_JIT_XT");
#define T2_NEXT()	JIT_MUSTTAIL return t2h_CONT(T2_ARGS)
#define T2_GOTO(h)	JIT_MUSTTAIL return t2h_##h(T2_ARGS)
