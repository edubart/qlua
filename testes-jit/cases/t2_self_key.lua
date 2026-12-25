-- a table that is read with itself as key, in a loop
-- decide: rejected 0;
local t = {1.5, 2.5}
t[t] = 5
local function f (t, n)
  local s = 0
  for i = 1, n do s = s + t[t] + t[1] end
  return s
end
for r = 1, 5 do print(f(t, 200)) end
setmetatable(t, {__index = function (a, b) return a == b and 7 or 0 end})
t[t] = nil
for r = 1, 5 do print(f(t, 200)) end
