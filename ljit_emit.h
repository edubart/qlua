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
#include "lgc.h"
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
#if defined(ljit_stencil_h)  /* (the helpers themselves run often enough) */
#define LUAJ_COLD	__attribute__((cold))
#else
#define LUAJ_COLD
#endif
#define MATH_PI		3.141592653589793238462643383279502884  /* lmathlib.c */

#if defined(LUAI_ASSERT) || defined(LUAJ_T2CHECK)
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

/* 'updatetrap' (lvm.c): do hooks make the interpreter go on? */
l_sinline int luaJ_trapped (const lua_State *L, CallInfo *ci) {
  if (l_likely(!ci->u.l.trap)) return 0;
  if (L->hookmask == 0) ci->u.l.trap = 0;
  return L->hookmask != 0;
}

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
/* a hash of the 48 bytes of a name with NULs behind it, 31 bits, never 0: the
   compiler folds it for a string literal (in few steps: thousands of stencils
   have such points) */
static inline __attribute__((always_inline)) uint32_t luaJ_muthash (const char *s) {
  uint64_t h = 0, w;
#define JIT_MH(i)  \
  __builtin_memcpy(&w, s + (i), 8); h = (h ^ w) * 0x9e3779b97f4a7c15u; h ^= h >> 32;
  JIT_MH(0) JIT_MH(8) JIT_MH(16) JIT_MH(24) JIT_MH(32) JIT_MH(40)
#undef JIT_MH
  return ((uint32_t)h & 0x7fffffffu) | 1u;
}
#define JIT_MUTPAD(s)	s "\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0"  \
	"\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0"
#define JIT_MUTNAMEMAX	47

#if defined(LUAJ_MUTATE)
/* is emitter point 'name' (a string literal) the active mutant? */
#define luaJ_mutated(name)  __extension__ ({  \
	static const char mpn_[] __attribute__((used, section("ljit_mutpts"),  \
	                                        aligned(1))) = name;  \
	_Static_assert(sizeof(name) <= JIT_MUTNAMEMAX + 1, "mutation point name too long");  \
	luaJ_mutated_(mpn_); })
LUAJ_FUNC int luaJ_mutated_ (const char *name);
/* value of hole MUT: luaJ_muthash of the active mutant, or 0 */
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
#define JIT_NONODE	0xffu	/* of no table: 'lsizenode' */

/* what a relocation refers to */
/* JIT_T_LOCAL: a place in the stencil's own code (main part, then cold
   part); 'addend' is its offset in the stencil image, 'id' the bias */
enum { JIT_T_HOLE, JIT_T_HELPER, JIT_T_SELF, JIT_T_RODATA, JIT_T_LOCAL };

/* 8 bytes; ljitgen checks that every value fits.  Those of a stencil's holes come
   first, by id (so those of code before others): what is written is worked out
   once for all that a hole has */
typedef struct JitReloc {
  uint16_t offset;   /* within the stencil's code */
  uint8_t kind;      /* JIT_R_*: what to write (backend) */
  uint8_t target;    /* JIT_T_* */
  int16_t id;        /* hole id (JIT_HOLE_*) or helper id (JIT_HELPER_*) */
  int16_t addend;    /* ELF addend, or offset into SELF/RODATA */
} JitReloc;

/* a stencil: offsets into the code and the relocations of all of them (those
   with identical contents share them; no pointers, so a PIE relocates none) */
typedef struct JitStencil {
  uint32_t code;     /* offset in luaJ_stcode */
  uint16_t rel;      /* index of the first relocation in luaJ_strel */
  uint16_t size;
  uint16_t csize;    /* cold part: 'csize' bytes after the main 'size' ones,
                        placed after the function's hot code */
  uint8_t nrel;
  int8_t tail_hole;  /* code hole of a final jump (JIT_ARCH_JUMPSIZE), or -1 */
} JitStencil;

