-- 'if a[i]', loaded and tested by one template that does not ask whether 'a' is
-- a table: when 'a' was to be checked on its way to a register and finds none
-- free, it has to be checked in its slot ('anyload').  It read the address 7
local function two (a, b, m, v, late)
  local s, p, q, r = 1, 1, 2, 3
  for n = 1, m do
    for i = 0, 8 do
      if a[i] then a[i] = a[i] + 1 end
      if b[i] ~= nil then s = s + b[i] end
      s = s * 0.5 + i
      p = p + q & 1023; q = q + r & 1023; r = r ~ p
    end
    for i = 8, -2, -1 do
      if late and n == 20 and i == 2 then b[i] = "2" end
    end
    if n == 25 then a = v end
    if s ~= s or s > 1e6 or s < -1e6 then s = 3 end
  end
  return s, p, q, r
end
local function make (up)
  local t = up and {} or {x = 1, y = 2, z = 3}
  for i = 0, 9 do t[i] = i end
  t.x = nil; t.y = nil
  return t
end
local values = {7, 0.5, "x", true, print, make(true)}
for r = 1, 36 do
  print(r, pcall(two, make(r % 4 == 1), make(r % 4 == 0), 30,
                 values[r // 6 + 1], r % 3 == 0))
end
