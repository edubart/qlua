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


/* 'ts', or NULL if 'luaC_checkGC' would act */
static TString *ifnotdue (lua_State *L, TString *ts, int mutated) {
#if defined(HARDMEMTESTS)
  if (gcrunning(G(L)) && !mutated)
    return NULL;  /* 'condchangemem' would run a full GC */
#endif
  return (G(L)->GCdebt <= 0 && !mutated) ? NULL : ts;
}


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
  return ifnotdue(L, ts, luaJ_mutated("t1.intrs.gc"));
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
  return ifnotdue(L, luaS_new(L, ttypename(t)), luaJ_mutated("t1.intrs.type.gc"));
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


/* strings that builtins look for: the names of types, ... */
static const char *name (int nm) {
  return nm < LUA_NUMTYPES ? ttypename(nm) : nm == NM_INTEGER ? "integer" :
         nm == NM_FLOAT ? "float" : nm == NM_META ? "__metatable" : "__tostring";
}

/* their hashes (those of short and long strings are the same function) */
void luaJ_inithashes (lua_State *L, unsigned *hash) {
  int nm;
  for (nm = 0; nm <= NM_TOSTRING; nm++) {
    TString s;
    memset(&s, 0, sizeof(s));
    s.tt = LUA_VLNGSTR; s.shrlen = LSTRREG;
    s.contents = (char *)(size_t)name(nm);
    s.u.lnglen = strlen(name(nm));
    s.hash = G(L)->seed;
    hash[nm] = luaS_hashlongstr(&s);
  }
}

/* the string if there is one, found as 'internshrstr' (lstring.c) does, or NULL
   (or a dead one).  It allocates nothing, so no collection falls due here */
TString *luaJ_h_findname (lua_State *L, int nm) {
  global_State *g = G(L);
  unsigned h = ((JitHint *)(void *)g->jit)->hash[nm];
  TString *ts = g->strt.hash[lmod(h, g->strt.size)];
  while (ts != NULL && (ts->hash != h || strcmp(getshrstr(ts), name(nm)) != 0 ||
                        (size_t)ts->shrlen != strlen(name(nm))))
    ts = ts->u.hnext;
  return (ts == NULL || isdead(g, ts)) ? NULL : ts;
}


/* builtins with hole CFN: library ('luaJ_libfn'; functions of 's' can be
   methods), name, number of arguments, C of the CALL (0: 2 or 0), stencil.
   (Others are compiled in regions only: ljit_r_tr.c) */
static const struct { char lib; const char *name; int n, c, st; } cfnintr[] = {
  {'m', "floor", 1, 0, JIT_ST_CALL__mfloor}, {'m', "ceil", 1, 0, JIT_ST_CALL__mceil},
  {'m', "abs", 1, 0, JIT_ST_CALL__mabs}, {'m', "sqrt", 1, 0, JIT_ST_CALL__msqrt},
  {'m', "type", 1, 0, JIT_ST_CALL__itype}, {'m', "sin", 1, 0, JIT_ST_CALL__msin},
  {'m', "cos", 1, 0, JIT_ST_CALL__mcos}, {'m', "tan", 1, 0, JIT_ST_CALL__mtan},
  {'m', "asin", 1, 0, JIT_ST_CALL__masin}, {'m', "acos", 1, 0, JIT_ST_CALL__macos},
  {'m', "atan", 1, 0, JIT_ST_CALL__matan}, {'m', "exp", 1, 0, JIT_ST_CALL__mexp},
  {'m', "log", 1, 0, JIT_ST_CALL__mlog}, {'m', "deg", 1, 0, JIT_ST_CALL__mdeg},
  {'m', "rad", 1, 0, JIT_ST_CALL__mrad}, {'m', "ult", 2, 0, JIT_ST_CALL__ult},
  {'m', "fmod", 2, 0, JIT_ST_CALL__fmod},
  {'m', "tointeger", 1, 0, JIT_ST_CALL__tointeger},
#if !defined(LUA_RAND32)  /* (its state is another one then) */
  {'r', "random", 0, 0, JIT_ST_CALL__random0},
  {'r', "random", 1, 0, JIT_ST_CALL__random1},
  {'r', "random", 2, 0, JIT_ST_CALL__random2},
#endif
  {'b', "tonumber", 1, 0, JIT_ST_CALL__tonumber},
  {'b', "getmetatable", 1, 0, JIT_ST_CALL__getmt},
  {'b', "rawlen", 1, 0, JIT_ST_CALL__rawlen},
  {'b', "rawequal", 2, 0, JIT_ST_CALL__rawequal},
  {'b', "rawget", 2, 0, JIT_ST_CALL__rawget}, {'b', "next", 1, 2, JIT_ST_CALL__next1},
  {'b', "rawset", 3, 0, JIT_ST_CALL__rawset},
  {'b', "rawset", 3, 1, JIT_ST_CALL__rawset0},
  {'s', "len", 1, 0, JIT_ST_CALL__len}, {'s', "byte", 1, 2, JIT_ST_CALL__byte1},
  {'t', "unpack", 1, 3, JIT_ST_CALL__unpack1},
  {'t', "unpack", 3, 3, JIT_ST_CALL__unpack3},
  {'t', "insert", 2, 1, JIT_ST_CALL__tinsert},
  {'t', "remove", 1, 0, JIT_ST_CALL__tremove},
  {'t', "remove", 1, 1, JIT_ST_CALL__tremove0},
};
#define NCFNINTR	(int)(sizeof(cfnintr) / sizeof(cfnintr[0]))


