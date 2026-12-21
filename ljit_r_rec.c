/*
** $Id: ljit_r_rec.c $
** Copy-and-patch JIT: native self-recursion (see ljit_rec.h): analysis,
** emitter of the native body, materializer
** See Copyright Notice in lua.h
*/

#define ljit_r_rec_c
#define LUA_CORE

#include "lprefix.h"

#include "lua.h"

#include "ljit.h"

#if defined(LUA_USE_JIT)

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "ldebug.h"
#include "ldo.h"
#include "lfunc.h"
#include "lobject.h"
#include "lopcodes.h"
#include "lstate.h"

#include "ljit_emit.h"
#include "ljit_stencils.h"
#include "ljit_rec.h"


LUAJ_HELPER void luaJ_h_recmat (lua_State *L, RecFrame *f, RecProto *rp)
                                LUAJ_COLD;


static int rec_on = -1;              /* LUA_JIT_REC */
static int rec_depth = REC_MAXDEPTH; /* LUA_JIT_REC_DEPTH */

/* statistics (LUA_JIT_STATS) */
typedef struct RecLive { RecProto *rp; struct RecLive *next; } RecLive;
static struct {
  unsigned long nspec, nentry, nmat[REC_NR];
  RecLive *live;
} recstats;


/*
** {======================================================
** Analysis
** =======================================================
*/

/* integer constant 'idx' of 'p' fitting in 32 bits? */
static int rec_kint32 (const Proto *p, int idx, lua_Integer *v) {
  const TValue *k = &p->k[idx];
  if (!ttisinteger(k)) return 0;
  *v = ivalue(k);
  return (*v >= -0x7fffffffLL - 1 && *v <= 0x7fffffffLL);
}

typedef struct RecAn {
  const Proto *p;
  int n, ns, np, selfup, ncalls;
  unsigned char *ty;    /* [n][ns] in-states */
  unsigned char *vis;   /* [n] */
} RecAn;

#define RTY(A,pc)	((A)->ty + (size_t)(pc) * (size_t)(A)->ns)

/* edge to 'tpc' (always forward) with state 'cur' */
static int rec_succ (RecAn *A, int pc, int tpc, const unsigned char *cur) {
  unsigned char *d;
  int s;
  if (tpc <= pc || tpc >= A->n) return 0;
  d = RTY(A, tpc);
  if (!A->vis[tpc]) {
    memcpy(d, cur, (size_t)A->ns);
    A->vis[tpc] = 1;
    return 1;
  }
  for (s = 0; s < A->ns; s++)
    if (d[s] != cur[s]) d[s] = RT_UNDEF;
  return 1;
}

