/*
** testes-jit/pooltest.c -- checks for the pooled default allocator
** ('lpool_newstate', lpool.c) that Lua programs cannot reach:
**   1. many states created and closed: every malloc block is returned;
**   2. a custom allocator given to 'lua_newstate' sees every block;
**   3. realloc through 'lua_getallocf' across every size-class and the
**      small/large boundary keeps contents and never overlaps blocks;
**   4. a large-to-small shrink when no chunk can be obtained does not
**      leak the large block (it used to be kept and later pushed onto a
**      free list, which is never given back to malloc);
**   5. allocation failure injected at every malloc of a run (one at a
**      time; with argument 'all', every malloc from that point on): no
**      crash, only memory errors, the state stays usable, no leak.
** malloc/calloc/realloc/free are wrapped at link time to count blocks
** and inject failures. Build and run from the source directory (not
** under AddressSanitizer, which disables the pool):
**   gcc -O1 -I. testes-jit/pooltest.c lpool.c liblua.a -lm -ldl \
**     -Wl,--wrap=malloc,--wrap=calloc,--wrap=realloc,--wrap=free \
**     -o testes-jit/.build/pooltest && testes-jit/.build/pooltest
*/
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"
#include "lpool.h"

void *__real_malloc (size_t n);
void *__real_calloc (size_t a, size_t b);
void *__real_realloc (void *p, size_t n);
void __real_free (void *p);

static long live, count, failat = -1;
static int failall, nerr;

static int shouldfail (void) {
  count++;
  if (failat < 0) return 0;
  return failall ? count >= failat : count == failat;
}
void *__wrap_malloc (size_t n) {
  void *p;
  if (shouldfail()) return NULL;
  p = __real_malloc(n);
  if (p) live++;
  return p;
}
void *__wrap_calloc (size_t a, size_t b) {
  void *p;
  if (shouldfail()) return NULL;
  p = __real_calloc(a, b);
  if (p) live++;
  return p;
}
void *__wrap_realloc (void *p, size_t n) {
  void *q;
  if (n > 0 && shouldfail()) return NULL;
  q = __real_realloc(p, n);
  if (p == NULL && q != NULL) live++;
  else if (p != NULL && n == 0) live--;
  return q;
}
void __wrap_free (void *p) {
  if (p) live--;
  __real_free(p);
}

#define check(c, ...)  \
  do { if (!(c)) { nerr++; printf("FAIL: " __VA_ARGS__); printf("\n"); } } while (0)

static const char *chunk =
  "local t = {} for i = 1, 2000 do t[i] = {i, tostring(i) .. 'x', "
  "  function() return i end} end\n"
  "local s = {} for i = 1, 700, 3 do s[#s+1] = string.rep('x', i) end\n"
  "local b = {} for i = 1, 5000 do b[i] = i end\n"
  "for i = 5000, 10, -1 do b[i] = nil end b.x = 1\n"
  "local h = {} for i = 1, 300 do h['k'..i] = i end\n"
  "for i = 1, 300, 2 do h['k'..i] = nil end\n"
  "local co = coroutine.wrap(function(a) for i = 1, 100 do "
  "  a = coroutine.yield(a + i) end end)\n"
  "for i = 1, 30 do co(i) end\n"
  "local w = setmetatable({}, {__mode='k'}) for i = 1, 100 do w[{}] = i end\n"
  "setmetatable({}, {__gc = function() local z = {} for i = 1, 50 do "
  "  z[i] = {} end end})\n"
  "local f = load('local a = 0 for i = 1, ... do a = a + i end return a')\n"
  "for i = 1, 100 do f(i) end\n"
  "collectgarbage() return #t + #s + #b\n";

static int pmain (lua_State *L) {
  luaL_openlibs(L);
  if (luaL_loadstring(L, chunk) != LUA_OK) return lua_error(L);
  lua_call(L, 0, 1);
  return 1;
}

static size_t clive, nalloc, nfree;
static void *countalloc (void *ud, void *p, size_t os, size_t ns) {
  (void)ud;
  if (ns == 0) {
    if (p) { nfree++; clive -= os; }
    __real_free(p);
    return NULL;
  }
  if (p == NULL) { nalloc++; clive += ns; }
  else clive += ns - os;
  return __real_realloc(p, ns);
}

static void test_states (void) {
  int i;
  for (i = 0; i < 200; i++) {
    lua_State *L = lpool_newstate();
    lua_pushcfunction(L, pmain);
    check(lua_pcall(L, 0, 1, 0) == LUA_OK, "run: %s", lua_tostring(L, -1));
    lua_close(L);
    check(live == 0, "state %d: %ld blocks left after lua_close", i, live);
    if (live != 0) return;
  }
}

static void test_custom (void) {
  lua_State *L = lua_newstate(countalloc, NULL, 0);
  lua_pushcfunction(L, pmain);
  check(lua_pcall(L, 0, 1, 0) == LUA_OK, "custom run");
  lua_close(L);
  check(nalloc > 1000 && nalloc == nfree && clive == 0,
        "custom allocator: %zu allocs, %zu frees, %zu bytes live",
        nalloc, nfree, clive);
}

