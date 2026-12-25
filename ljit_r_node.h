/*
** $Id: ljit_r_node.h $
** Part of the region compiler (ljit_r_tr.c includes it):
** nodes, routes and edges, the facts about slots, items
** of code with their exits, and operands in registers
** See Copyright Notice in lua.h
*/

/*
** {======================================================
** Items, exits, stubs (EMIT)
** =======================================================
*/

static Ref ref (int kind, int v) {
  Ref r; r.kind = kind; r.v = v; return r;
}

static int newitem_ (TR *R, int st) {
  Item *it;
  if (st < 0) { R->why = "missing stencil"; return -1; }
  GROW(R, R->items, R->nitems, R->maxitems, Item, -1)
  it = &R->items[R->nitems];
  memset(it, 0, sizeof(*it));
  it->st = st;
  it->kc = it->t1pc = -1; it->ko = 127;
  it->pushed = (R->pop > 0);
  it->srcpc = R->pc; it->role = R->role;
  return R->nitems++;
}

static int hashole (int st, int h) {
  const JitStencil *s = luaJ_stencil(st);
  int k = s->nrel;
  while (--k >= 0 && (jit_strel(s)[k].target != JIT_T_HOLE || jit_strel(s)[k].id != h)) ;
  return k >= 0;
}

/* a new item; before one that takes an upvalue which may be a slot of the
   frame, its check ('upvchecks' completes it) */
static int newitem (TR *R, int st) {
  if (R->alias && st >= 0 && hashole(st, JIT_HOLE_UVB) &&
      st != JIT_ST_tr_upok && st != JIT_ST_tr_movup && st != JIT_ST_tr_chkfnu && st != JIT_ST_t2_chkfnu &&
      newitem_(R, hashole(st, JIT_HOLE_RB) ? JIT_ST_tr_upokc : JIT_ST_tr_upok) < 0)
    return -1;
  return newitem_(R, st);
}

/* the index in the pool of the 'n' constants 'k', one after the other */
static int poolk (TR *R, const uint64_t *k, int n) {
  int i;
  for (i = 0; i + n <= R->npool; i++)
    if (memcmp(&R->pool[i], k, (size_t)n * sizeof(uint64_t)) == 0) return i;
  GROW(R, R->pool, R->npool + n - 1, R->maxpool, uint64_t, -1)
  memcpy(&R->pool[R->npool], k, (size_t)n * sizeof(uint64_t));
  R->npool += n;
  return R->npool - n;
}
static int poolf (TR *R, lua_Number x) {
  uint64_t b; memcpy(&b, &x, 8); return poolk(R, &b, 1);
}
static int pooli (TR *R, lua_Integer x) {
  uint64_t b = (uint64_t)x; return poolk(R, &b, 1);
}

/* an item with the constant 'k' of the pool; done? */
static int kitem (TR *R, int st, int k) {
  int it = newitem(R, st);
  if (it >= 0) R->items[it].kc = k;
  return it >= 0;
}

/* the same as an address, for more holes; or NULL */
static Item *item (TR *R, int st) {
  int it = newitem(R, st);
  return it < 0 ? NULL : &R->items[it];
}

static int slotitem (TR *R, int st, int slot) {
  int it = newitem(R, st);
  if (it >= 0) R->items[it].ra = SLOTS(slot);
  return it;
}

/* an item on upvalue 's' (a slot after the frame's) of the running closure */
static int upvitem (TR *R, int st, int s) {
  int it = newitem(R, st);
  if (it >= 0) R->items[it].uvb = UPVOFF(s - R->nr);
  return it;
}

static Snap snap (TR *R) {
  Snap s;
  s.st = (State *)tmemraw(R, (size_t)R->ns * sizeof(State));
  s.reg = (signed char *)tmemraw(R, (size_t)R->ns);
  if (s.st == NULL || s.reg == NULL) { s.st = NULL; return s; }
  memcpy(s.st, R->cur, (size_t)R->ns * sizeof(State));
  memcpy(s.reg, R->creg, (size_t)R->ns);
  return s;
}

/* an exit with the current state: to tier 1 or the interpreter at 'tpc',
   or a failed guard on 'slot' */
static Ref newexit (TR *R, int kind, int tpc, int gpc, int slot, int fb) {
  int i, s;
  Exit *x;
  if (R->mode != M_EMIT) return ref(K_NEXT, 0);
  for (i = 0; i < R->nexits; i++) {
    x = &R->exits[i];
    if (x->kind != kind || x->tpc != tpc || x->slot != slot ||
        x->gpc != gpc || x->fb != fb || x->pushed != R->pop ||
        x->back || x->room || R->alone) continue;
    for (s = 0; s < R->ns; s++) {
      int v = x->s.st[s], c = R->cur[s];
      if (!((v | c) & ST_DIRTY)) continue;
      if ((v != c || ((v & ST_REG) && x->s.reg[s] != R->creg[s]))) break;
      if ((v & PENDING) && (x->s.st[SRC(v)] != R->cur[SRC(v)] ||
                            x->s.reg[SRC(v)] != R->creg[SRC(v)])) break;
    }
    if (s == R->ns || luaJ_mutated("t2.exit.share")) return ref(K_EXIT, i);
  }
  GROW(R, R->exits, R->nexits, R->maxexits, Exit, ref(K_EXIT, -1))
  x = &R->exits[R->nexits];
  x->kind = kind; x->tpc = tpc; x->gpc = gpc; x->slot = slot;
  x->fb = fb; x->item = -1; x->pushed = R->pop; x->room = x->back = 0;
  x->s = snap(R);
  if (x->s.st == NULL) return ref(K_EXIT, -1);
  return ref(K_EXIT, R->nexits++);
}

#define TYC(ty)		("?ift"[ty])  /* in names of stencils */

/* item 'it' leaves through X0 to 'x' */
static int exititem (TR *R, int it, Ref x) {
  if (it < 0) return 0;
  R->items[it].x0 = x;
  return 1;
}

/* put(st, slot): a new item about 'slot' (or an upvalue), whose other holes the
   caller sets, or NULL.  Until EMIT that is one that nobody sees, and 'st' is
   not evaluated.  chk(st, slot, x): it leaves through X0 to 'x' */
static Item *put_ (TR *R, int st, int slot) {
  int it = slot >= R->nr ? upvitem(R, st, slot) : slotitem(R, st, slot);
  return it < 0 ? NULL : &R->items[it];
}
static Item *chk_ (TR *R, int st, int slot, Ref x) {
  Item *t = put_(R, st, slot);
  if (t != NULL) t->x0 = x;
  return t;
}
static Item *noitem (TR *R) { return &R->none; }
#define put(R,st,slot)  \
	((R)->mode != M_EMIT ? noitem(R) : put_(R, st, slot))
#define chk(R,st,slot,x)  \
	((R)->mode != M_EMIT ? noitem(R) : chk_(R, st, slot, x))

static int jump (TR *R, Ref to) {
  Item *t = item(R, JIT_ST_t2_jmp);
  if (t == NULL) return 0;
  if (t > R->items && t[-1].st == JIT_ST_t2_poll &&
      R->nodes[R->n].item != R->nitems - 1) {
    t[-1].st = JIT_ST_t2_pollj;  /* one branch: back, else to the exit */
    t[-1].target = to; to = t[-1].x0;
  }
  t->target = to;
  return 1;
}
/* before a jump back to 'pc': with hooks on, the interpreter goes on */
static int poll (TR *R, int pc) {
  return exititem(R, newitem(R, JIT_ST_t2_poll),
                  newexit(R, EX_INTERP, pc, 0, 0, 0));
}

static int storeslot (TR *R, int ty, int reg, int slot) {
  return slotitem(R, stidx("t2_st%c_%d", TYC(ty), reg), slot) >= 0;
}

/* load slot (or upvalue) 's' into 'reg'; 'known': its tag is known */
static int loaditem (TR *R, int s, int ty, int known, int reg) {
  if (s >= R->nr) return upvitem(R, stidx("tm_getup%c_%d", TYC(ty), reg), s);
  return slotitem(R, stidx("t2_l%c%c_%d", "dm"[known != 0], TYC(ty), reg), s);
}

/* (EMIT) the value of 'b', a slot or upvalue, into the memory of slot 'k' */
static int copymem (TR *R, int k, int b) {
  Item *t;
  int ty = TYPE(R->cur[b]);
  if (ty != 0 && (R->cur[b] & ST_REG)) return storeslot(R, ty, R->creg[b], k);
  if (!(t = item(R, b >= R->nr ? JIT_ST_tr_movup : ty == 0 ? JIT_ST_t2_movemem :
                                 stidx("t2_movemem_%c", TYC(ty))))) return 0;
  t->ra = SLOTS(k);
  if (b >= R->nr) t->uvb = UPVOFF(b - R->nr);
  else t->rb = SLOTS(b);
  return 1;
}

/* bring the memory of slot 's' up to date; its register (or that it is a
   copy) stays valid */
