#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>

static int sieve(int m) {
  bool *flags = malloc((m + 1) * sizeof(bool));
  for (int i = 0; i <= m; i++) flags[i] = true;
  int count = 0;
  for (int i = 2; i <= m; i++) {
    if (flags[i]) {
      for (int j = i + i; j <= m; j += i) flags[j] = false;
      count++;
    }
  }
  free(flags);
  return count;
}

int main(int argc, char **argv) {
  int n = atoi(argv[1]);
  for (int i = 0; i < 3; i++) {
    int m = (1 << (n - i)) * 10000;
    printf("Primes up to %8d %8d\n", m, sieve(m));
  }
  return 0;
}
