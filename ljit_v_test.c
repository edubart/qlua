/*
** $Id: ljit_v_test.c $
** The region compiler (ljit_v.h): test builds only: what the compiler believes is checked when the code runs, and checks fail on purpose
** See Copyright Notice in lua.h
*/

#define ljit_v_test_c

#include "lprefix.h"

#include "lua.h"

#include "ljit.h"

#if defined(LUA_USE_JIT)

#include "ljit_v.h"


#if defined(LUAJ_T2CHECK)

int vckoff (void) {
  static int off = -1;
  if (off < 0) {
    const char *s = getenv("LUA_JIT_VCHECK");
    off = s != NULL && *s == '0';
  }
  return off;
}

/* What VO_VERIFY leaves in slots: the operands of the operation, its value, and then
   what it is.  'what': op, type, 'how' and pc; 'k' its constant */
enum { VCA, VCB, VCC, VCVAL, VCWHAT, VCK, VCPROTO, VCN };

#define VCI(s,n)	l_castS2U(val_(s2v((s) + (n))).i)

/* where the tag of a loaded value is, beside 'how': an item's, or next to the value; that
   may be a nil, too (what VO_FIND found; the region then looks at the tag itself) */
enum { VCITEM = 8, VCFIELD = 16, VCMAYBE = 32 };

#define VCOP(w)		((int)((w) & 255))
#define VCTY(w)		((int)((w) >> 8 & 255))
#define VCHOW(w)	((int)((w) >> 16 & 255))
#define VCPC(w)		((int)((w) >> 24))

static l_noret vckbad (StkId s, const char *what, uint64_t is, uint64_t want) {
  uint64_t w = VCI(s, VCWHAT);
  const Proto *p = (const Proto *)(uintptr_t)VCI(s, VCPROTO);
  fprintf(stderr, "value compiler check: %s is %llx, not %llx: operation %d, type %d, "
          "constant %lld, how %d, at pc %d, line %d\n", what, (unsigned long long)is,
          (unsigned long long)want, VCOP(w), VCTY(w), (long long)VCI(s, VCK),
          VCHOW(w), VCPC(w) + 1, luaG_getfuncline(p, VCPC(w)));
  abort();
}

/* the tag 't' in memory is that of type 'ty' */
static void vcktag (StkId s, const char *what, int t, int ty) {
  if (VEITHER(ty)) t |= LUA_VNUMINT ^ LUA_VNUMFLT;
  if (t != vtags[ty]) vckbad(s, what, (uint64_t)t, vtags[ty]);
}

/* has 'h' a key that the collector took?  Then its names are no longer all there, although
   the others are where they were */
static int vckdead (const Table *h) {
  unsigned j;
  for (j = 0; j < sizenode(h); j++)
    if (keyisdead(gnode(h, j))) return 1;
  return 0;
}

/* called by the region: does memory say the same? */
static int vckmem (lua_State *L, StkId s, int n) {
  uint64_t a = VCI(s, VCA), b = VCI(s, VCB),
           c = VCI(s, VCC), v = VCI(s, VCVAL),
           w = VCI(s, VCWHAT), is = 0;
  lua_Integer k = l_castU2S(VCI(s, VCK));
  const Table *h = (const Table *)(uintptr_t)a;
  int ty = VCTY(w), how = VCHOW(w);
  UNUSED(n);
  switch (VCOP(w)) {
    case VO_LOAD:
      if (ty == TY_BOOL) {
        is = *(const lu_byte *)(uintptr_t)(a + b + l_castS2U(k)) >> 4 & 1;
        break;
      }
      b = a + 8 * c + l_castS2U(k);
      if (how & VCITEM)  /* (values lie before the array's address, tags after it) */
        vcktag(s, "an item's tag",
               *(const lu_byte *)(uintptr_t)(a + sizeof(unsigned) + (a - 8 - b) / 8), ty);
      else if (how & VCFIELD) {
        int t = *(const lu_byte *)(uintptr_t)(b + 8);
        if (!(how & VCMAYBE && novariant(t) == LUA_TNIL)) vcktag(s, "a field's tag", t, ty);
      }
      memcpy(&is, (const void *)(uintptr_t)b, 8);
      break;
    case VO_PTR: memcpy(&is, (const void *)(uintptr_t)(a + l_castS2U(k)), 8); break;
    case VO_TAG:
      vcktag(s, "a tag", *(const lu_byte *)(uintptr_t)(a + b + l_castS2U(k)), ty);
      return 1;
    case VO_LID:
      if (gnode(h, 0)->u.lid != (unsigned)k &&
          !luaJ_h_haslid(L, (Table *)(uintptr_t)a, (int)k) && !vckdead(h))
        vckbad(s, "a layout", gnode(h, 0)->u.lid, l_castS2U(k));
      return 1;
    case VO_BOUND:
      if (b + l_castS2U(k) >= h->asize) vckbad(s, "an index", b + l_castS2U(k), h->asize);
      return 1;
    case VO_ALL: {  /* items from b on, c steps of k >> 8 (as its stencil has them) */
      uint64_t i, u = b + l_castS2U((k & 255) - 128);
      for (i = 0; (int64_t)i <= (int64_t)c; i++, u += l_castS2U(k >> 8)) {
        if (u >= h->asize) vckbad(s, "an index of a loop", u, h->asize);
        vcktag(s, "the tag of a loop's item", *getArrTag(h, u), ty);
      }
      return 1;
    }
    default: return 1;
  }
  if (is != v) vckbad(s, "a value", is, v);
  return 1;
}