static int real (TR *R, int k);
static int copyinto (TR *R, int pc);
static int putfn (TR *R, int s, uint64_t fn, int st) {
  Item *t = put(R, st, s);
  if (t != NULL) t->pc0 = t->pc1 = fn;
  return t != NULL;
}
static int flush1 (TR *R, int s) {
  if (ISVT(R->cur[s]) && !real(R, SRC(R->cur[s]))) return 0;
  if (!(R->cur[s] & ST_DIRTY)) return 1;
  if (R->cur[s] & ST_FNK) {
    int k = SRC(R->cur[s]);
    R->cur[s] = TYPE(R->cur[s]);
    return luaJ_mutated("t2.known.store") || putfn(R, s, R->fnk[k], R->fnkst[k]);
  }
  R->cur[s] &= (State)~ST_DIRTY;
  if (R->mode != M_EMIT) return 1;
  if (R->cur[s] & ST_COPY) return copymem(R, s, SRC(R->cur[s]));
  if (R->cur[s] & ST_SUM) {
    int b = SRC(R->cur[s]);
    Item *t = put(R, (R->cur[b] & ST_REG) ? stidx("t2_sts_%d", R->creg[b])
                                                : JIT_ST_t2_sts_m, s);
    if (t == NULL) return 0;
    t->rb = SLOTS(b);
    t->ko = OFF(R->cur[s]);
    return 1;
  }
  return storeslot(R, TYPE(R->cur[s]), R->creg[s], s);
}

/* }====================================================== */


/*
** {======================================================
** Nodes, routes and edges
** =======================================================
*/

static int newnode (TR *R, int pc, int ver, uint64_t key) {
  TNode *n;
  int *at = &R->nodeof[(pc - R->h) * TR_PCNODES + ver];
  if (R->nnodes >= R->maxnodes) return -1;
  n = &R->nodes[R->nnodes];
  memset(n, 0, sizeof(*n));
  n->pc = pc; n->item = -1; n->steady = ver; n->next = -1; n->key = key;
  n->in = (State *)tmem(R, (size_t)R->ns * (2 * sizeof(State) + 1));
  if (n->in == NULL) return -1;
  n->out = n->in + R->ns;
  n->forced = (unsigned char *)(n->out + R->ns);
  n->facts = (Facts *)tmem(R, (size_t)R->ns * sizeof(Facts));
  if (n->facts == NULL) return -1;
  if (*at >= 0) R->nmore++;
  while (*at >= 0) at = &R->nodes[*at].next;
  *at = R->nnodes;
  return R->nnodes++;
}

/* did a check of slot 's' on an edge to 'pc' fail, or on one to an instruction
   before it, when the slot had the same value?  (-1: any slot) */
static int nohoist (TR *R, int pc, int s, int fb) {
  int i, q, lo, hi;
  Ctx *c = CT(R, pc);
  for (i = 0; i < R->v->nfb; i++) {
    const TRFb *f = &R->v->fb[i];
    if (f->ty != fb || f->p != c->p || (s >= 0 && f->slot != s - c->off) ||
        f->pc > pc - c->start) continue;
    for (q = c->start + f->pc; q < pc; q++) {
      if (!inr(R, q) || R->loop[q] != R->loop[pc]) break;
      if (R->inl[q]) continue;
      wrslots(R, q, &lo, &hi);
      if (s >= lo && s < hi) break;
    }
    if (q == pc) return 1;
  }
  return 0;
}

/* what the state 'v' of slot 'k' in 's' is once a pending copy is done */
static int settled (const State *s, int k) {
  int v = s[k];
  if (v & PENDING) {
    int f = s[SRC(v)];
    return (f & ST_REG) ? (TYPE(f) | ST_REG | (v & ST_DIRTY))
                        : (v & ST_SUM) ? TY_INT : TYPE(f);
  }
  return (v & ST_FNK) ? TYPE(v) : v;
}

/* the state of 's', with the state 'v', without a register */
static int noreg (TR *R, int s, int v) {
  return s < R->nr ? TYPE(v) : ISARR(R, s) ? 0 : ST_OK;
}

static int addmixed (TR *R, int s);
/* the state at the start of 'N' of a slot that has the states 'v' on an
   edge and 'o' on the others; 'w': what the code after N asks for */
static int meet (TR *R, TNode *N, int k, int v, int o, int w,
                 unsigned char *forced) {
  int both = TYPE(v) && TYPE(o);
  if (*forced || v == o) return o;
  if (both && TYPE(v) != TYPE(o)) {
    int turn = R->pc >= N->pc;
    if (k < R->nf && turn) R->both[k] = 1;
    if ((w & W_FLT) && k < R->nf && TYPE(v) + TYPE(o) == TY_INT + TY_FLT &&
        (turn || R->loop[N->pc] >= 0)) (void)addmixed(R, k);  /* (a sum from 0 on) */
    *forced = 1;
    return luaJ_mutated("t2.meet.type") ? o : 0;
  }
  if ((v & ST_REG) && (o & ST_REG)) return o | v;
  if (!both && k < R->nf && R->both[k] && TYPE(v | o) != TY_TAB) {
    *forced = 1; return 0;
  }
  if ((v | o) & ST_REG) {
    int rg = (v & ST_REG) ? v : o, mm = (v & ST_REG) ? o : v;
    if (WANTS(w, TYPE(rg)) && !nohoist(R, N->pc, k, FB_NOHOIST)) return rg;
    return (TYPE(mm) == TYPE(rg)) ? TYPE(rg) : 0;
  }
  if (TYPE(v) == TYPE(o)) return o;
  /* known on one side: checked on the edges of the other */
  return (WANTS(w, TYPE(v | o)) && !nohoist(R, N->pc, k, FB_NOHOIST)) ? TYPE(v | o) : 0;
}

#define LV(R,pc)	((R)->live + (size_t)((pc) - (R)->h) * 4)
#define BIT(b,s)	((b)[(s) >> 6] >> ((s) & 63) & 1)
#define SETBIT(b,s)	((b)[(s) >> 6] |= (uint64_t)1 << ((s) & 63))
#define CLRBIT(b,s)	((b)[(s) >> 6] &= ~((uint64_t)1 << ((s) & 63)))

static inline void vdrop (TR *R, int pc);
static void vedge (TR *R, const State *d, int pc);
static int vfree (TR *R, State *d, Facts *facts);
static void vmerge (TR *R, int m, const State *s, const State *old);
#define VMETA(o)	((o)->f + (o)->n)  /* slot of the metatable */

/* is there a pending copy now?  (Mostly not) */
static int anycopy (const TR *R) {
  int s;
  State x = 0;
  for (s = 0; s < ((R->nr + 7) & ~7); s++) x |= R->cur[s];
  return x & PENDING;
}

/* is there a virtual table in 'd', or a rest of one?  (Mostly not) */
static int hasvirt (const TR *R, const State *d) {
  int s;
  State x = 0, y = 0;
  if (R->nv == 0) return 0;
  for (s = 0; s < R->nf; s++) x |= d[s];
  for (; s < R->nr - R->nroom; s++) y |= d[s];
  return ISVT(x) || y != 0;
}

/* does upvalue 's' have the running closure? ('tr_upself') */
static int selfupv (TR *R, int s) {
  const TValue *v = R->cl->upvals[s - R->nr]->v.p;
  return R->r->fun && !isvararg(R->p) && ttisLclosure(v) && clLvalue(v) == R->cl;
}

/* is slot 's' a value that only another loop than that of 'pc' keeps?  (It
   needs no register there) */
static int leftkept (TR *R, int s, int pc) {
  return R->nkept && ISKEPT(R, s) && R->kept[s - KEPT(R)].h != R->loop[pc];
}

/* the state 's' as the target sees it: a clean register that no one uses
   before the next bridge is dropped */
