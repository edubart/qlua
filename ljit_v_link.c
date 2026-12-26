/*
** $Id: ljit_v_link.c $
** The region compiler (ljit_v.h): items of code, and their machine code
** See Copyright Notice in lua.h
*/

#define ljit_v_link_c

#include "lprefix.h"

#include "lua.h"

#include "ljit.h"

#if defined(LUA_USE_JIT)

#include "ljit_v.h"


int stidx (const char *fmt, ...) {
  char buf[64], *b = buf;
  uint32_t h = 0;  /* (its hash) */
  va_list ap;
#define ADDC(c)	(*b = (char)(c), h = h * 31 + (unsigned char)*b, b++)
  va_start(ap, fmt);
  for (; *fmt; fmt++) {
    lua_assert(b < buf + sizeof(buf) - 32);
    if (*fmt != '%') ADDC(*fmt);
    else if (*++fmt == 'c') ADDC(va_arg(ap, int));
    else if (*fmt == 's') {
      const char *t = va_arg(ap, const char *);
      while (*t) { ADDC(*t); t++; }
    }
    else {
      int d = va_arg(ap, int);
      lua_assert(*fmt == 'd' && -10 < d && d < 100);
      if (d < 0) { ADDC('-'); d = -d; }
      if (d > 9) { ADDC('0' + d / 10); d %= 10; }
      ADDC('0' + d);
    }
  }
  va_end(ap);
  *b = '\0';
#if defined(VDUMP)
  if (luaJ_findstencil(buf, h) < 0) fprintf(stderr, "no stencil %s\n", buf);
#endif
#undef ADDC
  return luaJ_findstencil(buf, h);
}

Ref ref (int kind, int v) {
  Ref r; r.kind = kind; r.v = v; return r;
}

/* a new item with the stencil 'st': its index, or -1 */
int newitem (TR *R, int st) {
  Item *it;
  if (st < 0) { R->why = "missing stencil"; return -1; }
  GROW(R, R->items, R->nitems, R->maxitems, Item, -1)
  it = &R->items[R->nitems];
  memset(it, 0, sizeof(*it));
  it->st = st;
  it->kc = -1; it->ko = 127;
  it->srcpc = R->pc; it->role = R->role;
  return R->nitems++;
}

/* the index in the pool of the 'n' constants 'k', one after the other */
int poolk (TR *R, const uint64_t *k, int n) {
  int i;
  for (i = 0; i + n <= R->npool; i++)
    if (memcmp(&R->pool[i], k, (size_t)n * sizeof(uint64_t)) == 0) return i;
  GROW(R, R->pool, R->npool + n - 1, R->maxpool, uint64_t, -1)
  memcpy(&R->pool[R->npool], k, (size_t)n * sizeof(uint64_t));
  R->npool += n;
  return R->npool - n;
}

int poolf (TR *R, lua_Number x) {
  uint64_t b; memcpy(&b, &x, 8); return poolk(R, &b, 1);
}

int pooli (TR *R, lua_Integer x) {
  uint64_t b = (uint64_t)x; return poolk(R, &b, 1);
}

/* an item with the constant 'k' of the pool; done? */
int kitem (TR *R, int st, int k) {
  int it = newitem(R, st);
  if (it >= 0) R->items[it].kc = k;
  return it >= 0;
}

/* the same as an address, for more holes; or NULL */
Item *item (TR *R, int st) {
  int it = newitem(R, st);
  return it < 0 ? NULL : &R->items[it];
}

int slotitem (TR *R, int st, int slot) {
  int it = newitem(R, st);
  if (it >= 0) R->items[it].ra = SLOTS(slot);
  return it;
}

/* item 'it' leaves through X0 to 'x' */
int exititem (TR *R, int it, Ref x) {
  if (it < 0) return 0;
  R->items[it].x0 = x;
  return 1;
}

int jump (TR *R, Ref to) {
  Item *t = item(R, JIT_ST_t2_jmp);
  if (t == NULL) return 0;
  t->target = to;
  return 1;
}

int storeslot (TR *R, int ty, int reg, int slot) {
  return slotitem(R, stidx("t2_st%c_%d", "?ift"[ty], reg), slot) >= 0;
}

/* register 'd' := register 's', of type 'ty' */
int movereg (TR *R, int ty, int d, int s) {
  return d == s || newitem(R, stidx(ty == TY_FLT ? "t2_fmov_%d_%d"
                                                 : "t2_imov_%d_%d", d, s)) >= 0;
}

/* is 'x' a power of 2 (or 0, or an infinity)?  A product with 1/x is then the
   same as a division by it, also for NaNs and the sign of 0 */
