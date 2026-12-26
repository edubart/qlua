/*
** $Id: ljit_r_tr.c $
** Copy-and-patch JIT, tier 2: the region compiler (overview: ljit_t2.h)
** See Copyright Notice in lua.h
**
** A region is a range of pcs [h, e] closed by a back-edge; it accepts
** every opcode.  Three kinds of code for an instruction:
**  - a register operation (the t2_* stencils, typed field access);
**  - a register-preserving copy of its tier-1 stencil (tm_*): operands
**    and result in their slots, the cached registers survive;
**  - a BRIDGE: every dirty register is stored, the ordinary tier-1
**    stencil runs with its continuations in the region, and after it
**    every slot is untyped memory.
** The slow path of the first two kinds writes the registers back and
** continues in tier 1.
**
** State of a slot at a pc: type (unknown, INT, FLT, TAB), in memory or in
** a register, clean or dirty (memory out of date); or a COPY of another
** slot or upvalue: a MOVE, and so the arguments of an inlined call, is
** only done when one of the two slots changes, and uses of the copy use
** its source; or a table that is not created, whose fields are slots of
** their own (ljit_r_virt.h); or a SUM, the same as a copy for 'slot +
** constant' that is only used as the key of arrays, whose accesses add the
** constant ('addkey').  And facts
** about its value ('Facts'): a table's layout, a function, the items of a
** loop, an item of an array.  Extra slots behind the frames hold what a loop
** loads in every turn, upvalues and addresses of arrays.  The analysis only
** chooses states; every edge is made true by explicit code (stores, guarded
** loads, tag checks), so its heuristics cannot make the code wrong; what it
** believes of facts can.  A pc of an inner loop may have two
** nodes: one for the first iteration, one for the others, which start with
** everything the end of the loop knows (types and functions checked, a sum
** that is a float by now, dead values in registers).
**
** Calls of Lua functions, and metamethods that are such, are inlined when the
** function is known ('inlinefn'): its code is appended, its frame lies in the
** caller's.
**
** Passes: liveness (which slots are still read), ANT (both backward, per pc;
** ANT: slots used as a number before the next bridge or definition), ANALYZE
** (forward to a fixpoint), MARK (final routes, webs of (node, slot) sharing a
** register, weights), coloring by weight, EMIT (chains of nodes, then edge
** stubs and exits).  The same function 'lower' runs in the last three.
**
** The region compiler is one translation unit in several files.  Where things
** are, in the order in which to read them (other files and the tests name
** ljit_r_tr.c for all of them):
**  ljit_t2.h       overview, and what the compiler shares with ljit_r_t2.c
**  ljit_r_tr.c     here: types and state ('TR'), limits, memory of the compiler
**  ljit_r_spec.h   values and types seen in the live frame; the plan (kind of
**                  code) of each instruction; ANT
**  ljit_r_node.h   items of code and exits; nodes, routes, edges and facts;
**                  operands in registers
**  ljit_r_low.h    code for arithmetic, compares, arrays and counted loops, and
**                  what loops keep in extra slots
**  ljit_r_obj.h    code for methods, metamethods and fields
**  ljit_r_blt.h    code for builtin functions and 'ipairs'
**  ljit_r_virt.h   tables that are not created; liveness of slots
**  ljit_r_tr.c     again: 'lower', the passes, inlining, 'luaJ_tr_compile'
**  ljit_r_trck.h, ljit_r_force.h    test builds only: the self-check, and
**                  checks that fail on purpose
*/

#define ljit_r_tr_c
#define LUA_CORE

#include "lprefix.h"

#include "lua.h"

#include "ljit.h"

#if defined(LUA_USE_JIT)

#include <math.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "ldebug.h"
#include "lobject.h"
#include "lopcodes.h"
#include "lstate.h"
#include "lstring.h"
#include "ltable.h"
#include "ltm.h"
#include "lvm.h"

#include "ljit_emit.h"
#include "ljit_stencils.h"
#include "ljit_t2.h"


#define TY_UNK	0
#define TY_INT	1
#define TY_FLT	2
#define TY_ANY	3	/* guess: do not treat as a number */
#define TY_TAB	3	/* state: a table (its pointer when in a register) */
#define ISADDMUL(op)  ((op) == OP_ADD || (op) == OP_SUB || (op) == OP_MUL ||  \
	(op) == OP_DIV || (op) == OP_ADDK || (op) == OP_SUBK ||  \
	(op) == OP_MULK || (op) == OP_DIVK)
#define TY_NUM	4	/* guess: a number, sometimes INT and sometimes FLT */
#define ST_REG	4
#define ST_DIRTY	8
#define ST_COPY	32	/* state: has the value of slot (or upvalue) SRC; dirty:
			   not copied yet */
#define ST_OK	16	/* state of an upvalue in memory: it is no slot of the
			   region's frame (nor is one in a register); of a kept
			   slot: it has a value of any type */
#define ST_SUM	64	/* state (with TY_INT): the integer in slot SRC plus OFF -
				   127, in no register; dirty: not in memory either */
#define SRC(x)	((x) >> 8 & 0xff)
#define OFF(x)	((uint32_t)(x) >> 16)
#define SUMOF(s,o)	(TY_INT | ST_SUM | ST_DIRTY | (State)(s) << 8 | (State)(o) << 16)
#define PENDING	(ST_COPY | ST_SUM)
#define COPYOF(s)	(ST_COPY | ST_DIRTY | (s) << 8)
#define SAMECOPY(v,o)	(((v) & PENDING) && ((v) | ST_DIRTY) == ((o) | ST_DIRTY))
#define TYPE(x)	((x) & 3)
typedef int State;
/* the state of a slot: function 'SRC' of 'fnk', not in memory (always dirty) */
#define ST_FNK		(1 << 25)
#define FNK(k)		(ST_FNK | ST_DIRTY | (k) << 8)
#define TR_MAXFNK	64
/* the state of a slot: virtual table 'k'.  (Always dirty: 'flush1' makes it) */
#define ST_VIRT		128
#define VT(k)		(ST_VIRT | ST_DIRTY | (k) << 8)
#define VT_ONE		(1 << 16)  /* a field more */
#define VT_META		(1 << 24)  /* it has a metatable */
#define ISVT(x)		((x) & ST_VIRT)
#define VTCOUNT(x)	((x) >> 16 & 0xff)
#define ISVTOF(x,k)	(ISVT(x) && SRC(x) == (k))

#define TR_MAXPC	1200	/* longest region (instructions) */
#define TR_MAXNODES	3000
#define TR_PCNODES	2	/* nodes per pc: the usual one, and that of an inner
				   loop after its first iteration ('steady') */
#define MAXWAYS		10	/* (of those: by the types of numbers) */
#if defined(__x86_64__) && !defined(__clang__)
#define NIREG	7	/* I0 to I7, without the scratch register */
#else
#define NIREG	6
#endif
#define ISCR	5	/* the scratch register: for the items of one instruction, up to
			   a call (t2_fcall, tm_LEN, tm_CALL) */
#define NFREG	7

/* what a failed guard saw: a type (TY_*), or what is not to be done again there.
   Guards and exits have the latter as their 'fb' (0: the type is looked at) */
#define FB_NOHOIST	5	/* do not load the slot on edges into pc */
#define FB_FLOATS	6	/* the check of 'items' failed */
#define FB_RUNS		7	/* what the region left out at pc does run */
#define FB_NODE		8	/* the node in the code at pc is not the key's, or
				   there is no string */
#define FB_HASH		9	/* the item at pc is in the hash part at times */
#define FB_FN		10	/* the call at pc is of the Proto 'key' at times */
#define FB_SETTAB	11	/* the store at pc replaces tables at times */
#define FB_GIVEN	12	/* not 'given': what is looked up at pc */
#define FB_NOKEY	14	/* no short string at pc at times (or an absent key) */
#define FB_MT		15	/* the metatable at pc is another one */
#define FB_DIV		16	/* the divisor at pc is not always the same */
#define FB_OWN		17	/* a check of the value compiler: 'learnown' */
#define FB_CALLEE	18	/* the CALL at 'key' (an address) was once of 'p' */
#define MAXCALLEE	4	/* (functions to choose among) */
#define OWN_AGAIN	16	/* (in 'here') */
#define OWN_STUCK	64	/* (nothing that was tried helped) */
#define MAXINHERIT	16
#define OWN_SLOT	((uint64_t)1 << 63)	/* (in the key) of a register, that of bit 48
				   on, before the instruction; 'nc': its tag
				   then, and 0x100.  A check has a SlotWhy */
#define OWN_WAY		((uint64_t)1 << 60)	/* no check: a rare way to there */
#define OWN_ANY		((uint64_t)1 << 47)	/* the type of a value that had several */
#define OWN_SET		32	/* (in 'here') a store may be of any item */
#define OWN_GROW	((uint64_t)1 << 61)	/* a store that was none after the last item */
#define OWN_TMP		((uint64_t)1 << 62)	/* the value is in the slot of bit 48 on */
#define OWN_FAR		((uint64_t)1 << 59)	/* a loop does not reach all of its items */
#define OWN_EACH	128	/* (in 'here') so it checks each when it gets there */
#define MAXGIVEN	16
#define MAXFNS		8	/* functions that are inlined at one call */
typedef struct TRFb {
  const Proto *p;      /* (only compared) */
  const void *key;     /* (as well) of the field, if 'nc'; FB_FN: the Proto (it
                          lives as long as the region: 'luaJ_t2_adddep'); FB_OWN:
                          the place of the check ('vwhy') */
  uint32_t nc;         /* the node in the code there (an inline cache), or 0 */
  int pc; short slot; short ty;
  int here;            /* FB_FN: see 'madehere'; TY_NUM: mostly a float; FB_OWN: bits:
                          what was expected */
} TRFb;

#define MAXFAILED	12
/* one compiled version of a region */
#define MAXSEEN	32	/* (the last one is for all others: NEVERSEEN) */
#define MAXMIXED	31	/* slots with integers and floats: 'ways' */
typedef struct TRVer {
  struct TRVer *next;
  unsigned char *code; size_t size;
  struct TRGuard *guards;
  unsigned long seen[MAXSEEN];  /* 'luaJ_changes' when all that leads to a
                                   method was looked at (tr_leadsto1) */
  struct VTpl *tpls;
  struct SlotWhy *whys;
  int nfb;
  int noidea;          /* the type of operands of which nothing is known */
  int nmixed, vn;      /* the 'mixed' slots of its code, which had this length */
  short mixed[MAXMIXED];
  struct { uint64_t why; int tag, n; } failed[MAXFAILED];  /* checks of the value
                          compiler: with what tag last, and how often */
  int nfailed;
  TRFb fb[1];          /* [nfb]: its facts */
} TRVer;

/* what fails at a check of a slot in the value compiler */
typedef struct SlotWhy {
  struct SlotWhy *next;
  uint64_t key;        /* of the fact ('vslotkey') */
  int slot;            /* in the region's frame */
  int bit, ty;         /* the bit of 'here'; the type that it did not have, or 0 */
} SlotWhy;
#define SLOTWHY(why)	((const SlotWhy *)(uintptr_t)((why) & ~OWN_SLOT))

typedef struct TRGuard {
  void *to;            /* where to go on, or NULL: tier 1 (first: tr_deopt) */
  JitT2Ref *r; TRVer *v;
  struct TRGuard *next;
  const Proto *p; int pc, slot;  /* what to learn about */
  int fslot, nr;       /* the slot in the region's frame; its slots */
  int fb;
  int off;             /* of a load that missed: its frame in the region's,
                          else -1 */
  int at;              /* where the region goes on, or -1: in inlined code */
  uint32_t nc;         /* see TRFb */
  uint32_t nc2;        /* of 'fuselib': the node of the second key */
  int tried, ty;       /* (of a load: the type expected) */
  int skip;            /* (of a store: see tm_newkey) */
  Proto *fn, *seen;    /* (of a call, or a method: a function there, and what
                          was there instead) */
  int here, seenhere;  /* ('madehere' of them) */
  int num;             /* did it see a number of the other type? */
  uint32_t n, n0;      /* failures; entries of the region at the first one */
} TRGuard;


/* checked builds: ljit_r_trck.h, and LUA_JIT_T2REGS=N: at most N registers
   per class */
#if defined(LUAI_ASSERT) || defined(LUAJ_T2CHECK)
#define TR_CHECK
static int maxregs (int n) {
  static int m = -1;
  if (m < 0) { const char *s = getenv("LUA_JIT_T2REGS"); m = s ? atoi(s) : 99; }
  return n < m ? n : m;
}
#else
#define maxregs(n)	(n)
#endif


/* what ANT asks for: a number, a table pointer */
#define W_NUM	1
#define W_TAB	2
#define W_FUN	4	/* called */
#define W_ARI	8	/* (with W_NUM) not only as the key of an array */
#define W_DIV	16	/* as a divisor, or in a power */
#define W_FLT	32	/* (with W_NUM) in an operation that makes it a float */
#define WANTS(a,ty)	((a) & ((ty) == TY_TAB ? W_TAB : W_NUM))

/* code references */
enum { K_NEXT, K_NODE, K_STUB, K_EXIT, K_ITEM, K_ABS };
typedef struct Ref { int kind; int v; } Ref;

/* where a closure has its upvalue 'n' */
/* values of holes: a pointer, a number of slots, upvalue 'n' of a closure */
#define ADDR(p)		((uint64_t)(uintptr_t)(p))
#define SLOTS(n)	((uint32_t)(n) * (uint32_t)sizeof(StackValue))
#define UPVOFF(n)  \
  ((uint32_t)(offsetof(LClosure, upvals) + (size_t)(n) * sizeof(UpVal *)))

typedef struct Item {
  int st;
  Ref cont, target, x0, skip, xt, post, x1, x2;
  uint32_t ra, rb, a;
  int kc;              /* pool index or -1 */
  uint32_t uvb, cs;    /* uvb: UPVOFF */
  uint32_t ko;         /* hole KO */
  int pushed;          /* 'base' is that of the inlined callee */
  int t1pc;            /* value holes are those of tier 1 at this pc, or -1 */
  uint64_t pc0, pc1;
  int baked;           /* 1: node 0 is in the code, 2: all three are */
  struct { uint32_t off, lsz; } bn[3];  /* holes B and C, A and K, BX and AX */
  uint32_t off, size, coff;
  int srcpc, role;     /* (ljit_r_trck.h) pc lowered; 0 in line, 1 edge
                          stub, 2 exit */
} Item;

/* registers and types at one point (emission) */
typedef struct Snap { State *st; signed char *reg; } Snap;

typedef struct Exit {
  int kind, tpc, gpc, slot, fb, pushed, item;
  int back;  /* of a store of an item: the item after it, or -1; else 0 */
  int any;   /* any new item, by 'luaJ_newitem' */
  int room;  /* for a lack of CallInfos or stack slots, maybe (NEEDROOM) */
  uint64_t why;  /* (ljit_r_val.h) the check that comes here, to be learned */
  Snap s;
} Exit;
enum { EX_T1, EX_INTERP, EX_GUARD,
       EX_SLOW, EX_LOAD };  /* slow path of an instruction: tier 1 runs it;
                               LOAD: of a typed load, whose type is counted */

typedef struct Stub { Snap from; int node, poll, tpc, item, pop; unsigned need; } Stub;

/* facts about the value of a slot: bit i is set if 'layout[i]' holds for it.
   What a Layout says goes by its 'ty':
   - TY_INT to TY_ANY: a table with node size and offset 'nc' (an inline cache)
     of the key 'key', whose value has this type;
   - 0 with a 'key': a closure of the Proto, or the C function, 'key';
   - or one of the following */
typedef uint64_t Facts;
#define MAXFACTS	64
#define FACT(i)		((i) < MAXFACTS ? (Facts)1 << (i) : 0)
#define LY_METHOD	5	/* an object whose method 'key' is the closure 'cl';
				   'nc', if not 0: the node of its metatable
				   with the '__index' function that gives it
				   ('puremm') */
#define LY_ITEM		6	/* a table with a value (not nil) in its array part at
				   the key 'slot + constant' in 'nc' ('itemkey') */
#define LY_GLOBAL	7	/* a table where 'key' has the C function 'cl' (with
				   'key2': has a table where that has it); or, if
				   'nc' is not 0, a closure whose upvalue
				   'nc' - 1 has such a table */
#define LY_TPL		8	/* a table copied from the template 'key' (JitTpl), not
				   seen by any other code yet */
#define LY_CLASS	9	/* (of ROOM) the metatable 'key2' leads to the function
				   'cl' by the name 'key', of a method or a
				   metamethod */
#define LY_NUM		10	/* the number 'key' > 0, of type 'nc' */
#define LY_CCALLS	11	/* a C function may be called from C (TFORCALL) */
#define LY_UPS		12	/* a closure with its upvalues in the slots where the
				   closure 'key' had them ('ups') */
#define LY_SELF		13	/* the running closure */
#define LY_CI		14	/* (of ROOM) a call was made: see 'room' */
#define LY_NONEW	15	/* a metatable without '__newindex'; with the name of
				   '__gc': without that and '__mode' */
#define LY_KEY		16	/* as TY_INT and so on, but with any value */
#define LY_UPVAL	17	/* what upvalue 'nc' of the running function has */
#define LY_IS		18	/* the string, or the closure, 'key' itself */
#define LY_MM		19	/* an object without 'key', and the function 'cl'
				   of its metatable for the event 'nc' */
#define LY_GET		20	/* (of ROOM) upvalue 'nc' of the closure 'key2'
				   is a table where 'key' has the closure 'cl' */
#define LY_FROM		21	/* what upvalue 'nc' of the closure 'key' has */
#define LY_OF		22	/* a table with the metatable 'key' */
#define LY_INDEX	23	/* the index of the counted loop in slot 'nc' (now) plus,
				   or minus, a value that it does not change: 'byindex' */
#define LY_LID		24	/* a table with layout number 'nc' ('luaJ_givelid') */
#define LY_FLOATS	25	/* a table with floats in its array part from the index
				   to the limit of the counted loop in slot 'nc' */
#define LY_ROOM		26	/* (and the next ones: + depth) see 'builtinroom' */
typedef struct Layout {
  uint32_t nc; int ty; const void *key, *key2; const LClosure *cl;
  int pc;              /* LY_GLOBAL, LY_METHOD: where it was looked up first */
} Layout;
#define ISTYPED(y)	((y)->ty != 0 && (y)->ty < LY_METHOD)
#define HASNODE(y)	(ISTYPED(y) || (y)->ty == LY_KEY)

#define ANYWAY		(~(uint64_t)0)

