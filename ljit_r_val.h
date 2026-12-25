/*
** $Id: ljit_r_val.h $
** Copy-and-patch JIT, tier 2: the value compiler (included by ljit_r_tr.c)
** See Copyright Notice in lua.h
**
** A second optimizer for regions of numbers, arrays and fields that call
** nothing and make no tables; all others, and those where one of its checks
** failed, get the one of ljit_r_tr.c.
**
** The data: one flat table 'ir' of numbered values, checks and stores.  Each has
** an operation, a type and operands, which are numbers of others.  A slot of Lua
** is only a name: the state maps it to the number of its value.
** The algorithm: 'vscan' looks at the bytecode (loops, what they write, what is
** read later).  'vbuild' goes over it once and makes each value by 'vemit', which
** folds it, finds an equal one that was made before, or else puts it before the
** outermost loop that changes nothing of it.  'vneeds' goes back over the table:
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
#define VSLOTS	60	/* of a frame */
#define VNAMES	124	/* and what else has a value that changes */
#define VMAXPEND	100
#define VMAXSN	400
#define VMAXSE	6000
#define VDEAD	0xffff	/* a slot that is not read any more */
#define VLAZY	0x8000	/* | loop: its value there, not asked for yet */
#define FB_OWN	17	/* a check of this compiler failed */

/* types of values, after TY_INT, TY_FLT and TY_TAB: an integer or a float (VO_NUM); a
   pointer or, of a boolean, 0 or 1 in an integer register; nil is nowhere */
enum { TY_MIX = 4, TY_STR, TY_FN, TY_CFN, TY_CCL, TY_UD, TY_LUD, TY_TH, TY_BOOL, TY_NIL };
/* their tags; those from VEITHER on: with bit 4, which both variants may have */
static const unsigned char vtags[] = {0, LUA_VNUMINT, LUA_VNUMFLT, ctb(LUA_VTABLE), 0,
  ctb(LUA_VLNGSTR), ctb(LUA_VLCL), LUA_VLCF, ctb(LUA_VCCL), ctb(LUA_VUSERDATA),
  LUA_VLIGHTUSERDATA, ctb(LUA_VTHREAD), LUA_VTRUE, LUA_VEMPTY};
#define VEITHER(ty)	((ty) == TY_STR || (ty) >= TY_BOOL)

enum { VO_NOP, VO_K, VO_SLOT, VO_PHI,
  VO_ADD, VO_SUB, VO_MUL, VO_DIV, VO_MOD, VO_IDIV, VO_BAND, VO_BOR, VO_BXOR,
  VO_SHL, VO_SHR, VO_NEG, VO_I2F,
  VO_LIB,    /* row k of 'vlib' of a and b */
  VO_NUM,    /* the number a, a float, which stands for an integer if b is 1 (no
                code: exits store it, the rest uses a) */
  VO_LAST,   /* a + b after the loop with index a, which has made its last step */
  VO_UPV,    /* the address of upvalue k */
  VO_PTR,    /* the pointer at a + k, which stays the same */
  VO_LEN,    /* of table a (a check, too) */
  VO_LIBX,   /* as VO_LIB, but it may refuse (a check, too) */
  VO_RUN,    /* how many items from b + 1 on have type k, up to where 'ipairs'
                ends (a check, too: that it ends there) */
  VO_LOAD,   /* of memory at a + 8 * c + k, where c is -b */
  VO_STORE,  /* c := memory at a + 8 * d + k, where d is -b */
  VO_BOUND,  /* b + k is an index of the array of table a (from 0) */
  VO_TAG,    /* the byte at a + b + k is the tag of type 'ty' */
  VO_ALL,    /* items b + k and so on, c more, have type 'ty';
                k: VALLK */
  VO_LID,    /* table a has layout k */
  VO_KEY,    /* table a has the string b at the place k ('Jcs.nc') */
  VO_ROOM,   /* a C function may be called whose arguments end before slot k */
  VO_NZ,     /* a is neither 0 nor -1 */
  VO_NN,     /* a is not negative */
  VO_FIT,    /* a and b + 1 for each b nearer to 0 are the same as floats: -2^53 ..
                2^53 for an integer, less for a float */
  VO_IS,     /* a is the constant b */
  VO_ITEM,   /* item b of table a is what slot k had at the entry */
  VO_CCALLS, /* a C function may be called */
  VO_CLOSED, /* no variable from slot k on is an upvalue or to be closed */
  VO_CMP,    /* a and b by the condition k: where the block goes */
  VO_LOOP,   /* count a, index b, step k: the end of a turn */
  VO_MAX };
#define VHASVAL(op)	((op) == VO_LEN || (op) == VO_LIBX || (op) == VO_RUN)  /* (of the checks) */
#define VISCHK(op)  (((op) >= VO_BOUND && (op) <= VO_CLOSED) || VHASVAL(op))
enum { VC_LT, VC_LE, VC_EQ };
enum { VT_FALL, VT_CMP, VT_LOOP, VT_EXIT };

typedef struct VIns {
  unsigned char op, ty;
  VR a, b, c, d;       /* operands; d of a check: its exit ('VSnap') */
  VR ver;              /* of what depends on memory: the store or marker before it */
  VR prev, next;       /* one with this operation; in its block */
  VR block;
  int k;
} VIns;

typedef struct VBlock {
  VR idom, loop, depth, deep;  /* depth: of idom; deep: of loops */
  VR phi, last, first; /* its instructions */
  VR snap;             /* of what is put here later; VT_EXIT: its exit */
  VR store, before, osnap;  /* its first store, what is before it, and the exit
                               that is good there */
  VR succ[2], pred[2];
  unsigned char term, kind;  /* kind: of the exit */
  unsigned char np, likely;  /* number of 'pred'; which of 'succ' comes next */
} VBlock;

typedef struct VState {
  VR s[VNAMES], v[64]; /* values of names; versions of kinds of memory */
  VR block, snap;      /* snap: an exit that is good from here on, or 0 */
} VState;

typedef struct VLoop {
  int head, end, a;    /* pcs; a: of a counted loop: its slots, else -1 */
  int run;             /* over 'ipairs': the type of the items, else 0 */
  int left;            /* it may end before the last turn */
  VR pre, first, last, outer;  /* blocks */
  VR iv, cnt, init, count, tab;  /* tab: over 'ipairs': the table */
  int step;
  uint64_t set, kill;
  VState in;
  VR phiof[VNAMES];
  unsigned char slots[VNAMES]; int nphi;
  int n, nb, nsn, nse, nk, npend;  /* the table's size before it */
} VLoop;

typedef struct VSnap { int pc, at, n; int x; } VSnap;
typedef struct VSlot { VR s, v; } VSlot;
typedef struct VPend { int pc, cold; VState st; } VPend;

typedef struct VC {
  TR *R;
  VIns *ir; int n;
  void **ex;           /* [n] of a pointer: the object that was seen there */
  uint64_t *kv; int nk;  /* constants */
  VBlock *bl; int nb;
  VLoop *lp; int nl;
  VSnap *sn; int nsn;
  VSlot *se; int nse;
  VPend *pend; int npend;
  uint64_t *live, *set, *kill;  /* [pc]; the latter two: of the loop from here */
  int nn;              /* names: first the frame's slots, which the masks have */
  uint64_t *num;       /* [pc] and its slots that are phis of type TY_MIX */
  int e;               /* the last instruction */
  int *lend;           /* [pc] the last instruction of the loop from here */
  VR *runs;            /* [pc] of a loop over 'ipairs': its count, and the type */
  unsigned char *runty;  /* of the items */
  unsigned char *peel; /* [pc] its first turn: 1: is being compiled, 2: was */
  VR chain[VO_MAX], slotv[VNAMES];
  VState st; int dead;
  int cur, floor, at;  /* the loop; see 'vemit' */
  uint64_t tonum;      /* see 'vclose' */
  uint64_t written;    /* slots */
  int calltop;         /* where the arguments of all calls end */
  /* what follows is [n], and used by 'vneeds' and 'vregs' */
  unsigned char *need; /* 1: only in exits; 2: in the code */
  int *pos, *end;      /* where it is made, and used last */
  int *turn;           /* where a turn of its loop uses it last (of a phi) */
  int *bpos;           /* [nb] the end of a block */
  unsigned *w;         /* how often it is used */
  VR *hint;            /* a value that would like the same register */
  short *loc;          /* its register, or the slot in memory -1 - loc, or none */
  int nspill, few;     /* few: register 7 (2: and 6) is for values in memory */
} VC;

#define VI(r)	(&V->ir[r])
#define ISK(r)	(V->ir[r].op == VO_K)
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

/* is name 's' in the mask 'm' of slots?  (Other names always are) */
#define VIN(m,s)	((s) >= V->R->p->maxstacksize || ((m) >> (s) & 1))

/* kinds of memory: items and upvalues (integers, floats, all else), fields by
   name, and the world: tags, addresses, sizes, layouts and metatables */
#define VK_ITEM(ty)	(((ty) > TY_FLT ? TY_TAB : (ty)) - 1)
#define VK_UPV(ty)	(3 + VK_ITEM(ty))
#define VK_WORLD	6
#define VK_FIELD(k)	(7 + (int)((k)->hash % 57))

/* the slots that the instruction at 'pc' sets.  (Loops over 'ipairs' are TFORPREP,
   after its call, TFORCALL and TFORLOOP) */
static uint64_t vsets (const TR *R, int pc) {
  Instruction i = R->code[pc];
  int a = GETARG_A(i);
  switch (GET_OPCODE(i)) {
    case OP_FORLOOP: case OP_FORPREP: return (uint64_t)7 << a;
    case OP_CALL:
      if (GET_OPCODE(R->code[pc + 1]) == OP_TFORPREP) return (uint64_t)15 << a;
      return VBIT(a);
    case OP_TFORPREP: return (uint64_t)3 << (a + 2);
    case OP_TFORCALL: return (uint64_t)3 << (a + 3);
    case OP_TFORLOOP: return 0;
    case OP_LOADNIL: return ((VBIT(GETARG_B(i)) << 1) - 1) << a;
    default: return testAMode(GET_OPCODE(i)) ? VBIT(a) : 0;
  }
}

/* the slot after the arguments of the call at 'pc' (one before it may give the
   last: always one, or else 'vcall' refuses it); or 0 */
static int vargend (const TR *R, int pc) {
  Instruction i = R->code[pc], p = R->code[pc > 0 ? pc - 1 : 0];
  if (GETARG_B(i) != 0) return GETARG_A(i) + GETARG_B(i);
  return pc > R->h && GET_OPCODE(p) == OP_CALL && GETARG_C(p) == 0 ? GETARG_A(p) + 1 : 0;
}

static uint64_t vuses (const TR *R, int pc) {
  Instruction i = R->code[pc];
  OpCode op = GET_OPCODE(i);
  int m = regargs(i);
  uint64_t u = 0;
  if (testAMode(op) && op != OP_FORLOOP && op != OP_FORPREP) m &= ~1;
  if (op == OP_RETURN1) return VBIT(GETARG_A(i));
  if (op == OP_RETURN)
    return (VBIT(GETARG_B(i) - 1) - 1) << GETARG_A(i);
  if (op == OP_FORPREP || op == OP_FORLOOP) return (uint64_t)7 << GETARG_A(i);
  if (op == OP_TFORPREP) return (uint64_t)15 << GETARG_A(i);
  if (op == OP_TFORCALL) return (uint64_t)11 << GETARG_A(i);
  if (op == OP_TFORLOOP || op == OP_CLOSE) return 0;
  if (op >= OP_LOADFALSE && op <= OP_LOADNIL) return 0;
  if (op == OP_JMP || op == OP_RETURN0 || op == OP_LOADI || op == OP_LOADF ||
      op == OP_LOADK || op == OP_GETUPVAL || op == OP_GETTABUP || op == OP_EXTRAARG)
    return 0;
  if (op >= OP_MMBIN && op <= OP_MMBINK) return 0;
  if (op == OP_CALL) return VBIT(vargend(R, pc)) - VBIT(GETARG_A(i));
  if (m & 1) u |= VBIT(GETARG_A(i));
  if (m & 2) u |= VBIT(GETARG_B(i));
  if (m & 4) u |= VBIT(GETARG_C(i));
  return u;
}

#define FORPREPTO(pc,i)	((pc) + GETARG_Bx(i) + 2)

