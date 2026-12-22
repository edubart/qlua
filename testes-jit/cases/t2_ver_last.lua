-- tier 2: the last version of a region expects no load to always give the
-- same kind of number (point t2.ver.last), also loads that never failed:
-- its checks have no version to go to.  Each turn gives another item its
-- other type.  And a load that missed teaches the type that it gives
-- (point t2.peek.type), not just that it was another.
-- decide: entries 30; deopts 3;
local function f(n, t)
  local s = 0.5
  for i = 1, n do
    s = s + t.a * i; s = s - t.b * i; s = s + t.c * i
    s = s - t.d * i; s = s + t.e * i; s = s - t.g * i
  end
  return s
end
local t = {a = 1, b = 2, c = 3, d = 4, e = 5, g = 6}
local names = {"a", "b", "c", "d", "e", "g"}
for r = 0, 29 do
  local k = names[r % 6 + 1]
  t[k] = r < 6 and t[k] + 0.5 or r % 2 == 0 and t[k] * 2 // 1 | 0 or t[k] * 1.5
  print(f(20, t))
end
