/*
** $Id: ljit_r_blt.h $
** Part of the region compiler (ljit_r_tr.c includes it):
** code for the builtin functions of the libraries and for
** iterators
** See Copyright Notice in lua.h
*/

/*
** Global C functions.  As with methods, what GETTABUP finds is compared with
** the function expected, and that is a fact about the table (an upvalue) or
** about the inlined closure whose upvalue has it, until any string key or
** upvalue is set.  The next GETTABUP does not look it up.  (Also of a field of
** a global table: 'fuselib')
*/

/* that fact, for what the GETTABUP at 'pc' gets and a call wants; the slot it
   is about in '*s'; or MAXFACTS */
static int globfact (TR *R, int pc, int *s, const TValue **v) {
  Instruction i = R->code[pc];
  int a = GETARG_A(i), b = GETARG_B(i), in = R->ctxof[pc] > 0, ty;
  int two = R->open[pc], k;
  *s = in ? srcof(R, CT(R, pc)->off - 1) : R->nr + b;
  if ((!two && !(AOUT(R, pc)[a] & W_FUN)) || findfb(R, pc, a, 0) != NULL ||
      (*v = specdef(R, pc + two, 0, &ty)) == NULL || !ttislcf(*v)) return MAXFACTS;
  k = layoutcl(R, in ? (uint32_t)b + 1 : 0, fieldkey(CT(R, pc)->p, i),
               two ? fieldkey(CT(R, pc)->p, R->code[pc + 1]) : NULL,
               LY_GLOBAL, (const LClosure *)(uintptr_t)fvalue(*v));
  if (k < MAXFACTS) lookedup(R, k, pc);
  return k;
}

/* after the GETTABUP at 'pc': its value is in slot A, the function ('fn') or not
   yet compared with it */
static int foundglob (TR *R, int pc, int fn) {
  int a = GETARG_A(R->code[pc]), s;
  const TValue *v;
  Item *t;
  int i = globfact(R, pc, &s, &v);
  if (i == MAXFACTS && !fn) return 1;
  if (!fn) {
    if (!(t = chk(R, JIT_ST_t2_chkfn, a, newexit(R, EX_GUARD, pc + 1, pc, a, 0))))
      return 0;
    t->pc0 = ADDR(fvalue(v));
  }
  newfact(R, s, i);
  R->selff = FACT(layoutof(R, 0, (const void *)(uintptr_t)fvalue(v), 0));
  return 1;
}

/* the pseudo-slot with the table that the upvalue of the access at 'pc' has,
   of an inlined closure, in a register from now on; or -1; -2: error */
static int uptslot (TR *R, int pc) {
  Instruction i = R->code[pc];
  int f = CT(R, pc)->off - 1, k, d;
  Item *t;
  int b = SETSFIELD(i) ? GETARG_A(i) : GETARG_B(i);
  if (bakedsite(R, pc) == 0 || (k = upslot(R, pc, b, W_TAB, -2)) < 0) return -1;
  if ((R->cur[k] & ST_REG) && TYPE(R->cur[k]) == TY_TAB) return k;
  if ((f = memof(R, f)) < 0) return -2;
  if ((d = setreg(R, k, TY_TAB, 0)) < 0) return -1;
  if (R->mode == M_EMIT) {
    R->cur[k] = 0;  /* (state at the check) */
    t = chk(R, stidx("t2_upt_c_%d", d), 0, newslow(R, pc, 0));
    if (t == NULL) return -2;
    t->rb = SLOTS(f); t->uvb = UPVOFF(b);
    setreg(R, k, TY_TAB, 0);
  }
  return k;
}

/* the holes of a check of the one or two lookups at 'pc', whose function is 'fn' */
static int bakelib (TR *R, Item *t, int pc, lua_CFunction fn) {
  const TValue *env = upval(R, pc);
  uint64_t c[4] = {ADDR(KEYOF(R, pc)), 0, 0, 0};
  if (R->mode != M_EMIT) return 1;
  bake(t, bakedsite(R, pc), fn);
  if (R->open[pc]) {
    c[1] = ADDR(KEYOF(R, pc + 1));
    bakenode(t, 1, bakedsite(R, pc + 1));
  }
  if (env != NULL && ttistable(env) && (!R->open[pc] || ISTABLENAME(R, pc)))
    c[2] = ADDR(hvalue(env));
  c[3] = seenat(R);
  t->uvb = UPVOFF(GETARG_B(R->code[pc]));
  return (t->kc = poolk(R, c, 4)) >= 0;
}

