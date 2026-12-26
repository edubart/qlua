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


void vexit (VC *V, int pc, int kind) {
  VBlock *b = &V->blocks[V->st.block];
  VR x = vsnap(V, pc, &V->st);
  b->term = VT_EXIT; b->kind = (unsigned char)kind; b->snap = x;
}

/* what a test of 'r' gives: 0, 1, or -1: not known */
int vtruth (const VC *V, VR r) {
  int ty = VI(r)->ty;
  VDECIDED(r);
  if (ty == TY_OPT || ty == TY_WAYS) return -1;
  if (ty == TY_BOOL) return ISK(r) ? (int)KINT(r) : -1;
  return ty != TY_NIL;
}

int visnil (const VC *V, VR r) {
  if (r >= VDEAD || (r & VLAZY)) return 0;
  VDECIDED(r);
  return VI(r)->ty == TY_NIL;
}

/* is loop 'l' left on a way to 'pc' of the frame? */
static int vleaves (const VC *V, int l, int pc) {
  const VLoop *L = &V->loops[l];
  return L->frame > V->frame || (L->frame == V->frame && L->end < pc);
}

/* 'to', where the instruction at 'pc' goes; or if that is back, but not as the end of
   the loop there, the end of it */
static int vahead (const VC *V, int to, int pc) {
  int end = to > pc ? pc : VF->scan->lend[to - VF->scan->head];
  return end == pc ? to : end;
}

/* the current way goes to 'pc', further on */
void vgoto (VC *V, int pc, int cold) {
  VPend *p;
  VHeld h;
  int s, dead = V->dead;
  pc = vthread(V, pc);
  if (pc < VF->scan->head || pc > VF->scan->end) { vexit(V, pc, EX_T1); return; }
  if (V->frame > 0 && vknown(V, pc) && vreturn(V, pc)) {
    V->dead = dead;  /* (the caller may go on with another way) */
    return;
  }
  if (V->npend >= VMAXPEND) { vfull(V, "v:ways"); return; }
  vheld(V, &V->st, pc, &h);
  /* values of loops that it leaves */
  for (s = V->nloops ? 0 : V->nobnames; s < V->nobnames; s = VNEXT(s)) {
    VR r = V->st.s[s];
    if (r == VDEAD || !(r & VLAZY) || !vleaves(V, r & 0xff, pc)) continue;
    V->st.s[s] = h.on[s] ? RDS(s) : VDEAD;
  }
  p = &V->pend[V->npend++];
  p->frame = V->frame; p->pc = pc; p->cold = cold; p->st = V->st;
}

/* two ways lead on from the end of block 'b', which is a 'term' */
static int vfork (VC *V, int b, int term) {
  int k;
  V->blocks[b].term = (unsigned char)term;
  for (k = 0; k < 2; k++) {
    int to = newblock(V, b);
    V->blocks[b].succ[k] = (VR)to;
    if (to == 0) return 0;
    V->blocks[to].pred[0] = (VR)b; V->blocks[to].np = 1;
  }
  return 1;
}

/* both ways after a comparison; a block that is 0 is never reached */
void vbranch (VC *V, int cond, VR a, VR b, int *yes, int *no) {
  int at = V->st.block, res = -1;
  if (cond == VC_EQ && a == b && VI(a)->ty != TY_FLT) res = 1;
  else if (ISK(a) && ISK(b) && VI(a)->ty != TY_FLT) {
    lua_Integer x = KINT(a), y = KINT(b);
    res = cond == VC_LT ? x < y : cond == VC_LE ? x <= y : x == y;
  }
  *yes = *no = 0;
  if (res >= 0) {
    int to = newblock(V, at);
    vfall(V, at, to);
    if (res) *yes = to; else *no = to;
    return;
  }
  append(V, VO_CMP, 0, a, b, 0, cond, at);
  if (!vfork(V, at, VT_CMP)) return;
  *yes = V->blocks[at].succ[0]; *no = V->blocks[at].succ[1];
}

VR vmarker (VC *V) { return append(V, VO_NOP, 0, 0, 0, 0, 0, V->st.block); }

/* all values that 'pc' needs go to their slots, at the end of the block of 'q'; 'all':
   objects that no code reads again too, as they are not collected before that */
void vstoreall (VC *V, VState *q, int pc, int all) {
  VBlock *B = &V->blocks[q->block];
  uint64_t set = 0;  /* slots below 64 that have another value now */
  unsigned char on[VFLD];
  int s;
  vlive(V, pc, on);
  for (s = 0; s < V->top; s++)  /* (first: it may leave) */
    if (on[s] && VISOBJ(q->s[s])) vrealinstate(V, q, q->s[s]);
  for (s = 0; s < V->top; s++) {
    VR r = q->s[s], before = B->last;
    int any = r != VDEAD && !(r & VLAZY) && VI(r)->op == VO_SLOT && VI(r)->guess == 0;
    if (r == 0 || r == VDEAD) continue;
    if (!on[s] && !(all && !(r & VLAZY) && (any || ISPTR(VI(r)->ty)))) continue;
    if (any && VI(r)->k < 64 && !(set >> VI(r)->k & 1) &&
        V->blocks[VI(r)->block].era == q->era) {
      if (VI(r)->k == s) continue;
      r = append(V, VO_COPY, 0, 0, 0, 0, s, q->block);
      VI(r)->d = (VR)VI(q->s[s])->k;
      goto stored;
    }
    r = vread(V, q, s);
    if (vinslot(V, r, s)) continue;
    if (VPAIR(r)) {
      append(V, VO_PUT, 0, VI(r)->a, 0, 0, s, q->block);
      append(V, VO_PUT, 0, VI(r)->b, 0, 0, VPAIR(r) | s, q->block);
    }
    else append(V, VO_PUT, 0, r, 0, 0, s, q->block);
   stored:
    if (s < 64) set |= (uint64_t)1 << s;
    if (B->store == 0) {
      B->store = before ? VI(before)->next : B->first;
      B->before = before; B->osnap = q->snap;
    }
  }
}

