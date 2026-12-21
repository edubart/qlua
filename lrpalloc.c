/*
** lrpalloc.c
** srpmalloc as the allocator of the standalone interpreter
**
** Not part of the Lua library: 'luaL_newstate' keeps the C library's
** realloc/free, and malloc/free are not replaced (C modules keep using
** them).  lua.c creates its state with 'lrp_newstate' (see lrpalloc.h):
** 'lua_newstate' with an allocator on srpmalloc (rpmalloc/, vendored
** unmodified, compiled here as part of this file), plus the panic and
** warning functions that 'luaL_newstate' installs (static in lauxlib.c,
** so copied below).  Wiring as in Nelua's bundled interpreter.
** srpmalloc is single-threaded: only the state of lua.c, used by the
** main thread, allocates from it.  'rpmalloc_finalize' is never called:
** the memory goes back to the system when the process exits.
*/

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


static void *lrp_alloc (void *ud, void *ptr, size_t osize, size_t nsize) {
  (void)ud;  /* not used */
  if (nsize == 0) {
    rpfree(ptr);  /* rpfree(NULL) does nothing */
    return NULL;
  }
  else  /* 'osize' is exact when 'ptr' != NULL (ignored when NULL) */
    return rpaligned_realloc(ptr, 16, nsize, osize, 0);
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
#if PLATFORM_POSIX
  if (!rpmalloc_is_thread_initialized()) {  /* not initialized yet? */
    /* srpmalloc does not check that mapping its heap (about 1 MB)
       succeeds: make sure it will */
    void *probe = mmap(NULL, (size_t)2 << 20, PROT_READ | PROT_WRITE,
                       MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (probe == MAP_FAILED)
      return NULL;
    munmap(probe, (size_t)2 << 20);
  }
#endif
  rpmalloc_initialize();  /* (does nothing if already done) */
  if (!rpmalloc_is_thread_initialized())  /* could not map its heap? */
    return NULL;
  L = lua_newstate(lrp_alloc, NULL, luaL_makeseed(NULL));
  if (L != NULL) {
    lua_atpanic(L, &lrp_panic);
    lua_setwarnf(L, warnfon, L);
  }
  return L;
}
