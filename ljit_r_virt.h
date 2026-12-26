/*
** $Id: ljit_r_virt.h $
** Copy-and-patch JIT, tier 2: tables that are not created (included by
** ljit_r_tr.c)
** See Copyright Notice in lua.h
**
** The table of a constructor in a region, or in what is inlined there, is
** VIRTUAL until something needs it: no table is made, and its fields are in
** slots of their own behind all frames, one for each key that the constructor
** has, and one for the metatable.  These are slots like others: a SETFIELD is
** a MOVE into one, a GETFIELD a MOVE out of it, and types, registers and
** copies need nothing new.  The state of a slot that has such a table (there
** may be several) is VT(k), with the number of fields it has by now: they
** come in the order of the constructor and are never nil ('vset'), so what a
** field gives, or that there is none, is known without a check.
**   Whatever is not in 'lowvirt' makes the table first ('real'), in all slots
** that have it, so it stays one table.  So do exits, and edges to nodes where
** other paths do not have it as such; but not for slots that nobody reads any
** more, not even as a local variable ('live').
**   A table that a variable takes into the next turn of a loop ('acc = acc +
** d') would be another one at the loop's head on each way there, and so get
** real.  Such a variable has a virtual table of its own (its HOME, 'homefor'),
** and what is assigned to it moves there with all fields ('tohome').
**   Nothing of this runs a collection.  When one is due where a region makes
** a table it leaves; and every exit that made one looks, with all frames in
** place (tr_gcstep).
*/

/* the virtual table made at 'pc', or -1 */
static int vsite (TR *R, int pc) {
  int k;
  for (k = 0; k < R->nv && R->vo[k].pc != pc; k++) ;
  return (k < R->nv && R->vo[k].f != 0 && R->vo[k].n > 0 && !R->vo[k].home) ? k : -1;
}

/* (MARK) an instruction worth 'n' is saved; in loops behind the constructor it
   counts once: how often they turn is a guess, and the C call of 'real' is not */
#define VGAIN(k,n)  \
  if (R->mode == M_MARK) R->vo[k].gain += (unsigned)(n) * vweight(R, k);
static unsigned vweight (const TR *R, int k) {
  unsigned w = R->weight[R->vo[k].pc - R->h];
  return w < R->w ? w : R->w;
}

/* and what is lost when one with the state 'v' gets real */
#define VLOSS(v)  \
  ((unsigned)(10 + 2 * VTCOUNT(v) + (((v) & VT_META) ? 6 : 0)))

/* does the SETFIELD or SETLIST at 'pc' belong to a constructor with a virtual
   table? */
static int invctor (TR *R, int pc) {
  int q, a = GETARG_A(R->code[pc]);
  for (q = pc - 1; R->nv > 0 && q >= CT(R, pc)->start; q--)
    if (GET_OPCODE(R->code[q]) == OP_NEWTABLE && GETARG_A(R->code[q]) == a)
      return vsite(R, q) >= 0;
  return 0;
}

/* is slot 's' of the function that 'pc' is in a local variable there? */
static int islocal (TR *R, int pc, int s) {
  const Ctx *c = CT(R, pc);
  int i, n = s - c->off + 1;
  pc -= c->start;
  for (i = 0; i < c->p->sizelocvars && c->p->locvars[i].startpc <= pc; i++)
    if (pc < c->p->locvars[i].endpc && --n == 0) return 1;
  return 0;
}

/* is the call at 'pc' one of 'type' or 'math.type', tested by the next
   instruction for the name of a type?  1 + the type if it is ('math.type':
   ISMTYPE plus the tag), else 0 */
#define ISMTYPE	64
static int typesite (TR *R, int pc) {
  Instruction i = R->code[pc], j = R->code[pc + 1];
  const TValue *k;
  int ty, m;
  if (GET_OPCODE(j) != OP_EQK || GETARG_A(j) != GETARG_A(i) || R->open[pc] ||
      CT(R, pc)->p->sizelocvars == 0 ||  /* (its result may be in use) */
      GETARG_C(i) != 2 || islocal(R, pc + 2, GETARG_A(i)) ||
      findfb(R, pc, GETARG_A(i), FB_RUNS) != NULL ||
      !ttisshrstring(k = &KT(R, pc)[GETARG_B(j)]) ||
      !ISTYPEF(m = builtin(R, pc, 0)))
    return 0;
  if (m == MO_MTYPE)
    return strcmp(getstr(tsvalue(k)), "integer") == 0 ? 1 + ISMTYPE + LUA_VNUMINT :
           strcmp(getstr(tsvalue(k)), "float") == 0 ? 1 + ISMTYPE + LUA_VNUMFLT : 0;
  for (ty = LUA_TTHREAD; ty >= 0; ty--)  /* (there are two "userdata") */
    if (strcmp(getstr(tsvalue(k)), ttypename(ty)) == 0) break;
  return (ty == LUA_TUSERDATA) ? 0 : ty + 1;
}

/* the one of which 'v' is the guess ('newsite'), or NULL */
static VObj *vguess (TR *R, const TValue *v) {
  int k;
  for (k = 0; k < NGUESS(R); k++) if (v == &R->vo[k].tv) return &R->vo[k];
  return NULL;
}

/* index of the field with key 'k' (a short string) or 'i' (if 'k' is NULL),
   or -1 */
static int vfield (const VObj *o, const TString *k, lua_Integer i) {
  int j;
  for (j = 0; j < o->n; j++)
    if (o->key[j] == k && (k != NULL || o->ikey[j] == i)) return j;
  return -1;
}

static int newkey (VObj *o, const TString *k, lua_Integer i, int pc, int s) {
  if (vfield(o, k, i) >= 0) return 1;
  if (o->n == VMAXKEYS) return 0;
  o->key[o->n] = k; o->ikey[o->n] = i;
  o->at[o->n] = pc; o->from[o->n++] = (short)s;
  return 1;
}

/* the NEWTABLE at 'pc': can its table be virtual?  Its keys are those of the
   constructor.  For guesses there is a table without fields ('tv') */
