/*
** $Id: ljit_r_cmp.c $
** Copy-and-patch JIT: CMP family selector and helpers (normal ABI)
** See Copyright Notice in lua.h
**
** Owns: EQ, LT, LE, EQK, EQI, LTI, LEI, GTI, GEI, TEST, TESTSET.
** Each consumes the following JMP: SKIP = pc+2, TARGET = the JMP's
** target, CONT = pc+1 (the JMP's standalone out-of-line stencil).
*/

#define ljit_r_cmp_c
#define LUA_CORE

#include "lprefix.h"

#include <stdint.h>

#include "lua.h"

#include "ljit.h"

#if defined(LUA_USE_JIT)

#include "ljit_emit.h"
#include "ljit_stencils.h"


/* the variant of 'n' by the k bit */
#define KBIT(n,i)	(getarg(i, POS_k, 1) ? JIT_ST_##n##__k1 : JIT_ST_##n##__k0)


/* EQK by the type of the constant K[B] */
static int eqk (JitCtx *J, Instruction i) {
  int b = getarg(i, POS_B, SIZE_B);
  if (b < J->p->sizek) {
    const TValue *k = luaJ_k(J, b);
    switch (ttypetag(k)) {
      case LUA_VNUMINT:
        if (ivalue(k) < INT32_MIN || ivalue(k) > INT32_MAX) break;
        return KBIT(EQK_i, i);
      case LUA_VSHRSTR: return KBIT(EQK_s, i);
      case LUA_VNIL: case LUA_VFALSE: case LUA_VTRUE: return KBIT(EQK_t, i);
      default: break;
    }
  }
  return KBIT(EQK_g, i);
}


/*
** Stencil for the instruction at 'pc' (an opcode this family owns), or
** JIT_ST_NONE for the default 'jit_st_<OPNAME>' (or the exit stub).
** (The core's 'validate' checked the JMP at pc+1.)
*/
int luaJ_select_cmp (JitCtx *J, int pc) {
  Instruction i = luaJ_instr(J, pc);
#define CMP(n)	case OP_##n: return KBIT(n, i);
  switch (GET_OPCODE(i)) {
    CMP(EQ) CMP(LT) CMP(LE) CMP(EQI) CMP(LTI) CMP(LEI) CMP(GTI) CMP(GEI)
    CMP(TEST) CMP(TESTSET)
    case OP_EQK: return eqk(J, i);
    default: return JIT_ST_NONE;
  }
}

#endif
