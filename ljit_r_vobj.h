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
**   Its metatable is a field, too, with the key VMT.  It is always the same value where
** ways meet or a loop goes on, else the object gets real.
**   Making a table is no store: an exit may go back to before it, and what was
** made is garbage.  Nothing of this runs a collection: when one is due the
** region leaves, and every exit that made a table looks.
*/

#define VISOBJ(r)  \
	((r) != 0 && (r) != VDEAD && !((r) & VLAZY) && VI(r)->ty == TY_OBJ)
#define OB(r)	(&V->ob[VI(r)->k])
#define VMT	((const TString *)&vmt)
#define VTAGOF	0x1000	/* | slot: the tag of the number stored there before as a float */
#define VISOF	0x2000	/* | slot: 0 if the value stored there before is a nil */
#define VSPARE	0x4000	/* | that of the slots after the frames */
#define VTMP	VSPARE	/* the first of these */
/* of a value of two parts: what the second one is for its slot */
#define VPAIR(r)	(VI(r)->ty == TY_MIX ? VTAGOF : VI(r)->ty == TY_OPT ? VISOF : 0)
#define VS_OBJ	0xffff

static const char vmt = 0;

/* the registers of the frame that are read from 'pc' on, in the state 'q' */
static uint64_t vlivemask (const VC *V, const VState *q, int pc) {
  const VFrame *F = VF;
  const Proto *p = F->sc->p;
  uint64_t l = VBIT(q->open && q->open != VOPENMEM ? q->open - F->off : p->maxstacksize) - 1;
  int s;
  if (pc >= F->sc->h && pc <= F->sc->e) return l & F->sc->live[pc - F->sc->h];
  l &= vlocals(F->sc, pc);
  for (s = 0; s < p->maxstacksize; s++)  /* (what is no variable is not read there) */
    if (q->s[F->off + s] == VDEAD) l &= ~VBIT(s);
  return l;
}
/* those of the frame around 'F' that are read after the call, or can be seen */
static uint64_t vlivearound (const VC *V, const VState *q, const VFrame *F) {
  const VFrame *P = &V->fr[F->parent];
  int a = VFUNC(F) - P->off;
  uint64_t l = P->sc->live[F->callpc + 1 - P->sc->h] | vlocals(P->sc, F->callpc);
  if (F->res < P->off + a && q->s[F->res] == VDEAD) l &= ~VBIT(F->res - P->off);
  return l & ~VFROM(a);
}

