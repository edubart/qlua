/*
** $Id: ljit_r_tr.c $
** Copy-and-patch JIT, tier 2: the region compiler (overview: ljit_t2.h)
** See Copyright Notice in lua.h
**
** A region is a range of pcs [h, e] closed by a back-edge, or a function's
** body.  This file has what is around the compiler of ljit_r_val.h: its memory,
** the items of code and their addresses ('finish'), the versions of a region and
** what failed checks teach the next one ('learnown').
**  ljit_r_val.h    from bytecode to values, and from those to items; it
**                  includes the other ljit_r_v*.h
**  ljit_r_vck.h, ljit_r_force.h    test builds only: what the compiler believes
**                  is checked when the code runs, and checks fail on purpose
*/

#define ljit_r_tr_c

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


/* types of values; the others: ljit_r_val.h */
#define TY_UNK	0
#define TY_INT	1
#define TY_FLT	2
#define TY_TAB	3

#define TR_MAXPC	1200	/* longest region (instructions) */
#define ISCR	5	/* the scratch register of integers: for the items of one
			   instruction, up to a call */


/*
** {======================================================
** What failed checks taught
** =======================================================
*/

/* 'why' says which check failed: the address of its instruction, and in the last two
   bits what it expected; or a SlotWhy; with these: */
#define OWN_SLOT	((uint64_t)1 << 63)	/* a SlotWhy; in the key of a fact: the
				   register of bit 48 on, before the instruction */
#define OWN_GROW	((uint64_t)1 << 61)	/* a store that was none after the last item */
#define OWN_TMP		((uint64_t)1 << 62)	/* the value is in the slot of bit 48 on */
#define OWN_WAY		((uint64_t)1 << 60)	/* no check: a rare way to there */
#define OWN_FAR		((uint64_t)1 << 59)	/* a loop does not reach all of its items */
#define OWN_ANY		((uint64_t)1 << 47)	/* the type of a value that had several */
/* bits of TRFact.here, after those for what was expected */
#define OWN_AGAIN	16
#define OWN_SET		32	/* a store may be of any item */
#define OWN_STUCK	64	/* nothing that was tried helped */
#define OWN_EACH	128	/* each item is checked when the loop gets there */

typedef struct TRFact {
  const void *key;     /* the place of the check: 'why' without what was expected */
  const Proto *callee; /* the CALL at 'key' was once of this one (a fact of its own
                          for each; only compared); else NULL */
  uint32_t tag;        /* 0x100 and the tag that was there last, or 0 */
  int types;           /* of a slot: the types that it did not have, or had */
  int here;            /* see above; of a 'callee': how often it was new */
} TRFact;

#define MAXCALLEE	4	/* functions to choose among at a CALL */
#define MAXINHERIT	16
#define MAXFAILED	12
#define MAXSEEN	32	/* (the last one is for all others: NEVERSEEN) */

/* what fails at a check of a slot */
typedef struct SlotWhy {
  struct SlotWhy *next;
  uint64_t key;        /* of the fact ('vslotkey') */
  int slot;            /* in the region's frame */
  int bit, ty;         /* the bit of 'here'; the type that it did not have, or 0 */
} SlotWhy;
#define SLOTWHY(why)	((const SlotWhy *)(uintptr_t)((why) & ~OWN_SLOT))

/* one compiled version of a region */
typedef struct TRVer {
  struct TRVer *next;
  unsigned char *code;
  size_t size;
  struct TRGuard *guards;
  struct VTpl *tpls;
  SlotWhy *whys;
  int nseen;
  unsigned long seen[MAXSEEN];  /* 'luaJ_changes' when all that leads to a
                                   method was looked at */
  int nfailed;
  struct { uint64_t why; int tag, n; } failed[MAXFAILED];  /* its checks: with what
                                   tag last, and how often */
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

/* }====================================================== */


/*
** {======================================================
** The state of a compilation
** =======================================================
*/

/* checked builds: LUA_JIT_T2REGS=N: at most N registers per class */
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
  int sn;              /* its 'VSnap' */
  int pushed, item;
  int room;            /* for a lack of CallInfos or stack slots, maybe (NEEDROOM) */
  uint64_t why;        /* the check that comes here, to be learned */
} Exit;
enum { EX_T1, EX_INTERP, EX_GUARD };

