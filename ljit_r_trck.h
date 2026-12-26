/*
** $Id: ljit_r_trck.h $
** Copy-and-patch JIT: check of a finished region (test builds only:
** included by ljit_r_tr.c with lua_assert or LUAJ_T2CHECK)
** See Copyright Notice in lua.h
**
** The region compiler believes that a value is in some register or slot
** and has some type; this replays its items and checks it.  Every value
** has a number.  'L' is what each Lua slot (or upvalue) should have, from
** the bytecode alone; 'mem' and 'reg' what the machine has, from what each
** stencil reads and writes, by its name and holes.  A node starts from its
** in-state; each path of its items is followed to the nodes, which must
** find what their in-states say, and to the exits, where each slot must
** have its value and the frames must be those of the exit's function.
** Not seen: what is decided when the code runs (upvalues that are slots of
** the running frame, wrong tests inside stencils), dead registers.
*/

#include "lopnames.h"

/* value numbers: bit 0: converted to float; bit 1: an integer constant, or
   converted to integer; bit 63: with the sign changed */
typedef uint64_t Val;
#define V_JUNK	0
#define V_NIL	8
#define V_ROOM	16	/* of the pseudo-slot ROOM, for its facts */
#define V_STALE	24	/* the address of an array that may be another by now, or
			   what the scratch register had */
#define VNEG(x)	((x) ^ (Val)1 << 63)

typedef struct Fact { Val v; int ty; uintptr_t fn; } Fact;
#define FNLAYOUT	1000	/* 'fn' of layout i: this + i */
#define FNTRUE	1	/* 'fn' of a value that is not false */
#define FNSTEP	2	/* of the step that 'carry' needs */

/* a virtual table k is VTAB(k), or VNEW(k) after its NEWTABLE until the next node;
   what its fields have is in their slots, and how many there are, as in its
   state, in L[CNT(k)].  Slots that nobody reads may keep such a value */
#define CNT(k)	(256 + (k))
#define NVAL	(256 + VMAX)
#define VTAB(k)	vop('v', (Val)((k) + 1) << 2, 0)
#define VNEW(k)	vop('w', (Val)((k) + 1) << 2, 0)
#define VSUB(i,j)	vop('s', i, j)  /* the positions of string.sub */
#define VMADE(k,v)	vop('r', (Val)((k) + 1) << 2, v)  /* that table made */
#define FNNOTNIL	3	/* 'fn' of a value that is not nil */

#define RF0	16	/* the index of F0 in 'reg' */

typedef struct CkSt {
  Val mem[256], reg[RF0 + 8];
  Val L[3][NVAL];  /* before the instruction, after it, after its jump */
  unsigned char out[256];  /* upvalue known to be no slot of the frame */
  int w, nf, base, room, ex, dead;
  int skip;  /* the inlined '__index' function does not run: method known */
  int t1call;  /* this instruction ran in a stencil of tier 1 */
  int mix;  /* math.min or max of numbers of two types: in memory */
  int top;  /* the slot of L->top after a builtin that was open, or 0 */
  int two;  /* 2: this division did the call of math.floor too ('lowdivfl');
               1: this GETUPVAL the GETTABLE after it ('lowgetupval_c'), or
               this load the test after it ('looks') */
  int setmt;  /* setmetatable ran */
  int leaves;  /* this is an exit */
  int is;  /* the test of a type: 1: succeeded, 2: failed; 3: a comparison */
  int num;  /* the first operand is a number, and these have no metatable */
  Val way;  /* this value, of slot 'ways', is a float ('wayf') or an integer here,
               and the other one after the jump */
  int wayf, ways;
  int asks;  /* the node only asks for a type ('askway') */
  Val same, sameas; int samepc;  /* 't2_isk' at this pc: this value is that one */
  int store;  /* a virtual table was made: its field is still to be stored */
  Fact f[768];
} CkSt;

typedef struct Ck {
  TR *R; int n, pc, it;
  unsigned char wr[2][256];  /* slots it writes: going on, jumping */
} Ck;

/* the nodes and the items of the region */
static void cklist (TR *R) {
  int it, n;
  for (n = 0; n < R->nnodes; n++) {
    TNode *N = &R->nodes[n];
    int s;
    if (!N->reach) continue;
    fprintf(stderr, " n%d%s pc %d %s plan %d w %u item %d in:", n,
            N->steady ? "s" : "", N->pc + 1,
            opnames[GET_OPCODE(R->code[N->pc])],
            R->plan[N->pc], R->weight[N->pc - R->h], N->item);
    for (s = 0; s < R->ns; s++) {
      int v = IN(R, n)[s];
      if (ISVT(v)) fprintf(stderr, " %d:v%d.%d", s, SRC(v), v >> 16);
      else if (v & ST_COPY) fprintf(stderr, " %d=%d", s, SRC(v));
      else if (v & ST_SUM)
        fprintf(stderr, " %d=%d%+d", s, SRC(v), (int)OFF(v) - 127);
      else if (v & ST_FNK) fprintf(stderr, " %d:fn%d", s, SRC(v));
      else if (v == ST_OK) fprintf(stderr, " %d:ok", s);
      else if (v) fprintf(stderr, " %d:%c%s%d", s, "?ift"[TYPE(v)],
                     (v & ST_DIRTY) ? "*" : (v & ST_REG) ? "" : "m",
                     (v & ST_REG) ? R->wcol[webfind(R, WIN(R, n, s))] : 0);
    }
    fprintf(stderr, " ->");
    for (s = 0; s < N->nsucc; s++) fprintf(stderr, " n%d", N->succ[s]);
    fputc('\n', stderr);
  }
  for (n = 0; n < R->nkept; n++) {
    const Kept *v = &R->kept[n];
    fprintf(stderr, " slot %d keeps, in the loop at %d, %c of %d", KEPT(R) + n,
            v->h + 1, "?ift"[v->ty], (int)(v->b & 0xff) - 1);
    if (v->op == KUPVAL) fprintf(stderr, ":%d", (int)v->c);
    if (v->key) fprintf(stderr, ".%s\n", getstr(gco2ts((GCObject *)v->key)));
    else if (v->op == KUPVAL) fputc('\n', stderr);
    else if (v->op == 1) fprintf(stderr, "[%d]\n", (int)v->c);
    else fprintf(stderr, "[%d%+d]\n", (int)(v->c & 0xff) - 1, (int)(v->c >> 8) - 127);
  }
  for (it = 0; it < R->nitems; it++) {
    Item *i = &R->items[it];
    fprintf(stderr, "  %d %s t1pc %d ra %d -> c%d t%d x%d\n", it,
            luaJ_stencilname(i->st), i->t1pc,
            (int)(i->ra / sizeof(StackValue)), resolveitem(R, it, i->cont),
            resolveitem(R, it, i->target), resolveitem(R, it, i->x0));
  }
}

static int ckfail (Ck *K, const char *what, int s) {
  TR *R = K->R;
  fprintf(stderr, "[jit] tier-2 check: %s (slot or register %d) at item %d "
          "%s, node %d pc %d %s, function at line %d\n", what, s, K->it,
          luaJ_stencilname(R->items[K->it].st), K->n, K->pc + 1,
          opnames[GET_OPCODE(R->code[K->pc])], R->p->linedefined);
  cklist(R);
  abort();
}
#define ck(c,what,s)	((void)((c) || ckfail(K, what, s)))

static Val vmix (Val x) {
  x = (x & ~(Val)3) * 0x9E3779B97F4A7C15u; x ^= x >> 29;
  x *= 0xBF58476D1CE4E5B9u; return x ^ x >> 32;
}
static Val vop (int op, Val x, Val y) {
  int comm = strchr("+*&|^", op) != NULL;
  return (vmix(vmix(x) * (comm ? 1 : 3) + vmix(y)) + (Val)op * 977) << 2;
}
static Val vnew (int pc, int s) {  /* the value 'pc' gives slot 's' */
  return vop('n', (Val)(pc + 2) << 2, (Val)s << 2);
}
static Val vflt (lua_Number x) {
  Val b; memcpy(&b, &x, 8); return vop('k', b << 2, b >> 32 << 2);
}
static Val vint (lua_Integer i) { return vflt(cast_num(i)) | 2; }
static Val vk (const TValue *k) {
  return ttisinteger(k) ? vint(ivalue(k)) : vflt(fltvalue(k));
}

static Val vconst (const TValue *k) {  /* (of any type) */
  return ttisnumber(k) ? vk(k) : vop('K', (Val)(uintptr_t)k << 2, 0);
}
/* the number that a fact LY_NUM is about */
static Val cknum (const Layout *y) {
  uint64_t b = (uint64_t)(uintptr_t)y->key;
  lua_Number n; memcpy(&n, &b, 8);
  return y->nc == TY_FLT ? vflt(n) : vint(l_castU2S(b));
}
/* is 'x' a constant of the region, or in such a fact?  Then its value in 'n' */
static int isknown (TR *R, Val x, lua_Number *n) {
  int pc, i;
  for (pc = R->h; pc < R->vn; pc = NEXT(R, pc)) {
    Instruction c = R->code[pc];
    OpCode op = GET_OPCODE(c);
    const TValue *k = op == OP_LOADK ? &KT(R, pc)[GETARG_Bx(c)] :
                      op >= OP_ADDK && op <= OP_IDIVK ? &KT(R, pc)[GETARG_C(c)] : NULL;
    if (k != NULL ? !ttisnumber(k) : op != OP_LOADI && op != OP_LOADF) continue;
    *n = k == NULL ? cast_num(GETARG_sBx(c)) : nvalue(k);
    if ((vflt(*n) | 3) == (x | 3)) return 1;
  }
  for (i = 0; i < R->nlayout; i++) {
    const Layout *y = &R->layout[i];
    if (y->ty != LY_NUM || (cknum(y) | 3) != (x | 3)) continue;
    if (y->nc != TY_FLT) *n = cast_num(l_castU2S((uintptr_t)y->key));
    else memcpy(n, &y->key, 8);
    return 1;
  }
  return 0;
}
/* what a stencil 'st' of 'defconst' stores (0: it is another one) */
static Val ckconst (uint64_t k, int st) {
  lua_Number n; memcpy(&n, &k, 8);
  return st == JIT_ST_tr_seti ? vint((lua_Integer)k) : st == JIT_ST_tr_setf ?
         vflt(n) : st == JIT_ST_tr_setk ? vconst((const TValue *)(uintptr_t)k) : 0;
}
static int ckvt (TR *R, Val v) {  /* the virtual table that 'v' is, or -1 */
  int k;
  for (k = R->nv - 1; k >= 0 && v != VTAB(k) && v != VNEW(k); k--) ;
  return k;
}

/* is it one, or was it one before in this node? */
static int ckwas (TR *R, Val v) {
  int k;
  for (k = 0; k < R->nv; k++)
    if (v == VMADE(k, VTAB(k)) || v == VMADE(k, VNEW(k))) return 1;
  return ckvt(R, v) >= 0;
}

static int vtype (const CkSt *S, Val v) {
  int i;
  if (v & 1) return TY_FLT;
  for (i = S->nf - 1; i >= 0; i--)
    if (S->f[i].v == v && S->f[i].ty) return S->f[i].ty;
  return TY_UNK;
}
static int knownfn (const CkSt *S, Val v, uintptr_t fn) {
  int i;
  for (i = S->nf - 1; i >= 0 && !(S->f[i].v == v && S->f[i].fn == fn); i--) ;
  return i >= 0;
}
/* layout 'l' as a fact; that with the address 'key' of kind 'ty' */
#define LAY(l)	(FNLAYOUT + (uintptr_t)(l))
#define LAYOF(key,ty)	LAY(layoutof(R, 0, (void *)(uintptr_t)(key), ty))
#define ckisfn(v,fn,s)	ck(knownfn(S, v, LAYOF(fn, 0)), "function not checked", s)
/* the layout of kind 'ty' that is known of value 'v', or NULL */
static const Layout *ckhas (Ck *K, const CkSt *S, Val v, int ty) {
  int i;
  for (i = 0; i < K->R->nlayout; i++)
    if (K->R->layout[i].ty == ty && knownfn(S, v, LAY(i))) return &K->R->layout[i];
  return NULL;
}
static Val know (Ck *K, CkSt *S, Val v, int ty, uintptr_t fn) {
  int t = ty ? vtype(S, v) : TY_UNK;
  if (t != TY_UNK && t == ty) return v;
  S->dead |= (t != TY_UNK);  /* (two types: a check before always fails) */
  ck(S->nf < 768, "facts", 0);
  S->f[S->nf].v = v; S->f[S->nf].ty = ty; S->f[S->nf++].fn = fn;
  return v;
}

/* the arithmetic of an opcode or of a stencil: its letter */
static int opletter (const char *s) {
  static const char *const n[] = {"add","sub","mul","div","mod","idiv","band",
                                  "bor","bxor","shl","shr"};
  int i;
  for (i = 0; i < 11; i++)
    if (strncmp(s, n[i], strlen(n[i])) == 0) return "+-*/%i&|^<>"[i];
  return 0;
}
static Val arithval (int o, Val x, Val y) {  /* (x - y is x + -y) */
  const Val two = vint(2) | 3;
  if (o == 'p' && (y | 3) == two) { o = '*'; y = x; }
  if (o == '*' && ((x | 3) == two || (y | 3) == two)) {  /* (2x is x + x) */
    if ((x | 3) == two) x = y;
    y = x; o = '+';
  }
  return o == '-' ? vop('+', x, VNEG(y)) : vop(o, x, y);
}

/* 'arithval', where '/' and '^' of constants are one, too (see 'divisor') */
static Val ckarith (TR *R, int o, Val x, Val y) {
  lua_Number a, b;
  if ((o != '/' && o != 'p') || !isknown(R, x, &a) || !isknown(R, y, &b))
    return arithval(o, x, y);
  return vflt(o == '/' ? a / b : fpow(a, b));
}

/* a math builtin (of integers: any order) */
static Val minmaxval (int m, int ty, Val x, Val y) {
  return ty == TY_INT ? (x & ~(Val)3) + (y & ~(Val)3) + ((Val)m << 32)
                      : vop(m == MO_MIN ? 'm' : 'M', x, y);
}

/* the divisor in a stencil 'nm' that divides, or gives the remainder, by the
   constants 'k' without a division (0: it is none, or gives another result) */
static Val ckdivisor (const char *nm, const uint64_t *k) {
  if (strncmp(nm, "t2_fop_mul", 10) == 0) {  /* by a power of 2 */
    lua_Number x; uint64_t b;
    memcpy(&x, k, 8); x = 1 / x; memcpy(&b, &x, 8);
    return b << 12 ? 0 : vflt(x);
  }
  if (strncmp(nm, "t2_iop_band", 11) == 0)
    return *k & (*k + 1) ? 0 : vint((lua_Integer)(*k + 1));
  else {  /* (see 'idivk') */
    unsigned __int128 e = (unsigned __int128)k[0] * k[2];
    if (k[1] > 62 || e >> 64 != (uint64_t)1 << k[1]) return 0;
    return ((uint64_t)e - 1) >> k[1] > 1 ? 0 : vint((lua_Integer)k[2]);
  }
}

/* the constant 'k' (of a divisor), or the value that was compared with it */
#define CKSAME(K,S,k)  \
  ((S)->samepc == (K)->pc && ((S)->sameas | 3) == ((k) | 3) ? (S)->same : (k))

/* 'x' plus hole KO of an array's key or a sum */
static Val ckoff (Val x, uint32_t ko) {
  return ko == 127 ? x : arithval('+', x, vint((lua_Integer)ko - 127));
}


/* the pseudo-slots of 'carry': the items t[i] and t[i-1], as far as the stores
   of this loop give them */
static void ckcarry (Ck *K, const Val *B, Val *A, int j) {
  TR *R = K->R;
  Instruction i = R->code[K->pc], st = R->code[R->cset];
  OpCode op = GET_OPCODE(i);
  int k = CARRY(R), t = GETARG_A(st), x = GETARG_B(st);
  if (op == OP_SETTABLE || op == OP_SETI || op == OP_SETLIST || op == OP_FORPREP ||
      R->plan[K->pc] == P_BRIDGE) {  /* (library calls of tier 1 write no table) */
    A[k] = vnew(K->pc, k); A[k + 1] = vnew(K->pc, k + 1);
    if (op == OP_SETTABLE && !GETARG_k(i) && GETARG_A(i) == t && B[GETARG_B(i)] == B[x])
      A[k] = B[GETARG_C(i)];
  }
  else if (op == OP_GETTABLE && (IN(R, K->n)[k + 1] & ST_REG) &&  /* (else it is
                 loaded, maybe into a slot that the loop keeps: 'kepttab') */
           GETARG_B(i) == t && B[GETARG_C(i)] ==
           ckoff(B[x], (uint32_t)(GETARG_sC(R->code[R->cget - 2]) + 127)))
    A[GETARG_A(i)] = B[k + 1];
  else if (op == OP_FORLOOP) {
    if (j && K->pc == R->cend) A[k + 1] = B[k];
    A[k] = vnew(K->pc, k);
  }
}

