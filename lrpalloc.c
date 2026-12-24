/*
** lrpalloc.c
** srpmalloc as the allocator of the standalone interpreter
**
** Not part of the Lua library: 'luaL_newstate' keeps the C library's
** realloc/free, and malloc/free are not replaced (C modules keep using
** them).  lua.c creates its state with 'lrp_newstate' (see lrpalloc.h):
** 'lua_newstate' with an allocator on srpmalloc (rpmalloc/, vendored
** with the changes listed in rpmalloc/README, compiled here as part of
** this file), plus the panic and warning functions that 'luaL_newstate'
** installs (static in lauxlib.c, so copied below).  Wiring as in
** Nelua's bundled interpreter.
** srpmalloc is single-threaded: only the state of lua.c, used by the
** main thread, allocates from it.  'rpmalloc_finalize' is never called:
** the memory goes back to the system when the process exits, and the
** allocator must outlive 'lua_close': a C module can take 'lrp_alloc'
** with 'lua_getallocf' and free through it from an exit handler.
*/

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "lua.h"
#include "lauxlib.h"
#include "llimits.h"

#include "lrpalloc.h"


/*
** srpmalloc's external names, renamed: the executable exports its
** symbols (-Wl,-E), and a C module with its own rpmalloc must not bind
** to this single-threaded copy.
*/
#define rpmalloc_initialize		lrp_rpmalloc_initialize
#define rpmalloc_initialize_config	lrp_rpmalloc_initialize_config
#define rpmalloc_config			lrp_rpmalloc_config
#define rpmalloc_finalize		lrp_rpmalloc_finalize
#define rpmalloc_thread_initialize	lrp_rpmalloc_thread_initialize
#define rpmalloc_thread_finalize	lrp_rpmalloc_thread_finalize
#define rpmalloc_is_thread_initialized	lrp_rpmalloc_is_thread_initialized
#define rpmalloc			lrp_rpmalloc
#define rpfree				lrp_rpfree
#define rpcalloc			lrp_rpcalloc
#define rprealloc			lrp_rprealloc
#define rpaligned_realloc		lrp_rpaligned_realloc
#define rpaligned_alloc			lrp_rpaligned_alloc
#define rpaligned_calloc		lrp_rpaligned_calloc
#define rpmemalign			lrp_rpmemalign
#define rpposix_memalign		lrp_rpposix_memalign
#define rpmalloc_usable_size		lrp_rpmalloc_usable_size

#include "rpmalloc/srpmalloc.c"


/*
** 'lmem.c' calls 'lrp_alloc' directly when it is the state's allocator,
** and link-time optimization inlines it there: the usual small block
** taken from its size class's free list, or put on its span's.  All
** else is in the functions below.  Inlined, the compiler sees a block
** both as a free block (a link to the next one) and as the caller's
** object, two types that it may assume not to overlap: the link is
** 'may_alias', and 'noipa' hides the other functions' accesses.
*/
typedef void *__attribute__((may_alias)) Link;

#if defined(__clang__)  /* (has no 'noipa', nor GCC's analysis of types) */
#define noipa	noinline
#endif

static __attribute__((noipa)) void *newslow (size_t size) {
  return rpmalloc(size);
}

static __attribute__((noipa)) void freeslow (void *ptr) {
  rpfree(ptr);  /* rpfree(NULL) does nothing */
}

static __attribute__((noipa)) void *resize (void *ptr, size_t osize,
                                            size_t nsize) {
  return rpaligned_realloc(ptr, 16, nsize, osize, 0);
}


/* '_rpmalloc_allocate' of a small size */
static inline void *newblock (size_t size) {
  if (l_likely(size <= SMALL_SIZE_LIMIT)) {
    size_t c = (size + (SMALL_GRANULARITY - 1)) >> SMALL_GRANULARITY_SHIFT;
    heap_size_class_t *sc = &_memory_thread_heap->size_class[c];
    void *block = sc->free_list;
    if (l_likely(block != NULL)) {
      sc->free_list = *(Link *)block;
      return block;
    }
  }
  return newslow(size);
}


/* '_rpmalloc_deallocate' when the span stays in the list it is in */
static inline void freeblock (void *ptr) {
  span_t *span = (span_t *)((uintptr_t)ptr & _memory_span_mask);
  if (l_likely(ptr != NULL && span->size_class < SIZE_CLASS_COUNT &&
               !(span->flags & SPAN_FLAG_ALIGNED_BLOCKS) &&
               !_rpmalloc_span_is_fully_utilized(span) &&
               span->used_count - 1 != span->list_size)) {
    *(Link *)ptr = span->free_list;
    span->used_count--;
    span->free_list = ptr;
  }
  else
    freeslow(ptr);
}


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
  lua_State *L;
  if (rpmalloc_initialize() != 0)  /* could not map its heap? */
    return NULL;  /* (does nothing if already initialized) */
  L = lua_newstate(lrp_alloc, NULL, luaL_makeseed(NULL));
  if (L != NULL) {
    lua_atpanic(L, &lrp_panic);
    lua_setwarnf(L, warnfon, L);
  }
  return L;
}
