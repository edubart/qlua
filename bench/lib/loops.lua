-- Small loops in ordinary styles, mostly numeric, one per idiom: a number in a
-- register next to '#t', a global, a library call, a bit operation, a value of
-- two types...  A removal in tier 2 is judged on these as well (README.md,
-- "Small loops").  bench/loops.sh runs each chunk ('--@ NAME') as a program.

--@ babs
-- error norms with abs and sqrt, called through the library table
local a, b = {}, {}
for i = 1, 600 do a[i] = i * 0.5; b[i] = (i * 17 % 59) * 1.25 end
local function run(reps)
  local s = 0.0
  for r = 1, reps do
    local m, q = 0.0, 0.0
    for i = 1, 600 do
      local d = math.abs(a[i] - b[i])
      if d > m then m = d end
      q = q + math.sqrt(d)
    end
    s = s + m + q
  end
  return string.format("%.4f", s)
end
print(run(20000))

--@ bfloor
-- grid cells: floor and ceil of values from a table
local floor, ceil = math.floor, math.ceil
local p = {}
for i = 1, 512 do p[i] = (i * 37 % 101) * 0.3 end
local function run(reps)
  local c, s = 0, 0.0
  for r = 1, reps do
    for i = 1, 512 do
      local x = p[i] + r * 0.001
      local a, b = floor(x), ceil(x)
      c = c + a * 3 + b
      s = s + (x - a)
    end
  end
  return c .. " " .. string.format("%.4f", s)
end
print(run(20000))

--@ bminint
-- edit-distance style row update with integer min
local min = math.min
local row = {}
for i = 1, 400 do row[i] = i end
local function run(reps)
  local s = 0
  for r = 1, reps do
    local left = r
    for i = 2, 400 do
      local d = min(left + 1, row[i] + 1, row[i - 1] + ((i * r) & 1))
      row[i] = d % 1000; left = d
    end
    s = s + left
  end
  return s
end
print(run(20000))

--@ bminmax
-- bounding box of points, math.min and max as locals
local min, max = math.min, math.max
local xs, ys = {}, {}
for i = 1, 700 do xs[i] = (i * 73 % 311) * 0.5; ys[i] = (i * 91 % 277) * 0.25 end
local function run(reps)
  local area = 0.0
  for r = 1, reps do
    local x0, x1, y0, y1 = 1e9, -1e9, 1e9, -1e9
    for i = 1, 700 do
      local x, y = xs[i], ys[i]
      x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y)
    end
    area = area + (x1 - x0) * (y1 - y0)
  end
  return string.format("%.4f", area)
end
print(run(20000))

--@ bytesum
-- checksum of a string with floats beside it
local byte = string.byte
local s = string.rep("0123456789abcdef", 60)
local function run(reps)
  local a, b, w = 1, 0, 0.0
  for r = 1, reps do
    for i = 1, 960 do
      local c = byte(s, i)
      a = (a + c) % 65521; b = (b + a) % 65521
      w = w * 0.5 + c * 0.25
    end
  end
  return a .. " " .. b .. " " .. string.format("%.6f", w)
end
print(run(12000))

--@ config
-- constants in a module table, read through an upvalue
local C = {k = 0.25, damp = 0.9999999, lim = 100.0, n = 6}
local function run(reps)
  local x, v, hits = 1.0, 0.0, 0
  for i = 1, reps do
    v = (v - C.k * x * 0.01) * C.damp
    x = x + v * 0.01
    if x < 0 then hits = hits + C.n end
  end
  return string.format("%.9f %d", x, hits)
end
print(run(20000000))

--@ eithersum
-- a score that grows by integers or by halves
local function run(n)
  local s, w = 0, 0
  for i = 1, n do
    if i % 3 == 0 then s = s + 0.5 elseif i % 3 == 1 then s = s + 1 else s = s - 1 end
    if s > 1000 then s = 0 end
    w = w + s
  end
  return s .. " " .. w