static int ismixed (const TR *R, int s) {
  int i;
  for (i = 0; i < R->nmixed && R->mixed[i] != s; i++) ;
  return i < R->nmixed;
}
static void merge (TR *R, int m, const State *s) {
  TNode *N = &R->nodes[m];
  State *d = IN(R, m);
  unsigned char *F = FORCED(R, m), *A = R->tmpw;
  int k, changed = 0, virt = hasvirt(R, s) || hasvirt(R, d);
  Facts first = N->dirty == 0 ? ~(Facts)0 : 0, diff = 0;
  Facts lax = !first && luaJ_mutated("t2.fact.meet") ? ~(Facts)0 : 0;
  if (virt) memcpy(R->vsave, d, (size_t)R->ns * sizeof(State));
  memcpy(A, AIN(R, N->pc), (size_t)R->ns);
  for (k = 0; k < R->nr; k++)  /* a use of a copy is one of its source */
    if (s[k] & PENDING) A[SRC(s[k])] |= (unsigned char)(AIN(R, N->pc)[k] & ~W_FLT);
  for (k = R->ns - 1; k >= 0; k--) {  /* (sources that are upvalues first) */
    int v = s[k], o = d[k], n, up;
    if (v == o && (v == 0 || (N->dirty != 0 && !(v & (ST_REG | PENDING))))) continue;
    up = (k >= R->nr && k != ROOM(R));
    if (v != 0 && leftkept(R, (v & PENDING) ? SRC(v) : k, N->pc))
      v = (v & PENDING) ? settled(s, k) : 0;
    if ((v & (ST_REG | ST_DIRTY)) == ST_REG &&
        !WANTS(A[k], TYPE(v)))
      v = noreg(R, k, v);
    if (N->dirty == 0) n = ((v & ST_REG) && nohoist(R, N->pc, k, FB_NOHOIST)) ?
                            (N->key ? noreg(R, k, v) : 0) : v;
    else if (v == o) n = o;
    else if (ISARR(R, k) || ((v | o) & ST_VIRT) ||
             ((v & ST_FNK) && !TYPE(v)) || ((o & ST_FNK) && !TYPE(o)) ||
             (ISKEPT(R, k) && (!v || !o)) ||
             (k < R->nf && !BIT(LV(R, N->pc), k))) n = 0;
    else if (!TYPE(settled(s, k)) != !TYPE(settled(d, k)) && ismixed(R, k))
      n = 0;  /* (a check on the edge would fail by turns) */
    else if (SAMECOPY(v, o)) n = v | o;
    else if (up && ((v && o) || selfupv(R, k))) n = (v && o) ? ST_OK : 0;
    else
      n = meet(R, N, k, settled(s, k), settled(d, k), A[k], &F[k]);
    if (up && !(n & (ST_REG | ST_OK))) n = 0;
    if ((n & ST_COPY) && SRC(n) >= R->nr && d[SRC(n)] == 0) n = 0;
    if (n != o) { d[k] = (State)n; changed = 1; }
  }
  for (k = 0; k < R->ns; k++) {  /* (a loop without jumps: vectors) */
    Facts f = (N->facts[k] | first) & (R->facts[k] | lax);
    diff |= f ^ N->facts[k];
    N->facts[k] = f;
  }
  if (diff != 0) changed = 1;
  for (k = KEPT(R); k < R->nr; k++)
    if (d[k] == 0 && N->facts[k]) { N->facts[k] = 0; changed = 1; }
  if (virt) {
    State *old = R->vsave;
    vmerge(R, m, s, old);
    changed |= memcmp(d, old, (size_t)R->ns * sizeof(State)) != 0;
  }
  if (!changed && N->dirty != 0) return;
  N->dirty = 2;
  if (m < R->back) R->back = m;
}

/*
** Facts.  Between two bridges no hash part is resized, no collection runs and no
** other code: what does that is a bridge, or a slow path, which leaves ('back':
** an array part may grow).  A
** node keeps its place, its key, and the type of its value, but for a store
** of any value to a string key ('nofacts'), which may change the type or put
** a new key in a node without a value.  Stores from number registers keep the
** type.  Facts belong to values: a slot that changes gets those of the new one.
** The floats of a loop go with a store of another type by an integer key, and
** when it starts again, with another range ('nofloats').  An item that has a
** value keeps one until a store of what may be nil, and is known by a slot,
** until that changes ('newvalues').
*/
#define nofacts(R)	memset((R)->facts, 0, (size_t)(R)->ns * sizeof(Facts))

/* forget the facts 'f' about any slot */
static void forget (TR *R, Facts f) {
  int s;
  R->gone[R->pc] |= f;
  for (s = 0; f && s < R->ns; s++) R->facts[s] &= ~f;
}

/* the slots 'lo' to 'hi' - 1 get other values: forget what is known of the old
   ones, and the items that have them as keys (returned) */
static Facts newvalues (TR *R, int lo, int hi) {
  Facts f = 0, m;
  int s;
  for (m = R->kind[LY_ITEM]; m; m &= m - 1) {
    int k = (int)(R->layout[__builtin_ctzll(m)].nc & 0xff);
    if (k >= lo && k < hi) f |= m & -m;
  }
  if (luaJ_mutated("t2.item.key")) f = 0;
  forget(R, f);
  for (s = 0; s < R->narr && !luaJ_mutated("t2.arr.slot"); s++)
    if (R->arrof[s] >= lo && R->arrof[s] < hi) {
      if (R->arrof[s] < R->nr) R->cur[ARRS(R) + s] = 0;  /* (else 'forgetupv') */
      R->facts[ARRS(R) + s] = 0;
    }
  for (s = lo; s < hi && s < R->ns; s++) R->facts[s] = 0;
  return f;
}

/* forget the floats of loop 'l', or of all (-1) */
static void nofloats (TR *R, int l) {
  Facts f = R->kind[LY_FLOATS], m;
  for (m = f; l >= 0 && m; m &= m - 1)
    if ((int)(R->layout[__builtin_ctzll(m)].nc & 0xff) != l) f &= ~(m & -m);
  forget(R, f);
}

static int layoutcl (TR *R, uint32_t nc, const void *key, const void *key2,
                     int ty, const LClosure *cl);
static uint32_t fixed (TR *R, int h, int s);
static Kept place (TR *R, int h, int pc);
static int newkept (TR *R, const Kept *v);
#define layoutof(R,nc,key,ty)	layoutcl(R, nc, key, NULL, ty, NULL)
#define hasfact(R,s,i)	((i) < MAXFACTS && ((R)->facts[s] >> (i) & 1))

/* from those before the current instruction to those after it */
static void factsafter (TR *R) {
  int pc = R->pc, op = GET_OPCODE(R->code[pc]), a = GETARG_A(R->code[pc]);
  int lo, hi, b = getarg(R->code[pc], POS_B, SIZE_B);
  Facts f = (op == OP_MOVE || op == OP_SELF) ? R->facts[b] :
            (op == OP_GETUPVAL && !R->ctxof[pc]) ? R->facts[R->nr + b] : 0;
  if (R->inl[pc] || (R->retto[pc] >= 0 && !ISBOOL(op)) || ISVARG(R, pc) ||
      luaJ_mutated("t2.fact.slot")) return;
  if (R->iscopy || R->asks) return;
  wrslots(R, pc, &lo, &hi);
  f &= ~newvalues(R, lo, hi);
  if (op == OP_GETUPVAL && !R->ctxof[pc] && GET_OPCODE(R->code[pc + 1]) == OP_SELF)
    f |= FACT(layoutof(R, (uint32_t)b, R->p, LY_UPVAL));  /* ('lowself') */
  if (f) R->facts[a + (op == OP_SELF)] = f;
  if (R->selff) R->facts[a] = R->selff;
  if (R->isdiv >= 0) R->facts[a] |= FACT(R->isdiv);
  if (op == OP_FORPREP && !luaJ_mutated("t2.fact.loop")) nofloats(R, a);
  if (op == OP_FORLOOP)  /* (there is no other way out: 'lend') */
    forget(R, R->kind[LY_INDEX]);
}

/* does the state 's' at a back-edge know more than node 'n', the loop's
   start: values not stored yet, other types of numbers, facts? */
static int knowsmore (TR *R, const State *s, int n) {
  const State *d = IN(R, n);
  const unsigned char *A = AIN(R, R->nodes[n].pc);
  int k;
  for (k = 0; k < R->nr; k++) {
    int x = TYPE(settled(d, k)), y = TYPE(settled(s, k));
    if (((s[k] & ST_DIRTY) && !(d[k] & ST_DIRTY)) ||
        ((A[k] & W_NUM) && x && y && x != y) ||
        (R->facts[k] & ~R->nodes[n].facts[k]) ||
        (ISKEPT(R, k) && s[k] && !d[k] && !leftkept(R, k, R->nodes[n].pc))) return 1;
  }
  for (; k < R->ns; k++)  /* (globals) */
    if ((R->facts[k] & ~R->nodes[n].facts[k]) ||
        (((R->cend && k == CARRY(R) + 1) ||
          (ISARR(R, k) && (A[k] & W_NUM) && k < CARRY(R))) && s[k] && !d[k])) return 1;
  return 0;
}

/* does what is in slot 's' stay there in loop 'h'? */
static int lasting (TR *R, int h, int s) {
  return s < R->nf ? !BIT(&R->lw[h * 4], s) : !(R->lw[h * 4 + 3] >> 63);
}

/* An iteration of loop 'h' that is not a steady one ends: does it lack the check
   of a method or class, of an object that stays in its slot, that others made ('want')?
   Then the next one is not steady either, so that a method called behind a
   condition is looked up once.  What is wanted has to be known from the start:
   when it grows, and the steady node 'm' exists, the analysis begins again */
static int lacks (TR *R, int h, int m) {
  Facts all = 0, f, of = R->kind[LY_METHOD] | R->kind[LY_CLASS];
  int s;
  for (s = 0; s < R->ns; s++) all |= R->facts[s];
  for (s = 0; s < R->ns && R->mode == M_ANALYZE; s++)
    if ((f = R->facts[s] & of & ~R->want[h]) != 0 && lasting(R, h, s)) {
      if (m >= 0) R->again = 1;
      R->want[h] |= f;
    }
  for (s = 0; s < R->nkept; s++)  /* (and what upvalues of functions have) */
    if (R->kept[s].op == KUPVAL && R->kept[s].h == h) {
      if (!R->cur[KEPT(R) + s]) { if (R->wantk[h] >> s & 1) return 1; }
      else if (!(R->wantk[h] >> s & 1) && R->mode == M_ANALYZE) {
        if (m >= 0) R->again = 1;
        R->wantk[h] |= 1u << s;
      }
    }
  return (R->want[h] & ~all) != 0;
}

