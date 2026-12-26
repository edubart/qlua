/*
** $Id: ljit_v_call.c $
** The region compiler (ljit_v.h): calls
** See Copyright Notice in lua.h
**
** A call of a Lua function that is known is inlined: 'vbuild' goes on in its code,
** in a frame ('VFrame') whose slots lie in that of the caller, as they do when it is
** called.  So arguments are where they are needed, and a return only gives names to
** its values and goes on after the call, where the ways meet.  An exit inside of it
** makes the frames ('vpush').  That the function is the expected one is a check like
** others: before a loop, if it is the same in all turns.
*/

#define ljit_v_call_c

#include "lprefix.h"

#include "lua.h"

#include "ljit.h"

#if defined(LUA_USE_JIT)

#include "ljit_v.h"


#define VMAXINL		900	/* instructions of inlined functions */
#define VMAXSELF	25	/* the size of a region's function that is inlined into itself */

/* is what 'pc' gets called?  (Its arguments, without jumps, are above it) */
static int viscalled (const Proto *p, int pc) {
  int a = GETARG_A(p->code[pc]);
  OpCode op;
  do op = GET_OPCODE(p->code[++pc]);
  while (pc < p->sizecode - 1 &&
         (op == OP_EXTRAARG || (op != OP_JMP && GETARG_A(p->code[pc]) > a)));
  return (op == OP_CALL || op == OP_TAILCALL) && GETARG_A(p->code[pc]) == a;
}

/* has the inline cache of tier 1 at 'pc' seen a node? */
static int vsawnode (lua_State *L, const Proto *p, int pc) {
  return *(const uint32_t *)(uintptr_t)luaJ_t1hole(L, p, pc, JIT_HOLE_NCACHE) != JIT_NONODE;
}

/* does the function of the frame begin at 'pc' with a test of a constant, or return
   one to a test?  Then ways to it need not meet there */
int vknown (const VC *V, int pc) {
  const VFrame *F = VF, *P = &V->fr[F->parent];
  Instruction i = F->code[pc], t = P->code[F->callpc + 1];
  VR r;
  if (GET_OPCODE(i) != OP_RETURN1) return 0;
  r = V->st.s[F->off + GETARG_A(i)];
  if (GET_OPCODE(t) == OP_TFORLOOP) return visnil(V, r);
  if (VISCMP(GET_OPCODE(P->code[F->callpc])))
    return r < VDEAD && !(r & VLAZY) && vtruth(V, r) >= 0;
  if (F->want != 1 || GET_OPCODE(t) != OP_TEST || P->off + GETARG_A(t) != F->res) return 0;
  return r < VDEAD && !(r & VLAZY) && r != 0 && ISK(r) && vtruth(V, r) >= 0;
}

