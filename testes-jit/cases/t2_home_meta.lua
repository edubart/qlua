-- the metatable of a table that moves into the next turn
local P = {}; P.__index = P
local function new(a, b) return setmetatable({re = a, im = b}, P) end
local function f2(n)
  local a = {re = 0, im = 1}
  for r = 1, 3 do
  for i = 1, n do
    a = {re = a.re, im = a.im}
    a = new(a.im, a.re)
  end
  end
end
for r = 1, 4 do print(pcall(f1, 50)); print(pcall(f2, 23)) end
