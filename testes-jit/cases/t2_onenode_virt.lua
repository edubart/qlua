-- metatables and classes with one node: operators and methods on tables that are
-- not created find it at once (the wrong place only costs exits)
-- decide: entries 2; deopts 0;
local M = {}
M.__add = function (a, b) return a.x + b.x end
local s = 0
for i = 1, 3000 do
  local v = setmetatable({x = i}, M)
  s = s + (v + v)
end
print(s)
local P = {}
function P.get (o) return o.x end
local C = {__index = P}
s = 0
for i = 1, 3000 do
  local v = setmetatable({x = i}, C)
  s = s + v:get()
end
print(s)
