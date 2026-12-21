/* per-pc execution census for the plain interpreter (scratch tool; included
   at the top of lvm.c in a JIT=0 build).  Output: file $PCC_OUT. */
#ifndef PCC_H_GUARD
#define PCC_H_GUARD
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include "lua.h"
#include "lauxlib.h"
#include "lobject.h"
#include "lstate.h"
#include "ltable.h"
#include "ldebug.h"
#include "lopcodes.h"
#include "lopnames.h"

#define PM_INT 1
#define PM_FLT 2
#define PM_TAB 4
#define PM_STR 8
#define PM_NIL 16
#define PM_BOOL 32
#define PM_FUN 64
#define PM_OTH 128

/* flags */
#define PF_RECVDIFF 1
#define PF_NODEDIFF 2
#define PF_PAST     4   /* integer-key store/load outside the array part */
#define PF_INARR    8   /* integer-key access inside the array part */
#define PF_CLODIFF  16
#define PF_PRODIFF  32
#define PF_CFUNC    64
#define PF_LFUNC    128
#define PF_MT       256  /* receiver had a metatable */

typedef struct PRec {
  const Proto *p;
  int id, sizecode, dumped;
  char *src;
  int linedefined, lastline, numparams, isvararg, maxstack;
  uint64_t *cnt;
  uint8_t *tmask;
  uint16_t *flags;
  const void **recv;
  int *node;
  const void **sitec;
  int *siteid;
  uint64_t *nsite, *npast;
  int *line;
  char **kname;
  uint64_t nentry, nret;
  uint8_t argmask[8], resmask[4];
  Instruction *code;
  /* loop iterations (abandonment census): per pc the global step of its
     last execution; per loop the blocking pcs and per-iteration
     signatures */
  uint64_t *last;
  int *hl, *el;          /* loop index with this head / back-edge pc, or -1 */
  int nloops, prevpc;
  struct PLoop *loops;
} PRec;

#define PL_MAXBLK 63     /* tracked blocking pcs per loop (bit 63: the rest) */
#define PL_NSIG 128      /* distinct iteration signatures kept per loop */
#define PL_NTSIG 16      /* distinct entry type signatures kept per loop */
typedef struct PLoop {
  int h, e, nexth, nblk, inst;
  int blk[PL_MAXBLK + 1];
  int nblkall;
  uint64_t start, iters, unknown, sigover, tover;
  const CallInfo *startci;
  int nsig, ntsig;
  uint64_t sig[PL_NSIG], sigc[PL_NSIG];
  uint64_t tint[PL_NTSIG], tflt[PL_NTSIG], tcnt[PL_NTSIG], tbe[PL_NTSIG];
  int tcur;              /* type signature of the current instance, or -1 */
} PLoop;
static uint64_t pcc_step;

static PRec **pcc_tab; static size_t pcc_cap, pcc_n; static int pcc_nextid;
static FILE *pcc_out; static int pcc_init;

static uint8_t pcc_mask (const TValue *v) {
  switch (ttypetag(v)) {
    case LUA_VNUMINT: return PM_INT;
    case LUA_VNUMFLT: return PM_FLT;
    case LUA_VTABLE: return PM_TAB;
    case LUA_VSHRSTR: case LUA_VLNGSTR: return PM_STR;
    case LUA_VFALSE: case LUA_VTRUE: return PM_BOOL;
    case LUA_VLCL: case LUA_VLCF: case LUA_VCCL: return PM_FUN;
    default: return ttisnil(v) ? PM_NIL : PM_OTH;
  }
}

static size_t pcc_h (const void *p, size_t cap) {
  return (size_t)(((uintptr_t)p >> 4) * 0x9E3779B97F4A7C15ull) & (cap - 1);
}

static void pcc_grow (void) {
  size_t nc = pcc_cap ? pcc_cap * 2 : 4096, i;
  PRec **nt = (PRec **)calloc(nc, sizeof(PRec *));
  for (i = 0; i < pcc_cap; i++) if (pcc_tab[i] && pcc_tab[i] != (PRec *)1) {
    size_t h = pcc_h(pcc_tab[i]->p, nc);
    while (nt[h]) h = (h + 1) & (nc - 1);
    nt[h] = pcc_tab[i];
  }
  free(pcc_tab); pcc_tab = nt; pcc_cap = nc;
}

