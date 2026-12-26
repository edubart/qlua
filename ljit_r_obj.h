/*
** $Id: ljit_r_obj.h $
** Part of the region compiler (ljit_r_tr.c includes it):
** code for methods, metamethods and fields of tables
** See Copyright Notice in lua.h
*/

/*
** Methods.  'obj:name(...)' whose call is inlined: what SELF finds is compared
** with the closure expected, and that is a fact about the object from then
** on: the next SELF of this name does not look it up.  Only closures that are
** the same at both places are the same for sure (not their Protos: they may
** have other upvalues), and it lives, being where it was found: nothing wrote
** a table or ran a collection since (see 'Facts').
*/

/* the closure expected in R[A] of the SELF at 'pc', or NULL.  (With an '__index'
   function only if its call, or the next one, comes without a bridge between) */
static const LClosure *methodof (TR *R, int pc, int *m) {
  Instruction i = R->code[pc];
  int a = GETARG_A(i), ty, end = pc, mm = R->inl[pc];
  const TValue *v;
  if (mm && (!R->ctx[mm].pure || (end = R->ctx[mm].ret) < 0)) return NULL;
  if ((mm && !(AOUT(R, end)[a] & W_FUN)) || findfb(R, pc, a, 0) != NULL ||
      findfb(R, pc, a, FB_FN) != NULL ||
      (v = specdef(R, pc, 0, &ty)) == NULL || !ttisLclosure(v)) return NULL;
  *m = layoutcl(R, mm ? R->ctx[mm].mmnode : 0,
                gcvalue(&KT(R, pc)[GETARG_C(i)]), NULL, LY_METHOD, clLvalue(v));
  return (*m < MAXFACTS) ? lookedup(R, *m, pc), clLvalue(v) : NULL;
}

/* after the SELF at 'pc': the method is in slot A, the object in the next.
   (Nothing to check if its call is not inlined) */
static int foundmethod (TR *R, int pc) {
  int a = GETARG_A(R->code[pc]), m, f, k = a;
  const LClosure *cl = methodof(R, pc, &m);
  Item *t;
  if (cl == NULL || (!R->inl[pc] && !(AOUT(R, pc)[a] & W_FUN))) return 1;
  f = layoutof(R, 0, cl->p, 0);
  if ((R->mode == M_EMIT && (k = memof(R, a)) < 0) ||
      !(t = chk(R, JIT_ST_tr_chkcl, k, newexit(R, EX_GUARD, pc + 1, pc, a, 0))))
    return 0;
  t->pc0 = ADDR(cl->p); t->pc1 = ADDR(cl);
  if (R->inl[pc]) {
    newfact(R, srcof(R, a), f);
    newfact(R, srcof(R, a + 1), m);
  }
  else {
    R->selff = FACT(f);
    newfact(R, srcof(R, GETARG_B(R->code[pc])), m);
  }
  return 1;
}

/* the function of context 'c' in slot 's' (in memory: in 'a') has its upvalues
   where 'upslots' saw them */
static int chkups (TR *R, int pc, const Ctx *c, int s, int a) {
  int i, j, k;
  Item *t;
  if (c->nups == 0 || luaJ_mutated("t2.call.ups") ||
      hasfact(R, s, i = layoutof(R, 0, UPSKEY(c), LY_UPS)))
    return 1;
  if ((k = memof(R, a)) < 0) return 0;
  for (j = 0; j < c->nups; j++) {
    if (!(t = chk(R, JIT_ST_tr_chkup, k, c->mm ? leavenode(R, pc) :
                  newexit(R, EX_GUARD, pc, pc, a, 0)))) return 0;
    t->a = (uint32_t)c->ups[j].b;
    t->rb = SLOTS(c->ups[j].slot);
  }
  newfact(R, s, i);
  return 1;
}

/* the metatable of the object in slot 's' (of a virtual one: -1) has the function
   of context 'c', now in slot 'f': 'n' slots from there on get new values */
static int foundmm (TR *R, int pc, const Ctx *c, int s, int f, int n) {
  if (s >= 0 && s < R->nr && R->cur[s] == 0) R->cur[s] = TY_TAB;
  R->cur[f] = 0;
  newvalues(R, f, f + n);
  return chkups(R, pc, c, f, f);
}

/* slot 's' gets the closure 'cl' */
static int setclosure (TR *R, int s, const LClosure *cl) {
  if (!deffn(R, s, ADDR(cl), JIT_ST_tr_setcl)) return 0;
  newfact(R, s, layoutof(R, 0, cl->p, 0));
  newfact(R, s, layoutof(R, 0, cl, LY_IS));
  return 1;
}

/* the function in slot 's' (in memory) is the closure 'cl' */
static int isclosure (TR *R, int s, const LClosure *cl, Ref w) {
  Item *t;
  if (!luaJ_mutated("t2.get.fn")) {
    if (!(t = chk(R, JIT_ST_tr_chkcl, s, w))) return 0;
    t->pc0 = ADDR(cl->p); t->pc1 = ADDR(cl);
  }
  newfact(R, s, layoutof(R, 0, cl->p, 0));
  newfact(R, s, layoutof(R, 0, cl, LY_IS));
  return 1;
}

/* the closure that the access at 'pc', of a constant key that is not in the object, is
   expected to call ('c'), or NULL; that as a fact about the object in '*is' */
#define MMKT(R,pc)	(&KT(R, pc)[ISMMSET((R)->code[pc]) ?  \
			 GETARG_B((R)->code[pc]) : GETARG_C((R)->code[pc])])
static const LClosure *mmclosure (TR *R, int pc, const Ctx *c, int *is) {
  Instruction i = R->code[pc];
  int ty, set = ISMMSET(i);
  const TValue *v = specval(R, pc, MMOBJ(i), 0, &ty);
  if (v == NULL || !ttistable(v) || hvalue(v)->metatable == NULL ||
      findopnd(R, pc, c->off - 1) != NULL ||
      mmnodeof(hvalue(v)->metatable,
               G(R->L)->tmname[set ? TM_NEWINDEX : TM_INDEX], &v) == 0 ||
      !ttisLclosure(v) || clLvalue(v)->p != c->p) return NULL;
  *is = layoutcl(R, (uint32_t)set, gcvalue(MMKT(R, pc)), NULL, LY_MM, clLvalue(v));
  return (*is < MAXFACTS) ? clLvalue(v) : NULL;
}

