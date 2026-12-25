/*
** lrpalloc.c
** Allocator of the standalone interpreter
**
** Not part of the Lua library: 'luaL_newstate' keeps the C library's
** realloc/free, and malloc/free are not replaced (C modules keep using
** them).  lua.c creates its state with 'lrp_newstate' (see lrpalloc.h):
** 'lua_newstate' with the allocator below, plus the panic and warning
** functions that 'luaL_newstate' installs (static in lauxlib.c, so
** copied below).
** The allocator is single-threaded: only the state of lua.c, used by the
** main thread, allocates from it.  It is never closed: the memory goes
** back to the system when the process exits, and the allocator must
** outlive 'lua_close': a C module can take 'lrp_alloc' with
** 'lua_getallocf' and free through it from an exit handler.
**
** Written for Lua, after rpmalloc by Mattias Jansson and its
** single-threaded fork srpmalloc by Eduardo Bart (both public domain), which
** it replaced: spans of 64 KB for one size class each, free lists filled
** page by page.  Steps of 8 bytes and growing large blocks by 'mremap' are
** as in LuaJIT's allocator by Mike Pall (after Doug Lea's).
** Test: testes-jit/rpalloctest.c
*/

#if defined(__linux__) && !defined(_GNU_SOURCE)
#define _GNU_SOURCE  /* mremap */
#endif
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#if defined(_WIN32)
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#else
#include <sys/mman.h>
#endif

#include "lua.h"
#include "lauxlib.h"
#include "llimits.h"

#include "lrpalloc.h"


/*
** {==================================================================
** The allocator
** ===================================================================
**
** Memory comes from the system in regions of 4 MB, aligned to their size and
** divided into 64 slots of 64 KB.  A slot is a 'Span' of blocks of one
** size class, and larger blocks take several slots in a row; blocks above
** 2 MB have a mapping of their own, laid out as a region.  All Spans of a
** region are in its first page, so a block's address gives its Span, and
** Spans do not compete for the same lines of the cache, as headers at the
** start of each slot do.
**
** The free blocks of a class are in a list ('H.free'), from which blocks
** are taken until it is empty; then it gets all free blocks of one of the
** class's spans.  Freed blocks go to the list of their span.  Lua's sweep
** frees a list from the newest object to the oldest, so the blocks
** of a span are used again in the order of their addresses.
**
** Blocks are aligned to 8 bytes, and to 16 if their size is a multiple of
** 16, as that of every C type that needs it is.
**
** 'left' counts the frees until something has to be done: in a span
** that is in no list, one, which puts it into the list of its class; in one
** of that list, as many as it has blocks in use.  So freeing has only
** one test for all rare cases (large blocks have a 'left' of 1).
** A span with no block in use stays with its class, blocks linked,
** until another class or a large block needs its slot.
*/

#define SLOTBITS	16
#define SLOTSIZE	((size_t)1 << SLOTBITS)
#define NSLOTS		64
#define REGIONSIZE	(SLOTSIZE * NSLOTS)
#define PAGEUNIT	((size_t)4096)  /* (need not be the system's page) */

#define MAXSMALL	1024	/* classes in steps of 8 bytes up to here */
#define MAXMEDIUM	28736	/* then 8 for each power of 2, plus 64 bytes */
#define NCLASSES	168	/* 'sizeclass(MAXMEDIUM)' + 1 */
#define MAXSLOTS	32	/* slots of the largest block in a region */

/* pages of 2 MB are asked for (Linux) once this much is mapped: random
   access then misses the TLB less, and 2 MB more no longer count */
#if !defined(HUGEPAGESFROM)
#define HUGEPAGESFROM	((size_t)16 << 20)
#endif

/* free memory to keep at first, see 'H.limit' */
#if !defined(KEEPSIZE)
#define KEEPSIZE	((size_t)8 << 20)
#endif

#define NHUGE		32	/* free blocks above 2 MB that are kept */

typedef void *__attribute__((may_alias)) Link;
typedef unsigned long long Mask;	/* a bit for each slot */

typedef union Span {
  struct {
    void *free;  /* its freed blocks */
    unsigned int left;  /* frees until 'freeslow' must look at it */
    unsigned int size;  /* of a block; 0 for blocks of whole slots */
    unsigned short ninit;  /* blocks that have been linked so far */
    unsigned short count;  /* blocks that it has room for */
    lu_byte cls;  /* size class */
    lu_byte listed;  /* in the list 'H.partial' of its class? */
    lu_byte nslots;  /* of a large block; 0 for one above 2 MB */
    union Span *next, *prev;  /* in 'H.partial' or (next only) 'H.empty' */
  } s;
  char size[64];  /* a line of the cache */
} Span;

