/*
** $Id: ljit_v_table.c $
** The region compiler (ljit_v.h): arrays, fields and upvalues
** See Copyright Notice in lua.h
**
** Each access has three steps:
**   1. where: the PLACE of an item ('vitemat'), a field ('vfieldplace': as in the table
**      that was seen, with a check that this one is laid out like it) or an upvalue;
**   2. what: a check that the value there has the type that was seen ('vitemchk' for all
**      items of a loop at once or for one, 'vcheckat' for the others);
**   3. 'vreadat' or 'vwriteat', which need that check: it is the place's 'guard'.
** What had other layouts is searched by its name ('vfound'), and what had several types
** goes by way of a slot, with its tag ('vany', 'vsetany').
**   Memory is of several kinds (VK_*), and the state has a version of each: a load of
** the same place in the same version is the same value.  A store makes a new version
** of the kinds that it may change ('vwrite', 'vtagged').
*/

#define ljit_v_table_c

#include "lprefix.h"

#include "lua.h"

#include "ljit.h"

#if defined(LUA_USE_JIT)

#include "ljit_v.h"


#define VAT_(f,pc)	((pc) - V->frames[f].scan->head)
#define UPAT(op,ty,a,k)	vemit(V, op, ty, a, 0, 0, k, VK_UPAT, 0)
#define VTMP	VSPARE	/* the first of these */

VR vload (VC *V, int ty, VR a, VR b, int k, int mem, VR guard) {
  VR neg = b && ty != TY_BOOL ? PURE(VO_NEG, TY_INT, b, 0, 0) : 0;
  return vemit(V, VO_LOAD, ty, a, b, neg, k, mem, guard);
}

/* a table that was made here, and since then nothing changed any type or layout */
#define ISFRESH(t)	(VI(t)->op == VO_NEW && VI(t)->mem == V->st.v[VK_TAGS])

/* the loops around here change this, too: those that did not know it begin again.
   'which': 0: these kinds of memory; 1: these slots of the region's function */
void vchanges (VC *V, int which, uint64_t m) {
  int l;
  for (l = V->loop; l; l = V->loops[l].outer) {
    const VLoop *L = &V->loops[l];
    if (L->mem || (m & ~(which ? L->up : L->kill)) == 0) continue;
    (which ? V->frames[L->frame].scan->up :
             V->frames[L->frame].scan->kill)[VAT_(L->frame, L->head)] |= m;
    V->redo = l; V->R->why = "v:again";
  }
}

/* one that changes something: here, and no exit from before it is good after it */
VR veffect (VC *V, int op, int ty, VR a, VR b, VR c, int k) {
  VBlock *B = &V->blocks[V->st.block];
  VR before = B->last, r = append(V, op, ty, a, b, c, k, V->st.block);
  if (B->store == 0) { B->store = r; B->before = before; B->osnap = V->st.snap; }
  V->st.snap = 0;
  return r;
}

void vwrite (VC *V, int op, int ty, VR a, VR b, VR c, VR d, int k, int mem) {
  VR r;
  vchanges(V, 0, VBIT(mem));
  r = veffect(V, op, ty, a, b, c, k);
  VI(r)->d = d; VI(r)->mem = V->st.v[mem];
  V->st.v[mem] = r;
}

/* what was read of memory of kind 'mem' does not hold any more */
void vclobber (VC *V, int mem) {
  vchanges(V, 0, VBIT(mem));
  V->st.v[mem] = append(V, VO_NOP, 0, 0, 0, 0, 0, V->st.block);
}

/* A tag of type 'ty' (0: any; TY_MIX: a number) in a table became 'to' */
static void vtagged (VC *V, int ty, int to, VR r) {
  int num = ISNUMTY(ty) || ty == TY_MIX, tonum = ISNUMTY(to) || to == TY_MIX, k;
  uint64_t m = VBIT(VK_TAGS);
  if (ty == 0) m |= VBIT(VK_TAGINT) | VBIT(VK_TAGFLT) | VBIT(VK_NUM) | VBIT(VK_OTHER);
  else if (ty != TY_NIL && !num) m |= VBIT(VK_OTHER);
  if (num) {
    if (ty != TY_FLT && to != TY_INT) m |= VBIT(VK_TAG(TY_INT));
    if (ty != TY_INT && to != TY_FLT) m |= VBIT(VK_TAG(TY_FLT));
    if (!tonum) m |= VBIT(VK_NUM) | VBIT(VK_OTHER);
  }
  vchanges(V, 0, m);
  for (k = 0; m >> k; k++) if (m >> k & 1) V->st.v[k] = r;
}

/* the kind of memory of a 'ty' at 'P' */
static int vplacemem (const VPlace *P, int ty) {
  return P->kind == VP_ITEM ? ty == TY_MIX ? VK_NUM : VK_ITEM(ty) :
         P->kind == VP_UPV ? ty == TY_MIX ? VK_UPNUM : VK_UPV(ty) : P->kind;
}

/* where VO_ITEMN and VO_PUTNUM have the number at 'P' */
#define VNUMAT(P)	((P)->kind == VP_ITEM ? -(P)->off / 8 : VFIELD + (P)->off)

VPlace vitemat (VR arr, VR b, lua_Integer k, const TValue *seen) {
  VPlace P = {arr, b, (int)-k * 8, (int)(k - 1) + (int)sizeof(unsigned), VP_ITEM, seen, 0};
  return P;
}

/* the value at a + off; 'kind': that of its memory, or VP_UPV */
VPlace vfieldat (VR a, int off, int kind, const TValue *seen) {
  VPlace P = {a, 0, off, off + (int)offsetof(TValue, tt_), kind, seen, 0};
  return P;
}

static VR vputop (VC *V, int op, int ty, const VPlace *P, VR c, VR d, int k, int mem) {
  VR r;
  if (mem >= 0) { vwrite(V, op, ty, P->base, P->index, c, d, k, mem); return V->st.v[mem]; }
  r = append(V, op, ty, P->base, P->index, c, k, V->st.block);
  VI(r)->d = d;
  return r;
}

/* The stores that put 'v' at 'P', where a 'ty' is; 0: any, or nothing yet.  'mem' -1: no
   exit has to know of them */
