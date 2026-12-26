/*
** $Id: ljit_v_ir.c $
** The region compiler (ljit_v.h): the table of values: how one is made, folded, found again
** and placed
** See Copyright Notice in lua.h
*/

#define ljit_v_ir_c

#include "lprefix.h"

#include "lua.h"

#include "ljit.h"

#if defined(LUA_USE_JIT)

#include "ljit_v.h"


/* is the integer 'i' exact as a float, as all others up to it? */
int fitsf (lua_Integer i) {
  const lua_Unsigned m = (lua_Unsigned)1 << 53;
  return m + l_castS2U(i) <= 2 * m || luaJ_mutated("t2.cmp.fitk");
}

lua_Number knum (VC *V, VR r) {
  lua_Number x; memcpy(&x, &V->consts[VI(r)->k], sizeof(x)); return x;
}

int vdom (const VC *V, int a, int b) {
  while (b > a) b = V->blocks[b].idom;  /* (it is less) */
  return a == b;
}

/* the region cannot be compiled, nor if one instruction is left to tier 1: mostly a table
   has no more room */
int vfull (VC *V, const char *why) {
  V->full = 1;
  return fail(V->R, why);
}

int newblock (VC *V, int idom) {
  VBlock *b = &V->blocks[V->nblocks];
  if (V->nblocks >= VMAXBL - 1) return vfull(V, "v:blocks");
  memset(b, 0, sizeof(*b));
  b->idom = (VR)idom; b->loop = (VR)V->loop; b->era = V->st.era;
  b->depth = (VR)(V->nblocks > 0 ? V->blocks[idom].depth + 1 : 0);
  return V->nblocks++;
}

void vfall (VC *V, int b, int to) {
  V->blocks[b].term = VT_FALL; V->blocks[b].succ[0] = (VR)to;
  V->blocks[to].pred[V->blocks[to].np++] = (VR)b;
}

void vwant (VC *V, VR r, int ty) {
  if (VGUESSED(r) && VI(r)->guess == 0) {
    VI(r)->ty = (unsigned char)ty; V->example[r] = NULL;
  }
}

VR append (VC *V, int op, int ty, int a, int b, int c, int k, int block) {
  VIns *i = &V->ir[V->nir];
  if (V->nir >= VMAXIR - 1) return (VR)!vfull(V, "v:values");
  memset(i, 0, sizeof(*i));
  i->op = (unsigned char)op; i->ty = (unsigned char)ty;
  i->a = (VR)a; i->b = (VR)b; i->c = (VR)c; i->k = k; i->block = (VR)block;
  i->from = V->frame << 24 | V->pc;
  if (op > VO_SLOT && op != VO_PUT) { VDECIDED(a); VDECIDED(b); VDECIDED(c); }
  i->prev = V->chain[op]; V->chain[op] = (VR)V->nir;
  V->example[V->nir] = NULL; V->itemty[V->nir] = 0;
  if (op == VO_PHI) { i->next = V->blocks[block].phi; V->blocks[block].phi = (VR)V->nir; }
  else if (op != VO_K && op != VO_OBJ) {
    VBlock *B = &V->blocks[block];
    VR *at = B->last ? &VI(B->last)->next : &B->first;
    if (B->last && VI(B->last)->op == VO_CMP) {  /* (a slot: before the end) */
      for (at = &B->first; *at != B->last; at = &VI(*at)->next) ;
      i->next = B->last;
    }
    else B->last = (VR)V->nir;
    *at = (VR)V->nir;
  }
  return (VR)V->nir++;
}

VR vconstbits (VC *V, int ty, uint64_t b) {
  VR r;
  for (r = V->chain[VO_K]; r; r = VI(r)->prev)
    if (V->consts[VI(r)->k] == b && VI(r)->ty == ty) return r;
  V->consts[V->nconsts] = b;
  return append(V, VO_K, ty, 0, 0, 0, V->nconsts++, 0);
}

/* the string 'key' */
VR vkname (VC *V, const TString *key) {
  VR r = vconstbits(V, TY_STR, ADDR(key));
  V->example[r] = (void *)(uintptr_t)key;
  return r;
}