typedef struct TNode {
  int pc, dirty, nsucc, reach;
  int succ[MAXFNS];
  int item;            /* first item, or -1 */
  int taken;           /* a TESTSET that always jumps: no code tests it */
  int steady;          /* of an inner loop after its first iteration */
  int next;            /* another node for the same pc ('ways'), or -1 */
  uint64_t key;        /* the types that tell it from those */
  State *in, *out;     /* what is known of each slot before and after it */
  unsigned char *forced;
  Facts *facts;        /* before it */
} TNode;

typedef struct Opnd {
  int isk, ty, slot, reg, mem;
  uint32_t off;        /* of a key: its hole KO */
  lua_Integer i; lua_Number n;
} Opnd;

enum { M_ANALYZE, M_MARK, M_EMIT };

/* a function whose code is in the region: 0: the running one; others:
   inlined callees, their bytecode renumbered into the region's frame and
   appended to 'code' */
#define MAXUPS		6
typedef struct Ctx {
  Proto *p; LClosure *cl; const JitPcInfo *pi;
  int off;             /* its R[0] in the region's frame */
  int start, n;        /* its pcs in 'code' */
  int parent, callpc, depth;
  int at;              /* 'callpc', or the TAILCALL that enters it: then it has
                          the frame of the function that ends with that */
  int alt;             /* another function that is called there, or 0 */
  int loops;           /* has any */
  int warm;            /* see 'never' */
  int mm;              /* an '__index' function, called by a SELF or GETFIELD */
  uint32_t mmnode;     /* of one: the node of its metatable that has it, as in
                          an inline cache */
  int ret, pure;       /* where it returns, or -1; of one: see 'puremm' */
  int cm;              /* 1: the '__call' of the table called, which gets that
                          table before the arguments (the CALL has its B) */
  int skip;            /* of an operator: 1 if a MMBIN* follows it */
  int second;          /* of one: its second operand has the metamethod */
  int level;           /* the region's function in itself, with real calls */
  int va;              /* of a function with '...': its frame is that far above
                          the one that the call made */
  int pcall;           /* 0, or C of the CALL of 'pcall', which calls it: see
                          'trypcall' */
  int dup;             /* the caller again, for the real call ('inlinefn') */
  int src;             /* the slot (+ 1) that its closure is copied from, or -1 */
  int nups;            /* upvalues that are slots of the region's function: */
  struct { short b, slot; } ups[MAXUPS];  /* ('upslots') */
} Ctx;
#define UPSKEY(c)	((c)->cl ? (const void *)(c)->cl : (c)->p)
/* pseudo-slots before the last: the address, in a register, of the array of the
   table in slot 'arrof'.  Only for its known items ('items'): what makes them
   known loads it again, and an array that may be resized has none ('Facts').
   A slot that gets another table may get what is known of that one too: the
   address is forgotten ('newvalues').  And after those: the table, in a
   register, that upvalue 'upvof' has of the closure in slot 'arrof' (see
   'lowgetglob').  Then two of an item of that table, see 'carry' */
#define NARR	6
#define NUPT	4
#define NCARRY	2
#define NKEPT	8
#define NSEEN	8
#define NPSEUDO	(NARR + NUPT + NCARRY)
#define CARRY(R)	(ARRS(R) + NARR + NUPT)
/* the last slots of a region: values that stay the same in a loop, see 'fixed' */
#define NTOP	4  /* slots before them: builtins write as many above their arguments */
#define KEPT(R)	((R)->nr - (R)->nroom + NTOP)
#define ISKEPT(R,s)	((s) < (R)->nr && (s) >= KEPT(R))
#define ARRS(R)	(ROOM(R) - (R)->narr)
#define ISARR(R,s)	((s) >= ARRS(R) && (s) < ROOM(R))
/* the last pseudo-slot: ST_ROOM when the checks that hold until the next
   bridge were made (region valid, CallInfos, stack: 'lowinline') */
#define ROOM(R)	((R)->ns - 1)
#define ST_ROOM	TY_INT
#define TR_MAXCTX	40
#define TR_MAXINL	900
#define TR_MAXTRIES	20
#define MAXWANTED	8	/* results of an inlined call */

/* C functions with code in regions: 'builtins' */
enum { MO_NONE, MO_FLOOR, MO_CEIL, MO_SQRT, MO_ABS, MO_MIN, MO_MAX, MO_ASSERT,
       MO_BYTE, MO_SUB, MO_SETMT, MO_TYPE, MO_MTYPE, MO_EXP,
       MO_DEG = MO_EXP + 9, MO_RAD, NBUILTIN };

#define ISTYPEF(m)	((m) == MO_TYPE || (m) == MO_MTYPE)

/* an array's value, and whether others there are of other classes */
typedef struct TRSpec { TValue v; Table *mixed; } TRSpec;

/* a table that is not created (ljit_r_virt.h) */
#define VMAX		24
typedef struct VObj {
  int pc;              /* of its NEWTABLE */
  int f;               /* first slot of its fields; 0: it is created */
  int home;            /* see 'newhome': the variable whose table it is, or 0 */
  int n, na, nh;       /* number of keys; sizes for 'luaH_resize' */
  const TString *key[VMAXKEYS];  /* NULL: the integer 'ikey' */
  lua_Integer ikey[VMAXKEYS];
  int at[VMAXKEYS];    /* the pc that first sets it, ... */
  short from[VMAXKEYS];  /* ... from this slot, or constant -1 - 'from' */
  Table t; Node node; TValue tv;  /* a guess: what it could be */
  unsigned long gain, loss;  /* (MARK) by it, and where it gets real */
} VObj;

/* a value that stays the same in the loop at 'h' ('kept') */
typedef struct Kept { int h, op, ty, st; uint32_t b, c; const void *key; } Kept;
#define KUPVAL	2	/* 'op': upvalue 'c' of the closure 'b', or its field 'key' */

#define KCLOSURE	(126u << 8)	/* 'b': the closure of layout 'b' - 1 (LY_IS) */
#define ISSUM(v)	((v)->op > KUPVAL)  /* an operation, else a load */

typedef struct TRChunk { struct TRChunk *next; size_t size; } TRChunk;

typedef struct Given { int pc, lo, end, s, f, c, on; } Given;  /* see 'given' */

typedef struct TR {
  lua_State *L;
  TValue globals;
  struct { Proto *p; LClosure *cl; int here; } fn[MAXFNS];  /* [nfn] see 'addfn' */
  int nfn, cmhere, pchere, fnhere;  /* for 'inlinefn': a '__call' function, C of the
                              CALL of 'pcall', a function made by the region */
  Proto *p;
  Instruction *code;       /* [vn] */
  int usesci;              /* a value is in the register of 'ci' */
  int only;                /* no other compiler than 'vregion' */
  int alias;               /* may upvalues be slots of the frame? ('aliases') */
  int lost;                /* a value found no register (color) */
  int selftop;             /* the slots that a call of itself needs, or 0 */
  short *ctxof;            /* [vn] */
  int *retto;              /* [vn] where an inlined return goes, or -1 */
  short *inl;              /* [vn] context a CALL is inlined as, or 0 */
  short *cst;              /* [vn] tier 1's stencil for a call, by the function
                              that was seen: 'closeopen' */
  lua_CFunction *cfn;      /* [vn] that function, where 'cst' is set */
  unsigned char *open;     /* [vn] a builtin's call that was open: 'closeopen';
                              a GETTABUP: 'fuselib' */
  unsigned char *ipair;    /* [vn] the TFORCALL of a loop over 'ipairs', and the
                              call of 'ipairs' before it: 'isipairs' */
  unsigned char *cold;     /* [vn] not compiled: the region leaves there */
  unsigned char *pred;     /* [vn] a test of which one way is compiled: 1 the
                              next pc, 2 the jump (0: both) */
  int vn, maxvn, nctx;
  int full;                /* no room to inline some call */
  Ctx ctx[TR_MAXCTX];
  int pop;                 /* context whose frames are pushed now */
  JitT2Ref *r; TRVer *v;
  int at, xn, xitem;       /* second entry: its pc (or -1), node, item */
  int h, e, nb;
  int nr, ns;          /* frame slots; and with the upvalues after them */
  StkId base; LClosure *cl;
  TRSpec specbuf[8];              /* of 'specdef' */
  unsigned char *antin, *antout;  /* [nb][nant] */
  int nant;                       /* 'ns', rounded up for 'addall' */
  unsigned char *plan;            /* [nb] */
  unsigned *weight;               /* [nb] */
  int *loop;                      /* [vn] head of the innermost loop around
                                     the pc if no other is in it, or -1 */
  int narr;                       /* NPSEUDO, NARR, or 0: no use for them */
  int upt;                        /* the pseudo-slot for this GETTABUP, or -1 */
  int lacks;                      /* see 'classof' */
  short arrof[NPSEUDO];           /* a slot, or -1 */
  unsigned char upvof[NPSEUDO];
  int upsrc;                      /* 'upslot1': its closure's slot */
  int upfn;            /* may an upvalue get another function?  (set in ANALYZE) */
  char both[256];                 /* slots that turns of a loop left as integers
                                     and as floats: no edge checks their type */
  int cget, cset, cend;           /* see 'carry'; cend 0: there is none */
  int bitop, bidep;               /* see 'builtinroom' */
  int nkept, nroom;               /* values that stay in a loop, slots for them */
  int nost;                       /* none that the loop stores, too */
  int nsums, rep[NKEPT];          /* see 'keptsum': where sums are made that come again */
  int more;                       /* set: analyze (1) or plan (2) again */
  struct { Kept v; int pc; } seen[NSEEN]; int iseen;  /* the last ones */
  Kept kept[NKEPT];
  int into;                       /* the one that this instruction gives, or -1 */
  int alone;                      /* the next exit is not to be shared: it goes
                                     back ('back'), or makes room */
  int asks;                       /* the node only asks for a type: 'askway' */
  int iscopy;                     /* it gives a copy ('copyslot' did the facts) */
  uint64_t *lw;                   /* [vn][4] of a loop's start: slots it writes */
  unsigned char *same;            /* a load that may be kept: see 'sameloads' */
  Item none;                      /* see 'put' */
  int back;                       /* the first node that 'lower' made dirty */
  int *lback;                     /* of a loop's start: the last jump to it, or 0 */
  int *lend;                      /* of a loop's start: see 'loops' */
  Facts *want; unsigned *wantk;   /* of it: see 'lacks' */
  int *lhead;                     /* of it: where an iteration starts, for
                                     'ipairs' the TFORCALL */
  unsigned w;                     /* (MARK) weight of the current node */
  int *nodeof;                    /* [nb][TR_PCNODES] node or -1 */
  int nmore;                      /* nodes besides the first one of each */
  short mixed[MAXMIXED]; int nmixed;  /* slots, see 'ways' */
  TNode *nodes; int nnodes, maxnodes;
  unsigned char *tmpw;            /* [ns] ('merge') */
  int mode, n, pc;                /* current node and its pc */
  State *cur;                     /* [ns] */
  signed char *creg;              /* [ns] register of cur (EMIT) */
  Facts *facts;                   /* [ns] now */
  Facts *looked;                  /* [ns] found out somewhere */
  Facts *gone;                    /* [vn] taken away at the instruction */
  Layout layout[MAXFACTS]; int nlayout;
  Facts kind[LY_ROOM + 1];        /* which of them have this 'ty' */
  Given given[MAXGIVEN]; int ngiven;
  unsigned need;                  /* of them, for the current edge */
  int sums;                       /* is there any ST_SUM? */
  int isint;                      /* ('def') the slot has an integer's tag */
  int isdiv;                      /* the fact LY_NUM of what it defines, or -1 */
  const void *isk; uint32_t isnc;  /* 'lowgetis': its key, and the node */
  Facts selff;                    /* of what this SELF, GETTABUP or NEWTABLE
                                     gives */
  size_t ncells;                  /* size of the next three: 2 * nodes * ns */
  int *web;                       /* union-find */
  unsigned *wwt; signed char *wcol;
  int fscr, needf;
  int *busy;                      /* [nodes] registers taken there ('color') */
  Item *items; int nitems, maxitems;
  Exit *exits; int nexits, maxexits;
  Stub *stubs; int nstubs, maxstubs;
  uint64_t *pool; int npool, maxpool, nseen;
  uint64_t fnk[TR_MAXFNK]; short fnkst[TR_MAXFNK]; int nfnk;  /* functions known
                                   and the stencils that store them */
  int next;                       /* node to lay out next, or -1 */
  int role;                       /* of the items emitted now */
  TRChunk *mem;                   /* chunks to free, the largest first */
  char *top; size_t left;         /* free space of the last one */
  State *insave;                  /* the in-states before 'spill' */
  int weak;                       /* 'fixup' made one of them weaker */
  struct TRMemo *memo;            /* [MEMO], or NULL: the code may change */
  short (*wr)[2];                 /* 'wrslots' of each pc, or NULL: likewise */
  const char *why;
  lua_CFunction fns[NBUILTIN];    /* of 'builtins' */
  VObj vo[VMAX]; int nv;          /* see ljit_r_virt.h; 'nv' is 0 when none is */
  int nguess;                     /* virtual, but they still are guesses */
#define NGUESS(R)	((R)->nguess ? (R)->nguess : (R)->nv)
  int nf;                         /* the slots of all frames */
  uint64_t *live;                 /* [nb][4] slots that are read later */
  int stripped;                   /* nobody knows which locals are active */
  int anyvirt;                    /* virtual tables, or calls of 'type' for them */
  State *vsave;                   /* [ns] */
  int vpc;                        /* where an exit goes on ('real') */
  int inexit, made;
} TR;

#define fail(R,msg)	((R)->why = (msg), 0)
#define srcof(R,s)	((R)->cur[s] & ST_COPY ? SRC((R)->cur[s]) : (s))
#define inr(R,pc)	(((pc) >= (R)->h && (pc) <= (R)->e) ||  \
			 (R)->ctxof[pc] > 0)
/* from an instruction of the region to the next one, or back: the rest of the
   function lies between the last one and the inlined code */
#define NEXT(R,pc)	((pc) == (R)->e ? (R)->p->sizecode + 2 : (pc) + 1)
#define PREV(R,pc)	((pc) == (R)->p->sizecode + 2 ? (R)->e : (pc) - 1)
#define CT(R,pc)	(&(R)->ctx[(R)->ctxof[pc]])
#define KT(R,pc)	(CT(R,pc)->p->k)
#define PI(R,pc)	(&CT(R,pc)->pi[(pc) - CT(R,pc)->start])
#define AIN(R,pc)	((R)->antin + (size_t)((pc) - (R)->h) * (size_t)(R)->nant)
#define AOUT(R,pc)	((R)->antout + (size_t)((pc) - (R)->h) * (size_t)(R)->nant)
#define IN(R,n)		((R)->nodes[n].in)
#define OUT(R,n)	((R)->nodes[n].out)
#define FORCED(R,n)	((R)->nodes[n].forced)

#define TR_CHUNK	((size_t)64 << 10)
#define TR_KEEP		((size_t)1 << 20)

/* memory that lives as long as the compilation; 'tmem': zeroed.  In chunks,
   each larger than those before; one of up to TR_KEEP bytes stays for the next
   compilation (new pages from the system cost more than what is done there) */
static void *tmemraw (TR *R, size_t n) {
  char *m;
  n = (n + 16) & ~(size_t)15;  /* (never 0) */
  if (n > R->left) {
    TRChunk *c;
    size_t k = R->mem ? 2 * R->mem->size : TR_CHUNK;
    if (k < n) k = n;
    if ((c = (TRChunk *)malloc(sizeof(TRChunk) + k)) == NULL) {
      R->why = "out of memory"; return NULL;
    }
    c->next = R->mem; c->size = k; R->mem = c;
    R->top = (char *)(c + 1); R->left = k;
  }
  m = R->top;
  R->top += n; R->left -= n;
  return m;
}

static void *tmem (TR *R, size_t n) {
  void *m = tmemraw(R, n);
  return m ? memset(m, 0, n) : NULL;
}

#define GROW(R,arr,n,max,T,none)  \
  { if ((n) >= (max)) {  \
      int k_ = (max) ? 2 * (max) : 128;  \
      T *a_ = (T *)realloc((arr), (size_t)k_ * sizeof(T));  \
      if (a_ == NULL) { (R)->why = "out of memory"; return none; }  \
      (arr) = a_; (max) = k_; } }


/* the parts, in the order in which they need each other (head of this file) */
#include "ljit_r_spec.h"
#include "ljit_r_node.h"
#include "ljit_r_low.h"
#include "ljit_r_obj.h"
#include "ljit_r_blt.h"
#include "ljit_r_virt.h"

/* does the instruction at 'pc' use a slot as a number that has integers at times
   and floats at others?  Then this node only asks which it is, and goes on at the
   same pc in one of two others: 1, or -1 for an error; else 0 */
static int askway (TR *R, int pc) {
  Opnd x, y, *o = &x;
  int k, s, w, it;
  Ref rj;
  if (R->nodes[R->n].key == ANYWAY) return 0;
  x.isk = y.isk = 0;
  if (GET_OPCODE(R->code[pc]) == OP_CALL) {
    if (!ISTWOMM(R, pc)) return 0;
    x.slot = GETARG_A(R->code[pc]) + 1; y.slot = x.slot + 1;
  }
  else if (!ISWAY(GET_OPCODE(R->code[pc])) || kind(R, pc, peekway) == P_TM) return 0;
  else if (GET_OPCODE(R->code[pc]) != OP_UNM) operands(R, pc, &x, &y);
  else { x.slot = GETARG_B(R->code[pc]); y.isk = 1; }
  for (k = 0; k < 2; k++, o = &y) {
    if (o->isk || (s = srcof(R, o->slot)) >= R->nr ||
        TYPE(R->cur[s]) != TY_UNK || (R->cur[s] & (ST_VIRT | ST_FNK)) ||
        peekn(R, pc, o->slot) != TY_NUM ||  /* (those two are not in the slot) */
        (w = addmixed(R, s)) < 0 || (R->nodes[R->n].key >> 2 * w & 3)) continue;
    R->asks = 1;
    R->cur[s] = TY_FLT;
    if (!branch(R, pc, 0, &rj)) return -1;
    R->cur[s] = TY_UNK;
    if (R->mode == M_EMIT) {
      it = slotitem(R, JIT_ST_t2_num_5, s);
      if (!guarditem(R, it, pc, o->slot, 0)) return -1;
      R->items[it].target = rj;
    }
    R->cur[s] = TY_INT;
    return fall(R, pc) ? 1 : -1;
  }
  return 0;
}