/* an era begins in block 'b', at 'pc'; slots of 'set' have new values */
int vnewera (VC *V, int b, int pc, int call, uint64_t set) {
  VEra *E;
  VState *q = &V->st;
  unsigned char on[VFLD];
  int s;
  VR mk;
  if (b == 0 || V->neras >= VMAXER - 1) return vfull(V, "v:eras");
  E = &V->eras[++V->neras];
  E->up = q->era; E->from = (VR)V->nir; E->call = call; E->depth = VF->depth;
  vlive(V, pc, on);
  for (s = 0; s < V->top; s++) {
    E->old[s] = (s >= VF->off && s < VF->off + VSLOTS && (set >> (s - VF->off) & 1)) ?
                VDEAD : q->s[s];
    q->s[s] = on[s] ? 0 : VDEAD;
  }
  for (; s < VFLD; s++) E->old[s] = VDEAD;
  memset(&q->s[VFLD], 0, (VNAMES - VFLD) * sizeof(VR));  /* (no objects) */
  q->era = V->blocks[b].era = (VR)V->neras;
  E->block = q->block = (VR)b;
  E->snap = q->snap = V->blocks[b].snap = vempty(V, pc);
  if (q->open != VOPENMEM) V->snaps[E->snap].open = q->open;  /* (two ways that meet) */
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
void vsettier1 (VC *V, int pc, int how) {
  const VScan *S = V->frames[0].scan;
  int h;
  if (how) V->tier1[pc - S->head] |= !VISEND(GET_OPCODE(S->p->code[pc]));
  if (how && GET_OPCODE(S->p->code[pc]) == OP_TFORCALL) V->tier1[pc + 1 - S->head] |= 1;
  for (h = S->head; h <= pc; h++) {  /* (loops around it change all) */
    int e = S->lend[h - S->head];
    if (e < pc) continue;
    S->kill[h - S->head] = ~(uint64_t)0;
    if (GET_OPCODE(S->p->code[e]) == OP_TFORLOOP)
      { V->tier1[e - S->head] |= 2; V->tier1[e - 1 - S->head] |= 2; }  /* (see 'visfn') */
  }
}

/* is 'next' expected in 'r', maybe with 'ex'? */
static int visnext (const VC *V, VR r, const void *ex) {
  if (r) ex = ISK(r) ? (void *)(uintptr_t)KINT(r) : V->example[r];
  return (r == 0 || VI(r)->ty == TY_CFN) && ADDR(ex) == ADDR(luaJ_next);
}

/* is a Lua function, or 'next', expected in register 'a' of the region's function? */
static int visfn (VC *V, int a) {
  VR r = V->st.s[a];
  void *ex = NULL;
  TRFact *f;
  int ty, opt;
  if (r == VDEAD) return 0;
  ty = r == 0 ? vslottype(V, V->st.era, a, &ex, &f, &opt) : VI(r = RD(a))->ty;
  return ty == TY_FN || (ty == TY_CFN && visnext(V, r, ex));
}

/* a VO_T1 of 'kind' for the instruction at 'pc', at the end of the current block */
static void vputt1 (VC *V, int pc, int kind) {
  VBlock *B = &V->blocks[V->st.block];
  vstoreall(V, &V->st, pc, 1);
  append(V, VO_T1, kind, 0, 0,
         vtakes(VF->code[pc]) && V->st.open != VOPENMEM ? V->st.open : 0,
         V->frame << 25 | pc, V->st.block);
  if (B->store == 0) { B->store = B->last; B->osnap = 0; }
}

/* the instruction at 'pc' as in tier 1.  After OP_TFORLOOP the way is that to the
   next turn.  In an inlined function: one after which it goes on in one place */
int vtier1 (VC *V, int pc) {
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
  if (op == OP_TFORPREP && pc + 2 + GETARG_Bx(i) > V->frames[0].scan->end)
    return vfull(V, "v:loops");  /* (a 'break' of it ends the region) */
  kind = op == OP_CALL ? vdirect(V, pc, &q) : 0;
  if (kind == 2) V->st.s[VF->off + GETARG_A(i)] = VDEAD;  /* (it stores the function) */
  vputt1(V, pc, kind);
  V->example[V->nir - 1] = (void *)(uintptr_t)q;
  V->st.open = 0;
  st = V->st;
  n = VISCMP(op) ? pc + 2 : two ? pc + 1 :
      luaJ_t1target(VF->scan->p, pc, op == OP_TFORPREP ? JIT_HOLE_TARGET : JIT_HOLE_CONT);
  if (two) {
    t = luaJ_t1target(VF->scan->p, pc, JIT_HOLE_TARGET);
    if (!vfork(V, b, VT_T1)) return 0;
    if (loop) { int x = n; n = t; t = x; }
    else t = vahead(V, t, pc);
    if (!vnewera(V, V->blocks[b].succ[!loop], t, 1, vsets(i))) return 0;
    vgoto(V, t, 0);
    V->st = st;
    b = V->blocks[b].succ[loop];
  }
  else {
    int c = newblock(V, b);
    if (c == 0) return 0;
    vfall(V, b, c); b = c;
  }
  if (!vnewera(V, b, n, !open, vsets(i))) return 0;
  if (open) V->st.open = VOPENMEM;
  if (op == OP_TFORPREP) {  /* and the calls of the iterator for the first turn */
    vsettier1(V, n, 1);
    return vtier1(V, n) && vtier1(V, n + 1);
  }
  if (loop || op == OP_FORPREP) return R->why == NULL;
  if (two || n != pc + 1) { vgoto(V, n, 0); V->dead = 1; }
  return R->why == NULL;
}

/* the type that 'r' has where it is no nil, as far as that can be guessed; or 0 */
static int vlikely (const VC *V, VR r) {
  int ty = VI(r)->ty;
  if (ty == TY_OPT) ty = VI(VI(r)->a)->ty;
  if (ty == TY_WAYS) ty = V->itemty[r];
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
  int w, k = vtospare(V, u, x->block);
  VR r;
  vputspare(V, v, k, y->block);
  r = append(V, VO_ANY, TY_WAYS, 0, 0, 0, k, j);
  if ((w = vlikely(V, u)) == 0) w = vlikely(V, v);
  V->itemty[r] = (unsigned char)w;
  return r;
}

/* the return or tail call at 'pc' of the region's function, as in tier 1 */
static int vlast (VC *V, int pc) {
  VBlock *B = &V->blocks[V->st.block];
  vputt1(V, pc, 0);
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
  if (opt) { x = VI(opt)->b; y = vconstint(V, !none); }
  else if (VI(x)->ty == TY_WAYS) {  /* by its tag: 'y' is nil or a boolean, or 0: is it true? */
    VR tag = PURE(VO_TMPI, TY_INT, x, 0, 0);
    if (y == 0) { x = vconstint(V, LUA_VFALSE); y = tag; cond = VC_LT; }
    else {
      y = vconstint(V, VI(y)->ty == TY_NIL ? LUA_VNIL : KINT(y) ? LUA_VTRUE : LUA_VFALSE);
      x = tag;
    }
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
    if (t == pc + 2) V->blocks[V->blocks[b].pred[0]].likely = (unsigned char)w;
    vgoto(V, vahead(V, t, pc), 0);
  }
  V->dead = 1;
  return V->R->why == NULL;
}

/* a string that is known to be a short one: of these, each is equal only to itself.
   (Not of others with so few characters: 'lua_pushexternalstring') */
static int vshort (const VC *V, VR r) {
  return ISK(r) ? ((const TString *)V->example[r])->tt == LUA_VSHRSTR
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
    if (V->itemty[v] != tys[k] && !(k == LUA_TNUMBER && V->itemty[v] == TY_INT)) {
      V->itemty[v] = tys[k]; V->example[v] = NULL;
    }
    return k;
  }
  return -1;
}