/* the operands of an operator that is inlined, to the slots of its parameters */
static void ckoper (Ck *K, const Val *B, Val *A, unsigned char *wr) {
  TR *R = K->R;
  Instruction i = R->code[K->pc], mm = R->code[K->pc + 1];
  const Ctx *c = &R->ctx[R->inl[K->pc]];
  Val x = B[OPER1(i)], y = c->skip ? 0 : B[OPER2(i)];
  int s = c->off, flip = 0;
  if (c->skip) {
    OpCode op = GET_OPCODE(mm);
    flip = op != OP_MMBIN && GETARG_k(mm);
    y = op == OP_MMBIN ? B[GETARG_C(i)] : op == OP_MMBINI ? vint(GETARG_sB(mm)) :
        vconst(&KT(R, K->pc)[GETARG_B(mm)]);
  }
  A[s - 1] = vnew(K->pc, s - 1); A[s + flip] = x; A[s + !flip] = y;
  wr[s - 1] = wr[s] = wr[s + 1] = 1;
}
/* field 'j' of virtual table 'k' := 'v' (-1: it is made before) */
static int ckvset (Ck *K, Val *A, int k, int j, Val v) {
  int n = (int)A[CNT(k)];
  if (j < 0 || j > (n & 0xff)) return 0;
  A[K->R->vo[k].f + j] = v;
  A[CNT(k)] += (j == (n & 0xff));
  return 1;
}
/* what 'pc' does with a virtual table */
static void ckvirt (Ck *K, const Val *B, Val *A) {
  TR *R = K->R;
  Instruction i = R->code[K->pc];
  OpCode op = GET_OPCODE(i);
  const TValue *kt = KT(R, K->pc);
  int a = GETARG_A(i), b = getarg(i, POS_B, SIZE_B), c = getarg(i, POS_C, SIZE_C);
  int k, j;
  if (op == OP_NEWTABLE && (k = vsite(R, K->pc)) >= 0) {
    A[a] = VNEW(k); A[CNT(k)] = 0;
  }
  else if ((op == OP_GETFIELD || op == OP_GETI) && (k = ckvt(R, B[b])) >= 0) {
    j = op == OP_GETI ? vfield(&R->vo[k], NULL, c)
                      : vfield(&R->vo[k], tsvalue(&kt[c]), 0);
    if (j >= 0 && j < (int)(B[CNT(k)] & 0xff)) A[a] = B[R->vo[k].f + j];
    else if (B[CNT(k)] <= 0xff) A[a] = V_NIL;
  }
  else if ((op == OP_SETFIELD || op == OP_SETI) && (k = ckvt(R, B[a])) >= 0) {
    j = op == OP_SETI ? vfield(&R->vo[k], NULL, b)
                      : vfield(&R->vo[k], tsvalue(&kt[b]), 0);
    if (!(GETARG_k(i) && ttisnil(&kt[c])))
      ckvset(K, A, k, j, GETARG_k(i) ? vconst(&kt[c]) : B[c]);
  }
  else if (op == OP_SETLIST && (k = ckvt(R, B[a])) >= 0)
    for (j = 1; j <= (int)GETARG_vB(i) &&
                ckvset(K, A, k, vfield(&R->vo[k], NULL, j), B[a + j]); j++) ;
}

/* the table that variable 'a' gets becomes the one of the variable ('tohome') */
static void ckhome (Ck *K, Val *A) {
  TR *R = K->R;
  Instruction i = R->code[K->pc];
  int a = GETARG_A(i), ret = R->retto[K->pc] >= 0, k, p, s;
  State d[256], m;
  Val v = A[a];
  if (K->n < 0 || GET_OPCODE(i) != OP_MOVE || (k = ckvt(R, v)) < 0 ||
      (ret && wanted(R, K->pc) < 1)) return;
  memcpy(d, IN(R, K->n), (size_t)R->nr * sizeof(State));
  m = VT(k) | (State)A[CNT(k)] << 16;
  p = homefor(R, m, a, d);
  if (p < 0) return;
  for (s = 0; s < R->nr; s++) {
    if (s != a && ckvt(R, A[s]) == p) A[s] = vnew(K->pc, s);
    if (A[s] == v) A[s] = VTAB(p);
  }
  for (s = 0; s < R->vo[k].n + ((m & VT_META) != 0); s++)
    A[R->vo[p].f + s] = A[R->vo[k].f + s];
  A[CNT(p)] = A[CNT(k)];
}

/* a closure that is known by its address */
static Val ckclosure (const void *cl) { return vop('c', (Val)(uintptr_t)cl, 0); }

/* what upvalue 'n' of the closure 'f' has */
static Val ckupv (Val f, uint32_t n) { return vop('u', f, (Val)(n + 1) << 2); }

/* what a load gives from the table 'b': its field 'key', or its item 'c' */
static Val ckload (const void *key, Val b, Val c) {
  return key ? vop('f', b, (Val)(uintptr_t)key) : vop('i', b, c);
}

/* the value of slot 's' (+ 1, and the offset) of an operand in 'kept'; 'd': the
   state of a node whose pending copies 'L' does not have yet, or NULL */
static Val ckfixed (const Val *L, const State *d, uint32_t s) {
  int k = (int)(s & 0xff) - 1, v = d ? d[k] : 0;
  Val x = !(v & PENDING) ? L[k] : (v & ST_SUM) ? ckoff(L[SRC(v)], OFF(v)) : L[SRC(v)];
  return ckoff(x, s >> 8);
}

/* Values that stay in loops ('fixed').  The slot of each one always has, by
   definition, what its load would give now; that is a function of the table and
   the key, and changes when a store may be to that place.  So a node that claims
   to have it is right if the machine has that value */
static void ckkeptis (TR *R, Val *L, const State *d, int k) {
  const Kept *v = &R->kept[k];
  Val b = v->op != KUPVAL || v->b >> 8 != KCLOSURE >> 8 ? ckfixed(L, d, v->b) :
          v->b == KCLOSURE ? 0 :
          ckclosure(R->layout[(v->b & 0xff) - 1].key);
  if (v->op == KUPVAL)
    b = v->b == KCLOSURE ? L[R->nr + (int)v->c] : ckupv(b, v->c);
  L[KEPT(R) + k] = ISSUM(v) ? arithval(v->op == OP_MUL ? '*' : '+', b,
                                       ckfixed(L, d, v->c)) :
      v->op == KUPVAL && !v->key ? b : ckload(v->key, b, v->key ? 0 :
      v->op ? vint((lua_Integer)v->c) : ckfixed(L, d, v->c));
}

/* the upvalue that the instruction of an inlined function reads */
static Val ckupvof (Ck *K, const CkSt *S) {
  TR *R = K->R;
  Val f = S->L[0][CT(R, K->pc)->off - 1];
  const Layout *y = ckhas(K, S, f, LY_IS);
  return ckupv(y ? ckclosure(y->key) : f, (uint32_t)GETARG_B(R->code[K->pc]));
}
/* the pseudo-slot for upvalue 'b' of the inlined closure ('upslot'), or 0 */
static int ckupslot (Ck *K, const CkSt *S, int b) {
  TR *R = K->R;
  const Ctx *x = CT(R, K->pc);
  int f = x->off - 1, s = f, q;
  if (IN(R, K->n)[s] & ST_COPY) s = SRC(IN(R, K->n)[s]);
  s = upslot1(R, K->pc, s, b);
  if (s < 0) return 0;
  q = s - ARRS(R);
  ck(R->upvof[q] == b, "another upvalue", b);
  if (IN(R, K->n)[s] != 0 &&  /* (nothing is known there) */
      S->L[0][f] != S->L[0][R->arrof[q]] &&
      ((R->arrof[q] < f && x->at == x->callpc && IN(R, K->n)[f] != 0) ||
       x->src - 1 != R->arrof[q])) {  /* (an upvalue may get a number, a TAILCALL
               moves arguments there, the callee uses the slots above 'f', and an
               entry inside of it knows of no copy) */
    const Layout *y = ckhas(K, S, S->L[0][f], LY_IS),
                 *z = ckhas(K, S, S->L[0][R->arrof[q]], LY_IS);
    ck(y && z && y->key == z->key, "upvalue of another closure", b);
  }
  return s;
}
/* a pseudo-slot ('ckupslot') and a kept slot may both have the number that this
   GETUPVAL loads: one name for it */
static void cksameup (Ck *K, CkSt *S) {
  TR *R = K->R;
  int i, n, s;
  Val v, x;
  if (GET_OPCODE(R->code[K->pc]) != OP_GETUPVAL || !R->ctxof[K->pc] || !R->nkept ||
      isself(R, K->pc, IN(R, K->n), R->nodes[K->n].facts) ||
      (s = ckupslot(K, S, GETARG_B(R->code[K->pc]))) == 0) return;
  v = S->L[0][s]; x = ckupvof(K, S);
  if (v == x) return;
  for (i = 0, n = S->nf; i < n; i++)  /* (types and layouts) */
    if (S->f[i].v == v) know(K, S, x, S->f[i].ty, S->f[i].fn);
  for (i = 0; i < NVAL; i++) if (S->L[0][i] == v) S->L[0][i] = x;
  for (i = 0; i < 256; i++) if (S->mem[i] == v) S->mem[i] = x;
  for (i = 0; i < RF0 + 8; i++) if (S->reg[i] == v) S->reg[i] = x;
}

/* 'notab': the place of this store to an item had no table, whatever 'plan'
   says (it is of all nodes, this one may know the type of its key).  (SETLIST
   fills a table that is as young as this turn: none of theirs) */
static void ckkept (Ck *K, const CkSt *S, const Val *B, Val *A, int notab) {
  TR *R = K->R;
  Instruction i = R->code[K->pc];
  OpCode op = GET_OPCODE(i);
  int k, a = GETARG_A(i), plain = !R->inl[K->pc] && R->retto[K->pc] < 0;
  int plan = R->plan[K->pc], set = op == OP_SETTABLE || op == OP_SETI;
  int up = R->ctxof[K->pc] && (op == OP_GETTABUP || (op == OP_GETUPVAL &&
           !isself(R, K->pc, IN(R, K->n), R->nodes[K->n].facts)));
  const void *key = (op == OP_GETFIELD || op == OP_GETTABUP || SETSFIELD(i))
                    ? fieldkey(CT(R, K->pc)->p, i) : NULL;
  if (R->nkept == 0) return;
  if (plain && up && (op == OP_GETUPVAL || A[a] == vnew(K->pc, a))) {
    Val x = ckupvof(K, S);
    A[a] = (op == OP_GETUPVAL) ? x : ckload(key, x, 0);
  }
  else if (plain && plan != P_BRIDGE && A[a] == vnew(K->pc, a) &&
      (op == OP_GETFIELD || (op == OP_GETTABUP && !R->ctxof[K->pc]) ||
       op == OP_GETI || (op == OP_GETTABLE && plan == P_GET)))
    A[a] = ckload(key, B[(op == OP_GETTABUP ? R->nr : 0) + GETARG_B(i)],
                  op == OP_GETI ? vint(GETARG_C(i)) : B[GETARG_C(i)]);
  for (k = 0; k < R->nkept; k++) {
    const Kept *v = &R->kept[k];
    ckkeptis(R, A, NULL, k);
    if (ISSUM(v)) continue;
    if (plan == P_BRIDGE || (plain && ((set && plan != P_SET && !notab &&
         (v->op != KUPVAL || v->key)) ||
        (set && v->key == NULL && v->op != KUPVAL && !(notab && v->ty == TY_TAB)) ||
        (op == OP_CALL && v->key == NULL && setsitem(R, K->pc)) ||
        (op == OP_SETUPVAL && v->op == KUPVAL) ||
        (SETSFIELD(i) && key == v->key)))) {  /* (in the table itself) */
      int same = v->st && !GETARG_k(i) && (set ? plan == P_SET : plan == P_SETFIELD) &&
          (op == OP_SETTABUP ? B[R->nr + a] : B[a]) == ckfixed(B, NULL, v->b) &&
          (op != OP_SETTABUP || !R->ctxof[K->pc]) &&
          (!set || (op == OP_SETI ? vint(GETARG_B(i)) : B[GETARG_B(i)]) ==
                   (v->op ? vint((int)v->c) : ckfixed(B, NULL, v->c)));
      A[KEPT(R) + k] = same ? B[GETARG_C(i)] : vnew(K->pc, KEPT(R) + k);
    }
  }
}

/* that a metatable has no '__gc' and '__mode' */
static uintptr_t cknomt (TR *R) {
  return FNLAYOUT + (uintptr_t)layoutof(R, 0, G(R->L)->tmname[TM_GC], LY_NONEW);
}

/* what the instruction does to the Lua state ('j': when it jumps) */
static void ckstep (Ck *K, const CkSt *S, const Val *B, Val *A, int j) {
  static const char ar[] = "+-*%p/i&|^<>";  /* OP_ADD ... */
  TR *R = K->R;
  Instruction i = R->code[K->pc];
  OpCode op = GET_OPCODE(i);
  const TValue *k = KT(R, K->pc);
  int a = GETARG_A(i), b = getarg(i, POS_B, SIZE_B), up = !R->ctxof[K->pc], s;
  int c = getarg(i, POS_C, SIZE_C);
  unsigned char *wr = K->wr[j];
  memcpy(A, B, NVAL * sizeof(Val)); memset(wr, 0, 256);
#define SET(s,v)	(A[s] = (v), wr[s] = 1)
  if (assertat(R, K->pc) != K->pc) return;  /* (no slot changes) */
  if (testAMode(op) && op != OP_FORPREP && op != OP_FORLOOP &&
      op != OP_TFORLOOP && op != OP_TESTSET && !R->inl[K->pc] &&
      !ISVARG(R, K->pc))
    SET(a, vnew(K->pc, a));
  if (R->inl[K->pc] && op != OP_SELF && op != OP_GETFIELD &&
      op != OP_GETTABLE && !ISMMSET(i) && op != OP_CALL && op != OP_TAILCALL && op != OP_TFORCALL) {
    if (!j) ckoper(K, B, A, wr);  /* (jumps: '==' of one table) */
    return;
  }
  if (R->inl[K->pc] && op == OP_TFORCALL) {  /* function, state, control */
    SET(a + 3, B[a]); SET(a + 4, B[a + 1]); SET(a + 5, B[a + 3]);
    return;
  }
  if (R->inl[K->pc] && ISMM(&R->ctx[R->inl[K->pc]])) {  /* function, object, key */
    s = R->ctx[R->inl[K->pc]].off;
    SET(s - 1, vnew(K->pc, s - 1)); SET(s, B[MMOBJ(i)]);
    SET(s + 1, MMREGK(i) ? B[MMKEY(i)] : vnew(K->pc, s + 1));
    if (ISMMSET(i)) SET(s + 2, GETARG_k(i) ? vconst(&k[c]) : B[c]);
  }
  if (R->inl[K->pc] && R->ctx[R->inl[K->pc]].cm) {  /* '__call' */
    int f = FUN0(&R->ctx[R->inl[K->pc]]);
    SET(f, vnew(K->pc, f)); SET(CMSLOT(R, K->pc), A[f]);
    for (s = 1; s < b; s++) SET(f + s, B[a + s - 1]);
  }
  if (R->inl[K->pc] && op == OP_CALL && R->ctx[R->inl[K->pc]].pcall)
    SET(a - 1, vnew(K->pc, a - 1));
  if (R->retto[K->pc] >= 0) {
    for (s = 0; op != OP_JMP && s < wanted(R, K->pc); s++)
      SET(a + s, ISBOOL(op) ? vnew(K->pc, a) :
                 op == OP_MOVE && s < c ? B[b + s] : V_NIL);
    return;
  }
  switch (op) {
    case OP_TAILCALL:  /* (inlined) function and arguments */
      for (s = 0; R->inl[K->pc] && !R->ctx[R->inl[K->pc]].cm && s < b; s++)
        SET(FUN0(&R->ctx[R->inl[K->pc]]) + s, B[a + s]);
      break;
    case OP_VARARG: case OP_VARARGPREP: if (!up) {
      const Ctx *x = CT(R, K->pc);
      int pre = (op == OP_VARARGPREP), n = pre ? x->p->numparams + 1 : c - 1;
      int from = x->off - (pre ? x->va + 1 : x->va - x->p->numparams);
      for (s = 0; s < n; s++)
        SET((pre ? x->off - 1 : a) + s,
            pre || s < x->va - 1 - x->p->numparams ? B[from + s] : V_NIL);
      for (s = 1; pre && s < n; s++) SET(from + s, V_NIL);
      if (pre) SET(x->off - 1 + n, V_NIL);
      break;
    }
    /* FALLTHROUGH */
    case OP_MOVE: A[a] = B[b]; break;
    case OP_LOADI: A[a] = vint(GETARG_sBx(i)); break;
    case OP_LOADF: A[a] = vflt(cast_num(GETARG_sBx(i))); break;
    case OP_LOADK:
      A[a] = vconst(&k[GETARG_Bx(i)]); break;
    case OP_LOADNIL: for (s = a; s <= a + b; s++) SET(s, V_NIL);
      break;
    case OP_GETUPVAL:
      if (isself(R, K->pc, IN(R, K->n), R->nodes[K->n].facts)) A[a] = B[R->nr + b];
      else if ((s = ckupslot(K, S, b)) != 0) A[a] = B[s];
      break;
    case OP_SETUPVAL:  /* (two upvalues may be one variable) */
      for (s = R->nr; s < ROOM(R); s++) SET(s, vnew(K->pc, s));
      if ((s = up ? R->nr + b : ckupslot(K, S, b)) != 0) SET(s, B[a]);
      break;
    case OP_SELF: SET(a + 1, B[b]); break;
    case OP_UNM: A[a] = VNEG(B[b]); break;
    case OP_ADDI: A[a] = arithval('+', B[b], vint(GETARG_sC(i))); break;
    case OP_SHRI: A[a] = arithval('>', B[b], vint(GETARG_sC(i))); break;
    case OP_SHLI: A[a] = arithval('<', vint(GETARG_sC(i)), B[b]); break;
    case OP_FORPREP: for (s = a; s < a + 3 && !j; s++) SET(s, vnew(K->pc, s));
      if (!j && (c = stepone(R, K->pc)) != 0) {
        SET(a, c < 0 ? arithval('-', B[a], B[a + 1]) : arithval('-', B[a + 1], B[a]));
        SET(a + 1, vint(c));
        SET(a + 2, B[a]);
      }
      break;
    case OP_FORLOOP:
      if (j) { SET(a, vnew(K->pc, a)); SET(a + 2, vnew(K->pc, a + 2)); }
      break;
    case OP_TESTSET: if (j || R->nodes[K->n].taken) SET(a, B[b]);
      break;
    case OP_CALL:  /* of ipairs, with the TFORPREP: function, nil, 0 */
      if (R->ipair[K->pc]) { SET(a + 2, V_NIL); SET(a + 3, R->ipair[K->pc] == 2 ? V_NIL : vint(0)); }
      break;
    case OP_TFORCALL:  /* (over ipairs; when it jumps the loop ends) */
      if (!R->ipair[K->pc]) break;
      if (R->ipair[K->pc] == 2) {
        SET(a + 3, j ? V_NIL : vnew(K->pc, a + 3));
        SET(a + 4, j ? V_NIL : vnew(K->pc, a + 4));
        break;
      }
      SET(a + 3, j ? V_NIL : arithval('+', B[a + 3], vint(1)));
      if (j || GETARG_C(i) == 2) SET(a + 4, j ? V_NIL : vnew(K->pc, a + 4));
      break;
    default:
      if (op >= OP_ADDK && op <= OP_IDIVK && ttisnumber(&k[c]))
        A[a] = ckarith(R, ar[op - OP_ADDK], B[b], vk(&k[c]));
      else if (op >= OP_BANDK && op <= OP_BXORK)
        A[a] = arithval(ar[op - OP_ADDK], B[b], vk(&k[c]));
      else if (op >= OP_ADD && op <= OP_SHR)
        A[a] = ckarith(R, ar[op - OP_ADD], B[b], B[c]);
      else if (!R->inl[K->pc]) ckvirt(K, B, A);
  }
  for (s = NARR; s < R->narr; s++)  /* (another closure, or table) */
    if (R->arrof[s] >= 0 && wr[R->arrof[s]] && op != OP_SETUPVAL)
      SET(ARRS(R) + s, vnew(K->pc, ARRS(R) + s));
  if (R->cend) ckcarry(K, B, A, j);
}

