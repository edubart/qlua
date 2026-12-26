/*
** $Id: ljit_r_spec.h $
** Part of the region compiler (ljit_r_tr.c includes it):
** what the code will meet (values and types in the
** live frame, at compile time), and from it the kind of code (plan) of each
** instruction
** See Copyright Notice in lua.h
*/

/*
** {======================================================
** Speculation: values and types in the live frame (compile time)
** =======================================================
*/

/* the template for the NEWTABLE or SETFIELD at 'pc', or NULL */
static const JitTpl *tplof (TR *R, int pc) {
  const JitTpl *t = PI(R, pc)->tpl;
  return (t != NULL && t->more != NULL) ? t->more : t;
}

static int tagtype (const TValue *v) {
  if (v == NULL) return TY_UNK;
  return ttisinteger(v) ? TY_INT : ttisfloat(v) ? TY_FLT : TY_UNK;
}

static int tgt (TR *R, int pc, int h) {
  Ctx *c = CT(R, pc);
  if (R->retto[pc] >= 0) return R->retto[pc];
  if (pc - c->start >= c->n) return pc;  /* (padding) */
  if (h == JIT_HOLE_CONT && R->open[pc] == 3) h = JIT_HOLE_SKIP;  /* ('fusesel') */
  return c->start + luaJ_t1target(c->p, pc - c->start, h);
}

static TRFb *findfact (TRVer *v, const Proto *p, int pc, int slot, int fb) {
  int i;
  for (i = 0; i < v->nfb; i++)
    if (v->fb[i].p == p && v->fb[i].pc == pc && v->fb[i].slot == slot &&
        (fb ? v->fb[i].ty == fb : v->fb[i].ty < FB_NOHOIST))
      return &v->fb[i];
  return NULL;
}

static TRFb *findfb (TR *R, int pc, int slot, int fb) {
  Ctx *c = CT(R, pc);
  return findfact(R->v, c->p, pc - c->start, slot - c->off, fb);
}

/* may the operator at 'pc' with result 'a' be bound to one metatable?  Not when two
   were already: classes with copies of the same operators would cost a version
   for each place */
static int onemt (TR *R, int pc, int a) {
  int i, n = 0;
  for (i = 0; i < R->v->nfb; i++) n += (R->v->fb[i].ty == FB_MT);
  return n < 2 && findfb(R, pc, a, FB_MT) == NULL;
}

/* What was seen in slot 's' as an operand of instruction 'i', which may put its
   result there too ('t[i][j]', 'x = x + y'): a slot of its own */
static int opndslot (Instruction i, int s) {
  OpCode op = GET_OPCODE(i);
  return s + ((op >= OP_GETTABLE && op <= OP_GETFIELD) ||
              (op >= OP_ADDI && op <= OP_BNOT) ? 1 << 10 : 0);
}
static TRFb *findopnd (TR *R, int pc, int s) {
  return findfb(R, pc, opndslot(R->code[pc], s), 0);
}

static const TValue *frameval (TR *R, int s) {
  if (s >= R->nr) return R->cl->upvals[s - R->nr]->v.p;
  if (R->base + s >= R->L->stack_last.p) return NULL;
  return s2v(R->base + s);
}

/* An inlined function with '...' gets its frame as 'luaT_adjustvarargs' makes
   it, after the extra arguments: its OP_VARARGPREP copies the function and the
   parameters there, and OP_VARARG copies the extra arguments, whose number is
   known ('*n' slots from '*to' on; the result is where they come from, and
   'EXTRA' says how many there are) */
#define ISVARG(R,pc)	((GET_OPCODE((R)->code[pc]) == OP_VARARG ||  \
			  GET_OPCODE((R)->code[pc]) == OP_VARARGPREP) &&  \
			 (R)->ctxof[pc] > 0)
#define PREVA(R,pc)	(ISVARG(R, pc) && GET_OPCODE((R)->code[pc]) == OP_VARARGPREP)
#define FUN0(c)		((c)->off - 1 - (c)->va)  /* where the call has it */
#define EXTRA(c)	((c)->va - 1 - (c)->p->numparams)
static int vargs (TR *R, int pc, int *to, int *n) {
  const Ctx *c = CT(R, pc);
  if (GET_OPCODE(R->code[pc]) == OP_VARARG) {
    *to = GETARG_A(R->code[pc]); *n = GETARG_C(R->code[pc]) - 1;
    if (R->ctxof[pc] == 0) *n = 256;  /* (all from A) */
    return c->off - 1 - EXTRA(c);
  }
  *to = c->off - 1; *n = 2 + c->p->numparams;  /* (and nil as the vararg table) */
  return FUN0(c);
}
/* those of them that have a value: the others get nil */
static int hasvargs (TR *R, int pc) {
  int n = CT(R, pc)->off - 1, to, k, b = vargs(R, pc, &to, &k);
  if (GET_OPCODE(R->code[pc]) == OP_VARARGPREP) return 1 + CT(R, pc)->p->numparams;
  return k < n - b ? k : n - b;
}

/* the slots the instruction at pc writes: 'lo' to 'hi' - 1 */
static int wanted (TR *R, int pc);
static inline void wrslots_ (TR *R, int pc, int *lo, int *hi) {
  Instruction i = R->code[pc];
  OpCode op = GET_OPCODE(i);
  int a = GETARG_A(i), n = (testAMode(op) != 0), lim;
  if (R->retto[pc] >= 0) n = (op == OP_JMP) ? 0 : wanted(R, pc);
  else switch (op) {
    case OP_VARARG: case OP_VARARGPREP: vargs(R, pc, &a, &n); break;
    case OP_CALL: n = 256;  /* all from A */
      if (R->ipair[pc]) { a += 2; n = 2; }  /* ('lowipcall' writes A too) */
      break;
    case OP_TFORCALL: a += 3; n = R->ipair[pc] ? 2 : 256; break;
    case OP_SELF: n = 2; break;
    case OP_LOADNIL: n = GETARG_B(i) + 1; break;
    case OP_FORLOOP: case OP_FORPREP: n = 3; break;
    case OP_TESTSET: n = 1; break;
    case OP_SETUPVAL: a = R->nr; n = 256; break;  /* any upvalue */
    case OP_SETTABUP: case OP_SETTABLE: case OP_SETI: case OP_SETFIELD:
    case OP_JMP: case OP_EXTRAARG: case OP_SETLIST: n = 0; break;
    default: break;
  }
  if (n == 0) a = 0;  /* (A may be no slot) */
  lim = R->nf ? R->nf : R->nr;
  *lo = a; *hi = (a < lim && a + n > lim) ? lim : a + n;
}
static void wrslots (TR *R, int pc, int *lo, int *hi) {
  if (R->wr == NULL) wrslots_(R, pc, lo, hi);
  else { *lo = R->wr[pc][0]; *hi = R->wr[pc][1]; }
}

#define CST(R,pc)	(R->cst[pc] != JIT_ST_NONE ? R->cst[pc] : PI(R, pc)->st)
/* a C function of floats and nothing else, which gives a float */
typedef void (*FltFn) (void);  /* (of one or two arguments) */
static lua_Number fatan (lua_Number x) { return l_mathop(atan2)(x, 1); }
static lua_Number fpow (lua_Number x, lua_Number y) {
  return luai_numpow(NULL, x, y);
}
#define FN(f)	((FltFn)(f))  /* (doubles: no 'l_mathop', a cast on Windows) */

/* the library functions with code in regions: library, name, least and largest
   number of arguments, type of the result (0: of an argument, or see 'specval');
   from MO_EXP on, what computes it */
static const struct { char lib; const char *name; int lo, hi, ty; FltFn f; }
builtins[NBUILTIN] = {
  {0, NULL, 0, 0, 0, NULL},
  {'m', "floor", 1, 1, TY_INT, NULL}, {'m', "ceil", 1, 1, TY_INT, NULL},
  {'m', "sqrt", 1, 1, TY_FLT, NULL}, {'m', "abs", 1, 1, 0, NULL},
  {'m', "min", 2, 6, 0, NULL}, {'m', "max", 2, 6, 0, NULL},
  {'b', "assert", 1, 255, 0, NULL}, {'s', "byte", 2, 2, TY_INT, NULL},
  {'s', "sub", 2, 3, TY_ANY, NULL},
  {'b', "setmetatable", 2, 2, 0, NULL}, {'b', "type", 1, 1, TY_ANY, NULL},
  {'m', "type", 1, 1, TY_ANY, NULL},
  /* (not fmod: stock has GCC's inline code, which gives other NaNs than libm's) */
  {'m', "exp", 1, 1, TY_FLT, FN(exp)},
  {'m', "log", 1, 1, TY_FLT, FN(log)}, {'m', "sin", 1, 1, TY_FLT, FN(sin)},
  {'m', "cos", 1, 1, TY_FLT, FN(cos)}, {'m', "tan", 1, 1, TY_FLT, FN(tan)},
  {'m', "asin", 1, 1, TY_FLT, FN(asin)}, {'m', "acos", 1, 1, TY_FLT, FN(acos)},
  {'m', "atan", 1, 1, TY_FLT, FN(fatan)}, {'m', "atan", 2, 2, TY_FLT, FN(atan2)},
  {'m', "deg", 1, 1, TY_FLT, NULL}, {'m', "rad", 1, 1, TY_FLT, NULL}  /* products */
};

static const TValue *specdef (TR *R, int pc, int depth, int *ty);
static VObj *vguess (TR *R, const TValue *v);
static int vfield (const VObj *o, const TString *k, lua_Integer i);
static int builtin (TR *R, int pc, int depth);

/* the instruction that calls the '__index' or '__newindex' function 'c', and
   the slot of the object there */
#define ISMM(c)	((c)->mm && (c)->at == (c)->callpc)  /* (not by its tail call) */
#define MMCALL(R,c)	((R)->code[(c)->callpc])
/* arguments that the CALL at 'pc' gives the inlined 'c'; it gets nil for others */
#define NARGS(R,c)	((c)->mm && (c)->at == (c)->callpc ? 255 : \
			 GETARG_B((R)->code[(c)->at]) - 1)
/* the slot for the '__call' function that the CALL at 'pc' finds */
#define CMSLOT(R,pc)	(GETARG_A((R)->code[pc]) + GETARG_B((R)->code[pc]) + 1)
#define ISMMSET(i)	(GET_OPCODE(i) == OP_SETFIELD || GET_OPCODE(i) == OP_SETTABLE)
#define ISCMP(i)	(GET_OPCODE(i) >= OP_EQ && GET_OPCODE(i) <= OP_LE)
#define ISITER(i)	(GET_OPCODE(i) == OP_TFORCALL)  /* (an iterator's: 'mm' too) */
/* an operator: with one operand; its operands' slots (of a CONCAT: of two values) */
#define ISUN(i)	(GET_OPCODE(i) == OP_UNM || GET_OPCODE(i) == OP_LEN)
#define OPER1(i)	(ISCMP(i) || GET_OPCODE(i) == OP_CONCAT ? GETARG_A(i) : GETARG_B(i))
#define OPER2(i)	(GET_OPCODE(i) == OP_CONCAT ? GETARG_A(i) + 1 : \
			 ISCMP(i) || ISUN(i) ? GETARG_B(i) : GETARG_C(i))
/* does it look for a key? */
#define ISINDEX(i)	(GET_OPCODE(i) == OP_SELF || GET_OPCODE(i) == OP_GETFIELD || \
			 GET_OPCODE(i) == OP_GETTABLE || ISMMSET(i))
#define MMOBJ(i)	(ISMMSET(i) ? GETARG_A(i) : GETARG_B(i))
#define MMKEY(i)	(ISMMSET(i) ? GETARG_B(i) : GETARG_C(i))
/* is the key in a slot? */
#define MMREGK(i)	(GET_OPCODE(i) == OP_GETTABLE || GET_OPCODE(i) == OP_SETTABLE)

