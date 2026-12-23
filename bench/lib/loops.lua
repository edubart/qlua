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

-- Types that change while the program runs, or differ from call to call: a
-- check fails and another version of the region goes on

--@ accfield
-- a field that starts as an integer and becomes a float in the loop
local function mk() return { v = 0, k = 1 } end
local function go(o, n) for i = 1, n do o.v = o.v + o.k if i == 500 then o.k = 0.5 end end return o.v end
local t = 0
for r = 1, 20000 do t = t + go(mk(), 1000) end
print(t)

--@ altcall
-- a function called with integers and floats in turn
local function poly(x, n) local s = x for i = 1, n do s = s * 3 - x + i if s > 100000 then s = s - 100000 end end return s end
local t = 0
for r = 1, 300000 do t = t + poly(r % 7, 40) % 1000 + poly(r % 5 + 0.5, 40) % 1000 end
print(string.format("%.3f", t))

--@ altcallee
-- the function called in the loop changes, and what it returns
local function f1(x) return x + 1 end
local function f2(x) return x * 0.5 end
local function run(f, n) local s = 0 for i = 1, n do s = s + f(i) end return s end
local t = 0
for r = 1, 30000 do t = t + run(r % 2 == 0 and f1 or f2, 300) end
print(t)

--@ callkinds
-- one numeric function, several arrays; which of them hold integers and
-- which hold floats differs from call to call
local N = 200
local function mk(f) local t = {} for i = 1, N do t[i] = f and (i % 17) * 0.25 or i % 17 end return t end
local I, F = {}, {}
for k = 1, 5 do I[k], F[k] = mk(false), mk(true) end
local function mix(a, b, c, d, e, n)
  local s, t = 0.0, 0.0
  for i = 1, n do
    s = s + a[i] * b[i] - c[i] * 0.5
    t = t + d[i] * e[i] + a[i] * 0.25 - b[i] * c[i]
  end
  return s + t