/* type every slot before every reachable pc; 0 if the body is not pure */
static int rec_analyze (RecAn *A) {
  const Proto *p = A->p;
  unsigned char cur[REC_NS];
  int pc, s;
  A->vis[0] = 1;
  for (s = 0; s < A->np; s++) RTY(A, 0)[s] = RT_INT;
  for (pc = 0; pc < A->n; pc++) {
    Instruction i = p->code[pc];
    int a = GETARG_A(i);  /* (raw fields: valid only for ABC opcodes) */
  int b = getarg(i, POS_B, SIZE_B), c = getarg(i, POS_C, SIZE_C);
    lua_Integer kv;
    if (!A->vis[pc]) continue;
    memcpy(cur, RTY(A, pc), (size_t)A->ns);
    switch (GET_OPCODE(i)) {
      case OP_MOVE:
        if (cur[b] == RT_UNDEF) return 0;
        cur[a] = cur[b];
        if (!rec_succ(A, pc, pc + 1, cur)) return 0;
        break;
      case OP_LOADI:
        cur[a] = RT_INT;
        if (!rec_succ(A, pc, pc + 1, cur)) return 0;
        break;
      case OP_LOADK:
        if (!ttisinteger(&p->k[GETARG_Bx(i)])) return 0;
        cur[a] = RT_INT;
        if (!rec_succ(A, pc, pc + 1, cur)) return 0;
        break;
      case OP_ADDK: case OP_SUBK: case OP_MULK:
        if (!rec_kint32(p, c, &kv)) return 0;
        /* FALLTHROUGH */
      case OP_ADDI:
        if (cur[b] != RT_INT) return 0;
        cur[a] = RT_INT;
        if (!rec_succ(A, pc, pc + 2, cur)) return 0;  /* skips MMBIN* */
        break;
      case OP_ADD: case OP_SUB: case OP_MUL:
        if (cur[b] != RT_INT || cur[c] != RT_INT) return 0;
        cur[a] = RT_INT;
        if (!rec_succ(A, pc, pc + 2, cur)) return 0;
        break;
      case OP_EQK:
        if (!rec_kint32(p, b, &kv)) return 0;
        /* FALLTHROUGH */
      case OP_LTI: case OP_LEI: case OP_GTI: case OP_GEI: case OP_EQI:
        if (cur[a] != RT_INT) return 0;
        goto cmp;
      case OP_LT: case OP_LE: case OP_EQ:
        if (cur[a] != RT_INT || cur[b] != RT_INT) return 0;
       cmp:
        if (pc + 1 >= A->n || GET_OPCODE(p->code[pc + 1]) != OP_JMP)
          return 0;
        if (!rec_succ(A, pc, pc + 2, cur) ||
            !rec_succ(A, pc, pc + 2 + GETARG_sJ(p->code[pc + 1]), cur))
          return 0;
        break;
      case OP_JMP:
        if (!rec_succ(A, pc, pc + 1 + GETARG_sJ(i), cur)) return 0;
        break;
      case OP_GETUPVAL:
        if (A->selfup >= 0 && A->selfup != b) return 0;
        A->selfup = b;
        cur[a] = RT_SELF;
        if (!rec_succ(A, pc, pc + 1, cur)) return 0;
        break;
      case OP_CALL:
        if (b - 1 != A->np || c != 2 || cur[a] != RT_SELF) return 0;
        for (s = 0; s < a; s++)  /* every slot below is observable */
          if (cur[s] == RT_UNDEF) return 0;
        for (s = a + 1; s < b + a; s++)
          if (cur[s] != RT_INT) return 0;
        cur[a] = RT_INT;
        for (s = a + 1; s < A->ns; s++) cur[s] = RT_UNDEF;
        A->ncalls++;
        if (!rec_succ(A, pc, pc + 1, cur)) return 0;
        break;
      case OP_RETURN1:
        if (cur[a] != RT_INT) return 0;
        break;
      case OP_RETURN:
        if (b != 2 || GETARG_k(i) || cur[a] != RT_INT) return 0;
        break;
      default:
        return 0;
    }
  }
  return A->ncalls > 0 && A->selfup >= 0;
}

/* }====================================================== */


/*
** {======================================================
** Emitter
** =======================================================
*/

typedef struct RecItem {
  int st;
  int cont, target;     /* pcs (-1: none) */
  uint32_t ra, rb, rc, bx, k;
  int64_t sb, sc;
  uint64_t k64;
  uint32_t off, size, coff;
} RecItem;

typedef struct RecEm {
  lua_State *L;
  RecItem *it;
  int nit, maxit;
  int *pcitem;
  RecProto *rp;
} RecEm;

#define RSLOT(x)	((uint32_t)(offsetof(RecFrame, s) + \
                                    (size_t)(x) * sizeof(lua_Integer)))

static RecItem *rec_item (RecEm *E, int st, int cont) {
  RecItem *it;
  if (E->nit >= E->maxit) return NULL;
  it = &E->it[E->nit++];
  memset(it, 0, sizeof(*it));
  it->st = st;
  it->cont = cont;
  it->target = -1;
  return it;
}

