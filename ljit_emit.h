/*
** $Id: ljit_emit.h $
** Copy-and-patch JIT: interface between the JIT core (ljit.c), the
** generated stencil table (ljit_stencils.h) and the family runtime
** files (ljit_r_<fam>.c: selectors, hole functions, helpers).
** See Copyright Notice in lua.h
**
** Not seen by the Lua core (the core sees ljit.h only).  Stencil
** sources (ljit_s_<fam>.c) see it through ljit_stencil.h.
*/

#ifndef ljit_emit_h
#define ljit_emit_h

#include <stddef.h>
#include <stdint.h>

#include "ljit.h"
#include "lobject.h"
#include "lopcodes.h"
#include "lstate.h"


/*
** Normal-ABI (SysV) helpers called by stencils are named luaJ_h_* and
** defined in ljit_r_<fam>.c with LUAJ_HELPER (slow paths also with
** LUAJ_COLD, so GCC moves the calling path of the stencil to its cold
** fragment).  They are global hidden symbols even in onelua builds,
** because the generated helper table refers to them by assembler name.
** Core functions (luaV_*, luaD_*, luaH_*, ...) may be called directly.
*/
#define LUAJ_HELPER	__attribute__((visibility("hidden"))) extern
#define LUAJ_COLD	__attribute__((cold))

#if defined(LUAI_ASSERT)
/* failed 'lua_assert' inside a stencil (ljit_stencil.h) */
LUAJ_HELPER l_noret luaJ_h_assertfail (int line) LUAJ_COLD;
#endif

/* other functions shared between JIT files (never static, see above) */
#define LUAJ_FUNC	__attribute__((visibility("hidden"))) extern


/*
** Layout fingerprint: every stencil object records these values in its
** non-allocated section '.ljit.fp'; ljitgen checks that all objects
** agree and ljit.c static-asserts them against its own view, so stencils
** built with other -D flags than the core cannot be linked.
*/
#if defined(LUAI_ASSERT)
#define JIT_FP_ASSERT	1
#else
#define JIT_FP_ASSERT	0
#endif
#if defined(HARDSTACKTESTS)
#define JIT_FP_HARDSTACK	1
#else
#define JIT_FP_HARDSTACK	0
#endif
#if defined(HARDMEMTESTS)
#define JIT_FP_HARDMEM	1
#else
#define JIT_FP_HARDMEM	0
#endif
#if defined(EMERGENCYGCTESTS)
#define JIT_FP_EMERGENCY	1
#else
#define JIT_FP_EMERGENCY	0
#endif

#define JIT_FINGERPRINT(X) \
  X(sizeof_TValue, sizeof(TValue)) \
  X(sizeof_StackValue, sizeof(StackValue)) \
  X(sizeof_CallInfo, sizeof(CallInfo)) \
  X(ci_func, offsetof(CallInfo, func)) \
  X(ci_top, offsetof(CallInfo, top)) \
  X(ci_previous, offsetof(CallInfo, previous)) \
  X(ci_savedpc, offsetof(CallInfo, u.l.savedpc)) \
  X(ci_trap, offsetof(CallInfo, u.l.trap)) \
  X(ci_nextraargs, offsetof(CallInfo, u.l.nextraargs)) \
  X(ci_jitret, offsetof(CallInfo, u.l.jitret)) \
  X(ci_callstatus, offsetof(CallInfo, callstatus)) \
  X(sizeof_Proto, sizeof(Proto)) \
  X(proto_k, offsetof(Proto, k)) \
  X(proto_code, offsetof(Proto, code)) \
  X(proto_jithot, offsetof(Proto, jithot)) \
  X(proto_jit_entry, offsetof(Proto, jit_entry)) \
  X(sizeof_lua_State, sizeof(lua_State)) \
  X(L_top, offsetof(lua_State, top)) \
  X(L_ci, offsetof(lua_State, ci)) \
  X(L_stack_last, offsetof(lua_State, stack_last)) \
  X(L_hookmask, offsetof(lua_State, hookmask)) \
  X(sizeof_global_State, sizeof(global_State)) \
  X(sizeof_Table, sizeof(Table)) \
  X(sizeof_LClosure, sizeof(LClosure)) \
  X(sizeof_UpVal, sizeof(UpVal)) \
  X(extraspace, LUA_EXTRASPACE) \
  X(extra_stack, EXTRA_STACK) \
  X(maxccalls, LUAI_MAXCCALLS) \
  X(num_opcodes, NUM_OPCODES) \
  X(luai_assert, JIT_FP_ASSERT) \
  X(hardstacktests, JIT_FP_HARDSTACK) \
  X(hardmemtests, JIT_FP_HARDMEM) \
  X(emergencygctests, JIT_FP_EMERGENCY)


