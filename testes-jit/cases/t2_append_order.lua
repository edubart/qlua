-- the first items of a table whose hash part is full: its fields are listed as after
-- 'rawset' in C, which puts them all in again
collectgarbage("stop")
local function list(t)
  local r = {}
  for k in next, t do r[#r + 1] = tostring(k) end
  return table.concat(r, " ")
end
local bad = 0
for i = 1, 30 do
  local new = load(("return function() return {k%d = 5, k%d = 0.25, k%d = 1, k%d = 2} end")
                   :format(i, i + 1, i + 2, i + 3))()
  local two = load(("return function() return {k%d = 5, k%d = 0.25} end"):format(i, i + 1))()
  local put = load("return function(t, n) for j = 1, n do t[j] = j end return t end")()
  for j = 1, 30 do
    for _, f in ipairs {new, two} do
      local a, b = put(f(), 3), f()
      for k = 1, 3 do pcall(rawset, b, k, k) end
      if list(a) ~= list(b) then bad = bad + 1 end
    end
  end
end
print(bad)
