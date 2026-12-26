/*
** $Id: ljit_v_lower.c $
** The region compiler (ljit_v.h): from bytecode to values
** See Copyright Notice in lua.h
*/

#define ljit_v_lower_c

#include "lprefix.h"

#include "lua.h"

#include "ljit.h"

#if defined(LUA_USE_JIT)

#include "ljit_v.h"


#define VL_EQ	3
#define VL_LESS	4
#define VL_TABEQ	5

void vexit (VC *V, int pc, int kind) {
  VBlock *b = &V->bl[V->st.block];
  VR x = vsnap(V, pc, &V->st);
  b->term = VT_EXIT; b->kind = (unsigned char)kind; b->snap = x;
}

/* what a test of 'r' gives: 0, 1, or -1: not known */
int vtruth (const VC *V, VR r) {
  int ty = VI(r)->ty;
  VDECIDED(r);
  return ty == TY_NIL ? 0 : ty == TY_OPT || ty == TY_WAYS ? -1 : ty != TY_BOOL ? 1 : ISK(r) ? (int)KINT(r) : -1;
}

int visnil (const VC *V, VR r) {
  if (r >= VDEAD || (r & VLAZY)) return 0;
  VDECIDED(r);
  return VI(r)->ty == TY_NIL;
}

/* is loop 'l' left on a way to 'pc' of the frame? */
static int vleaves (const VC *V, int l, int pc) {
  const VLoop *L = &V->lp[l];
  return L->f > V->f || (L->f == V->f && L->end < pc);
}

/* the current way goes to 'pc', further on */
void vgoto (VC *V, int pc, int cold) {
  VPend *p;
  VHeld h;
  int s, dead = V->dead;
  pc = vthread(V, pc);
  if (pc < VF->sc->h || pc > VF->sc->e) { vexit(V, pc, EX_T1); return; }
  if (V->f > 0 && vknown(V, pc) && vreturn(V, pc)) {
    V->dead = dead;  /* (the caller may go on with another way) */
    return;
  }
  if (V->npend >= VMAXPEND) { V->R->why = "v:ways"; return; }
  vheld(V, &V->st, pc, &h);
  for (s = V->nl ? 0 : V->nn; s < V->nn; s = VNEXT(s)) {  /* values of loops that it leaves */
    VR r = V->st.s[s];
    if (r == VDEAD || !(r & VLAZY) || !vleaves(V, r & 0xff, pc)) continue;
    V->st.s[s] = h.on[s] ? RDS(s) : VDEAD;
  }
  p = &V->pend[V->npend++];
  p->f = V->f; p->pc = pc; p->cold = cold; p->st = V->st;
}

/* both ways after a comparison; a block that is 0 is never reached */
void vbranch (VC *V, int cond, VR a, VR b, int *yes, int *no) {
  int at = V->st.block, res = -1;
  if (cond == VC_EQ && a == b && VI(a)->ty != TY_FLT) res = 1;
  else if (ISK(a) && ISK(b) && VI(a)->ty != TY_FLT) {
    lua_Integer x = KINT(a), y = KINT(b);
    res = cond == VC_LT ? x < y : cond == VC_LE ? x <= y : x == y;
  }
  *yes = res != 0 ? newblock(V, at) : 0;
  *no = res != 1 ? newblock(V, at) : 0;
  if (res >= 0) { vfall(V, at, res ? *yes : *no); return; }
  append(V, VO_CMP, 0, a, b, 0, cond, at);
  V->bl[at].term = VT_CMP;
  V->bl[at].succ[0] = (VR)*yes; V->bl[at].succ[1] = (VR)*no;
  V->bl[*yes].pred[0] = V->bl[*no].pred[0] = (VR)at;
  V->bl[*yes].np = V->bl[*no].np = 1;
}

VR vmarker (VC *V) { return append(V, VO_NOP, 0, 0, 0, 0, 0, V->st.block); }

/* all values that 'pc' needs go to their slots, at the end of the block of 'q'; 'all':
   objects that no code reads again too, as they are not collected before that */
void vputs (VC *V, VState *q, int pc, int all) {
  VBlock *B = &V->bl[q->block];
  uint64_t set = 0;  /* slots below 64 that have another value now */
  unsigned char on[VFLD];
  int s;
  vlive(V, pc, on);
  for (s = 0; s < V->top; s++)  /* (first: it may leave) */
    if (on[s] && VISOBJ(q->s[s])) vrealin(V, q, q->s[s]);
  for (s = 0; s < V->top; s++) {
    VR r = q->s[s], before = B->last;
    int any = r != VDEAD && !(r & VLAZY) && VI(r)->op == VO_SLOT && VI(r)->ver == 0;
    if (r == 0 || r == VDEAD) continue;
    if (!on[s] && !(all && !(r & VLAZY) && (any || ISPTR(VI(r)->ty)))) continue;
    if (any && VI(r)->k < 64 && !(set >> VI(r)->k & 1) && V->bl[VI(r)->block].era == q->era) {
      if (VI(r)->k == s) continue;
      r = append(V, VO_COPY, 0, 0, 0, 0, s, q->block);
      VI(r)->d = (VR)VI(q->s[s])->k;
      goto stored;
    }
    r = vrd(V, q, s);
    if (vinslot(V, r, s)) continue;
    if (VPAIR(r)) {
      append(V, VO_PUT, 0, VI(r)->a, 0, 0, s, q->block);
      append(V, VO_PUT, 0, VI(r)->b, 0, 0, VPAIR(r) | s, q->block);
    }
    else append(V, VO_PUT, 0, r, 0, 0, s, q->block);
   stored:
    if (s < 64) set |= (uint64_t)1 << s;
    if (B->store == 0) { B->store = before ? VI(before)->next : B->first; B->before = before; B->osnap = q->snap; }
  }
}