/* one instruction: from the state R->cur; 0 on failure */
static int lower (TR *R, int n) {
  int pc = R->nodes[n].pc;
  Instruction i = R->code[pc];
  OpCode op = GET_OPCODE(i);
  int a = GETARG_A(i), b = getarg(i, POS_B, SIZE_B), d;
  Opnd x, y;
  const LClosure *g;
  R->n = n; R->pc = pc; R->pop = 0; R->selff = 0; R->upt = -1; R->isdiv = -1;
  R->into = -1; R->iscopy = R->asks = 0;
  R->nodes[n].nsucc = R->nodes[n].taken = 0;
  if (R->mode == M_MARK)
    for (d = 0; d < MAXFNS; d++) R->nodes[n].succ[d] = -1;  /* no edge yet */
  R->w = R->weight[pc - R->h];
  if (!R->nodes[n].steady && nodefor(R, pc, 1, R->nodes[n].key, 0) >= 0)
    R->w = (R->w + 7) / 8;  /* first iteration only */
  memcpy(R->cur, IN(R, n), (size_t)R->ns * sizeof(State));
  memcpy(R->facts, R->nodes[n].facts, (size_t)R->ns * sizeof(Facts));
  for (d = 0; R->sums && d < R->nr; d++)  /* (a sum knows it when the slot forgot) */
    if ((R->cur[d] & ST_SUM) && TYPE(R->cur[SRC(R->cur[d])]) == TY_UNK)
      R->cur[SRC(R->cur[d])] = TY_INT;
  if (R->mode == M_EMIT) {
    int s;
    for (s = 0; s < R->ns; s++)
      if (R->cur[s] & ST_REG)
        R->creg[s] = R->wcol[webfind(R, WIN(R, n, s))];
  }
  if (R->cend && (op == OP_SETTABLE || op == OP_SETI || op == OP_SETLIST) &&
      !luaJ_mutated("t2.carry.set"))
    R->cur[CARRY(R)] = R->cur[CARRY(R) + 1] = 0;
  R->vpc = pc;
  if (R->loop[pc] >= 0 && !endsums(R, pc)) return 0;
  if ((g = known2(R, pc)) != NULL) {
    if (!setclosure(R, a, g)) return 0;
    R->selff = R->facts[a];
    return fall(R, pc + 2);
  }
  if ((d = keptslot(R, pc)) >= 0) {
    if (R->cur[d]) {
      R->iscopy = 1;
      return copyslot(R, a, d) && fall(R, pc + 1 + ISSUM(&R->kept[d - KEPT(R)]));
    }
    if (!R->cur[ROOM(R)] && !room(R, 0)) return 0;
    R->into = d;
  }
  else if (R->nkept && op >= OP_SETTABUP && op <= OP_SETFIELD &&
           (R->into = stkept(R, pc)) < -1) return 0;
  if ((d = onlyway(R, pc)) != 0) {
    R->nodes[n].taken = (op == OP_TESTSET && GETARG_k(i));
    if (R->nodes[n].taken && !copyslot(R, a, b)) return 0;
    return d > pc ? fall(R, d) : jumpback(R, d);
  }
  if (R->anyvirt) {
    d = lowvirt(R, pc);
    if (d >= 0) return d;
    d = kind(R, pc, peekn);
    if (R->nv > 0 && !(op == OP_MOVE || R->inl[pc] || d == P_RET || d == P_SETMT ||
                       d == P_TYPE || d == P_VARG) && !realargs(R, pc)) return 0;
  }
  d = kind(R, pc, peekn);
  if (d == P_TM || d == P_MIXMM) {
    int asked = askway(R, pc);
    if (asked) return asked > 0;
  }
  if ((op == OP_SETTABLE || op == OP_SETI) && d != P_SET && !nokept(R)) return 0;
  if (d == P_TM && op == OP_EQK && !R->pred[pc] && ttisshrstring(&KT(R, pc)[b]) &&
      isshr(R, pc, a)) return loweqs(R, pc, &KT(R, pc)[b]);
  switch (d) {
    case P_BRIDGE: return bridge(R, pc);
    case P_TYPE: return lowtype(R, pc);
    case P_COLD: return leave(R, pc);
    case P_ARITH: {
      Opnd *m, *o;
      int s;
      operands(R, pc, &x, &y);
      s = divisor(R, pc, &x, &y);
      if (op == OP_ADD || op == OP_SUB)
        R->isdiv = indexsum(R, pc, b, GETARG_C(i), op == OP_SUB);
      if (R->into >= 0) a = R->into;
      if (s) {
        if (AOUT(R, pc)[a] & W_DIV) R->isdiv = numfact(R, &x);
        return setnum(R, a, &x) && copyinto(R, pc) && fall(R, pc + 2);
      }
      if (R->open[pc] && R->plan[pc + 2] == P_MATH &&
          (x.isk ? x.ty : peekn(R, pc, x.slot)) == TY_INT &&
          (y.isk ? y.ty : peekn(R, pc, y.slot)) == TY_INT)
        return lowdivfl(R, pc, &x, &y);
      s = x.isk ? a : srcof(R, x.slot);
      if (op == OP_ADDI && peekn(R, pc, x.slot) == TY_INT && s != a && s < R->nr &&
          ((AOUT(R, pc)[a] & (W_NUM | W_ARI)) == W_NUM ||
           (R->same[pc] == 3 && fixed(R, R->loop[pc], x.slot))) && y.i != 0)
        return addkey(R, pc, a, b);
      m = isnum(R, pc, &x, &y) ? &x : &y;
      o = (m == &x) ? &y : &x;
      if (isnum(R, pc, m, o)) {
        /* INT or FLT with a float: converted when loaded, float result */
        if (!o->isk && !opreg(R, o, o->slot, a)) return 0;
        if ((s = memof(R, m->slot)) < 0) return 0;
        if (R->mode == M_EMIT &&
            !guarditem(R, slotitem(R, JIT_ST_t2_ldn_7, s), pc, m->slot, 0))
          return 0;
        m->mem = 0; m->ty = TY_FLT; m->reg = 7;
      }
      else if ((!x.isk && !opreg(R, &x, x.slot, a)) ||
               (!y.isk && !opreg(R, &y, y.slot, a))) return 0;
      return (op == OP_POW || op == OP_POWK ||
              ((ISMOD(op) || ISFLOORF(op)) &&
               (x.ty == TY_FLT || y.ty == TY_FLT)))
             ? lowpow(R, pc, a, &x, &y) : arith(R, pc, op, a, &x, &y);
    }
    case P_UNM: {
      if (!opreg(R, &x, b, a) || !def(R, a, x.ty, &d)) return 0;
      if (R->mode == M_EMIT &&
          (!nload(R, x.ty, d, &x) ||
           newitem(R, stidx(x.ty == TY_INT ? "t2_ineg_%d" : "t2_fneg_%d", d)) < 0 ||
           !stdef(R, a, x.ty, d))) return 0;
      return fall(R, pc + 1);
    }
    case P_CMP: {
      int J = tgt(R, pc, JIT_HOLE_TARGET), k = GETARG_k(i);
      int ge = (op == OP_GTI || op == OP_GEI);
      const char *cd = (op == OP_LT || op == OP_LTI || op == OP_GTI) ? "lt" :
                       (op == OP_LE || op == OP_LEI || op == OP_GEI) ? "le" : "eq";
      operands(R, pc, &x, &y);
      if (!cmpopnds(R, pc, &x, &y)) return 0;
      return cmpjump(R, pc, cd, ge ? &y : &x, ge ? &x : &y, k, J, -1) &&
             fall(R, pc + 2);
    }
    case P_MOVE: return lowmove(R, pc, a, b);
    case P_VARG: return lowvarg(R, pc);
    case P_LOADN: {
      if (op == OP_LOADK) opk(&x, &KT(R, pc)[GETARG_Bx(i)]);
      else { opimm(&x, GETARG_sBx(i)); if (op == OP_LOADF) x.ty = TY_FLT; }
      if (!(AOUT(R, pc)[a] & W_NUM))  /* (a step: 'shortloop' looks at it) */
        return GET_OPCODE(R->code[pc + 1]) == OP_FORPREP ? memop(R, pc) :
               defconst(R, pc, NULL, &x);
      if (AOUT(R, pc)[a] & W_DIV) R->isdiv = numfact(R, &x);
      return setnum(R, a, &x) && fall(R, pc + 1);
    }
    case P_JMP: {
      int t = tgt(R, pc, JIT_HOLE_TARGET);
      return t > pc ? fall(R, t) : jumpback(R, t);
    }
    case P_GET: return lowget(R, pc);
    case P_SET: return lowset(R, pc);
    case P_GETKEY: return (d = lowgetis(R, pc)) >= 0 ? d : lowgetkey(R, pc);
    case P_GETFIELD: return lowgetfield(R, pc);
    case P_SETFIELD:
      if (op == OP_SETTABUP && R->ctxof[pc] && (R->upt = uptslot(R, pc)) < 0)
        return R->upt == -1 && bridge(R, pc);
      return lowsetfield(R, pc);
    case P_GETUPV: return isself(R, pc, R->cur, R->facts) ? lowgetupval(R, pc)
                                                          : lowgetupval_c(R, pc);
    case P_TFORLOOP: return lowtforloop(R, pc);
    case P_INLINE: return op == OP_CALL || op == OP_TAILCALL ||
                          op == OP_TFORCALL ? lowinline(R, pc) :
                          op == OP_SELF ? lowself(R, pc) :
                          ISINDEX(R->code[pc]) ? lowmm(R, pc) : lowoper(R, pc);
    case P_SETMT: return lowsetmt(R, pc);
    case P_NEW: return bridge(R, pc);  /* (it is a table by now) */
    case P_RET: return lowret(R, pc);
    case P_SETUPV: return R->ctxof[pc] ? lowsetupval_c(R, pc)
                                      : lowsetupval(R, pc);
    case P_FORLOOP: return lowforloop(R, pc);
    case P_FORPREP: return lowforprep(R, pc);
    case P_MATH: return lowmath(R, pc);
    case P_MIXMM: return lowmixmm(R, pc);
    case P_ASSERT: return lowassert(R, pc);
    case P_IPAIRS: return lowipairs(R, pc);
    case P_PAIRS: return lowpairs(R, pc);
    case P_IPCALL: return lowipcall(R, pc);
    case P_CLOSE: return lowclose(R, pc);
    case P_GETGLOB: return lowgetglob(R, pc);
    case P_NEWT: return lownewt(R, pc);
    default:
      if (op == OP_GETTABLE && (d = lowgetis(R, pc)) >= 0) return d;
      if (op == OP_LOADK) return defconst(R, pc, &KT(R, pc)[GETARG_Bx(i)], NULL);
      return op == OP_SELF ? lowself(R, pc) :
             op == OP_LEN ? lowlen(R, pc) : memop(R, pc);
  }
}

/*
** {======================================================
** Passes
** =======================================================
*/

/* a loop whose start changed is done again before what comes after it */
static int analyze (TR *R) {
  int n, e, to = 0, end = INT_MAX, changed, steps = 0;
  R->mode = M_ANALYZE;
  do {
    changed = 0;
    for (n = 0; n < R->nnodes || end < INT_MAX; n++) {
      if (n >= R->nnodes) { n = to; end = INT_MAX; }
      if (R->nodes[n].dirty != 2 || R->nodes[n].pc > end) continue;
      R->nodes[n].dirty = 1; R->back = n + 1;
      if (!lower(R, n)) return 0;
      changed = 1;
      if (R->more) return 1;
      if (++steps > 40 * R->maxnodes) return fail(R, "no fixpoint");
      if (R->back > n || (e = R->lback[R->nodes[R->back].pc]) == 0 || e > end) continue;
      if (e < end || R->back < to) to = R->back;
      end = e;
    }
  } while (changed);
  return 1;
}

static int mark (TR *R) {
  int n, k, changed;
  size_t cells = 2 * (size_t)R->nnodes * (size_t)R->ns;
  R->mode = M_MARK;
  for (n = 0; n < R->nnodes; n++) {
    R->nodes[n].reach = 0;
    memset(OUT(R, n), 0, (size_t)R->ns * sizeof(State));
  }
  if (cells > R->ncells) {
    R->web = (int *)tmemraw(R, cells * sizeof(int));
    R->wwt = (unsigned *)tmemraw(R, cells * sizeof(unsigned));
    R->wcol = (signed char *)tmem(R, cells);
    if (!R->web || !R->wwt || !R->wcol) return 0;
    R->ncells = cells;
  }
  memset(R->wwt, 0, cells * sizeof(unsigned));
  for (k = 0; k < (int)cells; k++) R->web[k] = k;
  R->nodes[0].reach = R->nodes[R->xn].reach = 1;
  do {
    changed = 0;
    for (n = 0; n < R->nnodes; n++) {
      if (R->nodes[n].reach != 1) continue;
      R->nodes[n].reach = 2;
      if (!lower(R, n)) return 0;
      changed = 1;
    }
  } while (changed);
  return 1;
}

typedef struct Web { int root, isf; uint64_t wt; } Web;
static int cmpweb (const void *a, const void *b) {
  const Web *x = (const Web *)a, *y = (const Web *)b;
  if (x->wt != y->wt) return x->wt > y->wt ? -1 : 1;
  return x->root - y->root;
}

/* a node that a web is in, and the web's next one (+ 1) */
typedef struct Place { int next, node; } Place;

/* registers by decreasing weight; a web that finds none lives in memory */
static int color (TR *R) {
  int x, nw = 0, np = 0, n, s, i;
  size_t cells = 2 * (size_t)R->nnodes * (size_t)R->ns;
  int *busy;  /* (integer bits 0.., float 16..) */
  int *first;  /* per web, its first place (+ 1) */
  Place *at;
  Web *w;
  R->fscr = R->needf ? NFREG - 1 : -1;
  R->usesci = R->lost = 0;
  first = (int *)tmem(R, cells * sizeof(int));
  at = (Place *)tmemraw(R, cells * sizeof(Place));
  R->busy = busy = (int *)tmem(R, (size_t)R->nnodes * sizeof(int));
  w = (Web *)tmemraw(R, cells * sizeof(Web));
  if (!first || !at || !busy || !w) return 0;
  for (n = 0; n < R->nnodes; n++) {
    const State *in = IN(R, n), *out = OUT(R, n);
    for (s = R->nodes[n].reach ? 0 : R->ns; s < R->ns; s++)
      for (i = (in[s] | out[s]) & ST_REG ? 0 : 2; i < 2; i++) {
        int r, v = (i ? out : in)[s];
        if (!(v & ST_REG)) continue;
        x = WIN(R, n, s) + i;
        R->web[x] = r = webfind(R, x);
        if (first[r] == 0) {
          w[nw].root = r; w[nw].wt = R->wwt[r];
          w[nw++].isf = (TYPE(v) == TY_FLT);
        }
        else if (at[first[r] - 1].node == n) continue;
        at[np].next = first[r]; at[np].node = n; first[r] = ++np;
      }
  }
  for (i = 0; i < nw; i++) {  /* floats that live in few places come first: they
                    take little from the others (integers only lose by this) */
    if (!w[i].isf) continue;
    for (n = 0, x = first[w[i].root]; x > 0 && n < 8; x = at[x - 1].next) n++;
    w[i].wt = w[i].wt * 8 / (unsigned)n;
  }
  qsort(w, (size_t)nw, sizeof(Web), cmpweb);
  memset(R->wcol, -1, cells);
  for (i = 0; i < nw; i++) {
    int used = 0, c, isf = w[i].isf;
    /* (t2.scr.value: the scratch register too, for values that must last) */
    int nr = maxregs(isf ? NFREG - (R->fscr >= 0) : NIREG +
                     luaJ_mutated("t2.scr.value"));
    for (x = first[w[i].root]; x > 0; x = at[x - 1].next)
      used |= busy[at[x - 1].node];
    if (isf) used >>= 16;
    for (c = 0; c < nr && (used & (1 << c)); c++) ;
    if (c == nr) { R->lost = 1; continue; }  /* spilled */
    if (!isf && c == 5 && !luaJ_mutated("t2.ci.used")) R->usesci = 1;
    R->wcol[w[i].root] = (signed char)(isf ? c : c == NIREG ? ISCR : c + (c >= ISCR));
    for (x = first[w[i].root]; x > 0; x = at[x - 1].next)
      busy[at[x - 1].node] |= 1 << (c + (isf ? 16 : 0));
  }
  return 1;
}

/* does 'color' leave the value in slot 's' at node 'n' without a register? */
static int lostreg (TR *R, int n, int s) {
  return (IN(R, n)[s] & ST_REG) && R->wcol[webfind(R, WIN(R, n, s))] < 0;
}

/* has a value that the loop keeps and stores no register, or what is stored to
   its place none?  (Then it costs a second store, or is loaded, in every
   turn.) */
static int nostreg (TR *R) {
  int n, k;
  for (n = 0; R->nkept && n < R->nnodes; n++) {
    int pc = R->nodes[n].pc, s = 0, v;
    OpCode op = GET_OPCODE(R->code[pc]);
    Kept w;
    int set = op >= OP_SETTABUP && op <= OP_SETFIELD && !GETARG_k(R->code[pc]);
    if (set) s = GETARG_C(R->code[pc]);
    v = IN(R, n)[s];
    if (set && (set = lostreg(R, n, (v & PENDING) ? SRC(v) : s)) != 0) {
      memcpy(R->cur, IN(R, n), (size_t)R->ns * sizeof(State));
      w = place(R, R->loop[pc], pc);
    }
    for (k = 0; k < R->nkept; k++) {
      const Kept *u = &R->kept[k];
      if (u->st && (lostreg(R, n, KEPT(R) + k) ||
                    (set && IN(R, n)[KEPT(R) + k] && u->h == w.h && u->b == w.b &&
                     u->c == w.c && u->op == w.op && u->key == w.key))) return 1;
    }
  }
  return 0;
}

/* the in-states before 'spill': kept in, or taken from, 'save' */
static void savein (TR *R, State *save, int back) {
  size_t sz = (size_t)R->ns * sizeof(State);
  int n;
  for (n = 0; n < R->nnodes; n++, save += R->ns)
    if (back) memcpy(IN(R, n), save, sz);
    else memcpy(save, IN(R, n), sz);
}

/* states of the webs without a register: typed, in their slots */
static void spill (TR *R) {
  int n, s;
  for (n = R->lost ? 0 : R->nnodes; n < R->nnodes; n++)  /* (the roots are
                                                        those 'color' left) */
    for (s = 0; s < R->ns; s++)
      if ((IN(R, n)[s] & ST_REG) && R->wcol[R->web[WIN(R, n, s)]] < 0)
        IN(R, n)[s] = (State)noreg(R, s, IN(R, n)[s]);
}

