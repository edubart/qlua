import sys


def count_all(seq, k):
    counts = {}
    for i in range(len(seq) - k + 1):
        key = seq[i:i + k]
        counts[key] = counts.get(key, 0) + 1
    return counts


def write_frequencies(seq, k):
    entries = list(count_all(seq, k).items())
    entries.sort(key=lambda entry: (-entry[1], entry[0]))
    for key, count in entries:
        print("%s %.3f" % (key, count * 100.0 / (len(seq) - k + 1)))
    print()


def write_count(seq, fragment):
    counts = count_all(seq, len(fragment))
    print("%d\t%s" % (counts.get(fragment, 0), fragment))


def read_sequence():
    for line in sys.stdin:
        if line.startswith(">THREE"):
            break
    lines = []
    for line in sys.stdin:
        if line[0] == ">":
            break
        lines.append(line.rstrip())
    return "".join(lines).upper()


def main():
    seq = read_sequence()
    write_frequencies(seq, 1)
    write_frequencies(seq, 2)
    for fragment in ("GGT", "GGTA", "GGTATT", "GGTATTTTAATT", "GGTATTTTAATTTATAGT"):
        write_count(seq, fragment)


main()
