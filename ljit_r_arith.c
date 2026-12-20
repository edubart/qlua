/*
** $Id: ljit_r_arith.c $
** Copy-and-patch JIT: ARITH family selector and helpers (normal ABI)
** See Copyright Notice in lua.h
**
** Owns: ADD, SUB, MUL, MOD, POW, DIV, IDIV, BAND, BOR, BXOR, SHL,
** SHR; ADDI, SHLI, SHRI; ADDK, SUBK, MULK, MODK, POWK, DIVK, IDIVK, BANDK,
** BORK, BXORK (variants by K type); MMBIN, MMBINI, MMBINK (out of line,
** savedpc = PC1 of the MMBIN); UNM, BNOT.  Emitter rule for the binary
** ops followed by MMBIN*: CONT = SKIP = pc+2 (fast path), TARGET = pc+1
** (the out-of-line MMBIN* stencil, slow path).
*/

#define ljit_r_arith_c
#define LUA_CORE

#include "lprefix.h"

#include "lua.h"

#include "ljit.h"

#if defined(LUA_USE_JIT)

#include "ljit_emit.h"
#include "ljit_stencils.h"


/*
** Stencil for the instruction at 'pc' (an opcode this family owns), or
** JIT_ST_NONE for the default 'jit_st_<OPNAME>' (or the exit stub).
*/
int luaJ_select_arith (JitCtx *J, int pc) {
  (void)J; (void)pc;
  return JIT_ST_NONE;
}

#endif