/* 'x > 1' and 'x >= 1' are done as '1 < x' and '1 <= x' */
#define VTURNED(op)	((op) == OP_GTI || (op) == OP_GEI)

/* the second operand of the comparison 'i'; 'any': of any type, if need be */
static VR vright (VC *V, Instruction i, int any) {
  int b = GETARG_B(i);
  switch (GET_OPCODE(i)) {
    case OP_EQ: case OP_LT: case OP_LE: return any ? RDW(b) : RDO(b);
    case OP_EQK: return vconstval(V, &VF->scan->p->k[b]);
    default: return vconstint(V, GETARG_sB(i));
  }
}

/* The test, or '==', at 'pc' of 'x', where the type of that, or what it says, need not
   be known.  -1: it has to */
static int vcmpany (VC *V, int pc, VR x) {
  Instruction i = VF->code[pc];
  OpCode op = GET_OPCODE(i);
  int k;
  if (op == OP_TEST || op == OP_TESTSET)
    return VI(x)->ty == TY_WAYS ? vtest(V, pc, x, 0, VC_EQ) : -1;
  if (op == OP_EQK) {
    VR y = vright(V, i, 1);
    if (VI(x)->ty == TY_WAYS) {
      if (VI(y)->ty >= TY_BOOL) return vtest(V, pc, x, y, VC_EQ);
      if (VI(y)->ty == TY_STR && vshort(V, y))
        return vtest(V, pc, PURE(VO_ANYEQ, TY_BOOL, x, y, 0), vkbool(V, 1), VC_EQ);
    }
    else if (VI(y)->ty == TY_STR && (k = vtypename(V, x, (const TString *)V->example[y])) >= 0)
      return vtest(V, pc, VI(x)->b, vconstint(V, k), VC_EQ);
  }
  if (vfactat(V, siteof(VF->code + pc, AT_OPERAND))) {  /* one had several types */
    VR y = vright(V, i, 1);
    if (VI(x)->ty == TY_WAYS || VI(y)->ty == TY_WAYS) {
      x = vways(V, x); y = vways(V, y);
      return vtest(V, pc, WORLD(VO_SAME, TY_BOOL, x, y, 0), vkbool(V, 1), VC_EQ);
    }
  }
  return -1;
}

/* 'x == y', where 'x' may be nil and 'y' is a table: the way where it is nil ends
   here.  -1: on with '*x', which is none */
static int vcmpnil (VC *V, int pc, VR *x) {
  int yes, no;
  VState st;
  vbranch(V, VC_EQ, VI(*x)->b, vconstint(V, 1), &yes, &no);
  st = V->st;
  if (no) {
    V->st.block = (VR)no;
    (void)vsettle(V, *x, 0);
    if (!vtest(V, pc, vkbool(V, 0), vkbool(V, 1), VC_EQ)) return 0;
    if (!yes) return 1;
    V->st = st; V->dead = 0;
  }
  V->st.block = (VR)yes; V->st.snap = 0;
  *x = vsettle(V, *x, 1);
  return -1;
}

/* 'x == y', where one or both are objects of the region: such a one is the same as no
   other value.  Then '*x' and '*y' are booleans to compare instead */
static void vcmpobj (VC *V, VR *x, VR *y) {
  if (*x != *y) {
    if (VISOBJ(*x) && vobevent(V, *x, TM_EQ)) *x = vreal(V, *x);
    if (VISOBJ(*y) && vobevent(V, *y, TM_EQ)) *y = vreal(V, *y);
    if (V->R->why) return;
  }
  if (VISOBJ(*x) && VISOBJ(*y)) { *y = vkbool(V, *x == *y); *x = vkbool(V, 1); }
  else if ((VISOBJ(*x) && VI(*y)->ty == TY_TAB) || (VISOBJ(*y) && VI(*x)->ty == TY_TAB)) {
    vnometa(V, VISOBJ(*x) ? *y : *x, TM_EQ);
    *x = vkbool(V, 0); *y = vkbool(V, 1);
  }
}

/* the comparison by 'op' of two strings becomes '*x == *y' */
static void vcmpstr (VC *V, OpCode op, VR *x, VR *y) {
  int le = (op == OP_LE);  /* x <= y: not y < x */
  if (op != OP_LT && !le) {
    if (*x == *y || (vshort(V, *x) && vshort(V, *y))) return;
    *x = PURE(VO_LIB, TY_BOOL, *x, *y, VL_EQ);
  }
  else *x = WORLD(VO_LIB, TY_BOOL, le ? *y : *x, le ? *x : *y, VL_LESS);  /* (the locale) */
  *y = vkbool(V, !le);
}

