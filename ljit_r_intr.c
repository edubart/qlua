/*
** $Id: ljit_r_intr.c $
** Copy-and-patch JIT: selector of the library intrinsics (ljit_s_intr.c)
** See Copyright Notice in lua.h
**
** 'luaJ_select_intr' is called by 'luaJ_select_call' for every OP_CALL.
** It picks an intrinsic variant when the callee register was loaded
** under the library function's name ('s:sub(...)', 'string.sub(...)',
** a local or upvalue named 'sub').  That is a choice of layout only:
** every variant checks the identity of the function it is given and
** takes the real call for anything else.
**
** The math builtins find the identity of their C function by name in
** lmathlib.c's registration array 'mathlib' (exported as the pointer
** 'luaJ_mathlib'), at compile time ('luaJ_intr_cfn', the value of hole
** CFN): the function the library registers, whether or not luaopen_math
** ran and whatever the program did with the 'math' table since.
*/

#define ljit_r_intr_c
#define LUA_CORE

#include "lprefix.h"

#include <string.h>

#include "lua.h"

#include "ljit.h"

#if defined(LUA_USE_JIT)

#include "lfunc.h"
#include "lgc.h"
#include "lobject.h"
#include "lopcodes.h"
#include "lstate.h"
#include "lstring.h"
#include "ltm.h"

#include "ljit_emit.h"
#include "ljit_stencils.h"


LUAJ_FUNC int luaJ_select_intr (JitCtx *J, int pc);
LUAJ_HELPER TString *luaJ_h_intrstr (lua_State *L, const char *s, size_t l);
LUAJ_HELPER TString *luaJ_h_intrchar (lua_State *L, int c);
LUAJ_HELPER TString *luaJ_h_intrtype (lua_State *L, int t);
LUAJ_HELPER TString *luaJ_h_intrmtype (lua_State *L, int isint);


/*
** Result string of an intrinsic (ljit_s_intr.c): the string that
** 'lua_pushlstring' would push, or NULL when its 'luaC_checkGC' would
** act (the intrinsic then takes the real call, which finds the short
** string interned and runs the GC step inside the C function's frame).
** 'l' <= LUAI_MAXSHORTLEN.  Can raise only memory errors.
*/
TString *luaJ_h_intrstr (lua_State *L, const char *s, size_t l) {
  TString *ts = (l == 1) ? luaS_newlstr(L, s, 1)  /* (compiled for it alone) */
                         : luaS_newlstr(L, s, l);
#if defined(HARDMEMTESTS)
  if (gcrunning(G(L)) && !luaJ_mutated("t1.intrs.gc"))
    return NULL;  /* 'condchangemem' would run a full GC */
#endif
  if (G(L)->GCdebt <= 0 && !luaJ_mutated("t1.intrs.gc"))
    return NULL;
  return ts;
}


/* 'string.char(c)' result, 0 <= c <= UCHAR_MAX (see 'luaJ_h_intrstr') */
TString *luaJ_h_intrchar (lua_State *L, int c) {
  char ch = cast_char(cast_uchar(c));
  return luaJ_h_intrstr(L, &ch, 1);
}


/*
** 'type(v)' result for type tag 't': 'lua_pushstring(L, lua_typename(L,
** t))', through the API string cache as there; NULL when its GC check
** would act (see 'luaJ_h_intrstr': the real call then finds the string
** in the cache).
*/
TString *luaJ_h_intrtype (lua_State *L, int t) {
  TString *ts = luaS_new(L, ttypename(t));
#if defined(HARDMEMTESTS)
  if (gcrunning(G(L)) && !luaJ_mutated("t1.intrs.type.gc"))
    return NULL;  /* 'condchangemem' would run a full GC */
#endif
  if (G(L)->GCdebt <= 0 && !luaJ_mutated("t1.intrs.type.gc"))
    return NULL;
  return ts;
}


/*
** 'math.type(x)' result for a number: the string 'lua_pushstring' pushes
** ("integer" or "float").  luaS_newlstr, not the API string cache, which is
** keyed by the address of the library's own literal.
*/
TString *luaJ_h_intrmtype (lua_State *L, int isint) {
  return isint ? luaJ_h_intrstr(L, "integer", 7)
               : luaJ_h_intrstr(L, "float", 5);
}


/* the math builtins, all of one argument: library name, stencil.  (Others are
   compiled in regions only: ljit_r_tr.c) */
static const struct { const char *name; int st; } mathintr[] = {
  {"floor", JIT_ST_CALL__mfloor}, {"ceil", JIT_ST_CALL__mceil},
  {"abs", JIT_ST_CALL__mabs}, {"sqrt", JIT_ST_CALL__msqrt},
  {"type", JIT_ST_CALL__itype},
  {"sin", JIT_ST_CALL__msin}, {"cos", JIT_ST_CALL__mcos},
  {"asin", JIT_ST_CALL__masin}, {"atan", JIT_ST_CALL__matan},
  {"exp", JIT_ST_CALL__mexp}, {"log", JIT_ST_CALL__mlog},
};
#define NMATHINTR	(int)(sizeof(mathintr) / sizeof(mathintr[0]))


