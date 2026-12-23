/*
** STUDY (branch study/peel): values of loads as facts.  A load of 'table, key'
** that is needed again gives its value to a virtual slot after the frame's
** ('R->nv0' on), as a pending copy; the next such load is a copy of that slot.
** Names of values ('Vn') are static: what a slot has at a pc, by the code before
** it in its block.  Wrong in corners: a number stored over an item that is no
** number does not end table values loaded from arrays.
*/
#define NVN	256
#define NVAL	24
#if !defined(VALDEF)
#define VALDEF	0
#endif
enum { V_SLOT, V_K, V_ADD, V_ARITH, V_UPV, V_LS, V_LI, V_HDR };
typedef struct { uint64_t w[NVN / 64]; } Vset;
typedef struct Vn { short op, x, y, val; int off; uint64_t k; Vset anc; int n, tab, hot, set; } Vn;
typedef struct Vals {
  Vn vn[NVN]; int nvn, nval;
  short loadof[NVAL];
  short *at;          /* [nb] the Vn that a load gives, or a store sets; or -1 */
  short *hdr;         /* [nb] that of the array's header */
  uint32_t *kills;    /* [nb] virtual slots whose value ends */
  unsigned char *num; /* [nb] a store of what should be a number */
} Vals;

static int valflags (void) {
  static int f = -1;
  if (f < 0) { const char *s = getenv("LUA_VAL"); f = s ? atoi(s) : VALDEF; }
  return f;
}
#define VHAS(s,i)	((s)->w[(i) >> 6] >> ((i) & 63) & 1)
#define VADD(s,i)	((s)->w[(i) >> 6] |= (uint64_t)1 << ((i) & 63))
#define ISVAL(R,s)	((R)->vals && (s) >= (R)->nv0 && (s) < (R)->nr)

static int vnof (Vals *V, int op, int x, int y, int off, uint64_t k) {
  int i, j;
  Vn *v;
  for (i = 0; i < V->nvn; i++) {
    v = &V->vn[i];
    if (v->op == op && v->x == x && v->y == y && v->off == off && v->k == k) return i;
  }
  if (V->nvn == NVN) return -1;
  v = &V->vn[V->nvn];
  memset(v, 0, sizeof(*v));
  v->op = (short)op; v->x = (short)x; v->y = (short)y; v->off = off; v->k = k; v->val = -1;
  if (op >= V_ADD && op != V_UPV) {
    VADD(&v->anc, x);
    for (j = 0; j < NVN / 64; j++) v->anc.w[j] |= V->vn[x].anc.w[j];
    if (op == V_ARITH || op == V_LI) {
      VADD(&v->anc, y);
      for (j = 0; j < NVN / 64; j++) v->anc.w[j] |= V->vn[y].anc.w[j];
    }
  }
  return V->nvn++;
}

/* may the item keys 'a' and 'b' of one table be equal? */
static int samekey (Vals *V, int a, int b) {
  int oa = 0, ob = 0;
  if (a == b) return 1;
  if (V->vn[a].op == V_K && V->vn[b].op == V_K) return 0;
  if (V->vn[a].op == V_ADD) { oa = V->vn[a].off; a = V->vn[a].x; }
  if (V->vn[b].op == V_ADD) { ob = V->vn[b].off; b = V->vn[b].x; }
  return a != b || oa == ob;
}

/* the values that end at 'pc', without those made from them; 'all': item
   stores end all items */