/*
** Tables of functions in upvalues, as getters are kept: 'local g = getters[k]',
** where 'k' is known to be a constant.  What it gives is compared with the closure
** expected, and from then on is a fact about the running, inlined closure.
*/

/* the fact of kind 'ty' about slot 's', or MAXFACTS */
static int factof (TR *R, int s, int ty) {
  Facts f = R->facts[srcof(R, s)] & R->kind[ty];
  return f ? __builtin_ctzll(f) : MAXFACTS;
}

/* that fact for the GETTABLE at 'pc' of what upvalue 'b' of the closure 'cl' has,
   or MAXFACTS; the closure in '*g' */
static int getfact (TR *R, int pc, uint32_t b, const void *cl, const LClosure **g) {
  int a = GETARG_A(R->code[pc]), k = factof(R, GETARG_C(R->code[pc]), LY_IS), ty;
  const TValue *v;
  if (k == MAXFACTS || findfb(R, pc, a, 0) != NULL ||
      (v = specdef(R, pc, 0, &ty)) == NULL || !ttisLclosure(v)) return MAXFACTS;
  *g = clLvalue(v);
  return layoutcl(R, b, R->layout[k].key, cl, LY_GET, *g);
}

/*
** '__index' functions.  A SELF or GETFIELD of a key that is not in the object,
** whose metatable has a Lua function as '__index', continues in the code of
** this function, as a call does: the object, the key and the function are
** checked, not what the function does.  Its frame is where 'luaT_callTMres'
** puts it, after that of its caller; when the region leaves inside of it, it
** gets a frame as 'luaJ_mmframe' makes them.
*/
static int lowmm (TR *R, int pc) {
  Instruction i = R->code[pc];
  Ctx *c = &R->ctx[R->inl[pc]];
  int a = GETARG_A(i), b = MMOBJ(i), f = c->off - 1, m, k = 0, set = ISMMSET(i);
  int reg = MMREGK(i), is = MAXFACTS;  /* is the key in a slot? */
  const LClosure *cl = reg ? NULL : mmclosure(R, pc, c, &is);
  Item *t;
  if (!R->cur[ROOM(R)] && !room(R, luaJ_mutated("t2.call.valid"))) return 0;
  /* first (the object may be in one of them: a dead frame was there) */
  if (!luaJ_mutated("t2.mm.frame") && !killslots(R, f, f + 3 + set)) return 0;
  if (cl != NULL && hasfact(R, srcof(R, b), is)) {
    if (!setclosure(R, f, cl) || !setconst(R, f + 2, MMKT(R, pc)) ||
        !chkups(R, pc, c, f, f)) return 0;
    goto found;
  }
  if ((m = memof(R, b)) < 0 || (reg && (k = memof(R, MMKEY(i))) < 0) ||
      !(t = chk(R, reg ? JIT_ST_tr_mmindexk : JIT_ST_tr_mmindex, f,
                leavenode(R, pc)))) return 0;
  t->rb = SLOTS(m);
  t->a = set ? TM_NEWINDEX : TM_INDEX;
  bake(t, c->mmnode, c->p);
  t->pc1 = reg ? SLOTS(k) : ADDR(KEYOF(R, pc));
  R->cur[f + 2] = 0;
  if (!foundmm(R, pc, c, srcof(R, b), f, 3 + set)) return 0;
  if (cl != NULL) {
    if (!isclosure(R, f, cl, newexit(R, EX_GUARD, pc, pc, f, 0))) return 0;
    newfact(R, srcof(R, b), is);
  }
 found:
  if (cl != NULL)
    newfact(R, f + 2, layoutof(R, 0, gcvalue(MMKT(R, pc)), LY_IS));
  if (set && GETARG_k(i) && !setconst(R, f + 3, &KT(R, pc)[GETARG_C(i)])) return 0;
  if (!copyslot(R, f + 1, b) || (reg && !copyslot(R, f + 2, MMKEY(i))) ||
      (set && !GETARG_k(i) && !copyslot(R, f + 3, GETARG_C(i))) ||
      (GET_OPCODE(i) == OP_SELF && !copyslot(R, a + 1, b))) return 0;
  return fall(R, c->start);
}

/* the check of node 'nc' of the metatable of the object in slot 'm' (its
   metatable, if 'virt'): it has the function of 'p' for 'ev'.  That goes to 'f' */
static int chkoper (TR *R, int pc, int f, int m, int virt, uint32_t nc,
                    const Proto *p, TMS ev) {
  Item *t = chk(R, virt ? JIT_ST_tr_operv : JIT_ST_tr_oper, f, leavenode(R, pc));
  if (t == NULL) return 0;
  t->rb = SLOTS(m);
  bake(t, nc, p);
  t->pc1 = ADDR(G(R->L)->tmname[ev]);
  return 1;
}

/* a new place for 'luaJ_changes' */
static uint64_t seenat (TR *R) {
  if (R->nseen < MAXSEEN - 1) R->nseen++;
  else R->v->seen[R->nseen] = NEVERSEEN;
  return ADDR(&R->v->seen[R->nseen]);
}

/* the function of the metatable 'mt' by the name 'key', in two parts as in
   'classchk': slot 'o' has 'mt' itself, or a table with this metatable ('of');
   and 'mt' leads to the closure 'cl', in its own node 'n1', or in 'n2' of its
   '__index' if that is not 0 */
static int mtleads (TR *R, int pc, int o, int of, const Table *mt,
                    const void *key, const LClosure *cl, uint32_t n1, uint32_t n2) {
  uint64_t k[4] = {ADDR(cl->p), ADDR(G(R->L)->tmname[TM_INDEX]), ADDR(mt), 0};
  int m, s = srcof(R, o), is = layoutof(R, 0, mt, of ? LY_OF : LY_IS);
  int to = layoutcl(R, n2 == 0, key, mt, LY_CLASS, cl);
  Ref x;
  Item *t;
  if (hasfact(R, s, is) && hasfact(R, ROOM(R), to)) return 1;
  if ((m = memof(R, o)) < 0) return 0;
  x = newguard(R, pc, FB_MT);
  if (!hasfact(R, s, is)) {
    if (!(t = chk(R, of ? JIT_ST_tr_hasmt : JIT_ST_tr_ismt, m, x))) return 0;
    t->pc1 = ADDR(mt);
    if (of && R->cur[s] == 0) R->cur[s] = TY_TAB;
    newfact(R, s, is);
  }
  if (hasfact(R, ROOM(R), to)) return 1;
  if (!(t = chk(R, n2 ? JIT_ST_tr_mtleads1 : JIT_ST_tr_mtleads0, m, x))) return 0;
  bakenode(t, 1, n1); bakenode(t, 2, n2);
  t->pc0 = ADDR(key); t->pc1 = ADDR(cl);
  newfact(R, ROOM(R), to);
  k[3] = seenat(R);
  return (t->kc = poolk(R, k, 4)) >= 0;
}

