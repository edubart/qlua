/*
** $Id: ljit_v_code.c $
** The region compiler (ljit_v.h): from values to items of code
** See Copyright Notice in lua.h
*/

#define ljit_v_code_c

#include "lprefix.h"

#include "lua.h"

#include "ljit.h"

#if defined(LUA_USE_JIT)

#include "ljit_v.h"


#define VT1PC(k)	((k) & 0x1ffffff)
#define VT1FR(k)	((k) >> 25)

/* load what lives in memory, or store it there: pointers as integers, for the
   slots above the frame are no part of it */
int vget (VC *V, VR v, int d) {
  TR *R = V->R;
  return slotitem(R, stidx(VISFLT(v) ? "t2_lmf_%d" : "t2_lmi_%d", d),
                  -1 - V->loc[v]) >= 0 ? d : -1;
}

/* the number in register 'd' to slot 's', in the era 'e' */
static int vputslot (VC *V, int ty, int d, int s, int e) {
  int k = s - V->top;
  if (k < 0 || k >= 64 || !(V->er[e].bare >> k & 1)) return storeslot(V->R, ty, d, s);
  return slotitem(V->R, stidx(ty == TY_FLT ? "t2_smf_%d" : "t2_smi_%d", d), s) >= 0;
}

/* what an earlier call left in such slots may be the tag of an object, and the
   collector looks at them when they are in the frame of a later one */
static int vbare (VC *V, int e) {
  uint64_t m = V->er[e].bare;
  int k;
  for (k = 0; m != 0; k++, m >>= 1)
    if ((m & 1) && slotitem(V->R, JIT_ST_tr_nil, V->top + k) < 0) return 0;
  return 1;
}

static int vput (VC *V, VR v, int d) {
  return vputslot(V, VISFLT(v) ? TY_FLT : TY_INT, d, -1 - V->loc[v], V->bl[VI(v)->block].era);
}

/* the integer or pointer 'v' in a register: its own, or 'scr' */
int vireg (VC *V, VR v, int scr) {
  TR *R = V->R;
  if (ISK(v)) return kitem(R, stidx("t2_imov_%d_k", scr), pooli(R, KINT(v))) ? scr : -1;
  if (VHASREG(v)) return V->loc[v];
  return vget(V, v, scr);
}

int vfreg (VC *V, VR v, int scr) {
  TR *R = V->R;
  if (ISK(v)) return kitem(R, stidx("t2_fmov_%d_k", scr), poolf(R, knum(V, v))) ? scr : -1;
  if (VHASREG(v)) return V->loc[v];
  return vget(V, v, scr);
}

/* the exit with 'sn' */
Ref vexitref (VC *V, int sn, int kind) {
  TR *R = V->R;
  Exit *x;
  VSnap *s = &V->sn[sn];
  if (kind == EX_GUARD && s->x >= 0) return ref(K_EXIT, s->x);
  GROW(R, R->exits, R->nexits, R->maxexits, Exit, ref(K_EXIT, -1))
  x = &R->exits[R->nexits];
  memset(x, 0, sizeof(*x));
  x->kind = kind; x->pc = s->pc; x->item = -1;
  x->sn = sn; x->pushed = R->pop;
  if (kind == EX_GUARD) s->x = R->nexits;
  return ref(K_EXIT, R->nexits++);
}

/* the way out with 'sn' for a check or a way that failed: it says which one it was */
Ref vwhyref (VC *V, int sn, uint64_t why) {
  TR *R = V->R;
  int k;
  Exit *x;
  if (why == 0) return ref(K_EXIT, -1);
  for (k = R->nexits - 1; k >= 0 && k > R->nexits - 8; k--)
    if (R->exits[k].why == why && R->exits[k].sn == sn) return ref(K_EXIT, k);
  GROW(R, R->exits, R->nexits, R->maxexits, Exit, ref(K_EXIT, -1))
  x = &R->exits[R->nexits];
  memset(x, 0, sizeof(*x));
  x->kind = EX_GUARD; x->pc = V->sn[sn].pc; x->item = -1;
  x->sn = sn; x->why = why;
  return ref(K_EXIT, R->nexits++);
}

/* a template for slot 's' and a tag */
static int vtagitem (TR *R, int st, int s, int tag) {
  int it = slotitem(R, st, s);
  if (it < 0) return 0;
  R->items[it].baked = 1; R->items[it].bn[0].off = (uint32_t)tag;
  return 1;
}

/* value 'v' to slot 'slot' */
int vtoslot (VC *V, VR v, int slot) {
  TR *R = V->R;
  int d, ty = VI(v)->ty;
  if (slot & VSPARE) slot = (slot & (VTAGOF | VISOF)) | (V->top + (slot & 0xff));
  if (ty == TY_WAYS) {
    if ((d = slotitem(R, JIT_ST_MOVE, slot)) < 0) return 0;
    R->items[d].rb = SLOTS(-1 - V->loc[v]);
    return 1;
  }
  if (slot & (VTAGOF | VISOF)) {
    if (ISK(v) ? !kitem(R, stidx("t2_imov_%d_k", d = ISCR), pooli(R, KINT(v))) :
        (d = vireg(V, v, ISCR)) < 0) return 0;
    return slotitem(R, stidx(slot & VISOF ? "tm_vnil_%d" : "tm_vint_%d", d),
                    slot & (VTAGOF - 1)) >= 0;
  }
  if (!ISNUM(v)) {  /* (a boolean is all in its tag) */
    int k = VNOWHERE(v), tag = vtags[ty];
    uint64_t c = k && ISK(v) ? V->kv[VI(v)->k] : 0;
    if (ty == TY_NIL) return slotitem(R, JIT_ST_tr_nil, slot) >= 0;
    if (k && ty == TY_STR) tag = ctb(((const GCObject *)(uintptr_t)c)->tt);
    if (k && ty == TY_BOOL) tag = LUA_VFALSE | (int)c << 4;
    if (!k && (d = vireg(V, v, ISCR)) < 0) return 0;
    if ((d = slotitem(R, k ? JIT_ST_tm_vputk : stidx(ty == TY_STR ? "tm_vputs_%d" :
                      ty == TY_BOOL ? "tm_vputb_%d" : "tm_vputp_%d", d), slot)) < 0) return 0;
    R->items[d].baked = 1; R->items[d].bn[0].off = (uint32_t)tag;
    R->items[d].pc0 = c;
    return 1;
  }
  if (VNOWHERE(v)) {
    if ((d = slotitem(R, VISFLT(v) ? JIT_ST_tr_setf : JIT_ST_tr_seti, slot)) < 0)
      return 0;
    R->items[d].pc0 = R->items[d].pc1 = ISK(v) ? V->kv[VI(v)->k] : 0;
  }
  else if (V->need[v] == 1) {
    int sum = VSUM(VI(v)), rest;
    VR w = sum ? VI(v)->a : v;
    if ((rest = V->need[w] == 1) != 0) {
      if ((d = vireg(V, VI(w)->c, ISCR)) < 0 || !movereg(R, TY_INT, ISCR, d)) return 0;
      w = VI(w)->d;
    }
    if ((d = slotitem(R, VHASREG(w) ? stidx(rest ? "tm_vrest_5_%d" : "t2_sts_%d", V->loc[w]) :
                         rest ? JIT_ST_tm_vrest_5_m : JIT_ST_t2_sts_m, slot)) < 0) return 0;
    if (!VHASREG(w)) R->items[d].rb = SLOTS(-1 - V->loc[w]);
    R->items[d].ko = (uint32_t)((sum ? KINT(VI(v)->b) : 0) + 127);
  }
  else if ((d = VISFLT(v) ? vfreg(V, v, 7) : vireg(V, v, ISCR)) < 0 ||
           !storeslot(R, ty, d, slot)) return 0;
  return 1;
}