static void useSnap (TR *R, const Snap *s) {
  memcpy(R->cur, s->st, (size_t)R->ns * sizeof(State));
  memcpy(R->creg, s->reg, (size_t)R->ns);
}

static int emitexit (TR *R, Exit *x) {
  int s, cx = R->ctxof[x->tpc];
  Ctx *c = &R->ctx[cx];
  Item *t;
  int va = PREVA(R, x->tpc) && !luaJ_mutated("t2.varg.exit") ? c->va : 0;
  x->item = R->nitems;
  R->pop = 0; R->pc = x->tpc;
  useSnap(R, &x->s);
  R->inexit = 1; R->made = 0;
  vdrop(R, x->tpc);
  for (s = 0; s < R->ns; s++) {
    if (x->kind >= EX_SLOW ? luaJ_mutated("t2.slow.flush")
                           : luaJ_mutated("t2.exit.flush")) break;
    if ((R->cur[s] & ST_DIRTY) && !ISKEPT(R, s) && !flush1(R, s)) return 0;
  }
  for (s = 0; s <= x->any && x->back > 0 && !R->made; s++) {
    Instruction i = R->code[x->tpc];
    int isk = GET_OPCODE(i) == OP_SETI, k = GETARG_B(i);
    if (!(t = put(R, s ? JIT_ST_tm_grow_v : isk ? JIT_ST_tm_grow_k : JIT_ST_tm_grow_m,
                  GETARG_A(i)))) return 0;
    t->a = isk ? (uint32_t)k : SLOTS(k);
    t->rb = SLOTS(GETARG_C(i));
    if (GETARG_k(i)) t->pc0 = ADDR(&KT(R, x->tpc)[GETARG_C(i)]);
    t->target = ref(K_ITEM, x->back);
  }
  if (R->usesci && newitem(R, JIT_ST_tr_ci) < 0) return 0;
  if (x->kind == EX_GUARD || x->kind == EX_LOAD) {
    Ctx *gc = CT(R, x->gpc);
    int in = R->inl[x->gpc], op = GET_OPCODE(R->code[x->gpc]);
    TRGuard *g = (TRGuard *)calloc(1, sizeof(TRGuard));
    if (g == NULL) return fail(R, "out of memory");
    g->r = R->r; g->v = R->v; g->next = R->v->guards; R->v->guards = g;
    g->p = gc->p; g->pc = x->gpc - gc->start; g->slot = x->slot - gc->off;
    if (x->kind == EX_GUARD && x->fb == 0 && x->tpc == x->gpc)
      g->slot = opndslot(R->code[x->gpc], g->slot);
    g->ty = (x->kind == EX_LOAD) ? desttype(R, x->gpc, x->slot) : 0;
    g->fb = x->fb; g->fslot = x->slot; g->nr = R->nr;
    g->off = (x->kind == EX_LOAD) ? gc->off : -1;
    g->at = (cx == 0) ? x->tpc : -1;
    if (x->fb == 0 && in &&
        (op == OP_CALL || op == OP_TAILCALL || op == OP_TFORCALL)) {
      const Ctx *f = &R->ctx[in];
      int j;
      g->fn = f->p; g->here = f->nups;
      for (j = 0; j < f->nups; j++)
        if (f->ups[j].slot != f->p->upvalues[f->ups[j].b].idx) g->here = 0;
    }
    else if (x->fb == 0 && op == OP_SELF) {
      int m;
      const LClosure *cl = methodof(R, x->gpc, &m);
      if (cl != NULL) g->fn = cl->p;
    }
    if ((x->fb < FB_RUNS || x->fb == FB_DIV) && x->kind != EX_LOAD) ;
    else if (in) g->nc = MMREGK(R->code[x->gpc]) ? 0 : R->ctx[in].mmnode;
    else if (op == OP_GETTABUP || op == OP_GETFIELD || SETSFIELD(R->code[x->gpc]))
      g->nc = bakedsite(R, x->gpc);
    if (g->nc && ISFUSED(R, x->gpc) && !luaJ_mutated("t2.lib.node2"))
      g->nc2 = bakedsite(R, x->gpc + 1);
    if (x->fb == FB_HASH) {  /* (a store) */
      int k = GETARG_B(R->code[x->gpc]);
      if (!(t = put(R, op == OP_SETI ? JIT_ST_tm_newkey_k : JIT_ST_tm_newkey_m,
                    GETARG_A(R->code[x->gpc])))) return 0;
      t->a = (uint32_t)k;
      t->rb = SLOTS(k);
      t->pc1 = ADDR(&g->skip);
      t->x0 = ref(K_ITEM, R->nitems + 1);
    }
    if (!(t = item(R, JIT_ST_tr_deopt))) return 0;
    t->pc1 = ADDR(g);
    t->target = ref(K_ITEM, R->nitems);
  }
  if (va && slotitem(R, JIT_ST_tr_settop, c->off - 1) < 0) return 0;
  if (!x->pushed && !pushframes(R, cx, va)) return 0;
  if (inpcall(R, cx)) {
    if (!(t = item(R, JIT_ST_tr_pcrest))) return 0;
    t->pc0 = ADDR(c->p->code + (x->tpc - c->start));
    return 1;
  }
  if (R->made || (x->room && !luaJ_mutated("t2.room.more"))) {
    /* a collection may be due; make room, which tier 1 may not need */
    const Instruction *u = c->p->code + (x->tpc - c->start);
    if (!(t = item(R, x->room ? JIT_ST_tr_moreroom : JIT_ST_tr_gcstep))) return 0;
    t->pc0 = ADDR(u + 1);
    t->a = (uint32_t)(luaP_isIT(*u) + (x->room && R->made ? 2 : 0));
    t->pc1 = ADDR(R->r);
    t->cs = (uint32_t)(x->room - NEEDROOM(c->off - va, 0));
    t->x0 = t->cont = ref(K_ITEM, R->nitems);
    if (x->kind != EX_INTERP) {
      t->cont = ref(K_ITEM, R->nitems + 1);
      if (!(t = item(R, JIT_ST_exit))) return 0;
      t->pc0 = ADDR(u);
    }
  }
  if (x->kind == EX_INTERP) {
    if (!(t = item(R, JIT_ST_exit))) return 0;
    t->pc0 = ADDR(c->p->code + (x->tpc - c->start));
    return 1;
  }
  if (!(t = item(R, JIT_ST_t2_jmp))) return 0;
  t->target.kind = K_ABS;
  t->pc0 = ADDR(luaJ_pcaddr(c->p, x->tpc - c->start));
  return 1;
}

/*
** An entry: an edge from memory, of which nothing is known, to node 'n'.
** Region code is reached in these ways:
** - through r->entry: at a call of the function or a back-edge (T2_ENTER),
**   also right after the compilation (luaJ_h_t2enter);
** - through a guard's link (TRGuard.to), to the second entry or, when the
**   check is at the region's head, to the first, at any time later;
** - by a return after a bridge, also in a coroutine resumed since.
** The first two come here, where tr_room looks whether the inlined Protos
** are alive: a link may outlive them.  The last does not, but a bridge makes
** the region forget ROOM and all functions, so that the next inlined call
** comes after a tr_room, which looks again; and what is running (the callee
** around a bridge inside of it) has a real frame, which keeps it alive.
*/
static int emitentry (TR *R, int n) {
  R->pc = R->nodes[n].pc; R->pop = 0;
  memset(R->cur, 0, (size_t)R->ns * sizeof(State));
  nofacts(R);
  if ((R->nctx > 1 || R->nv > 0 || R->nroom > 0) &&
      !room(R, n == 0 ? luaJ_mutated("t2.room.head")
                      : luaJ_mutated("t2.room.link"))) return 0;
  return fixup(R, n, given(R, n, R->facts, 1));
}

static int emit (TR *R) {
  int n, it, ns, nx;
  R->mode = M_EMIT;
  R->role = R->weak = R->inexit = 0;
  R->nitems = R->nexits = R->nstubs = R->npool = R->nseen = 0;
  for (n = 0; n < R->nnodes; n++) R->nodes[n].item = -1;
  if ((it = newitem(R, JIT_ST_t2_count)) < 0) return 0;
  R->items[it].pc1 = ADDR(&R->r->nentry);
  if (!emitentry(R, 0)) return 0;
  R->next = 0;
  for (;;) {  /* chains of nodes */
    if (R->next < 0) {
      int best = -1;
      for (n = 0; n < R->nnodes; n++)
        if (R->nodes[n].reach && R->nodes[n].item < 0 &&
            (best < 0 || R->nodes[n].pc < R->nodes[best].pc)) best = n;
      if (best < 0) break;
      R->next = best;
    }
    n = R->next; R->next = -1;
    R->nodes[n].item = R->nitems;
    if (!lower(R, n)) return 0;
  }
  if (R->xn > 0) {
    R->role = 1; R->xitem = R->nitems;
    if (!emitentry(R, R->xn) || !jump(R, ref(K_NODE, R->xn))) return 0;
  }
  for (ns = nx = 0;;) {  /* stubs and exits */
    if (ns < R->nstubs) {
      Stub b = R->stubs[ns];
      R->role = 1;
      R->stubs[ns++].item = R->nitems;
      useSnap(R, &b.from);
      R->pop = 0;
      if (b.pop && !popframes(R, b.pop)) return 0;
      if (b.poll && !poll(R, b.tpc)) return 0;
      if (b.node < 0) {
        if (!jump(R, newexit(R, EX_T1, b.tpc, 0, 0, 0))) return 0;
      }
      else {
        if (!fixup(R, b.node, b.need)) return 0;
        if (R->nitems == R->stubs[ns - 1].item)  /* nothing to do there */
          R->stubs[ns - 1].item = R->nodes[b.node].item;
        else if (!jump(R, ref(K_NODE, b.node))) return 0;
      }
    }
    else if (R->weak) return fail(R, "state");
    else if (nx < R->nexits) {
      Exit x = R->exits[nx];
      R->role = 2;
      if (!emitexit(R, &x)) return 0;
      R->exits[nx++].item = x.item;
    }
    else break;
  }
  return R->why == NULL;
}


static int resolveitem (TR *R, int it, Ref r) {
  switch (r.kind) {
    case K_NEXT: return it + 1;
    case K_NODE: return R->nodes[r.v].item;
    case K_STUB: return R->stubs[r.v].item;
    case K_EXIT: return r.v < 0 ? -1 : R->exits[r.v].item;
    case K_ITEM: return r.v;
    default: return -1;
  }
}

static Ref *holeref (Item *item, int h) {
  switch (h) {
    case JIT_HOLE_CONT: return &item->cont;
    case JIT_HOLE_TARGET: return &item->target;
    case JIT_HOLE_SKIP: return &item->skip;
    case JIT_HOLE_X0: return &item->x0;
    case JIT_HOLE_X1: return &item->x1;
    case JIT_HOLE_X2: return &item->x2;
    case JIT_HOLE_XT: return &item->xt;
    case JIT_HOLE_POST: return &item->post;
    default: return NULL;
  }
}

static uint64_t t1hole (TR *R, Item *it, int h) {
  Ctx *c = CT(R, it->t1pc);
  int pc = it->t1pc - c->start;
  uint64_t v = luaJ_t1hole(R->L, c->p, pc, h);
  Instruction i = R->code[it->t1pc];
  int call = GET_OPCODE(i) == OP_CALL;  /* (one that was open has other counts) */
  if (wasupv(R, it->t1pc) || R->retto[it->t1pc] >= 0 || call) {
    if (h == JIT_HOLE_RA && !call) return (uint64_t)GETARG_A(i) * sizeof(StackValue);
    if (h == JIT_HOLE_RB) return (uint64_t)GETARG_B(i) * sizeof(StackValue);
    if (h == JIT_HOLE_B && call) return (uint64_t)GETARG_B(i);
    if (h == JIT_HOLE_C && call) return (uint64_t)GETARG_C(i);
  }
  if (!it->pushed && c->off > 0) {  /* 'base' is the region's */
    int m = regargs(c->p->code[pc]);
    if ((h == JIT_HOLE_RA && (m & 1)) || (h == JIT_HOLE_RB && (m & 2)) ||
        (h == JIT_HOLE_RC && (m & 4)) ||
        (h == JIT_HOLE_FSIZE && !luaJ_mutated("t2.inl.top")))
      v += (uint64_t)c->off * sizeof(StackValue);
  }
  return v;
}

/* the checks that 'newitem' made are about the upvalue of the item after them */
static int upvchecks (TR *R) {
  int k;
  for (k = 0; R->alias && k < R->nitems - 1; k++) {
    Item *t = &R->items[k];
    if ((t->st == JIT_ST_tr_upok && t->uvb == 0) || t->st == JIT_ST_tr_upokc) {
      t->uvb = t[1].uvb; t->rb = t[1].rb; t->t1pc = t[1].t1pc; t->x0 = t[1].x0;
      if (t->x0.kind == K_NEXT) return fail(R, "no exit");
    }
  }
  return 1;
}

/* the code; its address, or NULL */
static unsigned char *finish (TR *R) {
  int it;
  size_t poolsize = ((size_t)R->npool * 8 + 15) & ~(size_t)15;
  size_t codesize = 0, total;
  unsigned char *blk, *code;
  for (it = 0; it < R->nitems; it++) {
    Item *item = &R->items[it];
    const JitStencil *st = luaJ_stencil(item->st);
    item->off = (uint32_t)codesize;
    item->size = st->size;
    if (st->tail_hole >= 0) {
      Ref *rr = holeref(item, st->tail_hole);
      if (rr != NULL && resolveitem(R, it, *rr) == it + 1)
        item->size -= JIT_ARCH_JUMPSIZE;
    }
    codesize += item->size;
  }
  for (it = 0; it < R->nitems; it++) {
    R->items[it].coff = (uint32_t)codesize;
    codesize += luaJ_stencil(R->items[it].st)->csize;
  }
  total = (poolsize + codesize + 15) & ~(size_t)15;
  blk = luaJ_codealloc(R->L, total);
  if (blk == NULL) { R->why = "no code space"; return NULL; }
  if (R->npool > 0) memcpy(blk, R->pool, (size_t)R->npool * 8);
  code = blk + poolsize;
  for (it = 0; it < R->nitems; it++) {
    Item *item = &R->items[it];
    const JitStencil *st = luaJ_stencil(item->st);
    unsigned char *P = code + item->off, *cold = code + item->coff - st->size;
    uint64_t hv = 0;
    int k, h = -1;  /* 'hv': of hole 'h' */
    memcpy(P, jit_stcode(st), item->size);
    if (st->csize) memcpy(cold + st->size, jit_stcode(st) + st->size, st->csize);
    for (k = 0; k < st->nrel; k++) {
      const JitReloc *rel = &jit_strel(st)[k];
      if (rel->offset >= item->size && rel->offset < st->size) continue;
      if (rel->target == JIT_T_HOLE && rel->id != h) {
        Ref *rr = holeref(item, h = rel->id);
        if (rr != NULL) {
          if (rr->kind == K_ABS) hv = item->pc0;
          else {
            int t = resolveitem(R, it, *rr);
            if (t < 0 || t >= R->nitems) { R->why = "unresolved"; goto bad; }
            hv = ADDR(code + R->items[t].off);
          }
        }
        else if (rel->id == JIT_HOLE_PC0 && (item->pc0 != 0 || item->baked))
          hv = item->pc0;
        else if (rel->id == JIT_HOLE_CFN && R->cst[item->srcpc] != JIT_ST_NONE)
          hv = ADDR(R->cfn[item->srcpc]);
        else if (item->st == JIT_ST_tm_CALL__lib && rel->id == JIT_HOLE_PC1)
          hv = ADDR(luaJ_libkeep(R->cfn[item->srcpc], &(int){0}));
        else if (rel->id == JIT_HOLE_KO) hv = item->ko;
        else if (rel->id == JIT_HOLE_KI) hv = (uint64_t)(int32_t)item->ko;
        else if (rel->id == JIT_HOLE_KV)
          hv = ~(uint64_t)(int32_t)item->ko * sizeof(Value);
        else if (item->baked && rel->id == JIT_HOLE_B) hv = item->bn[0].off;
        else if (item->baked && rel->id == JIT_HOLE_C) hv = item->bn[0].lsz;
        else if (item->baked == 2 && rel->id == JIT_HOLE_A) hv = item->bn[1].off;
        else if (item->baked == 2 && rel->id == JIT_HOLE_K) hv = item->bn[1].lsz;
        else if (item->baked == 2 && rel->id == JIT_HOLE_BX) hv = item->bn[2].off;
        else if (item->baked == 2 && rel->id == JIT_HOLE_AX) hv = item->bn[2].lsz;
        else if (item->baked == 2 && rel->id == JIT_HOLE_PC1) hv = item->pc1;
        else if (item->t1pc >= 0 && !(rel->id == JIT_HOLE_KC && item->kc >= 0))
          hv = t1hole(R, item, rel->id);
        else switch (rel->id) {
          case JIT_HOLE_RA: hv = item->ra; break;
          case JIT_HOLE_RB: hv = item->rb; break;
          case JIT_HOLE_A: case JIT_HOLE_B: hv = item->a; break;
          case JIT_HOLE_SC: hv = (uint64_t)(int64_t)(int32_t)item->a; break;
          case JIT_HOLE_UVB: hv = item->uvb; break;
          case JIT_HOLE_FSIZE: hv = (uint64_t)R->nr * sizeof(StackValue); break;
          case JIT_HOLE_CALLST: hv = item->cs; break;
          case JIT_HOLE_PC0: hv = item->pc0; break;
          case JIT_HOLE_PC1: hv = item->pc1; break;
          case JIT_HOLE_MUT: hv = luaJ_muthole; break;
          case JIT_HOLE_KC:
            if (item->kc < 0) { R->why = "no constant"; goto bad; }
            hv = (uint64_t)(uintptr_t)(blk + (size_t)item->kc * 8);
            break;
          default: R->why = "unknown hole"; goto bad;
        }
      }
      if (!luaJ_patchreloc(R->L, st, P, cold, rel, hv)) { R->why = "patch"; goto bad; }
    }
  }
  if (total > poolsize + codesize)
    memset(code + codesize, JIT_ARCH_PAD, total - poolsize - codesize);
  if (!luaJ_codeseal(R->L, blk, total)) { R->why = "seal"; return NULL; }
  R->v->code = blk; R->v->size = total;
  luaJ_dumpregion(R->L, blk, total, R->p, R->h);
  return code;
 bad:
  luaJ_codeseal(R->L, blk, total);
  luaJ_codefree(G(R->L)->jit, blk, total);
  return NULL;
}