/*
** Operators: arithmetic on a table whose metatable has a Lua function for it, or
** its comparison (the
** first operand that has one decides) goes on in its code in the same way.
*/
static TMS operev (Instruction i, Instruction mm) {
  switch (GET_OPCODE(i)) {
    case OP_EQ: return TM_EQ;
    case OP_LT: return TM_LT;
    case OP_LE: return TM_LE;
    case OP_UNM: return TM_UNM;
    case OP_LEN: return TM_LEN;
    case OP_CONCAT: return TM_CONCAT;
    default: return (TMS)GETARG_C(mm);
  }
}
static int lowoper (TR *R, int pc) {
  Instruction i = R->code[pc], mm = R->code[pc + 1];
  Ctx *c = &R->ctx[R->inl[pc]];
  OpCode op = GET_OPCODE(i);
  int b = OPER1(i), f = c->off - 1, m, virt;
  int s2 = (!c->skip || (regargs(i) & 4)) ? OPER2(i) : -1;
  int obj = c->second ? s2 : b, n = f + 1, s, o, ty;
  const Table *mt;
  const TValue *v;
  int flip = c->skip && GET_OPCODE(mm) != OP_MMBIN && GETARG_k(mm);
  TMS ev = operev(i, mm);
  if (op == OP_EQ) {
    Ref same;
    Item *t;
    if (!flush1(R, srcof(R, b)) || !flush1(R, srcof(R, s2)) ||
        (m = memof(R, b)) < 0 || (n = memof(R, s2)) < 0 ||
        !branch(R, cmpto(R, pc, 1), 0, &same)) return 0;
    if (!(t = chk(R, JIT_ST_tr_same, m, leavenode(R, pc)))) return 0;
    t->rb = SLOTS(n);
    t->target = same;
    n = f + 1;
  }
  if (ISVT(R->cur[srcof(R, obj)]) && !(R->cur[srcof(R, obj)] & VT_META) &&
      !flush1(R, srcof(R, obj))) return 0;
  if (!R->cur[ROOM(R)] && !room(R, 0)) return 0;
  if (!killslots(R, f, f + 3)) return 0;
  s = srcof(R, obj);
  virt = ISVT(R->cur[s]) != 0;
  o = virt ? VMETA(&R->vo[SRC(R->cur[s])]) : obj;
  if (c->second || flip) {  /* the first one is a number, without metatable */
    int t1 = flip ? TY_INT : TYPE(R->cur[srcof(R, b)]);
    int t = b;
    if ((t1 == TY_UNK || t1 == TY_TAB) && (t = memof(R, b)) < 0) return 0;
    if (!chk(R, t1 == TY_INT || t1 == TY_FLT ? JIT_ST_tr_nummt : JIT_ST_tr_isnum, t,
             leavenode(R, pc))) return 0;
  }
  mt = virt ? vclass(R, SRC(R->cur[s])) : (v = specval(R, pc, obj, 0, &ty)) == NULL ||
       !ttistable(v) ? NULL : hvalue(v)->metatable;
  if (mt != NULL && onemt(R, pc, GETARG_A(i)) &&
      mmnodeof(mt, G(R->L)->tmname[ev], &v) == c->mmnode && ttisLclosure(v) &&
      clLvalue(v)->p == c->p) {
    if (!mtleads(R, pc, o, !virt, mt, G(R->L)->tmname[ev], clLvalue(v), c->mmnode, 0))
      return 0;
    newvalues(R, f, f + 3);
    if (!setclosure(R, f, clLvalue(v)) || !chkups(R, pc, c, f, f)) return 0;
  }
  else if ((m = memof(R, o)) < 0 || !chkoper(R, pc, f, m, virt, c->mmnode, c->p, ev) ||
           !foundmm(R, pc, c, virt ? -1 : s, f, 3)) return 0;
  if (!copyslot(R, n + flip, b)) return 0;  /* (its arguments) */
  n += !flip;
  if (s2 >= 0) { if (!copyslot(R, n, s2)) return 0; }
  else {
    Opnd x;
    if (GET_OPCODE(mm) == OP_MMBINI) opimm(&x, GETARG_sB(mm));
    else opk(&x, &KT(R, pc)[GETARG_B(mm)]);
    if (!setnum(R, n, &x)) return 0;
  }
  return fall(R, c->start);
}

static int setnil (TR *R, int a) {
  newvalues(R, a, a + 1);
  return defmem(R, a) && put(R, JIT_ST_tr_nil, a) != NULL;
}

/* after a call of a builtin that was open ('closeopen') */
static int settop (TR *R, int pc, int top) {
  return !R->open[pc] || luaJ_mutated("t2.open.top") || put(R, JIT_ST_tr_settop, top);
}

/* the return of an inlined function: the results are above their places, so
   each is taken before it may be overwritten */
static int copies (TR *R, int a, int b, int have, int n) {
  int k;
  for (k = 0; k < n; k++) {
    if (k < have) {
      if (!copyslot(R, a + k, b + k)) return 0;
    }
    else if (!setnil(R, a + k)) return 0;
  }
  return 1;
}

static int lowvarg (TR *R, int pc) {
  int to, n, from = vargs(R, pc, &to, &n), have = hasvargs(R, pc);
  if (!copies(R, to, from, have, n)) return 0;
  if (GET_OPCODE(R->code[pc]) == OP_VARARGPREP && !luaJ_mutated("t2.varg.erase") &&
      !copies(R, from + 1, 0, 0, have - 1)) return 0;  /* (no object lives by them) */
  return settop(R, pc, to + n) && fall(R, pc + 1);
}