/* an era begins in block 'b', at 'pc'; slots of 'set' have new values */
int vera (VC *V, int b, int pc, int call, uint64_t set) {
  VEra *E;
  VState *q = &V->st;
  unsigned char on[VFLD];
  int s;
  VR mk;
  if (b == 0 || V->ne >= VMAXER - 1) return fail(V->R, "v:eras");
  E = &V->er[++V->ne];
  E->up = q->era; E->from = (VR)V->n; E->call = call; E->depth = VF->depth;
  vlive(V, pc, on);
  for (s = 0; s < V->top; s++) {
    E->old[s] = (s >= VF->off && s < VF->off + VSLOTS && (set >> (s - VF->off) & 1)) ?
                VDEAD : q->s[s];
    q->s[s] = on[s] ? 0 : VDEAD;
  }
  for (; s < VFLD; s++) E->old[s] = VDEAD;
  memset(&q->s[VFLD], 0, (VNAMES - VFLD) * sizeof(VR));  /* (no objects) */
  q->era = V->bl[b].era = (VR)V->ne;
  E->block = q->block = (VR)b;
  E->snap = q->snap = V->bl[b].snap = vempty(V, pc);
  if (q->open != VOPENMEM) V->sn[E->snap].open = q->open;  /* (two ways that meet) */
  mk = vmarker(V);
  for (s = 0; s < 64; s++) q->v[s] = mk;
  return V->R->why == NULL;
}

/* the instruction at 'pc' takes open values, up to L->top */
static int vtakes (Instruction i) {
  switch (GET_OPCODE(i)) {
    case OP_CALL: case OP_TAILCALL: case OP_RETURN: return GETARG_B(i) == 0;
    case OP_SETLIST: return GETARG_vB(i) == 0;
    default: return 0;
  }
}

#define VISEND(op)	((op) == OP_FORLOOP || (op) == OP_JMP)

/* 'pc' becomes a VO_T1, or with 'how' 0 something in the function that it calls; what
   only ends a loop makes all of that go by way of the slots */
void vsett1 (VC *V, int pc, int how) {
  const VScan *S = V->fr[0].sc;
  int h;
  if (how) V->t1[pc - S->h] |= !VISEND(GET_OPCODE(S->p->code[pc]));
  if (how && GET_OPCODE(S->p->code[pc]) == OP_TFORCALL) V->t1[pc + 1 - S->h] |= 1;
  for (h = S->h; h <= pc; h++) {  /* (loops around it change all) */
    int e = S->lend[h - S->h];
    if (e < pc) continue;
    S->kill[h - S->h] = ~(uint64_t)0;
    if (GET_OPCODE(S->p->code[e]) == OP_TFORLOOP)
      { V->t1[e - S->h] |= 2; V->t1[e - 1 - S->h] |= 2; }  /* (see 'visfn') */
  }
}

/* is a Lua function expected in register 'a' of the region's function? */
static int visfn (VC *V, int a) {
  VR r = V->st.s[a];
  void *ex;
  const TRFact *f;
  int opt;
  return r != VDEAD && (r == 0 ? vsaw(V, V->st.era, a, &ex, &f, &opt) : VI(RD(a))->ty) == TY_FN;
}

/* the instruction at 'pc' as in tier 1.  After OP_TFORLOOP the way is that to the
   next turn.  In an inlined function: one after which it goes on in one place */
static int vt1 (VC *V, int pc) {
  TR *R = V->R;
  Instruction i = VF->code[pc];
  OpCode op = GET_OPCODE(i);
  int b = V->st.block, n, t, loop = (op == OP_TFORLOOP);
  int two = VISCMP(op) || loop || op == OP_FORPREP;
  int open = (op == OP_CALL || op == OP_VARARG) && GETARG_C(i) == 0;
  VState st;
  const Proto *q = NULL;
  int kind;
  if (VF->pcall && !luaJ_mutated("t2.val.pcallt1")) return fail(R, "v:pcall");  /* (it may
                                                    raise an error; nothing else does) */
  if (op == OP_TFORPREP && pc + 2 + GETARG_Bx(i) > V->fr[0].sc->e)
    return fail(R, "v:loops");  /* (a 'break' of it ends the region) */
  kind = op == OP_CALL ? vdirect(V, pc, &q) : 0;
  if (kind == 2) V->st.s[VF->off + GETARG_A(i)] = VDEAD;  /* (it stores the function) */
  vputs(V, &V->st, pc, 1);
  append(V, VO_T1, kind, 0, 0, vtakes(i) && V->st.open != VOPENMEM ? V->st.open : 0,
         V->f << 25 | pc, b);
  V->ex[V->n - 1] = (void *)(uintptr_t)q;
  if (V->bl[b].store == 0) { V->bl[b].store = V->bl[b].last; V->bl[b].osnap = 0; }
  V->st.open = 0;
  st = V->st;
  n = VISCMP(op) ? pc + 2 : two ? pc + 1 :
      luaJ_t1target(VF->sc->p, pc, op == OP_TFORPREP ? JIT_HOLE_TARGET : JIT_HOLE_CONT);
  if (two) {
    t = luaJ_t1target(VF->sc->p, pc, JIT_HOLE_TARGET);
    V->bl[b].term = VT_T1;
    if ((V->bl[b].succ[0] = (VR)newblock(V, b)) == 0 ||
        (V->bl[b].succ[1] = (VR)newblock(V, b)) == 0) return 0;
    V->bl[V->bl[b].succ[0]].pred[0] = V->bl[V->bl[b].succ[1]].pred[0] = (VR)b;
    V->bl[V->bl[b].succ[0]].np = V->bl[V->bl[b].succ[1]].np = 1;
    if (loop) { int x = n; n = t; t = x; }
    else if (t <= pc) t = VF->sc->lend[t - VF->sc->h];
    if (!vera(V, V->bl[b].succ[!loop], t, 1, vsets(i))) return 0;
    vgoto(V, t, 0);
    V->st = st;
    b = V->bl[b].succ[loop];
  }
  else {
    int c = newblock(V, b);
    if (c == 0) return 0;
    vfall(V, b, c); b = c;
  }
  if (!vera(V, b, n, !open, vsets(i))) return 0;
  if (open) V->st.open = VOPENMEM;
  if (op == OP_TFORPREP) {  /* and the calls of the iterator for the first turn */
    vsett1(V, n, 1);
    return vt1(V, n) && vt1(V, n + 1);
  }
  if (loop || op == OP_FORPREP) return R->why == NULL;
  if (two || n != pc + 1) { vgoto(V, n, 0); V->dead = 1; }
  return R->why == NULL;
}

/* the type that 'r' has where it is no nil, as far as that can be guessed; or 0 */
static int vlikely (const VC *V, VR r) {
  int ty = VI(r)->ty;
  if (ty == TY_OPT) ty = VI(VI(r)->a)->ty;
  if (ty == TY_WAYS) ty = V->ity[r];
  return ty == TY_NIL ? 0 : ty == TY_OBJ ? TY_TAB : ty == TY_MIX ? TY_FLT : ty;
}

