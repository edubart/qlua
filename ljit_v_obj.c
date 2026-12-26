/*
** $Id: ljit_v_obj.c $
** The region compiler (ljit_v.h): tables that are not made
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

#define ljit_v_obj_c

#include "lprefix.h"

#include "lua.h"

#include "ljit.h"

#if defined(LUA_USE_JIT)

#include "ljit_v.h"


/* the registers of the frame that are read from 'pc' on, in the state 'q' */
uint64_t vlivemask (const VC *V, const VState *q, int pc) {
  const VFrame *F = VF;
  const Proto *p = F->scan->p;
  uint64_t l = VBIT(q->open && q->open != VOPENMEM ? q->open - F->off : p->maxstacksize) - 1;
  int s;
  if (pc >= F->scan->head && pc <= F->scan->end) return l & F->scan->live[pc - F->scan->head];
  l &= vlocals(F->scan, pc);
  for (s = 0; s < p->maxstacksize; s++)  /* (what is no variable is not read there) */
    if (q->s[F->off + s] == VDEAD) l &= ~VBIT(s);
  return l;
}

/* those of the frame around 'F' that are read after the call, or can be seen */
uint64_t vlivearound (const VC *V, const VState *q, const VFrame *F) {
  const VFrame *P = &V->frames[F->parent];
  int a = VFUNC(F) - P->off;
  uint64_t l = P->scan->live[F->callpc + 1 - P->scan->head] | vlocals(P->scan, F->callpc);
  if (F->result < P->off + a && q->s[F->result] == VDEAD) l &= ~VBIT(F->result - P->off);
  return l & ~VFROM(a);
}

/* which names count in the state 'q' at 'pc', and how often each object is held */
static void vholds (VC *V, const VState *q, VR r, VHeld *h) {
  int j;
  const VOb *o;
  if (!VISOBJ(r) || h->n[VI(r)->k]++ > 0) return;
  o = OB(r);
  for (j = 0; j < o->n; j++)
    if (q->s[o->f[j].name] != 0) {
      h->on[o->f[j].name] = 1;
      vholds(V, q, q->s[o->f[j].name], h);
    }
}

static void vheldin (VC *V, const VState *q, int lo, uint64_t l, VHeld *h) {
  for (; l != 0; l >>= 1, lo++)
    if (l & 1) { h->on[lo] = 1; vholds(V, q, q->s[lo], h); }
}

void vheld (VC *V, const VState *q, int pc, VHeld *h) {
  const VFrame *F = VF;
  memset(h, 0, sizeof(*h));
  vheldin(V, q, F->off, vlivemask(V, q, pc), h);
  for (; F->parent >= 0; F = &V->frames[F->parent]) {
    vheldin(V, q, V->frames[F->parent].off, vlivearound(V, q, F), h);
    vheldin(V, q, VFUNC(F), VBIT(F->nextra + 1) - 1, h);
  }
}

/* a new object like 'like', or without keys */
static VR vnewob (VC *V, const VOb *like) {
  VOb *o = &V->objs[V->nobjs];
  VR r;
  if (V->nobjs == VMAXOB) { V->R->why = "v:objects"; return 1; }
  if (like) *o = *like;
  else memset(o, 0, sizeof(*o));
  o->loop = o->from = 0;
  r = append(V, VO_OBJ, TY_OBJ, 0, 0, 0, V->nobjs++, V->st.block);
  return r;
}

static int vnewname (VC *V) {
  if (V->nobnames == VNAMES) { V->R->why = "v:names"; return VNAMES - 1; }
  return V->nobnames++;
}

/* index of the key 'k', or 'i' if that is NULL; or -1 */
static int vobkey (const VOb *o, const TString *k, lua_Integer i) {
  int j;
  for (j = 0; j < o->n; j++)
    if (o->f[j].key == k && (k != NULL || o->f[j].i == i)) return j;
  return -1;
}

