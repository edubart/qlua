-- the result of math.max of an integer and a float goes on to an addition that
-- takes either in a register, while the variable of the loop has one, too
local UN, UF = 3, 1.25
F = 0.75
local A = {}
A.__index = A
function A.dt (o) return o.f * 0.5 end
local function cut (x)
  if x ~= x or x > 1e9 then return x ~= x and 0.5 or x % 1000 end
  return x
end
local function f (o, at)
  local x, y, j = 0, 0, 2
  for n = 1, 3 do j = n
    for i = 1, 9 do
      do if i ~= at then x = cut(x + math.max(UN, F) - math.max(UF, o:dt()))
         else y = o.f end end
    end
    x = cut(x + y)
  end
  return x, y, j
end
for c = 1, 90 do
  local o = setmetatable({f = c % 4 + 1.25}, A)
  if c > 45 and c % 6 == 0 then o.f = 3 end
  local x, y, j = f(o, c % 9 + 1)
  if c % 10 == 0 then print(x, y, j) end
end
