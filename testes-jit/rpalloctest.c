/*
** rpalloctest.c -- standalone stress test of srpmalloc (rpmalloc/), the
** allocator of the 'lua' executable, and of 'lrp_alloc' (lrpalloc.c),
** which has its usual cases inline.  Plain C, includes lrpalloc.c
** (linked with liblua.a only for its 'lrp_newstate', not used here).
**
**   cc -std=gnu99 -O2 -I. -o rpalloctest testes-jit/rpalloctest.c \
**      liblua.a -lm -ldl
**   (also with -fsanitize=address,undefined; testes-jit/gate.sh runs it)
**   ./rpalloctest [SEED [SECONDS [STRIDE]]]   (exit status 0 = pass)
**
** Phases (each one initializes the allocator, runs, frees everything,
** calls rpmalloc_finalize and checks that every mapping was released):
**  1. failure sweep: a short random run repeated with the Nth mapping
**     request failing, for every N up to the number of requests the run
**     makes (N = 1 is the first heap, during initialization), for
**     several span map counts (with STRIDE > 1, only every STRIDEth N
**     for the non-default counts);
**  2. random run with about 2% of mapping requests failing, and bursts
**     in which every request fails (like a process at its ulimit);
**  3. random runs without failures, rotating the span map counts, until
**     SECONDS have passed since the start;
**  4. large structures of each kind of block made and dropped again and
**     again: the allocator must learn to keep their memory, so that later
**     rounds neither map nor give back any.
** Every block is filled with a pattern derived from its address and size
** and verified before each realloc and free; realloc must preserve the
** first min(old, new) bytes.  Sizes cover every small and medium class,
** the small/medium/large/huge limits +-1, large and multi-megabyte blocks;
** operations are malloc, calloc, aligned alloc (16 to 32 KiB), realloc
** and free as Lua calls them (lrp_alloc), rprealloc,
** aligned realloc, free; plus sizes that cannot be satisfied (near
** SIZE_MAX, calloc overflow), which must return NULL and change nothing.
** A NULL result is accepted only when a mapping failure was injected
** during that call (or the size was impossible), and then a realloc'ed
** block must still hold its data.  Mapping goes through the
** configuration's memory_map/memory_unmap callbacks, which inject
** failures and track every live mapping (address and size).
*/

#include "lrpalloc.c"  /* includes srpmalloc.c */

#include <stdio.h>
#include <stdlib.h>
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

static void *test_map (size_t size, size_t *offset) {
  void *p;
  map_calls++;
  if (map_calls == fail_at || fail_all ||
      (fail_ppm && rng() % 1000000 < fail_ppm)) {
    injected++;
    return NULL;
  }
  p = _rpmalloc_mmap_os(size, offset);
  if (p != NULL) {
    if (nmaps == MAXMAPS) { FAIL("too many live mappings"); exit(1); }
    maps[nmaps].p = p; maps[nmaps].size = size; nmaps++;
  }
  return p;
}

static void test_unmap (void *address, size_t size, size_t offset,
                        size_t release) {
  unmap_calls++;
  if (release) {
    size_t i;
    for (i = 0; i < nmaps; i++)
      if (maps[i].p == address) break;
    if (i == nmaps)
      FAIL("release of unknown mapping %p", address);
    else {
      if (maps[i].size != release)
        FAIL("mapping %p of %zu bytes released as %zu", address,
             maps[i].size, release);
      maps[i] = maps[--nmaps];
    }
  }
  else {  /* decommit: must lie inside a live mapping */
    size_t i;
    for (i = 0; i < nmaps; i++)
      if ((char *)address >= (char *)maps[i].p &&
          (char *)address + size <= (char *)maps[i].p + maps[i].size) break;
    if (i == nmaps)
      FAIL("decommit of %zu bytes at %p outside live mappings", size, address);
  }
  _rpmalloc_unmap_os(address, size, offset, release);
}

/* ---------------------------------------------------------------- blocks */
typedef struct Block { unsigned char *p; size_t size, align; } Block;
#define NSLOTS 3000
static Block slot[NSLOTS];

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
  if (rpmalloc_usable_size(p) < size)
    FAIL("%s(%zu) = %p: usable size %zu", op, size, p,
         rpmalloc_usable_size(p));
  fill(b->p, size, key_of(p, size));
}

