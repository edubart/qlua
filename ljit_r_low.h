/*
** $Id: ljit_r_low.h $
** Part of the region compiler (ljit_r_tr.c includes it):
** code for arithmetic, comparisons, jumps, arrays and
** counted loops, and the values that loops keep in extra slots
** See Copyright Notice in lua.h
*/

/*
** {======================================================
** Memory operations and bridges
** =======================================================
*/

/* the slow path of the instruction at 'pc' from the current state (EMIT);
   'load': a load of a value of known type */
static Ref newslow (TR *R, int pc, int load) {
  return newexit(R, load ? EX_LOAD : EX_SLOW, pc, pc,
                 load ? GETARG_A(R->code[pc]) : 0, 0);
}

/* the exit of a check at 'pc' about its slot A, with 'fb' */
static Ref newguard (TR *R, int pc, int fb) {
  return newexit(R, EX_GUARD, pc, pc, GETARG_A(R->code[pc]), fb);
}

/* the exit of the instruction at 'pc' when the node in its code is not the
   key's: when it fails again and again a version looks where the key is now
   ('bakedsite', 'trymm'), and if that one fails too the next does without */
static Ref leavenode (TR *R, int pc) {
  int had = findfb(R, pc, GETARG_A(R->code[pc]), FB_NODE) != NULL;
  if (luaJ_mutated("t2.field.leave")) return newslow(R, pc, 0);
  return newguard(R, pc, had ? FB_RUNS : FB_NODE);
}

/* the slow path of a store.  In a loop over 'pairs' it may be taken in every
   turn, by new items of a copy, and tier 1's step of 'pairs' calls C: when it
   is taken again and again the next version has the bridge ('kind').  Not that
   of an inlined function: with a bridge it would be inlined nowhere.  'array':
   only the array part was looked at, the next version looks in the hash part */
static Ref leaveset (TR *R, int pc, int array) {
  int h = R->loop[pc];
  if (GET_OPCODE(R->code[pc]) != OP_SETTABLE || h < 0 || R->ctxof[pc] > 0 ||
      R->ipair[R->lhead[h]] != 2 || luaJ_mutated("t2.set.leave"))
    return array ? newguard(R, pc, FB_HASH) : newslow(R, pc, 0);
  return newguard(R, pc, FB_RUNS);
}

/*
** The edges of an instruction that keeps tier 1's continuations (memory
** operations, bridges); 'it': its item, 'w': its slow path.
*/
static int t1edges (TR *R, int pc, int it, Ref w, int bridge) {
  Instruction i = R->code[pc];
  OpCode op = GET_OPCODE(i);
  Ref cont = ref(K_NEXT, 0), target = cont, xt = cont;
  int tt = tgt(R, pc, JIT_HOLE_TARGET), next = pc + 1;
  int iscmp = (op >= OP_EQ && op <= OP_TESTSET);
  switch (op) {
    case OP_RETURN: case OP_RETURN0: case OP_RETURN1: case OP_TAILCALL:
      return 1;
    case OP_TFORPREP:
      if (!branch(R, tt, 0, &target)) return 0;
      next = -1; break;
    case OP_FORPREP: case OP_FORLOOP: case OP_TFORLOOP:
      if (!branch(R, tt, 0, &target)) return 0;
      break;
    case OP_LFALSESKIP:
      next = R->retto[pc] >= 0 ? R->retto[pc] : pc + 2; break;
    default:
      if (iscmp) {
        next = pc + 2;
        if (R->pred[pc] == 1)
          target = newexit(R, EX_GUARD, tt, pc, GETARG_A(i), FB_RUNS);
        else if (!branch(R, tt, tt <= pc, &target)) return 0;
      }
      else {
        next = tgt(R, pc, JIT_HOLE_CONT);
        /* arithmetic: TARGET is the metamethod (MMBIN*), in tier 1 */
        if (op >= OP_ADDI && op <= OP_SHR && bridge)
          target = newexit(R, EX_T1, pc + 1, 0, 0, 0);
      }
  }
  if (R->mode == M_EMIT) {
    if (iscmp || op == OP_FORLOOP || op == OP_TFORLOOP)
      xt = newexit(R, EX_INTERP, tt, 0, 0, 0);
    cont = ref(K_ITEM, it + 1 + (PI(R, pc)->post != JIT_ST_NONE && bridge));
    if (it >= 0) {
      Item *t = &R->items[it];
      t->cont = cont; t->skip = cont; t->target = target; t->xt = xt;
      if (!bridge && op >= OP_ADDI && op <= OP_SHR)
        R->items[it].target = w;
    }
    if (bridge && PI(R, pc)->post != JIT_ST_NONE) {
      int p = newitem(R, PI(R, pc)->post);
      if (p < 0) return 0;
      R->items[p].t1pc = pc;
      R->items[p].cont = ref(K_NEXT, 0);
      R->items[p].x1 = newexit(R, EX_INTERP, pc + 1, 0, 0, 0);
      R->items[it].post = ref(K_ITEM, p);
      R->items[it].cont = ref(K_ITEM, p + 1);
    }
  }
  if (next < 0) { R->pop = 0; return 1; }
  if (iscmp && R->pred[pc] == 2)
    return R->mode != M_EMIT ||
           jump(R, newexit(R, EX_GUARD, next, pc, GETARG_A(i), FB_RUNS));
  return fall(R, next);
}

/* which of A, B, C are registers of the frame */
static int regargs (Instruction i) {
  OpCode op = GET_OPCODE(i);
  int m = 1;
  if (op == OP_JMP || op == OP_EXTRAARG || op == OP_SETTABUP) m = 0;
  if ((op >= OP_ADDI && op <= OP_SHR) || op == OP_MOVE ||
      op == OP_GETTABLE || op == OP_GETI || op == OP_GETFIELD ||
      op == OP_SELF || op == OP_UNM || op == OP_BNOT || op == OP_NOT ||
      op == OP_LEN ||
      op == OP_EQ || op == OP_LT || op == OP_LE || op == OP_TESTSET ||
      op == OP_MMBIN || op == OP_SETTABLE) m |= 2;
  if ((op >= OP_ADD && op <= OP_SHR) || op == OP_GETTABLE) m |= 4;
  if ((op == OP_SETTABLE || op == OP_SETI || op == OP_SETFIELD ||
       op == OP_SETTABUP) && !GETARG_k(i)) m |= 4;
  return m;
}

/* is the function at 'pc' the running closure: the region's own, or that inlined
   into itself?  ('st', 'f': what is known there) */
static int isself (TR *R, int pc, const State *st, const Facts *f) {
  int s = CT(R, pc)->off - 1;
  if (s < 0) return 1;
  if (CT(R, pc)->p != R->p) return 0;
  if (luaJ_mutated("t2.level.upv")) return 1;
  if (st[s] & ST_COPY) s = SRC(st[s]);
  return (f[s] & FACT(layoutof(R, 0, R->p, LY_SELF))) != 0;
}

/* after a bridge: canonical memory, nothing known */
#define CALLTOP(R,pc)	(GETARG_A((R)->code[pc]) + GETARG_B((R)->code[pc]))
static void newfact (TR *R, int s, int i);
static int room (TR *R, int mut);
#define LW_BRIDGE	254	/* (in 'lw') the loop keeps no values */
static int bridge (TR *R, int pc) {
  Instruction i = R->code[pc];
  int s, it = -1, self = 0;
  Proto *q = NULL;  /* the function called, if it is known */
  if (R->ctxof[pc]) R->upfn |= (R->mode == M_ANALYZE);
  for (s = R->ctxof[pc]; s != 0; s = R->ctx[s].parent) {
    if ((R->ctx[s].mm || R->ctx[s].pcall) && !luaJ_mutated("t2.mm.bridge")) {
      /* what the bridge calls may yield, which makes the frame of the
         '__index' function CIST_FRESH: its code must not come back here.
         Leave, and do not inline it again */
      int at = R->ctx[s].callpc;
      Ref x = newexit(R, EX_GUARD, pc, at, GETARG_A(R->code[at]), FB_RUNS);
      return R->mode != M_EMIT || jump(R, x);
    }
    if (R->ctx[s].nups && !luaJ_mutated("t2.call.upbridge")) {
      /* it may give the closure other upvalues ('upslots'): the same */
      int at = R->ctx[s].at;
      Ref x = newexit(R, EX_GUARD, pc, at, GETARG_A(R->code[at]), 0);
      return R->mode != M_EMIT || jump(R, x);
    }
  }
  if (GET_OPCODE(i) == OP_CALL && CT(R, pc)->p == R->p) {
    s = GETARG_A(i);
    if (hasfact(R, srcof(R, s), layoutof(R, 0, R->p, LY_SELF)) &&
        isself(R, pc, R->cur, R->facts) &&
        (GETARG_B(i) - 1 >= R->p->numparams || luaJ_mutated("t2.self.args"))) {
      int top = CALLTOP(R, pc) + R->p->maxstacksize;
      if (top > R->selftop && !luaJ_mutated("t2.self.room")) R->selftop = top;
      if (!R->cur[ROOM(R)] && !room(R, 0)) return 0;
      for (top = 0; top < R->nf; top++)  /* (while the function is */
        if (ISVT(R->cur[top]) && !flush1(R, top)) return 0;  /* still there) */
      self = 1; R->cur[s] = 0;  /* (the stencil stores the function) */
      q = R->p;
    }
    else if (R->ctxof[pc] && R->cur[ROOM(R)] &&  /* checked by 'lowinline'? */
             GETARG_B(i) != 0) {
      q = R->ctx[R->ctxof[pc] - 1].p;
      if (!hasfact(R, srcof(R, s), layoutof(R, 0, q, 0))) q = NULL;
    }
  }
  for (s = 0; s < R->ns && !luaJ_mutated("t2.bridge.flush"); s++)
    if ((R->cur[s] & ST_DIRTY) && !ISKEPT(R, s) && !flush1(R, s)) return 0;
  if (R->mode == M_ANALYZE && R->loop[pc] >= 0 && R->nkept > 0 &&
      !BIT(&R->lw[R->loop[pc] * 4], LW_BRIDGE)) {
    SETBIT(&R->lw[R->loop[pc] * 4], LW_BRIDGE);
    R->more |= 1;
  }
  memset(R->cur, 0, (size_t)R->ns * sizeof(State));
  if (!luaJ_mutated("t2.fact.bridge")) nofacts(R);
  if (GET_OPCODE(i) < OP_RETURN || GET_OPCODE(i) > OP_RETURN1)
    R->gone[pc] = ~(Facts)0;  /* (a loop does not go on after a return) */
  if (q != NULL) newfact(R, ROOM(R), layoutof(R, 0, NULL, LY_CI));
  if (R->mode == M_EMIT) {
    if ((R->usesci && newitem(R, JIT_ST_tr_ci) < 0) ||
        !pushframes(R, R->ctxof[pc], 0)) return 0;
    R->pop = R->ctxof[pc];
    if (q != NULL) {
      it = slotitem(R, self ? JIT_ST_tr_callself : JIT_ST_tr_call,
                    GETARG_A(i) - CT(R, pc)->off);
      if (it < 0) return 0;
      R->items[it].a = SLOTS(q->maxstacksize);
      R->items[it].rb = SLOTS(GETARG_B(i));
      R->items[it].cs = (uint32_t)GETARG_C(i);
      R->items[it].pc0 = ADDR(R->p->code + (pc - CT(R, pc)->start) + 1);
      R->items[it].pc1 = ADDR(q->jit_entry);
    }
    else {
      it = newitem(R, PI(R, pc)->st);
      if (it < 0) return 0;
      R->items[it].t1pc = pc;
    }
    s = tgt(R, pc, JIT_HOLE_CONT);
    R->items[it].x0 = newexit(R, EX_INTERP, pc, 0, 0, 0);
    R->items[it].x1 = newexit(R, EX_INTERP, s == pc + 2 ? pc + 1 : s, 0, 0, 0);
    R->items[it].x2 = newexit(R, EX_INTERP, pc + 2, 0, 0, 0);
  }
  if (!t1edges(R, pc, it, ref(K_NEXT, 0), 1)) return 0;
  if (self && it >= 0) R->items[it].target = ref(K_ITEM, 0);
  return 1;
}