VR vconstint (VC *V, lua_Integer i) { return vconstbits(V, TY_INT, (uint64_t)i); }

VR vconstflt (VC *V, lua_Number x) {
  uint64_t b; memcpy(&b, &x, 8); return vconstbits(V, TY_FLT, b);
}

/* the type of a value */
int vtypeof (const TValue *o) {
  int ty;
  for (ty = TY_NIL; o && ty > 0; ty--)
    if (vtags[ty] == (VEITHER(ty) ? rawtt(o) | 0x10 : rawtt(o)) && ty != TY_MIX)
      return ty;
  return 0;
}

/* a field that is read had a value with this tag: a type that was not seen there? */
int vnewtype (TRFact *f, int tag) {
  TValue u;
  int is;
  settt_(&u, cast_byte(tag));
  is = 1 << (isabstkey(&u) ? TY_POS : vtypeof(&u));  /* (nil, but inherited) */
  if (f->types & is) return 0;
  f->types |= is;
  return 1;
}

/* a constant; an object must not die before the region */
VR vconstval (VC *V, const TValue *o) {
  int ty = vtypeof(o);
  VR r = vconstbits(V, ty, ty == TY_NIL ? 0 : ty == TY_BOOL ? (uint64_t)ttistrue(o) :
                       l_castS2U(val_(o).i));
  if (iscollectable(o)) V->example[r] = gcvalue(o);
  return r;
}

/* two numbers of either type meet at the start of a block: floats, and what says
   that they are integers */
VR vphinum (VC *V, VR a, VR b, VR ta, VR tb, int blk) {
  if (a != b) a = append(V, VO_PHI, TY_FLT, a, b, 0, 0, blk);
  if (ta != tb) ta = append(V, VO_PHI, TY_INT, ta, tb, 0, 0, blk);
  return append(V, VO_NUM, TY_MIX, a, ta, 0, 0, blk);
}

/* the type that 'r' has if it is not nil, or 0: it may not be in a VO_OPT */
int voptty (const VC *V, VR r) {
  if (VI(r)->ty == TY_OPT) r = VI(r)->a;
  return VI(r)->ty <= TY_TAB ? VI(r)->ty : 0;
}

/* 'r', of type 'ty' or nil, or a VO_OPT: its value, and in 'is' if there is one */
VR voptof (VC *V, VR r, int ty, VR *is) {
  VDECIDED(r);
  if (VI(r)->ty == TY_OPT) { *is = VI(r)->b; return VI(r)->a; }
  *is = vconstint(V, VI(r)->ty != TY_NIL);
  return VI(r)->ty == TY_NIL ? vconstbits(V, ty, 0) : r;
}

/* 'u' and 'v', each of type 'ty' or nil, meet at the start of block 'blk' */
VR vphiopt (VC *V, VR u, VR v, int ty, int blk) {
  VR x, a, b;
  x = VI(u)->ty == TY_NIL ? v : u;
  x = VI(x)->ty == TY_OPT ? VI(x)->a : x;
  u = voptof(V, u, ty, &a); v = voptof(V, v, ty, &b);
  u = append(V, VO_PHI, ty, u, v, 0, 0, blk);
  V->example[u] = V->example[x];
  if (a != b) a = append(V, VO_PHI, TY_INT, a, b, 0, 0, blk);
  return append(V, VO_OPT, TY_OPT, u, a, 0, 0, blk);
}

/* the current way is one where the VO_OPT 'r' has a value ('is'), or has none */
VR vsettle (VC *V, VR r, int is) {
  VR v = VI(r)->a;
  int s;
  if (!is) v = append(V, VO_NONE, TY_NIL, r, 0, 0, 0, V->st.block);
  else if (VI(v)->ty == TY_TAB) {  /* (its loads must not go before the test) */
    v = PUREG(VO_SOME, TY_TAB, v, 0, r, vhere(V, V->st.block));
    V->example[v] = V->example[VI(r)->a];
  }
  for (s = 0; s < V->top; s++) {
    VR q = V->st.s[s];
    if (q == r || (q != VDEAD && (q & VLAZY) && V->loops[q & 0xff].phiof[s] == r))
      V->st.s[s] = v;
  }
  return is ? v : vconstbits(V, TY_NIL, 0);
}