/*
** Value of hole CFN in stencil 'st': the library function that it computes, or
** NULL (no stencil with the hole is selected then).
*/
lua_CFunction luaJ_intr_cfn (int st) {
  int k;
  for (k = 0; k < NCFNINTR; k++)
    if (cfnintr[k].st == st)
      return luaJ_libfn(cfnintr[k].lib, cfnintr[k].name);
  return NULL;
}

/* does row 'k' fit the CALL or TAILCALL 'i'? */
static int fits (int k, Instruction i) {
  int c = GETARG_C(i);
  return GETARG_B(i) == cfnintr[k].n + 1 &&
         (GET_OPCODE(i) == OP_TAILCALL ? cfnintr[k].c == 0 :
          cfnintr[k].c == 3 ? 1 : cfnintr[k].c ? c == cfnintr[k].c : (c == 2 || c == 0));
}

/* the stencil with hole CFN for a call 'i' of 'cf', or JIT_ST_NONE */
int luaJ_intr_of (lua_CFunction cf, Instruction i) {
  int k;
  for (k = 0; k < NCFNINTR; k++)
    if (fits(k, i) && luaJ_libfn(cfnintr[k].lib, cfnintr[k].name) == cf)
      return cfnintr[k].st;
  return JIT_ST_NONE;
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
static int same (const char *name, const char *e) {
  return strcmp(name, e) == 0;
}


/*
** Intrinsic variant for the OP_CALL at 'pc', or JIT_ST_NONE.
*/
int luaJ_select_intr (JitCtx *J, int pc) {
  Instruction i = luaJ_instr(J, pc);
  int b = GETARG_B(i), c = GETARG_C(i);
  int k, self;
  const char *name;
  /* one result (C == 2), or all results (C == 0) of a function that
     always returns exactly one value: the same, L->top = R[A] + 1 as
     luaD_poscall leaves it (not string.byte, select and next, which can
     return none or two) */
  name = calleename(J, pc, GETARG_A(i), &self);
  if (name == NULL)
    return JIT_ST_NONE;
  for (k = 0; k < NCFNINTR; k++)
    if (fits(k, i) && (!self || cfnintr[k].lib == 's') &&
        (cfnintr[k].lib == 't' ? endsin : same)(name, cfnintr[k].name))
      return cfnintr[k].st;
  if (c == 1 || c > 2)
    return JIT_ST_NONE;
  if (strcmp(name, "byte") == 0 && b == 3 && c == 2)
    return JIT_ST_CALL__ibyte;
  if (strcmp(name, "sub") == 0) {
    if (b == 3) return JIT_ST_CALL__isub2;
    if (b == 4) return JIT_ST_CALL__isub3;
  }
  else if (strcmp(name, "char") == 0 && b == 2)
    return JIT_ST_CALL__ichar;
  if (strcmp(name, "select") == 0 && c == 2) {
    if (b == 0) return JIT_ST_CALL__isel0;
    if (b >= 2) return JIT_ST_CALL__isel;
  }
  return JIT_ST_NONE;
}

#endif
