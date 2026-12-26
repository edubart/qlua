/*
** $Id: ljit_r_table.c $
** Copy-and-patch JIT: TABLE family selector and helpers (normal ABI)
** See Copyright Notice in lua.h
*/

#define ljit_r_table_c
#define LUA_CORE

#include "lprefix.h"

#include <stdlib.h>
#include <string.h>

#include "lua.h"

#include "ljit.h"

#if defined(LUA_USE_JIT)

#include "ldebug.h"
#include "ldo.h"
#include "lfunc.h"
#include "lgc.h"
#include "lmem.h"
#include "lobject.h"
#include "lopcodes.h"
#include "lstate.h"
#include "ltable.h"
#include "lvm.h"

#include "ljit_emit.h"
#include "ljit_stencils.h"


/* guard 'c' unless mutation point 't1.append.<p>' drops it */
#define ok(p,c)		((c) || luaJ_mutated("t1.append." p))

/* bytes of an array part ('concretesize', ltable.c) */
#define ARRBYTES(n)	((n) * (sizeof(Value) + 1) + sizeof(unsigned))
#define NOVECTOR	_Pragma("GCC novector")

#define MAXTPLARRAY	64

/* the field 'lastfree' of large hash parts ('getlastfree', ltable.c) */
#define LASTFREE(n)	(((Node **)(n))[-1])

/* the executable's allocator, inlined as in lmem.c */
void *lrp_alloc (void *ud, void *ptr, size_t osize, size_t nsize)
                __attribute__((weak));
#define tplalloc(g,b,os,ns)  (l_likely((g)->frealloc == lrp_alloc)  \
	? lrp_alloc((g)->ud, b, os, ns) : (*(g)->frealloc)((g)->ud, b, os, ns))

/* make all nodes free ('allochash', ltable.c) */
static void clearnodes (Table *t, unsigned head) {
  unsigned i, n = sizenode(t);
  for (i = 0; i < n; i++) {
    gnext(gnode(t, i)) = 0;
    setnilkey(gnode(t, i));
    setempty(gval(gnode(t, i)));
  }
  gnode(t, 0)->u.lid = 0;
  if (head > 0) LASTFREE(t->node) = gnode(t, n);
}

/* has every node of a small hash part (without 'lastfree') a value, and
   none a key that an array part could hold?  Two or more have to be strings:
   the order of others would be seen to differ from that of the stock functions,
   which put all nodes in again; that of strings depends on the hash seed. */
static int hashfull (const Table *t) {
  int i;
  if (t->lsizenode >= 3) return 0;  /* (not worth the time) */
  for (i = 0; i < (int)sizenode(t); i++) {
    const Node *n = gnode(t, i);
    if (!ok("free", !isempty(gval(n))) ||
        !ok("intkey", keyisshrstr(n) || (t->lsizenode == 0 &&
                                         !(keyisinteger(n) && keyival(n) > 0))))
      return 0;
  }
  return 1;
}

/* do all 'n' tags stand for values?  (Eight at a time: with the lower half
   of each byte, one that is 0 borrows from the bit at its top.  Alone, since
   the vectors that GCC makes of it need a frame.) */
static __attribute__((noinline, hot)) int manyfull (const lu_byte *tag,
                                                    unsigned n) {
  unsigned long long w, bad = 0;
  unsigned i;
  for (i = 0; i < n / 8; i++) {
    memcpy(&w, tag + 8 * i, 8);
    bad |= (w & 0x0f0f0f0f0f0f0f0f) - 0x0101010101010101;
  }
  for (i = n & ~7u; i < n; i++)
    if (tagisempty(tag[i])) return 0;
  return (bad & 0x8080808080808080) == 0;
}

/*
** t[n + 1] = v, 'n' the size of the array part, when all its items have
** a value and 't' has neither a '__newindex' nor place in its hash part:
** does what 'luaV_finishset' does, without 'rehash' (ltable.c) counting the
** keys.  Keys 1 to n + 1 being all there, 'computesizes' would choose the
** smallest power of 2 that holds them, and a hash part of the size it has
** ('hashfull').  Allocates and frees as 'luaH_resize' (ltable.c) does,
** but for a new hash part: the old one stays, with every node in its place.
** Returns 0, having done nothing, in any other case.  'region': 0 in tier 1.
*/
__attribute__((noinline, hot)) int luaJ_append (lua_State *L,
    const TValue *o, lua_Integer key, const TValue *v, int region) {
  Table *t;
  unsigned i, n, size;
  Value *arr, *old;
  if (!ok("table", ttistable(o))) return 0;
  t = hvalue(o);
  n = t->asize;
  if (!ok("key", l_castS2U(key) == cast(lua_Unsigned, n) + 1u) ||
      !(isdummy(t) || hashfull(t)) ||
      !ok("mt", t->metatable == NULL ||
                (t->metatable->flags & (1u << TM_NEWINDEX))) ||
      !ok("nil", !ttisnil(v)) ||  /* creates no key */
      /* n + 1 must be an array index, <= MAXASIZE (ltable.c; no mutation
         point: only a table with 2^30 items would tell) */
      n >= (1u << 24))
    return 0;
  /* with holes (t[n] ~= nil does not exclude them) 'computesizes' may
     choose a smaller array and put the key in a hash part */
  if (n > 4) { if (!ok("hole", manyfull(getArrTag(t, 0), n))) return 0; }
  else for (i = 0; i < n; i++)
    if (!ok("hole", !tagisempty(*getArrTag(t, i)))) return 0;
  size = (n == 0) ? 1u : 2u << (31 - __builtin_clz(n));  /* > n */
  /* a region has fewer GC points: tier 1 goes on when one is due */
  if (region && G(L)->GCdebt <= (l_mem)ARRBYTES(size) &&
      !luaJ_mutated("t2.grow.gc")) return 0;
  arr = cast(Value *, tplalloc(G(L), NULL, 0, ARRBYTES(size)));
  if (arr == NULL) return 0;  /* ('rehash' collects, or raises an error) */
  G(L)->GCdebt -= (l_mem)ARRBYTES(size);
  arr += size;
  old = t->array;
  t->array = arr; t->asize = size;
  if (n <= 4) {  /* without calls */
    lu_byte *tag = getArrTag(t, 0);
    const lu_byte *oldtag = cast(lu_byte *, old) + sizeof(unsigned);
    if (size < 4) tag[0] = tag[size - 1] = LUA_VEMPTY;
    else {  /* 4 or 8 */
      memset(tag, LUA_VEMPTY, 4); memset(tag + size - 4, LUA_VEMPTY, 4);
    }
    NOVECTOR for (i = 0; i < n; i++) {
      arr[-1 - (int)i] = old[-1 - (int)i];
      tag[i] = oldtag[i];
    }
  }
  else {
    memcpy(arr - n, old - n, ARRBYTES(n));
    memset(getArrTag(t, n), LUA_VEMPTY, size - n);
  }
  *lenhint(t) = size / 2u;
  if (n > 0) luaM_freemem(L, old - n, ARRBYTES(n));
  obj2arr(t, n, v);
  if (!luaJ_mutated("t1.append.barrier"))
    luaC_barrierback(L, obj2gco(t), v);
  return 1;
}


