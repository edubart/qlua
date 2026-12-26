/*
** $Id: ljit.h $
** Copy-and-patch JIT: the only JIT header the Lua core sees
** See Copyright Notice in lua.h
**
** Without LUA_USE_JIT (makefile 'JIT=0', a failed toolchain probe, C++
** builds, other machines) this header declares nothing, and every use
** of it in the core sits inside '#if defined(LUA_USE_JIT)', so the core
** is the stock interpreter.
**
** The stencil ABI, the hole vocabulary and the family author guide are
** in ljit_stencil.h; tier 2 is described in ljit_t2.h; the numbered
** correctness invariants every piece of compiled code must obey are
** below.
**
** KNOBS (environment variables, read when a state is created)
**   LUA_JIT=0             JIT off (the interpreter only)
**   LUA_JIT_TIER=1        tier 1 only (tests and measurements)
**   LUA_JIT_THRESHOLD=n   calls/back-edges of a function before it is
**                         compiled, and then of a loop or a function
**                         before tier 2 compiles it, and failures of a
**                         check there before it compiles again (0: at once;
**                         default 64, 1024 and 256; the last one times the
**                         size of the region: 'luaJ_h_trdeopt')
**   LUA_JIT_STRESS=exit   leave to the driver before every instruction
**                         (re-enter through the pcmap; with a hook set
**                         since the last poll, go on): tests only
**   LUA_JIT_FORCE=seed    checks of regions fail on purpose (test builds
**                         only: ljit_v_test.c)
**   LUA_JIT_STATS=1       tier 2: a line per region, a summary at exit
**   LUA_JIT_DUMP=dir      write the code of every compiled function
**                         (testes-jit/dumpcheck.lua, bench/profile.sh)
** Test builds have two more: LUA_JIT_MUTATE (ljit_emit.h) and
** LUA_JIT_T2REGS (ljit_v.c).
**
** CORRECTNESS CONTRACT (compiled code must obey; lvm.c line numbers are
** for 5.5.1)
** I1. savedpc = &instr+1 (PC1) before anything that can raise an error,
**   run the GC, yield, call out or call a hook (lvm.c Protect/savepc;
**   readers ldebug.c currentpc, lgc.c).  Arithmetic metamethods: &MMBIN+1
**   (finishOp reads savedpc-2).  Compares: &cmp+1, i.e. the JMP.
**   EXTRAARG users: one more (PC1 already includes it).  A compiled CALL
**   leaves the callee's savedpc stale: compiled code sets it before any
**   reader, the prologue before its hook exit.
** I2. L->top at every GC or allocation point equals the interpreter's
**   value: ci->top (Protect), ra+1 (NEWTABLE, CLOSURE), CONCAT, ra+b
**   (CALL), ci->top (SETLIST with a fixed n), ra+6 (TFORCALL).
** I3. Only CALL/RETURN/TAILCALL with B=0, SETLIST with vB=0 and
**   VARARGPREP read L->top.  CALL/VARARG with C=0 and TAILCALL produce it
**   exactly.  Entries, pcmap targets and CALL__post never write L->top;
**   the prologue writes it only as precall does.
** I4. Reload base after every Full helper (anything that can reallocate
**   the stack: calls, metamethods, GC with finalizers, growstack), after
**   VARARGPREP and after VARARG.  Pure helpers (luaH_get* fast paths,
**   luaV_shiftl, LTnum) and throw-only helpers (luaV_idiv/mod, ERRNNIL)
**   need no reload.
** I5. Poll volatile ci->u.l.trap on every taken back-edge and after every
**   Full helper; never hoist the poll.  If hookmask==0 clear trap and go
**   on; otherwise exit at the next boundary (X1/X2/XT).
** I6. Compiled code never runs hooks and is never entered while
**   hookmask != 0: the driver tests it before entering, and a compiled
**   CALL enters every compiled callee at its prologue (the 'entry'
**   stencil, Proto.jit_entry), which tests it.  RETURN* test hookmask
**   (set asynchronously, or by a __close), do luaD_poscall with the
**   return hook as lvm.c does, and leave to the driver.  VARARGPREP
**   with the trap set runs in full, including the hookcall, then exits
**   X1 (its inline path needs a clear trap).
** I7. Instructions are atomic: exits happen only at instruction
**   boundaries (finishOp's resume points excepted: CLOSE and RETURN are
**   re-executed).  Every pc except EXTRAARG has a valid standalone entry.
** I8. The C-stack structure is the interpreter's: CALL and TAILCALL are
**   stackless and leave nCcalls unchanged; TFORCALL, metamethods, __close
**   and __gc go through luaD_call/ccall, but for '__index', '__newindex',
**   '#', arithmetic and iterators that are Lua functions (ljit_r_mm.c):
**   stackless too, but counted.
** I9. L->ci == ci at every helper call.
** I10. Stack-slot writes store value_ (8 bytes) and tt_ (1 byte) only.
**   Never copy a 16-byte StackValue: tbclist.delta lives in the padding.
** I11. -ffp-contract=off and the same libm calls as the core (luai_numpow).
** I12. Numeric semantics: the arithmetic fast path accepts only
**   int/float (string coercion goes through MMBIN); forprep/forlimit and
**   the 3-slot loop layout are preserved; mixed comparisons use LTintfloat
**   and friends (through luaV_lessthan/lessequal); integer idiv and mod
**   are copies of luaV_idiv/luaV_mod that send the divisors 0 and -1 to
**   those functions; shifts are a copy of luaV_shiftl.
** I13. Table fast paths come from luaV_fastget/fastset/luaH_psetshortstr,
**   with barriers identical to the interpreter's.
** I14. (Tier 2) Only a bridge can raise, allocate, call out or yield: the
**   registers are written back to their slots (value and tag) before it,
**   and nothing is known after it.  Any other instruction that would,
**   leaves the region before it has an effect.  (Tables, strings and
**   closures are made in regions, but only when that neither collects nor
**   fails; and an inlined metamethod is no call.)  Every way out writes the
**   registers back and continues at an instruction boundary in tier-1
**   code or the interpreter.
** I15. Never burn L, ci, base or stack addresses into code.  Proto- and
**   global_State-owned addresses are fine.  Only L->ci and its ancestors
**   may be held.
** I16. Stencils never call lua_* API functions.  The checkGC helper does
**   luai_threadyield.
** I17. longjmp crosses stencils: no JIT state may live only in native
**   frames.  The JIT is off with C++ exceptions.
** I18. jitret: only the CALL in progress reads it; the JIT CALL stencil
**   writes it, the interpreter's OP_CALL writes NULL.  RETURN reads only
**   ci->previous->u.l.jitret and only for frames without CIST_FRESH.
**   A metamethod called without C has 'luaJ_h_mmpost' there.
** I19. After poscall or pretailcall overwrites ci->func, no GC-capable
**   call may happen before control leaves the old Proto's code.
** I20. Validate the structure at compile time and refuse to compile if it
**   does not hold: test+JMP, arith+MMBIN, LOADKX/NEWTABLE/SETLIST(k)+
**   EXTRAARG, TFORPREP->TFORCALL->TFORLOOP (ljit.c 'validate').
*/

