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
** Normal-ABI helpers called by stencils are named luaJ_h_* and
** defined in ljit_r_<fam>.c with LUAJ_HELPER (slow paths also with
** LUAJ_COLD, so GCC moves the calling path of the stencil to its cold
** fragment).  They are global hidden symbols, because the generated
** helper table refers to them by assembler name.
** Core functions (luaV_*, luaD_*, luaH_*, ...) may be called directly.
*/
#define LUAJ_HELPER	JIT_HIDDEN extern
#define LUAJ_COLD	__attribute__((cold))

#if defined(LUAI_ASSERT)
/* failed 'lua_assert' inside a stencil (ljit_stencil.h) */
LUAJ_HELPER l_noret luaJ_h_assertfail (int line) LUAJ_COLD;
#endif

/* a continuation in compiled code (stencil signature, see ljit_stencil.h) */
typedef JIT_PN uintptr_t (*JitCont) (
    lua_State *L, CallInfo *ci, StkId base);

/* go on in compiled code at 'k' from helper 'f', which a stencil tail-called
   with '...' as further arguments.  (clang wants to see the signature of
   the caller; what is in those registers does not matter then) */
#if defined(__clang__)
#define JIT_CONTINUE(k,f,ci,base,...)  \
	__attribute__((musttail))  \
	return ((__typeof__(&f))(void *)(k))(L, ci, base, __VA_ARGS__)
#else
#define JIT_CONTINUE(k,f,ci,base,...)  \
	__attribute__((musttail)) return (k)(L, ci, base)
#endif

/* as in lvm.c */
#if !defined(luai_threadyield)
#define luai_threadyield(L)	{lua_unlock(L); lua_lock(L);}
#endif

/* other functions shared between JIT files (never static, see above) */
#define LUAJ_FUNC	JIT_HIDDEN extern


/*
** {======================================================
** Mutation points (testes-jit/mutate.sh)
** =======================================================
** A mutation point names ONE guard (or kill rule) so that a test build
** can drop it and check that some test fails.  Compiled in only with
** -DLUAJ_MUTATE (make TESTS=-DLUAJ_MUTATE, gate.sh config 'mutate');
** in every other build both forms are the constant 0: no code, no data.
** At run time LUA_JIT_MUTATE=<name> suppresses the named point (an
** unknown name is a fatal error); LUA_JIT_MUTATE=list prints every point
** of the binary ("<name> emit|stencil") and exits.
**
**   emitters (ljit.c, ljit_r_*.c), decided when compiling:
**     if (!luaJ_mutated("t2.entry.tagguard")) emit the guard;
**   stencils (ljit_s_*.c), decided by a u32 hole of the stencil:
**     if (!JIT_MUTATED("t1.getfield.keycheck") && key != K) goto slow;
**
** A suppressed guard must behave as "the check passed" (take the fast
** path), never as "it failed".  Names: "<tier>.<area>.<what>", chars
** [a-z0-9._], at most 47; a name may appear at several sites (one
** mutant drops all of them).  Stencil points are collected by ljitgen
** from section '.ljit.mut'; emitter points by the linker from section
** 'ljit_mutpts'.  Every point must be caught by testes-jit/mutate.sh.
*/
/* FNV-1a over exactly 48 bytes (the name, then NULs), 31 bits, never 0:
   a compile-time constant for a string literal 's' */
#define JIT_MH_C(s,i)	((uint32_t)(unsigned char)(s)[(i) < sizeof(s) ? (i) : sizeof(s) - 1])
#define JIT_MH_S(s,i,h)	((((uint32_t)(h)) ^ JIT_MH_C(s,i)) * 16777619u)
#define JIT_MH_8(s,i,h)	JIT_MH_S(s,i+7,JIT_MH_S(s,i+6,JIT_MH_S(s,i+5,JIT_MH_S(s,i+4,  \
	JIT_MH_S(s,i+3,JIT_MH_S(s,i+2,JIT_MH_S(s,i+1,JIT_MH_S(s,i,h))))))))
#define JIT_MUTHASH(s)	((JIT_MH_8(s,40,JIT_MH_8(s,32,JIT_MH_8(s,24,JIT_MH_8(s,16,  \
	JIT_MH_8(s,8,JIT_MH_8(s,0,2166136261u)))))) & 0x7fffffffu) | 1u)
#define JIT_MUTNAMEMAX	47

#if defined(LUAJ_MUTATE)
/* is emitter point 'name' (a string literal) the active mutant? */
#define luaJ_mutated(name)  __extension__ ({  \
	static const char mpn_[] __attribute__((used, section("ljit_mutpts"),  \
	                                        aligned(1))) = name;  \
	_Static_assert(sizeof(name) <= JIT_MUTNAMEMAX + 1, "mutation point name too long");  \
	luaJ_mutated_(mpn_); })