/* the slot with the table of an access by a string key; with an upvalue of an
   inlined closure its pseudo-slot ('uptslot') */
static int cktabof (Ck *K, const CkSt *S) {
  TR *R = K->R;
  Instruction i = R->code[K->pc];
  int k, set = GET_OPCODE(i) == OP_SETTABUP;
  if (!(set || GET_OPCODE(i) == OP_GETTABUP) || !R->ctxof[K->pc]) return fieldtab(R, i);
  k = ckupslot(K, S, set ? GETARG_A(i) : GETARG_B(i));
  ck(k != 0, "no such upvalue", 0);
  return k;
}

/* the value that LY_INDEX, or a layout of items, 'y' says; and a number for
   what it adds to the index of the loop, which has to be the same in all turns */
static Val ckindex (const Val *L, const Layout *y) {
  Val x = ckoff(y->key2 ? ckindex(L, (const Layout *)y->key2)
                        : L[(y->nc & 0xff) + 2], y->nc >> 8);
  uint32_t k = (uint32_t)(uintptr_t)y->key;
  return k ? arithval(k >> 24 ? '-' : '+', x, ckfixed(L, NULL, k & 0xffffff)) : x;
}
static Val ckdelta (const Val *L, const Layout *y) {
  uint32_t k = (uint32_t)(uintptr_t)y->key;
  return vop('x', y->key2 ? ckdelta(L, (const Layout *)y->key2) : 0,
             k ? ckfixed(L, NULL, k & 0xffffff) + (k >> 24) * 4 : 0);
}

/* an array item with key 'k', as a fact; layout 'i' as one ('L': the slots) */
#define CKITEM	((uintptr_t)1 << 63)
#define CKSUM	((uintptr_t)1 << 62)  /* (the layout is in the lowest bits) */
static uintptr_t ckitemkey (Val k) { return CKITEM | vmix(k | 3) >> 1; }
static uintptr_t cklay (TR *R, int i, const Val *L) {
  const Layout *y = &R->layout[i];
  if (y->ty == LY_FLOATS && y->key2)
    return CKSUM | vmix(ckdelta(L, y)) >> 18 << 16 | LAY(i);
  return y->ty != LY_ITEM ? LAY(i) :
         ckitemkey(ckoff(L[y->nc & 0xff], y->nc >> 8));
}

/* the slot of L->top before 'pc', if this comes after a builtin whose call was
   open and takes all values up to there; else 0 */
static int cktopat (TR *R, int pc) {
  Instruction i = pc > R->h ? R->code[pc - 1] : 0;
  if (pc > R->h && ISVARG(R, pc - 1))
    return R->open[pc - 1] ? GETARG_A(i) + GETARG_C(i) - 1 : 0;
  return (pc > R->h && R->open[pc - 1] &&
          GET_OPCODE(R->code[pc - 1]) == OP_CALL) ? GETARG_A(R->code[pc - 1]) + 1 : 0;
}
static void cktop (Ck *K, const CkSt *S, int pc) {
  int s = cktopat(K->R, pc);
  ck(!s || S->top == s, "top of an open call", S->top);
}

/* the address of the array of the table 'v' */
static Val ckarr (Val v) { return vop('a', v, 0); }

/* is slot 's' of any interest at 'pc'?  Not a field that no virtual table of
   'held' has; and not a virtual table that nobody will read */
static int cklive (Ck *K, const Val *L, int pc, int s, uint32_t held) {
  TR *R = K->R;
  int k;
  if (s >= R->nr) return 1;
  if (s < R->nf) return BIT(LV(R, pc), s) != 0;
  for (k = 0; k < R->nv; k++) {
    int j = s - R->vo[k].f, n = (int)L[CNT(k)];
    if (R->vo[k].f && j >= 0 && j <= R->vo[k].n && (held >> k & 1) &&
        (j < (n & 0xff) || (j == R->vo[k].n && n > 0xff))) return 1;
  }
  return 0;
}

/* the state 'd' of a node: what the machine has there ('in'), or a claim
   that must hold for 'L' */
static void ckclaims (Ck *K, CkSt *S, int m, Val *L, int in) {
  TR *R = K->R;
  const State *d = IN(R, m);
  int s, i, c;
  uint32_t held = 0;  /* the virtual tables that this node has */
  if (in)
    for (s = 0; s < ROOM(R); s++) {
      L[s] = vnew(-1, s);
      for (i = 0; i < R->nlayout; i++)
        if ((R->nodes[m].facts[s] >> i & 1) && R->layout[i].ty == LY_NUM)
          L[s] = cknum(&R->layout[i]);
        else if ((R->nodes[m].facts[s] >> i & 1) && R->layout[i].ty == LY_UPVAL)
          L[s] = vnew(-1, R->nr + (int)R->layout[i].nc);
    }
  for (s = 0; in && s < R->nr; s++)  /* a copy's integer, or upvalue, is its source's */
    for (i = 0; (d[s] & ST_COPY) && i < R->nlayout; i++)
      if ((R->nodes[m].facts[s] >> i & 1) &&
          (R->layout[i].ty == LY_NUM || R->layout[i].ty == LY_UPVAL))
        L[SRC(d[s])] = L[s];
  for (s = 0; s < R->nr; s++)
    if (ISVT(d[s])) {
      i = SRC(d[s]);
      if (in) { L[s] = VTAB(i); L[CNT(i)] = (Val)(d[s] >> 16); }
      ck(ckvt(R, L[s]) == i && L[CNT(i)] == (Val)(d[s] >> 16), "virtual table", s);
      for (c = 0; c < s; c++) ck(!ISVTOF(d[c], i) || L[c] == L[s], "two tables", s);
      held |= 1u << i;
    }
  for (i = 0; i < R->nlayout; i++)
    if (R->nodes[m].facts[ROOM(R)] >> i & 1) {
      if (in) know(K, S, V_ROOM, 0, LAY(i));
      ck(knownfn(S, V_ROOM, LAY(i)), "no room for a builtin", i);
    }
  for (i = 1; i < R->nctx; i++)  /* constant arguments, from their load on */
    for (s = R->ctx[i].off; s < R->ctx[i].off + R->ctx[i].p->numparams; s++) {
      Opnd x; Val y;
      int load, pc = R->nodes[m].pc, to = R->ctx[i].at, q = i, tail = 0;
      x.slot = s;
      if ((load = argk(R, R->ctx[i].start, &x)) < 0) continue;
      while (inr(R, pc) && R->ctxof[pc] && R->ctxof[pc] != R->ctxof[to]) {
        const Ctx *z = CT(R, pc);
        q = tail ? 0 : R->ctxof[pc]; tail = (z->at != z->callpc);
        pc = z->at + (z->dup != 0);
      }
      if (!inr(R, pc) || R->ctxof[pc] != R->ctxof[to] || pc <= load || pc > to ||
          (pc == to && q != i) || K->n == -2) continue;  /* (nor another function
                               called there, or in this one's frame, or after the
                               real call) */
      y = x.ty == TY_INT ? vint(x.i) : vflt(x.n);
      if (S->t1call && S->mem[s] == L[s]) {  /* (it changes no slot: any call
                                 there is one of a known function) */
        for (c = 0; c < (int)(sizeof(S->reg) / sizeof(Val)); c++)
          if (S->reg[c] == L[s]) S->reg[c] = y;
        S->mem[s] = L[s] = y;
      }
      if (in) L[s] = y;
      ck(L[s] == y, "another argument", s);
      know(K, S, y, x.ty, 0);
    }
  for (s = 0; s < R->nkept && in; s++) ckkeptis(R, L, d, s);
  for (s = 0; s < KEPT(R) && s < R->nr && in; s++)
    for (i = 0; i < R->nlayout; i++)
      if ((R->nodes[m].facts[s] >> i & 1) && R->layout[i].ty == LY_INDEX)
        L[(d[s] & ST_COPY) ? (int)SRC(d[s]) : s] = L[s] = ckindex(L, &R->layout[i]);
  for (s = 0; s < R->nkept && in; s++) ckkeptis(R, L, d, s);
  for (s = 0; s < R->nr && in; s++)  /* (a fact of an earlier slot may name it) */
    if (d[s] & ST_COPY) L[s] = L[SRC(d[s])];
  for (s = 0; s < ROOM(R); s++) {
    int v = d[s], ty = TYPE(v);
    if (v == 0 && ISKEPT(R, s)) {
      c = issource(R, d, s);  /* (forgotten, but a copy is still to be made?) */
      if (in) S->mem[s] = c ? L[s] : V_JUNK;
      ck(!c || S->mem[s] == L[s], "not in its slot", s);
      continue;
    }
    if (ISVT(v)) { if (in) S->mem[s] = V_JUNK; continue; }
    if (v == 0 && !cklive(K, L, R->nodes[m].pc, s, held)) {
      if (in) S->mem[s] = L[s];
      if (R->nodes[m].facts[s] == 0) continue;
      ck(S->mem[s] == L[s], "not in its slot", s);
      goto facts;  /* (a copy that is not made yet needs them) */
    }
    if (ISARR(R, s) && s >= ARRS(R) + NARR) {  /* (its slot is a register) */
      if (v & ST_REG) {
        c = R->wcol[webfind(R, WIN(R, m, s))] + (ty == TY_FLT ? RF0 : 0);
        if (in) {
          ck(!S->reg[c], "register of two values", s);
          S->reg[c] = know(K, S, L[s], ty, 0);
        }
        ck(S->reg[c] == L[s], "not the upvalue or item", s);
        ck(vtype(S, L[s]) == ty, "not of the type", s);
        ck(in || !R->cend || s != CARRY(R) + 1 || K->pc != R->cend ||
           knownfn(S, S->L[0][GETARG_A(R->code[K->pc]) + 1], FNSTEP), "step", s);
      }
    }
    else if (ISARR(R, s)) {
      int o = R->arrof[s - ARRS(R)], items = 0;
      if (!(v & ST_REG)) continue;
      c = R->wcol[webfind(R, WIN(R, m, s))];
      for (i = 0; i < R->nlayout; i++)
        items |= (R->nodes[m].facts[o] >> i & 1) && R->layout[i].ty == LY_FLOATS;
      if (in) {
        ck(!S->reg[c], "register of two values", s);
        S->reg[c] = items ? ckarr(L[o]) : V_STALE;
      }
      ck(!items || S->reg[c] == ckarr(L[o]), "not the array", o);
      continue;
    }
    if (v & ST_COPY) {
      ck(!(d[SRC(v)] & ST_COPY), "copy of a copy", s);
      if (in) L[s] = L[SRC(v)];
      ck(L[s] == L[SRC(v)], "not a copy", s);
      ty = 0;
    }
    if (v & ST_FNK) {
      Val x = ckconst(R->fnk[SRC(v)], R->fnkst[SRC(v)]);
      if (in && x) L[s] = x;
      else if (in) know(K, S, L[s], 0, (uintptr_t)R->fnk[SRC(v)]);
      ck(x ? L[s] == x : knownfn(S, L[s], (uintptr_t)R->fnk[SRC(v)]), "not this function", s);
      know(K, S, L[s], 0, FNNOTNIL);
    }
    if (v & ST_SUM) {
      ck(!(d[SRC(v)] & PENDING), "sum of a pending one", s);
      if (in) L[s] = ckoff(L[SRC(v)], OFF(v));
      ck(L[s] == ckoff(L[SRC(v)], OFF(v)), "not the sum", s);
      if (in) know(K, S, L[SRC(v)], TY_INT, 0);
      ck(vtype(S, L[SRC(v)]) == TY_INT, "sum of no integer", s);
      know(K, S, L[s], TY_INT, 0);
    }
    if (ISARR(R, s)) goto facts;
    if (in) {
      S->mem[s] = (v & ST_DIRTY) ? V_JUNK : L[s];
      if (ty) know(K, S, L[s], ty, 0);
    }
    if (!(v & ST_DIRTY))
      ck(S->mem[s] == L[s], "not in its slot", s);
    if (ty) {
      int t = vtype(S, L[s]);
      ck(t == ty, "not of the type", s);
    }
    if (v & ST_REG) {
      c = R->wcol[webfind(R, WIN(R, m, s))];
      ck(c >= 0 && c < (ty == TY_FLT ? NFREG : RF0), "no register", s);
      c += (ty == TY_FLT) ? RF0 : 0;
      if (in) {
        ck(!S->reg[c], "register of two values", s);
        S->reg[c] = L[s];
      }
      ck(S->reg[c] == L[s], "not in its register", s);
    }
    if (s >= R->nr && (v & (ST_REG | ST_OK))) {
      if (in) S->out[s] = 1;
      ck(S->out[s] || !R->alias, "upvalue may be a slot", s);
    }
   facts:
    for (i = 0; i < R->nlayout; i++)
      if (R->layout[i].ty == LY_NUM && (R->nodes[m].facts[s] >> i & 1))
        ck(L[s] == cknum(&R->layout[i]), "not the number", s);
      else if (R->layout[i].ty == LY_INDEX && (R->nodes[m].facts[s] >> i & 1))
        ck(L[s] == ckindex(L, &R->layout[i]), "not by the index", s);
      else if ((R->nodes[m].facts[s] >> i & 1) && R->layout[i].ty == LY_UPVAL)
        ck(L[s] == L[R->nr + (int)R->layout[i].nc], "not the upvalue", s);
      else if ((R->nodes[m].facts[s] >> i & 1) && R->layout[i].ty == LY_ITEM &&
               ISKEPT(R, (int)(R->layout[i].nc & 0xff)) &&
               IN(R, m)[R->layout[i].nc & 0xff] == 0)
        continue;  /* (its key is in no slot now: 'newvalues' when it is) */
      else if (R->nodes[m].facts[s] >> i & 1) {
        if (in && !knownfn(S, L[s], cklay(R, i, L)))
          know(K, S, L[s], 0, cklay(R, i, L));
        ck(knownfn(S, L[s], cklay(R, i, L)), "layout not checked", s);
      }
  }
  for (s = 0; s < R->nr; s++)
    for (c = 0; ISVT(d[s]) && c < VTCOUNT(d[s]); c++) {
      Val v = L[R->vo[SRC(d[s])].f + c];
      if (in) know(K, S, v, 0, FNNOTNIL);
      ck(vtype(S, v) || knownfn(S, v, FNNOTNIL) || ckvt(R, v) >= 0,
         "field may be nil", s);
    }
  if (in) S->room = d[ROOM(R)];
  if (in) S->top = cktopat(R, R->nodes[m].pc);
  cktop(K, S, R->nodes[m].pc);
  ck(S->room || !d[ROOM(R)], "room not checked", 0);
}

/* a builtin at this pc, whose arguments end at 'top': was it checked that it
   can be called? */
static void ckbiroom (Ck *K, CkSt *S, int top) {
  int k;
  for (k = 0; k < K->R->nlayout; k++) {
    const Layout *y = &K->R->layout[k];
    if (y->ty >= LY_ROOM + CT(K->R, K->pc)->depth &&
        (int)y->nc >= top &&
        knownfn(S, V_ROOM, LAY(k))) return;
  }
  /* (checked, but no number was left for the fact) */
  ck(knownfn(S, V_ROOM, FNLAYOUT + MAXFACTS), "no CallInfo checked", 0);
}
/* the results of a builtin compiled here, by what is known of its operands */
static int ckbuiltin (Ck *K, CkSt *S) {
  TR *R = K->R;
  Instruction i = R->code[K->pc];
  int a = GETARG_A(i), n = getarg(i, POS_B, SIZE_B) - 1;
  int c = getarg(i, POS_C, SIZE_C), s, m, ty;
  const Val *B = &S->L[0][a + 1];
  Val *A = &S->L[1][a], x = B[0];
  if (K->n >= 0 && assertat(R, K->pc) != K->pc) return MO_ASSERT;
  if (K->n < 0 || GET_OPCODE(i) != OP_CALL || S->t1call || R->inl[K->pc] ||
      (m = builtin(R, K->pc, 0)) == MO_NONE) return MO_NONE;
  if (ISTYPEF(m)) {  /* (nobody reads its result: 'ckway') */
    if (typesite(R, K->pc)) A[0] = S->L[2][a] = S->mem[a];
    return m;
  }
  if (m == MO_SETMT) {
    int k = ckvt(R, x);
    if (c != 1) A[0] = x;
    else A[0] = S->L[2][a] = k >= 0 ? B[-1] : S->mem[a];  /* (nor of this) */
    if (k >= 0 && S->L[0][CNT(k)] <= 0xff) {
      S->L[1][VMETA(&R->vo[k])] = B[1];
      S->L[1][CNT(k)] = S->L[0][CNT(k)] | 0x100;
    }
    return m;
  }
  if (m == MO_ASSERT) {
    if (c == 1) A[0] = B[-1];
    for (s = 0; s < c - 1; s++) A[s] = s < n ? B[s] : V_NIL;
    return m;
  }
  ty = S->mix ? TY_NUM : vtype(S, x);  /* (what is learned later is no matter) */
  if ((m == MO_MIN || m == MO_MAX) && S->is == 3) return m;  /* ('lowtwomm') */
  if (m == MO_MIN || m == MO_MAX) {
    for (s = 1; s < n; s++) x = minmaxval(m, ty, x, B[s]);
  }
  else if ((m != MO_FLOOR && m != MO_CEIL) || ty != TY_INT)
    x = m >= MO_DEG ? arithval('*', x, vflt(FACTOR(m)))
        : vop(m, x, m == MO_SUB ? VSUB(B[1], n > 2 ? B[2] : 0) : n > 1 ? B[1] : 0);
  A[0] = x;
  if (S->mix && a + 1 + n < R->nr) A[1 + n] = S->mem[a + 1 + n];
  return m;
}

