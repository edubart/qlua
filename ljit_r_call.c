/*
** $Id: ljit_r_call.c $
** Copy-and-patch JIT: CALL family selector and helpers (normal ABI)
** See Copyright Notice in lua.h
**
** Owns: CALL (POST companion CALL__post, jitret), TAILCALL, RETURN, RETURN0,
** RETURN1, VARARGPREP, VARARG, GETVARG (5.5 vararg opcodes).  JMP and
** EXTRAARG stay with the core (ljit_s_core.c / ljit.c).
*/

#define ljit_r_call_c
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
int luaJ_select_call (JitCtx *J, int pc) {
  (void)J; (void)pc;
  return JIT_ST_NONE;
}

#endif