LUAJ_FUNC int luaJ_mutated_ (const char *name);
/* value of hole MUT: JIT_MUTHASH of the active mutant, or 0 */
LUAJ_FUNC uint32_t luaJ_muthole;
/* read LUA_JIT_MUTATE (once per process; 'list' prints and exits) */
LUAJ_FUNC void luaJ_mutate_init (void);
#else
#define luaJ_mutated(name)	0
#define luaJ_muthole		0u
#define luaJ_mutate_init()	((void)0)
#endif

/* }====================================================== */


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
/* (clang has I3 and I4 elsewhere; its preserve_none may change) */
#if defined(__clang__)
#define JIT_FP_COMPILER	__clang_major__
#else
#define JIT_FP_COMPILER	0
#endif
#if defined(LUAJ_MUTATE)
#define JIT_FP_MUTATE	1
#else
#define JIT_FP_MUTATE	0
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
  X(emergencygctests, JIT_FP_EMERGENCY) \
  X(mutate, JIT_FP_MUTATE) \
  X(compiler, JIT_FP_COMPILER)


/* u32 slots per pc behind data hole NCACHE (per-site inline caches) */
#define JIT_NCACHE_N	4

/* what a relocation refers to */
/* JIT_T_LOCAL: a place in the stencil's own code (main part, then cold
   part); 'addend' is its offset in the stencil image, 'id' the bias */
enum { JIT_T_HOLE, JIT_T_HELPER, JIT_T_SELF, JIT_T_RODATA, JIT_T_LOCAL };

/* 8 bytes; ljitgen checks that every value fits */
typedef struct JitReloc {
  uint16_t offset;   /* within the stencil's code */
  uint8_t kind;      /* JIT_R_*: what to write (backend) */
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
  int16_t tail_hole;   /* code hole of a final jump (JIT_ARCH_JUMPSIZE), or -1 */
  uint32_t csize;      /* cold part: 'csize' bytes after the main 'size' ones,
                          placed after the function's hot code */
} JitStencil;

/* generated (packed) form: offsets into the shared code blob and
   relocation array (stencils with identical contents share them) */
typedef struct JitStencilRec {
  uint32_t code;       /* offset in the code blob */
  uint16_t rel;        /* index of the first relocation */
  uint16_t size, csize;
  uint8_t nrel;
  int8_t tail_hole;
} JitStencilRec;

/*
** Compilation context passed to selectors and hole functions.
*/
#define JIT_ST_NONE	(-1)

typedef struct JitPcInfo {
  short st;      /* selected stencil (JIT_ST_*), or JIT_ST_NONE */
  short post;    /* POST companion stencil, or JIT_ST_NONE */
  short flags;   /* PF_* (internal to ljit.c) */
  struct JitTpl *tpl;  /* of a NEWTABLE and the SETFIELDs of its keys */
} JitPcInfo;

/*
** Template of a constructor: the table that a NEWTABLE and the SETFIELDs
** with constant keys that surely follow it ('luaJ_newtpl', ljit_r_table.c)
** make, with these keys in the nodes where the stock functions put them,
** but without values.  NEWTABLE copies it.  A key without a value is as
** good as none, except for the place of keys that come later, so a
** SETFIELD of a nil value takes such keys out again ('untpl').  When this
** happens again and again there is a second template, 'cut', which has only
** the keys before that one.
*/
typedef struct JitTpl {
  struct JitTpl *next;  /* others of the same prototype */
  struct JitTpl *cut;   /* NULL, or the one to use instead */
  int pc, end;          /* of the NEWTABLE; where the keys end */
  int nils;             /* times that 'untpl' had work */
  unsigned nbytes, abytes;  /* sizes of the blocks for nodes and array */
  unsigned nhead;       /* bytes before the nodes ('lastfree', ltable.c) */
  Table t;              /* (no object: not known to the collector) */
} JitTpl;

/*
** Where a region expects a method: 'l[0]' is the class, the metatable of the
** object and its own '__index'; when it lacks the method, 'l[1]' is its
** metatable and 'l[2]' the '__index' of that.  Only compared, never followed
** before the table they are in was reached: they may be gone.
*/
typedef struct JitChain {
  TString *ename;       /* "__index" */
  LClosure *cl; Proto *p;  /* the method */
  struct {
    Table *h; Node *node; uint64_t lsize;
    Node *idx;          /* the node of '__index' */
    Node *m;            /* that of the method, or its place when it is not there */
  } l[3];
} JitChain;

typedef struct JitCtx {
  lua_State *L;
  Proto *p;
  const Instruction *code;
  int sizecode;
  JitPcInfo *pcinfo;     /* [sizecode] */
  struct JitState *js;
  void *t2;              /* tier-2 regions (ljit_t2.h) or NULL */
  const int *from;       /* [sizecode] first pc that jumps to a pc; -1 if
                            a later one does */
  JitTpl *tpls;          /* templates of constructors */
} JitCtx;


/* instruction at 'pc' and constant 'i' of the prototype being compiled */
#define luaJ_instr(J,pc)	((J)->code[pc])
#define luaJ_k(J,i)		(&(J)->p->k[i])