/* the node 'nc' as number 'k' in the code of 't' */
static void bakenode (Item *t, int k, uint32_t nc) {
  t->bn[k].off = BARE(nc) >> 8; t->bn[k].lsz = nc & 0xff;
  if (t->baked <= (k > 0)) t->baked = 1 + (k > 0);
}
static void bake (Item *t, uint32_t nc, const void *key) {
  bakenode(t, 0, nc);
  t->pc0 = ADDR(key);
}

/* the upvalue whose table the instruction gets or sets, or -1 */
static int tabup (TR *R, int pc) {
  Instruction i = R->code[pc];
  return GET_OPCODE(i) == OP_GETTABUP ? R->nr + GETARG_B(i) :
         GET_OPCODE(i) == OP_SETTABUP ? R->nr + GETARG_A(i) : -1;
}

/* item with tier-1 value holes of 'pc' and the slow path 'w' */
static int t1item (TR *R, int st, int pc, Ref w) {
  int it = tabup(R, pc) < 0 ? newitem(R, st) : newitem_(R, st);  /* (checked) */
  if (it < 0) return -1;
  R->items[it].t1pc = pc;
  R->items[it].x0 = w;
  return it;
}

/* the item 'it' with tier 1's code of an access by a string key: first where
   the site's cache says */
static void bakemem (TR *R, int it, int pc) {
  Instruction i = R->code[pc];
  OpCode op = GET_OPCODE(i);
  Item *t = &R->items[it];
  Ctx *c = CT(R, pc);
  uint32_t n;
  if ((op != OP_GETFIELD && op != OP_GETTABUP && op != OP_SETFIELD) ||
           PI(R, pc)->tpl != NULL || (n = bakedsite(R, pc)) == 0 ||
           (op == OP_SETFIELD && ISTABLENAME(R, pc))) return;
  t->st = stidx("tm_b%s", luaJ_stencilname(t->st) + 3);
  bake(t, n, fieldkey(c->p, i));
}

static const Table *vclass (TR *R, int k);
static int foundmethod (TR *R, int pc);
static int foundglob (TR *R, int pc, int fn);
static int factof (TR *R, int s, int ty);
static int setconst (TR *R, int a, const TValue *v);
static int getfact (TR *R, int pc, uint32_t b, const void *cl, const LClosure **g);
static int isclosure (TR *R, int s, const LClosure *cl, Ref w);
static int builtinroom (TR *R, int pc, int top);
static int chkcall (TR *R, int pc, int q, lua_CFunction fn, Ref *w);
static int deffn (TR *R, int a, uint64_t fn, int st);

/* some table, no new copy of a template, gets any value at the string key 'k'
   (NULL: at some key): only globals with other names stay known, and other
   fields when it 'had' one there (no node moves).  Neither does after a store
   to a name as '__index', by which other tables may be searched */
static void keyset (TR *R, const void *k, int had) {
  const Facts *of = R->kind;
  Facts f, keep = of[0] | of[LY_TPL] | of[LY_NUM] | of[LY_UPS] | of[LY_SELF] |
                  of[LY_CI] | of[LY_IS] | of[LY_FROM] | of[LY_INDEX];
  if (k != NULL && strncmp(getshrstr((const TString *)k), "__", 2) == 0 &&
      !luaJ_mutated("t2.fact.mmname")) k = NULL;
  if (k != NULL) {
    keep |= of[LY_NONEW] | of[LY_OF];  /* (metamethods) */
    if (had || luaJ_mutated("t2.fact.new")) keep |= of[LY_KEY] | of[LY_LID];
    f = of[LY_GLOBAL] | of[LY_CLASS] | of[LY_MM] | of[LY_GET] | of[LY_METHOD] |
        (had ? of[TY_INT] | of[TY_FLT] | of[TY_ANY] | of[TY_NUM] : 0);
    for (; f; f &= f - 1) {
      const Layout *y = &R->layout[__builtin_ctzll(f)];
      if (ISTYPED(y) ? y->key != k || luaJ_mutated("t2.fact.field") :
          (y->ty != LY_METHOD || y->nc == 0) &&
          ((y->key != k && y->key2 != k) || luaJ_mutated("t2.fact.name")))
        keep |= f & -f;
    }
  }
  forget(R, (FACT(R->nlayout) - 1) & ~keep);
}

/* does the LOADK at 'pc' load a string as an argument of an inlined call? */
static int isarg (TR *R, int pc) {
  int a = GETARG_A(R->code[pc]), q = pc + 1;
  if (!ttisshrstring(&KT(R, pc)[GETARG_Bx(R->code[pc])])) return 0;
  while (inr(R, q) && (GET_OPCODE(R->code[q]) != OP_CALL ||
                       GETARG_A(R->code[q]) > a)) q++;
  return inr(R, q) && R->inl[q] != 0;
}

/* a register-preserving copy of tier 1's code, or the bridge.  (An upvalue
   that is a slot of the running frame may be out of date: the bridge) */
static int nokept (TR *R);
static void setback (TR *R, Ref w, int any);
static int memop (TR *R, int pc) {
  Instruction i = R->code[pc];
  OpCode op = GET_OPCODE(i);
  int s, lo, hi, m = regargs(i), a = GETARG_A(i), it = -1, k;
  int st = tmst(R, pc), v = tabup(R, pc);
  int top = CT(R, pc)->off + CT(R, pc)->p->maxstacksize;
  /* what stays an integer: FORPREP's copy is for integer loops only; with an
     integer step FORLOOP leaves the tags of count and index as they are (the
     index may be a float: debug.setlocal) */
  int ints = op == OP_FORPREP ||
             (op == OP_FORLOOP && TYPE(R->cur[a]) == TY_INT &&
              TYPE(R->cur[a + 1]) == TY_INT &&
              (TYPE(R->cur[a + 2]) == TY_INT || luaJ_mutated("t2.for.index")));
  Ref w = ref(K_NEXT, 0);
  const LClosure *g;
  int get = op == OP_GETTABLE ? factof(R, GETARG_B(i), LY_FROM) : MAXFACTS;
  lua_CFunction cf = NULL;
  if (get < MAXFACTS)
    get = getfact(R, pc, R->layout[get].nc, R->layout[get].key, &g);
  if (st < 0) return bridge(R, pc);
  if (op == OP_CALL && (cf = tmcfn(R, pc, st)) != NULL &&
      !chkcall(R, pc, pc, cf, &w)) return 0;
  if (op >= OP_SETTABUP && op <= OP_SETFIELD && !luaJ_mutated("t2.fact.tmset"))
    keyset(R, SETSFIELD(i) ? fieldkey(CT(R, pc)->p, i) : NULL, 0);
  if (op == OP_SETLIST) forget(R, R->kind[LY_ITEM]);  /* (one may be nil) */
  wrslots(R, pc, &lo, &hi);
  if (top < R->nr && op != OP_FORLOOP && !luaJ_mutated("t2.rw.top")) {
    /* (the slot at the function's ci->top, which some stencils write
       (T_CITOP): with inlined code around, one of the region) */
    if (!flush1(R, top) || !killcopies(R, top)) return 0;
    R->cur[top] = 0; newvalues(R, top, top + 1);
  }
  /* to the slots: operands, and what it may leave as it is on some path */
  if (op == OP_CALL || op == OP_FORPREP || op == OP_FORLOOP || op == OP_TESTSET) {
    /* (the function was checked, and its slot gets the first result) */
    s = lo + (cf != NULL && GETARG_C(i) > 1);
    for (; s < hi && !luaJ_mutated("t2.rw.call"); s++)
      if (!flush1(R, s)) return 0;
  }
  else if ((m & 1) && !testAMode(op) && !flush1(R, a)) return 0;
  for (s = 1; op == OP_SETLIST && s <= GETARG_vB(i); s++)
    if (!flush1(R, a + s)) return 0;
  for (s = 0; op == OP_CONCAT && s < GETARG_B(i) && !luaJ_mutated("t2.concat.args"); s++)
    if (!flush1(R, a + s)) return 0;
  if (!luaJ_mutated("t2.rw.get") &&
      (((m & 2) && !flush1(R, GETARG_B(i))) ||
       ((m & 4) && !flush1(R, GETARG_C(i))))) return 0;
  if (!killslots(R, lo, hi)) return 0;
  if (op == OP_SETUPVAL && !killcopies(R, R->nr)) return 0;
  if (R->mode == M_EMIT) {
    R->alone = (op == OP_SETTABLE);
    w = leaveset(R, pc, 0);
    R->alone = 0;
    if (v >= 0 && !(R->cur[v] & (ST_REG | ST_OK)) &&
        R->alias && !luaJ_mutated("t2.tabup.ok") &&
        !exititem(R, upvitem(R, JIT_ST_tr_upok, v), w)) return 0;
  }
  /* (the stencil looks at the first free CallInfo: that of the callee) */
  if (op == OP_CALL && cf == NULL &&
      (R->ctxof[pc] > 0 || luaJ_intr_cfn(CST(R, pc)) != NULL) &&
      !builtinroom(R, pc, CALLTOP(R, pc))) return 0;
  if (R->mode == M_EMIT) {
    if ((it = t1item(R, st, pc, w)) < 0) return 0;
    if (st == JIT_ST_tm_CALL__lib || tmsome(R, pc) || op == OP_CONCAT)
      R->items[it].x1 = newexit(R, EX_GUARD, pc, pc, a, FB_RUNS);
    bakemem(R, it, pc);
    if (op == OP_SETTABLE) setback(R, w, 1);
  }
  if (v >= 0 && !(R->cur[v] & (ST_REG | ST_OK))) R->cur[v] = ST_OK;
  for (s = lo; s < hi && s < R->nr; s++) R->cur[s] = 0;
  if (op == OP_SETUPVAL) { forgetupv(R); R->upfn |= (R->mode == M_ANALYZE); }
  if (op == OP_CALL && setsitem(R, pc) &&
      !luaJ_mutated("t2.tab.items")) {  /* another item, or none */
    forget(R, R->kind[LY_FLOATS] | R->kind[LY_ITEM]);
    if (R->cend) R->cur[CARRY(R)] = R->cur[CARRY(R) + 1] = 0;
    if (!nokept(R)) return 0;
  }
  if ((k = tmtype(R, pc, st)) != 0) R->cur[a] = (State)k;
  if (ints)
    R->cur[a] = R->cur[a + 1] = R->cur[a + 2] = TY_INT;
  if (op == OP_CALL && R->open[pc] && R->mode == M_EMIT &&
      !luaJ_mutated("t2.open.top") &&
      slotitem(R, JIT_ST_tr_settop, a + 1) < 0) return 0;
  if (op == OP_SELF && !foundmethod(R, pc)) return 0;
  if (op == OP_GETTABUP && !foundglob(R, pc, R->open[pc])) return 0;
  if (get < MAXFACTS) {
    R->facts[a] = 0;  /* (it was the table) */
    if (!isclosure(R, a, g, newexit(R, EX_GUARD, pc + 1, pc, a, 0))) return 0;
    R->selff = R->facts[a];
    newfact(R, ROOM(R), get);
  }
  return t1edges(R, pc, it, w, 0);
}

/* }====================================================== */


/*
** {======================================================
** Register operations
** =======================================================
*/

/* the float operand 'f' of the instruction at 'pc' as an integer, in the scratch
   register.  A key that has none again and again gets the bridge ('kind') */
static int toint (TR *R, int pc, Opnd *f) {
  lua_Integer n;
  if (f->isk && lua_numbertointeger(f->n, &n) && cast_num(n) == f->n) {
    opimm(f, luaJ_mutated("t2.arg.toint") ? 0 : n);
    return 1;
  }
  if (R->mode == M_EMIT) {
    Ref w = ISBITOP(GET_OPCODE(R->code[pc])) ? newslow(R, pc, 0) :
            newguard(R, pc, FB_RUNS);
    if (!floadf(R, 7, f) ||
        !exititem(R, newitem(R, JIT_ST_t2_ftoi_5_7), w)) return 0;
    f->reg = ISCR;
  }
  f->ty = TY_INT; f->mem = f->isk = 0;
  return 1;
}

