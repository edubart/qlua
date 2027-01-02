def sieve(m)
  flags = Array.new(m + 1, true)
  count = 0
  2.upto(m) do |i|
    if flags[i]
      j = i + i
      while j <= m
        flags[j] = false
        j += i
      end
      count += 1
    end
  end
  count
end

n = ARGV[0].to_i
3.times do |i|
  m = (1 << (n - i)) * 10000
  puts format("Primes up to %8d %8d", m, sieve(m))
end