typedef struct Region {
  Span span[NSLOTS];
  Mask free;  /* slots not in use */
  Mask dirty;  /* those that have been used since they came from the system,
                  but never slot 0: with the Spans in it, it has to stay */
  struct Region *next, *prev;  /* in 'H.regions' */
  size_t size;  /* bytes mapped */
} Region;

#define REGIONHEAD	((sizeof(Region) + 63) & ~(size_t)63)

static struct {
  void *free[NCLASSES];  /* free blocks ready to be taken */
  Span *partial[NCLASSES];  /* spans with free blocks, some in use */
  Span *empty[NCLASSES];  /* spans with all their blocks free */
  Region *regions;  /* those with free slots */
  Region *huge[NHUGE];  /* freed blocks above 2 MB, the last one first */
  uintptr_t last;  /* where the last mapping is */
  size_t mapped;  /* bytes mapped now */
  size_t kept;  /* bytes of free memory: dirty slots, empty spans, 'huge' */
  size_t limit;  /* most bytes to keep, less KEEPSIZE.  Memory that was given
                    back and is needed again raises it, so that a program
                    that drops and makes large structures again and again
                    does not get each page anew, which the system clears */
  size_t givenback;  /* bytes given back, less those needed again */
  size_t low;  /* least value of 'kept' since the last 'lookback' */
  size_t taken;  /* bytes of blocks made ready since then */
  size_t look;  /* value of 'taken' for the next one */
  unsigned int nempty;  /* spans in 'empty' */
  unsigned int victim;  /* class that lost an empty span last */
} H;


#define regionof(p)	((Region *)((uintptr_t)(p) & ~(REGIONSIZE - 1)))
#define slotof(p)	(((uintptr_t)(p) >> SLOTBITS) & (NSLOTS - 1))
#define spanof(p)	(&regionof(p)->span[slotof(p)])


/*
** The usual cases.  'lmem.c' and the JIT call 'lrp_alloc' directly when it is
** the state's allocator, and link-time optimization inlines it there.
** Inlined, the compiler sees a block both as a free block (a link to
** the next one) and as the caller's object, two types that it may assume
** not to overlap: the link is 'may_alias', and 'noipa' hides the other
** functions' accesses.
*/

#if defined(__clang__)  /* (has no 'noipa', nor GCC's analysis of types) */
#define noipa	noinline
#endif

static __attribute__((noipa)) void *newslow (size_t size);
static __attribute__((noipa)) void freeslow (Span *s);
static __attribute__((noipa)) void *resize (void *p, size_t osize, size_t size);

static inline void *newblock (size_t size) {
  if (l_likely(size <= MAXSMALL)) {
    size_t c = (size + 7) >> 3;
    void *b = H.free[c];
    if (l_likely(b != NULL)) {
      H.free[c] = *(Link *)b;
      return b;
    }
  }
  return newslow(size);
}

static inline void freeblock (void *p) {
  if (l_likely(p != NULL)) {
    Span *s = spanof(p);
    *(Link *)p = s->s.free;
    s->s.free = p;
    if (l_unlikely(--s->s.left == 0))
      freeslow(s);
  }
}


/*
** Memory of the system: 'osmap' returns new memory aligned to
** REGIONSIZE or NULL, 'osunmap' gives all of it back, 'osresize' changes
** its size, maybe moves it, or returns NULL, and 'ospurge' gives back pages
** that stay mapped, with any contents when used again.
*/

#if defined(_WIN32)

static void *osmap (size_t size) {
  int i;
  for (i = 0; i < 16; i++) {  /* (another thread may take the place) */
    char *p = (char *)VirtualAlloc(NULL, size + REGIONSIZE, MEM_RESERVE,
                                   PAGE_NOACCESS);
    if (p == NULL) return NULL;
    VirtualFree(p, 0, MEM_RELEASE);
    p = (char *)regionof(p + REGIONSIZE - 1);
    p = (char *)VirtualAlloc(p, size, MEM_RESERVE | MEM_COMMIT,
                             PAGE_READWRITE);
    if (p != NULL) return p;
  }
  return NULL;
}