static int lowret (TR *R, int pc) {
  Instruction i = R->code[pc];
  int a = GETARG_A(i), b = getarg(i, POS_B, SIZE_B), q = CT(R, pc)->callpc;
  int have = GET_OPCODE(i) == OP_MOVE ? GETARG_C(i) : 0;
  int n = GET_OPCODE(i) == OP_JMP ? 0 : wanted(R, pc);
  if (ISBOOL(GET_OPCODE(i))) return memop(R, pc);  /* (see 'knowntest') */
  if (!settop(R, q, a + 1) || !copies(R, a, b, have, n) ||
      (n > 0 && !tohome(R, a))) return 0;
  if (CT(R, pc)->mm && GET_OPCODE(R->code[q]) == OP_SELF &&
      !foundmethod(R, q)) return 0;
  return fall(R, R->retto[pc]);
}

/* the metatable of the object seen in slot 'b' before the SELF at 'pc', without
   the key itself; or NULL.  'lacks': see 'luaJ_lidlacks' */
static const Table *classof (TR *R, int pc, int b) {
  int ty;
  const TValue *o;
  R->lacks = USHRT_MAX;
  if (findfb(R, pc, GETARG_A(R->code[pc]), FB_NODE) != NULL ||
      (o = specval(R, pc, b, 0, &ty)) == NULL || !ttistable(o) ||
      hvalue(o)->metatable == NULL || !isempty(luaH_Hgetshortstr(hvalue(o),
        tsvalue(&KT(R, pc)[GETARG_C(R->code[pc])])))) return NULL;
  R->lacks = luaJ_lidlacks(R->L, hvalue(o), KEYOF(R, pc));
  return hvalue(o)->metatable;
}

/* The check of a method in two parts, after 'classof': slot 'm' (or an upvalue) has an object
   without the key of the SELF at 'pc', whose metatable is 'mt'; and, if not
   'known', this metatable leads to the closure 'cl' */
static int chkclass (TR *R, int pc, int m, const LClosure *cl, const Table *mt,
                     int known, Ref x) {
  const void *key = KEYOF(R, pc);
  const TValue *v = NULL;
  uint32_t n[3] = {0, 0, 0};
  uint64_t k[7] = {ADDR(cl->p), ADDR(G(R->L)->tmname[TM_INDEX]), ADDR(mt), 0};
  int d = 0, up = m >= R->nr;  /* d: tables up to the method, 1 or 2, where the
                                  names are now */
  Item *t = chk(R, up ? JIT_ST_tr_objof_u : JIT_ST_tr_objof, m, x);
  if (t == NULL) return 0;
  t->pc0 = ADDR(key); t->pc1 = ADDR(mt);
  t->a = (uint32_t)R->lacks;
  if (known) return 1;
  while (v == NULL && d < 2 && mt != NULL && !up &&
         (v = nodeof(mt, G(R->L)->tmname[TM_INDEX], &n[d])) && ttistable(v)) {
    d++; mt = hvalue(v)->metatable; v = nodeof(hvalue(v), key, &n[2]);
  }
  if (v == NULL || !ttisLclosure(v)) d = 0;
  k[3] = seenat(R);
  if (!(t = chk(R, up ? JIT_ST_tr_leadsto_u : d == 1 ? JIT_ST_tr_leadsto1 :
                d == 2 ? JIT_ST_tr_leadsto2 : JIT_ST_tr_leadsto, m, x))) return 0;
  if (d > 0) { bakenode(t, 1, n[0]); bakenode(t, 0, n[1]); bakenode(t, 2, n[2]); }
  t->pc0 = ADDR(key); t->pc1 = ADDR(cl);
  return (t->kc = poolk(R, k, 7)) >= 0;
}

/* that check before a SELF.  What the metatable leads to is a fact of its own,
   for all objects.  Returns -1 for the usual way: objects of several classes */
static int classchk (TR *R, int pc, int b, const LClosure *cl) {
  const Table *mt = classof(R, pc, b);
  int k = mt ? layoutcl(R, 0, KEYOF(R, pc), mt, LY_CLASS, cl) : MAXFACTS, m;
  if (k >= MAXFACTS) return -1;
  if ((m = memof(R, b)) < 0) return 0;
  if (R->mode == M_EMIT &&
      !chkclass(R, pc, m, cl, mt, hasfact(R, ROOM(R), k),
                newguard(R, pc, FB_NODE))) return 0;
  if (R->cur[srcof(R, b)] == 0) R->cur[srcof(R, b)] = TY_TAB;
  newfact(R, ROOM(R), k);
  return 1;
}

/* slot 'a' has a string.  'x': if not */
static int chkstr (TR *R, int a, Ref x) {
  int s = srcof(R, a), f = layoutof(R, 0, R->fns, 0), k;
  if (hasfact(R, s, f)) return 1;
  if ((k = memof(R, a)) < 0 || !chk(R, JIT_ST_tr_isstr, k, x)) return 0;
  newfact(R, s, f);
  return 1;
}

/* 'x == "name"': two pointers, once x is known to be a short string */
static int loweqs (TR *R, int pc, const TValue *k) {
  int a = GETARG_A(R->code[pc]), s = srcof(R, a), f = layoutof(R, 0, R, 0);
  int m = memof(R, a), yes = wayof(R, pc, 1), no = wayof(R, pc, 0);
  Item *t;
  Ref r;
  if (m < 0) return 0;
  if (!hasfact(R, s, f)) {
    if (!chk(R, JIT_ST_tr_isshr, m, newguard(R, pc, FB_NOKEY))) return 0;
    newfact(R, s, f);
  }
  if (!branch(R, no, no <= pc, &r) || !(t = put(R, JIT_ST_tr_eqshr, m))) return 0;
  t->pc0 = ADDR(tsvalue(k));
  t->target = r;
  t->cont = ref(K_ITEM, R->nitems);
  return yes <= pc ? jumpback(R, yes) : fall(R, yes);
}

/* slot 'a' gets the function 'fn', in memory only when it has to */
static int deffn (TR *R, int a, uint64_t fn, int st) {
  int k = 0;
  Item *t;
  if (!defmem(R, a) || !(t = put(R, JIT_ST_tr_isknown, a))) return 0;
  t->pc0 = t->pc1 = fn; t->a = (uint32_t)st;
  newvalues(R, a, a + 1);
  while (k < R->nfnk && (R->fnk[k] != fn || R->fnkst[k] != st)) k++;
  if (k == TR_MAXFNK) return putfn(R, a, fn, st);  /* (type: 'guessn') */
  R->fnk[k] = fn; R->fnkst[k] = (short)st;
  R->nfnk += (k == R->nfnk);
  R->cur[a] = FNK(k) | (st == JIT_ST_tr_seti ? TY_INT :
                        st == JIT_ST_tr_setf ? TY_FLT : 0);
  return 1;
}