LUAI_DDEC(const unsigned char luaJ_stcode[];)
LUAI_DDEC(const JitReloc luaJ_strel[];)
#define jit_stcode(s)	(luaJ_stcode + (s)->code)
#define jit_strel(s)	(luaJ_strel + (s)->rel)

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
** with constant keys that surely follow it ('newtpl', ljit_r_table.c)
** make, with these keys in the nodes where the stock functions put them,
** but without values.  NEWTABLE copies it.  A key without a value is as
** good as none, but for the places of others, and so for the order of
** 'next': when one of these gets nil, the table gets the places without them
** ('luaJ_h_nilfield').  (So there is no room for keys that a table may get later: one
** that does not get them all would list the others in another order.)
*/
#define MAXTPLNODES	32  /* limits of templates */
typedef struct JitTpl {
  struct JitTpl *next;  /* others of the same prototype */
  struct JitTpl *base;  /* the constructor's, if this has more keys, or itself */
  unsigned nbytes, abytes;  /* sizes of the blocks for nodes and array */
  unsigned total;       /* of all blocks */
  unsigned nhead;       /* bytes before the nodes ('lastfree', ltable.c) */
  lu_byte n, at[MAXTPLNODES];  /* ('base') its keys: their nodes in their order */
  lu_byte cut, prev;    /* 1 + the node of the last one, if the others are where they
                           are without it, and the one that leads to it */
  lu_byte cutfree;      /* LASTFREE without it (8 nodes or more) */
  unsigned short cutlid;  /* the layout without it, and the link of 'prev' */
  int prevnext;
  Table t;              /* (no object: not known to the collector) */
} JitTpl;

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
LUAJ_FUNC int luaJ_intr_of (lua_CFunction cf, Instruction i);
LUAJ_FUNC int luaJ_intr_many (int st);
LUAJ_FUNC int luaJ_select_intr (JitCtx *J, int pc);  /* (OP_CALL) */
LUAJ_FUNC lua_CFunction luaJ_intr_cfn (int st);  /* ljit_r_intr.c */

/* tier-2 emitter support (ljit.c, for ljit_r_tr.c) */
LUAJ_FUNC const JitStencil *luaJ_stencil (int st);
LUAJ_FUNC uint32_t luaJ_t1saw (const Proto *p, int pc);
LUAJ_FUNC int luaJ_findstencil (const char *name, uint32_t h);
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
LUAJ_FUNC CallInfo *luaJ_mmframe (lua_State *L, CallInfo *ci, const TValue *f,
    const TValue *p1, const TValue *p2, const TValue *p3, void *cont);
LUAJ_FUNC CallInfo *luaJ_mmget (lua_State *L, CallInfo *ci, const TValue *t,
    TValue *key, StkId val, lu_byte tag, void *cont);
LUAJ_FUNC CallInfo *luaJ_mmset (lua_State *L, CallInfo *ci, const TValue *t,
    const TValue *key, const TValue *val, void *cont);


/*
** Library functions called without a C frame (ljit_r_lib.c).  'libtab'
** comes after 'hint' in JitState: function address -> fast version.
*/
typedef int (*JitLibFn) (lua_State *L, StkId a, int n);
typedef struct JitLibEntry { lua_CFunction cf; JitLibFn f; } JitLibEntry;
#define JIT_LIBTAB	64
#define JIT_LIBPAD	16
#define luaJ_libtab(L)	\
	((const JitLibEntry *)(void *)((const JitHint *)(void *)G(L)->jit + 1))
/* where the search for function 'f' starts in the table */
#define luaJ_libslot(f)	((unsigned)((size_t)(f) >> 4) & (JIT_LIBTAB - 1))
/* where regions found methods, after 'libtab': the metatable 'mt' leads to 'v' for
   'key', its closure, or (plus 1) the table in '__index', which had no such key
   (regions look there again), or (plus 2) a C function;
   both tables are watched, and nothing has changed since 'seen' */
