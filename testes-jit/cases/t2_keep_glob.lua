-- A loop of an inlined function keeps a global table whose table of globals
-- finds no register (many numbers are live), and the global changes: between
-- two calls, and in the loop itself.
G = {f = 2, k = 0.5}
local H = {f = 3, k = 0.25}
local function model(p, x)
  local y = p[1] + p[2] * x
  for k = 3, #p, 3 do
    local z = (x - p[k + 1]) / p[k + 2]
    y = y + p[k] / (p[k + 2] * (G.f * G.k)) * (-0.5 * z * z) + G.f
  end
  return y
end
local function swap(p, x)
  local y = p[1] + p[2] * x
  for k = 3, #p, 3 do
    local z = (x - p[k + 1]) / p[k + 2]
    y = y + p[k] / (p[k + 2] * G.k) * z + G.f
    if k == 6 then G = H end
    y = y - G.k * z
  end
  return y
end
local function map(t, f)
  local r = {}
  for i, v in ipairs(t) do r[i] = f(v, i) end
  return r
end
local d, q = {}, {1.5, 0.25}
for i = 1, 20 do d[i] = {x = i * 0.5, s = 1.5} end
for i = 3, 14 do q[i] = i * 0.75 end
local s, old = 0, G
for i = 1, 60 do
  local h, base = 1 / i, map(d, function (d) return model(q, d.x) end)
  local J = map(d, function (d, i) return (model(q, d.x) - base[i]) / (h * d.s) end)
  local K = map(d, function (d, i) G = old; return (swap(q, d.x) - base[i]) * h end)
  G = i % 3 == 0 and H or old
  s = s + J[7] + base[3] + K[5]
end
print(string.format("%.10g", s))
