/*
** $Id: ljit_v.h $
** Copy-and-patch JIT, tier 2: the region compiler
** See Copyright Notice in lua.h
**
** It compiles a region: a loop, or a function's body, with the Lua functions that it
** can inline.
**
** The data: one flat table 'ir' of numbered values, checks and stores.  Each has
** an operation, a type and operands, which are numbers of others.  A slot of Lua
** is only a name: the state maps it to the number of its value.
** The algorithm: 'vscan' looks at the bytecode of a function (loops, what they
** write, what is read later).  'vbuild' goes over it once, and at a call of a Lua
** function over that one's code ('VFrame', ljit_v_call.c), and makes each value by
** 'vemit', which folds it, finds an equal one that was made before, or else puts it
** before the outermost loop that changes nothing of it.  'vneeds' goes back over the table:
** what is used, how long and how often.  'vregs' gives registers, and 'vcode'
** writes the code.
** What makes this simple:
** - memory is of some kinds ('VK_*'), each with a version, which a store of that kind
**   changes: a loaded value, or a check of a type, a size or a layout, holds as long
**   as the version is the same.  Most stores find a value of the same type, and so
**   change no type: then checks hold in the whole region, and go before its loops.
** - the slots in memory keep what they had at the region's entry; an exit stores
**   what changed ('VSnap').  It may go back to an earlier instruction, up to the
**   last store: so many checks share one exit.
** - a value whose type changes in the first turn of a loop, as a sum from 0 on:
**   the table is cut back to the loop's start, and the first turn comes apart.
**
** The files (ljit_v.c includes the others):
** ljit_v.c         a region from its bytecode to its code
** ljit_v_learn.c   versions of a region: what types to expect, and what failed checks teach
** ljit_v_scan.c    what the bytecode of a region reads, writes and jumps to
** ljit_v_ir.c      the table of values: how one is made, folded, found again and placed
** ljit_v_table.c   arrays, fields and upvalues
** ljit_v_obj.c     tables that are not made
** ljit_v_lib.c     library functions
** ljit_v_call.c    calls
** ljit_v_loop.c    loops, and where ways meet
** ljit_v_lower.c   from bytecode to values
** ljit_v_regs.c    what values are needed, and their registers
** ljit_v_code.c    from values to items of code
** ljit_v_link.c    items of code, and their machine code
** ljit_v_ops.h     the operations of the table
** ljit_v_test.c    test builds only: what the compiler believes is checked when the
**                  code runs, and checks fail on purpose
*/

#ifndef ljit_v_h
#define ljit_v_h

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

/* ljit_v.c includes the files of the compiler: they are one object, and all in them is static */
#define V_FUNC	static

#if defined(LUAJ_T2CHECK) || defined(LUAI_ASSERT)
#define TR_CHECK
#endif

/* types of values: an integer, a float, a table, an integer or a float (VO_NUM); a pointer
   or, of a boolean, 0 or 1 in an integer register; nil is nowhere */
enum { TY_INT = 1, TY_FLT, TY_TAB, TY_MIX, TY_STR, TY_FN, TY_CFN, TY_CCL, TY_UD, TY_LUD, TY_TH,
  TY_POS, TY_BOOL, TY_NIL,  /* TY_POS: a node of a table; the slot has nil */
  TY_OPT,  /* one of the first three types, or nil (VO_OPT) */
  TY_OBJ,  /* a table that is not made (ljit_v_obj.c) */
  TY_WAYS = TY_OPT + TY_TAB + 1 };  /* another one on each way that led here (VO_ANY), or
               each time (VO_SLOTA); TY_OPT + a type: a field's in 'vanyfield' */

/* their tags; those from VEITHER on: with bit 4, which both variants may have */
static const unsigned char vtags[] = {0, LUA_VNUMINT, LUA_VNUMFLT, ctb(LUA_VTABLE), LUA_VNUMFLT,
  ctb(LUA_VLNGSTR), ctb(LUA_VLCL), LUA_VLCF, ctb(LUA_VCCL), ctb(LUA_VUSERDATA),
  LUA_VLIGHTUSERDATA, ctb(LUA_VTHREAD), LUA_VNIL, LUA_VTRUE, LUA_VEMPTY};

#define VEITHER(ty)	((ty) == TY_MIX || (ty) == TY_STR || (ty) >= TY_BOOL)

#define ISCR	5	/* the scratch register of integers: for the items of one
			   instruction, up to a call */

/* where a check is, and so what a failed one teaches: the same in all versions and
   regions.  part: the register of that function before the instruction 'pc' (-1: the
   function itself), or: */
#define AT_VALUE	(-2)	/* what the instruction does or gives */
#define AT_OPERAND	(-3)	/* the type of its operand that had several */
#define AT_WAY		(-4)	/* no check: a rare way to there */
typedef struct TRSite { const Instruction *pc; int part; } TRSite;

/* a check: 'failed' of a fact gets the bit of what it expected: */
#define FAILED_OTHER	1	/* no number; or it has no type */
#define FAILED_INT	(1 << TY_INT)
#define FAILED_FLT	(1 << TY_FLT)
#define FAILED_NUM	8	/* a number of either type, or one of several types */
#define FAILED_TYPE	(FAILED_OTHER | FAILED_NUM)
#define FAILED_PLACE	32	/* a field where it was seen; an item that exists */
#define FAILED_EARLY	128	/* all items of a loop, before it; a layout */
/* or, when that was known: */
#define FAILED_AGAIN	16
#define FAILED_STUCK	64	/* nothing that was tried helped */
typedef struct TRCheck {
  TRSite at;
  short slot;          /* in the region's frame: what is there then had another type;
                          or -1 */
  unsigned char expected;  /* the bit */
  unsigned char ty;    /* of a slot: the type that it did not have, or 0 */
} TRCheck;

/* what checks at one site have taught */
typedef struct TRFact {
  TRSite at;
  const Proto *callee; /* the CALL there was once of this one (a fact of its own
                          for each; only compared); else NULL */
  int ncallee;         /* how often that was new */
  int failed;          /* the bits above */
  uint32_t tag;        /* 0x100 and the tag that was there last, or 0 */
  int types;           /* the types that it had, or that a slot did not have */
} TRFact;