end
local r, x = 0.0, 12345
for k = 1, 60000 do
  x = (x * 1103515245 + 12345) % 2147483648
  local m = (x // 65536) % 8                    -- mostly floats, one or two not
  local a = m == 0 and I[1] or F[1]
  local b = m == 1 and I[2] or F[2]
  local c = m == 2 and I[3] or F[3]
  local d = m == 3 and I[4] or F[4]
  local e = m == 4 and I[5] or F[5]
  r = r + mix(a, b, c, d, e, N) * 1e-3
end
print(string.format("%.6f", r))

--@ fewafter
-- as 'oneafter', but only three of the arrays change (and are read twice)
local N = 300
local A = {}
for k = 1, 8 do A[k] = {} for i = 1, N do A[k][i] = (i * k) % 11 + (k > 3 and 0.5 or 0) end end
A[1][1] = 3; for k = 1, 3 do for i = 1, N do A[k][i] = (i * k) % 11 end end
local function run(a, b, c, d, e, f, g, h, n)
  local s, t = 0.0, 0.0
  for i = 1, n do
    local x, y = a[i] * 0.5 + b[i] * 0.25, c[i] * 0.125 - d[i] * 0.5
    local z, w = e[i] * 0.75 - f[i] * 0.5, g[i] * 0.25 + h[i] * 0.375
    s = s + x * y - z * w
    t = t + x * z + y * w
  end
  return s - t
end
local t = 0.0
for r = 1, 60000 do
  if r % 6 == 0 and r <= 18 then
    local v = A[r // 6]
    for i = 1, N do v[i] = v[i] + 0.125 end
  end
  t = t + run(A[1], A[2], A[3], A[4], A[5], A[6], A[7], A[8], N) * 1e-6
end
print(string.format("%.6f", t))

--@ fieldsafter
-- objects whose fields change from integer to float one after the other
local O = {}
for i = 1, 100 do O[i] = {a = i % 7, b = i % 5, c = i % 3, d = 1, e = 2, g = 3} end
local names = {"a", "b", "c", "d", "e", "g"}
local function run(O, n)
  local s = 0.0
  for i = 1, n do
    local o = O[i]
    local x = o.a * 0.5 + o.b * 0.25
    local y = o.c * 0.125 - o.d * 0.5
    local z = o.e * 0.75 + o.g * 0.5
    s = s + x * y + y * z - x * z
    s = s * 0.999
  end
  return s
end
local t = 0.0
for r = 1, 150000 do
  if r % 300 == 0 and r <= 1800 then
    local k = names[r // 300]
    for i = 1, 100 do O[i][k] = O[i][k] + 0.25 end
  end
  t = t + run(O, 100) * 1e-3
end
print(string.format("%.6f", t))

--@ matmix
-- matrix kernels on rows: some rows are integers, some floats (coefficients
-- that happen to be whole), in several nested loops
local function mat(n, f) local m = {} for i = 1, n do local r = {} m[i] = r for j = 1, n do r[j] = f(i, j) end end return m end
local n = 40
local A = mat(n, function (i, j) return i == j and 4 or (i + j) % 3 == 0 and 0.5 or 0 end)
local L = mat(n, function (i, j) return i == j and 1 or 0 end)
local function lu(A, L, U, n)
  for i = 1, n do for j = 1, n do U[i][j] = A[i][j] end end
  for k = 1, n do
    local Uk = U[k]
    for i = k + 1, n do
      local Ui, Li = U[i], L[i]
      local f = Ui[k] / Uk[k]
      Li[k] = f
      for j = k, n do Ui[j] = Ui[j] - f * Uk[j] end
    end
  end
end
local function solve(L, U, b, x, y, n)
  for i = 1, n do
    local s, Li = b[i], L[i]
    for j = 1, i - 1 do s = s - Li[j] * y[j] end
    y[i] = s
  end
  for i = n, 1, -1 do
    local s, Ui = y[i], U[i]
    for j = i + 1, n do s = s - Ui[j] * x[j] end
    x[i] = s / Ui[i]
  end
  local r = 0
  for i = 1, n do r = r + x[i] * b[i] end
  return r
end
local U = mat(n, function () return 0 end)
local b, x, y = {}, {}, {}
for i = 1, n do b[i], x[i], y[i] = i, 0, 0 end
local t = 0
for r = 1, 1200 do lu(A, L, U, n) for q = 1, 8 do b[q] = (r + q) % 5 t = t + solve(L, U, b, x, y, n) end end
print(string.format("%.6f", t))

--@ midfloat
-- integer accumulator that turns to a float in mid-loop, array that changes half way
local a = {}
for i = 1, 2000 do a[i] = (i <= 1000) and i or i + 0.5 end
local function sum(a, n) local s = 0 for i = 1, n do s = s + a[i] * 2 - 1 end return s end
local t = 0
for r = 1, 12000 do t = t + sum(a, 2000) end
print(t)

--@ mixedarr
-- items of both kinds, at random, and a rare nil
local a, x = {}, 7
for i = 1, 3000 do x = (x * 1103515245 + 12345) % 2147483648; a[i] = (x // 65536) % 2 == 0 and i or i * 0.25 end
local function f(a, n) local s, m = 0.0, 0 for i = 1, n do local v = a[i] if v > m then m = v end s = s + v * 0.5 end return s, m end
local t = 0
for r = 1, 8000 do local s, m = f(a, 3000) t = t + s + m end
print(t)

--@ oneafter
-- a loop over many arrays; one after the other they change from integers to
-- floats, for good
local N = 300
local A = {}
for k = 1, 8 do A[k] = {} for i = 1, N do A[k][i] = (i * k) % 11 end end
local function run(a, b, c, d, e, f, g, h, n)
  local s, t = 0.0, 0.0
  for i = 1, n do
    local x, y = a[i] * 0.5 + b[i] * 0.25, c[i] * 0.125 - d[i] * 0.5
    local z, w = e[i] * 0.75 - f[i] * 0.5, g[i] * 0.25 + h[i] * 0.375
    s = s + x * y - z * w
    t = t + x * z + y * w
  end
  return s - t
end
local t = 0.0
for r = 1, 60000 do
  if r % 150 == 0 and r <= 1200 then
    local v = A[r // 150]
    for i = 1, N do v[i] = v[i] + 0.125 end
  end
  t = t + run(A[1], A[2], A[3], A[4], A[5], A[6], A[7], A[8], N) * 1e-6
end
print(string.format("%.6f", t))

--@ onemixed
-- one of many arrays has items of both kinds; the rest change once for good
local N = 300
local a, b, c, d, e, g = {}, {}, {}, {}, {}, {}
for i = 1, N do a[i], b[i], c[i], d[i], e[i], g[i] = i, 1, 2, 3, 4, i % 3 == 0 and i or i + 0.5 end
local function run(n)
  local s = 0.0
  for i = 1, n do
    local x = a[i] * b[i] + c[i] * d[i] - e[i]
    s = s + x * g[i] * 1e-3
    x = x * b[i] - c[i] * 0.5 + d[i] * e[i]
    s = s - x * 1e-3
  end
  return s
end
local t = 0.0
local arrs = {a, b, c, d, e}
for r = 1, 50000 do
  if r % 20 == 0 and r <= 100 then local v = arrs[r // 20] for i = 1, N do v[i] = v[i] + 0.125 end end
  t = t + run(N)
end
print(string.format("%.6f", t))

--@ phases
-- a kernel whose input type changes for good after a while
local function dot(a, b, n) local s = 0 for i = 1, n do s = s + a[i] * b[i] end return s end
local a, b, c = {}, {}, {}
for i = 1, 300 do a[i], b[i], c[i] = i, 301 - i, i / 3 end
local t = 0
for r = 1, 60000 do t = t + dot(a, b, 300) % 7 end
for r = 1, 100000 do t = t + dot(a, c, 300) % 7 end
print(string.format("%.3f", t))

--@ zerofields
-- records whose fields start as integers, become floats at different times
local B = {}
for i = 1, 24 do B[i] = {x = i, y = 0, z = 0, vx = 0, vy = 0, vz = 0, m = 1, e = 0} end
local function advance(b, n, dt)
  for i = 1, n do
    local o = b[i]
    local x, y, z, vx, vy, vz, m = o.x, o.y, o.z, o.vx, o.vy, o.vz, o.m
    local r = x * x + y * y + z * z + 1
    local f = m * dt
    vx = vx - x * f + y * f
    vy = vy - y * f + z * f
    vz = vz - z * f + x * f
    o.e = o.e + vx * vx + vy * vy + vz * vz - r
    o.vx = vx; o.vy = vy; o.vz = vz
    o.x = x + vx * dt; o.y = y + vy * dt; o.z = z + vz * dt
    if o.e > 1000 or o.e < -1000 then o.e = o.e * 0 end
  end
end
for r = 1, 8 do advance(B, 24, 0) end
for r = 1, 200 do advance(B, 12, 0.001) end
for r = 1, 200000 do advance(B, 24, 0.001) end
print(string.format("%.6f %.6f %.6f", B[1].x, B[7].vy, B[24].z))

--@ zeroinit
-- arrays that start as integer zeros and become floats one after the other
-- (a relaxation with several fields per cell)
local N = 400
local u, v, p, q, w, z = {}, {}, {}, {}, {}, {}
for i = 1, N do u[i], v[i], p[i], q[i], w[i], z[i] = 0, 0, 0, 0, 0, 0 end
local function step(n, dt)
  for i = 2, n - 1 do
    local a = u[i - 1] + u[i + 1] - 2 * u[i]
    local b = v[i - 1] + v[i + 1] - 2 * v[i]
    p[i] = p[i] + a * dt - w[i] * 0.01
    q[i] = q[i] + b * dt - z[i] * 0.01
    w[i] = w[i] + (p[i] - w[i]) * dt
    z[i] = z[i] + (q[i] - z[i]) * dt
  end
  for i = 2, n - 1 do
    u[i] = u[i] + p[i] * dt + z[i] * 0.001
    v[i] = v[i] + q[i] * dt + w[i] * 0.001
  end
end
for i = 1, 60 do step(N, 1) end
u[N // 2] = 100
for i = 1, 60 do step(N, 1 / 8) end
v[N // 3] = 50.5
for r = 1, 20000 do step(N, 0.05) end
print(string.format("%.6f %.6f %.6f", u[100], v[200], p[150]))

-- Small functions called in a loop, and what a removal of 2026-12-22 nearly cost

--@ upscale
-- a small function with constants in upvalues, called in a sum
local scale, off = 0.5, 3
local function conv(x) return x * scale + off end
local function run(n) local s = 0.0 for i = 1, n do s = s + conv(i) * 0.5 end return s end
print(run(20000000))

--@ twolevel
-- small functions that call small functions
local function sq(x) return x * x end
local function dist2(x, y) return sq(x) + sq(y) end
local function run(n) local s = 0.0 for i = 1, n do s = s * 0.5 + dist2(i % 7 * 0.5, i % 5 * 0.25) end return s end
print(run(10000000))

--@ twofun
-- two local functions called in turn, one loop with a table built in it
local function sq(x) return x * x end
local function lerp(a, b, t) return a + (b - a) * t end
local function run(n) local s, t = 0.0, 0
  for i = 1, n do s = lerp(s, sq(i % 10), 0.25); t = t + sq(i & 7) end return s + t end
local function rows(n) local s = 0.0
  for i = 1, n do local r = {i} for k = 1, 6 do s = s + sq(k) * 0.5 end s = s + r[1] end return s end
print(run(10000000) .. " " .. rows(300000))

--@ seen
-- a set of integers that are far apart: new keys go to the hash part
local function run(reps)
  local s = 0
  for r = 1, reps do
    local seen = {}
    for i = 1, 2000 do
      local k = (i * 7919) % 10007 * 3
      if not seen[k] then seen[k] = i; s = s + 1 end
    end
  end
  return s
end
print(run(1500))

--@ hist
-- counts by word beside sums
local W = {} for i = 1, 200 do W[i] = "w" .. i % 17 end
local function run(reps) local c, s, t = {}, 0.0, 0
  for i = 0, 16 do c["w" .. i] = 0 end
  for r = 1, reps do for i = 1, 200 do local w = W[i] c[w] = c[w] + 1 s = s + i * 0.5 t = t + i % 7 end end
  return c.w3 .. " " .. s .. " " .. t end
print(run(30000))

--@ link
-- objects stored in objects beside sums
local P = {} for i = 1, 100 do P[i] = {next = false, best = false, w = i * 0.5} end
local function run(reps) local s, n = 0.0, 0
  for r = 1, reps do local prev = P[100]
    for i = 1, 100 do local p = P[i] s = s + p.w; n = n + i; prev.next = p; p.best = prev.best; prev = p end end
  return s + n end
print(run(100000))

--@ nested
-- an accumulator that starts as 0 and sums floats across nested loops
local g = {} for i = 1, 40 do g[i] = {} for j = 1, 8 do g[i][j] = i * 0.5 + j end end
local function run(reps) local tot = 0
  for r = 1, reps do local s = 0
    for i = 1, 40 do local m = 0 for j = 1, 8 do m = m + g[i][j] end s = s + m * 0.125 if s > 1000 then s = 0 end end
    tot = tot + s end return tot end
print(run(40000))
