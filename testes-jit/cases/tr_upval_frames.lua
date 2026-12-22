-- regions: an inlined closure whose upvalue lives in another frame when the
-- loop is compiled and in the frame of the region later (recursion with the
-- same closure): 'tr_upok' must see it, the value is in a register there.
local function f(n, get, add)
  local t, w = 1, 0.5
  if not get then
    get = function() return t end
    add = function(x) return x + t * w end
    for r = 1, 5 do f(n, get, add) end     -- compiled while 't' of 'get' is not here
  end
  local s, q = 0, 1
  for i = 1, n do
    t = t + i; t = t & 0xfff; w = w * 0.5; w = w + 1.25
    q = q * 3; q = q + t; q = q ~ i; q = q & 0xffff; q = q + t
    s = s + get()
    s = add(s); w = w + 1.0
  end
  return s, q
end
for r = 1, 3 do print(f(300)) end
local function rec(d, get)
  local t = d
  local g = get
  local function mine() return t end
  local s = 0
  for i = 1, 40 do
    t = t + 1; s = s + t * 2; s = s ~ i; s = s + g(); s = s & 0xfffff
    if i == 20 and d > 0 then s = s + rec(d - 1, mine) end
    t = t * 3; t = t & 0xff
  end
  return s
end
for r = 1, 6 do print(rec(5, function() return 1 end)) end
-- the same closure seen from two activations
local function two(d, get)
  local t = d * 10
  if not get then get = function() return t end end
  local s = 0
  for i = 1, 60 do
    t = t + 1; s = s + get(); s = s * 3; s = s + t; s = s & 0xffff
    if i == 7 and d > 0 then s = s + two(d - 1, get) end
  end
  return s
end
for r = 1, 20 do print(two(6)) end