#define MAXCALLEE	4	/* functions to choose among at a CALL */
#define MAXFAILED	12
#define MAXSEEN	32	/* (the last one is for all others: NEVERSEEN) */

/* one compiled version of a region */
typedef struct TRVer {
  struct TRVer *next;
  unsigned char *code;
  size_t size;
  struct TRGuard *guards;
  struct VTpl *tpls;
  TRCheck *checks; int ncheck, maxcheck;  /* those of its exits */
  int nseen;
  unsigned long seen[MAXSEEN];  /* 'luaJ_changes' when all that leads to a
                                   method was looked at */
  int nfailed;
  struct { int check, tag, n; } failed[MAXFAILED];  /* which ones, with what tag last,
                                   and how often */
  int nfact;
  TRFact fact[1];      /* [nfact]: what it was compiled with */
} TRVer;

/* a way out where the region may learn */
typedef struct TRGuard {
  struct TRGuard *next;
  JitT2Ref *r;
  TRVer *v;
  const Instruction *pc;  /* where tier 1 goes on */
  int fslot, slot;     /* its frame in the region's: where the slots of the running
                          function begin, and R[0] of that of 'pc' from there */
  int tried;
  uint32_t n;          /* failures */
} TRGuard;

/* code references: 'v' is a stub (of a block), an exit or an item */
enum { K_NEXT, K_STUB, K_EXIT, K_ITEM, K_ABS };

typedef struct Ref { int kind; int v; } Ref;

/* values of holes: a pointer, a number of slots, upvalue 'n' of a closure */
#define ADDR(p)		((uint64_t)(uintptr_t)(p))

#define SLOTS(n)	((uint32_t)(n) * (uint32_t)sizeof(StackValue))
#define UPVOFF(n)  \
  ((uint32_t)(offsetof(LClosure, upvals) + (size_t)(n) * sizeof(UpVal *)))

/* one copy of a template, and the values of its holes */
typedef struct Item {
  int st;
  Ref cont, target, x0, skip, xt, post, x1, x2;
  uint32_t ra, rb, a;
  uint32_t uvb, cs;    /* uvb: UPVOFF */
  uint32_t ko;
  int kc;              /* index in the pool, or -1 */
  uint64_t pc0, pc1;
  const Proto *t1;     /* the other values are those of tier 1 at 't1pc' of it */
  int t1pc;
  int baked;           /* 1: node 0 is in the code, 2: all three are */
  struct { uint32_t off, lsz; } bn[3];  /* holes B and C, A and K, BX and AX */
  uint32_t off, size, coff;  /* its place in the code; 'coff': of its cold part */
  int srcpc;           /* the instruction it is for */
  int role;            /* 0 in line, 1 begins a chain of blocks, 2 exit */
} Item;

typedef struct Exit {
  int kind, pc;
  int snap;            /* its 'VSnap' */
  int pushed, item;
  int room;            /* for a lack of CallInfos or stack slots, maybe (NEEDROOM) */
  int check;           /* that comes here, of the version's, or -1 */
  int due;             /* a collection may be due */
} Exit;

enum { EX_T1, EX_INTERP, EX_GUARD };
#define TR_MAXFN	40
typedef struct TRChunk { struct TRChunk *next; size_t size; } TRChunk;

typedef struct TR {
  lua_State *L;
  Proto *p; LClosure *cl; StkId base;  /* the running function, and its frame */
  JitT2Ref *ref; TRVer *ver;
  int head, end;
  const Proto *fn[TR_MAXFN]; int nfn;  /* functions whose code is in the region */
  int usesci;          /* a value is in the register of 'ci' */
  int pc, role, pop;   /* of the items emitted now; the frame pushed */
  Item *items; int nitems, maxitems;
  Exit *exits; int nexits, maxexits;
  int *stubs; int nstubs;  /* the first item of each block, or -1 */
  uint64_t *pool; int npool, maxpool;  /* constants, before the code */
  TRChunk *mem;        /* chunks to free, the largest first */
  char *top; size_t left;  /* free space of the last one */
  const char *why;     /* it fails for this reason, or NULL */
} TR;

#define fail(R,msg)	((R)->why = (msg), 0)
#define GROW(R,arr,n,max,T,none)  \
  { if ((n) >= (max)) {  \
      int k_ = (max) ? 2 * (max) : 128;  \
      T *a_ = (T *)realloc((arr), (size_t)k_ * sizeof(T));  \
      if (a_ == NULL) { (R)->why = "out of memory"; return none; }  \
      (arr) = a_; (max) = k_; } }

/*
** The node of a key: its offset << 8 | lsizenode of the table, as in the inline
** caches; or 0: there is none.  0 there is node 0 of a table with one node; that is
** ONENODE here, a bit that no node has, which 'BARE' takes off
*/
#define ONENODE	(1u << 8)

#define BARE(nc)	((nc) & ~ONENODE)
typedef unsigned short VR;  /* the number of a value */
#define VMAXIR	4000
#define VMAXBL	500
#define VMAXLOOP	32
#define VSLOTS	60	/* of a frame */
#define VFLD	124	/* names below: slots of all frames; from it on: fields of objects */
#define VNAMES	220
#define VMAXOB	60
#define VMAXFR	64	/* frames */
#define VMAXPEND	100
#define VMAXSN	800
#define VMAXER	200
#define VMAXSE	6000
#define VMAXSPARE	64	/* slots of VO_ANY */
#define VDEAD	0xffff	/* a slot that is not read any more */
#define VLAZY	0x8000	/* | loop: its value there, not asked for yet */
#define VOPENMEM	0xffff	/* the end of open values is only in L->top */

enum {
#define OP(name,...)	VO_##name,
#include "ljit_v_ops.h"
#undef OP
  VO_MAX };

/* what an operation is, which of its operands are values, and its template ('ljit_v_ops.h') */
enum { V_DO, V_VAL = 1, V_CHK = 2, V_PUT = 4, V_EXIT = 8, V_WORLD = 16,
  V_RAND = V_VAL | V_WORLD };
enum { U_AB = 3, U_AC = 5, U_ABC = 7, U_ACD = 13, U_ABCD = 15 };
enum { H_K = 1, H_SLOT = 2, H_TAG = 4, H_KTAG = 8, H_MEMA = 16, H_MEMB = 32, H_WHY = 64,
  H_T1 = 128, H_A5 = 256, H_B5 = 512, H_C5 = 1024, H_IN5 = 2048,
  H_OUT = 4096 };