/* the value of any type that 'r' is, or was before its type was asked for ('vtyped_'); or 0 */
VR vanyof (const VC *V, VR r) {
  if (VI(r)->op == VO_NUM) r = VI(r)->a;
  if (VI(r)->op == VO_TMP) r = VI(r)->a;
  return VI(r)->ty == TY_WAYS ? r : 0;
}

/* where two ways meet that 'vsettle' parted: what 'u' and 'v' were before, or 0 */
VR vunsettle (const VC *V, VR u, VR v) {
  VR r;
  if (u == 0 || v == 0 || u == VDEAD || v == VDEAD || ((u | v) & VLAZY)) return 0;
  if ((r = vanyof(V, u)) != 0 && r == vanyof(V, v)) return r;
  if (VI(u)->op == VO_NONE) { VR t = u; u = v; v = t; }
  if (VI(v)->op != VO_NONE) return 0;
  r = VI(v)->a;
  return u == VI(r)->a || (VI(u)->op == VO_SOME && VI(u)->k == r) ? r : 0;
}

/* is 'r' in slot 's' of the memory, as in the whole era? */
int vinslot (const VC *V, VR r, int s) {
  if (VI(r)->op == VO_NUM) r = VI(r)->a;
  if (VI(r)->op == VO_OPT) r = VI(r)->b;  /* (a VO_SLOTV has this one with it) */
  return (VI(r)->op == VO_SLOT || VI(r)->op == VO_SLOTN || VI(r)->op == VO_SLOTIS ||
          VI(r)->op == VO_SLOTA) &&
         VI(r)->k == s;
}

/* What a slot has to hold: a type, or, a step up from that, TY_MIX: an integer or a
   float; TY_OPT + a type: that or nil; TY_WAYS: anything */
int vrange (const VC *V, VR r) {
  return VI(r)->ty == TY_OPT ? TY_OPT + voptty(V, r) : VI(r)->ty;
}

/* the least one for both 'a' and 'b' (0: nothing) */
int vjoin (int a, int b) {
  int x = a >= TY_OPT ? a - TY_OPT : a == TY_NIL ? 0 : a;
  int y = b >= TY_OPT ? b - TY_OPT : b == TY_NIL ? 0 : b;  /* (without the nil) */
  if (a == b || b == 0) return a;
  if (a == 0) return b;
  if ((ISNUMTY(a) || a == TY_MIX) && (ISNUMTY(b) || b == TY_MIX)) return TY_MIX;
  if ((x == 0 || y == 0 || x == y || luaJ_mutated("t2.val.optopt")) &&
      x <= TY_TAB && y <= TY_TAB) return TY_OPT + (x ? x : y);
  return TY_WAYS;
}

/* the value that slot 's' has at the start of each turn of 'L'.  Its next one comes
   in 'vclose' */
static VR vloopphi (VC *V, VLoop *L, int s) {
  const VFrame *F = &V->frames[L->frame];
  const unsigned char *want = F->seen[L->head - F->scan->head].want;
  VR in = vread(V, &L->in, s), r, x, tag;
  int ty = vjoin(vrange(V, in), want && s < VFLD ? want[s] : 0);
  if (ty == TY_WAYS) {
    r = append(V, VO_ANY, TY_WAYS, 0, 0, 0, vtospare(V, in, L->pre), L->first);
    V->itemty[r] = VI(in)->ty == TY_WAYS ? V->itemty[in] : TY_NIL;
  }
  else if (ty > TY_OPT) {
    x = voptof(V, in, ty - TY_OPT, &tag);
    x = append(V, VO_PHI, ty - TY_OPT, x, 0, 0, 0, L->first);
    V->example[x] = V->example[in];
    tag = append(V, VO_PHI, TY_INT, tag, 0, 0, 0, L->first);
    r = append(V, VO_OPT, TY_OPT, x, tag, 0, 0, L->first);
  }
  else if (ty == TY_MIX) {
    int f = V->frame, cur = V->loop;
    V->frame = L->frame; V->loop = L->outer;
    x = vfloatof(V, in, &L->in, L->head, &tag);
    V->frame = f; V->loop = cur;
    r = vphinum(V, x, 0, tag, 0, L->first);
  }
  else r = append(V, VO_PHI, ty, in, 0, 0, 0, L->first);
  V->example[r] = V->example[in];
  return r;
}

