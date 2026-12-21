/*
** lpool.c
** Small-object pool allocator for the standalone interpreter
**
** Not part of the Lua library: 'luaL_newstate' keeps the plain
** realloc/free allocator. lua.c creates its state with 'lpool_newstate',
** which is 'lua_newstate' with 'lpool_alloc' plus what 'luaL_newstate'
** installs (panic and warning functions, copied below from lauxlib.c).
**
** Blocks up to POOL_MAXSMALL bytes come from per-size-class free lists
** carved out of POOL_CHUNK-byte chunks obtained from 'malloc'; larger
** blocks go straight to malloc/realloc/free. Blocks have no header: the
** class of a block is recomputed from the size Lua passes back ('osize'),
** which Lua always gives exactly. Size classes are multiples of 16 bytes,
** so every block keeps malloc's 16-byte alignment. The pool counts its
** live blocks plus the references of its creators; when the count drops
** to zero (after 'lua_close' frees the last block), all chunks go back
** to malloc. Lua's own memory accounting (GC pacing, memory errors) is
** based on the requested sizes, so it is unaffected.
*/

#define lpool_c

#include <stdlib.h>
#include <string.h>

#include "lua.h"
#include "lauxlib.h"
#include "llimits.h"

#include "lpool.h"


#define POOL_GRAN	16	/* class granularity (and block alignment) */
#define POOL_MAXSMALL	512	/* largest pooled block */
#define POOL_NCLASS	(POOL_MAXSMALL / POOL_GRAN)
#define POOL_CHUNK	(64 * 1024)	/* bytes per chunk */
#define POOL_HDR	16	/* chunk header (keeps 16-byte alignment) */

#define poolclass(sz)	(((sz) + (POOL_GRAN - 1)) / POOL_GRAN)

#if defined(__GNUC__)
#define pool_likely(x)	__builtin_expect(((x) != 0), 1)
#define pool_noinline	__attribute__((noinline))
#else
#define pool_likely(x)	(x)
#define pool_noinline	/* empty */
#endif


typedef struct PoolFree { struct PoolFree *next; } PoolFree;

struct lpool_Pool {
  PoolFree *freel[POOL_NCLASS + 1];  /* free lists by class (0 unused) */
  char *bump;  /* next free byte in the current chunk */
  char *bumpend;  /* end of the current chunk */
  void *chunks;  /* list of chunks (first word of each = next) */
  size_t nlive;  /* live blocks + references */
};


static void pool_destroy (lpool_Pool *p) {
  void *c = p->chunks;
  while (c != NULL) {
    void *next = *(void **)c;
    free(c);
    c = next;
  }
  free(p);
}


static void *pool_refill (lpool_Pool *p, size_t c) {
  size_t sz = c * POOL_GRAN;
  size_t rest = (size_t)(p->bumpend - p->bump);
  char *chunk;
  if (rest >= POOL_GRAN) {  /* keep the tail of the old chunk */
    PoolFree *b = (PoolFree *)p->bump;
    size_t rc = rest / POOL_GRAN;  /* rest < sz <= POOL_MAXSMALL */
    b->next = p->freel[rc];
    p->freel[rc] = b;
  }
  chunk = (char *)malloc(POOL_CHUNK);
  if (chunk == NULL) {
    p->bump = p->bumpend = NULL;
    return NULL;
  }
  *(void **)chunk = p->chunks;
  p->chunks = chunk;
  p->bump = chunk + POOL_HDR + sz;
  p->bumpend = chunk + POOL_CHUNK;
  return chunk + POOL_HDR;
}


static void *pool_get (lpool_Pool *p, size_t c) {
  PoolFree *b = p->freel[c];
  if (b != NULL) {
    p->freel[c] = b->next;
    return b;
  }
  else {
    size_t sz = c * POOL_GRAN;
    if (pool_likely((size_t)(p->bumpend - p->bump) >= sz)) {
      char *r = p->bump;
      p->bump = r + sz;
      return r;
    }
    return pool_refill(p, c);
  }
}


static void pool_put (lpool_Pool *p, void *ptr, size_t c) {
  PoolFree *b = (PoolFree *)ptr;
  b->next = p->freel[c];
  p->freel[c] = b;
}


lpool_Pool *lpool_create (void) {
  lpool_Pool *p = (lpool_Pool *)malloc(sizeof(lpool_Pool));
  if (p != NULL) {
    memset(p, 0, sizeof(lpool_Pool));
    p->nlive = 1;  /* reference held by the caller */
  }
  return p;
}


void lpool_release (lpool_Pool *p) {
  if (--p->nlive == 0)
    pool_destroy(p);
}


