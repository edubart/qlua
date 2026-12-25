-- many variables that change places in each turn: more than there are registers
local function turn (n)
  local a, b, c, d, e, f, g, h = 1, 2, 3, 4, 5, 6, 7, 8
  local i1, i2, i3, i4, i5, i6, i7 = 11, 12, 13, 14, 15, 16, 17
  for i = 1, n do
    a, b, c, d, e, f, g, h = b, c, d, e, f, g, h, a + (i & c)
    i1, i2, i3 = i3, i1, i2
    i4, i5, i6, i7 = i5, i4, i7, i6 ~ i1
  end
  return a, b, c, d, e, f, g, h, i1, i2, i3, i4, i5, i6, i7
end
local function floats (n)
  local a, b, c, d, e, f, g, h = 1.5, 2.5, 3.5, 4.5, 5.5, 6.5, 7.5, 8.5
  local p, q, r, s, t = 0.25, 0.5, 0.75, 1.25, 7
  local k, l, m = 1, 2, 3
  for i = 1, n do
    a, b, c, d, e, f, g, h = h, a, b, c, d, e, f, g
    p, q, r, s = q + a, p, s, r
    k, l, m = m, k, l
    t = t + k
    if i % 3 == 0 then a = 9.0; k = 5 end
  end
  return a, b, c, d, e, f, g, h, p, q, r, s, t, k, l, m
end
local function mixed (n)  -- integers and floats, and objects
  local a, b, c, d, e = 1, "x", 2.5, {}, true
  local o1, o2, o3, o4, o5, o6, o7, o8 = "a", "b", "c", "d", "e", "f", "g", "h"
  local x1, x2, x3 = 1, 0.5, 3
  for i = 1, n do
    o1, o2, o3, o4, o5, o6, o7, o8 = o8, o1, o2, o3, o4, o5, o6, o7
    x1, x2, x3 = x3, x1, x2 + i
    a = a + #o1 + i; c = c + a
  end
  return a, b, c, #d, e, o1, o2, o3, o4, o5, o6, o7, o8, x1, x2, x3
end
for i = 1, 40 do
  if i % 8 < 3 then print(turn(i)); print(floats(i)); print(mixed(i)) end
end
print(turn(1000)); print(floats(1001)); print(mixed(1003))
