/*
** $Id: ljit_r_vobj.h $
** Copy-and-patch JIT, tier 2: tables that a region makes (included by
** ljit_r_val.h)
** See Copyright Notice in lua.h
**
** The table of a constructor is an OBJECT first: a value without code (VO_OBJ).
** Its fields are names of the state, as slots are, behind those of the frame
** ('VOb'); 0: the key is not there.  So joins, loops and exits know nothing
** special of fields.  An exit makes the objects that its slots have.  What needs
** a table gets one ('vreal'), and all names of the object have that from then on.
**   Where two ways meet with different objects, or a variable has another one in
** the next turn of a loop ('acc = acc + d'), and nobody else has them, a new
** object stands for both, and only its fields depend on the way.  Else they get
** real; one that is made before a loop but needed in it, before the loop.
**   Making a table is no store: an exit may go back to before it, and what was
** made is garbage.  Nothing of this runs a collection: when one is due the
** region leaves, and every exit that made a table looks.
*/

#define VISOBJ(r)  \
	((r) != 0 && (r) != VDEAD && !((r) & VLAZY) && VI(r)->ty == TY_OBJ)
#define OB(r)	(&V->ob[VI(r)->k])

/* the slots that are read from 'pc' on */
static uint64_t vlivemask (const VC *V, int pc) {
  return (pc >= V->R->h && pc <= V->e + 1) ? V->live[pc - V->R->h]
                                           : vlocals(V->R->p, pc);
}

/* which names count in the state 'q', whose live slots are 'l', and how often
   each object is held */
static void vholds (VC *V, const VState *q, VR r, VHeld *h) {
  int j;
  const VOb *o;
  if (!VISOBJ(r) || h->n[VI(r)->k]++ > 0) return;
  o = OB(r);
  for (j = 0; j < o->n; j++)
    if (q->s[o->name[j]] != 0) {
      h->on[o->name[j]] = 1;
      vholds(V, q, q->s[o->name[j]], h);
    }
}
static void vheld (VC *V, const VState *q, uint64_t l, VHeld *h) {
  int s;
  memset(h, 0, sizeof(*h));
  for (s = 0; s < V->R->p->maxstacksize; s++)
    if (l >> s & 1) { h->on[s] = 1; vholds(V, q, q->s[s], h); }
}

/* a new object like 'like', or without keys */
static VR vnewob (VC *V, const VOb *like) {
  VOb *o = &V->ob[V->nob];
  VR r;
  if (V->nob == VMAXOB) { V->R->why = "v:objects"; return 1; }
  if (like) *o = *like;
  else memset(o, 0, sizeof(*o));
  o->loop = o->from = 0;
  r = append(V, VO_OBJ, TY_OBJ, 0, 0, 0, V->nob++, V->st.block);
  return r;
}
static int vnewname (VC *V) {
  if (V->nn == VNAMES) { V->R->why = "v:names"; return VNAMES - 1; }
  return V->nn++;
}

/* index of the key 'k', or 'i' if that is NULL; or -1 */
static int vobkey (const VOb *o, const TString *k, lua_Integer i) {
  int j;
  for (j = 0; j < o->n; j++)
    if (o->key[j] == k && (k != NULL || o->ikey[j] == i)) return j;
  return -1;
}

/* where key 'j' is in the copy of the template: a node ('nodenc'), an item
   (its index; '*item'), or 0 */
static uint32_t vobplace (const VOb *o, int j, int *item) {
  const Table *t = &o->tpl->t;
  const TValue *v;
  *item = (o->key[j] == NULL);
  if (*item)
    return o->ikey[j] >= 1 && o->ikey[j] <= (lua_Integer)t->asize ? (uint32_t)o->ikey[j] : 0;
  v = luaH_Hgetshortstr((Table *)(uintptr_t)t, (TString *)(uintptr_t)o->key[j]);
  return isabstkey(v) ? 0 : nodenc(t, v);
}