#ifndef ljit_h
#define ljit_h

#include "lobject.h"
#include "lstate.h"


#if defined(LUA_USE_JIT)

/*
** The makefile defines LUA_USE_JIT only after probing the toolchain (its
** comment on 'JIT' lists systems, machines and compilers).  The JIT also
** needs the C longjmp error mechanism, without unwinding of the stack:
** compiled code has no unwind information.  Stencils work on 64-bit
** integers and doubles.
*/
#if defined(__cplusplus) || defined(LUAI_THROW) || !defined(__GNUC__)
#error "the JIT needs GCC or clang, and C with longjmp errors (build with JIT=0)"
#endif
#if __SIZEOF_POINTER__ != 8 || __BYTE_ORDER__ != __ORDER_LITTLE_ENDIAN__
#error "the JIT needs a little-endian machine with 64-bit pointers (build with JIT=0)"
#endif
#if defined(_WIN64) && !defined(__USE_MINGW_SETJMP_NON_SEH)
#error "longjmp must not unwind compiled code: -D__USE_MINGW_SETJMP_NON_SEH"
#endif
#if LUA_INT_TYPE == LUA_INT_INT || LUA_FLOAT_TYPE != LUA_FLOAT_DOUBLE
#error "the JIT needs 64-bit integers and doubles (build with JIT=0)"
#endif

#include <stdint.h>

/* symbols of the JIT that no other module may see (a DLL shows none) */
#if defined(__ELF__)
#define JIT_HIDDEN	__attribute__((visibility("hidden")))
#else
#define JIT_HIDDEN	/* empty */
#endif

#if defined(__x86_64__)
#include "ljit_x86_64.h"
#elif defined(__aarch64__)
#include "ljit_arm64.h"
#elif defined(__riscv_float_abi_double)
#include "ljit_riscv64.h"
#else
#error "no JIT backend for this machine (build with JIT=0)"
#endif

#include "ljit_numop.h"	/* float '+' and '*' keep their operand order */

