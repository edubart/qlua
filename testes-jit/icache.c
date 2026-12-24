/*
** icache.c -- runs a Lua file with a model of the instruction cache: 'cache'
** holds the code part of the arena as of the last flush of each byte.
** Pages that become executable must agree with it and lie in the code part.
** (Emulators and x86 keep the real cache coherent and hide such errors.)  The
** arena starts one system page after a multiple of 64 KB.  Link with
**   -Wl,--wrap=mmap64,--wrap=mprotect,--wrap=__clear_cache,--wrap=__riscv_flush_icache
** Run by port.sh and hw.sh with cases that fill the arena and use its
** memory again.
*/

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"

#define ARENA	((size_t)32 << 20)	/* ARENA_SIZE and ARENA_CODE of ljit.c */
#define CODE	((size_t)24 << 20)

void *__real_mmap64 (void *a, size_t n, int prot, int flags, int fd, off_t o);
int __real_mprotect (void *a, size_t n, int prot);
/* what __builtin___clear_cache calls */
#if defined(__riscv)
#define FLUSH(p)	p##__riscv_flush_icache
#else
#define FLUSH(p)	p##__clear_cache
#endif
int FLUSH(__real_) (void *a, void *b, unsigned long flags);  /* (flags, result: riscv) */

static char *arena = NULL, *cache;
static int nexec = 0, nbad = 0;

void *__wrap_mmap64 (void *a, size_t n, int prot, int flags, int fd, off_t o) {
  char *p;
  if (n != ARENA || arena != NULL)
    return __real_mmap64(a, n, prot, flags, fd, o);
  p = (char *)__real_mmap64(NULL, n + (2 << 16), prot, flags, fd, o);
  cache = (char *)calloc(1, CODE);
  if (p == (char *)MAP_FAILED || cache == NULL) abort();
  arena = p + (-(size_t)p & 0xffff) + (size_t)sysconf(_SC_PAGESIZE);
  return arena;
}

int FLUSH(__wrap_) (void *a, void *b, unsigned long flags) {
  size_t o = (size_t)((char *)a - arena);
  if (arena != NULL && o < CODE) memcpy(cache + o, a, (size_t)((char *)b - (char *)a));
  return FLUSH(__real_)(a, b, flags);
}

int __wrap_mprotect (void *a, size_t n, int prot) {
  size_t o = (size_t)((char *)a - arena);
  if (arena != NULL && o < CODE && (prot & PROT_EXEC)) {
    nexec++;
    if (o + n > CODE || memcmp(a, cache + o, n) != 0) {
      fprintf(stderr, "icache: %s at %#zx, %#zx bytes\n",
              o + n > CODE ? "executable data" : "stale code", o, n);
      nbad++;
    }
  }
  return __real_mprotect(a, n, prot);
}

int main (int argc, char **argv) {
  int i;
  for (i = 1; i < argc; i++) {
    lua_State *L = luaL_newstate();
    luaL_openlibs(L);
    if (luaL_dofile(L, argv[i])) {
      fprintf(stderr, "icache: %s\n", lua_tostring(L, -1));
      return 1;
    }
    lua_close(L);
    free(cache); arena = NULL;  /* (the next state has another) */
  }
  fprintf(stderr, "icache: pages became executable %d times, %d errors\n", nexec, nbad);
  return nexec == 0 || nbad != 0;
}