#define TR_MAXFN	40
typedef struct TRChunk { struct TRChunk *next; size_t size; } TRChunk;

typedef struct TR {
  lua_State *L;
  Proto *p; LClosure *cl; StkId base;  /* the running function, and its frame */
  JitT2Ref *r; TRVer *v;
  int h, e;
  const Proto *fn[TR_MAXFN]; int nfn;  /* functions whose code is in the region */
  int usesci;                     /* a value is in the register of 'ci' */
  int pc, role, pop;              /* of the items emitted now; the frame pushed */
  Item *items; int nitems, maxitems;
  Exit *exits; int nexits, maxexits;
  int *stubs; int nstubs;         /* the first item of each block, or -1 */
  uint64_t *pool; int npool, maxpool;  /* constants, before the code */
  TRChunk *mem;                   /* chunks to free, the largest first */
  char *top; size_t left;         /* free space of the last one */
  const char *why;                /* it fails for this reason, or NULL */
} TR;

#define fail(R,msg)	((R)->why = (msg), 0)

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

/* a function whose code is in the region: it lives as long as that */
static int usesfn (TR *R, const Proto *p) {
  int k;
  for (k = 0; k < R->nfn; k++) if (R->fn[k] == p) return 1;
  if (R->nfn == TR_MAXFN) return fail(R, "too many functions");
  R->fn[R->nfn++] = p;
  return 1;
}

/* the value in slot 's' of the live frame, or NULL */
static const TValue *frameval (TR *R, int s) {
  return R->base + s < R->L->stack_last.p ? s2v(R->base + s) : NULL;
}

/* }====================================================== */


/*
** {======================================================
** Items of code
** =======================================================
*/

static int stidx (const char *fmt, ...) {
  char buf[64], *b = buf;
  uint32_t h = 0;  /* (its hash) */
  va_list ap;
#define ADDC(c)	(*b = (char)(c), h = h * 31 + (unsigned char)*b, b++)
  va_start(ap, fmt);
  for (; *fmt; fmt++) {
    lua_assert(b < buf + sizeof(buf) - 32);
    if (*fmt != '%') ADDC(*fmt);
    else if (*++fmt == 'c') ADDC(va_arg(ap, int));
    else if (*fmt == 's') {
      const char *t = va_arg(ap, const char *);
      while (*t) { ADDC(*t); t++; }
    }
    else {
      int d = va_arg(ap, int);
      lua_assert(*fmt == 'd' && -10 < d && d < 100);
      if (d < 0) { ADDC('-'); d = -d; }
      if (d > 9) { ADDC('0' + d / 10); d %= 10; }
      ADDC('0' + d);
    }
  }
  va_end(ap);
  *b = '\0';
#if defined(VDUMP)
  if (luaJ_findstencil(buf, h) < 0) fprintf(stderr, "no stencil %s\n", buf);
#endif
#undef ADDC
  return luaJ_findstencil(buf, h);
}

static Ref ref (int kind, int v) {
  Ref r; r.kind = kind; r.v = v; return r;
}