/* where a way to 'pc' really goes: over tests whose result is known */
int vthread (VC *V, int pc) {
  const VFrame *F = VF;
  if (pc <= F->sc->e && GET_OPCODE(F->code[pc]) == OP_TFORLOOP) {
    VR r = V->st.s[F->off + GETARG_A(F->code[pc]) + 3];
    return pc + visnil(V, r);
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
   'n': the nodes on the way.  (An example of a table made here has fields without
   a value: 'vexample') */
static const TValue *vmethodof (VC *V, const Table *mt, const TString *key, uint32_t *n) {
  const TValue *o = NULL;
  int d;
  for (d = 0; d < 2 && o == NULL && mt != NULL; d++) {
    o = nodeof(mt, G(V->R->L)->tmname[TM_INDEX], &n[d]);
    if (o == NULL || !ttistable(o) || gcvalue(o) == NULL) return NULL;
    mt = hvalue(o)->metatable; o = nodeof(hvalue(o), key, &n[2]);
  }
  if (d < 2) n[1] = 0;
  return (o != NULL && ttisLclosure(o) && val_(o).gc != NULL) ? o : NULL;
}

/* the function 'key' of table 't': in it, or by its metatable, of the class that was
   seen.  That a layout has no such key is known here; 'any': of objects with any layout,
   each is asked for the key */
static VR vclassfn (VC *V, VR t, const TString *key, int any) {
  const Table *h;
  const TValue *o;
  uint32_t n[3];
  int id;
  VR r, f;
  h = (const Table *)V->ex[t];
  if (h == NULL || nodeof(h, key, n) != NULL) return vnamed(V, t, key, 0);
  if ((id = luaJ_givelid(V->R->L, (Table *)V->ex[t])) == 0 ||
      luaJ_lidlacks(V->R->L, h, key) != id ||  /* (it may be there with nil) */
      (o = vmethodof(V, h->metatable, key, n)) == NULL)
    return (VR)!fail(V->R, "v:method");
  f = vkint(V, (lua_Integer)(uintptr_t)clLvalue(o));
  if (any) {
    r = vkbits(V, TY_STR, ADDR(key)); V->ex[r] = (void *)(uintptr_t)key;
    if (V->tmp == 0) V->tmp = 1;  /* (as in 'vfound') */
    vemit(V, VO_ATTAG, TY_NIL, WORLD(VO_FIND, TY_TAB, t, r, 0), 0, 0, TY_NIL, VK_TAGS);
  }
  else WORLD(VO_LID, 0, t, 0, id);
  V->floor = V->at;
  r = vkint(V, (lua_Integer)(uintptr_t)h->metatable);
  PURE(VO_IS, TY_INT, WORLD(VO_PTR, TY_INT, t, 0, (int)offsetof(Table, metatable)), r, 0);
  V->floor = V->at;
  vemit(V, VO_LEADS, 0, r, vkint(V, (lua_Integer)(uintptr_t)key), f, 0, VK_FIELD(key));  /* (such a store may change it) */
  V->floor = V->at;
  r = PURE(VO_FUN, TY_FN, f, 0, 0);
  V->floor = 0;
  V->ex[r] = clLvalue(o);
  return r;
}

/* the same for any layout, once that check failed twice, and then for any class */
VR vmethod (VC *V, VR t, const TString *key) {
  const TRFact *f = vfact(V, VF->code + V->pc);
  VR r;
  if (VI(t)->ty == TY_STR) return vstrself(V, key);
  if (!ISTAB(t)) return 1;
  if (!(f && (f->here & OWN_AGAIN)) || (VI(t)->ty == TY_TAB && f->types == 0 &&
      (f->here & (1 | OWN_SET | OWN_STUCK)) == OWN_SET)) {
    r = vclassfn(V, t, key, f && (f->here & (OWN_AGAIN | OWN_EACH)));
    if (V->R->why == NULL || VI(t)->ty != TY_TAB) return r;
  }
  if (VI(t)->ty != TY_TAB) return (VR)!fail(V->R, "v:method");
  return vanynamed(V, t, key);
}

/* (code) */
Item *vleads (VC *V, const VIns *i) {
  TR *R = V->R;
  const LClosure *cl = (const LClosure *)(uintptr_t)KINT(i->c);
  const Table *mt = (const Table *)(uintptr_t)KINT(i->a);
  const TString *key = (const TString *)(uintptr_t)KINT(i->b);
  uint64_t k[7] = {ADDR(cl->p), ADDR(G(R->L)->tmname[TM_INDEX]), ADDR(mt), seenat(R)};
  uint32_t n[3];
  Item *t;
  vmethodof(V, mt, key, n);
  if (n[1]) {  /* (see 'tr_leadsto2') */
    const TValue *o = nodeof(mt, G(R->L)->tmname[TM_INDEX], n);
    Table *c = hvalue(o);
    int id = luaJ_givelid(R->L, c);
    if (id > 0 && luaJ_lidlacks(R->L, c, key) == id) {
      k[4] = ADDR(c); k[5] = ADDR(c->metatable); k[6] = (uint64_t)id;
    }
  }
  if (!(t = item(R, n[1] ? JIT_ST_tr_leadsto2 : JIT_ST_tr_leadsto1))) return NULL;
  bakenode(t, 1, n[0]); bakenode(t, 0, n[1]); bakenode(t, 2, n[2]);
  t->pc0 = (uint64_t)KINT(i->b); t->pc1 = ADDR(cl);
  return (t->kc = poolk(R, k, 7)) >= 0 ? t : NULL;
}

/* A global or a field of an upvalue, at 'pc', that was never read, though its
   function has been running: the region leaves there instead of having what
   follows (2: it reads 'error' to call it, which is no failure) */
int vnever (VC *V, int pc) {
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
  if (ttislcf(o) && fvalue(o) == luaJ_error && viscalled(p, pc)) return 2;
  if (op == OP_GETUPVAL || isempty(o) || vsawnode(L, p, pc)) return 0;
  if (luaJ_threshold(L, 0) > 1 && (V->f == 0 || luaJ_t2_ran(L, p))) return 1;
  for (k = 0; k < p->sizecode; k++) {
    op = GET_OPCODE(p->code[k]);
    if ((op == OP_GETTABUP || op == OP_GETFIELD || op == OP_SELF) &&
        vsawnode(L, p, k)) return 1;
  }
  return 0;
}

/* a check that 'fn' is the closure 'cl', if that is the one that runs in the region
   (then 1), or else one of the same Proto */
static int visproto (VC *V, VR fn, const LClosure *cl) {
  if (cl == V->R->cl) PURE(VO_SELF, 0, fn, 0, 0);
  else if (VI(fn)->op != VO_FUN)
    PURE(VO_IS, TY_INT, PURE(VO_PTR, TY_INT, fn, 0, (int)offsetof(LClosure, p)),
         vkint(V, (lua_Integer)(uintptr_t)cl->p), 0);
  return cl == V->R->cl;
}

/* there is room for the frames of this era: known before the loops, or else only
   where a call comes (the last ones of a recursion make none) */
static void vfroom (VC *V) {
  if (!V->cur) V->floor = V->st.block;
  PURE(VO_FROOM, 0, 0, 0, 0);
  V->floor = 0;
}

/* Is it known what the CALL at 'pc' calls: a compiled function, in '*q' (1), or the
   function of the region, which is entered at its start (2)?  With checks of that, and
   that there is room for its frame */
int vdirect (VC *V, int pc, const Proto **q) {
  TR *R = V->R;
  Instruction i = VF->code[pc];
  int a = GETARG_A(i), b = GETARG_B(i), k, kind = 1;
  VR fn = V->st.s[VF->off + a];
  const LClosure *cl;
  const TRFact *f = vfact(V, VF->code + pc);
  if ((f != NULL && vnolearn(f)) || b == 0 || fn == 0 || fn == VDEAD ||
      (fn & VLAZY) || VI(fn)->ty != TY_FN ||
      (cl = (const LClosure *)V->ex[fn]) == NULL || VF->depth >= VMAXDEPTH ||
      R->nfn == TR_MAXFN || luaJ_t2_depsof(R->L, cl->p) == NULL) return 0;
  *q = cl->p;
  if (visproto(V, fn, cl) && R->r->fun && R->h == 0 && !isvararg(cl->p) &&
      b > cl->p->numparams && (V->f == 0 || VF->self)) kind = 2;  /* (it copies the caller) */
  else if (cl->p != R->p) usesfn(R, cl->p);  /* (the region lives as long) */
  k = VF->off + a + b + cl->p->maxstacksize;
  if (k > V->room) V->room = k;
  vfroom(V);
  if (VF->depth + 1 > V->er[V->st.era].depth) V->er[V->st.era].depth = VF->depth + 1;
  return kind;
}

/* the slots of the frame from 'to' on begin to be used */
int vtop (VC *V, int to) {
  if (to > VFLD - 4) return fail(V->R, "v:frames");
  if (to > V->top) V->top = to;
  return 1;
}

/* 'n' values from slot 'to' on are open, in a frame from 'off' on.  (The sets of a
   frame's slots have 64 bits) */
static int vopened (VC *V, int off, int to, int n) {
  if (to + n - off > 63 && !luaJ_mutated("t2.val.openmax")) return fail(V->R, "v:frames");
  V->st.open = (VR)(to + n);
  return vtop(V, to + n);
}

/* the extra argument 'n' of an inlined function */
static VR vextra (VC *V, lua_Integer n) {
  const VFrame *F = VF;
  int extra = F->va - 1 - F->sc->p->numparams;
  return l_castS2U(n) - 1u < (lua_Unsigned)extra ? RDS(F->off - 2 - extra + (int)n)
                                                : vkbits(V, TY_NIL, 0);
}

/* the extra argument 'key', an integer from 1 on, or their number if it is a string that
   begins with 'c'; 0: neither */
VR vgetextra (VC *V, VR key, int c) {
  const VFrame *F = VF;
  int k = V->tmp ? V->tmp : 1;
  const CallInfo *ci = V->R->L->ci;
  const TValue *o = s2v(V->R->base - 2);  /* (the last one, as an example) */
  if (V->R->why || (F->va == 0 && V->f > 0)) return 0;
  if (VI(key)->ty == TY_STR) {
    const char *s = ISK(key) ? getstr((const TString *)V->ex[key]) : "";
    if (s[0] != c || (c == 'n' && s[1] != '\0')) return 0;
    return F->va ? vkint(V, F->va - 1 - F->sc->p->numparams) :
                   PURE(VO_NEXTRA, TY_INT, 0, 0, 0);
  }
  if (VI(key)->ty != TY_INT || (ISK(key) && KINT(key) < 1)) return 0;
  if (F->va) return ISK(key) ? vextra(V, KINT(key)) : 0;
  if (k >= VMAXSPARE) return 0;
  if (!ISK(key) && !luaJ_mutated("t2.val.extrapos")) PURE(VO_GE, 0, key, vkint(V, 1), 0);
  V->tmp = k + 1;
  append(V, VO_EXTRA, 0, key, 0, 0, VSPARE | k, V->st.block);
  if (ISK(key) && KINT(key) <= ci->u.l.nextraargs)
    o = s2v(V->R->base - 2 - ci->u.l.nextraargs + (int)KINT(key));
  return vspare(V, k, o);
}

/* 'select(n, ...)' with one result: the OP_VARARG at 'pc' and the call after it.  0: that
   is something else */
VR vselect (VC *V, int pc) {
  const Instruction *i = VF->code + pc;
  int a = GETARG_A(*i);
  VR fn, r;
  if (GETARG_C(*i) != 0 || GETARG_k(*i) || GET_OPCODE(i[1]) != OP_CALL ||
      GETARG_A(i[1]) != a - 2 || GETARG_C(i[1]) != 2) return 0;
  fn = RD(a - 2);
  if (VI(fn)->ty != TY_CFN || (lua_CFunction)V->ex[fn] != luaJ_libfn('b', "select")) return 0;
  if ((r = vgetextra(V, RD(a - 1), '#')) == 0) return 0;
  (void)vkfn(V, fn);
  vccall(V, a);
  return r;
}

/* OP_VARARG in an inlined function */
int vvarargs (VC *V, Instruction i) {
  const VFrame *F = VF;
  int k, to = F->off + GETARG_A(i), n = GETARG_C(i) - 1;
  if (F->va == 0) return fail(V->R, "v:vararg");
  if (n < 0) {
    n = F->va - 1 - F->sc->p->numparams;
    if (!vopened(V, F->off, to, n)) return 0;
  }
  for (k = 0; k < n; k++) V->st.s[to + k] = vextra(V, k + 1);
  return V->R->why == NULL;
}

/* a frame for a function (one seen: 'cl') with its R[0] in slot 'off' */
static int vframe (VC *V, const LClosure *cl, int off) {
  VFrame *F = &V->fr[V->nfr];
  const Proto *p = cl->p;
  int k, old = V->top;
  if (V->nfr >= VMAXFR || !vtop(V, off + p->maxstacksize)) return fail(V->R, "v:frames");
  if (luaJ_t2_depsof(V->R->L, cl->p) == NULL)  /* (compiles it) */
    return fail(V->R, "v:callee");
  if ((F->sc = vscan(V, p, 0, p->sizecode - 1)) == NULL ||
      (F->seen = (VSeen *)tmem(V->R, (size_t)p->sizecode * sizeof(VSeen))) == NULL) return 0;
  F->code = p->code; F->off = off; F->cl = cl;
  for (k = old; k < V->top; k++) V->st.s[k] = VDEAD;
  V->nfr++;
  return 1;
}

/* An object for 't', whose method 'key' is one of 'p', instead of the one seen there,
   which may be of another class: from the array where it is, or any that was seen */
static void voneof (VC *V, VR t, VR key, const Proto *p) {
  const VIns *i = VI(t);
  TValue k, o;
  int j, n = 0;
#define ISEX(h)	(vlookup(V, h, &k, &o) && ttisLclosure(&o) && val_(&o).gc != NULL &&  \
		 clLvalue(&o)->p == p)
  if (V->ex[key] == NULL || V->ex[t] == NULL ||
      (i->op == VO_NEW && !luaJ_mutated("t2.val.newex"))) return;  /* (it is made like 'ex') */
  setgcovalue(V->R->L, &k, (GCObject *)V->ex[key]);
  if (ISEX((const Table *)V->ex[t])) return;
  V->ex[t] = NULL;
  if (i->op == VO_LOAD && VI(i->a)->op == VO_PTR)
    for (j = 1; j <= 16; j++) {
      TValue u;
      setnilvalue(&u);
      if (vseen(V, VI(i->a)->a, j, &u) == TY_TAB && ISEX(hvalue(&u))) {
        V->ex[t] = hvalue(&u); return;
      }
    }
  for (j = V->n - 1; j > 1 && n < 32; j--)
    if (VI(j)->ty == TY_TAB && V->ex[j] && ((GCObject *)V->ex[j])->tt == LUA_VTABLE) {
      n++;
      if (ISEX((const Table *)V->ex[j])) { V->ex[t] = V->ex[j]; return; }
    }
#undef ISEX
}

/* From which instructions of 'p' does it return without an effect, whatever is not known:
   only constants, moves, reads and comparisons, no loop?  NULL: it can't from the first one */
static unsigned char *vshortway (VC *V, const Proto *p) {
  unsigned char *way = (unsigned char *)tmem(V->R, (size_t)p->sizecode + 2);
  int k;
  if (way == NULL) return NULL;
  for (k = p->sizecode - 1; k >= 0; k--) {
    Instruction i = p->code[k];
    OpCode op = GET_OPCODE(i);
    if (op == OP_RETURN0 || op == OP_RETURN1) way[k] = 1;
    else if (op == OP_JMP) way[k] = GETARG_sJ(i) >= 0 && way[k + 1 + GETARG_sJ(i)];
    else if (op == OP_TEST || (op >= OP_EQ && op <= OP_GEI)) way[k] = way[k + 1] | way[k + 2];
    else way[k] = op <= OP_GETFIELD && op != OP_LOADKX && op != OP_LFALSESKIP &&
                  op != OP_SETUPVAL && way[k + 1];
  }
  return way[0] ? way : NULL;
}

/* The CALL of the function of this frame is made after all: again from there, where it
   is refused */
void vnoway (VC *V) {
  const VFrame *F = VF;
  VFrame *P = &V->fr[F->parent];
  VPend *p = &V->pend[V->npend];
  int k, func = VFUNC(F);
  if (V->npend >= VMAXPEND) { vfull(V, "v:ways"); return; }
  V->npend++;
  p->f = F->parent; p->pc = F->callpc; p->cold = 0; p->st = V->st;
  for (k = func; k < V->top && !luaJ_mutated("t2.val.wayargs"); k++)
    p->st.s[k] = k - func < F->nin ? F->in[k - func] : VDEAD;
  if (GETARG_B(P->code[F->callpc]) == 0 && !luaJ_mutated("t2.val.wayopen"))
    p->st.open = (VR)(func + F->nin);
  P->seen[F->callpc - P->sc->h].alt = VREAL;
  V->dead = 1;
}

/* a call by the instruction at 'pc' of the function 'fn' in register 'a', with the
   b - 1 values after it: the walk goes on in it.  'N' of 'vcall' or 'vopcall' has
   its 'mm', 'res' and 'want'.  'alt': see 'vchoose' */
static int venter (VC *V, int pc, VR fn, int a, int b, int tail, int alt) {
  TR *R = V->R;
  const VFrame *F = VF;
  VFrame *N = &V->fr[V->nfr];
  int k, f, off = F->off + a + 1, va = 0, n, self = 0, own;
  const LClosure *cl;
  VR args[256];
  if (R->why) return 0;
  if (VI(fn)->ty != TY_FN || (cl = (const LClosure *)V->ex[fn]) == NULL)
    return fail(R, "v:function");
  if (b < 1 || (tail && V->f == 0)) return fail(R, "v:tail call");
  if (F->way && !luaJ_mutated("t2.val.wayeffect")) return fail(R, "v:effect");  /* (it may not begin one) */
  N->way = NULL;
  if ((cl->p->flag & PF_VATAB) || F->depth + !tail + (N->pcall == 1) > VMAXDEPTH ||
      (N->mm && isvararg(cl->p))) return fail(R, "v:callee");
  for (k = 1, n = cl->p->sizecode; k < V->nfr; k++) n += V->fr[k].sc->p->sizecode;
  if (n > VMAXINL) return fail(R, "v:size");
  if (N->pcall && (cl->p->sizep > 0 || isvararg(cl->p) || (F->pcall && N->pcall == 1 && !tail)))
    return fail(R, "v:pcall");  /* (its slots move: 'luaJ_h_pushpcall') */
  n = cl->p->numparams;
  for (f = V->f; f >= 0; f = V->fr[f].parent)
    self += (V->fr[f].sc->p == cl->p);
  if (self > (cl->p == R->p && R->r->fun && cl->p->sizecode <= VMAXSELF &&
              !isvararg(cl->p) ? 2 : 0)) {
    if (N->want < 0 || tail || alt || N->mm || N->cm || F->pcall || N->pcall || isvararg(cl->p) ||
        (N->way = vshortway(V, cl->p)) == NULL ||
        (N->in = (VR *)tmem(R, (size_t)b * sizeof(VR))) == NULL) return fail(R, "v:recursion");
    N->nin = b;
    memcpy(N->in, &V->st.s[F->off + a], (size_t)b * sizeof(VR));
  }
  if (VI(fn)->op == VO_TMP && VI(VI(fn)->a)->op == VO_GET && VI(VI(fn)->a)->c)
    voneof(V, VI(VI(fn)->a)->a, VI(VI(fn)->a)->c, cl->p);
  N->floor = alt ? V->st.block : F->floor;
  V->floor = N->floor;
  own = (alt != 1 || cl == R->cl) && visproto(V, fn, cl);
  V->floor = 0;
  b += N->cm;
  for (k = 0; (tail || N->cm) && k < b - 1; k++) args[k] = RDW(a + !N->cm + k);
  if (tail) off = F->off - F->va;  /* in the place of this function */
  if (isvararg(cl->p)) va = 1 + (b - 1 > n ? b - 1 : n);
  if (va > 62) return fail(R, "v:callee");  /* (see 'vopened') */
  vfroom(V);
  if (R->why || !vframe(V, cl, off + va)) return 0;
  N->va = va; N->self = own;
  if (tail || N->cm) {
    for (k = 0; k < b - 1; k++) V->st.s[off + k] = args[k];
    V->st.s[off - 1] = fn;
  }
  if (tail) {
    N->parent = F->parent; N->callpc = F->callpc; N->depth = F->depth;
  }
  else { N->parent = V->f; N->callpc = pc; N->depth = F->depth + 1 + (N->pcall == 1); }
  N->tail = tail;
  N->back = V->f; N->backpc = pc;
  if (N->depth > V->er[V->st.era].depth) V->er[V->st.era].depth = N->depth;
  k = F->off + a + b + va + cl->p->maxstacksize;  /* (what a call asks for) */
  if (k > V->room) V->room = k;
  V->level |= (self > 0);
  V->mm |= N->mm;  /* (it counts as a C call) */
  for (k = b - 1; k < n; k++) V->st.s[off + k] = vkbits(V, TY_NIL, 0);
  if (va) {  /* as OP_VARARGPREP does it: the frame begins after the arguments */
    for (k = 0; k < n; k++) {
      V->st.s[off + va + k] = RDS(off + k);
      V->st.s[off + k] = vkbits(V, TY_NIL, 0);
    }
    off += va;
    V->st.s[off - 1] = fn; V->st.s[off + n++] = vkbits(V, TY_NIL, 0);
  }
  for (k = off + n; k < V->top; k++) V->st.s[k] = VDEAD;
  V->f = V->nfr - 1;
  return R->why == NULL;
}

/* The CALL at 'pc' found functions of several Protos.  Each gets a way of its own: when
   'vbuild' is through one, it comes back to the CALL for the next.  Of 'fn' it is then
   known which it is (1), or it has to be the last one (2).  0: nothing is known */
static int vchoose (VC *V, int pc, VR fn) {
  unsigned char *alt = &VF->seen[pc - VF->sc->h].alt;
  const TRFact *f = V->R->v->fact, *e = f + V->R->v->nfact;
  LClosure *c[MAXCALLEE], *cl = (LClosure *)V->ex[fn];
  int n = 0, k = *alt - 1, yes, no;  /* (-1: the first time, 'cl' was seen now) */
  VPend *p;
  if (*alt == VREAL) return fail(V->R, "v:call");
  *alt = 0;
  for (; f < e && VI(fn)->op != VO_FUN; f++)
    if (f->callee && f->key == VF->code + pc &&
        (c[n] = luaJ_keptfn(V->R->L, f->callee)) != NULL) {
      if (k < 0 && (cl == NULL || cl->p == f->callee)) k = 0;
      n++;
    }
  if (n == 0 && vfact(V, VF->code + pc) == NULL) return 0;
  if (k >= 0) V->ex[fn] = cl = c[k];
  if (k == n - 1 || n == 0) {  /* the check is here, not before a loop: 'newcallee' */
    V->st.snap = vsnap(V, pc, &V->st);
    return luaJ_mutated("t2.val.callee") ? 1 : 2;
  }
  if (V->npend >= VMAXPEND) return vfull(V, "v:ways");
  vbranch(V, VC_EQ, PURE(VO_PTR, TY_INT, fn, 0, (int)offsetof(LClosure, p)),
          vkint(V, (lua_Integer)(uintptr_t)cl->p), &yes, &no);
  p = &V->pend[V->npend++];
  p->f = V->f; p->pc = pc; p->cold = 0; p->st = V->st; p->st.block = (VR)no;
  V->st.block = (VR)yes;
  *alt = (unsigned char)(k + 2);
  return 1;
}

/* the call at 'pc'; if it is one of a Lua function, the walk goes on in that */
int vcall (VC *V, int pc) {
  const VFrame *F = VF;
  VFrame *N = &V->fr[V->nfr];
  Instruction i = F->code[pc];
  int a = GETARG_A(i), b = GETARG_B(i), tail = (GET_OPCODE(i) == OP_TAILCALL), alt = 0;
  VR fn;
  if (V->nfr >= VMAXFR) return fail(V->R, "v:frames");
  N->cm = 0; N->mm = GET_OPCODE(i) == OP_TFORCALL; N->want = GETARG_C(i) - 1; N->pcall = F->pcall ? 2 : 0;
  if (N->mm) {
    VR *ra = &V->st.s[F->off + a];
    ra[5] = RDO(a + 3); ra[4] = RDO(a + 1); ra[3] = RD(a);
    a += 3; b = 3; N->want++;
  }
  N->res = F->off + a;
  if (tail) { N->mm = F->mm; N->want = F->want; N->res = F->res; N->pcall = F->pcall; }
  fn = RD(a);
  if (V->R->why) return 0;
  if (!N->mm && VI(fn)->ty == TY_FN) alt = vchoose(V, pc, fn);
  if (b == 0) b = V->st.open - (F->off + a);
  if (V->R->why) return 0;
  V->st.open = 0;
  if (VI(fn)->ty == TY_CFN && b > 1 && N->want >= 0 && !tail && !N->mm && !F->pcall &&
      V->ex[fn] == (void *)(uintptr_t)luaJ_pcall) {
    VR f = RD(a + 1);
    if (VI(f)->ty == TY_FN && V->ex[f]) {
      (void)vkfn(V, fn);
      if (V->room < F->off + a + 3 + LUA_MINSTACK) V->room = F->off + a + 3 + LUA_MINSTACK;
      N->pcall = 1; V->mm = 1;
      return venter(V, pc, f, a + 1, b - 1, 0, 0);
    }
    if (V->R->why) return 0;
  }
  if (VI(fn)->ty == TY_CFN || VI(fn)->ty == TY_CCL) return vlibcall(V, pc, b - 1);
  if ((!N->mm || tail) && (VI(fn)->ty == TY_TAB || VISOBJ(fn))) {
    VR m = vevent(V, fn, TM_CALL);
    if (m) { fn = m; N->cm = 1; }
    if (V->R->why) return 0;
  }
  return venter(V, pc, fn, a, b, tail, alt);
}

/* the metamethod 'e' of the value 'x', a table that has one; or 0 */
VR vevent (VC *V, VR x, TMS e) {
  const Table *h, *mt;
  uint32_t nc;
  VR m;
  if (VISOBJ(x)) {
    if ((m = vobmeta(V, x)) == 0 || (mt = (const Table *)V->ex[m]) == NULL ||
        nodeof(mt, G(V->R->L)->tmname[e], &nc) == NULL) return 0;
    return vnamed(V, m, G(V->R->L)->tmname[e], 0);
  }
  if (VI(x)->ty != TY_TAB || (h = (const Table *)V->ex[x]) == NULL ||
      (mt = h->metatable) == NULL ||
      nodeof(mt, G(V->R->L)->tmname[e], &nc) == NULL) return 0;
  m = WORLD(VO_PTR, TY_TAB, x, 0, (int)offsetof(Table, metatable));
  V->ex[m] = (void *)(uintptr_t)mt;
  PURE(VO_IS, TY_INT, m, vkint(V, 0), 1);
  V->floor = V->at;
  return vnamed(V, m, G(V->R->L)->tmname[e], 0);
}

/* a check that table 't' has a layout without 'key', as the one seen; or 0 */
int vlacks (VC *V, VR t, const TString *key) {
  Table *h = (Table *)V->ex[t];
  int id = h ? luaJ_givelid(V->R->L, h) : 0;
  if (id == 0 || luaJ_lidlacks(V->R->L, h, key) != id) return 0;
  WORLD(VO_LID, 0, t, 0, id);
  V->floor = 0;
  return 1;
}

/* checks that table 'x' has no metamethod 'e'; or 0 */
int vnoevent (VC *V, VR x, TMS e) {
  const Table *h = (const Table *)V->ex[x];
  VR m;
  if (h == NULL) return 0;
  m = WORLD(VO_PTR, TY_TAB, x, 0, (int)offsetof(Table, metatable));
  V->ex[m] = (void *)(uintptr_t)h->metatable;
  PURE(VO_IS, TY_INT, m, vkint(V, 0), h->metatable != NULL);
  if (h->metatable == NULL) return 1;
  V->floor = V->at;
  return vlacks(V, m, G(V->R->L)->tmname[e]);
}

/* the metamethod 'fn' is called by the instruction at 'pc' with 'x', 'y' and, if that
   sets something, 'z'; a result is for register 'res'.  If it is a Lua function the
   walk goes on in that */
int vevcall (VC *V, int pc, VR fn, VR x, VR y, VR z, int res) {
  const VFrame *F = VF;
  VFrame *N = &V->fr[V->nfr];
  int a = F->sc->p->maxstacksize, s = F->off + a;
  if (fn == 0) return fail(V->R, "v:operand");
  if (V->R->why || V->nfr >= VMAXFR || !vtop(V, s + 4)) return fail(V->R, "v:frames");
  N->cm = 0; N->mm = 1; N->want = (z == 0); N->res = F->off + res; N->pcall = F->pcall ? 2 : 0;
  V->st.s[s] = fn; V->st.s[s + 1] = x; V->st.s[s + 2] = y; V->st.s[s + 3] = z ? z : VDEAD;
  return venter(V, pc, fn, a, 3 + (z != 0), 0, 0);
}

/* the metamethod for 'x' and 'y', one of which is a table; or 0 */
VR vevent2 (VC *V, VR x, VR y, TMS e) {
  VDECIDED(x);
  if (ISNUM(x)) {  /* (numbers have none) */
    VR g = vkint(V, (lua_Integer)(uintptr_t)&G(V->R->L)->mt[LUA_TNUMBER]);
    PURE(VO_IS, TY_INT, WORLD(VO_PTR, TY_INT, g, 0, 0), vkint(V, 0), 0);
    x = y;
  }
  return vevent(V, x, e);
}

/* the operator before the MMBIN at 'pc', whose operands are no numbers */
int vopcall (VC *V, int pc) {
  const VFrame *F = VF;
  Instruction i = F->code[pc];
  VR x = RD(GETARG_A(i)), y;
  if (GET_OPCODE(i) == OP_MMBIN) y = RD(GETARG_B(i));
  else {
    y = GET_OPCODE(i) == OP_MMBINI ? vkint(V, GETARG_sB(i))
                                   : vkval(V, &F->sc->p->k[GETARG_B(i)]);
    if (GETARG_k(i)) { VR t = x; x = y; y = t; }
  }
  if (V->R->why) return 0;
  return vevcall(V, pc, vevent2(V, x, y, (TMS)GETARG_C(i)), x, y, 0,
                 GETARG_A(F->code[pc - 1]));
}

/* the '__index' function, or with 'v' the '__newindex' function, of table 't', which
   has no 'key'; or 0 */
VR vindexer (VC *V, VR t, const TString *key, VR v) {
  const Table *h = (const Table *)V->ex[t];
  TMS e = v ? TM_NEWINDEX : TM_INDEX;
  const TValue *o;
  uint32_t nc;
  VR m;
  if (VISOBJ(t) && (m = vobmeta(V, t)) != 0) {
    int j = vobkey(OB(t), key, 0);
    if (j >= 0 && (j = V->st.s[OB(t)->name[j]]) != 0 && !visnil(V, (VR)j)) return 0;
    return ((h = (const Table *)V->ex[m]) != NULL &&
            (o = nodeof(h, G(V->R->L)->tmname[e], &nc)) != NULL && ttisLclosure(o)) ?
           vevent(V, t, e) : 0;
  }
  if (VI(t)->ty != TY_TAB || h == NULL || h->metatable == NULL ||
      nodeof(h, key, &nc) != NULL ||
      (o = nodeof(h->metatable, G(V->R->L)->tmname[e], &nc)) == NULL ||
      !ttisLclosure(o) || !vlacks(V, t, key)) return 0;
  V->floor = V->at;
  return vevent(V, t, e);
}

/* the return at 'pc' of an inlined function.  (Its variables are no upvalues and not
   to be closed: that needs OP_CLOSURE or OP_TBC, or an iterator with more) */
int vreturn (VC *V, int pc) {
  const VFrame *F = VF;
  Instruction i = F->code[pc];
  OpCode op = GET_OPCODE(i);
  int n = (op == OP_RETURN0) ? 0 : (op == OP_RETURN1) ? 1 : GETARG_B(i) - 1;
  int k, f = V->f, func = VFUNC(F), to = F->res, want = F->want;
  if (n < 0) n = V->st.open - (F->off + GETARG_A(i));
  V->st.open = 0;
  if (F->pcall == 1 && want > 0) { V->st.s[to++] = vkbool(V, 1); want--; }
  if (want < 0) {
    want = n;
    if (!vopened(V, V->fr[F->parent].off, to, n)) return 0;
  }
  if (VISCMP(GET_OPCODE(V->fr[F->parent].code[F->callpc]))) {
    VR r = n > 0 ? RDO(GETARG_A(i)) : vkbool(V, 0);
    for (k = func; k < V->top; k++) V->st.s[k] = VDEAD;
    if (V->R->why) return 0;
    V->f = F->parent;
    n = vtest(V, F->callpc, r, vkbool(V, 1), VC_EQ);
    V->f = f;
    return n;
  }
  for (k = 0; k < want; k++)  /* (each goes further down) */
    V->st.s[to + k] = k < n ? RDW(GETARG_A(i) + k) : vkbits(V, TY_NIL, 0);
  k = to == func ? to + k : func;
  for (; k < V->top; k++) V->st.s[k] = VDEAD;
  if (V->R->why) return 0;
  V->f = F->parent;
  vgoto(V, F->callpc + 1, 0);
  V->f = f; V->dead = 1;
  return V->R->why == NULL;
}

/* (code) the frames of inlined functions up to 'f' */
static int vpushto (VC *V, int f, int end) {
  const VFrame *F = &V->fr[f], *P;
  const Proto *p;
  Item *t;
  if (f == 0) return 1;
  P = &V->fr[F->parent]; p = P->sc->p;
  if (!vpushto(V, F->parent, end) || !(t = item(V->R, JIT_ST_tr_push))) return 0;
  t->rb = SLOTS(F->off - P->off);
  t->a = SLOTS(F->sc->p->maxstacksize);
  t->cs = (uint32_t)(F->want + 1) | (F->tail ? (uint32_t)CIST_TAIL : 0) |
          (luaJ_mutated("t2.val.callcm") ? 0 : (uint32_t)F->cm << CIST_CCMT);
  t->pc0 = ADDR(p->code + F->callpc + 1);
  t->pc1 = ADDR(luaJ_postaddr(p, F->callpc));
  if (F->mm) {  /* as 'luaJ_mmframe' does it */
    t->st = JIT_ST_tr_pushmm;
    t->baked = 1; t->bn[0].off = t->cs;
    t->cs = (uint32_t)((const char *)luaJ_pcaddr(p, F->callpc + 1) - (const char *)p->jit_entry);
    t->pc1 = ADDR(luaJ_h_mmpost);
  }
  else if (F->pcall == 1) {  /* and that of 'pcall'; 'to': the innermost one */
    t->st = JIT_ST_tr_pushpc;
    t->baked = 1; t->bn[0].off = 0;
    t->bn[0].lsz = (uint32_t)(2 * (end - F->off + 1) + F->tail);
    t->cs = (uint32_t)(F->want + 1) | (uint32_t)CIST_C;
  }
  else if (F->va) {
    t->st = JIT_ST_tr_pushva;
    t->baked = 1; t->bn[0].off = (uint32_t)(F->va - 1 - F->sc->p->numparams);
  }
  return 1;
}

int vpush (VC *V, int f, int open) {
  int end = V->fr[f].off + V->fr[f].sc->p->maxstacksize;
  return vpushto(V, f, open > end && !luaJ_mutated("t2.pcall.open") ? open : end);  /* (open
                                                     results may lie above it) */
}

/* (code) at the entry or in an era, with the exit 'sn': there is room for 'depth'
   frames and for values in memory */
int vroom (VC *V, int depth, int sn) {
  TR *R = V->R;
  int more = V->nspill + V->nargs + VERIFYROOM + V->maxob;
  int size = V->top + more + 4;  /* (it pushes 4 values) */
  Ref room;
  Item *t;
  if (size < V->room) size = V->room;
  if (depth == 0 && more == 0) return 1;
  if (!(t = item(R, !depth ? JIT_ST_tr_roomn_1 :
                    stidx(V->mm ? "tr_roomc_%d" : "tr_room_%d", depth)))) return 0;
  t->a = SLOTS(size); t->pc1 = ADDR(&R->r->entry);
  t->x1 = room = vexitref(V, sn, EX_INTERP);
  if (room.v < 0) return 0;
  R->exits[room.v].room = NEEDROOM(size + 1, depth);
  if (V->nspill ||  /* (tier 1 never makes it) */
      V->level) R->r->nlack = T2_LACKS;  /* (the last call of a recursion lacks it) */
  return 1;
}

#endif
