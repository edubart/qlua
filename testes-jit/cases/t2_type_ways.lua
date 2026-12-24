-- 'type(x) == "name"' in regions whose registers are all taken: the type that
-- was known where the ways were planned is lost where the code is made (it
-- jumped to the start of the region, for ever); and as a value
local U = 5
local function f (n, a, b, c, d, e, g, h, j)
  local k = 0
  for i = 1, n do
    a = a + i b = b + a c = c + b d = d + c e = e + d g = g + e h = h + g j = j + h
    local p = U
    local q = a + p
    if type(p) == "number" then k = k + 1 else k = k + 1000 end
    k = math.max(k, 0)
  end
  return k
end
for r = 1, 20 do print(r, f(300, 1, 2, 3, 4, 5, 6, 7, 8)) end

local function v (t, n)
  local s = 0
  for i = 1, n do
    local x = t[i & 7]
    if type(x) == "number" then s = s + x end
    s = s + (type(i) == "number" and i or 0)
    local o = {x = i, y = 2}
    s = s + o.x * o.y
  end
  return s
end
print(v({1, 2.5, "3", {}, 5, print, 7, [0] = true}, 500))
print(v({1, 2, 3, 4, 5, 6, 7, [0] = 0}, 500))
