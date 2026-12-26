/*
** $Id: ljit_v_lib.c $
** The region compiler (ljit_v.h): library functions
** See Copyright Notice in lua.h
**
** One table says all about them.  A row is a function with arguments of some
** types; it gives one value, by a stencil or by a C function, and has no other
** effect.  To add one: a row, and its stencil.
** A string is a pointer; it never changes.  What makes a string is a C function of
** values in slots above the frame (VO_FAST): it never runs the collector, which
** knows nothing of registers, and refuses where the collector has to run.
*/

#define ljit_v_lib_c

#include "lprefix.h"

#include "lua.h"

#include "ljit.h"

#if defined(LUA_USE_JIT)

#include "ljit_v.h"


#define VL_POW	1
#define VL_LEN	2
#define VL_HIDDEN	6
#define VL_JOIN	7
#define VL_CHARS	8
#define VL_LTTAG	11

/* log(x, b), as lmathlib.c computes it */
static lua_Number flogb (lua_Number x, lua_Number b) {
  return b == 2 ? l_mathop(log2)(x) : b == 10 ? l_mathop(log10)(x) :
         l_mathop(log)(x) / l_mathop(log)(b);
}

/* (as lmathlib.c has it: GCC's own code gives other NaNs than the C library) */
static lua_Number ffmod (lua_Number x, lua_Number y) { return l_mathop(fmod)(x, y); }

static lua_Number fatan (lua_Number x) { return l_mathop(atan2)(x, 1); }

static lua_Number fpow (lua_Number x, lua_Number y) {
  return luai_numpow(NULL, x, y);
}

typedef void (*FltFn) (void);  /* a C function, whatever its type */
#define FN(f)	((FltFn)(f))

/* 'args': the type of each: i, f, s; n: any number, made a float; #: a number or a
   string; ?: or a boolean; .: anything; +: more like that before it.  'res': of the
   result.  'how' it is made:
   =  it is the argument
   d  stencil 'st'_<d>, of register d, to there
   b  'st'_<d>_<b>, of d and register b, to d (floats: in F7); the first two
      arguments, the result and the third, and so on (an integer of floats: in I5)
   r  the same of two integers, in this order; the second is neither 0 nor -1
   7  'st'_<d>_7, of F7, to d; it may refuse
   *  the argument times 'x'
   c  the C function 'f' of floats (x: it is ffmod)
   m  x % y of floats (which 'f' computes if it has to)
   u  stencil 'st'_<d>_<a>, of register a, to d
   C  the same, but it may refuse: for now; K: that, of a byte
   s  the C function 'f' of two strings, by 'st'_<k>
   F  by VO_FAST: by 'vlibfast', or 'st'_5_<k> of a string and two integers
   L  the length
   B  the byte at the second argument (or 1); S: a string of it
   N  tostring; T: the name of its type; M: math.type
   A  it is the first argument, which must be true
   P  by VO_FAST with results of the types 'st' (n: a number; ?: or the first is nil,
      and so are all; the last one: also more of them): by 'f', or by the C function
      itself, by luaJ_f_call (x: luaJ_f_find); t: a table without metatable
   Y  some bytes, as many as are wanted
   I, R  table.insert and table.remove at the end
   X  the first or the second of two numbers, by a comparison */
typedef struct VLib {
  char lib; const char *name, *args; char res, how; const char *st; FltFn f;
  lua_Number x;
} VLib;

static const VLib vlib[] = {
  {0, "", "ff", 'f', 'm', NULL, FN(luaJ_h_nummod), 0},
  {0, "", "ff", 'f', 'c', NULL, FN(fpow), 0},
  {0, "", "s", 'i', 'u', "tm_vslen", NULL, 0},
  {0, "", "ss", 'b', 's', "tm_vstreq_5", NULL, 0},
  {0, "", "ss", 'b', 's', "tm_vstrfn_5", FN(luaJ_f_strless), 0},
  {0, "", "ss", 'b', 's', "tm_vstrtab_5", NULL, 0},
  {0, "", "ss", 'b', 's', "tm_vstrfn_5", FN(luaJ_f_hidden), 0},
  {0, "", "#+", 's', 'F', NULL, NULL, 0},
  {0, "", "s", 'i', 'u', "tm_vsptr", NULL, 0},
  {0, "", "i", 's', 'C', "tm_vchar", NULL, 0},
  {0, "", "f", 'i', '7', "t2_ftoi", NULL, 0},
  {0, "", "ff", 'i', 'b', "t2_tless_5", NULL, 0},
  /* from VL_NAMED on they have names */
  {'m', "floor", "i", 'i', '=', NULL, NULL, 0},
  {'m', "floor", "f", 'i', '7', "t2_ffloor", NULL, 0},
  {'m', "ceil", "i", 'i', '=', NULL, NULL, 0},
  {'m', "ceil", "f", 'i', '7', "t2_fceil", NULL, 0},
  {'m', "abs", "i", 'i', 'd', "t2_iabs", NULL, 0},
  {'m', "abs", "f", 'f', 'd', "t2_fabs", NULL, 0},
  {'m', "sqrt", "n", 'f', 'd', "t2_fsqrt", NULL, 0},
#define VL_IMIN	(VL_NAMED + 7)
  {'m', "min", "ii+", 'i', 'b', "t2_imin", NULL, 0},
#define VL_FMIN	(VL_NAMED + 8)
  {'m', "min", "ff+", 'f', 'b', "t2_fmin", NULL, 0},
  {'m', "max", "ii+", 'i', 'b', "t2_imax", NULL, 0},
#define VL_FMAX	(VL_NAMED + 10)
  {'m', "max", "ff+", 'f', 'b', "t2_fmax", NULL, 0},
  {'m', "tointeger", "i", 'i', '=', NULL, NULL, 0},
  {'m', "tointeger", "f", 'i', '7', "t2_ftoi", NULL, 0},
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
  {'s', "len", "s", 'i', 'L', NULL, NULL, 0},
  {'b', "rawlen", "s", 'i', 'L', NULL, NULL, 0},
  {'s', "byte", "s", 'i', 'B', NULL, NULL, 0},
  {'s', "byte", "si", 'i', 'B', NULL, NULL, 0},
  {'s', "char", "i", 's', 'K', NULL, NULL, 0},
  {'s', "sub", "sii", 's', 'S', NULL, NULL, 0},
  {'s', "sub", "si", 's', 'F', "tm_vsub_5", NULL, 0},
  {'s', "sub", "sii", 's', 'F', "tm_vsub_5", NULL, 0},
  {'s', "char", "ii+", 's', 'F', NULL, NULL, 0},
  {'s', "rep", "si", 's', 'F', NULL, NULL, 0},
  {'s', "rep", "sis", 's', 'F', NULL, NULL, 0},
  {'s', "reverse", "s", 's', 'F', NULL, NULL, 0},
  {'s', "lower", "s", 's', 'F', NULL, NULL, 0},
  {'s', "upper", "s", 's', 'F', NULL, NULL, 0},
  {'s', "format", "s", 's', 'F', NULL, NULL, 0},
  {'s', "format", "s#+", 's', 'F', NULL, NULL, 0},
  {'b', "tostring", "?", 's', 'N', NULL, NULL, 0},
  {'b', "type", ".", 's', 'T', NULL, NULL, 0},
  {'m', "type", ".", 's', 'M', NULL, NULL, 0},
  {'s', "find", "s.+", 0, 'P', "?iis", FN(luaJ_f_call), 1},
  {'s', "match", "s.+", 0, 'P', "?s", FN(luaJ_f_call), 0},
  {'s', "gsub", "s.+", 0, 'P', "si", FN(luaJ_f_call), 0},
  {'s', "byte", "sii", 0, 'Y', NULL, NULL, 0},
  {'t', "concat", "t", 0, 'P', "s", FN(luaJ_f_call), 0},
  {'t', "concat", "t.+", 0, 'P', "s", FN(luaJ_f_call), 0},
  {'b', "tonumber", "s", 0, 'P', "?n", FN(luaJ_f_tonumber), 0},
  {'t', "insert", "t.", 0, 'I', NULL, NULL, 0},
  {'t', "remove", "t", 0, 'R', NULL, NULL, 0},
  {'m', "min", "nn", 0, 'X', NULL, NULL, 0},
  {'m', "max", "nn", 0, 'X', NULL, NULL, 1},
  {'b', "assert", ".", 0, 'A', NULL, NULL, 0},
  {'b', "assert", "..+", 0, 'A', NULL, NULL, 0},
};

