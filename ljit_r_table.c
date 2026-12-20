/*
** $Id: ljit_r_table.c $
** Copy-and-patch JIT: TABLE family selector and helpers (normal ABI)
** See Copyright Notice in lua.h
**
** Owns: GETTABUP, GETTABLE, GETI, GETFIELD, SETTABUP, SETTABLE,
** SETI, SETFIELD, SELF, LEN, NEWTABLE (EXTRAARG: CONT = pc+2), SETLIST
** (EXTRAARG when k: CONT = pc+2; vB=0 reads L->top).
*/

#define ljit_r_table_c
#define LUA_CORE

#include "lprefix.h"

#include "lua.h"

#include "ljit.h"

#if defined(LUA_USE_JIT)

#include "ljit_emit.h"
#include "ljit_stencils.h"
#include "lopcodes.h"
#include "lvm.h"


LUAJ_HELPER void luaJ_h_finishgeti (lua_State *L, const TValue *t,
                                    lua_Integer k, StkId ra, lu_byte tag)
                                    LUAJ_COLD;
LUAJ_HELPER void luaJ_h_finishseti (lua_State *L, const TValue *t,
                                    lua_Integer k, TValue *val, int hres)
                                    LUAJ_COLD;


/* GETI slow path (savestate done by the stencil) */
void luaJ_h_finishgeti (lua_State *L, const TValue *t, lua_Integer k,
                        StkId ra, lu_byte tag) {
  TValue key;
  setivalue(&key, k);
  luaV_finishget(L, t, &key, ra, tag);
}


/* SETI slow path (savestate done by the stencil) */
void luaJ_h_finishseti (lua_State *L, const TValue *t, lua_Integer k,
                        TValue *val, int hres) {
  TValue key;
  setivalue(&key, k);
  luaV_finishset(L, t, &key, val, hres);
}


/*
** Stencil for the instruction at 'pc' (an opcode this family owns), or
** JIT_ST_NONE for the default 'jit_st_<OPNAME>' (or the exit stub).
*/
int luaJ_select_table (JitCtx *J, int pc) {
  Instruction i = luaJ_instr(J, pc);
  int k = (int)getarg(i, POS_k, 1);  /* RKC is a constant? EXTRAARG? */
  switch (GET_OPCODE(i)) {
    case OP_SETTABUP: return k ? JIT_ST_SETTABUP__k : JIT_ST_SETTABUP;
    case OP_SETTABLE: return k ? JIT_ST_SETTABLE__k : JIT_ST_SETTABLE;
    case OP_SETI: return k ? JIT_ST_SETI__k : JIT_ST_SETI;
    case OP_SETFIELD: return k ? JIT_ST_SETFIELD__k : JIT_ST_SETFIELD;
    case OP_NEWTABLE: return k ? JIT_ST_NEWTABLE__k : JIT_ST_NEWTABLE;
    case OP_SETLIST: return k ? JIT_ST_SETLIST__k : JIT_ST_SETLIST;
    default: return JIT_ST_NONE;  /* default stencil */
  }
}

#endif
