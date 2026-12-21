/*
** $Id: lmem.c $
** Interface to Memory Manager
** See Copyright Notice in lua.h
*/

#define lmem_c
#define LUA_CORE

#include "lprefix.h"


#include <stddef.h>
#include <stdlib.h>
#include <string.h>

#include "lua.h"

#include "ldebug.h"
#include "ldo.h"
#include "lgc.h"
#include "lmem.h"
#include "lobject.h"
#include "lstate.h"



/*
** About the realloc function:
** void *frealloc (void *ud, void *ptr, size_t osize, size_t nsize);
** ('osize' is the old size, 'nsize' is the new size)
**
** - frealloc(ud, p, x, 0) frees the block 'p' and returns NULL.
** Particularly, frealloc(ud, NULL, 0, 0) does nothing,
** which is equivalent to free(NULL) in ISO C.
**
** - frealloc(ud, NULL, x, s) creates a new block of size 's'
** (no matter 'x'). Returns NULL if it cannot create the new block.
**
** - otherwise, frealloc(ud, b, x, y) reallocates the block 'b' from
** size 'x' to size 'y'. Returns NULL if it cannot reallocate the
** block to the new size.
*/


/*
** Macro to call the allocation function.
*/
#define callfrealloc(g,block,os,ns)    ((*g->frealloc)(g->ud, block, os, ns))


/*
** When an allocation fails, it will try again after an emergency
** collection, except when it cannot run a collection.  The GC should
** not be called while the state is not fully built, as the collector
** is not yet fully initialized. Also, it should not be called when
** 'gcstopem' is true.
*/
#define cantryagain(g)	(completestate(g) && !g->gcstopem)




#if defined(EMERGENCYGCTESTS)
/*
** First allocation will fail except when freeing a block (frees never
** fail) and when it cannot try again; this fail will trigger 'tryagain'
** and a full GC cycle at every allocation.
*/
static void *firsttry (global_State *g, void *block, size_t os, size_t ns) {
  if (ns > 0 && cantryagain(g))
    return NULL;  /* fail */
  else  /* normal allocation */
    return callfrealloc(g, block, os, ns);
}
#else
#define firsttry(g,block,os,ns)    callfrealloc(g, block, os, ns)
#endif




/*
** {======================================================================
** Small-object pool allocator used by 'luaL_newstate'.
** Blocks up to POOL_MAXSMALL bytes come from per-size-class free lists
** carved out of POOL_CHUNK-byte chunks obtained from 'malloc'; larger
** blocks go straight to malloc/realloc/free. Blocks have no header: the
** class of a block is recomputed from the size Lua passes back ('osize'),
** which Lua always gives exactly. Size classes are multiples of 16 bytes,
** so every block keeps malloc's 16-byte alignment. The pool counts its
** live blocks (plus one reference held by 'luaL_newstate' while the
** state is being built); when the count drops to zero, which happens
** when 'lua_close' frees the main block, all chunks go back to malloc.
** Lua's own memory accounting (GC pacing, memory errors) is based on
** the requested sizes, so it is unaffected.
** It lives in the core so that 'luaM_malloc_' and 'luaM_free_' can take
** its two hot cases inline when 'g->frealloc' is 'luaM_poolalloc'
** itself ('poolfastget'/'poolfastput' do exactly what 'luaM_poolalloc'
** does for the same call). Any other allocator, including a wrapper
** around the pool installed with 'lua_setallocf', sees every call.
** =======================================================================
*/

#define POOL_CHUNK	(64 * 1024)	/* bytes per chunk */
#define POOL_HDR	16	/* chunk header (keeps 16-byte alignment) */

#define poolclass(sz)	(((sz) + (POOL_GRAN - 1)) / POOL_GRAN)

#if defined(__GNUC__)
#define pool_noinline	__attribute__((noinline))
#else
#define pool_noinline	/* empty */
#endif


static void pool_destroy (luaM_Pool *p) {
  void *c = p->chunks;
  while (c != NULL) {
    void *next = *(void **)c;
    free(c);
    c = next;
  }
  free(p);
}


