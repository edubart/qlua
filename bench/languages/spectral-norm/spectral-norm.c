#include <math.h>
#include <stdio.h>
#include <stdlib.h>

static double A(int i, int j) {
  return 1.0 / ((i + j) * (i + j + 1) / 2 + i + 1);
}

static void Av(const double *x, double *y, int n) {
  for (int i = 0; i < n; i++) {
    double a = 0;
    for (int j = 0; j < n; j++) a += x[j] * A(i, j);
    y[i] = a;
  }
}

static void Atv(const double *x, double *y, int n) {
  for (int i = 0; i < n; i++) {
    double a = 0;
    for (int j = 0; j < n; j++) a += x[j] * A(j, i);
    y[i] = a;
  }
}

static void AtAv(const double *x, double *y, double *t, int n) {
  Av(x, t, n);
  Atv(t, y, n);
}

int main(int argc, char **argv) {
  int n = atoi(argv[1]);
  double *u = malloc(n * sizeof(double));
  double *v = malloc(n * sizeof(double));
  double *t = malloc(n * sizeof(double));
  for (int i = 0; i < n; i++) {
    u[i] = 1;
    v[i] = 0;
    t[i] = 0;
  }
  for (int i = 0; i < 10; i++) {
    AtAv(u, v, t, n);
    AtAv(v, u, t, n);
  }
  double vBv = 0, vv = 0;
  for (int i = 0; i < n; i++) {
    vBv += u[i] * v[i];
    vv += v[i] * v[i];
  }
  printf("%.9f\n", sqrt(vBv / vv));
  return 0;
}