/*
** Value of hole CFN in stencil 'st': the library function a math builtin
** computes, or NULL (no stencil with the hole is selected then).
*/
lua_CFunction luaJ_intr_cfn (int st) {
  int k;
  for (k = 0; k < NMATHINTR; k++)
    if (mathintr[k].st == st)
      return luaJ_libfn('m', mathintr[k].name);
  if (st == JIT_ST_CALL__tinsert) return luaJ_libfn('t', "insert");
  if (st == JIT_ST_CALL__tremove || st == JIT_ST_CALL__tremove0)
    return luaJ_libfn('t', "remove");
  return NULL;
}


/* short-string constant K[idx] as a C string, or NULL */
static const char *kname (JitCtx *J, int idx) {
  const TValue *k = luaJ_k(J, idx);
  return ttisshrstring(k) ? getstr(tsvalue(k)) : NULL;
}


/*
** Name under which register 'a' was loaded before 'pc' (field key,
** global, upvalue or local name), or NULL.  Scans back (at most 32
** instructions, not across a branch) to the one that wrote 'a' (the
** arguments in between are written to registers above 'a'; an argument
** like 'f(x) * g(y) / k' takes about a dozen instructions).
*/
static const char *calleename (JitCtx *J, int pc, int a, int *self) {
  int i;
  *self = 0;
  for (i = pc - 1; i >= 0 && i >= pc - 32; i--) {
    Instruction ins = luaJ_instr(J, i);
    OpCode op = GET_OPCODE(ins);
    if (testTMode(op) || op == OP_JMP)
      return NULL;  /* a branch: the scan would cross a join */
    if (GETARG_A(ins) != a) {
      if (op == OP_SELF && GETARG_A(ins) + 1 == a)
        return NULL;
      continue;
    }
    switch (op) {
      case OP_SELF:
        *self = 1;
        return kname(J, GETARG_C(ins));
      case OP_GETFIELD: case OP_GETTABUP:
        return kname(J, GETARG_C(ins));
      case OP_GETUPVAL: {
        TString *n = J->p->upvalues[GETARG_B(ins)].name;
        return (n != NULL) ? getstr(n) : NULL;
      }
      case OP_MOVE:
        return luaF_getlocalname(J->p, GETARG_B(ins) + 1, i);
      default:
        return NULL;
    }
  }
  return NULL;
}


/* is 'name' of a function (often 'tinsert' and the like) with the end 'e'? */
static int endsin (const char *name, const char *e) {
  size_t l = strlen(name), m = strlen(e);
  return l >= m && strcmp(name + l - m, e) == 0;
}


/*
** Intrinsic variant for the OP_CALL at 'pc', or JIT_ST_NONE.
*/
int luaJ_select_intr (JitCtx *J, int pc) {
  Instruction i = luaJ_instr(J, pc);
  int b = GETARG_B(i), c = GETARG_C(i);
  int self, multi = (c == 0);
  const char *name;
  /* one result (C == 2), or all results (C == 0) of a function that
     always returns exactly one value: the same, L->top = R[A] + 1 as
     luaD_poscall leaves it (not string.byte and select, which can
     return none) */
  if (c > 2 || (c == 1 && b != 2 && b != 3))
    return JIT_ST_NONE;
  name = calleename(J, pc, GETARG_A(i), &self);
  if (name == NULL)
    return JIT_ST_NONE;
  if (!self && b == 2 && endsin(name, "remove"))
    return (c == 1) ? JIT_ST_CALL__tremove0 : JIT_ST_CALL__tremove;
  if (c == 1)
    return (!self && b == 3 && endsin(name, "insert")) ? JIT_ST_CALL__tinsert
                                                       : JIT_ST_NONE;
  if (!self && b == 2) {  /* (no method is a math function) */
    int k;
    for (k = 0; k < NMATHINTR; k++)
      if (strcmp(name, mathintr[k].name) == 0) return mathintr[k].st;
  }
  if (strcmp(name, "byte") == 0 && b == 3 && !multi)
    return JIT_ST_CALL__ibyte;
  if (strcmp(name, "sub") == 0) {
    if (b == 3) return JIT_ST_CALL__isub2;
    if (b == 4) return JIT_ST_CALL__isub3;
  }
  else if (strcmp(name, "char") == 0 && b == 2)
    return JIT_ST_CALL__ichar;
  if (strcmp(name, "type") == 0 && b == 2)
    return JIT_ST_CALL__itype;
  else if (strcmp(name, "select") == 0 && !multi) {
    if (b == 0) return JIT_ST_CALL__isel0;
    if (b >= 2) return JIT_ST_CALL__isel;
  }
  return JIT_ST_NONE;
}

#endif
