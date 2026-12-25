/*
** rpalloctest.c -- standalone stress test of the allocator of the 'lua'
** executable (lrpalloc.c).  Plain C, includes lrpalloc.c (linked with
** liblua.a only for its 'lrp_newstate', not used here).
**
**   cc -std=gnu99 -O2 -I. -o rpalloctest testes-jit/rpalloctest.c \
**      liblua.a -lm -ldl
**   (also with -fsanitize=address,undefined; testes-jit/gate.sh runs it)
**   ./rpalloctest [SEED [SECONDS]]   (exit status 0 = pass)
**
** Phases (each one runs, frees everything, asks the allocator to give all
** memory back and checks that every mapping was released):
**  1. failure sweep: a short random run repeated with the Nth mapping
**     request failing, for every N up to the number of requests the run
**     makes;
**  2. random run with about 20% of mapping requests failing, and bursts
**     in which every request fails (like a process at its ulimit);
**  3. random runs without failures until SECONDS have passed since the start;
**  4. large structures of each kind of block made and dropped again and
**     again: the allocator must learn to keep their memory, so that later
**     rounds neither map nor give back any;
**  5. a peak: after a large heap is freed, no more than the limit is kept.
** Every block is filled with a pattern derived from its address and size
** and verified before each realloc and free; realloc must preserve the
** first min(old, new) bytes.  Sizes cover every class, the limits between
** small, medium, large and huge blocks +-1; plus sizes that cannot be
** satisfied (near SIZE_MAX), which must return NULL and change nothing.
** A NULL result is accepted only when a mapping failure was injected
** during that call (or the size was impossible), and then a realloc'ed
** block must still hold its data; shrinking never fails.  The bookkeeping
** of the allocator is recomputed from its lists now and then ('audit').
*/

#include <stddef.h>
static void *test_map (size_t size);
static void test_unmap (void *p, size_t size);
static void *test_resize (void *p, size_t osize, size_t size);
static void test_purge (void *p, size_t size);
#define lrp_osmap	test_map
#define lrp_osunmap	test_unmap
#define lrp_osresize	test_resize
#define lrp_ospurge	test_purge

#include "lrpalloc.c"

#include <time.h>

/* ---------------------------------------------------------------- rng */
static uint64_t rng_state;
static uint64_t rng (void) {  /* splitmix64 */
  uint64_t z = (rng_state += 0x9e3779b97f4a7c15ULL);
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9ULL;
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebULL;
  return z ^ (z >> 31);
}
static size_t rnd (size_t n) { return n ? (size_t)(rng() % n) : 0; }
static uint64_t mix (uint64_t z) {
  z = (z ^ (z >> 33)) * 0xff51afd7ed558ccdULL;
  z = (z ^ (z >> 33)) * 0xc4ceb9fe1a85ec53ULL;
  return z ^ (z >> 33);
}

static int failures;
#define FAIL(...) do { fprintf(stderr, "FAIL: " __VA_ARGS__); \
  fprintf(stderr, "\n"); if (++failures > 20) exit(1); } while (0)

/* ---------------------------------------------------------------- mapping hooks */
#define MAXMAPS 65536
static struct { void *p; size_t size; } maps[MAXMAPS];
static size_t nmaps;
static long map_calls;      /* mapping requests so far */
static long unmap_calls;    /* memory given back so far (parts too) */
static long fail_at = -1;   /* request number that fails */
static unsigned fail_ppm;   /* random failures per million requests */
static int fail_all;        /* every request fails */
static long injected;       /* failures injected so far */

static void *test_map (size_t size) {
  void *p;
  map_calls++;
  if (map_calls == fail_at || fail_all ||
      (fail_ppm && rng() % 1000000 < fail_ppm)) {
    injected++;
    return NULL;
  }
  p = osmap(size);
  if (p != NULL) {
    if (nmaps == MAXMAPS) { FAIL("too many live mappings"); exit(1); }
    if ((uintptr_t)p % REGIONSIZE != 0) FAIL("mapping %p not aligned", p);
    maps[nmaps].p = p; maps[nmaps].size = size; nmaps++;
  }
  return p;
}