/* ---------------------------------------------------------------- sizes */
#define KB ((size_t)1024)
#define MB (KB * KB)
static size_t boundary[64];
static int nboundary;

static void init_boundaries (void) {
  size_t b[] = { 0, 1, 15, 16, 17, 1023, 1024, 1025, 1536, 1537,
    MEDIUM_SIZE_LIMIT - 1, MEDIUM_SIZE_LIMIT, MEDIUM_SIZE_LIMIT + 1,
    (64 * KB) - SPAN_HEADER_SIZE - 1, (64 * KB) - SPAN_HEADER_SIZE,
    (64 * KB) - SPAN_HEADER_SIZE + 1, 64 * KB, 128 * KB - SPAN_HEADER_SIZE,
    128 * KB - SPAN_HEADER_SIZE + 1, 3 * 64 * KB - SPAN_HEADER_SIZE,
    LARGE_SIZE_LIMIT - 1, LARGE_SIZE_LIMIT, LARGE_SIZE_LIMIT + 1,
    4 * MB, 4 * MB + 1 };
  nboundary = (int)(sizeof(b) / sizeof(b[0]));
  memcpy(boundary, b, sizeof(b));
}

static int big_ok = 1;  /* allow multi-megabyte blocks */

static size_t rand_size (void) {
  unsigned r = (unsigned)rnd(1000);
  if (r < 450) return rnd(129);                        /* tiny */
  if (r < 720) return rnd(SMALL_SIZE_LIMIT + 1);       /* small classes */
  if (r < 870) return SMALL_SIZE_LIMIT + rnd(MEDIUM_SIZE_LIMIT - SMALL_SIZE_LIMIT + 64);
  if (r < 970) {                                       /* class edges */
    size_t s;
    if (rnd(2)) { size_t c = 1 + rnd(SIZE_CLASS_COUNT - 1);
                  s = _memory_size_class[c].block_size;
                  return s - 1 + rnd(3); }
    s = boundary[rnd((size_t)nboundary)];
    return (s < MB || (big_ok && rnd(8) == 0)) ? s : rnd(64);
  }
  if (!big_ok) return (size_t)32 * KB << rnd(3) | rnd(64 * KB);
  if (r < 997)                                         /* large */
    return (size_t)32 * KB << rnd(rnd(8) ? 4 : 7) | rnd(64 * KB);
  return 4 * MB + rnd(8 * MB);                         /* huge */
}

static size_t rand_align (void) {
  static const size_t a[] = { 16, 32, 64, 128, 256, 512, 1024, 4096,
                              8192, 32768 };
  return a[rnd(sizeof(a) / sizeof(a[0]))];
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
  Block *b = &slot[rnd(NSLOTS)];
  void *p;
  switch (rnd(6)) {
    case 0: p = rpmalloc(s); break;
    case 1: p = rpcalloc(s / 8 + 1, 16); break;   /* overflows */
    case 2: p = rpaligned_alloc(rand_align(), s); break;
    case 3: p = rpaligned_calloc(64, (size_t)-1 / 2 + 2, 2); break;
    case 4:   /* realloc of a live block to an impossible size */
      verify(b, "impossible realloc");
      p = b->p ? rpaligned_realloc(b->p, 16, s, b->size, 0) : NULL;
      if (p == NULL) verify(b, "after impossible realloc");
      break;
    default:
      p = b->p ? rprealloc(b->p, s) : NULL;
      if (p == NULL) verify(b, "after impossible rprealloc");
      break;
  }
  if (p != NULL) FAIL("allocation of %zu bytes succeeded", s);
}

