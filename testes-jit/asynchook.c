/*
** testes-jit/asynchook.c: hooks set asynchronously, as lua.c's SIGINT
** handler does (lua_sethook from outside the Lua code being run).
**
** Synchronous hook changes (debug.sethook, a hook set by a metamethod or a
** finalizer) always reach compiled code through a trap poll right after a
** call.  An asynchronous one can arrive between two polls; then the checks
** that only such a hook exercises must hold: the trap polls of back-edges
** (tier 1 and tier 2), the prologue's and RETURN*'s hook tests, the CALL
** intrinsics' hook test.  This host makes both kinds of arrival
** reproducible:
**   arm(size, mask, count)  the next allocation of exactly 'size' bytes
**       calls lua_sethook(L, hook, mask, count), 'L' the thread that
**       called 'arm'; 'hook' calls the global
**       Lua function 'onhook(event, linedefined)'.  An allocation inside
**       a stencil that does not poll afterwards (SETLIST's array resize)
**       is the place where compiled code runs on with the hook set.
**   fired()  how many armed hooks were set
**   alarm(ms)  SIGALRM after 'ms' milliseconds sets lua.c's 'lstop' hook
**       (call, return, line and count 1): any loop must stop with
**       "interrupted!"
**   tick(us, mask, count)  SIGALRM every 'us' microseconds sets the hook
**       of 'arm' (mask and count as there) until tick(0): a hook armed
**       at any point, in practice at a back-edge poll of a running loop
**       (the hook must remove itself, debug.sethook(), for the loop to
**       run compiled again)
**   callthread(f)  calls 'f' (it may yield) in a thread that lua_resume does
**       not run, but ran before at the same C depth
**   hookyield(n, f)  runs 'f' in a coroutine with a line hook that yields
**       and, the n-th time, removes itself first (a preemptive scheduler);
**       returns the number of yields and the result of 'f'
**   states(n)  opens 'n' states with a hot loop each, closes the first and
**       runs the last again; true if all had room for compiled code, or at
**       least 60 had and the last one, which had none, got the room of the
**       first (or none has any: the JIT is off).  (Nothing to do with hooks: a host.)
**   sandbox(f)  calls 'f' in a child process, where the system refuses to make
**       memory executable (Linux 6.3 or newer; else it does not); true if
**       that ended without an error or a crash
** usage: asynchook SCRIPT.lua (run under each LUA_JIT mode; the outputs
** must agree: testes-jit/check.sh)
*/

#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/prctl.h>
#include <sys/time.h>
#include <sys/wait.h>
#include <unistd.h>

#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"


static lua_State *gL;
static lua_State *armL;  /* the thread that called 'arm' */
static size_t armsize;  /* 0: not armed */
static int armmask, armcount, nfired;


static void hookf (lua_State *L, lua_Debug *ar) {
  lua_getinfo(L, "S", ar);
  lua_getglobal(L, "onhook");
  lua_pushinteger(L, ar->event);
  lua_pushinteger(L, ar->linedefined);
  lua_call(L, 2, 0);
}


static void *alloc (void *ud, void *ptr, size_t osize, size_t nsize) {
  (void)ud; (void)osize;
  if (nsize == 0) {
    free(ptr);
    return NULL;
  }
  if (armsize != 0 && nsize == armsize) {
    armsize = 0;
    nfired++;
    lua_sethook(armL, hookf, armmask, armcount);
  }
  return realloc(ptr, nsize);
}


static int l_arm (lua_State *L) {
  const char *m = luaL_checkstring(L, 2);
  armmask = 0;
  if (strchr(m, 'c')) armmask |= LUA_MASKCALL;
  if (strchr(m, 'r')) armmask |= LUA_MASKRET;
  if (strchr(m, 'l')) armmask |= LUA_MASKLINE;
  armcount = (int)luaL_optinteger(L, 3, 0);
  if (armcount > 0) armmask |= LUA_MASKCOUNT;
  armsize = (size_t)luaL_checkinteger(L, 1);
  armL = L;
  return 0;
}


static int l_fired (lua_State *L) {
  lua_pushinteger(L, nfired);
  return 1;
}


/* lua.c's 'lstop' and 'laction' */
static void lstop (lua_State *L, lua_Debug *ar) {
  (void)ar;
  lua_sethook(L, NULL, 0, 0);
  luaL_error(L, "interrupted!");
}

static void laction (int i) {
  (void)i;
  lua_sethook(gL, lstop,
              LUA_MASKCALL | LUA_MASKRET | LUA_MASKLINE | LUA_MASKCOUNT, 1);
}

static int l_alarm (lua_State *L) {
  struct itimerval it;
  long ms = (long)luaL_checkinteger(L, 1);
  memset(&it, 0, sizeof(it));
  it.it_value.tv_sec = ms / 1000;
  it.it_value.tv_usec = (ms % 1000) * 1000;
  signal(SIGALRM, laction);
  setitimer(ITIMER_REAL, &it, NULL);
  return 0;
}