static void newsite (TR *R, int pc) {
  Instruction i = R->code[pc];
  int a = GETARG_A(i), c = R->ctxof[pc], q, lo, hi;
  int end = c ? R->ctx[c].start + R->ctx[c].n - 1 : R->e;
  VObj *o = &R->vo[R->nv];
  if (R->nv == VMAX || TESTARG_k(i) || GETARG_vC(i) > VMAXKEYS ||
      GETARG_vB(i) > 4 || R->cold[pc] || findfb(R, pc, a, FB_RUNS) != NULL) return;
  memset(o, 0, sizeof(*o));
  o->pc = pc; o->f = 1;  /* ('vslots') */
  o->na = (int)GETARG_vC(i);
  o->nh = GETARG_vB(i) ? 1 << (GETARG_vB(i) - 1) : 0;
  for (q = pc + 2; q <= end; q++) {
    Instruction j = R->code[q];
    OpCode op = GET_OPCODE(j);
    if (op == OP_SETFIELD && GETARG_A(j) == a) {
      int v = GETARG_k(j) ? -1 - GETARG_C(j) : GETARG_C(j);
      if (!newkey(o, tsvalue(&KT(R, q)[GETARG_B(j)]), 0, q, v)) return;
    }
    else if (op == OP_SETLIST && GETARG_A(j) == a) {
      int n = (int)GETARG_vB(j), k;
      if (n == 0 || GETARG_vC(j) != 0 || TESTARG_k(j)) return;
      for (k = 1; k <= n; k++) if (!newkey(o, NULL, k, q, a + k)) return;
    }
    else {
      wrslots(R, q, &lo, &hi);
      if ((a >= lo && a < hi) || (op >= OP_TAILCALL && op <= OP_RETURN1)) break;
    }
  }
  setnilkey(&o->node); setempty(gval(&o->node));
  o->t.tt = LUA_VTABLE; o->t.node = &o->node;
  o->tv.value_.gc = obj2gco(&o->t); settt_(&o->tv, ctb(LUA_VTABLE));
  R->nv++;
}

/* the SETFIELD at 'pc': may it be a key more for one of them, set after its
   constructor?  Or a call of 'setmetatable' without a result: its class */
static void latekey (TR *R, int pc) {
  Instruction i = R->code[pc];
  const TString *key;
  VObj *o;
  int ty, c;
  if (R->inl[pc] || R->cold[pc] || R->nv == 0) return;
  if (GET_OPCODE(i) == OP_CALL && GETARG_C(i) == 1 &&
      builtin(R, pc, 1) == MO_SETMT)
    (void)specval(R, pc + 1, GETARG_A(i), 0, &ty);  /* (notes it) */
  if (GET_OPCODE(i) != OP_SETFIELD) return;
  c = GETARG_C(i);
  if (GETARG_k(i) && ttisnil(&KT(R, pc)[c])) return;
  key = tsvalue(&KT(R, pc)[GETARG_B(i)]);
  if (strncmp(getshrstr(key), "__", 2) != 0 &&
      (o = vguess(R, specval(R, pc, GETARG_A(i), 0, &ty))) != NULL)
    (void)newkey(o, key, 0, pc, GETARG_k(i) ? -1 - c : c);
}

/* forget the objects from 'nv' on, and the keys that the code from 'vn' on sets */
static void vundo (TR *R, int nv, int vn) {
  int k;
  R->nv = nv;
  for (k = 0; k < nv; k++)
    while (R->vo[k].n > 0 && R->vo[k].at[R->vo[k].n - 1] >= vn) R->vo[k].n--;
}

/* the functions of the frames that an exit in context 'c' makes, also one to a
   'return': the slot below each, and with '...' the one below its extra arguments */
static void functions (TR *R, uint64_t *b, int c) {
  for (; c != 0 && !luaJ_mutated("t2.live.func"); c = R->ctx[c].parent)
    if (!R->ctx[c].dup) {
      SETBIT(b, R->ctx[c].off - 1);
      SETBIT(b, FUN0(&R->ctx[c]));  /* (for a return hook) */
    }
}

/* all local variables that are active at 'pc' of context 'c', and those of its
   callers at their calls: the debug library can see them */
static inline void locals (TR *R, uint64_t *b, int c, int pc) {
  for (;;) {
    const Ctx *x = &R->ctx[c];
    const Proto *p = x->p;
    int i, n = 0;
    if (luaJ_mutated("t2.virt.local")) return;
    for (i = 0; i < p->sizelocvars && p->locvars[i].startpc <= pc - x->start; i++)
      if (pc - x->start < p->locvars[i].endpc) { SETBIT(b, x->off + n); n++; }
    for (i = 2; i <= x->va - p->numparams && !luaJ_mutated("t2.varg.live"); i++)
      SETBIT(b, x->off - i);  /* its extra arguments */
    if (c == 0) return;
    pc = x->callpc; c = x->parent;
  }
}

/* and those that a closure may have as an upvalue: in the frames of 'c' and its
   callers, wherever they are */
static void captured (TR *R, uint64_t *b, int c) {
  int i, j;
  if (luaJ_mutated("t2.virt.upval")) return;
  for (;; c = R->ctx[c].parent) {
    const Ctx *x = &R->ctx[c];
    for (i = 0; i < x->p->sizep; i++)
      for (j = 0; j < x->p->p[i]->sizeupvalues; j++)
        if (x->p->p[i]->upvalues[j].instack)
          SETBIT(b, x->off + x->p->p[i]->upvalues[j].idx);
    if (c == 0) return;
  }
}

/* the slots that 'pc' reads: which of A, B, C; or -1: from 'lo' to 'hi' */
static inline int reads (TR *R, int pc, int *lo, int *hi) {
  Instruction i = R->code[pc];
  OpCode op = GET_OPCODE(i);
  int a = GETARG_A(i);
  *lo = a; *hi = R->nf;
  if (R->retto[pc] >= 0) {
    if (op != OP_MOVE) return 0;
    *lo = GETARG_B(i); *hi = *lo + GETARG_C(i);
    return -1;
  }
  if (ISVARG(R, pc)) {
    int to, n;
    *lo = vargs(R, pc, &to, &n); *hi = *lo + hasvargs(R, pc);
    return -1;
  }
  switch (op) {
    case OP_CALL: case OP_TAILCALL: case OP_RETURN: case OP_CONCAT:
      if (op == OP_CONCAT || GETARG_B(i) != 0)
        *hi = a + GETARG_B(i) - (op == OP_RETURN);
      return -1;
    case OP_FORPREP: case OP_FORLOOP: *hi = a + 3; return -1;
    case OP_TFORPREP: case OP_TFORCALL: case OP_TFORLOOP: *hi = a + 4; return -1;
    case OP_SETLIST:
      if (GETARG_vB(i) != 0) *hi = a + 1 + (int)GETARG_vB(i);
      return -1;
    case OP_LOADTRUE:  /* 'assert': its function */
      if (R->open[pc]) { *lo = a - 1; *hi = a; return -1; }
      return 0;
    case OP_CLOSE: return 0;  /* (tier 1 made what is to be closed, in memory;
                                 for upvalues see 'captured') */
    case OP_TBC: return -1;
    case OP_CLOSURE: case OP_GETVARG: case OP_VARARG: *lo = 0; return -1;
    case OP_RETURN0: return 0;
    default: return regargs(i) & ~(testAMode(op) ? 1 : 0);
  }
}