/* the return of an inlined function ('retto'): a MOVE of B to A and the C - 1
   values after them, and nil for the others that are wanted ('n' in all); a
   LOADNIL of all of them; or a JMP */
#define ISBOOL(op)	((op) >= OP_LOADFALSE && (op) <= OP_LOADTRUE)
static int wanted (TR *R, int pc) {
  Ctx *c = CT(R, pc);
  if (ISITER(MMCALL(R, c))) return GETARG_C(MMCALL(R, c));
  return c->mm ? !ISMMSET(MMCALL(R, c)) : GETARG_C(MMCALL(R, c)) - 1;
}

/* one more function for the call that 'trycall' is at */
static void addfn (TR *R, Proto *p, LClosure *cl, int here) {
  int k;
  if (R->nfn > MAXFNS) return;
  for (k = 0; k < R->nfn; k++)
    if (R->fn[k].p == p) {
      if (R->fn[k].cl == NULL) R->fn[k].here = here;
      return;
    }
  if (k < MAXFNS) { R->fn[k].p = p; R->fn[k].cl = cl; R->fn[k].here = here; }
  R->nfn = k + 1;  /* (more than MAXFNS: too many) */
}

/* those that failed guards of the CALL or SELF at 'pc' saw */
static void seenfns (TR *R, int pc) {
  const TRFb *b;
  for (b = R->v->fb; b < R->v->fb + R->v->nfb; b++)
    if (b->ty == FB_FN && b->p == CT(R, pc)->p && b->pc == pc - CT(R, pc)->start)
      addfn(R, (Proto *)(uintptr_t)b->key, NULL, b->here);
}

/* the first key or value that 'next' finds in table 't', or NULL */
static const TValue *firstof (const TValue *t, int key, TRSpec *buf) {
  Table *h;
  unsigned i;
  buf->mixed = NULL;
  if (t == NULL || !ttistable(t)) return NULL;
  h = hvalue(t);
  for (i = 0; i < h->asize && tagisempty(*getArrTag(h, i)); ) i++;
  if (i < h->asize) {
    if (key) { setivalue(&buf->v, i + 1); }
    else farr2val(h, i, *getArrTag(h, i), &buf->v);
    return &buf->v;
  }
  for (i = 0; i < sizenode(h); i++) {
    const Node *n = gnode(h, i);
    if (isempty(gval(n))) continue;
    if (!key) return gval(n);
    buf->v.value_ = keyval(n); settt_(&buf->v, keytt(n));
    return &buf->v;
  }
  return NULL;
}

static const TValue *specval (TR *R, int pc, int s, int depth, int *ty);
/* the same for result 'k' (from 0) of the inlined function 'x' */
static const TValue *specret (TR *R, int x, int k, int depth, int *ty) {
  int ret = R->ctx[x].ret;
  return (ret < 0 || GET_OPCODE(R->code[ret]) != OP_MOVE ||
          k >= GETARG_C(R->code[ret])) ? NULL :
         specval(R, ret, GETARG_B(R->code[ret]) + k, depth, ty);
}

/* the value slot 's' probably has when 'pc' runs, or NULL ('*ty': its
   type when only that is known) */
static const TValue *specval (TR *R, int pc, int s, int depth, int *ty) {
  int q, lo, hi, first = R->ctxof[pc] ? CT(R, pc)->start : R->h;
  const TRFb *f = findopnd(R, pc, s);
  *ty = TY_UNK;
  if (depth > 6) return NULL;
  if (f != NULL && f->slot >= 1 << 10) { *ty = f->ty; return NULL; }
  for (q = pc - 1; q >= first; q--) {
    OpCode op = GET_OPCODE(R->code[q]);
    if (s == GETARG_A(R->code[q]) - 1 && R->inl[q] && R->ctx[R->inl[q]].pcall &&
        !R->cold[q]) { *ty = TY_ANY; return NULL; }  /* ('true') */
    if (s < GETARG_A(R->code[q]) && op != OP_TFORPREP && op != OP_VARARG &&
        op != OP_VARARGPREP) continue;  /* (what the others write is from A on) */
    wrslots(R, q, &lo, &hi);
    if ((s < lo || s >= hi) && op != OP_TFORPREP) continue;
    if (R->ctxof[q] != R->ctxof[pc] || R->cold[q] || R->retto[q] >= 0) continue;
    if (op == OP_TFORPREP && (lo = tgt(R, q, JIT_HOLE_TARGET), R->ipair[lo])) {
      hi = GETARG_A(R->code[q]) + 3;  /* the variables of a loop over 'ipairs' */
      if (R->ipair[lo] == 2 && (s == hi || s == hi + 1))
        return firstof(specval(R, q, hi - 2, depth + 1, ty), s == hi,
                       &R->specbuf[depth]);
      if (s == hi) { *ty = TY_INT; return NULL; }
      if (s == hi - 2) continue;  /* (as 'ipairs' gave it) */
      if (s == hi + 1) { q = lo; op = OP_TFORCALL; }
    }
    else if (op == OP_TFORPREP && R->inl[lo] &&
             (hi = s - GETARG_A(R->code[lo]) - 3) >= 0 &&
             hi < GETARG_C(R->code[lo])) { q = lo; op = OP_TFORCALL; }
    wrslots(R, q, &lo, &hi);
    if (s >= lo && s < hi) {
      const TValue *v;
      if (ISVARG(R, q))
        return s - lo >= hasvargs(R, q) ? NULL :
               specval(R, q, vargs(R, q, &lo, &hi) + s - lo, depth, ty);
      if (op == OP_FORPREP) {  /* the loop's type: that of its start */
        v = specval(R, q, GETARG_A(R->code[q]), depth + 1, ty);
        if (*ty == TY_UNK) *ty = tagtype(v);
        if (*ty == TY_UNK) *ty = TY_INT;
        return NULL;
      }
      if (op == OP_SELF && s == GETARG_A(R->code[q]) + 1)
        return specval(R, q, GETARG_B(R->code[q]), depth + 1, ty);
      if (findfb(R, q, s, 0) != NULL) {  /* seen: of several, it may be a table */
        int seen = findfb(R, q, s, 0)->ty;
        v = (seen == TY_ANY) ? specdef(R, q, depth + 1, ty) : NULL;
        *ty = seen;
        return (v != NULL && ttistable(v) && vguess(R, v) == NULL) ? v : NULL;
      }
      if (op == OP_CALL) {  /* of what a builtin gives */
        int m = builtin(R, q, depth + 1), a = GETARG_A(R->code[q]) + 1;
        if (m == MO_ASSERT) return specval(R, q, s + 1, depth + 1, ty);
        if ((*ty = builtins[m].ty) != TY_UNK) return NULL;
        if (m == MO_SETMT) {
          const TValue *mt = specval(R, q, a + 1, depth + 1, ty);
          VObj *o;
          v = specval(R, q, a, depth, ty);
          if ((o = vguess(R, v)) != NULL)
            o->t.metatable = (mt && ttistable(mt)) ? hvalue(mt) : NULL;
          return v;
        }
        if ((CST(R, q) == JIT_ST_CALL__isel || CST(R, q) == JIT_ST_CALL__isel0) &&
            GETARG_B(R->code[q]) > 1) {  /* 'select': of the one it gives */
          int n = GETARG_B(R->code[q]) - 2, k = q - 1;
          Instruction i;
          while (k > CT(R, q)->start && GETARG_A(R->code[k]) != a) k--;
          i = R->code[k];
          if (GET_OPCODE(i) == OP_LOADK) { *ty = TY_INT; return NULL; }
          k = (GET_OPCODE(i) == OP_LOADI) ? GETARG_sBx(i) : 1;
          if (k < 0) k += n + 1;
          return (k < 1 || k > n) ? NULL : specval(R, q, a + k, depth + 1, ty);
        }
        if (m != MO_NONE) {  /* (as its first operand) */
          int t2, k = GETARG_B(R->code[q]) - 1;
          v = specval(R, q, a, depth + 1, ty);
          if (*ty == TY_UNK) *ty = tagtype(v);
          while ((m == MO_MIN || m == MO_MAX) && --k > 0) {
            v = specval(R, q, a + k, depth + 1, &t2);
            if (t2 == TY_UNK) t2 = tagtype(v);
            if (*ty != TY_UNK && t2 != TY_UNK && t2 != *ty)
              *ty = (t2 == TY_ANY || *ty == TY_ANY) ? TY_ANY : TY_NUM;
          }
          return NULL;
        }
      }
      if (R->inl[q] && s > lo && (op == OP_CALL || op == OP_TFORCALL))
        return specret(R, R->inl[q], s - lo, depth + 1, ty);
      v = specdef(R, q, depth + 1, ty);
      if (findfb(R, q, s, FB_FN) != NULL) {  /* several methods */
        if (v != NULL && ttisLclosure(v)) addfn(R, clLvalue(v)->p, clLvalue(v), 0);
        seenfns(R, q);
        return NULL;
      }
      if (v != NULL || *ty != TY_UNK || op == OP_CLOSURE) return v;
      break;
    }
  }
  if (R->ctxof[pc] > 0) {  /* a parameter: the caller's argument */
    Ctx *c = CT(R, pc);
    if (s < FUN0(c)) return specval(R, c->at, s, depth, ty);
    if (c->cm && s-- == FUN0(c)) return NULL;
    if (s + c->cm >= c->off + c->p->numparams) return NULL;
    if (s + c->cm - c->off >= NARGS(R, c)) return &G(R->L)->nilvalue;
    if (ISMM(c) && ISITER(MMCALL(R, c)))
      s = GETARG_A(MMCALL(R, c)) + (s == c->off ? 1 : 3);
    else if (ISMM(c) && ISINDEX(MMCALL(R, c))) {
      Instruction i = MMCALL(R, c);
      if (s == c->off + 1 && MMREGK(i))
        return specval(R, c->callpc, MMKEY(i), depth + 1, ty);
      if (s != c->off && (s == c->off + 1 || GETARG_k(i)))
        return &KT(R, c->callpc)[s == c->off + 1 ? MMKEY(i) : GETARG_C(i)];
      s = (s == c->off) ? MMOBJ(i) : GETARG_C(i);
    }
    else if (c->at != c->callpc)
      return specval(R, c->at, s - FUN0(c) + GETARG_A(R->code[c->at]),
                     depth + 1, ty);
    else if (c->mm) {  /* an operator: its other operand may be a constant */
      Instruction i = MMCALL(R, c), mm = R->code[c->callpc + 1];
      int isk = c->skip && GET_OPCODE(mm) != OP_MMBIN;
      if (isk && (s == c->off) == GETARG_k(mm)) {
        if (GET_OPCODE(mm) == OP_MMBINK) return &KT(R, c->callpc)[GETARG_B(mm)];
        *ty = TY_INT; return NULL;
      }
      s = (isk || s == c->off) ? OPER1(i) : OPER2(i);
    }
    return specval(R, c->callpc, s, depth + 1, ty);
  }
  return frameval(R, s);
}

/* is the TFORCALL at 'pc' of a loop over 'ipairs'?  (And the call before it,
   if it is here, that of 'ipairs' with one argument.)  2: with 'next' */
