-- tier 2: 'return sqrt(o:d2(p))' and 'floor(f(x))': once the call that gives the
-- last argument is inlined, the library function around it is computed in the
-- region as well, also in a function that is inlined itself, where its RETURN
-- goes on in the caller ('trycall', 'returns')
local sqrt, floor = math.sqrt, math.floor
local P = {} P.__index = P
function P:d2(o) local x, y = self.x - o.x, self.y - o.y return x * x + y * y end
function P:d(o) return sqrt(self:d2(o)) end
function P:f(o, k) return floor(self:d2(o)) end
function P:m(o, k) return math.max(k, self:d2(o)) end
function P:none() end
function P:s(o) return tostring(self:none()), 1 end   -- (an error)
function P:two(o) return self.x, self.y end
function P:t(o) return math.max(self:two()) end       -- (both results count)
local a, b = setmetatable({x = 1.5, y = 2}, P), setmetatable({x = 3, y = 4.5}, P)
local names = {"d", "f", "m", "t"}
local function run(n, f, bad)
  local s, c = 0, 0
  for i = 1, n do
    s = s + a:d(b) + a:f(b) + a:m(b, i) + a:t(b)        -- inlined
    s = s + a[names[i % 4 + 1]](a, b, i)                -- called
    local u, v = a:d(b), 1
    if a:d(b) > i then c = c + 1 end
    a.x = i % 7 == 0 and i or 1.5
    if i == bad then sqrt = f end
  end
  return s, c
end
print(run(300))
print(run(300, function(x) return x, 2, 3 end, 150)); sqrt = math.sqrt
print(run(300, function(x) end, 1000))
print(pcall(run, 300, function(x) return nil end, 150)); sqrt = math.sqrt
print(run(300))
print(pcall(a.s, a))
a.x = "x"
print(pcall(run, 300))
print(select("#", b:d(b)), b:f({x = 0, y = 0}))
