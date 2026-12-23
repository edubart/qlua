/*
** $Id: ljit_t2regs.h $
** Copy-and-patch JIT: the registers of tier 2 that are global variables
** (JIT_T2_I3, JIT_T2_I4 and JIT_SCRATCH of the backend's header)
** See Copyright Notice in lua.h
*/

/* (a file of its own for this line: GCC warns that calls destroy the scratch
   register, and has no option against that warning.  That no stencil uses it
   after a call is checked by ljitgen and testes-jit/scratchcheck.sh) */
#pragma GCC system_header

register lua_Integer gi3 __asm__(JIT_T2_I3);
register lua_Integer gi4 __asm__(JIT_T2_I4);
register lua_Integer gi5 __asm__(JIT_SCRATCH);