/* spare slot 'k' becomes the value 'r', of any type, at the end of block 'b' */
void vputspare (VC *V, VR r, int k, int b) {
  int two = VPAIR(r);
  append(V, VO_PUT, 0, two ? VI(r)->a : r, 0, 0, VSPARE | k, b);
  if (two) append(V, VO_PUT, 0, VI(r)->b, 0, 0, VSPARE | two | k, b);
}

/* values of different types meet in block 'j', from the states 'x' and 'y': both ways
   put them into a slot above the frames */
VR vputany (VC *V, VR u, VR v, const VState *x, const VState *y, int j) {
  int w, k = vanyto(V, u, x->block);
  VR r;
  vputspare(V, v, k, y->block);
  r = append(V, VO_ANY, TY_WAYS, 0, 0, 0, k, j);
  if ((w = vlikely(V, u)) == 0) w = vlikely(V, v);
  V->ity[r] = (unsigned char)w;
  return r;
}

/* the return or tail call at 'pc' of the region's function, as in tier 1 */
static int vlast (VC *V, int pc) {
  VBlock *B = &V->bl[V->st.block];
  Instruction i = VF->code[pc];
  vputs(V, &V->st, pc, 1);
  append(V, VO_T1, 0, 0, 0, vtakes(i) && V->st.open != VOPENMEM ? V->st.open : 0, pc,
         V->st.block);
  if (B->store == 0) { B->store = B->last; B->osnap = 0; }
  B->term = VT_LAST; B->snap = vempty(V, pc);
  V->dead = 1;
  return V->R->why == NULL;
}

/* both ways after the comparison at 'pc', which is that of 'x' and 'y' by 'cond'; or
   where 'x' is no boolean, what a test of it gives */
int vtest (VC *V, int pc, VR x, VR y, int cond) {
  const VFrame *F = VF;
  Instruction i = F->code[pc];
  int k = GETARG_k(i), to = pc + 2 + GETARG_sJ(F->code[pc + 1]), yes, no, w;
  VR v = x, opt = VI(x)->ty == TY_OPT ? x : 0;
  int none = VI(y)->ty == TY_NIL;
  VState st;
  if (opt) { x = VI(opt)->b; y = vkint(V, !none); }
  else if (VI(x)->ty == TY_WAYS) {  /* by its tag: 'y' is nil or a boolean, or 0: is it true? */
    VR tag = PURE(VO_TMPI, TY_INT, x, 0, 0);
    if (y == 0) { x = vkint(V, LUA_VFALSE); y = tag; cond = VC_LT; }
    else { x = tag; y = vkint(V, VI(y)->ty == TY_NIL ? LUA_VNIL : KINT(y) ? LUA_VTRUE : LUA_VFALSE); }
  }
  else if (cond == VC_EQ && VI(y)->ty == TY_BOOL && (w = vtruth(V, x)) >= 0) x = vkbool(V, w);
  vbranch(V, cond, x, y, &yes, &no);
  st = V->st;
  for (w = 0; w < 2; w++) {
    int b = w ? no : yes, t = (w ? !k : k) ? to : pc + 2;
    if (b == 0) continue;
    V->st = st; V->st.block = (VR)b;
    if (opt) v = vsettle(V, opt, w == none);
    if (GET_OPCODE(i) == OP_TESTSET && w != k)  /* (it may jump to the next one) */
      V->st.s[F->off + GETARG_A(i)] = VI(v)->ty == TY_BOOL ? vkbool(V, !w) : v;
    if (t == pc + 2) V->bl[V->bl[b].pred[0]].likely = (unsigned char)w;
    vgoto(V, t > pc ? t : F->sc->lend[t - F->sc->h], 0);
  }
  V->dead = 1;
  return V->R->why == NULL;
}

/* a string that is known to be a short one: of these, each is equal only to itself.
   (Not of others with so few characters: 'lua_pushexternalstring') */
static int vshort (const VC *V, VR r) {
  return ISK(r) ? ((const TString *)V->ex[r])->tt == LUA_VSHRSTR
                : VI(r)->op == VO_LIBX && VI(r)->k == VL_CHAR;
}

/* `type(v) == "name"`, also of a variable that holds that type 'x' of a TY_WAYS: the
   number of the type or -1.  Where they are equal 'v' is expected to have that type */
static int vtypename (VC *V, VR x, const TString *name) {
  static const unsigned char tys[] = {TY_NIL, TY_BOOL, 0, TY_FLT, TY_STR, TY_TAB, TY_FN,
                                      TY_UD, TY_TH};
  int k;
  if (VI(x)->op != VO_LOAD || !ISK(VI(x)->a) ||
      KINT(VI(x)->a) != (lua_Integer)ADDR(&luaJ_name(V->R->L, 0))) return -1;
  for (k = LUA_NUMTYPES - 1; k >= 0 && name != luaJ_name(V->R->L, k); k--) ;
  if (k >= 0 && luaJ_name(V->R->L, LUA_TLIGHTUSERDATA) != name) {
    VR v = VI(VI(VI(x)->b)->a)->a;  /* (its tag & 15 is the index) */
    if (V->ity[v] != tys[k] && !(k == LUA_TNUMBER && V->ity[v] == TY_INT)) {
      V->ity[v] = tys[k]; V->ex[v] = NULL;
    }
    return k;
  }
  return -1;
}

