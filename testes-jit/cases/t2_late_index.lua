-- A class made in a loop gets '__index' after its constructor: the template
-- has the key from the 8th table on, and a table made of it must not say that
-- there is none.
local base, bad, keep = {z = 7}, 0, nil
local function run (n, e)
  local s = 0
  for i = 1, n do
    local mt = {}; mt.__index = base; mt.id = i
    if i % e == 0 then keep = setmetatable({}, mt) end
    s = s + mt.id + mt.id
  end
  return s
end
for r = 1, 81 do run(10, 1e9) end
for r = 1, 40 do run(500, 499); if keep.z ~= 7 then bad = bad + 1 end end
print(bad, run(100, 99))

-- no template from a table with a key that has no value
local function new () return {} end
for i = 1, 40 do local o = new(); o.x = i; o.x = nil; o.y = i end
local o = new(); print(next(o)); o.y = 1; print(next(o))

-- An upvalue read into the place of a captured variable that comes later, in
-- the inlined level of a recursion.
local up, T, K = 0, {}
local function f (n)
  if n < 1 then return up end
  local v = T[1] or 0
  K = function (q) v = q; return q end
  return f(n - 1), n
end
for i = 1, 300 do pcall(f, i % 5) end
print(f(4))
