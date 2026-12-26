-- classes made in the loop that calls their methods: neither the class nor its
-- '__index' is known when the calls are compiled
local K = {}
local function run(n, two)
  local s = 0
  for r = 1, n do
    local c = {m = function (s, i) return s.x + i end}
    if two then c = setmetatable(c, K) end
    local o = setmetatable({x = r}, {__index = c})
    for i = 1, 30 do s = s + o:m(i) end
  end
  return s
end
for k = 1, 6 do print(run(20, false), run(20, true)) end
local function same(n)   -- the class is found, the function in it is new
  local s = 0
  for r = 1, n do
    local c = {}
    c.__index = c
    c.m = function (s) return s.x end
    local o = setmetatable({x = r}, c)
    for i = 1, 30 do s = s + o:m() end
  end
  return s
end
for k = 1, 6 do print(same(20)) end
-- the class is a variable that is no local
local function outer(n)
  local s = 0
  for r = 1, n do
    local c = setmetatable({m = function (s) return 3 end}, K)
    local M = {__index = c}
    o = setmetatable({x = 1}, M)
    for i = 1, 30 do s = s + o:m() end
  end
  return s
end
for k = 1, 6 do print(outer(20)) end