/* the same for a table without a metatable: item 'u' (from 0 on) is 0 then.  -1: its
   place is in the hash part, as may be those of more like it */
int luaJ_growitem (lua_State *L, Table *t, lua_Unsigned u) {
  TValue o, v;
  val_(&o).gc = obj2gco(t); settt_(&o, ctb(LUA_VTABLE));
  setivalue(&v, 0);
  if (luaJ_append(L, &o, l_castU2S(u + 1u), &v, 1)) return 1;
  return (u == t->asize && (isdummy(t) || hashfull(t))) ? 0 : -1;
}


/* a node for the short string 'k', which is not there, among 'mask' + 1 nodes of
   which those from 'top' on are taken.  As 'insertkey' (ltable.c) */
static inline Node *newnode (Node *node, unsigned mask, TString *k, Node **top) {
  Node *mp = node + (k->hash & mask);
  if (!keyisnil(mp)) {
    Node *f = *top, *o = node + (keystrval(mp)->hash & mask);
    while (!keyisnil(--f)) ;
    *top = f;
    if (o != mp) {  /* 'mp' is not in its main position: it moves */
      while (o + gnext(o) != mp) o += gnext(o);
      gnext(o) = cast_int(f - o);
      *f = *mp;
      if (gnext(mp) != 0) { gnext(f) += cast_int(mp - f); gnext(mp) = 0; }
    }
    else {
      if (gnext(mp) != 0) gnext(f) = cast_int(mp + gnext(mp) - f);
      gnext(mp) = cast_int(f - mp);
      mp = f;
    }
  }
  mp->u.key_tt = ctb(LUA_VSHRSTR);
  keyval(mp).gc = obj2gco(k);
  return mp;
}

/*
** t[key] = v, 'key' a short string that is not in 't', if there is no '__newindex'
** and all keys are short strings with a value.  In up to four nodes with a free one
** as 'insertkey' (ltable.c); into full ones as 'rehash', which takes twice as many
** and puts all in one after the other, but without counting them.  Returns 0, having
** done nothing, in any other case.
*/
#define NODEHEAD(l)	((l) >= 3 ? sizeof(Node *) : 0)  /* 'Limbox' */
#define NODEBYTES(l)	(sizeof(Node) * twoto(l) + NODEHEAD(l))
static int newfield (lua_State *L, Table *t, const TValue *key, const TValue *v) {
  Node *n, *top = NULL, *old = t->node;
  int l = isdummy(t) ? 0 : t->lsizenode + 1;
  unsigned i, size = twoto(l) / 2;
  char *b;
  if (l > 24 || !ok("smt", t->metatable == NULL ||
                       (t->metatable->flags & (1u << TM_NEWINDEX)))) return 0;
  for (i = 0; i < size; i++)
    if (keyisnil(old + i) && size <= 4) top = old + size;
    else if (!ok("sfull", !isempty(gval(old + i))) ||
             !ok("sall", keyisshrstr(old + i)) ||
             !ok("sthere", keystrval(old + i) != tsvalue(key))) return 0;
  if (top == NULL) {
    b = (char *)tplalloc(G(L), NULL, 0, NODEBYTES(l));
    if (b == NULL) return 0;  /* ('rehash' collects, or raises an error) */
    G(L)->GCdebt -= (l_mem)NODEBYTES(l);
    t->node = (Node *)(b + NODEHEAD(l));
    t->lsizenode = cast_byte(l);
    setnodummy(t);
    clearnodes(t, 0);
    top = t->node + twoto(l);
    for (i = 0; i < size; i++) {
      n = newnode(t->node, twoto(l) - 1, keystrval(old + i), &top);
      setobj(L, gval(n), gval(old + i));
    }
    if (size > 0) luaM_freemem(L, (char *)old - NODEHEAD(l - 1), NODEBYTES(l - 1));
  }
  n = newnode(t->node, sizenode(t) - 1u, tsvalue(key), &top);
  if (!luaJ_mutated("t1.newfield.lid")) gnode(t, 0)->u.lid = 0;  /* another layout */
  if (t->lsizenode >= 3) LASTFREE(t->node) = top;
  setobj(L, gval(n), v);
  invalidateTMcache(t);
  luaC_barrierback(L, obj2gco(t), key);
  if (!luaJ_mutated("t1.append.sbarrier")) luaC_barrierback(L, obj2gco(t), v);
  return 1;
}


/*
** Layouts.  All tables with the same strings as keys at the same nodes can have
** the same number, in their first node: one comparison then tells where the
** fields of a table are.  A new hash part has none ('allochash'), a key that is
** put into a node takes the number away ('insertkey', 'T_NEWKEY', 'revive'), and copies of
** a template have that of the template.
** (Nodes with other keys, or with dead ones, count as free: nothing is said of
** them.  A string may die: then its number means whatever has its address, and
** no table with that number has it as a key.)
*/
#define LIDBITS	4	/* log2 of the most nodes */
#define MAXLIDS	1024
#define MAXMISSES	100
typedef struct JitLid {
  unsigned short next;  /* with the same hash */
  lu_byte lsize, misses;  /* tables that a region took to have it */
  const void *key[1 << LIDBITS];
} JitLid;
#define KEYOF(n)	(keyisshrstr(n) ? (const void *)keystrval(n) : NULL)

/* the table 't' of a region has not the number 'want': has it that layout? */
int luaJ_h_haslid (lua_State *L, Table *t, int want) {
  JitLid *y = &((JitHint *)(void *)G(L)->jit)->lids[want];
  unsigned k = 0;
  if (!isdummy(t) && t->lsizenode == y->lsize && gnode(t, 0)->u.lid == 0)
    while (KEYOF(gnode(t, k)) == y->key[k])
      if (++k == sizenode(t)) { gnode(t, 0)->u.lid = (unsigned short)want; return 1; }
  if (y->misses < MAXMISSES) y->misses++;
  return 0;
}

/* the number of the layout of 't', or 0 */
int luaJ_givelid (lua_State *L, Table *t) {
  JitHint *h = (JitHint *)(void *)G(L)->jit;
  JitLid y;
  unsigned k, id, n = sizenode(t), x = n;
  if (isdummy(t) || t->lsizenode > LIDBITS) return 0;
  if ((id = gnode(t, 0)->u.lid) != 0) return cast_int(id);
  memset(&y, 0, sizeof(y));
  y.lsize = t->lsizenode;
  for (k = 0; k < n; k++) {
    y.key[k] = KEYOF(gnode(t, k));
    x = x * 31 + (unsigned)((uintptr_t)y.key[k] >> 4);
  }
  x = (x ^ x >> 8 ^ x >> 16) & 255;
  for (id = h->lidof[x]; id != 0; id = h->lids[id].next)
    if (h->lids[id].lsize == y.lsize &&
        memcmp(h->lids[id].key, y.key, sizeof(y.key)) == 0) break;
  if (id == 0) {
    if (h->lids == NULL) h->lids = (JitLid *)calloc(MAXLIDS, sizeof(JitLid));
    if (h->lids == NULL || h->nlids + 1 >= MAXLIDS) return 0;
    y.next = h->lidof[x];
    h->lids[id = ++h->nlids] = y;
    h->lidof[x] = (unsigned short)id;
  }
  gnode(t, 0)->u.lid = (unsigned short)id;
  return cast_int(id);
}