/* The ways through a counted loop meet at its FORLOOP, at node 'n': when some
   lack such a check, they have to be told apart there, not after it */
static void waysmeet (TR *R, int h, int tpc, int n) {
  int s;
  if (GET_OPCODE(R->code[tpc]) != OP_FORLOOP || R->mode != M_ANALYZE || n < 0) return;
  for (s = 0; s < R->ns; s++)
    if (((R->facts[s] ^ R->nodes[n].facts[s]) & R->kind[LY_METHOD]) &&
        lasting(R, h, s)) {
      R->lhead[h] = tpc; R->again = 1;
      return;
    }
}

/*
** Ways.  A slot that has integers at times and floats at others is asked for its
** type where it is used first ('askway'); from there on the code for each type
** is on its own, until the slot is dead or gets another value.  So there may be
** several nodes for a pc, told apart by the types ('key') of the slots in
** 'mixed' that are read later.
*/
static uint64_t waykey (TR *R, int tpc, const State *s) {
  uint64_t key = 0;
  int i, j;
  for (i = 0; i < R->nmixed; i++) {
    int k = R->mixed[i], v = settled(s, k), ty = TYPE(v);
    if (ty == 0) continue;
    if (k < R->nf ? BIT(LV(R, tpc), k) : !leftkept(R, k, tpc)) j = 0;
    else  /* (or a copy of it) */
      for (j = 0; j < R->nf && !((s[j] & PENDING) && SRC(s[j]) == k &&
                                 BIT(LV(R, tpc), j)); j++) ;
    if (j < R->nf) key |= (uint64_t)ty << 2 * i;
  }
  return key;
}

/* from now on slot 's' tells nodes apart: its number in 'mixed', or -1 */
static int addmixed (TR *R, int s) {
  int i;
  for (i = 0; i < R->nmixed; i++) if (R->mixed[i] == s) return i;
  if (i == MAXMIXED || R->mode != M_ANALYZE) return -1;
  R->mixed[R->nmixed++] = (short)s;
  R->again = 1;
  return i;
}

/* the node of 'tpc', steady or not, for 'key', or -1; 'make': a new one, but
   when there are many the one for all others */
static int nodefor (TR *R, int tpc, int steady, uint64_t key, int make) {
  int n, k = 0, any = -1, first = R->nodeof[(tpc - R->h) * TR_PCNODES + steady];
  for (n = first; n >= 0; n = R->nodes[n].next, k++) {
    if (R->nodes[n].key == key) return n;
    if (R->nodes[n].key == ANYWAY) any = n;
  }
  if (!make || any >= 0) return any;
  if (k >= MAXWAYS || (k > 0 && R->nmore >= R->nb)) key = ANYWAY;
  return newnode(R, tpc, steady, key);
}

/* the node of 'tpc' for state 's' */
static int route (TR *R, int tpc, const State *s) {
  int h = R->loop[tpc], steady = R->nodes[R->n].steady, v0, v1;
  uint64_t key = R->nmixed ? waykey(R, tpc, s) : 0;
  int make = R->mode == M_ANALYZE;
  if (R->asks) {  /* (what this node was asked stays known, also when its state
                     has lost it: two questions would lead to each other for ever) */
    uint64_t old = R->nodes[R->n].key, has = (key | key >> 1) & 0x5555555555555555u;
    if (!luaJ_mutated("t2.ways.ask")) key |= old & ~(has * 3);
    return nodefor(R, tpc, steady, key, make);
  }
  if (h >= 0 && h == R->loop[R->nodes[R->n].pc] && tpc != R->lhead[h])
    waysmeet(R, h, tpc, nodefor(R, tpc, steady, key, 0));
  v0 = nodefor(R, tpc, 0, key, 0); v1 = nodefor(R, tpc, 1, key, 0);
  if (h >= 0 && h == R->loop[R->nodes[R->n].pc] &&
      (steady || (tpc == R->lhead[h] && !lacks(R, h, v1)))) {
      /* (only its end jumps there) */
    if (v1 < 0 && make &&
        (tpc != R->lhead[h] || v0 < 0 || knowsmore(R, s, v0)))
      v1 = nodefor(R, tpc, 1, key, 1);
    if (v1 >= 0) return v1;
  }
  return (v0 >= 0 || v1 >= 0 || !make) ? (v0 >= 0 ? v0 : v1)
                                       : nodefor(R, tpc, 0, key, 1);
}

static int webfind (TR *R, int x) {
  int r;
  while ((r = R->web[x]) != x) x = R->web[x] = R->web[r];
  return x;
}
static void webjoin (TR *R, int a, int b) {
  a = webfind(R, a); b = webfind(R, b);
  if (a != b) { R->web[b] = a; R->wwt[a] += R->wwt[b]; }
}
#define WIN(R,n,s)	(2 * ((n) * (R)->ns + (s)))
#define WOUT(R,n,s)	(WIN(R,n,s) + 1)

/* (EMIT) the register planned for 's', of type 'ty', after this node; or -1
   (also when it was planned with another type: its number is a register of
   the other class, which may be in use) */
static int outreg (TR *R, int s, int ty) {
  if (TYPE(OUT(R, R->n)[s]) != ty && !luaJ_mutated("t2.out.type")) return -1;
  return R->wcol[webfind(R, WOUT(R, R->n, s))];
}

/* give 's' the state "in a register" as the out-state of this node;
   returns its register, or -1 when it lives typed in its slot */
static int setreg (TR *R, int s, int ty, int dirty) {
  if (R->mode == M_EMIT) {
    int c = outreg(R, s, ty);
    if (c < 0) {
      R->cur[s] = (State)noreg(R, s, ty);
      return -1;
    }
    R->creg[s] = (signed char)c;
  }
  R->cur[s] = (State)(ty | ST_REG | (dirty ? ST_DIRTY : 0));
  return R->mode == M_EMIT ? R->creg[s] : 0;
}

/* (EMIT) item 'it' is a check of 'slot' for the instruction at 'pc' (with
   'fb': FB_*, on an edge to it): it leaves through X0 */
static int guarditem (TR *R, int it, int pc, int slot, int fb) {
  return exititem(R, it, newexit(R, EX_GUARD, pc, pc, slot, fb));
}

/* (EMIT) the value of slot 's' (or an upvalue), of type 'ty', into 'reg', or
   -1: it stays there; unless this is 'known', its type is checked */
static int typeditem (TR *R, int s, int ty, int known, int reg, int pc,
                      int slot, int fb) {
  int it = (reg < 0) ? slotitem(R, stidx("t2_chk%c", TYC(ty)), s)
                     : loaditem(R, s, ty, known, reg);
  return known ? it >= 0 : guarditem(R, it, pc, slot, fb);
}

/* (EMIT) register 'd' := register 's', of type 'ty' */
static int movereg (TR *R, int ty, int d, int s) {
  return d == s || newitem(R, stidx(ty == TY_FLT ? "t2_fmov_%d_%d"
                                                 : "t2_imov_%d_%d", d, s)) >= 0;
}

/* (EMIT) register 'd', which has the source of the pending 'v', := its value */
static int addsum (TR *R, int d, int v) {
  if (!(v & ST_SUM) || luaJ_mutated("t2.sum.add")) return 1;
  return kitem(R, stidx("t2_iop_add_%d_k", d),
               pooli(R, (lua_Integer)OFF(v) - 127));
}

/* 'k' is no copy any more, but a value in memory */
static int endcopy (TR *R, int k) {
  int n;
  if (!flush1(R, k)) return 0;
  n = settled(R->cur, k);
  R->cur[k] = (State)((n & ST_REG) ? TYPE(n) : n);
  return 1;
}

/* slot 'b' (or every upvalue, 'b' == nr) is about to change: its pending
   copies get their value.  The first one, in a register if 'b' is in one,
   is the source of the others from now on */
static int killcopies (TR *R, int b) {
  int k, last = b < R->nr ? b : R->ns, any = 0;
  for (k = 0; k < R->nr; k++)  /* (without jumps: vectors) */
    any |= (R->cur[k] & PENDING) && SRC(R->cur[k]) >= b && SRC(R->cur[k]) <= last;
  if (!any) return 1;
  if (b < R->nr ? luaJ_mutated("t2.copy.kill") : luaJ_mutated("t2.copy.killup"))
    return 1;
  for (k = 0; k < R->nr; k++) {
    int v = R->cur[k], f, j, c;
    if (!(v & PENDING) || (b < R->nr ? SRC(v) != b : SRC(v) < b)) continue;
    f = R->cur[SRC(v)];
    if (R->mode != M_EMIT) {
      int rg = (f & ST_REG) && ((v & ST_DIRTY) ||
                                WANTS(AOUT(R, R->pc)[k], TYPE(f)));
      if (rg) setreg(R, k, TYPE(f), v & ST_DIRTY);
      else if (!endcopy(R, k)) return 0;
      if (R->mode == M_MARK && rg)
        R->wwt[webfind(R, WOUT(R, R->n, k))] += R->w;
    }
    else if ((OUT(R, R->n)[k] & ST_REG) &&
             TYPE(OUT(R, R->n)[k]) == TYPE(f) &&  /* (else it is planned for
                       the value that 'k' gets now, or a check could leave in
                       the middle of several moves) */
             (c = R->wcol[webfind(R, WOUT(R, R->n, k))]) >= 0) {
      int ty = TYPE(f);
      if (f & ST_REG) {
        if (!movereg(R, ty, c, R->creg[SRC(v)])) return 0;
      }
      else if (!typeditem(R, SRC(v), ty, 1, c, R->pc, k, 0))
        return 0;  /* (the source found no register) */
      if (!addsum(R, c, v)) return 0;
      setreg(R, k, ty, v & ST_DIRTY);
    }
    else if (!endcopy(R, k)) return 0;
    for (j = k + 1; j < R->nr; j++)
      if (SAMECOPY(R->cur[j], v))
        R->cur[j] = (State)(COPYOF(k) & (R->cur[j] | ~ST_DIRTY));
  }
  return 1;
}