/*
** Selectors: 'luaJ_select_<fam>(J, pc)' returns the JIT_ST_* stencil for
** the instruction at 'pc' (an opcode its family owns), or JIT_ST_NONE to
** let the emitter use the default 'jit_st_<OPNAME>' (or the exit stub if
** there is none).  It may also set J->pcinfo[pc].post, and 'tpl' of this
** and later instructions.  It must not allocate in the Lua state, throw
** or run Lua code.
*/
LUAJ_FUNC int luaJ_select_call (JitCtx *J, int pc);
LUAJ_FUNC int luaJ_select_cmp (JitCtx *J, int pc);
LUAJ_FUNC int luaJ_select_table (JitCtx *J, int pc);
LUAJ_FUNC lua_CFunction luaJ_intr_cfn (int st);  /* ljit_r_intr.c */

/* tier-2 emitter support (ljit.c, for ljit_r_tr.c) */
LUAJ_FUNC const JitStencil *luaJ_stencil (int st);
LUAJ_FUNC int luaJ_findstencil (const char *name);
LUAJ_FUNC unsigned char *luaJ_codealloc (lua_State *L, size_t size);
LUAJ_FUNC int luaJ_codeseal (lua_State *L, unsigned char *code, size_t size);
LUAJ_FUNC void luaJ_codefree (struct JitState *js, unsigned char *code,
                              size_t size);
LUAJ_FUNC void luaJ_dumpregion (lua_State *L, const void *code, size_t size,
                                const Proto *p, int pc);
LUAJ_FUNC int luaJ_patchreloc (lua_State *L, const JitStencil *s,
                               unsigned char *code, unsigned char *cold,
                               const JitReloc *R, uint64_t hv);
LUAJ_FUNC const void *luaJ_pcaddr (const Proto *p, int pc);
LUAJ_FUNC int luaJ_statson (lua_State *L);
LUAJ_FUNC unsigned luaJ_threshold (lua_State *L, int guard);
/* tier-1 items inside a region (ljit_r_tr.c): the stencils tier 1 selects
   for every pc of the compiled 'p', the value of a value/data
   hole at 'pc', and the pc a code hole leads to (-1: none) */
LUAJ_FUNC const JitPcInfo *luaJ_t1select (const Proto *p);
LUAJ_FUNC uint64_t luaJ_t1hole (lua_State *L, const Proto *p, int pc, int h);
LUAJ_FUNC int luaJ_t1target (const Proto *p, int pc, int h);
LUAJ_FUNC const char *luaJ_stencilname (int st);
LUAJ_FUNC const void *luaJ_postaddr (const Proto *p, int pc);


/* metamethods that are Lua functions, called without C (ljit_r_mm.c) */
LUAJ_HELPER JIT_PN uintptr_t luaJ_h_mmpost (lua_State *L, CallInfo *ci,
                                            StkId base);
LUAJ_FUNC CallInfo *luaJ_mmframe (lua_State *L, CallInfo *ci, const TValue *f,
    const TValue *p1, const TValue *p2, void *cont);
LUAJ_FUNC CallInfo *luaJ_mmget (lua_State *L, CallInfo *ci, const TValue *t,
    TValue *key, StkId val, lu_byte tag, void *cont);


/*
** Library functions called without a C frame (ljit_r_lib.c).  'libtab'
** is the first field of JitState: function address -> fast version.
*/
typedef int (*JitLibFn) (lua_State *L, StkId a, int n);
typedef struct JitLibEntry { lua_CFunction cf; JitLibFn f; } JitLibEntry;
#define JIT_LIBTAB	64
#define JIT_LIBPAD	16
#define luaJ_libtab(L)	((const JitLibEntry *)(void *)G(L)->jit)
/* where the search for function 'f' starts in the table */
#define luaJ_libslot(f)	((unsigned)((size_t)(f) >> 4) & (JIT_LIBTAB - 1))
LUAJ_FUNC unsigned luaJ_num2str (const TValue *o, char *buff);
LUAJ_FUNC void luaJ_libinit (JitLibEntry *tab);
LUAJ_FUNC lua_CFunction luaJ_libfn (char lib, const char *name);
LUAJ_FUNC int luaJ_append (lua_State *L, const TValue *o, lua_Integer key,
                           const TValue *v);
LUAJ_FUNC int luaJ_libfast (lua_State *L, CallInfo *ci, StkId func,
                            int wanted, JitLibFn f);

/* try the C function at 'func' ('luaJ_libfast' if it has a fast version) */
l_sinline int luaJ_libcall (lua_State *L, CallInfo *ci, StkId func,
                            int wanted) {
  if (ttislcf(s2v(func))) {
    lua_CFunction cf = fvalue(s2v(func));
    const JitLibEntry *e = luaJ_libtab(L) + luaJ_libslot(cf);
    for (; e->cf != NULL; e++)
      if (e->cf == cf) return luaJ_libfast(L, ci, func, wanted, e->f);
  }
  return 0;
}

#endif