VR vputat (VC *V, const VPlace *P, VR v, int ty, int mem) {
  int to = VI(v)->ty;
  if (to == TY_MIX) return vputop(V, VO_PUTNUM, to, P, VI(v)->b, VI(v)->a, VNUMAT(P), mem);
  if (to == TY_WAYS) return vputop(V, VO_PUTNUM, to, P, v, 0, VNUMAT(P), mem);
  if (to == TY_NIL || to == TY_BOOL) return vputop(V, VO_STAG, to, P, v, 0, P->tagoff, mem);
  vputop(V, VO_STORE, to, P, v, P->index ? PURE(VO_NEG, TY_INT, P->index, 0, 0) : 0, P->off, mem);
  if (to == ty && to != TY_STR) return 0;  /* (strings have two tags) */
  return vputop(V, VO_STAG, to, P, v, 0, P->tagoff, -1);
}

/* 'v' becomes the value at 'P', where one of type 'ty' is ('vtagged') */
static void vwriteat (VC *V, const VPlace *P, VR v, int ty) {
  int to = VI(v)->ty;
  VR r = vputat(V, P, v, ty, vplacemem(P, to));
  if (to != ty || to == TY_MIX) {
    if (P->kind != VP_UPV) vtagged(V, ty, to, r);
    else if (!luaJ_mutated("t2.val.uptag")) {
      vchanges(V, 0, VBIT(VK_UPTAG)); V->st.v[VK_UPTAG] = r;
    }
  }
  if (P->kind != VP_ITEM && P->kind != VP_UPV) return;
  if (to == TY_MIX) {  /* a number may also be read as one of its type, and the reverse */
    vclobber(V, vplacemem(P, TY_INT)); vclobber(V, vplacemem(P, TY_FLT));
  }
  else if (ISNUMTY(to) || P->kind == VP_UPV) vclobber(V, vplacemem(P, TY_MIX));
}

/* the type of the value at 'P', '*ty' being that of the one seen there: what was stored
   last, or else checked (0: any, that is not).  That is its guard then */
static void vcheckat (VC *V, VPlace *P, int *ty) {
  int up = P->kind == VP_UPV;
  VR r = V->st.v[up ? VK_UPTAG : VK_TAGS];
  const VIns *i = VI(r);
  if (i->op == VO_STAG && i->a == P->base && i->b == P->index && i->k == P->tagoff) {
    *ty = i->ty; P->guard = r;
  }
  else if (*ty)
    P->guard = vemit(V, VO_TAG, *ty, P->base, P->index, 0, P->tagoff,
                     up ? VK_UPTAG : VK_TAG(*ty), P->guard);
}

/* 'a' gets the object 'b': what the collector has to know; and more (VB_*) */
void vbarrier (VC *V, VR a, VR b, int k) {
  int ty = VI(k == VB_WATCH ? a : b)->ty;
  if (ISPTR(ty) && ty != TY_CFN && ty != TY_LUD)
    append(V, VO_BARR, 0, a, b, 0, k, V->st.block);
}

/* 't' has the keys of the table that was seen, at the same nodes, and no others.
   '*guard': what 't' needs, and then this check */
int vlayout (VC *V, VR t, VR *guard) {
  Table *h = (Table *)V->example[t];
  int id = 0;
  if (ISFRESH(t)) return 1;
  if (h == NULL || (!isdummy(h) && (id = luaJ_givelid(V->R->L, h)) == 0))
    return fail(V->R, "v:layout");
  if (id) *guard = WORLDG(VO_LID, 0, t, 0, id, *guard);
  else *guard = PURE(VO_IS, 0, WORLDG(VO_PTR, TY_INT, t, 0, (int)offsetof(Table, node), *guard),
                     vconstint(V, (lua_Integer)(uintptr_t)h->node), 0);
  return 1;
}

/* the metatable of 't', or 0 if there is none; '*guard': the check for that */
VR vmeta (VC *V, VR t, VR *guard) {
  Table *h = (Table *)V->example[t];
  VR m;
  *guard = 0;
  if (ISFRESH(t) && VI(t)->d == V->st.v[VK_WORLD]) return VI(t)->c;  /* (as it was
                                              set on this way, and in this turn) */
  m = WORLD(VO_PTR, TY_TAB, t, 0, (int)offsetof(Table, metatable));
  if (h == NULL || h->metatable == NULL) *guard = PURE(VO_IS, 0, m, vconstint(V, 0), 0);
  else { *guard = PURE(VO_NZ, 0, m, 0, 0); V->example[m] = h->metatable; }
  return h && h->metatable ? m : 0;
}

/* the field 'key' of the table that was seen.  One that is absent is so in all tables of
   that layout; but not when the collector made a key dead (it had no value) */
const TValue *vseenkey (VC *V, Table *h, const TString *key) {
  const TValue *o = luaH_Hgetshortstr(h, (TString *)(uintptr_t)key);
  unsigned i;
  if (isabstkey(o) && !luaJ_mutated("t2.val.deadkey"))
    for (i = 0; i < sizenode(h); i++)
      if (keyisdead(gnode(h, i))) V->R->why = "v:dead key";
  return o;
}

/* the metatable 'm' (0: none) has no metamethod 'e'.  One with too many keys for a layout
   says so by its 'flags', where any new key clears that */
void vhasnt (VC *V, VR m, TMS e, VR guard) {
  Table *h = (Table *)V->example[m];
  if (m && h && e <= TM_EQ && !isdummy(h) && luaJ_givelid(V->R->L, h) == 0) {
    if (gfasttm(G(V->R->L), h, e) != NULL) V->R->why = "v:metamethod";  /* (it sets them) */
    else {
      VR f = vemit(V, VO_BYTE, TY_INT, m, vconstint(V, (int)offsetof(Table, flags)), 0, 0,
                   VK_TAGS, guard);
      if (!luaJ_mutated("t2.val.flags"))
        PURE(VO_NZ, 0, vintarith(V, VO_BAND, f, vconstint(V, 1 << e)), 0, 0);
    }
  }
  else if (m && vlayout(V, m, &guard) && !isabstkey(vseenkey(V, (Table *)V->example[m], VEVENT(V, e))))
    V->R->why = "v:metamethod";
}

void vnometa (VC *V, VR t, TMS e) {  /* and 't' */
  VR guard, m = vmeta(V, t, &guard);
  vhasnt(V, m, e, guard);
}

