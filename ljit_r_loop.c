/*
** $Id: ljit_r_loop.c $
** Copy-and-patch JIT: LOOP family selector and helpers (normal ABI)
** See Copyright Notice in lua.h
**
** Owns: FORPREP (TARGET = loop exit), FORLOOP (TARGET = back-edge,
** trap poll), TFORPREP (TARGET = the TFORCALL), TFORCALL (luaD_call via
** ccall), TFORLOOP (TARGET = back-edge).
*/

#define ljit_r_loop_c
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
int luaJ_select_loop (JitCtx *J, int pc) {
  (void)J; (void)pc;
  return JIT_ST_NONE;
}

#endif
