-- The checks of the value compiler (t2.val.*): each function gets hot with good
-- data and then meets what one check is for (first and last at threshold 64: at 0 the
-- first table that has other bytes there ends the region)
local function hot (name, f, good, ...)
  for _ = 1, 100 do f(table.unpack(good)) end
  local r = table.pack(pcall(f, ...))
  print(name, table.unpack(r, 1, r.n))
end
local function ints (n) local t = {} for i = 1, n do t[i] = i end return t end
local function sum (t, a, b) local s = 0 for i = a, b do s = s + t[i] end return s end
local function sum2 (t, a, b) local s = 0 for i = a, b do s = s + t[i] end return s end
local function sum3 (t, a, b) local s = 0 for i = a, b do s = s + t[i] end return s end
local function down (t, a, b) local s = 0 for i = a, b, -1 do s = s + t[i] end return s end
local function item (t, k) local s = 0 for _ = 1, 9 do s = s + t[k] end return s end
local function item2 (t, k) local s = 0 for _ = 1, 9 do s = s + t[k] end return s end

do  -- t2.val.tags, t2.val.tail: a float in the middle, or at the end
  local t, u = ints(28), ints(28)
  t[5] = 0.5; u[26] = 0.25
  hot("tags", sum, {ints(28), 1, 28}, t, 1, 28)
  hot("tail", sum2, {ints(28), 1, 28}, u, 1, 28)
  t = ints(28); t[7] = 0.5
  hot("tag", item, {ints(28), 7}, t, 7)
end

-- t2.val.bound: behind the array lie bytes that look like the tags of
-- integers, from strings that are freed; so the size alone tells it
local three, kept = string.char(3), {}
local function eleven ()  -- (11 items and their tags are 103 bytes of 112)
  collectgarbage(); collectgarbage("stop")
  for i = 1, 400 do kept[i] = three:rep(70) .. i .. three:rep(14) end
  for i = 1, 400, 2 do kept[i] = false end  -- (the others keep the pages)
  collectgarbage(); collectgarbage("stop")
  local ts = {}
  for i = 1, 100 do ts[i] = {1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11} end
  return ts
end
local function each (name, f, good, ...)
  for _ = 1, 100 do f(ints(28), table.unpack(good)) end
  local r = {}
  for i, t in ipairs(eleven()) do
    local ok, e = pcall(f, t, ...)
    r[tostring(ok) .. " " .. tostring(e)] = true
  end
  for k in pairs(r) do print(name, k) end
  collectgarbage("restart")
end
each("bound", item2, {7}, 13)

do  -- t2.val.first, last: an array of 15 floats at the place of one of 16, whose last
    -- tag is still there
  local function up (a, n) local s = 0.0 for i = 1, n do s = s + a[i] end return s end
  local function down (a, n) local s = 0.0 for i = n, 8, -1 do s = s + a[i] end return s end
  local function new15 ()
    for _ = 1, 9 do
      local t = {.5, .5, .5, .5, .5, .5, .5, .5, .5, .5, .5, .5, .5, .5, .5, .5}
      t[1] = t[2]
    end
    collectgarbage()
    return {.5, .5, .5, .5, .5, .5, .5, .5, .5, .5, .5, .5, .5, .5, .5}
  end
  for _, f in ipairs{up, down} do
    for _ = 1, 100 do f(new15(), 15) end
    for _ = 1, 5 do print("end", pcall(f, new15(), 16)) end
  end
end

do  -- t2.val.count: 2^63 turns, the first and the last of them at good items
  local function f (t, k, n)
    local s = 0
    for _ = 1, n do
      for i = -0x7fffffffffffffff - 1, 0x7fffffffffffffff, 2 do
        s = s + t[k + i]
      end
    end
    return s
  end
  for _ = 1, 70 do pcall(f, ints(11), math.mininteger + 5, 1) end
  print("count", pcall(f, ints(11), math.mininteger + 5, 1))
end

do  -- t2.val.is, ise: a function, a string and nil in slots, or something else
  local function g (x, n)
    local s = 0
    for i = 1, n do if x == nil then s = s + 1 end end
    return s
  end
  hot("is", g, {hot, 9}, nil, 9)
  local function f (x, y, z, n)
    local s = 0
    for i = 1, n do
      if x == nil then s = s + 1 end
      if y == nil then s = s + 10 end
      if z then s = s + 100 end
    end
    return s
  end
  for _ = 1, 100 do f(hot, "a", nil, 9) end
  print("ise", f(nil, "a", nil, 9), f(hot, nil, nil, 9), f(hot, "a", 0, 9), f(print, "b", false, 9))
end
do  -- the divisor, the step and '__len', which have checks of their own
  local function div (a, b) local s = 0 for i = 1, 9 do s = s + (a + i) // b + (a - i) % b end return s end
  local function step (n, st) local s = 0 for i = n, 1, st do s = s + i end return s end
  local function len (t) local s = 0 for i = 1, 9 do s = s + #t end return s end
  hot("div 0", div, {7, 2}, 7, 0)
  hot("div -1", div, {7, 2}, math.mininteger, -1)
  hot("step", step, {9, -1}, 9, -2)
  hot("len", len, {{1, 2}}, setmetatable({1, 2}, {__len = function () return 5 end}))
end
do  -- t2.val.middle: a goto into the middle of a loop
  local function f (t, n, m)
    local s, k, x = 0, 0, 0
    for i = 1, n do
      local z = i + m
      k = 0
      if i % 3 == 0 then goto mid end
      ::head::
      s = s + 1
      ::mid::
      x = z * 7 + 3; s = s + x + t[z]; k = k + 1
      if k < 5 then goto head end
    end
    return s, x
  end
  hot("middle", f, {ints(60), 30, 5}, ints(60), 31, 6)
end
do  -- t2.val.key: a field of a table with too many for a layout number; in the
    -- other one another key is at its place
  local function big (c, x)
    local t = {}
    for i = 1, 255 do t[c .. i] = i + 0.5 end
    t[x] = 1.5
    return t
  end
  local function f (o, n)
    local s = 0
    for i = 1, n do s = s + (o.x or 7) end
    return s
  end
  hot("key", f, {big("a", "x"), 30}, big("b", "y"), 31)
end

-- loops that do not reach all items that their limits promise: each is checked when
-- the loop gets there; and one that then is not there
do
  local function f(a, n, m)
    local s = 0
    for k = 1, n do
      if k < m then s = s + a[m - k] * k else s = s + 1 end
    end
    return s
  end
  local a = {}
  for i = 1, 30 do a[i] = i * 0.5 end
  for m = 1, 60 do f(a, 40, m % 30) end
  print(f(a, 40, 31), f(a, 40, 3), f(a, 0, 3))
  print(pcall(f, a, 40, 40))
  a[7] = 7; print(f(a, 40, 31))
  a[8] = "8"; print(f(a, 40, 31))
end