/* does layout 'id' have the string 'key' where the inline cache 'nc' says? */
int luaJ_lidhas (lua_State *L, int id, uint32_t off, unsigned lsize, const void *key) {
  const JitLid *y = &((JitHint *)(void *)G(L)->jit)->lids[id];
  return y->lsize == lsize && y->key[off / sizeof(Node)] == key;
}

/* the number of the layout of 't' if the string 'key' is not in it; or MAXLIDS,
   which no table has.  (One without a number gets none: that would change what
   'luaJ_lidof' answers.) */
int luaJ_lidlacks (lua_State *L, const Table *t, const void *key) {
  int k, id = gnode(t, 0)->u.lid;
  for (k = 0; id > 0 && k < 1 << LIDBITS; k++)
    if (((JitHint *)(void *)G(L)->jit)->lids[id].key[k] == key &&
        !luaJ_mutated("t2.class.lidkey")) return MAXLIDS;
  return id > 0 ? id : MAXLIDS;
}

/* the layout with the string 'key' where the inline cache ('off', 'lsize') says, if
   all others with it there only lack keys of that one (tables that still grow
   into it); or 0 */
int luaJ_lidof (lua_State *L, uint32_t off, unsigned lsize, const void *key) {
  const JitHint *h = (JitHint *)(void *)G(L)->jit;
  int id, k, best = 0;
  for (id = cast_int(h->nlids); id > 0; id--) {
    int more = 0, less = 0;
    if (!luaJ_lidhas(L, id, off, lsize, key)) continue;
    for (k = 0; best > 0 && k < 1 << LIDBITS; k++) {
      const void *x = h->lids[id].key[k], *y = h->lids[best].key[k];
      more |= x != y && x != NULL;
      less |= x != y && y != NULL;
    }
    if (more && less) return 0;
    if (more || best == 0) best = id;
  }
  return h->lids != NULL && h->lids[best].misses < MAXMISSES ? best : 0;
}



/* 'tpl' has room for 'nh' > 0 nodes: they get free, and its sizes */
static void tplsizes (JitTpl *tpl, unsigned nh) {
  tpl->abytes = (tpl->t.asize > 0) ? (unsigned)ARRBYTES(tpl->t.asize) : 0;
  if (nh > 0) {
    tpl->t.node = (Node *)(tpl + 1) + 1;  /* (one for 'lastfree') */
    tpl->t.lsizenode = cast_byte(luaO_ceillog2(nh));
    setnodummy(&tpl->t);
    tpl->nbytes = (unsigned)(luaH_size(&tpl->t) - sizeof(Table)) - tpl->abytes;
    tpl->nhead = tpl->nbytes - nh * (unsigned)sizeof(Node);
    clearnodes(&tpl->t, tpl->nhead);
  }
  tpl->total = (unsigned)sizeof(Table) + tpl->abytes + tpl->nbytes;
}

/* 't' gets the key 1: if it is the last copy of a template with late keys, their
   place makes lists, too, which these keys only slow down */
static void unlate (lua_State *L, const TValue *t) {
  const JitHint *h = (const JitHint *)(const void *)G(L)->jit;
  const JitCopy *c = &h->copy[h->ncopy];
  if (ttistable(t) && c->t == hvalue(t) && c->tpl->base != c->tpl &&
      !luaJ_mutated("t1.unlate")) {
    c->tpl->base->more = NULL;
    c->tpl->base->made = MAXLATE;  /* (for good) */
  }
}

/* has 't' the keys of template 'tpl', at the same places, and no others? */
static int likecopy (const Table *t, const JitTpl *tpl) {
  unsigned k;
  if (t->asize > 0 || isdummy(&tpl->t) || t->lsizenode != tpl->t.lsizenode)
    return 0;
  for (k = 0; k < sizenode(t); k++) {
    const Node *n = gnode(t, k), *o = gnode(&tpl->t, k);
    if (n->u.key_tt != o->u.key_tt || gnext(n) != gnext(o) ||
        (!keyisnil(n) && keyval(n).gc != keyval(o).gc)) return 0;
  }
  return 1;
}

/* a template like 'tpl' with the keys of 't' and 'key' (NULL: with none, but the room
   of 't').  Or NULL */
static JitTpl *morekeys (lua_State *L, JitTpl *tpl, const Table *t,
                         const TValue *key) {
  JitTpl *base = tpl->base, *c;
  Table *st;
  TValue one;
  unsigned k, n = isdummy(t) ? 0 : sizenode(t);
  st = luaH_new(L);
  sethvalue2s(L, L->top.p, st);  /* (as long as the template lives, it keeps the */
  L->top.p++;                    /*  names: others at their addresses are not they) */
  setivalue(&one, 1);
  luaH_resize(L, st, 0, n);
  if (n > 0 && key != NULL) memcpy(st->node, t->node, n * sizeof(Node));
  for (k = 0; k < n; k++)
    if (!keyisnil(gnode(st, k))) setobj(L, gval(gnode(st, k)), &one);
  if (key != NULL) {
    if (n >= 8) LASTFREE(st->node) = st->node + (LASTFREE(t->node) - t->node);
    luaH_set(L, st, key, &one);
  }
  n = sizenode(st);
  for (c = base->next; c != NULL; c = c->next)
    if (c->base == base && likecopy(st, c)) { L->top.p--; return c; }
  c = (JitTpl *)calloc(1, sizeof(JitTpl) + (n + 1) * sizeof(Node));
  if (c != NULL) {
    c->t = tpl->t; c->base = base;
    tplsizes(c, n);
    memcpy(c->t.node, st->node, n * sizeof(Node));
    for (k = 0; k < n; k++) {
      const Node *o = gnode(&c->t, k);
      if (!keyisnil(o) && strncmp(getshrstr(keystrval(o)), "__", 2) == 0)
        invalidateTMcache(&c->t);  /* (regions store to it without that) */
      setempty(gval(gnode(&c->t, k)));
    }
    if (n >= 8) LASTFREE(c->t.node) = c->t.node + (LASTFREE(st->node) - st->node);
    c->next = base->next; base->next = c;
    setpvalue(&one, c);
    luaH_set(L, hvalue(&G(L)->l_registry), &one, s2v(L->top.p - 1));
    luaC_barrierback(L, gcvalue(&G(L)->l_registry), s2v(L->top.p - 1));
    luaJ_givelid(L, &c->t);
  }
  L->top.p--;
  return c;
}

typedef struct TplKey { JitTpl *tpl, *c; const TValue *key; } TplKey;
static void tplkey (lua_State *L, void *ud) {
  TplKey *u = (TplKey *)ud;
  u->c = morekeys(L, u->tpl, &u->tpl->t, u->key);
}