/* the code of context 'c': first and last instruction (two JMPs follow) */
static int codeof (const TR *R, int c, int *hi) {
  const Ctx *x = &R->ctx[c];
  *hi = c == 0 ? R->e : !x->dup ? x->start + x->n - 1 :
                       x->start + x->at - R->ctx[x->dup - 1].start;
  return c == 0 ? R->h : x->dup ? *hi : x->start;
}

static void weights (TR *R) {
  int pc, q, c;
  for (c = 0; c < R->nctx; c++) {
    int hi, lo = codeof(R, c, &hi);
    for (pc = lo; pc <= hi; pc++)
      R->weight[pc - R->h] = c ? R->weight[R->ctx[c].at - R->h] : 1;
    for (pc = lo; pc <= hi; pc++) {
      int t, k[MAXFNS], j, n = R->retto[pc] >= 0 || R->inl[pc] ? 0 : succs(R, pc, k);
      if (c == 0 && pc == hi) break;
      for (j = 0; j < n; j++) {
        t = k[j];
        if (t > pc || t < lo + (c == 0 && !R->r->fun)) continue;
        for (q = t; q <= pc; q++)
          if (R->weight[q - R->h] < 32768) R->weight[q - R->h] *= 8;
      }
    }
  }
}

static int isbridge (TR *R, int pc) {
  OpCode op = GET_OPCODE(R->code[pc]);
  return R->plan[pc] == P_BRIDGE &&  /* (MMBIN: its operation jumps over it) */
         op != OP_MMBIN && op != OP_MMBINI && op != OP_MMBINK;
}

static int inlloops (TR *R, int pc) {
  int x;
  for (x = R->inl[pc]; x; x = R->ctx[x].alt) if (R->ctx[x].loops) return 1;
  return 0;
}

/* the innermost loops ('loop'); an inlined callee without loops belongs to
   the one of its call */
static void loops (TR *R) {
  int c, pc, q, j;
  unsigned char *in = (unsigned char *)tmem(R, (size_t)R->maxvn);
  if (in == NULL) return;
  memset(R->loop, -1, (size_t)R->maxvn * sizeof(int));
  for (c = R->nctx - 1; c >= 0; c--) {  /* (callees first) */
    int hi, lo = codeof(R, c, &hi);
    for (pc = lo; pc <= hi; pc++) {
      int k[MAXFNS], n = R->retto[pc] >= 0 || R->inl[pc] ? 0 : succs(R, pc, k);
      for (j = 0; j < n; j++) {
        int t = k[j], inner = 0;
        if (t > pc || t < lo) continue;
        in[pc] = 1; R->lback[t] = pc;
        for (q = pc; q >= t; q--) {
          int l[2], m = 1;
          if (q < pc) {  /* is there a way from here to 'pc'?  (Else the loop
                            is left: what is there does not count) */
            l[0] = q + 1;
            if (!R->inl[q]) m = succs(R, q, l);
            else if (ISCMP(R->code[q]))
              { l[0] = cmpto(R, q, 0); l[1] = cmpto(R, q, 1); m = 2; }
            else if (GET_OPCODE(R->code[q]) == OP_TAILCALL) m = 0;
            else l[0] += R->ctx[R->inl[q]].skip;  /* (over the MMBIN) */
            for (in[q] = 0; m > 0; m--)
              in[q] |= l[m - 1] > q && l[m - 1] <= pc && in[l[m - 1]];
          }
          if (in[q]) inner |= isbridge(R, q) || R->plan[q] == P_NEWT ||
                   (R->loop[q] >= 0 && R->loop[q] != t) || inlloops(R, q);
        }
        for (q = t; q <= pc && !inner; q++)
          if (in[q]) R->loop[q] = t;
        R->lhead[t] = R->ipair[pc] ? pc : t;
        memset(&R->lw[t * 4], 0, 4 * sizeof(uint64_t));
        R->ctx[c].loops = 1;
      }
    }
    for (pc = lo; pc <= hi; pc++)  /* (a new table costs more than what a
                                       first iteration saves) */
      R->ctx[c].loops |= R->plan[pc] == P_NEWT ||
                         inlloops(R, pc);
  }
  for (c = 1; c < R->nctx; c++)
    for (q = codeof(R, c, &j); q <= j + 2; q++)
      if (!R->ctx[c].loops) R->loop[q] = R->loop[R->ctx[c].callpc];
  /* 'lend': the FORLOOP that is the only way out (a loop that is left early
     may be too short to pay for a check of all its items) */
  memset(R->lend, 0, (size_t)R->maxvn * sizeof(int));
  for (pc = R->h; pc < R->vn; pc = NEXT(R, pc))
    if (inr(R, pc) && R->loop[pc] >= 0 && !R->inl[pc] && R->retto[pc] < 0 &&
        GET_OPCODE(R->code[pc]) == OP_FORLOOP) R->lend[R->loop[pc]] = pc;
  for (pc = R->h; pc < R->vn; pc = NEXT(R, pc)) {
    int h = R->loop[pc], k[MAXFNS];
    if (!inr(R, pc) || h < 0 || pc == R->lend[h]) continue;
    for (j = succs(R, pc, k) - 1; j >= 0; j--)
      if (!inr(R, k[j]) || R->loop[k[j]] != h) R->lend[h] = 0;
  }
}

/*
** {======================================================
** Inlining: the callee's bytecode, renumbered into the frame of the
** region, is appended to 'code'; its returns become moves that continue
** after the call
** =======================================================
*/

static Instruction renumber (Instruction i, int off) {
  int m = regargs(i);
  if (m & 1) SETARG_A(i, GETARG_A(i) + off);
  if (m & 2) setarg(i, getarg(i, POS_B, SIZE_B) + off, POS_B, SIZE_B);
  if (m & 4) setarg(i, getarg(i, POS_C, SIZE_C) + off, POS_C, SIZE_C);
  return i;
}

static void inlineat (TR *R, int pc, int depth);

/* the call at 'pc', of a P_TYPE: does the test succeed as x is now?  -1: not
   known */
static int typetest (TR *R, int pc) {
  int ty, k = typesite(R, pc) - 1;
  const TValue *v = specval(R, pc, GETARG_A(R->code[pc]) + 1, 0, &ty);
  if (v == NULL && (ty == TY_UNK || ty == TY_ANY)) return -1;
  if (ty == TY_NUM && k >= ISMTYPE) return -1;
  return k == (k >= ISMTYPE ? ISMTYPE : 0) +
              (ty == TY_UNK ? (k >= ISMTYPE ? ttypetag(v) : ttype(v)) :
               ty == TY_FLT && k >= ISMTYPE ? LUA_VNUMFLT : LUA_VNUMINT);
}

/*
** Does the '__index' function 'x' give the same value for the same object as
** long as facts last (see 'Facts'), if its upvalues do not change?  It only
** reads upvalues, and tables by string keys.  Numbers stored in a field since
** may replace numbers only: they are no key here and all are true.  And it
** writes one register only, that of the value.
*/
static int puremm (TR *R, int x) {
  Ctx *X = &R->ctx[x];
  int k;
  for (k = 0; k < X->n; k++) {
    int vp = X->start + k;
    Instruction i = R->code[vp];
    OpCode op = GET_OPCODE(i);
    if (R->cold[vp] || R->retto[vp] >= 0) continue;
    if (R->inl[vp] || !(op == OP_MOVE || op == OP_LOADNIL || op == OP_JMP ||
          op == OP_GETUPVAL || op == OP_GETFIELD || op == OP_TEST ||
          (op == OP_GETTABLE && GETARG_C(i) == X->off + 1)) ||
        (testAMode(op) && GETARG_A(i) != GETARG_B(R->code[X->ret]))) return 0;
  }
  return GETARG_B(R->code[X->ret]) >= X->off + 2;
}

/* upvalues of the closure of context 'x' that are slots of the frame of the
   region's function, below 'lim': what uses them uses these slots instead.
   'lowinline' checks that they still are there.  0: it is not to be inlined */
static int upslots (TR *R, int x, int lim) {
  Ctx *X = &R->ctx[x];
  int k, j;
  for (k = 0; k < X->n; k++) {
    Instruction i = X->p->code[k], *to = &R->code[X->start + k];
    OpCode op = GET_OPCODE(i);
    int set = (op == OP_SETTABUP), b, s;
    const TValue *v;
    if (op != OP_GETUPVAL && op != OP_SETUPVAL && op != OP_GETTABUP && !set)
      continue;
    b = set ? GETARG_A(i) : GETARG_B(i);
    if (X->cl == NULL) {  /* made by the region's function */
      if (!X->p->upvalues[b].instack) continue;
      s = X->p->upvalues[b].idx;
    }
    else {
      if (X->cl->upvals[b] == NULL) return 0;
      v = X->cl->upvals[b]->v.p;
      if (v < s2v(R->base) || v >= s2v(R->L->stack_last.p + EXTRA_STACK)) continue;
      s = (int)((const StackValue *)v - R->base);
    }
    for (j = 0; j < X->nups && X->ups[j].b != b; ) j++;
    if (s >= lim || j == MAXUPS) return 0;
    X->ups[j].b = (short)b; X->ups[j].slot = (short)s;
    if (j == X->nups) X->nups++;
    if (op == OP_GETUPVAL)
      *to = CREATE_ABCk(OP_MOVE, GETARG_A(*to), s, 0, 0);
    else if (op == OP_SETUPVAL)
      *to = CREATE_ABCk(OP_MOVE, s, GETARG_A(*to), 0, 0);
    else if (op == OP_GETTABUP) {
      SETARG_B(*to, s); SET_OPCODE(*to, OP_GETFIELD);
    }
    else { SETARG_A(*to, s); SET_OPCODE(*to, OP_SETFIELD); }
  }
  return 1;
}

/* is 'pc' (or the call that led to it) in a 'for' loop of the running function,
   or the region a loop?  Elsewhere functions called by inlined ones have to be
   small: compiling larger ones costs more than their calls */
static int infor (TR *R, int pc) {
  int q;
  while (R->ctxof[pc] > 0) pc = CT(R, pc)->callpc;
  for (q = pc + 1; R->r->fun && q <= R->e; q++) {
    OpCode op = GET_OPCODE(R->code[q]);
    if ((op == OP_FORLOOP || op == OP_TFORLOOP) &&
        tgt(R, q, JIT_HOLE_TARGET) <= pc) return 1;
  }
  return !R->r->fun;
}

/* may the inlined beginning of a function ('part') do this, although the call
   may still be made after it?  It writes slots above the parameters only */
static int pureop (Instruction i, int lim) {
  OpCode op = GET_OPCODE(i);
  if (luaJ_mutated("t2.part.effect") && op >= OP_SETTABUP && op <= OP_SETFIELD)
    return 1;
  if (testAMode(op) && GETARG_A(i) < lim && !luaJ_mutated("t2.part.param")) return 0;
  return op <= OP_GETUPVAL || (op >= OP_GETTABUP && op <= OP_GETFIELD) ||
         (op >= OP_ADDI && op <= OP_SHR) || op == OP_UNM || op == OP_BNOT ||
         op == OP_NOT || op == OP_LEN || op == OP_JMP ||
         (op >= OP_EQ && op <= OP_TEST);
}

/* nothing is inlined at 'pc' after all: back to what was there before */
typedef struct Undo { int vn, nctx, nr, nv; } Undo;
static int uninline (TR *R, int pc, const Undo *u) {
  R->inl[pc] = 0;
  R->nctx = u->nctx; R->vn = u->vn; R->nr = u->nr;
  vundo(R, u->nv, u->vn);
  return 0;
}

/* An inlined function returns 'val' (nil: false) to the instruction at 'call'.
   Where that would go, or a TEST after it with the value in the caller's slot;
   0: not known, or a loop's end (it polls) */
static int knowntest (TR *R, int call, int val) {
  Instruction i = R->code[call], t = R->code[call + 1];
  int k = call + 1;
  if (ISCMP(i)) k = cmpto(R, call, val != luaJ_mutated("t2.op.cmpto"));
  else if (GET_OPCODE(i) != OP_CALL || R->open[call] || GETARG_C(i) != 2 ||
           GET_OPCODE(t) != OP_TEST || GETARG_A(t) != GETARG_A(i) || R->inl[k] ||
           R->retto[k] >= 0 || R->cold[k] || R->pred[k]) return 0;
  else if (GETARG_k(t) != (val || luaJ_mutated("t2.ret.known"))) k += 2;
  else k = tgt(R, k, JIT_HOLE_TARGET);
  return k > call + !ISCMP(i) ? k : 0;
}

/* where a TEST after the inlined 'pcall' at 'call' goes, whose first result is
   true where the function returns; or 0 */
static int oktest (TR *R, int call) {
  int k = call + 1;
  Instruction t = R->code[k];
  if (GET_OPCODE(t) != OP_TEST || GETARG_A(t) != GETARG_A(R->code[call]) - 1 ||
      R->inl[k] || R->retto[k] >= 0 || R->cold[k] || R->pred[k]) return 0;
  k = GETARG_k(t) ? tgt(R, k, JIT_HOLE_TARGET) : k + 2;
  return k > call ? k : 0;
}

/* the code from 'from' to 'to', before anything is inlined in it.  'part': of
   an inlined beginning, without tables and loops */
static void prepare (TR *R, int from, int to, int part) {
  int pc;
  for (pc = from; pc < to; pc++) {
    if (GET_OPCODE(R->code[pc]) == OP_NEWTABLE && !part) newsite(R, pc);
    fusesel(R, pc); closeopen(R, pc); fuselib(R, pc);
    if (pc > from + 1) { fusediv(R, pc); fuseassert(R, pc); }
  }
  for (pc = from; pc < to && !part; pc++)
    if (GET_OPCODE(R->code[pc]) == OP_TFORCALL && !R->cold[pc])
      R->ipair[pc] = (unsigned char)isipairs(R, pc);
}

/* the returns of the inlined function 'x' from 'from' to 'to' go to what follows
   its call, with the results it wants */
static void returns (TR *R, int x, int from, int to) {
  const Ctx *X = &R->ctx[x];
  int call = X->callpc, vp, d;
  Instruction i = R->code[call];
  int iter = ISITER(i), mm = (GET_OPCODE(i) != OP_CALL), a = GETARG_A(i) + 3 * iter;
  int c = iter ? GETARG_C(i) + 1 : mm ? 2 - (ISINDEX(i) && ISMMSET(i)) : GETARG_C(i);
  for (vp = from; vp < to; vp++) {
    int nr;
    Instruction o = R->code[vp];
    OpCode op = GET_OPCODE(o);
    if (ISBOOL(op) && !R->cold[vp]) {
      Instruction ret = R->code[vp + 1 + (op == OP_LFALSESKIP)];
      if ((GET_OPCODE(ret) == OP_RETURN1 ||
           (GET_OPCODE(ret) == OP_RETURN && GETARG_B(ret) == 2)) &&
          GETARG_A(ret) == GETARG_A(o) &&
          (d = knowntest(R, call, op == OP_LOADTRUE)) != 0) {
        R->retto[vp] = d;
        if (ISCMP(i)) R->code[vp] = CREATE_sJ(OP_JMP, OFFSET_sJ, 0);
        else SETARG_A(R->code[vp], a);
      }
    }
    if (ISCMP(i)) continue;  /* (it must return true or false) */
    if (op == OP_RETURN0) nr = 0;
    else if (op == OP_RETURN1) nr = 1;
    else if (op == OP_RETURN && (GETARG_C(o) == 0 || X->va) &&  /* ('k': nothing to close) */
             GETARG_B(o) != 0) nr = GETARG_B(o) - 1;
    else continue;
    R->retto[vp] = call + 1 + (X->skip || (iter && nr == 0));  /* (the loop's end) */
    if (c == 1) R->code[vp] = CREATE_sJ(OP_JMP, OFFSET_sJ, 0);
    else if (nr == 0 || (R->open[call] && nr > 1)) {
      R->code[vp] = CREATE_ABCk(OP_LOADNIL, a, 0, 0, 0);
      if (!R->cold[vp] && (d = knowntest(R, call, 0)) != 0) R->retto[vp] = d;
    }
    else R->code[vp] = CREATE_ABCk(OP_MOVE, a, GETARG_A(o),
                                   nr < c - 1 ? nr : c - 1, 0);
  }
  if (X->pcall && (d = oktest(R, call)) != 0)
    for (vp = from; vp < to; vp++)
      if (R->retto[vp] == call + 1) R->retto[vp] = d;
}

/* the code of 'q', called at 'pc' (by an '__index': 'mmnode' is where the
   metatable has it, else 0): its R[0] is slot 'off'.  'cl': a closure of 'q',
   or NULL.  'part': only the ways to a return that have no effect (as in a
   recursive function's 'if n < 2 then return n end').  All others go to a copy
   of the CALL at 'dup', in a context of its own, which has not begun yet for
   the program: R[A] and the arguments are as they were */
