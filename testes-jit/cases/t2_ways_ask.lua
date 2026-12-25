-- 'c = d - c', where both hold integers and floats by turns: the code asks for
-- the type of one, then of the other; once it forgot the first answer then, and
-- asked for ever
local t, num = {x = 1.5}, 1.5
local floor = math.floor
local function f (n)
  local a, b, c, d = 1, 1, 1, 0
  for i = 1, n do
    if i == 4 then
      a = t.x + num
    elseif i % 2 == 0 then
      d = floor(d)
    else
      c = floor(i)
    end
    c = d - c
    if i % 3 == 0 then d = i - b end
    for j = 1, 2 do
      if i % 3 == 0 then b = a * 0.5 + d end
    end
  end
  return a, b, c, d
end
print(f(20))
print(f(45))