static int isipairs (TR *R, int pc) {
  int q, a = GETARG_A(R->code[pc]), ty, d;
  const TValue *v;
  if (GETARG_C(R->code[pc]) > 2 || findfb(R, pc, a, FB_RUNS) != NULL) return 0;
  for (q = pc - 1; q > R->h; q--)
    if (GET_OPCODE(R->code[q]) == OP_TFORPREP &&
        tgt(R, q, JIT_HOLE_TARGET) == pc) {
      Instruction i = R->code[--q];
      if (GET_OPCODE(i) != OP_CALL || GETARG_A(i) != a || GETARG_B(i) != 2 ||
          (v = specval(R, q, a, 0, &ty)) == NULL || !ttislcf(v)) return 0;
      ty = (fvalue(v) == luaJ_ipairs) ? 1 :
           2 * (fvalue(v) == luaJ_pairs && R->ctxof[pc] == 0);
      v = (ty == 2) ? specval(R, q, a + 1, 0, &d) : NULL;
      if (v != NULL && ttistable(v) && hvalue(v)->metatable != NULL) return ty;
      if (findfb(R, q, a, FB_RUNS) == NULL) R->ipair[q] = (unsigned char)ty;
      else if (ty == 1) return 0;  /* ('pairs' may just find a metatable) */
      return ty;
    }
  v = frameval(R, a);
  return v == NULL || !ttislcf(v) ? 0 : fvalue(v) == luaJ_ipairsaux ? 1 :
         2 * (fvalue(v) == luaJ_next && R->ctxof[pc] == 0);
}

/* t[k], 'k' a short string, through tables in '__index' */
static const TValue *tabget (TR *R, const TValue *t, const TValue *k) {
  int lvl;
  for (lvl = 0; lvl < 10 && t != NULL && ttistable(t); lvl++) {
    Table *mt = hvalue(t)->metatable;
    const TValue *v = luaH_Hgetshortstr(hvalue(t), tsvalue(k));
    if (!isempty(v)) return v;
    t = mt ? luaH_Hgetshortstr(mt, G(R->L)->tmname[TM_INDEX]) : NULL;
  }
  return NULL;
}

/* t[k], or the first value of the array */
static const TValue *arrval (const TValue *t, lua_Integer k, TRSpec *buf) {
  Table *h;
  unsigned i;
  if (t == NULL || !ttistable(t)) return NULL;
  h = hvalue(t);
  if (l_castS2U(k) - 1u >= h->asize) k = 1;
  if (h->asize == 0 || tagisempty(*getArrTag(h, k - 1))) return NULL;
  farr2val(h, k - 1, *getArrTag(h, k - 1), &buf->v);
  buf->mixed = NULL;
  for (i = 0; ttistable(&buf->v) && i < 4 && i < h->asize; i++)
    if (*getArrTag(h, i) == ctb(LUA_VTABLE) &&
        gco2t(getArrVal(h, i)->gc)->metatable != hvalue(&buf->v)->metatable)
      buf->mixed = h;
  if (ttisLclosure(&buf->v) && h->asize > 1 &&
      *getArrTag(h, k == 1) == ctb(LUA_VLCL)) buf->mixed = h;
  return &buf->v;
}

/* the value of field 'j' of a table that is not created */
static const TValue *vfieldval (TR *R, const VObj *o, int j, int depth, int *ty) {
  if (j < 0) return NULL;
  return o->from[j] < 0 ? &KT(R, o->at[j])[-1 - o->from[j]]
                        : specval(R, o->at[j], o->from[j], depth, ty);
}

/* the upvalue B, or what it may be: of an inlined function only the Proto may
   be known, and of its upvalues that most are the table of globals */
static const TValue *upval (TR *R, int pc) {
  const LClosure *cl = CT(R, pc)->cl;
  if (cl != NULL) return cl->upvals[GETARG_B(R->code[pc])]->v.p;
  return GET_OPCODE(R->code[pc]) == OP_GETUPVAL ? NULL :
         &R->globals;
}

/* the methods 'k' that the first objects in the array of 'h' have ('trycall');
   without 'k': the functions there */
static void methods (TR *R, Table *h, const TValue *k) {
  unsigned i;
  for (i = 0; i < 2 * MAXFNS && i < h->asize; i++) {
    const TValue *v;
    TValue t;
    if (*getArrTag(h, i) != ctb(k ? LUA_VTABLE : LUA_VLCL)) continue;
    farr2val(h, i, *getArrTag(h, i), &t);
    if ((v = k ? tabget(R, &t, k) : &t) != NULL && ttisLclosure(v))
      addfn(R, clLvalue(v)->p, clLvalue(v), 0);
  }
}

/* the value the instruction at 'pc' probably defines (its R[A]) */
static const TValue *specdef (TR *R, int pc, int depth, int *ty) {
  Instruction i = R->code[pc];
  const TValue *t, *k;
  const VObj *o;
  int d;
  *ty = TY_UNK;
  if (depth > 6) return NULL;
  if (R->inl[pc]) {  /* what the function, or the '__index' one, returns */
    d = (GET_OPCODE(i) == OP_SELF || GET_OPCODE(i) == OP_GETFIELD);
    t = specret(R, R->inl[pc], 0, d ? depth + 1 : depth - 1, ty);
    if (!d && *ty == TY_NUM) *ty = TY_UNK;  /* (the slot's last value says more) */
    return t;
  }
  switch (GET_OPCODE(i)) {
    case OP_MOVE: return specval(R, pc, GETARG_B(i), depth, ty);
    case OP_CLOSURE:  /* (made here, for a call: 'upslots') */
      addfn(R, CT(R, pc)->p->p[GETARG_Bx(i)], NULL, R->ctxof[pc] == 0);
      return NULL;
    case OP_GETUPVAL: return upval(R, pc);
    case OP_GETTABUP: return tabget(R, upval(R, pc), &KT(R, pc)[GETARG_C(i)]);
    case OP_SELF: case OP_GETFIELD:
      t = specval(R, pc, GETARG_B(i), depth, &d);
      for (d = 0; d < 8 && GET_OPCODE(i) == OP_SELF; d++)  /* (any method) */
        if (t == &R->specbuf[d].v && R->specbuf[d].mixed != NULL) {
          methods(R, R->specbuf[d].mixed, &KT(R, pc)[GETARG_C(i)]);
          return NULL;
        }
      if ((o = vguess(R, t)) != NULL &&
          (d = vfield(o, tsvalue(&KT(R, pc)[GETARG_C(i)]), 0)) >= 0)
        return vfieldval(R, o, d, depth, ty);
      if (GET_OPCODE(i) == OP_SELF && t != NULL && ttisstring(t) &&
          G(R->L)->mt[LUA_TSTRING] != NULL)
        t = luaH_Hgetshortstr(G(R->L)->mt[LUA_TSTRING], G(R->L)->tmname[TM_INDEX]);
      return tabget(R, t, &KT(R, pc)[GETARG_C(i)]);
    case OP_GETI:
      t = specval(R, pc, GETARG_B(i), depth, &d);
      if ((o = vguess(R, t)) != NULL)
        return vfieldval(R, o, vfield(o, NULL, GETARG_C(i)), depth, ty);
      t = arrval(t, GETARG_C(i), &R->specbuf[depth]);
      if (t != NULL && ttisLclosure(t)) R->specbuf[depth].mixed = NULL;
      return t;
    case OP_NEWTABLE:
      for (d = 0; d < NGUESS(R); d++) if (R->vo[d].pc == pc) return &R->vo[d].tv;
      return NULL;
    case OP_GETTABLE:
      t = specval(R, pc, GETARG_B(i), depth, &d);
      k = specval(R, pc, GETARG_C(i), depth, &d);
      if (k != NULL && ttisshrstring(k)) return tabget(R, t, k);
      return arrval(t, (k != NULL && ttisinteger(k)) ? ivalue(k) : 1,
                    &R->specbuf[depth]);
    case OP_TFORCALL:  /* (of 'ipairs': the second variable) */
      t = R->ipair[pc] == 1 ? specval(R, pc, GETARG_A(i) + 1, depth, &d) : NULL;
      if ((o = vguess(R, t)) != NULL)
        return vfieldval(R, o, vfield(o, NULL, 1), depth, ty);
      return arrval(t, 1, &R->specbuf[depth]);
    case OP_LOADI: case OP_LEN: *ty = TY_INT; return NULL;
    case OP_LOADF: *ty = TY_FLT; return NULL;
    case OP_LOADK: return &KT(R, pc)[GETARG_Bx(i)];
    case OP_DIV: case OP_DIVK: case OP_POW: case OP_POWK:
      *ty = TY_FLT; return NULL;
    case OP_ADDK: case OP_SUBK: case OP_MULK: case OP_ADDI: case OP_MODK:
    case OP_IDIVK: case OP_UNM:
      t = specval(R, pc, GETARG_B(i), depth, &d);
      if (GET_OPCODE(i) != OP_ADDI && GET_OPCODE(i) != OP_UNM && d != TY_ANY &&
          ttisfloat(&KT(R, pc)[GETARG_C(i)])) { *ty = TY_FLT; return NULL; }
      *ty = d ? d : tagtype(t);
      return NULL;
    case OP_ADD: case OP_SUB: case OP_MUL: case OP_MOD: case OP_IDIV: {
      int d2;
      t = specval(R, pc, GETARG_B(i), depth, &d);
      if (d == 0) d = tagtype(t);
      t = specval(R, pc, GETARG_C(i), depth, &d2);
      if (d2 == 0) d2 = tagtype(t);
      *ty = (d == TY_FLT || d2 == TY_FLT) ? TY_FLT
          : (d == TY_ANY || d2 == TY_ANY) ? TY_UNK
          : (d == TY_NUM || d2 == TY_NUM) ? TY_NUM : (d && d2) ? TY_INT : 0;
      return NULL;
    }
    default: return NULL;
  }
}

/* What is guessed of slot 's' at 'pc' is the same as long as the code and the
   frame are: each pass asks again.  The last answer for some hash of the
   question is kept. */
#define MEMO	2048
typedef struct TRMemo { uint32_t key; int v; } TRMemo;
static int memo (TR *R, int (*f) (TR *R, int pc, int s), uint32_t what,
                 int pc, int s) {
  uint32_t k = ((uint32_t)pc << 10 | (uint32_t)s << 2 | what) + 1;
  TRMemo *m;
  if (R->memo == NULL) return f(R, pc, s);
  m = &R->memo[k * 2654435761u >> 21];
  if (m->key != k) { m->v = f(R, pc, s); m->key = k; }
  return m->v;
}

/* the type to expect in slot 's' (in memory) when 'pc' uses it as a
   number: INT or FLT, or ANY when it is no number or has several types */
static int guessn_ (TR *R, int pc, int s) {
  const TRFb *f = findopnd(R, pc, s);
  Instruction i = R->code[pc];
  const TValue *v;
  int ty;
  if (f != NULL) return f->ty;
  if (GET_OPCODE(i) >= OP_ADD && GET_OPCODE(i) <= OP_DIV &&  /* as the other one */
      (f = findopnd(R, pc, GETARG_B(i) + GETARG_C(i) - s)) != NULL &&
      f->ty == TY_NUM) return TY_NUM;
  v = specval(R, pc, s, 0, &ty);
  if (ty != TY_UNK) return ty;
  ty = tagtype(v);
  if (ty != TY_UNK) return ty;
  if (v != NULL && ttisstring(v)) return TY_ANY;
  switch (GET_OPCODE(R->code[pc])) {  /* no idea ('newver' learns) */
    case OP_DIV: case OP_DIVK: return TY_FLT;
    case OP_EQ: case OP_EQK: case OP_EQI: return TY_ANY;
    case OP_GETTABLE:  /* (a table without an array part has other keys) */
      v = specval(R, pc, GETARG_B(R->code[pc]), 0, &ty);
      return (v != NULL && ttistable(v) && hvalue(v)->asize == 0 &&
              !isdummy(hvalue(v))) ? TY_ANY : TY_INT;
    case OP_ADDK: case OP_SUBK: case OP_MULK:
      if (ttisfloat(&KT(R, pc)[GETARG_C(R->code[pc])])) return TY_FLT;
      /* FALLTHROUGH */
    case OP_ADDI: case OP_ADD: case OP_SUB: case OP_MUL: case OP_UNM:
    case OP_LT: case OP_LE: case OP_LTI: case OP_LEI: case OP_GTI: case OP_GEI:
      return R->v->noidea ? R->v->noidea : TY_INT;
    default: return TY_INT;
  }
}
static int guessn (TR *R, int pc, int s) { return memo(R, guessn_, 0, pc, s); }