static const char *pcc_kname (const Proto *p, int idx) {
  if (idx < 0 || idx >= p->sizek) return "-";
  if (ttisshrstring(&p->k[idx]) || ttislngstring(&p->k[idx])) return getstr(tsvalue(&p->k[idx]));
  return "-";
}

/* opcodes a tier-2 region body may contain (ljit_r_t2.c: supported(),
   CLOSE, and a CALL of one argument and one result: callshape()) */
static int pcc_t2ok (Instruction i) {
  switch (GET_OPCODE(i)) {
    case OP_MOVE: case OP_LOADI: case OP_LOADF: case OP_LOADK:
    case OP_ADD: case OP_SUB: case OP_MUL: case OP_DIV: case OP_MOD:
    case OP_IDIV: case OP_ADDK: case OP_SUBK: case OP_MULK: case OP_DIVK:
    case OP_MODK: case OP_IDIVK: case OP_ADDI: case OP_BAND: case OP_BOR:
    case OP_BXOR: case OP_BANDK: case OP_BORK: case OP_BXORK: case OP_UNM:
    case OP_SHL: case OP_SHR: case OP_SHLI: case OP_SHRI:
    case OP_MMBIN: case OP_MMBINI: case OP_MMBINK:
    case OP_LT: case OP_LE: case OP_EQ: case OP_LTI: case OP_LEI:
    case OP_GTI: case OP_GEI: case OP_EQI: case OP_EQK: case OP_TEST:
    case OP_GETTABLE: case OP_GETI: case OP_SETTABLE:
    case OP_SETI: case OP_GETUPVAL: case OP_CLOSE:
      return 1;
    case OP_JMP: return GETARG_sJ(i) >= 0;   /* a backward JMP: inner loop */
    case OP_CALL: return GETARG_B(i) == 2 && GETARG_C(i) == 2;
    default: return 0;
  }
}

static void pcc_findloops (PRec *r, const Proto *p) {
  int n = r->sizecode, pc, nl = 0;
  r->last = calloc(n, 8);
  r->hl = malloc(n * sizeof(int)); r->el = malloc(n * sizeof(int));
  for (pc = 0; pc < n; pc++) { r->hl[pc] = r->el[pc] = -1; }
  for (pc = 0; pc < n; pc++) {
    Instruction i = p->code[pc]; OpCode op = GET_OPCODE(i);
    if (op == OP_FORLOOP || op == OP_TFORLOOP || (op == OP_JMP && GETARG_sJ(i) < 0)) nl++;
  }
  r->loops = calloc(nl ? nl : 1, sizeof(PLoop));
  r->prevpc = -1;
  for (pc = 0; pc < n; pc++) {
    Instruction i = p->code[pc]; OpCode op = GET_OPCODE(i);
    int h = -1, q;
    PLoop *l;
    if (op == OP_FORLOOP || op == OP_TFORLOOP) h = pc + 1 - GETARG_Bx(i);
    else if (op == OP_JMP && GETARG_sJ(i) < 0) h = pc + 1 + GETARG_sJ(i);
    if (h < 0) continue;
    l = &r->loops[r->nloops];
    l->h = h; l->e = pc; l->tcur = -1;
    for (q = h; q < pc; q++)
      if (!pcc_t2ok(p->code[q])) {
        if (l->nblk < PL_MAXBLK) l->blk[l->nblk++] = q;
        l->nblkall++;
      }
    l->nexth = r->hl[h]; r->hl[h] = r->nloops;
    r->el[pc] = r->nloops;
    r->nloops++;
  }
}