static int rec_lower (RecEm *E, const Proto *p, int pc, const unsigned char *cur) {
  Instruction i = p->code[pc];
  int a = GETARG_A(i);  /* (raw fields: valid only for ABC opcodes) */
  int b = getarg(i, POS_B, SIZE_B), c = getarg(i, POS_C, SIZE_C);
  RecItem *it = NULL;
  lua_Integer kv = 0;
  int st, jt, kf;
  switch (GET_OPCODE(i)) {
    case OP_MOVE:
      if (cur[b] != RT_INT) return 1;  /* the closure: a type only */
      it = rec_item(E, JIT_ST_rec_move, pc + 1);
      if (it) { it->ra = RSLOT(a); it->rb = RSLOT(b); }
      break;
    case OP_LOADI: case OP_LOADK:
      it = rec_item(E, JIT_ST_rec_loadk, pc + 1);
      if (it) {
        it->ra = RSLOT(a);
        it->k64 = (GET_OPCODE(i) == OP_LOADI)
                ? (uint64_t)(lua_Integer)GETARG_sBx(i)
                : (uint64_t)ivalue(&p->k[GETARG_Bx(i)]);
      }
      break;
    case OP_ADDI: case OP_ADDK: case OP_SUBK: case OP_MULK:
      if (GET_OPCODE(i) == OP_ADDI) kv = GETARG_sC(i);
      else rec_kint32(p, c, &kv);
      st = (GET_OPCODE(i) == OP_SUBK) ? JIT_ST_rec_sub_k :
           (GET_OPCODE(i) == OP_MULK) ? JIT_ST_rec_mul_k : JIT_ST_rec_add_k;
      it = rec_item(E, st, pc + 2);
      if (it) { it->ra = RSLOT(a); it->rb = RSLOT(b); it->sc = kv; }
      break;
    case OP_ADD: case OP_SUB: case OP_MUL:
      st = (GET_OPCODE(i) == OP_SUB) ? JIT_ST_rec_sub_r :
           (GET_OPCODE(i) == OP_MUL) ? JIT_ST_rec_mul_r : JIT_ST_rec_add_r;
      it = rec_item(E, st, pc + 2);
      if (it) { it->ra = RSLOT(a); it->rb = RSLOT(b); it->rc = RSLOT(c); }
      break;
    case OP_LTI: case OP_LEI: case OP_GTI: case OP_GEI: case OP_EQI:
    case OP_EQK: case OP_LT: case OP_LE: case OP_EQ:
      switch (GET_OPCODE(i)) {
        case OP_LTI: st = JIT_ST_rec_lt_k; kv = GETARG_sB(i); break;
        case OP_LEI: st = JIT_ST_rec_le_k; kv = GETARG_sB(i); break;
        case OP_GTI: st = JIT_ST_rec_gt_k; kv = GETARG_sB(i); break;
        case OP_GEI: st = JIT_ST_rec_ge_k; kv = GETARG_sB(i); break;
        case OP_EQI: st = JIT_ST_rec_eq_k; kv = GETARG_sB(i); break;
        case OP_EQK: st = JIT_ST_rec_eq_k; rec_kint32(p, b, &kv); break;
        case OP_LT: st = JIT_ST_rec_lt_r; break;
        case OP_LE: st = JIT_ST_rec_le_r; break;
        default: st = JIT_ST_rec_eq_r; break;
      }
      /* lvm.c: if (cond != k) pc++ (skip the JMP); else take the JMP */
      jt = pc + 2 + GETARG_sJ(p->code[pc + 1]);
      kf = GETARG_k(i);
      it = rec_item(E, st, kf ? pc + 2 : jt);
      if (it) {
        it->target = kf ? jt : pc + 2;
        it->ra = RSLOT(a); it->rb = RSLOT(b); it->sb = kv;
      }
      break;
    case OP_JMP:
      it = rec_item(E, JIT_ST_rec_jmp, -1);
      if (it) it->target = pc + 1 + GETARG_sJ(i);
      break;
    case OP_GETUPVAL:
      return 1;  /* checked at entry; a type only */
    case OP_CALL:
      st = (b == 2) ? JIT_ST_rec_call_1 : (b == 3) ? JIT_ST_rec_call_2 :
           (b == 4) ? JIT_ST_rec_call_3 : JIT_ST_rec_call_4;
      it = rec_item(E, st, pc + 1);
      if (it) { it->ra = RSLOT(a); it->bx = (uint32_t)pc; it->k = (uint32_t)rec_depth; }
      break;
    default:  /* RETURN1, RETURN */
      it = rec_item(E, JIT_ST_rec_ret, -1);
      if (it) it->ra = RSLOT(a);
      break;
  }
  return it != NULL;
}