/* the place of what is at 'j' in the exit 's', from the first object on ... */
static int vobat (const VC *V, const VSnap *s, int j) {
  const VSlot *e = &V->se[s->at];
  int k = 0, n = 0;
  while (e[k].s != VS_OBJ) k++;
  if (j < k) return -1;
  for (; k < j; k++) n += e[k].s == VS_OBJ || !(e[k].s & VTAGOF);
  return n;
}

/* ... and what has the object 'r' there ('j': a slot, or a field) gets it; they are in
   the slots from 'area' on */
static int vobcopy (VC *V, const VSnap *s, VR r, int area, int j) {
  int k = 0, first = vobat(V, s, j);
  Item *t;
  while (V->se[s->at + k].s != VS_OBJ || V->se[s->at + k].v != r) k++;
  if (!(t = item(V->R, JIT_ST_t2_movemem))) return 0;
  t->ra = SLOTS(first < 0 ? V->se[s->at + j].s : area + first);
  t->rb = SLOTS(area + vobat(V, s, k));
  return 1;
}

static int vexitcode (VC *V, Exit *x) {
  TR *R = V->R;
  const VSnap *s = &V->sn[x->sn];
  const Proto *p = V->fr[s->f].sc->p;
  const Instruction *u = p->code + s->pc;
  int j, k, o = -1, area = V->top + V->nspill, at = area;
  Item *t;
  x->item = R->nitems;
  R->pc = R->h;
  if (x->why) {
    Ref on = vexitref(V, x->sn, EX_GUARD);
    if (on.v < 0 || !(t = item(R, JIT_ST_tr_why))) return 0;
    t->pc0 = x->why; t->pc1 = ADDR(&R->r->why); t->target = on;
    return 1;
  }
  for (j = 0; j < s->n; j++) {
    int slot = V->se[s->at + j].s;
    VR v = V->se[s->at + j].v;
    if (slot == VS_OBJ) { o = j; slot = at++; }
    else if (o >= 0) slot = slot & VTAGOF ? VTAGOF + at - 1 : at++;  /* a field */
    if (VI(v)->ty != TY_OBJ) { if (!vtoslot(V, v, slot)) return 0; }
    else if (o >= 0 && slotitem(R, JIT_ST_tr_nil, slot) < 0) return 0;  /* (not yet) */
  }
  /* objects, those in fields first, then the slots that have them */
  for (j = o < 0 ? s->n : 0; j < s->n && V->se[s->at + j].s != VS_OBJ; j++) ;
  for (; j < s->n; j = k) {
    for (k = j + 1; k < s->n && V->se[s->at + k].s != VS_OBJ; k++)
      if (VISOBJ(V->se[s->at + k].v) &&
          !vobcopy(V, s, V->se[s->at + k].v, area, k)) return 0;
    if (!vobmake(V, V->se[s->at + j].v, area + vobat(V, s, j), &V->se[s->at + j + 1],
                 k - j - 1, at)) return 0;
  }
  for (j = 0; o >= 0 && V->se[s->at + j].s != VS_OBJ; j++)
    if (VISOBJ(V->se[s->at + j].v) && !vobcopy(V, s, V->se[s->at + j].v, area, j)) return 0;
  if (R->usesci && newitem(R, JIT_ST_tr_ci) < 0) return 0;
  if (x->kind == EX_GUARD) {
    TRGuard *g = (TRGuard *)calloc(1, sizeof(TRGuard));
    if (g == NULL) return fail(R, "out of memory");
    g->r = R->r; g->v = R->v; g->next = R->v->guards; R->v->guards = g;
    g->pc = u;
    g->fslot = x->pushed ? V->fr[s->f].off : 0;  /* (where the slots of 'ci' begin) */
    g->slot = V->fr[s->f].off - g->fslot;  /* (R[0] of the function of 'pc' from there) */
    if (!(t = item(R, JIT_ST_tr_deopt))) return 0;
    t->pc1 = ADDR(g);
    t->target = ref(K_ITEM, R->nitems);
  }
  if (!x->pushed && !vpush(V, s->f, s->open)) return 0;
  if (s->open && slotitem(R, JIT_ST_tr_settop, s->open - V->fr[s->f].off) < 0) return 0;
  if (V->fr[s->f].pcall) {  /* the rest of it, in C and with a handler */
    if (!(t = item(R, JIT_ST_tr_pcrest))) return 0;
    t->pc0 = ADDR(u);
    return 1;
  }
  if (x->room) {  /* for the frames and values in memory */
    if (!(t = item(R, JIT_ST_tr_moreroom))) return 0;
    t->pc0 = ADDR(u + 1);
    t->a = (uint32_t)luaP_isIT(*u);
    t->pc1 = ADDR(R->r);
    t->cs = (uint32_t)x->room;
    t->x0 = t->cont = ref(K_ITEM, R->nitems);
  }
  if (o >= 0) {  /* a collection may be due */
    if (!(t = item(R, JIT_ST_tr_gcstep))) return 0;
    t->pc0 = ADDR(u + 1); t->a = (uint32_t)luaP_isIT(*u);
    t->x0 = t->cont = ref(K_ITEM, R->nitems);
    if (x->kind != EX_INTERP) {
      t->cont = ref(K_ITEM, R->nitems + 1);
      if (!(t = item(R, JIT_ST_exit))) return 0;
      t->pc0 = ADDR(u);
    }
  }
  if (!(t = item(R, x->kind == EX_INTERP ? JIT_ST_exit : JIT_ST_t2_jmp))) return 0;
  t->target.kind = K_ABS;
  t->pc0 = x->kind == EX_INTERP ? ADDR(u) : ADDR(luaJ_pcaddr(p, s->pc));
  return 1;
}

/* the instruction at 'pc' as in tier 1; 'to': where a comparison goes */
static int vt1code (VC *V, int k, int to, int open, int kind, const Proto *q) {
  TR *R = V->R;
  int pc = VT1PC(k);
  const VFrame *F = &V->fr[VT1FR(k)];
  const JitPcInfo *pi = &luaJ_t1select(F->sc->p)[pc];
  OpCode op = GET_OPCODE(F->code[pc]);
  int it, n = VISCMP(op) ? pc + 2 : to >= 0 ? pc + 1 : VISLAST(op) ? pc :
      luaJ_t1target(F->sc->p, pc, op == OP_TFORPREP ? JIT_HOLE_TARGET : JIT_HOLE_CONT);
  int post = pi->post, st = pi->st;
  Item *t;
  if (st == JIT_ST_VARARG__sel) st = JIT_ST_VARARG__hid;  /* (the call comes, too) */
  if (kind) st = kind == 2 ? JIT_ST_tr_callself : JIT_ST_tr_call;
  R->pc = pc;
  if (open && slotitem(R, JIT_ST_tr_settop, open) < 0) return 0;
  if (R->usesci && newitem(R, JIT_ST_tr_ci) < 0) return 0;
  V->f = VT1FR(k);
  if (!vpush(V, V->f, 0) || (it = newitem(R, st)) < 0) return 0;
  R->pop = V->f;  /* (exits and items have the frames) */
#define ATPC(pc,kind)	vexitref(V, vempty(V, pc), kind)
  t = &R->items[it];
  if (kind) {
    Instruction i = F->code[pc];
    t->ra = SLOTS(GETARG_A(i)); t->rb = SLOTS(GETARG_B(i));
    t->a = SLOTS(q->maxstacksize); t->cs = (uint32_t)GETARG_C(i);
    t->pc0 = ADDR(F->code + pc + 1); t->pc1 = ADDR(q->jit_entry);
  }
  else { t->t1 = F->sc->p; t->t1pc = pc; }
  t->x0 = ATPC(pc, EX_INTERP);
  t->x1 = ATPC(n == pc + 2 ? pc + 1 : n, EX_INTERP);
  t->x2 = ATPC(VISCMP(op) ? pc + 2 : n, EX_INTERP);
  t->cont = t->skip = t->target = t->xt = ref(K_ITEM, it + 1);
  if (to >= 0) {
    t->target = ref(K_STUB, to);
    t->xt = ATPC(luaJ_t1target(F->sc->p, pc, JIT_HOLE_TARGET), EX_INTERP);
  }
  else if (op >= OP_ADDI && op <= OP_SHR) t->target = ATPC(pc + 1, EX_T1);  /* (its
                                                                metamethod) */
  if (kind == 2) t->target = ref(K_ITEM, 0);
  if (post != JIT_ST_NONE) {
    if (newitem(R, post) < 0) return 0;
    t = &R->items[it + 1];
    t->t1 = F->sc->p; t->t1pc = pc; t->x1 = ATPC(pc + 1, EX_INTERP);
    t[-1].post = ref(K_ITEM, it + 1); t[-1].cont = ref(K_ITEM, it + 2);
  }
  if (op >= OP_SETTABUP && op <= OP_SETFIELD) {  /* a table may have grown, and the calls
                                       that collect in tier 1 may be compiled here */
    if (!(t = item(R, JIT_ST_tr_gcstep))) return 0;
    t->pc0 = ADDR(F->code + pc + 1);
    t->x0 = ATPC(pc + 1, EX_INTERP); t->cont = ref(K_ITEM, R->nitems);
  }
  R->pop = 0;
  for (; F->parent >= 0; F = &V->fr[F->parent]) {
    if (!(t = item(R, JIT_ST_tr_pop))) return 0;
    t->rb = SLOTS(F->off - V->fr[F->parent].off);
  }
  return R->why == NULL;
}