static PRec *pcc_new (const Proto *p) {
  PRec *r = (PRec *)calloc(1, sizeof(PRec));
  int n = p->sizecode, pc;
  r->p = p; r->id = ++pcc_nextid; r->sizecode = n;
  r->src = strdup(p->source ? getstr(p->source) : "=?");
  for (char *c = r->src; *c; c++) if (*c == ' ' || *c == '\n' || *c == '\t') *c = '_';
  r->linedefined = p->linedefined; r->lastline = p->lastlinedefined;
  r->numparams = p->numparams; r->isvararg = isvararg(p); r->maxstack = p->maxstacksize;
  r->cnt = calloc(n, 8); r->tmask = calloc(n, 1); r->flags = calloc(n, 2);
  r->recv = calloc(n, sizeof(void *)); r->node = calloc(n, sizeof(int));
  r->sitec = calloc(n, sizeof(void *)); r->siteid = calloc(n, sizeof(int));
  r->nsite = calloc(n, 8); r->npast = calloc(n, 8); r->line = calloc(n, sizeof(int));
  r->kname = calloc(n, sizeof(char *));
  r->code = malloc(n * sizeof(Instruction));
  memcpy(r->code, p->code, n * sizeof(Instruction));
  for (pc = 0; pc < n; pc++) {
    Instruction i = p->code[pc];
    const char *k = "-";
    r->line[pc] = luaG_getfuncline(p, pc);
    r->node[pc] = -1;
    switch (GET_OPCODE(i)) {
      case OP_GETFIELD: case OP_SELF: case OP_GETTABUP: k = pcc_kname(p, GETARG_C(i)); break;
      case OP_SETFIELD: case OP_SETTABUP: k = pcc_kname(p, GETARG_B(i)); break;
      default: break;
    }
    r->kname[pc] = strdup(k);
    for (char *c = r->kname[pc]; *c; c++) if (*c == ' ' || *c == '\n' || *c == '\t') *c = '_';
  }
  pcc_findloops(r, p);
  return r;
}

static PRec *pcc_get (const Proto *p) {
  size_t h;
  if (pcc_n * 2 >= pcc_cap) pcc_grow();
  h = pcc_h(p, pcc_cap);
  while (pcc_tab[h]) {
    if (pcc_tab[h] != (PRec *)1 && pcc_tab[h]->p == p) return pcc_tab[h];
    h = (h + 1) & (pcc_cap - 1);
  }
  pcc_tab[h] = pcc_new(p); pcc_n++;
  return pcc_tab[h];
}

static void pcc_open (void) {
  if (!pcc_init) {
    const char *f = getenv("PCC_OUT");
    pcc_init = 1;
    pcc_out = f ? fopen(f, "w") : NULL;
  }
}

static void pcc_dump1 (PRec *r) {
  int pc, a;
  uint64_t tot = 0;
  if (r->dumped) return;
  r->dumped = 1;
  if (!pcc_out) return;
  for (pc = 0; pc < r->sizecode; pc++) tot += r->cnt[pc];
  fprintf(pcc_out, "P %d %s %d %d %d %d %d %d %llu %llu %llu", r->id, r->src,
          r->linedefined, r->lastline, r->numparams, r->isvararg, r->maxstack,
          r->sizecode, (unsigned long long)r->nentry, (unsigned long long)r->nret,
          (unsigned long long)tot);
  for (a = 0; a < 8; a++) fprintf(pcc_out, " %u", r->argmask[a]);
  for (a = 0; a < 4; a++) fprintf(pcc_out, " %u", r->resmask[a]);
  fputc('\n', pcc_out);
  for (pc = 0; pc < r->sizecode; pc++) {
    Instruction i = r->code[pc];
    fprintf(pcc_out, "I %d %s %d %d %d %d %d %d %d %llu %u %u %d %llu %p %d %llu %s\n",
            pc, opnames[GET_OPCODE(i)], GETARG_A(i), GETARG_B(i), GETARG_C(i),
            GETARG_k(i), GETARG_Bx(i), GETARG_sJ(i), r->line[pc],
            (unsigned long long)r->cnt[pc], r->tmask[pc], r->flags[pc],
            r->siteid[pc], (unsigned long long)r->nsite[pc], r->sitec[pc],
            r->node[pc], (unsigned long long)r->npast[pc], r->kname[pc]);
  }
  for (pc = 0; pc < r->nloops; pc++) {
    PLoop *l = &r->loops[pc]; int b;
    fprintf(pcc_out, "L %d %d %llu %llu %llu %llu %d", l->h, l->e,
            (unsigned long long)l->iters, (unsigned long long)l->unknown,
            (unsigned long long)l->sigover, (unsigned long long)l->tover, l->nblkall);
    for (b = 0; b < l->nblk; b++) fprintf(pcc_out, " b%d", l->blk[b]);
    for (b = 0; b < l->nsig; b++) fprintf(pcc_out, " s%llx:%llu",
            (unsigned long long)l->sig[b], (unsigned long long)l->sigc[b]);
    for (b = 0; b < l->ntsig; b++) fprintf(pcc_out, " t%llx:%llx:%llu:%llu",
            (unsigned long long)l->tint[b], (unsigned long long)l->tflt[b],
            (unsigned long long)l->tcnt[b], (unsigned long long)l->tbe[b]);
    fputc('\n', pcc_out);
  }
}