#define NVLIB	((int)(sizeof(vlib) / sizeof(vlib[0])))
#define VPLAIN		0x10000  /* in k of a VO_FAST: no arguments but strings, numbers ... */
#define VPATTERN	0x20000  /* and it looks for a pattern that is no plain text */
#define VSURE		0x40000  /* and it cannot fail with that */
#define VLIBP(k)	(vlib[k].how == 'P' ? (JitLibFn)vlib[k].f : NULL)

/* the function of row 'k' of values in slots */
static JitLibFn vlibfast (int k) {
  const VLib *f = &vlib[k];
  int kind;
  return k == VL_JOIN ? luaJ_f_concat : luaJ_libkeep(luaJ_libfn(f->lib, f->name), &kind);
}

/* does row 'k' take these arguments? */
static int vfits (const VC *V, int k, const VR *arg, int n) {
  const char *t = vlib[k].args;
  int j;
  for (j = 0; j < n; j++) {
    int ty = VI(arg[j])->ty;
    int c = ty == TY_INT ? 'i' : ty == TY_FLT ? 'f' : ty == TY_STR ? 's' :
            ty == TY_BOOL ? 'b' : ty == TY_TAB ? 't' : 0;
    if (*t == '\0' || (*t != c && *t != '.' && !(*t == 'n' && ISNUM(arg[j]) && (ty != TY_MIX || vlib[k].f != FN(ffmod))) &&
        !((*t == '#' || *t == '?') && c && c != 't' && (c != 'b' || *t == '?')))) return 0;
    if (t[1] != '+') t++;
  }
  return n >= (int)strcspn(vlib[k].args, "+") && (*t == '\0' || t[1] == '+') &&
         (vlib[k].how != 'S' || arg[1] == arg[2]);
}

VR vstrlen (VC *V, VR s) {
  if (ISK(s)) return vkint(V, (lua_Integer)tsslen((TString *)V->ex[s]));
  return PURE(VO_LIB, TY_INT, s, 0, VL_LEN);
}

/* 'i' + 'k' is not negative and less than 'n': the guard of what depends on that */
static VR vbelow (VC *V, VR i, int k, VR n) {
  if (!ISK(i)) return PURE(VO_BELOW, 0, i, n, k);
  if (!ISK(n)) return PURE(VO_BELOW, 0, vkint(V, KINT(i) + k), n, 0);
  if (l_castS2U(KINT(i)) + (lua_Unsigned)k >= l_castS2U(KINT(n))) V->R->why = "v:range";
  return 0;
}

/* the byte of string 's' at index 'i' */
static VR vbyte (VC *V, VR s, VR i) {
  VR len = vstrlen(V, s), p, guard;
  lua_Integer k;
  if (ISK(i) && KINT(i) < 0) i = varith(V, VO_ADD, len, i);
  else i = vaddk(V, i, -1);
  i = vbase(V, i, &k);
  if (k != (int)k || i == 0) {
    if (k < 0 || k > 1000000) { V->R->why = "v:byte"; return 1; }
    i = vkint(V, k); k = 0;
  }
  guard = vbelow(V, i, (int)k, len);
  p = PUREG(VO_LIB, TY_INT, s, 0, VL_CHARS, guard);
  return PUREG(VO_BYTE, TY_INT, p, i, (int)k, guard);
}

/* the same where the string was too short once: maybe nil.  The byte after the last is
   there, too, and is taken for all that lie behind it */
static VR vbyteopt (VC *V, VR s, VR i) {
  const TRFact *f = vfact(V, VF->code + V->pc);
  Instruction c = VF->code[V->pc];
  VR len = vstrlen(V, s), p, is;
  if (f == NULL || !(f->failed & FAILED_OTHER) || GET_OPCODE(c) != OP_CALL || GETARG_C(c) == 0)
    return vbyte(V, s, i);  /* (all results: it would give none) */
  i = ISK(i) && KINT(i) < 0 ? varith(V, VO_ADD, len, i) : vaddk(V, i, -1);
  PURE(VO_GE, 0, i, vkint(V, 0), 0);
  i = PURE(VO_LIB, TY_INT, i, len, VL_IMIN);
  is = PURE(VO_LIB, TY_INT, viarith(V, VO_SUB, len, i), vkint(V, 1), VL_IMIN);
  p = PURE(VO_LIB, TY_INT, s, 0, VL_CHARS);
  p = PURE(VO_BYTE, TY_INT, p, i, 0);
  return append(V, VO_OPT, TY_OPT, p, is, 0, 0, V->st.block);
}