/* A virtual table that lives into the next turn of a loop, as in
   'sum = sum + v * k': while its constructor makes the next one it is in use
   still.  So the variable 's', which has it at the head of the loop, gets a
   virtual table of its own, and where the one of 'o' is assigned to it at 'pc'
   that one takes over all fields ('tohome').  All ways to the head of the loop
   then have the same virtual table there */
static int homeof (TR *R, int s) {
  int k;
  for (k = 0; k < R->nv && R->vo[k].home != s; k++) ;
  return (k < R->nv && R->vo[k].f != 0) ? k : -1;
}

static void newhome (TR *R, const VObj *o, int pc, int s) {
  const Ctx *c = CT(R, pc);
  int q, t, end = c->start + c->n;
  if (R->nv == VMAX || homeof(R, s) >= 0 || R->nr + o->n + 1 > 200) return;
  for (q = pc; q < end; q++) {
    OpCode op = GET_OPCODE(R->code[q]);
    if (!inr(R, q) || R->retto[q] >= 0 ||
        (op != OP_JMP && op != OP_FORLOOP && op != OP_TFORLOOP)) continue;
    t = tgt(R, q, JIT_HOLE_TARGET);
    if (t <= pc && inr(R, t) && islocal(R, t, s)) {
      VObj *h = &R->vo[R->nv++];
      *h = *o;
      h->home = s; h->f = R->nr; R->nr += o->n + 1;
      return;
    }
  }
}

/* may the table 'v' of a constructor become the one of variable 's'?  It must be
   complete, with the same keys; and nobody else may have the last one.  'd': the
   state before.  Returns its number, or -1 */
static int homefor (TR *R, State v, int s, const State *d) {
  int p = homeof(R, s), k = SRC(v), j;
  const VObj *o, *h;
  if (p < 0 || !ISVT(v)) return -1;
  o = &R->vo[k]; h = &R->vo[p];
  if (o->home || VTCOUNT(v) != o->n || o->n != h->n ||
      o->na != h->na || o->nh != h->nh)
    return -1;
  for (j = 0; j < o->n; j++)
    if (o->key[j] != h->key[j] || (o->key[j] == NULL && o->ikey[j] != h->ikey[j]))
      return -1;
  for (j = 0; j < R->nr; j++)
    if (j != s && ISVTOF(d[j], p) && !luaJ_mutated("t2.home.used")) return -1;
  return p;
}

/* is slot 's' a field of such a table? */
static int homefield (TR *R, int s) {
  int k;
  for (k = 0; s >= R->nf && k < R->nv; k++)
    if (R->vo[k].home && s >= R->vo[k].f && s < VMETA(&R->vo[k])) return 1;
  return 0;
}

/* slot 'a' got a value */
static int tohome (TR *R, int a) {
  State v = R->cur[a];
  int p = R->nv > 0 ? homefor(R, v, a, R->cur) : -1, k = SRC(v), j, s;
  if (p < 0) return 1;
  j = R->vo[p].f; s = R->vo[k].f;
  if (!killslots(R, j, j + R->vo[k].n + 1)) return 0;
  for (; s < VMETA(&R->vo[k]) + ((v & VT_META) != 0); s++, j++)
    if (!copyslot(R, j, s)) return 0;
  for (s = 0; s < R->nr; s++)
    if (ISVTOF(R->cur[s], k)) R->cur[s] = (v & ~VT(0xff)) | VT(p);
  return 1;
}

/* does the virtual table 'o' surely escape: is its first use after the constructor,
   before any branch, one that needs a table?  ('vlosers' finds these too, but after
   the whole analysis.)  'home': a table for its home on the way ('newhome') */
static int escapes (TR *R, const VObj *o, int home) {
  int s = GETARG_A(R->code[o->pc]), q = o->pc + 2, n, s0 = s;
  for (n = 0; n < 60 && inr(R, q); n++) {
    Instruction i = R->code[q];
    OpCode op = GET_OPCODE(i);
    int a = GETARG_A(i), lo, hi, m, next = tgt(R, q, JIT_HOLE_CONT), was = s;
    if (R->retto[q] >= 0) {
      if (op != OP_MOVE || s != GETARG_B(i)) return 0;
      if (home) newhome(R, o, CT(R, q)->callpc, a);
      s = a; q = R->retto[q]; continue;
    }
    if (R->cold[q]) return 0;
    m = reads(R, q, &lo, &hi);
    if (op == OP_CALL && builtin(R, q, 0) == MO_SETMT && s == a + 1)
      s = GETARG_C(i) == 1 ? s0 : a;
    else if (op == OP_CALL && ISTYPEF(builtin(R, q, 0))) ;
    else if (op == OP_SETLIST && s == a) ;  /* (its own) */
    else if (op == OP_MOVE && GETARG_B(i) == s) {  /* (goes on in that one) */
      if (home) newhome(R, o, q, a);
      s0 = s; s = a;
    }
    else if (m < 0 ? (s >= lo && s < hi) : ((m & 4) && GETARG_C(i) == s) ||
             ((m & 1) && a == s && op != OP_SETFIELD && op != OP_SETI))
      return op == OP_SETFIELD || op == OP_SETI || op == OP_SETLIST ? !invctor(R, q) :
             op == OP_CALL || op == OP_TAILCALL ? !R->inl[q] :
             op == OP_RETURN || op == OP_RETURN1 ||
             op == OP_SETTABLE || op == OP_SETTABUP || op == OP_SETUPVAL;
    if (op == OP_JMP) next = tgt(R, q, JIT_HOLE_TARGET);
    else if (testTMode(op) || op == OP_FORLOOP || op == OP_FORPREP ||
             op == OP_TFORPREP || op == OP_TFORCALL || op == OP_TFORLOOP ||
             op == OP_LFALSESKIP) return 0;
    wrslots(R, q, &lo, &hi);
    if (next <= q || (s == was && s >= lo && s < hi)) return 0;  /* (or it is gone) */
    q = next;
  }
  return 0;
}