static size_t map_of (void *p, size_t size) {
  size_t i;
  for (i = 0; i < nmaps; i++)
    if ((char *)p >= (char *)maps[i].p &&
        (char *)p + size <= (char *)maps[i].p + maps[i].size) return i;
  FAIL("%zu bytes at %p outside live mappings", size, p);
  exit(1);
}

static void test_unmap (void *p, size_t size) {
  size_t i = map_of(p, size);
  unmap_calls++;
  if (maps[i].p != p || maps[i].size != size)
    FAIL("mapping %p of %zu bytes released as %p, %zu", maps[i].p,
         maps[i].size, p, size);
  maps[i] = maps[--nmaps];
  osunmap(p, size);
}

static void *test_resize (void *p, size_t osize, size_t size) {
  size_t i = map_of(p, osize);
  void *n = (fail_all || rng() % 4 == 0) ? NULL : osresize(p, osize, size);
  if (maps[i].p != p || maps[i].size != osize || size == osize)
    FAIL("mapping %p of %zu bytes resized as %p, %zu to %zu", maps[i].p,
         maps[i].size, p, osize, size);
  if (n != NULL) { maps[i].p = n; maps[i].size = size; }
  return n;
}

/* the contents of the pages must not matter any more */
static void test_purge (void *p, size_t size) {
  map_of(p, size);
  unmap_calls++;
  memset(p, 0xDB, size);
}

/* recompute what 'H' counts */
static void audit (const char *when) {
  size_t kept = 0, mapped = 0;
  unsigned nempty = 0, c;
  int i;
  for (c = 0; c < NCLASSES; c++) {
    Span *s, *prev = NULL;
    for (s = H.partial[c]; s != NULL; prev = s, s = s->s.next) {
      unsigned n = 0;
      void **b;
      if (s->s.cls != c || !s->s.listed || s->s.prev != prev)
        FAIL("%s: bad list of class %u", when, c);
      for (b = (void **)s->s.free; b != NULL; b = (void **)*b) {
        if (spanof(b) != s || ((size_t)((char *)b - blocksof(s)) % s->s.size))
          FAIL("%s: bad free block of class %u", when, c);
        n++;
      }
      if (n + s->s.left != s->s.ninit || s->s.left == 0 ||
          (n == 0 && s->s.ninit == s->s.count))
        FAIL("%s: class %u: %u free, %u left, %u of %u", when, c, n,
             s->s.left, s->s.ninit, s->s.count);
    }
    for (s = H.empty[c]; s != NULL; s = s->s.next) nempty++;
  }
  if (nempty != H.nempty)
    FAIL("%s: %u empty spans, not %u", when, nempty, H.nempty);
  kept = nempty * SLOTSIZE;
  for (i = 0; i < (int)nmaps; i++) {
    Region *r = (Region *)maps[i].p;
    mapped += maps[i].size;
    if (r->size != maps[i].size) FAIL("%s: size of region", when);
    if (r->size == REGIONSIZE)
      kept += (size_t)__builtin_popcountll(r->free & r->dirty) * SLOTSIZE;
  }
  for (i = 0; i < NHUGE; i++)
    if (H.huge[i]) kept += H.huge[i]->size;
  if (kept != H.kept || H.low > kept || mapped != H.mapped)
    FAIL("%s: %zu kept (%zu, low %zu), %zu mapped (%zu)", when, H.kept, kept,
         H.low, H.mapped, mapped);
}

/* ---------------------------------------------------------------- blocks */
typedef struct Block { unsigned char *p; size_t size, align; } Block;
#define NBLOCKS 3000
static Block slot[NBLOCKS];

static uint64_t key_of (const void *p, size_t size) {
  return mix((uint64_t)(uintptr_t)p * 0x9e3779b97f4a7c15ULL ^ size);
}

/* pattern word i of key k, and its byte j */
static uint64_t pword (uint64_t k, size_t i) {
  return k + (uint64_t)i * 0x9e3779b97f4a7c15ULL;  /* distinct for each i */
}

