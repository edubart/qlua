-- tier 2: all integer registers are in use when a region calls a C function
-- (math.sin, the copy of a constructor's template, '#t' where the length
-- moved), which destroys the last
local sin = math.sin

local function calls (n, s)
  local a, b, c, d, e, f, g, h = 1, 2, 3, 4, 5, 6, 7, 8
  local x = 0.5
  for i = 1, n do
    a = a + b; b = b ~ c; c = c + d; d = d ~ e
    e = e + f; f = f ~ g; g = g + h; h = h ~ i
    x = x + sin(x)
    a = a + h; b = b + g; c = c + f; d = d + e
    e = e ~ a; f = f ~ b; g = g ~ c; h = h ~ d
  end
  return a, b, c, d, e, f, g, h, string.format("%.14g", x)
end

local function news (n)
  local a, b, c, d, e, f, g, h = 1, 2, 3, 4, 5, 6, 7, 8
  local x, y, sum = 0.5, 0.25, 0.0
  for i = 1, n do
    a = a + b; b = b ~ c; c = c + d; d = d ~ e
    e = e + f; f = f ~ g; g = g + h; h = h ~ i
    local t = {x = x, y = y, n = a, m = h, u = i}
    x = x * 0.5 + 1.0; y = y + x
    a = a + h; b = b + g; c = c + f; d = d + e
    e = e ~ t.n; f = f ~ t.m; g = g ~ t.u; h = h ~ d
    sum = sum + t.x - t.y
  end
  return a, b, c, d, e, f, g, h, string.format("%.14g %.14g %.14g", x, y, sum)
end

local long = {}
for i = 1, 60 do long[i] = i end
local function lens (n, t)
  local a, b, c, d, e, f, g, h = 1, 2, 3, 4, 5, 6, 7, 8
  for i = 1, n do
    a = a + b; b = b ~ c; c = c + d; d = d ~ e
    e = e + f; f = f ~ g; g = g + h; h = h ~ i
    t[i & 63] = i; t[i * 7 & 63] = nil
    a = a + #t
    a = a + h; b = b + g; c = c + f; d = d + e
    e = e ~ a; f = f ~ b; g = g ~ c; h = h ~ d
  end
  return a, b, c, d, e, f, g, h
end

for _, n in ipairs{1, 5, 300, 3000} do
  print(lens(n, {table.unpack(long)}))
  print(calls(n))
  print(news(n))
end
