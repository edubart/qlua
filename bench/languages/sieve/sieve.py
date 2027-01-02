import sys


def sieve(m):
    flags = [True] * (m + 1)
    count = 0
    for i in range(2, m + 1):
        if flags[i]:
            for j in range(i + i, m + 1, i):
                flags[j] = False
            count += 1
    return count


def main():
    n = int(sys.argv[1])
    for i in range(3):
        m = (1 << (n - i)) * 10000
        print("Primes up to %8d %8d" % (m, sieve(m)))


main()
