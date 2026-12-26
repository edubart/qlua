/*
** $Id: ljit_v_learn.c $
** The region compiler (ljit_v.h): versions of a region: what types to expect, and what
** failed checks teach
** See Copyright Notice in lua.h
*/

#define ljit_v_learn_c

#include "lprefix.h"

#include "lua.h"

#include "ljit.h"

#if defined(LUA_USE_JIT)

#include "ljit_v.h"


#define MAXINHERIT	16

/* the value in slot 's' of the live frame, or NULL */
const TValue *frameval (TR *R, int s) {
  return R->base + s < R->L->stack_last.p ? s2v(R->base + s) : NULL;
}

void freever (struct JitState *js, TRVer *v) {
  while (v->guards != NULL) {
    TRGuard *g = v->guards;
    v->guards = g->next;
    free(g);
  }
  while (v->tpls != NULL) {
    VTpl *d = v->tpls;
    v->tpls = d->next;
    free(d);
  }
  if (v->code) luaJ_codefree(js, v->code, v->size);
  free(v->checks);
  free(v);
}

TRSite siteof (const Instruction *pc, int part) {
  TRSite a; a.pc = pc; a.part = part; return a;
}

static int samesite (TRSite a, TRSite b) { return a.pc == b.pc && a.part == b.part; }

static int samecheck (const TRCheck *a, const TRCheck *b) {
  return samesite(a->at, b->at) && a->slot == b->slot && a->expected == b->expected &&
         a->ty == b->ty;
}

/* a check failed for the CALL '*i': was it of a function that is new there? */
static int newcallee (lua_State *L, TRVer *v, const TRGuard *g, const Instruction *i) {
  const TValue *o;
  TRFact *f, *e = v->fact + v->nfact;
  int n = 0;
  if (i != g->pc) return 0;
  o = s2v(L->ci->func.p + 1 + g->slot + GETARG_A(*i));
  if (!ttisLclosure(o)) return 0;
  luaJ_keepfn(L, clLvalue(o));
  for (f = v->fact; f < e; f++)
    if (f->callee != NULL && f->at.pc == i) {
      if (f->callee == clLvalue(o)->p) return f->ncallee++ < 4;  /* (it was collected) */
      n++;
    }
  if (n == MAXCALLEE) return 0;
  v->nfact++;
  f->callee = clLvalue(o)->p; f->at = siteof(i, AT_VALUE);
  return 1;
}

/* (the version 'v' to be) check 'c' failed; 'tag': what it saw, or -1; 'now': just now.
   0: nothing new */
static int learn (lua_State *L, TRVer *v, const TRGuard *g, const TRCheck *c,
                  int tag, int now) {
  int bit = c->expected, op = c->at.part == AT_VALUE ? (int)GET_OPCODE(*c->at.pc) : -1;
  TRFact *f;
  if (op == OP_CALL || op == OP_TAILCALL) {
    if (!now) return 0;  /* (which function was that?) */
    if (newcallee(L, v, g, c->at.pc)) return 1;
  }
  for (f = v->fact; f < v->fact + v->nfact; f++)
    if (f->callee == NULL && samesite(f->at, c->at)) break;
  if (f == v->fact + v->nfact) { v->nfact++; f->at = c->at; }
  if (c->ty) f->types |= 1 << c->ty;
  if (tag >= 0) f->tag = 0x100u | (uint32_t)tag;
  if (c->slot >= 0 && op >= 0) {
    int isnew = tag >= 0 && vnewtype(f, tag);
    if (op == OP_GETFIELD || op == OP_GETTABUP || op == OP_SELF || bit == FAILED_PLACE) {
      if (isnew) return 1;  /* (see 'vanyfield', 'vrawany') */
      bit = FAILED_PLACE;
    }
    else if ((op == OP_GETTABLE || op == OP_GETI) && isnew && (f->failed & FAILED_AGAIN))
      return 1;  /* (see 'vitem') */
  }
  if (bit == FAILED_STUCK) { f->failed |= FAILED_STUCK | FAILED_AGAIN; return 1; }
  if (f->failed & bit) bit = (f->failed & FAILED_AGAIN) ? FAILED_STUCK : FAILED_AGAIN;
  if (f->failed & bit) return 0;
  if (bit == FAILED_STUCK && (f - v->fact >= g->v->nfact ||
                              !(g->v->fact[f - v->fact].failed & FAILED_AGAIN)))
    return 1;  /* (another check of it in the same version) */
  f->failed |= bit;
  return 1;
}