/* 'tpl' with the new key 'key' (a name), or without any (NULL): the tables of a region get it before anyone
   sees them.  NULL: there is none.  (The frames of inlined functions are not there
   yet when a region is compiled, and what they hold may be behind the top: nothing is
   collected, and the slot of 'morekeys' stays as it was) */
JitTpl *luaJ_tplkey (lua_State *L, const JitTpl *tpl, TString *key) {
  global_State *g = G(L);
  StkId top = L->top.p;
  StackValue old = *L->ci->top.p;
  lu_byte stop = g->gcstopem;
  TValue k;
  TplKey u;
  if (tpl->t.asize > 0 || (!isdummy(&tpl->t) && sizenode(&tpl->t) > MAXTPLNODES / 2))
    return NULL;
  if (key != NULL) setsvalue(L, &k, key);
  u.tpl = (JitTpl *)(uintptr_t)tpl; u.c = NULL; u.key = key != NULL ? &k : NULL;
  L->top.p = L->ci->top.p; g->gcstopem = 1;
  luaD_rawrunprotected(L, tplkey, &u);  /* (no memory: no new one) */
  *L->ci->top.p = old;
  L->top.p = top; g->gcstopem = stop;
  return u.c;
}

/*
** 't' gets the new key 'key'.  If it is one of the last copies of a template, and each
** one before got the same keys in the same order, the next copies have these, too, as
** 'more', without values and at the places that the stock functions give them: they need
** not grow then, and have their fields at the same places.  (Were it only most of them,
** the others would list their fields in another order than stock Lua.)
** (The strings in 'late' may be freed: only those that 't' has are used.)
*/
static __attribute__((noinline)) void latekey (lua_State *L, const Table *t,
                                               TString *key) {
  const JitHint *h = (const JitHint *)(const void *)G(L)->jit;
  const JitTpl *more;
  JitTpl *tpl;
  unsigned i, k, j = 0;
  for (i = 0; i < NCOPIES && h->copy[i].t != t; i++) ;
  if (i == NCOPIES || (tpl = h->copy[i].tpl)->made == MAXLATE || tpl->base != tpl ||
      tpl->more != NULL || (t->asize | tpl->t.asize) > 0) return;
  for (k = 0; k < sizenode(t); k++) {
    const Node *n = gnode(t, k);
    if (isempty(gval(n))) continue;
    if (!keyisshrstr(n) || keystrval(n) == key) return;
    j++;
  }
  for (k = 0; k < tpl->n; k++)  /* all those of the constructor? */
    if (isempty(luaH_Hgetshortstr(cast(Table *, t), keystrval(gnode(&tpl->t, tpl->at[k])))) &&
        !luaJ_mutated("t1.latekey.all")) return;
  if ((j -= tpl->n) >= MAXLATEKEYS) return;
  if (tpl->late[j] == NULL) tpl->late[j] = key;
  else if (tpl->late[j] != key && !luaJ_mutated("t1.latekey.order")) return;
  tpl->nlate[j]++;
#define EACH(j,made)  ((j) < MAXLATEKEYS && (tpl->nlate[j] >= (made) ||  \
                       (luaJ_mutated("t1.latekey.each") && tpl->nlate[j] > 0)))
  if (tpl->made < 8 || EACH(j + 1, tpl->made - 1)) return;
  for (k = 0; k <= j; k++) {  /* and 't' has them (it may be another table there) */
    for (i = 0; i < sizenode(t) && k < j &&
         (isempty(gval(gnode(t, i))) || keystrval(gnode(t, i)) != tpl->late[k]); i++) ;
    if (!EACH(k, tpl->made) || i == sizenode(t)) return;
  }
  for (k = 0; k < j; k++) {  /* (one that got a key twice may stand for one without) */
    for (i = 0; i < sizenode(t); i++)
      if (!isempty(gval(gnode(t, i))) && keystrval(gnode(t, i)) == tpl->late[k]) break;
    if (i == sizenode(t)) return;
  }
  for (more = tpl, k = 0; k <= j; k++) {
    const JitTpl *c = luaJ_tplkey(L, more, (TString *)(uintptr_t)tpl->late[k]);
    if (c == NULL) break;
    more = c;
  }
  if (more != tpl) tpl->more = (JitTpl *)(uintptr_t)more;
}


unsigned long luaJ_changes = 1;
void luaJ_changed (Table *t) {
  t->flags &= cast_byte(~WATCHED);
  __atomic_fetch_add(&luaJ_changes, 1, __ATOMIC_RELAXED);
}


/* The collector makes a key without a value dead, also in a table that its
   constructor still fills.  When 'key' comes (back), it gets its old node, so
   that tables from one place keep their fields at the same places.  (A dead key may
   be another string, which had this address: as elsewhere, a key that is not at
   its own place must not be where other keys begin to look) */
#define NOTHOME(t,n)  (!isempty(gval(n)) && (!keyisshrstr(n) ||  \
    gnode(t, lmod(keystrval(n)->hash, sizenode(t))) != (n)))
static void revive (lua_State *L, Table *t, const TValue *key) {
  Node *n = gnode(t, lmod(tsvalue(key)->hash, sizenode(t))), *m;
  if (NOTHOME(t, n) && !luaJ_mutated("t1.revive.from")) return;
  for (m = NULL;; m = n, n += gnext(n)) {
    if (n->u.key_val.gc == gcvalue(key)) {  /* (alive: a dead one may follow) */
      if (!keyisdead(n) || luaJ_mutated("t1.revive")) return;
      while (m != NULL && gnext(m) != 0 && !luaJ_mutated("t1.revive.rest"))
        /* (begins one in the rest here?) */
        if (m += gnext(m), m != n && !isempty(gval(m)) && (!keyisshrstr(m) ||
            gnode(t, lmod(keystrval(m)->hash, sizenode(t))) == n)) return;
      setnodekey(n, key);
      if (!luaJ_mutated("t1.revive.lid")) gnode(t, 0)->u.lid = 0;
      luaC_barrierback(L, obj2gco(t), key);
      return;
    }
    if (gnext(n) == 0) return;
  }
}


/* the templates mostly come here with a key that is not there: in a small table it
   need not be looked for again */
#define newsmall(o,key,val)  \
	(ttistable(o) && hvalue(o)->lsizenode <= 2 &&  \
	 ok("snil", !ttisnil(val)) && newfield(L, hvalue(o), key, val))

/* 'luaV_finishset' for 'luaJ_h_tabslow', or the frame of the '__newindex'
   function */
#define finishset(o,key,val)  \
  { if (hres == HNOTFOUND && ok("skey", ttisshrstring(key)) &&  \
        newfield(L, hvalue(o), key, val)) ;  \
    else if (hres == HNOTATABLE || hvalue(o)->metatable == NULL ||  \
        (nci = luaJ_mmset(L, ci, o, key, val, cont)) == NULL)  \
      luaV_finishset(L, o, key, val, hres);  \
    prot = 1; }