/* Id = b op c, integers ('comm': or c op b) */
static int iarith (TR *R, const char *op, int comm, int d, const Opnd *b,
                   const Opnd *c) {
  if (c->isk && !b->isk && (*op == 'a' || strcmp(op, "sub") == 0)) {
    lua_Integer n = (*op == 'a') ? c->i : intop(-, 0, c->i);
    if (n == (int32_t)n) {  /* plus an int32, from any register */
      Item *t;
      if ((b->mem && !iload(R, d, b)) ||
          !(t = item(R, stidx("t2_iop_add_%d_%d_k", d, b->mem ? d : b->reg)))) return 0;
      t->a = (uint32_t)n;
      return 1;
    }
  }
  if (c->isk || c->mem || c->reg != d || (!b->isk && !b->mem && b->reg == d))
    return iload(R, d, b) && iop(R, op, d, c);
  if (comm) return iop(R, op, d, b);
  if (strcmp(op, "sub") == 0)  /* b - d == -d + b */
    return newitem(R, stidx("t2_ineg_%d", d)) >= 0 && iop(R, "add", d, b);
  return iload(R, ISCR, b) && iop(R, op, ISCR, c) && movereg(R, TY_INT, d, ISCR);
}

/*
** The divisor 'y' of the instruction at 'pc' is an upvalue, mostly one that never
** changes ('local BASE = 1000' before the function).  Then it is compared with the
** value that it has now, and becomes a constant.  For a float result ('flt') only
** a power of 2 is worth it: then there is no division.
*/
static int samediv (TR *R, int pc, int flt, Opnd *y) {
  Opnd b, c;
  const TValue *o;
  int s, ty;
  if (y->isk || y->ty != TY_INT) return 1;
  operands(R, pc, &b, &c);
  s = srcof(R, c.slot);
  if ((s < R->nr && (!ISKEPT(R, s) || R->kept[s - KEPT(R)].op != KUPVAL)) ||
      findfb(R, pc, c.slot, FB_DIV) != NULL ||
      (o = specval(R, pc, c.slot, 0, &ty)) == NULL || !ttisinteger(o) ||
      ivalue(o) <= 0 ||
      (flt && !ispow2f(cast_num(ivalue(o))))) return 1;
  if (R->mode == M_EMIT) {
    int it, r = iopnd(R, y);
    if (r < 0 || (it = newitem(R, stidx("t2_isk_%d", r))) < 0 ||
        !guarditem(R, it, pc, c.slot, FB_DIV)) return 0;
    R->items[it].kc = pooli(R, ivalue(o));
  }
  opimm(y, ivalue(o));
  return 1;
}

static int arith (TR *R, int pc, OpCode op, int a, Opnd *b, Opnd *c) {
  const char *name;
  int comm = 0, rt, d;
  switch (op) {
    case OP_ADD: case OP_ADDK: case OP_ADDI: name = "add"; comm = 1; break;
    case OP_SUB: case OP_SUBK: name = "sub"; break;
    case OP_MUL: case OP_MULK: name = "mul"; comm = 1; break;
    case OP_DIV: case OP_DIVK: name = "div"; break;
    case OP_MOD: case OP_MODK: name = "mod"; break;
    case OP_IDIV: case OP_IDIVK: name = "idiv"; break;
    case OP_BAND: case OP_BANDK: name = "band"; comm = 1; break;
    case OP_BOR: case OP_BORK: name = "bor"; comm = 1; break;
    case OP_BXOR: case OP_BXORK: name = "bxor"; comm = 1; break;
    case OP_SHL: case OP_SHLI: name = "shl"; break;
    default: name = "shr"; break;
  }
  if (ISBITOP(op) && (b->ty == TY_FLT || c->ty == TY_FLT)) {
    if (!toint(R, pc, (b->ty == TY_FLT) ? b : c)) return 0;
  }
  if (op == OP_DIV || op == OP_DIVK) rt = TY_FLT;
  else rt = (b->ty == TY_INT && c->ty == TY_INT) ? TY_INT : TY_FLT;
  if ((op == OP_MOD || op == OP_IDIV || op == OP_DIV) &&
      !samediv(R, pc, rt == TY_FLT, c)) return 0;
  if ((op == OP_MOD || op == OP_IDIV) && !c->isk && R->mode == M_EMIT) {
    int s = iopnd(R, c);
    if (s < 0 || !exititem(R, newitem(R, stidx("t2_idivchk_%d", s)),
                           newexit(R, EX_T1, pc, 0, 0, 0))) return 0;
  }
  if (!def(R, a, rt, &d)) return 0;
  if (R->mode == M_EMIT) {
    int ok;
    if (rt == TY_INT) ok = iarith(R, name, comm, d, b, c);
    else {
      if (comm && b->isk) { Opnd *t = b; b = c; c = t; }
      ok = fop(R, name, d, freg(R, !c->isk && !c->mem && c->ty == TY_FLT &&
                                   c->reg == d ? 7 : d, b), c);
    }
    if (!ok || !stdef(R, a, rt, d)) return 0;
  }
  return copyinto(R, pc) && fall(R, pc + 2);
}

/* (EMIT) the float registers that a stencil with a call has to preserve: those
   below the result */
static int floatsused (TR *R) {
  int s, k = 0;
  for (s = 0; s < R->ns; s++)
    if ((R->cur[s] & ST_REG) && TYPE(R->cur[s]) == TY_FLT && R->creg[s] >= k &&
        !luaJ_mutated("t2.call.saves")) k = R->creg[s] + 1;
  return k;
}

/* (EMIT) register 'd' := f(x) or, unless 'y' is NULL, f(x, y).  The stencil
   saves the integers and as many floats as are in use; it computes in F7 */
static int callflt (TR *R, FltFn f, int d, const Opnd *x, const Opnd *y) {
  int n = (y != NULL) ? scr(R, TY_FLT) : 0;
  int p = (f == FN(luaJ_h_nummod) && y->isk && y->n != 0 && ispow2f(y->n));
  Item *t;
  if (y != NULL && n != NFREG - 1) {  /* (not saved, so the last one) */
    R->needf = 1;
    return fail(R, "scratch");
  }
  if (n < 0 || !floadf(R, 7, x) || (y != NULL && !floadf(R, n, y))) return 0;
  if (!(t = item(R, stidx("t2_fcall%s_%d", y == NULL ? "1" :
                          f != FN(luaJ_h_nummod) ? "2" : p ? "p" : "m",
                          floatsused(R))))) return 0;
  t->pc0 = ADDR(f);
  if (p) t->kc = poolf(R, 1 / y->n);
  return movereg(R, TY_FLT, d, 7);
}

/* (EMIT) Fd := x // y */
static int lowfloor (TR *R, int d, const Opnd *x, Opnd y) {
  if (!y.isk && y.ty == TY_INT) {  /* (F7 has the other one) */
    int n = scr(R, TY_FLT);
    if (n < 0 || !floadf(R, n, &y)) return 0;
    y.ty = TY_FLT; y.mem = 0; y.reg = n;
  }
  return floadf(R, 7, x) && fop(R, "idiv", 7, 7, &y) && movereg(R, TY_FLT, d, 7);
}

/* '^', and '%' and '//' of floats */
static int lowpow (TR *R, int pc, int a, const Opnd *x, Opnd *y) {
  OpCode op = GET_OPCODE(R->code[pc]);
  int d, s;
  if (op != OP_POW && !samediv(R, pc, 1, y)) return 0;
  if (!def(R, a, TY_FLT, &d)) return 0;
  if (R->mode == M_EMIT &&
      (!(op != OP_POW && op != OP_POWK && !ISMOD(op)
         ? lowfloor(R, d, x, *y)
         : !ISMOD(op) && y->isk && y->n == 2  /* (as 'luai_numpow') */
         ? (s = freg(R, d, x)) >= 0 &&
           newitem(R, stidx("t2_fop_mul_%d_%d_%d", d, s, s)) >= 0
         : callflt(R, ISMOD(op) ? FN(luaJ_h_nummod) : FN(fpow), d, x, y)) ||
       !stdef(R, a, TY_FLT, d))) return 0;
  return fall(R, pc + 2);
}

/* the operands of a comparison.  An integer in an upvalue without a register is
   loaded from there, when the other one needs no scratch register */
static int cmpopnds (TR *R, int pc, Opnd *x, Opnd *y) {
  Opnd *o = (!y->isk && srcof(R, y->slot) >= R->nr) ? y : x, *p = (o == y) ? x : y;
  int a = o->slot, s = o->isk ? 0 : srcof(R, a);
  if (!p->isk && !opreg(R, p, p->slot, -1)) return 0;
  if (o->isk) return 1;
  if (s < R->nr || (R->cur[s] & ST_REG) || p->mem || peekn(R, pc, a) != TY_INT)
    return opreg(R, o, a, -1);
  o->ty = TY_INT; o->reg = ISCR; o->mem = 0; o->slot = s;
  return R->mode != M_EMIT ||
         guarditem(R, loaditem(R, s, TY_INT, 0, ISCR), pc, a, 0);
}

/* (a float with an integer: that one is converted, and when it is too large
   for it, tier 1 compares.  On the way to 'J' slot 'f', if any, is
   the result) */
static int cmpjump (TR *R, int pc, const char *cond, Opnd *x, Opnd *y,
                    int k, int J, int f) {
  int isflt = (x->ty == TY_FLT || y->ty == TY_FLT), it;
  int xconv = isflt && !x->isk && x->ty == TY_INT;
  int yconv = isflt && !y->isk && y->ty == TY_INT;
  int sc = -1;
  Ref rj, w = ref(K_NEXT, 0);
  char ax[2] = "k", ay[2] = "k";
  if (R->mode == M_EMIT) {
    if (xconv || yconv) w = newslow(R, pc, 0);
    if (isflt) {  /* the first operand in F7 */
      if (xconv) {
        int s = iopnd(R, x);
        if (s < 0 || !exititem(R, newitem(R, stidx("t2_fcvtx_7_%d", s)), w))
          return 0;
      }
      else if (!floadf(R, 7, x)) return 0;
      sc = 7;
    }
    else if ((x->mem || y->mem) &&
             !ldslot(R, TY_INT, sc = ISCR, x->mem ? x->slot : y->slot)) return 0;
    if (!x->isk || isflt) ax[0] = (char)('0' + (x->mem || isflt ? sc : x->reg));
    if (y->mem && (x->mem || isflt)) ay[0] = 'm';
    else if (!y->isk) ay[0] = (char)('0' + (y->mem ? sc : y->reg));
  }
  if ((f >= 0 && !copyslot(R, GETARG_A(R->code[pc]), f)) ||
      !branch(R, J, J <= pc, &rj)) return 0;
  if (R->mode == M_EMIT) {
    /* TARGET when !(cond == k), i.e. to pc + 2, which falls through */
    it = newitem(R, stidx("t2_%ccmp%s_%s%s_%s_%s", isflt ? 'f' : 'i',
                          yconv ? "i" : "", k ? "" : "n", cond, ax, ay));
    if (!exititem(R, it, w)) return 0;
    R->items[it].target = rj;
    R->items[it].cont = ref(K_ITEM, it + 1);
    if (y->mem && (x->mem || isflt))
      R->items[it].ra = (uint32_t)y->slot * sizeof(StackValue);
    if (y->isk || (x->isk && !isflt)) {
      const Opnd *o = y->isk ? y : x;
      R->items[it].kc = isflt ? poolf(R, o->n) : pooli(R, o->i);
    }
  }
  return 1;
}

/* R[a] := R[b] + (C - 127), the key of arrays only: added there */
static int addkey (TR *R, int pc, int a, int b) {
  Opnd x;
  int s = srcof(R, b);
  if (!opreg(R, &x, b, a) || !killcopies(R, a)) return 0;
  R->cur[a] = SUMOF(s, GETARG_C(R->code[pc]));
  R->sums = 1;
  return fall(R, pc + 2);
}

/* R[a] := R[b] ('b' may be an upvalue): done when one of them changes or
   the slot is needed */
static int lowmove (TR *R, int pc, int a, int b) {
  return copyslot(R, a, b) &&
         (GET_OPCODE(R->code[pc]) != OP_MOVE || tohome(R, a)) &&
         fall(R, tgt(R, pc, JIT_HOLE_CONT));
}