/* a table that looks like the copies of the template of 'o' (V->ex) */
static Table *vexample (VC *V, const VOb *o) {
  const Table *s = &o->tpl->t;
  size_t nb = isdummy(s) ? 0 : o->tpl->nbytes;
  size_t na = s->asize * (sizeof(Value) + 1) + sizeof(unsigned);
  char *b = (char *)tmem(V->R, sizeof(Table) + nb + na);
  Table *t = (Table *)(void *)b;
  if (b == NULL) return NULL;
  *t = *s;
  if (nb != 0) {
    memcpy(b + sizeof(Table), (const char *)s->node - o->tpl->nhead, nb);
    t->node = (Node *)(void *)(b + sizeof(Table) + o->tpl->nhead);
  }
  t->array = (Value *)(void *)(b + sizeof(Table) + nb) + s->asize;
  memset(getArrTag(t, 0), LUA_VEMPTY, s->asize);
  return t;
}

/* a table for object 'r', for all names in the current state */
static VR vreal (VC *V, VR r) {
  int k = VI(r)->k, j, s, item;
  VR t, x;
  Table *e;
  VOb *o = &V->ob[k];
  for (j = 0; j < o->n; j++) {
    x = V->st.s[o->name[j]];
    if (x != 0 && vobplace(o, j, &item) == 0 && VI(x)->ty != TY_NIL) V->R->why = "v:late key";
    if (VISOBJ(x)) vreal(V, x);
  }
  if (V->R->why || (e = vexample(V, o)) == NULL) return 1;
  x = vsnapnow(V);
  t = append(V, VO_NEW, TY_TAB, 0, 0, 0, k, V->st.block);
  VI(t)->d = x;
  V->ex[t] = e;
  VI(t)->ver = V->st.v[VK_TAGS];
  for (j = 0; j < o->n; j++) {  /* (no exit has to know of these stores) */
    int at, kt;
    VR base;
    TValue y;
    if (V->st.s[o->name[j]] == 0) continue;
    x = vrd(V, &V->st, o->name[j]);
    if (VI(x)->ty == TY_NIL) continue;
    at = (int)vobplace(o, j, &item);
    y.tt_ = vtags[VI(x)->ty]; y.value_.gc = (GCObject *)V->ex[x];
    if (item) {
      obj2arr(e, (unsigned)at - 1, &y);
      kt = at - 1 + (int)sizeof(unsigned); at *= -8;
    }
    else {
      at = (int)(BARE((uint32_t)at) >> 8);
      setobj(V->R->L, (TValue *)(void *)((char *)e->node + at), &y);
      kt = at + (int)offsetof(TValue, tt_);
    }
    base = WORLD(VO_PTR, TY_TAB, t, 0, item ? (int)offsetof(Table, array)
                                            : (int)offsetof(Table, node));
    if (VI(x)->ty != TY_BOOL) append(V, VO_STORE, VI(x)->ty, base, 0, x, at, V->st.block);
    append(V, VO_STAG, VI(x)->ty, base, 0, x, kt, V->st.block);
  }
  for (s = 0; s < V->nn; s++)
    if (V->st.s[s] == r) V->st.s[s] = t;
  return t;
}

/* the same in the state 'q' */
static void vrealin (VC *V, VState *q, VR r) {
  if (q == &V->st) vreal(V, r);
  else {
    VState st = V->st;
    V->st = *q; vreal(V, r); *q = V->st;
    V->st = st;
  }
}

/* has object 'r' the object 'x' in a field, or is it that one? */
static int vobhas (VC *V, VR r, VR x) {
  int j;
  if (r == x) return 1;
  if (!VISOBJ(r)) return 0;
  for (j = 0; j < OB(r)->n; j++)
    if (vobhas(V, V->st.s[OB(r)->name[j]], x)) return 1;
  return 0;
}