end
print(run(20000000))

--@ emptylen
-- buckets, some of them empty: #b beside sums
local B = {}
for i = 1, 128 do B[i] = {} for k = 1, i % 5 do B[i][k] = k * 0.5 end end
local function run(reps)
  local n, s = 0, 0.0
  for r = 1, reps do
    for i = 1, 128 do
      local b = B[i]
      local m = #b
      n = n + m
      if m > 0 then s = s + b[m] * 0.5 end
    end
  end
  return n .. " " .. s
end
print(run(60000))

--@ fieldbits
-- bit fields kept in records
local R = {}
for i = 1, 256 do R[i] = {flags = i * 37, mask = 0xF0, n = 0} end
local function run(reps)
  local c = 0
  for r = 1, reps do
    for i = 1, 256 do
      local o = R[i]
      if o.flags & o.mask ~= 0 then c = c + (o.flags >> 4) end
      o.n = (o.n + 1) & 0xFF
    end
  end
  return c + R[3].n
end
print(run(60000))

--@ flags
-- arrays of booleans and strings read next to numbers
local N = 2000
local on, kind, w = {}, {}, {}
for i = 1, N do on[i] = i % 3 ~= 0; kind[i] = i % 5 == 0 and "a" or "b"; w[i] = i * 0.5 end
local function run(reps)
  local s, ca, k = 0.0, 0, 0
  for r = 1, reps do
    for i = 1, N do
      if on[i] then s = s + w[i] * 0.25; k = k + i end
      if kind[i] == "a" then ca = ca + i else k = k ~ i end
    end
  end
  return s .. " " .. ca .. " " .. k
end
print(run(8000))

--@ gcount
-- global counters written in the loop
hits, total, scale = 0, 0.0, 0.25
local function run(n)
  for i = 1, n do
    local x = i * scale
    if x % 2 < 1 then hits = hits + 1 end
    total = total + x
  end
end
run(12000000)
print(hits .. " " .. total)

--@ globals
-- plain script style: functions and constants are globals
G = 6.5
DT = 0.001
SOFT = 0.01
function accel(x) return -G * x / (x * x + SOFT) end
function step(n)
  local x, v = 1.0, 0.0
  for i = 1, n do
    v = v + accel(x) * DT
    x = x + v * DT
  end
  return x, v
end
print(string.format("%.9f %.9f", step(12000000)))