/* parts of the cases of 'luaJ_h_tabslow': the operand RK(C); nothing found in
   'o'; the end of a store */
#define RKC	(TESTARG_k(i) ? k + GETARG_C(i) : s2v(base + GETARG_C(i)))
#define MMGET(o,key)  \
  if (tagisempty(tg)) {  \
    nci = luaJ_mmget(L, ci, o, key, ra, tg, cont);  \
    prot = 1;  \
  }
#define SETEND(o,key)  \
  if (hres == HOK) luaV_finishfastset(L, o, rc);  \
  else finishset(o, key, rc)


/* is there a free node?  (As 'getfreepos', ltable.c) */
static int hasfree (const Table *t) {
  Node *n = t->lsizenode >= 3 ? LASTFREE(t->node) : t->node + sizenode(t);
  if (isdummy(t)) return 0;
  while (n > t->node)
    if (keyisnil(--n)) {
      if (t->lsizenode >= 3) LASTFREE(t->node) = n + 1;
      return 1;
    }
  return 0;
}

/*
** t[key] = v for a region that did not find the key and goes on after this; or 0,
** with nothing done: tier 1 does it.  Nothing here calls a function, collects or
** raises an error, no array gets smaller, and an integer takes the
** node of no name or object, also not that of a dead one, which the region may still read: a new
** key goes into a free node, or where 'newfield' puts it.
*/
int luaJ_newitem (lua_State *L, Table *t, const TValue *key, const TValue *v) {
  int hres, name = ttisshrstring(key), small = (t->lsizenode <= 2), room = 0;
  if (ttisnil(key) || ttisfloat(key) ||
      isextstr(key) ||  /* ('luaH_finishset' would use the stack above 'top') */
      !(t->metatable == NULL || (t->metatable->flags & (1u << TM_NEWINDEX)) ||
        luaJ_mutated("t2.new.mt"))) return 0;
  if (ttisnil(v)) {  /* no new key */
    TValue o;
    return tagisempty(luaH_get(t, key, &o));
  }
  if (name || ttisinteger(key)) {  /* its node ('mainpositionTV') may be free */
    const Node *mp = gnode(t, name ? lmod(tsvalue(key)->hash, sizenode(t)) :
                           l_castS2U(ivalue(key)) % ((sizenode(t) - 1u) | 1u));
    if (!name && !keyisnil(mp) && !keyisinteger(mp) &&
        !luaJ_mutated("t2.new.move")) return 0;
    room = isempty(gval(mp)) && !isdummy(t);
  }
  if (name && t->lsizenode >= JIT_HINTSIZE) {
    JitHint *h = (JitHint *)(void *)G(L)->jit;
    h->node = t->node; h->mask = sizenode(t) - 1u;
  }
  room = room || hasfree(t);
  if (name && (small || !room)) {
    if (G(L)->GCdebt <= (l_mem)NODEBYTES(t->lsizenode + 1) &&
        !luaJ_mutated("t2.new.gc")) return 0;
    if (newfield(L, t, key, v)) return 1;
  }
  if (!room && !luaJ_mutated("t2.new.free")) return 0;
  hres = luaH_pset(t, key, cast(TValue *, v));
  if (hres != HOK) {
    luaH_finishset(L, t, key, cast(TValue *, v), hres);
    invalidateTMcache(t);
  }
  luaC_barrierback(L, obj2gco(t), v);
  return 1;
}


/*
** t[key] = v for a region that goes on after it; or 0, with nothing done: tier 1
** does it.  As 'luaJ_newitem', but the key may have a value
*/
int luaJ_setitem (lua_State *L, Table *t, lua_Integer key, const TValue *v) {
  TValue o;
  lua_Unsigned u = l_castS2U(key) - 1u;
  int in = u < t->asize;
  if (tagisempty(luaH_getint(t, key, &o))) {
    if (!(t->metatable == NULL || (t->metatable->flags & (1u << TM_NEWINDEX)) ||
          luaJ_mutated("t2.val.setmt"))) return 0;
    if (ttisnil(v)) return 1;
    if (!in) {
      TValue k;
      val_(&o).gc = obj2gco(t); settt_(&o, ctb(LUA_VTABLE));
      if (u == t->asize && luaJ_append(L, &o, key, v, 1)) return 1;
      setivalue(&k, key);
      return luaJ_newitem(L, t, &k, v);
    }
  }
  if (in) obj2arr(t, u, v);
  else luaH_setint(L, t, key, (TValue *)(uintptr_t)v);
  luaC_barrierback(L, obj2gco(t), v);
  return 1;
}

/* the same for a key that is an object.  (A WATCHED table: tier 1 tells it) */
int luaJ_setkey (lua_State *L, Table *t, GCObject *key, const TValue *v) {
  TValue k, o;
  if (t->flags & WATCHED && !luaJ_mutated("t2.val.setkwatch")) return 0;
  setgcovalue(L, &k, key);
  if (tagisempty(luaH_get(t, &k, &o))) return luaJ_newitem(L, t, &k, v);
  luaH_set(L, t, &k, (TValue *)(uintptr_t)v);
  luaC_barrierback(L, obj2gco(t), v);
  return 1;
}

