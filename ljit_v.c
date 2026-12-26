/*
** $Id: ljit_v.c $
** The region compiler (ljit_v.h): a region from its bytecode to its code
** See Copyright Notice in lua.h
*/

#define ljit_v_c

#include "lprefix.h"

#include "lua.h"

#include "ljit.h"

#if defined(LUA_USE_JIT)

#include "ljit_v.h"


#define TR_MAXPC	1200	/* longest region (instructions) */
#define TR_CHUNK	((size_t)64 << 10)
#define TR_KEEP		((size_t)1 << 20)

/* memory that lives as long as the compilation; 'tmem': zeroed.  In chunks,
   each larger than those before; one of up to TR_KEEP bytes stays for the next
   compilation (new pages from the system cost more than what is done there) */
void *tmemraw (TR *R, size_t n) {
  char *m;
  n = (n + 16) & ~(size_t)15;  /* (never 0) */
  if (n > R->left) {
    TRChunk *c;
    size_t k = R->mem ? 2 * R->mem->size : TR_CHUNK;
    if (k < n) k = n;
    if ((c = (TRChunk *)malloc(sizeof(TRChunk) + k)) == NULL) {
      R->why = "out of memory"; return NULL;
    }
    c->next = R->mem; c->size = k; R->mem = c;
    R->top = (char *)(c + 1); R->left = k;
  }
  m = R->top;
  R->top += n; R->left -= n;
  return m;
}

void *tmem (TR *R, size_t n) {
  void *m = tmemraw(R, n);
  return m ? memset(m, 0, n) : NULL;
}

/* a function whose code is in the region: it lives as long as that */
int usesfn (TR *R, const Proto *p) {
  int k;
  for (k = 0; k < R->nfn; k++) if (R->fn[k] == p) return 1;
  if (R->nfn == TR_MAXFN) return fail(R, "too many functions");
  R->fn[R->nfn++] = p;
  return 1;
}

#define VMAXFACTS	200	/* what failed checks taught */

/* may an upvalue of the function be a slot of the region's frame?  Only if it makes
   closures over its variables: 'lua_upvaluejoin' gives a closure no variable that no
   closure has */
static int valiases (const Proto *p) {
  int k, j;
  for (k = 0; k < p->sizep; k++)
    for (j = 0; j < p->p[k]->sizeupvalues; j++)
      if (p->p[k]->upvalues[j].instack) return !luaJ_mutated("t2.upv.alias");
  return 0;
}

/* has it no other form here? */
#define VNEEDST1(op)  \
	((op) == OP_LOADKX || (op) == OP_TBC || (op) == OP_CLOSURE)

/* the whole region: its code, or NULL */
static unsigned char *vregion (TR *R) {
  VC *V;
  VFrame *F;
  int s;
#if defined(VDUMP)
  for (s = 0; getenv("VDUMP") && s < R->v->nfact; s++) {
    const TRFact *f = &R->v->fact[s];
    if (!f->callee && !((uintptr_t)f->key & (OWN_SLOT | OWN_WAY | OWN_ANY)))
      fprintf(stderr, "fact: op %d tag %d here %x\n",
              GET_OPCODE(*(const Instruction *)f->key), f->tag, f->here);
    else fprintf(stderr, "fact: key %llx tag %d here %x\n",
                 (unsigned long long)(uintptr_t)f->key, f->tag, f->here);
  }
#endif
  if (R->v->nfact > VMAXFACTS) { R->why = "v:facts"; return NULL; }
  if ((V = (VC *)tmem(R, sizeof(VC))) == NULL) return NULL;
  V->R = R; F = &V->fr[0];
  V->top = R->p->maxstacksize; V->nfr = 1; V->alias = valiases(R->p);
  F->parent = F->back = -1; F->code = R->p->code; F->cl = R->cl;
  s = R->e + (VISCMP(GET_OPCODE(R->p->code[R->e])));  /* (with its jump) */
  if (!(F->sc = vscan(V, R->p, R->h, s)) ||
      !(F->seen = (VSeen *)tmem(R, (size_t)(s - R->h + 1) * sizeof(VSeen))) ||
      !(V->t1 = (unsigned char *)tmem(R, (size_t)(s - R->h + 1)))) return NULL;
  for (s = R->h; s <= F->sc->e; s++) {
    uint64_t d = vsets(F->code[s]);
    OpCode op = GET_OPCODE(F->code[s]);
    if (op == OP_CLOSURE) V->alias = 2;
    if (VNEEDST1(op)) vsett1(V, s, 1);
    V->written |= GET_OPCODE(F->code[s]) == OP_CALL ? VFROM(GETARG_A(F->code[s])) : d;
  }
  V->ity = (unsigned char *)tmemraw(R, VMAXIR);
  V->ob = (VOb *)tmemraw(R, VMAXOB * sizeof(VOb));
  V->ir = (VIns *)tmemraw(R, VMAXIR * sizeof(VIns));
  V->ex = (void **)tmemraw(R, VMAXIR * sizeof(void *));
  V->kv = (uint64_t *)tmemraw(R, VMAXIR * sizeof(uint64_t));
  V->bl = (VBlock *)tmemraw(R, VMAXBL * sizeof(VBlock));
  V->lp = (VLoop *)tmemraw(R, (VMAXLOOP + VMAXDEPTH + 1) * sizeof(VLoop));
  V->sn = (VSnap *)tmemraw(R, VMAXSN * sizeof(VSnap));
  V->se = (VSlot *)tmemraw(R, VMAXSE * sizeof(VSlot));
  V->er = (VEra *)tmemraw(R, VMAXER * sizeof(VEra));
  V->pend = (VPend *)tmemraw(R, VMAXPEND * sizeof(VPend));
  if (R->why) return NULL;
  if (vbuild(V) && vneeds(V) &&
      vlint(V) &&
      vregs(V) &&
#if defined(VDUMP)
      (getenv("VDUMP") ? vdump(V) : (void)0, 1) &&
#endif
      vcode(V) && force(R)) {
    R->pc = R->h;
    for (s = 0; s < V->nsc; s++)  /* (the region lives as long as they do) */
      if (V->sc[s].p != R->p && !usesfn(R, V->sc[s].p)) return NULL;
#if defined(VDUMP)
    for (s = 0; getenv("VDUMP") && s < R->nitems && R->items[s].role < 2; s++) {
      Item *t = &R->items[s]; int q;
      for (q = 0; q < V->nb + V->nl; q++) if (R->stubs[q] == s) fprintf(stderr, " B%d:", q);
      fprintf(stderr, " %d %s a=%d", s, luaJ_stencilname(t->st), (int)t->a);
      if (t->target.kind) fprintf(stderr, " -> %c%d", "NBXIA"[t->target.kind], t->target.v);
      if (t->x0.kind) fprintf(stderr, " x%d", t->x0.v);
      fprintf(stderr, "\n");
    }
#endif
    return finish(R);
  }
  return NULL;
}

