/*
** $Id: ljit_s_call.c $
** Copy-and-patch JIT: CALL family stencils
** See Copyright Notice in lua.h
**
** Owns: CALL (POST companion CALL__post, jitret), TAILCALL, RETURN, RETURN0,
** RETURN1, VARARGPREP, VARARG, GETVARG (5.5 vararg opcodes).  JMP and
** EXTRAARG stay with the core (ljit_s_core.c / ljit.c).
** Every opcode without a stencil here compiles to the per-pc exit stub.
** Helpers and the selector live in ljit_r_call.c.  See the family
** author guide at the top of ljit_stencil.h.
*/

#define ljit_s_call_c

#include "ljit_stencil.h"