/* the number of a layout, or MAXFACTS */
static int layoutcl (TR *R, uint32_t nc, const void *key, const void *key2,
                     int ty, const LClosure *cl) {
  int i;
  for (i = 0; i < R->nlayout; i++)
    if (R->layout[i].nc == nc && R->layout[i].key == key &&
        (R->layout[i].key2 == key2 || luaJ_mutated("t2.fact.key2")) &&
        R->layout[i].ty == ty &&
        R->layout[i].cl == cl) return i;
  /* (items are many: they leave some for the others) */
  if (i >= MAXFACTS - (ty == LY_ITEM || ty == LY_INDEX ? 16 : 0)) return MAXFACTS;
  R->layout[i].nc = nc; R->layout[i].key = key; R->layout[i].ty = ty;
  R->layout[i].key2 = key2; R->layout[i].cl = cl; R->layout[i].pc = -1;
  R->nlayout++;
  R->kind[ty < LY_ROOM ? ty : LY_ROOM] |= FACT(i);
  return i;
}
#define lookedup(R,i,at)  \
	((void)((R)->layout[i].pc < 0 && ((R)->layout[i].pc = (at))))

/* fact 'i' was checked for the value of slot 's' (and its copies) */
static void newfact (TR *R, int s, int i) {
  int k;
  if (R->mode == M_ANALYZE) R->looked[s] |= FACT(i);
  for (k = 0; k < R->ns && i < MAXFACTS; k++)
    R->facts[k] |= (srcof(R, k) == s) ? FACT(i) : 0;
}

/* what is known of the table in slot 's' for an access with cache 'nc' to 'key',
   as the first letter of its stencil: 'q': the key is there; 's': the size; or 'b' */
static int nodeknown (TR *R, int s, uint32_t nc, const void *key) {
  int k, res = 'b';
  for (k = 0; k < R->nlayout; k++) {
    const Layout *y = &R->layout[k];
    if (!(R->facts[s] >> k & 1)) continue;
    if (y->ty == LY_LID && luaJ_lidhas(R->L, (int)y->nc, NCAT(nc), key)) return 'q';
    if (!HASNODE(y)) continue;
    if (y->nc == nc && y->key == key) return 'q';
    if ((y->nc & 0xff) == (nc & 0xff)) res = 's';
  }
  return res;
}

/* table 'o', if it is one, gets its number, and so do some of those in it */
static void giveids (TR *R, const TValue *o, int depth) {
  Table *t;
  unsigned k;
  TValue v;
  if (o == NULL || !ttistable(o)) return;
  t = hvalue(o);
  luaJ_givelid(R->L, t);
  if (depth == 0) return;
  if (t->asize > 0 && luaH_getint(t, 1, &v) == ctb(LUA_VTABLE)) giveids(R, &v, depth - 1);
  for (k = 0; k < sizenode(t) && k < 16; k++)
    giveids(R, gval(gnode(t, k)), depth - 1);
}

/* an access (cache 'nc') to 'key' of the table of slot 'a' in register 't': if it
   is not known where the key is, a check of the table's layout tells where all are */
static int lidchk (TR *R, int pc, int a, int t, uint32_t nc, const void *key) {
  int id, i, it, s = srcof(R, a);
  if (nodeknown(R, s, nc, key) == 'q' || findfb(R, pc, GETARG_A(R->code[pc]), FB_MT) ||
      (id = luaJ_lidof(R->L, NCAT(nc), key)) == 0 ||
      (i = layoutof(R, (uint32_t)id, NULL, LY_LID)) == MAXFACTS) return 1;
  lookedup(R, i, pc);
  if (R->mode == M_EMIT) {
    if ((it = newitem(R, stidx("tm_lid_%d", t))) < 0 ||
        !exititem(R, it, newguard(R, pc, FB_MT))) return 0;
    R->items[it].a = (uint32_t)id;
  }
  newfact(R, s, i);
  return 1;
}

/* before a typed access at 'pc' (cache 'nc') to 'key' of the table of slot
   'a', in register 't': its layout is checked, unless known ('w': slow path);
   or, with 'how', by the access itself, in this way */
static int layoutchk (TR *R, int pc, int a, int t, uint32_t nc,
                      const void *key, int ty, Ref w, int *how) {
  int it, how_, s = srcof(R, a);
  int i = layoutof(R, nc, key, ty);
  if (i < MAXFACTS) lookedup(R, i, pc);
  if (hasfact(R, s, i)) return 1;
  if (!lidchk(R, pc, a, t, nc, key)) return 0;
  how_ = nodeknown(R, s, nc, key);  /* c: check all, k: the key, q: the type */
  how_ = how_ == 'b' ? 'c' : how_ == 's' ? 'k' : 'q';
  if (how != NULL) *how = how_;
  else if (R->mode == M_EMIT) {
    it = t1item(R, stidx("tm_bk%c%c_%d", how_, TYC(ty), t), pc, w);
    if (it < 0) return 0;
    bake(&R->items[it], nc, key);
  }
  newfact(R, s, i);
  return 1;
}

/* the pseudo-slot for the array of the table in slot 's', or -1; with 'h'
   not -1 there may be a new one, wanted in the loop at 'h' */
static int arrslot (TR *R, int s, int h) {
  int k, pc;
  for (k = 0; k < NARR && R->arrof[k] != s; k++) ;
  if (h < 0 || R->mode != M_ANALYZE || R->narr == 0)
    return k < NARR ? ARRS(R) + k : -1;
  if (k == NARR) for (k = 0; k < NARR && R->arrof[k] >= 0; k++) ;
  if (k == NARR) return -1;
  R->arrof[k] = (short)s;
  for (pc = R->h; pc < R->vn; pc = NEXT(R, pc))
    if (inr(R, pc) && R->loop[pc] == h) AIN(R, pc)[ARRS(R) + k] = W_NUM;
  return ARRS(R) + k;
}

/* the register that has it, or -1 */
static int arrreg (TR *R, int s) {
  int k = arrslot(R, s, -1);
  if (k < 0 || !(R->cur[k] & ST_REG)) return -1;
  countuse(R, k);
  return R->mode == M_EMIT ? R->creg[k] : 0;
}

/* did the loop with its count in slot 'l' have two or three turns when it last
   ran, as over the coordinates of a point?  (Its slots may be dead, but mostly
   nothing has overwritten them; a region may have left the index at 1.)  Or
   does it always, 'for d = -1, 1', or have a step that is not the constant 1? */
static int shortloop (TR *R, int h, int l) {
  const Instruction *j = &R->code[h - 4];  /* the start and the limit */
  const TValue *o = (l + 2 < R->nr) ? frameval(R, l + 2) : NULL;
  if (stepone(R, h - 1) != 1 ||
      (GET_OPCODE(j[0]) == OP_LOADI && GET_OPCODE(j[1]) == OP_LOADI &&
       GETARG_sBx(j[1]) - GETARG_sBx(j[0]) <= 2)) return 1;
  return o != NULL && ttisinteger(o) && ttisinteger(o - 2) && ttisinteger(o - 1) &&
         ivalue(o - 1) == 1 && l_castS2U(ivalue(o)) + l_castS2U(ivalue(o - 2)) - 2u <= 1u;
}

/* is the integer in slot 'c' the index of the counted loop around 'pc', or that
   and values that the loop does not change ('*from': the fact that says so),
   plus a constant?  Then '*nc' has the slot of the loop and the constant */
static int byindex (TR *R, int pc, int c, uint32_t *nc, const void **from) {
  int h = R->loop[pc], e = h < 0 ? 0 : R->lend[h], l = e ? GETARG_A(R->code[e]) : 0;
  int s = srcof(R, c);
  State v = R->cur[s];
  Facts f;
  *from = NULL;
  *nc = (uint32_t)l | 127u << 8;
  if ((v & ST_SUM) && !luaJ_mutated("t2.index.off")) *nc = (uint32_t)l | OFF(v) << 8;
  if (v & ST_SUM) s = SRC(v);
  if (e == 0 || s == l + 2) return e;
  if ((f = R->facts[s] & R->kind[LY_INDEX]) == 0) return 0;
  if (!luaJ_mutated("t2.index.from")) *from = &R->layout[__builtin_ctzll(f)];
  return 1;
}

/* the fact LY_INDEX about the sum of slots 'x' and 'y' ('sub': x - y), or -1 */
static int indexsum (TR *R, int pc, int x, int y, int sub) {
  int k, h = R->loop[pc];
  uint32_t nc, o;
  const void *from;
  if (h < 0 || peekn(R, pc, x) != TY_INT || peekn(R, pc, y) != TY_INT) return -1;
  if (!sub && !byindex(R, pc, x, &nc, &from)) { k = x; x = y; y = k; }
  o = luaJ_mutated("t2.index.fixed") ? (uint32_t)srcof(R, y) + 1 + (127u << 8)
                                     : fixed(R, h, y);
  if (o == 0 || !byindex(R, pc, x, &nc, &from)) return -1;
  if (sub && !luaJ_mutated("t2.index.sub")) o |= 1u << 24;
  k = layoutcl(R, nc, (void *)(uintptr_t)o, from, LY_INDEX, NULL);
  return k < MAXFACTS ? k : -1;
}

/* how many instructions of loop 'h' load the upvalue with the pseudo-slot 's' */
static int loadsup (TR *R, int h, int s) {
  int pc, n = 0;
  for (pc = h; s >= R->nr && pc < R->vn; pc = NEXT(R, pc))
    n += inr(R, pc) && R->loop[pc] == h && !R->ctxof[pc] &&
         GET_OPCODE(R->code[pc]) == OP_GETUPVAL && R->nr + GETARG_B(R->code[pc]) == s;
  return n;
}

/* loop 'h' is to keep the table that each turn loads into slot 'b' before 'pc', from
   an upvalue of the region's function */
static int keepup (TR *R, int pc, int h, int b) {
  Kept v;
  int k;
  while (--pc >= h && (GET_OPCODE(R->code[pc]) != OP_GETUPVAL || R->ctxof[pc] ||
                       GETARG_A(R->code[pc]) != b)) ;
  if (pc < h || R->same[pc] != 2 || R->loop[pc] != h ||
      findfb(R, pc, b, 0) != NULL) return -1;
  v = place(R, h, pc);
  if (v.b == 0 || R->mode != M_ANALYZE || BIT(&R->lw[h * 4], LW_BRIDGE)) return -1;
  v.ty = TY_TAB;
  for (k = 0; k < R->nkept; k++) if (memcmp(&R->kept[k], &v, sizeof(v)) == 0) return -1;
  if (newkept(R, &v) >= 0) R->more |= 1;
  return -1;
}

/*
** Floats by the index of a loop: 'for i = lo, hi do ... a[i] ... end'.  Its
** first iteration checks all of them at once; the others read and store them
** without looking at size and tags.  (Not in the loop's own region: that is
** entered in the middle, after each time that the loop was left, and would
** check all again.)  Is it known that item R[c] of the table R[b] is a float?
** If so, returns the slot that has the table in memory (not 'b' when that is
** a copy: it might be written for this only, each time), or the pseudo-slot of
** one that the loop keeps ('keptslot'); -1: no; -2: error.
*/
static int items (TR *R, int pc, int b, int c, int check) {
  int i, k, it, s = srcof(R, b), h = R->loop[pc], l, up = -1;
  uint32_t nc;
  const void *from;
  if (!byindex(R, pc, c, &nc, &from)) return -1;
  l = (int)(nc & 0xff);
  if (s >= R->nr) { up = s; s = b; }  /* an upvalue */
  i = layoutcl(R, nc, NULL, from, LY_FLOATS, NULL);
  if (!hasfact(R, s, i)) {
    int st = R->cur[up < 0 ? s : up], used = (R->mode == M_ANALYZE);
    if (!check || i == MAXFACTS || R->nodes[R->n].steady || shortloop(R, h, l) ||
        (!R->r->fun && h == R->h) || findfb(R, pc, b, FB_FLOATS) != NULL ||
        (TYPE(st) != TY_TAB && (TYPE(st) || !guesstab(R, pc, b)))) return -1;
    k = R->nodeof[(h - R->h) * TR_PCNODES + 1];  /* do the others use it? */
    if (!used && (k < 0 || !(R->nodes[k].facts[s] >> i & 1))) return -1;
    if (up >= 0) {
      if (b >= R->nf || BIT(&R->lw[h * 4], b)) return keepup(R, pc, h, b);
      if (!endcopy(R, b)) return -2;  /* (the loop does not change the slot) */
    }
    if (!flush1(R, s) || !flush1(R, l) || !flush1(R, l + 1)) return -2;
    if (R->mode == M_EMIT) {
      Opnd x;
      int r;
      if ((TYPE(st) != TY_TAB && !typeditem(R, s, TY_TAB, 0, -1, pc, s, 0)) ||
          !keyopnd(R, &x, c, -1) || (r = iopnd(R, &x)) < 0) return -2;
      it = slotitem(R, stidx("tm_rchk_%d", r), l);
      if (!guarditem(R, it, pc, b, FB_FLOATS)) return -2;
      R->items[it].rb = SLOTS(s);
      R->items[it].ko = luaJ_mutated("t2.index.key") ? 127 : x.off;
      R->items[it].bn[0].off = (uint32_t)i;  /* (for the check) */
    }
    newfact(R, s, i);
    if ((k = arrslot(R, s, h)) >= 0 && (k = setreg(R, k, TY_INT, 0)) >= 0 &&
        R->mode == M_EMIT) {
      if ((it = newitem(R, stidx("tm_arr_%d", k))) < 0) return -2;
      R->items[it].rb = SLOTS(s);
    }
  }
  return flush1(R, s) ? s : -2;
}

