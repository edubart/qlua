-- Regions: whether an '__index' function runs again for the same object
-- depends on a fact.  When a table of the loop finds no register, a store
-- through its slot ends facts that the first passes of the compiler counted
-- on: it has to start again (found by fuzzgen_mm.lua; the CALL got what the
-- method had returned before).
local A = {}
function A.sum (o, k) local s = o.x + o.y * k; return s end
local flag = true
local M1 = {__index = function (o, k, ...) return A[k] end}
local M2 = {__index = function (o, k) if flag then return A[k] end; return nil end}
local function new (mt, x, f)
  local v = {}
  for i = 1, 8 do v[i] = f and i * 0.5 + x or i + x end
  return setmetatable({x = x, y = f and 1.5 or 2, v = v}, mt)
end
local function work (o, p, q, n)
  local s = 0
  for j = 1, 3 do
    for i = 1, n do
      s = s - p.v[i % 8 + 1]
      o.x = i * 0.5
      s = s * 0.5 + p:sum(i)
    end
  end
  return s
end
for it = 1, 90 do
  local a, b = new(M1, 1, true), new(M1, 2, true)
  if it > 32 and it % 3 == 1 then b = new(M2, 5, false) end
  if it > 32 and it % 12 == 7 then b = 12 end
  print(it, pcall(work, a, b, nil, it < 4 and 40 or 10))
end