/* the check of what 'g' gives to node 'm', on an edge to it (EMIT) */
static int checkgiven (TR *R, int m, const Given *g, unsigned all) {
  const Layout *y = &R->layout[g->f];
  int s = srcof(R, g->s), pc = y->pc, it;
  Facts *f = R->nodes[m].facts;
  Ref x;
  if (!(f[g->s] & FACT(g->f)) && (g->c == g->f || !(f[ROOM(R)] & FACT(g->c))))
    return 1;  /* (the loop takes it away) */
  if (luaJ_mutated("t2.given.check")) return 1;
  if (ISVT(R->cur[s])) {
    f[g->s] &= ~FACT(g->f); f[ROOM(R)] &= ~FACT(g->c);
    return R->weak = 1;
  }
  x = newexit(R, EX_GUARD, R->nodes[m].pc, pc, GETARG_A(R->code[pc]), FB_GIVEN);
  if (y->ty == LY_GLOBAL) {
    Item *t = chk(R, JIT_ST_tm_blibe, 0, x);
    return t != NULL && bakelib(R, t, pc, (lua_CFunction)(uintptr_t)y->cl);
  }
  if (ISTYPED(y)) {
    int k, sized = 0, st = R->cur[s], t = ISCR;
    for (k = 0; k < g - R->given; k++)
      sized |= (all >> k & 1) && R->given[k].s == g->s && (f[g->s] & FACT(R->given[k].f))
               && ISTYPED(&R->layout[R->given[k].f]) &&
               (R->layout[R->given[k].f].nc & 0xff) == (y->nc & 0xff);
    if ((st & ST_REG) && TYPE(st) == TY_TAB) t = R->creg[s];
    else if (TYPE(st) == TY_TAB) { if (!ldslot(R, TY_TAB, ISCR, s)) return 0; }
    else if (!flush1(R, s) || (it = loaditem(R, s, TY_TAB, 0, ISCR)) < 0 ||
             !exititem(R, it, x)) return 0;
    it = newitem(R, stidx("tm_bk%c%c_%d", "ck"[sized], TYC(y->ty), t));
    if (!exititem(R, it, x)) return 0;
    bake(&R->items[it], y->nc,  /* (the code of a GETTABLE does not name it) */
         luaJ_mutated("t2.given.key") ? KEYOF(R, pc) : y->key);
    return 1;
  }
  if (s >= R->nr) {
    if (!R->cur[s] && R->alias &&
        !exititem(R, upvitem(R, JIT_ST_tr_upok, s), x)) return 0;
    R->cur[s] = R->cur[s] ? R->cur[s] : ST_OK;
  }
  else if ((s = memof(R, s)) < 0) return 0;
  return chkclass(R, pc, s, y->cl, classof(R, pc, GETARG_B(R->code[pc])), 0, x);
}

static int lowgetglob (TR *R, int pc) {
  Instruction i = R->code[pc];
  int a = GETARG_A(i), f = CT(R, pc)->off - 1, s, in = R->ctxof[pc] > 0;
  int two = R->open[pc], next = pc + 1 + two;
  const TValue *v;
  Item *t;
  int k = globfact(R, pc, &s, &v), fun = (AOUT(R, pc)[a] & W_FUN) && R->into < 0;
  int fn = two || (k < MAXFACTS && R->into < 0 && bakedsite(R, pc) != 0 &&
                   findfb(R, pc, a, FB_NODE) == NULL);  /* (its node is known) */
  if (hasfact(R, s, k)) return setfn(R, a, fvalue(v)) && fall(R, next);
  if (!in && !fn)
    return fun ? memop(R, pc) : lowgetfield(R, pc);
  if (!two && !fun && (R->upt = uptslot(R, pc)) != -1)
    return R->upt >= 0 && lowgetfield(R, pc);
  /* of an inlined callee: where its cache says, or tier 1 goes on */
  if (!killcopies(R, a) || (in && (f = memof(R, f)) < 0)) return 0;
  if (!(t = chk(R, !fn ? JIT_ST_tm_bglobal : in ? stidx("tm_blib%c", "gc"[two])
                                                : stidx("tm_blib%s", two ? "" : "f"),
                a, leavenode(R, pc)))) return 0;
  t->rb = in ? SLOTS(f) : 0;
  if (fn) { if (!bakelib(R, t, pc, fvalue(v))) return 0; }
  else {
    bake(t, bakedsite(R, pc), KEYOF(R, pc));
    t->uvb = UPVOFF(GETARG_B(i));
  }
  if (!in && !R->cur[s]) R->cur[s] = ST_OK;
  R->cur[a] = 0;
  return foundglob(R, pc, fn) &&  /* (kept: 'uptslot' found no register) */
         keepmem(R, a) && copyinto(R, pc) && fall(R, next);
}

/* the checks that hold for every inlined call of the region until the next
   bridge: it is valid, and has the stack slots and CallInfos these may need */
static int room (TR *R, int mut) {
  int c, k, size = R->selftop, dep = 1, mm = 0, other = 0, level = 0;
  const char *kind = "";
  Item *t;
  Ref x = newexit(R, EX_T1, R->pc, 0, 0, 0);
  R->cur[ROOM(R)] = ST_ROOM;
  if (R->mode != M_EMIT) return 1;
  for (k = 1; k < R->nctx; k++) {
    Ctx *y = &R->ctx[k];
    int n = (y->mm && y->at == y->callpc ? y->off + 2 : CALLTOP(R, y->at)) +
            y->p->maxstacksize;
    if (y->dup) continue;
    if (y->va)
      n = y->off + y->p->maxstacksize + y->va;  /* (for '...': see OP_VARARG) */
    if (y->pcall && n < y->off + 1 + LUA_MINSTACK)
      n = y->off + 1 + LUA_MINSTACK;  /* (the C frame of 'pcall') */
    if (n > size) size = n;
    c = y->depth + (y->level && !luaJ_mutated("t2.level.room"));
    if (c > dep) dep = c;
    mm |= y->mm | y->pcall;
    other |= (y->p != R->p);
    level |= y->level;
  }
  if ((R->nv > 0 || R->nroom > 0) && size < R->nr) size = R->nr;
  if (luaJ_mutated("t2.room.alive")) other = 0;
  if (mm) kind = "c";
  else if (!other)  /* (its own Proto is alive) */
    kind = (dep == 1 && (hasfact(R, ROOM(R), layoutof(R, 0, NULL, LY_CI)) ||
                         luaJ_mutated("t2.room.next"))) ? "n" : "s";
  if (!(t = put(R, stidx("tr_room%s_%d", kind, dep), 0))) return 0;
  t->a = SLOTS(size);
  t->pc1 = mut ? ADDR(&R->r->owner) : ADDR(&R->r->entry);
  t->x1 = x;
  if (x.v >= 0) R->exits[x.v].room = NEEDROOM(size, dep);
  if (R->nv > 0 || R->nroom > 0 ||  /* (tier 1 never makes it) */
      level) R->r->nlack = T2_LACKS;  /* (the last call of a recursion lacks it) */
  return 1;
}

static int leave (TR *R, int pc);
static int chkcfn (TR *R, int a, lua_CFunction fn, Ref w);