static int vcompare (VC *V, int pc) {
  TR *R = V->R;
  const VFrame *F = VF;
  Instruction i = F->code[pc];
  OpCode op = GET_OPCODE(i);
  int a = GETARG_A(i), cond, k;
  int eq = (op == OP_EQ || op == OP_EQK || op == OP_EQI);
  int exact = 0;
  VR x = RDW(op == OP_TESTSET ? GETARG_B(i) : a), y;
  if (VI(x)->ty == TY_WAYS && (op == OP_EQK || op == OP_TEST || op == OP_TESTSET)) {
    y = op == OP_EQK ? vkval(V, &F->sc->p->k[GETARG_B(i)]) : 0;
    if (y == 0 || VI(y)->ty >= TY_BOOL) return vtest(V, pc, x, y, VC_EQ);
    if (VI(y)->ty == TY_STR && vshort(V, y))
      return vtest(V, pc, PURE(VO_ANYEQ, TY_BOOL, x, y, 0), vkbool(V, 1), VC_EQ);
  }
  if (eq && vseveral(V)) {
    y = op == OP_EQ ? RDW(GETARG_B(i)) : op == OP_EQK ?
        vkval(V, &F->sc->p->k[GETARG_B(i)]) : vkint(V, GETARG_sB(i));
    if (VI(x)->ty == TY_WAYS || VI(y)->ty == TY_WAYS) {
      x = vways(V, x); y = vways(V, y);
      return vtest(V, pc, WORLD(VO_SAME, TY_BOOL, x, y, 0), vkbool(V, 1), VC_EQ);
    }
  }
  if (op == OP_EQK && ttisstring(&F->sc->p->k[GETARG_B(i)]) &&
      (k = vtypename(V, x, tsvalue(&F->sc->p->k[GETARG_B(i)]))) >= 0)
    return vtest(V, pc, VI(x)->b, vkint(V, k), VC_EQ);
  x = RDO(op == OP_TESTSET ? GETARG_B(i) : a);
  if (op == OP_TEST || op == OP_TESTSET) return vtest(V, pc, x, vkbool(V, 1), VC_EQ);
  if (op == OP_LT || op == OP_LE || op == OP_EQ) y = RDO(GETARG_B(i));
  else if (op == OP_EQK) y = vkval(V, &F->sc->p->k[GETARG_B(i)]);
  else y = vkint(V, GETARG_sB(i));
  if (eq && VI(y)->ty == TY_OPT) { VR t = x; x = y; y = t; }
  if (eq && VI(x)->ty == TY_OPT && visnil(V, y)) return vtest(V, pc, x, y, VC_EQ);
  x = vsome(V, x); y = vsome(V, y);
  if (!eq) (void)vnumbers(V, x, y);
  VDECIDED(x); VDECIDED(y);
  if (R->why) return 0;
  cond = (op == OP_LT || op == OP_LTI || op == OP_GTI) ? VC_LT :
         (op == OP_LE || op == OP_LEI || op == OP_GEI) ? VC_LE : VC_EQ;
  if (op == OP_EQ && x != y) {
    if (VISOBJ(x) && vobevent(V, x, TM_EQ)) x = vreal(V, x);
    if (VISOBJ(y) && vobevent(V, y, TM_EQ)) y = vreal(V, y);
    if (R->why) return 0;
  }
  if (op == OP_EQ && x != y && (VISOBJ(x) || VISOBJ(y)) &&  /* nothing is the same */
      (VI(x)->ty == TY_TAB || VI(y)->ty == TY_TAB)) {
    vnometa(V, VISOBJ(x) ? y : x, TM_EQ);
    x = vkbool(V, 0); y = vkbool(V, 1);
  }
  else if (eq && VISOBJ(x) && VISOBJ(y)) { y = vkbool(V, x == y); x = vkbool(V, 1); }
  if (ISNUM(x) && ISNUM(y)) {
    VR tag;
    if (VI(x)->ty != VI(y)->ty || VI(x)->ty == TY_MIX) {
      exact = 1;
      x = vfloatof(V, x, &V->st, pc, &tag); y = vfloatof(V, y, &V->st, pc, &tag);
      if (R->why) return 0;
    }
  }
  else if (VI(x)->ty == TY_STR && VI(y)->ty == TY_STR) {
    if (x == y && eq) { x = y = vkbool(V, 1); }
    else if (!eq || !vshort(V, x) || !vshort(V, y)) {
      int le = (op == OP_LE);  /* x <= y: not y < x */
      x = eq ? PURE(VO_LIB, TY_BOOL, x, y, VL_EQ) :
          WORLD(VO_LIB, TY_BOOL, le ? y : x, le ? x : y, VL_LESS);  /* (the locale) */
      y = vkbool(V, !le); cond = VC_EQ;
    }
  }
  else if (!eq) {  /* a metamethod */
    int flip = (op == OP_GTI || op == OP_GEI);
    if (op >= OP_LTI && GETARG_C(i)) y = vtoflt(V, y);
    if (!ISNUM(x) && VI(x)->ty != TY_TAB && !VISOBJ(x)) return fail(R, "v:compare");
    if (R->why) return 0;
    if (flip) { VR t = x; x = y; y = t; }
    return vevcall(V, pc, vevent2(V, x, y, cond == VC_LT ? TM_LT : TM_LE), x, y, 0,
                   F->sc->p->maxstacksize);
  }
  else if (VI(x)->ty != VI(y)->ty) { x = vkbool(V, 0); y = vkbool(V, 1); }
  else if (VI(x)->ty == TY_NIL) y = x;
  else if (x != y && VI(x)->ty == TY_TAB) {
    int yes, no;
    VR fn = 0;
    VState st;
    if (vfact(V, F->code + pc) == NULL) {
      fn = vevent(V, x, TM_EQ);
      if (fn == 0 && R->why == NULL && vnoevent(V, x, TM_EQ)) {
        fn = vevent(V, y, TM_EQ);
        if (fn == 0 && R->why == NULL && vnoevent(V, y, TM_EQ))
          return vtest(V, pc, x, y, VC_EQ);
      }
    }
    if (fn == 0 || R->why) {  /* (tables of several classes) */
      R->why = NULL;
      V->floor = 0;
      x = WORLD(VO_LIB, TY_INT, x, y, VL_TABEQ);
      if (!luaJ_mutated("t2.val.tabeq")) PURE(VO_IS, TY_INT, x, vkint(V, 2), 1);
      return vtest(V, pc, x, vkint(V, 1), VC_EQ);
    }
    vbranch(V, VC_EQ, x, y, &yes, &no);
    st = V->st;
    V->st.block = (VR)yes;
    if (!vtest(V, pc, vkbool(V, 1), vkbool(V, 1), VC_EQ)) return 0;
    V->st = st; V->st.block = (VR)no; V->st.snap = 0; V->dead = 0;
    return vevcall(V, pc, fn, x, y, 0, F->sc->p->maxstacksize);
  }
  else if (x != y && VI(x)->ty == TY_UD)  /* ('__eq') */
    return fail(R, "v:compare");
  if (op == OP_GTI || op == OP_GEI) { VR t = x; x = y; y = t; }
  if (exact && !luaJ_mutated("t2.val.exactcmp")) {  /* (as in 'vexacts') */
    if (!ISK(x)) VI(x)->exact = 1;
    if (!ISK(y)) VI(y)->exact = 1;
  }
  return vtest(V, pc, x, y, cond);
}

/* operand C of a store */
VR vrkc (VC *V, Instruction i) {
  const TValue *k = &VF->sc->p->k[GETARG_C(i)];
  VR v = GETARG_k(i) ? vkval(V, k) : RDW(GETARG_C(i));
  return VI(v)->ty == TY_WAYS ? v : vsome(V, v);  /* (any type: 'vsetany') */
}

