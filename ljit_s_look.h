/*
** $Id: ljit_s_look.h $
** Copy-and-patch JIT: what the templates of both tiers use of tables, and
** random numbers
** See Copyright Notice in lua.h
*/

#ifndef ljit_s_look_h
#define ljit_s_look_h

#include "ljit_stencil.h"


/*
** luaH_Hgetshortstr inlined, with the key's hash known when compiling
** (hole KC_HASH/KB_HASH): walk the collision chain from the main
** position.  Returns the value slot, or NULL when the key is absent.
** 'cache' is a per-site slot (hole NCACHE) holding the node index where
** the key was last found: that node is tried first (masked, so always in
** range; a live short-string key occupies at most one node, so a match
** there is the key's node), and a hit elsewhere updates it.  This skips
** the chain walk when the key is off its main position.
*/
/*
** Cache slot encoding: '(byte offset of the node << 8) | lsizenode'
** of the table it was taken from.  A slot is used only when the table's
** lsizenode equals its low byte, so the node it names is always inside
** the node array; then the node address is one add away from 'h->node'
** (no mask computed on the hit path).  A slot is JIT_NONODE at first.  Offsets
** of 2^24 bytes or more are not cached.
*/
#define T_CMAXOFF	(1u << 24)
#define T_CENC(off,lsz)	(((uint32_t)(off) << 8) | (uint32_t)(lsz))
#define T_CNODE(h,c)	((Node *)((char *)(h)->node + ((c) >> 8)))
#define T_CVALID(h,c)	((lu_byte)(c) == (h)->lsizenode)

/*
** 'cache2', when 'way2', is a second way: tables of one site often come
** in two layouts (instances built by one constructor with some fields
** nil, so other collisions).  A miss in both ways moves 'cache' to
** 'cache2' and puts the new node in 'cache'; a hit in the second way swaps
** them, since the tables of today often all have the layout seen later.
*/
/*
** The key's hash, read only on the miss paths ('hk' is a constant: 1 and
** 2 are the holes KC_HASH and KB_HASH, 0 the string's own field), so
** that GCC does not load it on the hit path.
*/
#define T_HK_STR	0
#define T_HK_KC		1
#define T_HK_KB		2
#define T_HASH(hk,key)  \
	((hk) == T_HK_KC ? (unsigned)JIT_S32(KC_HASH) :  \
	 (hk) == T_HK_KB ? (unsigned)JIT_S32(KB_HASH) : (key)->hash)

/* else, when it is somewhere else (all of the above but the first
   try).  way2: 0 one slot, 1 two, -1 none */
static inline __attribute__((always_inline))
TValue *t_uncached (const Table *h, const TString *key, int hk,
                    uint32_t *cache, uint32_t *cache2, int way2) {
  Node *node = h->node;
  Node *n;
  if (way2 > 0) {
    uint32_t c2 = *cache2;
    if (jit_likely(T_CVALID(h, c2))) {
      n = T_CNODE(h, c2);
      if (jit_likely(keyisshrstr(n) && keyval(n).gc == obj2gco(key))) {
        *cache2 = *cache;  /* (reloaded, as below) */
        *cache = c2;
        return gval(n);
      }
    }
  }
  n = MAINPOS(h, T_HASH(hk, key));
  for (;;) {
    if (jit_likely(keyisshrstr(n) && keyval(n).gc == obj2gco(key))) {
      size_t off = (size_t)((char *)n - (char *)node);
      if (way2 >= 0 && off < T_CMAXOFF) {
        if (way2 > 0)
          *cache2 = *cache;  /* (reloaded: keeps c dead on the hit path) */
        *cache = T_CENC(off, h->lsizenode);
      }
      return gval(n);
    }
    else {
      int nx = gnext(n);
      if (nx == 0)
        return NULL;
      n += nx;
    }
  }
}

/* t_hgetshortstr without a cache (key known only at run time) */
#define t_hgetstr(h,key)	t_uncached(h, key, T_HK_STR, NULL, NULL, -1)
#define T_CHANGED(h)  /* 'luaJ_changed' */  \
	((h)->flags &= cast_byte(~WATCHED),  \
	 __atomic_fetch_add(&luaJ_changes, 1, __ATOMIC_RELAXED), 1)

/*
** Array-part fast paths (luaH_fastgeti/luaH_fastseti on the hit side
** only), indexed by the Lua key 'k' itself: the value of key k is at
** array[-k] and its tag at (lu_byte*)array + sizeof(unsigned) - 1 + k.
** Every load happens before any store, so that GCC does not reload
** 'array' after the byte store of the tag (a char store aliases all).
** On a hit they continue at CONT (an empty slot, or a key outside the
** array of a table with no hash part, in a table without a metatable
** reads nil); otherwise they fall through and the stencil
** runs its generic path from scratch.
*/
/*
** Integer keys outside the array part (sparse tables, maps with integer
** keys, queues whose keys move past the array): 'getintfromhash' of
** ltable.c inline, with the main position of 'hashint'.  Returns the
** value slot, or NULL when the key is absent.  No side effects.
*/
static inline __attribute__((always_inline))
TValue *t_hgetint (const Table *h, lua_Integer key) {
  lua_Unsigned ui = l_castS2U(key);
  Node *n;
  if (jit_likely(ui <= cast_uint(INT_MAX)))  /* 'hashint' */
    n = gnode(h, jit_hashmod(h, (unsigned)ui));
  else
    n = gnode(h, ui % ((sizenode(h)-1u) | 1u));
  for (;;) {
    if ((keyisinteger(n) || JIT_MUTATED("t1.hashint.keytag")) &&
        keyival(n) == key)
      return gval(n);
    else {
      int nx = gnext(n);
      if (nx == 0)
        return NULL;
      n += nx;
    }
  }
}

