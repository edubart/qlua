/*
** $Id: ljit_s_table.c $
** Copy-and-patch JIT: TABLE family stencils
** See Copyright Notice in lua.h
**
** Owns: GETTABUP, GETTABLE, GETI, GETFIELD, SETTABUP, SETTABLE,
** SETI, SETFIELD, SELF, LEN, NEWTABLE (EXTRAARG: CONT = pc+2), SETLIST
** (EXTRAARG when k: CONT = pc+2; vB=0 reads L->top).
** Every opcode without a stencil here compiles to the per-pc exit stub.
** Helpers and the selector live in ljit_r_table.c.  See the family
** author guide at the top of ljit_stencil.h.
*/

#define ljit_s_table_c

#include "ljit_stencil.h"