/* the name of the field of object 'o' with the key of 'f', or -1 */
static int vobname (const VOb *o, const VObField *f) {
  int j = vobkey(o, f->key, f->i);
  return j < 0 ? -1 : o->f[j].name;
}

/* the value of object 'r' [key], or 0: it does not have that */
VR vobvalue (VC *V, VR r, const TString *key, lua_Integer i) {
  int j = vobkey(OB(r), key, i);
  return j < 0 || V->st.s[OB(r)->f[j].name] == 0 ? 0 : vread(V, &V->st, OB(r)->f[j].name);
}

/* where key 'j' is in the copy of the template 'd': a node ('nodenc'), an item
   (its index; '*item'), or 0 */
static uint32_t vobplace (const VOb *o, const JitTpl *d, int j, int *item) {
  const Table *t = &d->t;
  const TValue *v;
  *item = (o->f[j].key == NULL);
  if (o->f[j].key == VMT) return 0;
  if (*item)
    return o->f[j].i >= 1 && o->f[j].i <= (lua_Integer)t->asize ? (uint32_t)o->f[j].i : 0;
  v = luaH_Hgetshortstr((Table *)(uintptr_t)t, (TString *)(uintptr_t)o->f[j].key);
  return isabstkey(v) ? 0 : nodenc(t, v);
}

/* a table that looks like the copies of the template 'd' (for V->example), behind 'd' */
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
void vsetmeta (VC *V, VR t, VR m, int now) {
  int at = (int)offsetof(Table, metatable);
  ((Table *)V->example[t])->metatable = (Table *)V->example[m];
  if (VI(t)->op == VO_NEW) VI(t)->c = m;
  if (now) append(V, VO_STORE, TY_TAB, t, 0, m, at, V->st.block);
  else {
    int fresh = (VI(t)->mem == V->st.v[VK_TAGS]);
    vwrite(V, VO_STORE, TY_TAB, t, 0, m, 0, at, VK_WORLD);
    if (!luaJ_mutated("t2.val.lenmt")) vclobber(V, VK_TAGS);  /* (lengths: '__len') */
    if (fresh) VI(t)->mem = V->st.v[VK_TAGS];
  }
  if (VI(t)->op == VO_NEW) VI(t)->d = V->st.v[VK_WORLD];
}

/* the template for a table with the 'n' keys 'on' of object 'o': as the stock functions
   would have it.  NULL: there is none */
static const JitTpl *vlatetpl (VC *V, const VOb *o, const unsigned char *on, int n) {
  const JitTpl *d = o->tpl;
  int j, item;
  if (o->bare && !isdummy(&d->t) && (d = luaJ_tplkey(V->R->L, d, NULL)) == NULL) return NULL;
  for (j = 0; j < n; j++)
    if (vobplace(o, d, on[j], &item) == 0 &&
        (item || (d = luaJ_tplkey(V->R->L, d, (TString *)(uintptr_t)o->f[on[j]].key)) == NULL))
      return NULL;
  return d;
}

/* field 'j' of object 'o' gets its value 'x' in the new table 't' and in its example, both
   made by the template 'd'.  (No exit has to know of these stores) */
static void vrealfield (VC *V, VR t, const VOb *o, const JitTpl *d, int j, VR x) {
  Table *e = (Table *)V->example[t];
  int item, at = (int)vobplace(o, d, j, &item);
  VPlace P;
  TValue y;
  y.tt_ = vtags[VI(x)->ty != TY_WAYS ? VI(x)->ty : V->itemty[x] == TY_NIL ? 0 : V->itemty[x]];
  y.value_.gc = (GCObject *)V->example[x];
  if (item) {
    obj2arr(e, (unsigned)at - 1, &y);
    P = vitemat(ARRAYOF(t), 0, at, NULL);
  }
  else {
    at = (int)(BARE((uint32_t)at) >> 8);
    { TValue *o_ = (TValue *)(void *)((char *)e->node + at);
      o_->value_ = y.value_; settt_(o_, y.tt_); }  /* (the object may be unknown) */
    P = vfieldat(WORLD(VO_PTR, TY_TAB, t, 0, (int)offsetof(Table, node)), at, 0, NULL);
  }
  vputat(V, &P, x, 0, -1);
  if ((VI(x)->ty == TY_MIX || VI(x)->ty == TY_WAYS) && !luaJ_mutated("t2.val.freshnum"))
    VI(t)->mem = t;  /* (not ISFRESH: the tag in 'e' is one of several) */
}

