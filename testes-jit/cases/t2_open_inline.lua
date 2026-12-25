-- tier 2: a function that ends in 'return sqrt(self:dist2(p))' is inlined, so the
-- loop around it is entered once and calls nothing ('trycall', 'returns')
-- decide: entries 3;
local sqrt = math.sqrt
local P = {} P.__index = P
function P:dist2(o) local x, y = self.x - o.x, self.y - o.y return x * x + y * y end
function P:dist(o) return sqrt(self:dist2(o)) end
local a, b = setmetatable({x = 1.5, y = 2}, P), setmetatable({x = 3, y = 4.5}, P)
local s = 0
for i = 1, 500 do s = s + a:dist(b) end
print(s)
-- the same with two of them, and three as arguments
local abs, max, floor = math.abs, math.max, math.floor
local function f (x) return x * 0.5 end
local function g (i) return sqrt(abs(f(i))) end
s = 0
for i = 1, 500 do s = s + g(-i) + floor(max(7, abs(f(-i)))) end
print(s)