/* a test of a type goes to 'to' */
static void ckway (Ck *K, const CkSt *S, int to) {
  TR *R = K->R;
  Instruction i = R->code[K->pc];
  int testset = GET_OPCODE(i) == OP_TESTSET;
  int a = testset ? GETARG_B(i) : GETARG_A(i), ty = 0, is = S->is;
  Val x = S->L[0][a + 1];
  if (K->n < 0) return;
  if (GET_OPCODE(i) == OP_EQK && (is == 1 || is == 2)) {  /* ('tr_eqshr') */
    ck(to == wayof(R, K->pc, is == 1), "goes the other way", to);
    return;
  }
  if ((testset || GET_OPCODE(i) == OP_TEST || GET_OPCODE(i) == OP_EQK) &&
      !S->t1call && !is) {
    int t = GET_OPCODE(i) != OP_EQK;  /* (no code tests it) */
    const TValue *k = &KT(R, K->pc)[GETARG_B(i)];
    const Layout *y = ckhas(K, S, S->L[0][a], LY_IS);
    ty = ckvt(R, S->L[0][a]) >= 0 ? TY_TAB : vtype(S, S->L[0][a]);
    for (x = 0; x < (Val)R->nfnk && t; x++)  /* (a constant) */
      if (S->L[0][a] == ckconst(R->fnk[x], R->fnkst[x])) y = R->layout;
    ck(ty == TY_TAB || y || (ty && (t || !ttisnumber(k))), "test left out", a);
    if (!t) t = y && iscollectable(k) && y->key == (void *)gcvalue(k);
    ck(to == wayof(R, K->pc, t), "goes the other way", to);
  }
  if (!(is && S->two) && (GET_OPCODE(i) != OP_CALL || R->inl[K->pc] || S->t1call ||
      !(ty = typesite(R, K->pc)))) return;
  if (is == 0) {
    int t = ckvt(R, x) >= 0 ? TY_TAB : vtype(S, x);
    ck(t != TY_UNK, "type not known", a + 1);
    ck(t != TY_NUM || ty <= ISMTYPE, "type not known", a + 1);
    is = (ty > ISMTYPE ? t != TY_TAB && ty - 1 - ISMTYPE ==
                           (t == TY_INT ? LUA_VNUMINT : LUA_VNUMFLT)
                       : (t == TY_TAB ? LUA_TTABLE : LUA_TNUMBER) == ty - 1) ? 1 : 2;
  }
  ck(to == wayof(R, K->pc + 1, is == 1), "goes the other way", to);
}

/* what the call of builtin 'n' needs was checked */
static void ckbicall (Ck *K, CkSt *S, int n) {
  TR *R = K->R;
  int q = assertat(R, K->pc);
  const Val *B = &S->L[0][GETARG_A(R->code[q])];
  if (S->setmt) return;  /* (before 'tr_setmt') */
  ckbiroom(K, S, CALLTOP(R, q));
  ckisfn(B[0], R->fns[n], n);
  ck(n != MO_ASSERT || q != K->pc || vtype(S, B[1]) || knownfn(S, B[1], FNTRUE),
     "assert of what may be false", 0);
  ck(n != MO_SETMT || ckvt(R, B[1]) < 0 || knownfn(S, B[2], cknomt(R)),
     "metatable not checked", 0);
}

/* the iterator 'fn' of this TFORCALL can be called */
static void ckiter (Ck *K, CkSt *S, lua_CFunction fn) {
  TR *R = K->R;
  int a = GETARG_A(R->code[K->pc]);
  ckisfn(S->L[0][a], fn, a);
  ckbiroom(K, S, a + 6);
  ck(knownfn(S, V_ROOM, LAYOF(R, LY_CCALLS)), "no C calls checked", 0);
}

/* that a closure's upvalues are where those of context 'x' were */
static uintptr_t ckups (Ck *K, int x) {
  TR *R = K->R;
  return LAYOF(UPSKEY(&R->ctx[x]), LY_UPS);
}

/* the function of context 'x', called at this pc */
static Val ckcallee (Ck *K, const CkSt *S, int x) {
  const Ctx *c = &K->R->ctx[x];
  return c->mm || c->cm ? S->L[1][FUN0(c)] : S->L[0][GETARG_A(K->R->code[K->pc])];
}

/* that a table has no '__newindex' */
static uintptr_t cknonew (TR *R) {
  return LAYOF(G(R->L)->tmname[TM_NEWINDEX], LY_NONEW);
}

/* a call goes on at 'pc' in the code of an inlined function: its missing
   arguments are nil.  So may be slots that others have as parameters */
static void ckparams (Ck *K, CkSt *S, int pc) {
  TR *R = K->R;
  Instruction i = R->code[K->pc];
  int k = R->inl[K->pc], s;
  Val *L = S->L[S->w ? S->w : 1];
  while (k != 0 && k != R->ctxof[pc]) k = R->ctx[k].alt;
  if (k == 0 || (GET_OPCODE(i) != OP_CALL && GET_OPCODE(i) != OP_TAILCALL)) return;
  for (s = GETARG_B(i) - 1; s < R->ctx[k].p->numparams; s++)
    L[R->ctx[k].off + s] = V_NIL;
  for (s = GETARG_A(i) + GETARG_B(i); R->ctx[k].at == R->ctx[k].callpc && s < R->nf; s++)
    if (S->mem[s] == V_NIL) L[s] = V_NIL;
}

/* node 'm' comes after this one: does its pc? */
static void cknext (Ck *K, CkSt *S, int m) {
  TR *R = K->R;
  int t[MAXFNS], n, k, to = R->nodes[m].pc;
  if (K->n < 0) return;  /* (an entry) */
  if (S->asks) { ck(to == K->pc, "goes to another pc", to); return; }
  if ((n = ckbuiltin(K, S)) != MO_NONE) ckbicall(K, S, n);
  ck(!S->store, "field not stored", 0);
  ckway(K, S, to);
  for (k = R->inl[K->pc]; k != 0 && R->ctx[k].start != to; ) k = R->ctx[k].alt;
  ck(k == 0 || R->ctx[k].nups == 0 || knownfn(S, ckcallee(K, S, k), ckups(K, k)),
     "upvalues not checked", k);
  ckparams(K, S, to);
  if (GET_OPCODE(R->code[K->pc]) == OP_SETFIELD && !R->inl[K->pc] &&
      (k = ckvt(R, S->L[0][GETARG_A(R->code[K->pc])])) >= 0)  /* a new key? */
    ck(S->L[0][CNT(k)] <= 0xff || S->L[0][CNT(k)] == S->L[1][CNT(k)] ||
       knownfn(S, S->L[0][VMETA(&R->vo[k])], cknonew(R)), "'__newindex'", k);
  k = R->ctxof[K->pc];  /* (still, after this instruction) */
  ck(R->ctxof[to] != k || R->ctx[k].nups == 0 || ckups(K, k) == LAY(MAXFACTS) ||  /* (no room) */
     knownfn(S, S->L[0][GET_OPCODE(R->code[K->pc]) == OP_VARARGPREP ?
       FUN0(&R->ctx[k]) : R->ctx[k].off - 1], ckups(K, k)), "upvalues forgotten", k);
  n = succs(R, K->pc + S->two, t);
  if (S->skip) t[0] = K->pc + 1;
  for (k = 0; k < n && t[k] != to; ) k++;
  ck(k < n, "goes to another pc", to);
}

/* the code leaves for 'pc' ('L': the slots there) */
static void ckleave (Ck *K, CkSt *S, int pc, const Val *L) {
  TR *R = K->R;
  const Ctx *c = CT(R, pc);
  int s;
  if (S->w) ckparams(K, S, pc);
  for (s = 0; s < R->nf && s < c->off + c->p->maxstacksize; s++)
    ck(S->mem[s] == L[s] || !cklive(K, L, pc, s, 0) ||  /* (or it is loaded again) */
       (GET_OPCODE(R->code[pc]) == OP_GETUPVAL && s == GETARG_A(R->code[pc])),
       "not stored at an exit", s);
  for (; c != R->ctx; c = &R->ctx[c->parent])  /* (whatever 'cklive' says) */
    ck(c->dup || (S->mem[c->off - 1] == L[c->off - 1] &&
                  S->mem[FUN0(c)] == L[FUN0(c)]), "no function of a frame", c->off);
  c = CT(R, pc);
  if (pc != K->pc) ckway(K, S, pc);
  ck(S->base == c->off - (PREVA(R, pc) ? c->va : 0) &&
     (!PREVA(R, pc) || S->top == c->off - 1), "frames at an exit", S->base);
  cktop(K, S, pc);
}

/* names: a type's letter; the operand 'p' of type 'ty' (0: any): 'k' the
   constant, 'm' the slot RA, or a register */
static int ckty (int c) {
  return c == 'i' ? TY_INT : c == 'f' ? TY_FLT : c == 't' ? TY_TAB : 0;
}
#define REG(ty,p)	(S->reg[atoi(p) + ((ty) == TY_FLT ? RF0 : 0)])
static Val ckopnd (Ck *K, CkSt *S, const Item *t, int ty, const char *p) {
  Val v;
  if (*p == 'k') {
    uint64_t b = K->R->pool[t->kc];
    lua_Number n; memcpy(&n, &b, 8);
    return know(K, S, ty == TY_FLT ? vflt(n) : vint((lua_Integer)b), ty, 0);
  }
  v = (*p == 'm') ? S->mem[t->ra / sizeof(StackValue)] : REG(ty, p);
  ck(v && (!ty || vtype(S, v) == ty), "operand", atoi(p));
  return v;
}

/* that a value is the function an item 't' looks for, as a fact */
static uintptr_t ckfn (TR *R, const Item *t) {
  return LAYOF(t->pc0, 0);
}
#define FNSTR	LAYOF(R->fns, 0)
/* that strings have the C function 'fn' at 'key' */
static uintptr_t ckstrlib (TR *R, uint64_t key, uint64_t fn) {
  return FNLAYOUT + (uintptr_t)layoutcl(R, 0, (void *)(uintptr_t)key, R->fns,
                                        LY_CLASS, (LClosure *)(uintptr_t)fn);
}
#define CKBN(t,k)	((t)->bn[k].off << 8 | (t)->bn[k].lsz)
/* the layout a baked item 't' of type 'ty' checks or needs, as a fact */
static uintptr_t cklayout (Ck *K, const Item *t, int ty) {
  int i;
  for (i = 0; i < K->R->nlayout; i++) {
    Layout *y = &K->R->layout[i];
    if (BARE(y->nc) == CKBN(t, 0) && y->ty == ty &&
        y->key == (GCObject *)(uintptr_t)t->pc0) break;
  }
  return LAY(i);
}
#define SELFKEY	((uintptr_t)gcvalue(&KT(R, K->pc)[GETARG_C(i)]))
/* the SELF at hand, or that whose '__index' function returns here, or -1 */
static int ckselfpc (Ck *K) {
  TR *R = K->R;
  int pc = K->pc;
  if (R->retto[pc] >= 0 && CT(R, pc)->mm) pc = CT(R, pc)->callpc;
  return GET_OPCODE(R->code[pc]) == OP_SELF ? pc : -1;
}
/* that the method this SELF asks for is the closure of item 't' */
static uintptr_t ckmethod (Ck *K, const Item *t) {
  TR *R = K->R;
  int pc = ckselfpc(K);
  const TValue *k = &KT(R, pc)[GETARG_C(R->code[pc])];
  ck(!R->inl[pc] || R->ctx[R->inl[pc]].pure, "function not pure", 0);
  return FNLAYOUT + (uintptr_t)layoutcl(R, R->inl[pc] ? R->ctx[R->inl[pc]].mmnode
                     : 0, gcvalue(k), NULL, LY_METHOD,
                     (const LClosure *)(uintptr_t)t->pc1);
}
/* 'v' is the closure of item 't' */
static void ckiscl (Ck *K, CkSt *S, const Item *t, Val v) {
  TR *R = K->R;
  const LClosure *cl = (const LClosure *)(uintptr_t)t->pc1;
  know(K, S, v, 0, LAYOF(cl->p, 0));
  know(K, S, v, 0, LAYOF(cl, LY_IS));
  know(K, S, v, 0, (uintptr_t)cl);
}
/* is slot 's' that of the function which an access of a constant key calls? */
#define CKMMFN(R,pc,s)	((R)->inl[pc] && (R)->ctx[(R)->inl[pc]].mm &&  \
	(s) == (R)->ctx[(R)->inl[pc]].off - 1 && MMOBJOP((R)->code[pc]))
#define MMOBJOP(i)	(GET_OPCODE(i) == OP_GETFIELD || GET_OPCODE(i) == OP_SETFIELD || \
			 GET_OPCODE(i) == OP_SELF)
/* that it is the closure of item 't', as a fact about the object */
static uintptr_t ckmmfn (Ck *K, const Item *t) {
  return LAY(layoutcl(K->R, (uint32_t)ISMMSET(K->R->code[K->pc]),
                      gcvalue(MMKT(K->R, K->pc)), NULL, LY_MM,
                      (const LClosure *)(uintptr_t)t->pc1));
}
/* that the key in slot 'c' leads to it in the table of upvalue 'nc' of 'cl' */
static uintptr_t ckget (Ck *K, CkSt *S, const Item *t, int c, uint32_t nc,
                        const void *cl) {
  const Layout *k = ckhas(K, S, S->L[0][c], LY_IS);
  ck(k != NULL, "key not known", c);
  return LAY(layoutcl(K->R, nc, k ? k->key : NULL, cl, LY_GET,
                      (const LClosure *)(uintptr_t)t->pc1));
}
/* the value of kind 'ty' about which a check of the metatable 'mt' is, and the kind:
   the object 'obj' (LY_OF), or, if it is virtual, its metatable (LY_IS) */
static Val ckmeta (Ck *K, const Val *B, int obj, int *ty) {
  int k = ckvt(K->R, B[obj]);
  *ty = k < 0 ? LY_OF : LY_IS;
  ck(k < 0 || B[CNT(k)] > 0xff, "no metatable", obj);
  return k < 0 ? B[obj] : B[VMETA(&K->R->vo[k])];
}
/* the object whose metatable the instruction asks; the name it looks for */
static int ckmmobj (Ck *K, const void **key) {
  TR *R = K->R;
  Instruction i = R->code[K->pc];
  const Ctx *c = &R->ctx[R->inl[K->pc]];
  if (GET_OPCODE(i) == OP_SELF) {
    *key = KEYOF(R, K->pc);
    return GETARG_B(i);
  }
  ck(R->inl[K->pc] && c->mm, "no operator", 0);
  *key = G(R->L)->tmname[operev(i, R->code[K->pc + 1])];
  return c->second ? OPER2(i) : OPER1(i);
}
/* a metatable that it is known to have leads to the closure 'cl' */
static int ckleads (Ck *K, const CkSt *S, const void *cl) {
  TR *R = K->R;
  const void *key;
  int j, ty, obj = ckmmobj(K, &key);
  Val x = ckmeta(K, S->L[0], obj, &ty);
  if (R->nlayout == MAXFACTS) return 1;  /* (no room for the fact, maybe) */
  for (j = 0; j < R->nlayout; j++) {
    const Layout *y = &R->layout[j];
    if (y->ty == LY_CLASS && y->key == key && y->cl == cl &&
        y->nc == (GET_OPCODE(R->code[K->pc]) != OP_SELF) &&
        knownfn(S, x, LAYOF(y->key2, ty)) && knownfn(S, V_ROOM, LAY(j))) return 1;
  }
  return 0;
}
/* forget the items of loop 'l', or of all (-1); or those known to have a value
   (-2) */
static void cknoitems (Ck *K, CkSt *S, int l) {
  int i;
  for (i = 0; i < S->nf; i++) {
    uintptr_t k = S->f[i].fn - FNLAYOUT;  /* (or it is a function) */
    const Layout *y;
    if ((S->f[i].fn >> 62) == 1) k = (S->f[i].fn & 0xffff) - FNLAYOUT;
    y = &K->R->layout[k < MAXFACTS ? k : 0];
    if (l == -2) S->f[i].fn &= (S->f[i].fn & CKITEM) ? 0 : ~(uintptr_t)0;
    else if (k < (uintptr_t)K->R->nlayout && y->ty == LY_FLOATS &&
        (l < 0 || (int)(y->nc & 0xff) == l)) S->f[i].fn = 0;
  }
}
/* an upvalue changes: what '__index' functions give may change */
static void cknomm (Ck *K, CkSt *S) {
  int i;
  for (i = 0; i < S->nf; i++) {
    uintptr_t k = S->f[i].fn - FNLAYOUT;
    if (k >= (uintptr_t)K->R->nlayout) continue;
    if (((K->R->layout[k].ty == LY_METHOD || K->R->layout[k].ty == LY_GLOBAL) &&
         K->R->layout[k].nc) || K->R->layout[k].ty == LY_GET ||
        K->R->layout[k].ty == LY_FROM) S->f[i].fn = 0;
  }
}
/* a store of any value by a string key: globals with other names stay, but not
   when it is a metamethod's name */