static void *pool_refill (luaM_Pool *p, size_t c) {
  size_t sz = c * POOL_GRAN;
  size_t rest = cast_sizet(p->bumpend - p->bump);
  char *chunk;
  if (rest >= POOL_GRAN) {  /* keep the tail of the old chunk */
    luaM_PoolFree *b = (luaM_PoolFree *)p->bump;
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


l_sinline void *pool_get (luaM_Pool *p, size_t c) {
  luaM_PoolFree *b = p->freel[c];
  if (b != NULL) {
    p->freel[c] = b->next;
    return b;
  }
  else {
    size_t sz = c * POOL_GRAN;
    if (l_likely(cast_sizet(p->bumpend - p->bump) >= sz)) {
      char *r = p->bump;
      p->bump = r + sz;
      return r;
    }
    return pool_refill(p, c);
  }
}


l_sinline void pool_put (luaM_Pool *p, void *ptr, size_t c) {
  luaM_PoolFree *b = (luaM_PoolFree *)ptr;
  b->next = p->freel[c];
  p->freel[c] = b;
}


luaM_Pool *luaM_poolnew (void) {
  luaM_Pool *p = (luaM_Pool *)malloc(sizeof(luaM_Pool));
  if (p != NULL) {
    memset(p, 0, sizeof(luaM_Pool));
    p->nlive = 1;  /* reference held by the caller */
  }
  return p;
}


void luaM_poolunref (luaM_Pool *p) {
  if (--p->nlive == 0)
    pool_destroy(p);
}


/*
** Hot case 1: a small allocation (0 < nsize <= POOL_MAXSMALL) served by
** a free list or by the current chunk; NULL when it needs the slow path
** (nothing is changed then).
*/
l_sinline void *poolfastget (luaM_Pool *p, size_t nsize) {
  if (l_likely(nsize - 1 < POOL_MAXSMALL)) {
    size_t c = poolclass(nsize);
    luaM_PoolFree *b = p->freel[c];
    if (l_likely(b != NULL)) {
      p->freel[c] = b->next;
      p->nlive++;
      return b;
    }
    else {
      size_t sz = c * POOL_GRAN;
      char *r = p->bump;
      if (l_likely(cast_sizet(p->bumpend - r) >= sz)) {
        p->bump = r + sz;
        p->nlive++;
        return r;
      }
    }
  }
  return NULL;
}


/*
** Hot case 2: release of a small block that is not the last reference
** (the main state's block is live while any other block is). Returns
** false when it needs the slow path (nothing is changed then).
*/
l_sinline int poolfastput (luaM_Pool *p, void *ptr, size_t osize) {
  if (l_likely(osize <= POOL_MAXSMALL && p->nlive > 1)) {
    pool_put(p, ptr, poolclass(osize));
    p->nlive--;
    return 1;
  }
  return 0;
}


/*
** Everything but the two hot cases (kept out of line, so that the hot
** cases need no stack frame).
*/
static pool_noinline void *pool_allocslow (luaM_Pool *p, void *ptr,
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
    luaM_poolunref(p);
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


void *luaM_poolalloc (void *ud, void *ptr, size_t osize, size_t nsize) {
  luaM_Pool *p = (luaM_Pool *)ud;
  if (ptr == NULL) {
    void *nb = poolfastget(p, nsize);
    if (l_likely(nb != NULL))
      return nb;
  }
  else if (nsize == 0 && poolfastput(p, ptr, osize))
    return NULL;
  return pool_allocslow(p, ptr, osize, nsize);
}


/*
** The pool's hot cases are taken inline only when nothing else must
** see the call: never with EMERGENCYGCTESTS (every first try fails).
*/
#if !defined(EMERGENCYGCTESTS)
#define ispool(g)	((g)->frealloc == luaM_poolalloc)
#else
#define ispool(g)	0
#endif

/* }====================================================================== */


/*
** {==================================================================
** Functions to allocate/deallocate arrays for the Parser
** ===================================================================
*/

/*
** Minimum size for arrays during parsing, to avoid overhead of
** reallocating to size 1, then 2, and then 4. All these arrays
** will be reallocated to exact sizes or erased when parsing ends.
*/
#define MINSIZEARRAY	4


void *luaM_growaux_ (lua_State *L, void *block, int nelems, int *psize,
                     unsigned size_elems, int limit, const char *what) {
  void *newblock;
  int size = *psize;
  if (nelems + 1 <= size)  /* does one extra element still fit? */
    return block;  /* nothing to be done */
  if (size >= limit / 2) {  /* cannot double it? */
    if (l_unlikely(size >= limit))  /* cannot grow even a little? */
      luaG_runerror(L, "too many %s (limit is %d)", what, limit);
    size = limit;  /* still have at least one free place */
  }
  else {
    size *= 2;
    if (size < MINSIZEARRAY)
      size = MINSIZEARRAY;  /* minimum size */
  }
  lua_assert(nelems + 1 <= size && size <= limit);
  /* 'limit' ensures that multiplication will not overflow */
  newblock = luaM_saferealloc_(L, block, cast_sizet(*psize) * size_elems,
                                         cast_sizet(size) * size_elems);
  *psize = size;  /* update only when everything else is OK */
  return newblock;
}


/*
** In prototypes, the size of the array is also its number of
** elements (to save memory). So, if it cannot shrink an array
** to its number of elements, the only option is to raise an
** error.
*/
void *luaM_shrinkvector_ (lua_State *L, void *block, int *size,
                          int final_n, unsigned size_elem) {
  void *newblock;
  size_t oldsize = cast_sizet(*size) * size_elem;
  size_t newsize = cast_sizet(final_n) * size_elem;
  lua_assert(newsize <= oldsize);
  newblock = luaM_saferealloc_(L, block, oldsize, newsize);
  *size = final_n;
  return newblock;
}

/* }================================================================== */


l_noret luaM_toobig (lua_State *L) {
  luaG_runerror(L, "memory allocation error: block too big");
}


/*
** Free memory
*/
void luaM_free_ (lua_State *L, void *block, size_t osize) {
  global_State *g = G(L);
  lua_assert((osize == 0) == (block == NULL));
  g->GCdebt += cast(l_mem, osize);
  if (!(ispool(g) && block != NULL &&
        poolfastput((luaM_Pool *)g->ud, block, osize)))
    callfrealloc(g, block, osize, 0);  /* (frees never fail or call Lua) */
}


/*
** In case of allocation fail, this function will do an emergency
** collection to free some memory and then try the allocation again.
*/
static void *tryagain (lua_State *L, void *block,
                       size_t osize, size_t nsize) {
  global_State *g = G(L);
  if (cantryagain(g)) {
    luaC_fullgc(L, 1);  /* try to free some memory... */
    return callfrealloc(g, block, osize, nsize);  /* try again */
  }
  else return NULL;  /* cannot run an emergency collection */
}


/*
** Generic allocation routine.
*/
void *luaM_realloc_ (lua_State *L, void *block, size_t osize, size_t nsize) {
  void *newblock;
  global_State *g = G(L);
  lua_assert((osize == 0) == (block == NULL));
  newblock = firsttry(g, block, osize, nsize);
  if (l_unlikely(newblock == NULL && nsize > 0)) {
    newblock = tryagain(L, block, osize, nsize);
    if (newblock == NULL)  /* still no memory? */
      return NULL;  /* do not update 'GCdebt' */
  }
  lua_assert((nsize == 0) == (newblock == NULL));
  g->GCdebt -= cast(l_mem, nsize) - cast(l_mem, osize);
  return newblock;
}


void *luaM_saferealloc_ (lua_State *L, void *block, size_t osize,
                                                    size_t nsize) {
  void *newblock = luaM_realloc_(L, block, osize, nsize);
  if (l_unlikely(newblock == NULL && nsize > 0))  /* allocation failed? */
    luaM_error(L);
  return newblock;
}


static pool_noinline void *mallocslow (lua_State *L, size_t size, int tag) {
  global_State *g = G(L);
  void *newblock = firsttry(g, NULL, cast_sizet(tag), size);
  if (l_unlikely(newblock == NULL)) {
    newblock = tryagain(L, NULL, cast_sizet(tag), size);
    if (newblock == NULL)
      luaM_error(L);
  }
  g->GCdebt -= cast(l_mem, size);
  return newblock;
}


void *luaM_malloc_ (lua_State *L, size_t size, int tag) {
  if (size == 0)
    return NULL;  /* that's all */
  else {
    global_State *g = G(L);
    if (ispool(g)) {
      void *newblock = poolfastget((luaM_Pool *)g->ud, size);
      if (l_likely(newblock != NULL)) {
        g->GCdebt -= cast(l_mem, size);
        return newblock;
      }
    }
    return mallocslow(L, size, tag);
  }
}