static void one_op (void) {
  Block *b = &slot[rnd(NSLOTS)];
  long inj0 = injected;
  unsigned r = (unsigned)rnd(1000);
  if (r < 2) { impossible(); return; }
  if (b->p == NULL) {   /* allocate */
    size_t size = rand_size(), align = 16;
    void *p;
    const char *op;
    switch (rnd(5)) {
      case 0: op = "rpmalloc"; p = rpmalloc(size); break;
      case 1: op = "rpcalloc"; p = rpcalloc(1, size);
        if (p) {
          size_t i;
          for (i = 0; i < size; i++)
            if (((unsigned char *)p)[i]) { FAIL("rpcalloc(%zu) not zeroed", size); break; }
        }
        break;
      case 2: op = "rpaligned_alloc"; align = rand_align();
        p = rpaligned_alloc(align, size); break;
      default:   /* as lua_Alloc: ptr NULL, osize is a type tag */
        op = "lua_alloc"; p = lrp_alloc(NULL, NULL, rnd(10), size ? size : 1);
        if (!size) size = 1;
        break;
    }
    if (null_ok(p, inj0, op, size)) return;
    accept(b, p, size, align, op);
  }
  else if (r < 450) {   /* free */
    verify(b, "free");
    if (rnd(4)) lrp_alloc(NULL, b->p, b->size, 0);
    else rpfree(b->p);
    b->p = NULL;
  }
  else {                /* realloc */
    size_t osize = b->size, nsize, align = 16;
    uint64_t okey = key_of(b->p, b->size);
    void *p;
    const char *op;
    unsigned k = (unsigned)rnd(10);
    if (rnd(3) == 0)    /* grow or shrink by a ratio, like Lua arrays */
      nsize = rnd(2) ? osize * 2 + rnd(16) : osize / 2 + rnd(16);
    else nsize = rand_size();
    if (nsize == 0) nsize = 1;
    if (nsize > 16 * MB && !big_ok) nsize = 16 * KB;
    if (nsize > 16 * MB) nsize = 16 * MB;
    verify(b, "realloc");
    if (k < 6) { op = "lua_realloc"; p = lrp_alloc(NULL, b->p, osize, nsize); }
    else if (k < 8) { op = "rprealloc"; p = rprealloc(b->p, nsize); }
    else { op = "rpaligned_realloc"; align = rand_align();
           p = rpaligned_realloc(b->p, align, nsize, rnd(2) ? osize : 0, 0); }
    if (p == NULL) {
      if (null_ok(p, inj0, op, nsize)) verify(b, "after failed realloc");
      return;
    }
    if (!check((unsigned char *)p, osize < nsize ? osize : nsize, okey))
      FAIL("%s(%p, %zu -> %zu) = %p lost data", op, (void *)b->p, osize,
           nsize, p);
    accept(b, p, nsize, align, op);
  }
}

/* calloc zero check, separately (the slot code above refills blocks) */
static void calloc_check (void) {
  size_t n = 1 + rnd(8), s = rand_size() / 8 + 1, i;
  long inj0 = injected;
  unsigned char *p = (unsigned char *)rpcalloc(n, s);
  if (null_ok(p, inj0, "rpcalloc", n * s)) return;
  for (i = 0; i < n * s; i++)
    if (p[i]) { FAIL("rpcalloc(%zu, %zu) byte %zu not zero", n, s, i); break; }
  memset(p, 0xA5, n * s);   /* dirty it for later calloc's */
  rpfree(p);
}

static void free_all (void) {
  int i;
  for (i = 0; i < NSLOTS; i++)
    if (slot[i].p) { verify(&slot[i], "final free"); rpfree(slot[i].p); slot[i].p = NULL; }
}

static rpmalloc_config_t config;

static void start (size_t span_map_count) {
  memset(&config, 0, sizeof(config));
  config.memory_map = test_map;
  config.memory_unmap = test_unmap;
  config.span_map_count = span_map_count;
  if (rpmalloc_initialize_config(&config) != 0 || !rpmalloc_is_thread_initialized()) {
    /* first heap could not be mapped: must be reported, and a retry works */
    if (injected == 0 || rpmalloc_is_thread_initialized())
      FAIL("rpmalloc_initialize failed without a mapping failure");
    if (rpmalloc_initialize() != 0 || !rpmalloc_is_thread_initialized())
      FAIL("rpmalloc_initialize retry failed");
  }
}

static void finish (const char *phase) {
  free_all();
  rpmalloc_finalize();
  rpmalloc_finalize();   /* a second call does nothing */
  if (nmaps != 0) {
    size_t i, total = 0;
    for (i = 0; i < nmaps; i++) total += maps[i].size;
    FAIL("%s: %zu mappings (%zu bytes) left after rpmalloc_finalize", phase,
         nmaps, total);
    nmaps = 0;
  }
}

static const size_t span_map_counts[] = { 0, 1, 16, 100, 300 };
#define NSMC (sizeof(span_map_counts) / sizeof(span_map_counts[0]))
#define SWEEP_OPS 400