/* u32 slots per pc behind data hole NCACHE (per-site inline caches) */
#define JIT_NCACHE_N	4

/* relocation kinds (what to write; implemented by the backend) */
enum { JIT_R_ABS64, JIT_R_ABS32, JIT_R_ABS32S, JIT_R_PC32 };

/* what a relocation refers to */
/* JIT_T_LOCAL: a place in the stencil's own code (main part, then cold
   part); 'addend' is its offset in the stencil image, 'id' the bias */
enum { JIT_T_HOLE, JIT_T_HELPER, JIT_T_SELF, JIT_T_RODATA, JIT_T_LOCAL };

/* hole classes */
enum { JIT_HC_CODE, JIT_HC_U32, JIT_HC_S32, JIT_HC_U64, JIT_HC_DATA };

/* 8 bytes; ljitgen checks that every value fits */
typedef struct JitReloc {
  uint16_t offset;   /* within the stencil's code */
  uint8_t kind;      /* JIT_R_* */
  uint8_t target;    /* JIT_T_* */
  int16_t id;        /* hole id (JIT_HOLE_*) or helper id (JIT_HELPER_*) */
  int16_t addend;    /* ELF addend, or offset into SELF/RODATA */
} JitReloc;

/* a stencil as the emitters see it (expanded from JitStencilRec) */
typedef struct JitStencil {
  const unsigned char *code;
  const JitReloc *rel;
  uint32_t size;
  uint16_t nrel;
  int16_t tail_hole;   /* code hole of a final 'jmp rel32' (5 bytes), or -1 */
  uint32_t csize;      /* cold part: 'csize' bytes after the main 'size' ones,
                          placed after the function's hot code */
} JitStencil;

/* generated (packed) form: offsets into the set's shared code blob and
   relocation array (stencils with identical contents share them) */
typedef struct JitStencilRec {
  uint32_t code;       /* offset in the set's code blob */
  uint16_t rel;        /* index of the first relocation */
  uint16_t size, csize;
  uint8_t nrel;
  int8_t tail_hole;
} JitStencilRec;

typedef struct JitStencilSet {
  const char *name;
  JitStencil *st;      /* [JIT_NSTENCILS], filled from 'rec' at startup */
  const JitStencilRec *rec;
  const unsigned char *code;
  const JitReloc *rel;
  const unsigned char *rodata;
  uint32_t rodata_size;
  uint32_t rodata_align;
} JitStencilSet;


/*
** Compilation context passed to selectors and hole functions.
*/
#define JIT_ST_NONE	(-1)

/* type hints: static guesses (a layout choice, never semantics) */
#define JIT_TY_U	0	/* unknown */
#define JIT_TY_I	1	/* likely an integer */
#define JIT_TY_F	2	/* likely a float */

typedef struct JitPcInfo {
  int st;        /* selected stencil (JIT_ST_*), or JIT_ST_NONE */
  int post;      /* POST companion stencil, or JIT_ST_NONE */
  int flags;     /* JIT_PF_* (internal to ljit.c) */
  /* JIT_TY_* hints for the two value operands (B and C of arithmetic,
     A and B/the immediate of compares, the loop type of FORPREP/FORLOOP) */
  unsigned char t1, t2;
} JitPcInfo;

typedef struct JitCtx {
  lua_State *L;
  Proto *p;
  const Instruction *code;
  int sizecode;
  JitPcInfo *pcinfo;     /* [sizecode] */
  struct JitState *js;
  void *t2;              /* tier-2 regions (ljit_t2.h) or NULL */
  void *rec;             /* native self-recursion (ljit_rec.h) or NULL */
} JitCtx;