static void osunmap (void *p, size_t size) {
  (void)size;
  VirtualFree(p, 0, MEM_RELEASE);
}

static void *osresize (void *p, size_t osize, size_t size) {
  (void)p; (void)osize; (void)size;
  return NULL;
}

static void ospurge (void *p, size_t size) {
  VirtualAlloc(p, size, MEM_RESET, PAGE_READWRITE);
}

#else

#define newmap(at,size)  \
  mmap(at, size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0)

static void askhuge (void *p, size_t size) {
#if defined(MADV_HUGEPAGE)  /* (blocks of a few MB are often half empty) */
  if (H.mapped + size >= HUGEPAGESFROM &&
      (size == REGIONSIZE || size >= 2 * REGIONSIZE))
    madvise(p, size, MADV_HUGEPAGE);
#else
  (void)p; (void)size;
#endif
}

static void *osmap (size_t size) {
  /* below the last one there is mostly room */
  char *p = (char *)newmap((H.last > size) ? regionof(H.last - size) : NULL, size);
  if (p == (char *)MAP_FAILED) return NULL;
  if (p != (char *)regionof(p)) {  /* take more and cut it */
    size_t head;
    munmap(p, size);
    p = (char *)newmap(NULL, size + REGIONSIZE);
    if (p == (char *)MAP_FAILED) return NULL;
    head = (size_t)((char *)regionof(p + REGIONSIZE - 1) - p);
    if (head > 0) munmap(p, head);
    p += head;
    if (head < REGIONSIZE) munmap(p + size, REGIONSIZE - head);
  }
  H.last = (uintptr_t)p;
  askhuge(p, size);
  return p;
}

/* (moves a mapping that grows to a free place, without copying it) */
static void *osresize (void *p, size_t osize, size_t size) {
#if defined(MREMAP_FIXED)
  void *n;
  if (size <= osize) {
    if (size < osize) munmap((char *)p + size, osize - size);
    return p;
  }
  n = osmap(size);  /* (only for its place) */
  if (n == NULL) return NULL;
  if (mremap(p, osize, size, MREMAP_MAYMOVE | MREMAP_FIXED, n) == MAP_FAILED) {
    munmap(n, size);
    return NULL;
  }
  askhuge(n, size);
  return n;
#else
  (void)p; (void)osize; (void)size;
  return NULL;
#endif
}

static void osunmap (void *p, size_t size) {
  munmap(p, size);
}

static void ospurge (void *p, size_t size) {
#if defined(MADV_FREE_REUSABLE)  /* macOS */
  madvise(p, size, MADV_FREE_REUSABLE);
#else
  madvise(p, size, MADV_DONTNEED);
#endif
}

#endif

#if !defined(lrp_osmap)  /* (the test puts its own in between) */
#define lrp_osmap	osmap
#define lrp_osunmap	osunmap
#define lrp_osresize	osresize
#define lrp_ospurge	ospurge
#endif


/* 'n' lowest bits */
#define bits(n)		(~(Mask)0 >> (NSLOTS - (n)))

/* where 'n' set bits in a row begin */
static Mask runs (Mask m, unsigned int n) {
  while (n > 1) {
    unsigned int k = n / 2;
    m &= m >> k;
    n -= k;
  }
  return m;
}


static void link_region (Region *r) {
  r->prev = NULL;
  r->next = H.regions;
  if (r->next) r->next->prev = r;
  H.regions = r;
}

static void unlink_region (Region *r) {
  if (r->prev) r->prev->next = r->next;
  else H.regions = r->next;
  if (r->next) r->next->prev = r->prev;
}

static void giveback (Region *r) {
  H.mapped -= r->size;
  lrp_osunmap(r, r->size);
}

/* 'size' bytes of the memory that was kept are used again or given back */
static void unkeep (size_t size) {
  H.kept -= size;
  if (H.kept < H.low) H.low = H.kept;
}

/* new memory is needed: had the limit been higher, how much of it would
   still be there? */
static void learn (size_t size) {
  if (size > H.givenback) size = H.givenback;
  H.givenback -= size;
  H.limit += size;
}


/* bytes in the slots 'm' */
#define slotbytes(m)	((size_t)__builtin_popcountll(m) * SLOTSIZE)


/* 'n' slots from the one of 's' on are free */
static void freeslots (Span *s, unsigned int n) {
  Region *r = regionof(s);
  Mask m = bits(n) << (s - r->span);
  if (r->free == 0) link_region(r);
  r->free |= m;
  H.kept += slotbytes(m & r->dirty);
}