/* compile region 'r' for the live frame 'ci', whose registers are in their slots: the
   first version, or one for the guard 'g'.  0: there is none */
int luaJ_tr_compile (lua_State *L, CallInfo *ci, JitT2Ref *r, const TRGuard *g) {
  Proto *p = r->owner->p;
  TR R_, *R = &R_;
  int k;
  unsigned char *code = NULL;
  void **kept = &luaJ_t2_stats(G(L)->jit)->mem;
  memset(R, 0, sizeof(*R));
  if (g == NULL) luaJ_keepfn(L, NULL);
  if ((R->v = newver(L, r, g)) == NULL) return 0;
  R->L = L; R->p = p; R->r = r; R->h = r->head; R->e = r->end;
  R->base = ci->func.p + 1; R->cl = clLvalue(s2v(ci->func.p));
  if ((R->mem = (TRChunk *)*kept) != NULL) {
    R->mem->next = NULL; *kept = NULL;
    R->top = (char *)(R->mem + 1); R->left = R->mem->size;
  }
  if (R->e - R->h + 1 > TR_MAXPC || p->maxstacksize > 250) R->why = "too large";
  else if (r->owner->work >= T2_MAXWORK && !luaJ_mutated("t2.work"))
    R->why = "too many regions";
  else {
    r->owner->work += (uint32_t)p->sizecode;
    code = vregion(R);
    for (k = 0; code != NULL && k < R->nfn; k++)
      if (!luaJ_t2_adddep(L, r, (Proto *)(uintptr_t)R->fn[k])) code = NULL;
  }
  if (luaJ_statson(L)) {
    const char *what = r->fun ? "function" : "loop";
    int line = luaG_getfuncline(p, r->head);
    if (code == NULL)
      fprintf(stderr, "[jit] tier2: reject %s at pc %d (line %d): %s\n",
              what, r->head + 1, line, R->why ? R->why : "?");
    else
      fprintf(stderr, "[jit] tier2: compiled %s at pc %d-%d (line %d): "
              "%d bytes, %d inlined, version %d\n", what, r->head + 1,
              r->end + 1, line, (int)R->v->size, R->nfn, r->nver + 1);
  }
  if (code == NULL) freever(G(L)->jit, R->v);
  else {
    JitT2Stats *t = luaJ_t2_stats(G(L)->jit);
    R->v->next = r->ver; r->ver = R->v; r->nver++; r->size += R->v->size;
    costadd(2, R->v->size);
    t->ncompiled++; t->ninlcomp += (R->nfn > 0);
    r->entry = code; luaJ_t2_relink(r, code);
  }
  while (R->mem != NULL) {
    TRChunk *c = R->mem;
    R->mem = c->next;
    if (*kept == NULL && c->size <= TR_KEEP) *kept = c;
    else free(c);
  }
  free(R->items); free(R->exits); free(R->pool);
  return code != NULL;
}


#include "ljit_v_learn.c"
#include "ljit_v_scan.c"
#include "ljit_v_ir.c"
#include "ljit_v_table.c"
#include "ljit_v_obj.c"
#include "ljit_v_lib.c"
#include "ljit_v_call.c"
#include "ljit_v_loop.c"
#include "ljit_v_lower.c"
#include "ljit_v_regs.c"
#include "ljit_v_code.c"
#include "ljit_v_link.c"
#include "ljit_v_test.c"

#endif
