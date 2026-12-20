/*
** $Id: ljit_r_cmp.c $
** Copy-and-patch JIT: CMP family selector and helpers (normal ABI)
** See Copyright Notice in lua.h
**
** Owns: EQ, LT, LE, EQK, EQI, LTI, LEI, GTI, GEI, TEST, TESTSET.
** Each consumes the following JMP: SKIP = pc+2, TARGET = the JMP's
** target, CONT = pc+1 (the JMP's standalone out-of-line stencil); use
** variants __k0/__k1 so that the fall-through is always SKIP.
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


/*
** Stencil for the instruction at 'pc' (an opcode this family owns), or
** JIT_ST_NONE for the default 'jit_st_<OPNAME>' (or the exit stub).
*/
#define V4(n)	{ JIT_ST_##n##__k0, JIT_ST_##n##__k1,  \
		  JIT_ST_##n##__k0b, JIT_ST_##n##__k1b }

#define V4I(n)	{ JIT_ST_##n##__i0, JIT_ST_##n##__i1,  \
		  JIT_ST_##n##__i0b, JIT_ST_##n##__i1b }
#define V4F(n)	{ JIT_ST_##n##__f0, JIT_ST_##n##__f1,  \
		  JIT_ST_##n##__f0b, JIT_ST_##n##__f1b }

static const short st_cmp[][4] = {
  V4(EQ), V4(LT), V4(LE), V4(EQI), V4(LTI), V4(LEI), V4(GTI), V4(GEI),
  V4(TEST), V4(TESTSET),
  V4(EQK_i), V4(EQK_s), V4(EQK_t), V4(EQK_g),
  /* straight variants by type hints: integers, then floats likely */
  V4I(EQ), V4I(LT), V4I(LE), V4I(EQI), V4I(LTI), V4I(LEI), V4I(GTI),
  V4I(GEI),
  V4F(EQ), V4F(LT), V4F(LE), V4F(EQI), V4F(LTI), V4F(LEI), V4F(GTI),
  V4F(GEI)
};

enum { S_EQ, S_LT, S_LE, S_EQI, S_LTI, S_LEI, S_GTI, S_GEI, S_TEST,
       S_TESTSET, S_EQKi, S_EQKs, S_EQKt, S_EQKg,
       S_INT, S_FLT = S_INT + 8 };  /* + S_EQ..S_GEI */


/* EQK sub-kind by the type of the constant K[B] */
static int eqkkind (JitCtx *J, Instruction i) {
  int b = getarg(i, POS_B, SIZE_B);
  const TValue *k;
  if (b >= J->p->sizek) return S_EQKg;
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
** The variant bakes in the k bit and whether the fused JMP at pc+1
** (checked by the core's 'validate') jumps backward.
*/
int luaJ_select_cmp (JitCtx *J, int pc) {
  Instruction i = luaJ_instr(J, pc);
  Instruction jmp;
  int s, v;
  if (pc + 1 >= J->sizecode) return JIT_ST_NONE;
  jmp = luaJ_instr(J, pc + 1);
  if (GET_OPCODE(jmp) != OP_JMP) return JIT_ST_NONE;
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
  if (s <= S_GEI) {  /* numeric compare: straight variant by the hints */
    int t1 = J->pcinfo[pc].t1, t2 = J->pcinfo[pc].t2;
    if (t1 == JIT_TY_F || t2 == JIT_TY_F)
      s += S_FLT;
    else if (t2 == JIT_TY_I && (t1 == JIT_TY_I || s >= S_EQI))
      s += S_INT;  /* both integers, or an int immediate and no float */
  }
  v = getarg(i, POS_k, 1);
  if (getarg(jmp, POS_sJ, SIZE_sJ) - OFFSET_sJ < 0)
    v += 2;
  return st_cmp[s][v];
}

#endif