/* object 'r' [key] = v.  0: it needs a table */
static int vobset (VC *V, VR r, const TString *key, lua_Integer i, VR v) {
  VOb *o = OB(r);
  int j = vobkey(o, key, i);
  if (VISOBJ(v) && vobhas(V, v, r) && !luaJ_mutated("t2.obj.cycle")) return 0;
  if (j < 0) {
    if (o->n == VMAXKEYS) return 0;
    j = o->n;
    o->key[j] = key; o->ikey[j] = i;
    o->name[j] = (unsigned char)vnewname(V);
    if (V->R->why) return 1;
    o->n++;
  }
  V->st.s[o->name[j]] = v;
  return 1;
}

/* the value of object 'r' [key], or 0 */
static VR vobget (VC *V, VR r, const TString *key, lua_Integer i) {
  int j = vobkey(OB(r), key, i);
  if (j < 0 || V->st.s[OB(r)->name[j]] == 0) return vkbits(V, TY_NIL, 0);
  return vrd(V, &V->st, OB(r)->name[j]);
}

/* the length of object 'r', when its items are 1 to n */
static int vobitems (VC *V, VR r) {
  const VOb *o = OB(r);
  int j, n = 0, most = 0;
  for (j = 0; j < o->n; j++)
    if (o->key[j] == NULL && V->st.s[o->name[j]] != 0) {
      n++;
      if (o->ikey[j] > most) most = (int)o->ikey[j];
    }
  return n == most ? n : -1;
}

/* instruction 'pc' with an object.  -1: none, or it is a table now */
static VR vrkc (VC *V, Instruction i);
static int vlowobj (VC *V, int pc) {
  TR *R = V->R;
  Instruction i = R->code[pc];
  const TValue *k = R->p->k;
  OpCode op = GET_OPCODE(i);
  int a = GETARG_A(i), b = getarg(i, POS_B, SIZE_B), c = getarg(i, POS_C, SIZE_C), s;
  uint64_t u;
  VR r = 0;
  if (op == OP_NEWTABLE) {
    const JitTpl *t = tplof(R, pc);
    if (t == NULL) return fail(R, "v:constructor");
    r = vnewob(V, NULL);
    if (R->why) return 0;
    OB(r)->tpl = t; OB(r)->pc = pc;
  }
  else if (op == OP_MOVE || op == OP_NOT) return -1;
  else if (op == OP_SETFIELD || op == OP_SETI || op == OP_SETLIST) {
    VR o = RD(a), v;
    if (R->why) return 0;
    if (op == OP_SETLIST) {
      int n = (int)GETARG_vB(i), j;
      if (n == 0 || TESTARG_k(i) || !VISOBJ(o)) return fail(R, "v:list");
      for (j = 1; j <= n; j++) {
        v = RD(a + j);
        if (R->why || !vobset(V, o, NULL, (lua_Integer)GETARG_vC(i) + j, v))
          return fail(R, "v:list");
      }
      return 1;
    }
    v = vrkc(V, i);
    if (R->why) return 0;
    if (VISOBJ(o) && vobset(V, o, op == OP_SETI ? NULL : tsvalue(&k[b]), b, v))
      return R->why == NULL;
  }
  else if ((op == OP_GETFIELD || op == OP_GETI || op == OP_GETTABLE || op == OP_LEN) &&
           (r = RD(b), VISOBJ(r))) {
    VR y = (op == OP_GETTABLE) ? RD(c) : 0;
    if (R->why) return 0;
    if (op == OP_LEN) {
      int n = vobitems(V, r);
      r = n >= 0 ? vkint(V, n) : 0;
    }
    else if (op == OP_GETTABLE && !(ISK(y) && VI(y)->ty == TY_INT)) r = 0;
    else r = vobget(V, r, op == OP_GETFIELD ? tsvalue(&k[c]) : NULL,
                    op == OP_GETI ? c : op == OP_GETTABLE ? KINT(y) : 0);
  }
  else r = 0;
  if (r != 0) {
    if (R->why) return 0;
    V->st.s[a] = r;
    return 1;
  }
  for (u = vuses(i), s = 0; u; u >>= 1, s++)
    if ((u & 1) && (r = V->st.s[s], VISOBJ(r))) vreal(V, r);
  return R->why ? 0 : -1;
}

