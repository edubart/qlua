/*
** testes-jit/corohost.c -- a host for the programs of fuzzgen_coro.lua:
** runs the script argv[1] with a global 'capi', C functions that put the
** C API around compiled frames: lua_callk, lua_pcallk and lua_yieldk with
** continuations, lua_toclose, lua_resume, lua_closethread, a thread used
** again after lua_closethread, count hooks that yield or call Lua, and
** requests for memory that fail.
** Link it with the liblua.a of a JIT build and with that of stock Lua:
**   gcc -IDIR corohost.c -o HOST DIR/liblua.a -lm -ldl -Wl,-E
**   fuzz.sh --gen coro --lua HOST --stock STOCKHOST
*/
#include <stdio.h>
#include <stdlib.h>

#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"

/* continuation of 'callk' and 'tbc': all results and the context */
static int callk_k (lua_State *L, int status, lua_KContext ctx) {
  lua_pushinteger(L, status);
  lua_pushinteger(L, (lua_Integer)ctx);
  return lua_gettop(L) - (ctx == 2);  /* (tbc: slot 1 is its object) */
}

static int callk (lua_State *L) {  /* callk(f, ...) */
  luaL_checkany(L, 1);
  lua_callk(L, lua_gettop(L) - 1, LUA_MULTRET, 1, callk_k);
  return callk_k(L, LUA_OK, 1);
}

static int pcallk_k (lua_State *L, int status, lua_KContext ctx) {
  lua_pushinteger(L, (status == LUA_YIELD) ? LUA_OK : status);
  lua_replace(L, 1);
  (void)ctx;
  return lua_gettop(L);
}

static int pcallk (lua_State *L) {  /* pcallk(f, ...): status, ... */
  luaL_checkany(L, 1);
  lua_pushnil(L);
  lua_insert(L, 1);
  return pcallk_k(L, lua_pcallk(L, lua_gettop(L) - 2, LUA_MULTRET, 0, 3,
                                pcallk_k), 3);
}

/* yieldk(n, ...): yields n + 1 times, returns what the last resume gave */
static int yieldk_k (lua_State *L, int status, lua_KContext ctx) {
  (void)status;
  if (ctx > 0) {
    lua_pushinteger(L, (lua_Integer)ctx);
    return lua_yieldk(L, 1, ctx - 1, yieldk_k);
  }
  return lua_gettop(L);
}

static int yieldk (lua_State *L) {
  int n = (int)luaL_checkinteger(L, 1);
  return lua_yieldk(L, lua_gettop(L) - 1, n, yieldk_k);
}

/* tbc(o, f, ...): calls f with 'o' to be closed; its __close runs when
   this C function returns (and may yield there) */
static int tbc (lua_State *L) {
  luaL_checkany(L, 2);
  lua_toclose(L, 1);
  lua_callk(L, lua_gettop(L) - 2, LUA_MULTRET, 2, callk_k);
  return callk_k(L, LUA_OK, 2);
}

/* closeslot(o, f, ...): the same, but closed before the return */
static int closeslot (lua_State *L) {
  luaL_checkany(L, 2);
  lua_toclose(L, 1);
  lua_call(L, lua_gettop(L) - 2, LUA_MULTRET);
  if (lua_toboolean(L, 1)) lua_closeslot(L, 1);  /* (nil, false: none) */
  return lua_gettop(L) - 1;
}

static int moveresults (lua_State *L, lua_State *co, int status, int n) {
  lua_settop(L, 0);
  luaL_checkstack(L, n + 1, "too many results");
  lua_pushinteger(L, status);
  lua_xmove(co, L, n);
  return n + 1;
}

static int resume (lua_State *L) {  /* resume(co, ...): status, ... */
  lua_State *co = lua_tothread(L, 1);
  int n = lua_gettop(L) - 1, nres, status;
  luaL_argcheck(L, co != NULL && co != L, 1, "other coroutine expected");
  luaL_checkstack(co, n, "too many arguments");
  if (lua_status(co) == LUA_OK && lua_gettop(co) == 0)
    return luaL_error(L, "dead");
  lua_xmove(L, co, n);
  status = lua_resume(co, L, n, &nres);
  if (status != LUA_OK && status != LUA_YIELD) nres = 1;
  return moveresults(L, co, status, nres);
}

