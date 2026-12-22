-- regions: a write to a global keeps the registers (tm_SETTABUP); the value
-- comes from its slot, where a register has to be stored first (point
-- t2.rw.setup)
total, last, count = 0, 0, 0
local a = {}
for i = 1, 32 do a[i] = i * 3 % 17 end
local function run (n)
  local p, q, s, f = 1, 2, 0, 0.0
  for k = 1, n do
    for i = 1, 32 do
      p = p + i; q = q ~ (p + i); s = s + a[i] * i
      total = total + (s % 7) * i
      last = i
      f = f + i * 0.5 - p * 0.25
      half = f
      count = count + 1
    end
    p = p % 1000
  end
  return p, q, s, f
end
for r = 1, 8 do print(run(4), total, last, half, count) end
setmetatable(_G, {__newindex = function (t, k, v) rawset(t, k, v); print("new", k, v) end})
half = nil; total = 1
print(run(2), total, last, half, count)
