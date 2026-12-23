-- tier 2, 'lowset': the value of a store is a sum that is still pending (in no
-- register, and its slot is not up to date): 'u[i] = i + 3' where the sum is also a key
local function f (n, t, u, p, q)
  local s = 0
  for i = 1, n do
    local j = i + 3
    local k = j + 5
    s = (s + u[j]) % 1000003
    u[i] = k
    s = (s + u[k] * i) % 1000003
  end
  return s
end
local function g (n, u)
  local s = 0
  for i = 1, n do
    u[i] = i + 3
    s = (s + u[i + 5] * i) % 1000003
  end
  return s
end
local function h (n, u)
  local s, m = 0, 1
  for i = 1, n do
    local v = i + 2
    s = s + u[v]
    u[m] = v
    s = (s + u[v + 1] + u[i + 1]) % 1000003
    m = m % 50 + 1
  end
  return s
end
for r = 1, 3 do
  for _, f in ipairs{f, function (n, t, u) return g(n, u) end, function (n, t, u) return h(n, u) end} do
    local u = {}
    for i = 1, 120 do u[i] = i end
    print(f(100, {}, u), table.concat(u, " "))
  end
end