/* a table for object 'r', for all names in the current state */
VR vreal (VC *V, VR r) {
  int k = VI(r)->k, j, s, n = 0;
  unsigned char on[VMAXKEYS];
  VR t, x, m = vobmeta(V, r);
  Table *e;
  VOb *o = &V->objs[k];
  const JitTpl *d;
  for (j = 0; j < o->n; j++) {
    const VObField *f = &o->f[j];
    if (V->st.s[f->name] == 0 || f->key == VMT) continue;
    x = V->st.s[f->name] = vread(V, &V->st, f->name);
    VDECIDED(x);  /* (a nil is not stored) */
    if (VI(x)->ty != TY_NIL) on[n++] = (unsigned char)j;
    if (VISOBJ(x)) vreal(V, x);
  }
  if (V->R->why) return 1;
  if ((d = vlatetpl(V, o, on, n)) == NULL) V->R->why = "v:late key";
  if (d == NULL || (e = vexample(V, d)) == NULL) return 1;
  x = vsnapnow(V);
  t = append(V, VO_NEW, TY_TAB, 0, 0, 0, k, V->st.block);
  VI(t)->exit = x;
  V->example[t] = e;
  VI(t)->moved = 1;  /* (it may get more keys) */
  VI(t)->mem = V->st.v[VK_TAGS]; VI(t)->d = V->st.v[VK_WORLD];  /* (of 'c') */
  if (m) vsetmeta(V, t, m, 1);
  for (j = 0; j < o->n; j++) {
    const VObField *f = &o->f[j];
    if (V->st.s[f->name] == 0 || f->key == VMT) continue;
    x = vread(V, &V->st, f->name);
    if (VI(x)->ty == TY_NIL) continue;
    vrealfield(V, t, o, d, j, x);
  }
  for (s = 0; s < V->nobnames; s++)
    if (V->st.s[s] == r) V->st.s[s] = t;
  return t;
}

/* the same in the state 'q' */
void vrealinstate (VC *V, VState *q, VR r) {
  if (q == &V->st) vreal(V, r);
  else {
    VState st = V->st;
    V->st = *q; vreal(V, r); *q = V->st;
    V->st = st;
  }
}

/* has object 'r' the object 'x' in a field, or is it that one?  Each is asked once:
   'seen' has a bit for those that were */
static int vobhas (VC *V, VR r, VR x, uint64_t *seen) {
  int j;
  if (r == x) return 1;
  if (!VISOBJ(r) || (*seen & VBIT(VI(r)->k))) return 0;
  *seen |= VBIT(VI(r)->k);
  for (j = 0; j < OB(r)->n; j++)
    if (vobhas(V, V->st.s[OB(r)->f[j].name], x, seen)) return 1;
  return 0;
}

/* the kinds of memory with key 'j' of an object.  A loop that stores to them may
   change that field */
#define VKEYS(f)	((f)->key == VMT ? 0 : (f)->key ?  \
	VBIT(VK_FIELD((f)->key)) : (7 | VBIT(VK_NUM)))

/* may the object 'r' have the metamethod 'e'?  0: no (a check); 1: it had; -1: or it is
   not known */
int vobevent (VC *V, VR r, TMS e) {
  VR m = vobmeta(V, r);
  const Table *mt;
  uint32_t nc;
  if (m == 0) return 0;
  if ((mt = (const Table *)V->example[m]) == NULL) return -1;
  if (nodeof(mt, G(V->R->L)->tmname[e], &nc) != NULL) return 1;
  vhasnt(V, m, e, 0);
  return 0;
}