/* the integer operation 'i' in register 'd' */
static int vintop (VC *V, const VIns *i, int d) {
  static const char *const names[] = {"add", "sub", "mul", "", "mod", "idiv", "band",
    "bor", "bxor", "shl", "shr"};
  TR *R = V->R;
  const char *op = names[i->op <= VO_SHR ? i->op - VO_ADD : 0];
  int shift = (i->op == VO_SHL || i->op == VO_SHR) && i->b;
  int a, b;
  if ((i->op == VO_ADD || i->op == VO_LAST) && ISK(i->b) &&
      KINT(i->b) == (int)KINT(i->b)) {
    Item *t;
    if ((a = vireg(V, i->a, ISCR)) < 0 ||
        !(t = item(R, stidx("t2_iop_add_%d_%d_k", d, a)))) return 0;
    t->a = (uint32_t)KINT(i->b);
    return 1;
  }
  if (!shift && (i->op == VO_NEG || i->op == VO_SHL || i->op == VO_SHR || ISK(i->b))) {
    if ((a = vireg(V, i->a, d)) < 0 || !movereg(R, TY_INT, d, a)) return 0;
    if (i->op == VO_NEG) return newitem(R, stidx("t2_ineg_%d", d)) >= 0;
    if (i->op == VO_SHL) return shiftk(R, "shl", d, i->k);
    if (i->op == VO_SHR) return shiftk(R, "shr", d, i->k);
    if (i->op == VO_MOD || i->op == VO_IDIV) return idivk(R, i->op == VO_MOD, d, KINT(i->b));
    return kitem(R, stidx("t2_iop_%s_%d_k", op, d), pooli(R, KINT(i->b)));
  }
  b = VHASREG(i->b) ? V->loc[i->b] : -1;
  if ((b == d && i->a != i->b) || (b < 0 && shift && d != ISCR)) {
    if (i->op == VO_SUB || i->op == VO_MOD || i->op == VO_IDIV || shift)
      return vintop(V, i, ISCR) && movereg(R, TY_INT, d, ISCR);
    if ((a = vireg(V, i->a, ISCR)) < 0) return 0;
    return newitem(R, stidx("t2_iop_%s_%d_%d", op, d, a)) >= 0;
  }
  if ((a = vireg(V, i->a, d)) < 0 || !movereg(R, TY_INT, d, a)) return 0;
  if (b < 0) return slotitem(R, stidx("t2_iop_%s_%d_m", op, d), -1 - V->loc[i->b]) >= 0;
  return newitem(R, stidx("t2_iop_%s_%d_%d", op, d, b)) >= 0;
}

/* Fd := Fa op the second operand of 'i' */
static int vfop (VC *V, const VIns *i, int d, int a) {
  static const char *const names[] = {"add", "sub", "mul", "div", "", "idiv"};
  const char *op = names[i->op - VO_ADD];
  TR *R = V->R;
  if (ISK(i->b)) {
    lua_Number n = knum(V, i->b);
    if (i->op == VO_MUL && n == 2)
      return newitem(R, stidx("t2_fop_add_%d_%d_%d", d, a, a)) >= 0;
    if (i->op == VO_DIV && ispow2f(n)) { op = "mul"; n = 1 / n; }
    return kitem(R, stidx("t2_fop_%s_%d_%d_k", op, d, a), poolf(R, n));
  }
  if (!VHASREG(i->b))
    return slotitem(R, stidx("t2_fop_%s_%d_%d_m", op, d, a), -1 - V->loc[i->b]) >= 0;
  return newitem(R, stidx("t2_fop_%s_%d_%d_%d", op, d, a, V->loc[i->b])) >= 0;
}

static int vfltop (VC *V, const VIns *i, int d) {
  TR *R = V->R;
  int a;
  if (i->op == VO_I2F)
    return (a = vireg(V, i->a, ISCR)) >= 0 &&
           newitem(R, stidx("t2_fcvt_%d_%d", d, a)) >= 0;
  if (i->op == VO_NEG)
    return (a = vfreg(V, i->a, d)) >= 0 && movereg(R, TY_FLT, d, a) &&
           newitem(R, stidx("t2_fneg_%d", d)) >= 0;
  if ((a = vfreg(V, i->a, 7)) < 0) return 0;
  if (i->op == VO_IDIV)  /* (its templates work there) */
    return movereg(R, TY_FLT, 7, a) && vfop(V, i, 7, 7) && movereg(R, TY_FLT, d, 7);
  return vfop(V, i, d, a);
}

/* a place in memory: '*t' its base, 'n' the name of its index */
static int vplace (VC *V, VR a, VR neg, int *t, char *n) {
  *t = vireg(V, a, ISCR);
  n[0] = 'k'; n[1] = 0;
  if (neg) {
    int r = vireg(V, neg, 7);
    if (r < 0) return 0;
    n[0] = (char)('0' + r);
  }
  return *t >= 0;
}

/* and of VO_STAG */
static int vstagcode (VC *V, const VIns *i) {
  TR *R = V->R;
  int tag = i->ty == TY_NIL ? LUA_VNIL : vtags[i->ty], known = ISK(i->c), a, c;
  char n[2];
  Item *t;
  if (i->ty == TY_BOOL && known) tag = KINT(i->c) ? LUA_VTRUE : LUA_VFALSE;
  else if (i->ty == TY_STR && known) tag = ctb(((const GCObject *)V->ex[i->c])->tt);
  else if (i->ty == TY_BOOL || i->ty == TY_STR) {  /* from the value */
    if ((c = vireg(V, i->c, ISCR)) < 0 || (a = vireg(V, i->a, 7)) < 0 ||
        newitem(R, stidx(i->ty == TY_STR ? "tm_vtagofs_5_%d" : "tm_vtagofb_5_%d", c)) < 0)
      return 0;
    n[0] = 'k'; n[1] = 0;
    if (i->b && !ISK(i->b)) {
      if ((c = vireg(V, i->b, VHASREG(i->a) ? 7 : 6)) < 0) return 0;
      n[0] = (char)('0' + c);
    }
    if (!(t = item(R, stidx("tm_vputb_5_%s_%d", n, a)))) return 0;
    t->a = (uint32_t)i->k;
    return 1;
  }
  if (!vplace(V, i->a, i->b, &a, n) || !(t = item(R, stidx("tm_vputt_%s_%d", n, a))))
    return 0;
  t->a = (uint32_t)i->k; t->baked = 1; t->bn[0].off = (uint32_t)tag;
  return 1;
}

