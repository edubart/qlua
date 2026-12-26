/*
** $Id: ljit_v_learn.c $
** The region compiler (ljit_v.h): versions of a region: what types to expect, and what failed checks teach
** See Copyright Notice in lua.h
*/

#define ljit_v_learn_c

#include "lprefix.h"

#include "lua.h"

#include "ljit.h"

#if defined(LUA_USE_JIT)

#include "ljit_v.h"


#define OWN_GROW	((uint64_t)1 << 61)	/* a store that was none after the last item */
#define OWN_TMP		((uint64_t)1 << 62)	/* the value is in the slot of bit 48 on */
#define MAXINHERIT	16
#define SLOTWHY(why)	((const SlotWhy *)(uintptr_t)((why) & ~OWN_SLOT))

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
  while (v->whys != NULL) {
    SlotWhy *w = v->whys;
    v->whys = w->next;
    free(w);
  }
  if (v->code) luaJ_codefree(js, v->code, v->size);
  free(v);
}

/* the check 'why' failed for the CALL '*i': was it of a function that is new there? */
static int newcallee (lua_State *L, TRVer *v, const TRGuard *g, const Instruction *i) {
  const TValue *o;
  TRFact *f, *e = v->fact + v->nfact;
  int n = 0;
  if (i != g->pc) return 0;
  o = s2v(L->ci->func.p + 1 + g->slot + GETARG_A(*i));
  if (!ttisLclosure(o)) return 0;
  luaJ_keepfn(L, clLvalue(o));
  for (f = v->fact; f < e; f++)
    if (f->callee != NULL && f->key == i) {
      if (f->callee == clLvalue(o)->p) return f->here++ < 2;  /* (it was collected) */
      n++;
    }
  if (n == MAXCALLEE) return 0;
  v->nfact++;
  f->callee = clLvalue(o)->p; f->key = i;
  return 1;
}

/* (the version 'v' to be) the check 'why' failed; 'tag': what it saw; 'now': just now.
   0: nothing new */
static int learnown (lua_State *L, TRVer *v, const TRGuard *g, uint64_t why,
                     int tag, int now) {
  int bit = (why & OWN_FAR) ? OWN_EACH : (why & OWN_GROW) ? OWN_SET : 1 << (why & 3);
  int tmp = !(why & OWN_SLOT) && (why & OWN_TMP), ty = 0;
  int op = -1;  /* of its instruction */
  const void *key;
  TRFact *f;
  if (why & OWN_SLOT) {
    const SlotWhy *w = SLOTWHY(why);
    ty = w->ty; bit = w->bit; why = w->key;
  }
  if (tmp) why &= ((uint64_t)1 << 48) - 1;
  key = (const void *)(uintptr_t)(why & ~(OWN_GROW | OWN_FAR | 3));
  if (!(why & (OWN_SLOT | OWN_WAY | OWN_ANY)))
    op = GET_OPCODE(*(const Instruction *)key);
  if (op == OP_CALL || op == OP_TAILCALL) {
    if (!now) return 0;  /* (which function was that?) */
    if (newcallee(L, v, g, (const Instruction *)key)) return 1;
  }
  for (f = v->fact; f < v->fact + v->nfact; f++)
    if (f->callee == NULL && f->key == key) break;
  if (f == v->fact + v->nfact) { v->nfact++; f->key = key; }
  if (ty) f->types |= 1 << ty;
  if (tag >= 0) f->tag = 0x100u | (uint32_t)tag;
  if (tmp && op >= 0) {
    int isnew = tag >= 0 && vnewtype(f, tag);
    if (op == OP_GETFIELD || op == OP_GETTABUP || op == OP_SELF) {
      if (isnew) return 1;  /* (see 'vanyfield') */
      bit = OWN_SET;
    }
    else if ((op == OP_GETTABLE || op == OP_GETI) && isnew && (f->here & OWN_AGAIN))
      return 1;  /* (see 'vitem') */
  }
  bit = (f->here & bit) == 0 ? bit : (f->here & OWN_AGAIN) == 0 ? OWN_AGAIN : OWN_STUCK;
  if (f->here & bit) return 0;
  if (bit == OWN_STUCK && (f - v->fact >= g->v->nfact || !(g->v->fact[f - v->fact].here & OWN_AGAIN)))
    return 1;  /* (another check of it in the same version) */
  f->here |= bit;
  return 1;
}

