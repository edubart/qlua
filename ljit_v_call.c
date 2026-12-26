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

/* does the function of the frame begin at 'pc' with a test of a constant, or return
   one to a test?  Then ways to it need not meet there */
int vknown (const VC *V, int pc) {
  const VFrame *F = VF, *P = &V->frames[F->parent];
  Instruction i = F->code[pc], t = P->code[F->callpc + 1];
  VR r;
  if (GET_OPCODE(i) != OP_RETURN1) return 0;
  r = V->st.s[F->off + GETARG_A(i)];
  if (GET_OPCODE(t) == OP_TFORLOOP) return visnil(V, r);
  if (VISCMP(GET_OPCODE(P->code[F->callpc])))
    return r < VDEAD && !(r & VLAZY) && vtruth(V, r) >= 0;
  if (F->want != 1 || GET_OPCODE(t) != OP_TEST || P->off + GETARG_A(t) != F->result) return 0;
  return r < VDEAD && !(r & VLAZY) && r != 0 && ISK(r) && vtruth(V, r) >= 0;
}

/* where a way to 'pc' really goes: over tests whose result is known */
int vthread (VC *V, int pc) {
  const VFrame *F = VF;
  if (pc <= F->scan->end && GET_OPCODE(F->code[pc]) == OP_TFORLOOP) {
    VR r = V->st.s[F->off + GETARG_A(F->code[pc]) + 3];
    return pc + visnil(V, r);
  }
  while (pc >= F->scan->head && pc < F->scan->end && GET_OPCODE(F->code[pc]) == OP_TEST &&
         F->scan->lend[pc - F->scan->head] == 0) {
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
  VR r, f, guard;
  h = (const Table *)V->example[t];
  if (h == NULL || nodeof(h, key, n) != NULL) return vnamed(V, t, key, 0, 0);
  if ((id = luaJ_givelid(V->R->L, (Table *)V->example[t])) == 0 ||
      luaJ_lidlacks(V->R->L, h, key) != id ||  /* (it may be there with nil) */
      (o = vmethodof(V, h->metatable, key, n)) == NULL)
    return (VR)!fail(V->R, "v:method");
  f = vconstint(V, (lua_Integer)(uintptr_t)clLvalue(o));
  if (any) {
    r = vkname(V, key);
    vnewspare(V, 0);  /* (as in 'vfound') */
    guard = TAGGED(VO_ATTAG, TY_NIL, WORLD(VO_FIND, TY_TAB, t, r, 0), 0, TY_NIL);
  }
  else guard = WORLD(VO_LID, 0, t, 0, id);
  r = vconstint(V, (lua_Integer)(uintptr_t)h->metatable);
  guard = PURE(VO_IS, TY_INT, WORLDG(VO_PTR, TY_INT, t, 0, (int)offsetof(Table, metatable), guard),
               r, 0);
  guard = vemit(V, VO_LEADS, 0, r, vconstint(V, (lua_Integer)(uintptr_t)key), f, 0,
                VK_FIELD(key), guard);  /* (such a store may change it) */
  r = PUREG(VO_FUN, TY_FN, f, 0, 0, guard);
  V->example[r] = clLvalue(o);
  return r;
}

/* the method 'key' of 't': by its layout; if that check failed, of its class with any
   layout; and if that failed too, or tier 1 saw several classes, whatever it has there */
VR vmethod (VC *V, VR t, const TString *key) {
  const TRFact *f = vfact(V, VF->code + V->pc);
  int failed = f ? f->failed : 0, istab = (VI(t)->ty == TY_TAB);
  int onlyplace = f && f->types == 0 &&
                  (failed & (FAILED_OTHER | FAILED_PLACE | FAILED_STUCK)) == FAILED_PLACE;
  VR r;
  if (VI(t)->ty == TY_STR) return vstrself(V, key);
  if (!ISTAB(t)) return 1;
  if (!istab ? !(failed & FAILED_AGAIN) : !luaJ_t1moved(VF->scan->p, V->pc) &&
                                (!(failed & (FAILED_AGAIN | FAILED_OTHER)) || onlyplace)) {
    r = vclassfn(V, t, key, failed & (FAILED_AGAIN | FAILED_EARLY));
    if (V->R->why == NULL || !istab) return r;
  }
  if (!istab) return (VR)!fail(V->R, "v:method");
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

/* what the instruction at 'pc' reads if that is an upvalue, a global or a field of an
   upvalue; or NULL */
static const TValue *voutside (const VC *V, int pc) {
  const VFrame *F = VF;
  Instruction i = F->code[pc], up = i;  /* (up: the one that names the upvalue) */
  OpCode op = GET_OPCODE(i);
  const TValue *o;
  if (op == OP_GETFIELD) {
    if (pc == 0) return NULL;
    up = F->code[pc - 1];
    if (GET_OPCODE(up) != OP_GETUPVAL || GETARG_A(up) != GETARG_B(i)) return NULL;
  }
  else if (op != OP_GETUPVAL && op != OP_GETTABUP) return NULL;
  o = F->cl->upvals[GETARG_B(up)]->v.p;
  if (op == OP_GETUPVAL) return o;
  return ttistable(o) ? luaH_Hgetshortstr(hvalue(o), tsvalue(&F->scan->p->k[GETARG_C(i)])) :
                        NULL;
}

/* does the instruction at 'pc' read the function 'error' to call it?  The region leaves
   there, which is no failure */
int viserror (const VC *V, int pc) {
  const TValue *o = voutside(V, pc);
  return o != NULL && ttislcf(o) && fvalue(o) == luaJ_error && viscalled(VF->scan->p, pc);
}

/* Does the instruction at 'pc' read a global or a field of an upvalue that is there, but
   was never read here, though the region's function has been running?  Then this way was
   not taken yet: the region leaves there instead of having what follows */
int vneverread (const VC *V, int pc) {
  lua_State *L = V->R->L;
  const TValue *o = V->frame == 0 && luaJ_threshold(L, 0) > 1 ? voutside(V, pc) : NULL;
  return o != NULL && !isempty(o) && GET_OPCODE(VF->code[pc]) != OP_GETUPVAL &&
         *(const uint32_t *)(uintptr_t)luaJ_t1hole(L, VF->scan->p, pc, JIT_HOLE_NCACHE) ==
         JIT_NONODE;
}

/* the check that 'fn' is the closure 'cl', if that is the one that runs in the region, or else
   one of the same Proto; or 'guard' if that is known */
static VR visproto (VC *V, VR fn, const LClosure *cl, VR guard) {
  if (cl == V->R->cl) return PUREG(VO_SELF, 0, fn, 0, 0, guard);
  if (VI(fn)->op == VO_FUN) return guard;
  return PUREG(VO_IS, TY_INT, PUREG(VO_PTR, TY_INT, fn, 0, (int)offsetof(LClosure, p), guard),
               vconstint(V, (lua_Integer)(uintptr_t)cl->p), 0, guard);
}

/* there is room for the frames of this era: known before the loops, or else only
   where a call comes (the last ones of a recursion make none) */
static void vframeroom (VC *V) {
  PUREG(VO_FROOM, 0, 0, 0, 0, V->loop ? 0 : vhere(V, V->st.block));
}

/* that is for the slots before 'end', and in this era for 'depth' frames */
static void vframes (VC *V, int end, int depth) {
  VEra *e = &V->eras[V->st.era];
  if (end > V->room) V->room = end;
  if (depth > e->depth) e->depth = depth;
}

/* Is it known what the CALL at 'pc' calls: a compiled function, in '*q' (1), or the
   function of the region, which is entered at its start (2)?  With checks of that, and
   that there is room for its frame */
int vdirect (VC *V, int pc, const Proto **q) {
  TR *R = V->R;
  Instruction i = VF->code[pc];
  int a = GETARG_A(i), b = GETARG_B(i), kind = 1;
  VR fn = V->st.s[VF->off + a];
  const LClosure *cl;
  const TRFact *f = vfact(V, VF->code + pc);
  if ((f != NULL && vnolearn(f)) || b == 0 || fn == 0 || fn == VDEAD ||
      (fn & VLAZY) || VI(fn)->ty != TY_FN ||
      (cl = (const LClosure *)V->example[fn]) == NULL || VF->depth >= VMAXDEPTH ||
      R->nfn == TR_MAXFN || luaJ_t2_depsof(R->L, cl->p) == NULL) return 0;
  *q = cl->p;
  (void)visproto(V, fn, cl, 0);
  if (cl == R->cl && R->ref->fun && R->head == 0 && !isvararg(cl->p) &&
      b > cl->p->numparams && (V->frame == 0 || VF->self)) kind = 2;  /* (it copies the caller) */
  else if (cl->p != R->p) usesfn(R, cl->p);  /* (the region lives as long) */
  vframeroom(V);
  vframes(V, VF->off + a + b + cl->p->maxstacksize, VF->depth + 1);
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
  int extra = F->nextra - 1 - F->scan->p->numparams;
  return l_castS2U(n) - 1u < (lua_Unsigned)extra ? RDS(F->off - 2 - extra + (int)n)
                                                : vconstbits(V, TY_NIL, 0);
}

/* the extra argument 'key', an integer from 1 on, or their number if it is a string that
   begins with 'c'; 0: neither */
VR vgetextra (VC *V, VR key, int c) {
  const VFrame *F = VF;
  int k;
  const CallInfo *ci = V->R->L->ci;
  const TValue *o = s2v(V->R->base - 2);  /* (the last one, as an example) */
  if (V->R->why || (F->nextra == 0 && V->frame > 0)) return 0;
  if (VI(key)->ty == TY_STR) {
    const char *s = ISK(key) ? getstr((const TString *)V->example[key]) : "";
    if (s[0] != c || (c == 'n' && s[1] != '\0')) return 0;
    return F->nextra ? vconstint(V, F->nextra - 1 - F->scan->p->numparams) :
                   PURE(VO_NEXTRA, TY_INT, 0, 0, 0);
  }
  if (VI(key)->ty != TY_INT || (ISK(key) && KINT(key) < 1)) return 0;
  if (F->nextra) return ISK(key) ? vextra(V, KINT(key)) : 0;
  if ((k = vnewspare(V, 1)) == 0) return 0;
  if (!ISK(key) && !luaJ_mutated("t2.val.extrapos")) PURE(VO_GE, 0, key, vconstint(V, 1), 0);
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
  if (VI(fn)->ty != TY_CFN || (lua_CFunction)V->example[fn] != luaJ_libfn('b', "select")) return 0;
  if ((r = vgetextra(V, RD(a - 1), '#')) == 0) return 0;
  (void)vconstfn(V, fn);
  vccall(V, a);
  return r;
}

/* OP_VARARG in an inlined function */
int vvarargs (VC *V, Instruction i) {
  const VFrame *F = VF;
  int k, to = F->off + GETARG_A(i), n = GETARG_C(i) - 1;
  if (F->nextra == 0) return fail(V->R, "v:vararg");
  if (n < 0) {
    n = F->nextra - 1 - F->scan->p->numparams;
    if (!vopened(V, F->off, to, n)) return 0;
  }
  for (k = 0; k < n; k++) V->st.s[to + k] = vextra(V, k + 1);
  return V->R->why == NULL;
}

/* a frame for a function (one seen: 'cl') with its R[0] in slot 'off' */
static int vframe (VC *V, const LClosure *cl, int off) {
  VFrame *F = &V->frames[V->nframes];
  const Proto *p = cl->p;
  int k, old = V->top;
  if (V->nframes >= VMAXFR || !vtop(V, off + p->maxstacksize)) return fail(V->R, "v:frames");
  if (luaJ_t2_depsof(V->R->L, cl->p) == NULL)  /* (compiles it) */
    return fail(V->R, "v:callee");
  if ((F->scan = vscan(V, p, 0, p->sizecode - 1)) == NULL ||
      (F->seen = (VSeen *)tmem(V->R, (size_t)p->sizecode * sizeof(VSeen))) == NULL) return 0;
  F->code = p->code; F->off = off; F->cl = cl;
  for (k = old; k < V->top; k++) V->st.s[k] = VDEAD;
  V->nframes++;
  return 1;
}

/* is the method 'key' of table 'h' one of 'p'? */
static int vhasmethod (VC *V, const Table *h, const TValue *key, const Proto *p) {
  TValue o;
  return vlookup(V, h, key, &o) && ttisLclosure(&o) && val_(&o).gc != NULL &&
         clLvalue(&o)->p == p;
}

/* An object for 't', whose method 'key' is one of 'p', instead of the one seen there,
   which may be of another class: from the array where it is, or any that was seen */
static void voneof (VC *V, VR t, VR key, const Proto *p) {
  const VIns *i = VI(t);
  TValue k, o;
  int j, n = 0;
  if (V->example[key] == NULL || V->example[t] == NULL ||
      (i->op == VO_NEW && !luaJ_mutated("t2.val.newex"))) return;  /* (made as seen) */
  setgcovalue(V->R->L, &k, (GCObject *)V->example[key]);
  if (vhasmethod(V, (const Table *)V->example[t], &k, p)) return;
  V->example[t] = NULL;
  for (j = 1; j <= 16 && i->op == VO_LOAD && VI(i->a)->op == VO_PTR; j++) {
    setnilvalue(&o);
    if (vseen(V, VI(i->a)->a, j, &o) == TY_TAB && vhasmethod(V, hvalue(&o), &k, p)) {
      V->example[t] = hvalue(&o); return;
    }
  }
  for (j = V->nir - 1; j > 1 && n < 32; j--) {
    const Table *h = (const Table *)V->example[j];
    if (VI(j)->ty != TY_TAB || h == NULL || h->tt != LUA_VTABLE) continue;
    n++;
    if (vhasmethod(V, h, &k, p)) { V->example[t] = V->example[j]; return; }
  }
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
  VFrame *P = &V->frames[F->parent];
  VPend *p = &V->pend[V->npend];
  int k, func = VFUNC(F);
  if (V->npend >= VMAXPEND) { vfull(V, "v:ways"); return; }
  V->npend++;
  p->frame = F->parent; p->pc = F->callpc; p->cold = 0; p->st = V->st;
  for (k = func; k < V->top && !luaJ_mutated("t2.val.wayargs"); k++)
    p->st.s[k] = k - func < F->nargs ? F->in[k - func] : VDEAD;
  if (GETARG_B(P->code[F->callpc]) == 0 && !luaJ_mutated("t2.val.wayopen"))
    p->st.open = (VR)(func + F->nargs);
  P->seen[F->callpc - P->scan->head].alt = VREAL;
  V->dead = 1;
}

/* what is known of the function: nothing; which it is, from a comparison; or that it has to
   be the last one of several, which the region checks */
enum { CALLEE_ANY, CALLEE_KNOWN, CALLEE_LAST };

/* What a call asks for.  'vcall' and 'vevcall' fill it in, 'venter' does it */
typedef struct VCall {
  int pc;              /* of the instruction */
  VR fn;               /* the function */
  int a, b;            /* that is in register a, and b - 1 arguments after it */
  int tail, mm, cm, pcall, res, want;  /* see 'VFrame' */
  int known;           /* CALLEE_... */
} VCall;

/* why the function 'p' can't be inlined where 'C' calls it, or NULL */
static const char *vnoinline (const VC *V, const VCall *C, const Proto *p) {
  const VFrame *F = VF;
  int k, size = p->sizecode, va = isvararg(p);
  if (C->b < 1 || (C->tail && V->frame == 0)) return "v:tail call";
  if (F->way && !luaJ_mutated("t2.val.wayeffect")) return "v:effect";  /* (it may not
                                                                          begin one) */
  if ((p->flag & PF_VATAB) || F->depth + !C->tail + (C->pcall == 1) > VMAXDEPTH ||
      (va && (C->mm || C->b + C->cm > 62 || p->numparams > 61)))  /* (62: 'vopened') */
    return "v:callee";
  for (k = 1; k < V->nframes; k++) size += V->frames[k].scan->p->sizecode;
  if (size > VMAXINL) return "v:size";
  if (C->pcall && (p->sizep > 0 || va || (F->pcall && C->pcall == 1 && !C->tail)))
    return "v:pcall";  /* (its slots move: 'luaJ_h_pushpcall') */
  return NULL;
}

/* how many of the frames around this place have the function 'p' */
static int vlevels (const VC *V, const Proto *p) {
  int f, n = 0;
  for (f = V->frame; f >= 0; f = V->frames[f].parent) n += (V->frames[f].scan->p == p);
  return n;
}

/* the call 'C' is one too many of a recursion: in the frame 'N' only the short ways
   through 'p' are inlined, and then the CALL may still be made ('vnoway') */
static int vshortcall (VC *V, const VCall *C, const Proto *p, VFrame *N) {
  size_t size = (size_t)C->b * sizeof(VR);
  if (C->want < 0 || C->tail || C->known || C->mm || C->cm || C->pcall || isvararg(p) ||
      (N->way = vshortway(V, p)) == NULL || (N->in = (VR *)tmem(V->R, size)) == NULL)
    return fail(V->R, "v:recursion");
  N->nargs = C->b;
  memcpy(N->in, &V->st.s[VF->off + C->a], size);
  return 1;
}

/* the slots of the new frame 'N' of the function 'fn', which gets 'n' arguments: they are
   there, or in 'args'.  One with '...' begins after them, as OP_VARARGPREP does it */
static void vparams (VC *V, const VFrame *N, VR fn, const VR *args, int n) {
  int k, np = N->cl->p->numparams, off = N->off - N->nextra, end;
  VR *s = V->st.s;
  if (args) {
    memcpy(&s[off], args, (size_t)n * sizeof(VR));
    s[off - 1] = fn;
  }
  for (k = n; k < np; k++) s[off + k] = vconstbits(V, TY_NIL, 0);
  end = N->off + np;
  if (N->nextra) {
    for (k = 0; k < np; k++) {
      s[N->off + k] = RDS(off + k);
      s[off + k] = vconstbits(V, TY_NIL, 0);
    }
    s[N->off - 1] = fn; s[end++] = vconstbits(V, TY_NIL, 0);
  }
  /* ('self' of a '__call' may have moved the last one above all slots) */
  for (k = end; k < V->top || k < off + n; k++) s[k] = VDEAD;
}

/* the call 'C' is inlined: the walk goes on in the function */
static int venter (VC *V, const VCall *C) {
  TR *R = V->R;
  const VFrame *F = VF;
  VFrame *N = &V->frames[V->nframes];
  const LClosure *cl = (const LClosure *)V->example[C->fn];
  int n = C->b - 1 + C->cm, moved = C->tail || C->cm, k, levels, va = 0;
  int off = C->tail ? F->off - F->nextra : F->off + C->a + 1;  /* (in the place of this one) */
  const VIns *get = VI(VI(C->fn)->a);
  const char *why;
  VR args[256];
  if (R->why) return 0;
  if (VI(C->fn)->ty != TY_FN || cl == NULL) return fail(R, "v:function");
  if ((why = vnoinline(V, C, cl->p)) != NULL) return fail(R, why);
  N->way = NULL;
  levels = vlevels(V, cl->p);
  if (levels > (cl->p == R->p && R->ref->fun && cl->p->sizecode <= VMAXSELF &&
                !isvararg(cl->p) ? 2 : 0) && !vshortcall(V, C, cl->p, N)) return 0;
  if (VI(C->fn)->op == VO_TMP && get->op == VO_GET && get->c)
    voneof(V, get->a, get->c, cl->p);
  N->guard = C->known ? vhere(V, V->st.block) : F->guard;
  N->self = (cl == R->cl);
  if (C->known != CALLEE_KNOWN || N->self) {
    VR is = visproto(V, C->fn, cl, N->guard);  /* (maybe that of an earlier call, in a loop) */
    if (vdom(V, VI(N->guard)->block, VI(is)->block) && !luaJ_mutated("t2.val.isguard"))
      N->guard = is;
  }
  for (k = 0; moved && k < n; k++) args[k] = RDW(C->a + !C->cm + k);
  if (isvararg(cl->p)) va = 1 + (n > cl->p->numparams ? n : cl->p->numparams);
  vframeroom(V);
  if (R->why || !vframe(V, cl, off + va)) return 0;
  N->nextra = va; N->tail = C->tail; N->mm = C->mm; N->cm = C->cm; N->pcall = C->pcall;
  N->result = C->res; N->want = C->want;
  N->back = N->parent = V->frame; N->backpc = N->callpc = C->pc;
  N->depth = F->depth + 1 + (C->pcall == 1);
  if (C->tail) { N->parent = F->parent; N->callpc = F->callpc; N->depth = F->depth; }
  vframes(V, F->off + C->a + 1 + n + va + cl->p->maxstacksize, N->depth);
  V->level |= (levels > 0);
  V->mm |= N->mm;  /* (it counts as a C call) */
  vparams(V, N, C->fn, moved ? args : NULL, n);
  V->frame = V->nframes - 1;
  return R->why == NULL;
}

/* the functions, one of each Proto, that the CALL at 'pc' found, to 'c'.  '*isnew': none
   of them is that of 'fn', which was seen now */
static int vcallees (VC *V, int pc, VR fn, LClosure **c, int *isnew) {
  const TRFact *f = V->R->ver->fact, *e = f + V->R->ver->nfact;
  const LClosure *cl = (const LClosure *)V->example[fn];
  int n = 0;
  *isnew = 1;
  for (; f < e && VI(fn)->op != VO_FUN; f++)
    if (f->callee && f->at.pc == VF->code + pc &&
        (c[n] = luaJ_keptfn(V->R->L, f->callee)) != NULL) {
      *isnew &= (cl != NULL && cl->p != f->callee);
      n++;
    }
  return n;
}

/* The CALL at 'pc' found functions of several Protos.  Each gets a way of its own: when
   'vbuild' is through one, it comes back to the CALL for the next.  What is known of 'fn'
   on this one: CALLEE_... */
static int vchoose (VC *V, int pc, VR fn) {
  unsigned char *alt = &VF->seen[pc - VF->scan->head].alt;
  LClosure *c[MAXCALLEE];
  int n, isnew, k, yes, no;
  VPend *p;
  if (*alt == VREAL) return fail(V->R, "v:call");
  n = vcallees(V, pc, fn, c, &isnew);
  k = *alt ? *alt - 1 : isnew ? -1 : 0;  /* (-1: that of 'fn' as it is) */
  *alt = 0;
  if (n == 0 && vfact(V, VF->code + pc) == NULL) return CALLEE_ANY;
  if (k >= 0) V->example[fn] = c[k];
  if (k == n - 1 || n == 0) {  /* the check is here, not before a loop: 'newcallee' */
    V->st.snap = vsnap(V, pc, &V->st);
    return luaJ_mutated("t2.val.callee") ? CALLEE_KNOWN : CALLEE_LAST;
  }
  if (V->npend >= VMAXPEND) return vfull(V, "v:ways");
  vbranch(V, VC_EQ, PURE(VO_PTR, TY_INT, fn, 0, (int)offsetof(LClosure, p)),
          vconstint(V, (lua_Integer)(uintptr_t)((LClosure *)V->example[fn])->p), &yes, &no);
  p = &V->pend[V->npend++];
  p->frame = V->frame; p->pc = pc; p->cold = 0; p->st = V->st; p->st.block = (VR)no;
  V->st.block = (VR)yes;
  *alt = (unsigned char)(k + 2);
  return CALLEE_KNOWN;
}

/* 'pcall(f, ...)', the call 'C': it becomes one of f, if that is a Lua function.  0: it is
   none */
static int vispcall (VC *V, VCall *C) {
  VR f;
  if (VI(C->fn)->ty != TY_CFN || V->example[C->fn] != (void *)(uintptr_t)luaJ_pcall ||
      C->b < 2 || C->want < 0 || C->tail || C->mm || C->pcall) return 0;
  f = RD(C->a + 1);
  if (VI(f)->ty != TY_FN || V->example[f] == NULL) return 0;
  (void)vconstfn(V, C->fn);
  vframes(V, VF->off + C->a + 3 + LUA_MINSTACK, 0);
  C->fn = f; C->a++; C->b--; C->pcall = 1;
  V->mm = 1;
  return 1;
}

/* the call at 'pc'; if it is one of a Lua function, the walk goes on in that */
int vcall (VC *V, int pc) {
  const VFrame *F = VF;
  Instruction i = F->code[pc];
  VCall C = {.pc = pc, .a = GETARG_A(i), .b = GETARG_B(i), .want = GETARG_C(i) - 1,
             .pcall = F->pcall ? 2 : 0};
  if (V->nframes >= VMAXFR) return fail(V->R, "v:frames");
  if (GET_OPCODE(i) == OP_TFORCALL) {
    VR *ra = &V->st.s[F->off + C.a];
    ra[5] = RDO(C.a + 3); ra[4] = RDO(C.a + 1); ra[3] = RD(C.a);
    C.a += 3; C.b = 3; C.want++; C.mm = 1;
  }
  C.res = F->off + C.a;
  if (GET_OPCODE(i) == OP_TAILCALL) {  /* (it returns where this function does) */
    C.tail = 1; C.mm = F->mm; C.want = F->want; C.res = F->result; C.pcall = F->pcall;
  }
  C.fn = RD(C.a);
  if (V->R->why) return 0;
  if (!C.mm && VI(C.fn)->ty == TY_FN) C.known = vchoose(V, pc, C.fn);
  if (V->R->why) return 0;
  if (C.b == 0) C.b = V->st.open - (F->off + C.a);
  V->st.open = 0;
  if (!vispcall(V, &C)) {
    int ty = VI(C.fn)->ty;
    if (V->R->why) return 0;
    if (ty == TY_CFN || ty == TY_CCL) return vlibcall(V, pc, C.b - 1);
    if ((!C.mm || C.tail) && (ty == TY_TAB || VISOBJ(C.fn))) {
      VR m = vevent(V, C.fn, TM_CALL);
      if (m) { C.fn = m; C.cm = 1; }
    }
  }
  return venter(V, &C);
}

/* the metamethod 'e' of the value 'x', a table that has one; or 0 */
VR vevent (VC *V, VR x, TMS e) {
  const Table *h, *mt;
  uint32_t nc;
  VR m;
  if (VISOBJ(x)) {
    if ((m = vobmeta(V, x)) == 0 || (mt = (const Table *)V->example[m]) == NULL ||
        nodeof(mt, G(V->R->L)->tmname[e], &nc) == NULL) return 0;
    return vnamed(V, m, G(V->R->L)->tmname[e], 0, 0);
  }
  if (VI(x)->ty != TY_TAB || (h = (const Table *)V->example[x]) == NULL ||
      (mt = h->metatable) == NULL ||
      nodeof(mt, G(V->R->L)->tmname[e], &nc) == NULL) return 0;
  m = WORLD(VO_PTR, TY_TAB, x, 0, (int)offsetof(Table, metatable));
  V->example[m] = (void *)(uintptr_t)mt;
  return vnamed(V, m, G(V->R->L)->tmname[e], 0, PURE(VO_IS, TY_INT, m, vconstint(V, 0), 1));
}

/* a check that table 't' has a layout without 'key', as the one seen; or 0 */
int vlacks (VC *V, VR t, const TString *key, VR guard) {
  Table *h = (Table *)V->example[t];
  int id = h ? luaJ_givelid(V->R->L, h) : 0;
  if (id == 0 || luaJ_lidlacks(V->R->L, h, key) != id) return 0;
  WORLDG(VO_LID, 0, t, 0, id, guard);
  return 1;
}

/* checks that table 'x' has no metamethod 'e'; or 0 */
int vnoevent (VC *V, VR x, TMS e) {
  const Table *h = (const Table *)V->example[x];
  VR m, guard;
  if (h == NULL) return 0;
  m = WORLD(VO_PTR, TY_TAB, x, 0, (int)offsetof(Table, metatable));
  V->example[m] = (void *)(uintptr_t)h->metatable;
  guard = PURE(VO_IS, TY_INT, m, vconstint(V, 0), h->metatable != NULL);
  return h->metatable == NULL || vlacks(V, m, G(V->R->L)->tmname[e], guard);
}

/* the metamethod 'fn' is called by the instruction at 'pc' with 'x', 'y' and, if that
   sets something, 'z'; a result is for register 'res'.  If it is a Lua function the
   walk goes on in that */
int vevcall (VC *V, int pc, VR fn, VR x, VR y, VR z, int res) {
  const VFrame *F = VF;
  VCall C = {.pc = pc, .fn = fn, .a = F->scan->p->maxstacksize, .b = 3 + (z != 0), .mm = 1,
             .pcall = F->pcall ? 2 : 0, .res = F->off + res, .want = (z == 0)};
  VR *s = &V->st.s[F->off + C.a];
  if (fn == 0) return fail(V->R, "v:operand");
  if (V->R->why || V->nframes >= VMAXFR || !vtop(V, F->off + C.a + 4))
    return fail(V->R, "v:frames");
  s[0] = fn; s[1] = x; s[2] = y; s[3] = z ? z : VDEAD;
  return venter(V, &C);
}

/* the metamethod for 'x' and 'y', one of which is a table; or 0 */
VR vbinevent (VC *V, VR x, VR y, TMS e) {
  VDECIDED(x);
  if (ISNUM(x)) {  /* (numbers have none) */
    VR g = vconstint(V, (lua_Integer)(uintptr_t)&G(V->R->L)->mt[LUA_TNUMBER]);
    PURE(VO_IS, TY_INT, WORLD(VO_PTR, TY_INT, g, 0, 0), vconstint(V, 0), 0);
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
    y = GET_OPCODE(i) == OP_MMBINI ? vconstint(V, GETARG_sB(i))
                                   : vconstval(V, &F->scan->p->k[GETARG_B(i)]);
    if (GETARG_k(i)) { VR t = x; x = y; y = t; }
  }
  if (V->R->why) return 0;
  return vevcall(V, pc, vbinevent(V, x, y, (TMS)GETARG_C(i)), x, y, 0,
                 GETARG_A(F->code[pc - 1]));
}

/* the '__index' function, or with 'v' the '__newindex' function, of table 't', which
   has no 'key'; or 0 */
VR vindexer (VC *V, VR t, const TString *key, VR v) {
  const Table *h = (const Table *)V->example[t];
  TMS e = v ? TM_NEWINDEX : TM_INDEX;
  const TValue *o;
  uint32_t nc;
  VR m;
  if (VISOBJ(t) && (m = vobmeta(V, t)) != 0) {
    VR x = vobvalue(V, t, key, 0);
    if (x != 0 && !visnil(V, x)) return 0;
    return ((h = (const Table *)V->example[m]) != NULL &&
            (o = nodeof(h, G(V->R->L)->tmname[e], &nc)) != NULL && ttisLclosure(o)) ?
           vevent(V, t, e) : 0;
  }
  if (VI(t)->ty != TY_TAB || h == NULL || h->metatable == NULL ||
      nodeof(h, key, &nc) != NULL ||
      (o = nodeof(h->metatable, G(V->R->L)->tmname[e], &nc)) == NULL ||
      !ttisLclosure(o) || !vlacks(V, t, key, 0)) return 0;
  return vevent(V, t, e);
}

/* the metamethod of a comparison returns 'r': its way goes on where that leads */
static int vcompared (VC *V, VR r) {
  int k, f = V->frame, ok;
  for (k = VFUNC(VF); k < V->top; k++) V->st.s[k] = VDEAD;
  if (V->R->why) return 0;
  k = VF->callpc;
  V->frame = VF->parent;
  ok = vtest(V, k, r, vkbool(V, 1), VC_EQ);
  V->frame = f;
  return ok;
}

/* the return at 'pc' of an inlined function.  (Its variables are no upvalues and not
   to be closed: that needs OP_CLOSURE or OP_TBC, or an iterator with more) */
int vreturn (VC *V, int pc) {
  const VFrame *F = VF;
  Instruction i = F->code[pc];
  OpCode op = GET_OPCODE(i);
  int a = GETARG_A(i), n = (op == OP_RETURN0) ? 0 : (op == OP_RETURN1) ? 1 : GETARG_B(i) - 1;
  int k, f = V->frame, func = VFUNC(F), to = F->result, want = F->want;
  if (n < 0) n = V->st.open - (F->off + a);
  V->st.open = 0;
  if (F->pcall == 1 && want > 0) { V->st.s[to++] = vkbool(V, 1); want--; }
  if (want < 0) {
    want = n;
    if (!vopened(V, V->frames[F->parent].off, to, n)) return 0;
  }
  if (VISCMP(GET_OPCODE(V->frames[F->parent].code[F->callpc])))
    return vcompared(V, n > 0 ? RDO(a) : vkbool(V, 0));
  for (k = 0; k < want; k++)  /* (each goes further down) */
    V->st.s[to + k] = k < n ? RDW(a + k) : vconstbits(V, TY_NIL, 0);
  k = to == func ? to + k : func;
  for (; k < V->top; k++) V->st.s[k] = VDEAD;
  if (V->R->why) return 0;
  V->frame = F->parent;
  vgoto(V, F->callpc + 1, 0);
  V->frame = f; V->dead = 1;
  return V->R->why == NULL;
}

/* (code) the frames of inlined functions up to 'f' */
static int vpushto (VC *V, int f, int end) {
  const VFrame *F = &V->frames[f], *P;
  const Proto *p;
  Item *t;
  if (f == 0) return 1;
  P = &V->frames[F->parent]; p = P->scan->p;
  if (!vpushto(V, F->parent, end) || !(t = item(V->R, JIT_ST_tr_push))) return 0;
  t->rb = SLOTS(F->off - P->off);
  t->a = SLOTS(F->scan->p->maxstacksize);
  t->cs = (uint32_t)(F->want + 1) | (F->tail ? (uint32_t)CIST_TAIL : 0) |
          (luaJ_mutated("t2.val.callcm") ? 0 : (uint32_t)F->cm << CIST_CCMT);
  t->pc0 = ADDR(p->code + F->callpc + 1);
  t->pc1 = ADDR(luaJ_postaddr(p, F->callpc));
  if (F->mm) {  /* as 'mmframe' does it */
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
  else if (F->nextra) {
    t->st = JIT_ST_tr_pushva;
    t->baked = 1; t->bn[0].off = (uint32_t)(F->nextra - 1 - F->scan->p->numparams);
  }
  return 1;
}

int vpush (VC *V, int f, int open) {
  int end = V->frames[f].off + V->frames[f].scan->p->maxstacksize;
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
                    stencilnamed(V->mm ? "tr_roomc_%d" : "tr_room_%d", depth)))) return 0;
  t->a = SLOTS(size); t->pc1 = ADDR(&R->ref->entry);
  t->x1 = room = vexitref(V, sn, EX_INTERP);
  if (room.v < 0) return 0;
  R->exits[room.v].room = NEEDROOM(size + 1, depth);
  if (V->nspill ||  /* (tier 1 never makes it) */
      V->level) R->ref->nlack = T2_LACKS;  /* (the last call of a recursion lacks it) */
  return 1;
}

#endif
