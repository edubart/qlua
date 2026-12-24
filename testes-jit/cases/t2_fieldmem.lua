-- Fields of what has no register: a table that is nil in the end (lists,
-- trees), or once something else, and one of more tables than registers.
local function list (n)
  local l
  for i = n, 1, -1 do l = {v = i, w = i + 0.5, next = l} end
  return l
end
local function walk (l)
  local s, f = 0, 0.0
  while l do s = s + l.v; f = f + l.w; l.v = s; l = l.next end
  return s, f
end
local function two (l)  -- (fails at the end)
  local s = 0
  while true do s = s + l.next.v; l = l.next end
end
local tree
local function depth (t, k)
  local n = 0
  while t ~= nil do n = n + t.k; if t.k > k then t = t.l else t = t.r end end
  return n
end
function tree (d)
  if d == 0 then return nil end
  return {l = tree(d - 1), r = tree(d - 1), k = d}
end
local t = tree(6)
for _ = 1, 100 do walk(list(9)); pcall(two, list(5)); depth(t, 3) end
print(walk(list(9))); print(pcall(two, list(5))); print(depth(t, 3))

-- more tables than registers, one of them another in between
local function many (a, b, c, d, e, f, g, n)
  local s = 0
  for i = 1, n do
    a.x = a.x + b.x; b.x = c.x - 1; c.x = d.x + 1; d.x = e.x
    e.x = f.x + g.x; f.x = g.x - 2; g.x = i
    s = s + a.x + b.x + c.x + d.x + e.x + f.x + g.x
    a.s = "s" .. i % 3; b.s = a.s; c.s = b.s; d.s = c.s; e.s = d.s; f.s = e.s
  end
  return s, a.s, f.s
end
local function T (x) return {x = x, s = ""} end
local function run (what, ...)
  for _ = 1, 60 do pcall(many, T(1), T(2), T(3), T(4), T(5), T(6), T(7), 8) end
  local r = table.pack(pcall(many, ...))
  print(what, r[1], r[2], r[3], r[4])
end
run("tables", T(1), T(2), T(3), T(4), T(5), T(6), T(7), 8)
run("a float", T(1), T(2), T(3), T(4.5), T(5), T(6), T(7), 8)
run("an empty one", T(1), T(2), T(3), {}, T(5), T(6), T(7), 8)
run("a string", T(1), T(2), T(3), "abc", T(5), T(6), T(7), 8)
run("nil", T(1), T(2), T(3), T(4), T(5), nil, T(7), 8)
local mt = {__index = function (_, k) return 5 end,
            __newindex = function (t, k, v) rawset(t, k, v) end}
run("metamethods", T(1), T(2), T(3), T(4), setmetatable({}, mt), T(6), T(7), 8)
string.x = 3
run("a string with the field", T(1), T(2), T(3), T(4), T(5), "abc", T(7), 8)