/* the check that 'g' just met, for 'learnown' */
static void notefailed (CallInfo *ci, const TRGuard *g) {
  TRVer *v = g->v;
  uint64_t why = g->r->why;
  int i, s = -1;
  for (i = 0; i < v->nfailed && v->failed[i].why != why; i++) ;
  if (i == MAXFAILED) i--;  /* (the last one is the newest) */
  if (i == v->nfailed) v->nfailed++;
  if (v->failed[i].why != why) v->failed[i].n = 0;
  if (why & OWN_SLOT) s = SLOTWHY(why)->slot - g->fslot;
  else if (why & OWN_TMP) s = (int)(why >> 48 & 0x3fff) - g->fslot;
  v->failed[i].why = why; v->failed[i].n++;
  v->failed[i].tag = s < 0 ? -1 : rawtt(s2v(ci->func.p + 1 + s));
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
      const Instruction *at = (const Instruction *)f->key;
      if (f->callee != NULL || at < code + r->head || at > code + r->end) continue;
      if (GET_OPCODE(*at) != OP_GETTABLE && GET_OPCODE(*at) != OP_GETI &&
          GET_OPCODE(*at) != OP_SETTABLE && GET_OPCODE(*at) != OP_SETI) continue;
      for (q = v->fact; q < v->fact + v->nfact && q->key != f->key; q++) ;
      if (q == v->fact + v->nfact) {
        if (v->nfact == n) return;
        *q = *f; v->nfact++;
      }
      else q->here |= f->here;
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
    uint64_t why = g->v->failed[i].why;
    int now = (why == g->r->why);
    if (now || g->v->failed[i].n > 1)
      news |= learnown(L, v, g, why, g->v->failed[i].tag, now);
  }
  if (news) return v;
  free(v);
  return NULL;
}

/* what a failed check at 'key' (as in 'vwhy') has taught, or NULL */
const TRFact *vfact (const VC *V, const void *key) {
  const TRFact *f = V->R->v->fact, *e = f + V->R->v->nfact;
  for (; f < e; f++) if (f->key == key) return f;
  return NULL;
}

/* the type to expect there when 'ty' was seen: a number of either type if a check for
   that one failed before, or for floats: integers among them seldom are all */
int vexpect (const VC *V, const void *key, int ty) {
  const TRFact *f = ISNUMTY(ty) ? vfact(V, key) : NULL;
  return f != NULL && (f->here & (1 << ty | 1 << TY_FLT)) ? TY_MIX : ty;
}

/* that of a way out before 'pc' */
uint64_t vwaykey (const VC *V, int f, int pc) {
  return ADDR(V->fr[f].code + pc) | OWN_WAY;
}

/* the frame of slot 's' at the exit 'sn', and where that frame is */
static const VFrame *vslotof (const VC *V, int sn, int s, int *pc) {
  const VFrame *F = &V->fr[V->sn[sn].f];
  *pc = V->sn[sn].pc;
  for (; F->parent >= 0 && s < VFUNC(F); F = &V->fr[F->parent]) *pc = F->callpc;
  return F;
}

/* the key of the check of slot 's' at the exit 'sn': the same in all versions and
   regions */
static const void *vslotkey (const VC *V, int sn, int s) {
  int pc;
  const VFrame *F = vslotof(V, sn, s, &pc);
  return (const void *)(uintptr_t)(OWN_SLOT | ADDR(F->code + pc) |
                                   (uint64_t)((s - F->off) & 0xff) << 48);
}

/* did the check fail again although it was changed (or it is a 'callee')?  Then the
   instruction runs as in tier 1, or nothing is taken for granted */