static const struct { const char *st; unsigned char what, uses; short holes; } vopinfo[] = {
#define OPINFO(what,uses,st,holes,...)	{st, what, uses, holes},
#define OP(name,...)	OPINFO(__VA_ARGS__, NULL, 0, 0)
#include "ljit_v_ops.h"
#undef OP
};

#define VISEFF(op)	(vopinfo[op].what & (V_PUT | V_WORLD))
#define VISCHK(op)	(vopinfo[op].what & V_CHK)
#define VHASX(op)	(vopinfo[op].what & (V_CHK | V_EXIT))  /* with an exit */
enum { VC_LT, VC_LE, VC_EQ };
enum { VT_FALL, VT_CMP, VT_LOOP, VT_EXIT, VT_T1, VT_LAST };

enum { VG_DECIDED = 1, VG_LEARNED };  /* something depends on it; or it is no guess */

typedef struct VIns {
  unsigned char op, ty;
  unsigned char exact; /* a float that stands for an integer has to be the same: a check
                          (2: with what its exit needs) */
  unsigned char guess; /* of a type that is guessed (VGUESSED): 0: still open, or VG_* */
  unsigned char moved; /* of a table: so many of its keys were not where they were seen
                          (VO_LITTER: the loop counts its turns) */
  VR a, b, c, d;       /* operands: see ljit_v_ops.h */
  VR exit;             /* where a check goes that fails ('VSnap') */
  VR mem;              /* of what depends on memory: the store or marker before it */
  VR prev, next;       /* one with this operation; in its block */
  VR block;
  int k;
  int from;            /* of a check: see 'vcheckof' */
} VIns;

typedef struct VBlock {
  VR idom, loop, depth, deep;  /* depth: of idom; deep: loops around it, one less
                                  where not each turn comes */
  VR era;
  VR phi, last, first; /* its instructions */
  VR snap;             /* of what is put here later; VT_EXIT: its exit */
  VR store, before, osnap;  /* its first store, what is before it, and the exit
                               that is good there */
  VR succ[2], pred[2];
  unsigned char term, kind;  /* kind: of the exit */
  unsigned char np, likely;  /* number of 'pred'; which of 'succ' comes next */
  unsigned char cut;   /* 'vcut' takes some of it away */
} VBlock;

typedef struct VState {
  VR s[VNAMES], v[64]; /* values of names; versions of kinds of memory */
  VR block, snap;      /* snap: an exit that is good from here on, or 0 */
  VR open;             /* what an open call or '...' left ends before this slot, or 0:
                          the next instruction takes it */
  VR era;
} VState;

/* From one VO_T1 to the next, or two ways that met: only here do values stay in
   registers.  All slots are in memory at its start (a name that is 0 still is) and
   do not change there before its end */
typedef struct VEra {
  VR block, snap, up;  /* its first block and exit; the one before it */
  VR from;             /* its values begin here */
  int call, depth;     /* after a VO_T1; how many frames are in each other */
  uint64_t bare;       /* its slots of 'vspills' that get values without a tag */
  VR old[VFLD];        /* what slots had before (0: see 'up'), VDEAD: new ones */
} VEra;

typedef struct VLoop {
  int head, end, a;    /* pcs; a: of a counted loop: its slots, else -1 */
  int run;             /* over 'ipairs': the type of the items, else 0 */
  int left;            /* it may end before the last turn */
  int mem;             /* with a VO_T1: each turn begins with all in memory */
  VR pre, first, last, outer;  /* blocks */
  VR index, counter, init, count, tab;  /* tab: over 'ipairs': the table */
  VR mark;             /* the version of the memory that it writes, at its start */
  int step;
  int frame;           /* its frame */
  uint64_t set, up, kill;  /* it writes: slots of its frame, of the region's
                              function by upvalues, kinds of memory */
  VState in;
  VR phiof[VNAMES], start[VNAMES];  /* start: of its turns */
  unsigned char slots[VNAMES]; int nphi;
  int nir, nblocks, nsnaps, nsnapslots, nconsts, npend, nframes, nobjs, nobnames, neras, nloops,
      room, tmp;       /* the sizes of all tables before it */
} VLoop;

typedef struct VSnap { int frame, pc, at, n; int x, open; } VSnap;
typedef struct VSlot { VR s, v; } VSlot;
typedef struct VPend { int frame, pc, cold; VState st; } VPend;

/* what 'vscan' finds out about the pcs head to end of a function: [pc - head] */
typedef struct VScan {
  const Proto *p; int head, end;
  uint64_t *live;      /* registers that are read later */
  uint64_t *set, *up, *kill;  /* of the loop from here, see 'VLoop' */
  unsigned char *nlocal;  /* 'vnlocal' */
  int *lend;           /* the last instruction of the loop from here: other jumps
                          back go to that jump */
} VScan;

typedef struct VObField {  /* its key (NULL: the integer 'i'; VMT: its metatable) */
  const TString *key; lua_Integer i;
  unsigned char name;  /* its value is that of this name */
} VObField;

typedef struct VOb {   /* an object */
  const JitTpl *tpl;   /* of its constructor */
  int bare;            /* a key of that got nil: others may be at other places */
  int n, loop;         /* n: of keys; loop: it stands for those of all turns */
  VR from;             /* of which it is a copy */
  VObField f[VMAXKEYS];
} VOb;

typedef struct VHeld { unsigned char on[VNAMES], n[VMAXOB]; } VHeld;

/* the first turn of a loop, compiled apart from the others */
enum {
  PEEL_NONE, PEEL_NOW,  /* it is wanted, or being compiled */
  PEEL_DONE,
  PEEL_CALL  /* the first call of a generic loop, before its first turn */
};

/* what 'vbuild' found out about the loop from a pc */
typedef struct VSeen {
  unsigned char *want; /* [slot]: what else than its type at the start it has to hold
                          ('vjoin'); NULL: nothing */
  VR count, ver, tver;  /* over 'ipairs': its count, all tags and those of the type of
                           its items then */
  VR world, nodes;     /* over 'next': the version of VK_KEYS at its last step, and
                          where the nodes of the table are */
#define VREAL	255
  unsigned char alt;   /* the functions that a CALL did not find so far ('vchoose'), or
                          VREAL: it is made */
  unsigned char run;
  unsigned char each;  /* over 'ipairs': 1: the items have any type ('veach') */
  unsigned char peel;  /* PEEL_* */
} VSeen;

