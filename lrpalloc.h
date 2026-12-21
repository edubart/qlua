/*
** lrpalloc.h
** srpmalloc as the allocator of the standalone interpreter (see lrpalloc.c)
**
** The makefile compiles lua.c with -DLUA_USER_H='"lrpalloc.h"' (lua.h
** includes LUA_USER_H), so the 'luaL_newstate()' call in lua.c creates
** the state with 'lrp_newstate' and lua.c itself stays unchanged.
*/

#ifndef lrpalloc_h
#define lrpalloc_h

/* like 'luaL_newstate', with srpmalloc as the allocator */
extern lua_State *lrp_newstate (void);

#define luaL_newstate()		lrp_newstate()

#endif