/* may object 'o' have key 'j' now, which has no place in its template?  'vreal' gives such
   keys their places in the order of their numbers */
static int voblate (VC *V, const VOb *o, int j) {
  int l;
  for (l = 0; l < o->n; l++) {
    VR x;
    if (o->f[l].key == VMT || V->st.s[o->f[l].name] == 0) continue;
    x = vread(V, &V->st, o->f[l].name);
    VDECIDED(x);
    /* a new key may take the node of one without a value */
    if (l > j || VI(x)->ty == TY_NIL) return 0;
    if (VI(x)->ty == TY_WAYS && !luaJ_mutated("t2.obj.latenil")) {
      if (VFACT) return 0;
      vnotnil(V, x);
    }
  }
  return 1;
}

/* object 'r' [key] = v.  0: it needs a table */
int vobset (VC *V, VR r, const TString *key, lua_Integer i, VR v) {
  VOb *o = OB(r);
  const VObField *f;
  int j = vobkey(o, key, i), l, isnew;
  uint64_t seen = 0;
  VR old = j < 0 ? 0 : V->st.s[o->f[j].name];
  if (key != VMT && vobmeta(V, r)) {
    if (old != 0) { old = vread(V, &V->st, o->f[j].name); VDECIDED(old); }
    if ((old == 0 || VMAYNIL(old)) && vobevent(V, r, TM_NEWINDEX) != 0) return 0;
  }
  if (VISOBJ(v) && vobhas(V, v, r, &seen) && !luaJ_mutated("t2.obj.cycle")) return 0;
  if (j < 0) {
    if (o->n == VMAXKEYS) return 0;
    j = o->n;
    o->f[j].key = key; o->f[j].i = i;
    o->f[j].name = (unsigned char)vnewname(V);
    if (V->R->why) return 1;
    o->n++;
  }
  f = &o->f[j];
  isnew = (V->st.s[f->name] == 0);
  if (key != VMT) {
    int item, place = (vobplace(o, o->tpl, j, &item) != 0);
    if (!(item && place)) {
      if ((isnew || !place || o->bare) && !luaJ_mutated("t2.obj.newguess"))
        VDECIDED(v);  /* (nil or not: the order of the keys depends on it) */
      if (isnew && VI(v)->ty == TY_NIL && !luaJ_mutated("t2.obj.nilfield")) {  /* no new key */
        o->bare |= place;
        return 1;
      }
      if (o->bare || !place) {
        if (VI(v)->ty == TY_NIL) return isnew;
        if (isnew && !luaJ_mutated("t2.obj.late") && !voblate(V, o, j)) return 0;
        if (item || o->tpl->t.asize > 0)  /* no template ('luaJ_tplkey') */
          o->bare |= !luaJ_mutated("t2.obj.bareitem");
      }
    }
  }
  for (l = V->loop; l; l = V->loops[l].outer)  /* an older one? */
    if (f->name < V->loops[l].nobnames) { vchanges(V, 0, VKEYS(f)); break; }
  V->st.s[f->name] = v;
  return 1;
}

/* the value of object 'r' [key], or 0: it needs a table */
static VR vobget (VC *V, VR r, const TString *key, lua_Integer i) {
  VR m = vobmeta(V, r), v = vobvalue(V, r, key, i);
  int j;
  if (v != 0) {
    if (m == 0 || VISOBJ(v)) return v;
    VDECIDED(v);
    if (!VMAYNIL(v)) return v;
    if (VI(v)->ty != TY_NIL) return 0;
  }
  if ((j = vobevent(V, r, TM_INDEX)) == 0) return vconstbits(V, TY_NIL, 0);
  return j > 0 && key != NULL ? vinheritm(V, m, key, 0) : 0;
}