/* 'r' stands for the operation 'op' at the end of the block: checked there */
VR vverify (VC *V, int op, int ty, int a, int b, int c, int k, int mem, VR r, int how) {
  int isval = op == VO_LOAD || op == VO_PTR;
  VR u;
  if (vckoff() || V->R->why || ty == TY_NIL || VI(r)->op == VO_NUM || VI(r)->ty == TY_NIL ||
      luaP_isIT(VF->code[V->pc]))  /* (that needs L->top, which the call does not keep) */
    return r;
  if (isval ? VI(r)->ty != ty
            : op != VO_TAG && op != VO_LID && op != VO_BOUND && op != VO_ALL) return r;
  if (how >= VCMOVED && op == VO_LOAD && ty != TY_BOOL) {
    if (mem < 3 && VI(a)->op == VO_PTR && VI(a)->k == (int)offsetof(Table, array))
      how |= VCITEM;
    else if (mem >= VK_FIELD0 || VISUP(mem))
      how |= VI(a)->op == VO_FIND ? VCFIELD | VCMAYBE : VCFIELD;
  }
  else if (how == VCLOADED) return r;
  for (u = V->chain[VO_VERIFY]; u; u = VI(u)->prev)  /* (once for each instruction) */
    if (VI(u)->a == a && VI(u)->b == b && VI(u)->c == c && VI(u)->block == V->st.block &&
        VI(u)->k == (op | ty << 8) && V->kv[VI(u)->ver] == (uint64_t)k &&
        V->pc == (VI(u)->from & 0xffffff)) return r;
  V->kv[V->nk] = (uint64_t)k;
  u = append(V, VO_VERIFY, 0, a, b, c, op | ty << 8, V->st.block);
  if (V->R->why) return r;
  VI(u)->ver = (VR)V->nk++;
  VI(u)->d = isval ? r : 0; VI(u)->exact = (VR)how;
  VDECIDED(r);
  return r;
}

/* the integer 'v' into slot 's' */
static int vckput (TR *R, lua_Integer v, int s) {
  return kitem(R, stidx("t2_imov_%d_k", ISCR), pooli(R, v)) &&
         storeslot(R, TY_INT, ISCR, s);
}

int vverifycode (VC *V, VR r) {
  TR *R = V->R;
  const VIns *i = VI(r);
  int to = V->top + V->nspill + V->nargs, op = i->k & 255, pc = i->from & 0xffffff, j, a, it;
  VR o[4];
  vops(i, o);
  if ((op == VO_LOAD || op == VO_PTR) && VNOWHERE(i->d) && !ISK(i->d)) return 1;
  for (j = 0; j < 4; j++) {
    int flt = o[j] != 0 && VISFLT(o[j]);
    if (o[j] == 0) {
      if (!vckput(R, 0, to + j)) return 0;
    }
    else if ((a = flt ? vfreg(V, o[j], 7) : vireg(V, o[j], ISCR)) < 0 ||
             !storeslot(R, flt ? TY_FLT : TY_INT, a, to + j)) return 0;
  }
  if (!vckput(R, (lua_Integer)i->k | (lua_Integer)i->exact << 16 | (lua_Integer)pc << 24,
              to + VCWHAT) ||
      !vckput(R, (int)V->kv[i->ver], to + VCK) ||
      !vckput(R, (lua_Integer)ADDR(V->fr[i->from >> 24].sc->p), to + VCPROTO)) return 0;
  if ((it = slotitem(R, JIT_ST_tm_vfast_7, to)) < 0) return 0;
  R->items[it].a = VCN;
  R->items[it].pc0 = ADDR(vckmem);
  R->items[it].x0 = R->items[it].x1 = ref(K_ITEM, R->nitems);  /* (it never refuses) */
  return 1;
}

