local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
-- objects that a loop makes and that are tables only where they leave it
-- (ljit_v_obj.c; points t2.obj.*)
case("carried", function (it)
  local a = {x = 0.0, y = 0}
  for i = 1, 20 + (it & 3) do a = {x = a.x + i * 0.5, y = a.y + i} end
  return a.x, a.y
end)
case("fields swapped", function (it)
  local a = {x = 1, y = 2}
  for i = 1, 20 + (it & 3) do a = {x = a.y + 1, y = a.x} end
  return a.x, a.y
end)
case("two swapped", function (it)
  local a, b = {x = 1, y = 2}, {x = 3, y = 4}
  for i = 1, 20 + (it & 3) do a, b = b, a; a.x = a.x + i end
  return a.x, a.y, b.x, b.y, a == b
end)
case("in both ways", function (it)
  local a = {x = 0, y = 0}
  for i = 1, 20 + (it & 3) do
    if i % 3 == 0 then a = {x = a.y, y = a.x + 1} else a = {x = a.x + 1, y = a.y} end
  end
  return a.x, a.y
end)
case("one in another", function (it)
  local a, s = {x = 0, y = {x = 1, y = 2}}, 0
  for i = 1, 20 + (it & 3) do
    a = {x = a.x + a.y.x, y = {x = i, y = a.y.x}}
    s = s + a.y.y
  end
  return a.x, a.y.x, a.y.y, s
end)
-- t2.obj.cycle: one that would have itself in a field
do
  local function f (n)
    local a, b
    for i = 1, n do
      a, b = {x = i, y = 0}, {x = 2, y = i}
      a.y = b; b.x = a
    end
    return a, b
  end
  for i = 1, 30 do
    local _, a, b = pcall(f, 20)
    if i % 10 == 0 then print("cycle", a.y == b, b.x == a, a.x, b.y) end
  end
end
-- t2.obj.shared: at the end of a turn two variables have the same one
case("shared", function (it)
  local a, b = {x = 1, y = 2}, {x = 3, y = 4}
  for i = 1, 20 + (it & 3) do
    a.x = a.x + 1; b.x = b.x + 10
    b = {x = (a.x + b.x) % 1000, y = i}; a = b
  end
  return a.x, b.x, a.y, a == b
end)
-- t2.obj.open: two variables have the same one before the loop, which gives one
-- of them another
case("shared before", function (it)
  local a = {x = 1, y = 2}
  local b = a
  for i = 1, 20 + (it & 3) do
    a.x = a.x + 1; b.y = b.y + a.x
    if i == 15 then a = {x = 5, y = i} end
  end
  return a.x, a.y, b.x, b.y, a == b
end)
-- t2.obj.meet: ways meet where two variables have one object, or two
case("shared in a way", function (it)
  local s = 0
  for i = 1, 20 + (it & 3) do
    local a, b = {x = i, y = 1}, {x = 2, y = i}
    if i % 2 == 0 then a = b end
    a.x = a.x + 5
    s = s + b.x * a.y
  end
  return s
end)
-- t2.obj.keys: two constructors, and a field that comes later on one of the ways
do
  local function f (n)
    local s = 0
    for i = 1, n do
      local a
      if i % 5 < 3 then a = {x = i, z = 1}; a.y = i else a = {x = 3, z = 2} end
      s = s + a.x + (a.y or 7)
    end
    return s
  end
  local function g (n)
    local s = 0
    for i = 1, n do
      local a
      if i % 5 > 2 then a = {x = 3, z = 1} else a = {x = i, z = 2}; a.y = i end
      s = s + a.x + (a.y or 7)
    end
    return s
  end
  for i = 1, 6 do print("key in a way", f(40), g(40)) end
end
-- t2.obj.shape: the same keys, but in tables of another form
do
  local function f (n)
    for i = 1, n do
      local a, b
      if i % 2 == 0 then a = {left = 1, color = i, weight = 3, name = 4, size = 5} else a = {size = i, name = 2, weight = 3, color = 4, left = 5} end
      if i % 2 == 1 then b = {left = 1, color = i, weight = 3, name = 4, size = 5} else b = {size = i, name = 2, weight = 3, color = 4, left = 5} end
      if i == n then return a, b end
    end
  end
  local function order (t) local s = ""; for k in pairs(t) do s = s .. k end return s end
  -- (which orders differ, the hash seed says)
  local down, up = order{left = 1, color = 1, weight = 1, name = 1, size = 1}, order{size = 1, name = 1, weight = 1, color = 1, left = 1}
  local n = 0
  for i = 1, 40 do
    local _, a, b = pcall(f, 20 + (i & 1))
    if i & 1 == 1 then a, b = b, a end
    if order(a) == down and order(b) == up then n = n + 1 end
  end
  print("form", n)
end
case("list", function (it)
  local s = 0
  for i = 1, 20 + (it & 3) do
    local d = {i, i + 1, i * 0.5}
    for j = 1, #d do s = s + d[j] end
    d = {i, 2}; s = s + d[1] * d[2] + #d
  end
  return s
end)
-- t2.obj.keys: a key that only one of two objects has, which meet
do
  local function f (n)
    local s = 0
    for i = 1, n do
      local o
      if i % 3 ~= 0 then o = {x = i, y = 1} else o = {x = i, y = 2}; o.z = i end
      s = s + o.x * o.y + (o.z or 0.5)
    end
    return s
  end
  local function g (n)
    local s = 0
    for i = 1, n do
      local o
      if i % 3 == 0 then o = {x = i, y = 2}; o.z = i else o = {x = i, y = 1} end
      s = s + o.x * o.y + (o.z or 0.5)
    end
    return s
  end
  for i = 1, 10 do print("key in one", f(20), g(20)) end
end
-- t2.val.lateevent: a metatable made in a loop, whose events come after its constructor
do
  local function metas(n, f)
    local r = {}
    for i = 1, n do
      local mt = {kind = i}
      mt.__index = f; mt.__len = f
      r[i] = mt
    end
    return r
  end
  for r = 1, 5 do
    local list = metas(30, function (t, k) return r end)
    local o, p = setmetatable({}, list[7]), setmetatable({}, list[30])
    print("late events", o.x, #o, p.x, #p, list[7].kind)
  end
end
