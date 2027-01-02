# frozen_string_literal: true

IM = 139968
IA = 3877
IC = 29573
WIDTH = 60

$seed = 42

def random(max)
  $seed = ($seed * IA + IC) % IM
  max * $seed / IM
end

class Frequency
  attr_reader :c
  attr_accessor :p

  def initialize(c, p)
    @c = c
    @p = p
  end
end

ALU =
  "GGCCGGGCGCGGTGGCTCACGCCTGTAATCCCAGCACTTTGG" \
  "GAGGCCGAGGCGGGCGGATCACCTGAGGTCAGGAGTTCGAGA" \
  "CCAGCCTGGCCAACATGGTGAAACCCCGTCTCTACTAAAAAT" \
  "ACAAAAATTAGCCGGGCGTGGTGGCGCGCGCCTGTAATCCCA" \
  "GCTACTCGGGAGGCTGAGGCAGGAGAATCGCTTGAACCCGGG" \
  "AGGCGGAGGTTGCAGTGAGCCGAGATCGCGCCACTGCACTCC" \
  "AGCCTGGGCGACAGAGCGAGACTCCGTCTCAAAAA"

IUB = [
  Frequency.new("a", 0.27), Frequency.new("c", 0.12), Frequency.new("g", 0.12), Frequency.new("t", 0.27), Frequency.new("B", 0.02),
  Frequency.new("D", 0.02), Frequency.new("H", 0.02), Frequency.new("K", 0.02), Frequency.new("M", 0.02), Frequency.new("N", 0.02),
  Frequency.new("R", 0.02), Frequency.new("S", 0.02), Frequency.new("V", 0.02), Frequency.new("W", 0.02), Frequency.new("Y", 0.02),
]

HOMO_SAPIENS = [
  Frequency.new("a", 0.3029549426680), Frequency.new("c", 0.1979883004921),
  Frequency.new("g", 0.1975473066391), Frequency.new("t", 0.3015094502008),
]

def make_cumulative(table)
  p = 0.0
  table.each do |frequency|
    p += frequency.p
    frequency.p = p
  end
end

def select_random(table)
  r = random(1.0)
  i = 0
  i += 1 while r >= table[i].p
  table[i].c
end

def repeat_fasta(header, s, n)
  $stdout.write(">#{header}\n")
  size = s.size
  at = 0
  while n > 0
    m = n < WIDTH ? n : WIDTH
    line = +""
    m.times do
      line << s[at]
      at += 1
      at = 0 if at == size
    end
    line << "\n"
    $stdout.write(line)
    n -= m
  end
end

def random_fasta(header, table, n)
  $stdout.write(">#{header}\n")
  while n > 0
    m = n < WIDTH ? n : WIDTH
    line = +""
    m.times { line << select_random(table) }
    line << "\n"
    $stdout.write(line)
    n -= m
  end
end

n = ARGV[0].to_i
make_cumulative(IUB)
make_cumulative(HOMO_SAPIENS)
repeat_fasta("ONE Homo sapiens alu", ALU, n * 2)
random_fasta("TWO IUB ambiguity codes", IUB, n * 3)
random_fasta("THREE Homo sapiens frequency", HOMO_SAPIENS, n * 5)
