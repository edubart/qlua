/*
** icache.c -- runs a Lua file with the instruction cache of the arena modelled:
** "shadow" holds the code part as of the last cache maintenance of each byte.
** When pages become executable they must agree with it, and no page of the
** data part may become executable.  Link with
**   -Wl,--wrap=mmap64,--wrap=mprotect,--wrap=__clear_cache
** SHIFT=n: an arena n bytes after a multiple of 64 KB
*/

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"

#define CODE	((size_t)24 << 20)
void *__real_mmap64 (void *a, size_t n, int p, int f, int fd, off_t o);
int __real_mprotect (void *a, size_t n, int p);
void __real___clear_cache (void *a, void *b);
static char *arena, *shadow;
static unsigned long nflush, nexec, nbad, bflush;
void *__wrap_mmap64 (void *a, size_t n, int p, int f, int fd, off_t o) {
  if (n == (size_t)32 << 20 && a == NULL && arena == NULL) {
    size_t sh = (size_t)atoi(getenv("SHIFT") ? getenv("SHIFT") : "0");
    char *r = __real_mmap64(a, n + 131072, PROT_NONE, f, fd, o);
    arena = (char *)(((size_t)r + 65535) & ~(size_t)65535) + sh;
    if (__real_mprotect(arena, n, p)) abort();
    shadow = calloc(1, CODE);
    return arena;
  }
  return __real_mmap64(a, n, p, f, fd, o);
}
void __wrap___clear_cache (void *a, void *b) {
  size_t o = (size_t)((char *)a - arena), n = (size_t)((char *)b - (char *)a);
  if (arena && o + n <= CODE) { memcpy(shadow + o, a, n); nflush++; bflush += n; }
  __real___clear_cache(a, b);
}
int __wrap_mprotect (void *a, size_t n, int p) {
  size_t o = (size_t)((char *)a - arena);
  if (arena && o < CODE) {
    if (o + n > CODE) { fprintf(stderr, "icache: mprotect(%d) %zu bytes into the data part\n", p, o + n - CODE); nbad++; }
    else if (p & PROT_EXEC) {
      nexec++;
      if (memcmp(arena + o, shadow + o, n) != 0) {
        size_t k = 0; while (arena[o + k] == shadow[o + k]) k++;
        fprintf(stderr, "icache: STALE code at offset 0x%zx becomes executable\n", o + k); nbad++;
      }
    }
  }
  return __real_mprotect(a, n, p);
}
int main (int argc, char **argv) {
  int i, rc = 0;
  lua_State *L = luaL_newstate(); luaL_openlibs(L);
  lua_createtable(L, 0, 0);
  for (i = 1; i < argc; i++) { lua_pushstring(L, argv[i]); lua_rawseti(L, -2, i - 1); }
  lua_setglobal(L, "arg");
  if (luaL_dofile(L, argv[1])) { fprintf(stderr, "%s\n", lua_tostring(L, -1)); rc = 1; }
  if (arena && memcmp(arena, shadow, CODE) != 0) { fprintf(stderr, "icache: stale code at the end\n"); nbad++; }
  lua_close(L);
  fprintf(stderr, "icache: %lu flushes, %lu bytes, %lu times executable, %lu errors\n", nflush, bflush, nexec, nbad);
  return rc || nbad != 0;
}