/* the check that 'g' just met, for 'learn' */
static void notefailed (CallInfo *ci, const TRGuard *g) {
  TRVer *v = g->v;
  int i, k = (int)g->r->failed;
  const TRCheck *c = &v->checks[k];
  for (i = 0; i < v->nfailed && v->failed[i].check != k; i++) ;
  if (i == v->nfailed)  /* (at another exit?) */
    for (i = 0; i < v->nfailed && !samecheck(&v->checks[v->failed[i].check], c); i++) ;
  if (i == MAXFAILED) v->failed[--i].n = 0;  /* (the last one is the newest) */
  else if (i == v->nfailed) v->nfailed++;
  v->failed[i].check = k; v->failed[i].n++;
  v->failed[i].tag = c->slot < 0 ? -1 : rawtt(s2v(ci->func.p + 1 + c->slot - g->fslot));
}

/* the first version 'v' of region 'r' begins with what other regions of the function
   learned about its items: 'n' facts, at most */
static void inherit (TRVer *v, const JitT2Ref *r, int n) {
  const JitT2Proto *o = r->owner;
  const Instruction *code = o->p->code;
  const TRFact *f, *e;
  TRFact *q;
  int i;
  for (i = 0; i < o->n; i++) {
    if (o->r[i].ver == NULL) continue;
    for (f = o->r[i].ver->fact, e = f + o->r[i].ver->nfact; f < e; f++) {
      const Instruction *at = f->at.pc;
      if (f->callee != NULL || f->at.part != AT_VALUE ||
          at < code + r->head || at > code + r->end) continue;
      if (GET_OPCODE(*at) != OP_GETTABLE && GET_OPCODE(*at) != OP_GETI &&
          GET_OPCODE(*at) != OP_SETTABLE && GET_OPCODE(*at) != OP_SETI) continue;
      for (q = v->fact; q < v->fact + v->nfact && !samesite(q->at, f->at); q++) ;
      if (q == v->fact + v->nfact) {
        if (v->nfact == n) return;
        *q = *f; v->nfact++;
      }
      else q->failed |= f->failed;
    }
  }
}

/* a version of region 'r' to be: the first one, or with the facts of the one that the
   guard 'g' is in and what failed there (all of it: that saves versions).  NULL:
   nothing new */
TRVer *newver (lua_State *L, const JitT2Ref *r, const TRGuard *g) {
  int i, news = 0, n = g ? g->v->nfact + g->v->nfailed : MAXINHERIT;
  TRVer *v = (TRVer *)calloc(1, sizeof(TRVer) + (size_t)n * sizeof(TRFact));
  if (v == NULL) return NULL;
  if (g == NULL) { inherit(v, r, n); return v; }
  memcpy(v->fact, g->v->fact, (size_t)g->v->nfact * sizeof(TRFact));
  v->nfact = g->v->nfact;
  for (i = 0; i < g->v->nfailed; i++) {
    const TRCheck *c = &g->v->checks[g->v->failed[i].check];
    int now = samecheck(c, &g->v->checks[g->r->failed]);
    if (now || g->v->failed[i].n > 1)
      news |= learn(L, v, g, c, g->v->failed[i].tag, now);
  }
  if (news) return v;
  free(v);
  return NULL;
}

