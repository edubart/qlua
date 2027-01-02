#include <stdio.h>
#include <stdlib.h>

int main(int argc, char **argv) {
  int n = atoi(argv[1]);
  printf("P4\n%d %d\n", n, n);
  unsigned char *row = malloc((n + 7) / 8);
  for (int y = 0; y < n; y++) {
    double ci = 2.0 * y / n - 1.0;
    int size = 0, bits = 0, used = 0;
    for (int x = 0; x < n; x++) {
      double cr = 2.0 * x / n - 1.5;
      double zr = 0, zi = 0, tr = 0, ti = 0;
      int i = 0;
      while (i < 50 && tr + ti <= 4.0) {
        zi = 2.0 * zr * zi + ci;
        zr = tr - ti + cr;
        tr = zr * zr;
        ti = zi * zi;
        i++;
      }
      bits = bits * 2 + (tr + ti <= 4.0 ? 1 : 0);
      used++;
      if (used == 8) {
        row[size++] = bits;
        bits = 0;
        used = 0;
      }
    }
    if (used > 0) {
      while (used < 8) {
        bits *= 2;
        used++;
      }
      row[size++] = bits;
    }
    fwrite(row, 1, size, stdout);
  }
  free(row);
  return 0;
}