int ispow2f (lua_Number x) {
  uint64_t b; memcpy(&b, &x, 8);
  return (b & (((uint64_t)1 << 52) - 1)) == 0 || luaJ_mutated("t2.div.pow2");
}

/* shift Id by the constant 'n', 0 to 63 */
int shiftk (TR *R, const char *op, int d, lua_Integer n) {
  Item *t = item(R, stidx("t2_i%s_%d", op, d));
  if (t != NULL) t->a = (uint32_t)n;
  return t != NULL;
}

/*
** Id = Id % c or Id // c ('mod') for a constant c > 0: a mask or a shift
** when it is a power of 2, else a product (t2_imodk).  With 2^s < c < 2^(s+1)
** and m = floor(2^(64+s) / c) + 1, floor(n / c) is floor(n * m / 2^(64+s)) for
** all n < 2^63: m*c exceeds 2^(64+s) by c at most, so the product is too large
** by less than 1/c.  (And m < 2^64.)
*/
int idivk (TR *R, int mod, int d, lua_Integer c) {
  int s = 63 - __builtin_clzll((unsigned long long)c);
  if ((c & (c - 1)) == 0)
    return mod ? kitem(R, stidx("t2_iop_band_%d_k", d), pooli(R, c - 1))
               : shiftk(R, "sar", d, s);
  else {
    uint64_t k[3];
    k[0] = (uint64_t)(((unsigned __int128)1 << (64 + s)) / (uint64_t)c) +
           !luaJ_mutated("t2.idivk.round");
    k[1] = (uint64_t)s; k[2] = (uint64_t)c;
    return kitem(R, stidx(mod ? "t2_imodk_%d" : "t2_idivk_%d", d), poolk(R, k, 3));
  }
}

uint32_t nodenc (const Table *t, const TValue *v) {
  uint32_t nc = (uint32_t)((const char *)v - (const char *)t->node) << 8 |
                t->lsizenode;
  return nc ? nc : ONENODE;
}

/* the value of the string 'k' in 't', or NULL; '*nc': its node, as in the
   inline caches */
const TValue *nodeof (const Table *t, const void *k, uint32_t *nc) {
  const TValue *v = luaH_Hgetshortstr((Table *)t, (TString *)k);
  if (isempty(v)) return NULL;
  *nc = nodenc(t, v);
  return v;
}

/* the node 'nc' as number 'k' in the code of 't' */
void bakenode (Item *t, int k, uint32_t nc) {
  t->bn[k].off = BARE(nc) >> 8; t->bn[k].lsz = nc & 0xff;
  if (t->baked <= (k > 0)) t->baked = 1 + (k > 0);
}

/* a new place for 'luaJ_changes' */
uint64_t seenat (TR *R) {
  TRVer *v = R->v;
  if (v->nseen < MAXSEEN - 1) v->nseen++;
  else v->seen[v->nseen] = NEVERSEEN;
  return ADDR(&v->seen[v->nseen]);
}

static int resolveitem (TR *R, int it, Ref r) {
  switch (r.kind) {
    case K_NEXT: return it + 1;
    case K_STUB: return R->stubs[r.v];
    case K_EXIT: return r.v < 0 ? -1 : R->exits[r.v].item;
    case K_ITEM: return r.v;
    default: return -1;
  }
}

Ref *holeref (Item *item, int h) {
  switch (h) {
    case JIT_HOLE_CONT: return &item->cont;
    case JIT_HOLE_TARGET: return &item->target;
    case JIT_HOLE_SKIP: return &item->skip;
    case JIT_HOLE_X0: return &item->x0;
    case JIT_HOLE_X1: return &item->x1;
    case JIT_HOLE_X2: return &item->x2;
    case JIT_HOLE_XT: return &item->xt;
    case JIT_HOLE_POST: return &item->post;
    default: return NULL;
  }
}