/* a call of a table with a '__call' function: that one goes to a slot above the
   arguments first, for all checks come before slots change */
static int lowcallmm (TR *R, int pc, const Ctx *c) {
  int a = GETARG_A(R->code[pc]), n = GETARG_B(R->code[pc]), f = CMSLOT(R, pc), m, i, k;
  if (!flush1(R, srcof(R, a)) || !killslots(R, f, f + 1) || (m = memof(R, a)) < 0 ||
      !chkoper(R, pc, f, m, 0, c->mmnode, c->p, TM_CALL) ||
      !foundmm(R, pc, c, srcof(R, a), f, 1)) return 0;
  for (k = 1; k < n; k++) {  /* a tail call goes down, another one up */
    i = (c->at != c->callpc) ? k : n - k;
    if (!copyslot(R, FUN0(c) + i, a + i - !luaJ_mutated("t2.cm.arg"))) return 0;
  }
  return copyslot(R, FUN0(c), f);
}

/* the parameters of 'c' that get no argument */
static int nils (TR *R, const Ctx *c) {
  int i;
  for (i = NARGS(R, c); i < c->p->numparams && !luaJ_mutated("t2.inl.nil"); i++)
    if (!setnil(R, c->off + i)) return 0;
  return 1;
}

/* a Lua call that continues in the callee's code: R[A] still is a closure
   of the same function, or of one of several ('alt'): then a jump to its code,
   past the checks of its upvalues if it has some.  This does not change before
   the next bridge or a store to the slot */
static int lowinline (TR *R, int pc) {
  int x = R->inl[pc], a = GETARG_A(R->code[pc]), s = srcof(R, a), i, it, k;
  Ctx *c = &R->ctx[x];
  Item *t;
  if (ISVT(R->cur[a])) return leave(R, pc);  /* (a new table is no function) */
  if (R->ctx[x].pcall && R->ctx[x].callpc == pc &&
      !chkcfn(R, a - 1, luaJ_pcall,
        newexit(R, EX_GUARD, pc, pc, a - 1, 0))) return 0;
  if (!R->cur[ROOM(R)] && !room(R, luaJ_mutated("t2.call.valid"))) return 0;
  if (R->ctx[x].cm) { if (!lowcallmm(R, pc, c = &R->ctx[x])) return 0; goto nils; }
  for (i = x; i != 0 && !hasfact(R, s, layoutof(R, 0, R->ctx[i].p, 0)); )
    i = R->ctx[i].alt;
  if (i != 0) x = i;
  else for (k = x; k != 0 && c->alt; k = R->ctx[k].alt)  /* (for all of them) */
    if (!nils(R, &R->ctx[k])) return 0;
  s = srcof(R, a);
  for (c = &R->ctx[x]; i == 0 && c->alt != 0; c = &R->ctx[c->alt]) {
    Facts known[256];
    Ref to;
    k = memof(R, a);  /* one of several functions */
    memcpy(known, R->facts, (size_t)R->ns * sizeof(Facts));
    if (k < 0 || !(t = put(R, JIT_ST_tr_isfn, k))) return 0;
    t->pc0 = ADDR(c->p);
    it = R->nitems - 1;
    if (c->nups && R->mode == M_EMIT && !jump(R, ref(K_NEXT, 0))) return 0;
    if (!chkups(R, pc, c, s, a) || !branch(R, c->start, 0, &to)) return 0;
    if (R->mode == M_EMIT) {
      R->items[it].target = c->nups ? ref(K_ITEM, it + 2) : to;
      if (c->nups && !jump(R, to)) return 0;
      if (c->nups) R->items[it + 1].target = ref(K_ITEM, R->nitems);
    }
    memcpy(R->facts, known, (size_t)R->ns * sizeof(Facts));  /* (of its copies too) */
  }
  i = layoutof(R, 0, c->p, 0);
  if (!hasfact(R, s, i)) {
    k = (s >= R->nr) ? s : memof(R, a);
    if (k < 0 || !(t = chk(R, s >= R->nr ? JIT_ST_tr_chkfnu : JIT_ST_tr_chkfn, k,
                           newguard(R, pc, 0)))) return 0;
    t->pc0 = ADDR(c->p);
    newfact(R, s, i);
  }
  if (R->mode == M_ANALYZE) c->src = (c->src == 0 || c->src == s + 1) ? s + 1 : -1;
  if (!chkups(R, pc, c, s, a)) return 0;
  if (GET_OPCODE(R->code[pc]) == OP_TFORCALL) {
    if (!copyslot(R, a + 5, a + 3) || !copyslot(R, a + 4, a + 1) ||
        !copyslot(R, a + 3, a)) return 0;
  }
  if (c->at != c->callpc)  /* a tail call: down to where the frame is */
    for (i = 0; i < GETARG_B(R->code[pc]); i++)
      if (!copyslot(R, FUN0(c) + i, a + i)) return 0;
nils:
  if (c->pcall && c->at == c->callpc) {
    newvalues(R, a - 1, a);
    if (!defmem(R, a - 1) || !put(R, JIT_ST_tr_istrue, a - 1)) return 0;
  }
  return nils(R, c) && fall(R, c->start);
}

/* TFORLOOP after an iterator that is inlined */
static int lowtforloop (TR *R, int pc) {
  int a = GETARG_A(R->code[pc]) + 3, ty = TYPE(R->cur[srcof(R, a)]);
  int t = tgt(R, pc, JIT_HOLE_TARGET);
  Ref x;
  if (ty == TY_UNK && !luaJ_mutated("t2.iter.nil") &&
      (!flush1(R, a) || !branch(R, pc + 1, 0, &x) ||
       !chk(R, JIT_ST_tr_notnil, a, x))) return 0;
  return jumpback(R, t);
}