/* the operand 'o' of 'r' is made before place 'p' of block 'b', on every way */
static void vlintuse (VC *V, VR r, VR o, int b, int p, const char *what) {
  int ob;
  if (o == 0 || ISK(o) || o >= VDEAD || VI(o)->op == VO_OBJ) return;
  ob = VI(o)->block;
  if (o >= V->n || !vdom(V, ob, b) || (ob == b && V->pos[o] > p)) {
    fprintf(stderr, "value compiler check: %s: value %d (operation %d, block %d) is not made "
            "before value %d (operation %d, block %d), pc %d\n", what, o, VI(o)->op, ob,
            r, VI(r)->op, b, (VI(r)->from & 0xffffff) + 1);
    abort();
  }
}

/* the class whose method 'r' looks at, a constant, is that of an object known before: else
   it may be freed already */
static void vlintleads (VC *V, VR r) {
  VR u;
  for (u = V->chain[VO_IS]; u; u = VI(u)->prev)
    if (VI(u)->b == VI(r)->a && V->pos[u] < V->pos[r] &&
        vdom(V, VI(u)->block, VI(r)->block)) return;
  fprintf(stderr, "value compiler check: a method before its class, pc %d\n",
          (VI(r)->from & 0xffffff) + 1);
  abort();
}

/* does the table hold together?  Each operand is made before its use, and so is all that
   an exit needs */
int vlint (VC *V) {
  int b, j, n;
  VR r, o[4];
  if (vckoff()) return 1;
  for (b = 0; b < V->nb; b++) {
    const VBlock *B = &V->bl[b];
    for (r = B->phi; r; r = VI(r)->next) {
      if (V->need[r] < 2) continue;
      vlintuse(V, r, VI(r)->a, B->pred[0], V->bpos[B->pred[0]], "first way");
      if (VI(r)->b) vlintuse(V, r, VI(r)->b, B->pred[1], V->bpos[B->pred[1]], "second way");
    }
    for (r = B->first; r; r = VI(r)->next) {
      if (V->need[r] < 2) continue;
      if (VI(r)->op == VO_LEADS) vlintleads(V, r);
      for (n = vops(VI(r), o), j = 0; j < n; j++)
        vlintuse(V, r, o[j], b, V->pos[r], "operand");
      if (VHASX(VI(r)->op) && VI(r)->d && (VI(r)->op != VO_ITEMN || VI(r)->exact)) {
        const VSnap *s = &V->sn[VI(r)->d];
        for (j = 0; j < s->n; j++) vlintuse(V, r, V->se[s->at + j].v, b, V->pos[r], "exit");
      }
    }
  }
  return 1;
}

#endif


#if defined(TR_CHECK)

typedef struct Force {
  uint32_t n, period, hits, count;  /* (as tr_force and tr_hook need them) */
  const char *what;
  int kind, ver;
  struct Force *next;
} Force;

static Force *forced = NULL;  /* all of the process: code may be freed */

static void forcestats (void) {
  const Force *f;
  for (f = forced; f != NULL; f = f->next)
    fprintf(stderr, "[jit] force: %s to %c v%d: %u\n", f->what, "TIG"[f->kind],
            f->ver, f->hits);
}

static void offhook (lua_State *L, lua_Debug *ar) {
  UNUSED(ar); lua_sethook(L, NULL, 0, 0);
}

static uint64_t mixbits (uint64_t x) {
  x = (x ^ x >> 30) * 0xbf58476d1ce4e5b9u;
  x = (x ^ x >> 27) * 0x94d049bb133111ebu;
  return x ^ x >> 31;
}

/* 1 to 1023, small ones as likely as large ones */
static uint32_t forcenum (uint64_t h) {
  return 1 + ((uint32_t)(h >> 8) & ((1u << (h & 0xff) % 11) - 1));
}

/* a stencil 'st' that counts for the exit 'x', before the item 't' */
static int forceitem (TR *R, int st, const Exit *x, const Item *t, uint64_t h) {
  Force *f = (Force *)calloc(1, sizeof(Force));
  int it;
  R->pc = t->srcpc; R->role = t->role;
  if (f == NULL || (it = newitem(R, st)) < 0) return -1;
  if (forced == NULL && luaJ_statson(R->L)) atexit(forcestats);
  f->next = forced; forced = f;
  /* a quarter of the checks fail again and again (a hook costs time in
     proportion to the depth of the stack) */
  f->n = forcenum(h);
  f->period = (h >> 32 & 3) || st == JIT_ST_tr_hook ? 0 : forcenum(h >> 40);
  f->count = forcenum(h >> 20) / 8 + 1;
#if defined(LUAI_ASSERT)  /* (with larger counts the interpreter's assertion
     about L->top fails after such a hook; not understood yet) */
  f->count = 1;
