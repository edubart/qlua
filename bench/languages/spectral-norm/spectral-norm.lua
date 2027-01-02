local function A(i, j)
  return 1.0 / ((i + j) * (i + j + 1) / 2 + i + 1)
end

-- Arrays start at 1, rows and columns of A at 0.
local function Av(x, y, n)
  for i = 0, n - 1 do
    local a = 0.0
    for j = 0, n - 1 do a = a + x[j + 1] * A(i, j) end
    y[i + 1] = a
  end
end

local function Atv(x, y, n)
  for i = 0, n - 1 do
    local a = 0.0
    for j = 0, n - 1 do a = a + x[j + 1] * A(j, i) end
    y[i + 1] = a
  end
end

local function AtAv(x, y, t, n)
  Av(x, t, n)
  Atv(t, y, n)
end

local n = tonumber(arg[1])
local u, v, t = {}, {}, {}
for i = 1, n do u[i] = 1.0; v[i] = 0.0; t[i] = 0.0 end
for _ = 1, 10 do
  AtAv(u, v, t, n)
  AtAv(v, u, t, n)
end
local vBv, vv = 0.0, 0.0
for i = 1, n do
  vBv = vBv + u[i] * v[i]
  vv = vv + v[i] * v[i]
end
print(string.format("%.9f", math.sqrt(vBv / vv)))
