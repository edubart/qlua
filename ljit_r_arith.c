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


#include <math.h>
#include <stdint.h>

#include "llimits.h"
#include "lopcodes.h"
#include "lvm.h"


/* helpers called by the stencils (ljit_s_arith.c) */
LUAJ_HELPER lua_Number luaJ_h_numpow (lua_State *L, lua_Number a,
                                      lua_Number b);
LUAJ_HELPER lua_Number luaJ_h_numidiv (lua_State *L, lua_Number a,
                                       lua_Number b);
typedef struct JitI2 { lua_Integer v; lua_Integer ok; } JitI2;
LUAJ_HELPER JitI2 luaJ_h_flt2int (lua_Number n);


/* float exponentiation, as the interpreter does it */
lua_Number luaJ_h_numpow (lua_State *L, lua_Number a, lua_Number b) {
  return luai_numpow(L, a, b);
}


/* float floor division, as the interpreter does it */
lua_Number luaJ_h_numidiv (lua_State *L, lua_Number a, lua_Number b) {
  return luai_numidiv(L, a, b);
}


/* 'luaV_tointegerns' of a float, result and success in registers */
JitI2 luaJ_h_flt2int (lua_Number n) {
  JitI2 r;
  r.v = 0;
  r.ok = luaV_flttointeger(n, &r.v, LUA_FLOORN2I);
  return r;
}


/* K[C] is an integer that fits in the KC_I hole (32 bits)? */
static int kcint32 (JitCtx *J, Instruction i) {
  const TValue *k = luaJ_k(J, GETARG_C(i));
  return ttisinteger(k) && ivalue(k) >= INT32_MIN && ivalue(k) <= INT32_MAX;
}


#define KVARIANT(OP)  \
  case OP_##OP:  \
    if (kcint32(J, i))  \
      return (t1 == JIT_TY_I) ? JIT_ST_##OP##__kis : JIT_ST_##OP##__ki;  \
    if (ttisfloat(luaJ_k(J, GETARG_C(i))))  \
      return (t1 == JIT_TY_F) ? JIT_ST_##OP##__kfs : JIT_ST_##OP##__kf;  \
    return JIT_ST_NONE;

#define KFVARIANT(OP)  \
  case OP_##OP:  \
    if (ttisfloat(luaJ_k(J, GETARG_C(i))))  \
      return (t1 == JIT_TY_F) ? JIT_ST_##OP##__kfs : JIT_ST_##OP##__kf;  \
    return JIT_ST_NONE;

/* register-register: straight variant by the type hints */
#define RRVARIANT(OP)  \
  case OP_##OP:  \
    if (t1 == JIT_TY_F && t2 == JIT_TY_F) return JIT_ST_##OP##__f;  \
    if (t1 == JIT_TY_F || t2 == JIT_TY_F) return JIT_ST_##OP##__fw;  \
    if (t1 == JIT_TY_I && t2 == JIT_TY_I) return JIT_ST_##OP##__i;  \
    return JIT_ST_NONE;

#define KIVARIANT(OP)  \
  case OP_##OP:  \
    return kcint32(J, i) ? JIT_ST_##OP##__ki : JIT_ST_NONE;


/*
** Stencil for the instruction at 'pc' (an opcode this family owns), or
** JIT_ST_NONE for the default 'jit_st_<OPNAME>' (or the exit stub).
** K variants are chosen by the type of K[C]; straight variants (one
** likely path, the rest cold) by the type hints of the operands.
*/
int luaJ_select_arith (JitCtx *J, int pc) {
  Instruction i = luaJ_instr(J, pc);
  int t1 = J->pcinfo[pc].t1, t2 = J->pcinfo[pc].t2;
  switch (GET_OPCODE(i)) {
    RRVARIANT(ADD) RRVARIANT(SUB) RRVARIANT(MUL) RRVARIANT(MOD)
    RRVARIANT(IDIV)
    case OP_ADDI:
      return (t1 == JIT_TY_F) ? JIT_ST_ADDI__f : JIT_ST_ADDI__i;
    KVARIANT(ADDK) KVARIANT(SUBK) KVARIANT(MULK)
    KVARIANT(MODK) KVARIANT(IDIVK)
    KFVARIANT(POWK) KFVARIANT(DIVK)
    KIVARIANT(BANDK) KIVARIANT(BORK) KIVARIANT(BXORK)
    default: return JIT_ST_NONE;
  }
}

#endif