/* spans without blocks in use give up their slots */
static void freeempty (void) {
  int c;
  for (c = 0; H.nempty > 0; c++) {
    Span *s;
    while ((s = H.empty[c]) != NULL) {
      H.empty[c] = s->s.next;
      H.nempty--;
      freeslots(s, 1);
      unkeep(SLOTSIZE);
    }
  }
}


/*
** Give free memory back to the system until at most 'most' bytes are kept:
** the oldest blocks above 2 MB, then whole regions, then slots
*/
static void trim (size_t most) {
  size_t before = H.kept;
  Region *r, *next;
  int i;
  for (i = NHUGE - 1; i >= 0 && H.kept > most; i--) {
    if ((r = H.huge[i]) != NULL) {
      H.huge[i] = NULL;
      unkeep(r->size);
      giveback(r);
    }
  }
  if (H.kept > most) freeempty();
  for (r = H.regions; r != NULL && (H.kept > most || most == 0); r = next) {
    next = r->next;
    if (r->free == bits(NSLOTS)) {
      unkeep(slotbytes(r->dirty));
      unlink_region(r);
      giveback(r);
    }
  }
  for (r = H.regions; r != NULL && H.kept > most; r = r->next) {
    Mask m = r->free & r->dirty;
    r->dirty &= ~m;
    while (m != 0) {
      unsigned int s = (unsigned int)__builtin_ctzll(m);
      unsigned int n = (unsigned int)__builtin_ctzll(~(m >> s));
      lrp_ospurge((char *)r + s * SLOTSIZE, n * SLOTSIZE);
      unkeep(n * SLOTSIZE);
      m &= ~(bits(n) << s);
    }
  }
  H.givenback += before - H.kept;
}

/*
** Memory that was kept all the time while the program took four times as
** much is no longer needed: a peak is over.  All but KEEPSIZE of it
** goes back.  (If that was wrong, getting it again costs little
** compared to what the program has allocated since.)
*/
static void lookback (void) {
  if (H.low > KEEPSIZE) {
    size_t size = H.low - KEEPSIZE;
    H.limit -= (size < H.limit) ? size : H.limit;
    trim(H.kept - size);
  }
  H.low = H.kept;
  H.taken = 0;
  H.look = 4 * (H.kept + KEEPSIZE);
}

/* too much free memory? */
#define checklimit()  \
  { if (l_unlikely(H.kept > KEEPSIZE + H.limit))  \
      trim((KEEPSIZE + H.limit) / 2); }


/* new memory; when there is none, all that is free goes back first */
static Region *newmem (size_t size) {
  Region *r = (Region *)lrp_osmap(size);
  if (l_unlikely(r == NULL)) {
    size_t mapped = H.mapped, givenback = H.givenback;
    trim(0);
    H.givenback = givenback;  /* (no reason to keep more) */
    if (mapped == H.mapped || (r = (Region *)lrp_osmap(size)) == NULL)
      return NULL;
  }
  H.mapped += size;
  r->size = size;
  return r;
}


/* 'n' free slots in a row, the first one not slot 0 if 'not0' */
static Span *takeslots (Mask dirty, unsigned int n, int not0) {
  Region *r;
  for (r = H.regions; r != NULL; r = r->next) {
    Mask m = runs(r->free & (r->dirty | ~dirty), n);
    if (not0) m &= ~(Mask)1;
    if (m != 0) {
      unsigned int s = (unsigned int)__builtin_ctzll(m);
      Mask taken = bits(n) << s;
      unkeep(slotbytes(taken & r->dirty));
      learn(slotbytes(taken & ~r->dirty & ~(Mask)1));
      r->dirty |= taken & ~(Mask)1;
      r->free &= ~taken;
      if (r->free == 0) unlink_region(r);
      return &r->span[s];
    }
  }
  return NULL;
}

#define DIRTY	(~(Mask)0)