/*
** Slow path of every table get/set stencil (GETTABUP, GETTABLE, GETI,
** GETFIELD, SELF, SETTABUP, SETTABLE, SETI, SETFIELD), TAIL-called with
** the stencil signature (JIT_PN, like 'luaJ_h_callslow'), so that
** the stencils' fast paths need no stack frame.  The stencil has done
** 'savestate' (savedpc = PC1, L->top = ci->top); the instruction is
** savedpc[-1].  Its fast attempts have no visible side effects, so this
** does the whole instruction from scratch, exactly as its case in
** luaV_execute (lvm.c), then the 'Protect' tail: reload base, poll the
** trap when luaV_finishget/luaV_finishset ran (lvm.c's Protect covers
** only those; with hooks on: exit before pc+1 = savedpc, X1), go on at
** 'cont' (the stencil's CONT).
*/
uintptr_t luaJ_h_tabslow (lua_State *L, CallInfo *ci, StkId base,
                          void *cont) {
  Instruction i = ci->u.l.savedpc[-1];
  LClosure *cl = clLvalue(s2v(ci->func.p));
  TValue *k = cl->p->k;
  StkId ra = base + GETARG_A(i);
  lu_byte tg;
  int hres;
  int prot = 0;  /* a 'Protect'-ed call ran (lvm.c's 'updatetrap') */
  CallInfo *nci = NULL;  /* a metamethod to run (ljit_r_mm.c) */
  switch (GET_OPCODE(i)) {
    case OP_GETTABUP: {
      TValue *upval = cl->upvals[GETARG_B(i)]->v.p;
      TValue *rc = k + GETARG_C(i);
      luaV_fastget(upval, tsvalue(rc), s2v(ra), luaH_getshortstr, tg);
      MMGET(upval, rc)
      break;
    }
    case OP_GETTABLE: {
      TValue *rb = s2v(base + GETARG_B(i));
      TValue *rc = s2v(base + GETARG_C(i));
      if (ttisinteger(rc)) {
        luaV_fastgeti(rb, ivalue(rc), s2v(ra), tg);
      }
      else
        luaV_fastget(rb, rc, s2v(ra), luaH_get, tg);
      MMGET(rb, rc)
      break;
    }
    case OP_GETI: {
      TValue *rb = s2v(base + GETARG_B(i));
      int c = GETARG_C(i);
      luaV_fastgeti(rb, c, s2v(ra), tg);
      if (tagisempty(tg)) {
        TValue key;
        setivalue(&key, c);
        nci = luaJ_mmget(L, ci, rb, &key, ra, tg, cont); prot = 1;
      }
      break;
    }
    case OP_GETFIELD: case OP_SELF: {
      TValue *rb = s2v(base + GETARG_B(i));
      TValue *rc = k + GETARG_C(i);
      if (GET_OPCODE(i) == OP_SELF) setobj2s(L, ra + 1, rb);
      luaV_fastget(rb, tsvalue(rc), s2v(ra), luaH_getshortstr, tg);
      MMGET(rb, rc)
      break;
    }
    case OP_SETTABUP: {
      TValue *upval = cl->upvals[GETARG_A(i)]->v.p;
      TValue *rb = k + GETARG_B(i);
      TValue *rc = RKC;
      luaV_fastset(upval, tsvalue(rb), rc, hres, luaH_psetshortstr);
      SETEND(upval, rb)
      break;
    }
    case OP_SETTABLE: {
      TValue *rb = s2v(base + GETARG_B(i));
      TValue *rc = RKC;
      if (ttisinteger(rb)) {
        if (luaJ_append(L, s2v(ra), ivalue(rb), rc, 0))
          { prot = !luaJ_mutated("t1.append.poll"); break; }
        if (ivalue(rb) == 1) unlate(L, s2v(ra));
        luaV_fastseti(s2v(ra), ivalue(rb), rc, hres);
      }
      else {
        if (ttisshrstring(rb) && ttistable(s2v(ra)) &&
            hvalue(s2v(ra))->lsizenode >= JIT_HINTSIZE) {
          JitHint *h = (JitHint *)(void *)G(L)->jit;
          h->node = hvalue(s2v(ra))->node;
          h->mask = sizenode(hvalue(s2v(ra))) - 1u;
        }
        if (ttisshrstring(rb) && newsmall(s2v(ra), rb, rc)) { prot = 1; break; }
        luaV_fastset(s2v(ra), rb, rc, hres, luaH_pset);
      }
      SETEND(s2v(ra), rb)
      break;
    }
    case OP_SETI: {
      int b = GETARG_B(i);
      TValue *rc = RKC;
      if (luaJ_append(L, s2v(ra), b, rc, 0))
        { prot = !luaJ_mutated("t1.append.poll"); break; }
      if (b == 1) unlate(L, s2v(ra));
      luaV_fastseti(s2v(ra), b, rc, hres);
      if (hres == HOK)
        luaV_finishfastset(L, s2v(ra), rc);
      else {
        TValue key;
        setivalue(&key, b);
        finishset(s2v(ra), &key, rc);
      }
      break;
    }
    case OP_SETFIELD: {
      TValue *rb = k + GETARG_B(i);
      TValue *rc = RKC;
      if (ttistable(s2v(ra)) && !ttisnil(rc)) {
        revive(L, hvalue(s2v(ra)), rb);
        latekey(L, hvalue(s2v(ra)), tsvalue(rb));
      }
      if (newsmall(s2v(ra), rb, rc)) { prot = 1; break; }
      luaV_fastset(s2v(ra), tsvalue(rb), rc, hres, luaH_psetshortstr);
      SETEND(s2v(ra), rb)
      break;
    }
    default: lua_assert(0);
  }
  if (nci != NULL) {
    JitCont entry = (JitCont)ci_func(nci)->p->jit_entry;
    JIT_CONTINUE(entry, luaJ_h_tabslow, nci, nci->func.p + 1, NULL);
  }
  base = ci->func.p + 1;  /* 'Protect' */
  /* only after luaV_finishget/finishset, as lvm.c: a hit of the fast
     path there does not refresh the interpreter's trap */
  if ((prot || luaJ_mutated("t1.tabslow.protonly")) && luaJ_trapped(L, ci))
    return (uintptr_t)ci | J_INTERP;  /* before pc+1 (X1), as savedpc is */
  { JIT_CONTINUE((JitCont)cont, luaJ_h_tabslow, ci, base, NULL); }
}


#undef ok


/*
** GC barrier of a fast table set ('luaC_barrierback' with the barrier
** needed), TAIL-called so that the stencil needs no frame; 'cont' is
** the stencil's CONT.  luaC_barrierback_ only marks: no GC step, no
** stack movement, nothing to poll.
*/
uintptr_t luaJ_h_tabbarrier (lua_State *L, CallInfo *ci, StkId base,
                             Table *h, void *cont) {
  luaC_barrierback_(L, obj2gco(h));
  { JIT_CONTINUE((JitCont)cont, luaJ_h_tabbarrier, ci, base, NULL, NULL); }
}


/* an array part for 't', which has none */
static void newarray (lua_State *L, Table *t, unsigned na) {
  Value *a = cast(Value *, luaM_malloc_(L, ARRBYTES(na), 0));
  t->array = a + na;  /* between values and tags */
  *lenhint(t) = na / 2u;
  memset(getArrTag(t, 0), LUA_VEMPTY, na);
  t->asize = na;
}

/*
** SETLIST needs 'na' items in the array part ('luaH_resizearray').  A hash
** part of one node stays: it would get the same key again, unless that goes
** to the array.
*/
void luaJ_h_growlist (lua_State *L, Table *t, unsigned na) {
  /* (no "table overflow": all items were on the stack) */
  if ((t->asize == 0 || luaJ_mutated("t1.list.size")) &&
      (t->lsizenode == 0 || luaJ_mutated("t1.list.hash")) &&
      (!keyisinteger(gnode(t, 0)) || luaJ_mutated("t1.list.int")))
    newarray(L, t, na);
  else luaH_resizearray(L, t, na);
}

/*
** OP_NEWTABLE: 'luaH_new', the table in 'ra', then 'luaH_resize'.  (An
** array part alone is made directly: most others have a template.)
*/
void luaJ_h_newtable (lua_State *L, StkId ra, unsigned nh, unsigned na) {
  Table *t = luaH_new(L);  /* memory allocation */
  sethvalue2s(L, ra, t);
  if (nh > 0) luaH_resize(L, t, na, nh);  /* idem */
  else if (na > 0) newarray(L, t, na);
}


