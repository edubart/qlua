/*
** icstress.c -- new code at the addresses of old code, run by another CPU
** (instruction cache and context synchronization: only hardware can fail).
** Pairs of threads share a state and pass it on under a spin lock, that is
** without system calls.  Each turn runs the function the other thread has
** compiled, checks its result, frees it, and compiles and runs another one,
** of other instructions, that gets the same memory.
** Run by hw.sh, and by port.sh for a second.
** usage: LUA_JIT_THRESHOLD=0 icstress [seconds [pairs]]
*/

#define _GNU_SOURCE
#include <pthread.h>
#include <sched.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
#include <unistd.h>

#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"

#define NOPS	40

typedef struct Pair {
  lua_State *L;
  pthread_spinlock_t lock;	/* of: */
  int turn;		/* 0, 1, or 2 (the end) */
  uint32_t seed;
  uint64_t want;	/* f(3) of the function on the stack */
  unsigned long n, bad;
  int cpu;
} Pair;

typedef struct Side { Pair *p; int me; } Side;

static time_t end;

static unsigned rnd (Pair *p, unsigned n) {
  p->seed = p->seed * 1664525u + 1013904223u;
  return (p->seed >> 12) % n;
}

/* the immediates of these are in the instructions */
static void newfunction (Pair *p) {
  char s[NOPS * 48], *e = s;
  uint64_t x = 3;
  int i;
  e += sprintf(e, "local x = ... ");
  for (i = 0; i < NOPS; i++) {
    unsigned a = rnd(p, 100) + 1;
    switch (rnd(p, 4)) {
      case 0: e += sprintf(e, "x = x + %u ", a); x += a; break;
      case 1: e += sprintf(e, "x = x - %u ", a); x -= a; break;
      case 2: e += sprintf(e, "x = x ~ %u ", a); x ^= a; break;
      default:
        e += sprintf(e, "if x > %u then x = x + %u end ", a, a + 1);
        if ((int64_t)x > (int64_t)a) x += a + 1;
    }
  }
  sprintf(e, "return x");
  p->want = x;
  if (luaL_loadstring(p->L, s) != LUA_OK) abort();
}

static void run (Pair *p) {
  lua_pushvalue(p->L, -1);
  lua_pushinteger(p->L, 3);
  if (lua_pcall(p->L, 1, 1, 0) != LUA_OK ||
      (uint64_t)lua_tointeger(p->L, -1) != p->want) p->bad++;
  lua_pop(p->L, 1);
}

static int turnof (Pair *p) {
  int t;
  pthread_spin_lock(&p->lock); t = p->turn; pthread_spin_unlock(&p->lock);
  return t;
}

static void *side (void *ud) {
  Side *s = (Side *)ud;
  Pair *p = s->p;
  cpu_set_t c;
  CPU_ZERO(&c); CPU_SET(p->cpu + s->me, &c);
  pthread_setaffinity_np(pthread_self(), sizeof(c), &c);  /* (may fail) */
  for (;;) {
    int t;
    while ((t = turnof(p)) != s->me)
      if (t == 2) return NULL;
    run(p);
    lua_settop(p->L, 0);
    lua_gc(p->L, LUA_GCCOLLECT);
    newfunction(p);
    run(p);
    t = (++p->n % 64 == 0 && time(NULL) >= end) ? 2 : !s->me;
    pthread_spin_lock(&p->lock); p->turn = t; pthread_spin_unlock(&p->lock);
  }
}

int main (int argc, char **argv) {
  int secs = argc > 1 ? atoi(argv[1]) : 10;
  int i, n = argc > 2 ? atoi(argv[2]) : (int)sysconf(_SC_NPROCESSORS_ONLN) / 2;
  unsigned long turns = 0, bad = 0;
  Pair *p;
  Side *s;
  pthread_t *t;
  if (n < 1) n = 1;
  p = calloc((size_t)n, sizeof(Pair));
  s = calloc((size_t)n * 2, sizeof(Side));
  t = calloc((size_t)n * 2, sizeof(pthread_t));
  end = time(NULL) + secs;
  for (i = 0; i < n; i++) {
    pthread_spin_init(&p[i].lock, PTHREAD_PROCESS_PRIVATE);
    p[i].L = luaL_newstate(); p[i].seed = (uint32_t)i + 1; p[i].cpu = 2 * i;
    newfunction(&p[i]);
  }
  for (i = 0; i < 2 * n; i++) {
    s[i].p = &p[i / 2]; s[i].me = i & 1;
    if (pthread_create(&t[i], NULL, side, &s[i]) != 0) return 2;
  }
  for (i = 0; i < 2 * n; i++) pthread_join(t[i], NULL);
  for (i = 0; i < n; i++) { turns += p[i].n; bad += p[i].bad; lua_close(p[i].L); }
  printf("icstress: %d pairs, %lu functions, %lu wrong results\n", n, turns, bad);
  return bad != 0;
}
