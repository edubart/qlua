-- An '__index' function made anew in each call: the check of the function fails once,
-- and from then on the region calls whatever is there.
-- decide: deopts 4;
local function sum (n, d)
  local p = setmetatable({}, {__index = function (t, k) return #k + d end})
  local s = 0
  for i = 1, n do s = s + p.a end
  return s
end
for r = 1, 12 do print(sum(60, r)) end
print(sum(2000, 0.5))
