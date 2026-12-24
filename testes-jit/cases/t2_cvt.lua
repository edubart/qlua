-- sums that start as an integer and go on as floats: the loop has a copy for
-- each type
-- decide: entries 1903; deopts 123;
local function show(...)
  local t = table.pack(...)
  for i = 1, t.n do t[i] = tostring(t[i]) .. ":" .. tostring(math.type(t[i])) end
  print(table.concat(t, " "))
end

local xs = {}
for i = 1, 200 do xs[i] = (i * 37 % 100) / 8 end

-- some turns add nothing; what no turn changed stays an integer
local function some(xs, lim, a, b)
  local out
  for k = 1, 3 do
    local s, t, top = a, b, a
    for i = 1, #xs do
      local x = xs[i]
      if x > lim then s, t = s + x, t - x * 0.5 end
      if x > top then top = x end
      if i == 150 and k == 3 then out = s end   -- the slot is read as it is
    end
    if k == 3 then return s, t, top, out, s // 1, -s end
  end
end
for r = 1, 40 do
  for _, lim in ipairs{3.5, 9.0, 1000.0} do
    local a, b, c, d, e, f = some(xs, lim, 0, 0)
    if r % 13 == 0 then show(lim, a, b, c, d, e, f) end
  end
end
show(some(xs, 1000.0, 7, -3))
show(some(xs, 5.0, 2^53 // 1 | 0, 3))      -- the largest that is converted
show(some(xs, 1000.0, (1 << 53) + 1, 3))   -- compares as an integer would
show(some(xs, 1000.0, -(1 << 53) - 1, math.mininteger))
show(some(xs, 1000.0, math.maxinteger, 0))
show(some({1.0, 2.0^53, 2.0^53}, 0.5, (1 << 53) + 1, 0))

-- arguments: what is no integer or float, or too large, comes when the code
-- expects numbers.  (New functions each time, for one failure is remembered)
local big, up = {1.0, 2.0^53, 2.0^53, 2.0^53}, {}
for i = 1, 100 do up[i] = i / 2 end
for _, v in ipairs{(1 << 53) + 1, "1", false, 1 << 53, 3} do
  local add = load[[return function (s, xs, lim)
    for i = 1, #xs do
      local x = xs[i]
      if x > lim then s = s + x end
    end
    return s end]]()
  local count = load[[return function (s, xs, lim)
    local n = 0
    for i = 1, #xs do
      local x = xs[i]
      if x > lim then s = s + x end
      if x == s then n = n + 1 end
    end
    return s, n end]]()
  for r = 1, 60 do
    add(r % 2 == 0 and 0 or 0.5, up, 4.0)  -- (not inlined)
    count(r % 2 == 0 and 2 or 2.5, up, 4.0)
  end
  show(pcall(add, v or nil, up, 4.0))
  show(pcall(count, v, big, 2.0^60))
  show(pcall(count, v or 2, up, 4.0))
end

-- around a loop inside, and a compare that decides
local function nested(n, z)
  local sum, low = z, z
  for i = 1, n do
    local w = z
    for j = 1, i % 4 do w = w + j * 0.25; if w > 1 then break end end
    sum = sum + w * 0.5
    if w < low then low = w elseif w == low then sum = sum + 0.125 end
  end
  return sum, low
end
for r = 1, 60 do
  local s, l = nested(r, r % 2)
  if r % 20 == 0 then show(s, l) end
end

-- no number after all
local function odd(t, n)
  local s = 0
  for i = 1, n do
    local v = t[i % #t + 1]
    if v then s = s + v * 0.5 else s = nil end
    if s == nil then s = 0 end
  end
  return s
end
for r = 1, 30 do odd({1.5, 2.5, 3.0}, 50) end
show(odd({1.5, false, 3.0}, 50), odd({1.5, 2.5, false}, 51))

-- values that both ways give: copies, results and other kinds of uses
local function both(n)
  local acc, last = {}, 0
  for i = 1, n do
    local s = 0
    if i % 3 ~= 0 then s = s + i * 0.5 end
    local c = s
    s = s * 2.0
    acc[#acc + 1] = c
    last = last + c * 1.0
    if i % 7 == 0 then acc[#acc + 1] = -c; acc[#acc + 1] = c .. "" end
  end
  return last, acc
end
for r = 1, 30 do both(40) end
local l, acc = both(43)
show(l, table.unpack(acc))

-- an integer item and a sum that is still one give an integer: neither is
-- converted because of the other
do
  local function both(a, n, lim)
    local s, i = 0, 1
    while i <= n do
      a[1] = a[1] + s
      if a[2] > lim then s = s + a[2] end
      i = i + 1
    end
    return s
  end
  for _, c in ipairs{  -- (two items, turns, limit)
      {1.5, 1.5, 2, 1000}, {2.5, 2.5, 4, 1000}, {3.5, 3, 2, 1000}, {4, 4, 2, 0},
      {5, 5.5, 1, 0}, {6, 6.5, 4, 0}, {7.5, 7, 4, 0}, {8.5, 8.5, 3, 0},
      {9.5, 9, 2, 1000}, {10.5, 10.5, 1, 0}, {11, 11.5, 3, 1000}, {12.5, 12.5, 1, 1000},
      {13, 13, 4, 1000}, {14, 14.5, 2, 1000}} do
    show(both(c, c[3], c[4] + 0.0), c[1])
  end
end

-- a copy of a number that is converted: an exit stores it as it was
do
  local function copied(d, o, t)
    local p, q, b = 0.5, d
    for i = 1, 3 do
      b = ((o.g % 0.5) ~= t[i] and ((o.g + p) - (3 & (p // 1))) or (q - t[2]))
      d = d / 1e10
    end
    return q, d, b
  end
  local t = {0.5, 1.5, 2.5}
  for r = 1, 60 do
    local q, d, b = copied(r, {g = r % 3 == 0 and r or r + 0.5}, t)
    if r > 55 then show(q, d, b) end
  end
end
