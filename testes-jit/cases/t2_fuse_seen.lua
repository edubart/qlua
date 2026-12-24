-- 'math.log' in a loop: GETTABUP and GETFIELD are one instruction in regions
-- ('fuselib').  When the check of what the first gives failed (the table of
-- globals grew in the loop), the next version must not take them for one,
-- although a table is still the guess for it: the compiler crashed
local function mk ()
  local E = {assert = 1, math = {atan = 1, log = math.log}, exp = 1, sin = 1, fmod = 1, val = 1, G = 0, debug = 1,
    setmetatable = 1, rawset = 1, collectgarbage = 1, coroutine = coroutine, out = 1, none = 1, real = 1, max = 1, count = 1,
    pcall = 1, select = 1, type = 1, tostring = 1, string = 1}
  E.E = E
  return E
end
local src = [[return function (n, at, late)
  local b, d, e, f2 = 0, 7, 2
  for i = 1, n do
    E[i] = e
    if i == at and late then coroutine.wrap(function () assert = nil for q = 1, 20 do E['' .. q] = q end end)() end
    f2 = math.log(b * 5)
    if late then E[''] = nil end
  end
  return f2
end]]
local F
for it = 1, 100 do
  if it % 5 == 1 then F = load(src, "=f", "t", mk())() end
  print(it, pcall(F, 12, it + 1, it))
end