/*
** OP_LEN.  Strings inline; a table without __len (no metatable, or the
** absence cached in its flags) inline when luaH_getn would answer from
** the vicinity of its length hint (1 for 0), and leaves the same hint: t[hint]
** present and t[hint+1] or t[hint+2] the first empty array slot, or the end
** of the array if there is no hash part; or t[hint] empty and t[1] or after a
** present item, as after the last item of a stack or queue was removed.
** Everything else goes to luaV_objlen.
*/
#define T_NOLEN(h)  \
  (jit_likely((h)->metatable == NULL ||  \
              ((h)->metatable->flags & (1u << TM_LEN)) || JIT_MUTATED("t1.len.mt")))

/* 'use' of the length 'k', or 'slow'; both leave the stencil.  (A 'use' for each
   way, and values that ways don't share: so GCC needs no copies) */
#define T_LENGTH(h,k,use,slow)  \
  { size_t k = 0;  \
    if (jit_likely(JIT_ISNZ((h)->asize))) {  \
      /* tag[0] is that of array key k (1 <= k <= asize); a hint of 0 has  \
         its own byte 0 there, an empty tag */  \
      const lu_byte *tag = cast(lu_byte*, (h)->array);  \
      k = *(const unsigned *)tag;  \
      if (jit_likely(!tagisempty(tag[k + TAG0])) || JIT_MUTATED("t1.len.present")) {  \
        if (jit_unlikely(k == (h)->asize)) goto full_;  \
       next_:  \
        if (jit_likely(tagisempty(tag[k + TAG0 + 1])) || JIT_MUTATED("t1.len.next"))  \
          use  \
        { size_t m_ = k + 1; T_OWN(m_)  \
          if (jit_unlikely(m_ == (h)->asize)) {  \
            if (!isdummy(h) && !JIT_MUTATED("t1.len.hash")) goto slow_; }  \
          else if (!tagisempty(tag[m_ + TAG0 + 1]) && !JIT_MUTATED("t1.len.next2"))  \
            goto slow_;  \
          *lenhint(h) = (unsigned)m_;  \
          { size_t k = m_; use } }  \
      }  \
      if (k == 0) goto next_;  \
      { size_t m_ = k - 1; T_OWN(m_)  \
        if (m_ > 0 && tagisempty(tag[m_ + TAG0]) && !JIT_MUTATED("t1.len.prev"))  \
          goto slow_;  \
        *lenhint(h) = (unsigned)m_;  \
        { size_t k = m_; use } }  \
    }  \
   full_:  /* no array part, or no empty item there */  \
    if (jit_likely(isdummy(h)) || JIT_MUTATED("t1.len.hash")) use  \
   slow_: slow }
#define TAG0	((int)sizeof(unsigned) - 1)
#define T_OWN(n)	__asm__ ("" : "+r" (n));

/* is the short string 'k' no key of 'mt'? */
static inline __attribute__((always_inline))
int intr_lacks (const Table *mt, const TString *k) {
  const Node *n = MAINPOS(mt, k->hash);
  while (!keyisshrstr(n) || keystrval(n) != k) {
    if (jit_likely(gnext(n) == 0)) return 1;
    n += gnext(n);
  }
  return 0;
}

/*
** math.random() and math.random([m,] n), 'nextrand' and 'project' of
** lmathlib.c: a C closure, whose upvalue is the generator's state.
*/
#define ROTL(v,n)	(((v) << (n)) | ((v) >> (64 - (n))))

static inline __attribute__((always_inline)) uint64_t nextrand (uint64_t *s) {
  uint64_t s0 = s[0], s1 = s[1], s2 = s[2] ^ s0, s3 = s[3] ^ s1;
  s[0] = s0 ^ s3; s[1] = s1 ^ s2; s[2] = s2 ^ (s1 << 17); s[3] = ROTL(s3, 45);
  return ROTL(s1 * 5, 7) * 9;
}

/* 0 to 'n', as 'project' does it */
static inline __attribute__((always_inline)) uint64_t randomto (uint64_t *s, uint64_t n) {
  uint64_t lim = n ? ~(uint64_t)0 >> __builtin_clzll(n) : 0, r;
  do {
    r = nextrand(s) & lim;
    __asm__("" : "+m"(*(uint64_t (*)[4])s));  /* (not in registers) */
  } while (jit_unlikely(r > n));
  return r;
}

#endif