static void fill (unsigned char *p, size_t n, uint64_t k) {
  size_t i, nw = n / 8;
  for (i = 0; i < nw; i++) {
    uint64_t w = pword(k, i);
    memcpy(p + i * 8, &w, 8);
  }
  if (n % 8) {
    uint64_t w = pword(k, nw);
    memcpy(p + nw * 8, &w, n % 8);
  }
}

/* check the first n bytes of p against pattern k; returns 1 if ok */
static int check (const unsigned char *p, size_t n, uint64_t k) {
  size_t i, nw = n / 8;
  for (i = 0; i < nw; i++) {
    uint64_t w = pword(k, i);
    if (memcmp(p + i * 8, &w, 8) != 0) return 0;
  }
  if (n % 8) {
    uint64_t w = pword(k, nw);
    if (memcmp(p + nw * 8, &w, n % 8) != 0) return 0;
  }
  return 1;
}

static void verify (Block *b, const char *when) {
  if (b->p && !check(b->p, b->size, key_of(b->p, b->size)))
    FAIL("block %p (%zu bytes) corrupted (before %s)", (void *)b->p, b->size,
         when);
}

static void accept (Block *b, void *p, size_t size, size_t align,
                    const char *op) {
  b->p = (unsigned char *)p; b->size = size; b->align = align;
  if ((uintptr_t)p % align != 0)
    FAIL("%s(%zu) = %p not aligned to %zu", op, size, p, align);
  if (roomof(p) < size)
    FAIL("%s(%zu) = %p: room for %zu", op, size, p, roomof(p));
  fill(b->p, size, key_of(p, size));
}

/* ---------------------------------------------------------------- sizes */
#define KB ((size_t)1024)
#define MB (KB * KB)
static size_t boundary[64];
static int nboundary;

static void init_boundaries (void) {
  size_t b[] = { 1, 15, 16, 17, MAXSMALL - 1, MAXSMALL, MAXSMALL + 1,
    MAXMEDIUM - 1, MAXMEDIUM, MAXMEDIUM + 1,
    SLOTSIZE - REGIONHEAD, SLOTSIZE - REGIONHEAD + 1, SLOTSIZE - 1, SLOTSIZE,
    SLOTSIZE + 1, 2 * SLOTSIZE - REGIONHEAD, 2 * SLOTSIZE, 3 * SLOTSIZE,
    MAXSLOTS * SLOTSIZE - REGIONHEAD, MAXSLOTS * SLOTSIZE - 1,
    MAXSLOTS * SLOTSIZE, MAXSLOTS * SLOTSIZE + 1, REGIONSIZE - REGIONHEAD,
    REGIONSIZE - REGIONHEAD + 1, REGIONSIZE, REGIONSIZE + 1 };
  nboundary = (int)(sizeof(b) / sizeof(b[0]));
  memcpy(boundary, b, sizeof(b));
}

static int big_ok = 1;  /* allow multi-megabyte blocks */

static size_t rand_size (void) {
  unsigned r = (unsigned)rnd(1000);
  if (r < 450) return rnd(129);                        /* tiny */
  if (r < 720) return rnd(MAXSMALL + 1);       /* small classes */
  if (r < 870) return MAXSMALL + rnd(MAXMEDIUM - MAXSMALL + 64);
  if (r < 970) {                                       /* class edges */
    size_t s;
    if (rnd(2)) { size_t c = 1 + rnd(NCLASSES - 1);
                  s = classsize((unsigned)c);
                  return s - 1 + rnd(3); }
    s = boundary[rnd((size_t)nboundary)];
    return (s < MB || (big_ok && rnd(8) == 0)) ? s : rnd(64);
  }
  if (!big_ok) return (size_t)32 * KB << rnd(3) | rnd(64 * KB);
  if (r < 997)                                         /* large */
    return (size_t)32 * KB << rnd(rnd(8) ? 4 : 7) | rnd(64 * KB);
  return 4 * MB + rnd(8 * MB);                         /* huge */
}

/* ---------------------------------------------------------------- operations */
static long nnull_ok;  /* NULL results caused by injected failures */

/* a NULL result 'p' from an operation: legal only if a failure was
   injected since 'inj0' */
