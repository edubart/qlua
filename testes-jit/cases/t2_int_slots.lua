-- tier 2: shifts by constants (all that the bytecode has, -128 to 128), and
-- integers without a register: a loop whose count, or count and index, stay in
-- their slots, and results stored without their tag, where the slot has an
-- integer already, and with it, where it had a float
local mi, ma = math.mininteger, math.maxinteger
local function show(...)
  local t = table.pack(...)
  for i = 1, t.n do
    t[i] = (math.type(t[i]) or "") .. ":" .. tostring(t[i])
  end
  print(table.concat(t, " "))
end

-- shifts: in registers, with a float operand, and with the result in a slot
for _, k in ipairs {0, 1, 7, 31, 32, 62, 63, 64, 65, 100, 127, 128} do
  local f = load(string.gsub([[
    local n, x, y, a, b, c, d, e, g = ...
    local s, u, v, w = 0, 0, 0, 0
    for i = 1, n do
      s = s ~ (x >> K); u = u + (x << K); v = v ~ (y >> K) ~ (y << K)
      a = a + (b >> K); b = b ~ (c << K); c = c + d; d = d ~ e; e = e + g
      g = (g << K) ~ i; w = w + (i >> K)
    end
    return s, u, v, w, a, b, c, d, e, g]], "K", k))
  for _, x in ipairs {1, -1, mi, ma, 0x123456789abcdef} do
    show(k, f(41, x, 4096.0, 1, 2, 3, 4, 5, x))
  end
end

-- more integers than registers around loops of every shape; what is used
-- least (the count, then the index) is in its slot
local function loop(lo, hi, st, a, b, c, d, e, f)
  local n, last = 0, "none"
  for i = lo, hi, st do
    a = a + b; b = b ~ c; c = c + d; d = d ~ e; e = e + f; f = f ~ a
    a = a ~ e; b = b + f; c = c ~ a; d = d + b; e = e ~ c; f = f + d
    n = n + 1
    if n % 8 == 0 then last = i end
  end
  return n, last, a, b, c, d, e, f
end
local function count(lo, hi, st, a, b, c, d, e, f)  -- (no use of the index)
  local n = 0
  for _ = lo, hi, st do
    a = a + b; b = b ~ c; c = c + d; d = d ~ e; e = e + f; f = f ~ a
    a = a ~ e; b = b + f; c = c ~ a; d = d + b; e = e ~ c; f = f + d
    n = n + 1
  end
  return n, a, b, c, d, e, f
end
local ranges = {{1, 40, 1}, {1, 0, 1}, {1, 1, 1}, {1, 2, 1}, {40, 1, -3}, {5, 100, 7},
  {ma - 20, ma, 1}, {ma - 20, ma, 3}, {mi + 20, mi, -1}, {mi, ma, ma // 8},
  {ma, mi, mi // 9}, {1.0, 20.0, 1.0}, {3, 20.5, 1}, {0, 2^53, 1 << 49}}
for r = 1, 3 do
  for _, t in ipairs(ranges) do
    local x, y, z = t[1], t[2], t[3]
    show(loop(x, y, z, 1, 2, 3, 4, 5, 6))
    show(count(x, y, z, 1, 2, 3, 4, 5, 6))
  end
end

-- the same loops inside another one, left early, or entered with a count of 0
local function nest(n, a, b, c, d, e, f)
  local out = {}
  for i = 0, n do
    for j = 1, i % 4 do
      a = a + b; b = b ~ c; c = c + d; d = d ~ e; e = e + f; f = f ~ a
      a = a ~ e; b = b + f; c = c ~ a; d = d + j; e = e ~ c; f = f + d
      if a & 15 == 7 then out[#out + 1] = i * 10 + j; break end
    end
  end
  return #out, table.concat(out, " "), a, b, c, d, e, f
end
for i = 1, 4 do show(nest(60 + i, i, 2, 3, 4, 5, 6)) end

-- 't' has a float, then an integer, while no register is free: the slot needs
-- the new tag, for all that looks at it (the table store, the call)
local seen = {}
local function tags(n, a, b, c, d, e, f)
  local x, t = 0.5, 0
  for i = 1, n do
    a = a + b; b = b ~ c; c = c + d; d = d ~ e; e = e + f; f = f ~ a
    a = a ~ e; b = b + f; c = c ~ a; d = d + b; e = e ~ c; f = f + d
    t = x * i; x = x + t
    seen[1] = t
    t = i ~ 5
    seen[2] = t
    t = i + 7
    seen[3] = t
    if i % 16 == 0 then show(i, seen[1], seen[2], seen[3], t) end
  end
  return t, x, a, b, c, d, e, f
end
for i = 1, 3 do show(tags(48, i, 2, 3, 4, 5, 6)) end