/* a string by row 'k' of 'n' values */
static VR vfast (VC *V, int k, const VR *arg, int n) {
  int j = (n - 1) / 3 * 3, i;
  VR a = arg[j], b = j + 1 < n ? arg[j + 1] : 0, c = j + 2 < n ? arg[j + 2] : 0, r;
  if (n > V->nargs) V->nargs = n;
  k |= n << 8;
  if (n <= 3) return vemit(V, VO_FAST, TY_STR, a, b, c, k, VK_WORLD, 0);  /* (the
                                     locale; metatables of strings and numbers) */
  if (V->R->why) return 1;
  vsnapnow(V);
  for (i = 0; i < j; i += 3)
    append(V, VO_ARG, 0, arg[i], arg[i + 1], arg[i + 2], i, V->st.block);
  r = append(V, VO_FAST, TY_STR, a, b, c, k, V->st.block);
  VI(r)->exit = V->st.snap;
  return r;
}

/* a string that compiled code knows */
static VR vname (VC *V, int nm) {
  TValue o;
  setsvalue(V->R->L, &o, luaJ_name(V->R->L, nm));
  return vkval(V, &o);
}

/* the metatable of all values of basic type 't', which has to be the same */
static VR vmetaof (VC *V, int t) {
  Table **p = &G(V->R->L)->mt[t], *mt = *p;
  VR r = WORLD(VO_PTR, TY_TAB, vkint(V, (lua_Integer)ADDR(p)), 0, 0);
  V->ex[r] = mt;
  WORLD(VO_IS, 0, r, vkbits(V, TY_TAB, ADDR(mt)), 0);
  return r;
}

/* floor(x), where 'x' is the quotient of two integers that are the same as floats:
   an integer division (the float is too near to an integer above it only for larger
   ones), or 0 */
static VR vfloordiv (VC *V, VR x) {
  const TRFact *f = vfact(V, VF->code + V->pc);
  const VIns *i = VI(x), *b = VI(i->b);
  VR y, a;
  lua_Integer n;
  if (i->op != VO_DIV || VI(i->a)->op != VO_I2F || (f && (f->failed & FAILED_OTHER))) return 0;
  a = VI(i->a)->a;
  if (b->op == VO_K && lua_numbertointeger(knum(V, i->b), &n) && n > 0 && fitsf(n) &&
      cast_num(n) == knum(V, i->b)) y = vkint(V, n);
  else if (b->op == VO_I2F) PURE(VO_FIT, TY_INT, y = b->a, 0, 0);
  else return 0;
  if (!luaJ_mutated("t2.val.floordiv")) PURE(VO_FIT, TY_INT, a, 0, 0);
  return viarith(V, VO_IDIV, a, y);
}

/* row 'k' of these arguments */
static VR vlibval (VC *V, int k, const VR *arg, int n) {
  const VLib *f = &vlib[k];
  int ty = f->res == 'i' ? TY_INT : TY_FLT, j;
  int flt = f->args[0] == 'n';
  VR x = arg[0];
  if (f->how == 'b' && n == 1) return x;
  switch (f->how) {
    case '=': return x;
    case 'L': return vstrlen(V, x);
    case 'B': return vbyteopt(V, x, n > 1 ? arg[1] : vkint(V, 1));
    case 'S': return PURE(VO_LIBX, TY_STR, vbyte(V, x, arg[1]), 0, VL_CHAR);
    case 'K':
      vbelow(V, x, 0, vkint(V, 256));
      return PURE(VO_LIBX, TY_STR, x, 0, VL_CHAR);
    case 'F':
      if (f->st) {  /* (sub) */
        VR r[3] = {arg[0], arg[1], n > 2 ? arg[2] : vkint(V, -1)};
        return vfast(V, k, r, 3);
      }
      return vfast(V, k, arg, n);
    case 'N': {  /* tostring */
      int t = VI(x)->ty == TY_BOOL ? LUA_TBOOLEAN : LUA_TSTRING;
      Table *mt = G(V->R->L)->mt[t];
      TValue o;
      if (ISNUM(x) || (t == LUA_TBOOLEAN ? mt != NULL : mt == NULL ||
           luaJ_givelid(V->R->L, mt) == 0 ||
           !tagisempty(luaH_getshortstr(mt, luaJ_name(V->R->L, NM_TOSTRING), &o))))
        return vfast(V, k, arg, n);
      x = vmetaof(V, t);
      if (t == LUA_TSTRING) WORLD(VO_LID, 0, x, 0, luaJ_givelid(V->R->L, mt));
      else  /* (its name is before the other; as items it is found downwards) */
        return vload(V, TY_STR, vkint(V, (lua_Integer)ADDR(&luaJ_name(V->R->L, NM_FALSE))),
                        arg[0], 0, -1, 0);
      return arg[0];
    }
    case 'T':
      return vname(V, novariant(VI(x)->ty == TY_BOOL ? LUA_VFALSE :
                                VI(x)->ty == TY_NIL ? LUA_VNIL :
                                ISNUM(x) ? LUA_VNUMFLT : VISOBJ(x) ? ctb(LUA_VTABLE) : vtags[VI(x)->ty]));
    case 'M':
      x = vonlyflt(V, x);
      return ISNUM(x) ? vname(V, VI(x)->ty == TY_INT ? NM_INTEGER : NM_FLOAT)
                      : vkbits(V, TY_NIL, 0);
    case 'R':
      vnometa(V, x, TM_LEN);
      return vtake(V, x, vemit(V, VO_LEN, TY_INT, x, 0, 0, 0, VK_TAGS, 0));
    case 'A':
      if (VI(x)->ty == TY_NIL) V->R->why = "v:assert";
      else if (VI(x)->ty == TY_BOOL) PURE(VO_IS, 0, x, vkbool(V, 1), 0);
      return x;
    default: break;
  }
  if (flt) x = vtoflt(V, x);
  if (f->how == '*') return varith(V, VO_MUL, x, vkflt(V, f->x));
  if (k == VL_FLOOR && (j = vfloordiv(V, x)) != 0) return (VR)j;
  if (n == 1) return PURE(f->how == '7' ? VO_LIBX : VO_LIB, ty, x, 0, k);
  if (f->how == 'r') {
    if (ISK(arg[1]) && l_castS2U(KINT(arg[1])) + 1u <= 1u) {
      V->R->why = "v:divisor"; return 1;
    }
    if (!ISK(arg[1])) PURE(VO_NZ, 0, arg[1], 0, 0);
  }
  for (j = 1; j < n; j++)
    x = PURE(VO_LIB, ty, x, flt ? vtoflt(V, arg[j]) : arg[j], k);
  return x;
}