int vnolearn (const TRFact *f) {
  OpCode op;
  if (f->callee) return 1;
  if ((uintptr_t)f->key & OWN_ANY) return 0;  /* ('vnotany') */
  if (f->key && !((uintptr_t)f->key & (OWN_SLOT | OWN_WAY))) {
    op = GET_OPCODE(*(const Instruction *)f->key);
    if ((op == OP_SETTABLE || op == OP_SETI) && !(f->here & OWN_STUCK))
      return 0;  /* (VO_SET takes all but keys that are no integers) */
    if ((op == OP_GETFIELD || op == OP_GETTABUP || op == OP_SELF ||
         op == OP_GETTABLE || op == OP_GETI) && !(f->here & OWN_STUCK))
      return 0;  /* ('vanyfield', and 'vitem' gives a TY_WAYS) */
    if ((op == OP_SETFIELD || op == OP_SETTABUP || op == OP_TFORCALL ||
         op == OP_TFORPREP) && !(f->here & OWN_STUCK))
      return 0;  /* (one of any type, 'vnamed'; 'ventries') */
    if (op == OP_CALL && !(f->here & OWN_STUCK) &&
        GET_OPCODE(((const Instruction *)f->key)[1]) == OP_TFORPREP) return 0;  /* ('veach') */
  }
  if (f->here & OWN_AGAIN) return 1;
  if (!(f->here >> 3 & 1)) return 0;  /* (it was no number of either type) */
  if ((uintptr_t)f->key & (OWN_SLOT | OWN_WAY)) return 1;
  op = GET_OPCODE(*(const Instruction *)f->key);
  return op != OP_GETTABLE && op != OP_GETI && op != OP_CALL;  /* (table.remove) */
}

/* the type that a slot has if it is no nil, when it had the types 'seen' and one of the
   first three is the only one beside nil; or 0 */
int voptseen (int seen) {
  int ty;
  for (ty = TY_TAB; ty > 0 && seen != (1 << ty | 1 << TY_NIL); ty--) ;
  return ty;
}