/* register 'a' as a key */
static VR vkeyof (VC *V, int a) {
  VR r = RDW(a);
  return VI(r)->ty == TY_WAYS && vseveral(V) ? r : RD(a);
}

/* one instruction */
static int vlower (VC *V, int pc) {
  TR *R = V->R;
  Instruction i = VF->code[pc];
  const TValue *k = VF->sc->p->k;
  VR *ra = &V->st.s[VF->off];
  VR t;
  int a = GETARG_A(i), b = getarg(i, POS_B, SIZE_B), c = getarg(i, POS_C, SIZE_C);
  VR r = 0;
  if (V->nob || GET_OPCODE(i) == OP_NEWTABLE) {
    int x = vlowobj(V, pc);
    if (x >= 0) return x;
  }
  switch (GET_OPCODE(i)) {
    case OP_MOVE: r = RDW(b); break;
    case OP_LOADI: r = vkint(V, GETARG_sBx(i)); break;
    case OP_LOADF: r = vkflt(V, cast_num(GETARG_sBx(i))); break;
    case OP_LOADK: r = vkval(V, &k[GETARG_Bx(i)]); break;
    case OP_LOADFALSE: r = vkbool(V, 0); break;
    case OP_LOADTRUE: r = vkbool(V, 1); break;
    case OP_LFALSESKIP:
      ra[a] = vkbool(V, 0);
      vgoto(V, pc + 2, 0); V->dead = 1;
      return R->why == NULL;
    case OP_LOADNIL:
      r = vkbits(V, TY_NIL, 0);
      while (b-- > 0) ra[a + b + 1] = r;
      break;
    case OP_NOT:
      r = RDO(b); VDECIDED(r);
      r = VI(r)->ty == TY_OPT ? PURE(VO_BXOR, TY_BOOL, VI(r)->b, vkint(V, 1), 0) :
          VI(r)->ty != TY_BOOL ? vkbool(V, VI(r)->ty == TY_NIL) :
          ISK(r) ? vkbool(V, !KINT(r)) : PURE(VO_BXOR, TY_BOOL, r, vkint(V, 1), 0);
      break;
    case OP_GETUPVAL: r = vupval(V, b, 0); break;
    case OP_SETUPVAL: vupval(V, b, RD(a)); return R->why == NULL;
    case OP_GETTABLE: r = vitem(V, RD(b), vkeyof(V, c), 0); break;
    case OP_GETI: r = vitem(V, RD(b), vkint(V, c), 0); break;
    case OP_SETTABLE: vitem(V, RD(a), vkeyof(V, b), vrkc(V, i)); return R->why == NULL;
    case OP_SETI: vitem(V, RD(a), vkint(V, b), vrkc(V, i)); return R->why == NULL;
    case OP_GETFIELD: r = vgetfield(V, RD(b), tsvalue(&k[c])); break;
    case OP_SETFIELD:
      if (luaJ_t1select(VF->sc->p)[pc].tpl != NULL && !GETARG_k(i)) {
        t = vrkc(V, i); VDECIDED(t);
        if (VI(t)->ty == TY_WAYS && vfact(V, VF->code + pc) == NULL)
          PURE(VO_NZ, 0, PURE(VO_TMPI, TY_INT, t, 0, 0), 0, 0);
        else if ((VI(t)->ty == TY_NIL || VI(t)->ty == TY_OPT || VI(t)->ty == TY_WAYS) &&
                 !luaJ_mutated("t2.val.nilfield"))
          return fail(R, "v:nil field");  /* ('luaJ_h_nilfield') */
      }
      vsetfield(V, RD(a), tsvalue(&k[b]), vrkc(V, i)); return R->why == NULL;
    case OP_VARARG: return vvarargs(V, i);
    case OP_GETVARG:
      t = RD(c);
      if (VF->va == 0 || !ISK(t) || VI(t)->ty != TY_INT) return fail(R, "v:vararg");
      r = vextra(V, KINT(t)); break;
    case OP_SELF:
      t = RD(b); VDECIDED(t);
      r = vmethod(V, t, tsvalue(&k[c]));
      if (R->why) return 0;
      ra[a + 1] = t; break;
    case OP_GETTABUP: r = vgetfield(V, vupval(V, b, 0), tsvalue(&k[c])); break;
    case OP_SETTABUP:
      vsetfield(V, vupval(V, a, 0), tsvalue(&k[b]), vrkc(V, i)); return R->why == NULL;
    case OP_CLOSE:
      WORLD(VO_CLOSED, 0, 0, 0, VF->off + a); return R->why == NULL;
    case OP_LEN:
      r = RD(b);
      if (VI(r)->ty == TY_STR) r = vstrlen(V, r);
      else if (!ISTAB(r)) return 0;
      else r = TAGGED(VO_LEN, TY_INT, r, 0, 0);
      break;
    case OP_UNM:
      r = vonlyflt(V, RD(b));
      if (!ISNUM(r)) return fail(R, "v:operand");
      r = VI(r)->ty == TY_INT ? viarith(V, VO_SUB, vkint(V, 0), r)
                              : PURE(VO_NEG, TY_FLT, r, 0, 0);
      break;
    case OP_ADDI: r = varith(V, VO_ADD, RD(b), vkint(V, GETARG_sC(i))); break;
    case OP_SHRI: r = varith(V, VO_SHR, RD(b), vkint(V, GETARG_sC(i))); break;
    case OP_SHLI: r = varith(V, VO_SHL, vkint(V, GETARG_sC(i)), RD(b)); break;
    case OP_BNOT: r = varith(V, VO_BXOR, RD(b), vkint(V, -1)); break;
    case OP_POWK: {
      const TValue *e = &k[c];
      r = vpow(V, RD(b), vkval(V, e));
      break;
    }
    case OP_POW: r = vpow(V, RD(b), RD(c)); break;
    case OP_CONCAT: r = vconcat(V, a, b); break;
    default: {
      static const unsigned char ops[] = {VO_ADD, VO_SUB, VO_MUL, VO_MOD, 0, VO_DIV,
        VO_IDIV, VO_BAND, VO_BOR, VO_BXOR, VO_SHL, VO_SHR};
      OpCode op = GET_OPCODE(i);
      if (op >= OP_ADDK && op <= OP_BXORK)
        r = varith(V, ops[op - OP_ADDK], RD(b), vkval(V, &k[c]));
      else if (op >= OP_ADD && op <= OP_SHR && ops[op - OP_ADD] != 0)
        r = varith(V, ops[op - OP_ADD], RD(b), RD(c));
      else return fail(R, "v:instruction");
    }
  }
  if (R->why) return 0;
  ra[a] = r;
  return 1;
}