/* what failed checks have taught there, or NULL */
TRFact *vfactat (const VC *V, TRSite at) {
  TRFact *f = V->R->ver->fact, *e = f + V->R->ver->nfact;
  for (; f < e; f++) if (samesite(f->at, at)) return f;
  return NULL;
}

/* the same for what instruction 'pc' does or gives */
TRFact *vfact (const VC *V, const Instruction *pc) {
  return vfactat(V, siteof(pc, AT_VALUE));
}

/* the type to expect when 'ty' was seen: a number of either type if a check for
   that one failed before, or for floats: integers among them seldom are all */
int vexpect (const TRFact *f, int ty) {
  return ISNUMTY(ty) && f != NULL && (f->failed & (1 << ty | FAILED_FLT)) ? TY_MIX : ty;
}

/* the frame of slot 's' at the exit 'sn', and where that frame is */
static const VFrame *vslotof (const VC *V, int sn, int s, int *pc) {
  const VFrame *F = &V->frames[V->snaps[sn].frame];
  *pc = V->snaps[sn].pc;
  for (; F->parent >= 0 && s < VFUNC(F); F = &V->frames[F->parent]) *pc = F->callpc;
  return F;
}

/* the site of the check of slot 's' at the exit 'sn' */
static TRSite vslotsite (const VC *V, int sn, int s) {
  int pc;
  const VFrame *F = vslotof(V, sn, s, &pc);
  return siteof(F->code + pc, s - F->off);
}

/* did the check fail again although it was changed (or it is a 'callee')?  Then the
   instruction runs as in tier 1, or nothing is taken for granted */
int vnolearn (const TRFact *f) {
  int isval = f->at.part == AT_VALUE;
  if (f->callee) return 1;
  if (f->at.part == AT_OPERAND) return 0;  /* ('vnotany') */
  if (isval && !(f->failed & FAILED_STUCK)) switch (GET_OPCODE(*f->at.pc)) {
    case OP_SETTABLE: case OP_SETI:  /* (VO_SET takes all but keys that are no integers) */
    case OP_GETFIELD: case OP_GETTABUP: case OP_SELF:  /* ('vanyfield') */
    case OP_GETTABLE: case OP_GETI:  /* ('vitem' gives a TY_WAYS) */
    case OP_SETFIELD: case OP_SETTABUP:  /* (one of any type, 'vnamed') */
    case OP_TFORCALL: case OP_TFORPREP: return 0;  /* ('ventries') */
    case OP_CALL:
      if (GET_OPCODE(f->at.pc[1]) == OP_TFORPREP) return 0;  /* ('veach') */
      break;
    default: break;
  }
  if (f->failed & FAILED_AGAIN) return 1;
  return (f->failed & FAILED_NUM) &&
         !(isval && GET_OPCODE(*f->at.pc) == OP_CALL);  /* (table.remove) */
}

/* the type that a slot has if it is no nil, when it had the types 'seen' and one of the
   first three is the only one beside nil; or 0 */
int voptseen (int seen) {
  int ty;
  for (ty = TY_TAB; ty > 0 && seen != (1 << ty | 1 << TY_NIL); ty--) ;
  return ty;
}

/* the types (a bit each) that tier 1 saw the instruction at 'pc' of 'p' give */
static int vtier1saw (const Proto *p, int pc) {
  uint32_t m = luaJ_t1saw(p, pc);
  int b, types = 0;
  for (b = 0; m >> b; b++)
    if (m >> b & 1) {
      TValue u;
      settt_(&u, cast_byte(b == 20 || (b >= 4 && b <= 8) ? ctb(b) : b));
      types |= 1 << (ttisnil(&u) ? TY_NIL : vtypeof(&u));
    }
  return types;
}

/* those that it saw the current instruction give, but for numbers: one that gave integers
   and floats most often gives one of them here */