static int lowsetupval (TR *R, int pc) {
  Instruction i = R->code[pc];
  int a = GETARG_A(i), v = R->nr + GETARG_B(i), d, ty;
  Opnd x;
  if (!killcopies(R, R->nr)) return 0;  /* (first: 'a' may be one) */
  if (!inreg(R, a) || TYPE(R->cur[srcof(R, a)]) == TY_TAB)
    return memop(R, pc);
  regopnd(R, &x, a);
  ty = x.ty;
  if (R->mode == M_EMIT &&
      t1item(R, stidx("tm_setup%c_%d", TYC(ty), x.reg), pc,
             newslow(R, pc, 0)) < 0) return 0;
  forgetupv(R);
  if (WANTS(AOUT(R, pc)[v], ty)) {
    d = setreg(R, v, ty, 0);
    if (R->mode == M_EMIT && d >= 0 &&
        !nload(R, ty, d, &x)) return 0;
  }
  return fall(R, pc + 1);
}

/* SETUPVAL of an inlined callee */
static int lowsetupval_c (TR *R, int pc) {
  Instruction i = R->code[pc];
  int a = GETARG_A(i), f = CT(R, pc)->off - 1, reg, d;
  int k = upslot(R, pc, GETARG_B(i), 0, 0);
  Item *t;
  Opnd x;
  if (!killcopies(R, R->nr) || (f = memof(R, f)) < 0) return 0;
  reg = inreg(R, a) && TYPE(R->cur[srcof(R, a)]) != TY_TAB;
  if (!reg && !flush1(R, a)) return 0;
  if (reg) regopnd(R, &x, a);
  else R->upfn |= (R->mode == M_ANALYZE);
  if (!(t = chk(R, reg ? stidx("t2_setup%c_%d", TYC(x.ty), x.reg) : JIT_ST_t2_setupm,
                a, newslow(R, pc, 0)))) return 0;
  t->rb = SLOTS(f);
  t->uvb = UPVOFF(GETARG_B(i));
  forgetupv(R);
  if (k >= 0 && reg && WANTS(AOUT(R, pc)[k], x.ty) &&
      (d = setreg(R, k, x.ty, 0)) >= 0 && R->mode == M_EMIT &&
      !nload(R, x.ty, d, &x)) return 0;
  return fall(R, pc + 1);
}

static int lowforloop (TR *R, int pc) {
  int a = GETARG_A(R->code[pc]), h = tgt(R, pc, JIT_HOLE_TARGET);
  int ty = TYPE(R->cur[a + 1]), d;
  Item *t;
  int cv = (R->cend == pc) ? R->cur[CARRY(R)] : 0;
  Ref rb;
  Opnd c, v;
  if (cv) R->cur[CARRY(R)] = 0;
  if (ty == TY_UNK) ty = peek(R, a + 1);
  if (ty != TY_INT) return memop(R, pc);
  if (!killcopies(R, a + 2)) return 0;
  if (inr(R, h) && (AIN(R, h)[a] & W_NUM) && peek(R, a) == TY_INT &&
      peek(R, a + 2) == TY_INT) {  /* count and index in registers */
    int di, cm, im;
    if (!flush1(R, a + 1)) return 0;
    if (TYPE(R->cur[a + 1]) != TY_INT) {
      if (R->mode == M_EMIT &&
          !typeditem(R, a + 1, TY_INT, 0, -1, pc, a + 1, 0)) return 0;
      R->cur[a + 1] = TY_INT;
    }
    if ((cv & ST_REG) && !nextcarry(R, pc, cv)) return 0;
    if (!opreg(R, &c, a, a) || !opreg(R, &v, a + 2, a + 2)) return 0;
    /* without registers for both the count stays in its slot, and maybe the
       index */
    im = R->mode == M_EMIT && outreg(R, a + 2, TY_INT) < 0;
    cm = R->mode == M_EMIT && (im || outreg(R, a, TY_INT) < 0);
    if (cm ? !flush1(R, a) || !killcopies(R, a) : !def(R, a, TY_INT, &d))
      return 0;
    if (cm) R->cur[a] = TY_INT;
    if (R->mode == M_MARK)  /* (it costs little there: 't2_forloopm') */
      R->wwt[webfind(R, WOUT(R, R->n, a))] -= 2 * R->w;
    if (im ? !flush1(R, a + 2) : !def(R, a + 2, TY_INT, &di)) return 0;
    if (im) R->cur[a + 2] = TY_INT;
    if (R->mode == M_EMIT &&
        ((!cm && !iload(R, d, &c)) || (!im && !iload(R, di, &v)))) return 0;
    if (!branch(R, h, 0, &rb)) return 0;
    if (!(t = chk(R, im ? JIT_ST_t2_forloopm_m : cm ? stidx("t2_forloopm_%d", di) :
                     stidx("t2_forloop_%d_%d", d, di), a,
                  newexit(R, EX_INTERP, h, 0, 0, 0)))) return 0;
    t->rb = SLOTS(a + 1);
    t->target = rb;
    t->cont = ref(K_ITEM, R->nitems);
    return fall(R, pc + 1);
  }
  return memop(R, pc);
}