static int vbarrcode (VC *V, const VIns *i) {
  int c = i->a && i->b && !ISK(i->b);  /* (register 7 is only for values in memory) */
  int a = i->a ? vireg(V, i->a, c || !i->b ? ISCR : 7) : 0, b = i->b ? vireg(V, i->b, c ? 7 : ISCR) : 0;
  Item *t;
  if (a < 0 || b < 0) return 0;
  if (i->k == VB_WATCH) return newitem(V->R, stidx("tm_vwatch_%d", a)) >= 0;
  if (i->k == VB_TABLE) return newitem(V->R, stidx("tm_vbarr_%d_%d", b, a)) >= 0;
  if (!(t = item(V->R, stidx("tm_vbaru_%d", b)))) return 0;
  t->uvb = UPVOFF(i->k);
  return 1;
}

static int vinscode (VC *V, VR r) {
  TR *R = V->R;
  const VIns *i = VI(r);
  Item *t = NULL;
  int mem = V->loc[r] < 0 && V->loc[r] != VNOLOC;
  int d = !mem ? V->loc[r] : VISFLT(r) ? 7 : ISCR, a, b, c, k, ok = 1, any;
  char n[2];
  switch (i->op) {
#if defined(LUAJ_T2CHECK)
    case VO_VERIFY: return vverifycode(V, r);
#endif
    case VO_SLOT: case VO_TMP:
      k = i->op == VO_TMP ? VTMPAT(V, i) : i->k;
      if (i->op == VO_TMP && (i->k & 3) == 1) goto number;
      if (i->op == VO_TMP && (i->k & 3) == 2) goto some;
      if (i->ty <= TY_TAB)
        ok = exititem(R, slotitem(R, stidx("t2_ld%c_%d", "?ift"[i->ty], d), k),
                      vcheckref(V, i));
      else {
        ok = vtagitem(R, VEITHER(i->ty) ? JIT_ST_tm_vise : JIT_ST_tm_vis, k,
                      vtags[i->ty]);
        if (!ok || !exititem(R, R->nitems - 1, vcheckref(V, i))) return 0;
        if (i->ty == TY_NIL) return 1;
        if (i->ty == TY_BOOL)
          ok = slotitem(R, JIT_ST_tm_vbool_5, k) >= 0 && movereg(R, TY_INT, d, ISCR);
        else ok = slotitem(R, stidx("t2_lmi_%d", d), k) >= 0;
      }
      if (mem && -1 - V->loc[r] == k) return ok;
      t = NULL;
      break;
    case VO_SLOTN:
      k = i->k;
    number:
      ok = exititem(R, slotitem(R, JIT_ST_tm_vslotn, k), vcheckref(V, i)) &&
           movereg(R, TY_FLT, d, 7);
      break;
    case VO_SLOTV:
      k = i->k;
     some:
      ok = slotitem(R, stidx(VISFLT(r) ? "t2_lmf_%d" : "t2_lmi_%d", d), k) >= 0;
      break;
    case VO_SLOTIS: case VO_TMPIS:
      ok = vtagitem(R, JIT_ST_tm_vslotis_5, i->op == VO_TMPIS ? V->top : i->k,
                    vtags[i->op == VO_TMPIS ? i->k : i->c]) &&
           exititem(R, R->nitems - 1, vcheckref(V, i)) && movereg(R, TY_INT, d, ISCR);
      break;
    case VO_SLOTI: case VO_TMPI:
      ok = slotitem(R, JIT_ST_tm_vsloti_5, i->op == VO_TMPI ? VTMPAT(V, i) : i->k) >= 0 && movereg(R, TY_INT, d, ISCR);
      break;
    case VO_MTOF:
      ok = slotitem(R, JIT_ST_tm_vmtof_5, VTMPAT(V, i)) >= 0 &&
           exititem(R, R->nitems - 1, vcheckref(V, i)) && movereg(R, TY_INT, d, ISCR);
      break;
    case VO_SLOTA:
      if ((k = slotitem(R, JIT_ST_MOVE, V->top + (int)i->d)) < 0) return 0;
      R->items[k].rb = SLOTS(i->k);
      return 1;
    case VO_ANYEQ:
      if (!vtagitem(R, JIT_ST_tm_vanyeq_5, -1 - V->loc[i->a],
                    ctb(((const TString *)V->ex[i->b])->tt))) return 0;
      R->items[R->nitems - 1].pc0 = V->kv[VI(i->b)->k];
      ok = movereg(R, TY_INT, d, ISCR);
      break;
    case VO_FIX:
      if ((a = vfreg(V, i->a, 7)) < 0 || (b = vireg(V, i->b, ISCR)) < 0 ||
          !movereg(R, TY_FLT, k = (a == d) ? d : 7, a) ||
          !(t = item(R, stidx("tm_vfix_%d_%d", k, b)))) return 0;
      t->x0 = vcheckref(V, i); t = NULL;
      ok = movereg(R, TY_FLT, d, k);
      break;
    case VO_ADD: case VO_SUB: case VO_MUL: case VO_DIV: case VO_MOD: case VO_IDIV:
    case VO_BAND: case VO_BOR: case VO_BXOR: case VO_SHL: case VO_SHR: case VO_NEG:
    case VO_I2F: case VO_LAST:
      ok = VISFLT(r) ? vfltop(V, i, d) : vintop(V, i, d); break;
    case VO_LIB: case VO_LIBX: ok = vlibcode(V, r, d); break;
    case VO_NEW: if (!vnewcode(V, r, d)) return 0; break;
    case VO_STAG: return vstagcode(V, i);
    case VO_BARR: return vbarrcode(V, i);
    case VO_RAND: ok = vrandcode(V, i, d); break;
    case VO_ARG: return vargcode(V, i, i->k);
    case VO_FAST: ok = vfastcode(V, r, d); break;
    case VO_BYTE:
      if ((a = vireg(V, i->a, ISCR)) < 0 || !movereg(R, TY_INT, ISCR, a)) return 0;
      n[0] = 'k'; n[1] = 0;
      if (!ISK(i->b)) {
        if ((b = vireg(V, i->b, 7)) < 0) return 0;
        n[0] = (char)('0' + b);
      }
      if (!(t = item(R, stidx("tm_vbyte_5_%d_%s", d, n)))) return 0;
      t->a = (uint32_t)(i->k + (ISK(i->b) ? KINT(i->b) : 0));
      break;
    case VO_NEXTRA:
      if (!item(R, stidx("tm_vnextra_%d", d))) return 0;
      break;
    case VO_UPV:
      if (!(t = item(R, stidx("tm_vupv_%d", d)))) return 0;
      t->uvb = UPVOFF(i->k); break;
    case VO_PTR:
      if ((a = vireg(V, i->a, ISCR)) < 0 ||
          !(t = item(R, stidx("tm_vgeti_%d_k_%d", d, a)))) return 0;
      t->a = (uint32_t)i->k; break;
    case VO_SOME:
      if ((a = vireg(V, i->a, d)) < 0 || !movereg(R, TY_INT, d, a)) return 0;
      break;
    case VO_FUN:
      if (!kitem(R, stidx("t2_imov_%d_k", d), pooli(R, KINT(i->a)))) return 0;
      break;
    case VO_LEN:
      if ((a = vireg(V, i->a, ISCR)) < 0) return 0;
      ok = exititem(R, newitem(R, stidx("tm_vlen_%d_%d", d, a)),
                    vcheckref(V, i));
      break;
    case VO_LOAD: case VO_ITEMT:
      if (i->op == VO_ITEMT && i->d && VI(i->d)->next == r && VI(i->d)->exact &&
          V->need[i->d] >= 2) {
        ok = movereg(R, TY_INT, d, ISCR); break;  /* (that has just loaded it) */
      }
      if (i->ty == TY_BOOL || i->op == VO_ITEMT) {
        if (!vplace(V, i->a, i->b, &a, n) ||
            !(t = item(R, stidx(i->op == VO_LOAD ? "tm_vgetb_5_%s_%d" : "tm_vgett_5_%s_%d",
                                n, a)))) return 0;
        t->a = (uint32_t)(i->op == VO_LOAD || i->k < VFIELD ? i->k :
                          i->k - VFIELD + (int)offsetof(TValue, tt_));
        ok = movereg(R, TY_INT, d, ISCR); break;
      }
      if (!vplace(V, i->a, i->c, &a, n) ||
          !(t = item(R, stidx(VISFLT(r) ? "tm_vgetf_%d_%s_%d" : "tm_vgeti_%d_%s_%d",
                              d, n, a)))) return 0;
      t->a = (uint32_t)i->k; break;
    case VO_STORE:
      if (!vplace(V, i->a, i->d, &a, n)) return 0;
      d = i->ty == TY_FLT ? vfreg(V, i->c, 7) :
          vireg(V, i->c, a != ISCR ? ISCR : i->d && n[0] == '7' ? 6 : 7);
      if (d < 0) return 0;
      if (!(t = item(R, stidx(i->ty == TY_FLT ? "tm_vputf_%d_%s_%d" :
                              "tm_vputi_%d_%s_%d", d, n, a)))) return 0;
      t->a = (uint32_t)i->k;
      return 1;
    case VO_ITEMN:
      if (!vplace(V, i->a, i->b, &a, n) ||
          !(t = item(R, stidx(i->exact ? "tm_vnum_5_%d_%s_%d" : "tm_vnumf_%d_%s_%d",
                              d, n, a)))) return 0;
      t->a = (uint32_t)(i->k >= VFIELD ? i->k - VFIELD : -i->k * 8);
      t->ko = (uint32_t)(i->k >= VFIELD ? i->k - VFIELD + (int)offsetof(TValue, tt_) :
                         i->k - 1 + (int)sizeof(unsigned));
      if (i->exact) t->x0 = vcheckref(V, i);
      t = NULL;
      break;
    case VO_GETA:
      if (!vplace(V, i->a, i->b, &a, n) ||
          !(t = item(R, stidx(VISFLT(r) ? "tm_vgetaf_%s_%d" : "tm_vgetai_5_%s_%d", n, a))))
        return 0;
      t->a = (uint32_t)(i->k - 1); t->x0 = vcheckref(V, i); t = NULL;
      ok = movereg(R, i->ty, d, VISFLT(r) ? 7 : ISCR);
      break;
    case VO_GET:
      if (i->c) {
        if ((a = vireg(V, i->a, 7)) < 0) return 0;
        any = VI(i->c)->ty == TY_WAYS;
        if (!ISK(i->c) && !any &&
            ((c = vireg(V, i->c, ISCR)) < 0 || !movereg(R, TY_INT, ISCR, c))) return 0;
        if (!(t = item(R, stidx(ISK(i->c) ? "tm_vgetf_5_%d" : any ? "tm_vgetw_%d" :
                              VI(i->c)->ty == TY_STR ? "tm_vgets_5_%d" : "tm_vgetv_5_%d",
                              a)))) return 0;
        if (ISK(i->c)) t->pc0 = l_castS2U(KINT(i->c));
        if (any) t->rb = SLOTS(-1 - V->loc[i->c]);
      }
      else if (!vplace(V, i->a, i->b, &a, n) ||
               !(t = item(R, stidx("tm_vget_%s_%d", n, a)))) return 0;
      if (!i->c) t->a = (uint32_t)(i->k - 1);
      t->ra = SLOTS(V->top);
      t->x0 = vexitref(V, i->d, EX_T1);
      return 1;
    case VO_SET:
      if (i->c) {
        any = VI(i->c)->ty == TY_WAYS;
        if ((!any && ((c = vireg(V, i->c, ISCR)) < 0 || !movereg(R, TY_INT, ISCR, c))) ||
            (a = vireg(V, i->a, 7)) < 0 ||
            !(t = item(R, stidx(any ? "tm_vsetw_%d" : VI(i->c)->ty == TY_STR ?
                                "tm_vsets_5_%d" : "tm_vsetv_5_%d", a)))) return 0;
        if (any) t->rb = SLOTS(-1 - V->loc[i->c]);
      }
      else if (!vplace(V, i->a, i->b, &a, n) ||
          !(t = item(R, stidx("tm_vset_%s_%d", n, a)))) return 0;
      if (!i->c) t->a = (uint32_t)(i->k - 1);
      t->ra = SLOTS(V->top);
      t->x1 = vexitref(V, i->d, EX_T1);
      return 1;
    case VO_GROW:
      if (!vplace(V, i->a, i->b, &a, n) ||
          !(t = item(R, stidx("tm_grow_%s_%d", n, a)))) return 0;
      t->a = (uint32_t)i->k;
      t->baked = 1; t->bn[0].off = vtags[i->ty] & 0x0f;
      t->x1 = vexitref(V, i->d, EX_T1);
      break;
    case VO_PUTNUM:
      if (i->ty == TY_WAYS) {
        if ((a = vireg(V, i->a, ISCR)) < 0 || !movereg(R, TY_INT, ISCR, a) ||
            (k = slotitem(R, JIT_ST_tm_vputa_5, -1 - V->loc[i->c])) < 0) return 0;
        t = &R->items[k];
        goto numat;
      }
      n[0] = 'k'; n[1] = 0;
      if (i->b) {
        if ((b = vireg(V, i->b, 7)) < 0) return 0;
        n[0] = (char)('0' + b);
      }
      if ((a = vireg(V, i->a, INMEM(i->b) ? 6 : 7)) < 0 ||
          (c = vireg(V, i->c, ISCR)) < 0 || !movereg(R, TY_INT, ISCR, c) ||
          (d = vfreg(V, i->d, 7)) < 0 ||
          !(t = item(R, stidx("tm_vputn_5_%d_%s_%d", d, n, a)))) return 0;
    numat:
      t->a = (uint32_t)(i->k >= VFIELD ? i->k - VFIELD : -i->k * 8);
      t->ko = (uint32_t)(i->k >= VFIELD ? i->k - VFIELD + (int)offsetof(TValue, tt_) :
                         i->k - 1 + (int)sizeof(unsigned));
      return 1;
    case VO_BOUND: case VO_TAG:
      if (!vplace(V, i->a, i->b, &a, n) ||
          !(t = item(R, stidx(i->op == VO_BOUND ? "tm_vbnd_%s_%d" :
                              i->op == VO_TAG && VEITHER(i->ty) ? "tm_vtage_%s_%d" : "tm_vtag_%s_%d",
                              n, a)))) return 0;
      t->a = (uint32_t)i->k;
      if (i->op == VO_TAG) { t->baked = 1; t->bn[0].off = vtags[i->ty]; }
      break;
    case VO_ALL:
      k = i->k == VALLK(1, 1) && i->b == 0;  /* from the first one on */
      if (!k) {
        b = i->b ? vireg(V, i->b, ISCR) :
            kitem(R, stidx("t2_imov_%d_k", ISCR), pooli(R, 0)) ? ISCR : -1;
        if (b < 0 || !movereg(R, TY_INT, ISCR, b)) return 0;
      }
      if ((a = vireg(V, i->a, 7)) < 0) return 0;
      n[0] = 'k'; n[1] = 0;
      if (!ISK(i->c)) {
        if ((c = vireg(V, i->c, VHASREG(i->a) ? 7 : 6)) < 0) return 0;
        n[0] = (char)('0' + c);
      }
      if (!(t = item(R, stidx("tm_vall%s%s_%d_%s", VEITHER(i->ty) ? "e" : "",
                              k ? "0" : i->k >> 8 == 1 && !ISK(i->c) ? "1_5" : "_5",
                              a, n)))) return 0;
      if (ISK(i->c)) t->kc = pooli(R, KINT(i->c));
      t->ko = (uint32_t)(i->k & 255); t->a = (uint32_t)(i->k >> 8);
      t->pc1 = vtags[i->ty] * (uint64_t)0x0101010101010101u;
      t->x1 = vwhyref(V, i->d, vwhy(V, i) | OWN_FAR);
      break;
    case VO_SAME:
      if ((k = slotitem(R, JIT_ST_tm_vsame_5, -1 - V->loc[i->a])) < 0) return 0;
      R->items[k].rb = SLOTS(-1 - V->loc[i->b]);
      R->items[k].x0 = vcheckref(V, i);
      ok = movereg(R, TY_INT, d, ISCR);
      break;
    case VO_ATIS: case VO_ATTAG:
      c = i->op == VO_ATIS;
      if ((a = vireg(V, i->a, ISCR)) < 0 || (c && ((b = vireg(V, i->b, 7)) < 0 ||
                                                   !movereg(R, TY_INT, ISCR, a))) ||
          !(t = item(R, c ? stidx("tm_vatis_5_%d", b) :
                       stidx("tm_vat%s_%d", i->k == TY_NIL ? "nil" : VEITHER(i->k) ? "tage" : "tag", a)))) return 0;
      t->ra = SLOTS(V->top); t->baked = 1; t->bn[0].off = vtags[i->k];
      if (c) t->pc0 = ADDR(V->ex[VI(i->a)->b]);
      t->x0 = vcheckref(V, i);
      if (!c) return 1;
      if (!movereg(R, TY_INT, d, ISCR)) return 0;
      t = NULL;
      break;
    case VO_FIND: {
      const TString *s = VI(i->b)->ty == TY_STR && ISK(i->b) ?
                         (const TString *)V->ex[i->b] : NULL;
      int obj = VI(i->b)->ty != TY_STR;
      if (s && s->tt == LUA_VSHRSTR) {
        if ((a = vireg(V, i->a, 7)) < 0 ||
            !(t = item(R, stidx("tm_vfindk_5_%d", a)))) return 0;
        t->pc0 = ADDR(s); t->ko = s->hash; t->pc1 = ADDR(&G(R->L)->nilvalue);
        if (!movereg(R, TY_INT, d, ISCR)) return 0;
        t = NULL;
        break;
      }
      if ((b = vireg(V, i->b, ISCR)) < 0 || !movereg(R, TY_INT, ISCR, b) ||
          (a = vireg(V, i->a, 7)) < 0 ||
          !(t = item(R, stidx(obj ? "tm_vfindp_5_%d" : "tm_vfind_5_%d", a)))) return 0;
      if (obj) { t->baked = 1; t->bn[0].off = vtags[VI(i->b)->ty]; }
      else t->x0 = vcheckref(V, i);
      t->pc1 = ADDR(&G(R->L)->nilvalue);
      if (!movereg(R, TY_INT, d, ISCR)) return 0;
      t = NULL;
      break;
    }
    case VO_RUN:
      b = i->b == 0 ? -1 : vireg(V, i->b, ISCR);
      if (b < 0 || !movereg(R, TY_INT, ISCR, b) || (a = vireg(V, i->a, 7)) < 0 ||
          !(t = item(R, stidx(VEITHER(i->k) ? "tm_vrune_5_%d" : "tm_vrun_5_%d", a)))) return 0;
      t->baked = 1; t->bn[0].off = vtags[i->k];
      t->x0 = vcheckref(V, i);
      if (!movereg(R, TY_INT, d, ISCR)) return 0;
      t = NULL;
      break;
    case VO_NOPAIRS:
      if ((a = vireg(V, i->a, 7)) < 0 ||
          !(t = item(R, stidx("tm_vnopairs_%d", a)))) return 0;
      t->x0 = vcheckref(V, i);
      return 1;
    case VO_NEXTK:
      if ((a = vireg(V, i->a, 7)) < 0 ||
          !(t = item(R, stidx("tm_vnextk_5_%d", a)))) return 0;
      t->ra = SLOTS(-1 - V->loc[i->b]); t->rb = SLOTS(V->top + (int)i->k);
      t->x0 = vexitref(V, i->d, EX_T1);
      if (!movereg(R, TY_INT, d, ISCR)) return 0;
      t = NULL;
      break;
    case VO_NEXT: case VO_NODE:
      if ((i->op == VO_NEXT &&
           ((b = vireg(V, i->b, ISCR)) < 0 || !movereg(R, TY_INT, ISCR, b))) ||
          (a = vireg(V, i->a, 7)) < 0 ||
          !(t = item(R, stidx(i->op == VO_NODE ? "tm_vnode_5_%d" : i->ty == TY_POS ?
                              "tm_vnexth_5_%d" : "tm_vnexta_5_%d", a)))) return 0;
      if (i->op == VO_NODE) t->ra = SLOTS(i->k);
      t->x0 = vcheckref(V, i);
      if (!movereg(R, TY_INT, d, ISCR)) return 0;
      t = NULL;
      break;
    case VO_ITEM:
      if ((b = vireg(V, i->b, ISCR)) < 0 || (a = vireg(V, i->a, 7)) < 0 ||
          !(t = item(R, stidx("tm_vitem_%d_%d", b, a)))) return 0;
      t->ra = SLOTS(i->k); break;
    case VO_NODUE: {
      Ref x = vexitref(V, i->d, EX_INTERP);
      if (x.v < 0 || !(t = item(R, JIT_ST_tr_nodue))) return 0;
      t->x0 = x;
      return 1;
    }
    case VO_CCALLS: if (!(t = item(R, JIT_ST_tr_ccalls))) return 0; break;
    case VO_CLOSED:
      if ((b = slotitem(R, JIT_ST_tr_noclose, i->k)) < 0) return 0;
      t = &R->items[b]; break;
    case VO_LID:
      if ((a = vireg(V, i->a, ISCR)) < 0 ||
          !(t = item(R, stidx("tm_lid_%d", a)))) return 0;
      t->a = (uint32_t)i->k; break;
    case VO_KEY:
      if ((a = vireg(V, i->a, ISCR)) < 0 ||
          !(t = item(R, stidx("tm_vkey_%d", a)))) return 0;
      t->a = (uint32_t)i->k >> 8; t->baked = 1; t->bn[0].off = (uint32_t)i->k & 255;
      t->pc0 = (uint64_t)KINT(i->b); break;
    case VO_ROOM: {
      const VFrame *F = &V->fr[V->sn[i->d].f];  /* the exit's */
      Ref x = vexitref(V, i->d, EX_T1);
      if (x.v < 0 || !(t = item(R, stidx("t2_room_%d", i->k + 1)))) return 0;
      R->exits[x.v].room = NEEDROOM(V->calltop + LUA_MINSTACK - F->off,
                                    i->k - F->depth + 1);
      t->a = SLOTS(V->calltop + LUA_MINSTACK); t->x0 = x;
      return 1;
    }
    case VO_BELOW:
      if ((b = vireg(V, i->b, ISCR)) < 0 || (a = vireg(V, i->a, b == ISCR ? 7 : ISCR)) < 0 ||
          !(t = item(R, stidx("tm_vbelow_%d_%d", a, b)))) return 0;
      t->a = (uint32_t)i->k; break;
    case VO_FIT:
      if (i->b ? (a = vfreg(V, i->a, 7)) < 0 || (b = vireg(V, i->b, ISCR)) < 0 ||
                 !(t = item(R, stidx("tm_vfitf_%d_%d", a, b)))
               : (a = vireg(V, i->a, ISCR)) < 0 ||
                 !(t = item(R, stidx("tm_vfiti_%d", a)))) return 0;
      break;
    case VO_NZ:
      if ((a = vireg(V, i->a, ISCR)) < 0 ||
          !(t = item(R, stidx("t2_idivchk_%d", a)))) return 0;
      break;
    case VO_IS: case VO_GE: {
      const char *cc = i->op == VO_GE ? "lt" : i->k ? "eq" : "neq";
      if (ISK(i->a)) ok = (b = vireg(V, i->b, ISCR)) >= 0 &&
                          kitem(R, stidx("t2_icmp_%s_k_%d", cc, b), pooli(R, KINT(i->a)));
      else if ((a = vireg(V, i->a, ISCR)) < 0) return 0;
      else if (ISK(i->b)) ok = kitem(R, stidx("t2_icmp_%s_%d_k", cc, a), pooli(R, KINT(i->b)));
      else ok = (b = vireg(V, i->b, a == ISCR ? 7 : ISCR)) >= 0 &&
                newitem(R, stidx("t2_icmp_%s_%d_%d", cc, a, b)) >= 0;
      if (ok) R->items[R->nitems - 1].target = vcheckref(V, i);
      return ok;
    }
    case VO_LEADS:
      if (!(t = vleads(V, i))) return 0;
      break;
    case VO_UPS: case VO_NUPS:
      if ((a = vireg(V, i->a, ISCR)) < 0 ||
          !(t = item(R, stidx(i->op == VO_UPS ? "tm_vups_%d" : "tm_vnups_%d", a))))
        return 0;
      t->rb = SLOTS(i->op == VO_UPS ? i->k : V->fr[0].sc->p->maxstacksize); break;
    case VO_SELF:
      if ((a = vireg(V, i->a, ISCR)) < 0 || !(t = item(R, stidx("tm_vself_%d", a)))) return 0;
      break;
    case VO_FROOM: return vroom(V, V->er[V->bl[i->block].era].depth, i->d);
    case VO_ANY: return 1;
    case VO_EXTRA:
      return (a = vireg(V, i->a, ISCR)) >= 0 && movereg(R, TY_INT, ISCR, a) &&
             slotitem(R, JIT_ST_tm_vextra_5, V->top + (i->k & 0xff)) >= 0;
    case VO_PUT: return vtoslot(V, i->a, i->k);
    case VO_COPY:
      if (i->a) {
        if ((a = vireg(V, i->a, ISCR)) < 0 || !movereg(R, TY_INT, ISCR, a) ||
            (d = slotitem(R, JIT_ST_tm_vgetn_5, V->top + (i->k & 0xff))) < 0) return 0;
        R->items[d].a = i->d ? (uint32_t)offsetof(Node, u.key_val) : 0;
        R->items[d].ko = i->d ? (uint32_t)offsetof(Node, u.key_tt) :
                                (uint32_t)offsetof(TValue, tt_);
        return 1;
      }
      if ((d = slotitem(R, JIT_ST_MOVE, i->k & VSPARE ? V->top + (i->k & 0xff) : i->k)) < 0)
        return 0;
      R->items[d].rb = SLOTS(i->d == VSPARE ? V->top : i->d);
      return 1;
    case VO_T1: {
      const VBlock *B = &V->bl[i->block];
      return vt1code(V, i->k, B->term == VT_T1 ? B->succ[1] : -1, i->c, i->ty,
                     (const Proto *)V->ex[r]);
    }
    default: return fail(R, "v:operation");
  }
  if (!ok) return 0;
  if (t && VISCHK(i->op)) t->x0 = vcheckref(V, i);
  if (mem) return vput(V, r, d);
  return 1;
}