/* which names count in the state 'q' at 'pc', and how often each object is held */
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
static void vheldin (VC *V, const VState *q, int lo, uint64_t l, VHeld *h) {
  for (; l != 0; l >>= 1, lo++)
    if (l & 1) { h->on[lo] = 1; vholds(V, q, q->s[lo], h); }
}
static void vheld (VC *V, const VState *q, int pc, VHeld *h) {
  const VFrame *F = VF;
  memset(h, 0, sizeof(*h));
  vheldin(V, q, F->off, vlivemask(V, q, pc), h);
  for (; F->parent >= 0; F = &V->fr[F->parent]) {
    vheldin(V, q, V->fr[F->parent].off, vlivearound(V, q, F), h);
    vheldin(V, q, VFUNC(F), VBIT(F->va + 1) - 1, h);
  }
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

/* the metatable of object 'r', or 0 */
static VR vobmeta (VC *V, VR r) {
  int j = vobkey(OB(r), VMT, 0);
  return j < 0 || V->st.s[OB(r)->name[j]] == 0 ? 0 : vrd(V, &V->st, OB(r)->name[j]);
}

/* where key 'j' is in the copy of the template 'd': a node ('nodenc'), an item
   (its index; '*item'), or 0 */
static uint32_t vobplace (const VOb *o, const JitTpl *d, int j, int *item) {
  const Table *t = &d->t;
  const TValue *v;
  *item = (o->key[j] == NULL);
  if (o->key[j] == VMT) return 0;
  if (*item)
    return o->ikey[j] >= 1 && o->ikey[j] <= (lua_Integer)t->asize ? (uint32_t)o->ikey[j] : 0;
  v = luaH_Hgetshortstr((Table *)(uintptr_t)t, (TString *)(uintptr_t)o->key[j]);
  return isabstkey(v) ? 0 : nodenc(t, v);
}

/* a table that looks like the copies of the template 'd' (V->ex), behind 'd' */
#define EXTPL(e)	(((const JitTpl *const *)(const void *)(e))[-1])
static Table *vexample (VC *V, const JitTpl *d) {
  const Table *s = &d->t;
  size_t nb = isdummy(s) ? 0 : d->nbytes;
  size_t na = s->asize * (sizeof(Value) + 1) + sizeof(unsigned);
  const JitTpl **p = (const JitTpl **)tmem(V->R, sizeof(*p) + sizeof(Table) + nb + na);
  char *b = (char *)(p + 1);
  Table *t = (Table *)(void *)b;
  if (p == NULL) return NULL;
  *p = d;
  *t = *s;
  if (nb != 0) {
    memcpy(b + sizeof(Table), (const char *)s->node - d->nhead, nb);
    t->node = (Node *)(void *)(b + sizeof(Table) + d->nhead);
  }
  t->array = (Value *)(void *)(b + sizeof(Table) + nb) + s->asize;
  memset(getArrTag(t, 0), LUA_VEMPTY, s->asize);
  return t;
}

/* 'm' is the metatable of the table 't' that was made here; 'now': just now */
static void vsetmeta (VC *V, VR t, VR m, int now) {
  int at = (int)offsetof(Table, metatable);
  VI(t)->c = m; ((Table *)V->ex[t])->metatable = (Table *)V->ex[m];
  if (now) append(V, VO_STORE, TY_TAB, t, 0, m, at, V->st.block);
  else vwrite(V, VO_STORE, TY_TAB, t, 0, m, 0, at, VK_WORLD);
  VI(t)->exact = V->st.v[VK_WORLD];
}

/* the template for a table with the 'n' keys 'on' of object 'o': as the stock functions
   would have it.  NULL: there is none */
static const JitTpl *vlatetpl (VC *V, const VOb *o, const unsigned char *on, int n) {
  const JitTpl *d = o->tpl;
  int j, item;
  if (o->bare && (d = luaJ_tplkey(V->R->L, d, NULL)) == NULL) return NULL;
  for (j = 0; j < n; j++)
    if (vobplace(o, d, on[j], &item) == 0 &&
        (item || (d = luaJ_tplkey(V->R->L, d, (TString *)(uintptr_t)o->key[on[j]])) == NULL))
      return NULL;
  return d;
}

/* a table for object 'r', for all names in the current state */
static VR vreal (VC *V, VR r) {
  int k = VI(r)->k, j, s, item, ev = 0, n = 0;
  unsigned char on[VMAXKEYS];
  VR t, x, m = vobmeta(V, r);
  Table *e;
  VOb *o = &V->ob[k];
  const JitTpl *d;
  for (j = 0; j < o->n; j++) {
    if (V->st.s[o->name[j]] == 0 || o->key[j] == VMT) continue;
    x = V->st.s[o->name[j]] = vrd(V, &V->st, o->name[j]);
    VDECIDED(x);  /* (a nil is not stored) */
    if (VI(x)->ty != TY_NIL) on[n++] = (unsigned char)j;
    if (VISOBJ(x)) vreal(V, x);
  }
  if (V->R->why) return 1;
  if ((d = vlatetpl(V, o, on, n)) == NULL) V->R->why = "v:late key";
  if (d == NULL || (e = vexample(V, d)) == NULL) return 1;
  x = vsnapnow(V);
  t = append(V, VO_NEW, TY_TAB, 0, 0, 0, k, V->st.block);
  VI(t)->d = x;
  V->ex[t] = e;
  VI(t)->ver = V->st.v[VK_TAGS]; VI(t)->exact = V->st.v[VK_WORLD];  /* (of 'c') */
  if (m) vsetmeta(V, t, m, 1);
  for (j = 0; j < o->n; j++) {  /* (no exit has to know of these stores) */
    int at, kt;
    VR base;
    TValue y;
    if (V->st.s[o->name[j]] == 0 || o->key[j] == VMT) continue;
    x = vrd(V, &V->st, o->name[j]);
    if (VI(x)->ty == TY_NIL) continue;
    if (!ev && o->key[j] && strncmp(getshrstr(o->key[j]), "__", 2) == 0) {
      ev = 1; e->flags = 0;  /* (it has a node: BITDUMMY is 0, too) */
      if (!luaJ_mutated("t2.val.lateevent"))
        append(V, VO_STAG, TY_NIL, t, 0, x, (int)offsetof(Table, flags), V->st.block);
    }
    at = (int)vobplace(o, d, j, &item);
    y.tt_ = vtags[VI(x)->ty != TY_WAYS ? VI(x)->ty : V->ity[x] == TY_NIL ? 0 : V->ity[x]];
    y.value_.gc = (GCObject *)V->ex[x];
    if (item) {
      obj2arr(e, (unsigned)at - 1, &y);
      kt = at - 1 + (int)sizeof(unsigned); at *= -8;
    }
    else {
      at = (int)(BARE((uint32_t)at) >> 8);
      { TValue *o_ = (TValue *)(void *)((char *)e->node + at);
        o_->value_ = y.value_; settt_(o_, y.tt_); }  /* (the object may be unknown) */
      kt = at + (int)offsetof(TValue, tt_);
    }
    base = vemit(V, VO_PTR, TY_TAB, t, 0, 0, item ? (int)offsetof(Table, array) :
                 (int)offsetof(Table, node), item ? VK_ARR : VK_WORLD);
    if (VI(x)->ty == TY_MIX || VI(x)->ty == TY_WAYS) {
      int mix = (VI(x)->ty == TY_MIX);
      append(V, VO_PUTNUM, VI(x)->ty, base, 0, mix ? VI(x)->b : x,
             item ? kt + 1 - (int)sizeof(unsigned) : VFIELD + at, V->st.block);
      if (mix) VI(V->n - 1)->d = VI(x)->a;
      if (!luaJ_mutated("t2.val.freshnum")) VI(t)->ver = t;  /* (not ISFRESH: the tag in
                                                        'e' is one of several) */
      continue;
    }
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

/* the kinds of memory with key 'j' of an object.  A loop that stores to them may
   change that field */
#define VKEYS(o,j)	((o)->key[j] == VMT ? 0 : (o)->key[j] ?  \
	VBIT(VK_FIELD((o)->key[j])) : (7 | VBIT(VK_NUM)))

/* may the object 'r' have the metamethod 'e'?  0: no (a check); 1: it had; -1: or it is
   not known */
static int vobevent (VC *V, VR r, TMS e) {
  VR m = vobmeta(V, r);
  const Table *mt;
  uint32_t nc;
  if (m == 0) return 0;
  if ((mt = (const Table *)V->ex[m]) == NULL) return -1;
  if (nodeof(mt, G(V->R->L)->tmname[e], &nc) != NULL) return 1;
  vhasnt(V, m, e);
  return 0;
}

/* the value 'v' of any type is no nil (a check) */
#define vnotnil(V,v)	PURE(VO_NZ, 0, PURE(VO_TMPI, TY_INT, v, 0, 0), 0, 0)

/* may the value 'r' be nil?  Then a metamethod may count, and the key may be none */
#define VMAYNIL(r)	(VI(r)->ty == TY_NIL ||  \
	((VI(r)->ty == TY_WAYS || VI(r)->ty == TY_OPT) && !luaJ_mutated("t2.obj.maynil")))

/* object 'r' [key] = v.  0: it needs a table */
static int vobset (VC *V, VR r, const TString *key, lua_Integer i, VR v) {
  VOb *o = OB(r);
  int j = vobkey(o, key, i), l;
  VR old = j < 0 ? 0 : V->st.s[o->name[j]];
  if (key != VMT && vobmeta(V, r)) {
    if (old != 0) { old = vrd(V, &V->st, o->name[j]); VDECIDED(old); }
    if ((old == 0 || VMAYNIL(old)) && vobevent(V, r, TM_NEWINDEX) != 0) return 0;
  }
  if (VISOBJ(v) && vobhas(V, v, r) && !luaJ_mutated("t2.obj.cycle")) return 0;
  if (j < 0) {
    if (o->n == VMAXKEYS) return 0;
    j = o->n;
    o->key[j] = key; o->ikey[j] = i;
    o->name[j] = (unsigned char)vnewname(V);
    if (V->R->why) return 1;
    o->n++;
  }
  if (key != NULL && key != VMT && V->st.s[o->name[j]] == 0 && VI(v)->ty == TY_NIL &&
      !luaJ_mutated("t2.obj.nilfield")) {  /* no new key */
    VDECIDED(v);
    o->bare |= vobplace(o, o->tpl, j, &l) != 0;
    return 1;
  }
  if (key != NULL && key != VMT && (o->bare || vobplace(o, o->tpl, j, &l) == 0)) {
    /* 'vreal' gives such keys their places in the order of their numbers */
    VDECIDED(v);
    if (VI(v)->ty == TY_NIL) return V->st.s[o->name[j]] == 0;
    for (l = 0; l < o->n && V->st.s[o->name[j]] == 0 && !luaJ_mutated("t2.obj.late"); l++)
      if (o->key[l] != VMT && V->st.s[o->name[l]] != 0) {
        VR x = vrd(V, &V->st, o->name[l]);
        VDECIDED(x);
        /* a new key may take the node of one without a value */
        if (l > j || VI(x)->ty == TY_NIL) return 0;
        if (VI(x)->ty == TY_WAYS && !luaJ_mutated("t2.obj.latenil")) {
          if (vfact(V, VF->code + V->pc)) return 0;
          vnotnil(V, x);
        }
      }
  }
  for (l = V->cur; l; l = V->lp[l].outer)  /* an older one? */
    if (o->name[j] < V->lp[l].nn) { vchanges(V, 0, VKEYS(o, j)); break; }
  V->st.s[o->name[j]] = v;
  return 1;
}

/* the value of object 'r' [key], or 0: it needs a table */
static VR vobget (VC *V, VR r, const TString *key, lua_Integer i) {
  int j = vobkey(OB(r), key, i);
  VR v = 0, m = vobmeta(V, r);
  if (j >= 0 && V->st.s[OB(r)->name[j]] != 0) {
    v = vrd(V, &V->st, OB(r)->name[j]);
    if (m == 0 || VISOBJ(v)) return v;
    VDECIDED(v);
    if (!VMAYNIL(v)) return v;
    if (VI(v)->ty != TY_NIL) return 0;
  }
  if ((j = vobevent(V, r, TM_INDEX)) == 0) return vkbits(V, TY_NIL, 0);
  return j > 0 && key != NULL ? vinheritm(V, m, key) : 0;
}

/* the length of object 'r', when its items are 1 to n */
static int vobitems (VC *V, VR r) {
  const VOb *o = OB(r);
  int j, n = 0, most = 0;
  for (j = 0; j < o->n; j++) {
    VR v = o->key[j] || o->ikey[j] < 1 ? 0 : V->st.s[o->name[j]];
    if (v != 0) { v = vrd(V, &V->st, o->name[j]); VDECIDED(v); }
    if (v != 0 && VI(v)->ty != TY_NIL && VMAYNIL(v)) return -1;
    if (v != 0 && VI(v)->ty != TY_NIL) {
      n++;
      if (o->ikey[j] > most) most = (int)o->ikey[j];
    }
  }
  return n == most ? n : -1;
}

/* instruction 'pc' with an object.  -1: none, or it is a table now */
static VR vrkc (VC *V, Instruction i);
static int vlowobj (VC *V, int pc) {
  TR *R = V->R;
  Instruction i = VF->code[pc];
  const TValue *k = VF->sc->p->k;
  VR *ra = &V->st.s[VF->off];
  OpCode op = GET_OPCODE(i);
  int a = GETARG_A(i), b = getarg(i, POS_B, SIZE_B), c = getarg(i, POS_C, SIZE_C), s;
  uint64_t u;
  VR r = 0;
  if (op == OP_NEWTABLE) {
    const JitTpl *t = luaJ_t1select(VF->sc->p)[pc].tpl;
    if (t == NULL) return fail(R, "v:constructor");
    r = vnewob(V, NULL);
    if (R->why) return 0;
    OB(r)->tpl = t;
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
    if (VI(v)->ty == TY_WAYS && VISOBJ(o)) {
      if (vfact(V, VF->code + pc)) o = vreal(V, o);  /* (it was nil once) */
      else vnotnil(V, v);
    }
    if (VISOBJ(o) && vobset(V, o, op == OP_SETI ? NULL : tsvalue(&k[b]), b, v))
      return R->why == NULL;
  }
  else if ((op == OP_GETFIELD || op == OP_GETI || op == OP_GETTABLE || op == OP_LEN ||
            op == OP_SELF) &&
           (r = RD(b), VISOBJ(r))) {
    VR y = (op == OP_GETTABLE) ? RD(c) : 0;
    if (R->why) return 0;
    if (op == OP_LEN) {
      int n = vobevent(V, r, TM_LEN) ? -1 : vobitems(V, r);
      r = n >= 0 ? vkint(V, n) : 0;
    }
    else if (op == OP_GETTABLE && !(ISK(y) && VI(y)->ty == TY_INT)) r = 0;
    else if (op == OP_SELF) {
      VR o = r;
      r = vobget(V, r, tsvalue(&k[c]), 0);
      if (R->why == NULL) ra[a + 1] = o;
    }
    else r = vobget(V, r, op == OP_GETFIELD ? tsvalue(&k[c]) : NULL,
                    op == OP_GETI ? c : op == OP_GETTABLE ? KINT(y) : 0);
  }
  else r = 0;
  if (r != 0) {
    if (R->why) return 0;
    ra[a] = r;
    return 1;
  }
  for (u = vuses(i), s = 0; u; u >>= 1, s++)
    if ((u & 1) && (r = ra[s], VISOBJ(r))) vreal(V, r);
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
    if (o->key[j] == VMT && q->s[o->name[j]] != z->s[w->name[i]]) return 0;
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
  VHeld hx, hy;
  int s, j;
 again:
  if (V->R->why) return 0;
  vheld(V, x, pc, &hx); vheld(V, y, pc, &hy);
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

/* 'r', or an object in its fields, if somebody else has it, too; or 0 */
static VR vobtwice (VC *V, const VHeld *h, VR r) {
  int j;
  VR x = 0;
  if (!VISOBJ(r)) return 0;
  if (h->n[VI(r)->k] > 1) return r;
  for (j = 0; j < OB(r)->n && x == 0; j++)
    x = vobtwice(V, h, V->st.s[OB(r)->name[j]]);
  return x;
}

/* names that loop 'l' sets, 'set' of its registers: in 'w'.  First 'real' (before
   it): objects there that somebody else has, too */
static void vobset_ (VC *V, int l, uint64_t set, VHeld *h, unsigned char *w) {
  const VLoop *L = &V->lp[l];
  int s, k, j;
  set &= VBIT(VF->sc->p->maxstacksize) - 1;
 again:
  if (V->R->why) return;
  memset(w, 0, VNAMES);
  vheld(V, &V->st, L->head, h);
  for (s = 0; s < VSLOTS; s++) {
    w[VF->off + s] = (unsigned char)(set >> s & 1);
    if (L->up >> s & 1) w[s] = 1;
  }
  for (k = 0; k < V->nob; k++)
    for (j = 0; h->n[k] > 0 && j < V->ob[k].n; j++)
      w[V->ob[k].name[j]] = (L->kill & VKEYS(&V->ob[k], j)) != 0;
  for (s = 0; s < V->nn; s++) {
    VR r;
    if (w[s] && h->on[s] && (r = vobtwice(V, h, V->st.s[s])) != 0 &&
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
    if (!w[s] || (s >= VFLD && !h->on[s])) continue;
    if (h->on[s] && VISOBJ(r)) {
      VR p = vcopyob(V, &L->in, r);
      if (V->R->why) return;
      OB(p)->loop = l;
      for (j = 0; j < OB(p)->n; j++) {
        const VOb *o = OB(r), *q = OB(p);
        int n = q->name[j];
        L->in.s[n] = V->st.s[n] =
          vrd(V, &L->in, o->name[vobkey(o, q->key[j], q->ikey[j])]);
        h->on[n] = 1; w[n] = (q->key[j] != VMT);
      }
      V->st.s[s] = p;
    }
    else if (s < VFLD || r != 0) V->st.s[s] = h->on[s] ? (VR)(VLAZY | l) : VDEAD;
  }
}

/* The end of a turn: what was an object at the start of the loop must be one with
   the same keys, that nobody else has, and its fields become those of the next
   turn.  -1: a slot had something else, try with the first turn apart ('first');
   or 'V->bad' has to be a table before the loop */
static int vobclose (VC *V, VLoop *L, int first) {
  struct { int s; VR h, v; } q[VNAMES];
  VHeld held;
  VState then;
  int n, i, j, s;
 again:
  if (V->R->why) return 0;
  vheld(V, &V->st, L->head, &held);
  for (n = s = 0; s < V->top; s++)
    if (held.on[s]) { q[n].s = s; q[n].h = L->start[s]; q[n++].v = V->st.s[s]; }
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
      if (L->start[here] == 0) { then.s[here] = 0; continue; }  /* (this turn had it) */
      if (o->key[j] == VMT) {
        if (V->st.s[m] != L->start[here] && !luaJ_mutated("t2.obj.metaloop")) goto bad;
        continue;
      }
      if (n == VNAMES) return fail(V->R, "v:names");
      q[n].s = here; q[n].h = L->start[here];
      q[n++].v = VISOBJ(V->st.s[m]) || V->st.s[m] == VDEAD ? V->st.s[m] : vrd(V, &V->st, m);
    }
    then.s[q[i].s] = h;
    continue;
   bad:
    V->bad = o->loop == (int)(L - V->lp) ? o->from : h;
    return -1;
  }
  V->st = then;
  return V->R->why == NULL;
}

/* the objects of slots in an exit, those in fields first: each with its fields */
static void vsnapob (VC *V, VState *q, VR r, unsigned char *done) {
  const VOb *o;
  int j;
  if (!VISOBJ(r) || done[VI(r)->k]) return;
  done[VI(r)->k] = 1;
  o = OB(r);
  for (j = 0; j < o->n; j++) vsnapob(V, q, q->s[o->name[j]], done);
  if (V->nse >= VMAXSE - 2 * VMAXKEYS - 2) { V->R->why = "v:exits"; return; }
  V->se[V->nse].s = VS_OBJ; V->se[V->nse++].v = r;
  for (j = 0; j < o->n; j++)
    if (q->s[o->name[j]] != 0) {
      VR v = vrd(V, q, o->name[j]);
      int two = VI(v)->ty == TY_MIX;
      V->se[V->nse].s = (VR)j; V->se[V->nse++].v = two ? VI(v)->a : v;
      if (two) { V->se[V->nse].s = VTAGOF; V->se[V->nse++].v = VI(v)->b; }
    }
}
/* those of the slots in the exit from 'at' on */
static void vsnapobs (VC *V, VState *q, int at) {
  unsigned char done[VMAXOB] = {0};
  int j, from = V->nse;
  for (j = at; j < from; j++) vsnapob(V, q, V->se[j].v, done);
  if (V->nse - from > V->maxob) V->maxob = V->nse - from;
}

/* the code that makes object 'r' in slot 's', its 'n' fields 'f' being in the
   slots after it, and what the exit needs up to 'top' (a collection keeps that) */
static int vobmake (VC *V, VR r, int s, const VSlot *f, int n, int top) {
  TR *R = V->R;
  const VOb *o = OB(r);
  VTpl y, *d;
  Item *t;
  const JitTpl *c;
  unsigned char on[VMAXKEYS];
  int j, m, item, at = s + 1;
  for (j = m = 0; m < n; m++) {
    int k = f[m].s, l = j;
    if ((k & VTAGOF) || o->key[k] == VMT || VI(f[m].v)->ty == TY_NIL) continue;
    for (; l > 0 && on[l - 1] > k; l--) on[l] = on[l - 1];  /* (in their order) */
    on[l] = (unsigned char)k; j++;
  }
  if ((c = vlatetpl(V, o, on, j)) == NULL) c = o->tpl;  /* ('luaJ_h_real' adds them) */
  memset(&y, 0, sizeof(y));
  y.na = o->tpl->t.asize;  /* (without a template it grows step by step) */
  y.nh = isdummy(&o->tpl->t) ? 0 : sizenode(&o->tpl->t);
  y.tpl = c; y.whole = 1; y.id = -1 - s;
  for (j = m = 0; m < n; m++) {
    int k = f[m].s;
    uint32_t nc;
    if (k & VTAGOF) continue;
    if (o->key[k] == VMT) { y.mt = at++; continue; }
    nc = vobplace(o, c, k, &item);
    y.f[j].key = (TString *)(uintptr_t)o->key[k];
    y.f[j].i = o->ikey[k]; y.f[j].slot = at++;
    y.f[j].at = (item || nc == 0) ? VNOTPL : BARE(nc) >> 8;
    y.whole &= (y.f[j++].at != VNOTPL);
  }
  y.top = top; y.n = j;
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