/* a function whose code is in the region: 0: its own; others: inlined at a call */
typedef struct VFrame {
  const VScan *scan;
  const Instruction *code;
  int off;             /* the slot of its R[0] */
  int parent, callpc;  /* the frame, and the call there, to which it returns */
  int back, backpc;    /* after its code 'vbuild' goes on after this: the same, but
                          for a tail call */
  int depth, tail;     /* tail: it was entered by a tail call */
  int mm;              /* called by an instruction that is no call */
  int cm;              /* a '__call' of what is called, which is its first argument */
  int pcall;           /* 1: 'pcall' calls it, 2: something in what that calls */
  int self;            /* its function is the region's own closure */
  int result, want;    /* the slot for its results, and how many, or -1: all */
  int nextra;          /* of one with '...': so many slots before it have its function
                          and arguments, as the call left them */
  const LClosure *cl;  /* one that was seen there */
  VR guard;            /* the check that it is this function, or what is in the block after the
                          choice of it among several, or 0 */
  unsigned char *way;  /* only its ways to a return without an effect are inlined: where
                          they go on ('vshortway'); or NULL */
  VR *in; int nargs;   /* then: the function and arguments of the call */
  struct VSeen *seen;  /* [pc - head] */
} VFrame;

typedef struct VC {
  TR *R;
  VIns *ir; int nir;
  void **example;      /* [nir] of a pointer: the object that was seen there; of a
                          number in an outer variable: the variable */
  unsigned char *itemty;  /* [nir] of a table: the type of an item that was stored; of
                          VO_LEN: it may look for the length */
  struct { VR t, b; lua_Integer k; int ty; } read;  /* the item that was read last */
  uint64_t *consts; int nconsts;  /* constants */
  VBlock *blocks; int nblocks;
  VLoop *loops; int nloops;  /* (0: the last instruction of the region's function) */
  VEra *eras; int neras;  /* (the last one) */
  VSnap *snaps; int nsnaps;
  VSlot *snapslots; int nsnapslots;
  VPend *pend; int npend;
  VScan scans[VMAXFR]; int nscans;
  VFrame frames[VMAXFR]; int nframes, frame, pc;  /* where 'vbuild' is */
  VOb *objs; int nobjs, nobnames;  /* objects; names */
  int maxob;           /* the most slots that an exit needs to make objects */
  VR bad;              /* see 'vobclose' */
  int deep;            /* 'vnamed' in itself */
  int top;             /* the slots of all frames */
  int level;           /* is a function inlined in itself? */
  int room, mm;        /* the slots that stock Lua would ask for; is a metamethod inlined? */
  int alias;           /* 'valiases' */
  int redo;            /* a loop to begin again: it changes more than was known */
  unsigned char *tier1;  /* [pc - head] of the region's function: is a VO_T1 */
  int refused;         /* the last instruction needs one */
  int full;            /* no more room in one of the tables: nothing else helps */
  VR chain[VO_MAX];
  VState st; int dead;
  int loop;            /* the loop */
  uint64_t written;    /* slots */
  struct { const void *key; int types; } names[32];  /* 'vnametypes' */
  int calltop;         /* where the arguments of all calls of C functions end */
  int nargs;           /* the most of a VO_FAST */
  /* what follows is [nir], and used by 'vneeds' and 'vregs' */
  unsigned char *need; /* 1: only in exits; 2: in the code */
  int *pos, *end;      /* where it is made, and used last */
  int *turn;           /* where a turn of its loop uses it last (of a phi) */
  int *bpos;           /* [nblocks] the end of a block */
  unsigned *weight;    /* how often it is used */
  VR *iv;              /* of a load or store: the index whose count it may take ('vlasts') */
  VR *hint;            /* a value that would like the same register */
  short *loc;          /* its register, or the slot in memory -1 - loc, or none */
  int tmp;             /* spare slots after the frames: one of VO_GET, and of VO_ANY */
  int nspill, fewregs;  /* fewregs: register 7 (2: and 6) is for values in memory */
} VC;

/*
** Short names, where 'V' is the compiler.  Instructions of Lua:
*/
#define VF	(&V->frames[V->frame])  /* the frame of the instruction that is compiled */
#define VFUNC(F)	((F)->off - (F)->nextra - 1)  /* the slot of its function: before its R[0]
				   are its extra arguments */
#define FORPREPTO(pc,i)	((pc) + GETARG_Bx(i) + 2)
#define VISMMBIN(op)	((op) >= OP_MMBIN && (op) <= OP_MMBINK)
#define VISCMP(op)	((op) >= OP_EQ && (op) <= OP_TESTSET)
#define VISLAST(op)	((op) >= OP_TAILCALL && (op) <= OP_RETURN1)
#define VFROM(a)	(~(uint64_t)0 << (a))  /* register a and all after it */
#define VBIT(s)	((uint64_t)1 << (s))
#define VMAXDEPTH	4	/* (tr_room_4) */

/*
** What a value is
*/
#define VI(r)	(&V->ir[r])
#define ISK(r)	(VI(r)->op == VO_K)
#define KINT(r)	((lua_Integer)V->consts[VI(r)->k])
#define ISNUMTY(ty)	((ty) == TY_INT || (ty) == TY_FLT)
#define ISPTR(ty)	((ty) == TY_TAB || ((ty) >= TY_STR && (ty) < TY_BOOL))
#define ISNUM(r)	(VI(r)->ty <= TY_FLT || VI(r)->ty == TY_MIX)
#define VISFLT(r)	(VI(r)->ty == TY_FLT)
#define ISTAB(r)	vistab(V, r)

/* may the value 'r' be nil?  Then a metamethod may count, and the key may be none */
#define VMAYNIL(r)	(VI(r)->ty == TY_NIL ||  \
	((VI(r)->ty == TY_WAYS || VI(r)->ty == TY_OPT) && !luaJ_mutated("t2.obj.maynil")))

/* The type of a slot after a VO_T1 is a guess, from what an earlier turn left there, and
   so may be that of a VO_TMP.  Until something depends on it, an operation that wants
   another one may set it */