/* luaF_freeproto */
static void pcc_free (const Proto *p) {
  size_t h;
  if (pcc_cap == 0) return;
  h = pcc_h(p, pcc_cap);
  while (pcc_tab[h]) {
    if (pcc_tab[h] != (PRec *)1 && pcc_tab[h]->p == p) {
      pcc_open();
      pcc_dump1(pcc_tab[h]);
      pcc_tab[h] = (PRec *)1;  /* tombstone (records leak: scratch tool) */
      return;
    }
    h = (h + 1) & (pcc_cap - 1);
  }
}

/* lua_close: names of C functions in loaded modules, then all records */
static void pcc_dumpall (lua_State *L) {
  size_t i;
  pcc_open();
  if (!pcc_out) return;
  lua_getfield(L, LUA_REGISTRYINDEX, LUA_LOADED_TABLE);
  lua_pushnil(L);
  while (lua_next(L, -2)) {
    if (lua_type(L, -2) == LUA_TSTRING && lua_istable(L, -1)) {
      const char *mod = lua_tostring(L, -2);
      lua_pushnil(L);
      while (lua_next(L, -2)) {
        if (lua_type(L, -2) == LUA_TSTRING && lua_iscfunction(L, -1))
          fprintf(pcc_out, "F %p %s.%s\n", (void *)lua_tocfunction(L, -1), mod,
                  lua_tostring(L, -2));
        lua_pop(L, 1);
      }
    }
    lua_pop(L, 1);
  }
  lua_pop(L, 1);
  for (i = 0; i < pcc_cap; i++)
    if (pcc_tab[i] && pcc_tab[i] != (PRec *)1) pcc_dump1(pcc_tab[i]);
  fflush(pcc_out);
}

/* function entry (startfunc) */
static void pcc_entry (CallInfo *ci) {
  const Proto *p = ci_func(ci)->p;
  PRec *r = pcc_get(p);
  int a;
  r->nentry++;
  for (a = 0; a < p->numparams && a < 8; a++)
    r->argmask[a] |= pcc_mask(s2v(ci->func.p + 1 + a));
}

static void pcc_ret (PRec *r, StkId ra, int n) {
  int a;
  r->nret++;
  for (a = 0; a < n && a < 4; a++) r->resmask[a] |= pcc_mask(s2v(ra + a));
}

static void pcc_site (PRec *r, int pc, const TValue *f) {
  const void *id = NULL; int lid = -1; uint16_t fl = 0;
  if (ttisLclosure(f)) { id = clLvalue(f); lid = pcc_get(clLvalue(f)->p)->id; fl = PF_LFUNC; }
  else if (ttislcf(f)) { id = (const void *)fvalue(f); fl = PF_CFUNC; }
  else if (ttisCclosure(f)) { id = (const void *)clCvalue(f)->f; fl = PF_CFUNC; }
  else fl = 0;
  if (r->nsite[pc]++ == 0) { r->sitec[pc] = id; r->siteid[pc] = lid; }
  else {
    if (r->sitec[pc] != id) r->flags[pc] |= PF_CLODIFF;
    if (r->siteid[pc] != lid) r->flags[pc] |= PF_PRODIFF;
  }
  r->flags[pc] |= fl;
}