/* (MARK) virtual tables that get real on an edge to 'pc' with the state 'd' */
static void vedge (TR *R, const State *d, int pc) {
  unsigned w = R->weight[pc - R->h];
  uint32_t seen = 0;
  int s;
  if (w > R->w) w = R->w;
  for (s = 0; s < R->nr; s++) {
    int v = R->cur[s];
    if (!ISVT(v) || ISVTOF(d[s], SRC(v)) || (seen >> SRC(v) & 1)) continue;
    seen |= 1u << SRC(v);
    R->vo[SRC(v)].loss += VLOSS(v) * w;
  }
}

/* test builds with LUA_JIT_VIRTUAL=1: all tables that can be virtual are, also
   where it does not pay, so that much more of them get real late */
#if defined(LUAJ_T2CHECK) || defined(LUAJ_MUTATE)
static int virtall (void) {
  static int all = -1;
  if (all < 0) all = (getenv("LUA_JIT_VIRTUAL") != NULL);
  return all;
}
#else
#define virtall()	0
#endif

/* the bit for table 'k' in JitT2Ref.created */
static uint64_t vbit (TR *R, int k) {
  int x = R->ctxof[R->vo[k].pc];
  unsigned h = (unsigned)(R->vo[k].pc - R->ctx[x].start);
  for (; x != 0; x = R->ctx[x].parent)  /* the function, and where it is called */
    h = 31 * h + (unsigned)(7 * R->ctx[x].p->linedefined + R->ctx[x].callpc -
                            R->ctx[R->ctx[x].parent].start);
  return (uint64_t)1 << (h % 61);
}

/* (after MARK) are there virtual tables that get real for the most part?  These
   are created, also in the versions to come */
static int vlosers (TR *R) {
  int k, any = 0, left = 0;
  for (k = 0; k < R->nv; k++) {
    VObj *o = &R->vo[k];
    if (o->f == 0) continue;
    if (2 * o->gain < 3 * o->loss && !virtall()) {
      o->f = 0; any = 1;
      if (!o->home) R->r->created |= vbit(R, k);
    }
    else left = 1;
  }
  if (any) for (k = 0; k < R->nv; k++) R->vo[k].gain = R->vo[k].loss = 0;
  if (!left) { R->nv = 0; if (any) R->nr = R->nf + R->nroom; }
  return any;
}

/* the slots of their fields, behind those of all frames (and a few more: a C
   function's result, 'lowmath') */
static void vslots (TR *R) {
  int k, n, any = 0;
  R->nf = R->nr;
  if (R->nv == 0) return;
  R->nr += NTOP;
  for (k = 0; k < R->nv; k++) {
    VObj *o = &R->vo[k];
    if (R->nr + o->n + 1 > 200 || o->n == 0 || (!virtall() && (escapes(R, o, 0) ||
        (R->r->created & vbit(R, k)) != 0))) { o->f = 0; continue; }
    o->f = R->nr; R->nr += o->n + 1; any = 1;
  }
  R->nguess = n = R->nv;
  for (k = 0; k < n; k++)
    if (R->vo[k].f != 0) (void)escapes(R, &R->vo[k], 1);
  if (!any) { R->nv = 0; R->nr = R->nf; }
}

/* may a variable to be closed be active at instruction 'pc'?  (A '__close' that a
   'return' there calls can look at the local variables) */
static int closes (const Proto *p, int pc) {
  int q;
  for (q = 0; q < pc; q++) {
    OpCode op = GET_OPCODE(p->code[q]);
    if (op == OP_TBC || (op == OP_TFORPREP &&
                         q + 1 + GETARG_Bx(p->code[q]) >= pc)) return 1;
  }
  return 0;
}

/* liveness of slots ('live'), backward on pcs: also in code that the region
   leaves before.  Where it may be left for good all are */
