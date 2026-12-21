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

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "lobject.h"
#include "lopcodes.h"
#include "lstate.h"

#include "ljit_emit.h"
#include "ljit_stencils.h"
#include "ljit_t2.h"


LUAJ_HELPER void *luaJ_h_t2enter (lua_State *L, CallInfo *ci, JitT2Ref *r)
                                  LUAJ_COLD;

/* process-wide statistics */
static struct {
  unsigned long ncand, ncompiled, nrejected, nentry, ndeopt;
  unsigned long ninlcomp, ninlent;  /* regions with an inlined body: compiled,
                                       entries */
  char lastreject[64];
} t2stats;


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
  t2stats.ncand++;
  return r;
}


void *luaJ_t2_select (JitCtx *J) {
  int pc, h, n = 0, fun = funcand(J);
  JitT2Proto *tp;
  if (luaJ_isoff(J->L, JIT_OFF(T2))) return NULL;
  for (pc = 0; pc < J->sizecode; pc++) n += (loopat(J, pc) >= 0);
  if (n + fun == 0) return NULL;
  tp = (JitT2Proto *)calloc(1, sizeof(JitT2Proto) +
                               (size_t)(n + fun - 1) * sizeof(JitT2Ref));
  if (tp == NULL) return NULL;
  tp->p = J->p;
  tp->js = J->js;
  if (luaJ_statson(J->L))
    tp->rexec = (uint32_t *)calloc((size_t)J->sizecode, sizeof(uint32_t));
  if (fun) addcand(tp, 0, J->sizecode - 1)->fun = 1;
  for (pc = 0; pc < J->sizecode; pc++)
    if ((h = loopat(J, pc)) >= 0) addcand(tp, h, pc);
  return tp;
}


/* the candidate that ends at 'pc' */
uint64_t luaJ_t2_ref (void *t2, int pc) {
  JitT2Proto *tp = (JitT2Proto *)t2;
  int i;
  if (tp != NULL)
    for (i = 0; i < tp->n; i++)
      if (tp->r[i].end == pc)
        return (uint64_t)(uintptr_t)&tp->r[i];
  lua_assert(0);
  return 0;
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
    if (!luaJ_mutated("t2.inl.inval")) {
      d->r->entry = NULL;
      d->r->state = T2S_OFF;
      luaJ_t2_unprobe(d->r);
    }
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
  if (r->fun && ++r->ncall < T2_FUNCALLS) return NULL;
  r->state = T2S_OFF;
  if (G(L)->jit == NULL) return NULL;
  if (!luaJ_tr_compile(L, ci, r)) {
    t2stats.nrejected++;
    snprintf(t2stats.lastreject, sizeof(t2stats.lastreject), "%s", r->why);
    luaJ_t2_unprobe(r);
    return NULL;
  }
  t2stats.ncompiled++;
  t2stats.ninlcomp += (r->deps != NULL);
  r->state = T2S_ON;
  return r->entry;
}


void luaJ_t2_free (struct JitState *js, void *t2) {
  JitT2Proto *tp = (JitT2Proto *)t2;
  int i;
  if (tp == NULL) return;
  for (i = 0; i < tp->n; i++) {
    JitT2Ref *r = &tp->r[i];
    t2stats.nentry += r->nentry;
    t2stats.ndeopt += r->ndeopt;
    if (r->deps != NULL) t2stats.ninlent += r->nentry;
    if (luaJ_loopsf != NULL && tp->loopid > 0)  /* (bench/census.sh) */
      fprintf(luaJ_loopsf, "T %d %d %d %d %u 0 0 0 %u %s %d R:0:0\n",
              tp->loopid, r->head, r->end, r->state, r->nentry, r->ndeopt,
              r->why ? r->why : "-", r->why ? r->whypc : -1);
    freedeps(r);
    if (r->code) luaJ_codefree(js, r->code, r->codesize);
    luaJ_tr_free(js, r);
  }
  luaJ_tr_freeproto(tp);
  free(tp);
}


void luaJ_t2_printstats (void) {
  fprintf(stderr, "[jit] tier2: candidates %lu, compiled %lu, rejected %lu"
          " (last: %s); entries %lu; deopts %lu; "
          "inlined: compiled %lu, entries %lu\n",
          t2stats.ncand, t2stats.ncompiled, t2stats.nrejected,
          t2stats.lastreject[0] ? t2stats.lastreject : "-",
          t2stats.nentry, t2stats.ndeopt, t2stats.ninlcomp, t2stats.ninlent);
}

#endif