static void valends (TR *R, Vals *V, int pc, Vset *D, int all) {
  Instruction i = R->code[pc];
  OpCode op = GET_OPCODE(i);
  int lo, hi, j, e = V->at[pc - R->h];
  memset(D, 0, sizeof(*D));
  if (R->inl[pc]) {
    Ctx *c = &R->ctx[R->inl[pc]];
    if (!c->mm) return;
    for (j = 0; j < V->nvn; j++)
      if (V->vn[j].op == V_SLOT && (V->vn[j].x >= c->off - 1 ||
          V->vn[j].x == GETARG_A(i) || V->vn[j].x == GETARG_A(i) + 1)) VADD(D, j);
    return;
  }
  if (op == OP_SETUPVAL) {
    for (j = 0; j < V->nvn; j++) if (V->vn[j].op == V_UPV) VADD(D, j);
    return;
  }
  if (op == OP_SETFIELD || op == OP_SETTABUP) {
    const void *k = fieldkey(CT(R, pc)->p, i);
    int mm = strncmp(getshrstr((const TString *)k), "__", 2) == 0;
    for (j = 0; j < V->nvn; j++)
      if (V->vn[j].op == V_LS && (mm || V->vn[j].k == (uint64_t)(uintptr_t)k)) VADD(D, j);
    return;
  }
  if (op == OP_SETI || op == OP_SETTABLE) {
    for (j = 0; j < V->nvn; j++) {
      Vn *v = &V->vn[j];
      if (v->op == V_LS && op == OP_SETTABLE && e < 0) VADD(D, j);
      if (v->op != V_LI) continue;
      if (!all && V->num[pc - R->h] && v->tab) continue;
      if (e >= 0 && V->vn[e].x == v->x && !samekey(V, V->vn[e].y, v->y)) continue;
      VADD(D, j);
    }
    return;
  }
  if (op == OP_CALL && !R->ipair[pc]) hi = 256, lo = GETARG_A(i);
  else wrslots(R, pc, &lo, &hi);
  for (j = 0; j < V->nvn; j++)
    if (V->vn[j].op == V_SLOT && V->vn[j].x >= lo && V->vn[j].x < hi) VADD(D, j);
}
static int vdies (Vals *V, int v, const Vset *D) {
  int j;
  if (VHAS(D, v)) return 1;
  for (j = 0; j < NVN / 64; j++) if (V->vn[v].anc.w[j] & D->w[j]) return 1;
  return 0;
}

typedef struct { TR *R; Vals *V; short map[256]; short *np, *pred; int last; } Vwalk;

static int slotvn (Vwalk *W, int s) {
  if (s >= 256) return -1;
  if (W->map[s] >= 0) return W->map[s];
  return W->map[s] = (short)vnof(W->V, V_SLOT, s, 0, 0, 0);
}
static int kvn (Vals *V, const TValue *k) {
  uint64_t b; memcpy(&b, &k->value_, 8);
  return vnof(V, V_K, rawtt(k), 0, 0, b);
}