/* the start of a loop over integers with step 1 or -1 */
static int lowforprep (TR *R, int pc) {
  int a = GETARG_A(R->code[pc]), d, di, k;
  Item *t;
  State s[2];
  int down = stepone(R, pc) < 0;
  Opnd x, y, step, *lo = down ? &y : &x, *hi = down ? &x : &y;
  if (!opreg(R, &x, a, a) || !opreg(R, &y, a + 1, a + 1)) return 0;
  memcpy(s, R->cur + a, sizeof(s));
  for (k = a; k < a + 2 && R->mode != M_EMIT; k++)  /* no turn: to the slots */
    if (R->cur[k] & ST_REG) R->cur[k] = (State)noreg(R, k, R->cur[k]);
  if (!cmpjump(R, pc, "le", lo, hi, 0, tgt(R, pc, JIT_HOLE_TARGET), -1)) return 0;
  memcpy(R->cur + a, s, sizeof(s));
  if (!killslots(R, a, a + 3)) return 0;
  if (R->mode == M_EMIT) {  /* the count, in the scratch register */
    if (!iload(R, ISCR, hi)) return 0;
    if (lo->mem ? slotitem(R, JIT_ST_t2_iop_sub_5_m, lo->slot) < 0 :
                  newitem(R, stidx("t2_iop_sub_5_%d", lo->reg)) < 0) return 0;
  }
  if (!def(R, a + 2, TY_INT, &di) || !def(R, a, TY_INT, &d)) return 0;
  R->cur[a + 1] = TY_INT;
  if (R->mode == M_EMIT) {
    opimm(&step, down ? -1 : 1);
    if (R->cur[a + 2] & ST_REG) { if (!iload(R, di, &x)) return 0; }
    else if (!x.mem) { if (!storeslot(R, TY_INT, x.reg, a + 2)) return 0; }
    else if (!(t = put(R, JIT_ST_t2_movemem, a + 2))) return 0;
    else t->rb = SLOTS(x.slot);
    if (!((R->cur[a] & ST_REG) ? movereg(R, TY_INT, d, ISCR) :
                                 storeslot(R, TY_INT, ISCR, a)) ||
        !iload(R, ISCR, &step) || !storeslot(R, TY_INT, ISCR, a + 1)) return 0;
  }
  return fall(R, pc + 1);
}

/* (EMIT) the least ('m': MO_MIN) or the greatest of the 'n' operands 'o', all
   of type 'ty', into register 'd' */
static int minmax (TR *R, int m, int ty, int d, const Opnd *o, int n) {
  const char *op = (m == MO_MIN) ? "min" : "max";
  int k, first, t = (ty == TY_FLT) ? 7 : d;
  int c = 0;  /* the one to start with */
  if (ty == TY_FLT) {  /* in order: NaNs, 0.0 and -0.0 */
    if (!floadf(R, 7, &o[0])) return 0;
  }
  else {  /* any order; 'd' may be the register of some */
    while (c < n - 1 && (o[c].mem || o[c].reg != d)) c++;
    if (!iload(R, d, &o[c])) return 0;
  }
  for (first = 1; first >= 0; first--) {  /* first the others in 'd' */
    for (k = 0; k < n; k++) {
      if (k == c || (ty == TY_INT && !o[k].mem && o[k].reg == d) != first)
        continue;
      if ((o[k].mem
           ? slotitem(R, stidx("t2_%c%s_%d_m", TYC(ty), op, t), o[k].slot)
           : newitem(R, stidx("t2_%c%s_%d_%d", TYC(ty), op, t, o[k].reg))) < 0)
        return 0;
    }
  }
  return ty == TY_INT || movereg(R, TY_FLT, d, 7);
}

/* a builtin at 'pc': its real call would neither allocate a CallInfo (after
   those of the callees around it) nor grow the stack ('precallC').  Checked for
   all calls of the region that stay calls (up to 'bitop', and 'bidep' callees
   deep) at once: a fact of the pseudo-slot ROOM until the next bridge.  What is
   missing is made at the exit, or it might be missing for ever */
static int builtinroom (TR *R, int pc, int top) {
  int d = CT(R, pc)->depth;
  int k = layoutof(R, (uint32_t)R->bitop, R, LY_ROOM + R->bidep);
  Item *t;
  Ref w;
  if (hasfact(R, ROOM(R), k)) return 1;
  if ((top > R->bitop || d > R->bidep) && !luaJ_mutated("t2.bi.room"))
    return fail(R, "room");
  newfact(R, ROOM(R), k);
  if (R->mode != M_EMIT) return 1;
  R->alone = 1;
  w = newslow(R, pc, 0);
  R->alone = 0;
  if (!(t = chk(R, stidx("t2_room_%d", R->bidep + 1), 0, w))) return 0;
  if (w.v >= 0)
    R->exits[w.v].room = NEEDROOM(R->bitop + LUA_MINSTACK, R->bidep - d + 1);
  t->a = SLOTS(R->bitop + LUA_MINSTACK);
  return 1;
}

/* slot 'a' has the C function 'fn'; 'w': slow path */
static int chkcfn (TR *R, int a, lua_CFunction fn, Ref w) {
  int k, s = srcof(R, a), i = layoutof(R, 0, (const void *)(uintptr_t)fn, 0);
  Item *t;
  if (hasfact(R, s, i)) return 1;
  k = (s >= R->nr) ? s : memof(R, a);
  if (k < 0 || !(t = chk(R, k >= R->nr ? JIT_ST_t2_chkfnu : JIT_ST_t2_chkfn, k, w)))
    return 0;
  t->pc0 = ADDR(fn);
  newfact(R, s, i);
  return 1;
}

/* the call at 'q', done for the instruction at 'pc', is one of 'fn', and there
   is room for it.  '*w': slow path */
static int chkcall (TR *R, int pc, int q, lua_CFunction fn, Ref *w) {
  *w = newslow(R, pc, 0);
  return chkcfn(R, GETARG_A(R->code[q]), fn, *w) &&
         builtinroom(R, pc, CALLTOP(R, q));
}

/* the same for the C function that TFORCALL calls */
static int chkiter (TR *R, int pc, lua_CFunction fn, Ref w) {
  int a = GETARG_A(R->code[pc]), f = layoutof(R, 0, R, LY_CCALLS);
  if (!chkcfn(R, a, fn, w) || !builtinroom(R, pc, a + 6)) return 0;
  if (hasfact(R, ROOM(R), f)) return 1;
  newfact(R, ROOM(R), f);
  return chk(R, JIT_ST_tr_ccalls, 0, w) != NULL;
}