/* the object 'o', if it is one, is an example of the value 'r' */
void vexof (VC *V, VR r, const TValue *o) {
  if (iscollectable(o) || ttislcf(o)) V->example[r] = val_(o).p;
}

/* the number of either type at 'P', which may just have been written */
static VR vnumberat (VC *V, const VPlace *P) {
  int mem = vplacemem(P, TY_MIX), k = VNUMAT(P);
  VR m = P->kind == VP_ITEM ? 0 : V->st.v[mem], r, tag;
  for (; VI(m)->op == VO_STORE || VI(m)->op == VO_PUTNUM; m = VI(m)->mem) {
    const VIns *i = VI(m);
    int put = (i->op == VO_PUTNUM);
    if (i->b != 0) break;
    if (i->k - (put ? VFIELD : 0) != P->off) continue;
    if ((i->a != P->base && !luaJ_mutated("t2.val.numalias")) || (!put && !ISNUM(i->c))) break;
    return put ? PURE(VO_NUM, TY_MIX, i->d, i->c, 0) : i->c;
  }
  r = vemit(V, VO_ITEMN, TY_FLT, P->base, P->index, 0, k, mem, P->guard);
  tag = vemit(V, VO_ITEMT, TY_INT, P->base, P->index, 0,
              P->kind == VP_ITEM ? P->tagoff : k, mem, P->guard);
  if (VI(tag)->d && VI(tag)->d != r) VI(r)->exact = 1;
  else VI(tag)->d = r;  /* (who needs the tag needs the integer) */
  return PURE(VO_NUM, TY_MIX, r, tag, 0);
}

/* the value of type 'ty' at 'P', whose tag was checked: 'P->guard' */
VR vreadat (VC *V, const VPlace *P, int ty) {
  const TValue *o = P->seen;
  VR r;
  if (ty == TY_NIL) return vconstbits(V, TY_NIL, 0);
  if (ty == TY_MIX) return vnumberat(V, P);
  r = vload(V, ty, P->base, P->index, ty == TY_BOOL ? P->tagoff : P->off, vplacemem(P, ty),
            P->guard);
  if (o && V->example[r] == NULL && vtypeof(o) == ty) vexof(V, r, o);
  return r;
}

/* a counted loop around where 'x' is the index, or that plus ('*sub' -1: minus)
   something that it does not change ('*inv'), or 0 */
int vinduct (VC *V, VR x, VR *inv, int *sub) {
  const VIns *i = VI(x);
  int l;
  *inv = 0; *sub = 1;
  for (l = V->loop; l; l = V->loops[l].outer) {
    const VLoop *L = &V->loops[l];
    if (L->a < 0 || L->left) continue;
    if (L->index == 0) continue;
    if (L->index == x) return l;
    if ((i->op != VO_ADD && i->op != VO_SUB) || ISK(i->b)) continue;
    if (i->a == L->index && i->op == VO_ADD && vdom(V, VI(i->b)->block, L->pre)) {
      *inv = i->b; return l;
    }
    if (i->b == L->index && vdom(V, VI(i->a)->block, L->pre)) {
      if (i->op == VO_SUB) *sub = -1;
      *inv = i->a; return l;
    }
  }
  return 0;
}

/* does a loop from the current one to 'l' change memory of kind 'mem'? */
static int vkills (const VC *V, int l, int mem) {
  int j;
  for (j = V->loop; j; j = V->loops[j].outer) {
    if (V->loops[j].kill >> mem & 1) return 1;
    if (j == l) break;
  }
  return 0;
}

/* what is index + k in the first turn of 'L', see 'vinduct', is the result plus 'kf' */
VR vfirst (VC *V, const VLoop *L, VR inv, int sub, lua_Integer k, int *kf) {
  VR from = inv == 0 ? L->init : vintarith(V, sub > 0 ? VO_ADD : VO_SUB, inv, L->init);
  from = vbase(V, vaddk(V, from, k), &k);
  if (k > 128 || k < -127) { from = vaddk(V, from, k); k = 0; }
  *kf = (int)k;
  return from;
}

/* the item 'P' of table 't' exists and has type '*pty': its guard */
void vitemchk (VC *V, VR t, VPlace *P, int *pty) {
  VR inv, b = P->index;
  lua_Integer k = -P->off / 8;
  const TRFact *far = VFACT;
  int ty = *pty, sub, l = b ? vinduct(V, b, &inv, &sub) : 0;
  VR in;
  if (far && far->failed & FAILED_EARLY) l = 0;
  if (l && vdom(V, VI(t)->block, V->loops[l].pre) &&
      (!vkills(V, l, VK_TAG(ty)) || luaJ_mutated("t2.val.all"))) {  /* all of the loop at once */
    VLoop *L = &V->loops[l];
    int cur = V->loop;
    VState st = V->st;
    VR from;
    int kf;
    if (L->run == ty && L->tab == t && inv == 0 && k == 0) {
      P->guard = vhere(V, L->first); return;
    }
    V->loop = L->outer; V->st.block = L->pre; V->st.snap = V->blocks[L->pre].snap;
    from = vfirst(V, L, inv, sub, k, &kf);
    P->guard = vemit(V, VO_ALL, ty, t, from, L->count, VALLK(kf, sub * L->step), VK_TAG(ty), 0);
    V->loop = cur; V->st = st;
    return;
  }
  P->guard = in = WORLD(VO_BOUND, 0, t, b, (int)k - 1);
  vcheckat(V, P, pty);
  if (!vdom(V, VI(in)->block, VI(P->guard)->block)) P->guard = in;  /* (the later one) */
}

static VR vanyfield (VC *V, VR t, VR i, TRFact *f);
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
int vseveral (VC *V) {
  const TRFact *f = vfactat(V, siteof(VF->code + V->pc, AT_OPERAND));
  return f && (f->failed & FAILED_AGAIN);
}

/* 'r' as a value of any type, in a spare slot */
VR vways (VC *V, VR r) {
  int ty;
  VR w;
  if (VI(r)->ty == TY_WAYS) return r;
  VDECIDED(r);
  if (VISOBJ(r)) r = vreal(V, r);
  ty = VI(r)->ty;
  w = append(V, VO_ANY, TY_WAYS, 0, 0, 0, vtospare(V, r, V->st.block), V->st.block);
  V->itemty[w] = (unsigned char)(ty < TY_OPT ? ty : TY_NIL);
  return w;
}