static void pcc_recv (PRec *r, int pc, const TValue *t, TString *key) {
  if (!ttistable(t)) { r->flags[pc] |= 512; return; }
  {
    Table *h = hvalue(t);
    int idx = -1;
    if (h->metatable) r->flags[pc] |= PF_MT;
    if (!isdummy(h)) {
      Node *n = gnode(h, lmod(key->hash, sizenode(h)));
      for (;;) {
        if (keyisshrstr(n) && keystrval(n) == key) { idx = (int)(n - h->node); break; }
        if (gnext(n) == 0) break;
        n += gnext(n);
      }
    }
    if (r->recv[pc] == NULL) { r->recv[pc] = h; r->node[pc] = idx; }
    else {
      if (r->recv[pc] != h) r->flags[pc] |= PF_RECVDIFF;
      if (r->node[pc] != idx) r->flags[pc] |= PF_NODEDIFF;
    }
  }
}

static void pcc_arr (PRec *r, int pc, const TValue *t, lua_Integer k) {
  if (!ttistable(t)) return;
  if (l_castS2U(k) - 1u < hvalue(t)->asize) r->flags[pc] |= PF_INARR;
  else { r->flags[pc] |= PF_PAST; r->npast[pc]++; }
}

/* before executing instruction i at index pc of r (base = frame) */
#define pcc_pre(r, pcx, i, base, k, cl) do { \
  switch (GET_OPCODE(i)) { \
    case OP_GETFIELD: pcc_recv(r, pcx, s2v(base + GETARG_B(i)), tsvalue(&k[GETARG_C(i)])); break; \
    case OP_SELF: pcc_recv(r, pcx, s2v(base + GETARG_B(i)), tsvalue(&k[GETARG_C(i)])); break; \
    case OP_SETFIELD: pcc_recv(r, pcx, s2v(base + GETARG_A(i)), tsvalue(&k[GETARG_B(i)])); \
      r->tmask[pcx] |= pcc_mask(GETARG_k(i) ? &k[GETARG_C(i)] : s2v(base + GETARG_C(i))); break; \
    case OP_SETI: pcc_arr(r, pcx, s2v(base + GETARG_A(i)), GETARG_B(i)); \
      r->tmask[pcx] |= pcc_mask(GETARG_k(i) ? &k[GETARG_C(i)] : s2v(base + GETARG_C(i))); break; \
    case OP_SETTABLE: if (ttisinteger(s2v(base + GETARG_B(i)))) \
        pcc_arr(r, pcx, s2v(base + GETARG_A(i)), ivalue(s2v(base + GETARG_B(i)))); \
      r->tmask[pcx] |= pcc_mask(GETARG_k(i) ? &k[GETARG_C(i)] : s2v(base + GETARG_C(i))); break; \
    case OP_GETI: pcc_arr(r, pcx, s2v(base + GETARG_B(i)), GETARG_C(i)); break; \
    case OP_GETTABLE: if (ttisinteger(s2v(base + GETARG_C(i)))) \
        pcc_arr(r, pcx, s2v(base + GETARG_B(i)), ivalue(s2v(base + GETARG_C(i)))); break; \
    case OP_CALL: case OP_TAILCALL: pcc_site(r, pcx, s2v(base + GETARG_A(i))); break; \
    case OP_RETURN: { int n_ = GETARG_B(i) - 1; \
      if (n_ < 0) n_ = cast_int(L->top.p - (base + GETARG_A(i))); \
      pcc_ret(r, base + GETARG_A(i), n_); break; } \
    case OP_RETURN0: pcc_ret(r, base, 0); break; \
    case OP_RETURN1: pcc_ret(r, base + GETARG_A(i), 1); break; \
    default: break; \
  } } while (0)