/*
** Slots for a new span or large block: used ones first, since each page of
** the others costs a page fault, and a single one from another class
** that has an empty span
*/
static Span *newslots (unsigned int n, int not0) {
  Region *r;
  Span *s = NULL;
  if (H.kept > 0)
    s = takeslots(DIRTY, n, not0);
  if (s == NULL && n == 1 && !not0 && H.nempty > 0) {
    while ((s = H.empty[H.victim]) == NULL)
      H.victim = (H.victim + 1) % NCLASSES;
    H.empty[H.victim] = s->s.next;
    H.nempty--;
    unkeep(SLOTSIZE);
    return s;
  }
  if (s == NULL)
    s = takeslots(0, n, not0);
  if (s == NULL && H.nempty > 0) {
    freeempty();
    s = takeslots(0, n, not0);
  }
  if (s == NULL && (r = newmem(REGIONSIZE)) != NULL) {
    r->free = bits(NSLOTS);
    r->dirty = 0;
    link_region(r);
    s = takeslots(0, n, not0);
  }
  return s;
}


/* first block of a span */
static char *blocksof (const Span *s) {
  Region *r = regionof(s);
  size_t i = (size_t)(s - r->span);
  return (char *)r + ((i == 0) ? REGIONHEAD : i * SLOTSIZE);
}


static unsigned int sizeclass (size_t size) {
  if (size <= MAXSMALL)
    return (unsigned int)((size + 7) >> 3);
  else {  /* Lua's arrays and hash parts are a little larger than 2^n * 9
             and 2^n * 24 bytes: the 64 bytes make them fit well */
    unsigned int x = (unsigned int)size - 65;
    unsigned int b = 31u - (unsigned int)__builtin_clz(x);
    return 122 + (b - 9) * 8 + ((x >> (b - 3)) & 7);
  }
}

static unsigned int classsize (unsigned int c) {
  if (c <= MAXSMALL / 8)  /* (a 'Table' has a line of the cache) */
    return (c == 7) ? 64 : c * 8;
  else {
    unsigned int k = c - 122;
    return ((k % 8 + 9) << (k / 8 + 6)) + 64;
  }
}


/*
** Link the next blocks of a span, those that begin in one page, so that
** memory not needed is not touched.  Spans begin at different pages:
** if all began at the first one, these, being used most, would
** compete for the same entries of the TLB (2-4% of the time of Lua
** programs on x86-64).
*/
static void *linkblocks (Span *s) {
  char *blocks = blocksof(s);
  size_t size = s->s.size;
  unsigned int first = (unsigned int)(slotof(blocks) % (SLOTSIZE / PAGEUNIT)
                                      * PAGEUNIT / size);
  unsigned int i, n;
  char *b;
  if (first >= s->s.count) first = 0;
  i = first + s->s.ninit;
  n = s->s.count - s->s.ninit;
  if (i >= s->s.count) i -= s->s.count;
  if (n > s->s.count - i) n = s->s.count - i;
  b = blocks + i * size;
  i = (unsigned int)((PAGEUNIT - ((uintptr_t)b & (PAGEUNIT - 1)) + size - 1)
                     / size);
  if (n > i) n = i;
  s->s.ninit = (unsigned short)(s->s.ninit + n);
  H.taken += n * size;
  for (i = 1; i < n; i++, b += size)
    *(Link *)b = b + size;
  *(Link *)b = NULL;
  return b - (n - 1) * size;
}


static void unlist (Span *s) {
  if (s->s.prev) s->s.prev->s.next = s->s.next;
  else H.partial[s->s.cls] = s->s.next;
  if (s->s.next) s->s.next->s.prev = s->s.prev;
  s->s.listed = 0;
}

static void enlist (Span *s) {
  Span **l = &H.partial[s->s.cls];
  s->s.prev = NULL;
  s->s.next = *l;
  if (*l) (*l)->s.prev = s;
  *l = s;
  s->s.listed = 1;
}


/* a block of class 'c', whose list is empty */
static void *newofclass (unsigned int c) {
  void *b;
  Span *s = H.partial[c];
  if (s == NULL) {
    s = H.empty[c];
    if (s != NULL) {
      H.empty[c] = s->s.next;
      H.nempty--;
      unkeep(SLOTSIZE);
    }
    else {
      s = newslots(1, 0);
      if (s == NULL) return NULL;
      s->s.free = NULL;
      s->s.cls = (lu_byte)c;
      s->s.size = classsize(c);
      s->s.count = (unsigned short)(
        (SLOTSIZE - ((s == regionof(s)->span) ? REGIONHEAD : 0)) / s->s.size);
      s->s.ninit = 0;
    }
    enlist(s);
  }
  b = s->s.free;
  if (b != NULL) {
    H.taken += (size_t)(s->s.ninit - s->s.left) * s->s.size;
    s->s.free = NULL;
  }
  else b = linkblocks(s);
  /* now all its blocks that were ever linked count as used */
  if (s->s.ninit == s->s.count) {
    unlist(s);
    s->s.left = 1;
  }
  else
    s->s.left = s->s.ninit;
  H.free[c] = *(Link *)b;
  if (l_unlikely(H.taken >= H.look)) lookback();
  return b;
}


