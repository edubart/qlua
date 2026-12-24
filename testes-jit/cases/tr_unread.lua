-- tier 2: values that nothing reads again are not stored; what the debug
-- library names, and the functions of real frames, are
local getinfo, getlocal = debug.getinfo, debug.getlocal
local function named (lv)
  local out = {}
  for i = 1, 60 do
    local n, v = getlocal(lv + 1, i)
    if not n then break end
    if n ~= "(temporary)" then
      out[#out + 1] = n .. "=" .. (type(v) == "number" and string.format("%.14g", v) or type(v))
    end
  end
  return table.concat(out, " ")
end

-- a metamethod in an inlined function sees the function, and all variables
local fns = {}
local mm = setmetatable({}, {__add = function (_, x)
  local a, b = getinfo(2, "fl"), getinfo(3, "fl")
  print(fns[a.func], a.currentline, named(2))
  print(fns[b.func], b.currentline, named(3))
  return 1
end})
local function inner (t, i)
  local p = i * 2
  local q = p + 1
  local v = t[i]
  local w = v + q
  return w * 2 + p
end
local function outer (t, n)
  local s = 0
  for i = 1, n do
    local before = s % 11
    s = s + inner(t, i) * 2
    do local gone = before * 3; s = s + gone % 5 end
    local after = s % 13
    s = s + after
  end
  return s
end
fns[inner] = "inner"; fns[outer] = "outer"
local t = {}
for i = 1, 60 do t[i] = i end
for k = 1, 20 do outer(t, 60) end
t[31] = mm; print(outer(t, 60))
t[31] = 31; print(outer(t, 60))

-- a branch where a value is dead comes before the one that reads it
local function twoways (a, n)
  local top, sum = 0, 0
  for i = 1, n do
    local p = a[i] * 3 % 17
    if p > top then top = p else sum = sum + p end
    local x = i * 2
    local y = x        -- a copy that outlives its source
    x = top + 1
    if x % 3 == 0 then sum = sum + y else sum = sum - x end
  end
  return top, sum
end
t[31] = 31
for k = 1, 20 do twoways(t, 60) end
print(twoways(t, 60))

-- more floats than registers: those in memory go to arrays by their type
local function many (a, n)
  local x1, x2, x3, x4, x5 = 0.5, 1.5, 2.5, 3.5, 4.5
  for i = 1, n - 4 do
    local p, q, r, s = a[i], a[i + 1], a[i + 2], a[i + 3]
    a[i], a[i + 1], a[i + 2], a[i + 3] =
      p + x1 * q, q - x2 * r, r + x3 * s, (s - x4 * p) * x5
    x1 = x1 * 0.5 + 0.1; x2 = x2 * 0.25; x3 = x3 * 0.125 + x1
    x4 = x4 * 0.5 - x2; x5 = x5 * 0.5 + 0.01
  end
  return x1 + x2 + x3 + x4 + x5
end
for k = 1, 20 do
  local a = {}
  for i = 1, 40 do a[i] = i + 0.25 end
  local z = many(a, 40)
  if k % 5 == 0 then
    print(string.format("%.14g", z))
    for i = 1, 40, 7 do io.write(string.format("%.14g ", a[i])) end
    print()
  end
  if k == 15 then          -- the array gets integers, then no room
    a[7] = 3; many(a, 40)
    local b = {1.5, 2.5, 3.5, 4.5, 5.5}
    b[8] = 1.5; b[6] = 0.5; b[7] = 9.5
    print(string.format("%.14g %.14g", many(b, 8), b[4]))
  end
end

-- without debug information no one knows which variables are active: all are
-- stored
local all = setmetatable({}, {__add = function ()
  local out = {}
  for i = 1, 60 do
    local n, v = getlocal(2, i)
    if not n then break end
    out[#out + 1] = type(v) == "number" and string.format("%.14g", v) or type(v)
  end
  print(table.concat(out, " "))
  return 1
end})
local function active (t, n)
  local s = 0
  for i = 1, n do
    local a = i * 3
    local b = a + 0.5
    local c = b * 2 - a
    if c % 2 == 1 then s = s + 1 end
    s = s % 100 + t[i]
  end
  return s
end
active = load(string.dump(active, true))
for i = 1, 60 do t[i] = i end
for k = 1, 20 do active(t, 60) end
t[40] = all; print(active(t, 60))
