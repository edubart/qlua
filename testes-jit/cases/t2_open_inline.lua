-- tier 2: a function that ends in 'return sqrt(self:dist2(p))' is inlined, so the
-- loop around it is entered once and calls nothing ('trycall', 'returns')
-- decide: entries 1;
local sqrt = math.sqrt
local P = {} P.__index = P
function P:dist2(o) local x, y = self.x - o.x, self.y - o.y return x * x + y * y end
function P:dist(o) return sqrt(self:dist2(o)) end
local a, b = setmetatable({x = 1.5, y = 2}, P), setmetatable({x = 3, y = 4.5}, P)
local s = 0
for i = 1, 500 do s = s + a:dist(b) end
print(s)
