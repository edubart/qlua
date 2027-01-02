def fannkuch(n)
  perm = Array.new(n, 0)
  perm1 = (0...n).to_a
  count = Array.new(n, 0)
  max = 0
  sum = 0
  r = n
  even = true
  loop do
    while r != 1
      count[r - 1] = r
      r -= 1
    end
    n.times { |i| perm[i] = perm1[i] }
    flips = 0
    k = perm[0]
    while k != 0
      i = 0
      j = k
      while i < j
        t = perm[i]
        perm[i] = perm[j]
        perm[j] = t
        i += 1
        j -= 1
      end
      flips += 1
      k = perm[0]
    end
    max = flips if flips > max
    sum += even ? flips : -flips
    loop do
      return sum, max if r == n
      first = perm1[0]
      r.times { |i| perm1[i] = perm1[i + 1] }
      perm1[r] = first
      count[r] -= 1
      break if count[r] > 0
      r += 1
    end
    even = !even
  end
end

n = ARGV[0].to_i
sum, max = fannkuch(n)
puts "#{sum}\nPfannkuchen(#{n}) = #{max}"