static int rec_hole (RecEm *E, unsigned char *code, RecItem *it, int h,
                     uint64_t *v) {
  int tpc;
  switch (h) {
    case JIT_HOLE_CONT: tpc = it->cont; goto code;
    case JIT_HOLE_TARGET: tpc = it->target; goto code;
    case JIT_HOLE_ENTRY0: tpc = 0; goto code;
    case JIT_HOLE_RA: *v = it->ra; return 1;
    case JIT_HOLE_RB: *v = it->rb; return 1;
    case JIT_HOLE_RC: *v = it->rc; return 1;
    case JIT_HOLE_SB: *v = (uint64_t)it->sb; return 1;
    case JIT_HOLE_SC: *v = (uint64_t)it->sc; return 1;
    case JIT_HOLE_PC0: *v = it->k64; return 1;
    case JIT_HOLE_BX: *v = it->bx; return 1;
    case JIT_HOLE_K: *v = it->k; return 1;
    case JIT_HOLE_REC: *v = (uint64_t)(uintptr_t)E->rp; return 1;
    default: return 0;
  }
 code:
  if (tpc < 0 || E->pcitem[tpc] < 0) return 0;
  *v = (uint64_t)(uintptr_t)(code + E->it[E->pcitem[tpc]].off);
  return 1;
}

static int rec_emit (RecEm *E, RecAn *A) {
  const Proto *p = A->p;
  size_t codesize = 0, total;
  unsigned char *code;
  int pc, k;
  for (pc = 0; pc < A->n; pc++) {
    E->pcitem[pc] = -1;
    if (!A->vis[pc]) continue;
    E->pcitem[pc] = E->nit;
    if (!rec_lower(E, p, pc, RTY(A, pc))) return 0;
  }
  for (pc = 0; pc < A->n; pc++)  /* a pc with no code: its successor's */
    if (E->pcitem[pc] >= E->nit) return 0;
  for (k = 0; k < E->nit; k++) {
    RecItem *it = &E->it[k];
    const JitStencil *st = luaJ_stencil(E->L, it->st);
    it->off = (uint32_t)codesize;
    it->size = st->size;
    if (st->tail_hole >= 0) {
      int tpc = (st->tail_hole == JIT_HOLE_CONT) ? it->cont :
                (st->tail_hole == JIT_HOLE_TARGET) ? it->target : -1;
      if (tpc >= 0 && E->pcitem[tpc] == k + 1)
        it->size -= 5;  /* jump to the next item */
    }
    codesize += it->size;
  }
  for (k = 0; k < E->nit; k++) {
    const JitStencil *st = luaJ_stencil(E->L, E->it[k].st);
    E->it[k].coff = (uint32_t)codesize;
    codesize += st->csize;
  }
  total = (codesize + 15) & ~(size_t)15;
  code = luaJ_codealloc(E->L, total);
  if (code == NULL) return 0;
  for (k = 0; k < E->nit; k++) {
    RecItem *it = &E->it[k];
    const JitStencil *st = luaJ_stencil(E->L, it->st);
    unsigned char *P = code + it->off;
    unsigned char *cold = code + it->coff - st->size;  /* image-based */
    int r;
    memcpy(P, st->code, it->size);
    if (st->csize) memcpy(cold + st->size, st->code + st->size, st->csize);
    for (r = 0; r < st->nrel; r++) {
      const JitReloc *rel = &st->rel[r];
      uint64_t hv = 0;
      if (rel->offset >= it->size && rel->offset < st->size)
        continue;  /* in the stripped tail jump */
      if (rel->target == JIT_T_HOLE && !rec_hole(E, code, it, rel->id, &hv))
        goto bad;
      if (!luaJ_patchreloc(E->L, st, P, cold, rel, hv)) goto bad;
    }
  }
  if (total > codesize) memset(code + codesize, 0xcc, total - codesize);
  if (!luaJ_codeseal(E->L, code, total)) return 0;  /* (JIT off now) */
  E->rp->code = code;
  E->rp->codesize = total;
  E->rp->entry = code + E->it[E->pcitem[0]].off;
  luaJ_dumpregion(E->L, "rec", code, total, p, 0);
  return 1;
 bad:
  luaJ_codeseal(E->L, code, total);
  luaJ_codefree(G(E->L)->jit, code, total);
  return 0;
}

