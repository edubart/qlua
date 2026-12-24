/*
** $Id: ljit_r_arith.c $
** Copy-and-patch JIT: ARITH family helpers (normal ABI)
** See Copyright Notice in lua.h
**
** Owns: ADD, SUB, MUL, MOD, POW, DIV, IDIV, BAND, BOR, BXOR, SHL,
** SHR; ADDI, SHLI, SHRI; ADDK, SUBK, MULK, MODK, POWK, DIVK, IDIVK, BANDK,
** BORK, BXORK; MMBIN, MMBINI, MMBINK (out of line,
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

#include <math.h>

#include "llimits.h"
#include "lvm.h"


/* helpers called by the stencils (ljit_s_arith.c) */
LUAJ_HELPER lua_Number luaJ_h_numpow (lua_State *L, lua_Number a,
                                      lua_Number b);
LUAJ_HELPER lua_Number luaJ_h_numidiv (lua_State *L, lua_Number a,
                                       lua_Number b);
LUAJ_HELPER lua_Number luaJ_h_nummod (lua_Number a, lua_Number b);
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


/*
** 'luaV_modf', without the slow 'fmod' (20 to 100 cycles) when no step here
** rounds.  Let t = |a| < 2^52 and q = trunc(t / b).  Then q*b is exact if
** q < 3, or if b is an integer (both are below 2^53).  So is r = t - q*b: it is
** 0 or a multiple of the last bit of t, and no larger than t.  But t / b may
** have been rounded up to q; r is negative then.
** (A 'luai_nummod' of another meaning, in luaconf.h, is not seen here when b is
** positive.)
*/
lua_Number luaJ_h_nummod (lua_Number a, lua_Number b) {
  lua_Number t = l_mathop(fabs)(a);
  if (l_likely(b > 0 || luaJ_mutated("t1.mod.sign")) &&
      l_likely(t < 4503599627370496.0 || luaJ_mutated("t1.mod.large"))) {
    lua_Number d = t / b;
    if (l_likely(d < 3 || cast_num((lua_Integer)b) == b ||
                 luaJ_mutated("t1.mod.exact"))) {
      lua_Number r = t - cast_num((lua_Integer)d) * b;
      if (l_likely(r >= 0 || luaJ_mutated("t1.mod.up"))) {
        r = l_mathop(copysign)(r, a);
        return l_unlikely(r < 0) ? r + b : r;
      }
    }
  }
  return luaV_modf(NULL, a, b);
}

#endif