static int null_ok (void *p, long inj0, const char *op, size_t size) {
  if (p != NULL) return 0;
  if (injected > inj0) { nnull_ok++; return 1; }
  FAIL("%s(%zu) returned NULL without a mapping failure", op, size);
  return 1;
}

static void impossible (void) {
  static const size_t sz[] = { (size_t)-1, (size_t)-1 - 15, (size_t)-1 - 4096,
    (size_t)-1 - 65536 - 200, (size_t)-1 / 2, (size_t)-1 / 2 + 1,
    (size_t)1 << (sizeof(size_t) * 8 - 2) };
  size_t s = sz[rnd(sizeof(sz) / sizeof(sz[0]))];
  Block *b = &slot[rnd(NBLOCKS)];
  void *p;
  if (rnd(2)) p = lrp_alloc(NULL, NULL, 0, s);
  else {   /* realloc of a live block to an impossible size */
    verify(b, "impossible realloc");
    p = b->p ? lrp_alloc(NULL, b->p, b->size, s) : NULL;
    if (p == NULL) verify(b, "after impossible realloc");
  }
  if (p != NULL) FAIL("allocation of %zu bytes succeeded", s);
}

static void one_op (void) {
  Block *b = &slot[rnd(NBLOCKS)];
  long inj0 = injected;
  unsigned r = (unsigned)rnd(1000);
  if (r < 2) { impossible(); return; }
  if (b->p == NULL) {   /* allocate */
    size_t size = rand_size();
    void *p;
    if (size == 0) size = 1;
    p = lrp_alloc(NULL, NULL, rnd(10), size);  /* ('osize' is a type tag) */
    if (null_ok(p, inj0, "new", size)) return;
    accept(b, p, size, (size % 16) ? 8 : 16, "new");
  }
  else if (r < 450) {   /* free */
    verify(b, "free");
    lrp_alloc(NULL, b->p, b->size, 0);
    b->p = NULL;
  }
  else {                /* realloc */
    size_t osize = b->size, nsize;
    uint64_t okey = key_of(b->p, b->size);
    void *p;
    if (rnd(3) == 0)    /* grow or shrink by a ratio, like Lua arrays */
      nsize = rnd(2) ? osize * 2 + rnd(16) : osize / 2 + rnd(16);
    else nsize = rand_size();
    if (nsize == 0) nsize = 1;
    if (nsize > 16 * MB && !big_ok) nsize = 16 * KB;
    if (nsize > 16 * MB) nsize = 16 * MB;
    verify(b, "realloc");
    p = lrp_alloc(NULL, b->p, osize, nsize);
    if (p == NULL) {
      if (nsize <= osize) FAIL("shrinking %zu to %zu failed", osize, nsize);
      if (null_ok(p, inj0, "realloc", nsize))
        verify(b, "after failed realloc");
      return;
    }
    if (!check((unsigned char *)p, osize < nsize ? osize : nsize, okey))
      FAIL("realloc(%p, %zu -> %zu) = %p lost data", (void *)b->p, osize,
           nsize, p);
    /* (without memory for a new block, a shrunk one keeps its place) */
    accept(b, p, nsize,
           (nsize % 16 || (p == b->p && injected != inj0)) ? 8 : 16, "realloc");
  }
}

static void free_all (void) {
  int i;
  for (i = 0; i < NBLOCKS; i++)
    if (slot[i].p) {
      verify(&slot[i], "final free");
      lrp_alloc(NULL, slot[i].p, slot[i].size, 0);
      slot[i].p = NULL;
    }
}

/* as at the start of a process */
static void finish (const char *phase) {
  int c;
  free_all();
  audit(phase);
  for (c = 0; c < NCLASSES; c++) {  /* blocks ready to be taken */
    void *b = H.free[c];
    H.free[c] = NULL;
    while (b != NULL) { void *next = *(Link *)b; freeblock(b); b = next; }
  }
  audit(phase);
  trim(0);
  if (nmaps != 0 || H.mapped != 0 || H.kept != 0 || H.regions != NULL) {
    FAIL("%s: %zu mappings left", phase, nmaps);
    exit(1);
  }
  memset(&H, 0, sizeof(H));
}