/* has object 'r' no items, and no room for them?  ('#' of a table with room for items
   leaves a hint there, which decides about later ones with holes) */
static int vobnone (VC *V, VR r) {
  const VOb *o = OB(r);
  int j, n = (o->tpl->t.asize > 0);
  for (j = 0; j < o->n; j++) n |= (o->f[j].key == NULL && o->f[j].i > 0);
  return !n || luaJ_mutated("t2.obj.len");
}

/* what the instruction 'i' reads of object 'r', or 0 */
static VR vobread (VC *V, Instruction i, VR r) {
  const TValue *k = VF->scan->p->k;
  int a = GETARG_A(i), c = getarg(i, POS_C, SIZE_C);
  VR *ra = &V->st.s[VF->off], y;
  switch (GET_OPCODE(i)) {
    case OP_LEN:
      return vobevent(V, r, TM_LEN) == 0 && vobnone(V, r) ? vconstint(V, 0) : 0;
    case OP_GETFIELD: return vobget(V, r, tsvalue(&k[c]), 0);
    case OP_GETI: return vobget(V, r, NULL, c);
    case OP_GETTABLE:
      y = RD(c);
      if (V->R->why || !ISK(y) || VI(y)->ty != TY_INT) return 0;
      return vobget(V, r, NULL, KINT(y));
    default:  /* OP_SELF */
      y = vobget(V, r, tsvalue(&k[c]), 0);
      if (V->R->why == NULL) ra[a + 1] = r;
      return y;
  }
}

/* the items of a list go into the object 'o' */
static int voblist (VC *V, Instruction i, VR o) {
  int n = (int)GETARG_vB(i), j;
  if (VISCOPY(o)) return 1;  /* (its items are in it) */
  if (n == 0 || TESTARG_k(i) || !VISOBJ(o)) return fail(V->R, "v:list");
  for (j = 1; j <= n; j++) {
    VR v = RD(GETARG_A(i) + j);
    if (V->R->why || !vobset(V, o, NULL, (lua_Integer)GETARG_vC(i) + j, v))
      return fail(V->R, "v:list");
  }
  return 1;
}

