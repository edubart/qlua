-- virtual tables and inlined '__newindex' functions
local log = 0
local P = {}; P.__index = P
P.__newindex = function(t, k, v) log = log + 1; rawset(t, k, v) end
local Q = {}; Q.__index = Q
local keep
Q.__newindex = function(t, k, v) log = log + (type(v) == "table" and v.x or 1000) end
local S = {}; S.__newindex = function(t, k, v) keep = v end
local function new(x, y) return setmetatable({x = x, y = y}, P) end
local q, s = setmetatable({}, Q), setmetatable({}, S)
local function f(n, w)
  local sum = 0
  for i = 1, n do
    local p = new(i, w)
    p.x = p.x + 1          -- has the key
    p.y = i                -- had nil or a value
    p.z = 5                -- never had it
    q.a = p                -- a virtual table as argument
    q.b = 7                -- a constant
    if i % 50 == 0 then s.c = p; sum = sum + keep.x + keep.z end
    local r = setmetatable({x = 1}, Q)
    r.x = nil; r.x = {x = 2}
    sum = sum + p.x + p.y + p.z + (r.x and r.x.x or 0)
  end
  return sum
end
for _, w in ipairs{1, 2.5, "s", false} do print(f(300, w), f(300, nil), log) end
print(pcall(function() for i = 1, 200 do local p = new(i); if i == 150 then P.__newindex = nil end; p.z = i; log = log + p.z end end), log)