static void *newlarge (size_t size) {
  unsigned int n = (unsigned int)((size + SLOTSIZE - 1) >> SLOTBITS);
  Span *s = newslots(n, size + REGIONHEAD > n * SLOTSIZE);
  if (s == NULL) return NULL;
  s->s.free = NULL;
  s->s.size = 0;
  s->s.left = 1;
  s->s.nslots = (lu_byte)n;
  H.taken += size;
  return blocksof(s);
}


/* bytes to map for a block of 'size' above 2 MB */
#define hugesize(size)  \
	(((size) + REGIONHEAD + SLOTSIZE - 1) & ~(SLOTSIZE - 1))

/* change the size of a region of one block; NULL if it stays as it was */
static Region *resizehuge (Region *r, size_t size) {
  size_t old = r->size;
  r = (Region *)lrp_osresize(r, old, size);
  if (r != NULL) {
    r->size = size;
    H.mapped += size - old;
  }
  return r;
}

/* the kept block nearest to 'size', if its pages are worth taking: as it
   is when at most 1/4 larger, else cut or grown to 'size' */
static Region *kepthuge (size_t size) {
  size_t best = size / 2 + 1, old;
  int i, b = -1;
  Region *r;
  for (i = 0; i < NHUGE; i++) {
    if ((r = H.huge[i]) != NULL) {
      size_t d = (r->size > size) ? r->size - size : size - r->size;
      if (d < best) { best = d; b = i; }
    }
  }
  if (b < 0) return NULL;
  r = H.huge[b];
  old = r->size;
  if ((old < size || best > size / 4) && (r = resizehuge(r, size)) == NULL)
    return NULL;
  H.huge[b] = NULL;
  unkeep(old);
  return r;
}

static void *newhuge (size_t size) {
  Region *r;
  if (size > ((size_t)-1) / 2) return NULL;
  size = hugesize(size);
  r = kepthuge(size);
  if (r == NULL) {
    learn(size);
    r = newmem(size);
    if (r == NULL) return NULL;
  }
  r->span[0].s.free = NULL;
  r->span[0].s.size = 0;
  r->span[0].s.left = 1;
  r->span[0].s.nslots = 0;
  H.taken += size;
  return (char *)r + REGIONHEAD;
}


static void *newslow (size_t size) {
  if (size <= MAXMEDIUM) {
    unsigned int c = sizeclass(size);
    void *b = H.free[c];
    if (b == NULL) return newofclass(c);
    H.free[c] = *(Link *)b;
    return b;
  }
  else if (size <= MAXSLOTS * SLOTSIZE)
    return newlarge(size);
  else
    return newhuge(size);
}


/* 'left' of 's' became 0 */
static void freeslow (Span *s) {
  if (s->s.size > 0) {
    if (!s->s.listed) {  /* first free block? */
      enlist(s);
      s->s.left = s->s.count - 1u;  /* (a span has room for two or more) */
      return;
    }
    unlist(s);
    s->s.next = H.empty[s->s.cls];
    H.empty[s->s.cls] = s;
    H.nempty++;
    H.kept += SLOTSIZE;
  }
  else if (s->s.nslots > 0) {
    freeslots(s, s->s.nslots);
  }
  else {
    Region *r = regionof(s);
    int i;
    H.kept += r->size;
    for (i = 0; i < NHUGE && r != NULL; i++) {  /* up to a free place... */
      Region *old = H.huge[i];  /* ... all move by one */
      H.huge[i] = r;
      r = old;
    }
    if (r != NULL) {  /* no place for the oldest one? */
      unkeep(r->size);
      H.givenback += r->size;
      giveback(r);
    }
  }
  checklimit();
}


/* bytes that the block 'p' has room for */
static size_t roomof (void *p) {
  Span *s = spanof(p);
  if (s->s.size > 0) return s->s.size;
  else return ((s->s.nslots > 0) ? s->s.nslots * SLOTSIZE : regionof(p)->size)
              - ((uintptr_t)p & (SLOTSIZE - 1));
}