/* the values of block 'to' that depend on the way: all at once, from 'b' */
static int vmoves (VC *V, int b, int to) {
  TR *R = V->R;
  struct { VR v, src; int to, from; } m[2 * VNAMES];
  int n = 0, k, j, d, f, way = V->bl[to].pred[0] != b;
  VR r;
#define PLACE(r)	/* a register, a float one, a slot; or -1: a constant */  \
	(ISK(r) ? -1 : !VHASREG(r) ? 63 - V->loc[r] : V->loc[r] + (VISFLT(r) ? 32 : 0))
#define PLACETY(p)	((p) >= 32 ? TY_FLT : TY_INT)
  for (r = V->bl[to].phi; r; r = VI(r)->next) {
    VR s = way ? VI(r)->b : VI(r)->a;
    if (V->need[r] < 2 || s == r || s == 0 || PLACE(s) == PLACE(r)) continue;
    if (n == 2 * VNAMES) return fail(R, "v:moves");
    m[n].v = r; m[n].src = s; m[n].to = PLACE(r); m[n++].from = PLACE(s);
  }
  while (n > 0) {
    for (k = 0; k < n; k++) {  /* one whose place no other needs */
      for (j = 0; j < n; j++)
        if (j != k && m[j].from == m[k].to) break;
      if (j == n) break;
    }
    if (k == n) {  /* only circles: one of registers before one of slots alone */
      for (k = n - 1; k > 0 && m[k].to >= 64; k--) ;
      d = m[k].to;
      for (j = 0; m[j].from != d; j++) ;
      f = VISFLT(m[j].src);  /* what is there goes to a scratch register */
      if (d >= 64) {
        if (slotitem(R, f ? JIT_ST_t2_lmf_7 : JIT_ST_t2_lmi_5, d - 64) < 0) return 0;
      }
      else if (!movereg(R, PLACETY(d), f ? 7 : ISCR, d & 31)) return 0;
      for (j = 0; j < n; j++)
        if (m[j].from == d) m[j].from = f ? 32 + 7 : ISCR;
    }
    d = m[k].from;
    f = VISFLT(m[k].v);
    if (m[k].to < 64) {
      int reg = m[k].to & 31;
      if (d >= 0 && d < 64) { if (!movereg(R, PLACETY(d), reg, d & 31)) return 0; }
      else if ((f ? vfreg(V, m[k].src, reg) : vireg(V, m[k].src, reg)) < 0) return 0;
    }
    else if (d >= 64) {
      Item *t = item(R, f ? JIT_ST_t2_movemem_f : JIT_ST_t2_movemem_i);
      if (t == NULL) return 0;
      t->ra = SLOTS(m[k].to - 64); t->rb = SLOTS(d - 64);
    }
    else {
      if (d < 0) {  /* (no circle is open yet, as each is closed before the next) */
        d = f ? 32 + 7 : ISCR;
        if ((f ? vfreg(V, m[k].src, 7) : vireg(V, m[k].src, ISCR)) < 0) return 0;
      }
      if (!vputslot(V, PLACETY(d), d & 31, m[k].to - 64, V->bl[to].era)) return 0;
    }
    m[k] = m[--n];
  }
  return 1;
}