/* the ways on from 'pc' */
static int vsuccs (const TR *R, int pc, int *t) {
  Instruction i = R->code[pc];
  OpCode op = GET_OPCODE(i);
  if (op >= OP_RETURN && op <= OP_RETURN1) return 0;
  t[0] = pc + 1;
  if (op == OP_JMP) { t[0] = pc + 1 + GETARG_sJ(i); return 1; }
  if (op == OP_TFORPREP) { t[0] = pc + 1 + GETARG_Bx(i); return 1; }
  if (op == OP_FORPREP) { t[1] = FORPREPTO(pc, i); return 2; }
  if (op == OP_FORLOOP || op == OP_TFORLOOP) { t[1] = pc + 1 - GETARG_Bx(i); return 2; }
  if (op >= OP_EQ && op <= OP_TESTSET) { t[1] = pc + 2; return 2; }
  if (op == OP_LFALSESKIP) t[0] = pc + 2;
  return 1;
}

/* the slots of the variables at 'pc', and those of a loop that ends there */
static uint64_t vlocals (const Proto *p, int pc) {
  OpCode op = GET_OPCODE(p->code[pc]);
  int k, n = 0;
  for (k = 0; k < p->sizelocvars && p->locvars[k].startpc <= pc; k++)
    n += p->locvars[k].endpc > pc;
  if ((op == OP_FORLOOP || op == OP_TFORCALL) && !luaJ_mutated("t2.val.loopout"))
    n = GETARG_A(p->code[pc]) + (op == OP_FORLOOP ? 3 : 4);
  return VBIT(n) - 1;
}

/* can the loop from 'pc' to 'e' be left in the middle? */
static int vleft (const TR *R, int pc, int e) {
  int h = pc, t[2], n;
  for (; pc < e; pc++) {
    if ((n = vsuccs(R, pc, t)) == 0) return 1;
    while (n-- > 0) if (t[n] < h || t[n] > e) return 1;
  }
  return 0;
}

static int vscan (VC *V) {
  TR *R = V->R;
  const Proto *p = R->p;
  int pc, j, n, again, loops = 0;
  V->e = R->e + (GET_OPCODE(R->code[R->e]) >= OP_EQ &&  /* (with its jump) */
                 GET_OPCODE(R->code[R->e]) <= OP_TESTSET);
  n = V->e - R->h + 1;
  if (p->maxstacksize > VSLOTS - 4 || p->sizelineinfo == 0 || p->sizelocvars == 0 ||
      n > 600) return fail(R, "v:size");
  V->live = (uint64_t *)tmem(R, (size_t)(n + 1) * 4 * sizeof(uint64_t));
  V->lend = (int *)tmem(R, (size_t)(n + 1) * (sizeof(int) + sizeof(VR) + 2));
  if (!V->live || !V->lend) return 0;
  V->set = V->live + n + 1; V->kill = V->set + n + 1;
  V->num = V->kill + n + 1;
  V->runs = (VR *)(V->lend + n + 1);
  V->peel = (unsigned char *)(V->runs + n + 1); V->runty = V->peel + n + 1;
#define L_(pc)	((pc) - R->h)
  for (pc = R->h; pc <= V->e; pc++) {
    Instruction i = R->code[pc];
    OpCode op = GET_OPCODE(i);
    int t[2];
    switch (op) {
      case OP_MOVE: case OP_LOADI: case OP_LOADF: case OP_GETTABLE: case OP_GETI:
      case OP_GETFIELD: case OP_SETTABLE: case OP_SETI: case OP_SETFIELD:
      case OP_ADDI: case OP_ADDK: case OP_SUBK: case OP_MULK: case OP_DIVK:
      case OP_MODK: case OP_IDIVK: case OP_BANDK: case OP_BORK: case OP_BXORK:
      case OP_SHRI: case OP_ADD: case OP_SUB: case OP_MUL: case OP_DIV: case OP_MOD:
      case OP_IDIV: case OP_BAND: case OP_BOR: case OP_BXOR: case OP_MMBIN:
      case OP_MMBINI: case OP_MMBINK: case OP_UNM: case OP_JMP: case OP_LT:
      case OP_LE: case OP_EQ: case OP_EQK: case OP_EQI: case OP_LTI: case OP_LEI:
      case OP_GTI: case OP_GEI: case OP_FORLOOP: case OP_FORPREP: case OP_RETURN0:
      case OP_RETURN1: case OP_LEN: case OP_POWK: case OP_POW: case OP_LOADFALSE:
      case OP_LOADTRUE: case OP_LFALSESKIP: case OP_LOADNIL: case OP_NOT: case OP_TEST:
      case OP_TESTSET: case OP_LOADK: case OP_CLOSE: break;
      case OP_CALL:
        if ((j = vargend(R, pc)) == 0) return fail(R, "v:arguments");
        if (j > V->calltop) V->calltop = j;
        break;
      case OP_TFORPREP:  /* only after the call of 'ipairs' */
        if (pc == R->h || GET_OPCODE(R->code[pc - 1]) != OP_CALL)
          return fail(R, "v:iterator");
        break;
      case OP_TFORCALL: case OP_TFORLOOP:
        if (GETARG_C(R->code[pc - (op == OP_TFORLOOP)]) > 2) return fail(R, "v:iterator");
        if ((j = GETARG_A(i) + 6) > V->calltop) V->calltop = j;
        break;
      case OP_RETURN:
        if (GETARG_B(i) == 0) return fail(R, "v:return");
        break;
      case OP_GETUPVAL: case OP_SETUPVAL: case OP_GETTABUP: case OP_SETTABUP:
        if (aliases(R)) return fail(R, "v:upvalues here");
        break;
      default: return fail(R, "v:instruction");
    }
    for (j = op == OP_FORPREP ? 0 : vsuccs(R, pc, t); j-- > 0; )
      if (t[j] <= pc) {
        if (t[j] < R->h || V->lend[L_(t[j])] != 0) return fail(R, "v:loops");
        V->lend[L_(t[j])] = pc; loops = 1;
      }
  }
  if (!loops) return fail(R, "v:no loop");
  /* what loops write; inner ones come later */
  for (pc = V->e; pc >= R->h; pc--) {
    int e = V->lend[L_(pc)];
    for (j = pc; e != 0 && j <= e; j++) {
      Instruction i = R->code[j];
      OpCode op = GET_OPCODE(i);
      if (V->lend[L_(j)] > e) return fail(R, "v:loops");
      if (j > pc && V->lend[L_(j)]) {
        V->set[L_(pc)] |= V->set[L_(j)]; V->kill[L_(pc)] |= V->kill[L_(j)];
        j = V->lend[L_(j)];
        if (GET_OPCODE(R->code[j]) != OP_FORLOOP) continue;
        i = R->code[j]; op = OP_FORLOOP;
      }
      V->set[L_(pc)] |= vsets(R, j);
      if (op == OP_SETTABLE || op == OP_SETI) V->kill[L_(pc)] |= 3;
      else if (op == OP_SETUPVAL) V->kill[L_(pc)] |= (uint64_t)3 << VK_UPV(1);
      else if (SETSFIELD(i))
        V->kill[L_(pc)] |= VBIT(VK_FIELD(tsvalue(&p->k[GETARG_B(i)])));
    }
  }
  for (pc = R->h; pc <= V->e; pc++) V->written |= vsets(R, pc);
  /* slots that are read later, or are variables that can be seen */
  for (pc = R->h; pc <= V->e + 1; pc++) V->live[L_(pc)] = vlocals(p, pc);
  do {
    again = 0;
    for (pc = V->e; pc >= R->h; pc--) {
      int t[2], m = vsuccs(R, pc, t);
      Instruction i = R->code[pc];
      OpCode op = GET_OPCODE(i);
      uint64_t u = 0, old = V->live[L_(pc)];
      for (j = 0; j < m; j++)
        if (t[j] >= R->h && t[j] <= V->e + 1) u |= V->live[L_(t[j])];
        else u |= vlocals(p, t[j]);  /* (loops are no parts of expressions) */
      if (op != OP_FORLOOP && op != OP_FORPREP && op != OP_TESTSET)
        u &= ~vsets(R, pc);
      u |= vuses(R, pc);
      if (m == 0) old = V->live[L_(pc)] = u;  /* (variables end here) */
      if (u & ~old) {
        V->live[L_(pc)] = u | old;
        again |= V->lend[L_(pc)] != 0;
      }
    }
  } while (again);
  return 1;
}

/* }====================================================== */


/*
** {======================================================
** The table
** =======================================================
*/

static int vdom (const VC *V, int a, int b) {
  while (V->bl[b].depth > V->bl[a].depth) b = V->bl[b].idom;
  return a == b;
}

static int newblock (VC *V, int idom) {
  VBlock *b = &V->bl[V->nb];
  if (V->nb >= VMAXBL - 1) { V->R->why = "v:blocks"; return 0; }
  memset(b, 0, sizeof(*b));
  b->idom = (VR)idom; b->loop = (VR)V->cur;
  b->depth = (VR)(V->nb > 0 ? V->bl[idom].depth + 1 : 0);
  return V->nb++;
}

static void vfall (VC *V, int b, int to) {
  V->bl[b].term = VT_FALL; V->bl[b].succ[0] = (VR)to;
  V->bl[to].pred[V->bl[to].np++] = (VR)b;
}

