-- the address of an array ('ARRS', ljit_r_tr.c), what t2_arr leaves out: more
-- floats than registers, the array replaced while a coroutine waits inside of
-- the loop, items that shrink into the hash part, the ends of the range, one
-- slot that is the table of two loops, loads and stores in inlined callees
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
local N <const> = 48
local function new (k) local t = {} for i = 1, N do t[i] = i % 7 * k + 0.25 end return t end
local function bits (t, lo, hi)
  local r = {}
  for i = lo or 1, hi or N do
    r[#r + 1] = math.type(t[i]) == "float" and string.format("%016x", (string.unpack("I8", string.pack("d", t[i])))) or tostring(t[i])
  end
  return table.concat(r, " ")
end

case("pressure", function ()   -- ten floats, five integers and three tables
  local function f (t, u, w, n)
    local a, b, c, d, e, g, h = 0.5, 1.5, 2.5, 3.5, 4.5, 5.5, 6.5
    local j, k, l, m = 1, 2, 3, 4
    for i = 2, n do
      a = a * 0.5 + u[i]; b = b * 0.25 + a; c = c - b * 0.125; d = d * 0.5 + c
      e = e * 0.5 - d; g = g * 0.25 + e; h = h * 0.5 + g
      j = j + i; k = k ~ j; l = l + (k & 7); m = m + l
      t[i] = t[i - 1] * 0.5 + h * w[i]
      w[i] = t[i] * 0.25 + m
    end
    return a + b + c + d + e + g + h + j + k + l + m
  end
  local t, u, w = new(0.5), new(1.5), new(-0.25)
  return string.format("%.17g", f(t, u, w, N)) .. bits(t, 40) .. bits(w, 40)
end)

case("coroutine", function ()  -- the other side replaces the arrays
  local t, u = new(0.5), new(1.5)
  local function wait (i) if i % 16 == 0 then coroutine.yield(i) end end
  local function f (a, b, n)
    local s = 0.0
    for r = 1, 3 do
      for i = 2, n do a[i] = a[i - 1] * 0.5 + b[i]; s = s + b[i] - a[i]; if i % 16 == 0 then wait(i) end end
      for i = 2, n do a[i] = a[i - 1] * 0.5 + b[i]; s = s + b[i] - a[i] end
      wait(r * 16)
    end
    return s
  end
  local co = coroutine.wrap(f)
  local r, k = co(t, u, N), 0
  while math.type(r) == "integer" do
    k = k + 1
    local x = k % 2 == 0 and t or u
    for i = 1, 200 do x[N + i] = i * 0.5 end
    for i = 1, 200 do x[N + i] = nil end
    for i = 1, 70 do x["k" .. k .. i] = i end      -- a rehash: the array shrinks
    for _ = 1, 10 do new(1e9) end
    x[r] = 77.5; if r > 1 and r < N then x[r + 1] = 11.5 end
    collectgarbage()
    r = co()
  end
  return string.format("%.17g", r) .. bits(t, 1, 20) .. bits(u, 1, 20)
end)

case("range", function ()   -- first and last items of the array, none, one
  local r = {}
  local function f (t, lo, hi) local s = 0.0
    for i = lo, hi do s = s + t[i]; t[i] = s * 0.5; s = s + t[i] end return s end
  local function g (t, lo, hi) for i = lo, hi do t[i] = t[i - 1] * 0.5 + 1 end end
  for _, p in ipairs{{1, N}, {1, 1}, {N, N}, {2, 1}, {N, 1}, {1, 8}, {1, 9}, {N - 8, N}, {N - 7, N}} do
    local t = table.pack(table.unpack(new(0.5))); t.n = nil
    r[#r + 1] = string.format("%.17g", f(t, p[1], p[2])) .. bits(t, 1, 3) .. bits(t, N - 2)
    t = table.pack(table.unpack(new(0.5))); t[0] = 0.75
    g(t, p[1], p[2]); r[#r + 1] = bits(t, 1, 3) .. bits(t, N - 2) .. tostring(t[N + 1])
  end
  for _, p in ipairs{{1, N + 1}, {0, N}} do
    local t = new(0.5); r[#r + 1] = tostring((pcall(f, t, p[1], p[2]))) .. bits(t)
    t = new(0.5); r[#r + 1] = tostring((pcall(g, t, p[1], p[2]))) .. bits(t)
  end
  return table.concat(r, "\n")
end)

case("two loops", function ()  -- of one slot, one after the other and in turn
  local function f (m, n)
    local t = m[1]
    for r = 1, 6 do
      for i = 2, n do t[i] = t[i - 1] * 0.5 + 1 end
      if r % 2 == 0 then t = m[r % 3 + 1] end
      for i = 2, n do t[i] = t[i - 1] * 0.25 + 2 end
      for i = 1, n - 1 do t[i + 1] = t[i] * 0.5 + 3 end
      t = m[r % 3 + 1]
      for i = 2, r - 2 do t[i] = t[i - 1] * 0.5 - 1 end
    end
  end
  local m = {new(0.5), new(1.5), new(2.5)}
  f(m, N)
  return bits(m[1], 1, 9) .. bits(m[2], 1, 9) .. bits(m[3], 40)
end)

case("inlined", function ()   -- the store and the load in callees
  local function set (p, k, v) p[k] = v end
  local function prev (p, k) return p[k - 1] end
  local function f (t, u, n)
    for i = 2, n do set(t, i, prev(t, i) * 0.5 + u[i]); set(u, i, t[i - 1]) end
    for i = 2, n do t[i] = prev(t, i) * 0.5 + 1; if i % 3 == 0 then set(u, i, 0.5) end end
    for i = 2, n do set(t, i, t[i - 1] * 0.5 + 1); t, u = u, t end
  end
  local t, u = new(0.5), new(1.5)
  f(t, u, N); f(t, t, N)
  return bits(t) .. bits(u)
end)