int vlowobj (VC *V, int pc) {
  TR *R = V->R;
  Instruction i = VF->code[pc];
  const TValue *k = VF->scan->p->k;
  VR *ra = &V->st.s[VF->off];
  OpCode op = GET_OPCODE(i);
  int a = GETARG_A(i), b = getarg(i, POS_B, SIZE_B), s;
  uint64_t u;
  VR r = 0;
  if (op == OP_NEWTABLE) {
    const JitTpl *t = luaJ_t1select(VF->scan->p)[pc].tpl;
    if (t == NULL) return fail(R, "v:constructor");
    r = vnewob(V, NULL);
    if (R->why) return 0;
    OB(r)->tpl = t;
  }
  else if (op == OP_MOVE || op == OP_NOT) return -1;
  else if (op == OP_SETFIELD || op == OP_SETI || op == OP_SETLIST) {
    VR o = RD(a), v;
    if (R->why) return 0;
    if (op == OP_SETLIST) return voblist(V, i, o);
    v = voperandc(V, i);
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
           (r = RD(b), VISOBJ(r)))
    r = R->why ? 0 : vobread(V, i, r);
  else r = 0;
  if (R->why) return 0;
  if (r != 0) {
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
  return a == b || luaJ_mutated("t2.obj.shape") ||
         (t->asize == u->asize && isdummy(t) == isdummy(u) &&
         (isdummy(t) || (gnode(t, 0)->u.lid != 0 &&
                         gnode(t, 0)->u.lid == gnode(u, 0)->u.lid)));
}

/* may key 'j' of 'o', which the template has no place for, come before key 'last' of 'w'?
   ('vreal' gives such keys their places in this order) */
static int vlateorder (const VOb *o, int j, int i, int *last) {
  int item;
  if (luaJ_mutated("t2.obj.lateorder")) return 1;
  if (o->f[j].key == VMT || (!o->bare && vobplace(o, o->tpl, j, &item) != 0)) return 1;
  if (i < *last) return 0;
  *last = i;
  return 1;
}

/* have 'r' in the state 'q' and 'p' in 'z' the same keys?  (Of one template) */
static int vsameob (VC *V, const VState *q, VR r, const VState *z, VR p) {
  const VOb *o = OB(r), *w = OB(p);
  int j, i, n = 0, last = -1;
  if (!vsametpl(o->tpl, w->tpl) ||
      (o->bare != w->bare && !luaJ_mutated("t2.obj.bareways"))) return 0;
  for (j = 0; j < w->n; j++) n += (z->s[w->f[j].name] != 0);
  for (j = 0; j < o->n; j++) {
    if (q->s[o->f[j].name] == 0) continue;
    i = vobname(w, &o->f[j]);
    if (i < 0 || z->s[i] == 0) return 0;
    if (!vlateorder(o, j, vobkey(w, o->f[j].key, o->f[j].i), &last)) return 0;
    if (o->f[j].key == VMT && q->s[o->f[j].name] != z->s[i]) return 0;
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
    if (q->s[o->f[j].name] == 0) continue;
    w->f[w->n] = o->f[j];
    w->f[w->n++].name = (unsigned char)vnewname(V);
  }
  w->from = r;
  return p;
}

/* two ways meet at 'pc': the same objects in both, or tables */
int vobmeet (VC *V, VState *x, VState *y, int pc) {
  VHeld hx, hy;
  int s, j;
 again:
  if (V->R->why) return 0;
  vheld(V, x, pc, &hx); vheld(V, y, pc, &hy);
  for (s = 0; s < V->nobnames; s++) {  /* (it grows) */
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
          const VObField *f = &OB(p)->f[j];
          x->s[f->name] = vread(V, x, vobname(OB(u), f));
          y->s[f->name] = vread(V, y, vobname(OB(v), f));
        }
        x->s[s] = y->s[s] = p;
        goto again;
      }
    }
    if (VISOBJ(u)) vrealinstate(V, x, u);
    if (VISOBJ(v)) vrealinstate(V, y, v);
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
    x = vobtwice(V, h, V->st.s[OB(r)->f[j].name]);
  return x;
}

/* names that loop 'l' sets, 'set' of its registers: in 'w'.  First 'real' (before
   it): objects there that somebody else has, too */
void vobwritten (VC *V, int l, uint64_t set, VHeld *h, unsigned char *w) {
  const VLoop *L = &V->loops[l];
  int s, k, j;
  set &= VBIT(VF->scan->p->maxstacksize) - 1;
 again:
  if (V->R->why) return;
  memset(w, 0, VNAMES);
  vheld(V, &V->st, L->head, h);
  for (s = 0; s < VSLOTS; s++) {
    w[VF->off + s] = (unsigned char)(set >> s & 1);
    if (L->up >> s & 1) w[s] = 1;
  }
  for (k = 0; k < V->nobjs; k++)
    for (j = 0; h->n[k] > 0 && j < V->objs[k].n; j++)
      w[V->objs[k].f[j].name] = (L->kill & VKEYS(&V->objs[k].f[j])) != 0;
  for (s = 0; s < V->nobnames; s++) {
    VR r;
    if (w[s] && h->on[s] && (r = vobtwice(V, h, V->st.s[s])) != 0 &&
        !luaJ_mutated("t2.obj.open")) {
      vreal(V, r); goto again;
    }
  }
}

/* the start of loop 'l': names that it sets ('w') have a value for each turn; an
   object gets one that stands for all */
