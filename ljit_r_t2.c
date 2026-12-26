/*
** $Id: ljit_r_t2.c $
** Copy-and-patch JIT, tier 2: candidates, their states, statistics
** (overview: ljit_t2.h; the region compiler: ljit_v.c)
** See Copyright Notice in lua.h
*/

#define ljit_r_t2_c
#define LUA_CORE

#include "lprefix.h"

#include "lua.h"

#include "ljit.h"

#if defined(LUA_USE_JIT)

#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "ldo.h"
#include "lgc.h"
#include "lmem.h"
#include "lobject.h"
#include "lopcodes.h"
#include "lstate.h"
#include "ltable.h"

#include "ljit_emit.h"
#include "ljit_t2.h"


/*
** {======================================================
** Candidates (tier-1 compile time)
** =======================================================
*/

/* the head of the loop closed at 'pc', or -1 */
static int loopat (const JitCtx *J, int pc) {
  Instruction i = J->code[pc];
  OpCode op = GET_OPCODE(i);
  int h = -1;
  if (op == OP_FORLOOP || op == OP_TFORLOOP) h = pc + 1 - GETARG_Bx(i);
  else if (op == OP_JMP && GETARG_sJ(i) < 0) {
    OpCode prev = (pc > 0) ? GET_OPCODE(J->code[pc - 1]) : OP_MOVE;
    if (prev < OP_EQ || prev > OP_TESTSET)  /* (else the test's) */
      h = pc + 1 + GETARG_sJ(i);
  }
  else if (op >= OP_EQ && op <= OP_TESTSET && pc + 1 < J->sizecode &&
           GETARG_sJ(J->code[pc + 1]) < 0)
    h = pc + 2 + GETARG_sJ(J->code[pc + 1]);
  return (h <= pc) ? h : -1;
}


/* is the whole function a candidate?  (Not a main chunk, which runs once) */
static int funcand (const JitCtx *J) {
  OpCode last = GET_OPCODE(J->code[J->sizecode - 1]);
  return J->p->linedefined > 0 && J->sizecode >= 4 &&
         (last == OP_RETURN || last == OP_RETURN0 || last == OP_RETURN1);
}


static JitT2Ref *addcand (const JitCtx *J, JitT2Proto *tp, int head, int end) {
  JitT2Ref *r = &tp->r[tp->n++];
  r->head = head; r->end = end;
  if ((r->nhot = luaJ_threshold(J->L, 0)) == 0) r->nhot = 1;
  r->owner = tp; r->state = T2S_NEW;
  luaJ_t2_stats(tp->js)->ncand++;
  return r;
}


void *luaJ_t2_select (JitCtx *J) {
  int pc, h, n = 0, fun = funcand(J);
  JitT2Proto *tp;
  for (pc = 0; pc < J->sizecode; pc++) n += (loopat(J, pc) >= 0);
  if (n + fun == 0) return NULL;
  tp = (JitT2Proto *)calloc(1, sizeof(JitT2Proto) +
                               (size_t)(n + fun - 1) * sizeof(JitT2Ref));
  if (tp == NULL) return NULL;
  tp->p = J->p;
  tp->js = J->js;
  if (fun)  /* (with '...': from where OP_VARARGPREP has moved the frame) */
    addcand(J, tp, isvararg(J->p) != 0, J->sizecode - 1)->fun = 1;
  for (pc = 0; pc < J->sizecode; pc++)
    if ((h = loopat(J, pc)) >= 0) addcand(J, tp, h, pc);
  return tp;
}


/* the candidate that ends at 'pc' (they are in this order, but for the
   function: the first one, which ends last) */
JitT2Ref *luaJ_t2_ref (void *t2, int pc) {
  JitT2Proto *tp = (JitT2Proto *)t2;
  int lo = tp->r[0].fun, hi = tp->n - 1;
  if (lo && tp->r[0].end == pc) return &tp->r[0];
  while (lo < hi) {
    int mid = (lo + hi) / 2;
    if (tp->r[mid].end < pc) lo = mid + 1;
    else hi = mid;
  }
  lua_assert(tp->r[lo].end == pc);
  return &tp->r[lo];
}

/* }====================================================== */


/*
** {======================================================
** Inlined Protos: a region dies with any of them
** =======================================================
*/

typedef struct T2Dep {
  JitT2Ref *r;
  struct T2Dep *pnext, **pprev;  /* the Proto's list (pprev NULL: off it) */
  struct T2Dep *rnext;           /* the region's list */
} T2Dep;