/* the same for the slots 'lo' to 'hi' - 1.  (Twice: the new source of the
   first time may be one of them) */
static int killslots (TR *R, int lo, int hi) {
  int s, k;
  for (k = 0; k < 2; k++)
    for (s = lo; s < hi && s < R->nr; s++)
      if (!killcopies(R, s)) return 0;
  return 1;
}

/* slot 'a' gets the value of 'b' (or of an upvalue): a pending copy.  All
   copies are made here, for the order matters: where 'b' has its value is
   looked up now, not before other slots were killed; it may be in 'a'
   already; and what was a copy of 'a' must get its value first */
static int setnum (TR *R, int a, const Opnd *o);
static int copyslot (TR *R, int a, int b) {
  b = srcof(R, b);
  if (a == b) return 1;
  if ((R->cur[b] & ST_SUM) && !luaJ_mutated("t2.sum.copy") && !endcopy(R, b))
    return 0;
  if (!killcopies(R, a)) return 0;
  newvalues(R, a, a + 1);
  if ((R->cur[b] & ST_FNK) && TYPE(R->cur[b]) && (AOUT(R, R->pc)[a] & W_NUM)) {
    int k = SRC(R->cur[b]);  /* a number not stored yet: into a register */
    Opnd x;
    opimm(&x, l_castU2S(R->fnk[k]));
    x.ty = TYPE(R->cur[b]);
    if (x.ty == TY_FLT) memcpy(&x.n, &R->fnk[k], 8);
    return setnum(R, a, &x);
  }
  R->cur[a] = (R->cur[b] & (ST_VIRT | ST_FNK)) ? R->cur[b] : (State)COPYOF(b);
  R->facts[a] = R->facts[b];
  return 1;
}

/* a store into an upvalue may change any other (two may be one variable) */
static void forgetupv (TR *R) {
  Facts f = (luaJ_mutated("t2.upv.what") ? 0 : R->kind[LY_UPVAL]) |
            (luaJ_mutated("t2.get.upv") ? 0 : R->kind[LY_FROM]), m;
  int s;  /* (what is known through one; those of ROOM, as LY_GET: 'wrslots') */
  m = R->kind[LY_METHOD] | (luaJ_mutated("t2.glob.upv") ? 0 : R->kind[LY_GLOBAL]);
  for (; m; m &= m - 1)
    if (R->layout[__builtin_ctzll(m)].nc != 0) f |= m & -m;
  if (!luaJ_mutated("t2.mm.upv")) forget(R, f);
  if (luaJ_mutated("t2.upv.store")) return;
  for (s = R->nr; s < ROOM(R); s++) R->cur[s] = 0;
}

/* slot 'a' gets any value, in memory */
static int defmem (TR *R, int a) {
  if (!killcopies(R, a)) return 0;
  R->cur[a] = 0;
  return 1;
}

/* does the pending copy 'f' in slot 's' go to a register on an edge to state 't'?
   (Not when another edge of the node has it in one of the other type) */
#define edgereg(R,s,f,t)	(((f) & PENDING) && ((t) & ST_REG) &&  \
	((R)->cur[SRC(f)] & ST_REG) && TYPE((R)->cur[SRC(f)]) == TYPE(t) &&  \
	(!(OUT(R, (R)->n)[s] & ST_REG) || TYPE(OUT(R, (R)->n)[s]) == TYPE(t) ||  \
	 luaJ_mutated("t2.mix.reg")))

/* is slot 's' the source of a pending copy in the state 'd'? */
static int issource (TR *R, const State *d, int s) {
  int k;
  for (k = 0; k < R->nr; k++)
    if ((d[k] & PENDING) && SRC(d[k]) == s) return 1;
  return 0;
}

static int checkgiven (TR *R, int m, const Given *g, unsigned all);

/* load or check the slots so that the state R->cur becomes the in-state
   of node m (EMIT), and the facts of 'given' in 'need'; guards leave to tier 1
   at m's pc */
static int fixup (TR *R, int m, unsigned need) {
  unsigned all;
  State *d = IN(R, m);
  int s, tpc = R->nodes[m].pc;
  R->vpc = tpc;
  if (!need && memcmp(R->cur, d, (size_t)R->ns * sizeof(State)) == 0) return 1;
  for (all = need; need; need &= need - 1)
    if (!checkgiven(R, m, &R->given[__builtin_ctz(need)], all)) return 0;
  for (s = R->nv ? 0 : R->nr; s < R->nr; s++)
    if (ISVT(R->cur[s]) && d[s] != R->cur[s] && !flush1(R, s)) return 0;
  /* copies that do not stay pending */
  for (s = anycopy(R) ? 0 : R->nr; s < R->nr; s++) {
    int f = R->cur[s], t = d[s];
    if (!(f & PENDING)) continue;
    if (SAMECOPY(f, t)) {
      if (!(t & ST_DIRTY) && !flush1(R, s)) return 0;
      R->cur[s] = (State)t;
    }
    else if (edgereg(R, s, f, t)) {
      int c = R->wcol[webfind(R, WIN(R, m, s))];
      if (!movereg(R, TYPE(t), c, R->creg[SRC(f)]) || !addsum(R, c, f)) return 0;
      R->creg[s] = (signed char)c;
      R->cur[s] = (State)(TYPE(t) | ST_REG | (f & ST_DIRTY));
    }
    else if (!endcopy(R, s)) return 0;
  }
  for (s = 0; s < R->ns; s++)  /* stores first */
    if ((R->cur[s] & (ST_DIRTY | PENDING)) == ST_DIRTY &&
        !((d[s] & ST_DIRTY) && TYPE(d[s]) == TYPE(R->cur[s]) &&
          (!(R->cur[s] & ST_FNK) || R->cur[s] == d[s])))  /* (not in a register) */
      if (!flush1(R, s)) return 0;
  for (s = 0; s < ROOM(R); s++) {  /* registers that do not stay: a load
                                  below may take them, and a guard fail */
    int f = R->cur[s];
    if ((f & ST_REG) && !((d[s] & ST_REG) && TYPE(d[s]) == TYPE(f)) &&
        !luaJ_mutated("t2.edge.drop"))
      R->cur[s] = (State)noreg(R, s, f);
  }
  for (s = 0; s < R->ns; s++) {
    int f = R->cur[s], t = d[s];
    if (f == t && !(t & ST_REG)) continue;
    if (t == 0) { R->cur[s] = 0; continue; }
    if (f == 0 && s < R->nf && !BIT(LV(R, tpc), s) && !issource(R, d, s)) {
      d[s] = R->insave[(size_t)m * (size_t)R->ns + (size_t)s] = 0;
      R->weak = 1;  /* (as below; nobody reads it: no load, no check) */
      continue;
    }
    if (t == ST_OK && (s >= R->nr || f != 0)) {
      if (s >= R->nr && !(f & (ST_REG | ST_OK)) &&
          R->alias && !guarditem(R, upvitem(R, JIT_ST_tr_upok, s), tpc, s,
                                 FB_NOHOIST)) return 0;
      R->cur[s] = (State)t; continue;
    }
    if (ISVT(t) && f != t) return fail(R, "virtual");
    if ((t & (PENDING | ST_VIRT | ST_FNK)) || s >= ARRS(R) || (f == 0 && ISKEPT(R, s))) {
      if (f != t) {  /* 'spill' made this node take another route than in
                        MARK, which does not give m this: m does without,
                        and all is emitted again.  (A copy keeps the type it
                        was planned with) */
        State *p = &R->insave[(size_t)m * (size_t)R->ns];
        d[s] = (State)((t & ST_COPY) ? TYPE(p[SRC(t)]) : (t & ST_SUM) ? TY_INT : 0);
        p[s] = d[s];
        R->weak = 1;
      }
      else if ((t & ST_REG) && R->creg[s] != R->wcol[webfind(R, WIN(R, m, s))])
        return fail(R, "web");
      continue;
    }
    if (t & ST_REG) {
      int c = R->wcol[webfind(R, WIN(R, m, s))];
      if ((f & ST_REG) && TYPE(f) == TYPE(t)) {
        if (R->creg[s] != c) return fail(R, "web");
        R->cur[s] = (State)t;
        continue;
      }
      if (!typeditem(R, s, TYPE(t), TYPE(f) == TYPE(t), c, tpc, s, FB_NOHOIST)) return 0;
      R->creg[s] = (signed char)c;
      R->cur[s] = (State)(t & ~ST_DIRTY);
    }
    else if (TYPE(f) != TYPE(t)) {
      if (!typeditem(R, s, TYPE(t), 0, -1, tpc, s, FB_NOHOIST)) return 0;
      R->cur[s] = (State)t;
    }
  }
  return 1;
}

