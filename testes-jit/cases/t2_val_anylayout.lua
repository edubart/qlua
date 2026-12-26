-- Methods and boolean fields of objects of one class whose fields came in different orders
-- ("vclassfn" with 'any', "vfound"): until an object has such a method itself, had one, is
-- of another class, or the class gets another method.
local C = {}; C.__index = C
function C:val() return self.x * (self.neg and -1 or 1) end
function C:flip() self.neg = not self.neg; return self.on and 1 or 0 end
function C:both() local v = self:val() + self:flip(); if self.on == nil then v = v + 0.5 end return v end
local names = {"x", "neg", "on", "p", "q", "r", "s"}
local function new(i, class)
  local o = {}
  for k = 1, 7 do
    local n = names[(k * (i % 6 + 1)) % 7 + 1]
    if n == "x" then o.x = i elseif n == "neg" then o.neg = i % 3 == 0
    elseif n == "on" then if i % 5 ~= 0 then o.on = i % 2 == 0 end
    elseif i % 4 ~= k then o[n] = k end
  end
  return setmetatable(o, class or C)
end
local function sum(l)
  local s = 0
  for i = 1, #l do s = s + l[i]:both() end
  return s
end
local function one(o) return o:both() + o:val() end
local l = {}
for i = 1, 24 do l[i] = new(i) end
local function show(what)
  local s = 0
  for i = 1, #l do s = s + one(l[i]) end
  print(what, sum(l), sum(l), s)
end
for _ = 1, 12 do show("usual") end
l[7].val = function(self) return 100 * self.x end   -- its own
show("own") show("own")
l[7].val = nil                                      -- a node with nil
show("had") show("had")
l[9].val = false
print(pcall(sum, l)) print(pcall(one, l[9]))
l[9].val = nil
local D = setmetatable({}, C); D.__index = D
function D:flip() self.neg = false; return 7 end
l[11] = new(11, D); l[12] = new(12, setmetatable({}, {__index = C}))
print(pcall(sum, l))
setmetatable(l[12], {__index = C})
show("others") show("others")
local old = C.val
function C:val() return self.x + 1000 end
show("replaced") show("replaced")
C.val = old
show("back")
l[3].on = "yes"; l[4].neg = 0; l[5].on = 1.5
show("types") show("types")
setmetatable(l[2], nil)
print(pcall(sum, l))
l[2] = new(2)
C.val = nil
print(pcall(sum, l)) print(pcall(one, l[1]))
