#include <stdio.h>
#include <stdlib.h>

static int checksum;

static int fannkuch(int n) {
  int *perm = malloc(n * sizeof(int));
  int *perm1 = malloc(n * sizeof(int));
  int *count = malloc(n * sizeof(int));
  int max = 0, sum = 0, r = n, even = 1;
  for (int i = 0; i < n; i++) perm1[i] = i;
  for (;;) {
    while (r != 1) {
      count[r - 1] = r;
      r--;
    }
    for (int i = 0; i < n; i++) perm[i] = perm1[i];
    int flips = 0;
    int k = perm[0];
    while (k != 0) {
      int i = 0, j = k;
      while (i < j) {
        int t = perm[i];
        perm[i] = perm[j];
        perm[j] = t;
        i++;
        j--;
      }
      flips++;
      k = perm[0];
    }
    if (flips > max) max = flips;
    sum += even ? flips : -flips;
    for (;;) {
      if (r == n) {
        free(perm);
        free(perm1);
        free(count);
        checksum = sum;
        return max;
      }
      int first = perm1[0];
      for (int i = 0; i < r; i++) perm1[i] = perm1[i + 1];
      perm1[r] = first;
      count[r]--;
      if (count[r] > 0) break;
      r++;
    }
    even = !even;
  }
}

int main(int argc, char **argv) {
  int n = atoi(argv[1]);
  int max = fannkuch(n);
  printf("%d\nPfannkuchen(%d) = %d\n", checksum, n, max);
  return 0;
}