#define SWEEP_OPS 400

static double now (void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (double)ts.tv_sec + ts.tv_nsec * 1e-9;
}

/* 'total' bytes in blocks of 'size' (doubled for each next one if 'grow'),
   freed together, 'rounds' times */
static void waves (size_t size, size_t total, int grow, int rounds) {
  int i;
  for (i = 0; i < rounds; i++) {
    void **list = NULL;
    size_t n = size, sum;
    long calls = map_calls + unmap_calls;
    for (sum = 0; sum < total; sum += n, n <<= grow) {
      void **b = (void **)lrp_alloc(NULL, NULL, 0, n);
      if (b == NULL) { FAIL("waves: no block of %zu bytes", n); break; }
      *b = list; list = b;
    }
    while (list != NULL) {
      void **b = list;
      list = (void **)*b; lrp_alloc(NULL, b, size, 0);
    }
    if (rounds > 1 && i >= rounds / 2 && map_calls + unmap_calls != calls)
      FAIL("waves of %zu bytes: round %d mapped or gave back memory", size, i);
    if (H.kept > KEEPSIZE + H.limit)
      FAIL("waves of %zu bytes: %zu kept", size, H.kept);
  }
  finish("waves");
}

int main (int argc, char **argv) {
  uint64_t seed = argc > 1 ? strtoull(argv[1], NULL, 10) : 1;
  double seconds = argc > 2 ? atof(argv[2]) : 2.0, t0 = now();
  long n, nreq, nruns = 0, ops = 0;
  int i;
  init_boundaries();

  /* phase 1: fail the Nth mapping request, for every N */
  for (n = 0; n <= 20; n++) {
    rng_state = seed * 1000 + (uint64_t)n;
    fail_at = -1; map_calls = 0; big_ok = (int)(n & 1);
    for (i = 0; i < SWEEP_OPS; i++) one_op();
    finish("sweep reference");
    nreq = map_calls;
    for (fail_at = 1; fail_at <= nreq; fail_at++) {
      rng_state = seed * 1000 + (uint64_t)n;
      map_calls = 0;
      for (i = 0; i < SWEEP_OPS; i++) one_op();
      if (injected == 0) FAIL("request %ld never made", fail_at);
      finish("sweep");
      injected = 0; nruns++; ops += SWEEP_OPS;
    }
  }
  fail_at = -1;

  /* phase 2: random failures and failure bursts */
  rng_state = seed * 7 + 3; big_ok = 1;
  fail_ppm = 200000;
  for (n = 0; n < 60000; n++) {
    if (n % 10000 == 5000) fail_all = 1;
    if (n % 10000 == 5500) fail_all = 0;
    one_op();
    if (n % 1000 == 0) audit("random failures");
  }
  ops += n; fail_all = 0; fail_ppm = 0;
  finish("random failures");

  /* phase 3: no failures, until time is up */
  rng_state = seed * 13 + 5;
  do {
    long nops = 200L << rnd(7);   /* runs of 200 to 12800 operations */
    big_ok = rnd(4) != 0;
    for (n = 0; n < nops; n++) {
      one_op();
      if (n % 1000 == 0) audit("random");
    }
    ops += n;
    finish("random");
  } while (now() - t0 < seconds);

  /* phases 4 and 5: large structures dropped and made again, or dropped */
  for (i = 8; i > 0; i -= 7) {
    waves(100, (size_t)96 << 20, 0, i);
    waves((size_t)20 << 10, (size_t)96 << 20, 0, i);
    waves((size_t)120 << 10, (size_t)96 << 20, 0, i);
    waves((size_t)5 << 20, (size_t)35 << 20, 1, i);
  }

  printf("rpalloctest seed %llu: %ld sweep runs, %ld ops, %ld NULLs from"
         " injected failures, %.1f s: %s\n", (unsigned long long)seed, nruns,
         ops, nnull_ok, now() - t0, failures ? "FAILED" : "ok");
  return failures ? 1 : 0;
}
