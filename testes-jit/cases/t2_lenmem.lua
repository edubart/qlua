-- '#t' outside an inner loop leaves the registers alone: its result is an
-- integer (or a metamethod's, in the interpreter), and floats around it need
-- more scratch registers than are free.
local mt = {__len = function (t) return t.len end}
local function f (rows, x)
  local a, b, c, d, e = 1.5, 2.5, 3.5, 4.5, x
  local n = 0
  for i = 1, #rows do
    local r = rows[i]
    n = n + #r
    a = a + #r * x; b = b - a / 3; c = c * 0.5 + b; d = d + c * e
    for j = 1, #r do e = e * 0.25 + r[j] - a + b * c - d end
    a = (a - e) * 0.125; b = b * 0.5
  end
  return n, a, b, c, d, e
end
local rows = {{1.5, 2.5}, {}, {3.25}, {4.0, 5.0, 6.5}}
local function run (what)
  for _ = 1, 80 do pcall(f, rows, 0.5) end
  print(what, pcall(f, rows, 0.5))
end
run "arrays"
rows[2] = {n = 1, [1] = 7.5, [2] = 8.5, [3] = 9.5}; run "a hash part"
for i = 1, 40 do rows[3][i] = i + 0.5 end; run "a longer array"
for i = 40, 9, -1 do rows[3][i] = nil end; run "and shorter again"
rows[5] = "abc"; run "a string"
rows[5] = setmetatable({1.5, 2.5, len = 1}, mt); run "__len, an integer"
rows[5].len = 1.0; run "__len, a float"
rows[5].len = "1"; run "__len, a string"
rows[5].len = {}; run "__len, a table"
rows[5] = 12; run "a number"
rows[5] = nil; run "arrays again"