static void *resize (void *p, size_t osize, size_t size) {
  size_t room = roomof(p);
  void *b;
  if (size <= room && size > room / 2 &&
      ((uintptr_t)p % 16 == 0 || size % 16 != 0))  /* still aligned? */
    return p;
  if (size > room && room > MAXSLOTS * SLOTSIZE && size <= ((size_t)-1) / 2) {
    Region *r = regionof(p);  /* a block above 2 MB grows (a string buffer) */
    size_t old = r->size;
    r = resizehuge(r, hugesize(size));
    if (r != NULL) {
      H.taken += r->size - old;
      return (char *)r + REGIONHEAD;
    }
  }
  b = newblock(size);
  if (b == NULL)
    return (size <= room) ? p : NULL;
  memcpy(b, p, (osize < size) ? osize : size);
  freeblock(p);
  return b;
}

/* }================================================================== */


#if defined(__AVX2__)
/* glibc has asked the CPU already: each question takes a virtual machine
   about 10 microseconds, and GCC's function asks ten */
#if defined(__has_include) && __has_include(<sys/platform/x86.h>)
#include <sys/platform/x86.h>
#define hasavx2()	CPU_FEATURE_ACTIVE(AVX2)
#else
#define hasavx2()	(__builtin_cpu_init(), __builtin_cpu_supports("avx2"))
#endif
/* a message instead of an illegal instruction (see MARCH in the makefile) */
static __attribute__((constructor)) void checkcpu (void) {
  if (!hasavx2()) {
    fputs("lua: built for CPUs with AVX2; use 'make MARCH=x86-64'\n", stderr);
    exit(EXIT_FAILURE);
  }
}
#endif


extern void *lrp_alloc (void *ud, void *ptr, size_t osize, size_t nsize);

inline void *lrp_alloc (void *ud, void *ptr, size_t osize, size_t nsize) {
  (void)ud;  /* not used */
  if (nsize == 0) {
    freeblock(ptr);
    return NULL;
  }
  else if (ptr == NULL)  /* new block? ('osize' is a type tag) */
    return newblock(nsize);
  else  /* 'osize' is exact */
    return resize(ptr, osize, nsize);
}


/*
** Panic and warning functions: copies of lauxlib.c's
*/

static int lrp_panic (lua_State *L) {
  const char *msg = (lua_type(L, -1) == LUA_TSTRING)
                  ? lua_tostring(L, -1)
                  : "error object is not a string";
  lua_writestringerror("PANIC: unprotected error in call to Lua API (%s)\n",
                        msg);
  return 0;  /* return to Lua to abort */
}

static void warnfoff (void *ud, const char *message, int tocont);
static void warnfon (void *ud, const char *message, int tocont);
static void warnfcont (void *ud, const char *message, int tocont);

static int checkcontrol (lua_State *L, const char *message, int tocont) {
  if (tocont || *(message++) != '@')  /* not a control message? */
    return 0;
  else {
    if (strcmp(message, "off") == 0)
      lua_setwarnf(L, warnfoff, L);  /* turn warnings off */
    else if (strcmp(message, "on") == 0)
      lua_setwarnf(L, warnfon, L);   /* turn warnings on */
    return 1;  /* it was a control message */
  }
}

static void warnfoff (void *ud, const char *message, int tocont) {
  checkcontrol((lua_State *)ud, message, tocont);
}

static void warnfcont (void *ud, const char *message, int tocont) {
  lua_State *L = (lua_State *)ud;
  lua_writestringerror("%s", message);  /* write message */
  if (tocont)  /* not the last part? */
    lua_setwarnf(L, warnfcont, L);  /* to be continued */
  else {  /* last part */
    lua_writestringerror("%s", "\n");  /* finish message with end-of-line */
    lua_setwarnf(L, warnfon, L);  /* next call is a new message */
  }
}

static void warnfon (void *ud, const char *message, int tocont) {
  if (checkcontrol((lua_State *)ud, message, tocont))  /* control message? */
    return;  /* nothing else to be done */
  lua_writestringerror("%s", "Lua warning: ");  /* start a new warning */
  warnfcont(ud, message, tocont);  /* finish processing */
}


lua_State *lrp_newstate (void) {
  lua_State *L = lua_newstate(lrp_alloc, NULL, luaL_makeseed(NULL));
  if (L != NULL) {
    lua_atpanic(L, &lrp_panic);
    lua_setwarnf(L, warnfon, L);
  }
  return L;
}