/* the object seen as 'r', or NULL.  (A C function has none, only its address) */
static GCObject *vseenobj (VC *V, VR r) {
  int ty = VI(r)->ty == TY_WAYS ? V->itemty[r] : VI(r)->ty;
  return ISPTR(ty) && ty != TY_LUD && ty != TY_CFN ? (GCObject *)V->example[r] : NULL;
}

/* t[i], where i is a string or an object; 'v': the value to be stored, or 0 */
static VR vkeyed (VC *V, VR t, VR i, VR v) {
  TRFact *f = VFACT;
  Table *h = (Table *)V->example[t];
  int ty = VI(i)->ty, k;
  GCObject *obj;
  VR r;
  VPlace P;
  TValue key, o;
  if (!ISPTR(ty) || ty == TY_LUD || ty == TY_CFN) i = vways(V, i);
  obj = VI(i)->ty != TY_WAYS ? vseenobj(V, i) : NULL;
  setnilvalue(&o);  /* (absent, or not known) */
  if (h && obj) {
    setgcovalue(V->R->L, &key, obj);
    if (ttisshrstring(&key) && ISK(i)) return vnamed(V, t, tsvalue(&key), v, 0);
    vrawget(h, &key, &o);
  }
  ty = vtypeof(&o);
  if (f || h == NULL || obj == NULL || ttislngstring(&key) || ty == 0 ||
      (v ? VI(v)->ty != ty || ty > TY_FLT : ty == TY_NIL)) {
    if (v == 0) return vanyfield(V, t, i, f);
    vsetany(V, t, 0, i, 0, v);
    return 0;
  }
  P = vfieldat(WORLD(VO_FIND, TY_TAB, t, i, 0), 0, VK_FIELD0, &o);
  vcheckat(V, &P, &ty);
  if (V->R->why) return 1;
  if (v == 0) {  /* (any field may be this one: it stays here) */
    if (ty == TY_NIL) return vconstbits(V, TY_NIL, 0);
    r = append(V, VO_LOAD, ty, P.base, 0, 0, ty == TY_BOOL ? P.tagoff : 0, V->st.block);
    vexof(V, r, &o);
    return r;
  }
  vchanges(V, 0, VFROM(VK_FIELD0));
  vwriteat(V, &P, v, ty);
  r = append(V, VO_NOP, 0, 0, 0, 0, 0, V->st.block);
  for (k = VK_FIELD0; k < 64; k++) V->st.v[k] = r;
  return 0;
}

/* the item of a table that was seen */
int vseen (VC *V, VR t, lua_Integer k, TValue *o) {
  Table *h = (Table *)V->example[t];
  if (h == NULL || h->asize == 0) return 0;
  if (l_castS2U(k) - 1u >= h->asize || tagisempty(*getArrTag(h, k - 1))) k = 1;
  if (tagisempty(*getArrTag(h, k - 1))) return 0;
  farr2val(h, k - 1, *getArrTag(h, k - 1), o);
  return vtypeof(o);
}

int vistab (VC *V, VR r) {
  if (VI(r)->ty != TY_TAB) vwant(V, r, TY_TAB);
  return VI(r)->ty == TY_TAB || fail(V->R, "v:no table");
}

/* what is in slot 'at' (as k >> 2 of a VO_TMP), a 'ty', left there by 'g' */
VR vtmp (VC *V, VR g, int at, int ty, VR sn) {
  VR r = append(V, VO_TMP, ty == TY_MIX ? TY_FLT : ty, g, 0, 0,
                at << 2 | (ty == TY_MIX), V->st.block);
  VI(r)->exit = sn;
  if (ty == TY_NIL) return vconstbits(V, TY_NIL, 0);
  if (ty != TY_MIX) return r;
  g = append(V, VO_TMPI, TY_INT, g, 0, 0, at << 2, V->st.block);
  return append(V, VO_NUM, TY_MIX, r, g, 0, 0, V->st.block);
}

/* the item b + k of 't' of type 'ty', or that with the key 'name', wherever it is: by
   way of a slot */
VR vany (VC *V, VR t, VR b, VR name, int k, int ty) {
  VR sn = vsnapnow(V), g = append(V, VO_GET, 0, t, b, name, k, V->st.block), r;
  VI(g)->exit = sn;
  vnewspare(V, 0);
  if (ty == TY_WAYS) {  /* (the next one comes to the same slot) */
    int to = vnewspare(V, 1);
    if (to == 0) return 1;
    VI(append(V, VO_COPY, 0, 0, 0, 0, VSPARE | to, V->st.block))->d = VSPARE;
    return append(V, VO_ANY, TY_WAYS, 0, 0, 0, to, V->st.block);
  }
  if (ty >= TY_OPT) {  /* that, or a nil */
    r = append(V, VO_TMP, ty -= TY_OPT, g, 0, 0, 2, V->st.block);
    g = append(V, VO_TMPIS, TY_INT, g, 0, 0, ty, V->st.block);
    VI(r)->exit = VI(g)->exit = sn;
    return append(V, VO_OPT, TY_OPT, r, g, 0, 0, V->st.block);
  }
  return vtmp(V, g, 0, ty, sn);
}