/* }====================================================== */


/*
** {======================================================
** Interface
** =======================================================
*/

static int rec_envint (const char *name, int def) {
  const char *s = getenv(name);
  return (s != NULL && *s != '\0') ? atoi(s) : def;
}


/* called by 'compile' (ljit.c) before stencil selection */
void *luaJ_rec_select (JitCtx *J) {
  const Proto *p = J->p;
  RecAn A;
  RecEm E;
  RecProto *rp = NULL;
  RecLive *lv = NULL;
  int ok = 0;
  if (rec_on < 0) {
    rec_on = rec_envint("LUA_JIT_REC", 1) != 0;
    rec_depth = rec_envint("LUA_JIT_REC_DEPTH", REC_MAXDEPTH);
    if (rec_depth < 1 || rec_depth > REC_MAXDEPTH) rec_depth = REC_MAXDEPTH;
  }
  if (!rec_on || luaJ_isoff(J->L, JIT_OFF(REC)) || isvararg(p) || p->numparams < 1 ||
      p->numparams > REC_MAXP || p->maxstacksize > REC_NS ||
      p->sizecode > REC_MAXCODE || p->sizeupvalues < 1)
    return NULL;
  memset(&A, 0, sizeof(A));
  memset(&E, 0, sizeof(E));
  A.p = p; A.n = p->sizecode; A.ns = p->maxstacksize; A.np = p->numparams;
  A.selfup = -1;
  rp = (RecProto *)calloc(1, sizeof(RecProto) + (size_t)A.n * (size_t)A.ns);
  A.vis = (unsigned char *)calloc((size_t)A.n, 1);
  E.maxit = A.n;
  E.it = (RecItem *)calloc((size_t)E.maxit, sizeof(RecItem));
  E.pcitem = (int *)malloc(sizeof(int) * (size_t)A.n);
  lv = (RecLive *)malloc(sizeof(RecLive));
  if (rp == NULL || A.vis == NULL || E.it == NULL || E.pcitem == NULL ||
      lv == NULL)
    goto done;
  A.ty = rp->ty;
  if (!rec_analyze(&A)) goto done;
  rp->selfup = A.selfup;
  rp->np = A.np;
  rp->ns = A.ns;
  E.L = J->L;
  E.rp = rp;
  if (!rec_emit(&E, &A)) goto done;
  ok = 1;
  recstats.nspec++;
  lv->rp = rp;
  lv->next = recstats.live;
  recstats.live = lv;
  if (luaJ_statson(J->L))
    fprintf(stderr, "[jit] rec: native body for function at line %d\n",
            p->linedefined);
 done:
  free(A.vis); free(E.it); free(E.pcitem);
  if (!ok) { free(rp); free(lv); rp = NULL; }
  return rp;
}


void luaJ_rec_free (struct JitState *js, void *rec) {
  RecProto *rp = (RecProto *)rec;
  RecLive **pl;
  if (rp == NULL) return;
  for (pl = &recstats.live; *pl != NULL; pl = &(*pl)->next) {
    if ((*pl)->rp == rp) {
      RecLive *d = *pl;
      *pl = d->next;
      free(d);
      break;
    }
  }
  recstats.nentry += rp->nentry;
  if (rp->code != NULL) luaJ_codefree(js, rp->code, rp->codesize);
  free(rp);
}


