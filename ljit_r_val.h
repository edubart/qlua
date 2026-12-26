/*
** $Id: ljit_r_val.h $
** Copy-and-patch JIT, tier 2: the value compiler (included by ljit_r_tr.c)
** See Copyright Notice in lua.h
**
** A second optimizer for regions of numbers, arrays, fields and calls of Lua
** functions that it can inline; all others, and those
** where one of its checks failed, get the one of ljit_r_tr.c.
**
** The data: one flat table 'ir' of numbered values, checks and stores.  Each has
** an operation, a type and operands, which are numbers of others.  A slot of Lua
** is only a name: the state maps it to the number of its value.
** The algorithm: 'vscan' looks at the bytecode of a function (loops, what they
** write, what is read later).  'vbuild' goes over it once, and at a call of a Lua
** function over that one's code ('VFrame', ljit_r_vcall.h), and makes each value by
** 'vemit', which folds it, finds an equal one that was made before, or else puts it
** before the outermost loop that changes nothing of it.  'vneeds' goes back over the table:
** what is used, how long and how often.  'vregs' gives registers, and 'vcode'
** writes the code.
** What makes this simple:
** - nothing in such a region changes the type of a field or an item, the size of
**   an array or the layout of a table: a store first checks that the old value
**   has the type of the new one.  So checks hold in the whole region, and can
**   be made before loops.
** - the slots in memory keep what they had at the region's entry; an exit stores
**   what changed ('VSnap').  It may go back to an earlier instruction, up to the
**   last store: so many checks share one exit.
** - a value whose type changes in the first turn of a loop, as a sum from 0 on:
**   the table is cut back to the loop's start, and the first turn comes apart.
*/

typedef unsigned short VR;  /* the number of a value */
#define VMAXIR	4000
#define VMAXBL	500
#define VMAXLOOP	32
#define VT1PC(k)	((k) & 0x1ffffff)
#define VT1FR(k)	((k) >> 25)
#define VSLOTS	60	/* of a frame */
#define VFLD	124	/* names below: slots of all frames; from it on: fields of objects */
#define VNAMES	220
#define VMAXOB	60
#define VMAXFR	64	/* frames */
#define VMAXPEND	100
#define VMAXSN	800
#define VMAXFACTS	200	/* what failed checks taught */
#define VMAXER	200
#define VMAXSE	6000
#define VMAXSPARE	64	/* slots of VO_ANY */
#define VDEAD	0xffff	/* a slot that is not read any more */
#define VLAZY	0x8000	/* | loop: its value there, not asked for yet */
#define VOPENMEM	0xffff	/* the end of open values is only in L->top */

/* types of values, after TY_INT, TY_FLT and TY_TAB: an integer or a float (VO_NUM); a
   pointer or, of a boolean, 0 or 1 in an integer register; nil is nowhere */
enum { TY_MIX = 4, TY_STR, TY_FN, TY_CFN, TY_CCL, TY_UD, TY_LUD, TY_TH,
  TY_POS, TY_BOOL, TY_NIL,  /* TY_POS: a node of a table; the slot has nil */
  TY_OPT,  /* one of the first three types, or nil (VO_OPT) */
  TY_OBJ,  /* a table that is not made (ljit_r_vobj.h) */
  TY_WAYS = TY_OPT + TY_TAB + 1 };  /* another one on each way that led here (VO_ANY), or
               each time (VO_SLOTA); TY_OPT + a type: a field's in 'vanyfield' */
/* their tags; those from VEITHER on: with bit 4, which both variants may have */
static const unsigned char vtags[] = {0, LUA_VNUMINT, LUA_VNUMFLT, ctb(LUA_VTABLE), LUA_VNUMFLT,
  ctb(LUA_VLNGSTR), ctb(LUA_VLCL), LUA_VLCF, ctb(LUA_VCCL), ctb(LUA_VUSERDATA),
  LUA_VLIGHTUSERDATA, ctb(LUA_VTHREAD), LUA_VNIL, LUA_VTRUE, LUA_VEMPTY};
#define VEITHER(ty)	((ty) == TY_MIX || (ty) == TY_STR || (ty) >= TY_BOOL)

enum { VO_NOP, VO_K, VO_OBJ, VO_SLOT,
  VO_SLOTN,  /* the number in slot k as a float (a check, too: that it is the same) */
  VO_SLOTV,  /* what is in slot k: a 'ty', or it does not matter */
  VO_SLOTIS, /* 1, or 0 if slot k is nil (a check, too: that it has a c otherwise) */
  VO_SLOTA,  /* what was in slot k, of any type, now in spare slot d */
  VO_SLOTI,  /* the tag of slot k */
  VO_PHI,
  VO_ADD, VO_SUB, VO_MUL, VO_DIV, VO_MOD, VO_IDIV, VO_BAND, VO_BOR, VO_BXOR,
  VO_SHL, VO_SHR, VO_NEG, VO_I2F,
  VO_LIB,    /* row k of 'vlib' of a and b */
  VO_BYTE,   /* the byte at a + b + k, which stays the same */
  VO_RAND,   /* the next random number of the state at a: a float, or 0 to b */
  VO_NUM,    /* the number a, a float, which stands for an integer if b is the tag
                of one (no code: exits store it, the rest uses a) */
  VO_OPT,    /* the integer, float or table a if b is 1, or nil if it is 0 (no code) */
  VO_NONE,   /* nil, on the way where the VO_OPT a is that (no code) */
  VO_SOME,   /* the table a, on the way where the VO_OPT k has one */
  VO_ANY,    /* what the ways to this block put into spare slot k: only moved, and
                stored by exits */
  VO_ANYEQ,  /* is the VO_ANY or VO_SLOTA a the constant b? */
  VO_LAST,   /* a + b after the loop with index a, which has made its last step */
  VO_UPV,    /* the address of upvalue k */
  VO_PTR,    /* the pointer at a + k, which stays the same */
  VO_FUN,    /* the closure a, where checks say that it still is there */
  VO_FIX,    /* a, but if the tag b is that of an integer it is nearer to 0 than 2^53
                (a check, too), and 0.0 for -0.0 */
  VO_LEN,    /* of table a (a check, too) */
  VO_LIBX,   /* as VO_LIB, but it may refuse (a check, too) */
  VO_FIND,   /* the address of what table a has for the string or object b (a check,
                too: that it is no long string) */
  VO_SAME,   /* are the values a and b, of any type, equal? (a check, too: no '__eq') */
  VO_ATIS,   /* 1, or 0 if a, which is a VO_FIND in table b, leads to a nil and b does not
                inherit that key (a check, too: that it has type k otherwise) */
  VO_FAST,   /* function k & 255 of 'vlib', of k >> 8 & 255 values, a, b and c the last
                ones (a check, too) */
  VO_ARG,    /* a, b and c are values k and on for the next VO_FAST */
  VO_RUN,    /* how many items from b + 1 on have type k, up to where 'ipairs'
                ends (a check, too: that it ends there) */
  VO_NEXTK,  /* the first entry of table a after the key b goes to the spare slots k and
                k + 1, values of any type; 0: none.  Not found: exit d */
  VO_NEXT,   /* the first entry of table a after b (0: none, or before all): an index
                of its array part or, of type TY_POS, a node (a check, too: that it
                has only this part) */
  VO_NODE,   /* the node of table a whose key is in slot k (a check, too) */
  VO_ITEMN,  /* item b + k of the array at a (k >= VFIELD: the field at a + k - VFIELD),
                a number, as a float (a check, too: that it is the same, if 'exact') */
  VO_GETA,   /* item b + k of table a, in its array or not (a check, too: its type) */
  VO_GET,    /* slot k becomes item b + c of table a, whatever it is; or, if c is a
                string, the field c of it, or of what its metatables lead to */
  VO_SET,    /* item b + k of table a becomes slot VTMP */
  VO_TMPI,   /* the tag of what is in slot k */
  VO_MTOF,   /* the metatable of what is in slot k, or 0 (a check, too: that it has no
                '__metatable') */
  VO_ITEMT,  /* the tag at a + b + k, or of that field; d: the VO_ITEMN there */
  VO_LOAD,   /* of memory at a + 8 * c + k, where c is -b */
  VO_STORE,  /* c := memory at a + 8 * d + k, where d is -b */
  VO_STAG,   /* the tag of c, whose type is 'ty', := the byte at a + b + k */
  VO_BARR,   /* see 'vbarrier' */
  VO_PUTNUM, /* item b + k, or that field, becomes the number (d, c) as in VO_NUM, or the
                TY_WAYS c (then b is 0) */
  VO_NEW,    /* a table with the keys of object k; no store */
  VO_BOUND,  /* b + k is an index of the array of table a (from 0) */
  VO_TAG,    /* the byte at a + b + k is the tag of type 'ty' */
  VO_ATTAG,  /* a VO_FIND a leads to a value of type k */
  VO_ALL,    /* items b + k and so on, c more, have type 'ty';
                k: VALLK */
  VO_LID,    /* table a has layout k */
  VO_KEY,    /* table a has the string b at the place k ('Jcs.nc') */
  VO_NOPAIRS,  /* table a has no '__pairs' */
  VO_ROOM,   /* a C function may be called, 'k' frames deep, whose arguments end
                before 'calltop' */
  VO_NZ,     /* a is neither 0 nor -1 */
  VO_GE,     /* a is not less than b */
  VO_BELOW,  /* a + k is less than b, both unsigned */
  VO_FIT,    /* the integer a is the same as a float: -2^53 .. 2^53; the float a, if b
                is the tag of an integer, as VO_FIX says (no result is -0.0) */
  VO_GROW,   /* item b + k of table a is there, and nil or as 'ty' says; or the array
                was full up to it and grows */
  VO_TMP,    /* what a VO_GET left in its slot, a 'ty'; TY_MIX: as a float.  k & 3: 1: it
                may be an integer; 2: a VO_TMPIS says that it is one.  k >> 2: not
                that, but this result of a VO_FAST, from 1 on */
  VO_TMPIS,  /* 1, or 0 if a VO_GET left a nil (a check, too: that it left a k) */
  VO_UPS,    /* the address a is that of slot k */
  VO_NUPS,   /* the address a is that of no slot of the region's function */
  VO_SELF,   /* the closure a is the one that runs in the region */
  VO_FROOM,  /* there is room for the frames of functions, see 'vroom' */
  VO_LEADS,  /* the metatable a leads to the closure c by the key b */
  VO_IS,     /* a is the constant b; k: it is not */
  VO_ITEM,   /* item b of table a is what slot k had at the entry */
  VO_CCALLS, /* a C function may be called */
  VO_NODUE,  /* no collection is due */
  VO_CLOSED, /* no variable from slot k on is an upvalue or to be closed (only a VO_T1
                makes some) */
  VO_PUT,    /* a in the slot k, before a VO_T1 or a loop with one */
  VO_COPY,   /* the slot k becomes what slot d has, of any type; or the value of node a or,
                if d is 1, its key */
  VO_T1,     /* the instruction k (VT1PC, in the frame VT1FR) as in tier 1: all is in the
                slots.  c: L->top before it, or 0.  ty: 1: the function is known, 2: it is
                the region's own */
  VO_VERIFY, /* (test builds) what instruction k found at a, b and c is still so: d */
  VO_CMP,    /* a and b by the condition k: where the block goes */
  VO_LOOP,   /* count a, index b, step k: the end of a turn */
  VO_MAX };
#define VHASVAL(op)  /* (of the checks) */  \
	((op) == VO_LEN || (op) == VO_LIBX || (op) == VO_RUN || (op) == VO_FAST ||  \
	 (op) == VO_NEXT || (op) == VO_NODE || (op) == VO_ITEMN || (op) == VO_TMP ||  \
	 (op) == VO_TMPIS || (op) == VO_MTOF || \
	 (op) == VO_FIND || (op) == VO_FIX || (op) == VO_GETA || (op) == VO_ATIS || \
	 (op) == VO_SAME || (op) == VO_NEXTK)
#define VISPUT(op)  /* (without a value) */  \
	((op) == VO_STORE || (op) == VO_STAG || (op) == VO_PUTNUM ||  \
	 (op) == VO_BARR || (op) == VO_GROW || (op) == VO_GET || (op) == VO_ARG ||  \
	 (op) == VO_SET)
#define VISEFF(op)	(VISPUT(op) || (op) == VO_RAND)
#define VISCHK(op)  (((op) >= VO_BOUND && (op) <= VO_CLOSED) || VHASVAL(op))
#define VHASX(op)  (VISCHK(op) || (op) == VO_NEW || (op) == VO_GET || (op) == VO_SET)  /* with an exit */
enum { VC_LT, VC_LE, VC_EQ };
enum { VT_FALL, VT_CMP, VT_LOOP, VT_EXIT, VT_T1, VT_LAST };

typedef struct VIns {
  unsigned char op, ty;
  VR a, b, c, d;       /* operands; d of a check: its exit ('VSnap') */
  VR ver;              /* of what depends on memory: the store or marker before it;
                          of a VO_SLOT: 1: something depends on its type; 2: it was
                          learned */
  VR prev, next;       /* one with this operation; in its block */
  VR block, exact;     /* exact: a float that stands for an integer has to be the same */
  int k;
  int from;            /* of a check: see 'vwhy' */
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
  unsigned char late;  /* there is a check behind 'store' */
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
  VR old[VFLD];      /* what slots had before (0: see 'up'), VDEAD: new ones */
} VEra;

typedef struct VLoop {
  int head, end, a;    /* pcs; a: of a counted loop: its slots, else -1 */
  int run;             /* over 'ipairs': the type of the items, else 0 */
  int left;            /* it may end before the last turn */
  int mem;             /* with a VO_T1: each turn begins with all in memory */
  VR pre, first, last, outer;  /* blocks */
  VR iv, cnt, init, count, tab;  /* tab: over 'ipairs': the table */
  VR mk;               /* the version of the memory that it writes, at its start */
  int step;
  int f;               /* its frame */
  uint64_t set, up, kill;  /* it writes: slots of its frame, of the region's
                              function by upvalues, kinds of memory */
  VState in;
  VR phiof[VNAMES], start[VNAMES];  /* start: of its turns */
  unsigned char slots[VNAMES]; int nphi;
  int n, nb, nsn, nse, nk, npend, nfr, nob, nn, ne, nl, room;  /* the table's size before it */
  uint64_t ntag, nput;
} VLoop;

typedef struct VSnap { int f, pc, at, n; int x, open; } VSnap;  /* f: the frame */
typedef struct VSlot { VR s, v; } VSlot;
typedef struct VPend { int f, pc, cold; VState st; } VPend;

/* what 'vscan' finds out about the pcs h to e of a function: [pc - h] */
typedef struct VScan {
  const Proto *p; int h, e;
  uint64_t *live;      /* registers that are read later */
  uint64_t *set, *up, *kill;  /* of the loop from here, see 'VLoop' */
  unsigned char *nlocal;  /* 'vnlocal' */
  int *lend;           /* the last instruction of the loop from here: other jumps
                          back go to that jump */
  int ctx;             /* its code in 'R->code', for those of tier 1, or 0 */
} VScan;

typedef struct VOb {   /* an object */
  const JitTpl *tpl;   /* of its constructor */
  int bare;            /* a key of that got nil: others may be at other places */
  int n, loop;         /* n: of keys; loop: it stands for those of all turns */
  VR from;             /* of which it is a copy */
  const TString *key[VMAXKEYS]; lua_Integer ikey[VMAXKEYS];
  unsigned char name[VMAXKEYS];
} VOb;
typedef struct VHeld { unsigned char on[VNAMES], n[VMAXOB]; } VHeld;

/* what 'vbuild' found out about the loop from a pc */
typedef struct VSeen {
  uint64_t num;        /* slots of its frame that are phis of type TY_MIX */
  uint64_t opt[3];     /* and those of TY_OPT, for TY_INT, TY_FLT and TY_TAB */
  VR count, ver, tver;  /* over 'ipairs': its count, all tags and those of the type of
                           its items then */
  VR world, nodes;     /* over 'next': the version of VK_KEYS at its last step, and
                          where the nodes of the table are */
#define VREAL	255
  unsigned char alt;   /* the functions that a CALL did not find so far ('vchoose'), or
                          VREAL: it is made */
  unsigned char run;
  unsigned char each;  /* over 'ipairs': 1: the items have any type ('veach') */
  unsigned char peel;  /* its first turn: 1: is being compiled, 2: was; 3: the call
                          before a generic one is */
} VSeen;

/* a function whose code is in the region: 0: its own; others: inlined at a call */
typedef struct VFrame {
  const VScan *sc;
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
  int res, want;       /* the slot for its results, and how many, or -1: all */
  int va;              /* of one with '...': so many slots before it have its function
                          and arguments, as the call left them */
  const LClosure *cl;  /* one that was seen there */
  int floor;           /* the block after the choice of it among several, or 0 */
  unsigned char *way;  /* only its ways to a return without an effect are inlined: where
                          they go on ('vshortway'); or NULL */
  VR *in; int nin;     /* then: the function and arguments of the call */
  struct VSeen *seen;  /* [pc - h] */
} VFrame;

typedef struct VC {
  TR *R;
  VIns *ir; int n;
  void **ex;           /* [n] of a pointer: the object that was seen there; of a
                          number in an outer variable: the variable */
  unsigned char *ity;  /* [n] of a table: the type of an item that was stored; of
                          VO_LEN: it may look for the length */
  uint64_t *kv; int nk;  /* constants */
  VBlock *bl; int nb;
  VLoop *lp; int nl;   /* (0: the last instruction of the region's function) */
  VEra *er; int ne;    /* (the last one) */
  VSnap *sn; int nsn;
  VSlot *se; int nse;
  VPend *pend; int npend;
  VScan sc[VMAXFR]; int nsc;
  VFrame fr[VMAXFR]; int nfr, f, pc;  /* f, pc: where 'vbuild' is */
  VOb *ob; int nob, nn;  /* objects; names */
  int maxob;           /* the most slots that an exit needs to make objects */
  VR bad;              /* see 'vobclose' */
  int deep;            /* 'vnamed' in itself */
  int top;             /* the slots of all frames */
  int level;           /* is a function inlined in itself? */
  int room, mm;        /* the slots that stock Lua would ask for; is a metamethod inlined? */
  int alias;           /* 'aliases' */
  int redo;            /* a loop to begin again: it changes more than was known */
  unsigned char *t1;   /* [pc - h] of the region's function: is a VO_T1 */
  int allt1, refused;  /* the last instruction needs one */
  VR chain[VO_MAX];
  VState st; int dead;
  int cur, floor, at;  /* the loop; see 'vemit' */
  uint64_t tonum, toopt[3];  /* see 'vclose' */
  uint64_t written;    /* slots */
  struct { const void *key; int types; } names[32];  /* 'vnametypes' */
  uint64_t ntag, nput; /* fields ('vfieldbit') that were checked to be an integer, or
                          a float; and whose tag changed: 'vnumtag' */
  int calltop;         /* where the arguments of all calls of C functions end */
  int nargs;           /* the most of a VO_FAST */
  /* what follows is [n], and used by 'vneeds' and 'vregs' */
  unsigned char *need; /* 1: only in exits; 2: in the code */
  int *pos, *end;      /* where it is made, and used last */
  int *turn;           /* where a turn of its loop uses it last (of a phi) */
  int *bpos;           /* [nb] the end of a block */
  unsigned *w;         /* how often it is used */
  VR *hint;            /* a value that would like the same register */
  short *loc;          /* its register, or the slot in memory -1 - loc, or none */
  int tmp;             /* spare slots after the frames: one of VO_GET, and of VO_ANY */
  int nspill, few;     /* few: register 7 (2: and 6) is for values in memory */
} VC;

#define VF	(&V->fr[V->f])
#define VNEXT(s)	((s) + 1 == V->top ? VFLD : (s) + 1)  /* the name after 's' that is used */
#define VAT_(f,pc)	((pc) - V->fr[f].sc->h)
#define VI(r)	(&V->ir[r])
#define ISK(r)	(V->ir[r].op == VO_K)
#define ISNUMTY(ty)	((ty) == TY_INT || (ty) == TY_FLT)
#define ISNUM(r)	(V->ir[r].ty <= TY_FLT || V->ir[r].ty == TY_MIX)
#define ISPTR(ty)	((ty) == TY_TAB || ((ty) >= TY_STR && (ty) < TY_BOOL))
#define KINT(r)	((lua_Integer)V->kv[V->ir[r].k])

static lua_Number knum (VC *V, VR r) {
  lua_Number x; memcpy(&x, &V->kv[VI(r)->k], sizeof(x)); return x;
}

/*
** {======================================================
** Before: is all of the region supported; loops; liveness
** =======================================================
*/

#define VBIT(s)	((uint64_t)1 << (s))
#define VFIELD	(1 << 28)  /* (indices are smaller) */

/* kinds of memory: items and upvalues (integers, floats, all else), fields by
   name; the world: addresses, sizes, layouts and metatables; all tags; and where
   arrays are */
#define VK_ITEM(ty)	(((ty) > TY_FLT ? TY_TAB : (ty)) - 1)
#define VK_UPV(ty)	(3 + VK_ITEM(ty))
#define VK_WORLD	6
/* The tags of items and fields, by what they say.  A tag that changes
   changes the kind of what it was, and VK_TAGS */
#define VK_TAG(ty)	((ty) == TY_INT ? 7 : (ty) == TY_FLT ? 8 :  \
	 (ty) == TY_NIL ? VK_TAGS : VK_OTHER)
#define VK_NUM	9	/* items that are numbers of either type */
#define VK_TAGS	10	/* any tag; the lengths of tables */
#define VK_ARR	11	/* addresses of arrays */
#define VK_OTHER	12	/* tags of other types, and of numbers of either type */
#define VK_KEYS	13	/* which nodes of tables have values */
#define VK_UPNUM	14	/* upvalues that are numbers of either type */
#define VK_UPTAG	15	/* tags of upvalues */
#define VK_UPAT	16	/* where upvalues are: nothing in an era changes it */
#define VK_FIELD0	17
#define VISUP(m)	((m) == VK_UPNUM || ((m) >= VK_UPV(TY_INT) && (m) <= VK_UPV(TY_TAB)))
#define VK_FIELD(k)	(VK_FIELD0 + (int)((k)->hash % (64 - VK_FIELD0)))

#define VFROM(a)	(~(uint64_t)0 << (a))  /* register a and all after it */
#define VSPAN(a,n)	((VBIT(n) - 1) << (a))

/* the registers that 'i' reads */
static uint64_t vuses (Instruction i) {
  OpCode op = GET_OPCODE(i);
  int m = regargs(i), a = GETARG_A(i), b = getarg(i, POS_B, SIZE_B);
  uint64_t u = 0;
  switch (op) {
    case OP_CALL: case OP_TAILCALL: return b ? VSPAN(a, b) : VFROM(a);
    case OP_RETURN: return b ? VSPAN(a, b - 1) : VFROM(a);
    case OP_CONCAT: return VSPAN(a, b);
    case OP_SETLIST: return GETARG_vB(i) ? VSPAN(a, GETARG_vB(i) + 1) : VFROM(a);
    case OP_FORPREP: case OP_FORLOOP: return VSPAN(a, 3);
    case OP_TFORPREP: case OP_TFORCALL: return VSPAN(a, 4);
    case OP_TFORLOOP: return VBIT(a + 3);
    case OP_RETURN1: case OP_TBC: case OP_ERRNNIL: return VBIT(a);
    case OP_GETVARG: return VBIT(b) | VBIT(GETARG_C(i));
    case OP_SELF: return VBIT(b);
    case OP_JMP: case OP_RETURN0: case OP_LOADI: case OP_LOADF: case OP_LOADK:
    case OP_LOADKX: case OP_LOADFALSE: case OP_LFALSESKIP: case OP_LOADTRUE:
    case OP_LOADNIL: case OP_GETUPVAL: case OP_GETTABUP: case OP_NEWTABLE:
    case OP_CLOSURE: case OP_CLOSE: case OP_VARARG: case OP_VARARGPREP:
    case OP_EXTRAARG: case OP_MMBIN: case OP_MMBINI: case OP_MMBINK: return 0;
    default: break;
  }
  if (testAMode(op)) m &= ~1;
  if (m & 1) u |= VBIT(a);
  if (m & 2) u |= VBIT(b);
  if (m & 4) u |= VBIT(GETARG_C(i));
  return u;
}

/* the slots that have a new value, or none, after 'i' */
static uint64_t vsets (Instruction i) {
  OpCode op = GET_OPCODE(i);
  int a = GETARG_A(i);
  switch (op) {
    case OP_CALL: case OP_TAILCALL: case OP_CONCAT: return VFROM(a);
    case OP_VARARG: return GETARG_C(i) ? VSPAN(a, GETARG_C(i) - 1) : VFROM(a);
    case OP_TFORPREP: return VSPAN(a + 2, 2);
    case OP_TFORCALL: return VFROM(a + 2);
    case OP_TFORLOOP: return 0;
    case OP_LOADNIL: return VSPAN(a, GETARG_B(i) + 1);
    case OP_SELF: return VSPAN(a, 2);
    case OP_FORPREP: case OP_FORLOOP: return VSPAN(a, 3);
    default: return testAMode(op) ? VBIT(a) : 0;
  }
}

/* has it no other form here? */
#define VNEEDST1(op)  \
	((op) == OP_LOADKX || (op) == OP_TBC || (op) == OP_CLOSURE)

#define FORPREPTO(pc,i)	((pc) + GETARG_Bx(i) + 2)
#define VISCMP(op)	((op) >= OP_EQ && (op) <= OP_TESTSET)
#define VISLAST(op)	((op) >= OP_TAILCALL && (op) <= OP_RETURN1)

/* the ways on from 'pc' */
static int vsuccs (const Instruction *code, int pc, int *t) {
  Instruction i = code[pc];
  OpCode op = GET_OPCODE(i);
  if (op >= OP_TAILCALL && op <= OP_RETURN1) return 0;
  t[0] = pc + 1;
  if (op == OP_JMP) { t[0] = pc + 1 + GETARG_sJ(i); return 1; }
  if (op == OP_LFALSESKIP) { t[0] = pc + 2; return 1; }
  if (op == OP_TFORPREP) { t[0] = pc + 1 + GETARG_Bx(i); return 1; }
  if (op == OP_FORPREP) { t[1] = FORPREPTO(pc, i); return 2; }
  if (op == OP_FORLOOP || op == OP_TFORLOOP) { t[1] = pc + 1 - GETARG_Bx(i); return 2; }
  if (VISCMP(op)) { t[1] = pc + 2; return 2; }
  return 1;
}

/* the number of variables at 'pc' */
static int vnlocal (const Proto *p, int pc) {
  int k, n = 0;
  for (k = 0; k < p->sizelocvars && p->locvars[k].startpc <= pc; k++)
    n += p->locvars[k].endpc > pc;
  return n;
}

/* the slots of the variables at 'pc', and those of a loop that ends there */
static uint64_t vlocals (const VScan *S, int pc) {
  const Proto *p = S->p;
  OpCode op = pc < p->sizecode ? GET_OPCODE(p->code[pc]) : OP_RETURN0;
  int n = (pc >= S->h && pc <= S->e + 1) ? S->nlocal[pc - S->h] : vnlocal(p, pc);
  if ((op == OP_FORLOOP || op == OP_TFORCALL) && !luaJ_mutated("t2.val.loopout"))
    n = GETARG_A(p->code[pc]) + (op == OP_FORLOOP ? 3 : 4);
  return VBIT(n) - 1;
}

/* can the loop from 'pc' to 'e' be left in the middle? */
static int vleft (const Instruction *code, int pc, int e) {
  int h = pc, t[2], n;
  for (; pc < e; pc++) {
    if ((n = vsuccs(code, pc, t)) == 0) return 1;
    while (n-- > 0) if (t[n] < h || t[n] > e) return 1;
  }
  return 0;
}

/* the pcs 'h' to 'e' of 'p'.  What cannot be compiled is found out only when a way
   leads there */
static const VScan *vscan (VC *V, const Proto *p, int h, int e) {
  TR *R = V->R;
  VScan *S;
  const Instruction *code = p->code;
  int pc, j, n, again;
  for (j = 0; j < V->nsc; j++)
    if (V->sc[j].p == p && V->sc[j].h == h && V->sc[j].e == e) return &V->sc[j];
  n = e - h + 1;
  if (p->maxstacksize > VSLOTS - 4 || p->sizelineinfo == 0 ||
      n > 600 || V->nsc >= VMAXFR) { R->why = "v:size"; return NULL; }
  S = &V->sc[V->nsc];
  S->p = p; S->h = h; S->e = e;
  S->live = (uint64_t *)tmem(R, (size_t)(n + 1) * 4 * sizeof(uint64_t));
  S->lend = (int *)tmem(R, (size_t)(n + 1) * sizeof(int));
  S->nlocal = (unsigned char *)tmem(R, (size_t)n + 1);
  if (!S->live || !S->lend || !S->nlocal) return NULL;
  S->set = S->live + n + 1; S->kill = S->set + n + 1; S->up = S->kill + n + 1;
#define L_(pc)	((pc) - h)
  for (pc = h, again = 0; pc <= e; pc++) {
    int t[2];
    for (j = vsuccs(code, pc, t); j-- > 0; )
      if (t[j] <= pc) {
        if (t[j] < h || (S->lend[L_(t[j])] != 0 && GET_OPCODE(code[pc]) != OP_JMP)) {
          R->why = "v:loops"; return NULL;
        }
        S->lend[L_(t[j])] = pc; again = 1;
      }
  }
  for (pc = again ? h : e + 1; pc <= e; pc++) {  /* (it has loops) does a 'goto' enter one in the middle? */
    int t[2];
    if (GET_OPCODE(code[pc]) == OP_TFORPREP) continue;  /* (to its end) */
    for (j = vsuccs(code, pc, t); j-- > 0; )
      for (n = pc + 1; n < t[j] && n <= e; n++)
        if (S->lend[L_(n)] >= t[j] && !luaJ_mutated("t2.val.middle")) {
          R->why = "v:loops"; return NULL;
        }
  }
  /* what loops write; inner ones come later */
  for (pc = e; pc >= h; pc--) {
    int end = S->lend[L_(pc)];
    for (j = pc; end != 0 && j <= end; j++) {
      Instruction i = code[j];
      OpCode op = GET_OPCODE(i);
      if (S->lend[L_(j)] > end) { R->why = "v:loops"; return NULL; }
      if (j > pc && S->lend[L_(j)]) {
        S->set[L_(pc)] |= S->set[L_(j)]; S->kill[L_(pc)] |= S->kill[L_(j)];
        j = S->lend[L_(j)];
        if (GET_OPCODE(code[j]) != OP_FORLOOP) continue;
        i = code[j]; op = OP_FORLOOP;
      }
      S->set[L_(pc)] |= vsets(i);
      if (op == OP_SETTABLE || op == OP_SETI) S->kill[L_(pc)] |= 3 | VBIT(VK_NUM);
      else if (op == OP_SETUPVAL) S->kill[L_(pc)] |= (uint64_t)7 << VK_UPV(1) | VBIT(VK_UPNUM);
      else if (SETSFIELD(i))
        S->kill[L_(pc)] |= VBIT(VK_FIELD(tsvalue(&p->k[GETARG_B(i)])));
    }
  }
  /* registers that are read later, or are variables that can be seen */
  for (j = 0; j < p->sizelocvars && p->locvars[j].startpc <= e + 1; j++) {
    int from = p->locvars[j].startpc, end = p->locvars[j].endpc;
    if (end <= h || end <= from) continue;
    S->nlocal[from < h ? 0 : L_(from)]++;
    if (end <= e + 1) S->nlocal[L_(end)]--;
  }
  for (pc = h; pc <= e + 1; pc++) {
    if (pc > h) S->nlocal[L_(pc)] = (unsigned char)(S->nlocal[L_(pc)] + S->nlocal[L_(pc) - 1]);
    S->live[L_(pc)] = vlocals(S, pc);
  }
  do {
    again = 0;
    for (pc = e; pc >= h; pc--) {
      int t[2], m = vsuccs(code, pc, t);
      Instruction i = code[pc];
      OpCode op = GET_OPCODE(i);
      uint64_t u = 0, old = S->live[L_(pc)];
      for (j = 0; j < m; j++)
        if (t[j] >= h && t[j] <= e + 1)  /* (TESTSET sets its slot only when it jumps) */
          u |= S->live[L_(t[j])] &
               ~(op == OP_TESTSET && t[j] != pc + 2 && !luaJ_mutated("t2.val.testset") ? vsets(i) : 0);
        else u |= vlocals(S, t[j]);  /* (loops are no parts of expressions) */
      if (op != OP_FORLOOP && op != OP_FORPREP && op != OP_TESTSET) u &= ~vsets(i);
      u |= vuses(i);
      if ((op == OP_RETURN || op == OP_TAILCALL) && TESTARG_k(i) &&
          !luaJ_mutated("t2.val.closes")) u |= vlocals(S, pc);  /* upvalues of others */
      if (m == 0) old = S->live[L_(pc)] = u;  /* (variables end here) */
      if (u & ~old) {
        S->live[L_(pc)] = u | old;
        again |= S->lend[L_(pc)] != 0;
      }
    }
  } while (again);
#undef L_
  V->nsc++;
  return S;
}

/* the slot of the function of a frame; before its R[0] are its extra arguments */
#define VFUNC(F)	((F)->off - (F)->va - 1)

/* 'on': which slots of all frames are read after 'pc' of the frame, or in those around
   it */
static void vlive (const VC *V, int pc, unsigned char *on) {
  const VFrame *F = VF;
  uint64_t l = 0;
  int s, end = V->top;
  for (;; F = &V->fr[F->parent]) {
    l |= pc >= F->sc->h && pc <= F->sc->e + 1 ? F->sc->live[pc - F->sc->h] : vlocals(F->sc, pc);
    for (s = F->off; s < end; s++)
      on[s] = (unsigned char)(s - F->off < VSLOTS && (l >> (s - F->off) & 1));
    if (F->parent < 0) return;
    for (s = end = VFUNC(F); s < F->off; s++) on[s] = 1;
    l = vlocals(V->fr[F->parent].sc, F->callpc); pc = F->callpc + 1;
  }
}

/* }====================================================== */


/*
** {======================================================
** The table
** =======================================================
*/

static VR vrd (VC *V, VState *q, int s);
static VR vsnapnow (VC *V);
static VR vonlyflt (VC *V, VR r);
static void vchanges (VC *V, int which, uint64_t m);
static VR vkint (VC *V, lua_Integer i);
static VR vkbits (VC *V, int ty, uint64_t b);
static VR vemit (VC *V, int op, int ty, int a, int b, int c, int k, int mem);
#define PURE(op,ty,a,b,k)	vemit(V, op, ty, a, b, 0, k, -1)
/* what is so as long as no table changes its layout, size or metatable; or a tag */
#define WORLD(op,ty,a,b,k)	vemit(V, op, ty, a, b, 0, k, VK_WORLD)
#define TAGGED(op,ty,a,b,k)	vemit(V, op, ty, a, b, 0, k, VK_TAGS)
#define UPAT(op,ty,a,k)	vemit(V, op, ty, a, 0, 0, k, VK_UPAT)
#define ARRAYOF(t)  \
	vemit(V, VO_PTR, TY_TAB, t, 0, 0, (int)offsetof(Table, array), VK_ARR)
#define RDS(s)	vrd(V, &V->st, s)

static int vdom (const VC *V, int a, int b) {
  while (b > a) b = V->bl[b].idom;  /* (it is less) */
  return a == b;
}

static int newblock (VC *V, int idom) {
  VBlock *b = &V->bl[V->nb];
  if (V->nb >= VMAXBL - 1) { V->R->why = "v:blocks"; return 0; }
  memset(b, 0, sizeof(*b));
  b->idom = (VR)idom; b->loop = (VR)V->cur; b->era = V->st.era;
  b->depth = (VR)(V->nb > 0 ? V->bl[idom].depth + 1 : 0);
  return V->nb++;
}

static void vfall (VC *V, int b, int to) {
  V->bl[b].term = VT_FALL; V->bl[b].succ[0] = (VR)to;
  V->bl[to].pred[V->bl[to].np++] = (VR)b;
}

/* The type of a slot after a VO_T1 is a guess, from what an earlier turn left there, and
   so may be that of a VO_TMP.  Until something depends on it, an operation that wants
   another one may set it */
#define VGUESSED(r)	(VI(r)->op == VO_SLOT || VI(r)->op == VO_TMP)
#define VDECIDED(r)	((void)(VGUESSED(r) && (VI(r)->ver = 1)))
static void vwant (VC *V, VR r, int ty) {
  if (VGUESSED(r) && VI(r)->ver == 0) {
    VI(r)->ty = (unsigned char)ty; V->ex[r] = NULL;
  }
}

static VR append (VC *V, int op, int ty, int a, int b, int c, int k, int block) {
  VIns *i = &V->ir[V->n];
  if (V->n >= VMAXIR - 1) { V->R->why = "v:values"; return 1; }
  memset(i, 0, sizeof(*i));
  i->op = (unsigned char)op; i->ty = (unsigned char)ty;
  i->a = (VR)a; i->b = (VR)b; i->c = (VR)c; i->k = k; i->block = (VR)block;
  i->from = V->f << 24 | V->pc;
  if (op > VO_SLOT && op != VO_PUT) { VDECIDED(a); VDECIDED(b); VDECIDED(c); }
  i->prev = V->chain[op]; V->chain[op] = (VR)V->n;
  V->ex[V->n] = NULL; V->ity[V->n] = 0;
  if (op == VO_PHI) { i->next = V->bl[block].phi; V->bl[block].phi = (VR)V->n; }
  else if (op != VO_K && op != VO_OBJ) {
    VBlock *B = &V->bl[block];
    VR *at = B->last ? &VI(B->last)->next : &B->first;
    if (B->last && VI(B->last)->op == VO_CMP) {  /* (a slot: before the end) */
      for (at = &B->first; *at != B->last; at = &VI(*at)->next) ;
      i->next = B->last;
    }
    else B->last = (VR)V->n;
    *at = (VR)V->n;
  }
  return (VR)V->n++;
}

static VR vkbits (VC *V, int ty, uint64_t b) {
  VR r;
  for (r = V->chain[VO_K]; r; r = VI(r)->prev)
    if (V->kv[VI(r)->k] == b && VI(r)->ty == ty) return r;
  V->kv[V->nk] = b;
  return append(V, VO_K, ty, 0, 0, 0, V->nk++, 0);
}
static VR vkint (VC *V, lua_Integer i) { return vkbits(V, TY_INT, (uint64_t)i); }
static VR vkflt (VC *V, lua_Number x) {
  uint64_t b; memcpy(&b, &x, 8); return vkbits(V, TY_FLT, b);
}

/* the type of a value */
static int vtypeof (const TValue *o) {
  int ty;
  for (ty = TY_NIL; o && ty > 0; ty--)
    if (vtags[ty] == (VEITHER(ty) ? rawtt(o) | 0x10 : rawtt(o)) && ty != TY_MIX)
      return ty;
  return 0;
}

/* a field that is read had a value with this tag: a type that was not seen there? */
static int vnewtype (TRFb *f, int tag) {
  TValue u;
  int is;
  settt_(&u, cast_byte(tag));
  is = 1 << (isabstkey(&u) ? TY_POS : vtypeof(&u));  /* (nil, but inherited) */
  if (f->slot & is) return 0;
  f->slot |= (short)is;
  return 1;
}

/* a constant; an object must not die before the region */
static VR vkval (VC *V, const TValue *o) {
  int ty = vtypeof(o);
  VR r = vkbits(V, ty, ty == TY_NIL ? 0 : ty == TY_BOOL ? (uint64_t)ttistrue(o) :
                       l_castS2U(val_(o).i));
  if (iscollectable(o)) V->ex[r] = gcvalue(o);
  return r;
}
#define vkbool(V,b)	vkbits(V, TY_BOOL, (uint64_t)(b))

static VR vfloatof (VC *V, VR r, VState *q, int pc, VR *tag);
static int vtest (VC *V, int pc, VR x, VR y, int cond);
static void vgoto (VC *V, int pc, int cold);
static void vbranch (VC *V, int cond, VR a, VR b, int *yes, int *no);
static int vtop (VC *V, int to);

/* what a failed check at 'key' (as in 'vwhy') has taught, or NULL */
static const TRFb *vfact (const VC *V, const void *key) {
  const TRFb *f = V->R->v->fb, *e = f + V->R->v->nfb;
  for (; f < e; f++) if (f->key == key) return f;
  return NULL;
}

/* the type to expect there when 'ty' was seen: a number of either type if a check for
   that one failed before, or for floats: integers among them seldom are all */
static int vexpect (const VC *V, const void *key, int ty) {
  const TRFb *f = ISNUMTY(ty) ? vfact(V, key) : NULL;
  return f != NULL && (f->here & (1 << ty | 1 << TY_FLT)) ? TY_MIX : ty;
}

/* that of a way out before 'pc' */
static uint64_t vwaykey (const VC *V, int f, int pc) {
  return ADDR(V->fr[f].code + pc) | OWN_WAY;
}

/* the frame of slot 's' at the exit 'sn', and where that frame is */
static const VFrame *vslotof (const VC *V, int sn, int s, int *pc) {
  const VFrame *F = &V->fr[V->sn[sn].f];
  *pc = V->sn[sn].pc;
  for (; F->parent >= 0 && s < VFUNC(F); F = &V->fr[F->parent]) *pc = F->callpc;
  return F;
}

/* the key of the check of slot 's' at the exit 'sn': the same in all versions and
   regions */
static const void *vslotkey (const VC *V, int sn, int s) {
  int pc;
  const VFrame *F = vslotof(V, sn, s, &pc);
  return (const void *)(uintptr_t)(OWN_SLOT | ADDR(F->code + pc) |
                                   (uint64_t)((s - F->off) & 0xff) << 48);
}

/* two numbers of either type meet at the start of a block: floats, and what says
   that they are integers */
static VR vphinum (VC *V, VR a, VR b, VR ta, VR tb, int blk) {
  if (a != b) a = append(V, VO_PHI, TY_FLT, a, b, 0, 0, blk);
  if (ta != tb) ta = append(V, VO_PHI, TY_INT, ta, tb, 0, 0, blk);
  return append(V, VO_NUM, TY_MIX, a, ta, 0, 0, blk);
}

/* the type that 'r' has if it is not nil, or 0: it may not be in a VO_OPT */
static int voptty (const VC *V, VR r) {
  if (VI(r)->ty == TY_OPT) r = VI(r)->a;
  return VI(r)->ty <= TY_TAB ? VI(r)->ty : 0;
}

/* 'r', of type 'ty' or nil, or a VO_OPT: its value, and in 'is' if there is one */
static VR voptof (VC *V, VR r, int ty, VR *is) {
  VDECIDED(r);
  if (VI(r)->ty == TY_OPT) { *is = VI(r)->b; return VI(r)->a; }
  *is = vkint(V, VI(r)->ty != TY_NIL);
  return VI(r)->ty == TY_NIL ? vkbits(V, ty, 0) : r;
}

/* the type that both 'u' and 'v' have where they are not nil, or 0 */
static int vcanopt (const VC *V, VR u, VR v) {
  int ty = voptty(V, VI(u)->ty == TY_NIL ? v : u);
  return (VI(u)->ty == TY_NIL || voptty(V, u) == ty) &&
         (VI(v)->ty == TY_NIL || voptty(V, v) == ty) ? ty : 0;
}

/* 'u' and 'v' of 'vcanopt' meet at the start of block 'blk' */
static VR vphiopt (VC *V, VR u, VR v, int blk) {
  int ty = vcanopt(V, u, v);
  VR x, a, b;
  x = VI(u)->ty == TY_NIL ? v : u;
  x = VI(x)->ty == TY_OPT ? VI(x)->a : x;
  u = voptof(V, u, ty, &a); v = voptof(V, v, ty, &b);
  u = append(V, VO_PHI, ty, u, v, 0, 0, blk);
  V->ex[u] = V->ex[x];
  if (a != b) a = append(V, VO_PHI, TY_INT, a, b, 0, 0, blk);
  return append(V, VO_OPT, TY_OPT, u, a, 0, 0, blk);
}

/* the current way is one where the VO_OPT 'r' has a value ('is'), or has none */
static VR vsettle (VC *V, VR r, int is) {
  VR v = VI(r)->a;
  int s;
  if (!is) v = append(V, VO_NONE, TY_NIL, r, 0, 0, 0, V->st.block);
  else if (VI(v)->ty == TY_TAB) {  /* (its loads must not go before the test) */
    int at = V->at, floor = V->floor;
    V->floor = V->st.block;
    v = PURE(VO_SOME, TY_TAB, v, 0, r);
    V->ex[v] = V->ex[VI(r)->a];
    V->at = at; V->floor = floor;
  }
  for (s = 0; s < V->top; s++) {
    VR q = V->st.s[s];
    if (q == r || (q != VDEAD && (q & VLAZY) && V->lp[q & 0xff].phiof[s] == r))
      V->st.s[s] = v;
  }
  return is ? v : vkbits(V, TY_NIL, 0);
}

/* the value of any type that 'r' is, or was before its type was asked for ('vtyped_'); or 0 */
static VR vanyof (const VC *V, VR r) {
  if (VI(r)->op == VO_NUM) r = VI(r)->a;
  if (VI(r)->op == VO_TMP) r = VI(r)->a;
  return VI(r)->ty == TY_WAYS ? r : 0;
}

/* where two ways meet that 'vsettle' parted: what 'u' and 'v' were before, or 0 */
static VR vunsettle (const VC *V, VR u, VR v) {
  VR r;
  if (u == 0 || v == 0 || u == VDEAD || v == VDEAD || ((u | v) & VLAZY)) return 0;
  if ((r = vanyof(V, u)) != 0 && r == vanyof(V, v)) return r;
  if (VI(u)->op == VO_NONE) { VR t = u; u = v; v = t; }
  if (VI(v)->op != VO_NONE) return 0;
  r = VI(v)->a;
  return u == VI(r)->a || (VI(u)->op == VO_SOME && VI(u)->k == r) ? r : 0;
}

/* is 'r' in slot 's' of the memory, as in the whole era? */
static int vinslot (const VC *V, VR r, int s) {
  if (VI(r)->op == VO_NUM) r = VI(r)->a;
  if (VI(r)->op == VO_OPT) r = VI(r)->b;  /* (a VO_SLOTV has this one with it) */
  return (VI(r)->op == VO_SLOT || VI(r)->op == VO_SLOTN || VI(r)->op == VO_SLOTIS ||
          VI(r)->op == VO_SLOTA) &&
         VI(r)->k == s;
}

/* is this a case for the old compiler: what a check of its own met, or one here that
   failed again although it was changed? */
static int vnolearn (const TRFb *f) {
  OpCode op;
  if (f->ty != FB_OWN) return 1;
  if (f->ty == FB_OWN && ((uintptr_t)f->key & OWN_ANY)) return 0;  /* ('vnotany') */
  if (f->key && !((uintptr_t)f->key & (OWN_SLOT | OWN_WAY))) {
    op = GET_OPCODE(*(const Instruction *)f->key);
    if ((op == OP_SETTABLE || op == OP_SETI) && !(f->here & OWN_STUCK))
      return 0;  /* (VO_SET takes all but keys that are no integers) */
    if ((op == OP_GETFIELD || op == OP_GETTABUP || op == OP_SELF ||
         op == OP_GETTABLE || op == OP_GETI) && !(f->here & OWN_STUCK))
      return 0;  /* ('vanyfield', and 'vitem' gives a TY_WAYS) */
    if ((op == OP_SETFIELD || op == OP_SETTABUP || op == OP_TFORCALL ||
         op == OP_TFORPREP) && !(f->here & OWN_STUCK))
      return 0;  /* (one of any type, 'vnamed'; 'ventries') */
    if (op == OP_CALL && !(f->here & OWN_STUCK) &&
        GET_OPCODE(((const Instruction *)f->key)[1]) == OP_TFORPREP) return 0;  /* ('veach') */
  }
  if (f->here & OWN_AGAIN) return 1;
  if (!(f->here >> 3 & 1)) return 0;  /* (it was no number of either type) */
  if ((uintptr_t)f->key & (OWN_SLOT | OWN_WAY)) return 1;
  op = GET_OPCODE(*(const Instruction *)f->key);
  return op != OP_GETTABLE && op != OP_GETI && op != OP_CALL;  /* (table.remove) */
}

/* the type that a slot has if it is no nil, when it had the types 'seen' and one of the
   first three is the only one beside nil; or 0 */
static int voptseen (int seen) {
  int ty;
  for (ty = TY_TAB; ty > 0 && seen != (1 << ty | 1 << TY_NIL); ty--) ;
  return ty;
}

static void vputspare (VC *V, VR r, int k, int b);

/* the types (a bit each) that tier 1 saw the instruction at 'pc' of 'p' give */
static int vt1saw (const Proto *p, int pc) {
  uint32_t m = luaJ_t1saw(p, pc);
  int b, types = 0;
  for (b = 0; m >> b; b++)
    if (m >> b & 1) {
      TValue u;
      settt_(&u, cast_byte(b == 20 || (b >= 4 && b <= 8) ? ctb(b) : b));
      types |= 1 << (ttisnil(&u) ? TY_NIL : vtypeof(&u));
    }
  return types;
}

/* the types that slot 's' had in tier 1 at the exit 'sn', if an instruction just before
   gives its value; or else 0 */
static int vslotsaw (const VC *V, int sn, int s) {
  int k, pc;
  const VFrame *F = vslotof(V, sn, s, &pc);
  s -= F->off;
  for (k = pc - 1; k >= 0 && k > pc - 6; k--) {
    Instruction i = F->code[k];
    OpCode op = GET_OPCODE(i);
    if (testAMode(op) && GETARG_A(i) == s) return vt1saw(F->sc->p, k);
    if (op == OP_CALL && s > GETARG_A(i)) return 0;
    if (op == OP_SELF && s == GETARG_A(i) + 1) return 0;
    if (op == OP_JMP || VISCMP(op) || op == OP_FORLOOP || op == OP_TFORLOOP ||
        op == OP_TFORCALL || op == OP_LOADNIL) return 0;
  }
  return 0;
}

/* the type that is expected of slot 's' at the start of era 'e', and the object: as a
   failed check has taught ('*f'), as before it, or else as seen; 0: none.  TY_OPT: '*opt'
   or nil */
static int vsaw (const VC *V, int e, int s, void **ex, const TRFb **f, int *opt) {
  TR *R = V->R;
  TRFb *g;
  const TValue *o = s < R->nr ? frameval(R, s) : s2v(R->base + s);  /* (an inlined function's:
                                      what a call of it left there; no dead objects, see
                                      'traversethread') */
  const void *key = vslotkey(V, V->er[e].snap, s);
  VR r;
  int ty, saw;
  if ((*f = g = (TRFb *)(uintptr_t)vfact(V, key)) != NULL) {
    TValue u;  /* (what was there when it failed) */
    if (vnolearn(g)) return 0;
    settt_(&u, cast_byte(g->nc));
    g->slot |= (short)(1 << vtypeof(&u));
    if ((ty = *opt = voptseen(g->slot)) != 0) settt_(&u, vtags[ty]);
    *ex = (o && rawtt(o) == rawtt(&u) && iscollectable(o)) ? gcvalue(o) : NULL;
    if (ty) return TY_OPT;
    ty = vtypeof(&u);  /* (what failed may have been left there by others) */
    return ISNUMTY(ty) && (g->here >> ty & 1) ? TY_MIX : ty;
  }
  for (; (r = V->er[e].old[s]) == 0 && e != 0; e = V->er[e].up) ;
  if (r == 0 || r == VDEAD || VI(r)->ty == TY_WAYS) {
    if (s >= R->nr && (R->base + s >= R->L->stack_last.p || ttisnil(o)))
      o = (V->f > 0 && VF->sc->p == R->p && s >= VF->off) ? frameval(R, s - VF->off) : NULL;
    ty = vtypeof(o);
    *ex = ty != 0 && (iscollectable(o) || ttislcf(o)) ? val_(o).p : NULL;
  }
  else {
    ty = VI(r)->ty;
    *ex = ty == TY_CFN && ISK(r) ? (void *)(uintptr_t)KINT(r) : V->ex[r];
    if (ty == TY_OPT) {
      ty = o && ttisnil(o) ? TY_NIL : VI(VI(r)->a)->ty; *ex = V->ex[VI(r)->a];
    }
  }
  if (ty == TY_MIX) ty = (o && ttisinteger(o)) ? TY_INT : TY_FLT;
  if ((saw = vslotsaw(V, V->er[e].snap, s)) == 0) return ty;
  if (saw == (1 << TY_INT | 1 << TY_FLT)) return TY_MIX;
  if ((*opt = voptseen(saw)) != 0) {
    if (ty != *opt) *ex = NULL;
    return TY_OPT;
  }
  if (!(saw & 1 << ty)) {  /* (what is there now is of another place) */
    for (ty = 1; !(saw & 1 << ty); ty++) ;
    *ex = NULL;
  }
  return ty;
}

/* 'r', of any type, goes to a new spare slot at the end of block 'b' */
static int vanyto (VC *V, VR r, int b) {
  int k = V->tmp ? V->tmp : 1;
  if (k >= VMAXSPARE) { V->R->why = "v:types"; return 1; }
  V->tmp = k + 1;
  vputspare(V, r, k, b);
  return k;
}

/* the value of slot 's' in the state 'q'.  Those of a loop are made here, when
   they are asked for the first time */
static VR vrd (VC *V, VState *q, int s) {
  VR r = q->s[s];
  const TRFb *b;
  void *ex;
  int e, ty, opt;
  if (r == VDEAD) { V->R->why = "v:dead"; return 1; }
  if (r & VLAZY) {
    VLoop *L = &V->lp[r & 0xff];
    if (L->phiof[s] == 0) {
      const VFrame *F = &V->fr[L->f];
      VR in = vrd(V, &L->in, s), tag;
      const VSeen *was = s >= F->off && s - F->off < VSLOTS && s < VFLD ?
                         &F->seen[L->head - F->sc->h] : NULL;
      int num = was && (was->num >> (s - F->off) & 1);
      int has = VI(in)->ty == TY_OPT ? voptty(V, in) : 0;
      if (VI(in)->ty != TY_OPT)
        for (has = TY_TAB; has > 0 && !(was && was->opt[has - 1] >> (s - F->off) & 1 &&
             (VI(in)->ty == has || VI(in)->ty == TY_NIL)); has--) ;
      if (VI(in)->ty == TY_WAYS || (!has && num && !ISNUM(in))) {  /* (its other operand
                                                                    is a VO_PUT, too) */
        L->phiof[s] = append(V, VO_ANY, TY_WAYS, 0, 0, 0, vanyto(V, in, L->pre), L->first);
        V->ity[L->phiof[s]] = VI(in)->ty == TY_WAYS ? V->ity[in] : TY_NIL;
      }
      else if (has) {  /* (its other operand: 'vclose') */
        VR x = voptof(V, in, has, &tag);
        x = append(V, VO_PHI, has, x, 0, 0, 0, L->first);
        V->ex[x] = V->ex[in];
        tag = append(V, VO_PHI, TY_INT, tag, 0, 0, 0, L->first);
        L->phiof[s] = append(V, VO_OPT, TY_OPT, x, tag, 0, 0, L->first);
      }
      else if (VI(in)->ty == TY_MIX || num) {
        int f = V->f, cur = V->cur;
        V->f = L->f; V->cur = L->outer;
        in = vfloatof(V, in, &L->in, L->head, &tag);
        V->f = f; V->cur = cur;
        L->phiof[s] = vphinum(V, in, 0, tag, 0, L->first);
      }
      else L->phiof[s] = append(V, VO_PHI, VI(in)->ty, in, 0, 0, 0, L->first);
      V->ex[L->phiof[s]] = V->ex[in];
      L->slots[L->nphi++] = (unsigned char)s;
    }
    return L->phiof[s];
  }
  if (r != 0) return VI(r)->op == VO_NONE ? vkbits(V, TY_NIL, 0) : r;
  e = V->bl[q->block].era;
  for (r = V->chain[VO_SLOT]; r >= V->er[e].from; r = VI(r)->prev)
    if (VI(r)->k == s && V->bl[VI(r)->block].era == e) return r;
  for (r = V->chain[VO_NUM]; r >= V->er[e].from; r = VI(r)->prev)
    if (vinslot(V, r, s) && V->bl[VI(r)->block].era == e) return r;
  for (r = V->chain[VO_OPT]; r >= V->er[e].from; r = VI(r)->prev)
    if (vinslot(V, r, s) && V->bl[VI(r)->block].era == e) return r;
  for (r = V->chain[VO_SLOTA]; r >= V->er[e].from; r = VI(r)->prev)
    if (vinslot(V, r, s) && V->bl[VI(r)->block].era == e) return r;
  ty = vsaw(V, e, s, &ex, &b, &opt);
  if (ty == 0) {
    const TValue *o = s < V->R->nr ? frameval(V->R, s) : NULL;
    int k = V->tmp ? V->tmp : 1;
    if (b == NULL || k >= VMAXSPARE) { V->R->why = "v:slot type"; return 1; }
    V->tmp = k + 1;
    r = append(V, VO_SLOTA, TY_WAYS, 0, 0, 0, s, V->er[e].block);
    VI(r)->d = (VR)k;
    V->ity[r] = (unsigned char)vtypeof(o);  /* (a guess) */
    V->ex[r] = (o && (iscollectable(o) || ttislcf(o))) ? val_(o).p : NULL;
    return r;
  }
  if (ty == TY_OPT) {
    r = append(V, VO_SLOTIS, TY_INT, 0, 0, opt, s, V->er[e].block);
    VI(r)->d = V->er[e].snap;
    e = V->er[e].block;
    ty = append(V, VO_SLOTV, opt, 0, 0, 0, s, e);
    V->ex[ty] = ex;
    return append(V, VO_OPT, TY_OPT, ty, r, 0, 0, e);
  }
  r = append(V, ty == TY_MIX ? VO_SLOTN : VO_SLOT, ty == TY_MIX ? TY_FLT : ty,
             0, 0, 0, s, V->er[e].block);
  VI(r)->d = V->er[e].snap; V->ex[r] = ex;
  if (b != NULL) VI(r)->ver = 2;  /* (no guess) */
  if (ty != TY_MIX) return r;
  return append(V, VO_NUM, TY_MIX, r, append(V, VO_SLOTI, TY_INT, 0, 0, 0, s,
                V->er[e].block), 0, 0, V->er[e].block);
}
#define RDW(a)	RDS(VF->off + (a))  /* register 'a' of the frame */
/* the same, but no TY_WAYS: that has the type that it had when a check failed here, or
   that a test of 'type' asked for */
#define RDO(a)	vnotany(V, VF->off + (a))
static VR vtmp (VC *V, VR g, int at, int ty, VR sn);
static VR vnotany (VC *V, int s) {
  VR r = RDS(s), any = r, sn;
  const void *key = (const void *)(uintptr_t)(ADDR(VF->code + V->pc) | OWN_ANY);
  const TRFb *f;
  int ty = V->ity[r], j;
  if (VI(r)->ty != TY_WAYS || V->R->why) return r;
  if ((f = vfact(V, key)) != NULL) {
    TValue u;
    settt_(&u, cast_byte(f->nc));
    ty = (f->here & OWN_AGAIN) ? 0 : vexpect(V, key, vtypeof(&u));
  }
  else if (ty == 0) ty = TY_FLT;  /* (it will tell) */
  if (ty == 0) { V->R->why = "v:any"; return 1; }
  sn = vsnapnow(V);
  j = V->n;
  r = vtmp(V, any, 0, ty, sn);
  if (V->R->why) return 1;
  if (ty == V->ity[any]) V->ex[j] = V->ex[any];
  for (j = 0; j < V->top; j++) if (V->st.s[j] == any) V->st.s[j] = r;
  return r;
}
static VR vsome (VC *V, VR r);
#define RD(a)	vsome(V, RDO(a))  /* the same, but no nil if it is a VO_OPT */
static VR vinheritm (VC *V, VR m, const TString *key);
static void vhasnt (VC *V, VR m, TMS e);
static void vwrite (VC *V, int op, int ty, VR a, VR b, VR c, VR d, int k, int mem);
#include "ljit_r_vobj.h"

/* the slots from 'lo' on whose bits are in 'l' have in 'q' what they must have
   after an exit */
static void vsnapslots (VC *V, VState *q, int lo, uint64_t l) {
  for (; l != 0; l >>= 1, lo++) {
    VR r = q->s[lo];
    if (!(l & 1) || r == 0) continue;
    if (r == VDEAD) { V->R->why = "v:dead"; continue; }
    r = vrd(V, q, lo);
    if (vinslot(V, r, lo)) continue;
    V->se[V->nse].s = (VR)lo; V->se[V->nse++].v = VPAIR(r) ? VI(r)->a : r;
    if (VPAIR(r)) {
      V->se[V->nse].s = (VR)(VPAIR(r) | lo); V->se[V->nse++].v = VI(r)->b;
    }
  }
}

/* an exit to 'pc' of the frame with the slots of 'q' */
static VR vsnap (VC *V, int pc, VState *q) {
  const VFrame *F = VF;
  int at = V->nse, n = V->nsn, open = q->open == VOPENMEM ? 0 : q->open;
  uint64_t l = vlivemask(V, q, pc);
  if (n >= VMAXSN - 1 || at >= VMAXSE - 2 * VNAMES ||
      open - F->off > 63) {  /* (masks have 64 bits) */
    V->R->why = "v:exits"; return 1;
  }
  vsnapslots(V, q, F->off, l);
  for (; F->parent >= 0; F = &V->fr[F->parent]) {  /* and the frames around it */
    const VFrame *P = &V->fr[F->parent];
    vsnapslots(V, q, P->off, vlivearound(V, q, F));
    vsnapslots(V, q, VFUNC(F), VBIT(F->va + 1) - 1);
  }
  if (V->nob) vsnapobs(V, q, at);
  if (V->nsn != n) return vsnap(V, pc, q);  /* (a value of a loop was made, whose check
                                              has an exit of its own in between) */
  V->sn[n].f = V->f; V->sn[n].pc = pc; V->sn[n].at = at; V->sn[n].n = V->nse - at;
  V->sn[n].x = -1; V->sn[n].open = open;
  V->nsn++;
  return (VR)n;
}
static VR vsnapnow (VC *V) {
  if (V->st.snap == 0) V->st.snap = vsnap(V, V->pc, &V->st);
  return V->st.snap;
}

/* an exit to 'pc' where all is in its slot */
static VR vempty (VC *V, int pc) {
  VState q;
  memset(&q, 0, sizeof(q));
  return vsnap(V, pc, &q);
}

/* are the places of store 's' and of a load surely different?  (The same index,
   or the same kind of field, but another constant) */
static int vapart (const VIns *s, int b, int k) { return s->b == b && s->k != k; }

/* 'r' is what 'vemit' gives, and 'how' it came by that: the same operation before, a store,
   a new one before a loop, or here.  Test builds check it in the region (ljit_r_vck.h) */
enum { VCSAME = 1, VCSTORED, VCMOVED, VCLOADED };
#if defined(LUAJ_T2CHECK)
static VR vverify (VC *V, int op, int ty, int a, int b, int c, int k, int mem, VR r, int how);
static int vverifycode (VC *V, VR r);
static int vckoff (void);
#define VERIFY(r,how)	vverify(V, op, ty, a, b, c, k, mem, r, how)
#define VERIFYROOM	(vckoff() ? 0 : 8)	/* slots above the frames for it */
#else
#define VERIFY(r,how)	((void)(how), r)
#define VERIFYROOM	0
#endif
/* A value that is given by its operation and its operands: one that was made
   before, or a new one before the outermost loop that changes nothing of it;
   not before block 'floor', where a check is that it needs.  'mem': its kind of
   memory, or -1 (it never changes).  'at': the block where it is */
static VR vemit (VC *V, int op, int ty, int a, int b, int c, int k, int mem) {
  int blk = V->st.block, l = V->cur, isc = VISCHK(op);
  int sk = (op != VO_LOAD && k >= VFIELD) ? k - VFIELD : k;  /* (as a store has it) */
  VBlock *B = &V->bl[blk];
  VR r, m = 0, snap = 0, from = V->er[B->era].from;
  if (V->R->why) return 1;
  if (mem >= 0) m = V->st.v[mem];
  for (;;) {
    for (r = V->chain[op]; r >= from; r = VI(r)->prev) {
      const VIns *i = VI(r);
      if (i->a == a && i->b == b && i->k == k && i->ty == ty && i->c == c &&
          i->ver == m && V->bl[i->block].era == B->era && vdom(V, i->block, blk)) {
        V->at = i->block; return VERIFY(r, VCSAME);
      }
    }
    if (mem < 0 || m == 0 || VI(m)->op != VO_STORE) break;
    if (VI(m)->a == a && VI(m)->b == b && VI(m)->k == sk) {
      V->at = blk; return VERIFY(VI(m)->c, VCSTORED);  /* what was stored there */
    }
    if ((VI(a)->op == VO_FIND && !luaJ_mutated("t2.val.findapart")) ||
        !vapart(VI(m), b, sk)) break;
    m = VI(m)->ver;
  }
  for (; l; l = V->lp[l].outer) {
    int pre = V->lp[l].pre;
    if (!vdom(V, VI(a)->block, pre) || !vdom(V, VI(b)->block, pre) ||
        !vdom(V, VI(c)->block, pre) || !vdom(V, V->floor, pre) ||
        !vdom(V, VF->floor, pre) ||
        (op == VO_LEN && blk != V->lp[l].first &&  /* (it writes the table's hint) */
         !luaJ_mutated("t2.val.len")) ||
        (mem >= 0 && (V->lp[l].kill >> mem & 1)) || V->lp[l].mem) break;
    blk = pre;
  }
#define EARLY(x)	(ISK(x) || VI(x)->block != blk || (x) < B->store)
  if (isc && blk == V->st.block && B->store && EARLY(a) && EARLY(b) && EARLY(c) &&
      EARLY(m) && !(B->late && V->floor == blk)) {
    /* a check goes before the first store: then all share one exit.  (Not what that
       store or a later one made of the world: 'm'; nor what needs a check behind it) */
    VR last = B->last, *at = B->before ? &VI(B->before)->next : &B->first;
    r = append(V, op, ty, a, b, c, k, blk);
    VI(last)->next = 0; B->last = last;
    VI(r)->next = *at; *at = r; B->before = r;
    VI(r)->ver = m; VI(r)->d = B->osnap;
    V->at = blk;
    return r;
  }
  if (isc) snap = (blk == V->st.block) ? vsnapnow(V) : V->bl[blk].snap;
  if (isc && blk == V->st.block && B->store) B->late = 1;
  r = append(V, op, ty, a, b, c, k, blk);
  VI(r)->ver = m; VI(r)->d = snap;
  V->at = blk;
  return VERIFY(r, blk == V->st.block ? VCLOADED : VCMOVED);
}
/* 'r' as another integer (0: none) plus the constant '*k' */
static VR vbase (VC *V, VR r, lua_Integer *k) {
  if (ISK(r)) { *k = KINT(r); return 0; }
  if (VI(r)->op == VO_ADD && ISK(VI(r)->b)) { *k = KINT(VI(r)->b); return VI(r)->a; }
  *k = 0;
  return r;
}

static VR vaddk (VC *V, VR a, lua_Integer k) {
  lua_Integer ka;
  a = vbase(V, a, &ka);
  k = intop(+, k, ka);
  return a == 0 ? vkint(V, k) : k == 0 ? a : PURE(VO_ADD, TY_INT, a, vkint(V, k), 0);
}

static VR viarith (VC *V, int op, VR a, VR b) {
  lua_Integer ka, kb;
  VR x, y;
  if (op == VO_ADD || op == VO_SUB) {  /* constants last */
    x = vbase(V, a, &ka); y = vbase(V, b, &kb);
    ka = (op == VO_ADD) ? intop(+, ka, kb) : intop(-, ka, kb);
    if (y == 0) return x == 0 ? vkint(V, ka) : vaddk(V, x, ka);
    if (x == 0) {
      if (op == VO_ADD) return vaddk(V, y, ka);
      return vaddk(V, PURE(VO_NEG, TY_INT, y, 0, 0), ka);
    }
    if (op == VO_ADD && x < y) { VR t = x; x = y; y = t; }
    return vaddk(V, PURE(op, TY_INT, x, y, 0), ka);
  }
  if (ISK(a) && ISK(b)) {
    ka = KINT(a); kb = KINT(b);
    switch (op) {
      case VO_MUL: return vkint(V, intop(*, ka, kb));
      case VO_BAND: return vkint(V, intop(&, ka, kb));
      case VO_BOR: return vkint(V, intop(|, ka, kb));
      case VO_BXOR: return vkint(V, intop(^, ka, kb));
      default: break;
    }
  }
  if (op == VO_SHL || op == VO_SHR) {  /* (by a constant: 0 to 63) */
    if (!ISK(b)) return PURE(op, TY_INT, a, b, 0);
    if ((kb = KINT(b)) < 0) { op = op == VO_SHL ? VO_SHR : VO_SHL; kb = intop(-, 0, kb); }
    if (l_castS2U(kb) > 63) return vkint(V, 0);
    return PURE(op, TY_INT, a, 0, (int)kb);
  }
  if (op == VO_MOD || op == VO_IDIV) {
    if (ISK(b) && KINT(b) <= 0) { V->R->why = "v:divisor"; return 1; }
    if (!ISK(b)) PURE(VO_NZ, 0, b, 0, 0);
  }
  else if (ISK(a) || (a < b && !ISK(b))) { VR t = a; a = b; b = t; }
  if (op == VO_MUL && ISK(b) && KINT(b) == 1) return a;
  return PURE(op, TY_INT, a, b, 0);
}

/* 'r', which is no nil where it is used now (a check) */
static VR vsome (VC *V, VR r) {
  if (VI(r)->ty != TY_OPT) return r;
  PURE(VO_IS, TY_INT, VI(r)->b, vkint(V, 1), 0);
  return vsettle(V, r, 1);
}

static VR vtoflt (VC *V, VR r) {
  if (VI(r)->ty == TY_FLT) return r;
  if (VI(r)->ty == TY_MIX) return VI(r)->a;
  if (ISK(r)) return vkflt(V, cast_num(KINT(r)));
  return PURE(VO_I2F, TY_FLT, r, 0, 0);
}

/* the same, for what an integer that is no float would change */
static VR vtoexact (VC *V, VR r) {
  int mix = VI(r)->ty == TY_MIX;
  r = vtoflt(V, r);
  if (mix && !ISK(r)) VI(r)->exact = 1;
  return r;
}

#define VL_MOD	0	/* rows of 'vlib' */
#define VL_POW	1
#define VL_LEN	2
#define VL_EQ	3
#define VL_LESS	4
#define VL_TABEQ	5
#define VL_HIDDEN	6
#define VL_JOIN	7
#define VL_CHARS	8
#define VL_CHAR	9
#define VL_TOI	10
#define VL_LTTAG	11
#define VL_NAMED	12
#define VL_FLOOR	(VL_NAMED + 1)
#define VL_CEIL	(VL_NAMED + 3)

/* a number as an integer of the same value (a check) */
static VR vtoint (VC *V, VR r) {
  lua_Integer n;
  if (VI(r)->ty == TY_INT) return r;
  if (ISK(r)) {
    if (luaV_flttointeger(knum(V, r), &n, F2Ieq)) return vkint(V, n);
    V->R->why = "v:no integer"; return 1;
  }
  return vemit(V, VO_LIBX, TY_INT, vtoexact(V, r), 0, 0, VL_TOI, -1);
}

/* a number as a float of the same value, and in 'tag' if it is an integer.  A check
   for that goes to the end of the way 'q', which is at 'pc' */
static VR vfloatof (VC *V, VR r, VState *q, int pc, VR *tag) {
  VState st;
  int at = V->pc;
  if (VI(r)->ty == TY_MIX) *tag = VI(r)->b;
  else *tag = vkint(V, VI(r)->ty == TY_INT ? LUA_VNUMINT : LUA_VNUMFLT);
  if (VI(r)->ty != TY_INT) return vtoflt(V, r);
  if (ISK(r)) {
    if (!fitsf(KINT(r))) V->R->why = "v:types";
    return vtoflt(V, r);
  }
  st = V->st; V->st = *q; V->pc = pc;
  PURE(VO_FIT, TY_INT, r, 0, 0);
  r = vtoflt(V, r);
  *q = V->st; V->pc = at;
  if (q != &V->st) V->st = st;
  return r;
}

/* a number of either type is a float here (a check) */
static VR vonlyflt (VC *V, VR r) {
  if (VI(r)->ty != TY_MIX) return r;
  PURE(VO_IS, TY_INT, VI(r)->b, vkint(V, LUA_VNUMFLT), 0);
  return VI(r)->a;
}

/* The number 'r' as a constant, or itself.  One in an outer variable, which no loop
   here changes ('local BASE = 1000' before the function), becomes one as a divisor
   ('want'), after a check before the loops; then it is one elsewhere, too */
static VR vouter (VC *V, VR r, int want) {
  const TValue *o = (const TValue *)V->ex[r];
  const TRFb *f = want ? vfact(V, VF->code + V->pc) : NULL;
  VR k;
  if (ISK(r) || VI(r)->ty != TY_INT || o == NULL) return r;
  for (k = V->chain[VO_IS]; k; k = VI(k)->prev)
    if (VI(k)->a == r && vdom(V, VI(k)->block, V->st.block)) return VI(k)->b;
  if (!want || !V->cur || V->bl[VI(r)->block].loop || !ttisinteger(o) || ivalue(o) <= 0 ||
      (f && (f->here & 1))) return r;
  k = vkint(V, ivalue(o));
  if (!luaJ_mutated("t2.val.outer")) PURE(VO_IS, TY_INT, r, k, 0);
  return k;
}

/* are both numbers? */
static int vnumbers (VC *V, VR a, VR b) {
  if (!ISNUM(a)) vwant(V, a, ISNUM(b) && VI(b)->ty == TY_INT ? TY_INT : TY_FLT);
  if (!ISNUM(b)) vwant(V, b, ISNUM(a) && VI(a)->ty == TY_INT ? TY_INT : TY_FLT);
  VDECIDED(a); VDECIDED(b);
  return ISNUM(a) && ISNUM(b);
}

static VR varith (VC *V, int op, VR a, VR b) {
  if (V->R->why) return 1;
  if (!vnumbers(V, a, b)) { V->R->why = "v:operand"; return 1; }
  a = vouter(V, a, 0);
  b = vouter(V, b, op == VO_DIV || op == VO_MOD || op == VO_IDIV);
  if (VI(a)->ty == TY_INT && VI(b)->ty == TY_INT && op != VO_DIV)
    return viarith(V, op, a, b);
  if (op > VO_IDIV) {
    a = vtoint(V, a); b = vtoint(V, b);
    return V->R->why ? 1 : viarith(V, op, a, b);
  }
  if (op != VO_DIV && VI(a)->ty != TY_FLT && VI(b)->ty != TY_FLT) {
    /* the result may be an integer: only where the float is the same number.  (Or'ed,
       the tags are that of an integer if both are) */
    VR ta, tb, f;
    a = vfloatof(V, a, &V->st, V->pc, &ta);
    b = vfloatof(V, b, &V->st, V->pc, &tb);
    if (V->R->why) return 1;
    f = varith(V, op, a, b);
    if (ta == vkint(V, LUA_VNUMINT)) ta = tb;
    else if (tb != vkint(V, LUA_VNUMINT) && ta != tb) ta = viarith(V, VO_BOR, ta, tb);
    if (op == VO_MOD || op == VO_IDIV ||  /* (a NaN or -0.0) */
        (op == VO_MUL && !(ISK(a) && knum(V, a) > 0) && !(ISK(b) && knum(V, b) > 0)))
      f = PURE(VO_FIX, TY_FLT, f, ta, 0);
    else PURE(VO_FIT, TY_FLT, f, ta, 0);
    return PURE(VO_NUM, TY_MIX, f, ta, 0);
  }
  a = vtoflt(V, a); b = vtoflt(V, b);
  if (op == VO_MOD) return PURE(VO_LIB, TY_FLT, a, b, VL_MOD);
  if ((op == VO_ADD || op == VO_MUL) && ISK(a)) {  /* (else the order counts: the
                                                 sign of a NaN) */
    VR t = a; a = b; b = t;
  }
  return PURE(op, TY_FLT, a, b, 0);
}

/* }====================================================== */


/*
** {======================================================
** Tables
** =======================================================
*/

static VR vload (VC *V, int ty, VR a, VR b, int k, int mem) {
  VR neg = b && ty != TY_BOOL ? PURE(VO_NEG, TY_INT, b, 0, 0) : 0;
  return vemit(V, VO_LOAD, ty, a, b, neg, k, mem);
}
static VR vmarker (VC *V);
/* a table that was made here, and since then nothing changed any type or layout */
#define ISFRESH(t)	(VI(t)->op == VO_NEW && VI(t)->ver == V->st.v[VK_TAGS])
enum { VB_TABLE = -1, VB_WATCH = -2 };  /* else: the number of an upvalue */

/* the loops around here change this, too: those that did not know it begin again.
   'which': 0: these kinds of memory; 1: these slots of the region's function */
static void vchanges (VC *V, int which, uint64_t m) {
  int l;
  for (l = V->cur; l; l = V->lp[l].outer) {
    const VLoop *L = &V->lp[l];
    if (L->mem || (m & ~(which ? L->up : L->kill)) == 0) continue;
    (which ? V->fr[L->f].sc->up : V->fr[L->f].sc->kill)[VAT_(L->f, L->head)] |= m;
    V->redo = l; V->R->why = "v:again";
  }
}

/* one that changes something: here, and no exit from before it is good after it */
static VR veffect (VC *V, int op, int ty, VR a, VR b, VR c, int k) {
  VBlock *B = &V->bl[V->st.block];
  VR before = B->last, r = append(V, op, ty, a, b, c, k, V->st.block);
  if (B->store == 0) { B->store = r; B->before = before; B->osnap = V->st.snap; }
  V->st.snap = 0;
  return r;
}

static void vwrite (VC *V, int op, int ty, VR a, VR b, VR c, VR d, int k, int mem) {
  VR r;
  vchanges(V, 0, VBIT(mem));
  r = veffect(V, op, ty, a, b, c, k);
  VI(r)->d = d; VI(r)->ver = V->st.v[mem];
  V->st.v[mem] = r;
}

static void vstore (VC *V, VR a, VR b, int k, VR v, int mem) {
  vwrite(V, VO_STORE, VI(v)->ty, a, b, v, b ? PURE(VO_NEG, TY_INT, b, 0, 0) : 0, k, mem);
}

/* what was read of memory of kind 'mem' does not hold any more */
static void vclobber (VC *V, int mem) {
  vchanges(V, 0, VBIT(mem));
  V->st.v[mem] = append(V, VO_NOP, 0, 0, 0, 0, 0, V->st.block);
}

/* the bit for the field at 'off' of tables like 'h'.  (Those of other layouts are other
   tables: the address of the nodes is read again when one may have changed) */
static uint64_t vfieldbit (const VC *V, Table *h, int off) {
  return VBIT(((unsigned)luaJ_givelid(V->R->L, h) * 13u + (unsigned)off / sizeof(Node)) % 64);
}

/* the tag of one of these fields is to be that of an integer, or a float.  Only from
   then on a change of such a tag is one of VK_TAG(TY_INT) and VK_TAG(TY_FLT): most
   fields hold always the same, or are read as a number of either type */
static void vnumtag (VC *V, uint64_t fields) {
  if ((V->nput & fields & ~V->ntag) && !luaJ_mutated("t2.val.numtag")) {
    vclobber(V, VK_TAG(TY_INT)); vclobber(V, VK_TAG(TY_FLT));
  }
  V->ntag |= fields;
}

/* the value of 'node', which may be any field, is of type 'ty': a check that stays here,
   if stores to fields do not know it ('vnumtag') */
static void vnodetag (VC *V, int ty, VR node) {
  if (ISNUMTY(ty)) {
    VR sn = vsnapnow(V), r = append(V, VO_TAG, ty, node, 0, 0, (int)offsetof(TValue, tt_),
                                    V->st.block);
    VI(r)->d = sn; VI(r)->ver = r;
  }
  else vemit(V, VO_TAG, ty, node, 0, 0, (int)offsetof(TValue, tt_), VK_TAG(ty));
}

/* A tag of type 'ty' (0: any; TY_MIX: a number) in a table became 'to', that of
   'field' if that is not 0 */
static void vtagged (VC *V, int ty, int to, VR r, uint64_t field) {
  int num = ISNUMTY(ty) || ty == TY_MIX, tonum = ISNUMTY(to) || to == TY_MIX, k;
  uint64_t m = VBIT(VK_TAGS);
  if (ty == 0) m |= VBIT(7) | VBIT(8) | VBIT(VK_NUM) | VBIT(VK_OTHER);
  else if (ty != TY_NIL && !num) m |= VBIT(VK_OTHER);
  if (num) {
    if (ty != TY_FLT && to != TY_INT) m |= VBIT(VK_TAG(TY_INT));
    if (ty != TY_INT && to != TY_FLT) m |= VBIT(VK_TAG(TY_FLT));
    if (!tonum) m |= VBIT(VK_NUM) | VBIT(VK_OTHER);
  }
  if (field) {
    V->nput |= field;
    if (!(V->ntag & field)) m &= ~(VBIT(VK_TAG(TY_INT)) | VBIT(VK_TAG(TY_FLT)));
  }
  vchanges(V, 0, m);
  for (k = 0; m >> k; k++) if (m >> k & 1) V->st.v[k] = r;
}

/* 'v' becomes the value at a + 8 * -b + k, with the tag at a + b + kt, where one of
   type 'ty' is ('vtagged') */
static void vassign (VC *V, VR a, VR b, int k, int kt, VR v, int ty, int mem,
                     uint64_t field) {
  int to = VI(v)->ty, tag = to != ty || to == TY_STR || to == TY_BOOL;  /* (strings
                                                                    have two tags) */
  VR r;
  if (to == TY_MIX) {
    vwrite(V, VO_PUTNUM, to, a, b, VI(v)->b, VI(v)->a,
           mem == VK_NUM ? kt + 1 - (int)sizeof(unsigned) : VFIELD + k, mem);
    r = V->st.v[mem];
  }
  else if (to == TY_NIL || to == TY_BOOL) {
    vwrite(V, VO_STAG, to, a, b, v, 0, kt, mem);
    r = V->st.v[mem];
  }
  else {
    vstore(V, a, b, k, v, mem);
    r = tag ? append(V, VO_STAG, to, a, b, v, kt, V->st.block) : 0;
  }
  if (to == ty && to != TY_MIX) return;
  if (!VISUP(mem)) vtagged(V, ty, to, r, field);
  else if (!luaJ_mutated("t2.val.uptag")) { vchanges(V, 0, VBIT(VK_UPTAG)); V->st.v[VK_UPTAG] = r; }
}

/* the type of the value with the tag at a + b + k, '*ty' being that of the one seen
   there: what was stored last, or else checked (0: any, that is not); 'up': that of
   an upvalue */
static void vchktag (VC *V, int *ty, VR a, VR b, int k, int up) {
  const VIns *i = VI(V->st.v[up ? VK_UPTAG : VK_TAGS]);
  if (i->op == VO_STAG && i->a == a && i->b == b && i->k == k) {
    *ty = i->ty; V->at = V->st.block;
  }
  else if (*ty) vemit(V, VO_TAG, *ty, a, b, 0, k, up ? VK_UPTAG : VK_TAG(*ty));
}

/* 'a' gets the object 'b': what the collector has to know; and more (VB_*) */
static void vbarrier (VC *V, VR a, VR b, int k) {
  int ty = VI(k == VB_WATCH ? a : b)->ty;
  if (ISPTR(ty) && ty != TY_CFN && ty != TY_LUD)
    append(V, VO_BARR, 0, a, b, 0, k, V->st.block);
}

/* 't' has the keys of the table that was seen, at the same nodes, and no others */
static int vlayout (VC *V, VR t) {
  Table *h = (Table *)V->ex[t];
  int id = 0;
  if (ISFRESH(t)) return 1;
  if (h == NULL || (!isdummy(h) && (id = luaJ_givelid(V->R->L, h)) == 0))
    return fail(V->R, "v:layout");
  if (id) WORLD(VO_LID, 0, t, 0, id);
  else PURE(VO_IS, 0, WORLD(VO_PTR, TY_INT, t, 0, (int)offsetof(Table, node)),
            vkint(V, (lua_Integer)(uintptr_t)h->node), 0);
  V->floor = V->at;
  return 1;
}

/* the metatable of 't', or 0 if there is none */
static VR vmeta (VC *V, VR t) {
  Table *h = (Table *)V->ex[t];
  VR m;
  if (ISFRESH(t) && VI(t)->exact == V->st.v[VK_WORLD]) return VI(t)->c;  /* (as it was
                                              set on this way, and in this turn) */
  m = WORLD(VO_PTR, TY_TAB, t, 0, (int)offsetof(Table, metatable));
  if (h == NULL || h->metatable == NULL) PURE(VO_IS, 0, m, vkint(V, 0), 0);
  else { PURE(VO_NZ, 0, m, 0, 0); V->ex[m] = h->metatable; }
  V->floor = V->at;
  return h && h->metatable ? m : 0;
}

/* the field 'key' of the table that was seen.  One that is absent is so in all tables of
   that layout; but not when the collector made a key dead (it had no value) */
static const TValue *vseenkey (VC *V, Table *h, const TString *key) {
  const TValue *o = luaH_Hgetshortstr(h, (TString *)(uintptr_t)key);
  unsigned i;
  if (isabstkey(o) && !luaJ_mutated("t2.val.deadkey"))
    for (i = 0; i < sizenode(h); i++)
      if (keyisdead(gnode(h, i))) V->R->why = "v:dead key";
  return o;
}
#define VEVENT(V,e)	(G((V)->R->L)->tmname[e])

/* the metatable 'm' (0: none) has no metamethod 'e' */
static void vhasnt (VC *V, VR m, TMS e) {
  int f = V->floor;
  if (m && vlayout(V, m) && !isabstkey(vseenkey(V, (Table *)V->ex[m], VEVENT(V, e))))
    V->R->why = "v:metamethod";
  V->floor = f;
}
static void vnometa (VC *V, VR t, TMS e) {  /* and 't' */
  int f = V->floor;
  VR m = vmeta(V, t);
  vhasnt(V, m, e);
  V->floor = f;
}

#define VALLK(k,step)	((step) * 256 + (k) + 127)	/* -127 <= k <= 128 */

/* the value of type 'ty' at a + 8 * -b + k, whose tag, at a + b + kt, was checked;
   'o': what was seen there */
static VR vtyped (VC *V, int ty, VR a, VR b, int k, int kt, int mem, const TValue *o) {
  VR r;
  if (ty == TY_NIL) return vkbits(V, TY_NIL, 0);
  r = vload(V, ty, a, b, ty == TY_BOOL ? kt : k, mem);
  if ((iscollectable(o) || ttislcf(o)) && V->ex[r] == NULL && vtypeof(o) == ty)
    V->ex[r] = val_(o).p;
  return r;
}

/* a counted loop around where 'x' is the index, or that plus ('*sub' -1: minus)
   something that it does not change ('*inv'), or 0 */
static int vinduct (VC *V, VR x, VR *inv, int *sub) {
  const VIns *i = VI(x);
  int l;
  *inv = 0; *sub = 1;
  for (l = V->cur; l; l = V->lp[l].outer) {
    const VLoop *L = &V->lp[l];
    if (L->a < 0 || L->left) continue;
    if (L->iv == 0) continue;
    if (L->iv == x) return l;
    if ((i->op != VO_ADD && i->op != VO_SUB) || ISK(i->b)) continue;
    if (i->a == L->iv && i->op == VO_ADD && vdom(V, VI(i->b)->block, L->pre)) {
      *inv = i->b; return l;
    }
    if (i->b == L->iv && vdom(V, VI(i->a)->block, L->pre)) {
      if (i->op == VO_SUB) *sub = -1;
      *inv = i->a; return l;
    }
  }
  return 0;
}

/* does a loop from the current one to 'l' change memory of kind 'mem'? */
static int vkills (const VC *V, int l, int mem) {
  int j;
  for (j = V->cur; j; j = V->lp[j].outer) {
    if (V->lp[j].kill >> mem & 1) return 1;
    if (j == l) break;
  }
  return 0;
}

/* what is index + k in the first turn of 'L', see 'vinduct', is the result plus 'kf' */
static VR vfirst (VC *V, const VLoop *L, VR inv, int sub, lua_Integer k, int *kf) {
  VR from = inv == 0 ? L->init : viarith(V, sub > 0 ? VO_ADD : VO_SUB, inv, L->init);
  from = vbase(V, vaddk(V, from, k), &k);
  if (k > 128 || k < -127) { from = vaddk(V, from, k); k = 0; }
  *kf = (int)k;
  return from;
}

/* the item b + k of table 't', with array 'arr', exists and has type 'ty'.
   'floor' is where that is known */
static int vitemchk (VC *V, VR t, VR arr, VR b, lua_Integer k, int *pty) {
  VR inv;
  const TRFb *far = vfact(V, VF->code + V->pc);
  int ty = *pty, sub, l = b ? vinduct(V, b, &inv, &sub) : 0, f;
  if (far && far->here & OWN_EACH) l = 0;
  if (l && vdom(V, VI(t)->block, V->lp[l].pre) &&
      (!vkills(V, l, VK_TAG(ty)) || luaJ_mutated("t2.val.all"))) {  /* all of the loop at once */
    VLoop *L = &V->lp[l];
    int cur = V->cur;
    VState st = V->st;
    VR from;
    int kf;
    if (L->run == ty && L->tab == t && inv == 0 && k == 0) return L->first;
    V->cur = L->outer; V->st.block = L->pre; V->st.snap = V->bl[L->pre].snap;
    from = vfirst(V, L, inv, sub, k, &kf);
    vemit(V, VO_ALL, ty, t, from, L->count, VALLK(kf, sub * L->step), VK_TAG(ty));
    V->cur = cur; V->st = st;
    return V->at;
  }
  WORLD(VO_BOUND, 0, t, b, (int)k - 1);
  f = V->at;
  V->floor = f;
  vchktag(V, pty, arr, b, (int)(k - 1) + (int)sizeof(unsigned), 0);
  V->floor = 0;
  return vdom(V, f, V->at) ? V->at : f;
}

static VR vnamed (VC *V, VR t, const TString *key, VR v);
static int vlacks (VC *V, VR t, const TString *key);
static VR vanyfield (VC *V, VR t, VR i, TRFb *f);
static void vsetany (VC *V, VR t, VR b, VR name, int k, VR v);

/* (that of an example, 'vreal', has the tag of its type, but maybe no object) */
static void vrawcopy (TValue *o, const TValue *from) {
  o->value_ = from->value_; settt_(o, rawtt(from));
}
/* what table 'h' has at 'k' */
static void vrawget (const Table *h, const TValue *k, TValue *o) {
  Table *t = (Table *)(uintptr_t)h;
  if (ttisshrstring(k)) vrawcopy(o, luaH_Hgetshortstr(t, tsvalue(k)));
  else luaH_get(t, k, o);
}

/* did a value of any type have several types at this instruction? */
static int vseveral (VC *V) {
  const TRFb *f = vfact(V, (const void *)(uintptr_t)(ADDR(VF->code + V->pc) | OWN_ANY));
  return f && (f->here & OWN_AGAIN);
}

/* 'r' as a value of any type, in a spare slot */
static VR vways (VC *V, VR r) {
  int ty;
  VR w;
  if (VI(r)->ty == TY_WAYS) return r;
  VDECIDED(r);
  if (VISOBJ(r)) r = vreal(V, r);
  ty = VI(r)->ty;
  w = append(V, VO_ANY, TY_WAYS, 0, 0, 0, vanyto(V, r, V->st.block), V->st.block);
  V->ity[w] = (unsigned char)(ty < TY_OPT ? ty : TY_NIL);
  return w;
}

/* t[i], where i is a string or an object; 'v': the value to be stored, or 0 */
static VR vkeyed (VC *V, VR t, VR i, VR v) {
  TRFb *f = (TRFb *)(uintptr_t)vfact(V, VF->code + V->pc);
  Table *h = (Table *)V->ex[t];
  int ty = VI(i)->ty, k;
  VR r = 0, node;
  TValue key, o;
  if (!ISPTR(ty) || ty == TY_LUD || ty == TY_CFN) i = vways(V, i);
  setnilvalue(&o);  /* (absent, or not known) */
  if (h && V->ex[i]) {
    setgcovalue(V->R->L, &key, (GCObject *)V->ex[i]);
    if (ttisshrstring(&key) && ISK(i)) return vnamed(V, t, tsvalue(&key), v);
    vrawget(h, &key, &o);
  }
  ty = vtypeof(&o);
  if (f || h == NULL || V->ex[i] == NULL || ttislngstring(&key) || ty == 0 ||
      (v ? VI(v)->ty != ty || ty > TY_FLT : ty == TY_NIL)) {
    if (v == 0) return vanyfield(V, t, i, f);
    vsetany(V, t, 0, i, 0, v);
    return 0;
  }
  node = WORLD(VO_FIND, TY_TAB, t, i, 0);
  V->floor = V->at;
  vnodetag(V, ty, node);
  V->floor = 0;
  if (V->R->why) return 1;
  if (v == 0) {  /* (any field may be this one: it stays here) */
    if (ty == TY_NIL) return vkbits(V, TY_NIL, 0);
    r = append(V, VO_LOAD, ty, node, 0, 0, ty == TY_BOOL ? (int)offsetof(TValue, tt_) : 0,
               V->st.block);
    if (iscollectable(&o) || ttislcf(&o)) V->ex[r] = val_(&o).p;
    return r;
  }
  for (k = VK_FIELD0; k < 64; k++) vchanges(V, 0, VBIT(k));
  vstore(V, node, 0, 0, v, VK_FIELD0);
  node = append(V, VO_NOP, 0, 0, 0, 0, 0, V->st.block);
  for (k = VK_FIELD0; k < 64; k++) V->st.v[k] = node;
  return 0;
}

#define VTMPAT(V,i)	\
	((V)->top + (VI((i)->a)->ty == TY_WAYS ? VSPARED(VI((i)->a)) :  \
	             (i)->op != VO_TMPIS && (i)->k >> 2 ? (V)->nspill + ((i)->k >> 2) - 1 : 0))
#define VSPARED(i)	((i)->op == VO_ANY ? (i)->k : (int)(i)->d)  /* its spare slot */

static uint64_t vslotwhy (const VC *V, uint64_t key, int slot, int bit, int ty) {
  SlotWhy *w, **l = &V->R->v->whys;
  for (w = *l; w != NULL; w = w->next)
    if (w->key == key && w->slot == slot && w->bit == bit && w->ty == ty) break;
  if (w == NULL) {
    if ((w = (SlotWhy *)malloc(sizeof(SlotWhy))) == NULL) return 0;
    w->next = *l; w->key = key; w->slot = slot; w->bit = bit; w->ty = ty;
    *l = w;
  }
  return ADDR(w) | OWN_SLOT;
}

/* what failed at check 'i': the instruction and the type in two bits, or a SlotWhy (0:
   out of memory) */
static uint64_t vwhy (const VC *V, const VIns *i) {
  const Instruction *q = V->fr[i->from >> 24].code + (i->from & 0xffffff);
  uint64_t ty = i->ty == TY_MIX || i->op == VO_ITEMN || i->op == VO_SLOTN ||
           i->op == VO_SLOTIS || i->op == VO_GROW || (i->op == VO_TMP && (i->k & 3) == 1) ? 3 :
           ISNUMTY(i->ty) ? i->ty : 0;
  if (i->op == VO_SLOT || i->op == VO_SLOTN || i->op == VO_SLOTIS)
    return vslotwhy(V, ADDR(vslotkey(V, i->d, i->k)), i->k, 1 << ty,
                    i->op == VO_SLOT ? i->ty : 0);
  if (i->op == VO_ATIS || i->op == VO_ATTAG)
    ty = 3 | OWN_TMP | (uint64_t)V->top << 48;
  else if (i->op != VO_TAG && i->op != VO_ALL && i->op != VO_ITEMN && i->op != VO_TMP &&
      i->op != VO_TMPIS && i->op != VO_GROW) ty = 0;
  if (i->op == VO_TMP || i->op == VO_TMPIS)
    ty |= OWN_TMP | (uint64_t)VTMPAT(V, i) << 48 | (VI(i->a)->ty == TY_WAYS ? OWN_ANY : 0);
  if (i->op == VO_GROW || i->op == VO_GETA || i->op == VO_KEY ||
      i->op == VO_NEXT) ty = OWN_GROW;
  if (i->op == VO_LID && GET_OPCODE(*q) >= OP_GETTABUP && GET_OPCODE(*q) <= OP_SELF)
    ty = OWN_FAR;  /* (see 'vfixed') */
  return ADDR(q) | ty;
}

/* the item of a table that was seen */
static int vseen (VC *V, VR t, lua_Integer k, TValue *o) {
  Table *h = (Table *)V->ex[t];
  if (h == NULL || h->asize == 0) return 0;
  if (l_castS2U(k) - 1u >= h->asize || tagisempty(*getArrTag(h, k - 1))) k = 1;
  if (tagisempty(*getArrTag(h, k - 1))) return 0;
  farr2val(h, k - 1, *getArrTag(h, k - 1), o);
  return vtypeof(o);
}

static int vistab (VC *V, VR r) {
  if (VI(r)->ty != TY_TAB) vwant(V, r, TY_TAB);
  return VI(r)->ty == TY_TAB || fail(V->R, "v:no table");
}
#define ISTAB(r)	vistab(V, r)

/* what is in slot 'at' (as k >> 2 of a VO_TMP), a 'ty', left there by 'g' */
static VR vtmp (VC *V, VR g, int at, int ty, VR sn) {
  VR r = append(V, VO_TMP, ty == TY_MIX ? TY_FLT : ty, g, 0, 0,
                at << 2 | (ty == TY_MIX), V->st.block);
  VI(r)->d = sn;
  if (ty == TY_NIL) return vkbits(V, TY_NIL, 0);
  if (ty != TY_MIX) return r;
  g = append(V, VO_TMPI, TY_INT, g, 0, 0, at << 2, V->st.block);
  return append(V, VO_NUM, TY_MIX, r, g, 0, 0, V->st.block);
}

/* the item b + k of 't' of type 'ty', or that with the key 'name', wherever it is: by
   way of a slot */
static VR vany (VC *V, VR t, VR b, VR name, int k, int ty) {
  VR sn = vsnapnow(V), g = append(V, VO_GET, 0, t, b, name, k, V->st.block), r;
  VI(g)->d = sn;
  if (V->tmp == 0) V->tmp = 1;
  if (ty == TY_WAYS) {  /* (the next one comes to the same slot) */
    if (V->tmp >= VMAXSPARE) { V->R->why = "v:types"; return 1; }
    VI(append(V, VO_COPY, 0, 0, 0, 0, VSPARE | V->tmp, V->st.block))->d = VSPARE;
    return append(V, VO_ANY, TY_WAYS, 0, 0, 0, V->tmp++, V->st.block);
  }
  if (ty >= TY_OPT) {  /* that, or a nil */
    r = append(V, VO_TMP, ty -= TY_OPT, g, 0, 0, 2, V->st.block);
    g = append(V, VO_TMPIS, TY_INT, g, 0, 0, ty, V->st.block);
    VI(r)->d = VI(g)->d = sn;
    return append(V, VO_OPT, TY_OPT, r, g, 0, 0, V->st.block);
  }
  return vtmp(V, g, 0, ty, sn);
}

/* that item becomes 'v', by way of a slot, too */
static void vsetany (VC *V, VR t, VR b, VR name, int k, VR v) {
  int mix = VI(v)->ty == TY_MIX, j;
  VR sn = vsnapnow(V);
  if (V->tmp == 0) V->tmp = 1;
  append(V, VO_PUT, 0, mix ? VI(v)->a : v, 0, 0, VTMP, V->st.block);
  if (mix) append(V, VO_PUT, 0, VI(v)->b, 0, 0, VTAGOF | VTMP, V->st.block);
  vwrite(V, VO_SET, 0, t, b, name, sn, k, VK_ARR);
  vtagged(V, 0, VI(v)->ty == TY_WAYS ? 0 : VI(v)->ty, V->st.v[VK_ARR], 0);
  for (j = VK_ITEM(TY_INT); j <= VK_ITEM(TY_TAB); j++) vclobber(V, j);
  if (name) {  /* (a new key may move the nodes) */
    if (!luaJ_mutated("t2.val.setvworld")) vclobber(V, VK_WORLD);
    for (j = VK_FIELD0; j < 64; j++) vclobber(V, j);
  }
  vclobber(V, VK_KEYS);
}

/* the item b + k of 't' becomes 'v'; 'ty': what was there, TY_NIL: that or nil, or
   it may be the item after the last one */
static void vputitem (VC *V, VR t, VR b, lua_Integer k, VR v, int ty) {
  int vt = VI(v)->ty, num = ISNUM(v);
  const TRFb *f = vfact(V, VF->code + V->pc);
  VR arr;
  if (f && (f->here & (OWN_SET | OWN_AGAIN))) { vsetany(V, t, b, 0, (int)k, v); return; }
  if (ty == TY_NIL) {
    vnometa(V, t, TM_NEWINDEX);
    if (vt == TY_NIL) { WORLD(VO_BOUND, 0, t, b, (int)k - 1); ty = 0; }
    else {
      V->ity[t] = (unsigned char)vt;
      vwrite(V, VO_GROW, num ? TY_MIX : vt, t, b, 0, vsnapnow(V), (int)k - 1, VK_ARR);
      if (num) ty = TY_MIX;
      else if (vt != TY_TAB && vt != TY_STR && vt != TY_BOOL) ty = 0;  /* (variants) */
    }
    arr = ARRAYOF(t);
  }
  else {
    arr = ARRAYOF(t);
    V->floor = vitemchk(V, t, arr, b, k, &ty);
    if (ty == TY_NIL && !luaJ_mutated("t2.val.nilset")) vnometa(V, t, TM_NEWINDEX);
  }                                                   /* (a nil was just stored) */
  if (V->R->why) return;
  vbarrier(V, t, v, VB_TABLE);
  vassign(V, arr, b, (int)-k * 8, (int)(k - 1) + (int)sizeof(unsigned), v, ty,
          vt == TY_MIX ? VK_NUM : VK_ITEM(vt), 0);
  if (vt == TY_MIX) { vclobber(V, VK_ITEM(TY_INT)); vclobber(V, VK_ITEM(TY_FLT)); }
  else if (num) vclobber(V, VK_NUM);
  V->floor = 0;
}

/* the number of either type at a + b, 'k' as in VO_ITEMN and 'kt' as in VO_ITEMT */
static VR vnumber (VC *V, VR a, VR b, int k, int kt, int mem) {
  VR r = vemit(V, VO_ITEMN, TY_FLT, a, b, 0, k, mem);
  VR tag = vemit(V, VO_ITEMT, TY_INT, a, b, 0, kt, mem);
  if (VI(tag)->d && VI(tag)->d != r) VI(r)->exact = 1;
  else VI(tag)->d = r;  /* (who needs the tag needs the integer) */
  return PURE(VO_NUM, TY_MIX, r, tag, 0);
}

/* 't' has an item 0, and 'b', which counts no loop, may reach it.  (Each read of such a
   table would learn that by itself) */
static int vzeroth (VC *V, VR t, VR b) {
  Table *h = (Table *)V->ex[t];
  TValue o;
  VR inv;
  int sub;
  return b != 0 && h != NULL && !tagisempty(luaH_getint(h, 0, &o)) &&
         !vinduct(V, b, &inv, &sub);
}

/* does table 't' have no item at the index 'b' + 'k' of the next turn of the region's
   loop?  Then its turns append items */
static int vappends (const VC *V, VR t, VR b, lua_Integer k) {
  const VLoop *L = &V->lp[V->cur];
  const Table *h = (const Table *)V->ex[t];
  const TValue *o = s2v(V->R->base + (L->a < 0 ? 0 : L->a));
  if (V->f || !V->cur || L->outer || L->a < 0 || L->iv != b || h == NULL ||
      !ttisinteger(o) || ivalue(o) <= 0 || !ttisinteger(o + 1) || !ttisinteger(o + 2)) return 0;
  k = intop(+, k - 1, intop(+, ivalue(o + 1), ivalue(o + 2)));
  return l_castS2U(k) >= h->asize || tagisempty(*getArrTag(h, k));
}

/* '*o' is a value of type 'ty' (0: any but nil) that the table which was seen as 't' has
   anywhere, or nil.  Its type, or 0 */
static int vsuchitem (VC *V, VR t, int ty, TValue *o) {
  const Table *h = (const Table *)V->ex[t];
  int i, is, n = h == NULL || isdummy(h) ? 0 : (int)sizenode(h);
  for (i = 1; h != NULL && i <= 64 && i <= (int)h->asize; i++)
    if ((is = vseen(V, t, i, o)) != 0 && (is == ty || ty == 0)) return is;
  for (i = 0; i < 64 && i < n; i++) {
    vrawcopy(o, gval(gnode(h, i)));
    if ((is = vtypeof(o)) != TY_NIL && (is == ty || ty == 0)) return is;
  }
  setnilvalue(o);
  return 0;
}

static VR vitem (VC *V, VR t, VR i, VR v) {
  const TRFb *f = vfact(V, VF->code + V->pc);
  TValue o;
  lua_Integer k;
  VR b, arr, r;
  int ty, vt = v ? VI(v)->ty : 0, tag, some, far = 0;
  if (!ISTAB(t)) return 1;
  if (ISNUM(i)) i = vtoint(V, i);
  if (V->R->why) return 1;
  if (VI(i)->ty != TY_INT) return vkeyed(V, t, i, v);
  b = vbase(V, i, &k);
  if (k > (1 << 27) || k < -(1 << 27)) { V->R->why = "v:index"; return 1; }
  if (v && vt == TY_WAYS) { vsetany(V, t, b, 0, (int)k, v); return 0; }
  setnilvalue(&o);
  if (f && f->nc) { settt_(&o, cast_byte(f->nc)); ty = vtypeof(&o); setnilvalue(&o); }
  else if ((ty = vseen(V, t, b ? 1 : k, &o)) == 0) {
    ty = V->ity[t];
    if (ty == 0 && v == 0 && (ty = vsuchitem(V, t, 0, &o)) != 0)
      far = ((const Table *)V->ex[t])->asize == 0;  /* (its items are in the hash part) */
  }
  else if (v && f == NULL && vappends(V, t, b, k)) ty = 0;
  ty = vexpect(V, VF->code + V->pc, ty);
  if (v == 0 && ty == 0 && f == NULL && b && vinduct(V, b, &arr, &tag))
    ty = TY_FLT;  /* (a table that a loop goes through will have items) */
  if (v == 0 && f && (f->here & (9 | OWN_AGAIN))) {  /* 'slot': the types that were seen */
    int seen = f->slot | (ty ? 1 << ty : 0);
    if (seen & 1 << TY_POS) seen = (seen & ~(1 << TY_POS)) | 1 << TY_NIL;
    ((TRFb *)(uintptr_t)f)->slot = (short)seen;
    if ((some = voptseen(seen)) != 0) {
      r = vany(V, t, b, 0, (int)k, TY_OPT + some);
      if (vtypeof(&o) != some) vsuchitem(V, t, some, &o);
      if (iscollectable(&o)) V->ex[VI(r)->a] = val_(&o).p;
      return r;
    }
  }
  if (v == 0 && f && (f->here & OWN_AGAIN)) {
    r = vany(V, t, b, 0, (int)k, TY_WAYS);
    V->ity[r] = (unsigned char)vexpect(V, VF->code + V->pc, ty);
    if ((iscollectable(&o) || ttislcf(&o)) && vtypeof(&o) == V->ity[r]) V->ex[r] = val_(&o).p;
    return r;
  }
  if (v) {
    if (ty == 0 || (f && (f->here & 9)) || (k == 1 && b && VI(b)->op == VO_LEN))
      ty = TY_NIL;  /* (it was not there once, or never is) */
    else if (ISNUM(v) && ISNUMTY(ty) && vt != ty) ty = TY_MIX;
    vputitem(V, t, b, k, v, ty);
    return 0;
  }
  if (ISNUMTY(ty) && (f && f->here & (9 | OWN_SET) ? (f->here & (9 | OWN_SET)) == 1 :
                      vzeroth(V, t, b))) {
    VR sn = vsnapnow(V);
    r = append(V, VO_GETA, ty, t, b, 0, (int)k, V->st.block);
    VI(r)->d = sn;
  }
  else if (far || ty == 0 || ty == TY_NIL || (f && (f->here & 9)))
    r = vany(V, t, b, 0, (int)k, ty ? ty : TY_FLT);
  else {
    arr = ARRAYOF(t);
    V->floor = vitemchk(V, t, arr, b, k, &ty);
    if (ty == TY_NIL && !luaJ_mutated("t2.val.nilget")) vnometa(V, t, TM_INDEX);
    if (V->R->why) return 1;
    tag = (int)(k - 1) + (int)sizeof(unsigned);
    if (ty == TY_MIX) r = vnumber(V, arr, b, (int)k, tag, VK_NUM);
    else r = vtyped(V, ty, arr, b, (int)-k * 8, tag, VK_ITEM(ty), &o);
    V->floor = 0;
  }
  if ((iscollectable(&o) || ttislcf(&o)) && V->ex[r] == NULL && vtypeof(&o) == VI(r)->ty)
    V->ex[r] = val_(&o).p;  /* (what was just stored there has its own) */
  return r;
}

/* item 'i' of 't', which is there, and nil after that */
static VR vtake (VC *V, VR t, VR i) {
  lua_Integer k;
  VR r = vitem(V, t, i, 0), b = vbase(V, i, &k);
  if (V->R->why || VI(r)->ty == TY_NIL) return (VR)!fail(V->R, "v:item type");
  vputitem(V, t, b, k, vkbits(V, TY_NIL, 0), VI(r)->ty);
  return r;
}

/* the same for the field at a + k, which may just have been written */
static VR vnumfield (VC *V, VR a, int k, int mem) {
  VR m = V->st.v[mem];
  for (; VI(m)->op == VO_STORE || VI(m)->op == VO_PUTNUM; m = VI(m)->ver) {
    const VIns *i = VI(m);
    int put = (i->op == VO_PUTNUM);
    if (i->b != 0) break;
    if (i->k - (put ? VFIELD : 0) != k) continue;
    if ((i->a != a && !luaJ_mutated("t2.val.numalias")) || (!put && !ISNUM(i->c))) break;
    return put ? PURE(VO_NUM, TY_MIX, i->d, i->c, 0) : i->c;
  }
  return vnumber(V, a, 0, VFIELD + k, VFIELD + k, mem);
}

/* field 'key' of what does not have it, by its metatable 'm' */
static VR vinheritm (VC *V, VR m, const TString *key) {
  const TString *ix = VEVENT(V, TM_INDEX);
  if (m && vlayout(V, m) && !isabstkey(vseenkey(V, (Table *)V->ex[m], ix))) {
    m = vnamed(V, m, ix, 0);
    if (V->R->why || VI(m)->ty != TY_TAB || V->deep == 8) {
      if (V->R->why == NULL) V->R->why = "v:__index";
      return 1;
    }
    V->deep++;
    m = vnamed(V, m, key, 0);
    V->deep--;
    return m;
  }
  return vkbits(V, TY_NIL, 0);
}
/* field 'key' of 't', a 'ty' (TY_OPT + ty: or nil, that is not inherited either), which
   may be in another node each time.  A check that fails leaves the value in the slot VTMP */
static VR vfound (VC *V, VR t, VR key, int ty) {
  int opt = ty >= TY_OPT, mem = VK_FIELD((const TString *)V->ex[key]);
  VR node = WORLD(VO_FIND, TY_TAB, t, key, 0), is = 0, r;
  if (V->tmp == 0) V->tmp = 1;
  if (opt) is = TAGGED(VO_ATIS, TY_INT, node, t, ty -= TY_OPT);
  else {
    vemit(V, VO_ATTAG, ty, node, 0, 0, ty,  /* (see 'vnumtag') */
          (ISNUMTY(ty) || ty == TY_MIX) && !luaJ_mutated("t2.val.findnum") ? VK_TAGS : VK_TAG(ty));
    if (!luaJ_mutated("t2.val.findfloor")) V->floor = V->at;
  }
  r = ty == TY_MIX ? vnumber(V, node, 0, VFIELD, VFIELD, mem) :  /* (no store uses 'node') */
      vload(V, ty, node, 0, ty == TY_BOOL ? (int)offsetof(TValue, tt_) : 0, mem);
  if (!opt && ty == TY_TAB && !vdom(V, V->floor, VI(r)->block)) {
    /* loaded before a test for nil: what is read from it stays behind this check */
    VR q = append(V, VO_SOME, TY_TAB, r, 0, 0, 0, V->st.block);
    V->ex[q] = V->ex[r]; r = q;
  }
  V->floor = 0;
  return opt ? append(V, VO_OPT, TY_OPT, r, is, 0, 0, V->st.block) : r;
}

/* what 'key' of 'h' is, there or by its metatables ('*o'); 0: not known */
static int vlookup (VC *V, const Table *h, const TValue *key, TValue *o) {
  int i;
  for (i = 0; h != NULL && i < 8; i++) {
    const TValue *ix;
    setnilvalue(o);
    vrawget(h, key, o);
    if (!ttisnil(o) || h->metatable == NULL) return 1;
    ix = luaH_Hgetshortstr(h->metatable, VEVENT(V, TM_INDEX));
    if (ttisnil(ix)) return 1;
    h = ttistable(ix) ? hvalue(ix) : NULL;
  }
  return 0;
}

/* the types that fields named 'key' had in this region so far, with those of 'types' */
static int vnametypes (VC *V, const void *key, int types) {
  unsigned i = (unsigned)((uintptr_t)key >> 4) % 32u;
  if (V->names[i].key != key) { V->names[i].key = key; V->names[i].types = 0; }
  return V->names[i].types |= types;
}

/* does the slot that 't' comes from hold no table now? (a version made when it does is
   better: no guess, so that a check fails and leads to one) */
static int vother (VC *V, VR t) {
  if (VI(VI(t)->a)->op == VO_SLOTV) t = VI(t)->a;
  if (VI(t)->op != VO_SLOT && VI(t)->op != VO_SLOTV) return 0;
  return V->R->base + VI(t)->k < V->R->L->stack_last.p &&
         !ttistable(s2v(V->R->base + VI(t)->k));
}

/* field 'key', a string or an object, of tables of more than one layout, or what their
   metatables lead to.  'f->slot': the types that were seen */
static VR vanyfield (VC *V, VR t, VR key, TRFb *f) {
  const Table *all = ISK(key) ? NULL : (const Table *)V->ex[t];
  const Table *h = V->ex[key] ? (const Table *)V->ex[t] : NULL;
  TValue u, k, o_, *o = &o_;
  int seen = f && f->slot > 0 ? f->slot : 0, ty, some, i, known;
  VR r;
  if (!ISTAB(t)) return 1;
  setnilvalue(o); setnilvalue(&u);
  if (h) setgcovalue(V->R->L, &k, (GCObject *)V->ex[key]);
  if ((known = vlookup(V, h, &k, o)) != 0) seen |= 1 << (ttisnil(o) ? TY_NIL : vtypeof(o));
  if (all != NULL && ttisnil(o)) {  /* what others have there it may have later */
    for (i = 0; i < 64 && i < (int)sizenode(all) && isempty(gval(gnode(all, i))); i++) ;
    if (i < 64 && i < (int)sizenode(all)) {
      vrawcopy(o, gval(gnode(all, i)));
      seen |= 1 << vtypeof(o) | 1 << TY_NIL;
    }
  }
  if (f && f->nc) {
    settt_(&u, cast_byte(f->nc));
    seen |= isabstkey(&u) ? 1 << TY_POS : 1 << vtypeof(&u);  /* (nil, but inherited) */
  }
  if (ISK(key) && (ty = vnametypes(V, V->ex[key], seen)) && seen == 0 && !vother(V, t))
    seen = ty;
  some = seen & ~(1 << TY_NIL | 1 << TY_POS);
  for (ty = 1; ty < TY_NIL && some != 1 << ty; ty++) ;
  if (some == 0 && seen) ty = TY_NIL;
  else if (some == (1 << TY_INT | 1 << TY_FLT) && (some == seen || (f && f->nc && !ttisnil(&u))))
    ty = TY_MIX;  /* (only an example had a nil: maybe one for another way) */
  else if (seen == 0) ty = TY_FLT;  /* (it will tell) */
  else if (ty == TY_NIL || (some != seen && ty > TY_TAB)) ty = TY_WAYS;
  else if (some != seen) ty += TY_OPT;
  if (f) f->slot = (short)seen;
  if (seen != 0 && ISK(key) && strisshr((const TString *)V->ex[key]) && !(seen >> TY_POS & 1) &&
      ty != TY_NIL && ty != TY_WAYS &&
      (h == NULL ? ty != TY_FN && ty != TY_CFN :  /* (methods are inherited, most often) */
       known && (ttisnil(o) ||  /* (it does not inherit it) */
                 !isempty(luaH_Hgetshortstr((Table *)(uintptr_t)h, tsvalue(&k))))) &&
      !luaJ_mutated("t2.val.find"))
    r = vfound(V, t, key, ty);
  else
    r = vany(V, t, 0, key, 0, ty);
  if ((known || all != NULL) && (iscollectable(o) || ttislcf(o)))
    V->ex[ty >= TY_OPT && ty != TY_WAYS ? VI(r)->a : r] = val_(o).p;
  if (ty == TY_WAYS) V->ity[r] = (unsigned char)vtypeof(o);
  return r;
}

/* the same for the field of this instruction, once its layout did not tell */
static VR vanynamed (VC *V, VR t, const TString *key) {
  VR name = vkbits(V, TY_STR, ADDR(key));
  V->R->why = NULL;
  V->ex[name] = (void *)(uintptr_t)key;
  return vanyfield(V, t, name, (TRFb *)(uintptr_t)vfact(V, VF->code + V->pc));
}

/* Is field 'key' of 't' read or stored at the place that was seen?  If there were other
   layouts ('f') the key may still be there ('vnamed', VO_KEY), unless that failed, too;
   'any': or else ('f->here') */
static int vfixed (VC *V, VR t, const TString *key, const TRFb *f, int any) {
  Table *h = (Table *)V->ex[t];
  const TValue *o;
  if (h == NULL || ISFRESH(t)) return h != NULL;
  if (f && (f->here & any)) return 0;
  if (f && (f->here & OWN_EACH)) VI(t)->exact = 1;
  if (!VI(t)->exact) return 1;
  o = vseenkey(V, h, key);
  return V->R->why == NULL && !isempty(o);
}

/* field 'key' by the layout that was seen, unless that failed twice, or that one does not
   tell (a dead key) */
static VR vgetfield (VC *V, VR t, const TString *key) {
  const TRFb *f = vfact(V, VF->code + V->pc);
  Table *h;
  if (V->R->why || !ISTAB(t)) return 1;
  h = (Table *)V->ex[t];
  if (!(h != NULL && isabstkey(vseenkey(V, h, key)) && !isdummy(h) &&
        luaJ_givelid(V->R->L, h) == 0) &&  /* (large: no layout tells it) */
      V->R->why == NULL && vfixed(V, t, key, f, OWN_SET | OWN_AGAIN | 1))
    return vnamed(V, t, key, 0);
  return vanynamed(V, t, key);
}

/* field 'key' of 't' becomes 'v': at its place, or by its name if that failed.
   (Names of metamethods: tier 1, if so) */
static void vsetfield (VC *V, VR t, const TString *key, VR v) {
  const TRFb *f = vfact(V, VF->code + V->pc);
  VR name;
  if (V->R->why || !ISTAB(t)) return;
  if ((getshrstr(key)[0] == '_' && getshrstr(key)[1] == '_') ||
      vfixed(V, t, key, f, OWN_SET)) {
    (void)vnamed(V, t, key, v);
    return;
  }
  name = vkbits(V, TY_STR, ADDR(key));
  V->ex[name] = (void *)(uintptr_t)key;
  if (VISOBJ(v)) v = vreal(V, v);
  if (V->R->why == NULL) vsetany(V, t, 0, name, 0, v);
}

static VR vinherit (VC *V, VR t, const TString *key) { return vinheritm(V, vmeta(V, t), key); }

/* field 'key' of table 't': loaded, or 'v' is stored */
static VR vnamed (VC *V, VR t, const TString *key, VR v) {
  const TRFb *g = vfact(V, VF->code + V->pc);
  const TValue *o;
  Table *h;
  const TRFb *f;
  int ty, off, meta = getshrstr(key)[0] == '_' && getshrstr(key)[1] == '_';
  VR node, r = 0;
  if (!ISTAB(t)) return 1;
  h = (Table *)V->ex[t];
  if (v && meta) V->R->why = "v:metamethod";
  if (V->R->why) return 1;
  if (v && VI(v)->ty == TY_WAYS) {
    vsetany(V, t, 0, vkbits(V, TY_STR, ADDR(key)), 0, v);
    return 0;
  }
  if (h != NULL && !isabstkey(o = vseenkey(V, h, key)) && !ISFRESH(t) &&
      (VI(t)->exact || (g && (g->here & OWN_EACH)) || luaJ_givelid(V->R->L, h) == 0)) {
    WORLD(VO_KEY, 0, t, vkbits(V, TY_STR, ADDR(key)), (int)BARE(nodenc(h, o)));
    V->floor = V->at;  /* (a large table) */
  }
  else if (!vlayout(V, t)) return 1;
  else o = vseenkey(V, h, key);
  if (V->R->why) return 1;
  if ((ty = ttisnil(o) ? TY_NIL : vtypeof(o)) == 0 || (ty == TY_NIL && meta) ||
      (v && isabstkey(o))) {
    V->R->why = "v:field"; return 1;
  }
  if (isabstkey(o)) r = vinherit(V, t, key);
  else {
    vnametypes(V, key, 1 << ty);
    off = (int)((const char *)o - (const char *)h->node);
    node = WORLD(VO_PTR, TY_TAB, t, 0, (int)offsetof(Table, node));
    if (!ISFRESH(t)) {
      f = v ? vfact(V, VF->code + V->pc) : NULL;
      if (f && (f->here & (1 | OWN_AGAIN)))
        ty = 0;  /* (it was another each time) */
      else if (off < VFIELD / 2)
        ty = (v && VI(v)->ty == TY_MIX && ISNUMTY(ty)) ? TY_MIX :
             vexpect(V, VF->code + V->pc, ty);
      if (ISNUMTY(ty)) vnumtag(V, vfieldbit(V, h, off));
      vchktag(V, &ty, node, 0, off + (int)offsetof(TValue, tt_), 0);
      if (v && (ty == 0 || ty == TY_NIL))  /* the key may be dead */
        TAGGED(VO_TAG, TY_STR, node, 0, off + (int)offsetof(Node, u.key_tt));
      V->floor = V->at;
    }
    if (v) {
      if (ty == TY_NIL || (ty == 0 && !luaJ_mutated("t2.val.anymeta")))
        vnometa(V, t, TM_NEWINDEX);
      if (!ISNUMTY(ty) && ty != TY_MIX && ty != TY_STR && ty != TY_BOOL)  /* a method,
                                                                or none, was there */
        vbarrier(V, t, 0, VB_WATCH);
      vbarrier(V, t, v, VB_TABLE);
      if (ty != TY_MIX || off >= VFIELD / 2) v = vonlyflt(V, v);
      vassign(V, node, 0, off, off + (int)offsetof(TValue, tt_), v, ty, VK_FIELD(key),
              vfieldbit(V, h, off));
      if (ty == 0 || (ty == TY_NIL) != (VI(v)->ty == TY_NIL)) vclobber(V, VK_KEYS);
    }
    else if (ty == TY_MIX) r = vnumfield(V, node, off, VK_FIELD(key));
    else r = ty == TY_NIL ? vinherit(V, t, key) :
             vtyped(V, ty, node, 0, off, off + (int)offsetof(TValue, tt_), VK_FIELD(key), o);
  }
  V->floor = 0;
  return r;
}

/* the slot of the region's function that upvalue 'n' is, now at 'o', or -1.  When a check
   of that failed: as where the closure is made (each turn of a loop may make one, and
   that of the turn before has its own variables) */
static int vupslot (const VC *V, int n, const TValue *o) {
  const Proto *p = V->fr[0].sc->p, *q = VF->sc->p;
  const TRFb *f = vfact(V, VF->code + V->pc);
  const TValue *base = s2v(V->R->base);
  int i = 0;
  if (f && (f->here & 1) && q->upvalues[n].instack)
    for (; i < p->sizep; i++) if (p->p[i] == q) return q->upvalues[n].idx;
  return (o >= base && o < s2v(V->R->base + p->maxstacksize)) ?
         (int)((const StackValue *)o - V->R->base) : -1;
}

/* upvalue 'n': its value, or 'v' is stored.  (Two may be the same variable.)  That
   may be a slot of the region's function (of an inlined function, or by
   'debug.upvaluejoin'), which then is read and written itself */
static VR vupval (VC *V, int n, VR v) {
  const TValue *o = VF->cl->upvals[n]->v.p;
  int ty = vtypeof(o);
  VR a, r = 0;
  if (V->f == 0 || VF->self) a = UPAT(VO_UPV, TY_TAB, 0, n);
  else {
    a = UPAT(VO_PTR, TY_TAB, RDS(VFUNC(VF)), (int)UPVOFF(n));
    a = UPAT(VO_PTR, TY_TAB, a, (int)offsetof(UpVal, v.p));
  }
  if (V->alias) {
    int s = vupslot(V, n, o);
    if (s >= 0) {
      UPAT(VO_UPS, 0, a, s);
      if (v == 0) return RDS(s);
      vchanges(V, 1, VBIT(s));
      V->written |= VBIT(s);
      V->st.s[s] = v; V->st.snap = 0;
      return 0;
    }
    UPAT(VO_NUPS, 0, a, 0);
  }
  ty = (v && VI(v)->ty == TY_MIX && ISNUMTY(ty)) ? TY_MIX : vexpect(V, VF->code + V->pc, ty);
  if (v && ty != TY_MIX) v = vonlyflt(V, v);
  if (ty == 0 || (v && V->f > 0 && ISPTR(VI(v)->ty))) {  /* (the barrier) */
    V->R->why = "v:upvalue"; return 1;
  }
  vchktag(V, &ty, a, 0, (int)offsetof(TValue, tt_), 1);
  V->floor = V->at;
  if (v) {
    int num = VI(v)->ty == TY_MIX;
    vbarrier(V, 0, v, n);
    vassign(V, a, 0, 0, (int)offsetof(TValue, tt_), v, ty,
            num ? VK_UPNUM : VK_UPV(VI(v)->ty), 0);
    if (!num) vclobber(V, VK_UPNUM);
    else { vclobber(V, VK_UPV(TY_INT)); vclobber(V, VK_UPV(TY_FLT)); }
  }
  else if (ty == TY_MIX) r = vnumfield(V, a, 0, VK_UPNUM);
  else {
    r = vtyped(V, ty, a, 0, 0, (int)offsetof(TValue, tt_), VK_UPV(ty), o);
    if (ty == TY_INT && VI(r)->op == VO_LOAD) V->ex[r] = (void *)(uintptr_t)o;
  }
  V->floor = 0;
  return r;
}

/* }====================================================== */


#include "ljit_r_vstr.h"


/*
** {======================================================
** Ways and loops
** =======================================================
*/

static void vexit (VC *V, int pc, int kind) {
  VBlock *b = &V->bl[V->st.block];
  VR x = vsnap(V, pc, &V->st);
  b->term = VT_EXIT; b->kind = (unsigned char)kind; b->snap = x;
}

/* what a test of 'r' gives: 0, 1, or -1: not known */
static int vtruth (const VC *V, VR r) {
  int ty = VI(r)->ty;
  VDECIDED(r);
  return ty == TY_NIL ? 0 : ty == TY_OPT || ty == TY_WAYS ? -1 : ty != TY_BOOL ? 1 : ISK(r) ? (int)KINT(r) : -1;
}

static int visnil (const VC *V, VR r) {
  if (r >= VDEAD || (r & VLAZY)) return 0;
  VDECIDED(r);
  return VI(r)->ty == TY_NIL;
}

static int vthread (VC *V, int pc);
static int vknown (const VC *V, int pc);
static int vreturn (VC *V, int pc);

/* is loop 'l' left on a way to 'pc' of the frame? */
static int vleaves (const VC *V, int l, int pc) {
  const VLoop *L = &V->lp[l];
  return L->f > V->f || (L->f == V->f && L->end < pc);
}

/* the current way goes to 'pc', further on */
static void vgoto (VC *V, int pc, int cold) {
  VPend *p;
  VHeld h;
  int s, dead = V->dead;
  pc = vthread(V, pc);
  if (pc < VF->sc->h || pc > VF->sc->e) { vexit(V, pc, EX_T1); return; }
  if (V->f > 0 && vknown(V, pc) && vreturn(V, pc)) {
    V->dead = dead;  /* (the caller may go on with another way) */
    return;
  }
  if (V->npend >= VMAXPEND) { V->R->why = "v:ways"; return; }
  vheld(V, &V->st, pc, &h);
  for (s = V->nl ? 0 : V->nn; s < V->nn; s = VNEXT(s)) {  /* values of loops that it leaves */
    VR r = V->st.s[s];
    if (r == VDEAD || !(r & VLAZY) || !vleaves(V, r & 0xff, pc)) continue;
    V->st.s[s] = h.on[s] ? RDS(s) : VDEAD;
  }
  p = &V->pend[V->npend++];
  p->f = V->f; p->pc = pc; p->cold = cold; p->st = V->st;
}

/* both ways after a comparison; a block that is 0 is never reached */
static void vbranch (VC *V, int cond, VR a, VR b, int *yes, int *no) {
  int at = V->st.block, res = -1;
  if (cond == VC_EQ && a == b && VI(a)->ty != TY_FLT) res = 1;
  else if (ISK(a) && ISK(b) && VI(a)->ty != TY_FLT) {
    lua_Integer x = KINT(a), y = KINT(b);
    res = cond == VC_LT ? x < y : cond == VC_LE ? x <= y : x == y;
  }
  *yes = res != 0 ? newblock(V, at) : 0;
  *no = res != 1 ? newblock(V, at) : 0;
  if (res >= 0) { vfall(V, at, res ? *yes : *no); return; }
  append(V, VO_CMP, 0, a, b, 0, cond, at);
  V->bl[at].term = VT_CMP;
  V->bl[at].succ[0] = (VR)*yes; V->bl[at].succ[1] = (VR)*no;
  V->bl[*yes].pred[0] = V->bl[*no].pred[0] = (VR)at;
  V->bl[*yes].np = V->bl[*no].np = 1;
}

static VR vmarker (VC *V) { return append(V, VO_NOP, 0, 0, 0, 0, 0, V->st.block); }

/* all values that 'pc' needs go to their slots, at the end of the block of 'q'; 'all':
   objects that no code reads again too, as they are not collected before that */
static void vputs (VC *V, VState *q, int pc, int all) {
  VBlock *B = &V->bl[q->block];
  uint64_t set = 0;  /* slots below 64 that have another value now */
  unsigned char on[VFLD];
  int s;
  vlive(V, pc, on);
  for (s = 0; s < V->top; s++)  /* (first: it may leave) */
    if (on[s] && VISOBJ(q->s[s])) vrealin(V, q, q->s[s]);
  for (s = 0; s < V->top; s++) {
    VR r = q->s[s], before = B->last;
    int any = r != VDEAD && !(r & VLAZY) && VI(r)->op == VO_SLOT && VI(r)->ver == 0;
    if (r == 0 || r == VDEAD) continue;
    if (!on[s] && !(all && !(r & VLAZY) && (any || ISPTR(VI(r)->ty)))) continue;
    if (any && VI(r)->k < 64 && !(set >> VI(r)->k & 1) && V->bl[VI(r)->block].era == q->era) {
      if (VI(r)->k == s) continue;
      r = append(V, VO_COPY, 0, 0, 0, 0, s, q->block);
      VI(r)->d = (VR)VI(q->s[s])->k;
      goto stored;
    }
    r = vrd(V, q, s);
    if (vinslot(V, r, s)) continue;
    if (VPAIR(r)) {
      append(V, VO_PUT, 0, VI(r)->a, 0, 0, s, q->block);
      append(V, VO_PUT, 0, VI(r)->b, 0, 0, VPAIR(r) | s, q->block);
    }
    else append(V, VO_PUT, 0, r, 0, 0, s, q->block);
   stored:
    if (s < 64) set |= (uint64_t)1 << s;
    if (B->store == 0) { B->store = before ? VI(before)->next : B->first; B->before = before; B->osnap = q->snap; }
  }
}

/* an era begins in block 'b', at 'pc'; slots of 'set' have new values */
static int vera (VC *V, int b, int pc, int call, uint64_t set) {
  VEra *E;
  VState *q = &V->st;
  unsigned char on[VFLD];
  int s;
  VR mk;
  if (b == 0 || V->ne >= VMAXER - 1) return fail(V->R, "v:eras");
  E = &V->er[++V->ne];
  E->up = q->era; E->from = (VR)V->n; E->call = call; E->depth = VF->depth;
  vlive(V, pc, on);
  for (s = 0; s < V->top; s++) {
    E->old[s] = (s >= VF->off && s < VF->off + VSLOTS && (set >> (s - VF->off) & 1)) ?
                VDEAD : q->s[s];
    q->s[s] = on[s] ? 0 : VDEAD;
  }
  for (; s < VFLD; s++) E->old[s] = VDEAD;
  memset(&q->s[VFLD], 0, (VNAMES - VFLD) * sizeof(VR));  /* (no objects) */
  q->era = V->bl[b].era = (VR)V->ne;
  E->block = q->block = (VR)b;
  E->snap = q->snap = V->bl[b].snap = vempty(V, pc);
  if (q->open != VOPENMEM) V->sn[E->snap].open = q->open;  /* (two ways that meet) */
  mk = vmarker(V);
  for (s = 0; s < 64; s++) q->v[s] = mk;
  return V->R->why == NULL;
}

/* the instruction at 'pc' takes open values, up to L->top */
static int vtakes (Instruction i) {
  switch (GET_OPCODE(i)) {
    case OP_CALL: case OP_TAILCALL: case OP_RETURN: return GETARG_B(i) == 0;
    case OP_SETLIST: return GETARG_vB(i) == 0;
    default: return 0;
  }
}

#define VISEND(op)	((op) == OP_FORLOOP || (op) == OP_JMP)
/* 'pc' becomes a VO_T1, or with 'how' 0 something in the function that it calls; what
   only ends a loop makes all of that go by way of the slots */
static void vsett1 (VC *V, int pc, int how) {
  const VScan *S = V->fr[0].sc;
  int h;
  if (how) V->t1[pc - S->h] |= !VISEND(GET_OPCODE(S->p->code[pc]));
  if (how && GET_OPCODE(S->p->code[pc]) == OP_TFORCALL) V->t1[pc + 1 - S->h] |= 1;
  for (h = S->h; h <= pc; h++) {  /* (loops around it change all) */
    int e = S->lend[h - S->h];
    if (e < pc) continue;
    S->kill[h - S->h] = ~(uint64_t)0;
    if (GET_OPCODE(S->p->code[e]) == OP_TFORLOOP)
      { V->t1[e - S->h] |= 2; V->t1[e - 1 - S->h] |= 2; }  /* (see 'visfn') */
  }
}

/* is 'next' expected in 'r', maybe with 'ex'? */
static int visnext (const VC *V, VR r, const void *ex) {
  if (r) ex = ISK(r) ? (void *)(uintptr_t)KINT(r) : V->ex[r];
  return (r == 0 || VI(r)->ty == TY_CFN) && ADDR(ex) == ADDR(luaJ_next);
}

/* is a Lua function, or 'next', expected in register 'a' of the region's function? */
static int visfn (VC *V, int a) {
  VR r = V->st.s[a];
  void *ex = NULL;
  const TRFb *f;
  int ty, opt;
  if (r == VDEAD) return 0;
  ty = r == 0 ? vsaw(V, V->st.era, a, &ex, &f, &opt) : VI(r = RD(a))->ty;
  return ty == TY_FN || (ty == TY_CFN && visnext(V, r, ex));
}

/* the code of the inlined function goes to that of the region: instructions there can
   be as in tier 1 */
static int vctx (VC *V) {
  TR *R = V->R;
  VScan *S = &V->sc[VF->sc - V->sc];
  Ctx *c = &R->ctx[R->nctx];
  int k, n = S->p->sizecode;
  if (S->ctx) return 1;
  if (R->nctx >= TR_MAXCTX || R->vn + n + 5 > R->maxvn) return fail(R, "v:size");
  memset(c, 0, sizeof(*c));
  c->p = (Proto *)(uintptr_t)S->p; c->start = R->vn; c->n = n; c->pi = luaJ_t1select(c->p);
  memcpy(R->code + R->vn, S->p->code, (size_t)n * sizeof(Instruction));
  for (k = 0; k < n; k++) R->ctxof[R->vn + k] = (short)R->nctx;
  R->vn += n;
  S->ctx = R->nctx++;
  return 1;
}

static int vdirect (VC *V, int pc, const Proto **q);

/* the instruction at 'pc' as in tier 1.  After OP_TFORLOOP the way is that to the
   next turn.  In an inlined function: one after which it goes on in one place */
static int vt1 (VC *V, int pc) {
  TR *R = V->R;
  Instruction i = VF->code[pc];
  OpCode op = GET_OPCODE(i);
  int b = V->st.block, n, t, loop = (op == OP_TFORLOOP);
  int two = VISCMP(op) || loop || op == OP_FORPREP;
  int open = (op == OP_CALL || op == OP_VARARG) && GETARG_C(i) == 0;
  VState st;
  const Proto *q = NULL;
  int kind;
  if (VF->pcall && !luaJ_mutated("t2.val.pcallt1")) return fail(R, "v:pcall");  /* (it may
                                                    raise an error; nothing else does) */
  if (op == OP_TFORPREP && pc + 2 + GETARG_Bx(i) > V->fr[0].sc->e)
    return fail(R, "v:loops");  /* (a 'break' of it ends the region) */
  kind = op == OP_CALL ? vdirect(V, pc, &q) : 0;
  if (V->f > 0 && !vctx(V)) return 0;
  if (kind == 2) V->st.s[VF->off + GETARG_A(i)] = VDEAD;  /* (it stores the function) */
  vputs(V, &V->st, pc, 1);
  append(V, VO_T1, kind, 0, 0, vtakes(i) && V->st.open != VOPENMEM ? V->st.open : 0,
         V->f << 25 | pc, b);
  V->ex[V->n - 1] = (void *)(uintptr_t)q;
  if (V->bl[b].store == 0) { V->bl[b].store = V->bl[b].last; V->bl[b].osnap = 0; }
  V->st.open = 0;
  st = V->st;
  n = VISCMP(op) ? pc + 2 : two ? pc + 1 : V->f > 0 ? luaJ_t1target(VF->sc->p, pc, JIT_HOLE_CONT) :
      tgt(R, pc, op == OP_TFORPREP ? JIT_HOLE_TARGET : JIT_HOLE_CONT);
  if (two) {
    t = tgt(R, pc, JIT_HOLE_TARGET);
    V->bl[b].term = VT_T1;
    if ((V->bl[b].succ[0] = (VR)newblock(V, b)) == 0 ||
        (V->bl[b].succ[1] = (VR)newblock(V, b)) == 0) return 0;
    V->bl[V->bl[b].succ[0]].pred[0] = V->bl[V->bl[b].succ[1]].pred[0] = (VR)b;
    V->bl[V->bl[b].succ[0]].np = V->bl[V->bl[b].succ[1]].np = 1;
    if (loop) { int x = n; n = t; t = x; }
    else if (t <= pc) t = VF->sc->lend[t - VF->sc->h];
    if (!vera(V, V->bl[b].succ[!loop], t, 1, vsets(i))) return 0;
    vgoto(V, t, 0);
    V->st = st;
    b = V->bl[b].succ[loop];
  }
  else {
    int c = newblock(V, b);
    if (c == 0) return 0;
    vfall(V, b, c); b = c;
  }
  if (!vera(V, b, n, !open, vsets(i))) return 0;
  if (open) V->st.open = VOPENMEM;
  if (op == OP_TFORPREP) {  /* and the calls of the iterator for the first turn */
    vsett1(V, n, 1);
    return vt1(V, n) && vt1(V, n + 1);
  }
  if (loop || op == OP_FORPREP) return R->why == NULL;
  if (two || n != pc + 1) { vgoto(V, n, 0); V->dead = 1; }
  return R->why == NULL;
}

/* the type that 'r' has where it is no nil, as far as that can be guessed; or 0 */
static int vlikely (const VC *V, VR r) {
  int ty = VI(r)->ty;
  if (ty == TY_OPT) ty = VI(VI(r)->a)->ty;
  if (ty == TY_WAYS) ty = V->ity[r];
  return ty == TY_NIL ? 0 : ty == TY_OBJ ? TY_TAB : ty == TY_MIX ? TY_FLT : ty;
}

/* spare slot 'k' becomes the value 'r', of any type, at the end of block 'b' */
static void vputspare (VC *V, VR r, int k, int b) {
  int two = VPAIR(r);
  append(V, VO_PUT, 0, two ? VI(r)->a : r, 0, 0, VSPARE | k, b);
  if (two) append(V, VO_PUT, 0, VI(r)->b, 0, 0, VSPARE | two | k, b);
}

/* values of different types meet in block 'j', from the states 'x' and 'y': both ways
   put them into a slot above the frames */
static VR vputany (VC *V, VR u, VR v, const VState *x, const VState *y, int j) {
  int w, k = vanyto(V, u, x->block);
  VR r;
  vputspare(V, v, k, y->block);
  r = append(V, VO_ANY, TY_WAYS, 0, 0, 0, k, j);
  if ((w = vlikely(V, u)) == 0) w = vlikely(V, v);
  V->ity[r] = (unsigned char)w;
  return r;
}

/* the return or tail call at 'pc' of the region's function, as in tier 1 */
static int vlast (VC *V, int pc) {
  VBlock *B = &V->bl[V->st.block];
  Instruction i = V->R->code[pc];
  vputs(V, &V->st, pc, 1);
  append(V, VO_T1, 0, 0, 0, vtakes(i) && V->st.open != VOPENMEM ? V->st.open : 0, pc,
         V->st.block);
  if (B->store == 0) { B->store = B->last; B->osnap = 0; }
  B->term = VT_LAST; B->snap = vempty(V, pc);
  V->dead = 1;
  return V->R->why == NULL;
}

/* two ways meet: the state after it, in 'x' */
static int vmeet (VC *V, VState *x, VState *y, int pc) {
  int a = x->block, b = y->block, j, s;
  VState q;
  VHeld h;
  VR mk = 0;
  if (x->open != y->open) return fail(V->R, "v:open");
  if (x->era != y->era) { q = *y; vputs(V, x, pc, 0); vputs(V, &q, pc, 0); }
  else if (V->nob && !vobmeet(V, x, y, pc)) return 0;
  q = *x;
  vheld(V, x, pc, &h);
  while (a != b)
    if (V->bl[a].depth >= V->bl[b].depth) a = V->bl[a].idom; else b = V->bl[b].idom;
  if ((j = newblock(V, a)) == 0) return 0;
  vfall(V, x->block, j); vfall(V, y->block, j);
  if (x->era != y->era) return vera(V, j, pc, 0, 0);
  for (s = 0; s < V->nn; s = VNEXT(s)) {
    VR u = q.s[s], v = y->s[s];
    if (u == v) continue;
    if (!h.on[s]) { x->s[s] = VDEAD; continue; }
    if (s < VFLD && (x->s[s] = vunsettle(V, u, v)) != 0) continue;
    u = vrd(V, &q, s); v = vrd(V, y, s);
    VDECIDED(u); VDECIDED(v);
    if (u == v) ;
    else if (VI(u)->ty != VI(v)->ty || VPAIR(u) || VI(u)->ty == TY_WAYS) {
      VR tu, tv;
      if (ISNUM(u) && ISNUM(v)) {
        u = vfloatof(V, u, &q, pc, &tu); v = vfloatof(V, v, y, pc, &tv);
        u = vphinum(V, u, v, tu, tv, j);
      }
      else if (s < VFLD && vcanopt(V, u, v)) u = vphiopt(V, u, v, j);
      else u = vputany(V, u, v, &q, y, j);
      if (V->R->why) return 0;
    }
    else {
      VR r = append(V, VO_PHI, VI(u)->ty, u, v, 0, 0, j);
      V->ex[r] = V->ex[u]; u = r;
    }
    x->s[s] = u;
  }
  x->block = (VR)j; x->snap = 0;
  V->st.block = (VR)j;
  for (s = 0; s < 64; s++) if (x->v[s] != y->v[s]) {
    if (mk == 0) mk = vmarker(V);
    x->v[s] = mk;
  }
  return V->R->why == NULL;
}

/* do they have different types where 'pc' needs them? */
static int vclash (VC *V, VState *x, VState *y, int pc) {
  VHeld h;
  int s;
  if (x->era != y->era) return 0;  /* (they meet in memory) */
  vheld(V, x, pc, &h);
  for (s = 0; s < V->top; s++)
    if (h.on[s] && x->s[s] != y->s[s]) {
      int t = VI(vrd(V, x, s))->ty, u = VI(vrd(V, y, s))->ty;
      if ((t == TY_OBJ ? TY_TAB : t) != (u == TY_OBJ ? TY_TAB : u) &&
          !VPAIR(vrd(V, x, s))) return 1;
    }
  return 0;
}

/* all ways to 'pc' */
static int varrive (VC *V, int pc) {
  int i, pass;
  for (i = 0; i < V->npend && (V->pend[i].pc != pc || V->pend[i].f != V->f); i++) ;
  if (i == V->npend) return 1;  /* (most have none) */
  for (pass = 0; pass < 2; pass++)  /* (first the usual ones) */
    for (i = 0; i < V->npend; i++) {
      VPend *p = &V->pend[i];
      if (p->pc != pc || p->f != V->f || p->cold > pass) continue;
      p->pc = -1;
      if (V->dead) {
        int b = p->st.block;
        V->st = p->st; V->dead = 0;
        if (b != V->nb - 1 || V->bl[b].loop != V->cur) {
          if ((V->st.block = (VR)newblock(V, b)) == 0) return 0;
          vfall(V, b, V->st.block);
        }
      }
      else if (p->cold && !vfact(V, (void *)(uintptr_t)vwaykey(V, V->f, pc)) &&
               vclash(V, &V->st, &p->st, pc)) {
        VState st = V->st;
        V->st = p->st; vexit(V, pc, EX_GUARD); V->st = st;
      }
      else if (!vmeet(V, &V->st, &p->st, pc)) return 0;
    }
  while (V->npend > 0 && V->pend[V->npend - 1].pc < 0) V->npend--;
  return V->R->why == NULL;
}

/* the state and the size of the table, for 'vcut' */
static void vremember (VC *V, VLoop *L) {
  L->in = V->st; L->pre = V->st.block; L->outer = (VR)V->cur;
  L->n = V->n; L->nb = V->nb; L->nsn = V->nsn; L->nse = V->nse; L->nk = V->nk;
  L->npend = V->npend; L->nfr = V->nfr; L->ne = V->ne;
  L->room = V->room; L->nob = V->nob; L->nn = V->nn; L->ntag = V->ntag;
  L->nput = V->nput;
  if (L == V->lp || L >= V->lp + VMAXLOOP) L->nl = V->nl;
}

/* the step of the counted loop from 'head' on, in slot 'a': as the constant of the
   source, if it is one */
static VR vstepk (VC *V, int head, int a) {
  VR st = RD(a);
  Instruction i = VF->code[head - 2];  /* (before OP_FORPREP) */
  if (!ISK(st) && GET_OPCODE(i) == OP_LOADI && GETARG_A(i) == a + 1 &&
      VI(st)->ty == TY_INT) {
    VR k = vkint(V, GETARG_sBx(i));
    PURE(VO_IS, TY_INT, st, k, 0);
    st = k;
  }
  return st;
}

/* the variables of a loop over 'ipairs': 'i' and that item (maybe not asked for),
   which the TFORCALL at 'pc' gives */
static void vrunvars (VC *V, int pc, int a, VR i, const VSeen *seen) {
  VR t = RD(a + 1), arr;
  int ty = seen->run;
  lua_Integer k;
  VR b = vbase(V, i, &k);
  TValue o;
  if (vseen(V, t, 1, &o) != ty) { V->R->why = "v:item type"; return; }
  arr = ARRAYOF(t);
  V->floor = V->st.block;  /* (item 1, a constant, is there only in this turn) */
  if (V->st.v[VK_TAG(ty)] != seen->tver && !luaJ_mutated("t2.val.runtag")) {
    V->floor = 0;
    V->st.s[VF->off + a + 3] = vaddk(V, i, -1);  /* (an exit asks for the item again) */
    V->st.s[VF->off + a + 4] = VDEAD;
    V->st.snap = vsnap(V, pc, &V->st);
    V->floor = vitemchk(V, t, arr, b, k, &ty);
    if (ty != seen->run) V->R->why = "v:item type";
    V->st.snap = 0;  /* (that is over: what then leaves the loop must come further) */
  }
  V->st.s[VF->off + a + 3] = i;
  V->st.s[VF->off + a + 4] = GETARG_C(VF->code[pc]) == 1 ? VDEAD :  /* (one variable) */
                             vtyped(V, ty, arr, b, (int)-k * 8, (int)(k - 1) +
                               (int)sizeof(unsigned), VK_ITEM(ty), &o);
  V->floor = 0;
}

/* such a loop, of the TFORCALL at 'pc', has ended with item 'i': the other slots stay
   as they are.  Where tags changed in it, that was not seen before it */
static void vrunend (VC *V, int pc, int a, VR i, const VSeen *seen) {
  VR *s = &V->st.s[VF->off + a];
  if (i && V->st.v[VK_TAGS] != seen->ver && !luaJ_mutated("t2.val.runend")) {
    s[3] = i; s[4] = VDEAD;
    V->st.snap = vsnap(V, pc, &V->st);
    PURE(VO_IS, TY_INT, TAGGED(VO_RUN, TY_INT, RD(a + 1), i, seen->run), vkint(V, 0), 0);
  }
  s[3] = s[4] = vkbits(V, TY_NIL, 0);
}

/* the loop from 'head' on begins with the current state; 'a': its slots, if it
   is a counted one, or one over 'ipairs' whose items have the type 'run'.  The
   exit of what is put before it is in the block */
static int vopen (VC *V, int head, int a, int run) {
  TR *R = V->R;
  VLoop *L;
  const VScan *S = VF->sc;
  int s, l, pre = V->st.block, off = VF->off;
  uint64_t set = S->set[head - S->h];
  VHeld h;
  unsigned char w[VNAMES];
  VR mk;
  if (V->nl >= VMAXLOOP - 1) return fail(R, "v:loops");
  if (V->bl[pre].snap == 0) {
    if (V->st.snap == 0) V->st.snap = vsnap(V, head, &V->st);
    V->bl[pre].snap = V->st.snap;
  }
  else if (V->st.snap == 0) V->st.snap = V->bl[pre].snap;  /* (a new item is no value yet) */
  if (S->kill[head - S->h] == ~(uint64_t)0) { a = -1; run = 0; }
  if (run) { if (VISOBJ(RD(a + 1))) vreal(V, RD(a + 1)); RD(a + 3); }
  else if (a >= 0) { RD(a); RD(a + 1); RD(a + 2); }
  l = ++V->nl; L = &V->lp[l]; L->nl = l - 1;
  L->mem = (S->kill[head - S->h] == ~(uint64_t)0);
  L->head = head; L->end = S->lend[head - S->h]; L->a = a < 0 ? -1 : off + a; L->f = V->f;
  L->pre = (VR)pre; L->outer = (VR)V->cur; L->nphi = 0; L->last = 0;
  L->left = vleft(VF->code, L->head, L->end);
  L->set = set; L->up = S->up[head - S->h]; L->kill = S->kill[head - S->h];
  memset(L->phiof, 0, sizeof(L->phiof));
  L->run = 0; L->iv = 0;
  if (run) {
    VSeen *seen = &VF->seen[head - S->h];
    L->run = seen->run = (unsigned char)run; L->tab = RD(a + 1); L->step = 1;
    L->count = seen->count; L->init = RD(a + 3);
  }
  else if (a >= 0) {
    VR st = vstepk(V, head, a + 1);
    if (R->why) return 0;
    L->count = RD(a); L->init = RD(a + 2);
    if (VI(L->count)->ty != TY_INT || VI(L->init)->ty != TY_INT ||
        VI(st)->ty != TY_INT) return fail(R, "v:float loop");
    L->step = ISK(st) && KINT(st) == (short)KINT(st) ? (int)KINT(st) : 0;
    V->st.s[off + a + 1] = st;
    set &= ~VBIT(a + 1);
  }
  if (!L->mem) vobset_(V, l, set, &h, w);
  vremember(V, L);
  if (L->mem) vputs(V, &V->st, head, 0);
  V->cur = l;
  if ((L->first = (VR)newblock(V, pre)) == 0) return 0;
  vfall(V, pre, L->first);
  if (L->mem) return vera(V, L->first, head, 0, 0);
  V->st.block = L->first; V->st.snap = 0;
  mk = L->mk = L->kill ? vmarker(V) : 0;
  vobopen(V, l, &h, w);
  memcpy(L->start, V->st.s, sizeof(L->start));
  for (s = 0; s < 64; s++) if (L->kill >> s & 1) V->st.v[s] = mk;
  if (a >= 0) {
    L->cnt = append(V, VO_PHI, TY_INT, L->count, 0, 0, 0, L->first);
    if (!run && L->step == 0) RD(a + 2);  /* (a phi as the others are) */
    else L->iv = append(V, VO_PHI, TY_INT, L->init, 0, 0, 0, L->first);
    if (run) {
      V->st.s[off + a + 3] = L->phiof[off + a + 3] = L->iv;
      vrunvars(V, L->end - 1, a, L->iv, &VF->seen[head - S->h]);
    }
    else { L->phiof[off + a] = L->cnt; if (L->iv) L->phiof[off + a + 2] = L->iv; }
  }
  return R->why == NULL;
}

/* cut the table back to where loop 'l' began (0: the call) */
static void vcut (VC *V, int l) {
  VLoop *L = &V->lp[l];
  int i, b;
  for (i = V->n - 1; i >= L->n; i--) {
    V->chain[VI(i)->op] = VI(i)->prev;
    V->bl[VI(i)->block].cut = 1;
  }
  V->n = L->n;
  for (b = 0; b < L->nb; b++) {
    VBlock *B = &V->bl[b];
    VR r, last = 0;
    while (B->phi >= L->n) B->phi = VI(B->phi)->next;
    if (B->store >= L->n) B->store = 0;
    if (B->snap >= L->nsn) B->snap = 0;
    if (!B->cut) continue;
    B->cut = 0;
    for (r = B->first; r; r = VI(r)->next)
      if (r < L->n) {
        if (r == B->store) B->before = last;
        if (last) VI(last)->next = r; else B->first = r;
        last = r;
      }
    if (last) { VI(last)->next = 0; B->last = last; }
    else if (B->first >= L->n) B->first = B->last = 0;
  }
  for (i = 1; i <= L->nl; i++) {
    VLoop *M = &V->lp[i];
    while (M->nphi > 0 && M->phiof[M->slots[M->nphi - 1]] >= L->n)
      M->phiof[M->slots[--M->nphi]] = 0;
  }
  V->bl[L->pre].term = 0;
  V->nb = L->nb; V->nsn = L->nsn; V->nse = L->nse; V->nk = L->nk; V->npend = L->npend;
  V->nfr = L->nfr; V->ne = L->ne; V->room = L->room; V->nob = L->nob; V->nn = L->nn;
  V->st = L->in; V->cur = L->outer; V->nl = L->nl; V->dead = 0;
  if (!luaJ_mutated("t2.val.ntagcut"))  /* (a store before the loop: 'vnumtag' again) */
    V->ntag &= L->ntag | ~L->nput;
  memset(&V->st.s[V->nn], 0, (size_t)(VNAMES - V->nn) * sizeof(VR));
  for (i = 0; i < V->nob; i++)  /* keys that objects got since then */
    while (V->ob[i].n > 0 && V->ob[i].name[V->ob[i].n - 1] >= V->nn) V->ob[i].n--;
}

/* value 'r' becomes one of the start of the loop 'L': 'a', then 'b' */
static void vtophi (VC *V, const VLoop *L, VR r, VR a, VR b) {
  VIns *i = VI(r);
  VBlock *B = &V->bl[i->block];
  VR *p, last = 0;
  for (p = &V->chain[VO_LOAD]; *p != r; p = &VI(*p)->prev) ;
  *p = i->prev;
  for (p = &B->first; *p != r; p = &VI(*p)->next) last = *p;
  *p = i->next;
  if (B->last == r) B->last = last;
  if (B->before == r) B->before = last;
  for (p = &V->chain[VO_PHI]; *p > r; p = &VI(*p)->prev) ;  /* (in order: 'vcut') */
  i->prev = *p; *p = r;
  for (p = &V->bl[L->first].phi; *p > r; p = &VI(*p)->next) ;
  i->next = *p; *p = r;
  i->op = VO_PHI; i->a = a; i->b = b; i->c = 0; i->k = 0; i->ver = 0; i->block = L->first;
}

/* An item that each turn of the counted loop 'l' stores, and the next one loads: it is
   loaded before the loop, and then a value of the loop.  Only where that is all that
   the loop stores of its kind, in every turn (else a marker is its last version), and
   all items were checked before it */
static void vcarry (VC *V, int l, int ty) {
  VLoop *L = &V->lp[l];
  int m = VK_ITEM(ty), sub, kf;
  VR s = V->st.v[m], r, prev, t, q, inv, from;
  const VIns *S = VI(s);
  if (!(L->kill >> m & 1) || (L->kill >> VK_TAG(ty) & 1) || S->op != VO_STORE ||
      S->ver != L->mk || S->b == 0 ||
      VI(S->a)->op != VO_PTR || !vdom(V, VI(S->a)->block, L->pre) ||
      vinduct(V, S->b, &inv, &sub) != l) return;
  t = VI(S->a)->a;
  for (r = V->chain[VO_LOAD]; r >= L->n; r = prev) {
    const VIns *i = VI(r);
    prev = i->prev;
    if (i->a != S->a || i->b != S->b || i->ver != S->ver || i->ty != ty ||
        (i->k != S->k + 8 * sub * L->step && !luaJ_mutated("t2.val.carry"))) continue;
    from = vfirst(V, L, inv, sub, -i->k / 8, &kf);
    for (q = V->chain[VO_ALL]; q; q = VI(q)->prev) {
      const VIns *c = VI(q);
      if (c->a == t && c->b == from && c->c == L->count && c->ty == ty &&
          c->k == VALLK(kf, sub * L->step) && c->ver == V->st.v[VK_TAG(ty)] &&
          vdom(V, c->block, L->pre)) break;
    }
    if (q) {
      VState st = V->st;
      V->st = L->in; V->cur = L->outer; V->st.block = L->pre;
      from = vload(V, ty, S->a, from, -8 * kf, m);
      V->cur = l; V->st = st;
      vtophi(V, L, r, from, S->c);
    }
    return;
  }
}

/* The same for the fields and outer variables that each turn of loop 'l' loads and stores:
   where all stores of that kind go to known places, and the tag was checked before it.
   One more value that has no register would cost more than the load */
#ifndef VMAXKEEP
#define VMAXKEEP	5	/* values of the loop in registers of that kind before */
#endif
static void vkeep (VC *V, int l) {
  VLoop *L = &V->lp[l];
  VR r, prev;
  for (r = V->chain[VO_LOAD]; r >= L->n; r = prev) {
    const VIns *i = VI(r);
    int a = i->a, k = i->k, ty = i->ty, tag, m;
    int n = 0;
    VR s, v = 0, q;
    prev = i->prev;
    if (i->b != 0 || ty == TY_BOOL || i->ver != L->mk ||
        !vdom(V, VI(a)->block, L->pre)) continue;
    for (m = VK_UPV(TY_INT); m < 64; m++) {
      for (s = V->st.v[m]; s && VI(s)->op == VO_STORE && VI(s)->a == a && VI(s)->b == 0;
           s = VI(s)->ver)
        if (v == 0 && (VI(s)->k == k || luaJ_mutated("t2.val.keepk"))) v = (VR)VI(s)->c;
      if (v) break;
    }
    tag = VISUP(m) ? VK_UPTAG : VK_TAG(ty);
    if (v == 0 || s != i->ver || VI(v)->ty != ty || (L->kill >> tag & 1)) continue;
    for (q = V->bl[L->first].phi; q; q = VI(q)->next) n += ((VI(q)->ty == TY_FLT) == (ty == TY_FLT));
    if (n > VMAXKEEP) continue;
    for (q = V->chain[VO_TAG]; q; q = VI(q)->prev) {
      const VIns *c = VI(q);
      if (c->a == a && c->b == 0 && c->k == k + (int)offsetof(TValue, tt_) && c->ty == ty &&
          c->ver == L->in.v[tag] && vdom(V, c->block, L->pre)) break;
    }
    if (q) {
      VState st = V->st;
      V->st = L->in; V->cur = L->outer; V->st.block = L->pre;
      q = vload(V, ty, (VR)a, 0, k, m);
      V->cur = l; V->st = st;
      vtophi(V, L, r, q, v);
    }
  }
}

/* the end of the turn of the current loop, at 'pc'.  -1: a value has another type
   than at its start; 'V->tonum', 'V->toopt': they are to be phis of either type, or
   of one or nil, and no first turn apart helps; 'V->bad': see 'vobclose' */
static int vclose (VC *V, int pc) {
  TR *R = V->R;
  VLoop *L = &V->lp[V->cur];
  int i, s, to = L->run ? pc + 2 : L->a >= 0 ? pc + 1 : L->head, b;
  int own = L->a + (L->run ? 3 : 0), owns = L->a < 0 ? 0 : L->run ? 2 : 3;
#define OWN(s)	((s) >= own && (s) < own + owns)  /* its slots */
  int ty, apart = 0, peel = VF->seen[L->head - VF->sc->h].peel;
  VR poll;
  V->tonum = 0; memset(V->toopt, 0, sizeof(V->toopt));
  if (L->mem) {
    if (V->nob && V->st.snap == 0) V->st.snap = vsnap(V, L->head, &V->st);
    vputs(V, &V->st, L->head, 0); poll = vempty(V, L->head); L->nphi = 0;
  }
  else poll = vsnap(V, L->a >= 0 ? pc : L->head, &V->st);  /* (a new one: with the
                                       values that the next turn begins with) */
  if (V->nob && !L->mem && (i = vobclose(V, L, !peel)) <= 0) return i;
  if (L->a >= 0) {  /* values that go on after it */
    VHeld h;
    vheld(V, &V->st, to, &h);
    for (s = 0; s < V->nn; s++)
      if (V->st.s[s] != VDEAD && (V->st.s[s] & 0x80ff) == (VLAZY | V->cur))
        V->st.s[s] = h.on[s] && !OWN(s) ? RDS(s) : VDEAD;
  }
  if (L->a >= 0 && L->iv == 0) {  /* its step is no constant */
    s = L->a + 2;
    V->st.s[s] = viarith(V, VO_ADD, L->phiof[s], V->st.s[s - 1]);
  }
  for (i = 0; i < L->nphi; i++) {
    VR p, v;
    s = L->slots[i]; p = L->phiof[s];
    v = V->st.s[s] == VDEAD ? p : RDS(s);
    VDECIDED(v);
    if (VI(p)->ty == TY_WAYS) {
      VR u = vanyof(V, v);
      if (u == p) continue;
      if (VISOBJ(v) || (u && VI(u)->block == L->first)) apart = 2;  /* (a copy, maybe of
                                                      what a VO_PUT has changed) */
      else vputspare(V, v, VI(p)->k, V->st.block);
    }
    else if (VI(p)->ty == TY_MIX && ISNUM(v)) {
      VState st = V->st;
      VR tag;
      st.snap = poll;
      v = vfloatof(V, v, &st, pc, &tag);
      VI(VI(p)->a)->b = v; VI(VI(p)->b)->b = tag;
    }
    else if (VI(p)->ty == TY_OPT && (VI(v)->ty == TY_NIL || voptty(V, v) == voptty(V, p))) {
      VR is;
      v = voptof(V, v, voptty(V, p), &is);
      VI(VI(p)->a)->b = v; VI(VI(p)->b)->b = is;
    }
    else if (VI(p)->ty == TY_OPT && VI(v)->ty == TY_OPT && !luaJ_mutated("t2.val.optopt"))
      apart = 2;  /* (nil or a value of another type) */
    else if (VI(v)->ty == VI(p)->ty) VI(p)->b = v;
    else if (peel && s >= VF->off && s < VFLD && (ty = VI(p)->ty == TY_NIL ? voptty(V, v) :
             VI(v)->ty == TY_NIL || VI(v)->ty == TY_OPT ? voptty(V, p) : 0) != 0)
      V->toopt[ty - 1] |= VBIT(s - VF->off);
    else if (!ISNUM(v) || !ISNUM(p) || s < VF->off || s >= VFLD) apart = 2;
    else if (peel || VI(p)->ty != TY_INT || VI(v)->ty != TY_FLT) V->tonum |= VBIT(s - VF->off);
    else if (apart == 0) apart = 1;
  }
  if (apart) V->tonum = 0;
  if (apart || V->tonum || V->toopt[0] | V->toopt[1] | V->toopt[2]) return -1;
  if (L->a >= 0 && !L->mem) {
    vcarry(V, V->cur, TY_INT); vcarry(V, V->cur, TY_FLT);
    if (R->why) return 0;
  }
  if (L->kill && !L->mem) vkeep(V, V->cur);
  b = V->st.block;
  V->bl[b].snap = poll;
  L->last = (VR)(V->nb - 1);
  V->bl[b].succ[0] = L->first; V->bl[L->first].pred[1] = (VR)b; V->bl[L->first].np = 2;
  if (L->a >= 0) {
    append(V, VO_LOOP, 0, L->cnt, L->iv, 0, L->step, b);
    V->bl[b].term = VT_LOOP;
    V->cur = L->outer;
    if ((s = newblock(V, b)) == 0) return 0;
    V->bl[b].succ[1] = (VR)s; V->bl[b].likely = 1;
    V->bl[s].pred[0] = (VR)b; V->bl[s].np = 1;
    V->st.block = (VR)s; V->st.snap = 0;
    for (s = 0; s < V->nn; s++) {
      lua_Integer k;
      VR v = V->st.s[s];
      if (OWN(s)) { V->st.s[s] = VDEAD; continue; }
      if (v < V->n && VI(v)->ty == TY_INT && L->iv &&
          vbase(V, v, &k) == L->iv)
        V->st.s[s] = PURE(VO_LAST, TY_INT, L->iv, vkint(V, intop(-, k, L->step)), 0);
    }
    if (L->kill && !luaJ_mutated("t2.val.stored")) {  /* (what was stored may be the
                                                        index, too) */
      VR mk = vmarker(V);
      for (s = 0; s < 64; s++) if (L->kill >> s & 1) V->st.v[s] = mk;
    }
  }
  else {
    V->bl[b].term = VT_FALL;
    V->cur = L->outer; V->dead = 1;
  }
  if (L->run) vrunend(V, pc, L->a - VF->off, PURE(VO_LAST, TY_INT, L->iv, vkint(V, -1), 0),
                      &VF->seen[L->head - VF->sc->h]);
  return R->why == NULL;
}

/* }====================================================== */


/*
** {======================================================
** From bytecode to values
** =======================================================
*/

static Ref vexitref (VC *V, int sn, int kind);
#include "ljit_r_vcall.h"

/* the start of a counted loop at 'pc': its count, and the way without a turn */
static int vforprep (VC *V, int pc) {
  Instruction i = VF->code[pc];
  int a = GETARG_A(i), s = VF->off + a, yes, no;
  VR init = RD(a), lim = RD(a + 1), step = RD(a + 2), by = step, c;
  int down;
  if (V->R->why) return 0;
  vnumbers(V, init, lim);
  if (VI(step)->ty != TY_INT || VI(init)->ty != TY_INT || !ISNUM(lim))
    return fail(V->R, "v:for");
  if (ISK(step)) down = (KINT(step) < 0);
  else {  /* as the last one was, which is still there */
    const TValue *o = s + 1 < V->R->nr ? frameval(V->R, s + 1) : NULL;
    down = (o != NULL && ttisinteger(o) && ivalue(o) < 0);
  }
  if (down) by = viarith(V, VO_SUB, vkint(V, 0), step);
  if (!ISK(by)) PURE(VO_GE, 0, by, vkint(V, 1), 0);
  else if (KINT(by) <= 0) return fail(V->R, "v:step");
  if (VI(lim)->ty != TY_INT) {
    lua_Number f = ISK(lim) ? knum(V, lim) : 0;
    if (!(f >= -1e15 && f <= 1e15)) return fail(V->R, "v:for");
    lim = ISK(lim) ? vkint(V, (lua_Integer)(down ? l_mathop(ceil)(f) : l_floor(f)))
        : PURE(VO_LIBX, TY_INT, vtoexact(V, lim), 0, down ? VL_CEIL : VL_FLOOR);
  }
  vsnapnow(V);
  vbranch(V, VC_LE, down ? lim : init, down ? init : lim, &yes, &no);
  if (no) {
    VState st = V->st;
    V->st.block = (VR)no;
    V->st.s[s] = V->st.s[s + 1] = V->st.s[s + 2] = VDEAD;
    vgoto(V, FORPREPTO(pc, i), 1);
    V->st = st;
  }
  if (yes == 0) { V->dead = 1; return V->R->why == NULL; }
  V->st.block = (VR)yes;
  V->bl[yes].snap = V->st.snap;  /* (again from here) */
  c = viarith(V, VO_SUB, down ? init : lim, down ? lim : init);
  if (!ISK(by) || KINT(by) != 1) {
    if (!ISK(c)) PURE(VO_GE, 0, c, vkint(V, 0), 0);
    if (ISK(c) && ISK(by) && KINT(c) >= 0) c = vkint(V, KINT(c) / KINT(by));
    else c = viarith(V, VO_IDIV, c, by);
  }
  V->st.s[s] = c; V->st.s[s + 1] = step; V->st.s[s + 2] = init;
  return V->R->why == NULL;
}

/* both ways after the comparison at 'pc', which is that of 'x' and 'y' by 'cond'; or
   where 'x' is no boolean, what a test of it gives */
static int vtest (VC *V, int pc, VR x, VR y, int cond) {
  const VFrame *F = VF;
  Instruction i = F->code[pc];
  int k = GETARG_k(i), to = pc + 2 + GETARG_sJ(F->code[pc + 1]), yes, no, w;
  VR v = x, opt = VI(x)->ty == TY_OPT ? x : 0;
  int none = VI(y)->ty == TY_NIL;
  VState st;
  if (opt) { x = VI(opt)->b; y = vkint(V, !none); }
  else if (VI(x)->ty == TY_WAYS) {  /* by its tag: 'y' is nil or a boolean, or 0: is it true? */
    VR tag = PURE(VO_TMPI, TY_INT, x, 0, 0);
    if (y == 0) { x = vkint(V, LUA_VFALSE); y = tag; cond = VC_LT; }
    else { x = tag; y = vkint(V, VI(y)->ty == TY_NIL ? LUA_VNIL : KINT(y) ? LUA_VTRUE : LUA_VFALSE); }
  }
  else if (cond == VC_EQ && VI(y)->ty == TY_BOOL && (w = vtruth(V, x)) >= 0) x = vkbool(V, w);
  vbranch(V, cond, x, y, &yes, &no);
  st = V->st;
  for (w = 0; w < 2; w++) {
    int b = w ? no : yes, t = (w ? !k : k) ? to : pc + 2;
    if (b == 0) continue;
    V->st = st; V->st.block = (VR)b;
    if (opt) v = vsettle(V, opt, w == none);
    if (GET_OPCODE(i) == OP_TESTSET && w != k)  /* (it may jump to the next one) */
      V->st.s[F->off + GETARG_A(i)] = VI(v)->ty == TY_BOOL ? vkbool(V, !w) : v;
    if (t == pc + 2) V->bl[V->bl[b].pred[0]].likely = (unsigned char)w;
    vgoto(V, t > pc ? t : F->sc->lend[t - F->sc->h], 0);
  }
  V->dead = 1;
  return V->R->why == NULL;
}

/* a string that is known to be a short one: of these, each is equal only to itself.
   (Not of others with so few characters: 'lua_pushexternalstring') */
static int vshort (const VC *V, VR r) {
  return ISK(r) ? ((const TString *)V->ex[r])->tt == LUA_VSHRSTR
                : VI(r)->op == VO_LIBX && VI(r)->k == VL_CHAR;
}

/* `type(v) == "name"`, also of a variable that holds that type 'x' of a TY_WAYS: the
   number of the type or -1.  Where they are equal 'v' is expected to have that type */
static int vtypename (VC *V, VR x, const TString *name) {
  static const unsigned char tys[] = {TY_NIL, TY_BOOL, 0, TY_FLT, TY_STR, TY_TAB, TY_FN,
                                      TY_UD, TY_TH};
  int k;
  if (VI(x)->op != VO_LOAD || !ISK(VI(x)->a) ||
      KINT(VI(x)->a) != (lua_Integer)ADDR(&luaJ_name(V->R->L, 0))) return -1;
  for (k = LUA_NUMTYPES - 1; k >= 0 && name != luaJ_name(V->R->L, k); k--) ;
  if (k >= 0 && luaJ_name(V->R->L, LUA_TLIGHTUSERDATA) != name) {
    VR v = VI(VI(VI(x)->b)->a)->a;  /* (its tag & 15 is the index) */
    if (V->ity[v] != tys[k] && !(k == LUA_TNUMBER && V->ity[v] == TY_INT)) {
      V->ity[v] = tys[k]; V->ex[v] = NULL;
    }
    return k;
  }
  return -1;
}

static int vcompare (VC *V, int pc) {
  TR *R = V->R;
  const VFrame *F = VF;
  Instruction i = F->code[pc];
  OpCode op = GET_OPCODE(i);
  int a = GETARG_A(i), cond, k;
  int eq = (op == OP_EQ || op == OP_EQK || op == OP_EQI);
  int exact = 0;
  VR x = RDW(op == OP_TESTSET ? GETARG_B(i) : a), y;
  if (VI(x)->ty == TY_WAYS && (op == OP_EQK || op == OP_TEST || op == OP_TESTSET)) {
    y = op == OP_EQK ? vkval(V, &F->sc->p->k[GETARG_B(i)]) : 0;
    if (y == 0 || VI(y)->ty >= TY_BOOL) return vtest(V, pc, x, y, VC_EQ);
    if (VI(y)->ty == TY_STR && vshort(V, y))
      return vtest(V, pc, PURE(VO_ANYEQ, TY_BOOL, x, y, 0), vkbool(V, 1), VC_EQ);
  }
  if (eq && vseveral(V)) {
    y = op == OP_EQ ? RDW(GETARG_B(i)) : op == OP_EQK ?
        vkval(V, &F->sc->p->k[GETARG_B(i)]) : vkint(V, GETARG_sB(i));
    if (VI(x)->ty == TY_WAYS || VI(y)->ty == TY_WAYS) {
      x = vways(V, x); y = vways(V, y);
      return vtest(V, pc, WORLD(VO_SAME, TY_BOOL, x, y, 0), vkbool(V, 1), VC_EQ);
    }
  }
  if (op == OP_EQK && ttisstring(&F->sc->p->k[GETARG_B(i)]) &&
      (k = vtypename(V, x, tsvalue(&F->sc->p->k[GETARG_B(i)]))) >= 0)
    return vtest(V, pc, VI(x)->b, vkint(V, k), VC_EQ);
  x = RDO(op == OP_TESTSET ? GETARG_B(i) : a);
  if (op == OP_TEST || op == OP_TESTSET) return vtest(V, pc, x, vkbool(V, 1), VC_EQ);
  if (op == OP_LT || op == OP_LE || op == OP_EQ) y = RDO(GETARG_B(i));
  else if (op == OP_EQK) y = vkval(V, &F->sc->p->k[GETARG_B(i)]);
  else y = vkint(V, GETARG_sB(i));
  if (eq && VI(y)->ty == TY_OPT) { VR t = x; x = y; y = t; }
  if (eq && VI(x)->ty == TY_OPT && visnil(V, y)) return vtest(V, pc, x, y, VC_EQ);
  if (eq && VI(x)->ty == TY_OPT && VI(y)->ty == TY_TAB) {  /* (a nil is no table) */
    int yes, no;
    VState st;
    vbranch(V, VC_EQ, VI(x)->b, vkint(V, 1), &yes, &no);
    st = V->st;
    if (no) {
      V->st.block = (VR)no;
      (void)vsettle(V, x, 0);
      if (!vtest(V, pc, vkbool(V, 0), vkbool(V, 1), VC_EQ)) return 0;
      if (!yes) return 1;
      V->st = st; V->dead = 0;
    }
    V->st.block = (VR)yes; V->st.snap = 0;
    x = vsettle(V, x, 1);
  }
  x = vsome(V, x); y = vsome(V, y);
  if (!eq) (void)vnumbers(V, x, y);
  VDECIDED(x); VDECIDED(y);
  if (R->why) return 0;
  cond = (op == OP_LT || op == OP_LTI || op == OP_GTI) ? VC_LT :
         (op == OP_LE || op == OP_LEI || op == OP_GEI) ? VC_LE : VC_EQ;
  if (op == OP_EQ && x != y) {
    if (VISOBJ(x) && vobevent(V, x, TM_EQ)) x = vreal(V, x);
    if (VISOBJ(y) && vobevent(V, y, TM_EQ)) y = vreal(V, y);
    if (R->why) return 0;
  }
  if (op == OP_EQ && x != y && (VISOBJ(x) || VISOBJ(y)) &&  /* nothing is the same */
      (VI(x)->ty == TY_TAB || VI(y)->ty == TY_TAB)) {
    vnometa(V, VISOBJ(x) ? y : x, TM_EQ);
    x = vkbool(V, 0); y = vkbool(V, 1);
  }
  else if (eq && VISOBJ(x) && VISOBJ(y)) { y = vkbool(V, x == y); x = vkbool(V, 1); }
  if (ISNUM(x) && ISNUM(y)) {
    VR tag;
    if (VI(x)->ty != VI(y)->ty || VI(x)->ty == TY_MIX) {
      exact = 1;
      x = vfloatof(V, x, &V->st, pc, &tag); y = vfloatof(V, y, &V->st, pc, &tag);
      if (R->why) return 0;
    }
  }
  else if (VI(x)->ty == TY_STR && VI(y)->ty == TY_STR) {
    if (x == y && eq) { x = y = vkbool(V, 1); }
    else if (!eq || !vshort(V, x) || !vshort(V, y)) {
      int le = (op == OP_LE);  /* x <= y: not y < x */
      x = eq ? PURE(VO_LIB, TY_BOOL, x, y, VL_EQ) :
          WORLD(VO_LIB, TY_BOOL, le ? y : x, le ? x : y, VL_LESS);  /* (the locale) */
      y = vkbool(V, !le); cond = VC_EQ;
    }
  }
  else if (!eq) {  /* a metamethod */
    int flip = (op == OP_GTI || op == OP_GEI);
    if (op >= OP_LTI && GETARG_C(i)) y = vtoflt(V, y);
    if (!ISNUM(x) && VI(x)->ty != TY_TAB && !VISOBJ(x)) return fail(R, "v:compare");
    if (R->why) return 0;
    if (flip) { VR t = x; x = y; y = t; }
    return vevcall(V, pc, vevent2(V, x, y, cond == VC_LT ? TM_LT : TM_LE), x, y, 0,
                   F->sc->p->maxstacksize);
  }
  else if (VI(x)->ty != VI(y)->ty) { x = vkbool(V, 0); y = vkbool(V, 1); }
  else if (VI(x)->ty == TY_NIL) y = x;
  else if (x != y && VI(x)->ty == TY_TAB) {
    int yes, no;
    VR fn = 0;
    VState st;
    if (vfact(V, F->code + pc) == NULL) {
      fn = vevent(V, x, TM_EQ);
      if (fn == 0 && R->why == NULL && vnoevent(V, x, TM_EQ)) {
        fn = vevent(V, y, TM_EQ);
        if (fn == 0 && R->why == NULL && vnoevent(V, y, TM_EQ))
          return vtest(V, pc, x, y, VC_EQ);
      }
    }
    if (fn == 0 || R->why) {  /* (tables of several classes) */
      R->why = NULL;
      V->floor = 0;
      x = WORLD(VO_LIB, TY_INT, x, y, VL_TABEQ);
      if (!luaJ_mutated("t2.val.tabeq")) PURE(VO_IS, TY_INT, x, vkint(V, 2), 1);
      return vtest(V, pc, x, vkint(V, 1), VC_EQ);
    }
    vbranch(V, VC_EQ, x, y, &yes, &no);
    st = V->st;
    V->st.block = (VR)yes;
    if (!vtest(V, pc, vkbool(V, 1), vkbool(V, 1), VC_EQ)) return 0;
    V->st = st; V->st.block = (VR)no; V->st.snap = 0; V->dead = 0;
    return vevcall(V, pc, fn, x, y, 0, F->sc->p->maxstacksize);
  }
  else if (x != y && VI(x)->ty == TY_UD)  /* ('__eq') */
    return fail(R, "v:compare");
  if (op == OP_GTI || op == OP_GEI) { VR t = x; x = y; y = t; }
  if (exact && !luaJ_mutated("t2.val.exactcmp")) {  /* (as in 'vexacts') */
    if (!ISK(x)) VI(x)->exact = 1;
    if (!ISK(y)) VI(y)->exact = 1;
  }
  return vtest(V, pc, x, y, cond);
}

/* operand C of a store */
static VR vrkc (VC *V, Instruction i) {
  const TValue *k = &VF->sc->p->k[GETARG_C(i)];
  VR v = GETARG_k(i) ? vkval(V, k) : RDW(GETARG_C(i));
  return VI(v)->ty == TY_WAYS ? v : vsome(V, v);  /* (any type: 'vsetany') */
}

/* register 'a' as a key */
static VR vkeyof (VC *V, int a) {
  VR r = RDW(a);
  return VI(r)->ty == TY_WAYS && vseveral(V) ? r : RD(a);
}

/* Does a loop over 'ipairs' look at each item, not at the number of those of one type?
   So if there are none yet, or a check of that failed, at its call 'pc' or its end */
static unsigned char veach (VC *V, int pc, int end, VR t) {
  const Instruction *code = VF->code;
  TValue o;
  return vseen(V, t, 1, &o) == 0 || vfact(V, code + pc) || vfact(V, code + end);
}

/* the call at 'pc' of 'ipairs' and the TFORPREP after it: the count of its items of
   one type, and the way without a turn; or see 'vlistturn' */
static int vipairs (VC *V, int pc) {
  TR *R = V->R;
  const VFrame *F = VF;
  Instruction i = F->code[pc];
  int a = GETARG_A(i), end = pc + 2 + GETARG_Bx(F->code[pc + 1]), ty, yes, no;
  VR *ra = &V->st.s[F->off];
  VR f = vkfn(V, RD(a)), t = RD(a + 1), n;
  VSeen *seen = &F->seen[pc + 2 - F->sc->h];
  TValue o;
  if (VISOBJ(t)) t = vreal(V, t);
  if (R->why || !ISTAB(t)) return 0;
  if (f != vkbits(V, TY_CFN, ADDR(luaJ_ipairs)) || GETARG_B(i) != 2 ||
      GETARG_C(F->code[end]) > 2 ||
      GETARG_A(F->code[end]) != a)  /* (for ... in f, ipairs(t)) */
    return fail(R, "v:iterator");
  vccall(V, a + 6);
  ra[a] = vkbits(V, TY_CFN, ADDR(luaJ_ipairsaux));
  if ((seen->each = veach(V, pc, end, t)) != 0) {
    ra[a + 2] = vkint(V, 0); ra[a + 3] = vkbits(V, TY_NIL, 0);
    return 1;
  }
  ty = vseen(V, t, 1, &o);
  n = TAGGED(VO_RUN, TY_INT, t, vkint(V, 0), ty);
  ra[a + 2] = vkbits(V, TY_NIL, 0);
  vbranch(V, VC_LT, vkint(V, 0), n, &yes, &no);
  if (no) {
    VState st = V->st;
    V->st.block = (VR)no;
    vrunend(V, end, a, 0, seen);
    vgoto(V, end + 2, 1);
    V->st = st;
  }
  V->st.block = (VR)yes;
  V->bl[yes].snap = V->st.snap;  /* (again from here) */
  seen->count = vaddk(V, n, -1);
  seen->ver = V->st.v[VK_TAGS]; seen->tver = V->st.v[VK_TAG(ty)];
  ra[a + 3] = vkint(V, 1);
  return R->why == NULL && vopen(V, pc + 2, a, ty);
}

/* the region begins in a loop over 'ipairs'.  (With one variable the type of the item of
   this turn is not known, and not asked for: the loop's own slot of the table is another
   value than the one that the program reads, see 'L->tab') */
static int vinrun (VC *V, int a, int nvars) {
  TR *R = V->R;
  VR t = RD(a + 1), i = RD(a + 3);
  TValue o;
  int ty;
  if (R->why || !ISTAB(t)) return 0;
  if (!ttislcf(frameval(R, a)) || fvalue(frameval(R, a)) != luaJ_ipairsaux ||
      VI(i)->ty != TY_INT || nvars > 2) return fail(R, "v:iterator");
  V->st.s[a] = vkfn(V, RD(a));
  vccall(V, a + 6);
  if ((VF->seen[0].each = veach(V, V->pc, V->pc, t)) != 0)
    return visnil(V, RD(a + 2)) || fail(R, "v:iterator");  /* (to be closed) */
  ty = vseen(V, t, 1, &o);
  if (nvars == 2) {
    WORLD(VO_ITEM, 0, t, i, a + 4);
    vemit(V, VO_TAG, ty, ARRAYOF(t), i, 0, -1 + (int)sizeof(unsigned), VK_TAG(ty));
  }
  VF->seen[0].count = TAGGED(VO_RUN, TY_INT, t, i, ty);
  VF->seen[0].ver = V->st.v[VK_TAGS];
  VF->seen[0].tver = V->st.v[VK_TAG(ty)];
  return vopen(V, R->h, a, ty);
}

/* one instruction */
static int vlower (VC *V, int pc) {
  TR *R = V->R;
  Instruction i = VF->code[pc];
  const TValue *k = VF->sc->p->k;
  VR *ra = &V->st.s[VF->off];
  VR t;
  int a = GETARG_A(i), b = getarg(i, POS_B, SIZE_B), c = getarg(i, POS_C, SIZE_C);
  VR r = 0;
  if (V->nob || GET_OPCODE(i) == OP_NEWTABLE) {
    int x = vlowobj(V, pc);
    if (x >= 0) return x;
  }
  switch (GET_OPCODE(i)) {
    case OP_MOVE: r = RDW(b); break;
    case OP_LOADI: r = vkint(V, GETARG_sBx(i)); break;
    case OP_LOADF: r = vkflt(V, cast_num(GETARG_sBx(i))); break;
    case OP_LOADK: r = vkval(V, &k[GETARG_Bx(i)]); break;
    case OP_LOADFALSE: r = vkbool(V, 0); break;
    case OP_LOADTRUE: r = vkbool(V, 1); break;
    case OP_LFALSESKIP:
      ra[a] = vkbool(V, 0);
      vgoto(V, pc + 2, 0); V->dead = 1;
      return R->why == NULL;
    case OP_LOADNIL:
      r = vkbits(V, TY_NIL, 0);
      while (b-- > 0) ra[a + b + 1] = r;
      break;
    case OP_NOT:
      r = RDO(b); VDECIDED(r);
      r = VI(r)->ty == TY_OPT ? PURE(VO_BXOR, TY_BOOL, VI(r)->b, vkint(V, 1), 0) :
          VI(r)->ty != TY_BOOL ? vkbool(V, VI(r)->ty == TY_NIL) :
          ISK(r) ? vkbool(V, !KINT(r)) : PURE(VO_BXOR, TY_BOOL, r, vkint(V, 1), 0);
      break;
    case OP_GETUPVAL: r = vupval(V, b, 0); break;
    case OP_SETUPVAL: vupval(V, b, RD(a)); return R->why == NULL;
    case OP_GETTABLE: r = vitem(V, RD(b), vkeyof(V, c), 0); break;
    case OP_GETI: r = vitem(V, RD(b), vkint(V, c), 0); break;
    case OP_SETTABLE: vitem(V, RD(a), vkeyof(V, b), vrkc(V, i)); return R->why == NULL;
    case OP_SETI: vitem(V, RD(a), vkint(V, b), vrkc(V, i)); return R->why == NULL;
    case OP_GETFIELD: r = vgetfield(V, RD(b), tsvalue(&k[c])); break;
    case OP_SETFIELD:
      if (luaJ_t1select(VF->sc->p)[pc].tpl != NULL && !GETARG_k(i)) {
        t = vrkc(V, i); VDECIDED(t);
        if (VI(t)->ty == TY_WAYS && vfact(V, VF->code + pc) == NULL)
          PURE(VO_NZ, 0, PURE(VO_TMPI, TY_INT, t, 0, 0), 0, 0);
        else if ((VI(t)->ty == TY_NIL || VI(t)->ty == TY_OPT || VI(t)->ty == TY_WAYS) &&
                 !luaJ_mutated("t2.val.nilfield"))
          return fail(R, "v:nil field");  /* ('luaJ_h_nilfield') */
      }
      vsetfield(V, RD(a), tsvalue(&k[b]), vrkc(V, i)); return R->why == NULL;
    case OP_VARARG: return vvarargs(V, i);
    case OP_GETVARG:
      t = RD(c);
      if (VF->va == 0 || !ISK(t) || VI(t)->ty != TY_INT) return fail(R, "v:vararg");
      r = vextra(V, KINT(t)); break;
    case OP_SELF:
      t = RD(b); VDECIDED(t);
      r = vmethod(V, t, tsvalue(&k[c]));
      if (R->why) return 0;
      ra[a + 1] = t; break;
    case OP_GETTABUP: r = vgetfield(V, vupval(V, b, 0), tsvalue(&k[c])); break;
    case OP_SETTABUP:
      vsetfield(V, vupval(V, a, 0), tsvalue(&k[b]), vrkc(V, i)); return R->why == NULL;
    case OP_CLOSE:
      WORLD(VO_CLOSED, 0, 0, 0, VF->off + a); return R->why == NULL;
    case OP_LEN:
      r = RD(b);
      if (VI(r)->ty == TY_STR) r = vstrlen(V, r);
      else if (!ISTAB(r)) return 0;
      else r = TAGGED(VO_LEN, TY_INT, r, 0, 0);
      break;
    case OP_UNM:
      r = vonlyflt(V, RD(b));
      if (!ISNUM(r)) return fail(R, "v:operand");
      r = VI(r)->ty == TY_INT ? viarith(V, VO_SUB, vkint(V, 0), r)
                              : PURE(VO_NEG, TY_FLT, r, 0, 0);
      break;
    case OP_ADDI: r = varith(V, VO_ADD, RD(b), vkint(V, GETARG_sC(i))); break;
    case OP_SHRI: r = varith(V, VO_SHR, RD(b), vkint(V, GETARG_sC(i))); break;
    case OP_SHLI: r = varith(V, VO_SHL, vkint(V, GETARG_sC(i)), RD(b)); break;
    case OP_BNOT: r = varith(V, VO_BXOR, RD(b), vkint(V, -1)); break;
    case OP_POWK: {
      const TValue *e = &k[c];
      r = vpow(V, RD(b), vkval(V, e));
      break;
    }
    case OP_POW: r = vpow(V, RD(b), RD(c)); break;
    case OP_CONCAT: r = vconcat(V, a, b); break;
    default: {
      static const unsigned char ops[] = {VO_ADD, VO_SUB, VO_MUL, VO_MOD, 0, VO_DIV,
        VO_IDIV, VO_BAND, VO_BOR, VO_BXOR, VO_SHL, VO_SHR};
      OpCode op = GET_OPCODE(i);
      if (op >= OP_ADDK && op <= OP_BXORK)
        r = varith(V, ops[op - OP_ADDK], RD(b), vkval(V, &k[c]));
      else if (op >= OP_ADD && op <= OP_SHR && ops[op - OP_ADD] != 0)
        r = varith(V, ops[op - OP_ADD], RD(b), RD(c));
      else return fail(R, "v:instruction");
    }
  }
  if (R->why) return 0;
  ra[a] = r;
  return 1;
}

/* the current loop once more after its 'vclose': its new pc, or -1 */
static int vretry (VC *V, int a, int run) {
  int head = V->lp[V->cur].head;
  VSeen *seen = &VF->seen[head - VF->sc->h];
  int j;
  uint64_t other = V->tonum;
  for (j = 0; j < 3; j++) other |= V->toopt[j];
  if (V->bad) {  /* the object is a table before the loop */
    VR r = V->bad;
    V->bad = 0;
    vcut(V, V->cur); V->pc = head;
    vreal(V, r);
    return vopen(V, head, a, run) ? head : -1;
  }
  if (other == 0 && seen->peel) { V->R->why = "v:types in loop"; return -1; }
  vcut(V, V->cur);
  seen->num |= V->tonum;
  for (j = 0; j < 3; j++) seen->opt[j] |= V->toopt[j];
  if (other) return vopen(V, head, a, run) ? head : -1;
  seen->peel = 1;
  return head;
}

/* a jump back to 'head', from 'pc': its new pc, or -1 */
static int vback (VC *V, int head, int pc) {
  VSeen *seen = &VF->seen[head - VF->sc->h];
  int res;
  if (seen->peel & 1) {  /* the end of the first turn, or the way in */
    int b = newblock(V, V->st.block);
    seen->peel = seen->peel == 1 ? 2 : 0;
    if (b == 0) return -1;
    vfall(V, V->st.block, b); V->st.block = (VR)b; V->st.snap = 0;
    return vopen(V, head, -1, 0) ? head : -1;
  }
  res = vclose(V, pc);
  if (res < 0) return vretry(V, -1, 0);
  seen->peel = 0;
  return res ? pc + 1 : -1;
}

/* the end of a turn of a counted loop, at 'pc': its new pc, or -1 */
static int vturn (VC *V, int pc) {
  TR *R = V->R;
  const VFrame *F = VF;
  Instruction i = F->code[pc];
  VR *ra = &V->st.s[F->off];
  int run = (GET_OPCODE(i) == OP_TFORCALL), a = GETARG_A(i), last = pc + run, yes, no, ty;
  int head = last + 1 - GETARG_Bx(F->code[last]), res;
  VSeen *seen = &F->seen[head - F->sc->h];
  const VLoop *L = &V->lp[V->cur];
  int mem = V->cur && L->mem && L->head == head && L->f == V->f;
  if (seen->peel == 1 || mem) {  /* the end of the first turn */
    VR c = run ? seen->count : RD(a), iv = RD(a + (run ? 3 : 2));
    VR step = run ? vkint(V, 1) : mem ? RD(a + 1) : vstepk(V, head, a + 1);
    VState st;
    if (R->why) return -1;
    if (VI(c)->ty != TY_INT || VI(iv)->ty != TY_INT || VI(step)->ty != TY_INT) {
      R->why = "v:float loop"; return -1;
    }
    vbranch(V, VC_EQ, c, vkint(V, 0), &yes, &no);
    st = V->st;
    if (yes) {
      V->st.block = (VR)yes;
      if (run) vrunend(V, pc, a, iv, seen);
      else ra[a] = ra[a + 1] = ra[a + 2] = VDEAD;
      vgoto(V, last + 1, 0);
    }
    V->st = st;
    if (!mem) seen->peel = 2;
    if (no == 0) { V->dead = 1; return last + 1; }
    V->st.block = (VR)no; V->st.snap = 0;
    if (run && !luaJ_mutated("t2.val.runsnap"))  /* (the new item is no value yet) */
      V->bl[no].snap = vsnap(V, pc, &V->st);
    c = vaddk(V, c, -1);
    if (run) seen->count = c; else ra[a] = c;
    ra[a + (run ? 3 : 2)] = viarith(V, VO_ADD, iv, step);
    if (mem) return R->why == NULL && vclose(V, pc) ? pc + 1 : -1;
    return R->why == NULL && vopen(V, head, a, run ? seen->run : 0) ? head : -1;
  }
  ty = V->lp[V->cur].run;
  res = vclose(V, pc);
  if (res == 0) return -1;
  if (res > 0) { seen->peel = 0; return last + 1; }
  if (vretry(V, a, ty) < 0) return -1;
  if (ty && seen->peel == 1) vrunvars(V, pc, a, RD(a + 3), seen);
  return R->why == NULL ? head : -1;
}

/* what a loop over 'next' finds in table 't': the types of its keys and values, and
   the first ones; TY_WAYS: several.  Tables with both parts are refused */
static int ventries (VC *V, VR t, int *ty, TValue *o) {
  const Table *h = (const Table *)V->ex[t];
  unsigned i, n;
  if (vfact(V, VF->code + V->pc)) ty[0] = ty[1] = TY_WAYS;  /* (others had other types) */
  else ty[0] = ty[1] = 0;
  setnilvalue(&o[0]); setnilvalue(&o[1]);
  if (h == NULL) { ty[0] = ty[1] = TY_WAYS; return V->R->why == NULL; }
  if (V->R->why) return 0;
  n = h->asize < 1000 ? h->asize : 1000;
  for (i = 0; i < n + sizenode(h) && i < 2000; i++) {
    TValue x[2];
    int j;
    if (i < n) {
      if (tagisempty(*getArrTag(h, i))) continue;
      setivalue(&x[0], i + 1);
      farr2val(h, i, *getArrTag(h, i), &x[1]);
    }
    else {
      const Node *d = gnode(h, i - n);
      if (isempty(gval(d))) continue;
      x[0].value_ = keyval(d); settt_(&x[0], keytt(d));
      x[1] = *gval(d);
    }
    for (j = 0; j < 2; j++) {
      int y = vtypeof(&x[j]);
      if (ty[j] == 0) ty[j] = y;
      if (ttisnil(&o[j])) o[j] = x[j];
      if (y != ty[j]) ty[j] = TY_WAYS;
    }
  }
  if (ty[0] == 0) ty[0] = ty[1] = TY_WAYS;  /* (it is empty) */
  return 1;
}

#define VHASHED(t)	(V->ex[t] == NULL || ((const Table *)V->ex[t])->asize == 0)
#define VNODES(t)	WORLD(VO_PTR, TY_INT, t, 0, (int)offsetof(Table, node))

/* what the spare slot k has got, like 'o' if that is not nil */
static VR vspare (VC *V, int k, const TValue *o) {
  VR r = append(V, VO_ANY, TY_WAYS, 0, 0, 0, k, V->st.block);
  V->ity[r] = (unsigned char)(ttisnil(o) ? 0 : vtypeof(o));
  return r;
}

/* the value of node 'q', or its key, of any type, like 'o' */
static VR ventry (VC *V, VR q, int key, const TValue *o) {
  VR r;
  int k = V->tmp ? V->tmp : 1;
  if (k >= VMAXSPARE) return (VR)!fail(V->R, "v:types");
  V->tmp = k + 1;
  r = append(V, VO_COPY, 0, q, 0, 0, VSPARE | k, V->st.block);
  VI(r)->d = (VR)key;
  return vspare(V, k, o);
}

/* did a table at 'pc' have the other part, too? */
static int vfailed (VC *V, const Instruction *pc) {
  const TRFb *f = vfact(V, pc);
  return f && (f->here & OWN_SET);
}

/* a way to the next entry in a loop over 'next' with the slots from 'a' on: from the
   TFORCALL at 'pc' or, before the first one, the TFORPREP; where to go on, or -1.  Slot
   a + 2, which has nil, remembers the node */
static int vnextturn (VC *V, int pc, int a, int first) {
  TR *R = V->R;
  const VFrame *F = VF;
  VR *ra = &V->st.s[F->off];
  int call = first ? pc + 1 + GETARG_Bx(F->code[pc]) : pc, head = call + 2 -
             GETARG_Bx(F->code[call + 1]), n = GETARG_C(F->code[call]), yes, no, ty[2], hash, whole,
      k = 0;
  VSeen *seen = &F->seen[head - F->sc->h];
  VR t = RD(a + 1), q, v = VDEAD;
  VState st;
  TValue o[2];
  V->refused = 1;
  if (R->why || !ISTAB(t) || !ventries(V, t, ty, o)) return -1;
  hash = VHASHED(t);
  whole = (F->sc->kill[head - F->sc->h] == ~(uint64_t)0 ||
           vfailed(V, &F->code[call]) || vfailed(V, &F->code[V->pc]) ||
           (V->ex[t] && !hash && !isdummy((const Table *)V->ex[t])));
  if (first) {
    if (vkfn(V, RD(a)) != vkbits(V, TY_CFN, ADDR(luaJ_next)) ||
        !visnil(V, RD(a + 2)) || !visnil(V, RD(a + 3)) || n > 2) {
      R->why = "v:iterator"; return -1;
    }
    ra[a] = vkfn(V, RD(a));
    vccall(V, a + 6);
    if (!whole) { seen->world = V->st.v[VK_KEYS]; seen->nodes = hash ? VNODES(t) : 0; }
  }
  else if (whole) {
    if (vkfn(V, RD(a)) != vkbits(V, TY_CFN, ADDR(luaJ_next))) { R->why = "v:iterator"; return -1; }
  }
  else if (hash && seen->world != V->st.v[VK_KEYS])  /* are its nodes where they were? */
    WORLD(VO_IS, TY_INT, VNODES(t), seen->nodes, 0);
  q = whole ? vways(V, RDW(a + 3)) : first ? vkint(V, 0) : RD(a + (hash ? 2 : 3));
  if (!first && !whole && VI(q)->ty != (hash ? TY_POS : TY_INT)) { R->why = "v:pairs"; return -1; }
  V->refused = 0;
  if (whole) {  /* from its key; for tables with both parts, or if slots have all values */
    VR sn = vsnapnow(V);
    k = V->tmp ? V->tmp : 1;
    if (R->why) return -1;
    if (k + 1 >= VMAXSPARE) { R->why = "v:types"; return -1; }
    V->tmp = k + 2;
    q = append(V, VO_NEXTK, TY_INT, t, q, 0, k, V->st.block);
    VI(q)->d = sn;
  }
  else q = vemit(V, VO_NEXT, hash ? TY_POS : TY_INT, t, q, 0, 0, hash && !first ? VK_KEYS : VK_TAGS);
  vbranch(V, VC_EQ, q, vkint(V, 0), &yes, &no);
  st = V->st;
  V->st.block = (VR)yes;
  if (first || !whole) ra[a + 2] = vkbits(V, TY_NIL, 0);  /* (else maybe to be closed) */
  ra[a + 3] = ra[a + 4] = vkbits(V, TY_NIL, 0);
  vgoto(V, call + 2, first);
  V->st = st;
  V->st.block = (VR)no;
  V->bl[no].snap = V->st.snap;
  V->floor = luaJ_mutated("t2.val.nextfloor") ? 0 : no;  /* (there is an entry only here) */
  if (whole) {
    if (first) ra[a + 2] = vkbits(V, TY_NIL, 0);
    ra[a + 3] = vspare(V, k, &o[0]);
    if (n > 1) v = vspare(V, k + 1, &o[1]);
  }
  else if (hash) {
    if (n > 1 && ty[1] == TY_WAYS) v = ventry(V, q, 0, &o[1]);
    else if (n > 1) {
      vnodetag(V, ty[1], q);
      v = append(V, VO_LOAD, ty[1], q, 0, 0, ty[1] == TY_BOOL ? (int)offsetof(TValue, tt_) : 0,
                 V->st.block);  /* (stores to fields do not know it) */
      if (iscollectable(&o[1]) || ttislcf(&o[1])) V->ex[v] = val_(&o[1]).p;
    }
    if (ty[0] != TY_WAYS) WORLD(VO_TAG, ty[0], q, 0, (int)offsetof(Node, u.key_tt));
    ra[a + 3] = ty[0] == TY_WAYS ? ventry(V, q, 1, &o[0]) : vtyped(V, ty[0], q, 0, (int)offsetof(Node, u.key_val),
                       (int)offsetof(Node, u.key_tt), VK_WORLD, &o[0]);
    ra[a + 2] = q;
  }
  else {
    if (n > 1 && ty[1] == TY_WAYS) {
      v = vany(V, t, q, 0, 0, TY_WAYS);
      V->ity[v] = (unsigned char)vtypeof(&o[1]);
    }
    else if (n > 1) {
      VR arr = ARRAYOF(t);
      vemit(V, VO_TAG, ty[1], arr, q, 0, -1 + (int)sizeof(unsigned), VK_TAG(ty[1]));
      v = vtyped(V, ty[1], arr, q, 0, -1 + (int)sizeof(unsigned), VK_ITEM(ty[1]), &o[1]);
    }
    ra[a + 2] = vkbits(V, TY_NIL, 0);
    ra[a + 3] = q;
  }
  ra[a + 4] = v; V->floor = 0;
  if (R->why) return -1;
  if (first) { V->st.snap = 0; return head; }  /* (what is before the loop leaves there) */
  return vback(V, head, call + 1);
}

/* the same for a loop over 'ipairs' whose items may have any type ('veach') */
static int vlistturn (VC *V, int pc, int a, int first) {
  const VFrame *F = VF;
  VR *ra = &V->st.s[F->off];
  int call = first ? pc + 1 + GETARG_Bx(F->code[pc]) : pc, yes, no;
  int head = call + 2 - GETARG_Bx(F->code[call + 1]);
  VR t = RD(a + 1), q = RD(a + (first ? 2 : 3)), v;
  VState st;
  TValue o;
  V->refused = 1;
  if (!ISTAB(t)) return -1;
  if (VI(q)->ty != TY_INT || (first && !visnil(V, RD(a + 3)))) {
    V->R->why = "v:iterator"; return -1;
  }
  V->refused = 0;
  q = viarith(V, VO_ADD, q, vkint(V, 1));
  setnilvalue(&o);
  vseen(V, t, 1, &o);
  v = ISK(q) ? vany(V, t, 0, 0, (int)KINT(q), TY_WAYS) : vany(V, t, q, 0, 0, TY_WAYS);
  if (V->R->why) return -1;
  V->ity[v] = (unsigned char)vtypeof(&o);
  vbranch(V, VC_EQ, PURE(VO_TMPI, TY_INT, v, 0, 0), vkint(V, LUA_VNIL), &yes, &no);
  st = V->st;
  V->st.block = (VR)yes;
  ra[a + 2] = ra[a + 3] = ra[a + 4] = vkbits(V, TY_NIL, 0);
  vgoto(V, call + 2, first);
  V->st = st;
  V->st.block = (VR)no;
  V->bl[no].snap = V->st.snap;
  ra[a + 2] = vkbits(V, TY_NIL, 0); ra[a + 3] = q;
  ra[a + 4] = GETARG_C(F->code[call]) > 1 ? v : VDEAD;
  if (first) { V->st.snap = 0; return head; }
  return vback(V, head, call + 1);
}

/* the call of 'pairs' before a loop; 0: it is another function */
static int vpairs (VC *V, int a, int b) {
  VR *ra = &V->st.s[VF->off];
  VR f = RD(a), t;
  const Table *h;
  TValue o;
  if (V->R->why || VI(f)->ty != TY_CFN || (ISK(f) ? (uint64_t)KINT(f) : ADDR(V->ex[f])) != ADDR(luaJ_pairs)) return 0;
  vkfn(V, f);
  t = RD(a + 1);
  if (V->R->why || !ISTAB(t)) return -1;
  h = (const Table *)V->ex[t];
  if (b != 2 || (h != NULL && h->metatable != NULL && !tagisempty(luaH_getshortstr(
                     h->metatable, luaJ_name(V->R->L, NM_PAIRS), &o)))) {
    V->R->why = "v:pairs"; return -1;
  }
  vccall(V, a + 6);
  WORLD(VO_NOPAIRS, 0, t, 0, 0);
  ra[a] = vkbits(V, TY_CFN, ADDR(luaJ_next));
  ra[a + 2] = ra[a + 3] = vkbits(V, TY_NIL, 0);
  return V->R->why == NULL ? 1 : -1;
}

/* the region begins in a loop over 'next' */
static int vinpairs (VC *V, int a) {
  VR *ra = V->st.s, t = RD(a + 1);
  TValue o[2];
  int ty[2];
  if (V->R->why || !ISTAB(t) || !ventries(V, t, ty, o)) return 0;
  if (!visnil(V, RD(a + 2))) return fail(V->R, "v:iterator");  /* (to be closed) */
  ra[a] = vkfn(V, RD(a));
  vccall(V, a + 6);
  if (VHASHED(t)) ra[a + 2] = WORLD(VO_NODE, TY_POS, t, 0, a + 3);
  else if (VI(RD(a + 3))->ty == TY_INT)  /* (the key 0 is not before the first one) */
    PURE(VO_IS, TY_INT, RD(a + 3), vkint(V, 0), 1);
  VF->seen[0].world = V->st.v[VK_KEYS]; VF->seen[0].nodes = VNODES(t);
  return V->R->why == NULL;
}

/* what was done from the call in frame 'f' on that led to 'pc', or from there, is
   dropped */
static void vnoalt (VC *V, int pc, int f) {
  int g = V->f;
  for (;; g = V->fr[g].parent) {
    V->fr[g].seen[pc - V->fr[g].sc->h].alt = 0;
    if (g <= f) return;
    pc = V->fr[g].callpc;
  }
}

/* the loop V->redo begins again; its pc, or -1 */
static int vagain (VC *V) {
  int l = V->redo, k;
  const VLoop *L = &V->lp[l];
  VFrame *F = &V->fr[L->f];
  int head = L->head, a = L->a < 0 ? -1 : L->a - F->off, run = L->run;
  V->redo = 0; V->R->why = NULL;
  vnoalt(V, V->pc, L->f);
  for (k = head + 1; k <= L->end; k++) F->seen[k - F->sc->h].peel = 0;
  V->f = L->f;
  vcut(V, l);
  V->pc = head;
  if (vopen(V, head, a, run)) return head;
  V->refused = 0;  /* (that is of no instruction) */
  return -1;
}

/* can this be a VO_T1 in an inlined function?  It goes on in one place, and leaves
   nothing behind that a return of the function has to end */
static int vsimple (Instruction i) {
  OpCode op = GET_OPCODE(i);
  switch (op) {
    case OP_CALL: return GETARG_B(i) != 0 && GETARG_C(i) != 0;
    case OP_VARARG: return GETARG_C(i) != 0;
    case OP_SETLIST: return GETARG_vB(i) != 0;
    case OP_JMP: case OP_CLOSE: case OP_TBC: case OP_CLOSURE: case OP_VARARGPREP: return 0;
    default: return !VISCMP(op) && !VISLAST(op) && !(op >= OP_MMBIN && op <= OP_MMBINK) &&
                    !(op >= OP_FORLOOP && op <= OP_TFORLOOP);
  }
}

/* The instruction at 'pc' was refused: it is a VO_T1; or else the call to its
   function, as when it is in a loop of that, or in a metamethod: what is called may
   yield, and that makes such a frame CIST_FRESH.  Where to go on, or -1 */
static int vrefused (VC *V, int pc, int *isnew) {
  int l, g, q, p = -1, a, f = V->f;
  int real = f == 0 && VF->seen[pc - VF->sc->h].alt == VREAL;  /* (its short way is in) */
  const VLoop *L;
  if (!V->allt1 || (f == 0 && !V->refused) || (V->R->why &&
      strstr("v:blocks v:values v:exits v:eras v:ways v:dead v:loops", V->R->why))) return -1;
  if (luaJ_statson(V->R->L))
    fprintf(stderr, "[jit] tier2: as in tier 1: op %d, line %d: %s\n",
            (int)GET_OPCODE(VF->code[pc]), luaG_getfuncline(VF->sc->p, pc),
            V->R->why ? V->R->why : "-");
  for (; V->f > 0; pc = VF->callpc, V->f = VF->parent) {
    int ok = vsimple(VF->code[pc]);
    for (l = V->cur; l; l = V->lp[l].outer) if (V->lp[l].f > 0 && V->lp[l].f <= V->f) ok = 0;
    for (g = V->f; g > 0; g = V->fr[g].parent) if (V->fr[g].mm || V->fr[g].way) ok = 0;
    if (ok) break;
  }
  if (V->f == 0 && GET_OPCODE(VF->code[pc]) >= OP_MMBIN &&
      GET_OPCODE(VF->code[pc]) <= OP_MMBINK) pc--;  /* (the operator) */
  for (g = V->f, q = pc; g > 0; g = V->fr[g].parent) q = V->fr[g].callpc;
  V->R->why = NULL; V->redo = V->refused = V->bad = 0; V->pc = pc; V->R->pc = q;
  vsett1(V, q, V->f == 0 && !real);
  for (l = V->cur; l; l = V->lp[l].outer)
    if (V->lp[l].f == 0 && !V->lp[l].mem) p = l;
  vnoalt(V, pc, p < 0 ? V->f : 0);
  if (p < 0) {
    vcut(V, V->f == 0 ? 0 : VMAXLOOP + VF->depth);
    if (V->f == 0 && !real) return pc;
    return vt1(V, pc) ? pc + 1 : -1;
  }
  L = &V->lp[p]; a = L->a; pc = L->head;  /* loops around it: once more */
  V->f = 0;
  for (f = pc; f <= L->end; f++) VF->seen[f - VF->sc->h].peel = 0;
  vcut(V, p);
  V->pc = pc; *isnew = 1;
  if (L->run) vrunvars(V, L->end - 1, a, RD(a + 3), &V->fr[0].seen[pc - V->fr[0].sc->h]);
  return vopen(V, pc, a, 0) ? pc : -1;
}

/* does the instruction at 'pc' raise an error, as an operand is known to be nil? */
static int vraises (VC *V, int pc) {
  Instruction i = VF->code[pc];
  OpCode op = GET_OPCODE(i);
  int n = op >= OP_ADD && op <= OP_SHR ? 2 : op == OP_LT || op == OP_LE ? 3 :
          (op >= OP_LTI && op <= OP_GEI) ? 4 : op == OP_GETTABLE || op == OP_GETI ||
          op == OP_GETFIELD || op == OP_SELF || (op >= OP_ADDI && op <= OP_SHRI) ||
          op == OP_UNM || op == OP_LEN;
  int k, regs[3];  /* (n: B; B and C; A and B; A) */
  if (n == 0) return 0;  /* (others may have no B) */
  regs[0] = n < 3 ? GETARG_B(i) : GETARG_A(i);
  regs[1] = n == 2 ? GETARG_C(i) : GETARG_B(i);
  for (k = 0; k < (n == 4 ? 1 : n == 3 ? 2 : n); k++) {
    VR r = RDW(regs[k]);
    if (VI(r)->ty == TY_NIL && !(VI(r)->op == VO_SLOT && VI(r)->ver == 0 &&
                                 V->bl[VI(r)->block].era != 0)) {  /* (no guess) */
      VDECIDED(r);
      return 1;
    }
  }
  return 0;
}

/* the instruction at 'pc', where a way leads; where to go on, or -1.  '*isnew':
   the loop there was opened */
static int vinstr (VC *V, int pc, int *isnew) {
  TR *R = V->R;
  VFrame *F = VF;
  const int H = F->sc->h, h = F->sc->lend[pc - H];
  Instruction i = F->code[pc];
  OpCode op = GET_OPCODE(i);
  int p, a = GETARG_A(i);
  VR t;
  if (h && !*isnew && GET_OPCODE(F->code[h]) != OP_FORLOOP && F->seen[pc - H].peel != 1) {
    int b = V->st.block;
    if ((V->bl[b].snap || b == 0) && (V->nb > 1 || pc != H || V->f > 0)) {
      if ((V->st.block = (VR)newblock(V, b)) == 0) return -1;  /* (what is put before
                                                            it has its exit) */
      vfall(V, b, V->st.block);
    }
    if (!vopen(V, pc, -1, 0)) return -1;
  }
  *isnew = V->refused = V->floor = 0;
  /* (for when it is refused later) */
  vremember(V, &V->lp[V->f == 0 ? 0 : VMAXLOOP + F->depth]);
  if (op != OP_JMP) vsnapnow(V);  /* (early: before there are values between instructions) */
  if ((p = vraises(V, pc) ? 2 : vnever(V, pc)) != 0) {
    vexit(V, pc, p == 2 ? EX_T1 : EX_GUARD); V->dead = 1;
    return pc + 1;
  }
  if (V->f == 0) {
    p = V->t1[pc - H];
    if ((p == 2 && !visfn(V, a)) || (p & 1) ||
        (vtakes(i) && V->st.open == VOPENMEM && op < OP_TAILCALL)) {
      if (!vt1(V, pc)) return -1;
      if (op == OP_TFORLOOP) goto turn;
      if (op != OP_FORPREP && op != OP_TFORPREP) return pc + 1;
      *isnew = 1;
      return vopen(V, pc + 1, op == OP_FORPREP ? a : -1, 0) ? pc + 1 : -1;
    }
  }
  if (V->allt1) {
    const TRFb *f = vfact(V, F->code + pc);
    if (f != NULL && vnolearn(f) && !(V->f == 0 && VISEND(op) && V->lp[V->cur].mem)) {
      R->why = "v:failed";
      if (op != OP_FORLOOP) goto refuse;
      return -1;
    }
  }
  switch (op) {
    case OP_JMP: {
      int to = pc + 1 + GETARG_sJ(i);
      if (to <= pc && F->sc->lend[to - H] != pc) to = F->sc->lend[to - H];
      if (to > pc) { vgoto(V, to, 0); V->dead = 1; return pc + 1; }
      pc = vback(V, to, pc);
      *isnew = (pc == to);
      return pc;
    }
    case OP_LT: case OP_LE: case OP_EQ: case OP_EQK: case OP_EQI: case OP_LTI:
    case OP_LEI: case OP_GTI: case OP_GEI: case OP_TEST: case OP_TESTSET:
      p = V->f;
      if (!vcompare(V, pc)) goto refuse;
      return V->f == p ? pc + 1 : 0;
    case OP_FORPREP:
      if (!vforprep(V, pc)) {
        V->refused = R->why && (!strcmp(R->why, "v:for") || !strcmp(R->why, "v:step"));
        return -1;
      }
      if (V->dead) return pc + 1;
      *isnew = 1;
      return vopen(V, pc + 1, a, 0) ? pc + 1 : -1;
    case OP_TFORPREP: {  /* a Lua function is the iterator: on with the call at the
                            loop's end */
      VR c, *ra = &V->st.s[F->off + a];
      if (VI(RD(a))->ty == TY_CFN) {
        pc = RD(a) == vkbits(V, TY_CFN, ADDR(luaJ_ipairsaux)) ? vlistturn(V, pc, a, 1) : vnextturn(V, pc, a, 1);
        if (pc < 0 && V->refused) goto refuse;
        return pc;
      }
      if ((V->f == 0 && !visfn(V, a)) || VI(RD(a))->ty != TY_FN ||
          vtruth(V, c = RD(a + 3)) != 0) { R->why = "v:iterator"; goto refuse; }
      ra[3] = RD(a + 2); ra[2] = c;
      pc += 1 + GETARG_Bx(i);
      F->seen[pc + 2 - GETARG_Bx(F->code[pc + 1]) - H].peel = 3;
      return pc;
    }
    case OP_TFORLOOP: {  /* (only ways where there is a value come here) */
      int head;
      if (visnil(V, RD(a + 3))) { R->why = "v:iterator"; goto refuse; }
     turn:
      head = pc + 1 - GETARG_Bx(i);
      pc = vback(V, head, pc);
      *isnew = (pc == head);
      return pc;
    }
    case OP_FORLOOP: case OP_TFORCALL:
      if (op == OP_TFORCALL && VI(RD(a))->ty == TY_FN)
        { if (vcall(V, pc)) return 0; goto refuse; }
      if (op == OP_TFORCALL) {
        const VSeen *seen = &F->seen[pc + 2 - GETARG_Bx(F->code[pc + 1]) - H];
        if (visnext(V, RD(a), NULL)) p = vnextturn(V, pc, a, 0);
        else if (seen->each) p = vlistturn(V, pc, a, 0);
        else if (!V->lp[V->cur].run && seen->peel != 1)
          { R->why = "v:iterator"; goto refuse; }  /* (another one before) */
        else p = vturn(V, pc);
      }
      else p = vturn(V, pc);
      *isnew = (p < pc);  /* (again from its start) */
      pc = p;
      if (pc > F->sc->e && !V->dead) { vexit(V, pc, EX_T1); V->dead = 1; }
      return pc;
    case OP_RETURN: case OP_RETURN0: case OP_RETURN1:
      return (V->f == 0 ? vlast(V, pc) : vreturn(V, pc)) ? pc + 1 : -1;
    case OP_CALL: case OP_TAILCALL:
      if (GET_OPCODE(F->code[pc + 1]) == OP_TFORPREP && VI(RD(a))->ty == TY_CFN) {
        if ((p = vpairs(V, a, GETARG_B(i))) > 0) return pc + 1;
        if (p < 0) { V->refused = 1; return -1; }
        if (F->sc->kill[pc + 2 - H] == ~(uint64_t)0) goto calls;
        *isnew = 1;
        if (vipairs(V, pc)) return F->seen[pc + 2 - H].each ? (*isnew = 0, pc + 1) : pc + 2;
        goto refuse;
      }
     calls:
      p = V->f;
      if (V->st.open != VOPENMEM && vcall(V, pc))
        return V->f == p ? pc + 1 : VF->va > 0;  /* (done: OP_VARARGPREP) */
      if (V->f > 0 || op == OP_CALL) goto refuse;
      vcut(V, 0); R->why = NULL;
      return vlast(V, pc) ? pc + 1 : -1;
    case OP_MMBIN: case OP_MMBINI: case OP_MMBINK: case OP_EXTRAARG: return pc + 1;
    case OP_UNM:
      t = RD(GETARG_B(i));
      if (VI(t)->ty == TY_TAB || VISOBJ(t))
        { if (vevcall(V, pc, vevent(V, t, TM_UNM), t, t, 0, a)) return 0; goto refuse; }
      goto lower;
    case OP_GETFIELD: case OP_SELF: case OP_SETFIELD: {
      const TString *key = tsvalue(&F->sc->p->k[op == OP_SETFIELD ? GETARG_B(i)
                                                                  : GETARG_C(i)]);
      VR fn, k, v = 0;
      t = RD(op == OP_SETFIELD ? a : GETARG_B(i));
      if (op == OP_SETFIELD)
        v = vrkc(V, i);
      if (R->why) goto refuse;
      if ((fn = vindexer(V, t, key, v)) == 0) goto lower;
      if (op == OP_SELF) V->st.s[F->off + a + 1] = t;
      V->ex[k = vkbits(V, TY_STR, ADDR(key))] = (void *)(uintptr_t)key;
      if (vevcall(V, pc, fn, t, k, v, a)) return 0;
      goto refuse;
    }
    default:
      i = pc < F->sc->e ? F->code[pc + 1] : 0;
      if (GET_OPCODE(i) >= OP_MMBIN && GET_OPCODE(i) <= OP_MMBINK &&
          (!ISNUM(RD(GETARG_A(i))) ||
           (GET_OPCODE(i) == OP_MMBIN && !ISNUM(RD(GETARG_B(i))))))
        { if (vopcall(V, pc + 1)) return 0; goto refuse; }
     lower:
      if (vlower(V, pc)) return pc + 1;
     refuse:
      V->refused = 1;
      return -1;
  }
}

static int vbuild (VC *V) {
  TR *R = V->R;
  const VScan *S = V->fr[0].sc;
  int pc = S->h, s, f, isnew = 0;
  VR r, next, prev, at;
  V->n = 2; V->nsn = 1; V->nb = 0;  /* (1: given after a failure) */
  memset(&V->er[0], 0, sizeof(VEra)); V->er[0].snap = V->er[0].from = 1;
  memset(V->ir, 0, 2 * sizeof(VIns)); V->ex[0] = V->ex[1] = NULL;
  for (s = V->top; s < VFLD; s++) V->st.s[s] = VDEAD;
  V->nn = VFLD;
  (void)newblock(V, 0);
  (void)vsnap(V, pc, &V->st);  /* (number 1: at the entry) */
  V->st.snap = V->bl[0].snap = 1;
  if (S->lend[0] == S->e && GET_OPCODE(S->p->code[S->e]) == OP_FORLOOP) {
    if (!vopen(V, pc, GETARG_A(S->p->code[S->e]), 0)) return 0;
    isnew = 1;
  }
  else if (S->lend[0] == S->e && GET_OPCODE(S->p->code[S->e]) == OP_TFORLOOP &&
           !ttisLclosure(frameval(R, GETARG_A(S->p->code[S->e])))) {
    int a = GETARG_A(S->p->code[S->e]);
    int isnext = ttislcf(frameval(R, a)) && fvalue(frameval(R, a)) == luaJ_next;
    const TRFb *o = vfact(V, S->p->code + S->e - 1);
    vremember(V, &V->lp[0]);
    isnew = 1;
    V->pc = S->e - 1;  /* (what fails here is about that) */
    if (S->kill[0] == ~(uint64_t)0 || (o != NULL && vnolearn(o)) ||
        !(isnext ? vinpairs(V, a) : vinrun(V, a, GETARG_C(S->p->code[S->e - 1])))) {
      if (!V->allt1) return fail(R, R->why);
      R->why = NULL;
      vcut(V, 0); vsett1(V, S->e, 1);
      if (!vopen(V, pc, -1, 0)) return 0;
    }
    else isnew = !isnext && !V->fr[0].seen[0].each;
  }
  for (;;) {
    VFrame *F = VF;
    if (pc > F->sc->e) {
      if (!V->dead) return fail(R, "v:end");
      if (V->f == 0) break;
      pc = F->backpc; V->f = F->back;  /* (all its returns were seen) */
      pc += (VF->seen[pc - VF->sc->h].alt == 0);  /* (else on with the next function) */
      continue;
    }
    V->pc = pc;
    if (V->f == 0) R->pc = pc;
    while (V->cur && vleaves(V, V->cur, pc)) V->cur = V->lp[V->cur].outer;  /* (no
                                                               way reached its end) */
    if (!varrive(V, pc)) return 0;
    if (V->dead) {
      Instruction i = F->code[pc];
      OpCode op = GET_OPCODE(i);
      if (op == OP_FORLOOP || op == OP_TFORLOOP)
        F->seen[pc + 1 - GETARG_Bx(i) - F->sc->h].peel = 0;
      else if (op == OP_JMP && GETARG_sJ(i) < 0 &&
               F->sc->lend[pc + 1 + GETARG_sJ(i) - F->sc->h] == pc)
        F->seen[pc + 1 + GETARG_sJ(i) - F->sc->h].peel = 0;
      pc++;
      continue;
    }
    f = V->f;
    if (F->way && !F->way[pc]) { vnoway(V); pc++; continue; }  /* (more than that) */
    s = vinstr(V, pc, &isnew);
    if (V->redo) {
      s = vagain(V); isnew = 1; f = V->f;
      if (s < 0 && f > 0) { pc = VF->callpc; f = VF->parent; V->refused = 1; }
    }
    if (s < 0 || R->why) { V->f = f; s = vrefused(V, pc, &isnew); }
    if ((pc = s) < 0) return 0;
  }
  /* slots are read, and their types checked, before the first effect of an era */
  for (s = 0; s <= V->ne; s++) {
    VBlock *B = &V->bl[V->er[s].block];
    int effects = 0;
    for (prev = at = 0, r = B->first; r; r = next) {
      next = VI(r)->next;
      if (VISEFF(VI(r)->op) || (VI(r)->op >= VO_PUT && VI(r)->op <= VO_T1)) effects = 1;
      else if (effects && VI(r)->op >= VO_SLOT && VI(r)->op <= VO_SLOTI) {
        VI(prev)->next = next;
        if (next == 0) B->last = prev;
        if (at) { VI(r)->next = VI(at)->next; VI(at)->next = r; }
        else { VI(r)->next = B->first; B->first = r; }
        at = r;
        continue;
      }
      prev = r;
    }
  }
  return 1;
}

/* }====================================================== */


/*
** {======================================================
** What is needed, and registers
** =======================================================
*/

/* no register or memory holds it */
#define VNOWHERE(r)	(ISK(r) || (VI(r)->ty == TY_NIL && VI(r)->op <= VO_PHI))

/* x + k in an exit is made there (t2_sts) */
#define VSUM(i)  \
	((i)->op == VO_ADD && (i)->ty == TY_INT && ISK((i)->b) &&  \
	 KINT((i)->b) >= -127 && KINT((i)->b) <= 128)

/* the index of a loop that only exits need: they make it from its last value and the
   count ('vindices') */
#define VREST(i)	((i)->op == VO_PHI && (i)->c)

/* the operands of 'i' that its code reads (of a phi: one for each way) */
static int vops (const VIns *i, VR *o) {
  o[0] = i->a;
  switch (i->op) {
    case VO_STORE: o[1] = i->c; o[2] = i->ver ? 0 : i->d; return 3;
    case VO_STAG: o[1] = i->b; o[2] = i->c; return 3;
    case VO_PUTNUM: o[1] = i->b; o[2] = i->c; o[3] = i->d; return 4;
    case VO_FAST: case VO_ARG: o[1] = i->b; o[2] = i->c; return 3;
    case VO_T1: return 0;
    case VO_VERIFY: o[1] = i->b; o[2] = i->c; o[3] = i->d; return 4;
    case VO_LOAD: o[1] = i->ty == TY_BOOL ? i->b : i->ver ? 0 : i->c; return 2;
    case VO_ALL: case VO_GET: case VO_SET: o[1] = i->b; o[2] = i->c; return 3;
    default: o[1] = i->b; return 2;
  }
}

/* 'v' is needed, and so is what it needs.  (At most as deep as the table) */
static void vmark (VC *V, VR *stack, VR v, int need) {
  int n = 0;
  stack[n++] = v;
  V->need[v] |= (unsigned char)(need << 4);  /* (to be done) */
  while (n > 0) {
    const VIns *i;
    VR o[4];
    int k, no = 0, nd;
    v = stack[--n];
    nd = V->need[v] >> 4; V->need[v] &= 15;
    if (nd >= 2) nd = 2;
    if (VI(v)->op == VO_SLOT) V->need[v] = 2;  /* (its type is checked) */
    if (V->need[v] >= nd || VNOWHERE(v)) continue;
    V->need[v] = (unsigned char)nd;
    i = VI(v);
    if (nd == 1 && VSUM(i)) { o[no++] = i->a; }
    else if (nd == 1 && VREST(i)) { /* (see 'vneeds') */ }
    else {
      nd = V->need[v] = 2;
      no = vops(i, o);
    }
    for (k = 0; k < no; k++)
      if (o[k] && V->need[o[k]] < nd) {
        if (V->need[o[k]] >> 4 == 0) stack[n++] = o[k];
        V->need[o[k]] |= (unsigned char)(nd << 4);
      }
  }
}

/* the ways of an exact phi are exact, too, and so is an item whose tag is needed */
static void vexacts (VC *V) {
  int more;
  VR r;
  if (luaJ_mutated("t2.val.exact")) return;
  for (r = V->chain[VO_ITEMT]; r; r = VI(r)->prev)
    if (V->need[r] && !VI(VI(r)->d)->exact) VI(VI(r)->d)->exact = 1;
  do {
    more = 0;
    for (r = V->chain[VO_PHI]; r; r = VI(r)->prev) {
      VIns *i = VI(r);
      if (!i->exact || i->ty != TY_FLT) continue;
      if (!VI(i->a)->exact) more = VI(i->a)->exact = 1;
      if (!VI(i->b)->exact) more = VI(i->b)->exact = 1;
    }
  } while (more);
}

/* a use of 'v' at position 'p' in block 'b' */
static void vuse (VC *V, VR v, int b, int p, unsigned w) {
  int l;
  if (v == 0 || VNOWHERE(v)) return;
  if (V->need[v] == 1 && VSUM(VI(v))) v = VI(v)->a;
  if (V->need[v] == 1 && VREST(VI(v))) { vuse(V, VI(v)->c, b, p, w); v = VI(v)->d; }
  if (ISK(v)) return;
  for (l = V->bl[b].loop; l && VI(v)->block < V->lp[l].first; l = V->lp[l].outer)
    if (V->lp[l].last) p = V->bpos[V->lp[l].last];
  if (p > V->end[v]) V->end[v] = p;
  if (l && VI(v)->block == V->lp[l].first && p > V->turn[v]) V->turn[v] = p;
  V->w[v] += w;
}

static void vsnapuse (VC *V, int sn, int b, int p) {
  const VSnap *s = &V->sn[sn];
  int j;
  for (j = 0; j < s->n; j++) vuse(V, V->se[s->at + j].v, b, p, 0);
}

#define VWEIGHT(b)	(1u << (3 * (V->bl[b].deep > 8 ? 8 : V->bl[b].deep)))

/* A loop with step 1 counts down to 0: its index is its last value minus the count.  So
   the value at a + 8 * -(index + inv) of an array is at
   (a - 8 * (last + inv)) + 8 * count, and often nothing but exits needs the index */
static int vlasts (VC *V) {
  int l, j, n = 0;
  VR r;
  for (l = 1; l <= V->nl; l++) {
    const VLoop *L = &V->lp[l];
    const VIns *c;
    if (L->iv == 0 || L->mem || !L->last ||
        (L->step != 1 && !luaJ_mutated("t2.val.laststep"))) continue;
    V->cur = L->outer; V->st.block = L->pre; V->floor = 0;
    c = VI(L->count);
    r = c->op == VO_SUB && c->b == L->init ? c->a : viarith(V, VO_ADD, L->count, L->init);
    VI(L->iv)->c = r; VI(L->iv)->d = L->cnt;
    VI(V->bl[L->last].last)->b = 0;  /* (until it is known to be needed) */
  }
  for (j = VO_LOAD; j <= VO_STORE; j++)
    for (r = V->chain[j]; r; r = VI(r)->prev) {
      VIns *i = VI(r);
      VR x = j == VO_LOAD ? i->c : i->d, iv, inv = 0;
      i->ver = 0;
      if (x == 0 || VI(x)->op != VO_NEG) continue;
      iv = VI(x)->a;
      if (VI(iv)->op == VO_ADD && !ISK(VI(iv)->b)) {
        inv = VI(iv)->b; iv = VI(iv)->a;
        if (!VREST(VI(iv))) { x = iv; iv = inv; inv = x; }
      }
      if (!VREST(VI(iv))) continue;
      l = V->bl[VI(iv)->block].loop;
      if (!vdom(V, VI(i->a)->block, V->lp[l].pre) || !vdom(V, VI(inv)->block, V->lp[l].pre))
        continue;
      i->ver = iv; i->b = inv; n++;
    }
  return n;
}

/* load or store 'r', of which 'vlasts' says that it may, takes the count for its index */
static void vbycount (VC *V, VR r) {
  VIns *i = VI(r);
  int l = V->bl[VI(i->ver)->block].loop;
  lua_Integer k;
  VR a = i->a, x = VI(i->ver)->c;
  V->cur = V->lp[l].outer; V->st.block = V->lp[l].pre;
  if (i->b) x = viarith(V, VO_ADD, x, i->b);
  x = vbase(V, x, &k);
  if (k > (1 << 27) || k < -(1 << 27)) { x = vaddk(V, x, k); k = 0; }
  if (x) {
    x = PURE(VO_NEG, TY_INT, x, 0, 0);
    a = PURE(VO_ADD, TY_INT, a, PURE(VO_SHL, TY_INT, x, 0, 3), 0);
  }
  i = VI(r); i->a = a; i->k -= (int)k * 8;
  *(i->op == VO_LOAD ? &i->c : &i->d) = VI(i->ver)->d;
}

/* needs, positions, lives and weights */
static int vneeds (VC *V) {
  TR *R = V->R;
  size_t n;
  int b, l, j, p = 0, more;
  VR r, *stack;
  j = vlasts(V);
  n = (size_t)(V->n + 8 * j);  /* (for 'vbycount') */
  stack = (VR *)tmemraw(R, n * sizeof(VR));
  V->need = (unsigned char *)tmem(R, n);
  V->pos = (int *)tmem(R, n * sizeof(int));
  V->end = (int *)tmem(R, n * sizeof(int));
  V->turn = (int *)tmem(R, n * sizeof(int));
  V->w = (unsigned *)tmem(R, n * sizeof(int));
  V->hint = (VR *)tmem(R, n * sizeof(VR));
  V->loc = (short *)tmemraw(R, n * sizeof(short));
  V->bpos = (int *)tmem(R, (size_t)V->nb * sizeof(int));
  if (!stack || !V->need || !V->pos || !V->end || !V->turn || !V->w || !V->hint || !V->loc ||
      !V->bpos) return 0;
#define MARKSNAP(x)  \
	for (j = 0; j < V->sn[x].n; j++) vmark(V, stack, V->se[V->sn[x].at + j].v, 1)
  for (r = 1; r < V->n; r++) {
    const VIns *i = VI(r);
    if (i->op == VO_ITEMN) continue;
    if (VHASX(i->op) && i->d) MARKSNAP(i->d);
    if ((i->op == VO_SLOT && i->ver == 1) || i->op == VO_SLOTN || i->op == VO_SLOTIS)
      V->need[r] = 2;  /* (its type decided something) */
    if (i->op == VO_RUN) continue;  /* (it looks at all items: only if used) */
    if (VISCHK(i->op) || VISEFF(i->op) || i->op >= VO_PUT)
      vmark(V, stack, r, 2);
  }
  for (b = 0; b < V->nb; b++) {
    VBlock *B = &V->bl[b];
    if (B->term == VT_EXIT || (B->succ[0] <= b && b > 0)) MARKSNAP(B->snap);
  }
  do {  /* items that have to be exact: checks, whose exits need more */
    vexacts(V);
    for (more = 0, r = V->chain[VO_ITEMN]; r; r = VI(r)->prev)
      if (VI(r)->exact == 1 && V->need[r]) {
        VI(r)->exact = 2; more = 1;
        MARKSNAP(VI(r)->d);
      }
  } while (more);
  for (l = V->nl; l > 0; l--) {  /* (the last value may be the index of an outer loop) */
    VLoop *L = &V->lp[l];
    const VIns *i = VI(L->iv);
    L->left = V->need[L->iv] == 2;  /* it needs its index */
    if (VREST(i) && V->need[L->iv] == 1) {
      vmark(V, stack, i->c, 2); vmark(V, stack, i->d, 2);
    }
  }
  for (b = VO_LOAD; b <= VO_STORE; b++)
    for (r = V->chain[b]; r; r = VI(r)->prev) {
      VIns *i = VI(r);
      if (i->ver == 0 || V->need[r] < 2) continue;
      if (!V->lp[V->bl[VI(i->ver)->block].loop].left) vbycount(V, r);
      i->ver = 0;
      vmark(V, stack, i->a, 2);
      vmark(V, stack, b == VO_LOAD ? i->c : i->d, 2);
    }
  for (l = 1; l <= V->nl; l++) {
    const VLoop *L = &V->lp[l];
    if (L->a >= 0 && L->iv && L->last && V->need[L->iv] == 2)
      VI(V->bl[L->last].last)->b = L->iv;
  }
  for (b = 0; b < V->nb; b++) {
    VBlock *B = &V->bl[b];
    for (B->deep = 0, l = B->loop; l; l = V->lp[l].outer) B->deep++;
    if (B->loop && !vdom(V, b, V->bl[V->lp[B->loop].first].pred[1]))
      B->deep--;  /* (not in each turn) */
    ++p;
    for (r = B->phi; r; r = VI(r)->next) V->pos[r] = V->end[r] = p;
    for (r = B->first; r; r = VI(r)->next) V->pos[r] = V->end[r] = ++p;
    V->bpos[b] = ++p;
  }
  for (b = 0; b < V->nb; b++) {
    VBlock *B = &V->bl[b];
    unsigned w = VWEIGHT(b);
    int e = V->bpos[b];
    for (r = B->phi; r; r = VI(r)->next) {
      const VIns *i = VI(r);
      if (!V->need[r] || (V->need[r] == 1 && VREST(i))) continue;
      vuse(V, i->a, B->pred[0], V->bpos[B->pred[0]], VWEIGHT(B->pred[0]));
      if (i->b) vuse(V, i->b, B->pred[1], V->bpos[B->pred[1]], VWEIGHT(B->pred[1]));
      if (i->a && V->hint[i->a] == 0) V->hint[i->a] = r;
      if (i->b) V->hint[i->b] = r;
    }
    for (r = B->first; r; r = VI(r)->next) {
      const VIns *i = VI(r);
      VR o[4];
      p = V->pos[r];
      if (V->need[r] < 2) continue;
      V->w[r] += w;
      if (i->op == VO_LOOP) p = e;
      for (j = vops(i, o); j-- > 0; ) vuse(V, o[j], b, p, w);
      if (VHASX(i->op) && i->d && (i->op != VO_ITEMN || i->exact))
        vsnapuse(V, i->d, b, p);
    }
    if (B->term == VT_EXIT || (B->succ[0] <= b && b > 0)) vsnapuse(V, B->snap, b, e);
  }
  return R->why == NULL;
}

/* may 'r' be in the register of 'h', whose value for the next turn it is?  'h' may
   live on for the ways out, which are all before 'r' */
static int vnext (VC *V, VR r, VR h) {
  const VIns *i = VI(h);
  const VBlock *B = &V->bl[i->block];
  return i->op == VO_PHI && B->pred[1] >= i->block && i->b == r && VI(r)->block == B->pred[1] &&
         V->bl[B->pred[1]].term == VT_FALL && V->turn[h] <= V->pos[r] &&
         V->end[r] <= V->bpos[B->pred[1]] && V->end[r] <= V->end[h];
}

#define VISFLT(r)	(VI(r)->ty == TY_FLT)
#define VHASREG(r)	(V->loc[r] >= 0)
#define VNOLOC	(-1000)
#define VSPILL	(-999)	/* in memory, still without a slot */

/* Slots for the values in memory, in the order of the code.  One that becomes another
   at the end of a block gets the same slot when that is free by then: nothing has to
   move.  Those that are written in a loop get their tag before it, see 'vbare' */
static int vspills (VC *V) {
  int end[256], ty[256];  /* of each slot: until where it is taken, and by what */
  int b, k, j, phase;
  VR r;
  for (b = 0; b <= V->ne; b++) V->er[b].bare = 0;
  for (b = 0; b < V->nb; b++)
    for (phase = 0; phase < 2; phase++)
      for (r = phase ? V->bl[b].first : V->bl[b].phi; r; r = VI(r)->next) {
        const VIns *i = VI(r);
        VR u = r, h[8];
        int n = 0;
        if (V->loc[r] != VSPILL) continue;
        if (i->op == VO_PHI) { h[n++] = i->a; h[n++] = i->b; }
        for (j = 0; j < 3 && (u = V->hint[u]) != 0; j++) { h[n++] = u; h[n++] = VI(u)->a; }
        for (j = 0, k = -1; j < n && k < 0; j++) {
          k = V->loc[h[j]] < 0 && V->loc[h[j]] > VSPILL ? -1 - V->loc[h[j]] - V->top : -1;
          if (k >= V->tmp && (ty[k] != VISFLT(r) ||
              (end[k] > V->pos[r] && !luaJ_mutated("t2.val.slotend")))) k = -1;
        }
        if (k < V->tmp) {
          k = V->nspill++;
          if (k >= 200) return fail(V->R, "v:registers");
          end[k] = 0; ty[k] = VISFLT(r);
        }
        V->loc[r] = (short)(-1 - V->top - k);
        if (k < 64 && V->bl[b].deep > V->bl[V->er[V->bl[b].era].block].deep)
          V->er[V->bl[b].era].bare |= (uint64_t)1 << k;
        if (V->end[r] > end[k]) end[k] = V->end[r];
      }
  return 1;
}

/* give registers in the order of the code.  When there are none, the value that is
   used least for its life is in memory: a slot's in its slot, if that never
   changes (a boolean is only in the tag there) */
static int vregs (VC *V) {
  static const signed char ints[] = {0, 1, 2, 3, 4, 6, 7};
  int act[2][8] = {{0}};  /* the value in a register ... */
  VR next[2][8] = {{0}};  /* ... and the one that shares it (vnext) */
  int b, k, j;
  VR r;
  V->nspill = V->tmp;
  V->R->usesci = V->few > 1;
  for (r = 0; r < V->n; r++)
    V->loc[r] = (short)(VI(r)->ty == TY_WAYS ? -1 - (V->top + VSPARED(VI(r))) : VNOLOC);
  for (b = 0; b < V->nb; b++) {
    int phase;
    for (phase = 0; phase < 2; phase++)
      for (r = phase ? V->bl[b].first : V->bl[b].phi; r; r = VI(r)->next) {
        const VIns *i = VI(r);
        int f = i->ty == TY_FLT, p = V->pos[r], c = -1, nr = maxregs(f ? 7 : 7 - V->few);
        int *a = act[f], h[3];
        if (V->need[r] < 2 || VNOWHERE(r) || i->op == VO_NOP || i->ty == TY_WAYS || VISPUT(i->op) ||
            (VISCHK(i->op) && !VHASVAL(i->op)) || i->op >= VO_PUT) continue;
        k = V->hint[r];
        if (i->op == VO_PHI && k && (i->a == k || i->b == k) && V->loc[k] == VSPILL) {
          V->loc[r] = VSPILL;  /* (one way changes nothing of what is in memory) */
          continue;
        }
#define ISFREE(c)	(a[c] == 0 || V->end[a[c]] <= p)
        for (h[0] = V->hint[r], j = 0; h[0] && !VHASREG(h[0]) && j < 8; j++)
          h[0] = V->hint[h[0]];  /* (one given later: what that one wants) */
        h[1] = i->a;
        h[2] = (i->op == VO_PHI || i->op == VO_LOAD) ? i->b : 0;
        for (j = 0; j < 3; j++)
          if (h[j] && VHASREG(h[j]) && VISFLT(h[j]) == f) {
            c = V->loc[h[j]];
            if (ISFREE(c)) break;
            if (a[c] == h[j] && vnext(V, r, (VR)h[j])) break;
            c = -1;
          }
        for (k = 0; k < nr && c < 0; k++) {
          int x = f ? k : ints[k];
          if (ISFREE(x)) c = x;
        }
        if (c < 0) {  /* the least useful one goes to memory */
          VR v = r;
          for (k = 0; k < nr; k++) {
            VR u = (VR)a[f ? k : ints[k]], n = next[f][V->loc[u]];
            if (V->end[n] <= p && V->w[u] * (uint64_t)(V->end[v] - V->pos[v] + 1) <
                V->w[v] * (uint64_t)(V->end[u] - V->pos[u] + 1)) v = u;
          }
          c = V->loc[v];
          V->loc[v] = (VI(v)->op == VO_SLOT && VI(v)->ty != TY_BOOL && VI(v)->k < 64 &&
                       !(V->written >> VI(v)->k & 1)) ?  /* (more: of an inlined one) */
                      (short)(-1 - VI(v)->k) :
                      VSPILL;
          if (!f && !V->few) { V->few = 1; return vregs(V); }
          if (v == r) continue;
        }
        V->loc[r] = (short)c;
        if (ISFREE(c) || !VHASREG(a[c])) a[c] = r; else next[f][c] = r;
        if (!f && c == 6) V->R->usesci = 1;
      }
  }
#define INMEM(r)	((r) && !VHASREG(r))
  for (r = 1; r < V->n && V->few == 1; r++) {  /* three in memory at once? */
    const VIns *i = VI(r);
    if (V->need[r] >= 2 && (i->op == VO_STORE ? i->ty != TY_FLT && INMEM(i->a) &&
         INMEM(i->d) && INMEM(i->c) : (i->op == VO_ALL && INMEM(i->a) && INMEM(i->c)) ||
         ((i->op == VO_STAG || i->op == VO_GROW || i->op == VO_PUTNUM) && INMEM(i->a) && INMEM(i->b)))) {
      V->few = 2; return vregs(V);
    }
  }
  return vspills(V);
}

/* }====================================================== */


/*
** {======================================================
** The code
** =======================================================
*/

/* load what lives in memory, or store it there: pointers as integers, for the
   slots above the frame are no part of it */
static int vget (VC *V, VR v, int d) {
  TR *R = V->R;
  return slotitem(R, stidx(VISFLT(v) ? "t2_lmf_%d" : "t2_lmi_%d", d),
                  -1 - V->loc[v]) >= 0 ? d : -1;
}
/* the number in register 'd' to slot 's', in the era 'e' */
static int vputslot (VC *V, int ty, int d, int s, int e) {
  int k = s - V->top;
  if (k < 0 || k >= 64 || !(V->er[e].bare >> k & 1)) return storeslot(V->R, ty, d, s);
  return slotitem(V->R, stidx(ty == TY_FLT ? "t2_smf_%d" : "t2_smi_%d", d), s) >= 0;
}
/* what an earlier call left in such slots may be the tag of an object, and the
   collector looks at them when they are in the frame of a later one */
static int vbare (VC *V, int e) {
  uint64_t m = V->er[e].bare;
  int k;
  for (k = 0; m != 0; k++, m >>= 1)
    if ((m & 1) && slotitem(V->R, JIT_ST_tr_nil, V->top + k) < 0) return 0;
  return 1;
}
static int vput (VC *V, VR v, int d) {
  return vputslot(V, VISFLT(v) ? TY_FLT : TY_INT, d, -1 - V->loc[v], V->bl[VI(v)->block].era);
}

/* the integer or pointer 'v' in a register: its own, or 'scr' */
static int vireg (VC *V, VR v, int scr) {
  TR *R = V->R;
  if (ISK(v)) return kitem(R, stidx("t2_imov_%d_k", scr), pooli(R, KINT(v))) ? scr : -1;
  if (VHASREG(v)) return V->loc[v];
  return vget(V, v, scr);
}
static int vfreg (VC *V, VR v, int scr) {
  TR *R = V->R;
  if (ISK(v)) return kitem(R, stidx("t2_fmov_%d_k", scr), poolf(R, knum(V, v))) ? scr : -1;
  if (VHASREG(v)) return V->loc[v];
  return vget(V, v, scr);
}

/* the exit with 'sn' */
static Ref vexitref (VC *V, int sn, int kind) {
  TR *R = V->R;
  Exit *x;
  VSnap *s = &V->sn[sn];
  if (kind == EX_GUARD && s->x >= 0) return ref(K_EXIT, s->x);
  GROW(R, R->exits, R->nexits, R->maxexits, Exit, ref(K_EXIT, -1))
  x = &R->exits[R->nexits];
  memset(x, 0, sizeof(*x));
  x->kind = kind; x->tpc = x->gpc = s->pc; x->item = -1; x->fb = FB_OWN;
  x->slot = sn; x->pushed = R->pop;
  if (kind == EX_GUARD) s->x = R->nexits;
  return ref(K_EXIT, R->nexits++);
}

/* the way out with 'sn' for a check or a way that failed: it says which one it was */
static Ref vwhyref (VC *V, int sn, uint64_t why) {
  TR *R = V->R;
  int k;
  Exit *x;
  if (why == 0) return ref(K_EXIT, -1);
  for (k = R->nexits - 1; k >= 0 && k > R->nexits - 8; k--)
    if (R->exits[k].why == why && R->exits[k].slot == sn) return ref(K_EXIT, k);
  GROW(R, R->exits, R->nexits, R->maxexits, Exit, ref(K_EXIT, -1))
  x = &R->exits[R->nexits];
  memset(x, 0, sizeof(*x));
  x->kind = EX_GUARD; x->tpc = x->gpc = V->sn[sn].pc; x->item = -1; x->fb = FB_OWN;
  x->slot = sn; x->why = why;
  return ref(K_EXIT, R->nexits++);
}
#define vcheckref(V,i)	vwhyref(V, (i)->d, vwhy(V, i))

/* a template for slot 's' and a tag */
static int vtagitem (TR *R, int st, int s, int tag) {
  int it = slotitem(R, st, s);
  if (it < 0) return 0;
  R->items[it].baked = 1; R->items[it].bn[0].off = (uint32_t)tag;
  return 1;
}

/* value 'v' to slot 'slot' */
static int vtoslot (VC *V, VR v, int slot) {
  TR *R = V->R;
  int d, ty = VI(v)->ty;
  if (slot & VSPARE) slot = (slot & (VTAGOF | VISOF)) | (V->top + (slot & 0xff));
  if (ty == TY_WAYS) {
    if ((d = slotitem(R, JIT_ST_MOVE, slot)) < 0) return 0;
    R->items[d].rb = SLOTS(-1 - V->loc[v]);
    return 1;
  }
  if (slot & (VTAGOF | VISOF)) {
    if (ISK(v) ? !kitem(R, stidx("t2_imov_%d_k", d = ISCR), pooli(R, KINT(v))) :
        (d = vireg(V, v, ISCR)) < 0) return 0;
    return slotitem(R, stidx(slot & VISOF ? "tm_vnil_%d" : "tm_vint_%d", d),
                    slot & (VTAGOF - 1)) >= 0;
  }
  if (!ISNUM(v)) {  /* (a boolean is all in its tag) */
    int k = VNOWHERE(v), tag = vtags[ty];
    uint64_t c = k && ISK(v) ? V->kv[VI(v)->k] : 0;
    if (ty == TY_NIL) return slotitem(R, JIT_ST_tr_nil, slot) >= 0;
    if (k && ty == TY_STR) tag = ctb(((const GCObject *)(uintptr_t)c)->tt);
    if (k && ty == TY_BOOL) tag = LUA_VFALSE | (int)c << 4;
    if (!k && (d = vireg(V, v, ISCR)) < 0) return 0;
    if ((d = slotitem(R, k ? JIT_ST_tm_vputk : stidx(ty == TY_STR ? "tm_vputs_%d" :
                      ty == TY_BOOL ? "tm_vputb_%d" : "tm_vputp_%d", d), slot)) < 0) return 0;
    R->items[d].baked = 1; R->items[d].bn[0].off = (uint32_t)tag;
    R->items[d].pc0 = c;
    return 1;
  }
  if (VNOWHERE(v)) {
    if ((d = slotitem(R, VISFLT(v) ? JIT_ST_tr_setf : JIT_ST_tr_seti, slot)) < 0)
      return 0;
    R->items[d].pc0 = R->items[d].pc1 = ISK(v) ? V->kv[VI(v)->k] : 0;
  }
  else if (V->need[v] == 1) {
    int sum = VSUM(VI(v)), rest;
    VR w = sum ? VI(v)->a : v;
    if ((rest = V->need[w] == 1) != 0) {
      if ((d = vireg(V, VI(w)->c, ISCR)) < 0 || !movereg(R, TY_INT, ISCR, d)) return 0;
      w = VI(w)->d;
    }
    if ((d = slotitem(R, VHASREG(w) ? stidx(rest ? "tm_vrest_5_%d" : "t2_sts_%d", V->loc[w]) :
                         rest ? JIT_ST_tm_vrest_5_m : JIT_ST_t2_sts_m, slot)) < 0) return 0;
    if (!VHASREG(w)) R->items[d].rb = SLOTS(-1 - V->loc[w]);
    R->items[d].ko = (uint32_t)((sum ? KINT(VI(v)->b) : 0) + 127);
  }
  else if ((d = VISFLT(v) ? vfreg(V, v, 7) : vireg(V, v, ISCR)) < 0 ||
           !storeslot(R, ty, d, slot)) return 0;
  return 1;
}

/* the place of what is at 'j' in the exit 's', from the first object on ... */
static int vobat (const VC *V, const VSnap *s, int j) {
  const VSlot *e = &V->se[s->at];
  int k = 0, n = 0;
  while (e[k].s != VS_OBJ) k++;
  if (j < k) return -1;
  for (; k < j; k++) n += e[k].s == VS_OBJ || !(e[k].s & VTAGOF);
  return n;
}
/* ... and what has the object 'r' there ('j': a slot, or a field) gets it; they are in
   the slots from 'area' on */
static int vobcopy (VC *V, const VSnap *s, VR r, int area, int j) {
  int k = 0, first = vobat(V, s, j);
  Item *t;
  while (V->se[s->at + k].s != VS_OBJ || V->se[s->at + k].v != r) k++;
  if (!(t = item(V->R, JIT_ST_t2_movemem))) return 0;
  t->ra = SLOTS(first < 0 ? V->se[s->at + j].s : area + first);
  t->rb = SLOTS(area + vobat(V, s, k));
  return 1;
}

static int vexitcode (VC *V, Exit *x) {
  TR *R = V->R;
  const VSnap *s = &V->sn[x->slot];
  const Proto *p = V->fr[s->f].sc->p;
  const Instruction *u = p->code + s->pc;
  int j, k, o = -1, area = V->top + V->nspill, at = area;
  Item *t;
  x->item = R->nitems;
  R->pc = R->h;
  if (x->why) {
    Ref on = vexitref(V, x->slot, EX_GUARD);
    if (on.v < 0 || !(t = item(R, JIT_ST_tr_why))) return 0;
    t->pc0 = x->why; t->pc1 = ADDR(&R->r->why); t->target = on;
    return 1;
  }
  for (j = 0; j < s->n; j++) {
    int slot = V->se[s->at + j].s;
    VR v = V->se[s->at + j].v;
    if (slot == VS_OBJ) { o = j; slot = at++; }
    else if (o >= 0) slot = slot & VTAGOF ? VTAGOF + at - 1 : at++;  /* a field */
    if (VI(v)->ty != TY_OBJ) { if (!vtoslot(V, v, slot)) return 0; }
    else if (o >= 0 && slotitem(R, JIT_ST_tr_nil, slot) < 0) return 0;  /* (not yet) */
  }
  /* objects, those in fields first, then the slots that have them */
  for (j = o < 0 ? s->n : 0; j < s->n && V->se[s->at + j].s != VS_OBJ; j++) ;
  for (; j < s->n; j = k) {
    for (k = j + 1; k < s->n && V->se[s->at + k].s != VS_OBJ; k++)
      if (VISOBJ(V->se[s->at + k].v) &&
          !vobcopy(V, s, V->se[s->at + k].v, area, k)) return 0;
    if (!vobmake(V, V->se[s->at + j].v, area + vobat(V, s, j), &V->se[s->at + j + 1],
                 k - j - 1, at)) return 0;
  }
  for (j = 0; o >= 0 && V->se[s->at + j].s != VS_OBJ; j++)
    if (VISOBJ(V->se[s->at + j].v) && !vobcopy(V, s, V->se[s->at + j].v, area, j)) return 0;
  if (R->usesci && newitem(R, JIT_ST_tr_ci) < 0) return 0;
  if (x->kind == EX_GUARD) {
    TRGuard *g = (TRGuard *)calloc(1, sizeof(TRGuard));
    if (g == NULL) return fail(R, "out of memory");
    g->r = R->r; g->v = R->v; g->next = R->v->guards; R->v->guards = g;
    g->p = p; g->pc = s->pc; g->at = (s->f || s->open) ? -1 : s->pc; g->nr = R->nr;
    g->fb = FB_OWN; g->off = -1;
    g->fslot = x->pushed ? V->fr[s->f].off : 0;  /* (where the slots of 'ci' begin) */
    g->slot = V->fr[s->f].off - g->fslot;  /* (R[0] of 'p' from there) */
    if (!(t = item(R, JIT_ST_tr_deopt))) return 0;
    t->pc1 = ADDR(g);
    t->target = ref(K_ITEM, R->nitems);
  }
  if (!x->pushed && !vpush(V, s->f, s->open)) return 0;
  if (s->open && slotitem(R, JIT_ST_tr_settop, s->open - V->fr[s->f].off) < 0) return 0;
  if (V->fr[s->f].pcall) {  /* the rest of it, in C and with a handler */
    if (!(t = item(R, JIT_ST_tr_pcrest))) return 0;
    t->pc0 = ADDR(u);
    return 1;
  }
  if (x->room) {  /* for the frames and values in memory */
    if (!(t = item(R, JIT_ST_tr_moreroom))) return 0;
    t->pc0 = ADDR(u + 1);
    t->a = (uint32_t)luaP_isIT(*u);
    t->pc1 = ADDR(R->r);
    t->cs = (uint32_t)x->room;
    t->x0 = t->cont = ref(K_ITEM, R->nitems);
  }
  if (o >= 0) {  /* a collection may be due */
    if (!(t = item(R, JIT_ST_tr_gcstep))) return 0;
    t->pc0 = ADDR(u + 1); t->a = (uint32_t)luaP_isIT(*u);
    t->x0 = t->cont = ref(K_ITEM, R->nitems);
    if (x->kind != EX_INTERP) {
      t->cont = ref(K_ITEM, R->nitems + 1);
      if (!(t = item(R, JIT_ST_exit))) return 0;
      t->pc0 = ADDR(u);
    }
  }
  if (!(t = item(R, x->kind == EX_INTERP ? JIT_ST_exit : JIT_ST_t2_jmp))) return 0;
  t->target.kind = K_ABS;
  t->pc0 = x->kind == EX_INTERP ? ADDR(u) : ADDR(luaJ_pcaddr(p, s->pc));
  return 1;
}

/* the instruction at 'pc' as in tier 1; 'to': where a comparison goes */
static int vt1code (VC *V, int k, int to, int open, int kind, const Proto *q) {
  TR *R = V->R;
  int pc = VT1PC(k);
  const VFrame *F = &V->fr[VT1FR(k)];
  int own = F->sc->ctx ? R->ctx[F->sc->ctx].start + pc : pc;  /* (in 'R->code') */
  OpCode op = GET_OPCODE(F->code[pc]);
  int it, n = VISCMP(op) ? pc + 2 : to >= 0 ? pc + 1 : VISLAST(op) ? pc :
      luaJ_t1target(F->sc->p, pc, op == OP_TFORPREP ? JIT_HOLE_TARGET : JIT_HOLE_CONT);
  int post = PI(R, own)->post, st = PI(R, own)->st;
  Item *t;
  if (st == JIT_ST_VARARG__sel) st = JIT_ST_VARARG__hid;  /* (the call comes, too) */
  if (kind) st = kind == 2 ? JIT_ST_tr_callself : JIT_ST_tr_call;
  R->pc = pc;
  if (open && slotitem(R, JIT_ST_tr_settop, open) < 0) return 0;
  if (R->usesci && newitem(R, JIT_ST_tr_ci) < 0) return 0;
  V->f = VT1FR(k);
  if (!vpush(V, V->f, 0) || (it = newitem(R, st)) < 0) return 0;
  R->pop = V->f;  /* (exits and items have the frames) */
#define ATPC(pc,kind)	vexitref(V, vempty(V, pc), kind)
  t = &R->items[it];
  if (kind) {
    Instruction i = F->code[pc];
    t->ra = SLOTS(GETARG_A(i)); t->rb = SLOTS(GETARG_B(i));
    t->a = SLOTS(q->maxstacksize); t->cs = (uint32_t)GETARG_C(i);
    t->pc0 = ADDR(F->code + pc + 1); t->pc1 = ADDR(q->jit_entry);
  }
  else t->t1pc = own;
  t->x0 = ATPC(pc, EX_INTERP);
  t->x1 = ATPC(n == pc + 2 ? pc + 1 : n, EX_INTERP);
  t->x2 = ATPC(VISCMP(op) ? pc + 2 : n, EX_INTERP);
  t->cont = t->skip = t->target = t->xt = ref(K_ITEM, it + 1);
  if (to >= 0) {
    t->target = ref(K_STUB, to);
    t->xt = ATPC(tgt(R, pc, JIT_HOLE_TARGET), EX_INTERP);
  }
  else if (op >= OP_ADDI && op <= OP_SHR) t->target = ATPC(pc + 1, EX_T1);  /* (its
                                                                metamethod) */
  if (kind == 2) t->target = ref(K_ITEM, 0);
  if (post != JIT_ST_NONE) {
    if (newitem(R, post) < 0) return 0;
    t = &R->items[it + 1];
    t->t1pc = own; t->x1 = ATPC(pc + 1, EX_INTERP);
    t[-1].post = ref(K_ITEM, it + 1); t[-1].cont = ref(K_ITEM, it + 2);
  }
  if (op >= OP_SETTABUP && op <= OP_SETFIELD) {  /* a table may have grown, and the calls
                                       that collect in tier 1 may be compiled here */
    if (!(t = item(R, JIT_ST_tr_gcstep))) return 0;
    t->pc0 = ADDR(F->sc->p->code + pc + 1);  /* (R->code is a copy) */
    t->x0 = ATPC(pc + 1, EX_INTERP); t->cont = ref(K_ITEM, R->nitems);
  }
  R->pop = 0;
  for (; F->parent >= 0; F = &V->fr[F->parent]) {
    if (!(t = item(R, JIT_ST_tr_pop))) return 0;
    t->rb = SLOTS(F->off - V->fr[F->parent].off);
  }
  return R->why == NULL;
}

/* the integer operation 'i' in register 'd' */
static int vintop (VC *V, const VIns *i, int d) {
  static const char *const names[] = {"add", "sub", "mul", "", "mod", "idiv", "band",
    "bor", "bxor", "shl", "shr"};
  TR *R = V->R;
  const char *op = names[i->op <= VO_SHR ? i->op - VO_ADD : 0];
  int shift = (i->op == VO_SHL || i->op == VO_SHR) && i->b;
  int a, b;
  if ((i->op == VO_ADD || i->op == VO_LAST) && ISK(i->b) &&
      KINT(i->b) == (int)KINT(i->b)) {
    Item *t;
    if ((a = vireg(V, i->a, ISCR)) < 0 ||
        !(t = item(R, stidx("t2_iop_add_%d_%d_k", d, a)))) return 0;
    t->a = (uint32_t)KINT(i->b);
    return 1;
  }
  if (!shift && (i->op == VO_NEG || i->op == VO_SHL || i->op == VO_SHR || ISK(i->b))) {
    if ((a = vireg(V, i->a, d)) < 0 || !movereg(R, TY_INT, d, a)) return 0;
    if (i->op == VO_NEG) return newitem(R, stidx("t2_ineg_%d", d)) >= 0;
    if (i->op == VO_SHL) return shiftk(R, "shl", d, i->k);
    if (i->op == VO_SHR) return shiftk(R, "shr", d, i->k);
    if (i->op == VO_MOD || i->op == VO_IDIV) return idivk(R, *op, d, KINT(i->b));
    return kitem(R, stidx("t2_iop_%s_%d_k", op, d), pooli(R, KINT(i->b)));
  }
  b = VHASREG(i->b) ? V->loc[i->b] : -1;
  if ((b == d && i->a != i->b) || (b < 0 && shift && d != ISCR)) {
    if (i->op == VO_SUB || i->op == VO_MOD || i->op == VO_IDIV || shift)
      return vintop(V, i, ISCR) && movereg(R, TY_INT, d, ISCR);
    if ((a = vireg(V, i->a, ISCR)) < 0) return 0;
    return newitem(R, stidx("t2_iop_%s_%d_%d", op, d, a)) >= 0;
  }
  if ((a = vireg(V, i->a, d)) < 0 || !movereg(R, TY_INT, d, a)) return 0;
  if (b < 0) return slotitem(R, stidx("t2_iop_%s_%d_m", op, d), -1 - V->loc[i->b]) >= 0;
  return newitem(R, stidx("t2_iop_%s_%d_%d", op, d, b)) >= 0;
}

static int vfltop (VC *V, const VIns *i, int d) {
  static const char *const names[] = {"add", "sub", "mul", "div", "", "idiv"};
  TR *R = V->R;
  Opnd o;
  int a;
  if (i->op == VO_I2F)
    return (a = vireg(V, i->a, ISCR)) >= 0 &&
           newitem(R, stidx("t2_fcvt_%d_%d", d, a)) >= 0;
  if (i->op == VO_NEG)
    return (a = vfreg(V, i->a, d)) >= 0 && movereg(R, TY_FLT, d, a) &&
           newitem(R, stidx("t2_fneg_%d", d)) >= 0;
  a = vfreg(V, i->a, 7);
  memset(&o, 0, sizeof(o));
  o.ty = TY_FLT;
  if ((o.isk = ISK(i->b)) != 0) o.n = knum(V, i->b);
  else if (VHASREG(i->b)) o.reg = V->loc[i->b];
  else { o.mem = 1; o.slot = -1 - V->loc[i->b]; }
  if (i->op == VO_IDIV)
    return movereg(R, TY_FLT, 7, a) && fop(R, "idiv", 7, 7, &o) &&
           movereg(R, TY_FLT, d, 7);
  return fop(R, names[i->op - VO_ADD], d, a, &o);
}

/* a place in memory: '*t' its base, 'n' the name of its index */
static int vplace (VC *V, VR a, VR neg, int *t, char *n) {
  *t = vireg(V, a, ISCR);
  n[0] = 'k'; n[1] = 0;
  if (neg) {
    int r = vireg(V, neg, 7);
    if (r < 0) return 0;
    n[0] = (char)('0' + r);
  }
  return *t >= 0;
}

/* a random number to register 'd' */
static int vrandcode (VC *V, const VIns *i, int d) {
  TR *R = V->R;
  int a = vireg(V, i->a, i->b ? 7 : ISCR), b;
  if (a < 0) return 0;
  if (i->ty == TY_FLT)
    return newitem(R, stidx("tm_vrndf_%d", a)) >= 0 && movereg(R, TY_FLT, d, 7);
  if (ISK(i->b)) b = kitem(R, stidx("t2_imov_%d_k", ISCR), pooli(R, KINT(i->b)));
  else b = (b = vireg(V, i->b, ISCR)) >= 0 && movereg(R, TY_INT, ISCR, b);
  return b && newitem(R, stidx("tm_vrndi_5_%d", a)) >= 0 && movereg(R, TY_INT, d, ISCR);
}

/* the floats that are needed after 'r', a call, or at its exit are in registers
   below this one */
static int vfloats (const VC *V, VR r) {
  int k = 0, j;
  const VSnap *s = &V->sn[VHASX(VI(r)->op) ? VI(r)->d : 0];
  VR u;
  for (u = 1; u < V->n; u++)
    if (V->loc[u] >= k && VISFLT(u) && V->pos[u] < V->pos[r] &&
        V->end[u] > V->pos[r]) k = V->loc[u] + 1;
  for (j = VI(r)->d == 0 || luaJ_mutated("t2.val.exitf") ? 0 : s->n; j-- > 0; ) {
    u = V->se[s->at + j].v;
    if (VISFLT(u) && !ISK(u) && V->loc[u] >= k) k = V->loc[u] + 1;
  }
  return k;
}

/* arguments 'at' and on of the next VO_FAST */
static int vargcode (VC *V, const VIns *i, int at) {
  at += V->top + V->nspill;
  return vtoslot(V, i->a, at) && (!i->b || vtoslot(V, i->b, at + 1)) &&
         (!i->c || vtoslot(V, i->c, at + 2));
}

/* a function of values in slots; its result, a string, to register 'd'; or are there
   results (a boolean); or they stay where they are */
static int vfastcode (VC *V, VR r, int d) {
  TR *R = V->R;
  const VIns *i = VI(r);
  int n = i->k >> 8 & 0xff, to = V->top + V->nspill, it, a;
  JitLibFn f = VLIBP(i->k & 255) ? VLIBP(i->k & 255) : vlibfast(i->k & 255);
  if (vlib[i->k & 255].st && !VLIBP(i->k & 255)) {
    if ((a = vireg(V, i->c, ISCR)) < 0 || !movereg(R, TY_INT, ISCR, a) ||
        newitem(R, JIT_ST_tm_vfbits_5) < 0) return 0;
    if (V->loc[i->a] < 0 && V->loc[i->a] > VSPILL) to = -1 - V->loc[i->a];
    else if ((a = vireg(V, i->a, ISCR)) < 0 || !storeslot(R, TY_INT, a, to)) return 0;
    if ((a = vireg(V, i->b, ISCR)) < 0 || !movereg(R, TY_INT, ISCR, a)) return 0;
    it = slotitem(R, stidx("%s_%d", vlib[i->k & 255].st, vfloats(V, r)), to);
    return exititem(R, it, vexitref(V, i->d, EX_INTERP)) && movereg(R, TY_INT, d, ISCR);
  }
  if (!vargcode(V, i, (n - 1) / 3 * 3) ||
      (it = slotitem(R, stidx("tm_vfast_%d", vfloats(V, r)), to)) < 0) return 0;
  R->items[it].a = (uint32_t)n;
  R->items[it].pc0 = ADDR(f != luaJ_f_call || !(i->k & VPLAIN) ? f :
                         vlib[i->k & 255].x != 0 && !(i->k & VPATTERN) ? luaJ_f_find : luaJ_f_calls);
  R->items[it].x0 = vexitref(V, i->d, EX_INTERP);
  R->items[it].x1 = vcheckref(V, i);
  if (i->ty == 0) return 1;
  if (i->ty == TY_BOOL)
    return slotitem(R, JIT_ST_tm_vsome_5, to) >= 0 && movereg(R, TY_INT, d, ISCR);
  return slotitem(R, stidx("t2_lmi_%d", d), to + n) >= 0;
}

/* the code of VO_NEW */
static int vnewcode (VC *V, VR r, int d) {
  TR *R = V->R;
  Item *t;
  if (!(t = item(R, stidx("tm_newt_5_%d", vfloats(V, r))))) return 0;
  t->pc1 = ADDR(EXTPL(V->ex[r]));
  t->x0 = vexitref(V, VI(r)->d, EX_T1);  /* a collection is due */
  return movereg(R, TY_TAB, d, ISCR);
}
/* and of VO_STAG */
static int vstagcode (VC *V, const VIns *i) {
  TR *R = V->R;
  int tag = i->ty == TY_NIL ? LUA_VNIL : vtags[i->ty], known = ISK(i->c), a, c;
  char n[2];
  Item *t;
  if (i->ty == TY_BOOL && known) tag = KINT(i->c) ? LUA_VTRUE : LUA_VFALSE;
  else if (i->ty == TY_STR && known) tag = ctb(((const GCObject *)V->ex[i->c])->tt);
  else if (i->ty == TY_BOOL || i->ty == TY_STR) {  /* from the value */
    if ((c = vireg(V, i->c, ISCR)) < 0 || (a = vireg(V, i->a, 7)) < 0 ||
        newitem(R, stidx(i->ty == TY_STR ? "tm_vtagofs_5_%d" : "tm_vtagofb_5_%d", c)) < 0)
      return 0;
    n[0] = 'k'; n[1] = 0;
    if (i->b && !ISK(i->b)) {
      if ((c = vireg(V, i->b, VHASREG(i->a) ? 7 : 6)) < 0) return 0;
      n[0] = (char)('0' + c);
    }
    if (!(t = item(R, stidx("tm_vputb_5_%s_%d", n, a)))) return 0;
    t->a = (uint32_t)i->k;
    return 1;
  }
  if (!vplace(V, i->a, i->b, &a, n) || !(t = item(R, stidx("tm_vputt_%s_%d", n, a))))
    return 0;
  t->a = (uint32_t)i->k; t->baked = 1; t->bn[0].off = (uint32_t)tag;
  return 1;
}
static int vbarrcode (VC *V, const VIns *i) {
  int c = i->a && i->b && !ISK(i->b);  /* (register 7 is only for values in memory) */
  int a = i->a ? vireg(V, i->a, c || !i->b ? ISCR : 7) : 0, b = i->b ? vireg(V, i->b, c ? 7 : ISCR) : 0;
  Item *t;
  if (a < 0 || b < 0) return 0;
  if (i->k == VB_WATCH) return newitem(V->R, stidx("tm_vwatch_%d", a)) >= 0;
  if (i->k == VB_TABLE) return newitem(V->R, stidx("tm_vbarr_%d_%d", b, a)) >= 0;
  if (!(t = item(V->R, stidx("tm_vbaru_%d", b)))) return 0;
  t->uvb = UPVOFF(i->k);
  return 1;
}

/* the library function 'i' in register 'd' */
static int vlibcode (VC *V, VR r, int d) {
  TR *R = V->R;
  const VIns *i = VI(r);
  const VLib *f = &vlib[i->k];
  int isf = VISFLT(i->a), a, b, k;
  Item *t;
  switch (f->how) {
    case 'd':
      return (a = isf ? vfreg(V, i->a, d) : vireg(V, i->a, d)) >= 0 &&
             movereg(R, VI(i->a)->ty, d, a) &&
             newitem(R, stidx("%s_%d", f->st, d)) >= 0;
    case 'b': case 'r':
      if (!isf) {
        if ((b = vireg(V, i->b, d == ISCR ? 7 : ISCR)) < 0) return 0;
        if (b == d && f->how == 'r') {
          if (!movereg(R, TY_INT, ISCR, b)) return 0;
          b = ISCR;
        }
        if (b == d) { b = vireg(V, i->a, ISCR); a = d; }  /* (any order) */
        else a = vireg(V, i->a, d);
        return a >= 0 && b >= 0 && movereg(R, TY_INT, d, a) &&
               newitem(R, stidx("%s_%d_%d", f->st, d, b)) >= 0;
      }
      if ((a = vfreg(V, i->a, 7)) < 0 || !movereg(R, TY_FLT, 7, a)) return 0;
      if (ISK(i->b)) k = kitem(R, stidx("%s_7_k", f->st), poolf(R, knum(V, i->b)));
      else if (VHASREG(i->b)) k = newitem(R, stidx("%s_7_%d", f->st, V->loc[i->b])) >= 0;
      else k = slotitem(R, stidx("%s_7_m", f->st), -1 - V->loc[i->b]) >= 0;
      return k && movereg(R, VI(r)->ty, d, f->res == 'f' ? 7 : ISCR);
    case 'u':
      return (a = vireg(V, i->a, ISCR)) >= 0 &&
             newitem(R, stidx("%s_%d_%d", f->st, d, a)) >= 0;
    case 'C':
      return (a = vireg(V, i->a, ISCR)) >= 0 &&
             exititem(R, newitem(R, stidx("%s_%d_%d", f->st, d, a)),
                      vexitref(V, i->d, EX_INTERP));
    case 's':
      if ((b = vireg(V, i->b, ISCR)) < 0 || !movereg(R, TY_INT, ISCR, b) ||
          newitem(R, JIT_ST_tm_vfbits_5) < 0 ||
          (a = vireg(V, i->a, ISCR)) < 0 || !movereg(R, TY_INT, ISCR, a) ||
          !(t = item(R, stidx("%s_%d", f->st, vfloats(V, r))))) return 0;
      t->pc0 = ADDR(f->f);
      return movereg(R, TY_INT, d, ISCR);
    case '7':
      return (a = vfreg(V, i->a, 7)) >= 0 && movereg(R, TY_FLT, 7, a) &&
             exititem(R, newitem(R, stidx("%s_%d_7", f->st, d)),
                      vcheckref(V, i));
    default:  /* a C function: the floats that are needed after it are saved */
      if (f->how == 'm' && ISK(i->b) && knum(V, i->b) >= 1 && ispow2f(knum(V, i->b))) {
        lua_Number m = knum(V, i->b);
        if ((a = vfreg(V, i->a, 7)) < 0 ||
            !(t = item(R, stidx("t2_fmodp_%d_%d", d, a)))) return 0;
        memcpy(&t->pc0, &m, sizeof(m));
        t->kc = poolf(R, 1 / m);
        return 1;
      }
      k = vfloats(V, r);
      if (i->b == 0) t = NULL;
      else if (ISK(i->b)) {
        if (!kitem(R, stidx("t2_imov_%d_k", ISCR), poolf(R, knum(V, i->b)))) return 0;
      }
      else if (VHASREG(i->b)) {
        if (newitem(R, stidx("t2_vbits_5_%d", V->loc[i->b])) < 0) return 0;
      }
      else if (vget(V, i->b, 7) < 0 || newitem(R, stidx("t2_vbits_5_7")) < 0) return 0;
      if ((a = vfreg(V, i->a, 7)) < 0 || !movereg(R, TY_FLT, 7, a)) return 0;
      if (!(t = item(R, stidx("t2_%s_%d", i->b == 0 ? "fcall1" : f->how != 'm' ?
                              (f->x ? "vcallf_5" : "vcall2_5") : "vcallm_5", k)))) return 0;
      t->pc0 = ADDR(f->f);
      return movereg(R, TY_FLT, d, 7);
  }
}

static int vinscode (VC *V, VR r) {
  TR *R = V->R;
  const VIns *i = VI(r);
  Item *t = NULL;
  int mem = V->loc[r] < 0 && V->loc[r] != VNOLOC;
  int d = !mem ? V->loc[r] : VISFLT(r) ? 7 : ISCR, a, b, c, k, ok = 1, any;
  char n[2];
  switch (i->op) {
#if defined(LUAJ_T2CHECK)
    case VO_VERIFY: return vverifycode(V, r);
#endif
    case VO_SLOT: case VO_TMP:
      k = i->op == VO_TMP ? VTMPAT(V, i) : i->k;
      if (i->op == VO_TMP && (i->k & 3) == 1) goto number;
      if (i->op == VO_TMP && (i->k & 3) == 2) goto some;
      if (i->ty <= TY_TAB)
        ok = exititem(R, slotitem(R, stidx("t2_ld%c_%d", TYC(i->ty), d), k),
                      vcheckref(V, i));
      else {
        ok = vtagitem(R, VEITHER(i->ty) ? JIT_ST_tm_vise : JIT_ST_tm_vis, k,
                      vtags[i->ty]);
        if (!ok || !exititem(R, R->nitems - 1, vcheckref(V, i))) return 0;
        if (i->ty == TY_NIL) return 1;
        if (i->ty == TY_BOOL)
          ok = slotitem(R, JIT_ST_tm_vbool_5, k) >= 0 && movereg(R, TY_INT, d, ISCR);
        else ok = slotitem(R, stidx("t2_lmi_%d", d), k) >= 0;
      }
      if (mem && -1 - V->loc[r] == k) return ok;
      t = NULL;
      break;
    case VO_SLOTN:
      k = i->k;
    number:
      ok = exititem(R, slotitem(R, JIT_ST_tm_vslotn, k), vcheckref(V, i)) &&
           movereg(R, TY_FLT, d, 7);
      break;
    case VO_SLOTV:
      k = i->k;
     some:
      ok = slotitem(R, stidx(VISFLT(r) ? "t2_lmf_%d" : "t2_lmi_%d", d), k) >= 0;
      break;
    case VO_SLOTIS: case VO_TMPIS:
      ok = vtagitem(R, JIT_ST_tm_vslotis_5, i->op == VO_TMPIS ? V->top : i->k,
                    vtags[i->op == VO_TMPIS ? i->k : i->c]) &&
           exititem(R, R->nitems - 1, vcheckref(V, i)) && movereg(R, TY_INT, d, ISCR);
      break;
    case VO_SLOTI: case VO_TMPI:
      ok = slotitem(R, JIT_ST_tm_vsloti_5, i->op == VO_TMPI ? VTMPAT(V, i) : i->k) >= 0 && movereg(R, TY_INT, d, ISCR);
      break;
    case VO_MTOF:
      ok = slotitem(R, JIT_ST_tm_vmtof_5, VTMPAT(V, i)) >= 0 &&
           exititem(R, R->nitems - 1, vcheckref(V, i)) && movereg(R, TY_INT, d, ISCR);
      break;
    case VO_SLOTA:
      if ((k = slotitem(R, JIT_ST_MOVE, V->top + (int)i->d)) < 0) return 0;
      R->items[k].rb = SLOTS(i->k);
      return 1;
    case VO_ANYEQ:
      if (!vtagitem(R, JIT_ST_tm_vanyeq_5, -1 - V->loc[i->a],
                    ctb(((const TString *)V->ex[i->b])->tt))) return 0;
      R->items[R->nitems - 1].pc0 = V->kv[VI(i->b)->k];
      ok = movereg(R, TY_INT, d, ISCR);
      break;
    case VO_FIX:
      if ((a = vfreg(V, i->a, 7)) < 0 || (b = vireg(V, i->b, ISCR)) < 0 ||
          !movereg(R, TY_FLT, k = (a == d) ? d : 7, a) ||
          !(t = item(R, stidx("tm_vfix_%d_%d", k, b)))) return 0;
      t->x0 = vcheckref(V, i); t = NULL;
      ok = movereg(R, TY_FLT, d, k);
      break;
    case VO_ADD: case VO_SUB: case VO_MUL: case VO_DIV: case VO_MOD: case VO_IDIV:
    case VO_BAND: case VO_BOR: case VO_BXOR: case VO_SHL: case VO_SHR: case VO_NEG:
    case VO_I2F: case VO_LAST:
      ok = VISFLT(r) ? vfltop(V, i, d) : vintop(V, i, d); break;
    case VO_LIB: case VO_LIBX: ok = vlibcode(V, r, d); break;
    case VO_NEW: if (!vnewcode(V, r, d)) return 0; break;
    case VO_STAG: return vstagcode(V, i);
    case VO_BARR: return vbarrcode(V, i);
    case VO_RAND: ok = vrandcode(V, i, d); break;
    case VO_ARG: return vargcode(V, i, i->k);
    case VO_FAST: ok = vfastcode(V, r, d); break;
    case VO_BYTE:
      if ((a = vireg(V, i->a, ISCR)) < 0 || !movereg(R, TY_INT, ISCR, a)) return 0;
      n[0] = 'k'; n[1] = 0;
      if (!ISK(i->b)) {
        if ((b = vireg(V, i->b, 7)) < 0) return 0;
        n[0] = (char)('0' + b);
      }
      if (!(t = item(R, stidx("tm_vbyte_5_%d_%s", d, n)))) return 0;
      t->a = (uint32_t)(i->k + (ISK(i->b) ? KINT(i->b) : 0));
      break;
    case VO_UPV:
      if (!(t = item(R, stidx("tm_vupv_%d", d)))) return 0;
      t->uvb = UPVOFF(i->k); break;
    case VO_PTR:
      if ((a = vireg(V, i->a, ISCR)) < 0 ||
          !(t = item(R, stidx("tm_vgeti_%d_k_%d", d, a)))) return 0;
      t->a = (uint32_t)i->k; break;
    case VO_SOME:
      if ((a = vireg(V, i->a, d)) < 0 || !movereg(R, TY_INT, d, a)) return 0;
      break;
    case VO_FUN:
      if (!kitem(R, stidx("t2_imov_%d_k", d), pooli(R, KINT(i->a)))) return 0;
      break;
    case VO_LEN:
      if ((a = vireg(V, i->a, ISCR)) < 0) return 0;
      ok = exititem(R, newitem(R, stidx("tm_vlen_%d_%d", d, a)),
                    vcheckref(V, i));
      break;
    case VO_LOAD: case VO_ITEMT:
      if (i->op == VO_ITEMT && i->d && VI(i->d)->next == r && VI(i->d)->exact &&
          V->need[i->d] >= 2) {
        ok = movereg(R, TY_INT, d, ISCR); break;  /* (that has just loaded it) */
      }
      if (i->ty == TY_BOOL || i->op == VO_ITEMT) {
        if (!vplace(V, i->a, i->b, &a, n) ||
            !(t = item(R, stidx(i->op == VO_LOAD ? "tm_vgetb_5_%s_%d" : "tm_vgett_5_%s_%d",
                                n, a)))) return 0;
        t->a = (uint32_t)(i->op == VO_LOAD || i->k < VFIELD ? i->k :
                          i->k - VFIELD + (int)offsetof(TValue, tt_));
        ok = movereg(R, TY_INT, d, ISCR); break;
      }
      if (!vplace(V, i->a, i->c, &a, n) ||
          !(t = item(R, stidx(VISFLT(r) ? "tm_vgetf_%d_%s_%d" : "tm_vgeti_%d_%s_%d",
                              d, n, a)))) return 0;
      t->a = (uint32_t)i->k; break;
    case VO_STORE:
      if (!vplace(V, i->a, i->d, &a, n)) return 0;
      d = i->ty == TY_FLT ? vfreg(V, i->c, 7) :
          vireg(V, i->c, a != ISCR ? ISCR : i->d && n[0] == '7' ? 6 : 7);
      if (d < 0) return 0;
      if (!(t = item(R, stidx(i->ty == TY_FLT ? "tm_vputf_%d_%s_%d" :
                              "tm_vputi_%d_%s_%d", d, n, a)))) return 0;
      t->a = (uint32_t)i->k;
      return 1;
    case VO_ITEMN:
      if (!vplace(V, i->a, i->b, &a, n) ||
          !(t = item(R, stidx(i->exact ? "tm_vnum_5_%d_%s_%d" : "tm_vnumf_%d_%s_%d",
                              d, n, a)))) return 0;
      t->a = (uint32_t)(i->k >= VFIELD ? i->k - VFIELD : -i->k * 8);
      t->ko = (uint32_t)(i->k >= VFIELD ? i->k - VFIELD + (int)offsetof(TValue, tt_) :
                         i->k - 1 + (int)sizeof(unsigned));
      if (i->exact) t->x0 = vcheckref(V, i);
      t = NULL;
      break;
    case VO_GETA:
      if (!vplace(V, i->a, i->b, &a, n) ||
          !(t = item(R, stidx(VISFLT(r) ? "tm_vgetaf_%s_%d" : "tm_vgetai_5_%s_%d", n, a))))
        return 0;
      t->a = (uint32_t)(i->k - 1); t->x0 = vcheckref(V, i); t = NULL;
      ok = movereg(R, i->ty, d, VISFLT(r) ? 7 : ISCR);
      break;
    case VO_GET:
      if (i->c) {
        if ((a = vireg(V, i->a, 7)) < 0) return 0;
        any = VI(i->c)->ty == TY_WAYS;
        if (!ISK(i->c) && !any &&
            ((c = vireg(V, i->c, ISCR)) < 0 || !movereg(R, TY_INT, ISCR, c))) return 0;
        if (!(t = item(R, stidx(ISK(i->c) ? "tm_vgetf_5_%d" : any ? "tm_vgetw_%d" :
                              VI(i->c)->ty == TY_STR ? "tm_vgets_5_%d" : "tm_vgetv_5_%d",
                              a)))) return 0;
        if (ISK(i->c)) t->pc0 = l_castS2U(KINT(i->c));
        if (any) t->rb = SLOTS(-1 - V->loc[i->c]);
      }
      else if (!vplace(V, i->a, i->b, &a, n) ||
               !(t = item(R, stidx("tm_vget_%s_%d", n, a)))) return 0;
      if (!i->c) t->a = (uint32_t)(i->k - 1);
      t->ra = SLOTS(V->top);
      t->x0 = vexitref(V, i->d, EX_T1);
      return 1;
    case VO_SET:
      if (i->c) {
        any = VI(i->c)->ty == TY_WAYS;
        if ((!any && ((c = vireg(V, i->c, ISCR)) < 0 || !movereg(R, TY_INT, ISCR, c))) ||
            (a = vireg(V, i->a, 7)) < 0 ||
            !(t = item(R, stidx(any ? "tm_vsetw_%d" : VI(i->c)->ty == TY_STR ?
                                "tm_vsets_5_%d" : "tm_vsetv_5_%d", a)))) return 0;
        if (any) t->rb = SLOTS(-1 - V->loc[i->c]);
      }
      else if (!vplace(V, i->a, i->b, &a, n) ||
          !(t = item(R, stidx("tm_vset_%s_%d", n, a)))) return 0;
      if (!i->c) t->a = (uint32_t)(i->k - 1);
      t->ra = SLOTS(V->top);
      t->x1 = vexitref(V, i->d, EX_T1);
      return 1;
    case VO_GROW:
      if (!vplace(V, i->a, i->b, &a, n) ||
          !(t = item(R, stidx("tm_grow_%s_%d", n, a)))) return 0;
      t->a = (uint32_t)i->k;
      t->baked = 1; t->bn[0].off = vtags[i->ty] & 0x0f;
      t->x1 = vexitref(V, i->d, EX_T1);
      break;
    case VO_PUTNUM:
      if (i->ty == TY_WAYS) {
        if ((a = vireg(V, i->a, ISCR)) < 0 || !movereg(R, TY_INT, ISCR, a) ||
            (k = slotitem(R, JIT_ST_tm_vputa_5, -1 - V->loc[i->c])) < 0) return 0;
        t = &R->items[k];
        goto numat;
      }
      n[0] = 'k'; n[1] = 0;
      if (i->b) {
        if ((b = vireg(V, i->b, 7)) < 0) return 0;
        n[0] = (char)('0' + b);
      }
      if ((a = vireg(V, i->a, INMEM(i->b) ? 6 : 7)) < 0 ||
          (c = vireg(V, i->c, ISCR)) < 0 || !movereg(R, TY_INT, ISCR, c) ||
          (d = vfreg(V, i->d, 7)) < 0 ||
          !(t = item(R, stidx("tm_vputn_5_%d_%s_%d", d, n, a)))) return 0;
    numat:
      t->a = (uint32_t)(i->k >= VFIELD ? i->k - VFIELD : -i->k * 8);
      t->ko = (uint32_t)(i->k >= VFIELD ? i->k - VFIELD + (int)offsetof(TValue, tt_) :
                         i->k - 1 + (int)sizeof(unsigned));
      return 1;
    case VO_BOUND: case VO_TAG:
      if (!vplace(V, i->a, i->b, &a, n) ||
          !(t = item(R, stidx(i->op == VO_BOUND ? "tm_vbnd_%s_%d" :
                              i->op == VO_TAG && VEITHER(i->ty) ? "tm_vtage_%s_%d" : "tm_vtag_%s_%d",
                              n, a)))) return 0;
      t->a = (uint32_t)i->k;
      if (i->op == VO_TAG) { t->baked = 1; t->bn[0].off = vtags[i->ty]; }
      break;
    case VO_ALL:
      k = i->k == VALLK(1, 1) && i->b == 0;  /* from the first one on */
      if (!k) {
        b = i->b ? vireg(V, i->b, ISCR) :
            kitem(R, stidx("t2_imov_%d_k", ISCR), pooli(R, 0)) ? ISCR : -1;
        if (b < 0 || !movereg(R, TY_INT, ISCR, b)) return 0;
      }
      if ((a = vireg(V, i->a, 7)) < 0) return 0;
      n[0] = 'k'; n[1] = 0;
      if (!ISK(i->c)) {
        if ((c = vireg(V, i->c, VHASREG(i->a) ? 7 : 6)) < 0) return 0;
        n[0] = (char)('0' + c);
      }
      if (!(t = item(R, stidx("tm_vall%s%s_%d_%s", VEITHER(i->ty) ? "e" : "",
                              k ? "0" : i->k >> 8 == 1 && !ISK(i->c) ? "1_5" : "_5",
                              a, n)))) return 0;
      if (ISK(i->c)) t->kc = pooli(R, KINT(i->c));
      t->ko = (uint32_t)(i->k & 255); t->a = (uint32_t)(i->k >> 8);
      t->pc1 = vtags[i->ty] * (uint64_t)0x0101010101010101u;
      t->x1 = vwhyref(V, i->d, vwhy(V, i) | OWN_FAR);
      break;
    case VO_SAME:
      if ((k = slotitem(R, JIT_ST_tm_vsame_5, -1 - V->loc[i->a])) < 0) return 0;
      R->items[k].rb = SLOTS(-1 - V->loc[i->b]);
      R->items[k].x0 = vcheckref(V, i);
      ok = movereg(R, TY_INT, d, ISCR);
      break;
    case VO_ATIS: case VO_ATTAG:
      c = i->op == VO_ATIS;
      if ((a = vireg(V, i->a, ISCR)) < 0 || (c && ((b = vireg(V, i->b, 7)) < 0 ||
                                                   !movereg(R, TY_INT, ISCR, a))) ||
          !(t = item(R, c ? stidx("tm_vatis_5_%d", b) :
                       stidx("tm_vat%s_%d", i->k == TY_NIL ? "nil" : VEITHER(i->k) ? "tage" : "tag", a)))) return 0;
      t->ra = SLOTS(V->top); t->baked = 1; t->bn[0].off = vtags[i->k];
      if (c) t->pc0 = ADDR(V->ex[VI(i->a)->b]);
      t->x0 = vcheckref(V, i);
      if (!c) return 1;
      if (!movereg(R, TY_INT, d, ISCR)) return 0;
      t = NULL;
      break;
    case VO_FIND: {
      const TString *s = VI(i->b)->ty == TY_STR && ISK(i->b) ?
                         (const TString *)V->ex[i->b] : NULL;
      int obj = VI(i->b)->ty != TY_STR;
      if (s && s->tt == LUA_VSHRSTR) {
        if ((a = vireg(V, i->a, 7)) < 0 ||
            !(t = item(R, stidx("tm_vfindk_5_%d", a)))) return 0;
        t->pc0 = ADDR(s); t->ko = s->hash; t->pc1 = ADDR(&G(R->L)->nilvalue);
        if (!movereg(R, TY_INT, d, ISCR)) return 0;
        t = NULL;
        break;
      }
      if ((b = vireg(V, i->b, ISCR)) < 0 || !movereg(R, TY_INT, ISCR, b) ||
          (a = vireg(V, i->a, 7)) < 0 ||
          !(t = item(R, stidx(obj ? "tm_vfindp_5_%d" : "tm_vfind_5_%d", a)))) return 0;
      if (obj) { t->baked = 1; t->bn[0].off = vtags[VI(i->b)->ty]; }
      else t->x0 = vcheckref(V, i);
      t->pc1 = ADDR(&G(R->L)->nilvalue);
      if (!movereg(R, TY_INT, d, ISCR)) return 0;
      t = NULL;
      break;
    }
    case VO_RUN:
      b = i->b == 0 ? -1 : vireg(V, i->b, ISCR);
      if (b < 0 || !movereg(R, TY_INT, ISCR, b) || (a = vireg(V, i->a, 7)) < 0 ||
          !(t = item(R, stidx(VEITHER(i->k) ? "tm_vrune_5_%d" : "tm_vrun_5_%d", a)))) return 0;
      t->baked = 1; t->bn[0].off = vtags[i->k];
      t->x0 = vcheckref(V, i);
      if (!movereg(R, TY_INT, d, ISCR)) return 0;
      t = NULL;
      break;
    case VO_NOPAIRS:
      if ((a = vireg(V, i->a, 7)) < 0 ||
          !(t = item(R, stidx("tm_vnopairs_%d", a)))) return 0;
      t->x0 = vcheckref(V, i);
      return 1;
    case VO_NEXTK:
      if ((a = vireg(V, i->a, 7)) < 0 ||
          !(t = item(R, stidx("tm_vnextk_5_%d", a)))) return 0;
      t->ra = SLOTS(-1 - V->loc[i->b]); t->rb = SLOTS(V->top + (int)i->k);
      t->x0 = vexitref(V, i->d, EX_T1);
      if (!movereg(R, TY_INT, d, ISCR)) return 0;
      t = NULL;
      break;
    case VO_NEXT: case VO_NODE:
      if ((i->op == VO_NEXT &&
           ((b = vireg(V, i->b, ISCR)) < 0 || !movereg(R, TY_INT, ISCR, b))) ||
          (a = vireg(V, i->a, 7)) < 0 ||
          !(t = item(R, stidx(i->op == VO_NODE ? "tm_vnode_5_%d" : i->ty == TY_POS ?
                              "tm_vnexth_5_%d" : "tm_vnexta_5_%d", a)))) return 0;
      if (i->op == VO_NODE) t->ra = SLOTS(i->k);
      t->x0 = vcheckref(V, i);
      if (!movereg(R, TY_INT, d, ISCR)) return 0;
      t = NULL;
      break;
    case VO_ITEM:
      if ((b = vireg(V, i->b, ISCR)) < 0 || (a = vireg(V, i->a, 7)) < 0 ||
          !(t = item(R, stidx("tm_vitem_%d_%d", b, a)))) return 0;
      t->ra = SLOTS(i->k); break;
    case VO_NODUE: {
      Ref x = vexitref(V, i->d, EX_INTERP);
      if (x.v < 0 || !(t = item(R, JIT_ST_tr_nodue))) return 0;
      t->x0 = x;
      return 1;
    }
    case VO_CCALLS: if (!(t = item(R, JIT_ST_tr_ccalls))) return 0; break;
    case VO_CLOSED:
      if ((b = slotitem(R, JIT_ST_tr_noclose, i->k)) < 0) return 0;
      t = &R->items[b]; break;
    case VO_LID:
      if ((a = vireg(V, i->a, ISCR)) < 0 ||
          !(t = item(R, stidx("tm_lid_%d", a)))) return 0;
      t->a = (uint32_t)i->k; break;
    case VO_KEY:
      if ((a = vireg(V, i->a, ISCR)) < 0 ||
          !(t = item(R, stidx("tm_vkey_%d", a)))) return 0;
      t->a = (uint32_t)i->k >> 8; t->baked = 1; t->bn[0].off = (uint32_t)i->k & 255;
      t->pc0 = (uint64_t)KINT(i->b); break;
    case VO_ROOM: {
      const VFrame *F = &V->fr[V->sn[i->d].f];  /* the exit's */
      Ref x = vexitref(V, i->d, EX_T1);
      if (x.v < 0 || !(t = item(R, stidx("t2_room_%d", i->k + 1)))) return 0;
      R->exits[x.v].room = NEEDROOM(V->calltop + LUA_MINSTACK - F->off,
                                    i->k - F->depth + 1);
      t->a = SLOTS(V->calltop + LUA_MINSTACK); t->x0 = x;
      return 1;
    }
    case VO_BELOW:
      if ((b = vireg(V, i->b, ISCR)) < 0 || (a = vireg(V, i->a, b == ISCR ? 7 : ISCR)) < 0 ||
          !(t = item(R, stidx("tm_vbelow_%d_%d", a, b)))) return 0;
      t->a = (uint32_t)i->k; break;
    case VO_FIT:
      if (i->b ? (a = vfreg(V, i->a, 7)) < 0 || (b = vireg(V, i->b, ISCR)) < 0 ||
                 !(t = item(R, stidx("tm_vfitf_%d_%d", a, b)))
               : (a = vireg(V, i->a, ISCR)) < 0 ||
                 !(t = item(R, stidx("tm_vfiti_%d", a)))) return 0;
      break;
    case VO_NZ:
      if ((a = vireg(V, i->a, ISCR)) < 0 ||
          !(t = item(R, stidx("t2_idivchk_%d", a)))) return 0;
      break;
    case VO_IS: case VO_GE: {
      const char *cc = i->op == VO_GE ? "lt" : i->k ? "eq" : "neq";
      if (ISK(i->a)) ok = (b = vireg(V, i->b, ISCR)) >= 0 &&
                          kitem(R, stidx("t2_icmp_%s_k_%d", cc, b), pooli(R, KINT(i->a)));
      else if ((a = vireg(V, i->a, ISCR)) < 0) return 0;
      else if (ISK(i->b)) ok = kitem(R, stidx("t2_icmp_%s_%d_k", cc, a), pooli(R, KINT(i->b)));
      else ok = (b = vireg(V, i->b, a == ISCR ? 7 : ISCR)) >= 0 &&
                newitem(R, stidx("t2_icmp_%s_%d_%d", cc, a, b)) >= 0;
      if (ok) R->items[R->nitems - 1].target = vcheckref(V, i);
      return ok;
    }
    case VO_LEADS:
      if (!(t = vleads(V, i))) return 0;
      break;
    case VO_UPS: case VO_NUPS:
      if ((a = vireg(V, i->a, ISCR)) < 0 ||
          !(t = item(R, stidx(i->op == VO_UPS ? "tm_vups_%d" : "tm_vnups_%d", a))))
        return 0;
      t->rb = SLOTS(i->op == VO_UPS ? i->k : V->fr[0].sc->p->maxstacksize); break;
    case VO_SELF:
      if ((a = vireg(V, i->a, ISCR)) < 0 || !(t = item(R, stidx("tm_vself_%d", a)))) return 0;
      break;
    case VO_FROOM: return vroom(V, V->er[V->bl[i->block].era].depth, i->d);
    case VO_ANY: return 1;
    case VO_PUT: return vtoslot(V, i->a, i->k);
    case VO_COPY:
      if (i->a) {
        if ((a = vireg(V, i->a, ISCR)) < 0 || !movereg(R, TY_INT, ISCR, a) ||
            (d = slotitem(R, JIT_ST_tm_vgetn_5, V->top + (i->k & 0xff))) < 0) return 0;
        R->items[d].a = i->d ? (uint32_t)offsetof(Node, u.key_val) : 0;
        R->items[d].ko = i->d ? (uint32_t)offsetof(Node, u.key_tt) :
                                (uint32_t)offsetof(TValue, tt_);
        return 1;
      }
      if ((d = slotitem(R, JIT_ST_MOVE, i->k & VSPARE ? V->top + (i->k & 0xff) : i->k)) < 0)
        return 0;
      R->items[d].rb = SLOTS(i->d == VSPARE ? V->top : i->d);
      return 1;
    case VO_T1: {
      const VBlock *B = &V->bl[i->block];
      return vt1code(V, i->k, B->term == VT_T1 ? B->succ[1] : -1, i->c, i->ty,
                     (const Proto *)V->ex[r]);
    }
    default: return fail(R, "v:operation");
  }
  if (!ok) return 0;
  if (t && VISCHK(i->op)) t->x0 = vcheckref(V, i);
  if (mem) return vput(V, r, d);
  return 1;
}

/* the values of block 'to' that depend on the way: all at once, from 'b' */
static int vmoves (VC *V, int b, int to) {
  TR *R = V->R;
  struct { VR v, src; int to, from; } m[2 * VNAMES];
  int n = 0, k, j, d, f, way = V->bl[to].pred[0] != b;
  VR r;
#define PLACE(r)	/* a register, a float one, a slot; or -1: a constant */  \
	(ISK(r) ? -1 : !VHASREG(r) ? 63 - V->loc[r] : V->loc[r] + (VISFLT(r) ? 32 : 0))
#define PLACETY(p)	((p) >= 32 ? TY_FLT : TY_INT)
  for (r = V->bl[to].phi; r; r = VI(r)->next) {
    VR s = way ? VI(r)->b : VI(r)->a;
    if (V->need[r] < 2 || s == r || s == 0 || PLACE(s) == PLACE(r)) continue;
    if (n == 2 * VNAMES) return fail(R, "v:moves");
    m[n].v = r; m[n].src = s; m[n].to = PLACE(r); m[n++].from = PLACE(s);
  }
  while (n > 0) {
    for (k = 0; k < n; k++) {  /* one whose place no other needs */
      for (j = 0; j < n; j++)
        if (j != k && m[j].from == m[k].to) break;
      if (j == n) break;
    }
    if (k == n) {  /* only circles: one of registers before one of slots alone */
      for (k = n - 1; k > 0 && m[k].to >= 64; k--) ;
      d = m[k].to;
      for (j = 0; m[j].from != d; j++) ;
      f = VISFLT(m[j].src);  /* what is there goes to a scratch register */
      if (d >= 64) {
        if (slotitem(R, f ? JIT_ST_t2_lmf_7 : JIT_ST_t2_lmi_5, d - 64) < 0) return 0;
      }
      else if (!movereg(R, PLACETY(d), f ? 7 : ISCR, d & 31)) return 0;
      for (j = 0; j < n; j++)
        if (m[j].from == d) m[j].from = f ? 32 + 7 : ISCR;
    }
    d = m[k].from;
    f = VISFLT(m[k].v);
    if (m[k].to < 64) {
      int reg = m[k].to & 31;
      if (d >= 0 && d < 64) { if (!movereg(R, PLACETY(d), reg, d & 31)) return 0; }
      else if ((f ? vfreg(V, m[k].src, reg) : vireg(V, m[k].src, reg)) < 0) return 0;
    }
    else if (d >= 64) {
      Item *t = item(R, f ? JIT_ST_t2_movemem_f : JIT_ST_t2_movemem_i);
      if (t == NULL) return 0;
      t->ra = SLOTS(m[k].to - 64); t->rb = SLOTS(d - 64);
    }
    else {
      if (d < 0) {  /* (no circle is open yet, as each is closed before the next) */
        d = f ? 32 + 7 : ISCR;
        if ((f ? vfreg(V, m[k].src, 7) : vireg(V, m[k].src, ISCR)) < 0) return 0;
      }
      if (!vputslot(V, PLACETY(d), d & 31, m[k].to - 64, V->bl[to].era)) return 0;
    }
    m[k] = m[--n];
  }
  return 1;
}

/* may the moves to the next turn, from 'b', come before the test for the end? */
static int vearly (VC *V, int b, int to) {
  int p = V->bpos[b];
  VR r, u;
  for (r = V->bl[to].phi; r; r = VI(r)->next) {
    if (V->need[r] < 2 || VI(r)->b == 0 || VI(r)->b == r ||
        V->loc[VI(r)->b] == V->loc[r]) continue;
    for (u = 1; u < V->n; u++)
      if (V->loc[u] == V->loc[r] && VISFLT(u) == VISFLT(r) && V->pos[u] < p &&
          V->end[u] > p) return 0;
  }
  return 1;
}

/* the comparison 'i' at the end of 'B' */
static int vcmpcode (VC *V, const VBlock *B, const VIns *i) {
  static const char *const names[] = {"nlt", "nle", "neq", "lt", "le", "eq"};
  TR *R = V->R;
  const char *c = names[i->k + 3 * B->likely];
  int a, b, it;
  if (VISFLT(i->a)) {
    if ((a = vfreg(V, i->a, 7)) < 0 || !movereg(R, TY_FLT, 7, a)) return 0;
    if (ISK(i->b)) it = kitem(R, stidx("t2_fcmp_%s_7_k", c), poolf(R, knum(V, i->b)));
    else if (VHASREG(i->b)) it = newitem(R, stidx("t2_fcmp_%s_7_%d", c, V->loc[i->b])) >= 0;
    else it = slotitem(R, stidx("t2_fcmp_%s_7_m", c), -1 - V->loc[i->b]) >= 0;
  }
  else if (ISK(i->a)) {
    if ((b = vireg(V, i->b, ISCR)) < 0) return 0;
    it = kitem(R, stidx("t2_icmp_%s_k_%d", c, b), pooli(R, KINT(i->a)));
  }
  else {
    if ((a = vireg(V, i->a, ISCR)) < 0) return 0;
    if (ISK(i->b)) it = kitem(R, stidx("t2_icmp_%s_%d_k", c, a), pooli(R, KINT(i->b)));
    else {
      if ((b = vireg(V, i->b, 7)) < 0) return 0;
      it = newitem(R, stidx("t2_icmp_%s_%d_%d", c, a, b)) >= 0;
    }
  }
  if (!it) return 0;
  R->items[R->nitems - 1].target = ref(K_STUB, B->succ[!B->likely]);
  return 1;
}

/* add 'k' to 'v' where it lives */
static int vstep (VC *V, VR v, int k) {
  TR *R = V->R;
  int d = V->loc[v], it = VHASREG(v) ? newitem(R, stidx("t2_iop_add_%d_%d_k", d, d)) :
                          slotitem(R, JIT_ST_t2_iincm, -1 - d);
  if (it < 0) return 0;
  R->items[it].a = (uint32_t)k;
  return 1;
}

/* the check that block 'B' ends with, together with the load of the boolean that it
   is about and the comparison of that; that load, if the check is elsewhere; or 0 */
static VR vtested (VC *V, const VBlock *B) {
  const VIns *c = VI(B->last), *i, *j;
  VR r, tag = 0, load = 0;
  if (B->term != VT_CMP || c->k != VC_EQ || !ISK(c->b) || VI(c->a)->op != VO_LOAD ||
      VI(c->a)->ty != TY_BOOL || V->end[c->a] > V->pos[B->last]) return 0;
  for (r = B->first; r != B->last; r = VI(r)->next)
    if (V->need[r] >= 2 && VI(r)->op != VO_NOP) { tag = load; load = r; }
  i = VI(load); j = VI(tag);
  if (load != c->a) return 0;
  return tag && j->op == VO_TAG && j->a == i->a && j->b == i->b && j->k == i->k ? tag : load;
}

/* block 'b'; '*next': the one that comes after it */
static int vblockcode (VC *V, int b, int *next) {
  TR *R = V->R;
  VBlock *B = &V->bl[b];
  int to = B->succ[0], it;
  Item *t;
  VR r, tested = vtested(V, B);
  *next = -1;
  R->stubs[b].item = R->nitems;
  if (V->er[B->era].block == b && V->er[B->era].call &&
      !vroom(V, 0, V->er[B->era].snap)) return 0;
  if (V->er[B->era].block == b && !luaJ_mutated("t2.val.bare") && !vbare(V, B->era)) return 0;
  for (r = B->first; r && r != tested; r = VI(r)->next)
    if (V->need[r] >= 2 && VI(r)->op < VO_CMP &&
        VI(r)->op != VO_NOP && !vinscode(V, r)) return 0;
  switch (B->term) {
    case VT_EXIT: {
      const VSnap *s = &V->sn[B->snap];
      return jump(R, B->kind != EX_GUARD ? vexitref(V, B->snap, B->kind) :
                     vwhyref(V, B->snap, vwaykey(V, s->f, s->pc)));
    }
    case VT_T1: *next = to; return 1;
    case VT_LAST: return 1;
    case VT_CMP:
      *next = B->succ[B->likely];
      if (tested) {
        const VIns *i = VI(tested);
        char n[2];
        int a, is = KINT(VI(B->last)->b) == B->likely;
        if (!vplace(V, i->a, i->b, &a, n) ||
            !(t = item(R, stidx(i->op == VO_TAG ? "tm_vtstb_%c_%s_%d" : "tm_vtstc_%c_%s_%d",
                                is ? 'y' : 'n', n, a)))) return 0;
        t->a = (uint32_t)i->k;
        if (i->op == VO_TAG) t->x0 = vcheckref(V, i);
        t->target = ref(K_STUB, B->succ[!B->likely]);
        return 1;
      }
      return vcmpcode(V, B, VI(B->last));
    case VT_LOOP: {
      const VIns *i = VI(B->last);
      int early = vearly(V, b, to);
      if (!exititem(R, newitem(R, JIT_ST_t2_poll), vexitref(V, B->snap, EX_INTERP)) ||
          (early && !vmoves(V, b, to))) return 0;
      if (VHASREG(i->a) && i->b && VHASREG(i->b)) {
        if (!(t = item(R, stidx("tm_vloop_%d_%d", V->loc[i->a], V->loc[i->b])))) return 0;
        t->a = (uint32_t)i->k;
      }
      else {
        if ((i->b && !vstep(V, i->b, i->k)) ||
            (VHASREG(i->a) ? newitem(R, stidx("tm_vcount_%d", V->loc[i->a])) :
             slotitem(R, JIT_ST_tm_vcount_m, -1 - V->loc[i->a])) < 0) return 0;
        t = &R->items[R->nitems - 1];
      }
      t->target = ref(K_STUB, early ? to : V->nb + V->bl[to].loop);
      *next = B->succ[1];
      return 1;
    }
    default:
      if (to > b) {
        if (!vmoves(V, b, to)) return 0;
        if (R->stubs[to].item >= 0) return jump(R, ref(K_STUB, to));
        *next = to;
        return 1;
      }
      if ((it = newitem(R, JIT_ST_t2_poll)) < 0 || !vmoves(V, b, to)) return 0;
      if (it == R->nitems - 1) {  /* (the jump back is part of it) */
        R->items[it].st = JIT_ST_t2_pollj; R->items[it].target = ref(K_STUB, to);
        return jump(R, vexitref(V, B->snap, EX_INTERP));
      }
      R->items[it].x0 = vexitref(V, B->snap, EX_INTERP);
      return jump(R, ref(K_STUB, to));
  }
}

static int vcode (VC *V) {
  TR *R = V->R;
  int b, k, next = 0, all = V->nb + V->nl + 1;
  R->mode = M_EMIT;
  R->role = R->pop = 0; R->pc = R->h;
  R->nitems = R->nexits = R->nstubs = R->npool = 0;
  while (R->nstubs < all) {
    GROW(R, R->stubs, R->nstubs, R->maxstubs, Stub, 0)
    memset(&R->stubs[R->nstubs], 0, sizeof(Stub));
    R->stubs[R->nstubs++].item = -1;
  }
  if ((b = newitem(R, JIT_ST_t2_count)) < 0) return 0;
  R->items[b].pc1 = ADDR(&R->r->nentry);
  if (!vroom(V, 0, 1)) return 0;
  for (k = 0; k < V->nb; ) {  /* the likely way first */
    if (next < 0 || R->stubs[next].item >= 0) {
      if (R->stubs[k].item >= 0 || (V->bl[k].np == 0 && k > 0)) { k++; continue; }
      next = k; R->role = 1;
    }
    b = next;
    if (!vblockcode(V, b, &next)) return 0;
    if (next >= 0 && R->stubs[next].item >= 0 && !jump(R, ref(K_STUB, next))) return 0;
  }
  for (k = 1; k <= V->nl; k++) {
    const VLoop *L = &V->lp[k];
    const VIns *i;
    int back = 0;
    VR r;
    R->stubs[V->nb + k].item = R->nitems;
    if (L->a < 0 || !L->last || vearly(V, L->last, L->first)) continue;
    i = VI(V->bl[L->last].last);  /* (it has stepped the index) */
    for (r = V->bl[L->first].phi; r; r = VI(r)->next)
      if (i->b && V->need[r] >= 2 && VI(r)->b == i->b && !luaJ_mutated("t2.val.index")) back = i->k;
    if ((back && !vstep(V, i->b, -back)) || !vmoves(V, L->last, L->first) ||
        (back && !vstep(V, i->b, back)) || !jump(R, ref(K_STUB, L->first))) return 0;
  }
  for (k = 0; k < all; k++) {  /* jumps to jumps */
    Stub *s = &R->stubs[k];
    int turns = 0;
    while (s->item >= 0 && s->item < R->nitems && R->items[s->item].st == JIT_ST_t2_jmp &&
           R->items[s->item].target.kind == K_STUB && turns++ < 20)
      s->item = R->stubs[R->items[s->item].target.v].item;
  }
  for (k = 0; k < R->nitems; k++) {
    Ref *t = &R->items[k].target;
    if (t->kind == K_STUB && R->items[R->stubs[t->v].item].st == JIT_ST_t2_jmp)
      *t = R->items[R->stubs[t->v].item].target;
  }
  R->role = 2;
  for (k = 0; k < R->nexits; k++) {
    Exit x = R->exits[k];
    if (!vexitcode(V, &x)) return 0;
    R->exits[k].item = x.item;
  }
  return R->why == NULL;
}

#if defined(VDUMP)
static void vdump (VC *V) {
  static const char *const N[] = {
    "nop", "k", "obj", "slot", "slotn", "slotv", "slotis", "slota", "sloti", "phi", "add", "sub",
    "mul", "div", "mod", "idiv", "band", "bor", "bxor", "shl", "shr", "neg", "i2f",
    "lib", "byte", "rand", "num", "opt", "none", "some", "any", "anyeq", "last", "upv", "ptr", "fun",
    "fix", "len", "libx", "find", "same", "atis", "fast", "arg", "run", "nextk", "next", "node", "itemn", "geta", "get",
    "set", "tmpi", "itemt", "load", "store", "stag", "barr", "putnum", "new", "bound",
    "tag", "attag", "all", "lid", "key", "nopairs", "room", "nz", "ge", "below", "fit", "grow", "tmp", "tmpis",
    "ups", "nups", "self", "froom", "leads", "is", "item", "ccalls", "nodue", "closed",
    "put", "copy", "t1", "verify", "cmp", "loop", "max"};
  int b, j, ph; VR r;
  for (b = 0; b < V->nb; b++) {
    VBlock *B = &V->bl[b];
    fprintf(stderr, "B%d era %d idom %d loop %d pred %d %d end %d\n", b, B->era, B->idom, B->loop, B->pred[0], B->pred[1], V->bpos[b]);
    for (ph = 0; ph < 2; ph++)
      for (r = ph ? B->first : B->phi; r; r = VI(r)->next) {
        const VIns *i = VI(r);
        if (V->need[r] == 0) continue;
        fprintf(stderr, "  %3d..%-3d %4d %c%-6s", V->pos[r], V->end[r], r, V->need[r] < 2 ? '?' : ' ', N[i->op]);
        for (j = 0; j < 3; j++) { VR o = j == 0 ? i->a : j == 1 ? i->b : i->c;
          if (o == 0) fprintf(stderr, " -");
          else if (ISK(o)) { if (VI(o)->ty == TY_FLT) fprintf(stderr, " %g", knum(V, o));
            else fprintf(stderr, " #%lld", (long long)KINT(o)); }
          else fprintf(stderr, " v%d", o); }
        fprintf(stderr, " k=%d d=%d ty=%d ver=%d", i->k, i->d, i->ty, i->ver);
        if (V->loc[r] != VNOLOC) fprintf(stderr, V->loc[r] >= 0 ? "  -> r%d" : "  -> m%d", V->loc[r] >= 0 ? V->loc[r] : -1 - V->loc[r]);
        fprintf(stderr, " w%u\n", V->w[r]);
      }
    fprintf(stderr, "  term %d -> %d %d snap %d\n", B->term, B->succ[0], B->succ[1], B->snap);
  }
  for (b = 1; b < V->nsn; b++) {
    fprintf(stderr, "snap %d pc %d:", b, V->sn[b].pc + 1);
    for (j = 0; j < V->sn[b].n; j++) fprintf(stderr, " R%d=v%d", V->se[V->sn[b].at + j].s, V->se[V->sn[b].at + j].v);
    fprintf(stderr, "\n");
  }
}
#endif

#if defined(LUAJ_T2CHECK)
#include "ljit_r_vck.h"
#endif

/* the whole region: its code, or NULL: for the other compiler */
static unsigned char *vregion (TR *R) {
  static int off = -1, all;
  VC *V;
  VFrame *F;
  unsigned char *code;
  int s;
  if (off < 0) {
    const char *e = getenv("LUA_JIT_VAL");
    off = (e != NULL && *e == '0');
    all = (e != NULL && *e >= '2') + (e != NULL && *e == '3');  /* (with VO_T1; 3:
                                                     and no other compiler) */
  }
  R->only = all > 1;
#if defined(VDUMP)
  for (s = 0; getenv("VDUMP") && s < R->v->nfb; s++) {
    const TRFb *f = &R->v->fb[s];
    if (f->ty == FB_OWN && !((uintptr_t)f->key & (OWN_SLOT | OWN_WAY | OWN_ANY)))
      fprintf(stderr, "fact: op %d tag %d here %x\n",
              GET_OPCODE(*(const Instruction *)f->key), f->nc, f->here);
    else fprintf(stderr, "fact: key %llx tag %d here %x\n",
                 (unsigned long long)(uintptr_t)f->key, f->nc, f->here);
  }
#endif
  for (s = 0; s < R->v->nfb; s++)
    if ((R->v->fb[s].ty != FB_CALLEE && vnolearn(&R->v->fb[s]) &&
         (all == 0 || R->v->fb[s].ty != FB_OWN)) || s >= VMAXFACTS)
      { R->why = "v:facts"; return NULL; }
  if (off || (V = (VC *)tmem(R, sizeof(VC))) == NULL) return NULL;
  V->R = R; F = &V->fr[0]; V->allt1 = all;
  V->top = R->p->maxstacksize; V->nfr = 1; V->alias = aliases(R);
  F->parent = F->back = -1; F->code = R->p->code; F->cl = R->cl;
  s = R->e + (VISCMP(GET_OPCODE(R->code[R->e])));  /* (with its jump) */
  if (!(F->sc = vscan(V, R->p, R->h, s)) ||
      !(F->seen = (VSeen *)tmem(R, (size_t)(s - R->h + 1) * sizeof(VSeen))) ||
      !(V->t1 = (unsigned char *)tmem(R, (size_t)(s - R->h + 1)))) return NULL;
  for (s = R->h; s <= F->sc->e; s++) {
    uint64_t d = vsets(F->code[s]);
    OpCode op = GET_OPCODE(F->code[s]);
    if (op == OP_CLOSURE) V->alias = 2;
    if (all && VNEEDST1(op)) vsett1(V, s, 1);
    V->written |= GET_OPCODE(F->code[s]) == OP_CALL ? VFROM(GETARG_A(F->code[s])) : d;
  }
  V->ity = (unsigned char *)tmemraw(R, VMAXIR);
  V->ob = (VOb *)tmemraw(R, VMAXOB * sizeof(VOb));
  V->ir = (VIns *)tmemraw(R, VMAXIR * sizeof(VIns));
  V->ex = (void **)tmemraw(R, VMAXIR * sizeof(void *));
  V->kv = (uint64_t *)tmemraw(R, VMAXIR * sizeof(uint64_t));
  V->bl = (VBlock *)tmemraw(R, VMAXBL * sizeof(VBlock));
  V->lp = (VLoop *)tmemraw(R, (VMAXLOOP + VMAXDEPTH + 1) * sizeof(VLoop));
  V->sn = (VSnap *)tmemraw(R, VMAXSN * sizeof(VSnap));
  V->se = (VSlot *)tmemraw(R, VMAXSE * sizeof(VSlot));
  V->er = (VEra *)tmemraw(R, VMAXER * sizeof(VEra));
  V->pend = (VPend *)tmemraw(R, VMAXPEND * sizeof(VPend));
  if (R->why) return NULL;
  if (vbuild(V) && vneeds(V) &&
#if defined(LUAJ_T2CHECK)
      vlint(V) &&
#endif
      vregs(V) &&
#if defined(VDUMP)
      (getenv("VDUMP") ? vdump(V) : (void)0, 1) &&
#endif
      vcode(V) && force(R)) {
    R->pc = R->h;
    for (s = 0; s < V->nsc; s++)  /* (the region lives as long as they do) */
      if (V->sc[s].p != R->p && V->sc[s].ctx == 0) {
        if (R->nctx >= TR_MAXCTX) { R->nctx = 1; return NULL; }
        R->ctx[R->nctx++].p = (Proto *)(uintptr_t)V->sc[s].p;
      }
#if defined(VDUMP)
    for (s = 0; getenv("VDUMP") && s < R->nitems && R->items[s].role < 2; s++) {
      Item *t = &R->items[s]; int q;
      for (q = 0; q < V->nb + V->nl; q++) if (R->stubs[q].item == s) fprintf(stderr, " B%d:", q);
      fprintf(stderr, " %d %s a=%d", s, luaJ_stencilname(t->st), (int)t->a);
      if (t->target.kind) fprintf(stderr, " -> %c%d", "NnBXIA"[t->target.kind], t->target.v);
      if (t->x0.kind) fprintf(stderr, " x%d", t->x0.v);
      fprintf(stderr, "\n");
    }
#endif
    if ((code = finish(R)) != NULL) return code;
    R->nctx = 1;
  }
  return NULL;
}

/* }====================================================== */