/*
** Tags returned (in the 2 low bits of a CallInfo pointer) by compiled
** code to the driver (luaV_execute):
** J_DONE: the CIST_FRESH frame being run by this driver returned;
** J_CALL: 'ci' is a callee whose CallInfo is fully prepared (precall
**         done); start it (call hook, interpreter or compiled code);
** J_CONT: compiled code made progress and stopped at an instruction
**         boundary of 'ci' (e.g. returned into an interpreted caller);
**         the driver may re-enter compiled code right away;
** J_INTERP: exit to the interpreter at ci->u.l.savedpc, which must run at
**         least that instruction (unsupported opcode, hooks, ...).
*/
#define J_DONE		0
#define J_CALL		1
#define J_CONT		2
#define J_INTERP	3
#define J_TAGMASK	((uintptr_t)3)


/* initial value of Proto.jithot when the JIT is off or Proto is excluded */
#define JIT_HOT_NEVER	INT_MAX

/*
** The large hash part that got a new string key last, as a guess for the
** next strings: 'internshrstr' (ljit_inline.h) has the CPU load a string's
** node there while it looks for the string.  The memory may be gone by
** then: it is prefetched, never read.  First field of JitState.
*/
struct TString;
typedef struct JitHint {
  const Node *node; unsigned mask;
  TString *name[16];  /* those of types, then: */
  struct JitLid *lids; unsigned nlids;  /* layouts: 'luaJ_givelid' */
  unsigned short lidof[256];
  uint64_t changes;  /* see WATCHED */
} JitHint;
enum { NM_INTEGER = 9, NM_FLOAT, NM_META, NM_TOSTRING, NM_TRUE, NM_FALSE,
       NM_PAIRS, NM_ALL };
#define luaJ_name(L,nm)	(((const JitHint *)(const void *)G(L)->jit)->name[nm])
#define JIT_HINTSIZE	8	/* log2 of the smallest size */

LUAI_FUNC void luaJ_initstate (lua_State *L);
LUAI_FUNC void luaJ_initnames (lua_State *L);
LUAI_FUNC void luaJ_closestate (lua_State *L);
LUAI_FUNC void luaJ_initproto (lua_State *L, Proto *p);
LUAI_FUNC void luaJ_freeproto_ (lua_State *L, Proto *p);
LUAI_FUNC int luaJ_hotentry (lua_State *L, CallInfo *ci);
LUAI_FUNC int luaJ_backedge (lua_State *L, CallInfo *ci);
LUAI_FUNC uintptr_t luaJ_run (lua_State *L, CallInfo *ci);
LUAI_FUNC void luaJ_interp (lua_State *L, CallInfo *ci);
LUAI_FUNC void luaJ_halfmade (lua_State *L, CallInfo *ci);
LUAI_FUNC void luaJ_mmreturned (lua_State *L, CallInfo *ci);
#if defined(lvm_c)
/* 'trap' may still be set since the stack moved: compiled code goes on all the same, as only
   that knows of constructors that are not done ('luaJ_halfmade') */
#define luaJ_mmreturned(L,ci)  \
	{ luaJ_mmreturned(L, ci); if ((L)->hookmask == 0) trap = 0; }
#endif
LUAI_FUNC void luaJ_mmunwind (lua_State *L);

/* a new state makes the names after the reserved words */
#if defined(lstate_c)
#define luaX_init(L)	(luaX_init(L), luaJ_initnames(L))
#endif

#define luaJ_freeproto(L,p)  { if ((p)->jit) luaJ_freeproto_(L, p); }


/*
** Protected calls (ldo.c) without the C library: only the stack and the frame
** pointer are saved, and the function that has the 'try' keeps the registers.
*/
#if defined(__GNUC__) && !defined(__clang__) && !defined(LUAI_THROW)
#define LUAI_THROW(L,c)		__builtin_longjmp((void **)(void *)(c)->b, 1)
#define LUAI_TRY(L,c,f,ud)  \
	if (__builtin_setjmp((void **)(void *)(c)->b) == 0) ((f)(L, ud))
#endif


/*
** luaV_execute for ldo.c: compiled code runs without it, unless it stops
** before it is done: then luaV_execute goes on from its tagged result.
*/
#define luaJ_execute(L,ci)  \
	{ uintptr_t r_ = cast(uintptr_t, ci);  \
	  if ((L)->hookmask != 0) luaJ_halfmade(L, ci);  /* (after a yield) */  \
	  if ((L)->hookmask != 0 || ci_func(ci)->p->jit_entry == NULL ||  \
	      ((r_ = luaJ_run(L, ci)) & J_TAGMASK) != J_DONE)  \
	    (luaV_execute)(L, cast(CallInfo *, r_)); }


