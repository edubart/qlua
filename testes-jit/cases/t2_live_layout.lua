-- Regions: a method that several classes share has seen objects of several
-- layouts; where it is inlined it gets the layout of the object there now.
-- That is a guess: other objects come, change their size or lose a field.
local M = dofile((arg[0]:match(".*/") or "") .. "_mm.lua")
local hot = M.hot

local Base = {} Base.__index = Base
function Base.init (o, x) o.x = x; o.n = 0 end
function Base:move (d) self.x = self.x + d; self.n = self.n + 1 end
function Base:hits (p) return self.x < p.x and self.kind ~= p.kind end
function Base:name () return self.tag end
local function class (extra)
  local c = setmetatable({}, Base)
  c.__index = c
  function c.new (x)
    local o = setmetatable({}, c)
    for i = 1, extra do o["f" .. extra .. i] = i end
    Base.init(o, x); o.kind = extra; o.tag = "t" .. extra
    return o
  end
  return c
end
local A, B, C = class(0), class(3), class(9)

local function run (l, p, d)
  local s, t = 0, 0
  for i = 1, #l do
    local o = l[i]
    o:move(d)
    if o:hits(p) then s = s + 1 end
    t = t + #tostring(o:name())
    s = s + o.x
  end
  return s, t
end
local function other (l, p, d)
  local s = 0
  for i = 1, #l do l[i]:move(d); if p:hits(l[i]) then s = s + i end end
  return s
end
local function list (new, n) local l = {} for i = 1, n do l[i] = new(i) end return l end
local a, b, c = list(A.new, 30), list(B.new, 30), list(C.new, 30)
local pa, pb, pc = A.new(5), B.new(7), C.new(20)
for i = 1, 60 do run(a, pb, 1); run(b, pc, 1); run(c, pa, -1); other(b, pa, 1); other(c, pb, 1) end
local mixed = {}
for i = 1, 30 do mixed[i] = ({A, B, C})[i % 3 + 1].new(i) end

local function show (l, p, d) return function () return run(l, p, d) end end
hot("one", show(b, pa, 1))
hot("another", show(c, pb, 1))
hot("mixed", show(mixed, pb, 1))
hot("back", show(a, pc, 2))
hot("other way", function () return other(mixed, pc, 1) end)

-- the object that the region is made for is the odd one
for k, change in ipairs {
  function (o) o.x = nil; o.x = 2.5 end, function (o) o.x = 1 << 40 end,
  function (o) for i = 1, 20 do o["z" .. i] = i end end,
  function (o) o.tag = nil end, function (o) o.kind = nil end,
  function (o) setmetatable(o, C) end, function (o) o.tag = 12 end,
  function (o) o.n = nil; o.n = "7" end, function (o) o.name = function () return "own" end end,
} do
  for at = 1, 30, 29 do
    local f = load([[local l, p = ...; return function (d)
      local s, t = 0, ""
      for i = 1, #l do
        local o = l[i]
        o:move(d)
        if o:hits(p) then s = s + 1 end
        t = t .. tostring(o:name())
        s = s + o.x
      end
      return s, #t
    end]])
    local l = list(B.new, 30)
    change(l[at])
    local g = f(l, pa)
    hot("odd" .. k .. "." .. at, function () return g(1) end, 80)
    for i = 1, 30 do change(l[i]) end
    hot("all" .. k .. "." .. at, function () return g(1) end, 80)
  end
end