#define VGUESSED(r)	(VI(r)->op == VO_SLOT || VI(r)->op == VO_TMP)
#define VDECIDED(r)	((void)(VGUESSED(r) && (VI(r)->guess = VG_DECIDED)))

/* objects: tables that are not made */
#define VISOBJ(r)  \
	((r) != 0 && (r) != VDEAD && !((r) & VLAZY) && VI(r)->ty == TY_OBJ)
#define OB(r)	(&V->objs[VI(r)->k])
static const char vmt = 0;
#define VMT	((const TString *)&vmt)  /* the 'key' of its metatable */

/* a table made by 'vcopylist' */
#define VISCOPY(r)	(VI(r)->op == VO_FAST && VI(r)->ty == TY_TAB)

/*
** Slots, and their values in the current state
*/
#define VNEXT(s)	((s) + 1 == V->top ? VFLD : (s) + 1)  /* the name after 's' that is used */
#define RDS(s)	vread(V, &V->st, s)
#define RDW(a)	RDS(VF->off + (a))	/* register 'a' of the frame */
#define RDO(a)	vnotany(V, VF->off + (a))	/* the same, but no TY_WAYS */
#define RD(a)	vsome(V, RDO(a))	/* the same, and no nil if it is a VO_OPT */

/* what a slot gets, instead of a value: */
#define VTAGOF	0x1000	/* | slot: the tag of the number stored there before as a float */
#define VISOF	0x2000	/* | slot: 0 if the value stored there before is a nil */
#define VSPARE	0x4000	/* | that of the slots after the frames */
#define VS_OBJ	0xffff	/* (in an exit) what follows is an object to make */

/* of a value of two parts: what the second one is for its slot */
#define VRAW	1	/* k of a VO_GET by name: without metatables */
#define VPAIR(r)	(VI(r)->ty == TY_MIX ? VTAGOF : VI(r)->ty == TY_OPT ? VISOF : 0)

/* the spare slot of 'i', a VO_ANY or VO_SLOTA; the slot that the VO_TMP 'i' reads */
#define VSPARED(i)	((i)->op == VO_ANY ? (i)->k : (int)(i)->d)
#define VTMPAT(V,i)	\
	((V)->top + (VI((i)->a)->ty == TY_WAYS ? VSPARED(VI((i)->a)) :  \
	             (i)->op != VO_TMPIS && (i)->k >> 2 ? (V)->nspill + ((i)->k >> 2) - 1 : 0))

/*
** Memory, by kinds: a store changes the version of its kind, and a load names the
** version that it reads
*/
enum {
  VK_WORLD = 6,        /* after items and upvalues, three of each: integers, floats, all
                          else.  Addresses, sizes, layouts and metatables */
  VK_TAGINT, VK_TAGFLT,  /* tags of items and fields, by what they say.  One that changes
                          changes the kind of what it was, and VK_TAGS */
  VK_NUM,              /* items that are numbers of either type */
  VK_TAGS,             /* any tag; the lengths of tables */
  VK_ARR,              /* addresses of arrays */
  VK_OTHER,            /* tags of other types, and of numbers of either type */
  VK_KEYS,             /* which nodes of tables have values */
  VK_UPNUM,            /* upvalues that are numbers of either type */
  VK_UPTAG,            /* tags of upvalues */
  VK_UPAT,             /* where upvalues are: nothing in an era changes it */
  VK_FIELD0            /* fields, by name */
};
#define VK_ITEM(ty)	(((ty) > TY_FLT ? TY_TAB : (ty)) - 1)
#define VK_UPV(ty)	(3 + VK_ITEM(ty))
#define VK_TAG(ty)	((ty) == TY_INT ? VK_TAGINT : (ty) == TY_FLT ? VK_TAGFLT :  \
	 (ty) == TY_NIL ? VK_TAGS : VK_OTHER)
#define VK_FIELD(k)	(VK_FIELD0 + (int)((k)->hash % (64 - VK_FIELD0)))
#define VISUP(m)	((m) == VK_UPNUM || ((m) >= VK_UPV(TY_INT) && (m) <= VK_UPV(TY_TAB)))

/* a place in memory that has a value of Lua: an item, a field, an upvalue */
typedef struct VPlace {
  VR base, index;
  int off;             /* the value is at base + 8 * -index + off */
  int tagoff;          /* its tag at base + index + tagoff */
  int kind;            /* VP_*; of the others the kind of their memory (VK_*) */
  const TValue *seen;  /* what was there, or NULL */
  VR guard;            /* the check that what is there may be read, or 0 */
} VPlace;

enum { VP_ITEM = -1, VP_UPV = -2 };

#define VFIELD	(1 << 28)  /* k of a VO_ITEMN and so on: a field, and its offset (indices are
			      smaller) */
#define VALLK(k,step)	((step) * 256 + (k) + 127)	/* of a VO_ALL: -127 <= k <= 128 */

/*
** Making values: 'vemit', where a value or check that needs an earlier check to be safe
** names it as its 'guard': it is not put before that
*/
#define PUREG(op,ty,a,b,k,guard)	vemit(V, op, ty, a, b, 0, k, -1, guard)
#define PURE(op,ty,a,b,k)	PUREG(op, ty, a, b, k, 0)  /* it never changes */

/* what is so as long as no table changes its layout, size or metatable; or a tag */
#define WORLDG(op,ty,a,b,k,guard)	vemit(V, op, ty, a, b, 0, k, VK_WORLD, guard)
#define WORLD(op,ty,a,b,k)	WORLDG(op, ty, a, b, k, 0)
#define TAGGED(op,ty,a,b,k)	vemit(V, op, ty, a, b, 0, k, VK_TAGS, 0)
#define ARRAYOF(t)  \
	vemit(V, VO_PTR, TY_TAB, t, 0, 0, (int)offsetof(Table, array), VK_ARR, 0)

#define vkbool(V,b)	vconstbits(V, TY_BOOL, (uint64_t)(b))
#define VEVENT(V,e)	(G((V)->R->L)->tmname[e])  /* its name */
#define VISEVENT(key)	(getshrstr(key)[0] == '_' && getshrstr(key)[1] == '_')