static void cknolayouts (Ck *K, CkSt *S, int had) {
  Instruction in = K->R->code[K->pc];
  int i, r;
  for (i = 0; i < 256; i++)
    for (r = 0; r < RF0; r++)
      if (S->reg[r] == ckarr(S->L[0][i])) S->reg[r] = V_STALE;
  for (i = 0; i < S->nf; i++) {
    uintptr_t k = S->f[i].fn - FNLAYOUT;
    if (k < (uintptr_t)K->R->nlayout) {
      const Layout *y = &K->R->layout[k];
      if (y->ty == LY_TPL || y->ty == LY_UPS || y->ty == LY_SELF ||
          y->ty == LY_CI || y->ty == LY_IS || y->ty == LY_FROM ||
          y->ty == 0 || (had < 0 && y->ty >= LY_ROOM))
        continue;
    }
    if (SETSFIELD(in) && k < (uintptr_t)K->R->nlayout) {
      const Layout *y = &K->R->layout[k];
      const void *key = fieldkey(CT(K->R, K->pc)->p, in);
      if ((y->ty == LY_NONEW || y->ty == LY_OF) && strncmp(getstr((const TString *)key), "__", 2) != 0)
        continue;
      if ((y->ty == LY_GLOBAL || y->ty == LY_CLASS || y->ty == LY_MM ||
           y->ty == LY_GET || (y->ty == LY_METHOD && y->nc == 0)) && y->key != key && y->key2 != key &&
          strncmp(getstr((const TString *)key), "__", 2) != 0) continue;
      if (had > 0 && (y->ty == LY_KEY || y->ty == LY_LID || (ISTYPED(y) && y->key != key))) continue;
    }
    if (k <= MAXFACTS || (S->f[i].fn & CKITEM)) S->f[i].fn = 0;
  }
}
/* after a store by an integer key; 'has': the item has a value now */
static void ckstored (Ck *K, CkSt *S, int has) {
  Instruction i = K->R->code[K->pc];
  int b = GETARG_B(i), k = GETARG_k(i);
  const TValue *kc = &KT(K->R, K->pc)[k ? GETARG_C(i) : 0];
  int ty = k ? tagtype(kc) : vtype(S, S->L[0][GETARG_C(i)]);
  if (k ? ttisnil(kc) : ty == TY_UNK) cknoitems(K, S, -2);
  if (has)
    know(K, S, S->L[0][GETARG_A(i)], 0,
         ckitemkey(GET_OPCODE(i) == OP_SETI ? vint(b) : S->L[0][b]));
  if (ty != TY_FLT) cknoitems(K, S, -1);
}
/* what is known of table 'x' for the node baked into item 't': 1: the size, 2: the key */
static int cknode (Ck *K, const CkSt *S, const Item *t, Val x) {
  TR *R = K->R;
  int l, known = 0;
  for (l = 0; l < R->nlayout; l++) {
    const Layout *y = &R->layout[l];
    if (!knownfn(S, x, LAY(l))) continue;
    if (y->ty == LY_LID)
      known |= luaJ_lidhas(R->L, (int)y->nc, t->bn[0].off, t->bn[0].lsz,
                           (void *)(uintptr_t)t->pc0) ? 3 : 0;
    else if (HASNODE(y) && (y->nc & 0xff) == t->bn[0].lsz)
      known |= (y->key == (void *)(uintptr_t)t->pc0 &&
                BARE(y->nc) >> 8 == t->bn[0].off) ? 3 : 1;
  }
  return known;
}
/* a table access: <..get|set><type or m><_register>_<key>_<table> */
static void cktab (Ck *K, CkSt *S, CkSt *J, const Item *t, const char *nm) {
  Instruction i = K->R->code[K->pc];
  const Val *B = S->L[0];
  int a = GETARG_A(i), b = getarg(i, POS_B, SIZE_B), c = getarg(i, POS_C, SIZE_C);
  int op = GET_OPCODE(i);
  int look = strncmp(nm + 1, "look", 4) == 0;
  int get = look || strstr(nm, "get") != NULL;
  int tab = (SETSFIELD(i) || op == OP_GETTABUP) ? cktabof(K, S) : get ? b : a;
  int key = get ? c : b, ip = (op == OP_TFORCALL);
  const Val *Bk = B;
  Val next[256];
  const char *p = strchr(nm, '_') + 1, *v = p;
  int m = look ? 'm' : p[-2], ty = ckty(m), fld = strchr("bfyswqo", nm[0]) != NULL;
  if (fld && op == OP_GETTABLE)
    ck(knownfn(S, B[c], LAY(layoutof(K->R, 0, (void *)(uintptr_t)t->pc0, LY_IS))),
       "key not known", c);
  if (ip) {  /* ipairs: the item after the index */
    ck(K->R->ipair[K->pc] && get, "no ipairs", a);
    tab = a + 1; a += 4; key = 0; next[0] = arithval('+', B[tab + 2], vint(1));
    Bk = next;
  }
  if (ty || m == 'n' || m == 'q') p = strchr(p, '_') + 1;
  if (!fld) {
    if (nm[0] == 'd')  /* a string, in its slot */
      ck(op == OP_GETTABLE && S->mem[c] == B[c], "key", c);
    else ck(*p == 'k' ? t->ko + 1 == (uint32_t)key
                 : (ckoff(ckopnd(K, S, t, TY_INT, p), t->ko) | 2) == (Bk[key] | 2),
       "key", key);
    if (nm[0] != 'd') p += (p[1] == '_') ? 2 : 1;
  }
  if (nm[0] == 'x') ck(REG(TY_INT, p) == ckarr(B[tab]), "array", tab);
  else ck((*p ? ckopnd(K, S, t, TY_TAB, p) :
      S->mem[nm[0] == 'r' ? t->rb / sizeof(StackValue) : (size_t)tab]) == B[tab],
     "table", tab);
  if (nm[0] == 'b' && ty)
    ck(knownfn(S, B[tab], cklayout(K, t, ty)), "layout not checked", tab);
  else {
    int known = fld ? cknode(K, S, t, B[tab]) : 0;
    ck((nm[0] != 's' || known) && (!strchr("qw", nm[0]) || known == 3), "key not checked", tab);
    if (fld && !get) cknolayouts(K, S, 1);
    if (m == 'k' && tagtype(&KT(K->R, K->pc)[c]))
      know(K, S, B[tab], 0, cklayout(K, t, tagtype(&KT(K->R, K->pc)[c])));
    else if (fld && strchr("fo", nm[0]) == NULL)
      know(K, S, B[tab], 0, cklayout(K, t, LY_KEY));
  }
  if (nm[0] == 'r' || nm[0] == 'x') {  /* by the index of a loop whose items were checked */
    int l, ok = 0;
    for (l = 0; l < K->R->nlayout; l++) {
      const Layout *y = &K->R->layout[l];
      ok |= (ty == TY_FLT && y->ty == LY_FLOATS &&
             ckindex(B, y) == Bk[key] && knownfn(S, B[tab], cklay(K->R, l, B)));
    }
    ck(ok, "items not checked", tab);
  }
  if (nm[0] == 'n' || (!get && (nm[0] == 'x' || nm[0] == 'r'))) {
    /* there is no table: none that a loop keeps comes from there */
    ckkept(K, S, B, S->L[1], 1);
    if (nm[0] == 'n') return;
  }
  if (nm[0] == 'k')
    ck(knownfn(S, B[tab], ckitemkey(B[key])), "item not checked", tab);
  if (!get && !fld)
    ckstored(K, S, (nm[0] == 'p' || nm[0] == 'a') && ty);
  else if ((nm[0] == 'p' || nm[0] == 'a') && (ty || m == 'q'))
    know(K, S, B[tab], 0, ckitemkey(op == OP_GETI ? vint(key) : Bk[key]));
  if (m == 'n') {  /* converted: only for a sum with a float, in the same slot */
    Opnd x, y;
    operands(K->R, K->pc + 1, &x, &y);
    if (y.slot == a && !y.isk) { Opnd z = x; x = y; y = z; }
    ck(!x.isk && x.slot == a && GETARG_A(K->R->code[K->pc + 1]) == a &&
       ISADDMUL(GET_OPCODE(K->R->code[K->pc + 1])) &&
       (y.isk ? y.ty : y.slot == a ? 0 : vtype(S, B[y.slot])) == TY_FLT,
       "converts an integer", a);
    REG(TY_FLT, v) = S->L[1][a] = S->L[1][a] | 1;
  }
  else if (m == 'q') { S->way = S->L[1][a]; S->wayf = v[0] == '7'; S->ways = a; }
  else if (get && ty) REG(ty, v) = know(K, S, S->L[1][a], ty, 0);
  else if (look) {  /* the test after it, too */
    const Instruction j = K->R->code[K->pc + 1];
    const TValue *kb = &KT(K->R, K->pc)[GETARG_B(j)];
    ck(GETARG_A(j) == a && !K->R->pred[K->pc + 1] && (p = strchr(nm, '_')) &&
       (p[-1] == 'v' ? GET_OPCODE(j) == OP_TEST : GET_OPCODE(j) == OP_EQK &&
        (p[-1] == 'n' ? ttisnil(kb) : ttisshrstring(kb) &&
         t->baked == 2 &&
         t->pc1 == (uint64_t)(uintptr_t)tsvalue(kb))), "another test", a);
    S->two = J->two = 1;
    S->is = p[-1] == 'n' ? 2 : 1; J->is = 3 - S->is;
  }
  else if (get) S->mem[a] = S->L[1][a];
  else if (ty) ck(ckopnd(K, S, t, ty, v) == B[c], "value", c);
  else if (m == 'm') ck(S->mem[c] == B[c], "value", c);
}

/* the slot whose value has the table or upvalue of this GETTABUP */
static int ckglobslot (Ck *K) {
  Ctx *c = CT(K->R, K->pc);
  return c->depth ? c->off - 1 : K->R->nr + GETARG_B(K->R->code[K->pc]);
}
/* that the global it gets is the function of item 't' */
static uintptr_t ckglob (Ck *K, const Item *t) {
  TR *R = K->R;
  Instruction i = R->code[K->pc];
  return FNLAYOUT + (uintptr_t)layoutcl(R, R->ctxof[K->pc] ?
      (uint32_t)GETARG_B(i) + 1 : 0, gcvalue(&KT(R, K->pc)[GETARG_C(i)]),
      R->open[K->pc] ? fieldkey(CT(R, K->pc)->p, R->code[K->pc + 1]) : NULL,
      LY_GLOBAL, (const LClosure *)(uintptr_t)t->pc0);
}

/* a virtual table is made: with the fields it has before this instruction or
   after it?  From now on it is a value like others */
static int ckfields (Ck *K, CkSt *S, const VTpl *d, int ra, const Val *L) {
  int k = d->id >> 8, j, f = K->R->vo[k].f, meta = d->mt != 0;
  if (ckvt(K->R, L[ra]) != k || L[CNT(k)] != (Val)(d->n | meta << 8)) return 0;
  for (j = 0; j < d->n && S->mem[f + j] == L[f + j]; j++) ;
  return j == d->n && (!meta || S->mem[d->mt] == L[d->mt]);
}
static void ckreal (Ck *K, CkSt *S, const Item *t, int ra) {
  TR *R = K->R;
  const VTpl *d = (const VTpl *)(uintptr_t)t->pc0;
  int k = d->id >> 8, w, j, s, meta = d->mt != 0, any = S->leaves || S->w;
  const VObj *o = &R->vo[k];
  OpCode op = GET_OPCODE(R->code[K->pc]);
  Val old, x;
  ck(S->base == 0 && d->top == R->nr, "frame of a virtual table", k);
  ck(d->na == (unsigned)o->na && d->nh == (unsigned)o->nh &&
     (!meta || d->mt == VMETA(o)), "another table", k);
  for (j = 0; j < d->n; j++)
    ck(d->f[j].key == o->key[j] && d->f[j].i == o->ikey[j] &&
       d->f[j].slot == o->f + j, "another field", j);
  for (w = any ? S->w : 0; w <= (any ? S->w : 1); w++)
    if (ckfields(K, S, d, ra, S->L[w])) break;
  ck(w <= (any ? S->w : 1), "fields of a virtual table", k);
  old = S->L[w][ra];
  if (w == 0 && !any && ckvt(R, S->L[0][GETARG_A(R->code[K->pc])]) == k &&
      !ckfields(K, S, d, ra, S->L[1]))  /* (else that value was there before) */
    S->store = (op == OP_SETFIELD || op == OP_SETI || op == OP_SETLIST);
  x = VMADE(k, old);
  for (j = 0; j < 3; j++) {
    if (w == 0 && !any)
      memcpy(&S->L[j][o->f], &S->L[0][o->f], (size_t)(o->n + 1) * sizeof(Val));
    for (s = 0; s < R->nr; s++) if (S->L[j][s] == old) S->L[j][s] = x;
  }
  for (s = 0; s < R->nr; s++) if (S->mem[s] == old) S->mem[s] = x;
  memset(S->reg, 0, sizeof(S->reg));
  S->mem[ra] = know(K, S, x, TY_TAB, 0);
}
/* the function of an operator */
static void ckop (Ck *K, CkSt *S, const Item *t, int ra, int rb, int virt) {
  TR *R = K->R;
  const Ctx *c = &R->ctx[R->inl[K->pc]];
  Instruction i = R->code[K->pc], mm = R->code[K->pc + 1];
  const Val *B = S->L[0];
  int un = !c->skip, k;
  int obj = c->second ? OPER2(i) : c->cm ? GETARG_A(i) : OPER1(i);
  ck(R->inl[K->pc] && (c->cm ? ra == CMSLOT(R, K->pc) : c->mm && ra == c->off - 1) && S->room, "frame", ra);
  ck((void *)(uintptr_t)t->pc1 ==
     G(R->L)->tmname[c->cm ? TM_CALL : operev(i, mm)] &&
     t->pc0 == (uintptr_t)c->p, "another operator", ra);
  ck(S->num || !(c->second || (!un && GET_OPCODE(mm) != OP_MMBIN && GETARG_k(mm)) ||
                 GET_OPCODE(i) == OP_EQ),
     "first operand", GETARG_B(i));
  if (virt) {
    k = ckvt(R, B[obj]);
    ck(k >= 0 && B[CNT(k)] > 0xff && S->mem[rb] == B[VMETA(&R->vo[k])],
       "metatable", obj);
  }
  else {
    ck(S->mem[rb] == B[obj], "object", obj);
    know(K, S, B[obj], TY_TAB, 0);
  }
  S->mem[ra] = S->L[1][c->cm ? FUN0(c) : ra];
}

/* a copy of a tier-1 stencil: operands and results in the slots */
static void cktm (Ck *K, CkSt *S, CkSt *J, Item *t) {
  TR *R = K->R;
  Instruction i = R->code[K->pc];
  OpCode op = GET_OPCODE(i);
  int a = GETARG_A(i), b = getarg(i, POS_B, SIZE_B), s, hi = a;
  const Val *B = S->L[0];
  const JitStencil *st = luaJ_stencil(t->st);
#define USE(x)	ck(S->mem[x] == B[x], "operand not in its slot", x)
  lua_CFunction cf = op == OP_CALL ? tmcfn(R, K->pc, t->st) : NULL;
  if (op == OP_CALL && (R->ctxof[K->pc] || luaJ_intr_cfn(CST(R, K->pc)) != NULL))
    ckbiroom(K, S, CALLTOP(R, K->pc));
  if (cf != NULL)
    ck(knownfn(S, B[a], LAYOF((uint64_t)(uintptr_t)cf, 0)), "function not checked", a);
  S->t1call = J->t1call = 1;
  if (op == OP_CALL)  /* (and what the C function's frame may leave) */
    hi = a + b + 1 < R->nr - R->nroom ? a + b + 1 : R->nr - R->nroom - 1;
  else if (op == OP_FORPREP || op == OP_FORLOOP) hi = a + 2;
  else if (op == OP_SETLIST) hi = a + GETARG_vB(i);
  else if (op == OP_CONCAT) hi = a + b - 1;
  else if (testAMode(op) || op == OP_SETTABUP) hi = -1;
  for (s = a + (cf != NULL && GETARG_C(i) > 1); s <= hi; s++) USE(s);
  for (s = 0; s < st->nrel && op != OP_CALL; s++) {  /* the slots B and C */
    int h = jit_strel(st)[s].id, x;
    if (jit_strel(st)[s].target == JIT_T_HOLE && h == JIT_HOLE_RA)
      ck(t1hole(R, t, h) / sizeof(StackValue) == (size_t)a, "another slot", a);
    if (jit_strel(st)[s].target != JIT_T_HOLE ||
        (h != JIT_HOLE_RB && h != JIT_HOLE_RC)) continue;
    x = (int)(t1hole(R, t, h) / sizeof(StackValue));
    USE(x);
  }
  if (op == OP_GETUPVAL) USE(R->nr + b);
  if (op == OP_GETUPVAL || op == OP_SETUPVAL) S->out[R->nr + b] = 1;
  if (op == OP_GETTABUP || op == OP_SETTABUP)
    ck(S->out[R->nr + (op == OP_GETTABUP ? b : a)] || !R->alias,
       "upvalue may be a slot", b);
  for (s = 0; s < ROOM(R); s++) {
    if (K->wr[0][s]) S->mem[s] = S->L[1][s];
    if (K->wr[1][s]) J->mem[s] = S->L[2][s];
  }
  if (op >= OP_SETTABUP && op <= OP_SETFIELD && !R->inl[K->pc])
    cknolayouts(K, S, 0);
  a = GETARG_A(i);
  if (op == OP_CALL)  /* a builtin: the C function's frame was above */
    for (s = a + b; s < a + b + NTOP && s < R->nr; s++) {
      S->mem[s] = vnew(K->pc, s);
      if (!ISKEPT(R, s)) S->L[1][s] = S->mem[s];
    }
  if (op == OP_FORPREP) cknoitems(K, S, a);
  if (op == OP_SETUPVAL) cknomm(K, S);
  if ((s = tmtype(R, K->pc, t->st)) != 0) know(K, S, S->L[1][a], s, 0);
  if (op == OP_FORPREP)
    for (s = a; s < a + 3; s++) {
      know(K, S, S->L[1][s], TY_INT, 0); know(K, S, B[s], TY_INT, 0);
    }
  if (op == OP_FORLOOP && vtype(S, B[a + 1]) == TY_INT)  /* the tags stay */
    for (s = a; s < a + 3; s += 2)
      if (vtype(S, B[s]) == TY_INT) know(K, S, S->L[2][s], TY_INT, 0);
}

/* a check for 'given' */
#define ISGIVEN(R,t)	((t)->x0.kind == K_EXIT && (t)->x0.v >= 0 &&  \
	(R)->exits[(t)->x0.v].fb == FB_GIVEN)