static const Table *classof (TR *R, int pc, int b);

/*
** What a loop looks up again in every turn: functions of libraries, and methods
** of an object that stays in its slot.  A loop without another one inside has
** a first iteration for that ('route').  For the others the facts that hold at
** the end of a turn, but not when the loop begins, are given to its head, and
** the analysis starts again.  When they still hold at the end of a turn, they
** are checked on the edges into the loop ('fixup').
*/

/* where the running function is at 'pc' */
static int outerpc (TR *R, int pc) {
  while (R->ctxof[pc] > 0) pc = CT(R, pc)->callpc;
  return pc;
}

/* does the edge from the current instruction to the loop at 'tpc' begin a turn
   that is not the first? */
static int turns (TR *R, int tpc) {
  int pc = outerpc(R, R->pc);
  if (R->asks) return 0;
  if (R->ctxof[tpc] > 0 || R->loop[tpc] >= 0) return 0;
  return GET_OPCODE(R->code[tpc]) == OP_TFORCALL
         ? GET_OPCODE(R->code[pc]) != OP_TFORPREP && (R->r->fun ||
           tgt(R, tpc + 1, JIT_HOLE_TARGET) != R->h) : tpc <= pc;
}

/* (ANALYZE) at the end of a turn: what to give to node 'm' from now on */
static void giveto (TR *R, int m) {
  int s, k, p, w0, w1, pc = R->nodes[m].pc, lo = pc, end = outerpc(R, R->pc);
  char wr[256];  /* written in the loop: another value in each turn */
  Facts f, gone = 0;  /* what some instruction in it takes away */
  Facts some = ~(Facts)0;  /* also what only some of its ways look up: until
                              one check failed, for there may be many */
  if (GET_OPCODE(R->code[pc]) == OP_TFORCALL)
    lo = tgt(R, end = pc + 1, JIT_HOLE_TARGET);
  memset(wr, 0, sizeof(wr));
  for (p = R->h; p < R->vn; p = NEXT(R, p)) {
    int o = inr(R, p) ? outerpc(R, p) : -1;
    if (o < lo || o > end) continue;
    gone |= R->gone[p];
    if (findfb(R, p, GETARG_A(R->code[p]), FB_GIVEN) != NULL) some = 0;
    wrslots(R, p, &w0, &w1);
    for (; w0 < w1 && w0 < 256; w0++) wr[w0 & 255] = 1;
  }
  for (k = 0; k < R->ngiven; k++) {
    Given *g = &R->given[k];
    int has = hasfact(R, g->s, g->f);
    if (g->pc != pc || g->on == 0 || (g->on < 0 && !(FACT(g->f) & gone)) ||
        (has && (g->c == g->f || hasfact(R, ROOM(R), g->c)))) continue;
    if (g->on > 0) {
      R->again = 1;
      memset(R->want, 0, (size_t)R->maxvn * sizeof(Facts));  /* (see 'lacks') */
    }
    if (!has) g->on = 0;  /* the loop takes it away */
    g->c = g->f;  /* (or only the fact of its class) */
  }
  for (s = 0; s < R->nr + R->p->sizeupvalues; s++) {
    if (s < R->nr && (s > 255 || wr[s] || ISKEPT(R, s))) continue;
    f = ((R->looked[s] & some & ~gone) | R->facts[s]) & ~R->nodes[m].facts[s];
    for (; f; f &= f - 1) {
      int i = __builtin_ctzll(f);
      const Layout *y = &R->layout[i];
      const Table *mt = NULL;
      int at = y->pc < 0 ? -1 : outerpc(R, y->pc);
      if (at < lo || at > end || !(y->ty == LY_GLOBAL ? y->nc == 0 && y->key2 != NULL :
            y->ty == LY_METHOD ? y->nc == 0 : ISTYPED(y) && s < R->nr) ||
          findfb(R, y->pc, GETARG_A(R->code[y->pc]), FB_GIVEN) != NULL ||
          (y->ty == LY_METHOD &&
           (mt = classof(R, y->pc, GETARG_B(R->code[y->pc]))) == NULL)) continue;
      for (k = 0; k < R->ngiven; k++)
        if (R->given[k].pc == pc && R->given[k].s == s && R->given[k].f == i) break;
      if (k == R->ngiven && k < MAXGIVEN) {
        Given *g = &R->given[R->ngiven++];
        g->pc = pc; g->lo = lo; g->end = end; g->s = s; g->f = i; g->on = -1;
        g->c = mt ? layoutcl(R, 0, y->key, mt, LY_CLASS, y->cl) : i;
        if (FACT(g->c) & gone & ~R->facts[ROOM(R)] & ~FACT(i)) g->c = i;
      }
    }
  }
}

/* at the end of an analysis: is there more to give?  Places of fields alone have
   to be some for the size of the region: the analysis takes time */
static void moregiven (TR *R) {
  int k, n = 0;
  for (k = 0; k < R->ngiven; k++)
    if (R->given[k].on < 0)
      n += ISTYPED(&R->layout[R->given[k].f]) ? 32 : TR_MAXNODES;
  if (n == 0 || (n < R->nnodes && !R->again)) return;
  for (k = 0; k < R->ngiven; k++)
    if (R->given[k].on < 0) R->given[k].on = 1;
  R->again = 1;
}

/* an edge into a loop at node 'm', or an entry: the facts that it is given, but
   that are not in 'facts', which gets them */
static unsigned given (TR *R, int m, Facts *facts, int entry) {
  int k, pc = R->nodes[m].pc;
  unsigned need = 0;
  for (k = 0; k < R->ngiven; k++) {
    const Given *g = &R->given[k];
    int cs = g->c == g->f ? g->s : ROOM(R);  /* the fact of a class */
    if (g->on <= 0 || (g->pc != pc && !(entry && m > 0 && g->lo <= pc && pc <= g->end)) ||
        ((facts[g->s] & FACT(g->f)) && (facts[cs] & FACT(g->c)))) continue;
    need |= 1u << k;
    facts[g->s] |= FACT(g->f); facts[cs] |= FACT(g->c);
  }
  return need;
}

/* the edge number 'k' of the current node, to 'tpc'; the node it goes to,
   -1: out of the region, -2: error */
static int edgenode (TR *R, int tpc) {
  TNode *N = &R->nodes[R->n];
  int m, s;
  Facts lost;
  factsafter(R);
  vdrop(R, tpc);
  R->need = 0;
  if (!inr(R, tpc)) return -1;
  if (R->mode == M_EMIT) {
    m = N->succ[N->nsucc];
    if ((m < 0 || R->nodes[m].pc != tpc) && !luaJ_mutated("t2.mm.route")) {
      OpCode op = GET_OPCODE(R->code[R->pc]);
      if (op == OP_TEST || op == OP_TESTSET || op == OP_EQK ||
          (op == OP_CALL && !R->inl[R->pc] && typesite(R, R->pc)))
        return -1;  /* (no way for MARK, who knew the type:
                                          what has it found no register) */
      R->why = "another edge";  /* MARK believed in a fact that did not last */
      return -2;
    }
    N->nsucc++;
    if (!turns(R, tpc)) R->need = given(R, m, R->facts, 0);
    for (lost = 0, s = 0; s < R->ns; s++)
      lost |= R->nodes[m].facts[s] & ~R->facts[s];
    for (s = lost ? 0 : R->ns; s < R->ns; s++)
      if (R->nodes[m].facts[s] & ~R->facts[s] &&
          !luaJ_mutated("t2.fact.meet")) {  /* (not checked: the table
                                    found no register; as in 'fixup') */
        R->nodes[m].facts[s] &= R->facts[s];
        R->weak |= R->nodes[m].item >= 0;  /* (else nothing relies on it) */
      }
    return m;
  }
  if ((m = route(R, tpc, R->cur)) < 0) return -2;
  N = &R->nodes[R->n];
  if (!turns(R, tpc)) given(R, m, R->facts, 0);
  else if (R->mode == M_ANALYZE) giveto(R, m);
  if (R->mode == M_ANALYZE) merge(R, m, R->cur);
  else {  /* MARK */
    const State *in = IN(R, R->n), *d = IN(R, m);
    N->succ[N->nsucc++] = m;
    vedge(R, d, tpc);
    if (!R->nodes[m].reach) R->nodes[m].reach = 1;
    for (s = 0; s < R->ns; s++) {
      int c = R->cur[s];
      if (c == 0) continue;
      if (edgereg(R, s, c, d[s]) && c != d[s]) c = d[s];
      if (!(c & ST_REG)) continue;
      OUT(R, R->n)[s] = (State)c;  /* (union over the edges) */
      if ((in[s] & ST_REG) && TYPE(in[s]) == TYPE(c))
        webjoin(R, WIN(R, R->n, s), WOUT(R, R->n, s));
      if ((d[s] & ST_REG) && TYPE(d[s]) == TYPE(c))
        webjoin(R, WOUT(R, R->n, s), WIN(R, m, s));
    }
  }
  return m;
}