/* may the moves to the next turn, from 'b', come before the test for the end? */
static int vearly (VC *V, int b, int to) {
  int p = V->bpos[b];
  VR r, u;
  for (r = V->bl[to].phi; r; r = VI(r)->next) {
    if (V->need[r] < 2 || VI(r)->b == 0 || VI(r)->b == r ||
        V->loc[VI(r)->b] == V->loc[r]) continue;
    for (u = 1; u < V->n; u++)
      if (V->loc[u] == V->loc[r] && VISFLT(u) == VISFLT(r) && V->pos[u] < p &&
          V->end[u] > p) return 0;
  }
  return 1;
}

/* the comparison 'i' at the end of 'B' */
static int vcmpcode (VC *V, const VBlock *B, const VIns *i) {
  static const char *const names[] = {"nlt", "nle", "neq", "lt", "le", "eq"};
  TR *R = V->R;
  const char *c = names[i->k + 3 * B->likely];
  int a, b, it;
  if (VISFLT(i->a)) {
    if ((a = vfreg(V, i->a, 7)) < 0 || !movereg(R, TY_FLT, 7, a)) return 0;
    if (ISK(i->b)) it = kitem(R, stidx("t2_fcmp_%s_7_k", c), poolf(R, knum(V, i->b)));
    else if (VHASREG(i->b)) it = newitem(R, stidx("t2_fcmp_%s_7_%d", c, V->loc[i->b])) >= 0;
    else it = slotitem(R, stidx("t2_fcmp_%s_7_m", c), -1 - V->loc[i->b]) >= 0;
  }
  else if (ISK(i->a)) {
    if ((b = vireg(V, i->b, ISCR)) < 0) return 0;
    it = kitem(R, stidx("t2_icmp_%s_k_%d", c, b), pooli(R, KINT(i->a)));
  }
  else {
    if ((a = vireg(V, i->a, ISCR)) < 0) return 0;
    if (ISK(i->b)) it = kitem(R, stidx("t2_icmp_%s_%d_k", c, a), pooli(R, KINT(i->b)));
    else {
      if ((b = vireg(V, i->b, 7)) < 0) return 0;
      it = newitem(R, stidx("t2_icmp_%s_%d_%d", c, a, b)) >= 0;
    }
  }
  if (!it) return 0;
  R->items[R->nitems - 1].target = ref(K_STUB, B->succ[!B->likely]);
  return 1;
}