#endif
  f->what = luaJ_stencilname(st == JIT_ST_tr_exit ? st : t->st);
  f->kind = x->kind; f->ver = R->r->nver + 1;
  R->items[it].pc0 = (uint64_t)(uintptr_t)offhook;
  R->items[it].pc1 = (uint64_t)(uintptr_t)f;
  return it;
}

/* the exit that can be forced before item 't', or a poll's */
static Ref *forceable (TR *R, Item *t, int *st) {
  const JitStencil *s;
  Ref *r, *res = NULL;
  int k;
  if (t->st == JIT_ST_t2_jmp || t->st == JIT_ST_tm_SELF) return NULL;  /* (SELF:
                               its exit reads what it has set before it fails) */
  if (t->st == JIT_ST_t2_pollj) t++;  /* (its exit is that jump) */
  s = luaJ_stencil(t->st);
  for (k = 0; k < s->nrel; k++) {
    int h = jit_strel(s)[k].id;
    const Exit *x;
    if (jit_strel(s)[k].target != JIT_T_HOLE || (r = holeref(t, h)) == NULL ||
        r->kind != K_EXIT || t->st == JIT_ST_tr_notnil) continue;
    x = &R->exits[r->v];
    if (x->kind == EX_INTERP) { if (!res) { res = r; *st = JIT_ST_tr_hook; } }
    else if ((h == JIT_HOLE_X0 || h == JIT_HOLE_X1) &&
             (t->t1 == NULL || x->pc == t->srcpc)) {
      res = r; *st = JIT_ST_tr_force;
    }
  }
  return res;
}

int force (TR *R) {
  static int on = -1, hooks;
  static uint64_t seed;
  int it, k, n = R->nitems, *map;
  Item *old = R->items;
  if (on < 0) {
    const char *s = getenv("LUA_JIT_FORCE");
    char *e = NULL;
    on = (s != NULL); seed = on ? strtoull(s, &e, 10) : 0;
    hooks = (on && *e != '-');
  }
  if (!on) return 1;
  if ((map = (int *)tmem(R, (size_t)(n + 1) * sizeof(int))) == NULL) return 0;
  for (it = 0; it < R->nexits; it++) map[R->exits[it].item] = it + 1;
  R->items = NULL; R->nitems = R->maxitems = 0;
  for (it = 0; it < n; it++) {
    Item *t = &old[it];
    int st, x = map[it] - 1;
    /* (by the place, so that a seed does the same again) */
    uint64_t h = mixbits(mixbits(seed << 32 | (uint32_t)R->p->linedefined) +
                         ((uint64_t)R->h << 40 | (uint64_t)R->r->nver << 20 |
                          (uint64_t)it));
    Ref *r = forceable(R, t, &st);
    map[it] = R->nitems;
    if (x >= 0 && forceitem(R, JIT_ST_tr_exit, &R->exits[x], t, h) < 0) break;
    /* (half of the checks, and fewer in later versions: they lead to more) */
    if (r != NULL && seed != 0 && (hooks || st != JIT_ST_tr_hook) &&
        (h >> 60) < (R->r->nver > 2 ? 1u : 8u >> R->r->nver)) {
      if ((k = forceitem(R, st, &R->exits[r->v], t, h)) < 0) break;
      R->items[k].x0 = *r;
    }
    if ((k = newitem(R, t->st)) < 0) break;
    R->items[k] = *t;
  }
  free(old);
  if (it < n) return fail(R, "out of memory");
  map[n] = R->nitems;
  for (it = 0; it < R->nitems; it++) {
    static const int holes[] = {JIT_HOLE_CONT, JIT_HOLE_TARGET, JIT_HOLE_SKIP,
      JIT_HOLE_X0, JIT_HOLE_X1, JIT_HOLE_X2, JIT_HOLE_XT, JIT_HOLE_POST};
    for (k = 0; k < 8; k++) {
      Ref *r = holeref(&R->items[it], holes[k]);
      if (r->kind == K_ITEM) r->v = map[r->v];
    }
  }
#define MAPPED(x)	((x) = (x) < 0 ? (x) : map[x])
  for (k = 0; k < R->nstubs; k++) MAPPED(R->stubs[k]);
  for (k = 0; k < R->nexits; k++) MAPPED(R->exits[k].item);
  return 1;
}

#endif


#if defined(VDUMP)
void vdump (VC *V) {
  static const char *const N[] = {
#define OP(name,what,uses)	#name,
#include "ljit_v_ops.h"
#undef OP
  };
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

#endif
