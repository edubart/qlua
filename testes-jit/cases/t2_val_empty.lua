-- A counted loop goes through a table that is empty when it is compiled: floats are
-- expected there, but it may get integers, strings, booleans or nothing at all.
local function solve (l, n, make)
  local x = {}
  for i = 1, n do
    local v = make(i)
    for k = 1, i - 1 do v = v - l[k] * x[k] end
    x[i] = v
  end
  return x[1], x[n // 2], x[n], math.type(x[n])
end
local l = {}
for i = 1, 40 do l[i] = i % 3 * 0.25 end
print(solve(l, 40, function (i) return i * 0.5 end))
print(solve(l, 40, function (i) return i end))
for i = 1, 40 do l[i] = i % 3 - 1 end
print(solve(l, 40, function (i) return i end))

local function count (n, value)
  local t, there, other = {}, 0, 0
  for i = 1, n do
    for k = 1, i do
      local x = t[k]
      if x then there = there + 1 elseif x == false then other = other + 1 end
    end
    t[i] = value
  end
  return there, other
end
print(count(30)) print(count(30, false)) print(count(30, "s")) print(count(30, 7))
print(count(30, {})) print(count(30, 0.5))