/* the first of 'n' new spare slots, or 0: there are too many.  (Slot 0 is that of a VO_GET) */
int vnewspare (VC *V, int n) {
  int k = V->tmp ? V->tmp : 1;
  if (k + n > VMAXSPARE) return fail(V->R, "v:types");
  V->tmp = k + n;
  return k;
}

/* the value that slot 's' has in the memory of era 'e': found again, or made at its start */
static VR vslot (VC *V, int e, int s) {
  static const unsigned char ops[] = {VO_SLOT, VO_NUM, VO_OPT, VO_SLOTA};
  int b = V->eras[e].block, j, ty, opt;
  TRFact *f;
  void *ex;
  VR r, is;
  for (j = 0; j < 4; j++)
    for (r = V->chain[ops[j]]; r >= V->eras[e].from; r = VI(r)->prev)
      if (vinslot(V, r, s) && V->blocks[VI(r)->block].era == e) return r;
  ty = vslottype(V, e, s, &ex, &f, &opt);
  if (ty == 0) {  /* it had several */
    const TValue *o = frameval(V->R, s);
    int k;
    if (f == NULL) V->R->why = "v:slot type";
    if (f == NULL || (k = vnewspare(V, 1)) == 0) return 1;
    r = append(V, VO_SLOTA, TY_WAYS, 0, 0, 0, s, b);
    VI(r)->d = (VR)k;
    V->itemty[r] = (unsigned char)vtypeof(o);  /* (a guess) */
    V->example[r] = (o && (iscollectable(o) || ttislcf(o))) ? val_(o).p : NULL;
    return r;
  }
  if (ty == TY_OPT) {
    is = append(V, VO_SLOTIS, TY_INT, 0, 0, opt, s, b);
    VI(is)->exit = V->eras[e].snap;
    r = append(V, VO_SLOTV, opt, 0, 0, 0, s, b);
    V->example[r] = ex;
    return append(V, VO_OPT, TY_OPT, r, is, 0, 0, b);
  }
  r = append(V, ty == TY_MIX ? VO_SLOTN : VO_SLOT, ty == TY_MIX ? TY_FLT : ty, 0, 0, 0, s, b);
  VI(r)->exit = V->eras[e].snap; V->example[r] = ex;
  if (f != NULL) VI(r)->guess = VG_LEARNED;
  if (ty != TY_MIX) return r;
  is = append(V, VO_SLOTI, TY_INT, 0, 0, 0, s, b);
  return append(V, VO_NUM, TY_MIX, r, is, 0, 0, b);
}

/* the value of slot 's' in the state 'q'.  Those of a loop are made here, when
   they are asked for the first time */
VR vread (VC *V, VState *q, int s) {
  VR r = q->s[s];
  if (r == VDEAD) return (VR)!vfull(V, "v:dead");
  if (r & VLAZY) {
    VLoop *L = &V->loops[r & 0xff];
    if (L->phiof[s] == 0) {
      L->phiof[s] = vloopphi(V, L, s);
      L->slots[L->nphi++] = (unsigned char)s;
    }
    return L->phiof[s];
  }
  if (r != 0) return VI(r)->op == VO_NONE ? vconstbits(V, TY_NIL, 0) : r;
  return vslot(V, V->blocks[q->block].era, s);
}

/* the same in the state now, but for one of any type: that has the type that it had when a
   check failed here, or that a test of 'type' asked for */