static void test_matrix (void) {
  static const size_t sz[] = {1, 2, 7, 8, 15, 16, 17, 31, 32, 33, 63, 64,
    65, 127, 128, 129, 255, 256, 257, 496, 497, 511, 512, 513, 520, 1000,
    4096, 70000};
  const size_t nsz = sizeof(sz) / sizeof(sz[0]);
  lua_State *L = lpool_newstate();
  void *ud;
  lua_Alloc f = lua_getallocf(L, &ud);
  size_t a, b, k, j;
  for (a = 0; a < nsz; a++) {
    for (b = 0; b < nsz; b++) {
      unsigned char *p = f(ud, NULL, LUA_TSTRING, sz[a]), *q, *o[8];
      for (k = 0; k < sz[a]; k++) p[k] = (unsigned char)(k * 7 + a);
      for (k = 0; k < 8; k++) {  /* neighbors of the same class */
        o[k] = f(ud, NULL, 0, sz[a]);
        memset(o[k], 0xAB, sz[a]);
      }
      q = f(ud, p, sz[a], sz[b]);
      check(q != NULL, "realloc %zu -> %zu failed", sz[a], sz[b]);
      for (k = 0; k < (sz[a] < sz[b] ? sz[a] : sz[b]); k++)
        if (q[k] != (unsigned char)(k * 7 + a)) {
          check(0, "realloc %zu -> %zu lost byte %zu", sz[a], sz[b], k);
          break;
        }
      memset(q, 0xCD, sz[b]);
      for (k = 0; k < 8; k++) {
        for (j = 0; j < sz[a]; j++)
          if (o[k][j] != 0xAB) {
            check(0, "realloc %zu -> %zu overlaps a neighbor", sz[a], sz[b]);
            break;
          }
        f(ud, o[k], sz[a], 0);
      }
      check(f(ud, q, sz[b], 0) == NULL, "free returned non-NULL");
    }
  }
  check(f(ud, NULL, 0, 0) == NULL, "malloc(0) returned non-NULL");
  lua_close(L);
  check(live == 0, "matrix: %ld blocks left", live);
}

static void test_shrinkfail (void) {
  lua_State *L = lpool_newstate();
  void *ud, *big, *s, *blk[5000];
  lua_Alloc f = lua_getallocf(L, &ud);
  int n = 0, i;
  big = f(ud, NULL, 0, 1000);  /* a large (malloc) block */
  failat = 1; failall = 1; count = 0;  /* no more chunks */
  while (n < 5000 && (blk[n] = f(ud, NULL, 0, 480)) != NULL) n++;
  s = f(ud, big, 1000, 470);  /* large -> small, no small block left */
  failat = -1;
  if (s != NULL) f(ud, s, 470, 0);
  else f(ud, big, 1000, 0);
  for (i = 0; i < n; i++) f(ud, blk[i], 480, 0);
  lua_close(L);
  check(live == 0, "shrink with no chunk: %ld blocks leaked", live);
}

static void test_failures (int all) {
  long n, total, ok = 0, memerr = 0, nostate = 0;
  lua_State *L = lpool_newstate();
  count = 0;
  lua_pushcfunction(L, pmain);
  check(lua_pcall(L, 0, 1, 0) == LUA_OK, "clean run");
  lua_close(L);
  total = count;
  for (n = 1; n <= total + 2; n++) {
    if (getenv("POOLTEST_V")) fprintf(stderr, "fail at %ld\n", n);
    count = 0; failat = n; failall = all;
    L = lpool_newstate();
    if (L == NULL) nostate++;
    else {
      int st;
      lua_pushcfunction(L, pmain);
      st = lua_pcall(L, 0, 1, 0);
      if (st == LUA_OK) ok++;
      else {
        const char *m = lua_tostring(L, -1);
        check(st == LUA_ERRMEM || (m && strstr(m, "not enough memory")),
              "fail at %ld: status %d: %s", n, st, m ? m : "?");
        memerr++;
      }
      failat = -1;
      check(luaL_dostring(L, "local t = {} for i = 1, 1000 do t[i] = {i} end "
                             "return #t") == LUA_OK,
            "fail at %ld: state unusable afterwards", n);
      lua_close(L);
    }
    failat = -1;
    check(live == 0, "fail at %ld: %ld blocks leaked", n, live);
    live = 0;
  }
  printf("  failure points (%s): %ld; ok %ld, memory errors %ld, no state %ld\n",
         all ? "all from N" : "only N", total, ok, memerr, nostate);
}

int main (int argc, char **argv) {
  int all = (argc > 1 && strcmp(argv[1], "all") == 0);
  test_states();
  test_custom();
  test_matrix();
  test_shrinkfail();
  test_failures(all);
  printf("pooltest: %s\n", nerr ? "FAILED" : "OK");
  return nerr != 0;
}