/* add 'k' to 'v' where it lives */
static int vstep (VC *V, VR v, int k) {
  TR *R = V->R;
  int d = V->loc[v], it = VHASREG(v) ? newitem(R, stidx("t2_iop_add_%d_%d_k", d, d)) :
                          slotitem(R, JIT_ST_t2_iincm, -1 - d);
  if (it < 0) return 0;
  R->items[it].a = (uint32_t)k;
  return 1;
}

/* the check that block 'B' ends with, together with the load of the boolean that it
   is about and the comparison of that; that load, if the check is elsewhere; or 0 */
static VR vtested (VC *V, const VBlock *B) {
  const VIns *c = VI(B->last), *i, *j;
  VR r, tag = 0, load = 0;
  if (B->term != VT_CMP || c->k != VC_EQ || !ISK(c->b) || VI(c->a)->op != VO_LOAD ||
      VI(c->a)->ty != TY_BOOL || V->end[c->a] > V->pos[B->last]) return 0;
  for (r = B->first; r != B->last; r = VI(r)->next)
    if (V->need[r] >= 2 && VI(r)->op != VO_NOP) { tag = load; load = r; }
  i = VI(load); j = VI(tag);
  if (load != c->a) return 0;
  return tag && j->op == VO_TAG && j->a == i->a && j->b == i->b && j->k == i->k ? tag : load;
}

