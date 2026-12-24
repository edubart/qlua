-- Tables that are loaded more than once in a turn from a place of an object
-- that changes every turn stay in a slot of their own ('kepttab').
-- Mutants: t2.keep.tabst, t2.keep.sum.

local N = 40
local fmt = string.format
local function sub (i) return {x = i + 0.5, y = i * 0.25} end
local function objs ()
  local t = {}
  for i = 1, N do t[i] = {pos = sub(i), vel = sub(-i), id = i} end
  return t
end
local function show (name, t, s)
  local e = 0
  for i = 1, #t do
    local o = t[i]
    e = e * 0.75 + (o.pos and o.pos.x + o.pos.y * 3 - o.vel.x or o.x - o.y)
  end
  print(name, fmt("%.14g", e), s and fmt("%.14g", s))
end

local function move (t, d)              -- fields
  for i = 1, #t do
    local o = t[i]
    o.pos.x = o.pos.x + o.vel.x * d
    o.pos.y = o.pos.y + o.vel.y * d
  end
end

local function items (p, d)             -- items, with a key that changes
  local k = 1
  for i = 1, #p do
    p[i].x = p[i].x + p[k].y * d
    p[i].y = p[i].y - p[k].x * d
    k = i
    p[k].x = p[k].x * 0.5 + p[k].y
  end
end

local function other (t, u, d)          -- another object's field is stored
  local s = 0.0
  for i = 1, #t do
    local o, q = t[i], u[i]             -- (the same objects)
    s = s * 0.5 + o.pos.x
    q.pos = q.vel
    s = s + o.pos.x + o.pos.y * d
    o.vel = q.spare
    s = s - o.vel.x + o.vel.y + o.pos.y
  end
  return s
end

local function change (t, u)            -- the object itself changes
  local s = 0.0
  for i = 1, #t do
    local o = t[i]
    s = s * 0.5 + o.pos.x + o.pos.y
    if i % 2 == 0 then o = u[i] end
    s = s + o.pos.x - o.pos.y
    o = u[#t + 1 - i]
    s = s + o.pos.x * 2 + o.pos.y
  end
  return s
end

local function deep (t)                 -- a table in a table that is kept
  local s = 0.0
  for i = 1, #t do
    local o = t[i]
    s = s * 0.5 + o.a.b.x
    s = s + o.a.b.y
    o.a = o.c
    s = s + o.a.b.x - o.a.b.y
  end
  return s
end

local function lists (p, q)             -- items that are stored
  local s = 0.0
  for i = 1, #p do
    s = s * 0.5 + p[i].x + p[i].y
    q[i] = p[#p + 1 - i]                -- (q is p)
    s = s + p[i].x - p[i].y
  end
  return s
end

local t, u = objs(), objs()
for i = 1, N do u[i].spare = t[i].vel end
local d = {}
for i = 1, N do d[i] = {a = {b = sub(i)}, c = {b = sub(2 * i)}} end
for r = 1, 30 do
  move(t, 0.125)
  show("move", t)
  local p = {}
  for i = 1, N do p[i] = sub(i) end
  items(p, 0.25)
  show("items", p)
  for i = 1, N do t[i].spare = sub(r + i) end
  print("other", fmt("%.14g", other(t, t, 0.5)))
  print("change", fmt("%.14g", change(t, u)))
  print("deep", fmt("%.14g", deep(d)))
  for i = 1, N do d[i].a, d[i].c = {b = sub(i + r)}, d[i].a end
  print("lists", fmt("%.14g", lists(p, p)))
end

-- a field that is found by inheritance, then in the object itself
local C = {pos = sub(3), vel = sub(4)}
C.__index = C
local h = {}
for i = 1, N do h[i] = setmetatable({id = i}, C) end
move(h, 0.0); show("inherited", h)
for i = 1, N, 3 do h[i].pos = sub(i) end
move(h, 0.5); show("own", h)

-- a list: the instruction changes the object it loads from
local function list (l, n)
  local s = 0.0
  for i = 1, n do
    s = s * 0.5 + l.next.x
    l = l.next
    s = s - l.next.x
    l = l.next
  end
  return s
end
local function list2 (l, n)
  local s = 0.0
  for i = 1, n do
    l = l.next
    s = s * 0.5 + l.next.x + l.next.y
  end
  return s
end
local l = sub(0)
do
  local e = l
  for i = 1, 50 do e.next = sub(i); e = e.next end
  e.next = l
end
for r = 1, 30 do print("list", fmt("%.14g %.14g", list(l, 30 + r), list2(l, 30 + r))) end
