/*
** $Id: ljit_r_mutate.c $
** Copy-and-patch JIT: mutation points (LUA_JIT_MUTATE, test builds)
** See Copyright Notice in lua.h
**
** Compiled to nothing unless -DLUAJ_MUTATE.  See ljit_emit.h for the
** interface and testes-jit/mutate.sh for its use.
*/

#define ljit_r_mutate_c
#define LUA_CORE

#include "lprefix.h"

#include "lua.h"

#if defined(LUA_USE_JIT) && defined(LUAJ_MUTATE)

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "ljit_emit.h"
#include "ljit_stencils.h"


uint32_t luaJ_muthole = 0;
static const char *mutname = NULL;  /* active mutant (emitter point) */
static int mutinit = 0;

/* emitter points: names packed (NUL-separated, maybe padded) by the
   linker into section 'ljit_mutpts' */
extern const char __start_ljit_mutpts[] __attribute__((weak));
extern const char __stop_ljit_mutpts[] __attribute__((weak));

#define JIT_MUTSTR(n)	n,
static const char *const stpoints[] = {
  JIT_MUTATE_STENCIL_LIST(JIT_MUTSTR) NULL
};
/* the same hashes, computed by the compiler (checked against muthash) */
#define JIT_MUTHC(n)	JIT_MUTHASH(n),
static const uint32_t sthashes[] = {
  JIT_MUTATE_STENCIL_LIST(JIT_MUTHC) 0
};


/* JIT_MUTHASH at run time */
static uint32_t muthash (const char *s) {
  size_t len = strlen(s), i;
  uint32_t h = 2166136261u;
  for (i = 0; i < JIT_MUTNAMEMAX + 1; i++)
    h = (h ^ (uint32_t)(i < len ? (unsigned char)s[i] : 0)) * 16777619u;
  return (h & 0x7fffffffu) | 1u;
}


/* call 'f(name, kind, ud)' for every point (emitter points may repeat) */
static void foreach (void (*f) (const char *, const char *, void *),
                     void *ud) {
  const char *p = __start_ljit_mutpts, *e = __stop_ljit_mutpts;
  int i;
  while (p != NULL && p < e) {
    if (*p == '\0') { p++; continue; }
    f(p, "emit", ud);
    p += strlen(p) + 1;
  }
  for (i = 0; stpoints[i] != NULL; i++)
    f(stpoints[i], "stencil", ud);
}


typedef struct Seen { const char *names[1024]; int n; } Seen;

static void printone (const char *name, const char *kind, void *ud) {
  Seen *S = (Seen *)ud;
  int i;
  for (i = 0; i < S->n; i++)
    if (strcmp(S->names[i], name) == 0) return;
  if (S->n < 1024) S->names[S->n++] = name;
  printf("%s %s\n", name, kind);
}

typedef struct Find { const char *name; int emit, stencil; } Find;

static void findone (const char *name, const char *kind, void *ud) {
  Find *F = (Find *)ud;
  if (strcmp(F->name, name) == 0) {
    if (kind[0] == 'e') F->emit = 1;
    else F->stencil = 1;
  }
}


void luaJ_mutate_init (void) {
  const char *s;
  int i;
  if (mutinit) return;
  mutinit = 1;
  for (i = 0; stpoints[i] != NULL; i++)  /* the two hashes agree */
    if (sthashes[i] != muthash(stpoints[i])) {
      fprintf(stderr, "[jit] LUA_JIT_MUTATE: hash mismatch for '%s'\n",
              stpoints[i]);
      abort();
    }
  s = getenv("LUA_JIT_MUTATE");
  if (s == NULL || *s == '\0') return;
  if (strcmp(s, "list") == 0) {
    static Seen S;
    foreach(printone, &S);
    fflush(stdout);
    exit(EXIT_SUCCESS);
  }
  else {
    Find F = { s, 0, 0 };
    foreach(findone, &F);
    if (!F.emit && !F.stencil) {
      fprintf(stderr, "[jit] LUA_JIT_MUTATE: unknown mutation point '%s' "
              "(LUA_JIT_MUTATE=list)\n", s);
      exit(2);
    }
    mutname = s;
    if (F.stencil) luaJ_muthole = muthash(s);
  }
}


int luaJ_mutated_ (const char *name) {
  return mutname != NULL && strcmp(mutname, name) == 0;
}

#endif
