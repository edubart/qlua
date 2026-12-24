-- A copy of a sum that is still the integer 0 stays an integer, also when the
-- loop is left on the way into an inner one.  Then a new table's list that
-- grows by C.
local function f (n, q)
  local s = 0
  local u, t = 0, {}
  for i = 1, n do
    u = s
    for j = 1, i % 3 do t[q and q or 0] = s < 0.5 and i end
    s = s + 1.5
  end
  return s, u, math.type(u)
end
for r = 1, 200 do f(60, 3) end
print(f(1, 3.5)); print(f(1, "x")); print(f(2, 3)); print(f(7, "x"))

local function g (n)
  local s, u, a, b = 0, {y = 2}
  for i = 1, n do
    local t = {a, s}
    t[2] = b
    v = u
    a = v.y
  end
  return a
end
for r = 1, 12 do g(r * 25) end
print(g(30))
