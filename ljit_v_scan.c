/*
** $Id: ljit_v_scan.c $
** The region compiler (ljit_v.h): what the bytecode of a region reads, writes and jumps to
** See Copyright Notice in lua.h
*/

#define ljit_v_scan_c

#include "lprefix.h"

#include "lua.h"

#include "ljit.h"

#if defined(LUA_USE_JIT)

#include "ljit_v.h"


#define VSPAN(a,n)	((VBIT(n) - 1) << (a))

/* the registers that 'i' reads */
uint64_t vuses (Instruction i) {
  OpCode op = GET_OPCODE(i);
  int a = GETARG_A(i), b = getarg(i, POS_B, SIZE_B), c = getarg(i, POS_C, SIZE_C);
  uint64_t rc = GETARG_k(i) || c >= VSLOTS ? 0 : VBIT(c);  /* (C may be no register) */
  switch (op) {
    case OP_CALL: case OP_TAILCALL: return b ? VSPAN(a, b) : VFROM(a);
    case OP_RETURN: return b ? VSPAN(a, b - 1) : VFROM(a);
    case OP_CONCAT: return VSPAN(a, b);
    case OP_SETLIST: return GETARG_vB(i) ? VSPAN(a, GETARG_vB(i) + 1) : VFROM(a);
    case OP_FORPREP: case OP_FORLOOP: return VSPAN(a, 3);
    case OP_TFORPREP: case OP_TFORCALL: return VSPAN(a, 4);
    case OP_TFORLOOP: return VBIT(a + 3);
    case OP_RETURN1: case OP_TBC: case OP_ERRNNIL: return VBIT(a);
    case OP_GETVARG: case OP_GETTABLE: return VBIT(b) | VBIT(c);
    case OP_SETTABUP: return rc;
    case OP_SETTABLE: return VBIT(a) | VBIT(b) | rc;
    case OP_SETI: case OP_SETFIELD: return VBIT(a) | rc;
    case OP_EQ: case OP_LT: case OP_LE: return VBIT(a) | VBIT(b);
    case OP_MOVE: case OP_GETI: case OP_GETFIELD: case OP_SELF: case OP_TESTSET:
    case OP_UNM: case OP_BNOT: case OP_NOT: case OP_LEN: return VBIT(b);
    case OP_JMP: case OP_RETURN0: case OP_LOADI: case OP_LOADF: case OP_LOADK:
    case OP_LOADKX: case OP_LOADFALSE: case OP_LFALSESKIP: case OP_LOADTRUE:
    case OP_LOADNIL: case OP_GETUPVAL: case OP_GETTABUP: case OP_NEWTABLE:
    case OP_CLOSURE: case OP_CLOSE: case OP_VARARG: case OP_VARARGPREP:
    case OP_EXTRAARG: case OP_MMBIN: case OP_MMBINI: case OP_MMBINK: return 0;
    default: break;
  }
  if (op >= OP_ADDI && op <= OP_SHR) return VBIT(b) | (op >= OP_ADD ? VBIT(c) : 0);
  return testAMode(op) ? 0 : VBIT(a);
}

/* the slots that have a new value, or none, after 'i' */
uint64_t vsets (Instruction i) {
  OpCode op = GET_OPCODE(i);
  int a = GETARG_A(i);
  switch (op) {
    case OP_CALL: case OP_TAILCALL: case OP_CONCAT: return VFROM(a);
    case OP_VARARG: return GETARG_C(i) ? VSPAN(a, GETARG_C(i) - 1) : VFROM(a);
    case OP_TFORPREP: return VSPAN(a + 2, 2);
    case OP_TFORCALL: return VFROM(a + 2);
    case OP_TFORLOOP: return 0;
    case OP_LOADNIL: return VSPAN(a, GETARG_B(i) + 1);
    case OP_SELF: return VSPAN(a, 2);
    case OP_FORPREP: case OP_FORLOOP: return VSPAN(a, 3);
    default: return testAMode(op) ? VBIT(a) : 0;
  }
}