/* math.random, the closure 'fn', of 'n' integers */
static VR vrandom (VC *V, VR fn, const VR *arg, int n) {
  VR f, st, lo, up;
#if defined(LUA_RAND32)  /* (its state is another one then) */
  V->R->why = "v:random"; return 1;
#endif
  f = PURE(VO_PTR, TY_INT, fn, 0, (int)offsetof(CClosure, f));
  st = PUREG(VO_PTR, TY_TAB, fn, 0, (int)offsetof(CClosure, upvalue),
             PURE(VO_IS, 0, f, vkint(V, (lua_Integer)ADDR(luaJ_libfn('r', ""))), 0));
  if (n == 0) return veffect(V, VO_RAND, TY_FLT, st, 0, 0, 0);
  lo = n == 1 ? vkint(V, 1) : arg[0]; up = arg[n - 1];
  if (VI(lo)->ty != TY_INT || VI(up)->ty != TY_INT || n > 2 ||
      (ISK(lo) && ISK(up) && KINT(lo) > KINT(up))) {  /* (0 has a sense, too) */
    V->R->why = "v:random"; return 1;
  }
  if (!ISK(lo) || !ISK(up)) PURE(VO_GE, 0, up, lo, 0);
  return viarith(V, VO_ADD,
                 veffect(V, VO_RAND, TY_INT, st, viarith(V, VO_SUB, up, lo), 0, 0), lo);
}

/* the C function 'r' as the constant that it is now (a check) */
VR vkfn (VC *V, VR r) {
  VR k;
  if (ISK(r) || VI(r)->ty != TY_CFN) return r;
  k = vkbits(V, TY_CFN, ADDR(V->ex[r]));
  PURE(VO_IS, TY_CFN, r, k, 0);
  return k;
}

/* a C function could be called here, whose arguments end before register 'end' of the
   frame: a real call would find a CallInfo and stack slots */
void vccall (VC *V, int end) {
  if (VF->off + end > V->calltop) V->calltop = VF->off + end;
  PURE(VO_ROOM, 0, 0, 0, VF->depth);
  PURE(VO_CCALLS, 0, 0, 0, 0);
}

/* the MOVEs from 'pc' to 'end' */
static void vmoved (VC *V, int pc, int end) {
  for (; pc < end; pc++)  /* (a value that is still in its slot is read) */
    V->st.s[VF->off + GETARG_A(VF->code[pc])] = RDS(VF->off + GETARG_B(VF->code[pc]));
}

/* is 'p' a pattern with which string.match has one result? */
static int vonecap (const VC *V, VR p) {
  const char *s, *e, *c;
  size_t l;
  if (!ISK(p) || VI(p)->ty != TY_STR) return 0;
  s = getlstr((TString *)V->ex[p], l); e = s + l;
  c = (const char *)memchr(s, '(', l);
  return c == NULL || memchr(c + 1, '(', cast_sizet(e - c) - 1) == NULL;
}

/* the call of row 'k' at 'pc' with its results in the slots of VO_FAST: 'want' go to
   those from 'to' on, all if that is negative.  A way of its own begins when there is
   none and a test follows */
static int vmany (VC *V, int pc, int k, VR fn, const VR *arg, int n, int to, int want) {
  const VLib *f = &vlib[k];
  const char *t = f->st + (*f->st == '?');
  int j, own = (JitLibFn)f->f != luaJ_f_call, fork, at = to, test = pc + 1;
  int nr = own ? 1 : t == f->st ? (int)strlen(t) : 0;  /* it gives as many (0: ?) */
  Instruction next;
  VR a[10], r, sn;
  const TRFact *b = vfact(V, VF->code + pc);
  if (b && (b->failed & FAILED_TYPE)) return fail(V->R, "v:failed");  /* (other types) */
  if (want < 0) {  /* (how many is known only of some) */
    if (t != f->st && !own && !(f->st[2] == '\0' && n > 1 && vonecap(V, arg[1])))
      return fail(V->R, "v:arguments");
    want = (int)strlen(t);
    if (!vtop(V, to + want)) return 0;
    V->st.open = (VR)(to + want);
  }
  if (want > 8) return fail(V->R, "v:arguments");
  /* a test of the first result comes next, maybe after moves to variables */
  for (; GET_OPCODE(next = VF->code[test]) == OP_MOVE; test++)
    if (VF->off + GETARG_B(next) == to) at = VF->off + GETARG_A(next);
  fork = t != f->st && GET_OPCODE(next) == OP_TEST && VF->off + GETARG_A(next) == at &&
         want > 0 && VF->sc->lend[pc + 1 - VF->sc->h] == 0;
  if (!own) a[0] = fn;
  memcpy(a + !own, arg, (size_t)n * sizeof(VR));
  n += !own;
  if (V->nargs < JIT_CALLROOM) V->nargs = JIT_CALLROOM;
  sn = vsnapnow(V);
  for (j = 0; j < (n - 1) / 3 * 3; j += 3)
    append(V, VO_ARG, 0, a[j], a[j + 1], a[j + 2], j, V->st.block);
  k |= n << 8 | VPLAIN;
  if (!own && n > 2 && n < 5 && VI(a[2])->ty == TY_STR && ISK(a[2]) &&
      !luaJ_istext((TString *)V->ex[a[2]]))
    k |= VPATTERN | (f->x && VI(a[1])->ty == TY_STR && (n < 4 || VI(a[3])->ty == TY_INT) &&
                     luaJ_issure((TString *)V->ex[a[2]]) ? VSURE : 0);
  for (; n % 3; n++) a[n] = 0;
  for (j = !own; j < n; j++)
    if (a[j] && VI(a[j])->ty != TY_STR &&
        (ISPTR(VI(a[j])->ty) || VI(a[j])->ty > TY_NIL)) k &= ~VPLAIN;
  j = (n - 1) / 3 * 3;
  r = append(V, VO_FAST, fork ? TY_BOOL : 0, a[j], a[j + 1], a[j + 2], k, V->st.block);
  VI(r)->exit = sn;
  if (fork) {
    int yes, no;
    VState st;
    vbranch(V, VC_EQ, r, vkbool(V, 1), &yes, &no);
    if (V->R->why) return 0;
    st = V->st;
    V->st.block = (VR)no;
    for (j = 0; j < want; j++) V->st.s[to + j] = vkbits(V, TY_NIL, 0);
    vmoved(V, pc + 1, test);
    vgoto(V, test, 0);
    V->st = st; V->st.block = (VR)yes;
  }
  for (j = 0; j < want; j++) {
    int ty = *t == 's' ? TY_STR : TY_INT;
    if (nr > 0 && j >= nr && !luaJ_mutated("t2.val.fewer")) {  /* (it gives no more) */
      V->st.s[to + j] = vkbits(V, TY_NIL, 0); continue;
    }
    if (*t == 'n') {
      const TValue *o = frameval(V->R, to);
      ty = vexpect(vfact(V, VF->code + pc), o && ttisfloat(o) ? TY_FLT : TY_INT);
    }
    V->st.s[to + j] = vtmp(V, r, j + 1, ty, sn);
    if (t[1]) t++;
  }
  if (fork) { vmoved(V, pc + 1, test); vgoto(V, test, 0); V->dead = 1; }
  return V->R->why == NULL;
}