static VR append (VC *V, int op, int ty, int a, int b, int c, int k, int block) {
  VIns *i = &V->ir[V->n];
  if (V->n >= VMAXIR - 1) { V->R->why = "v:values"; return 1; }
  memset(i, 0, sizeof(*i));
  i->op = (unsigned char)op; i->ty = (unsigned char)ty;
  i->a = (VR)a; i->b = (VR)b; i->c = (VR)c; i->k = k; i->block = (VR)block;
  i->prev = V->chain[op]; V->chain[op] = (VR)V->n;
  V->ex[V->n] = NULL;
  if (op == VO_PHI) { i->next = V->bl[block].phi; V->bl[block].phi = (VR)V->n; }
  else if (op != VO_K) {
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

/* two numbers of either type meet at the start of a block: floats, and what says
   that they are integers */
static VR vphinum (VC *V, VR a, VR b, VR ta, VR tb, int blk) {
  if (a != b) a = append(V, VO_PHI, TY_FLT, a, b, 0, 0, blk);
  if (ta != tb) ta = append(V, VO_PHI, TY_INT, ta, tb, 0, 0, blk);
  return append(V, VO_NUM, TY_MIX, a, ta, 0, 0, blk);
}

/* the value of slot 's' in the state 'q'.  Those of a loop are made here, when
   they are asked for the first time */
static VR vrd (VC *V, VState *q, int s) {
  VR r = q->s[s];
  if (r == VDEAD) { V->R->why = "v:dead"; return 1; }
  if (r & VLAZY) {
    VLoop *L = &V->lp[r & 0xff];
    if (L->phiof[s] == 0) {
      VR in = vrd(V, &L->in, s), tag;
      if (VI(in)->ty == TY_MIX || (s < V->R->p->maxstacksize &&
                                     V->num[L->head - V->R->h] >> s & 1)) {
        in = vfloatof(V, in, &L->in, L->head, &tag);
        L->phiof[s] = vphinum(V, in, 0, tag, 0, L->first);
      }
      else L->phiof[s] = append(V, VO_PHI, VI(in)->ty, in, 0, 0, 0, L->first);
      V->ex[L->phiof[s]] = V->ex[in];
      L->slots[L->nphi++] = (unsigned char)s;
    }
    return L->phiof[s];
  }
  if (r != 0) return r;
  if (V->slotv[s] == 0) {
    const TValue *o = frameval(V->R, s);
    if (vtypeof(o) == 0) { V->R->why = "v:slot type"; return 1; }
    V->slotv[s] = append(V, VO_SLOT, vtypeof(o), 0, 0, 0, s, 0);
    VI(V->slotv[s])->d = 1;
    if (iscollectable(o) || ttislcf(o)) V->ex[V->slotv[s]] = val_(o).p;
  }
  return V->slotv[s];
}
#define RD(s)	vrd(V, &V->st, s)

/* an exit to 'pc' with the slots of 'q' */
#define VTAGOF	0x100	/* | slot: 1 if the float stored there before is an integer */
static VR vsnap (VC *V, int pc, VState *q) {
  int s, at = V->nse, n = V->nsn;
  uint64_t l = (pc >= V->R->h && pc <= V->e + 1) ?
               V->live[pc - V->R->h] : vlocals(V->R->p, pc);
  if (n >= VMAXSN - 1 || at >= VMAXSE - 2 * VNAMES) { V->R->why = "v:exits"; return 1; }
  for (s = 0; s < V->nn; s++) {
    VR r = q->s[s];
    if (!VIN(l, s) || r == 0) continue;
    if (r == VDEAD) {
      if (pc <= V->e) V->R->why = "v:dead";
      continue;
    }
    r = vrd(V, q, s);
    if (r == V->slotv[s]) continue;
    V->se[V->nse].s = (VR)s; V->se[V->nse++].v = VI(r)->ty == TY_MIX ? VI(r)->a : r;
    if (VI(r)->ty == TY_MIX) {
      V->se[V->nse].s = (VR)(VTAGOF | s); V->se[V->nse++].v = VI(r)->b;
    }
  }
  V->sn[n].pc = pc; V->sn[n].at = at; V->sn[n].n = V->nse - at; V->sn[n].x = -1;
  V->nsn++;
  return (VR)n;
}
static VR vsnapnow (VC *V) {
  if (V->st.snap == 0) V->st.snap = vsnap(V, V->R->pc, &V->st);
  return V->st.snap;
}

/* are the places of store 's' and of a load surely different?  (The same index,
   or the same kind of field, but another constant) */
static int vapart (const VIns *s, int b, int k) { return s->b == b && s->k != k; }

/* A value that is given by its operation and its operands: one that was made
   before, or a new one before the outermost loop that changes nothing of it;
   not before block 'floor', where a check is that it needs.  'mem': its kind of
   memory, or -1 (it never changes).  'at': the block where it is */
static VR vemit (VC *V, int op, int ty, int a, int b, int c, int k, int mem) {
  int blk = V->st.block, l = V->cur, isc = VISCHK(op);
  VR r, m = 0, snap = 0;
  VBlock *B = &V->bl[blk];
  if (V->R->why) return 1;
  if (mem >= 0) m = V->st.v[mem];
  for (;;) {
    for (r = V->chain[op]; r; r = VI(r)->prev) {
      const VIns *i = VI(r);
      if (i->a == a && i->b == b && i->k == k && i->ty == ty && i->c == c &&
          i->ver == m && vdom(V, i->block, blk)) {
        V->at = i->block; return r;
      }
    }
    if (mem < 0 || m == 0 || VI(m)->op != VO_STORE) break;
    if (VI(m)->a == a && VI(m)->b == b && VI(m)->k == k) {
      V->at = blk; return VI(m)->c;  /* what was stored there */
    }
    if (!vapart(VI(m), b, k)) break;
    m = VI(m)->ver;
  }
  for (; l; l = V->lp[l].outer) {
    int pre = V->lp[l].pre;
    if (!vdom(V, VI(a)->block, pre) || !vdom(V, VI(b)->block, pre) ||
        !vdom(V, VI(c)->block, pre) || !vdom(V, V->floor, pre) ||
        (op == VO_LEN && blk != V->lp[l].first &&  /* (it writes the table's hint) */
         !luaJ_mutated("t2.val.len")) ||
        (mem >= 0 && (V->lp[l].kill >> mem & 1))) break;
    blk = pre;
  }
#define EARLY(x)	(ISK(x) || VI(x)->block != blk || (x) < B->store)
  if (isc && blk == V->st.block && B->store && EARLY(a) && EARLY(b) && EARLY(c) &&
      EARLY(m)) {
    /* a check goes before the first store: then all share one exit.  (Not what that
       store or a later one made of the world: 'm') */
    VR last = B->last, *at = B->before ? &VI(B->before)->next : &B->first;
    r = append(V, op, ty, a, b, c, k, blk);
    VI(last)->next = 0; B->last = last;
    VI(r)->next = *at; *at = r; B->before = r;
    VI(r)->ver = m; VI(r)->d = B->osnap;
    V->at = blk;
    return r;
  }
  if (isc) snap = (blk == V->st.block) ? vsnapnow(V) : V->bl[blk].snap;
  r = append(V, op, ty, a, b, c, k, blk);
  VI(r)->ver = m; VI(r)->d = snap;
  V->at = blk;
  return r;
}
#define PURE(op,ty,a,b,k)	vemit(V, op, ty, a, b, 0, k, -1)
/* what is so as long as no table changes its layout, size, metatable or a tag */
#define WORLD(op,ty,a,b,k)	vemit(V, op, ty, a, b, 0, k, VK_WORLD)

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
  if (op == VO_MOD || op == VO_IDIV) {
    if (ISK(b) && KINT(b) <= 0) { V->R->why = "v:divisor"; return 1; }
    if (!ISK(b)) PURE(VO_NZ, 0, b, 0, 0);
  }
  else if (ISK(a) || (a < b && !ISK(b))) { VR t = a; a = b; b = t; }
  if (op == VO_MUL && ISK(b) && KINT(b) == 1) return a;
  return PURE(op, TY_INT, a, b, 0);
}

static VR vtoflt (VC *V, VR r) {
  if (VI(r)->ty == TY_FLT) return r;
  if (VI(r)->ty == TY_MIX) return VI(r)->a;
  if (ISK(r)) return vkflt(V, cast_num(KINT(r)));
  return PURE(VO_I2F, TY_FLT, r, 0, 0);
}

/* a number as a float of the same value, and in 'tag' if it is an integer.  A check
   for that goes to the end of the way 'q', which is at 'pc' */
static VR vfloatof (VC *V, VR r, VState *q, int pc, VR *tag) {
  VState st;
  int at = V->R->pc;
  if (VI(r)->ty == TY_MIX) *tag = VI(r)->b;
  else *tag = vkint(V, VI(r)->ty == TY_INT);
  if (VI(r)->ty != TY_INT) return vtoflt(V, r);
  if (ISK(r)) {
    if (!fitsf(KINT(r))) V->R->why = "v:types";
    return vtoflt(V, r);
  }
  st = V->st; V->st = *q; V->R->pc = pc;
  PURE(VO_FIT, TY_INT, r, 0, 0);
  r = vtoflt(V, r);
  *q = V->st; V->R->pc = at;
  if (q != &V->st) V->st = st;
  return r;
}

/* a number of either type is a float here (a check) */
static VR vonlyflt (VC *V, VR r) {
  if (VI(r)->ty != TY_MIX) return r;
  PURE(VO_IS, TY_INT, VI(r)->b, vkint(V, 0), 0);
  return VI(r)->a;
}

#define VL_MOD	0	/* rows of 'vlib' */
#define VL_POW	1

static VR varith (VC *V, int op, VR a, VR b) {
  if (!ISNUM(a) || !ISNUM(b)) { V->R->why = "v:operand"; return 1; }
  if (VI(a)->ty == TY_INT && VI(b)->ty == TY_INT && op != VO_DIV)
    return viarith(V, op, a, b);
  if (op > VO_IDIV) { V->R->why = "v:float operation"; return 1; }
  if (op != VO_DIV && VI(a)->ty != TY_FLT && VI(b)->ty != TY_FLT) {
    /* the result may be an integer: only where the float is the same number */
    VR ta, tb, f;
    if (op != VO_ADD && op != VO_SUB && !(op == VO_MUL && ISK(b) && KINT(b) > 0))
      return varith(V, op, vonlyflt(V, a), vonlyflt(V, b));
    a = vfloatof(V, a, &V->st, V->R->pc, &ta);
    b = vfloatof(V, b, &V->st, V->R->pc, &tb);
    f = varith(V, op, a, b);
    PURE(VO_FIT, TY_FLT, f, 0, 0);
    if (ISK(ta)) ta = tb;
    else if (!ISK(tb) && ta != tb) ta = viarith(V, VO_BAND, ta, tb);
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
static void vstore (VC *V, VR a, VR b, int k, VR v, int mem) {
  VR neg = b ? PURE(VO_NEG, TY_INT, b, 0, 0) : 0, r;
  VBlock *B = &V->bl[V->st.block];
  VR before = B->last;
  r = append(V, VO_STORE, VI(v)->ty, a, b, v, k, V->st.block);
  VI(r)->d = neg; VI(r)->ver = V->st.v[mem];
  if (B->store == 0) { B->store = r; B->before = before; B->osnap = V->st.snap; }
  V->st.v[mem] = r; V->st.snap = 0;
}

#define VALLK(k,step)	((step) * 256 + (k) + 127)	/* -127 <= k <= 128 */

/* the value of type 'ty' at a + 8 * -b + k, whose tag, at a + b + kt, was checked;
   'o': what was seen there */
static VR vtyped (VC *V, int ty, VR a, VR b, int k, int kt, int mem, const TValue *o) {
  VR r;
  if (ty == TY_NIL) return vkbits(V, TY_NIL, 0);
  r = vload(V, ty, a, b, ty == TY_BOOL ? kt : k, mem);
  if ((iscollectable(o) || ttislcf(o)) && V->ex[r] == NULL) V->ex[r] = val_(o).p;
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

/* the item b + k of table 't', with array 'arr', exists and has type 'ty'.
   'floor' is where that is known */
static int vitemchk (VC *V, VR t, VR arr, VR b, lua_Integer k, int ty) {
  VR inv;
  int sub, l = b ? vinduct(V, b, &inv, &sub) : 0, f;
  if (l && !VEITHER(ty) && vdom(V, VI(t)->block, V->lp[l].pre)) {  /* all of the loop at once */
    VLoop *L = &V->lp[l];
    int cur = V->cur;
    VState st = V->st;
    VR from;
    lua_Integer kf;
    if (L->run == ty && L->tab == t && inv == 0 && k == 0) return L->first;
    V->cur = L->outer; V->st.block = L->pre; V->st.snap = V->bl[L->pre].snap;
    from = inv == 0 ? L->init : viarith(V, sub > 0 ? VO_ADD : VO_SUB, inv, L->init);
    from = vbase(V, vaddk(V, from, k), &kf);
    if (kf > 128 || kf < -127) { from = vaddk(V, from, kf); kf = 0; }
    vemit(V, VO_ALL, ty, t, from, L->count, VALLK((int)kf, sub * L->step), VK_WORLD);
    V->cur = cur; V->st = st;
    return V->at;
  }
  WORLD(VO_BOUND, 0, t, b, (int)k - 1);
  f = V->at;
  V->floor = f;
  WORLD(VO_TAG, ty, arr, b, (int)(k - 1) + (int)sizeof(unsigned));
  V->floor = 0;
  return vdom(V, f, V->at) ? V->at : f;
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

#define ISTAB(r)	(VI(r)->ty == TY_TAB || fail(V->R, "v:no table"))

static VR vitem (VC *V, VR t, VR i, VR v) {
  TValue o;
  lua_Integer k;
  VR b, arr, r = 0;
  int ty;
  if (!ISTAB(t)) return 1;
  if (VI(i)->ty != TY_INT) { V->R->why = "v:key"; return 1; }
  b = vbase(V, i, &k);
  if (k > (1 << 27) || k < -(1 << 27) || (b == 0 && k <= 0)) {
    V->R->why = "v:index"; return 1;
  }
  ty = vseen(V, t, b ? 1 : k, &o);
  if (v) v = vonlyflt(V, v);
  if (ty == 0 || (v && VI(v)->ty != ty) || (v && ty > TY_FLT)) {
    V->R->why = "v:item type"; return 1;
  }
  arr = WORLD(VO_PTR, TY_TAB, t, 0, (int)offsetof(Table, array));
  V->floor = vitemchk(V, t, arr, b, k, ty);
  if (V->R->why) return 1;
  if (v) vstore(V, arr, b, (int)-k * 8, v, VK_ITEM(ty));
  else r = vtyped(V, ty, arr, b, (int)-k * 8, (int)(k - 1) + (int)sizeof(unsigned),
                  VK_ITEM(ty), &o);
  V->floor = 0;
  return r;
}

/* field 'key' of table 't': loaded, or 'v' is stored */
static VR vnamed (VC *V, VR t, const TString *key, VR v) {
  const TValue *o;
  uint32_t nc;
  int ty, off, id;
  VR node, r = 0;
  if (!ISTAB(t)) return 1;
  if (v) v = vonlyflt(V, v);
  if (V->ex[t] == NULL || (o = nodeof((Table *)V->ex[t], key, &nc)) == NULL ||
      (ty = vtypeof(o)) == 0 || (v && (VI(v)->ty != ty || ty > TY_FLT))) {
    V->R->why = "v:field"; return 1;
  }
  off = (int)(BARE(nc) >> 8);
  if ((id = luaJ_givelid(V->R->L, (Table *)V->ex[t])) != 0) WORLD(VO_LID, 0, t, 0, id);
  else  /* (a large table) */
    WORLD(VO_KEY, 0, t, vkbits(V, TY_STR, ADDR(key)), (int)BARE(nc));
  V->floor = V->at;
  if (ty == TY_NIL) {  /* (and so without '__index') */
    if (((Table *)V->ex[t])->metatable) { V->R->why = "v:field"; return 1; }
    PURE(VO_IS, TY_INT, WORLD(VO_PTR, TY_INT, t, 0, (int)offsetof(Table, metatable)),
         vkint(V, 0), 0);
  }
  node = WORLD(VO_PTR, TY_TAB, t, 0, (int)offsetof(Table, node));
  WORLD(VO_TAG, ty, node, 0, off + (int)offsetof(TValue, tt_));
  V->floor = V->at;
  if (v) vstore(V, node, 0, off, v, VK_FIELD(key));
  else r = vtyped(V, ty, node, 0, off, off + (int)offsetof(TValue, tt_),
                  VK_FIELD(key), o);
  V->floor = 0;
  return r;
}

/* upvalue 'n': its value, or 'v' is stored.  (Two may be the same variable) */
static VR vupval (VC *V, int n, VR v) {
  const TValue *o = V->R->cl->upvals[n]->v.p;
  int ty = vtypeof(o);
  VR a, r = 0;
  if (v) v = vonlyflt(V, v);
  if (ty == 0 || (v && (VI(v)->ty != ty || ty > TY_FLT))) {
    V->R->why = "v:upvalue"; return 1;
  }
  a = WORLD(VO_UPV, TY_TAB, 0, 0, n);
  WORLD(VO_TAG, ty, a, 0, (int)offsetof(TValue, tt_));
  V->floor = V->at;
  if (v) vstore(V, a, 0, 0, v, VK_UPV(ty));
  else r = vtyped(V, ty, a, 0, 0, (int)offsetof(TValue, tt_), VK_UPV(ty), o);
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

/* the current way goes to 'pc', further on */
static void vgoto (VC *V, int pc, int cold) {
  VPend *p;
  int s, l;
  if (pc < V->R->h || pc > V->e) { vexit(V, pc, EX_T1); return; }
  if (V->npend >= VMAXPEND) { V->R->why = "v:ways"; return; }
  for (s = 0; s < V->nn; s++) {  /* values of loops that it leaves */
    VR r = V->st.s[s];
    if (r == VDEAD || !(r & VLAZY)) continue;
    l = r & 0xff;
    if (V->lp[l].end >= pc) continue;
    V->st.s[s] = VIN(V->live[pc - V->R->h], s) ? RD(s) : VDEAD;
  }
  p = &V->pend[V->npend++];
  p->pc = pc; p->cold = cold; p->st = V->st;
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

/* two ways meet: the state after it, in 'x' */
static int vmeet (VC *V, VState *x, VState *y, int pc) {
  int a = x->block, b = y->block, j, s;
  uint64_t l = V->live[pc - V->R->h];
  VState q = *x;
  VR mk = 0;
  while (a != b)
    if (V->bl[a].depth >= V->bl[b].depth) a = V->bl[a].idom; else b = V->bl[b].idom;
  if ((j = newblock(V, a)) == 0) return 0;
  vfall(V, x->block, j); vfall(V, y->block, j);
  for (s = 0; s < V->nn; s++) {
    VR u = q.s[s], v = y->s[s];
    if (u == v) continue;
    if (!VIN(l, s)) { x->s[s] = VDEAD; continue; }
    u = vrd(V, &q, s); v = vrd(V, y, s);
    if (u == v) ;
    else if (VI(u)->ty != VI(v)->ty || VI(u)->ty == TY_MIX) {
      VR tu, tv;
      if (!ISNUM(u) || !ISNUM(v)) return fail(V->R, "v:types");
      u = vfloatof(V, u, &q, pc, &tu); v = vfloatof(V, v, y, pc, &tv);
      u = vphinum(V, u, v, tu, tv, j);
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
  int s;
  for (s = 0; s < V->nn; s++)
    if (VIN(V->live[pc - V->R->h], s) && x->s[s] != y->s[s] &&
        VI(vrd(V, x, s))->ty != VI(vrd(V, y, s))->ty &&
        VI(vrd(V, x, s))->ty != TY_MIX) return 1;
  return 0;
}

/* all ways to 'pc' */
static int varrive (VC *V, int pc) {
  int i, pass;
  for (pass = 0; pass < 2; pass++)  /* (first the usual ones) */
    for (i = 0; i < V->npend; i++) {
      VPend *p = &V->pend[i];
      if (p->pc != pc || p->cold > pass) continue;
      p->pc = -1;
      if (V->dead) {
        int b = p->st.block;
        V->st = p->st; V->dead = 0;
        if (b != V->nb - 1 || V->bl[b].loop != V->cur) {
          if ((V->st.block = (VR)newblock(V, b)) == 0) return 0;
          vfall(V, b, V->st.block);
        }
      }
      else if (p->cold && vclash(V, &V->st, &p->st, pc)) {
        VState st = V->st;
        V->st = p->st; vexit(V, pc, EX_GUARD); V->st = st;
      }
      else if (!vmeet(V, &V->st, &p->st, pc)) return 0;
    }
  while (V->npend > 0 && V->pend[V->npend - 1].pc < 0) V->npend--;
  return V->R->why == NULL;
}

/* the variables of a loop over 'ipairs': 'i' and that item (maybe not asked for) */
static void vrunvars (VC *V, int a, VR i, int ty) {
  VR t = RD(a + 1), arr = WORLD(VO_PTR, TY_TAB, t, 0, (int)offsetof(Table, array));
  lua_Integer k;
  VR b = vbase(V, i, &k);
  TValue o;
  V->st.s[a + 3] = i;
  if (vseen(V, t, 1, &o) != ty) V->R->why = "v:item type";
  else V->st.s[a + 4] = vtyped(V, ty, arr, b, (int)-k * 8, (int)(k - 1) +
                               (int)sizeof(unsigned), VK_ITEM(ty), &o);
}

/* such a loop has ended: the other slots stay as they are */
static void vrunend (VC *V, int a) {
  V->st.s[a + 3] = V->st.s[a + 4] = vkbits(V, TY_NIL, 0);
}

/* the loop from 'head' on begins with the current state; 'a': its slots, if it
   is a counted one, or one over 'ipairs' whose items have the type 'run'.  The
   exit of what is put before it is in the block */
static int vopen (VC *V, int head, int a, int run) {
  TR *R = V->R;
  VLoop *L;
  int s, l, pre = V->st.block;
  uint64_t set = V->set[head - R->h], live = V->live[head - R->h];
  VR mk;
  if (V->nl >= VMAXLOOP - 1) return fail(R, "v:loops");
  if (V->bl[pre].snap == 0) {
    if (V->st.snap == 0) V->st.snap = vsnap(V, head, &V->st);
    V->bl[pre].snap = V->st.snap;
  }
  if (run) { RD(a + 1); RD(a + 3); }
  else if (a >= 0) { RD(a); RD(a + 1); RD(a + 2); }
  l = ++V->nl; L = &V->lp[l];
  L->head = head; L->end = V->lend[head - R->h]; L->a = a;
  L->pre = (VR)pre; L->outer = (VR)V->cur; L->nphi = 0; L->last = 0;
  L->left = vleft(R, L->head, L->end);
  L->set = set; L->kill = V->kill[head - R->h];
  memset(L->phiof, 0, sizeof(L->phiof));
  L->run = 0;
  if (run) {
    L->run = run; V->runty[head - R->h] = (unsigned char)run; L->tab = RD(a + 1); L->step = 1;
    L->count = V->runs[head - R->h]; L->init = RD(a + 3);
  }
  else if (a >= 0) {
    VR st = RD(a + 1);
    L->count = RD(a); L->init = RD(a + 2);
    if (VI(L->count)->ty != TY_INT || VI(L->init)->ty != TY_INT ||
        VI(st)->ty != TY_INT) return fail(R, "v:float loop");
    if (!ISK(st)) {  /* it has the value that it has now */
      lua_Integer k = ivalue(frameval(R, a + 1));
      if (VI(st)->op != VO_SLOT || k == 0 || k != (short)k) return fail(R, "v:step");
      PURE(VO_IS, TY_INT, st, vkint(V, k), 0);
      L->step = (int)k;
    }
    else {
      if (KINT(st) == 0 || KINT(st) != (short)KINT(st)) return fail(R, "v:step");
      L->step = (int)KINT(st);
    }
    V->st.s[a + 1] = st;
    set &= ~VBIT(a + 1);
  }
  L->in = V->st;
  L->n = V->n; L->nb = V->nb; L->nsn = V->nsn; L->nse = V->nse; L->nk = V->nk;
  L->npend = V->npend;
  V->cur = l;
  if ((L->first = (VR)newblock(V, pre)) == 0) return 0;
  vfall(V, pre, L->first);
  V->st.block = L->first; V->st.snap = 0;
  mk = L->kill ? vmarker(V) : 0;
  for (s = 0; s < V->nn; s++)
    if (VIN(set, s)) V->st.s[s] = VIN(live, s) ? (VR)(VLAZY | l) : VDEAD;
  for (s = 0; s < 64; s++) if (L->kill >> s & 1) V->st.v[s] = mk;
  if (a >= 0) {
    L->cnt = append(V, VO_PHI, TY_INT, L->count, 0, 0, 0, L->first);
    L->iv = append(V, VO_PHI, TY_INT, L->init, 0, 0, 0, L->first);
    if (run) {
      V->st.s[a + 3] = L->phiof[a + 3] = L->iv;
      vrunvars(V, a, L->iv, run);
    }
    else { L->phiof[a] = L->cnt; L->phiof[a + 2] = L->iv; }
  }
  return R->why == NULL;
}

/* cut the table back to where loop 'l' began */
static void vcut (VC *V, int l) {
  VLoop *L = &V->lp[l];
  int i, b, s;
  for (i = V->n - 1; i >= L->n; i--) V->chain[VI(i)->op] = VI(i)->prev;
  V->n = L->n;
  for (b = 0; b < L->nb; b++) {
    VBlock *B = &V->bl[b];
    VR r, last = 0;
    while (B->phi >= L->n) B->phi = VI(B->phi)->next;
    for (r = (b == 0 || B->last >= L->n) ? B->first : 0; r; r = VI(r)->next)
      if (r < L->n) {
        if (last) VI(last)->next = r; else B->first = r;
        last = r;
      }
    if (last) { VI(last)->next = 0; B->last = last; }
    else if (B->first >= L->n) B->first = B->last = 0;
  }
  for (s = 0; s < VNAMES; s++) if (V->slotv[s] >= L->n) V->slotv[s] = 0;
  for (i = 1; i < l; i++) {
    VLoop *M = &V->lp[i];
    while (M->nphi > 0 && M->phiof[M->slots[M->nphi - 1]] >= L->n)
      M->phiof[M->slots[--M->nphi]] = 0;
  }
  V->bl[L->pre].term = 0;
  V->nb = L->nb; V->nsn = L->nsn; V->nse = L->nse; V->nk = L->nk; V->npend = L->npend;
  V->st = L->in; V->cur = L->outer; V->nl = l - 1; V->dead = 0;
}

/* the end of the turn of the current loop, at 'pc'.  -1: a value has another type
   than at its start; 'V->tonum': they are to be phis of either type, and no first
   turn apart helps */
static int vclose (VC *V, int pc) {
  TR *R = V->R;
  VLoop *L = &V->lp[V->cur];
  int i, s, to = L->run ? pc + 2 : L->a >= 0 ? pc + 1 : L->head, b;
  int own = L->a + (L->run ? 3 : 0), owns = L->a < 0 ? 0 : L->run ? 2 : 3;
#define OWN(s)	((s) >= own && (s) < own + owns)  /* its slots */
  int apart = 0, peel = V->peel[L->head - R->h];
  VR poll;
  V->tonum = 0;
  poll = vsnap(V, L->a >= 0 ? pc : L->head, &V->st);  /* (a new one: with the
                                       values that the next turn begins with) */
  if (L->a >= 0)  /* values that go on after it */
    for (s = 0; s < V->nn; s++)
      if (V->st.s[s] != VDEAD && (V->st.s[s] & 0x80ff) == (VLAZY | V->cur))
        V->st.s[s] = (to > V->e + 1 || VIN(V->live[to - R->h], s)) &&
                     !OWN(s) ? RD(s) : VDEAD;
  for (i = 0; i < L->nphi; i++) {
    VR p, v;
    s = L->slots[i]; p = L->phiof[s];
    v = V->st.s[s] == VDEAD ? p : RD(s);
    if (VI(p)->ty == TY_MIX && ISNUM(v)) {
      VState st = V->st;
      VR tag;
      st.snap = poll;
      v = vfloatof(V, v, &st, pc, &tag);
      VI(VI(p)->a)->b = v; VI(VI(p)->b)->b = tag;
    }
    else if (VI(v)->ty == VI(p)->ty) VI(p)->b = v;
    else if (!ISNUM(v) || !ISNUM(p) || s >= R->p->maxstacksize) apart = 2;
    else if (peel || VI(p)->ty != TY_INT || VI(v)->ty != TY_FLT) V->tonum |= VBIT(s);
    else if (apart == 0) apart = 1;
  }
  if (apart) V->tonum = 0;
  if (apart || V->tonum) return -1;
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
      if (v < V->n && VI(v)->ty == TY_INT && vbase(V, v, &k) == L->iv)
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
  if (L->run) vrunend(V, L->a);
  return R->why == NULL;
}

/* }====================================================== */


/*
** {======================================================
** From bytecode to values
** =======================================================
*/

/* the start of a counted loop at 'pc': its count, and the way without a turn */
static int vforprep (VC *V, int pc) {
  Instruction i = V->R->code[pc];
  int a = GETARG_A(i), yes, no;
  VR init = RD(a), lim = RD(a + 1), step = RD(a + 2), c;
  lua_Integer k;
  if (V->R->why) return 0;
  if (ISK(lim) && VI(lim)->ty == TY_FLT) {
    lua_Number f = l_floor(knum(V, lim));
    if (f >= -1e15 && f <= 1e15 && ISK(step) && VI(step)->ty == TY_INT && KINT(step) > 0)
      lim = vkint(V, (lua_Integer)f);
  }
  if (!ISK(step) || VI(step)->ty != TY_INT || VI(init)->ty != TY_INT ||
      VI(lim)->ty != TY_INT) return fail(V->R, "v:for");
  k = KINT(step);
  if (k == 0 || k != (short)k) return fail(V->R, "v:step");
  vsnapnow(V);
  vbranch(V, VC_LE, k > 0 ? init : lim, k > 0 ? lim : init, &yes, &no);
  if (no) {
    VState st = V->st;
    V->st.block = (VR)no;
    V->st.s[a] = V->st.s[a + 1] = V->st.s[a + 2] = VDEAD;
    vgoto(V, FORPREPTO(pc, i), 1);
    V->st = st;
  }
  if (yes == 0) { V->dead = 1; return V->R->why == NULL; }
  V->st.block = (VR)yes;
  V->bl[yes].snap = V->st.snap;  /* (again from here) */
  c = viarith(V, VO_SUB, k > 0 ? lim : init, k > 0 ? init : lim);
  if (k != 1 && k != -1) {
    if (!ISK(c)) PURE(VO_NN, 0, c, 0, 0);
    if (ISK(c) && KINT(c) >= 0) c = vkint(V, KINT(c) / (k > 0 ? k : -k));
    else c = viarith(V, VO_IDIV, c, vkint(V, k > 0 ? k : -k));
  }
  V->st.s[a] = c; V->st.s[a + 1] = step; V->st.s[a + 2] = init;
  return V->R->why == NULL;
}

/* a constant that is a short string: equal only to itself */
static int vshort (const VC *V, VR r) {
  return ISK(r) && ((const TString *)V->ex[r])->tt == LUA_VSHRSTR;
}

static int vcompare (VC *V, int pc) {
  TR *R = V->R;
  Instruction i = R->code[pc];
  OpCode op = GET_OPCODE(i);
  int a = GETARG_A(i), k = GETARG_k(i), to, yes, no, cond, w;
  int eq = (op == OP_EQ || op == OP_EQK || op == OP_EQI);
  VR x = RD(op == OP_TESTSET ? GETARG_B(i) : a), y, v = x;
  VState st;
  if (op == OP_TEST || op == OP_TESTSET) {
    y = vkbool(V, 1); eq = 1;
    if (VI(x)->ty != TY_BOOL) x = vkbool(V, VI(x)->ty != TY_NIL);
  }
  else if (op == OP_LT || op == OP_LE || op == OP_EQ) y = RD(GETARG_B(i));
  else if (op == OP_EQK) y = vkval(V, &R->p->k[GETARG_B(i)]);
  else y = vkint(V, GETARG_sB(i));
  if (R->why) return 0;
  if (ISNUM(x) && ISNUM(y)) {
    VR tag;
    if (VI(x)->ty != VI(y)->ty || VI(x)->ty == TY_MIX) {
      x = vfloatof(V, x, &V->st, pc, &tag); y = vfloatof(V, y, &V->st, pc, &tag);
      if (R->why) return 0;
    }
  }
  else if (!eq) return fail(R, "v:compare");
  else if (VI(x)->ty != VI(y)->ty) { x = vkbool(V, 0); y = vkbool(V, 1); }
  else if (VI(x)->ty == TY_NIL) y = x;
  else if (x != y && (VI(x)->ty == TY_TAB || VI(x)->ty == TY_UD ||  /* ('__eq') */
             (VI(x)->ty == TY_STR && !vshort(V, x) && !vshort(V, y))))
    return fail(R, "v:compare");
  if (op == OP_GTI || op == OP_GEI) { VR t = x; x = y; y = t; }
  cond = (op == OP_LT || op == OP_LTI || op == OP_GTI) ? VC_LT :
         (op == OP_LE || op == OP_LEI || op == OP_GEI) ? VC_LE : VC_EQ;
  vbranch(V, cond, x, y, &yes, &no);
  to = pc + 2 + GETARG_sJ(R->code[pc + 1]);
  st = V->st;
  for (w = 0; w < 2; w++) {
    int b = w ? no : yes, t = (w ? !k : k) ? to : pc + 2;
    if (b == 0) continue;
    V->st = st; V->st.block = (VR)b;
    if (op == OP_TESTSET && w != k) V->st.s[a] = v;  /* (it may jump to the next one) */
    if (t == pc + 2) V->bl[V->bl[b].pred[0]].likely = (unsigned char)w;
    if (t > pc) vgoto(V, t, 0);
    else {  /* the end of a loop: after the other way */
      if (V->npend >= VMAXPEND) return fail(R, "v:ways");
      V->pend[V->npend].pc = -2; V->pend[V->npend].cold = t;
      V->pend[V->npend++].st = V->st;
    }
  }
  V->dead = 1;
  return R->why == NULL;
}

/* operand C of a store */
static VR vrkc (VC *V, Instruction i) {
  const TValue *k = &V->R->p->k[GETARG_C(i)];
  if (!GETARG_k(i)) return RD(GETARG_C(i));
  if (ttisnumber(k)) return vkval(V, k);
  V->R->why = "v:constant";
  return 1;
}

/* the call at 'pc' of 'ipairs' and the TFORPREP after it: the count of its items of
   one type, and the way without a turn */
static int vipairs (VC *V, int pc) {
  TR *R = V->R;
  int a = GETARG_A(R->code[pc]), end = pc + 2 + GETARG_Bx(R->code[pc + 1]), ty, yes, no;
  VR f = vkfn(V, RD(a)), t = RD(a + 1), n;
  TValue o;
  if (R->why || !ISTAB(t)) return 0;
  if (f != vkbits(V, TY_CFN, ADDR(luaJ_ipairs)) || GETARG_B(R->code[pc]) != 2)
    return fail(R, "v:iterator");
  if ((ty = vseen(V, t, 1, &o)) == 0) return fail(R, "v:item type");
  PURE(VO_ROOM, 0, 0, 0, V->calltop);
  PURE(VO_CCALLS, 0, 0, 0, 0);
  n = WORLD(VO_RUN, TY_INT, t, vkint(V, 0), ty);
  V->st.s[a] = vkbits(V, TY_CFN, ADDR(luaJ_ipairsaux));
  V->st.s[a + 2] = vkbits(V, TY_NIL, 0);
  vbranch(V, VC_LT, vkint(V, 0), n, &yes, &no);
  if (no) {
    VState st = V->st;
    V->st.block = (VR)no;
    vrunend(V, a);
    vgoto(V, end + 2, 1);
    V->st = st;
  }
  V->st.block = (VR)yes;
  V->bl[yes].snap = V->st.snap;  /* (again from here) */
  V->runs[pc + 2 - R->h] = vaddk(V, n, -1);
  V->st.s[a + 3] = vkint(V, 1);
  return R->why == NULL && vopen(V, pc + 2, a, ty);
}

/* the region begins in a loop over 'ipairs' */
static int vinrun (VC *V, int a, int two) {
  TR *R = V->R;
  VR t = RD(a + 1), i = RD(a + 3);
  TValue o;
  int ty;
  if (R->why || !ISTAB(t)) return 0;
  if (!ttislcf(frameval(R, a)) || fvalue(frameval(R, a)) != luaJ_ipairsaux ||
      VI(i)->ty != TY_INT) return fail(R, "v:iterator");
  if ((ty = vseen(V, t, 1, &o)) == 0) return fail(R, "v:item type");
  vkfn(V, RD(a));
  PURE(VO_ROOM, 0, 0, 0, V->calltop);
  PURE(VO_CCALLS, 0, 0, 0, 0);
  if (two) {
    WORLD(VO_ITEM, 0, t, i, a + 4);
    WORLD(VO_TAG, ty, WORLD(VO_PTR, TY_TAB, t, 0, (int)offsetof(Table, array)), i,
          -1 + (int)sizeof(unsigned));
  }
  V->runs[0] = WORLD(VO_RUN, TY_INT, t, i, ty);
  return vopen(V, R->h, a, ty);
}

/* one instruction */
static int vlower (VC *V, int pc) {
  TR *R = V->R;
  Instruction i = R->code[pc];
  const TValue *k = R->p->k;
  int a = GETARG_A(i), b = getarg(i, POS_B, SIZE_B), c = getarg(i, POS_C, SIZE_C);
  VR r = 0;
  switch (GET_OPCODE(i)) {
    case OP_MOVE: r = RD(b); break;
    case OP_LOADI: r = vkint(V, GETARG_sBx(i)); break;
    case OP_LOADF: r = vkflt(V, cast_num(GETARG_sBx(i))); break;
    case OP_LOADK: r = vkval(V, &k[GETARG_Bx(i)]); break;
    case OP_LOADFALSE: r = vkbool(V, 0); break;
    case OP_LOADTRUE: r = vkbool(V, 1); break;
    case OP_LOADNIL:
      r = vkbits(V, TY_NIL, 0);
      while (b-- > 0) V->st.s[a + b + 1] = r;
      break;
    case OP_NOT:
      r = RD(b);
      r = VI(r)->ty != TY_BOOL ? vkbool(V, VI(r)->ty == TY_NIL) :
          ISK(r) ? vkbool(V, !KINT(r)) : PURE(VO_BXOR, TY_BOOL, r, vkint(V, 1), 0);
      break;
    case OP_GETUPVAL: r = vupval(V, b, 0); break;
    case OP_SETUPVAL: vupval(V, b, RD(a)); return R->why == NULL;
    case OP_GETTABLE: r = vitem(V, RD(b), RD(c), 0); break;
    case OP_GETI: r = vitem(V, RD(b), vkint(V, c), 0); break;
    case OP_SETTABLE: vitem(V, RD(a), RD(b), vrkc(V, i)); return R->why == NULL;
    case OP_SETI: vitem(V, RD(a), vkint(V, b), vrkc(V, i)); return R->why == NULL;
    case OP_GETFIELD: r = vnamed(V, RD(b), tsvalue(&k[c]), 0); break;
    case OP_SETFIELD:
      vnamed(V, RD(a), tsvalue(&k[b]), vrkc(V, i)); return R->why == NULL;
    case OP_GETTABUP: r = vnamed(V, vupval(V, b, 0), tsvalue(&k[c]), 0); break;
    case OP_SETTABUP:
      vnamed(V, vupval(V, a, 0), tsvalue(&k[b]), vrkc(V, i)); return R->why == NULL;
    case OP_CLOSE: PURE(VO_CLOSED, 0, 0, 0, a); return R->why == NULL;
    case OP_LEN:
      if (!ISTAB(RD(b))) return 0;
      r = WORLD(VO_LEN, TY_INT, RD(b), 0, 0); break;
    case OP_UNM:
      r = vonlyflt(V, RD(b));
      if (!ISNUM(r)) return fail(R, "v:operand");
      r = VI(r)->ty == TY_INT ? viarith(V, VO_SUB, vkint(V, 0), r)
                              : PURE(VO_NEG, TY_FLT, r, 0, 0);
      break;
    case OP_ADDI: r = varith(V, VO_ADD, RD(b), vkint(V, GETARG_sC(i))); break;
    case OP_SHRI: {
      int n = GETARG_sC(i);
      r = RD(b);
      if (VI(r)->ty != TY_INT || n < -63 || n > 63) return fail(R, "v:shift");
      r = PURE(n < 0 ? VO_SHL : VO_SHR, TY_INT, r, 0, n < 0 ? -n : n);
      break;
    }
    case OP_POWK: {
      const TValue *e = &k[c];
      r = vpow(V, RD(b), vkval(V, e));
      break;
    }
    case OP_POW: r = vpow(V, RD(b), RD(c)); break;
    case OP_CALL: return vcall(V, pc);
    default: {
      static const unsigned char ops[] = {VO_ADD, VO_SUB, VO_MUL, VO_MOD, 0, VO_DIV,
        VO_IDIV, VO_BAND, VO_BOR, VO_BXOR};
      OpCode op = GET_OPCODE(i);
      if (op >= OP_ADDK && op <= OP_BXORK)
        r = varith(V, ops[op - OP_ADDK], RD(b), vkval(V, &k[c]));
      else r = varith(V, ops[op - OP_ADD], RD(b), RD(c));
    }
  }
  if (R->why) return 0;
  V->st.s[a] = r;
  return 1;
}

/* the current loop once more after its 'vclose': its new pc, or -1 */
static int vagain (VC *V, int a, int run) {
  VLoop *L = &V->lp[V->cur];
  int head = L->head, i = head - V->R->h;
  if (V->tonum == 0 && V->peel[i]) { V->R->why = "v:types in loop"; return -1; }
  vcut(V, V->cur);
  V->num[i] |= V->tonum;
  if (V->tonum) return vopen(V, head, a, run) ? head : -1;
  V->peel[i] = 1;
  return head;
}

/* a jump back to 'head', from 'pc': its new pc, or -1 */
static int vback (VC *V, int head, int pc) {
  unsigned char *peel = &V->peel[head - V->R->h];
  int res;
  if (*peel == 1) {  /* the end of the first turn */
    int b = newblock(V, V->st.block);
    *peel = 2;
    if (b == 0) return -1;
    vfall(V, V->st.block, b); V->st.block = (VR)b; V->st.snap = 0;
    return vopen(V, head, -1, 0) ? head : -1;
  }
  res = vclose(V, pc);
  if (res < 0) return vagain(V, -1, 0);
  *peel = 0;
  return res ? pc + 1 : -1;
}

/* the end of a turn of a counted loop, at 'pc': its new pc, or -1 */
static int vturn (VC *V, int pc) {
  TR *R = V->R;
  Instruction i = R->code[pc];
  int run = (GET_OPCODE(i) == OP_TFORCALL), a = GETARG_A(i), last = pc + run, yes, no, ty;
  int head = last + 1 - GETARG_Bx(R->code[last]), res;
  unsigned char *peel = &V->peel[head - R->h];
  VR *count = &V->runs[head - R->h];
  if (*peel == 1) {  /* the end of the first turn */
    VR c = run ? *count : RD(a), iv = RD(a + (run ? 3 : 2));
    VR step = run ? vkint(V, 1) : RD(a + 1);
    VState st;
    vbranch(V, VC_EQ, c, vkint(V, 0), &yes, &no);
    st = V->st;
    if (yes) {
      V->st.block = (VR)yes;
      if (run) vrunend(V, a);
      else V->st.s[a] = V->st.s[a + 1] = V->st.s[a + 2] = VDEAD;
      vgoto(V, last + 1, 0);
    }
    V->st = st;
    *peel = 2;
    if (no == 0) { V->dead = 1; return last + 1; }
    V->st.block = (VR)no; V->st.snap = 0;
    c = vaddk(V, c, -1);
    if (run) *count = c; else V->st.s[a] = c;
    V->st.s[a + (run ? 3 : 2)] =
      viarith(V, VO_ADD, iv, ISK(step) ? step : vkint(V, ivalue(frameval(R, a + 1))));
    return R->why == NULL && vopen(V, head, a, run ? V->runty[head - R->h] : 0) ? head : -1;
  }
  ty = V->lp[V->cur].run;
  res = vclose(V, pc);
  if (res == 0) return -1;
  if (res > 0) { *peel = 0; return last + 1; }
  if (vagain(V, a, ty) < 0) return -1;
  if (ty && *peel == 1) vrunvars(V, a, RD(a + 3), ty);
  return R->why == NULL ? head : -1;
}

static int vbuild (VC *V) {
  TR *R = V->R;
  int pc = R->h, isnew = 0, stores = 0;  /* isnew: the loop here was opened */
  VR r, next, prev = 0, at;
  V->n = 2; V->nsn = 1; V->nb = 0;  /* (1: given after a failure) */
  memset(V->ir, 0, 2 * sizeof(VIns)); V->ex[0] = V->ex[1] = NULL;
  (void)newblock(V, 0);
  (void)vsnap(V, R->h, &V->st);  /* (number 1: at the entry) */
  V->st.snap = V->bl[0].snap = 1;
  if (V->lend[0] && GET_OPCODE(R->code[V->lend[0]]) == OP_FORLOOP &&
      V->lend[0] == V->e) {
    if (!vopen(V, pc, GETARG_A(R->code[V->e]), 0)) return 0;
    isnew = 1;
  }
  else if (V->lend[0] && GET_OPCODE(R->code[V->lend[0]]) == OP_TFORLOOP &&
           V->lend[0] == V->e) {
    if (!vinrun(V, GETARG_A(R->code[V->e]), GETARG_C(R->code[V->e - 1]) == 2)) return 0;
    isnew = 1;
  }
  while (pc <= V->e) {
    Instruction i = R->code[pc];
    OpCode op = GET_OPCODE(i);
    int h, p;
    R->pc = pc;
    while (V->cur && V->lp[V->cur].end < pc) V->cur = V->lp[V->cur].outer;  /* (no
                                                   way reached its end) */
    if (!varrive(V, pc)) return 0;
    if (V->dead) {
      if (op == OP_FORLOOP || op == OP_TFORLOOP) V->peel[pc + 1 - GETARG_Bx(i) - R->h] = 0;
      else if (op == OP_JMP && GETARG_sJ(i) < 0) V->peel[pc + 1 + GETARG_sJ(i) - R->h] = 0;
      pc++;
      continue;
    }
    h = V->lend[pc - R->h];
    if (h && !isnew && GET_OPCODE(R->code[h]) != OP_FORLOOP &&
        GET_OPCODE(R->code[h]) != OP_TFORLOOP &&
        V->peel[pc - R->h] != 1) {
      if (V->bl[V->st.block].snap || V->st.block == 0) {
        int b = V->st.block;
        if (V->nb > 1 || pc != R->h) {  /* (what is put before it has its exit) */
          if ((V->st.block = (VR)newblock(V, b)) == 0) return 0;
          vfall(V, b, V->st.block);
        }
      }
      if (!vopen(V, pc, -1, 0)) return 0;
    }
    isnew = 0;
    vsnapnow(V);  /* (early: before there are values between instructions) */
    switch (op) {
      case OP_JMP: {
        int to = pc + 1 + GETARG_sJ(i);
        if (to > pc) { vgoto(V, to, 0); V->dead = 1; pc++; }
        else {
          if ((pc = vback(V, to, pc)) < 0) return 0;
          isnew = (pc == to);
        }
        break;
      }
      case OP_LT: case OP_LE: case OP_EQ: case OP_EQK: case OP_EQI: case OP_LTI:
      case OP_LEI: case OP_GTI: case OP_GEI: case OP_TEST: case OP_TESTSET:
        if (!vcompare(V, pc)) return 0;
        p = V->npend - 1;
        if (V->pend[p].pc != -2 && p > 0 && V->pend[p - 1].pc == -2) p--;
        if (p >= 0 && V->pend[p].pc == -2) {  /* it ends a loop */
          int to = V->pend[p].cold;
          VState st = V->pend[p].st;
          V->pend[p] = V->pend[V->npend - 1]; V->npend--;
          V->st = st; V->dead = 0;
          p = pc;
          if ((pc = vback(V, to, pc)) < 0) return 0;
          isnew = (pc == to);
          if (!isnew) pc = p + 2;
        }
        else pc += 2;
        break;
      case OP_FORPREP: {
        if (!vforprep(V, pc)) return 0;
        pc++;
        if (V->dead) break;
        if (!vopen(V, pc, GETARG_A(i), 0)) return 0;
        isnew = 1;
        break;
      }
      case OP_CALL:
        if (GET_OPCODE(R->code[pc + 1]) != OP_TFORPREP) {
          if (!vlower(V, pc)) return 0;
          pc++; break;
        }
        if (!vipairs(V, pc)) return 0;
        pc += 2; isnew = 1;
        break;
      case OP_TFORPREP: case OP_TFORLOOP: return fail(R, "v:iterator");
      case OP_FORLOOP: case OP_TFORCALL: {
        p = pc;
        if ((pc = vturn(V, pc)) < 0) return 0;
        isnew = (pc < p);  /* (again from its start) */
        if (pc > V->e && !V->dead) { vexit(V, pc, EX_T1); V->dead = 1; }
        break;
      }
      case OP_RETURN: case OP_RETURN0: case OP_RETURN1:
        vexit(V, pc, EX_T1); V->dead = 1; pc++; break;
      case OP_MMBIN: case OP_MMBINI: case OP_MMBINK: pc++; break;
      case OP_LFALSESKIP:
        V->st.s[GETARG_A(i)] = vkbool(V, 0);
        vgoto(V, pc + 2, 0); V->dead = 1; pc++; break;
      default:
        if (!vlower(V, pc)) return 0;
        pc++;
    }
    if (R->why) return 0;
  }
  if (!V->dead) return fail(R, "v:end");
  /* slots are read, and their types checked, before the first store */
  for (at = 0, r = V->bl[0].first; r; r = next) {
    next = VI(r)->next;
    if (VI(r)->op == VO_STORE) stores = 1;
    else if (stores && VI(r)->op == VO_SLOT) {
      VI(prev)->next = next;
      if (next == 0) V->bl[0].last = prev;
      if (at) { VI(r)->next = VI(at)->next; VI(at)->next = r; }
      else { VI(r)->next = V->bl[0].first; V->bl[0].first = r; }
      at = r;
      continue;
    }
    prev = r;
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

/* the operands of 'i' that its code reads (of a phi: one for each way) */
static int vops (const VIns *i, VR *o) {
  o[0] = i->a;
  switch (i->op) {
    case VO_STORE: o[1] = i->c; o[2] = i->d; return 3;
    case VO_LOAD: o[1] = i->ty == TY_BOOL ? i->b : i->c; return 2;
    case VO_ALL: o[1] = i->b; o[2] = i->c; return 3;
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
    if (V->need[v] >= nd || VNOWHERE(v)) continue;
    V->need[v] = (unsigned char)nd;
    i = VI(v);
    if (nd == 1 && VSUM(i)) { o[no++] = i->a; }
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

/* a use of 'v' at position 'p' in block 'b' */
static void vuse (VC *V, VR v, int b, int p, unsigned w) {
  int l;
  if (v == 0 || VNOWHERE(v)) return;
  if (V->need[v] == 1 && VSUM(VI(v))) v = VI(v)->a;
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

/* needs, positions, lives and weights */
static int vneeds (VC *V) {
  TR *R = V->R;
  size_t n = (size_t)V->n;
  int b, l, j, p = 0;
  VR r, *stack = (VR *)tmemraw(R, n * sizeof(VR));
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
    if (VISCHK(i->op) && i->d) MARKSNAP(i->d);
    if (i->op == VO_SLOT) V->need[r] = 2;  /* (its type decided something) */
    if (VISCHK(i->op) || i->op == VO_STORE || i->op == VO_CMP || i->op == VO_LOOP)
      vmark(V, stack, r, 2);
  }
  for (b = 0; b < V->nb; b++) {
    VBlock *B = &V->bl[b];
    for (B->deep = 0, l = B->loop; l; l = V->lp[l].outer) B->deep++;
    if (B->term == VT_EXIT) MARKSNAP(B->snap);
    if (B->term != VT_EXIT && B->succ[0] <= b && b > 0) MARKSNAP(B->snap);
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
      if (!V->need[r]) continue;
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
      if (VISCHK(i->op) && i->d) vsnapuse(V, i->d, b, p);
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

/* give registers in the order of the code.  When there are none, the value that is
   used least for its life is in memory: a slot's in its slot, if that never
   changes (a boolean is only in the tag there) */
static int vregs (VC *V) {
  static const signed char ints[] = {0, 1, 2, 3, 4, 6, 7};
  int act[2][8] = {{0}};  /* the value in a register ... */
  VR next[2][8] = {{0}};  /* ... and the one that shares it (vnext) */
  int b, k, j;
  VR r;
  V->nspill = 0;
  V->R->usesci = V->few > 1;
  for (r = 0; r < V->n; r++) V->loc[r] = VNOLOC;
  for (b = 0; b < V->nb; b++) {
    int phase;
    for (phase = 0; phase < 2; phase++)
      for (r = phase ? V->bl[b].first : V->bl[b].phi; r; r = VI(r)->next) {
        const VIns *i = VI(r);
        int f = i->ty == TY_FLT, p = V->pos[r], c = -1, nr = maxregs(f ? 7 : 7 - V->few);
        int *a = act[f], h[3];
        if (V->need[r] < 2 || VNOWHERE(r) || i->op == VO_NOP || i->op == VO_STORE ||
            (VISCHK(i->op) && !VHASVAL(i->op)) || i->op >= VO_CMP) continue;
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
          V->loc[v] = (VI(v)->op == VO_SLOT && VI(v)->ty != TY_BOOL &&
                       !(V->written >> VI(v)->k & 1)) ?
                      (short)(-1 - VI(v)->k) :
                      (short)(-1 - V->R->nr - V->nspill++);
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
         INMEM(i->d) && INMEM(i->c) : i->op == VO_ALL && INMEM(i->a) && INMEM(i->c))) {
      V->few = 2; return vregs(V);
    }
  }
  return V->nspill < 200 || fail(V->R, "v:registers");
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
static int vput (VC *V, VR v, int d) {
  return storeslot(V->R, VISFLT(v) ? TY_FLT : TY_INT, d, -1 - V->loc[v]);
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
  x->slot = sn;
  if (kind == EX_GUARD) s->x = R->nexits;
  return ref(K_EXIT, R->nexits++);
}

/* a template for slot 's' and a tag */
static int vtagitem (TR *R, int st, int s, int tag) {
  int it = slotitem(R, st, s);
  if (it < 0) return 0;
  R->items[it].baked = 1; R->items[it].bn[0].off = (uint32_t)tag;
  return 1;
}

static int vexitcode (VC *V, Exit *x) {
  TR *R = V->R;
  const VSnap *s = &V->sn[x->slot];
  const Instruction *u = R->p->code + s->pc;
  int j;
  Item *t;
  x->item = R->nitems;
  R->pc = s->pc;
  for (j = 0; j < s->n; j++) {
    int slot = V->se[s->at + j].s, d;
    VR v = V->se[s->at + j].v;
    int ty = VI(v)->ty;
    if (slot & VTAGOF) {
      if (ISK(v) ? !kitem(R, stidx("t2_imov_%d_k", d = ISCR), pooli(R, KINT(v))) :
          (d = vireg(V, v, ISCR)) < 0) return 0;
      if (slotitem(R, stidx("tm_vint_%d", d), slot - VTAGOF) < 0) return 0;
      continue;
    }
    if (VNOWHERE(v)) {
      if ((d = slotitem(R, VISFLT(v) ? JIT_ST_tr_setf : JIT_ST_tr_seti, slot)) < 0)
        return 0;
      R->items[d].pc0 = R->items[d].pc1 = ISK(v) ? V->kv[VI(v)->k] : 0;
    }
    else if (V->need[v] == 1 && VSUM(VI(v))) {
      if ((d = vireg(V, VI(v)->a, ISCR)) < 0 ||
          (d = slotitem(R, stidx("t2_sts_%d", d), slot)) < 0) return 0;
      R->items[d].ko = (uint32_t)(KINT(VI(v)->b) + 127);
    }
    else if ((d = VISFLT(v) ? vfreg(V, v, 7) : vireg(V, v, ISCR)) < 0 ||
             !storeslot(R, ISNUM(v) ? ty : TY_INT, d, slot)) return 0;
    if (!ISNUM(v) && !vtagitem(R, ty == TY_STR ? JIT_ST_tm_vtags : ty == TY_BOOL ?
                               JIT_ST_tm_vtagb : JIT_ST_tm_vtagk, slot,
                               ty == TY_NIL ? LUA_VNIL : vtags[ty])) return 0;
  }
  if (R->usesci && newitem(R, JIT_ST_tr_ci) < 0) return 0;
  if (GET_OPCODE(*u) == OP_CALL && GETARG_B(*u) == 0 && s->pc > R->h &&
      slotitem(R, JIT_ST_tr_settop, vargend(R, s->pc)) < 0) return 0;
  if (x->kind == EX_GUARD) {
    TRGuard *g = (TRGuard *)calloc(1, sizeof(TRGuard));
    if (g == NULL) return fail(R, "out of memory");
    g->r = R->r; g->v = R->v; g->next = R->v->guards; R->v->guards = g;
    g->p = R->p; g->pc = g->at = s->pc; g->nr = R->nr;
    g->fb = FB_OWN; g->off = -1;
    if (!(t = item(R, JIT_ST_tr_deopt))) return 0;
    t->pc1 = ADDR(g);
    t->target = ref(K_ITEM, R->nitems);
  }
  if (x->room) {  /* make it, or it might be missing for ever */
    if (!(t = item(R, JIT_ST_tr_moreroom))) return 0;
    t->pc0 = ADDR(u + 1);
    t->a = (uint32_t)luaP_isIT(*u);
    t->pc1 = ADDR(R->r);
    t->cs = (uint32_t)x->room;
    t->x0 = t->cont = ref(K_ITEM, R->nitems);
  }
  if (!(t = item(R, x->kind == EX_INTERP ? JIT_ST_exit : JIT_ST_t2_jmp))) return 0;
  t->target.kind = K_ABS;
  t->pc0 = x->kind == EX_INTERP ? ADDR(u) : ADDR(luaJ_pcaddr(R->p, s->pc));
  return 1;
}

/* the integer operation 'i' in register 'd' */
static int vintop (VC *V, const VIns *i, int d) {
  static const char *const names[] = {"add", "sub", "mul", "", "mod", "idiv", "band",
    "bor", "bxor"};
  TR *R = V->R;
  const char *op = names[i->op <= VO_BXOR ? i->op - VO_ADD : 0];
  int a, b;
  if ((i->op == VO_ADD || i->op == VO_LAST) && ISK(i->b) &&
      KINT(i->b) == (int)KINT(i->b)) {
    Item *t;
    if ((a = vireg(V, i->a, ISCR)) < 0 ||
        !(t = item(R, stidx("t2_iop_add_%d_%d_k", d, a)))) return 0;
    t->a = (uint32_t)KINT(i->b);
    return 1;
  }
  if (i->op == VO_NEG || i->op == VO_SHL || i->op == VO_SHR || ISK(i->b)) {
    if ((a = vireg(V, i->a, d)) < 0 || !movereg(R, TY_INT, d, a)) return 0;
    if (i->op == VO_NEG) return newitem(R, stidx("t2_ineg_%d", d)) >= 0;
    if (i->op == VO_SHL) return shiftk(R, "shl", d, i->k);
    if (i->op == VO_SHR) return shiftk(R, "shr", d, i->k);
    if (i->op == VO_MOD || i->op == VO_IDIV) return idivk(R, *op, d, KINT(i->b));
    return kitem(R, stidx("t2_iop_%s_%d_k", op, d), pooli(R, KINT(i->b)));
  }
  b = VHASREG(i->b) ? V->loc[i->b] : -1;
  if (b == d && i->a != i->b) {
    if (i->op == VO_SUB || i->op == VO_MOD || i->op == VO_IDIV)
      return vintop(V, i, ISCR) && movereg(R, TY_INT, d, ISCR);
    if ((a = vireg(V, i->a, ISCR)) < 0) return 0;
    return newitem(R, stidx("t2_iop_%s_%d_%d", op, d, a)) >= 0;
  }
  if ((a = vireg(V, i->a, d)) < 0 || !movereg(R, TY_INT, d, a)) return 0;
  if (b < 0 && (b = vireg(V, i->b, d == ISCR ? 7 : ISCR)) < 0) return 0;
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

/* the library function 'i' in register 'd' */
static int vlibcode (VC *V, VR r, int d) {
  TR *R = V->R;
  const VIns *i = VI(r);
  const VLib *f = &vlib[i->k];
  int isf = VISFLT(i->a), a, b, k = 0;
  VR u;
  Item *t;
  switch (f->how) {
    case 'd':
      return (a = isf ? vfreg(V, i->a, d) : vireg(V, i->a, d)) >= 0 &&
             movereg(R, VI(i->a)->ty, d, a) &&
             newitem(R, stidx("%s_%d", f->st, d)) >= 0;
    case 'b':
      if (!isf) {
        if ((b = vireg(V, i->b, d == ISCR ? 7 : ISCR)) < 0) return 0;
        if (b == d) { b = vireg(V, i->a, ISCR); a = d; }  /* (any order) */
        else a = vireg(V, i->a, d);
        return a >= 0 && b >= 0 && movereg(R, TY_INT, d, a) &&
               newitem(R, stidx("%s_%d_%d", f->st, d, b)) >= 0;
      }
      if ((a = vfreg(V, i->a, 7)) < 0 || !movereg(R, TY_FLT, 7, a)) return 0;
      if (ISK(i->b)) k = kitem(R, stidx("%s_7_k", f->st), poolf(R, knum(V, i->b)));
      else if (VHASREG(i->b)) k = newitem(R, stidx("%s_7_%d", f->st, V->loc[i->b])) >= 0;
      else k = slotitem(R, stidx("%s_7_m", f->st), -1 - V->loc[i->b]) >= 0;
      return k && movereg(R, TY_FLT, d, 7);
    case '7':
      return (a = vfreg(V, i->a, 7)) >= 0 && movereg(R, TY_FLT, 7, a) &&
             exititem(R, newitem(R, stidx("%s_%d_7", f->st, d)),
                      vexitref(V, i->d, EX_GUARD));
    default:  /* a C function: the floats that are needed after it are saved */
      for (u = 1; u < V->n; u++)
        if (V->loc[u] >= k && VISFLT(u) && V->pos[u] < V->pos[r] &&
            V->end[u] > V->pos[r]) k = V->loc[u] + 1;
      if (i->b == 0) t = NULL;
      else if (ISK(i->b)) {
        if (!kitem(R, stidx("t2_imov_%d_k", ISCR), poolf(R, knum(V, i->b)))) return 0;
      }
      else if (VHASREG(i->b)) {
        if (newitem(R, stidx("t2_vbits_5_%d", V->loc[i->b])) < 0) return 0;
      }
      else if (vget(V, i->b, 7) < 0 || newitem(R, stidx("t2_vbits_5_7")) < 0) return 0;
      if ((a = vfreg(V, i->a, 7)) < 0 || !movereg(R, TY_FLT, 7, a)) return 0;
      b = f->how == 'm' && ISK(i->b) && knum(V, i->b) != 0 && ispow2f(knum(V, i->b));
      if (!(t = item(R, stidx("t2_%s_%d", i->b == 0 ? "fcall1" : f->how != 'm' ?
                              "vcall2_5" : b ? "vcallp_5" : "vcallm_5", k)))) return 0;
      t->pc0 = ADDR(f->f);
      if (b) t->kc = poolf(R, 1 / knum(V, i->b));
      return movereg(R, TY_FLT, d, 7);
  }
}

static int vinscode (VC *V, VR r) {
  TR *R = V->R;
  const VIns *i = VI(r);
  Item *t = NULL;
  int mem = V->loc[r] < 0 && V->loc[r] != VNOLOC;
  int d = !mem ? V->loc[r] : VISFLT(r) ? 7 : ISCR, a, b, c, ok = 1;
  char n[2];
  switch (i->op) {
    case VO_SLOT:
      if (i->ty <= TY_TAB)
        ok = exititem(R, slotitem(R, stidx("t2_ld%c_%d", TYC(i->ty), d), i->k),
                      vexitref(V, i->d, EX_GUARD));
      else {
        ok = vtagitem(R, VEITHER(i->ty) ? JIT_ST_tm_vise : JIT_ST_tm_vis, i->k,
                      vtags[i->ty]);
        if (!ok || !exititem(R, R->nitems - 1, vexitref(V, i->d, EX_GUARD))) return 0;
        if (i->ty == TY_NIL) return 1;
        if (i->ty == TY_BOOL)
          ok = slotitem(R, JIT_ST_tm_vbool_5, i->k) >= 0 && movereg(R, TY_INT, d, ISCR);
        else ok = slotitem(R, stidx("t2_lmi_%d", d), i->k) >= 0;
      }
      if (mem && -1 - V->loc[r] == i->k) return ok;
      break;
    case VO_ADD: case VO_SUB: case VO_MUL: case VO_DIV: case VO_MOD: case VO_IDIV:
    case VO_BAND: case VO_BOR: case VO_BXOR: case VO_SHL: case VO_SHR: case VO_NEG:
    case VO_I2F: case VO_LAST:
      ok = VISFLT(r) ? vfltop(V, i, d) : vintop(V, i, d); break;
    case VO_LIB: case VO_LIBX: ok = vlibcode(V, r, d); break;
    case VO_UPV:
      if (!(t = item(R, stidx("tm_vupv_%d", d)))) return 0;
      t->uvb = UPVOFF(i->k); break;
    case VO_PTR:
      if ((a = vireg(V, i->a, ISCR)) < 0 ||
          !(t = item(R, stidx("tm_vgeti_%d_k_%d", d, a)))) return 0;
      t->a = (uint32_t)i->k; break;
    case VO_LEN:
      if ((a = vireg(V, i->a, ISCR)) < 0) return 0;
      ok = exititem(R, newitem(R, stidx("tm_vlen_%d_%d", d, a)),
                    vexitref(V, i->d, EX_GUARD));
      break;
    case VO_LOAD:
      if (i->ty == TY_BOOL) {
        if (!vplace(V, i->a, i->b, &a, n) ||
            !(t = item(R, stidx("tm_vgetb_5_%s_%d", n, a)))) return 0;
        t->a = (uint32_t)i->k;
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
    case VO_BOUND: case VO_TAG:
      if (!vplace(V, i->a, i->b, &a, n) ||
          !(t = item(R, stidx(i->op == VO_BOUND ? "tm_vbnd_%s_%d" :
                              VEITHER(i->ty) ? "tm_vtage_%s_%d" : "tm_vtag_%s_%d",
                              n, a)))) return 0;
      t->a = (uint32_t)i->k;
      if (i->op == VO_TAG) { t->baked = 1; t->bn[0].off = vtags[i->ty]; }
      break;
    case VO_ALL:
      b = i->b ? vireg(V, i->b, ISCR) :
          kitem(R, stidx("t2_imov_%d_k", ISCR), pooli(R, 0)) ? ISCR : -1;
      if (b < 0 || !movereg(R, TY_INT, ISCR, b) || (a = vireg(V, i->a, 7)) < 0)
        return 0;
      n[0] = 'k'; n[1] = 0;
      if (!ISK(i->c)) {
        if ((c = vireg(V, i->c, VHASREG(i->a) ? 7 : 6)) < 0) return 0;
        n[0] = (char)('0' + c);
      }
      if (!(t = item(R, stidx("tm_vall_5_%d_%s", a, n)))) return 0;
      if (ISK(i->c)) t->kc = pooli(R, KINT(i->c));
      t->ko = (uint32_t)(i->k & 255); t->a = (uint32_t)(i->k >> 8);
      t->baked = 1; t->bn[0].off = vtags[i->ty];
      break;
    case VO_RUN:
      b = i->b == 0 ? -1 : vireg(V, i->b, ISCR);
      if (b < 0 || !movereg(R, TY_INT, ISCR, b) || (a = vireg(V, i->a, 7)) < 0 ||
          !(t = item(R, stidx(VEITHER(i->k) ? "tm_vrune_5_%d" : "tm_vrun_5_%d", a)))) return 0;
      t->baked = 1; t->bn[0].off = vtags[i->k];
      t->x0 = vexitref(V, i->d, EX_GUARD);
      if (!movereg(R, TY_INT, d, ISCR)) return 0;
      t = NULL;
      break;
    case VO_ITEM:
      if ((b = vireg(V, i->b, ISCR)) < 0 || (a = vireg(V, i->a, 7)) < 0 ||
          !(t = item(R, stidx("tm_vitem_%d_%d", b, a)))) return 0;
      t->ra = SLOTS(i->k); break;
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
      Ref x = vexitref(V, i->d, EX_T1);
      if (x.v < 0 || !(t = item(R, JIT_ST_t2_room_1))) return 0;
      R->exits[x.v].room = NEEDROOM(i->k + LUA_MINSTACK, 1);
      t->a = SLOTS(i->k + LUA_MINSTACK); t->x0 = x;
      return 1;
    }
    case VO_FIT:
      if ((a = VISFLT(i->a) ? vfreg(V, i->a, 7) : vireg(V, i->a, ISCR)) < 0 ||
          !(t = item(R, stidx("tm_vfit%c_%d", TYC(i->ty), a)))) return 0;
      break;
    case VO_NZ:
      if ((a = vireg(V, i->a, ISCR)) < 0 ||
          !(t = item(R, stidx("t2_idivchk_%d", a)))) return 0;
      break;
    case VO_NN: case VO_IS:
      if ((a = vireg(V, i->a, ISCR)) < 0) return 0;
      if (!kitem(R, stidx(i->op == VO_NN ? "t2_icmp_lt_%d_k" : "t2_icmp_neq_%d_k", a),
                 pooli(R, i->op == VO_NN ? 0 : KINT(i->b)))) return 0;
      R->items[R->nitems - 1].target = vexitref(V, i->d, EX_GUARD);
      return 1;
    default: return fail(R, "v:operation");
  }
  if (!ok) return 0;
  if (t && VISCHK(i->op)) t->x0 = vexitref(V, i->d, EX_GUARD);
  if (mem) return vput(V, r, d);
  return 1;
}

/* the values of block 'to' that depend on the way: all at once, from 'b' */
static int vmoves (VC *V, int b, int to) {
  TR *R = V->R;
  struct { VR v, src; int f, to, from; } m[2 * 8];  /* from: a register, or -1 */
  int n = 0, k, j, d, way = V->bl[to].pred[0] != b;
  VR r, q;
#define FROM(r)	(way ? VI(r)->b : VI(r)->a)
  for (r = V->bl[to].phi; r; r = VI(r)->next) {
    VR s = FROM(r);
    if (V->need[r] < 2 || s == r || s == 0) continue;
    if (VHASREG(r)) {
      if (!ISK(s) && V->loc[s] == V->loc[r]) continue;
      m[n].v = r; m[n].src = s; m[n].f = VISFLT(r); m[n].to = V->loc[r];
      m[n++].from = !ISK(s) && VHASREG(s) ? V->loc[s] : -1;
      continue;
    }
    for (q = V->bl[to].phi; q; q = VI(q)->next)  /* (those in memory come first) */
      if (V->need[q] >= 2 && q != r && FROM(q) == r) return fail(R, "v:moves");
    d = VISFLT(r) ? vfreg(V, s, 7) : vireg(V, s, ISCR);
    if (d < 0 || !vput(V, r, d)) return 0;
  }
  while (n > 0) {
    for (k = 0; k < n; k++) {  /* one whose register no other needs */
      for (j = 0; j < n; j++)
        if (j != k && m[j].f == m[k].f && m[j].from == m[k].to) break;
      if (j == n) break;
    }
    if (k == n) {  /* a circle */
      k = 0; d = m[k].f ? 7 : ISCR;
      if (!movereg(R, m[k].f ? TY_FLT : TY_INT, d, m[k].to)) return 0;
      for (j = 0; j < n; j++)
        if (m[j].f == m[k].f && m[j].from == m[k].to) m[j].from = d;
    }
    d = m[k].from >= 0 ? m[k].from :
        m[k].f ? vfreg(V, m[k].src, m[k].to) : vireg(V, m[k].src, m[k].to);
    if (d < 0 || !movereg(R, m[k].f ? TY_FLT : TY_INT, m[k].to, d)) return 0;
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

/* add 'k' to 'v' where it lives; the register that has it, plus 1 */
static int vstep (VC *V, VR v, int k) {
  int d = vireg(V, v, ISCR);
  Item *t;
  if (d < 0 || !(t = item(V->R, stidx("t2_iop_add_%d_%d_k", d, d)))) return 0;
  t->a = (uint32_t)k;
  return VHASREG(v) || vput(V, v, d) ? d + 1 : 0;
}

/* block 'b'; '*next': the one that comes after it */
static int vblockcode (VC *V, int b, int *next) {
  TR *R = V->R;
  VBlock *B = &V->bl[b];
  int to = B->succ[0], it;
  Item *t;
  VR r;
  *next = -1;
  R->stubs[b].item = R->nitems;
  for (r = B->first; r; r = VI(r)->next)
    if (V->need[r] >= 2 && VI(r)->op < VO_CMP &&
        VI(r)->op != VO_NOP && !vinscode(V, r)) return 0;
  switch (B->term) {
    case VT_EXIT: return jump(R, vexitref(V, B->snap, B->kind));
    case VT_CMP:
      *next = B->succ[B->likely];
      return vcmpcode(V, B, VI(B->last));
    case VT_LOOP: {
      const VIns *i = VI(B->last);
      int early = vearly(V, b, to);
      if (!exititem(R, newitem(R, JIT_ST_t2_poll), vexitref(V, B->snap, EX_INTERP)) ||
          (early && !vmoves(V, b, to))) return 0;
      if (VHASREG(i->a) && VHASREG(i->b)) {
        if (!(t = item(R, stidx("tm_vloop_%d_%d", V->loc[i->a], V->loc[i->b])))) return 0;
        t->a = (uint32_t)i->k;
      }
      else {
        if (!vstep(V, i->b, i->k) || (it = vstep(V, i->a, -1)) == 0 ||
            !kitem(R, stidx("t2_icmp_neq_%d_k", it - 1), pooli(R, -1))) return 0;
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
  Ref room;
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
  if (V->nspill) {
    if ((b = newitem(R, JIT_ST_tr_roomn_1)) < 0) return 0;
    R->items[b].a = SLOTS(R->nr + V->nspill);
    R->items[b].x1 = room = vexitref(V, 1, EX_INTERP);
    if (room.v < 0) return 0;
    R->exits[room.v].room = NEEDROOM(R->nr + V->nspill + 1, 0);
    R->r->nlack = T2_LACKS;  /* (at once) */
  }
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
      if (V->need[r] >= 2 && VI(r)->b == i->b && !luaJ_mutated("t2.val.index")) back = i->k;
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
  static const char *const N[] = {"nop","k","slot","phi","add","sub","mul","div","mod","idiv",
    "band","bor","bxor","shl","shr","neg","i2f","lib","num","last","upv","ptr","len","run","libx","load","store","bound","tag",
    "all","lid","key","room","nz","nn","fit","is","item","fn","ccalls","closed","cmp","loop"};
  int b, j, ph; VR r;
  for (b = 0; b < V->nb; b++) {
    VBlock *B = &V->bl[b];
    fprintf(stderr, "B%d idom %d loop %d pred %d %d end %d\n", b, B->idom, B->loop, B->pred[0], B->pred[1], V->bpos[b]);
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

/* the whole region: its code, or NULL: for the other compiler */
static unsigned char *vregion (TR *R) {
  static int off = -1;
  VC *V;
#if defined(VDUMP)
  int s;
#endif
  if (off < 0) {
    const char *e = getenv("LUA_JIT_VAL");
    off = (e != NULL && *e == '0');
  }
  if (off || R->v->nfb > 0 || (V = (VC *)tmem(R, sizeof(VC))) == NULL) return NULL;
  V->R = R; V->nn = R->p->maxstacksize;
  if (!vscan(V)) return NULL;
  V->ir = (VIns *)tmemraw(R, VMAXIR * sizeof(VIns));
  V->ex = (void **)tmemraw(R, VMAXIR * sizeof(void *));
  V->kv = (uint64_t *)tmemraw(R, VMAXIR * sizeof(uint64_t));
  V->bl = (VBlock *)tmemraw(R, VMAXBL * sizeof(VBlock));
  V->lp = (VLoop *)tmemraw(R, VMAXLOOP * sizeof(VLoop));
  V->sn = (VSnap *)tmemraw(R, VMAXSN * sizeof(VSnap));
  V->se = (VSlot *)tmemraw(R, VMAXSE * sizeof(VSlot));
  V->pend = (VPend *)tmemraw(R, VMAXPEND * sizeof(VPend));
  if (R->why) return NULL;
  if (vbuild(V) && vneeds(V) && vregs(V) &&
#if defined(VDUMP)
      (vdump(V), 1) &&
#endif
      vcode(V) && force(R)) {
    R->pc = R->h;
#if defined(VDUMP)
    for (s = 0; s < R->nitems && R->items[s].role < 2; s++) {
      Item *t = &R->items[s]; int q;
      for (q = 0; q < V->nb + V->nl; q++) if (R->stubs[q].item == s) fprintf(stderr, " B%d:", q);
      fprintf(stderr, " %d %s a=%d", s, luaJ_stencilname(t->st), (int)t->a);
      if (t->target.kind) fprintf(stderr, " -> %c%d", "NnBXIA"[t->target.kind], t->target.v);
      if (t->x0.kind) fprintf(stderr, " x%d", t->x0.v);
      fprintf(stderr, "\n");
    }
#endif
    return finish(R);
  }
  return NULL;
}

/* }====================================================== */
