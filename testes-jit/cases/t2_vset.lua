-- stores of any item, by one operation that goes on in the loop: into the array, over
-- an item of the hash part, as a new one; metamethods, the collector.  Each part has a
-- function of its own, which learns first that stores there may be new keys
local function maker ()
  local put = load([[local t, n, step, v = ...
    local s = 0
    for i = 1, n do
      t[i * step] = v or i
      s = s + i
    end
    return s]])
  for r = 1, 4 do put({}, 20, 7); put({1, 2, 3}, 20, 1) end
  return put
end
local function show (t)
  local s, n = 0, 0
  for k, v in next, t do n = n + 1; s = s + k * 3 + (tonumber(v) or 1) end
  print(s, n, #t)
end
local function items (n, step, v)
  local t = {}
  for i = 1, n do t[i * step] = v or i end
  return t
end

-- over items, some of which are not there; numbers and other values
local put = maker()
for _, step in ipairs{1, 2, 7, -3, 1 << 40} do
  local t = items(30, step)
  t[3 * step] = nil; put(t, 34, step); show(t)
  put(t, 20, step, "x"); show(t); put(t, 25, step, 0.5); show(t)
end

-- '__newindex' for a hole of the array, and for a key that is nowhere
local calls = 0
local mt = {__newindex = function (t, k, v) calls = calls + 1; rawset(t, k, -v) end}
for _, step in ipairs{1, 100} do
  put = maker()
  local t = items(16, step); t[5 * step] = nil; put(t, 16, step); show(t)
  t[5 * step] = nil; setmetatable(t, mt)
  put(t, 16, step); show(t); print(calls)
  t = setmetatable(items(16, step), {}); t[9 * step] = nil; put(t, 16, step); show(t)
end

-- new objects in old tables, over items and as new ones.  (None in the first
-- turns: one store by tier 1 would tell the collector already)
collectgarbage("generational")
local new = load([[local t, n, step = ...
  for i = 1, n do
    if i > 4 then t[i * step] = {i} end
  end]])
for r = 1, 4 do new({}, 20, 7); new({1, 2, 3}, 20, 1) end
local old, far, few = {}, {}, {}
for i = 1, 40 do old[i] = {i}; far[i * 100] = {i} end
for i = 1, 64 do few[i * 100] = i end
for i = 9, 64 do few[i * 100] = nil end
collectgarbage(); collectgarbage()
new(old, 32, 1); new(far, 32, 100); new(few, 60, 100)
collectgarbage("step"); collectgarbage("step")
local x, s = {}, 0
for i = 1, 400 do x[i] = {-i} end
for i = 5, 32 do s = s + old[i][1] + far[i * 100][1] + few[i * 100][1] end
print(s, #x)

-- a new number must not move a name whose node the loop knows
local bad = 0
for r = 1, 12 do
  local f = load((([[local o, from, n = ...
    local s = 0
    for i = from, from + n do
      s = s + o.aR + o.bR + o.cR + o.dR + o.eR + o.fR
      o[i] = 1000
      s = s + o.aR + o.bR + o.cR + o.dR + o.eR + o.fR
    end
    return s]]):gsub("R", r)))
  local function new (n)
    local o = {}
    for i = 1, 6 do o[("abcdef"):sub(i, i) .. r] = i end
    for i = 7, n do o[("xyz"):rep(i % 3) .. i * r] = i end
    return o
  end
  for k = 1, 4 do f(new(24), 100, 5); f(new(40), 100, 9) end
  for k = 1, 8 do if f(new(40), 1000 + 7 * k, 15) ~= 16 * 42 then bad = bad + 1 end end
end
print(bad)