/* assert(v, ...) of a true value: its arguments are its results */
static int lowassert (TR *R, int pc) {
  int q = assertat(R, pc);
  Instruction i = R->code[q];
  int a = GETARG_A(i), b = GETARG_B(i), c = GETARG_C(i), k;
  Ref w;
  if (!chkcall(R, pc, q, R->fns[MO_ASSERT], &w)) return 0;
  if (q == pc && TYPE(R->cur[srcof(R, a + 1)]) == TY_UNK &&  /* (else it is true) */
      ((k = memof(R, a + 1)) < 0 || !chk(R, JIT_ST_tr_true, k, w))) return 0;
  for (k = 0; k < c - 1; k++)
    if (!(k < b - 1 ? copyslot(R, a + k, a + k + 1) : setnil(R, a + k))) return 0;
  return fall(R, q + 1);
}

/* x / y of integers and the call of math.floor two instructions later (see
   'fusediv').  Nothing reads the slot of the quotient */
static int lowdivfl (TR *R, int pc, Opnd *x, Opnd *y) {
  int q = pc + 2, a = GETARG_A(R->code[q]), s, it, d;
  Ref w;
  for (s = a + 1; s <= a + 2 && s < R->nr; s++)
    if (!killcopies(R, s)) return 0;
  if ((!x->isk && !opreg(R, x, x->slot, a + 1)) ||
      (!y->isk && !opreg(R, y, y->slot, a + 1)) || !samediv(R, pc, 0, y)) return 0;
  if (!chkcall(R, pc, q, R->fns[MO_FLOOR], &w)) return 0;
  R->pc = q;
  for (s = a + 1; s <= a + 2 && s < R->nr; s++) R->cur[s] = 0;
  if (!def(R, a, TY_INT, &d)) return 0;
  if (R->mode == M_EMIT) {
    it = R->nitems;
    if (!iarith(R, "fdiv", 0, d, x, y)) return 0;
    for (; it < R->nitems; it++) R->items[it].x0 = w;
    if (!stdef(R, a, TY_INT, d) || !settop(R, q, a + 1)) return 0;
  }
  return fall(R, q + 1);
}

/* string.sub(s, i, i), a string of one character, when there is one */
static int lowchar (TR *R, int pc) {
  int a = GETARG_A(R->code[pc]), s;
  Ref w;
  Item *t;
  Opnd o;
  if (srcof(R, a + 2) != srcof(R, a + 3)) return fail(R, "two positions");
  if (!chkstr(R, a + 1, newexit(R, EX_GUARD, pc, pc, a + 1, FB_NODE)) ||
      !opreg(R, &o, a + 2, a)) return 0;
  if (!chkcall(R, pc, pc, R->fns[MO_SUB], &w) ||
      (s = memof(R, a + 1)) < 0 || !defmem(R, a)) return 0;
  if (R->mode == M_EMIT) {
    if (o.mem && !iload(R, o.reg = 5, &o)) return 0;
    if (!(t = chk(R, stidx("tr_schar_%d", o.reg), a, w))) return 0;
    t->rb = SLOTS(s);
  }
  return settop(R, pc, a + 1) && fall(R, pc + 1);
}

/* string.sub(s, i [, j]) */
static int lowsub (TR *R, int pc) {
  int a = GETARG_A(R->code[pc]), s, e = a, three = GETARG_B(R->code[pc]) == 4;
  Ref w;
  Item *t;
  Opnd o, j;
  if (three && ischar(R, pc)) return lowchar(R, pc);
  if (!chkstr(R, a + 1, newexit(R, EX_GUARD, pc, pc, a + 1, FB_NODE)) ||
      !opreg(R, &o, a + 2, a) || (three && !opreg(R, &j, a + 3, a))) return 0;
  if (!chkcall(R, pc, pc, R->fns[MO_SUB], &w) || (s = memof(R, a + 1)) < 0 ||
      (three && (e = memof(R, a + 3)) < 0) || !defmem(R, a)) return 0;
  if (R->mode == M_EMIT) {
    if (!iload(R, ISCR, &o) ||
        !(t = chk(R, stidx("tm_sub_5_%d", floatsused(R)), a, w))) return 0;
    t->a = SLOTS(s); t->rb = SLOTS(e); t->pc0 = three ? 0 : ~(uint64_t)0;
  }
  return settop(R, pc, a + 1) && fall(R, pc + 1);
}

static int lowmath (TR *R, int pc) {
  int a = GETARG_A(R->code[pc]), d, i, rt, s = 0;
  Ref w = ref(K_NEXT, 0);
  int m = builtin(R, pc, 0), n = GETARG_B(R->code[pc]) - 1;
  Opnd o[6], *b = &o[0];
  if (m == MO_SUB) return lowsub(R, pc);
  if (m == MO_BYTE && !chkstr(R, a + 1, newexit(R, EX_GUARD, pc, pc, a + 1, FB_NODE)))
    return 0;
  for (i = (m == MO_BYTE); i < n; i++)
    if (!opreg(R, &o[i], a + 1 + i, a)) return 0;
  if (!chkcall(R, pc, pc, R->fns[m], &w)) return 0;
  if (m == MO_BYTE && (s = memof(R, a + 1)) < 0) return 0;
  rt = builtins[m].ty ? builtins[m].ty : b->ty;
  if (!def(R, a, rt, &d)) return 0;
  if (R->mode == M_EMIT) {
    int ok, same = 0;  /* (an integer has no floor to push) */
    if (m >= MO_DEG) {
      TValue k;
      setfltvalue(&k, FACTOR(m));
      opk(&o[1], &k);
      ok = fop(R, "mul", d, freg(R, d, b), &o[1]);
    }
    else if (m >= MO_EXP) ok = callflt(R, builtins[m].f, d, b, n > 1 ? &o[1] : NULL);
    else switch (m) {
      case MO_FLOOR: case MO_CEIL:
        same = (b->ty == TY_INT);
        ok = same ? iload(R, d, b) : floadf(R, 7, b) &&
             exititem(R, newitem(R, stidx("t2_f%s_%d_7",
                                m == MO_FLOOR ? "floor" : "ceil", d)), w);
        break;
      case MO_BYTE:
        ok = exititem(R, i = o[1].mem
                           ? slotitem(R, stidx("t2_sbyte_%d_m", d), o[1].slot)
                           : newitem(R, stidx("t2_sbyte_%d_%d", d, o[1].reg)), w);
        if (ok) R->items[i].rb = SLOTS(s);
        break;
      case MO_MIN: case MO_MAX: ok = minmax(R, m, rt, d, o, n); break;
      default:
        ok = (rt == TY_INT)
             ? iload(R, d, b) && newitem(R, stidx("t2_iabs_%d", d)) >= 0
             : floadf(R, d, b) &&
               newitem(R, stidx(m == MO_SQRT ? "t2_fsqrt_%d" : "t2_fabs_%d", d)) >= 0;
    }
    if (!ok || !stdef(R, a, rt, d)) return 0;
  }
  return settop(R, pc, a + 1) && fall(R, pc + 1);
}