VR vnotany (VC *V, int s) {
  VR r = RDS(s), any = r, sn;
  const TRFact *f;
  int ty = V->itemty[r], j;
  if (VI(r)->ty != TY_WAYS || V->R->why) return r;
  if ((f = vfactat(V, siteof(VF->code + V->pc, AT_OPERAND))) != NULL) {
    TValue u;
    settt_(&u, cast_byte(f->tag));
    ty = (f->failed & FAILED_AGAIN) ? 0 : vexpect(f, vtypeof(&u));
  }
  else if (ty == 0) ty = TY_FLT;  /* (it will tell) */
  if (ty == 0) { V->R->why = "v:any"; return 1; }
  sn = vsnapnow(V);
  j = V->nir;
  r = vtmp(V, any, 0, ty, sn);
  if (V->R->why) return 1;
  if (ty == V->itemty[any]) V->example[j] = V->example[any];
  for (j = 0; j < V->top; j++) if (V->st.s[j] == any) V->st.s[j] = r;
  return r;
}

/* the slots from 'lo' on whose bits are in 'l' have in 'q' what they must have
   after an exit */
static void vsnapslots (VC *V, VState *q, int lo, uint64_t l) {
  for (; l != 0; l >>= 1, lo++) {
    VR r = q->s[lo];
    if (!(l & 1) || r == 0) continue;
    if (r == VDEAD) { vfull(V, "v:dead"); continue; }
    r = vread(V, q, lo);
    if (vinslot(V, r, lo)) continue;
    V->snapslots[V->nsnapslots].s = (VR)lo;
    V->snapslots[V->nsnapslots++].v = VPAIR(r) ? VI(r)->a : r;
    if (VPAIR(r)) {
      V->snapslots[V->nsnapslots].s = (VR)(VPAIR(r) | lo);
      V->snapslots[V->nsnapslots++].v = VI(r)->b;
    }
  }
}

/* an exit to 'pc' of the frame with the slots of 'q' */
VR vsnap (VC *V, int pc, VState *q) {
  const VFrame *F = VF;
  int at = V->nsnapslots, n = V->nsnaps, open = q->open == VOPENMEM ? 0 : q->open;
  uint64_t l = vlivemask(V, q, pc);
  if (n >= VMAXSN - 1 || at >= VMAXSE - 2 * VNAMES) return !vfull(V, "v:exits");
  vsnapslots(V, q, F->off, l);
  for (; F->parent >= 0; F = &V->frames[F->parent]) {  /* and the frames around it */
    const VFrame *P = &V->frames[F->parent];
    vsnapslots(V, q, P->off, vlivearound(V, q, F));
    vsnapslots(V, q, VFUNC(F), VBIT(F->nextra + 1) - 1);
  }
  if (V->nobjs) vsnapobs(V, q, at);
  if (V->nsnaps != n) return vsnap(V, pc, q);  /* (a value of a loop was made, whose check
                                              has an exit of its own in between) */
  V->snaps[n].frame = V->frame; V->snaps[n].pc = pc;
  V->snaps[n].at = at; V->snaps[n].n = V->nsnapslots - at;
  V->snaps[n].x = -1; V->snaps[n].open = open;
  V->nsnaps++;
  return (VR)n;
}

VR vsnapnow (VC *V) {
  if (V->st.snap == 0) V->st.snap = vsnap(V, V->pc, &V->st);
  return V->st.snap;
}

/* an exit to 'pc' where all is in its slot */
VR vempty (VC *V, int pc) {
  VState q;
  memset(&q, 0, sizeof(q));
  return vsnap(V, pc, &q);
}

/* something in block 'b', as a guard: for what is only so on the way that leads there */
VR vhere (VC *V, int b) {
  VR r;
  for (r = V->chain[VO_NOP]; r; r = VI(r)->prev) if (VI(r)->block == b) return r;
  return append(V, VO_NOP, 0, 0, 0, 0, 0, b);
}

/* are the places of store 's' and of a load surely different?  (The same index,
   or the same kind of field, but another constant) */
static int vapart (const VIns *s, int b, int k) { return s->b == b && s->k != k; }