static int valwalk (Vwalk *W, int lo, int hi) {
  TR *R = W->R; Vals *V = W->V;
  int pc, nret = 0;
  for (pc = lo; pc <= hi; pc++) {
    Instruction i = R->code[pc];
    OpCode op = GET_OPCODE(i);
    int a = GETARG_A(i), b = getarg(i, POS_B, SIZE_B), c = getarg(i, POS_C, SIZE_C);
    int np = W->np[pc], e = -1, x, y, s, r = -1, r1 = -1;
    Vset D;
    if (pc != lo && np == 0) continue;  /* not reached */
    if (pc == lo ? np > 0 : np != 1 || W->pred[pc] != W->last)
      memset(W->map, -1, sizeof(W->map));
    W->last = pc;
    if (R->cold[pc]) continue;
    switch (op) {
      case OP_MOVE: r = slotvn(W, b); break;
      case OP_LOADI: { TValue k; setivalue(&k, GETARG_sBx(i)); r = kvn(V, &k); break; }
      case OP_LOADK: r = kvn(V, &KT(R, pc)[GETARG_Bx(i)]); break;
      case OP_ADDI: if ((x = slotvn(W, b)) >= 0) {
          int off = GETARG_sC(i);
          if (V->vn[x].op == V_ADD) { off += V->vn[x].off; x = V->vn[x].x; }
          r = off == 0 ? x : vnof(V, V_ADD, x, 0, off, 0); } break;
      case OP_GETUPVAL: r = R->ctxof[pc] ? -1 : vnof(V, V_UPV, b, 0, 0, 0); break;
      case OP_GETTABUP: if (R->ctxof[pc] || R->open[pc]) break;
        if ((x = vnof(V, V_UPV, b, 0, 0, 0)) >= 0)
          r = vnof(V, V_LS, x, 0, 0, (uint64_t)(uintptr_t)fieldkey(CT(R, pc)->p, i));
        break;
      case OP_GETFIELD: case OP_SELF:
        if (op == OP_SELF) r1 = slotvn(W, b);
        if ((x = slotvn(W, b)) < 0 || R->inl[pc]) break;
        V->vn[x].tab = 1;
        if (op == OP_SELF) break;
        e = r = vnof(V, V_LS, x, 0, 0, (uint64_t)(uintptr_t)fieldkey(CT(R, pc)->p, i));
        break;
      case OP_SETFIELD:
        if ((x = slotvn(W, a)) < 0) break;
        V->vn[x].tab = 1;
        e = vnof(V, V_LS, x, 0, 0, (uint64_t)(uintptr_t)fieldkey(CT(R, pc)->p, i));
        break;
      case OP_GETI: case OP_GETTABLE: case OP_SETI: case OP_SETTABLE: {
        int set = (op == OP_SETI || op == OP_SETTABLE), t = set ? a : b, k = set ? b : c, ty;
        TValue kv;
        if ((x = slotvn(W, t)) < 0) break;
        V->vn[x].tab = 1;
        if ((valflags() & 128) && (V->hdr[pc - R->h] = (short)(y = vnof(V, V_HDR, x, 0, 0, 0))) >= 0) {
          V->vn[y].n++; V->vn[y].set |= set; if (R->loop[pc] >= 0) V->vn[y].hot = 1; }
        if (op == OP_GETI || op == OP_SETI) { setivalue(&kv, k); y = kvn(V, &kv); }
        else {
          const TValue *v = specval(R, pc, k, 0, &ty);
          if (ty == TY_UNK) ty = tagtype(v);
          y = (ty == TY_INT || ty == TY_FLT) ? slotvn(W, k) : -1;
        }
        if (y >= 0) e = vnof(V, V_LI, x, y, 0, 0);
        if (!set) r = e;
        else {
          const TValue *v = GETARG_k(i) ? &KT(R, pc)[c] : specval(R, pc, c, 0, &ty);
          if (GETARG_k(i)) ty = TY_UNK;
          if (ty == TY_UNK) ty = tagtype(v);
          V->num[pc - R->h] = (ty == TY_INT || ty == TY_FLT || ty == TY_NUM);
        }
        break;
      }
      default:
        if (op >= OP_ADDK && op <= OP_SHR && op != OP_SHLI && op != OP_SHRI) {
          int isk = op < OP_ADD;
          x = slotvn(W, b); y = isk ? kvn(V, &KT(R, pc)[c]) : slotvn(W, c);
          if (x >= 0 && y >= 0) r = vnof(V, V_ARITH, x, y, op, 0);
        }
        break;
    }
    V->at[pc - R->h] = (short)e;
    if (e >= 0) {
      V->vn[e].n++;
      if (R->loop[pc] >= 0) V->vn[e].hot = 1;
    }
    valends(R, V, pc, &D, 0);
    for (s = 0; s < 256; s++)
      if (W->map[s] >= 0 && vdies(V, W->map[s], &D)) W->map[s] = -1;
    if (R->inl[pc]) {
      int cx = R->inl[pc], st = R->ctx[cx].start, n1;
      if (R->ctx[cx].mm) memset(W->map, -1, sizeof(W->map));
      W->last = pc;
      n1 = valwalk(W, st, st + R->ctx[cx].n - 1);
      if (n1 != 1 || R->ctx[cx].mm) memset(W->map, -1, sizeof(W->map));
      W->last = pc;  /* (pc + 1 comes after it) */
      continue;
    }
    if (R->retto[pc] >= 0) nret++;
    {
      int l, h;
      wrslots(R, pc, &l, &h);
      if (op != OP_SETUPVAL) for (s = l; s < h && s < 256; s++) W->map[s] = -1;
    }
    if (r >= 0 && a < 256 && testAMode(op) && !vdies(V, r, &D)) W->map[a] = (short)r;
    if (op == OP_SELF && a + 1 < 256 && r1 >= 0 && !vdies(V, r1, &D)) W->map[a + 1] = (short)r1;
  }
  return nret;
}