typedef struct JitMethod {
  const Table *mt; const TString *key; unsigned long seen; uintptr_t v;
} JitMethod;
#define JIT_METHODS	1024
/* its place.  (A sum of two addresses would be the same for many pairs) */
#define luaJ_method(L,mt,hash)  \
	((JitMethod *)(void *)((char *)(size_t)  \
	  (luaJ_libtab(L) + JIT_LIBTAB + JIT_LIBPAD) +  \
	  ((((unsigned)(size_t)(mt) * 0x9E3779B1u >> 17) ^ (unsigned)(hash) << 5) &  \
	   (JIT_METHODS - 1) * sizeof(JitMethod))))
LUAJ_FUNC unsigned luaJ_num2str (const TValue *o, char *buff);
LUAJ_FUNC void luaJ_numtostr (lua_State *L, TValue *o);
extern double luaJ_strtod (const char *s, char **end);
LUAJ_FUNC void luaJ_libinit (JitLibEntry *tab);
LUAJ_FUNC lua_CFunction luaJ_libfn (char lib, const char *name);
LUAJ_FUNC const char *luaJ_libname (lua_CFunction cf, char *lib);
LUAJ_FUNC int luaJ_growitem (lua_State *L, Table *t, lua_Unsigned u);
LUAJ_FUNC int luaJ_setitem (lua_State *L, Table *t, lua_Integer key, const TValue *v);
LUAJ_FUNC int luaJ_setkey (lua_State *L, Table *t, GCObject *key, const TValue *v,
                           TValue *at);
LUAJ_FUNC int luaJ_nextkey (lua_State *L, Table *t, const TValue *key, StkId out);
LUAJ_FUNC int luaJ_getany (Table *t, const TValue *key, TValue *v);
LUAJ_FUNC int luaJ_setany (lua_State *L, Table *t, const TValue *key, const TValue *v);
LUAJ_FUNC int luaJ_newitem (lua_State *L, Table *t, const TValue *key,
                            const TValue *v);
LUAJ_FUNC int luaJ_append (lua_State *L, const TValue *o, lua_Integer key,
                           const TValue *v, int region);
LUAJ_FUNC TString *luaJ_newlstr (lua_State *L, const char *s, size_t l);
LUAJ_HELPER int luaJ_h_join (lua_State *L, StkId ra, unsigned int n, StkId to);
LUAJ_FUNC int luaJ_f_concat (lua_State *L, StkId a, int n);
LUAJ_FUNC int luaJ_f_strless (lua_State *L, TString *a, TString *b);
LUAJ_FUNC int luaJ_f_tabeq (lua_State *L, Table *a, Table *b);
LUAJ_FUNC int luaJ_f_hidden (lua_State *L, Table *mt, Table *b);
#define JIT_CALLROOM	64	/* stack slots that it needs after its arguments */
LUAJ_FUNC int luaJ_f_call (lua_State *L, StkId a, int n);
LUAJ_FUNC int luaJ_f_calls (lua_State *L, StkId a, int n);
LUAJ_FUNC int luaJ_f_find (lua_State *L, StkId a, int n);
LUAJ_FUNC int luaJ_f_tonumber (lua_State *L, StkId a, int n);
LUAJ_FUNC JitLibFn luaJ_libkeep (lua_CFunction cf, int *kind);
LUAJ_FUNC int luaJ_istext (const TString *ts);
LUAJ_FUNC int luaJ_issure (const TString *ts);
LUAJ_FUNC int luaJ_f_sure (lua_State *L, StkId a, int n);
LUAJ_HELPER TString *luaJ_h_numstr (lua_State *L, const TValue *o);
LUAJ_HELPER TString *luaJ_h_char (lua_State *L, lua_Integer c);
LUAJ_HELPER int luaJ_libfast (lua_State *L, CallInfo *ci, StkId func,
                              int wanted, JitLibFn f);

