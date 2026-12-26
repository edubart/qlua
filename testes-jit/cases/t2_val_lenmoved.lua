-- '#' leaves a hint in the table, which decides the next '#' of one with holes: it is
-- not computed before something that may leave
do
local H = {x = {}}
local function f(lo, hi)
  local b, c = {lo}, {lo, nil, lo}
  for i = lo, hi do
    H.x = b
    c[2] = b[2]              -- nil
    table.insert(c, 7)       -- stock Lua: #c is 1, so c[2] = 7
  end
  return #c, c[4]
end
for k = 1, 6 do print(f(1, 10)) end

end
-- '#' moved before a loop whose first turn leaves before it
local function f(c, b, k)
  local n = 0
  for i = 1, 3 do
    c[2] = b[k[i]]
    n = n * 10 + #c
  end
  return n
end
local k = {1, 2, 3}
local b = {5, 6, 7}
local bn = {[2]=6, [3]=7} bn = {5,6,7}; 
for r = 1, 200 do f({1, 7, 1}, b, k) end
bn[1] = nil
print(f({1, 7, 1}, bn, k))
local c = {1,nil,1}; c[2]=7
print(f(c, bn, {1,1,1}))

for i = 1, 200 do f({1, 7, 1}, b, k) end
