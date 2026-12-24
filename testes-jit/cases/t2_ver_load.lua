-- tier 2: a load that misses its type: only this load gets less typed, in
-- the next version of the region.  (1) It gives the other kind of number
-- from now on, then both kinds: any number (point t2.ver.num: any value).
-- (2) An item outside of the array part has the type that is expected but
-- misses all the same: one that looks into the hash part, or any value (point
-- t2.ver.any: the region would fail
-- for ever).  (3) The first item of each array is of another type than the
-- others.
-- decide: compiled 48, rejected 0; entries 118;
local function one(a, b, c, n)
  local s = 0.5
  for i = 1, n do s = s + a[i] * 2 - b[i] * i + c[i] end
  return s
end
local function fill(n, f) local t = {} for i = 1, n do t[i] = f(i) end return t end
local I = fill(30, function (i) return i end)
local F = fill(30, function (i) return i + 0.25 end)
for r = 1, 16 do
  print(one(r % 3 == 0 and F or I, r % 5 == 0 and F or I, r > 8 and F or I, 30))
end
local h = {7, 8}  -- (what the load is expected to give)
for i = 40, 1, -1 do h[i * 3] = i end  -- in the node part
local function two(t, n)
  local s = 0
  for i = 1, n do s = s + t[i * 3] * 2 end
  return s
end
for r = 1, 12 do print(two(h, 40)) end
local function three(a, b, c, n)
  for i = 2, n do
    a[i] = b[i] * 0.5 + a[i]; b[i] = c[i] * 0.5 + b[i]; c[i] = a[i] * 0.5 + c[i]
  end
  return a[n] + b[n] + c[n]
end
local function zero(i) return 0 end
for r = 1, 3 do
  local a, b, c = fill(20, zero), fill(20, zero), fill(20, zero)
  c[2] = 0.5
  for k = 1, 4 do print(three(a, b, c, 20)) end
end
-- (4) a field that has learned its other type, and then is at another place
local function four(o, n)
  local s = 0.5
  for i = 1, n do s = s + o.x * o.y end
  return s
end
for r = 1, 12 do
  print(four(r < 5 and {x = r, y = 2} or r < 9 and {x = r + 0.5, y = 2} or
             {a = 1, b = 2, c = 3, x = r + 0.5, y = 2}, 20))
end