int luaJ_t2_adddep (lua_State *L, JitT2Ref *r, Proto *p) {
  void **head = luaJ_t2_depsof(L, p);
  T2Dep *d;
  if (head == NULL || (d = (T2Dep *)malloc(sizeof(T2Dep))) == NULL) return 0;
  d->r = r;
  d->rnext = r->deps; r->deps = d;
  d->pnext = (T2Dep *)*head;
  d->pprev = (T2Dep **)head;
  if (d->pnext) d->pnext->pprev = &d->pnext;
  *head = d;
  return 1;
}


/* a Proto is freed: kill the regions that inlined it (its address may be
   reused by another Proto, which the guards would take for it) */
void luaJ_t2_depsfree (void *deps) {
  T2Dep *d = (T2Dep *)deps, *next;
  for (; d != NULL; d = next) {
    next = d->pnext;
    if (!luaJ_mutated("t2.inl.inval")) luaJ_t2_unprobe(d->r);
    d->pnext = NULL; d->pprev = NULL;
  }
}


static void freedeps (JitT2Ref *r) {
  T2Dep *d = r->deps, *next;
  for (; d != NULL; d = next) {
    next = d->rnext;
    if (d->pprev != NULL) {
      *d->pprev = d->pnext;
      if (d->pnext) d->pnext->pprev = d->pprev;
    }
    free(d);
  }
  r->deps = NULL;
}

/* }====================================================== */


/*
** The probe of a candidate without code: compile its region from the live
** frame.  Never throws, allocates no Lua memory, runs no Lua code.
*/
void *luaJ_h_t2enter (lua_State *L, CallInfo *ci, JitT2Ref *r) {
  r->state = T2S_OFF;
  if (luaJ_t2_stats(G(L)->jit)->off ||
      !costof(2, luaJ_tr_compile(L, ci, r, NULL))) {
    luaJ_t2_stats(G(L)->jit)->nrejected++;
    luaJ_t2_unprobe(r);
    return NULL;
  }
  r->state = T2S_ON;
  return r->entry;
}


void luaJ_t2_free (struct JitState *js, void *t2) {
  JitT2Proto *tp = (JitT2Proto *)t2;
  JitT2Stats *t = luaJ_t2_stats(js);
  int i;
  if (tp == NULL) return;
  for (i = 0; i < tp->n; i++) {
    JitT2Ref *r = &tp->r[i];
    t->nentry += r->nentry;
    t->ndeopt += r->ndeopt;
    if (r->deps != NULL) t->ninlent += r->nentry;
    freedeps(r);
    luaJ_tr_free(js, r);
  }
  free(tp);
}


void luaJ_t2_printstats (const JitT2Stats *t) {
  fprintf(stderr, "[jit] tier2: candidates %lu, compiled %lu, rejected %lu; "
          "entries %lu; deopts %lu; inlined: compiled %lu, entries %lu\n",
          t->ncand, t->ncompiled, t->nrejected, t->nentry, t->ndeopt,
          t->ninlcomp, t->ninlent);
}


#if defined(LUAJ_STATS)
#include <time.h>

static struct { unsigned long n, bytes, ns; } cost[3];  /* 0: not compiling */

/* the time from now on is for tier 't'; what it was for before */
int luaJ_costclock (int t) {
  static int cur = 0;
  static unsigned long last = 0;
  struct timespec ts;
  unsigned long now;
  int old = cur;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  now = (unsigned long)ts.tv_sec * 1000000000ul + (unsigned long)ts.tv_nsec;
  cost[cur].ns += now - last;
  last = now; cur = t;
  return old;
}

void luaJ_costadd (int t, size_t n) {
  cost[t].n++; cost[t].bytes += n;
}

void luaJ_costprint (void) {  /* pieces, bytes, ns of tier 1, then tier 2 */
  fprintf(stderr, "[jit] cost: %lu %lu %lu %lu %lu %lu\n", cost[1].n,
          cost[1].bytes, cost[1].ns, cost[2].n, cost[2].bytes, cost[2].ns);
}
#endif

/* the virtual table 'd' gets real, in slot 'ra': as a copy of its constructor's
   template, or step by step */
