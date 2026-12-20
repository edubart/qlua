/*
** $Id: ljit_s_loop.c $
** Copy-and-patch JIT: LOOP family stencils
** See Copyright Notice in lua.h
**
** Owns: FORPREP (TARGET = loop exit), FORLOOP (TARGET = back-edge,
** trap poll), TFORPREP (TARGET = the TFORCALL), TFORCALL (luaD_call via
** ccall), TFORLOOP (TARGET = back-edge).
** Every opcode without a stencil here compiles to the per-pc exit stub.
** Helpers and the selector live in ljit_r_loop.c.  See the family
** author guide at the top of ljit_stencil.h.
*/

#define ljit_s_loop_c

#include "ljit_stencil.h"