/* the ways on from 'pc' */
static int vsuccs (const Instruction *code, int pc, int *t) {
  Instruction i = code[pc];
  OpCode op = GET_OPCODE(i);
  if (op >= OP_TAILCALL && op <= OP_RETURN1) return 0;
  t[0] = pc + 1;
  if (op == OP_JMP) { t[0] = pc + 1 + GETARG_sJ(i); return 1; }
  if (op == OP_LFALSESKIP) { t[0] = pc + 2; return 1; }
  if (op == OP_TFORPREP) { t[0] = pc + 1 + GETARG_Bx(i); return 1; }
  if (op == OP_FORPREP) { t[1] = FORPREPTO(pc, i); return 2; }
  if (op == OP_FORLOOP || op == OP_TFORLOOP) { t[1] = pc + 1 - GETARG_Bx(i); return 2; }
  if (VISCMP(op)) { t[1] = pc + 2; return 2; }
  return 1;
}

/* the number of variables at 'pc' */
static int vnlocal (const Proto *p, int pc) {
  int k, n = 0;
  for (k = 0; k < p->sizelocvars && p->locvars[k].startpc <= pc; k++)
    n += p->locvars[k].endpc > pc;
  return n;
}

/* the slots of the variables at 'pc', and those of a loop that ends there */
uint64_t vlocals (const VScan *S, int pc) {
  const Proto *p = S->p;
  OpCode op = pc < p->sizecode ? GET_OPCODE(p->code[pc]) : OP_RETURN0;
  int n = (pc >= S->h && pc <= S->e + 1) ? S->nlocal[pc - S->h] : vnlocal(p, pc);
  if ((op == OP_FORLOOP || op == OP_TFORCALL) && !luaJ_mutated("t2.val.loopout"))
    n = GETARG_A(p->code[pc]) + (op == OP_FORLOOP ? 3 : 4);
  return VBIT(n) - 1;
}

/* can the loop from 'pc' to 'e' be left in the middle? */
int vleft (const Instruction *code, int pc, int e) {
  int h = pc, t[2], n;
  for (; pc < e; pc++) {
    if ((n = vsuccs(code, pc, t)) == 0) return 1;
    while (n-- > 0) if (t[n] < h || t[n] > e) return 1;
  }
  return 0;
}

/* the pcs 'h' to 'e' of 'p'.  What cannot be compiled is found out only when a way
   leads there */