/* one item: 'S' the state after it, 'J' when it jumps */
static void ckitem1 (Ck *K, CkSt *S, CkSt *J) {
  TR *R = K->R;
  Item *t = &R->items[K->it];
  Instruction i = R->code[K->pc];
  OpCode op = GET_OPCODE(i);
  const char *nm = luaJ_stencilname(t->st), *p, *q, *d;
  int ra = (int)(t->ra / sizeof(StackValue)), rb = (int)(t->rb / sizeof(StackValue));
  int up = t->uvb ? R->nr + (int)((t->uvb - offsetof(LClosure, upvals)) /
                                  sizeof(UpVal *)) : 0;
  int a = GETARG_A(i), b = getarg(i, POS_B, SIZE_B), s, l;
  int gv = ISGIVEN(R, t);  /* on an edge (for the pc its guard is about) */
  const Val *B = S->L[!gv ? 0 : S->w ? S->w : 1];
  Val x, y, e[2];
  if (ra >= R->nr) ra = 255;  /* (above the frames: no slot) */
  if (!strcmp(nm, "tr_setfn") || !strcmp(nm, "tr_setcl")) {
    x = S->L[S->w][ra];  /* (what it had, or what this instruction gives) */
    if (!knownfn(S, x, (uintptr_t)t->pc0)) x = S->L[1][ra];
    ck(knownfn(S, x, (uintptr_t)t->pc0), "not this function", ra);
    S->mem[ra] = x;
    return;
  }
  if (!strcmp(nm, "tr_isknown")) {
    nm = luaJ_stencilname((int)t->a);
    if ((x = ckconst(t->pc0, (int)t->a)) != 0) {
      ck(ra == a && x == S->L[1][a], "another constant", ra);
      know(K, S, x, 0, FNNOTNIL);
      if (t->a != JIT_ST_tr_setk) know(K, S, x, t->a == JIT_ST_tr_setf ? TY_FLT : TY_INT, 0);
      else if (ttisshrstring((const TValue *)(uintptr_t)t->pc0))
        know(K, S, x, 0, LAYOF(gcvalue((const TValue *)(uintptr_t)t->pc0), LY_IS));
      return;
    }
  }
  if (!strcmp(nm, "tr_seti") || !strcmp(nm, "tr_setf")) {
    S->mem[ra] = ckconst(t->pc0, t->st);
    know(K, S, S->mem[ra], nm[6] == 'i' ? TY_INT : TY_FLT, 0);
    return;
  }
#define CKROOM()	ck(S->room, "room not checked", ra)
#define RES(ty,p,x)	(REG(ty, p) = know(K, S, x, ty, 0))
#define IS(n)	(strncmp(nm, n, sizeof(n) - 1) == 0)
#define IS_(t,n)	(strcmp(luaJ_stencilname((t)->st), n) == 0)
  if (t->t1pc >= 0) ck(S->base == (t->pushed ? CT(R, t->t1pc)->off : 0), "base", 0);
  ckbuiltin(K, S);
  if (t->t1pc >= 0 && !S->t1call) cktop(K, S, t->t1pc);
  if (IS("tr_call")) {  /* (or tr_callself) */
    Proto *f = nm[7] ? R->p : R->ctx[R->ctxof[K->pc] - 1].p;
    CKROOM();
    ck(b - 1 >= (nm[7] ? f->numparams : 0), "missing arguments", b);
    ck(knownfn(S, B[a], LAYOF(f, nm[7] ? LY_SELF : 0)), "function not checked", ra);
    if (nm[7]) S->mem[a] = B[a];  /* (stores it) */
    s = CT(R, K->pc)->off - 1;
    ck(!nm[7] || s < 0 || knownfn(S, S->mem[s], LAYOF(f, LY_SELF)), "not the caller", ra);
  }
  l = IS("tr_call") || (IS("CALL__post") &&
        knownfn(S, V_ROOM, LAYOF(NULL, LY_CI)));
  if (IS("tr_call") ||
      (t->t1pc >= 0 && (nm[0] != 't' || nm[2] != '_'))) {  /* tier 1's: any effect */
    int isret = op == OP_RETURN1 ? a + 1 : op == OP_RETURN && GETARG_B(i) &&
                !GETARG_k(i) ? a + GETARG_B(i) - 1 : op == OP_RETURN0 ? a : 0;
    ck(S->reg[6] == 0 || S->reg[6] == V_STALE, "ci is not in its register", 0);
    for (s = 0; s < R->nf; s++)
      ck(S->mem[s] == B[s] || !cklive(K, B, K->pc, s, 0) ||
         ((s < a || s >= isret) && (isret || op == OP_RETURN0) && ckwas(R, B[s])),
         "not stored at a bridge", s);
    for (s = 0; s < ROOM(R); s++)
      S->mem[s] = S->L[0][s] = S->L[1][s] = S->L[2][s] = vnew(K->pc, 256 + s);
    memset(S->reg, 0, sizeof(S->reg)); memset(S->out, 0, sizeof(S->out));
    S->nf = S->room = S->top = 0; S->t1call = 1;
    if (l) know(K, S, V_ROOM, 0, LAYOF(NULL, LY_CI));
    *J = *S; return;
  }
  p = strrchr(nm, '_');  /* the last register, and the one before it */
  p = (p != NULL) ? p + 1 : nm;
  for (q = p - 1; q > nm && q[-1] != '_'; q--) ;
  d = IS("t2_fop_") ? strchr(nm + 7, '_') + 1 : q;  /* (three) */
  l = ckty(nm[3]);  /* (of t2_i.., t2_f..) */
  s = nm[3] == 'b' ? 4 : 3;  /* ('b': looks at the known place first) */
  if (IS("tm_") && nm[s] >= 'A' && nm[s] <= 'Z') cktm(K, S, J, t);
  else if (IS("tr_istrue")) {  /* 'pcall' was there */
    ck(R->inl[K->pc] && R->ctx[R->inl[K->pc]].pcall && ra == a - 1, "no pcall", ra);
    ckisfn(S->L[0][ra], (void *)luaJ_pcall, ra);
    S->mem[ra] = S->L[1][ra];
  }
  else if (IS("tr_push")) S->base += rb;
  else if (IS("tr_pop")) S->base -= rb;
  else if (IS("tr_ci")) S->reg[6] = V_STALE;
  else if (IS("exit") || IS("t2_jmp") || IS("t2_count") || IS("t2_poll") ||
           IS("tr_deopt") || IS("tm_newkey") || IS("tr_force") ||
           IS("tr_hook") || IS("tr_gcstep") || IS("tr_moreroom") ||
           IS("tr_gcdue") || IS("tr_exit") || IS("tr_pcrest")) ;
  else if (IS("tm_grow")) {  /* the store, by C */
    S->store = J->store = 0;
    for (s = 0; s < RF0; s++)  /* (the array of any table may be elsewhere) */
      for (l = 0; l < 256; l++)
        if (S->reg[s] == ckarr(S->L[0][l])) S->reg[s] = V_STALE;
    USE(a);
    if (op == OP_SETTABLE) USE(b);
    if (!GETARG_k(i)) USE(GETARG_C(i));
    if (IS("tm_grow_v") && vtype(S, S->L[0][b]) != TY_INT) cknolayouts(K, S, -1);
    ckstored(K, S, !IS("tm_grow_v"));
    memcpy(J->L[2], S->L[1], sizeof(S->L[1]));  /* (it goes on elsewhere) */
  }
  else if (IS("t2_ishl_") || IS("t2_ishr_") || IS("t2_isar_")) {
    lua_Integer n = (lua_Integer)t->a;
    x = ckopnd(K, S, t, l, p);
    ck(n < 64, "shift", (int)n);
    RES(l, p, nm[4] == 's' && nm[5] == 'a' ?
                     arithval('i', x, CKSAME(K, S, vint(n < 63 ? (lua_Integer)1 << n : 0))) :
                     arithval('>', x, vint(nm[6] == 'l' ? -n : n)));
  }
  else if (IS("t2_idivk_") || IS("t2_imodk_") ||
           (IS("t2_fop_mul") && *p == 'k' && (op == OP_DIVK || op == OP_DIV)) ||
           (IS("t2_iop_band") && *p == 'k' && (op == OP_MODK || op == OP_MOD))) {
    y = ckdivisor(nm, &R->pool[t->kc]);
    ck(y != 0, "divides by another constant", 0);
    y = CKSAME(K, S, y);
    if (*p != 'k') q = d = p;
    x = ckopnd(K, S, t, l, q);
    RES(l, d, ckarith(R, l == TY_FLT ? '/' :  /* (or mod) */
                      nm[4] == 'm' || nm[7] == 'b' ? '%' : 'i', x, y));
  }
  else if (IS("t2_ifdiv") || IS("t2_iop_fdiv")) {
    y = nm[4] == 'o' ? ckopnd(K, S, t, l, p) : nm[8] == 'p' ?
        vint((lua_Integer)1 << t->a) : ckdivisor("", &R->pool[t->kc]);
    y = CKSAME(K, S, y);
    x = ckopnd(K, S, t, l, nm[4] == 'o' ? q : p);
    ck(R->open[K->pc] && !S->two && y != 0, "divides for no call", 0);
    a--;  /* the function, the quotient, what the function pushes */
    ckisfn(B[a], R->fns[MO_FLOOR], MO_FLOOR);
    ckbiroom(K, S, CALLTOP(R, K->pc + 2));
    ck(ckarith(R, '/', x, y) == S->L[1][a + 1] ||  /* (of constants <= 0, too) */
       arithval('/', x | 1, y | 1) == S->L[1][a + 1], "divides other values", 0);
    x = know(K, S, vop(MO_FLOOR, S->L[1][a + 1], 0), l, 0);
    REG(l, nm[4] == 'o' ? q : p) = x;
    for (s = a; s < a + 3 && s < R->nr; s++) S->L[1][s] = s > a ? S->mem[s] : x;
    S->two = 2;
  }
  else if (IS("t2_iop_add_") && nm[14] == '_') {  /* plus an int32 */
    lua_Integer n = (int32_t)t->a;
    int sub = (op == OP_SUB || op == OP_SUBK);
    x = arithval(sub ? '-' : '+', ckopnd(K, S, t, l, nm + 13), vint(sub ? -n : n));
    RES(l, nm + 11, x);
  }
  else if (IS("t2_iop_") || IS("t2_fop_")) {
    y = ckopnd(K, S, t, l, p); x = ckopnd(K, S, t, l, q);
    y = CKSAME(K, S, y);
    if (nm[3] == 'f' && (op == OP_POW || op == OP_POWK)) {  /* x ^ 2 ('lowpow') */
      ck(x == y, "multiplies other values", 0);
      RES(l, d, ckarith(R, 'p', x, vint(2)));
    }
    else RES(l, d, ckarith(R, opletter(nm + 7), x, y));
  }
  else if (IS("t2_imov") || IS("t2_fmov"))  /* (or a table) */
    REG(l, q) = *p == 'k' ? ckopnd(K, S, t, l, p) : REG(l, p);
  else if (IS("t2_ineg") || IS("t2_fneg"))
    RES(l, p, VNEG(ckopnd(K, S, t, l, p)));
  else if (IS("t2_fsqrt") || IS("t2_fabs") || IS("t2_iabs"))
    RES(l, p, vop(nm[4] == 's' ? MO_SQRT : MO_ABS,
                               ckopnd(K, S, t, l, p), 0));
  else if (IS("t2_ffloor") || IS("t2_fceil"))
    RES(TY_INT, q, vop(nm[4] == 'f' ? MO_FLOOR : MO_CEIL,
                                    ckopnd(K, S, t, TY_FLT, p), 0));
  else if (IS("t2_imin") || IS("t2_imax") || IS("t2_fmin") || IS("t2_fmax")) {
    y = ckopnd(K, S, t, l, p); x = ckopnd(K, S, t, l, q);
    RES(l, q, minmaxval(nm[5] == 'i' ? MO_MIN : MO_MAX, l, x, y));
  }
  else if (IS("t2_fcvt")) {
    ck(nm[7] == 'x' || op < OP_EQ || op > OP_GEI,
       "compares a rounded value", a);
    REG(TY_FLT, q) = ckopnd(K, S, t, TY_INT, p) | 1;
  }
  else if (IS("t2_ftoi")) {
    x = (ckopnd(K, S, t, TY_FLT, p) & ~(Val)3) | 2;
    RES(TY_INT, q, x);
  }
  else if (IS("t2_isk_")) {
    S->same = ckopnd(K, S, t, TY_INT, p);
    S->sameas = vint((lua_Integer)R->pool[t->kc]); S->samepc = K->pc;
  }
  else if (IS("t2_idivchk")) ckopnd(K, S, t, TY_INT, p);
  else if (IS("t2_room_"))
    know(K, S, V_ROOM, 0, LAY(layoutof(R, (uint32_t)(t->a / sizeof(StackValue)) -
                                          LUA_MINSTACK, R, LY_ROOM + nm[8] - '1')));
  else if (IS("tr_ccalls"))
    know(K, S, V_ROOM, 0, LAYOF(R, LY_CCALLS));
  else if (IS("t2_fcall")) {  /* of F7 and F6; it leaves F7 and those below k */
    x = S->reg[RF0 + 7]; y = nm[8] != '1' ? S->reg[RF0 + 6] : 0;
    ck(vtype(S, x) == TY_FLT && (!y || vtype(S, y) == TY_FLT), "operand", 7);
    ck(nm[8] != 'p' || ckdivisor("t2_fop_mul", &R->pool[t->kc]) == y,
       "another divisor", 6);
    y = CKSAME(K, S, y);
    memset(&S->reg[RF0 + atoi(p)], 0, (size_t)(8 - atoi(p)) * sizeof(Val));
    if (op == OP_CALL) {
      s = builtin(R, K->pc, 0);
      ck((uintptr_t)builtins[s].f == t->pc0, "another function", s);
      x = vop(s, x, y);
    }
    else {
      s = ISMOD(op) ? '%' : 'p';
      ck((uintptr_t)(s == 'p' ? FN(fpow) : FN(luaJ_h_nummod)) == t->pc0,
         "another function", s);
      x = ckarith(R, s, x, y);
    }
    S->reg[RF0 + 7] = know(K, S, x, TY_FLT, 0);
  }
  else if (IS("t2_icmp") || IS("t2_fcmp")) {
    S->is = J->is = 3;
    x = ckopnd(K, S, t, l, q) & ~(Val)3;  /* (t2_fcmpi: with an integer) */
    y = ckopnd(K, S, t, nm[7] == 'i' ? TY_INT : l, p) & ~(Val)3;
    s = (op == OP_GTI || op == OP_GEI || (op == OP_FORPREP && stepone(R, K->pc) < 0));
    if (op == OP_CALL) {  /* ('lowtwomm') */
      s = builtin(R, K->pc, 0);
      ck((s == MO_MIN || s == MO_MAX) && strstr(nm, "lt_") != NULL,
         "another function", a);
      rb = (strstr(nm, "_nlt_") != NULL);  /* (which jumps to the first one) */
      S->L[1][a] = B[a + 1 + rb]; J->L[2][a] = B[a + 2 - rb];
      a++; b = a + 1; s = (s == MO_MIN);
    }
    e[s] = B[a] & ~(Val)3;
    e[!s] = (op == OP_FORPREP ? B[a + 1] :
             op == OP_EQ || op == OP_LT || op == OP_LE || op == OP_CALL ? B[b] : op == OP_EQK
             ? vk(&KT(R, K->pc)[b]) : vint(GETARG_sB(i))) & ~(Val)3;
    ck((x == e[0] && y == e[1]) || (strstr(nm, "eq_") != NULL && x == e[1] &&
        y == e[0]), "compares other values", a);
    if (op == OP_FORPREP) ck(IS("t2_icmp_nle"), "other loop", a);
  }
  else if (IS("t2_forloopm")) {
    int m = *p == 'm';
    ck(S->mem[ra] == B[a] && S->mem[rb] == B[a + 1] &&
       (m ? S->mem[rb + 1] : ckopnd(K, S, t, TY_INT, p)) == B[a + 2] &&
       vtype(S, B[a]) == TY_INT && vtype(S, B[a + 1]) == TY_INT &&
       vtype(S, B[a + 2]) == TY_INT, "loop", a);
    J->mem[a] = know(K, S, S->L[2][a], TY_INT, 0);
    *(m ? &J->mem[a + 2] : &J->reg[atoi(p)]) = know(K, S, S->L[2][a + 2], TY_INT, 0);
  }
  else if (IS("t2_forloop")) {
    ck(ckopnd(K, S, t, TY_INT, q) == B[a] && S->mem[rb] == B[a + 1] &&
       ckopnd(K, S, t, TY_INT, p) == B[a + 2] &&
       vtype(S, B[a + 1]) == TY_INT, "loop", a);
    J->reg[atoi(q)] = know(K, S, S->L[2][a], TY_INT, 0);
    know(K, S, B[a + 1], TY_INT, 0); know(K, S, B[a + 2], TY_INT, 0);
    J->reg[atoi(p)] = know(K, S, S->L[2][a + 2], TY_INT, 0);
  }
  else if (IS("t2_movemem")) {
    ck(nm[10] == '\0' || vtype(S, S->mem[rb]) == ckty(nm[11]), "type not known", rb);
    S->mem[ra] = S->mem[rb];
  }
  else if (IS("tr_nil")) S->mem[ra] = V_NIL;
  else if (IS("tr_real")) ckreal(K, S, t, ra);
  else if (IS("tr_setk")) {
    const TValue *v = (const TValue *)(uintptr_t)t->pc0;
    S->mem[ra] = vconst(v);
    if (!ttisnil(v)) know(K, S, S->mem[ra], 0, FNNOTNIL);
    if (ttisshrstring(v)) know(K, S, S->mem[ra], 0, LAYOF(gcvalue(v), LY_IS));
  }
  else if (IS("tr_notnil")) know(K, S, S->mem[ra], 0, FNNOTNIL);
  else if (IS("tr_mtok")) know(K, S, S->mem[ra], 0, cknomt(R));
  else if (IS("tr_nonew")) know(K, S, S->mem[ra], 0, cknonew(R));
  else if (IS("tr_setmt")) {
    ck(ra == a && builtin(R, K->pc, 0) == MO_SETMT, "another function", ra);
    ck(S->mem[a + 1] == B[a + 1] && S->mem[a + 2] == B[a + 2], "operand", a);
    ckbicall(K, S, MO_SETMT); S->setmt = 1;
    S->mem[a] = S->L[1][a]; cknolayouts(K, S, 0);
  }
  else if (IS("tr_typeis")) {
    ck(S->mem[ra] == B[a + 1] && (int)t->a +
       (t->ko == 0x3f ? ISMTYPE : 0) == typesite(R, K->pc) - 1, "type", ra);
    S->is = nm[9] == 'n' ? 2 : 1; J->is = 3 - S->is;
  }
  else if (IS("tr_oper")) ckop(K, S, t, ra, rb, nm[7] == 'v');
  else if (IS("tr_same")) {
    ck(op == OP_EQ && R->inl[K->pc] && S->mem[ra] == B[a] &&
       S->mem[rb] == B[GETARG_B(i)], "another '=='", ra);
    know(K, S, B[a], TY_TAB, 0); know(K, S, B[GETARG_B(i)], TY_TAB, 0);
    know(K, J, B[a], TY_TAB, 0); know(K, J, B[GETARG_B(i)], TY_TAB, 0);
    S->num = 1;
  }
  else if (IS("tr_isnum") || IS("tr_nummt")) {
    ck(R->inl[K->pc] > 0, "no operator", 0);
    x = R->ctx[R->inl[K->pc]].second ? B[OPER1(i)] : 0;  /* (or a constant) */
    ck(nm[3] == 'i' ? S->mem[ra] == x : !x || vtype(S, x) == TY_INT ||
       vtype(S, x) == TY_FLT, "number", OPER1(i));
    S->num = 1;
  }
  else if (IS("tr_settop")) S->top = (int)(t->ra / sizeof(StackValue));
  else if (IS("tr_mmindex")) {  /* (and tr_mmindexk) */
    CKROOM();
    ck(R->inl[K->pc] && ra == R->ctx[R->inl[K->pc]].off - 1, "frame", ra);
    ck(S->mem[rb] == B[MMOBJ(i)], "object", rb);
    if (MMREGK(i))
      ck(S->mem[t->pc1 / sizeof(StackValue)] == B[MMKEY(i)], "key", rb);
    know(K, S, B[MMOBJ(i)], TY_TAB, 0);
    S->mem[ra] = S->L[1][ra]; S->mem[ra + 2] = S->L[1][ra + 2];
    if (!MMREGK(i))
      know(K, S, S->mem[ra + 2], 0, LAYOF(gcvalue(MMKT(R, K->pc)), LY_IS));
  }
  else if (IS("t2_step")) {
    b = (int)(t->ra / sizeof(StackValue));
    ck(R->pool[t->kc] == (uint64_t)-(lua_Integer)GETARG_sC(R->code[R->cget - 2]),
       "step", b);
    know(K, S, S->mem[b], 0, FNSTEP);
  }
  else if (IS("t2_chk") && nm[7] == '\0')
    know(K, S, S->mem[ra], ckty(nm[6]), 0);
  else if (IS("t2_num")) {
    S->way = S->mem[ra];
    S->wayf = nm[7] == '7'; S->ways = ra;
    S->asks = ISWAY(op) || op == OP_CALL;  /* (else what the instruction loaded) */
  }
  else if (IS("t2_ldn")) S->reg[RF0 + 7] = S->mem[ra] | 1;
  else if (IS("t2_ld") || IS("t2_lm")) {
    l = ckty(nm[5]);  /* (ld: tests the type, lm: knows it) */
    if (nm[4] == 'd') know(K, S, S->mem[ra], l, 0);
    ck(vtype(S, S->mem[ra]) == l, "type not known", ra);
    REG(l, p) = S->mem[ra];
  }
  else if (IS("t2_sts"))
    S->mem[ra] = know(K, S, ckoff(*p == 'm' ? S->mem[rb] :
                 ckopnd(K, S, t, TY_INT, p), t->ko), TY_INT, 0);
  else if (IS("t2_st") || IS("t2_smi")) {
    ck(nm[4] == 't' || vtype(S, S->mem[ra]) == TY_INT, "tag not there", ra);
    S->mem[ra] = ckopnd(K, S, t, ckty(nm[5]), p);
  }
  else if (IS("tm_getup")) {
    l = ckty(nm[8]); S->out[up] = 1;
    RES(l, p, S->mem[up]);
  }
  else if (IS("tm_setup")) {
    ck(ckopnd(K, S, t, ckty(nm[8]), p) == B[a], "stores another value", a);
    for (s = R->nr; s < ROOM(R); s++) S->mem[s] = S->L[1][s];
    S->out[R->nr + b] = 1;  /* (tested) */
    cknomm(K, S);
  }
  else if (IS("tr_upok")) S->out[up] |= (nm[7] == '\0' && t->uvb != 0);
  else if (IS("tr_upself")) {
    S->out[up] = 1;
    know(K, S, S->mem[up], 0, LAYOF(R->p, 0));
    know(K, S, S->mem[up], 0, LAYOF(R->p, LY_SELF));
  }
  else if (IS("tr_movup") || IS("tr_chkfnu") || IS("t2_chkfnu")) {
    ck(S->out[up] || !R->alias, "upvalue may be a slot", up);
    ck(S->room || nm[3] == 'm' || nm[1] == '2', "room not checked", up);
    if (nm[3] == 'm') S->mem[ra] = S->mem[up];
    else know(K, S, S->mem[up], 0, ckfn(R, t));
  }
  else if (IS("tr_room")) {
    for (s = 1; s < R->nctx; s++)
      ck((nm[7] != 's' && nm[7] != 'n') || R->ctx[s].p == R->p, "Protos not checked", s);
    ck(t->pc1 == (uintptr_t)&R->r->entry, "Protos not checked", 0);
    ck(nm[7] != 'n' || knownfn(S, V_ROOM, LAYOF(NULL, LY_CI)), "no CallInfo checked", 0);
    for (s = 1; s < R->nctx; s++)
      ck(!(R->ctx[s].mm || R->ctx[s].pcall) || nm[7] == 'c', "C calls not checked", s);
    S->room = 1;
  }
  else if (IS("tr_isfn")) {  /* (jumps to the code of one of several) */
    int n = t->target.v, in = R->inl[K->pc];
    if (t->target.kind == K_STUB) n = R->stubs[n].node;
    CKROOM();
    ck(S->mem[ra] == B[a], "function", ra);
    for (; in != 0 && R->ctx[in].p != (Proto *)(uintptr_t)t->pc0; )
      in = R->ctx[in].alt;
    if (in != 0 && R->ctx[in].nups) {  /* its upvalues first, then a jump */
      if (!IS_(&R->items[n], "t2_jmp")) n += R->ctx[in].nups;  /* (or known) */
      for (; IS_(&R->items[n], "tr_force") ||
             IS_(&R->items[n], "tr_chkup"); ) n++;
      n = R->items[n].target.kind == K_STUB
            ? R->stubs[R->items[n].target.v].node : R->items[n].target.v;
    }
    ck(in != 0 && n >= 0 && R->nodes[n].pc == R->ctx[in].start,
       "another function", n);
  }
  else if (IS("tr_chkup")) {  /* (the last one of a function makes the fact) */
    int in = R->inl[K->pc];
    x = ckcallee(K, S, in);
    ck(S->mem[ra] == x, "upvalue", ra);
    for (; in != 0; in = R->ctx[in].alt) {
      const Ctx *c = &R->ctx[in];
      const Item *u = t;
      for (s = c->nups; s > 0 && IS_(u, "tr_chkup") &&
           c->ups[s - 1].b == (int)u->a &&
           c->ups[s - 1].slot == (int)(u->rb / sizeof(StackValue)); s--)
        do u--; while (IS_(u, "tr_force"));
      if (s == 0 && c->nups) know(K, S, x, 0, ckups(K, in));
    }
  }
  else if (IS("tr_chkfn")) {
    CKROOM();
    know(K, S, S->mem[ra], 0, ckfn(R, t));
  }
  else if (IS("tr_chkcl") && CKMMFN(R, K->pc, ra)) {
    ck(S->mem[ra] == S->L[1][ra], "metamethod", ra);
    ckiscl(K, S, t, S->mem[ra]);
    know(K, S, B[MMOBJ(i)], 0, ckmmfn(K, t));
  }
  else if (IS("tr_chkcl") && op == OP_GETTABLE) {
    const Layout *ly = ckhas(K, S, B[b], LY_FROM);
    ck(ly != NULL && S->mem[ra] == S->L[1][a], "table of functions", ra);
    ckiscl(K, S, t, S->mem[ra]);
    if (ly) know(K, S, V_ROOM, 0, ckget(K, S, t, GETARG_C(i), ly->nc, ly->key));
  }
  else if (IS("tr_chkcl")) {
    ck(ckselfpc(K) >= 0 && S->mem[ra] == S->L[1][a], "method", ra);
    know(K, S, S->mem[ra], 0, ckfn(R, t));
    know(K, S, S->L[1][a + 1], 0, ckmethod(K, t));
  }
  else if (IS("tr_objof") || IS("tr_leadsto")) {
    int j, of = nm[3] == 'o';  /* (its fact: the object's metatable) */
    x = !gv ? B[b] : up ? B[up] : S->mem[ra];
    ck(op == OP_SELF && (gv || S->mem[ra] == B[b]), "object", ra);
    ck(t->pc0 == SELFKEY, "another key", ra);
    if (of) { know(K, S, x, TY_TAB, 0); know(K, S, x, 0, (uintptr_t)t->pc1); }
    for (j = 0; !of && j < R->nlayout; j++) {
      const Layout *ly = &R->layout[j];
      if (ly->ty == LY_CLASS && ly->nc == 0 && ly->key == (void *)(uintptr_t)t->pc0 &&
          ly->cl == (void *)(uintptr_t)t->pc1 &&
          knownfn(S, x, (uintptr_t)ly->key2)) {
        know(K, S, V_ROOM, 0, LAY(j));
        if (gv) know(K, S, x, 0, ckmethod(K, t));
      }
    }
  }
  else if (IS("tr_isstr")) {
    ck((op == OP_SELF && S->mem[ra] == B[b]) ||
       (op == OP_CALL && S->mem[ra] == B[a + 1]), "string", ra);
    know(K, S, S->mem[ra], 0, FNSTR);
  }
  else if (IS("tr_isshr")) {
    ck(op == OP_EQK && S->mem[ra] == B[a], "string", ra);
    know(K, S, S->mem[ra], 0, LAYOF(R, 0));
  }
  else if (IS("tr_eqshr")) {
    ck(op == OP_EQK && S->mem[ra] == B[a] && knownfn(S, S->mem[ra], LAYOF(R, 0)) &&
       t->pc0 == (uint64_t)(uintptr_t)tsvalue(&KT(R, K->pc)[b]), "string", ra);
    S->is = 1; J->is = 2;
  }
  else if (IS("tr_strlib")) {
    ck(op == OP_SELF && t->pc0 == SELFKEY, "another key", ra);
    know(K, S, V_ROOM, 0, ckstrlib(R, t->pc0, t->pc1));
  }
  else if (IS("t2_sbyte")) {
    ck(op == OP_CALL && S->mem[rb] == B[a + 1] && knownfn(S, B[a + 1], FNSTR),
       "string", rb);
    x = ckopnd(K, S, t, TY_INT, p);
    ck(x == B[a + 2], "position", a);
    RES(TY_INT, q, vop(MO_BYTE, B[a + 1], x));
  }
  else if (IS("tr_schar")) {
    ck(op == OP_CALL && ra == a && S->mem[rb] == B[a + 1] &&
       knownfn(S, B[a + 1], FNSTR), "string", rb);
    x = ckopnd(K, S, t, TY_INT, p);
    ck(x == B[a + 2] && x == B[a + 3], "position", a);
    S->mem[a] = vop(MO_SUB, B[a + 1], VSUB(x, x));
  }
  else if (IS("tm_sub")) {
    ck(op == OP_CALL && ra == a && S->mem[t->a / SLOTS(1)] == B[a + 1] &&
       knownfn(S, B[a + 1], FNSTR), "string", ra);
    x = S->reg[ISCR]; y = t->pc0 ? 0 : S->mem[rb];
    ck(x == B[a + 2] && vtype(S, x) == TY_INT && (t->pc0 != 0) == (GETARG_B(i) == 3) &&
       (t->pc0 || (y == B[a + 3] && vtype(S, y) == TY_INT)), "position", a);
    memset(&S->reg[RF0 + atoi(p)], 0, (size_t)(8 - atoi(p)) * sizeof(Val));
    S->mem[a] = vop(MO_SUB, B[a + 1], VSUB(x, y));
    S->reg[ISCR] = V_STALE;
  }
  else if (IS("tr_setfn") && op == OP_SELF) {  /* of a string */
    ck(ra == a && knownfn(S, B[b], FNSTR) && knownfn(S, V_ROOM,
         ckstrlib(R, SELFKEY, t->pc0)), "method not checked", ra);
    know(K, S, S->L[1][a], 0, ckfn(R, t));
    know(K, S, S->L[1][a], 0, (uintptr_t)t->pc0);
  }
  else if (IS("tr_setcl") && CKMMFN(R, K->pc, ra)) {
    ck(knownfn(S, B[MMOBJ(i)], ckmmfn(K, t)), "metamethod not checked", ra);
    S->L[1][ra + 2] = vconst(MMKT(R, K->pc));
    if (knownfn(S, B[ra], (uintptr_t)t->pc0)) S->L[1][ra] = B[ra];  /* (as before) */
    ckiscl(K, S, t, S->L[1][ra]);
  }
  else if (IS("tr_setcl") && op == OP_GETUPVAL) {
    const Layout *ly = ckhas(K, S, B[CT(R, K->pc)->off - 1], LY_IS);
    const Instruction j = R->code[K->pc + 1];
    ck(ly != NULL && ra == a && GET_OPCODE(j) == OP_GETTABLE && GETARG_A(j) == a &&
       GETARG_B(j) == a && GETARG_C(j) != a, "table of functions", ra);
    ck(ly && knownfn(S, V_ROOM, ckget(K, S, t, GETARG_C(j), (uint32_t)b, ly->key)),
       "function not checked", ra);
    S->two = 1;
    ckiscl(K, S, t, S->L[1][ra]);
  }
  else if (IS("tr_setcl") && op == OP_SELF && ckvt(R, B[b]) >= 0) {
    ck(ra == a && ckleads(K, S, (void *)(uintptr_t)t->pc0), "method not checked", b);
    ckiscl(K, S, t, S->L[1][a]);
  }
  else if (IS("tr_setcl") && R->inl[K->pc] && op != OP_SELF) {  /* an operator */
    ck(S->room && ra == R->ctx[R->inl[K->pc]].off - 1 &&
       ckleads(K, S, (void *)(uintptr_t)t->pc0), "operator not checked", ra);
    ckiscl(K, S, t, S->L[1][ra]);
  }
  else if (IS("tr_hasmt") || IS("tr_ismt") || IS("tr_mtleads")) {
    const void *key, *mt = (void *)(uintptr_t)(nm[3] == 'm' ? R->pool[t->kc + 2] : t->pc1);
    int ty, obj = ckmmobj(K, &key);
    x = ckmeta(K, B, obj, &ty);
    ck(S->mem[ra] == x, "metatable", ra);
    if (nm[3] != 'm') {
      ck((nm[3] == 'h') == (ty == LY_OF), "another check of a metatable", ra);
      if (ty == LY_OF) know(K, S, x, TY_TAB, 0);
      know(K, S, x, 0, LAYOF(mt, ty));
    }
    else {
      ck((void *)(uintptr_t)t->pc0 == key && (nm[10] == '1') == (op == OP_SELF),
         "another key", ra);
      ck(knownfn(S, x, LAYOF(mt, ty)), "metatable not checked", ra);
      know(K, S, V_ROOM, 0, LAY(layoutcl(R, op != OP_SELF, key, mt, LY_CLASS,
                                         (const LClosure *)(uintptr_t)t->pc1)));
    }
  }
  else if (IS("tr_setcl")) {
    int j;
    s = R->inl[K->pc];
    ck(op == OP_SELF, "method", ra);
    for (j = 0; j < R->nlayout; j++) {  /* its class leads to the method */
      const Layout *ly = &R->layout[j];
      if (ly->ty == LY_CLASS && ly->nc == 0 && ly->key == gcvalue(&KT(R, K->pc)[GETARG_C(i)]) &&
          ly->cl == (void *)(uintptr_t)t->pc0 &&
          knownfn(S, B[b], (uintptr_t)ly->key2) &&
          knownfn(S, V_ROOM, LAY(j)))
        know(K, S, B[b], 0, ckmethod(K, t));
    }
    for (j = 0; j < S->nf; j++)  /* (it held for this name only) */
      if (S->f[j].v == B[b] && S->f[j].fn > FNLAYOUT + MAXFACTS &&
          !(S->f[j].fn & CKITEM)) S->f[j].fn = 0;
    ck(knownfn(S, B[b], ckmethod(K, t)), "method not checked", b);
    ck(ra == a, "method", ra);
    if (s) {  /* the function does not run: its slots keep what they have, and
                 so does what is known by them */
      s = R->ctx[s].off - 1;
      S->skip = 1; S->L[1][a] = vnew(K->pc, a);
      memcpy(&S->L[1][s], &S->L[0][s], 3 * sizeof(Val));
      for (j = NARR; j < R->narr; j++)
        if (R->arrof[j] >= s && R->arrof[j] < s + 3)
          S->L[1][ARRS(R) + j] = S->L[0][ARRS(R) + j];
    }
    ckiscl(K, S, t, S->L[1][a]);
  }
  else if (IS("t2_chkfn")) {
    know(K, S, S->mem[ra], 0, ckfn(R, t));
    if (op == OP_GETTABUP) {
      ck(S->mem[ra] == S->L[1][a], "global", ra);
      know(K, S, B[ckglobslot(K)], 0, ckglob(K, t));
    }
  }
  else if (IS("tm_bglobal")) {
    s = ckglobslot(K);
    ck(S->mem[rb] == B[s], "closure", s);
    ck(up - R->nr == GETARG_B(i) && (void *)(uintptr_t)t->pc0 ==
       fieldkey(CT(R, K->pc)->p, i), "another global", up);
    ck(CKBN(t, 0) == BARE(bakedsite(R, K->pc)), "another node", a);
    S->mem[ra] = S->L[1][a];
  }
  else if (IS("tm_blib")) {  /* one lookup, or two at once ('fuselib') */
    const Proto *f = CT(R, K->pc)->p;
    const uint64_t *k = &R->pool[t->kc];
    int one = nm[7] == 'f' || nm[7] == 'g', in = nm[7] == 'c' || nm[7] == 'g';
    if (nm[7] == 'e') ra = a;  /* (no slot) */
    s = ckglobslot(K);
    ck(op == OP_GETTABUP && one == !R->open[K->pc] && ra == a, "how many lookups", a);
    ck(in == (R->ctxof[K->pc] > 0), "whose upvalue", s);
    ck(!in || S->mem[rb] == B[s], "closure", s);
    ck(up - R->nr == GETARG_B(i) && k[0] == (uintptr_t)fieldkey(f, i) &&
       (one || k[1] == (uintptr_t)fieldkey(f, R->code[K->pc + 1])), "another global", up);
    ck(CKBN(t, 0) == BARE(bakedsite(R, K->pc)) &&
       (one || CKBN(t, 1) == BARE(bakedsite(R, K->pc + 1))), "another node", a);
    if (!in) S->out[up] = 1;
    know(K, S, B[s], 0, ckglob(K, t));
    if (nm[7] != 'e') know(K, S, S->mem[ra] = S->L[1][a], 0, ckfn(R, t));
  }
  else if (IS("tr_nomt"))
    ck(R->ipair[K->pc] == 2 && op == OP_CALL && S->mem[ra] == B[a + 1], "table", ra);
  else if (IS("tr_setfn") && op == OP_CALL) {  /* of ipairs */
    int next = R->ipair[K->pc] == 2;
    ck(R->ipair[K->pc] && ra == a && t->pc0 ==
       (next ? (uintptr_t)luaJ_next : (uintptr_t)luaJ_ipairsaux), "iterator", ra);
    ckisfn(B[a], next ? luaJ_pairs : luaJ_ipairs, a);
    ckbiroom(K, S, GETARG_A(i) + GETARG_B(i));
    know(K, S, S->L[1][a], 0, ckfn(R, t));
    know(K, S, S->L[1][a], 0, (uintptr_t)t->pc0);
  }
  else if (IS("tm_ipnext")) {
    int ty = ckty(nm[9]);
    p = nm + (nm[9] == '_' ? 10 : 13);
    ck(R->ipair[K->pc] == 1 && ra == a + 3, "no ipairs", ra);
    ck(ckopnd(K, S, t, TY_INT, p) == B[a + 3] &&
       (nm[9] == '_' ? S->mem[rb] : ckopnd(K, S, t, TY_TAB, p + 2)) == B[a + 1],
       "index or table", rb);
    ckiter(K, S, luaJ_ipairsaux);
    J->mem[a + 3] = J->mem[a + 4] = V_NIL;
    if (nm[9] == 'm') S->mem[a + 4] = S->L[1][a + 4];
    else if (ty)
      S->reg[ty == TY_FLT ? RF0 + 7 : ISCR] = know(K, S, S->L[1][a + 4], ty, 0);
  }
  else if (IS("tm_pnext")) {
    ck(R->ipair[K->pc] == 2 && ra == a + 3 && S->mem[ra] == B[ra] &&
       S->mem[rb] == B[a + 1], "key or table", ra);
    ckiter(K, S, luaJ_next);
    for (s = a + 3; s <= a + 4; s++) {
      S->mem[s] = S->L[1][s]; J->mem[s] = V_NIL;
    }
  }
  else if (IS("tr_mixm")) {
    ck(ra == a && builtin(R, K->pc, 0) == (nm[7] == 'i' ? MO_MIN : MO_MAX),
       "another function", ra);
    S->mix = 1; ckbuiltin(K, S);
    x = (Val)(a + GETARG_B(R->code[K->pc]));
    ck(rb == (int)x, "number of operands", a);
    for (s = a + 1; s < (int)x; s++) ck(S->mem[s] == B[s], "operand", s);
    S->mem[a] = S->L[1][a];
    if (s < R->nr) S->mem[s] = S->L[1][s];
  }
  else if (IS("tr_noclose")) ck(op == OP_CLOSE && ra == a, "closes", ra);
  else if (IS("tr_setfn") && op == OP_GETUPVAL) {  /* of an inlined closure */
    ck(ra == a && knownfn(S, S->L[1][a], ckfn(R, t)), "function not checked", ra);
    know(K, S, S->L[1][a], 0, (uintptr_t)t->pc0);
  }
  else if (IS("tr_setfn")) {
    ck(knownfn(S, B[ckglobslot(K)], ckglob(K, t)), "global not checked", b);
    ck(ra == a, "global", ra);
    know(K, S, S->L[1][a], 0, ckfn(R, t));
    know(K, S, S->L[1][a], 0, (uintptr_t)t->pc0);
  }
  else if (IS("tr_true")) know(K, S, S->mem[ra], 0, FNTRUE);
  else if (IS("t2_setup")) {
    s = CT(R, K->pc)->off - 1; l = ckty(nm[8]);
    ck(S->mem[rb] == B[s] && t->uvb == UPVOFF(b), "closure", s);
    ck((l ? ckopnd(K, S, t, l, p) : S->mem[ra]) == B[a], "stores another value", a);
    for (s = R->nr; s < ROOM(R); s++) S->mem[s] = S->L[1][s];
    cknomm(K, S);
  }
  else if (IS("t2_ufn_c")) {
    const Layout *ly = ckhas(K, S, B[s = CT(R, K->pc)->off - 1], LY_IS);
    ck(S->mem[rb] == B[s] && t->uvb == UPVOFF(b), "closure", s);
    know(K, S, S->L[1][a], 0, ckfn(R, t));
    if (ly) know(K, S, S->L[1][a], 0, LAY(layoutof(R, (uint32_t)b, ly->key, LY_FROM)));
  }
  else if (IS("t2_up")) {  /* the upvalue of an inlined closure */
    s = CT(R, K->pc)->off - 1; l = ckty(nm[5]);
    ck(S->mem[rb] == B[s], "closure", s);
    if (op == OP_GETUPVAL) {
      const Layout *ly = ckhas(K, S, B[s], LY_IS);
      ck(t->uvb == UPVOFF(b), "another upvalue", b);
      if (ly) know(K, S, S->L[1][a], 0,
                  LAY(layoutof(R, (uint32_t)b, ly->key, LY_FROM)));
    }
    if (nm[5] == 'm') S->mem[ra] = S->L[1][a];
    else if (nm[5] == 't') {
      ck(t->uvb == UPVOFF(SETSFIELD(i) ? a : b), "another upvalue", b);
      RES(l, p, op == OP_GETUPVAL ? S->L[1][a] : B[cktabof(K, S)]);
    }
    else if (l) RES(l, p, S->L[1][a]);
  }
  else if (IS("tm_lid_"))
    know(K, S, ckopnd(K, S, t, TY_TAB, p), 0, LAY(layoutof(R, t->a, NULL, LY_LID)));
  else if (IS("tm_bk") || IS("tm_blc") || IS("tm_blk") || IS("tm_blq")) {
    x = ckopnd(K, S, t, TY_TAB, p);
    s = cknode(K, S, t, x);
    ck(s >= (nm[5] == 'c' ? 0 : nm[5] == 'k' ? 1 : 3), "size or key not checked", b);
    know(K, S, x, 0, cklayout(K, t, ckty(nm[6])));
    if (nm[4] == 'l') {  /* and loads the field */
      ck(op != OP_GETTABLE || knownfn(S, B[GETARG_C(i)], LAYOF(t->pc0, LY_IS)),
         "key not known", b);
      ck(x == B[cktabof(K, S)], "table", b);
      l = ckty(nm[6]);
      RES(l, q, S->L[1][a]);
    }
  }
  else if (IS("tm_newt_")) {  /* (it leaves the floats below k) */
    memset(&S->reg[RF0 + atoi(p)], 0, (size_t)(8 - atoi(p)) * sizeof(Val));
    ck(t->pc1 == (uint64_t)(uintptr_t)tplof(R, K->pc), "template", a);
    S->reg[ISCR] = know(K, S, S->L[1][a], TY_TAB, LAYOF(tplof(R, K->pc), LY_TPL));
  }
  else if (IS("tm_len_")) {
    ck(vtype(S, S->reg[ISCR]) == TY_TAB, "not a table", GETARG_B(i));
    memset(&S->reg[RF0 + atoi(p)], 0, (size_t)(8 - atoi(p)) * sizeof(Val));
    S->reg[ISCR] = know(K, S, S->L[1][a], TY_INT, 0);
  }
  else if (IS("tm_nset")) {  /* a field of the copy of a template */
    const JitTpl *tpl = tplof(R, K->pc);
    const TValue *key = &KT(R, K->pc)[b];
    int c = getarg(i, POS_C, SIZE_C), ty = ckty(nm[7]);
    ck(op == OP_SETFIELD && ckopnd(K, S, t, TY_TAB, p) == B[a], "table", a);
    ck(knownfn(S, B[a], LAYOF(tpl, LY_TPL)),
       "not a new table", a);
    ck((const char *)tpl->t.node + t->bn[0].off == (const char *)
       luaH_Hgetshortstr((Table *)(uintptr_t)&tpl->t, tsvalue(key)), "node", b);
    ck((nm[7] == 'k') == GETARG_k(i), "constant", c);
    if (nm[7] == 'k') ty = tagtype(&KT(R, K->pc)[c]);
    else {
      ck((ty ? ckopnd(K, S, t, ty, q) : S->mem[c]) == B[c], "value", c);
      if (!ty) ty = vtype(S, B[c]);
    }
    if (ty) know(K, S, B[a], 0, cklayout(K, t, ty));
  }
  else if (IS("tm_rchk_")) {  /* the loop with its count, step and index here */
    const Layout *ly = &R->layout[t->bn[0].off];
    ck(ckoff(ckopnd(K, S, t, TY_INT, p), t->ko) == ckindex(B, ly) &&
       (int)(ly->nc & 0xff) == ra && ly->ty == LY_FLOATS && S->mem[ra] == B[ra] &&
       S->mem[ra + 1] == B[ra + 1], "loop", ra);
    ck(vtype(S, S->mem[rb]) == TY_TAB, "no table", rb);
    know(K, S, S->mem[rb], 0, cklay(R, (int)t->bn[0].off, B));
  }
  else if (IS("tm_arr_")) {
    ck(vtype(S, S->mem[rb]) == TY_TAB, "no table", rb);
    REG(TY_INT, p) = ckarr(S->mem[rb]);
  }
  else if (t->t1pc >= 0 || op == OP_TFORCALL || IS("tm_rget") || IS("tm_rset") || IS("tm_xget") ||
           IS("tm_xset") || IS("tm_natm")) cktab(K, S, J, t, nm + 3);
  else ckfail(K, "unknown stencil", 0);
}
static void ckitem (Ck *K, CkSt *S, CkSt *J) {
  const char *nm = luaJ_stencilname(K->R->items[K->it].st);
  {
    const Item *t = &K->R->items[K->it];
    int pc = K->pc;
    if (ISGIVEN(K->R, t)) K->pc = K->R->exits[t->x0.v].gpc;
    ckitem1(K, S, J);
    K->pc = pc;
  }
  if (K->R->items[K->it].t1pc >= 0) S->store = 0;
  if (IS("t2_fcall") || IS("tm_LEN") || IS("tm_CALL"))  /* (calls) */
    S->reg[ISCR] = V_STALE;
  memcpy(J->f, S->f, sizeof(S->f)); J->nf = S->nf; J->dead = S->dead;
  if (S->way) {  /* the one goes on, the other one jumps */
    S->reg[S->wayf ? RF0 + 7 : ISCR] = know(K, S, S->way, TY_INT + S->wayf, 0);
    J->mem[S->ways] = know(K, J, S->way, TY_FLT - S->wayf, 0);
    S->way = J->way = 0;
    if ((J->asks = S->asks) != 0) J->w = 0;  /* (nothing ran) */
  }
}