/* 'x == y' for two tables: maybe by '__eq' */
static int vcmptab (VC *V, int pc, VR x, VR y) {
  TR *R = V->R;
  int yes, no;
  VR fn = 0;
  VState st;
  if (vfact(V, VF->code + pc) == NULL) {
    fn = vevent(V, x, TM_EQ);
    if (fn == 0 && R->why == NULL && vnoevent(V, x, TM_EQ)) {
      fn = vevent(V, y, TM_EQ);
      if (fn == 0 && R->why == NULL && vnoevent(V, y, TM_EQ))
        return vtest(V, pc, x, y, VC_EQ);
    }
  }
  if (fn == 0 || R->why) {  /* (tables of several classes) */
    R->why = NULL;
    x = WORLD(VO_LIB, TY_INT, x, y, VL_TABEQ);
    if (!luaJ_mutated("t2.val.tabeq")) PURE(VO_IS, TY_INT, x, vconstint(V, 2), 1);
    return vtest(V, pc, x, vconstint(V, 1), VC_EQ);
  }
  vbranch(V, VC_EQ, x, y, &yes, &no);
  st = V->st;
  V->st.block = (VR)yes;
  if (!vtest(V, pc, vkbool(V, 1), vkbool(V, 1), VC_EQ)) return 0;
  V->st = st; V->st.block = (VR)no; V->st.snap = 0; V->dead = 0;
  return vevcall(V, pc, fn, x, y, 0, VF->scan->p->maxstacksize);
}

/* 'x < y' or 'x <= y' at 'pc' by a metamethod.  With nil it is an error or, more likely,
   a field seen too early: the region leaves there and learns its type.  (Not where one is
   a constant: programs gain and lose by what else is inlined then) */
static int vcmpevent (VC *V, int pc, VR x, VR y, int cond) {
  Instruction i = VF->code[pc];
  if (GET_OPCODE(i) < OP_LTI && (VI(x)->ty == TY_NIL || VI(y)->ty == TY_NIL)) {
    vexit(V, pc, EX_T1); V->dead = 1;
    return 1;
  }
  if (GET_OPCODE(i) >= OP_LTI && GETARG_C(i)) y = vtoflt(V, y);
  if (!ISNUM(x) && VI(x)->ty != TY_TAB && !VISOBJ(x)) return fail(V->R, "v:compare");
  if (V->R->why) return 0;
  if (VTURNED(GET_OPCODE(i))) { VR t = x; x = y; y = t; }
  return vevcall(V, pc, vbinevent(V, x, y, cond == VC_LT ? TM_LT : TM_LE), x, y, 0,
                 VF->scan->p->maxstacksize);
}

/* the comparison or test at 'pc' */
static int vcompare (VC *V, int pc) {
  TR *R = V->R;
  Instruction i = VF->code[pc];
  OpCode op = GET_OPCODE(i);
  int reg = op == OP_TESTSET ? GETARG_B(i) : GETARG_A(i), done, cond;
  int eq = (op == OP_EQ || op == OP_EQK || op == OP_EQI);
  int test = (op == OP_TEST || op == OP_TESTSET);
  VR x = RDW(reg), y;
  if ((eq || test) && (done = vcmpany(V, pc, x)) >= 0) return done;
  x = RDO(reg);
  if (test) return vtest(V, pc, x, vkbool(V, 1), VC_EQ);
  y = vright(V, i, 0);
  if (eq) {  /* one may be nil */
    int turned = (VI(y)->ty == TY_OPT);
    if (turned) { VR t = x; x = y; y = t; }
    if (VI(x)->ty == TY_OPT && visnil(V, y)) return vtest(V, pc, x, y, VC_EQ);
    if (VI(x)->ty == TY_OPT && VI(y)->ty == TY_TAB && (done = vcmpnil(V, pc, &x)) >= 0)
      return done;
    if (turned && !luaJ_mutated("t2.val.eqorder")) { VR t = x; x = y; y = t; }  /* ('__eq') */
  }
  x = vsome(V, x); y = vsome(V, y);
  if (!eq) (void)vnumbers(V, x, y);
  VDECIDED(x); VDECIDED(y);
  if (R->why) return 0;
  cond = eq ? VC_EQ : op == OP_LT || op == OP_LTI || op == OP_GTI ? VC_LT : VC_LE;
  if (eq && (VISOBJ(x) || VISOBJ(y))) vcmpobj(V, &x, &y);
  if (R->why) return 0;
  if (ISNUM(x) && ISNUM(y)) {
    if (VI(x)->ty != VI(y)->ty || VI(x)->ty == TY_MIX) {  /* as floats */
      VR tag;
      x = vfloatof(V, x, &V->st, pc, &tag); y = vfloatof(V, y, &V->st, pc, &tag);
      if (R->why) return 0;
      if (!luaJ_mutated("t2.val.exactcmp")) {  /* (as in 'vexacts') */
        if (!ISK(x)) VI(x)->exact = 1;
        if (!ISK(y)) VI(y)->exact = 1;
      }
    }
    if (VTURNED(op)) { VR t = x; x = y; y = t; }
  }
  else if (VI(x)->ty == TY_STR && VI(y)->ty == TY_STR) {
    vcmpstr(V, op, &x, &y); cond = VC_EQ;
  }
  else if (!eq) return vcmpevent(V, pc, x, y, cond);
  else if (VI(x)->ty != VI(y)->ty) { x = vkbool(V, 0); y = vkbool(V, 1); }
  else if (VI(x)->ty == TY_NIL) y = x;
  else if (x != y && VI(x)->ty == TY_TAB) return vcmptab(V, pc, x, y);
  else if (x != y && VI(x)->ty == TY_UD) return fail(R, "v:compare");  /* ('__eq') */
  return vtest(V, pc, x, y, cond);
}

/* operand C of a store */
VR voperandc (VC *V, Instruction i) {
  const TValue *k = &VF->scan->p->k[GETARG_C(i)];
  VR v = GETARG_k(i) ? vconstval(V, k) : RDW(GETARG_C(i));
  return VI(v)->ty == TY_WAYS ? v : vsome(V, v);  /* (any type: 'vsetany') */
}

/* register 'a' as a key */
static VR vkeyof (VC *V, int a) {
  VR r = RDW(a);
  return VI(r)->ty == TY_WAYS && vseveral(V) ? r : RD(a);
}

