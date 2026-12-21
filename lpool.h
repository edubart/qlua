/*
** lpool.h
** Small-object pool allocator for the standalone interpreter (not part
** of the Lua library; see lpool.c)
*/

#ifndef lpool_h
#define lpool_h

#include <stddef.h>

#include "lua.h"


typedef struct lpool_Pool lpool_Pool;

/* new pool holding one reference for the caller, or NULL */
lpool_Pool *lpool_create (void);

/* drop the caller's reference; the pool frees itself when no block
   allocated from it is live any more (e.g., after 'lua_close') */
void lpool_release (lpool_Pool *p);

/* a standard 'lua_Alloc'; 'ud' is the pool */
void *lpool_alloc (void *ud, void *ptr, size_t osize, size_t nsize);

/* like 'luaL_newstate', with the pool allocator */
lua_State *lpool_newstate (void);


/*
** lua.c (compiled with LUA_USE_LPOOL) creates its state through this
** macro.  Not under AddressSanitizer (one malloc block per object), not
** with LUAI_NOPOOL (for measuring the pool), and not when a user header
** already redefines 'luaL_newstate' (e.g., ltests.h).
*/
#if !defined(lpool_c) && !defined(luaL_newstate) && \
    !defined(__SANITIZE_ADDRESS__) && !defined(LUAI_NOPOOL)
#define luaL_newstate()		lpool_newstate()
#endif

#endif
