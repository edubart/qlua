/*
** $Id: ljit_r_load.c $
** Copy-and-patch JIT: LOAD family selector and helpers (normal ABI)
** See Copyright Notice in lua.h
**
** Owns: LOADKX (AX), LFALSESKIP (SKIP), GETUPVAL, SETUPVAL
** (barrier), CLOSURE (objbarrier, checkGC with top=ra+1), CLOSE
** (re-executed), TBC, NOT, ERRNNIL, CONCAT (helper, top discipline).
** MOVE, LOADI, LOADF, LOADK, LOADFALSE, LOADTRUE and LOADNIL are already
** done (ljit_s_load.c).
*/

#define ljit_r_load_c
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
int luaJ_select_load (JitCtx *J, int pc) {
  (void)J; (void)pc;
  return JIT_ST_NONE;
}

#endif