/* math.min, or with 'max' math.max, of two numbers of different types */
static int vpick (VC *V, int pc, VR x, VR y, int max, int to) {
  VR tag, a = vfloatof(V, x, &V->st, pc, &tag), b = vfloatof(V, y, &V->st, pc, &tag);
  int yes, no;
  VState st;
  if (V->R->why) return 0;
  vbranch(V, VC_LT, max ? a : b, max ? b : a, &yes, &no);
  st = V->st;
  if (yes) { V->st.block = (VR)yes; V->st.s[to] = y; vgoto(V, pc + 1, 0); V->st = st; }
  if (no) { V->st.block = (VR)no; V->st.s[to] = x; vgoto(V, pc + 1, 0); }
  V->dead = 1;
  return V->R->why == NULL;
}

/* getmetatable(t): that of a class without '__metatable', by its layout, or if that failed
   by a look for it */
static VR vgetmt (VC *V, VR t) {
  VR guard, m = vmeta(V, t, &guard);
  if (V->ex[t] == NULL) V->R->why = "v:metatable";
  if (V->R->why || m == 0) return vkbits(V, TY_NIL, 0);
  if (vfact(V, VF->code + V->pc) != NULL ||
      !vlacks(V, m, luaJ_name(V->R->L, NM_META), guard)) {
    VR h = WORLDG(VO_LIB, TY_INT, m, m, VL_HIDDEN, guard);
    if (!luaJ_mutated("t2.val.hidden")) PURE(VO_IS, TY_INT, h, vkint(V, 0), 0);
  }
  return m;
}

/* rawget(t, key) by the layout, where 'key' is a name; or 0 */
static VR vrawfield (VC *V, VR t, VR key) {
  Table *h = (Table *)V->ex[t];
  const TString *s = (const TString *)V->ex[key];
  const TValue *o;
  VR guard = 0;
  if (h == NULL || !ISK(key) || VI(key)->ty != TY_STR || !strisshr(s) || !vlayout(V, t, &guard))
    return 0;
  o = vseenkey(V, h, s);
  if (V->R->why == NULL && isabstkey(o)) return vkbits(V, TY_NIL, 0);
  return V->R->why || ttisnil(o) ? 0 : vnamed(V, t, s, 0, 0);
}

/* setmetatable(t, m), where 't' was made here and has none yet */
static VR vsetmt (VC *V, VR t, VR m) {
  uint32_t nc;
  if (VI(m)->ty == TY_NIL && VISOBJ(t) && vobmeta(V, t) == 0) return t;
  if (VISOBJ(m)) m = vreal(V, m);
  if (V->R->why) return 1;
  if (VI(m)->ty == TY_TAB && V->ex[m] != NULL &&
      nodeof((const Table *)V->ex[m], VEVENT(V, TM_GC), &nc) == NULL) {
    vhasnt(V, m, TM_GC, 0);
    if (VISOBJ(t) && vobmeta(V, t) == 0) {
      if (vobset(V, t, VMT, 0, m)) return t;
      t = vreal(V, t);
    }
    if (V->R->why) return 1;
    if (VI(t)->op == VO_NEW && VI(t)->c == 0) {
      VR guard;
      (void)vmeta(V, t, &guard);  /* (it has none) */
      vbarrier(V, t, m, VB_TABLE);
      vsetmeta(V, t, m, 0);
      return t;
    }
  }
  V->R->why = "v:metatable"; return 1;
}

/* the greatest ('max') or least of 'n' integers and floats, by row 'k' for floats: a
   float, and the tag of the one that it is */
static VR vextreme (VC *V, int k, int max, const VR *arg, int n) {
  VR ta, tb, a = vfloatof(V, arg[0], &V->st, V->pc, &ta);
  int j;
  for (j = 1; j < n && V->R->why == NULL; j++) {
    VR b = vfloatof(V, arg[j], &V->st, V->pc, &tb), t;
    if (V->R->why) break;
    if (ta != tb) {
      t = PURE(VO_LIB, TY_INT, max ? a : b, max ? b : a, VL_LTTAG);  /* (it is 'b') */
      tb = viarith(V, VO_BXOR, ta, tb);
      if (!ISK(tb)) t = viarith(V, VO_BAND, t, tb);
      ta = viarith(V, VO_BXOR, ta, t);
    }
    a = PURE(VO_LIB, TY_FLT, a, b, k);
  }
  return V->R->why ? 1 : ISK(ta) ? a : PURE(VO_NUM, TY_MIX, a, ta, 0);
}

/* 'r' is the only result of the call 'i'.  (After a tail call comes a return of all that is
   there) */