void luaJ_rec_printstats (void) {
  unsigned long ne = recstats.nentry;
  RecLive *lv;
  if (rec_on <= 0) return;
  for (lv = recstats.live; lv != NULL; lv = lv->next) ne += lv->rp->nentry;
  fprintf(stderr, "[jit] rec: specialized %lu, entries %lu, "
          "materializations: hook %lu, depth %lu\n", recstats.nspec, ne,
          recstats.nmat[REC_RHOOK], recstats.nmat[REC_RDEPTH]);
}

/* }====================================================== */


/*
** {======================================================
** Materializer
** =======================================================
*/

/*
** Build the Lua frames of the native activations ending at 'f' (the
** newest, about to execute its CALL at f->pc), oldest first, exactly as
** tier-1 code would have them; see ljit_rec.h.  L->ci is the tier-1
** frame whose CALL__rec started the first activation.  Each step does
** what luaD_precall does, in the same state (L->ci the caller, savedpc
** after its CALL, L->top at the end of the arguments), so that stack
** growth raises 'stack overflow' (or a memory error) exactly as there.
*/
void luaJ_h_recmat (lua_State *L, RecFrame *f, RecProto *rp) {
  RecFrame *chain[REC_MAXDEPTH + 2];
  CallInfo *ci = L->ci;
  LClosure *cl = ci_func(ci);
  Proto *p = cl->p;
  int n = 0, k, ns = rp->ns, np = rp->np;
  int fsize = p->maxstacksize;
  ptrdiff_t funco;
  rp->nmat[L->hookmask ? REC_RHOOK : REC_RDEPTH]++;
  recstats.nmat[L->hookmask ? REC_RHOOK : REC_RDEPTH]++;
  for (; f != NULL; f = f->prev) {
    lua_assert(n < REC_MAXDEPTH + 2);
    chain[n++] = f;  /* newest first */
  }
  /* the first activation's function: R[A] of the caller's CALL */
  funco = savestack(L, ci->func.p + 1 + GETARG_A(*(ci->u.l.savedpc - 1)));
  for (k = n - 1; k >= 0; k--) {  /* oldest first */
    RecFrame *fr = chain[k];
    const unsigned char *ty = rp->ty + (size_t)fr->pc * (size_t)ns;
    StkId func, base;
    CallInfo *nci;
    int s;
    /* luaD_precall: arguments are in place up to L->top */
    L->top.p = restorestack(L, funco) + 1 + np;
    luaD_checkstack(L, fsize);  /* may raise 'stack overflow' */
    func = restorestack(L, funco);
    nci = (ci->next != NULL) ? ci->next : luaE_extendCI(L, 1);
    nci->func.p = func;
    nci->callstatus = 1 + 1;  /* one result */
    nci->top.p = func + 1 + fsize;
    if (L->hookmask) nci->u.l.trap = 1;  /* as 'settraps' would */
    base = func + 1;
    for (s = 0; s < ns; s++) {
      if (ty[s] == RT_INT) { setivalue(s2v(base + s), fr->s[s]); }
      else if (ty[s] == RT_SELF) { setclLvalue2s(L, base + s, cl); }
    }
    if (k > 0) {  /* suspended in its CALL, as the tier-1 stencil left it */
      nci->u.l.savedpc = p->code + fr->pc + 1;
      nci->u.l.jitret = (void *)luaJ_pcaddr(p, fr->pc + 1);
    }
    else  /* the newest: before its CALL */
      nci->u.l.savedpc = p->code + fr->pc;
    L->ci = ci = nci;
    funco = savestack(L, base + GETARG_A(p->code[fr->pc]));
  }
  L->top.p = ci->top.p;
}

/* }====================================================== */

#endif
