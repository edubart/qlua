-- Library functions in upvalues: a region compares them where they are, those
-- of its own function and of inlined ones, and copies them only when it leaves.
-- Some closures get other functions, and the upvalues change late.
local floor, abs, max = math.floor, math.abs, math.max
local function own(n, at)
  local s = 0
  for i = 1, n do
    s = s + floor(i * 0.5) + abs(i - 9)
    if i == at then floor, abs = abs, floor end
  end
  return s
end
for r = 1, 30 do print(own(20, r > 15 and r or 0)) end

local function maker(f, g)
  return function (x) return f(x * 0.5) + g(x, 3) end, function (h) f = h end
end
local function run(q, n)
  local s = 0
  for i = 1, n do s = s + q(i) end
  return s
end
local a, seta = maker(math.floor, math.max)
local b = maker(math.ceil, math.min)
local c = maker(function (x) return x + 1 end, math.max)
for r = 1, 30 do
  print(run(a, 20), r > 10 and run(b, 20), r > 20 and run(c, 20))
  if r == 25 then seta(math.ceil) elseif r == 28 then seta(tostring) end
end

-- the check fails in the callee, and an error shows the function's name
local bad, setbad = maker(math.floor, math.max)
print(run(bad, 40))
setbad(nil)
print(pcall(run, bad, 3))
setbad({})
print(pcall(run, bad, 3))

-- an upvalue that is a slot of the running function
local function slots(n)
  local f, s = math.floor, 0
  local function h(x) return f(x * 0.5) end
  for i = 1, n do
    s = s + h(i)
    if i % 7 == 0 then f = f == math.floor and math.ceil or math.floor end
  end
  return s, f == math.floor
end
for r = 1, 20 do print(slots(r)) end

-- the callee itself is known as a global, a field or a method, or it returns
-- the library function without a call
function halfg(x) return floor(x * 0.5) end
local T = {f = function (x) return abs(x * 0.5) end}
function T:m(x) return floor(x * 0.5) end
local function pick(x) return x > 3 and floor or abs end
local function known(n, T)
  local s, last = 0
  for i = 1, n do
    s = s + halfg(i) + T.f(i) + T:m(i)
    last = pick(i)
  end
  return s, last == floor
end
for r = 1, 10 do
  print(known(20, T))
  if r == 7 then floor = math.ceil end
end