/* the 'n' results of a C function, below L->top, go to 'func' ('moveresults') */
l_sinline void luaJ_moveres (lua_State *L, StkId func, int n, int wanted) {
  StkId from = L->top.p - n;
  int i;
  if (l_likely(n == 1 && (wanted == 1 || wanted == LUA_MULTRET))) {
    setobjs2s(L, func, from);
    L->top.p = func + 1;
    return;
  }
  if (wanted == LUA_MULTRET) wanted = n;
  for (i = 0; i < wanted; i++) {
    if (i < n) { setobjs2s(L, func + i, from + i); }
    else setnilvalue(s2v(func + i));
  }
  L->top.p = func + wanted;
}

/* try the C function 'cf' at 'func' ('luaJ_libfast' if it has a fast version) */
l_sinline int luaJ_libcall (lua_State *L, CallInfo *ci, StkId func,
                            lua_CFunction cf, int wanted) {
  const JitLibEntry *e = luaJ_libtab(L) + luaJ_libslot(cf);
  for (; e->cf != NULL; e++)
    if (e->cf == cf) return luaJ_libfast(L, ci, func, wanted, e->f);
  return 0;
}

/*
** {======================================================
** The helpers of the stencils, by the file that has them: ljit_r_<fam>.c
** =======================================================
*/

/* arith */
typedef struct JitI2 { lua_Integer v; lua_Integer ok; } JitI2;
LUAJ_HELPER lua_Number luaJ_h_numpow (lua_State *L, lua_Number a, lua_Number b);
LUAJ_HELPER lua_Number luaJ_h_numidiv (lua_State *L, lua_Number a, lua_Number b);
LUAJ_HELPER lua_Number luaJ_h_nummod (lua_Number a, lua_Number b);
LUAJ_HELPER JitI2 luaJ_h_flt2int (lua_Number n);
/* call */
LUAJ_HELPER void luaJ_h_pushpcall (lua_State *L, CallInfo *ci, StkId base, int n,
                                   l_uint32 fsize);
LUAJ_HELPER JIT_PN uintptr_t luaJ_h_pcallrest (lua_State *L, CallInfo *ci,
                                StkId base, StkId ra, int n, void *post);
LUAJ_HELPER JIT_PN uintptr_t luaJ_h_callslow (lua_State *L, CallInfo *ci,
                        StkId base, StkId ra, int nresults, void *post);
LUAJ_HELPER JIT_PN uintptr_t luaJ_h_tailslow (lua_State *L, CallInfo *ci,
                        StkId base, StkId ra, int b, int nparams1);
LUAJ_HELPER JIT_PN uintptr_t luaJ_h_rethook (lua_State *L, CallInfo *ci,
                        StkId base, StkId ra, int n, int nparams1) LUAJ_COLD;
LUAJ_HELPER JIT_PN uintptr_t luaJ_h_retclose (lua_State *L, CallInfo *ci,
                        StkId base, StkId ra, int n, int nparams1);
LUAJ_HELPER void luaJ_h_varargprep (lua_State *L, CallInfo *ci);
LUAJ_HELPER void luaJ_h_tforcall (lua_State *L, StkId func, int nresults);
/* intr */
LUAJ_HELPER int luaJ_h_sub (lua_State *L, StkId func, StkId top);
LUAJ_HELPER TString *luaJ_h_substr (lua_State *L, const TString *str,
                                    lua_Integer i, lua_Integer j);
LUAJ_HELPER int luaJ_h_strless (lua_State *L, const TValue *x, const TValue *y);
/* load */
LUAJ_HELPER int luaJ_h_closure (lua_State *L, CallInfo *ci, StkId ra,
                                unsigned int bx);
LUAJ_HELPER void luaJ_h_concat (lua_State *L, CallInfo *ci, StkId ra,
                                unsigned int n);
LUAJ_HELPER void luaJ_h_close (lua_State *L, CallInfo *ci, StkId ra);
LUAJ_HELPER void luaJ_h_tbc (lua_State *L, CallInfo *ci, StkId ra);
LUAJ_HELPER l_noret luaJ_h_errnnil (lua_State *L, CallInfo *ci,
                                    unsigned int bx) LUAJ_COLD;
