/*
** $Id: ljit_s_load.c $
** Copy-and-patch JIT: LOAD family stencils
** See Copyright Notice in lua.h
**
** Owns: LOADKX (AX), LFALSESKIP (SKIP), GETUPVAL, SETUPVAL
** (barrier), CLOSURE (objbarrier, checkGC with top=ra+1), CLOSE
** (re-executed), TBC, NOT, ERRNNIL, CONCAT (helper, top discipline).
** MOVE, LOADI, LOADF, LOADK, LOADFALSE, LOADTRUE and LOADNIL are already
** done (below).
** Every opcode without a stencil here compiles to the per-pc exit stub.
** Helpers and the selector live in ljit_r_load.c.  See the family
** author guide at the top of ljit_stencil.h.
*/

#define ljit_s_load_c

#include "ljit_stencil.h"


JIT_STENCIL(MOVE) {
  setobjs2s(L, JIT_RA, JIT_RB);
  JIT_NEXT();
}


JIT_STENCIL(LOADI) {
  setivalue(JIT_vRA, (lua_Integer)JIT_S32(SBX));
  JIT_NEXT();
}


JIT_STENCIL(LOADF) {
  setfltvalue(JIT_vRA, cast_num(JIT_S32(SBX)));
  JIT_NEXT();
}


JIT_STENCIL(LOADK) {
  setobj2s(L, JIT_RA, JIT_KBX);
  JIT_NEXT();
}


JIT_STENCIL(LOADFALSE) {
  setbfvalue(JIT_vRA);
  JIT_NEXT();
}


JIT_STENCIL(LOADTRUE) {
  setbtvalue(JIT_vRA);
  JIT_NEXT();
}


JIT_STENCIL(LOADNIL) {
  StkId ra = JIT_RA;
  uintptr_t b = JIT_U32(B);
  do {
    setnilvalue(s2v(ra++));
  } while (b--);
  JIT_NEXT();
}
