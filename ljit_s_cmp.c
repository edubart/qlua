/*
** $Id: ljit_s_cmp.c $
** Copy-and-patch JIT: CMP family stencils
** See Copyright Notice in lua.h
**
** Owns: EQ, LT, LE, EQK, EQI, LTI, LEI, GTI, GEI, TEST, TESTSET.
** Each consumes the following JMP: SKIP = pc+2, TARGET = the JMP's
** target, CONT = pc+1 (the JMP's standalone out-of-line stencil); use
** variants __k0/__k1 so that the fall-through is always SKIP.
** Every opcode without a stencil here compiles to the per-pc exit stub.
** Helpers and the selector live in ljit_r_cmp.c.  See the family
** author guide at the top of ljit_stencil.h.
*/

#define ljit_s_cmp_c

#include "ljit_stencil.h"

