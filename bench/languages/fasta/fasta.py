import sys

IM = 139968
IA = 3877
IC = 29573
WIDTH = 60

write = sys.stdout.write
seed = 42


def random(maximum):
    global seed
    seed = (seed * IA + IC) % IM
    return maximum * seed / IM


class Frequency:
    def __init__(self, c, p):
        self.c = c
        self.p = p


ALU = (
    "GGCCGGGCGCGGTGGCTCACGCCTGTAATCCCAGCACTTTGG"
    "GAGGCCGAGGCGGGCGGATCACCTGAGGTCAGGAGTTCGAGA"
    "CCAGCCTGGCCAACATGGTGAAACCCCGTCTCTACTAAAAAT"
    "ACAAAAATTAGCCGGGCGTGGTGGCGCGCGCCTGTAATCCCA"
    "GCTACTCGGGAGGCTGAGGCAGGAGAATCGCTTGAACCCGGG"
    "AGGCGGAGGTTGCAGTGAGCCGAGATCGCGCCACTGCACTCC"
    "AGCCTGGGCGACAGAGCGAGACTCCGTCTCAAAAA"
)

IUB = [
    Frequency("a", 0.27), Frequency("c", 0.12), Frequency("g", 0.12), Frequency("t", 0.27), Frequency("B", 0.02),
    Frequency("D", 0.02), Frequency("H", 0.02), Frequency("K", 0.02), Frequency("M", 0.02), Frequency("N", 0.02),
    Frequency("R", 0.02), Frequency("S", 0.02), Frequency("V", 0.02), Frequency("W", 0.02), Frequency("Y", 0.02),
]

HOMO_SAPIENS = [
    Frequency("a", 0.3029549426680), Frequency("c", 0.1979883004921),
    Frequency("g", 0.1975473066391), Frequency("t", 0.3015094502008),
]


def make_cumulative(table):
    p = 0.0
    for frequency in table:
        p += frequency.p
        frequency.p = p


def select_random(table):
    r = random(1.0)
    i = 0
    while r >= table[i].p:
        i += 1
    return table[i].c


def repeat_fasta(header, s, n):
    write(">%s\n" % header)
    size = len(s)
    at = 0
    while n > 0:
        m = min(n, WIDTH)
        line = []
        for _ in range(m):
            line.append(s[at])
            at += 1
            if at == size:
                at = 0
        line.append("\n")
        write("".join(line))
        n -= m


def random_fasta(header, table, n):
    write(">%s\n" % header)
    while n > 0:
        m = min(n, WIDTH)
        line = []
        for _ in range(m):
            line.append(select_random(table))
        line.append("\n")
        write("".join(line))
        n -= m


def main():
    n = int(sys.argv[1])
    make_cumulative(IUB)
    make_cumulative(HOMO_SAPIENS)
    repeat_fasta("ONE Homo sapiens alu", ALU, n * 2)
    random_fasta("TWO IUB ambiguity codes", IUB, n * 3)
    random_fasta("THREE Homo sapiens frequency", HOMO_SAPIENS, n * 5)


main()