static int homefield (TR *R, int s);
static int tohome (TR *R, int a);
/* the type an operand has or would be guessed to have */
static int peekn (TR *R, int pc, int s) {
  int ty = TYPE(R->cur[srcof(R, s)]);
  return ty ? ty : guessn(R, pc, s);
}
static int peek (TR *R, int s) {
  int ty = peekn(R, R->pc, s);
  return ty == TY_NUM ? TY_ANY : ty;
}

/* does what 'pc' computes go to slot 's', maybe with others ('x, y = x + a, y + b')? */
static int issum (TR *R, int pc, int s) {
  int q, a = GETARG_A(R->code[pc]);
  if (a == s) return 1;
  for (q = pc + 1; q < pc + 16 && q < R->vn; q++) {
    Instruction i = R->code[q];
    if (GET_OPCODE(i) == OP_MOVE && GETARG_B(i) == a) return GETARG_A(i) == s;
  }
  return 0;
}

/* does operand 'o' have an integer or a float, and 'x' a float?  A field of a
   variable's virtual table ('newhome') often starts as 0 */
static int isnum (TR *R, int pc, const Opnd *o, const Opnd *x) {
  int s = o->isk ? 0 : srcof(R, o->slot), ty = o->isk ? 0 : peekn(R, pc, o->slot);
  if ((ty != TY_FLT && ty != TY_INT) || TYPE(R->cur[s]) != TY_UNK ||
      !(homefield(R, s) || (ty == TY_INT && issum(R, pc, o->slot))) ||
      !ISADDMUL(GET_OPCODE(R->code[pc])))
    return ty == TY_NUM;
  return x->isk ? x->ty == TY_FLT : TYPE(R->cur[srcof(R, x->slot)]) == TY_FLT;
}

/* expected type of the value the instruction at 'pc' puts in slot 'a'. */
static int guessdef_ (TR *R, int pc, int a) {
  const TRFb *f = findfb(R, pc, a, 0);
  const TValue *v;
  int ty;
  if (f != NULL) ty = f->ty;
  else {
    v = specdef(R, pc, 0, &ty);
    if (ty == TY_UNK) ty = tagtype(v);
  }
  return ty == TY_UNK ? TY_ANY : ty;
}
static int guessdef (TR *R, int pc, int a) { return memo(R, guessdef_, 1, pc, a); }

static int guesstab_ (TR *R, int pc, int s) {
  const TValue *v;
  int ty;
  if (findopnd(R, pc, s)) return 0;
  v = specval(R, pc, s, 0, &ty);
  return v != NULL && ttistable(v);
}
static int guesstab (TR *R, int pc, int s) { return memo(R, guesstab_, 2, pc, s); }

/* the typed result to compute for the load at 'pc' into slot 'a': INT,
   FLT, TAB, or 0 for any value into the slot */
static int desttype (TR *R, int pc, int a) {
  int w = AOUT(R, pc)[a], ty = TY_ANY;
  if (w & W_NUM) ty = guessdef(R, pc, a);
  if (ty == TY_NUM) return 0;
  if (ty != TY_ANY) return ty;
  if ((w & W_TAB) && findfb(R, pc, a, 0) == NULL) {
    const TValue *v = specdef(R, pc, 0, &ty);
    if (v != NULL && ttistable(v)) return TY_TAB;
  }
  return 0;
}

/* }====================================================== */


/*
** {======================================================
** Plans: which kind of code an instruction gets (types permitting)
** =======================================================
*/

enum { P_BRIDGE, P_TM, P_ARITH, P_UNM, P_CMP, P_MOVE, P_LOADN, P_GET, P_SET,
       P_GETFIELD, P_SETFIELD, P_GETUPV, P_SETUPV, P_FORLOOP, P_MATH,
       P_JMP, P_INLINE, P_RET, P_COLD, P_ASSERT, P_GETGLOB,
       P_MIXMM, P_TFORLOOP, P_IPAIRS, P_IPCALL, P_CLOSE, P_NEWT, P_FORPREP, P_PAIRS,
       P_NEW, P_SETMT, P_TYPE, P_VARG, P_GETKEY };

/* the stencil of a name, by a format with %c, %s and %d (of -9 to 99) only:
   'vsnprintf' took a tenth of the time to compile a region */
static int stidx (const char *fmt, ...) __attribute__((format(printf, 1, 2)));
static int stidx (const char *fmt, ...) {
  char buf[64], *b = buf;
  uint32_t h = 0;  /* (its hash) */
  va_list ap;
#define ADDC(c)	(*b = (char)(c), h = h * 31 + (unsigned char)*b, b++)
  va_start(ap, fmt);
  for (; *fmt; fmt++) {
    lua_assert(b < buf + sizeof(buf) - 32);
    if (*fmt != '%') ADDC(*fmt);
    else if (*++fmt == 'c') ADDC(va_arg(ap, int));
    else if (*fmt == 's') {
      const char *t = va_arg(ap, const char *);
      while (*t) { ADDC(*t); t++; }
    }
    else {
      int d = va_arg(ap, int);
      lua_assert(*fmt == 'd' && -10 < d && d < 100);
      if (d < 0) { ADDC('-'); d = -d; }
      if (d > 9) { ADDC('0' + d / 10); d %= 10; }
      ADDC('0' + d);
    }
  }
  va_end(ap);
  *b = '\0';
#if defined(VDUMP)
  if (luaJ_findstencil(buf, h) < 0) fprintf(stderr, "no stencil %s\n", buf);
#endif
#undef ADDC
  return luaJ_findstencil(buf, h);
}

/* did 'upslots' make the access to an upvalue at 'pc' one to a slot? */
static int wasupv (TR *R, int pc) {
  Ctx *c = CT(R, pc);
  OpCode op = GET_OPCODE(R->code[pc]);
  return c->nups != 0 && (op == OP_GETFIELD || op == OP_SETFIELD) &&
         op != GET_OPCODE(c->p->code[pc - c->start]);
}

/* does the stencil of the call at 'pc' take only some values (MATH_ENDX)? */
static int tmsome (TR *R, int pc) {
  return CST(R, pc) == JIT_ST_CALL__tostr || CST(R, pc) == JIT_ST_CALL__char;
}

/* the register-preserving copy of the tier-1 stencil of 'pc', or -1 */
static int tmst (TR *R, int pc) {
  OpCode op = GET_OPCODE(R->code[pc]);
  if (wasupv(R, pc))
    return stidx(op == OP_GETFIELD ? "tm_GETFIELD" : GETARG_k(R->code[pc]) ?
                 "tm_SETFIELD__k" : "tm_SETFIELD");
  if (R->ctxof[pc] > 0 && (op == OP_GETUPVAL || op == OP_SETUPVAL ||
                           op == OP_GETTABUP || op == OP_SETTABUP))
    return -1;  /* (they use the running closure) */
  if (op == OP_CALL && (GETARG_B(R->code[pc]) == 0 ||
      (GETARG_C(R->code[pc]) == 0 && luaJ_intr_many(CST(R, pc))))) return -1;
  if (op == OP_GETTABLE && R->open[pc]) return JIT_ST_tm_GETTABLE__chain;
  if (op == OP_SETLIST && GETARG_vB(R->code[pc]) == 0) return -1;
  if (R->cst[pc] == JIT_ST_tm_CALL__lib) return R->cst[pc];
  if (tmsome(R, pc) && findfb(R, pc, GETARG_A(R->code[pc]), FB_RUNS) != NULL) return -1;
  if (CST(R, pc) == JIT_ST_CALL__isel0) return JIT_ST_tm_CALL__isel;  /* ('...'
                                          inlined: so many arguments) */
  return stidx("tm_%s", luaJ_stencilname(CST(R, pc)));
}
/* does it have one for the library function called at 'pc'? */
static int tmintr (TR *R, int pc) {
  return R->open[pc] >= 2 || R->cst[pc] == JIT_ST_tm_CALL__lib ||
         (luaJ_intr_cfn(CST(R, pc)) != NULL && tmst(R, pc) >= 0);
}
/* the function that its stencil 'st' takes for granted, or NULL */
static lua_CFunction tmcfn (TR *R, int pc, int st) {
  return st == JIT_ST_tm_CALL__itype || st == JIT_ST_tm_CALL__random0 ||
         st == JIT_ST_tm_CALL__random1 || st == JIT_ST_tm_CALL__random2 ||
         st == JIT_ST_tm_CALL__lib ? NULL : luaJ_intr_cfn(CST(R, pc));
}
/* the type of what tier 1's stencil 'st' gives at 'pc', or 0 */
static int tmtype (const TR *R, int pc, int st) {
  Instruction i = R->code[pc];
  switch (GET_OPCODE(i)) {
    case OP_LEN: case OP_LOADI: return TY_INT;
    case OP_LOADF: return TY_FLT;
    case OP_LOADK: return tagtype(&KT(R, pc)[GETARG_Bx(i)]);
    default:
      return st == JIT_ST_tm_CALL__len || st == JIT_ST_tm_CALL__random1 ||
             st == JIT_ST_tm_CALL__random2 ? TY_INT :
             st == JIT_ST_tm_CALL__random0 ? TY_FLT : 0;
  }
}
/* the C function that the call at 'pc' is expected to have */
static lua_CFunction calledc (TR *R, int pc) {
  int ty;
  const TValue *v = specval(R, pc, GETARG_A(R->code[pc]), 0, &ty);
  return v == NULL ? NULL : ttislcf(v) ? fvalue(v) :
         ttisCclosure(v) ? clCvalue(v)->f : NULL;
}

/* does the 'string.find' at 'pc' look for a text, not for a pattern? */
static int findstext (TR *R, int pc) {
  Instruction i = R->code[pc];
  int ty;
  const TValue *v = GETARG_B(i) < 3 ? NULL : specval(R, pc, GETARG_A(i) + 2, 0, &ty);
  return (GETARG_B(i) == 5 && GET_OPCODE(R->code[pc - 1]) == OP_LOADTRUE) ||
         (v != NULL && ttisstring(v) && luaJ_istext(tsvalue(v)));
}
/* does the call at 'pc' change items, with its copy? */
static int setsitem (TR *R, int pc) {
  int st = tmst(R, pc), kind;
  return st == JIT_ST_tm_CALL__tinsert || st == JIT_ST_tm_CALL__tremove ||
         st == JIT_ST_tm_CALL__tremove0 || (st == JIT_ST_tm_CALL__lib &&
         luaJ_libkeep(R->cfn[pc], &kind) != NULL && (kind & 2));
}

/* 'm' is a product with this */
#define FACTOR(m)	((m) == MO_DEG ? 180.0 / MATH_PI : MATH_PI / 180.0)

/* does the call at 'pc' of string.sub end in 'i, i'?  (Another value for the
   first could only come over a jump) */
static int ischar (TR *R, int pc) {
  const Instruction *i = &R->code[pc];
  int a = GETARG_A(*i);
  return pc - CT(R, pc)->start >= 3 && GET_OPCODE(i[-1]) == OP_MOVE &&
         GET_OPCODE(i[-2]) == OP_MOVE && GET_OPCODE(i[-3]) != OP_JMP &&
         GETARG_A(i[-1]) == a + 3 && GETARG_A(i[-2]) == a + 2 &&
         GETARG_B(i[-1]) == GETARG_B(i[-2]);
}

