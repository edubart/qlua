-- arguments and variables that are a table or nil, or something else for a while
local function height (node) return node and node.height or 0 end
local function sum (node, n)
  if not node then return n end
  return sum(node.next, n + node.height)
end
local function either (a, b)
  if a == nil then return b and b.height or -1 end
  if b == nil then return a.height end
  return a.height * b.height
end
local list
for i = 1, 12 do list = {height = i, next = list} end
local all = {list, false, list.next, false, false, {height = 2.5}, list.next.next}
local s = 0
for i = 1, 600 do
  local x = all[i % 7 + 1] or nil
  local y = all[i % 5 + 1] or nil
  s = s + height(x) + either(x, y) + either(nil, y) + sum(i % 3 > 0 and list or nil, 1)
  if i % 100 == 0 then print(i, s) end
end
-- a slot that a loop finds as a table or nil, and collections in between
local function walk (n)
  local last, k = nil, 0
  for i = 1, n do
    if last then k = k + last.height end
    if i % 4 == 0 then last = nil elseif i % 4 == 1 then last = {height = i} end
    if i % 50 == 0 then collectgarbage("step") end
  end
  return k, last and last.height
end
for i = 1, 8 do print(walk(200 + i)) end
-- a third type, and an error with the name of the variable
print(pcall(height, 3)); print(pcall(either, "s", list)); print(height(false))
for i = 1, 100 do s = s + height(i % 2 == 0 and list or nil) end
print(s, pcall(height, 3)); print(pcall(either, list, 4))
