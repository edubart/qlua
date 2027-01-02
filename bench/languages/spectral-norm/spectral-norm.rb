def a(i, j)
  1.0 / ((i + j) * (i + j + 1) / 2 + i + 1)
end

def av(x, y, n)
  n.times do |i|
    s = 0.0
    n.times { |j| s += x[j] * a(i, j) }
    y[i] = s
  end
end

def atv(x, y, n)
  n.times do |i|
    s = 0.0
    n.times { |j| s += x[j] * a(j, i) }
    y[i] = s
  end
end

def at_av(x, y, t, n)
  av(x, t, n)
  atv(t, y, n)
end

n = ARGV[0].to_i
u = Array.new(n, 1.0)
v = Array.new(n, 0.0)
t = Array.new(n, 0.0)
10.times do
  at_av(u, v, t, n)
  at_av(v, u, t, n)
end
vbv = vv = 0.0
n.times do |i|
  vbv += u[i] * v[i]
  vv += v[i] * v[i]
end
puts format("%.9f", Math.sqrt(vbv / vv))