/*
** The table of 'tpl', if it can be made without a collection: one that is
** due ('luaC_condGC' after OP_NEWTABLE) or memory that is short are for
** the stock way (NULL, and nothing has happened).
*/
Table *luaJ_h_newtpl (lua_State *L, JitTpl *tpl) {
#if defined(HARDMEMTESTS) || defined(EMERGENCYGCTESTS)
  UNUSED(L); UNUSED(tpl);
  return NULL;  /* (these collect at every allocation) */
#else
  global_State *g = G(L);
  l_mem total = tpl->total;
  Table *t;
  char *a = NULL, *n = NULL;
  lu_byte *tag;
  unsigned i;
  if (l_unlikely(g->GCdebt <= total &&
                 !luaJ_mutated("t1.newtpl.gcdue")))
    return NULL;
  t = (Table *)tplalloc(g, NULL, LUA_TTABLE, sizeof(Table));
  if (l_unlikely(t == NULL)) return NULL;
  *t = tpl->t;
  if (tpl->abytes > 0) {
    a = (char *)tplalloc(g, NULL, 0, tpl->abytes);
    if (l_unlikely(a == NULL)) goto nomem;
    t->array = (Value *)a + t->asize;  /* between values and tags */
    *lenhint(t) = t->asize / 2u;
    tag = getArrTag(t, 0);
    NOVECTOR _Pragma("GCC unroll 1")
    for (i = 0; i < tpl->t.asize; i++) tag[i] = LUA_VEMPTY;
  }
  if (tpl->nbytes > 0) {
    n = (char *)tplalloc(g, NULL, 0, tpl->nbytes);
    if (l_unlikely(n == NULL)) goto nomem;
    t->node = (Node *)(n + tpl->nhead);
    if (sizenode(t) == 2) memcpy(t->node, tpl->t.node, 2 * sizeof(Node));
    else if (sizenode(t) == 4) memcpy(t->node, tpl->t.node, 4 * sizeof(Node));
    else memcpy(t->node, tpl->t.node, tpl->nbytes - tpl->nhead);
    if (tpl->nhead > 0)
      LASTFREE(t->node) = t->node + (LASTFREE(tpl->t.node) - tpl->t.node);
  }
  g->GCdebt -= total;
  t->marked = luaC_white(g);  /* 'luaC_newobj' */
  t->next = g->allgc;
  g->allgc = obj2gco(t);
  if (tpl->made < MAXLATE || tpl->base != tpl) {  /* ('unlate': at any time) */
    JitHint *h = (JitHint *)(void *)g->jit;
    h->ncopy = (h->ncopy + 1) % NCOPIES;
    h->copy[h->ncopy].t = t; h->copy[h->ncopy].tpl = tpl;
    tpl->made += (tpl->made < MAXLATE);
  }
  return t;
 nomem:
  if (a != NULL) tplalloc(g, a, tpl->abytes, 0);
  tplalloc(g, t, sizeof(Table), 0);
  return NULL;
#endif
}


/*
** A SETFIELD of a constructor's key gets nil.  The stock functions put no key into the
** table then, so that later ones get other places: the table, a copy of a template by
** 'tpl' that no other code has seen yet, gets those that have a value, in their order.  (One
** that is no copy, as a collection was due, has just these places already.)  Unless a
** hook got hold of it and changed it.
*/
uintptr_t luaJ_h_nilfield (lua_State *L, CallInfo *ci, StkId base, const JitTpl *tpl,
                           void *cont) {
  Instruction i = ci->u.l.savedpc[-1];
  Table *t = hvalue(s2v(base + GETARG_A(i)));
  const Table *b = &tpl->t;
  TString *ks[MAXTPLNODES];
  TValue v[MAXTPLNODES];
  unsigned j, n = 0, all = 0;
  Node *top;
  for (j = 0; j < sizenode(t); j++) all += !isempty(gval(gnode(t, j)));
  for (j = 0; j < tpl->n; j++) {
    TString *key = keystrval(gnode(b, tpl->at[j]));
    const TValue *o = luaH_Hgetshortstr(t, key);
    if (isempty(o)) continue;  /* (also if absent) */
    setobj(L, &v[n], o);
    if (key == tsvalue(&clLvalue(s2v(ci->func.p))->p->k[GETARG_B(i)])) all = 0;
    ks[n++] = key;
  }
  if ((n != all || t->metatable != NULL) && !luaJ_mutated("t1.nilfield.changed"))
    __attribute__((musttail)) return luaJ_h_tabslow(L, ci, base, cont);
  if (sizenode(t) != sizenode(b))  /* (a copy of 'more') */
    luaH_resize(L, t, t->asize, sizenode(b));
  clearnodes(t, t->lsizenode >= 3);
  top = t->node + sizenode(t);
  for (j = 0; j < n; j++)
    setobj(L, gval(newnode(t->node, sizenode(t) - 1u, ks[j], &top)), &v[j]);
  if (t->lsizenode >= 3) LASTFREE(t->node) = top;
  { JIT_CONTINUE((JitCont)cont, luaJ_h_nilfield, ci, base, NULL, NULL); }
}


/*
** May instruction 'i' run between a NEWTABLE for register 'r' and the
** SETFIELD of one of its keys?  Only if it surely goes on after it or to
** a later instruction, and neither changes 'r' nor lets the table out.
** Knows what the values of a constructor usually need.
*/
static int tplskips (const Proto *p, Instruction i, int r) {
  int a = GETARG_A(i), k;
  switch (GET_OPCODE(i)) {
    case OP_JMP: return GETARG_sJ(i) >= 0;
    case OP_LOADI: case OP_LOADF: case OP_LOADK: case OP_LOADFALSE:
    case OP_LFALSESKIP: case OP_LOADTRUE: case OP_GETUPVAL: case OP_GETTABUP:
    case OP_NEWTABLE: case OP_EXTRAARG: case OP_TEST:
    case OP_MMBINI: case OP_MMBINK:  /* (B is no register) */
      return a != r || GET_OPCODE(i) == OP_EXTRAARG;
    case OP_LOADNIL: return a > r || a + GETARG_B(i) < r;
    case OP_GETTABLE: case OP_ADD: case OP_SUB: case OP_MUL: case OP_MOD:
    case OP_POW: case OP_DIV: case OP_IDIV: case OP_BAND: case OP_BOR:
    case OP_BXOR: case OP_SHL: case OP_SHR: case OP_SETTABLE:
      if (GETARG_C(i) == r) return 0;  /* else: */  /* FALLTHROUGH */
    case OP_MOVE: case OP_GETI: case OP_GETFIELD: case OP_ADDI: case OP_ADDK:
    case OP_SUBK: case OP_MULK: case OP_MODK: case OP_POWK: case OP_DIVK:
    case OP_IDIVK: case OP_BANDK: case OP_BORK: case OP_BXORK: case OP_SHLI:
    case OP_SHRI: case OP_UNM: case OP_BNOT:
    case OP_NOT: case OP_LEN: case OP_EQ: case OP_LT: case OP_LE: case OP_EQK:
    case OP_EQI: case OP_LTI: case OP_LEI: case OP_GTI: case OP_GEI:
    case OP_TESTSET: case OP_MMBIN:  /* (C is no register) */
      return a != r && GETARG_B(i) != r;
    case OP_SETFIELD: case OP_SETI:
      return a != r && GETARG_C(i) != r;
    case OP_SELF:
      return a != r && a + 1 != r && GETARG_B(i) != r;
    case OP_CALL: case OP_CONCAT: case OP_VARARG: return a > r;
    case OP_CLOSURE:
      p = p->p[GETARG_Bx(i)];
      for (k = 0; k < p->sizeupvalues; k++)
        if (p->upvalues[k].instack && p->upvalues[k].idx == r) return 0;
      return a != r;
    case OP_SETLIST:  /* (B == 0: may resize) */
      return a > r || (a == r && GETARG_vB(i) != 0);
    default: return 0;
  }
}