/* Does a loop over 'ipairs' look at each item, not at the number of those of one type?
   So if there are none yet, or a check of that failed, at its call 'pc' or its end */
unsigned char veach (VC *V, int pc, int end, VR t) {
  const Instruction *code = VF->code;
  TValue o;
  return vseen(V, t, 1, &o) == 0 || vfact(V, code + pc) || vfact(V, code + end);
}

/* The SETFIELD at 'pc' may be that of a constructor whose table has all its keys from
   the start: can the value be stored there?  It is no nil then ('luaJ_h_nilfield') */
static int vnotnew (VC *V, int pc) {
  Instruction i = VF->code[pc];
  VR v;
  if (luaJ_t1select(VF->scan->p)[pc].tpl == NULL || GETARG_k(i)) return 1;
  v = voperandc(V, i); VDECIDED(v);
  if (VI(v)->ty == TY_WAYS && vfact(V, VF->code + pc) == NULL) {
    vnotnil(V, v);
    return 1;
  }
  return !VMAYNIL(v) || luaJ_mutated("t2.val.nilfield");
}

/* one instruction */
static int vlower (VC *V, int pc) {
  TR *R = V->R;
  Instruction i = VF->code[pc];
  const TValue *k = VF->scan->p->k;
  VR *ra = &V->st.s[VF->off];
  VR t;
  int a = GETARG_A(i), b = getarg(i, POS_B, SIZE_B), c = getarg(i, POS_C, SIZE_C);
  VR r = 0;
  if (V->nobjs || GET_OPCODE(i) == OP_NEWTABLE) {
    int x = vlowobj(V, pc);
    if (x >= 0) return x;
  }
  switch (GET_OPCODE(i)) {
    case OP_MOVE: r = RDW(b); break;
    case OP_LOADI: r = vconstint(V, GETARG_sBx(i)); break;
    case OP_LOADF: r = vconstflt(V, cast_num(GETARG_sBx(i))); break;
    case OP_LOADK: r = vconstval(V, &k[GETARG_Bx(i)]); break;
    case OP_LOADFALSE: r = vkbool(V, 0); break;
    case OP_LOADTRUE: r = vkbool(V, 1); break;
    case OP_LFALSESKIP:
      ra[a] = vkbool(V, 0);
      vgoto(V, pc + 2, 0); V->dead = 1;
      return R->why == NULL;
    case OP_LOADNIL:
      r = vconstbits(V, TY_NIL, 0);
      while (b-- > 0) ra[a + b + 1] = r;
      break;
    case OP_NOT:
      r = RDO(b); VDECIDED(r);
      r = VI(r)->ty == TY_OPT ? PURE(VO_BXOR, TY_BOOL, VI(r)->b, vconstint(V, 1), 0) :
          VI(r)->ty != TY_BOOL ? vkbool(V, VI(r)->ty == TY_NIL) :
          ISK(r) ? vkbool(V, !KINT(r)) : PURE(VO_BXOR, TY_BOOL, r, vconstint(V, 1), 0);
      break;
    case OP_GETUPVAL: r = vupval(V, b, 0); break;
    case OP_SETUPVAL: vupval(V, b, RD(a)); return R->why == NULL;
    case OP_GETTABLE: r = vitem(V, RD(b), vkeyof(V, c), 0); break;
    case OP_GETI: r = vitem(V, RD(b), vconstint(V, c), 0); break;
    case OP_SETTABLE: vitem(V, RD(a), vkeyof(V, b), voperandc(V, i)); return R->why == NULL;
    case OP_SETI: vitem(V, RD(a), vconstint(V, b), voperandc(V, i)); return R->why == NULL;
    case OP_GETFIELD: r = vgetfield(V, RD(b), tsvalue(&k[c])); break;
    case OP_SETFIELD:
      if (!vnotnew(V, pc)) return fail(R, "v:nil field");
      vsetfield(V, RD(a), tsvalue(&k[b]), voperandc(V, i)); return R->why == NULL;
    case OP_VARARG: return vvarargs(V, i);
    case OP_GETVARG:
      if ((r = vgetextra(V, RD(c), 'n')) == 0) return fail(R, "v:vararg");
      break;
    case OP_SELF:
      t = RD(b); VDECIDED(t);
      r = vmethod(V, t, tsvalue(&k[c]));
      if (R->why) return 0;
      ra[a + 1] = t; break;
    case OP_GETTABUP: r = vgetfield(V, vupval(V, b, 0), tsvalue(&k[c])); break;
    case OP_SETTABUP:
      vsetfield(V, vupval(V, a, 0), tsvalue(&k[b]), voperandc(V, i)); return R->why == NULL;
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
      r = VI(r)->ty == TY_INT ? vintarith(V, VO_SUB, vconstint(V, 0), r)
                              : PURE(VO_NEG, TY_FLT, r, 0, 0);
      break;
    case OP_ADDI: r = varith(V, VO_ADD, RD(b), vconstint(V, GETARG_sC(i))); break;
    case OP_SHRI: r = varith(V, VO_SHR, RD(b), vconstint(V, GETARG_sC(i))); break;
    case OP_SHLI: r = varith(V, VO_SHL, vconstint(V, GETARG_sC(i)), RD(b)); break;
    case OP_BNOT: r = varith(V, VO_BXOR, RD(b), vconstint(V, -1)); break;
    case OP_POWK: r = vpow(V, RD(b), vconstval(V, &k[c])); break;
    case OP_POW: r = vpow(V, RD(b), RD(c)); break;
    case OP_CONCAT: r = vconcat(V, a, b); break;
    default: {
      static const unsigned char ops[] = {VO_ADD, VO_SUB, VO_MUL, VO_MOD, 0, VO_DIV,
        VO_IDIV, VO_BAND, VO_BOR, VO_BXOR, VO_SHL, VO_SHR};
      OpCode op = GET_OPCODE(i);
      if (op >= OP_ADDK && op <= OP_BXORK)
        r = varith(V, ops[op - OP_ADDK], RD(b), vconstval(V, &k[c]));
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
void vdropway (VC *V, int pc, int f) {
  int g = V->frame;
  for (;; g = V->frames[g].parent) {
    V->frames[g].seen[pc - V->frames[g].scan->head].alt = 0;
    if (g <= f) return;
    pc = V->frames[g].callpc;
  }
}

/* can this be a VO_T1 in an inlined function?  It goes on in one place, and leaves
   nothing behind that a return of the function has to end */
int vsimple (Instruction i) {
  OpCode op = GET_OPCODE(i);
  switch (op) {
    case OP_CALL: return GETARG_B(i) != 0 && GETARG_C(i) != 0;
    case OP_VARARG: return GETARG_C(i) != 0;
    case OP_SETLIST: return GETARG_vB(i) != 0;
    case OP_JMP: case OP_CLOSE: case OP_TBC: case OP_CLOSURE: case OP_VARARGPREP: return 0;
    default: return !VISCMP(op) && !VISLAST(op) && !VISMMBIN(op) &&
                    !(op >= OP_FORLOOP && op <= OP_TFORLOOP);
  }
}

/* the instruction in work is refused, for the reason 'why' or one that is known */
static int vrefuse (VC *V, const char *why) {
  if (why) V->R->why = why;
  V->refused = 1;
  return -1;
}

/* a loop without a counter begins at 'pc' */
static int vloophead (VC *V, int pc) {
  int b = V->st.block;
  if ((V->blocks[b].snap || b == 0) && (V->nblocks > 1 || pc != VF->scan->head || V->frame > 0)) {
    if ((V->st.block = (VR)newblock(V, b)) == 0) return 0;  /* (what is put before it has
                                                                its exit) */
    vfall(V, b, V->st.block);
  }
  return vopen(V, pc, -1, 0);
}

/* the end, at 'pc', of a turn of the loop from 'head', which has no counter */
static int vloopend (VC *V, int pc, int head, int *isnew) {
  pc = vback(V, pc, head, pc, -1, 0);
  *isnew = (pc == head);
  return pc;
}

/* is the instruction at 'pc' of the region's function to be done as in tier 1? */
static int vist1 (VC *V, int pc) {
  Instruction i = VF->code[pc];
  int t1 = V->tier1[pc - VF->scan->head];
  return (t1 & 1) || (t1 == 2 && !visfn(V, GETARG_A(i))) ||
         (vtakes(i) && V->st.open == VOPENMEM && GET_OPCODE(i) < OP_TAILCALL);
}

/* so it is */
static int vast1 (VC *V, int pc, int *isnew) {
  Instruction i = VF->code[pc];
  OpCode op = GET_OPCODE(i);
  if (!vtier1(V, pc)) return -1;
  if (op == OP_TFORLOOP) return vloopend(V, pc, pc + 1 - GETARG_Bx(i), isnew);
  if (op == OP_FORPREP || op == OP_TFORPREP) {
    *isnew = 1;
    if (!vopen(V, pc + 1, op == OP_FORPREP ? GETARG_A(i) : -1, 0)) return -1;
  }
  return pc + 1;
}

/* The call at 'pc' of a C function that gives a generic loop its iterator: 'pairs',
   'ipairs'.  0: it is a call as others are */
static int vforcall (VC *V, int pc, int *isnew) {
  int head = pc + 2 - VF->scan->head;
  int p = vpairs(V, GETARG_A(VF->code[pc]), GETARG_B(VF->code[pc]));
  if (p != 0) return p > 0 ? pc + 1 : vrefuse(V, NULL);
  if (VF->scan->kill[head] == ~(uint64_t)0) return 0;
  if (!vipairs(V, pc)) return vrefuse(V, NULL);
  if (VF->seen[head].each) return pc + 1;
  *isnew = 1;
  return pc + 2;
}

/* the TFORPREP at 'pc': on with the first turn of 'next' or 'ipairs', or with the call
   of a Lua function at the loop's end */
static int vforin (VC *V, int pc) {
  Instruction i = VF->code[pc];
  int a = GETARG_A(i);
  VR c, *ra = &V->st.s[VF->off + a];
  if (VI(RD(a))->ty == TY_CFN) {
    if (RD(a) == vconstbits(V, TY_CFN, ADDR(luaJ_ipairsaux))) return vlistturn(V, pc, a, 1);
    return vnextturn(V, pc, a, 1);
  }
  if ((V->frame == 0 && !visfn(V, a)) || VI(RD(a))->ty != TY_FN ||
      vtruth(V, c = RD(a + 3)) != 0) return vrefuse(V, "v:iterator");
  ra[3] = RD(a + 2); ra[2] = c;
  pc += 1 + GETARG_Bx(i);
  VF->seen[pc + 2 - GETARG_Bx(VF->code[pc + 1]) - VF->scan->head].peel = PEEL_CALL;
  return pc;
}

/* the FORLOOP at 'pc', or a TFORCALL of 'next' or 'ipairs' */
static int vnextloop (VC *V, int pc, int *isnew) {
  Instruction i = VF->code[pc];
  int a = GETARG_A(i), p, turn = (GET_OPCODE(i) == OP_FORLOOP);
  if (!turn) {
    const VSeen *seen = &VF->seen[pc + 2 - GETARG_Bx(VF->code[pc + 1]) - VF->scan->head];
    if (visnext(V, RD(a), NULL)) p = vnextturn(V, pc, a, 0);
    else if (seen->each) p = vlistturn(V, pc, a, 0);
    else if (V->loops[V->loop].run || seen->peel == PEEL_NOW) turn = 1;
    else return vrefuse(V, "v:iterator");  /* (another one before) */
  }
  if (turn) p = vturn(V, pc);
  *isnew = (p < pc);  /* (again from its start) */
  if (p > VF->scan->end && !V->dead) { vexit(V, p, EX_T1); V->dead = 1; }
  return p;
}

/* the call or tail call at 'pc' */
static int vcallat (VC *V, int pc) {
  int f = V->frame;
  if (V->st.open != VOPENMEM && vcall(V, pc))
    return V->frame == f ? pc + 1 : VF->nextra > 0;  /* (done: OP_VARARGPREP) */
  if (V->frame > 0 || GET_OPCODE(VF->code[pc]) == OP_CALL) return vrefuse(V, NULL);
  vcut(V, 0); V->R->why = NULL;
  return vlast(V, pc) ? pc + 1 : -1;
}

/* The GETFIELD, SELF or SETFIELD at 'pc' where '__index' or '__newindex' is a function:
   its call.  -1: it is none */
static int vfieldcall (VC *V, int pc) {
  Instruction i = VF->code[pc];
  int set = (GET_OPCODE(i) == OP_SETFIELD), a = GETARG_A(i);
  const TString *key = tsvalue(&VF->scan->p->k[set ? GETARG_B(i) : GETARG_C(i)]);
  VR t = RD(set ? a : GETARG_B(i)), v = set ? voperandc(V, i) : 0, fn;
  if (V->R->why) return 0;
  if ((fn = vindexer(V, t, key, v)) == 0) return -1;
  if (GET_OPCODE(i) == OP_SELF) V->st.s[VF->off + a + 1] = t;
  return vevcall(V, pc, fn, t, vkname(V, key), v, a);
}

/* the call of the metamethod of the instruction at 'pc', if it is one that calls Lua
   code and has one: 1, or 0: refused.  -1: it is none */
static int vmetacall (VC *V, int pc) {
  Instruction i = VF->code[pc], mm;
  switch (GET_OPCODE(i)) {
    case OP_GETFIELD: case OP_SELF: case OP_SETFIELD: return vfieldcall(V, pc);
    case OP_UNM: {
      VR t = RD(GETARG_B(i));
      if (VI(t)->ty != TY_TAB && !VISOBJ(t)) return -1;
      return vevcall(V, pc, vevent(V, t, TM_UNM), t, t, 0, GETARG_A(i));
    }
    default:
      mm = pc < VF->scan->end ? VF->code[pc + 1] : 0;
      if (!VISMMBIN(GET_OPCODE(mm)) ||
          (ISNUM(RD(GETARG_A(mm))) &&
           (GET_OPCODE(mm) != OP_MMBIN || ISNUM(RD(GETARG_B(mm)))))) return -1;
      return vopcall(V, pc + 1);
  }
}

/* Is an operand of the instruction at 'pc', in an inlined function, known to be nil?  That
   is an error or, more likely, a way that these arguments never take: the function of
   another call.  (Without this the whole outer call would be done as in tier 1) */
static int vnilop (VC *V, int pc) {
  Instruction i = VF->code[pc], mm = pc < VF->scan->end ? VF->code[pc + 1] : 0;
  OpCode op = GET_OPCODE(i), m = GET_OPCODE(mm);
  VR x, y;
  if (V->frame == 0) return 0;
  if (VISMMBIN(m)) {
    x = RDW(GETARG_A(mm)); y = m == OP_MMBIN ? RDW(GETARG_B(mm)) : x;
  }
  else if (op == OP_GETTABLE || op == OP_GETI || op == OP_GETFIELD || op == OP_SELF ||
           op == OP_UNM || op == OP_LEN) x = y = RDW(GETARG_B(i));
  else return 0;
  if (VI(x)->ty == TY_TAB || VI(y)->ty == TY_TAB) return 0;  /* (it may have a metamethod) */
  return (VI(x)->ty == TY_NIL && !(VGUESSED(x) && VI(x)->guess == 0)) ||
         (VI(y)->ty == TY_NIL && !(VGUESSED(y) && VI(y)->guess == 0));
}

/* The instruction at 'pc', where a way leads; where to go on, which is 0 in a function
   that is inlined there; or -1.  '*isnew': the loop there was opened */
static int vinstr (VC *V, int pc, int *isnew) {
  VFrame *F = VF;
  Instruction i = F->code[pc];
  OpCode op = GET_OPCODE(i);
  const TRFact *fact;
  int p, end = F->scan->lend[pc - F->scan->head];
  if (end && !*isnew && GET_OPCODE(F->code[end]) != OP_FORLOOP &&
      F->seen[pc - F->scan->head].peel != PEEL_NOW && !vloophead(V, pc)) return -1;
  *isnew = V->refused = 0;
  /* (for when it is refused later) */
  vremember(V, &V->loops[V->frame == 0 ? 0 : VMAXLOOP + F->depth]);
  if (op != OP_JMP) vsnapnow(V);  /* (early: before there are values between instructions) */
  if ((p = viserror(V, pc) || vnilop(V, pc)) || vneverread(V, pc)) {  /* (the last learns) */
    vexit(V, pc, p ? EX_T1 : EX_GUARD); V->dead = 1;
    return pc + 1;
  }
  if (V->frame == 0 && vist1(V, pc)) return vast1(V, pc, isnew);
  if ((fact = vfact(V, F->code + pc)) != NULL && vnolearn(fact) &&
      !(V->frame == 0 && VISEND(op) && V->loops[V->loop].mem)) {
    p = vrefuse(V, "v:failed");
    if (op == OP_FORLOOP) V->refused = 0;
    return p;
  }
  switch (op) {
    case OP_JMP:
      p = vahead(V, pc + 1 + GETARG_sJ(i), pc);
      if (p <= pc) return vloopend(V, pc, p, isnew);
      vgoto(V, p, 0); V->dead = 1;
      return pc + 1;
    case OP_LT: case OP_LE: case OP_EQ: case OP_EQK: case OP_EQI: case OP_LTI:
    case OP_LEI: case OP_GTI: case OP_GEI: case OP_TEST: case OP_TESTSET:
      p = V->frame;
      if (!vcompare(V, pc)) return vrefuse(V, NULL);
      return V->frame == p ? pc + 1 : 0;
    case OP_FORPREP:
      if (!vforprep(V, pc)) return vrefuse(V, NULL);
      if (V->dead) return pc + 1;
      *isnew = 1;
      return vopen(V, pc + 1, GETARG_A(i), 0) ? pc + 1 : -1;
    case OP_TFORPREP: return vforin(V, pc);
    case OP_TFORLOOP:  /* (only ways where there is a value come here) */
      if (visnil(V, RD(GETARG_A(i) + 3))) return vrefuse(V, "v:iterator");
      return vloopend(V, pc, pc + 1 - GETARG_Bx(i), isnew);
    case OP_TFORCALL:
      if (VI(RD(GETARG_A(i)))->ty == TY_FN) return vcall(V, pc) ? 0 : vrefuse(V, NULL);
      return vnextloop(V, pc, isnew);
    case OP_FORLOOP: return vnextloop(V, pc, isnew);
    case OP_RETURN: case OP_RETURN0: case OP_RETURN1:
      return (V->frame == 0 ? vlast(V, pc) : vreturn(V, pc)) ? pc + 1 : -1;
    case OP_CALL: case OP_TAILCALL:
      if (GET_OPCODE(F->code[pc + 1]) == OP_TFORPREP &&
          VI(RD(GETARG_A(i)))->ty == TY_CFN && (p = vforcall(V, pc, isnew)) != 0) return p;
      return vcallat(V, pc);
    case OP_MMBIN: case OP_MMBINI: case OP_MMBINK: case OP_EXTRAARG: return pc + 1;
    case OP_VARARG: {
      VR v = vselect(V, pc);
      if (v == 0) break;
      V->st.s[F->off + GETARG_A(i) - 2] = v;
      return pc + 2;  /* (the call is done, too) */
    }
    default:
      if ((p = vmetacall(V, pc)) >= 0) return p ? 0 : vrefuse(V, NULL);
  }
  return vlower(V, pc) ? pc + 1 : vrefuse(V, NULL);
}

/* The region begins in a loop with a counter, or in one of 'next' or 'ipairs': that is
   opened, and '*isnew'.  Others are opened at their first instruction */
static int vbegin (VC *V, int *isnew) {
  TR *R = V->R;
  const VScan *S = VF->scan;
  const Instruction *end = &S->p->code[S->end];
  int a = GETARG_A(*end), isnext;
  const TRFact *o;
  if (S->lend[0] != S->end) return 1;
  if (GET_OPCODE(*end) == OP_FORLOOP) { *isnew = 1; return vopen(V, S->head, a, 0); }
  if (GET_OPCODE(*end) != OP_TFORLOOP || ttisLclosure(frameval(R, a))) return 1;
  isnext = ttislcf(frameval(R, a)) && fvalue(frameval(R, a)) == luaJ_next;
  o = vfact(V, end - 1);
  vremember(V, &V->loops[0]);
  V->pc = S->end - 1;  /* (what fails here is about that) */
  if (S->kill[0] != ~(uint64_t)0 && !(o != NULL && vnolearn(o)) &&
      (isnext ? vinpairs(V, a) : vinlist(V, a, GETARG_C(end[-1])))) {
    *isnew = !isnext && !VF->seen[0].each;
    return 1;
  }
  R->why = NULL;
  vcut(V, 0); vsettier1(V, S->end, 1);
  *isnew = 1;
  return vopen(V, S->head, -1, 0);
}

/* no way leads to 'pc': if a loop ends there, it did not come to that */
static void vunreached (VC *V, int pc) {
  Instruction i = VF->code[pc];
  OpCode op = GET_OPCODE(i);
  int head = op == OP_FORLOOP || op == OP_TFORLOOP ? pc + 1 - GETARG_Bx(i) :
             op == OP_JMP && GETARG_sJ(i) < 0 ? vahead(V, pc + 1 + GETARG_sJ(i), pc) : pc + 1;
  if (head <= pc) VF->seen[head - VF->scan->head].peel = PEEL_NONE;
}

/* slots are read, and their types checked, before the first effect of an era */
static void vslotsfirst (VC *V) {
  int s;
  for (s = 0; s <= V->neras; s++) {
    VBlock *B = &V->blocks[V->eras[s].block];
    int effects = 0;
    VR r, next, prev = 0, at = 0;
    for (r = B->first; r; r = next) {
      int op = VI(r)->op;
      next = VI(r)->next;
      if (VISEFF(op) || (op >= VO_PUT && op <= VO_T1)) effects = 1;
      else if (effects && op >= VO_SLOT && op <= VO_SLOTI) {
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
}

/* All instructions from the region's first on, in their order; those of an inlined
   function where it is called */
int vbuild (VC *V) {
  TR *R = V->R;
  int pc = VF->scan->head, s, f, isnew = 0;
  V->nir = 2; V->nsnaps = 1; V->nblocks = 0;  /* (1: given after a failure) */
  memset(&V->eras[0], 0, sizeof(VEra)); V->eras[0].snap = V->eras[0].from = 1;
  memset(V->ir, 0, 2 * sizeof(VIns)); V->example[0] = V->example[1] = NULL;
  for (s = V->top; s < VFLD; s++) V->st.s[s] = VDEAD;
  V->nobnames = VFLD;
  (void)newblock(V, 0);
  (void)vsnap(V, pc, &V->st);  /* (number 1: at the entry) */
  V->st.snap = V->blocks[0].snap = 1;
  VI(append(V, VO_LITTER, 0, 0, 0, 0, -1, 0))->exit = 1;
  if (!vbegin(V, &isnew)) return 0;
  for (;;) {
    if (pc > VF->scan->end) {
      if (!V->dead) return fail(R, "v:end");
      if (V->frame == 0) break;
      pc = VF->backpc; V->frame = VF->back;  /* (all its returns were seen) */
      pc += (VF->seen[pc - VF->scan->head].alt == 0);  /* (else on with the next function) */
      continue;
    }
    V->pc = pc;
    if (V->frame == 0) R->pc = pc;
    while (V->loop && vleaves(V, V->loop, pc)) V->loop = V->loops[V->loop].outer;  /* (no
                                                               way reached its end) */
    if (!varrive(V, pc)) return 0;
    if (V->dead) { vunreached(V, pc++); continue; }
    if (VF->way && !VF->way[pc]) { vnoway(V); pc++; continue; }  /* (more than that) */
    f = V->frame;
    s = vinstr(V, pc, &isnew);
    if (V->redo) {
      vdropway(V, V->pc, V->loops[V->redo].frame);
      R->why = NULL;
      s = vreopen(V, V->redo); isnew = 1; f = V->frame;
      if (s < 0 && (V->refused = f > 0)) { pc = VF->callpc; f = VF->parent; }
    }
    if (s < 0 || R->why) { V->frame = f; s = vrefused(V, pc, &isnew); }
    if ((pc = s) < 0) return 0;
  }
  vslotsfirst(V);
  return 1;
}

#endif