/*
** Items from one turn of a loop to the next: 'for i = .. do t[i] = f(t[i-1])'.
** The number stored in t[i] (at 'cset') stays in a register, as the first of
** two pseudo-slots.  At the end of the turn ('cend') it is the second one, the
** item t[i-1] of the next turn, if the step is what the key of the load (at
** 'cget') needs.  Any other store that may be to t[i] forgets both, and another
** table in the slot of 't' ('newvalues'); there is no bridge in such loops.
** The store and the load are in different parts of a turn, so that both
** pseudo-slots can have the same register.
*/
static void carry (TR *R) {
  int e, g, s, h, pc, step;
  for (s = R->h + 1; s < R->vn && !R->cend; s = NEXT(R, s)) {
    Instruction i = R->code[s], j;
    if (!inr(R, s) || GET_OPCODE(i) != OP_SETTABLE || GETARG_k(i) || R->inl[s] ||
        (h = R->loop[s]) < 0 || (e = R->lend[h]) == 0 || R->ctxof[s] != R->ctxof[e] ||
        GETARG_B(i) != GETARG_A(R->code[e]) + 2) continue;
    j = R->code[h - 2];  /* before the FORPREP; a guess: 't2_step' checks it */
    step = GET_OPCODE(j) == OP_LOADI ? GETARG_sBx(j) : 1;
    for (g = h + 2; g < s && !R->cend; g++) {
      j = R->code[g - 2];
      if (GET_OPCODE(R->code[g]) == OP_GETTABLE && R->loop[g] == h && !R->inl[g] &&
          GETARG_B(R->code[g]) == GETARG_A(i) && GET_OPCODE(j) == OP_ADDI &&
          GETARG_A(j) == GETARG_C(R->code[g]) && GETARG_B(j) == GETARG_B(i) &&
          (step == 1 || step == -1) && GETARG_sC(j) == -step &&
          findfb(R, e, GETARG_A(R->code[e]) + 1, 0) == NULL) {
        R->cget = g; R->cset = s; R->cend = e;
      }
    }
  }
  if (!R->cend) return;
  R->narr = NPSEUDO;
  for (pc = 0; pc < NCARRY; pc++)
    R->arrof[NARR + NUPT + pc] = (short)GETARG_A(R->code[R->cset]);
}

/* what 'ant' says of the pseudo-slots of 'carry' */
static void antcarry (TR *R) {
  int pc, k = CARRY(R), h = R->cend ? R->loop[R->cend] : 0;
  for (pc = R->h; R->cend && pc < R->vn; pc = NEXT(R, pc)) {
    int at = pc;
    if (!inr(R, pc) || R->loop[pc] != h) continue;
    while (R->ctxof[at] != R->ctxof[h]) at = CT(R, at)->callpc;
    if (at > R->cset) AIN(R, pc)[k] = W_NUM;
    if (at >= R->cset && at < R->cend) AOUT(R, pc)[k] = W_NUM;
    if (at <= R->cget) AIN(R, pc)[k + 1] = W_NUM;
    if (at < R->cget || at == R->cend) AOUT(R, pc)[k + 1] = W_NUM;
  }
}

/* number 'c' of those two has the value of type 'ty' in register 'reg' now */
static int setcarry (TR *R, int c, int ty, int reg) {
  int d = setreg(R, CARRY(R) + c, ty, 0);
  if (R->mode == M_MARK) R->wwt[webfind(R, WOUT(R, R->n, CARRY(R) + c))] += R->w;
  return R->mode != M_EMIT || d < 0 || movereg(R, ty, d, reg);
}

/* the end of a turn; 'v': the state of the first one */
static int nextcarry (TR *R, int pc, int v) {
  int it, k = CARRY(R), s = GETARG_A(R->code[pc]) + 1;
  if (R->mode == M_EMIT) {  /* the step */
    if ((it = slotitem(R, JIT_ST_t2_step, s)) < 0) return 0;
    R->items[it].kc = pooli(R, -(lua_Integer)GETARG_sC(R->code[R->cget - 2]));
    if (!guarditem(R, it, pc, s, 0)) return 0;
  }
  if (R->mode == M_MARK) webjoin(R, WIN(R, R->n, k), WOUT(R, R->n, k + 1));
  return setcarry(R, 1, TYPE(v), R->creg[k]);
}

/*
** Values that stay the same in a loop: 'for i = .. do .. self.rows[j][i] ..'.
** The first turn leaves what such a load gives in a slot of its own, after
** those of the frames; the others copy it from there, without the load and its
** checks.  What it loads from is a slot that the loop does not write or another
** such value ('fixed'), also by a copy, as the arguments of an inlined call are.
** Typed loads find it in that table itself: what '__index' leads to is not kept.
** So does what upvalues of inlined functions have, when the loop does not change
** which function it is, and a function to be called ('ty' 0).
** There are no bridges in such loops (one in a function that is inlined ends it
** for all: 'LW_BRIDGE'), so that only stores could change one of
** these places: those to fields have other names, and those of numbers to items
** go to a place that has no table, which is checked ('lowset'); all others end
** it ('nokept').
** A number in a field may also be stored by the loop, always through the slot
** it is loaded from ('st'): the slot gets the new value, too ('stkept'), so that
** 's.n = s.n + x' does not wait for the store of the turn before.
*/

static int numload (TR *R, int pc, int a);

/* the value of slot 's' as an operand that loop 'h' does not change, or 0 */
static uint32_t fixed (TR *R, int h, int s) {
  int v = R->cur[s];
  uint32_t off = (v & ST_SUM) ? OFF(v) : 127;
  if (ISVT(v)) return 0;
  if (v & PENDING) s = SRC(v);
  if (s < R->nf ? BIT(&R->lw[h * 4], s) :
      s < R->nr ? (!ISKEPT(R, s) || R->kept[s - KEPT(R)].h != h ||
                   (R->kept[s - KEPT(R)].st && !luaJ_mutated("t2.keep.stored")) ||
                   !R->cur[s]) :
      (ISARR(R, s) || s == ROOM(R) || R->lw[h * 4 + 3] >> 63)) return 0;
  return (uint32_t)s + 1 + (off << 8);
}

/* the place that the instruction at 'pc' of loop 'h' loads from or stores to;
   without 'b': not a fixed one */
static Kept place (TR *R, int h, int pc) {
  Instruction i = R->code[pc];
  OpCode op = GET_OPCODE(i);
  int k = op >= OP_SETTABUP ? GETARG_B(i) : GETARG_C(i);
  Kept v;
  memset(&v, 0, sizeof(v));
  v.h = h;
  if (R->ctxof[pc] && (op == OP_GETUPVAL || op == OP_GETTABUP)) {
    v.op = KUPVAL; v.c = (uint32_t)GETARG_B(i);
    if (op == OP_GETTABUP) v.key = fieldkey(CT(R, pc)->p, i);
    if (!(R->lw[h * 4 + 3] >> 63) || luaJ_mutated("t2.keep.setup")) {
      int is = factof(R, CT(R, pc)->off - 1, LY_IS);
      v.b = is < MAXFACTS ? (uint32_t)is + 1 + KCLOSURE
                          : fixed(R, h, CT(R, pc)->off - 1);
    }
    return v;
  }
  if (op == OP_GETUPVAL) {  /* of the region's own function */
    v.op = KUPVAL; v.c = (uint32_t)GETARG_B(i);
    if (!(R->lw[h * 4 + 3] >> 63)) v.b = KCLOSURE;
    return v;
  }
  if (op != OP_SETTABUP || !R->ctxof[pc] || luaJ_mutated("t2.keep.othup"))
    v.b = fixed(R, h, fieldtab(R, i));
  if (op == OP_GETI || op == OP_SETI) { v.op = 1; v.c = (uint32_t)k; }
  else if (op != OP_GETTABLE && op != OP_SETTABLE) v.key = fieldkey(CT(R, pc)->p, i);
  else if (peekn(R, pc, k) != TY_INT || (v.c = fixed(R, h, k)) == 0) v.b = 0;
  return v;
}

/* may a store of the loop change what 'v' is loaded from?  (Not that of a
   number, where a table is.)  2: only what 'stkept' may keep up with */
static int unkept (TR *R, const Kept *v) {
  int pc, st = 0;
  if (v->op == KUPVAL && v->key == NULL) return 0;
  for (pc = R->h; pc < R->vn; pc = NEXT(R, pc)) {
    Instruction i = R->code[pc];
    OpCode op = GET_OPCODE(i);
    Kept w;
    if (!inr(R, pc) || R->loop[pc] != v->h || R->retto[pc] >= 0 || R->cold[pc]) continue;
    if (op == OP_CALL && !R->inl[pc] && setsitem(R, pc)) return 1;
    if (op < OP_SETTABUP || op > OP_SETFIELD) continue;
    if (!SETSFIELD(i)) {
      if (R->plan[pc] != P_SET) return 1;
      if (v->key != NULL || v->ty == TY_TAB || luaJ_mutated("t2.keep.item")) continue;
    }
    else if (v->key != fieldkey(CT(R, pc)->p, i) || luaJ_mutated("t2.keep.field"))
      continue;
    w = place(R, v->h, pc);
    if (v->ty == TY_TAB || v->ty == 0 || GETARG_k(i) || (w.b && w.b != v->b) ||
        w.c != v->c || w.op != v->op || R->nost) return 1;
    st = 2;
  }
  return st;
}

/* a slot for 'v', or -1 */
static int newkept (TR *R, const Kept *v) {
  int pc, k = R->nkept;
  if (k >= R->nroom - NTOP || R->mode != M_ANALYZE) return -1;
  memcpy(&R->kept[R->nkept++], v, sizeof(*v));
  for (pc = R->h; pc < R->vn; pc = NEXT(R, pc))
    if (inr(R, pc) && R->loop[pc] == v->h)
      AIN(R, pc)[KEPT(R) + k] = AOUT(R, pc)[KEPT(R) + k] = W_NUM | W_TAB;
  return KEPT(R) + k;
}

/* the value of slot 's' now, as an operand in 'kept', or 0; 'st' is 3 if loop
   'h' changes it */
static uint32_t operand (TR *R, int h, int s, int *st) {
  int o = R->cur[s];
  if (!fixed(R, h, s)) *st = 3;
  if (o & PENDING) s = SRC(o);
  if (s >= R->nr || s == GETARG_A(R->code[R->pc]) ||  /* (x = x + y, o = o.next:
         copies of x get their value first) */
      (s >= R->nf && (!ISKEPT(R, s) || R->kept[s - KEPT(R)].st))) return 0;
  return (uint32_t)s + 1 + ((o & ST_SUM ? OFF(o) : 127u) << 8);
}

