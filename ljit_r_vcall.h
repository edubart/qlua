/*
** $Id: ljit_r_vcall.h $
** Copy-and-patch JIT, tier 2: calls in the value compiler (included by
** ljit_r_val.h)
** See Copyright Notice in lua.h
**
** A call of a Lua function that is known is inlined: 'vbuild' goes on in its code,
** in a frame ('VFrame') whose slots lie in that of the caller, as they do when it is
** called.  So arguments are where they are needed, and a return only gives names to
** its values and goes on after the call, where the ways meet.  An exit inside of it
** makes the frames ('vpush').  That the function is the expected one is a check like
** others: before a loop, if it is the same in all turns.
*/

#define VMAXDEPTH	4	/* (tr_room_4) */

/* does the function of the frame begin at 'pc' with a test of a constant, or return
   one to a test?  Then ways to it need not meet there */
static int vknown (const VC *V, int pc) {
  const VFrame *F = VF, *P = &V->fr[F->parent];
  Instruction i = F->code[pc], c = P->code[F->callpc], t = P->code[F->callpc + 1];
  VR r;
  if (GET_OPCODE(i) != OP_RETURN1) return 0;
  r = V->st.s[F->off + GETARG_A(i)];
  if (ISITER(c)) return r < VDEAD && !(r & VLAZY) && VI(r)->ty == TY_NIL;
  if (GETARG_C(c) != 2 || GET_OPCODE(t) != OP_TEST || GETARG_A(t) != GETARG_A(c)) return 0;
  return r < VDEAD && !(r & VLAZY) && r != 0 && ISK(r) && vtruth(V, r) >= 0;
}

/* where a way to 'pc' really goes: over tests whose result is known */
static int vthread (VC *V, int pc) {
  const VFrame *F = VF;
  if (pc <= F->sc->e && GET_OPCODE(F->code[pc]) == OP_TFORLOOP) {
    VR r = V->st.s[F->off + GETARG_A(F->code[pc]) + 3];
    return pc + (r < VDEAD && !(r & VLAZY) && VI(r)->ty == TY_NIL);
  }
  while (pc >= F->sc->h && pc < F->sc->e && GET_OPCODE(F->code[pc]) == OP_TEST &&
         F->sc->lend[pc - F->sc->h] == 0) {
    Instruction i = F->code[pc];
    VR r = V->st.s[F->off + GETARG_A(i)];
    int to = pc + 2;
    if (r == 0 || (r & VLAZY) || !ISK(r)) break;
    if (vtruth(V, r) == GETARG_k(i)) to += GETARG_sJ(F->code[pc + 1]);
    if (to <= pc) break;
    pc = to;
  }
  return pc;
}

/* the closure to which the metatable 'mt' leads by 'key', over one '__index' or two;
   'n': the nodes on the way */
static const TValue *vmethodof (VC *V, const Table *mt, const TString *key, uint32_t *n) {
  const TValue *o = NULL;
  int d;
  for (d = 0; d < 2 && o == NULL && mt != NULL; d++) {
    o = nodeof(mt, G(V->R->L)->tmname[TM_INDEX], &n[d]);
    if (o == NULL || !ttistable(o)) return NULL;
    mt = hvalue(o)->metatable; o = nodeof(hvalue(o), key, &n[2]);
  }
  if (d < 2) n[1] = 0;
  return (o != NULL && ttisLclosure(o)) ? o : NULL;
}

/* the function 'key' of table 't': in it, or by its metatable.  That a layout has no
   such key is known here */
static VR vmethod (VC *V, VR t, const TString *key) {
  const Table *h;
  const TValue *o;
  uint32_t n[3];
  int id;
  VR r, f;
  if (!ISTAB(t)) return 1;
  h = (const Table *)V->ex[t];
  if (h == NULL || nodeof(h, key, n) != NULL) return vnamed(V, t, key, 0);
  if ((id = luaJ_givelid(V->R->L, (Table *)V->ex[t])) == 0 ||
      luaJ_lidlacks(V->R->L, h, key) != id ||  /* (it may be there with nil) */
      (o = vmethodof(V, h->metatable, key, n)) == NULL)
    return (VR)!fail(V->R, "v:method");
  f = vkint(V, (lua_Integer)(uintptr_t)clLvalue(o));
  WORLD(VO_LID, 0, t, 0, id);
  V->floor = V->at;
  r = vkint(V, (lua_Integer)(uintptr_t)h->metatable);
  PURE(VO_IS, TY_INT, WORLD(VO_PTR, TY_INT, t, 0, (int)offsetof(Table, metatable)), r, 0);
  V->floor = V->at;
  vemit(V, VO_LEADS, 0, r, vkint(V, (lua_Integer)(uintptr_t)key), f, 0, VK_WORLD);
  V->floor = V->at;
  r = PURE(VO_FUN, TY_FN, f, 0, 0);
  V->floor = 0;
  V->ex[r] = clLvalue(o);
  return r;
}