static int liveness (TR *R) {
  int pc, j, k, w, changed, t[MAXFNS], any = (R->nv > 0);
  uint64_t all[4] = {0, 0, 0, 0}, cap[4] = {0, 0, 0, 0};
  int capof = -1;  /* 'captured' of this context is in 'cap' */
  unsigned char turn = 0, *chg = (unsigned char *)tmem(R, (size_t)R->nb);
  for (pc = R->h; pc < R->vn && !any; pc = NEXT(R, pc))
    any = inr(R, pc) && GET_OPCODE(R->code[pc]) == OP_CALL && !R->inl[pc] &&
          typesite(R, pc);
  R->anyvirt = any;
  for (R->stripped = 0, j = 0; j < R->nctx; j++)
    R->stripped |= R->ctx[j].p->sizelineinfo == 0 && !luaJ_mutated("t2.live.strip");
  R->live = (uint64_t *)tmem(R, (size_t)R->nb * 4 * sizeof(uint64_t));
  R->vsave = (State *)tmem(R, 256 * sizeof(State));
  if (!R->live || !R->vsave || !chg) return 0;
  for (j = 0; j < R->nf; j++) SETBIT(all, j);
  do {
    changed = 0; if (turn < 250) turn++;
    for (pc = PREV(R, R->vn); pc >= R->h; pc = PREV(R, pc)) {
      uint64_t b[4] = {0, 0, 0, 0}, *o = LV(R, pc);
      Instruction i = R->code[pc];
      OpCode op = GET_OPCODE(i);
      int a = GETARG_A(i), lo, hi, m;
      int isret = (op >= OP_RETURN && op <= OP_RETURN1 &&
                   (!closes(CT(R, pc)->p, pc - CT(R, pc)->start) ||
                    luaJ_mutated("t2.live.close")));
      unsigned char cold, pred;
      if (!inr(R, pc)) continue;
      cold = R->cold[pc]; pred = R->pred[pc];
      R->cold[pc] = R->pred[pc] = 0;
      k = succs(R, pc, t);
      R->cold[pc] = cold; R->pred[pc] = pred;
      if (!news(R, chg, turn, t, k)) continue;
      if (k == 0 && !isret) memcpy(b, all, sizeof(b));
      if (k == 0 && isret && !luaJ_mutated("t2.live.ret"))
        for (j = 0; j < CT(R, pc)->off; j++) SETBIT(b, j);  /* (an inlined function
                            returns outside of the region: its callers go on) */
      for (j = 0; j < k; j++) {
        uint64_t after[4] = {0, 0, 0, 0};
        if (inr(R, t[j])) memcpy(after, LV(R, t[j]), sizeof(after));
        else if (R->ctx[0].p->sizelocvars == 0) memcpy(after, all, sizeof(after));
        else locals(R, after, 0, t[j]);  /* (after a loop: a new statement) */
        if (op == OP_TESTSET && t[j] != pc + 2) CLRBIT(after, a);
        for (w = 0; w < 4; w++)
          b[w] |= after[w];
      }
      if (testAMode(op) && op != OP_TESTSET && op != OP_FORLOOP &&
          op != OP_FORPREP && op != OP_TFORCALL && op != OP_TFORLOOP &&
          !R->inl[pc] && !(op == OP_CALL && GETARG_C(i) <= 1)) {
        wrslots(R, pc, &lo, &hi);
        if (op == OP_CALL) hi = lo + GETARG_C(i) - 1;
        for (j = lo; j < hi && j < R->nf; j++) CLRBIT(b, j);
      }
      m = reads(R, pc, &lo, &hi);
      if (m < 0) {
        for (j = lo; j < hi && j < R->nf; j++) SETBIT(b, j);
      }
      else {
        if (m & 1) SETBIT(b, a);
        if (m & 2) SETBIT(b, getarg(i, POS_B, SIZE_B));
        if (m & 4) SETBIT(b, getarg(i, POS_C, SIZE_C));
      }
      if (op == OP_CALL && !luaJ_mutated("t2.live.call"))
        for (j = CT(R, pc)->off; j < a; j++) SETBIT(b, j);  /* (a collection there
                                      marks them, as in 'local q = 1, r, f()') */
      if (turn == 1 && R->retto[pc] < 0 && !isret &&  /* (they stay in 'o') */
          pc - CT(R, pc)->start < CT(R, pc)->n) locals(R, b, R->ctxof[pc], pc);
      functions(R, b, R->ctxof[pc]);
      for (j = R->ctxof[pc]; j != 0; j = R->ctx[j].parent)
        if (R->ctx[j].pcall && !luaJ_mutated("t2.live.pcall"))
          for (w = 0; w < R->ctx[j].off; w++) SETBIT(b, w);  /* (after an error
                                             the caller of 'pcall' goes on) */
      for (j = CT(R, pc)->off + CT(R, pc)->p->maxstacksize + CT(R, pc)->va;
           j < R->nf; j++) CLRBIT(b, j);  /* (above its frame) */
      if (capof != R->ctxof[pc]) {
        memset(cap, 0, sizeof(cap));
        captured(R, cap, capof = R->ctxof[pc]);
      }
      for (w = 0; w < 4; w++) b[w] |= cap[w];
      if (R->inl[pc] && ((op == OP_CALL && !R->ctx[R->inl[pc]].cm) || op == OP_CONCAT))
        for (j = a + GETARG_B(i); j < R->nf; j++) CLRBIT(b, j);  /* (they get nil,
                                      or what '__concat' is called with) */
      for (w = 0; w < 4; w++) if (b[w] & ~o[w]) { o[w] |= b[w]; CHANGED(); }
    }
  } while (changed);
  for (pc = R->h; pc < R->vn; pc = NEXT(R, pc))  /* (nobody asks for a type
                                                    of others) */
    for (j = 0; inr(R, pc) && j < R->nf; j++) {
      uint64_t x;
      if ((j & 7) == 0 && (memcpy(&x, &AIN(R, pc)[j], 8), x == 0)) j += 7;
      else if (!BIT(LV(R, pc), j)) AIN(R, pc)[j] = 0;
    }
  return 1;
}

/* forget the fields of virtual tables that no slot has, by the states 'd' */
static int vfree (TR *R, State *d, Facts *facts) {
  int s, k, j, again, any = 0;
  if (!hasvirt(R, d)) return 0;
  do {
    uint32_t held = 0;
    uint64_t used[4] = {0, 0, 0, 0};
    again = 0;
    for (s = 0; s < R->nr; s++) {
      if (ISVT(d[s])) held |= 1u << SRC(d[s]);
      else if (d[s] & PENDING) SETBIT(used, SRC(d[s]));
    }
    for (k = 0; k < R->nv; k++) {
      const VObj *o = &R->vo[k];
      if (o->f == 0 || (held >> k & 1)) continue;
      for (j = o->f; j <= VMETA(o); j++) {
        if (d[j] == 0 || BIT(used, j)) continue;
        again |= (d[j] & (ST_VIRT | PENDING)) != 0;
        d[j] = 0; facts[j] = 0; any = 1;
      }
    }
  } while (again);
  return any;
}

/* and what is in slots that nobody reads from 'pc' on (-1: any may be), if it is
   not in memory yet: it need not get there */
static inline void vdrop (TR *R, int pc) {
  int s, k;
  if (pc >= 0 && inr(R, pc) && pc - CT(R, pc)->start < CT(R, pc)->n) {
    const uint64_t *lv = LV(R, pc);
    uint64_t used[4];
    memcpy(used, lv, sizeof(used));
    for (s = anycopy(R) ? 0 : R->nr; s < R->nr; s++)  /* (they need their sources) */
      if ((R->cur[s] & PENDING) && !ISVT(R->cur[s]) &&
          (R->stripped || s >= R->nf || BIT(lv, s)) &&
          !luaJ_mutated("t2.live.copy"))
        SETBIT(used, SRC(R->cur[s]));
    for (k = 0; k < R->nf; k += 64) {
      uint64_t u = luaJ_mutated("t2.virt.live") ? 0 : used[k >> 6];
      State *restrict c = R->cur + k, keep = R->stripped ? (State)~0 : 0;
      Facts *restrict f = R->facts + k;
      int n = R->nf - k < 64 ? R->nf - k : 64;
      for (s = 0; s < n; s++) {  /* (without jumps: vectors) */
        uint64_t m = 0 - ((u >> s) & 1);
        c[s] &= (State)m | (ISVT(c[s]) ? 0 : keep);
        f[s] &= m;
      }
    }
  }
  if (hasvirt(R, R->cur)) vfree(R, R->cur, R->facts);
}

/* (ANALYZE) 'merge' for virtual tables: node 'm' had the in-state 'old', and
   has 'd' now.  A table that got real in one slot does in all; and where one is
   not virtual its slots are nothing */
static void vmerge (TR *R, int m, const State *s, const State *old) {
  State *d = IN(R, m);
  int x, again;
  do {
    uint32_t bad = 0;
    for (x = 0; x < R->nr; x++) {
      if (ISVT(s[x]) && !ISVTOF(d[x], SRC(s[x])) &&
          !luaJ_mutated("t2.virt.merge")) bad |= 1u << SRC(s[x]);
      if (ISVT(old[x]) && !ISVTOF(d[x], SRC(old[x]))) bad |= 1u << SRC(old[x]);
    }
    again = 0;
    for (x = 0; bad != 0 && x < R->nr; x++)
      if (ISVT(d[x]) && (bad >> SRC(d[x]) & 1)) { d[x] = 0; again = 1; }
    again |= vfree(R, d, R->nodes[m].facts);
  } while (again);
}

