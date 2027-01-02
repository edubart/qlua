#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "khash.h"

/* A key is a piece of the sequence, as in the other languages. */
typedef struct {
  const char *s;
  int size;
} Key;

static inline khint_t hashKey(Key key) {
  khint_t h = 0;
  for (int i = 0; i < key.size; i++) h = h * 31 + (unsigned char)key.s[i];
  return h;
}

static inline int equalKeys(Key a, Key b) {
  return a.size == b.size && memcmp(a.s, b.s, a.size) == 0;
}

KHASH_INIT(counts, Key, int, 1, hashKey, equalKeys)

typedef struct {
  Key key;
  int count;
} Entry;

static khash_t(counts) *countAll(const char *seq, int size, int k) {
  khash_t(counts) *counts = kh_init(counts);
  for (int i = 0; i <= size - k; i++) {
    int added;
    khint_t at = kh_put(counts, counts, ((Key){seq + i, k}), &added);
    if (added) kh_value(counts, at) = 1;
    else kh_value(counts, at)++;
  }
  return counts;
}

static int compareEntries(const void *x, const void *y) {
  const Entry *a = x, *b = y;
  if (a->count != b->count) return a->count > b->count ? -1 : 1;
  return memcmp(a->key.s, b->key.s, a->key.size);
}

static void writeFrequencies(const char *seq, int size, int k) {
  khash_t(counts) *counts = countAll(seq, size, k);
  Entry *entries = malloc(kh_size(counts) * sizeof(Entry));
  int n = 0;
  for (khint_t at = kh_begin(counts); at != kh_end(counts); at++)
    if (kh_exist(counts, at)) entries[n++] = (Entry){kh_key(counts, at), kh_value(counts, at)};
  qsort(entries, n, sizeof(Entry), compareEntries);
  for (int i = 0; i < n; i++)
    printf("%.*s %.3f\n", k, entries[i].key.s, entries[i].count * 100.0 / (size - k + 1));
  printf("\n");
  free(entries);
  kh_destroy(counts, counts);
}

static void writeCount(const char *seq, int size, const char *fragment) {
  int k = strlen(fragment);
  khash_t(counts) *counts = countAll(seq, size, k);
  khint_t at = kh_get(counts, counts, ((Key){fragment, k}));
  printf("%d\t%s\n", at == kh_end(counts) ? 0 : kh_value(counts, at), fragment);
  kh_destroy(counts, counts);
}

static char *readSequence(int *size) {
  char line[256];
  while (fgets(line, sizeof(line), stdin) && strncmp(line, ">THREE", 6) != 0) {}
  int used = 0, capacity = 1024;
  char *seq = malloc(capacity);
  while (fgets(line, sizeof(line), stdin) && line[0] != '>') {
    for (const char *p = line; *p && *p != '\n'; p++) {
      if (used == capacity) seq = realloc(seq, capacity *= 2);
      seq[used++] = toupper((unsigned char)*p);
    }
  }
  *size = used;
  return seq;
}

int main(void) {
  static const char *fragments[] = {"GGT", "GGTA", "GGTATT", "GGTATTTTAATT", "GGTATTTTAATTTATAGT"};
  int size;
  char *seq = readSequence(&size);
  writeFrequencies(seq, size, 1);
  writeFrequencies(seq, size, 2);
  for (int i = 0; i < 5; i++) writeCount(seq, size, fragments[i]);
  free(seq);
  return 0;
}
