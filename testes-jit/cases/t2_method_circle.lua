-- A method that no class has, where the classes form a circle: an error as in
-- the interpreter, and no endless loop in 'tm_SELF'.
local A, D = {}, {}
A.__index = A; D.__index = D
function A.get(o) return o.x end
function D.get(o) return o.x + 1 end
local B, C = {}, {}
B.__index = C; C.__index = B; setmetatable(B, C); setmetatable(C, B)
local E = {}; E.__index = E; setmetatable(E, E)

local function run(list, n)
  local s = 0
  for i = 1, n do s = s + list[i]:get() end
  return s
end

for _, class in ipairs{B, E} do
  local list = {}
  for i = 1, 60 do list[i] = setmetatable({x = i}, i % 3 == 0 and D or A) end
  for _ = 1, 40 do run(list, 60) end
  list[61] = setmetatable({x = 0}, class)
  for _ = 1, 5 do
    local ok, e = pcall(run, list, 61)
    print(ok, (tostring(e):gsub("^.-:%d+: ", "")))
    print(run(list, 60))
  end
end