/* may each turn of 'L' leave before what comes next in block 'blk'? */
static int vmayleave (const VC *V, const VLoop *L, int blk) {
  VR r;
  if (blk != L->first) return 1;
  for (r = V->blocks[blk].first; r; r = VI(r)->next) if (VHASX(VI(r)->op)) return 1;
  return 0;
}

/* the block for a new value or check: before the outermost loop that changes nothing of it */
static int vearliest (VC *V, int op, int a, int b, int c, int mem, VR guard) {
  int blk = V->st.block, l;
  for (l = V->loop; l; l = V->loops[l].outer) {
    int pre = V->loops[l].pre;
    if (!vdom(V, VI(a)->block, pre) || !vdom(V, VI(b)->block, pre) ||
        !vdom(V, VI(c)->block, pre) || !vdom(V, VI(guard)->block, pre) ||
        !vdom(V, VI(VF->guard)->block, pre) ||
        (op == VO_LEN && vmayleave(V, &V->loops[l], blk) &&  /* (it writes the table's hint) */
         !luaJ_mutated("t2.val.len")) ||
        (mem >= 0 && (V->loops[l].kill >> mem & 1)) || V->loops[l].mem) break;
    blk = pre;
  }
  return blk;
}

/* A value that is given by its operation and its operands: one that was made
   before, or a new one at its earliest place; not before 'guard', a check that makes it
   safe (or 0).  'mem': its kind of memory, or -1 (it never changes) */
VR vemit (VC *V, int op, int ty, int a, int b, int c, int k, int mem, VR guard) {
  int blk = V->st.block, isc = VISCHK(op), to = vearliest(V, op, a, b, c, mem, guard);
  int sk = (op != VO_LOAD && k >= VFIELD) ? k - VFIELD : k;  /* (as a store has it) */
  VBlock *B = &V->blocks[blk];
  VR r, m = 0, snap = 0, from = V->eras[B->era].from;
  if (V->R->why) return 1;
  if (mem >= 0) m = V->st.v[mem];
  for (;;) {
    for (r = V->chain[op]; r >= from; r = VI(r)->prev) {
      const VIns *i = VI(r);
      if (i->a == a && i->b == b && i->k == k && i->ty == ty && i->c == c &&
          i->mem == m && V->blocks[i->block].era == B->era && vdom(V, i->block, blk) &&
          /* (what follows a check may go as far up as that could: not over this one) */
          (!isc || vdom(V, i->block, to) || luaJ_mutated("t2.val.checkto")))
        return VERIFY(r, VCSAME);
    }
    if (mem < 0 || m == 0 || VI(m)->op != VO_STORE) break;
    if ((op == VO_LOAD || op == VO_PTR || luaJ_mutated("t2.val.storeop")) &&
        VI(m)->a == a && VI(m)->b == b && VI(m)->k == sk)
      return VERIFY(VI(m)->c, VCSTORED);  /* what was stored there */
    if ((VI(a)->op == VO_FIND && !luaJ_mutated("t2.val.findapart")) ||
        !vapart(VI(m), b, sk)) break;
    m = VI(m)->mem;
  }
  blk = to;
#define EARLY(x)	(ISK(x) || VI(x)->block != blk || (x) < B->store)
  if (isc && (op != VO_LEN || luaJ_mutated("t2.val.lenearly")) &&  /* (the hint again) */
      blk == V->st.block && B->store && EARLY(a) && EARLY(b) && EARLY(c) &&
      EARLY(m) && (EARLY(guard) || VI(guard)->op == VO_NOP ||
                   (VISCHK(VI(guard)->op) && VI(guard)->exit == B->osnap))) {
    /* a check goes before the first store: then all share one exit.  (Not what that
       store or a later one made of the world: 'm'; nor what needs a check behind it) */
    VR last = B->last, *at = B->before ? &VI(B->before)->next : &B->first;
    r = append(V, op, ty, a, b, c, k, blk);
    VI(last)->next = 0; B->last = last;
    VI(r)->next = *at; *at = r; B->before = r;
    VI(r)->mem = m; VI(r)->exit = B->osnap;
    return r;
  }
  if (isc) snap = (blk == V->st.block) ? vsnapnow(V) : V->blocks[blk].snap;
  r = append(V, op, ty, a, b, c, k, blk);
  VI(r)->mem = m; VI(r)->exit = snap;
  return VERIFY(r, blk == V->st.block ? VCLOADED : VCMOVED);
}