/* a branch edge: a reference to the target or to an out-of-line stub */
static int branch_ (TR *R, int tpc, int poll, Ref *rr);
static int branch (TR *R, int tpc, int poll, Ref *rr) {
  int ok;
  State cur[256];
  Facts facts[256];
  memcpy(cur, R->cur, (size_t)R->ns * sizeof(State));
  memcpy(facts, R->facts, (size_t)R->ns * sizeof(Facts));
  ok = branch_(R, tpc, poll, rr);  /* (it drops what is dead on this way) */
  memcpy(R->cur, cur, (size_t)R->ns * sizeof(State));
  memcpy(R->facts, facts, (size_t)R->ns * sizeof(Facts));
  return ok;
}
static int branch_ (TR *R, int tpc, int poll, Ref *rr) {
  int m = edgenode(R, tpc);
  Stub *b;
  *rr = ref(K_NEXT, 0);
  if (m == -2) return fail(R, "too many nodes");
  if (R->mode != M_EMIT) return 1;
  if (m == -1 && !poll && !R->pop) { *rr = newexit(R, EX_T1, tpc, 0, 0, 0); return 1; }
  GROW(R, R->stubs, R->nstubs, R->maxstubs, Stub, 0)
  b = &R->stubs[R->nstubs];
  b->from = snap(R); b->node = m; b->poll = poll; b->tpc = tpc; b->item = -1;
  b->pop = R->pop; b->need = R->need;
  if (b->from.st == NULL) return 0;
  *rr = ref(K_STUB, R->nstubs++);
  return 1;
}

/* make the frames of context 'c' real / leave them (all registers are in
   their slots).  'va': before its OP_VARARGPREP, which moves the frame so far;
   'to': the innermost one */
static int pushfr (TR *R, int c, int va, const Ctx *to) {
  Ctx *x = &R->ctx[c], *y;
  Item *t;
  int cpc, k;
  if (c == 0) return 1;
  if (x->dup) return pushfr(R, x->dup - 1, 0, to);
  if (!pushfr(R, x->parent, 0, to)) return 0;
  y = &R->ctx[x->parent];
  cpc = x->callpc - y->start + x->skip;
  if (!(t = item(R, x->pcall ? JIT_ST_tr_pushpc : x->va > va ? JIT_ST_tr_pushva :
                    !x->mm ? JIT_ST_tr_push : JIT_ST_tr_pushmm))) return 0;
  t->rb = SLOTS(x->off - va - y->off);
  t->a = SLOTS(x->p->maxstacksize);
  t->cs = x->mm ? (uint32_t)((const char *)luaJ_pcaddr(y->p, cpc + 1) -
                             (const char *)y->p->jit_entry)
                : R->open[x->callpc] && !luaJ_mutated("t2.open.nres") ? 0
                : (uint32_t)GETARG_C(R->code[x->callpc]);
  k = x->mm ? 1 + wanted(R, x->start) : (int)t->cs;
  if (x->at != x->callpc && !luaJ_mutated("t2.tail.status")) k |= (int)CIST_TAIL;
  if (!luaJ_mutated("t2.cm.status")) k |= x->cm << CIST_CCMT;
  if (x->pcall) {  /* (the status is that of 'pcall') */
    t->bn[0].lsz = (uint32_t)(2 * (to->off - x->off + to->p->maxstacksize + 1) +
                              ((k & (int)CIST_TAIL) != 0));
    k = x->pcall | (int)CIST_C;
  }
  if (!x->mm) t->cs = (uint32_t)k;
  t->baked = (x->va > va || x->mm || x->pcall);
  t->bn[0].off = (uint32_t)(x->mm ? k : EXTRA(x));
  t->pc0 = ADDR(y->p->code + cpc + 1);
  t->pc1 = x->mm ? ADDR(luaJ_h_mmpost) : ADDR(luaJ_postaddr(y->p, cpc));
  return 1;
}
static int pushframes (TR *R, int c, int va) {
  return pushfr(R, c, va, &R->ctx[c]);
}
/* the function that an inlined 'pcall' calls, around context 'c', or 0 */
static int inpcall (const TR *R, int c) {
  while (c != 0 && !R->ctx[c].pcall)
    c = R->ctx[c].dup ? R->ctx[c].dup - 1 : R->ctx[c].parent;
  return c;
}
static int popframes (TR *R, int c) {
  if (R->ctx[c].dup) c = R->ctx[c].dup - 1;
  for (; c != 0; c = R->ctx[c].parent) {
    Item *t = item(R, JIT_ST_tr_pop);
    if (t == NULL) return 0;
    t->rb = SLOTS(R->ctx[c].off - R->ctx[R->ctx[c].parent].off);
  }
  return 1;
}

/* the fall-through edge: its fix-ups in line, then the target */
static int fall (TR *R, int tpc) {
  int m = edgenode(R, tpc);
  if (m == -2) return fail(R, "too many nodes");
  if (R->mode != M_EMIT) return 1;
  if (R->pop) {
    int c = R->pop;
    R->pop = 0;
    if (!popframes(R, c)) return 0;
  }
  if (m == -1) return jump(R, newexit(R, EX_T1, tpc, 0, 0, 0));
  if (!fixup(R, m, R->need)) return 0;
  if (R->nodes[m].item >= 0) return jump(R, ref(K_NODE, m));
  R->next = m;  /* laid out right here */
  return 1;
}

/* }====================================================== */


/*
** {======================================================
** Operands
** =======================================================
*/

/* (MARK) a use of the register of 's'; without one, an upvalue costs much more
   than a slot: it is copied to one each time.  A float that a loop keeps costs
   less: it is an operand in memory then, and never stored again */
static void countuse (TR *R, int s) {
  if (R->mode != M_MARK) return;
  R->wwt[webfind(R, (IN(R, R->n)[s] & ST_REG) ? WIN(R, R->n, s)
                    : WOUT(R, R->n, s))] +=
    (ISKEPT(R, s) && R->kept[s - KEPT(R)].ty == TY_FLT ? 1 :
     s >= R->nr && !ISARR(R, s) ? 4 : 2) * R->w;
}

/* what the code after this instruction, which defines slot 'dst' (or -1),
   asks for 's' and its pending copies (nothing for 'dst' itself: its
   register is that of the new value) */
static int wantout (TR *R, int s, int dst) {
  const unsigned char *A = AOUT(R, R->pc);
  int k, w = A[s];
  if (s == dst) return 0;
  for (k = 0; k < R->nr; k++)
    if ((R->cur[k] & PENDING) && SRC(R->cur[k]) == s && k != dst) w |= A[k];
  return w;
}

/* the slot whose memory has the value of 's' (its own for an upvalue) */
static int memof (TR *R, int s) {
  int b = srcof(R, s);
  if (b >= R->nr) b = s;  /* (it stays a copy) */
  return flush1(R, b) ? b : -1;
}

/* slot 's', for this instruction its operand 'a', expected to have type 'ty',
   is in a register from now on; the register, -1: it gets none, -2: error */
static int intoreg (TR *R, int s, int ty, int a) {
  State c = R->cur[s];
  int rg = setreg(R, s, ty, 0);
  if (rg < 0) R->cur[s] = c;
  else if (R->mode == M_EMIT) {
    R->cur[s] = c;  /* (state at the check) */
    if (!typeditem(R, s, ty, TYPE(c) == ty, rg, R->pc, a, 0)) return -2;
    setreg(R, s, ty, 0);
  }
  return rg;
}

/* slot 'a' as a number of type 'ty' (0: guess) for this instruction;
   'dst': the slot the instruction defines, or -1 */
static int opreg (TR *R, Opnd *o, int a, int dst) {
  int s = srcof(R, a), c, ty;
  if ((R->cur[s] & (ST_SUM | ST_FNK)) && !endcopy(R, s)) return 0;
  c = R->cur[s]; ty = TYPE(c);
  o->isk = 0; o->slot = s; o->mem = 0; o->reg = 0;
  if (c & ST_REG) {
    o->ty = ty; o->reg = R->creg[s];
    countuse(R, s);
    return 1;
  }
  if (ty == TY_UNK) ty = peek(R, a);
  if (ty == TY_ANY) return fail(R, "operand");
  o->ty = ty;
  if ((wantout(R, s, dst) & W_NUM) &&  /* used again: into its register */
      (o->reg = intoreg(R, s, ty, a)) != -1) return o->reg >= 0;
  o->mem = 1;
  if (s >= R->nr && (o->slot = memof(R, a)) < 0) return 0;
  if (TYPE(c) != ty) {
    if (R->mode == M_EMIT &&
        !typeditem(R, o->slot, ty, 0, -1, R->pc, a, 0)) return 0;
    if (s < R->nr) R->cur[s] = (State)ty;
  }
  return 1;
}