static double now (void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (double)ts.tv_sec + ts.tv_nsec * 1e-9;
}

/* 'total' bytes in blocks of 'size' (doubled for each next one if 'grow'),
   freed together, 8 times */
static void waves (size_t size, size_t total, int grow) {
  int i;
  start(0);
  for (i = 0; i < 8; i++) {
    void **list = NULL;
    size_t n = size, sum;
    long calls = map_calls + unmap_calls;
    for (sum = 0; sum < total; sum += n, n <<= grow) {
      void **b = (void **)rpmalloc(n);
      if (b == NULL) { FAIL("waves: no block of %zu bytes", n); break; }
      *b = list; list = b;
    }
    while (list != NULL) { void **b = list; list = (void **)*b; rpfree(b); }
    if (i >= 4 && map_calls + unmap_calls != calls)
      FAIL("waves of %zu bytes: round %d mapped or gave back memory", size, i);
  }
  finish("waves");
  if (_memory_spans_kept != 0) FAIL("waves: %zu bytes still kept", _memory_spans_kept);
}

int main (int argc, char **argv) {
  uint64_t seed = argc > 1 ? strtoull(argv[1], NULL, 10) : 1;
  double seconds = argc > 2 ? atof(argv[2]) : 2.0, t0 = now();
  long stride = argc > 3 ? atol(argv[3]) : 1;  /* sweep every Nth request
                                                  (except default config) */
  long n, nreq, nruns = 0, ops = 0;
  size_t ism;
  init_boundaries();

  /* phase 1: fail the Nth mapping request, for every N */
  for (ism = 0; ism < NSMC; ism++) {
    int i;
    rng_state = seed * 1000 + ism;
    fail_at = -1; map_calls = 0; big_ok = 0;
    start(span_map_counts[ism]);
    for (i = 0; i < SWEEP_OPS; i++) one_op();
    finish("sweep reference");
    nreq = map_calls;
    if (getenv("RPALLOCTEST_V"))
      fprintf(stderr, "span_map_count %zu: %ld requests, %.2f s\n",
              span_map_counts[ism], nreq, now() - t0);
    for (n = 1; n <= nreq; n += (ism == 0 ? 1 : stride)) {
      rng_state = seed * 1000 + ism;
      fail_at = n; map_calls = 0;
      start(span_map_counts[ism]);
      for (i = 0; i < SWEEP_OPS; i++) one_op();
      if (injected == 0) FAIL("request %ld never made", n);
      finish("sweep");
      injected = 0; nruns++; ops += SWEEP_OPS;
    }
  }
  fail_at = -1;

  /* phase 2: random failures and failure bursts */
  rng_state = seed * 7 + 3; big_ok = 1;
  fail_ppm = 20000;
  start(0);
  for (n = 0; n < 60000; n++) {
    if (n % 10000 == 5000) fail_all = 1;
    if (n % 10000 == 5500) fail_all = 0;
    if (n == 59999 && getenv("RPALLOCTEST_V"))
      fprintf(stderr, "random failures: %.2f s\n", now() - t0);
    one_op();
    if (n % 64 == 0) calloc_check();
  }
  ops += n; fail_all = 0; fail_ppm = 0;
  finish("random failures");

  /* phase 3: no failures, until time is up */
  rng_state = seed * 13 + 5;
  ism = 0;
  do {
    long nops = 200L << rnd(7);   /* runs of 200 to 12800 operations */
    start(span_map_counts[ism++ % NSMC]);
    for (n = 0; n < nops; n++) {
      one_op();
      if (n % 64 == 0) calloc_check();
    }
    ops += n;
    finish("random");
  } while (now() - t0 < seconds);

  /* phase 4: large structures dropped and made again */
  waves(100, (size_t)96 << 20, 0);
  waves((size_t)120 << 10, (size_t)96 << 20, 0);
  waves((size_t)5 << 20, (size_t)35 << 20, 1);

  printf("rpalloctest seed %llu: %ld sweep runs, %ld ops, %ld NULLs from"
         " injected failures, %.1f s: %s\n", (unsigned long long)seed, nruns,
         ops, nnull_ok, now() - t0, failures ? "FAILED" : "ok");
  return failures ? 1 : 0;
}