/* the slot for 'v', which 'pc' gives and the loop changes ('st' 3), or -1.  It
   gets one when the analysis finds that it comes a second time in a turn */
static int again (TR *R, int pc, const Kept *v) {
  int k;
  if (R->nost) return -1;
  for (k = 0; k < R->nkept; k++)
    if (memcmp(&R->kept[k], v, sizeof(*v)) == 0) return KEPT(R) + k;
  if (R->mode != M_ANALYZE) return -1;
  if (R->same[pc] == 4) return newkept(R, v);
  if (R->same[pc] != 5) return -1;
  for (k = 0; k < NSEEN; k++)
    if (R->seen[k].pc != pc && R->same[R->seen[k].pc] != 4 &&
        memcmp(&R->seen[k].v, v, sizeof(*v)) == 0) {
      if (R->nsums < NKEPT) {
        R->same[R->rep[R->nsums++] = R->seen[k].pc] = 4;
        R->more |= R->nkept < R->nroom - NTOP ? 1 : 2;
      }
      R->seen[k].v.st = 0;
      return -1;
    }
  k = R->iseen++ % NSEEN;
  R->seen[k].v = *v; R->seen[k].pc = pc;
  return -1;
}

/*
** Integer products and sums are kept too, mostly for the keys of arrays, as
** (y - 1) * w + x: a product of values that the loop does not change ('st' 0),
** and what comes more than once in a turn, until one of its operands changes
** ('endsums').  The latter are found by the analysis ('seen'), which then
** starts again.
*/
static int keptsum (TR *R, int pc) {
  Instruction i = R->code[pc];
  int k, h = R->loop[pc];
  uint32_t s[2];
  Kept v;
  if (h < 0 || R->plan[pc] != P_ARITH) return -1;
  memset(&v, 0, sizeof(v));
  v.h = h; v.op = GET_OPCODE(i); v.ty = TY_INT;
  for (k = 0; k < 2; k++) {
    int x = k ? GETARG_C(i) : GETARG_B(i);
    if (peekn(R, pc, x) != TY_INT || (s[k] = operand(R, h, x, &v.st)) == 0) return -1;
  }
  k = s[0] > s[1];  /* (in any order) */
  v.b = s[k]; v.c = s[!k];
  if (v.st) return (R->same[pc] == 5 && (AOUT(R, pc)[GETARG_A(i)] &
                    (W_NUM | W_ARI)) != W_NUM) ? -1 : again(R, pc, &v);
  for (k = 0; k < R->nkept; k++)
    if (memcmp(&R->kept[k], &v, sizeof(v)) == 0) return KEPT(R) + k;
  return R->same[pc] == 2 ? newkept(R, &v) : -1;
}

/* the same for a table in a place that is another one in every turn:
   'o.pos.x = o.pos.x + ..', 't[i].x = t[i].x + ..'.  A store to a field of this
   name ends it */
static int kepttab (TR *R, int pc) {
  Instruction i = R->code[pc];
  Kept v;
  memset(&v, 0, sizeof(v));
  v.h = R->loop[pc]; v.ty = TY_TAB;
  if (v.h < 0 || desttype(R, pc, GETARG_A(i)) != TY_TAB ||
      (v.b = operand(R, v.h, GETARG_B(i), &v.st)) == 0) return -1;
  if (GET_OPCODE(i) == OP_GETFIELD) v.key = fieldkey(CT(R, pc)->p, i);
  else if (peekn(R, pc, GETARG_C(i)) != TY_INT ||
           (v.c = operand(R, v.h, GETARG_C(i), &v.st)) == 0) return -1;
  if (v.st == 0) return -1;
  return again(R, pc, &v);
}

#define INSLOTS(x,lo,hi)	((int)((x) & 0xff) > (lo) && (int)((x) & 0xff) <= (hi))
#define CHANGES(v)	((v).st == 3 && (INSLOTS((v).b, lo, hi) || INSLOTS((v).c, lo, hi)))

/* the instruction at 'pc' changes slots: sums of them end */
static int endsums (TR *R, int pc) {
  int k, x, lo, hi;
  if (SETSFIELD(R->code[pc]))
    for (k = 0; k < NSEEN; k++)
      if (R->seen[k].v.key == (void *)fieldkey(CT(R, pc)->p, R->code[pc]))
        R->seen[k].v.st = 0;
  wrslots(R, pc, &lo, &hi);
  for (x = luaJ_mutated("t2.keep.sumfr") ? 0 : R->inl[pc]; x;
       x = R->ctx[x].alt) {  /* its frame */
    if (lo == hi || R->ctx[x].off - 1 < lo) lo = R->ctx[x].off - 1;
    hi = R->nf;
  }
  if (lo == hi) return 1;
  for (k = 0; k < NSEEN; k++) if (CHANGES(R->seen[k].v)) R->seen[k].v.st = 0;
  for (k = 0; k < R->nkept; k++) {
    int s = KEPT(R) + k;
    if (!R->cur[s] || !CHANGES(R->kept[k]) || luaJ_mutated("t2.keep.sum")) continue;
    if (!killcopies(R, s)) return 0;
    newvalues(R, s, s + 1);
    R->cur[s] = 0;
  }
  return 1;
}

/* the slot for the value that the instruction at 'pc' gives in every turn of
   its loop, or -1 */
static int keptslot (TR *R, int pc) {
  Instruction i = R->code[pc];
  Kept v;
  int k, m = -1, a = GETARG_A(i);
  if (GET_OPCODE(i) == OP_MUL || GET_OPCODE(i) == OP_ADD) return keptsum(R, pc);
  if (R->same[pc] > 2) return kepttab(R, pc);
  if (R->same[pc] == 0 || BIT(&R->lw[R->loop[pc] * 4], LW_BRIDGE) ||
      (R->ctxof[pc] && GET_OPCODE(i) == OP_GETUPVAL &&
       isself(R, pc, R->cur, R->facts))) return -1;
  v = place(R, R->loop[pc], pc);
  if (v.b == 0 || v.b >> 8 < (v.op == KUPVAL ? 126 : 127)) return -1;
  v.ty = v.b != KCLOSURE ? desttype(R, pc, a) :
         findfb(R, pc, a, 0) == NULL ? TY_TAB : TY_ANY;  /* ('keepup') */
  if (v.ty == 0) {
    const TValue *f = (AOUT(R, pc)[a] & W_FUN) && findfb(R, pc, a, 0) == NULL &&
                      (v.key != NULL || v.op == KUPVAL) ? specdef(R, pc, 0, &k) : NULL;
    if (f == NULL || !ttisLclosure(f)) return -1;
  }
  for (k = 0; k < R->nkept; k++) {  /* (one that is there: of any type) */
    Kept w = v;
    w.st = R->kept[k].st;
    if (R->cur[KEPT(R) + k]) w.ty = R->kept[k].ty;
    if (memcmp(&R->kept[k], &w, sizeof(w)) == 0) {
      m = KEPT(R) + k;
      if (R->cur[m]) break;
    }
  }
  if (m >= 0 || v.b == KCLOSURE) return m;  /* (own ones: 'keepup') */
  if (R->same[pc] < (v.op == KUPVAL ? 1 : 2) || R->mode != M_ANALYZE ||
      numload(R, pc, a) ||
      (v.st = unkept(R, &v)) == 1) return -1;
  return newkept(R, &v);
}

/* does a table that is kept come from an item? */
static int keptitem (TR *R) {
  int k;
  for (k = 0; k < R->nkept; k++)
    if (R->cur[KEPT(R) + k] && R->kept[k].key == NULL && R->kept[k].op <= 1) return 1;
  return 0;
}

/* a store may change what any of them is */
static int nokept (TR *R) {
  int s;
  for (s = KEPT(R); s < KEPT(R) + R->nkept; s++) {
    if (!killcopies(R, s)) return 0;
    if (!R->cur[s]) continue;
    R->cur[s] = 0; R->facts[s] = 0;
    forget(R, R->kind[LY_INDEX]);
  }
  return 1;
}

/* a store may be to the place of a value that is kept, which ends; the slot of
   the one whose place it surely is, or -1 (-2: error) */
static int stkept (TR *R, int pc) {
  Kept w = place(R, R->loop[pc], pc);
  int k, m = -1;
  for (k = 0; k < R->nkept; k++) {
    const Kept *v = &R->kept[k];
    int s = KEPT(R) + k;
    if (!v->st || ISSUM(v) || v->key != w.key ||
        (v->st == 3 && (v->key == NULL || luaJ_mutated("t2.keep.tabst"))))
      continue;  /* (no key: see 'lowset') */
    if (v->st == 2 && v->h == w.h && v->b == w.b && v->c == w.c && v->op == w.op) {
      if (R->cur[s]) m = s;
    }
    else if (luaJ_mutated("t2.keep.other")) continue;
    if (!killcopies(R, s)) return -2;  /* (also if it was forgotten itself) */
    newvalues(R, s, s + 1);  /* (also as the key of an item) */
    R->cur[s] = 0;
  }
  return m;
}

/* the value of type 'ty' in register 'r' is stored where that of slot R->into
   comes from */
static int keepst (TR *R, int ty, int r) {
  int d;
  if (R->into < 0 || ty != R->kept[R->into - KEPT(R)].ty) return 1;
  return def(R, R->into, ty, &d) &&
         (R->mode != M_EMIT || (movereg(R, ty, d, r) && stdef(R, R->into, ty, d)));
}

/* the loads from 'pc' on, up to 'end', that may give the same in every turn of
   loop 'h' ('same'); the number of those that each turn comes to (2, 'each'):
   what others give is not known at the end of the turn, but they may give the
   same as one of these.  'fx': slots that now have a value that the loop does
   not change.  'res': does the function return one? */
static int sameloads (TR *R, int pc, int end, int h, uint64_t *fx, int each,
                      int *res) {
  int n = 0, far = each ? pc : end, k, lo, hi, t[MAXFNS];
  for (; pc < end; pc++) {
    Instruction i = R->code[pc];
    OpCode op = GET_OPCODE(i);
    int a = GETARG_A(i), b = getarg(i, POS_B, SIZE_B), x = R->inl[pc], fix = 0;
    int obj, up = !R->ctxof[pc] || (int)BIT(fx, CT(R, pc)->off - 1);
    if (!inr(R, pc) || R->loop[pc] != h) continue;
    obj = (op == OP_SELF && BIT(fx, b));
    if (R->retto[pc] >= 0) {
      if (op == OP_MOVE) *res = BIT(fx, b);
      far = end;
      continue;
    }
    for (k = x ? 0 : succs(R, pc, t); k-- > 0; )
      if (t[k] > far && t[k] > pc + 1 && R->loop[t[k]] == h) far = t[k];
    if (x && ((op == OP_TAILCALL && BIT(fx, a)) ||
              (R->ctx[x].skip && onemt(R, pc, a))))
      SETBIT(fx, FUN0(&R->ctx[x]));
    if (x && R->ctx[x].alt == 0)
      n += sameloads(R, R->ctx[x].start, R->ctx[x].start + R->ctx[x].n, h, fx,
                     pc >= far, &fix);
    else if (x || R->cold[pc] || R->open[pc]) ;
    else switch (op) {
      case OP_MOVE: case OP_ADDI: fix = BIT(fx, b); break;
      case OP_SELF:  /* (maybe always the same method) */
        fix = !findfb(R, pc, a, 0) && !findfb(R, pc, a, FB_FN) &&
              !findfb(R, pc, a, FB_MT);
        break;
      case OP_VARARGPREP: fix = R->ctxof[pc] && BIT(fx, FUN0(CT(R, pc))); break;
      case OP_GETUPVAL: /* FALLTHROUGH */
      case OP_GETTABLE: case OP_GETI: case OP_GETTABUP: case OP_GETFIELD:
        fix = (op == OP_GETTABUP || op == OP_GETUPVAL ? up : (int)BIT(fx, b)) &&
              (op != OP_GETTABLE || (R->plan[pc] == P_GET && BIT(fx, GETARG_C(i))));
        R->same[pc] = (unsigned char)(fix ? 1 + (pc >= far) : 0);
        if ((R->same[pc] == 1 || !R->ctxof[pc]) && op == OP_GETUPVAL) {  /* 'lacks' */
          const TValue *v = specdef(R, pc, 0, &k);
          n += v != NULL && (ttistable(v) || (R->ctxof[pc] && ttisLclosure(v)));
        }
        else n += R->same[pc] >> 1;
        if ((op == OP_GETFIELD || (op == OP_GETTABLE && R->plan[pc] == P_GET)) &&
            !fix && pc >= far) R->same[pc] = 5;
        break;
      case OP_ADD:
        if (pc + 2 >= far) R->same[pc] = 5;
        break;
      case OP_MUL:
        fix = BIT(fx, b) && BIT(fx, GETARG_C(i));
        R->same[pc] = (unsigned char)(fix ? 1 + (pc + 2 >= far) : 0);
        n += R->same[pc] >> 1;
        for (k = pc - 1; R->same[pc] == 2 && k > pc - 8 && k >= R->h && inr(R, k); k--)
          if (GET_OPCODE(R->code[k]) == OP_ADDI && (GETARG_A(R->code[k]) == b ||
              GETARG_A(R->code[k]) == GETARG_C(i))) R->same[k] = 3;  /* ('addkey') */
        break;
      default: break;
    }
    wrslots(R, pc, &lo, &hi);
    for (; lo < hi && lo < R->nf; lo++) CLRBIT(fx, lo);
    if (fix) SETBIT(fx, op == OP_VARARGPREP ? CT(R, pc)->off - 1 : a);
    if (obj) SETBIT(fx, a + 1);
  }
  return n;
}