/* that item becomes 'v', by way of a slot, too */
static void vsetany (VC *V, VR t, VR b, VR name, int k, VR v) {
  int mix = VI(v)->ty == TY_MIX, j;
  VR sn = vsnapnow(V);
  vnewspare(V, 0);
  append(V, VO_PUT, 0, mix ? VI(v)->a : v, 0, 0, VTMP, V->st.block);
  if (mix) append(V, VO_PUT, 0, VI(v)->b, 0, 0, VTAGOF | VTMP, V->st.block);
  vwrite(V, VO_SET, 0, t, b, name, 0, k, VK_ARR);
  VI(V->st.v[VK_ARR])->exit = sn;
  vtagged(V, 0, VI(v)->ty == TY_WAYS ? 0 : VI(v)->ty, V->st.v[VK_ARR]);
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
  int vt = VI(v)->ty;
  const TRFact *f = VFACT;
  VPlace P;
  VR sn;
  if (f && (f->failed & (FAILED_PLACE | FAILED_AGAIN))) {
    vsetany(V, t, b, 0, (int)k, v);
    return;
  }
  if (ty == TY_NIL) {
    vnometa(V, t, TM_NEWINDEX);
    if (vt == TY_NIL) { WORLD(VO_BOUND, 0, t, b, (int)k - 1); ty = 0; }
    else {
      V->itemty[t] = (unsigned char)vt;
      sn = vsnapnow(V);
      vwrite(V, VO_GROW, ISNUM(v) ? TY_MIX : vt, t, b, 0, 0, (int)k - 1, VK_ARR);
      VI(V->st.v[VK_ARR])->exit = sn;
      if (ISNUM(v)) ty = TY_MIX;
      else if (vt != TY_TAB && vt != TY_STR && vt != TY_BOOL) ty = 0;  /* (variants) */
    }
    P = vitemat(ARRAYOF(t), b, k, NULL);
  }
  else {
    P = vitemat(ARRAYOF(t), b, k, NULL);
    vitemchk(V, t, &P, &ty);
    if (ty == TY_NIL && !luaJ_mutated("t2.val.nilset")) vnometa(V, t, TM_NEWINDEX);
  }                                                   /* (a nil was just stored) */
  if (V->R->why) return;
  vbarrier(V, t, v, VB_TABLE);
  vwriteat(V, &P, v, ty);
}

/* does table 't' have no item at the index 'b' + 'k' of the next turn of the region's
   loop?  Then its turns append items */
static int vappends (const VC *V, VR t, VR b, lua_Integer k) {
  const VLoop *L = &V->loops[V->loop];
  const Table *h = (const Table *)V->example[t];
  const TValue *o = s2v(V->R->base + (L->a < 0 ? 0 : L->a));
  if (V->frame || !V->loop || L->outer || L->a < 0 || L->index != b || h == NULL ||
      !ttisinteger(o) || ivalue(o) <= 0 || !ttisinteger(o + 1) || !ttisinteger(o + 2)) return 0;
  k = intop(+, k - 1, intop(+, ivalue(o + 1), ivalue(o + 2)));
  return l_castS2U(k) >= h->asize || tagisempty(*getArrTag(h, k));
}

/* '*o' is a value of type 'ty' (0: any but nil) that the table which was seen as 't' has
   anywhere, or nil.  Its type, or 0 */