/* follow the items from 'it' on, to all their ends */
static void ckwalk (Ck *K, const CkSt *S0, int it) {
  TR *R = K->R;
  CkSt S, J, P;
  int first = it, k;
  S = *S0;
  for (;; it++) {
    Item *t = &R->items[it];
    const JitStencil *st = luaJ_stencil(t->st);
    const char *nm = luaJ_stencilname(t->st);
    int jmp = IS_(t, "t2_jmp") || IS_(t, "t2_pollj") || IS_(t, "tr_deopt");
    int on = 0;
    unsigned seen = 0;
    /* (the scratch register: within one instruction, and lost by a jump) */
    if (it == first || t->srcpc != R->items[it - 1].srcpc) S.reg[ISCR] = V_STALE;
    K->it = it;
    if (t->role == 0 && (it > first || (t->srcpc != K->pc &&
        !(t->srcpc == K->pc + 2 && R->open[K->pc] &&  /* ('lowdivfl') */
          assertat(R, K->pc) == K->pc))))
      for (k = 0; k < R->nnodes; k++)
        if (R->nodes[k].reach && R->nodes[k].item == it && k != K->n) {
          TNode *N = K->n < 0 ? NULL : &R->nodes[K->n];
          k = N ? N->succ[N->nsucc - 1] : 0;  /* (the fall-through) */
          ck(R->nodes[k].item == it, "falls into another node", k);
          cknext(K, &S, k);
          ckclaims(K, &S, k, S.L[!S.asks], 0); return;
        }
    P = J = S; J.w = 2;
    ckitem(K, &S, &J);
    if (!strcmp(nm, "exit")) { ckleave(K, &S, S.ex, S.L[S.w]); return; }
    for (k = 0; k < st->nrel; k++) {
      int h = jit_strel(st)[k].id, b = h;
      Ref *r = jit_strel(st)[k].target == JIT_T_HOLE ? holeref(t, h) : NULL;
      if (h == JIT_HOLE_FSIZE && jit_strel(st)[k].target == JIT_T_HOLE &&
          jit_strel(st)[k].addend == 8 &&  /* (a tag; 'T2_INFRAME' has 0) */
          nm[0] == 't' && t->t1pc >= 0) {  /* writes the slot at ci->top */
        int s = (int)(t1hole(R, t, h) / sizeof(StackValue));
        if (s < R->nr) {
          P.mem[s] = P.L[0][s] = vnew(K->pc, s + 256);
          S.mem[s] = S.L[1][s] = S.L[2][s] = J.mem[s] = J.L[1][s] = J.L[2][s] =
            vnew(K->pc, 600);
        }
      }
      if (r != NULL) seen |= 1u << b;
    }
    for (k = 0; k < 32; k++) {
      Ref *r = (seen & 1u << k) ? holeref(t, k) : NULL;
      CkSt *N; int d, slow, m;
      if (r == NULL || (k == JIT_HOLE_TARGET && !strcmp(nm, "tr_callself"))) continue;
      slow = r->kind == K_EXIT && r->v >= 0 && (R->exits[r->v].kind >= EX_SLOW ||
             (R->exits[r->v].kind == EX_GUARD && R->exits[r->v].tpc == K->pc &&
              R->exits[r->v].fb != FB_NOHOIST));
      N = jmp ? &S : slow ? &P : k == JIT_HOLE_X0 &&
          t->t1pc < 0 && strncmp(nm, "t2_forloop", 10) != 0 ? &P :
          (k == JIT_HOLE_TARGET || k == JIT_HOLE_XT || k == JIT_HOLE_X0) ? &J : &S;
      if (N->dead) continue;
      K->it = it;
      d = resolveitem(R, it, *r);
      m = (r->kind == K_NODE) ? r->v : (r->kind == K_STUB) ? R->stubs[r->v].node : -1;
      if (m >= 0 && R->nodes[m].item == d) {  /* (or a stub without code) */
        cknext(K, N, m);
        ckclaims(K, N, m, N->L[N->w ? N->w : !N->asks], 0);
      }
      else if (r->kind == K_ABS) ckleave(K, N, N->ex, N->L[N->w]);
      else if (d == it + 1 && r->kind != K_EXIT &&
               r->kind != K_STUB && N == &S) on = 1;
      else {
        CkSt D = *N;
        if (r->kind == K_EXIT) {
          Exit *x = &R->exits[r->v];
          D.ex = x->tpc; D.leaves = 1;
          if (!D.w && !D.asks && (x->tpc != K->pc || x->fb == FB_NOHOIST ||
                       IS_(t, "t2_poll") || (jmp && IS_(t - 1, "t2_pollj"))))
            D.w = 1;  /* (an empty body) */
        }
        ckwalk(K, &D, d);
      }
    }
    if (!on) return;
  }
}