static int tickmask, tickcount;
static void ticked (int i) {
  (void)i;
  lua_sethook(gL, hookf, tickmask, tickcount);
}
static int l_tick (lua_State *L) {
  struct itimerval it;
  long us = (long)luaL_checkinteger(L, 1);
  const char *m = luaL_optstring(L, 2, "");
  tickmask = 0;
  if (strchr(m, 'c')) tickmask |= LUA_MASKCALL;
  if (strchr(m, 'r')) tickmask |= LUA_MASKRET;
  if (strchr(m, 'l')) tickmask |= LUA_MASKLINE;
  tickcount = (int)luaL_optinteger(L, 3, 0);
  if (tickcount > 0) tickmask |= LUA_MASKCOUNT;
  memset(&it, 0, sizeof(it));
  it.it_value.tv_usec = it.it_interval.tv_usec = us;
  signal(SIGALRM, ticked);
  setitimer(ITIMER_REAL, &it, NULL);
  return 0;
}


static int finish (lua_State *L, int status, lua_KContext ctx) {
  (void)L; (void)status; (void)ctx;
  return 0;
}

static int l_callthread (lua_State *L) {
  lua_State *L1 = lua_newthread(L);
  int n;
  luaL_loadstring(L1, "");
  lua_resume(L1, NULL, 0, &n);
  lua_closethread(L1, NULL);
  lua_pushvalue(L, 1);
  lua_xmove(L, L1, 1);
  lua_callk(L1, 0, 0, 0, finish);  /* with a continuation: yieldable */
  return 0;
}


static int hyleft;

static void hyhook (lua_State *L, lua_Debug *ar) {
  (void)ar;
  if (--hyleft <= 0) lua_sethook(L, NULL, 0, 0);
  lua_yield(L, 0);
}

static int l_hookyield (lua_State *L) {
  lua_State *L1 = lua_newthread(L);
  int st, nres, n = 0, y = 0;
  hyleft = (int)luaL_checkinteger(L, 1);
  lua_pushvalue(L, 2);
  lua_xmove(L, L1, 1);
  lua_sethook(L1, hyhook, LUA_MASKLINE, 0);
  while ((st = lua_resume(L1, L, n, &nres)) == LUA_YIELD) {
    y++;
    lua_pop(L1, nres);
    n = (nres > 0);  /* answer only what 'f' itself yields */
    if (n) lua_pushinteger(L1, 10);
  }
  if (st != LUA_OK) luaL_error(L, "hookyield: status %d", st);
  lua_pushinteger(L, y);
  lua_xmove(L1, L, 1);
  return 2;
}


/* mappings of compiled code: executable and without a name */
static int arenas (void) {
  char line[512];
  int n = 0;
  FILE *f = fopen("/proc/self/maps", "r");
  while (f != NULL && fgets(line, sizeof(line), f) != NULL)
    n += (strstr(line, " r-xp ") != NULL && strpbrk(line, "/[") == NULL);
  if (f != NULL) fclose(f);
  return n;
}

static void hot (lua_State *L) {
  if (luaL_dostring(L, "local s = 0; for i = 1, 200 do s = s + i end; return s")
      != LUA_OK || lua_tointeger(L, -1) != 20100)
    fprintf(stderr, "states: %s\n", lua_tostring(L, -1));
  lua_settop(L, 0);
}

static int l_states (lua_State *L) {
  int i, n = (int)luaL_checkinteger(L, 1), full, again;
  lua_State **S = (lua_State **)lua_newuserdatauv(L, (size_t)n * sizeof(*S), 0);
  for (i = 0; i < n; i++) hot(S[i] = luaL_newstate());
  full = arenas();
  lua_close(S[0]);
  hot(S[n - 1]);
  again = arenas();
  for (i = 1; i < n; i++) lua_close(S[i]);
  lua_pushboolean(L, full == 0 || full >= n || (full >= 60 && again == full));
  return 1;
}


static int l_sandbox (lua_State *L) {
  int st = -1;
  pid_t p;
  fflush(stdout);
  if ((p = fork()) == 0) {
    prctl(65, 1, 0, 0, 0);  /* PR_SET_MDWE, PR_MDWE_REFUSE_EXEC_GAIN */
    st = lua_pcall(L, 0, 0, 0);
    fflush(stdout);
    _exit(st);
  }
  if (p > 0) waitpid(p, &st, 0);
  lua_pushboolean(L, st == 0);
  return 1;
}


/* store(t, k, v, how): by a function of the C API */
static int l_store (lua_State *L) {
  int how = (int)luaL_checkinteger(L, 4);
  lua_settop(L, 3);
  if (how == 1) lua_setfield(L, 1, lua_tostring(L, 2));
  else if (how == 2) lua_settable(L, 1);
  else lua_rawset(L, 1);
  return 0;
}

int main (int argc, char **argv) {
  lua_State *L;
  int st;
  if (argc != 2) {
    fprintf(stderr, "usage: %s SCRIPT.lua\n", argv[0]);
    return 2;
  }
  L = gL = lua_newstate(alloc, NULL, 0);
  if (L == NULL) return 1;
  luaL_openlibs(L);
  lua_register(L, "arm", l_arm);
  lua_register(L, "fired", l_fired);
  lua_register(L, "alarm", l_alarm);
  lua_register(L, "tick", l_tick);
  lua_register(L, "store", l_store);
  lua_register(L, "callthread", l_callthread);
  lua_register(L, "hookyield", l_hookyield);
  lua_register(L, "states", l_states);
  lua_register(L, "sandbox", l_sandbox);
  st = luaL_dofile(L, argv[1]);
  if (st != LUA_OK)
    fprintf(stderr, "asynchook: %s\n", lua_tostring(L, -1));
  lua_close(L);
  return st != LUA_OK;
}