/* every executed instruction: stamps; at a loop's back-edge pc, the
   iteration's blocker signature (bit b: blocking pc blk[b] ran since the
   head; bit 63: one of the untracked ones); at a head reached from its
   back-edge, the first back-edge of an instance: the frame's types */
/* the interpreter runs the JMP after a test and the TFORLOOP after a
   TFORCALL without fetching them: they count as executed with it */
static int pcc_inlnext (Instruction i) {
  switch (GET_OPCODE(i)) {
    case OP_EQ: case OP_LT: case OP_LE: case OP_EQK: case OP_EQI:
    case OP_LTI: case OP_LEI: case OP_GTI: case OP_GEI: case OP_TEST:
    case OP_TESTSET: case OP_TFORCALL:
      return 1;
    default: return 0;
  }
}

static void pcc_loop (PRec *r, int pc, StkId base, const CallInfo *ci) {
  uint64_t st = ++pcc_step;
  int li, inl = pcc_inlnext(r->code[pc]) && pc + 1 < r->sizecode;
  r->last[pc] = st;
  if (inl) { r->last[pc + 1] = st; li = r->el[pc + 1]; }
  else li = r->el[pc];
  if (li >= 0) {
    PLoop *l = &r->loops[li];
    l->iters++;
    if (l->startci != ci || l->start == 0) l->unknown++;
    else {
      uint64_t m = 0; int b, q;
      for (b = 0; b < l->nblk; b++) if (r->last[l->blk[b]] >= l->start) m |= (uint64_t)1 << b;
      if (l->nblkall > l->nblk)
        for (q = l->h; q < l->e; q++)
          if (!pcc_t2ok(r->code[q]) && r->last[q] >= l->start) {
            int tracked = 0;
            for (b = 0; b < l->nblk; b++) if (l->blk[b] == q) tracked = 1;
            if (!tracked) { m |= (uint64_t)1 << 63; break; }
          }
      for (b = 0; b < l->nsig; b++) if (l->sig[b] == m) break;
      if (b < l->nsig) l->sigc[b]++;
      else if (l->nsig < PL_NSIG) { l->sig[l->nsig] = m; l->sigc[l->nsig++] = 1; }
      else l->sigover++;
    }
  }
  for (li = r->hl[pc]; li >= 0; li = r->loops[li].nexth) {
    PLoop *l = &r->loops[li];
    if ((r->prevpc == l->e || (r->prevpc == l->e - 1 && l->e > 0 &&
         pcc_inlnext(r->code[l->e - 1]))) && l->startci == ci) {  /* from its back-edge */
      if (l->inst++ == 0) {  /* first back-edge of this instance: entry types */
        uint64_t ti = 0, tf = 0; int s, ns = r->maxstack < 64 ? r->maxstack : 64, b;
        for (s = 0; s < ns; s++) {
          const TValue *v = s2v(base + s);
          if (ttisinteger(v)) ti |= (uint64_t)1 << s;
          else if (ttisfloat(v)) tf |= (uint64_t)1 << s;
        }
        for (b = 0; b < l->ntsig; b++) if (l->tint[b] == ti && l->tflt[b] == tf) break;
        if (b < l->ntsig) l->tcnt[b]++;
        else if (l->ntsig < PL_NTSIG) { l->tint[b] = ti; l->tflt[b] = tf; l->tcnt[b] = 1; l->ntsig++; }
        else { l->tover++; b = -1; }
        l->tcur = b;
      }
      else if (l->tcur >= 0) l->tbe[l->tcur]++;   /* later back-edges of it */
    }
    else { l->inst = 0; l->tcur = -1; }  /* entered from outside */
    l->start = st; l->startci = ci;
  }
  r->prevpc = pc;
}

/* result types of loads: recorded at the next fetch of the same frame */
static int pcc_isload (OpCode op) {
  return op == OP_GETFIELD || op == OP_GETTABLE || op == OP_GETI ||
         op == OP_GETTABUP || op == OP_GETUPVAL || op == OP_SELF;
}

#endif
