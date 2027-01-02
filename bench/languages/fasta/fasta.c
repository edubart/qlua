#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define IM 139968
#define IA 3877
#define IC 29573
#define WIDTH 60

static int seed = 42;

static double randomNumber(double max) {
  seed = (seed * IA + IC) % IM;
  return max * seed / IM;
}

typedef struct {
  char c;
  double p;
} Frequency;

static const char *alu =
  "GGCCGGGCGCGGTGGCTCACGCCTGTAATCCCAGCACTTTGG"
  "GAGGCCGAGGCGGGCGGATCACCTGAGGTCAGGAGTTCGAGA"
  "CCAGCCTGGCCAACATGGTGAAACCCCGTCTCTACTAAAAAT"
  "ACAAAAATTAGCCGGGCGTGGTGGCGCGCGCCTGTAATCCCA"
  "GCTACTCGGGAGGCTGAGGCAGGAGAATCGCTTGAACCCGGG"
  "AGGCGGAGGTTGCAGTGAGCCGAGATCGCGCCACTGCACTCC"
  "AGCCTGGGCGACAGAGCGAGACTCCGTCTCAAAAA";

static Frequency iub[] = {
  {'a', 0.27}, {'c', 0.12}, {'g', 0.12}, {'t', 0.27}, {'B', 0.02},
  {'D', 0.02}, {'H', 0.02}, {'K', 0.02}, {'M', 0.02}, {'N', 0.02},
  {'R', 0.02}, {'S', 0.02}, {'V', 0.02}, {'W', 0.02}, {'Y', 0.02},
};

static Frequency homoSapiens[] = {
  {'a', 0.3029549426680}, {'c', 0.1979883004921},
  {'g', 0.1975473066391}, {'t', 0.3015094502008},
};

static void makeCumulative(Frequency *table, int size) {
  double p = 0;
  for (int i = 0; i < size; i++) {
    p += table[i].p;
    table[i].p = p;
  }
}

static char selectRandom(const Frequency *table) {
  double r = randomNumber(1.0);
  int i = 0;
  while (r >= table[i].p) i++;
  return table[i].c;
}

static void repeatFasta(const char *header, const char *s, int n) {
  printf(">%s\n", header);
  char line[WIDTH + 1];
  int size = strlen(s), at = 0;
  while (n > 0) {
    int m = n < WIDTH ? n : WIDTH;
    for (int i = 0; i < m; i++) {
      line[i] = s[at];
      at++;
      if (at == size) at = 0;
    }
    line[m] = '\n';
    fwrite(line, 1, m + 1, stdout);
    n -= m;
  }
}

static void randomFasta(const char *header, const Frequency *table, int n) {
  printf(">%s\n", header);
  char line[WIDTH + 1];
  while (n > 0) {
    int m = n < WIDTH ? n : WIDTH;
    for (int i = 0; i < m; i++) line[i] = selectRandom(table);
    line[m] = '\n';
    fwrite(line, 1, m + 1, stdout);
    n -= m;
  }
}

int main(int argc, char **argv) {
  int n = atoi(argv[1]);
  makeCumulative(iub, sizeof(iub) / sizeof(iub[0]));
  makeCumulative(homoSapiens, sizeof(homoSapiens) / sizeof(homoSapiens[0]));
  repeatFasta("ONE Homo sapiens alu", alu, n * 2);
  randomFasta("TWO IUB ambiguity codes", iub, n * 3);
  randomFasta("THREE Homo sapiens frequency", homoSapiens, n * 5);
  return 0;
}