/*
** Everything but the two hot cases (kept out of line, so that the hot
** cases need no stack frame).
*/
static pool_noinline void *pool_allocslow (lpool_Pool *p, void *ptr,
                                           size_t osize, size_t nsize) {
  void *nb;
  if (ptr == NULL) {  /* allocation */
    if (nsize == 0)
      return NULL;
    nb = (nsize <= POOL_MAXSMALL) ? pool_get(p, poolclass(nsize))
                                  : malloc(nsize);
    if (nb != NULL)
      p->nlive++;
    return nb;
  }
  else if (nsize == 0) {  /* deallocation */
    if (osize <= POOL_MAXSMALL)
      pool_put(p, ptr, poolclass(osize));
    else
      free(ptr);
    lpool_release(p);
    return NULL;
  }
  else if (osize <= POOL_MAXSMALL) {  /* reallocation of a small block */
    size_t oc = poolclass(osize);
    if (nsize <= POOL_MAXSMALL) {
      size_t nc = poolclass(nsize);
      if (nc == oc)
        return ptr;
      nb = pool_get(p, nc);
      if (nb == NULL)  /* shrinking must not fail: a larger block is fine */
        return (nc < oc) ? ptr : NULL;
    }
    else {
      nb = malloc(nsize);
      if (nb == NULL)
        return NULL;
    }
    memcpy(nb, ptr, (osize < nsize) ? osize : nsize);
    pool_put(p, ptr, oc);
    return nb;
  }
  else if (nsize > POOL_MAXSMALL)  /* large to large */
    return realloc(ptr, nsize);
  else {  /* large to small */
    nb = pool_get(p, poolclass(nsize));
    if (nb == NULL)  /* fail (Lua keeps the old block and may retry); */
      return NULL;  /* keeping 'ptr' would later push a malloc block onto
                       a free list, which 'pool_destroy' never frees */
    memcpy(nb, ptr, nsize);
    free(ptr);
    return nb;
  }
}


void *lpool_alloc (void *ud, void *ptr, size_t osize, size_t nsize) {
  lpool_Pool *p = (lpool_Pool *)ud;
  if (ptr == NULL) {
    /* hot case 1: small allocation from a free list or the current chunk */
    if (pool_likely(nsize - 1 < POOL_MAXSMALL)) {
      size_t c = poolclass(nsize);
      PoolFree *b = p->freel[c];
      if (pool_likely(b != NULL)) {
        p->freel[c] = b->next;
        p->nlive++;
        return b;
      }
      else {
        size_t sz = c * POOL_GRAN;
        char *r = p->bump;
        if (pool_likely((size_t)(p->bumpend - r) >= sz)) {
          p->bump = r + sz;
          p->nlive++;
          return r;
        }
      }
    }
  }
  /* hot case 2: release of a small block that is not the last reference
     (the main state's block is live while any other block is) */
  else if (nsize == 0 && osize <= POOL_MAXSMALL && p->nlive > 1) {
    pool_put(p, ptr, poolclass(osize));
    p->nlive--;
    return NULL;
  }
  return pool_allocslow(p, ptr, osize, nsize);
}


/*
** {======================================================
** 'lpool_newstate': 'luaL_newstate' with the pool allocator. The panic
** and warning functions are copies of lauxlib.c's (static there).
** =======================================================
*/

#if defined(__SANITIZE_ADDRESS__) || defined(luaL_newstate)

/*
** Under AddressSanitizer, keep one malloc block per object; when a user
** header redefines 'luaL_newstate' as a macro (e.g., ltests.h), honor it.
*/
lua_State *lpool_newstate (void) {
  return luaL_newstate();
}

#else

static int pool_panic (lua_State *L) {
  const char *msg = (lua_type(L, -1) == LUA_TSTRING)
                  ? lua_tostring(L, -1)
                  : "error object is not a string";
  lua_writestringerror("PANIC: unprotected error in call to Lua API (%s)\n",
                        msg);
  return 0;  /* return to Lua to abort */
}


static void pool_warnfoff (void *ud, const char *message, int tocont);
static void pool_warnfon (void *ud, const char *message, int tocont);
static void pool_warnfcont (void *ud, const char *message, int tocont);


static int pool_checkcontrol (lua_State *L, const char *message, int tocont) {
  if (tocont || *(message++) != '@')  /* not a control message? */
    return 0;
  else {
    if (strcmp(message, "off") == 0)
      lua_setwarnf(L, pool_warnfoff, L);  /* turn warnings off */
    else if (strcmp(message, "on") == 0)
      lua_setwarnf(L, pool_warnfon, L);   /* turn warnings on */
    return 1;  /* it was a control message */
  }
}


static void pool_warnfoff (void *ud, const char *message, int tocont) {
  pool_checkcontrol((lua_State *)ud, message, tocont);
}


static void pool_warnfcont (void *ud, const char *message, int tocont) {
  lua_State *L = (lua_State *)ud;
  lua_writestringerror("%s", message);  /* write message */
  if (tocont)  /* not the last part? */
    lua_setwarnf(L, pool_warnfcont, L);  /* to be continued */
  else {  /* last part */
    lua_writestringerror("%s", "\n");  /* finish message with end-of-line */
    lua_setwarnf(L, pool_warnfon, L);  /* next call is a new message */
  }
}


static void pool_warnfon (void *ud, const char *message, int tocont) {
  if (pool_checkcontrol((lua_State *)ud, message, tocont))  /* control message? */
    return;  /* nothing else to be done */
  lua_writestringerror("%s", "Lua warning: ");  /* start a new warning */
  pool_warnfcont(ud, message, tocont);  /* finish processing */
}


lua_State *lpool_newstate (void) {
  lua_State *L;
  lpool_Pool *p = lpool_create();  /* holds one reference */
  if (p == NULL)
    return NULL;
  L = lua_newstate(lpool_alloc, p, luaL_makeseed(NULL));
  lpool_release(p);  /* from now on, the state's blocks keep the pool alive */
  if (L != NULL) {
    lua_atpanic(L, &pool_panic);
    lua_setwarnf(L, pool_warnfon, L);
  }
  return L;
}

#endif

/* }====================================================== */