/* find the loads worth a virtual slot; 0: none */
static int findvals (TR *R) {
  Vals *V;
  Vwalk W;
  int pc, j, k, n = 0;
  size_t nb = (size_t)(R->vn - R->h);
  if (!(valflags() & 1)) return 0;
  V = (Vals *)tmem(R, sizeof(Vals));
  if (V == NULL) return 0;
  V->at = (short *)tmem(R, nb * sizeof(short));
  V->hdr = (short *)tmem(R, nb * sizeof(short));
  V->kills = (uint32_t *)tmem(R, nb * sizeof(uint32_t));
  V->num = (unsigned char *)tmem(R, nb);
  W.np = (short *)tmem(R, (size_t)R->vn * sizeof(short));
  W.pred = (short *)tmem(R, (size_t)R->vn * sizeof(short));
  if (R->why != NULL) return 0;
  memset(V->at, -1, nb * sizeof(short)); memset(V->hdr, -1, nb * sizeof(short));
  W.R = R; W.V = V; W.last = -1;
  memset(W.map, -1, sizeof(W.map));
  for (pc = R->h; pc < R->vn; pc++) {
    int t[2];
    if (!inr(R, pc) || R->cold[pc]) continue;
    if (R->inl[pc]) { t[0] = pc + 1; j = 1; }  /* (as if it came back) */
    else if (R->retto[pc] >= 0) continue;
    else j = succs(R, pc, t);
    while (--j >= 0) if (t[j] < R->vn) { W.np[t[j]]++; W.pred[t[j]] = (short)pc; }
  }
  if (R->at > R->h) W.np[R->at] = 2;
  R->vals = NULL;
  valwalk(&W, R->h, R->e);
  for (j = 0; j < V->nvn && n < NVAL; j++) {
    Vn *v = &V->vn[j];
    if ((((v->op == V_LS || v->op == V_LI) && !(valflags() & 256)) || v->op == V_HDR) && (v->n >= 2 || v->hot)) {
      if (v->op == V_HDR && n + 1 >= NVAL) continue;
      if (v->n < (v->op == V_HDR ? (valflags() & 1024) ? 999 : 3 : 2)) {  /* the same in every turn of its loop? */
        int h = -1, dead = 0;
        for (pc = R->h; pc < R->vn; pc++) if (V->at[pc - R->h] == j || V->hdr[pc - R->h] == j) h = R->loop[pc];
        for (pc = R->h; pc < R->vn && !dead; pc++)
          if (inr(R, pc) && R->loop[pc] == h && !R->cold[pc]) {
            Vset D; valends(R, V, pc, &D, 0); dead = vdies(V, j, &D);
          }
        if (dead || h < 0) continue;
      }
      v->val = (short)n; V->loadof[n++] = (short)j;
      if (v->op == V_HDR) V->loadof[n++] = -1;  /* (the size) */
    }
  }
  V->nval = n;
  if (n == 0) return 0;
  for (pc = R->h; pc < R->vn; pc++) {
    Vset D;
    if (!inr(R, pc)) continue;
    valends(R, V, pc, &D, 0);
    for (k = 0; k < n; k++)
      if (V->loadof[k] >= 0 && vdies(V, V->loadof[k], &D)) V->kills[pc - R->h] |= 1u << k;
  }
  R->vals = V;
  return n;
}

/* the virtual slot of the load or store at 'pc', or -1 */
static int valslot (TR *R, int pc) {
  int e;
  if (R->vals == NULL || (e = R->vals->at[pc - R->h]) < 0) return -1;
  e = R->vals->vn[e].val;
  return e < 0 ? -1 : R->nv0 + e;
}
static int hdrslot (TR *R, int pc) {
  int e;
  if (R->vals == NULL || (e = R->vals->hdr[pc - R->h]) < 0) return -1;
  e = R->vals->vn[e].val;
  return e < 0 ? -1 : R->nv0 + e;
}
#define valkilled(R,pc,s)  ((R)->vals->kills[(pc) - (R)->h] >> ((s) - (R)->nv0) & 1)