/* what was done from the call in frame 'f' on that led to 'pc', or from there, is
   dropped */
static void vnoalt (VC *V, int pc, int f) {
  int g = V->f;
  for (;; g = V->fr[g].parent) {
    V->fr[g].seen[pc - V->fr[g].sc->h].alt = 0;
    if (g <= f) return;
    pc = V->fr[g].callpc;
  }
}

/* the loop V->redo begins again; its pc, or -1 */
static int vagain (VC *V) {
  int l = V->redo, k;
  const VLoop *L = &V->lp[l];
  VFrame *F = &V->fr[L->f];
  int head = L->head, a = L->a < 0 ? -1 : L->a - F->off, run = L->run;
  V->redo = 0; V->R->why = NULL;
  vnoalt(V, V->pc, L->f);
  for (k = head + 1; k <= L->end; k++) F->seen[k - F->sc->h].peel = 0;
  V->f = L->f;
  vcut(V, l);
  V->pc = head;
  if (vopen(V, head, a, run)) return head;
  V->refused = 0;  /* (that is of no instruction) */
  return -1;
}

/* can this be a VO_T1 in an inlined function?  It goes on in one place, and leaves
   nothing behind that a return of the function has to end */
static int vsimple (Instruction i) {
  OpCode op = GET_OPCODE(i);
  switch (op) {
    case OP_CALL: return GETARG_B(i) != 0 && GETARG_C(i) != 0;
    case OP_VARARG: return GETARG_C(i) != 0;
    case OP_SETLIST: return GETARG_vB(i) != 0;
    case OP_JMP: case OP_CLOSE: case OP_TBC: case OP_CLOSURE: case OP_VARARGPREP: return 0;
    default: return !VISCMP(op) && !VISLAST(op) && !(op >= OP_MMBIN && op <= OP_MMBINK) &&
                    !(op >= OP_FORLOOP && op <= OP_TFORLOOP);
  }
}

/* The instruction at 'pc' was refused: it is a VO_T1; or else the call to its
   function, as when it is in a loop of that, or in a metamethod: what is called may
   yield, and that makes such a frame CIST_FRESH.  Where to go on, or -1 */
static int vrefused (VC *V, int pc, int *isnew) {
  int l, g, q, p = -1, a, f = V->f;
  const VLoop *L;
  if ((f == 0 && !V->refused) || (V->R->why &&
      strstr("v:blocks v:values v:exits v:eras v:ways v:dead v:loops", V->R->why))) return -1;
  if (luaJ_statson(V->R->L))
    fprintf(stderr, "[jit] tier2: as in tier 1: op %d, line %d: %s\n",
            (int)GET_OPCODE(VF->code[pc]), luaG_getfuncline(VF->sc->p, pc),
            V->R->why ? V->R->why : "-");
  for (; V->f > 0; pc = VF->callpc, V->f = VF->parent) {
    int ok = vsimple(VF->code[pc]);
    for (l = V->cur; l; l = V->lp[l].outer) if (V->lp[l].f > 0 && V->lp[l].f <= V->f) ok = 0;
    for (g = V->f; g > 0; g = V->fr[g].parent) if (V->fr[g].mm) ok = 0;
    if (ok) break;
  }
  if (V->f == 0 && GET_OPCODE(VF->code[pc]) >= OP_MMBIN &&
      GET_OPCODE(VF->code[pc]) <= OP_MMBINK) pc--;  /* (the operator) */
  for (g = V->f, q = pc; g > 0; g = V->fr[g].parent) q = V->fr[g].callpc;
  V->R->why = NULL; V->redo = V->refused = V->bad = 0; V->pc = pc; V->R->pc = q;
  vsett1(V, q, V->f == 0);
  for (l = V->cur; l; l = V->lp[l].outer)
    if (V->lp[l].f == 0 && !V->lp[l].mem) p = l;
  vnoalt(V, pc, p < 0 ? V->f : 0);
  if (p < 0) {
    vcut(V, V->f == 0 ? 0 : VMAXLOOP + VF->depth);
    if (V->f == 0) return pc;
    return vt1(V, pc) ? pc + 1 : -1;
  }
  L = &V->lp[p]; a = L->a; pc = L->head;  /* loops around it: once more */
  V->f = 0;
  for (f = pc; f <= L->end; f++) VF->seen[f - VF->sc->h].peel = 0;
  vcut(V, p);
  V->pc = pc; *isnew = 1;
  if (L->run) vrunvars(V, L->end - 1, a, RD(a + 3), &V->fr[0].seen[pc - V->fr[0].sc->h]);
  return vopen(V, pc, a, 0) ? pc : -1;
}

/* does the instruction at 'pc' raise an error, as an operand is known to be nil? */
static int vraises (VC *V, int pc) {
  Instruction i = VF->code[pc];
  OpCode op = GET_OPCODE(i);
  int n = op >= OP_ADD && op <= OP_SHR ? 2 : op == OP_LT || op == OP_LE ? 3 :
          (op >= OP_LTI && op <= OP_GEI) ? 4 : op == OP_GETTABLE || op == OP_GETI ||
          op == OP_GETFIELD || op == OP_SELF || (op >= OP_ADDI && op <= OP_SHRI) ||
          op == OP_UNM || op == OP_LEN;
  int k, regs[3];  /* (n: B; B and C; A and B; A) */
  if (n == 0) return 0;  /* (others may have no B) */
  regs[0] = n < 3 ? GETARG_B(i) : GETARG_A(i);
  regs[1] = n == 2 ? GETARG_C(i) : GETARG_B(i);
  for (k = 0; k < (n == 4 ? 1 : n == 3 ? 2 : n); k++) {
    VR r = RDW(regs[k]);
    if (VI(r)->ty == TY_NIL && !(VI(r)->op == VO_SLOT && VI(r)->ver == 0 &&
                                 V->bl[VI(r)->block].era != 0)) {  /* (no guess) */
      VDECIDED(r);
      return 1;
    }
  }
  return 0;
}

/* the instruction at 'pc', where a way leads; where to go on, or -1.  '*isnew':
   the loop there was opened */