/* the value 'v' of any type is no nil (a check) */
#define vnotnil(V,v)	PURE(VO_NZ, 0, PURE(VO_TMPI, TY_INT, v, 0, 0), 0, 0)

/* 'r' is what 'vemit' gives, and 'how' it came by that: the same operation before, a store,
   a new one before a loop, or here.  Test builds check it in the region (ljit_v_test.c) */
enum { VCSAME = 1, VCSTORED, VCMOVED, VCLOADED };

/* rows of 'vlib' (ljit_v_lib.c); from VL_NAMED on they have names */
enum { VL_MOD, VL_POW, VL_TOI, VL_LTTAG, VL_LEN, VL_CHARS, VL_CHAR, VL_EQ, VL_LESS, VL_TABEQ,
       VL_HIDDEN, VL_JOIN, VL_CALL, VL_CALLS, VL_FINDS, VL_SURE,
       VL_NAMED, VL_FLOOR = VL_NAMED, VL_CEIL, VL_IMIN, VL_FMIN, VL_FMAX };
/* k of a VO_BARR: the number of an upvalue, or: */
enum { VB_TABLE = -1, VB_WATCH = -2 };

/*
** Where a value is in the code: 'loc'
*/
#define VNOLOC	(-1000)
#define VSPILL	(-999)	/* in memory, still without a slot */
#define VHASREG(r)	(V->loc[r] >= 0)
#define INMEM(r)	((r) && !VHASREG(r))

/* no register or memory holds it */
#define VNOWHERE(r)	(ISK(r) || (VI(r)->ty == TY_NIL && VI(r)->op <= VO_PHI))

/* x + k in an exit is made there (t2_sts) */
#define VSUM(i)  \
	((i)->op == VO_ADD && (i)->ty == TY_INT && ISK((i)->b) &&  \
	 KINT((i)->b) >= -127 && KINT((i)->b) <= 128)

#define vcheckref(V,i)	vfailref(V, (i)->exit, vcheckof(V, i))


/* ljit_v.c */
V_FUNC void *tmemraw (TR *R, size_t n);
V_FUNC void *tmem (TR *R, size_t n);
V_FUNC int usesfn (TR *R, const Proto *p);


/* ljit_v_learn.c */
V_FUNC const TValue *frameval (TR *R, int s);
V_FUNC void freever (struct JitState *js, TRVer *v);
V_FUNC TRVer *newver (lua_State *L, const JitT2Ref *r, const TRGuard *g);
V_FUNC TRFact *vfactat (const VC *V, TRSite at);
V_FUNC TRFact *vfact (const VC *V, const Instruction *pc);
#define VFACT	vfact(V, VF->code + V->pc)  /* of the current instruction */
V_FUNC int vexpect (const TRFact *f, int ty);
V_FUNC TRSite siteof (const Instruction *pc, int part);
V_FUNC int vnolearn (const TRFact *f);
V_FUNC int voptseen (int seen);
V_FUNC int vslottype (const VC *V, int e, int s, void **ex, TRFact **f, int *opt);
V_FUNC int vtospare (VC *V, VR r, int b);
V_FUNC TRCheck vcheckof (const VC *V, const VIns *i);


/* ljit_v_scan.c */
V_FUNC uint64_t vuses (Instruction i);
V_FUNC uint64_t vsets (Instruction i);
V_FUNC uint64_t vlocals (const VScan *S, int pc);
V_FUNC int vleft (const Instruction *code, int pc, int e);
V_FUNC const VScan *vscan (VC *V, const Proto *p, int h, int e);
V_FUNC void vlive (const VC *V, int pc, unsigned char *on);


/* ljit_v_ir.c */
V_FUNC int fitsf (lua_Integer i);
V_FUNC lua_Number knum (VC *V, VR r);
V_FUNC int vdom (const VC *V, int a, int b);
V_FUNC int newblock (VC *V, int idom);
V_FUNC void vfall (VC *V, int b, int to);
V_FUNC void vwant (VC *V, VR r, int ty);
V_FUNC VR append (VC *V, int op, int ty, int a, int b, int c, int k, int block);
V_FUNC VR vconstbits (VC *V, int ty, uint64_t b);
V_FUNC VR vkname (VC *V, const TString *key);
V_FUNC VR vconstint (VC *V, lua_Integer i);
V_FUNC VR vconstflt (VC *V, lua_Number x);
V_FUNC int vtypeof (const TValue *o);
V_FUNC int vnewtype (TRFact *f, int tag);
V_FUNC VR vconstval (VC *V, const TValue *o);
V_FUNC VR vphinum (VC *V, VR a, VR b, VR ta, VR tb, int blk);
V_FUNC int vfull (VC *V, const char *why);
V_FUNC int voptty (const VC *V, VR r);
V_FUNC int vrange (const VC *V, VR r);
V_FUNC int vjoin (int a, int b);
V_FUNC VR voptof (VC *V, VR r, int ty, VR *is);
V_FUNC VR vphiopt (VC *V, VR u, VR v, int ty, int blk);
V_FUNC VR vsettle (VC *V, VR r, int is);
V_FUNC VR vanyof (const VC *V, VR r);
V_FUNC VR vunsettle (const VC *V, VR u, VR v);
V_FUNC int vinslot (const VC *V, VR r, int s);
V_FUNC int vnewspare (VC *V, int n);
V_FUNC VR vread (VC *V, VState *q, int s);
V_FUNC VR vnotany (VC *V, int s);
V_FUNC VR vsnap (VC *V, int pc, VState *q);
V_FUNC VR vsnapnow (VC *V);
V_FUNC VR vempty (VC *V, int pc);
V_FUNC VR vemit (VC *V, int op, int ty, int a, int b, int c, int k, int mem,
                VR guard);
V_FUNC VR vhere (VC *V, int b);
V_FUNC VR vbase (VC *V, VR r, lua_Integer *k);
V_FUNC VR vaddk (VC *V, VR a, lua_Integer k);
V_FUNC VR vintarith (VC *V, int op, VR a, VR b);
V_FUNC VR vsome (VC *V, VR r);
V_FUNC VR vtoflt (VC *V, VR r);
V_FUNC VR vtoexact (VC *V, VR r);
V_FUNC VR vtoint (VC *V, VR r);
V_FUNC VR vfloatof (VC *V, VR r, VState *q, int pc, VR *tag);
V_FUNC VR vonlyflt (VC *V, VR r);
V_FUNC int vnumbers (VC *V, VR a, VR b);
V_FUNC VR varith (VC *V, int op, VR a, VR b);