/* (code) */
static Item *vleads (VC *V, const VIns *i) {
  TR *R = V->R;
  const LClosure *cl = (const LClosure *)(uintptr_t)KINT(i->c);
  const Table *mt = (const Table *)(uintptr_t)KINT(i->a);
  uint64_t k[4] = {ADDR(cl->p), ADDR(G(R->L)->tmname[TM_INDEX]), 0, 0};
  uint32_t n[3];
  Item *t;
  k[2] = ADDR(mt); k[3] = seenat(R);
  vmethodof(V, mt, (const TString *)(uintptr_t)KINT(i->b), n);
  if (!(t = item(R, n[1] ? JIT_ST_tr_leadsto2 : JIT_ST_tr_leadsto1))) return NULL;
  bakenode(t, 1, n[0]); bakenode(t, 0, n[1]); bakenode(t, 2, n[2]);
  t->pc0 = (uint64_t)KINT(i->b); t->pc1 = ADDR(cl);
  return (t->kc = poolk(R, k, 4)) >= 0 ? t : NULL;
}

/* A global or a field of an upvalue, at 'pc', that was never read, though its
   function has been running: the region leaves there instead of having what
   follows (2: it reads 'error' to call it, which is no failure) */
static int vnever (VC *V, int pc) {
  lua_State *L = V->R->L;
  const VFrame *F = VF;
  const Proto *p = F->sc->p;
  Instruction i = F->code[pc], up = pc > 0 ? F->code[pc - 1] : 0;
  OpCode op = GET_OPCODE(i);
  const TValue *o;
  int k;
  if (op == OP_GETUPVAL || op == OP_GETTABUP) up = i;
  else if (op != OP_GETFIELD || pc == 0 || GET_OPCODE(up) != OP_GETUPVAL ||
           GETARG_A(up) != GETARG_B(i)) return 0;
  o = F->cl->upvals[GETARG_B(up)]->v.p;
  if (op != OP_GETUPVAL) {
    if (!ttistable(o)) return 0;
    o = luaH_Hgetshortstr(hvalue(o), tsvalue(&p->k[GETARG_C(i)]));
  }
  if (ttislcf(o) && fvalue(o) == luaJ_error && called(p, pc)) return 2;
  if (op == OP_GETUPVAL || isempty(o) || sitecache(L, p, pc, 0) != 0) return 0;
  if (luaJ_threshold(L, 0) > 1 && (V->f == 0 || luaJ_t2_ran(L, p))) return 1;
  for (k = 0; k < p->sizecode; k++) {
    op = GET_OPCODE(p->code[k]);
    if ((op == OP_GETTABUP || op == OP_GETFIELD || op == OP_SELF) &&
        sitecache(L, p, k, 0) != 0) return 1;
  }
  return 0;
}

/* the slots of the frame from 'to' on begin to be used */
static int vtop (VC *V, int to) {
  if (to > VNAMES - 4) return fail(V->R, "v:frames");
  if (to > V->top) V->top = to;
  return 1;
}

/* there is nothing to be closed from register 'a' on */
static int vclosed (VC *V, int a) {
  WORLD(VO_NOOPEN, 0, 0, 0, VF->off + a);
  return V->R->why == NULL;
}

/* the extra argument 'n' of an inlined function */
static VR vextra (VC *V, lua_Integer n) {
  const VFrame *F = VF;
  int extra = F->va - 1 - F->sc->p->numparams;
  return l_castS2U(n) - 1u < (lua_Unsigned)extra ? RDS(F->off - 2 - extra + (int)n)
                                                : vkbits(V, TY_NIL, 0);
}