/* the one that 'pc' calls, or MO_NONE */
static int builtin_ (TR *R, int pc, int depth) {
  Instruction i = R->code[pc];
  int st = PI(R, pc)->st, n = GETARG_B(i) - 1, ty, m;
  const TValue *v = NULL;
  lua_CFunction fn;
  if (st == JIT_ST_CALL__ibyte || st == JIT_ST_CALL__sub)
    /* (many things have a method 'byte') */
    return (findfb(R, pc, GETARG_A(i) + 1, FB_NODE) == NULL && GETARG_C(i) == 2 &&
            (v = specval(R, pc, GETARG_A(i) + 1, depth, &ty)) != NULL &&
            ttisstring(v)) ? (st == JIT_ST_CALL__sub ? MO_SUB : MO_BYTE) : MO_NONE;
  fn = (st == JIT_ST_CALL__itype) ? NULL  /* (of any function named 'type') */
                                  : luaJ_intr_cfn(st);
  if (fn == NULL && (v = specval(R, pc, GETARG_A(i), depth, &ty)) != NULL &&
      ttislcf(v)) fn = fvalue(v);
  for (m = NBUILTIN - 1; m > MO_NONE; m--)
    if (fn == R->fns[m] && n >= builtins[m].lo && n <= builtins[m].hi &&
        (m == MO_ASSERT ? GETARG_C(i) != 0 : GETARG_C(i) == 2 ||
         (m == MO_SETMT && GETARG_C(i) == 1)))
      return m;
  return MO_NONE;
}
static int builtin (TR *R, int pc, int depth) {  /* (deeper: may give up) */
  return depth ? builtin_(R, pc, depth) : memo(R, builtin_, 3, pc, 0);
}

/* arithmetic with a float result when one operand is a float */

#define ISMOD(op)	((op) == OP_MOD || (op) == OP_MODK)
#if defined(__FP_FAST_FMA)  /* '//' of floats has stencils */
#define ISFLOORF(op)	((op) == OP_IDIV || (op) == OP_IDIVK)
#else
#define ISFLOORF(op)	0
#endif

/* bitwise operations: a float operand is converted to an integer */
#define ISBITOP(op)  (((op) >= OP_BANDK && (op) <= OP_SHRI) ||  \
	((op) >= OP_BAND && (op) <= OP_SHR))

#define ISCOMM(op)  ((op) == OP_ADD || (op) == OP_MUL ||  \
	((op) >= OP_BAND && (op) <= OP_BXOR))

static void opk (Opnd *o, const TValue *k) {
  o->isk = 1; o->slot = -1; o->mem = 0; o->reg = 0;
  o->ty = ttisnumber(k) ? tagtype(k) : TY_ANY; o->i = 0; o->n = 0;
  if (ttisinteger(k)) { o->i = ivalue(k); o->n = cast_num(o->i); }
  else if (ttisfloat(k)) o->n = fltvalue(k);
}

static void opimm (Opnd *o, lua_Integer v) {
  o->isk = 1; o->slot = -1; o->mem = 0; o->reg = 0;
  o->ty = TY_INT; o->i = v; o->n = cast_num(v); o->off = 127;
}

/* a parameter that the inlined function never sets, given a number as in
   'clamp(x, 0, 10)', is that constant there: the pc that loads it, or -1.  (Not
   behind a jump, as in 'c and 1 or 2') */
static int argk (TR *R, int pc, Opnd *o) {
  const Ctx *c = CT(R, pc);
  int s = o->slot, load = c->at, q, lo, hi;
  Instruction i;
  if (R->ctxof[pc] == 0 || c->dup || s < c->off || s >= c->off + c->p->numparams ||
      /* (these do not have the arguments of the CALL where it puts them) */
      ((GET_OPCODE(R->code[c->at]) != OP_CALL || c->va || c->cm || c->pcall) &&
       !luaJ_mutated("t2.arg.moved")) ||
      (s - c->off >= NARGS(R, c) && !luaJ_mutated("t2.arg.none"))) return -1;
  do {
    i = R->code[--load];
    if (load <= CT(R, c->at)->start ||
        (GET_OPCODE(i) == OP_CALL && !R->inl[load] &&  /* (debug.setlocal) */
         builtin(R, load, 0) == MO_NONE && !luaJ_mutated("t2.arg.call")) ||
        ((GET_OPCODE(i) == OP_CONCAT || GET_OPCODE(i) == OP_BNOT) &&  /* (in a */
         !luaJ_mutated("t2.arg.mm")))  /* metamethod, and the region goes on) */
      return -1;
    wrslots(R, load, &lo, &hi);
  } while (s < lo || s >= hi);
  if (GET_OPCODE(R->code[load - 1]) == OP_JMP && !luaJ_mutated("t2.arg.else"))
    return -1;
  for (q = c->start; q < c->start + c->n; q++) {
    wrslots(R, q, &lo, &hi);
    if (s >= lo && s < hi && R->retto[q] < 0 && !luaJ_mutated("t2.arg.set"))
      return -1;
  }
  if (GET_OPCODE(i) == OP_MOVE) {  /* its own parameter? */
    Opnd z; z.slot = GETARG_B(i);
    if (argk(R, load, &z) < 0) return -1;
    *o = z;
  }
  else if (GET_OPCODE(i) == OP_LOADK && ttisnumber(&KT(R, load)[GETARG_Bx(i)]))
    opk(o, &KT(R, load)[GETARG_Bx(i)]);
  else if (GET_OPCODE(i) == OP_LOADI || GET_OPCODE(i) == OP_LOADF) {
    opimm(o, GETARG_sBx(i));
    if (GET_OPCODE(i) == OP_LOADF) o->ty = TY_FLT;
  }
  else return -1;
  return load;
}

/* the operands of an arithmetic operation or a comparison: constants, or
   slots */
static void operands (TR *R, int pc, Opnd *x, Opnd *y) {
  Instruction i = R->code[pc];
  OpCode op = GET_OPCODE(i);
  int b = getarg(i, POS_B, SIZE_B), c = getarg(i, POS_C, SIZE_C);
  x->isk = y->isk = 0; x->slot = b; y->slot = c;
  if (op >= OP_EQ) { x->slot = GETARG_A(i); y->slot = b; }
  if (op >= OP_ADDK && op <= OP_BXORK) opk(y, &KT(R, pc)[c]);
  else if (op == OP_EQK) opk(y, &KT(R, pc)[b]);
  else if (op == OP_ADDI || op == OP_SHRI) opimm(y, GETARG_sC(i));
  else if (op == OP_SHLI) { opimm(x, GETARG_sC(i)); y->slot = b; }
  else if (op > OP_EQK) opimm(y, GETARG_sB(i));
  if (!x->isk && !y->isk && (op < OP_SHL || op > OP_SHR)) {
    argk(R, pc, y);
    if (!y->isk && (op >= OP_EQ || ISCOMM(op))) argk(R, pc, x);
    if (x->isk && op != OP_LT && op != OP_LE) { const Opnd z = *x; *x = *y; *y = z; }
  }
}

/* is the integer 'i' exact as a float, as all others up to it?  (tested when
   the code runs unless it is a constant: t2_fcvtx, t2_fcmpi) */
static int fitsf (lua_Integer i) {
  const lua_Unsigned m = (lua_Unsigned)1 << 53;
  return m + l_castS2U(i) <= 2 * m || luaJ_mutated("t2.cmp.fitk");
}

/* the slot 'way' of an inline cache, or 0: nothing seen.  0 there is node 0 of a
   table with one node; that is ONENODE here, a bit that no node has, which
   'bakenode' takes off for the code */
#define ONENODE	(1u << 8)
#define BARE(nc)	((nc) & ~(7u << 8))
#define NCAT(nc)	BARE(nc) >> 8, (nc) & 0xff  /* offset, size: two arguments */
static uint32_t sitecache (lua_State *L, const Proto *p, int pc, int way) {
  uint32_t nc = ((const uint32_t *)(uintptr_t)
                 luaJ_t1hole(L, p, pc, JIT_HOLE_NCACHE))[way];
  return nc == JIT_NONODE ? 0 : nc ? nc : ONENODE;
}

/* is what 'pc' gets called?  (Its arguments, without jumps, are above it) */
static int called (const Proto *p, int pc) {
  int a = GETARG_A(p->code[pc]);
  OpCode op;
  do op = GET_OPCODE(p->code[++pc]);
  while (pc < p->sizecode - 1 &&
         (op == OP_EXTRAARG || (op != OP_JMP && GETARG_A(p->code[pc]) > a)));
  return (op == OP_CALL || op == OP_TAILCALL) && GETARG_A(p->code[pc]) == a;
}

/*
** Code that never ran: the region leaves there instead of having it, so that
** it costs the other paths nothing (a bridge makes them forget what they
** know, and keeps a function from being inlined).  When it does run, again
** and again, the exit makes a version that has it (FB_RUNS).  Seen by a read
** of a global or a module's field: its inline cache is empty, though the
** function has been running (see 'luaJ_t2_ran'), or others of it are not.
** (2: of 'error' to call it, which ends the region anyway: that exit is no
** failure)
** The global must be there: the cache of one that is nil stays empty.
*/
static int never (TR *R, int pc) {
  Ctx *c = CT(R, pc);
  Instruction i = R->code[pc];
  const TValue *t;
  Instruction i0;
  int k;
  if (c->cl != NULL && GET_OPCODE(c->p->code[pc - c->start]) == OP_GETUPVAL) {
    t = c->cl->upvals[GETARG_B(c->p->code[pc - c->start])]->v.p;
    return ttislcf(t) && fvalue(t) == luaJ_error &&  /* 'local error = error' */
           called(c->p, pc - c->start) ? 2 : 0;
  }
  if (GET_OPCODE(i) == OP_GETFIELD && c->cl != NULL && pc > c->start &&
      GET_OPCODE(i0 = c->p->code[pc - c->start - 1]) == OP_GETUPVAL &&
      GETARG_A(i0) == GETARG_B(c->p->code[pc - c->start]))
    t = c->cl->upvals[GETARG_B(i0)]->v.p;  /* (of a module) */
  else if (GET_OPCODE(i) != OP_GETTABUP) return 0;
  else t = upval(R, pc);
  if (!ttistable(t)) return 0;
  t = luaH_Hgetshortstr(hvalue(t), tsvalue(&c->p->k[GETARG_C(i)]));
  if (isempty(t)) return 0;
  if (ttislcf(t) && fvalue(t) == luaJ_error && called(c->p, pc - c->start)) {
    if (c->cl != NULL) return 2;  /* (else it may be a field of another table) */
    c->warm = 1;
  }
  if (sitecache(R->L, c->p, pc - c->start, 0) != 0 ||
      (findfb(R, pc, c->off, FB_RUNS) != NULL && !luaJ_mutated("t2.cold.runs")))
    return 0;
  if (luaJ_threshold(R->L, 0) > 1 &&  /* (else after the first turn or call) */
      (c->start == 0 || luaJ_t2_ran(R->L, c->p))) c->warm = 1;
  for (k = 0; c->warm == 0 && k < c->p->sizecode; k++) {
    OpCode op = GET_OPCODE(c->p->code[k]);
    if ((op == OP_GETTABUP || op == OP_GETFIELD || op == OP_SELF) &&
        sitecache(R->L, c->p, k, 0) != 0) c->warm = 1;
  }
  return c->warm;
}

#define SETSFIELD(i)	(GET_OPCODE(i) == OP_SETFIELD || GET_OPCODE(i) == OP_SETTABUP)
/* the key of a GETTABUP, SELF, GETFIELD, SETTABUP or SETFIELD of 'p' */
static const void *fieldkey (const Proto *p, Instruction i) {
  return gcvalue(&p->k[SETSFIELD(i) ? GETARG_B(i) : GETARG_C(i)]);
}

#define KEYOF(R,pc)	((R)->isk ? (R)->isk : \
			 fieldkey(CT(R,pc)->p, (R)->code[pc]))