/* do two templates make tables with the same keys at the same places? */
static int vsametpl (const JitTpl *a, const JitTpl *b) {
  const Table *t = &a->t, *u = &b->t;
  return a == b || luaJ_mutated("t2.obj.shape") || (t->asize == u->asize && isdummy(t) == isdummy(u) &&
         (isdummy(t) || (gnode(t, 0)->u.lid != 0 &&
                         gnode(t, 0)->u.lid == gnode(u, 0)->u.lid)));
}

/* have 'r' in the state 'q' and 'p' in 'z' the same keys?  (Of one template) */
static int vsameob (VC *V, const VState *q, VR r, const VState *z, VR p) {
  const VOb *o = OB(r), *w = OB(p);
  int j, i, n = 0;
  if (!vsametpl(o->tpl, w->tpl)) return 0;
  for (j = 0; j < w->n; j++) n += (z->s[w->name[j]] != 0);
  for (j = 0; j < o->n; j++) {
    if (q->s[o->name[j]] == 0) continue;
    i = vobkey(w, o->key[j], o->ikey[j]);
    if (i < 0 || z->s[w->name[i]] == 0) return 0;
    n--;
  }
  return n == 0 || luaJ_mutated("t2.obj.keys");
}

/* an object with names of its own for the fields that 'r' has in 'q' */
static VR vcopyob (VC *V, const VState *q, VR r) {
  VR p = vnewob(V, OB(r));
  const VOb *o;
  VOb *w;
  int j;
  if (V->R->why) return 1;
  o = OB(r); w = OB(p);
  for (w->n = j = 0; j < o->n; j++) {
    if (q->s[o->name[j]] == 0) continue;
    w->key[w->n] = o->key[j]; w->ikey[w->n] = o->ikey[j];
    w->name[w->n++] = (unsigned char)vnewname(V);
  }
  w->from = r;
  return p;
}

/* two ways meet at 'pc': the same objects in both, or tables */
static int vobmeet (VC *V, VState *x, VState *y, int pc) {
  uint64_t l = vlivemask(V, pc);
  VHeld hx, hy;
  int s, j;
 again:
  if (V->R->why) return 0;
  vheld(V, x, l, &hx); vheld(V, y, l, &hy);
  for (s = 0; s < V->nn; s++) {  /* (it grows) */
    VR u = x->s[s], v = y->s[s];
    if (!hx.on[s] || !hy.on[s]) continue;
    if (!VISOBJ(u) && !VISOBJ(v)) continue;
    if (VISOBJ(u) && VISOBJ(v) && vsameob(V, x, u, y, v)) {
      VR p;
      if (u == v) continue;
      if ((hx.n[VI(u)->k] == 1 && hy.n[VI(v)->k] == 1) || luaJ_mutated("t2.obj.meet")) {
        p = vcopyob(V, x, u);
        if (V->R->why) return 0;
        for (j = 0; j < OB(p)->n; j++) {
          int n = OB(p)->name[j];
          int m = OB(v)->name[vobkey(OB(v), OB(p)->key[j], OB(p)->ikey[j])];
          x->s[n] = vrd(V, x, OB(u)->name[vobkey(OB(u), OB(p)->key[j], OB(p)->ikey[j])]);
          y->s[n] = vrd(V, y, m);
        }
        x->s[s] = y->s[s] = p;
        goto again;
      }
    }
    if (VISOBJ(u)) vrealin(V, x, u);
    if (VISOBJ(v)) vrealin(V, y, v);
    goto again;
  }
  return 1;
}