/* ljit_v_table.c */
V_FUNC VR vload (VC *V, int ty, VR a, VR b, int k, int mem, VR guard);
V_FUNC void vchanges (VC *V, int which, uint64_t m);
V_FUNC VR veffect (VC *V, int op, int ty, VR a, VR b, VR c, int k);
V_FUNC void vclobber (VC *V, int mem);
V_FUNC void vwrite (VC *V, int op, int ty, VR a, VR b, VR c, VR d, int k, int mem);
V_FUNC VPlace vitemat (VR arr, VR b, lua_Integer k, const TValue *seen);
V_FUNC VPlace vfieldat (VR a, int off, int kind, const TValue *seen);
V_FUNC VR vputat (VC *V, const VPlace *P, VR v, int ty, int mem);
V_FUNC void vbarrier (VC *V, VR a, VR b, int k);
V_FUNC int vlayout (VC *V, VR t, VR *guard);
V_FUNC VR vmeta (VC *V, VR t, VR *guard);
V_FUNC const TValue *vseenkey (VC *V, Table *h, const TString *key);
V_FUNC void vexof (VC *V, VR r, const TValue *o);
V_FUNC void vhasnt (VC *V, VR m, TMS e, VR guard);
V_FUNC void vnometa (VC *V, VR t, TMS e);
V_FUNC VR vreadat (VC *V, const VPlace *P, int ty);
V_FUNC int vinduct (VC *V, VR x, VR *inv, int *sub);
V_FUNC VR vfirst (VC *V, const VLoop *L, VR inv, int sub, lua_Integer k, int *kf);
V_FUNC void vitemchk (VC *V, VR t, VPlace *P, int *pty);
V_FUNC int vseveral (VC *V);
V_FUNC VR vways (VC *V, VR r);
V_FUNC int vseen (VC *V, VR t, lua_Integer k, TValue *o);
V_FUNC int vistab (VC *V, VR r);
V_FUNC VR vtmp (VC *V, VR g, int at, int ty, VR sn);
V_FUNC VR vany (VC *V, VR t, VR b, VR name, int k, int ty);
V_FUNC VR vitem (VC *V, VR t, VR i, VR v);
V_FUNC VR vtake (VC *V, VR t, VR i);
V_FUNC VR vinheritm (VC *V, VR m, const TString *key, VR guard);
V_FUNC int vlookup (VC *V, const Table *h, const TValue *key, TValue *o);
V_FUNC VR vanynamed (VC *V, VR t, const TString *key);
V_FUNC VR vgetfield (VC *V, VR t, const TString *key);
V_FUNC void vsetfield (VC *V, VR t, const TString *key, VR v);
V_FUNC VR vnamed (VC *V, VR t, const TString *key, VR v, VR guard);
V_FUNC VR vrawnamed (VC *V, VR t, const TString *key);
V_FUNC VR vrawany (VC *V, VR t, VR key);
V_FUNC VR vupval (VC *V, int n, VR v);


/* ljit_v_obj.c */
V_FUNC uint64_t vlivemask (const VC *V, const VState *q, int pc);
V_FUNC uint64_t vlivearound (const VC *V, const VState *q, const VFrame *F);
V_FUNC void vheld (VC *V, const VState *q, int pc, VHeld *h);
V_FUNC VR vobvalue (VC *V, VR r, const TString *key, lua_Integer i);
/* the metatable of object 'r', or 0 */
#define vobmeta(V,r)	vobvalue(V, r, VMT, 0)
V_FUNC void vsetmeta (VC *V, VR t, VR m, int now);
V_FUNC VR vreal (VC *V, VR r);
V_FUNC void vrealinstate (VC *V, VState *q, VR r);
V_FUNC int vobevent (VC *V, VR r, TMS e);
V_FUNC int vobset (VC *V, VR r, const TString *key, lua_Integer i, VR v);
V_FUNC int vlowobj (VC *V, int pc);
V_FUNC int vobmeet (VC *V, VState *x, VState *y, int pc);
V_FUNC void vobwritten (VC *V, int l, uint64_t set, VHeld *h, unsigned char *w);
V_FUNC void vobopen (VC *V, int l, VHeld *h, unsigned char *w);
V_FUNC int vobclose (VC *V, VLoop *L);
V_FUNC void vsnapobs (VC *V, VState *q, int at);
V_FUNC int vobmake (VC *V, VR r, int s, const VSlot *f, int n, int top);
V_FUNC int vnewcode (VC *V, VR r, int d);


/* ljit_v_lib.c */
V_FUNC VR vstrlen (VC *V, VR s);
V_FUNC VR vconstfn (VC *V, VR r);
V_FUNC void vccall (VC *V, int end);
V_FUNC int vlibcall (VC *V, int pc, int n);
V_FUNC VR vconcat (VC *V, int a, int n);
V_FUNC VR vstrself (VC *V, const TString *key);
V_FUNC VR vpow (VC *V, VR x, VR y);
V_FUNC int vrandcode (VC *V, const VIns *i, int d);
V_FUNC int vfloats (const VC *V, VR r);
V_FUNC int vargcode (VC *V, const VIns *i, int at);
V_FUNC int vfastcode (VC *V, VR r, int d);
V_FUNC int vlibcode (VC *V, VR r, int d);


/* ljit_v_call.c */
V_FUNC int vknown (const VC *V, int pc);
V_FUNC int vthread (VC *V, int pc);
V_FUNC VR vmethod (VC *V, VR t, const TString *key);
V_FUNC Item *vleads (VC *V, const VIns *i);
V_FUNC int viserror (const VC *V, int pc);
V_FUNC int vneverread (const VC *V, int pc);
V_FUNC int vdirect (VC *V, int pc, const Proto **q);
V_FUNC int vtop (VC *V, int to);
V_FUNC VR vgetextra (VC *V, VR key, int c);
V_FUNC VR vselect (VC *V, int pc);
V_FUNC int vvarargs (VC *V, Instruction i);
V_FUNC void vnoway (VC *V);
V_FUNC int vcall (VC *V, int pc);
V_FUNC VR vevent (VC *V, VR x, TMS e);
V_FUNC int vlacks (VC *V, VR t, const TString *key, VR guard);
V_FUNC int vnoevent (VC *V, VR x, TMS e);
V_FUNC int vevcall (VC *V, int pc, VR fn, VR x, VR y, VR z, int res);
V_FUNC VR vbinevent (VC *V, VR x, VR y, TMS e);
V_FUNC int vopcall (VC *V, int pc);
V_FUNC VR vindexer (VC *V, VR t, const TString *key, VR v);
V_FUNC int vreturn (VC *V, int pc);
V_FUNC int vpush (VC *V, int f, int open);
V_FUNC int vroom (VC *V, int depth, int sn);


