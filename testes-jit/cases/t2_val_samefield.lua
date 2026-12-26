-- a field read and stored by two names, seen in tables of different layouts and then in
-- one: the store of a float by one name counts for the other
local function f(a, b, v)
  local s = 0
  for i = 1, 8 do s = s + a.x; b.x = v[i]; s = s + a.x end
  return s
end
local v = {1, 2.5, 3, 4.5, 5, 6.5, 7, 8.5}
for j = 1, 400 do
  f({x = 5, [j % 3 == 0 and "y" or j % 3 == 1 and "w" or "q"] = 1}, {x = 5, z = 1}, v)
end
local p = {x = 5, z = 1}
print(f(p, p, v))

-- a variable that is an integer before a loop, and a table or nil in it
local T1 = {}
local function f (P, n, a)
  local b, d
  for i = 1, n do
    d = 4
    b = T1
    local k = 1
    while P[k] do
      d = a and P[k]
      a, b = b, a
      k = k + 1
    end
  end
  return d
end
for t = 1, 300 do
  local P = {}
  for i = 1, t % 7 do P[i] = T1 end
  local d = f(P, t % 5 + 1, nil)
  if d ~= nil and d ~= T1 and d ~= 4 then print(t, type(d)) break end
end
print "ok"