const VScan *vscan (VC *V, const Proto *p, int h, int e) {
  TR *R = V->R;
  VScan *S;
  const Instruction *code = p->code;
  int pc, j, n, again;
  for (j = 0; j < V->nsc; j++)
    if (V->sc[j].p == p && V->sc[j].h == h && V->sc[j].e == e) return &V->sc[j];
  n = e - h + 1;
  if (p->maxstacksize > VSLOTS - 4 || p->sizelineinfo == 0 ||
      n > 600 || V->nsc >= VMAXFR) { R->why = "v:size"; return NULL; }
  S = &V->sc[V->nsc];
  S->p = p; S->h = h; S->e = e;
  S->live = (uint64_t *)tmem(R, (size_t)(n + 1) * 4 * sizeof(uint64_t));
  S->lend = (int *)tmem(R, (size_t)(n + 1) * sizeof(int));
  S->nlocal = (unsigned char *)tmem(R, (size_t)n + 1);
  if (!S->live || !S->lend || !S->nlocal) return NULL;
  S->set = S->live + n + 1; S->kill = S->set + n + 1; S->up = S->kill + n + 1;
#define L_(pc)	((pc) - h)
  for (pc = h, again = 0; pc <= e; pc++) {
    int t[2];
    for (j = vsuccs(code, pc, t); j-- > 0; )
      if (t[j] <= pc) {
        if (t[j] < h || (S->lend[L_(t[j])] != 0 && GET_OPCODE(code[pc]) != OP_JMP)) {
          R->why = "v:loops"; return NULL;
        }
        S->lend[L_(t[j])] = pc; again = 1;
      }
  }
  for (pc = again ? h : e + 1; pc <= e; pc++) {  /* (it has loops) does a 'goto' enter one in the middle? */
    int t[2];
    if (GET_OPCODE(code[pc]) == OP_TFORPREP) continue;  /* (to its end) */
    for (j = vsuccs(code, pc, t); j-- > 0; )
      for (n = pc + 1; n < t[j] && n <= e; n++)
        if (S->lend[L_(n)] >= t[j] && !luaJ_mutated("t2.val.middle")) {
          R->why = "v:loops"; return NULL;
        }
  }
  /* what loops write; inner ones come later */
  for (pc = e; pc >= h; pc--) {
    int end = S->lend[L_(pc)];
    for (j = pc; end != 0 && j <= end; j++) {
      Instruction i = code[j];
      OpCode op = GET_OPCODE(i);
      if (S->lend[L_(j)] > end) { R->why = "v:loops"; return NULL; }
      if (j > pc && S->lend[L_(j)]) {
        S->set[L_(pc)] |= S->set[L_(j)]; S->kill[L_(pc)] |= S->kill[L_(j)];
        j = S->lend[L_(j)];
        if (GET_OPCODE(code[j]) != OP_FORLOOP) continue;
        i = code[j]; op = OP_FORLOOP;
      }
      S->set[L_(pc)] |= vsets(i);
      if (op == OP_SETTABLE || op == OP_SETI) S->kill[L_(pc)] |= 3 | VBIT(VK_NUM);
      else if (op == OP_SETUPVAL) S->kill[L_(pc)] |= (uint64_t)7 << VK_UPV(1) | VBIT(VK_UPNUM);
      else if (op == OP_SETFIELD || op == OP_SETTABUP)
        S->kill[L_(pc)] |= VBIT(VK_FIELD(tsvalue(&p->k[GETARG_B(i)])));
    }
  }
  /* registers that are read later, or are variables that can be seen */
  for (j = 0; j < p->sizelocvars && p->locvars[j].startpc <= e + 1; j++) {
    int from = p->locvars[j].startpc, end = p->locvars[j].endpc;
    if (end <= h || end <= from) continue;
    S->nlocal[from < h ? 0 : L_(from)]++;
    if (end <= e + 1) S->nlocal[L_(end)]--;
  }
  for (pc = h; pc <= e + 1; pc++) {
    if (pc > h) S->nlocal[L_(pc)] = (unsigned char)(S->nlocal[L_(pc)] + S->nlocal[L_(pc) - 1]);
    S->live[L_(pc)] = vlocals(S, pc);
  }
  do {
    again = 0;
    for (pc = e; pc >= h; pc--) {
      int t[2], m = vsuccs(code, pc, t);
      Instruction i = code[pc];
      OpCode op = GET_OPCODE(i);
      uint64_t u = 0, old = S->live[L_(pc)];
      for (j = 0; j < m; j++)
        if (t[j] >= h && t[j] <= e + 1)  /* (TESTSET sets its slot only when it jumps) */
          u |= S->live[L_(t[j])] &
               ~(op == OP_TESTSET && t[j] != pc + 2 && !luaJ_mutated("t2.val.testset") ? vsets(i) : 0);
        else u |= vlocals(S, t[j]);  /* (loops are no parts of expressions) */
      if (op != OP_FORLOOP && op != OP_FORPREP && op != OP_TESTSET) u &= ~vsets(i);
      u |= vuses(i);
      if ((op == OP_RETURN || op == OP_TAILCALL) && TESTARG_k(i) &&
          !luaJ_mutated("t2.val.closes")) u |= vlocals(S, pc);  /* upvalues of others */
      if (m == 0) old = S->live[L_(pc)] = u;  /* (variables end here) */
      if (u & ~old) {
        S->live[L_(pc)] = u | old;
        again |= S->lend[L_(pc)] != 0;
      }
    }
  } while (again);
#undef L_
  V->nsc++;
  return S;
}

/* 'on': which slots of all frames are read after 'pc' of the frame, or in those around
   it */
void vlive (const VC *V, int pc, unsigned char *on) {
  const VFrame *F = VF;
  uint64_t l = 0;
  int s, end = V->top;
  for (;; F = &V->fr[F->parent]) {
    l |= pc >= F->sc->h && pc <= F->sc->e + 1 ? F->sc->live[pc - F->sc->h] : vlocals(F->sc, pc);
    for (s = F->off; s < end; s++)
      on[s] = (unsigned char)(s - F->off < VSLOTS && (l >> (s - F->off) & 1));
    if (F->parent < 0) return;
    for (s = end = VFUNC(F); s < F->off; s++) on[s] = 1;
    l = vlocals(V->fr[F->parent].sc, F->callpc); pc = F->callpc + 1;
  }
}

#endif