/* does the loop from 'pc' to 'e' set key 'j' of an object? */
static int vobwritten (VC *V, int pc, int e, const VOb *o, int j) {
  for (; pc <= e; pc++) {
    Instruction i = V->R->code[pc];
    OpCode op = GET_OPCODE(i);
    if (o->key[j] ? op == OP_SETFIELD && tsvalue(&V->R->p->k[GETARG_B(i)]) == o->key[j]
                  : op == OP_SETI || op == OP_SETLIST) return 1;
  }
  return 0;
}

/* names that the loop from 'pc' to 'e' sets, 'set' of the slots: in 'w'.  First
   'real' (before it): objects there that somebody else has, too */
static void vobset_ (VC *V, int pc, int e, uint64_t set, VHeld *h, unsigned char *w) {
  uint64_t l = vlivemask(V, pc);
  int s, k, j;
 again:
  if (V->R->why) return;
  memset(w, 0, VNAMES);
  vheld(V, &V->st, l, h);
  for (s = 0; s < V->R->p->maxstacksize; s++) w[s] = (unsigned char)(set >> s & 1);
  for (k = 0; k < V->nob; k++)
    for (j = 0; h->n[k] > 0 && j < V->ob[k].n; j++)
      w[V->ob[k].name[j]] = (unsigned char)vobwritten(V, pc, e, &V->ob[k], j);
  for (s = 0; s < V->nn; s++) {
    VR r = V->st.s[s];
    if (w[s] && h->on[s] && VISOBJ(r) && h->n[VI(r)->k] > 1 &&
        !luaJ_mutated("t2.obj.open")) {
      vreal(V, r); goto again;
    }
  }
}

/* the start of loop 'l': names that it sets ('w') have a value for each turn; an
   object gets one that stands for all */
static void vobopen (VC *V, int l, VHeld *h, unsigned char *w) {
  VLoop *L = &V->lp[l];
  int s, j;
  for (s = 0; s < V->nn && V->R->why == NULL; s++) {  /* (it grows) */
    VR r = V->st.s[s];
    if (!w[s] || (s >= V->R->p->maxstacksize && !h->on[s])) continue;
    if (h->on[s] && VISOBJ(r)) {
      VR p = vcopyob(V, &L->in, r);
      if (V->R->why) return;
      OB(p)->loop = l;
      for (j = 0; j < OB(p)->n; j++) {
        const VOb *o = OB(r), *q = OB(p);
        int n = q->name[j];
        L->in.s[n] = V->st.s[n] =
          vrd(V, &L->in, o->name[vobkey(o, q->key[j], q->ikey[j])]);
        h->on[n] = w[n] = 1;
      }
      V->st.s[s] = p;
    }
    else if (s < V->R->p->maxstacksize || r != 0) V->st.s[s] = h->on[s] ? (VR)(VLAZY | l) : VDEAD;
  }
}

/* The end of a turn: what was an object at the start of the loop must be one with
   the same keys, that nobody else has, and its fields become those of the next
   turn.  -1: a slot had something else, try with the first turn apart ('first');
   -2: 'V->bad' has to be a table before the loop */