void vobopen (VC *V, int l, VHeld *h, unsigned char *w) {
  VLoop *L = &V->loops[l];
  int s, j;
  for (s = 0; s < V->nobnames && V->R->why == NULL; s++) {  /* (it grows) */
    VR r = V->st.s[s];
    if (!w[s] || (s >= VFLD && !h->on[s])) continue;
    if (h->on[s] && VISOBJ(r)) {
      VR p = vcopyob(V, &L->in, r);
      if (V->R->why) return;
      OB(p)->loop = l;
      for (j = 0; j < OB(p)->n; j++) {
        const VObField *f = &OB(p)->f[j];
        L->in.s[f->name] = V->st.s[f->name] = vread(V, &L->in, vobname(OB(r), f));
        h->on[f->name] = 1; w[f->name] = (f->key != VMT);
      }
      V->st.s[s] = p;
    }
    else if (s < VFLD || r != 0) V->st.s[s] = h->on[s] ? (VR)(VLAZY | l) : VDEAD;
  }
}

/* may 'v', in a slot at the end of a turn of 'L', be the object 'h' of the next one? */
static int vobnext (VC *V, const VLoop *L, const VHeld *held, VR h, VR v) {
  const VOb *o = OB(h), *w;
  int j, last = -1;
  if (v != h && !(VISOBJ(v) && o->loop == (int)(L - V->loops) &&
                  (held->n[VI(v)->k] == 1 || luaJ_mutated("t2.obj.shared")))) return 0;
  w = OB(v);
  if (!vsametpl(o->tpl, w->tpl) ||
      (o->bare != w->bare && !luaJ_mutated("t2.obj.bareways"))) return 0;
  for (j = 0; j < w->n; j++)
    if (V->st.s[w->f[j].name] != 0 && vobname(o, &w->f[j]) < 0) return 0;
  for (j = 0; j < o->n; j++) {
    VR start = L->start[o->f[j].name];
    int m = vobname(w, &o->f[j]);
    if (m < 0 || (start == 0) != (V->st.s[m] == 0)) return 0;
    if (!vlateorder(o, j, vobkey(w, o->f[j].key, o->f[j].i), &last)) return 0;
    if (o->f[j].key == VMT && V->st.s[m] != start && !luaJ_mutated("t2.obj.metaloop")) return 0;
  }
  return 1;
}

/* The end of a turn: what was an object at the start of the loop must be one with
   the same keys, that nobody else has, and its fields become those of the next
   turn.  -1: a slot had something else, try with the first turn apart; or 'V->bad'
   has to be a table before the loop */
int vobclose (VC *V, VLoop *L) {
  VSeen *seen = &V->frames[L->frame].seen[L->head - V->frames[L->frame].scan->head];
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
    const VOb *o;
    if (h == VDEAD) continue;
    if (!VISOBJ(h)) {
      if (!VISOBJ(v)) { then.s[q[i].s] = v; continue; }
      if (seen->peel == PEEL_NONE) { seen->peel = PEEL_NOW; return -1; }
      vreal(V, v);
      goto again;
    }
    o = OB(h);
    if (!vobnext(V, L, &held, h, v)) {
      V->bad = o->loop == (int)(L - V->loops) ? o->from : h;
      return -1;
    }
    for (j = 0; j < o->n; j++) {
      int m = vobname(OB(v), &o->f[j]), here = o->f[j].name;
      if (L->start[here] == 0) then.s[here] = 0;  /* (this turn had it) */
      else if (o->f[j].key != VMT) {
        if (n == VNAMES) return fail(V->R, "v:names");
        q[n].s = here; q[n].h = L->start[here];
        q[n++].v = VISOBJ(V->st.s[m]) || V->st.s[m] == VDEAD ? V->st.s[m] : vread(V, &V->st, m);
      }
    }
    then.s[q[i].s] = h;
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
  for (j = 0; j < o->n; j++) vsnapob(V, q, q->s[o->f[j].name], done);
  if (V->nsnapslots >= VMAXSE - 2 * VMAXKEYS - 2) { vfull(V, "v:exits"); return; }
  V->snapslots[V->nsnapslots].s = VS_OBJ; V->snapslots[V->nsnapslots++].v = r;
  for (j = 0; j < o->n; j++)
    if (q->s[o->f[j].name] != 0) {
      VR v = vread(V, q, o->f[j].name);
      int two = VI(v)->ty == TY_MIX;
      V->snapslots[V->nsnapslots].s = (VR)j; V->snapslots[V->nsnapslots++].v = two ? VI(v)->a : v;
      if (two) {
        V->snapslots[V->nsnapslots].s = VTAGOF; V->snapslots[V->nsnapslots++].v = VI(v)->b;
      }
    }
}