/* how 'tpl' looks without its last key: 'old', if no other key had to move for it */
static void cutof (lua_State *L, JitTpl *tpl, Node *old) {
  unsigned k, last = tpl->at[tpl->n - 1], links = 0;
  Table t = tpl->t;
  for (k = 0; k < sizenode(&t); k++) {
    const Node *n = gnode(&tpl->t, k);
    if (k != last && (n->u.key_tt != old[k].u.key_tt ||
                      (!keyisnil(n) && keyval(n).gc != keyval(old + k).gc))) return;
    if (k != last && gnext(n) != gnext(old + k)) {
      links++; tpl->prev = cast_byte(k); tpl->prevnext = gnext(old + k);
    }
  }
  if (links > 1 || !keyisnil(old + last)) return;
  if (links == 0) { tpl->prev = cast_byte(last); tpl->prevnext = 0; }
  t.node = old;
  old->u.lid = 0;
  tpl->cutlid = (unsigned short)luaJ_givelid(L, &t);
  tpl->cut = cast_byte(tpl->cutlid ? last + 1 : 0);
}


/*
** Make the template of the NEWTABLE at 'pc', if it is small, and note it
** for the instruction and for the SETFIELDs of its keys.  These run once
** for each table, in this order, before anything else can see the table:
** no jump leads past one of them or into them.
*/
static void newtpl (JitCtx *J, int pc) {
#if !defined(HARDMEMTESTS) && !defined(EMERGENCYGCTESTS)
  Instruction i = luaJ_instr(J, pc);
  int r = GETARG_A(i), q, end = 0;
  const TValue *ks[MAXTPLNODES];
  Node old[MAXTPLNODES];  /* before the last key */
  unsigned nh = cast_uint(GETARG_vB(i)), na = cast_uint(GETARG_vC(i)), nn = 0, k;
  JitTpl *tpl;
  if (nh > 0) nh = 1u << (nh - 1);
  if (TESTARG_k(i) || nh > MAXTPLNODES || na > MAXTPLARRAY) return;
  tpl = (JitTpl *)calloc(1, sizeof(JitTpl) + (nh + 1) * sizeof(Node));
  if (tpl == NULL) return;
  tpl->base = tpl;
  tpl->next = J->tpls; J->tpls = tpl;
  tpl->t.tt = LUA_VTABLE;
  setdummy(&tpl->t);
  tpl->t.node = (Node *)(tpl + 1);  /* (no value) */
  luaH_resize(J->L, &tpl->t, 0, 0);  /* just sets the dummy node */
  tpl->t.asize = na;
  tplsizes(tpl, nh);
  J->pcinfo[pc].tpl = tpl;
  for (q = pc + 2; nn < nh && q < J->sizecode && J->from[q] >= pc; q++) {
    i = luaJ_instr(J, q);
    if (GET_OPCODE(i) == OP_SETFIELD && GETARG_A(i) == r) {
      const TValue *key = luaJ_k(J, GETARG_B(i));
      TValue one;
      setivalue(&one, 1);
      if (q < end || (!TESTARG_k(i) && GETARG_C(i) == r) ||
          strncmp(getshrstr(tsvalue(key)), "__", 2) == 0 ||
          (!tagisempty(luaH_getshortstr(&tpl->t, tsvalue(key), &one)) &&
           !luaJ_mutated("t1.newtpl.twice")))
        break;
      if (TESTARG_k(i) && ttisnil(luaJ_k(J, GETARG_C(i))) &&
          !luaJ_mutated("t1.newtpl.nil")) continue;  /* no key */
      setivalue(&one, 1);
      memcpy(old, tpl->t.node, nh * sizeof(Node));
      if (nh >= 8) tpl->cutfree = cast_byte(LASTFREE(tpl->t.node) - tpl->t.node);
      luaH_set(J->L, &tpl->t, key, &one);  /* (there is room) */
      J->pcinfo[q].tpl = tpl;
      ks[nn++] = key;
    }
    else if (!tplskips(J->p, i, r)) break;
    else if (GET_OPCODE(i) == OP_JMP && q + 1 + GETARG_sJ(i) > end)
      end = q + 1 + GETARG_sJ(i);
    else if (GET_OPCODE(i) == OP_LFALSESKIP && q + 2 > end)
      end = q + 2;
  }
  tpl->t.flags |= maskflags;  /* 'luaH_new' */
  for (k = 0; k < nn; k++)  /* (a new key may have moved others) */
    tpl->at[k] = cast_byte((const Node *)(const void *)
        luaH_Hgetshortstr(&tpl->t, tsvalue(ks[k])) - tpl->t.node);
  tpl->n = cast_byte(nn);
  if (nn > 0) cutof(J->L, tpl, old);
  for (k = 0; k < nh; k++) setempty(gval(gnode(&tpl->t, k)));
  luaJ_givelid(J->L, &tpl->t);
#else
  UNUSED(J); UNUSED(pc);
#endif
}


/*
** Stencil for the instruction at 'pc' (an opcode this family owns), or
** JIT_ST_NONE for the default 'jit_st_<OPNAME>' (or the exit stub).
*/
int luaJ_select_table (JitCtx *J, int pc) {
  Instruction i = luaJ_instr(J, pc);
  int k = (int)getarg(i, POS_k, 1);  /* RKC is a constant? EXTRAARG? */
  if (GET_OPCODE(i) == OP_NEWTABLE) newtpl(J, pc);
  if (J->pcinfo[pc].tpl != NULL)
    return GET_OPCODE(i) == OP_NEWTABLE ? JIT_ST_NEWTABLE__t :
           k ? JIT_ST_SETFIELD__tk : JIT_ST_SETFIELD__t;
  switch (GET_OPCODE(i)) {
    case OP_SETTABUP: return k ? JIT_ST_SETTABUP__k : JIT_ST_SETTABUP;
    case OP_SETTABLE: return k ? JIT_ST_SETTABLE__k : JIT_ST_SETTABLE;
    case OP_SETI: return k ? JIT_ST_SETI__k : JIT_ST_SETI;
    case OP_SETFIELD: return k ? JIT_ST_SETFIELD__k : JIT_ST_SETFIELD;
    case OP_NEWTABLE: return k ? JIT_ST_NEWTABLE__k : JIT_ST_NEWTABLE;
    case OP_SETLIST: return k ? JIT_ST_SETLIST__k : JIT_ST_SETLIST;
    default: return JIT_ST_NONE;  /* default stencil */
  }
}

#endif
