/*
** $Id: ljit_r_vstr.h $
** The value compiler (ljit_r_val.h includes it): library functions
** See Copyright Notice in lua.h
**
** One table says all about them.  A row is a function with arguments of some
** types; it gives one value, by a stencil or by a C function of floats, and has no
** other effect.  To add one: a row, and its stencil.
*/

/* log(x, b), as lmathlib.c computes it */
static lua_Number flogb (lua_Number x, lua_Number b) {
  return b == 2 ? l_mathop(log2)(x) : b == 10 ? l_mathop(log10)(x) :
         l_mathop(log)(x) / l_mathop(log)(b);
}

/* (as lmathlib.c has it: GCC's own code gives other NaNs than the C library) */
static lua_Number ffmod (lua_Number x, lua_Number y) { return l_mathop(fmod)(x, y); }

/* 'args': the type of each: i, f; n: any number, made a float.  'res': of the
   result.  'how' it is made:
   =  it is the argument
   d  stencil 'st'_<d>, of register d, to there
   b  'st'_<d>_<b>, of d and register b, to d (floats: in F7); the first two
      arguments, the result and the third, and so on
   r  the same of two integers, in this order; the second is neither 0 nor -1
   7  'st'_<d>_7, of F7, to d; it may refuse
   *  the argument times 'x'
   c  the C function 'f' of floats (x: it is ffmod)
   m  x % y of floats (which 'f' computes if it has to) */
typedef struct VLib {
  char lib; const char *name, *args; char res, how; const char *st; FltFn f;
  lua_Number x;
} VLib;
static const VLib vlib[] = {
  {0, "", "ff", 'f', 'm', NULL, FN(luaJ_h_nummod), 0},
  {0, "", "ff", 'f', 'c', NULL, FN(fpow), 0},
#define VL_NAMED	2	/* from here on they have names */
  {'m', "floor", "i", 'i', '=', NULL, NULL, 0},
  {'m', "floor", "f", 'i', '7', "t2_ffloor", NULL, 0},
  {'m', "ceil", "i", 'i', '=', NULL, NULL, 0},
  {'m', "ceil", "f", 'i', '7', "t2_fceil", NULL, 0},
  {'m', "abs", "i", 'i', 'd', "t2_iabs", NULL, 0},
  {'m', "abs", "f", 'f', 'd', "t2_fabs", NULL, 0},
  {'m', "sqrt", "n", 'f', 'd', "t2_fsqrt", NULL, 0},
  {'m', "min", "ii", 'i', 'b', "t2_imin", NULL, 0},
  {'m', "min", "ff", 'f', 'b', "t2_fmin", NULL, 0},
  {'m', "max", "ii", 'i', 'b', "t2_imax", NULL, 0},
  {'m', "max", "ff", 'f', 'b', "t2_fmax", NULL, 0},
  {'m', "tointeger", "i", 'i', '=', NULL, NULL, 0},
  {'b', "tonumber", "i", 'i', '=', NULL, NULL, 0},
  {'b', "tonumber", "f", 'f', '=', NULL, NULL, 0},
  {'m', "deg", "n", 'f', '*', NULL, NULL, 180.0 / MATH_PI},
  {'m', "rad", "n", 'f', '*', NULL, NULL, MATH_PI / 180.0},
  {'m', "exp", "n", 'f', 'c', NULL, FN(exp), 0},
  {'m', "log", "n", 'f', 'c', NULL, FN(log), 0},
  {'m', "log", "nn", 'f', 'c', NULL, FN(flogb), 0},
  {'m', "sin", "n", 'f', 'c', NULL, FN(sin), 0},
  {'m', "cos", "n", 'f', 'c', NULL, FN(cos), 0},
  {'m', "tan", "n", 'f', 'c', NULL, FN(tan), 0},
  {'m', "asin", "n", 'f', 'c', NULL, FN(asin), 0},
  {'m', "acos", "n", 'f', 'c', NULL, FN(acos), 0},
  {'m', "atan", "n", 'f', 'c', NULL, FN(fatan), 0},
  {'m', "atan", "nn", 'f', 'c', NULL, FN(atan2), 0},
  {'m', "fmod", "ii", 'i', 'r', "t2_irem", NULL, 0},
  {'m', "fmod", "nn", 'f', 'c', NULL, FN(ffmod), 1},
};
#define NVLIB	((int)(sizeof(vlib) / sizeof(vlib[0])))

static int vletter (int ty) { return ty == TY_INT ? 'i' : ty == TY_FLT ? 'f' : '?'; }

/* does row 'k' take these arguments? */
static int vfits (const VC *V, int k, const VR *arg, int n) {
  const char *t = vlib[k].args;
  int j;
  for (j = 0; j < n; j++) {
    int c = vletter(VI(arg[j])->ty);
    if (*t != c && !(*t == 'n' && c != '?')) return 0;
    if (t[1] != '\0') t++;
    else if (j < n - 1 && vlib[k].how != 'b') return 0;  /* (too many) */
  }
  return t[1] == '\0';
}