/* the node of 't' with the value 'v', as in the inline caches */
static uint32_t nodenc (const Table *t, const TValue *v) {
  uint32_t nc = (uint32_t)((const char *)v - (const char *)t->node) << 8 |
                t->lsizenode;
  return nc ? nc : ONENODE;
}

/* the value of the string 'k' in 't', or NULL; '*nc': its node, as in the
   inline caches */
static const TValue *nodeof (const Table *t, const void *k, uint32_t *nc) {
  const TValue *v = luaH_Hgetshortstr((Table *)t, (TString *)k);
  if (isempty(v)) return NULL;
  *nc = nodenc(t, v);
  return v;
}

/* the node of the short string 'k' in 't' as 'mmnode' in Ctx, or 0; '*v': its
   value.  MM_NODE, another such bit: not that of a field of this name */
#define MM_NODE	(2u << 8)
static uint32_t mmnodeof (const Table *t, const TString *k, const TValue **v) {
  uint32_t nc;
  *v = nodeof(t, k, &nc);
  return (*v != NULL && t->lsizenode < 18) ? nc | MM_NODE : 0;
}

/*
** The node the site's inline cache names, when it has seen one layout only:
** immediates for the b* stencils; or 0: it gets the code of tier 1.  When the
** node in the code failed in an earlier version, either the table has another
** size by now, and the cache its new node (and the old one in its second way);
** or the field is nil at times: then no access to a field of this name has a
** node, else each would cost a version.  (Not so for a field of a global, as in
** 'math.floor': there may be another library by now, and the last one counts)
** MANYNODES: several layouts, none of which failed yet.
*/
#define MANYNODES	(~(uint32_t)0)
static int fieldtab (TR *R, Instruction i);
static uint32_t fieldsite (TR *R, int pc) {
  Ctx *c = CT(R, pc);
  uint32_t nc = sitecache(R->L, c->p, pc - c->start, 0), now = nc;
  uint32_t old = sitecache(R->L, c->p, pc - c->start,
                           SETSFIELD(R->code[pc]) ? 1 : 3);
  int k, live = 0, ok = (old == 0 || old == nc) ||
              (GET_OPCODE(R->code[pc]) == OP_GETFIELD && pc > c->start &&
               GET_OPCODE(R->code[pc - 1]) == OP_GETTABUP &&
               !luaJ_mutated("t2.lib.newer"));
  if (findfb(R, pc, GETARG_A(R->code[pc]), FB_RUNS) != NULL) return 0;
  if (!ok && R->ctxof[pc] && (SETSFIELD(R->code[pc]) ||
                              GET_OPCODE(R->code[pc]) == OP_GETFIELD)) {
    /* an inlined function sees objects of several layouts, but here perhaps
       those of one: that of the object there now */
    const TValue *t = specval(R, pc, fieldtab(R, R->code[pc]), 0, &k);
    if (t != NULL && ttistable(t) &&
        nodeof(hvalue(t), fieldkey(c->p, R->code[pc]), &now) != NULL)
      ok = live = 1;
  }
  for (k = 0; k < R->v->nfb; k++) {
    const TRFb *f = &R->v->fb[k];
    if ((live ? f->nc != 0 && (lu_byte)f->nc == (lu_byte)now :
         f->nc == now && f->key == fieldkey(c->p, R->code[pc])) &&
        (f->ty == TY_ANY || f->ty >= FB_RUNS)) return 0;
    if (f->nc != 0 && (lu_byte)f->nc == (lu_byte)old &&
        (lu_byte)old != (lu_byte)nc && !luaJ_mutated("t2.node.moved")) ok = 1;
  }
  return ok ? now : MANYNODES;
}

static uint32_t bakedsite (TR *R, int pc) {
  uint32_t nc = R->isk ? R->isnc : fieldsite(R, pc);
  return nc == MANYNODES ? 0 : nc;
}

/* the step of the loop that 'pc' prepares, when it is the constant 1 or -1; or 0 */
static int stepone (TR *R, int pc) {
  Ctx *c = CT(R, pc);
  int q = c->start, s;
  if (pc == q || GET_OPCODE(R->code[pc - 1]) != OP_LOADI ||
      GETARG_A(R->code[pc - 1]) != GETARG_A(R->code[pc]) + 2 ||
      ((s = GETARG_sBx(R->code[pc - 1])) != 1 && s != -1)) return 0;
  for (; q < c->start + c->n; q++)  /* and not one of two: 'x or 1' */
    if (GET_OPCODE(R->code[q]) == OP_JMP && !luaJ_mutated("t2.for.step") &&
        tgt(R, q, JIT_HOLE_TARGET) == pc) return 0;
  return s;
}

/* is slot 's', of which no number is expected, a short string at 'pc'? */
static int isshr (TR *R, int pc, int s) {
  int ty;
  const TValue *k = specval(R, pc, s, 0, &ty);
  return (k == NULL || ttisshrstring(k)) &&
         !findfb(R, pc, GETARG_A(R->code[pc]), FB_NOKEY);
}

/* the kind of code for the instruction at 'pc', its operands having the
   types that 'type' tells: 'guessn', or 'peekn' when the state is known.
   P_TM: in the slots ('memop') */
/* (the count of a watched table has to change with it: 'T_OVER') */
#define ISTABLENAME(R,pc)	TABLENAME(G((R)->L), (const TString *)KEYOF(R, pc))
static int vsite (TR *R, int pc);
static int invctor (TR *R, int pc);
static int typesite (TR *R, int pc);
static int kind (TR *R, int pc, int (*type) (TR *R, int pc, int s)) {
  Instruction i = R->code[pc];
  OpCode op = GET_OPCODE(i);
  int xt, yt;
  Opnd x, y;
  if (pc - CT(R, pc)->start >= CT(R, pc)->n) return P_BRIDGE;  /* padding */
  if (R->retto[pc] >= 0) return P_RET;
  if (CT(R, pc)->dup) return P_BRIDGE;
  if (R->inl[pc]) return P_INLINE;
  if (R->cold[pc]) return P_COLD;
  if (op == OP_TFORLOOP && pc > R->h && R->inl[pc - 1]) return P_TFORLOOP;
  if (R->ipair[pc])
    return op == OP_CALL ? P_IPCALL : R->ipair[pc] == 2 ? P_PAIRS : P_IPAIRS;
  switch (op) {
    case OP_UNM:
      xt = type(R, pc, GETARG_B(i));
      return (xt == TY_INT || xt == TY_FLT) ? P_UNM : P_TM;
    case OP_MOVE: return P_MOVE;
    case OP_VARARG: case OP_VARARGPREP: return ISVARG(R, pc) ? P_VARG : P_BRIDGE;
    case OP_LOADI: case OP_LOADF: return P_LOADN;
    case OP_LOADK: return tagtype(&KT(R, pc)[GETARG_Bx(i)]) ? P_LOADN : P_TM;
    case OP_JMP: return P_JMP;
    case OP_CLOSE: return findfb(R, pc, CT(R, pc)->off, FB_RUNS) ? P_BRIDGE : P_CLOSE;
    case OP_GETTABLE: case OP_SETTABLE:
      if (findfb(R, pc, GETARG_A(i), FB_RUNS) != NULL && !luaJ_mutated("t2.key.leave"))
        return P_BRIDGE;
      if (R->open[pc]) return P_TM;  /* (see 'trymm') */
      xt = type(R, pc, op == OP_GETTABLE ? GETARG_C(i) : GETARG_B(i));
      if (xt != TY_INT && xt != TY_FLT)
        return op == OP_GETTABLE && isshr(R, pc, GETARG_C(i)) ? P_GETKEY : P_TM;
      return op == OP_GETTABLE ? P_GET : P_SET;
    case OP_SETLIST:  /* (of a table that is not created: 'lowvirt') */
      return (invctor(R, pc) && findfb(R, pc, GETARG_A(i), FB_RUNS) == NULL) ? P_NEW
                                                                       : P_TM;
    case OP_GETI: return P_GET;
    case OP_SETI: return P_SET;
    case OP_GETFIELD: return P_GETFIELD;
    case OP_NEWTABLE:
      return vsite(R, pc) >= 0 ? P_NEW : tplof(R, pc) != NULL ? P_NEWT : P_BRIDGE;
    case OP_SETTABUP:
    case OP_SETFIELD:
      if (tplof(R, pc) == NULL)
        return ISTABLENAME(R, pc) && !luaJ_mutated("t2.lib.name") ? P_TM :
               !GETARG_k(i) || op == OP_SETFIELD ? P_SETFIELD : P_TM;
      return !findfb(R, pc, GETARG_A(i), FB_RUNS) ? P_SETFIELD :
             invctor(R, pc) ? P_TM : P_BRIDGE;
    case OP_LOADTRUE: return R->open[pc] ? P_ASSERT : P_TM;
    case OP_CONCAT:
      return (findfb(R, pc, GETARG_A(i), FB_RUNS) != NULL &&
              !luaJ_mutated("t2.concat.leave")) ? P_BRIDGE : P_TM;
    case OP_GETUPVAL: return P_GETUPV;
    case OP_SETUPVAL: return P_SETUPV;
    case OP_FORLOOP: return P_FORLOOP;
    case OP_FORPREP:
      return (stepone(R, pc) && type(R, pc, GETARG_A(i)) == TY_INT &&
              type(R, pc, GETARG_A(i) + 1) == TY_INT) ? P_FORPREP : P_TM;
    case OP_GETTABUP:
      return (!R->ctxof[pc] || bakedsite(R, pc)) ? P_GETGLOB : P_TM;
    case OP_CALL: {
      int m = builtin(R, pc, 0), no, k;
      no = (R->open[pc] && !tmintr(R, pc) && !luaJ_mutated("t2.open.cold"))
           ? P_COLD : P_TM;
      if (m == MO_ASSERT && !R->open[pc]) return P_ASSERT;
      if (m == MO_SETMT && findfb(R, pc, GETARG_A(i), FB_RUNS) == NULL &&
          vguess(R, specval(R, pc, GETARG_A(i) + 1, 0, &xt)) != NULL) return P_SETMT;
      if (ISTYPEF(m) && typesite(R, pc)) return P_TYPE;
      if (m == MO_NONE || m == MO_ASSERT || m == MO_SETMT || ISTYPEF(m)) return no;
      if (m == MO_BYTE || m == MO_SUB)
        return type(R, pc, GETARG_A(i) + 2) == TY_INT &&
               (GETARG_B(i) != 4 || type(R, pc, GETARG_A(i) + 3) == TY_INT)
               ? P_MATH : no;
      xt = type(R, pc, GETARG_A(i) + 1);
      for (k = 2; k < GETARG_B(i); k++) {
        if ((yt = type(R, pc, GETARG_A(i) + k)) == TY_ANY) return no;
        if (yt != xt && xt != TY_ANY) xt = TY_NUM;
      }
      return (xt == TY_INT || xt == TY_FLT) ? P_MATH :
             (xt == TY_NUM && (m == MO_MIN || m == MO_MAX)) ? P_MIXMM : no;
    }
    default:
      if ((op < OP_ADDI || op > OP_SHR) && (op < OP_EQ || op > OP_GEI)) return P_TM;
  }
  operands(R, pc, &x, &y);
  xt = x.isk ? x.ty : type(R, pc, x.slot);
  yt = !y.isk ? type(R, pc, y.slot) : op > OP_EQK ? xt : y.ty;
  if (xt == TY_ANY || yt == TY_ANY) return P_TM;
  if (op >= OP_EQ) {
    if (xt == TY_NUM || yt == TY_NUM) return P_TM;
    /* a float with an integer constant: the compiler converts it */
    return ((y.isk && xt == TY_FLT && yt == TY_INT && !fitsf(y.i)) ||
            (x.isk && xt == TY_INT && yt == TY_FLT && !fitsf(x.i))) ? P_TM : P_CMP;
  }
  if (op == OP_POW || op == OP_POWK)
    return (xt == TY_NUM || yt == TY_NUM) ? P_TM : P_ARITH;
  if (xt == TY_NUM || yt == TY_NUM)  /* converted when loaded: see 'lower' */
    return (ISADDMUL(op) && (xt == TY_FLT || yt == TY_FLT)) ? P_ARITH : P_TM;
  if (op == OP_SHRI && (y.i < -63 || y.i > 63) && !luaJ_mutated("t2.shift.range"))
    return P_TM;  /* (see 'shiftk') */
  if (ISBITOP(op))  /* one float at most, and no shift by one: see 'arith' */
    return (yt == TY_FLT && (xt == TY_FLT || op == OP_SHLI || op >= OP_SHL))
           ? P_TM : P_ARITH;
  if (xt == TY_FLT || yt == TY_FLT)
    return (ISADDMUL(op) || op == OP_ADDI || ISMOD(op) || ISFLOORF(op))
           ? P_ARITH : P_TM;
  if (y.isk && (ISMOD(op) || op == OP_IDIVK || op == OP_IDIV) &&
      l_castS2U(y.i) + 1u <= 1u)
    return P_TM;
  return P_ARITH;
}