static int vinstr (VC *V, int pc, int *isnew) {
  TR *R = V->R;
  VFrame *F = VF;
  const int H = F->sc->h, h = F->sc->lend[pc - H];
  Instruction i = F->code[pc];
  OpCode op = GET_OPCODE(i);
  int p, a = GETARG_A(i);
  VR t;
  if (h && !*isnew && GET_OPCODE(F->code[h]) != OP_FORLOOP && F->seen[pc - H].peel != 1) {
    int b = V->st.block;
    if ((V->bl[b].snap || b == 0) && (V->nb > 1 || pc != H || V->f > 0)) {
      if ((V->st.block = (VR)newblock(V, b)) == 0) return -1;  /* (what is put before
                                                            it has its exit) */
      vfall(V, b, V->st.block);
    }
    if (!vopen(V, pc, -1, 0)) return -1;
  }
  *isnew = V->refused = V->floor = 0;
  /* (for when it is refused later) */
  vremember(V, &V->lp[V->f == 0 ? 0 : VMAXLOOP + F->depth]);
  if (op != OP_JMP) vsnapnow(V);  /* (early: before there are values between instructions) */
  if ((p = vraises(V, pc) ? 2 : vnever(V, pc)) != 0) {
    vexit(V, pc, p == 2 ? EX_T1 : EX_GUARD); V->dead = 1;
    return pc + 1;
  }
  if (V->f == 0) {
    p = V->t1[pc - H];
    if ((p == 2 && !visfn(V, a)) || (p & 1) ||
        (vtakes(i) && V->st.open == VOPENMEM && op < OP_TAILCALL)) {
      if (!vt1(V, pc)) return -1;
      if (op == OP_TFORLOOP) goto turn;
      if (op != OP_FORPREP && op != OP_TFORPREP) return pc + 1;
      *isnew = 1;
      return vopen(V, pc + 1, op == OP_FORPREP ? a : -1, 0) ? pc + 1 : -1;
    }
  }
  {
    const TRFact *f = vfact(V, F->code + pc);
    if (f != NULL && vnolearn(f) && !(V->f == 0 && VISEND(op) && V->lp[V->cur].mem)) {
      R->why = "v:failed";
      if (op != OP_FORLOOP) goto refuse;
      return -1;
    }
  }
  switch (op) {
    case OP_JMP: {
      int to = pc + 1 + GETARG_sJ(i);
      if (to <= pc && F->sc->lend[to - H] != pc) to = F->sc->lend[to - H];
      if (to > pc) { vgoto(V, to, 0); V->dead = 1; return pc + 1; }
      pc = vback(V, to, pc);
      *isnew = (pc == to);
      return pc;
    }
    case OP_LT: case OP_LE: case OP_EQ: case OP_EQK: case OP_EQI: case OP_LTI:
    case OP_LEI: case OP_GTI: case OP_GEI: case OP_TEST: case OP_TESTSET:
      p = V->f;
      if (!vcompare(V, pc)) goto refuse;
      return V->f == p ? pc + 1 : 0;
    case OP_FORPREP:
      if (!vforprep(V, pc)) {
        V->refused = R->why && (!strcmp(R->why, "v:for") || !strcmp(R->why, "v:step"));
        return -1;
      }
      if (V->dead) return pc + 1;
      *isnew = 1;
      return vopen(V, pc + 1, a, 0) ? pc + 1 : -1;
    case OP_TFORPREP: {  /* a Lua function is the iterator: on with the call at the
                            loop's end */
      VR c, *ra = &V->st.s[F->off + a];
      if (VI(RD(a))->ty == TY_CFN) {
        if ((pc = vnextturn(V, pc, a, 1)) < 0 && V->refused) goto refuse;
        return pc;
      }
      if ((V->f == 0 && !visfn(V, a)) || VI(RD(a))->ty != TY_FN ||
          vtruth(V, c = RD(a + 3)) != 0) { R->why = "v:iterator"; goto refuse; }
      ra[3] = RD(a + 2); ra[2] = c;
      pc += 1 + GETARG_Bx(i);
      F->seen[pc + 2 - GETARG_Bx(F->code[pc + 1]) - H].peel = 3;
      return pc;
    }
    case OP_TFORLOOP: {  /* (only ways where there is a value come here) */
      int head;
      if (visnil(V, RD(a + 3))) { R->why = "v:iterator"; goto refuse; }
     turn:
      head = pc + 1 - GETARG_Bx(i);
      pc = vback(V, head, pc);
      *isnew = (pc == head);
      return pc;
    }
    case OP_FORLOOP: case OP_TFORCALL:
      if (op == OP_TFORCALL && VI(RD(a))->ty == TY_FN)
        { if (vcall(V, pc)) return 0; goto refuse; }
      if (op == OP_TFORCALL && RD(a) != vkbits(V, TY_CFN, ADDR(luaJ_next)) &&
          !V->lp[V->cur].run && F->seen[pc + 2 - GETARG_Bx(F->code[pc + 1]) - H].peel != 1)
        { R->why = "v:iterator"; goto refuse; }  /* (another one before) */
      p = pc;
      pc = op == OP_TFORCALL && RD(a) == vkbits(V, TY_CFN, ADDR(luaJ_next)) ?
           vnextturn(V, pc, a, 0) : vturn(V, pc);
      *isnew = (pc < p);  /* (again from its start) */
      if (pc > F->sc->e && !V->dead) { vexit(V, pc, EX_T1); V->dead = 1; }
      return pc;
    case OP_RETURN: case OP_RETURN0: case OP_RETURN1:
      return (V->f == 0 ? vlast(V, pc) : vreturn(V, pc)) ? pc + 1 : -1;
    case OP_CALL: case OP_TAILCALL:
      if (GET_OPCODE(F->code[pc + 1]) == OP_TFORPREP && VI(RD(a))->ty == TY_CFN &&
          F->sc->kill[pc + 2 - H] != ~(uint64_t)0) {
        if ((p = vpairs(V, a, GETARG_B(i))) > 0) return pc + 1;
        if (p < 0) { V->refused = 1; return -1; }
        *isnew = 1;
        if (vipairs(V, pc)) return pc + 2;
        goto refuse;
      }
      p = V->f;
      if (V->st.open != VOPENMEM && vcall(V, pc))
        return V->f == p ? pc + 1 : VF->va > 0;  /* (done: OP_VARARGPREP) */
      if (V->f > 0 || op == OP_CALL) goto refuse;
      vcut(V, 0); R->why = NULL;
      return vlast(V, pc) ? pc + 1 : -1;
    case OP_MMBIN: case OP_MMBINI: case OP_MMBINK: case OP_EXTRAARG: return pc + 1;
    case OP_UNM:
      t = RD(GETARG_B(i));
      if (VI(t)->ty == TY_TAB || VISOBJ(t))
        { if (vevcall(V, pc, vevent(V, t, TM_UNM), t, t, 0, a)) return 0; goto refuse; }
      goto lower;
    case OP_GETFIELD: case OP_SELF: case OP_SETFIELD: {
      const TString *key = tsvalue(&F->sc->p->k[op == OP_SETFIELD ? GETARG_B(i)
                                                                  : GETARG_C(i)]);
      VR fn, k, v = 0;
      t = RD(op == OP_SETFIELD ? a : GETARG_B(i));
      if (op == OP_SETFIELD)
        v = vrkc(V, i);
      if (R->why) goto refuse;
      if ((fn = vindexer(V, t, key, v)) == 0) goto lower;
      if (op == OP_SELF) V->st.s[F->off + a + 1] = t;
      V->ex[k = vkbits(V, TY_STR, ADDR(key))] = (void *)(uintptr_t)key;
      if (vevcall(V, pc, fn, t, k, v, a)) return 0;
      goto refuse;
    }
    default:
      i = pc < F->sc->e ? F->code[pc + 1] : 0;
      if (GET_OPCODE(i) >= OP_MMBIN && GET_OPCODE(i) <= OP_MMBINK &&
          (!ISNUM(RD(GETARG_A(i))) ||
           (GET_OPCODE(i) == OP_MMBIN && !ISNUM(RD(GETARG_B(i))))))
        { if (vopcall(V, pc + 1)) return 0; goto refuse; }
     lower:
      if (vlower(V, pc)) return pc + 1;
     refuse:
      V->refused = 1;
      return -1;
  }
}