static int inlinefn (TR *R, int pc, int depth, Proto *q, LClosure *cl, int off,
                     uint32_t mmnode, int part) {
  int lim = off - 1, m = R->ctxof[pc], tail = (GET_OPCODE(R->code[pc]) == OP_TAILCALL);
  int call = tail ? R->ctx[m].callpc : pc;  /* where it returns to */
  int iter = ISITER(R->code[call]), k, x, d;
  int self = 0, level;
  const Undo u = {R->vn, R->nctx, R->nr, R->nv};
  OpCode cop = GET_OPCODE(R->code[call]);
  int mm = (cop != OP_CALL), nret = 0, hasloop = 0;
  int here = R->fnhere;
  int skip = (cop >= OP_ADDI && cop <= OP_SHR);
  int index = ISINDEX(R->code[call]);  /* ('__newindex' too) */
  int set = mm && ISMMSET(R->code[call]), top;
  int va = isvararg(q) ? GETARG_B(R->code[pc]) : 0;
  int dup = 0, cm = R->cmhere;
  const TValue *v;
  Ctx *X;
  unsigned char *reach;
  const int pch = R->pchere;
  R->fnhere = R->cmhere = R->pchere = 0;
  off += va; top = off + q->maxstacksize + va;  /* ('...' may go beyond) */
  if (set && top < off + 3) top = off + 3;  /* (the arguments) */
  if (R->nctx + part >= TR_MAXCTX || R->vn + q->sizecode + 5 > R->maxvn) {
    R->full = 1;
    return 0;
  }
  if (depth > 3 ||
      (isvararg(q) && (mm || part || ((q->flag & PF_VATAB) &&
                                      !luaJ_mutated("t2.varg.table")))) ||
      q->sizecode > 250 ||
      (depth > 1 && !part && q->sizecode * depth * depth > 70 && !infor(R, pc)) ||
      (mm && !tail ? q->numparams > 2 + set : GETARG_B(R->code[pc]) == 0 ||
       ((isvararg(q) || part) && q->numparams > GETARG_B(R->code[pc]) - 1)) ||
      top > 200)
    return 0;
  for (k = m; ; k = R->ctxof[R->ctx[k].at]) {
    if (R->ctx[k].p == q) self++;
    if (k == 0) break;
    lim = FUN0(&R->ctx[k]);
  }
  if (self > 1 + part) return 0;
  if (luaJ_t2_depsof(R->L, q) == NULL) return 0;  /* (compiles it) */
  x = R->nctx++;
  X = &R->ctx[x];
  X->p = q; X->cl = cl; X->off = off; X->start = R->vn; X->n = q->sizecode;
  X->parent = tail ? R->ctx[m].parent : m; X->callpc = call; X->at = pc;
  X->depth = R->ctx[m].depth + !tail;
  X->alt = X->loops = X->warm = 0;
  X->mm = mm; X->mmnode = mmnode; X->ret = -1; X->pure = X->nups = X->dup = 0;
  X->cm = cm; if (cm && top < CMSLOT(R, pc) + 1) top = CMSLOT(R, pc) + 1;
  X->skip = skip; X->second = 0; X->va = va;
  X->pcall = tail ? R->ctx[m].pcall : pch; X->depth += (pch != 0);
  X->level = level = !part && !mm && !tail && !pch && m == 0 && R->r->fun &&
                     q == R->p && q->sizecode <= 25 && !isvararg(q);
  X->pi = luaJ_t1select(q);
  reach = (unsigned char *)calloc((size_t)q->sizecode + 2, 1);
  if (reach == NULL || X->depth > 4 || (part && inpcall(R, m)) ||
      (X->pcall && (va || part || inpcall(R, X->parent)))) goto no;
  if (part) {  /* the CALL again, and a JMP to what follows it */
    dup = X->start + q->sizecode + 2;
    X[1] = R->ctx[m]; X[1].dup = 1 + m; X[1].level = 0;
    X[1].start = dup - (pc - R->ctx[m].start);
    X[1].at = X[1].callpc = pc;
    R->nctx++;
    for (k = dup; k < dup + 3; k++) {
      R->ctxof[k] = (short)(x + 1); R->retto[k] = -1; R->inl[k] = 0;
      R->pred[k] = R->cold[k] = R->open[k] = R->ipair[k] = 0;
    }
    R->code[dup] = R->code[pc];
    R->code[dup + 1] = R->code[dup + 2] = CREATE_sJ(OP_JMP, OFFSET_sJ, 0);
    R->retto[dup + 1] = R->retto[dup + 2] = pc + 1;
  }
  R->cold[X->start + q->sizecode] = R->cold[X->start + q->sizecode + 1] = 0;
  for (k = 0; k < q->sizecode + 2; k++) {
    int vp = X->start + k;
    R->code[vp] = k < q->sizecode ? renumber(q->code[k], off)
                                  : CREATE_sJ(OP_JMP, OFFSET_sJ, 0);
    R->ctxof[vp] = (short)x; R->retto[vp] = -1; R->inl[vp] = 0;
    R->pred[vp] = R->ipair[vp] = 0;
  }
  if ((cl != NULL || here) && !upslots(R, x, lim)) goto no;
  for (k = 0; k < q->sizecode; k++) 
    R->cold[X->start + k] = (unsigned char)never(R, X->start + k);
  R->vn += q->sizecode + 2 + 3 * part;
  memset(R->open + X->start, 0, (size_t)q->sizecode + 2);
  R->inl[pc] = (short)x;  /* (for what is guessed of its code) */
  for (k = 0; k < q->sizecode; k++) {  /* all of '...': so many */
    int vp = X->start + k, n = va - 1 - q->numparams;
    Instruction *i = &R->code[vp];
    if (GET_OPCODE(*i) != OP_VARARG || GETARG_C(*i) != 0) continue;
    if (GET_OPCODE(i[1]) != OP_CALL && GET_OPCODE(i[1]) != OP_TAILCALL &&
        GET_OPCODE(i[1]) != OP_RETURN) goto no;
    SETARG_C(*i, n + 1); R->open[vp] = 1;
    SETARG_B(i[1], GETARG_A(*i) + n - GETARG_A(i[1]) +
                   (GET_OPCODE(i[1]) == OP_RETURN));
  }
  if (R->nr < top) R->nr = top;  /* (first: a slot from there on would be an upvalue) */
  prepare(R, X->start, X->start + q->sizecode, part);
  returns(R, x, X->start, X->start + q->sizecode);
  R->inl[pc] = (short)x;
  for (k = 0; k < q->sizecode; k++) {
    OpCode op = GET_OPCODE(q->code[k]);
    hasloop |= (op == OP_TFORLOOP) ? 2 : (op == OP_FORLOOP);
    /* a longer one that has a loop, or (below) makes a string, if not only for
       'error': its time goes there, and not to the call */
    if (q->sizecode > 70 && (hasloop || (op == OP_JMP && GETARG_sJ(q->code[k]) < 0)) &&
        !luaJ_mutated("t2.inl.loops")) goto no;
  }
  /* the code that is reached: no bridges, which would make the frame real, and
     no new tables beside loops, where the call costs little.  Of
     the ways of an '__index' function only that of the object at hand is
     compiled ('pred'); the other leaves (until 'findfb': it was taken) */
  reach[0] = 1;
  do {
    d = 0;
    for (k = 0; k < q->sizecode; k++) {
      int t[2], n, j, vp = X->start + k;
      OpCode op = GET_OPCODE(R->code[vp]);
      if (reach[k] != 1) continue;
      reach[k] = 2; d = 1;
      if (R->cold[vp]) continue;
      if (op == OP_CONCAT && q->sizecode > 30 && !luaJ_mutated("t2.inl.loops")) goto no;
      if (ISFUSED(R, vp)) reach[k + 1] |= 1;
      if (part && R->retto[vp] < 0 && !pureop(R->code[vp], off + q->numparams) &&
          !(op == OP_CALL && plan(R, vp) == P_TYPE)) {
        R->code[vp] = CREATE_sJ(OP_JMP, OFFSET_sJ, 0); R->retto[vp] = dup;
        continue;
      }
      if (R->ipair[vp] || (op == OP_CALL && typesite(R, vp)))
        reach[k + 1] |= (unsigned char)(2 + part);
      if (R->retto[vp] < 0 && !part) inlineat(R, vp, depth + 1);
      if ((op >= OP_RETURN && op <= OP_RETURN1 && R->retto[vp] < 0) ||
          (op == OP_TAILCALL && !R->inl[vp] && GET_OPCODE(R->code[vp]) == op) ||
          ((d = plan(R, vp)) == P_BRIDGE && !(op == OP_CALL && level && !hasloop)) ||
          (hasloop && d == P_NEWT)) goto no;
      latekey(R, vp);
      d = 1; op = GET_OPCODE(R->code[vp]);
      j = GETARG_A(R->code[vp]);
      if (op == OP_CALL && !part && !R->inl[vp] && plan(R, vp) == P_TYPE &&
          findfb(R, vp, j, FB_NODE) == NULL && (n = typetest(R, vp)) >= 0)
        R->pred[vp + 1] = (n == GETARG_k(R->code[vp + 1])) ? 2 : 1;
      if (index && op == OP_TEST && findfb(R, vp, j, FB_RUNS) == NULL &&
          (v = specval(R, vp, j, 0, &n)) != NULL)
        R->pred[vp] = (l_isfalse(v) != GETARG_k(R->code[vp])) ? 2 : 1;
      if (R->retto[vp] >= 0) {
        int y = x;
        nret++;
        if ((iter && op != OP_MOVE) || ISBOOL(op)) continue;
        X->ret = vp;
        for (; R->ctx[y].at != call; R->ctx[y].ret = vp) y = R->ctxof[R->ctx[y].at];
        if (R->open[call] && op == OP_LOADNIL && !luaJ_mutated("t2.open.none"))
          goto no;  /* (an open call gets no value here, or several) */
        continue;
      }
      if (R->inl[vp] && ISCMP(R->code[vp])) {
        t[0] = cmpto(R, vp, 0); t[1] = cmpto(R, vp, 1); n = 2;
      }
      else if (R->inl[vp]) {
        t[0] = vp + 1 + R->ctx[R->inl[vp]].skip; n = (op != OP_TAILCALL);
      }
      else n = succs(R, vp, t);
      for (j = 0; j < n; j++)
        if (t[j] >= X->start && t[j] < X->start + q->sizecode &&
            !reach[t[j] - X->start]) reach[t[j] - X->start] = 1;
    }
  } while (d);
  for (k = 0; k < q->sizecode; k++)  /* (also its loops do not count) */
    if (!reach[k]) R->cold[X->start + k] = 1;
  /* a loop with much code inlined gains little from this, and large regions
     get few versions */
  if (!part && (hasloop & 2) && R->vn - X->start > 70) goto no;
  if (hasloop && mm && MMREGK(R->code[call])) goto no;
  do {  /* give up as soon as no way returns any more */
    d = 0;
    for (k = q->sizecode - 1; part && k >= 0; k--) {
      int t[2], n, j, vp = X->start + k, can = 0;
      if (reach[k] != 2) continue;
      if (R->retto[vp] >= 0) can = (R->retto[vp] != dup);
      else for (n = succs(R, vp, t), j = 0; j < n; j++)
        can |= (t[j] < X->start + q->sizecode && reach[t[j] - X->start] == 3);
      if (can) { reach[k] = 3; d = 1; }
    }
  } while (d);
  for (k = 0; part && k < q->sizecode; k++)
    if (reach[k] == 2) {
      R->code[X->start + k] = CREATE_sJ(OP_JMP, OFFSET_sJ, 0);
      R->retto[X->start + k] = dup;
    }
  if (part && nret == 0) { free(reach); reach = NULL; goto no; }
  X->pure = !part && nret == 1 && X->nups == 0 &&
            GET_OPCODE(R->code[X->ret]) == OP_MOVE && puremm(R, x);
  free(reach);
  return 1;
 no:
  free(reach);
  return uninline(R, pc, &u);
}

/* the function for 'ev' of the metatable of 'v', at 'pc'.  Its R[0] is slot
   'off', or (0) where 'luaT_callTMres' has it */
static int inlinemm (TR *R, int pc, int depth, const TValue *v, TMS ev, int off) {
  int a = GETARG_A(R->code[pc]);
  const TRFb *f = findfb(R, pc, a, FB_NODE);
  uint32_t nc;
  if (v == NULL || !ttistable(v) || hvalue(v)->metatable == NULL ||
      findfb(R, pc, a, FB_RUNS) != NULL) return 0;
  nc = mmnodeof(hvalue(v)->metatable, G(R->L)->tmname[ev], &v);
  if (nc == 0 || !ttisLclosure(v) ||
      (f != NULL && (f->nc == nc || luaJ_mutated("t2.node.moved")))) return 0;
  if (off == 0) off = CT(R, pc)->off + CT(R, pc)->p->maxstacksize + 1;
  return inlinefn(R, pc, depth, clLvalue(v)->p, clLvalue(v), off, nc, 0);
}

/* a call of the table 'v' that has a '__call' function.  In the code the CALL
   counts the argument more that it gives this one */
static int inlinecm (TR *R, int pc, int depth, const TValue *v, int off) {
  int b = GETARG_B(R->code[pc]);
  if (vguess(R, v) != NULL || findfb(R, pc, GETARG_A(R->code[pc]), 0) != NULL) return 0;
  SETARG_B(R->code[pc], b + 1); R->cmhere = 1;
  if (inlinemm(R, pc, depth, v, TM_CALL, off)) return 1;
  SETARG_B(R->code[pc], b); R->cmhere = 0;
  return 0;
}

/* the functions that the CALL at 'pc' probably calls: what its value now is,
   those of the objects of several classes in an array, and those that were
   there when a guard failed.  All are inlined, or none */
static int inlinefns (TR *R, int pc, int depth) {
  int a = GETARG_A(R->code[pc]), ty, k;
  const Undo u = {R->vn, R->nctx, R->nr, R->nv};
  const TValue *v;
  struct { Proto *p; LClosure *cl; int here; } f[MAXFNS];
  const int pch = R->pchere;
  int off = a + 1;
  if (findfb(R, pc, a, 0) != NULL) return 0;
  if (ISITER(R->code[pc])) {
    if (findfb(R, pc, a, FB_RUNS) != NULL) return 0;  /* (it had a bridge) */
    off = a + 4;
  }
  R->nfn = R->pchere = 0;
  v = specval(R, pc, a, 0, &ty);
  if (R->nfn == 0) {
    if (v != NULL && ttisLclosure(v)) {
      if (GET_OPCODE(R->code[pc]) == OP_CALL)
        for (k = 0; k < 8; k++)  /* (one of an array: which is not known) */
          if (v == &R->specbuf[k].v && R->specbuf[k].mixed != NULL)
            methods(R, R->specbuf[k].mixed, NULL);
      if (R->nfn > MAXFNS) R->nfn = 0;
      addfn(R, clLvalue(v)->p, clLvalue(v), 0);
    }
    else if (v != NULL)
      return ttistable(v) && off == a + 1 && !pch && inlinecm(R, pc, depth, v, off);
  }
  seenfns(R, pc);
  if (R->nfn == 0 && ty == TY_UNK && R->ctxof[pc] != 0 && off == a + 1 && !pch &&
      findfb(R, pc, a, FB_RUNS) == NULL) {  /* 't[i]()', and no such 't' or item? */
    int q = pc, lo, hi;
    do wrslots(R, --q, &lo, &hi); while (q > CT(R, pc)->start && (a < lo || a >= hi));
    R->cold[pc] = (GET_OPCODE(R->code[q]) == OP_GETTABLE);  /* (may never run) */
  }
  if ((ty = R->nfn) > ((off == a + 1 && !pch) ||
                       luaJ_mutated("t2.iter.one") ? MAXFNS : 1))
    return 0;  /* (one only: 'lowinline' has more to do after the checks) */
  memcpy(f, R->fn, sizeof(f));
  for (k = 0; k < ty; k++) {
    int alt = R->inl[pc];
    int ok;
    R->fnhere = f[k].here; R->pchere = pch;
    ok = inlinefn(R, pc, depth, f[k].p, f[k].cl, off, 0, 0);
    if (!ok && (R->ctxof[pc] == 0 || CT(R, pc)->level) && !R->open[pc] &&
        ty == 1 && off == a + 1 && !pch) {
      R->fnhere = f[k].here;
      ok = inlinefn(R, pc, depth, f[k].p, f[k].cl, off, 0, 1);
    }
    if (!ok) return uninline(R, pc, &u);
    R->ctx[R->inl[pc]].alt = alt;
  }
  return ty > 0;
}

/*
** 'pcall(f, ...)', for a fixed number of results, of a Lua function.  The code
** calls 'f' where it is, for the results after the first one: R[A] becomes 'true'
** when all checks are made ('lowinline').  No instruction of regions raises an
** error, they leave for it; an exit from inside of 'f' makes the frame of 'pcall'
** and runs what is left in C, with its handler ('luaJ_h_pcallrest').
*/
static int trypcall (TR *R, int pc, int depth) {
  Instruction i = R->code[pc];
  int a = GETARG_A(i), c = GETARG_C(i);
  if (GETARG_B(i) < 2 || c == 0 || c > MAXWANTED + 2 ||
      calledc(R, pc) != luaJ_pcall ||
      findfb(R, pc, a, 0) != NULL || findfb(R, pc, a + 1, FB_RUNS) != NULL) return 0;
  R->code[pc] = CREATE_ABCk(OP_CALL, a + 1, GETARG_B(i) - 1, c > 1 ? c - 1 : 1, 0);
  R->pchere = c;
  if (!inlinefns(R, pc, depth)) R->code[pc] = i;
  R->pchere = 0;
  return 1;
}

static void trycall (TR *R, int pc, int depth) {
  Instruction i = R->code[pc], next = R->code[pc + 1];
  if (GETARG_B(i) == 0 || R->open[pc] ||  /* (open: a builtin's) */
      trypcall(R, pc, depth)) return;
  if (GETARG_C(i) == 0 &&
      (GET_OPCODE(next) == OP_CALL || GET_OPCODE(next) == OP_TAILCALL) &&
      GETARG_B(next) == 0) {
    /* 'f(x, g(y))': as in 'closeopen', a call for one result, when that is what
       the function gives on every way ('inlinefn') */
    SETARG_C(R->code[pc], 2);
    SETARG_B(R->code[pc + 1], GETARG_A(i) - GETARG_A(next) + 1);
    R->open[pc] = 1;
    if (inlinefns(R, pc, depth)) {
      OpCode op;  /* (what follows may be builtins' calls: 'return sqrt(abs(o:f()))') */
      do {
        op = GET_OPCODE(R->code[++pc]);
        closeopen(R, pc);
      } while (op == OP_CALL && R->open[pc]);
      if (op == OP_TAILCALL && R->ctxof[pc]) returns(R, R->ctxof[pc], pc + 1, pc + 2);
    }
    else { R->code[pc] = i; R->code[pc + 1] = next; R->open[pc] = 0; }
  }
  else if (GETARG_C(i) != 0 && GETARG_C(i) <= MAXWANTED + 1)
    inlinefns(R, pc, depth);
}

/* 'return f(x)' of an inlined function: the code of 'f', in its frame, goes on
   where that one was called */
static void trytail (TR *R, int pc, int depth) {
  Instruction i = R->code[pc];
  int a = GETARG_A(i), ty;
  Ctx *c = CT(R, pc);
  const TValue *v;
  if (R->ctxof[pc] == 0 || GETARG_B(i) == 0 || GETARG_k(i) ||
      findfb(R, pc, a, 0) != NULL) return;
  v = specval(R, pc, a, 0, &ty);
  if (v != NULL && ttisLclosure(v))
    inlinefn(R, pc, depth, clLvalue(v)->p, clLvalue(v), c->off - c->va, 0, 0);
  else if (v != NULL && ttistable(v)) inlinecm(R, pc, depth, v, c->off - c->va);
}