/* how to make table 'k' with 'n' fields */
static VTpl *vtpl (TR *R, int k, int n, int meta) {
  const VObj *o = &R->vo[k];
  int j, id = k << 8 | n << 1 | meta;
  VTpl *d;
  for (d = R->v->tpls; d != NULL; d = d->next) if (d->id == id) return d;
  if ((d = (VTpl *)calloc(1, sizeof(VTpl))) == NULL) {
    (void)fail(R, "out of memory"); return NULL;
  }
  d->next = R->v->tpls; R->v->tpls = d;
  d->id = id; d->na = (unsigned)o->na; d->nh = (unsigned)o->nh; d->n = n;
  d->tpl = tplof(R, o->pc);
  d->top = R->nr; d->mt = meta ? VMETA(o) : 0;
  d->whole = 1;
  for (j = 0; j < n; j++) {
    d->f[j].key = (TString *)(uintptr_t)o->key[j];
    d->f[j].i = o->ikey[j]; d->f[j].slot = o->f + j;
    if (d->tpl != NULL && o->key[j] != NULL) {
      const TValue *v = luaH_Hgetshortstr(cast(Table *, &d->tpl->t), d->f[j].key);
      d->f[j].at = isabstkey(v) ? VNOTPL :
                   (unsigned)((const char *)v - (const char *)d->tpl->t.node);
    }
    else d->f[j].at = VNOTPL;
    d->whole &= (d->f[j].at != VNOTPL);
  }
  return d;
}

/* make virtual table 'k': all registers go to their slots */
static int real (TR *R, int k) {
  const VObj *o = &R->vo[k];
  int s, j, n, it, st = 0, first = -1;
  for (s = R->nr - 1; s >= 0; s--)
    if (ISVTOF(R->cur[s], k)) { first = s; st = R->cur[s]; }
  if (first < 0) return 1;
  n = VTCOUNT(st);
  if (R->mode == M_MARK)  /* (nothing gained by it: 'lowvirt', 'lowsetmt') */
    R->vo[k].loss += VLOSS(st) * R->w;
  for (j = o->f; j < o->f + n; j++)
    if (ISVT(R->cur[j]) && !real(R, SRC(R->cur[j]))) return 0;
  if (!R->inexit &&  /* (before anything changes) */
      !chk(R, JIT_ST_tr_gcdue, 0, newexit(R, EX_T1, R->vpc, 0, 0, 0))) return 0;
  for (s = 0; s < R->ns; s++) {
    if (ISVT(R->cur[s])) continue;
    if (!flush1(R, s)) return 0;
  }
  for (s = 0; s < R->ns; s++)
    if (R->cur[s] & ST_REG) R->cur[s] = (State)noreg(R, s, R->cur[s]);
  if (R->mode == M_EMIT) {
    VTpl *d = vtpl(R, k, n, (st & VT_META) != 0);
    if (d == NULL || (it = slotitem(R, JIT_ST_tr_real, first)) < 0) return 0;
    R->items[it].pc0 = ADDR(d);
    R->made = 1;
  }
  for (s = 0; s < R->nr; s++)
    if (ISVTOF(R->cur[s], k)) {
      R->cur[s] = (State)(s == first ? TY_TAB : COPYOF(first));
      R->facts[s] = 0;
    }
  keyset(R, NULL, 0);  /* (no other code ran) */
  R->cur[ROOM(R)] = 0;
  return 1;
}

/* make those that 'pc' reads */
static int realargs (TR *R, int pc) {
  Instruction i = R->code[pc];
  int s, lo, hi, m = reads(R, pc, &lo, &hi);
#define REAL(s)  \
  if (ISVT(R->cur[s]) && !real(R, SRC(R->cur[s]))) return 0;
  if (m < 0) { for (s = lo; s < hi && s < R->nf; s++) REAL(s) }
  else {
    if (m & 1) REAL(lo)
    if (m & 2) REAL(getarg(i, POS_B, SIZE_B))
    if (m & 4) REAL(getarg(i, POS_C, SIZE_C))
  }
  return 1;
}

/* does table 'k' have table 'x' in a field, or is it that one? */
static int vhas (TR *R, int k, int x) {
  int j;
  if (k == x) return 1;
  for (j = R->vo[k].f; j < R->vo[k].f + R->vo[k].n; j++)
    if (ISVT(R->cur[j]) && vhas(R, SRC(R->cur[j]), x)) return 1;
  return 0;
}

/* the constant 'v' to slot 'a' */
static int setconst (TR *R, int a, const TValue *v) {
  Opnd x;
  Item *t;
  newvalues(R, a, a + 1);
  if (tagtype(v)) { opk(&x, v); return setnum(R, a, &x); }
  if (!defmem(R, a) || !(t = put(R, JIT_ST_tr_setk, a))) return 0;
  t->pc0 = ADDR(v);
  return 1;
}

/* the exit when a virtual table at 'pc' is not what was expected: again and
   again, and the next version makes it */
#define vleave(R,pc)	newguard(R, pc, FB_RUNS)

/* a check that slot 'c', to be a field, is not nil */
static int notnil (TR *R, int pc, int c) {
  int m;
  if ((R->cur[srcof(R, c)] & (ST_VIRT | ST_FNK)) || TYPE(R->cur[srcof(R, c)])) return 1;
  return (m = memof(R, c)) >= 0 && chk(R, JIT_ST_tr_notnil, m, vleave(R, pc));
}

/* a new key in table 'k', which has a metatable: without '__newindex'? */
static int nonewindex (TR *R, int pc, int k) {
  int m, s = VMETA(&R->vo[k]);
  int f = layoutof(R, 0, G(R->L)->tmname[TM_NEWINDEX], LY_NONEW);
  if (hasfact(R, srcof(R, s), f)) return 1;
  if ((m = memof(R, s)) < 0 || !chk(R, JIT_ST_tr_nonew, m, vleave(R, pc))) return 0;
  newfact(R, srcof(R, s), f);
  return 1;
}

/* field 'j' of table 'k' := slot 'c' ('notnil'), or the constant 'v'.  -1: not
   possible */
