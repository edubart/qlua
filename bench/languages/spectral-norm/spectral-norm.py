import sys
from math import sqrt


def A(i, j):
    return 1.0 / ((i + j) * (i + j + 1) // 2 + i + 1)


def Av(x, y, n):
    for i in range(n):
        a = 0.0
        for j in range(n):
            a += x[j] * A(i, j)
        y[i] = a


def Atv(x, y, n):
    for i in range(n):
        a = 0.0
        for j in range(n):
            a += x[j] * A(j, i)
        y[i] = a


def AtAv(x, y, t, n):
    Av(x, t, n)
    Atv(t, y, n)


def main():
    n = int(sys.argv[1])
    u = [1.0] * n
    v = [0.0] * n
    t = [0.0] * n
    for _ in range(10):
        AtAv(u, v, t, n)
        AtAv(v, u, t, n)
    vBv = vv = 0.0
    for i in range(n):
        vBv += u[i] * v[i]
        vv += v[i] * v[i]
    print("%.9f" % sqrt(vBv / vv))


main()
