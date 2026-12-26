/*
** $Id: ljit_v_regs.c $
** The region compiler (ljit_v.h): what values are needed, and their registers
** See Copyright Notice in lua.h
*/

#define ljit_v_regs_c

#include "lprefix.h"

#include "lua.h"

#include "ljit.h"

#if defined(LUA_USE_JIT)

#include "ljit_v.h"


/* checked builds: LUA_JIT_T2REGS=N: at most N registers per class */
#if defined(TR_CHECK)
static int maxregs (int n) {
  static int m = -1;
  if (m < 0) { const char *s = getenv("LUA_JIT_T2REGS"); m = s ? atoi(s) : 99; }
  return n < m ? n : m;
}
#else
#define maxregs(n)	(n)
#endif

#define VISVAL(op)	(vopinfo[op].what & V_VAL)
#define VISPUT(op)	(vopinfo[op].what & V_PUT)  /* (without a value) */

/* the index of a loop that only exits need: they make it from its last value and the
   count ('vindexes') */
#define VREST(i)	((i)->op == VO_PHI && (i)->c)

/* the operands of 'r' that its code reads (of a phi: one for each way), but for an index
   that is not decided yet ('vbycount') */
int voperands (const VC *V, VR r, VR *o) {
  const VIns *i = VI(r);
  int uses = vopinfo[i->op].uses, n = 0;
  if (i->op == VO_LOAD && i->ty == TY_BOOL) uses = 1 | 2;
  else if ((i->op == VO_LOAD || i->op == VO_STORE) && V->iv[r])
    uses &= ~(i->op == VO_LOAD ? 4 : 8);
  if (uses & 1) o[n++] = i->a;
  if (uses & 2) o[n++] = i->b;
  if (uses & 4) o[n++] = i->c;
  if (uses & 8) o[n++] = i->d;
  return n;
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
      no = voperands(V, v, o);
    }
    for (k = 0; k < no; k++)
      if (o[k] && V->need[o[k]] < nd) {
        if (V->need[o[k]] >> 4 == 0) stack[n++] = o[k];
        V->need[o[k]] |= (unsigned char)(nd << 4);
      }
  }
}

/* the ways of an exact phi are exact, too, as what 'vextreme' chooses from, and so is an
   item whose tag is needed */
