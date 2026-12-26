-- A method's check reads the class, which may be freed: it is behind the check that the
-- object has that class, also where a store came first (the test build with
-- LUAJ_T2CHECK looks at the order itself).
local C = {}; C.__index = C
function C.get (o) return o.x end
local function f (o, p, n)
  local s = 0
  for i = 1, n do
    p.y = i
    s = s + o:get()
    if i % 50 == 0 then o = setmetatable({x = i}, C) end
  end
  return s
end
for k = 1, 3 do print(f(setmetatable({x = 1}, C), {y = 1}, 300)) end