static int vt1others (const VC *V) {
  return vtier1saw(VF->scan->p, V->pc) & ~(1 << TY_INT | 1 << TY_FLT);
}

/* the types that slot 's' had in tier 1 at the exit 'sn', if an instruction just before
   gives its value; or else 0 */
static int vslotsaw (const VC *V, int sn, int s) {
  int k, pc;
  const VFrame *F = vslotof(V, sn, s, &pc);
  s -= F->off;
  for (k = pc - 1; k >= 0 && k > pc - 6; k--) {
    Instruction i = F->code[k];
    OpCode op = GET_OPCODE(i);
    if (testAMode(op) && GETARG_A(i) == s) return vtier1saw(F->scan->p, k);
    if (op == OP_CALL && s > GETARG_A(i)) return 0;
    if (op == OP_SELF && s == GETARG_A(i) + 1) return 0;
    if (op == OP_JMP || VISCMP(op) || op == OP_FORLOOP || op == OP_TFORLOOP ||
        op == OP_TFORCALL || op == OP_LOADNIL) return 0;
  }
  return 0;
}

/* the type that is expected of slot 's' at the start of era 'e', and the object: as a
   failed check has taught ('*f'), as before it, or else as seen; 0: none.  TY_OPT: '*opt'
   or nil */
int vslottype (const VC *V, int e, int s, void **ex, TRFact **f, int *opt) {
  TR *R = V->R;
  TRFact *g;
  const TValue *o = frameval(R, s);  /* (an inlined function's:
                                      what a call of it left there; no dead objects, see
                                      'traversethread') */
  VR r;
  int ty, saw;
  if ((*f = g = vfactat(V, vslotsite(V, V->eras[e].snap, s))) != NULL) {
    TValue u;  /* (what was there when it failed) */
    if (vnolearn(g)) return 0;
    settt_(&u, cast_byte(g->tag));
    g->types |= 1 << vtypeof(&u);
    if ((ty = *opt = voptseen(g->types)) != 0) settt_(&u, vtags[ty]);
    *ex = (o && rawtt(o) == rawtt(&u) && iscollectable(o)) ? gcvalue(o) : NULL;
    if (ty) return TY_OPT;
    ty = vtypeof(&u);  /* (what failed may have been left there by others) */
    return ISNUMTY(ty) && (g->failed >> ty & 1) ? TY_MIX : ty;
  }
  for (; (r = V->eras[e].old[s]) == 0 && e != 0; e = V->eras[e].up) ;
  if (r == 0 || r == VDEAD || VI(r)->ty == TY_WAYS) {
    if (s >= R->p->maxstacksize && (o == NULL || ttisnil(o)))
      o = (V->frame > 0 && VF->scan->p == R->p && s >= VF->off) ? frameval(R, s - VF->off) : NULL;
    ty = vtypeof(o);
    *ex = ty != 0 && (iscollectable(o) || ttislcf(o)) ? val_(o).p : NULL;
  }
  else {
    ty = VI(r)->ty;
    *ex = ty == TY_CFN && ISK(r) ? (void *)(uintptr_t)KINT(r) : V->example[r];
    if (ty == TY_OPT) {
      ty = o && ttisnil(o) ? TY_NIL : VI(VI(r)->a)->ty; *ex = V->example[VI(r)->a];
    }
  }
  if (ty == TY_MIX) ty = (o && ttisinteger(o)) ? TY_INT : TY_FLT;
  if ((saw = vslotsaw(V, V->eras[e].snap, s)) == 0) return ty;
  if (saw == (1 << TY_INT | 1 << TY_FLT)) return TY_MIX;
  if ((*opt = voptseen(saw)) != 0) {
    if (ty != *opt) *ex = NULL;
    return TY_OPT;
  }
  if (!(saw & 1 << ty)) {  /* (what is there now is of another place) */
    for (ty = 1; !(saw & 1 << ty); ty++) ;
    *ex = NULL;
  }
  return ty;
}

