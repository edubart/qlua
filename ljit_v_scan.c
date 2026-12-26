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
  int n = (pc >= S->head && pc <= S->end + 1) ? S->nlocal[pc - S->head] : vnlocal(p, pc);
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

/* the index of 'pc' in the arrays of the scan 'S' */
#define AT(pc)	((pc) - S->head)

/* where the loops end: 1.  0: they are not nested, or have several ends */
static int vloops (VScan *S) {
  const Instruction *code = S->p->code;
  int pc, j, n, t[2], any = 0;
  for (pc = S->head; pc <= S->end; pc++)
    for (j = vsuccs(code, pc, t); j-- > 0; ) {
      if (t[j] > pc) continue;
      if (t[j] < S->head || (S->lend[AT(t[j])] != 0 && GET_OPCODE(code[pc]) != OP_JMP))
        return 0;
      S->lend[AT(t[j])] = pc; any = 1;
    }
  for (pc = S->head; any && pc <= S->end; pc++) {  /* does a 'goto' enter one in the middle? */
    if (GET_OPCODE(code[pc]) == OP_TFORPREP) continue;  /* (to its end) */
    for (j = vsuccs(code, pc, t); j-- > 0; )
      for (n = pc + 1; n < t[j] && n <= S->end; n++)
        if (S->lend[AT(n)] >= t[j] && !luaJ_mutated("t2.val.middle")) return 0;
  }
  return 1;
}

/* the kinds of memory that 'i' changes */
static uint64_t vstores (const Proto *p, Instruction i) {
  switch (GET_OPCODE(i)) {
    case OP_SETTABLE: case OP_SETI: return 3 | VBIT(VK_NUM);
    case OP_SETUPVAL: return (uint64_t)7 << VK_UPV(1) | VBIT(VK_UPNUM);
    case OP_SETFIELD: case OP_SETTABUP:
      return VBIT(VK_FIELD(tsvalue(&p->k[GETARG_B(i)])));
    default: return 0;
  }
}

/* what loops write, inner ones first.  0: they are not nested */
static int vwrites (VScan *S) {
  const Instruction *code = S->p->code;
  int pc, j;
  for (pc = S->end; pc >= S->head; pc--) {
    int end = S->lend[AT(pc)];
    uint64_t set = 0, kill = 0;
    for (j = pc; end != 0 && j <= end; j++) {
      int inner = S->lend[AT(j)];
      if (inner > end) return 0;
      if (j > pc && inner) {
        set |= S->set[AT(j)]; kill |= S->kill[AT(j)];
        j = inner;  /* (its last instruction counts here, too: OP_FORLOOP) */
      }
      set |= vsets(code[j]); kill |= vstores(S->p, code[j]);
    }
    S->set[AT(pc)] = set; S->kill[AT(pc)] = kill;
  }
  return 1;
}

/* how many variables there are at each pc */
static void vcountlocals (VScan *S) {
  const Proto *p = S->p;
  int pc, j;
  for (j = 0; j < p->sizelocvars && p->locvars[j].startpc <= S->end + 1; j++) {
    int from = p->locvars[j].startpc, end = p->locvars[j].endpc;
    if (end <= S->head || end <= from) continue;
    S->nlocal[from < S->head ? 0 : AT(from)]++;
    if (end <= S->end + 1) S->nlocal[AT(end)]--;
  }
  for (pc = S->head + 1; pc <= S->end + 1; pc++)
    S->nlocal[AT(pc)] = (unsigned char)(S->nlocal[AT(pc)] + S->nlocal[AT(pc) - 1]);
}

/* the slots that are read from 'pc' on, by what is known of the ways on from there */
static uint64_t vlivebefore (const VScan *S, int pc) {
  int t[2], j = vsuccs(S->p->code, pc, t);
  Instruction i = S->p->code[pc];
  OpCode op = GET_OPCODE(i);
  uint64_t u = 0, set = vsets(i);
  while (j-- > 0) {
    int in = (t[j] >= S->head && t[j] <= S->end + 1);
    uint64_t w = in ? S->live[AT(t[j])] : vlocals(S, t[j]);  /* (loops are no parts of
                                                                 expressions) */
    if (op == OP_FORLOOP || op == OP_FORPREP) u |= w;
    else if (op == OP_TESTSET && (t[j] == pc + 2 || luaJ_mutated("t2.val.testset")))
      u |= w;  /* (it sets its slot only when it jumps) */
    else u |= w & ~set;
  }
  if ((op == OP_RETURN || op == OP_TAILCALL) && TESTARG_k(i) &&
      !luaJ_mutated("t2.val.closes")) u |= vlocals(S, pc);  /* upvalues of others */
  return u | vuses(i);
}

/* the slots that are read later, or are variables that can be seen */
static void vliveness (VScan *S) {
  const Instruction *code = S->p->code;
  int pc, again;
  for (pc = S->head; pc <= S->end + 1; pc++) S->live[AT(pc)] = vlocals(S, pc);
  do {
    again = 0;
    for (pc = S->end; pc >= S->head; pc--) {
      uint64_t u = vlivebefore(S, pc), *live = &S->live[AT(pc)];
      if (VISLAST(GET_OPCODE(code[pc]))) *live = u;  /* (variables end here) */
      else if (u & ~*live) {
        *live |= u;
        again |= S->lend[AT(pc)] != 0;
      }
    }
  } while (again);
}

/* what the pcs 'h' to 'e' of 'p' do.  What cannot be compiled is found out only when a way
   leads there */
const VScan *vscan (VC *V, const Proto *p, int h, int e) {
  TR *R = V->R;
  VScan *S;
  size_t n = (size_t)(e - h) + 2;  /* (and what comes after it) */
  int j;
  for (j = 0; j < V->nscans; j++)
    if (V->scans[j].p == p && V->scans[j].head == h && V->scans[j].end == e) return &V->scans[j];
  if (p->maxstacksize > VSLOTS - 4 || p->sizelineinfo == 0 ||
      n > 601 || V->nscans >= VMAXFR) { R->why = "v:size"; return NULL; }
  S = &V->scans[V->nscans];
  S->p = p; S->head = h; S->end = e;
  S->live = (uint64_t *)tmem(R, n * 4 * sizeof(uint64_t));
  S->lend = (int *)tmem(R, n * sizeof(int));
  S->nlocal = (unsigned char *)tmem(R, n);
  if (!S->live || !S->lend || !S->nlocal) return NULL;
  S->set = S->live + n; S->kill = S->set + n; S->up = S->kill + n;
  if (!vloops(S) || !vwrites(S)) { R->why = "v:loops"; return NULL; }
  vcountlocals(S);
  vliveness(S);
  V->nscans++;
  return S;
}

/* 'on': which slots of all frames are read after 'pc' of the frame, or in those around
   it */
void vlive (const VC *V, int pc, unsigned char *on) {
  const VFrame *F = VF;
  uint64_t l = 0;
  int s, end = V->top;
  for (;; F = &V->frames[F->parent]) {
    l |= pc >= F->scan->head && pc <= F->scan->end + 1 ? F->scan->live[pc - F->scan->head] :
         vlocals(F->scan, pc);
    for (s = F->off; s < end; s++)
      on[s] = (unsigned char)(s - F->off < VSLOTS && (l >> (s - F->off) & 1));
    if (F->parent < 0) return;
    for (s = end = VFUNC(F); s < F->off; s++) on[s] = 1;
    l = vlocals(V->frames[F->parent].scan, F->callpc); pc = F->callpc + 1;
  }
}

#endif