static void ckregion (TR *R) {
  Ck *K = (Ck *)calloc(1, sizeof(Ck));
  int n, s;
  if (K == NULL) return;
  K->R = R; R->upt = -1;  /* (that of the last node lowered) */
  for (n = R->xn > 0 ? -2 : -1; n < R->nnodes; n++) {  /* (< 0: an entry) */
    CkSt S;
    if (n >= 0 && !R->nodes[n].reach) continue;
    memset(&S, 0, sizeof(S));
    K->n = n; K->pc = R->nodes[n >= 0 ? n : n == -1 ? 0 : R->xn].pc;
    K->it = n >= 0 ? R->nodes[n].item : n == -1 ? 0 : R->xitem;
    if (n < 0) {
      for (s = 0; s < ROOM(R); s++)
        S.mem[s] = S.L[0][s] = S.L[1][s] = S.L[2][s] = vnew(-1, s);
      S.top = cktopat(R, K->pc);  /* (a guard there leads here: the builtin ran
                                     in the older version too, else its call
                                     and what follows were bridges) */
    }
    else {
      ckclaims(K, &S, n, S.L[0], 1);
      if (!S.dead) cksameup(K, &S);
      if (S.dead) continue;  /* one value (a slot's and its upvalue's) with two
                                types: no way leads here ('know') */
      for (s = 0; s < 2; s++) {
        ckstep(K, &S, S.L[0], S.L[s + 1], s); ckhome(K, S.L[s + 1]); ckkept(K, &S, S.L[0], S.L[s + 1], 0);
      }
    }
    ckwalk(K, &S, K->it);
  }
  free(K);
}
