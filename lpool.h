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

#endif
