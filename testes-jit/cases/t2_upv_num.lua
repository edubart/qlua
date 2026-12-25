-- numbers in upvalues of inlined functions, kept over the turns of a loop
local function mk (scale, off)
  return function (x) return x * scale + off end,
         function (o) off = o end, function (x) return x + off + off end
end
local f, set, g = mk(0.5, 3)
local function run (n) local s = 0.0 for i = 1, n do s = s + f(i) * 0.5 end return s end
-- only some turns read them; another function of the loop sets one
local function some (n, at, v)
  local s = 0
  for i = 1, n do
    if i % 3 == 0 then s = s + f(i) else s = s + g(i) end
    if i == at then set(v) end
  end
  return s
end
-- two closures of one Proto
local f2 = mk(2, 1)
local function two (a, b, n) local s = 0 for i = 1, n do s = s + a(i) - b(i) end return s end
for i = 1, 60 do
  local r = run(20)
  local a, b = some(20, 0), two(f, f2, 20)
  if i % 20 == 0 then print(i, r, a, b) end
end
for i = 1, 60 do  -- another type, value or function
  local v = ({7, 2.25, 3, "4"})[i // 15 + 1] or 3
  local a = some(20, i % 25, v)
  local r, b = run(20), i % 4 == 0 and two(f2, f, 20) or two(f, f, 20)
  if i % 5 == 0 then print(i, r, a, b) end
end
