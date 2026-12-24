/*
** $Id: ljit_r_t2.c $
** Copy-and-patch JIT, tier 2: candidates, their states, statistics
** (overview: ljit_t2.h; the region compiler: ljit_r_tr.c)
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


LUAJ_HELPER void *luaJ_h_t2enter (lua_State *L, CallInfo *ci, JitT2Ref *r)
                                  LUAJ_COLD;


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


/* is the whole function a candidate? */
static int funcand (const JitCtx *J) {
  OpCode last = GET_OPCODE(J->code[J->sizecode - 1]);
  return !isvararg(J->p) && J->sizecode >= 4 && J->sizecode <= 600 &&
         (last == OP_RETURN || last == OP_RETURN0 || last == OP_RETURN1);
}


static JitT2Ref *addcand (JitT2Proto *tp, int head, int end) {
  JitT2Ref *r = &tp->r[tp->n++];
  r->head = head; r->end = end;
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
  if (fun) addcand(tp, 0, J->sizecode - 1)->fun = 1;
  for (pc = 0; pc < J->sizecode; pc++)
    if ((h = loopat(J, pc)) >= 0) addcand(tp, h, pc);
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
  if (++r->nhot < luaJ_threshold(L, 0)) return NULL;
  r->state = T2S_OFF;
  if (luaJ_t2_stats(G(L)->jit)->off ||
      costof(2, luaJ_tr_compile(L, ci, r, NULL, 0)) == NULL) {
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
          t->ncand, t->ncompiled, t->nrejected, t->nentry, t->ndeopt, t->ninlcomp, t->ninlent);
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

/* The block of a hash part: ltable.c has it so, with 'lastfree' for sizes from
   2^3 on only. */
typedef struct { Node *lastfree; Node n; } NodeBlock;
#define NODESAT(l)	((l) < 3 ? 0 : offsetof(NodeBlock, n))

/* keep the hash part of 't', just made as 'd' says */
static void savenodes (Table *t, VTpl *d) {
  size_t n = sizenode(t), k;
  if (isdummy(t) || t->asize != d->na) return;
  for (k = 0; k < (size_t)d->n; k++) {
    const TValue *v;
    if (d->f[k].key == NULL) continue;
    v = luaH_Hgetshortstr(t, d->f[k].key);
    d->f[k].at = (unsigned)((const char *)v - (const char *)t->node);
  }
  if ((d->nodes = (Node *)malloc(n * sizeof(Node))) == NULL) return;
  memcpy(d->nodes, t->node, n * sizeof(Node));
  d->lsize = t->lsizenode;
  d->bytes = n * sizeof(Node) + NODESAT(t->lsizenode);
  if (NODESAT(t->lsizenode) != 0)
    d->lastfree = *(Node **)((char *)t->node - offsetof(NodeBlock, n)) - t->node;
}

/* the virtual table 'd' gets real, in slot 'ra'; the first time as the
   constructor does it, for the order of the nodes, then with a copy of them */
LUAJ_HELPER void luaJ_h_newtable (lua_State *L, StkId ra, unsigned nh,
                                  unsigned na);
LUAJ_HELPER void luaJ_h_real (lua_State *L, StkId base, StkId ra, void *tpl);
void luaJ_h_real (lua_State *L, StkId base, StkId ra, void *tpl) {
  VTpl *d = (VTpl *)tpl;
  StkId top = L->top.p;
  Table *t;
  int k;
  L->top.p = base + d->top;  /* (an emergency collection) */
  luaJ_h_newtable(L, ra, d->nodes ? 0 : d->nh, d->na);
  t = hvalue(s2v(ra));
  if (d->nodes != NULL) {
    char *b = (char *)luaM_malloc_(L, d->bytes, 0) + NODESAT(d->lsize);
    memcpy(b, d->nodes, d->bytes - NODESAT(d->lsize));
    t->node = (Node *)b;
    if (NODESAT(d->lsize) != 0)
      *(Node **)(b - offsetof(NodeBlock, n)) = t->node + d->lastfree;
    t->lsizenode = d->lsize;
    setnodummy(t);
  }
  for (k = 0; k < d->nseq; k++) {
    const TValue *v = s2v(base + d->f[0].slot + k);
    obj2arr(t, (unsigned)k, v);
  }
  for (; k < d->n; k++) {
    TValue *v = s2v(base + d->f[k].slot);
    TString *key = d->f[k].key;
    if (key == NULL) {
      if (d->f[k].i <= (lua_Integer)t->asize)
        obj2arr(t, (unsigned)d->f[k].i - 1, v);
      else luaH_setint(L, t, d->f[k].i, v);
    }
    else if (d->nodes != NULL) {
      TValue *o = (TValue *)((char *)t->node + d->f[k].at);
      setobj(L, o, v);
    }
    else { TValue ks; setsvalue(L, &ks, key); luaH_set(L, t, &ks, v); }
  }
  if (d->nodes == NULL && d->nh != 0) savenodes(t, d);
  invalidateTMcache(t);
  if (isblack(t)) luaC_barrierback_(L, obj2gco(t));  /* (after such a one) */
  if (d->mt != 0) {
    t->metatable = hvalue(s2v(base + d->mt));
    luaC_objbarrier(L, t, t->metatable);
  }
  L->top.p = top;
}

/* a collection step before the instruction at 'pc' - 1 of 'ci' */
LUAJ_HELPER void luaJ_h_gcstep (lua_State *L, CallInfo *ci,
                                const Instruction *pc, int top);
void luaJ_h_gcstep (lua_State *L, CallInfo *ci, const Instruction *pc, int top) {
  ptrdiff_t old = savestack(L, L->top.p);
  ci->u.l.savedpc = pc;
  if (!top) L->top.p = ci->top.p;
  luaC_step(L);
  L->top.p = restorestack(L, old);
}

/* and before it, room for what a region needs: need / 2 stack slots from the
   base of 'ci' on (far below LUAI_MAXSTACK; 'room'), and with bit 0 the CallInfo of a builtin, which stock
   Lua would make now, and tier 1 may not ('builtinroom') */
LUAJ_HELPER void luaJ_h_moreroom (lua_State *L, CallInfo *ci,
                                  const Instruction *pc, int top, int need);
void luaJ_h_moreroom (lua_State *L, CallInfo *ci, const Instruction *pc,
                      int top, int need) {
  ptrdiff_t old = savestack(L, L->top.p);
  ci->u.l.savedpc = pc;
  if (!top) L->top.p = ci->top.p;  /* (an emergency collection) */
  if ((need & 1) && ci->next == NULL) luaE_extendCI(L, 0);
  if (L->stack_last.p - (ci->func.p + 1) <= need / 2 && stacksize(L) < 30000) {
    int n = need / 2 - (int)(L->top.p - (ci->func.p + 1));
    luaD_growstack(L, n > 0 ? n : 1, 0);
  }
  L->top.p = restorestack(L, old);
  if (G(L)->GCdebt <= 0) luaJ_h_gcstep(L, ci, pc, top);
}

#endif
