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
** its source; or a SUM, the same for 'slot + constant' that is only used as
** the key of arrays, whose accesses add the constant ('addkey').  And facts
** about its value ('Facts'): a table's layout, a function, the items of a
** loop, an item of an array.  The analysis only chooses states; every edge is
** made true by explicit code (stores, guarded loads, tag checks), so its
** heuristics cannot make the code wrong.  A pc of an inner loop may have two
** nodes: one for the first iteration, one for the others, which start with
** everything the end of the loop knows (types and functions checked, a sum
** that is a float by now, dead values in registers).
**
** Passes: ANT (backward, per pc: slots used as a number before the next
** bridge or definition), ANALYZE (forward to a fixpoint), MARK (final
** routes, webs of (node, slot) sharing a register, weights), coloring
** by weight, EMIT (chains of nodes, then edge stubs and exits).
** The same function 'lower' runs in the last three.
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
#define ISCOPY(v,s)	(((v) | ST_DIRTY) == COPYOF(s))
#define SAMECOPY(v,o)	(((v) & PENDING) && ((v) | ST_DIRTY) == ((o) | ST_DIRTY))
#define TYPE(x)	((x) & 3)
typedef int State;
/* the state of a slot: function 'SRC' of 'fnk', not in memory (always dirty) */
#define ST_FNK		(1 << 25)
#define FNK(k)		(ST_FNK | ST_DIRTY | (k) << 8)
#define TR_MAXFNK	32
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

/* a fact: what a failed guard saw */
#define FB_NOHOIST	5	/* do not load the slot on edges into pc */
/* (6: the check of 'items' failed: 'hoist' 2) */
#define FB_RUNS		7	/* what the region left out at pc does run */
/* (8: the node in the code at pc is not the key's: 'hoist' 4) */
#define FB_HASH		9	/* the item at pc is in the hash part at times: 5 */
#define FB_FN		10	/* the call at pc is of the Proto 'key' at times: 6 */
/* (11: the store at pc replaces tables at times: 'hoist' 7) */
#define FB_GIVEN	12	/* not 'given': what is looked up at pc: 8 */
#define FB_NOKEY	14	/* no short string at pc at times (or an absent key): 10 */
/* (15: the metatable at pc is another one: 'hoist' 11) */
/* (16: the divisor at pc is not always the same: 'hoist' 12) */
#define MAXGIVEN	16
#define MAXFNS		8	/* functions that are inlined at one call */
typedef struct TRFb {
  const Proto *p;      /* (only compared) */
  const void *key;     /* (as well) of the field, if 'nc'; FB_FN: the Proto (it
                          lives as long as the region: 'luaJ_t2_adddep') */
  uint32_t nc;         /* the node in the code there (an inline cache), or 0 */
  int pc; short slot; short ty;
  int here;            /* FB_FN: see 'madehere'; TY_NUM: mostly a float */
} TRFb;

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
  int nfb;
  int noidea;          /* the type of operands of which nothing is known */
  int nmixed, vn;      /* the 'mixed' slots of its code, which had this length */
  short mixed[MAXMIXED];
  TRFb fb[1];          /* [nfb]: its facts */
} TRVer;

typedef struct TRGuard {
  void *to;            /* where to go on, or NULL: tier 1 (first: tr_deopt) */
  JitT2Ref *r; TRVer *v;
  struct TRGuard *next;
  const Proto *p; int pc, slot;  /* what to learn about */
  int fslot, nr;       /* the slot in the region's frame; its slots */
  int hoist;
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
#define W_DIV	16	/* as a divisor */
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
  int kind, tpc, gpc, slot, hoist, pushed, item;
  int back;  /* of a store to an array: the item after it, or -1; else 0 */
  int room;  /* for a lack of CallInfos or stack slots, maybe (NEEDROOM) */
  Snap s;
} Exit;
enum { EX_T1, EX_INTERP, EX_GUARD,
       EX_SLOW, EX_LOAD };  /* slow path of an instruction: tier 1 runs it;
                               LOAD: of a typed load, whose type is counted */

typedef struct Stub { Snap from; int node, poll, tpc, item, pop; unsigned need; } Stub;

/* facts about the value of a slot: bit i (layout i): a table with node size and
   offset 'nc' (an inline cache) of the key 'key', its value of type 'ty'; or,
   with 'ty' 0, a closure of the Proto, or the C function, 'key'; or, without
   'key', a table with floats in its array part from the index to the limit of
   the counted loop in slot 'nc'; or, with 'ty' LY_METHOD, an object whose
   method of name 'key' is the closure 'cl', given by the '__index' function
   that node 'nc' of its metatable has (see 'puremm'), if 'nc' is not 0; or,
   with LY_ITEM, a table with a value (not nil) in its array part at the key
   'slot + constant' that 'nc' says ('itemkey'); or, with LY_GLOBAL, a table
   where 'key' has the C function 'cl' (with 'key2': or a table where that has
   it), or, if 'nc' is not 0, a closure whose upvalue 'nc' - 1 has such a table;
   with LY_TPL, a table copied from the template 'key' (JitTpl), not seen by any
   other code yet; LY_INT: the integer 'key' > 0; LY_ROOM: see 'builtinroom';
   LY_CCALLS: a C function may be called from C, as TFORCALL does; LY_UPS: a
   closure with its upvalues in the slots where the closure 'key' had them ('ups');
   LY_KEY: as with a type, but with any value; LY_UPVAL: what upvalue 'nc' of the
   running function has; LY_CLASS (of ROOM): the metatable 'key2' leads to the
   function 'cl' by the name 'key', of a method or a metamethod */
typedef uint64_t Facts;
#define MAXFACTS	64
#define FACT(i)		((i) < MAXFACTS ? (Facts)1 << (i) : 0)
#define LY_METHOD	5
#define LY_ITEM		6
#define LY_GLOBAL	7
#define LY_TPL		8
#define LY_CLASS	9
#define LY_INT		10
#define LY_CCALLS	11
#define LY_UPS		12
#define LY_SELF		13	/* the running closure */
#define LY_CI		14	/* (of ROOM) a call was made: see 'room' */
#define LY_NONEW	15	/* a metatable without '__newindex'; with the name of '__gc':
			   without that and '__mode' */
#define LY_KEY		16
#define LY_UPVAL	17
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
#define LY_ROOM		25	/* (and the next ones: + depth) */
typedef struct Layout {
  uint32_t nc; int ty; const void *key, *key2; const LClosure *cl;
  int pc;              /* LY_GLOBAL, LY_METHOD: where it was looked up first */
} Layout;
#define ISTYPED(y)	((y)->key != NULL && (y)->ty != 0 && (y)->ty < LY_METHOD)
#define HASNODE(y)	(ISTYPED(y) || (y)->ty == LY_KEY)

#define ANYWAY		(~(uint64_t)0)

typedef struct TNode {
  int pc, dirty, nsucc, reach;
  int succ[MAXFNS];
  int item;            /* first item, or -1 */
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
  short arrof[NPSEUDO];           /* a slot, or -1 */
  unsigned char upvof[NPSEUDO];
  int upsrc;                      /* 'upslot1': its closure's slot */
  int upfn;                       /* may an upvalue get another function?  (set in ANALYZE) */
  char both[256];                 /* slots that turns of a loop left as integers
                                     and as floats: no edge checks their type */
  int cget, cset, cend;           /* see 'carry'; cend 0: there is none */
  int bitop, bidep;               /* see 'builtinroom' */
  int nkept, nroom;               /* values that stay in a loop, slots for them */
  int nost;                       /* none that the loop stores, too */
  int nsums, rep[NKEPT];          /* see 'keptsum': where sums are made that come again */
  int more;                       /* one more: analyze (1) or plan (2) again */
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
  int again;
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
  Facts itemf;                    /* those with LY_ITEM */
  Given given[MAXGIVEN]; int ngiven;
  unsigned need;                  /* of them, for the current edge */
  int sums;                       /* is there any ST_SUM? */
  int isint;                      /* ('def') the slot has an integer's tag */
  int isdiv;                      /* the fact LY_INT of what it defines, or -1 */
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
  unsigned char *still;           /* [nb] see 'values' */
  int nostill;                    /* its rules were too simple: 'bridge' */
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


/*
** {======================================================
** Speculation: values and types in the live frame (compile time)
** =======================================================
*/

/* the template for the NEWTABLE or SETFIELD at 'pc', or NULL */
static const JitTpl *tplof (TR *R, int pc) {
  const JitTpl *t = PI(R, pc)->tpl;
  return (t != NULL && t->more != NULL) ? t->more : t;
}

static int tagtype (const TValue *v) {
  if (v == NULL) return TY_UNK;
  return ttisinteger(v) ? TY_INT : ttisfloat(v) ? TY_FLT : TY_UNK;
}

static int tgt (TR *R, int pc, int h) {
  Ctx *c = CT(R, pc);
  if (R->retto[pc] >= 0) return R->retto[pc];
  if (pc - c->start >= c->n) return pc;  /* (padding) */
  if (h == JIT_HOLE_CONT && R->open[pc] == 3) h = JIT_HOLE_SKIP;  /* ('fusesel') */
  return c->start + luaJ_t1target(c->p, pc - c->start, h);
}

static TRFb *findfact (TRVer *v, const Proto *p, int pc, int slot, int hoist) {
  int i;
  for (i = 0; i < v->nfb; i++)
    if (v->fb[i].p == p && v->fb[i].pc == pc && v->fb[i].slot == slot &&
        (hoist ? v->fb[i].ty == FB_NOHOIST - 1 + hoist
               : v->fb[i].ty < FB_NOHOIST))
      return &v->fb[i];
  return NULL;
}

static TRFb *findfb (TR *R, int pc, int slot, int hoist) {
  Ctx *c = CT(R, pc);
  return findfact(R->v, c->p, pc - c->start, slot - c->off, hoist);
}

/* may the operator at 'pc' with result 'a' be bound to one metatable?  Not when two
   were already: classes with copies of the same operators would cost a version
   for each place */
static int onemt (TR *R, int pc, int a) {
  int i, n = 0;
  for (i = 0; i < R->v->nfb; i++) n += (R->v->fb[i].ty == FB_NOHOIST + 10);
  return n < 2 && findfb(R, pc, a, 11) == NULL;
}

/* What was seen in slot 's' as an operand of instruction 'i', which may put its
   result there too ('t[i][j]', 'x = x + y'): a slot of its own */
static int opndslot (Instruction i, int s) {
  OpCode op = GET_OPCODE(i);
  return s + ((op >= OP_GETTABLE && op <= OP_GETFIELD) ||
              (op >= OP_ADDI && op <= OP_BNOT) ? 1 << 10 : 0);
}
static TRFb *findopnd (TR *R, int pc, int s) {
  return findfb(R, pc, opndslot(R->code[pc], s), 0);
}

static const TValue *frameval (TR *R, int s) {
  if (s >= R->nr) return R->cl->upvals[s - R->nr]->v.p;
  if (R->base + s >= R->L->stack_last.p) return NULL;
  return s2v(R->base + s);
}

/* An inlined function with '...' gets its frame as 'luaT_adjustvarargs' makes
   it, after the extra arguments: its OP_VARARGPREP copies the function and the
   parameters there, and OP_VARARG copies the extra arguments, whose number is
   known ('*n' slots from '*to' on; the result is where they come from, and
   'EXTRA' says how many there are) */
#define ISVARG(R,pc)	((GET_OPCODE((R)->code[pc]) == OP_VARARG ||  \
			  GET_OPCODE((R)->code[pc]) == OP_VARARGPREP) &&  \
			 (R)->ctxof[pc] > 0)
#define PREVA(R,pc)	(ISVARG(R, pc) && GET_OPCODE((R)->code[pc]) == OP_VARARGPREP)
#define FUN0(c)		((c)->off - 1 - (c)->va)  /* where the call has it */
#define EXTRA(c)	((c)->va - 1 - (c)->p->numparams)
static int vargs (TR *R, int pc, int *to, int *n) {
  const Ctx *c = CT(R, pc);
  if (GET_OPCODE(R->code[pc]) == OP_VARARG) {
    *to = GETARG_A(R->code[pc]); *n = GETARG_C(R->code[pc]) - 1;
    if (R->ctxof[pc] == 0) *n = 256;  /* (all from A) */
    return c->off - 1 - EXTRA(c);
  }
  *to = c->off - 1; *n = 2 + c->p->numparams;  /* (and nil as the vararg table) */
  return FUN0(c);
}
/* those of them that have a value: the others get nil */
static int hasvargs (TR *R, int pc) {
  int n = CT(R, pc)->off - 1, to, k, b = vargs(R, pc, &to, &k);
  if (GET_OPCODE(R->code[pc]) == OP_VARARGPREP) return 1 + CT(R, pc)->p->numparams;
  return k < n - b ? k : n - b;
}

/* the slots the instruction at pc writes: 'lo' to 'hi' - 1 */
static int wanted (TR *R, int pc);
static inline void wrslots_ (TR *R, int pc, int *lo, int *hi) {
  Instruction i = R->code[pc];
  OpCode op = GET_OPCODE(i);
  int a = GETARG_A(i), n = (testAMode(op) != 0), lim;
  if (R->retto[pc] >= 0) n = (op == OP_JMP) ? 0 : wanted(R, pc);
  else switch (op) {
    case OP_VARARG: case OP_VARARGPREP: vargs(R, pc, &a, &n); break;
    case OP_CALL: n = 256;  /* all from A */
      if (R->ipair[pc]) { a += 2; n = 2; }  /* ('lowipcall' writes A too) */
      break;
    case OP_TFORCALL: a += 3; n = R->ipair[pc] ? 2 : 256; break;
    case OP_SELF: n = 2; break;
    case OP_LOADNIL: n = GETARG_B(i) + 1; break;
    case OP_FORLOOP: case OP_FORPREP: n = 3; break;
    case OP_TESTSET: n = 1; break;
    case OP_SETUPVAL: a = R->nr; n = 256; break;  /* any upvalue */
    case OP_SETTABUP: case OP_SETTABLE: case OP_SETI: case OP_SETFIELD:
    case OP_JMP: case OP_EXTRAARG: case OP_SETLIST: n = 0; break;
    default: break;
  }
  if (n == 0) a = 0;  /* (A may be no slot) */
  lim = R->nf ? R->nf : R->nr;
  *lo = a; *hi = (a < lim && a + n > lim) ? lim : a + n;
}
static void wrslots (TR *R, int pc, int *lo, int *hi) {
  if (R->wr == NULL) wrslots_(R, pc, lo, hi);
  else { *lo = R->wr[pc][0]; *hi = R->wr[pc][1]; }
}

#define CST(R,pc)	(R->cst[pc] != JIT_ST_NONE ? R->cst[pc] : PI(R, pc)->st)
static const TValue *specdef (TR *R, int pc, int depth, int *ty);
static VObj *vguess (TR *R, const TValue *v);
static int vfield (const VObj *o, const TString *k, lua_Integer i);
static int builtin (TR *R, int pc, int depth);

/* the instruction that calls the '__index' or '__newindex' function 'c', and
   the slot of the object there */
#define ISMM(c)	((c)->mm && (c)->at == (c)->callpc)  /* (not by its tail call) */
#define MMCALL(R,c)	((R)->code[(c)->callpc])
/* arguments that the CALL at 'pc' gives the inlined 'c'; it gets nil for others */
#define NARGS(R,c)	((c)->mm && (c)->at == (c)->callpc ? 255 : \
			 GETARG_B((R)->code[(c)->at]) - 1)
/* the slot for the '__call' function that the CALL at 'pc' finds */
#define CMSLOT(R,pc)	(GETARG_A((R)->code[pc]) + GETARG_B((R)->code[pc]) + 1)
#define ISMMSET(i)	(GET_OPCODE(i) == OP_SETFIELD || GET_OPCODE(i) == OP_SETTABLE)
#define ISCMP(i)	(GET_OPCODE(i) >= OP_EQ && GET_OPCODE(i) <= OP_LE)
#define ISITER(i)	(GET_OPCODE(i) == OP_TFORCALL)  /* (an iterator's: 'mm' too) */
/* an operator: with one operand; its operands' slots (of a CONCAT: of two values) */
#define ISUN(i)	(GET_OPCODE(i) == OP_UNM || GET_OPCODE(i) == OP_LEN)
#define OPER1(i)	(ISCMP(i) || GET_OPCODE(i) == OP_CONCAT ? GETARG_A(i) : GETARG_B(i))
#define OPER2(i)	(GET_OPCODE(i) == OP_CONCAT ? GETARG_A(i) + 1 : \
			 ISCMP(i) || ISUN(i) ? GETARG_B(i) : GETARG_C(i))
/* does it look for a key? */
#define ISINDEX(i)	(GET_OPCODE(i) == OP_SELF || GET_OPCODE(i) == OP_GETFIELD || \
			 GET_OPCODE(i) == OP_GETTABLE || ISMMSET(i))
#define MMOBJ(i)	(ISMMSET(i) ? GETARG_A(i) : GETARG_B(i))
#define MMKEY(i)	(ISMMSET(i) ? GETARG_B(i) : GETARG_C(i))
/* is the key in a slot? */
#define MMREGK(i)	(GET_OPCODE(i) == OP_GETTABLE || GET_OPCODE(i) == OP_SETTABLE)

/* the return of an inlined function ('retto'): a MOVE of B to A and the C - 1
   values after them, and nil for the others that are wanted ('n' in all); a
   LOADNIL of all of them; or a JMP */
#define ISBOOL(op)	((op) >= OP_LOADFALSE && (op) <= OP_LOADTRUE)
static int wanted (TR *R, int pc) {
  Ctx *c = CT(R, pc);
  if (ISITER(MMCALL(R, c))) return GETARG_C(MMCALL(R, c));
  return c->mm ? !ISMMSET(MMCALL(R, c)) : GETARG_C(MMCALL(R, c)) - 1;
}

/* one more function for the call that 'trycall' is at */
static void addfn (TR *R, Proto *p, LClosure *cl, int here) {
  int k;
  if (R->nfn > MAXFNS) return;
  for (k = 0; k < R->nfn; k++)
    if (R->fn[k].p == p) {
      if (R->fn[k].cl == NULL) R->fn[k].here = here;
      return;
    }
  if (k < MAXFNS) { R->fn[k].p = p; R->fn[k].cl = cl; R->fn[k].here = here; }
  R->nfn = k + 1;  /* (more than MAXFNS: too many) */
}

/* those that failed guards of the CALL or SELF at 'pc' saw */
static void seenfns (TR *R, int pc) {
  const TRFb *b;
  for (b = R->v->fb; b < R->v->fb + R->v->nfb; b++)
    if (b->ty == FB_FN && b->p == CT(R, pc)->p && b->pc == pc - CT(R, pc)->start)
      addfn(R, (Proto *)(uintptr_t)b->key, NULL, b->here);
}

/* the first key or value that 'next' finds in table 't', or NULL */
static const TValue *firstof (const TValue *t, int key, TRSpec *buf) {
  Table *h;
  unsigned i;
  buf->mixed = NULL;
  if (t == NULL || !ttistable(t)) return NULL;
  h = hvalue(t);
  for (i = 0; i < h->asize && tagisempty(*getArrTag(h, i)); ) i++;
  if (i < h->asize) {
    if (key) { setivalue(&buf->v, i + 1); }
    else farr2val(h, i, *getArrTag(h, i), &buf->v);
    return &buf->v;
  }
  for (i = 0; i < sizenode(h); i++) {
    const Node *n = gnode(h, i);
    if (isempty(gval(n))) continue;
    if (!key) return gval(n);
    buf->v.value_ = keyval(n); settt_(&buf->v, keytt(n));
    return &buf->v;
  }
  return NULL;
}

/* the value slot 's' probably has when 'pc' runs, or NULL ('*ty': its
   type when only that is known) */
static const TValue *specval (TR *R, int pc, int s, int depth, int *ty) {
  int q, lo, hi, first = R->ctxof[pc] ? CT(R, pc)->start : R->h;
  const TRFb *f = findopnd(R, pc, s);
  *ty = TY_UNK;
  if (depth > 6) return NULL;
  if (f != NULL && f->slot >= 1 << 10) { *ty = f->ty; return NULL; }
  for (q = pc - 1; q >= first; q--) {
    OpCode op = GET_OPCODE(R->code[q]);
    if (s == GETARG_A(R->code[q]) - 1 && R->inl[q] && R->ctx[R->inl[q]].pcall &&
        !R->cold[q]) { *ty = TY_ANY; return NULL; }  /* ('true') */
    if (s < GETARG_A(R->code[q]) && op != OP_TFORPREP && op != OP_VARARG &&
        op != OP_VARARGPREP) continue;  /* (what the others write is from A on) */
    wrslots(R, q, &lo, &hi);
    if ((s < lo || s >= hi) && op != OP_TFORPREP) continue;
    if (R->ctxof[q] != R->ctxof[pc] || R->cold[q] || R->retto[q] >= 0) continue;
    if (op == OP_TFORPREP && (lo = tgt(R, q, JIT_HOLE_TARGET), R->ipair[lo])) {
      hi = GETARG_A(R->code[q]) + 3;  /* the variables of a loop over 'ipairs' */
      if (R->ipair[lo] == 2 && (s == hi || s == hi + 1))
        return firstof(specval(R, q, hi - 2, depth + 1, ty), s == hi,
                       &R->specbuf[depth]);
      if (s == hi) { *ty = TY_INT; return NULL; }
      if (s == hi - 2) continue;  /* (as 'ipairs' gave it) */
      if (s == hi + 1) { q = lo; op = OP_TFORCALL; }
    }
    else if (op == OP_TFORPREP && R->inl[lo] &&
             (hi = s - GETARG_A(R->code[lo]) - 3) >= 0 &&
             hi < GETARG_C(R->code[lo])) { q = lo; op = OP_TFORCALL; }
    wrslots(R, q, &lo, &hi);
    if (s >= lo && s < hi) {
      const TValue *v;
      if (ISVARG(R, q))
        return s - lo >= hasvargs(R, q) ? NULL :
               specval(R, q, vargs(R, q, &lo, &hi) + s - lo, depth, ty);
      if (op == OP_FORPREP) {  /* the loop's type: that of its start */
        v = specval(R, q, GETARG_A(R->code[q]), depth + 1, ty);
        if (*ty == TY_UNK) *ty = tagtype(v);
        if (*ty == TY_UNK) *ty = TY_INT;
        return NULL;
      }
      if (op == OP_SELF && s == GETARG_A(R->code[q]) + 1)
        return specval(R, q, GETARG_B(R->code[q]), depth + 1, ty);
      if (findfb(R, q, s, 0) != NULL) {  /* seen: of several, it may be a table */
        int seen = findfb(R, q, s, 0)->ty;
        v = (seen == TY_ANY) ? specdef(R, q, depth + 1, ty) : NULL;
        *ty = seen;
        return (v != NULL && ttistable(v) && vguess(R, v) == NULL) ? v : NULL;
      }
      if (op == OP_CALL) {  /* of what a builtin gives */
        int m = builtin(R, q, depth + 1), a = GETARG_A(R->code[q]) + 1;
        if (m == MO_ASSERT) return specval(R, q, s + 1, depth + 1, ty);
        if (ISTYPEF(m)) { *ty = TY_ANY; return NULL; }
        if (m == MO_SETMT) {
          const TValue *mt = specval(R, q, a + 1, depth + 1, ty);
          VObj *o;
          v = specval(R, q, a, depth, ty);
          if ((o = vguess(R, v)) != NULL)
            o->t.metatable = (mt && ttistable(mt)) ? hvalue(mt) : NULL;
          return v;
        }
        if (m == MO_FLOOR || m == MO_CEIL || m == MO_BYTE) { *ty = TY_INT; return NULL; }
        if (m == MO_SQRT || m >= MO_EXP) { *ty = TY_FLT; return NULL; }
        if (m == MO_SUB) { *ty = TY_ANY; return NULL; }
        if ((CST(R, q) == JIT_ST_CALL__isel || CST(R, q) == JIT_ST_CALL__isel0) &&
            GETARG_B(R->code[q]) > 1) {  /* 'select': of the one it gives */
          int n = GETARG_B(R->code[q]) - 2, k = q - 1;
          Instruction i;
          while (k > CT(R, q)->start && GETARG_A(R->code[k]) != a) k--;
          i = R->code[k];
          if (GET_OPCODE(i) == OP_LOADK) { *ty = TY_INT; return NULL; }
          k = (GET_OPCODE(i) == OP_LOADI) ? GETARG_sBx(i) : 1;
          if (k < 0) k += n + 1;
          return (k < 1 || k > n) ? NULL : specval(R, q, a + k, depth + 1, ty);
        }
        if (m != MO_NONE) {  /* (as its first operand) */
          int t2, k = GETARG_B(R->code[q]) - 1;
          v = specval(R, q, a, depth + 1, ty);
          if (*ty == TY_UNK) *ty = tagtype(v);
          while ((m == MO_MIN || m == MO_MAX) && --k > 0) {
            v = specval(R, q, a + k, depth + 1, &t2);
            if (t2 == TY_UNK) t2 = tagtype(v);
            if (*ty != TY_UNK && t2 != TY_UNK && t2 != *ty)
              *ty = (t2 == TY_ANY || *ty == TY_ANY) ? TY_ANY : TY_NUM;
          }
          return NULL;
        }
      }
      if (R->inl[q] && s > lo && (op == OP_CALL || op == OP_TFORCALL)) {
        hi = R->ctx[R->inl[q]].ret;  /* one of several results */
        if (hi < 0 || GET_OPCODE(R->code[hi]) != OP_MOVE ||
            s - lo >= GETARG_C(R->code[hi])) return NULL;
        return specval(R, hi, GETARG_B(R->code[hi]) + s - lo, depth + 1, ty);
      }
      v = specdef(R, q, depth + 1, ty);
      if (findfb(R, q, s, 6) != NULL) {  /* several methods */
        if (v != NULL && ttisLclosure(v)) addfn(R, clLvalue(v)->p, clLvalue(v), 0);
        seenfns(R, q);
        return NULL;
      }
      if (v != NULL || *ty != TY_UNK || op == OP_CLOSURE) return v;
      break;
    }
  }
  if (R->ctxof[pc] > 0) {  /* a parameter: the caller's argument */
    Ctx *c = CT(R, pc);
    if (s < FUN0(c)) return specval(R, c->at, s, depth, ty);
    if (c->cm && s-- == FUN0(c)) return NULL;
    if (s + c->cm >= c->off + c->p->numparams) return NULL;
    if (s + c->cm - c->off >= NARGS(R, c)) return &G(R->L)->nilvalue;
    if (ISMM(c) && ISITER(MMCALL(R, c)))
      s = GETARG_A(MMCALL(R, c)) + (s == c->off ? 1 : 3);
    else if (ISMM(c) && ISINDEX(MMCALL(R, c))) {
      Instruction i = MMCALL(R, c);
      if (s == c->off + 1 && MMREGK(i))
        return specval(R, c->callpc, MMKEY(i), depth + 1, ty);
      if (s != c->off && (s == c->off + 1 || GETARG_k(i)))
        return &KT(R, c->callpc)[s == c->off + 1 ? MMKEY(i) : GETARG_C(i)];
      s = (s == c->off) ? MMOBJ(i) : GETARG_C(i);
    }
    else if (c->at != c->callpc)
      return specval(R, c->at, s - FUN0(c) + GETARG_A(R->code[c->at]),
                     depth + 1, ty);
    else if (c->mm) {  /* an operator: its other operand may be a constant */
      Instruction i = MMCALL(R, c), mm = R->code[c->callpc + 1];
      int isk = c->skip && GET_OPCODE(mm) != OP_MMBIN;
      if (isk && (s == c->off) == GETARG_k(mm)) {
        if (GET_OPCODE(mm) == OP_MMBINK) return &KT(R, c->callpc)[GETARG_B(mm)];
        *ty = TY_INT; return NULL;
      }
      s = (isk || s == c->off) ? OPER1(i) : OPER2(i);
    }
    return specval(R, c->callpc, s, depth + 1, ty);
  }
  return frameval(R, s);
}

/* is the TFORCALL at 'pc' of a loop over 'ipairs'?  (And the call before it,
   if it is here, that of 'ipairs' with one argument.)  2: with 'next' */
static int isipairs (TR *R, int pc) {
  int q, a = GETARG_A(R->code[pc]), ty, d;
  const TValue *v;
  if (GETARG_C(R->code[pc]) > 2 || findfb(R, pc, a, 3) != NULL) return 0;
  for (q = pc - 1; q > R->h; q--)
    if (GET_OPCODE(R->code[q]) == OP_TFORPREP &&
        tgt(R, q, JIT_HOLE_TARGET) == pc) {
      Instruction i = R->code[--q];
      if (GET_OPCODE(i) != OP_CALL || GETARG_A(i) != a || GETARG_B(i) != 2 ||
          (v = specval(R, q, a, 0, &ty)) == NULL || !ttislcf(v)) return 0;
      ty = (fvalue(v) == luaJ_ipairs) ? 1 :
           2 * (fvalue(v) == luaJ_pairs && R->ctxof[pc] == 0);
      v = (ty == 2) ? specval(R, q, a + 1, 0, &d) : NULL;
      if (v != NULL && ttistable(v) && hvalue(v)->metatable != NULL) return ty;
      if (findfb(R, q, a, 3) == NULL) R->ipair[q] = (unsigned char)ty;
      else if (ty == 1) return 0;  /* ('pairs' may just find a metatable) */
      return ty;
    }
  v = frameval(R, a);
  return v == NULL || !ttislcf(v) ? 0 : fvalue(v) == luaJ_ipairsaux ? 1 :
         2 * (fvalue(v) == luaJ_next && R->ctxof[pc] == 0);
}

/* t[k], 'k' a short string, through tables in '__index' */
static const TValue *tabget (TR *R, const TValue *t, const TValue *k) {
  int lvl;
  for (lvl = 0; lvl < 10 && t != NULL && ttistable(t); lvl++) {
    Table *mt = hvalue(t)->metatable;
    const TValue *v = luaH_Hgetshortstr(hvalue(t), tsvalue(k));
    if (!isempty(v)) return v;
    t = mt ? luaH_Hgetshortstr(mt, G(R->L)->tmname[TM_INDEX]) : NULL;
  }
  return NULL;
}

/* t[k], or the first value of the array */
static const TValue *arrval (const TValue *t, lua_Integer k, TRSpec *buf) {
  Table *h;
  unsigned i;
  if (t == NULL || !ttistable(t)) return NULL;
  h = hvalue(t);
  if (l_castS2U(k) - 1u >= h->asize) k = 1;
  if (h->asize == 0 || tagisempty(*getArrTag(h, k - 1))) return NULL;
  farr2val(h, k - 1, *getArrTag(h, k - 1), &buf->v);
  buf->mixed = NULL;
  for (i = 0; ttistable(&buf->v) && i < 4 && i < h->asize; i++)
    if (*getArrTag(h, i) == ctb(LUA_VTABLE) &&
        gco2t(getArrVal(h, i)->gc)->metatable != hvalue(&buf->v)->metatable)
      buf->mixed = h;
  if (ttisLclosure(&buf->v) && h->asize > 1 &&
      *getArrTag(h, k == 1) == ctb(LUA_VLCL)) buf->mixed = h;
  return &buf->v;
}

/* the value of field 'j' of a table that is not created */
static const TValue *vfieldval (TR *R, const VObj *o, int j, int depth, int *ty) {
  if (j < 0) return NULL;
  return o->from[j] < 0 ? &KT(R, o->at[j])[-1 - o->from[j]]
                        : specval(R, o->at[j], o->from[j], depth, ty);
}

/* the upvalue B, or what it may be: of an inlined function only the Proto may
   be known, and of its upvalues that most are the table of globals */
static const TValue *upval (TR *R, int pc) {
  const LClosure *cl = CT(R, pc)->cl;
  if (cl != NULL) return cl->upvals[GETARG_B(R->code[pc])]->v.p;
  return GET_OPCODE(R->code[pc]) == OP_GETUPVAL ? NULL :
         &R->globals;
}

/* the methods 'k' that the first objects in the array of 'h' have ('trycall');
   without 'k': the functions there */
static void methods (TR *R, Table *h, const TValue *k) {
  unsigned i;
  for (i = 0; i < 2 * MAXFNS && i < h->asize; i++) {
    const TValue *v;
    TValue t;
    if (*getArrTag(h, i) != ctb(k ? LUA_VTABLE : LUA_VLCL)) continue;
    farr2val(h, i, *getArrTag(h, i), &t);
    if ((v = k ? tabget(R, &t, k) : &t) != NULL && ttisLclosure(v))
      addfn(R, clLvalue(v)->p, clLvalue(v), 0);
  }
}

/* the value the instruction at 'pc' probably defines (its R[A]) */
static const TValue *specdef (TR *R, int pc, int depth, int *ty) {
  Instruction i = R->code[pc];
  const TValue *t, *k;
  const VObj *o;
  int d;
  *ty = TY_UNK;
  if (depth > 6) return NULL;
  if (R->inl[pc] && GET_OPCODE(i) != OP_SELF && GET_OPCODE(i) != OP_GETFIELD) {
    d = R->ctx[R->inl[pc]].ret;  /* what the inlined function returns */
    if (d < 0 || GET_OPCODE(R->code[d]) != OP_MOVE) return NULL;
    t = specval(R, d, GETARG_B(R->code[d]), depth - 1, ty);
    if (*ty == TY_NUM) *ty = TY_UNK;  /* (what the slot had last says more) */
    return t;
  }
  switch (GET_OPCODE(i)) {
    case OP_MOVE: return specval(R, pc, GETARG_B(i), depth, ty);
    case OP_CLOSURE:  /* (made here, for a call: 'upslots') */
      addfn(R, CT(R, pc)->p->p[GETARG_Bx(i)], NULL, R->ctxof[pc] == 0);
      return NULL;
    case OP_GETUPVAL: return upval(R, pc);
    case OP_GETTABUP: return tabget(R, upval(R, pc), &KT(R, pc)[GETARG_C(i)]);
    case OP_SELF: case OP_GETFIELD:
      if (R->inl[pc]) {  /* what the '__index' function gives */
        d = R->ctx[R->inl[pc]].ret;
        return (d < 0 || GET_OPCODE(R->code[d]) != OP_MOVE) ? NULL :
               specval(R, d, GETARG_B(R->code[d]), depth + 1, ty);
      }
      t = specval(R, pc, GETARG_B(i), depth, &d);
      for (d = 0; d < 8 && GET_OPCODE(i) == OP_SELF; d++)  /* (any method) */
        if (t == &R->specbuf[d].v && R->specbuf[d].mixed != NULL) {
          methods(R, R->specbuf[d].mixed, &KT(R, pc)[GETARG_C(i)]);
          return NULL;
        }
      if ((o = vguess(R, t)) != NULL &&
          (d = vfield(o, tsvalue(&KT(R, pc)[GETARG_C(i)]), 0)) >= 0)
        return vfieldval(R, o, d, depth, ty);
      if (GET_OPCODE(i) == OP_SELF && t != NULL && ttisstring(t) &&
          G(R->L)->mt[LUA_TSTRING] != NULL)
        t = luaH_Hgetshortstr(G(R->L)->mt[LUA_TSTRING], G(R->L)->tmname[TM_INDEX]);
      return tabget(R, t, &KT(R, pc)[GETARG_C(i)]);
    case OP_GETI:
      t = specval(R, pc, GETARG_B(i), depth, &d);
      if ((o = vguess(R, t)) != NULL)
        return vfieldval(R, o, vfield(o, NULL, GETARG_C(i)), depth, ty);
      t = arrval(t, GETARG_C(i), &R->specbuf[depth]);
      if (t != NULL && ttisLclosure(t)) R->specbuf[depth].mixed = NULL;
      return t;
    case OP_NEWTABLE:
      for (d = 0; d < NGUESS(R); d++) if (R->vo[d].pc == pc) return &R->vo[d].tv;
      return NULL;
    case OP_GETTABLE:
      t = specval(R, pc, GETARG_B(i), depth, &d);
      k = specval(R, pc, GETARG_C(i), depth, &d);
      if (k != NULL && ttisshrstring(k)) return tabget(R, t, k);
      return arrval(t, (k != NULL && ttisinteger(k)) ? ivalue(k) : 1,
                    &R->specbuf[depth]);
    case OP_TFORCALL:  /* (of 'ipairs': the second variable) */
      t = R->ipair[pc] == 1 ? specval(R, pc, GETARG_A(i) + 1, depth, &d) : NULL;
      if ((o = vguess(R, t)) != NULL)
        return vfieldval(R, o, vfield(o, NULL, 1), depth, ty);
      return arrval(t, 1, &R->specbuf[depth]);
    case OP_LOADI: case OP_LEN: *ty = TY_INT; return NULL;
    case OP_LOADF: *ty = TY_FLT; return NULL;
    case OP_LOADK: return &KT(R, pc)[GETARG_Bx(i)];
    case OP_DIV: case OP_DIVK: case OP_POW: case OP_POWK:
      *ty = TY_FLT; return NULL;
    case OP_ADDK: case OP_SUBK: case OP_MULK: case OP_ADDI: case OP_MODK:
    case OP_IDIVK: case OP_UNM:
      t = specval(R, pc, GETARG_B(i), depth, &d);
      if (GET_OPCODE(i) != OP_ADDI && GET_OPCODE(i) != OP_UNM && d != TY_ANY &&
          ttisfloat(&KT(R, pc)[GETARG_C(i)])) { *ty = TY_FLT; return NULL; }
      *ty = d ? d : tagtype(t);
      return NULL;
    case OP_ADD: case OP_SUB: case OP_MUL: case OP_MOD: case OP_IDIV: {
      int d2;
      t = specval(R, pc, GETARG_B(i), depth, &d);
      if (d == 0) d = tagtype(t);
      t = specval(R, pc, GETARG_C(i), depth, &d2);
      if (d2 == 0) d2 = tagtype(t);
      *ty = (d == TY_FLT || d2 == TY_FLT) ? TY_FLT
          : (d == TY_ANY || d2 == TY_ANY) ? TY_UNK
          : (d == TY_NUM || d2 == TY_NUM) ? TY_NUM : (d && d2) ? TY_INT : 0;
      return NULL;
    }
    default: return NULL;
  }
}

/* What is guessed of slot 's' at 'pc' is the same as long as the code and the
   frame are: each pass asks again.  The last answer for some hash of the
   question is kept. */
#define MEMO	2048
typedef struct TRMemo { uint32_t key; int v; } TRMemo;
static int memo (TR *R, int (*f) (TR *R, int pc, int s), uint32_t what,
                 int pc, int s) {
  uint32_t k = ((uint32_t)pc << 10 | (uint32_t)s << 2 | what) + 1;
  TRMemo *m;
  if (R->memo == NULL) return f(R, pc, s);
  m = &R->memo[k * 2654435761u >> 21];
  if (m->key != k) { m->v = f(R, pc, s); m->key = k; }
  return m->v;
}

/* the type to expect in slot 's' (in memory) when 'pc' uses it as a
   number: INT or FLT, or ANY when it is no number or has several types */
static int guessn_ (TR *R, int pc, int s) {
  const TRFb *f = findopnd(R, pc, s);
  Instruction i = R->code[pc];
  const TValue *v;
  int ty;
  if (f != NULL) return f->ty;
  if (GET_OPCODE(i) >= OP_ADD && GET_OPCODE(i) <= OP_DIV &&  /* as the other one */
      (f = findopnd(R, pc, GETARG_B(i) + GETARG_C(i) - s)) != NULL &&
      f->ty == TY_NUM) return TY_NUM;
  v = specval(R, pc, s, 0, &ty);
  if (ty != TY_UNK) return ty;
  ty = tagtype(v);
  if (ty != TY_UNK) return ty;
  if (v != NULL && ttisstring(v)) return TY_ANY;
  switch (GET_OPCODE(R->code[pc])) {  /* no idea ('newver' learns) */
    case OP_DIV: case OP_DIVK: return TY_FLT;
    case OP_EQ: case OP_EQK: case OP_EQI: return TY_ANY;
    case OP_GETTABLE:  /* (a table without an array part has other keys) */
      v = specval(R, pc, GETARG_B(R->code[pc]), 0, &ty);
      return (v != NULL && ttistable(v) && hvalue(v)->asize == 0 &&
              !isdummy(hvalue(v))) ? TY_ANY : TY_INT;
    case OP_ADDK: case OP_SUBK: case OP_MULK:
      if (ttisfloat(&KT(R, pc)[GETARG_C(R->code[pc])])) return TY_FLT;
      /* FALLTHROUGH */
    case OP_ADDI: case OP_ADD: case OP_SUB: case OP_MUL: case OP_UNM:
    case OP_LT: case OP_LE: case OP_LTI: case OP_LEI: case OP_GTI: case OP_GEI:
      return R->v->noidea ? R->v->noidea : TY_INT;
    default: return TY_INT;
  }
}
static int guessn (TR *R, int pc, int s) { return memo(R, guessn_, 0, pc, s); }

static int homefield (TR *R, int s);
static int tohome (TR *R, int a);
/* the type an operand has or would be guessed to have */
static int peekn (TR *R, int pc, int s) {
  int ty = TYPE(R->cur[srcof(R, s)]);
  return ty ? ty : guessn(R, pc, s);
}
static int peek (TR *R, int s) {
  int ty = peekn(R, R->pc, s);
  return ty == TY_NUM ? TY_ANY : ty;
}

/* does what 'pc' computes go to slot 's', maybe with others ('x, y = x + a, y + b')? */
static int issum (TR *R, int pc, int s) {
  int q, a = GETARG_A(R->code[pc]);
  if (a == s) return 1;
  for (q = pc + 1; q < pc + 16 && q < R->vn; q++) {
    Instruction i = R->code[q];
    if (GET_OPCODE(i) == OP_MOVE && GETARG_B(i) == a) return GETARG_A(i) == s;
  }
  return 0;
}

/* does operand 'o' have an integer or a float, and 'x' a float?  A field of a
   variable's virtual table ('newhome') often starts as 0 */
static int isnum (TR *R, int pc, const Opnd *o, const Opnd *x) {
  int s = o->isk ? 0 : srcof(R, o->slot), ty = o->isk ? 0 : peekn(R, pc, o->slot);
  if ((ty != TY_FLT && ty != TY_INT) || TYPE(R->cur[s]) != TY_UNK ||
      !(homefield(R, s) || (ty == TY_INT && issum(R, pc, o->slot))) ||
      !ISADDMUL(GET_OPCODE(R->code[pc])))
    return ty == TY_NUM;
  return x->isk ? x->ty == TY_FLT : TYPE(R->cur[srcof(R, x->slot)]) == TY_FLT;
}

/* expected type of the value the instruction at 'pc' puts in slot 'a'. */
static int guessdef_ (TR *R, int pc, int a) {
  const TRFb *f = findfb(R, pc, a, 0);
  const TValue *v;
  int ty;
  if (f != NULL) ty = f->ty;
  else {
    v = specdef(R, pc, 0, &ty);
    if (ty == TY_UNK) ty = tagtype(v);
  }
  return ty == TY_UNK ? TY_ANY : ty;
}
static int guessdef (TR *R, int pc, int a) { return memo(R, guessdef_, 1, pc, a); }

static int guesstab_ (TR *R, int pc, int s) {
  const TValue *v;
  int ty;
  if (findopnd(R, pc, s)) return 0;
  v = specval(R, pc, s, 0, &ty);
  return v != NULL && ttistable(v);
}
static int guesstab (TR *R, int pc, int s) { return memo(R, guesstab_, 2, pc, s); }

/* the typed result to compute for the load at 'pc' into slot 'a': INT,
   FLT, TAB, or 0 for any value into the slot */
static int desttype (TR *R, int pc, int a) {
  int w = AOUT(R, pc)[a], ty = TY_ANY;
  if (w & W_NUM) ty = guessdef(R, pc, a);
  if (ty == TY_NUM) return 0;
  if (ty != TY_ANY) return ty;
  if ((w & W_TAB) && findfb(R, pc, a, 0) == NULL) {
    const TValue *v = specdef(R, pc, 0, &ty);
    if (v != NULL && ttistable(v)) return TY_TAB;
  }
  return 0;
}

/* }====================================================== */


/*
** {======================================================
** Plans: which kind of code an instruction gets (types permitting)
** =======================================================
*/

enum { P_BRIDGE, P_TM, P_ARITH, P_UNM, P_CMP, P_MOVE, P_LOADN, P_GET, P_SET,
       P_GETFIELD, P_SETFIELD, P_GETUPV, P_SETUPV, P_FORLOOP, P_MATH,
       P_JMP, P_INLINE, P_RET, P_COLD, P_ASSERT, P_GETGLOB,
       P_MIXMM, P_TFORLOOP, P_IPAIRS, P_IPCALL, P_CLOSE, P_NEWT, P_FORPREP, P_PAIRS,
       P_NEW, P_SETMT, P_TYPE, P_VARG, P_GETKEY };

/* the stencil of a name, by a format with %c, %s and %d (of -9 to 99) only:
   'vsnprintf' took a tenth of the time to compile a region */
static int stidx (const char *fmt, ...) __attribute__((format(printf, 1, 2)));
static int stidx (const char *fmt, ...) {
  char buf[64], *b = buf;
  va_list ap;
  va_start(ap, fmt);
  for (; *fmt; fmt++) {
    lua_assert(b < buf + sizeof(buf) - 32);
    if (*fmt != '%') *b++ = *fmt;
    else if (*++fmt == 'c') *b++ = (char)va_arg(ap, int);
    else if (*fmt == 's') {
      const char *t = va_arg(ap, const char *);
      while (*t) *b++ = *t++;
    }
    else {
      int d = va_arg(ap, int);
      lua_assert(*fmt == 'd' && -10 < d && d < 100);
      if (d < 0) { *b++ = '-'; d = -d; }
      if (d > 9) *b++ = (char)('0' + d / 10);
      *b++ = (char)('0' + d % 10);
    }
  }
  va_end(ap);
  *b = '\0';
  return luaJ_findstencil(buf);
}

/* did 'upslots' make the access to an upvalue at 'pc' one to a slot? */
static int wasupv (TR *R, int pc) {
  Ctx *c = CT(R, pc);
  OpCode op = GET_OPCODE(R->code[pc]);
  return c->nups != 0 && (op == OP_GETFIELD || op == OP_SETFIELD) &&
         op != GET_OPCODE(c->p->code[pc - c->start]);
}

/* the register-preserving copy of the tier-1 stencil of 'pc', or -1 */
static int tmst (TR *R, int pc) {
  OpCode op = GET_OPCODE(R->code[pc]);
  if (wasupv(R, pc))
    return stidx(op == OP_GETFIELD ? "tm_GETFIELD" : GETARG_k(R->code[pc]) ?
                 "tm_SETFIELD__k" : "tm_SETFIELD");
  if (R->ctxof[pc] > 0 && (op == OP_GETUPVAL || op == OP_SETUPVAL ||
                           op == OP_GETTABUP || op == OP_SETTABUP))
    return -1;  /* (they use the running closure) */
  if (op == OP_CALL && (GETARG_B(R->code[pc]) == 0 ||
      (GETARG_C(R->code[pc]) == 0 && luaJ_intr_many(CST(R, pc))))) return -1;
  if (op == OP_GETTABLE && R->open[pc]) return JIT_ST_tm_GETTABLE__chain;
  if (op == OP_SETLIST && GETARG_vB(R->code[pc]) == 0) return -1;
  if (R->cst[pc] == JIT_ST_tm_CALL__lib) return R->cst[pc];
  if (CST(R, pc) == JIT_ST_CALL__isel0) return JIT_ST_tm_CALL__isel;  /* ('...'
                                          inlined: so many arguments) */
  return stidx("tm_%s", luaJ_stencilname(CST(R, pc)));
}
/* does it have one for the library function called at 'pc'? */
static int tmintr (TR *R, int pc) {
  return R->open[pc] >= 2 || R->cst[pc] == JIT_ST_tm_CALL__lib ||
         (luaJ_intr_cfn(CST(R, pc)) != NULL && tmst(R, pc) >= 0);
}
/* the function that its stencil 'st' takes for granted, or NULL */
static lua_CFunction tmcfn (TR *R, int pc, int st) {
  return st == JIT_ST_tm_CALL__itype || st == JIT_ST_tm_CALL__random0 ||
         st == JIT_ST_tm_CALL__random1 || st == JIT_ST_tm_CALL__random2 ||
         st == JIT_ST_tm_CALL__lib ? NULL : luaJ_intr_cfn(CST(R, pc));
}
/* the type of what tier 1's stencil 'st' gives at 'pc', or 0 */
static int tmtype (const TR *R, int pc, int st) {
  Instruction i = R->code[pc];
  switch (GET_OPCODE(i)) {
    case OP_LEN: case OP_LOADI: return TY_INT;
    case OP_LOADF: return TY_FLT;
    case OP_LOADK: return tagtype(&KT(R, pc)[GETARG_Bx(i)]);
    default:
      return st == JIT_ST_tm_CALL__len || st == JIT_ST_tm_CALL__random1 ||
             st == JIT_ST_tm_CALL__random2 ? TY_INT :
             st == JIT_ST_tm_CALL__random0 ? TY_FLT : 0;
  }
}
/* the C function that the call at 'pc' is expected to have */
static lua_CFunction calledc (TR *R, int pc) {
  int ty;
  const TValue *v = specval(R, pc, GETARG_A(R->code[pc]), 0, &ty);
  return v == NULL ? NULL : ttislcf(v) ? fvalue(v) :
         ttisCclosure(v) ? clCvalue(v)->f : NULL;
}

/* does the 'string.find' at 'pc' look for a text, not for a pattern? */
static int findstext (TR *R, int pc) {
  Instruction i = R->code[pc];
  int ty;
  const TValue *v = GETARG_B(i) < 3 ? NULL : specval(R, pc, GETARG_A(i) + 2, 0, &ty);
  return (GETARG_B(i) == 5 && GET_OPCODE(R->code[pc - 1]) == OP_LOADTRUE) ||
         (v != NULL && ttisstring(v) && luaJ_istext(tsvalue(v)));
}
/* does the call at 'pc' change items, with its copy? */
static int setsitem (TR *R, int pc) {
  int st = tmst(R, pc), kind;
  return st == JIT_ST_tm_CALL__tinsert || st == JIT_ST_tm_CALL__tremove ||
         st == JIT_ST_tm_CALL__tremove0 || (st == JIT_ST_tm_CALL__lib &&
         luaJ_libkeep(R->cfn[pc], &kind) != NULL && (kind & 2));
}

/* a C function of floats and nothing else, which gives a float */
typedef void (*FltFn) (void);  /* (of one or two arguments) */
static lua_Number fatan (lua_Number x) { return l_mathop(atan2)(x, 1); }
static lua_Number fpow (lua_Number x, lua_Number y) {
  return luai_numpow(NULL, x, y);
}
#define FN(f)	((FltFn)(f))  /* (doubles: no 'l_mathop', a cast on Windows) */

/* the library functions with code in regions: library, name, least and largest
   number of arguments; from MO_EXP on, what computes the result */
static const struct { char lib; const char *name; int lo, hi; FltFn f; }
builtins[NBUILTIN] = {
  {0, NULL, 0, 0, NULL},
  {'m', "floor", 1, 1, NULL}, {'m', "ceil", 1, 1, NULL},
  {'m', "sqrt", 1, 1, NULL}, {'m', "abs", 1, 1, NULL},
  {'m', "min", 2, 6, NULL}, {'m', "max", 2, 6, NULL},
  {'b', "assert", 1, 255, NULL}, {'s', "byte", 2, 2, NULL},
  {'s', "sub", 2, 3, NULL},
  {'b', "setmetatable", 2, 2, NULL}, {'b', "type", 1, 1, NULL},
  {'m', "type", 1, 1, NULL},
  {'m', "exp", 1, 1, FN(exp)},  /* (not fmod: stock has GCC's inline code,
                                   which gives other NaNs than libm's) */
  {'m', "log", 1, 1, FN(log)}, {'m', "sin", 1, 1, FN(sin)},
  {'m', "cos", 1, 1, FN(cos)}, {'m', "tan", 1, 1, FN(tan)},
  {'m', "asin", 1, 1, FN(asin)}, {'m', "acos", 1, 1, FN(acos)},
  {'m', "atan", 1, 1, FN(fatan)}, {'m', "atan", 2, 2, FN(atan2)},
  {'m', "deg", 1, 1, NULL}, {'m', "rad", 1, 1, NULL}  /* (products) */
};

/* 'm' is a product with this */
#define FACTOR(m)	((m) == MO_DEG ? 180.0 / MATH_PI : MATH_PI / 180.0)

/* does the call at 'pc' of string.sub end in 'i, i'?  (Another value for the
   first could only come over a jump) */
static int ischar (TR *R, int pc) {
  const Instruction *i = &R->code[pc];
  int a = GETARG_A(*i);
  return pc - CT(R, pc)->start >= 3 && GET_OPCODE(i[-1]) == OP_MOVE &&
         GET_OPCODE(i[-2]) == OP_MOVE && GET_OPCODE(i[-3]) != OP_JMP &&
         GETARG_A(i[-1]) == a + 3 && GETARG_A(i[-2]) == a + 2 &&
         GETARG_B(i[-1]) == GETARG_B(i[-2]);
}

/* the one that 'pc' calls, or MO_NONE */
static int builtin_ (TR *R, int pc, int depth) {
  Instruction i = R->code[pc];
  int st = PI(R, pc)->st, n = GETARG_B(i) - 1, ty, m;
  const TValue *v = NULL;
  lua_CFunction fn;
  if (st == JIT_ST_CALL__ibyte || st == JIT_ST_CALL__sub)
    /* (many things have a method 'byte') */
    return (findfb(R, pc, GETARG_A(i) + 1, 4) == NULL && GETARG_C(i) == 2 &&
            (v = specval(R, pc, GETARG_A(i) + 1, depth, &ty)) != NULL &&
            ttisstring(v)) ? (st == JIT_ST_CALL__sub ? MO_SUB : MO_BYTE) : MO_NONE;
  fn = (st == JIT_ST_CALL__itype) ? NULL  /* (of any function named 'type') */
                                  : luaJ_intr_cfn(st);
  if (fn == NULL && (v = specval(R, pc, GETARG_A(i), depth, &ty)) != NULL &&
      ttislcf(v)) fn = fvalue(v);
  for (m = NBUILTIN - 1; m > MO_NONE; m--)
    if (fn == R->fns[m] && n >= builtins[m].lo && n <= builtins[m].hi &&
        (m == MO_ASSERT ? GETARG_C(i) != 0 : GETARG_C(i) == 2 ||
         (m == MO_SETMT && GETARG_C(i) == 1)))
      return m;
  return MO_NONE;
}
static int builtin (TR *R, int pc, int depth) {  /* (deeper: may give up) */
  return depth ? builtin_(R, pc, depth) : memo(R, builtin_, 3, pc, 0);
}

/* arithmetic with a float result when one operand is a float */

#define ISMOD(op)	((op) == OP_MOD || (op) == OP_MODK)
#if defined(__FP_FAST_FMA)  /* '//' of floats has stencils */
#define ISFLOORF(op)	((op) == OP_IDIV || (op) == OP_IDIVK)
#else
#define ISFLOORF(op)	0
#endif

/* bitwise operations: a float operand is converted to an integer */
#define ISBITOP(op)  (((op) >= OP_BANDK && (op) <= OP_SHRI) ||  \
	((op) >= OP_BAND && (op) <= OP_SHR))

static void opk (Opnd *o, const TValue *k) {
  o->isk = 1; o->slot = -1; o->mem = 0; o->reg = 0;
  o->ty = ttisnumber(k) ? tagtype(k) : TY_ANY; o->i = 0; o->n = 0;
  if (ttisinteger(k)) { o->i = ivalue(k); o->n = cast_num(o->i); }
  else if (ttisfloat(k)) o->n = fltvalue(k);
}

static void opimm (Opnd *o, lua_Integer v) {
  o->isk = 1; o->slot = -1; o->mem = 0; o->reg = 0;
  o->ty = TY_INT; o->i = v; o->n = cast_num(v); o->off = 127;
}

/* the operands of an arithmetic operation or a comparison: constants, or
   slots */
static void operands (TR *R, int pc, Opnd *x, Opnd *y) {
  Instruction i = R->code[pc];
  OpCode op = GET_OPCODE(i);
  int b = getarg(i, POS_B, SIZE_B), c = getarg(i, POS_C, SIZE_C);
  x->isk = y->isk = 0; x->slot = b; y->slot = c;
  if (op >= OP_EQ) { x->slot = GETARG_A(i); y->slot = b; }
  if (op >= OP_ADDK && op <= OP_BXORK) opk(y, &KT(R, pc)[c]);
  else if (op == OP_EQK) opk(y, &KT(R, pc)[b]);
  else if (op == OP_ADDI || op == OP_SHRI) opimm(y, GETARG_sC(i));
  else if (op == OP_SHLI) { opimm(x, GETARG_sC(i)); y->slot = b; }
  else if (op > OP_EQK) opimm(y, GETARG_sB(i));
}

/* is the integer 'i' exact as a float, as all others up to it?  (tested when
   the code runs unless it is a constant: t2_fcvtx, t2_fcmpi) */
static int fitsf (lua_Integer i) {
  const lua_Unsigned m = (lua_Unsigned)1 << 53;
  return m + l_castS2U(i) <= 2 * m || luaJ_mutated("t2.cmp.fitk");
}

/* the slot 'way' of an inline cache, or 0: nothing seen.  0 there is node 0 of a
   table with one node; that is ONENODE here, a bit that no node has, which
   'bakenode' takes off for the code */
#define ONENODE	(1u << 8)
#define BARE(nc)	((nc) & ~(7u << 8))
#define NCAT(nc)	BARE(nc) >> 8, (nc) & 0xff  /* offset, size: two arguments */
static uint32_t sitecache (lua_State *L, const Proto *p, int pc, int way) {
  uint32_t nc = ((const uint32_t *)(uintptr_t)
                 luaJ_t1hole(L, p, pc, JIT_HOLE_NCACHE))[way];
  return nc == JIT_NONODE ? 0 : nc ? nc : ONENODE;
}

/* is what 'pc' gets called?  (Its arguments, without jumps, are above it) */
static int called (const Proto *p, int pc) {
  int a = GETARG_A(p->code[pc]);
  OpCode op;
  do op = GET_OPCODE(p->code[++pc]);
  while (pc < p->sizecode - 1 &&
         (op == OP_EXTRAARG || (op != OP_JMP && GETARG_A(p->code[pc]) > a)));
  return (op == OP_CALL || op == OP_TAILCALL) && GETARG_A(p->code[pc]) == a;
}

/*
** Code that never ran: the region leaves there instead of having it, so that
** it costs the other paths nothing (a bridge makes them forget what they
** know, and keeps a function from being inlined).  When it does run, again
** and again, the exit makes a version that has it (FB_RUNS).  Seen by a read
** of a global or a module's field: its inline cache is empty, though the
** function has been running (see 'luaJ_t2_ran'), or others of it are not.
** (2: of 'error' to call it, which ends the region anyway: that exit is no
** failure)
** The global must be there: the cache of one that is nil stays empty.
*/
static int never (TR *R, int pc) {
  Ctx *c = CT(R, pc);
  Instruction i = R->code[pc];
  const TValue *t;
  Instruction i0;
  int k;
  if (c->cl != NULL && GET_OPCODE(c->p->code[pc - c->start]) == OP_GETUPVAL) {
    t = c->cl->upvals[GETARG_B(c->p->code[pc - c->start])]->v.p;
    return ttislcf(t) && fvalue(t) == luaJ_error &&  /* 'local error = error' */
           called(c->p, pc - c->start) ? 2 : 0;
  }
  if (GET_OPCODE(i) == OP_GETFIELD && c->cl != NULL && pc > c->start &&
      GET_OPCODE(i0 = c->p->code[pc - c->start - 1]) == OP_GETUPVAL &&
      GETARG_A(i0) == GETARG_B(c->p->code[pc - c->start]))
    t = c->cl->upvals[GETARG_B(i0)]->v.p;  /* (of a module) */
  else if (GET_OPCODE(i) != OP_GETTABUP) return 0;
  else t = upval(R, pc);
  if (!ttistable(t)) return 0;
  t = luaH_Hgetshortstr(hvalue(t), tsvalue(&c->p->k[GETARG_C(i)]));
  if (isempty(t)) return 0;
  if (ttislcf(t) && fvalue(t) == luaJ_error && called(c->p, pc - c->start)) {
    if (c->cl != NULL) return 2;  /* (else it may be a field of another table) */
    c->warm = 1;
  }
  if (sitecache(R->L, c->p, pc - c->start, 0) != 0 ||
      (findfb(R, pc, c->off, 3) != NULL && !luaJ_mutated("t2.cold.runs")))
    return 0;
  if (luaJ_threshold(R->L, 0) > 1 &&  /* (else after the first turn or call) */
      (c->start == 0 || luaJ_t2_ran(R->L, c->p))) c->warm = 1;
  for (k = 0; c->warm == 0 && k < c->p->sizecode; k++) {
    OpCode op = GET_OPCODE(c->p->code[k]);
    if ((op == OP_GETTABUP || op == OP_GETFIELD || op == OP_SELF) &&
        sitecache(R->L, c->p, k, 0) != 0) c->warm = 1;
  }
  return c->warm;
}

#define SETSFIELD(i)	(GET_OPCODE(i) == OP_SETFIELD || GET_OPCODE(i) == OP_SETTABUP)
/* the key of a GETTABUP, SELF, GETFIELD, SETTABUP or SETFIELD of 'p' */
static const void *fieldkey (const Proto *p, Instruction i) {
  return gcvalue(&p->k[SETSFIELD(i) ? GETARG_B(i) : GETARG_C(i)]);
}

#define KEYOF(R,pc)	((R)->isk ? (R)->isk : \
			 fieldkey(CT(R,pc)->p, (R)->code[pc]))

/* the node of 't' with the value 'v', as in the inline caches */
static uint32_t nodenc (const Table *t, const TValue *v) {
  uint32_t nc = (uint32_t)((const char *)v - (const char *)t->node) << 8 |
                t->lsizenode;
  return nc ? nc : ONENODE;
}

/* the value of the string 'k' in 't', or NULL; '*nc': its node, as in the
   inline caches */
static const TValue *nodeof (const Table *t, const void *k, uint32_t *nc) {
  const TValue *v = luaH_Hgetshortstr((Table *)t, (TString *)k);
  if (isempty(v)) return NULL;
  *nc = nodenc(t, v);
  return v;
}

/* the node of the short string 'k' in 't' as 'mmnode' in Ctx, or 0; '*v': its
   value.  MM_NODE, another such bit: not that of a field of this name */
#define MM_NODE	(2u << 8)
static uint32_t mmnodeof (const Table *t, const TString *k, const TValue **v) {
  uint32_t nc;
  *v = nodeof(t, k, &nc);
  return (*v != NULL && t->lsizenode < 18) ? nc | MM_NODE : 0;
}

/*
** The node the site's inline cache names, when it has seen one layout only:
** immediates for the b* stencils; or 0: it gets the code of tier 1.  When the
** node in the code failed in an earlier version, either the table has another
** size by now, and the cache its new node (and the old one in its second way);
** or the field is nil at times: then no access to a field of this name has a
** node, else each would cost a version.  (Not so for a field of a global, as in
** 'math.floor': there may be another library by now, and the last one counts)
** MANYNODES: several layouts, none of which failed yet.
*/
#define MANYNODES	(~(uint32_t)0)
static int fieldtab (TR *R, Instruction i);
static uint32_t fieldsite (TR *R, int pc) {
  Ctx *c = CT(R, pc);
  uint32_t nc = sitecache(R->L, c->p, pc - c->start, 0), now = nc;
  uint32_t old = sitecache(R->L, c->p, pc - c->start,
                           SETSFIELD(R->code[pc]) ? 1 : 3);
  int k, live = 0, ok = (old == 0 || old == nc) ||
              (GET_OPCODE(R->code[pc]) == OP_GETFIELD && pc > c->start &&
               GET_OPCODE(R->code[pc - 1]) == OP_GETTABUP &&
               !luaJ_mutated("t2.lib.newer"));
  if (findfb(R, pc, GETARG_A(R->code[pc]), 3) != NULL) return 0;
  if (!ok && R->ctxof[pc] && (SETSFIELD(R->code[pc]) ||
                              GET_OPCODE(R->code[pc]) == OP_GETFIELD)) {
    /* an inlined function sees objects of several layouts, but here perhaps
       those of one: that of the object there now */
    const TValue *t = specval(R, pc, fieldtab(R, R->code[pc]), 0, &k);
    if (t != NULL && ttistable(t) &&
        nodeof(hvalue(t), fieldkey(c->p, R->code[pc]), &now) != NULL)
      ok = live = 1;
  }
  for (k = 0; k < R->v->nfb; k++) {
    const TRFb *f = &R->v->fb[k];
    if ((live ? f->nc != 0 && (lu_byte)f->nc == (lu_byte)now :
         f->nc == now && f->key == fieldkey(c->p, R->code[pc])) &&
        (f->ty == TY_ANY || f->ty >= FB_RUNS)) return 0;
    if (f->nc != 0 && (lu_byte)f->nc == (lu_byte)old &&
        (lu_byte)old != (lu_byte)nc && !luaJ_mutated("t2.node.moved")) ok = 1;
  }
  return ok ? now : MANYNODES;
}

static uint32_t bakedsite (TR *R, int pc) {
  uint32_t nc = R->isk ? R->isnc : fieldsite(R, pc);
  return nc == MANYNODES ? 0 : nc;
}

/* the step of the loop that 'pc' prepares, when it is the constant 1 or -1; or 0 */
static int stepone (TR *R, int pc) {
  Ctx *c = CT(R, pc);
  int q = c->start, s;
  if (pc == q || GET_OPCODE(R->code[pc - 1]) != OP_LOADI ||
      GETARG_A(R->code[pc - 1]) != GETARG_A(R->code[pc]) + 2 ||
      ((s = GETARG_sBx(R->code[pc - 1])) != 1 && s != -1)) return 0;
  for (; q < c->start + c->n; q++)  /* and not one of two: 'x or 1' */
    if (GET_OPCODE(R->code[q]) == OP_JMP && !luaJ_mutated("t2.for.step") &&
        tgt(R, q, JIT_HOLE_TARGET) == pc) return 0;
  return s;
}

/* is slot 's', of which no number is expected, a short string at 'pc'? */
static int isshr (TR *R, int pc, int s) {
  int ty;
  const TValue *k = specval(R, pc, s, 0, &ty);
  return (k == NULL || ttisshrstring(k)) &&
         !findfb(R, pc, GETARG_A(R->code[pc]), 10);
}

/* the kind of code for the instruction at 'pc', its operands having the
   types that 'type' tells: 'guessn', or 'peekn' when the state is known.
   P_TM: in the slots ('memop') */
/* (the count of a watched table has to change with it: 'T_OVER') */
#define ISTABLENAME(R,pc)	TABLENAME(G((R)->L), (const TString *)KEYOF(R, pc))
static int vsite (TR *R, int pc);
static int invctor (TR *R, int pc);
static int typesite (TR *R, int pc);
static int kind (TR *R, int pc, int (*type) (TR *R, int pc, int s)) {
  Instruction i = R->code[pc];
  OpCode op = GET_OPCODE(i);
  int xt, yt;
  Opnd x, y;
  if (pc - CT(R, pc)->start >= CT(R, pc)->n) return P_BRIDGE;  /* padding */
  if (R->retto[pc] >= 0) return P_RET;
  if (CT(R, pc)->dup) return P_BRIDGE;
  if (R->inl[pc]) return P_INLINE;
  if (R->cold[pc]) return P_COLD;
  if (op == OP_TFORLOOP && pc > R->h && R->inl[pc - 1]) return P_TFORLOOP;
  if (R->ipair[pc])
    return op == OP_CALL ? P_IPCALL : R->ipair[pc] == 2 ? P_PAIRS : P_IPAIRS;
  switch (op) {
    case OP_UNM:
      xt = type(R, pc, GETARG_B(i));
      return (xt == TY_INT || xt == TY_FLT) ? P_UNM : P_TM;
    case OP_MOVE: return P_MOVE;
    case OP_VARARG: case OP_VARARGPREP: return ISVARG(R, pc) ? P_VARG : P_BRIDGE;
    case OP_LOADI: case OP_LOADF: return P_LOADN;
    case OP_LOADK: return tagtype(&KT(R, pc)[GETARG_Bx(i)]) ? P_LOADN : P_TM;
    case OP_JMP: return P_JMP;
    case OP_CLOSE: return findfb(R, pc, CT(R, pc)->off, 3) ? P_BRIDGE : P_CLOSE;
    case OP_GETTABLE: case OP_SETTABLE:
      if (findfb(R, pc, GETARG_A(i), 3) != NULL && !luaJ_mutated("t2.key.leave"))
        return P_BRIDGE;
      if (R->open[pc]) return P_TM;  /* (see 'trymm') */
      xt = type(R, pc, op == OP_GETTABLE ? GETARG_C(i) : GETARG_B(i));
      if (xt != TY_INT && xt != TY_FLT)
        return op == OP_GETTABLE && isshr(R, pc, GETARG_C(i)) ? P_GETKEY : P_TM;
      return op == OP_GETTABLE ? P_GET : P_SET;
    case OP_SETLIST:  /* (of a table that is not created: 'lowvirt') */
      return (invctor(R, pc) && findfb(R, pc, GETARG_A(i), 3) == NULL) ? P_NEW
                                                                       : P_TM;
    case OP_GETI: return P_GET;
    case OP_SETI: return P_SET;
    case OP_GETFIELD: return P_GETFIELD;
    case OP_NEWTABLE:
      return vsite(R, pc) >= 0 ? P_NEW : tplof(R, pc) != NULL ? P_NEWT : P_BRIDGE;
    case OP_SETTABUP:
    case OP_SETFIELD:
      if (tplof(R, pc) == NULL)
        return ISTABLENAME(R, pc) && !luaJ_mutated("t2.lib.name") ? P_TM :
               !GETARG_k(i) || op == OP_SETFIELD ? P_SETFIELD : P_TM;
      return !findfb(R, pc, GETARG_A(i), 3) ? P_SETFIELD :
             invctor(R, pc) ? P_TM : P_BRIDGE;
    case OP_LOADTRUE: return R->open[pc] ? P_ASSERT : P_TM;
    case OP_CONCAT:
      return (findfb(R, pc, GETARG_A(i), 3) != NULL &&
              !luaJ_mutated("t2.concat.leave")) ? P_BRIDGE : P_TM;
    case OP_GETUPVAL: return P_GETUPV;
    case OP_SETUPVAL: return P_SETUPV;
    case OP_FORLOOP: return P_FORLOOP;
    case OP_FORPREP:
      return (stepone(R, pc) && type(R, pc, GETARG_A(i)) == TY_INT &&
              type(R, pc, GETARG_A(i) + 1) == TY_INT) ? P_FORPREP : P_TM;
    case OP_GETTABUP:
      return (!R->ctxof[pc] || bakedsite(R, pc)) ? P_GETGLOB : P_TM;
    case OP_CALL: {
      int m = builtin(R, pc, 0), no, k;
      no = (R->open[pc] && !tmintr(R, pc) && !luaJ_mutated("t2.open.cold")) ? P_COLD : P_TM;
      if (m == MO_ASSERT && !R->open[pc]) return P_ASSERT;
      if (m == MO_SETMT && findfb(R, pc, GETARG_A(i), 3) == NULL &&
          vguess(R, specval(R, pc, GETARG_A(i) + 1, 0, &xt)) != NULL) return P_SETMT;
      if (ISTYPEF(m) && typesite(R, pc)) return P_TYPE;
      if (m == MO_NONE || m == MO_ASSERT || m == MO_SETMT || ISTYPEF(m)) return no;
      if (m == MO_BYTE || m == MO_SUB)
        return type(R, pc, GETARG_A(i) + 2) == TY_INT &&
               (GETARG_B(i) != 4 || type(R, pc, GETARG_A(i) + 3) == TY_INT)
               ? P_MATH : no;
      xt = type(R, pc, GETARG_A(i) + 1);
      for (k = 2; k < GETARG_B(i); k++) {
        if ((yt = type(R, pc, GETARG_A(i) + k)) == TY_ANY) return no;
        if (yt != xt && xt != TY_ANY) xt = TY_NUM;
      }
      return (xt == TY_INT || xt == TY_FLT) ? P_MATH :
             (xt == TY_NUM && (m == MO_MIN || m == MO_MAX)) ? P_MIXMM : no;
    }
    default:
      if ((op < OP_ADDI || op > OP_SHR) && (op < OP_EQ || op > OP_GEI)) return P_TM;
  }
  operands(R, pc, &x, &y);
  xt = x.isk ? x.ty : type(R, pc, x.slot);
  yt = !y.isk ? type(R, pc, y.slot) : op > OP_EQK ? xt : y.ty;
  if (xt == TY_ANY || yt == TY_ANY) return P_TM;
  if (op >= OP_EQ) {
    if (xt == TY_NUM || yt == TY_NUM) return P_TM;
    /* a float with an integer constant: the compiler converts it */
    return (y.isk && xt == TY_FLT && yt == TY_INT && !fitsf(y.i)) ? P_TM : P_CMP;
  }
  if (op == OP_POW || op == OP_POWK)
    return (xt == TY_NUM || yt == TY_NUM) ? P_TM : P_ARITH;
  if (xt == TY_NUM || yt == TY_NUM)  /* converted when loaded: see 'lower' */
    return (ISADDMUL(op) && (xt == TY_FLT || yt == TY_FLT)) ? P_ARITH : P_TM;
  if (op == OP_SHRI && (y.i < -63 || y.i > 63) && !luaJ_mutated("t2.shift.range"))
    return P_TM;  /* (see 'shiftk') */
  if (ISBITOP(op))  /* one float at most, and no shift by one: see 'arith' */
    return (yt == TY_FLT && (xt == TY_FLT || op == OP_SHLI || op >= OP_SHL))
           ? P_TM : P_ARITH;
  if (xt == TY_FLT || yt == TY_FLT)
    return (ISADDMUL(op) || op == OP_ADDI || ISMOD(op) || ISFLOORF(op))
           ? P_ARITH : P_TM;
  if ((op == OP_MODK || op == OP_IDIVK) && l_castS2U(y.i) + 1u <= 1u)
    return P_TM;
  return P_ARITH;
}

/*
** An open call of a builtin, 'f(x, g(y))' or 'return g(y)', has one result: it
** becomes a call for one, and what follows gets the number of its arguments.
** A tail call is such a call too: a C function takes no frame.  L->top is
** set all the same, for tier 1's code of what follows.  When the types are not
** those of a builtin after all, tier 1's stencil for it does the call; if there
** is none the region leaves (P_COLD), and the next version has the open call.
** Tier 1 chose the stencil of a call by the function's name, and has none for a
** tail call: here the function that was seen decides ('cst').
*/
static void closeopen (TR *R, int pc) {
  Instruction old = R->code[pc], *i = &R->code[pc], *q = i + 1;
  OpCode op = GET_OPCODE(old);
  const TValue *v;
  lua_CFunction cf;
  int m, ty, kd;
  R->cst[pc] = JIT_ST_NONE;
  if ((op != OP_CALL && op != OP_TAILCALL) ||
      findfb(R, pc, CT(R, pc)->off, 3) != NULL) return;
  v = specval(R, pc, GETARG_A(old), 0, &ty);
  cf = R->cfn[pc] = calledc(R, pc);  /* (later the answer may be another) */
  if (cf != NULL && (op == OP_TAILCALL || PI(R, pc)->st == JIT_ST_CALL)) {
    R->cst[pc] = (short)luaJ_intr_of(cf, old);
    if (R->cst[pc] == JIT_ST_NONE && GETARG_B(old) != 0 &&
        findfb(R, pc, GETARG_A(old), 3) == NULL &&
        luaJ_libkeep(cf, &kd) != NULL && (!(kd & 8) || findstext(R, pc)) &&
        ((kd & 1) || (op == OP_CALL && GETARG_C(old) != 0)))
      R->cst[pc] = JIT_ST_tm_CALL__lib;
  }
  if (op == OP_CALL && (GETARG_C(old) != 0 || luaJ_intr_many(CST(R, pc)))) return;
  SET_OPCODE(*i, OP_CALL); SETARG_C(*i, 2);
  m = builtin(R, pc, 0);  /* (it may go by the name alone) */
  if ((!tmintr(R, pc) && (m == MO_NONE || m == MO_ASSERT ||
       ((ty = kind(R, pc, guessn)) != P_MATH && ty != P_MIXMM && ty != P_SETMT))) ||
      (v != NULL && (cf == NULL || (cf != R->fns[m] &&
        R->cst[pc] != JIT_ST_tm_CALL__lib &&
        cf != luaJ_intr_cfn(CST(R, pc)))))) { *i = old; return; }
  R->open[pc] = 1;
  op = GET_OPCODE(*q);
  if (op == OP_CALL || op == OP_TAILCALL)
    SETARG_B(*q, GETARG_A(*i) - GETARG_A(*q) + 1);
  else if (op == OP_RETURN && R->ctxof[pc] > 0)
    SETARG_B(*q, GETARG_A(*i) - GETARG_A(*q) + 2);
}

/* 'select(n, ...)' of the region's function: its VARARG does the CALL ('open' 3) */
static void fusesel (TR *R, int pc) {
  int a = GETARG_A(R->code[pc]);
  if (R->ctxof[pc] || PI(R, pc)->st != JIT_ST_VARARG__sel) return;
  R->code[pc] = CREATE_ABCk(OP_CALL, a - 2, 2, 2, 0); R->open[pc] = 3;
}

/*
** 'math.floor': a GETTABUP and a GETFIELD of what it gives, in one slot.  When
** that is a C function, the first pc does both (what jumps to the second finds
** the GETFIELD there).
*/
static void fuselib (TR *R, int pc) {
  Instruction i = R->code[pc], j = R->code[pc + 1];
  int ty, a = GETARG_A(i);
  const TValue *v;
  if (GET_OPCODE(i) != OP_GETTABUP || GET_OPCODE(j) != OP_GETFIELD ||
      GETARG_A(j) != a || GETARG_B(j) != a || !bakedsite(R, pc) ||
      !bakedsite(R, pc + 1) || findfb(R, pc, a, 0) != NULL) return;
  v = specdef(R, pc + 1, 0, &ty);
  R->open[pc] = (v != NULL && ttislcf(v) && !luaJ_mutated("t2.lib.fuse"));
}

/*
** 'math.floor(x / y)' of integers: the division does the call too, without
** floats ('lowdivfl'), and goes on after it.  'pc': the call.
*/
static void fusediv (TR *R, int pc) {
  Instruction i = R->code[pc - 2], j = R->code[pc];
  Opnd x, y;
  if ((GET_OPCODE(i) != OP_DIV && GET_OPCODE(i) != OP_DIVK) ||
      GET_OPCODE(j) != OP_CALL || GETARG_A(i) != GETARG_A(j) + 1 ||
      builtin(R, pc, 0) != MO_FLOOR) return;
  operands(R, pc - 2, &x, &y);
  R->open[pc - 2] = !y.isk || (y.ty == TY_INT && y.i > 0);
}

/*
** assert(x < y, "message"), whose results nobody wants: where the condition is
** true, a LOADTRUE, the call is done too ('lowassert'), without the message.
** 'pc': the call.
*/
static void fuseassert (TR *R, int pc) {
  Instruction i = R->code[pc];
  int a = GETARG_A(i) + 1, q = pc - 1;
  if (GET_OPCODE(i) != OP_CALL || GETARG_C(i) != 1) return;
  while (q > CT(R, pc)->start && GET_OPCODE(R->code[q]) == OP_LOADK &&
         GETARG_A(R->code[q]) > a) q--;
  if (GET_OPCODE(R->code[q]) != OP_LOADTRUE || GETARG_A(R->code[q]) != a ||
      GETARG_B(i) != pc - q + 1 || builtin(R, pc, 0) != MO_ASSERT) return;
  R->open[q] = 1;
}
/* the call that the LOADTRUE at 'pc' does, or 'pc' */
static int assertat (const TR *R, int pc) {
  if (R->open[pc] && GET_OPCODE(R->code[pc]) == OP_LOADTRUE)
    while (GET_OPCODE(R->code[pc]) != OP_CALL) pc++;
  return pc;
}
#define ISFUSED(R,pc)	((R)->open[pc] && GET_OPCODE((R)->code[pc]) == OP_GETTABUP)

/* math.min(x, y) or math.max(x, y) as a comparison ('lowtwomm') */
#define ISTWOMM(R,pc)	(GETARG_B((R)->code[pc]) == 3 && !(R)->open[pc])

/* an instruction before which 'askway' may ask for types */
#define ISWAY(op)	((op) == OP_UNM || ((op) >= OP_ADDI && (op) <= OP_SHR) ||  \
			 ((op) >= OP_EQ && (op) <= OP_GEI))
static int guessway (TR *R, int pc, int s) {
  int ty = guessn(R, pc, s);
  return ty == TY_NUM ? TY_INT : ty;
}
static int peekway (TR *R, int pc, int s) {
  int ty = peekn(R, pc, s);
  return ty == TY_NUM ? TY_INT : ty;
}

static int plan (TR *R, int pc) {
  int k = kind(R, pc, guessn);
  if (k == P_TM && ISWAY(GET_OPCODE(R->code[pc]))) k = kind(R, pc, guessway);
  return (k == P_TM && tmst(R, pc) < 0) ? P_BRIDGE : k;
}

/* }====================================================== */


/*
** {======================================================
** ANT: slots used as a number on some path before a bridge or a new
** value (backward, on pcs)
** =======================================================
*/

static int regargs (Instruction i);

/* successors of 'pc' inside or outside the region (at most MAXFNS) */
/* where the comparison at 'pc' goes when it is true, or false */
static int cmpto (TR *R, int pc, int is) {
  return GETARG_k(R->code[pc]) == is ? tgt(R, pc, JIT_HOLE_TARGET) : pc + 2;
}
static inline int succs (TR *R, int pc, int *t) {
  Instruction i = R->code[pc];
  OpCode op = GET_OPCODE(i);
  int n = 0;
  if (R->retto[pc] >= 0) { t[0] = R->retto[pc]; return 1; }
  if (R->inl[pc]) {
    int x;
    for (x = R->inl[pc]; x; x = R->ctx[x].alt) t[n++] = R->ctx[x].start;
    if (op == OP_EQ) t[n++] = cmpto(R, pc, 1);  /* (see 'tr_same') */
    return n;
  }
  if (R->cold[pc]) return 0;
  switch (op) {
    case OP_RETURN: case OP_RETURN0: case OP_RETURN1: case OP_TAILCALL:
      return 0;
    case OP_JMP: case OP_TFORPREP:
      t[0] = tgt(R, pc, JIT_HOLE_TARGET); return 1;
    case OP_CALL: case OP_TFORCALL:  /* (ipairs: with the next instruction) */
      if (op == OP_CALL && typesite(R, pc)) return succs(R, pc + 1, t);
      t[0] = pc + 1 + (R->open[pc] == 3);
      if (R->ipair[pc]) t[0] = tgt(R, pc + 1, JIT_HOLE_TARGET);
      t[1] = pc + 2; return 1 + (op == OP_TFORCALL && R->ipair[pc]);
    case OP_TFORLOOP:
      if (pc > R->h && R->ipair[pc - 1]) { t[0] = pc + 1; return 1; }  /* (dead) */
      /* FALLTHROUGH */
    case OP_FORPREP: case OP_FORLOOP:
      t[n++] = pc + 1;
      t[n++] = tgt(R, pc, JIT_HOLE_TARGET); return n;
    case OP_LFALSESKIP: t[0] = pc + 2; return 1;
    case OP_GETTABUP: t[0] = pc + 1 + R->open[pc]; return 1;
    case OP_LOADTRUE: t[0] = assertat(R, pc) + 1; return 1;
    default:
      if (op >= OP_EQ && op <= OP_TESTSET) {
        t[0] = pc + 2; t[1] = tgt(R, pc, JIT_HOLE_TARGET);
        if (R->pred[pc] == 2) t[0] = t[1];
        if (R->pred[pc]) return 1;
        return 2;
      }
      t[0] = tgt(R, pc, JIT_HOLE_CONT);
      return 1;
  }
}

static int numuses (TR *R, int pc, int *u) {
  Instruction i = R->code[pc];
  OpCode op = GET_OPCODE(i);
  int a = GETARG_A(i), b = getarg(i, POS_B, SIZE_B),
      c = getarg(i, POS_C, SIZE_C), n = 0;
  Opnd x, y;
  switch (R->plan[pc]) {
    case P_ARITH: case P_CMP:
      operands(R, pc, &x, &y);
      if (!x.isk) u[n++] = x.slot;
      if (!y.isk) u[n++] = y.slot;
      return n;
    case P_UNM: u[0] = b; return 1;
    case P_GET: u[0] = c; return op == OP_GETTABLE;
    case P_SET: if (!GETARG_k(i)) u[n++] = c;
      if (op == OP_SETTABLE) u[n++] = b;
      return n;
    case P_IPAIRS: u[0] = a + 3; return 1;
    case P_FORLOOP: u[0] = a; u[1] = a + 2; u[2] = a + 1; return 3;
    case P_FORPREP: u[0] = a; u[1] = a + 1; return 2;
    case P_MIXMM: if (!ISTWOMM(R, pc)) return 0;  /* FALLTHROUGH */
    case P_MATH:
      n = builtin(R, pc, 0);
      if (n == MO_BYTE || n == MO_SUB) { u[0] = a + 2; u[1] = a + 3; return b - 2; }
      n = 0;
      while (++n < b) u[n - 1] = a + n;
      return b - 1;
    default: return 0;
  }
}

/* the table of an access by a string key: a slot or, for a GETTABUP or
   SETTABUP, an upvalue (of the running closure) */
static int fieldtab (TR *R, Instruction i) {
  OpCode op = GET_OPCODE(i);
  if (R->upt >= 0) return R->upt;
  return (op == OP_GETTABUP || op == OP_SETTABUP ? R->nr : 0) +
         (op >= OP_SETTABUP && op <= OP_SETFIELD ? GETARG_A(i) : GETARG_B(i));
}

/* the slot used as a table, or -1 */
static int tabuse (TR *R, int pc) {
  Instruction i = R->code[pc];
  switch (R->plan[pc]) {
    case P_GETGLOB:  /* (a function: see 'foundglob') */
      return (R->ctxof[pc] || R->open[pc] || (AOUT(R, pc)[GETARG_A(i)] & W_FUN))
             ? -1 : fieldtab(R, i);
    case P_GETFIELD: case P_SETFIELD:  /* (inlined: see 'uptslot') */
      return R->ctxof[pc] && GET_OPCODE(i) == OP_SETTABUP ? -1 : fieldtab(R, i);
    case P_GET: case P_GETKEY: return GETARG_B(i);
    case P_SET: return GETARG_A(i);
    case P_IPAIRS: return GETARG_A(i) + 1;
    case P_TM: return GET_OPCODE(i) == OP_LEN ? GETARG_B(i) : -1;
    default: return -1;
  }
}

#define ADDW(x,w)	{ int w_ = (w); if (w_ & ~(x)) { (x) |= (unsigned char)w_; CHANGED(); } }
/* (in a backward pass, in turn 'turn') */
#define CHANGED()	(changed = 1, chg[pc - R->h] = turn)

/* add the bits of n bytes 's' (a multiple of 8) to 'd'; are there new ones? */
static int addall (unsigned char *d, const unsigned char *s, int n) {
  uint64_t x, y, more = 0;
  for (; n > 0; n -= 8, d += 8, s += 8) {
    memcpy(&x, d, 8); memcpy(&y, s, 8);
    more |= y & ~x; x |= y;
    memcpy(d, &x, 8);
  }
  return more != 0;
}

/* (backward passes) is there news from the 'k' successors of a pc in turn
   'n'?  'chg': the last turn that changed something at each pc */
static int news (TR *R, const unsigned char *chg, int n, const int *t, int k) {
  while (k-- > 0)
    if (inr(R, t[k]) && chg[t[k] - R->h] + 1 >= n) return 1;
  return n == 1;
}

static int isbridge (TR *R, int pc);
/* which of the successors 't' (1, 2) of the end of a 'for' loop leaves it?  0:
   another instruction, or not every turn takes a bridge (no jump goes past it,
   as far as 'skip').  With one, what is used after the loop would be checked
   again in every turn */
static int wayout (TR *R, int pc, const int *t) {
  OpCode op = GET_OPCODE(R->code[pc]);
  int ip = (op == OP_TFORCALL && R->ipair[pc]), skip = 0, q, j, u[MAXFNS];
  if (op != OP_FORLOOP && op != OP_TFORLOOP && !ip) return 0;
  for (q = t[!ip]; q < pc; q++) {
    if (q >= skip && isbridge(R, q)) return 1 + ip;
    op = GET_OPCODE(R->code[q]);
    if (op == OP_FORPREP || op == OP_TFORPREP) continue;
    for (j = succs(R, q, u); j-- > 0; )
      if (u[j] > q + 1 && u[j] > skip) skip = u[j];
  }
  return 0;
}

/*
** Which slot still has the value of a field or item that was loaded or stored
** before ('still': that slot + 1)?  Forward, with a number for each value ('v',
** by slot), so that tables and keys may have moved: 'h' says what the places
** have.  Calls and the like end all of that, and so does the head of a loop.
*/
#define NHAS	12
typedef struct { const void *key; int tab, k, val, slot; } Has;
typedef struct { Has h[NHAS]; int n, next, v[256]; } Vals;
typedef struct {
  TR *R; Vals **at;               /* what comes to a pc from others */
  unsigned char *seen;            /* 1: it was there; 2: a loop's head, or an entry */
  int num, again;
} Values;

/* the slots 'lo' to 'hi' - 1 get new values */
static void renew (Values *V, Vals *s, int lo, int hi) {
  for (; lo < hi && lo < V->R->ns; lo++) s->v[lo] = ++V->num;
}

static Has *findhas (Vals *s, const Has *x) {
  int j;
  for (j = 0; j < s->n; j++)
    if (s->h[j].key == x->key && s->h[j].tab == x->tab && s->h[j].k == x->k)
      return &s->h[j];
  return NULL;
}

static void addhas (Vals *s, const Has *x) {
  s->h[s->n < NHAS ? s->n++ : s->next++ % NHAS] = *x;
}

/* what is known after both ways */
static void meetvals (Values *V, Vals *s, Vals *o) {
  int i, n = 0;
  for (i = 0; i < V->R->ns; i++) if (s->v[i] != o->v[i]) s->v[i] = ++V->num;
  for (i = 0; i < s->n; i++) {
    const Has *x = &s->h[i], *y = findhas(o, x);
    if ((y != NULL && y->val == x->val && y->slot == x->slot) ||
        luaJ_mutated("t2.still.meet")) s->h[n++] = *x;
  }
  s->n = n;
}

static int copyvals (Values *V, Vals **to, const Vals *s) {
  size_t n = offsetof(Vals, v) + (size_t)V->R->ns * sizeof(int);
  if (*to == NULL && (*to = (Vals *)tmemraw(V->R, n)) == NULL) return 0;
  memcpy(*to, s, n);
  return 1;
}

/* the number of upvalue 'b' of the function of context 'c' */
static int upvalnum (Values *V, Vals *s, int c, int b) {
  Has x, *h;
  if (V->R->alias) return ++V->num;
  x.key = &V->R->ctx[c]; x.tab = 0; x.k = b; x.slot = 0;
  if ((h = findhas(s, &x)) != NULL) return h->val;
  x.val = ++V->num;
  addhas(s, &x);
  return x.val;
}

/* may this instruction change a table, but for what P_SET and P_SETFIELD do, or
   an upvalue?  (What leaves the region is no matter) */
static int maychange (TR *R, int pc) {
  OpCode op = GET_OPCODE(R->code[pc]);
  if (R->open[pc] || R->cold[pc]) return 1;
  switch (R->plan[pc]) {
    case P_ARITH: case P_UNM: case P_CMP: case P_MOVE: case P_LOADN: case P_JMP:
    case P_GETUPV: case P_MATH: case P_RET: case P_FORLOOP: case P_FORPREP:
    case P_GET: case P_GETFIELD: case P_GETGLOB: case P_SET: case P_SETFIELD:
      return 0;
    case P_INLINE: return op != OP_CALL;
    case P_TM:
      return !(op == OP_LOADK || op == OP_LOADNIL || op == OP_LOADFALSE ||
               op == OP_LOADTRUE || op == OP_LFALSESKIP || op == OP_NOT ||
               op == OP_LEN || op == OP_TEST || op == OP_TESTSET || op == OP_EQK ||
               op == OP_SELF);
    default: return 1;
  }
}

/* the instruction at 'pc': its effect on 's' */
static void valsafter (Values *V, Vals *s, int pc) {
  TR *R = V->R;
  Instruction i = R->code[pc];
  OpCode op = GET_OPCODE(i);
  int pl = R->plan[pc], a = GETARG_A(i), b = getarg(i, POS_B, SIZE_B);
  int isset = (pl == P_SET || pl == P_SETFIELD), n = 0, w[256], j, k, lo, hi;
  int get = pl == P_GET || pl == P_GETFIELD || pl == P_GETGLOB;
  Has x, *h = NULL;
  if (maychange(R, pc) && !luaJ_mutated("t2.still.call"))
    s->n = get = isset = 0;
  if (pl == P_INLINE) {  /* arguments stay where they are */
    const Ctx *c = &R->ctx[R->inl[pc]];
    if (op != OP_CALL || b == 0 || c->cm || c->va || c->pcall)
      s->n = a = b = 0;
    renew(V, s, a + b, R->ns);
    return;
  }
  if (get || isset) {
    int isf = !(pl == P_GET || pl == P_SET), c = isset ? b : GETARG_C(i);
    int tab = isf ? fieldtab(R, i) : isset ? a : b;
    x.tab = tab < R->nr ? s->v[tab] : upvalnum(V, s, R->ctxof[pc], tab - R->nr);
    x.key = isf ? KEYOF(R, pc) : NULL;
    x.k = isf ? 0 : (op == OP_GETI || op == OP_SETI) ? -1 - c : s->v[c];
    x.slot = isset ? GETARG_C(i) : a;
    if (isset) {
      for (j = k = 0; j < s->n; j++) {  /* the same place in any table */
        h = &s->h[j];
        if (h->key != x.key || luaJ_mutated("t2.still.store") ||
            (!isf && h->tab == x.tab && h->k < 0 && x.k < 0 && h->k != x.k))
          s->h[k++] = *h;
      }
      s->n = k;
      if (!GETARG_k(i)) { x.val = s->v[x.slot]; addhas(s, &x); }
    }
    else if ((h = findhas(s, &x)) != NULL) {
      w[0] = h->val; n = 1;
      if (s->v[h->slot] != h->val || guessdef(R, pc, a) == TY_NUM ||
          h->slot >= CT(R, pc)->off + CT(R, pc)->p->maxstacksize) h->slot = a;
      else R->still[pc - R->h] = (unsigned char)(h->slot + 1);
    }
  }
  else if (pl == P_GETUPV) { w[0] = upvalnum(V, s, R->ctxof[pc], b); n = 1; }
  else if (op == OP_MOVE) {
    n = R->retto[pc] < 0 ? 1 : GETARG_C(i);
    memcpy(w, s->v + b, (size_t)n * sizeof(int));
  }
  k = (op == OP_SELF) ? s->v[b] : 0;  /* ('b' may be no slot) */
  wrslots(R, pc, &lo, &hi);
  renew(V, s, lo, hi);
  memcpy(s->v + a, w, (size_t)n * sizeof(int));
  if (op == OP_SELF) s->v[a + 1] = k;
  if (get && h == NULL && guessdef(R, pc, a) != TY_NUM) {
    x.val = s->v[a];
    addhas(s, &x);
  }
}

/* the instructions from 'pc' on of one context, and what they call */
static int scan (Values *V, Vals *s, int pc) {
  TR *R = V->R;
  int cx = R->ctxof[pc], dead = 0, skip = 0, j, t[MAXFNS];
  for (; pc < R->vn && R->ctxof[pc] == cx; pc += 1 + skip) {
    Vals *o = V->at[pc - R->h], *sub = NULL;
    skip = 0;
    if (!inr(R, pc)) { dead = 1; continue; }
    if (o != NULL && dead) (void)copyvals(V, &s, o);
    else if (o != NULL) meetvals(V, s, o);
    if (V->seen[pc - R->h] == 2) { renew(V, s, 0, R->ns); s->n = 0; }
    else if (dead && o == NULL) continue;
    else V->seen[pc - R->h] = 1;
    valsafter(V, s, pc);
    dead = 1;
    /* (over the MMBIN or JMP that belongs to this instruction) */
    skip = R->retto[pc] < 0 && !R->inl[pc] && pc + 1 < R->vn &&
           (testTMode(GET_OPCODE(R->code[pc])) ||
            testMMMode(GET_OPCODE(R->code[pc + 1])));
    for (j = succs(R, pc, t); j-- > 0; ) {
      int to = t[j] - R->h;
      if (!inr(R, t[j])) continue;
      if (t[j] == pc + 1 + skip) dead = 0;
      else if (V->seen[to]) {
        if (V->seen[to] == 1) { V->seen[to] = 2; V->again = 1; }
      }
      else if (V->at[to] != NULL) meetvals(V, V->at[to], s);
      else if (!copyvals(V, &V->at[to], s)) return 0;
      if (R->plan[pc] == P_INLINE && R->ctxof[t[j]] != cx && !V->seen[to] &&
          (!copyvals(V, &sub, V->at[to]) || !scan(V, sub, t[j]))) return 0;
    }
  }
  return 1;
}

static int values (TR *R) {
  Values V;
  Vals s;
  size_t nb = (size_t)R->nb;
  int pc;
  memset(&V, 0, sizeof(V));
  V.R = R;
  if ((V.seen = (unsigned char *)tmem(R, nb)) == NULL) return 0;
  if (R->at > R->h) V.seen[R->at - R->h] = 2;
  do {
    V.again = 0;
    V.at = (Vals **)tmem(R, nb * sizeof(Vals *));
    R->still = (unsigned char *)tmem(R, nb);
    if (R->why != NULL) return 0;
    for (pc = 0; pc < R->nb; pc++) V.seen[pc] &= 2;
    renew(&V, &s, 0, R->ns);
    s.n = s.next = 0;
    if (!scan(&V, &s, R->h)) return 0;
  } while (V.again);
  return 1;
}
#define stillin(R,pc)	((R)->still[(pc) - (R)->h] - 1)

static void ant (TR *R) {
  int pc, k, j, lo, hi, changed, t[MAXFNS], u[6];
  unsigned char turn = 0, *chg = (unsigned char *)tmem(R, (size_t)R->nb);
  unsigned char *way = (unsigned char *)tmem(R, (size_t)R->nb);
  if (chg == NULL || way == NULL) return;
  for (pc = R->h; pc < R->vn; pc++)
    if (inr(R, pc) && succs(R, pc, t) == 2)
      way[pc - R->h] = (unsigned char)wayout(R, pc, t);
  do {
    changed = 0; if (turn < 250) turn++;
    for (pc = R->vn - 1; pc >= R->h; pc--) {
      unsigned char *o = AOUT(R, pc), *n = AIN(R, pc);
      Instruction i = R->code[pc];
      OpCode op = GET_OPCODE(i);
      int pl = R->plan[pc], a = GETARG_A(i);
      if (!inr(R, pc)) continue;
      k = succs(R, pc, t);
      if (!news(R, chg, turn, t, k)) continue;
      for (j = 0; j < k; j++)
        if (inr(R, t[j]) && way[pc - R->h] != j + 1)
          addall(o, AIN(R, t[j]), R->nant);
      if (pl == P_INLINE && op == OP_TFORCALL) {  /* 'lowinline' copies them */
        for (j = 0; j < R->ns; j++)
          ADDW(n[j == a + 4 ? a + 1 : j == a + 5 ? a + 3 : j == a + 3 ? a : j], o[j])
        ADDW(n[a], W_FUN)
        continue;
      }
      if (pl == P_INLINE && ISMM(&R->ctx[R->inl[pc]])) {  /* defines slots */
        int f = R->ctx[R->inl[pc]].off, a1 = (op == OP_SELF) ? a + 1 : f;
        if (op == OP_SETTABLE) ADDW(n[GETARG_B(i)], o[f + 1])
        if (op == OP_GETTABLE) ADDW(n[GETARG_C(i)], o[f + 1])
        for (j = 0; j < R->ns; j++)
          if ((j < f - 1 || j > f + 1 + ISMMSET(i)) && j != a1) ADDW(n[j], o[j])
        if (!ISINDEX(i)) {
          ADDW(n[OPER1(i)], o[f] | W_TAB)
          if (OPER2(i) < R->ns && (regargs(i) & 4 || !R->ctx[R->inl[pc]].skip))
            ADDW(n[OPER2(i)], o[f + 1])
          continue;
        }
        ADDW(n[MMOBJ(i)], o[f] | o[a1] | W_TAB)
        if (ISMMSET(i) && !GETARG_k(i)) ADDW(n[GETARG_C(i)], o[f + 2])
        continue;
      }
      if (pl == P_INLINE && (op == OP_TAILCALL || R->ctx[R->inl[pc]].cm)) {
        const Ctx *x = &R->ctx[R->inl[pc]];  /* function, arguments */
        int f = FUN0(x), m = GETARG_B(i);
        for (j = 0; j < R->ns; j++)
          if (!x->cm || j < f || j >= x->off + x->p->numparams || (j > f && j < f + m))
            ADDW(n[j >= f && j < f + m ? a + j - f - x->cm : j], o[j])
        ADDW(n[a], x->cm ? W_TAB : W_FUN)
        continue;
      }
      if (pl != P_BRIDGE) {
        unsigned char w[256];  /* what is asked for of the slots written */
        wrslots(R, pc, &lo, &hi);
        if (op == OP_FORLOOP || pl == P_INLINE) lo = hi = 0;
        if (op == OP_CALL && pl == P_INLINE &&
            GETARG_B(i) - 1 < R->ctx[R->inl[pc]].p->numparams) {  /* nil */
          lo = R->ctx[R->inl[pc]].off + GETARG_B(i) - 1;
          hi = R->ctx[R->inl[pc]].off + R->ctx[R->inl[pc]].p->numparams;
        }
        if (hi > R->ns) hi = R->ns;
        memcpy(w, o + lo, (size_t)(hi - lo));
        memset(o + lo, 0, (size_t)(hi - lo));
        if (addall(n, o, R->nant)) CHANGED();
        memcpy(o + lo, w, (size_t)(hi - lo));
      }
      if (op == OP_MOVE) {
        for (j = 0; j < (R->retto[pc] < 0 ? 1 : GETARG_C(i)); j++)
          ADDW(n[GETARG_B(i) + j], o[a + j] & ~W_FLT)
      }
      else if (pl == P_VARG) {
        int to, m, from = vargs(R, pc, &to, &m);
        for (j = hasvargs(R, pc) - 1; j >= 0; j--) ADDW(n[from + j], o[to + j])
      }
      else if (op == OP_GETUPVAL && !R->ctxof[pc])
        ADDW(n[R->nr + GETARG_B(i)], o[a])
      else if (op == OP_SETUPVAL)
        ADDW(n[a], o[R->nr + GETARG_B(i)] & (W_NUM | W_ARI))
      if (stillin(R, pc) >= 0) ADDW(n[stillin(R, pc)], o[a] & ~W_FLT)
      k = numuses(R, pc, u);
      for (j = 0; j < k; j++)
        ADDW(n[u[j]], (pl == P_GET || (pl == P_SET && (GETARG_k(i) || j > 0))) ? W_NUM : W_NUM | W_ARI)
      if (op == OP_DIV || op == OP_IDIV || op == OP_MOD)
        ADDW(n[GETARG_C(i)], W_DIV)
      if (pl == P_CMP || (pl == P_ARITH && ISADDMUL(op))) {
        Opnd x, y;
        operands(R, pc, &x, &y);
        for (j = 0; j < 2; j++) {
          const Opnd *q = j ? &y : &x, *z = j ? &x : &y;
          if (!q->isk && (op == OP_DIV || op == OP_DIVK ||
                          (z->isk ? z->ty : guessn(R, pc, z->slot)) == TY_FLT))
            ADDW(n[q->slot], W_FLT)
        }
      }
      if (pl == P_INLINE || pl == P_MATH || pl == P_ASSERT || pl == P_IPCALL ||
          pl == P_MIXMM || pl == P_SETMT || pl == P_TYPE)
        ADDW(n[GETARG_A(R->code[assertat(R, pc)])], W_FUN)
      if (pl == P_SETMT) ADDW(n[a + 2], W_TAB)
      for (j = 1; pl == P_ASSERT && j < GETARG_B(i) && j < GETARG_C(i); j++)
        ADDW(n[a + j], o[a + j - 1])  /* its results */
      if ((j = tabuse(R, pc)) >= 0 && !(n[j] & W_TAB) && guesstab(R, pc, j))
        ADDW(n[j], W_TAB)
    }
  } while (changed);
}

/* }====================================================== */


/*
** {======================================================
** Items, exits, stubs (EMIT)
** =======================================================
*/

static Ref ref (int kind, int v) {
  Ref r; r.kind = kind; r.v = v; return r;
}

static int newitem_ (TR *R, int st) {
  Item *it;
  if (st < 0) { R->why = "missing stencil"; return -1; }
  GROW(R, R->items, R->nitems, R->maxitems, Item, -1)
  it = &R->items[R->nitems];
  memset(it, 0, sizeof(*it));
  it->st = st;
  it->kc = it->t1pc = -1; it->ko = 127;
  it->pushed = (R->pop > 0);
  it->srcpc = R->pc; it->role = R->role;
  return R->nitems++;
}

static int hashole (int st, int h) {
  const JitStencil *s = luaJ_stencil(st);
  int k = s->nrel;
  while (--k >= 0 && (jit_strel(s)[k].target != JIT_T_HOLE || jit_strel(s)[k].id != h)) ;
  return k >= 0;
}

/* a new item; before one that takes an upvalue which may be a slot of the
   frame, its check ('upvchecks' completes it) */
static int newitem (TR *R, int st) {
  if (R->alias && st >= 0 && hashole(st, JIT_HOLE_UVB) &&
      st != JIT_ST_tr_upok && st != JIT_ST_tr_movup && st != JIT_ST_tr_chkfnu &&
      newitem_(R, hashole(st, JIT_HOLE_RB) ? JIT_ST_tr_upokc : JIT_ST_tr_upok) < 0)
    return -1;
  return newitem_(R, st);
}

/* the index in the pool of the 'n' constants 'k', one after the other */
static int poolk (TR *R, const uint64_t *k, int n) {
  int i;
  for (i = 0; i + n <= R->npool; i++)
    if (memcmp(&R->pool[i], k, (size_t)n * sizeof(uint64_t)) == 0) return i;
  GROW(R, R->pool, R->npool + n - 1, R->maxpool, uint64_t, -1)
  memcpy(&R->pool[R->npool], k, (size_t)n * sizeof(uint64_t));
  R->npool += n;
  return R->npool - n;
}
static int poolf (TR *R, lua_Number x) {
  uint64_t b; memcpy(&b, &x, 8); return poolk(R, &b, 1);
}
static int pooli (TR *R, lua_Integer x) {
  uint64_t b = (uint64_t)x; return poolk(R, &b, 1);
}

/* an item with the constant 'k' of the pool; done? */
static int kitem (TR *R, int st, int k) {
  int it = newitem(R, st);
  if (it >= 0) R->items[it].kc = k;
  return it >= 0;
}

/* the same as an address, for more holes; or NULL */
static Item *item (TR *R, int st) {
  int it = newitem(R, st);
  return it < 0 ? NULL : &R->items[it];
}

static int slotitem (TR *R, int st, int slot) {
  int it = newitem(R, st);
  if (it >= 0) R->items[it].ra = SLOTS(slot);
  return it;
}

/* an item on upvalue 's' (a slot after the frame's) of the running closure */
static int upvitem (TR *R, int st, int s) {
  int it = newitem(R, st);
  if (it >= 0) R->items[it].uvb = UPVOFF(s - R->nr);
  return it;
}

static Snap snap (TR *R) {
  Snap s;
  s.st = (State *)tmemraw(R, (size_t)R->ns * sizeof(State));
  s.reg = (signed char *)tmemraw(R, (size_t)R->ns);
  if (s.st == NULL || s.reg == NULL) { s.st = NULL; return s; }
  memcpy(s.st, R->cur, (size_t)R->ns * sizeof(State));
  memcpy(s.reg, R->creg, (size_t)R->ns);
  return s;
}

/* an exit with the current state: to tier 1 or the interpreter at 'tpc',
   or a failed guard on 'slot' */
static Ref newexit (TR *R, int kind, int tpc, int gpc, int slot, int hoist) {
  int i, s;
  Exit *x;
  if (R->mode != M_EMIT) return ref(K_NEXT, 0);
  for (i = 0; i < R->nexits; i++) {
    x = &R->exits[i];
    if (x->kind != kind || x->tpc != tpc || x->slot != slot ||
        x->gpc != gpc || x->hoist != hoist || x->pushed != R->pop ||
        x->back || x->room || R->alone) continue;
    for (s = 0; s < R->ns; s++) {
      int v = x->s.st[s], c = R->cur[s];
      if (!((v | c) & ST_DIRTY)) continue;
      if ((v != c || ((v & ST_REG) && x->s.reg[s] != R->creg[s]))) break;
      if ((v & PENDING) && (x->s.st[SRC(v)] != R->cur[SRC(v)] ||
                            x->s.reg[SRC(v)] != R->creg[SRC(v)])) break;
    }
    if (s == R->ns || luaJ_mutated("t2.exit.share")) return ref(K_EXIT, i);
  }
  GROW(R, R->exits, R->nexits, R->maxexits, Exit, ref(K_EXIT, -1))
  x = &R->exits[R->nexits];
  x->kind = kind; x->tpc = tpc; x->gpc = gpc; x->slot = slot;
  x->hoist = hoist; x->item = -1; x->pushed = R->pop; x->room = x->back = 0;
  x->s = snap(R);
  if (x->s.st == NULL) return ref(K_EXIT, -1);
  return ref(K_EXIT, R->nexits++);
}

#define TYC(ty)		("?ift"[ty])  /* in names of stencils */

/* item 'it' leaves through X0 to 'x' */
static int exititem (TR *R, int it, Ref x) {
  if (it < 0) return 0;
  R->items[it].x0 = x;
  return 1;
}

/* put(st, slot): a new item about 'slot' (or an upvalue), whose other holes the
   caller sets, or NULL.  Until EMIT that is one that nobody sees, and 'st' is
   not evaluated.  chk(st, slot, x): it leaves through X0 to 'x' */
static Item *put_ (TR *R, int st, int slot) {
  int it = slot >= R->nr ? upvitem(R, st, slot) : slotitem(R, st, slot);
  return it < 0 ? NULL : &R->items[it];
}
static Item *chk_ (TR *R, int st, int slot, Ref x) {
  Item *t = put_(R, st, slot);
  if (t != NULL) t->x0 = x;
  return t;
}
static Item *noitem (TR *R) { return &R->none; }
#define put(R,st,slot)  \
	((R)->mode != M_EMIT ? noitem(R) : put_(R, st, slot))
#define chk(R,st,slot,x)  \
	((R)->mode != M_EMIT ? noitem(R) : chk_(R, st, slot, x))

static int jump (TR *R, Ref to) {
  Item *t = item(R, JIT_ST_t2_jmp);
  if (t == NULL) return 0;
  if (t > R->items && t[-1].st == JIT_ST_t2_poll &&
      R->nodes[R->n].item != R->nitems - 1) {
    t[-1].st = JIT_ST_t2_pollj;  /* one branch: back, else to the exit */
    t[-1].target = to; to = t[-1].x0;
  }
  t->target = to;
  return 1;
}
/* before a jump back to 'pc': with hooks on, the interpreter goes on */
static int poll (TR *R, int pc) {
  return exititem(R, newitem(R, JIT_ST_t2_poll),
                  newexit(R, EX_INTERP, pc, 0, 0, 0));
}

static int storeslot (TR *R, int ty, int reg, int slot) {
  return slotitem(R, stidx("t2_st%c_%d", TYC(ty), reg), slot) >= 0;
}

/* load slot (or upvalue) 's' into 'reg'; 'known': its tag is known */
static int loaditem (TR *R, int s, int ty, int known, int reg) {
  if (s >= R->nr) return upvitem(R, stidx("tm_getup%c_%d", TYC(ty), reg), s);
  return slotitem(R, stidx("t2_l%c%c_%d", "dm"[known != 0], TYC(ty), reg), s);
}

/* (EMIT) the value of 'b', a slot or upvalue, into the memory of slot 'k' */
static int copymem (TR *R, int k, int b) {
  Item *t;
  int ty = TYPE(R->cur[b]);
  if (ty != 0 && (R->cur[b] & ST_REG)) return storeslot(R, ty, R->creg[b], k);
  if (!(t = item(R, b >= R->nr ? JIT_ST_tr_movup : ty == 0 ? JIT_ST_t2_movemem :
                                 stidx("t2_movemem_%c", TYC(ty))))) return 0;
  t->ra = SLOTS(k);
  if (b >= R->nr) t->uvb = UPVOFF(b - R->nr);
  else t->rb = SLOTS(b);
  return 1;
}

/* bring the memory of slot 's' up to date; its register (or that it is a
   copy) stays valid */
static int real (TR *R, int k);
static int copyinto (TR *R, int pc);
static int putfn (TR *R, int s, uint64_t fn, int st) {
  Item *t = put(R, st, s);
  if (t != NULL) t->pc0 = t->pc1 = fn;
  return t != NULL;
}
static int flush1 (TR *R, int s) {
  if (ISVT(R->cur[s]) && !real(R, SRC(R->cur[s]))) return 0;
  if (!(R->cur[s] & ST_DIRTY)) return 1;
  if (R->cur[s] & ST_FNK) {
    int k = SRC(R->cur[s]);
    R->cur[s] = 0;
    return luaJ_mutated("t2.known.store") || putfn(R, s, R->fnk[k], R->fnkst[k]);
  }
  R->cur[s] &= (State)~ST_DIRTY;
  if (R->mode != M_EMIT) return 1;
  if (R->cur[s] & ST_COPY) return copymem(R, s, SRC(R->cur[s]));
  if (R->cur[s] & ST_SUM) {
    int b = SRC(R->cur[s]);
    Item *t = put(R, (R->cur[b] & ST_REG) ? stidx("t2_sts_%d", R->creg[b])
                                                : JIT_ST_t2_sts_m, s);
    if (t == NULL) return 0;
    t->rb = SLOTS(b);
    t->ko = OFF(R->cur[s]);
    return 1;
  }
  return storeslot(R, TYPE(R->cur[s]), R->creg[s], s);
}

/* }====================================================== */


/*
** {======================================================
** Nodes, routes and edges
** =======================================================
*/

static int newnode (TR *R, int pc, int ver, uint64_t key) {
  TNode *n;
  int *at = &R->nodeof[(pc - R->h) * TR_PCNODES + ver];
  if (R->nnodes >= R->maxnodes) return -1;
  n = &R->nodes[R->nnodes];
  memset(n, 0, sizeof(*n));
  n->pc = pc; n->item = -1; n->steady = ver; n->next = -1; n->key = key;
  n->in = (State *)tmem(R, (size_t)R->ns * (2 * sizeof(State) + 1));
  if (n->in == NULL) return -1;
  n->out = n->in + R->ns;
  n->forced = (unsigned char *)(n->out + R->ns);
  n->facts = (Facts *)tmem(R, (size_t)R->ns * sizeof(Facts));
  if (n->facts == NULL) return -1;
  if (*at >= 0) R->nmore++;
  while (*at >= 0) at = &R->nodes[*at].next;
  *at = R->nnodes;
  return R->nnodes++;
}

/* did a check of slot 's' on an edge to 'pc' fail, or on one to an instruction
   before it, when the slot had the same value?  (-1: any slot) */
static int nohoist (TR *R, int pc, int s, int fb) {
  int i, q, lo, hi;
  Ctx *c = CT(R, pc);
  for (i = 0; i < R->v->nfb; i++) {
    const TRFb *f = &R->v->fb[i];
    if (f->ty != fb || f->p != c->p || (s >= 0 && f->slot != s - c->off) ||
        f->pc > pc - c->start) continue;
    for (q = c->start + f->pc; q < pc; q++) {
      if (!inr(R, q) || R->loop[q] != R->loop[pc]) break;
      if (R->inl[q]) continue;
      wrslots(R, q, &lo, &hi);
      if (s >= lo && s < hi) break;
    }
    if (q == pc) return 1;
  }
  return 0;
}

/* what the state 'v' of slot 'k' in 's' is once a pending copy is done */
static int settled (const State *s, int k) {
  int v = s[k];
  if (v & PENDING) {
    int f = s[SRC(v)];
    return (f & ST_REG) ? (TYPE(f) | ST_REG | (v & ST_DIRTY))
                        : (v & ST_SUM) ? TY_INT : TYPE(f);
  }
  return v;
}

/* the state of 's', with the state 'v', without a register */
static int noreg (TR *R, int s, int v) {
  return s < R->nr ? TYPE(v) : ISARR(R, s) ? 0 : ST_OK;
}

static int addmixed (TR *R, int s);
/* the state at the start of 'N' of a slot that has the states 'v' on an
   edge and 'o' on the others; 'w': what the code after N asks for */
static int meet (TR *R, TNode *N, int k, int v, int o, int w,
                 unsigned char *forced) {
  int both = TYPE(v) && TYPE(o);
  if (*forced || v == o) return o;
  if (both && TYPE(v) != TYPE(o)) {
    int turn = R->pc >= N->pc;
    if (k < R->nf && turn) R->both[k] = 1;
    if ((w & W_FLT) && k < R->nf && TYPE(v) + TYPE(o) == TY_INT + TY_FLT &&
        (turn || R->loop[N->pc] >= 0)) (void)addmixed(R, k);  /* (a sum from 0 on) */
    *forced = 1;
    return luaJ_mutated("t2.meet.type") ? o : 0;
  }
  if ((v & ST_REG) && (o & ST_REG)) return o | v;
  if (!both && k < R->nf && R->both[k] && TYPE(v | o) != TY_TAB) {
    *forced = 1; return 0;
  }
  if ((v | o) & ST_REG) {
    int rg = (v & ST_REG) ? v : o, mm = (v & ST_REG) ? o : v;
    if (WANTS(w, TYPE(rg)) && !nohoist(R, N->pc, k, FB_NOHOIST)) return rg;
    return (TYPE(mm) == TYPE(rg)) ? TYPE(rg) : 0;
  }
  if (TYPE(v) == TYPE(o)) return o;
  /* known on one side: checked on the edges of the other */
  return (WANTS(w, TYPE(v | o)) && !nohoist(R, N->pc, k, FB_NOHOIST)) ? TYPE(v | o) : 0;
}

#define LV(R,pc)	((R)->live + (size_t)((pc) - (R)->h) * 4)
#define BIT(b,s)	((b)[(s) >> 6] >> ((s) & 63) & 1)
#define SETBIT(b,s)	((b)[(s) >> 6] |= (uint64_t)1 << ((s) & 63))
#define CLRBIT(b,s)	((b)[(s) >> 6] &= ~((uint64_t)1 << ((s) & 63)))

static inline void vdrop (TR *R, int pc);
static void vedge (TR *R, const State *d, int pc);
static int vfree (TR *R, State *d, Facts *facts);
static void vmerge (TR *R, int m, const State *s, const State *old);
#define VMETA(o)	((o)->f + (o)->n)  /* slot of the metatable */

/* is there a pending copy now?  (Mostly not) */
static int anycopy (const TR *R) {
  int s;
  State x = 0;
  for (s = 0; s < ((R->nr + 7) & ~7); s++) x |= R->cur[s];
  return x & PENDING;
}

/* is there a virtual table in 'd', or a rest of one?  (Mostly not) */
static int hasvirt (const TR *R, const State *d) {
  int s;
  State x = 0, y = 0;
  if (R->nv == 0) return 0;
  for (s = 0; s < R->nf; s++) x |= d[s];
  for (; s < R->nr - R->nroom; s++) y |= d[s];
  return ISVT(x) || y != 0;
}

/* does upvalue 's' have the running closure? ('tr_upself') */
static int selfupv (TR *R, int s) {
  const TValue *v = R->cl->upvals[s - R->nr]->v.p;
  return R->r->fun && !isvararg(R->p) && ttisLclosure(v) && clLvalue(v) == R->cl;
}

/* is slot 's' a value that only another loop than that of 'pc' keeps?  (It
   needs no register there) */
static int leftkept (TR *R, int s, int pc) {
  return R->nkept && ISKEPT(R, s) && R->kept[s - KEPT(R)].h != R->loop[pc];
}

/* the state 's' as the target sees it: a clean register that no one uses
   before the next bridge is dropped */
static int ismixed (const TR *R, int s) {
  int i;
  for (i = 0; i < R->nmixed && R->mixed[i] != s; i++) ;
  return i < R->nmixed;
}
static void merge (TR *R, int m, const State *s) {
  TNode *N = &R->nodes[m];
  State *d = IN(R, m);
  unsigned char *F = FORCED(R, m), *A = R->tmpw;
  int k, changed = 0, virt = hasvirt(R, s) || hasvirt(R, d);
  Facts first = N->dirty == 0 ? ~(Facts)0 : 0, diff = 0;
  Facts lax = !first && luaJ_mutated("t2.fact.meet") ? ~(Facts)0 : 0;
  if (virt) memcpy(R->vsave, d, (size_t)R->ns * sizeof(State));
  memcpy(A, AIN(R, N->pc), (size_t)R->ns);
  for (k = 0; k < R->nr; k++)  /* a use of a copy is one of its source */
    if (s[k] & PENDING) A[SRC(s[k])] |= AIN(R, N->pc)[k] & ~W_FLT;
  for (k = R->ns - 1; k >= 0; k--) {  /* (sources that are upvalues first) */
    int v = s[k], o = d[k], n, up;
    if (v == o && (v == 0 || (N->dirty != 0 && !(v & (ST_REG | PENDING))))) continue;
    up = (k >= R->nr && k != ROOM(R));
    if (v != 0 && leftkept(R, (v & PENDING) ? SRC(v) : k, N->pc))
      v = (v & PENDING) ? settled(s, k) : 0;
    if ((v & (ST_REG | ST_DIRTY)) == ST_REG &&
        !WANTS(A[k], TYPE(v)))
      v = noreg(R, k, v);
    if (N->dirty == 0) n = ((v & ST_REG) && nohoist(R, N->pc, k, FB_NOHOIST)) ?
                            (N->key ? noreg(R, k, v) : 0) : v;
    else if (v == o) n = o;
    else if (ISARR(R, k) || ((v | o) & (ST_VIRT | ST_FNK)) ||
             (ISKEPT(R, k) && (!v || !o)) ||
             (k < R->nf && !BIT(LV(R, N->pc), k))) n = 0;
    else if (!TYPE(settled(s, k)) != !TYPE(settled(d, k)) && ismixed(R, k))
      n = 0;  /* (a check on the edge would fail by turns) */
    else if (SAMECOPY(v, o)) n = v | o;
    else if (up && ((v && o) || selfupv(R, k))) n = (v && o) ? ST_OK : 0;
    else
      n = meet(R, N, k, settled(s, k), settled(d, k), A[k], &F[k]);
    if (up && !(n & (ST_REG | ST_OK))) n = 0;
    if ((n & ST_COPY) && SRC(n) >= R->nr && d[SRC(n)] == 0) n = 0;
    if (n != o) { d[k] = (State)n; changed = 1; }
  }
  for (k = 0; k < R->ns; k++) {  /* (a loop without jumps: vectors) */
    Facts f = (N->facts[k] | first) & (R->facts[k] | lax);
    diff |= f ^ N->facts[k];
    N->facts[k] = f;
  }
  if (diff != 0) changed = 1;
  for (k = KEPT(R); k < R->nr; k++)
    if (d[k] == 0 && N->facts[k]) { N->facts[k] = 0; changed = 1; }
  if (virt) {
    State *old = R->vsave;
    vmerge(R, m, s, old);
    changed |= memcmp(d, old, (size_t)R->ns * sizeof(State)) != 0;
  }
  if (!changed && N->dirty != 0) return;
  N->dirty = 2;
  if (m < R->back) R->back = m;
}

/*
** Facts.  Between two bridges no hash part is resized, no collection runs and no
** other code: what does that is a bridge, or a slow path, which leaves ('back':
** an array part may grow).  A
** node keeps its place, its key, and the type of its value, but for a store
** of any value to a string key ('nofacts'), which may change the type or put
** a new key in a node without a value.  Stores from number registers keep the
** type.  Facts belong to values: a slot that changes gets those of the new one.
** The floats of a loop go with a store of another type by an integer key, and
** when it starts again, with another range ('noitems').  An item that has a
** value keeps one until a store of what may be nil, and is known by a slot,
** until that changes ('newvalues').
*/
#define nofacts(R)	memset((R)->facts, 0, (size_t)(R)->ns * sizeof(Facts))

/* forget the facts 'f' about any slot */
static void forget (TR *R, Facts f) {
  int s;
  R->gone[R->pc] |= f;
  for (s = 0; f && s < R->ns; s++) R->facts[s] &= ~f;
}

/* the slots 'lo' to 'hi' - 1 get other values: forget what is known of the old
   ones, and the items that have them as keys (returned) */
static Facts newvalues (TR *R, int lo, int hi) {
  Facts f = 0, m;
  int s;
  for (m = R->itemf; m; m &= m - 1) {
    int k = (int)(R->layout[__builtin_ctzll(m)].nc & 0xff);
    if (k >= lo && k < hi) f |= m & -m;
  }
  if (luaJ_mutated("t2.item.key")) f = 0;
  forget(R, f);
  for (s = 0; s < R->narr && !luaJ_mutated("t2.arr.slot"); s++)
    if (R->arrof[s] >= lo && R->arrof[s] < hi) {
      if (R->arrof[s] < R->nr) R->cur[ARRS(R) + s] = 0;  /* (else 'forgetupv') */
      R->facts[ARRS(R) + s] = 0;
    }
  for (s = lo; s < hi && s < R->ns; s++) R->facts[s] = 0;
  return f;
}

/* forget the items of loop 'l', or of all (-1) */
static void noitems (TR *R, int l) {
  Facts f = 0;
  int i;
  for (i = 0; i < R->nlayout; i++) {
    const Layout *y = &R->layout[i];
    if (y->key == NULL && (l < 0 || (int)(y->nc & 0xff) == l)) f |= (Facts)1 << i;
  }
  forget(R, f & ~R->itemf);
}

static int layoutcl (TR *R, uint32_t nc, const void *key, const void *key2,
                     int ty, const LClosure *cl);
static uint32_t fixed (TR *R, int h, int s);
static Kept place (TR *R, int h, int pc);
static int newkept (TR *R, const Kept *v);
#define layoutof(R,nc,key,ty)	layoutcl(R, nc, key, NULL, ty, NULL)
#define hasfact(R,s,i)	((i) < MAXFACTS && ((R)->facts[s] >> (i) & 1))

/* the index of a loop, or what may be added, changes: no slot has a sum of them */
static void noindex (TR *R) {
  Facts f = 0;
  int i;
  for (i = 0; i < R->nlayout; i++) if (R->layout[i].ty == LY_INDEX) f |= FACT(i);
  forget(R, f);
}

/* from those before the current instruction to those after it */
static void factsafter (TR *R) {
  int pc = R->pc, op = GET_OPCODE(R->code[pc]), a = GETARG_A(R->code[pc]);
  int lo, hi, b = getarg(R->code[pc], POS_B, SIZE_B);
  Facts f = (op == OP_MOVE || op == OP_SELF) ? R->facts[b] :
            (op == OP_GETUPVAL && !R->ctxof[pc]) ? R->facts[R->nr + b] : 0;
  if (R->inl[pc] || (R->retto[pc] >= 0 && !ISBOOL(op)) || ISVARG(R, pc) ||
      luaJ_mutated("t2.fact.slot")) return;
  if (R->iscopy || R->asks) return;
  wrslots(R, pc, &lo, &hi);
  f &= ~newvalues(R, lo, hi);
  if (op == OP_GETUPVAL && !R->ctxof[pc] && GET_OPCODE(R->code[pc + 1]) == OP_SELF)
    f |= FACT(layoutof(R, (uint32_t)b, R->p, LY_UPVAL));  /* ('lowself') */
  if (f) R->facts[a + (op == OP_SELF)] = f;
  if (R->selff) R->facts[a] = R->selff;
  if (R->isdiv >= 0) R->facts[a] |= FACT(R->isdiv);
  if (op == OP_FORPREP && !luaJ_mutated("t2.fact.loop")) noitems(R, a);
  if (op == OP_FORLOOP) noindex(R);  /* (there is no other way out: 'lend') */
}

/* does the state 's' at a back-edge know more than node 'n', the loop's
   start: values not stored yet, other types of numbers, facts? */
static int knowsmore (TR *R, const State *s, int n) {
  const State *d = IN(R, n);
  const unsigned char *A = AIN(R, R->nodes[n].pc);
  int k;
  for (k = 0; k < R->nr; k++) {
    int x = TYPE(settled(d, k)), y = TYPE(settled(s, k));
    if (((s[k] & ST_DIRTY) && !(d[k] & ST_DIRTY)) ||
        ((A[k] & W_NUM) && x && y && x != y) ||
        (R->facts[k] & ~R->nodes[n].facts[k]) ||
        (ISKEPT(R, k) && s[k] && !d[k] && !leftkept(R, k, R->nodes[n].pc))) return 1;
  }
  for (; k < R->ns; k++)  /* (globals) */
    if ((R->facts[k] & ~R->nodes[n].facts[k]) ||
        (((R->cend && k == CARRY(R) + 1) ||
          (ISARR(R, k) && (A[k] & W_NUM) && k < CARRY(R))) && s[k] && !d[k])) return 1;
  return 0;
}

/* the facts that are checks of methods, or of what is of type 'ty' */
static Facts ofmeth (TR *R, int ty) {
  Facts f = 0;
  int i;
  for (i = 0; i < R->nlayout; i++)
    if (R->layout[i].ty == LY_METHOD || R->layout[i].ty == ty) f |= FACT(i);
  return f;
}

/* does what is in slot 's' stay there in loop 'h'? */
static int lasting (TR *R, int h, int s) {
  return s < R->nf ? !BIT(&R->lw[h * 4], s) : !(R->lw[h * 4 + 3] >> 63);
}

/* An iteration of loop 'h' that is not a steady one ends: does it lack the check
   of a method or class, of an object that stays in its slot, that others made ('want')?
   Then the next one is not steady either, so that a method called behind a
   condition is looked up once.  What is wanted has to be known from the start:
   when it grows, and the steady node 'm' exists, the analysis begins again */
static int lacks (TR *R, int h, int m) {
  Facts all = 0, f, of = ofmeth(R, LY_CLASS);
  int s;
  for (s = 0; s < R->ns; s++) all |= R->facts[s];
  for (s = 0; s < R->ns && R->mode == M_ANALYZE; s++)
    if ((f = R->facts[s] & of & ~R->want[h]) != 0 && lasting(R, h, s)) {
      if (m >= 0) R->again = 1;
      R->want[h] |= f;
    }
  for (s = 0; s < R->nkept; s++)  /* (and what upvalues of functions have) */
    if (R->kept[s].op == KUPVAL && R->kept[s].h == h) {
      if (!R->cur[KEPT(R) + s]) { if (R->wantk[h] >> s & 1) return 1; }
      else if (!(R->wantk[h] >> s & 1) && R->mode == M_ANALYZE) {
        if (m >= 0) R->again = 1;
        R->wantk[h] |= 1u << s;
      }
    }
  return (R->want[h] & ~all) != 0;
}

/* The ways through a counted loop meet at its FORLOOP, at node 'n': when some
   lack such a check, they have to be told apart there, not after it */
static void waysmeet (TR *R, int h, int tpc, int n) {
  Facts of;
  int s;
  if (GET_OPCODE(R->code[tpc]) != OP_FORLOOP || R->mode != M_ANALYZE || n < 0) return;
  for (s = 0, of = ofmeth(R, LY_METHOD); s < R->ns; s++)
    if (((R->facts[s] ^ R->nodes[n].facts[s]) & of) && lasting(R, h, s)) {
      R->lhead[h] = tpc; R->again = 1;
      return;
    }
}

/*
** Ways.  A slot that has integers at times and floats at others is asked for its
** type where it is used first ('askway'); from there on the code for each type
** is on its own, until the slot is dead or gets another value.  So there may be
** several nodes for a pc, told apart by the types ('key') of the slots in
** 'mixed' that are read later.
*/
static uint64_t waykey (TR *R, int tpc, const State *s) {
  uint64_t key = 0;
  int i, j;
  for (i = 0; i < R->nmixed; i++) {
    int k = R->mixed[i], v = settled(s, k), ty = TYPE(v);
    if (ty == 0) continue;
    if (k < R->nf ? BIT(LV(R, tpc), k) : !leftkept(R, k, tpc)) j = 0;
    else  /* (or a copy of it) */
      for (j = 0; j < R->nf && !((s[j] & PENDING) && SRC(s[j]) == k &&
                                 BIT(LV(R, tpc), j)); j++) ;
    if (j < R->nf) key |= (uint64_t)ty << 2 * i;
  }
  return key;
}

/* from now on slot 's' tells nodes apart: its number in 'mixed', or -1 */
static int addmixed (TR *R, int s) {
  int i;
  for (i = 0; i < R->nmixed; i++) if (R->mixed[i] == s) return i;
  if (i == MAXMIXED || R->mode != M_ANALYZE) return -1;
  R->mixed[R->nmixed++] = (short)s;
  R->again = 1;
  return i;
}

/* the node of 'tpc', steady or not, for 'key', or -1; 'make': a new one, but
   when there are many the one for all others */
static int nodefor (TR *R, int tpc, int steady, uint64_t key, int make) {
  int n, k = 0, any = -1, first = R->nodeof[(tpc - R->h) * TR_PCNODES + steady];
  for (n = first; n >= 0; n = R->nodes[n].next, k++) {
    if (R->nodes[n].key == key) return n;
    if (R->nodes[n].key == ANYWAY) any = n;
  }
  if (!make || any >= 0) return any;
  if (k >= MAXWAYS || (k > 0 && R->nmore >= R->nb)) key = ANYWAY;
  return newnode(R, tpc, steady, key);
}

/* the node of 'tpc' for state 's' */
static int route (TR *R, int tpc, const State *s) {
  int h = R->loop[tpc], steady = R->nodes[R->n].steady, v0, v1;
  uint64_t key = R->nmixed ? waykey(R, tpc, s) : 0;
  int make = R->mode == M_ANALYZE;
  if (R->asks) return nodefor(R, tpc, steady, key, make);
  if (h >= 0 && h == R->loop[R->nodes[R->n].pc] && tpc != R->lhead[h])
    waysmeet(R, h, tpc, nodefor(R, tpc, steady, key, 0));
  v0 = nodefor(R, tpc, 0, key, 0); v1 = nodefor(R, tpc, 1, key, 0);
  if (h >= 0 && h == R->loop[R->nodes[R->n].pc] &&
      (steady || (tpc == R->lhead[h] && !lacks(R, h, v1)))) {
      /* (only its end jumps there) */
    if (v1 < 0 && make &&
        (tpc != R->lhead[h] || v0 < 0 || knowsmore(R, s, v0)))
      v1 = nodefor(R, tpc, 1, key, 1);
    if (v1 >= 0) return v1;
  }
  return (v0 >= 0 || v1 >= 0 || !make) ? (v0 >= 0 ? v0 : v1)
                                       : nodefor(R, tpc, 0, key, 1);
}

static int webfind (TR *R, int x) {
  int r;
  while ((r = R->web[x]) != x) x = R->web[x] = R->web[r];
  return x;
}
static void webjoin (TR *R, int a, int b) {
  a = webfind(R, a); b = webfind(R, b);
  if (a != b) { R->web[b] = a; R->wwt[a] += R->wwt[b]; }
}
#define WIN(R,n,s)	(2 * ((n) * (R)->ns + (s)))
#define WOUT(R,n,s)	(WIN(R,n,s) + 1)

/* (EMIT) the register planned for 's', of type 'ty', after this node; or -1
   (also when it was planned with another type: its number is a register of
   the other class, which may be in use) */
static int outreg (TR *R, int s, int ty) {
  if (TYPE(OUT(R, R->n)[s]) != ty && !luaJ_mutated("t2.out.type")) return -1;
  return R->wcol[webfind(R, WOUT(R, R->n, s))];
}

/* give 's' the state "in a register" as the out-state of this node;
   returns its register, or -1 when it lives typed in its slot */
static int setreg (TR *R, int s, int ty, int dirty) {
  if (R->mode == M_EMIT) {
    int c = outreg(R, s, ty);
    if (c < 0) {
      R->cur[s] = (State)noreg(R, s, ty);
      return -1;
    }
    R->creg[s] = (signed char)c;
  }
  R->cur[s] = (State)(ty | ST_REG | (dirty ? ST_DIRTY : 0));
  return R->mode == M_EMIT ? R->creg[s] : 0;
}

/* (EMIT) item 'it' is a check of 'slot' for the instruction at 'pc' (with
   'hoist': on an edge to it): it leaves through X0 */
static int guarditem (TR *R, int it, int pc, int slot, int hoist) {
  return exititem(R, it, newexit(R, EX_GUARD, pc, pc, slot, hoist));
}

/* (EMIT) the value of slot 's' (or an upvalue), of type 'ty', into 'reg', or
   -1: it stays there; unless this is 'known', its type is checked */
static int typeditem (TR *R, int s, int ty, int known, int reg, int pc,
                      int slot, int hoist) {
  int it = (reg < 0) ? slotitem(R, stidx("t2_chk%c", TYC(ty)), s)
                     : loaditem(R, s, ty, known, reg);
  return known ? it >= 0 : guarditem(R, it, pc, slot, hoist);
}

/* (EMIT) register 'd' := register 's', of type 'ty' */
static int movereg (TR *R, int ty, int d, int s) {
  return d == s || newitem(R, stidx(ty == TY_FLT ? "t2_fmov_%d_%d"
                                                 : "t2_imov_%d_%d", d, s)) >= 0;
}

/* (EMIT) register 'd', which has the source of the pending 'v', := its value */
static int addsum (TR *R, int d, int v) {
  if (!(v & ST_SUM) || luaJ_mutated("t2.sum.add")) return 1;
  return kitem(R, stidx("t2_iop_add_%d_k", d),
               pooli(R, (lua_Integer)OFF(v) - 127));
}

/* 'k' is no copy any more, but a value in memory */
static int endcopy (TR *R, int k) {
  int n;
  if (!flush1(R, k)) return 0;
  n = settled(R->cur, k);
  R->cur[k] = (State)((n & ST_REG) ? TYPE(n) : n);
  return 1;
}

/* slot 'b' (or every upvalue, 'b' == nr) is about to change: its pending
   copies get their value.  The first one, in a register if 'b' is in one,
   is the source of the others from now on */
static int killcopies (TR *R, int b) {
  int k, last = b < R->nr ? b : R->ns, any = 0;
  for (k = 0; k < R->nr; k++)  /* (without jumps: vectors) */
    any |= (R->cur[k] & PENDING) && SRC(R->cur[k]) >= b && SRC(R->cur[k]) <= last;
  if (!any) return 1;
  if (b < R->nr ? luaJ_mutated("t2.copy.kill") : luaJ_mutated("t2.copy.killup"))
    return 1;
  for (k = 0; k < R->nr; k++) {
    int v = R->cur[k], f, j, c;
    if (!(v & PENDING) || (b < R->nr ? SRC(v) != b : SRC(v) < b)) continue;
    f = R->cur[SRC(v)];
    if (R->mode != M_EMIT) {
      int rg = (f & ST_REG) && ((v & ST_DIRTY) ||
                                WANTS(AOUT(R, R->pc)[k], TYPE(f)));
      if (rg) setreg(R, k, TYPE(f), v & ST_DIRTY);
      else if (!endcopy(R, k)) return 0;
      if (R->mode == M_MARK && rg)
        R->wwt[webfind(R, WOUT(R, R->n, k))] += R->w;
    }
    else if ((OUT(R, R->n)[k] & ST_REG) &&
             TYPE(OUT(R, R->n)[k]) == TYPE(f) &&  /* (else it is planned for
                       the value that 'k' gets now, or a check could leave in
                       the middle of several moves) */
             (c = R->wcol[webfind(R, WOUT(R, R->n, k))]) >= 0) {
      int ty = TYPE(f);
      if (f & ST_REG) {
        if (!movereg(R, ty, c, R->creg[SRC(v)])) return 0;
      }
      else if (!typeditem(R, SRC(v), ty, 1, c, R->pc, k, 0))
        return 0;  /* (the source found no register) */
      if (!addsum(R, c, v)) return 0;
      setreg(R, k, ty, v & ST_DIRTY);
    }
    else if (!endcopy(R, k)) return 0;
    for (j = k + 1; j < R->nr; j++)
      if (SAMECOPY(R->cur[j], v))
        R->cur[j] = (State)(COPYOF(k) & (R->cur[j] | ~ST_DIRTY));
  }
  return 1;
}

/* the same for the slots 'lo' to 'hi' - 1.  (Twice: the new source of the
   first time may be one of them) */
static int killslots (TR *R, int lo, int hi) {
  int s, k;
  for (k = 0; k < 2; k++)
    for (s = lo; s < hi && s < R->nr; s++)
      if (!killcopies(R, s)) return 0;
  return 1;
}

/* slot 'a' gets the value of 'b' (or of an upvalue): a pending copy.  All
   copies are made here, for the order matters: where 'b' has its value is
   looked up now, not before other slots were killed; it may be in 'a'
   already; and what was a copy of 'a' must get its value first */
static int copyslot (TR *R, int a, int b) {
  b = srcof(R, b);
  if (a == b) return 1;
  if ((R->cur[b] & ST_SUM) && !luaJ_mutated("t2.sum.copy") && !endcopy(R, b))
    return 0;
  if (!killcopies(R, a)) return 0;
  newvalues(R, a, a + 1);
  R->cur[a] = (R->cur[b] & (ST_VIRT | ST_FNK)) ? R->cur[b] : (State)COPYOF(b);
  R->facts[a] = R->facts[b];
  return 1;
}

/* a store into an upvalue may change any other (two may be one variable) */
static void forgetupv (TR *R) {
  Facts f = 0;
  int s;
  for (s = 0; s < R->nlayout; s++)  /* (what is known through one) */
    if ((R->layout[s].ty == LY_UPVAL && !luaJ_mutated("t2.upv.what")) ||
        (R->layout[s].ty == LY_FROM && !luaJ_mutated("t2.get.upv")))
      f |= FACT(s);  /* (those of ROOM, as LY_GET, go in 'wrslots') */
    else if ((R->layout[s].ty == LY_METHOD ||
         (R->layout[s].ty == LY_GLOBAL && !luaJ_mutated("t2.glob.upv"))) &&
        R->layout[s].nc != 0) f |= FACT(s);
  if (!luaJ_mutated("t2.mm.upv")) forget(R, f);
  if (luaJ_mutated("t2.upv.store")) return;
  for (s = R->nr; s < ROOM(R); s++) R->cur[s] = 0;
}

/* slot 'a' gets any value, in memory */
static int defmem (TR *R, int a) {
  if (!killcopies(R, a)) return 0;
  R->cur[a] = 0;
  return 1;
}

/* does a pending copy 'f' go to a register on an edge to state 't'? */
#define edgereg(R,f,t)	(((f) & PENDING) && ((t) & ST_REG) &&  \
	((R)->cur[SRC(f)] & ST_REG) && TYPE((R)->cur[SRC(f)]) == TYPE(t))

/* is slot 's' the source of a pending copy in the state 'd'? */
static int issource (TR *R, const State *d, int s) {
  int k;
  for (k = 0; k < R->nr; k++)
    if ((d[k] & PENDING) && SRC(d[k]) == s) return 1;
  return 0;
}

static int checkgiven (TR *R, int m, const Given *g, unsigned all);

/* load or check the slots so that the state R->cur becomes the in-state
   of node m (EMIT), and the facts of 'given' in 'need'; guards leave to tier 1
   at m's pc */
static int fixup (TR *R, int m, unsigned need) {
  unsigned all;
  State *d = IN(R, m);
  int s, tpc = R->nodes[m].pc;
  R->vpc = tpc;
  if (!need && memcmp(R->cur, d, (size_t)R->ns * sizeof(State)) == 0) return 1;
  for (all = need; need; need &= need - 1)
    if (!checkgiven(R, m, &R->given[__builtin_ctz(need)], all)) return 0;
  for (s = R->nv ? 0 : R->nr; s < R->nr; s++)
    if (ISVT(R->cur[s]) && d[s] != R->cur[s] && !flush1(R, s)) return 0;
  /* copies that do not stay pending */
  for (s = anycopy(R) ? 0 : R->nr; s < R->nr; s++) {
    int f = R->cur[s], t = d[s];
    if (!(f & PENDING)) continue;
    if (SAMECOPY(f, t)) {
      if (!(t & ST_DIRTY) && !flush1(R, s)) return 0;
      R->cur[s] = (State)t;
    }
    else if (edgereg(R, f, t)) {
      int c = R->wcol[webfind(R, WIN(R, m, s))];
      if (!movereg(R, TYPE(t), c, R->creg[SRC(f)]) || !addsum(R, c, f)) return 0;
      R->creg[s] = (signed char)c;
      R->cur[s] = (State)(TYPE(t) | ST_REG | (f & ST_DIRTY));
    }
    else if (!endcopy(R, s)) return 0;
  }
  for (s = 0; s < R->ns; s++)  /* stores first */
    if ((R->cur[s] & (ST_DIRTY | PENDING)) == ST_DIRTY &&
        !((d[s] & ST_DIRTY) && TYPE(d[s]) == TYPE(R->cur[s])))
      if (!flush1(R, s)) return 0;
  for (s = 0; s < ROOM(R); s++) {  /* registers that do not stay: a load
                                  below may take them, and a guard fail */
    int f = R->cur[s];
    if ((f & ST_REG) && !((d[s] & ST_REG) && TYPE(d[s]) == TYPE(f)) &&
        !luaJ_mutated("t2.edge.drop"))
      R->cur[s] = (State)noreg(R, s, f);
  }
  for (s = 0; s < R->ns; s++) {
    int f = R->cur[s], t = d[s];
    if (f == t && !(t & ST_REG)) continue;
    if (t == 0) { R->cur[s] = 0; continue; }
    if (f == 0 && s < R->nf && !BIT(LV(R, tpc), s) && !issource(R, d, s)) {
      d[s] = R->insave[(size_t)m * (size_t)R->ns + (size_t)s] = 0;
      R->weak = 1;  /* (as below; nobody reads it: no load, no check) */
      continue;
    }
    if (t == ST_OK && (s >= R->nr || f != 0)) {
      if (s >= R->nr && !(f & (ST_REG | ST_OK)) &&
          R->alias && !guarditem(R, upvitem(R, JIT_ST_tr_upok, s), tpc, s, 1)) return 0;
      R->cur[s] = (State)t; continue;
    }
    if (ISVT(t) && f != t) return fail(R, "virtual");
    if ((t & (PENDING | ST_VIRT | ST_FNK)) || s >= ARRS(R) || (f == 0 && ISKEPT(R, s))) {
      if (f != t) {  /* 'spill' made this node take another route than in
                        MARK, which does not give m this: m does without,
                        and all is emitted again.  (A copy keeps the type it
                        was planned with) */
        State *p = &R->insave[(size_t)m * (size_t)R->ns];
        d[s] = (State)((t & ST_COPY) ? TYPE(p[SRC(t)]) : (t & ST_SUM) ? TY_INT : 0);
        p[s] = d[s];
        R->weak = 1;
      }
      else if ((t & ST_REG) && R->creg[s] != R->wcol[webfind(R, WIN(R, m, s))])
        return fail(R, "web");
      continue;
    }
    if (t & ST_REG) {
      int c = R->wcol[webfind(R, WIN(R, m, s))];
      if ((f & ST_REG) && TYPE(f) == TYPE(t)) {
        if (R->creg[s] != c) return fail(R, "web");
        R->cur[s] = (State)t;
        continue;
      }
      if (!typeditem(R, s, TYPE(t), TYPE(f) == TYPE(t), c, tpc, s, 1)) return 0;
      R->creg[s] = (signed char)c;
      R->cur[s] = (State)(t & ~ST_DIRTY);
    }
    else if (TYPE(f) != TYPE(t)) {
      if (!typeditem(R, s, TYPE(t), 0, -1, tpc, s, 1)) return 0;
      R->cur[s] = (State)t;
    }
  }
  return 1;
}

static const Table *classof (TR *R, int pc, int b);

/*
** What a loop looks up again in every turn: functions of libraries, and methods
** of an object that stays in its slot.  A loop without another one inside has
** a first iteration for that ('route').  For the others the facts that hold at
** the end of a turn, but not when the loop begins, are given to its head, and
** the analysis starts again.  When they still hold at the end of a turn, they
** are checked on the edges into the loop ('fixup').
*/

/* where the running function is at 'pc' */
static int outerpc (TR *R, int pc) {
  while (R->ctxof[pc] > 0) pc = CT(R, pc)->callpc;
  return pc;
}

/* does the edge from the current instruction to the loop at 'tpc' begin a turn
   that is not the first? */
static int turns (TR *R, int tpc) {
  int pc = outerpc(R, R->pc);
  if (R->asks) return 0;
  if (R->ctxof[tpc] > 0 || R->loop[tpc] >= 0) return 0;
  return GET_OPCODE(R->code[tpc]) == OP_TFORCALL
         ? GET_OPCODE(R->code[pc]) != OP_TFORPREP && (R->r->fun ||
           tgt(R, tpc + 1, JIT_HOLE_TARGET) != R->h) : tpc <= pc;
}

/* (ANALYZE) at the end of a turn: what to give to node 'm' from now on */
static void giveto (TR *R, int m) {
  int s, k, p, w0, w1, pc = R->nodes[m].pc, lo = pc, end = outerpc(R, R->pc);
  char wr[256];  /* written in the loop: another value in each turn */
  Facts f, gone = 0;  /* what some instruction in it takes away */
  Facts some = ~(Facts)0;  /* also what only some of its ways look up: until
                              one check failed, for there may be many */
  if (GET_OPCODE(R->code[pc]) == OP_TFORCALL)
    lo = tgt(R, end = pc + 1, JIT_HOLE_TARGET);
  memset(wr, 0, sizeof(wr));
  for (p = R->h; p < R->vn; p++) {
    int o = inr(R, p) ? outerpc(R, p) : -1;
    if (o < lo || o > end) continue;
    gone |= R->gone[p];
    if (findfb(R, p, GETARG_A(R->code[p]), 8) != NULL) some = 0;
    wrslots(R, p, &w0, &w1);
    for (; w0 < w1 && w0 < 256; w0++) wr[w0 & 255] = 1;
  }
  for (k = 0; k < R->ngiven; k++) {
    Given *g = &R->given[k];
    int has = hasfact(R, g->s, g->f);
    if (g->pc != pc || g->on == 0 || (g->on < 0 && !(FACT(g->f) & gone)) ||
        (has && (g->c == g->f || hasfact(R, ROOM(R), g->c)))) continue;
    if (g->on > 0) {
      R->again = 1;
      memset(R->want, 0, (size_t)R->maxvn * sizeof(Facts));  /* (see 'lacks') */
    }
    if (!has) g->on = 0;  /* the loop takes it away */
    g->c = g->f;  /* (or only the fact of its class) */
  }
  for (s = 0; s < R->nr + R->p->sizeupvalues; s++) {
    if (s < R->nr && (s > 255 || wr[s] || ISKEPT(R, s))) continue;
    f = ((R->looked[s] & some & ~gone) | R->facts[s]) & ~R->nodes[m].facts[s];
    for (; f; f &= f - 1) {
      int i = __builtin_ctzll(f);
      const Layout *y = &R->layout[i];
      const Table *mt = NULL;
      int at = y->pc < 0 ? -1 : outerpc(R, y->pc);
      if (at < lo || at > end || !(y->ty == LY_GLOBAL ? y->nc == 0 && y->key2 != NULL :
            y->ty == LY_METHOD ? y->nc == 0 : ISTYPED(y) && s < R->nr) ||
          findfb(R, y->pc, GETARG_A(R->code[y->pc]), 8) != NULL ||
          (y->ty == LY_METHOD &&
           (mt = classof(R, y->pc, GETARG_B(R->code[y->pc]))) == NULL)) continue;
      for (k = 0; k < R->ngiven; k++)
        if (R->given[k].pc == pc && R->given[k].s == s && R->given[k].f == i) break;
      if (k == R->ngiven && k < MAXGIVEN) {
        Given *g = &R->given[R->ngiven++];
        g->pc = pc; g->lo = lo; g->end = end; g->s = s; g->f = i; g->on = -1;
        g->c = mt ? layoutcl(R, 0, y->key, mt, LY_CLASS, y->cl) : i;
        if (FACT(g->c) & gone & ~R->facts[ROOM(R)] & ~FACT(i)) g->c = i;
      }
    }
  }
}

/* at the end of an analysis: is there more to give?  Places of fields alone have
   to be some for the size of the region: the analysis takes time */
static void moregiven (TR *R) {
  int k, n = 0;
  for (k = 0; k < R->ngiven; k++)
    if (R->given[k].on < 0)
      n += ISTYPED(&R->layout[R->given[k].f]) ? 32 : TR_MAXNODES;
  if (n == 0 || (n < R->nnodes && !R->again)) return;
  for (k = 0; k < R->ngiven; k++)
    if (R->given[k].on < 0) R->given[k].on = 1;
  R->again = 1;
}

/* an edge into a loop at node 'm', or an entry: the facts that it is given, but
   that are not in 'facts', which gets them */
static unsigned given (TR *R, int m, Facts *facts, int entry) {
  int k, pc = R->nodes[m].pc;
  unsigned need = 0;
  for (k = 0; k < R->ngiven; k++) {
    const Given *g = &R->given[k];
    int cs = g->c == g->f ? g->s : ROOM(R);  /* the fact of a class */
    if (g->on <= 0 || (g->pc != pc && !(entry && m > 0 && g->lo <= pc && pc <= g->end)) ||
        ((facts[g->s] & FACT(g->f)) && (facts[cs] & FACT(g->c)))) continue;
    need |= 1u << k;
    facts[g->s] |= FACT(g->f); facts[cs] |= FACT(g->c);
  }
  return need;
}

/* the edge number 'k' of the current node, to 'tpc'; the node it goes to,
   -1: out of the region, -2: error */
static int edgenode (TR *R, int tpc) {
  TNode *N = &R->nodes[R->n];
  int m, s;
  Facts lost;
  factsafter(R);
  vdrop(R, tpc);
  R->need = 0;
  if (!inr(R, tpc)) return -1;
  if (R->mode == M_EMIT) {
    m = N->succ[N->nsucc];
    if ((m < 0 || R->nodes[m].pc != tpc) && !luaJ_mutated("t2.mm.route")) {
      OpCode op = GET_OPCODE(R->code[R->pc]);
      if (op == OP_TEST || op == OP_EQK || (op == OP_CALL && !R->inl[R->pc] &&
          typesite(R, R->pc))) return -1;  /* (no way for MARK, who knew the type:
                                          what has it found no register) */
      R->why = "another edge";  /* MARK believed in a fact that did not last */
      return -2;
    }
    N->nsucc++;
    if (!turns(R, tpc)) R->need = given(R, m, R->facts, 0);
    for (lost = 0, s = 0; s < R->ns; s++)
      lost |= R->nodes[m].facts[s] & ~R->facts[s];
    for (s = lost ? 0 : R->ns; s < R->ns; s++)
      if (R->nodes[m].facts[s] & ~R->facts[s] &&
          !luaJ_mutated("t2.fact.meet")) {  /* (not checked: the table
                                    found no register; as in 'fixup') */
        R->nodes[m].facts[s] &= R->facts[s];
        R->weak |= R->nodes[m].item >= 0;  /* (else nothing relies on it) */
      }
    return m;
  }
  if ((m = route(R, tpc, R->cur)) < 0) return -2;
  N = &R->nodes[R->n];
  if (!turns(R, tpc)) given(R, m, R->facts, 0);
  else if (R->mode == M_ANALYZE) giveto(R, m);
  if (R->mode == M_ANALYZE) merge(R, m, R->cur);
  else {  /* MARK */
    const State *in = IN(R, R->n), *d = IN(R, m);
    N->succ[N->nsucc++] = m;
    vedge(R, d, tpc);
    if (!R->nodes[m].reach) R->nodes[m].reach = 1;
    for (s = 0; s < R->ns; s++) {
      int c = R->cur[s];
      if (c == 0) continue;
      if (edgereg(R, c, d[s]) && c != d[s]) c = d[s];
      if (!(c & ST_REG)) continue;
      OUT(R, R->n)[s] = (State)c;  /* (union over the edges) */
      if ((in[s] & ST_REG) && TYPE(in[s]) == TYPE(c))
        webjoin(R, WIN(R, R->n, s), WOUT(R, R->n, s));
      if ((d[s] & ST_REG) && TYPE(d[s]) == TYPE(c))
        webjoin(R, WOUT(R, R->n, s), WIN(R, m, s));
    }
  }
  return m;
}

/* a branch edge: a reference to the target or to an out-of-line stub */
static int branch_ (TR *R, int tpc, int poll, Ref *rr);
static int branch (TR *R, int tpc, int poll, Ref *rr) {
  int ok;
  State cur[256];
  Facts facts[256];
  memcpy(cur, R->cur, (size_t)R->ns * sizeof(State));
  memcpy(facts, R->facts, (size_t)R->ns * sizeof(Facts));
  ok = branch_(R, tpc, poll, rr);  /* (it drops what is dead on this way) */
  memcpy(R->cur, cur, (size_t)R->ns * sizeof(State));
  memcpy(R->facts, facts, (size_t)R->ns * sizeof(Facts));
  return ok;
}
static int branch_ (TR *R, int tpc, int poll, Ref *rr) {
  int m = edgenode(R, tpc);
  Stub *b;
  *rr = ref(K_NEXT, 0);
  if (m == -2) return fail(R, "too many nodes");
  if (R->mode != M_EMIT) return 1;
  if (m == -1 && !poll && !R->pop) { *rr = newexit(R, EX_T1, tpc, 0, 0, 0); return 1; }
  GROW(R, R->stubs, R->nstubs, R->maxstubs, Stub, 0)
  b = &R->stubs[R->nstubs];
  b->from = snap(R); b->node = m; b->poll = poll; b->tpc = tpc; b->item = -1;
  b->pop = R->pop; b->need = R->need;
  if (b->from.st == NULL) return 0;
  *rr = ref(K_STUB, R->nstubs++);
  return 1;
}

/* make the frames of context 'c' real / leave them (all registers are in
   their slots).  'va': before its OP_VARARGPREP, which moves the frame so far;
   'to': the innermost one */
static int pushfr (TR *R, int c, int va, const Ctx *to) {
  Ctx *x = &R->ctx[c], *y;
  Item *t;
  int cpc, k;
  if (c == 0) return 1;
  if (x->dup) return pushfr(R, x->dup - 1, 0, to);
  if (!pushfr(R, x->parent, 0, to)) return 0;
  y = &R->ctx[x->parent];
  cpc = x->callpc - y->start + x->skip;
  if (!(t = item(R, x->pcall ? JIT_ST_tr_pushpc : x->va > va ? JIT_ST_tr_pushva :
                    !x->mm ? JIT_ST_tr_push : JIT_ST_tr_pushmm))) return 0;
  t->rb = SLOTS(x->off - va - y->off);
  t->a = SLOTS(x->p->maxstacksize);
  t->cs = x->mm ? (uint32_t)((const char *)luaJ_pcaddr(y->p, cpc + 1) -
                             (const char *)y->p->jit_entry)
                : R->open[x->callpc] && !luaJ_mutated("t2.open.nres") ? 0
                : (uint32_t)GETARG_C(R->code[x->callpc]);
  k = x->mm ? 1 + wanted(R, x->start) : (int)t->cs;
  if (x->at != x->callpc && !luaJ_mutated("t2.tail.status")) k |= (int)CIST_TAIL;
  if (!luaJ_mutated("t2.cm.status")) k |= x->cm << CIST_CCMT;
  if (x->pcall) {  /* (the status is that of 'pcall') */
    t->bn[0].lsz = (uint32_t)(2 * (to->off - x->off + to->p->maxstacksize + 1) +
                              ((k & (int)CIST_TAIL) != 0));
    k = x->pcall | (int)CIST_C;
  }
  if (!x->mm) t->cs = (uint32_t)k;
  t->baked = (x->va > va || x->mm || x->pcall);
  t->bn[0].off = (uint32_t)(x->mm ? k : EXTRA(x));
  t->pc0 = ADDR(y->p->code + cpc + 1);
  t->pc1 = x->mm ? ADDR(luaJ_h_mmpost) : ADDR(luaJ_postaddr(y->p, cpc));
  return 1;
}
static int pushframes (TR *R, int c, int va) {
  return pushfr(R, c, va, &R->ctx[c]);
}
/* the function that an inlined 'pcall' calls, around context 'c', or 0 */
static int inpcall (const TR *R, int c) {
  while (c != 0 && !R->ctx[c].pcall) c = R->ctx[c].dup ? R->ctx[c].dup - 1 : R->ctx[c].parent;
  return c;
}
static int popframes (TR *R, int c) {
  if (R->ctx[c].dup) c = R->ctx[c].dup - 1;
  for (; c != 0; c = R->ctx[c].parent) {
    Item *t = item(R, JIT_ST_tr_pop);
    if (t == NULL) return 0;
    t->rb = SLOTS(R->ctx[c].off - R->ctx[R->ctx[c].parent].off);
  }
  return 1;
}

/* the fall-through edge: its fix-ups in line, then the target */
static int fall (TR *R, int tpc) {
  int m = edgenode(R, tpc);
  if (m == -2) return fail(R, "too many nodes");
  if (R->mode != M_EMIT) return 1;
  if (R->pop) {
    int c = R->pop;
    R->pop = 0;
    if (!popframes(R, c)) return 0;
  }
  if (m == -1) return jump(R, newexit(R, EX_T1, tpc, 0, 0, 0));
  if (!fixup(R, m, R->need)) return 0;
  if (R->nodes[m].item >= 0) return jump(R, ref(K_NODE, m));
  R->next = m;  /* laid out right here */
  return 1;
}

/* }====================================================== */


/*
** {======================================================
** Operands
** =======================================================
*/

/* (MARK) a use of the register of 's'; without one, an upvalue costs much more
   than a slot: it is copied to one each time.  A float that a loop keeps costs
   less: it is an operand in memory then, and never stored again */
static void countuse (TR *R, int s) {
  if (R->mode != M_MARK) return;
  R->wwt[webfind(R, (IN(R, R->n)[s] & ST_REG) ? WIN(R, R->n, s)
                    : WOUT(R, R->n, s))] +=
    (ISKEPT(R, s) && R->kept[s - KEPT(R)].ty == TY_FLT ? 1 :
     s >= R->nr && !ISARR(R, s) ? 4 : 2) * R->w;
}

/* what the code after this instruction, which defines slot 'dst' (or -1),
   asks for 's' and its pending copies (nothing for 'dst' itself: its
   register is that of the new value) */
static int wantout (TR *R, int s, int dst) {
  const unsigned char *A = AOUT(R, R->pc);
  int k, w = A[s];
  if (s == dst) return 0;
  for (k = 0; k < R->nr; k++)
    if ((R->cur[k] & PENDING) && SRC(R->cur[k]) == s && k != dst) w |= A[k];
  return w;
}

/* the slot whose memory has the value of 's' (its own for an upvalue) */
static int memof (TR *R, int s) {
  int b = srcof(R, s);
  if (b >= R->nr) b = s;  /* (it stays a copy) */
  return flush1(R, b) ? b : -1;
}

/* slot 's', for this instruction its operand 'a', expected to have type 'ty',
   is in a register from now on; the register, -1: it gets none, -2: error */
static int intoreg (TR *R, int s, int ty, int a) {
  State c = R->cur[s];
  int rg = setreg(R, s, ty, 0);
  if (rg < 0) R->cur[s] = c;
  else if (R->mode == M_EMIT) {
    R->cur[s] = c;  /* (state at the check) */
    if (!typeditem(R, s, ty, TYPE(c) == ty, rg, R->pc, a, 0)) return -2;
    setreg(R, s, ty, 0);
  }
  return rg;
}

/* slot 'a' as a number of type 'ty' (0: guess) for this instruction;
   'dst': the slot the instruction defines, or -1 */
static int opreg (TR *R, Opnd *o, int a, int dst) {
  int s = srcof(R, a), c, ty;
  if ((R->cur[s] & (ST_SUM | ST_FNK)) && !endcopy(R, s)) return 0;
  c = R->cur[s]; ty = TYPE(c);
  o->isk = 0; o->slot = s; o->mem = 0; o->reg = 0;
  if (c & ST_REG) {
    o->ty = ty; o->reg = R->creg[s];
    countuse(R, s);
    return 1;
  }
  if (ty == TY_UNK) ty = peek(R, a);
  if (ty == TY_ANY) return fail(R, "operand");
  o->ty = ty;
  if ((wantout(R, s, dst) & W_NUM) &&  /* used again: into its register */
      (o->reg = intoreg(R, s, ty, a)) != -1) return o->reg >= 0;
  o->mem = 1;
  if (s >= R->nr && (o->slot = memof(R, a)) < 0) return 0;
  if (TYPE(c) != ty) {
    if (R->mode == M_EMIT &&
        !typeditem(R, o->slot, ty, 0, -1, R->pc, a, 0)) return 0;
    if (s < R->nr) R->cur[s] = (State)ty;
  }
  return 1;
}

/* the integer key in slot 'a', maybe plus a constant */
static int keyopnd (TR *R, Opnd *o, int a, int dst) {
  State v = R->cur[srcof(R, a)];
  o->off = 127;
  if (v & ST_SUM) { a = SRC(v); o->off = OFF(v); }
  return opreg(R, o, a, dst);
}

/* slot 's', which is in a register, as an operand of its type */
static int regopnd (TR *R, Opnd *o, int s) {
  s = srcof(R, s);
  o->isk = 0; o->slot = s; o->mem = 0;
  o->ty = TYPE(R->cur[s]); o->reg = R->creg[s];
  countuse(R, s);
  return 1;
}
#define inreg(R,s)	(R->cur[srcof(R, s)] & ST_REG)

/* slot 'a' as the table operand: '*t' its register, or -1: in its slot */
static int tabopnd (TR *R, int a, int dst, int *t) {
  int s = srcof(R, a), c;
  Opnd o;
  if ((R->cur[s] & (ST_SUM | ST_FNK)) && !endcopy(R, s)) return 0;
  c = R->cur[s];
  *t = -1;
  if ((c & ST_REG) && TYPE(c) == TY_TAB) {
    regopnd(R, &o, s);
    *t = o.reg;
    return 1;
  }
  if ((c & ST_REG) || !(wantout(R, s, dst) & W_TAB) || !guesstab(R, R->pc, a))
    return flush1(R, a);
  *t = intoreg(R, s, TY_TAB, a);
  return (*t == -1) ? flush1(R, a) : *t >= 0;
}

/* (EMIT) a register for a value of type 'ty' that has none */
static int scr (TR *R, int ty) {
  int c;
  if (ty != TY_FLT) return ISCR;
  for (c = NFREG - 1; c >= 0; c--)  /* one that nothing has at this node */
    if (!(R->busy[R->n] >> (16 + c) & 1) || luaJ_mutated("t2.scr.busy")) return c;
  if (R->fscr < 0) { R->needf = 1; R->why = "scratch"; }
  return R->fscr;
}

static int ldslot (TR *R, int ty, int d, int slot) {
  return loaditem(R, slot, ty, 1, d) >= 0;
}

/* a jump back to 't', the start of a loop */
static int jumpback (TR *R, int t) {
  Ref x;
  return (R->mode != M_EMIT || poll(R, t)) && branch(R, t, 0, &x) &&
         (R->mode != M_EMIT || jump(R, x));
}

/* define slot 'a' with type 'ty'; '*d' the register to compute it in */
static int def (TR *R, int a, int ty, int *d) {
  int r, c = R->cur[a];
  if (!killcopies(R, a)) return 0;
  R->isint = (c | ST_REG) == (TY_INT | ST_REG) || luaJ_mutated("t2.store.tag");
  r = setreg(R, a, ty, 1);
  if (R->mode == M_MARK) R->wwt[webfind(R, WOUT(R, R->n, a))] += 2 * R->w;
  if (R->mode != M_EMIT) { *d = 0; return 1; }
  *d = (r >= 0) ? r : scr(R, ty);
  return *d >= 0;
}

static int stdef (TR *R, int a, int ty, int d) {
  if (R->mode != M_EMIT) return 1;
  if (R->cur[a] & ST_REG) return 1;
  /* ('d' is a scratch register; a float gains nothing) */
  return ty == TY_INT && R->isint ? slotitem(R, JIT_ST_t2_smi_5, a) >= 0
                                  : storeslot(R, ty, d, a);
}

static int iopnd (TR *R, const Opnd *o) {
  if (!o->mem) return o->reg;
  return ldslot(R, TY_INT, ISCR, o->slot) ? ISCR : -1;
}

static int floadf (TR *R, int d, const Opnd *o) {
  int s;
  if (o->isk) return kitem(R, stidx("t2_fmov_%d_k", d), poolf(R, o->n));
  if (o->ty == TY_FLT)
    return o->mem ? ldslot(R, TY_FLT, d, o->slot)
                  : movereg(R, TY_FLT, d, o->reg);
  if ((s = iopnd(R, o)) < 0) return 0;
  return newitem(R, stidx("t2_fcvt_%d_%d", d, s)) >= 0;
}

/* is 'x' a power of 2 (or 0, or an infinity)?  A product with 1/x is then the
   same as a division by it, also for NaNs and the sign of 0 */
static int ispow2f (lua_Number x) {
  uint64_t b; memcpy(&b, &x, 8);
  return (b & (((uint64_t)1 << 52) - 1)) == 0 || luaJ_mutated("t2.div.pow2");
}

/* the register of a float, or 'd' after loading or converting it there */
static int freg (TR *R, int d, const Opnd *o) {
  if (!o->isk && !o->mem && o->ty == TY_FLT) return o->reg;
  return floadf(R, d, o) ? d : -1;
}

/* Fd = Fa op 'o' */
static int fop (TR *R, const char *op, int d, int a, const Opnd *o) {
  if (a < 0) return 0;
  if (o->isk && strcmp(op, "mul") == 0 && o->n == 2)
    return newitem(R, stidx("t2_fop_add_%d_%d_%d", d, a, a)) >= 0;
  if (o->isk && strcmp(op, "div") == 0 && ispow2f(o->n))
    return kitem(R, stidx("t2_fop_mul_%d_%d_k", d, a), poolf(R, 1 / o->n));
  if (o->isk) return kitem(R, stidx("t2_fop_%s_%d_%d_k", op, d, a), poolf(R, o->n));
  if (o->ty == TY_FLT && o->mem)
    return slotitem(R, stidx("t2_fop_%s_%d_%d_m", op, d, a), o->slot) >= 0;
  return newitem(R, stidx("t2_fop_%s_%d_%d_%d", op, d, a, freg(R, 7, o))) >= 0;
}

static int iload (TR *R, int d, const Opnd *o) {
  if (o->isk) return kitem(R, stidx("t2_imov_%d_k", d), pooli(R, o->i));
  return o->mem ? ldslot(R, TY_INT, d, o->slot)
                : movereg(R, TY_INT, d, o->reg);
}

/* a number or table, of type 'ty', into a register for it */
static int nload (TR *R, int ty, int d, const Opnd *o) {
  return ty == TY_FLT ? floadf(R, d, o) : iload(R, d, o);
}

/* the number 'o' to slot 'a' */
static int setnum (TR *R, int a, const Opnd *o) {
  int d;
  return def(R, a, o->ty, &d) && (R->mode != M_EMIT ||
         (nload(R, o->ty, d, o) && stdef(R, a, o->ty, d)));
}

/* shift Id by the constant 'n', 0 to 63 */
static int shiftk (TR *R, const char *op, int d, lua_Integer n) {
  Item *t = item(R, stidx("t2_i%s_%d", op, d));
  if (t != NULL) t->a = (uint32_t)n;
  return t != NULL;
}

/*
** Id = Id % c, Id // c or floor(Id / c) ('mod': the first letter of the
** operation), for a constant c > 0: a mask or a shift
** when it is a power of 2, else a product (t2_imodk).  With 2^s < c < 2^(s+1)
** and m = floor(2^(64+s) / c) + 1, floor(n / c) is floor(n * m / 2^(64+s)) for
** all n < 2^63: m*c exceeds 2^(64+s) by c at most, so the product is too large
** by less than 1/c.  (And m < 2^64.)
*/
static int idivk (TR *R, int mod, int d, lua_Integer c) {
  int s = 63 - __builtin_clzll((unsigned long long)c);
  if ((c & (c - 1)) == 0)
    return mod == 'm' ? kitem(R, stidx("t2_iop_band_%d_k", d), pooli(R, c - 1))
                      : shiftk(R, mod == 'f' ? "fdivp" : "sar", d, s);
  else {
    uint64_t k[3];
    k[0] = (uint64_t)(((unsigned __int128)1 << (64 + s)) / (uint64_t)c) +
           !luaJ_mutated("t2.idivk.round");
    k[1] = (uint64_t)s; k[2] = (uint64_t)c;
    return kitem(R, stidx(mod == 'm' ? "t2_imodk_%d" : mod == 'f' ?
                          "t2_ifdivk_%d" : "t2_idivk_%d", d), poolk(R, k, 3));
  }
}

static int iop (TR *R, const char *op, int d, const Opnd *o) {
  int s;
  if (o->isk && o->i > 0 && (strcmp(op, "mod") == 0 || strcmp(op, "idiv") == 0 ||
                             *op == 'f'))
    return idivk(R, *op, d, o->i);
  if (o->isk && strcmp(op, "shr") == 0)  /* (OP_SHRI) */
    return o->i < 0 ? shiftk(R, "shl", d, -o->i) : shiftk(R, op, d, o->i);
  if (o->isk) return kitem(R, stidx("t2_iop_%s_%d_k", op, d), pooli(R, o->i));
  if (o->mem && d == ISCR)
    return slotitem(R, stidx("t2_iop_%s_%d_m", op, d), o->slot) >= 0;
  return (s = iopnd(R, o)) >= 0 &&
         newitem(R, stidx("t2_iop_%s_%d_%d", op, d, s)) >= 0;
}

/* }====================================================== */


/*
** {======================================================
** Memory operations and bridges
** =======================================================
*/

/* the slow path of the instruction at 'pc' from the current state (EMIT);
   'load': a load of a value of known type */
static Ref newslow (TR *R, int pc, int load) {
  return newexit(R, load ? EX_LOAD : EX_SLOW, pc, pc,
                 load ? GETARG_A(R->code[pc]) : 0, 0);
}

/* the exit of a check at 'pc' about its slot A, with 'hoist' */
static Ref newguard (TR *R, int pc, int hoist) {
  return newexit(R, EX_GUARD, pc, pc, GETARG_A(R->code[pc]), hoist);
}

/* the exit of the instruction at 'pc' when the node in its code is not the
   key's: when it fails again and again a version looks where the key is now
   ('bakedsite', 'trymm'), and if that one fails too the next does without */
static Ref leavenode (TR *R, int pc) {
  if (luaJ_mutated("t2.field.leave")) return newslow(R, pc, 0);
  return newguard(R, pc, findfb(R, pc, GETARG_A(R->code[pc]), 4) != NULL ? 3 : 4);
}

/* the slow path of a store.  In a loop over 'pairs' it may be taken in every
   turn, by new items of a copy, and tier 1's step of 'pairs' calls C: when it
   is taken again and again the next version has the bridge ('kind').  Not that
   of an inlined function: with a bridge it would be inlined nowhere */
static Ref leaveset (TR *R, int pc) {
  int h = R->loop[pc];
  if (GET_OPCODE(R->code[pc]) != OP_SETTABLE || h < 0 || R->ctxof[pc] > 0 ||
      R->ipair[R->lhead[h]] != 2 || luaJ_mutated("t2.set.leave"))
    return newslow(R, pc, 0);
  return newguard(R, pc, 3);
}

/*
** The edges of an instruction that keeps tier 1's continuations (memory
** operations, bridges); 'it': its item, 'w': its slow path.
*/
static int t1edges (TR *R, int pc, int it, Ref w, int bridge) {
  Instruction i = R->code[pc];
  OpCode op = GET_OPCODE(i);
  Ref cont = ref(K_NEXT, 0), target = cont, xt = cont;
  int tt = tgt(R, pc, JIT_HOLE_TARGET), next = pc + 1;
  int iscmp = (op >= OP_EQ && op <= OP_TESTSET);
  switch (op) {
    case OP_RETURN: case OP_RETURN0: case OP_RETURN1: case OP_TAILCALL:
      return 1;
    case OP_TFORPREP:
      if (!branch(R, tt, 0, &target)) return 0;
      next = -1; break;
    case OP_FORPREP: case OP_FORLOOP: case OP_TFORLOOP:
      if (!branch(R, tt, 0, &target)) return 0;
      break;
    case OP_LFALSESKIP:
      next = R->retto[pc] >= 0 ? R->retto[pc] : pc + 2; break;
    default:
      if (iscmp) {
        next = pc + 2;
        if (R->pred[pc] == 1)
          target = newexit(R, EX_GUARD, tt, pc, GETARG_A(i), 3);
        else if (!branch(R, tt, tt <= pc, &target)) return 0;
      }
      else {
        next = tgt(R, pc, JIT_HOLE_CONT);
        /* arithmetic: TARGET is the metamethod (MMBIN*), in tier 1 */
        if (op >= OP_ADDI && op <= OP_SHR && bridge)
          target = newexit(R, EX_T1, pc + 1, 0, 0, 0);
      }
  }
  if (R->mode == M_EMIT) {
    if (iscmp || op == OP_FORLOOP || op == OP_TFORLOOP)
      xt = newexit(R, EX_INTERP, tt, 0, 0, 0);
    cont = ref(K_ITEM, it + 1 + (PI(R, pc)->post != JIT_ST_NONE && bridge));
    if (it >= 0) {
      Item *t = &R->items[it];
      t->cont = cont; t->skip = cont; t->target = target; t->xt = xt;
      if (!bridge && op >= OP_ADDI && op <= OP_SHR)
        R->items[it].target = w;
    }
    if (bridge && PI(R, pc)->post != JIT_ST_NONE) {
      int p = newitem(R, PI(R, pc)->post);
      if (p < 0) return 0;
      R->items[p].t1pc = pc;
      R->items[p].cont = ref(K_NEXT, 0);
      R->items[p].x1 = newexit(R, EX_INTERP, pc + 1, 0, 0, 0);
      R->items[it].post = ref(K_ITEM, p);
      R->items[it].cont = ref(K_ITEM, p + 1);
    }
  }
  if (next < 0) { R->pop = 0; return 1; }
  if (iscmp && R->pred[pc] == 2)
    return R->mode != M_EMIT ||
           jump(R, newexit(R, EX_GUARD, next, pc, GETARG_A(i), 3));
  return fall(R, next);
}

/* which of A, B, C are registers of the frame */
static int regargs (Instruction i) {
  OpCode op = GET_OPCODE(i);
  int m = 1;
  if (op == OP_JMP || op == OP_EXTRAARG || op == OP_SETTABUP) m = 0;
  if ((op >= OP_ADDI && op <= OP_SHR) || op == OP_MOVE ||
      op == OP_GETTABLE || op == OP_GETI || op == OP_GETFIELD ||
      op == OP_SELF || op == OP_UNM || op == OP_BNOT || op == OP_NOT ||
      op == OP_LEN ||
      op == OP_EQ || op == OP_LT || op == OP_LE || op == OP_TESTSET ||
      op == OP_MMBIN || op == OP_SETTABLE) m |= 2;
  if ((op >= OP_ADD && op <= OP_SHR) || op == OP_GETTABLE) m |= 4;
  if ((op == OP_SETTABLE || op == OP_SETI || op == OP_SETFIELD ||
       op == OP_SETTABUP) && !GETARG_k(i)) m |= 4;
  return m;
}

/* is the function at 'pc' the running closure: the region's own, or that inlined
   into itself?  ('st', 'f': what is known there) */
static int isself (TR *R, int pc, const State *st, const Facts *f) {
  int s = CT(R, pc)->off - 1;
  if (s < 0) return 1;
  if (CT(R, pc)->p != R->p) return 0;
  if (luaJ_mutated("t2.level.upv")) return 1;
  if (st[s] & ST_COPY) s = SRC(st[s]);
  return (f[s] & FACT(layoutof(R, 0, R->p, LY_SELF))) != 0;
}

/* after a bridge: canonical memory, nothing known */
#define CALLTOP(R,pc)	(GETARG_A((R)->code[pc]) + GETARG_B((R)->code[pc]))
static void newfact (TR *R, int s, int i);
static int room (TR *R, int mut);
#define LW_BRIDGE	254	/* (in 'lw') the loop keeps no values */
static int bridge (TR *R, int pc) {
  Instruction i = R->code[pc];
  int s, it = -1, self = 0;
  Proto *q = NULL;  /* the function called, if it is known */
  if (R->mode == M_ANALYZE && !maychange(R, pc) && !R->nostill)
    R->nostill = R->again = 1;  /* ('values' believed that no code runs here) */
  if (R->ctxof[pc]) R->upfn |= (R->mode == M_ANALYZE);
  for (s = R->ctxof[pc]; s != 0; s = R->ctx[s].parent) {
    if ((R->ctx[s].mm || R->ctx[s].pcall) && !luaJ_mutated("t2.mm.bridge")) {
      /* what the bridge calls may yield, which makes the frame of the
         '__index' function CIST_FRESH: its code must not come back here.
         Leave, and do not inline it again */
      int at = R->ctx[s].callpc;
      Ref x = newexit(R, EX_GUARD, pc, at, GETARG_A(R->code[at]), 3);
      return R->mode != M_EMIT || jump(R, x);
    }
    if (R->ctx[s].nups && !luaJ_mutated("t2.call.upbridge")) {
      /* it may give the closure other upvalues ('upslots'): the same */
      int at = R->ctx[s].at;
      Ref x = newexit(R, EX_GUARD, pc, at, GETARG_A(R->code[at]), 0);
      return R->mode != M_EMIT || jump(R, x);
    }
  }
  if (GET_OPCODE(i) == OP_CALL && CT(R, pc)->p == R->p) {
    s = GETARG_A(i);
    if (hasfact(R, srcof(R, s), layoutof(R, 0, R->p, LY_SELF)) &&
        isself(R, pc, R->cur, R->facts) &&
        (GETARG_B(i) - 1 >= R->p->numparams || luaJ_mutated("t2.self.args"))) {
      int top = CALLTOP(R, pc) + R->p->maxstacksize;
      if (top > R->selftop && !luaJ_mutated("t2.self.room")) R->selftop = top;
      if (!R->cur[ROOM(R)] && !room(R, 0)) return 0;
      for (top = 0; top < R->nf; top++)  /* (while the function is */
        if (ISVT(R->cur[top]) && !flush1(R, top)) return 0;  /* still there) */
      self = 1; R->cur[s] = 0;  /* (the stencil stores the function) */
      q = R->p;
    }
    else if (R->ctxof[pc] && R->cur[ROOM(R)] &&  /* checked by 'lowinline'? */
             GETARG_B(i) != 0) {
      q = R->ctx[R->ctxof[pc] - 1].p;
      if (!hasfact(R, srcof(R, s), layoutof(R, 0, q, 0))) q = NULL;
    }
  }
  for (s = 0; s < R->ns && !luaJ_mutated("t2.bridge.flush"); s++)
    if ((R->cur[s] & ST_DIRTY) && !ISKEPT(R, s) && !flush1(R, s)) return 0;
  if (R->mode == M_ANALYZE && R->loop[pc] >= 0 && R->nkept > 0 &&
      !BIT(&R->lw[R->loop[pc] * 4], LW_BRIDGE)) {
    SETBIT(&R->lw[R->loop[pc] * 4], LW_BRIDGE);
    R->again = 1;
  }
  memset(R->cur, 0, (size_t)R->ns * sizeof(State));
  if (!luaJ_mutated("t2.fact.bridge")) nofacts(R);
  if (GET_OPCODE(i) < OP_RETURN || GET_OPCODE(i) > OP_RETURN1)
    R->gone[pc] = ~(Facts)0;  /* (a loop does not go on after a return) */
  if (q != NULL) newfact(R, ROOM(R), layoutof(R, 0, NULL, LY_CI));
  if (R->mode == M_EMIT) {
    if ((R->usesci && newitem(R, JIT_ST_tr_ci) < 0) ||
        !pushframes(R, R->ctxof[pc], 0)) return 0;
    R->pop = R->ctxof[pc];
    if (q != NULL) {
      it = slotitem(R, self ? JIT_ST_tr_callself : JIT_ST_tr_call,
                    GETARG_A(i) - CT(R, pc)->off);
      if (it < 0) return 0;
      R->items[it].a = SLOTS(q->maxstacksize);
      R->items[it].rb = SLOTS(GETARG_B(i));
      R->items[it].cs = (uint32_t)GETARG_C(i);
      R->items[it].pc0 = ADDR(R->p->code + (pc - CT(R, pc)->start) + 1);
      R->items[it].pc1 = ADDR(q->jit_entry);
    }
    else {
      it = newitem(R, PI(R, pc)->st);
      if (it < 0) return 0;
      R->items[it].t1pc = pc;
    }
    s = tgt(R, pc, JIT_HOLE_CONT);
    R->items[it].x0 = newexit(R, EX_INTERP, pc, 0, 0, 0);
    R->items[it].x1 = newexit(R, EX_INTERP, s == pc + 2 ? pc + 1 : s, 0, 0, 0);
    R->items[it].x2 = newexit(R, EX_INTERP, pc + 2, 0, 0, 0);
  }
  if (!t1edges(R, pc, it, ref(K_NEXT, 0), 1)) return 0;
  if (self && it >= 0) R->items[it].target = ref(K_ITEM, 0);
  return 1;
}

/* the node 'nc' as number 'k' in the code of 't' */
static void bakenode (Item *t, int k, uint32_t nc) {
  t->bn[k].off = BARE(nc) >> 8; t->bn[k].lsz = nc & 0xff;
  if (t->baked <= (k > 0)) t->baked = 1 + (k > 0);
}
static void bake (Item *t, uint32_t nc, const void *key) {
  bakenode(t, 0, nc);
  t->pc0 = ADDR(key);
}

/* the upvalue whose table the instruction gets or sets, or -1 */
static int tabup (TR *R, int pc) {
  Instruction i = R->code[pc];
  return GET_OPCODE(i) == OP_GETTABUP ? R->nr + GETARG_B(i) :
         GET_OPCODE(i) == OP_SETTABUP ? R->nr + GETARG_A(i) : -1;
}

/* item with tier-1 value holes of 'pc' and the slow path 'w' */
static int t1item (TR *R, int st, int pc, Ref w) {
  int it = tabup(R, pc) < 0 ? newitem(R, st) : newitem_(R, st);  /* (checked) */
  if (it < 0) return -1;
  R->items[it].t1pc = pc;
  R->items[it].x0 = w;
  return it;
}

/* the item 'it' with tier 1's code of an access by a string key: first where
   the site's cache says */
static void bakemem (TR *R, int it, int pc) {
  Instruction i = R->code[pc];
  OpCode op = GET_OPCODE(i);
  Item *t = &R->items[it];
  Ctx *c = CT(R, pc);
  uint32_t n;
  if ((op != OP_GETFIELD && op != OP_GETTABUP && op != OP_SETFIELD) ||
           PI(R, pc)->tpl != NULL || (n = bakedsite(R, pc)) == 0 ||
           (op == OP_SETFIELD && ISTABLENAME(R, pc))) return;
  t->st = stidx("tm_b%s", luaJ_stencilname(t->st) + 3);
  bake(t, n, fieldkey(c->p, i));
}

static const Table *vclass (TR *R, int k);
static int foundmethod (TR *R, int pc);
static int foundglob (TR *R, int pc, int fn);
static int factof (TR *R, int s, int ty);
static int setconst (TR *R, int a, const TValue *v);
static int getfact (TR *R, int pc, uint32_t b, const void *cl, const LClosure **g);
static int isclosure (TR *R, int s, const LClosure *cl, Ref w);
static int builtinroom (TR *R, int pc, int top);
static int chkcall (TR *R, int pc, int q, lua_CFunction fn, Ref *w);
static int deffn (TR *R, int a, uint64_t fn, int st);

/* some table, no new copy of a template, gets any value at the string key 'k'
   (NULL: at some key): only globals with other names stay known, and other
   fields when it 'had' one there (no node moves).  Neither does after a store
   to a name as '__index', by which other tables may be searched */
static void keyset (TR *R, const void *k, int had) {
  Facts keep = 0;
  int i;
  if (k != NULL && strncmp(getshrstr((const TString *)k), "__", 2) == 0 &&
      !luaJ_mutated("t2.fact.mmname")) k = NULL;
  for (i = 0; i < R->nlayout; i++) {
    const Layout *y = &R->layout[i];
    if (y->ty == LY_TPL || y->ty == LY_INT ||  /* (not that table) */
        y->ty == LY_UPS || y->ty == LY_SELF || y->ty == LY_CI ||
        y->ty == LY_IS || y->ty == LY_FROM || y->ty == LY_INDEX ||
        (y->ty == 0 && y->key != NULL)) keep |= FACT(i);
    if (k == NULL) continue;
    if (y->ty == LY_NONEW || y->ty == LY_OF) keep |= FACT(i);  /* (a metamethod: NULL) */
    if ((y->ty == LY_GLOBAL || y->ty == LY_CLASS || y->ty == LY_MM ||
         y->ty == LY_GET || (y->ty == LY_METHOD && y->nc == 0)) &&
        ((y->key != k && y->key2 != k) || luaJ_mutated("t2.fact.name"))) keep |= FACT(i);
    if ((y->ty == LY_KEY || y->ty == LY_LID) &&
        (had || luaJ_mutated("t2.fact.new"))) keep |= FACT(i);
    if (had && ISTYPED(y) && (y->key != k || luaJ_mutated("t2.fact.field")))
      keep |= FACT(i);
  }
  forget(R, (FACT(R->nlayout) - 1) & ~keep);
}

/* does the LOADK at 'pc' load a string as an argument of an inlined call? */
static int isarg (TR *R, int pc) {
  int a = GETARG_A(R->code[pc]), q = pc + 1;
  if (!ttisshrstring(&KT(R, pc)[GETARG_Bx(R->code[pc])])) return 0;
  while (inr(R, q) && (GET_OPCODE(R->code[q]) != OP_CALL ||
                       GETARG_A(R->code[q]) > a)) q++;
  return inr(R, q) && R->inl[q] != 0;
}

/* a register-preserving copy of tier 1's code, or the bridge.  (An upvalue
   that is a slot of the running frame may be out of date: the bridge) */
static int nokept (TR *R);
static int memop (TR *R, int pc) {
  Instruction i = R->code[pc];
  OpCode op = GET_OPCODE(i);
  int s, lo, hi, m = regargs(i), a = GETARG_A(i), it = -1, k;
  int st = tmst(R, pc), v = tabup(R, pc);
  int top = CT(R, pc)->off + CT(R, pc)->p->maxstacksize;
  /* what stays an integer: FORPREP's copy is for integer loops only; with an
     integer step FORLOOP leaves the tags of count and index as they are (the
     index may be a float: debug.setlocal) */
  int ints = op == OP_FORPREP ||
             (op == OP_FORLOOP && TYPE(R->cur[a]) == TY_INT &&
              TYPE(R->cur[a + 1]) == TY_INT &&
              (TYPE(R->cur[a + 2]) == TY_INT || luaJ_mutated("t2.for.index")));
  Ref w = ref(K_NEXT, 0);
  const LClosure *g;
  int get = op == OP_GETTABLE ? factof(R, GETARG_B(i), LY_FROM) : MAXFACTS;
  lua_CFunction cf = NULL;
  if (get < MAXFACTS)
    get = getfact(R, pc, R->layout[get].nc, R->layout[get].key, &g);
  if (st < 0) return bridge(R, pc);
  if (op == OP_CALL && (cf = tmcfn(R, pc, st)) != NULL &&
      !chkcall(R, pc, pc, cf, &w)) return 0;
  if (op >= OP_SETTABUP && op <= OP_SETFIELD && !luaJ_mutated("t2.fact.tmset"))
    keyset(R, SETSFIELD(i) ? fieldkey(CT(R, pc)->p, i) : NULL, 0);
  wrslots(R, pc, &lo, &hi);
  if (top < R->nr && op != OP_FORLOOP && !luaJ_mutated("t2.rw.top")) {
    /* (the slot at the function's ci->top, which some stencils write
       (T_CITOP): with inlined code around, one of the region) */
    if (!flush1(R, top) || !killcopies(R, top)) return 0;
    R->cur[top] = 0; newvalues(R, top, top + 1);
  }
  /* to the slots: operands, and what it may leave as it is on some path */
  if (op == OP_CALL || op == OP_FORPREP || op == OP_FORLOOP || op == OP_TESTSET) {
    /* (the function was checked, and its slot gets the first result) */
    s = lo + (cf != NULL && GETARG_C(i) > 1);
    for (; s < hi && !luaJ_mutated("t2.rw.call"); s++)
      if (!flush1(R, s)) return 0;
  }
  else if ((m & 1) && !testAMode(op) && !flush1(R, a)) return 0;
  for (s = 1; op == OP_SETLIST && s <= GETARG_vB(i); s++)
    if (!flush1(R, a + s)) return 0;
  for (s = 0; op == OP_CONCAT && s < GETARG_B(i) && !luaJ_mutated("t2.concat.args"); s++)
    if (!flush1(R, a + s)) return 0;
  if (!luaJ_mutated("t2.rw.get") &&
      (((m & 2) && !flush1(R, GETARG_B(i))) ||
       ((m & 4) && !flush1(R, GETARG_C(i))))) return 0;
  if (!killslots(R, lo, hi)) return 0;
  if (op == OP_SETUPVAL && !killcopies(R, R->nr)) return 0;
  if (R->mode == M_EMIT) {
    w = leaveset(R, pc);
    if (v >= 0 && !(R->cur[v] & (ST_REG | ST_OK)) &&
        R->alias && !luaJ_mutated("t2.tabup.ok") &&
        !exititem(R, upvitem(R, JIT_ST_tr_upok, v), w)) return 0;
  }
  /* (the stencil looks at the first free CallInfo: that of the callee) */
  if (op == OP_CALL && cf == NULL &&
      (R->ctxof[pc] > 0 || luaJ_intr_cfn(CST(R, pc)) != NULL) &&
      !builtinroom(R, pc, CALLTOP(R, pc))) return 0;
  if (R->mode == M_EMIT) {
    if ((it = t1item(R, st, pc, w)) < 0) return 0;
    if (st == JIT_ST_tm_CALL__lib || op == OP_CONCAT)
      R->items[it].x1 = newexit(R, EX_GUARD, pc, pc, a, 3);
    bakemem(R, it, pc);
  }
  if (v >= 0 && !(R->cur[v] & (ST_REG | ST_OK))) R->cur[v] = ST_OK;
  for (s = lo; s < hi && s < R->nr; s++) R->cur[s] = 0;
  if (op == OP_SETUPVAL) { forgetupv(R); R->upfn |= (R->mode == M_ANALYZE); }
  if (op == OP_CALL && setsitem(R, pc) &&
      !luaJ_mutated("t2.tab.items")) {  /* another item, or none */
    noitems(R, -1); forget(R, R->itemf);
    if (R->cend) R->cur[CARRY(R)] = R->cur[CARRY(R) + 1] = 0;
    if (!nokept(R)) return 0;
  }
  if ((k = tmtype(R, pc, st)) != 0) R->cur[a] = (State)k;
  if (ints)
    R->cur[a] = R->cur[a + 1] = R->cur[a + 2] = TY_INT;
  if (op == OP_CALL && R->open[pc] && R->mode == M_EMIT &&
      !luaJ_mutated("t2.open.top") &&
      slotitem(R, JIT_ST_tr_settop, a + 1) < 0) return 0;
  if (op == OP_SELF && !foundmethod(R, pc)) return 0;
  if (op == OP_GETTABUP && !foundglob(R, pc, R->open[pc])) return 0;
  if (op == OP_LOADK && isarg(R, pc))
    R->selff = FACT(layoutof(R, 0, gcvalue(&KT(R, pc)[GETARG_Bx(i)]), LY_IS));
  if (get < MAXFACTS) {
    R->facts[a] = 0;  /* (it was the table) */
    if (!isclosure(R, a, g, newexit(R, EX_GUARD, pc + 1, pc, a, 0))) return 0;
    R->selff = R->facts[a];
    newfact(R, ROOM(R), get);
  }
  return t1edges(R, pc, it, w, 0);
}

/* }====================================================== */


/*
** {======================================================
** Register operations
** =======================================================
*/

/* the float operand 'f' of the instruction at 'pc' as an integer, in the scratch
   register.  A key that has none again and again gets the bridge ('kind') */
static int toint (TR *R, int pc, Opnd *f) {
  if (R->mode == M_EMIT) {
    Ref w = ISBITOP(GET_OPCODE(R->code[pc])) ? newslow(R, pc, 0) :
            newguard(R, pc, 3);
    if (!floadf(R, 7, f) ||
        !exititem(R, newitem(R, JIT_ST_t2_ftoi_5_7), w)) return 0;
    f->reg = ISCR;
  }
  f->ty = TY_INT; f->mem = 0;
  return 1;
}

/* Id = b op c, integers ('comm': or c op b) */
static int iarith (TR *R, const char *op, int comm, int d, const Opnd *b,
                   const Opnd *c) {
  if (c->isk && !b->isk && (*op == 'a' || strcmp(op, "sub") == 0)) {
    lua_Integer n = (*op == 'a') ? c->i : intop(-, 0, c->i);
    if (n == (int32_t)n) {  /* plus an int32, from any register */
      Item *t;
      if ((b->mem && !iload(R, d, b)) ||
          !(t = item(R, stidx("t2_iop_add_%d_%d_k", d, b->mem ? d : b->reg)))) return 0;
      t->a = (uint32_t)n;
      return 1;
    }
  }
  if (c->isk || c->mem || c->reg != d || (!b->isk && !b->mem && b->reg == d))
    return iload(R, d, b) && iop(R, op, d, c);
  if (comm) return iop(R, op, d, b);
  if (strcmp(op, "sub") == 0)  /* b - d == -d + b */
    return newitem(R, stidx("t2_ineg_%d", d)) >= 0 && iop(R, "add", d, b);
  return iload(R, ISCR, b) && iop(R, op, ISCR, c) && movereg(R, TY_INT, d, ISCR);
}

/*
** The divisor 'y' of the instruction at 'pc' is an upvalue, mostly one that never
** changes ('local BASE = 1000' before the function).  Then it is compared with the
** value that it has now, and becomes a constant.
*/
static int samediv (TR *R, int pc, Opnd *y) {
  Opnd b, c;
  const TValue *o;
  int s, ty;
  if (y->isk || y->ty != TY_INT) return 1;
  operands(R, pc, &b, &c);
  s = srcof(R, c.slot);
  if ((s < R->nr && (!ISKEPT(R, s) || R->kept[s - KEPT(R)].op != KUPVAL)) ||
      findfb(R, pc, c.slot, 12) != NULL ||
      (o = specval(R, pc, c.slot, 0, &ty)) == NULL || !ttisinteger(o) ||
      ivalue(o) <= 0) return 1;
  if (R->mode == M_EMIT) {
    int it, r = iopnd(R, y);
    if (r < 0 || (it = newitem(R, stidx("t2_isk_%d", r))) < 0 ||
        !guarditem(R, it, pc, c.slot, 12)) return 0;
    R->items[it].kc = pooli(R, ivalue(o));
  }
  opimm(y, ivalue(o));
  return 1;
}

static int arith (TR *R, int pc, OpCode op, int a, Opnd *b, Opnd *c) {
  const char *name;
  int comm = 0, rt, d;
  switch (op) {
    case OP_ADD: case OP_ADDK: case OP_ADDI: name = "add"; comm = 1; break;
    case OP_SUB: case OP_SUBK: name = "sub"; break;
    case OP_MUL: case OP_MULK: name = "mul"; comm = 1; break;
    case OP_DIV: case OP_DIVK: name = "div"; break;
    case OP_MOD: case OP_MODK: name = "mod"; break;
    case OP_IDIV: case OP_IDIVK: name = "idiv"; break;
    case OP_BAND: case OP_BANDK: name = "band"; comm = 1; break;
    case OP_BOR: case OP_BORK: name = "bor"; comm = 1; break;
    case OP_BXOR: case OP_BXORK: name = "bxor"; comm = 1; break;
    case OP_SHL: case OP_SHLI: name = "shl"; break;
    default: name = "shr"; break;
  }
  if (ISBITOP(op) && (b->ty == TY_FLT || c->ty == TY_FLT)) {
    if (!toint(R, pc, (b->ty == TY_FLT) ? b : c)) return 0;
  }
  if (op == OP_DIV || op == OP_DIVK) rt = TY_FLT;
  else rt = (b->ty == TY_INT && c->ty == TY_INT) ? TY_INT : TY_FLT;
  if ((op == OP_MOD || op == OP_IDIV) && rt == TY_INT && !samediv(R, pc, c)) return 0;
  if ((op == OP_MOD || op == OP_IDIV) && !c->isk && R->mode == M_EMIT) {
    int s = iopnd(R, c);
    if (s < 0 || !exititem(R, newitem(R, stidx("t2_idivchk_%d", s)),
                           newexit(R, EX_T1, pc, 0, 0, 0))) return 0;
  }
  if (!def(R, a, rt, &d)) return 0;
  if (R->mode == M_EMIT) {
    int ok;
    if (rt == TY_INT) ok = iarith(R, name, comm, d, b, c);
    else {
      if (comm && b->isk) { Opnd *t = b; b = c; c = t; }
      ok = fop(R, name, d, freg(R, !c->isk && !c->mem && c->ty == TY_FLT &&
                                   c->reg == d ? 7 : d, b), c);
    }
    if (!ok || !stdef(R, a, rt, d)) return 0;
  }
  return copyinto(R, pc) && fall(R, pc + 2);
}

/* (EMIT) the float registers that a stencil with a call has to preserve: those
   below the result */
static int floatsused (TR *R) {
  int s, k = 0;
  for (s = 0; s < R->ns; s++)
    if ((R->cur[s] & ST_REG) && TYPE(R->cur[s]) == TY_FLT && R->creg[s] >= k &&
        !luaJ_mutated("t2.call.saves")) k = R->creg[s] + 1;
  return k;
}

/* (EMIT) register 'd' := f(x) or, unless 'y' is NULL, f(x, y).  The stencil
   saves the integers and as many floats as are in use; it computes in F7 */
static int callflt (TR *R, FltFn f, int d, const Opnd *x, const Opnd *y) {
  int n = (y != NULL) ? scr(R, TY_FLT) : 0;
  Item *t;
  if (y != NULL && n != NFREG - 1) {  /* (not saved, so the last one) */
    R->needf = 1;
    return fail(R, "scratch");
  }
  if (n < 0 || !floadf(R, 7, x) || (y != NULL && !floadf(R, n, y))) return 0;
  if (!(t = item(R, stidx("t2_fcall%s_%d", y == NULL ? "1" :
                          f == FN(luaJ_h_nummod) ? "m" : "2", floatsused(R))))) return 0;
  t->pc0 = ADDR(f);
  return movereg(R, TY_FLT, d, 7);
}

/* (EMIT) Fd := x // y */
static int lowfloor (TR *R, int d, const Opnd *x, Opnd y) {
  if (!y.isk && y.ty == TY_INT) {  /* (F7 has the other one) */
    int n = scr(R, TY_FLT);
    if (n < 0 || !floadf(R, n, &y)) return 0;
    y.ty = TY_FLT; y.mem = 0; y.reg = n;
  }
  return floadf(R, 7, x) && fop(R, "idiv", 7, 7, &y) && movereg(R, TY_FLT, d, 7);
}

/* '^', and '%' and '//' of floats */
static int lowpow (TR *R, int pc, int a, const Opnd *x, const Opnd *y) {
  OpCode op = GET_OPCODE(R->code[pc]);
  int d, s;
  if (!def(R, a, TY_FLT, &d)) return 0;
  if (R->mode == M_EMIT &&
      (!(op != OP_POW && op != OP_POWK && !ISMOD(op)
         ? lowfloor(R, d, x, *y)
         : !ISMOD(op) && y->isk && y->n == 2  /* (as 'luai_numpow') */
         ? (s = freg(R, d, x)) >= 0 &&
           newitem(R, stidx("t2_fop_mul_%d_%d_%d", d, s, s)) >= 0
         : callflt(R, ISMOD(op) ? FN(luaJ_h_nummod) : FN(fpow), d, x, y)) ||
       !stdef(R, a, TY_FLT, d))) return 0;
  return fall(R, pc + 2);
}

/* the operands of a comparison.  An integer in an upvalue without a register is
   loaded from there, when the other one needs no scratch register */
static int cmpopnds (TR *R, int pc, Opnd *x, Opnd *y) {
  Opnd *o = (!y->isk && srcof(R, y->slot) >= R->nr) ? y : x, *p = (o == y) ? x : y;
  int a = o->slot, s = o->isk ? 0 : srcof(R, a);
  if (!p->isk && !opreg(R, p, p->slot, -1)) return 0;
  if (o->isk) return 1;
  if (s < R->nr || (R->cur[s] & ST_REG) || p->mem || peekn(R, pc, a) != TY_INT)
    return opreg(R, o, a, -1);
  o->ty = TY_INT; o->reg = ISCR; o->mem = 0; o->slot = s;
  return R->mode != M_EMIT ||
         guarditem(R, loaditem(R, s, TY_INT, 0, ISCR), pc, a, 0);
}

/* (a float with an integer: that one is converted, and when it is too large
   for it, tier 1 compares.  On the way to 'J' slot 'f', if any, is
   the result) */
static int cmpjump (TR *R, int pc, const char *cond, Opnd *x, Opnd *y,
                    int k, int J, int f) {
  int isflt = (x->ty == TY_FLT || y->ty == TY_FLT), it;
  int xconv = isflt && !x->isk && x->ty == TY_INT;
  int yconv = isflt && !y->isk && y->ty == TY_INT;
  int sc = -1;
  Ref rj, w = ref(K_NEXT, 0);
  char ax[2] = "k", ay[2] = "k";
  if (R->mode == M_EMIT) {
    if (xconv || yconv) w = newslow(R, pc, 0);
    if (isflt) {  /* the first operand in F7 */
      if (xconv) {
        int s = iopnd(R, x);
        if (s < 0 || !exititem(R, newitem(R, stidx("t2_fcvtx_7_%d", s)), w))
          return 0;
      }
      else if (!floadf(R, 7, x)) return 0;
      sc = 7;
    }
    else if ((x->mem || y->mem) &&
             !ldslot(R, TY_INT, sc = ISCR, x->mem ? x->slot : y->slot)) return 0;
    if (!x->isk || isflt) ax[0] = (char)('0' + (x->mem || isflt ? sc : x->reg));
    if (y->mem && (x->mem || isflt)) ay[0] = 'm';
    else if (!y->isk) ay[0] = (char)('0' + (y->mem ? sc : y->reg));
  }
  if ((f >= 0 && !copyslot(R, GETARG_A(R->code[pc]), f)) || !branch(R, J, J <= pc, &rj)) return 0;
  if (R->mode == M_EMIT) {
    /* TARGET when !(cond == k), i.e. to pc + 2, which falls through */
    it = newitem(R, stidx("t2_%ccmp%s_%s%s_%s_%s", isflt ? 'f' : 'i',
                          yconv ? "i" : "", k ? "" : "n", cond, ax, ay));
    if (!exititem(R, it, w)) return 0;
    R->items[it].target = rj;
    R->items[it].cont = ref(K_ITEM, it + 1);
    if (y->mem && (x->mem || isflt))
      R->items[it].ra = (uint32_t)y->slot * sizeof(StackValue);
    if (y->isk || (x->isk && !isflt)) {
      const Opnd *o = y->isk ? y : x;
      R->items[it].kc = isflt ? poolf(R, o->n) : pooli(R, o->i);
    }
  }
  return 1;
}

/* R[a] := R[b] + (C - 127), the key of arrays only: added there */
static int addkey (TR *R, int pc, int a, int b) {
  Opnd x;
  int s = srcof(R, b);
  if (!opreg(R, &x, b, a) || !killcopies(R, a)) return 0;
  R->cur[a] = SUMOF(s, GETARG_C(R->code[pc]));
  R->sums = 1;
  return fall(R, pc + 2);
}

/* R[a] := R[b] ('b' may be an upvalue): done when one of them changes or
   the slot is needed */
static int lowmove (TR *R, int pc, int a, int b) {
  return copyslot(R, a, b) &&
         (GET_OPCODE(R->code[pc]) != OP_MOVE || tohome(R, a)) &&
         fall(R, tgt(R, pc, JIT_HOLE_CONT));
}

/* the number of a layout, or MAXFACTS */
static int layoutcl (TR *R, uint32_t nc, const void *key, const void *key2,
                     int ty, const LClosure *cl) {
  int i;
  for (i = 0; i < R->nlayout; i++)
    if (R->layout[i].nc == nc && R->layout[i].key == key &&
        (R->layout[i].key2 == key2 || luaJ_mutated("t2.fact.key2")) &&
        R->layout[i].ty == ty &&
        R->layout[i].cl == cl) return i;
  /* (items are many: they leave some for the others) */
  if (i >= MAXFACTS - (ty == LY_ITEM || ty == LY_INDEX ? 16 : 0)) return MAXFACTS;
  R->layout[i].nc = nc; R->layout[i].key = key; R->layout[i].ty = ty;
  R->layout[i].key2 = key2; R->layout[i].cl = cl; R->layout[i].pc = -1;
  R->nlayout++;
  if (ty == LY_ITEM) R->itemf |= FACT(i);
  return i;
}
#define lookedup(R,i,at)  \
	((void)((R)->layout[i].pc < 0 && ((R)->layout[i].pc = (at))))

/* fact 'i' was checked for the value of slot 's' (and its copies) */
static void newfact (TR *R, int s, int i) {
  int k;
  if (R->mode == M_ANALYZE) R->looked[s] |= FACT(i);
  for (k = 0; k < R->ns && i < MAXFACTS; k++)
    R->facts[k] |= (srcof(R, k) == s) ? FACT(i) : 0;
}

/* what is known of the table in slot 's' for an access with cache 'nc' to 'key',
   as the first letter of its stencil: 'q': the key is there; 's': the size; or 'b' */
static int nodeknown (TR *R, int s, uint32_t nc, const void *key) {
  int k, res = 'b';
  for (k = 0; k < R->nlayout; k++) {
    const Layout *y = &R->layout[k];
    if (!(R->facts[s] >> k & 1)) continue;
    if (y->ty == LY_LID && luaJ_lidhas(R->L, (int)y->nc, NCAT(nc), key)) return 'q';
    if (!HASNODE(y)) continue;
    if (y->nc == nc && y->key == key) return 'q';
    if ((y->nc & 0xff) == (nc & 0xff)) res = 's';
  }
  return res;
}

/* table 'o', if it is one, gets its number, and so do some of those in it */
static void giveids (TR *R, const TValue *o, int depth) {
  Table *t;
  unsigned k;
  TValue v;
  if (o == NULL || !ttistable(o)) return;
  t = hvalue(o);
  luaJ_givelid(R->L, t);
  if (depth == 0) return;
  if (t->asize > 0 && luaH_getint(t, 1, &v) == ctb(LUA_VTABLE)) giveids(R, &v, depth - 1);
  for (k = 0; k < sizenode(t) && k < 16; k++)
    giveids(R, gval(gnode(t, k)), depth - 1);
}

/* an access (cache 'nc') to 'key' of the table of slot 'a' in register 't': if it
   is not known where the key is, a check of the table's layout tells where all are */
static int lidchk (TR *R, int pc, int a, int t, uint32_t nc, const void *key) {
  int id, i, it, s = srcof(R, a);
  if (nodeknown(R, s, nc, key) == 'q' || findfb(R, pc, GETARG_A(R->code[pc]), 11) ||
      (id = luaJ_lidof(R->L, NCAT(nc), key)) == 0 ||
      (i = layoutof(R, (uint32_t)id, NULL, LY_LID)) == MAXFACTS) return 1;
  lookedup(R, i, pc);
  if (R->mode == M_EMIT) {
    if ((it = newitem(R, stidx("tm_lid_%d", t))) < 0 ||
        !exititem(R, it, newguard(R, pc, 11))) return 0;
    R->items[it].a = (uint32_t)id;
  }
  newfact(R, s, i);
  return 1;
}

/* before a typed access at 'pc' (cache 'nc') to 'key' of the table of slot
   'a', in register 't': its layout is checked, unless known ('w': slow path);
   or, with 'how', by the access itself, in this way */
static int layoutchk (TR *R, int pc, int a, int t, uint32_t nc,
                      const void *key, int ty, Ref w, int *how) {
  int it, how_, s = srcof(R, a);
  int i = layoutof(R, nc, key, ty);
  if (i < MAXFACTS) lookedup(R, i, pc);
  if (hasfact(R, s, i)) return 1;
  if (!lidchk(R, pc, a, t, nc, key)) return 0;
  how_ = nodeknown(R, s, nc, key);  /* c: check all, k: the key, q: the type */
  how_ = how_ == 'b' ? 'c' : how_ == 's' ? 'k' : 'q';
  if (how != NULL) *how = how_;
  else if (R->mode == M_EMIT) {
    it = t1item(R, stidx("tm_bk%c%c_%d", how_, TYC(ty), t), pc, w);
    if (it < 0) return 0;
    bake(&R->items[it], nc, key);
  }
  newfact(R, s, i);
  return 1;
}

/* the pseudo-slot for the array of the table in slot 's', or -1; with 'h'
   not -1 there may be a new one, wanted in the loop at 'h' */
static int arrslot (TR *R, int s, int h) {
  int k, pc;
  for (k = 0; k < NARR && R->arrof[k] != s; k++) ;
  if (h < 0 || R->mode != M_ANALYZE || R->narr == 0)
    return k < NARR ? ARRS(R) + k : -1;
  if (k == NARR) for (k = 0; k < NARR && R->arrof[k] >= 0; k++) ;
  if (k == NARR) return -1;
  R->arrof[k] = (short)s;
  for (pc = R->h; pc < R->vn; pc++)
    if (inr(R, pc) && R->loop[pc] == h) AIN(R, pc)[ARRS(R) + k] = W_NUM;
  return ARRS(R) + k;
}

/* the register that has it, or -1 */
static int arrreg (TR *R, int s) {
  int k = arrslot(R, s, -1);
  if (k < 0 || !(R->cur[k] & ST_REG)) return -1;
  countuse(R, k);
  return R->mode == M_EMIT ? R->creg[k] : 0;
}

/* did the loop with its count in slot 'l' have two or three turns when it last
   ran, as over the coordinates of a point?  (Its slots may be dead, but mostly
   nothing has overwritten them; a region may have left the index at 1.)  Or
   does it always, 'for d = -1, 1', or have a step that is not the constant 1? */
static int shortloop (TR *R, int h, int l) {
  const Instruction *j = &R->code[h - 4];  /* the start and the limit */
  const TValue *o = (l + 2 < R->nr) ? frameval(R, l + 2) : NULL;
  if (stepone(R, h - 1) != 1 ||
      (GET_OPCODE(j[0]) == OP_LOADI && GET_OPCODE(j[1]) == OP_LOADI &&
       GETARG_sBx(j[1]) - GETARG_sBx(j[0]) <= 2)) return 1;
  return o != NULL && ttisinteger(o) && ttisinteger(o - 2) && ttisinteger(o - 1) &&
         ivalue(o - 1) == 1 && l_castS2U(ivalue(o)) + l_castS2U(ivalue(o - 2)) - 2u <= 1u;
}

/* is the integer in slot 'c' the index of the counted loop around 'pc', or that
   and values that the loop does not change ('*from': the fact that says so),
   plus a constant?  Then '*nc' has the slot of the loop and the constant */
static int byindex (TR *R, int pc, int c, uint32_t *nc, const void **from) {
  int h = R->loop[pc], e = h < 0 ? 0 : R->lend[h], l = e ? GETARG_A(R->code[e]) : 0;
  int s = srcof(R, c);
  State v = R->cur[s];
  Facts f;
  *from = NULL;
  *nc = (uint32_t)l | 127u << 8;
  if ((v & ST_SUM) && !luaJ_mutated("t2.index.off")) *nc = (uint32_t)l | OFF(v) << 8;
  if (v & ST_SUM) s = SRC(v);
  if (e == 0 || s == l + 2) return e;
  for (f = R->facts[s]; f; f &= f - 1) {
    const Layout *y = &R->layout[__builtin_ctzll(f)];
    if (y->ty != LY_INDEX) continue;
    if (!luaJ_mutated("t2.index.from")) *from = y;
    return 1;
  }
  return 0;
}

/* the fact LY_INDEX about the sum of slots 'x' and 'y' ('sub': x - y), or -1 */
static int indexsum (TR *R, int pc, int x, int y, int sub) {
  int k, h = R->loop[pc];
  uint32_t nc, o;
  const void *from;
  if (h < 0 || peekn(R, pc, x) != TY_INT || peekn(R, pc, y) != TY_INT) return -1;
  if (!sub && !byindex(R, pc, x, &nc, &from)) { k = x; x = y; y = k; }
  o = luaJ_mutated("t2.index.fixed") ? (uint32_t)srcof(R, y) + 1 + (127u << 8) : fixed(R, h, y);
  if (o == 0 || !byindex(R, pc, x, &nc, &from)) return -1;
  if (sub && !luaJ_mutated("t2.index.sub")) o |= 1u << 24;
  k = layoutcl(R, nc, (void *)(uintptr_t)o, from, LY_INDEX, NULL);
  return k < MAXFACTS ? k : -1;
}

/* how many instructions of loop 'h' load the upvalue with the pseudo-slot 's' */
static int loadsup (TR *R, int h, int s) {
  int pc, n = 0;
  for (pc = h; s >= R->nr && pc < R->vn; pc++)
    n += inr(R, pc) && R->loop[pc] == h && !R->ctxof[pc] &&
         GET_OPCODE(R->code[pc]) == OP_GETUPVAL && R->nr + GETARG_B(R->code[pc]) == s;
  return n;
}

/* loop 'h' is to keep the table that each turn loads into slot 'b' before 'pc', from
   an upvalue of the region's function */
static int keepup (TR *R, int pc, int h, int b) {
  Kept v;
  int k;
  while (--pc >= h && (GET_OPCODE(R->code[pc]) != OP_GETUPVAL || R->ctxof[pc] ||
                       GETARG_A(R->code[pc]) != b)) ;
  if (pc < h || R->same[pc] != 2 || R->loop[pc] != h || findfb(R, pc, b, 0) != NULL) return -1;
  v = place(R, h, pc);
  if (v.b == 0 || R->mode != M_ANALYZE || BIT(&R->lw[h * 4], LW_BRIDGE)) return -1;
  v.ty = TY_TAB;
  for (k = 0; k < R->nkept; k++) if (memcmp(&R->kept[k], &v, sizeof(v)) == 0) return -1;
  if (newkept(R, &v) >= 0) R->more = 1;
  return -1;
}

/*
** Floats by the index of a loop: 'for i = lo, hi do ... a[i] ... end'.  Its
** first iteration checks all of them at once; the others read and store them
** without looking at size and tags.  (Not in the loop's own region: that is
** entered in the middle, after each time that the loop was left, and would
** check all again.)  Is it known that item R[c] of the table R[b] is a float?
** If so, returns the slot that has the table in memory (not 'b' when that is
** a copy: it might be written for this only, each time), or the pseudo-slot of
** one that the loop keeps ('keptslot'); -1: no; -2: error.
*/
static int items (TR *R, int pc, int b, int c, int check) {
  int i, k, it, s = srcof(R, b), h = R->loop[pc], l, up = -1;
  uint32_t nc;
  const void *from;
  if (!byindex(R, pc, c, &nc, &from)) return -1;
  l = (int)(nc & 0xff);
  if (s >= R->nr) { up = s; s = b; }  /* an upvalue */
  i = layoutcl(R, nc, NULL, from, TY_FLT, NULL);
  if (!hasfact(R, s, i)) {
    int st = R->cur[up < 0 ? s : up], used = (R->mode == M_ANALYZE);
    if (!check || i == MAXFACTS || R->nodes[R->n].steady || shortloop(R, h, l) ||
        (!R->r->fun && h == R->h) || findfb(R, pc, b, 2) != NULL ||
        (TYPE(st) != TY_TAB && (TYPE(st) || !guesstab(R, pc, b)))) return -1;
    k = R->nodeof[(h - R->h) * TR_PCNODES + 1];  /* do the others use it? */
    if (!used && (k < 0 || !(R->nodes[k].facts[s] >> i & 1))) return -1;
    if (up >= 0) {
      if (b >= R->nf || BIT(&R->lw[h * 4], b)) return keepup(R, pc, h, b);
      if (!endcopy(R, b)) return -2;  /* (the loop does not change the slot) */
    }
    if (!flush1(R, s) || !flush1(R, l) || !flush1(R, l + 1)) return -2;
    if (R->mode == M_EMIT) {
      Opnd x;
      int r;
      if ((TYPE(st) != TY_TAB && !typeditem(R, s, TY_TAB, 0, -1, pc, s, 0)) ||
          !keyopnd(R, &x, c, -1) || (r = iopnd(R, &x)) < 0) return -2;
      it = slotitem(R, stidx("tm_rchk_%d", r), l);
      if (!guarditem(R, it, pc, b, 2)) return -2;
      R->items[it].rb = SLOTS(s); R->items[it].ko = luaJ_mutated("t2.index.key") ? 127 : x.off;
      R->items[it].bn[0].off = (uint32_t)i;  /* (for the check) */
    }
    newfact(R, s, i);
    if ((k = arrslot(R, s, h)) >= 0 && (k = setreg(R, k, TY_INT, 0)) >= 0 &&
        R->mode == M_EMIT) {
      if ((it = newitem(R, stidx("tm_arr_%d", k))) < 0) return -2;
      R->items[it].rb = SLOTS(s);
    }
  }
  return flush1(R, s) ? s : -2;
}

/*
** Items from one turn of a loop to the next: 'for i = .. do t[i] = f(t[i-1])'.
** The number stored in t[i] (at 'cset') stays in a register, as the first of
** two pseudo-slots.  At the end of the turn ('cend') it is the second one, the
** item t[i-1] of the next turn, if the step is what the key of the load (at
** 'cget') needs.  Any other store that may be to t[i] forgets both, and another
** table in the slot of 't' ('newvalues'); there is no bridge in such loops.
** The store and the load are in different parts of a turn, so that both
** pseudo-slots can have the same register.
*/
static void carry (TR *R) {
  int e, g, s, h, pc, step;
  for (s = R->h + 1; s < R->vn && !R->cend; s++) {
    Instruction i = R->code[s], j;
    if (!inr(R, s) || GET_OPCODE(i) != OP_SETTABLE || GETARG_k(i) || R->inl[s] ||
        (h = R->loop[s]) < 0 || (e = R->lend[h]) == 0 || R->ctxof[s] != R->ctxof[e] ||
        GETARG_B(i) != GETARG_A(R->code[e]) + 2) continue;
    j = R->code[h - 2];  /* before the FORPREP; a guess: 't2_step' checks it */
    step = GET_OPCODE(j) == OP_LOADI ? GETARG_sBx(j) : 1;
    for (g = h + 2; g < s && !R->cend; g++) {
      j = R->code[g - 2];
      if (GET_OPCODE(R->code[g]) == OP_GETTABLE && R->loop[g] == h && !R->inl[g] &&
          GETARG_B(R->code[g]) == GETARG_A(i) && GET_OPCODE(j) == OP_ADDI &&
          GETARG_A(j) == GETARG_C(R->code[g]) && GETARG_B(j) == GETARG_B(i) &&
          (step == 1 || step == -1) && GETARG_sC(j) == -step &&
          findfb(R, e, GETARG_A(R->code[e]) + 1, 0) == NULL) {
        R->cget = g; R->cset = s; R->cend = e;
      }
    }
  }
  if (!R->cend) return;
  R->narr = NPSEUDO;
  for (pc = 0; pc < NCARRY; pc++)
    R->arrof[NARR + NUPT + pc] = (short)GETARG_A(R->code[R->cset]);
}

/* what 'ant' says of the pseudo-slots of 'carry' */
static void antcarry (TR *R) {
  int pc, k = CARRY(R), h = R->cend ? R->loop[R->cend] : 0;
  for (pc = R->h; R->cend && pc < R->vn; pc++) {
    int at = pc;
    if (!inr(R, pc) || R->loop[pc] != h) continue;
    while (R->ctxof[at] != R->ctxof[h]) at = CT(R, at)->callpc;
    if (at > R->cset) AIN(R, pc)[k] = W_NUM;
    if (at >= R->cset && at < R->cend) AOUT(R, pc)[k] = W_NUM;
    if (at <= R->cget) AIN(R, pc)[k + 1] = W_NUM;
    if (at < R->cget || at == R->cend) AOUT(R, pc)[k + 1] = W_NUM;
  }
}

/* number 'c' of those two has the value of type 'ty' in register 'reg' now */
static int setcarry (TR *R, int c, int ty, int reg) {
  int d = setreg(R, CARRY(R) + c, ty, 0);
  if (R->mode == M_MARK) R->wwt[webfind(R, WOUT(R, R->n, CARRY(R) + c))] += R->w;
  return R->mode != M_EMIT || d < 0 || movereg(R, ty, d, reg);
}

/* the end of a turn; 'v': the state of the first one */
static int nextcarry (TR *R, int pc, int v) {
  int it, k = CARRY(R), s = GETARG_A(R->code[pc]) + 1;
  if (R->mode == M_EMIT) {  /* the step */
    if ((it = slotitem(R, JIT_ST_t2_step, s)) < 0) return 0;
    R->items[it].kc = pooli(R, -(lua_Integer)GETARG_sC(R->code[R->cget - 2]));
    if (!guarditem(R, it, pc, s, 0)) return 0;
  }
  if (R->mode == M_MARK) webjoin(R, WIN(R, R->n, k), WOUT(R, R->n, k + 1));
  return setcarry(R, 1, TYPE(v), R->creg[k]);
}

/*
** Values that stay the same in a loop: 'for i = .. do .. self.rows[j][i] ..'.
** The first turn leaves what such a load gives in a slot of its own, after
** those of the frames; the others copy it from there, without the load and its
** checks.  What it loads from is a slot that the loop does not write or another
** such value ('fixed'), also by a copy, as the arguments of an inlined call are.
** Typed loads find it in that table itself: what '__index' leads to is not kept.
** So does what upvalues of inlined functions have, when the loop does not change
** which function it is, and a function to be called ('ty' 0).
** There are no bridges in such loops (one in a function that is inlined ends it
** for all: 'LW_BRIDGE'), so that only stores could change one of
** these places: those to fields have other names, and those of numbers to items
** go to a place that has no table, which is checked ('lowset'); all others end
** it ('nokept').
** A number in a field may also be stored by the loop, always through the slot
** it is loaded from ('st'): the slot gets the new value, too ('stkept'), so that
** 's.n = s.n + x' does not wait for the store of the turn before.
*/

static int numload (TR *R, int pc, int a);

/* the value of slot 's' as an operand that loop 'h' does not change, or 0 */
static uint32_t fixed (TR *R, int h, int s) {
  int v = R->cur[s];
  uint32_t off = (v & ST_SUM) ? OFF(v) : 127;
  if (ISVT(v)) return 0;
  if (v & PENDING) s = SRC(v);
  if (s < R->nf ? BIT(&R->lw[h * 4], s) :
      s < R->nr ? (!ISKEPT(R, s) || R->kept[s - KEPT(R)].h != h ||
                   (R->kept[s - KEPT(R)].st && !luaJ_mutated("t2.keep.stored")) ||
                   !R->cur[s]) :
      (ISARR(R, s) || s == ROOM(R) || R->lw[h * 4 + 3] >> 63)) return 0;
  return (uint32_t)s + 1 + (off << 8);
}

/* the place that the instruction at 'pc' of loop 'h' loads from or stores to;
   without 'b': not a fixed one */
static Kept place (TR *R, int h, int pc) {
  Instruction i = R->code[pc];
  OpCode op = GET_OPCODE(i);
  int k = op >= OP_SETTABUP ? GETARG_B(i) : GETARG_C(i);
  Kept v;
  memset(&v, 0, sizeof(v));
  v.h = h;
  if (R->ctxof[pc] && (op == OP_GETUPVAL || op == OP_GETTABUP)) {
    v.op = KUPVAL; v.c = (uint32_t)GETARG_B(i);
    if (op == OP_GETTABUP) v.key = fieldkey(CT(R, pc)->p, i);
    if (!(R->lw[h * 4 + 3] >> 63) || luaJ_mutated("t2.keep.setup")) {
      int is = factof(R, CT(R, pc)->off - 1, LY_IS);
      v.b = is < MAXFACTS ? (uint32_t)is + 1 + KCLOSURE
                          : fixed(R, h, CT(R, pc)->off - 1);
    }
    return v;
  }
  if (op == OP_GETUPVAL) {  /* of the region's own function */
    v.op = KUPVAL; v.c = (uint32_t)GETARG_B(i);
    if (!(R->lw[h * 4 + 3] >> 63)) v.b = KCLOSURE;
    return v;
  }
  if (op != OP_SETTABUP || !R->ctxof[pc] || luaJ_mutated("t2.keep.othup"))
    v.b = fixed(R, h, fieldtab(R, i));
  if (op == OP_GETI || op == OP_SETI) { v.op = 1; v.c = (uint32_t)k; }
  else if (op != OP_GETTABLE && op != OP_SETTABLE) v.key = fieldkey(CT(R, pc)->p, i);
  else if (peekn(R, pc, k) != TY_INT || (v.c = fixed(R, h, k)) == 0) v.b = 0;
  return v;
}

/* may a store of the loop change what 'v' is loaded from?  (Not that of a
   number, where a table is.)  2: only what 'stkept' may keep up with */
static int unkept (TR *R, const Kept *v) {
  int pc, st = 0;
  if (v->op == KUPVAL && v->key == NULL) return 0;
  for (pc = R->h; pc < R->vn; pc++) {
    Instruction i = R->code[pc];
    OpCode op = GET_OPCODE(i);
    Kept w;
    if (!inr(R, pc) || R->loop[pc] != v->h || R->retto[pc] >= 0 || R->cold[pc]) continue;
    if (op == OP_CALL && !R->inl[pc] && setsitem(R, pc)) return 1;
    if (op < OP_SETTABUP || op > OP_SETFIELD) continue;
    if (!SETSFIELD(i)) {
      if (R->plan[pc] != P_SET) return 1;
      if (v->key != NULL || v->ty == TY_TAB || luaJ_mutated("t2.keep.item")) continue;
    }
    else if (v->key != fieldkey(CT(R, pc)->p, i) || luaJ_mutated("t2.keep.field")) continue;
    w = place(R, v->h, pc);
    if (v->ty == TY_TAB || v->ty == 0 || GETARG_k(i) || (w.b && w.b != v->b) ||
        w.c != v->c || w.op != v->op || R->nost) return 1;
    st = 2;
  }
  return st;
}

/* a slot for 'v', or -1 */
static int newkept (TR *R, const Kept *v) {
  int pc, k = R->nkept;
  if (k >= R->nroom - NTOP || R->mode != M_ANALYZE) return -1;
  memcpy(&R->kept[R->nkept++], v, sizeof(*v));
  for (pc = R->h; pc < R->vn; pc++)
    if (inr(R, pc) && R->loop[pc] == v->h)
      AIN(R, pc)[KEPT(R) + k] = AOUT(R, pc)[KEPT(R) + k] = W_NUM | W_TAB;
  return KEPT(R) + k;
}

/* the value of slot 's' now, as an operand in 'kept', or 0; 'st' is 3 if loop
   'h' changes it */
static uint32_t operand (TR *R, int h, int s, int *st) {
  int o = R->cur[s];
  if (!fixed(R, h, s)) *st = 3;
  if (o & PENDING) s = SRC(o);
  if (s >= R->nr || s == GETARG_A(R->code[R->pc]) ||  /* (x = x + y, o = o.next:
         copies of x get their value first) */
      (s >= R->nf && (!ISKEPT(R, s) || R->kept[s - KEPT(R)].st))) return 0;
  return (uint32_t)s + 1 + ((o & ST_SUM ? OFF(o) : 127u) << 8);
}

/* the slot for 'v', which 'pc' gives and the loop changes ('st' 3), or -1.  It
   gets one when the analysis finds that it comes a second time in a turn */
static int again (TR *R, int pc, const Kept *v) {
  int k;
  if (R->nost) return -1;
  for (k = 0; k < R->nkept; k++)
    if (memcmp(&R->kept[k], v, sizeof(*v)) == 0) return KEPT(R) + k;
  if (R->mode != M_ANALYZE) return -1;
  if (R->same[pc] == 4) return newkept(R, v);
  if (R->same[pc] != 5) return -1;
  for (k = 0; k < NSEEN; k++)
    if (R->seen[k].pc != pc && R->same[R->seen[k].pc] != 4 &&
        memcmp(&R->seen[k].v, v, sizeof(*v)) == 0) {
      if (R->nsums < NKEPT) {
        R->same[R->rep[R->nsums++] = R->seen[k].pc] = 4;
        R->more = R->nkept < R->nroom - NTOP ? 1 : 2;
      }
      R->seen[k].v.st = 0;
      return -1;
    }
  k = R->iseen++ % NSEEN;
  R->seen[k].v = *v; R->seen[k].pc = pc;
  return -1;
}

/*
** Integer products and sums are kept too, mostly for the keys of arrays, as
** (y - 1) * w + x: a product of values that the loop does not change ('st' 0),
** and what comes more than once in a turn, until one of its operands changes
** ('endsums').  The latter are found by the analysis ('seen'), which then
** starts again.
*/
static int keptsum (TR *R, int pc) {
  Instruction i = R->code[pc];
  int k, h = R->loop[pc];
  uint32_t s[2];
  Kept v;
  if (h < 0 || R->plan[pc] != P_ARITH) return -1;
  memset(&v, 0, sizeof(v));
  v.h = h; v.op = GET_OPCODE(i); v.ty = TY_INT;
  for (k = 0; k < 2; k++) {
    int x = k ? GETARG_C(i) : GETARG_B(i);
    if (peekn(R, pc, x) != TY_INT || (s[k] = operand(R, h, x, &v.st)) == 0) return -1;
  }
  k = s[0] > s[1];  /* (in any order) */
  v.b = s[k]; v.c = s[!k];
  if (v.st) return (R->same[pc] == 5 && (AOUT(R, pc)[GETARG_A(i)] &
                    (W_NUM | W_ARI)) != W_NUM) ? -1 : again(R, pc, &v);
  for (k = 0; k < R->nkept; k++)
    if (memcmp(&R->kept[k], &v, sizeof(v)) == 0) return KEPT(R) + k;
  return R->same[pc] == 2 ? newkept(R, &v) : -1;
}

/* the same for a table in a place that is another one in every turn:
   'o.pos.x = o.pos.x + ..', 't[i].x = t[i].x + ..'.  A store to a field of this
   name ends it */
static int kepttab (TR *R, int pc) {
  Instruction i = R->code[pc];
  Kept v;
  memset(&v, 0, sizeof(v));
  v.h = R->loop[pc]; v.ty = TY_TAB;
  if (v.h < 0 || desttype(R, pc, GETARG_A(i)) != TY_TAB ||
      (v.b = operand(R, v.h, GETARG_B(i), &v.st)) == 0) return -1;
  if (GET_OPCODE(i) == OP_GETFIELD) v.key = fieldkey(CT(R, pc)->p, i);
  else if (peekn(R, pc, GETARG_C(i)) != TY_INT ||
           (v.c = operand(R, v.h, GETARG_C(i), &v.st)) == 0) return -1;
  if (v.st == 0) return -1;
  return again(R, pc, &v);
}

#define INSLOTS(x,lo,hi)	((int)((x) & 0xff) > (lo) && (int)((x) & 0xff) <= (hi))
#define CHANGES(v)	((v).st == 3 && (INSLOTS((v).b, lo, hi) || INSLOTS((v).c, lo, hi)))

/* the instruction at 'pc' changes slots: sums of them end */
static int endsums (TR *R, int pc) {
  int k, x, lo, hi;
  if (SETSFIELD(R->code[pc]))
    for (k = 0; k < NSEEN; k++)
      if (R->seen[k].v.key == (void *)fieldkey(CT(R, pc)->p, R->code[pc])) R->seen[k].v.st = 0;
  wrslots(R, pc, &lo, &hi);
  for (x = luaJ_mutated("t2.keep.sumfr") ? 0 : R->inl[pc]; x; x = R->ctx[x].alt) {  /* its frame */
    if (lo == hi || R->ctx[x].off - 1 < lo) lo = R->ctx[x].off - 1;
    hi = R->nf;
  }
  if (lo == hi) return 1;
  for (k = 0; k < NSEEN; k++) if (CHANGES(R->seen[k].v)) R->seen[k].v.st = 0;
  for (k = 0; k < R->nkept; k++) {
    int s = KEPT(R) + k;
    if (!R->cur[s] || !CHANGES(R->kept[k]) || luaJ_mutated("t2.keep.sum")) continue;
    if (!killcopies(R, s)) return 0;
    newvalues(R, s, s + 1);
    R->cur[s] = 0;
  }
  return 1;
}

/* the slot for the value that the instruction at 'pc' gives in every turn of
   its loop, or -1 */
static int keptslot (TR *R, int pc) {
  Instruction i = R->code[pc];
  Kept v;
  int k, m = -1, a = GETARG_A(i);
  if (GET_OPCODE(i) == OP_MUL || GET_OPCODE(i) == OP_ADD) return keptsum(R, pc);
  if (R->same[pc] > 2) return kepttab(R, pc);
  if (R->same[pc] == 0 || BIT(&R->lw[R->loop[pc] * 4], LW_BRIDGE) ||
      (R->ctxof[pc] && GET_OPCODE(i) == OP_GETUPVAL &&
       isself(R, pc, R->cur, R->facts))) return -1;
  v = place(R, R->loop[pc], pc);
  if (v.b == 0 || v.b >> 8 < (v.op == KUPVAL ? 126 : 127)) return -1;
  v.ty = v.b != KCLOSURE ? desttype(R, pc, a) :
         findfb(R, pc, a, 0) == NULL ? TY_TAB : TY_ANY;  /* ('keepup') */
  if (v.ty == 0) {
    const TValue *f = (AOUT(R, pc)[a] & W_FUN) && findfb(R, pc, a, 0) == NULL &&
                      (v.key != NULL || v.op == KUPVAL) ? specdef(R, pc, 0, &k) : NULL;
    if (f == NULL || !ttisLclosure(f)) return -1;
  }
  for (k = 0; k < R->nkept; k++) {  /* (one that is there: of any type) */
    Kept w = v;
    w.st = R->kept[k].st;
    if (R->cur[KEPT(R) + k]) w.ty = R->kept[k].ty;
    if (memcmp(&R->kept[k], &w, sizeof(w)) == 0) {
      m = KEPT(R) + k;
      if (R->cur[m]) break;
    }
  }
  if (m >= 0 || v.b == KCLOSURE) return m;  /* (own ones: 'keepup') */
  if (R->same[pc] < (v.op == KUPVAL ? 1 : 2) || R->mode != M_ANALYZE ||
      numload(R, pc, a) ||
      (v.st = unkept(R, &v)) == 1) return -1;
  return newkept(R, &v);
}

/* does a table that is kept come from an item? */
static int keptitem (TR *R) {
  int k;
  for (k = 0; k < R->nkept; k++)
    if (R->cur[KEPT(R) + k] && R->kept[k].key == NULL && R->kept[k].op <= 1) return 1;
  return 0;
}

/* a store may change what any of them is */
static int nokept (TR *R) {
  int s;
  for (s = KEPT(R); s < KEPT(R) + R->nkept; s++) {
    if (!killcopies(R, s)) return 0;
    if (!R->cur[s]) continue;
    R->cur[s] = 0; R->facts[s] = 0;
    noindex(R);
  }
  return 1;
}

/* a store may be to the place of a value that is kept, which ends; the slot of
   the one whose place it surely is, or -1 (-2: error) */
static int stkept (TR *R, int pc) {
  Kept w = place(R, R->loop[pc], pc);
  int k, m = -1;
  for (k = 0; k < R->nkept; k++) {
    const Kept *v = &R->kept[k];
    int s = KEPT(R) + k;
    if (!v->st || ISSUM(v) || v->key != w.key ||
        (v->st == 3 && (v->key == NULL || luaJ_mutated("t2.keep.tabst"))))
      continue;  /* (no key: see 'lowset') */
    if (v->st == 2 && v->h == w.h && v->b == w.b && v->c == w.c && v->op == w.op) {
      if (R->cur[s]) m = s;
    }
    else if (luaJ_mutated("t2.keep.other")) continue;
    if (!killcopies(R, s)) return -2;  /* (also if it was forgotten itself) */
    newvalues(R, s, s + 1);  /* (also as the key of an item) */
    R->cur[s] = 0;
  }
  return m;
}

/* the value of type 'ty' in register 'r' is stored where that of slot R->into
   comes from */
static int keepst (TR *R, int ty, int r) {
  int d;
  if (R->into < 0 || ty != R->kept[R->into - KEPT(R)].ty) return 1;
  return def(R, R->into, ty, &d) &&
         (R->mode != M_EMIT || (movereg(R, ty, d, r) && stdef(R, R->into, ty, d)));
}

/* the loads from 'pc' on, up to 'end', that may give the same in every turn of
   loop 'h' ('same'); the number of those that each turn comes to (2, 'each'):
   what others give is not known at the end of the turn, but they may give the
   same as one of these.  'fx': slots that now have a value that the loop does
   not change.  'res': does the function return one? */
static int sameloads (TR *R, int pc, int end, int h, uint64_t *fx, int each,
                      int *res) {
  int n = 0, far = each ? pc : end, k, lo, hi, t[MAXFNS];
  for (; pc < end; pc++) {
    Instruction i = R->code[pc];
    OpCode op = GET_OPCODE(i);
    int a = GETARG_A(i), b = getarg(i, POS_B, SIZE_B), x = R->inl[pc], fix = 0;
    int obj, up = !R->ctxof[pc] || (int)BIT(fx, CT(R, pc)->off - 1);
    if (!inr(R, pc) || R->loop[pc] != h) continue;
    obj = (op == OP_SELF && BIT(fx, b));
    if (R->retto[pc] >= 0) {
      if (op == OP_MOVE) *res = BIT(fx, b);
      far = end;
      continue;
    }
    for (k = x ? 0 : succs(R, pc, t); k-- > 0; )
      if (t[k] > far && t[k] > pc + 1 && R->loop[t[k]] == h) far = t[k];
    if (x && ((op == OP_TAILCALL && BIT(fx, a)) ||
              (R->ctx[x].skip && onemt(R, pc, a))))
      SETBIT(fx, FUN0(&R->ctx[x]));
    if (x && R->ctx[x].alt == 0)
      n += sameloads(R, R->ctx[x].start, R->ctx[x].start + R->ctx[x].n, h, fx,
                     pc >= far, &fix);
    else if (x || R->cold[pc] || R->open[pc]) ;
    else switch (op) {
      case OP_MOVE: case OP_ADDI: fix = BIT(fx, b); break;
      case OP_SELF:  /* (maybe always the same method) */
        fix = !findfb(R, pc, a, 0) && !findfb(R, pc, a, 6) && !findfb(R, pc, a, 11);
        break;
      case OP_VARARGPREP: fix = R->ctxof[pc] && BIT(fx, FUN0(CT(R, pc))); break;
      case OP_GETUPVAL: /* FALLTHROUGH */
      case OP_GETTABLE: case OP_GETI: case OP_GETTABUP: case OP_GETFIELD:
        fix = (op == OP_GETTABUP || op == OP_GETUPVAL ? up : (int)BIT(fx, b)) &&
              (op != OP_GETTABLE || (R->plan[pc] == P_GET && BIT(fx, GETARG_C(i))));
        R->same[pc] = (unsigned char)(fix ? 1 + (pc >= far) : 0);
        if ((R->same[pc] == 1 || !R->ctxof[pc]) && op == OP_GETUPVAL) {  /* 'lacks' */
          const TValue *v = specdef(R, pc, 0, &k);
          n += v != NULL && (ttistable(v) || (R->ctxof[pc] && ttisLclosure(v)));
        }
        else n += R->same[pc] >> 1;
        if ((op == OP_GETFIELD || (op == OP_GETTABLE && R->plan[pc] == P_GET)) &&
            !fix && pc >= far) R->same[pc] = 5;
        break;
      case OP_ADD:
        if (pc + 2 >= far) R->same[pc] = 5;
        break;
      case OP_MUL:
        fix = BIT(fx, b) && BIT(fx, GETARG_C(i));
        R->same[pc] = (unsigned char)(fix ? 1 + (pc + 2 >= far) : 0);
        n += R->same[pc] >> 1;
        for (k = pc - 1; R->same[pc] == 2 && k > pc - 8 && k >= R->h && inr(R, k); k--)
          if (GET_OPCODE(R->code[k]) == OP_ADDI && (GETARG_A(R->code[k]) == b ||
              GETARG_A(R->code[k]) == GETARG_C(i))) R->same[k] = 3;  /* ('addkey') */
        break;
      default: break;
    }
    wrslots(R, pc, &lo, &hi);
    for (; lo < hi && lo < R->nf; lo++) CLRBIT(fx, lo);
    if (fix) SETBIT(fx, op == OP_VARARGPREP ? CT(R, pc)->off - 1 : a);
    if (obj) SETBIT(fx, a + 1);
  }
  return n;
}

/* what loops write, and how many values they may keep */
static void loopsets (TR *R) {
  int pc, lo, hi, k, x, n = 0;
  for (pc = R->h; pc < R->vn; pc++) {
    int h = R->loop[pc];
    R->same[pc] = 0;
    if (!inr(R, pc) || h < 0) continue;
    if (pc == h) memset(&R->lw[h * 4], 0, 4 * sizeof(uint64_t));
    if (GET_OPCODE(R->code[pc]) == OP_SETUPVAL && R->retto[pc] < 0) {
      if (!luaJ_mutated("t2.keep.upval")) R->lw[h * 4 + 3] |= (uint64_t)1 << 63;
      continue;
    }
    wrslots(R, pc, &lo, &hi);
    for (; lo < hi && lo < R->nf; lo++) SETBIT(&R->lw[h * 4], lo);
    for (x = luaJ_mutated("t2.keep.frame") ? 0 : R->inl[pc]; x; x = R->ctx[x].alt)
      for (k = R->ctx[x].off - 1; k < R->nf; k++) SETBIT(&R->lw[h * 4], k);
  }
  for (pc = R->h; pc < R->vn; pc++)
    if (inr(R, pc) && R->loop[pc] == pc) {
      uint64_t fx[4];
      for (k = 0; k < 4; k++) fx[k] = ~R->lw[pc * 4 + k];
      n += sameloads(R, pc, CT(R, pc)->start + CT(R, pc)->n, pc, fx, 1, &x);
    }
  for (k = 0; k < R->nsums; k++, n++) R->same[R->rep[k]] = 4;
  R->nroom = n == 0 ? 0 : (n < NKEPT ? n : NKEPT) + NTOP;
  if (R->nr + R->nroom > 200) R->nroom = 0;
  R->nr += R->nroom;
}

/* the item of an array with key 'o' as a fact, or MAXFACTS */
static int itemkey (TR *R, const Opnd *o) {
  return (o->isk || o->slot < 0 || o->slot >= R->nr) ? MAXFACTS :
         layoutof(R, (uint32_t)o->slot | o->off << 8, NULL, LY_ITEM);
}

/* (EMIT) item 'it' has key 'o', in a register ('keyname'); 'el': see 'items' */
static void setkey (TR *R, int it, const Opnd *o, int el) {
  Item *t = &R->items[it];
  t->ko = o->isk ? (uint32_t)o->i - 1 : o->off;
  if (el >= 0) { t->t1pc = -1; t->rb = SLOTS(el); }
}

/* (EMIT) the end of the name of an array access: the register of the key 'o',
   or a constant, and the table's register, if any */
static int keyname (TR *R, char *ks, Opnd *o, int t) {
  int s = 0;
  if (o->isk) strcpy(ks, "_k");
  else {
    if ((s = iopnd(R, o)) < 0) return 0;
    sprintf(ks, "_%d", s);
  }
  if (t >= 0) sprintf(ks + strlen(ks), "_%d", t);
  return 1;
}

/* the slot of a value that is kept has it now: that of the instruction, too */
static int copyinto (TR *R, int pc) {
  if (R->into < 0) return 1;
  newvalues(R, R->into, R->into + 1);
  R->iscopy = 1;
  if (R->isdiv >= 0) newfact(R, R->into, R->isdiv);
  return copyslot(R, GETARG_A(R->code[pc]), R->into);
}

/* a typed load of R[a]: stencil tm_<pre>get<type>_<d><key>; 'pre': the table
   is in its slot (a), in a register (p), and known to have such items (r; x: by
   the address of its array), the field (b; f: looked for in some places) or a
   string as key (d); 'c': the key of an array; 'el': see 'items' */
static int typedload (TR *R, int pc, int a, int ty, int pre,
                      const char *key, const Opnd *c, int el) {
  Ref w = (el < 0) ? newslow(R, pc, 1) : ref(K_NEXT, 0);
  int d, how = 0, hash = findfb(R, pc, a, 5) != NULL;
  if (pre == 'b' &&
      !layoutchk(R, pc, fieldtab(R, R->code[pc]), key[1] - '0', bakedsite(R, pc),
                 KEYOF(R, pc), ty, w, &how)) return 0;
  if (c != NULL && el < 0 && (!hash || luaJ_mutated("t2.hash.get")))
    newfact(R, srcof(R, GETARG_B(R->code[pc])), itemkey(R, c));
  if (R->into >= 0) a = R->into;
  if (!def(R, a, ty, &d)) return 0;
  if (R->mode == M_EMIT) {
    int it, via7 = (ty == TY_FLT && strchr("ahd", pre) != NULL);
    it = t1item(R, how ? stidx("tm_bl%c%c_%d%s", how, TYC(ty), d, key) :
                stidx("tm_%cget%c_%d%s", pre, TYC(ty), via7 ? 7 : d, key),
                pc, w);
    if (it < 0) return 0;
    if (c != NULL) setkey(R, it, c, el);
    if (via7 && !movereg(R, TY_FLT, d, 7)) return 0;
    if (pre == 'b' || pre == 'f')
      bake(&R->items[it], bakedsite(R, pc), KEYOF(R, pc));
    if (!stdef(R, a, ty, d)) return 0;
  }
  return copyinto(R, pc) && fall(R, pc + 1);
}

/*
** Is the load at 'pc' of a number that is sometimes an integer, and the next
** instruction adds a float to it and puts the sum in the same slot?  Then the
** load can convert it: nobody sees the integer.
*/
static int numload (TR *R, int pc, int a) {
  int s;
  Opnd x, y, *o;
  if (!inr(R, pc + 1) || !ISADDMUL(GET_OPCODE(R->code[pc + 1])) ||
      GETARG_A(R->code[pc + 1]) != a || R->plan[pc + 1] != P_ARITH ||
      guessdef(R, pc, a) != TY_NUM) return 0;
  operands(R, pc + 1, &x, &y);
  o = (x.slot == a) ? &y : &x;
  if (x.isk || (o == &x && y.slot != a)) return 0;
  if (o->isk) return o->ty == TY_FLT;
  s = srcof(R, o->slot);
  return o->slot != a && s != a && TYPE(R->cur[s]) == TY_FLT;
}

/* ... from the array (p; a: the table is in its slot) or a field ('nodeknown') of the
   table in register 't' */
static int lownum (TR *R, int pc, int a, int pre, const char *key, const Opnd *c) {
  Ref w = newslow(R, pc, 1);
  int d, it;
  if (!def(R, a, TY_FLT, &d)) return 0;
  if (R->mode == M_EMIT) {
    if ((it = t1item(R, stidx("tm_%cgetn_7%s", pre, key), pc, w)) < 0) return 0;
    if (c != NULL) setkey(R, it, c, -1);
    else bake(&R->items[it], bakedsite(R, pc), KEYOF(R, pc));
    if (!movereg(R, TY_FLT, d, 7) || !stdef(R, a, TY_FLT, d)) return 0;
  }
  return fall(R, pc + 1);
}

/*
** The load at 'pc' gives an integer or a float: the ways part at once ('waykey').
** 'it' (EMIT): its item, which has a number of the frequent kind ('mostly') in the
** scratch register, or goes to TARGET with the other one in slot 'a'; or -1: the
** value is in slot 'a', where 't2_num' looks.
*/
static int mostly (TR *R, int pc, int a) {
  const TRFb *f = findfb(R, pc, a, 0);
  return (f != NULL && f->here) ? 7 : 5;
}
static int lowway (TR *R, int pc, int a, int it) {
  int d = R->creg[a], inslot = R->mode == M_EMIT && it < 0, r = mostly(R, pc, a);
  int ty = (r == 7) ? TY_FLT : TY_INT;
  State old = R->cur[a];
  Ref rj;
  if (inslot) {
    R->cur[a] = 0;
    if ((it = slotitem(R, stidx("t2_num_%d", r), a)) < 0) return 0;
    R->items[it].x0 = newexit(R, EX_GUARD, pc + 1, pc, a, 0);
  }
  R->cur[a] = (State)(TY_INT + TY_FLT - ty);
  if (!branch(R, pc + 1, 0, &rj)) return 0;
  R->cur[a] = old; R->creg[a] = (signed char)d;
  if (R->mode == M_EMIT) R->items[it].target = rj;
  if (!def(R, a, ty, &d)) return 0;
  if (R->mode == M_EMIT) {
    if ((R->cur[a] & ST_REG) ? !movereg(R, ty, d, r)
                             : !inslot && !stdef(R, a, ty, r)) return 0;
    if ((R->cur[a] & ST_REG) && inslot) R->cur[a] = (State)(ty | ST_REG);
  }
  return fall(R, pc + 1);
}

/* does the load at 'pc' into slot 'a' give integers and floats, as numbers? */
static int isway (TR *R, int pc, int a) {
  return R->into < 0 && (AOUT(R, pc)[a] & W_NUM) && inr(R, pc + 1) &&
         guessdef(R, pc, a) == TY_NUM && addmixed(R, a) >= 0;
}

/* a table that has no register but is known to be one: through the scratch
   register, unless the key ('o') has it */
static int tabscr (TR *R, int s, const Opnd *o) {
  int c = R->cur[srcof(R, s)];
  if (R->mode != M_EMIT || (c & ST_REG) || TYPE(c) != TY_TAB ||
      o->mem) return -1;
  return ldslot(R, TY_TAB, ISCR, s) ? ISCR : -1;
}

static int wayof (TR *R, int pc, int c);
/*
** Does the instruction after the load at 'pc' test its value, which nobody else
** uses?  Then the load does it, and stores nothing: v: is it true?  n: is it not
** nil?  s: is it this short string?  't': the table's register, or -1
*/
static int looks (TR *R, int pc, int t) {
  Instruction i = R->code[pc + 1];
  int k, a = GETARG_A(R->code[pc]), m = R->nodes[R->n].succ[0];
  int isk = GET_OPCODE(i) == OP_EQK;
  const TValue *kb = isk ? &KT(R, pc)[GETARG_B(i)] : NULL;
  if (R->mode == M_EMIT ? m < 0 || R->nodes[m].pc == pc + 1
                        : t < 0 && TYPE(R->cur[srcof(R, GETARG_B(R->code[pc]))]) != TY_TAB)
    return 0;  /* (else it is known now where the ways go) */
  if (!inr(R, pc + 1) || GETARG_A(i) != a || R->pred[pc + 1] || R->retto[pc] >= 0 ||
      !(isk ? ttisnil(kb) || ttisshrstring(kb) : GET_OPCODE(i) == OP_TEST)) return 0;
  for (k = 0; k < 2; k++) {
    int to = wayof(R, pc + 1, k);
    if (!inr(R, to) || (BIT(LV(R, to), a) && !luaJ_mutated("t2.look.use"))) return 0;
  }
  return !isk ? 'v' : ttisnil(kb) ? 'n' : 's';
}

/* ... its item 'it' and the two ways */
static int looked (TR *R, int pc, int how, int it) {
  int yes = wayof(R, pc + 1, how != 'n'), no = wayof(R, pc + 1, how == 'n');
  Ref r;
  if (it < 0 || !defmem(R, GETARG_A(R->code[pc])) ||
      !branch(R, no, no <= pc, &r)) return 0;
  if (R->mode == M_EMIT) {
    R->items[it].target = r;
    R->items[it].cont = ref(K_ITEM, it + 1);
    if (how == 's') {
      R->items[it].baked = 2;  /* ('pc1' is not the one of tier 1) */
      R->items[it].pc1 = ADDR(tsvalue(&KT(R, pc)[GETARG_B(R->code[pc + 1])]));
    }
  }
  return yes <= pc ? jumpback(R, yes) : fall(R, yes);
}

/* the item at 'pc', of any type, by the stencils named 'pre' and 'ks' */
static int anyload (TR *R, int pc, int t, int pre, const char *ks, const Opnd *c, Ref w) {
  int how = looks(R, pc, t), a = GETARG_A(R->code[pc]), it = 0;
  if (how == 's') how = 0;
  if (!killcopies(R, a)) return 0;
  if (R->mode == M_EMIT) {
    it = t1item(R, how ? stidx("tm_%clook%c%s", pre, how, ks) :
                stidx("tm_%cgetm%s", pre, ks), pc, w);
    if (it < 0) return 0;
    if (c != NULL) setkey(R, it, c, -1);
  }
  return how ? looked(R, pc, how, it) : defmem(R, a) && fall(R, pc + 1);
}

static int lowget (TR *R, int pc) {
  Instruction i = R->code[pc];
  int a = GETARG_A(i), b = GETARG_B(i), isk = GET_OPCODE(i) == OP_GETI;
  int ty, t = -1, el = -1, fk, num;  /* (fk: a float key) */
  int hs = findfb(R, pc, a, 5) != NULL;
  Opnd c;
  char ks[24];
  if (R->cend && pc == R->cget && (R->cur[CARRY(R) + 1] & ST_REG)) {
    int k = CARRY(R) + 1, key = R->cur[GETARG_C(i)];
    if ((key & ST_SUM) && SRC(key) == GETARG_A(R->code[R->cend]) + 2 &&
        (int)OFF(key) == GETARG_sC(R->code[pc - 2]) + 127) {
      countuse(R, k);
      ty = TYPE(R->cur[k]); t = R->creg[k];
      return def(R, a, ty, &el) && (R->mode != M_EMIT || (movereg(R, ty, el, t) &&
             stdef(R, a, ty, el))) && fall(R, pc + 1);
    }
  }
  ty = desttype(R, pc, a);
  fk = !isk && peekn(R, pc, GETARG_C(i)) == TY_FLT;
  if (ty == 0) hs = 0;
  if (!hs && !isk && !fk && ty == TY_FLT &&
      (el = items(R, pc, b, GETARG_C(i), 1)) < -1) return 0;
  if (ty == TY_TAB && R->loop[pc] >= 0 && loadsup(R, R->loop[pc], srcof(R, b)) > 1)
    (void)keepup(R, pc, R->loop[pc], b);  /* (its items are also looked up once) */
  if (hs ? !flush1(R, b) : el < 0 && !tabopnd(R, b, a, &t)) return 0;
  if (isk) opimm(&c, GETARG_C(i));
  else if (!keyopnd(R, &c, GETARG_C(i), a)) return 0;
  if (fk && !toint(R, pc, &c)) return 0;
  num = el < 0 && !hs && !(R->cend && pc == R->cget) &&  /* ('spill' may end 'carry') */
        numload(R, pc, a);
  if (el >= 0) t = arrreg(R, el);
  else if (t < 0 && !fk && !hs) t = tabscr(R, b, &c);
  if (R->mode == M_EMIT && !keyname(R, ks, &c, t)) return 0;
  if (num) return lownum(R, pc, a, "ap"[t >= 0], ks, &c);
  if (el < 0 && !hs && isway(R, pc, a)) {
    int it = -1;
    newfact(R, srcof(R, b), itemkey(R, &c));  /* (has a value) */
    if (!killcopies(R, a) || (R->mode == M_EMIT &&
        (it = t1item(R, stidx("tm_%cgetq_%d%s", "ap"[t >= 0], mostly(R, pc, a), ks), pc,
                     newslow(R, pc, 1))) < 0)) return 0;
    if (it >= 0) setkey(R, it, &c, -1);
    return lowway(R, pc, a, it);
  }
  if (ty != 0)
    return typedload(R, pc, a, ty, el < 0 ? (t < 0 ? "ah"[hs] : 'p') : t < 0 ? 'r' : 'x',
                     ks, &c, el);
  return anyload(R, pc, t, "ap"[t >= 0], ks, &c, newslow(R, pc, 0));
}

/* is the address of an array in a register?  ('luaJ_append' moves them) */
static int keepsarr (TR *R) {
  int k, n = 0;
  for (k = 0; k < R->narr && k < NARR; k++) n |= R->cur[ARRS(R) + k] & ST_REG;
  return n && !luaJ_mutated("t2.grow.arr");
}

static int lowset (TR *R, int pc) {
  Instruction i = R->code[pc];
  int a = GETARG_A(i), isk = GET_OPCODE(i) == OP_SETI, c = GETARG_C(i);
  int vk = GETARG_k(i), it, t = -1, isreg, isval, el = -1, fk, item, known;
  int vty = vk ? tagtype(&KT(R, pc)[c]) : TYPE(R->cur[srcof(R, c)]);
  Ref w;
  int knum = vk && !iscollectable(&KT(R, pc)[c]);
  int hs = findfb(R, pc, a, 5) != NULL;
  Opnd b, v;
  char ks[24];
  fk = !isk && peekn(R, pc, GETARG_B(i)) == TY_FLT;
  if ((vk ? ttisnil(&KT(R, pc)[c]) : vty == TY_UNK) && !luaJ_mutated("t2.item.nil"))
    forget(R, R->itemf);
  if (vty != TY_FLT) {
    if (!luaJ_mutated("t2.fact.store")) noitems(R, -1);
  }
  else if (!hs && !isk && !fk && !vk && inreg(R, c) &&
           (el = items(R, pc, a, GETARG_B(i), 0)) < -1) return 0;
  hs = hs && !vk && inreg(R, c) && TYPE(R->cur[srcof(R, c)]) != TY_TAB;
  if (hs ? !flush1(R, a) : el < 0 && !tabopnd(R, a, -1, &t)) return 0;
  if (isk) opimm(&b, GETARG_B(i));
  else if (!keyopnd(R, &b, GETARG_B(i), -1)) return 0;
  isreg = !vk && inreg(R, c) && TYPE(R->cur[srcof(R, c)]) != TY_TAB;
  if (!vk && !isreg && !flush1(R, c)) return 0;
  isval = isreg || (!vk && vty == TY_FLT);  /* (from its slot: through register 7) */
  if (el >= 0) t = arrreg(R, el);
  else if (t < 0 && !hs && !fk)
    t = tabscr(R, a, &b);
  if (t >= 0 && vk && !knum && R->mode == M_EMIT) {  /* (an object) */
    if (!flush1(R, a)) return 0;
    t = -1;
  }
  v.ty = TY_UNK; v.reg = 0;
  if (isreg && !regopnd(R, &v, c)) return 0;
  if (isval && !isreg) { v.ty = TY_FLT; v.reg = 7; }
  if (fk && !toint(R, pc, &b)) return 0;
  if (R->nkept && el < 0) {
    if (t < 0 || (vk && !knum) || findfb(R, pc, a, 7)) {
      if (!luaJ_mutated("t2.keep.store") && !nokept(R)) return 0;
      R->into = -1;
    }
    else if (R->mode == M_EMIT && keptitem(R)) {
      if (!keyname(R, ks, &b, t)) return 0;
      it = newitem(R, stidx("tm_natm%s", ks));
      if (!guarditem(R, it, pc, a, 7)) return 0;
      setkey(R, it, &b, -1);
    }
  }
  item = (el < 0 && (!hs || luaJ_mutated("t2.hash.set"))) ? itemkey(R, &b)
                                                          : MAXFACTS;
  known = isval && t >= 0 && hasfact(R, srcof(R, a), item);
  if (isval)  /* (a constant may go to the hash part) */
    newfact(R, srcof(R, a), item);
  if (R->mode == M_EMIT) {
    int pre = el < 0 ? (known ? 'k' : t < 0 ? "ah"[hs] : 'p') : t < 0 ? 'r' : 'x';
    if (!keyname(R, ks, &b, t)) return 0;
    R->alone = 1;
    w = (el >= 0 || known) ? ref(K_NEXT, 0) : (isval && !hs) ?
        newguard(R, pc, 5) : leaveset(R, pc);
    R->alone = 0;
    if (isreg && v.ty == TY_FLT && (pre == 'a' || pre == 'h')) {
      if (!movereg(R, TY_FLT, 7, v.reg)) return 0;
      v.reg = 7;
    }
    if (isval && !isreg && !ldslot(R, TY_FLT, 7, c)) return 0;
    it = isval ? stidx("tm_%cset%c_%d%s", pre, TYC(v.ty), v.reg, ks)
               : stidx("tm_%cset%c%s", pre, !vk ? 'm' : knum && t >= 0 &&
                       !ttisnumber(&KT(R, pc)[c]) ? 'b' : 'k', ks);
    if ((it = t1item(R, it, pc, w)) < 0) return 0;
    setkey(R, it, &b, el);
    if (w.kind == K_EXIT && w.v >= 0)
      R->exits[w.v].back = keepsarr(R) ? -1 : R->nitems;
    if (vk && knum && t >= 0) {
      R->items[it].baked = 1; R->items[it].bn[0].off = rawtt(&KT(R, pc)[c]);
      memcpy(&R->items[it].pc0, &KT(R, pc)[c].value_, sizeof(uint64_t));
    }
    else if (vk) R->items[it].pc0 = (uint64_t)(uintptr_t)&KT(R, pc)[c];
  }
  if (R->cend && pc == R->cset && isreg &&
      !setcarry(R, 0, v.ty, R->creg[srcof(R, c)])) return 0;
  if (isreg && !keepst(R, v.ty, v.reg)) return 0;
  return fall(R, pc + 1);
}

/*
** Methods.  'obj:name(...)' whose call is inlined: what SELF finds is compared
** with the closure expected, and that is a fact about the object from then
** on: the next SELF of this name does not look it up.  Only closures that are
** the same at both places are the same for sure (not their Protos: they may
** have other upvalues), and it lives, being where it was found: nothing wrote
** a table or ran a collection since (see 'Facts').
*/

/* the closure expected in R[A] of the SELF at 'pc' if its call, or the next
   one, comes without a bridge between them; or NULL */
static const LClosure *methodof (TR *R, int pc, int *m) {
  Instruction i = R->code[pc];
  int a = GETARG_A(i), ty, end = pc, mm = R->inl[pc];
  const TValue *v;
  if (mm && (!R->ctx[mm].pure || (end = R->ctx[mm].ret) < 0)) return NULL;
  if (!(AOUT(R, end)[a] & W_FUN) || findfb(R, pc, a, 0) != NULL ||
      findfb(R, pc, a, 6) != NULL ||
      (v = specdef(R, pc, 0, &ty)) == NULL || !ttisLclosure(v)) return NULL;
  *m = layoutcl(R, mm ? R->ctx[mm].mmnode : 0,
                gcvalue(&KT(R, pc)[GETARG_C(i)]), NULL, LY_METHOD, clLvalue(v));
  return (*m < MAXFACTS) ? lookedup(R, *m, pc), clLvalue(v) : NULL;
}

/* after the SELF at 'pc': the method is in slot A, the object in the next */
static int foundmethod (TR *R, int pc) {
  int a = GETARG_A(R->code[pc]), m, f, k = a;
  const LClosure *cl = methodof(R, pc, &m);
  Item *t;
  if (cl == NULL) return 1;
  f = layoutof(R, 0, cl->p, 0);
  if ((R->mode == M_EMIT && (k = memof(R, a)) < 0) ||
      !(t = chk(R, JIT_ST_tr_chkcl, k, newexit(R, EX_GUARD, pc + 1, pc, a, 0))))
    return 0;
  t->pc0 = ADDR(cl->p); t->pc1 = ADDR(cl);
  if (R->inl[pc]) {
    newfact(R, srcof(R, a), f);
    newfact(R, srcof(R, a + 1), m);
  }
  else {
    R->selff = FACT(f);
    newfact(R, srcof(R, GETARG_B(R->code[pc])), m);
  }
  return 1;
}

/* the function of context 'c' in slot 's' (in memory: in 'a') has its upvalues
   where 'upslots' saw them */
static int chkups (TR *R, int pc, const Ctx *c, int s, int a) {
  int i, j, k;
  Item *t;
  if (c->nups == 0 || luaJ_mutated("t2.call.ups") ||
      hasfact(R, s, i = layoutof(R, 0, UPSKEY(c), LY_UPS)))
    return 1;
  if ((k = memof(R, a)) < 0) return 0;
  for (j = 0; j < c->nups; j++) {
    if (!(t = chk(R, JIT_ST_tr_chkup, k, c->mm ? leavenode(R, pc) :
                  newexit(R, EX_GUARD, pc, pc, a, 0)))) return 0;
    t->a = (uint32_t)c->ups[j].b;
    t->rb = SLOTS(c->ups[j].slot);
  }
  newfact(R, s, i);
  return 1;
}

/* the metatable of the object in slot 's' (of a virtual one: -1) has the function
   of context 'c', now in slot 'f': 'n' slots from there on get new values */
static int foundmm (TR *R, int pc, const Ctx *c, int s, int f, int n) {
  if (s >= 0 && s < R->nr && R->cur[s] == 0) R->cur[s] = TY_TAB;
  R->cur[f] = 0;
  newvalues(R, f, f + n);
  return chkups(R, pc, c, f, f);
}

/* slot 's' gets the closure 'cl' */
static int setclosure (TR *R, int s, const LClosure *cl) {
  if (!deffn(R, s, ADDR(cl), JIT_ST_tr_setcl)) return 0;
  newfact(R, s, layoutof(R, 0, cl->p, 0));
  newfact(R, s, layoutof(R, 0, cl, LY_IS));
  return 1;
}

/* the function in slot 's' (in memory) is the closure 'cl' */
static int isclosure (TR *R, int s, const LClosure *cl, Ref w) {
  Item *t;
  if (!luaJ_mutated("t2.get.fn")) {
    if (!(t = chk(R, JIT_ST_tr_chkcl, s, w))) return 0;
    t->pc0 = ADDR(cl->p); t->pc1 = ADDR(cl);
  }
  newfact(R, s, layoutof(R, 0, cl->p, 0));
  newfact(R, s, layoutof(R, 0, cl, LY_IS));
  return 1;
}

/* the closure that the access at 'pc', of a constant key that is not in the object, is
   expected to call ('c'), or NULL; that as a fact about the object in '*is' */
#define MMKT(R,pc)	(&KT(R, pc)[ISMMSET((R)->code[pc]) ?  \
			 GETARG_B((R)->code[pc]) : GETARG_C((R)->code[pc])])
static const LClosure *mmclosure (TR *R, int pc, const Ctx *c, int *is) {
  Instruction i = R->code[pc];
  int ty, set = ISMMSET(i);
  const TValue *v = specval(R, pc, MMOBJ(i), 0, &ty);
  if (v == NULL || !ttistable(v) || hvalue(v)->metatable == NULL ||
      findfb(R, pc, c->off - 1, 0) != NULL ||
      mmnodeof(hvalue(v)->metatable,
               G(R->L)->tmname[set ? TM_NEWINDEX : TM_INDEX], &v) == 0 ||
      !ttisLclosure(v) || clLvalue(v)->p != c->p) return NULL;
  *is = layoutcl(R, (uint32_t)set, gcvalue(MMKT(R, pc)), NULL, LY_MM, clLvalue(v));
  return (*is < MAXFACTS) ? clLvalue(v) : NULL;
}

/*
** Tables of functions in upvalues, as getters are kept: 'local g = getters[k]',
** where 'k' is known to be a constant.  What it gives is compared with the closure
** expected, and from then on is a fact about the running, inlined closure.
*/

/* the fact of kind 'ty' about slot 's', or MAXFACTS */
static int factof (TR *R, int s, int ty) {
  Facts f;
  for (f = R->facts[srcof(R, s)]; f; f &= f - 1)
    if (R->layout[__builtin_ctzll(f)].ty == ty) return __builtin_ctzll(f);
  return MAXFACTS;
}

/* that fact for the GETTABLE at 'pc' of what upvalue 'b' of the closure 'cl' has,
   or MAXFACTS; the closure in '*g' */
static int getfact (TR *R, int pc, uint32_t b, const void *cl, const LClosure **g) {
  int a = GETARG_A(R->code[pc]), k = factof(R, GETARG_C(R->code[pc]), LY_IS), ty;
  const TValue *v;
  if (k == MAXFACTS || findfb(R, pc, a, 0) != NULL ||
      (v = specdef(R, pc, 0, &ty)) == NULL || !ttisLclosure(v)) return MAXFACTS;
  *g = clLvalue(v);
  return layoutcl(R, b, R->layout[k].key, cl, LY_GET, *g);
}

/*
** '__index' functions.  A SELF or GETFIELD of a key that is not in the object,
** whose metatable has a Lua function as '__index', continues in the code of
** this function, as a call does: the object, the key and the function are
** checked, not what the function does.  Its frame is where 'luaT_callTMres'
** puts it, after that of its caller; when the region leaves inside of it, it
** gets a frame as 'luaJ_mmframe' makes them.
*/
static int lowmm (TR *R, int pc) {
  Instruction i = R->code[pc];
  Ctx *c = &R->ctx[R->inl[pc]];
  int a = GETARG_A(i), b = MMOBJ(i), f = c->off - 1, m, k = 0, set = ISMMSET(i);
  int reg = MMREGK(i), is = MAXFACTS;  /* is the key in a slot? */
  const LClosure *cl = reg ? NULL : mmclosure(R, pc, c, &is);
  Item *t;
  if (!R->cur[ROOM(R)] && !room(R, luaJ_mutated("t2.call.valid"))) return 0;
  /* first (the object may be in one of them: a dead frame was there) */
  if (!luaJ_mutated("t2.mm.frame") && !killslots(R, f, f + 3 + set)) return 0;
  if (cl != NULL && hasfact(R, srcof(R, b), is)) {
    if (!setclosure(R, f, cl) || !setconst(R, f + 2, MMKT(R, pc)) ||
        !chkups(R, pc, c, f, f)) return 0;
    goto found;
  }
  if ((m = memof(R, b)) < 0 || (reg && (k = memof(R, MMKEY(i))) < 0) ||
      !(t = chk(R, reg ? JIT_ST_tr_mmindexk : JIT_ST_tr_mmindex, f,
                leavenode(R, pc)))) return 0;
  t->rb = SLOTS(m);
  t->a = set ? TM_NEWINDEX : TM_INDEX;
  bake(t, c->mmnode, c->p);
  t->pc1 = reg ? SLOTS(k) : ADDR(KEYOF(R, pc));
  R->cur[f + 2] = 0;
  if (!foundmm(R, pc, c, srcof(R, b), f, 3 + set)) return 0;
  if (cl != NULL) {
    if (!isclosure(R, f, cl, newexit(R, EX_GUARD, pc, pc, f, 0))) return 0;
    newfact(R, srcof(R, b), is);
  }
 found:
  if (cl != NULL)
    newfact(R, f + 2, layoutof(R, 0, gcvalue(MMKT(R, pc)), LY_IS));
  if (set && GETARG_k(i) && !setconst(R, f + 3, &KT(R, pc)[GETARG_C(i)])) return 0;
  if (!copyslot(R, f + 1, b) || (reg && !copyslot(R, f + 2, MMKEY(i))) ||
      (set && !GETARG_k(i) && !copyslot(R, f + 3, GETARG_C(i))) ||
      (GET_OPCODE(i) == OP_SELF && !copyslot(R, a + 1, b))) return 0;
  return fall(R, c->start);
}

/* the check of node 'nc' of the metatable of the object in slot 'm' (its
   metatable, if 'virt'): it has the function of 'p' for 'ev'.  That goes to 'f' */
static int chkoper (TR *R, int pc, int f, int m, int virt, uint32_t nc,
                    const Proto *p, TMS ev) {
  Item *t = chk(R, virt ? JIT_ST_tr_operv : JIT_ST_tr_oper, f, leavenode(R, pc));
  if (t == NULL) return 0;
  t->rb = SLOTS(m);
  bake(t, nc, p);
  t->pc1 = ADDR(G(R->L)->tmname[ev]);
  return 1;
}

/* a new place for 'luaJ_changes' */
static uint64_t seenat (TR *R) {
  if (R->nseen < MAXSEEN - 1) R->nseen++;
  else R->v->seen[R->nseen] = NEVERSEEN;
  return ADDR(&R->v->seen[R->nseen]);
}

/* The function of the metatable 'mt' by the name 'key', in two parts as in 'classchk':
   slot 'o' has 'mt' itself, or a table with this metatable ('of'); and 'mt' leads to the closure 'cl', in its own node 'n1', or in 'n2'
   of its '__index' if that is not 0 */
static int mtleads (TR *R, int pc, int o, int of, const Table *mt,
                    const void *key, const LClosure *cl, uint32_t n1, uint32_t n2) {
  uint64_t k[4] = {ADDR(cl->p), ADDR(G(R->L)->tmname[TM_INDEX]), ADDR(mt), 0};
  int m, s = srcof(R, o), is = layoutof(R, 0, mt, of ? LY_OF : LY_IS);
  int to = layoutcl(R, n2 == 0, key, mt, LY_CLASS, cl);
  Ref x;
  Item *t;
  if (hasfact(R, s, is) && hasfact(R, ROOM(R), to)) return 1;
  if ((m = memof(R, o)) < 0) return 0;
  x = newguard(R, pc, 11);
  if (!hasfact(R, s, is)) {
    if (!(t = chk(R, of ? JIT_ST_tr_hasmt : JIT_ST_tr_ismt, m, x))) return 0;
    t->pc1 = ADDR(mt);
    if (of && R->cur[s] == 0) R->cur[s] = TY_TAB;
    newfact(R, s, is);
  }
  if (hasfact(R, ROOM(R), to)) return 1;
  if (!(t = chk(R, n2 ? JIT_ST_tr_mtleads1 : JIT_ST_tr_mtleads0, m, x))) return 0;
  bakenode(t, 1, n1); bakenode(t, 2, n2);
  t->pc0 = ADDR(key); t->pc1 = ADDR(cl);
  newfact(R, ROOM(R), to);
  k[3] = seenat(R);
  return (t->kc = poolk(R, k, 4)) >= 0;
}

/*
** Operators: arithmetic on a table whose metatable has a Lua function for it, or
** its comparison (the
** first operand that has one decides) goes on in its code in the same way.
*/
static TMS operev (Instruction i, Instruction mm) {
  switch (GET_OPCODE(i)) {
    case OP_EQ: return TM_EQ;
    case OP_LT: return TM_LT;
    case OP_LE: return TM_LE;
    case OP_UNM: return TM_UNM;
    case OP_LEN: return TM_LEN;
    case OP_CONCAT: return TM_CONCAT;
    default: return (TMS)GETARG_C(mm);
  }
}
static int lowoper (TR *R, int pc) {
  Instruction i = R->code[pc], mm = R->code[pc + 1];
  Ctx *c = &R->ctx[R->inl[pc]];
  OpCode op = GET_OPCODE(i);
  int b = OPER1(i), f = c->off - 1, m, virt;
  int s2 = (!c->skip || (regargs(i) & 4)) ? OPER2(i) : -1;
  int obj = c->second ? s2 : b, n = f + 1, s, o, ty;
  const Table *mt;
  const TValue *v;
  int flip = c->skip && GET_OPCODE(mm) != OP_MMBIN && GETARG_k(mm);
  TMS ev = operev(i, mm);
  if (op == OP_EQ) {
    Ref same;
    Item *t;
    if (!flush1(R, srcof(R, b)) || !flush1(R, srcof(R, s2)) ||
        (m = memof(R, b)) < 0 || (n = memof(R, s2)) < 0 ||
        !branch(R, cmpto(R, pc, 1), 0, &same)) return 0;
    if (!(t = chk(R, JIT_ST_tr_same, m, leavenode(R, pc)))) return 0;
    t->rb = SLOTS(n);
    t->target = same;
    n = f + 1;
  }
  if (ISVT(R->cur[srcof(R, obj)]) && !(R->cur[srcof(R, obj)] & VT_META) &&
      !flush1(R, srcof(R, obj))) return 0;
  if (!R->cur[ROOM(R)] && !room(R, 0)) return 0;
  if (!killslots(R, f, f + 3)) return 0;
  s = srcof(R, obj);
  virt = ISVT(R->cur[s]) != 0;
  o = virt ? VMETA(&R->vo[SRC(R->cur[s])]) : obj;
  if (c->second || flip) {  /* the first one is a number, without metatable */
    int t1 = flip ? TY_INT : TYPE(R->cur[srcof(R, b)]);
    int t = b;
    if ((t1 == TY_UNK || t1 == TY_TAB) && (t = memof(R, b)) < 0) return 0;
    if (!chk(R, t1 == TY_INT || t1 == TY_FLT ? JIT_ST_tr_nummt : JIT_ST_tr_isnum, t,
             leavenode(R, pc))) return 0;
  }
  mt = virt ? vclass(R, SRC(R->cur[s])) : (v = specval(R, pc, obj, 0, &ty)) == NULL ||
       !ttistable(v) ? NULL : hvalue(v)->metatable;
  if (mt != NULL && onemt(R, pc, GETARG_A(i)) &&
      mmnodeof(mt, G(R->L)->tmname[ev], &v) == c->mmnode && ttisLclosure(v) &&
      clLvalue(v)->p == c->p) {
    if (!mtleads(R, pc, o, !virt, mt, G(R->L)->tmname[ev], clLvalue(v), c->mmnode, 0))
      return 0;
    newvalues(R, f, f + 3);
    if (!setclosure(R, f, clLvalue(v)) || !chkups(R, pc, c, f, f)) return 0;
  }
  else if ((m = memof(R, o)) < 0 || !chkoper(R, pc, f, m, virt, c->mmnode, c->p, ev) ||
           !foundmm(R, pc, c, virt ? -1 : s, f, 3)) return 0;
  if (!copyslot(R, n + flip, b)) return 0;  /* (its arguments) */
  n += !flip;
  if (s2 >= 0) { if (!copyslot(R, n, s2)) return 0; }
  else {
    Opnd x;
    if (GET_OPCODE(mm) == OP_MMBINI) opimm(&x, GETARG_sB(mm));
    else opk(&x, &KT(R, pc)[GETARG_B(mm)]);
    if (!setnum(R, n, &x)) return 0;
  }
  return fall(R, c->start);
}

static int setnil (TR *R, int a) {
  newvalues(R, a, a + 1);
  return defmem(R, a) && put(R, JIT_ST_tr_nil, a) != NULL;
}

/* after a call of a builtin that was open ('closeopen') */
static int settop (TR *R, int pc, int top) {
  return !R->open[pc] || luaJ_mutated("t2.open.top") || put(R, JIT_ST_tr_settop, top);
}

/* the return of an inlined function: the results are above their places, so
   each is taken before it may be overwritten */
static int copies (TR *R, int a, int b, int have, int n) {
  int k;
  for (k = 0; k < n; k++) {
    if (k < have) {
      if (!copyslot(R, a + k, b + k)) return 0;
    }
    else if (!setnil(R, a + k)) return 0;
  }
  return 1;
}

static int lowvarg (TR *R, int pc) {
  int to, n, from = vargs(R, pc, &to, &n), have = hasvargs(R, pc);
  if (!copies(R, to, from, have, n)) return 0;
  if (GET_OPCODE(R->code[pc]) == OP_VARARGPREP && !luaJ_mutated("t2.varg.erase") &&
      !copies(R, from + 1, 0, 0, have - 1)) return 0;  /* (no object lives by them) */
  return settop(R, pc, to + n) && fall(R, pc + 1);
}

static int lowret (TR *R, int pc) {
  Instruction i = R->code[pc];
  int a = GETARG_A(i), b = getarg(i, POS_B, SIZE_B), q = CT(R, pc)->callpc;
  int have = GET_OPCODE(i) == OP_MOVE ? GETARG_C(i) : 0;
  int n = GET_OPCODE(i) == OP_JMP ? 0 : wanted(R, pc);
  if (ISBOOL(GET_OPCODE(i))) return memop(R, pc);  /* (see 'knowntest') */
  if (!settop(R, q, a + 1) || !copies(R, a, b, have, n) || (n > 0 && !tohome(R, a))) return 0;
  if (CT(R, pc)->mm && GET_OPCODE(R->code[q]) == OP_SELF &&
      !foundmethod(R, q)) return 0;
  return fall(R, R->retto[pc]);
}

/* the metatable of the object seen in slot 'b' before the SELF at 'pc', without
   the key itself; or NULL */
static const Table *classof (TR *R, int pc, int b) {
  int ty;
  const TValue *o;
  if (findfb(R, pc, GETARG_A(R->code[pc]), 4) != NULL ||
      (o = specval(R, pc, b, 0, &ty)) == NULL || !ttistable(o) ||
      hvalue(o)->metatable == NULL || !isempty(luaH_Hgetshortstr(hvalue(o),
        tsvalue(&KT(R, pc)[GETARG_C(R->code[pc])])))) return NULL;
  return hvalue(o)->metatable;
}

/* The check of a method in two parts: slot 'm' (or an upvalue) has an object
   without the key of the SELF at 'pc', whose metatable is 'mt'; and, if not
   'known', this metatable leads to the closure 'cl' */
static int chkclass (TR *R, int pc, int m, const LClosure *cl, const Table *mt,
                     int known, Ref x) {
  const void *key = KEYOF(R, pc);
  const TValue *v = NULL;
  uint32_t n[3] = {0, 0, 0};
  uint64_t k[4] = {ADDR(cl->p), ADDR(G(R->L)->tmname[TM_INDEX]), ADDR(mt), 0};
  int d = 0, up = m >= R->nr;  /* d: tables up to the method, 1 or 2, where the
                                  names are now */
  Item *t = chk(R, up ? JIT_ST_tr_objof_u : JIT_ST_tr_objof, m, x);
  if (t == NULL) return 0;
  t->pc0 = ADDR(key); t->pc1 = ADDR(mt);
  if (known) return 1;
  while (v == NULL && d < 2 && mt != NULL && !up &&
         (v = nodeof(mt, G(R->L)->tmname[TM_INDEX], &n[d])) && ttistable(v)) {
    d++; mt = hvalue(v)->metatable; v = nodeof(hvalue(v), key, &n[2]);
  }
  if (v == NULL || !ttisLclosure(v)) d = 0;
  k[3] = seenat(R);
  if (!(t = chk(R, up ? JIT_ST_tr_leadsto_u : d == 1 ? JIT_ST_tr_leadsto1 :
                d == 2 ? JIT_ST_tr_leadsto2 : JIT_ST_tr_leadsto, m, x))) return 0;
  if (d > 0) { bakenode(t, 1, n[0]); bakenode(t, 0, n[1]); bakenode(t, 2, n[2]); }
  t->pc0 = ADDR(key); t->pc1 = ADDR(cl);
  return (t->kc = poolk(R, k, 4)) >= 0;
}

/* that check before a SELF.  What the metatable leads to is a fact of its own,
   for all objects.  Returns -1 for the usual way: objects of several classes */
static int classchk (TR *R, int pc, int b, const LClosure *cl) {
  const Table *mt = classof(R, pc, b);
  int k = mt ? layoutcl(R, 0, KEYOF(R, pc), mt, LY_CLASS, cl) : MAXFACTS, m;
  if (k >= MAXFACTS) return -1;
  if ((m = memof(R, b)) < 0) return 0;
  if (R->mode == M_EMIT &&
      !chkclass(R, pc, m, cl, mt, hasfact(R, ROOM(R), k),
                newguard(R, pc, 4))) return 0;
  if (R->cur[srcof(R, b)] == 0) R->cur[srcof(R, b)] = TY_TAB;
  newfact(R, ROOM(R), k);
  return 1;
}

/* slot 'a' has a string.  'x': if not */
static int chkstr (TR *R, int a, Ref x) {
  int s = srcof(R, a), f = layoutof(R, 0, R->fns, 0), k;
  if (hasfact(R, s, f)) return 1;
  if ((k = memof(R, a)) < 0 || !chk(R, JIT_ST_tr_isstr, k, x)) return 0;
  newfact(R, s, f);
  return 1;
}

/* 'x == "name"': two pointers, once x is known to be a short string */
static int loweqs (TR *R, int pc, const TValue *k) {
  int a = GETARG_A(R->code[pc]), s = srcof(R, a), f = layoutof(R, 0, R, 0);
  int m = memof(R, a), yes = wayof(R, pc, 1), no = wayof(R, pc, 0);
  Item *t;
  Ref r;
  if (m < 0) return 0;
  if (!hasfact(R, s, f)) {
    if (!chk(R, JIT_ST_tr_isshr, m, newguard(R, pc, 10))) return 0;
    newfact(R, s, f);
  }
  if (!branch(R, no, no <= pc, &r) || !(t = put(R, JIT_ST_tr_eqshr, m))) return 0;
  t->pc0 = ADDR(tsvalue(k));
  t->target = r;
  t->cont = ref(K_ITEM, R->nitems);
  return yes <= pc ? jumpback(R, yes) : fall(R, yes);
}

/* slot 'a' gets the function 'fn', in memory only when it has to */
static int deffn (TR *R, int a, uint64_t fn, int st) {
  int k = 0;
  Item *t;
  if (!defmem(R, a) || !(t = put(R, JIT_ST_tr_isknown, a))) return 0;
  t->pc0 = t->pc1 = fn; t->a = (uint32_t)st;
  newvalues(R, a, a + 1);
  while (k < R->nfnk && (R->fnk[k] != fn || R->fnkst[k] != st)) k++;
  if (k == TR_MAXFNK) return putfn(R, a, fn, st);
  R->fnk[k] = fn; R->fnkst[k] = (short)st;
  R->nfnk += (k == R->nfnk);
  R->cur[a] = FNK(k);
  return 1;
}

/* slot 'a' gets the C function 'fn' */
static int setfn (TR *R, int a, lua_CFunction fn) {
  if (!deffn(R, a, ADDR(fn), JIT_ST_tr_setfn)) return 0;
  R->selff = FACT(layoutof(R, 0, (const void *)(uintptr_t)fn, 0));
  return 1;  /* (the fact: 'factsafter', for R[a] may be an operand) */
}

/* the method of a string, a C function: R[B] is a string, and as a fact of
   its own, for all strings, their metatable leads to the function.  Returns -1
   for the usual way */
static int strself (TR *R, int pc) {
  Instruction i = R->code[pc];
  int a = GETARG_A(i), b = GETARG_B(i), ty, k;
  const void *key = KEYOF(R, pc);
  const TValue *v = specval(R, pc, b, 0, &ty);
  Table *mt = G(R->L)->mt[LUA_TSTRING];
  uint32_t n0, n1;
  Item *t;
  Ref x;
  if (v == NULL || !ttisstring(v) || mt == NULL ||
      findfb(R, pc, a, 4) != NULL ||
      (v = nodeof(mt, G(R->L)->tmname[TM_INDEX], &n0)) == NULL ||
      !ttistable(v) || (v = nodeof(hvalue(v), key, &n1)) == NULL ||
      !ttislcf(v)) return -1;
  k = layoutcl(R, 0, key, R->fns, LY_CLASS, (LClosure *)(uintptr_t)fvalue(v));
  x = newguard(R, pc, 4);
  if (!chkstr(R, b, x)) return 0;
  if (!hasfact(R, ROOM(R), k)) {
    if (!(t = chk(R, JIT_ST_tr_strlib, 0, x))) return 0;
    bakenode(t, 1, n0); bakenode(t, 2, n1);
    t->pc0 = ADDR(key); t->pc1 = ADDR(fvalue(v));
    newfact(R, ROOM(R), k);
  }
  return copyslot(R, a + 1, b) && setfn(R, a, fvalue(v)) && fall(R, pc + 1);
}

/* the SELF at 'pc' is known to give the closure 'cl' */
static int setmethod (TR *R, int pc, const LClosure *cl) {
  int a = GETARG_A(R->code[pc]);
  if (!copyslot(R, a + 1, GETARG_B(R->code[pc])) ||
      !deffn(R, a, ADDR(cl), JIT_ST_tr_setcl)) return 0;
  R->selff = FACT(layoutof(R, 0, cl->p, 0)) | FACT(layoutof(R, 0, cl, LY_IS));
  return 1;
}

static int lowself (TR *R, int pc) {
  Instruction i = R->code[pc];
  int a = GETARG_A(i), b = GETARG_B(i), m, k = -1;
  const LClosure *cl = methodof(R, pc, &m);
  if (cl != NULL && R->loop[pc] >= 0 && !hasfact(R, srcof(R, b), m))
    (void)keepup(R, pc, R->loop[pc], b);
  if (cl != NULL && R->inl[pc] == 0 && !hasfact(R, srcof(R, b), m)) {
    if ((k = classchk(R, pc, b, cl)) == 0) return 0;
    if (k > 0) {
      Facts f = R->facts[srcof(R, b)];
      newfact(R, srcof(R, b), m);
      for (; f; f &= f - 1) {  /* what the upvalue has too, for the next turn */
        const Layout *y = &R->layout[__builtin_ctzll(f)];
        if (y->ty == LY_UPVAL) newfact(R, R->nr + (int)y->nc, m);
      }
    }
  }
  if (cl == NULL || !hasfact(R, srcof(R, b), m)) {
    if (R->inl[pc] != 0) return lowmm(R, pc);
    k = strself(R, pc);
    return k < 0 ? memop(R, pc) : k;
  }
  if (!setmethod(R, pc, cl)) return 0;
  if (R->inl[pc] && !luaJ_mutated("t2.method.slot"))  /* (else 'factsafter') */
    R->facts[a] = R->selff;
  return fall(R, pc + 1);
}

/* 'tabopnd' for a field: a table without a register, or what may be one,
   goes through the scratch register */
static int fieldopnd (TR *R, int pc, int a, int dst, int *t) {
  int s, ty, it;
  if (!tabopnd(R, a, dst, t)) return 0;
  s = srcof(R, a); ty = TYPE(R->cur[s]);
  if (*t >= 0 || (s >= R->nr && R->into < 0) || (R->cur[s] & ST_REG) ||
      (ty && ty != TY_TAB)) return 1;
  if (R->mode == M_EMIT &&
      ((it = loaditem(R, s, TY_TAB, ty, ISCR)) < 0 ||
       (!ty && !exititem(R, it, newslow(R, pc, 0))))) return 0;
  R->cur[s] = (State)noreg(R, s, TY_TAB);
  *t = ISCR;
  return 1;
}

/* 't[k]' where 'k' is a short string */
static int lowgetkey (TR *R, int pc) {
  Instruction i = R->code[pc];
  int a = GETARG_A(i), c = GETARG_C(i), ty, t;
  char ks[24];
  if ((AOUT(R, pc)[a] & W_FUN) || TYPE(R->cur[srcof(R, c)])) return memop(R, pc);
  if (!flush1(R, c) || !fieldopnd(R, pc, GETARG_B(i), a, &t)) return 0;
  if (t < 0) return memop(R, pc);
  snprintf(ks, sizeof(ks), "_%d", t);
  if ((ty = desttype(R, pc, a)) != 0) return typedload(R, pc, a, ty, 'd', ks, NULL, -1);
  return anyload(R, pc, t, 'd', ks, NULL, newguard(R, pc, 10));
}

static int lowgetfield (TR *R, int pc) {
  Instruction i = R->code[pc];
  int a = GETARG_A(i), ty, t, it = 0, how, num, way;
  uint32_t nc = R->isk ? R->isnc : fieldsite(R, pc);
  int pre = nc == MANYNODES ? 'f' : 'b';
  Item *it2;
  char ks[24];
  if (nc == 0 || (pre == 'f' && findfb(R, pc, a, 0) != NULL)) pre = 'o';
  if (!fieldopnd(R, pc, fieldtab(R, i), a, &t)) return 0;
  if (t < 0) return memop(R, pc);
  ty = (pre == 'o' || (R->isk && findfb(R, pc, a, 0) != NULL)) ? 0 : desttype(R, pc, a);
  snprintf(ks, sizeof(ks), "_%d", t);
  num = numload(R, pc, a);
  way = !R->isk && !num && isway(R, pc, a);
  if (!num && !way && ty != 0) return typedload(R, pc, a, ty, pre, ks, NULL, -1);
  if (pre == 'b') {
    int s = srcof(R, fieldtab(R, i));
    if (!lidchk(R, pc, s, t, nc, KEYOF(R, pc))) return 0;
    pre = nodeknown(R, s, nc, KEYOF(R, pc));
    newfact(R, s, layoutof(R, nc, KEYOF(R, pc), LY_KEY));
    if (num) return lownum(R, pc, a, pre, ks, NULL);
    if (way) {
      if (!killcopies(R, a)) return 0;
      it = -1;
      if (R->mode == M_EMIT) {
        it = t1item(R, stidx("tm_%cgetq_%d%s", pre, mostly(R, pc, a), ks), pc, newslow(R, pc, 1));
        if (it < 0) return 0;
        bake(&R->items[it], nc, KEYOF(R, pc));
      }
      return lowway(R, pc, a, it);
    }
  }
  if (!killcopies(R, a)) return 0;
  how = !way && strchr("bsq", pre) != NULL && GET_OPCODE(i) == OP_GETFIELD ?
        looks(R, pc, t) : 0;
  if (R->mode == M_EMIT) {
    it = t1item(R, how ? stidx("tm_%clook%c_%d", pre, how, t) :
                stidx("tm_%cgetm_%d", pre, t), pc,
                pre == 'o' ? newslow(R, pc, 0) :
                pre == 'f' ? newguard(R, pc, 3) : leavenode(R, pc));
    if (it < 0) return 0;
    if (pre != 'o') bake(&R->items[it], nc, KEYOF(R, pc));
  }
  if (way) return lowway(R, pc, a, -1);
  if (how) return looked(R, pc, how, it);
  if (!defmem(R, a)) return 0;
  if (pre == 'o') R->into = -1;  /* (maybe by '__index') */
  if (R->into >= 0) {
    if (!killcopies(R, R->into)) return 0;
    if (!(it2 = put(R, JIT_ST_t2_movemem, R->into))) return 0;
    it2->rb = SLOTS(a);
    R->cur[R->into] = ST_OK;
  }
  return copyinto(R, pc) && fall(R, pc + 1);
}

/* the length of what is a table in a register; else in the slots */
static int lowlen (TR *R, int pc) {
  int t, d, n, m, a = GETARG_A(R->code[pc]), b = GETARG_B(R->code[pc]);
  Ref w;
  if (!tabopnd(R, b, a, &t) ||
      (t < 0 && TYPE(R->cur[srcof(R, b)]) == TY_TAB && !fieldopnd(R, pc, b, a, &t)))
    return 0;
  if (t < 0) return memop(R, pc);
  w = newslow(R, pc, 0); n = floatsused(R);  /* (for the exit) */
  if (R->mode == M_EMIT && !movereg(R, TY_TAB, ISCR, t)) return 0;
  if (GET_OPCODE(R->code[pc + 2]) == OP_FORPREP) {  /* the limit of a loop: its */
    if (!defmem(R, a)) return 0;  /* values need the registers more */
    R->cur[a] = TY_INT; R->isint = 0; d = ISCR;
  }
  else if (!def(R, a, TY_INT, &d)) return 0;
  if (R->mode == M_EMIT) {
    m = floatsused(R);
    if (!exititem(R, newitem(R, stidx("tm_len_5_%d", n > m ? n : m)), w) ||
        !movereg(R, TY_INT, d, ISCR) || !stdef(R, a, TY_INT, d)) return 0;
  }
  return fall(R, pc + 1);
}

/* 't[k]' where 'k' is known to be one string, an argument of the inlined call: a
   field, at the place where the table at hand has it.  -1: not known, or it
   failed: there are other tables, or other types */
static int lowgetis (TR *R, int pc) {
  Instruction i = R->code[pc];
  int a = GETARG_A(i), b = GETARG_B(i), k = factof(R, GETARG_C(i), LY_IS), ok;
  const TValue *v;
  const LClosure *g;
  if (k == MAXFACTS || ((ok = factof(R, b, LY_FROM)) < MAXFACTS &&
       getfact(R, pc, R->layout[ok].nc, R->layout[ok].key, &g) < MAXFACTS) ||
      findfb(R, pc, a, 4) != NULL || findfb(R, pc, a, 3) != NULL ||
      findfb(R, pc, a, 5) != NULL ||  /* (FB_HASH: its type was right) */
      (v = specval(R, pc, b, 0, &ok)) == NULL || !ttistable(v) ||
      nodeof(hvalue(v), R->layout[k].key, &R->isnc) == NULL)  /* (nor a function:
                                            it looks for strings only) */
    return -1;
  R->isk = R->layout[k].key;
  ok = lowgetfield(R, pc);
  R->isk = NULL;
  return ok;
}

/* a constructor's table: the copy of a template (JitTpl) */
static int lownewt (TR *R, int pc) {
  int d, a = GETARG_A(R->code[pc]), n = floatsused(R);  /* (for the exit) */
  Ref w = newslow(R, pc, 0);
  if (!def(R, a, TY_TAB, &d)) return 0;
  if (R->mode == M_EMIT) {
    Item *t;
    int m = floatsused(R);  /* ('def' may move one) */
    if (n < m) n = m;
    if (!(t = item(R, stidx("tm_newt_5_%d", n)))) return 0;
    t->x0 = w; t->pc1 = ADDR(tplof(R, pc));
    if ((d != ISCR && !movereg(R, TY_TAB, d, ISCR)) ||
        !stdef(R, a, TY_TAB, d)) return 0;
  }
  R->selff = FACT(layoutof(R, 0, tplof(R, pc), LY_TPL));
  return fall(R, tgt(R, pc, JIT_HOLE_CONT));
}

/*
** One of its fields.  When the table still is as the template, but for the
** fields before this one, the store needs no check.  It is new to the other
** code: what is known of tables stays.  (After a nil it is as good as none.)
*/
static int lowctor (TR *R, int pc) {
  Instruction i = R->code[pc];
  const JitTpl *tpl = tplof(R, pc);
  const TValue *key = &KT(R, pc)[GETARG_B(i)], *k = &KT(R, pc)[GETARG_C(i)];
  int a = GETARG_A(i), c = GETARG_C(i), s = srcof(R, a), t, ty, reg = -1, it;
  uint32_t nc = nodenc(&tpl->t, luaH_Hgetshortstr((Table *)(uintptr_t)&tpl->t,
                                                  tsvalue(key)));
  if (!hasfact(R, s, layoutof(R, 0, tpl, LY_TPL)) || TYPE(R->cur[s]) != TY_TAB)
    return memop(R, pc);
  if (!tabopnd(R, a, -1, &t)) return 0;
  if (t < 0) {  /* no register: through the scratch one */
    t = ISCR;
    if (R->mode == M_EMIT && !ldslot(R, TY_TAB, t, a)) return 0;
  }
  if (GETARG_k(i)) ty = tagtype(k);
  else {
    if (inreg(R, c)) {
      Opnd v;
      if (!regopnd(R, &v, c)) return 0;
      reg = v.reg;
    }
    else if (!flush1(R, c)) return 0;
    ty = TYPE(R->cur[srcof(R, c)]);
  }
  if (R->mode == M_EMIT) {
    if (GETARG_k(i)) it = stidx("tm_nsetk_%d", t);
    else if (reg < 0) it = stidx("tm_nsetm_%d", t);
    else it = stidx("tm_nset%c_%d_%d", TYC(ty), reg, t);
    it = t1item(R, it, pc, newguard(R, pc, 3));
    if (it < 0) return 0;
    bake(&R->items[it], nc, gcvalue(key));
  }
  if (ty != 0) newfact(R, s, layoutof(R, nc, gcvalue(key), ty));
  return fall(R, pc + 1);
}

static int lowsetfield (TR *R, int pc) {
  Instruction i = R->code[pc];
  int c = GETARG_C(i), h = fieldtab(R, i), t, st;
  Ref w;
  uint32_t nc = fieldsite(R, pc);
  int pre = nc == MANYNODES ? 'f' : 'b', s, kty = LY_KEY;
  const TValue *key = &KT(R, pc)[GETARG_B(i)];
  Opnd v;
  if (tplof(R, pc) != NULL) return lowctor(R, pc);
  if (nc == 0) return memop(R, pc);
  if (!fieldopnd(R, pc, h, -1, &t)) return 0;
  if (t < 0) return memop(R, pc);
  v.reg = -1; v.ty = 0;
  if (GETARG_k(i)) {
    if (nc == MANYNODES) return memop(R, pc);
    kty = tagtype(&KT(R, pc)[c]);
  }
  else if (inreg(R, c) && TYPE(R->cur[srcof(R, c)]) != TY_TAB) {
    if (!regopnd(R, &v, c)) return 0;
  }
  else if (!flush1(R, c)) return 0;
  else if (TYPE(R->cur[srcof(R, c)]) == TY_FLT) v.ty = TY_FLT;
  w = pre == 'f' ? newguard(R, pc, 3) : leavenode(R, pc);
  if (pre == 'b' && findfb(R, pc, GETARG_A(i), 0) != NULL) pre = 'y';
  if (v.ty != 0 && pre == 'b') {
    if (!layoutchk(R, pc, h, t, nc, gcvalue(key), v.ty, w, NULL)) return 0;
  }
  else {
    s = srcof(R, h);
    if (pre == 'b' && !lidchk(R, pc, s, t, nc, gcvalue(key))) return 0;
    if (pre == 'b') pre = nodeknown(R, s, nc, gcvalue(key));
    else if (pre == 'y' && nodeknown(R, s, nc, gcvalue(key)) == 'q') pre = 'w';
    if (!luaJ_mutated("t2.fact.set")) keyset(R, gcvalue(key), 1);
    if (pre != 'f') newfact(R, s, layoutof(R, nc, gcvalue(key), kty ? kty : LY_KEY));
  }
  if (R->mode == M_EMIT) {
    if (v.ty == TY_FLT && v.reg < 0 && !ldslot(R, TY_FLT, v.reg = 7, c)) return 0;
    if (v.reg < 0) st = stidx("tm_%cset%c_%d", pre == 'y' ? 'b' : pre == 'w' ? 'q' : pre,
                              "mk"[GETARG_k(i)], t);
    else st = stidx("tm_%cset%c_%d_%d", pre, TYC(v.ty), v.reg, t);
    if ((st = t1item(R, st, pc, w)) < 0) return 0;
    bake(&R->items[st], nc, gcvalue(key));
  }
  if (v.reg >= 0 && !keepst(R, v.ty, v.reg)) return 0;
  return fall(R, pc + 1);
}

static int lowgetupval (TR *R, int pc) {
  Instruction i = R->code[pc];
  int a = GETARG_A(i), v = R->nr + GETARG_B(i), d, ty, it;
  if (R->into >= 0 && !R->ctxof[pc]) {  /* a table that the loop keeps */
    Ref w = newslow(R, pc, 1);
    return def(R, R->into, TY_TAB, &d) &&
           (R->mode != M_EMIT || (exititem(R, loaditem(R, v, TY_TAB, 0, d), w) &&
                                  stdef(R, R->into, TY_TAB, d))) &&
           copyinto(R, pc) && fall(R, pc + 1);
  }
  if (!(R->cur[v] & (ST_REG | ST_OK))) {
    Ref w;
    if (selfupv(R, v) && findfb(R, pc, a, 0) == NULL) {
      R->cur[v] = ST_OK;
      if (!chk(R, JIT_ST_tr_upself, v, newguard(R, pc, 0))) return 0;
      newfact(R, v, layoutof(R, 0, R->p, 0));
      newfact(R, v, layoutof(R, 0, R->p, LY_SELF));
      return lowmove(R, pc, a, v);
    }
    if ((ty = desttype(R, pc, a)) == 0 &&
        !(AOUT(R, pc)[a] & (W_NUM | W_TAB | W_FUN))) return memop(R, pc);
    d = (ty != 0) ? setreg(R, v, ty, 0) : -1;
    if (d < 0) R->cur[v] = ST_OK;  /* it stays where it is */
    if (R->mode == M_EMIT && (d >= 0 || R->alias)) {
      w = newslow(R, pc, d >= 0);
      it = (d >= 0) ? loaditem(R, v, ty, 0, d) : upvitem(R, JIT_ST_tr_upok, v);
      if (!exititem(R, it, w)) return 0;
    }
  }
  return lowmove(R, pc, a, v);
}

/* the pseudo-slot for upvalue 'b' of the inlined closure that runs at 'pc', in slot
   's' or a copy of that where the call got it from ('src': a number stored to an
   upvalue does not make that another function); or -1 */
static int upslot1 (TR *R, int pc, int s, int b) {
  int k, src = CT(R, pc)->src - 1;
  if (src >= 0 && (src < R->nr || !R->upfn || luaJ_mutated("t2.upv.newfn"))) s = src;
  R->upsrc = s;
  for (k = NARR; k < R->narr && k < NARR + NUPT && R->arrof[k] >= 0; k++)
    if (R->arrof[k] == s && R->upvof[k] == b) return ARRS(R) + k;
  return -k;
}
/* the same, or a new one, which loop 'h' (-2: all) wants for 'want' */
static int upslot (TR *R, int pc, int b, int want, int h) {
  int k;
  if (R->narr <= NARR) return -1;
  k = upslot1(R, pc, srcof(R, CT(R, pc)->off - 1), b);
  if (k >= 0) return k;
  if (-k == NARR + NUPT || !want || R->mode != M_ANALYZE) return -1;
  k = -k;
  R->arrof[k] = (short)R->upsrc; R->upvof[k] = (unsigned char)b;
  for (pc = R->h; pc < R->vn; pc++)
    if (inr(R, pc) && (h == -2 || R->loop[pc] == h))
      AIN(R, pc)[ARRS(R) + k] = AOUT(R, pc)[ARRS(R) + k] = (unsigned char)want;
  return ARRS(R) + k;
}

/* the closure that the GETUPVAL at 'pc' and the GETTABLE after it are known to give
   ('getfact'), or NULL */
static const LClosure *known2 (TR *R, int pc) {
  Instruction i = R->code[pc], j = R->code[pc + 1];
  int a = GETARG_A(i), is;
  const LClosure *g;
  return (GET_OPCODE(i) == OP_GETUPVAL && R->ctxof[pc] &&
          GET_OPCODE(j) == OP_GETTABLE && (R->plan[pc + 1] == P_TM ||
          R->plan[pc + 1] == P_GETKEY) && GETARG_A(j) == a &&
          GETARG_B(j) == a && GETARG_C(j) != a &&
          (is = factof(R, CT(R, pc)->off - 1, LY_IS)) < MAXFACTS &&
          hasfact(R, ROOM(R), getfact(R, pc + 1, (uint32_t)GETARG_B(i),
                                      R->layout[is].key, &g))) ? g : NULL;
}

/* GETUPVAL of an inlined callee: its closure is in the slot before its
   frame; when the upvalue is a slot of the region's frames, tier 1 goes on.  A
   number stays in a register for the next turns of the loop */
static int lowgetupval_c (TR *R, int pc) {
  Instruction i = R->code[pc];
  int a = GETARG_A(i), f = CT(R, pc)->off - 1, d = 0;
  Item *t;
  Ref w;
  int ty = desttype(R, pc, a), k = -1, r, to = (R->into >= 0) ? R->into : a;
  int is = factof(R, f, LY_IS);
  if (is < MAXFACTS)
    is = layoutof(R, (uint32_t)GETARG_B(i), R->layout[is].key, LY_FROM);
  if (ty == TY_TAB && to == a) ty = 0;
  if (ty != 0 && to == a) k = upslot(R, pc, GETARG_B(i), W_NUM, R->loop[pc]);
  if (k >= 0 && (R->cur[k] & ST_REG) && TYPE(R->cur[k]) == ty) {
    countuse(R, k);
    return def(R, a, ty, &d) && (R->mode != M_EMIT ||
           (movereg(R, ty, d, R->creg[k]) && stdef(R, a, ty, d))) && fall(R, pc + 1);
  }
  if (!killcopies(R, to) || (f = memof(R, f)) < 0) return 0;
  w = newslow(R, pc, ty != 0 && !luaJ_mutated("t2.upv.learn"));
  if (ty != 0 && !def(R, to, ty, &d)) return 0;
  if (!(t = chk(R, ty == 0 ? JIT_ST_t2_upm_c : stidx("t2_up%c_c_%d", TYC(ty), d), to, w)))
    return 0;
  t->rb = SLOTS(f);
  t->uvb = UPVOFF(GETARG_B(i));
  if (k >= 0 && (r = setreg(R, k, ty, 0)) >= 0 && R->mode == M_EMIT &&
      !movereg(R, ty, r, d)) return 0;
  if (R->mode == M_EMIT && ty != 0 && !stdef(R, to, ty, d)) return 0;
  if (ty == 0) { R->cur[to] = (to == a) ? 0 : ST_OK; R->selff = FACT(is); }
  if (!copyinto(R, pc)) return 0;
  if (to != a) newfact(R, srcof(R, a), is);  /* (of the kept value, too) */
  return fall(R, pc + 1);
}

/*
** Global C functions.  As with methods, what GETTABUP finds is compared with
** the function expected, and that is a fact about the table (an upvalue) or
** about the inlined closure whose upvalue has it, until any string key or
** upvalue is set.  The next GETTABUP does not look it up.  (Also of a field of
** a global table: 'fuselib')
*/

/* that fact, for what the GETTABUP at 'pc' gets and a call wants; the slot it
   is about in '*s'; or MAXFACTS */
static int globfact (TR *R, int pc, int *s, const TValue **v) {
  Instruction i = R->code[pc];
  int a = GETARG_A(i), b = GETARG_B(i), in = R->ctxof[pc] > 0, ty;
  int two = R->open[pc], k;
  *s = in ? srcof(R, CT(R, pc)->off - 1) : R->nr + b;
  if ((!two && !(AOUT(R, pc)[a] & W_FUN)) || findfb(R, pc, a, 0) != NULL ||
      (*v = specdef(R, pc + two, 0, &ty)) == NULL || !ttislcf(*v)) return MAXFACTS;
  k = layoutcl(R, in ? (uint32_t)b + 1 : 0, fieldkey(CT(R, pc)->p, i),
               two ? fieldkey(CT(R, pc)->p, R->code[pc + 1]) : NULL,
               LY_GLOBAL, (const LClosure *)(uintptr_t)fvalue(*v));
  if (k < MAXFACTS) lookedup(R, k, pc);
  return k;
}

/* after the GETTABUP at 'pc': its value is in slot A, the function ('fn') or not
   yet compared with it */
static int foundglob (TR *R, int pc, int fn) {
  int a = GETARG_A(R->code[pc]), s;
  const TValue *v;
  Item *t;
  int i = globfact(R, pc, &s, &v);
  if (i == MAXFACTS && !fn) return 1;
  if (!fn) {
    if (!(t = chk(R, JIT_ST_t2_chkfn, a, newexit(R, EX_GUARD, pc + 1, pc, a, 0))))
      return 0;
    t->pc0 = ADDR(fvalue(v));
  }
  newfact(R, s, i);
  R->selff = FACT(layoutof(R, 0, (const void *)(uintptr_t)fvalue(v), 0));
  return 1;
}

/* the pseudo-slot with the table that the upvalue of the access at 'pc' has,
   of an inlined closure, in a register from now on; or -1; -2: error */
static int uptslot (TR *R, int pc) {
  Instruction i = R->code[pc];
  int f = CT(R, pc)->off - 1, k, d;
  Item *t;
  int b = SETSFIELD(i) ? GETARG_A(i) : GETARG_B(i);
  if (bakedsite(R, pc) == 0 || (k = upslot(R, pc, b, W_TAB, -2)) < 0) return -1;
  if ((R->cur[k] & ST_REG) && TYPE(R->cur[k]) == TY_TAB) return k;
  if ((f = memof(R, f)) < 0) return -2;
  if ((d = setreg(R, k, TY_TAB, 0)) < 0) return -1;
  if (R->mode == M_EMIT) {
    R->cur[k] = 0;  /* (state at the check) */
    t = chk(R, stidx("t2_upt_c_%d", d), 0, newslow(R, pc, 0));
    if (t == NULL) return -2;
    t->rb = SLOTS(f); t->uvb = UPVOFF(b);
    setreg(R, k, TY_TAB, 0);
  }
  return k;
}

/* the holes of a check of the one or two lookups at 'pc', whose function is 'fn' */
static int bakelib (TR *R, Item *t, int pc, lua_CFunction fn) {
  const TValue *env = upval(R, pc);
  uint64_t c[4] = {ADDR(KEYOF(R, pc)), 0, 0, 0};
  if (R->mode != M_EMIT) return 1;
  bake(t, bakedsite(R, pc), fn);
  if (R->open[pc]) {
    c[1] = ADDR(KEYOF(R, pc + 1));
    bakenode(t, 1, bakedsite(R, pc + 1));
  }
  if (env != NULL && ttistable(env) && (!R->open[pc] || ISTABLENAME(R, pc)))
    c[2] = ADDR(hvalue(env));
  c[3] = seenat(R);
  t->uvb = UPVOFF(GETARG_B(R->code[pc]));
  return (t->kc = poolk(R, c, 4)) >= 0;
}

/* the check of what 'g' gives to node 'm', on an edge to it (EMIT) */
static int checkgiven (TR *R, int m, const Given *g, unsigned all) {
  const Layout *y = &R->layout[g->f];
  int s = srcof(R, g->s), pc = y->pc, it;
  Facts *f = R->nodes[m].facts;
  Ref x;
  if (!(f[g->s] & FACT(g->f)) && (g->c == g->f || !(f[ROOM(R)] & FACT(g->c))))
    return 1;  /* (the loop takes it away) */
  if (luaJ_mutated("t2.given.check")) return 1;
  if (ISVT(R->cur[s])) {
    f[g->s] &= ~FACT(g->f); f[ROOM(R)] &= ~FACT(g->c);
    return R->weak = 1;
  }
  x = newexit(R, EX_GUARD, R->nodes[m].pc, pc, GETARG_A(R->code[pc]), 8);
  if (y->ty == LY_GLOBAL) {
    Item *t = chk(R, JIT_ST_tm_blibe, 0, x);
    return t != NULL && bakelib(R, t, pc, (lua_CFunction)(uintptr_t)y->cl);
  }
  if (ISTYPED(y)) {
    int k, sized = 0, st = R->cur[s], t = ISCR;
    for (k = 0; k < g - R->given; k++)
      sized |= (all >> k & 1) && R->given[k].s == g->s && (f[g->s] & FACT(R->given[k].f))
               && ISTYPED(&R->layout[R->given[k].f]) &&
               (R->layout[R->given[k].f].nc & 0xff) == (y->nc & 0xff);
    if ((st & ST_REG) && TYPE(st) == TY_TAB) t = R->creg[s];
    else if (TYPE(st) == TY_TAB) { if (!ldslot(R, TY_TAB, ISCR, s)) return 0; }
    else if (!flush1(R, s) || (it = loaditem(R, s, TY_TAB, 0, ISCR)) < 0 ||
             !exititem(R, it, x)) return 0;
    it = newitem(R, stidx("tm_bk%c%c_%d", "ck"[sized], TYC(y->ty), t));
    if (!exititem(R, it, x)) return 0;
    bake(&R->items[it], y->nc,  /* (the code of a GETTABLE does not name it) */
         luaJ_mutated("t2.given.key") ? KEYOF(R, pc) : y->key);
    return 1;
  }
  if (s >= R->nr) {
    if (!R->cur[s] && R->alias && !exititem(R, upvitem(R, JIT_ST_tr_upok, s), x)) return 0;
    R->cur[s] = R->cur[s] ? R->cur[s] : ST_OK;
  }
  else if ((s = memof(R, s)) < 0) return 0;
  return chkclass(R, pc, s, y->cl, classof(R, pc, GETARG_B(R->code[pc])), 0, x);
}

static int lowgetglob (TR *R, int pc) {
  Instruction i = R->code[pc];
  int a = GETARG_A(i), f = CT(R, pc)->off - 1, s, in = R->ctxof[pc] > 0;
  int two = R->open[pc], next = pc + 1 + two;
  const TValue *v;
  Item *t;
  int k = globfact(R, pc, &s, &v), fun = (AOUT(R, pc)[a] & W_FUN) && R->into < 0;
  int fn = two || (k < MAXFACTS && R->into < 0 && bakedsite(R, pc) != 0 &&
                   findfb(R, pc, a, 4) == NULL);  /* (its node is known) */
  if (hasfact(R, s, k)) return setfn(R, a, fvalue(v)) && fall(R, next);
  if (!in && !fn)
    return fun ? memop(R, pc) : lowgetfield(R, pc);
  if (!two && !fun && (R->upt = uptslot(R, pc)) != -1)
    return R->upt >= 0 && lowgetfield(R, pc);
  /* of an inlined callee: where its cache says, or tier 1 goes on */
  if (!killcopies(R, a) || (in && (f = memof(R, f)) < 0)) return 0;
  if (!(t = chk(R, !fn ? JIT_ST_tm_bglobal : in ? stidx("tm_blib%c", "gc"[two])
                                                : stidx("tm_blib%s", two ? "" : "f"),
                a, leavenode(R, pc)))) return 0;
  t->rb = in ? SLOTS(f) : 0;
  if (fn) { if (!bakelib(R, t, pc, fvalue(v))) return 0; }
  else {
    bake(t, bakedsite(R, pc), KEYOF(R, pc));
    t->uvb = UPVOFF(GETARG_B(i));
  }
  if (!in && !R->cur[s]) R->cur[s] = ST_OK;
  R->cur[a] = 0;
  return foundglob(R, pc, fn) && fall(R, next);
}

/* the checks that hold for every inlined call of the region until the next
   bridge: it is valid, and has the stack slots and CallInfos these may need */
static int room (TR *R, int mut) {
  int c, k, size = R->selftop, dep = 1, mm = 0, other = 0, level = 0;
  const char *kind = "";
  Item *t;
  Ref x = newexit(R, EX_T1, R->pc, 0, 0, 0);
  R->cur[ROOM(R)] = ST_ROOM;
  if (R->mode != M_EMIT) return 1;
  for (k = 1; k < R->nctx; k++) {
    Ctx *y = &R->ctx[k];
    int n = (y->mm && y->at == y->callpc ? y->off + 2 : CALLTOP(R, y->at)) +
            y->p->maxstacksize;
    if (y->dup) continue;
    if (y->va)
      n = y->off + y->p->maxstacksize + y->va;  /* (for '...': see OP_VARARG) */
    if (y->pcall && n < y->off + 1 + LUA_MINSTACK)
      n = y->off + 1 + LUA_MINSTACK;  /* (the C frame of 'pcall') */
    if (n > size) size = n;
    c = y->depth + (y->level && !luaJ_mutated("t2.level.room"));
    if (c > dep) dep = c;
    mm |= y->mm | y->pcall;
    other |= (y->p != R->p);
    level |= y->level;
  }
  if ((R->nv > 0 || R->nroom > 0) && size < R->nr) size = R->nr;
  if (luaJ_mutated("t2.room.alive")) other = 0;
  if (mm) kind = "c";
  else if (!other)  /* (its own Proto is alive) */
    kind = (dep == 1 && (hasfact(R, ROOM(R), layoutof(R, 0, NULL, LY_CI)) ||
                         luaJ_mutated("t2.room.next"))) ? "n" : "s";
  if (!(t = put(R, stidx("tr_room%s_%d", kind, dep), 0))) return 0;
  t->a = SLOTS(size);
  t->pc1 = mut ? ADDR(&R->r->owner) : ADDR(&R->r->entry);
  t->x1 = x;
  if (x.v >= 0) R->exits[x.v].room = NEEDROOM(size, dep);
  if (R->nv > 0 || R->nroom > 0 ||  /* (tier 1 never makes it) */
      level) R->r->nlack = T2_LACKS;  /* (the last call of a recursion lacks it) */
  return 1;
}

static int leave (TR *R, int pc);
static int chkcfn (TR *R, int a, lua_CFunction fn, Ref w);

/* a call of a table with a '__call' function: that one goes to a slot above the
   arguments first, for all checks come before slots change */
static int lowcallmm (TR *R, int pc, const Ctx *c) {
  int a = GETARG_A(R->code[pc]), n = GETARG_B(R->code[pc]), f = CMSLOT(R, pc), m, i, k;
  if (!flush1(R, srcof(R, a)) || !killslots(R, f, f + 1) || (m = memof(R, a)) < 0 ||
      !chkoper(R, pc, f, m, 0, c->mmnode, c->p, TM_CALL) ||
      !foundmm(R, pc, c, srcof(R, a), f, 1)) return 0;
  for (k = 1; k < n; k++) {  /* a tail call goes down, another one up */
    i = (c->at != c->callpc) ? k : n - k;
    if (!copyslot(R, FUN0(c) + i, a + i - !luaJ_mutated("t2.cm.arg"))) return 0;
  }
  return copyslot(R, FUN0(c), f);
}

/* the parameters of 'c' that get no argument */
static int nils (TR *R, const Ctx *c) {
  int i;
  for (i = NARGS(R, c); i < c->p->numparams && !luaJ_mutated("t2.inl.nil"); i++)
    if (!setnil(R, c->off + i)) return 0;
  return 1;
}

/* a Lua call that continues in the callee's code: R[A] still is a closure
   of the same function, or of one of several ('alt'): then a jump to its code,
   past the checks of its upvalues if it has some.  This does not change before the next bridge or a
   store to the slot */
static int lowinline (TR *R, int pc) {
  int x = R->inl[pc], a = GETARG_A(R->code[pc]), s = srcof(R, a), i, it, k;
  Ctx *c = &R->ctx[x];
  Item *t;
  if (ISVT(R->cur[a])) return leave(R, pc);  /* (a new table is no function) */
  if (R->ctx[x].pcall && R->ctx[x].callpc == pc &&
      !chkcfn(R, a - 1, luaJ_pcall,
        newexit(R, EX_GUARD, pc, pc, a - 1, 0))) return 0;
  if (!R->cur[ROOM(R)] && !room(R, luaJ_mutated("t2.call.valid"))) return 0;
  if (R->ctx[x].cm) { if (!lowcallmm(R, pc, c = &R->ctx[x])) return 0; goto nils; }
  for (i = x; i != 0 && !hasfact(R, s, layoutof(R, 0, R->ctx[i].p, 0)); )
    i = R->ctx[i].alt;
  if (i != 0) x = i;
  else for (k = x; k != 0 && c->alt; k = R->ctx[k].alt)  /* (for all of them) */
    if (!nils(R, &R->ctx[k])) return 0;
  s = srcof(R, a);
  for (c = &R->ctx[x]; i == 0 && c->alt != 0; c = &R->ctx[c->alt]) {
    Facts known[256];
    Ref to;
    k = memof(R, a);  /* one of several functions */
    memcpy(known, R->facts, (size_t)R->ns * sizeof(Facts));
    if (k < 0 || !(t = put(R, JIT_ST_tr_isfn, k))) return 0;
    t->pc0 = ADDR(c->p);
    it = R->nitems - 1;
    if (c->nups && R->mode == M_EMIT && !jump(R, ref(K_NEXT, 0))) return 0;
    if (!chkups(R, pc, c, s, a) || !branch(R, c->start, 0, &to)) return 0;
    if (R->mode == M_EMIT) {
      R->items[it].target = c->nups ? ref(K_ITEM, it + 2) : to;
      if (c->nups && !jump(R, to)) return 0;
      if (c->nups) R->items[it + 1].target = ref(K_ITEM, R->nitems);
    }
    memcpy(R->facts, known, (size_t)R->ns * sizeof(Facts));  /* (of its copies too) */
  }
  i = layoutof(R, 0, c->p, 0);
  if (!hasfact(R, s, i)) {
    k = (s >= R->nr) ? s : memof(R, a);
    if (k < 0 || !(t = chk(R, s >= R->nr ? JIT_ST_tr_chkfnu : JIT_ST_tr_chkfn, k,
                           newguard(R, pc, 0)))) return 0;
    t->pc0 = ADDR(c->p);
    newfact(R, s, i);
  }
  if (R->mode == M_ANALYZE) c->src = (c->src == 0 || c->src == s + 1) ? s + 1 : -1;
  if (!chkups(R, pc, c, s, a)) return 0;
  if (GET_OPCODE(R->code[pc]) == OP_TFORCALL) {
    if (!copyslot(R, a + 5, a + 3) || !copyslot(R, a + 4, a + 1) ||
        !copyslot(R, a + 3, a)) return 0;
  }
  if (c->at != c->callpc)  /* a tail call: down to where the frame is */
    for (i = 0; i < GETARG_B(R->code[pc]); i++)
      if (!copyslot(R, FUN0(c) + i, a + i)) return 0;
nils:
  if (c->pcall && c->at == c->callpc) {
    newvalues(R, a - 1, a);
    if (!defmem(R, a - 1) || !put(R, JIT_ST_tr_istrue, a - 1)) return 0;
  }
  return nils(R, c) && fall(R, c->start);
}

/* TFORLOOP after an iterator that is inlined */
static int lowtforloop (TR *R, int pc) {
  int a = GETARG_A(R->code[pc]) + 3, ty = TYPE(R->cur[srcof(R, a)]);
  int t = tgt(R, pc, JIT_HOLE_TARGET);
  Ref x;
  if (ty == TY_UNK && !luaJ_mutated("t2.iter.nil") &&
      (!flush1(R, a) || !branch(R, pc + 1, 0, &x) ||
       !chk(R, JIT_ST_tr_notnil, a, x))) return 0;
  return jumpback(R, t);
}

static int lowsetupval (TR *R, int pc) {
  Instruction i = R->code[pc];
  int a = GETARG_A(i), v = R->nr + GETARG_B(i), d, ty;
  Opnd x;
  if (!killcopies(R, R->nr)) return 0;  /* (first: 'a' may be one) */
  if (!inreg(R, a) || TYPE(R->cur[srcof(R, a)]) == TY_TAB)
    return memop(R, pc);
  regopnd(R, &x, a);
  ty = x.ty;
  if (R->mode == M_EMIT &&
      t1item(R, stidx("tm_setup%c_%d", TYC(ty), x.reg), pc,
             newslow(R, pc, 0)) < 0) return 0;
  forgetupv(R);
  if (WANTS(AOUT(R, pc)[v], ty)) {
    d = setreg(R, v, ty, 0);
    if (R->mode == M_EMIT && d >= 0 &&
        !nload(R, ty, d, &x)) return 0;
  }
  return fall(R, pc + 1);
}

/* SETUPVAL of an inlined callee */
static int lowsetupval_c (TR *R, int pc) {
  Instruction i = R->code[pc];
  int a = GETARG_A(i), f = CT(R, pc)->off - 1, reg, d;
  int k = upslot(R, pc, GETARG_B(i), 0, 0);
  Item *t;
  Opnd x;
  if (!killcopies(R, R->nr) || (f = memof(R, f)) < 0) return 0;
  reg = inreg(R, a) && TYPE(R->cur[srcof(R, a)]) != TY_TAB;
  if (!reg && !flush1(R, a)) return 0;
  if (reg) regopnd(R, &x, a);
  else R->upfn |= (R->mode == M_ANALYZE);
  if (!(t = chk(R, reg ? stidx("t2_setup%c_%d", TYC(x.ty), x.reg) : JIT_ST_t2_setupm,
                a, newslow(R, pc, 0)))) return 0;
  t->rb = SLOTS(f);
  t->uvb = UPVOFF(GETARG_B(i));
  forgetupv(R);
  if (k >= 0 && reg && WANTS(AOUT(R, pc)[k], x.ty) &&
      (d = setreg(R, k, x.ty, 0)) >= 0 && R->mode == M_EMIT &&
      !nload(R, x.ty, d, &x)) return 0;
  return fall(R, pc + 1);
}

static int lowforloop (TR *R, int pc) {
  int a = GETARG_A(R->code[pc]), h = tgt(R, pc, JIT_HOLE_TARGET);
  int ty = TYPE(R->cur[a + 1]), d;
  Item *t;
  int cv = (R->cend == pc) ? R->cur[CARRY(R)] : 0;
  Ref rb;
  Opnd c, v;
  if (cv) R->cur[CARRY(R)] = 0;
  if (ty == TY_UNK) ty = peek(R, a + 1);
  if (ty != TY_INT) return memop(R, pc);
  if (!killcopies(R, a + 2)) return 0;
  if (inr(R, h) && (AIN(R, h)[a] & W_NUM) && peek(R, a) == TY_INT &&
      peek(R, a + 2) == TY_INT) {  /* count and index in registers */
    int di, cm, im;
    if (!flush1(R, a + 1)) return 0;
    if (TYPE(R->cur[a + 1]) != TY_INT) {
      if (R->mode == M_EMIT &&
          !typeditem(R, a + 1, TY_INT, 0, -1, pc, a + 1, 0)) return 0;
      R->cur[a + 1] = TY_INT;
    }
    if ((cv & ST_REG) && !nextcarry(R, pc, cv)) return 0;
    if (!opreg(R, &c, a, a) || !opreg(R, &v, a + 2, a + 2)) return 0;
    /* without registers for both the count stays in its slot, and maybe the
       index */
    im = R->mode == M_EMIT && outreg(R, a + 2, TY_INT) < 0;
    cm = R->mode == M_EMIT && (im || outreg(R, a, TY_INT) < 0);
    if (cm ? !flush1(R, a) || !killcopies(R, a) : !def(R, a, TY_INT, &d))
      return 0;
    if (cm) R->cur[a] = TY_INT;
    if (R->mode == M_MARK)  /* (it costs little there: 't2_forloopm') */
      R->wwt[webfind(R, WOUT(R, R->n, a))] -= 2 * R->w;
    if (im ? !flush1(R, a + 2) : !def(R, a + 2, TY_INT, &di)) return 0;
    if (im) R->cur[a + 2] = TY_INT;
    if (R->mode == M_EMIT &&
        ((!cm && !iload(R, d, &c)) || (!im && !iload(R, di, &v)))) return 0;
    if (!branch(R, h, 0, &rb)) return 0;
    if (!(t = chk(R, im ? JIT_ST_t2_forloopm_m : cm ? stidx("t2_forloopm_%d", di) :
                     stidx("t2_forloop_%d_%d", d, di), a,
                  newexit(R, EX_INTERP, h, 0, 0, 0)))) return 0;
    t->rb = SLOTS(a + 1);
    t->target = rb;
    t->cont = ref(K_ITEM, R->nitems);
    return fall(R, pc + 1);
  }
  return memop(R, pc);
}

/* the start of a loop over integers with step 1 or -1 */
static int lowforprep (TR *R, int pc) {
  int a = GETARG_A(R->code[pc]), d, di, k;
  Item *t;
  State s[2];
  int down = stepone(R, pc) < 0;
  Opnd x, y, step, *lo = down ? &y : &x, *hi = down ? &x : &y;
  if (!opreg(R, &x, a, a) || !opreg(R, &y, a + 1, a + 1)) return 0;
  memcpy(s, R->cur + a, sizeof(s));
  for (k = a; k < a + 2 && R->mode != M_EMIT; k++)  /* no turn: to the slots */
    if (R->cur[k] & ST_REG) R->cur[k] = (State)noreg(R, k, R->cur[k]);
  if (!cmpjump(R, pc, "le", lo, hi, 0, tgt(R, pc, JIT_HOLE_TARGET), -1)) return 0;
  memcpy(R->cur + a, s, sizeof(s));
  if (!killslots(R, a, a + 3)) return 0;
  if (R->mode == M_EMIT) {  /* the count, in the scratch register */
    if (!iload(R, ISCR, hi)) return 0;
    if (lo->mem ? slotitem(R, JIT_ST_t2_iop_sub_5_m, lo->slot) < 0 :
                  newitem(R, stidx("t2_iop_sub_5_%d", lo->reg)) < 0) return 0;
  }
  if (!def(R, a + 2, TY_INT, &di) || !def(R, a, TY_INT, &d)) return 0;
  R->cur[a + 1] = TY_INT;
  if (R->mode == M_EMIT) {
    opimm(&step, down ? -1 : 1);
    if (R->cur[a + 2] & ST_REG) { if (!iload(R, di, &x)) return 0; }
    else if (!x.mem) { if (!storeslot(R, TY_INT, x.reg, a + 2)) return 0; }
    else if (!(t = put(R, JIT_ST_t2_movemem, a + 2))) return 0;
    else t->rb = SLOTS(x.slot);
    if (!((R->cur[a] & ST_REG) ? movereg(R, TY_INT, d, ISCR) :
                                 storeslot(R, TY_INT, ISCR, a)) ||
        !iload(R, ISCR, &step) || !storeslot(R, TY_INT, ISCR, a + 1)) return 0;
  }
  return fall(R, pc + 1);
}

/* (EMIT) the least ('m': MO_MIN) or the greatest of the 'n' operands 'o', all
   of type 'ty', into register 'd' */
static int minmax (TR *R, int m, int ty, int d, const Opnd *o, int n) {
  const char *op = (m == MO_MIN) ? "min" : "max";
  int k, first, t = (ty == TY_FLT) ? 7 : d;
  int c = 0;  /* the one to start with */
  if (ty == TY_FLT) {  /* in order: NaNs, 0.0 and -0.0 */
    if (!floadf(R, 7, &o[0])) return 0;
  }
  else {  /* any order; 'd' may be the register of some */
    while (c < n - 1 && (o[c].mem || o[c].reg != d)) c++;
    if (!iload(R, d, &o[c])) return 0;
  }
  for (first = 1; first >= 0; first--) {  /* first the others in 'd' */
    for (k = 0; k < n; k++) {
      if (k == c || (ty == TY_INT && !o[k].mem && o[k].reg == d) != first)
        continue;
      if ((o[k].mem
           ? slotitem(R, stidx("t2_%c%s_%d_m", TYC(ty), op, t), o[k].slot)
           : newitem(R, stidx("t2_%c%s_%d_%d", TYC(ty), op, t, o[k].reg))) < 0)
        return 0;
    }
  }
  return ty == TY_INT || movereg(R, TY_FLT, d, 7);
}

/* a builtin at 'pc': its real call would neither allocate a CallInfo (after
   those of the callees around it) nor grow the stack ('precallC').  Checked for
   all calls of the region that stay calls (up to 'bitop', and 'bidep' callees
   deep) at once: a fact of the pseudo-slot ROOM until the next bridge.  What is
   missing is made at the exit, or it might be missing for ever */
static int builtinroom (TR *R, int pc, int top) {
  int d = CT(R, pc)->depth;
  int k = layoutof(R, (uint32_t)R->bitop, R, LY_ROOM + R->bidep);
  Item *t;
  Ref w;
  if (hasfact(R, ROOM(R), k)) return 1;
  if ((top > R->bitop || d > R->bidep) && !luaJ_mutated("t2.bi.room"))
    return fail(R, "room");
  newfact(R, ROOM(R), k);
  if (R->mode != M_EMIT) return 1;
  R->alone = 1;
  w = newslow(R, pc, 0);
  R->alone = 0;
  if (!(t = chk(R, stidx("t2_room_%d", R->bidep + 1), 0, w))) return 0;
  if (w.v >= 0)
    R->exits[w.v].room = NEEDROOM(R->bitop + LUA_MINSTACK, R->bidep - d + 1);
  t->a = SLOTS(R->bitop + LUA_MINSTACK);
  return 1;
}

/* slot 'a' has the C function 'fn'; 'w': slow path */
static int chkcfn (TR *R, int a, lua_CFunction fn, Ref w) {
  int k, s = srcof(R, a), i = layoutof(R, 0, (const void *)(uintptr_t)fn, 0);
  Item *t;
  if (hasfact(R, s, i)) return 1;
  if ((k = memof(R, a)) < 0 || !(t = chk(R, JIT_ST_t2_chkfn, k, w))) return 0;
  t->pc0 = ADDR(fn);
  newfact(R, s, i);
  return 1;
}

/* the call at 'q', done for the instruction at 'pc', is one of 'fn', and there
   is room for it.  '*w': slow path */
static int chkcall (TR *R, int pc, int q, lua_CFunction fn, Ref *w) {
  *w = newslow(R, pc, 0);
  return chkcfn(R, GETARG_A(R->code[q]), fn, *w) &&
         builtinroom(R, pc, CALLTOP(R, q));
}

/* the same for the C function that TFORCALL calls */
static int chkiter (TR *R, int pc, lua_CFunction fn, Ref w) {
  int a = GETARG_A(R->code[pc]), f = layoutof(R, 0, R, LY_CCALLS);
  if (!chkcfn(R, a, fn, w) || !builtinroom(R, pc, a + 6)) return 0;
  if (hasfact(R, ROOM(R), f)) return 1;
  newfact(R, ROOM(R), f);
  return chk(R, JIT_ST_tr_ccalls, 0, w) != NULL;
}

/* assert(v, ...) of a true value: its arguments are its results */
static int lowassert (TR *R, int pc) {
  int q = assertat(R, pc);
  Instruction i = R->code[q];
  int a = GETARG_A(i), b = GETARG_B(i), c = GETARG_C(i), k;
  Ref w;
  if (!chkcall(R, pc, q, R->fns[MO_ASSERT], &w)) return 0;
  if (q == pc && TYPE(R->cur[srcof(R, a + 1)]) == TY_UNK &&  /* (else it is true) */
      ((k = memof(R, a + 1)) < 0 || !chk(R, JIT_ST_tr_true, k, w))) return 0;
  for (k = 0; k < c - 1; k++)
    if (!(k < b - 1 ? copyslot(R, a + k, a + k + 1) : setnil(R, a + k))) return 0;
  return fall(R, q + 1);
}

/* x / y of integers and the call of math.floor two instructions later (see
   'fusediv').  Nothing reads the slot of the quotient */
static int lowdivfl (TR *R, int pc, Opnd *x, Opnd *y) {
  int q = pc + 2, a = GETARG_A(R->code[q]), s, it, d;
  Ref w;
  for (s = a + 1; s <= a + 2 && s < R->nr; s++)
    if (!killcopies(R, s)) return 0;
  if ((!x->isk && !opreg(R, x, x->slot, a + 1)) ||
      (!y->isk && !opreg(R, y, y->slot, a + 1)) || !samediv(R, pc, y)) return 0;
  if (!chkcall(R, pc, q, R->fns[MO_FLOOR], &w)) return 0;
  R->pc = q;
  for (s = a + 1; s <= a + 2 && s < R->nr; s++) R->cur[s] = 0;
  if (!def(R, a, TY_INT, &d)) return 0;
  if (R->mode == M_EMIT) {
    it = R->nitems;
    if (!iarith(R, "fdiv", 0, d, x, y)) return 0;
    for (; it < R->nitems; it++) R->items[it].x0 = w;
    if (!stdef(R, a, TY_INT, d) || !settop(R, q, a + 1)) return 0;
  }
  return fall(R, q + 1);
}

/* string.sub(s, i, i), a string of one character, when there is one */
static int lowchar (TR *R, int pc) {
  int a = GETARG_A(R->code[pc]), s;
  Ref w;
  Item *t;
  Opnd o;
  if (srcof(R, a + 2) != srcof(R, a + 3)) return fail(R, "two positions");
  if (!chkstr(R, a + 1, newexit(R, EX_GUARD, pc, pc, a + 1, 4)) ||
      !opreg(R, &o, a + 2, a)) return 0;
  if (!chkcall(R, pc, pc, R->fns[MO_SUB], &w) ||
      (s = memof(R, a + 1)) < 0 || !defmem(R, a)) return 0;
  if (R->mode == M_EMIT) {
    if (o.mem && !iload(R, o.reg = 5, &o)) return 0;
    if (!(t = chk(R, stidx("tr_schar_%d", o.reg), a, w))) return 0;
    t->rb = SLOTS(s);
  }
  return settop(R, pc, a + 1) && fall(R, pc + 1);
}

/* string.sub(s, i [, j]) */
static int lowsub (TR *R, int pc) {
  int a = GETARG_A(R->code[pc]), s, e = a, three = GETARG_B(R->code[pc]) == 4;
  Ref w;
  Item *t;
  Opnd o, j;
  if (three && ischar(R, pc)) return lowchar(R, pc);
  if (!chkstr(R, a + 1, newexit(R, EX_GUARD, pc, pc, a + 1, 4)) ||
      !opreg(R, &o, a + 2, a) || (three && !opreg(R, &j, a + 3, a))) return 0;
  if (!chkcall(R, pc, pc, R->fns[MO_SUB], &w) || (s = memof(R, a + 1)) < 0 ||
      (three && (e = memof(R, a + 3)) < 0) || !defmem(R, a)) return 0;
  if (R->mode == M_EMIT) {
    if (!iload(R, ISCR, &o) ||
        !(t = chk(R, stidx("tm_sub_5_%d", floatsused(R)), a, w))) return 0;
    t->a = SLOTS(s); t->rb = SLOTS(e); t->pc0 = three ? 0 : ~(uint64_t)0;
  }
  return settop(R, pc, a + 1) && fall(R, pc + 1);
}

static int lowmath (TR *R, int pc) {
  int a = GETARG_A(R->code[pc]), d, i, rt, s = 0;
  Ref w = ref(K_NEXT, 0);
  int m = builtin(R, pc, 0), n = GETARG_B(R->code[pc]) - 1;
  Opnd o[6], *b = &o[0];
  if (m == MO_SUB) return lowsub(R, pc);
  if (m == MO_BYTE && !chkstr(R, a + 1, newexit(R, EX_GUARD, pc, pc, a + 1, 4)))
    return 0;
  for (i = (m == MO_BYTE); i < n; i++)
    if (!opreg(R, &o[i], a + 1 + i, a)) return 0;
  if (!chkcall(R, pc, pc, R->fns[m], &w)) return 0;
  if (m == MO_BYTE && (s = memof(R, a + 1)) < 0) return 0;
  rt = (m == MO_FLOOR || m == MO_CEIL || m == MO_BYTE) ? TY_INT :
       (m == MO_SQRT || m >= MO_EXP) ? TY_FLT : b->ty;
  if (!def(R, a, rt, &d)) return 0;
  if (R->mode == M_EMIT) {
    int ok, same = 0;  /* (an integer has no floor to push) */
    if (m >= MO_DEG) {
      TValue k;
      setfltvalue(&k, FACTOR(m));
      opk(&o[1], &k);
      ok = fop(R, "mul", d, freg(R, d, b), &o[1]);
    }
    else if (m >= MO_EXP) ok = callflt(R, builtins[m].f, d, b, n > 1 ? &o[1] : NULL);
    else switch (m) {
      case MO_FLOOR: case MO_CEIL:
        same = (b->ty == TY_INT);
        ok = same ? iload(R, d, b) : floadf(R, 7, b) &&
             exititem(R, newitem(R, stidx("t2_f%s_%d_7",
                                m == MO_FLOOR ? "floor" : "ceil", d)), w);
        break;
      case MO_BYTE:
        ok = exititem(R, i = o[1].mem
                           ? slotitem(R, stidx("t2_sbyte_%d_m", d), o[1].slot)
                           : newitem(R, stidx("t2_sbyte_%d_%d", d, o[1].reg)), w);
        if (ok) R->items[i].rb = SLOTS(s);
        break;
      case MO_MIN: case MO_MAX: ok = minmax(R, m, rt, d, o, n); break;
      default:
        ok = (rt == TY_INT)
             ? iload(R, d, b) && newitem(R, stidx("t2_iabs_%d", d)) >= 0
             : floadf(R, d, b) &&
               newitem(R, stidx(m == MO_SQRT ? "t2_fsqrt_%d" : "t2_fabs_%d", d)) >= 0;
    }
    if (!ok || !stdef(R, a, rt, d)) return 0;
  }
  return settop(R, pc, a + 1) && fall(R, pc + 1);
}


/*
** Loops over 'ipairs'.  The call of 'ipairs' (or of 'pairs', with a table that
** has no metatable) with the TFORPREP, and TFORCALL with
** TFORLOOP, are one instruction each.  The item after the index is loaded as by a
** GETTABLE; when there is none, and no metatable, the loop ends (tm_ipnext).
** Until the index is stepped tier 1 can do all of it again.
*/

static int lowipcall (TR *R, int pc) {
  int a = GETARG_A(R->code[pc]), k, next = R->ipair[pc] == 2;
  Ref w;
  Opnd z;
  opimm(&z, 0);
  if (!chkcall(R, pc, pc, next ? luaJ_pairs : luaJ_ipairs, &w)) return 0;
  if (next && ((k = memof(R, a + 1)) < 0 ||
               !chk(R, JIT_ST_tr_nomt, k, newguard(R, pc, 3)))) return 0;
  if (!setfn(R, a, next ? luaJ_next : luaJ_ipairsaux)) return 0;
  R->facts[a] = R->selff;
  return setnil(R, a + 2) && (next ? setnil(R, a + 3) : setnum(R, a + 3, &z)) &&
         fall(R, tgt(R, pc + 1, JIT_HOLE_TARGET));
}

static int lowipairs (TR *R, int pc) {
  int a = GETARG_A(R->code[pc]), k = a + 3, v = a + 4, s, t = -1, d = 0, f, it, ty = 0;
  int body = tgt(R, pc + 1, JIT_HOLE_TARGET), two = GETARG_C(R->code[pc]) == 2;
  Ref w = newguard(R, pc, 3), wv = w, re;
  State sk, sv;
  Item *n;
  Opnd c, one;
  char ks[24];
  if (!chkiter(R, pc, luaJ_ipairsaux, w) ||
      ((R->cur[v] & PENDING) && !endcopy(R, v)) ||
      !killslots(R, k, v + 1) || (s = memof(R, a + 1)) < 0 ||
      !opreg(R, &c, k, k)) return 0;
  if (c.ty != TY_INT) return fail(R, "index");
  if (two && !tabopnd(R, a + 1, -1, &t)) return 0;
  sk = R->cur[k]; sv = R->cur[v];  /* the loop ends: both are nil */
  R->cur[k] = R->cur[v] = 0;
  if (!branch(R, pc + 2, 0, &re)) return 0;
  R->cur[k] = sk; R->cur[v] = sv;
  if (two && (ty = desttype(R, pc, v)) != 0)
    wv = newexit(R, EX_LOAD, pc, pc, v, 0);
  f = (ty == TY_FLT) ? 7 : ISCR;
  if ((R->mode == M_EMIT && (d = iopnd(R, &c)) < 0) ||
      !(n = chk(R, t < 0 ? stidx("tm_ipnext_%d", d) :
                stidx("tm_ipnext%c_%d_%d_%d", ty ? TYC(ty) : 'm', f, d, t),
                k, t < 0 ? w : wv)))
    return 0;
  n->rb = SLOTS(s);
  n->x1 = newslow(R, pc, 0);  /* (once a loop: nothing to learn) */
  n->x2 = w;
  n->target = re;
  n->cont = ref(K_ITEM, R->nitems);
  if (two) {
    if (ty != 0 ? !def(R, v, ty, &d) : !defmem(R, v)) return 0;
    if (R->mode == M_EMIT) {
      if (t < 0) {
        if (ty != TY_FLT) f = d;
        c.off = 128;  /* the next index */
        if (!keyname(R, ks, &c, t)) return 0;
        it = ty == 0 ? stidx("tm_agetm%s", ks) :
             stidx("tm_aget%c_%d%s", TYC(ty), f, ks);
        if (!(n = chk(R, it, v, wv))) return 0;
        n->ko = 128; n->rb = SLOTS(s);
      }
      if (ty != 0 && (!movereg(R, ty, d, f) || !stdef(R, v, ty, d))) return 0;
    }
  }
  c.off = 127;
  opimm(&one, 1);
  if (!def(R, k, TY_INT, &d) || (R->mode == M_EMIT &&
      (!iload(R, d, &c) || !iop(R, "add", d, &one) ||
       !stdef(R, k, TY_INT, d)))) return 0;
  return jumpback(R, body);
}

/* 'next' as the iterator: key and value go to the slots.  The last node is
   remembered in the site's cache */
static int lowpairs (TR *R, int pc) {
  int a = GETARG_A(R->code[pc]), k = a + 3, s;
  int body = tgt(R, pc + 1, JIT_HOLE_TARGET);
  Ref w = newguard(R, pc, 3), x1, re;
  Item *t;
  if (!chkiter(R, pc, luaJ_next, w) ||
      !flush1(R, k) || !killslots(R, k, k + 2) || (s = memof(R, a + 1)) < 0)
    return 0;
  x1 = newslow(R, pc, 0);
  R->cur[k] = R->cur[k + 1] = 0;
  if (!branch(R, pc + 2, 0, &re)) return 0;
  if (!(t = chk(R, JIT_ST_tm_pnext, k, w))) return 0;
  t->rb = SLOTS(s);
  t->pc0 = luaJ_t1hole(R->L, CT(R, pc)->p, pc, JIT_HOLE_NCACHE);
  t->x1 = x1;
  t->target = re;
  t->cont = ref(K_ITEM, R->nitems);
  return jumpback(R, body);
}

/* CLOSE with nothing to close, as after a loop over 'ipairs' */
static int lowclose (TR *R, int pc) {
  return chk(R, JIT_ST_tr_noclose, GETARG_A(R->code[pc]),
             newexit(R, EX_GUARD, pc, pc, CT(R, pc)->off, 3)) && fall(R, pc + 1);
}

/* math.min or math.max of an integer and a float (in slot 'f') whose types are
   known: the first operand, unless the other is less, or greater.  Each way goes on
   with its type; one slot has no two registers after a node, so the integer, which
   is mostly the one to begin with, goes to memory */
static int lowtwomm (TR *R, int pc, int f) {
  int a = GETARG_A(R->code[pc]), ismin = builtin(R, pc, 0) == MO_MIN;
  Opnd x, y;
  Ref w;
  return opreg(R, &x, a + 1, a) && opreg(R, &y, a + 2, a) && killcopies(R, a) &&
         chkcall(R, pc, pc, R->fns[ismin ? MO_MIN : MO_MAX], &w) &&
         cmpjump(R, pc, "lt", ismin ? &y : &x, ismin ? &x : &y, f == a + 2,
                 pc + 1, f) &&
         copyslot(R, a, 2 * a + 3 - f - luaJ_mutated("t2.mix.pick")) &&
         flush1(R, a) && fall(R, pc + 1);
}

/* math.min or math.max of an integer and a float: in the slots */
static int lowmixmm (TR *R, int pc) {
  int a = GETARG_A(R->code[pc]), m = builtin(R, pc, 0), s;
  Item *t;
  int top = a + GETARG_B(R->code[pc]);  /* (where the function pushes) */
  Ref w;
  s = a + 1 + (peekn(R, pc, a + 1) != TY_INT);
  /* (the integer is a variable, as in 'm = math.max(m, x)' from 0 on; for one
     that is a limit, as in 'math.min(1, x)', the ways would never meet) */
  if (ISTWOMM(R, pc) && srcof(R, s) != s && peekn(R, pc, s) == TY_INT &&
      peekn(R, pc, 2 * a + 3 - s) == TY_FLT && addmixed(R, a) >= 0)
    return lowtwomm(R, pc, 2 * a + 3 - s);
  for (s = a; s <= top && s < R->nr; s++)
    if (!flush1(R, s) || !killcopies(R, s)) return 0;
  if (!chkcall(R, pc, pc, R->fns[m], &w) ||
      !(t = chk(R, m == MO_MIN ? JIT_ST_tr_mixmin : JIT_ST_tr_mixmax, a, w)))
    return 0;
  t->rb = SLOTS(top);
  R->cur[a] = 0;
  if (top < R->nr) R->cur[top] = 0;
  return settop(R, pc, a + 1) && fall(R, pc + 1);
}

/* what was left out at 'pc' (or its bridge) is to run: in tier 1 */
static int leave (TR *R, int pc) {
  Ref x = newexit(R, R->cold[pc] == 2 ? EX_SLOW : EX_GUARD, pc, pc,
                  CT(R, pc)->off, 3);
  return R->mode != M_EMIT || jump(R, x);
}

/* a divisor known to be some integer > 0 */
static void divisor (TR *R, int pc, Opnd *y) {
  OpCode op = GET_OPCODE(R->code[pc]);
  int k;
  if (op != OP_DIV && op != OP_IDIV && op != OP_MOD) return;
  for (k = 0; k < R->nlayout; k++)
    if (R->layout[k].ty == LY_INT && hasfact(R, srcof(R, y->slot), k)) {
      opimm(y, (lua_Integer)(uintptr_t)R->layout[k].key);
      return;
    }
}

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
/* the slot that has what this instruction loads, if its type is known, or -1 */
static int stillslot (TR *R, int pc, const State *cur) {
  int s = stillin(R, pc), b = s;
  if (s < 0 || R->nostill) return -1;
  if (cur[s] & ST_COPY) b = SRC(cur[s]);
  return TYPE(cur[b]) != TY_UNK && !(cur[b] & (ST_VIRT | ST_FNK | ST_SUM)) ? s : -1;
}

static int lower (TR *R, int n) {
  int pc = R->nodes[n].pc;
  Instruction i = R->code[pc];
  OpCode op = GET_OPCODE(i);
  int a = GETARG_A(i), b = getarg(i, POS_B, SIZE_B), d;
  Opnd x, y;
  const LClosure *g;
  R->n = n; R->pc = pc; R->pop = 0; R->selff = 0; R->upt = -1; R->isdiv = -1;
  R->into = -1; R->iscopy = R->asks = 0;
  R->nodes[n].nsucc = 0;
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
  else if ((d = stillslot(R, pc, R->cur)) >= 0) {
    R->iscopy = 1;
    return copyslot(R, a, d) && fall(R, pc + 1);
  }
  else if (R->nkept && op >= OP_SETTABUP && op <= OP_SETFIELD &&
           (R->into = stkept(R, pc)) < -1) return 0;
  if ((d = onlyway(R, pc)) != 0) return d > pc ? fall(R, d) : jumpback(R, d);
  if (R->anyvirt) {
    d = lowvirt(R, pc);
    if (d >= 0) return d;
    d = kind(R, pc, peekn);
    if (R->nv > 0 && !(op == OP_MOVE || R->inl[pc] || d == P_RET || d == P_SETMT || d == P_TYPE || d == P_VARG)
        && !realargs(R, pc)) return 0;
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
      divisor(R, pc, &y);
      if (op == OP_ADD || op == OP_SUB)
        R->isdiv = indexsum(R, pc, b, GETARG_C(i), op == OP_SUB);
      if (R->into >= 0) a = R->into;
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
      if (!(AOUT(R, pc)[a] & W_NUM)) return memop(R, pc);
      if (op == OP_LOADK) opk(&x, &KT(R, pc)[GETARG_Bx(i)]);
      else { opimm(&x, GETARG_sBx(i)); if (op == OP_LOADF) x.ty = TY_FLT; }
      if ((AOUT(R, pc)[a] & W_DIV) && x.ty == TY_INT && x.i > 0)
        R->isdiv = layoutof(R, 0, (const void *)(uintptr_t)x.i, LY_INT);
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
      return op == OP_SELF ? lowself(R, pc) :
             op == OP_LEN ? lowlen(R, pc) : memop(R, pc);
  }
}

/* }====================================================== */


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
  if (x->back > 0 && !R->made) {
    Instruction i = R->code[x->tpc];
    int k = GETARG_B(i);
    if (!(t = put(R, GET_OPCODE(i) == OP_SETI ? JIT_ST_tm_grow_k : JIT_ST_tm_grow_m,
                  GETARG_A(i)))) return 0;
    t->a = (GET_OPCODE(i) == OP_SETI) ? (uint32_t)k : SLOTS(k);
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
    if (x->kind == EX_GUARD && x->hoist == 0 && x->tpc == x->gpc)
      g->slot = opndslot(R->code[x->gpc], g->slot);
    g->ty = (x->kind == EX_LOAD) ? desttype(R, x->gpc, x->slot) : 0;
    g->hoist = x->hoist; g->fslot = x->slot; g->nr = R->nr;
    g->off = (x->kind == EX_LOAD) ? gc->off : -1;
    g->at = (cx == 0) ? x->tpc : -1;
    if (x->hoist == 0 && in &&
        (op == OP_CALL || op == OP_TAILCALL || op == OP_TFORCALL)) {
      const Ctx *f = &R->ctx[in];
      int j;
      g->fn = f->p; g->here = f->nups;
      for (j = 0; j < f->nups; j++)
        if (f->ups[j].slot != f->p->upvalues[f->ups[j].b].idx) g->here = 0;
    }
    else if (x->hoist == 0 && op == OP_SELF) {
      int m;
      const LClosure *cl = methodof(R, x->gpc, &m);
      if (cl != NULL) g->fn = cl->p;
    }
    if ((x->hoist < 3 || x->hoist == 12) && x->kind != EX_LOAD) ;
    else if (in) g->nc = MMREGK(R->code[x->gpc]) ? 0 : R->ctx[in].mmnode;
    else if (op == OP_GETTABUP || op == OP_GETFIELD || SETSFIELD(R->code[x->gpc]))
      g->nc = bakedsite(R, x->gpc);
    if (g->nc && ISFUSED(R, x->gpc) && !luaJ_mutated("t2.lib.node2"))
      g->nc2 = bakedsite(R, x->gpc + 1);
    if (x->hoist == 5) {  /* (a store) */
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
  if ((R->nctx > 1 || R->nv > 0 || R->nroom > 0) && !room(R, n == 0 ? luaJ_mutated("t2.room.head")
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
      if (rr != NULL && resolveitem(R, it, *rr) == it + 1) item->size -= JIT_ARCH_JUMPSIZE;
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
    int k;
    memcpy(P, jit_stcode(st), item->size);
    if (st->csize) memcpy(cold + st->size, jit_stcode(st) + st->size, st->csize);
    for (k = 0; k < st->nrel; k++) {
      const JitReloc *rel = &jit_strel(st)[k];
      uint64_t hv = 0;
      if (rel->offset >= item->size && rel->offset < st->size) continue;
      if (rel->target == JIT_T_HOLE) {
        Ref *rr = holeref(item, rel->id);
        if (rr != NULL) {
          if (rr->kind == K_ABS) hv = item->pc0;
          else {
            int t = resolveitem(R, it, *rr);
            if (t < 0 || t >= R->nitems) { R->why = "unresolved"; goto bad; }
            hv = ADDR(code + R->items[t].off);
          }
        }
        else if (rel->id == JIT_HOLE_ENTRY)
          hv = (uint64_t)(uintptr_t)CT(R, item->t1pc)->p->jit_entry;
        else if (rel->id == JIT_HOLE_PC0 && (item->pc0 != 0 || item->baked)) hv = item->pc0;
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
  for (pc = R->h; pc < R->vn; pc++)
    if (inr(R, pc) && R->loop[pc] >= 0 && !R->inl[pc] && R->retto[pc] < 0 &&
        GET_OPCODE(R->code[pc]) == OP_FORLOOP) R->lend[R->loop[pc]] = pc;
  for (pc = R->h; pc < R->vn; pc++) {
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
  int iter = ISITER(R->code[call]), a = GETARG_A(R->code[call]) + 3 * iter, c, k, x, d;
  int self = 0, level;
  const Undo u = {R->vn, R->nctx, R->nr, R->nv};
  OpCode cop = GET_OPCODE(R->code[call]);
  int cmp = ISCMP(R->code[call]), mm = (cop != OP_CALL), nret = 0, hasloop = 0, here = R->fnhere;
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
  c = iter ? GETARG_C(R->code[call]) + 1 : mm ? 2 - set : GETARG_C(R->code[call]);
  if (R->nctx + part >= TR_MAXCTX || R->vn + q->sizecode + 5 > R->maxvn) {
    R->full = 1;
    return 0;
  }
  if (depth > 3 ||
      (isvararg(q) && (mm || part || ((q->flag & PF_VATAB) && !luaJ_mutated("t2.varg.table")))) ||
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
  /* returns */
  for (k = 0; k < q->sizecode; k++) {
    int vp = X->start + k, nr;
    Instruction o = R->code[vp];
    OpCode op = GET_OPCODE(o);
    if (ISBOOL(op) && !R->cold[vp]) {
      Instruction ret = R->code[vp + 1 + (op == OP_LFALSESKIP)];
      if ((GET_OPCODE(ret) == OP_RETURN1 ||
           (GET_OPCODE(ret) == OP_RETURN && GETARG_B(ret) == 2)) && GETARG_A(ret) == GETARG_A(o) &&
          (d = knowntest(R, call, op == OP_LOADTRUE)) != 0) {
        R->retto[vp] = d;
        if (cmp) R->code[vp] = CREATE_sJ(OP_JMP, OFFSET_sJ, 0);
        else SETARG_A(R->code[vp], a);
      }
    }
    if (cmp) continue;  /* (it must return true or false) */
    if (op == OP_RETURN0) nr = 0;
    else if (op == OP_RETURN1) nr = 1;
    else if (op == OP_RETURN && (GETARG_C(o) == 0 || va) &&  /* ('k': nothing to close) */
             GETARG_B(o) != 0) nr = GETARG_B(o) - 1;
    else continue;
    R->retto[vp] = call + 1 + (skip || (iter && nr == 0));  /* (the loop's end) */
    if (c == 1) R->code[vp] = CREATE_sJ(OP_JMP, OFFSET_sJ, 0);
    else if (nr == 0 || (R->open[call] && nr > 1)) {
      R->code[vp] = CREATE_ABCk(OP_LOADNIL, a, 0, 0, 0);
      if (!R->cold[vp] && (d = knowntest(R, call, 0)) != 0) R->retto[vp] = d;
    }
    else R->code[vp] = CREATE_ABCk(OP_MOVE, a, GETARG_A(o),
                                   nr < c - 1 ? nr : c - 1, 0);
  }
  if (X->pcall && (d = oktest(R, call)) != 0)
    for (k = 0; k < q->sizecode; k++)
      if (R->retto[X->start + k] == call + 1) R->retto[X->start + k] = d;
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
      if ((op >= OP_RETURN && op <= OP_RETURN1 && R->retto[vp] < 0) || (op == OP_TAILCALL && !R->inl[vp] &&
                              GET_OPCODE(R->code[vp]) == op) ||
          ((d = plan(R, vp)) == P_BRIDGE && !(op == OP_CALL && level && !hasloop)) ||
          (hasloop && d == P_NEWT)) goto no;
      latekey(R, vp);
      d = 1; op = GET_OPCODE(R->code[vp]);
      j = GETARG_A(R->code[vp]);
      if (op == OP_CALL && !part && !R->inl[vp] && plan(R, vp) == P_TYPE &&
          findfb(R, vp, j, 4) == NULL && (n = typetest(R, vp)) >= 0)
        R->pred[vp + 1] = (n == GETARG_k(R->code[vp + 1])) ? 2 : 1;
      if (index && op == OP_TEST && findfb(R, vp, j, 3) == NULL &&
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
      if (R->inl[vp] && ISCMP(R->code[vp]))
        { t[0] = cmpto(R, vp, 0); t[1] = cmpto(R, vp, 1); n = 2; }
      else if (R->inl[vp]) { t[0] = vp + 1 + R->ctx[R->inl[vp]].skip; n = (op != OP_TAILCALL); }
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
  X->pure = !part && nret == 1 && X->nups == 0 && GET_OPCODE(R->code[X->ret]) == OP_MOVE &&
            puremm(R, x);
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
  const TRFb *f = findfb(R, pc, a, 4);
  uint32_t nc;
  if (v == NULL || !ttistable(v) || hvalue(v)->metatable == NULL ||
      findfb(R, pc, a, 3) != NULL) return 0;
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
    if (findfb(R, pc, a, 3) != NULL) return 0;  /* (it had a bridge) */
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
      findfb(R, pc, a, 3) == NULL) {  /* 't[i]()', and no such 't' or item? */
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
      findfb(R, pc, a, 0) != NULL || findfb(R, pc, a + 1, 3) != NULL) return 0;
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
    if (!inlinefns(R, pc, depth)) {
      R->code[pc] = i; R->code[pc + 1] = next; R->open[pc] = 0;
    }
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
      (reg && (findfb(R, pc, GETARG_A(i), 4) != NULL ||
               findfb(R, pc, GETARG_A(i), 3) != NULL))) return;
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
  if (v->code) luaJ_codefree(js, v->code, v->size);
  free(v);
}

/* did a check see integers and floats by turns?  (Where nearly every entry
   failed, the type may have changed for good, as in fields that begin with
   0; where few did, there is no new version at all) */
static int byturns (const TRGuard *g) {
  return 8 * (uint64_t)g->n < 7 * (uint64_t)(g->r->nentry - g->n0);
}


/* (the version 'v' to be) what the guard 'g' saw: 'ty'.  0: nothing new */
static int learn (lua_State *L, TRVer *v, const TRGuard *g, int ty) {
  int n = g->pc;
  TRFb *f = findfact(v, g->p, g->pc, g->slot, g->hoist);
  if (f == NULL) {
    OpCode op = GET_OPCODE(g->p->code[g->pc]);
    if (g->ty != 0 && ty == g->ty && (op == OP_GETTABLE || op == OP_GETI))
      ty = findfact(v, g->p, g->pc, g->slot, 5) ? TY_ANY : FB_HASH;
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

/* a version of region 'r' to be: with the facts of the one the guard 'g'
   is in, and what 'g' saw ('ty').  Only the place that failed gets less
   typed: one type, then any number; or any value, if it saw what it expected
   (an item that is not in the array part).  So it fails a few times at most.
   (When that is any number, others that saw both types are any number, too.)
   NULL: nothing new */
static TRVer *newver (lua_State *L, const TRGuard *g, int ty) {
  int n = g ? g->v->nfb : 0, m = n + 1;
  const TRGuard *h;
  TRVer *v;
  TRFb *f;
  for (h = g ? g->v->guards : NULL; h != NULL; h = h->next) m += h->num;
  v = (TRVer *)calloc(1, sizeof(TRVer) + (size_t)m * sizeof(TRFb));
  if (v == NULL || g == NULL) return v;
  memcpy(v->fb, g->v->fb, (size_t)n * sizeof(TRFb));
  v->nfb = n; v->noidea = g->v->noidea;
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
        findfact(v, h->p, h->pc, h->slot, 0) == NULL)
      (void)learn(L, v, h, TY_NUM);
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
  R->nlayout = R->narr = R->cend = R->nkept = R->ngiven = 0; R->itemf = 0;
  R->alias = aliases(R);
  R->nr -= R->nroom; R->nroom = 0;
  memset(R->gone, 0, (size_t)R->maxvn * sizeof(Facts));
  memset(R->want, 0, (size_t)R->maxvn * sizeof(Facts));
  memset(R->wantk, 0, (size_t)R->maxvn * sizeof(unsigned));
  R->weight = (unsigned *)tmem(R, nb * sizeof(unsigned));
  if (R->weight == NULL) return 0;
  R->memo = (TRMemo *)tmem(R, MEMO * sizeof(TRMemo));  /* (the code is complete) */
  if ((wr = (short (*)[2])tmem(R, (size_t)R->maxvn * sizeof(*wr))) == NULL) return 0;
  for (pc = R->h; pc < R->vn; pc++)
    if (inr(R, pc)) {
      wrslots_(R, pc, &lo, &hi); wr[pc][0] = (short)lo; wr[pc][1] = (short)hi;
    }
  R->wr = wr;
  for (pc = R->h; pc < R->vn; pc++)
    if (inr(R, pc)) R->plan[pc] = (unsigned char)plan(R, pc);
  weights(R);
  loops(R);
  for (pc = R->h; pc < R->vn; pc++)  /* (see 'items') */
    if (inr(R, pc) && GET_OPCODE(R->code[pc]) == OP_GETTABLE && R->loop[pc] >= 0 &&
        R->lend[R->loop[pc]] != 0 && (R->r->fun || R->loop[pc] != R->h)) R->narr = NARR;
  R->bitop = R->bidep = 0;
  for (pc = R->h; pc < R->vn; pc++) {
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
  if (!values(R)) return 0;
  ant(R);
  antcarry(R);
  return liveness(R);
}

/* the first nodes */
static int firstnodes (TR *R) {
  memset(R->nodeof, -1, (size_t)R->nb * TR_PCNODES * sizeof(int));
  R->nnodes = R->nmore = R->again = 0;
  memset(R->seen, 0, sizeof(R->seen));  /* ('st' 0: none) */
  if (newnode(R, R->h, 0, 0) < 0) return 0;
  R->nodes[0].dirty = 2;  /* all in memory, unknown */
  given(R, 0, R->nodes[0].facts, 1);
  if (R->at > R->h) {
    if ((R->xn = newnode(R, R->at, 0, 0)) < 0) return 0;
    R->nodes[R->xn].dirty = 2;
    given(R, R->xn, R->nodes[R->xn].facts, 1);
  }
  if (R->nctx > 1 || R->nv > 0 || R->nroom > 0) IN(R, 0)[ROOM(R)] = IN(R, R->xn)[ROOM(R)] = ST_ROOM;
  return 1;
}

/* the array 'f' for each instruction, inlined ones too: 'n' items, all 0 */
#define PERPC(f,n)  \
	(R->f = (__typeof__(R->f))tmem(R, (size_t)R->maxvn * (n) * sizeof(*R->f)))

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
  if ((R->v = newver(L, g, ty)) == NULL) return NULL;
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
  if (R->e - R->h + 1 > TR_MAXPC || R->ns < 1 || R->ns > 250) { R->why = "too large"; goto done; }
  if (r->owner->work >= T2_MAXWORK && !luaJ_mutated("t2.work")) { R->why = "too many regions"; goto done; }
  r->owner->work += (uint32_t)p->sizecode;
  R->maxvn = p->sizecode + 2 + TR_MAXINL;
 fresh:
  PERPC(code, 1); PERPC(ctxof, 1); PERPC(retto, 1); PERPC(inl, 1); PERPC(cst, 1);
  PERPC(cfn, 1); PERPC(open, 1); PERPC(cold, 1); PERPC(ipair, 1); PERPC(pred, 1);
  for (pc = 1; pc < NBUILTIN; pc++)
    R->fns[pc] = luaJ_libfn(builtins[pc].lib, builtins[pc].name);
  R->nctx = 1; R->nr = p->maxstacksize; R->nv = 0;
  R->ctx[0].p = p; R->ctx[0].cl = R->cl; R->ctx[0].n = p->sizecode;
  R->ctx[0].pi = luaJ_t1select(p);
  if (R->why != NULL) goto done;
  memcpy(R->code, p->code, (size_t)p->sizecode * sizeof(Instruction));
  R->code[p->sizecode] = R->code[p->sizecode + 1] = CREATE_sJ(OP_JMP, OFFSET_sJ, 0);
  memset(R->retto, -1, (size_t)R->maxvn * sizeof(int));
  memset(R->cst, 0xff, (size_t)R->maxvn * sizeof(short));  /* JIT_ST_NONE */
  R->vn = p->sizecode + 2;
  for (pc = R->h; pc <= R->e; pc++) R->cold[pc] = (unsigned char)never(R, pc);
  prepare(R, R->h, R->e + 1, 0);
  inlineall(R, R->full);
  if (R->full) goto fresh;
  vslots(R);
  R->maxvn = R->vn; R->nb = R->vn - R->h;  /* (the code is complete) */
  PERPC(plan, 1); PERPC(same, 1); PERPC(lw, 4); PERPC(loop, 1); PERPC(lend, 1);
  PERPC(lback, 1); PERPC(lhead, 1); PERPC(want, 1); PERPC(wantk, 1); PERPC(gone, 1);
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
      if (R->more == 2) { R->more = 0; goto again; }
      if (R->more) { R->more = 0; R->again = 1; continue; }
      moregiven(R);
    } while (R->again);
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
    if (first) r->entry = code;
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

/* does the table of the store of 'g' have the key at its node, with a number? */
static int numthere (CallInfo *ci, const TRGuard *g) {
  Instruction i = g->p->code[g->pc];
  const TValue *t = s2v(ci->func.p + 1 + g->fslot), *v;
  uint32_t nc;
  return GET_OPCODE(i) == OP_SETFIELD && ttistable(t) &&
         (v = nodeof(hvalue(t), gcvalue(&g->p->k[GETARG_B(i)]), &nc)) != NULL &&
         nc == g->nc && tagtype(v);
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

/* a type guard failed (all registers are in their slots; what was inlined
   has no frame yet): when it keeps failing, make a version for what it saw */
void *luaJ_h_trdeopt (lua_State *L, CallInfo *ci, TRGuard *g) {
  JitT2Ref *r = g->r;
  int ty;
  r->ndeopt++;
  if (g->n == 0) g->n0 = r->nentry;
  if (g->tried) return NULL;
  if (g->n++ == luaJ_threshold(L, 1) && g->hoist == 0) {
    ty = seentype(ci, g);
    g->num = ((ty == TY_INT || ty == TY_FLT) && ty != g->ty);
  }
  if (g->n < luaJ_threshold(L, 1) * (uint64_t)(r->nver < 3 ? r->nver : 3) *
             g->v->size / 2048 ||  /* (3: loops with many facts to learn get there sooner) */
      g->n * 32 < r->nentry ||
      r->state != T2S_ON || (r->size >= T2_MAXCODE &&
                             !luaJ_mutated("t2.ver.cap"))) return NULL;
  g->tried = 1;
  ty = (g->hoist && !luaJ_mutated("t2.fb.nohoist")) ? FB_NOHOIST - 1 + g->hoist :
       seentype(ci, g);
  if ((g->hoist == 4 && numthere(ci, g)) ||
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
