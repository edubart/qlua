-- regions: 't[k]' with a string key keeps the registers (tm_GETTABLE); the
-- table and the key may be copies not done yet, which it needs in their
-- slots (point t2.rw.get)
local names = {"mass", "drag", "lift", "area"}
local W = {mass = 1.5, drag = 0.25, lift = 2, area = 0.75}
local V = {mass = 3, drag = 5, lift = 0.5, area = 7}
local function sum (n, w, v)
  local s, t, u = 0.0, 1.0, 0.5
  local k, q = "mass", w
  for i = 1, n do
    s = s + q[k] * t - u
    t = t * 0.5 + 0.25 * u; u = u * 0.5 + 0.25 * t
    local a, b = names[i % 4 + 1], (i % 5 == 0) and v or w
    k = a; q = b
    s = s + q[k] * 0.5
  end
  return s, t, u
end
for r = 1, 8 do print(sum(40, W, V)); print(sum(40, V, W)) end
local M = setmetatable({mass = 3}, {__index = function (t, k) return #k end})
for r = 1, 8 do print(sum(40, W, M)); print(sum(40, M, V)) end