static int vobclose (VC *V, VLoop *L, int first) {
  struct { int s; VR h, v; } q[VNAMES];
  uint64_t l = V->live[L->head - V->R->h];
  VHeld held;
  VState then;
  int n, i, j, s;
 again:
  if (V->R->why) return 0;
  vheld(V, &V->st, l, &held);
  for (n = s = 0; s < V->R->p->maxstacksize; s++)
    if (l >> s & 1) { q[n].s = s; q[n].h = L->start[s]; q[n++].v = V->st.s[s]; }
  then = V->st;
  for (i = 0; i < n; i++) {
    VR h = q[i].h, v = q[i].v;
    const VOb *o, *w;
    if (h == VDEAD) continue;
    if (!VISOBJ(h)) {
      if (!VISOBJ(v)) { then.s[q[i].s] = v; continue; }
      if (first) return -1;
      vreal(V, v);
      goto again;
    }
    o = OB(h);
    if (v != h && !(VISOBJ(v) && o->loop == (int)(L - V->lp) &&
                    (held.n[VI(v)->k] == 1 || luaJ_mutated("t2.obj.shared")))) goto bad;
    w = OB(v);
    if (!vsametpl(o->tpl, w->tpl)) goto bad;
    for (j = 0; j < w->n; j++)
      if (V->st.s[w->name[j]] != 0 && vobkey(o, w->key[j], w->ikey[j]) < 0) goto bad;
    for (j = 0; j < o->n; j++) {
      int m = vobkey(w, o->key[j], o->ikey[j]), here = o->name[j];
      if (m < 0) goto bad;
      m = w->name[m];
      if ((L->start[here] == 0) != (V->st.s[m] == 0)) goto bad;
      if (L->start[here] == 0) continue;
      if (n == VNAMES) return fail(V->R, "v:names");
      q[n].s = here; q[n].h = L->start[here];
      q[n++].v = VISOBJ(V->st.s[m]) || V->st.s[m] == VDEAD ? V->st.s[m] : vrd(V, &V->st, m);
    }
    then.s[q[i].s] = h;
    continue;
   bad:
    V->bad = o->loop == (int)(L - V->lp) ? o->from : h;
    return -2;
  }
  V->st = then;
  return V->R->why == NULL;
}

/* the objects of slots in an exit, those in fields first: each with its fields */
#define VS_OBJ	0xffff
static void vsnapob (VC *V, const VState *q, VR r, VHeld *h) {
  const VOb *o;
  int j;
  if (!VISOBJ(r) || h->n[VI(r)->k] == 0) return;
  h->n[VI(r)->k] = 0;
  o = OB(r);
  for (j = 0; j < o->n; j++) vsnapob(V, q, q->s[o->name[j]], h);
  if (V->nse >= VMAXSE - VMAXKEYS - 2) { V->R->why = "v:exits"; return; }
  V->se[V->nse].s = VS_OBJ; V->se[V->nse++].v = r;
  for (j = 0; j < o->n; j++)
    if (q->s[o->name[j]] != 0) {
      VR v = q->s[o->name[j]];
      if (!VISOBJ(v)) v = vrd(V, q, o->name[j]);
      V->se[V->nse].s = (VR)j; V->se[V->nse++].v = v;
    }
}

/* the code that makes object 'r' in slot 's', its 'n' fields 'f' being in the
   slots after it */
static int vobmake (VC *V, VR r, int s, const VSlot *f, int n) {
  TR *R = V->R;
  const VOb *o = OB(r);
  VTpl y, *d;
  Item *t;
  int j, item;
  memset(&y, 0, sizeof(y));
  y.na = o->tpl->t.asize;
  y.nh = isdummy(&o->tpl->t) ? 0 : sizenode(&o->tpl->t);
  y.top = s + n + 1; y.n = n; y.tpl = o->tpl; y.whole = 1; y.id = -1 - s;
  for (j = 0; j < n; j++) {
    int k = f[j].s;
    uint32_t at = vobplace(o, k, &item);
    y.f[j].key = (TString *)(uintptr_t)o->key[k];
    y.f[j].i = o->ikey[k]; y.f[j].slot = s + 1 + j;
    y.f[j].at = (item || at == 0) ? VNOTPL : BARE(at) >> 8;
    y.whole &= (y.f[j].at != VNOTPL);
  }
  for (d = R->v->tpls; d != NULL; d = d->next) {
    y.next = d->next;
    if (memcmp(d, &y, sizeof(y)) == 0) break;
  }
  if (d == NULL) {
    if ((d = (VTpl *)malloc(sizeof(y))) == NULL) return fail(R, "out of memory");
    y.next = R->v->tpls; *d = y; R->v->tpls = d;
  }
  if ((j = slotitem(R, JIT_ST_tr_real, s)) < 0) return 0;
  t = &R->items[j]; t->pc0 = ADDR(d);
  return 1;
}