/*
** An open call of a builtin, 'f(x, g(y))' or 'return g(y)', has one result: it
** becomes a call for one, and what follows gets the number of its arguments.
** A tail call is such a call too: a C function takes no frame.  L->top is
** set all the same, for tier 1's code of what follows.  When the types are not
** those of a builtin after all, tier 1's stencil for it does the call; if there
** is none the region leaves (P_COLD), and the next version has the open call.
** Tier 1 chose the stencil of a call by the function's name, and has none for a
** tail call: here the function that was seen decides ('cst').
*/
static void closeopen (TR *R, int pc) {
  Instruction old = R->code[pc], *i = &R->code[pc], *q = i + 1;
  OpCode op = GET_OPCODE(old);
  const TValue *v;
  lua_CFunction cf;
  int m, ty, kd;
  R->cst[pc] = JIT_ST_NONE;
  if ((op != OP_CALL && op != OP_TAILCALL) ||
      findfb(R, pc, CT(R, pc)->off, FB_RUNS) != NULL) return;
  v = specval(R, pc, GETARG_A(old), 0, &ty);
  cf = R->cfn[pc] = calledc(R, pc);  /* (later the answer may be another) */
  if (cf != NULL && (op == OP_TAILCALL || PI(R, pc)->st == JIT_ST_CALL)) {
    R->cst[pc] = (short)luaJ_intr_of(cf, old);
    if (R->cst[pc] == JIT_ST_NONE && GETARG_B(old) != 0 &&
        findfb(R, pc, GETARG_A(old), FB_RUNS) == NULL &&
        luaJ_libkeep(cf, &kd) != NULL && (!(kd & 8) || findstext(R, pc)) &&
        ((kd & 1) || (op == OP_CALL && GETARG_C(old) != 0)))
      R->cst[pc] = JIT_ST_tm_CALL__lib;
  }
  if (op == OP_CALL && (GETARG_C(old) != 0 || luaJ_intr_many(CST(R, pc)))) return;
  SET_OPCODE(*i, OP_CALL); SETARG_C(*i, 2);
  m = builtin(R, pc, 0);  /* (it may go by the name alone) */
  if ((!tmintr(R, pc) && (m == MO_NONE || m == MO_ASSERT ||
       ((ty = kind(R, pc, guessn)) != P_MATH && ty != P_MIXMM && ty != P_SETMT))) ||
      (v != NULL && (cf == NULL || (cf != R->fns[m] &&
        R->cst[pc] != JIT_ST_tm_CALL__lib &&
        cf != luaJ_intr_cfn(CST(R, pc)))))) { *i = old; return; }
  R->open[pc] = 1;
  op = GET_OPCODE(*q);
  if (op == OP_CALL || op == OP_TAILCALL)
    SETARG_B(*q, GETARG_A(*i) - GETARG_A(*q) + 1);
  else if (op == OP_RETURN && R->ctxof[pc] > 0)
    SETARG_B(*q, GETARG_A(*i) - GETARG_A(*q) + 2);
}

/* 'select(n, ...)' of the region's function: its VARARG does the CALL ('open' 3) */
static void fusesel (TR *R, int pc) {
  int a = GETARG_A(R->code[pc]);
  if (R->ctxof[pc] || PI(R, pc)->st != JIT_ST_VARARG__sel) return;
  R->code[pc] = CREATE_ABCk(OP_CALL, a - 2, 2, 2, 0); R->open[pc] = 3;
}

/*
** 'math.floor': a GETTABUP and a GETFIELD of what it gives, in one slot.  When
** that is a C function, the first pc does both (what jumps to the second finds
** the GETFIELD there).
*/
static void fuselib (TR *R, int pc) {
  Instruction i = R->code[pc], j = R->code[pc + 1];
  int ty, a = GETARG_A(i);
  const TValue *v;
  if (GET_OPCODE(i) != OP_GETTABUP || GET_OPCODE(j) != OP_GETFIELD ||
      GETARG_A(j) != a || GETARG_B(j) != a || !bakedsite(R, pc) ||
      !bakedsite(R, pc + 1) || findfb(R, pc, a, 0) != NULL) return;
  v = specdef(R, pc + 1, 0, &ty);
  R->open[pc] = (v != NULL && ttislcf(v) && !luaJ_mutated("t2.lib.fuse"));
}

/*
** 'math.floor(x / y)' of integers: the division does the call too, without
** floats ('lowdivfl'), and goes on after it.  'pc': the call.
*/
static void fusediv (TR *R, int pc) {
  Instruction i = R->code[pc - 2], j = R->code[pc];
  Opnd x, y;
  if ((GET_OPCODE(i) != OP_DIV && GET_OPCODE(i) != OP_DIVK) ||
      GET_OPCODE(j) != OP_CALL || GETARG_A(i) != GETARG_A(j) + 1 ||
      builtin(R, pc, 0) != MO_FLOOR) return;
  operands(R, pc - 2, &x, &y);
  R->open[pc - 2] = !y.isk || (y.ty == TY_INT && y.i > 0);
}

/*
** assert(x < y, "message"), whose results nobody wants: where the condition is
** true, a LOADTRUE, the call is done too ('lowassert'), without the message.
** 'pc': the call.
*/
static void fuseassert (TR *R, int pc) {
  Instruction i = R->code[pc];
  int a = GETARG_A(i) + 1, q = pc - 1;
  if (GET_OPCODE(i) != OP_CALL || GETARG_C(i) != 1) return;
  while (q > CT(R, pc)->start && GET_OPCODE(R->code[q]) == OP_LOADK &&
         GETARG_A(R->code[q]) > a) q--;
  if (GET_OPCODE(R->code[q]) != OP_LOADTRUE || GETARG_A(R->code[q]) != a ||
      GETARG_B(i) != pc - q + 1 || builtin(R, pc, 0) != MO_ASSERT) return;
  R->open[q] = 1;
}
/* the call that the LOADTRUE at 'pc' does, or 'pc' */
static int assertat (const TR *R, int pc) {
  if (R->open[pc] && GET_OPCODE(R->code[pc]) == OP_LOADTRUE)
    while (GET_OPCODE(R->code[pc]) != OP_CALL) pc++;
  return pc;
}
#define ISFUSED(R,pc)	((R)->open[pc] && GET_OPCODE((R)->code[pc]) == OP_GETTABUP)

/* math.min(x, y) or math.max(x, y) as a comparison ('lowtwomm') */
#define ISTWOMM(R,pc)	(GETARG_B((R)->code[pc]) == 3 && !(R)->open[pc])

/* an instruction before which 'askway' may ask for types */
#define ISWAY(op)	((op) == OP_UNM || ((op) >= OP_ADDI && (op) <= OP_SHR) ||  \
			 ((op) >= OP_EQ && (op) <= OP_GEI))
static int guessway (TR *R, int pc, int s) {
  int ty = guessn(R, pc, s);
  return ty == TY_NUM ? TY_INT : ty;
}
static int peekway (TR *R, int pc, int s) {
  int ty = peekn(R, pc, s);
  return ty == TY_NUM ? TY_INT : ty;
}

static int plan (TR *R, int pc) {
  int k = kind(R, pc, guessn);
  if (k == P_TM && ISWAY(GET_OPCODE(R->code[pc]))) k = kind(R, pc, guessway);
  return (k == P_TM && tmst(R, pc) < 0) ? P_BRIDGE : k;
}

/* }====================================================== */


/*
** {======================================================
** ANT: slots used as a number on some path before a bridge or a new
** value (backward, on pcs)
** =======================================================
*/

static int regargs (Instruction i);

/* successors of 'pc' inside or outside the region (at most MAXFNS) */
/* where the comparison at 'pc' goes when it is true, or false */
static int cmpto (TR *R, int pc, int is) {
  return GETARG_k(R->code[pc]) == is ? tgt(R, pc, JIT_HOLE_TARGET) : pc + 2;
}
static inline int succs (TR *R, int pc, int *t) {
  Instruction i = R->code[pc];
  OpCode op = GET_OPCODE(i);
  int n = 0;
  if (R->retto[pc] >= 0) { t[0] = R->retto[pc]; return 1; }
  if (R->inl[pc]) {
    int x;
    for (x = R->inl[pc]; x; x = R->ctx[x].alt) t[n++] = R->ctx[x].start;
    if (op == OP_EQ) t[n++] = cmpto(R, pc, 1);  /* (see 'tr_same') */
    return n;
  }
  if (R->cold[pc]) return 0;
  switch (op) {
    case OP_RETURN: case OP_RETURN0: case OP_RETURN1: case OP_TAILCALL:
      return 0;
    case OP_JMP: case OP_TFORPREP:
      t[0] = tgt(R, pc, JIT_HOLE_TARGET); return 1;
    case OP_CALL: case OP_TFORCALL:  /* (ipairs: with the next instruction) */
      if (op == OP_CALL && typesite(R, pc)) return succs(R, pc + 1, t);
      t[0] = pc + 1 + (R->open[pc] == 3);
      if (R->ipair[pc]) t[0] = tgt(R, pc + 1, JIT_HOLE_TARGET);
      t[1] = pc + 2; return 1 + (op == OP_TFORCALL && R->ipair[pc]);
    case OP_TFORLOOP:
      if (pc > R->h && R->ipair[pc - 1]) { t[0] = pc + 1; return 1; }  /* (dead) */
      /* FALLTHROUGH */
    case OP_FORPREP: case OP_FORLOOP:
      t[n++] = pc + 1;
      t[n++] = tgt(R, pc, JIT_HOLE_TARGET); return n;
    case OP_LFALSESKIP: t[0] = pc + 2; return 1;
    case OP_GETTABUP: t[0] = pc + 1 + R->open[pc]; return 1;
    case OP_LOADTRUE: t[0] = assertat(R, pc) + 1; return 1;
    default:
      if (op >= OP_EQ && op <= OP_TESTSET) {
        t[0] = pc + 2; t[1] = tgt(R, pc, JIT_HOLE_TARGET);
        if (R->pred[pc] == 2) t[0] = t[1];
        if (R->pred[pc]) return 1;
        return 2;
      }
      t[0] = tgt(R, pc, JIT_HOLE_CONT);
      return 1;
  }
}

