-- fields that tables get after others were made at the same place ('latekey'):
-- trees whose nodes get 'left' or 'right' first, classes that share one 'new',
-- a third field after two were learned, and lists from a place of records
local function insert (root, k)
  local n = root
  while true do
    local side = k < n.key and "left" or "right"
    if not n[side] then
      if side == "left" then n.left = {key = k, val = k * 2}
      else n.right = {key = k, val = k * 2} end
      return
    end
    n = n[side]
  end
end
local function walk (n, f)
  if n then walk(n.left, f); f(n); walk(n.right, f) end
end
local function count (t) local c = 0; for _ in pairs(t) do c = c + 1 end; return c end
for r = 1, 3 do
  local root, x = {key = 500, val = 1000}, r
  for i = 1, 300 do x = (x * 157 + 31) % 1009; insert(root, x) end
  local s, c, last = 0, 0, -1
  walk(root, function (n)
    s = s + n.val; c = c + count(n); assert(last <= n.key); last = n.key
  end)
  print(s, c, root.left ~= nil, rawget(root, "other"))
end

local function class (base)
  local c = setmetatable({}, {__index = base})
  c.__index = c
  c.new = base and base.new or function (cls, ...)
    local o = setmetatable({}, cls); o:init(...); return o end
  return c
end
local A = class(); function A:init (n) self.name = n end
local B = class(A); function B:init (n) A.init(self, n); self.w = 1; self.h = 2 end
local C = class(A); function C:init (n) A.init(self, n); self.r = n; self.w = 3 end
local objs = {}
for i = 1, 400 do
  local c = i <= 20 and A or i % 3 == 0 and B or C
  objs[i] = c:new(i)
  if i % 2 == 0 then objs[i // 2].late = i; objs[i // 2].r = nil end
  if i % 50 == 0 then collectgarbage() end   -- names in templates only
end
local sum = {name = 0, w = 0, h = 0, r = 0, late = 0}
for _, o in ipairs(objs) do
  for k, v in pairs(o) do sum[k] = sum[k] + v end
end
print(sum.name, sum.w, sum.h, sum.r, sum.late)

local function make () return {a = 1} end
local recs = {}
for i = 1, 300 do
  local t = make(); recs[i] = t
  local o = recs[(i + 1) // 2]
  if i < 200 then o.b = i; o.c = i + 1
  else for k = 1, 5 do o[k] = k end end
end
local n = 0
for i, t in ipairs(recs) do n = n + count(t) + (t.b or 0) * i + #t end
print(n)
