-- tail calls of library functions in inlined functions
local floor, max = math.floor, math.max
local function r(x) return floor(x + 0.5) end
local function m(x, y) return max(x, y) end
local function two(x) return r(x), m(x, 3) end
local function ch(x) return string.char(65 + x) end
local function st(x) return tostring(x) end
local function run (n)
  local s, t = 0, 0
local u = {}
  for i = 1, n do
  s = s + r(i * 0.7); t = t + m(i, 7)
  local a, b, c = two(i / 3)
  s = s + a + b; if c then s = 0 end
  u[(i & 7) + 1] = ch(i & 15) .. st(i)
  u[9] = {r(i * 0.3)}; u[10] = #u[9]
  if m(i, 2) == 2 then t = t + 1 end
end
  return s, t, u[10], table.concat(u, " ", 1, 8)
end
for k = 1, 4 do print(run(k * 100)) end