/* what loops write, and how many values they may keep */
static void loopsets (TR *R) {
  int pc, lo, hi, k, x, n = 0;
  for (pc = R->h; pc < R->vn; pc = NEXT(R, pc)) {
    int h = R->loop[pc];
    R->same[pc] = 0;
    if (!inr(R, pc) || h < 0) continue;
    if (GET_OPCODE(R->code[pc]) == OP_SETUPVAL && R->retto[pc] < 0) {
      if (!luaJ_mutated("t2.keep.upval")) R->lw[h * 4 + 3] |= (uint64_t)1 << 63;
      continue;
    }
    wrslots(R, pc, &lo, &hi);
    for (; lo < hi && lo < R->nf; lo++) SETBIT(&R->lw[h * 4], lo);
    for (x = luaJ_mutated("t2.keep.frame") ? 0 : R->inl[pc]; x; x = R->ctx[x].alt)
      for (k = R->ctx[x].off - 1; k < R->nf; k++) SETBIT(&R->lw[h * 4], k);
  }
  for (pc = R->h; pc < R->vn; pc = NEXT(R, pc))
    if (inr(R, pc) && R->loop[pc] == pc) {
      uint64_t fx[4];
      for (k = 0; k < 4; k++) fx[k] = ~R->lw[pc * 4 + k];
      n += sameloads(R, pc, R->ctxof[pc] ? CT(R, pc)->start + CT(R, pc)->n : R->e + 1,
                     pc, fx, 1, &x);
    }
  for (k = 0; k < R->nsums; k++, n++) R->same[R->rep[k]] = 4;
  R->nroom = n == 0 ? 0 : (n < NKEPT ? n : NKEPT) + NTOP;
  if (R->nr + R->nroom > 200) R->nroom = 0;
  R->nr += R->nroom;
}

/* the item of an array with key 'o' as a fact, or MAXFACTS */
static int itemkey (TR *R, const Opnd *o) {
  return (o->isk || o->slot < 0 || o->slot >= R->nr) ? MAXFACTS :
         layoutof(R, (uint32_t)o->slot | o->off << 8, NULL, LY_ITEM);
}

/* (EMIT) item 'it' has key 'o', in a register ('keyname'); 'el': see 'items' */
static void setkey (TR *R, int it, const Opnd *o, int el) {
  Item *t = &R->items[it];
  t->ko = o->isk ? (uint32_t)o->i - 1 : o->off;
  if (el >= 0) { t->t1pc = -1; t->rb = SLOTS(el); }
}

/* (EMIT) the end of the name of an array access: the register of the key 'o',
   or a constant, and the table's register, if any */
static int keyname (TR *R, char *ks, Opnd *o, int t) {
  int s = 0;
  if (o->isk) strcpy(ks, "_k");
  else {
    if ((s = iopnd(R, o)) < 0) return 0;
    sprintf(ks, "_%d", s);
  }
  if (t >= 0) sprintf(ks + strlen(ks), "_%d", t);
  return 1;
}

/* the value of slot 'a', which is in memory, is kept, too */
static int keepmem (TR *R, int a) {
  Item *t;
  if (R->into < 0) return 1;
  if (!killcopies(R, R->into) || !(t = put(R, JIT_ST_t2_movemem, R->into))) return 0;
  t->rb = SLOTS(a);
  R->cur[R->into] = ST_OK;
  return 1;
}

/* the slot of a value that is kept has it now: that of the instruction, too */
static int copyinto (TR *R, int pc) {
  if (R->into < 0) return 1;
  newvalues(R, R->into, R->into + 1);
  R->iscopy = 1;
  if (R->isdiv >= 0) newfact(R, R->into, R->isdiv);
  return copyslot(R, GETARG_A(R->code[pc]), R->into);
}

/* a typed load of R[a]: stencil tm_<pre>get<type>_<d><key>; 'pre': the table
   is in its slot (a), in a register (p), and known to have such items (r; x: by
   the address of its array), the field (b; f: looked for in some places) or a
   string as key (d); 'c': the key of an array; 'el': see 'items' */
static int typedload (TR *R, int pc, int a, int ty, int pre,
                      const char *key, const Opnd *c, int el) {
  Ref w = (el < 0) ? newslow(R, pc, 1) : ref(K_NEXT, 0);
  int d, how = 0, hash = findfb(R, pc, a, FB_HASH) != NULL;
  if (pre == 'b' &&
      !layoutchk(R, pc, fieldtab(R, R->code[pc]), key[1] - '0', bakedsite(R, pc),
                 KEYOF(R, pc), ty, w, &how)) return 0;
  if (c != NULL && el < 0 && (!hash || luaJ_mutated("t2.hash.get")))
    newfact(R, srcof(R, GETARG_B(R->code[pc])), itemkey(R, c));
  if (R->into >= 0) a = R->into;
  if (!def(R, a, ty, &d)) return 0;
  if (R->mode == M_EMIT) {
    int it, via7 = (ty == TY_FLT && strchr("ahd", pre) != NULL);
    it = t1item(R, how ? stidx("tm_bl%c%c_%d%s", how, TYC(ty), d, key) :
                stidx("tm_%cget%c_%d%s", pre, TYC(ty), via7 ? 7 : d, key),
                pc, w);
    if (it < 0) return 0;
    if (c != NULL) setkey(R, it, c, el);
    if (via7 && !movereg(R, TY_FLT, d, 7)) return 0;
    if (pre == 'b' || pre == 'f')
      bake(&R->items[it], bakedsite(R, pc), KEYOF(R, pc));
    if (!stdef(R, a, ty, d)) return 0;
  }
  return copyinto(R, pc) && fall(R, pc + 1);
}

/*
** Is the load at 'pc' of a number that is sometimes an integer, and the next
** instruction adds a float to it and puts the sum in the same slot?  Then the
** load can convert it: nobody sees the integer.
*/
static int numload (TR *R, int pc, int a) {
  int s;
  Opnd x, y, *o;
  if (!inr(R, pc + 1) || !ISADDMUL(GET_OPCODE(R->code[pc + 1])) ||
      GETARG_A(R->code[pc + 1]) != a || R->plan[pc + 1] != P_ARITH ||
      guessdef(R, pc, a) != TY_NUM) return 0;
  operands(R, pc + 1, &x, &y);
  o = (x.slot == a) ? &y : &x;
  if (x.isk || (o == &x && y.slot != a)) return 0;
  if (o->isk) return o->ty == TY_FLT;
  s = srcof(R, o->slot);
  return o->slot != a && s != a && TYPE(R->cur[s]) == TY_FLT;
}

/* ... from the array (p; a: the table is in its slot) or a field ('nodeknown') of the
   table in register 't' */
static int lownum (TR *R, int pc, int a, int pre, const char *key, const Opnd *c) {
  Ref w = newslow(R, pc, 1);
  int d, it;
  if (!def(R, a, TY_FLT, &d)) return 0;
  if (R->mode == M_EMIT) {
    if ((it = t1item(R, stidx("tm_%cgetn_7%s", pre, key), pc, w)) < 0) return 0;
    if (c != NULL) setkey(R, it, c, -1);
    else bake(&R->items[it], bakedsite(R, pc), KEYOF(R, pc));
    if (!movereg(R, TY_FLT, d, 7) || !stdef(R, a, TY_FLT, d)) return 0;
  }
  return fall(R, pc + 1);
}

/*
** The load at 'pc' gives an integer or a float: the ways part at once ('waykey').
** 'it' (EMIT): its item, which has a number of the frequent kind ('mostly') in the
** scratch register, or goes to TARGET with the other one in slot 'a'; or -1: the
** value is in slot 'a', where 't2_num' looks.
*/
static int mostly (TR *R, int pc, int a) {
  const TRFb *f = findfb(R, pc, a, 0);
  return (f != NULL && f->here) ? 7 : 5;
}
static int lowway (TR *R, int pc, int a, int it) {
  int d = R->creg[a], inslot = R->mode == M_EMIT && it < 0, r = mostly(R, pc, a);
  int ty = (r == 7) ? TY_FLT : TY_INT;
  State old = R->cur[a];
  Ref rj;
  if (inslot) {
    R->cur[a] = 0;
    if ((it = slotitem(R, stidx("t2_num_%d", r), a)) < 0) return 0;
    R->items[it].x0 = newexit(R, EX_GUARD, pc + 1, pc, a, 0);
  }
  R->cur[a] = (State)(TY_INT + TY_FLT - ty);
  if (!branch(R, pc + 1, 0, &rj)) return 0;
  R->cur[a] = old; R->creg[a] = (signed char)d;
  if (R->mode == M_EMIT) R->items[it].target = rj;
  if (!def(R, a, ty, &d)) return 0;
  if (R->mode == M_EMIT) {
    if ((R->cur[a] & ST_REG) ? !movereg(R, ty, d, r)
                             : !inslot && !stdef(R, a, ty, r)) return 0;
    if ((R->cur[a] & ST_REG) && inslot) R->cur[a] = (State)(ty | ST_REG);
  }
  return fall(R, pc + 1);
}

/* does the load at 'pc' into slot 'a' give integers and floats, as numbers? */
static int isway (TR *R, int pc, int a) {
  return R->into < 0 && (AOUT(R, pc)[a] & W_NUM) && inr(R, pc + 1) &&
         guessdef(R, pc, a) == TY_NUM && addmixed(R, a) >= 0;
}

/* a table that has no register but is known to be one: through the scratch
   register, unless the key ('o') has it */
static int tabscr (TR *R, int s, const Opnd *o) {
  int c = R->cur[srcof(R, s)];
  if (R->mode != M_EMIT || (c & ST_REG) || TYPE(c) != TY_TAB ||
      o->mem) return -1;
  return ldslot(R, TY_TAB, ISCR, s) ? ISCR : -1;
}

static int wayof (TR *R, int pc, int c);
/*
** Does the instruction after the load at 'pc' test its value, which nobody else
** uses?  Then the load does it, and stores nothing: v: is it true?  n: is it not
** nil?  s: is it this short string?  't': the table's register, or -1
*/
static int looks (TR *R, int pc, int t) {
  Instruction i = R->code[pc + 1];
  int k, a = GETARG_A(R->code[pc]), m = R->nodes[R->n].succ[0];
  int isk = GET_OPCODE(i) == OP_EQK;
  const TValue *kb = isk ? &KT(R, pc)[GETARG_B(i)] : NULL;
  if (R->mode == M_EMIT ? m < 0 || R->nodes[m].pc == pc + 1
                        : t < 0 && TYPE(R->cur[srcof(R, GETARG_B(R->code[pc]))]) !=
                                   TY_TAB)
    return 0;  /* (else it is known now where the ways go) */
  if (!inr(R, pc + 1) || GETARG_A(i) != a || R->pred[pc + 1] || R->retto[pc] >= 0 ||
      !(isk ? ttisnil(kb) || ttisshrstring(kb) : GET_OPCODE(i) == OP_TEST)) return 0;
  for (k = 0; k < 2; k++) {
    int to = wayof(R, pc + 1, k);
    if (!inr(R, to) || (BIT(LV(R, to), a) && !luaJ_mutated("t2.look.use"))) return 0;
  }
  return !isk ? 'v' : ttisnil(kb) ? 'n' : 's';
}

