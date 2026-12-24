-- an object whose class is set before its fields, by a 'setmetatable' without
-- a result: its methods are inlined and it needs no table ('latekey' in
-- ljit_r_virt.h)
-- decide: compiled 1, rejected 0;
local P = {}; P.__index = P
function P.new (x, y)
  local self = {}
  setmetatable(self, P)
  self.x = x; self.y = y
  return self
end
function P:area () return self.x * self.y end
local function run (n)
  local s = 0
  for i = 1, n do
    local p = P.new(i, 2)
    s = s + p:area()
  end
  return s
end
print(run(3000))