/* row 'k' of these arguments */
static VR vlibval (VC *V, int k, const VR *arg, int n) {
  const VLib *f = &vlib[k];
  int ty = f->res == 'i' ? TY_INT : TY_FLT, j;
  int flt = f->args[0] == 'n';
  VR x = arg[0];
  if (f->how == '=') return x;
  if (flt) x = vtoflt(V, x);
  if (f->how == '*') return varith(V, VO_MUL, x, vkflt(V, f->x));
  if (n == 1) return vemit(V, f->how == '7' ? VO_LIBX : VO_LIB, ty, x, 0, 0, k, 0, -1);
  if (f->how == 'r') {
    if (ISK(arg[1]) && l_castS2U(KINT(arg[1])) + 1u <= 1u) {
      V->R->why = "v:divisor"; return 1;
    }
    if (!ISK(arg[1])) vemit(V, VO_NZ, 0, arg[1], 0, 0, 0, 0, -1);
  }
  for (j = 1; j < n; j++)
    x = PURE(VO_LIB, ty, x, flt ? vtoflt(V, arg[j]) : arg[j], k);
  return x;
}

/* math.random, the closure 'fn', of 'n' integers */
static VR vrandom (VC *V, VR fn, const VR *arg, int n) {
  VR f = PURE(VO_PTR, TY_TAB, fn, 0, (int)offsetof(CClosure, f)), st, lo, up;
  vemit(V, VO_IS, 0, f, vkbits(V, TY_TAB, ADDR(luaJ_libfn('r', ""))), 0, 0, 0, -1);
  V->floor = V->at;
  st = PURE(VO_PTR, TY_TAB, fn, 0, (int)offsetof(CClosure, upvalue));
  V->floor = 0;
  if (n == 0) return veffect(V, VO_RAND, TY_FLT, st, 0, 0, 0);
  lo = n == 1 ? vkint(V, 1) : arg[0]; up = arg[n - 1];
  if (VI(lo)->ty != TY_INT || VI(up)->ty != TY_INT || n > 2 ||
      (ISK(lo) && ISK(up) && KINT(lo) > KINT(up))) {  /* (0 has a sense, too) */
    V->R->why = "v:random"; return 1;
  }
  if (!ISK(lo) || !ISK(up)) vemit(V, VO_GE, 0, up, lo, 0, 0, 0, -1);
  return viarith(V, VO_ADD,
                 veffect(V, VO_RAND, TY_INT, st, viarith(V, VO_SUB, up, lo), 0, 0), lo);
}

/* the call at 'pc' */
static int vcall (VC *V, int pc) {
  TR *R = V->R;
  Instruction i = R->code[pc];
  int a = GETARG_A(i), n = vargend(R, pc) - a - 1, c = GETARG_C(i), k, j;
  VR fn = RD(a), arg[8];
  if (R->why) return 0;
  if (VI(fn)->ty != TY_CFN && VI(fn)->ty != TY_CCL) return fail(R, "v:function");
  if (n < (VI(fn)->ty == TY_CFN) || n > 8 || c > 2) return fail(R, "v:arguments");
  for (j = 0; j < n; j++) arg[j] = RD(a + 1 + j);
  if (R->why) return 0;
  if (VI(fn)->ty == TY_CCL) {
    vemit(V, VO_ROOM, 0, 0, 0, 0, V->calltop, 0, -1);
    fn = vrandom(V, fn, arg, n);
    if (c != 1) V->st.s[a] = fn;
    return R->why == NULL;
  }
  for (k = VL_NAMED; k < NVLIB; k++)
    if (vfits(V, k, arg, n) && (uint64_t)KINT(fn) ==
        ADDR(luaJ_libfn(vlib[k].lib, vlib[k].name))) break;
  if (k == NVLIB) return fail(R, "v:library function");
  /* its real call would find a CallInfo and stack slots */
  vemit(V, VO_ROOM, 0, 0, 0, 0, V->calltop, 0, -1);
  fn = vlibval(V, k, arg, n);
  if (c != 1) V->st.s[a] = fn;
  return R->why == NULL;
}

/* x ^ y */
static VR vpow (VC *V, VR x, VR y) {
  if (VI(x)->ty >= TY_TAB || VI(y)->ty >= TY_TAB) { V->R->why = "v:operand"; return 1; }
  x = vtoflt(V, x); y = vtoflt(V, y);
  if (ISK(y) && knum(V, y) == 2) return varith(V, VO_MUL, x, x);
  return PURE(VO_LIB, TY_FLT, x, y, VL_POW);
}