static int vset (TR *R, int k, int j, int c, const TValue *v) {
  const VObj *o = &R->vo[k];
  int s, n = 0;
  for (s = 0; s < R->nr; s++)
    if (ISVTOF(R->cur[s], k)) { n = R->cur[s]; break; }
  if (j < 0 || j > VTCOUNT(n) || (v != NULL && ttisnil(v))) return -1;
  if (v != NULL) { if (!setconst(R, o->f + j, v)) return 0; }
  else {
    s = srcof(R, c);
    if (ISVT(R->cur[s]) && vhas(R, SRC(R->cur[s]), k) &&
        !luaJ_mutated("t2.virt.cycle")) return -1;
    if (!copyslot(R, o->f + j, c)) return 0;
  }
  if (j == VTCOUNT(n))
    for (s = 0; s < R->nr; s++)
      if (ISVTOF(R->cur[s], k)) R->cur[s] += VT_ONE;
  return 1;
}

/* the metatable that virtual table 'k' had when it was seen, or NULL */
static const Table *vclass (TR *R, int k) {
  int m = 0;
  while (R->vo[m].pc != R->vo[k].pc) m++;  /* (a variable's: that of its values) */
  return R->vo[m].t.metatable;
}

/* a method of virtual table 'k': the key is in the '__index' of its metatable */
static int vself (TR *R, int pc, int k) {
  Instruction i = R->code[pc];
  const TString *key = tsvalue(&KT(R, pc)[GETARG_C(i)]);
  const Table *mt = vclass(R, k);
  int a = GETARG_A(i);
  const TValue *v;
  uint32_t n1, n2;
  if (mt == NULL || findfb(R, pc, a, FB_RUNS) != NULL ||
      (n1 = mmnodeof(mt, G(R->L)->tmname[TM_INDEX], &v)) == 0 || !ttistable(v) ||
      (n2 = mmnodeof(hvalue(v), key, &v)) == 0) return -1;
  if (!ttisLclosure(v) || !(AOUT(R, pc)[a] & W_FUN) || findfb(R, pc, a, 0) != NULL ||
      findfb(R, pc, a, FB_FN) != NULL || findfb(R, pc, a, FB_MT) != NULL) return -1;
  VGAIN(k, 2)
  return mtleads(R, pc, VMETA(&R->vo[k]), 0, mt, key, clLvalue(v), n1, n2) &&
         setmethod(R, pc, clLvalue(v)) && fall(R, pc + 1);
}

/* setmetatable(t, mt) of a table without one */
static int lowsetmt (TR *R, int pc) {
  Instruction i = R->code[pc];
  int a = GETARG_A(i), v = R->cur[srcof(R, a + 1)], k = SRC(v), m, s;
  Ref w = vleave(R, pc);
  int virt = ISVT(v) && !(v & VT_META);
  if (!virt && ISVT(v)) { if (!real(R, k)) return 0; w = vleave(R, pc); }
  if (ISVT(R->cur[srcof(R, a + 2)])) {  /* (a table of its own as metatable) */
    if (!real(R, SRC(R->cur[srcof(R, a + 2)]))) return 0;
    v = R->cur[srcof(R, a + 1)]; virt = ISVT(v) != 0; w = vleave(R, pc);
  }
  if (!chkcfn(R, a, R->fns[MO_SETMT], w) ||
      !builtinroom(R, pc, CALLTOP(R, pc)) || (m = memof(R, a + 2)) < 0) return 0;
  if (virt) {
    int ty;
    const TValue *mt = specval(R, pc, a + 2, 0, &ty);
    if (mt != NULL && ttistable(mt)) {
      R->vo[k].t.metatable = hvalue(mt);  /* (for 'vself') */
      /* (sets the bits that tr_mtok wants) */
      (void)(gfasttm(G(R->L), hvalue(mt), TM_GC) ||
             gfasttm(G(R->L), hvalue(mt), TM_MODE) ||
             gfasttm(G(R->L), hvalue(mt), TM_NEWINDEX));
    }
    s = layoutof(R, 0, G(R->L)->tmname[TM_GC], LY_NONEW);
    if (!hasfact(R, srcof(R, a + 2), s)) {
      if (!chk(R, JIT_ST_tr_mtok, m, w)) return 0;
      newfact(R, srcof(R, a + 2), s);
    }
    VGAIN(k, 6)
    if (!copyslot(R, VMETA(&R->vo[k]), a + 2)) return 0;
    for (s = 0; s < R->nr; s++)
      if (ISVTOF(R->cur[s], k)) R->cur[s] |= VT_META;
    if (GETARG_C(i) == 2 && !copyslot(R, a, a + 1)) return 0;
  }
  else {
    if (!flush1(R, a + 1) || !flush1(R, a + 2) || !killcopies(R, a) ||
        !chk(R, JIT_ST_tr_setmt, a, w)) return 0;
    keyset(R, NULL, 0);
    R->cur[a] = 0;
  }
  return settop(R, pc, a + 1) && fall(R, pc + 1);
}

/* the way that a test at 'pc' goes when its condition is 'c' */
static int wayof (TR *R, int pc, int c) {
  return c == GETARG_k(R->code[pc]) ? tgt(R, pc, JIT_HOLE_TARGET) : pc + 2;
}

/* where the TEST at 'pc', or the EQK with a constant of another type or with a
   known string, goes by what is known of the slot; 0: not known, or the way that
   is cut off */
static int onlyway (TR *R, int pc) {
  Instruction i = R->code[pc];
  int s, v, ty, is, t, no = R->pred[pc];
  int set = GET_OPCODE(i) == OP_TESTSET;
  int c = set || GET_OPCODE(i) == OP_TEST;  /* (a number or table is not false) */
  const TValue *k;
  if (!c && GET_OPCODE(i) != OP_EQK) return 0;
  s = srcof(R, set ? GETARG_B(i) : GETARG_A(i)); v = R->cur[s];
  ty = TYPE(v);
  if (c && (v & ST_FNK) && R->fnkst[SRC(v)] == JIT_ST_tr_setk) ty = TY_TAB;
  k = c ? NULL : &KT(R, pc)[GETARG_B(i)];
  if (ISVT(v)) ty = TY_TAB;
  is = factof(R, s, LY_IS);
  if (is < MAXFACTS)
    c = c || (iscollectable(k) && gcvalue(k) == (const GCObject *)R->layout[is].key &&
              !luaJ_mutated("t2.way.str"));
  else if (c ? !ty && !luaJ_mutated("t2.way.test") :
      (!ty && !luaJ_mutated("t2.way.eq")) || (ty != TY_TAB && ttisnumber(k) &&
      !luaJ_mutated("t2.way.num"))) return 0;
  t = wayof(R, pc, c);
  return (no && (t == pc + 2) == (no == 2)) ? 0 : t;
}