/* OP_VARARG in an inlined function */
static int vvarargs (VC *V, Instruction i) {
  const VFrame *F = VF;
  int k, to = F->off + GETARG_A(i), n = GETARG_C(i) - 1;
  if (F->va == 0) return fail(V->R, "v:vararg");
  if (n < 0) {
    n = F->va - 1 - F->sc->p->numparams;
    if (!vtop(V, to + n)) return 0;
    V->st.open = (VR)(to + n);
  }
  for (k = 0; k < n; k++) V->st.s[to + k] = vextra(V, k + 1);
  return V->R->why == NULL;
}

/* a frame for the function 'fn' (one seen: 'cl') with its R[0] in slot 'off' */
static int vframe (VC *V, VR fn, const LClosure *cl, int off) {
  VFrame *F = &V->fr[V->nfr];
  const Proto *p = cl->p;
  int k, old = V->top;
  if (V->nfr >= VMAXFR || !vtop(V, off + p->maxstacksize)) return fail(V->R, "v:frames");
  if (luaJ_t2_depsof(V->R->L, cl->p) == NULL)  /* (compiles it) */
    return fail(V->R, "v:callee");
  if ((F->sc = vscan(V, p, 0, p->sizecode - 1)) == NULL ||
      (F->peel = (unsigned char *)tmem(V->R, (size_t)p->sizecode)) == NULL) return 0;
  F->code = p->code; F->off = off; F->fn = fn; F->cl = cl;
  for (k = old; k < V->top; k++) V->st.s[k] = VDEAD;
  V->nfr++;
  return 1;
}

/* the call at 'pc'; the walk goes on in the function */
static int vcall (VC *V, int pc) {
  TR *R = V->R;
  VFrame *F = VF, *N = &V->fr[V->nfr];
  Instruction i = F->code[pc];
  int a = VCALLEE(i), b = GETARG_B(i), tail = (GET_OPCODE(i) == OP_TAILCALL);
  int k, f, off = F->off + a + 1, va = 0, n, mm;
  const LClosure *cl;
  VR fn, args[256];
  if (ISITER(i)) {
    VR *ra = &V->st.s[F->off + a];
    ra[2] = RD(a); ra[1] = RD(a - 2); ra[0] = RD(a - 3);
    b = 3;
  }
  fn = RD(a);
  mm = tail ? F->mm : ISITER(i);
  if (R->why) return 0;
  if (VI(fn)->ty != TY_FN || (cl = (const LClosure *)V->ex[fn]) == NULL)
    return fail(R, "v:function");
  if (b == 0) b = V->st.open - (F->off + a);
  V->st.open = 0;
  if (b < 1 || (tail && V->f == 0)) return fail(R, "v:tail call");
  if (tail && GETARG_k(i) && !vclosed(V, 0)) return 0;
  n = cl->p->numparams;
  if ((cl->p->flag & PF_VATAB) || (mm && isvararg(cl->p)) || F->depth + !tail > VMAXDEPTH) return fail(R, "v:callee");
  for (f = V->f; f >= 0; f = V->fr[f].parent)
    if (V->fr[f].sc->p == cl->p) return fail(R, "v:recursion");
  if (VI(fn)->op != VO_FUN)
    PURE(VO_IS, TY_INT, PURE(VO_PTR, TY_INT, fn, 0, (int)offsetof(LClosure, p)),
         vkint(V, (lua_Integer)(uintptr_t)cl->p), 0);
  if (tail) {  /* in the place of this function */
    for (k = 0; k < b - 1; k++) args[k] = RD(a + 1 + k);
    off = F->off - F->va;
  }
  if (isvararg(cl->p)) va = 1 + (b - 1 > n ? b - 1 : n);
  if (R->why || !vframe(V, fn, cl, off + va)) return 0;
  N->va = va;
  if (tail) {
    for (k = 0; k < b - 1; k++) V->st.s[off + k] = args[k];
    N->parent = F->parent; N->callpc = F->callpc; N->depth = F->depth;
  }
  else { N->parent = V->f; N->callpc = pc; N->depth = F->depth + 1; }
  N->mm = mm; N->tail = tail | F->tail;
  N->back = V->f; N->backpc = pc;
  if (N->depth > V->depth) V->depth = N->depth;
  k = F->off + a + b + va + cl->p->maxstacksize;  /* (what a call asks for) */
  if (k > V->room) V->room = k;
  for (k = b - 1; k < n; k++) V->st.s[off + k] = vkbits(V, TY_NIL, 0);
  if (va) {  /* as OP_VARARGPREP does it: the frame begins after the arguments */
    for (k = 0; k < n; k++) {
      V->st.s[off + va + k] = V->st.s[off + k];
      V->st.s[off + k] = vkbits(V, TY_NIL, 0);
    }
    off += va;
    V->st.s[off - 1] = fn; V->st.s[off + n++] = vkbits(V, TY_NIL, 0);
  }
  for (k = off + n; k < V->top; k++) V->st.s[k] = VDEAD;
  V->f = V->nfr - 1;
  return R->why == NULL;
}