/* 'r', of any type, goes to a new spare slot at the end of block 'b' */
int vtospare (VC *V, VR r, int b) {
  int k = vnewspare(V, 1);
  if (k) vputspare(V, r, k, b);
  return k;
}

/* what the check 'i' is about */
TRCheck vcheckof (const VC *V, const VIns *i) {
  const Instruction *q = V->frames[i->from >> 24].code + (i->from & 0xffffff);
  int ty = i->ty == TY_MIX ? FAILED_NUM : ISNUMTY(i->ty) ? 1 << i->ty : FAILED_OTHER;
  TRCheck c;
  c.at = siteof(q, AT_VALUE); c.slot = -1; c.expected = FAILED_OTHER; c.ty = 0;
  switch (i->op) {
    case VO_SLOT: case VO_SLOTN: case VO_SLOTIS:
      c.at = vslotsite(V, i->exit, i->k); c.slot = (short)i->k;
      c.expected = (unsigned char)(i->op == VO_SLOT ? ty : FAILED_NUM);
      if (i->op == VO_SLOT) c.ty = i->ty;
      break;
    case VO_TMP: case VO_TMPIS:
      if (VI(i->a)->ty == TY_WAYS) c.at.part = AT_OPERAND;
      c.slot = (short)VTMPAT(V, i);
      c.expected = (unsigned char)(i->op == VO_TMP && (i->k & 3) == 1 ? FAILED_NUM : ty);
      if (VI(i->a)->op == VO_GET && VI(i->a)->c && VI(i->a)->k == VRAW)
        c.expected = FAILED_PLACE;
      break;
    case VO_ATIS: case VO_ATTAG: c.slot = (short)V->top; c.expected = FAILED_NUM; break;
    case VO_ITEMN: c.expected = FAILED_NUM; break;
    case VO_TAG: case VO_ALL: c.expected = (unsigned char)ty; break;
    case VO_GROW: case VO_GETA: case VO_KEY: case VO_NEXT: case VO_MTOF:
      c.expected = FAILED_PLACE; break;
    case VO_LID:
      if (GET_OPCODE(*q) >= OP_GETTABUP && GET_OPCODE(*q) <= OP_SELF)
        c.expected = FAILED_EARLY;  /* (see 'vfixed') */
      break;
    default: break;
  }
  return c;
}

/* how often guard 'g' fails before the region gets a version for it.  A compile takes time
   by its size.  Twice as long as in the version before: then a version learns from
   several of them.  Not so long for a call: the function that it met may be collected */
static uint64_t worthwhile (lua_State *L, const JitT2Ref *r, const TRGuard *g) {
  uint64_t n = luaJ_threshold(L, 1), size = n * g->v->size;
  int call = GET_OPCODE(*g->v->checks[r->failed].at.pc) == OP_CALL;
  size = (size << (r->nver < 7 ? r->nver - 1 : 6)) >> (call ? 19 : 17);
  return size > n / 8 ? size : n / 8;
}

/* a check failed (all registers are in their slots); it goes on in tier 1.  When it keeps
   failing, the region gets a version for what was seen, which is entered from now on */
void luaJ_h_trdeopt (lua_State *L, CallInfo *ci, TRGuard *g) {
  JitT2Ref *r = g->r;
  r->ndeopt++;
  if (g->tried) return;
  notefailed(ci, g);
  if (++g->n < worthwhile(L, r, g) || g->n * 32 < r->nentry || r->state != T2S_ON ||
      (r->size >= T2_MAXCODE && !luaJ_mutated("t2.ver.cap"))) return;
  g->tried = 1;
  (void)costof(2, luaJ_tr_compile(L, ci, r, g));
}

void luaJ_tr_free (struct JitState *js, JitT2Ref *r) {
  while (r->ver != NULL) {
    TRVer *v = r->ver;
    r->ver = v->next;
    freever(js, v);
  }
}

#endif