/* loop */
LUAJ_HELPER int luaJ_h_forprep (lua_State *L, StkId ra) LUAJ_COLD;
/* mm */
LUAJ_HELPER JIT_PN uintptr_t luaJ_h_mmpost (lua_State *L, CallInfo *ci,
                                            StkId base);
LUAJ_HELPER JIT_PN uintptr_t luaJ_h_mmslow (lua_State *L, CallInfo *ci,
                                            StkId base, void *cont);
LUAJ_HELPER CallInfo *luaJ_h_tforframe (lua_State *L, CallInfo *ci, StkId func,
                                        int nresults, void *cont);
/* table */
LUAJ_HELPER JIT_PN uintptr_t luaJ_h_tabslow (lua_State *L, CallInfo *ci,
                                StkId base, void *cont) LUAJ_COLD;
LUAJ_HELPER JIT_PN uintptr_t luaJ_h_tabbarrier (lua_State *L, CallInfo *ci,
                                StkId base, Table *h, void *cont);
LUAJ_HELPER void luaJ_h_newtable (lua_State *L, StkId ra, unsigned nh,
                                  unsigned na);
LUAJ_HELPER Table *luaJ_h_newtpl (lua_State *L, JitTpl *tpl);
LUAJ_HELPER JIT_PN uintptr_t luaJ_h_nilfield (lua_State *L, CallInfo *ci,
                                      StkId base, const JitTpl *tpl, void *cont);
LUAJ_FUNC JitTpl *luaJ_tplkey (lua_State *L, const JitTpl *tpl, TString *key);
LUAJ_HELPER int luaJ_h_haslid (lua_State *L, Table *t, int want);
LUAJ_FUNC int luaJ_givelid (lua_State *L, Table *t);
LUAJ_FUNC int luaJ_lidlacks (lua_State *L, const Table *t, const void *key);
LUAJ_FUNC int luaJ_lidhas (lua_State *L, int id, uint32_t off, unsigned lsize,
                           const void *key);
LUAJ_FUNC int luaJ_lidof (lua_State *L, uint32_t off, unsigned lsize,
                           const void *key);
LUAJ_HELPER void luaJ_h_growlist (lua_State *L, Table *t, unsigned na);
/* t2, and tr (trdeopt) */
struct JitT2Ref; struct TRGuard;
LUAJ_HELPER void *luaJ_h_t2enter (lua_State *L, CallInfo *ci,
                                  struct JitT2Ref *r) LUAJ_COLD;
LUAJ_HELPER void *luaJ_h_trdeopt (lua_State *L, CallInfo *ci,
                                  struct TRGuard *g);
LUAJ_HELPER void luaJ_h_real (lua_State *L, StkId base, StkId ra, void *tpl);
LUAJ_HELPER void luaJ_h_gcstep (lua_State *L, CallInfo *ci,
                                const Instruction *pc, int top);
LUAJ_HELPER void luaJ_h_moreroom (lua_State *L, CallInfo *ci,
                                  const Instruction *pc, int top, int need,
                                  struct JitT2Ref *r);

/* for the main position of integers and objects: 'jit_hashmod' */
LUAI_DDEC(const uint64_t luaJ_modk[32][2];)

/* functions of the libraries whose address compiled code compares */
#define JIT_LIBFN(n)	LUAI_FUNC int luaJ_##n (lua_State *L);
LUAI_FUNC int luaJ_finishpcall (lua_State *L, int status, lua_KContext extra);
JIT_LIBFN(setmetatable) JIT_LIBFN(type) JIT_LIBFN(assert) JIT_LIBFN(select)
JIT_LIBFN(ipairs) JIT_LIBFN(ipairsaux) JIT_LIBFN(pairs) JIT_LIBFN(next)
JIT_LIBFN(tostring) JIT_LIBFN(pcall) JIT_LIBFN(error)
/* (up to here: lbaselib.c; then lstrlib.c, lcorolib.c) */
JIT_LIBFN(str_byte) JIT_LIBFN(yield)

/* }====================================================== */

#endif