static int vcresult (VC *V, Instruction i, VR r) {
  int a = VF->off + GETARG_A(i), c = GET_OPCODE(i) == OP_TAILCALL ? 0 : GETARG_C(i), j;
  if (c != 1) V->st.s[a] = r;
  if (!luaJ_mutated("t2.val.oneresult"))
    for (j = 1; j < c - 1; j++) V->st.s[a + j] = vkbits(V, TY_NIL, 0);
  if (c == 0) V->st.open = (VR)(a + 1);
  return V->R->why == NULL;
}

#define ISLIB(l,s)	(lib == (l) && strcmp(name, s) == 0)

/* the call of a C function at 'pc' with 'n' arguments */
int vlibcall (VC *V, int pc, int n) {
  Instruction i = VF->code[pc];
  TR *R = V->R;
  int a = GETARG_A(i), c = GET_OPCODE(i) == OP_TAILCALL ? 0 : GETARG_C(i), k, j;
  lua_CFunction cf = NULL;
  char lib;
  const char *name;
  VR fn = RD(a), arg[8];
  if (VI(fn)->ty == TY_CFN) { fn = vkfn(V, fn); cf = (lua_CFunction)(uintptr_t)KINT(fn); }
  else if (V->ex[fn]) cf = ((CClosure *)V->ex[fn])->f;
  if (cf == NULL || (VI(fn)->ty == TY_CCL) != (cf == luaJ_libfn('r', "")))
    return fail(R, "v:function");
  if (GET_OPCODE(i) == OP_TFORCALL || n < 0 || n > 8) return fail(R, "v:arguments");
  name = luaJ_libname(cf, &lib);
  if (n == 1 && ISLIB('b', "type") && VI(RDW(a + 1))->ty == TY_WAYS) {
    VR x = RDW(a + 1), y = viarith(V, VO_BAND, PURE(VO_TMPI, TY_INT, x, 0, 0), vkint(V, 15));
    vccall(V, a + 1 + n);
    return vcresult(V, i, vemit(V, VO_LOAD, TY_STR,
                    vkint(V, (lua_Integer)ADDR(&luaJ_name(R->L, 0))), y, y, 0, -1, 0));
  }
  if (n == 1 && c <= 2 && ISLIB('b', "getmetatable") && VI(RDW(a + 1))->ty == TY_WAYS &&
      vfact(V, VF->code + pc) == NULL) {  /* of a value of any type, that or nil */
    VR m = WORLD(VO_MTOF, TY_TAB, RDW(a + 1), 0, 0);
    vccall(V, a + 1 + n);
    return vcresult(V, i, append(V, VO_OPT, TY_OPT, m, viarith(V, VO_SHR,
                    viarith(V, VO_SUB, vkint(V, 0), m), vkint(V, 63)), 0, 0, V->st.block));
  }
  for (j = 0; j < n; j++) {
    arg[j] = RD(a + 1 + j); VDECIDED(arg[j]);
    if (VISOBJ(arg[j]) && !ISLIB('b', "type") && !ISLIB('b', "setmetatable"))
      arg[j] = vreal(V, arg[j]);
  }
  if (R->why) return 0;
  if (n == 2 && ISLIB('b', "setmetatable")) {
    vccall(V, a + 1 + n);
    return vcresult(V, i, vsetmt(V, arg[0], arg[1]));
  }
  if (n == 1 && c <= 2 && VI(arg[0])->ty == TY_TAB && ISLIB('b', "getmetatable")) {
    vccall(V, a + 1 + n);
    return vcresult(V, i, vgetmt(V, arg[0]));
  }
  if (n == 2 && c <= 2 && VI(arg[0])->ty == TY_TAB && ISLIB('b', "rawget")) {
    VR r;
    vccall(V, a + 1 + n);
    if ((r = vrawfield(V, arg[0], arg[1])) == 0) return fail(R, "v:rawget");
    return vcresult(V, i, r);
  }
  for (j = 0; j < n && ISNUM(arg[j]); j++) ;
  k = ISLIB('m', "max");
  if (n > 1 && j == n && (k || ISLIB('m', "min"))) {
    for (j = 1; j < n && VI(arg[j])->ty == VI(arg[0])->ty; j++) ;
    if (j < n || VI(arg[0])->ty == TY_MIX) {
      vccall(V, a + 1 + n);
      return vcresult(V, i, vextreme(V, k ? VL_FMAX : VL_FMIN, k, arg, n));
    }
  }
  if (n == 1 && VI(arg[0])->ty == TY_MIX && ISLIB('m', "type")) {  /* by its tag */
    VR x = viarith(V, VO_BAND, viarith(V, VO_SHR, VI(arg[0])->b, vkint(V, 4)), vkint(V, 1));
    vccall(V, a + 1 + n);
    return vcresult(V, i, vemit(V, VO_LOAD, TY_STR,
                    vkint(V, (lua_Integer)ADDR(&luaJ_name(R->L, NM_INTEGER))), x, x, 0, -1, 0));
  }
  if (n == 1 && VI(arg[0])->ty == TY_MIX) {  /* some take the float for the integer, too */
    VR x = vtoexact(V, arg[0]), tag = VI(arg[0])->b;
    for (k = VL_NAMED; k < NVLIB; k++)
      if (ISLIB(vlib[k].lib, vlib[k].name) && strcmp(vlib[k].args, "f") == 0) {
        vccall(V, a + 1 + n);
        x = vlibval(V, k, &x, n);
        if (VI(x)->ty == TY_FLT) {  /* (abs, of the least integer, too; tonumber) */
          PURE(VO_FIT, TY_FLT, x, tag, 0);
          x = PURE(VO_NUM, TY_MIX, x, tag, 0);
        }
        return vcresult(V, i, x);
      }
  }
  for (j = 0, k = NVLIB; j < 2 && k == NVLIB; j++) {
    if (j) for (k = 0; k < n; k++)
      arg[k] = lib == 's' && !ISLIB('s', "format") && ISNUM(arg[k]) ? vtoint(V, arg[k])
                                                                   : vonlyflt(V, arg[k]);
    for (k = VL_NAMED; k < NVLIB; k++)
      if (ISLIB(vlib[k].lib, vlib[k].name) && vfits(V, k, arg, n)) break;
  }
  if (k == NVLIB && VI(fn)->ty == TY_CFN) return fail(R, "v:library function");
  if (k < NVLIB && vlib[k].how == 'Y') {
    lua_Integer x, y;
    VR u = vbase(V, arg[1], &x), v = vbase(V, arg[2], &y);
    if (c == 0 && y - x >= 0 && y - x < 8 && vtop(V, VF->off + a + (int)(y - x) + 1)) {
      c = (int)(y - x) + 2; V->st.open = (VR)(VF->off + a + c - 1);
    }
    if (u != v || (u == 0 && (x < 1 || y < 1)) || c < 2 || y - x < c - 2 || c > 9 ||
        y - x > 99)  /* (too many are an error) */
      return fail(R, "v:arguments");
    vccall(V, a + 1 + n);
    for (j = 0; j < c - 1; j++)
      V->st.s[VF->off + a + j] = vbyteopt(V, arg[0], vaddk(V, arg[1], j));
    return R->why == NULL;
  }
  if (c > 2 && (k == NVLIB || vlib[k].how != 'P')) return fail(R, "v:arguments");
  if (k < NVLIB && vlib[k].how == 'A' && c == 0 && n > 1) return fail(R, "v:arguments");
  vccall(V, a + 1 + n);
  if (k < NVLIB && vlib[k].how == 'P')
    return vmany(V, pc, k, fn, arg, n, VF->off + a, c - 1);
  if (k < NVLIB && vlib[k].how == 'X' && c == 1) return fail(R, "v:arguments");
  if (k < NVLIB && vlib[k].how == 'X') {
    if (c == 0) V->st.open = (VR)(VF->off + a + 1);
    return vpick(V, pc, arg[0], arg[1], vlib[k].x != 0, VF->off + a);
  }
  if (k < NVLIB && vlib[k].how == 'I') {
    if (c != 1) return fail(R, "v:arguments");
    vnometa(V, arg[0], TM_LEN); vnometa(V, arg[0], TM_NEWINDEX);
    vitem(V, arg[0], vaddk(V, vemit(V, VO_LEN, TY_INT, arg[0], 0, 0, 0, VK_TAGS, 0), 1), arg[1]);
    return R->why == NULL;
  }
  if (!V->cur && k < NVLIB && vlib[k].res == 's') {  /* its string may be one that is
                                       there, but a collection runs (a loop makes more) */
    PUREG(VO_NODUE, 0, 0, 0, 0, vhere(V, V->st.block));
  }
  return vcresult(V, i, k == NVLIB ? vrandom(V, fn, arg, n) : vlibval(V, k, arg, n));
}