/* a new item with the stencil 'st': its index, or -1 */
static int newitem (TR *R, int st) {
  Item *it;
  if (st < 0) { R->why = "missing stencil"; return -1; }
  GROW(R, R->items, R->nitems, R->maxitems, Item, -1)
  it = &R->items[R->nitems];
  memset(it, 0, sizeof(*it));
  it->st = st;
  it->kc = -1; it->ko = 127;
  it->srcpc = R->pc; it->role = R->role;
  return R->nitems++;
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

/* item 'it' leaves through X0 to 'x' */
static int exititem (TR *R, int it, Ref x) {
  if (it < 0) return 0;
  R->items[it].x0 = x;
  return 1;
}

static int jump (TR *R, Ref to) {
  Item *t = item(R, JIT_ST_t2_jmp);
  if (t == NULL) return 0;
  t->target = to;
  return 1;
}

static int storeslot (TR *R, int ty, int reg, int slot) {
  return slotitem(R, stidx("t2_st%c_%d", "?ift"[ty], reg), slot) >= 0;
}

/* register 'd' := register 's', of type 'ty' */
static int movereg (TR *R, int ty, int d, int s) {
  return d == s || newitem(R, stidx(ty == TY_FLT ? "t2_fmov_%d_%d"
                                                 : "t2_imov_%d_%d", d, s)) >= 0;
}

/* is 'x' a power of 2 (or 0, or an infinity)?  A product with 1/x is then the
   same as a division by it, also for NaNs and the sign of 0 */
static int ispow2f (lua_Number x) {
  uint64_t b; memcpy(&b, &x, 8);
  return (b & (((uint64_t)1 << 52) - 1)) == 0 || luaJ_mutated("t2.div.pow2");
}

/* shift Id by the constant 'n', 0 to 63 */
static int shiftk (TR *R, const char *op, int d, lua_Integer n) {
  Item *t = item(R, stidx("t2_i%s_%d", op, d));
  if (t != NULL) t->a = (uint32_t)n;
  return t != NULL;
}

/*
** Id = Id % c or Id // c ('mod') for a constant c > 0: a mask or a shift
** when it is a power of 2, else a product (t2_imodk).  With 2^s < c < 2^(s+1)
** and m = floor(2^(64+s) / c) + 1, floor(n / c) is floor(n * m / 2^(64+s)) for
** all n < 2^63: m*c exceeds 2^(64+s) by c at most, so the product is too large
** by less than 1/c.  (And m < 2^64.)
*/
static int idivk (TR *R, int mod, int d, lua_Integer c) {
  int s = 63 - __builtin_clzll((unsigned long long)c);
  if ((c & (c - 1)) == 0)
    return mod ? kitem(R, stidx("t2_iop_band_%d_k", d), pooli(R, c - 1))
               : shiftk(R, "sar", d, s);
  else {
    uint64_t k[3];
    k[0] = (uint64_t)(((unsigned __int128)1 << (64 + s)) / (uint64_t)c) +
           !luaJ_mutated("t2.idivk.round");
    k[1] = (uint64_t)s; k[2] = (uint64_t)c;
    return kitem(R, stidx(mod ? "t2_imodk_%d" : "t2_idivk_%d", d), poolk(R, k, 3));
  }
}

/*
** The node of a key: its offset << 8 | lsizenode of the table, as in the inline
** caches; or 0: there is none.  0 there is node 0 of a table with one node; that is
** ONENODE here, a bit that no node has, which 'BARE' takes off
*/
#define ONENODE	(1u << 8)
#define BARE(nc)	((nc) & ~ONENODE)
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

/* the node 'nc' as number 'k' in the code of 't' */
static void bakenode (Item *t, int k, uint32_t nc) {
  t->bn[k].off = BARE(nc) >> 8; t->bn[k].lsz = nc & 0xff;
  if (t->baked <= (k > 0)) t->baked = 1 + (k > 0);
}

/* a new place for 'luaJ_changes' */
static uint64_t seenat (TR *R) {
  TRVer *v = R->v;
  if (v->nseen < MAXSEEN - 1) v->nseen++;
  else v->seen[v->nseen] = NEVERSEEN;
  return ADDR(&v->seen[v->nseen]);
}

/* }====================================================== */


/*
** {======================================================
** From items to code
** =======================================================
*/

static int resolveitem (TR *R, int it, Ref r) {
  switch (r.kind) {
    case K_NEXT: return it + 1;
    case K_STUB: return R->stubs[r.v];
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
        else if (item->t1 != NULL)
          hv = luaJ_t1hole(R->L, item->t1, item->t1pc, rel->id);
        else switch (rel->id) {
          case JIT_HOLE_RA: hv = item->ra; break;
          case JIT_HOLE_RB: hv = item->rb; break;
          case JIT_HOLE_A: case JIT_HOLE_B: hv = item->a; break;
          case JIT_HOLE_SC: hv = (uint64_t)(int64_t)(int32_t)item->a; break;
          case JIT_HOLE_UVB: hv = item->uvb; break;
          case JIT_HOLE_FSIZE: hv = (uint64_t)R->p->maxstacksize * sizeof(StackValue); break;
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

#if defined(TR_CHECK)
#include "ljit_r_force.h"
#else
#define force(R)	1
#endif

/* }====================================================== */


/*
** {======================================================
** Versions, and what checks that failed teach
** =======================================================
*/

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

/* the check 'why' failed for the CALL '*i': was it of a function that is new there? */
static int newcallee (lua_State *L, TRVer *v, const TRGuard *g, const Instruction *i) {
  const TValue *o;
  TRFact *f, *e = v->fact + v->nfact;
  int n = 0;
  if (i != g->pc) return 0;
  o = s2v(L->ci->func.p + 1 + g->slot + GETARG_A(*i));
  if (!ttisLclosure(o)) return 0;
  luaJ_keepfn(L, clLvalue(o));
  for (f = v->fact; f < e; f++)
    if (f->callee != NULL && f->key == i) {
      if (f->callee == clLvalue(o)->p) return f->here++ < 2;  /* (it was collected) */
      n++;
    }
  if (n == MAXCALLEE) return 0;
  v->nfact++;
  f->callee = clLvalue(o)->p; f->key = i;
  return 1;
}

static int vnewtype (TRFact *f, int tag);

/* (the version 'v' to be) the check 'why' failed; 'tag': what it saw; 'now': just now.
   0: nothing new */
static int learnown (lua_State *L, TRVer *v, const TRGuard *g, uint64_t why,
                     int tag, int now) {
  int bit = (why & OWN_FAR) ? OWN_EACH : (why & OWN_GROW) ? OWN_SET : 1 << (why & 3);
  int tmp = !(why & OWN_SLOT) && (why & OWN_TMP), ty = 0;
  int op = -1;  /* of its instruction */
  const void *key;
  TRFact *f;
  if (why & OWN_SLOT) {
    const SlotWhy *w = SLOTWHY(why);
    ty = w->ty; bit = w->bit; why = w->key;
  }
  if (tmp) why &= ((uint64_t)1 << 48) - 1;
  key = (const void *)(uintptr_t)(why & ~(OWN_GROW | OWN_FAR | 3));
  if (!(why & (OWN_SLOT | OWN_WAY | OWN_ANY)))
    op = GET_OPCODE(*(const Instruction *)key);
  if (op == OP_CALL || op == OP_TAILCALL) {
    if (!now) return 0;  /* (which function was that?) */
    if (newcallee(L, v, g, (const Instruction *)key)) return 1;
  }
  for (f = v->fact; f < v->fact + v->nfact; f++)
    if (f->callee == NULL && f->key == key) break;
  if (f == v->fact + v->nfact) { v->nfact++; f->key = key; }
  if (ty) f->types |= 1 << ty;
  if (tag >= 0) f->tag = 0x100u | (uint32_t)tag;
  if (tmp && op >= 0) {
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
  if (bit == OWN_STUCK && (f - v->fact >= g->v->nfact || !(g->v->fact[f - v->fact].here & OWN_AGAIN)))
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

/* the first version 'v' of region 'r' begins with what other regions of the function
   learned about its items: 'n' facts, at most */
static void inherit (TRVer *v, const JitT2Ref *r, int n) {
  const JitT2Proto *o = r->owner;
  const Instruction *code = o->p->code;
  const TRFact *f, *e;
  TRFact *q;
  int i;
  for (i = 0; i < o->n; i++) {
    if (o->r[i].ver == NULL) continue;
    for (f = o->r[i].ver->fact, e = f + o->r[i].ver->nfact; f < e; f++) {
      const Instruction *at = (const Instruction *)f->key;
      if (f->callee != NULL || at < code + r->head || at > code + r->end) continue;
      if (GET_OPCODE(*at) != OP_GETTABLE && GET_OPCODE(*at) != OP_GETI &&
          GET_OPCODE(*at) != OP_SETTABLE && GET_OPCODE(*at) != OP_SETI) continue;
      for (q = v->fact; q < v->fact + v->nfact && q->key != f->key; q++) ;
      if (q == v->fact + v->nfact) {
        if (v->nfact == n) return;
        *q = *f; v->nfact++;
      }
      else q->here |= f->here;
    }
  }
}

/* a version of region 'r' to be: the first one, or with the facts of the one that the
   guard 'g' is in and what failed there (all of it: that saves versions).  NULL:
   nothing new */
static TRVer *newver (lua_State *L, const JitT2Ref *r, const TRGuard *g) {
  int i, news = 0, n = g ? g->v->nfact + g->v->nfailed : MAXINHERIT;
  TRVer *v = (TRVer *)calloc(1, sizeof(TRVer) + (size_t)n * sizeof(TRFact));
  if (v == NULL) return NULL;
  if (g == NULL) { inherit(v, r, n); return v; }
  memcpy(v->fact, g->v->fact, (size_t)g->v->nfact * sizeof(TRFact));
  v->nfact = g->v->nfact;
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

/* }====================================================== */


#include "ljit_r_val.h"


/* compile region 'r' for the live frame 'ci', whose registers are in their slots: the
   first version, or one for the guard 'g'.  0: there is none */
int luaJ_tr_compile (lua_State *L, CallInfo *ci, JitT2Ref *r, const TRGuard *g) {
  Proto *p = r->owner->p;
  TR R_, *R = &R_;
  int k;
  unsigned char *code = NULL;
  void **kept = &luaJ_t2_stats(G(L)->jit)->mem;
  memset(R, 0, sizeof(*R));
  if (g == NULL) luaJ_keepfn(L, NULL);
  if ((R->v = newver(L, r, g)) == NULL) return 0;
  R->L = L; R->p = p; R->r = r; R->h = r->head; R->e = r->end;
  R->base = ci->func.p + 1; R->cl = clLvalue(s2v(ci->func.p));
  if ((R->mem = (TRChunk *)*kept) != NULL) {
    R->mem->next = NULL; *kept = NULL;
    R->top = (char *)(R->mem + 1); R->left = R->mem->size;
  }
  if (R->e - R->h + 1 > TR_MAXPC || p->maxstacksize > 250) R->why = "too large";
  else if (r->owner->work >= T2_MAXWORK && !luaJ_mutated("t2.work"))
    R->why = "too many regions";
  else {
    r->owner->work += (uint32_t)p->sizecode;
    code = vregion(R);
    for (k = 0; code != NULL && k < R->nfn; k++)
      if (!luaJ_t2_adddep(L, r, (Proto *)(uintptr_t)R->fn[k])) code = NULL;
  }
  if (luaJ_statson(L)) {
    const char *what = r->fun ? "function" : "loop";
    int line = luaG_getfuncline(p, r->head);
    if (code == NULL)
      fprintf(stderr, "[jit] tier2: reject %s at pc %d (line %d): %s\n",
              what, r->head + 1, line, R->why ? R->why : "?");
    else
      fprintf(stderr, "[jit] tier2: compiled %s at pc %d-%d (line %d): "
              "%d bytes, %d inlined, version %d\n", what, r->head + 1,
              r->end + 1, line, (int)R->v->size, R->nfn, r->nver + 1);
  }
  if (code == NULL) freever(G(L)->jit, R->v);
  else {
    JitT2Stats *t = luaJ_t2_stats(G(L)->jit);
    R->v->next = r->ver; r->ver = R->v; r->nver++; r->size += R->v->size;
    costadd(2, R->v->size);
    t->ncompiled++; t->ninlcomp += (R->nfn > 0);
    r->entry = code; luaJ_t2_relink(r, code);
  }
  while (R->mem != NULL) {
    TRChunk *c = R->mem;
    R->mem = c->next;
    if (*kept == NULL && c->size <= TR_KEEP) *kept = c;
    else free(c);
  }
  free(R->items); free(R->exits); free(R->pool);
  return code != NULL;
}

/* how often guard 'g' fails before the region gets a version for it.  A compile takes time
   by its size.  Twice as long as in the version before: then a version learns from
   several of them */
static uint64_t worthwhile (lua_State *L, const JitT2Ref *r, const TRGuard *g) {
  uint64_t n = luaJ_threshold(L, 1), size = n * g->v->size;
  size = (size << (r->nver < 7 ? r->nver - 1 : 6)) >> 19;
  return size > n / 8 ? size : n / 8;
}

/* a check failed (all registers are in their slots); it goes on in tier 1.  When it keeps
   failing, the region gets a version for what was seen, which is entered from now on */
void luaJ_h_trdeopt (lua_State *L, CallInfo *ci, TRGuard *g) {
  JitT2Ref *r = g->r;
  r->ndeopt++;
  if (g->tried) return;
  notefailed(ci, g);
  if (++g->n < worthwhile(L, r, g) || g->n * 32 < r->nentry || r->state != T2S_ON ||
      (r->size >= T2_MAXCODE && !luaJ_mutated("t2.ver.cap"))) return;
  g->tried = 1;
  (void)costof(2, luaJ_tr_compile(L, ci, r, g));
}

void luaJ_tr_free (struct JitState *js, JitT2Ref *r) {
  while (r->ver != NULL) {
    TRVer *v = r->ver;
    r->ver = v->next;
    freever(js, v);
  }
}

#endif