/* slot A gets the constant 'k', or the number 'x' if that is NULL */
static int defconst (TR *R, int pc, const TValue *k, const Opnd *x) {
  uint64_t v = ADDR(k);
  if (k == NULL) memcpy(&v, x->ty == TY_INT ? (void *)&x->i : (void *)&x->n, 8);
  if (!deffn(R, GETARG_A(R->code[pc]), v, k != NULL ? JIT_ST_tr_setk :
             x->ty == TY_INT ? JIT_ST_tr_seti : JIT_ST_tr_setf)) return 0;
  if (k != NULL && isarg(R, pc))
    R->selff = FACT(layoutof(R, 0, gcvalue(k), LY_IS));
  return fall(R, pc + 1);
}

/* slot 'a' gets the C function 'fn' */
static int setfn (TR *R, int a, lua_CFunction fn) {
  if (!deffn(R, a, ADDR(fn), JIT_ST_tr_setfn)) return 0;
  R->selff = FACT(layoutof(R, 0, (const void *)(uintptr_t)fn, 0));
  return 1;  /* (the fact: 'factsafter', for R[a] may be an operand) */
}

/* the method of a string, a C function: R[B] is a string, and as a fact of
   its own, for all strings, their metatable leads to the function.  Returns -1
   for the usual way */
static int strself (TR *R, int pc) {
  Instruction i = R->code[pc];
  int a = GETARG_A(i), b = GETARG_B(i), ty, k;
  const void *key = KEYOF(R, pc);
  const TValue *v = specval(R, pc, b, 0, &ty);
  Table *mt = G(R->L)->mt[LUA_TSTRING];
  uint32_t n0, n1;
  Item *t;
  Ref x;
  if (v == NULL || !ttisstring(v) || mt == NULL ||
      findfb(R, pc, a, FB_NODE) != NULL ||
      (v = nodeof(mt, G(R->L)->tmname[TM_INDEX], &n0)) == NULL ||
      !ttistable(v) || (v = nodeof(hvalue(v), key, &n1)) == NULL ||
      !ttislcf(v)) return -1;
  k = layoutcl(R, 0, key, R->fns, LY_CLASS, (LClosure *)(uintptr_t)fvalue(v));
  x = newguard(R, pc, FB_NODE);
  if (!chkstr(R, b, x)) return 0;
  if (!hasfact(R, ROOM(R), k)) {
    if (!(t = chk(R, JIT_ST_tr_strlib, 0, x))) return 0;
    bakenode(t, 1, n0); bakenode(t, 2, n1);
    t->pc0 = ADDR(key); t->pc1 = ADDR(fvalue(v));
    newfact(R, ROOM(R), k);
  }
  return copyslot(R, a + 1, b) && setfn(R, a, fvalue(v)) && fall(R, pc + 1);
}

/* the SELF at 'pc' is known to give the closure 'cl' */
static int setmethod (TR *R, int pc, const LClosure *cl) {
  int a = GETARG_A(R->code[pc]);
  if (!copyslot(R, a + 1, GETARG_B(R->code[pc])) ||
      !deffn(R, a, ADDR(cl), JIT_ST_tr_setcl)) return 0;
  R->selff = FACT(layoutof(R, 0, cl->p, 0)) | FACT(layoutof(R, 0, cl, LY_IS));
  return 1;
}

static int lowself (TR *R, int pc) {
  Instruction i = R->code[pc];
  int a = GETARG_A(i), b = GETARG_B(i), m, k = -1;
  const LClosure *cl = methodof(R, pc, &m);
  if (cl != NULL && R->loop[pc] >= 0 && !hasfact(R, srcof(R, b), m))
    (void)keepup(R, pc, R->loop[pc], b);
  if (cl != NULL && R->inl[pc] == 0 && !hasfact(R, srcof(R, b), m)) {
    if ((k = classchk(R, pc, b, cl)) == 0) return 0;
    if (k > 0) {
      Facts f = R->facts[srcof(R, b)] & R->kind[LY_UPVAL];
      newfact(R, srcof(R, b), m);
      for (; f; f &= f - 1)  /* what the upvalue has too, for the next turn */
        newfact(R, R->nr + (int)R->layout[__builtin_ctzll(f)].nc, m);
    }
  }
  if (cl == NULL || !hasfact(R, srcof(R, b), m)) {
    if (R->inl[pc] != 0) return lowmm(R, pc);
    k = strself(R, pc);
    return k < 0 ? memop(R, pc) : k;
  }
  if (!setmethod(R, pc, cl)) return 0;
  if (R->inl[pc] && !luaJ_mutated("t2.method.slot"))  /* (else 'factsafter') */
    R->facts[a] = R->selff;
  return fall(R, pc + 1);
}

/* 'tabopnd' for a field: a table without a register, or what may be one,
   goes through the scratch register */
static int fieldopnd (TR *R, int pc, int a, int dst, int *t) {
  int s, ty, it;
  if (!tabopnd(R, a, dst, t)) return 0;
  s = srcof(R, a); ty = TYPE(R->cur[s]);
  if (*t >= 0 || (s >= R->nr && R->into < 0) || (R->cur[s] & ST_REG) ||
      (ty && ty != TY_TAB)) return 1;
  if (R->mode == M_EMIT &&
      ((it = loaditem(R, s, TY_TAB, ty, ISCR)) < 0 ||
       (!ty && !exititem(R, it, newslow(R, pc, 0))))) return 0;
  R->cur[s] = (State)noreg(R, s, TY_TAB);
  *t = ISCR;
  return 1;
}

/* 't[k]' where 'k' is a short string */
static int lowgetkey (TR *R, int pc) {
  Instruction i = R->code[pc];
  int a = GETARG_A(i), c = GETARG_C(i), ty, t;
  char ks[24];
  if ((AOUT(R, pc)[a] & W_FUN) || TYPE(R->cur[srcof(R, c)])) return memop(R, pc);
  if (!flush1(R, c) || !fieldopnd(R, pc, GETARG_B(i), a, &t)) return 0;
  if (t < 0) return memop(R, pc);
  snprintf(ks, sizeof(ks), "_%d", t);
  if ((ty = desttype(R, pc, a)) != 0) return typedload(R, pc, a, ty, 'd', ks, NULL, -1);
  return anyload(R, pc, t, 'd', ks, NULL, newguard(R, pc, FB_NOKEY));
}