/*
** Ablation switches (bench/ablate.sh): LUA_JIT_OFF=name[,name...], read
** once when the state is created, turns specializations off; each one
** then takes the generic path that exists anyway (never semantics).
*/
#define JIT_OFF_LIST(_)  \
  _(T2, "t2")              /* tier 2 as a whole */  \
  _(T2INLINE, "t2inline")  /* tier 2: inlining of Lua leaf functions */  \
  _(T2FIELD, "t2field")    /* tier 2: typed field access */  \
  _(T2FIXED, "t2fixed")    /* tier 2: fixed-node field spans */  \
  _(T2INTR, "t2intr")      /* tier 2: math.sqrt/abs on registers */  \
  _(T2NEST, "t2nest")      /* tier 2: loop nests, FORPREP entry */  \
  _(T2SPILL, "t2spill")    /* tier 2: spilling */  \
  _(REC, "rec")            /* native self-recursion */  \
  _(INTR, "intr")          /* CALL intrinsics (math 1-arg, string.char/byte) */  \
  _(INTR2, "intr2")        /* CALL intrinsic string.byte(s, i) only */  \
  _(SELFCALL, "selfcall")  /* CALL: self-call fast path */  \
  _(ENTRY, "entry")        /* calls enter past the callee's prologue */  \
  _(TAILFIX, "tailfix")    /* TAILCALL with 1-4 fixed arguments */  \
  _(VARARG, "vararg")      /* inline VARARGPREP/VARARG */  \
  _(HINTS, "hints")        /* type-hint-selected stencil layouts */  \
  _(ALIGN, "align")        /* loop-head alignment */
#define JIT_OFF_BIT(n,s)	JIT_OFF_##n##_,
enum { JIT_OFF_LIST(JIT_OFF_BIT) JIT_OFF_N_ };
#undef JIT_OFF_BIT
#define JIT_OFF(n)	(1u << JIT_OFF_##n##_)

/* is any of the switches 'mask' (JIT_OFF(...)) off in this state? */
LUAJ_FUNC int luaJ_isoff (lua_State *L, unsigned mask);


/* instruction at 'pc' and constant 'i' of the prototype being compiled */
#define luaJ_instr(J,pc)	((J)->code[pc])
#define luaJ_k(J,i)		(&(J)->p->k[i])

/*
** Selectors: 'luaJ_select_<fam>(J, pc)' returns the JIT_ST_* stencil for
** the instruction at 'pc' (an opcode its family owns), or JIT_ST_NONE to
** let the emitter use the default 'jit_st_<OPNAME>' (or the exit stub if
** there is none).  It may also set J->pcinfo[pc].post.  It must not
** allocate, throw or run Lua code.
*/
LUAJ_FUNC int luaJ_select_call (JitCtx *J, int pc);
LUAJ_FUNC int luaJ_select_load (JitCtx *J, int pc);
LUAJ_FUNC int luaJ_select_arith (JitCtx *J, int pc);
LUAJ_FUNC int luaJ_select_cmp (JitCtx *J, int pc);
LUAJ_FUNC int luaJ_select_table (JitCtx *J, int pc);
LUAJ_FUNC int luaJ_select_loop (JitCtx *J, int pc);

/* tier-2 emitter support (ljit.c, for ljit_r_t2.c) */
LUAJ_FUNC const JitStencil *luaJ_stencil (lua_State *L, int st);
LUAJ_FUNC int luaJ_findstencil (const char *name);
LUAJ_FUNC unsigned char *luaJ_codealloc (lua_State *L, size_t size);
LUAJ_FUNC int luaJ_codeseal (lua_State *L, unsigned char *code, size_t size);
LUAJ_FUNC void luaJ_codefree (struct JitState *js, unsigned char *code,
                              size_t size);
LUAJ_FUNC void luaJ_dumpregion (lua_State *L, const char *kind,
                                const void *code, size_t size,
                                const Proto *p, int pc);
LUAJ_FUNC int luaJ_patchreloc (lua_State *L, const JitStencil *s,
                               unsigned char *code, unsigned char *cold,
                               const JitReloc *R, uint64_t hv);
LUAJ_FUNC const void *luaJ_pcaddr (const Proto *p, int pc);
LUAJ_FUNC int luaJ_t1hole (const Proto *p, int pc, int h, uint64_t *v);
LUAJ_FUNC int luaJ_statson (lua_State *L);

#endif