/* the 'n' values from slot 'a' on, joined */
VR vconcat (VC *V, int a, int n) {
  VR arg[8];
  int j;
  if (n > 8) { V->R->why = "v:arguments"; return 1; }
  for (j = 0; j < n; j++) { arg[j] = RD(a + j); VDECIDED(arg[j]); }
  if (V->R->why) return 1;
  for (j = 0; j < n; j++) arg[j] = vonlyflt(V, arg[j]);
  if (!vfits(V, VL_JOIN, arg, n)) { V->R->why = "v:concat"; return 1; }
  return vfast(V, VL_JOIN, arg, n);
}

/* method 'key' of strings */
VR vstrself (VC *V, const TString *key) {
  global_State *g = G(V->R->L);
  if (g->mt[LUA_TSTRING] == NULL) { V->R->why = "v:method"; return 1; }
  return vnamed(V, vnamed(V, vmetaof(V, LUA_TSTRING), g->tmname[TM_INDEX], 0, 0), key, 0, 0);
}

/* x ^ y */
VR vpow (VC *V, VR x, VR y) {
  if (!ISNUM(x) || !ISNUM(y)) { V->R->why = "v:operand"; return 1; }
  x = vtoflt(V, x); y = vtoflt(V, y);
  if (ISK(y) && knum(V, y) == 2) return varith(V, VO_MUL, x, x);
  if (ISK(x) && ISK(y)) return vkflt(V, fpow(knum(V, x), knum(V, y)));
  return PURE(VO_LIB, TY_FLT, x, y, VL_POW);
}

/* a random number to register 'd' */
int vrandcode (VC *V, const VIns *i, int d) {
  TR *R = V->R;
  int a = vireg(V, i->a, i->b ? 7 : ISCR), b;
  if (a < 0) return 0;
  if (i->ty == TY_FLT)
    return newitem(R, stidx("tm_vrndf_%d", a)) >= 0 && movereg(R, TY_FLT, d, 7);
  if (ISK(i->b)) b = kitem(R, stidx("t2_imov_%d_k", ISCR), pooli(R, KINT(i->b)));
  else b = (b = vireg(V, i->b, ISCR)) >= 0 && movereg(R, TY_INT, ISCR, b);
  return b && newitem(R, stidx("tm_vrndi_5_%d", a)) >= 0 && movereg(R, TY_INT, d, ISCR);
}

/* the floats that are needed after 'r', a call, or at its exit are in registers
   below this one */
int vfloats (const VC *V, VR r) {
  int k = 0, j;
  const VSnap *s = &V->sn[VHASX(VI(r)->op) ? VI(r)->exit : 0];
  VR u;
  for (u = 1; u < V->n; u++)
    if (V->loc[u] >= k && VISFLT(u) && V->pos[u] < V->pos[r] &&
        V->end[u] > V->pos[r]) k = V->loc[u] + 1;
  for (j = VI(r)->exit == 0 || luaJ_mutated("t2.val.exitf") ? 0 : s->n; j-- > 0; ) {
    u = V->se[s->at + j].v;
    if (VISFLT(u) && !ISK(u) && V->loc[u] >= k) k = V->loc[u] + 1;
  }
  return k;
}

/* arguments 'at' and on of the next VO_FAST */
int vargcode (VC *V, const VIns *i, int at) {
  at += V->top + V->nspill;
  return vtoslot(V, i->a, at) && (!i->b || vtoslot(V, i->b, at + 1)) &&
         (!i->c || vtoslot(V, i->c, at + 2));
}

/* a function of values in slots; its result, a string, to register 'd'; or are there
   results (a boolean); or they stay where they are */