/* block 'b'; '*next': the one that comes after it */
static int vblockcode (VC *V, int b, int *next) {
  TR *R = V->R;
  VBlock *B = &V->bl[b];
  int to = B->succ[0], it;
  Item *t;
  VR r, tested = vtested(V, B);
  *next = -1;
  R->stubs[b] = R->nitems;
  if (V->er[B->era].block == b && V->er[B->era].call &&
      !vroom(V, 0, V->er[B->era].snap)) return 0;
  if (V->er[B->era].block == b && !luaJ_mutated("t2.val.bare") && !vbare(V, B->era)) return 0;
  for (r = B->first; r && r != tested; r = VI(r)->next)
    if (V->need[r] >= 2 && VI(r)->op < VO_CMP &&
        VI(r)->op != VO_NOP && !vinscode(V, r)) return 0;
  switch (B->term) {
    case VT_EXIT: {
      const VSnap *s = &V->sn[B->snap];
      return jump(R, B->kind != EX_GUARD ? vexitref(V, B->snap, B->kind) :
                     vwhyref(V, B->snap, vwaykey(V, s->f, s->pc)));
    }
    case VT_T1: *next = to; return 1;
    case VT_LAST: return 1;
    case VT_CMP:
      *next = B->succ[B->likely];
      if (tested) {
        const VIns *i = VI(tested);
        char n[2];
        int a, is = KINT(VI(B->last)->b) == B->likely;
        if (!vplace(V, i->a, i->b, &a, n) ||
            !(t = item(R, stidx(i->op == VO_TAG ? "tm_vtstb_%c_%s_%d" : "tm_vtstc_%c_%s_%d",
                                is ? 'y' : 'n', n, a)))) return 0;
        t->a = (uint32_t)i->k;
        if (i->op == VO_TAG) t->x0 = vcheckref(V, i);
        t->target = ref(K_STUB, B->succ[!B->likely]);
        return 1;
      }
      return vcmpcode(V, B, VI(B->last));
    case VT_LOOP: {
      const VIns *i = VI(B->last);
      int early = vearly(V, b, to);
      if (!exititem(R, newitem(R, JIT_ST_t2_poll), vexitref(V, B->snap, EX_INTERP)) ||
          (early && !vmoves(V, b, to))) return 0;
      if (VHASREG(i->a) && i->b && VHASREG(i->b)) {
        if (!(t = item(R, stidx("tm_vloop_%d_%d", V->loc[i->a], V->loc[i->b])))) return 0;
        t->a = (uint32_t)i->k;
      }
      else {
        if ((i->b && !vstep(V, i->b, i->k)) ||
            (VHASREG(i->a) ? newitem(R, stidx("tm_vcount_%d", V->loc[i->a])) :
             slotitem(R, JIT_ST_tm_vcount_m, -1 - V->loc[i->a])) < 0) return 0;
        t = &R->items[R->nitems - 1];
      }
      t->target = ref(K_STUB, early ? to : V->nb + V->bl[to].loop);
      *next = B->succ[1];
      return 1;
    }
    default:
      if (to > b) {
        if (!vmoves(V, b, to)) return 0;
        if (R->stubs[to] >= 0) return jump(R, ref(K_STUB, to));
        *next = to;
        return 1;
      }
      if ((it = newitem(R, JIT_ST_t2_poll)) < 0 || !vmoves(V, b, to)) return 0;
      if (it == R->nitems - 1) {  /* (the jump back is part of it) */
        R->items[it].st = JIT_ST_t2_pollj; R->items[it].target = ref(K_STUB, to);
        return jump(R, vexitref(V, B->snap, EX_INTERP));
      }
      R->items[it].x0 = vexitref(V, B->snap, EX_INTERP);
      return jump(R, ref(K_STUB, to));
  }
}

int vcode (VC *V) {
  TR *R = V->R;
  int b, k, next = 0, all = V->nb + V->nl + 1;
  R->role = R->pop = 0; R->pc = R->h;
  if ((R->stubs = (int *)tmemraw(R, (size_t)all * sizeof(int))) == NULL) return 0;
  for (k = 0; k < all; k++) R->stubs[k] = -1;
  if ((b = newitem(R, JIT_ST_t2_count)) < 0) return 0;
  R->items[b].pc1 = ADDR(&R->r->nentry);
  if (!vroom(V, 0, 1)) return 0;
  for (k = 0; k < V->nb; ) {  /* the likely way first */
    if (next < 0 || R->stubs[next] >= 0) {
      if (R->stubs[k] >= 0 || (V->bl[k].np == 0 && k > 0)) { k++; continue; }
      next = k; R->role = 1;
    }
    b = next;
    if (!vblockcode(V, b, &next)) return 0;
    if (next >= 0 && R->stubs[next] >= 0 && !jump(R, ref(K_STUB, next))) return 0;
  }
  for (k = 1; k <= V->nl; k++) {
    const VLoop *L = &V->lp[k];
    const VIns *i;
    int back = 0;
    VR r;
    R->stubs[V->nb + k] = R->nitems;
    if (L->a < 0 || !L->last || vearly(V, L->last, L->first)) continue;
    i = VI(V->bl[L->last].last);  /* (it has stepped the index) */
    for (r = V->bl[L->first].phi; r; r = VI(r)->next)
      if (i->b && V->need[r] >= 2 && VI(r)->b == i->b && !luaJ_mutated("t2.val.index")) back = i->k;
    if ((back && !vstep(V, i->b, -back)) || !vmoves(V, L->last, L->first) ||
        (back && !vstep(V, i->b, back)) || !jump(R, ref(K_STUB, L->first))) return 0;
  }
  for (k = 0; k < all; k++) {  /* jumps to jumps */
    int *s = &R->stubs[k], turns = 0;
    while (*s >= 0 && *s < R->nitems && R->items[*s].st == JIT_ST_t2_jmp &&
           R->items[*s].target.kind == K_STUB && turns++ < 20)
      *s = R->stubs[R->items[*s].target.v];
  }
  for (k = 0; k < R->nitems; k++) {
    Ref *t = &R->items[k].target;
    if (t->kind == K_STUB && R->items[R->stubs[t->v]].st == JIT_ST_t2_jmp)
      *t = R->items[R->stubs[t->v]].target;
  }
  R->role = 2;
  for (k = 0; k < R->nexits; k++) {
    Exit x = R->exits[k];
    if (!vexitcode(V, &x)) return 0;
    R->exits[k].item = x.item;
  }
  return R->why == NULL;
}

#endif
