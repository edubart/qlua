/*
** $Id: ljit_s_arith.c $
** Copy-and-patch JIT: ARITH family stencils
** See Copyright Notice in lua.h
**
** Owns: ADD, SUB, MUL, MOD, POW, DIV, IDIV, BAND, BOR, BXOR, SHL,
** SHR; ADDI, SHLI, SHRI; ADDK, SUBK, MULK, MODK, POWK, DIVK, IDIVK, BANDK,
** BORK, BXORK (variants by K type); MMBIN, MMBINI, MMBINK (out of line,
** savedpc = PC1 of the MMBIN); UNM, BNOT.  Emitter rule for the binary
** ops followed by MMBIN*: CONT = SKIP = pc+2 (fast path), TARGET = pc+1
** (the out-of-line MMBIN* stencil, slow path).
** Every opcode without a stencil here compiles to the per-pc exit stub.
** Helpers and the selector live in ljit_r_arith.c.  See the family
** author guide at the top of ljit_stencil.h.
*/

#define ljit_s_arith_c

#include "ljit_stencil.h"

