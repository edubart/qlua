-- rows of a table in an upvalue, read more than once in a turn: the loop keeps
-- the table, so each row is looked up once
-- decide: deopts 9;
local N = 30
local g = {}
for i = 1, N do g[i] = {i * 0.5, i} end
local function run (m, at)
  local s = 0
  for j = 1, m do
    for i = 1, N do
      s = s + g[i][1] * g[i][2]
      if i == at then g[i] = {g[i][2], 1} end
    end
  end
  return s
end
for k = 1, 60 do
  local r = run(3, k > 40 and k - 40 or 0)
  if k % 10 == 0 then print(k, r) end
end
local old = g
g = setmetatable({}, {__index = function (t, i) return old[i] end}); print(run(2, 3))
g = {}; print(pcall(run, 2, 0))