static int vsuchitem (VC *V, VR t, int ty, TValue *o) {
  const Table *h = (const Table *)V->example[t];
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

/* the type to read a value as that had the types 'seen': the one, TY_MIX, TY_OPT + the
   one, or TY_WAYS; 0: none was seen */
static int vonetype (int seen) {
  int some = seen & ~(1 << TY_NIL | 1 << TY_POS), ty;
  if (some == 0) return seen ? TY_NIL : 0;
  if (seen == (1 << TY_INT | 1 << TY_FLT)) return TY_MIX;
  for (ty = 1; some != 1 << ty; ty++) if (ty == TY_NIL) return TY_WAYS;
  return some == seen ? ty : ty <= TY_TAB ? TY_OPT + ty : TY_WAYS;
}

/* the type that the item b + k of 't' has, or 'store': had, as far as is known (0: not);
   '*o': it, or one like it */
static int vitemtype (VC *V, VR t, VR b, lua_Integer k, int store, TValue *o) {
  const TRFact *f = VFACT;
  VR inv;
  int ty, sub;
  setnilvalue(o);
  if (f && f->tag) { settt_(o, cast_byte(f->tag)); ty = vtypeof(o); setnilvalue(o); }
  else if ((ty = vseen(V, t, b ? 1 : k, o)) == 0) {
    ty = V->itemty[t];
    if (ty == 0 && !store) ty = vsuchitem(V, t, 0, o);
  }
  else if (store && f == NULL && vappends(V, t, b, k)) ty = 0;
  if (store && ty == 0 && V->read.t == t && V->read.b == b && V->read.k == k)
    ty = V->read.ty;
  ty = vexpect(VFACT, ty);
  if (!store && ty == 0 && f == NULL) {
    int saw = vtier1saw(VF->scan->p, V->pc);
    if (saw == 1 << TY_INT || saw == 1 << TY_FLT) ty = vonetype(saw);
    else if (b && vinduct(V, b, &inv, &sub))
      ty = TY_FLT;  /* (a table that a loop goes through will have items) */
  }
  return ty;
}

/* the item b + k of 't', which had several types, now 'ty': 'is' by 'vonetype'; '*o': one */
static VR vmanyitem (VC *V, VR t, VR b, lua_Integer k, int is, int ty, TValue *o) {
  VR r = vany(V, t, b, 0, (int)k, is);
  if (is == TY_WAYS) V->itemty[r] = (unsigned char)ty;
  else if (vtypeof(o) != (ty = is - TY_OPT)) vsuchitem(V, t, ty, o);
  if (vtypeof(o) == ty) vexof(V, is == TY_WAYS ? r : VI(r)->a, o);
  return r;
}

/* t[i], or 'v' is stored there */
VR vitem (VC *V, VR t, VR i, VR v) {
  TRFact *f = VFACT;
  TValue o;
  lua_Integer k;
  VR b, r;
  int ty, failed = f ? f->failed : 0;
  if (!ISTAB(t)) return 1;
  if (ISNUM(i)) i = vtoint(V, i);
  if (V->R->why) return 1;
  if (VI(i)->ty != TY_INT) return vkeyed(V, t, i, v);
  b = vbase(V, i, &k);
  if (k > (1 << 27) || k < -(1 << 27)) { V->R->why = "v:index"; return 1; }
  if (v && VI(v)->ty == TY_WAYS) { vsetany(V, t, b, 0, (int)k, v); return 0; }
  ty = vitemtype(V, t, b, k, v != 0, &o);
  if (v) {
    if (ty == 0 || (failed & FAILED_TYPE) || (k == 1 && b && VI(b)->op == VO_LEN))
      ty = TY_NIL;  /* (it was not there once, or never is) */
    else if (ISNUM(v) && ISNUMTY(ty) && VI(v)->ty != ty) ty = TY_MIX;
    vputitem(V, t, b, k, v, ty);
    return 0;
  }
  if (failed & (FAILED_TYPE | FAILED_AGAIN)) {  /* 'types': those that were seen */
    int is;
    if (ty) f->types |= ty == TY_MIX ? 1 << TY_INT | 1 << TY_FLT : 1 << ty;
    is = vonetype(f->types |= vt1others(V));
    if ((failed & FAILED_AGAIN) && is < TY_OPT) is = TY_WAYS;
    if (is >= TY_OPT) return vmanyitem(V, t, b, k, is, ty, &o);
    if (is) ty = is;
  }
  if (ISNUMTY(ty) && (failed & (FAILED_TYPE | FAILED_PLACE)) == FAILED_OTHER) {
    VR sn = vsnapnow(V);
    r = append(V, VO_GETA, ty, t, b, 0, (int)k, V->st.block);
    VI(r)->exit = sn;
  }
  else if (ty == 0 || ty == TY_NIL || (failed & FAILED_TYPE) ||
           (!ttisnil(&o) && ((const Table *)V->example[t])->asize == 0))  /* (in the hash part) */
    r = vany(V, t, b, 0, (int)k, ty ? ty : TY_FLT);
  else {
    VPlace P = vitemat(ARRAYOF(t), b, k, &o);
    vitemchk(V, t, &P, &ty);
    if (ty == TY_NIL && !luaJ_mutated("t2.val.nilget")) vnometa(V, t, TM_INDEX);
    if (V->R->why) return 1;
    r = vreadat(V, &P, ty);
  }
  V->read.t = t; V->read.b = b; V->read.k = k; V->read.ty = VI(r)->ty;
  if (V->example[r] == NULL && vtypeof(&o) == VI(r)->ty)
    vexof(V, r, &o);  /* (what was just stored there has its own) */
  return r;
}

/* item 'i' of 't', which is there, and nil after that */
VR vtake (VC *V, VR t, VR i) {
  lua_Integer k;
  VR r = vitem(V, t, i, 0), b = vbase(V, i, &k);
  if (V->R->why || VI(r)->ty == TY_NIL) return (VR)!fail(V->R, "v:item type");
  if (VI(r)->ty > TY_NIL) vsetany(V, t, b, 0, (int)k, vconstbits(V, TY_NIL, 0));
  else vputitem(V, t, b, k, vconstbits(V, TY_NIL, 0), VI(r)->ty);
  return r;
}

/* field 'key' of what does not have it, by its metatable 'm' (0: none), which
   'guard' says is there */
VR vinheritm (VC *V, VR m, const TString *key, VR guard) {
  const TString *ix = VEVENT(V, TM_INDEX);
  if (m && vlayout(V, m, &guard) && !isabstkey(vseenkey(V, (Table *)V->example[m], ix))) {
    m = vnamed(V, m, ix, 0, guard);
    if (V->R->why || VI(m)->ty != TY_TAB || V->deep == 8) {
      if (V->R->why == NULL) V->R->why = "v:__index";
      return 1;
    }
    V->deep++;
    m = vnamed(V, m, key, 0, 0);
    V->deep--;
    return m;
  }
  return vconstbits(V, TY_NIL, 0);
}

/* field 'key' of 't', a 'ty' (TY_OPT + ty: or nil, that is not inherited either), which
   may be in another node each time.  A check that fails leaves the value in the slot VTMP */
static VR vfound (VC *V, VR t, VR key, int ty) {
  int opt = ty >= TY_OPT;
  VR node = WORLD(VO_FIND, TY_TAB, t, key, 0), is = 0, r;
  VPlace P = vfieldat(node, 0, VK_FIELD((const TString *)V->example[key]), NULL);
  vnewspare(V, 0);
  if (opt) is = TAGGED(VO_ATIS, TY_INT, node, t, ty -= TY_OPT);
  else {
    P.guard = vemit(V, VO_ATTAG, ty, node, 0, 0, ty, VK_TAG(ty), 0);
    if (luaJ_mutated("t2.val.findguard")) P.guard = 0;
  }
  r = vreadat(V, &P, ty);
  if (!opt && ty == TY_TAB && (r < P.guard || !vdom(V, VI(P.guard)->block, VI(r)->block))) {
    /* loaded before this check, maybe as nil: what is read from it stays behind it */
    VR q = append(V, VO_SOME, TY_TAB, r, 0, 0, 0, V->st.block);
    V->example[q] = V->example[r]; r = q;
  }
  return opt ? append(V, VO_OPT, TY_OPT, r, is, 0, 0, V->st.block) : r;
}

/* what 'key' of 'h' is, there or by its metatables ('*o'); 0: not known */
int vlookup (VC *V, const Table *h, const TValue *key, TValue *o) {
  int i;
  for (i = 0; h != NULL && i < 8; i++) {
    const TValue *ix;
    setnilvalue(o);
    vrawget(h, key, o);
    if (!ttisnil(o) || h->metatable == NULL) return 1;
    ix = luaH_Hgetshortstr(h->metatable, VEVENT(V, TM_INDEX));
    if (ttisnil(ix)) return 1;
    h = ttistable(ix) && gcvalue(ix) != NULL ? hvalue(ix) : NULL;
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

/* the types that were seen of the field 'key' of 't', a set; '*o': its value in the table
   that was seen, or one like it.  '*has': that table, or what it inherits from, was looked
   at (1), and has the field by its metatable (2) */
static int vfieldtypes (VC *V, VR t, VR key, const TRFact *f, TValue *o, int *has) {
  const Table *h = (const Table *)V->example[t];
  GCObject *ob = vseenobj(V, key);
  int seen = f ? f->types : 0, i;
  TValue k;
  setnilvalue(o);
  *has = 0;
  if (h && ob) {
    setgcovalue(V->R->L, &k, ob);
    if ((*has = vlookup(V, h, &k, o)) != 0) seen |= 1 << (ttisnil(o) ? TY_NIL : vtypeof(o));
    if (*has && !ttisnil(o) && ttisshrstring(&k) &&
        isempty(luaH_Hgetshortstr((Table *)(uintptr_t)h, tsvalue(&k)))) *has = 2;
  }
  if (h && !ISK(key) && ttisnil(o)) {  /* what others have there it may have later */
    for (i = 0; i < 64 && i < (int)sizenode(h) && isempty(gval(gnode(h, i))); i++) ;
    if (i < 64 && i < (int)sizenode(h)) {
      vrawcopy(o, gval(gnode(h, i)));
      seen |= 1 << vtypeof(o) | 1 << TY_NIL;
    }
  }
  if (f && f->tag) {
    TValue u;
    settt_(&u, cast_byte(f->tag));
    seen |= isabstkey(&u) ? 1 << TY_POS : 1 << vtypeof(&u);  /* (nil, but inherited) */
  }
  return seen;
}

/* field 'key', a string or an object, of tables of more than one layout, or what their
   metatables lead to.  'f->types': the types that were seen */
static VR vanyfield (VC *V, VR t, VR key, TRFact *f) {
  TValue o;
  int seen, ty, has;
  VR r;
  if (!ISTAB(t)) return 1;
  seen = vfieldtypes(V, t, key, f, &o, &has) | vt1others(V);
  if (ISK(key) && (ty = vnametypes(V, V->example[key], seen)) && seen == 0 && !vother(V, t))
    seen = ty;
  if ((seen & ~(1 << TY_NIL | 1 << TY_POS)) == (1 << TY_INT | 1 << TY_FLT) &&
      f && f->tag && novariant(f->tag) != LUA_TNIL)
    ty = TY_MIX;  /* (only an example had a nil: maybe one for another way) */
  else if ((ty = vonetype(seen)) == 0) ty = TY_FLT;  /* (it will tell) */
  if (f) f->types = seen;
  if (seen != 0 && ISK(key) && strisshr((const TString *)V->example[key]) &&
      !(seen >> TY_POS & 1) &&
      ty != TY_NIL && ty != TY_WAYS &&
      (V->example[t] ? has == 1 :
       ty != TY_FN && ty != TY_CFN))  /* (methods are inherited, most often) */
    r = vfound(V, t, key, ty);
  else
    r = vany(V, t, 0, key, 0, ty);
  vexof(V, ty >= TY_OPT && ty != TY_WAYS ? VI(r)->a : r, &o);
  if (ty == TY_WAYS) V->itemty[r] = (unsigned char)vtypeof(&o);
  return r;
}

/* the same for the field of this instruction, once its layout did not tell */
VR vanynamed (VC *V, VR t, const TString *key) {
  V->R->why = NULL;
  return vanyfield(V, t, vkname(V, key), VFACT);
}

/* rawget(t, key), a string, of tables of more than one layout */
VR vrawany (VC *V, VR t, VR key) {
  const Table *h = (const Table *)V->example[t];
  GCObject *ob = vseenobj(V, key);
  TRFact *f = VFACT;
  TValue o, k;
  int seen = f ? f->types : 0, ty;
  VR r;
  setnilvalue(&o);
  if (h && ob) {
    setgcovalue(V->R->L, &k, ob);
    vrawget(h, &k, &o);
    seen |= 1 << (ttisnil(&o) ? TY_NIL : vtypeof(&o));
  }
  if (f && f->tag) {
    TValue u;
    settt_(&u, cast_byte(f->tag));
    seen |= 1 << vtypeof(&u);
  }
  if ((ty = vonetype(seen)) == 0) ty = TY_NIL;  /* (it will tell) */
  if (f) f->types = seen;
  r = vany(V, t, 0, key, VRAW, ty);
  vexof(V, ty >= TY_OPT && ty != TY_WAYS ? VI(r)->a : r, &o);
  if (ty == TY_WAYS) V->itemty[r] = (unsigned char)vtypeof(&o);
  return r;
}

/* Is field 'key' of 't' read or stored at the place that was seen?  If there were other
   layouts ('f') the key may still be there ('vnamed', VO_KEY), unless that failed, too
   (or did for three keys of 't': its 'moved' counts them), or tier 1 saw it at several
   places (in an inlined function: maybe for other callers); 'any': or else ('f->failed') */
static int vfixed (VC *V, VR t, const TString *key, const TRFact *f, int any) {
  Table *h = (Table *)V->example[t];
  const TValue *o;
  if (h == NULL || ISFRESH(t)) return h != NULL;
  /* what fails here will for its other keys */
  if (f && (f->failed & (FAILED_PLACE | FAILED_EARLY)) &&
      (VI(t)->moved == 0 || ((f->failed & FAILED_PLACE) && VI(t)->moved < 3)))
    VI(t)->moved++;
  if ((f && (f->failed & any)) || VI(t)->moved > 2 ||
      (V->frame == 0 && luaJ_t1moved(VF->scan->p, V->pc))) return 0;
  if (!VI(t)->moved) return 1;
  o = vseenkey(V, h, key);
  return V->R->why == NULL && !isempty(o);
}

/* field 'key' by the layout that was seen, unless that failed twice, or that one does not
   tell (a dead key) */
VR vgetfield (VC *V, VR t, const TString *key) {
  if (V->R->why || !ISTAB(t)) return 1;
  if (vfixed(V, t, key, VFACT,
             FAILED_PLACE | FAILED_AGAIN | FAILED_OTHER)) {
    VR r = vnamed(V, t, key, 0, 0);
    if (V->R->why == NULL) return r;
  }
  return vanynamed(V, t, key);
}

/* field 'key' of 't' becomes 'v': at its place, or by its name if that failed.
   (Names of metamethods: tier 1, if so) */
void vsetfield (VC *V, VR t, const TString *key, VR v) {
  const TRFact *f = VFACT;
  if (V->R->why || !ISTAB(t)) return;
  if (VISEVENT(key) || vfixed(V, t, key, f, FAILED_PLACE)) {
    (void)vnamed(V, t, key, v, 0);
    return;
  }
  if (VISOBJ(v)) v = vreal(V, v);
  if (V->R->why == NULL) vsetany(V, t, 0, vkname(V, key), 0, v);
}

static VR vinherit (VC *V, VR t, const TString *key) {
  VR guard, m = vmeta(V, t, &guard);
  return vinheritm(V, m, key, guard);
}

/* '*P': the place of field 'key' in 't', by the table that was seen, and a check that it is
   that; the absent key as 'P->seen': 't' does not have it.  'guard': what 't' needs */
static int vfieldplace (VC *V, VR t, const TString *key, VR guard, VPlace *P) {
  const TRFact *f = VFACT;
  Table *h = (Table *)V->example[t];
  const TValue *o;
  if (h != NULL && !isabstkey(o = vseenkey(V, h, key)) && !ISFRESH(t) &&
      (const char *)o - (const char *)h->node < 1 << 24 &&  /* ('nodenc') */
      (VI(t)->moved || (f && (f->failed & FAILED_EARLY)) || luaJ_givelid(V->R->L, h) == 0))
    guard = WORLDG(VO_KEY, 0, t, vkname(V, key), (int)BARE(nodenc(h, o)), guard);
  else if (!vlayout(V, t, &guard)) return 0;
  else o = vseenkey(V, h, key);
  if (V->R->why) return 0;
  *P = vfieldat(0, 0, VK_FIELD(key), o);
  P->guard = guard;
  if (!isabstkey(o)) {
    P->base = WORLDG(VO_PTR, TY_TAB, t, 0, (int)offsetof(Table, node), guard);
    P->off = (int)((const char *)o - (const char *)h->node);
    P->tagoff = P->off + (int)offsetof(TValue, tt_);
  }
  return 1;
}

/* 'v' becomes the field at 'P' of 't', where a 'ty' is (0: any) */
static void vputfield (VC *V, VR t, const VPlace *P, VR v, int ty) {
  if (ty == TY_NIL || (ty == 0 && !luaJ_mutated("t2.val.anymeta")))
    vnometa(V, t, TM_NEWINDEX);
  if (!ISNUMTY(ty) && ty != TY_MIX && ty != TY_STR && ty != TY_BOOL)  /* a method, or none,
                                                                         was there */
    vbarrier(V, t, 0, VB_WATCH);
  vbarrier(V, t, v, VB_TABLE);
  if (ty != TY_MIX || P->off >= VFIELD / 2) v = vonlyflt(V, v);
  vwriteat(V, P, v, ty);
  if (ty == 0 || (ty == TY_NIL) != (VI(v)->ty == TY_NIL)) vclobber(V, VK_KEYS);
}

/* field 'key' of table 't': loaded, or 'v' is stored.  'guard': what 't' needs */
VR vnamed (VC *V, VR t, const TString *key, VR v, VR guard) {
  const TRFact *f = VFACT;
  int ty, meta = VISEVENT(key);
  VPlace P;
  if (!ISTAB(t)) return 1;
  if (v && meta) V->R->why = "v:metamethod";
  if (V->R->why) return 1;
  if (v && VI(v)->ty == TY_WAYS) {
    vsetany(V, t, 0, vkname(V, key), 0, v);
    return 0;
  }
  if (!vfieldplace(V, t, key, guard, &P)) return 1;
  ty = ttisnil(P.seen) ? TY_NIL : vtypeof(P.seen);
  if (ty == 0 || (ty == TY_NIL && meta) || (v && isabstkey(P.seen))) {
    V->R->why = "v:field"; return 1;
  }
  if (isabstkey(P.seen)) return vinherit(V, t, key);
  vnametypes(V, key, 1 << ty);
  if (!ISFRESH(t)) {
    if (v && f && (f->failed & (FAILED_OTHER | FAILED_AGAIN)))
      ty = 0;  /* (it was another each time) */
    else if (P.off < VFIELD / 2)
      ty = (v && VI(v)->ty == TY_MIX && ISNUMTY(ty)) ? TY_MIX :
           vexpect(VFACT, ty);
    vcheckat(V, &P, &ty);
    if (v && (ty == 0 || ty == TY_NIL))  /* the key may be dead */
      P.guard = vemit(V, VO_TAG, TY_STR, P.base, 0, 0, P.off + (int)offsetof(Node, u.key_tt),
                      VK_TAGS, P.guard);
  }
  if (v) { vputfield(V, t, &P, v, ty); return 0; }
  if (ty != TY_NIL) return vreadat(V, &P, ty);
  if (!meta) return vinherit(V, t, key);
  V->R->why = "v:field"; return 1;  /* (metamethods are not inherited) */
}

/* field 'key' of table 't', which the table that was seen has, without metamethods */
VR vrawnamed (VC *V, VR t, const TString *key) {
  VPlace P;
  int ty;
  if (!vfieldplace(V, t, key, 0, &P)) return 1;
  ty = vtypeof(P.seen);
  if (!ISFRESH(t)) {
    if (P.off < VFIELD / 2) ty = vexpect(VFACT, ty);
    vcheckat(V, &P, &ty);
  }
  return vreadat(V, &P, ty);
}

/* the slot of the region's function that upvalue 'n' is, now at 'o', or -1.  When a check
   of that failed: as where the closure is made (each turn of a loop may make one, and
   that of the turn before has its own variables) */
static int vupslot (const VC *V, int n, const TValue *o) {
  const Proto *p = V->frames[0].scan->p, *q = VF->scan->p;
  const TRFact *f = VFACT;
  const TValue *base = s2v(V->R->base);
  int i = 0;
  if (f && (f->failed & FAILED_OTHER) && q->upvalues[n].instack)
    for (; i < p->sizep; i++) if (p->p[i] == q) return q->upvalues[n].idx;
  return (o >= base && o < s2v(V->R->base + p->maxstacksize)) ?
         (int)((const StackValue *)o - V->R->base) : -1;
}

/* upvalue 'n': its value, or 'v' is stored.  (Two may be the same variable.)  That
   may be a slot of the region's function (of an inlined function, or by
   'debug.upvaluejoin'), which then is read and written itself */
VR vupval (VC *V, int n, VR v) {
  const TValue *o = VF->cl->upvals[n]->v.p;
  int ty = vtypeof(o);
  VR a, r = 0;
  VPlace P;
  if (V->frame == 0 || VF->self) a = UPAT(VO_UPV, TY_TAB, 0, n);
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
  ty = (v && VI(v)->ty == TY_MIX && ISNUMTY(ty)) ? TY_MIX :
       vexpect(VFACT, ty);
  if (v && ty != TY_MIX) v = vonlyflt(V, v);
  if (ty == 0 || (v && V->frame > 0 && ISPTR(VI(v)->ty))) {  /* (the barrier) */
    V->R->why = "v:upvalue"; return 1;
  }
  P = vfieldat(a, 0, VP_UPV, o);
  vcheckat(V, &P, &ty);
  if (v) {
    vbarrier(V, 0, v, n);
    vwriteat(V, &P, v, ty);
  }
  else {
    r = vreadat(V, &P, ty);
    if (ty == TY_INT && VI(r)->op == VO_LOAD) V->example[r] = (void *)(uintptr_t)o;
  }
  return r;
}

#endif