int vbuild (VC *V) {
  TR *R = V->R;
  const VScan *S = V->fr[0].sc;
  int pc = S->h, s, f, isnew = 0;
  VR r, next, prev, at;
  V->n = 2; V->nsn = 1; V->nb = 0;  /* (1: given after a failure) */
  memset(&V->er[0], 0, sizeof(VEra)); V->er[0].snap = V->er[0].from = 1;
  memset(V->ir, 0, 2 * sizeof(VIns)); V->ex[0] = V->ex[1] = NULL;
  for (s = V->top; s < VFLD; s++) V->st.s[s] = VDEAD;
  V->nn = VFLD;
  (void)newblock(V, 0);
  (void)vsnap(V, pc, &V->st);  /* (number 1: at the entry) */
  V->st.snap = V->bl[0].snap = 1;
  if (S->lend[0] == S->e && GET_OPCODE(S->p->code[S->e]) == OP_FORLOOP) {
    if (!vopen(V, pc, GETARG_A(S->p->code[S->e]), 0)) return 0;
    isnew = 1;
  }
  else if (S->lend[0] == S->e && GET_OPCODE(S->p->code[S->e]) == OP_TFORLOOP &&
           !ttisLclosure(frameval(R, GETARG_A(S->p->code[S->e])))) {
    int a = GETARG_A(S->p->code[S->e]);
    int isnext = ttislcf(frameval(R, a)) && fvalue(frameval(R, a)) == luaJ_next;
    const TRFact *o = vfact(V, S->p->code + S->e - 1);
    vremember(V, &V->lp[0]);
    isnew = !isnext;
    V->pc = S->e - 1;  /* (what fails here is about that) */
    if (S->kill[0] == ~(uint64_t)0 || (o != NULL && vnolearn(o)) ||
        !(isnext ? vinpairs(V, a) : vinrun(V, a, GETARG_C(S->p->code[S->e - 1])))) {
      R->why = NULL;
      vcut(V, 0); vsett1(V, S->e, 1);
      if (!vopen(V, pc, -1, 0)) return 0;
      isnew = 1;
    }
  }
  for (;;) {
    VFrame *F = VF;
    if (pc > F->sc->e) {
      if (!V->dead) return fail(R, "v:end");
      if (V->f == 0) break;
      pc = F->backpc; V->f = F->back;  /* (all its returns were seen) */
      pc += (VF->seen[pc - VF->sc->h].alt == 0);  /* (else on with the next function) */
      continue;
    }
    V->pc = pc;
    if (V->f == 0) R->pc = pc;
    while (V->cur && vleaves(V, V->cur, pc)) V->cur = V->lp[V->cur].outer;  /* (no
                                                               way reached its end) */
    if (!varrive(V, pc)) return 0;
    if (V->dead) {
      Instruction i = F->code[pc];
      OpCode op = GET_OPCODE(i);
      if (op == OP_FORLOOP || op == OP_TFORLOOP)
        F->seen[pc + 1 - GETARG_Bx(i) - F->sc->h].peel = 0;
      else if (op == OP_JMP && GETARG_sJ(i) < 0 &&
               F->sc->lend[pc + 1 + GETARG_sJ(i) - F->sc->h] == pc)
        F->seen[pc + 1 + GETARG_sJ(i) - F->sc->h].peel = 0;
      pc++;
      continue;
    }
    f = V->f;
    s = vinstr(V, pc, &isnew);
    if (V->redo) {
      s = vagain(V); isnew = 1; f = V->f;
      if (s < 0 && f > 0) { pc = VF->callpc; f = VF->parent; V->refused = 1; }
    }
    if (s < 0 || R->why) { V->f = f; s = vrefused(V, pc, &isnew); }
    if ((pc = s) < 0) return 0;
  }
  /* slots are read, and their types checked, before the first effect of an era */
  for (s = 0; s <= V->ne; s++) {
    VBlock *B = &V->bl[V->er[s].block];
    int effects = 0;
    for (prev = at = 0, r = B->first; r; r = next) {
      next = VI(r)->next;
      if (VISEFF(VI(r)->op) || (VI(r)->op >= VO_PUT && VI(r)->op <= VO_T1)) effects = 1;
      else if (effects && VI(r)->op >= VO_SLOT && VI(r)->op <= VO_SLOTI) {
        VI(prev)->next = next;
        if (next == 0) B->last = prev;
        if (at) { VI(r)->next = VI(at)->next; VI(at)->next = r; }
        else { VI(r)->next = B->first; B->first = r; }
        at = r;
        continue;
      }
      prev = r;
    }
  }
  return 1;
}

#endif
