/*
** $Id: ljit_r_loop.c $
** Copy-and-patch JIT: LOOP family selector and helpers (normal ABI)
** See Copyright Notice in lua.h
**
** Owns: FORPREP (TARGET = loop exit), FORLOOP (TARGET = back-edge,
** trap poll), TFORPREP (TARGET = the TFORCALL), TFORCALL (luaD_call via
** ccall), TFORLOOP (TARGET = back-edge).
*/

#define ljit_r_loop_c
#define LUA_CORE

#include "lprefix.h"

#include "lua.h"

#include "ljit.h"

#if defined(LUA_USE_JIT)

#include "ldebug.h"
#include "lobject.h"
#include "lstate.h"
#include "lvm.h"

#include "ljit_emit.h"
#include "ljit_stencils.h"


LUAJ_HELPER int luaJ_h_forprep (lua_State *L, StkId ra) LUAJ_COLD;


/* 'forlimit' of lvm.c (static there) */
static int forlimit (lua_State *L, lua_Integer init, const TValue *lim,
                                   lua_Integer *p, lua_Integer step) {
  if (!luaV_tointeger(lim, p, (step < 0 ? F2Iceil : F2Ifloor))) {
    /* not coercible to in integer */
    lua_Number flim;  /* try to convert to float */
    if (!tonumber(lim, &flim)) /* cannot convert to float? */
      luaG_forerror(L, lim, "limit");
    /* else 'flim' is a float out of integer bounds */
    if (luai_numlt(0, flim)) {  /* if it is positive, it is too large */
      if (step < 0) return 1;  /* initial value must be less than it */
      *p = LUA_MAXINTEGER;  /* truncate */
    }
    else if (luai_numgt(0, flim)) {  /* if it is negative, it is too small */
      if (step > 0) return 1;  /* initial value must be greater than it */
      *p = LUA_MININTEGER;  /* truncate */
    }
    else return 1;  /* limit is NaN (neither 0 nor positive nor negative) */
  }
  return (step > 0 ? init > *p : init < *p);  /* not to run? */
}


/*
** 'forprep' of lvm.c (static there), the slow path of the FORPREP
** stencil, called after 'savestate'.  Return true to skip the loop.
** Raises errors only; never moves the stack.
*/
int luaJ_h_forprep (lua_State *L, StkId ra) {
  TValue *pinit = s2v(ra);
  TValue *plimit = s2v(ra + 1);
  TValue *pstep = s2v(ra + 2);
  if (ttisinteger(pinit) && ttisinteger(pstep)) { /* integer loop? */
    lua_Integer init = ivalue(pinit);
    lua_Integer step = ivalue(pstep);
    lua_Integer limit;
    if (step == 0)
      luaG_runerror(L, "'for' step is zero");
    if (forlimit(L, init, plimit, &limit, step))
      return 1;  /* skip the loop */
    else {  /* prepare loop counter */
      lua_Unsigned count;
      if (step > 0) {  /* ascending loop? */
        count = l_castS2U(limit) - l_castS2U(init);
        if (step != 1)  /* avoid division in the too common case */
          count /= l_castS2U(step);
      }
      else {  /* step < 0; descending loop */
        count = l_castS2U(init) - l_castS2U(limit);
        /* 'step+1' avoids negating 'mininteger' */
        count /= l_castS2U(-(step + 1)) + 1u;
      }
      /* use 'chgivalue' for places that for sure had integers */
      chgivalue(s2v(ra), l_castU2S(count));  /* change init to count */
      setivalue(s2v(ra + 1), step);  /* change limit to step */
      chgivalue(s2v(ra + 2), init);  /* change step to init */
    }
  }
  else {  /* try making all values floats */
    lua_Number init; lua_Number limit; lua_Number step;
    if (l_unlikely(!tonumber(plimit, &limit)))
      luaG_forerror(L, plimit, "limit");
    if (l_unlikely(!tonumber(pstep, &step)))
      luaG_forerror(L, pstep, "step");
    if (l_unlikely(!tonumber(pinit, &init)))
      luaG_forerror(L, pinit, "initial value");
    if (step == 0)
      luaG_runerror(L, "'for' step is zero");
    if (!(luai_numge(0, step) ? luai_numge(init, limit)
                              : luai_numge(limit, init)))
      return 1;  /* skip the loop */
    else {
      /* make sure all values are floats */
      setfltvalue(s2v(ra), limit);
      setfltvalue(s2v(ra + 1), step);
      setfltvalue(s2v(ra + 2), init);  /* control variable */
    }
  }
  return 0;
}


/*
** Stencil for the instruction at 'pc' (an opcode this family owns), or
** JIT_ST_NONE for the default 'jit_st_<OPNAME>' (or the exit stub).
*/
int luaJ_select_loop (JitCtx *J, int pc) {
  (void)J; (void)pc;
  return JIT_ST_NONE;
}

#endif