static int lowgetfield (TR *R, int pc) {
  Instruction i = R->code[pc];
  int a = GETARG_A(i), ty, t, it = 0, how, num, way;
  uint32_t nc = R->isk ? R->isnc : fieldsite(R, pc);
  int pre = nc == MANYNODES ? 'f' : 'b';
  char ks[24];
  if (nc == 0 || (pre == 'f' && findfb(R, pc, a, 0) != NULL)) pre = 'o';
  if (!fieldopnd(R, pc, fieldtab(R, i), a, &t)) return 0;
  if (t < 0) return memop(R, pc);
  ty = (pre == 'o' || (R->isk && findfb(R, pc, a, 0) != NULL)) ? 0 : desttype(R, pc, a);
  snprintf(ks, sizeof(ks), "_%d", t);
  num = numload(R, pc, a);
  way = !R->isk && !num && isway(R, pc, a);
  if (!num && !way && ty != 0) return typedload(R, pc, a, ty, pre, ks, NULL, -1);
  if (pre == 'b') {
    int s = srcof(R, fieldtab(R, i));
    if (!lidchk(R, pc, s, t, nc, KEYOF(R, pc))) return 0;
    pre = nodeknown(R, s, nc, KEYOF(R, pc));
    newfact(R, s, layoutof(R, nc, KEYOF(R, pc), LY_KEY));
    if (num) return lownum(R, pc, a, pre, ks, NULL);
    if (way) {
      if (!killcopies(R, a)) return 0;
      it = -1;
      if (R->mode == M_EMIT) {
        it = t1item(R, stidx("tm_%cgetq_%d%s", pre, mostly(R, pc, a), ks), pc,
                    newslow(R, pc, 1));
        if (it < 0) return 0;
        bake(&R->items[it], nc, KEYOF(R, pc));
      }
      return lowway(R, pc, a, it);
    }
  }
  if (!killcopies(R, a)) return 0;
  how = !way && strchr("bsq", pre) != NULL && GET_OPCODE(i) == OP_GETFIELD ?
        looks(R, pc, t) : 0;
  if (R->mode == M_EMIT) {
    it = t1item(R, how ? stidx("tm_%clook%c_%d", pre, how, t) :
                stidx("tm_%cgetm_%d", pre, t), pc,
                pre == 'o' ? newslow(R, pc, 0) :
                pre == 'f' ? newguard(R, pc, FB_RUNS) : leavenode(R, pc));
    if (it < 0) return 0;
    if (pre != 'o') bake(&R->items[it], nc, KEYOF(R, pc));
  }
  if (way) return lowway(R, pc, a, -1);
  if (how) return looked(R, pc, how, it);
  if (!defmem(R, a)) return 0;
  if (pre == 'o') R->into = -1;  /* (maybe by '__index') */
  return keepmem(R, a) && copyinto(R, pc) && fall(R, pc + 1);
}

/* the length of what is a table in a register; else in the slots */
static int lowlen (TR *R, int pc) {
  int t, d, n, m, a = GETARG_A(R->code[pc]), b = GETARG_B(R->code[pc]);
  Ref w;
  if (!tabopnd(R, b, a, &t) ||
      (t < 0 && TYPE(R->cur[srcof(R, b)]) == TY_TAB && !fieldopnd(R, pc, b, a, &t)))
    return 0;
  if (t < 0) return memop(R, pc);
  w = newslow(R, pc, 0); n = floatsused(R);  /* (for the exit) */
  if (R->mode == M_EMIT && !movereg(R, TY_TAB, ISCR, t)) return 0;
  if (GET_OPCODE(R->code[pc + 2]) == OP_FORPREP) {  /* the limit of a loop: its */
    if (!defmem(R, a)) return 0;  /* values need the registers more */
    R->cur[a] = TY_INT; R->isint = 0; d = ISCR;
  }
  else if (!def(R, a, TY_INT, &d)) return 0;
  if (R->mode == M_EMIT) {
    m = floatsused(R);
    if (!exititem(R, newitem(R, stidx("tm_len_5_%d", n > m ? n : m)), w) ||
        !movereg(R, TY_INT, d, ISCR) || !stdef(R, a, TY_INT, d)) return 0;
  }
  return fall(R, pc + 1);
}

/* 't[k]' where 'k' is known to be one string, an argument of the inlined call: a
   field, at the place where the table at hand has it.  -1: not known, or it
   failed: there are other tables, or other types */
static int lowgetis (TR *R, int pc) {
  Instruction i = R->code[pc];
  int a = GETARG_A(i), b = GETARG_B(i), k = factof(R, GETARG_C(i), LY_IS), ok;
  const TValue *v;
  const LClosure *g;
  if (k == MAXFACTS || ((ok = factof(R, b, LY_FROM)) < MAXFACTS &&
       getfact(R, pc, R->layout[ok].nc, R->layout[ok].key, &g) < MAXFACTS) ||
      findfb(R, pc, a, FB_NODE) != NULL || findfb(R, pc, a, FB_RUNS) != NULL ||
      findfb(R, pc, a, FB_HASH) != NULL ||  /* (FB_HASH: its type was right) */
      (v = specval(R, pc, b, 0, &ok)) == NULL || !ttistable(v) ||
      nodeof(hvalue(v), R->layout[k].key, &R->isnc) == NULL)  /* (nor a function:
                                            it looks for strings only) */
    return -1;
  R->isk = R->layout[k].key;
  ok = lowgetfield(R, pc);
  R->isk = NULL;
  return ok;
}

/* a constructor's table: the copy of a template (JitTpl) */
static int lownewt (TR *R, int pc) {
  int d, a = GETARG_A(R->code[pc]), n = floatsused(R);  /* (for the exit) */
  Ref w = newslow(R, pc, 0);
  if (!def(R, a, TY_TAB, &d)) return 0;
  if (R->mode == M_EMIT) {
    Item *t;
    int m = floatsused(R);  /* ('def' may move one) */
    if (n < m) n = m;
    if (!(t = item(R, stidx("tm_newt_5_%d", n)))) return 0;
    t->x0 = w; t->pc1 = ADDR(tplof(R, pc));
    if ((d != ISCR && !movereg(R, TY_TAB, d, ISCR)) ||
        !stdef(R, a, TY_TAB, d)) return 0;
  }
  R->selff = FACT(layoutof(R, 0, tplof(R, pc), LY_TPL));
  return fall(R, tgt(R, pc, JIT_HOLE_CONT));
}