/*
** Loops over 'ipairs'.  The call of 'ipairs' (or of 'pairs', with a table that
** has no metatable) with the TFORPREP, and TFORCALL with
** TFORLOOP, are one instruction each.  The item after the index is loaded as by a
** GETTABLE; when there is none, and no metatable, the loop ends (tm_ipnext).
** Until the index is stepped tier 1 can do all of it again.
*/

static int lowipcall (TR *R, int pc) {
  int a = GETARG_A(R->code[pc]), k, next = R->ipair[pc] == 2;
  Ref w;
  Opnd z;
  opimm(&z, 0);
  if (!chkcall(R, pc, pc, next ? luaJ_pairs : luaJ_ipairs, &w)) return 0;
  if (next && ((k = memof(R, a + 1)) < 0 ||
               !chk(R, JIT_ST_tr_nomt, k, newguard(R, pc, FB_RUNS)))) return 0;
  if (!setfn(R, a, next ? luaJ_next : luaJ_ipairsaux)) return 0;
  R->facts[a] = R->selff;
  return setnil(R, a + 2) && (next ? setnil(R, a + 3) : setnum(R, a + 3, &z)) &&
         fall(R, tgt(R, pc + 1, JIT_HOLE_TARGET));
}

static int lowipairs (TR *R, int pc) {
  int a = GETARG_A(R->code[pc]), k = a + 3, v = a + 4, s, t = -1, d = 0, f, it, ty = 0;
  int body = tgt(R, pc + 1, JIT_HOLE_TARGET), two = GETARG_C(R->code[pc]) == 2;
  Ref w = newguard(R, pc, FB_RUNS), wv = w, re;
  State sk, sv;
  Item *n;
  Opnd c, one;
  char ks[24];
  if (!chkiter(R, pc, luaJ_ipairsaux, w) ||
      ((R->cur[v] & PENDING) && !endcopy(R, v)) ||
      !killslots(R, k, v + 1) || (s = memof(R, a + 1)) < 0 ||
      !opreg(R, &c, k, k)) return 0;
  if (c.ty != TY_INT) return fail(R, "index");
  if (two && !tabopnd(R, a + 1, -1, &t)) return 0;
  sk = R->cur[k]; sv = R->cur[v];  /* the loop ends: both are nil */
  R->cur[k] = R->cur[v] = 0;
  if (!branch(R, pc + 2, 0, &re)) return 0;
  R->cur[k] = sk; R->cur[v] = sv;
  if (two && (ty = desttype(R, pc, v)) != 0)
    wv = newexit(R, EX_LOAD, pc, pc, v, 0);
  f = (ty == TY_FLT) ? 7 : ISCR;
  if ((R->mode == M_EMIT && (d = iopnd(R, &c)) < 0) ||
      !(n = chk(R, t < 0 ? stidx("tm_ipnext_%d", d) :
                stidx("tm_ipnext%c_%d_%d_%d", ty ? TYC(ty) : 'm', f, d, t),
                k, t < 0 ? w : wv)))
    return 0;
  n->rb = SLOTS(s);
  n->x1 = newslow(R, pc, 0);  /* (once a loop: nothing to learn) */
  n->x2 = w;
  n->target = re;
  n->cont = ref(K_ITEM, R->nitems);
  if (two) {
    if (ty != 0 ? !def(R, v, ty, &d) : !defmem(R, v)) return 0;
    if (R->mode == M_EMIT) {
      if (t < 0) {
        if (ty != TY_FLT) f = d;
        c.off = 128;  /* the next index */
        if (!keyname(R, ks, &c, t)) return 0;
        it = ty == 0 ? stidx("tm_agetm%s", ks) :
             stidx("tm_aget%c_%d%s", TYC(ty), f, ks);
        if (!(n = chk(R, it, v, wv))) return 0;
        n->ko = 128; n->rb = SLOTS(s);
      }
      if (ty != 0 && (!movereg(R, ty, d, f) || !stdef(R, v, ty, d))) return 0;
    }
  }
  c.off = 127;
  opimm(&one, 1);
  if (!def(R, k, TY_INT, &d) || (R->mode == M_EMIT &&
      (!iload(R, d, &c) || !iop(R, "add", d, &one) ||
       !stdef(R, k, TY_INT, d)))) return 0;
  return jumpback(R, body);
}

/* 'next' as the iterator: key and value go to the slots.  The last node is
   remembered in the site's cache */