/*
** Hooks in luaV_execute (lvm.c); like lvm.c's own macros they use its
** locals (L, ci, cl, pc).
**
** luaJ_vmentry: at the start of a Lua function, and when a call returns
** or a coroutine resumes into one: run compiled code?  Calls, returns
** and resumes all count towards hotness: one short test inline, the rest
** in luaJ_hotentry, keeps the interpreter loop's code and register
** allocation close to stock (with separate call and return checks,
** LUA_JIT=0 ran up to 15% slower than stock on loop-heavy code).  A
** return into a caller that called from the interpreter (jitret NULL,
** I18) skips the test ('returned' in lvm.c): it stays interpreted until
** its next back edge or call (the test there made LUA_JIT=0 about 5%
** slower than stock on call-heavy code).
**
** luaJ_vmbackedge: after a backward jump, with 'pc' at the jump target
** (OSR): when the prototype's hotness counter underflows, luaJ_backedge
** compiles it if needed and tells whether compiled code can be entered
** at 'pc' right now.
**
** luaJ_jumpedback: did the loop instruction 'i' (FORLOOP, TFORLOOP) jump
** back?  If not, 'pc' is right after it; if it did, 'pc' is right after
** the loop's FORPREP/TFORPREP.
**
** luaJ_condbackedge: in 'donextjump' (a compare or test that took its
** JMP 'ni'): a backward one is a back edge like OP_JMP's (lvm.c's
** 'jit_condback' does the same count and entry), so that a 'repeat ...
** until' loop, or any loop closed by a conditional jump, in a function
** entered once still gets compiled (OSR).
**
** luaJ_interpcall: the interpreter's OP_CALL; the callee returns into
** interpreted code.
*/
#define luaJ_vmentry()  \
	(l_unlikely(cl->p->jit_entry != NULL || --cl->p->jithot < 0) &&  \
	 luaJ_hotentry(L, ci))
#define luaJ_vmbackedge()  \
	(l_unlikely(--cl->p->jithot < 0) &&  \
	 (ci->u.l.savedpc = pc, luaJ_backedge(L, ci)))
#define luaJ_jumpedback(i)	(*(pc - 1) != (i))
#define luaJ_condbackedge(ni)  \
	{ if (l_unlikely(GETARG_sJ(ni) < 0)) goto jit_condback; }
#define luaJ_interpcall(ci)	((ci)->u.l.jitret = NULL)

/*
** A table where compiled code found a method (or the table with it, at
** '__index') is WATCHED: when a string key there gets another value, or the
** table's nodes are freed, 'changes' in the state counts it, and what leads
** to methods is looked at again ('TR_SEEN', ljit_s_t2.c).
*/
#define WATCHED		(1 << 7)  /* in 'Table.flags' */
/* is short string 'k' the name of a table by which methods or library functions
   are found?  Then another table there is a change, too.  (Compared without
   a call; the whole name: fields like 'title' would lose their speed) */
#define ISCHAR(k,s,i)	(getshrstr(k)[i] == (s)[i])
#define ISNAME(k,s)  /* (of 4 to 6 characters) */  \
	((k)->shrlen == sizeof(s) - 1 && ISCHAR(k, s, 0) && ISCHAR(k, s, 1) &&  \
	 ISCHAR(k, s, 2) && ISCHAR(k, s, 3) && ISCHAR(k, s, sizeof(s) - 3) &&  \
	 ISCHAR(k, s, sizeof(s) - 2))
#define TABLENAME(g,k)  \
	((k) == (g)->tmname[TM_INDEX] || ISNAME(k, "math") ||  \
	 ISNAME(k, "string") || ISNAME(k, "table"))
#define NEVERSEEN	(~(uint64_t)0)    /* in place of a count: there is no room for one */
#define luaJ_changes(g)	(((JitHint *)(void *)(g)->jit)->changes)
#define luaJ_ifwatched(g,t)  \
	{ if (l_unlikely((t)->flags & WATCHED)) {  \
	    (t)->flags &= cast_byte(~WATCHED); luaJ_changes(g)++; } }
LUAI_FUNC void luaJ_stores (lua_State *L, Table *t, const TString *key,
                            const TValue *v);
/* before 'v' is stored in 't' by the key 'k', a string or any value */
#define luaJ_storing(L,t,k,v)  \
	(l_unlikely((t)->flags & WATCHED) ? luaJ_stores(L, t, k, v) : (void)0)
#define luaJ_storingk(L,t,k,v)  \
	(l_unlikely((t)->flags & WATCHED) && ttisshrstring(k)  \
	 ? luaJ_stores(L, t, tsvalue(k), v) : (void)0)
/* these do not know the state, but who calls them does */
#if !defined(ltable_c)
#include "ltable.h"
#define luaH_psetshortstr(t,k,v)  \
	(luaJ_storing(L, t, k, v), luaH_psetshortstr(t, k, v))
#define luaH_psetstr(t,k,v)	(luaJ_storing(L, t, k, v), luaH_psetstr(t, k, v))
#define luaH_pset(t,k,v)	(luaJ_storingk(L, t, k, v), luaH_pset(t, k, v))
#endif

#else

#define luaJ_ifwatched(g,t)	{}
#define luaJ_storingk(L,t,k,v)	((void)0)

#endif

#endif