static void vexacts (VC *V) {
  int more, op;
  VR r;
  if (luaJ_mutated("t2.val.exact")) return;
  for (r = V->chain[VO_ITEMT]; r; r = VI(r)->prev)
    if (V->need[r] && !VI(VI(r)->d)->exact) VI(VI(r)->d)->exact = 1;
  do {
    more = 0;
    for (op = 0; op < 2; op++) for (r = V->chain[op ? VO_LIB : VO_PHI]; r; r = VI(r)->prev) {
      VIns *i = VI(r);
      if (!i->exact || i->ty != TY_FLT || (op && i->k != VL_FMIN && i->k != VL_FMAX)) continue;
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
  for (l = V->blocks[b].loop; l && VI(v)->block < V->loops[l].first; l = V->loops[l].outer)
    if (V->loops[l].last) p = V->bpos[V->loops[l].last];
  if (p > V->end[v]) V->end[v] = p;
  if (l && VI(v)->block == V->loops[l].first && p > V->turn[v]) V->turn[v] = p;
  V->weight[v] += w;
}

static void vsnapuse (VC *V, int sn, int b, int p) {
  const VSnap *s = &V->snaps[sn];
  int j;
  for (j = 0; j < s->n; j++) vuse(V, V->snapslots[s->at + j].v, b, p, 0);
}

#define VWEIGHT(b)	(1u << (3 * (V->blocks[b].deep > 8 ? 8 : V->blocks[b].deep)))

/* A loop with step 1 counts down to 0: its index is its last value minus the count.  So
   the value at a + 8 * -(index + inv) of an array is at
   (a - 8 * (last + inv)) + 8 * count, and often nothing but exits needs the index */
static int vlasts (VC *V) {
  int l, j, n = 0;
  VR r;
  for (l = 1; l <= V->nloops; l++) {
    const VLoop *L = &V->loops[l];
    const VIns *c;
    if (L->index == 0 || L->mem || !L->last ||
        (L->step != 1 && !luaJ_mutated("t2.val.laststep"))) continue;
    V->loop = L->outer; V->st.block = L->pre;
    c = VI(L->count);
    r = c->op == VO_SUB && c->b == L->init ? c->a : vintarith(V, VO_ADD, L->count, L->init);
    VI(L->index)->c = r; VI(L->index)->d = L->counter;
    VI(V->blocks[L->last].last)->b = 0;  /* (until it is known to be needed) */
  }
  if ((V->iv = (VR *)tmem(V->R, (size_t)V->nir * sizeof(VR))) == NULL) return 0;
  for (j = VO_LOAD; j <= VO_STORE; j++)
    for (r = V->chain[j]; r; r = VI(r)->prev) {
      VIns *i = VI(r);
      VR x = j == VO_LOAD ? i->c : i->d, iv, inv = 0;
      if (x == 0 || VI(x)->op != VO_NEG) continue;
      iv = VI(x)->a;
      if (VI(iv)->op == VO_ADD && !ISK(VI(iv)->b)) {
        inv = VI(iv)->b; iv = VI(iv)->a;
        if (!VREST(VI(iv))) { x = iv; iv = inv; inv = x; }
      }
      if (!VREST(VI(iv))) continue;
      l = V->blocks[VI(iv)->block].loop;
      if (!vdom(V, VI(i->a)->block, V->loops[l].pre) || !vdom(V, VI(inv)->block, V->loops[l].pre))
        continue;
      V->iv[r] = iv; i->b = inv; n++;
    }
  return n;
}

/* load or store 'r', of which 'vlasts' says that it may, takes the count for its index */
static void vbycount (VC *V, VR r) {
  VIns *i = VI(r);
  VR iv = V->iv[r];
  int l = V->blocks[VI(iv)->block].loop;
  lua_Integer k;
  VR a = i->a, x = VI(iv)->c;
  V->loop = V->loops[l].outer; V->st.block = V->loops[l].pre;
  if (i->b) x = vintarith(V, VO_ADD, x, i->b);
  x = vbase(V, x, &k);
  if (k > (1 << 27) || k < -(1 << 27)) { x = vaddk(V, x, k); k = 0; }
  if (x) {
    x = PURE(VO_NEG, TY_INT, x, 0, 0);
    a = PURE(VO_ADD, TY_INT, a, PURE(VO_SHL, TY_INT, x, 0, 3), 0);
  }
  i = VI(r); i->a = a; i->k -= (int)k * 8;
  *(i->op == VO_LOAD ? &i->c : &i->d) = VI(iv)->d;
}

/* the exit that 'i' takes, or 0 */
VR vexitof (const VIns *i) {
  return VHASX(i->op) && (i->op != VO_ITEMN || i->exact) ? i->exit : 0;
}

/* does the end of block 'b' need the exit of the block?  (A jump back has a poll) */
#define VENDEXIT(V,b)  \
	((V)->blocks[b].term == VT_EXIT || ((V)->blocks[b].succ[0] <= (b) && (b) > 0))

static void vmarksnap (VC *V, VR *stack, int sn) {
  const VSnap *s = &V->snaps[sn];
  int j;
  for (j = 0; j < s->n; j++) vmark(V, stack, V->snapslots[s->at + j].v, 1);
}

/* 'need' of all values: what the checks, stores and exits need */
static void vneeded (VC *V, VR *stack) {
  int b, more;
  VR r;
  for (r = 1; r < V->nir; r++) {
    const VIns *i = VI(r);
    if (i->op == VO_ITEMN) continue;
    if (vexitof(i)) vmarksnap(V, stack, i->exit);
    if ((i->op == VO_SLOT && i->guess == VG_DECIDED) || i->op == VO_SLOTN || i->op == VO_SLOTIS)
      V->need[r] = 2;  /* (its type decided something) */
    if (i->op == VO_RUN) continue;  /* (it looks at all items: only if used) */
    if (VISCHK(i->op) || VISEFF(i->op) || i->op >= VO_PUT) vmark(V, stack, r, 2);
  }
  for (b = 0; b < V->nblocks; b++) if (VENDEXIT(V, b)) vmarksnap(V, stack, V->blocks[b].snap);
  do {  /* items that have to be exact: checks, whose exits need more */
    vexacts(V);
    for (more = 0, r = V->chain[VO_ITEMN]; r; r = VI(r)->prev)
      if (VI(r)->exact == 1 && V->need[r]) {
        VI(r)->exact = 2; more = 1;
        vmarksnap(V, stack, VI(r)->exit);
      }
  } while (more);
}

/* does a loop need its index in the code, or only the count?  Its loads and stores take
   the count if nothing else needs the index */
static void vindexes (VC *V, VR *stack) {
  int l, op;
  VR r;
  for (l = V->nloops; l > 0; l--) {  /* (the last value may be the index of an outer loop) */
    VLoop *L = &V->loops[l];
    const VIns *i = VI(L->index);
    L->left = V->need[L->index] == 2;
    if (VREST(i) && V->need[L->index] == 1) {
      vmark(V, stack, i->c, 2); vmark(V, stack, i->d, 2);
    }
  }
  for (op = VO_LOAD; op <= VO_STORE; op++)
    for (r = V->chain[op]; r; r = VI(r)->prev) {
      VIns *i = VI(r);
      if (V->iv[r] == 0 || V->need[r] < 2) continue;
      if (!V->loops[V->blocks[VI(V->iv[r])->block].loop].left) vbycount(V, r);
      V->iv[r] = 0;
      vmark(V, stack, i->a, 2);
      vmark(V, stack, op == VO_LOAD ? i->c : i->d, 2);
    }
  for (l = 1; l <= V->nloops; l++) {
    const VLoop *L = &V->loops[l];
    if (L->a >= 0 && L->index && L->last && V->need[L->index] == 2)
      VI(V->blocks[L->last].last)->b = L->index;
  }
}

/* where each value is made, and how deep in loops its block is */
static void vplaces (VC *V) {
  int b, l, p = 0;
  VR r;
  for (b = 0; b < V->nblocks; b++) {
    VBlock *B = &V->blocks[b];
    for (B->deep = 0, l = B->loop; l; l = V->loops[l].outer) B->deep++;
    if (B->loop && !vdom(V, b, V->blocks[V->loops[B->loop].first].pred[1]))
      B->deep--;  /* (not in each turn) */
    ++p;
    for (r = B->phi; r; r = VI(r)->next) V->pos[r] = V->end[r] = p;
    for (r = B->first; r; r = VI(r)->next) V->pos[r] = V->end[r] = ++p;
    V->bpos[b] = ++p;
  }
}

/* where the values that block 'b' uses are used last, and how often */
static void vlives (VC *V, int b) {
  const VBlock *B = &V->blocks[b];
  unsigned w = VWEIGHT(b);
  int e = V->bpos[b], j;
  VR r, o[4];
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
    int p = i->op == VO_LOOP ? e : V->pos[r];
    if (V->need[r] < 2) continue;
    V->weight[r] += w;
    for (j = voperands(V, r, o); j-- > 0; ) vuse(V, o[j], b, p, w);
    if (vexitof(i)) vsnapuse(V, i->exit, b, p);
  }
  if (VENDEXIT(V, b)) vsnapuse(V, B->snap, b, e);
}

/* needs, positions, lives and weights */
int vneeds (VC *V) {
  TR *R = V->R;
  size_t n;
  int j = vlasts(V), b;
  VR *stack;
  n = (size_t)(V->nir + 8 * j);  /* (for 'vbycount') */
  stack = (VR *)tmemraw(R, n * sizeof(VR));
  V->need = (unsigned char *)tmem(R, n);
  V->pos = (int *)tmem(R, n * sizeof(int));
  V->end = (int *)tmem(R, n * sizeof(int));
  V->turn = (int *)tmem(R, n * sizeof(int));
  V->weight = (unsigned *)tmem(R, n * sizeof(int));
  V->hint = (VR *)tmem(R, n * sizeof(VR));
  V->loc = (short *)tmemraw(R, n * sizeof(short));
  V->bpos = (int *)tmem(R, (size_t)V->nblocks * sizeof(int));
  if (R->why) return 0;
  vneeded(V, stack);
  vindexes(V, stack);
  vplaces(V);
  for (b = 0; b < V->nblocks; b++) vlives(V, b);
  return R->why == NULL;
}

/* may 'r' be in the register of 'h', whose value for the next turn it is?  'h' may
   live on for the ways out, which are all before 'r' */
static int vnext (VC *V, VR r, VR h) {
  const VIns *i = VI(h);
  const VBlock *B = &V->blocks[i->block];
  return i->op == VO_PHI && B->pred[1] >= i->block && i->b == r && VI(r)->block == B->pred[1] &&
         V->blocks[B->pred[1]].term == VT_FALL && V->turn[h] <= V->pos[r] &&
         V->end[r] <= V->bpos[B->pred[1]] && V->end[r] <= V->end[h];
}

/* Slots for the values in memory, in the order of the code.  One that becomes another
   at the end of a block gets the same slot when that is free by then: nothing has to
   move.  Those that are written in a loop get their tag before it, see 'vbare' */
static int vspills (VC *V) {
  int end[256], ty[256];  /* of each slot: until where it is taken, and by what */
  int b, k, j, phase;
  VR r;
  for (b = 0; b <= V->neras; b++) V->eras[b].bare = 0;
  for (b = 0; b < V->nblocks; b++)
    for (phase = 0; phase < 2; phase++)
      for (r = phase ? V->blocks[b].first : V->blocks[b].phi; r; r = VI(r)->next) {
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
        if (k < 64 && V->blocks[b].deep > V->blocks[V->eras[V->blocks[b].era].block].deep)
          V->eras[V->blocks[b].era].bare |= (uint64_t)1 << k;
        if (V->end[r] > end[k]) end[k] = V->end[r];
      }
  return 1;
}

/* has 'r' no register?  It is unused, a constant or in its slot, or no value */
static int vnoreg (VC *V, VR r) {
  int op = VI(r)->op;
  return V->need[r] < 2 || VNOWHERE(r) || VI(r)->ty == TY_WAYS || op == VO_NOP ||
         VISPUT(op) || (VISCHK(op) && !VISVAL(op)) || op >= VO_PUT;
}

/* 'v' goes to memory: a slot's value is in its slot, if that never changes (a boolean is
   only in the tag there) */
static void vtomem (VC *V, VR v) {
  const VIns *i = VI(v);
  V->loc[v] = (i->op == VO_SLOT && i->ty != TY_BOOL && i->k < 64 &&  /* (more: of an inlined
                                                                       function) */
               !(V->written >> i->k & 1)) ? (short)(-1 - i->k) : VSPILL;
}

#define ISFREE(a,c,p)	((a)[c] == 0 || V->end[(a)[c]] <= (p))

/* a register that 'r' would like, of those with the values 'a', or -1: that of the value
   that it becomes, or of an operand */
static int vliked (VC *V, VR r, const int *a) {
  const VIns *i = VI(r);
  VR h[3];
  int j;
  for (h[0] = V->hint[r], j = 0; h[0] && !VHASREG(h[0]) && j < 8; j++)
    h[0] = V->hint[h[0]];  /* (one given later: what that one wants) */
  h[1] = i->a;
  h[2] = (i->op == VO_PHI || i->op == VO_LOAD) ? i->b : 0;
  for (j = 0; j < 3; j++)
    if (h[j] && VHASREG(h[j]) && VISFLT(h[j]) == VISFLT(r)) {
      int c = V->loc[h[j]];
      if (ISFREE(a, c, V->pos[r]) || (a[c] == h[j] && vnext(V, r, h[j]))) return c;
    }
  return -1;
}

/* does an instruction want three integers that are in memory? */
static int vthreeinmem (VC *V) {
  VR r;
  for (r = 1; r < V->nir; r++) {
    const VIns *i = VI(r);
    if (V->need[r] < 2) continue;
    if (i->op == VO_STORE ? i->ty != TY_FLT && INMEM(i->a) && INMEM(i->d) && INMEM(i->c) :
        i->op == VO_ALL ? INMEM(i->a) && INMEM(i->c) :
        (i->op == VO_STAG || i->op == VO_GROW || i->op == VO_PUTNUM) && INMEM(i->a) &&
        INMEM(i->b)) return 1;
  }
  return 0;
}

/* Give registers in the order of the code.  When there are none, the value that is
   used least for its life goes to memory.  0: integers need more registers for those in
   memory ('fewregs') */
static int vgive (VC *V) {
  static const signed char ints[] = {0, 1, 2, 3, 4, 6, 7};
  int act[2][8] = {{0}};  /* the value in a register ... */
  VR next[2][8] = {{0}};  /* ... and the one that shares it (vnext) */
  int b, k, phase;
  VR r;
  V->R->usesci = V->fewregs > 1;
  for (r = 0; r < V->nir; r++)
    V->loc[r] = (short)(VI(r)->ty == TY_WAYS ? -1 - (V->top + VSPARED(VI(r))) : VNOLOC);
  for (b = 0; b < V->nblocks; b++)
    for (phase = 0; phase < 2; phase++)
      for (r = phase ? V->blocks[b].first : V->blocks[b].phi; r; r = VI(r)->next) {
        const VIns *i = VI(r);
        int f = i->ty == TY_FLT, p = V->pos[r], c, nr = maxregs(f ? 7 : 7 - V->fewregs);
        int *a = act[f];
        if (vnoreg(V, r)) continue;
        k = V->hint[r];
        if (i->op == VO_PHI && k && (i->a == k || i->b == k) && V->loc[k] == VSPILL) {
          V->loc[r] = VSPILL;  /* (one way changes nothing of what is in memory) */
          continue;
        }
        c = vliked(V, r, a);
        for (k = 0; k < nr && c < 0; k++) {
          int x = f ? k : ints[k];
          if (ISFREE(a, x, p)) c = x;
        }
        if (c < 0) {  /* the least useful one goes to memory */
          VR v = r;
          for (k = 0; k < nr; k++) {
            VR u = (VR)a[f ? k : ints[k]], n = next[f][V->loc[u]];
            if (V->end[n] <= p && V->weight[u] * (uint64_t)(V->end[v] - V->pos[v] + 1) <
                V->weight[v] * (uint64_t)(V->end[u] - V->pos[u] + 1)) v = u;
          }
          c = V->loc[v];
          vtomem(V, v);
          if (!f && !V->fewregs) return 0;
          if (v == r) continue;
        }
        V->loc[r] = (short)c;
        if (ISFREE(a, c, p) || !VHASREG(a[c])) a[c] = r; else next[f][c] = r;
        if (!f && c == 6) V->R->usesci = 1;
      }
  return V->fewregs != 1 || !vthreeinmem(V);
}

/* a register for each value, or a slot in memory */
int vregs (VC *V) {
  V->nspill = V->tmp;
  while (!vgive(V)) V->fewregs++;
  return vspills(V);
}

#endif