/* the types (a bit each) that tier 1 saw the instruction at 'pc' of 'p' give */
static int vt1saw (const Proto *p, int pc) {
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

/* the types that slot 's' had in tier 1 at the exit 'sn', if an instruction just before
   gives its value; or else 0 */
static int vslotsaw (const VC *V, int sn, int s) {
  int k, pc;
  const VFrame *F = vslotof(V, sn, s, &pc);
  s -= F->off;
  for (k = pc - 1; k >= 0 && k > pc - 6; k--) {
    Instruction i = F->code[k];
    OpCode op = GET_OPCODE(i);
    if (testAMode(op) && GETARG_A(i) == s) return vt1saw(F->sc->p, k);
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
int vsaw (const VC *V, int e, int s, void **ex, const TRFact **f, int *opt) {
  TR *R = V->R;
  TRFact *g;
  const TValue *o = frameval(R, s);  /* (an inlined function's:
                                      what a call of it left there; no dead objects, see
                                      'traversethread') */
  const void *key = vslotkey(V, V->er[e].snap, s);
  VR r;
  int ty, saw;
  if ((*f = g = (TRFact *)(uintptr_t)vfact(V, key)) != NULL) {
    TValue u;  /* (what was there when it failed) */
    if (vnolearn(g)) return 0;
    settt_(&u, cast_byte(g->tag));
    g->types |= 1 << vtypeof(&u);
    if ((ty = *opt = voptseen(g->types)) != 0) settt_(&u, vtags[ty]);
    *ex = (o && rawtt(o) == rawtt(&u) && iscollectable(o)) ? gcvalue(o) : NULL;
    if (ty) return TY_OPT;
    ty = vtypeof(&u);  /* (what failed may have been left there by others) */
    return ISNUMTY(ty) && (g->here >> ty & 1) ? TY_MIX : ty;
  }
  for (; (r = V->er[e].old[s]) == 0 && e != 0; e = V->er[e].up) ;
  if (r == 0 || r == VDEAD || VI(r)->ty == TY_WAYS) {
    if (s >= R->p->maxstacksize && (o == NULL || ttisnil(o)))
      o = (V->f > 0 && VF->sc->p == R->p && s >= VF->off) ? frameval(R, s - VF->off) : NULL;
    ty = vtypeof(o);
    *ex = ty != 0 && (iscollectable(o) || ttislcf(o)) ? val_(o).p : NULL;
  }
  else {
    ty = VI(r)->ty;
    *ex = ty == TY_CFN && ISK(r) ? (void *)(uintptr_t)KINT(r) : V->ex[r];
    if (ty == TY_OPT) {
      ty = o && ttisnil(o) ? TY_NIL : VI(VI(r)->a)->ty; *ex = V->ex[VI(r)->a];
    }
  }
  if (ty == TY_MIX) ty = (o && ttisinteger(o)) ? TY_INT : TY_FLT;
  if ((saw = vslotsaw(V, V->er[e].snap, s)) == 0) return ty;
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
int vanyto (VC *V, VR r, int b) {
  int k = V->tmp ? V->tmp : 1;
  if (k >= VMAXSPARE) { V->R->why = "v:types"; return 1; }
  V->tmp = k + 1;
  vputspare(V, r, k, b);
  return k;
}

static uint64_t vslotwhy (const VC *V, uint64_t key, int slot, int bit, int ty) {
  SlotWhy *w, **l = &V->R->v->whys;
  for (w = *l; w != NULL; w = w->next)
    if (w->key == key && w->slot == slot && w->bit == bit && w->ty == ty) break;
  if (w == NULL) {
    if ((w = (SlotWhy *)malloc(sizeof(SlotWhy))) == NULL) return 0;
    w->next = *l; w->key = key; w->slot = slot; w->bit = bit; w->ty = ty;
    *l = w;
  }
  return ADDR(w) | OWN_SLOT;
}

/* what failed at check 'i': the instruction and the type in two bits, or a SlotWhy (0:
   out of memory) */
uint64_t vwhy (const VC *V, const VIns *i) {
  const Instruction *q = V->fr[i->from >> 24].code + (i->from & 0xffffff);
  uint64_t ty = i->ty == TY_MIX || i->op == VO_ITEMN || i->op == VO_SLOTN ||
           i->op == VO_SLOTIS || i->op == VO_GROW || (i->op == VO_TMP && (i->k & 3) == 1) ? 3 :
           ISNUMTY(i->ty) ? i->ty : 0;
  if (i->op == VO_SLOT || i->op == VO_SLOTN || i->op == VO_SLOTIS)
    return vslotwhy(V, ADDR(vslotkey(V, i->exit, i->k)), i->k, 1 << ty,
                    i->op == VO_SLOT ? i->ty : 0);
  if (i->op == VO_ATIS || i->op == VO_ATTAG)
    ty = 3 | OWN_TMP | (uint64_t)V->top << 48;
  else if (i->op != VO_TAG && i->op != VO_ALL && i->op != VO_ITEMN && i->op != VO_TMP &&
      i->op != VO_TMPIS && i->op != VO_GROW) ty = 0;
  if (i->op == VO_TMP || i->op == VO_TMPIS)
    ty |= OWN_TMP | (uint64_t)VTMPAT(V, i) << 48 | (VI(i->a)->ty == TY_WAYS ? OWN_ANY : 0);
  if (i->op == VO_GROW || i->op == VO_GETA || i->op == VO_KEY ||
      i->op == VO_NEXT) ty = OWN_GROW;
  if (i->op == VO_LID && GET_OPCODE(*q) >= OP_GETTABUP && GET_OPCODE(*q) <= OP_SELF)
    ty = OWN_FAR;  /* (see 'vfixed') */
  return ADDR(q) | ty;
}

/* how often guard 'g' fails before the region gets a version for it.  A compile takes time
   by its size.  Twice as long as in the version before: then a version learns from
   several of them */
static uint64_t worthwhile (lua_State *L, const JitT2Ref *r, const TRGuard *g) {
  uint64_t n = luaJ_threshold(L, 1), size = n * g->v->size;
  size = (size << (r->nver < 7 ? r->nver - 1 : 6)) >> 19;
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