/*
** One of its fields.  When the table still is as the template, but for the
** fields before this one, the store needs no check.  It is new to the other
** code: what is known of tables stays.  (After a nil it is as good as none.)
*/
static int lowctor (TR *R, int pc) {
  Instruction i = R->code[pc];
  const JitTpl *tpl = tplof(R, pc);
  const TValue *key = &KT(R, pc)[GETARG_B(i)], *k = &KT(R, pc)[GETARG_C(i)];
  int a = GETARG_A(i), c = GETARG_C(i), s = srcof(R, a), t, ty, reg = -1, it;
  uint32_t nc = nodenc(&tpl->t, luaH_Hgetshortstr((Table *)(uintptr_t)&tpl->t,
                                                  tsvalue(key)));
  if (!hasfact(R, s, layoutof(R, 0, tpl, LY_TPL)) || TYPE(R->cur[s]) != TY_TAB)
    return memop(R, pc);
  if (!tabopnd(R, a, -1, &t)) return 0;
  if (t < 0) {  /* no register: through the scratch one */
    t = ISCR;
    if (R->mode == M_EMIT && !ldslot(R, TY_TAB, t, a)) return 0;
  }
  if (GETARG_k(i)) ty = tagtype(k);
  else {
    if (inreg(R, c)) {
      Opnd v;
      if (!regopnd(R, &v, c)) return 0;
      reg = v.reg;
    }
    else if (!flush1(R, c)) return 0;
    ty = TYPE(R->cur[srcof(R, c)]);
  }
  if (R->mode == M_EMIT) {
    if (GETARG_k(i)) it = stidx("tm_nsetk_%d", t);
    else if (reg < 0) it = stidx("tm_nsetm_%d", t);
    else it = stidx("tm_nset%c_%d_%d", TYC(ty), reg, t);
    it = t1item(R, it, pc, newguard(R, pc, FB_RUNS));
    if (it < 0) return 0;
    bake(&R->items[it], nc, gcvalue(key));
  }
  if (ty != 0) newfact(R, s, layoutof(R, nc, gcvalue(key), ty));
  return fall(R, pc + 1);
}

static int lowsetfield (TR *R, int pc) {
  Instruction i = R->code[pc];
  int c = GETARG_C(i), h = fieldtab(R, i), t, st;
  Ref w;
  uint32_t nc = fieldsite(R, pc);
  int pre = nc == MANYNODES ? 'f' : 'b', s, kty = LY_KEY;
  const TValue *key = &KT(R, pc)[GETARG_B(i)];
  Opnd v;
  if (tplof(R, pc) != NULL) return lowctor(R, pc);
  if (nc == 0) return memop(R, pc);
  if (!fieldopnd(R, pc, h, -1, &t)) return 0;
  if (t < 0) return memop(R, pc);
  v.reg = -1; v.ty = 0;
  if (GETARG_k(i)) {
    if (nc == MANYNODES) return memop(R, pc);
    kty = tagtype(&KT(R, pc)[c]);
  }
  else if (inreg(R, c) && TYPE(R->cur[srcof(R, c)]) != TY_TAB) {
    if (!regopnd(R, &v, c)) return 0;
  }
  else if (!flush1(R, c)) return 0;
  else if (TYPE(R->cur[srcof(R, c)]) == TY_FLT) v.ty = TY_FLT;
  w = pre == 'f' ? newguard(R, pc, FB_RUNS) : leavenode(R, pc);
  if (pre == 'b' && findfb(R, pc, GETARG_A(i), 0) != NULL) pre = 'y';
  if (v.ty != 0 && pre == 'b') {
    if (!layoutchk(R, pc, h, t, nc, gcvalue(key), v.ty, w, NULL)) return 0;
  }
  else {
    s = srcof(R, h);
    if (pre == 'b' && !lidchk(R, pc, s, t, nc, gcvalue(key))) return 0;
    if (pre == 'b') pre = nodeknown(R, s, nc, gcvalue(key));
    else if (pre == 'y' && nodeknown(R, s, nc, gcvalue(key)) == 'q') pre = 'w';
    if (!luaJ_mutated("t2.fact.set")) keyset(R, gcvalue(key), 1);
    if (pre != 'f') newfact(R, s, layoutof(R, nc, gcvalue(key), kty ? kty : LY_KEY));
  }
  if (R->mode == M_EMIT) {
    if (v.ty == TY_FLT && v.reg < 0 && !ldslot(R, TY_FLT, v.reg = 7, c)) return 0;
    if (v.reg < 0) st = stidx("tm_%cset%c_%d", pre == 'y' ? 'b' : pre == 'w' ? 'q' : pre,
                              "mk"[GETARG_k(i)], t);
    else st = stidx("tm_%cset%c_%d_%d", pre, TYC(v.ty), v.reg, t);
    if ((st = t1item(R, st, pc, w)) < 0) return 0;
    bake(&R->items[st], nc, gcvalue(key));
  }
  if (v.reg >= 0 && !keepst(R, v.ty, v.reg)) return 0;
  return fall(R, pc + 1);
}

static int lowgetupval (TR *R, int pc) {
  Instruction i = R->code[pc];
  int a = GETARG_A(i), v = R->nr + GETARG_B(i), d, ty, it;
  if (R->into >= 0 && !R->ctxof[pc]) {  /* a table that the loop keeps */
    Ref w = newslow(R, pc, 1);
    return def(R, R->into, TY_TAB, &d) &&
           (R->mode != M_EMIT || (exititem(R, loaditem(R, v, TY_TAB, 0, d), w) &&
                                  stdef(R, R->into, TY_TAB, d))) &&
           copyinto(R, pc) && fall(R, pc + 1);
  }
  if (!(R->cur[v] & (ST_REG | ST_OK))) {
    Ref w;
    if (selfupv(R, v) && findfb(R, pc, a, 0) == NULL) {
      R->cur[v] = ST_OK;
      if (!chk(R, JIT_ST_tr_upself, v, newguard(R, pc, 0))) return 0;
      newfact(R, v, layoutof(R, 0, R->p, 0));
      newfact(R, v, layoutof(R, 0, R->p, LY_SELF));
      return lowmove(R, pc, a, v);
    }
    if ((ty = desttype(R, pc, a)) == 0 &&
        !(AOUT(R, pc)[a] & (W_NUM | W_TAB | W_FUN))) return memop(R, pc);
    d = (ty != 0) ? setreg(R, v, ty, 0) : -1;
    if (d < 0) R->cur[v] = ST_OK;  /* it stays where it is */
    if (R->mode == M_EMIT && (d >= 0 || R->alias)) {
      w = newslow(R, pc, d >= 0);
      it = (d >= 0) ? loaditem(R, v, ty, 0, d) : upvitem(R, JIT_ST_tr_upok, v);
      if (!exititem(R, it, w)) return 0;
    }
  }
  return lowmove(R, pc, a, v);
}

