-- Variables of a loop that get a new object in each turn, from operators and
-- methods with arithmetic, calls and other objects in the constructor: their
-- fields stay in slots, and what leaves the loop has to be the right object.
-- decide: deopts 0;
collectgarbage("incremental")
local V = {}; V.__index = V
local function new (x, y) return setmetatable({x = x, y = y}, V) end
function V.add (a, b) return setmetatable({x = a.x + b.x, y = a.y + b.y}, V) end
function V.scale (a, k) return setmetatable({x = a.x * k, y = a.y * k}, V) end
function V.dot (a, b) return a.x * b.x + a.y * b.y end
V.__add, V.__mul = V.add, V.scale
function V.mix (a, b) return setmetatable({x = a:dot(b) % 7, y = b.x - a.y}, V) end

local function op (n, p, q) for i = 1, n do p = p + q end return p end
local function method (n, p, q) for i = 1, n do p = p:add(q) end return p end
local function chain (n, p, q) for i = 1, n do p = (p + q * 0.5):add(q) end return p end
local function calls (n, p, q) for i = 1, n do p = p:mix(q) end return p end
local function swap (n, p, q) for i = 1, n do p, q = q + p, p end return p, q end
local function late (n, p, q)  -- (the table is read after its successor is made)
  local s = 0
  for i = 1, n do local o = p; p = p + q; s = s + o.x + p.y end
  return p, s
end
local function keep (n, p, q, t)
  for i = 1, n do p = p + q; if i % 300 == 0 then t[#t + 1] = p end end
  return p
end
local function show (p, q)
  return p.x, p.y, getmetatable(p) == V, type(q) == "table" and q.x or q
end
for _, f in ipairs{op, method, chain, calls, swap, late, keep} do
  for r = 1, 3 do
    local p, q, t = new(0.5, 1.5), new(1.0, 0.25), {}
    print(show(f(f == swap and 40 * r or 1000 * r, p, q, t)))
    print(p.x, p.y, q.x, q.y, #t, t[2] and t[2].x, t[1] ~= t[2] or #t)
  end
end