/* the return at 'pc' of an inlined function */
static int vreturn (VC *V, int pc) {
  const VFrame *F = VF;
  Instruction i = F->code[pc];
  OpCode op = GET_OPCODE(i);
  int n = (op == OP_RETURN0) ? 0 : (op == OP_RETURN1) ? 1 : GETARG_B(i) - 1;
  int k, f = V->f, to = F->off - F->va - 1;
  Instruction c = V->fr[F->parent].code[F->callpc];
  int want = GETARG_C(c) - !ISITER(c);
  if (n < 0) n = V->st.open - (F->off + GETARG_A(i));
  V->st.open = 0;
  if (op == OP_RETURN && GETARG_k(i) && !vclosed(V, 0)) return 0;
  if (want < 0) {
    want = n; V->st.open = (VR)(to + n);
    if (!vtop(V, to + n)) return 0;
  }
  for (k = 0; k < want; k++)  /* (each goes further down) */
    V->st.s[to + k] = k < n ? RD(GETARG_A(i) + k) : vkbits(V, TY_NIL, 0);
  for (k += to; k < V->top; k++) V->st.s[k] = VDEAD;
  if (V->R->why) return 0;
  V->f = F->parent;
  vgoto(V, F->callpc + 1, 0);
  V->f = f; V->dead = 1;
  return V->R->why == NULL;
}

/* (code) the frames of inlined functions up to 'f' */
static int vpush (VC *V, int f) {
  const VFrame *F = &V->fr[f], *P;
  const Proto *p;
  Item *t;
  if (f == 0) return 1;
  P = &V->fr[F->parent]; p = P->sc->p;
  if (!vpush(V, F->parent) || !(t = item(V->R, JIT_ST_tr_push))) return 0;
  t->rb = SLOTS(F->off - P->off);
  t->a = SLOTS(F->sc->p->maxstacksize);
  t->cs = (uint32_t)GETARG_C(P->code[F->callpc]) | (F->tail ? (uint32_t)CIST_TAIL : 0);
  t->pc0 = ADDR(p->code + F->callpc + 1);
  t->pc1 = ADDR(luaJ_postaddr(p, F->callpc));
  if (F->mm) {  /* as 'luaJ_mmframe' does it */
    t->st = JIT_ST_tr_pushmm;
    t->baked = 1; t->bn[0].off = t->cs + 1;
    t->cs = (uint32_t)((const char *)luaJ_pcaddr(p, F->callpc + 1) - (const char *)p->jit_entry);
    t->pc1 = ADDR(luaJ_h_mmpost);
  }
  else if (F->va) {
    t->st = JIT_ST_tr_pushva;
    t->baked = 1; t->bn[0].off = (uint32_t)(F->va - 1 - F->sc->p->numparams);
  }
  return 1;
}

/* (code) at the entry: the functions still are there, and there is room for their
   frames and for values in memory */
static int vroom (VC *V) {
  TR *R = V->R;
  int size = V->top + V->nspill;
  Ref room;
  Item *t;
  if (size < V->room) size = V->room;
  if (V->depth == 0 && V->nspill == 0) return 1;
  if (!(t = item(R, V->depth ? stidx("tr_room_%d", V->depth) : JIT_ST_tr_roomn_1)))
    return 0;
  t->a = SLOTS(size); t->pc1 = ADDR(&R->r->entry);
  t->x1 = room = vexitref(V, 1, EX_INTERP);
  if (room.v < 0) return 0;
  R->exits[room.v].room = NEEDROOM(size + 1, V->depth);
  R->r->nlack = T2_LACKS;  /* (at once) */
  return 1;
}