/* ... its item 'it' and the two ways */
static int looked (TR *R, int pc, int how, int it) {
  int yes = wayof(R, pc + 1, how != 'n'), no = wayof(R, pc + 1, how == 'n');
  Ref r;
  if (it < 0 || !defmem(R, GETARG_A(R->code[pc])) ||
      !branch(R, no, no <= pc, &r)) return 0;
  if (R->mode == M_EMIT) {
    R->items[it].target = r;
    R->items[it].cont = ref(K_ITEM, it + 1);
    if (how == 's') {
      R->items[it].baked = 2;  /* ('pc1' is not the one of tier 1) */
      R->items[it].pc1 = ADDR(tsvalue(&KT(R, pc)[GETARG_B(R->code[pc + 1])]));
    }
  }
  return yes <= pc ? jumpback(R, yes) : fall(R, yes);
}

/* the item at 'pc', of any type, by the stencils named 'pre' and 'ks' */
static int anyload (TR *R, int pc, int t, int pre, const char *ks, const Opnd *c, Ref w) {
  int how = looks(R, pc, t), a = GETARG_A(R->code[pc]), it = 0;
  int b = srcof(R, GETARG_B(R->code[pc]));
  if (how == 's') how = 0;
  /* (these templates do not ask for the type: it is checked here when 'b' was
     to be checked on its way to a register and has found none) */
  if (how && t < 0 && TYPE(R->cur[b]) != TY_TAB && !luaJ_mutated("t2.look.tab")) {
    if (!typeditem(R, b, TY_TAB, 0, -1, pc, b, 0)) return 0;
    R->cur[b] = TY_TAB;
  }
  if (!killcopies(R, a)) return 0;
  if (R->mode == M_EMIT) {
    it = t1item(R, how ? stidx("tm_%clook%c%s", pre, how, ks) :
                stidx("tm_%cgetm%s", pre, ks), pc, w);
    if (it < 0) return 0;
    if (c != NULL) setkey(R, it, c, -1);
  }
  return how ? looked(R, pc, how, it) : defmem(R, a) && fall(R, pc + 1);
}

static int lowget (TR *R, int pc) {
  Instruction i = R->code[pc];
  int a = GETARG_A(i), b = GETARG_B(i), isk = GET_OPCODE(i) == OP_GETI;
  int ty, t = -1, el = -1, fk, num;  /* (fk: a float key) */
  int hs = findfb(R, pc, a, FB_HASH) != NULL;
  Opnd c;
  char ks[24];
  if (!isk && srcof(R, b) == srcof(R, GETARG_C(i)))  /* t[t]: no number */
    return memop(R, pc);
  if (R->cend && pc == R->cget && (R->cur[CARRY(R) + 1] & ST_REG)) {
    int k = CARRY(R) + 1, key = R->cur[GETARG_C(i)];
    if ((key & ST_SUM) && SRC(key) == GETARG_A(R->code[R->cend]) + 2 &&
        (int)OFF(key) == GETARG_sC(R->code[pc - 2]) + 127) {
      countuse(R, k);
      ty = TYPE(R->cur[k]); t = R->creg[k];
      return def(R, a, ty, &el) && (R->mode != M_EMIT || (movereg(R, ty, el, t) &&
             stdef(R, a, ty, el))) && fall(R, pc + 1);
    }
  }
  ty = desttype(R, pc, a);
  fk = !isk && peekn(R, pc, GETARG_C(i)) == TY_FLT;
  if (ty == 0) hs = 0;
  if (!hs && !isk && !fk && ty == TY_FLT &&
      (el = items(R, pc, b, GETARG_C(i), 1)) < -1) return 0;
  if (ty == TY_TAB && R->loop[pc] >= 0 && loadsup(R, R->loop[pc], srcof(R, b)) > 1)
    (void)keepup(R, pc, R->loop[pc], b);  /* (its items are also looked up once) */
  if (hs ? !flush1(R, b) : el < 0 && !tabopnd(R, b, a, &t)) return 0;
  if (isk) opimm(&c, GETARG_C(i));
  else if (!keyopnd(R, &c, GETARG_C(i), a)) return 0;
  if (fk && !toint(R, pc, &c)) return 0;
  num = el < 0 && !hs && !(R->cend && pc == R->cget) &&  /* ('spill' may end 'carry') */
        numload(R, pc, a);
  if (el >= 0) t = arrreg(R, el);
  else if (t < 0 && !fk && !hs) t = tabscr(R, b, &c);
  if (R->mode == M_EMIT && !keyname(R, ks, &c, t)) return 0;
  if (num) return lownum(R, pc, a, "ap"[t >= 0], ks, &c);
  if (el < 0 && !hs && isway(R, pc, a)) {
    int it = -1;
    newfact(R, srcof(R, b), itemkey(R, &c));  /* (has a value) */
    if (!killcopies(R, a) || (R->mode == M_EMIT &&
        (it = t1item(R, stidx("tm_%cgetq_%d%s", "ap"[t >= 0], mostly(R, pc, a), ks), pc,
                     newslow(R, pc, 1))) < 0)) return 0;
    if (it >= 0) setkey(R, it, &c, -1);
    return lowway(R, pc, a, it);
  }
  if (ty != 0)
    return typedload(R, pc, a, ty, el < 0 ? (t < 0 ? "ah"[hs] : 'p') : t < 0 ? 'r' : 'x',
                     ks, &c, el);
  return anyload(R, pc, t, "ap"[t >= 0], ks, &c, newslow(R, pc, 0));
}

/* is the address of an array in a register?  ('luaJ_append' moves them) */
static int keepsarr (TR *R) {
  int k, n = 0;
  for (k = 0; k < R->narr && k < NARR; k++) n |= R->cur[ARRS(R) + k] & ST_REG;
  return n && !luaJ_mutated("t2.grow.arr");
}

/* the exit 'w' of a store: the region goes on after it when C has done it.  'any':
   with any new key, else only with the one after a full array.  (The places of
   fields that it knows stay: an integer moves none, and 'memop' has forgotten them) */
static void setback (TR *R, Ref w, int any) {
  Exit *x;
  if (w.kind != K_EXIT || w.v < 0) return;
  x = &R->exits[w.v];
  x->back = keepsarr(R) ? -1 : R->nitems;
  x->any = any && x->fb != FB_RUNS;
}

static int lowset (TR *R, int pc) {
  Instruction i = R->code[pc];
  int a = GETARG_A(i), isk = GET_OPCODE(i) == OP_SETI, c = GETARG_C(i);
  int vk = GETARG_k(i), it, t = -1, isreg, isval, el = -1, fk, item, known;
  int vty = vk ? tagtype(&KT(R, pc)[c]) : TYPE(R->cur[srcof(R, c)]);
  Ref w;
  int knum = vk && !iscollectable(&KT(R, pc)[c]);
  int hs = findfb(R, pc, a, FB_HASH) != NULL, slow = vk && (!knum || hs);
  Opnd b, v;
  char ks[24];
  if (!isk && srcof(R, a) == srcof(R, GETARG_B(i)))  /* t[t]: no number */
    return memop(R, pc);
  fk = !isk && peekn(R, pc, GETARG_B(i)) == TY_FLT;
  if ((vk ? ttisnil(&KT(R, pc)[c]) : vty == TY_UNK) && !luaJ_mutated("t2.item.nil"))
    forget(R, R->kind[LY_ITEM]);
  if (vty != TY_FLT) {
    if (!luaJ_mutated("t2.fact.store")) forget(R, R->kind[LY_FLOATS]);
  }
  else if (!hs && !isk && !fk && !vk && inreg(R, c) &&
           (el = items(R, pc, a, GETARG_B(i), 0)) < -1) return 0;
  hs = hs && !vk && inreg(R, c) && TYPE(R->cur[srcof(R, c)]) != TY_TAB;
  if (hs ? !flush1(R, a) : el < 0 && !tabopnd(R, a, -1, &t)) return 0;
  if (isk) opimm(&b, GETARG_B(i));
  else if (!keyopnd(R, &b, GETARG_B(i), -1)) return 0;
  isreg = !vk && inreg(R, c) && TYPE(R->cur[srcof(R, c)]) != TY_TAB;
  if (!vk && !isreg && !flush1(R, c)) return 0;
  isval = isreg || (!vk && vty == TY_FLT);  /* (from its slot: through register 7) */
  if (el >= 0) t = arrreg(R, el);
  else if (t < 0 && !hs && !fk)
    t = tabscr(R, a, &b);
  if (t >= 0 && slow && R->mode == M_EMIT) {  /* (an object, or the hash part) */
    if (!flush1(R, a)) return 0;
    t = -1;
  }
  v.ty = TY_UNK; v.reg = 0;
  if (isreg && !regopnd(R, &v, c)) return 0;
  if (isval && !isreg) { v.ty = TY_FLT; v.reg = 7; }
  if (fk && !toint(R, pc, &b)) return 0;
  if (R->nkept && el < 0) {
    if (t < 0 || slow || findfb(R, pc, a, FB_SETTAB)) {
      if (!luaJ_mutated("t2.keep.store") && !nokept(R)) return 0;
      R->into = -1;
    }
    else if (R->mode == M_EMIT && keptitem(R)) {
      if (!keyname(R, ks, &b, t)) return 0;
      it = newitem(R, stidx("tm_natm%s", ks));
      if (!guarditem(R, it, pc, a, FB_SETTAB)) return 0;
      setkey(R, it, &b, -1);
    }
  }
  item = (el < 0 && (!hs || luaJ_mutated("t2.hash.set"))) ? itemkey(R, &b)
                                                          : MAXFACTS;
  known = isval && t >= 0 && hasfact(R, srcof(R, a), item);
  if (isval)  /* (a constant may go to the hash part) */
    newfact(R, srcof(R, a), item);
  if (R->mode == M_EMIT) {
    int pre = el < 0 ? (known ? 'k' : t < 0 ? "ah"[hs] : 'p') : t < 0 ? 'r' : 'x';
    if (!keyname(R, ks, &b, t)) return 0;
    R->alone = 1;
    w = (el >= 0 || known) ? ref(K_NEXT, 0) : (isval && !hs) ?
        newguard(R, pc, FB_HASH) : leaveset(R, pc, vk && t >= 0 && !hs);
    R->alone = 0;
    if (isreg && v.ty == TY_FLT && (pre == 'a' || pre == 'h')) {
      if (!movereg(R, TY_FLT, 7, v.reg)) return 0;
      v.reg = 7;
    }
    if (isval && !isreg && !ldslot(R, TY_FLT, 7, c)) return 0;
    it = isval ? stidx("tm_%cset%c_%d%s", pre, TYC(v.ty), v.reg, ks)
               : stidx("tm_%cset%c%s", pre, !vk ? 'm' : knum && t >= 0 &&
                       !ttisnumber(&KT(R, pc)[c]) ? 'b' : 'k', ks);
    if ((it = t1item(R, it, pc, w)) < 0) return 0;
    setkey(R, it, &b, el);
    setback(R, w, !isk && !fk &&
                  (item == MAXFACTS || !isval || luaJ_mutated("t2.new.item")));
    if (vk && knum && t >= 0) {
      R->items[it].baked = 1; R->items[it].bn[0].off = rawtt(&KT(R, pc)[c]);
      memcpy(&R->items[it].pc0, &KT(R, pc)[c].value_, sizeof(uint64_t));
    }
    else if (vk) R->items[it].pc0 = (uint64_t)(uintptr_t)&KT(R, pc)[c];
  }
  if (R->cend && pc == R->cset && isreg &&
      !setcarry(R, 0, v.ty, R->creg[srcof(R, c)])) return 0;
  if (isreg && !keepst(R, v.ty, v.reg)) return 0;
  return fall(R, pc + 1);
}

/* }====================================================== */
