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
** Ablation (compile time): -DJIT_ABL_NOSTRSUB (string.sub, string.char),
** -DJIT_ABL_NOMISC (type, select), -DJIT_ABL_NOMATH (the math library).
** At run time LUA_JIT_OFF=intr turns them all off, LUA_JIT_OFF=intr2
** string.byte only.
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
#include "lauxlib.h"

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
LUAJ_FUNC lua_CFunction luaJ_intr_cfn (int st);
LUAJ_HELPER TString *luaJ_h_intrstr (lua_State *L, const char *s, size_t l);
LUAJ_HELPER TString *luaJ_h_intrchar (lua_State *L, int c);
LUAJ_HELPER TString *luaJ_h_intrtype (lua_State *L, int t);
LUAJ_HELPER TString *luaJ_h_intrmtype (lua_State *L, int isint);

LUAI_DDEC(const luaL_Reg *const luaJ_mathlib;)  /* lmathlib.c's 'mathlib' */


/*
** Result string of an intrinsic (ljit_s_intr.c): the string that
** 'lua_pushlstring' would push, or NULL when its 'luaC_checkGC' would
** act (the intrinsic then takes the real call, which finds the short
** string interned and runs the GC step inside the C function's frame).
** 'l' <= LUAI_MAXSHORTLEN.  Can raise only memory errors.
*/
TString *luaJ_h_intrstr (lua_State *L, const char *s, size_t l) {
  TString *ts = luaS_newlstr(L, s, l);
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
** ("integer" or "float"); NULL when its GC check would act (see
** 'luaJ_h_intrstr').  luaS_newlstr, not the API string cache, which is
** keyed by the address of the library's own literal.
*/
TString *luaJ_h_intrmtype (lua_State *L, int isint) {
  TString *ts = isint ? luaS_newlstr(L, "integer", 7)
                      : luaS_newlstr(L, "float", 5);
#if defined(HARDMEMTESTS)
  if (gcrunning(G(L)) && !luaJ_mutated("t1.im.type.gc"))
    return NULL;  /* 'condchangemem' would run a full GC */
#endif
  if (G(L)->GCdebt <= 0 && !luaJ_mutated("t1.im.type.gc"))
    return NULL;
  return ts;
}


#if !defined(JIT_ABL_NOMATH)
/* the math builtins: library name, number of arguments, stencil */
static const struct { const char *name; int nargs; int st; } mathintr[] = {
  {"floor", 1, JIT_ST_CALL__mfloor}, {"ceil", 1, JIT_ST_CALL__mceil},
  {"abs", 1, JIT_ST_CALL__mabs}, {"sqrt", 1, JIT_ST_CALL__msqrt},
  {"tointeger", 1, JIT_ST_CALL__mtoint}, {"type", 1, JIT_ST_CALL__itype},
  {"sin", 1, JIT_ST_CALL__msin}, {"cos", 1, JIT_ST_CALL__mcos},
  {"tan", 1, JIT_ST_CALL__mtan}, {"asin", 1, JIT_ST_CALL__masin},
  {"acos", 1, JIT_ST_CALL__macos}, {"atan", 1, JIT_ST_CALL__matan},
  {"exp", 1, JIT_ST_CALL__mexp}, {"log", 1, JIT_ST_CALL__mlog},
  {"min", 2, JIT_ST_CALL__mmin}, {"max", 2, JIT_ST_CALL__mmax},
  {"fmod", 2, JIT_ST_CALL__mfmod}, {"ult", 2, JIT_ST_CALL__mult},
};
#define NMATHINTR	(int)(sizeof(mathintr) / sizeof(mathintr[0]))


/* the C function registered as math.'name' (NULL if none) */
static lua_CFunction mathfn (const char *name) {
  const luaL_Reg *r;
  for (r = luaJ_mathlib; r->name != NULL; r++)
    if (r->func != NULL && strcmp(r->name, name) == 0)
      return r->func;
  return NULL;
}
#endif


/*
** Value of hole CFN in stencil 'st': the library function a math builtin
** computes, or NULL (no stencil with the hole is selected then).
*/
lua_CFunction luaJ_intr_cfn (int st) {
#if !defined(JIT_ABL_NOMATH)
  int k;
  for (k = 0; k < NMATHINTR; k++)
    if (mathintr[k].st == st)
      return mathfn(mathintr[k].name);
#endif
  (void)st;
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


/*
** A CALL with one argument and one result (B == 2, C == 2) whose callee
** name is no builtin's (or unknown: 't[i](x)') and that is not a method:
** CALL__intr1 (ljit_s_call.c), the plain CALL plus math.floor, math.sqrt
** and math.abs recognized by identity at run time ('local f =
** math.floor'), or JIT_ST_NONE.
*/
static int intr1 (int b, int c, int self) {
#if !defined(JIT_ABL_NOMATH)
  if (b == 2 && c == 2 && !self)
    return JIT_ST_CALL__intr1;
#endif
  (void)b; (void)c; (void)self;
  return JIT_ST_NONE;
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
  if (luaJ_isoff(J->L, JIT_OFF(INTR)) || (c != 2 && c != 0))
    return JIT_ST_NONE;
  name = calleename(J, pc, GETARG_A(i), &self);
  if (name == NULL)
    return intr1(b, c, self);
#if !defined(JIT_ABL_NOMATH)
  if (!self) {  /* (no method is a math function) */
    int k;
    for (k = 0; k < NMATHINTR; k++) {
      if (b == mathintr[k].nargs + 1 && strcmp(name, mathintr[k].name) == 0 &&
          mathfn(name) != NULL)
        return mathintr[k].st;
    }
  }
#endif
  if (strcmp(name, "byte") == 0 && b == 3 && !multi &&
      !luaJ_isoff(J->L, JIT_OFF(INTR2)))
    return JIT_ST_CALL__ibyte;
#if !defined(JIT_ABL_NOSTRSUB)
  if (strcmp(name, "sub") == 0) {
    if (b == 3) return JIT_ST_CALL__isub2;
    if (b == 4) return JIT_ST_CALL__isub3;
  }
  else if (strcmp(name, "char") == 0 && b == 2)
    return JIT_ST_CALL__ichar;
#endif
#if !defined(JIT_ABL_NOMISC)
  if (strcmp(name, "type") == 0 && b == 2)
    return JIT_ST_CALL__itype;
  else if (strcmp(name, "select") == 0 && !multi) {
    if (b == 0) return JIT_ST_CALL__isel0;
    if (b >= 2) return JIT_ST_CALL__isel;
  }
#endif
  return intr1(b, c, self);
}

#endif
