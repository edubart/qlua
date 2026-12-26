-- tables of several classes compared with ==
local A, B, C = {}, {}, {}
local objs = {setmetatable({}, A), setmetatable({}, B), {}, setmetatable({}, C), {1}, setmetatable({}, A)}
local function same (x, y) if x == y then return 1 end return 0 end
local function other (x, y) if x ~= y then return 1 end return 0 end
local function count (n)
  local s, d = 0, 0
  for i = 1, n do
    local x, y = objs[i % 6 + 1], objs[i * 5 % 7 % 6 + 1]
    s = s + same(x, y); d = d + other(x, y)
  end
  return s, d
end
for r = 1, 5 do print(count(300)) end
-- t2.val.tabeq: a '__eq' comes, is called, goes, and is of no use for the same table
local calls = 0
B.__eq = function (x, y) calls = calls + 1; return calls % 2 == 0 end
for r = 1, 4 do print(count(300)); print(calls) end
B.__eq = nil
for r = 1, 3 do print(count(300)); print(calls) end
setmetatable(objs[3], {__eq = function () return true end})
for r = 1, 4 do print(count(200)) end
C.__eq = function () error("no") end
print(pcall(count, 300)); C.__eq = nil; print(pcall(count, 300))