void luaJ_h_real (lua_State *L, StkId base, StkId ra, void *tpl) {
  VTpl *d = (VTpl *)tpl;
  StkId top = L->top.p;
  Table *t = d->tpl ? luaJ_h_newtpl(L, (JitTpl *)(uintptr_t)d->tpl) : NULL;
  int k, copy = (t != NULL);
  if (d->whole && copy) {  /* (nothing can be collected meanwhile) */
    for (k = 0; k < d->n; k++) {
      const TValue *v = s2v(base + d->f[k].slot);
      TValue *o = (TValue *)((char *)t->node + d->f[k].at);
      setobj(L, o, v);
    }
    sethvalue2s(L, ra, t);
    if (d->mt != 0) t->metatable = hvalue(s2v(base + d->mt));
    invalidateTMcache(t);  /* (one may be '__index': 'morekeys') */
    return;
  }
  L->top.p = base + d->top;  /* (an emergency collection) */
  if (copy) { sethvalue2s(L, ra, t); }
  else if (d->tpl == NULL || isdummy(&d->tpl->t) || luaJ_mutated("t2.obj.realdue")) {
    luaJ_h_newtable(L, ra, d->nh, d->na);
    t = hvalue(s2v(ra));
  }
  else {  /* a collection is due: the same table */
    const Table *b = &d->tpl->t;
    luaJ_h_newtable(L, ra, sizenode(b), b->asize);
    t = hvalue(s2v(ra));
    memcpy(t->node, b->node, sizenode(b) * sizeof(Node));
    if (d->tpl->nhead > 0) LASTFREE(t->node) = t->node + (LASTFREE(b->node) - b->node);
    copy = 1;
  }
  for (k = 0; copy && k < d->n; k++)  /* (first: a new key may move the others) */
    if (d->f[k].at != VNOTPL) {
      TValue *o = (TValue *)((char *)t->node + d->f[k].at);
      setobj(L, o, s2v(base + d->f[k].slot));
    }
  for (k = 0; k < d->n; k++) {
    TValue *v = s2v(base + d->f[k].slot);
    TString *key = d->f[k].key;
    if (key == NULL && l_castS2U(d->f[k].i) - 1u < t->asize)
      obj2arr(t, (unsigned)d->f[k].i - 1, v);
    else if (key == NULL) luaH_setint(L, t, d->f[k].i, v);
    else if (!copy || d->f[k].at == VNOTPL) {
      TValue ks; setsvalue(L, &ks, key); luaH_set(L, t, &ks, v);
    }
  }
  invalidateTMcache(t);
  if (isblack(t)) luaC_barrierback_(L, obj2gco(t));  /* (after such a one) */
  if (d->mt != 0) {
    t->metatable = hvalue(s2v(base + d->mt));
    luaC_objbarrier(L, t, t->metatable);
  }
  L->top.p = top;
}

/* a collection step before the instruction at 'pc' - 1 of 'ci'.  'top': 0: all of its frame
   counts as alive, 1: up to L->top, 1 + n: its first n registers */
void luaJ_h_gcstep (lua_State *L, CallInfo *ci, const Instruction *pc, int top) {
  ptrdiff_t old = savestack(L, L->top.p);
  ci->u.l.savedpc = pc;
  if (top != 1) L->top.p = top ? ci->func.p + top : ci->top.p;
  luaC_step(L);
  L->top.p = restorestack(L, old);
}

/* and before it, room for what region 'r' needs ('need': NEEDROOM): stack slots
   from the base of 'ci' on (far below LUAI_MAXSTACK; 'room'), and CallInfos.
   'top' + 2: the exit made objects (else no collection: here the whole frame
   counts as alive, and more would survive than in tier 1) */
void luaJ_h_moreroom (lua_State *L, CallInfo *ci, const Instruction *pc,
                      int top, int need, JitT2Ref *r) {
  ptrdiff_t old = savestack(L, L->top.p);
  CallInfo *c;
  int n, made = top & 2;
  top &= 1;
  if (r->nlack < T2_LACKS) {
    need = 0;
    if (++r->nlack == T2_LACKS && r->nentry - r->lackat > T2_LACKS / 4 * 5) {
      r->nlack = 0; r->lackat = r->nentry;
    }
  }
  ci->u.l.savedpc = pc;
  if (!top) L->top.p = ci->top.p;  /* (an emergency collection) */
  for (n = need & 7, c = ci->next; n > 0 && c != NULL; c = c->next) n--;
  while (n-- > 0 && luaE_extendCI(L, 0) != NULL) ;
  if (L->stack_last.p - (ci->func.p + 1) <= need / 8 && stacksize(L) < 30000) {
    n = need / 8 - (int)(L->top.p - (ci->func.p + 1));
    luaD_growstack(L, n > 0 ? n : 1, 0);
  }
  L->top.p = restorestack(L, old);
  if (made && G(L)->GCdebt <= 0) luaJ_h_gcstep(L, ci, pc, top);
}

#endif