/* those of the slots in the exit from 'at' on */
void vsnapobs (VC *V, VState *q, int at) {
  unsigned char done[VMAXOB] = {0};
  int j, from = V->nsnapslots;
  for (j = at; j < from; j++) vsnapob(V, q, V->snapslots[j].v, done);
  if (V->nsnapslots - from > V->maxob) V->maxob = V->nsnapslots - from;
}

/* the code that makes object 'r' in slot 's', its 'n' fields 'f' being in the
   slots after it, and what the exit needs up to 'top' (a collection keeps that) */
int vobmake (VC *V, VR r, int s, const VSlot *f, int n, int top) {
  TR *R = V->R;
  const VOb *o = OB(r);
  VTpl y, *d;
  Item *t;
  const JitTpl *c;
  unsigned char on[VMAXKEYS];
  int j, m, item, at = s + 1;
  for (j = m = 0; m < n; m++) {
    int k = f[m].s, l = j;
    if ((k & VTAGOF) || o->f[k].key == VMT || VI(f[m].v)->ty == TY_NIL) continue;
    for (; l > 0 && on[l - 1] > k; l--) on[l] = on[l - 1];  /* (in their order) */
    on[l] = (unsigned char)k; j++;
  }
  if ((c = vlatetpl(V, o, on, j)) == NULL && (!o->bare || luaJ_mutated("t2.obj.bare")))
    c = o->tpl;  /* ('luaJ_h_real' adds them) */
  memset(&y, 0, sizeof(y));
  y.na = o->tpl->t.asize;  /* (without a template it grows step by step) */
  y.nh = isdummy(&o->tpl->t) ? 0 : sizenode(&o->tpl->t);
  y.tpl = c; y.whole = 1; y.id = -1 - s;
  for (j = m = 0; m < n; m++) {
    int k = f[m].s;
    uint32_t nc;
    if (k & VTAGOF) continue;
    if (o->f[k].key == VMT) { y.mt = at++; continue; }
    nc = c ? vobplace(o, c, k, &item) : 0;
    y.f[j].key = (TString *)(uintptr_t)o->f[k].key;
    y.f[j].i = o->f[k].i; y.f[j].slot = at++;
    y.f[j].at = (nc == 0 || item) ? VNOTPL : BARE(nc) >> 8;
    y.whole &= (y.f[j++].at != VNOTPL);
  }
  y.top = top; y.n = j;
  for (d = R->ver->tpls; d != NULL; d = d->next) {
    y.next = d->next;
    if (memcmp(d, &y, sizeof(y)) == 0) break;
  }
  if (d == NULL) {
    if ((d = (VTpl *)malloc(sizeof(y))) == NULL) return fail(R, "out of memory");
    y.next = R->ver->tpls; *d = y; R->ver->tpls = d;
  }
  if ((j = slotitem(R, JIT_ST_tr_real, s)) < 0) return 0;
  t = &R->items[j]; t->pc0 = ADDR(d);
  return 1;
}

/* the code of VO_NEW */
int vnewcode (VC *V, VR r, int d) {
  TR *R = V->R;
  Item *t;
  if (!(t = item(R, stencilnamed("tm_newt_5_%d", vfloats(V, r))))) return 0;
  t->pc1 = ADDR(EXTPL(V->example[r]));
  t->x0 = vexitref(V, VI(r)->exit, EX_T1);  /* a collection is due */
  return movereg(R, TY_TAB, d, ISCR);
}

#endif