/* the '__index' function of the object the SELF, GETFIELD or GETTABLE at 'pc'
   has, or '__newindex' of that of the SETFIELD or SETTABLE.  A key in a slot
   that nothing is known of: probably not there if the table has no array.
   'open' of a GETTABLE: its metatable has none, or a table ('tm_GETTABLE__chain') */
static void trymm (TR *R, int pc, int depth) {
  Instruction i = R->code[pc];
  int ty, reg = MMREGK(i);
  TValue res;
  const TValue *key = reg ? specval(R, pc, MMKEY(i), 0, &ty) : &KT(R, pc)[MMKEY(i)];
  const TValue *v = specval(R, pc, MMOBJ(i), 0, &ty);
  int str = key != NULL && ttisshrstring(key), there;
  if (v == NULL || !ttistable(v) || hvalue(v)->metatable == NULL ||
      vguess(R, v) != NULL || (key != NULL && !str && !(reg && ttisinteger(key))) ||
      (reg && (findfb(R, pc, GETARG_A(i), FB_NODE) != NULL ||
               findfb(R, pc, GETARG_A(i), FB_RUNS) != NULL))) return;
  there = (key == NULL) ? hvalue(v)->asize != 0
                        : !tagisempty(luaH_get(hvalue(v), key, &res));
  if (GET_OPCODE(i) == OP_GETTABLE) {
    const TValue *x = luaH_Hgetshortstr(hvalue(v)->metatable, G(R->L)->tmname[TM_INDEX]);
    R->open[pc] = (!there && isempty(x)) || ((!there || str) && ttistable(x));
  }
  if (!there) inlinemm(R, pc, depth, v, ISMMSET(i) ? TM_NEWINDEX : TM_INDEX, 0);
}

/* the metamethod of the arithmetic, or comparison, at 'pc' */
static void tryoper (TR *R, int pc, int depth) {
  Instruction i = R->code[pc], mm = R->code[pc + 1];
  int ty, second = 0, concat = GET_OPCODE(i) == OP_CONCAT;
  const TValue *v = specval(R, pc, OPER1(i), 0, &ty);
  if (v != NULL && ttisnumber(v)) { ty = TY_FLT; v = NULL; }
  if (v == NULL) {  /* a number and an object? */
    if (ISUN(i) || ISCMP(i) || (GET_OPCODE(mm) != OP_MMBIN && !concat) ||
        ty == TY_UNK || ty == TY_ANY) return;
    v = specval(R, pc, OPER2(i), 0, &ty);
    second = 1;
  }
  if (inlinemm(R, pc, depth, v, operev(i, mm), concat ? GETARG_A(i) + 3 : 0))
    R->ctx[R->inl[pc]].second = second;
}

static void inlineat (TR *R, int pc, int depth) {
  OpCode op = GET_OPCODE(R->code[pc]);
  if (R->cold[pc]) return;
  if ((op >= OP_ADDI && op <= OP_SHR) || ISUN(R->code[pc]) || ISCMP(R->code[pc]) ||
      (op == OP_CONCAT && GETARG_B(R->code[pc]) == 2)) tryoper(R, pc, depth);
  if (op == OP_CALL) trycall(R, pc, depth);
  else if (op == OP_TFORCALL && !R->ipair[pc]) inlinefns(R, pc, depth);
  else if (op == OP_TAILCALL) trytail(R, pc, depth);
  else if (ISINDEX(R->code[pc])) trymm(R, pc, depth);
}

/* 'first': the calls of the inner loops come first, for there are too many for
   all.  (Else those before, which may tell more about what is called.)  Not of
   those that made few turns until this region got hot */
static void inlineall (TR *R, int first) {
  int pc, k, most = 0;
  unsigned char *nest = (unsigned char *)tmem(R, (size_t)(R->e + 1));
  R->full = 0;
  if (nest == NULL) return;
  for (k = 0; k < R->r->owner->n; k++) {
    const JitT2Ref *l = &R->r->owner->r[k];
    if (l->fun || l->head < R->h || l->end > R->e ||
        l->nhot > luaJ_threshold(R->L, 0) / 2 + 1) continue;
    for (pc = l->head; pc <= l->end; pc++)
      if (++nest[pc] > most) most = nest[pc];
  }
  for (k = first ? most : 0; k >= 0; k--)
    for (pc = R->h; pc <= R->e; pc++)
      if (!first || nest[pc] - (GET_OPCODE(R->code[pc]) == OP_TFORCALL) == k) {
        inlineat(R, pc, 1);  /* (an iterator: after the call that gave it) */
        latekey(R, pc);
      }
  R->full = R->full && most > !R->r->fun && !first && !luaJ_mutated("t2.inl.inner");
}

/* }====================================================== */

#if defined(TR_CHECK)
#include "ljit_r_trck.h"
#include "ljit_r_force.h"
#else
#define ckregion(R)	((void)0)
#define force(R)	1
#endif

static void freever (struct JitState *js, TRVer *v) {
  while (v->guards != NULL) {
    TRGuard *g = v->guards;
    v->guards = g->next;
    free(g);
  }
  while (v->tpls != NULL) {
    VTpl *d = v->tpls;
    v->tpls = d->next;
    free(d);
  }
  while (v->whys != NULL) {
    SlotWhy *w = v->whys;
    v->whys = w->next;
    free(w);
  }
  if (v->code) luaJ_codefree(js, v->code, v->size);
  free(v);
}

/* did a check see integers and floats by turns?  (Where nearly every entry
   failed, the type may have changed for good, as in fields that begin with
   0; where few did, there is no new version at all) */
static int byturns (const TRGuard *g) {
  return 8 * (uint64_t)g->n < 7 * (uint64_t)(g->r->nentry - g->n0);
}


/* a check at 'g' for the instruction '*i' failed: is that a CALL, and of a function
   that is new there? */
static int newcallee (lua_State *L, TRVer *v, const TRGuard *g, const Instruction *i) {
  const TValue *o;
  TRFb *f, *e = v->fb + v->nfb;
  int n = 0;
  if (i != g->p->code + g->pc ||
      (GET_OPCODE(*i) != OP_CALL && GET_OPCODE(*i) != OP_TAILCALL)) return 0;
  o = s2v(L->ci->func.p + 1 + g->slot + GETARG_A(*i));
  if (!ttisLclosure(o)) return 0;
  luaJ_keepfn(L, clLvalue(o));
  for (f = v->fb; f < e; f++)
    if (f->ty == FB_CALLEE && f->key == i) {
      if (f->p == clLvalue(o)->p) return f->here++ < 2;  /* (it was collected) */
      n++;
    }
  if (n == MAXCALLEE) return 0;
  v->nfb++;
  f->p = clLvalue(o)->p; f->ty = FB_CALLEE; f->key = i;
  return 1;
}

static int vnewtype (TRFb *f, int tag);

/* a check of the value compiler failed: 'why' says which one, and what it expected (the
   last two bits); 'tag': what it saw.  'now': just now.  0: nothing
   new, that compiler gave up on it */
static int learnown (lua_State *L, TRVer *v, const TRGuard *g, uint64_t why,
                     int tag, int now) {
  int bit = (why & OWN_FAR) ? OWN_EACH : (why & OWN_GROW) ? OWN_SET : 1 << (why & 3);
  int tmp = !(why & OWN_SLOT) && (why & OWN_TMP), ty = 0;
  const void *key;
  TRFb *f;
  if (why & OWN_SLOT) {
    const SlotWhy *w = SLOTWHY(why);
    ty = w->ty; bit = w->bit; why = w->key;
  }
  if (tmp) why &= ((uint64_t)1 << 48) - 1;
  key = (const void *)(uintptr_t)(why & ~(OWN_GROW | OWN_FAR | 3));
  if (!(why & (OWN_SLOT | OWN_WAY | OWN_ANY))) {
    OpCode op = GET_OPCODE(*(const Instruction *)key);
    if (op == OP_CALL || op == OP_TAILCALL) {
      if (!now) return 0;  /* (which function was that?) */
      if (newcallee(L, v, g, (const Instruction *)key)) return 1;
    }
  }
  for (f = v->fb; f < v->fb + v->nfb; f++)
    if (f->ty == FB_OWN && f->key == key) break;
  if (f == v->fb + v->nfb) {
    v->nfb++;
    f->p = g->p; f->pc = g->pc; f->slot = 0; f->ty = FB_OWN; f->key = key;
  }
  if (ty) f->slot |= (short)(1 << ty);
  if (tag >= 0) f->nc = 0x100u | (uint32_t)tag;
  if (tmp && !(why & OWN_ANY)) {
    OpCode op = GET_OPCODE(*(const Instruction *)key);
    int isnew = tag >= 0 && vnewtype(f, tag);
    if (op == OP_GETFIELD || op == OP_GETTABUP || op == OP_SELF) {
      if (isnew) return 1;  /* (see 'vanyfield') */
      bit = OWN_SET;
    }
    else if ((op == OP_GETTABLE || op == OP_GETI) && isnew && (f->here & OWN_AGAIN))
      return 1;  /* (see 'vitem') */
  }
  bit = (f->here & bit) == 0 ? bit : (f->here & OWN_AGAIN) == 0 ? OWN_AGAIN : OWN_STUCK;
  if (f->here & bit) return 0;
  if (bit == OWN_STUCK && (f - v->fb >= g->v->nfb || !(g->v->fb[f - v->fb].here & OWN_AGAIN)))
    return 1;  /* (another check of it in the same version) */
  f->here |= bit;
  return 1;
}

/* the check that 'g' just met, for 'learnown' */
static void notefailed (CallInfo *ci, const TRGuard *g) {
  TRVer *v = g->v;
  uint64_t why = g->r->why;
  int i, s = -1;
  for (i = 0; i < v->nfailed && v->failed[i].why != why; i++) ;
  if (i == MAXFAILED) i--;  /* (the last one is the newest) */
  if (i == v->nfailed) v->nfailed++;
  if (v->failed[i].why != why) v->failed[i].n = 0;
  if (why & OWN_SLOT) s = SLOTWHY(why)->slot - g->fslot;
  else if (why & OWN_TMP) s = (int)(why >> 48 & 0x3fff) - g->fslot;
  v->failed[i].why = why; v->failed[i].n++;
  v->failed[i].tag = s < 0 ? -1 : rawtt(s2v(ci->func.p + 1 + s));
}

/* (the version 'v' to be) what the guard 'g' saw: 'ty'.  0: nothing new */
static int learn (lua_State *L, TRVer *v, const TRGuard *g, int ty) {
  int n = g->pc;
  TRFb *f = findfact(v, g->p, g->pc, g->slot, g->fb);
  if (f == NULL) {
    OpCode op = GET_OPCODE(g->p->code[g->pc]);
    if (g->ty != 0 && ty == g->ty && (op == OP_GETTABLE || op == OP_GETI))
      ty = findfact(v, g->p, g->pc, g->slot, FB_HASH) ? TY_ANY : FB_HASH;
    f = &v->fb[v->nfb++];
    f->p = g->p; f->pc = g->pc; f->slot = (short)g->slot; f->ty = (short)ty;
    if (f->slot >= 1 << 10 &&  /* an operand: what 'guessn_' takes the next for */
        (ty == TY_FLT || ty == TY_NUM || (ty == TY_INT && v->noidea)))
      v->noidea = (ty == TY_FLT && v->noidea == 0) ? TY_FLT : TY_NUM;
  }
  else {
    if (f->ty == ty && ty < FB_NOHOIST && !luaJ_mutated("t2.ver.any"))
      ty = TY_ANY;
    else if (f->ty != ty)
      ty = (ty == TY_ANY || f->ty == TY_ANY || luaJ_mutated("t2.ver.num"))
           ? TY_ANY : TY_NUM;
    if (f->ty == ty) return 0;
    f->ty = (short)ty;
  }
  if (ty == TY_NUM) f->here = (g->ty == TY_FLT);  /* (that lasted longer) */
  f->nc = g->nc;
  if (g->nc2 != 0 && g->nc == sitecache(L, g->p, n, 0)) {
    f->nc = g->nc2; n++;  /* the first key is where it was: about the second */
  }
  f->key = (f->nc && GET_OPCODE(g->p->code[n]) <= OP_SELF)
           ? fieldkey(g->p, g->p->code[n]) : NULL;  /* (no operator) */
  return 1;
}

/* the first version 'v' of region 'r' begins with what checks of the value compiler
   have taught other regions of the function about its items: 'n' facts, at most */
static void inherit (TRVer *v, const JitT2Ref *r, int n) {
  const JitT2Proto *o = r->owner;
  const Instruction *code = o->p->code;
  const TRFb *f, *e;
  TRFb *q;
  int i;
  for (i = 0; i < o->n; i++) {
    if (o->r[i].ver == NULL) continue;
    for (f = o->r[i].ver->fb, e = f + o->r[i].ver->nfb; f < e; f++) {
      const Instruction *at = (const Instruction *)f->key;
      if (f->ty != FB_OWN || at < code + r->head || at > code + r->end) continue;
      if (GET_OPCODE(*at) != OP_GETTABLE && GET_OPCODE(*at) != OP_GETI &&
          GET_OPCODE(*at) != OP_SETTABLE && GET_OPCODE(*at) != OP_SETI) continue;
      for (q = v->fb; q < v->fb + v->nfb && q->key != f->key; q++) ;
      if (q == v->fb + v->nfb) {
        if (v->nfb == n) return;
        *q = *f; v->nfb++;
      }
      else q->here |= f->here;
    }
  }
}

/* a version of region 'r' to be: with the facts of the one the guard 'g'
   is in, and what 'g' saw ('ty').  Only the place that failed gets less
   typed: one type, then any number; or any value, if it saw what it expected
   (an item that is not in the array part).  So it fails a few times at most.
   (When that is any number, others that saw both types are any number, too.)
   NULL: nothing new */
static TRVer *newver (lua_State *L, const JitT2Ref *r, const TRGuard *g, int ty) {
  int n = g ? g->v->nfb : 0, m = g ? n + 1 + g->v->nfailed : MAXINHERIT;
  const TRGuard *h;
  TRVer *v;
  TRFb *f;
  for (h = g ? g->v->guards : NULL; h != NULL; h = h->next) m += h->num;
  v = (TRVer *)calloc(1, sizeof(TRVer) + (size_t)m * sizeof(TRFb));
  if (v == NULL) return v;
  if (g == NULL) { inherit(v, r, m); return v; }
  memcpy(v->fb, g->v->fb, (size_t)n * sizeof(TRFb));
  v->nfb = n; v->noidea = g->v->noidea;
  if (ty == FB_OWN) {
    int i, news = 0;  /* (all that failed: that saves versions) */
    for (i = 0; i < g->v->nfailed; i++) {
      uint64_t why = g->v->failed[i].why;
      int now = (why == g->r->why);
      if (now || g->v->failed[i].n > 1)
        news |= learnown(L, v, g, why, g->v->failed[i].tag, now);
    }
    if (news) return v;
    free(v);
    return NULL;
  }
  if (ty == FB_FN) {  /* a call: one more function, unless that did not help */
    int k = 0;
    for (f = v->fb; f < v->fb + n; f++)
      if (f->ty == FB_FN && f->p == g->p && f->pc == g->pc) {
        if (f->key == g->seen && f->here && !g->seenhere) { f->here = 0; return v; }
        k = (f->key == g->seen) ? MAXFNS : k + 1;
      }
    if (k < MAXFNS && luaJ_t2_adddep(L, g->r, g->seen)) {
      for (k = (k == 0) ? 0 : 1; k < 2; k++) {
        f = &v->fb[v->nfb++];
        f->p = g->p; f->pc = g->pc; f->slot = (short)g->slot; f->ty = FB_FN;
        f->key = (k == 0) ? g->fn : g->seen;
        f->here = (k == 0 && g->fn != g->seen) ? g->here : g->seenhere;
      }
      return v;
    }
    ty = TY_ANY;
  }
  if (!learn(L, v, g, ty)) { free(v); return NULL; }
  for (h = (ty == TY_NUM) ? g->v->guards : NULL; h != NULL; h = h->next)
    if (h->num && h->n * 32 >= h->r->nentry && byturns(h) &&
        !(h->slot >= 1 << 10 && h->at >= 0) &&  /* (often a sum: a float from now on) */
        findfact(v, h->p, h->pc, h->slot, 0) == NULL) {
      (void)learn(L, v, h, TY_NUM);
      v->fb[v->nfb - 1].here = (g->ty == TY_FLT);  /* (fewer ways when all are alike) */
    }
  return v;
}

/* may an upvalue of the function, or of an inlined one, be a slot of the
   region's frame?  Only if a function here makes closures over its variables:
   'lua_upvaluejoin' gives a closure no variable that no closure has */
static int aliases (const TR *R) {
  int c, k, j;
  for (c = 0; c < R->nctx; c++) {
    const Proto *p = R->ctx[c].p;
    for (k = 0; k < p->sizep; k++)
      for (j = 0; j < p->p[k]->sizeupvalues; j++)
        if (p->p[k]->upvalues[j].instack) return !luaJ_mutated("t2.upv.alias");
  }
  return 0;
}