static int lowpairs (TR *R, int pc) {
  int a = GETARG_A(R->code[pc]), k = a + 3, s;
  int body = tgt(R, pc + 1, JIT_HOLE_TARGET);
  Ref w = newguard(R, pc, FB_RUNS), x1, re;
  Item *t;
  if (!chkiter(R, pc, luaJ_next, w) ||
      !flush1(R, k) || !killslots(R, k, k + 2) || (s = memof(R, a + 1)) < 0)
    return 0;
  x1 = newslow(R, pc, 0);
  R->cur[k] = R->cur[k + 1] = 0;
  if (!branch(R, pc + 2, 0, &re)) return 0;
  if (!(t = chk(R, JIT_ST_tm_pnext, k, w))) return 0;
  t->rb = SLOTS(s);
  t->pc0 = luaJ_t1hole(R->L, CT(R, pc)->p, pc, JIT_HOLE_NCACHE);
  t->x1 = x1;
  t->target = re;
  t->cont = ref(K_ITEM, R->nitems);
  return jumpback(R, body);
}

/* CLOSE with nothing to close, as after a loop over 'ipairs' */
static int lowclose (TR *R, int pc) {
  return chk(R, JIT_ST_tr_noclose, GETARG_A(R->code[pc]),
             newexit(R, EX_GUARD, pc, pc, CT(R, pc)->off, FB_RUNS)) && fall(R, pc + 1);
}

/* math.min or math.max of an integer and a float (in slot 'f') whose types are
   known: the first operand, unless the other is less, or greater.  Each way goes on
   with its type; one slot has no two registers after a node ('edgereg'), so the
   integer, which is mostly the one to begin with, goes to memory */
static int lowtwomm (TR *R, int pc, int f) {
  int a = GETARG_A(R->code[pc]), ismin = builtin(R, pc, 0) == MO_MIN;
  Opnd x, y;
  Ref w;
  return opreg(R, &x, a + 1, a) && opreg(R, &y, a + 2, a) && killcopies(R, a) &&
         chkcall(R, pc, pc, R->fns[ismin ? MO_MIN : MO_MAX], &w) &&
         cmpjump(R, pc, "lt", ismin ? &y : &x, ismin ? &x : &y, f == a + 2,
                 pc + 1, f) &&
         copyslot(R, a, 2 * a + 3 - f - luaJ_mutated("t2.mix.pick")) &&
         flush1(R, a) && fall(R, pc + 1);
}

/* math.min or math.max of an integer and a float: in the slots */
static int lowmixmm (TR *R, int pc) {
  int a = GETARG_A(R->code[pc]), m = builtin(R, pc, 0), s;
  Item *t;
  int top = a + GETARG_B(R->code[pc]);  /* (where the function pushes) */
  Instruction next = R->code[pc + 1];
  Ref w;
  s = a + 1 + (peekn(R, pc, a + 1) != TY_INT);
  /* (the integer is a variable, as in 'm = math.max(m, x)' from 0 on, or the
     float gets the result, as there from -math.huge on; for an integer that is
     a limit, as in 'math.min(1, x)', the ways would never meet) */
  if (ISTWOMM(R, pc) && (srcof(R, s) != s || (GET_OPCODE(next) == OP_MOVE &&
       GETARG_B(next) == a && GETARG_A(next) == srcof(R, 2 * a + 3 - s))) &&
      peekn(R, pc, s) == TY_INT &&
      peekn(R, pc, 2 * a + 3 - s) == TY_FLT && addmixed(R, a) >= 0)
    return lowtwomm(R, pc, 2 * a + 3 - s);
  for (s = a; s <= top && s < R->nr; s++)
    if (!flush1(R, s) || !killcopies(R, s)) return 0;
  if (!chkcall(R, pc, pc, R->fns[m], &w) ||
      !(t = chk(R, m == MO_MIN ? JIT_ST_tr_mixmin : JIT_ST_tr_mixmax, a, w)))
    return 0;
  t->rb = SLOTS(top);
  R->cur[a] = 0;
  if (top < R->nr) R->cur[top] = 0;
  return settop(R, pc, a + 1) && fall(R, pc + 1);
}

/* what was left out at 'pc' (or its bridge) is to run: in tier 1 */
static int leave (TR *R, int pc) {
  Ref x = newexit(R, R->cold[pc] == 2 ? EX_SLOW : EX_GUARD, pc, pc,
                  CT(R, pc)->off, FB_RUNS);
  return R->mode != M_EMIT || jump(R, x);
}

/* the fact that a slot has the number 'o' > 0, or -1 */
static int numfact (TR *R, const Opnd *o) {
  uint64_t v = l_castS2U(o->i);
  if (o->ty == TY_FLT) memcpy(&v, &o->n, 8);
  if (!(o->n > 0)) return -1;
  return layoutof(R, (uint32_t)o->ty, (const void *)(uintptr_t)v, LY_NUM);
}

/* an operand with such a fact becomes a constant */
static void known (TR *R, Opnd *o) {
  int k;
  if (o->isk || (k = factof(R, o->slot, LY_NUM)) == MAXFACTS) return;
  opimm(o, (lua_Integer)(uintptr_t)R->layout[k].key);
  if ((o->ty = (int)R->layout[k].nc) == TY_FLT) memcpy(&o->n, &o->i, 8);
}

/* A divisor known becomes a constant.  Is 'x / y' or 'x ^ y' one, too (2 ^ 5, of an
   argument)?  Then that is 'x' */
static int divisor (TR *R, int pc, Opnd *x, Opnd *y) {
  OpCode op = GET_OPCODE(R->code[pc]);
  Opnd b = *x;
  int isdiv = (op == OP_DIV || op == OP_DIVK);
  if (isdiv || op == OP_IDIV || op == OP_MOD || op == OP_POW) known(R, y);
  if (!isdiv && op != OP_POW && op != OP_POWK) return 0;
  known(R, &b);
  if (!b.isk || !y->isk) return 0;
  x->isk = 1; x->ty = TY_FLT;
  x->n = isdiv ? b.n / y->n : fpow(b.n, y->n);
  return 1;
}
