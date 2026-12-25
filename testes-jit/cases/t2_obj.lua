local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
-- objects that a loop makes and that are tables only where they leave it
-- (ljit_r_vobj.h; points t2.obj.*)
local function xy (a) return a.x, a.y end
case("carried", function (it)
  local a = {x = 0.0, y = 0}
  for i = 1, 20 + it % 3 do a = {x = a.x + i * 0.5, y = a.y + i} end
  return xy(a)
end)
case("fields swapped", function (it)
  local a = {x = 1, y = 2}
  for i = 1, 20 + it % 3 do a = {x = a.y + 1, y = a.x} end
  return xy(a)
end)
case("two swapped", function (it)
  local a, b = {x = 1, y = 2}, {x = 3, y = 4}
  for i = 1, 20 + it % 3 do a, b = b, a; a.x = a.x + i end
  return a.x, a.y, b.x, b.y, a == b
end)
case("in both ways", function (it)
  local a = {x = 0, y = 0}
  for i = 1, 20 + it % 3 do
    if i % 3 == 0 then a = {x = a.y, y = a.x + 1} else a = {x = a.x + 1, y = a.y} end
  end
  return xy(a)
end)
case("one in another", function (it)
  local a, s = {x = 0, y = {x = 1, y = 2}}, 0
  for i = 1, 20 + it % 3 do
    a = {x = a.x + a.y.x, y = {x = i, y = a.y.x}}
    s = s + a.y.y
  end
  return a.x, a.y.x, a.y.y, s
end)
-- t2.obj.cycle: one that would have itself in a field
case("cycle", function (it)
  local n = 0
  for i = 1, 20 + it % 3 do
    local a, b = {x = i, y = 0}, {x = 2, y = i}
    a.y = b; b.x = a
    if b.x.y == b and a.y.x == a then n = n + a.x end
  end
  return n
end)
-- t2.obj.shared: at the end of a turn two variables have the same one
case("shared", function (it)
  local a, b = {x = 1, y = 2}, {x = 3, y = 4}
  for i = 1, 20 + it % 3 do
    a.x = a.x + 1; b.x = b.x + 10
    b = {x = a.x + b.x, y = i}; a = b
  end
  return a.x, b.x, a.y, a == b
end)
-- t2.obj.open: two variables have the same one before the loop, which gives one
-- of them another
case("shared before", function (it)
  local a = {x = 1, y = 2}
  local b = a
  for i = 1, 20 + it % 3 do
    a.x = a.x + 1; b.y = b.y + a.x
    if i == 15 then a = {x = 5, y = i} end
  end
  return a.x, a.y, b.x, b.y, a == b
end)
-- t2.obj.meet: ways meet where two variables have one object, or two
case("shared in a way", function (it)
  local s = 0
  for i = 1, 20 + it % 3 do
    local a, b = {x = i, y = 1}, {x = 2, y = i}
    if i % 2 == 0 then a = b end
    a.x = a.x + 5
    s = s + b.x * a.y
  end
  return s
end)
-- t2.obj.keys: a field is there on one way only
case("key in a way", function (it)
  local s = 0
  for i = 1, 20 + it % 3 do
    local a
    if i % 2 == 0 then a = {x = i, y = 1} else a = {x = i}; a.y = nil end
    s = s + a.x + (a.y or 7)
  end
  return s
end)
-- t2.obj.shape: the same keys, but in tables of another form
case("form", function (it)
  local a = {b = 1, c = 2, d = 3, e = 4}
  for i = 1, 20 + it % 3 do
    if i % 2 == 0 then a = {e = a.b, d = a.c, c = a.d, b = i} end
  end
  local s, t = "", ""
  for k in pairs(a) do s = s .. k end
  for k in pairs(it % 3 >= 0 and {e = 1, d = 2, c = 3, b = 4}) do t = t .. k end
  return s == t, a.b, a.c, a.d, a.e
end)
case("list", function (it)
  local s = 0
  for i = 1, 20 + it % 3 do
    local d = {i, i + 1, i * 0.5}
    for j = 1, #d do s = s + d[j] end
    d = {i, 2}; s = s + d[1] * d[2] + #d
  end
  return s
end)