/* 'r' as another integer (0: none) plus the constant '*k' */
VR vbase (VC *V, VR r, lua_Integer *k) {
  if (ISK(r)) { *k = KINT(r); return 0; }
  if (VI(r)->op == VO_ADD && ISK(VI(r)->b)) { *k = KINT(VI(r)->b); return VI(r)->a; }
  *k = 0;
  return r;
}

VR vaddk (VC *V, VR a, lua_Integer k) {
  lua_Integer ka;
  a = vbase(V, a, &ka);
  k = intop(+, k, ka);
  return a == 0 ? vconstint(V, k) : k == 0 ? a : PURE(VO_ADD, TY_INT, a, vconstint(V, k), 0);
}

VR vintarith (VC *V, int op, VR a, VR b) {
  lua_Integer ka, kb;
  VR x, y;
  if (op == VO_ADD || op == VO_SUB) {  /* constants last */
    x = vbase(V, a, &ka); y = vbase(V, b, &kb);
    ka = (op == VO_ADD) ? intop(+, ka, kb) : intop(-, ka, kb);
    if (y == 0) return x == 0 ? vconstint(V, ka) : vaddk(V, x, ka);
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
      case VO_MUL: return vconstint(V, intop(*, ka, kb));
      case VO_BAND: return vconstint(V, intop(&, ka, kb));
      case VO_BOR: return vconstint(V, intop(|, ka, kb));
      case VO_BXOR: return vconstint(V, intop(^, ka, kb));
      default: break;
    }
  }
  if (op == VO_SHL || op == VO_SHR) {  /* (by a constant: 0 to 63) */
    if (!ISK(b)) return PURE(op, TY_INT, a, b, 0);
    if ((kb = KINT(b)) < 0) { op = op == VO_SHL ? VO_SHR : VO_SHL; kb = intop(-, 0, kb); }
    if (l_castS2U(kb) > 63) return vconstint(V, 0);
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
VR vsome (VC *V, VR r) {
  if (VI(r)->ty != TY_OPT) return r;
  PURE(VO_IS, TY_INT, VI(r)->b, vconstint(V, 1), 0);
  return vsettle(V, r, 1);
}

VR vtoflt (VC *V, VR r) {
  if (VI(r)->ty == TY_FLT) return r;
  if (VI(r)->ty == TY_MIX) return VI(r)->a;
  if (ISK(r)) return vconstflt(V, cast_num(KINT(r)));
  return PURE(VO_I2F, TY_FLT, r, 0, 0);
}

/* the same, for what an integer that is no float would change */
VR vtoexact (VC *V, VR r) {
  int mix = VI(r)->ty == TY_MIX;
  r = vtoflt(V, r);
  if (mix && !ISK(r)) VI(r)->exact = 1;
  return r;
}

/* a number as an integer of the same value (a check) */
VR vtoint (VC *V, VR r) {
  lua_Integer n;
  if (VI(r)->ty == TY_INT) return r;
  if (ISK(r)) {
    if (luaV_flttointeger(knum(V, r), &n, F2Ieq)) return vconstint(V, n);
    V->R->why = "v:no integer"; return 1;
  }
  return vemit(V, VO_LIBX, TY_INT, vtoexact(V, r), 0, 0, VL_TOI, -1, 0);
}

/* a number as a float of the same value, and in 'tag' if it is an integer.  A check
   for that goes to the end of the way 'q', which is at 'pc' */
VR vfloatof (VC *V, VR r, VState *q, int pc, VR *tag) {
  VState st;
  int at = V->pc;
  if (VI(r)->ty == TY_MIX) *tag = VI(r)->b;
  else *tag = vconstint(V, VI(r)->ty == TY_INT ? LUA_VNUMINT : LUA_VNUMFLT);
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
VR vonlyflt (VC *V, VR r) {
  if (VI(r)->ty != TY_MIX) return r;
  PURE(VO_IS, TY_INT, VI(r)->b, vconstint(V, LUA_VNUMFLT), 0);
  return VI(r)->a;
}

/* The number 'r' as a constant, or itself.  One in an outer variable, which no loop
   here changes ('local BASE = 1000' before the function), becomes one as a divisor
   ('want'), after a check before the loops; then it is one elsewhere, too */
static VR vouter (VC *V, VR r, int want) {
  const TValue *o = (const TValue *)V->example[r];
  const TRFact *f = want ? vfact(V, VF->code + V->pc) : NULL;
  VR k;
  if (ISK(r) || VI(r)->ty != TY_INT || o == NULL) return r;
  for (k = V->chain[VO_IS]; k; k = VI(k)->prev)
    if (VI(k)->a == r && VI(k)->k == 0 && vdom(V, VI(k)->block, V->st.block)) return VI(k)->b;
  if (!want || !V->loop || V->blocks[VI(r)->block].loop || !ttisinteger(o) || ivalue(o) <= 0 ||
      (f && (f->failed & FAILED_OTHER))) return r;
  k = vconstint(V, ivalue(o));
  if (!luaJ_mutated("t2.val.outer")) PURE(VO_IS, TY_INT, r, k, 0);
  return k;
}

/* are both numbers? */
int vnumbers (VC *V, VR a, VR b) {
  if (!ISNUM(a)) vwant(V, a, ISNUM(b) && VI(b)->ty == TY_INT ? TY_INT : TY_FLT);
  if (!ISNUM(b)) vwant(V, b, ISNUM(a) && VI(a)->ty == TY_INT ? TY_INT : TY_FLT);
  VDECIDED(a); VDECIDED(b);
  return ISNUM(a) && ISNUM(b);
}

VR varith (VC *V, int op, VR a, VR b) {
  if (V->R->why) return 1;
  if (!vnumbers(V, a, b)) { V->R->why = "v:operand"; return 1; }
  a = vouter(V, a, 0);
  b = vouter(V, b, op == VO_DIV || op == VO_MOD || op == VO_IDIV);
  if (VI(a)->ty == TY_INT && VI(b)->ty == TY_INT && op != VO_DIV)
    return vintarith(V, op, a, b);
  if (op > VO_IDIV) {
    a = vtoint(V, a); b = vtoint(V, b);
    return V->R->why ? 1 : vintarith(V, op, a, b);
  }
  if (op != VO_DIV && VI(a)->ty != TY_FLT && VI(b)->ty != TY_FLT) {
    /* the result may be an integer: only where the float is the same number.  (Or'ed,
       the tags are that of an integer if both are) */
    VR ta, tb, f;
    a = vfloatof(V, a, &V->st, V->pc, &ta);
    b = vfloatof(V, b, &V->st, V->pc, &tb);
    if (V->R->why) return 1;
    f = varith(V, op, a, b);
    if (ta == vconstint(V, LUA_VNUMINT)) ta = tb;
    else if (tb != vconstint(V, LUA_VNUMINT) && ta != tb) ta = vintarith(V, VO_BOR, ta, tb);
    if (op == VO_MOD || op == VO_IDIV ||  /* (a NaN or -0.0) */
        (op == VO_MUL && !(ISK(a) && knum(V, a) > 0) && !(ISK(b) && knum(V, b) > 0)))
      f = PURE(VO_FIX, TY_FLT, f, ta, 0);
    else PURE(VO_FIT, TY_FLT, f, ta, 0);
    return PURE(VO_NUM, TY_MIX, f, ta, 0);
  }
  a = vtoflt(V, a); b = vtoflt(V, b);
  if (op == VO_MOD) return PURE(VO_LIB, TY_FLT, a, b, VL_MOD);
  if ((op == VO_ADD || op == VO_MUL) && ISK(a) && knum(V, a) == knum(V, a)) {
    /* (else the order counts: the sign of a NaN) */
    VR t = a; a = b; b = t;
  }
  return PURE(op, TY_FLT, a, b, 0);
}

#endif