int vfastcode (VC *V, VR r, int d) {
  TR *R = V->R;
  const VIns *i = VI(r);
  int n = i->k >> 8 & 0xff, to = V->top + V->nspill, it, a;
  JitLibFn f = VLIBP(i->k & 255) ? VLIBP(i->k & 255) : vlibfast(i->k & 255);
  if (vlib[i->k & 255].st && !VLIBP(i->k & 255)) {
    if ((a = vireg(V, i->c, ISCR)) < 0 || !movereg(R, TY_INT, ISCR, a) ||
        newitem(R, JIT_ST_tm_vfbits_5) < 0) return 0;
    if (V->loc[i->a] < 0 && V->loc[i->a] > VSPILL) to = -1 - V->loc[i->a];
    else if ((a = vireg(V, i->a, ISCR)) < 0 || !storeslot(R, TY_INT, a, to)) return 0;
    if ((a = vireg(V, i->b, ISCR)) < 0 || !movereg(R, TY_INT, ISCR, a)) return 0;
    it = slotitem(R, stidx("%s_%d", vlib[i->k & 255].st, vfloats(V, r)), to);
    return exititem(R, it, vexitref(V, i->exit, EX_INTERP)) && movereg(R, TY_INT, d, ISCR);
  }
  if (!vargcode(V, i, (n - 1) / 3 * 3) ||
      (it = slotitem(R, stidx("tm_vfast_%d", vfloats(V, r)), to)) < 0) return 0;
  R->items[it].a = (uint32_t)n;
  R->items[it].pc0 = ADDR(f != luaJ_f_call || !(i->k & VPLAIN) ? f : i->k & VSURE ? luaJ_f_sure :
                         vlib[i->k & 255].x != 0 && !(i->k & VPATTERN) ? luaJ_f_find : luaJ_f_calls);
  R->items[it].x0 = vexitref(V, i->exit, EX_INTERP);
  R->items[it].x1 = vcheckref(V, i);
  if (i->ty == 0) return 1;
  if (i->ty == TY_BOOL)
    return slotitem(R, JIT_ST_tm_vsome_5, to) >= 0 && movereg(R, TY_INT, d, ISCR);
  return slotitem(R, stidx("t2_lmi_%d", d), to + n) >= 0;
}

/* the library function 'i' in register 'd' */
int vlibcode (VC *V, VR r, int d) {
  TR *R = V->R;
  const VIns *i = VI(r);
  const VLib *f = &vlib[i->k];
  int isf = VISFLT(i->a), a, b, k;
  Item *t;
  switch (f->how) {
    case 'd':
      return (a = isf ? vfreg(V, i->a, d) : vireg(V, i->a, d)) >= 0 &&
             movereg(R, VI(i->a)->ty, d, a) &&
             newitem(R, stidx("%s_%d", f->st, d)) >= 0;
    case 'b': case 'r':
      if (!isf) {
        if ((b = vireg(V, i->b, d == ISCR ? 7 : ISCR)) < 0) return 0;
        if (b == d && f->how == 'r') {
          if (!movereg(R, TY_INT, ISCR, b)) return 0;
          b = ISCR;
        }
        if (b == d) { b = vireg(V, i->a, ISCR); a = d; }  /* (any order) */
        else a = vireg(V, i->a, d);
        return a >= 0 && b >= 0 && movereg(R, TY_INT, d, a) &&
               newitem(R, stidx("%s_%d_%d", f->st, d, b)) >= 0;
      }
      if ((a = vfreg(V, i->a, 7)) < 0 || !movereg(R, TY_FLT, 7, a)) return 0;
      if (ISK(i->b)) k = kitem(R, stidx("%s_7_k", f->st), poolf(R, knum(V, i->b)));
      else if (VHASREG(i->b)) k = newitem(R, stidx("%s_7_%d", f->st, V->loc[i->b])) >= 0;
      else k = slotitem(R, stidx("%s_7_m", f->st), -1 - V->loc[i->b]) >= 0;
      return k && movereg(R, VI(r)->ty, d, f->res == 'f' ? 7 : ISCR);
    case 'u':
      return (a = vireg(V, i->a, ISCR)) >= 0 &&
             newitem(R, stidx("%s_%d_%d", f->st, d, a)) >= 0;
    case 'C':
      return (a = vireg(V, i->a, ISCR)) >= 0 &&
             exititem(R, newitem(R, stidx("%s_%d_%d", f->st, d, a)),
                      vexitref(V, i->exit, EX_INTERP));
    case 's':
      if ((b = vireg(V, i->b, ISCR)) < 0 || !movereg(R, TY_INT, ISCR, b) ||
          newitem(R, JIT_ST_tm_vfbits_5) < 0 ||
          (a = vireg(V, i->a, ISCR)) < 0 || !movereg(R, TY_INT, ISCR, a) ||
          !(t = item(R, stidx("%s_%d", f->st, vfloats(V, r))))) return 0;
      t->pc0 = ADDR(f->f);
      return movereg(R, TY_INT, d, ISCR);
    case '7':
      return (a = vfreg(V, i->a, 7)) >= 0 && movereg(R, TY_FLT, 7, a) &&
             exititem(R, newitem(R, stidx("%s_%d_7", f->st, d)),
                      vcheckref(V, i));
    default:  /* a C function: the floats that are needed after it are saved */
      if (f->how == 'm' && ISK(i->b) && knum(V, i->b) >= 1 && ispow2f(knum(V, i->b))) {
        lua_Number m = knum(V, i->b);
        if ((a = vfreg(V, i->a, 7)) < 0 ||
            !(t = item(R, stidx("t2_fmodp_%d_%d", d, a)))) return 0;
        memcpy(&t->pc0, &m, sizeof(m));
        t->kc = poolf(R, 1 / m);
        return 1;
      }
      k = vfloats(V, r);
      if (i->b == 0) t = NULL;
      else if (ISK(i->b)) {
        if (!kitem(R, stidx("t2_imov_%d_k", ISCR), poolf(R, knum(V, i->b)))) return 0;
      }
      else if (VHASREG(i->b)) {
        if (newitem(R, stidx("t2_vbits_5_%d", V->loc[i->b])) < 0) return 0;
      }
      else if (vget(V, i->b, 7) < 0 || newitem(R, stidx("t2_vbits_5_7")) < 0) return 0;
      if ((a = vfreg(V, i->a, 7)) < 0 || !movereg(R, TY_FLT, 7, a)) return 0;
      if (!(t = item(R, stidx("t2_%s_%d", i->b == 0 ? "fcall1" : f->how != 'm' ?
                              (f->x ? "vcallf_5" : "vcall2_5") : "vcallm_5", k)))) return 0;
      t->pc0 = ADDR(f->f);
      return movereg(R, TY_FLT, d, 7);
  }
}

#endif
