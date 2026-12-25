-- a variable that got an upvalue's table from an inlined function, kept after
-- the slot it was copied from is dead
local H = {}
local function num (v) if type(v) == "number" then return v end return 4 end
H.m = setmetatable({}, {__call = function (self, a, ...) return 1, a end})
local function run (n)
  local s, a, b = 0, 1, 2
  for i = 1, n do a, b = H:m(); s = (s + num(b)) % 1000 end
  return s, a, b == H
end
print(run(300))