--@ gridrows
-- a heat step on a grid of rows, three rows at a time
local N = 60
local function grid(v) local g = {} for i = 1, N do g[i] = {} for j = 1, N do g[i][j] = v * (i + j) end end return g end
local g, h = grid(0.5), grid(0.0)
local function step(g, h, reps)
  for r = 1, reps do
    for i = 2, N - 1 do
      for j = 2, N - 1 do
        h[i][j] = g[i][j] + 0.1 * (g[i - 1][j] + g[i + 1][j] + g[i][j - 1] + g[i][j + 1] - 4 * g[i][j])
      end
    end
    g, h = h, g
  end
  return g[N // 2][N // 3]
end
print(string.format("%.6f", step(g, h, 1500)))

--@ horner
-- polynomial with coefficients in a table, degree from #c
local c = {1.5, -2.25, 0.5, 3.0, -0.125, 0.75}
local function poly(x)
  local s = c[#c]
  for i = #c - 1, 1, -1 do s = s * x + c[i] end
  return s
end
local function run(n)
  local s = 0.0
  for i = 1, n do s = s + poly(i / n) end
  return string.format("%.8f", s)
end
print(run(3000000))

--@ lenbound
-- prefix sums and a moving average, the length read in the loop
local t, u = {}, {}
for i = 1, 500 do t[i] = i * 0.5; u[i] = 0.0 end
local function run(t, u, reps)
  local acc = 0.0
  for r = 1, reps do
    local i, s = 1, 0.0
    while i <= #t do
      s = s + t[i]
      u[i] = s / #t
      i = i + 1
    end
    acc = acc + u[#u] * 0.5
  end
  return acc
end
print(run(t, u, 30000))

--@ minmem
-- running min and max of an array, integers and floats
local t = {}
for i = 1, 1000 do t[i] = (i * 7919) % 1009 - 500 end
local function run(reps)
  local lo, hi, s = math.huge, -math.huge, 0
  for r = 1, reps do
    for i = 1, #t do
      lo = math.min(lo, t[i]); hi = math.max(hi, t[i] + r % 3)
      s = s + t[i]
    end
  end
  return lo .. " " .. hi .. " " .. s
end
print(run(15000))

--@ mixedsum
-- sums that start as the integer 0 and add floats
local a, b = {}, {}
for i = 1, 300 do a[i] = i * 0.25; b[i] = 1 / i end
local function run(reps)
  local tot = 0
  for r = 1, reps do
    local sxy, sx, sy, sxx = 0, 0, 0, 0
    for i = 1, #a do
      local x, y = a[i], b[i]
      sx = sx + x; sy = sy + y; sxy = sxy + x * y; sxx = sxx + x * x
    end
    tot = tot + (300 * sxy - sx * sy) / (300 * sxx - sx * sx)
  end
  return string.format("%.9f", tot)
end
print(run(60000))

--@ nest5
-- five nested loops, every index used in the innermost
local function run(n)
  local s, c = 0.0, 0
  for a = 1, n do for b = 1, 6 do for d = 1, 6 do for e = 1, 6 do for f = 1, 6 do
    s = s + (a - b) * (d - e) * 0.5 + f
    c = c + ((a * b + d) ~ (e * f))
  end end end end end
  return s .. " " .. c
end
print(run(20000))

--@ points
-- points as {x, y, z} arrays: rows fetched from a table
local P = {}
for i = 1, 200 do P[i] = {i * 0.1, i * 0.2 - 3, 7 - i * 0.05} end
local function run(reps)
  local e = 0.0
  for r = 1, reps do
    for i = 1, #P - 1 do
      local p, q = P[i], P[i + 1]
      local dx, dy, dz = p[1] - q[1], p[2] - q[2], p[3] - q[3]
      e = e + (dx * dx + dy * dy + dz * dz) ^ 0.5
    end
  end
  return string.format("%.6f", e)
end
print(run(60000))

--@ popcount
-- bit counts and a table-driven checksum
local tab = {}
for i = 0, 255 do
  local c = i
  for k = 1, 8 do c = (c & 1) ~= 0 and (0xEDB88320 ~ (c >> 1)) or (c >> 1) end
  tab[i] = c
end
local function run(n)
  local crc, bits = 0xFFFFFFFF, 0
  for i = 1, n do
    crc = tab[(crc ~ i) & 0xFF] ~ (crc >> 8)
    local v = crc
    v = v - ((v >> 1) & 0x55555555)
    v = (v & 0x33333333) + ((v >> 2) & 0x33333333)
    v = (v + (v >> 4)) & 0x0F0F0F0F
    bits = bits + ((v * 0x01010101) & 0xFFFFFFFF) // 16777216
  end
  return (crc ~ 0xFFFFFFFF) .. " " .. bits
end
print(run(8000000))

--@ records
-- records from three arrays combined with float sums
local A, B, C = {}, {}, {}
for i = 1, 200 do
  A[i] = {x = i * 0.5, m = 2}; B[i] = {y = 3 - i * 0.25}; C[i] = {z = i % 7}
end
local function run(reps)
  local s, n = 0.0, 0
  for r = 1, reps do
    for i = 1, 200 do
      local a, b, c = A[i], B[i], C[i]
      s = s + a.x * b.y
      n = n + c.z * a.m + r
    end
  end
  return s .. " " .. n
end
print(run(50000))

--@ regsfull
-- nested integer loops with more live integers than registers
local function run(n)
  local a, b, c, d, e, f = 1, 2, 3, 5, 7, 11
  for i = 1, n do
    for j = i, i + 7 do
      for k = 1, 5 do
        a = a + j * k; b = b + a - i; c = c + (b - k) % 17
        d = d + c * j; e = e + d - k; f = (f + e * i) % 1000003
      end
      a = a % 65537; b = b % 65539; d = d % 99991; e = e % 99989
    end
  end
  return a + b + c + d + e + f
end
print(run(300000))

--@ ring
-- a ring buffer indexed modulo its length
local buf = {}
for i = 1, 64 do buf[i] = i * 0.5 end
local function run(n)
  local y = 0.0
  for i = 1, n do
    local k = i % #buf + 1
    y = y * 0.5 + buf[k]
    buf[k] = y * 0.25 + 1.0
  end
  return string.format("%.9f", y)
end
print(run(20000000))

--@ stack
-- an explicit stack of numbers: push and pop at #t
local function run(n)
  local st, total = {}, 0
  for k = 1, n do
    st[#st + 1] = k & 1023
    local steps = 0
    while #st > 0 do
      local v = st[#st]
      st[#st] = nil
      steps = steps + 1
      if v > 1 then st[#st + 1] = v // 2; if v % 3 == 0 then st[#st + 1] = v // 3 end end
    end
    total = total + steps
  end
  return total
end
print(run(200000))

--@ trig
-- library math inside a sum
local sin, cos, exp, log = math.sin, math.cos, math.exp, math.log
local function run(n)
  local s, t = 0.0, 0.0
  for i = 1, n do
    local x = i * 0.001
    s = s + sin(x) * cos(x)
    t = t + log(x) - exp(-x) * 0.5
  end
  return string.format("%.6f %.6f", s, t)
end
print(run(4000000))

--@ xorshift
-- random numbers with shifts and xor, scaled to a float
local function run(n)
  local x, sum, odd = 88172645463325252, 0.0, 0
  for i = 1, n do
    x = x ~ (x << 13)
    x = x ~ (x >> 7)
    x = x ~ (x << 17)
    sum = sum + (x >> 11) * (1.0 / (1 << 53))
    odd = odd + (x & 1)
  end
  return string.format("%.6f %d", sum, odd)
end
print(run(20000000))

--@ gtotal
-- index used several times, then a write to a global
total = 0
local function run(n)
  for i = 1, n do
    local x = i * i + (i ~ 5) - i // 3
    total = total + (x % 7) * i
  end
end
run(12000000)
print(total)

--@ recstep
-- integer arithmetic beside a call of a recursive function
local function fib(n) if n < 2 then return n end return fib(n - 1) + fib(n - 2) end
local function run(n)
  local s = 0
  for i = 1, n do
    local a, b, c = i * 2 + 1, i % 13, i // 7
    s = s + a * b - c * i + (a + i) % 17 + (b * i) % 19
    s = s + fib(i % 3)
  end
  return s
end
print(run(6000000))

--@ glast
-- index used in float and integer sums; one write per turn to a global
last = 0
local function run(n)
  local s, t = 0.0, 0
  for i = 1, n do
    s = s + i * 0.5 - (i + 1) * 0.25
    t = t + i * i % 11 + (i ~ t) % 5
    last = i
    s = s - i * 0.125
    t = t + (i & 3) * i
  end
  return s .. " " .. t
end
print(run(10000000))

--@ gcount5
-- five live integers, an array sum and a global counter
count = 0
local a = {}
for i = 1, 256 do a[i] = i * 3 % 17 end
local function run(reps)
  local p, q, r, s = 1, 2, 3, 0
  for k = 1, reps do
    for i = 1, 256 do
      p = p + i; q = q ~ (p + i); r = r + q % 7 * i; s = s + a[i] * i
      count = count + 1
      s = s + (r & i)
    end
    p = p % 1000; r = r % 1009
  end
  return p + q + r + s
end
print(run(40000) .. " " .. count)

--@ weights
-- a weight that is an integer on one path and a float on the other
local function run(n)
  local s, t = 0.0, 0.0
  for i = 1, n do
    local w
    if i % 3 == 0 then w = 2 elseif i % 3 == 1 then w = 0.5 else w = 1 end
    s = s + w * 1.5
    t = t + (s - w) * w * 0.001
  end
  return string.format("%.6f %.6f", s, t)
end
print(run(12000000))

--@ bestscore
-- best score so far: integers and halves mixed
local v = {}
for i = 1, 500 do local x = i * 7919 % 1013; v[i] = x % 2 == 0 and x // 2 or x / 2 end
local function run(reps)
  local tot = 0.0
  for r = 1, reps do
    local best = 0
    for i = 1, 500 do
      local x = v[i]
      if x > best then best = x end
      tot = tot + best * 0.5
    end
  end
  return string.format("%.3f", tot)
end
print(run(30000))

--@ piecewise
-- piecewise weights read back several times per turn
local function run(n)
  local s, t, u = 0.0, 0.0, 1.0
  for i = 1, n do
    local w = 0
    if i & 1 == 0 then w = u * 0.5 end
    s = s + w; t = t + w * u; u = 1.0 + (w - t) * 1e-9
  end
  return string.format("%.6f %.6f %.6f", s, t, u)
end
print(run(15000000))

--@ byname
-- weights looked up by name beside float sums
local names = {"mass", "drag", "lift", "area"}
local w = {mass = 1.5, drag = 0.25, lift = 2.0, area = 0.75}
local function run(n)
  local s, t, u = 0.0, 1.0, 0.5
  for i = 1, n do
    local k = names[i % 4 + 1]
    s = s + w[k] * t - u
    t = t * 0.999 + 0.001 * u
    u = u * 0.5 + 0.25 * t + 0.125
  end
  return string.format("%.6f %.6f %.6f", s, t, u)
end
print(run(12000000))

--@ fieldvar
-- struct of arrays, the field name in a variable
local P = {x = {}, y = {}, z = {}}
for _, f in ipairs{"x", "y", "z"} do for i = 1, 64 do P[f][i] = i * 0.5 end end
local axis = {"x", "y", "z"}
local function run(reps)
  local e, m = 0.0, 0.0
  for r = 1, reps do
    for a = 1, 3 do
      local f = axis[a]
      for i = 1, 4 do
        local v = P[f][i]
        e = e + v * v; m = m + v * 0.5
      end
    end
  end
  return e .. " " .. m
end
print(run(1500000))

--@ halfbits
-- bit operations on numbers that are integral floats (from a division)
local function run(n)
  local s, c = 0, 0.0
  for i = 1, n do
    local q = (i - i % 2) / 2
    s = s + (q & 15) + (q >> 3)
    c = c * 0.5 + q
  end
  return s .. " " .. c
end
print(run(8000000))

--@ mixedflags
-- flags that are integers in some records and floats in others
local f = {}
for i = 1, 256 do f[i] = i % 4 == 0 and i * 1.0 or i end
local function run(reps)
  local s, x, y = 0, 1.0, 0.5
  for r = 1, reps do
    for i = 1, 256 do
      s = s + (f[i] & 7)
      x = x * 0.5 + y; y = y * 0.25 + x
    end
  end
  return s .. " " .. string.format("%.6f %.6f", x, y)
end
print(run(40000))

--@ floatbits
-- three bit steps on an integral float, float sums in registers
local function run(n)
  local x, y, z, s = 1.0, 0.5, 0.25, 0
  for i = 1, n do
    local q = i * 1.0
    s = s + (q & 15) + (q ~ i) + (q | 1) % 3
    x = x * 0.5 + y; y = y * 0.25 + z; z = z * 0.5 + 0.125
  end
  return s .. " " .. string.format("%.6f %.6f %.6f", x, y, z)
end
print(run(8000000))