static int closeco (lua_State *L) {  /* close(co): status, error */
  lua_State *co = lua_tothread(L, 1);
  int status;
  luaL_argcheck(L, co != NULL && co != L, 1, "other coroutine expected");
  if (lua_status(co) == LUA_OK) {  /* running, normal or dead? */
    lua_Debug ar;
    if (lua_getstack(co, 0, &ar)) return luaL_error(L, "not suspended");
  }
  status = lua_closethread(co, L);
  return moveresults(L, co, status, status != LUA_OK);
}

/* reuse(co, f, ...): closes 'co' and starts it again with f */
static int reuse (lua_State *L) {
  lua_State *co = lua_tothread(L, 1);
  int n = lua_gettop(L) - 1, nres, status;
  lua_Debug ar;
  luaL_argcheck(L, co != NULL && co != L, 1, "other coroutine expected");
  luaL_checkany(L, 2);
  if (lua_status(co) == LUA_OK && lua_getstack(co, 0, &ar))
    return luaL_error(L, "not suspended");
  lua_closethread(co, L);
  lua_settop(co, 0);
  luaL_checkstack(co, n, "too many arguments");
  lua_xmove(L, co, n);
  status = lua_resume(co, L, n - 1, &nres);
  if (status != LUA_OK && status != LUA_YIELD) nres = 1;
  return moveresults(L, co, status, nres);
}

/* hook(co, n, f): count hook every n instructions: calls the global
   HOOK if 'f' is true, else yields (once) */
static void hookcall (lua_State *L, lua_Debug *ar) {
  (void)ar;
  lua_sethook(L, NULL, 0, 0);
  lua_getglobal(L, "HOOK");
  lua_call(L, 0, 0);
}

static void hookyield (lua_State *L, lua_Debug *ar) {
  (void)ar;
  lua_sethook(L, NULL, 0, 0);
  if (lua_isyieldable(L)) lua_yield(L, 0);
}

static int sethook (lua_State *L) {
  lua_State *co = lua_tothread(L, 1);
  luaL_argcheck(L, co != NULL, 1, "coroutine expected");
  lua_sethook(co, lua_toboolean(L, 3) ? hookcall : hookyield, LUA_MASKCOUNT,
              (int)luaL_checkinteger(L, 2));
  return 0;
}

/* failat(k): the k-th request for memory from now on fails, and so does
   the next one (the retry after an emergency collection); 0: none */
static long failcount = 0;

static void *hostalloc (void *ud, void *ptr, size_t osize, size_t nsize) {
  (void)ud;
  if (nsize == 0) { free(ptr); return NULL; }
  if ((ptr == NULL || nsize > osize) && failcount > -1 && --failcount <= 0) {
    if (failcount < 0) failcount = -2;  /* the retry: done */
    return NULL;
  }
  return realloc(ptr, nsize);
}

static int failat (lua_State *L) {
  lua_Integer k = luaL_checkinteger(L, 1);
  lua_pushinteger(L, failcount);
  failcount = (k > 0) ? (long)k : -2;
  return 1;
}

static const luaL_Reg capi[] = {
  {"callk", callk}, {"pcallk", pcallk}, {"yieldk", yieldk}, {"tbc", tbc},
  {"closeslot", closeslot}, {"resume", resume}, {"close", closeco},
  {"reuse", reuse}, {"hook", sethook}, {"failat", failat},
  {NULL, NULL}
};

int main (int argc, char **argv) {
  lua_State *L;
  int status, i;
  failcount = -2;
  L = lua_newstate(hostalloc, NULL, 12345u);
  if (L == NULL || argc < 2) return 2;
  luaL_openlibs(L);
  luaL_newlib(L, capi);
  lua_setglobal(L, "capi");
  lua_createtable(L, argc, 0);
  for (i = 1; i < argc; i++) {
    lua_pushstring(L, argv[i]);
    lua_rawseti(L, -2, i - 1);
  }
  lua_setglobal(L, "arg");
  status = luaL_dofile(L, argv[1]);
  if (status) {
    fflush(stdout);
    /* (no address: it is another one in every run) */
    fprintf(stderr, "corohost: %s\n", lua_isstring(L, -1) ?
            lua_tostring(L, -1) : luaL_typename(L, -1));
  }
  lua_close(L);
  return status;
}