/* the integer key in slot 'a', maybe plus a constant */
static int keyopnd (TR *R, Opnd *o, int a, int dst) {
  State v = R->cur[srcof(R, a)];
  o->off = 127;
  if (v & ST_SUM) { a = SRC(v); o->off = OFF(v); }
  return opreg(R, o, a, dst);
}

/* slot 's', which is in a register, as an operand of its type */
static int regopnd (TR *R, Opnd *o, int s) {
  s = srcof(R, s);
  o->isk = 0; o->slot = s; o->mem = 0;
  o->ty = TYPE(R->cur[s]); o->reg = R->creg[s];
  countuse(R, s);
  return 1;
}
#define inreg(R,s)	(R->cur[srcof(R, s)] & ST_REG)

/* slot 'a' as the table operand: '*t' its register, or -1: in its slot */
static int tabopnd (TR *R, int a, int dst, int *t) {
  int s = srcof(R, a), c;
  Opnd o;
  if ((R->cur[s] & (ST_SUM | ST_FNK)) && !endcopy(R, s)) return 0;
  c = R->cur[s];
  *t = -1;
  if ((c & ST_REG) && TYPE(c) == TY_TAB) {
    regopnd(R, &o, s);
    *t = o.reg;
    return 1;
  }
  if ((c & ST_REG) || !(wantout(R, s, dst) & W_TAB) || !guesstab(R, R->pc, a))
    return flush1(R, a);
  *t = intoreg(R, s, TY_TAB, a);
  return (*t == -1) ? flush1(R, a) : *t >= 0;
}

/* (EMIT) a register for a value of type 'ty' that has none */
static int scr (TR *R, int ty) {
  int c;
  if (ty != TY_FLT) return ISCR;
  for (c = NFREG - 1; c >= 0; c--)  /* one that nothing has at this node */
    if (!(R->busy[R->n] >> (16 + c) & 1) || luaJ_mutated("t2.scr.busy")) return c;
  if (R->fscr < 0) { R->needf = 1; R->why = "scratch"; }
  return R->fscr;
}

static int ldslot (TR *R, int ty, int d, int slot) {
  return loaditem(R, slot, ty, 1, d) >= 0;
}

/* a jump back to 't', the start of a loop */
static int jumpback (TR *R, int t) {
  Ref x;
  return (R->mode != M_EMIT || poll(R, t)) && branch(R, t, 0, &x) &&
         (R->mode != M_EMIT || jump(R, x));
}

/* define slot 'a' with type 'ty'; '*d' the register to compute it in */
static int def (TR *R, int a, int ty, int *d) {
  int r, c = R->cur[a];
  if (!killcopies(R, a)) return 0;
  R->isint = (c | ST_REG) == (TY_INT | ST_REG) || luaJ_mutated("t2.store.tag");
  r = setreg(R, a, ty, 1);
  if (R->mode == M_MARK) R->wwt[webfind(R, WOUT(R, R->n, a))] += 2 * R->w;
  if (R->mode != M_EMIT) { *d = 0; return 1; }
  *d = (r >= 0) ? r : scr(R, ty);
  return *d >= 0;
}

static int stdef (TR *R, int a, int ty, int d) {
  if (R->mode != M_EMIT) return 1;
  if (R->cur[a] & ST_REG) return 1;
  /* ('d' is a scratch register; a float gains nothing) */
  return ty == TY_INT && R->isint ? slotitem(R, JIT_ST_t2_smi_5, a) >= 0
                                  : storeslot(R, ty, d, a);
}

static int iopnd (TR *R, const Opnd *o) {
  if (!o->mem) return o->reg;
  return ldslot(R, TY_INT, ISCR, o->slot) ? ISCR : -1;
}

static int floadf (TR *R, int d, const Opnd *o) {
  int s;
  if (o->isk) return kitem(R, stidx("t2_fmov_%d_k", d), poolf(R, o->n));
  if (o->ty == TY_FLT)
    return o->mem ? ldslot(R, TY_FLT, d, o->slot)
                  : movereg(R, TY_FLT, d, o->reg);
  if ((s = iopnd(R, o)) < 0) return 0;
  return newitem(R, stidx("t2_fcvt_%d_%d", d, s)) >= 0;
}

/* is 'x' a power of 2 (or 0, or an infinity)?  A product with 1/x is then the
   same as a division by it, also for NaNs and the sign of 0 */
static int ispow2f (lua_Number x) {
  uint64_t b; memcpy(&b, &x, 8);
  return (b & (((uint64_t)1 << 52) - 1)) == 0 || luaJ_mutated("t2.div.pow2");
}

/* the register of a float, or 'd' after loading or converting it there */
static int freg (TR *R, int d, const Opnd *o) {
  if (!o->isk && !o->mem && o->ty == TY_FLT) return o->reg;
  return floadf(R, d, o) ? d : -1;
}

/* Fd = Fa op 'o' */
static int fop (TR *R, const char *op, int d, int a, const Opnd *o) {
  if (a < 0) return 0;
  if (o->isk && strcmp(op, "mul") == 0 && o->n == 2)
    return newitem(R, stidx("t2_fop_add_%d_%d_%d", d, a, a)) >= 0;
  if (o->isk && strcmp(op, "div") == 0 && ispow2f(o->n))
    return kitem(R, stidx("t2_fop_mul_%d_%d_k", d, a), poolf(R, 1 / o->n));
  if (o->isk) return kitem(R, stidx("t2_fop_%s_%d_%d_k", op, d, a), poolf(R, o->n));
  if (o->ty == TY_FLT && o->mem)
    return slotitem(R, stidx("t2_fop_%s_%d_%d_m", op, d, a), o->slot) >= 0;
  return newitem(R, stidx("t2_fop_%s_%d_%d_%d", op, d, a, freg(R, 7, o))) >= 0;
}

static int iload (TR *R, int d, const Opnd *o) {
  if (o->isk) return kitem(R, stidx("t2_imov_%d_k", d), pooli(R, o->i));
  return o->mem ? ldslot(R, TY_INT, d, o->slot)
                : movereg(R, TY_INT, d, o->reg);
}

/* a number or table, of type 'ty', into a register for it */
static int nload (TR *R, int ty, int d, const Opnd *o) {
  return ty == TY_FLT ? floadf(R, d, o) : iload(R, d, o);
}

/* the number 'o' to slot 'a' */
static int setnum (TR *R, int a, const Opnd *o) {
  int d;
  return def(R, a, o->ty, &d) && (R->mode != M_EMIT ||
         (nload(R, o->ty, d, o) && stdef(R, a, o->ty, d)));
}

/* shift Id by the constant 'n', 0 to 63 */
static int shiftk (TR *R, const char *op, int d, lua_Integer n) {
  Item *t = item(R, stidx("t2_i%s_%d", op, d));
  if (t != NULL) t->a = (uint32_t)n;
  return t != NULL;
}

/*
** Id = Id % c, Id // c or floor(Id / c) ('mod': the first letter of the
** operation), for a constant c > 0: a mask or a shift
** when it is a power of 2, else a product (t2_imodk).  With 2^s < c < 2^(s+1)
** and m = floor(2^(64+s) / c) + 1, floor(n / c) is floor(n * m / 2^(64+s)) for
** all n < 2^63: m*c exceeds 2^(64+s) by c at most, so the product is too large
** by less than 1/c.  (And m < 2^64.)
*/
static int idivk (TR *R, int mod, int d, lua_Integer c) {
  int s = 63 - __builtin_clzll((unsigned long long)c);
  if ((c & (c - 1)) == 0)
    return mod == 'm' ? kitem(R, stidx("t2_iop_band_%d_k", d), pooli(R, c - 1))
                      : shiftk(R, mod == 'f' ? "fdivp" : "sar", d, s);
  else {
    uint64_t k[3];
    k[0] = (uint64_t)(((unsigned __int128)1 << (64 + s)) / (uint64_t)c) +
           !luaJ_mutated("t2.idivk.round");
    k[1] = (uint64_t)s; k[2] = (uint64_t)c;
    return kitem(R, stidx(mod == 'm' ? "t2_imodk_%d" : mod == 'f' ?
                          "t2_ifdivk_%d" : "t2_idivk_%d", d), poolk(R, k, 3));
  }
}

static int iop (TR *R, const char *op, int d, const Opnd *o) {
  int s;
  if (o->isk && o->i > 0 && (strcmp(op, "mod") == 0 || strcmp(op, "idiv") == 0 ||
                             *op == 'f'))
    return idivk(R, *op, d, o->i);
  if (o->isk && strcmp(op, "shr") == 0)  /* (OP_SHRI) */
    return o->i < 0 ? shiftk(R, "shl", d, -o->i) : shiftk(R, op, d, o->i);
  if (o->isk) return kitem(R, stidx("t2_iop_%s_%d_k", op, d), pooli(R, o->i));
  if (o->mem && d == ISCR)
    return slotitem(R, stidx("t2_iop_%s_%d_m", op, d), o->slot) >= 0;
  return (s = iopnd(R, o)) >= 0 &&
         newitem(R, stidx("t2_iop_%s_%d_%d", op, d, s)) >= 0;
}

/* }====================================================== */