static int numuses (TR *R, int pc, int *u) {
  Instruction i = R->code[pc];
  OpCode op = GET_OPCODE(i);
  int a = GETARG_A(i), b = getarg(i, POS_B, SIZE_B),
      c = getarg(i, POS_C, SIZE_C), n = 0;
  Opnd x, y;
  switch (R->plan[pc]) {
    case P_ARITH: case P_CMP:
      operands(R, pc, &x, &y);
      if (!x.isk) u[n++] = x.slot;
      if (!y.isk) u[n++] = y.slot;
      return n;
    case P_UNM: u[0] = b; return 1;
    case P_GET: u[0] = c; return op == OP_GETTABLE;
    case P_SET: if (!GETARG_k(i)) u[n++] = c;
      if (op == OP_SETTABLE) u[n++] = b;
      return n;
    case P_IPAIRS: u[0] = a + 3; return 1;
    case P_FORLOOP: u[0] = a; u[1] = a + 2; u[2] = a + 1; return 3;
    case P_FORPREP: u[0] = a; u[1] = a + 1; return 2;
    case P_MIXMM: if (!ISTWOMM(R, pc)) return 0;  /* FALLTHROUGH */
    case P_MATH:
      n = builtin(R, pc, 0);
      if (n == MO_BYTE || n == MO_SUB) { u[0] = a + 2; u[1] = a + 3; return b - 2; }
      n = 0;
      while (++n < b) u[n - 1] = a + n;
      return b - 1;
    default: return 0;
  }
}

/* the table of an access by a string key: a slot or, for a GETTABUP or
   SETTABUP, an upvalue (of the running closure) */
static int fieldtab (TR *R, Instruction i) {
  OpCode op = GET_OPCODE(i);
  if (R->upt >= 0) return R->upt;
  return (op == OP_GETTABUP || op == OP_SETTABUP ? R->nr : 0) +
         (op >= OP_SETTABUP && op <= OP_SETFIELD ? GETARG_A(i) : GETARG_B(i));
}

/* the slot used as a table, or -1 */
static int tabuse (TR *R, int pc) {
  Instruction i = R->code[pc];
  switch (R->plan[pc]) {
    case P_GETGLOB:  /* (a function: see 'foundglob') */
      return (R->ctxof[pc] || R->open[pc] || (AOUT(R, pc)[GETARG_A(i)] & W_FUN))
             ? -1 : fieldtab(R, i);
    case P_GETFIELD: case P_SETFIELD:  /* (inlined: see 'uptslot') */
      return R->ctxof[pc] && GET_OPCODE(i) == OP_SETTABUP ? -1 : fieldtab(R, i);
    case P_GET: case P_GETKEY: return GETARG_B(i);
    case P_SET: return GETARG_A(i);
    case P_IPAIRS: return GETARG_A(i) + 1;
    case P_TM: return GET_OPCODE(i) == OP_LEN ? GETARG_B(i) : -1;
    default: return -1;
  }
}

#define ADDW(x,w)  \
	{ int w_ = (w); if (w_ & ~(x)) { (x) |= (unsigned char)w_; CHANGED(); } }
/* (in a backward pass, in turn 'turn') */
#define CHANGED()	(changed = 1, chg[pc - R->h] = turn)

/* add the bits of n bytes 's' (a multiple of 8) to 'd'; are there new ones? */
static int addall (unsigned char *d, const unsigned char *s, int n) {
  uint64_t x, y, more = 0;
  for (; n > 0; n -= 8, d += 8, s += 8) {
    memcpy(&x, d, 8); memcpy(&y, s, 8);
    more |= y & ~x; x |= y;
    memcpy(d, &x, 8);
  }
  return more != 0;
}

/* (backward passes) is there news from the 'k' successors of a pc in turn
   'n'?  'chg': the last turn that changed something at each pc */
static int news (TR *R, const unsigned char *chg, int n, const int *t, int k) {
  while (k-- > 0)
    if (inr(R, t[k]) && chg[t[k] - R->h] + 1 >= n) return 1;
  return n == 1;
}

static int isbridge (TR *R, int pc);
/* which of the successors 't' (1, 2) of the end of a 'for' loop leaves it?  0:
   another instruction, or not every turn takes a bridge (no jump goes past it,
   as far as 'skip').  With one, what is used after the loop would be checked
   again in every turn */
static int wayout (TR *R, int pc, const int *t) {
  OpCode op = GET_OPCODE(R->code[pc]);
  int ip = (op == OP_TFORCALL && R->ipair[pc]), skip = 0, q, j, u[MAXFNS];
  if (op != OP_FORLOOP && op != OP_TFORLOOP && !ip) return 0;
  for (q = t[!ip]; q < pc; q++) {
    if (q >= skip && isbridge(R, q)) return 1 + ip;
    op = GET_OPCODE(R->code[q]);
    if (op == OP_FORPREP || op == OP_TFORPREP) continue;
    for (j = succs(R, q, u); j-- > 0; )
      if (u[j] > q + 1 && u[j] > skip) skip = u[j];
  }
  return 0;
}

static void ant (TR *R) {
  int pc, k, j, lo, hi, changed, t[MAXFNS], u[6];
  unsigned char turn = 0, *chg = (unsigned char *)tmem(R, (size_t)R->nb);
  unsigned char *way = (unsigned char *)tmem(R, (size_t)R->nb);
  if (chg == NULL || way == NULL) return;
  for (pc = R->h; pc < R->vn; pc = NEXT(R, pc))
    if (inr(R, pc) && succs(R, pc, t) == 2)
      way[pc - R->h] = (unsigned char)wayout(R, pc, t);
  do {
    changed = 0; if (turn < 250) turn++;
    for (pc = PREV(R, R->vn); pc >= R->h; pc = PREV(R, pc)) {
      unsigned char *o = AOUT(R, pc), *n = AIN(R, pc);
      Instruction i = R->code[pc];
      OpCode op = GET_OPCODE(i);
      int pl = R->plan[pc], a = GETARG_A(i);
      if (!inr(R, pc)) continue;
      k = succs(R, pc, t);
      if (!news(R, chg, turn, t, k)) continue;
      for (j = 0; j < k; j++)
        if (inr(R, t[j]) && way[pc - R->h] != j + 1)
          addall(o, AIN(R, t[j]), R->nant);
      if (pl == P_INLINE && op == OP_TFORCALL) {  /* 'lowinline' copies them */
        for (j = 0; j < R->ns; j++)
          ADDW(n[j == a + 4 ? a + 1 : j == a + 5 ? a + 3 : j == a + 3 ? a : j], o[j])
        ADDW(n[a], W_FUN)
        continue;
      }
      if (pl == P_INLINE && ISMM(&R->ctx[R->inl[pc]])) {  /* defines slots */
        int f = R->ctx[R->inl[pc]].off, a1 = (op == OP_SELF) ? a + 1 : f;
        if (op == OP_SETTABLE) ADDW(n[GETARG_B(i)], o[f + 1])
        if (op == OP_GETTABLE) ADDW(n[GETARG_C(i)], o[f + 1])
        for (j = 0; j < R->ns; j++)
          if ((j < f - 1 || j > f + 1 + ISMMSET(i)) && j != a1) ADDW(n[j], o[j])
        if (!ISINDEX(i)) {
          ADDW(n[OPER1(i)], o[f] | W_TAB)
          if (OPER2(i) < R->ns && (regargs(i) & 4 || !R->ctx[R->inl[pc]].skip))
            ADDW(n[OPER2(i)], o[f + 1])
          continue;
        }
        ADDW(n[MMOBJ(i)], o[f] | o[a1] | W_TAB)
        if (ISMMSET(i) && !GETARG_k(i)) ADDW(n[GETARG_C(i)], o[f + 2])
        continue;
      }
      if (pl == P_INLINE && (op == OP_TAILCALL || R->ctx[R->inl[pc]].cm)) {
        const Ctx *x = &R->ctx[R->inl[pc]];  /* function, arguments */
        int f = FUN0(x), m = GETARG_B(i);
        for (j = 0; j < R->ns; j++)
          if (!x->cm || j < f || j >= x->off + x->p->numparams || (j > f && j < f + m))
            ADDW(n[j >= f && j < f + m ? a + j - f - x->cm : j], o[j])
        ADDW(n[a], x->cm ? W_TAB : W_FUN)
        continue;
      }
      if (pl != P_BRIDGE) {
        unsigned char w[256];  /* what is asked for of the slots written */
        wrslots(R, pc, &lo, &hi);
        if (op == OP_FORLOOP || pl == P_INLINE) lo = hi = 0;
        if (op == OP_CALL && pl == P_INLINE &&
            GETARG_B(i) - 1 < R->ctx[R->inl[pc]].p->numparams) {  /* nil */
          lo = R->ctx[R->inl[pc]].off + GETARG_B(i) - 1;
          hi = R->ctx[R->inl[pc]].off + R->ctx[R->inl[pc]].p->numparams;
        }
        if (hi > R->ns) hi = R->ns;
        memcpy(w, o + lo, (size_t)(hi - lo));
        memset(o + lo, 0, (size_t)(hi - lo));
        if (addall(n, o, R->nant)) CHANGED();
        memcpy(o + lo, w, (size_t)(hi - lo));
      }
      if (op == OP_MOVE) {
        for (j = 0; j < (R->retto[pc] < 0 ? 1 : GETARG_C(i)); j++)
          ADDW(n[GETARG_B(i) + j], o[a + j] & ~W_FLT)
      }
      else if (op == OP_TESTSET) ADDW(n[GETARG_B(i)], o[a] & ~W_FLT)
      else if (pl == P_VARG) {
        int to, m, from = vargs(R, pc, &to, &m);
        for (j = hasvargs(R, pc) - 1; j >= 0; j--) ADDW(n[from + j], o[to + j])
      }
      else if (op == OP_GETUPVAL && !R->ctxof[pc])
        ADDW(n[R->nr + GETARG_B(i)], o[a])
      else if (op == OP_SETUPVAL)
        ADDW(n[a], o[R->nr + GETARG_B(i)] & (W_NUM | W_ARI))
      k = numuses(R, pc, u);
      for (j = 0; j < k; j++)
        ADDW(n[u[j]], (pl == P_GET || (pl == P_SET && (GETARG_k(i) || j > 0)))
                      ? W_NUM : W_NUM | W_ARI)
      if (op == OP_DIV || op == OP_IDIV || op == OP_MOD)
        ADDW(n[GETARG_C(i)], W_DIV)
      if (op == OP_POW || op == OP_POWK) ADDW(n[GETARG_B(i)], W_DIV)
      if (op == OP_POW) ADDW(n[GETARG_C(i)], W_DIV)
      if (op == OP_DIV || op == OP_DIVK) ADDW(n[GETARG_B(i)], W_DIV)
      if (pl == P_CMP || (pl == P_ARITH && ISADDMUL(op))) {
        Opnd x, y;
        operands(R, pc, &x, &y);
        for (j = 0; j < 2; j++) {
          const Opnd *q = j ? &y : &x, *z = j ? &x : &y;
          if (!q->isk && (op == OP_DIV || op == OP_DIVK ||
                          (z->isk ? z->ty : guessn(R, pc, z->slot)) == TY_FLT))
            ADDW(n[q->slot], W_FLT)
        }
      }
      if (pl == P_INLINE || pl == P_MATH || pl == P_ASSERT || pl == P_IPCALL ||
          pl == P_MIXMM || pl == P_SETMT || pl == P_TYPE)
        ADDW(n[GETARG_A(R->code[assertat(R, pc)])], W_FUN)
      if (pl == P_SETMT) ADDW(n[a + 2], W_TAB)
      for (j = 1; pl == P_ASSERT && j < GETARG_B(i) && j < GETARG_C(i); j++)
        ADDW(n[a + j], o[a + j - 1])  /* its results */
      if ((j = tabuse(R, pc)) >= 0 && !(n[j] & W_TAB) && guesstab(R, pc, j))
        ADDW(n[j], W_TAB)
    }
  } while (changed);
}

/* }====================================================== */
