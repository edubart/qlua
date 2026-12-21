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
** -DJIT_ABL_NOMISC (type, select).
** At run time LUA_JIT_OFF=intr turns them off with the other intrinsics.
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


/* short-string constant K[idx] as a C string, or NULL */
static const char *kname (JitCtx *J, int idx) {
  const TValue *k = luaJ_k(J, idx);
  return ttisshrstring(k) ? getstr(tsvalue(k)) : NULL;
}


/*
** Name under which register 'a' was loaded before 'pc' (field key,
** global, upvalue or local name), or NULL.  Scans back a few
** instructions to the one that wrote 'a' (the arguments in between are
** written to registers above 'a').
*/
static const char *calleename (JitCtx *J, int pc, int a) {
  int i;
  for (i = pc - 1; i >= 0 && i >= pc - 8; i--) {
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
      case OP_SELF: case OP_GETFIELD: case OP_GETTABUP:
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
** Intrinsic variant for the OP_CALL at 'pc', or JIT_ST_NONE.
*/
int luaJ_select_intr (JitCtx *J, int pc) {
  Instruction i = luaJ_instr(J, pc);
  int b = GETARG_B(i), c = GETARG_C(i);
  const char *name;
  if (luaJ_isoff(J->L, JIT_OFF(INTR)) || c != 2)  /* one result only */
    return JIT_ST_NONE;
  name = calleename(J, pc, GETARG_A(i));
  if (name == NULL)
    return JIT_ST_NONE;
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
  else if (strcmp(name, "select") == 0) {
    if (b == 0) return JIT_ST_CALL__isel0;
    if (b >= 2) return JIT_ST_CALL__isel;
  }
#endif
  (void)b;
  return JIT_ST_NONE;
}

#endif