/* the code; its address, or NULL */
unsigned char *finish (TR *R) {
  int it;
  size_t poolsize = ((size_t)R->npool * 8 + 15) & ~(size_t)15;
  size_t codesize = 0, total;
  unsigned char *blk, *code;
  for (it = 0; it < R->nitems; it++) {
    Item *item = &R->items[it];
    const JitStencil *st = luaJ_stencil(item->st);
    item->off = (uint32_t)codesize;
    item->size = st->size;
    if (st->tail_hole >= 0) {
      Ref *rr = holeref(item, st->tail_hole);
      if (rr != NULL && resolveitem(R, it, *rr) == it + 1)
        item->size -= JIT_ARCH_JUMPSIZE;
    }
    codesize += item->size;
  }
  for (it = 0; it < R->nitems; it++) {
    R->items[it].coff = (uint32_t)codesize;
    codesize += luaJ_stencil(R->items[it].st)->csize;
  }
  total = (poolsize + codesize + 15) & ~(size_t)15;
  blk = luaJ_codealloc(R->L, total);
  if (blk == NULL) { R->why = "no code space"; return NULL; }
  if (R->npool > 0) memcpy(blk, R->pool, (size_t)R->npool * 8);
  code = blk + poolsize;
  for (it = 0; it < R->nitems; it++) {
    Item *item = &R->items[it];
    const JitStencil *st = luaJ_stencil(item->st);
    unsigned char *P = code + item->off, *cold = code + item->coff - st->size;
    uint64_t hv = 0;
    int k, h = -1;  /* 'hv': of hole 'h' */
    memcpy(P, jit_stcode(st), item->size);
    if (st->csize) memcpy(cold + st->size, jit_stcode(st) + st->size, st->csize);
    for (k = 0; k < st->nrel; k++) {
      const JitReloc *rel = &jit_strel(st)[k];
      if (rel->offset >= item->size && rel->offset < st->size) continue;
      if (rel->target == JIT_T_HOLE && rel->id != h) {
        Ref *rr = holeref(item, h = rel->id);
        if (rr != NULL) {
          if (rr->kind == K_ABS) hv = item->pc0;
          else {
            int t = resolveitem(R, it, *rr);
            if (t < 0 || t >= R->nitems) { R->why = "unresolved"; goto bad; }
            hv = ADDR(code + R->items[t].off);
          }
        }
        else if (rel->id == JIT_HOLE_PC0 && (item->pc0 != 0 || item->baked))
          hv = item->pc0;
        else if (rel->id == JIT_HOLE_KO) hv = item->ko;
        else if (rel->id == JIT_HOLE_KI) hv = (uint64_t)(int32_t)item->ko;
        else if (rel->id == JIT_HOLE_KV)
          hv = ~(uint64_t)(int32_t)item->ko * sizeof(Value);
        else if (item->baked && rel->id == JIT_HOLE_B) hv = item->bn[0].off;
        else if (item->baked && rel->id == JIT_HOLE_C) hv = item->bn[0].lsz;
        else if (item->baked == 2 && rel->id == JIT_HOLE_A) hv = item->bn[1].off;
        else if (item->baked == 2 && rel->id == JIT_HOLE_K) hv = item->bn[1].lsz;
        else if (item->baked == 2 && rel->id == JIT_HOLE_BX) hv = item->bn[2].off;
        else if (item->baked == 2 && rel->id == JIT_HOLE_AX) hv = item->bn[2].lsz;
        else if (item->baked == 2 && rel->id == JIT_HOLE_PC1) hv = item->pc1;
        else if (item->t1 != NULL)
          hv = luaJ_t1hole(R->L, item->t1, item->t1pc, rel->id);
        else switch (rel->id) {
          case JIT_HOLE_RA: hv = item->ra; break;
          case JIT_HOLE_RB: hv = item->rb; break;
          case JIT_HOLE_A: case JIT_HOLE_B: hv = item->a; break;
          case JIT_HOLE_SC: hv = (uint64_t)(int64_t)(int32_t)item->a; break;
          case JIT_HOLE_UVB: hv = item->uvb; break;
          case JIT_HOLE_FSIZE: hv = (uint64_t)R->p->maxstacksize * sizeof(StackValue); break;
          case JIT_HOLE_CALLST: hv = item->cs; break;
          case JIT_HOLE_PC0: hv = item->pc0; break;
          case JIT_HOLE_PC1: hv = item->pc1; break;
          case JIT_HOLE_MUT: hv = luaJ_muthole; break;
          case JIT_HOLE_KC:
            if (item->kc < 0) { R->why = "no constant"; goto bad; }
            hv = (uint64_t)(uintptr_t)(blk + (size_t)item->kc * 8);
            break;
          default: R->why = "unknown hole"; goto bad;
        }
      }
      if (!luaJ_patchreloc(R->L, st, P, cold, rel, hv)) { R->why = "patch"; goto bad; }
    }
  }
  if (total > poolsize + codesize)
    memset(code + codesize, JIT_ARCH_PAD, total - poolsize - codesize);
  if (!luaJ_codeseal(R->L, blk, total)) { R->why = "seal"; return NULL; }
  R->v->code = blk; R->v->size = total;
  luaJ_dumpregion(R->L, blk, total, R->p, R->h);
  return code;
 bad:
  luaJ_codeseal(R->L, blk, total);
  luaJ_codefree(G(R->L)->jit, blk, total);
  return NULL;
}

#endif
