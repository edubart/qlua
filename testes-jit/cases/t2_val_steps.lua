-- counted loops whose step or limit is a variable, or a float
local function sum (a, b, c)
  local s, n = 0, 0
  for i = a, b, c do s = s + i; n = n + 1; if n > 30 then break end end
  return s, n
end
local function outer (turns, a, b, c)
  local s, n = 0, 0
  for k = 1, turns do
    for i = a, b, c do
      s = s + i * k; n = n + 1
      if i == 13 then n = n + 100 end
    end
    n = n + 1
  end
  return s, n
end
local function grow (n)  -- another step each time
  local t, hits = {}, 0
  for i = 1, n do t[i] = 0 end
  for d = 1, n // 2 do
    for j = d, n, d do t[j] = t[j] + 1 end
    for j = n, d, -d do t[j] = t[j] + 1; hits = hits + j end
  end
  local s = 0
  for i = 1, n do s = s + t[i] * i end
  return s, hits
end
local function last (n, d)  -- values that are asked for after the loop, and in exits
  local l, r = 0, 0
  for k = 1, 3 do
    for i = 1, n, d do
      l = i
      if i > n - d and k == 3 then r = r + (i & 7); l = l + 0.5 end
    end
  end
  return l, r
end
for _ = 1, 3 do
  print(sum(1, 20, 3)); print(sum(20, 1, -3)); print(sum(1, 20.5, 3)); print(sum(20, 1.5, -3))
  print(sum(1, 10, 4)); print(sum(1, 0, 4)); print(sum(1, 1, 100000))
  print(outer(20, 1, 20, 3)); print(outer(20, 20, 1, -3)); print(outer(20, 1, 20.5, 2))
  print(outer(20, 1, -20.5, 2)); print(outer(5, 20, 0.5, -2)); print(outer(5, 5, 9, 70000))
  print(grow(60)); print(last(50, 3)); print(last(50, 7))
end
-- the ends of the integers
local mx, mn = math.maxinteger, math.mininteger
for _ = 1, 20 do
  sum(mx - 5, mx, 2); sum(mn + 5, mn, -2)
end
print(sum(mx - 5, mx, 2)); print(sum(mn + 5, mn, -2)); print(sum(mx, mn, mn))
print(sum(mn, mx, mx)); print(sum(mn, mx, mx // 4)); print(sum(1, math.huge, mx // 3))
print(sum(5, -math.huge, mn // 3)); print(sum(1, 0/0, 2)); print(outer(5, mx, mn, mn))
print(outer(5, 1, 1e300, mx // 2)); print(outer(5, mn, mx, mx))
-- errors
print(pcall(sum, 1, 10, 0)); print(pcall(outer, 5, 1, 10, 0)); print(pcall(outer, 5, 1, {}, 1))
print(pcall(outer, 5, 1, 10, "x")); print(outer(5, 1.5, 10, 2)); print(outer(5, 1, 10, 2.5))
print(outer(20, 1, 20, -3)); print(outer(20, 20, 1, 3))
-- as in a transform
local function butterflies (n)
  local v = {}
  for i = 1, n do v[i] = i * 1.0 end
  local len = 2
  while len <= n do
    local half = len / 2
    for k = 0, half - 1 do
      for a = k + 1, n, len do
        local b = a + half
        v[a], v[b] = v[a] + v[b] * 0.5, v[a] - v[b] * 0.5
      end
    end
    len = len * 2
  end
  local s = 0.0
  for i = 1, n do s = s + v[i] * i end
  return s
end
for i = 3, 7 do print(butterflies(1 << i)) end