/* what each instruction is, and what it needs */
static int plans (TR *R) {
  size_t nb = (size_t)R->nb;
  int pc, lo, hi;
  short (*wr)[2];
  for (pc = lo = 0; pc < R->nmixed; pc++)  /* (kept ones get new places) */
    if (R->mixed[pc] < R->nf) R->mixed[lo++] = R->mixed[pc];
  R->nmixed = lo;
  R->nlayout = R->narr = R->cend = R->nkept = R->ngiven = 0;
  memset(R->kind, 0, sizeof(R->kind));
  R->alias = aliases(R);
  R->nr -= R->nroom; R->nroom = 0;
  memset(R->gone, 0, (size_t)R->maxvn * sizeof(Facts));
  memset(R->want, 0, (size_t)R->maxvn * sizeof(Facts));
  memset(R->wantk, 0, (size_t)R->maxvn * sizeof(unsigned));
  R->weight = (unsigned *)tmem(R, nb * sizeof(unsigned));
  if (R->weight == NULL) return 0;
  R->memo = (TRMemo *)tmem(R, MEMO * sizeof(TRMemo));  /* (the code is complete) */
  if ((wr = (short (*)[2])tmem(R, (size_t)R->maxvn * sizeof(*wr))) == NULL) return 0;
  for (pc = R->h; pc < R->vn; pc = NEXT(R, pc))
    if (inr(R, pc)) {
      wrslots_(R, pc, &lo, &hi); wr[pc][0] = (short)lo; wr[pc][1] = (short)hi;
    }
  R->wr = wr;
  for (pc = R->h; pc < R->vn; pc = NEXT(R, pc))
    if (inr(R, pc)) R->plan[pc] = (unsigned char)plan(R, pc);
  weights(R);
  loops(R);
  for (pc = R->h; pc < R->vn; pc = NEXT(R, pc))  /* (see 'items') */
    if (inr(R, pc) && GET_OPCODE(R->code[pc]) == OP_GETTABLE && R->loop[pc] >= 0 &&
        R->lend[R->loop[pc]] != 0 && (R->r->fun || R->loop[pc] != R->h)) R->narr = NARR;
  R->bitop = R->bidep = 0;
  for (pc = R->h; pc < R->vn; pc = NEXT(R, pc)) {
    OpCode op = GET_OPCODE(R->code[pc]);
    if (!inr(R, pc)) continue;
    if (R->ctxof[pc] && (op == OP_SETTABUP ||
                         op == OP_GETUPVAL ||
                         (R->plan[pc] == P_GETGLOB && !R->open[pc])))
      R->narr = NPSEUDO;
    if (!R->inl[pc] && !luaJ_mutated("t2.bi.room") &&
        (op == OP_CALL || op == OP_TAILCALL || op == OP_TFORCALL)) {
      int top = op == OP_TFORCALL ? GETARG_A(R->code[pc]) + 6 : CALLTOP(R, pc);
      if (top > R->bitop) R->bitop = top;
      if (CT(R, pc)->depth > R->bidep) R->bidep = CT(R, pc)->depth;
    }
  }
  memset(R->arrof, -1, sizeof(R->arrof)); R->upt = -1;
  carry(R);
  loopsets(R);
  R->ns = R->nr + R->p->sizeupvalues + R->narr + 1;
  if (R->ns > 250) { R->why = "too large"; return 0; }
  R->maxnodes = R->nb * (2 * TR_PCNODES + 1);
  if (R->maxnodes > TR_MAXNODES) R->maxnodes = TR_MAXNODES;
  R->nant = (R->ns + 7) & ~7;
  R->antin = (unsigned char *)tmem(R, nb * (size_t)R->nant);
  R->antout = (unsigned char *)tmem(R, nb * (size_t)R->nant);
  R->nodeof = (int *)tmemraw(R, nb * TR_PCNODES * sizeof(int));
  R->nodes = (TNode *)tmemraw(R, (size_t)R->maxnodes * sizeof(TNode));
  R->cur = (State *)tmem(R, (size_t)R->nant * sizeof(State));
  R->tmpw = (unsigned char *)tmem(R, (size_t)R->ns);
  R->facts = (Facts *)tmem(R, (size_t)R->ns * sizeof(Facts));
  R->looked = (Facts *)tmem(R, (size_t)R->ns * sizeof(Facts));
  R->creg = (signed char *)tmem(R, (size_t)R->ns);
  if (R->why != NULL) return 0;
  ant(R);
  antcarry(R);
  return liveness(R);
}

/* the first nodes */
static int firstnodes (TR *R) {
  memset(R->nodeof, -1, (size_t)R->nb * TR_PCNODES * sizeof(int));
  R->nnodes = R->nmore = R->more = 0;
  memset(R->seen, 0, sizeof(R->seen));  /* ('st' 0: none) */
  if (newnode(R, R->h, 0, 0) < 0) return 0;
  R->nodes[0].dirty = 2;  /* all in memory, unknown */
  given(R, 0, R->nodes[0].facts, 1);
  if (R->at > R->h) {
    if ((R->xn = newnode(R, R->at, 0, 0)) < 0) return 0;
    R->nodes[R->xn].dirty = 2;
    given(R, R->xn, R->nodes[R->xn].facts, 1);
  }
  if (R->nctx > 1 || R->nv > 0 || R->nroom > 0)
    IN(R, 0)[ROOM(R)] = IN(R, R->xn)[ROOM(R)] = ST_ROOM;
  return 1;
}

#include "ljit_r_val.h"

/* the array 'f' for each instruction, inlined ones too: 'n' items, all 0 */
#define PERPC_(f,n,mem)  \
	(R->f = (__typeof__(R->f))mem(R, (size_t)R->maxvn * (n) * sizeof(*R->f)))
#define PERPC(f,n)	PERPC_(f, n, tmem)

/* compile region 'r' for the live frame 'ci', whose registers are in their
   slots: the first version ('g' NULL), or one for the guard 'g' that saw
   'ty'.  Where to go on in it, or NULL: in tier 1 */
void *luaJ_tr_compile (lua_State *L, CallInfo *ci, JitT2Ref *r,
                       const TRGuard *g, int ty) {
  Proto *p = r->owner->p;
  TR R_, *R = &R_;
  int pc, tries, first;
  unsigned char *code = NULL;
  void *to = NULL, **kept;
  size_t ns;
  State *save;
  memset(R, 0, sizeof(*R));
  if (g == NULL) luaJ_keepfn(L, NULL);
  if ((R->v = newver(L, r, g, ty)) == NULL) return NULL;
  R->L = L; R->p = p; R->r = r;
  kept = &luaJ_t2_stats(G(L)->jit)->mem;
  if ((R->mem = (TRChunk *)*kept) != NULL) {
    R->mem->next = NULL; *kept = NULL;
    R->top = (char *)(R->mem + 1); R->left = R->mem->size;
  }
  /* is it where the region is entered from now on?  A load that gave another
     type may do so again, and one more function takes none away.  The type of
     a slot is a matter of this entry: the new version is one more choice,
     entered where its check fails, unless most entries end in it (and there
     were some).  Never that of a library, which may be another one just now:
     from tier 1 its other functions learn nothing */
  first = (g == NULL || g->at < 0 || g->off >= 0 || luaJ_mutated("t2.ver.first") ||
           (R->v->nfb > g->v->nfb && R->v->fb[R->v->nfb - 1].ty == FB_FN) ||
           ((g->nc2 == 0 || luaJ_mutated("t2.lib.first")) &&
            4 * (uint64_t)g->n > 3 * (uint64_t)(r->nentry - g->n0) + 16));
  R->at = (first || luaJ_mutated("t2.ver.entry")) ? -1 : g->at;
  R->h = r->head; R->e = r->end;
  R->nr = p->maxstacksize;
  R->ns = R->nr;
  luaH_getint(hvalue(&G(L)->l_registry), LUA_RIDX_GLOBALS, &R->globals);
  R->base = ci->func.p + 1; R->cl = clLvalue(s2v(ci->func.p));
  if (R->e - R->h + 1 > TR_MAXPC || R->ns < 1 || R->ns > 250) {
    R->why = "too large"; goto done;
  }
  if (r->owner->work >= T2_MAXWORK && !luaJ_mutated("t2.work")) {
    R->why = "too many regions"; goto done;
  }
  r->owner->work += (uint32_t)p->sizecode;
  R->maxvn = p->sizecode + 2 + TR_MAXINL;
 fresh:
  PERPC(code, 1); PERPC(ctxof, 1); PERPC(retto, 1); PERPC(open, 1); PERPC(cst, 1);
  R->nctx = 1; R->nr = p->maxstacksize; R->nv = 0;
  R->ctx[0].p = p; R->ctx[0].cl = R->cl; R->ctx[0].n = p->sizecode;
  R->ctx[0].pi = luaJ_t1select(p);
  if (R->why != NULL) goto done;
  memcpy(R->code, p->code, (size_t)p->sizecode * sizeof(Instruction));
  R->code[p->sizecode] = R->code[p->sizecode + 1] = CREATE_sJ(OP_JMP, OFFSET_sJ, 0);
  memset(R->retto, -1, (size_t)R->maxvn * sizeof(int));
  memset(R->cst, 0xff, (size_t)R->maxvn * sizeof(short));  /* JIT_ST_NONE */
  R->vn = p->sizecode + 2;
  if ((code = vregion(R)) != NULL) {  /* (it knows all that the last one learned, and
                                         has no other way in) */
    R->nnodes = 0; R->at = -1; first = 1; goto done;
  }
  if (luaJ_statson(L)) fprintf(stderr, "[jit] tier2: not new: %s\n", R->why ? R->why : "-");
  if (R->only) goto done;
  R->why = NULL; R->nctx = 1; R->vn = p->sizecode + 2; R->pop = 0;
  PERPC(inl, 1); PERPC(cfn, 1); PERPC(cold, 1); PERPC(ipair, 1); PERPC(pred, 1);
  for (pc = 1; pc < NBUILTIN; pc++)
    R->fns[pc] = luaJ_libfn(builtins[pc].lib, builtins[pc].name);
  if (R->why != NULL) goto done;
  for (pc = R->h; pc <= R->e; pc++) R->cold[pc] = (unsigned char)never(R, pc);
  prepare(R, R->h, R->e + 1, 0);
  inlineall(R, R->full);
  if (R->full) goto fresh;
  vslots(R);
  R->maxvn = R->vn; R->nb = R->vn - R->h;  /* (the code is complete) */
  PERPC(plan, 1); PERPC(same, 1); PERPC(loop, 1); PERPC(lend, 1);
  PERPC(lback, 1); PERPC(lhead, 1);
  PERPC_(lw, 4, tmemraw);  /* (cleared in 'loops', the others in 'plans') */
  PERPC_(want, 1, tmemraw); PERPC_(wantk, 1, tmemraw); PERPC_(gone, 1, tmemraw);
  if (R->why != NULL) goto done;
  if (g != NULL && g->v->vn == R->vn) {  /* found again only by starting anew */
    R->nmixed = g->v->nmixed;
    memcpy(R->mixed, g->v->mixed, sizeof(R->mixed));
  }
again:
  do {  /* (again without the virtual tables that did not pay) */
    if (!plans(R)) goto done;
    for (pc = 0; pc < R->nr + p->sizeupvalues; pc++)  /* (what is live) */
      if (pc >= p->maxstacksize ? pc >= R->nr : BIT(LV(R, R->h), pc) != 0)
        giveids(R, frameval(R, pc), 2);
    do {
      if (!firstnodes(R) || !analyze(R)) goto done;
      if (R->more & 2) goto again;
      moregiven(R);
    } while (R->more);
    if (!mark(R)) goto done;
  } while (vlosers(R));
  ns = (size_t)R->ns;
  save = (State *)tmemraw(R, (size_t)R->nnodes * ns * sizeof(State));
  if (save == NULL) goto done;
  savein(R, save, 0);
  R->insave = save;
  for (tries = 0; tries < TR_MAXTRIES; tries++) {
    savein(R, save, 1);  /* (undo 'spill') */
    if (!color(R)) goto done;
    if (nostreg(R)) { R->nost = 1; goto again; }
    spill(R);
    R->why = NULL;
    if (emit(R) && upvchecks(R) && force(R)) { ckregion(R); code = finish(R); break; }
    if (R->why == NULL || (strcmp(R->why, "scratch") != 0 &&
                           (strcmp(R->why, "state") != 0 ||
                            luaJ_mutated("t2.edge.fact")))) break;
  }
 done:
  if (luaJ_statson(L)) {
    const char *k = r->fun ? "function" : "loop";
    int line = luaG_getfuncline(p, r->head);
    if (code == NULL)
      fprintf(stderr, "[jit] tier2: reject %s at pc %d (line %d): %s\n",
              k, r->head + 1, line, R->why ? R->why : "?");
    else
      fprintf(stderr, "[jit] tier2: compiled %s at pc %d-%d (line %d): "
              "%d bytes, %d nodes, %d inlined, version %d\n", k, r->head + 1,
              r->end + 1, line, (int)R->v->size, R->nnodes, R->nctx - 1,
              r->nver + 1);
  }
  for (pc = 1; code != NULL && pc < R->nctx; pc++)
    if (!luaJ_t2_adddep(L, r, R->ctx[pc].p)) code = NULL;
  if (code == NULL) {
    freever(G(L)->jit, R->v);
  }
  else {
    R->v->nmixed = R->nmixed; R->v->vn = R->vn;
    memcpy(R->v->mixed, R->mixed, sizeof(R->mixed));
    R->v->next = r->ver; r->ver = R->v; r->nver++; r->size += R->v->size;
    costadd(2, R->v->size);
    luaJ_t2_stats(G(L)->jit)->ncompiled++;
    luaJ_t2_stats(G(L)->jit)->ninlcomp += (R->nctx > 1);
    to = R->xn > 0 ? code + R->items[R->xitem].off : R->at < 0 && g ? NULL : code;
    if (first) { r->entry = code; luaJ_t2_relink(r, code); }
  }
  while (R->mem != NULL) {
    TRChunk *c = R->mem;
    R->mem = c->next;
    if (*kept == NULL && c->size <= TR_KEEP) *kept = c;
    else free(c);
  }
  free(R->items); free(R->exits); free(R->stubs);
  free(R->pool);
  return to;
}


/* the type of what the load of 'g', which missed, is about to give */
static int loadtype (CallInfo *ci, const TRGuard *g) {
  Instruction i = g->p->code[g->pc];
  StkId base = ci->func.p + 1 + g->off;
  const TValue *b = s2v(base + GETARG_B(i));
  TValue k, v;
  if (luaJ_mutated("t2.peek.type")) return TY_UNK;
  switch (GET_OPCODE(i)) {
    case OP_GETUPVAL:  /* (of the region's closure: not when inlined) */
      return tagtype(clLvalue(s2v(base - 1))->upvals[GETARG_B(i)]->v.p);
    case OP_GETI: setivalue(&k, GETARG_C(i)); break;
    case OP_GETTABUP: b = clLvalue(s2v(base - 1))->upvals[GETARG_B(i)]->v.p;
      /* FALLTHROUGH */
    case OP_GETFIELD: k = g->p->k[GETARG_C(i)]; break;
    case OP_TFORCALL:
      b = s2v(base + GETARG_A(i) + 1);
      if (!ttisinteger(s2v(base + GETARG_A(i) + 3))) return TY_UNK;
      setivalue(&k, intop(+, ivalue(s2v(base + GETARG_A(i) + 3)), 1)); break;
    default: k = *s2v(base + GETARG_C(i));
  }
  if (!ttistable(b) || tagisempty(luaH_get(hvalue(b), &k, &v))) return TY_UNK;
  return tagtype(&v);
}

/* the value of the field of 'g', if the table has it at its node, or NULL */
static const TValue *isthere (CallInfo *ci, const TRGuard *g) {
  Instruction i = g->p->code[g->pc];
  int set = (GET_OPCODE(i) == OP_SETFIELD);
  const TValue *t, *v;
  uint32_t nc;
  if (!set && GET_OPCODE(i) != OP_GETFIELD) return NULL;
  t = s2v(ci->func.p + 1 + g->fslot + (set ? 0 : GETARG_B(i) - GETARG_A(i)));
  v = ttistable(t) ? nodeof(hvalue(t), fieldkey(g->p, i), &nc) : NULL;
  return (v != NULL && nc == g->nc) ? v : NULL;
}

/* does the table of the store of 'g' have the key at its node, with a number? */
static int numthere (CallInfo *ci, const TRGuard *g) {
  const TValue *v = isthere(ci, g);
  return v != NULL && GET_OPCODE(g->p->code[g->pc]) == OP_SETFIELD && tagtype(v);
}

/* was the closure made by the function whose frame begins at 'base', and are
   the locals that it uses there still? */
static int madehere (StkId base, const LClosure *cl) {
  int i, n = 0;
  for (i = 0; i < cl->nupvalues; i++)
    if (cl->p->upvalues[i].instack) {
      if (cl->upvals[i]->v.p != s2v(base + cl->p->upvalues[i].idx)) return 0;
      n = 1;
    }
  return n;
}

/* the type of the value that 'g' failed on */
static int seentype (CallInfo *ci, const TRGuard *g) {
  return g->off >= 0 ? loadtype(ci, g) :
         tagtype(g->fslot < g->nr ? s2v(ci->func.p + 1 + g->fslot)
                 : clLvalue(s2v(ci->func.p))->upvals[g->fslot - g->nr]->v.p);
}

/* how often guard 'g' fails before the region gets a version for it.  A compile takes time
   by its size.  Checks of the value compiler wait shorter, but twice as long as in the
   version before: then a version learns from several of them */
static uint64_t worthwhile (lua_State *L, const JitT2Ref *r, const TRGuard *g) {
  uint64_t n = luaJ_threshold(L, 1), size = n * g->v->size;
  if (g->fb != FB_OWN) return size * (uint64_t)(r->nver < 3 ? r->nver : 3) / 2048;
  size = (size << (r->nver < 7 ? r->nver - 1 : 6)) >> 19;
  return size > n / 8 ? size : n / 8;
}

/* a type guard failed (all registers are in their slots; what was inlined
   has no frame yet): when it keeps failing, make a version for what it saw */
void *luaJ_h_trdeopt (lua_State *L, CallInfo *ci, TRGuard *g) {
  JitT2Ref *r = g->r;
  int ty;
  r->ndeopt++;
  if (g->n == 0) g->n0 = r->nentry;
  if (g->tried) return NULL;
  if (g->fb == FB_OWN) notefailed(ci, g);
  if (g->n++ == luaJ_threshold(L, 1) && g->fb == 0) {
    ty = seentype(ci, g);
    g->num = ((ty == TY_INT || ty == TY_FLT) && ty != g->ty);
  }
  if (g->n < worthwhile(L, r, g) ||
      g->n * 32 < r->nentry ||
      r->state != T2S_ON || (r->size >= T2_MAXCODE &&
                             !luaJ_mutated("t2.ver.cap"))) return NULL;
  g->tried = 1;
  ty = (g->fb && !luaJ_mutated("t2.fb.nohoist")) ? g->fb :
       seentype(ci, g);
  if (g->fb == FB_MT && isthere(ci, g))  /* (only the table's other keys moved) */
    g->nc = 0;
  if ((g->fb == FB_NODE && numthere(ci, g)) ||
      ((ty == TY_INT || ty == TY_FLT) && ty != g->ty && byturns(g))) ty = TY_NUM;
  if (g->fn != NULL) {
    const TValue *v = s2v(ci->func.p + 1 + g->fslot);
    if (ttisLclosure(v)) {
      g->seen = clLvalue(v)->p; ty = FB_FN;
      g->seenhere = madehere(ci->func.p + 1, clLvalue(v));
    }
  }
  g->to = costof(2, luaJ_tr_compile(L, ci, r, g, ty ? ty : TY_ANY));
  return g->to;
}

void luaJ_tr_free (struct JitState *js, JitT2Ref *r) {
  while (r->ver != NULL) {
    TRVer *v = r->ver;
    r->ver = v->next;
    freever(js, v);
  }
}

/* }====================================================== */

#endif
