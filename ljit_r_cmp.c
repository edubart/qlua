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


/* variants by the k bit */
#define V2(n)	{ JIT_ST_##n##__k0, JIT_ST_##n##__k1 }

static const short st_cmp[][2] = {
  V2(EQ), V2(LT), V2(LE), V2(EQI), V2(LTI), V2(LEI), V2(GTI), V2(GEI),
  V2(TEST), V2(TESTSET),
  V2(EQK_i), V2(EQK_s), V2(EQK_t), V2(EQK_g)
};

enum { S_EQ, S_LT, S_LE, S_EQI, S_LTI, S_LEI, S_GTI, S_GEI, S_TEST,
       S_TESTSET, S_EQKi, S_EQKs, S_EQKt, S_EQKg };


/* EQK sub-kind by the type of the constant K[B] */
static int eqkkind (JitCtx *J, Instruction i) {
  int b = getarg(i, POS_B, SIZE_B);
  const TValue *k;
  if (b >= J->p->sizek || luaJ_isoff(J->L, JIT_OFF(EQK))) return S_EQKg;
  k = luaJ_k(J, b);
  switch (ttypetag(k)) {
    case LUA_VNUMINT: {
      lua_Integer v = ivalue(k);
      return (v >= INT32_MIN && v <= INT32_MAX) ? S_EQKi : S_EQKg;
    }
    case LUA_VSHRSTR: return S_EQKs;
    case LUA_VNIL: case LUA_VFALSE: case LUA_VTRUE: return S_EQKt;
    default: return S_EQKg;
  }
}


/*
** Stencil for the instruction at 'pc' (an opcode this family owns), or
** JIT_ST_NONE for the default 'jit_st_<OPNAME>' (or the exit stub).
** (The core's 'validate' checked the JMP at pc+1.)
*/
int luaJ_select_cmp (JitCtx *J, int pc) {
  Instruction i = luaJ_instr(J, pc);
  int s;
  switch (GET_OPCODE(i)) {
    case OP_EQ: s = S_EQ; break;
    case OP_LT: s = S_LT; break;
    case OP_LE: s = S_LE; break;
    case OP_EQK: s = eqkkind(J, i); break;
    case OP_EQI: s = S_EQI; break;
    case OP_LTI: s = S_LTI; break;
    case OP_LEI: s = S_LEI; break;
    case OP_GTI: s = S_GTI; break;
    case OP_GEI: s = S_GEI; break;
    case OP_TEST: s = S_TEST; break;
    case OP_TESTSET: s = S_TESTSET; break;
    default: return JIT_ST_NONE;
  }
  return st_cmp[s][getarg(i, POS_k, 1)];
}

#endif