/* ljit_v_loop.c */
V_FUNC int varrive (VC *V, int pc);
V_FUNC void vremember (VC *V, VLoop *L);
V_FUNC int vopen (VC *V, int head, int a, int run);
V_FUNC void vcut (VC *V, int l);
V_FUNC int vforprep (VC *V, int pc);
V_FUNC int vipairs (VC *V, int pc);
V_FUNC int vinlist (VC *V, int a, int nvars);
V_FUNC int vreopen (VC *V, int l);
V_FUNC int vback (VC *V, int pc, int head, int last, int a, int run);
V_FUNC int vturn (VC *V, int pc);
V_FUNC VR vspare (VC *V, int k, const TValue *o);
V_FUNC int vnextturn (VC *V, int pc, int a, int first);
V_FUNC int vlistturn (VC *V, int pc, int a, int first);
V_FUNC int vpairs (VC *V, int a, int b);
V_FUNC int vinpairs (VC *V, int a);
V_FUNC int vrefused (VC *V, int pc, int *isnew);


/* ljit_v_lower.c */
V_FUNC void vexit (VC *V, int pc, int kind);
V_FUNC int vtruth (const VC *V, VR r);
V_FUNC int visnil (const VC *V, VR r);
V_FUNC void vgoto (VC *V, int pc, int cold);
V_FUNC void vbranch (VC *V, int cond, VR a, VR b, int *yes, int *no);
V_FUNC VR vmarker (VC *V);
V_FUNC void vstoreall (VC *V, VState *q, int pc, int all);
V_FUNC int vnewera (VC *V, int b, int pc, int call, uint64_t set);
V_FUNC void vsettier1 (VC *V, int pc, int how);
V_FUNC int vtier1 (VC *V, int pc);
V_FUNC void vputspare (VC *V, VR r, int k, int b);
V_FUNC VR vputany (VC *V, VR u, VR v, const VState *x, const VState *y, int j);
V_FUNC int vtest (VC *V, int pc, VR x, VR y, int cond);
V_FUNC VR voperandc (VC *V, Instruction i);
V_FUNC unsigned char veach (VC *V, int pc, int end, VR t);
V_FUNC void vdropway (VC *V, int pc, int f);
V_FUNC int vsimple (Instruction i);
V_FUNC int vbuild (VC *V);


/* ljit_v_regs.c */
V_FUNC int voperands (const VC *V, VR r, VR *o);
V_FUNC VR vexitof (const VIns *i);
V_FUNC int vneeds (VC *V);
V_FUNC int vregs (VC *V);


/* ljit_v_code.c */
V_FUNC int vget (VC *V, VR v, int d);
V_FUNC int vintreg (VC *V, VR v, int scr);
V_FUNC int vfltreg (VC *V, VR v, int scr);
V_FUNC int vinreg (VC *V, VR v, int d);
V_FUNC Item *vtemplate (VC *V, const VIns *i, int d, const char *name, int holes);
V_FUNC Ref vexitref (VC *V, int sn, int kind);
V_FUNC Ref vfailref (VC *V, int sn, TRCheck c);
V_FUNC int vtoslot (VC *V, VR v, int slot);
V_FUNC int vcode (VC *V);


/* ljit_v_link.c */
V_FUNC int stencilnamed (const char *fmt, ...);
V_FUNC Ref ref (int kind, int v);
V_FUNC int newitem (TR *R, int st);
V_FUNC int poolk (TR *R, const uint64_t *k, int n);
V_FUNC int poolf (TR *R, lua_Number x);
V_FUNC int pooli (TR *R, lua_Integer x);
V_FUNC int kitem (TR *R, int st, int k);
V_FUNC Item *item (TR *R, int st);
V_FUNC int slotitem (TR *R, int st, int slot);
V_FUNC int exititem (TR *R, int it, Ref x);
V_FUNC int jump (TR *R, Ref to);
V_FUNC int storeslot (TR *R, int ty, int reg, int slot);
V_FUNC int movereg (TR *R, int ty, int d, int s);
V_FUNC int ispow2f (lua_Number x);
V_FUNC int shiftk (TR *R, const char *op, int d, lua_Integer n);
V_FUNC int idivk (TR *R, int mod, int d, lua_Integer c);
V_FUNC uint32_t nodenc (const Table *t, const TValue *v);
V_FUNC const TValue *nodeof (const Table *t, const void *k, uint32_t *nc);
V_FUNC void bakenode (Item *t, int k, uint32_t nc);
V_FUNC uint64_t seenat (TR *R);
V_FUNC Ref *holeref (Item *item, int h);
V_FUNC unsigned char *finish (TR *R);


/* test builds: what the compiler believes is checked when the code runs (vverify),
   its tables are looked at (vlint), checks fail on purpose (force), and there may be
   fewer registers; VDUMP prints them */
#if defined(TR_CHECK)
V_FUNC int force (TR *R);
#else
#define force(R)	1
#endif
#if defined(LUAJ_T2CHECK)
V_FUNC int vckoff (void);
V_FUNC VR vverify (VC *V, int op, int ty, int a, int b, int c, int k, int mem, VR r, int how);
V_FUNC int vverifycode (VC *V, VR r);
V_FUNC int vlint (VC *V);
#define VERIFY(r,how)	vverify(V, op, ty, a, b, c, k, mem, r, how)
#define VERIFYROOM	(vckoff() ? 0 : 8)	/* slots above the frames for it */
#else
#define vlint(V)	1
#define VERIFY(r,how)	((void)(how), r)
#define VERIFYROOM	0
#endif
#if defined(VDUMP)
V_FUNC void vdump (VC *V);
#endif

#endif