/* 'type(x) == "name"' or 'math.type(x) == "name"', the call at 'pc' and the
   test after it, whose result nobody else uses: one test of x's tag, or none
   when its type is known */
static int lowtype (TR *R, int pc) {
  int a = GETARG_A(R->code[pc]), v = R->cur[srcof(R, a + 1)], is = -1, m, k;
  int ty = typesite(R, pc) - 1, cut = R->pred[pc + 1], to[2];
  Ref w, rr;
  Item *t;
  int mt = ty >= ISMTYPE;
  if (ISVT(v)) is = (ty == LUA_TTABLE);
  else if (v & ST_SUM) is = (ty == LUA_TNUMBER || ty == ISMTYPE + LUA_VNUMINT);
  else if (mt && TYPE(v))
    is = (ty == ISMTYPE + (TYPE(v) == TY_FLT ? LUA_VNUMFLT : LUA_VNUMINT) &&
          TYPE(v) != TY_TAB);
  else if (TYPE(v)) is = (ty == (TYPE(v) == TY_TAB ? LUA_TTABLE : LUA_TNUMBER));
  to[0] = wayof(R, pc + 1, 0); to[1] = wayof(R, pc + 1, 1);
  if (cut) cut = (to[1] == pc + 3) == (cut == 1) ? 1 : 2;  /* (way 0, way 1) */
  if (!chkcall(R, pc, pc, R->fns[mt ? MO_MTYPE : MO_TYPE], &w) ||
      (m = memof(R, a + 1)) < 0 || !defmem(R, a)) return 0;
  newvalues(R, a, a + 1);
  if (is < 0) {  /* TARGET: the way that is cut off, or that of no */
    k = (cut == 2);
    if (cut) rr = newexit(R, EX_GUARD, to[k], pc, a, FB_NODE);
    else if (!branch(R, to[0], to[0] <= pc, &rr)) return 0;
    if (!(t = put(R, k ? JIT_ST_tr_typeisnt : JIT_ST_tr_typeis, m))) return 0;
    t->a = (uint32_t)(ty & (ISMTYPE - 1)); t->ko = mt ? 0x3f : 0x0f;
    t->target = rr;
    t->cont = ref(K_ITEM, R->nitems);
    is = !k;
  }
  else if (cut == is + 1)
    return R->mode != M_EMIT ||
           jump(R, newexit(R, EX_GUARD, to[is], pc, a, FB_NODE));
  return to[is] <= pc ? jumpback(R, to[is]) : fall(R, to[is]);
}

/* 'pc' with a virtual table; -1: nothing of that kind */
static int lowvirt (TR *R, int pc) {
  Instruction i = R->code[pc];
  OpCode op = GET_OPCODE(i);
  int a = GETARG_A(i), b = getarg(i, POS_B, SIZE_B), c = getarg(i, POS_C, SIZE_C);
  int k, j, r = -1;
  if (op == OP_NEWTABLE && (k = vsite(R, pc)) >= 0) {
    const VObj *o = &R->vo[k];
    if (!luaJ_mutated("t2.virt.again") && !real(R, k))
      return 0;  /* (that of the last turn is in use still) */
    if (!R->cur[ROOM(R)] && !room(R, 0)) return 0;
    VGAIN(k, 10)
    if (!killslots(R, o->f, VMETA(o) + 1) || !defmem(R, a)) return 0;
    newvalues(R, o->f, VMETA(o) + 1); newvalues(R, a, a + 1);
    for (j = o->f; j <= VMETA(o); j++) R->cur[j] = 0;
    R->cur[a] = VT(k);
    return fall(R, pc + 2);
  }
  if (R->retto[pc] >= 0 || op == OP_MOVE || R->inl[pc] || ISVARG(R, pc)) return -1;
  if (R->nv == 0) return -1;
  if ((op == OP_SETFIELD || op == OP_SETI || op == OP_SETLIST) &&
      ISVT(R->cur[a])) {
    VObj *o = &R->vo[k = SRC(R->cur[a])];
    if (findfb(R, pc, a, FB_RUNS) != NULL) return -1;
    if (op == OP_SETLIST) {
      int n = (int)GETARG_vB(i);
      if (n == 0 || GETARG_vC(i) != 0 || TESTARG_k(i)) return -1;
      /* (all checks first: tier 1 starts again) */
      for (j = 1; j <= n; j++)
        if (vfield(o, NULL, j) != VTCOUNT(R->cur[a]) + j - 1) return -1;
      for (j = 1; j <= n; j++) {
        int s = srcof(R, a + j);
        if (ISVT(R->cur[s]) ? vhas(R, SRC(R->cur[s]), k) : 0) return -1;
      }
      for (j = 1; j <= n; j++) if (!notnil(R, pc, a + j)) return 0;
      for (j = 1; j <= n; j++)
        if (vset(R, k, vfield(o, NULL, j), a + j, NULL) != 1) return 0;
    }
    else {
      j = op == OP_SETI ? vfield(o, NULL, b)
                        : vfield(o, tsvalue(&KT(R, pc)[b]), 0);
      if (j < 0 || j > VTCOUNT(R->cur[a])) return -1;
      if (!GETARG_k(i) && !notnil(R, pc, c)) return 0;
      if (j == VTCOUNT(R->cur[a]) && (R->cur[a] & VT_META) &&
          !luaJ_mutated("t2.virt.newindex") && !nonewindex(R, pc, k)) return 0;
      r = vset(R, k, j, c, GETARG_k(i) ? &KT(R, pc)[c] : NULL);
      if (r != 1) return r;
    }
    VGAIN(k, 2)
    return fall(R, pc + 1);
  }
  if ((op == OP_GETFIELD || op == OP_GETI || op == OP_SELF) && ISVT(R->cur[b])) {
    int v = R->cur[b];
    k = SRC(v);
    j = op == OP_GETI ? vfield(&R->vo[k], NULL, c)
                      : vfield(&R->vo[k], tsvalue(&KT(R, pc)[c]), 0);
    if (j >= VTCOUNT(v)) j = -1;
    if (op == OP_SELF) return (j < 0 && (v & VT_META)) ? vself(R, pc, k) : -1;
    if (j < 0 && ((v & VT_META) != 0) != luaJ_mutated("t2.virt.absent")) return -1;
    VGAIN(k, 2)
    if (j < 0) return setnil(R, a) && fall(R, pc + 1);  /* (it has no such key) */
    return lowmove(R, pc, a, R->vo[k].f + j);
  }
  return -1;
}
