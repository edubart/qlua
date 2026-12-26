/*
** $Id: ljit_v_loop.c $
** The region compiler (ljit_v.h): loops, and where ways meet
** See Copyright Notice in lua.h
*/

#define ljit_v_loop_c

#include "lprefix.h"

#include "lua.h"

#include "ljit.h"

#if defined(LUA_USE_JIT)

#include "ljit_v.h"



/* two ways meet: the state after it, in 'x' */
static int vmeet (VC *V, VState *x, VState *y, int pc) {
  int a = x->block, b = y->block, j, s;
  VState q;
  VHeld h;
  VR mk = 0;
  if (x->open != y->open) return fail(V->R, "v:open");
  if (x->era != y->era) { q = *y; vstoreall(V, x, pc, 0); vstoreall(V, &q, pc, 0); }
  else if (V->nobjs && !vobmeet(V, x, y, pc)) return 0;
  q = *x;
  vheld(V, x, pc, &h);
  while (a != b)
    if (V->blocks[a].depth >= V->blocks[b].depth) a = V->blocks[a].idom; else b = V->blocks[b].idom;
  if ((j = newblock(V, a)) == 0) return 0;
  vfall(V, x->block, j); vfall(V, y->block, j);
  if (x->era != y->era) return vnewera(V, j, pc, 0, 0);
  for (s = 0; s < V->nobnames; s = VNEXT(s)) {
    VR u = q.s[s], v = y->s[s];
    if (u == v) continue;
    if (!h.on[s]) { x->s[s] = VDEAD; continue; }
    if (s < VFLD && (x->s[s] = vunsettle(V, u, v)) != 0) continue;
    u = vread(V, &q, s); v = vread(V, y, s);
    VDECIDED(u); VDECIDED(v);
    if (u != v) {
      int ty = vjoin(vrange(V, u), vrange(V, v));
      VR r, tu, tv;
      if (ty == TY_MIX) {
        u = vfloatof(V, u, &q, pc, &tu); v = vfloatof(V, v, y, pc, &tv);
        r = vphinum(V, u, v, tu, tv, j);
      }
      else if (ty == TY_WAYS || (ty > TY_OPT && s >= VFLD)) r = vputany(V, u, v, &q, y, j);
      else if (ty > TY_OPT) r = vphiopt(V, u, v, ty - TY_OPT, j);
      else {
        r = append(V, VO_PHI, ty, u, v, 0, 0, j);
        V->example[r] = V->example[u];
      }
      if (V->R->why) return 0;
      u = r;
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
      int t = VI(vread(V, x, s))->ty, u = VI(vread(V, y, s))->ty;
      if ((t == TY_OBJ ? TY_TAB : t) != (u == TY_OBJ ? TY_TAB : u) &&
          !VPAIR(vread(V, x, s))) return 1;
    }
  return 0;
}

/* all ways to 'pc' */
int varrive (VC *V, int pc) {
  int i, pass;
  for (i = 0; i < V->npend && (V->pend[i].pc != pc || V->pend[i].frame != V->frame); i++) ;
  if (i == V->npend) return 1;  /* (most have none) */
  for (pass = 0; pass < 2; pass++)  /* (first the usual ones) */
    for (i = 0; i < V->npend; i++) {
      VPend *p = &V->pend[i];
      if (p->pc != pc || p->frame != V->frame || p->cold > pass) continue;
      p->pc = -1;
      if (V->dead) {
        int b = p->st.block;
        V->st = p->st; V->dead = 0;
        if (b != V->nblocks - 1 || V->blocks[b].loop != V->loop) {
          if ((V->st.block = (VR)newblock(V, b)) == 0) return 0;
          vfall(V, b, V->st.block);
        }
      }
      else if (p->cold && !vfactat(V, siteof(VF->code + pc, AT_WAY)) &&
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
void vremember (VC *V, VLoop *L) {
  L->in = V->st; L->pre = V->st.block; L->outer = (VR)V->loop;
  L->nir = V->nir; L->nblocks = V->nblocks; L->nsnaps = V->nsnaps;
  L->nsnapslots = V->nsnapslots; L->nconsts = V->nconsts;
  L->npend = V->npend; L->nframes = V->nframes; L->neras = V->neras;
  L->room = V->room; L->nobjs = V->nobjs; L->nobnames = V->nobnames; L->tmp = V->tmp;
  if (L == V->loops || L >= V->loops + VMAXLOOP) L->nloops = V->nloops;
}

/* the step of the counted loop from 'head' on, in slot 'a': as the constant of the
   source, if it is one */
static VR vconststep (VC *V, int head, int a) {
  VR st = RD(a);
  Instruction i = VF->code[head - 2];  /* (before OP_FORPREP) */
  if (!ISK(st) && GET_OPCODE(i) == OP_LOADI && GETARG_A(i) == a + 1 &&
      VI(st)->ty == TY_INT) {
    VR k = vconstint(V, GETARG_sBx(i));
    PURE(VO_IS, TY_INT, st, k, 0);
    st = k;
  }
  return st;
}

/* the variables of a loop over 'ipairs': 'i' and that item (maybe not asked for),
   which the loop from 'head' on gets next */
static void vlistvars (VC *V, int head, int a, VR i) {
  const VSeen *seen = &VF->seen[head - VF->scan->head];
  int pc = head + GETARG_Bx(VF->code[head - 1]);  /* its TFORCALL, by the TFORPREP */
  int ty = seen->run, at = V->pc;
  int check = V->st.v[VK_TAG(ty)] != seen->tver && !luaJ_mutated("t2.val.runtag");
  VR t, b, snap = V->st.snap;
  VPlace P;
  lua_Integer k;
  TValue o;
  if (check || snap == 0) {
    V->st.s[VF->off + a + 3] = vaddk(V, i, -1);  /* (an exit asks for the item again) */
    V->st.s[VF->off + a + 4] = VDEAD;
    V->pc = pc; V->st.snap = 0;
  }
  t = RD(a + 1); b = vbase(V, i, &k);
  if (vseen(V, t, 1, &o) != ty) { V->R->why = "v:item type"; return; }
  P = vitemat(ARRAYOF(t), b, k, &o);
  P.guard = vhere(V, V->st.block);  /* (item 1, a constant, is there only in this turn) */
  if (check) {
    vsnapnow(V);
    vitemchk(V, t, &P, &ty);
    if (ty != seen->run) V->R->why = "v:item type";
  }
  V->pc = at;
  V->st.snap = check ? 0 : snap;  /* (that is over: what then leaves the loop must come
                                     further) */
  V->st.s[VF->off + a + 3] = i;
  V->st.s[VF->off + a + 4] = GETARG_C(VF->code[pc]) == 1 ? VDEAD :  /* (one variable) */
                             vreadat(V, &P, ty);
}

/* such a loop, of the TFORCALL at 'pc', has ended with item 'i': the other slots stay
   as they are.  Where tags changed in it, that was not seen before it */
static void vlistend (VC *V, int pc, int a, VR i, const VSeen *seen) {
  VR *s = &V->st.s[VF->off + a];
  if (i && V->st.v[VK_TAGS] != seen->ver && !luaJ_mutated("t2.val.runend")) {
    s[3] = i; s[4] = VDEAD;
    V->st.snap = vsnap(V, pc, &V->st);
    PURE(VO_IS, TY_INT, TAGGED(VO_RUN, TY_INT, RD(a + 1), i, seen->run), vconstint(V, 0), 0);
  }
  s[3] = s[4] = vconstbits(V, TY_NIL, 0);
}

/* what the loop 'L' with a counter, in register 'a', starts with */
static int vlimits (VC *V, VLoop *L, int a, int run) {
  VR st;
  if (run) {
    VSeen *seen = &VF->seen[L->head - VF->scan->head];
    L->run = seen->run = (unsigned char)run; L->tab = RD(a + 1); L->step = 1;
    L->count = seen->count; L->init = RD(a + 3);
    return 1;
  }
  st = vconststep(V, L->head, a + 1);
  if (V->R->why) return 0;
  L->count = RD(a); L->init = RD(a + 2);
  if (VI(L->count)->ty != TY_INT || VI(L->init)->ty != TY_INT || VI(st)->ty != TY_INT)
    return fail(V->R, "v:float loop");
  L->step = ISK(st) && KINT(st) == (short)KINT(st) ? (int)KINT(st) : 0;
  V->st.s[L->a + 1] = st;
  return 1;
}

/* the counter and the index of 'L' in each turn */
static void vcounters (VC *V, VLoop *L, int a) {
  L->counter = append(V, VO_PHI, TY_INT, L->count, 0, 0, 0, L->first);
  if (!L->run && L->step == 0) RD(a + 2);  /* (a phi as the others are) */
  else L->index = append(V, VO_PHI, TY_INT, L->init, 0, 0, 0, L->first);
  if (L->run) {
    V->st.s[L->a + 3] = L->phiof[L->a + 3] = L->index;
    vlistvars(V, L->head, a, L->index);
  }
  else { L->phiof[L->a] = L->counter; if (L->index) L->phiof[L->a + 2] = L->index; }
}

/* the loop from 'head' on begins with the current state; 'a': its slots, if it
   is a counted one, or one over 'ipairs' whose items have the type 'run'.  The
   exit of what is put before it is in the block */
int vopen (VC *V, int head, int a, int run) {
  TR *R = V->R;
  VLoop *L;
  const VScan *S = VF->scan;
  int s, l, pre = V->st.block, off = VF->off;
  uint64_t set = S->set[head - S->head];
  VHeld h;
  unsigned char w[VNAMES];
  VR mk;
  int mem = (S->kill[head - S->head] == ~(uint64_t)0);
  if (V->nloops >= VMAXLOOP - 1) return vfull(V, "v:loops");
  if (mem && run) vlistvars(V, head, a, RD(a + 3));
  if (mem) { a = -1; run = 0; }
  if (V->blocks[pre].snap == 0) {
    if (V->st.snap == 0) V->st.snap = vsnap(V, head, &V->st);
    V->blocks[pre].snap = V->st.snap;
  }
  else if (V->st.snap == 0) V->st.snap = V->blocks[pre].snap;  /* (a new item is no value yet) */
  if (run) { if (VISOBJ(RD(a + 1))) vreal(V, RD(a + 1)); RD(a + 3); }
  else if (a >= 0) { RD(a); RD(a + 1); RD(a + 2); }
  l = ++V->nloops; L = &V->loops[l]; L->nloops = l - 1;
  L->mem = mem;
  L->head = head; L->end = S->lend[head - S->head];
  L->a = a < 0 ? -1 : off + a; L->frame = V->frame;
  L->pre = (VR)pre; L->outer = (VR)V->loop; L->nphi = 0; L->last = 0;
  L->left = vleft(VF->code, L->head, L->end);
  L->set = set; L->up = S->up[head - S->head]; L->kill = S->kill[head - S->head];
  memset(L->phiof, 0, sizeof(L->phiof));
  L->run = 0; L->index = 0;
  if (a >= 0 && !vlimits(V, L, a, run)) return 0;
  if (a >= 0 && !run) set &= ~VBIT(a + 1);  /* (its step) */
  if (!L->mem) vobwritten(V, l, set, &h, w);
  vremember(V, L);
  if (L->mem) vstoreall(V, &V->st, head, 0);
  V->loop = l;
  if ((L->first = (VR)newblock(V, pre)) == 0) return 0;
  vfall(V, pre, L->first);
  if (L->mem) return vnewera(V, L->first, head, 0, 0);
  V->st.block = L->first; V->st.snap = 0;
  mk = L->mark = L->kill ? vmarker(V) : 0;
  vobopen(V, l, &h, w);
  memcpy(L->start, V->st.s, sizeof(L->start));
  for (s = 0; s < 64; s++) if (L->kill >> s & 1) V->st.v[s] = mk;
  if (a >= 0) vcounters(V, L, a);
  return R->why == NULL;
}

/* cut the table back to where loop 'l' began (0: the call) */
void vcut (VC *V, int l) {
  VLoop *L = &V->loops[l];
  int i, b;
  for (i = V->nir - 1; i >= L->nir; i--) {
    V->chain[VI(i)->op] = VI(i)->prev;
    V->blocks[VI(i)->block].cut = 1;
  }
  V->nir = L->nir;
  for (b = 0; b < L->nblocks; b++) {
    VBlock *B = &V->blocks[b];
    VR r, last = 0;
    while (B->phi >= L->nir) B->phi = VI(B->phi)->next;
    if (B->store >= L->nir) B->store = 0;
    if (B->snap >= L->nsnaps) B->snap = 0;
    if (!B->cut) continue;
    B->cut = 0;
    for (r = B->first; r; r = VI(r)->next)
      if (r < L->nir) {
        if (r == B->store) B->before = last;
        if (last) VI(last)->next = r; else B->first = r;
        last = r;
      }
    if (last) { VI(last)->next = 0; B->last = last; }
    else if (B->first >= L->nir) B->first = B->last = 0;
  }
  for (i = 1; i <= L->nloops; i++) {
    VLoop *M = &V->loops[i];
    while (M->nphi > 0 && M->phiof[M->slots[M->nphi - 1]] >= L->nir)
      M->phiof[M->slots[--M->nphi]] = 0;
  }
  V->blocks[L->pre].term = 0;
  V->nblocks = L->nblocks; V->nsnaps = L->nsnaps; V->nsnapslots = L->nsnapslots;
  V->nconsts = L->nconsts; V->npend = L->npend;
  V->nframes = L->nframes; V->neras = L->neras; V->room = L->room;
  V->nobjs = L->nobjs; V->nobnames = L->nobnames;
  V->tmp = L->tmp;
  V->st = L->in; V->loop = L->outer; V->nloops = L->nloops; V->dead = 0;
  memset(&V->st.s[V->nobnames], 0, (size_t)(VNAMES - V->nobnames) * sizeof(VR));
  for (i = 0; i < V->nobjs; i++)  /* keys that objects got since then */
    while (V->objs[i].n > 0 && V->objs[i].f[V->objs[i].n - 1].name >= V->nobnames) V->objs[i].n--;
}

/* value 'r' becomes one of the start of the loop 'L': 'a', then 'b' */
static void vtophi (VC *V, const VLoop *L, VR r, VR a, VR b) {
  VIns *i = VI(r);
  VBlock *B = &V->blocks[i->block];
  VR *p, last = 0;
  for (p = &V->chain[VO_LOAD]; *p != r; p = &VI(*p)->prev) ;
  *p = i->prev;
  for (p = &B->first; *p != r; p = &VI(*p)->next) last = *p;
  *p = i->next;
  if (B->last == r) B->last = last;
  if (B->before == r) B->before = last;
  for (p = &V->chain[VO_PHI]; *p > r; p = &VI(*p)->prev) ;  /* (in order: 'vcut') */
  i->prev = *p; *p = r;
  for (p = &V->blocks[L->first].phi; *p > r; p = &VI(*p)->next) ;
  i->next = *p; *p = r;
  i->op = VO_PHI; i->a = a; i->b = b; i->c = 0; i->k = 0; i->mem = 0; i->block = L->first;
}

/* An item that each turn of the counted loop 'l' stores, and the next one loads: it is
   loaded before the loop, and then a value of the loop.  Only where that is all that
   the loop stores of its kind, in every turn (else a marker is its last version), and
   all items were checked before it */
static void vcarry (VC *V, int l, int ty) {
  VLoop *L = &V->loops[l];
  int m = VK_ITEM(ty), sub, kf;
  VR s = V->st.v[m], r, prev, t, q, inv, from;
  const VIns *S = VI(s);
  if (!(L->kill >> m & 1) || (L->kill >> VK_TAG(ty) & 1) || S->op != VO_STORE ||
      S->mem != L->mark || S->b == 0 ||
      VI(S->a)->op != VO_PTR || !vdom(V, VI(S->a)->block, L->pre) ||
      vinduct(V, S->b, &inv, &sub) != l) return;
  t = VI(S->a)->a;
  for (r = V->chain[VO_LOAD]; r >= L->nir; r = prev) {
    const VIns *i = VI(r);
    prev = i->prev;
    if (i->a != S->a || i->b != S->b || i->mem != S->mem || i->ty != ty ||
        (i->k != S->k + 8 * sub * L->step && !luaJ_mutated("t2.val.carry"))) continue;
    from = vfirst(V, L, inv, sub, -i->k / 8, &kf);
    for (q = V->chain[VO_ALL]; q; q = VI(q)->prev) {
      const VIns *c = VI(q);
      if (c->a == t && c->b == from && c->c == L->count && c->ty == ty &&
          c->k == VALLK(kf, sub * L->step) && c->mem == V->st.v[VK_TAG(ty)] &&
          vdom(V, c->block, L->pre)) break;
    }
    if (q) {
      VState st = V->st;
      V->st = L->in; V->loop = L->outer; V->st.block = L->pre;
      from = vload(V, ty, S->a, from, -8 * kf, m, 0);
      V->loop = l; V->st = st;
      vtophi(V, L, r, from, S->c);
    }
    return;
  }
}

/* the value 'v' of slot 's' does not fit into 'p', the one at the start of the turns of
   'L'.  What may be so only in the first turn, as a sum that starts from the integer 0:
   that turn comes apart.  Else, or if that did not help, the slot is to hold more */
static void vwiden (VC *V, const VLoop *L, int s, VR p, VR v) {
  VFrame *F = &V->frames[L->frame];
  VSeen *seen = &F->seen[L->head - F->scan->head];
  int has = vrange(V, p), ty = vjoin(has, vrange(V, v)), k, j;
  if (seen->peel != PEEL_DONE &&
      (s >= VFLD || ty != TY_MIX || (has == TY_INT && VI(v)->ty == TY_FLT)))
    seen->peel = PEEL_NOW;
  else if (s < VFLD) {
    if (seen->want == NULL &&
        (seen->want = (unsigned char *)tmem(V->R, VFLD)) == NULL) return;
    seen->want[s] = (unsigned char)ty;
  }
  else {  /* of an object: that is a table before the loop */
    for (k = 0; k < V->nobnames; k++) {
      VR r = L->start[k];
      if (r == VDEAD || (r & VLAZY) || !VISOBJ(r)) continue;
      for (j = 0; j < OB(r)->n; j++)
        if (OB(r)->f[j].name == s) V->bad = OB(r)->loop == L - V->loops ? OB(r)->from : r;
    }
    if (V->bad == 0) V->R->why = "v:types in loop";
  }
}

/* the next turn of the current loop has 'v' for its value 'p', which can hold it */
static void vtonext (VC *V, VR p, VR v, int pc, VR poll) {
  VR x, snap;
  switch (VI(p)->ty) {
    case TY_WAYS:
      if (vanyof(V, v) != p) vputspare(V, v, VI(p)->k, V->st.block);
      break;
    case TY_MIX:
      snap = V->st.snap; V->st.snap = poll;
      v = vfloatof(V, v, &V->st, pc, &x);
      V->st.snap = snap;
      VI(VI(p)->a)->b = v; VI(VI(p)->b)->b = x;
      break;
    case TY_OPT:
      v = voptof(V, v, voptty(V, p), &x);
      VI(VI(p)->a)->b = v; VI(VI(p)->b)->b = x;
      break;
    default: VI(p)->b = v;
  }
}

/* The spare slots of the values of any type get their next ones at the end of a turn, one
   after the other.  A slot whose next value is in such a place gets a copy before that: 1
   if there was one.  An exit from there on needs the copies, too */
static int vcopies (VC *V, const VLoop *L) {
  int i, j, res = 0;
  for (i = 0; i < L->nphi; i++) {
    VR p = L->phiof[L->slots[i]], *v = &V->st.s[L->slots[i]], u;
    if (VI(p)->ty != TY_WAYS || *v == VDEAD || (*v & VLAZY) || VISOBJ(*v) ||
        (u = vanyof(V, *v)) == 0 || u == p) continue;
    for (j = 0; j < L->nphi && L->phiof[L->slots[j]] != u; j++) ;
    if (j == L->nphi) continue;
    j = vtospare(V, *v, V->st.block);
    V->itemty[u = append(V, VO_ANY, TY_WAYS, 0, 0, 0, j, V->st.block)] = V->itemty[p];
    *v = u; res = 1;
  }
  return res;
}

/* The same for fields of objects, which an exit at the end of the turn needs ('vobclose'
   then gives them those of the next one).  They were asked for before */
static int vfieldcopies (VC *V, const VLoop *L) {
  int s, res = 0;
  for (s = VFLD; s < V->nobnames; s++) {
    VR v = V->st.s[s];
    if (v == (VLAZY | V->loop)) v = L->phiof[s];
    if (v == 0 || (v & VLAZY) || VI(v)->op != VO_ANY || VI(v)->block != L->first ||
        luaJ_mutated("t2.val.fieldcopy")) continue;
    res = vtospare(V, v, V->st.block);
    V->st.s[s] = append(V, VO_ANY, TY_WAYS, 0, 0, 0, res, V->st.block);
    V->itemty[V->st.s[s]] = V->itemty[v];
  }
  return res;
}

/* the values at the end of a turn become those of the next one's start: 1; or -1 if one
   does not fit */
static int vnextvals (VC *V, const VLoop *L, int pc, VR poll) {
  int i, s, again = 0;
  for (i = 0; i < L->nphi; i++) {
    VR p = L->phiof[s = L->slots[i]], v = V->st.s[s] == VDEAD ? p : RDS(s);
    if (VISOBJ(v)) { vreal(V, v); v = RDS(s); }
    VDECIDED(v);
    if (vjoin(vrange(V, p), vrange(V, v)) != vrange(V, p)) {
      vwiden(V, L, s, p, v); again = 1;
    }
  }
  if (V->R->why) return 0;
  if (again) return -1;
  vcopies(V, L);
  for (i = 0; i < L->nphi; i++) {
    VR p = L->phiof[s = L->slots[i]];
    vtonext(V, p, V->st.s[s] == VDEAD ? p : RDS(s), pc, poll);
  }
  return V->R->why == NULL;
}

/* the slots of the counted loop 'L' itself */
#define VOWN(L,s)	((s) >= (L)->a + ((L)->run ? 3 : 0) && \
			 (s) < (L)->a + ((L)->run ? 5 : 3))

/* the way out of the counted loop 'L', whose last block is 'b' */
static int vafter (VC *V, const VLoop *L, int b) {
  int s = newblock(V, b);
  if (s == 0) return 0;
  V->blocks[b].succ[1] = (VR)s; V->blocks[b].likely = 1;
  V->blocks[s].pred[0] = (VR)b; V->blocks[s].np = 1;
  V->st.block = (VR)s; V->st.snap = 0;
  for (s = 0; s < V->nobnames; s++) {
    lua_Integer k;
    VR v = V->st.s[s];
    if (VOWN(L, s)) { V->st.s[s] = VDEAD; continue; }
    if (v < V->nir && VI(v)->ty == TY_INT && L->index &&
        vbase(V, v, &k) == L->index)
      V->st.s[s] = PURE(VO_LAST, TY_INT, L->index, vconstint(V, intop(-, k, L->step)), 0);
  }
  if (L->kill && !luaJ_mutated("t2.val.stored")) {  /* (what was stored may be the
                                                      index, too) */
    VR mk = vmarker(V);
    for (s = 0; s < 64; s++) if (L->kill >> s & 1) V->st.v[s] = mk;
  }
  return 1;
}

/* the end of the turn of the current loop, at 'pc'.  -1: a value does not fit into that
   of its start, or an object ('V->bad') has to be a table before it: 'vreopen' */
static int vclose (VC *V, int pc) {
  TR *R = V->R;
  VLoop *L = &V->loops[V->loop];
  int i, s, to = L->run ? pc + 2 : pc + 1, b;
  VR poll, r;
  if (L->mem) {
    if (V->nobjs && V->st.snap == 0) V->st.snap = vsnap(V, L->head, &V->st);
    vstoreall(V, &V->st, L->head, 0); poll = vempty(V, L->head); L->nphi = 0;
  }
  else {  /* (a new one: with the values that the next turn begins with) */
    poll = vsnap(V, L->a >= 0 ? pc : L->head, &V->st);
    if (vcopies(V, L) | vfieldcopies(V, L)) poll = vsnap(V, L->a >= 0 ? pc : L->head, &V->st);
  }
  if (V->nobjs && !L->mem && (i = vobclose(V, L)) <= 0) return i;
  if (L->a >= 0) {  /* values that go on after it */
    VHeld h;
    vheld(V, &V->st, to, &h);
    for (s = 0; s < V->nobnames; s++)
      if (V->st.s[s] != VDEAD && (V->st.s[s] & 0x80ff) == (VLAZY | V->loop))
        V->st.s[s] = h.on[s] && !VOWN(L, s) ? RDS(s) : VDEAD;
  }
  if (L->a >= 0 && L->index == 0) {  /* its step is no constant */
    s = L->a + 2;
    V->st.s[s] = vintarith(V, VO_ADD, L->phiof[s], V->st.s[s - 1]);
  }
  if (R->why) return 0;
  if ((i = vnextvals(V, L, pc, poll)) <= 0) return i;
  if (L->a >= 0 && !L->mem) {
    vcarry(V, V->loop, TY_INT); vcarry(V, V->loop, TY_FLT);
    if (R->why) return 0;
  }
  b = V->st.block;
  V->blocks[b].snap = poll;
  r = append(V, VO_LITTER, 0, 0, 0, 0, L->first, b);
  VI(r)->exit = poll; VI(r)->moved = L->a >= 0 && !L->left;  /* ('vlittercode') */
  L->last = (VR)(V->nblocks - 1);
  V->blocks[b].succ[0] = L->first; V->blocks[L->first].pred[1] = (VR)b; V->blocks[L->first].np = 2;
  if (L->a >= 0) {
    append(V, VO_LOOP, 0, L->counter, L->index, 0, L->step, b);
    V->blocks[b].term = VT_LOOP;
    V->loop = L->outer;
    if (!vafter(V, L, b)) return 0;
  }
  else {
    V->blocks[b].term = VT_FALL;
    V->loop = L->outer; V->dead = 1;
  }
  if (L->run) vlistend(V, pc, L->a - VF->off, PURE(VO_LAST, TY_INT, L->index, vconstint(V, -1), 0),
                      &VF->seen[L->head - VF->scan->head]);
  return R->why == NULL;
}

/* the start of a counted loop at 'pc': its count, and the way without a turn */
int vforprep (VC *V, int pc) {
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
    const TValue *o = frameval(V->R, s + 1);
    down = (o != NULL && ttisinteger(o) && ivalue(o) < 0);
  }
  if (down) by = vintarith(V, VO_SUB, vconstint(V, 0), step);
  if (!ISK(by)) PURE(VO_GE, 0, by, vconstint(V, 1), 0);
  else if (KINT(by) <= 0) return fail(V->R, "v:step");
  if (VI(lim)->ty != TY_INT) {
    lua_Number f = ISK(lim) ? knum(V, lim) : 0;
    if (!(f >= -1e15 && f <= 1e15)) return fail(V->R, "v:for");
    lim = ISK(lim) ? vconstint(V, (lua_Integer)(down ? l_mathop(ceil)(f) : l_floor(f)))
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
  V->blocks[yes].snap = V->st.snap;  /* (again from here) */
  c = vintarith(V, VO_SUB, down ? init : lim, down ? lim : init);
  if (!ISK(by) || KINT(by) != 1) {
    if (!ISK(c)) PURE(VO_GE, 0, c, vconstint(V, 0), 0);
    else if (KINT(c) < 0 && !luaJ_mutated("t2.val.forfar"))
      return fail(V->R, "v:for");  /* (more than 2^63 - 1 steps of 1) */
    if (ISK(c) && ISK(by)) c = vconstint(V, KINT(c) / KINT(by));
    else c = vintarith(V, VO_IDIV, c, by);
  }
  V->st.s[s] = c; V->st.s[s + 1] = step; V->st.s[s + 2] = init;
  return V->R->why == NULL;
}

/* the call at 'pc' of 'ipairs' and the TFORPREP after it: the count of its items of
   one type, and the way without a turn; or see 'vlistturn' */
int vipairs (VC *V, int pc) {
  TR *R = V->R;
  const VFrame *F = VF;
  Instruction i = F->code[pc];
  int a = GETARG_A(i), end = pc + 2 + GETARG_Bx(F->code[pc + 1]), ty, yes, no;
  VR *ra = &V->st.s[F->off];
  VR f = vconstfn(V, RD(a)), t = RD(a + 1), n;
  VSeen *seen = &F->seen[pc + 2 - F->scan->head];
  TValue o;
  if (VISOBJ(t)) t = vreal(V, t);
  if (R->why || !ISTAB(t)) return 0;
  if (f != vconstbits(V, TY_CFN, ADDR(luaJ_ipairs)) || GETARG_B(i) != 2 ||
      GETARG_C(F->code[end]) > 2 ||
      GETARG_A(F->code[end]) != a)  /* (for ... in f, ipairs(t)) */
    return fail(R, "v:iterator");
  vccall(V, a + 6);
  ra[a] = vconstbits(V, TY_CFN, ADDR(luaJ_ipairsaux));
  if ((seen->each = veach(V, pc, end, t)) != 0) {
    ra[a + 2] = vconstint(V, 0); ra[a + 3] = vconstbits(V, TY_NIL, 0);
    return 1;
  }
  ty = vseen(V, t, 1, &o);
  n = TAGGED(VO_RUN, TY_INT, t, vconstint(V, 0), ty);
  ra[a + 2] = vconstbits(V, TY_NIL, 0);
  vbranch(V, VC_LT, vconstint(V, 0), n, &yes, &no);
  if (no) {
    VState st = V->st;
    V->st.block = (VR)no;
    vlistend(V, end, a, 0, seen);
    vgoto(V, end + 2, 1);
    V->st = st;
  }
  V->st.block = (VR)yes;
  V->blocks[yes].snap = V->st.snap;  /* (again from here) */
  seen->count = vaddk(V, n, -1);
  seen->ver = V->st.v[VK_TAGS]; seen->tver = V->st.v[VK_TAG(ty)];
  ra[a + 3] = vconstint(V, 1);
  return R->why == NULL && vopen(V, pc + 2, a, ty);
}

/* The region begins in a loop over 'ipairs'.  This turn's item is checked here, also if it
   is no variable: a check in the turn would leave to the call that gets it, which leads
   here again.  (The loop's own slot of the table is another value than the one that the
   program reads, see 'L->tab') */
int vinlist (VC *V, int a, int nvars) {
  TR *R = V->R;
  VR t = RD(a + 1), i = RD(a + 3), guard;
  TValue o;
  int ty;
  if (R->why || !ISTAB(t)) return 0;
  if (!ttislcf(frameval(R, a)) || fvalue(frameval(R, a)) != luaJ_ipairsaux ||
      VI(i)->ty != TY_INT || nvars > 2) return fail(R, "v:iterator");
  V->st.s[a] = vconstfn(V, RD(a));
  vccall(V, a + 6);
  if ((VF->seen[0].each = veach(V, V->pc, V->pc, t)) != 0)
    return visnil(V, RD(a + 2)) || fail(R, "v:iterator");  /* (to be closed) */
  ty = vseen(V, t, 1, &o);
  if (nvars == 2) guard = WORLD(VO_ITEM, 0, t, i, a + 4);
  else guard = WORLD(VO_BOUND, 0, t, i, -1);
  if (nvars == 2 || !luaJ_mutated("t2.val.iter1"))
    vemit(V, VO_TAG, ty, ARRAYOF(t), i, 0, -1 + (int)sizeof(unsigned), VK_TAG(ty), guard);
  VF->seen[0].count = TAGGED(VO_RUN, TY_INT, t, i, ty);
  VF->seen[0].ver = V->st.v[VK_TAGS];
  VF->seen[0].tver = V->st.v[VK_TAG(ty)];
  return vopen(V, R->head, a, ty);
}

/* Loop 'l' once more, from its start: 'seen', or what it changes, is not as it was then.
   Its pc, or -1 */
int vreopen (VC *V, int l) {
  const VLoop L = V->loops[l];
  VFrame *F = &V->frames[L.frame];
  int a = L.a < 0 ? -1 : L.a - F->off, k;
  VSeen *seen = &F->seen[L.head - F->scan->head];
  VR bad = V->bad;
  V->bad = 0; V->redo = 0;
  for (k = 1; k <= L.end - L.head; k++) seen[k].peel = PEEL_NONE;
  V->frame = L.frame; vcut(V, l); V->pc = L.head;
  if (bad) vreal(V, bad);
  if (seen->peel != PEEL_NOW) return vopen(V, L.head, a, L.run) ? L.head : -1;
  if (L.run) vlistvars(V, L.head, a, RD(a + 3));
  return V->R->why == NULL ? L.head : -1;
}

/* the end of a turn, at 'pc', of the loop from 'head' to 'last'; 'a' and 'run' as for
   'vopen'.  Its new pc, or -1 */
int vback (VC *V, int pc, int head, int last, int a, int run) {
  VSeen *seen = &VF->seen[head - VF->scan->head];
  int res;
  if (seen->peel == PEEL_NOW || seen->peel == PEEL_CALL) {  /* here the loop begins */
    seen->peel = seen->peel == PEEL_NOW ? PEEL_DONE : PEEL_NONE;
    if (a < 0) {
      int b = newblock(V, V->st.block);
      if (b == 0) return -1;
      vfall(V, V->st.block, b); V->st.block = (VR)b; V->st.snap = 0;
    }
    return vopen(V, head, a, run) ? head : -1;
  }
  if ((res = vclose(V, pc)) < 0) return vreopen(V, V->loop);
  seen->peel = PEEL_NONE;
  return res ? last + 1 : -1;
}

/* the end of a turn of a counted loop, at 'pc': its new pc, or -1 */
int vturn (VC *V, int pc) {
  TR *R = V->R;
  const VFrame *F = VF;
  Instruction i = F->code[pc];
  VR *ra = &V->st.s[F->off];
  int run = (GET_OPCODE(i) == OP_TFORCALL), a = GETARG_A(i), last = pc + run, yes, no;
  int head = last + 1 - GETARG_Bx(F->code[last]);
  VSeen *seen = &F->seen[head - F->scan->head];
  const VLoop *L = &V->loops[V->loop];
  int mem = V->loop && L->mem && L->head == head && L->frame == V->frame;
  if (seen->peel == PEEL_NOW || mem) {  /* here is what VO_LOOP does otherwise */
    VR c = run ? seen->count : RD(a), iv = RD(a + (run ? 3 : 2));
    VR step = run ? vconstint(V, 1) : mem ? RD(a + 1) : vconststep(V, head, a + 1);
    VState st;
    if (R->why) return -1;
    if (VI(c)->ty != TY_INT || VI(iv)->ty != TY_INT || VI(step)->ty != TY_INT) {
      R->why = "v:float loop"; return -1;
    }
    vbranch(V, VC_EQ, c, vconstint(V, 0), &yes, &no);
    st = V->st;
    if (yes) {
      V->st.block = (VR)yes;
      if (run) vlistend(V, pc, a, iv, seen);
      else ra[a] = ra[a + 1] = ra[a + 2] = VDEAD;
      vgoto(V, last + 1, 0);
    }
    V->st = st;
    if (no == 0) {
      if (!mem) seen->peel = PEEL_DONE;
      V->dead = 1;
      return last + 1;
    }
    V->st.block = (VR)no; V->st.snap = 0;
    if (run && !luaJ_mutated("t2.val.runsnap"))  /* (the new item is no value yet) */
      V->blocks[no].snap = vsnap(V, pc, &V->st);
    c = vaddk(V, c, -1);
    if (run) seen->count = c; else ra[a] = c;
    ra[a + (run ? 3 : 2)] = vintarith(V, VO_ADD, iv, step);
    if (R->why) return -1;
  }
  return vback(V, pc, head, last, a, run ? seen->run : 0);
}

/* what a loop over 'next' finds in table 't': the types of its keys and values, and
   the first ones; TY_WAYS: several.  Tables with both parts are refused */
static int ventries (VC *V, VR t, int *ty, TValue *o) {
  const Table *h = (const Table *)V->example[t];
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

#define VHASHED(t)	(V->example[t] == NULL || ((const Table *)V->example[t])->asize == 0)
#define VNODES(t)	WORLD(VO_PTR, TY_INT, t, 0, (int)offsetof(Table, node))

/* what the spare slot k has got, like 'o' if that is not nil */
VR vspare (VC *V, int k, const TValue *o) {
  VR r = append(V, VO_ANY, TY_WAYS, 0, 0, 0, k, V->st.block);
  V->itemty[r] = (unsigned char)(ttisnil(o) ? 0 : vtypeof(o));
  return r;
}

/* the value of node 'q', or its key, of any type, like 'o' */
static VR ventry (VC *V, VR q, int key, const TValue *o) {
  VR r;
  int k = vnewspare(V, 1);
  if (k == 0) return 1;
  r = append(V, VO_COPY, 0, q, 0, 0, VSPARE | k, V->st.block);
  VI(r)->d = (VR)key;
  return vspare(V, k, o);
}

/* did a table at 'pc' have the other part, too? */
static int vfailed (VC *V, const Instruction *pc) {
  const TRFact *f = vfact(V, pc);
  return f && (f->failed & FAILED_PLACE);
}

/* Another turn of the generic loop with its TFORCALL at 'call', in register 'a'?  Not if
   'x' is 'y': that way leaves it, with nothing in its slots, but maybe one to be closed
   ('keep').  The block of the other way */
static int vmore (VC *V, VR x, VR y, int a, int call, int first, int keep) {
  VR *ra = &V->st.s[VF->off + a];
  int yes, no;
  VState st;
  vbranch(V, VC_EQ, x, y, &yes, &no);
  st = V->st;
  V->st.block = (VR)yes;
  if (!keep) ra[2] = vconstbits(V, TY_NIL, 0);
  ra[3] = ra[4] = vconstbits(V, TY_NIL, 0);
  vgoto(V, call + 2, first);
  V->st = st;
  V->st.block = (VR)no;
  V->blocks[no].snap = V->st.snap;
  return no;
}

/* on with the turn for which 'vmore' found something: the first, or the next one */
static int vonturn (VC *V, int head, int call, int first) {
  if (V->R->why) return -1;
  if (first) { V->st.snap = 0; return head; }  /* (what is before the loop leaves there) */
  return vback(V, call + 1, head, call + 1, -1, 0);
}

/* the entry of 't' after that with the key 'q'; that is in spare slot '*k' then, its value
   in the next.  For tables with both parts, or if slots have all values */
static VR vnextkey (VC *V, VR t, VR q, int *k) {
  VR sn = vsnapnow(V);
  if (V->R->why || (*k = vnewspare(V, 2)) == 0) return 0;
  q = append(V, VO_NEXTK, TY_INT, t, q, 0, *k, V->st.block);
  VI(q)->exit = sn;
  return q;
}

/* the key and the value of node 'q', which are of type 'ty' as 'o' was */
static VR vnodekey (VC *V, VR q, int ty, const TValue *o, VR guard) {
  VPlace P = {q, 0, (int)offsetof(Node, u.key_val), (int)offsetof(Node, u.key_tt),
              VK_WORLD, o, 0};
  if (ty == TY_WAYS) return ventry(V, q, 1, o);
  P.guard = WORLDG(VO_TAG, ty, q, 0, P.tagoff, guard);
  return vreadat(V, &P, ty);
}

static VR vnodevalue (VC *V, VR q, int ty, const TValue *o, VR guard) {
  VR v;
  if (ty == TY_WAYS) return ventry(V, q, 0, o);
  vemit(V, VO_TAG, ty, q, 0, 0, (int)offsetof(TValue, tt_), VK_TAG(ty), guard);
  v = append(V, VO_LOAD, ty, q, 0, 0, ty == TY_BOOL ? (int)offsetof(TValue, tt_) : 0,
             V->st.block);  /* (stores to fields do not know it) */
  vexof(V, v, o);
  return v;
}

/* item 'q' of 't', the same */
static VR vitemof (VC *V, VR t, VR q, int ty, const TValue *o, VR guard) {
  VPlace P;
  if (ty == TY_WAYS) {
    VR v = vany(V, t, q, 0, 0, TY_WAYS);
    V->itemty[v] = (unsigned char)vtypeof(o);
    return v;
  }
  P = vitemat(ARRAYOF(t), q, 0, o);
  P.guard = vemit(V, VO_TAG, ty, P.base, q, 0, P.tagoff, VK_TAG(ty), guard);
  return vreadat(V, &P, ty);
}

/* a way to the next entry in a loop over 'next' with the slots from 'a' on: from the
   TFORCALL at 'pc' or, before the first one, the TFORPREP; where to go on, or -1.  Slot
   a + 2, which has nil, remembers the node */
int vnextturn (VC *V, int pc, int a, int first) {
  TR *R = V->R;
  const VFrame *F = VF;
  VR *ra = &V->st.s[F->off];
  int call = first ? pc + 1 + GETARG_Bx(F->code[pc]) : pc;
  int head = call + 2 - GETARG_Bx(F->code[call + 1]), n = GETARG_C(F->code[call]);
  int no, ty[2], hash, whole, k = 0;
  VSeen *seen = &F->seen[head - F->scan->head];
  VR t = RD(a + 1), q, v = VDEAD, guard;
  TValue o[2];
  V->refused = 1;
  if (R->why || !ISTAB(t) || !ventries(V, t, ty, o)) return -1;
  hash = VHASHED(t);
  whole = (F->scan->kill[head - F->scan->head] == ~(uint64_t)0 ||
           vfailed(V, &F->code[call]) || vfailed(V, &F->code[V->pc]) ||
           (V->example[t] && !hash && !isdummy((const Table *)V->example[t])));
  if (first) {
    if (vconstfn(V, RD(a)) != vconstbits(V, TY_CFN, ADDR(luaJ_next)) ||
        !visnil(V, RD(a + 2)) || !visnil(V, RD(a + 3)) || n > 2) {
      R->why = "v:iterator"; return -1;
    }
    ra[a] = vconstfn(V, RD(a));
    vccall(V, a + 6);
    if (!whole) { seen->world = V->st.v[VK_KEYS]; seen->nodes = hash ? VNODES(t) : 0; }
  }
  else if (whole) {
    if (vconstfn(V, RD(a)) != vconstbits(V, TY_CFN, ADDR(luaJ_next))) {
      R->why = "v:iterator"; return -1;
    }
  }
  else if (hash && seen->world != V->st.v[VK_KEYS])  /* are its nodes where they were? */
    WORLD(VO_IS, TY_INT, VNODES(t), seen->nodes, 0);
  q = whole ? vways(V, RDW(a + 3)) : first ? vconstint(V, 0) : RD(a + (hash ? 2 : 3));
  if (!first && !whole && VI(q)->ty != (hash ? TY_POS : TY_INT)) {
    R->why = "v:pairs"; return -1;
  }
  V->refused = 0;
  if (whole) q = vnextkey(V, t, q, &k);
  else q = vemit(V, VO_NEXT, hash ? TY_POS : TY_INT, t, q, 0, 0,
                 hash && !first ? VK_KEYS : VK_TAGS, 0);
  if (q == 0) return -1;
  no = vmore(V, q, vconstint(V, 0), a, call, first, whole && !first);
  guard = luaJ_mutated("t2.val.nextguard") ? 0 : vhere(V, no);  /* (there is an entry only here) */
  if (whole) {
    if (first) ra[a + 2] = vconstbits(V, TY_NIL, 0);
    ra[a + 3] = vspare(V, k, &o[0]);
    if (n > 1) v = vspare(V, k + 1, &o[1]);
  }
  else if (hash) {
    if (n > 1) v = vnodevalue(V, q, ty[1], &o[1], guard);
    ra[a + 3] = vnodekey(V, q, ty[0], &o[0], guard);
    ra[a + 2] = q;
  }
  else {
    if (n > 1) v = vitemof(V, t, q, ty[1], &o[1], guard);
    ra[a + 2] = vconstbits(V, TY_NIL, 0);
    ra[a + 3] = q;
  }
  ra[a + 4] = v;
  return vonturn(V, head, call, first);
}

/* the same for a loop over 'ipairs' whose items may have any type ('veach') */
int vlistturn (VC *V, int pc, int a, int first) {
  const VFrame *F = VF;
  VR *ra = &V->st.s[F->off];
  int call = first ? pc + 1 + GETARG_Bx(F->code[pc]) : pc;
  int head = call + 2 - GETARG_Bx(F->code[call + 1]);
  VR t = RD(a + 1), q = RD(a + (first ? 2 : 3)), v;
  TValue o;
  V->refused = 1;
  if (!ISTAB(t)) return -1;
  if (VI(q)->ty != TY_INT || (first && !visnil(V, RD(a + 3)))) {
    V->R->why = "v:iterator"; return -1;
  }
  V->refused = 0;
  q = vintarith(V, VO_ADD, q, vconstint(V, 1));
  setnilvalue(&o);
  vseen(V, t, 1, &o);
  v = ISK(q) ? vany(V, t, 0, 0, (int)KINT(q), TY_WAYS) : vany(V, t, q, 0, 0, TY_WAYS);
  if (V->R->why) return -1;
  V->itemty[v] = (unsigned char)vtypeof(&o);
  vmore(V, PURE(VO_TMPI, TY_INT, v, 0, 0), vconstint(V, LUA_VNIL), a, call, first, 0);
  ra[a + 2] = vconstbits(V, TY_NIL, 0); ra[a + 3] = q;
  ra[a + 4] = GETARG_C(F->code[call]) > 1 ? v : VDEAD;
  return vonturn(V, head, call, first);
}

/* the call of 'pairs' before a loop; 0: it is another function */
int vpairs (VC *V, int a, int b) {
  VR *ra = &V->st.s[VF->off];
  VR f = RD(a), t;
  const Table *h;
  TValue o;
  if (V->R->why || VI(f)->ty != TY_CFN ||
      (ISK(f) ? (uint64_t)KINT(f) : ADDR(V->example[f])) != ADDR(luaJ_pairs)) return 0;
  vconstfn(V, f);
  t = RD(a + 1);
  if (V->R->why || !ISTAB(t)) return -1;
  h = (const Table *)V->example[t];
  if (b != 2 || (h != NULL && h->metatable != NULL && !tagisempty(luaH_getshortstr(
                     h->metatable, luaJ_name(V->R->L, NM_PAIRS), &o)))) {
    V->R->why = "v:pairs"; return -1;
  }
  vccall(V, a + 6);
  WORLD(VO_NOPAIRS, 0, t, 0, luaJ_mutated("t2.val.pairsmt") ? 0 :
        (int)offsetof(Table, metatable));  /* (what it reads: see 'vapart') */
  ra[a] = vconstbits(V, TY_CFN, ADDR(luaJ_next));
  ra[a + 2] = ra[a + 3] = vconstbits(V, TY_NIL, 0);
  return V->R->why == NULL ? 1 : -1;
}

/* the region begins in a loop over 'next' */
int vinpairs (VC *V, int a) {
  VR *ra = V->st.s, t = RD(a + 1);
  TValue o[2];
  int ty[2];
  if (V->R->why || !ISTAB(t) || !ventries(V, t, ty, o)) return 0;
  if (!visnil(V, RD(a + 2))) return fail(V->R, "v:iterator");  /* (to be closed) */
  ra[a] = vconstfn(V, RD(a));
  vccall(V, a + 6);
  if (VHASHED(t)) ra[a + 2] = WORLD(VO_NODE, TY_POS, t, 0, a + 3);
  else if (VI(RD(a + 3))->ty == TY_INT)  /* (the key 0 is not before the first one) */
    PURE(VO_IS, TY_INT, RD(a + 3), vconstint(V, 0), 1);
  VF->seen[0].world = V->st.v[VK_KEYS]; VF->seen[0].nodes = VNODES(t);
  return V->R->why == NULL;
}

/* Did tier 1 never see what the call at 'pc' gives?  Then this way was not taken yet, and
   what it would make unknown where it meets others stays known */
static int vunseen (const VC *V, int pc) {
  Instruction i = VF->code[pc];
  return GET_OPCODE(i) == OP_CALL && GETARG_C(i) != 1 && luaJ_t1saw(VF->scan->p, pc) == 0 &&
         luaJ_threshold(V->R->L, 0) > 1 && vfact(V, &VF->code[pc]) == NULL;
}

/* The instruction at 'pc' was refused: it is a VO_T1; or else the call to its
   function, as when it is in a loop of that, or in a metamethod: what is called may
   yield, and that makes such a frame CIST_FRESH.  Where to go on, or -1 */
int vrefused (VC *V, int pc, int *isnew) {
  int l, g, q, p = -1, f = V->frame;
  int real = f == 0 && VF->seen[pc - VF->scan->head].alt == VREAL;  /* (its short way is in) */
  if ((f == 0 && !V->refused) || V->full) return -1;
  if (V->refused && vunseen(V, pc)) {
    V->R->why = NULL; V->redo = V->refused = V->bad = 0;
    vdropway(V, pc, f);
    vcut(V, f == 0 ? 0 : VMAXLOOP + VF->depth);
    vexit(V, pc, EX_GUARD); V->dead = 1;
    return pc + 1;
  }
  if (luaJ_statson(V->R->L))
    fprintf(stderr, "[jit] tier2: as in tier 1: op %d, line %d: %s\n",
            (int)GET_OPCODE(VF->code[pc]), luaG_getfuncline(VF->scan->p, pc),
            V->R->why ? V->R->why : "-");
  for (; V->frame > 0; pc = VF->callpc, V->frame = VF->parent) {
    int ok = vsimple(VF->code[pc]);
    for (l = V->loop; l; l = V->loops[l].outer)
      if (V->loops[l].frame > 0 && V->loops[l].frame <= V->frame) ok = 0;
    for (g = V->frame; g > 0; g = V->frames[g].parent)
      if (V->frames[g].mm || V->frames[g].way) ok = 0;
    if (ok) break;
  }
  if (V->frame == 0 && VISMMBIN(GET_OPCODE(VF->code[pc]))) pc--;  /* (the operator) */
  for (g = V->frame, q = pc; g > 0; g = V->frames[g].parent) q = V->frames[g].callpc;
  V->R->why = NULL; V->redo = V->refused = V->bad = 0; V->pc = pc; V->R->pc = q;
  vsettier1(V, q, V->frame == 0 && !real);
  for (l = V->loop; l; l = V->loops[l].outer)
    if (V->loops[l].frame == 0 && !V->loops[l].mem) p = l;
  vdropway(V, pc, p < 0 ? V->frame : 0);
  if (p < 0) {
    vcut(V, V->frame == 0 ? 0 : VMAXLOOP + VF->depth);
    if (V->frame == 0 && !real) return pc;
    return vtier1(V, pc) ? pc + 1 : -1;
  }
  V->frames[0].seen[V->loops[p].head - V->frames[0].scan->head].peel = PEEL_NONE;
  *isnew = 1;
  return vreopen(V, p);  /* loops around it: once more */
}

#endif