/* the pseudo-slot for upvalue 'b' of the inlined closure that runs at 'pc', in slot
   's' or a copy of that where the call got it from ('src': a number stored to an
   upvalue does not make that another function); or -1 */
static int upslot1 (TR *R, int pc, int s, int b) {
  int k, src = CT(R, pc)->src - 1;
  if (src >= 0 && (src < R->nr || !R->upfn || luaJ_mutated("t2.upv.newfn"))) s = src;
  R->upsrc = s;
  for (k = NARR; k < R->narr && k < NARR + NUPT && R->arrof[k] >= 0; k++)
    if (R->arrof[k] == s && R->upvof[k] == b) return ARRS(R) + k;
  return -k;
}
/* the same, or a new one, which loop 'h' (-2: all) wants for 'want' */
static int upslot (TR *R, int pc, int b, int want, int h) {
  int k;
  if (R->narr <= NARR) return -1;
  k = upslot1(R, pc, srcof(R, CT(R, pc)->off - 1), b);
  if (k >= 0) return k;
  if (-k == NARR + NUPT || !want || R->mode != M_ANALYZE) return -1;
  k = -k;
  R->arrof[k] = (short)R->upsrc; R->upvof[k] = (unsigned char)b;
  for (pc = R->h; pc < R->vn; pc = NEXT(R, pc))
    if (inr(R, pc) && (h == -2 || R->loop[pc] == h))
      AIN(R, pc)[ARRS(R) + k] = AOUT(R, pc)[ARRS(R) + k] = (unsigned char)want;
  return ARRS(R) + k;
}

/* the closure that the GETUPVAL at 'pc' and the GETTABLE after it are known to give
   ('getfact'), or NULL */
static const LClosure *known2 (TR *R, int pc) {
  Instruction i = R->code[pc], j = R->code[pc + 1];
  int a = GETARG_A(i), is;
  const LClosure *g;
  return (GET_OPCODE(i) == OP_GETUPVAL && R->ctxof[pc] &&
          GET_OPCODE(j) == OP_GETTABLE && (R->plan[pc + 1] == P_TM ||
          R->plan[pc + 1] == P_GETKEY) && GETARG_A(j) == a &&
          GETARG_B(j) == a && GETARG_C(j) != a &&
          (is = factof(R, CT(R, pc)->off - 1, LY_IS)) < MAXFACTS &&
          hasfact(R, ROOM(R), getfact(R, pc + 1, (uint32_t)GETARG_B(i),
                                      R->layout[is].key, &g))) ? g : NULL;
}

/* GETUPVAL of an inlined callee: its closure is in the slot before its
   frame; when the upvalue is a slot of the region's frames, tier 1 goes on.  A
   number stays in a register for the next turns of the loop */
static int lowgetupval_c (TR *R, int pc) {
  Instruction i = R->code[pc];
  int a = GETARG_A(i), f = CT(R, pc)->off - 1, d = 0;
  const TValue *v;
  Item *t;
  Ref w;
  int ty = desttype(R, pc, a), k = -1, r, to = (R->into >= 0) ? R->into : a;
  int is = factof(R, f, LY_IS);
  if (is < MAXFACTS)
    is = layoutof(R, (uint32_t)GETARG_B(i), R->layout[is].key, LY_FROM);
  if (ty == TY_TAB && to == a) ty = 0;
  if (ty != 0 && to == a) k = upslot(R, pc, GETARG_B(i), W_NUM, R->loop[pc]);
  if (k >= 0 && (R->cur[k] & ST_REG) && TYPE(R->cur[k]) == ty) {
    countuse(R, k);
    return def(R, a, ty, &d) && (R->mode != M_EMIT ||
           (movereg(R, ty, d, R->creg[k]) && stdef(R, a, ty, d))) && fall(R, pc + 1);
  }
  if (!killcopies(R, to) || (f = memof(R, f)) < 0) return 0;
  if (ty == 0 && to == a && (AOUT(R, pc)[a] & W_FUN) && findfb(R, pc, a, 0) == NULL &&
      (v = upval(R, pc)) != NULL && ttislcf(v)) {  /* a builtin: only compared */
    if (!(t = chk(R, JIT_ST_t2_ufn_c, a, newslow(R, pc, 0)))) return 0;
    t->rb = SLOTS(f); t->uvb = UPVOFF(GETARG_B(i)); t->pc0 = ADDR(fvalue(v));
    if (!setfn(R, a, fvalue(v))) return 0;
    R->selff |= FACT(is);
    return fall(R, pc + 1);
  }
  w = newslow(R, pc, ty != 0 && !luaJ_mutated("t2.upv.learn"));
  if (ty != 0 && !def(R, to, ty, &d)) return 0;
  if (!(t = chk(R, ty == 0 ? JIT_ST_t2_upm_c : stidx("t2_up%c_c_%d", TYC(ty), d), to, w)))
    return 0;
  t->rb = SLOTS(f);
  t->uvb = UPVOFF(GETARG_B(i));
  if (k >= 0 && (r = setreg(R, k, ty, 0)) >= 0 && R->mode == M_EMIT &&
      !movereg(R, ty, r, d)) return 0;
  if (R->mode == M_EMIT && ty != 0 && !stdef(R, to, ty, d)) return 0;
  if (ty == 0) { R->cur[to] = (to == a) ? 0 : ST_OK; R->selff = FACT(is); }
  if (!copyinto(R, pc)) return 0;
  if (to != a) newfact(R, srcof(R, a), is);  /* (of the kept value, too) */
  return fall(R, pc + 1);
}
