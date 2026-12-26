/*
** $Id: ljit_r_cmp.c $
** Copy-and-patch JIT: CMP family selector and helpers (normal ABI)
** See Copyright Notice in lua.h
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
    CMP(TEST) CMP(TESTSET) CMP(EQK)
    default: return JIT_ST_NONE;
  }
}

#endif
