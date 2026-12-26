/*
** ljit_r_vck.h
** QLua JIT: checks of the value compiler in test builds (LUAJ_T2CHECK; included by
** ljit_r_val.h).  It uses values again, takes them from stores and moves them before
** loops, because it believes that memory still holds the same.  Here each such value is
** compared with that memory where it is used ('vverify').  These checks know nothing of
** the rules about what a store changes, so they notice a wrong one.  'vlint' looks at the
** table itself, once for each region.  LUA_JIT_VCHECK=0: neither.
*/

static int vckoff (void) {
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
static VR vverify (VC *V, int op, int ty, int a, int b, int c, int k, int mem, VR r, int how) {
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

static int vverifycode (VC *V, VR r) {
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
static int vlint (VC *V) {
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
