-- An iterator loop with a break as the last statement of a while loop: the region
-- ends at the break, before the end of the iterator loop (this crashed the compiler
-- with LUA_JIT_VAL=2 at thresholds 3 and 5)
do local function g(n, a) local s, q, x, y, w, t = 0, 1, 2, 0, 4, {}
 for i = 1, n do
  x = x ~ i
 end return s, q, x, y, w end for k = 1, 20 do g(20, {1, 2, 3}) end end
local function f(t, n)
  local i, s, u = 0, 0, 0
  while i < n do
    i = i + 1
      u = s
      s = s + i % 11
      u = s
      s = s + i % 13
      u = s
    for k, v in next, t do
      s = s + v
      if v > 0 then break end
    end
  end
  return i, s, u
end
for k = 1, 20 do print(f({5}, 100)) end
